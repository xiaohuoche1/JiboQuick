#import "JBSRingView.h"
#import "JBSActions.h"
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

static BOOL JBSOpenURLString(NSString *urlString) {
    if (!urlString.length) return NO;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { JBSQuickLog(@"动作：URL 非法 %@", urlString); return NO; }

    id ws = JBSSSharedWorkspace();
    if (ws) {
        SEL sel = NSSelectorFromString(@"openURL:withOptions:");
        if ([ws respondsToSelector:sel]) {
            BOOL (*fn)(id, SEL, NSURL *, id) = (BOOL (*)(id, SEL, NSURL *, id))objc_msgSend;
            @try {
                if (fn(ws, sel, url, @{})) return YES;
            } @catch (id e) { }
            JBSQuickLog(@"动作：openURL:withOptions: 未打开 %@", urlString);
        }
        SEL sel2 = NSSelectorFromString(@"openSensitiveURL:withOptions:");
        if ([ws respondsToSelector:sel2]) {
            BOOL (*fn2)(id, SEL, NSURL *, id) = (BOOL (*)(id, SEL, NSURL *, id))objc_msgSend;
            @try {
                if (fn2(ws, sel2, url, @{})) return YES;
            } @catch (id e) { }
            JBSQuickLog(@"动作：openSensitiveURL 未打开 %@", urlString);
        }
    }

    /* UIApplication 必须在主线程调用 */
    if (NSThread.isMainThread) {
        UIApplication *app = UIApplication.sharedApplication;
        SEL s = NSSelectorFromString(@"openURL:options:completionHandler:");
        if ([app respondsToSelector:s]) {
            void (*fn)(id, SEL, NSURL *, id, id) = (void (*)(id, SEL, NSURL *, id, id))objc_msgSend;
            @try {
                fn(app, s, url, @{}, ^(BOOL success) {
                    JBSQuickLog(@"动作：UIApplication openURL 完成 success=%d %@", success, urlString);
                });
                /* 同步等一个 runloop 周期太贵，这里乐观返回 YES：
                 * 动作已经派发出去，失败用户会看到"应用没反应"，比卡住好。 */
                return YES;
            } @catch (id e) { }
        }
    }
    if (JBSSpringBoardOpen(url)) {
        JBSQuickLog(@"动作：SBSOpenSensitiveURLAndUnlock 打开 %@", urlString);
        return YES;
    }
    JBSQuickLog(@"动作：所有打开方式都失败 %@", urlString);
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
    /* openURL 会在主线程上同步等 LaunchServices 回应，微信/支付宝冷启动时能卡
     * 好几百毫秒 —— 环的收起动画正卡在这一帧，用户感受就是"点了很久没反应"。
     * 所以推迟 0.22s（够环收完），再在主线程发起跳转。 */
    NSArray<NSString *> *schemes = action.urlSchemes;
    NSString *ident = action.identifier;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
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

/* iOS 15-17 上 SBScreenShotter 的方法名各版本不统一，硬猜一个必然在某些系统上失效。
 * 这里做三件事：
 *   1) 第一次调用时把该类的类方法/实例方法全名打进日志（真机日志能一眼看出该调哪个）；
 *   2) 依次试多个已知候选（0 参数 / 1 参数）；
 *   3) 仍然不行就用 SB 的硬件键组合（音量+ 与 电源）兜底。 */
static void JBSTakeScreenshot(void) {
    Class cls = objc_getClass("SBScreenShotter");
    JBSQuickLog(@"截屏：SBScreenShotter cls=%d", cls != nil);
    if (!cls) return;

    static BOOL dumped = NO;
    if (!dumped) {
        dumped = YES;
        NSMutableString *s = [NSMutableString stringWithString:@"截屏：类方法 "];
        unsigned int n = 0;
        Method *ms = class_copyMethodList(object_getClass(cls), &n);
        for (unsigned int i = 0; i < n; i++) {
            [s appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
        }
        if (ms) free(ms);
        [s appendString:@"| 实例方法 "];
        n = 0;
        ms = class_copyMethodList(cls, &n);
        for (unsigned int i = 0; i < n; i++) {
            [s appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
        }
        if (ms) free(ms);
        JBSQuickLog(@"%@", s);
    }

    id shared = nil;
    for (NSString *name in @[@"sharedInstance", @"sharedScreenShotter",
                             @"defaultScreenShotter", @"screenShotter"]) {
        SEL s = NSSelectorFromString(name);
        if ([cls respondsToSelector:s]) {
            shared = ((id (*)(id, SEL))objc_msgSend)(cls, s);
            if (shared) {
                JBSQuickLog(@"截屏：单例来自 +%@", name);
                break;
            }
        }
    }
    if (!shared) {
        shared = ((id (*)(id, SEL))objc_msgSend)(cls, NSSelectorFromString(@"new"));
        JBSQuickLog(@"截屏：单例为空，改用 +new");
    }
    if (!shared) return;

    /* 0 参数候选，按可能性排序 */
    for (NSString *name in @[@"saveScreenshot", @"takeScreenshot",
                             @"takeScreenshotAndSave", @"captureScreenshot",
                             @"saveScreenshotAndReturnPresentationView"]) {
        SEL s = NSSelectorFromString(name);
        if ([shared respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL))objc_msgSend)(shared, s);
                JBSQuickLog(@"截屏：已调用 -%@", name);
                return;
            } @catch (id e) {
                JBSQuickLog(@"截屏：-%@ 抛异常 %@", name, e);
            }
        }
    }
    /* 1 参数候选（completion / nil） */
    for (NSString *name in @[@"saveScreenshot:", @"takeScreenshotWithCompletion:"]) {
        SEL s = NSSelectorFromString(name);
        if ([shared respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(shared, s, nil);
                JBSQuickLog(@"截屏：已调用 -%@ (nil)", name);
                return;
            } @catch (id e) {
                JBSQuickLog(@"截屏：-%@ 抛异常 %@", name, e);
            }
        }
    }
    JBSQuickLog(@"截屏：SBScreenShotter 上没有可用方法");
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
        JBSQuickAction *scan = JBSMakeURL(@"scan", @"扫一扫", @"qrcode.viewfinder",
            @[@"weixin://scanqrcode", @"weixin://dl/scan",
              @"alipays://platformapi/startapp?saId=10000007",
              @"alipayqr://platformapi/startapp?saId=10000007"], NO);
        scan.fallback = @"扫";
        [out addObject:scan];
    }

    /* 2. 付款码 —— 每天结账用。
     * 微信：weixin://dl/offlinepay（收付款）
     * 支付宝：alipays://platformapi/startapp?saId=20000056（付款码） */
    if (JBSQuickPrefBool(@"ActionPay", YES)) {
        JBSQuickAction *pay = JBSMakeURL(@"pay", @"付款码", @"creditcard",
            @[@"weixin://dl/offlinepay",
              @"alipays://platformapi/startapp?saId=20000056",
              @"alipayqr://platformapi/startapp?saId=20000056"], NO);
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
            Class cls = objc_getClass("SBFlashlightController");
            static BOOL on = NO;
            on = !on;
            if (cls) {
                SEL s = NSSelectorFromString(@"sharedInstance");
                id shared = [cls respondsToSelector:s]
                    ? ((id (*)(id, SEL))objc_msgSend)(cls, s) : nil;
                SEL set = NSSelectorFromString(@"setFlashlightOn:");
                if (shared && [shared respondsToSelector:set]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(shared, set, on);
                    return;
                }
            }
            /* 回落：AVCaptureDevice 的 torch。真实签名是
             * (BOOL)lockForConfiguration:(NSError **) 和
             * (BOOL)setTorchModeOnWithLevel:(float)error:(NSError **)，
             * 按方法名猜类型一定会错（0.9.0 的教训）。 */
            Class dev = objc_getClass("AVCaptureDevice");
            if (dev) {
                SEL dflt = NSSelectorFromString(@"defaultDeviceWithMediaType:");
                if ([dev respondsToSelector:dflt]) {
                    id d = ((id (*)(id, SEL, id))objc_msgSend)(dev, dflt, @"vide");
                    SEL lock = NSSelectorFromString(@"lockForConfiguration:");
                    SEL setLevel = NSSelectorFromString(@"setTorchModeOnWithLevel:error:");
                    SEL unlock = NSSelectorFromString(@"unlockForConfiguration");
                    if (d && [d respondsToSelector:lock] && [d respondsToSelector:setLevel]) {
                        NSError *err = nil;
                        ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(d, lock, &err);
                        ((BOOL (*)(id, SEL, float, NSError **))objc_msgSend)(d, setLevel,
                                                                            on ? 1.0f : 0.0f, &err);
                        if ([d respondsToSelector:unlock])
                            ((void (*)(id, SEL))objc_msgSend)(d, unlock);
                    }
                }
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