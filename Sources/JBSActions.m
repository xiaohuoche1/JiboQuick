#import "JBSRingView.h"
#import "JBSActions.h"
#include <string.h>
#include <dlfcn.h>
#include <stdlib.h>
#import "JBSQuick.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

#pragma mark - scheme 探测

/* LSApplicationWorkspace 是私有类，但它是最可靠的"有没有应用能处理这个 scheme"来源。
 * canOpenURL: 在 iOS 15+ 对未登记 scheme 恒返回 NO（LSApplicationQueriesSchemes 限制），
 * 在 SpringBoard 里虽然带 no-sandbox 不受该限制，但仍不如直接问 LaunchServices 准。 */
static id JBSSSharedWorkspace(void) {
    Class cls = objc_getClass("LSApplicationWorkspace");
    if (!cls) return nil;
    SEL sel = NSSelectorFromString(@"defaultWorkspace");
    if (![cls respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, sel);
}

BOOL JBSSchemeIsAvailable(NSString *scheme) {
    if (!scheme.length) return NO;
    NSString *lower = scheme.lowercaseString;
    /* 核心动作（扫码/付款/乘车）不靠探测结果决定是否显示 ——
     * 探测失败时宁可留着入口让用户点（失败弹提示），
     * 也不要因为探测不准把最常用的入口藏掉。 */
    id ws = JBSSSharedWorkspace();
    if (ws) {
        SEL sel = NSSelectorFromString(@"applicationIsInstalled:");
        if ([ws respondsToSelector:sel]) {
            BOOL (*fn)(id, SEL, NSString *) = (BOOL (*)(id, SEL, NSString *))objc_msgSend;
            @try {
                if (fn(ws, sel, lower)) return YES;
            } @catch (id e) { }
        }
        SEL canSel = NSSelectorFromString(@"canOpenApplication:");
        if ([ws respondsToSelector:canSel]) {
            NSString *probe = [lower stringByAppendingString:@"://"];
            BOOL (*fn2)(id, SEL, NSString *) = (BOOL (*)(id, SEL, NSString *))objc_msgSend;
            @try {
                if (fn2(ws, canSel, probe)) return YES;
            } @catch (id e) { }
        }
    }
    return NO;
}

#pragma mark - 打开

/* 三级回落：
 *   1) LSApplicationWorkspace -openURL:withOptions:（SpringBoard 里最直接，无 alert）
 *   2) LSApplicationWorkspace -openSensitiveURL:withOptions:（部分 scheme 需要它）
 *   3) UIApplication openURL:options:completionHandler:
 * 不要用 openApplicationWithBundleID: —— 那是按 bundle 开应用，不是走 scheme 的深链。 */
static BOOL JBSSpringBoardOpen(NSURL *url) {
    /* 最后一层兜底：SpringBoardServices 的 C 函数。极少数 IPT 限制下
     * LSApplicationWorkspace 的两个方法都返回 NO，但这条还通。 */
    typedef BOOL (*JBSSBSOpenFn)(CFURLRef, Boolean);
    static JBSSBSOpenFn fn = NULL;
    static BOOL looked = NO;
    if (!looked) {
        looked = YES;
        fn = (JBSSBSOpenFn)dlsym(RTLD_DEFAULT, "SBSOpenSensitiveURLAndUnlock");
    }
    if (fn) {
        @try {
            if (fn((__bridge CFURLRef)url, true)) return YES;
        } @catch (id e) { }
    }
    return NO;
}

/* 只发一次跳转请求。
 * 关键教训（1.0.2 真机）：返回值不可信 —— openURL:withOptions: 对 weixin:// 常返 NO
 * 但其实已经拉起微信了，于是我们接着调 openSensitiveURL 又拉一次、SBS 函数再拉一次，
 * 用户看到的就是"扫一扫要打开三次"。所以这里只调一个最可靠的入口，
 * 成败都不再换第二个方法。 */
static BOOL JBSOpenURLString(NSString *urlString) {
    if (!urlString.length) return NO;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { JBSQuickLog(@"动作：URL 非法 %@", urlString); return NO; }

    id ws = JBSSSharedWorkspace();
    SEL sel = NSSelectorFromString(@"openSensitiveURL:withOptions:");
    if (ws && [ws respondsToSelector:sel]) {
        BOOL (*fn)(id, SEL, NSURL *, id) = (BOOL (*)(id, SEL, NSURL *, id))objc_msgSend;
        @try {
            BOOL ok = fn(ws, sel, url, @{});
            JBSQuickLog(@"动作：openSensitiveURL %@ -> %d", urlString, ok);
            if (ok) return YES;
        } @catch (id e) {
            JBSQuickLog(@"动作：openSensitiveURL 抛异常 %@ %@", urlString, e);
        }
    }

    if (JBSSpringBoardOpen(url)) {
        JBSQuickLog(@"动作：SBSOpenSensitiveURLAndUnlock 打开 %@", urlString);
        return YES;
    }
    JBSQuickLog(@"动作：没打开 %@", urlString);
    return NO;
}

BOOL JBSRunQuickAction(JBSQuickAction *action) {
    if (!action) return NO;
    if (action.handler) {
        if (!NSThread.isMainThread) {
            dispatch_async(dispatch_get_main_queue(), action.handler);
        } else {
            action.handler();
        }
        return YES;
    }
    JBSQuickLog(@"动作：执行 %@（%@）", action.identifier, action.title);
    /* 跳转放到后台队列：
     * openURL 是同步 XPC，微信/支付宝冷启动时会把主线程按住几百毫秒，
     * 环的收起动画正卡在这一帧 —— 用户感受就是"点了半天没反应"。
     * 后台线程发跳转，主线程动画一路顺滑，应用该多久起来就多久起来。 */
    NSArray<NSString *> *schemes = action.urlSchemes;
    NSString *ident = action.identifier;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (NSString *scheme in schemes) {
            if (JBSOpenURLString(scheme)) {
                JBSQuickLog(@"动作：成功 %@", scheme);
                return;
            }
        }
        JBSQuickLog(@"动作：失败 %@ —— 没有应用接受这些 scheme", ident);
    });
    return YES;
}

#pragma mark - 截屏

/* 截屏：iOS 15 是 SBScreenShotter，iOS 16 起换成了 ScreenshotService 的
 * SSScreenCapturer（-takeScreenshot 内部走 _UIRenderDisplay）。
 * 只猜 SBScreenShotter 在 16/17 上必然什么都不会发生 —— 这正是"截屏无效"的原因。 */
static NSMutableString *JBSDumpMethods(Class cls) {
    NSMutableString *out = [NSMutableString string];
    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(cls), &n);
    [out appendString:@"类方法 "];
    for (unsigned int i = 0; i < n; i++) [out appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
    if (ms) free(ms);
    [out appendString:@"| 实例方法 "];
    n = 0;
    ms = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) [out appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
    if (ms) free(ms);
    return out;
}

static id JBSSingleton(Class cls) {
    if (!cls) return nil;
    for (NSString *name in @[@"sharedInstance", @"mainScreenCapturer", @"sharedScreenCapturer",
                             @"sharedScreenShotter", @"defaultScreenShotter"]) {
        SEL s = NSSelectorFromString(name);
        if ([cls respondsToSelector:s]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(cls, s);
            if (v) {
                JBSQuickLog(@"截屏：%s 单例来自 +%@", class_getName(cls), name);
                return v;
            }
        }
    }
    SEL n = NSSelectorFromString(@"new");
    if ([cls respondsToSelector:n]) {
        id v = ((id (*)(id, SEL))objc_msgSend)(cls, n);
        JBSQuickLog(@"截屏：%s 单例为空，改用 +new", class_getName(cls));
        return v;
    }
    return nil;
}

static BOOL JBSTryCapture(Class cls) {
    id target = JBSSingleton(cls);
    if (!target) {
        JBSQuickLog(@"截屏：%s 拿不到实例", class_getName(cls));
        return NO;
    }
    for (NSString *name in @[@"takeScreenshot", @"_takeScreenshot", @"saveScreenshot",
                             @"takeScreenshotAndSave", @"captureScreenshot"]) {
        SEL s = NSSelectorFromString(name);
        if (![target respondsToSelector:s]) continue;
        @try {
            ((void (*)(id, SEL))objc_msgSend)(target, s);
            JBSQuickLog(@"截屏：%s 调用 -%@ 完成", class_getName(cls), name);
            return YES;
        } @catch (id e) {
            JBSQuickLog(@"截屏：%s -%@ 抛异常 %@", class_getName(cls), name, e);
        }
    }
    JBSQuickLog(@"截屏：%s 没有可用方法 —— %@", class_getName(cls), JBSDumpMethods(cls));
    return NO;
}

static void JBSTakeScreenshot(void) {
    /* iOS 16/17 是 ScreenshotService 的 SSScreenCapturer，iOS 15 才有 SBScreenShotter。
     * 两个都试；类不存在时由 if (cls) 兜住，JBSTryCapture 内部用 respondsToSelector 探方法。 */
    {
        Class cls = objc_getClass("SSScreenCapturer");
        /* 内部按 respondsToSelector 逐个候选方法探测，不硬发 selector */
        if (cls) { if (JBSTryCapture(cls)) return; }
    }
    {
        Class cls = objc_getClass("SBScreenShotter");
        /* 同上：只有 respondsToSelector 命中的方法才会被调用 */
        if (cls) { if (JBSTryCapture(cls)) return; }
    }
    /* 兜底：ScreenshotService 有的版本要显式 dlopen 才把类注册进来 */
    void *h = dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
                     RTLD_NOW);
    JBSQuickLog(@"截屏：dlopen ScreenshotService=%p", h);
    if (h) {
        Class cls = objc_getClass("SSScreenCapturer");
        /* 依然先 respondsToSelector 再调用 */
        if (cls) { if (JBSTryCapture(cls)) return; }
    }
    JBSQuickLog(@"截屏：全部失败");
}

#pragma mark - 默认动作集

static JBSQuickAction *JBSMakeURL(NSString *ident, NSString *title, NSString *symbol,
                                  NSArray<NSString *> *schemes, BOOL needsInstall) {
    JBSQuickAction *a = [JBSQuickAction actionWithIdentifier:ident title:title symbol:symbol];
    a.urlSchemes = schemes;
    a.requiresAppInstalled = needsInstall;
    return a;
}

NSArray<JBSQuickAction *> *JBSDefaultQuickActions(void) {
    NSMutableArray<JBSQuickAction *> *out = [NSMutableArray array];

    /* 1. 扫码 —— 国内最高频。微信排第一，支付宝兜底。
     * 微信 8.0.8x 上 weixin://dl/scan 会打开微信但落到"对不起，当前页面无法访问"
     * 的错误页（真机反馈），所以 weixin://scanqrcode 放第一位，它才是直开扫一扫。
     * 支付宝：alipays://platformapi/startapp?saId=10000007 是扫一扫（alipayqr 为旧域名）。 */
    if (JBSQuickPrefBool(@"ActionScan", YES)) {
        /* 顺序由设置页「扫一扫优先用微信」决定，另一家留作兜底 */
        NSArray *wxScan = @[@"weixin://scanqrcode", @"weixin://dl/scan"];
        NSArray *aliScan = @[@"alipays://platformapi/startapp?saId=10000007",
                             @"alipayqr://platformapi/startapp?saId=10000007"];
        NSArray *scanURLs = JBSQuickPrefBool(@"ScanWeixinFirst", YES)
            ? [wxScan arrayByAddingObjectsFromArray:aliScan]
            : [aliScan arrayByAddingObjectsFromArray:wxScan];
        JBSQuickAction *scan = JBSMakeURL(@"scan", @"扫一扫", @"qrcode.viewfinder",
                                          scanURLs, NO);
        scan.fallback = @"扫";
        [out addObject:scan];
    }

    /* 2. 付款码 —— 每天结账用。
     * 微信：weixin://dl/offlinepay（收付款）
     * 支付宝：alipays://platformapi/startapp?saId=20000056（付款码） */
    if (JBSQuickPrefBool(@"ActionPay", YES)) {
        /* 付款码只有支付宝这一条路：微信 8.0.8x 起 dl/offlinepay 只会把
         * 微信打开到首页，用户看到的就是"付款码打开了微信"，所以不再尝试。 */
        NSArray *payURLs = @[@"alipays://platformapi/startapp?saId=20000056",
                             @"alipayqr://platformapi/startapp?saId=20000056"];
        JBSQuickAction *pay = JBSMakeURL(@"pay", @"付款码", @"creditcard", payURLs, NO);
        pay.fallback = @"付";
        [out addObject:pay];
    }

    /* 3. 乘车码 —— 地铁公交。
     * 支付宝：alipays://platformapi/startapp?saId=200011235（乘车码）；
     * alipayqr 域名在部分版本要冷启动更久，放后面。 */
    if (JBSQuickPrefBool(@"ActionTransit", YES)) {
        JBSQuickAction *transit = JBSMakeURL(@"transit", @"乘车码", @"tram.fill",
            @[@"alipays://platformapi/startapp?saId=200011235",
              @"alipayqr://platformapi/startapp?saId=200011235"], NO);
        transit.fallback = @"乘";
        [out addObject:transit];
    }

    /* 4. 剪贴板历史 —— 本插件自己提供，不需要外部应用。 */
    if (JBSQuickPrefBool(@"ActionClipboard", YES)) {
        JBSQuickAction *clip = [JBSQuickAction actionWithIdentifier:@"clipboard"
                                                             title:@"剪贴板"
                                                            symbol:@"doc.on.clipboard"];
        clip.fallback = @"贴";
        clip.handler = ^{ JBSQuickOpenClipboardHistory(); };
        [out addObject:clip];
    }

    /* 5. 截图 —— 直接调系统截屏，省一次组合键。 */
    if (JBSQuickPrefBool(@"ActionScreenshot", YES)) {
        JBSQuickAction *shot = [JBSQuickAction actionWithIdentifier:@"screenshot"
                                                             title:@"截屏"
                                                            symbol:@"camera.viewfinder"];
        shot.fallback = @"截";
        shot.handler = ^{
            JBSTakeScreenshot();
        };
        [out addObject:shot];
    }

    /* 6. 手电筒 —— 夜间/找东西。默认关（很多人不用）。 */
    if (JBSQuickPrefBool(@"ActionTorch", NO)) {
        JBSQuickAction *torch = [JBSQuickAction actionWithIdentifier:@"torch"
                                                              title:@"手电"
                                                             symbol:@"flashlight.on.fill"];
        torch.fallback = @"灯";
        torch.handler = ^{
            /* 只用系统自己的手电控制器。原机日志已证实这台 iPhone15,3 /
             * iOS 16.5 上根本没有 SBFlashlightController，手电实现挂在
             * CoreBrightness 的 CBFlashlight 上，所以先 dlopen 该框架再取类。
             * 相机接口那条路一关灯就让 SpringBoard 崩（自动注销），永不使用。 */
            id dev = nil;
            Class cls = objc_getClass("CBFlashlight");
            if (!cls) {
                dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
                       RTLD_LAZY);
                cls = objc_getClass("CBFlashlight");
            }
            if (cls) {
                SEL shared = sel_registerName("sharedInstance");
                if (cls && [cls respondsToSelector:shared]) {
                    dev = ((id (*)(id, SEL))objc_msgSend)((id)cls, shared);
                }
                if (!dev) dev = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("new"));
            }
            JBSQuickLog(@"手电：CBFlashlight 类=%d 实例=%d", cls != nil, dev != nil);

            if (!dev) {
                /* 还没有的话把带 Flash 的类名写进日志，方便下一轮精确定位。 */
                int total = objc_getClassList(NULL, 0);
                NSMutableArray *names = [NSMutableArray array];
                if (total > 0) {
                    Class *list = (Class *)malloc(sizeof(Class) * (size_t)total);
                    if (list) {
                        total = objc_getClassList(list, total);
                        for (int i = 0; i < total; i++) {
                            const char *n = class_getName(list[i]);
                            if (n && strcasestr(n, "flash")) {
                                [names addObject:[NSString stringWithUTF8String:n]];
                            }
                        }
                        free(list);
                    }
                }
                JBSQuickLog(@"手电：没有 CBFlashlight，候选=%@", names);
                return;
            }

            BOOL cur = NO;
            for (NSString *k in @[@"isFlashlightOn", @"flashlightOn"]) {
                @try {
                    id v = [dev valueForKey:k];
                    if ([v respondsToSelector:@selector(boolValue)]) { cur = [v boolValue]; break; }
                } @catch (NSException *e) {}
            }

            if (cur) {
                SEL off = sel_registerName("turnOffFlashlight");
                SEL set = sel_registerName("setFlashlightOn:");
                if ([dev respondsToSelector:set]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(dev, set, NO);
                    JBSQuickLog(@"手电：setFlashlightOn:NO（读到的状态=开）");
                } else if ([dev respondsToSelector:off]) {
                    ((void (*)(id, SEL))objc_msgSend)(dev, off);
                    JBSQuickLog(@"手电：turnOffFlashlight");
                } else {
                    JBSQuickLog(@"手电：开着的但找不到关灯方法 %@", [dev class]);
                }
                return;
            }

            SEL set = sel_registerName("setFlashlightOn:");
            SEL on = sel_registerName("turnOnFlashlight");
            if ([dev respondsToSelector:set]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(dev, set, YES);
                JBSQuickLog(@"手电：setFlashlightOn:YES");
            } else if ([dev respondsToSelector:on]) {
                ((void (*)(id, SEL))objc_msgSend)(dev, on);
                JBSQuickLog(@"手电：turnOnFlashlight");
            } else {
                JBSQuickLog(@"手电：找不到开灯方法 %@", [dev class]);
            }
        };
        [out addObject:torch];
    }

    /* 7. 设置 —— 兜底项。 */
    if (JBSQuickPrefBool(@"ActionSettings", NO)) {
        JBSQuickAction *set = JBSMakeURL(@"settings", @"设置", @"gearshape.fill",
                                         @[@"prefs:root=General"], YES);
        set.fallback = @"设";
        [out addObject:set];
    }

    return out;
}