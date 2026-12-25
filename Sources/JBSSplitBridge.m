#import "JBSSplitBridge.h"
#import "JBSQuick.h"
#import "split/GraceSplit.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>

/* ---------------------------------------------------------------------------
 * 一、外部分屏（可选）
 * 季伯分屏把 gsOpenFloatWindow 做成了全局 C 函数，同一个 SpringBoard 进程里
 * 能按符号拿到。只在它已加载时用 —— 它自己会装 scene settings 的 IMP，
 * 我们再装一遍就是两个 dylib 抢同一个方法，桌面必乱。
 *   dlsym(RTLD_DEFAULT) 命中不了时补一次 RTLD_NOLOAD 句柄：
 *   ellekit/Substrate 常以 RTLD_LOCAL 加载，全局空间里看不见；
 *   普通 dlopen 会把对方 constructor 重跑一遍，绝对不能用。
 * ------------------------------------------------------------------------- */
static const char *kJBSExternalSplitPaths[] = {
    "/var/jb/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib",
    "/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib",
    "/var/jb/usr/lib/TweakInject/JiboSplitCore.dylib",
    "/usr/lib/TweakInject/JiboSplitCore.dylib",
    NULL
};

typedef void (*JBSExtOpenFn)(CGPoint, NSString *, void (^)(NSString *));
typedef void (*JBSExtCloseFn)(NSString *);

static void *JBSExtSymbol(const char *name) {
    void *p = dlsym(RTLD_DEFAULT, name);
    if (p) return p;
    for (int i = 0; kJBSExternalSplitPaths[i]; i++) {
        void *h = dlopen(kJBSExternalSplitPaths[i], RTLD_LAZY | RTLD_NOLOAD);
        if (!h) continue;
        p = dlsym(h, name);
        if (p) return p;
    }
    return NULL;
}

static JBSExtOpenFn JBSExtOpen(void) {
    static JBSExtOpenFn fn;
    static BOOL looked = NO;
    if (!looked) {
        looked = YES;
        fn = (JBSExtOpenFn)JBSExtSymbol("gsOpenFloatWindow");
        JBSQuickLog(@"分屏：外部分屏 %@", fn ? @"可用（优先用它）" : @"没有，用内建引擎");
    }
    return fn;
}

static JBSExtCloseFn JBSExtClose(void) {
    static JBSExtCloseFn fn;
    static BOOL looked = NO;
    if (!looked) {
        looked = YES;
        fn = (JBSExtCloseFn)JBSExtSymbol("gsCloseBundle");
    }
    return fn;
}

/* ---------------------------------------------------------------------------
 * 二、内建引擎
 * Sources/split 是季伯分屏那套已验证的实现（向 App 的 SBSceneHandle 再申请
 * 一个 sceneView 呈现，只对自己这层窗口缩放），类名/符号都加了 jqs 前缀。
 * ------------------------------------------------------------------------- */
static BOOL JBSEngineReady;
static void JBSPrepareEngine(void) {
    if (JBSEngineReady) return;
    JBSEngineReady = YES;
    jqsLoadPreferences();
    /* 分屏自己的默认值是 0.4（它还要塞上下分屏，太小），
     * 季伯快捷这里只有浮窗，0.4 看着像块邮票，给到 0.62。
     * 用户在分屏里调过 floatScale 的就照它的。 */
    if (jqsPrefFloatScale < 0.55) jqsPrefFloatScale = 0.62;
    JBSQuickLog(@"分屏：内建引擎就绪 缩放=%.2f", jqsPrefFloatScale);
}

BOOL JBSSplitAvailable(void) {
    return YES;   /* 内建引擎永远在，不需要外部依赖 */
}

BOOL JBSSplitHasFloat(NSString *bundleId) {
    if (!bundleId.length) return NO;
    if (JBSExtOpen()) return NO;      /* 外部分屏的 item 表在它自己那边，这里不猜 */
    id item = jqsItemsByBundle[bundleId];
    return item != nil;
}

BOOL JBSSplitOpenFloat(NSString *bundleId, NSString *title) {
    if (!bundleId.length) return NO;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSSplitOpenFloat(bundleId, title);
        });
        return YES;
    }
    UIScreen *sc = UIScreen.mainScreen;
    CGSize s = sc.bounds.size;
    /* 落点：屏幕偏上，留给小窗下方还能看到桌面图标 */
    CGPoint spot = CGPointMake(s.width * 0.5, s.height * 0.34);

    void (^report)(NSString *) = ^(NSString *error) {
        if (error.length) {
            JBSQuickLog(@"分屏：小窗打开失败 %@ -> %@", bundleId, error);
            JBSHapticNotify(NO);
            /* 这里不弹窗：SpringBoard 里弹出来的卡片会被短柄/环自己的窗口
             * 吃掉点击，用户只会看到点不动的框。失败由调用方回退全屏，行为可感知。 */
        } else {
            JBSQuickLog(@"分屏：小窗已打开 %@", bundleId);
            JBSHapticNotify(YES);
        }
    };

    JBSExtOpenFn ext = JBSExtOpen();
    if (ext) {
        JBSQuickLog(@"分屏：走外部分屏打开 %@（%@）", bundleId, title ?: @"-");
        ext(spot, bundleId, report);
        return YES;
    }
    JBSPrepareEngine();
    JBSQuickLog(@"分屏：内建引擎打开 %@（%@）", bundleId, title ?: @"-");
    jqsOpenFloatWindow(spot, bundleId, report);
    return YES;
}

BOOL JBSSplitCloseFloat(NSString *bundleId) {
    if (!bundleId.length || !JBSSplitHasFloat(bundleId)) return NO;
    JBSQuickLog(@"分屏：关闭小窗 %@", bundleId);
    jqsCloseBundle(bundleId);
    return YES;
}
