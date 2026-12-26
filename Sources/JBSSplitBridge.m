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

/* ---------------------------------------------------------------------------
 * 三、小窗落点记忆
 * item.spot 是「归一化中心点」（除以屏幕宽高），所以直接存两个 0~1 的数就能跨机型复用。
 * 存在 /var/mobile/Library/JiboQuick/floatspots.plist：bundleId -> "x,y"。
 * ------------------------------------------------------------------------- */
static NSString *JBSFloatSpotFilePath(void) {
    static NSString *path;
    if (!path) path = @"/var/mobile/Library/JiboQuick/floatspots.plist";
    return path;
}

static NSDictionary *JBSFloatSpotTable(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:JBSFloatSpotFilePath()];
    return [d isKindOfClass:NSDictionary.class] ? d : @{};
}

/* 记下这个 App 当前小窗的中心点；小窗挂在侧栏（最小化）时不记，那不是用户想放的地方 */
static void JBSFloatSpotRemember(NSString *bundleId) {
    if (!bundleId.length) return;
    _JQS573996df *item = jqsItemsByBundle[bundleId];
    if (!item || item.minimized) return;
    CGPoint p = item.spot;
    if (!isfinite(p.x) || !isfinite(p.y)) return;
    NSMutableDictionary *t = [JBSFloatSpotTable() mutableCopy];
    t[bundleId] = [NSString stringWithFormat:@"%.5f,%.5f", p.x, p.y];
    NSString *path = JBSFloatSpotFilePath();
    [NSFileManager.defaultManager createDirectoryAtPath:
        [path stringByDeletingLastPathComponent] withIntermediateDirectories:YES
                                            attributes:nil error:NULL];
    if (![t writeToFile:path atomically:YES]) {
        JBSQuickLog(@"分屏：位置没存成 %@", path);
    } else {
        JBSQuickLog(@"分屏：记住位置 %@ = %.3f,%.3f", bundleId, p.x, p.y);
    }
}

static CGPoint JBSFloatSpotFor(NSString *bundleId, CGSize screen) {
    NSString *mode = JBSQuickPrefString(@"FloatSpotMode", @"last");
    if ([mode isEqualToString:@"center"]) {
        JBSQuickLog(@"分屏：落点=屏幕中间");
        return CGPointMake(screen.width * 0.5, screen.height * 0.5);
    }
    if ([mode isEqualToString:@"last"]) {
        NSString *v = JBSFloatSpotTable()[bundleId];
        if ([v isKindOfClass:NSString.class]) {
            NSArray *parts = [v componentsSeparatedByString:@","];
            if (parts.count == 2) {
                CGFloat nx = [parts[0] doubleValue], ny = [parts[1] doubleValue];
                if (isfinite(nx) && isfinite(ny) && nx > 0.01 && nx < 0.99 && ny > 0.01 && ny < 0.99) {
                    JBSQuickLog(@"分屏：落点=上次位置 %.3f,%.3f", nx, ny);
                    return CGPointMake(nx * screen.width, ny * screen.height);
                }
            }
        }
        JBSQuickLog(@"分屏：落点=没有上次位置，用默认偏上");
    }
    return CGPointMake(screen.width * 0.5, screen.height * 0.34);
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
    /* 落点按设置来：记住上次 / 屏幕中间 / 偏上（老默认） */
    CGPoint spot = JBSFloatSpotFor(bundleId, s);

    void (^report)(NSString *) = ^(NSString *error) {
        if (error.length) {
            JBSQuickLog(@"分屏：小窗打开失败 %@ -> %@", bundleId, error);
            JBSHapticNotify(NO);
            /* 这里不弹窗：SpringBoard 里弹出来的卡片会被短柄/环自己的窗口
             * 吃掉点击，用户只会看到点不动的框。失败由调用方回退全屏，行为可感知。 */
        } else {
            JBSQuickLog(@"分屏：小窗已打开 %@", bundleId);
            JBSHapticNotify(YES);
            /* 等它落位动画走完再记一次，记到的才是用户眼前这个点 */
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                JBSFloatSpotRemember(bundleId);
            });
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
    JBSFloatSpotRemember(bundleId);   /* 关之前先把当前落点存下来 */
    JBSQuickLog(@"分屏：关闭小窗 %@", bundleId);
    jqsCloseBundle(bundleId);
    return YES;
}
