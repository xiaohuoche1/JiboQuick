#import "JBSSplitBridge.h"
#import "JBSQuick.h"
#import "split/GraceSplit.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <signal.h>
#import <unistd.h>
#import <objc/message.h>

/* 插件自己的提示条 / 通知（JBSRegionShot.m 里实现，同一条 dylib 内互相可见） */
extern void JBSToastShow(NSString *text);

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
/* 「结束进程」要杀的目标：我们开过小窗的 App 都记在这里（窗口关了也记得，进程可能还活着） */
static NSMutableSet<NSString *> *JBSOpenedBundles;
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
            if (!JBSOpenedBundles) JBSOpenedBundles = [NSMutableSet set];
            [JBSOpenedBundles addObject:bundleId];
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

/* ---------------------------------------------------------------------------
 * 四、分屏另一半：候选 App 列表 + 配对
 * 内建引擎原来的「分屏」靠季伯分屏那套图标点击钩子（在桌面上点另一个 App 接住），
 * 那套钩子没搬到季伯快捷里，所以卡片出来也没人接。这里改成自己给列表、自己配对。
 * ------------------------------------------------------------------------- */

static NSArray<NSDictionary *> *JBSSplitChoicesCache;
static NSTimeInterval JBSSplitChoicesCacheAt;

/* 桌面上的 App（按可见性过滤，和引擎里「替换 App」那份列表同一套取法） */
NSArray<NSDictionary *> *JBSSplitAppChoices(NSString *excludeBundleId) {
    if (JBSSplitChoicesCache && CACurrentMediaTime() - JBSSplitChoicesCacheAt < 30.0) {
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *entry in JBSSplitChoicesCache) {
            if (excludeBundleId.length && [entry[@"bid"] isEqualToString:excludeBundleId]) continue;
            [out addObject:entry];
        }
        return out;
    }
    NSMutableArray *apps = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    @try {
        Class controllerClass = NSClassFromString(jqsSBIconControllerClassName());
        id controller = nil;
        if ([controllerClass respondsToSelector:@selector(sharedInstance)]) {
            controller = ((id (*)(id, SEL))objc_msgSend)(controllerClass, @selector(sharedInstance));
        }
        id model = jqsValueForKeySafe(controller, @"model");
        if (model == nil) {
            model = jqsValueForKeySafe(jqsValueForKeySafe(controller, @"iconManager"), @"iconModel");
        }
        id leafIcons = jqsValueForKeySafe(model, @"leafIcons");
        SEL visibleSelector = NSSelectorFromString(jqsIsIconVisibleSelectorName());
        for (id icon in leafIcons) {
            id bundleId = jqsValueForKeySafe(icon, @"applicationBundleID");
            if (![bundleId isKindOfClass:NSString.class] || [bundleId length] == 0) continue;
            if ([seen containsObject:bundleId]) continue;
            if ([model respondsToSelector:visibleSelector] &&
                !((BOOL (*)(id, SEL, id))objc_msgSend)(model, visibleSelector, icon)) {
                continue;
            }
            NSString *name = jqsValueForKeySafe(icon, @"displayName");
            if (![name isKindOfClass:NSString.class] || name.length == 0) name = bundleId;
            [seen addObject:bundleId];
            [apps addObject:@{@"bid": bundleId, @"name": name}];
        }
    } @catch (NSException *exception) {
        JBSQuickLog(@"分屏：枚举桌面 App 出错 %@", exception.reason);
    }
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    JBSSplitChoicesCache = apps;
    JBSSplitChoicesCacheAt = CACurrentMediaTime();
    JBSQuickLog(@"分屏：候选 App 列表 %lu 个", (unsigned long)apps.count);

    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *entry in apps) {
        if (excludeBundleId.length && [entry[@"bid"] isEqualToString:excludeBundleId]) continue;
        [out addObject:entry];
    }
    return out;
}

BOOL JBSSplitPairWith(NSString *floatBundle, NSString *partnerBundle, BOOL floatOnTop) {
    if (!floatBundle.length || !partnerBundle.length) return NO;
    if ([floatBundle isEqualToString:partnerBundle]) return NO;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSSplitPairWith(floatBundle, partnerBundle, floatOnTop);
        });
        return YES;
    }
    JBSExtOpenFn ext = JBSExtOpen();
    if (ext) {
        /* 装了季伯分屏时，小窗和它的 item 表都在它那边，我们不能拿内建引擎去拼 */
        JBSQuickLog(@"分屏：装了季伯分屏，这次配对不接管（请用分屏自己的分屏）");
        return NO;
    }
    JBSPrepareEngine();
    _JQS573996df *item = jqsItemsByBundle[floatBundle];
    if (!item || !item.window) {
        JBSQuickLog(@"分屏：%@ 没有小窗，先开小窗再配对", floatBundle);
        return NO;
    }
    /* 之前那种"分组卡片"状态会把这个小窗收起来，配对前先收掉卡片，让小窗回到屏幕上 */
    if (jqsSplitCardBundleId) {
        JBSQuickLog(@"分屏：先收掉分组卡片 %@", jqsSplitCardBundleId);
        jqsSplitCardClose();
        jqsSplitCardBundleId = nil;
        item.window.hidden = NO;
        item.window.alpha = 1.0;
    }
    /* 已经有一组在拼：先拆，保持"点一次重拼"的直觉 */
    if (jqsSplitTopBundleId) {
        JBSQuickLog(@"分屏：先拆掉现有组合 %@+%@", jqsSplitTopBundleId, jqsSplitBottomBundleId ?: @"-");
        jqsTeardownSplitKeeping([NSSet setWithObjects:floatBundle, partnerBundle, nil]);
    }
    JBSQuickLog(@"分屏：手动配对 %@（%@） + %@ 在上=%d",
                floatBundle, jqsAppDisplayName(floatBundle) ?: @"-", partnerBundle,
                floatOnTop ? 1 : 0);
    jqsSwitchSplitTo(floatBundle, partnerBundle, floatOnTop, ^{
        JBSQuickLog(@"分屏：配对流程结束 top=%@ bottom=%@",
                    jqsSplitTopBundleId ?: @"无", jqsSplitBottomBundleId ?: @"无");
    });
    return YES;
}

/* ---------------------------------------------------------------------------
 * 五、「结束进程」——和季伯分屏面板里那颗「结束」同一套：
 *   1) 先把我们开过的 App 的窗口全收掉（窗口挂在已死的场景上会黑屏/卡桌面）；
 *   2) 再按 bundleId 找 pid，SIGKILL，0.35 秒复查一次还活着就再来一遍，最多 4 轮。
 * pid 先走 applicationWithBundleIdentifier: 直查（后台在跑的应用也在里面），
 * 查不到再退到 allApplications 全表，最后退引擎记的触摸 pid。
 * ------------------------------------------------------------------------- */

void JBSEndProcess(NSString *bid, NSInteger attempt, void (^done)(BOOL killed));

static int JBSPidForBundleFast(NSString *bid) {
    if (!bid.length) return 0;
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        if (!c) return 0;
        id ctrl = ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInstance));
        if (![ctrl respondsToSelector:@selector(applicationWithBundleIdentifier:)]) return 0;
        id app = ((id (*)(id, SEL, id))objc_msgSend)(
            ctrl, @selector(applicationWithBundleIdentifier:), bid);
        if (!app) return 0;
        if ([app respondsToSelector:@selector(processState)]) {
            id ps = ((id (*)(id, SEL))objc_msgSend)(app, @selector(processState));
            if (ps && [ps respondsToSelector:@selector(pid)]) {
                return ((int (*)(id, SEL))objc_msgSend)(ps, @selector(pid));
            }
        }
        return 1;   /* 对象在就当成进程在 */
    } @catch (NSException *exception) {
    }
    return 0;
}

static int JBSPidForBundleSlow(NSString *bid) {
    int pid = 0;
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        id ctrl = nil;
        if ([c respondsToSelector:@selector(sharedInstance)]) {
            ctrl = ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInstance));
        }
        NSArray *all = nil;
        if ([ctrl respondsToSelector:@selector(allApplications)]) {
            all = ((id (*)(id, SEL))objc_msgSend)(ctrl, @selector(allApplications));
        }
        for (id app in all) {
            NSString *b = nil;
            if ([app respondsToSelector:@selector(bundleIdentifier)]) {
                b = ((id (*)(id, SEL))objc_msgSend)(app, @selector(bundleIdentifier));
            }
            if (![b isEqualToString:bid]) continue;
            if ([app respondsToSelector:@selector(processState)]) {
                id ps = ((id (*)(id, SEL))objc_msgSend)(app, @selector(processState));
                if (ps) pid = ((int (*)(id, SEL))objc_msgSend)(ps, @selector(pid));
            }
            break;
        }
    } @catch (NSException *exception) {
        JBSQuickLog(@"结束进程：取 pid 异常 %@", exception.reason);
    }
    if (pid <= 0) pid = jqsTouchPidForBundle(bid);
    return pid;
}

void JBSEndProcess(NSString *bid, NSInteger attempt, void (^done)(BOOL killed)) {
    if (!bid.length) {
        if (done) done(NO);
        return;
    }
    int pid = JBSPidForBundleFast(bid);
    if (pid <= 1) pid = JBSPidForBundleSlow(bid);
    if (pid <= 1) {
        JBSQuickLog(@"结束进程：%@ 没找到在跑的进程（第%ld轮）", bid, (long)attempt);
        if (attempt >= 4) {
            if (done) done(YES);   /* 本来就没在跑，也算结束 */
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            JBSEndProcess(bid, attempt + 1, done);
        });
        return;
    }
    if (pid == getpid()) {
        JBSQuickLog(@"结束进程：%@ 指向自己，跳过", bid);
        if (done) done(NO);
        return;
    }
    kill(pid, SIGKILL);
    JBSQuickLog(@"结束进程：%@ pid=%d（第%ld轮）", bid, pid, (long)attempt);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        int still = JBSPidForBundleSlow(bid);
        if (still > 1) {
            JBSQuickLog(@"结束进程：%@ 还在跑 pid=%d，再杀", bid, still);
            if (attempt >= 4) {
                if (done) done(NO);
                return;
            }
            JBSEndProcess(bid, attempt + 1, done);
            return;
        }
        if (done) done(YES);
    });
}

BOOL JBSEndOpenedApps(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ JBSEndOpenedApps(); });
        return YES;
    }
    if (JBSExtOpen()) {
        JBSQuickLog(@"结束进程：装了季伯分屏，改用分屏面板自己的「结束」");
        JBSToastShow(@"装了季伯分屏，请用分屏面板的「结束」");
        return NO;
    }
    JBSPrepareEngine();

    NSMutableArray<NSString *> *targets = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *bid) {
        if (bid.length && ![targets containsObject:bid]) [targets addObject:bid];
    };
    for (NSString *bid in [jqsItemsByBundle.allKeys copy]) {
        _JQS573996df *item = jqsItemsByBundle[bid];
        if (item && item.window) add(item.bundleId.length ? item.bundleId : bid);
    }
    for (NSString *bid in [JBSOpenedBundles copy]) add(bid);
    add(jqsSplitTopBundleId);
    add(jqsSplitBottomBundleId);

    JBSQuickLog(@"结束进程：共 %lu 个目标 = %@", (unsigned long)targets.count, targets);
    if (targets.count == 0) {
        JBSToastShow(@"当前没有开着的应用，无需结束");
        return NO;
    }
    /* 先把窗口全收掉，再杀进程；否则窗口挂在已死的场景上会黑屏/卡桌面 */
    if (jqsSplitTopBundleId) {
        JBSQuickLog(@"结束进程：先拆分屏组合");
        jqsTeardownSplitKeeping([NSSet set]);
    }
    for (NSString *bid in targets) {
        if (jqsItemsByBundle[bid]) jqsCloseBundle(bid);
    }
    [JBSOpenedBundles removeAllObjects];
    __block NSUInteger failed = 0;
    NSUInteger total = targets.count;
    for (NSString *bid in targets) {
        JBSEndProcess(bid, 1, ^(BOOL ok) {
            if (!ok) failed++;
        });
    }
    JBSToastShow([NSString stringWithFormat:@"已结束 %lu 个应用", (unsigned long)total]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        JBSQuickLog(@"结束进程：共 %lu 个，失败 %lu 个", (unsigned long)total,
                    (unsigned long)failed);
    });
    return YES;
}
