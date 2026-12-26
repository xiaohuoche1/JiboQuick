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
#include <spawn.h>
#include <unistd.h>
#include <sys/stat.h>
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

/* 区域截图收尾：裁剪图只是给识别/保存用的中间件，关了浮层就清掉；
 * 保留最新 1 张，方便刚保存完还想看的那一下。 */
static void JBSShotsPurgeAfterRegionShot(void) { JBSShotsPurge(1); }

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
    size_t w = (size_t)MAX(1.0, round(size.width * scale));
    size_t h = (size_t)MAX(1.0, round(size.height * scale));
    if (w > 4096) { h = h * 4096 / w; w = 4096; }
    if (h > 4096) { w = w * 4096 / h; h = 4096; }
    /* 自己建位图上下文：位深 8、无 alpha（NoneSkipLast）。
     * 用 UIGraphicsImageRenderer 就算 opaque=YES，出来的 CGImage 仍是 alpha=6（premultipliedLast），
     * 而 Accurate 档的神经网络对带 alpha 的图会直接报 Error computing NN outputs。 */
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrderDefault);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h));
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    UIGraphicsPushContext(ctx);
    [img drawInRect:CGRectMake(0, 0, (CGFloat)w, (CGFloat)h)];
    UIGraphicsPopContext();
    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cg) return nil;
    UIImage *out = [UIImage imageWithCGImage:cg scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return out;
}

/* 跑一次识别；出错时把错误描述带出去，返回 nil。没有字时返回空串。
 * revision 必须能显式指定：iOS 16 上默认是 rev3，rev3 的中文模型在部分机型上没落地，
 * 一 perform 就报 Error computing NN outputs；退回 rev2 往往就正常。 */
static NSString *JBSVisionTextOnce(UIImage *img, NSInteger level, NSArray<NSString *> *langs,
                                   NSInteger revision, BOOL cpuOnly, NSString **errOut) {
    NSError *err = nil;
    VNImageRequestHandler *handler =
        [[VNImageRequestHandler alloc] initWithCGImage:img.CGImage options:@{}];
    if (!handler) { if (errOut) *errOut = @"handler 建不起来"; return nil; }
    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
    if (revision > 0) {
        @try { req.revision = (NSUInteger)revision; } @catch (id e) {}
    }
    /* 强制 CPU 推理：SpringBoard 里 ANE/GPU 那条路直接 NN 报错，
     * 换成纯 CPU 常常就能过（Vision 的 usesCPUOnly 就是干这个的）。 */
    @try { req.usesCPUOnly = cpuOnly; } @catch (id e) {}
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

/* ---- 跨进程取字：走系统剪贴板 ----
 * 为什么不用文件：注入 App 的 dylib 跑在 App 沙盒里，
 * /var/mobile/Library/JiboQuick 那条路它读不了也写不了（1.3.94/1.3.95 两次都栽在这），
 * 表现就是"App 侧一直没应答"，桌面只能退回本进程 Fast 档 —— 汉字全变字母。
 * 剪贴板是系统服务，两边都能用，而且「识别」本来最后就是把文字放进剪贴板，
 * 语义上也对得上：这边先把图放进去，App 侧认出文字后把带标记的文字放回来。 */
static NSString *const kJBSOCRRequestNotify = @"com.jiboteng.quick/ocr.request";
static NSString *const kJBSOCRMarker = @"#JQOCR#";

/* 图放进剪贴板 + 通知 App 侧来取 */
static BOOL JBSOCRPostPasteboard(UIImage *img) {
    NSData *png = UIImagePNGRepresentation(img);
    if (!png.length) return NO;
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    pb.items = @[@{@"public.png": png}];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kJBSOCRRequestNotify,
                                         NULL, NULL, true);
    JBSQuickLog(@"区域截图：取字请求已放进剪贴板 图=%.0fx%.0f %ld 字节",
                img.size.width, img.size.height, (long)png.length);
    return YES;
}

/* 等 App 侧把 "#JQOCR#文字" 放回剪贴板；等不到返回 NO */
static void JBSOCRPollPasteboard(NSTimeInterval deadline,
                                 void (^done)(NSString *text, BOOL resolved)) {
    NSString *str = UIPasteboard.generalPasteboard.string;
    if ([str hasPrefix:kJBSOCRMarker]) {
        NSString *body = [str substringFromIndex:kJBSOCRMarker.length];
        JBSQuickLog(@"区域截图：App 侧取字回来了 %lu 字（剪贴板）", (unsigned long)body.length);
        if ([body hasPrefix:@"ERR:"]) {
            JBSQuickLog(@"区域截图：App 侧取字失败：%@",
                        [body substringFromIndex:4]);
            if (done) done(nil, YES);
            return;
        }
        if (done) done(body, YES);
        return;
    }
    if ([NSDate date].timeIntervalSince1970 >= deadline) {
        if (done) done(nil, NO);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ JBSOCRPollPasteboard(deadline, done); });
}

/* ---- 取字守护进程：/usr/bin/jqocr ----
 * SpringBoard 里 Accurate 档的神经网络推理反复失败（真机日志：Error computing NN outputs.），
 * App 侧又被沙盒挡住不应答。守护进程是 root LaunchDaemon，不受这两件事影响。
 * 协议见 Sources/jqocr.m：写 req-<id>.png，读 res-<id>.txt。 */
static NSString *const kJBSOCRDaemonDir = @"/var/mobile/Library/JiboQuick/ocr";

static NSString *JBSOCRDaemonPost(UIImage *img) {
    NSData *png = UIImagePNGRepresentation(img);
    if (!png.length) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kJBSOCRDaemonDir withIntermediateDirectories:YES
                   attributes:nil error:NULL];
    NSString *ident = [NSString stringWithFormat:@"%.0f-%d",
                       [NSDate date].timeIntervalSince1970 * 1000.0, (int)(getpid() & 0xffff)];
    NSString *tmp = [kJBSOCRDaemonDir stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".req-%@.tmp", ident]];
    NSString *dst = [kJBSOCRDaemonDir stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"req-%@.png", ident]];
    if (![png writeToFile:tmp atomically:NO]) return nil;
    [fm removeItemAtPath:dst error:NULL];
    if (![fm moveItemAtPath:tmp toPath:dst error:NULL]) {
        [fm removeItemAtPath:tmp error:NULL];
        return nil;
    }
    JBSQuickLog(@"区域截图：取字请求已交给守护进程 %@ 图=%.0fx%.0f %ld 字节",
                ident, img.size.width, img.size.height, (long)png.length);
    return ident;
}

/* 把守护进程自己的日志尾巴抄进插件日志：用户只发插件日志就能看到对面发生了什么 */
static void JBSOCRDaemonDumpTail(void) {
    NSString *p = [kJBSOCRDaemonDir stringByAppendingPathComponent:@"daemon.log"];
    NSString *all = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL];
    if (!all.length) { JBSQuickLog(@"区域截图：守护进程日志为空/不存在（%@）", p); return; }
    NSArray<NSString *> *lines = [all componentsSeparatedByString:@"\n"];
    NSUInteger n = lines.count;
    NSUInteger from = n > 6 ? n - 6 : 0;
    for (NSUInteger i = from; i < n; i++) {
        if (lines[i].length) JBSQuickLog(@"守护进程日志| %@", lines[i]);
    }
}

static void JBSOCRDaemonPoll(NSString *ident, NSTimeInterval deadline,
                             void (^done)(NSString *text, BOOL resolved)) {
    NSString *path = [kJBSOCRDaemonDir stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"res-%@.txt", ident]];
    NSString *body = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding error:NULL];
    static NSString *loggedBusyFor = nil;
    if (!body) {
        NSString *busy = [kJBSOCRDaemonDir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"busy-%@.txt", ident]];
        if ([loggedBusyFor isEqualToString:ident] == NO &&
            [[NSFileManager defaultManager] fileExistsAtPath:busy]) {
            loggedBusyFor = ident;
            JBSQuickLog(@"区域截图：守护进程已接单 %@（正在识别）", ident);
        }
    }
    if (body) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
        if ([body hasPrefix:@"ERR:"]) {
            JBSQuickLog(@"区域截图：守护进程取字失败：%@", [body substringFromIndex:4]);
            if (done) done(nil, YES);
            return;
        }
        JBSQuickLog(@"区域截图：守护进程取字回来了 %lu 字", (unsigned long)body.length);
        if (done) done(body, YES);
        return;
    }
    if ([NSDate date].timeIntervalSince1970 >= deadline) {
        JBSQuickLog(@"区域截图：守护进程没应答（等不到 res-%@.txt）", ident);
        JBSOCRDaemonDumpTail();
        if (done) done(nil, NO);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ JBSOCRDaemonPoll(ident, deadline, done); });
}

/* 本进程识别。顺序按"能不能出汉字"排，不按档位排：
 *   rev2 + zh（最稳，老中文模型随系统内置）
 *   rev3 + zh（iOS16 默认新版，模型缺失时会 NN outputs 报错）
 *   rev2 默认语言
 *   Fast（不支持中文，只兜英文/数字）
 * 返回 text（无字时是空串），hadError 表示四次里有几次真抛错。 */
static void JBSRecognizeTextLocalFull(UIImage *img, void (^done)(NSString *text, BOOL hadError)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *work = JBSOCRPreparedImage(img) ?: img;
        JBSQuickLog(@"区域截图：本进程识别 图=%.0fx%.0f alpha=%d",
                    work.size.width, work.size.height,
                    (int)CGImageGetAlphaInfo(work.CGImage));
        /* SpringBoard 里不要再试 Accurate：真机日志（1.3.98）
         *   本进程识别 Accurate-rev2-中英 错误=Error computing NN outputs.
         * 紧接着就是「=== 季伯快捷 载入 ===」—— 整个 SpringBoard 被这条推理带走重启了。
         * 也就是说 Accuracy 档在这个宿主里不只是认不出字，还会崩进程。
         * 所以本进程只保留 Fast（传统 CPU 识别，能出英文数字，不会崩），
         * 汉字交给 jqocr 守护进程。 */
        NSArray *attempts = @[
            @{@"lv": @(VNRequestTextRecognitionLevelFast), @"name": @"Fast", @"rev": @0, @"cpu": @NO},
        ];
        NSString *out = nil;
        BOOL anyRan = NO;
        for (NSDictionary *a in attempts) {
            NSString *err = nil;
            NSString *text = nil;
            @try {
                text = JBSVisionTextOnce(work, [a[@"lv"] integerValue], a[@"langs"],
                                         [a[@"rev"] integerValue], [a[@"cpu"] boolValue], &err);
            } @catch (id e) {
                err = [e description] ?: @"异常";
            }
            JBSQuickLog(@"区域截图：本进程识别 %@ 字=%lu 错误=%@", a[@"name"],
                        (unsigned long)text.length, err.length ? err : @"无");
            if (!err.length) anyRan = YES;
            if (text.length) { out = text; break; }
        }
        NSString *result = out;
        BOOL hadError = !anyRan;
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(result, hadError); });
    });
}

static void JBSRecognizeTextLocal(UIImage *img, void (^done)(NSString *text)) {
    JBSRecognizeTextLocalFull(img, ^(NSString *text, BOOL hadError) {
        if (done) done(text);
    });
}

/* 取字总入口。顺序变了，因为 1.3.98 的日志证明了一件事：
 *   在 SpringBoard 里跑 Accurate 会把整个进程带走重启。
 * 所以：
 *   1. jqocr 守护进程（Accurate 中文只有它能跑）
 *   2. 失败了就试着把它拉起来，再等一轮
 *   3. App 侧剪贴板通道（历史无效，留着兜底）
 *   4. 本进程 Fast（只认英文数字，最后一步，不会再崩）
 */
static BOOL JBSOCRDaemonAlive(void) {
    NSString *p = [kJBSOCRDaemonDir stringByAppendingPathComponent:@"alive"];
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:p error:NULL];
    NSDate *m = attr[NSFileModificationDate];
    if (!m) return NO;
    return -[m timeIntervalSinceNow] < 15.0;
}

/* SpringBoard 不一定有权力 exec，试一次，日志里记结果 */
/* 自己这个 dylib 装在哪，就从哪推根目录：
 *   无根 = /var/jb/Library/MobileSubstrate/DynamicLibraries/JiboQuick.dylib → /var/jb
 *   隐根 = /.jbroot-xxxx/...                                            → 对应 jbroot
 * 以前写死 /var/jb，隐根机器上 access 直接 errno=2（文件不存在），白等。 */
static BOOL JBSToolPath(char *out, size_t cap) {
    Dl_info info;
    if (!dladdr((const void *)(const void *)&JBSToolPath, &info) || !info.dli_fname) return NO;
    char buf[PATH_MAX];
    strlcpy(buf, info.dli_fname, sizeof(buf));
    char *cut = strstr(buf, "/Library/MobileSubstrate/");
    if (!cut) return NO;
    *cut = 0;
    snprintf(out, cap, "%s/usr/bin/jqocr", buf);
    return YES;
}

static BOOL JBSOCRDaemonSpawn(void) {
    char derived[PATH_MAX] = {0};
    BOOL hasDerived = JBSToolPath(derived, sizeof(derived));
    const char *paths[3];
    int n = 0;
    if (hasDerived) { paths[n++] = derived; JBSQuickLog(@"区域截图：守护进程按自身路径推 %s", derived); }
    paths[n++] = "/var/jb/usr/bin/jqocr";
    paths[n++] = "/usr/bin/jqocr";
    for (int i = 0; i < n; i++) {
        int ax = access(paths[i], X_OK);
        JBSQuickLog(@"区域截图：守护进程路径 %s 可执行=%d errno=%d", paths[i], ax == 0, errno);
        if (ax != 0) continue;
        pid_t pid = 0;
        const char *argv[] = {paths[i], NULL};
        int rc = posix_spawn(&pid, paths[i], NULL, NULL, (char *const *)argv, NULL);
        JBSQuickLog(@"区域截图：尝试拉起守护进程 %s rc=%d errno=%d", paths[i], rc, errno);
        if (rc == 0) return YES;
    }
    JBSQuickLog(@"区域截图：守护进程没起来（launchd 没加载，或沙盒挡住 exec）");
    return NO;
}

/* ---- Live Text（VisionKit 的 VKCImageAnalyzer）----
 * 和 VNRecognizeTextRequest 是两条不同的道：实况文本这套在系统里是给普通 App 用的，
 * 中文（简体/繁体）都吃，而且不需要我们在 SpringBoard 里自己喂神经网络。
 * Snapper 3 那种"精确档在越狱上跑不动"的坑，就是为了绕开 SB 里的 Vision 推理。 */
static void JBSVKRecognize(UIImage *img, void (^done)(NSString *text, BOOL ok)) {
    if (!img) { if (done) done(nil, NO); return; }
    Class reqCls = NSClassFromString(@"VKCImageAnalyzerRequest");
    Class anCls = NSClassFromString(@"VKCImageAnalyzer");
    if (!reqCls || !anCls) {
        if (!NSClassFromString(@"VKCImageAnalyzer")) {
            dlopen("/System/Library/Frameworks/VisionKit.framework/VisionKit", RTLD_LAZY);
            reqCls = NSClassFromString(@"VKCImageAnalyzerRequest");
            anCls = NSClassFromString(@"VKCImageAnalyzer");
        }
    }
    if (!reqCls || !anCls) {
        JBSQuickLog(@"区域截图：Live Text 类没找到，跳过");
        if (done) done(nil, NO);
        return;
    }
    id req = nil;
    @try {
        /* requestType 1 = 文字分析（VisionKit 的 VKAnalysisType 里文本那档） */
        SEL sel = NSSelectorFromString(@"initWithImage:requestType:");
        if (![reqCls instancesRespondToSelector:sel]) {
            JBSQuickLog(@"区域截图：Live Text 请求类签名不符，跳过");
            if (done) done(nil, NO);
            return;
        }
        NSMethodSignature *sig = [reqCls instanceMethodSignatureForSelector:sel];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        id alloc = [reqCls alloc];
        [inv setTarget:alloc];
        [inv setSelector:sel];
        [inv setArgument:&img atIndex:2];
        NSInteger type = 1;
        [inv setArgument:&type atIndex:3];
        [inv invoke];
        [inv getReturnValue:&req];
    } @catch (id e) {
        JBSQuickLog(@"区域截图：Live Text 请求建不起来 %@", e);
        if (done) done(nil, NO);
        return;
    }
    if (!req) { if (done) done(nil, NO); return; }
    id analyzer = nil;
    @try { analyzer = [anCls new]; } @catch (id e) { analyzer = nil; }
    if (!analyzer) {
        JBSQuickLog(@"区域截图：Live Text 分析器建不起来，跳过");
        if (done) done(nil, NO);
        return;
    }
    /* 1.3.103 那句"签名不符"是猜错了方法名：真实名字不是 processRequest:progress:completion:。
     * 这里不再瞎猜，直接把运行时方法表里所有 process* 的名字打出来，并按名字前缀挑。 */
    SEL proc = NULL;
    {
        NSArray *known = @[@"processRequest:progress:completion:",
                           @"processRequest:progressHandler:completionHandler:",
                           @"processRequest:completion:"];
        for (NSString *n in known) {
            SEL c = NSSelectorFromString(n);
            if ([analyzer respondsToSelector:c]) { proc = c; break; }
        }
    }
    if (!proc) {
        /* 连同父类一起翻方法表，只认「参数 ≥4（self,_cmd,请求,回调）」的入口 */
        NSMutableArray *names = [NSMutableArray array];
        for (Class c = [analyzer class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
            unsigned int cnt = 0;
            Method *ms = class_copyMethodList(c, &cnt);
            for (unsigned int i = 0; i < cnt; i++) {
                NSString *nm = NSStringFromSelector(method_getName(ms[i]));
                if (![nm hasPrefix:@"process"] && ![nm hasPrefix:@"analyze"]) continue;
                [names addObject:nm];
                if (!proc && method_getNumberOfArguments(ms[i]) >= 4) proc = method_getName(ms[i]);
            }
            if (ms) free(ms);
        }
        JBSQuickLog(@"区域截图：Live Text 方法表 process/analyze=%lu [%@]",
                    (unsigned long)names.count, [names componentsJoinedByString:@" | "]);
    }
    if (!proc) {
        JBSQuickLog(@"区域截图：Live Text 找不到分析入口，跳过");
        if (done) done(nil, NO);
        return;
    }
    JBSQuickLog(@"区域截图：Live Text 分析入口=%@", NSStringFromSelector(proc));
    JBSQuickLog(@"区域截图：Live Text 开始分析 图=%.0fx%.0f", img.size.width, img.size.height);
    __block BOOL finished = NO;
    void (^finish)(NSString *, BOOL) = ^(NSString *t, BOOL ok) {
        if (finished) return;
        finished = YES;
        if (done) done(t, ok);
    };
    @try {
        NSMethodSignature *sig = [analyzer methodSignatureForSelector:proc];
        NSUInteger na = sig.numberOfArguments;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setTarget:analyzer];
        [inv setSelector:proc];
        [inv setArgument:&req atIndex:2];
        /* 中间那些参数（进度回调一类）一律传 nil，最后一个参数放完成回调 */
        id zero = nil;
        for (NSUInteger i = 3; i + 1 < na; i++) [inv setArgument:&zero atIndex:i];
        void (^completion)(id, id) = ^(id analysis, id error) {
            if (error) {
                JBSQuickLog(@"区域截图：Live Text 出错 %@", error);
                finish(nil, NO);
                return;
            }
            NSString *text = nil;
            @try {
                for (NSString *selName in @[@"transcript", @"text", @"recognizedText"]) {
                    SEL s2 = NSSelectorFromString(selName);
                    if ([analysis respondsToSelector:s2]) {
                        id v = [analysis performSelector:s2];
                        if ([v isKindOfClass:[NSString class]] && [v length]) { text = v; break; }
                    }
                }
                if (!text.length) {
                    SEL linesSel = NSSelectorFromString(@"allLineQuads");
                    if ([analysis respondsToSelector:linesSel]) {
                        NSArray *quads = [analysis performSelector:linesSel];
                        NSMutableArray *buf = [NSMutableArray array];
                        for (id q in quads) {
                            SEL qs = NSSelectorFromString(@"string");
                            if ([q respondsToSelector:qs]) {
                                id v = [q performSelector:qs];
                                if ([v isKindOfClass:[NSString class]] && [v length]) [buf addObject:v];
                            }
                        }
                        if (buf.count) text = [buf componentsJoinedByString:@"\n"];
                    }
                }
            } @catch (id e) {
                JBSQuickLog(@"区域截图：Live Text 结果取不出来 %@", e);
            }
            JBSQuickLog(@"区域截图：Live Text 完成 字=%lu", (unsigned long)text.length);
            finish(text.length ? text : nil, text.length > 0);
        };
        if (na > 3) [inv setArgument:&completion atIndex:na - 1];
        [inv invoke];
    } @catch (id e) {
        JBSQuickLog(@"区域截图：Live Text 调用异常 %@", e);
        finish(nil, NO);
        return;
    }
    /* Live Text 偶尔不回调：4 秒兜底，别把识别吊死 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!finished) {
            JBSQuickLog(@"区域截图：Live Text 4 秒没回调");
            finish(nil, NO);
        }
    });
}

static void JBSOCRSendToApp(UIImage *prepared, UIImage *orig, void (^done)(NSString *text)) {
    if (!JBSOCRPostPasteboard(prepared)) { if (done) done(nil); return; }
    NSTimeInterval d = [NSDate date].timeIntervalSince1970 + 3.0;
    JBSOCRPollPasteboard(d, ^(NSString *t, BOOL r) {
        if (r) { if (done) done(t); return; }
        JBSRecognizeTextLocal(orig, done);
    });
}

/* round=0 第一轮等 3.5s；没应答就拉起一次守护进程再来一轮；还不行走 App 兜底 */
void JBSToastShow(NSString *text);

static void JBSOCRSendToDaemon(UIImage *prepared, UIImage *orig, int round,
                               void (^done)(NSString *text)) {
    NSString *ident = JBSOCRDaemonPost(prepared);
    if (!ident) { JBSOCRSendToApp(prepared, orig, done); return; }
    NSTimeInterval deadline = [NSDate date].timeIntervalSince1970 + (round ? 3.0 : 3.5);
    JBSOCRDaemonPoll(ident, deadline, ^(NSString *t, BOOL resolved) {
        if (resolved) {
            if (t.length) { if (done) done(t); return; }
            JBSOCRSendToApp(prepared, orig, done);
            return;
        }
        if (!round && JBSOCRDaemonSpawn()) {
            JBSOCRSendToDaemon(prepared, orig, 1, done);
            return;
        }
        JBSOCRSendToApp(prepared, orig, done);
    });
}

void JBSRecognizeText(UIImage *img, void (^done)(NSString *text)) {
    if (!img || !img.CGImage) { if (done) done(nil); return; }
    UIImage *prepared = JBSOCRPreparedImage(img) ?: img;

    /* 顺序换了：Live Text 放第一位。
     * 理由：它走的是系统给普通 App 用的那条实况文本通道，中文能认，
     * 而且不需要我们在 SpringBoard 里自己跑神经网络（那条路必崩，1.3.98 实锤）。
     * 取字守护进程在不少机器上压根没被 launchd 拉起来（install.log 都没有），
     * 不该再让它挡在最前面干等 3.5 秒。 */
    JBSVKRecognize(prepared, ^(NSString *text, BOOL ok) {
        if (text.length) { if (done) done(text); return; }
        JBSQuickLog(@"区域截图：Live Text 没出字（ok=%d），往下走守护进程", ok);
        BOOL alive = JBSOCRDaemonAlive();
        JBSQuickLog(@"区域截图：守护进程 状态=%@", alive ? @"在跑" : @"没在跑");
        if (alive) { JBSOCRSendToDaemon(prepared, img, 1, done); return; }
        JBSOCRDaemonSpawn();
        JBSOCRSendToApp(prepared, img, done);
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
        /* 角上要真的能抓：以前靠"点是不是落在角的判定区"猜，小框必失手。
         * 现在四个角自己是可交互视图，各带一个 pan，抓谁一目了然。 */
        h.userInteractionEnabled = YES;
        UIPanGestureRecognizer *hp = [[UIPanGestureRecognizer alloc]
                                      initWithTarget:self action:@selector(cornerPanned:)];
        hp.minimumNumberOfTouches = 1;
        hp.maximumNumberOfTouches = 1;
        [h addGestureRecognizer:hp];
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

/* 抓手：铺满整个选框。四角把手压在它上面（角上抓的是改大小），
 * 所以框里随便按住就能整块挪，再不用判断"点会不会被角吃掉"。 */
- (void)layoutDragPad {
    if (!_dragPad) return;
    if (!_selected || CGRectIsEmpty(_boxRect)) { _dragPad.hidden = YES; return; }
    if (_boxRect.size.width < 20.0 || _boxRect.size.height < 20.0) { _dragPad.hidden = YES; return; }
    _dragPad.frame = _boxRect;
    _dragPad.hidden = NO;
    [self.view bringSubviewToFront:_dragPad];
    for (NSInteger i = 0; i < 4; i++) {
        UIView *h = [self.view viewWithTag:810 + i];
        if (h && !h.hidden) [self.view bringSubviewToFront:h];
    }
    if (_sizeLabel && !_sizeLabel.hidden) [self.view bringSubviewToFront:_sizeLabel];
    if (_toolbar && !_toolbar.hidden) [self.view bringSubviewToFront:_toolbar];
}

/* 抓角改大小：手按在哪个角上就动哪个角 */
- (void)cornerPanned:(UIPanGestureRecognizer *)pan {
    if (_finished || _busy) return;
    UIView *h = pan.view;
    NSInteger idx = h.tag - 810;
    if (idx < 0 || idx > 3) return;
    CGPoint p = [pan locationInView:self.view];
    CGSize size = self.view.bounds.size;
    if (pan.state == UIGestureRecognizerStateBegan) {
        _mode = JBSShotModeResize;
        _corner = idx;
        _fixedCorner = CGPointMake((idx == 0 || idx == 2) ? CGRectGetMaxX(_boxRect) : _boxRect.origin.x,
                                   (idx < 2) ? CGRectGetMaxY(_boxRect) : _boxRect.origin.y);
        JBSQuickLog(@"区域截图：抓角 %ld 开始 选区=%.0f,%.0f %.0f×%.0f", (long)idx,
                    _boxRect.origin.x, _boxRect.origin.y,
                    _boxRect.size.width, _boxRect.size.height);
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat x0 = MIN(_fixedCorner.x, p.x), x1 = MAX(_fixedCorner.x, p.x);
        CGFloat y0 = MIN(_fixedCorner.y, p.y), y1 = MAX(_fixedCorner.y, p.y);
        CGRect box = CGRectMake(MAX(0, x0), MAX(0, y0),
                                MIN(size.width, x1) - MAX(0, x0),
                                MIN(size.height, y1) - MAX(0, y0));
        if (box.size.width < 1) box.size.width = 1;
        if (box.size.height < 1) box.size.height = 1;
        [self applyBox:box];
        return;
    }
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        _mode = JBSShotModeNone;
        JBSQuickLog(@"区域截图：抓角结束 选区=%.0f,%.0f %.0f×%.0f",
                    _boxRect.origin.x, _boxRect.origin.y,
                    _boxRect.size.width, _boxRect.size.height);
    }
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
    JBSShotsPurgeAfterRegionShot();
    [self closeUIKeepHandleHidden];
    [[JBSQuickController shared] restoreHandleAfterRegionShot];
}

- (void)cancelTapped {
    if (_finished) return;
    _finished = YES;
    JBSQuickLog(@"区域截图：取消");
    JBSShotsPurgeAfterRegionShot();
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
