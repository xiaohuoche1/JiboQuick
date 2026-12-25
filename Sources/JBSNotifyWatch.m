//
//  JBSNotifyWatch.m
//  JiboQuick
//
//  见头文件。要点：
//   * 只挂两个方法（加/删条目），方法不存在就整段跳过，日志记录清楚。
//   * 计数只在主线程改（这两个回调本来就在主线程），读的一方也是主线程。
//   * 不碰数据库、不发 Darwin 通知，UI 侧按 1.2 秒的既有轮询读缓存，
//     这样"通知呼吸"和"隐藏名单轮询"共用同一条定时器，不多开销。
//

#import "JBSNotifyWatch.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

void JBSQuickLog(NSString *fmt, ...);

#define JBNLog(fmt, ...) JBSQuickLog(@"通知 " fmt, ##__VA_ARGS__)

static NSInteger gJBUnread = 0;
static NSMutableArray<NSString *> *gJBRecent = nil;           /* 新的在前，去重，最多 8 */
static NSMutableDictionary<NSString *, NSNumber *> *gJBByBundle = nil;
static BOOL gJBStarted = NO;

static void (*gJBAddImp)(id, SEL, id) = NULL;
static void (*gJBRemoveImp)(id, SEL, id) = NULL;

/* 从 bulletin 对象上尽量掏出 bundle id。
 * 不同系统版本字段名不一样，按"最可能"的顺序试，字段拿不到不报错。 */
static NSString *JBSSectionOf(id bulletin) {
    if (!bulletin) return nil;
    NSArray<NSString *> *keys = @[@"sectionID", @"sectionId", @"topic", @"bulletinID"];
    for (NSString *k in keys) {
        @try {
            id v = [bulletin valueForKey:k];
            if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) {
                NSString *s = (NSString *)v;
                /* topic 有时是 "com.apple.mobileslideshow.xxx" 这种，取前两段太激进，
                 * 原样返回：真正启动时 JBSNotifyOpenMostRecent 会校验应用是否存在。 */
                return s;
            }
        } @catch (id e) { }
    }
    /* 有些版本把信息放在 sectionInfo 里 */
    @try {
        id info = [bulletin valueForKey:@"sectionInfo"];
        id sid = info ? [info valueForKey:@"sectionID"] : nil;
        if ([sid isKindOfClass:NSString.class] && [(NSString *)sid length]) return sid;
    } @catch (id e) { }
    return nil;
}

static void JBSNoteAdd(NSString *bid) {
    if (!bid.length) return;
    if (!gJBByBundle) gJBByBundle = [NSMutableDictionary dictionary];
    if (!gJBRecent) gJBRecent = [NSMutableArray array];
    NSInteger n = [gJBByBundle[bid] integerValue] + 1;
    gJBByBundle[bid] = @(n);
    gJBUnread += 1;
    [gJBRecent removeObject:bid];
    [gJBRecent insertObject:bid atIndex:0];
    while (gJBRecent.count > 8) [gJBRecent removeLastObject];
    JBNLog(@"来了一条 %@，未读=%ld", bid, (long)gJBUnread);
}

static void JBSNoteRemove(NSString *bid) {
    if (!bid.length) return;
    if (!gJBByBundle) gJBByBundle = [NSMutableDictionary dictionary];
    NSInteger n = [gJBByBundle[bid] integerValue];
    if (n > 0) {
        gJBByBundle[bid] = @(n - 1);
        if (gJBUnread > 0) gJBUnread -= 1;
    }
    /* 那个 App 全清了就从最近列表里摘掉，避免"点通知跳过去其实没通知" */
    if ([gJBByBundle[bid] integerValue] <= 0) {
        [gJBByBundle removeObjectForKey:bid];
        [gJBRecent removeObject:bid];
    }
    JBNLog(@"清了一条 %@，未读=%ld", bid, (long)gJBUnread);
}

static void JBSHookAdd(id self, SEL _cmd, id bulletin) {
    if (gJBAddImp) gJBAddImp(self, _cmd, bulletin);
    JBSNoteAdd(JBSSectionOf(bulletin));
}

static void JBSHookRemove(id self, SEL _cmd, id bulletin) {
    if (gJBRemoveImp) gJBRemoveImp(self, _cmd, bulletin);
    JBSNoteRemove(JBSSectionOf(bulletin));
}

/* 把某个类上的方法换成我们的实现；拿不到原 IMP 就不动它。 */
static BOOL JBSHookMethod(Class cls, NSString *selName, IMP newImp, IMP *storeOut) {
    if (!cls || !selName.length) return NO;
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP old = method_getImplementation(m);
    if (!old) return NO;
    *storeOut = old;
    method_setImplementation(m, newImp);
    return YES;
}

void JBSNotifyWatchStart(void) {
    if (gJBStarted) return;
    gJBStarted = YES;

    Class cls = objc_getClass("SBBulletinListController");
    if (!cls) {
        /* iOS 15/16 上它在 SpringBoardUI 里，没被别的东西带进来时自己拉一下 */
        dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI",
               RTLD_LAZY);
        cls = objc_getClass("SBBulletinListController");
    }
    if (!cls) {
        JBNLog(@"没找到 SBBulletinListController，未读感知不生效（不影响其它功能）");
        return;
    }

    /* 类还在但方法被改名的版本：这里只记日志，后面 JBSHookMethod 自己会跳过。
     * 实例方法用 instancesRespondToSelector:（等价于对象上的 respondsToSelector:，
     * 这里拿到的是类对象，所以走实例版）。 */
    if (![cls instancesRespondToSelector:NSSelectorFromString(@"_addBulletin:")]) {
        JBNLog(@"%@ 上没有 _addBulletin:，未读感知不生效", NSStringFromClass(cls));
    }

    BOOL a = JBSHookMethod(cls, @"_addBulletin:", (IMP)JBSHookAdd, (IMP *)&gJBAddImp);
    BOOL r = JBSHookMethod(cls, @"_removeBulletin:", (IMP)JBSHookRemove, (IMP *)&gJBRemoveImp);
    JBNLog(@"挂载 %@ add=%d remove=%d", NSStringFromClass(cls), (int)a, (int)r);
}

NSInteger JBSNotifyUnreadCount(void) {
    return gJBUnread < 0 ? 0 : gJBUnread;
}

NSArray<NSString *> *JBSNotifyRecentBundleIds(void) {
    return gJBRecent ? [gJBRecent copy] : @[];
}

NSString *JBSNotifyMostRecentBundleId(void) {
    return gJBRecent.count ? gJBRecent.firstObject : nil;
}

void JBSNotifyResetCount(void) {
    gJBUnread = 0;
    [gJBByBundle removeAllObjects];
    [gJBRecent removeAllObjects];
    JBNLog(@"计数已清零");
}

BOOL JBSNotifyOpenMostRecent(void) {
    NSString *bid = JBSNotifyMostRecentBundleId();
    if (!bid.length) return NO;

    Class wsc = NSClassFromString(@"LSApplicationWorkspace");
    SEL def = NSSelectorFromString(@"defaultWorkspace");
    if (!wsc || ![wsc respondsToSelector:def]) return NO;
    id ws = nil;
    @try { ws = ((id (*)(id, SEL))objc_msgSend)(wsc, def); } @catch (id e) { return NO; }
    if (!ws) return NO;

    /* 先确认这个 bundle id 真有应用：topic 那种带后缀的标识直接 open 会失败 */
    SEL one = NSSelectorFromString(@"applicationForBundleIdentifier:");
    id proxy = nil;
    if ([ws respondsToSelector:one]) {
        @try { proxy = ((id (*)(id, SEL, id))objc_msgSend)(ws, one, bid); } @catch (id e) { proxy = nil; }
    }
    NSString *target = proxy ? bid : nil;
    if (!target) {
        /* 退一步：从 topic 里截到最后一个点之前再试一次（com.apple.X.thread-123） */
        NSRange dot = [bid rangeOfString:@"." options:NSBackwardsSearch];
        if (dot.location != NSNotFound && dot.location > 0) {
            NSString *cand = [bid substringToIndex:dot.location];
            if ([ws respondsToSelector:one]) {
                @try { proxy = ((id (*)(id, SEL, id))objc_msgSend)(ws, one, cand); } @catch (id e) { proxy = nil; }
            }
            if (proxy) target = cand;
        }
    }
    if (!target) {
        JBNLog(@"%@ 不是可用应用，跳过", bid);
        return NO;
    }

    SEL open = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (![ws respondsToSelector:open]) return NO;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(ws, open, target);
    } @catch (id e) {
        JBNLog(@"打开 %@ 抛异常 %@", target, e);
        return NO;
    }
    JBNLog(@"跳到 %@", target);
    return YES;
}
