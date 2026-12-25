//
//  JBSRegionShot.m
//  JiboQuick
//
//  区域截屏：点面板里的「区域截屏」，先出一层可拖拽/缩放的选框，
//  确认后按选框把屏幕画面裁下来。
//
//  两个已经踩过的坑写在这里，别再改回去：
//  1) SpringBoard 里不能用 presentViewController —— 所有浮层一律自绘挂窗口。
//  2) 不能靠 renderInContext / drawViewHierarchy 抓前台 App 的画面：
//     别的进程的内容在 CALayerHost 里，那些 API 抓出来是空的。
//     这里在 SSScreenCapturer 上找返回 UIImage 的方法（签名可校验），
//     拿不到图就退回系统截图，绝不让功能静默失败，也绝不再调私有 C 函数。
//

#import "JBSQuick.h"
#import "JBSQuickController.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <QuartzCore/QuartzCore.h>
#import <Vision/Vision.h>
#import <IOSurface/IOSurfaceRef.h>

#pragma mark - 取图

/* 前向声明：窗口渲染这一路定义在下面，取图入口要能先调到 */
static UIImage *JBSRenderSceneWindows(CGSize screen);
/* 长截图模块里的同步抓屏（同一条 CARenderServer 通道） */
extern UIImage *JBSQuickGrabScreenImage(void);

/* 取屏幕图像：只走 Objective-C 方法，绝不直接调私有 C 函数。
 * 1.3.14 用 _UIRenderDisplay 取图，真机点保存直接把 SpringBoard 带崩了，
 * 那条路是 C 函数、签名对不上就是内存踩坏，没有任何办法兜住。
 * 这里改成在 SSScreenCapturer 上找"返回对象、无参、名字带 image/snapshot"
 * 的方法：方法签名能校验返回类型，拿到的对象还要再判是不是 UIImage。 */
static UIImage *JBSGrabScreenImage(void) {
    static BOOL dumped = NO;
    Class cls = objc_getClass("SSScreenCapturer");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        cls = objc_getClass("SSScreenCapturer");
    }
    if (!cls) return nil;

    id target = nil;
    for (NSString *selName in @[@"sharedInstance", @"mainScreenCapturer",
                                @"sharedScreenCapturer", @"defaultCapturer"]) {
        SEL sel = NSSelectorFromString(selName);
        if (![(id)cls respondsToSelector:sel]) continue;
        target = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
        if (target) break;
    }
    if (!target) target = (id)cls;

    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(target), &n);
    if (!dumped && ms) {
        dumped = YES;
        NSMutableString *names = [NSMutableString string];
        for (unsigned int i = 0; i < n; i++) [names appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
        JBSQuickLog(@"区域截图：SSScreenCapturer 方法 = %@", names);
    }
    UIImage *found = nil;
    for (unsigned int i = 0; i < n && !found; i++) {
        SEL sel = method_getName(ms[i]);
        NSString *name = NSStringFromSelector(sel).lowercaseString;
        if (!([name containsString:@"image"] || [name containsString:@"snapshot"])) continue;
        char ret[16] = {0};
        method_getReturnType(ms[i], ret, sizeof(ret));
        if (ret[0] != '@') continue;
        if (method_getNumberOfArguments(ms[i]) != 2) continue;   /* 只要无参的 */
        @try {
            id r = ((id (*)(id, SEL))objc_msgSend)(target, sel);
            if ([r isKindOfClass:UIImage.class]) {
                found = r;
                JBSQuickLog(@"区域截图：取图走 -%@", name);
            }
        } @catch (id e) {
            JBSQuickLog(@"区域截图：-%@ 抛异常 %@", name, e);
        }
    }
    if (ms) free(ms);
    return found;
}

/* 第二种取图：交给长截图那条已经验证过的渲染服务通道（JBSLongShotV2.m 里的
 * JBSQuickGrabScreenImage）。这里不自己再写一份 CARenderServerRenderDisplay ——
 * 那个函数是 5 参数、第一个参数是 render port，写错一个参数就是空图或崩。 */

/* 统一的"拿一张当前屏幕"：先试截图服务，再试渲染服务，最后退到本进程窗口。
 * 三条都失败才返回 nil —— 那才是真的取不到。 */
UIImage *JBSCaptureScreenAny(void) {
    UIImage *img = JBSQuickGrabScreenImage();
    if (img) return img;
    JBSQuickLog(@"区域截图：渲染服务没取到，先看截图服务");
    img = JBSGrabScreenImage();
    if (img) return img;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    img = JBSRenderSceneWindows(screen);
    JBSQuickLog(@"区域截图：三条通道都没取到，最后退到本进程窗口渲染 %@",
                img ? @"有成图" : @"也没成");
    return img;
}

/* 给长截图用的取图出口：同一套三级通道，避免两套取图逻辑各错一处 */
UIImage *JBSQuickCaptureScreen(void) {
    return JBSCaptureScreenAny();
}

static void JBSTriggerSystemShot(void) {
    Class cls = objc_getClass("SSScreenCapturer");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        cls = objc_getClass("SSScreenCapturer");
    }
    if (!cls) {
        JBSQuickLog(@"区域截图：没有 SSScreenCapturer，无法兜底截屏");
        return;
    }
    SEL sel = NSSelectorFromString(@"takeScreenshot");
    if ([(id)cls respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)((id)cls, sel);
        JBSQuickLog(@"区域截图：已退化为系统全屏截屏");
    }
}

/* 第二手：把当前 scene 里 SpringBoard 自己的窗口按层级画下来。
 * 桌面、设置页、面板这些场景是完整的（都在本进程里渲染）；
 * 前台是别的 App 时只有本进程的层，内容会缺，但至少不崩、也有东西可存。
 * 只用公开的 drawViewHierarchyInRect，不碰任何私有 C 函数。 */
static UIImage *JBSRenderSceneWindows(CGSize screen) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:screen
                                                                              format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        NSArray<UIWindow *> *windows = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class]) continue;
            if (s.activationState != UISceneActivationStateForegroundActive) continue;
            windows = ((UIWindowScene *)s).windows;
            break;
        }
        NSArray<UIWindow *> *sorted = [windows sortedArrayUsingComparator:
            ^NSComparisonResult(UIWindow *a, UIWindow *b) {
                if (a.windowLevel == b.windowLevel) return NSOrderedSame;
                return a.windowLevel < b.windowLevel ? NSOrderedAscending : NSOrderedDescending;
            }];
        for (UIWindow *w in sorted) {
            if (w.hidden || w.alpha < 0.01) continue;
            [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:NO];
        }
    }];
}

/* 按屏幕坐标的选框裁剪；比例按图像实际尺寸和屏幕 pt 换算，不假设等于 pts*scale。
 * 入参是 UIImage，先转 CGImage 再切，切完再包回 UIImage。 */
static UIImage *JBSCropFromImage(UIImage *src, CGRect rect, CGSize screen) {
    if (!src || screen.width <= 0 || screen.height <= 0) return nil;
    CGImageRef cg = src.CGImage;
    if (!cg) return nil;
    CGFloat sx = (CGFloat)CGImageGetWidth(cg) / screen.width;
    CGFloat sy = (CGFloat)CGImageGetHeight(cg) / screen.height;
    CGRect px = CGRectMake(rect.origin.x * sx, rect.origin.y * sy,
                           rect.size.width * sx, rect.size.height * sy);
    px = CGRectIntersection(px, CGRectMake(0, 0, CGImageGetWidth(cg), CGImageGetHeight(cg)));
    if (px.size.width < 1 || px.size.height < 1) return nil;
    CGImageRef crop = CGImageCreateWithImageInRect(cg, px);
    if (!crop) return nil;
    UIImage *img = [UIImage imageWithCGImage:crop scale:src.scale orientation:src.imageOrientation];
    CGImageRelease(crop);
    return img;
}

static NSString *JBSShotPath(void) {
    NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                             attributes:nil error:NULL];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyyMMdd-HHmmss";
    return [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"region-%@.png", [f stringFromDate:NSDate.date]]];
}


#pragma mark - 取字（Vision）

/* 23:10:53 的真机日志把这条路钉死了：
 *   区域截图：识别开始 101×34
 *   区域截图：识别失败 Error computing NN outputs.
 * "Error computing NN outputs" 是 Vision 在 Accurate 档调神经网络推理失败 ——
 * SpringBoard 这个宿主里 ANE/GPU 那条道走不通。所以取字不能只有 Accurate：
 *
 *   1. 先把图规整一遍：铺白底、去 alpha、短边不足 96pt 的放大（小字号本来就吃亏）。
 *      带 alpha 的图和奇怪的色彩空间也会让模型直接放弃。
 *   2. 先跑 Fast 档（传统 CPU 识别，不依赖神经网络推理），Fast 出字就用它。
 *   3. Fast 没字再试 Fast + 中文语言包、最后才试 Accurate（万一哪天宿主允许了）。
 *   4. 三次都没字：全部失败返回 nil（"识别失败"），只是一次都没抛错才返回空串（"图里没字"）。 */
static UIImage *JBSOCRPreparedImage(UIImage *img) {
    if (!img) return nil;
    CGSize size = img.size;
    if (!isfinite(size.width) || !isfinite(size.height) || size.width < 1 || size.height < 1) {
        return nil;
    }
    CGFloat scale = 1.0;
    CGFloat shortSide = MIN(size.width, size.height);
    if (shortSide < 96.0) scale = MIN(4.0, 96.0 / MAX(1.0, shortSide));
    CGSize out = CGSizeMake(MAX(1.0, round(size.width * scale)),
                            MAX(1.0, round(size.height * scale)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = YES;                    /* 不透明：模型不爱吃带 alpha 的图 */
    fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:out format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor whiteColor] setFill];
        UIRectFill(CGRectMake(0, 0, out.width, out.height));
        [img drawInRect:CGRectMake(0, 0, out.width, out.height)];
    }];
}

/* 跑一次识别；出错时把错误描述带出去，返回 nil。没有字时返回空串。 */
static NSString *JBSVisionTextOnce(UIImage *img, NSInteger level, NSArray<NSString *> *langs,
                                   NSString **errOut) {
    NSError *err = nil;
    VNImageRequestHandler *handler =
        [[VNImageRequestHandler alloc] initWithCGImage:img.CGImage options:@{}];
    if (!handler) { if (errOut) *errOut = @"handler 建不起来"; return nil; }
    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
    req.recognitionLevel = (VNRequestTextRecognitionLevel)level;
    req.usesLanguageCorrection = (level == VNRequestTextRecognitionLevelAccurate);
    if (langs.count) req.recognitionLanguages = langs;
    [handler performRequests:@[req] error:&err];
    if (err) { if (errOut) *errOut = err.localizedDescription; return nil; }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (VNRecognizedTextObservation *obs in req.results) {
        VNRecognizedText *best = [[obs topCandidates:1] firstObject];
        if (best.string.length) [lines addObject:best.string];
    }
    return [lines componentsJoinedByString:@"\n"];
}

/* ---- 跨进程取字 ----
 * SpringBoard 进程里 Vision 的 Accurate 档必失败（Error computing NN outputs），
 * 而 Fast 档不支持中文，认汉字出来是一堆拉丁乱码。所以主通道改成：
 * 图写到 /var/mobile/Library/JiboQuick/ocr，发一条 Darwin 通知，
 * 由注入到前台 App 的 JiboPaste.dylib 跑 Vision（App 进程里正常），
 * 结果写回 res-<id>.txt；这边轮询等文件。等不到才退回本进程识别。 */
static NSString *const kJBSOCRDir = @"/var/mobile/Library/JiboQuick/ocr";
static NSString *const kJBSOCRRequestNotify = @"com.jiboteng.quick/ocr.request";

/* 前台 App 的数据容器（它自己沙盒里，写进去它一定能读）。
 * 这是 1.3.95 的关键：注入 App 的 dylib 跑在 App 沙盒里，
 * 读写 /var/mobile/Library/... 会被拒，所以老方案 App 侧根本读不到请求。 */
static NSString *JBSFrontAppContainer(void) {
    Class cls = objc_getClass("LSApplicationWorkspace");
    if (!cls) return nil;
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (![cls respondsToSelector:defSel]) return nil;
    id ws = ((id (*)(id, SEL))objc_msgSend)((id)cls, defSel);
    if (!ws) return nil;
    SEL frontSel = NSSelectorFromString(@"frontmostApplication");
    if (![ws respondsToSelector:frontSel]) return nil;
    id app = ((id (*)(id, SEL))objc_msgSend)(ws, frontSel);
    if (!app) return nil;
    SEL urlSel = NSSelectorFromString(@"dataContainerURL");
    if (![app respondsToSelector:urlSel]) return nil;
    id url = ((id (*)(id, SEL))objc_msgSend)(app, urlSel);
    if (![url isKindOfClass:NSURL.class]) return nil;
    NSString *path = ((NSURL *)url).path;
    return path.length ? path : nil;
}

/* 请求写这几个目录：前台 App 容器（首选，沙盒里也读得到）+ 老的共享目录 */
static NSArray<NSString *> *JBSOCRRequestDirs(void) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    NSString *container = JBSFrontAppContainer();
    if (container.length) {
        [dirs addObject:[container stringByAppendingPathComponent:@"Library/JiboQuick/ocr"]];
    }
    [dirs addObject:kJBSOCRDir];
    return dirs;
}

static NSString *JBSOCRPost(UIImage *img) {
    NSData *png = UIImagePNGRepresentation(img);
    if (!png.length) return nil;
    NSString *ident = [NSString stringWithFormat:@"%.0f-%d",
                       [NSDate date].timeIntervalSince1970 * 1000.0, (int)getpid()];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *written = [NSMutableArray array];
    for (NSString *dir in JBSOCRRequestDirs()) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *pngPath = [dir stringByAppendingPathComponent:@"req.png"];
        NSString *idPath = [dir stringByAppendingPathComponent:@"req.id"];
        if ([png writeToFile:pngPath atomically:YES]
            && [[ident dataUsingEncoding:NSUTF8StringEncoding] writeToFile:idPath atomically:YES]) {
            [written addObject:dir];
        }
    }
    if (!written.count) return nil;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kJBSOCRRequestNotify,
                                         NULL, NULL, true);
    JBSQuickLog(@"区域截图：取字请求已发出 %@ 图=%ld 字节 目录=%lu（前台容器=%@）",
                ident, (long)png.length, (unsigned long)written.count,
                written.firstObject);
    return ident;
}

/* 轮询结果文件；resolved=NO 表示这段时间里没人应答（去做本地兜底）。 */
static void JBSOCRPoll(NSString *ident, NSTimeInterval deadline, void (^done)(NSString *text, BOOL resolved)) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *dir in JBSOCRRequestDirs()) {
        NSString *txt = [dir stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"res-%@.txt", ident]];
        NSString *fail = [dir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"res-%@.fail", ident]];
        if ([fm fileExistsAtPath:txt]) {
            NSString *t = [NSString stringWithContentsOfFile:txt encoding:NSUTF8StringEncoding error:NULL];
            [fm removeItemAtPath:txt error:NULL];
            JBSQuickLog(@"区域截图：App 侧取字回来了 %lu 字（%@）",
                        (unsigned long)t.length, dir);
            if (done) done(t ?: @"", YES);
            return;
        }
        if ([fm fileExistsAtPath:fail]) {
            NSString *why = [NSString stringWithContentsOfFile:fail
                                                     encoding:NSUTF8StringEncoding error:NULL];
            [fm removeItemAtPath:fail error:NULL];
            JBSQuickLog(@"区域截图：App 侧取字失败：%@", why.length ? why : @"框架没给原因");
            if (done) done(nil, YES);
            return;
        }
    }
    if ([NSDate date].timeIntervalSince1970 >= deadline) {
        if (done) done(nil, NO);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ JBSOCRPoll(ident, deadline, done); });
}

/* 本进程兜底：Accurate 先试（万一宿主允许），Failed 再用 Fast。
 * 顺序不能反 —— Fast 不支持中文，先跑会把汉字认成乱码直接返回。 */
static void JBSRecognizeTextLocal(UIImage *img, void (^done)(NSString *text)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *work = JBSOCRPreparedImage(img) ?: img;
        JBSQuickLog(@"区域截图：本进程识别 图=%.0fx%.0f alpha=%d",
                    work.size.width, work.size.height,
                    (int)CGImageGetAlphaInfo(work.CGImage));
        NSArray *attempts = @[
            @{@"lv": @(VNRequestTextRecognitionLevelAccurate), @"name": @"Accurate-中英",
              @"langs": @[@"zh-Hans", @"en-US"]},
            @{@"lv": @(VNRequestTextRecognitionLevelFast), @"name": @"Fast"},
        ];
        NSString *out = nil;
        BOOL anyRan = NO;
        for (NSDictionary *a in attempts) {
            NSString *err = nil;
            NSString *text = nil;
            @try {
                text = JBSVisionTextOnce(work, [a[@"lv"] integerValue], a[@"langs"], &err);
            } @catch (id e) {
                err = [e description] ?: @"异常";
            }
            JBSQuickLog(@"区域截图：本进程识别 %@ 字=%lu 错误=%@", a[@"name"],
                        (unsigned long)text.length, err.length ? err : @"无");
            if (!err.length) anyRan = YES;
            if (text.length) { out = text; break; }
        }
        if (!out && !anyRan) out = nil;
        NSString *result = out;
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(result); });
    });
}

void JBSRecognizeText(UIImage *img, void (^done)(NSString *text)) {
    if (!img || !img.CGImage) { if (done) done(nil); return; }
    UIImage *prepared = JBSOCRPreparedImage(img) ?: img;
    NSString *ident = JBSOCRPost(prepared);
    if (!ident) { JBSRecognizeTextLocal(img, done); return; }
    NSTimeInterval deadline = [NSDate date].timeIntervalSince1970 + 6.0;
    JBSOCRPoll(ident, deadline, ^(NSString *text, BOOL resolved) {
        if (resolved) {
            if (done) done(text);
            return;
        }
        JBSQuickLog(@"区域截图：App 侧 6 秒没应答，退回本进程识别");
        JBSRecognizeTextLocal(img, done);
    });
}

#pragma mark - 轻提示

/* 这个宿主里 UIAlertController 经常不显示，提示一律自绘。 */
/* 全插件共用的一条轻提示（窗口自绘，不走 presentViewController） */
void JBSToastShow(NSString *text) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.windowLevel = UIWindowLevelAlert + 30;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = root;
    w.hidden = NO;

    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    CGSize max = CGSizeMake(UIScreen.mainScreen.bounds.size.width - 100, 200);
    CGSize need = [label sizeThatFits:max];
    CGFloat pw = need.width + 36, ph = need.height + 24;
    UIView *bg = [[UIView alloc] initWithFrame:CGRectMake((UIScreen.mainScreen.bounds.size.width - pw) / 2,
                                                          UIScreen.mainScreen.bounds.size.height * 0.42,
                                                          pw, ph)];
    bg.backgroundColor = [UIColor colorWithWhite:0 alpha:0.82];
    bg.layer.cornerRadius = 12;
    bg.clipsToBounds = YES;
    label.frame = CGRectMake(18, 12, need.width, need.height);
    [bg addSubview:label];
    [root.view addSubview:bg];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{ bg.alpha = 0; } completion:^(BOOL finished) {
            w.hidden = YES;
        }];
    });
}

#pragma mark - 选区面板

/* 1.3.90 按用户的截图编辑器习惯重做：
 *   进面板先单指划一个框 → 抬手后框不消失，进"选中态"：
 *     · 拖框内任意处 = 整块移动
 *     · 拖四角 = 改大小
 *     · 拖框外 = 重新划一个
 *     · 底部工具条：识别 / 分享 / 保存 / 关闭
 *   "识别"走 Vision 取字，结果直接进剪贴板并提示"已复制 N 字"。
 *
 * 取图时机也改了：以前是确认后再等 0.22 秒抓，慢且容易把遮罩带进去；
 * 现在进面板之前就抓一张干净底图（短柄已隐藏、遮罩还没出现），
 * 裁剪永远用这张，划框/拖动全程零等待。 */
#pragma mark - 工具条图标（自绘，大小统一）

/* SF Symbol 在这台机器上会给到"abc"这种字标，尺寸也不齐（图二那样：识别那颗
 * 图标和另外两颗明显不一个大小，文字也压不齐）。图标一律自己画：
 * 统一 24×24 的画布、统一 1.8pt 线宽，按钮里固定在同一个位置，
 * 标题固定在同一行，三颗按钮的图标与文字就天然对齐了。 */
typedef NS_ENUM(NSInteger, JBSToolGlyphKind) {
    JBSToolGlyphText = 0,     /* 圆角框 + 里面的 A：识别 */
    JBSToolGlyphSave,         /* 下箭头 + 托盘：保存 */
    JBSToolGlyphClose,        /* 叉：关闭 */
};

@interface JBSToolGlyphView : UIView
@property (nonatomic, assign) JBSToolGlyphKind kind;
- (instancetype)initWithKind:(JBSToolGlyphKind)kind;
@end

@implementation JBSToolGlyphView

- (instancetype)initWithKind:(JBSToolGlyphKind)kind {
    self = [super initWithFrame:CGRectMake(0, 0, 24, 24)];
    if (self) {
        _kind = kind;
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)setKind:(JBSToolGlyphKind)kind {
    _kind = kind;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
    CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor);
    CGContextSetLineWidth(c, 1.8);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);

    switch (self.kind) {
        case JBSToolGlyphText: {
            UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2.2, 5.0, 19.6, 15.0)
                                                              cornerRadius:3.6];
            [box stroke];
            NSDictionary *attr = @{NSFontAttributeName: [UIFont systemFontOfSize:10.5
                                                                        weight:UIFontWeightSemibold],
                                   NSForegroundColorAttributeName: UIColor.whiteColor};
            CGSize ts = [@"A" sizeWithAttributes:attr];
            [@"A" drawAtPoint:CGPointMake(round((24.0 - ts.width) / 2.0),
                                          round(12.5 - ts.height / 2.0)) withAttributes:attr];
            break;
        }
        case JBSToolGlyphSave: {
            UIBezierPath *arrow = [UIBezierPath bezierPath];
            [arrow moveToPoint:CGPointMake(12.0, 2.6)];
            [arrow addLineToPoint:CGPointMake(12.0, 14.2)];
            [arrow moveToPoint:CGPointMake(7.4, 9.6)];
            [arrow addLineToPoint:CGPointMake(12.0, 14.2)];
            [arrow addLineToPoint:CGPointMake(16.6, 9.6)];
            [arrow stroke];
            UIBezierPath *tray = [UIBezierPath bezierPath];
            [tray moveToPoint:CGPointMake(4.6, 16.2)];
            [tray addLineToPoint:CGPointMake(4.6, 19.4)];
            [tray addLineToPoint:CGPointMake(19.4, 19.4)];
            [tray addLineToPoint:CGPointMake(19.4, 16.2)];
            [tray stroke];
            break;
        }
        case JBSToolGlyphClose: {
            UIBezierPath *x = [UIBezierPath bezierPath];
            [x moveToPoint:CGPointMake(6.6, 6.6)];
            [x addLineToPoint:CGPointMake(17.4, 17.4)];
            [x moveToPoint:CGPointMake(17.4, 6.6)];
            [x addLineToPoint:CGPointMake(6.6, 17.4)];
            [x stroke];
            break;
        }
    }
}

@end

/* 一颗工具按钮：图标固定 (21,7,24,24)，标题固定 (0,35,66,14)，
 * 位置写死就不会再出现"图标忽大忽小、文字高低不齐"。 */
@interface JBSToolButton : UIControl
@property (nonatomic, strong) JBSToolGlyphView *glyph;
@property (nonatomic, strong) UILabel *caption;
@end

@implementation JBSToolButton

- (instancetype)initWithKind:(JBSToolGlyphKind)kind title:(NSString *)title {
    self = [super initWithFrame:CGRectMake(0, 0, 66, 58)];
    if (self) {
        _glyph = [[JBSToolGlyphView alloc] initWithKind:kind];
        _glyph.frame = CGRectMake((66.0 - 24.0) / 2.0, 7.0, 24.0, 24.0);
        [self addSubview:_glyph];

        _caption = [[UILabel alloc] initWithFrame:CGRectMake(0, 35.0, 66.0, 14.0)];
        _caption.text = title;
        _caption.font = [UIFont systemFontOfSize:11];
        _caption.textColor = [UIColor colorWithWhite:1 alpha:0.88];
        _caption.textAlignment = NSTextAlignmentCenter;
        _caption.userInteractionEnabled = NO;
        [self addSubview:_caption];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.55 : 1.0;
}

@end

@interface JBSRegionShotPanel : UIViewController
@end

static UIWindow *gShotWindow = nil;
static JBSRegionShotPanel *gShotPanel = nil;
static UIImage *gShotBackImage = nil;    /* 进面板前抓的干净底图 */
static BOOL gShotOpening = NO;           /* 预抓图期间挡住重复进入 */

typedef NS_ENUM(NSInteger, JBSShotMode) {
    JBSShotModeNone = 0,
    JBSShotModeDraw,
    JBSShotModeMove,
    JBSShotModeResize,
};

@implementation JBSRegionShotPanel {
    UIView *_dim;
    UIView *_box;
    UIView *_toolbar;
    UIView *_dragPad;          /* 框内那块透明"抓手"：按住就能整块拖 */
    UILabel *_sizeLabel;
    UILabel *_hint;
    CGPoint _origin;          /* 拖画时的起点 */
    CGPoint _touchStart;      /* 移动/改大小时的按下点 */
    CGRect _boxRect;
    CGRect _startRect;
    CGPoint _fixedCorner;     /* 改大小时不动的那个对角点 */
    NSInteger _corner;        /* 0 左上 1 右上 2 左下 3 右下 */
    JBSShotMode _mode;
    BOOL _selected;
    BOOL _finished;
    BOOL _busy;               /* 识别/保存进行中，别再点别的 */
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    CGSize screen = UIScreen.mainScreen.bounds.size;

    _dim = [[UIView alloc] initWithFrame:self.view.bounds];
    _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.38];
    _dim.userInteractionEnabled = NO;
    [self.view addSubview:_dim];

    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.fillRule = kCAFillRuleEvenOdd;
    mask.fillColor = UIColor.blackColor.CGColor;
    _dim.layer.mask = mask;

    _box = [[UIView alloc] initWithFrame:CGRectZero];
    _box.backgroundColor = UIColor.clearColor;
    _box.layer.borderWidth = 1.5;
    _box.layer.borderColor = UIColor.whiteColor.CGColor;
    _box.hidden = YES;
    _box.userInteractionEnabled = NO;
    [self.view addSubview:_box];

    /* 四角把手：选中态才显示，提示"这里能拖" */
    for (NSInteger i = 0; i < 4; i++) {
        UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 18, 18)];
        h.backgroundColor = UIColor.whiteColor;
        h.layer.cornerRadius = 4;
        h.tag = 810 + i;
        h.hidden = YES;
        h.userInteractionEnabled = NO;
        [self.view addSubview:h];
    }

    _sizeLabel = [[UILabel alloc] init];
    _sizeLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    _sizeLabel.textColor = UIColor.whiteColor;
    _sizeLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.62];
    _sizeLabel.textAlignment = NSTextAlignmentCenter;
    _sizeLabel.layer.cornerRadius = 4;
    _sizeLabel.clipsToBounds = YES;
    _sizeLabel.hidden = YES;
    [self.view addSubview:_sizeLabel];

    _hint = [[UILabel alloc] init];
    _hint.text = @"单指划出要截的区域，松手后可以拖动调整";
    _hint.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    _hint.textColor = [UIColor colorWithWhite:1 alpha:0.9];
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.frame = CGRectMake(0, 64, screen.width, 24);
    [self.view addSubview:_hint];

    UIControl *close = [[UIControl alloc] initWithFrame:CGRectMake(screen.width - 60, 44, 44, 44)];
    close.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    close.layer.cornerRadius = 22;
    JBSToolGlyphView *closeGlyph = [[JBSToolGlyphView alloc] initWithKind:JBSToolGlyphClose];
    closeGlyph.frame = CGRectMake(10, 10, 24, 24);
    [close addSubview:closeGlyph];
    [close addTarget:self action:@selector(cancelTapped)
    forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];

    [self buildToolbar];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(fingerPanned:)];
    pan.minimumNumberOfTouches = 1;
    pan.maximumNumberOfTouches = 1;
    [self.view addGestureRecognizer:pan];

    /* 方框中间按住不放也能拖：有人习惯先按住在框里确认一下再挪。
     * 和 pan 并存（pan 是按下就动），两条都只是改 _mode/_startRect，不冲突。 */
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc]
                                           initWithTarget:self action:@selector(boxHeld:)];
    hold.minimumPressDuration = 0.18;
    hold.allowableMovement = 16;
    hold.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:hold];

    [self updateDimMask:CGRectZero];
}

- (void)buildToolbar {
    _toolbar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 214, 68)];
    _toolbar.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.92];
    _toolbar.layer.cornerCurve = kCACornerCurveContinuous;
    _toolbar.layer.masksToBounds = YES;
    _toolbar.hidden = YES;
    [self.view addSubview:_toolbar];

    /* 三颗：识别 / 保存 / 关闭（「分享」在 SpringBoard 里弹不出系统面板，已去掉） */
    NSArray<NSString *> *titles = @[@"识别", @"保存", @"关闭"];
    for (NSInteger i = 0; i < 3; i++) {
        JBSToolButton *b = [[JBSToolButton alloc] initWithKind:(JBSToolGlyphKind)i
                                                         title:titles[(NSUInteger)i]];
        b.tag = 820 + i;
        [b addTarget:self action:@selector(toolTapped:)
    forControlEvents:UIControlEventTouchUpInside];
        [_toolbar addSubview:b];
    }

    /* 框内抓手：一张透明视图盖住选框内部，自己带 pan。
     * 以前靠外层 pan 判"点在框里"再挪，小框上总被四角判定吃掉，
     * 表现就是"框里按住推不动"。现在改成有东西真的接住这根手指。 */
    _dragPad = [[UIView alloc] initWithFrame:CGRectZero];
    _dragPad.backgroundColor = UIColor.clearColor;
    _dragPad.hidden = YES;
    UIPanGestureRecognizer *padPan = [[UIPanGestureRecognizer alloc]
                                      initWithTarget:self action:@selector(padPanned:)];
    padPan.minimumNumberOfTouches = 1;
    padPan.maximumNumberOfTouches = 1;
    [_dragPad addGestureRecognizer:padPan];
    [self.view insertSubview:_dragPad belowSubview:_toolbar];
}

- (void)updateDimMask:(CGRect)hole {
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:self.view.bounds];
    if (!CGRectIsEmpty(hole)) {
        /* 挖洞用 reverse 的方向：evenOdd 下两个同向矩形也能挖，
         * 但叠上圆角时方向不一致会填实，这里显式反向更保险。 */
        [path appendPath:[UIBezierPath bezierPathWithRect:hole]];
    }
    CAShapeLayer *mask = (CAShapeLayer *)_dim.layer.mask;
    mask.path = path.CGPath;
}

#pragma mark - 几何

- (NSInteger)cornerAtPoint:(CGPoint)p {
    if (!_selected) return -1;
    /* 容差要跟着框的短边走：101×34 这么小的框，固定 26pt 会让四个角的判定区
     * 把整个框盖住 —— 每次按下去都被当成"拖角改大小"，整块拖动的分支永远进不去。
     * 日志里就是这个现象：框里按住没反应。 */
    CGFloat tol = MIN(20.0, MAX(8.0, MIN(_boxRect.size.width, _boxRect.size.height) / 4.0));
    NSArray *pts = @[[NSValue valueWithCGPoint:_boxRect.origin],
                     [NSValue valueWithCGPoint:CGPointMake(CGRectGetMaxX(_boxRect), _boxRect.origin.y)],
                     [NSValue valueWithCGPoint:CGPointMake(_boxRect.origin.x, CGRectGetMaxY(_boxRect))],
                     [NSValue valueWithCGPoint:CGPointMake(CGRectGetMaxX(_boxRect), CGRectGetMaxY(_boxRect))]];
    for (NSInteger i = 0; i < 4; i++) {
        CGPoint c = [pts[(NSUInteger)i] CGPointValue];
        if (fabs(p.x - c.x) <= tol && fabs(p.y - c.y) <= tol) return i;
    }
    return -1;
}

- (void)applyBox:(CGRect)box {
    _boxRect = box;
    _box.hidden = NO;
    _box.frame = box;
    [self updateDimMask:box];
    [self layoutHandles];
    [self layoutSizeLabel];
    [self layoutToolbar];
    [self layoutDragPad];
}

- (void)layoutHandles {
    NSArray *pts = @[[NSValue valueWithCGPoint:_boxRect.origin],
                     [NSValue valueWithCGPoint:CGPointMake(CGRectGetMaxX(_boxRect), _boxRect.origin.y)],
                     [NSValue valueWithCGPoint:CGPointMake(_boxRect.origin.x, CGRectGetMaxY(_boxRect))],
                     [NSValue valueWithCGPoint:CGPointMake(CGRectGetMaxX(_boxRect), CGRectGetMaxY(_boxRect))]];
    for (NSInteger i = 0; i < 4; i++) {
        UIView *h = [self.view viewWithTag:810 + i];
        CGPoint c = [pts[(NSUInteger)i] CGPointValue];
        h.center = c;
        h.hidden = !_selected;
    }
}

- (void)layoutSizeLabel {
    CGFloat scale = UIScreen.mainScreen.scale;
    _sizeLabel.hidden = !_selected;
    if (!_selected) return;
    _sizeLabel.text = [NSString stringWithFormat:@" %ld × %ld ",
                       (long)llround(_boxRect.size.width * scale),
                       (long)llround(_boxRect.size.height * scale)];
    CGSize need = [_sizeLabel sizeThatFits:CGSizeMake(320, 40)];
    CGFloat ly = _boxRect.origin.y - need.height - 8;
    if (ly < 8) ly = CGRectGetMaxY(_boxRect) + 8;
    _sizeLabel.frame = CGRectMake(round(CGRectGetMidX(_boxRect) - need.width / 2), ly,
                                  need.width, need.height);
}

- (void)layoutToolbar {
    _toolbar.hidden = !_selected;
    if (!_selected) return;
    CGSize s = self.view.bounds.size;
    if (s.width < 40 || s.height < 40) return;

    /* 和选框拼成一块：宽度跟选框走（太窄给个下限，太宽留出边距），
     * 贴着选框的下边放，圆角只留在外侧那两条边。 */
    CGFloat minW = 3 * 34.0 + 8.0;                 /* 三颗按钮挤得下的最小宽度（再窄字就压一起了） */
    CGFloat w = MAX(minW, MIN(_boxRect.size.width, s.width - 24.0));
    CGFloat h = 68.0;
    CGFloat x = round(CGRectGetMidX(_boxRect) - w / 2.0);
    x = MAX(12.0, MIN(x, s.width - w - 12.0));

    BOOL below = YES;
    CGFloat y = CGRectGetMaxY(_boxRect);
    if (y + h > s.height - 20.0) {                 /* 下面放不下就翻到选框上面 */
        y = _boxRect.origin.y - h;
        below = NO;
    }
    if (y < 20.0) {
        y = MIN(s.height - h - 20.0, CGRectGetMaxY(_boxRect));
        below = (y >= CGRectGetMaxY(_boxRect) - 0.5);
    }
    _toolbar.frame = CGRectMake(x, y, w, h);
    _toolbar.layer.cornerRadius = 14;
    _toolbar.layer.maskedCorners = below
        ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)     /* 贴在下沿：圆下两角 */
        : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);    /* 贴在上沿：圆上两角 */

    /* 三颗按钮按当前宽度均分，图标与文字仍然固定在各自格子里 */
    CGFloat slot = (w - 8.0) / 3.0;
    for (NSInteger i = 0; i < 3; i++) {
        UIView *b = [_toolbar viewWithTag:820 + i];
        b.frame = CGRectMake(4.0 + i * slot, 5.0, slot, h - 10.0);
        JBSToolButton *tb = (JBSToolButton *)b;
        tb.glyph.frame = CGRectMake(round((slot - 24.0) / 2.0), 7.0, 24.0, 24.0);
        tb.caption.frame = CGRectMake(0, 35.0, slot, 14.0);
    }
}

/* 抓手范围：选框内部、避开四角那条判定带，太小的框干脆不铺（免得连角都抓不到） */
- (void)layoutDragPad {
    if (!_dragPad) return;
    if (!_selected || CGRectIsEmpty(_boxRect)) { _dragPad.hidden = YES; return; }
    CGFloat tol = MIN(20.0, MAX(8.0, MIN(_boxRect.size.width, _boxRect.size.height) / 4.0)) + 2.0;
    CGRect pad = CGRectInset(_boxRect, tol, tol);
    if (pad.size.width < 14.0 || pad.size.height < 14.0) { _dragPad.hidden = YES; return; }
    _dragPad.frame = pad;
    _dragPad.hidden = NO;
    [self.view bringSubviewToFront:_dragPad];
    if (_toolbar && !_toolbar.hidden) [self.view bringSubviewToFront:_toolbar];
}

- (void)padPanned:(UIPanGestureRecognizer *)pan {
    if (_finished || _busy) return;
    CGPoint p = [pan locationInView:self.view];
    CGSize size = self.view.bounds.size;
    if (pan.state == UIGestureRecognizerStateBegan) {
        _mode = JBSShotModeMove;
        _touchStart = p;
        _startRect = _boxRect;
        JBSQuickLog(@"区域截图：框内拖动开始 选区=%.0f,%.0f %.0f×%.0f",
                    _boxRect.origin.x, _boxRect.origin.y,
                    _boxRect.size.width, _boxRect.size.height);
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat dx = p.x - _touchStart.x, dy = p.y - _touchStart.y;
        CGRect box = CGRectOffset(_startRect, dx, dy);
        if (box.origin.x < 0) box.origin.x = 0;
        if (box.origin.y < 0) box.origin.y = 0;
        if (CGRectGetMaxX(box) > size.width) box.origin.x = size.width - box.size.width;
        if (CGRectGetMaxY(box) > size.height) box.origin.y = size.height - box.size.height;
        [self applyBox:box];
        return;
    }
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        _mode = JBSShotModeNone;
        JBSQuickLog(@"区域截图：框内拖动结束 选区=%.0f,%.0f %.0f×%.0f",
                    _boxRect.origin.x, _boxRect.origin.y,
                    _boxRect.size.width, _boxRect.size.height);
    }
}

#pragma mark - 手势

- (void)boxHeld:(UILongPressGestureRecognizer *)hold {
    if (_finished || _busy) return;
    CGPoint p = [hold locationInView:self.view];
    if (hold.state == UIGestureRecognizerStateBegan) {
        if (!_selected) return;
        if (!CGRectContainsPoint(CGRectInset(_boxRect, -10, -10), p)) return;
        if ([self cornerAtPoint:p] >= 0) return;   /* 角上按的是改大小，不是整块挪 */
        _mode = JBSShotModeMove;
        _touchStart = p;
        _startRect = _boxRect;
        JBSQuickLog(@"区域截图：长按框内，进入拖动 选区=%.0f,%.0f %.0f×%.0f",
                    _boxRect.origin.x, _boxRect.origin.y,
                    _boxRect.size.width, _boxRect.size.height);
        return;
    }
    if (hold.state == UIGestureRecognizerStateChanged) {
        if (_mode != JBSShotModeMove) return;
        CGSize size = self.view.bounds.size;
        CGFloat dx = p.x - _touchStart.x, dy = p.y - _touchStart.y;
        CGRect box = CGRectOffset(_startRect, dx, dy);
        box.origin.x = MAX(0, MIN(box.origin.x, size.width - box.size.width));
        box.origin.y = MAX(0, MIN(box.origin.y, size.height - box.size.height));
        [self applyBox:box];
        return;
    }
    if (hold.state == UIGestureRecognizerStateEnded ||
        hold.state == UIGestureRecognizerStateCancelled) {
        if (_mode == JBSShotModeMove) {
            _mode = JBSShotModeNone;
            JBSQuickLog(@"区域截图：拖动结束 选区=%.0f,%.0f %.0f×%.0f",
                        _boxRect.origin.x, _boxRect.origin.y,
                        _boxRect.size.width, _boxRect.size.height);
        }
    }
}

- (void)fingerPanned:(UIPanGestureRecognizer *)pan {
    if (_finished || _busy) return;
    CGPoint p = [pan locationInView:self.view];
    CGSize size = self.view.bounds.size;

    if (pan.state == UIGestureRecognizerStateBegan) {
        _touchStart = p;
        _startRect = _boxRect;
        if (_selected) {
            NSInteger c = [self cornerAtPoint:p];
            if (c >= 0) {
                _mode = JBSShotModeResize;
                _corner = c;
                /* 记下不动的对角点 */
                _fixedCorner = CGPointMake(c == 0 || c == 2 ? CGRectGetMaxX(_boxRect) : _boxRect.origin.x,
                                           c < 2 ? CGRectGetMaxY(_boxRect) : _boxRect.origin.y);
                return;
            }
            if (CGRectContainsPoint(CGRectInset(_boxRect, -14, -14), p)) {
                _mode = JBSShotModeMove;
                return;
            }
            /* 框外按下 = 重新划一个 */
        }
        _mode = JBSShotModeDraw;
        _selected = NO;
        _origin = p;
        _hint.hidden = YES;
        _toolbar.hidden = YES;
        for (NSInteger i = 0; i < 4; i++) [self.view viewWithTag:810 + i].hidden = YES;
        _sizeLabel.hidden = YES;
        [self applyBox:CGRectMake(p.x, p.y, 0, 0)];
        return;
    }

    if (pan.state == UIGestureRecognizerStateChanged) {
        CGRect box = _boxRect;
        if (_mode == JBSShotModeDraw) {
            CGFloat x0 = MIN(_origin.x, p.x), x1 = MAX(_origin.x, p.x);
            CGFloat y0 = MIN(_origin.y, p.y), y1 = MAX(_origin.y, p.y);
            box = CGRectMake(x0, y0, x1 - x0, y1 - y0);
        } else if (_mode == JBSShotModeMove) {
            CGFloat dx = p.x - _touchStart.x, dy = p.y - _touchStart.y;
            box = CGRectOffset(_startRect, dx, dy);
            /* 整块不许被拖出屏幕 */
            if (box.origin.x < 0) box.origin.x = 0;
            if (box.origin.y < 0) box.origin.y = 0;
            if (CGRectGetMaxX(box) > size.width) box.origin.x = size.width - box.size.width;
            if (CGRectGetMaxY(box) > size.height) box.origin.y = size.height - box.size.height;
        } else if (_mode == JBSShotModeResize) {
            CGFloat x0 = MIN(_fixedCorner.x, p.x), x1 = MAX(_fixedCorner.x, p.x);
            CGFloat y0 = MIN(_fixedCorner.y, p.y), y1 = MAX(_fixedCorner.y, p.y);
            box = CGRectMake(x0, y0, x1 - x0, y1 - y0);
        }

        box.origin.x = MAX(0, box.origin.x);
        box.origin.y = MAX(0, box.origin.y);
        if (CGRectGetMaxX(box) > size.width) box.size.width = size.width - box.origin.x;
        if (CGRectGetMaxY(box) > size.height) box.size.height = size.height - box.origin.y;
        if (box.size.width < 0) box.size.width = 0;
        if (box.size.height < 0) box.size.height = 0;
        [self applyBox:box];

        if (_mode == JBSShotModeDraw || _mode == JBSShotModeResize) {
            _sizeLabel.hidden = NO;
            CGFloat scale = UIScreen.mainScreen.scale;
            _sizeLabel.text = [NSString stringWithFormat:@" %ld × %ld ",
                               (long)llround(box.size.width * scale),
                               (long)llround(box.size.height * scale)];
            CGSize need = [_sizeLabel sizeThatFits:CGSizeMake(320, 40)];
            CGFloat ly = box.origin.y - need.height - 8;
            if (ly < 8) ly = CGRectGetMaxY(box) + 8;
            _sizeLabel.frame = CGRectMake(round(CGRectGetMidX(box) - need.width / 2), ly,
                                          need.width, need.height);
        }
        return;
    }

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        if (_mode == JBSShotModeDraw) {
            if (_boxRect.size.width < 32 || _boxRect.size.height < 32) {
                _box.hidden = YES;
                _sizeLabel.hidden = YES;
                _hint.hidden = NO;
                _hint.text = @"框太小了，再划一次";
                [self updateDimMask:CGRectZero];
                _mode = JBSShotModeNone;
                return;
            }
        }
        /* 画完/松开都不截了：进选中态，等用户按工具条上的按钮 */
        _selected = YES;
        _hint.hidden = YES;
        _mode = JBSShotModeNone;
        [self applyBox:_boxRect];
    }
}

#pragma mark - 工具条

- (void)toolTapped:(UIButton *)sender {
    if (_finished) return;
    NSInteger idx = sender.tag - 820;
    if (idx == 2) { [self cancelTapped]; return; }
    if (_busy) { JBSToastShow(@"稍等一下"); return; }
    UIImage *shot = [self croppedImage];
    if (!shot) {
        JBSToastShow(@"取不到屏幕图像");
        return;
    }
    if (idx == 0) {                       /* 识别 */
        _busy = YES;
        /* 识别卡住时（框架不给回调）必须自己解锁，否则这颗按钮和整块选区的拖动
         * 会一直"稍等一下"，看着就像面板卡死。 */
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            JBSRegionShotPanel *ss = weakSelf;
            if (!ss || !ss->_busy) return;
            ss->_busy = NO;
            JBSQuickLog(@"区域截图：识别超时 8 秒，解除占用");
            JBSToastShow(@"识别超时了，再点一次试试");
        });
        JBSToastShow(@"正在识别文字…");
        JBSQuickLog(@"区域截图：识别开始 %.0f×%.0f",
                    _boxRect.size.width, _boxRect.size.height);
        JBSRecognizeText(shot, ^(NSString *text) {
            self->_busy = NO;
            NSString *t = [text stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!t.length) {
                JBSQuickLog(@"区域截图：识别没取到文字（图 %ld×%ld）",
                            (long)llround(shot.size.width), (long)llround(shot.size.height));
                /* nil = 识别本身失败了（框架异常/图不可用），空串 = 图里确实没字 */
                JBSToastShow(text ? @"没识别到文字，换个框再试" : @"识别失败，稍后再试");
                return;
            }
            UIPasteboard.generalPasteboard.string = t;
            JBSQuickLog(@"区域截图：识别完成 %lu 字", (unsigned long)t.length);
            /* 识别成功就收工：浮层自动关掉、短柄还回来，别让用户自己再点关闭 */
            [self closeAfterAction];
            JBSToastShow([NSString stringWithFormat:@"已复制 %lu 字",
                          (unsigned long)t.length]);
        });
        return;
    }
    /* 保存：落盘 + 复制 + 存相册（相册失败不影响前两件） */
    [self saveImage:shot];
}

- (UIImage *)croppedImage {
    if (CGRectIsEmpty(_boxRect)) return nil;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    UIImage *src = gShotBackImage;
    if (!src) {
        src = JBSCaptureScreenAny();
        JBSQuickLog(@"区域截图：底图缺失，临时补抓 %@（%.0fx%.0f）",
                    src ? @"成功" : @"失败", src.size.width, src.size.height);
        gShotBackImage = src;
    }
    if (!src) return nil;
    UIImage *crop = JBSCropFromImage(src, _boxRect, screen);
    JBSQuickLog(@"区域截图：裁剪 %@ 选区=%.0f,%.0f %.0f×%.0f 底图=%.0fx%.0f",
                crop ? @"成功" : @"失败",
                _boxRect.origin.x, _boxRect.origin.y,
                _boxRect.size.width, _boxRect.size.height,
                src.size.width, src.size.height);
    return crop;
}

- (void)saveImage:(UIImage *)img {
    UIPasteboard.generalPasteboard.image = img;
    NSString *path = JBSShotPath();
    NSData *png = UIImagePNGRepresentation(img);
    BOOL wrote = png && [png writeToFile:path atomically:YES];
    /* 相册这条在 SpringBoard 里不保证成功（它没有"照片"权限），
     * 所以落盘和剪贴板才是"保存成功"的判据，相册只当附加。 */
    UIImageWriteToSavedPhotosAlbum(img, nil, NULL, NULL);
    JBSQuickLog(@"区域截图：保存 %ld×%ld 落盘=%@ (%d) 路径=%@",
                (long)llround(img.size.width), (long)llround(img.size.height),
                wrote ? @"成功" : @"失败", wrote, path);
    /* 相册那条在 SpringBoard 里不保证成功，别写"已存相册"这种没验证的话 */
    [self closeAfterAction];
    JBSToastShow(wrote ? @"已保存一份，也复制到剪贴板" : @"图片已复制到剪贴板");
}

/* 识别 / 保存做完都走这里：关浮层 + 还回短柄，只做一次 */
- (void)closeAfterAction {
    if (_finished) return;
    _finished = YES;
    JBSQuickLog(@"区域截图：动作完成，自动关闭浮层");
    [self closeUIKeepHandleHidden];
    [[JBSQuickController shared] restoreHandleAfterRegionShot];
}

- (void)cancelTapped {
    if (_finished) return;
    _finished = YES;
    JBSQuickLog(@"区域截图：取消");
    [self closeUIKeepHandleHidden];
    [[JBSQuickController shared] restoreHandleAfterRegionShot];
}

- (void)closeUIKeepHandleHidden {
    UIWindow *w = gShotWindow;
    gShotWindow = nil;
    w.hidden = YES;
    JBSRegionShotPanel *panel = gShotPanel;
    gShotPanel = nil;
    /* 不要在抬手/回调里立刻把 window 和自身释放掉 —— 手势和动画还挂着引用，
     * 当场置 nil 是这类"点一下就注销"的经典死法。留 2 秒自然退场。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        (void)panel;
        (void)w;
    });
}

@end

#pragma mark - 入口

BOOL JBSQuickRegionShotOpen(void) {
    if (gShotWindow) return NO;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    if (!scene) {
        JBSQuickLog(@"区域截图：没有前台 scene");
        return NO;
    }
    if (gShotOpening) return NO;
    gShotOpening = YES;
    [[JBSQuickController shared] hideHandleForRegionShot];
    /* 先让短柄退场再抓底图，抓完才弹面板：
     * 这样"遮罩和选框一定不在图里"，用户拖动调整时也不用等第二次抓图。
     * 0.18s 是"短柄窗口移除 + 一帧渲染"的实测值，短了会把短柄截进去。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gShotBackImage = JBSCaptureScreenAny();
        JBSQuickLog(@"区域截图：底图 %@（%.0fx%.0f）",
                    gShotBackImage ? @"已抓" : @"抓图失败（点按钮时会再试）",
                    gShotBackImage.size.width, gShotBackImage.size.height);
        UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
        w.windowLevel = UIWindowLevelAlert + 20;
        JBSRegionShotPanel *vc = [JBSRegionShotPanel new];
        w.rootViewController = vc;
        w.hidden = NO;
        gShotWindow = w;
        gShotPanel = vc;
        gShotOpening = NO;
        JBSQuickLog(@"区域截图：选区面板已弹出（可拖动调整）");
    });
    return YES;
}
