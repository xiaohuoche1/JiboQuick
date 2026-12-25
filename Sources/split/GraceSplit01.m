#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <mach/mach.h>
#import <os/lock.h>
#import <time.h>
#import <math.h>
#import <string.h>
#import <stdlib.h>

@interface NSDistributedNotificationCenter : NSNotificationCenter
+ (instancetype)defaultCenter;
- (void)postNotificationName:(NSString *)name object:(NSString *)object userInfo:(NSDictionary *)userInfo deliverImmediately:(BOOL)deliverImmediately;
@end





static NSString *jqsObfuscatedString(const unsigned char *cipher, NSUInteger length, int multiplier, int offset) {
    char buffer[128];
    for (NSUInteger i = 0; i < length; i++) {
        buffer[i] = (char)(((int)i * multiplier + offset) ^ cipher[i]);
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}

static BOOL jqsInstallHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) {
        return NO;
    }
    IMP previous = method_setImplementation(method, replacement);
    if (original) {
        *original = previous;
    }
    return YES;
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsSpringBoardConstructor(void) {
    if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) {
        return;
    }
    jqsLoadPreferences();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, (CFNotificationCallback)jqsSchedulePreferencesReload,
                                    CFSTR("com.zer0.gracesplit.settingschanged"), NULL, 4);
}

static BOOL jqsBookmarkLaunch(id self, SEL _cmd, id icon, id location, id context);
static void jqsInstallHooks(IMP original);
static void jqsRecordMainThread(void);

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsHookConstructor(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        jqsRecordMainThread();
    });
    static const unsigned char cipher[] = {0xd7, 0x6f, 0x94, 0x10, 0x47, 0xba, 0x17, 0x42, 0xbe, 0x1e};
    NSString *className = jqsObfuscatedString(cipher, 10, -0x57, 0x84);
    Class cls = NSClassFromString(className);
    char buffer[64];
    memcpy(buffer, "icon:launchFromLocation:context:", 0x20);
    buffer[0x20] = 0;
    NSString *selectorName = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, 0x21);
    SEL selector = NSSelectorFromString(selectorName);
    Method method = class_getInstanceMethod(cls, selector);
    IMP original = NULL;
    if (method) {
        original = method_setImplementation(method, (IMP)jqsBookmarkLaunch);
        jqsOrigBookmarkLaunch = original;
    }
    jqsInstallHooks(original);
}

static void jqsRecordMainThread(void) {
    jqsMainThreadPort = mach_thread_self();
}

static BOOL jqsBookmarkLaunch(id self, SEL _cmd, id icon, id location, id context) {
    id webClip = jqsValueForKeySafe(self, @"webClip");
    id pageURL = [webClip valueForKey:@"pageURL"];
    if ([pageURL isKindOfClass:[NSURL class]] && [[pageURL scheme] isEqualToString:@"hxssplit"]) {
        NSString *top = nil;
        NSString *bottom = nil;
        NSURLComponents *components = [NSURLComponents componentsWithURL:pageURL resolvingAgainstBaseURL:NO];
        for (NSURLQueryItem *item in components.queryItems) {
            if ([item.name isEqualToString:@"top"]) {
                top = item.value;
            }
            if ([item.name isEqualToString:@"bottom"]) {
                bottom = item.value;
            }
        }
        if (top.length && bottom.length) {
            dispatch_async(dispatch_get_global_queue(0x11, 0), ^{
                jqsStartSplitPair(top, bottom);
            });
        }
        return YES;
    }
    return ((BOOL (*)(id, SEL, id, id, id))jqsOrigBookmarkLaunch)(self, _cmd, icon, location, context);
}

static void jqsInstallHooks(IMP bookmarkOriginal) {
    if (jqsBannerHookInstalled) {
        return;
    }
    Class cls = NSClassFromString(jqsSwitcherClassName());
    static const unsigned char cipherA[] = {0x86, 0x5d, 0xeb, 0xb7, 0x58, 0xee, 0xb3, 0x6e, 0xe4, 0xb1, 0x42, 0xee, 0x97, 0x45, 0x0b, 0xa0, 0x46, 0x13, 0x96, 0x4c, 0x1a, 0xb7, 0x77, 0x1d, 0xbf, 0x61, 0x1e, 0xa3, 0x51, 0x0f, 0xbd, 0x41, 0x43};
    jqsInstallHook(cls, NSSelectorFromString(jqsObfuscatedString(cipherA, 0x21, 'U', -0x27)), (IMP)jqsShouldBeginBottomEdgePan, &jqsOrigShouldBeginBottomEdgePan);
    cls = NSClassFromString(jqsSwitcherClassName());
    static const unsigned char cipherB[] = {0x33, 0xc7, 0x93, 0x5b, 0x1c, 0xd7, 0x9b, 0x12, 0xf3, 0xae, 0x7e, 0x2e, 0xf8, 0xb6, 0x64, 0x09, 0xfd, 0xb1, 0x65, 0x00, 0xdb, 0x9f, 0x5b, 0x03, 0xd1, 0xb5, 0x5f, 0x1a, 0xa1, 0x6d, 0x7c};
    Method began = class_getInstanceMethod(cls, NSSelectorFromString(jqsObfuscatedString(cipherB, 0x1f, 'C', 0x6c)));
    static const unsigned char cipherC[] = {0x83, 0x7d, 0x2f, 0xe9, 0xa4, 0x95, 0x57, 0x38, 0xd3, 0xb4, 0x62, 0x2c, 0xe0, 0xa4, 0x88, 0x63, 0x0d, 0xcb, 0x99, 0x72, 0x23, 0xfd, 0xb7, 0x89, 0x51, 0x2e, 0xce, 0xbe, 0x76, 0x36, 0xef, 0xa7, 0xc6};
    Method changed = class_getInstanceMethod(cls, NSSelectorFromString(jqsObfuscatedString(cipherC, 0x21, '9', -0x24)));
    static const unsigned char cipherD[] = {0xf9, 0x15, 0x35, 0x45, 0x66, 0xb5, 0xd5, 0xd4, 0x29, 0x5c, 0x78, 0x80, 0xd2, 0xf4, 0x1a, 0x6f, 0x77, 0x83, 0x83, 0xfe, 0x01, 0x3d, 0x55, 0x85, 0xab, 0xe0, 0x12, 0x37, 0x4f, 0x65, 0xe2};
    Method ended = class_getInstanceMethod(cls, NSSelectorFromString(jqsObfuscatedString(cipherD, 0x1f, -0x29, 0xa6)));
    Class multitaskingClass = NSClassFromString(jqsHomeGestureClassName());
    static const unsigned char cipherE[] = {0x3a, 0xc9, 0xb5, 0x5b, 0x24, 0xe0, 0xb3, 0x6b, 0x49, 0x19, 0xc0, 0x85, 0x40, 0x0a, 0xf8, 0x9c, 0x7a, 0x22, 0xc7, 0xa9, 0x62, 0x5d, 0x03, 0xdb, 0x82, 0x46, 0x59, 0xea, 0xab, 0x75, 0x21, 0xf9, 0xa9, 0x61, 0x4f, 0x1f, 0xde, 0x82, 0x1d};
    Method multitasking = class_getInstanceMethod(multitaskingClass, NSSelectorFromString(jqsObfuscatedString(cipherE, 0x27, ';', 0x65)));
    if (began && changed && ended && multitasking) {
        jqsOrigSwitcherPanBegan = method_setImplementation(began, (IMP)jqsSwitcherPanBegan);
        jqsOrigSwitcherPanChanged = method_setImplementation(changed, (IMP)jqsSwitcherPanChanged);
        jqsOrigSwitcherPanEnded = method_setImplementation(ended, (IMP)jqsSwitcherPanEnded);
        jqsOrigInMultitasking = method_setImplementation(multitasking, (IMP)jqsInMultitasking);
        cls = NSClassFromString(jqsHomeGestureClassName());
        static const unsigned char cipherF[] = {0xf9, 0x6f, 0xf1, 0x78, 0xf2, 0x96, 0x1e, 0x94, 0x3b, 0x93, 0x23, 0xb1, 0x69, 0xf3, 0x6d, 0xe9, 0x73, 0xe3, 0x70, 0x3c, 0x97, 0x1a, 0x94, 0x22, 0xbc, 0x20, 0xf9, 0x5d, 0xce, 0x76, 0xf1, 0x7b, 0xee, 0xb8, 0x02, 0x8e, 0x0c, 0xad, 0x6a, 0xa1, 0x57, 0xdb, 0x4d, 0xcf, 0x5e, 0xf4, 0x7b, 0x0b, 0x9f, 0x03, 0x85, 0x2f, 0xbb, 0x26, 0xae, 0x0d};
        jqsInstallHook(cls, NSSelectorFromString(jqsObfuscatedString(cipherF, 0x38, 'w', 0xa6)), (IMP)jqsEventGestureResponse, &jqsOrigEventGestureEndResponse);
        cls = NSClassFromString(jqsHomeGestureClassName());
        static const unsigned char cipherG[] = {0x59, 0xd9, 0x35, 0x86, 0xea, 0x50, 0x8a, 0xfa, 0x4b, 0x95, 0x17, 0x6f, 0x83, 0x04, 0x78, 0xd8, 0x20, 0x9a, 0xd4, 0x2c, 0x84, 0xe8, 0x72, 0xb0, 0x10, 0x42, 0xa4, 0x29, 0x77, 0xc4, 0x28, 0x68, 0xc8, 0x2a, 0x84, 0xfc, 0x55, 0xb1, 0xbe};
        jqsInstallHook(cls, NSSelectorFromString(jqsObfuscatedString(cipherG, 0x27, -0x5b, 6)), (IMP)jqsActivatingResponse, &jqsOrigActivatingResponse);
    }
    if (!jqsSplitGroups) {
        jqsSplitGroups = [NSMutableArray array];
    }
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/var/mobile/Library/Caches/hxs-split-groups" error:nil];
    for (NSString *file in files) {
        if (![file hasSuffix:@".plist"]) {
            continue;
        }
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:[@"/var/mobile/Library/Caches/hxs-split-groups" stringByAppendingPathComponent:file]];
        NSString *top = dict[@"top"];
        NSString *bottom = dict[@"bottom"];
        if (![top isKindOfClass:[NSString class]] || ![bottom isKindOfClass:[NSString class]]) {
            continue;
        }
        if (!jqsSplitClipIdForPair(jqsPairKey(top, bottom))) {
            jqsDeleteSplitPairFiles(top, bottom);
            continue;
        }
        BOOL exists = NO;
        for (_JQS1027eee4 *group in jqsSplitGroups) {
            exists = ([group.top isEqualToString:top] && [group.bottom isEqualToString:bottom]) || exists;
        }
        if (exists) {
            continue;
        }
        _JQS1027eee4 *group = [_JQS1027eee4 new];
        group.top = top;
        group.bottom = bottom;
        group.ratio = [dict[@"ratio"] doubleValue];
        group.mini = [dict[@"mini"] integerValue];
        group.orient = 1;
        group.topName = [dict[@"topName"] length] ? dict[@"topName"] : nil;
        group.bottomName = [dict[@"bottomName"] length] ? dict[@"bottomName"] : nil;
        NSString *base = jqsSplitGroupBasePath(top, bottom);
        NSData *topData = [NSData dataWithContentsOfFile:[base stringByAppendingString:@"-1.jpg"]];
        NSData *bottomData = [NSData dataWithContentsOfFile:[base stringByAppendingString:@"-2.jpg"]];
        if (topData) {
            double scale = [dict[@"topScale"] doubleValue];
            group.topShot = [UIImage imageWithData:topData scale:scale >= 1.0 ? scale : 1.0];
        }
        if (bottomData) {
            double scale = [dict[@"bottomScale"] doubleValue];
            group.bottomShot = [UIImage imageWithData:bottomData scale:scale >= 1.0 ? scale : 1.0];
        }
        [jqsSplitGroups addObject:group];
    }
    static const unsigned char cipherH[] = {0x73, 0xb7, 0x8c, 0xf3, 0x01, 0x20, 0x7a, 0xa0, 0xbf, 0xf4, 0x06, 0x24, 0x74, 0x94, 0xb4, 0xd2, 0x04, 0x20, 0x77, 0xac, 0xab, 0xf7, 0x1a, 0x22, 0x71, 0x83, 0xa7, 0xe5, 0x24, 0x24, 0x77, 0x8f, 0xa5, 0xe7, 0x3c, 0x56, 0x71, 0x9e};
    cls = NSClassFromString(jqsObfuscatedString(cipherH, 0x26, -0x2b, 0x20));
    Method setTitleItems = class_getInstanceMethod(cls, @selector(setTitleItems:));
    static const unsigned char cipherI[] = {0xa1, 0x74, 0x24, 0xdb, 0xa7, 0x79, 0x20, 0xee, 0x83, 0x7d, 0x2d, 0xea, 0xb5, 0x3f, 0x25, 0xed, 0xab, 0x6c, 0x21, 0x0b, 0xdb, 0x99, 0x06};
    Method setTitleItemsAnimated = class_getInstanceMethod(cls, NSSelectorFromString(jqsObfuscatedString(cipherI, 0x17, '?', -0x2e)));
    if (setTitleItems) {
        jqsOrigSetTitleItems = method_setImplementation(setTitleItems, (IMP)jqsSetTitleItemsHook);
    }
    if (setTitleItemsAnimated) {
        jqsOrigSetTitleItemsAnimated = method_setImplementation(setTitleItemsAnimated, (IMP)jqsSetTitleItemsAnimatedHook);
    }
    if (!jqsSwitcherHooksInstalled) {
        jqsSwitcherHooksInstalled = YES;
        cls = NSClassFromString(jqsSBMainSwitcherCoordinatorName());
        static const unsigned char cipherJ[] = {0x8e, 0xcd, 0x1e, 0x40, 0x92, 0xc6, 0x0e, 0x5a, 0xa6, 0xcd, 0x31, 0x68, 0xbc, 0xf8, 0x27, 0x53, 0xa2, 0xe4, 0x33, 0x76, 0xae, 0x12, 0x57, 0x9d, 0xc7, 0x48, 0x4b, 0x89, 0xc5, 0x03, 0x57, 0x85, 0xf9, 0x1e, 0x7e, 0xa7, 0xe1, 0x22, 0x6a, 0xb1, 0xcc, 0x36, 0x9a, 0xd1, 0x43, 0x5f, 0x9d, 0xf1, 0x1d, 0x5a, 0xab, 0xc5, 0x18, 0x71, 0xae, 0xec, 0x6f, 0x74, 0xa0, 0xfe, 0x1b, 0x63, 0xa2, 0xf3, 0x52, 0x94, 0x8d};
        jqsInstallHook(cls, NSSelectorFromString(jqsObfuscatedString(cipherJ, 0x43, -0x43, -3)), (IMP)jqsDeletedDisplayItemHook, &jqsOrigDeletedDisplayItem);
        cls = NSClassFromString(jqsSwitcherControllerClassName());
        static const unsigned char cipherK[] = {0xdf, 0xbf, 0x8d, 0x9a, 0x6b, 0x69, 0x59, 0x2c, 0x38, 0x2a, 0x13, 0xe1, 0xd6, 0xc7, 0xa7, 0xb7, 0x82, 0x64, 0x66, 0x61, 0x55, 0x3f, 0x34, 0x01, 0xe7, 0xf7, 0xdf, 0xd6, 0xa6, 0x8c, 0x97, 0x65, 0x4c, 0x54, 0x35, 0x22, 0x0f, 0x0e, 0xe4, 0x99};
        jqsInstallHook(cls, NSSelectorFromString(jqsObfuscatedString(cipherK, 0x28, 0x13, 0xbe)), (IMP)jqsAnimationControllerHook, &jqsOrigAnimationController);
        cls = NSClassFromString(jqsSBMainWorkspaceName());
        static const unsigned char cipherL[] = {0xbc, 0x0b, 0x81, 0xe1, 0x6c, 0xef, 0x51, 0xd5, 0x6f, 0xb4, 0x30, 0xb2, 0x14, 0x9b, 0x09, 0x61, 0xfc, 0x70, 0xfb, 0x51, 0xce, 0x3f, 0xb0, 0x13, 0x9f, 0x4c, 0x6e, 0xfc, 0x63, 0xcb, 0x42, 0xd6, 0x30, 0xf4, 0x2f, 0x85, 0x03, 0x93, 0xe1, 0x71, 0xef, 0x49, 0xc3, 0x06};
        jqsInstallHook(cls, NSSelectorFromString(jqsObfuscatedString(cipherL, 0x2c, -0x75, -0x1d)), (IMP)jqsExecuteTransitionHook, &jqsOrigExecuteTransition);
        static const unsigned char cipherM[] = {0xea, 0xe2, 0xc3, 0x0b, 0x23, 0x55, 0x40, 0x6f, 0xb0, 0xa8, 0xcf, 0xca, 0xe4, 0x17, 0x3a, 0x36, 0x40, 0x7f, 0x99, 0x8d, 0xa6, 0xc9, 0xfd, 0x1f, 0x32, 0x3c, 0x4e, 0x62, 0x88, 0x97, 0x89, 0xd3, 0xeb, 0xc2, 0x15, 0x2b, 0x54, 0x78, 0x60, 0x98, 0xa4, 0xd5, 0xfd, 0xd6, 0x1f, 0x3b, 0x4d, 0x4b, 0x6d, 0x95, 0xa5};
        cls = NSClassFromString(jqsObfuscatedString(cipherM, 0x33, -0x19, 0xb9));
        static const unsigned char cipherN[] = {0x7f, 0xb8, 0x1e, 0x4e, 0xb9, 0x1b, 0x46, 0x8c, 0x1c, 0x47, 0x8c, 0x0b, 0x41, 0xae, 0x1e, 0x46, 0xa2, 0x0e, 0x4b, 0xb3, 0x28, 0x48, 0x93, 0x1e, 0x5c, 0xba, 0x08, 0x48, 0xa0, 0x16, 0x44, 0xb2, 0xd3, 0x48, 0xb3, 0xef, 0x49, 0x92, 0xec, 0x59, 0xb1, 0xf7, 0x57, 0xe3, 0xf7, 0x4c, 0xbf, 0xeb, 0x55, 0x93, 0xe7, 0x5f, 0xb8, 0xeb, 0x57, 0xe7, 0xff, 0x5a, 0xaa, 0xe1, 0x60, 0xad, 0xeb, 0x5b, 0x93, 0xe2, 0x42, 0x88, 0xe3, 0x59, 0xa1, 0xe2, 0x56, 0x97, 0xeb, 0x41, 0x90, 0xb5};
        Method breadcrumb = class_getClassMethod(cls, NSSelectorFromString(jqsObfuscatedString(cipherN, 0x4e, -0x55, 0x20)));
        if (breadcrumb && method_getTypeEncoding(breadcrumb)[0] == 'B') {
            jqsOrigShouldAddBreadcrumb = method_setImplementation(breadcrumb, (IMP)jqsShouldAddBreadcrumbHook);
        }
        static const unsigned char cipherO[] = {0xf0, 0xac, 0x70, 0xe7, 0xa0, 0x74, 0x28, 0xdf, 0x9f, 0x23, 0xfd};
        cls = NSClassFromString(jqsObfuscatedString(cipherO, 0xb, 'K', 0xa3));
        jqsInstallHook(cls, NSSelectorFromString(jqsIsIconVisibleSelectorName()), (IMP)jqsIconModelHook, &jqsOrigIconModelMethod);
        dispatch_async(dispatch_get_main_queue(), ^{
            jqsStartSplitClipTimer();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8000000000), dispatch_get_main_queue(), ^{
            jqsCleanStaleSplitClips();
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5000000000), dispatch_get_main_queue(), ^{
        jqsRestoreSplitClips();
    });
    static const unsigned char cipherP[] = {0xd3, 0x13, 0x6c, 0x9c, 0xb0, 0xfc, 0x00, 0x5e, 0x6b, 0xb8, 0xde, 0x12, 0x23, 0x73, 0xac, 0xde, 0xfe, 0x0f, 0x57, 0x71, 0x90, 0xc0, 0x05, 0x33, 0x71, 0x87, 0xdb, 0xff, 0x35, 0x42, 0x90};
    cls = NSClassFromString(jqsObfuscatedString(cipherP, 0x1f, -0x2f, 0x80));
    static const unsigned char cipherQ[] = {0x4f, 0x3d, 0xf7, 0xdd, 0x83, 0x7f, 0x24, 0x19, 0xdd, 0xb3, 0x64, 0x52, 0x3f, 0xfb, 0xbe, 0x75, 0x54, 0x11, 0xe7, 0x94, 0x87, 0x43, 0x24, 0xed, 0xd7, 0x9e, 0x7e, 0x3e, 0x47, 0xcb, 0xa7, 0x75, 0x22, 0x07, 0xd7, 0xb1, 0x44, 0x55, 0x13, 0xf1, 0xa6, 0x94, 0x11, 0x2b, 0xe4, 0xca, 0x87, 0x70, 0x30, 0xf0, 0xd2, 0x89, 0x70, 0x32, 0x12, 0xda, 0xaa, 0x30, 0x58, 0x03, 0xf0, 0xbe, 0x93, 0x55, 0x15, 0xfb, 0xac, 0x9a, 0x1f};
    Method banner = class_getInstanceMethod(cls, NSSelectorFromString(jqsObfuscatedString(cipherQ, 0x45, '1', 0x21)));
    if (banner) {
        jqsBannerHookInstalled = YES;
        jqsOrigBannerExecute = method_setImplementation(banner, (IMP)jqsBannerPairHook);
    }
    (void)bookmarkOriginal;
}

BOOL jqsTouchBridgeHasBundle(NSString *bundleId) {
    BOOL result = NO;
    if (bundleId.length && jqsTouchBundles) {
        @synchronized (jqsTouchBundles) {
            result = [jqsTouchBundles containsObject:bundleId];
        }
    }
    return result;
}

int jqsTouchPidForBundle(NSString *bundleId) {
    int result = 0;
    if (bundleId.length && jqsTouchBundles) {
        @synchronized (jqsTouchBundles) {
            result = [jqsTouchPids[bundleId] intValue];
        }
    }
    return result;
}

NSInteger jqsOrientationForBundle(NSString *bundleId) {
    NSInteger result = 0;
    if (bundleId.length && jqsTouchBundles) {
        @synchronized (jqsTouchBundles) {
            id value = jqsTouchOrientations[bundleId];
            result = value ? [value integerValue] : 0;
        }
    }
    return result;
}

CGRect jqsFixedBoundsForBundle(NSString *bundleId) {
    CGRect bounds = [UIScreen mainScreen].fixedCoordinateSpace.bounds;
    NSInteger orientation = jqsOrientationForBundle(bundleId);
    BOOL landscape = (NSUInteger)(orientation - 3) < 2;
    return CGRectMake(0, 0, landscape ? bounds.size.height : bounds.size.width,
                      landscape ? bounds.size.width : bounds.size.height);
}

CGAffineTransform jqsTransformForBundle(NSString *bundleId) {
    return jqsOrientationTransform(jqsOrientationForBundle(bundleId));
}

CGAffineTransform jqsOrientationTransform(NSInteger orientation) {
    CGRect bounds = [UIScreen mainScreen].fixedCoordinateSpace.bounds;
    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;
    if (orientation == 2) {
        return CGAffineTransformMake(-1, 0, 0, -1, width, height);
    }
    if (orientation == 3) {
        return CGAffineTransformMake(0, -1, 1, 0, 0, height);
    }
    if (orientation == 4) {
        return CGAffineTransformMake(0, 1, -1, 0, width, 0);
    }
    return CGAffineTransformIdentity;
}

NSString *jqsCurrentThreadVScreenTarget(void) {
    id target = [NSThread currentThread].threadDictionary[@"mcp.vscreen.target"];
    return [target isKindOfClass:[NSString class]] ? target : nil;
}

void jqsSetVScreenTarget(NSString *bundleId) {
    if (!bundleId.length) {
        [[NSThread currentThread].threadDictionary removeObjectForKey:@"mcp.vscreen.target"];
    } else {
        [NSThread currentThread].threadDictionary[@"mcp.vscreen.target"] = [bundleId copy];
    }
    NSString *target = bundleId.length ? [bundleId copy] : nil;
    @synchronized ([_JQS67543cb4 class]) {
        if (target == jqsVScreenTarget || [target isEqualToString:jqsVScreenTarget]) {
            return;
        }
        jqsVScreenTarget = target;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        jqsCurrentVScreenTarget = target;
        jqsHandleForegroundApp(jqsCurrentVScreenTarget);
    });
}

void jqsPingTouchBridgeAsync(NSString *bundleId) {
    jqsPingTouchBridge(bundleId, NO);
}

static void jqsPostTouchMessage(NSDictionary *message);

BOOL jqsPingTouchBridge(NSString *bundleId, BOOL force) {
    jqsDetectBridgeOnce();
    int pid = jqsTouchPidForBundle(bundleId);
    if (!jqsTouchBridgeEnabled || pid < 1) {
        return NO;
    }
    BOOL shouldPing;
    BOOL result;
    @synchronized (jqsTouchBundles) {
        if (!jqsPingState) {
            jqsPingState = [NSMutableDictionary dictionary];
        }
        id state = jqsPingState[@(pid)];
        if (!force) {
            if ([state boolValue]) {
                shouldPing = NO;
                result = YES;
            } else if (!state) {
                shouldPing = YES;
                result = NO;
            } else {
                shouldPing = [jqsPingTimes[@(pid)] timeIntervalSinceNow] <= -3.0;
                result = NO;
            }
        } else {
            shouldPing = YES;
            result = NO;
        }
    }
    if (shouldPing) {
        __block BOOL pong = NO;
        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
        int token = 0;
        NSString *name = [NSString stringWithFormat:@"com.zer0.gracemcp.touch.pong.%d", pid];
        notify_register_dispatch(name.UTF8String, &token, dispatch_get_global_queue(0x19, 0), ^(int registeredToken) {
            jqsSignalDoneBlock(semaphore, &pong);
        });
        for (int i = 0; i < 5; i++) {
            if (pong) {
                break;
            }
            jqsPostTouchMessage(@{@"pid": @(pid), @"ping": @YES});
            dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 200000000));
        }
        notify_cancel(token);
        BOOL changed;
        @synchronized (jqsTouchBundles) {
            id state = jqsPingState[@(pid)];
            changed = (pong != [state boolValue]) || !state;
            jqsPingState[@(pid)] = @(pong);
            if (!jqsPingTimes) {
                jqsPingTimes = [NSMutableDictionary dictionary];
            }
            jqsPingTimes[@(pid)] = [NSDate date];
        }
        if (changed) {
            dispatch_async(dispatch_get_main_queue(), ^{
                jqsLayoutAllItems();
            });
        }
        result = pong;
    }
    return result;
}

BOOL jqsSendTouchEvents(NSString *bundleId, NSArray *events, NSString **error) {
    int pid = jqsTouchPidForBundle(bundleId);
    if (pid < 1) {
        if (error) {
            *error = [NSString stringWithFormat:@"%@ 没有钉在浮窗里", bundleId];
        }
        return NO;
    }
    double now = CFAbsoluteTimeGetCurrent();
    id ackState;
    double lastKick;
    double lastAck;
    @synchronized (jqsTouchBundles) {
        if (!jqsTouchAckState) {
            jqsTouchAckState = [NSMutableDictionary dictionary];
        }
        if (!jqsTouchLastKick) {
            jqsTouchLastKick = [NSMutableDictionary dictionary];
        }
        if (!jqsTouchLastAck) {
            jqsTouchLastAck = [NSMutableDictionary dictionary];
        }
        ackState = jqsTouchAckState[@(pid)];
        lastKick = [jqsTouchLastKick[@(pid)] doubleValue];
        lastAck = [jqsTouchLastAck[@(pid)] doubleValue];
        if (!jqsTouchAckTokens[@(pid)]) {
            if (!jqsTouchAckTokens) {
                jqsTouchAckTokens = [NSMutableDictionary dictionary];
            }
            int token = 0;
            NSString *name = [NSString stringWithFormat:@"com.zer0.gracemcp.touch.ack.%d", pid];
            NSNumber *key = @(pid);
            notify_register_dispatch(name.UTF8String, &token, dispatch_get_global_queue(0x19, 0), ^(int registeredToken) {
                @synchronized (jqsTouchBundles) {
                    jqsTouchLastAck[key] = @(CFAbsoluteTimeGetCurrent());
                    if (!jqsTouchAckState[key]) {
                        jqsTouchAckState[key] = @YES;
                    }
                }
            });
            jqsTouchAckTokens[@(pid)] = @(token);
        }
    }
    BOOL kicked = NO;
    if (lastAck < lastKick && lastKick > 0 && ![ackState isEqual:@NO] && now - lastKick > 1.0) {
        kicked = YES;
    }
    if (kicked) {
        if (!ackState && jqsPingTouchBridge(bundleId, YES)) {
            @synchronized (jqsTouchBundles) {
                jqsTouchAckState[@(pid)] = @NO;
            }
        } else {
            NSString *name = [NSString stringWithFormat:@"com.zer0.gracemcp.touch.kicked.%d", pid];
            __block BOOL done = NO;
            dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
            int token = 0;
            notify_register_dispatch(name.UTF8String, &token, dispatch_get_global_queue(0x19, 0), ^(int registeredToken) {
                jqsSignalPongBlock(semaphore, &done);
            });
            jqsPostTouchKickBlock(pid);
            if (!done) {
                dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 500000000));
            }
            notify_cancel(token);
            if (!jqsPingTouchBridge(bundleId, YES)) {
                @synchronized (jqsTouchBundles) {
                    [jqsTouchLastKick removeObjectForKey:@(pid)];
                }
                if (error) {
                    *error = @"触摸桥没回话";
                }
                return NO;
            }
        }
    }
    @synchronized (jqsTouchBundles) {
        if (lastKick <= 0 || lastKick <= lastAck || kicked) {
            jqsTouchLastKick[@(pid)] = @(CFAbsoluteTimeGetCurrent());
        }
    }
    NSMutableArray *converted = [NSMutableArray arrayWithCapacity:events.count];
    double totalDelay = 0;
    for (NSDictionary *event in events) {
        double delay = [event[@"delay_ms"] doubleValue];
        if (delay < 0) {
            delay = 0;
        }
        CGPoint point = CGPointMake([event[@"x"] doubleValue], [event[@"y"] doubleValue]);
        CGPoint convertedPoint = jqsInverseTransformPoint(bundleId, point);
        NSMutableDictionary *copy = [event mutableCopy];
        copy[@"x"] = @(convertedPoint.x);
        copy[@"y"] = @(convertedPoint.y);
        [converted addObject:copy];
        totalDelay += delay;
    }
    jqsPostTouchMessage(@{@"pid": @(pid), @"events": converted});
    usleep((useconds_t)(totalDelay * 1000.0));
    return YES;
}

BOOL jqsSendText(NSString *bundleId, NSString *text, NSString *key, NSString **error) {
    int pid = jqsTouchPidForBundle(bundleId);
    if (pid < 1) {
        if (error) {
            *error = [NSString stringWithFormat:@"%@ 没有钉在浮窗里", bundleId];
        }
        return NO;
    }
    if (!jqsPingTouchBridge(bundleId, NO)) {
        if (error) {
            *error = [NSString stringWithFormat:@"%@ 里没有触摸桥", bundleId];
        }
        return NO;
    }
    __block int result = 0;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    int okToken = 0;
    int failToken = 0;
    NSString *okName = [NSString stringWithFormat:@"com.zer0.gracemcp.text.ok.%d", pid];
    notify_register_dispatch(okName.UTF8String, &okToken, dispatch_get_global_queue(0x19, 0), ^(int token) {
        result = 1;
        dispatch_semaphore_signal(semaphore);
    });
    NSString *failName = [NSString stringWithFormat:@"com.zer0.gracemcp.text.fail.%d", pid];
    notify_register_dispatch(failName.UTF8String, &failToken, dispatch_get_global_queue(0x19, 0), ^(int token) {
        result = -1;
        dispatch_semaphore_signal(semaphore);
    });
    NSMutableDictionary *message = [@{@"pid": @(pid)} mutableCopy];
    if (!key.length) {
        message[@"text"] = text ?: @"";
    } else {
        message[@"key"] = key;
    }
    jqsPostTouchMessage(message);
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 2000000000));
    notify_cancel(okToken);
    notify_cancel(failToken);
    BOOL ok = result == 1;
    if (error && !ok) {
        *error = result < 0 ? @"浮窗里的 App 没有聚焦的输入框，先点一下输入框"
                            : @"浮窗里的 App 没回话（触摸桥是旧版？把 App 关掉重开）";
    }
    return ok;
}

static void jqsPostTouchMessage(NSDictionary *message) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.zer0.gracemcp.touch"
                                                                    object:string
                                                                  userInfo:nil
                                                        deliverImmediately:YES];
}

@implementation _JQSb1c15099

- (NSInteger)sceneViewPresentationPriority:(id)sceneView {
    return 1000;
}

- (NSString *)description {
    return @"hxs-vscreen";
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *signature = [super methodSignatureForSelector:selector];
    if (!signature) {
        NSUInteger count = [NSStringFromSelector(selector) componentsSeparatedByString:@":"].count;
        NSMutableString *types = [NSMutableString stringWithString:@"q@:"];
        while (--count) {
            [types appendString:@"@"];
        }
        signature = [NSMethodSignature signatureWithObjCTypes:types.UTF8String];
    }
    return signature;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    NSInteger result = 0;
    [invocation setReturnValue:&result];
}

@end

@implementation _JQS573996df
@end

@implementation _JQS61912705

- (void)fire:(id)sender {
    if (self.block) {
        ((void (^)(id))self.block)(sender);
    }
}

@end

@implementation _JQSe8418aa5

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -28, -28), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    if (view == self && !CGRectContainsPoint(self.bounds, point)) {
        return nil;
    }
    return view;
}

@end

@implementation _JQSe4c26db8

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    CGPoint point = [touch locationInView:self];
    self.downPoint = [self convertPoint:point toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    if (self.onTouch) {
        self.onTouch(YES);
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.onTouch) {
        return;
    }
    self.onTouch(NO);
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.onTouch) {
        return;
    }
    self.onTouch(NO);
}

@end

@implementation _JQS0d5e4b2e

// 0.8.37：托管全屏时，被托管的场景不在系统前台，SpringBoard 的「上滑回桌面 /
// 上滑进多任务」手势压根不认这扇窗，把底部那一带让出去也没用（0.8.29 试过，
// 事件落到桌面窗口后什么都不发生，反而让 App 自己底部按钮点不动）。
// 所以改成自己做：底部边缘上滑 → 收掉这扇托管窗、App 送回后台，直接回桌面。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    if (view == self) return nil;
    return view;
}

- (void)jqsEscapePan:(UIScreenEdgePanGestureRecognizer *)g {
    NSString *fb = jqsFullscreenBundle;
    if (!fb.length || !jqsIsDirectFullscreen(fb)) return;
    _JQS573996df *it = jqsItemsByBundle[fb];
    if (!it || it.window != self) return;
    if (g.state == UIGestureRecognizerStateEnded) {
        CGPoint t = [g translationInView:self];
        CGPoint v = [g velocityInView:self];
        if (t.y <= -50.0 || v.y <= -600.0) {
            jqsLog(@"全屏手势：底部上滑 %.0fpt（速度 %.0f）→ 退出全屏回桌面", t.y, v.y);
            jqsCloseItemForBundle(fb);
        }
    }
}

- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches && self.onTouchDown) {
        for (UITouch *touch in [event touchesForWindow:self]) {
            if (touch.phase == UITouchPhaseBegan) {
                self.onTouchDown();
                break;
            }
        }
    }
    [super sendEvent:event];
    if (event.type == UIEventTypeTouches && self.onTouchUp) {
        for (UITouch *touch in [event touchesForWindow:self]) {
            if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) {
                self.onTouchUp();
                break;
            }
        }
    }
}

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
}

@end

static BOOL jqsPointInView(CGPoint point, UIView *view);

@implementation _JQS5693c548

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) {
        CGPoint point = [self.view convertPoint:[touch locationInView:self.view]
                            toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
        if (!CGRectIsEmpty(jqsKeyboardFrame) && CGRectContainsPoint(jqsKeyboardFrame, point)) {
            for (_JQS573996df *item in jqsItemsByBundle.allValues) {
                if ([[item.splitMenu viewWithTag:0x20] isFirstResponder]) {
                    self.state = UIGestureRecognizerStateFailed;
                    return;
                }
            }
        }
    }
    _JQS573996df *best = nil;
    BOOL menuHit = NO;
    CGPoint point = CGPointZero;
    for (UITouch *touch in touches) {
        point = [self.view convertPoint:[touch locationInView:self.view]
                    toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
        if (jqsPanel.expanded && !jqsPanel.closing && !jqsPanel.window.isHidden) {
            BOOL cellHit = NO;
            for (UIView *cell in jqsPanel.cells) {
                if (jqsPointInView(point, cell)) {
                    cellHit = YES;
                    break;
                }
            }
            if (!cellHit) {
                jqsSetPanelExpanded(NO);
            }
        }
        if (jqsBar && !jqsBar.buttons.isHidden && jqsBar.buttons.alpha >= 0.5 &&
            !jqsPointInView(point, jqsBar.buttons)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                jqsResetKeyboardLayoutBlock();
            });
        }
        for (_JQS573996df *item in jqsItemsByBundle.allValues) {
            UIWindow *window = item.window;
            if (!window || window.isHidden || window.alpha < 0.01) {
                continue;
            }
            if (!item.controls.isHidden && !jqsPointInView(point, item.controls) &&
                !jqsPointInView(point, item.grabber)) {
                jqsSetControlsVisible(item, NO);
            }
            UIView *menu2 = [item.splitMenu viewWithTag:2];
            UIView *menu3 = [item.splitMenu viewWithTag:3];
            BOOL menu2Miss = !menu2 || menu2.isHidden || menu2.alpha <= 0.5 || jqsPointInView(point, menu2);
            BOOL hideMenu = NO;
            if (!menu2Miss) {
                hideMenu = YES;
            } else if (menu3 && !menu3.isHidden && menu3.alpha > 0.5 && !jqsPointInView(point, menu3)) {
                hideMenu = YES;
            }
            if (hideMenu) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    jqsSetSplitMenuMode(item, 0);
                });
            }
            if (menu3 && !menu3.isHidden && menu3.alpha > 0.5) {
                menuHit = jqsPointInView(point, menu3) || menuHit;
            }
            if (!item.minimized && jqsPointInView(point, item.content)) {
                if (!best || window.windowLevel > best.window.windowLevel) {
                    best = item;
                }
            }
        }
    }
    if (best) {
        jqsRaiseItem(best);
    }
    if (best.splitRole && !menuHit) {
        if (best.splitRole != jqsFocusedSplitRole && jqsSplitEnabled) {
            CGAffineTransform inverted = CGAffineTransformInvert(jqsOrientationTransform(jqsOrientation));
            CGFloat inset = jqsKeyboardToolbar ? 34 : 14;
            CGRect rect = CGRectMake(jqsSplitFrame.origin.x, jqsSplitFrame.origin.y - inset,
                                     jqsSplitFrame.size.width, jqsSplitFrame.size.height + inset);
            if (CGRectContainsPoint(rect, CGPointApplyAffineTransform(point, inverted))) {
                UIView *focusedHost = jqsFocusedSplitRole >= 1
                    ? jqsFindSceneHost(jqsSplitItem(jqsFocusedSplitRole).sceneView) : nil;
                BOOL focusedLive = focusedHost && focusedHost.window && !focusedHost.hidden &&
                                   focusedHost.bounds.size.width > 1.0 &&
                                   focusedHost.bounds.size.height > 1.0;
                if (focusedLive && jqsKeyboardHeight(NULL)) {
                    self.state = UIGestureRecognizerStateFailed;
                    return;
                }
            }
        }
        if (best.scene && !best.splitAway) {
            Class cls = NSClassFromString(jqsSBMainWorkspaceName());
            id shared = [cls respondsToSelector:@selector(sharedInstance)] ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance)) : nil;
            id focusController = jqsValueForKeySafe(shared, @"keyboardFocusController");
            static const unsigned char cipher[] = {0xdf, 0x1e, 0x55, 0x81, 0xf0, 0x16, 0x5f, 0x8a, 0xb1, 0xd7, 0x2d, 0x7a, 0xbb, 0xf4, 0x27, 0x63, 0x9c, 0xf2, 0x12, 0x70, 0x85, 0xcc, 0x02, 0x4a, 0xc8, 0xc7, 0x1d, 0x5a, 0x8d, 0xae, 0xea, 0x7d, 0x69, 0xa2, 0xfd, 0x23, 0x7a, 0xbc, 0xe8, 0x36, 0x4d, 0x8b, 0x92};
            SEL selector = NSSelectorFromString(jqsObfuscatedString(cipher, 0x2b, -0x3d, 0xaa));
            BOOL canRequestFocus = [focusController respondsToSelector:selector];
            if (canRequestFocus) {
                (void)best.bundleId;
                if (jqsSplitEnabled == YES && jqsFocusedSplitRole >= 1 && jqsFocusedSplitRole != best.splitRole) {
                    jqsSendKeyboardAction(YES);
                }
            }
            jqsKeyboardClaimRole = best.splitRole;
            jqsKeyboardClaimAt = CACurrentMediaTime();
            if (jqsFocusedSplitRole != best.splitRole) {
                jqsFocusedSplitRole = best.splitRole;
                jqsKeyboardLayoutDirty = YES;
                jqsUpdateWindowLevels();
                for (NSInteger role = 1; role < 3; role++) {
                    _JQS573996df *item = jqsSplitItem(role);
                    if (item.splitMenu) {
                        jqsLayoutSplitMenu(item, item.splitMenu.bounds.size.width, item.splitMenu.bounds.size.height);
                    }
                }
            }
            if (canRequestFocus) {
                @try {
                    ((void (*)(id, SEL, id, NSString *, void (^)(void)))objc_msgSend)(
                        focusController, selector, best.scene, @"hxs-split-tap", ^{
                            jqsEmptyBlock();
                        });
                } @catch (NSException *exception) {
                    self.state = UIGestureRecognizerStateFailed;
                    return;
                }
            }
            {
                NSString *identifier = [best.scene identifier];
                __weak _JQS573996df *weakBest = best;
                __block int retryCount = 0;
                __block id retryBlock = ^{
                    jqsRetrySplitTap(focusController, identifier, selector, weakBest, &retryCount, &retryBlock);
                };
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150000000), dispatch_get_main_queue(), retryBlock);
            }
        }
    }
    self.state = UIGestureRecognizerStateFailed;
}

@end

static BOOL jqsPointInView(CGPoint point, UIView *view) {
    if (!view) {
        return NO;
    }
    CGRect bounds = view.bounds;
    CGPoint converted = [view convertPoint:point fromCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    return CGRectContainsPoint(bounds, converted);
}

void jqsSetControlsVisible(_JQS573996df *item, BOOL visible) {
    NSUInteger seq = item.controlsSeq + 1;
    item.controlsSeq = seq;
    if (visible) {
        item.controls.hidden = NO;
    }
    [UIView animateWithDuration:0.18 animations:^{
        jqsControlsAlphaBlock(item, visible);
    } completion:^(BOOL finished) {
        jqsControlsHideBlock(item, seq, visible, finished);
    }];
    if (visible) {
        __weak _JQS573996df *weakItem = item;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3000000000), dispatch_get_main_queue(), ^{
            jqsControlsTimeoutBlock(weakItem, seq);
        });
    }
}

void jqsSetSplitMenuMode(_JQS573996df *item, NSInteger mode) {
    if (mode) {
        jqsRefreshSplitMenuIcons(item);
    }
    UIView *menu2 = [item.splitMenu viewWithTag:2];
    UIView *menu3 = [item.splitMenu viewWithTag:3];
    UIView *backdrop = [item.splitMenu viewWithTag:1];
    backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    if (!mode) {
        UIView *field = [menu3 viewWithTag:0x20];
        if (field.isFirstResponder) {
            [field resignFirstResponder];
        }
        for (UIView *menu in @[menu2, menu3]) {
            if (!menu.isHidden) {
                [UIView animateWithDuration:0.15 animations:^{
                    jqsFadeShrinkView80(menu);
                } completion:^(BOOL finished) {
                    jqsHideResetView(menu, finished);
                }];
            }
        }
        [UIView animateWithDuration:0.15 animations:^{
            jqsShowView(backdrop);
        }];
        return;
    }
    UIView *menu = mode == 1 ? menu2 : menu3;
    menu2.hidden = mode != 1;
    menu3.hidden = mode != 2;
    backdrop.alpha = 0;
    menu.alpha = 0;
    CGFloat height = menu.bounds.size.height;
    CGAffineTransform transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.6, 0.6),
                                                          CGAffineTransformMakeTranslation(0, -(height * 0.4) * 0.5));
    menu.transform = transform;
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        jqsShowResetView(menu);
    } completion:nil];
    NSInteger value = [item.splitMenu.accessibilityValue integerValue];
    item.splitMenu.accessibilityValue = [NSString stringWithFormat:@"%lu", (unsigned long)(value + 1)];
    if (mode != 2) {
        __weak _JQS573996df *weakItem = item;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5000000000), dispatch_get_main_queue(), ^{
            jqsCloseSplitMenuIfCurrent(weakItem, value + 1);
        });
    }
}

void jqsRaiseItem(_JQS573996df *item) {
    if (item.raisedAt == jqsRaiseSeq && item.raisedAt) {
        return;
    }
    item.raisedAt = ++jqsRaiseSeq;
    jqsUpdateWindowLevels();
}

JQSGeometry jqsCurrentGeometry(void) {
    __block JQSGeometry geometry;
    void (^block)(void) = ^{
        jqsCaptureGeometryBlock(&geometry);
    };
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
    return geometry;
}

CGSize jqsFixedSize(void) {
    return [UIScreen mainScreen].fixedCoordinateSpace.bounds.size;
}

BOOL jqsPointInSplitHandle(CGPoint point) {
    if (!jqsSplitTopBundleId || !jqsSplitEnabled || jqsSplitGestureArmed) {
        return NO;
    }
    if (CGRectIsEmpty(jqsSplitFrame)) {
        return NO;
    }
    CGAffineTransform inverted = CGAffineTransformInvert(jqsOrientationTransform(jqsOrientation));
    CGPoint userPoint = CGPointApplyAffineTransform(point, inverted);
    CGSize size = jqsFixedSize();
    CGFloat limit = (NSUInteger)(jqsOrientation - 3) < 2 ? size.width : size.height;
    CGFloat handle = MAX(jqsKeyboardScale * 56, 60);
    BOOL vertical = userPoint.y > CGRectGetMaxY(jqsSplitFrame) - handle &&
                    userPoint.x >= CGRectGetMinX(jqsSplitFrame) &&
                    userPoint.x <= CGRectGetMaxX(jqsSplitFrame);
    BOOL horizontal = userPoint.x < CGRectGetMinX(jqsSplitFrame) + jqsSplitFrame.size.width * 0.25 ||
                      userPoint.x > CGRectGetMaxX(jqsSplitFrame) - jqsSplitFrame.size.width * 0.25;
    if (limit - CGRectGetMaxY(jqsSplitFrame) < 40) {
        return vertical && horizontal;
    }
    return NO;
}

@implementation _JQS20f87281

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer {
    return NO;
}

- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer {
    return NO;
}

- (CGPoint)userPoint:(UITouch *)touch {
    CGPoint point = [self.view convertPoint:[touch locationInView:self.view]
                        toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    CGAffineTransform inverted = CGAffineTransformInvert(jqsCurrentGeometry().transform);
    return CGPointApplyAffineTransform(point, inverted);
}

- (CGPoint)fixedPoint:(UITouch *)touch {
    return [self.view convertPoint:[touch locationInView:self.view]
               toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_tracking && touches.count == 1 && [event touchesForGestureRecognizer:self].count == 1) {
        BOOL split = jqsSplitTopBundleId && !jqsSplitGestureArmed;
        UITouch *touch = touches.anyObject;
        CGPoint point;
        if (split) {
            point = [self fixedPoint:touch];
            if (jqsFixedSize().height - 24 <= point.y && !jqsPointInSplitHandle(point)) {
                _tracking = YES;
                _split = split;
                _start = point;
                return;
            }
        } else {
            point = [self userPoint:touch];
            if (jqsCurrentGeometry().bounds.size.height - 24 <= point.y) {
                for (_JQS573996df *item in jqsItemsByBundle.allValues) {
                    if (!item.window || item.window.isHidden || item.minimized || jqsItemIsLocked(item)) {
                        continue;
                    }
                    Class cls = NSClassFromString(jqsLockScreenManagerClassName());
                    id shared = [cls respondsToSelector:@selector(sharedInstance)] ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance)) : nil;
                    static const unsigned char cipher[] = {0x59, 0xac, 0xdb, 0x74, 0xa0, 0xf4, 0x29, 0x92, 0xcd, 0x33};
                    SEL selector = NSSelectorFromString(jqsObfuscatedString(cipher, 10, -0x51, 0x30));
                    if (![shared respondsToSelector:selector] ||
                        !((BOOL (*)(id, SEL))objc_msgSend)(shared, selector)) {
                        Class switcherClass = NSClassFromString(jqsSBMainSwitcherCoordinatorName());
                        id switcher = ((id (*)(id, SEL))objc_msgSend)(switcherClass, @selector(sharedInstance));
                        SEL visibleSelector = @selector(isAnySwitcherVisible);
                        if ([switcher respondsToSelector:visibleSelector] &&
                            ((BOOL (*)(id, SEL))objc_msgSend)(switcher, visibleSelector)) {
                            break;
                        }
                        SEL appSelector = NSSelectorFromString(jqsFrontMostApplicationSelectorName());
                        UIApplication *app = [UIApplication sharedApplication];
                        if (![app respondsToSelector:appSelector] ||
                            ((id (*)(id, SEL))objc_msgSend)(app, appSelector)) {
                            break;
                        }
                        _tracking = YES;
                        _split = split;
                        _start = point;
                        return;
                    }
                    break;
                }
            }
        }
    }
    self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_tracking != YES) {
        return;
    }
    UITouch *touch = touches.anyObject;
    CGPoint start = _start;
    if (_split == YES) {
        CGPoint point = [self fixedPoint:touch];
        if (fabs(point.x - start.x) <= 10 && start.y - point.y >= 8) {
            _tracking = NO;
            self.state = UIGestureRecognizerStateFailed;
            jqsSplitGestureTime = CACurrentMediaTime();
            if (jqsSplitTopBundleId && !jqsSplitGestureArmed) {
                jqsSplitGestureArmed = YES;
                jqsSetSplitWindowsVisible(NO);
            }
        }
        return;
    }
    CGPoint point = [self userPoint:touch];
    if (start.y - point.y < 36) {
        return;
    }
    _tracking = NO;
    self.state = UIGestureRecognizerStateFailed;
    NSMutableArray *items = [NSMutableArray array];
    for (_JQS573996df *item in jqsItemsByBundle.allValues) {
        if (item.window && !item.window.isHidden && !item.minimized &&
            !jqsItemIsLocked(item) && !jqsItemIsSmall(item)) {
            [items addObject:item];
        }
    }
    if (!items.count) {
        return;
    }
    [items sortUsingComparator:^NSComparisonResult(_JQS573996df *a, _JQS573996df *b) {
        return jqsCompareRaisedBlock(a, b);
    }];
    JQSWindowLayout layout = jqsWindowGeom([items.firstObject window]);
    CGSize size = layout.size;
    CGFloat x = size.width - 6;
    CGFloat y = 36;
    CGFloat rowHeight = 0;
    NSInteger column = 0;
    for (_JQS573996df *item in items) {
        CGSize fixed = jqsFixedSize();
        CGFloat width = (NSUInteger)(item.orientation - 3) < 2 ? size.width : fixed.width;
        CGFloat height = (NSUInteger)(item.orientation - 3) < 2 ? fixed.width : size.width;
        width = round(width * 0.25);
        CGFloat currentRowHeight = rowHeight;
        if (column && x - width < 6) {
            column = 0;
            y += rowHeight + 10;
            currentRowHeight = 0;
            x = size.width - 6;
        }
        height = round(height * 0.25);
        rowHeight = MAX(height, currentRowHeight);
        if (!item.hasHome) {
            item.hasHome = YES;
            item.homeSpot = item.spot;
            item.homeScale = item.wantScale;
        }
        if (!item.controls.isHidden) {
            jqsSetControlsVisible(item, NO);
        }
        CGFloat spotX = (x - width * 0.5) / size.width;
        x -= width + 10;
        column++;
        jqsAnimateItem(item, 0.25, CGPointMake(spotX, (height * 0.5 + y) / size.height), NO, 0.35, nil);
    }
    jqsHaptic(NO);
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    _tracking = NO;
    self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    _tracking = NO;
    self.state = UIGestureRecognizerStateFailed;
}

- (void)reset {
    [super reset];
    _tracking = NO;
    _split = NO;
}

@end

static void jqsSplitHandleDrag(CGPoint point, int phase) {
    if (!phase && jqsKeyboardRoot) {
        UIView *view = [jqsKeyboardRoot viewWithTag:0x1e];
        if (view) {
            CGPoint converted = [view convertPoint:point fromCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
            if (!CGRectContainsPoint(view.bounds, converted)) {
                jqsHideKbModeList();
                jqsSplitKeyboardDismissedAt = CACurrentMediaTime();
            }
        }
    }
    CGAffineTransform inverted = CGAffineTransformInvert(jqsOrientationTransform(jqsOrientation));
    NSInteger role = jqsFocusedSplitRole;
    if (role != 1 && role != 2) {
        return;
    }
    CGPoint userPoint = CGPointApplyAffineTransform(point, inverted);
    if (!phase) {
        if (jqsKeyboardCornersShown && jqsSplitEnabled) {
            CGPoint corners[4] = {
                CGPointMake(CGRectGetMinX(jqsSplitFrame), CGRectGetMinY(jqsSplitFrame)),
                CGPointMake(CGRectGetMaxX(jqsSplitFrame), CGRectGetMinY(jqsSplitFrame)),
                CGPointMake(CGRectGetMaxX(jqsSplitFrame), CGRectGetMaxY(jqsSplitFrame)),
                CGPointMake(CGRectGetMinX(jqsSplitFrame), CGRectGetMaxY(jqsSplitFrame)),
            };
            CGRect inset = CGRectInset(jqsSplitFrame, 12, 12);
            for (NSInteger i = 0; i < 4; i++) {
                if (hypot(userPoint.x - corners[i].x, userPoint.y - corners[i].y) < 44 &&
                    !CGRectContainsPoint(inset, userPoint)) {
                    jqsResizeCorner = i;
                    goto begin;
                }
            }
        }
        jqsResizeCorner = -1;
        if (jqsSplitEnabled && !CGRectIsEmpty(jqsSplitFrame)) {
            CGFloat top = jqsKeyboardToolbar ? 34 : 14;
            BOOL inHandle = CGRectContainsPoint(CGRectMake(CGRectGetMinX(jqsSplitFrame),
                                                           CGRectGetMinY(jqsSplitFrame) - top,
                                                           jqsSplitFrame.size.width, top + 8), userPoint) ||
                            CGRectContainsPoint(CGRectMake(CGRectGetMidX(jqsSplitFrame) - jqsKeyboardScale * 50,
                                                           CGRectGetMinY(jqsSplitFrame),
                                                           jqsKeyboardScale * 100, jqsKeyboardScale * 16), userPoint);
            BOOL flag29OK = !jqsKeyboardToolbar || userPoint.y >= CGRectGetMinY(jqsSplitFrame) ||
                            (userPoint.x >= CGRectGetMinX(jqsSplitFrame) + 60 &&
                             userPoint.x <= CGRectGetMaxX(jqsSplitFrame) - 60);
            BOOL flag2aOK = !jqsKeyboardExtA || userPoint.y < CGRectGetMinY(jqsSplitFrame) ||
                            (userPoint.x >= CGRectGetMinX(jqsSplitFrame) + jqsKeyboardScale * 44 &&
                             userPoint.x <= CGRectGetMaxX(jqsSplitFrame) - jqsKeyboardScale * 88);
            BOOL flag2bOK = !jqsKeyboardExtGlobe || userPoint.y < CGRectGetMinY(jqsSplitFrame) ||
                            userPoint.x <= CGRectGetMinX(jqsSplitFrame) + jqsKeyboardScale * 52 ||
                            userPoint.x >= CGRectGetMinX(jqsSplitFrame) + jqsKeyboardScale * 92;
            if (inHandle && flag29OK && flag2aOK && flag2bOK) {
            begin:
                jqsSplitDragging = YES;
                jqsSplitDragLifted = NO;
                jqsSplitDragStartFrame = jqsSplitFrame;
                jqsSplitCornerSeq++;
                jqsSplitDragStart = userPoint;
                jqsSetKeyboardCorners(YES);
            }
        }
        return;
    }
    if (!jqsSplitDragging) {
        return;
    }
    CGSize fixed = jqsFixedSize();
    CGFloat limit = (NSUInteger)(jqsOrientation - 3) < 2 ? fixed.width : fixed.height;
    CGFloat widthLimit = (NSUInteger)(jqsOrientation - 3) < 2 ? fixed.height : fixed.width;
    CGRect frame;
    if (jqsResizeCorner < 0) {
        NSInteger index = jqsSplitSlotIndex(role);
        if (jqsSplitDocked[index]) {
            if (jqsSplitDragStart.y - userPoint.y > 30) {
                jqsSplitDragLifted = YES;
            }
            if (jqsSplitDragLifted && jqsKeyboardHostWidth > 1) {
                double width = jqsDefaultSplitFrame(jqsKeyboardHostWidth, jqsKeyboardHostHeight, role).size.width;
                frame.origin.x = userPoint.x + width * (-(jqsSplitDragStart.x - jqsSplitDragStartFrame.origin.x) / jqsSplitDragStartFrame.size.width);
                frame.origin.y = userPoint.y - (jqsSplitDragStart.y - jqsSplitDragStartFrame.origin.y);
                frame.size.width = width;
                frame.size.height = point.y;
                goto finish;
            }
        }
        frame.origin.x = jqsSplitDragStartFrame.origin.x + (userPoint.x - jqsSplitDragStart.x);
        frame.origin.y = jqsSplitDragStartFrame.origin.y + (userPoint.y - jqsSplitDragStart.y);
        frame.size = jqsSplitDragStartFrame.size;
    } else {
        CGFloat dy = userPoint.y - jqsSplitDragStart.y;
        if (jqsResizeCorner < 2) {
            dy = -dy;
        }
        CGFloat dx = userPoint.x - jqsSplitDragStart.x;
        if (jqsResizeCorner == 0 || jqsResizeCorner == 3) {
            dx = -dx;
        }
        CGFloat scaled = jqsSplitDragStartFrame.size.width * dy / jqsSplitDragStartFrame.size.height;
        if (fabs(userPoint.x - jqsSplitDragStart.x) <= fabs(scaled)) {
            dx = scaled;
        }
        CGFloat width = MAX(220, jqsSplitDragStartFrame.size.width + dx);
        width = MIN(widthLimit, width);
        CGFloat height = jqsSplitDragStartFrame.size.height * width / jqsSplitDragStartFrame.size.width;
        frame.origin.x = jqsSplitDragStartFrame.origin.x;
        if (jqsResizeCorner == 0 || jqsResizeCorner == 3) {
            frame.origin.x = CGRectGetMaxX(jqsSplitDragStartFrame) - width;
        }
        frame.origin.y = jqsSplitDragStartFrame.origin.y;
        if (jqsResizeCorner < 2) {
            frame.origin.y = CGRectGetMaxY(jqsSplitDragStartFrame) - height;
        }
        frame.size = CGSizeMake(width, height);
    }
finish:
    if (phase == 2) {
        jqsSplitDragging = NO;
        jqsScheduleKeyboardCornersHide();
        NSInteger index = jqsSplitSlotIndex(role);
        if (limit - CGRectGetMaxY(frame) >= 30 || jqsResizeCorner >= 0) {
            jqsSplitDocked[index] = NO;
        } else {
            uint64_t value = (uint64_t)(jqsOrientation - 5);
            jqsSplitDocked[index] = value < 0xfffffffffffffffeULL;
            if (!(value > 0xfffffffffffffffcULL && jqsOrientation != 2)) {
                jqsLayoutKeyboardHost(jqsSplitItem(role));
                return;
            }
        }
    }
    NSInteger index = jqsSplitSlotIndex(role);
    jqsSplitSavedFrames[index] = frame;
    jqsSplitFrameStamps[index] = jqsSplitFrameStamp;
    jqsLayoutKeyboardHost(jqsSplitItem(role));
}

@implementation _JQSd8d8a8fa

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer {
    return NO;
}

- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer {
    return NO;
}

- (CGPoint)fixed:(NSSet<UITouch *> *)touches {
    UITouch *touch = touches.anyObject;
    return [self.view convertPoint:[touch locationInView:self.view]
               toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (jqsSplitTopBundleId && touches.count == 1 &&
        [event touchesForGestureRecognizer:self].count == 1) {
        jqsSplitHandleDrag([self fixed:touches], 0);
        if (jqsSplitDragging) {
            return;
        }
    }
    self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (jqsSplitDragging) {
        jqsSplitHandleDrag([self fixed:touches], 1);
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (jqsSplitDragging) {
        jqsSplitHandleDrag([self fixed:touches], 2);
    }
    self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (jqsSplitDragging) {
        jqsSplitHandleDrag([self fixed:touches], 2);
    }
    self.state = UIGestureRecognizerStateFailed;
}

@end

@implementation _JQS6151d131

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    return view == self ? nil : view;
}

@end

@implementation _JQS56bfa748

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    return view == self ? nil : view;
}

@end

@implementation _JQSa28eeb66
@end

@implementation _JQS554d6b94 (GraceSplit01)

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        return YES;
    }
    UIPanGestureRecognizer *panelPan = self.panelPan;
    if (panelPan != gestureRecognizer &&
        ![gestureRecognizer.view isKindOfClass:[_JQSa28eeb66 class]]) {
        return YES;
    }
    CGPoint velocity = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:self.root];
    BOOL outward = self.right ? velocity.x > 0 : velocity.x < 0;
    if (!(fabs(velocity.x) > fabs(velocity.y))) {
        return NO;
    }
    return (panelPan != gestureRecognizer) != outward;
}

@end
