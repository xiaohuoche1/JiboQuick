#import "../JBSSplitPicker.h"
#import "GraceSplit.h"
// 0.8.43：这里要用到几个私有方法，声明一下让编译器放行（实现在系统里）。
@interface NSObject (JBHandoffPrivate)
+ (id)serviceWithDefaultShellEndpoint;
- (id)optionsWithDictionary:(id)dictionary;
- (void)openApplication:(id)application withOptions:(id)options completion:(id)completion;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
+ (id)defaultWorkspace;
- (id)applicationProxyForIdentifier:(id)identifier;
- (id)infoDictionary;
@end

#import <Foundation/Foundation.h>
#import <stdarg.h>
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import <strings.h>


@interface NSObject (JQSPrivate10)
- (void)setInterfaceOrientation:(NSInteger)orientation;
- (void)setDeviceOrientation:(NSInteger)orientation;
+ (id)optionsWithDictionary:(NSDictionary *)dictionary;
- (id)sceneIfExists;
- (id)newSceneViewWithReferenceSize:(CGSize)size
                 contentOrientation:(NSInteger)contentOrientation
               containerOrientation:(NSInteger)containerOrientation
                      hostRequester:(id)hostRequester;
- (id)newSceneViewWithReferenceSize:(CGSize)size
                        orientation:(NSInteger)orientation
                      hostRequester:(id)hostRequester;
- (void)setDisplayMode:(NSInteger)mode animationFactory:(id)factory completion:(id)completion;
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (id)processState;
- (BOOL)isRunning;
@end

static NSString *jqsDecodeString10(const uint8_t *bytes, NSUInteger length, int mul, int add) {
    char buffer[128];
    for (NSUInteger i = 0; i < length; i++) {
        buffer[i] = (char)(bytes[i] ^ (uint8_t)((int)i * mul + add));
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}

void jqsApplySceneOrientation(id settings, NSInteger interfaceOrientation, NSInteger deviceOrientation) {
    if (interfaceOrientation != 0) {
        if ([settings respondsToSelector:@selector(setInterfaceOrientation:)]) {
            [settings setInterfaceOrientation:interfaceOrientation];
        }
        if ([settings respondsToSelector:@selector(setDeviceOrientation:)]) {
            [settings setDeviceOrientation:deviceOrientation ?: interfaceOrientation];
        }
    }
}

void jqsSceneInterceptUpdate(id self, SEL _cmd, id scene, id settings) {
    ((void (*)(id, SEL, id, id))jqsOrigSceneSettingsUpdate)(self, _cmd, scene, settings);
    NSString *identifier = [scene identifier] ?: @"";
    id value = jqsSceneOrientations[identifier];
    if (value) {
        jqsForegroundScene(settings);
        NSInteger interfaceOrientation = [value integerValue];
        identifier = [scene identifier] ?: @"";
        NSInteger deviceOrientation = [jqsSceneDeviceOrientations[identifier] integerValue];
        jqsApplySceneOrientation(settings, interfaceOrientation, deviceOrientation);
        identifier = [scene identifier] ?: @"";
        jqsApplySceneValues(settings, jqsSceneSettingsValues[identifier]);
    }
}

void jqsSystemServiceHandleOpen(id self, SEL _cmd, id service, id request,
                               void (^completion)(id)) {
    NSString *bundleId = jqsValueForKeySafe(request, @"bundleIdentifier");
    id clientProcess = jqsValueForKeySafe(request, @"clientProcess");
    NSString *clientBundleId = jqsValueForKeySafe(clientProcess, @"bundleIdentifier");
    _JQS573996df *item = clientBundleId.length ? jqsItemsByBundle[clientBundleId] : nil;
    if (!item || !item.window || !bundleId.length ||
        [bundleId isEqualToString:clientBundleId] ||
        [bundleId containsString:@"ViewService"]) {
        ((void (*)(id, SEL, id, id, void (^)(id)))jqsOrigSystemServiceHandleOpen)(self, _cmd, service, request, completion);
        return;
    }
    static const uint8_t trustedBytes[] = {138, 103, 127, 64, 111, 83, 92, 76, 36, 46, 105};
    SEL trustedSelector = NSSelectorFromString(jqsDecodeString10(trustedBytes, 11, '\t', -7));
    if ([request respondsToSelector:trustedSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(request, trustedSelector, YES);
    }
    BOOL suspended = ![bundleId isEqualToString:@"com.apple.springboard"] && !jqsAppIsForeground(bundleId);
    id options = jqsValueForKeySafe(request, @"options");
    id dictionary = jqsValueForKeySafe(options, @"dictionary");
    id payload = dictionary[@"__PayloadURL"];
    NSString *payloadString = nil;
    if ([payload isKindOfClass:[NSURL class]]) {
        payloadString = [payload absoluteString];
    } else if ([payload isKindOfClass:[NSString class]]) {
        payloadString = payload;
    }
    (void)payloadString;
    if (!suspended) {
        ((void (*)(id, SEL, id, id, void (^)(id)))jqsOrigSystemServiceHandleOpen)(self, _cmd, service, request, completion);
        return;
    }
    NSMutableDictionary *mutableDictionary =
        [dictionary isKindOfClass:[NSDictionary class]] ? [dictionary mutableCopy]
                                                         : [NSMutableDictionary dictionary];
    mutableDictionary[@"__ActivateSuspended"] = @YES;
    Class optionsClass = NSClassFromString(jqsShellOptionsClassName());
    id newOptions = [optionsClass optionsWithDictionary:mutableDictionary];
    static const uint8_t optionsBytes[] = {172, 125, 37, 197, 179, 136, 92, 1, 201, 147, 35};
    SEL optionsSelector = NSSelectorFromString(jqsDecodeString10(optionsBytes, 11, '9', -0x21));
    if (newOptions && [request respondsToSelector:optionsSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(request, optionsSelector, newOptions);
    }
    BOOL record = jqsIsSplitBundle(item) && jqsItemsByBundle[bundleId] == nil;
    void (^recordBlock)(NSString *) = ^(NSString *error) {
        if (!error && record && jqsItemsByBundle[bundleId]) {
            if (!jqsSceneRecords) {
                jqsSceneRecords = [NSMutableDictionary dictionary];
            }
            jqsSceneRecords[bundleId] = @{@"from": clientBundleId, @"at": [NSDate date]};
        }
    };
    CGRect frame = item.window.frame;
    CGRect bounds = [UIScreen mainScreen].bounds;
    CGPoint spot = CGPointMake(CGRectGetMidX(frame) - bounds.size.width * 0.25,
                               CGRectGetMidY(frame) + 40.0);
    spot.x = MIN(MAX(spot.x, bounds.size.width * 0.3), bounds.size.width * 0.7);
    spot.y = MIN(MAX(spot.y, bounds.size.height * 0.3), bounds.size.height * 0.7);
    void (^wrappedCompletion)(id) = nil;
    if (completion) {
        wrappedCompletion = ^(id result) {
            if (completion) {
                completion(result);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                jqsOpenFloatWindow(spot, bundleId, ^(NSString *error) {
                    recordBlock(error);
                });
            });
        };
    }
    ((void (*)(id, SEL, id, id, void (^)(id)))jqsOrigSystemServiceHandleOpen)(self, _cmd, service, request,
                                                          wrappedCompletion);
    if (!completion) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1000000000), dispatch_get_main_queue(), ^{
            jqsOpenFloatWindow(spot, bundleId, recordBlock);
        });
    }
}

BOOL jqsStringContainsWord(id object, NSString *word) {
    if (!word.length) {
        return NO;
    }
    NSString *string = jqsLayoutStateDescription(object);
    if (!jqsBundleIdCharacterSet) {
        jqsBundleIdCharacterSet = [NSCharacterSet characterSetWithCharactersInString:
                                        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"];
    }
    NSUInteger length = string.length;
    if (!length) {
        return NO;
    }
    NSUInteger location = 0;
    while (YES) {
        NSRange range = [string rangeOfString:word
                                      options:0
                                        range:NSMakeRange(location, length - location)];
        if (range.location == NSNotFound) {
            return NO;
        }
        location = range.location + range.length;
        if (string.length <= location) {
            return YES;
        }
        if (![jqsBundleIdCharacterSet characterIsMember:[string characterAtIndex:location]]) {
            return YES;
        }
        length = string.length;
        if (length - location == 0) {
            return NO;
        }
    }
}

void jqsWaitForScene(_JQS573996df *item, NSInteger retries, void (^done)(NSString *error)) {
    id scene = [item.handle sceneIfExists];
    if (scene) {
        item.scene = scene;
        done(nil);
        return;
    }
    if (item.launchError) {
        NSString *name = [item.app displayName] ?: item.bundleId;
        done([NSString stringWithFormat:@"%@ 打不开，系统拒绝启动（可能已不再可用或证书失效），先在主屏幕点开看看", name]);
        return;
    }
    if (retries > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250000000), dispatch_get_main_queue(), ^{
            jqsWaitForScene(item, retries - 1, done);
        });
        return;
    }
    NSString *name = [item.app displayName] ?: item.bundleId;
    done([NSString stringWithFormat:@"%@ 暂时打不开，请先正常打开一次再试", name]);
}

void jqsRecordLaunchError(_JQS573996df *item, id result, NSError *error) {
    (void)result;
    if (error) {
        NSString *message = error.localizedDescription ?: @"failed";
        __weak _JQS573996df *weakItem = item;
        dispatch_async(dispatch_get_main_queue(), ^{
            weakItem.launchError = message;
        });
    }
}

BOOL jqsOrientationInMask(NSInteger orientation, NSUInteger mask) {
    if (orientation == 0) {
        return NO;
    }
    return (mask & (NSUInteger)(1 << (orientation & 0x1f))) != 0;
}


NSInteger jqsDeviceOrientationForItem(_JQS573996df *item) {
    if (item.splitRole == 0) {
        return 0;
    }
    NSInteger orientation = jqsOrientation;
    if ((NSUInteger)(orientation - 3) > 1) {
        orientation = 3;
    }
    if (!jqsIsLandscapeOnly(item)) {
        orientation = 1;
    }
    return orientation;
}

void jqsUpdateSceneOrientation(NSInteger orientation, NSInteger deviceOrientation, id settings) {
    jqsForegroundScene(settings);
    jqsApplySceneOrientation(settings, orientation, deviceOrientation);
}


UIView *jqsMakeSceneView(_JQS573996df *item) {
    if (!jqsSceneHostRequester) {
        jqsSceneHostRequester = [_JQSb1c15099 new];
    }
    id handle = item.handle;
    UIView *sceneView = nil;
    if ([handle respondsToSelector:@selector(newSceneViewWithReferenceSize:contentOrientation:containerOrientation:hostRequester:)]) {
        sceneView = [handle newSceneViewWithReferenceSize:jqsFixedSize()
                                      contentOrientation:1
                                    containerOrientation:1
                                           hostRequester:jqsSceneHostRequester];
    } else if ([handle respondsToSelector:@selector(newSceneViewWithReferenceSize:orientation:hostRequester:)]) {
        sceneView = [item.handle newSceneViewWithReferenceSize:jqsFixedSize()
                                                   orientation:1
                                                 hostRequester:jqsSceneHostRequester];
    }
    if (![sceneView respondsToSelector:@selector(setDisplayMode:animationFactory:completion:)]) {
        return nil;
    }
    [sceneView setDisplayMode:4 animationFactory:nil completion:nil];
    return sceneView;
}


void jqsTouchDownItem(_JQS573996df *item) {
    if (item) {
        jqsRaiseItem(item);
        // 1.0.1：手指一按下（还没松开）就把这个 App 的上次截图读盘 + 解码进缓存。
        // 等真点到「全屏」时，盖布当帧就铺满 —— 用户感觉是「点了就有画面」。
        if (item.bundleId.length) jqsPreloadCover(item.bundleId);
    }
}

void jqsFocusBundle(NSString *bundleId) {
    jqsCloseAndRelaunch(bundleId);
}

void jqsCloseBundle(NSString *bundleId) {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MCPVScreenUserClosed"
                                                        object:bundleId];
    jqsCloseItemForBundle(bundleId);
}

// 0.8.16：这里原来直接调 JBLog，那是 JiboPanel.m 里的 static 函数，别的文件用不了
// （隐式声明能编过，但链接期找不到符号，真机可能直接崩）。改成自带的小日志，
// 写同一个 trace.log，格式跟桌面侧一致。
void jqsLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!msg.length) return;
    NSString *line = [NSString stringWithFormat:@"UI %@\n", msg];
    NSString *path = @"/var/mobile/Library/JiboSplit/trace.log";
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [fm createDirectoryAtPath:@"/var/mobile/Library/JiboSplit"
          withIntermediateDirectories:YES attributes:nil error:NULL];
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            return;
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) return;
        unsigned long long size = [fh seekToEndOfFile];
        if (size > 512 * 1024) {
            [fh closeFile];
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            return;
        }
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } @catch (NSException *e) {
    }
}

// 0.8.17 核心：点「全屏」的这一刻，先把我们手上这块窗口一帧铺满整屏。
// 里面跑的就是那个 App 的真实画面（场景本来就是整屏尺寸，只是被缩到 0.4 显示），
// 所以铺满就是“瞬间全屏”，用户不会再看到小窗干等着、然后黑一下再等 App 弹出。
static void jqsFillItemToScreen(_JQS573996df *item) {
    if (!item || !item.window || !item.sceneView) return;
    CGSize screen = jqsFixedSize();
    BOOL landscape = (NSUInteger)(item.orientation - 3) < 2;
    CGSize sceneSize = landscape ? CGSizeMake(screen.height, screen.width) : screen;
    CGRect rect = CGRectMake(0, 0, screen.width, screen.height);
    CGRect windowFrame = CGRectApplyAffineTransform(rect, jqsOrientationTransform(jqsOrientation));
    windowFrame = jqsConvertRectToWindow(windowFrame, item.window);
    item.scale = 1;
    item.look = 1;
    item.lift = 0;
    item.bump = CGPointZero;
    CGRect contentFrame = CGRectInset(windowFrame, -28, -28);
    item.window.bounds = CGRectMake(0, 0, contentFrame.size.width, contentFrame.size.height);
    item.window.center = CGPointMake(CGRectGetMidX(contentFrame), CGRectGetMidY(contentFrame));
    item.window.layer.shadowOpacity = 0;
    item.window.hidden = NO;
    item.window.alpha = 1;
    item.content.transform = CGAffineTransformIdentity;
    item.content.bounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
    item.content.center = CGPointMake(windowFrame.size.width * 0.5 + 28,
                                      windowFrame.size.height * 0.5 + 28);
    CGAffineTransform transform = jqsOrientationTransform(jqsOrientation);
    item.content.transform = CGAffineTransformMake(round(transform.a), round(transform.b),
                                                   round(transform.c), round(transform.d), 0, 0);
    item.clip.frame = item.content.bounds;
    item.clip.layer.mask = nil;
    item.clip.layer.cornerRadius = 0;
    item.clip.clipsToBounds = NO;
    item.clip.backgroundColor = [UIColor clearColor];
    if (item.sceneView.superview != item.clip) {
        [item.clip insertSubview:item.sceneView atIndex:0];
    }
    item.sceneView.transform = CGAffineTransformIdentity;
    item.sceneView.bounds = CGRectMake(0, 0, sceneSize.width, sceneSize.height);
    item.sceneView.center = CGPointMake(sceneSize.width * 0.5, sceneSize.height * 0.5);
    for (UIView *chrome in item.chrome) {
        chrome.hidden = YES;
    }
    item.cover.hidden = YES;
    if (!item.controls.hidden) {
        jqsSetControlsVisible(item, NO);
    }
    if (item.splitCaps) {
        for (UIView *cap in item.splitCaps) {
            [cap removeFromSuperview];
        }
        item.splitCaps = nil;
    }
    [item.splitMenu removeFromSuperview];
    item.splitMenu = nil;
    jqsClearSceneBackground(item);
    jqsLayoutKeyboardHost(item);
    [item.content layoutIfNeeded];
    [CATransaction flush];
}

// 0.8.19：直接全屏。不再“拉系统 → 轮询前台 → 淡出移交”，就我们自己一直顶着：
// 点全屏当帧把窗口拉到 1:1 整屏并把控件全摘掉，之后不再动它；
// 再点一次（或关闭）就还原成小窗。没有黑屏、没有等待、没有移交，天然是 0 延迟。
BOOL jqsIsDirectFullscreen(NSString *bundleId) {
    return bundleId.length && jqsFullscreenBundle &&
           [jqsFullscreenBundle isEqualToString:bundleId];
}

void jqsExitDirectFullscreen(void) {
    NSString *bundleId = jqsFullscreenBundle;
    jqsFullscreenBundle = nil;
    _JQS573996df *item = bundleId.length ? jqsItemsByBundle[bundleId] : nil;
    if (jqsHandOffItem && (!item || jqsHandOffItem == item)) {
        jqsHandOffItem = nil;
    }
    if (!item) return;
    double scale = jqsFullscreenSavedScale > 0 ? jqsFullscreenSavedScale : jqsPrefFloatScale;
    CGPoint spot = jqsFullscreenSavedSpot;
    if (spot.x <= 0.001 || spot.y <= 0.001) {
        spot = CGPointMake(0.5, 0.32);
    }
    item.wantScale = scale;
    item.spot = spot;
    if (item.window) item.window.windowLevel = UIWindowLevelStatusBar + 20.0;   // 收回全屏层级
    jqsLayoutFloatWindow(item);          // 圆角、阴影、四键条一起回来
    jqsSetControlsVisible(item, NO);
    jqsLog(@"退出全屏 %@ → 小窗 scale=%.2f", bundleId, item.scale);
}

void jqsEnterDirectFullscreen(NSString *bundleId) {
    if (!bundleId.length) return;
    _JQS573996df *item = jqsItemsByBundle[bundleId];
    if (!item) {
        // 手上没有它的窗口（App 没被我们开过），这才需要真的拉起一次
        jqsOpenApplication(bundleId);
        jqsLog(@"全屏打开 %@（无窗口，走系统拉起）", bundleId);
        return;
    }
    CFTimeInterval h0 = CACurrentMediaTime();
    // 分屏里点全屏：另一半当帧收走，分屏状态一并清掉
    if (jqsSplitTopBundleId || jqsSplitBottomBundleId) {
        NSString *other = [bundleId isEqualToString:jqsSplitTopBundleId]
                              ? jqsSplitBottomBundleId : jqsSplitTopBundleId;
        _JQS573996df *partner = other.length ? jqsItemsByBundle[other] : nil;
        jqsSplitFlashing = YES;
        jqsSetSplitMenuMode(jqsSplitItem(1), NO);
        jqsSetSplitMenuMode(jqsSplitItem(2), NO);
        jqsSetSplitButtonsVisible(NO);
        jqsClearSplitOverlays();
        if (partner) {
            partner.splitRole = 0;
            partner.window.hidden = YES;
        }
        jqsClearSplitState();
        jqsSplitHostActive = NO;
        jqsSplitFlashing = NO;
    }
    if (!jqsFullscreenBundle) {
        jqsFullscreenSavedScale = item.wantScale > 0 ? item.wantScale : jqsPrefFloatScale;
        jqsFullscreenSavedSpot = item.spot;
    }
    jqsFullscreenBundle = [bundleId copy];
    item.splitRole = 0;
    jqsUpdateSceneSettings(item);
    jqsHandOffItem = item;               // 让布局回调别把它弹回小窗
    jqsFillItemToScreen(item);
    // 0.8.30：全屏时把这扇窗降到状态栏下面（999），状态栏回来、短柄（1003）回到最上层，
    // 任何时候都能从短柄呼出面板退出全屏。
    if (item.window) item.window.windowLevel = UIWindowLevelStatusBar - 1.0;
    // 0.8.37：装一个底部边缘上滑手势，自己实现「上滑回桌面」（系统手势认不到托管窗）
    if (item.window && [item.window respondsToSelector:@selector(addGestureRecognizer:)]) {
        BOOL has = NO;
        for (UIGestureRecognizer *gr in item.window.gestureRecognizers) {
            if ([gr.name isEqualToString:@"jqsEscape"]) { has = YES; break; }
        }
        if (!has && [item.window respondsToSelector:@selector(jqsEscapePan:)]) {
            UIScreenEdgePanGestureRecognizer *edge = [[UIScreenEdgePanGestureRecognizer alloc]
                initWithTarget:item.window action:@selector(jqsEscapePan:)];
            edge.edges = UIRectEdgeBottom;
            edge.name = @"jqsEscape";
            edge.cancelsTouchesInView = NO;
            edge.delaysTouchesBegan = NO;
            [item.window addGestureRecognizer:edge];
        }
    }
    jqsLog(@"全屏 %@ 铺满用时=%.1fms 层=%.0f", bundleId, (CACurrentMediaTime() - h0) * 1000.0,
          item.window ? item.window.windowLevel : -1.0);
}

// 0.8.38：全屏不再自己开窗铺满，改成把 App 交还系统前台。
// 原因：被托管的场景在 SpringBoard 眼里不在前台，系统那套「上滑回桌面 / 上滑进多任务 /
// 状态栏」全都不认这扇窗，用户整屏被困住（连续两版投诉切不出去）。
// 交还系统后一切原生：手势、多任务、状态栏、锁屏都正常，也不再需要我们打补丁。
// 0.8.45：给用户看得见的反馈 —— 点下去有没有反应，屏幕上一眼就能看出来。
// 之前几版都是“静默发请求”，成功了是它，失败了也是它，用户只能干等，判断不了。
static void jqsHandoffToast(NSString *text) {
    if (!text.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        static UIWindow *tw = nil;
        static UILabel *tl = nil;
        static NSInteger gen = 0;
        if (!tw) {
            CGRect sb = [UIScreen mainScreen].bounds;
            tw = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, sb.size.width - 72, 46)];
            tw.windowLevel = UIWindowLevelStatusBar + 5;
            tw.backgroundColor = [UIColor colorWithWhite:0 alpha:0.74];
            tw.layer.cornerRadius = 23;
            tw.layer.masksToBounds = YES;
            id scene = jqsSceneManager() ? [jqsSceneManager() windowScene] : nil;
            if (scene) tw.windowScene = scene;   // 不挂 scene 的话 iOS 16 上这个窗口永远不显示
            tw.hidden = YES;
            tl = [[UILabel alloc] initWithFrame:tw.bounds];
            tl.textColor = [UIColor whiteColor];
            tl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
            tl.textAlignment = NSTextAlignmentCenter;
            tl.numberOfLines = 2;
            [tw addSubview:tl];
        }
        CGRect sb = [UIScreen mainScreen].bounds;
        tw.frame = CGRectMake(36, sb.size.height - 120, sb.size.width - 72, 46);
        tl.frame = tw.bounds;
        tl.text = text;
        tw.alpha = 1;
        tw.hidden = NO;
        gen++;
        NSInteger mine = gen;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (mine != gen) return;
            [UIView animateWithDuration:0.25 animations:^{ tw.alpha = 0; }
                             completion:^(BOOL f) { if (mine == gen) tw.hidden = YES; }];
        });
    });
}

// 通道 A：SpringBoard 自己的启动接口。系统版本之间方法名变过，两个都试。
static BOOL jqsChannelA(NSString *bid) {
    if (!bid.length) return NO;
    __block BOOL ok = NO;
    void (^work)(void) = ^{
        UIApplication *app = [UIApplication sharedApplication];
        NSArray *sels = @[@"launchApplicationWithIdentifier:suspended:",
                          @"_launchApplicationWithIdentifier:suspended:"];
        for (NSString *name in sels) {
            SEL sel = NSSelectorFromString(name);
            if (![app respondsToSelector:sel]) continue;
            @try {
                ((void (*)(id, SEL, id, BOOL))objc_msgSend)(app, sel, bid, NO);
                ok = YES;
                jqsLog(@"全屏 %@ 通道A 命中 %@", bid, name);
                break;
            } @catch (NSException *e) {
                jqsLog(@"全屏 %@ 通道A %@ 异常 %@", bid, name, e.reason);
            }
        }
        if (!ok) jqsLog(@"全屏 %@ 通道A 两个方法名都不支持", bid);
    };
    if ([NSThread isMainThread]) work(); else dispatch_sync(dispatch_get_main_queue(), work);
    return ok;
}

// 通道 B：SpringBoardServices 的 C 接口（jailbreak 圈最常用），只提交不等上屏。
// 1.0.1 同步：真机上 B 对微信/高德会返回 11 失败，失败一次本次注销内就整档跳过，
// 不再每次全屏都白试一档（补发顺序自动少一档）。
static BOOL jqsChannelBUnavailable = NO;
static BOOL jqsChannelB(NSString *bid) {
    if (jqsChannelBUnavailable) {
        jqsLog(@"全屏 %@ 通道B 不可用（本次注销内已失败过，跳过）", bid);
        return NO;
    }
    typedef int (*JQSSBSLaunchFn)(CFStringRef, Boolean);
    static JQSSBSLaunchFn fn = NULL;
    static BOOL probed = NO;
    if (!probed) {
        probed = YES;
        fn = (JQSSBSLaunchFn)dlsym(RTLD_DEFAULT, "SBSLaunchApplicationWithIdentifier");
        if (!fn) {
            jqsChannelBUnavailable = YES;
            jqsLog(@"通道B 不可用（符号没导出，本次注销内跳过）");
        }
    }
    if (!fn || !bid.length) return NO;
    int result = -1;
    @try {
        result = fn((__bridge CFStringRef)bid, false);
    } @catch (NSException *e) {
        jqsChannelBUnavailable = YES;
        jqsLog(@"全屏 %@ 通道B 不可用（异常 %@，本次注销内跳过）", bid, e.reason);
        return NO;
    }
    if (result != 0) {
        jqsChannelBUnavailable = YES;
        jqsLog(@"全屏 %@ 通道B 不可用（返回=%d，本次注销内跳过）", bid, result);
        return NO;
    }
    jqsLog(@"全屏 %@ 通道B 返回=0", bid);
    return YES;
}

// 通道 C：FrontBoard 前台打开（预启动走的是同一条路，只是这里不挂起）。
static BOOL jqsChannelC(NSString *bid) {
    Class serviceClass = NSClassFromString(jqsShellServiceClassName());
    Class optionsClass = NSClassFromString(jqsShellOptionsClassName());
    if (!serviceClass || !optionsClass) return NO;
    id service = [serviceClass respondsToSelector:@selector(serviceWithDefaultShellEndpoint)]
        ? [serviceClass serviceWithDefaultShellEndpoint] : [serviceClass new];
    id options = [optionsClass optionsWithDictionary:@{
        @"__ActivateSuspended": @NO,
        @"FBSOpenApplicationOptionKeyLaunchOrigin": @"com.apple.springboard",
    }];
    SEL openSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
    if (!service || !options || ![service respondsToSelector:openSel]) {
        jqsLog(@"全屏 %@ 通道C 不可用（service/options/open 方法缺失）", bid);
        return NO;
    }
    void (^send)(void) = ^{
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(service, openSel, bid, options,
                                                     ^(id result, NSError *error) {
            jqsLog(@"全屏 %@ 通道C 结果 %@", bid, error ? error.localizedDescription : @"已受理");
        });
    };
    // 1.0.1：发送挪到后台队列之后 C 可能不在主线程被调。FrontBoard service 线程安全没把握，
    // 不在主线程就异步提交回主线程（不阻塞发送队列）；返回 YES = 已提交，
    // 真失败靠 0.8 秒后轮询发现进程没起来再补发 B。
    if ([NSThread isMainThread]) send();
    else dispatch_async(dispatch_get_main_queue(), send);
    return YES;
}

// 通道 D：LaunchServices，最后一档，必须后台线程（主线程会等上屏，堵 10 秒）。
static BOOL jqsChannelD(NSString *bid) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = jqsOpenApplicationQuick(bid);
        jqsLog(@"全屏 %@ 通道D LS %@", bid, ok ? @"已受理" : @"被拒");
    });
    return YES;
}

// 把托管场景干净地交回系统：先让它退回后台（等于正常被切走），再收我们的场景视图和窗口。
// 场景还被我们的窗口占着时，任何前台请求都是空转，表现就是“点了没反应”。
static void jqsDetachHostedForHandoff(_JQS573996df *item) {
    if (!item) return;
    @try {
        id scene = item.scene;
        if (scene) {
            [scene updateSettingsWithBlock:^(id settings) {
                [settings setForeground:NO];
                if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
                    [settings setBackgrounded:YES];
                }
            }];
        }
    } @catch (NSException *e) {
    }
    jqsCloseItemEx(item, NO, NO);
}

// 通道 E：拿 App 自己声明的 URL scheme 走 openURL。系统把它当"用户点了个链接"，
// 前台语义最正常，也不依赖任何私有启动接口 —— 前四条全废时的兜底。
static BOOL jqsChannelE(NSString *bid) {
    if (!bid.length) return NO;
    NSString *scheme = nil;
    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        id ws = [wsClass respondsToSelector:@selector(defaultWorkspace)] ? [wsClass defaultWorkspace] : nil;
        id proxy = [ws respondsToSelector:@selector(applicationProxyForIdentifier:)]
            ? [ws applicationProxyForIdentifier:bid] : nil;
        NSDictionary *info = [proxy respondsToSelector:@selector(infoDictionary)]
            ? [proxy infoDictionary] : nil;
        id types = info[@"CFBundleURLTypes"];
        if ([types isKindOfClass:[NSArray class]]) {
            for (id one in types) {
                id schemes = [one isKindOfClass:[NSDictionary class]] ? one[@"CFBundleURLSchemes"] : nil;
                if ([schemes isKindOfClass:[NSArray class]] && [schemes count]) {
                    id first = schemes[0];
                    if ([first isKindOfClass:[NSString class]] && [first length]) {
                        scheme = first;
                        break;
                    }
                }
            }
        }
    } @catch (NSException *e) {
        jqsLog(@"全屏 %@ 通道E 取 scheme 异常 %@", bid, e.reason);
    }
    if (!scheme.length) {
        jqsLog(@"全屏 %@ 通道E 没有可用 URL scheme", bid);
        return NO;
    }
    NSURL *url = [NSURL URLWithString:[scheme stringByAppendingString:@"://"]];
    if (!url) return NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL ok) {
            jqsLog(@"全屏 %@ 通道E %@ %@", bid, scheme, ok ? @"已打开" : @"被系统拒绝");
        }];
    });
    return YES;
}

// 盖布（实现在本文件后面，先声明）
static void jqsShowLaunchCoverSnap(NSString *bundleId, UIView *snap);

/* ---------------------------------------------------------------------------
 * 全屏打开：对齐季伯分屏 1.0.8 修好的那条通道
 *
 * 旧版是「每 0.45 秒轮流发一个通道，每步弹一句 toast」：冷启动本来就要一秒上下，
 * 期间反复发启动请求会让系统反复重启动画 —— 用户看到的就是点了之后停一会才跳，
 * 中间还夹一条 toast。
 *
 * 新版：
 *   1) 手指按下那一刻盖布（上次关窗时的截图，预解码好）就铺满整屏，当帧满屏、无动画；
 *   2) 启动请求丢到后台串行队列发出，主线程立刻返回，一帧都不断；
 *   3) 只发一个通道（优先上次成功过的），0.15 秒轮询一次前台；进程没起来才补发别的，
 *      最多补发两次；进程已经起来就只等上屏，绝不重发；
 *   4) 真到前台就立即撤布（不淡出，避免重影），全程只保留最后失败时的那一句提示。
 * 通道 A 不参与自动顺序：真机同步堵 10 秒（见上面 jqsChannelA 的注释）。
 * ------------------------------------------------------------------------- */

// lastFsChannel 存哪：不用 CFString 字面量（SpringBoard 侧这块一直踩坑），
// 直接落到插件自己的目录，和 floatspots.plist 放一起。
static NSString *jqsFsLastChannelPath(void) {
    return @"/var/mobile/Library/JiboQuick/lastfschannel.txt";
}

static NSString *jqsFsLastChannel(void) {
    NSString *name = [NSString stringWithContentsOfFile:jqsFsLastChannelPath()
                                               encoding:NSUTF8StringEncoding error:NULL];
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length && [@[@"C", @"B", @"E", @"D"] containsObject:name]) return name;
    return nil;
}

static void jqsFsSaveLastChannel(NSString *name) {
    if (!name.length) return;
    NSString *n = [name copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *path = jqsFsLastChannelPath();
        [[NSFileManager defaultManager] createDirectoryAtPath:
            [path stringByDeletingLastPathComponent] withIntermediateDirectories:YES
                                            attributes:nil error:NULL];
        NSError *error = nil;
        if (![n writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            jqsLog(@"全屏 记录通道 %@ 失败 %@", n, error.localizedDescription);
        }
    });
}

static BOOL jqsFsChannelSend(NSString *name, NSString *bid) {
    // 注意：这里故意没有 A —— A 真机同步堵 10 秒，永不自动选中。
    if ([name isEqualToString:@"B"]) return jqsChannelB(bid);
    if ([name isEqualToString:@"C"]) return jqsChannelC(bid);
    if ([name isEqualToString:@"E"]) return jqsChannelE(bid);
    if ([name isEqualToString:@"D"]) return jqsChannelD(bid);
    return NO;
}

// 通道顺序：上次成功的排第一，其余按 C→B→E→D 跟上（去重）。
// B 本次注销内已失败过就整档去掉，补发顺序自动少一档。
static NSArray *jqsFsChannelOrder(void) {
    NSMutableArray *order = [NSMutableArray array];
    NSString *last = jqsFsLastChannel();
    if (last && !([last isEqualToString:@"B"] && jqsChannelBUnavailable)) {
        [order addObject:last];
    }
    for (NSString *name in @[@"C", @"B", @"E", @"D"]) {
        if ([name isEqualToString:@"B"] && jqsChannelBUnavailable) continue;
        if (![order containsObject:name]) [order addObject:name];
    }
    return order;
}

// 从 order 的 idx 起找第一个「发得出去」的通道（返回 NO 的算不可用，立刻试下一个）
static NSString *jqsFsSendNext(NSArray *order, NSUInteger *nextIdx, NSString *bid) {
    while (*nextIdx < order.count) {
        NSString *name = order[*nextIdx];
        (*nextIdx)++;
        if (jqsFsChannelSend(name, bid)) {
            return name;
        }
    }
    return nil;
}

// 启动发送专用串行后台队列：通道 B 会等启动受理才返回（冷启动几百毫秒），
// 以前在主线程同步发，面板动画一帧都跑不了 —— 就是「面板停住一会才跳」。
static dispatch_queue_t jqsFsLaunchQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("local.jibo.quick.fslaunch",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                    QOS_CLASS_USER_INITIATED, 0));
    });
    return q;
}

static void jqsFsSendNextAsync(NSArray *order, NSUInteger idx, NSString *bid,
                               void (^done)(NSString *channel, NSUInteger nextIdx)) {
    dispatch_async(jqsFsLaunchQueue(), ^{
        NSUInteger i = idx;
        NSString *channel = jqsFsSendNext(order, &i, bid);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(channel, i);
        });
    });
}

// 每点一次全屏就 +1，旧一轮的轮询发现代数不对立刻作废，不再补发
static NSInteger jqsHandoffGeneration = 0;

static void jqsHandoffPoll(NSString *bid, NSArray *order, NSUInteger nextIdx,
                           NSInteger sends, NSString *channel,
                           CFTimeInterval startAt, CFTimeInterval lastSendAt,
                           NSInteger fgStreak, NSInteger generation) {
    if (generation != jqsHandoffGeneration) return;   // 已有更新的一次全屏打开
    CFTimeInterval now = CACurrentMediaTime();
    BOOL fg = jqsAppIsForeground(bid);
    fgStreak = fg ? fgStreak + 1 : 0;
    if (fgStreak >= 2) {
        jqsFsSaveLastChannel(channel);
        // 真画面已在下面，盖布直接撤（不淡出，避免一两帧重影）
        jqsHideLaunchCover(bid);
        jqsLog(@"全屏 %@ 通道%@ 已到前台 总耗时=%.0fms 发送=%ld次",
              bid, channel, (now - startAt) * 1000.0, (long)sends);
        return;
    }
    BOOL running = jqsAppIsRunning(bid);
    // C 是异步提交、失败当时不知道，等 0.8 秒就补发 B；其余通道 1.2 秒。
    CFTimeInterval retryAfter = [channel isEqualToString:@"C"] ? 0.8 : 1.2;
    if (!fg && !running && now - lastSendAt >= retryAfter) {
        if (sends <= 2) {
            jqsFsSendNextAsync(order, nextIdx, bid, ^(NSString *next, NSUInteger ni) {
                if (generation != jqsHandoffGeneration) return;
                if (next) {
                    jqsLog(@"全屏 %@ %.1f秒未起进程，补发通道%@（第%ld次发送）",
                          bid, retryAfter, next, (long)(sends + 1));
                    jqsHandoffPoll(bid, order, ni, sends + 1, next,
                                   startAt, CACurrentMediaTime(), 0, generation);
                } else {
                    jqsLog(@"全屏 %@ 通道%@ 失败：没有可用通道可补发 总耗时=%.0fms",
                          bid, channel, (CACurrentMediaTime() - startAt) * 1000.0);
                    jqsHideLaunchCover(bid);   // 起不来就别留着盖布挡视线
                    jqsHandoffToast(@"没顶到前台，请把 quick.log 发我");
                }
            });
            return;
        } else {
            jqsLog(@"全屏 %@ 通道%@ 补发2次仍未起进程，放弃 总耗时=%.0fms",
                  bid, channel, (now - startAt) * 1000.0);
            jqsHideLaunchCover(bid);
            jqsHandoffToast(@"没顶到前台，请把 quick.log 发我");
            return;
        }
    }
    if (now - startAt >= 6.0) {
        // 进程起来了但一直不上屏（或前台判定一直假阴性）：到这里为止，别无限轮询。
        jqsLog(@"全屏 %@ 通道%@ 等待前台超时（进程%@）总耗时=%.0fms",
              bid, channel, running ? @"已起" : @"未起", (now - startAt) * 1000.0);
        jqsHideLaunchCover(bid);
        jqsHandoffToast(@"没顶到前台，请把 quick.log 发我");
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        jqsHandoffPoll(bid, order, nextIdx, sends, channel,
                       startAt, lastSendAt, fgStreak, generation);
    });
}

void jqsOpenNativeFullscreen(NSString *bundleId) {
    if (!bundleId.length) return;
    // 托管场景交回涉及 UIKit/scene，必须主线程；不在主线程就整单转回主线程。
    if (![NSThread isMainThread]) {
        NSString *b = [bundleId copy];
        dispatch_async(dispatch_get_main_queue(), ^{ jqsOpenNativeFullscreen(b); });
        return;
    }
    CFTimeInterval t0 = CACurrentMediaTime();
    if (jqsIsDirectFullscreen(bundleId)) jqsExitDirectFullscreen();

    _JQS573996df *item = jqsItemsByBundle[bundleId];

    // ① 先把盖布铺上：这一刻开始用户眼里就已经「开了」，后面启动在布后面跑。
    // 浮窗还在显示时优先用它的活画面（就是这个 App 的实时一帧）等比放大，
    // 比上次关窗留的截图更准 —— 用户看到的是「同一个画面一下变大占满屏幕」。
    UIView *liveSnap = nil;
    if (item.window && !item.window.isHidden && item.sceneView &&
        item.sceneView.bounds.size.width > 1.0) {
        @try {
            liveSnap = [item.sceneView snapshotViewAfterScreenUpdates:NO];
        } @catch (NSException *e) {
            liveSnap = nil;
        }
    }
    jqsShowLaunchCoverSnap(bundleId, liveSnap);

    if (item) {
        // 顺序不能变：托管场景先交回系统（退后台 + 收窗），再发启动请求；
        // 场景还被我们窗口占着时任何前台请求都是空转。
        CFTimeInterval t1 = CACurrentMediaTime();
        jqsDetachHostedForHandoff(item);
        jqsLog(@"全屏 %@ 托管场景已交回后台并收窗 %.1fms", bundleId,
              (CACurrentMediaTime() - t1) * 1000.0);
    }
    NSString *bid = [bundleId copy];
    NSInteger generation = ++jqsHandoffGeneration;
    NSArray *order = jqsFsChannelOrder();
    // ② 启动请求后台发，主线程立刻返回。
    // 这里不做预启动：能点「全屏」说明小窗正开着，App 进程本来就是活的，
    // 再发一条 __ActivateSuspended 只会多一次启动请求、反而拖慢前台切换。
    // （预启动留给「面板里直接点一个没开过的 App」那种冷启动场景。）
    jqsFsSendNextAsync(order, 0, bid, ^(NSString *channel, NSUInteger nextIdx) {
        if (generation != jqsHandoffGeneration) return;
        if (!channel) {
            jqsLog(@"全屏 %@ 没有可用启动通道", bid);
            jqsHideLaunchCover(bid);
            jqsHandoffToast(@"没顶到前台，请把 quick.log 发我");
            return;
        }
        CFTimeInterval sentAt = CACurrentMediaTime();
        jqsLog(@"全屏 %@ 通道%@ 已发出（提交到发出=%.1fms）只轮询不再重发",
              bid, channel, (sentAt - t0) * 1000.0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            jqsHandoffPoll(bid, order, nextIdx, 1, channel, t0, sentAt, 0, generation);
        });
    });
    jqsLog(@"全屏 %@ 入口返回 %.1fms（盖布已上、启动在后台）", bundleId,
          (CACurrentMediaTime() - t0) * 1000.0);
}

void jqsToggleDirectFullscreen(NSString *bundleId) {
    if (jqsIsDirectFullscreen(bundleId)) {
        jqsExitDirectFullscreen();
        return;
    }
    jqsEnterDirectFullscreen(bundleId);
}

// 0.8.20：冷启动那几秒没法消除，但可以看不见——点「全屏打开」的瞬间先盖一张
// 整屏占位（App 图标 + 名字 + 同背景色），App 真到前台再 0.18 秒淡出。
// 这样观感是“点了就全屏”，实际启动在盖布后面悄悄进行。
static UIWindow *jqsCoverWindow = nil;
static NSString *jqsCoverBundle = nil;

void jqsHideLaunchCover(NSString *bundleId) {
    if (!jqsCoverWindow) return;
    if (bundleId.length && jqsCoverBundle.length && ![jqsCoverBundle isEqualToString:bundleId]) return;
    UIWindow *window = jqsCoverWindow;
    jqsCoverWindow = nil;
    jqsCoverBundle = nil;
    // 1.0.1：直接隐藏不淡出 —— 盖布下面已经是真画面，淡出反而多一层重影；
    // 切走 / 超时撤也越干脆越不像卡住。
    window.hidden = YES;
    window.rootViewController = nil;
    jqsLog(@"启动盖布 %@ 撤掉", bundleId ?: @"?");
}

// 0.8.23：App 自己的截图缓存（关窗时存），下次「全屏打开」直接把这张铺满，最像已经开了
static NSString *jqsAppShotPath(NSString *bundleId) {
    if (!bundleId.length) return nil;
    return [NSString stringWithFormat:@"/var/mobile/Library/Caches/hxs-app-shots/%@.jpg", bundleId];
}

void jqsSaveAppShot(NSString *bundleId, UIImage *shot) {
    if (!bundleId.length || !shot) return;
    NSString *path = jqsAppShotPath(bundleId);
    if (!path) return;
    NSData *data = jqsJPEGData(shot);
    if (!data) return;
    dispatch_async(dispatch_get_global_queue(0x19, 0), ^{
        [[NSFileManager defaultManager] createDirectoryAtPath:
            @"/var/mobile/Library/Caches/hxs-app-shots"
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        [data writeToFile:path atomically:YES];
    });
}

// 0.8.23：后台预启动。走 FrontBoard 的 openApplication:withOptions:，带上
// __ActivateSuspended —— 只把进程拉起来，不抢前台、不弹界面。
void jqsPrewarmApp(NSString *bundleId) {
    if (!bundleId.length) return;
    Class serviceClass = NSClassFromString(jqsShellServiceClassName());
    Class optionsClass = NSClassFromString(jqsShellOptionsClassName());
    if (!serviceClass || !optionsClass) return;
    id (*sendId)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id service = nil;
    SEL defaultSel = NSSelectorFromString(@"serviceWithDefaultShellEndpoint");
    if ([serviceClass respondsToSelector:defaultSel]) {
        service = sendId(serviceClass, defaultSel);
    }
    if (!service) {
        service = ((id (*)(id, SEL))objc_msgSend)((id)serviceClass, NSSelectorFromString(@"new"));
    }
    SEL optionsSel = NSSelectorFromString(@"optionsWithDictionary:");
    id options = [(id)optionsClass respondsToSelector:optionsSel]
        ? ((id (*)(id, SEL, id))objc_msgSend)((id)optionsClass, optionsSel,
                                              @{@"__ActivateSuspended": @YES})
        : nil;
    SEL openSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
    if (!service || !options || ![service respondsToSelector:openSel]) {
        return;
    }
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(service, openSel, bundleId, options,
                                                 ^(id result, NSError *error) {
        jqsLog(@"预启动 %@ %@", bundleId, error ? error.localizedDescription : @"已后台拉起");
    });
}

// 盖布优先用我们存的旧截图（分屏快照），没有再用图标——这样看起来更像“App 已经开了”
static UIImage *jqsCoverSnapshotForBundle(NSString *bundleId) {
    if (!bundleId.length) return nil;
    NSString *own = jqsAppShotPath(bundleId);
    if (own.length) {
        UIImage *cached = [UIImage imageWithContentsOfFile:own];
        if (cached) return cached;
    }
    NSString *dir = @"/var/mobile/Library/Caches/hxs-split-groups";
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    if (!names.count) return nil;
    NSString *best = nil;
    NSDate *bestDate = nil;
    for (NSString *name in names) {
        if ([name hasSuffix:@".plist"]) continue;
        if ([name rangeOfString:bundleId].location == NSNotFound) continue;
        NSString *path = [dir stringByAppendingPathComponent:name];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        NSDate *date = attrs[NSFileModificationDate];
        if (!bestDate || [date compare:bestDate] == NSOrderedDescending) {
            bestDate = date;
            best = path;
        }
    }
    if (!best) return nil;
    return [UIImage imageWithContentsOfFile:best];
}

/* ---------------------------------------------------------------------------
 * 盖布秒开的预解码缓存（对齐季伯分屏 1.0.1）
 *
 * 以前是点了才「后台读盘 → 解码 → 回主线程贴图」，慢半拍；而且贴上去之前盖布上
 * 只有图标 + 名字，那就是一张加载页的样子，用户一看就知道在等。
 * 现在：手指按住浮窗（还没松开）就把截图读盘 + 解码好放进内存缓存，点下去当帧铺满，
 * 有截图就干脆不显示图标/名字。上限 8 张（整屏图一张几 MB），超了清最旧的。
 * ------------------------------------------------------------------------- */
static NSMutableDictionary *jqsCoverCache = nil;
static NSMutableArray *jqsCoverCacheOrder = nil;
static NSMutableSet *jqsCoverPreloading = nil;
static NSLock *jqsCoverCacheLock = nil;

static void jqsCoverCacheInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        jqsCoverCache = [NSMutableDictionary dictionary];
        jqsCoverCacheOrder = [NSMutableArray array];
        jqsCoverPreloading = [NSMutableSet set];
        jqsCoverCacheLock = [[NSLock alloc] init];
    });
}

static UIImage *jqsDecodeCoverImage(UIImage *shot) {
    if (!shot) return nil;
    UIGraphicsBeginImageContextWithOptions(shot.size, YES, 1.0);   // 在这里把解码做掉
    [shot drawAtPoint:CGPointZero];
    UIImage *decoded = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return decoded ?: shot;
}

static void jqsCoverCacheStore(NSString *bundleId, UIImage *image) {
    if (!bundleId.length || !image) return;
    jqsCoverCacheInit();
    [jqsCoverCacheLock lock];
    [jqsCoverCacheOrder removeObject:bundleId];
    [jqsCoverCacheOrder addObject:bundleId];
    jqsCoverCache[bundleId] = image;
    while (jqsCoverCacheOrder.count > 8) {
        NSString *oldest = jqsCoverCacheOrder.firstObject;
        [jqsCoverCacheOrder removeObjectAtIndex:0];
        [jqsCoverCache removeObjectForKey:oldest];
    }
    [jqsCoverCacheLock unlock];
}

static UIImage *jqsCoverCacheTake(NSString *bundleId) {
    if (!bundleId.length) return nil;
    jqsCoverCacheInit();
    [jqsCoverCacheLock lock];
    UIImage *image = jqsCoverCache[bundleId];
    if (image) {   // 命中刷新新旧顺序，常用的不会被挤掉
        [jqsCoverCacheOrder removeObject:bundleId];
        [jqsCoverCacheOrder addObject:bundleId];
    }
    [jqsCoverCacheLock unlock];
    return image;
}

void jqsPreloadCover(NSString *bundleId) {
    if (!bundleId.length) return;
    jqsCoverCacheInit();
    [jqsCoverCacheLock lock];
    BOOL busy = jqsCoverCache[bundleId] != nil || [jqsCoverPreloading containsObject:bundleId];
    if (!busy) [jqsCoverPreloading addObject:bundleId];
    [jqsCoverCacheLock unlock];
    if (busy) return;
    NSString *bid = [bundleId copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *decoded = jqsDecodeCoverImage(jqsCoverSnapshotForBundle(bid));
        if (decoded) jqsCoverCacheStore(bid, decoded);
        [jqsCoverCacheLock lock];
        [jqsCoverPreloading removeObject:bid];
        [jqsCoverCacheLock unlock];
    });
}

// snap 传得进来时用它（浮窗里正在显示的那一帧，等比放大铺满整屏）；
// 传 nil 就退回「预解码缓存截图 → 图标占位」那条老路。
static void jqsShowLaunchCoverSnap(NSString *bundleId, UIView *snap) {
    if (!bundleId.length) return;
    if (jqsCoverWindow && [jqsCoverBundle isEqualToString:bundleId]) return;
    jqsHideLaunchCover(nil);

    // 1.0.1：挂主场景（跟浮窗同一条路）。没挂 scene 的窗口在 iOS 16 上可能根本不显示；
    // 拿不到 scene 才退回旧式。触摸穿透：盖布纯显示，上滑回桌面 / 切 App 全走系统手势。
    UIWindow *window = nil;
    @try {
        UIWindowScene *scene = (UIWindowScene *)[jqsSceneManager() windowScene];
        window = jqsWindowWithScene([UIWindow class], scene);
    } @catch (NSException *e) {
        window = nil;
    }
    if (!window) window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    window.frame = [UIScreen mainScreen].bounds;
    window.windowLevel = UIWindowLevelStatusBar + 2;
    window.userInteractionEnabled = NO;
    window.backgroundColor = [UIColor systemBackgroundColor];
    UIViewController *host = [UIViewController new];
    window.rootViewController = host;
    UIView *root = host.view;
    root.backgroundColor = [UIColor systemBackgroundColor];
    root.userInteractionEnabled = NO;

    // 1.3.118：手指点下去那一刻浮窗里显示的就是这个 App 的活画面 —— 直接拿它的
    // 快照视图等比放大铺满整屏（snapshotView 是 GPU 层拷贝，不做位图渲染，当帧就好）。
    // 观感就是「点一下，画面立刻占满屏幕」，真画面到了再无缝换掉，中间不黑不转圈。
    if (snap) {
        CGRect sb = [UIScreen mainScreen].bounds;
        CGSize size = snap.bounds.size;
        if (size.width > 1.0 && size.height > 1.0) {
            CGFloat scale = MAX(sb.size.width / size.width, sb.size.height / size.height);
            snap.transform = CGAffineTransformMakeScale(scale, scale);
            snap.center = CGPointMake(CGRectGetMidX(sb), CGRectGetMidY(sb));
        }
        snap.userInteractionEnabled = NO;
        [root addSubview:snap];
    }

    // 秒开：优先用预解码缓存，当帧铺满上次画面，看着就是 App 已经开了
    UIImage *cached = snap ? nil : jqsCoverCacheTake(bundleId);
    UIImageView *shotView = [[UIImageView alloc] init];
    shotView.contentMode = UIViewContentModeScaleAspectFill;
    shotView.clipsToBounds = YES;
    shotView.frame = root.bounds;
    shotView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    shotView.userInteractionEnabled = NO;
    shotView.image = cached;
    shotView.hidden = (cached == nil);
    [root addSubview:shotView];

    UIImageView *iconView = nil;
    UILabel *label = nil;
    if (!cached) {
        // 缓存没命中：先铺背景，后台把截图解码好贴上，顺手进缓存下次就秒开。
        // 同时只显示「图标 + 名字」兜底，绝不在点击路径同步读盘 / 现生成图标。
        NSString *coverBid = [bundleId copy];
        __weak UIImageView *weakShot = shotView;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *decoded = jqsDecodeCoverImage(jqsCoverSnapshotForBundle(coverBid));
            if (!decoded) return;
            jqsCoverCacheStore(coverBid, decoded);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!jqsCoverWindow || !jqsCoverBundle || ![jqsCoverBundle isEqualToString:coverBid]) return;
                UIImageView *sv = weakShot;
                if (!sv) return;
                sv.image = decoded;
                sv.hidden = NO;
                for (UIView *v in sv.superview.subviews) {
                    if (v != sv) v.hidden = YES;   // 截图到了，图标 / 名字撤掉
                }
            });
        });

        CGRect bounds = root.bounds;
        CGFloat side = 96.0;
        // 只读缓存，绝不在点击路径现生成图标
        UIImage *cachedIcon = jqsAppIconCache ? [jqsAppIconCache objectForKey:bundleId] : nil;
        iconView = [[UIImageView alloc] initWithImage:cachedIcon];
        iconView.contentMode = UIViewContentModeScaleAspectFit;
        iconView.layer.cornerRadius = 22;
        iconView.layer.cornerCurve = kCACornerCurveContinuous;
        iconView.clipsToBounds = YES;
        iconView.frame = CGRectMake(round((bounds.size.width - side) * 0.5),
                                    round(bounds.size.height * 0.5 - side * 0.85), side, side);
        iconView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                    UIViewAutoresizingFlexibleRightMargin |
                                    UIViewAutoresizingFlexibleTopMargin |
                                    UIViewAutoresizingFlexibleBottomMargin;
        iconView.userInteractionEnabled = NO;
        [root addSubview:iconView];

        label = [UILabel new];
        label.text = @"";
        label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        label.textColor = [UIColor secondaryLabelColor];
        label.textAlignment = NSTextAlignmentCenter;
        label.frame = CGRectMake(20, CGRectGetMaxY(iconView.frame) + 14, bounds.size.width - 40, 22);
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                 UIViewAutoresizingFlexibleTopMargin |
                                 UIViewAutoresizingFlexibleBottomMargin;
        label.userInteractionEnabled = NO;
        [root addSubview:label];

        // 图标 / 名字后台补齐（没缓存先空着，背景已铺满，不占点击那一帧）
        __weak UIImageView *weakIcon = iconView;
        __weak UILabel *weakLabel = label;
        NSString *fillBid = [bundleId copy];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *icon = jqsAppIcon(fillBid);
            NSString *name = nil;
            @try {
                Class cls = NSClassFromString(@"SBApplicationController");
                id ctrl = [cls sharedInstance];
                id app = [ctrl applicationWithBundleIdentifier:fillBid];
                if ([app respondsToSelector:@selector(displayName)]) name = [app displayName];
            } @catch (NSException *e) {
            }
            NSString *shown = name.length ? name : fillBid;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!jqsCoverWindow || ![jqsCoverBundle isEqualToString:fillBid]) return;
                if (icon && weakIcon && !weakIcon.image) weakIcon.image = icon;
                if (weakLabel && !weakLabel.text.length) weakLabel.text = shown;
            });
        });
    }

    window.alpha = 1;        // 1.0.1：无淡入，当帧就满屏
    window.hidden = NO;      // 只要显示，不抢 key（抢 key 会打断正在起前台的 App）
    jqsCoverWindow = window;
    jqsCoverBundle = [bundleId copy];
    jqsLog(@"启动盖布 %@ 已盖上（%@）", bundleId,
          snap ? @"浮窗活画面放大" : (cached ? @"缓存截图秒开" : @"图标占位"));
}

void jqsShowLaunchCover(NSString *bundleId) {
    jqsShowLaunchCoverSnap(bundleId, nil);
}

// 老入口继续保留，内部改走直接全屏
void jqsHandOffToFullscreen(NSString *bundleId) {
    jqsEnterDirectFullscreen(bundleId);
}

void jqsHandOffSplitToFullscreen(NSString *bundleId) {
    jqsEnterDirectFullscreen(bundleId);
}

void jqsMinimizeBundle(NSString *bundleId) {
    jqsSetMinimized(bundleId, 1, nil, nil);
}

void jqsToggleControls(_JQS573996df *item) {
    if (item) {
        jqsSetControlsVisible(item, item.controls.isHidden);
    }
}



void jqsLongPressDrag(_JQS573996df *item, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    CGPoint location = [gesture locationInView:gesture.view];
    CGPoint fixed = [gesture.view convertPoint:location
                             toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    CGPoint point = jqsFixedPointForItem(fixed, item);
    JQSWindowLayout layout = jqsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    NSString *foreground = jqsForegroundBundleId();
    BOOL existingSplit = NO;
    BOOL canSplit = NO;
    NSInteger zone = -1;
    CGRect firstRect = CGRectZero;
    CGRect secondRect = CGRectZero;
    double extent = MAX(width, height);
    double coordinate = width <= height ? point.y : point.x;
    if (!jqsSplitGestureArmed && jqsIsWebAppSplit(foreground)) {
        existingSplit = YES;
        firstRect = jqsSplitRectForRole(jqsSplitRatioCurrent, 1);
        secondRect = jqsSplitRectForRole(jqsSplitRatioCurrent, 2);
        canSplit = YES;
    } else {
        BOOL other = foreground && !jqsIsWebAppSplit(foreground) &&
                     ![foreground isEqualToString:item.bundleId];
        CGRectDivide(CGRectMake(0, 0, width, height), &firstRect, &secondRect, extent * 0.5,
                     width <= height ? CGRectMinYEdge : CGRectMinXEdge);
        canSplit = other;
    }
    if (canSplit) {
        if (extent * 0.3 <= coordinate) {
            zone = extent * 0.7 < coordinate ? 1 : -1;
        } else {
            zone = 0;
        }
    }
    double radius = jqsDisplayCornerRadius();
    CGSize previewSize;
    NSString *label = nil;
    double previewRadius;
    BOOL floating;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        CGRect contentRect = [item.content convertRect:item.content.bounds
                                     toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
        CGPoint origin = jqsFixedPointForItem(contentRect.origin, item);
        CGPoint max = jqsFixedPointForItem(
            CGPointMake(CGRectGetMaxX(contentRect), CGRectGetMaxY(contentRect)), item);
        CGSize size = CGSizeMake(max.x - origin.x, max.y - origin.y);
        CGRect standardized = CGRectStandardize(
            CGRectMake(origin.x, origin.y, size.width, size.height));
        double fractionX = (point.x - standardized.origin.x) / MAX(size.width, 1.0);
        jqsPreviewFractionX = fmin(fmax(fractionX, 0.0), 1.0);
        double fractionY = (point.y - standardized.origin.y) / MAX(size.height, 1.0);
        jqsPreviewFractionY = fmin(fmax(fractionY, 0.0), 0.3);
        CGSize base = jqsFixedSize();
        previewSize = CGSizeMake(base.width * jqsPrefFloatScale, base.height * jqsPrefFloatScale);
        label = @"浮窗";
        previewRadius = 22.0;
        zone = -1;
        floating = YES;
    } else if (zone < 0) {
        CGSize base = jqsFixedSize();
        previewSize = CGSizeMake(base.width * jqsPrefFloatScale, base.height * jqsPrefFloatScale);
        label = @"浮窗";
        previewRadius = 22.0;
        floating = YES;
    } else {
        CGRect zoneRect = zone == 0 ? firstRect : secondRect;
        CGRect inset = CGRectInset(zoneRect, zoneRect.size.width * 0.06000000000000005 * 0.5,
                                   zoneRect.size.height * 0.06000000000000005 * 0.5);
        previewSize = inset.size;
        previewRadius = 26.0;
        floating = NO;
    }
    CGPoint previewOrigin = CGPointMake(point.x - previewSize.width * jqsPreviewFractionX,
                                        point.y - previewSize.height * jqsPreviewFractionY);
    previewOrigin.x = fmax(previewOrigin.x, 0.0);
    if (width - previewSize.width <= previewOrigin.x) {
        previewOrigin.x = width - previewSize.width;
    }
    previewOrigin.y = fmax(previewOrigin.y, 0.0);
    if (height - previewSize.height <= previewOrigin.y) {
        previewOrigin.y = height - previewSize.height;
    }
    CGRect previewRect = CGRectMake(previewOrigin.x, previewOrigin.y,
                                    previewSize.width, previewSize.height);
    NSMutableArray *caps = [@[[NSNull null], [NSNull null],
                              jqsMakeCap(previewRect, item.iconImage, label, previewRadius)]
        mutableCopy];
    if (existingSplit) {
        UIImage *firstIcon = jqsSplitItem(1).iconImage;
        UIImage *secondIcon = jqsSplitItem(2).iconImage;
        if (zone != 0) {
            caps[0] = jqsMakeCap(CGRectInset(firstRect, firstRect.size.width * 0.06000000000000005 * 0.5,
                                            firstRect.size.height * 0.06000000000000005 * 0.5),
                                firstIcon, nil, 26.0);
        }
        if (zone != 1) {
            caps[1] = jqsMakeCap(CGRectInset(secondRect, secondRect.size.width * 0.06000000000000005 * 0.5,
                                            secondRect.size.height * 0.06000000000000005 * 0.5),
                                secondIcon, nil, 26.0);
        }
    } else if (canSplit) {
        UIImage *icon = jqsAppIcon(foreground);
        if (floating) {
            caps[0] = jqsMakeCap(CGRectMake(0, 0, width, height), icon, nil, radius);
        } else {
            CGRect otherRect = zone == 0 ? secondRect : firstRect;
            caps[0] = jqsMakeCap(CGRectInset(otherRect, otherRect.size.width * 0.06000000000000005 * 0.5,
                                            otherRect.size.height * 0.06000000000000005 * 0.5),
                                icon, nil, 26.0);
        }
    }
    double level = item.window.windowLevel;
    UIGestureRecognizerState state = gesture.state;
    if (state == UIGestureRecognizerStateChanged || state == UIGestureRecognizerStateBegan) {
        if (state == UIGestureRecognizerStateBegan) {
            jqsStopThrowing(item, YES);
            item.animSeq = item.animSeq + 1;
            jqsSavedSpotX = item.spot.x;
            jqsSavedSpotY = item.spot.y;
            jqsSavedWantScale = item.wantScale;
            jqsCapsZone = -2;
            jqsSetControlsVisible(item, NO);
            jqsHaptic(YES);
            if (!canSplit) {
                jqsShowToast(@"先打开一个全屏 App，再把浮窗拖到它的上端 / 下端", 0, 2);
            }
        }
        item.window.alpha = 0;
        item.spot = CGPointMake(CGRectGetMidX(previewRect) / width,
                                CGRectGetMidY(previewRect) / height);
        NSInteger oldZone = jqsCapsZone;
        if (zone != oldZone && oldZone != -2) {
            jqsHaptic(NO);
        }
        jqsShowCaps(level + 0.005, caps, zone != oldZone && jqsCapsZone != -2);
        jqsCapsZone = zone;
        return;
    }
    UIWindow *window = item.window;
    if (zone >= 0 && state == UIGestureRecognizerStateEnded) {
        void (^restore)(void) = ^{
            window.alpha = 1.0;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300000000),
                           dispatch_get_main_queue(), ^{
                               jqsShowCaps(0, nil, NO);
                           });
        };
        if (existingSplit) {
            jqsSwapSplitRole(zone + 1, item.bundleId);
            restore();
        } else {
            jqsSwitchSplitTo(item.bundleId, foreground, zone == 0, restore);
        }
        return;
    }
    jqsShowCaps(0, nil, NO);
    if (state != UIGestureRecognizerStateEnded) {
        item.spot = CGPointMake(jqsSavedSpotX, jqsSavedSpotY);
    }
    item.wantScale = jqsSavedWantScale;
    jqsLayoutFloatWindow(item);
    [UIView animateWithDuration:0.2
                     animations:^{
                         window.alpha = 1.0;
                     }];
}


void jqsSplitButtonTapped(NSString *bundleId) {
    _JQS573996df *item = jqsItemsByBundle[bundleId];
    if (!item.window) {
        jqsLog(@"分屏：%@ 没有小窗，不处理", bundleId);
        return;
    }
    jqsSetControlsVisible(item, NO);
    /* 1.3.119：用户口径 ——「点了分屏先出来一个，再在屏幕上选另一个 App，不是直接选两个」。
     * 所以这里不再自动拿当前前台 App 去拼（那是"直接选两个"），
     * 也不再走分组卡片（那套要 SpringBoard 图标点击钩子，季伯快捷里没装，卡片出来没人接）。
     * 统一：当前小窗留在原位当上半，弹出我们自己的 App 网格，选了才拼。 */
    BOOL shown = JBSSplitPickerShow(bundleId);
    jqsLog(@"分屏：%@ 弹选 App 面板 %@", bundleId, shown ? @"成功" : @"失败");
    if (shown) {
        return;
    }
    /* 没有可用 scene 才退到老路径，保证这颗键不会变成死键 */
    if (jqsSplitCardBundleId) {
        jqsLog(@"分屏：%@ 已经在分组卡片状态，走卡片", bundleId);
        jqsShowSplitCard(bundleId, NO);
        return;
    }
    JQSWindowLayout layout = jqsWindowGeom(item.window);
    double coordinate = layout.size.width <= layout.size.height ? item.spot.y : item.spot.x;
    NSString *foreground = jqsForegroundBundleId();
    jqsLog(@"分屏：小窗=%@ 前台=%@ 位置=%.2f 手势态=%d 网页型=%d",
          bundleId, foreground ?: @"无", coordinate,
          jqsSplitGestureArmed ? 1 : 0, jqsIsWebAppSplit(foreground) ? 1 : 0);
    if (!jqsSplitGestureArmed && jqsIsWebAppSplit(foreground)) {
        // 前台是网页型 App：它已经占了上面一半，这颗键就是把小窗换到另一半
        jqsSwapSplitRole(coordinate < 0.5 ? 1 : 2, bundleId);
    } else if (!foreground || jqsIsWebAppSplit(foreground)) {
        // 没有可用的前台 App：退到「选一个 App 拼」的卡片
        jqsShowSplitCard(bundleId, NO);
    } else {
        // 常规：小窗在上半就拼成「小窗在上、前台在下」，小窗在下半则反过来
        jqsLog(@"分屏：%@ %@ %@", bundleId, coordinate < 0.5 ? @"在上" : @"在下", foreground);
        jqsSwitchSplitTo(bundleId, foreground, coordinate < 0.5, nil);
    }
}

void jqsSetArcsOpacity(_JQS573996df *item, BOOL visible) {
    [CATransaction begin];
    [CATransaction setAnimationDuration:visible ? 0.12 : 0.3];
    for (CALayer *arc in item.arcs) {
        arc.opacity = (float)visible;
    }
    [CATransaction commit];
}

void jqsArcsVisibilityChanged(_JQS573996df *item, BOOL visible) {
    if (item) {
        jqsSetArcsOpacity(item, visible);
    }
}

void jqsHomeButtonTapped(_JQS573996df *item) {
    if (!item) {
        return;
    }
    if (!item.hasHome) {
        jqsAnimateItem(item, jqsPrefFloatScale, item.spot, 0, 0.25, nil);
    } else {
        item.hasHome = NO;
        double scale = fmax(item.homeScale, 0.25);
        jqsAnimateItem(item, scale, item.homeSpot, 0, 0.3, nil);
    }
}

void jqsItemAction(_JQS573996df *item, int arg) {
    if (item && arg) {
        jqsStartRingSpin(item);
    }
}

void jqsResetView(UIView *view) {
    view.transform = CGAffineTransformIdentity;
    view.alpha = 1.0;
}

void jqsDragItem(_JQS573996df *item, NSString *bundleId, CGPoint *startPoint,
                CGPoint *startSpot, BOOL *flag, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    JQSWindowLayout layout = jqsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        jqsStopThrowing(item, YES);
        item.animSeq = item.animSeq + 1;
        *startPoint = jqsGestureStartPoint(gesture, item);
        *startSpot = item.spot;
        *flag = jqsItemIsSmall(item);
        if (*flag) {
            jqsSetLook(1.06, 0.5, 0.5, item, YES);
        }
        if (item.lift != 0 || item.bump.x != 0 || item.bump.y != 0) {
            startSpot->x += item.bump.x / width;
            startSpot->y += (item.bump.y - item.lift) / height;
            item.lift = 0;
            item.bump = CGPointZero;
        }
    }
    CGPoint point = jqsGesturePointForItem(gesture, item);
    BOOL edge = (point.x <= 18.0 && point.x < startPoint->x - 24.0) ||
                (point.x >= width - 18.0 && point.x > startPoint->x + 24.0);
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        jqsUpdateEdgeHint(point.y / height, edge, width * 0.5 < point.x);
        item.window.alpha = edge ? 0.7 : 1.0;
        double spotYPixels = point.y - startPoint->y + height * startSpot->y;
        item.spot = CGPointMake(startSpot->x + (point.x - startPoint->x) / width,
                                spotYPixels / height);
        CGSize base = jqsFixedSize();
        double dimension = (item.orientation == 3 || item.orientation == 4) ? base.width
                                                                             : base.height;
        double threshold = round(item.scale * dimension) * 0.5 + 30.0;
        item.lift = (*flag && spotYPixels < threshold) ? threshold - spotYPixels : 0;
        jqsLayoutFloatWindow(item);
        return;
    }
    jqsUpdateEdgeHint(0, NO, NO);
    item.window.alpha = 1.0;
    jqsSetLook(1.0, 0.5, 0.5, item,
              gesture.state != UIGestureRecognizerStateEnded || !edge);
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:item.content];
    if (gesture.state == UIGestureRecognizerStateEnded && edge &&
        (!*flag || fabs(velocity.x) < 600.0)) {
        item.lift = 0;
        jqsSetMinimized(bundleId, 1, @(width * 0.5 < point.x), @(point.y / height));
        if (item.minimized) {
            item.spot = *startSpot;
        }
    } else if (gesture.state == UIGestureRecognizerStateEnded && *flag) {
        jqsThrowItem(velocity, item);
    } else if (item.lift != 0) {
        jqsAnimateItem(item, item.wantScale, item.spot, 0, 0.25, nil);
    }
}

CGPoint jqsGestureStartPoint(UIGestureRecognizer *gesture, _JQS573996df *item) {
    if ([gesture.view isKindOfClass:[_JQSe4c26db8 class]]) {
        return jqsFixedPointForItem(((_JQSe4c26db8 *)gesture.view).downPoint, item);
    }
    return jqsGesturePointForItem(gesture, item);
}

CGPoint jqsGesturePointForItem(UIGestureRecognizer *gesture, _JQS573996df *item) {
    CGPoint location = [gesture locationInView:gesture.view];
    CGPoint fixed = [gesture.view convertPoint:location
                             toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    return jqsFixedPointForItem(fixed, item);
}


void jqsUpdateEdgeHint(double y, BOOL edge, BOOL right) {
    _JQS554d6b94 *panel;
    BOOL changed = NO;
    if (!edge) {
        if (!jqsPanel.hint) {
            return;
        }
        panel = jqsSidebar();
        panel.right = panel.hintRight;
        y = panel.hintY;
    } else {
        panel = jqsSidebar();
        changed = !panel.hint;
        if (!panel.hint) {
            panel.hintRight = panel.right;
            panel.hintY = panel.y;
        }
        panel.right = right;
    }
    panel.y = y;
    panel.hint = edge;
    jqsLayoutSidebar(NO);
    if (changed && !panel.expanded) {
        jqsHaptic(YES);
        panel.bar.alpha = 0;
        [UIView animateWithDuration:0.15
                         animations:^{
                             panel.bar.alpha = jqsSidebarBarAlpha(panel);
                         }];
    }
}

CGPoint jqsFixedPointForItem(CGPoint point, _JQS573996df *item) {
    id fixedSpace = [UIScreen mainScreen].fixedCoordinateSpace;
    id scene = item.window.windowScene;
    id space = scene ? ((UIWindowScene *)scene).coordinateSpace : fixedSpace;
    CGPoint converted = [fixedSpace convertPoint:point toCoordinateSpace:space];
    JQSWindowLayout layout = jqsWindowGeom(item.window);
    return CGPointApplyAffineTransform(converted, CGAffineTransformInvert(layout.transform));
}


void jqsResizeItem(_JQS573996df *item, BOOL rightSide, CGSize *size, BOOL *small,
                  double *startWantScale, CGPoint *startSpot, double *look,
                  CGPoint *anchor, CGPoint *startPoint, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    JQSWindowLayout layout = jqsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    BOOL landscape = item.orientation == 3 || item.orientation == 4;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        item.resizing = YES;
        item.animSeq = item.animSeq + 1;
        item.hasHome = NO;
        CGSize base = jqsFixedSize();
        size->width = round((landscape ? base.height : base.width) * item.scale);
        size->height = round((landscape ? base.width : base.height) * item.scale);
        *small = item.scale <= 0.251;
        *startWantScale = item.wantScale;
        *startSpot = item.spot;
        *look = 1.0;
        anchor->x = width * item.spot.x + (rightSide ? size->width * 0.5 : -size->width * 0.5);
        anchor->y = height * item.spot.y - size->height * 0.5;
        *startPoint = jqsGestureStartPoint(gesture, item);
    }
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint point = jqsGesturePointForItem(gesture, item);
        double ratioX = (rightSide ? startPoint->x - point.x : point.x - startPoint->x) /
                        size->width;
        double ratioY = (point.y - startPoint->y) / size->height;
        double delta = ratioX * ratioY < 0
                           ? ratioX + ratioY
                           : (fabs(ratioX) > fabs(ratioY) ? ratioX : ratioY);
        CGSize base = jqsFixedSize();
        double baseWidth = landscape ? base.height : base.width;
        double baseHeight = landscape ? base.width : base.height;
        double rawScale = size->width * (delta + 1.0) / baseWidth;
        double maxScale = fmin((width - 8.0) / baseWidth, (height - 64.0) / baseHeight);
        double scale = fmax(rawScale, 0.25);
        scale = fmin(scale, fmin(maxScale, 0.7));
        item.wantScale = scale;
        double oldLook = *look;
        double newLook = 1.0;
        if (rawScale < item.wantScale) {
            newLook = 1.0 - 0.12 * (1.0 - exp((1.0 - rawScale / item.wantScale) * -2.5));
        }
        *look = newLook;
        if (*small && oldLook > 0.95 && newLook <= 0.95) {
            jqsHaptic(NO);
        }
        item.look = newLook;
        item.lookAnchor = CGPointMake(rightSide ? 1.0 : 0.0, 0);
        double halfWidth = round(item.wantScale * baseWidth) * 0.5;
        item.spot = CGPointMake(
            (anchor->x + (rightSide ? -halfWidth : halfWidth)) / width,
            (anchor->y + round(item.wantScale * baseHeight) * 0.5) / height);
        jqsLayoutFloatWindow(item);
        return;
    }
    item.resizing = NO;
    jqsSetArcsOpacity(item, NO);
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:item.content];
    double velocityX = rightSide ? velocity.x : -velocity.x;
    BOOL shrink = velocity.y < 300.0 && fmax(-velocity.y, velocityX) >= 900.0 &&
                  velocityX > -300.0;
    BOOL minimize = NO;
    if (gesture.state == UIGestureRecognizerStateEnded) {
        if (*small) {
            minimize = *look <= 0.95 || shrink;
        } else {
            minimize = shrink;
        }
    }
    if (!minimize || jqsItemIsLocked(item)) {
        jqsSetLook(1.0, item.lookAnchor.x, item.lookAnchor.y, item, YES);
        return;
    }
    if (!*small) {
        item.hasHome = YES;
        item.homeScale = *startWantScale;
        item.homeSpot = *startSpot;
    }
    CGSize miniSize = jqsScaledScreenSize(0.25, item);
    double x = rightSide ? width - 6.0 - miniSize.width * 0.5
                         : miniSize.width * 0.5 + 6.0;
    jqsSetLook(1.0, item.lookAnchor.x, item.lookAnchor.y, item, YES);
    jqsAnimateItem(item, 0.25, CGPointMake(x / width, (miniSize.height * 0.5 + 36.0) / height), 0, 0.35, nil);
    jqsHaptic(NO);
}

_JQS61912705 *jqsMakeResizeTarget(_JQS573996df *item, BOOL rightSide) {
    __weak _JQS573996df *weakItem = item;
    __block CGSize size = CGSizeZero;
    __block BOOL small = NO;
    __block double startWantScale = 0;
    __block CGPoint startSpot = CGPointZero;
    __block double look = 0;
    __block CGPoint anchor = CGPointZero;
    __block CGPoint startPoint = CGPointZero;
    _JQS61912705 *target = [_JQS61912705 new];
    target.block = (void (^)(void))^(id sender) {
        jqsResizeItem(weakItem, rightSide, &size, &small, &startWantScale, &startSpot,
                     &look, &anchor, &startPoint, sender);
    };
    return target;
}

void jqsPinchItem(_JQS573996df *item, NSString *bundleId, double *startScale,
                 CGPoint *startSpot, double *anchorX, double *anchorY,
                 CGPoint *startPoint, double *look, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    JQSWindowLayout layout = jqsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    BOOL landscape = item.orientation == 3 || item.orientation == 4;
    CGSize base = jqsFixedSize();
    double baseWidth = landscape ? base.height : base.width;
    double baseHeight = landscape ? base.width : base.height;
    item.resizing = gesture.state == UIGestureRecognizerStateBegan ||
                    gesture.state == UIGestureRecognizerStateChanged;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        jqsStopThrowing(item, NO);
        item.animSeq = item.animSeq + 1;
        item.hasHome = NO;
        item.lift = 0;
        item.bump = CGPointZero;
        *startScale = item.scale;
        *startSpot = item.spot;
        *anchorX = width * item.spot.x;
        *anchorY = height * item.spot.y - round(item.scale * baseHeight) * 0.5;
        *startPoint = jqsGestureStartPoint(gesture, item);
        *look = 1.0;
    }
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint point = jqsGesturePointForItem(gesture, item);
        double startHeight = round(*startScale * baseHeight);
        double rawScale = *startScale * ((point.y + startHeight) - startPoint->y) / startHeight;
        double maxScale = fmin((width - 8.0) / baseWidth, (height - 64.0) / baseHeight);
        double scale = fmin(fmax(rawScale, 0.25), fmin(maxScale, 0.7));
        item.wantScale = scale;
        double newLook = 1.0;
        if (rawScale < item.wantScale) {
            newLook = 1.0 - 0.12 * (1.0 - exp((1.0 - rawScale / item.wantScale) * -2.5));
        }
        *look = newLook;
        item.look = newLook;
        item.lookAnchor = CGPointMake(0.5, 0);
        item.spot = CGPointMake((point.x + *anchorX - startPoint->x) / width,
                                (round(item.wantScale * baseHeight) * 0.5 + *anchorY) / height);
        jqsLayoutFloatWindow(item);
        return;
    }
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:item.content];
    BOOL ended = gesture.state == UIGestureRecognizerStateEnded;
    if (!ended || ((velocity.y > -1000.0 || -velocity.y <= fabs(velocity.x)) &&
                   *look > 0.9) ||
        jqsItemIsLocked(item)) {
        jqsSetLook(1.0, item.lookAnchor.x, item.lookAnchor.y, item,
                  fabs(velocity.x) < 800.0 || !ended);
        if (fabs(velocity.x) >= 800.0 && ended && fabs(velocity.y) < fabs(velocity.x)) {
            jqsSetMinimized(bundleId, 1, @(velocity.x > 0), @(item.spot.y));
            if (item.minimized) {
                item.spot = *startSpot;
                item.wantScale = *startScale;
            }
        }
        return;
    }
    jqsStopThrowing(item, NO);
    item.animSeq = item.animSeq + 1;
    UIWindow *window = item.window;
    JQSWindowLayout windowLayout = jqsWindowGeom(window);
    window.userInteractionEnabled = NO;
    CGPoint translation = CGPointMake(
        windowLayout.transform.tx + windowLayout.transform.c * -40.0,
        windowLayout.transform.ty + windowLayout.transform.d * -40.0);
    [UIView animateWithDuration:0.24
                          delay:0
                        options:0x20000
                     animations:^{
                         window.transform = CGAffineTransformConcat(
                             CGAffineTransformMakeScale(0.82, 0.82),
                             CGAffineTransformMakeTranslation(translation.x, translation.y));
                         window.alpha = 0;
                     }
                     completion:^(BOOL finished) {
                         [[NSNotificationCenter defaultCenter]
                             postNotificationName:@"MCPVScreenUserClosed"
                                           object:bundleId];
                         jqsCloseItemForBundle(bundleId);
                     }];
}

NSMutableDictionary *jqsMakeCap(CGRect rect, UIImage *icon, NSString *label, double corner) {
    NSMutableDictionary *cap = [@{@"rect": [NSValue valueWithCGRect:rect],
                                  @"corner": @(corner)} mutableCopy];
    if (icon) {
        cap[@"icon"] = icon;
    }
    if (label) {
        cap[@"label"] = label;
    }
    return cap;
}


void jqsShowCaps(double level, NSArray *caps, BOOL changed) {
    if (!caps) {
        _JQS0d5e4b2e *window = jqsCapsWindow;
        if (window && !window.hidden) {
            [UIView animateWithDuration:0.25
                                  delay:0
                                options:4
                             animations:^{
                                 window.alpha = 0;
                             }
                             completion:^(BOOL finished) {
                                 if (window.alpha < 0.01) {
                                     window.hidden = YES;
                                 }
                             }];
        }
        return;
    }
    if (!jqsCapsWindow) {
        id scene = [jqsSceneManager() windowScene];
        _JQS0d5e4b2e *window = jqsWindowWithScene([_JQS0d5e4b2e class], scene);
        window.backgroundColor = [UIColor clearColor];
        window.userInteractionEnabled = NO;
        UIVisualEffectView *blur =
            [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:19]];
        blur.tag = 1;
        UIView *dim = [UIView new];
        dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        dim.autoresizingMask = 0x12;
        [blur.contentView addSubview:dim];
        [window addSubview:blur];
        for (NSInteger tag = 100; tag < 103; tag++) {
            UIView *cap = [UIView new];
            cap.tag = tag;
            cap.clipsToBounds = YES;
            cap.layer.cornerCurve = kCACornerCurveContinuous;
            cap.alpha = 0;
            cap.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1.0];
            UIView *center = [UIView new];
            center.tag = 4;
            center.bounds = CGRectMake(0, 0, 160, 110);
            center.autoresizingMask = 0x2d;
            UIImageView *icon = [UIImageView new];
            icon.tag = 2;
            icon.layer.cornerRadius = 13;
            icon.layer.cornerCurve = kCACornerCurveContinuous;
            icon.clipsToBounds = YES;
            [center addSubview:icon];
            UILabel *label = [UILabel new];
            label.tag = 3;
            label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
            label.textColor = [UIColor whiteColor];
            label.textAlignment = NSTextAlignmentCenter;
            label.frame = CGRectMake(0, 74, 160, 22);
            [center addSubview:label];
            [cap addSubview:center];
            [window addSubview:cap];
        }
        jqsCapsWindow = window;
    }
    _JQS0d5e4b2e *window = jqsCapsWindow;
    window.frame = [UIScreen mainScreen].bounds;
    [window viewWithTag:1].frame = window.bounds;
    window.windowLevel = level;
    BOOL wasHidden = window.hidden;
    if (wasHidden) {
        window.hidden = NO;
        window.alpha = 0;
    }
    if (window.alpha < 1.0) {
        [UIView animateWithDuration:0.2
                              delay:0
                            options:4
                         animations:^{
                             window.alpha = 1;
                         }
                         completion:nil];
    }
    JQSWindowLayout layout = jqsWindowGeom(window);
    double duration = changed ? 0.35 : 0.08;
    double damping = changed ? 0.82 : 1.0;
    for (NSInteger index = 0; index < 3; index++) {
        UIView *capView = [window viewWithTag:index + 100];
        id cap = index < (NSInteger)caps.count ? caps[index] : nil;
        if (![cap isKindOfClass:[NSDictionary class]] || !cap) {
            [UIView animateWithDuration:0.2
                                  delay:0
                                options:4
                             animations:^{
                                 capView.alpha = 0;
                             }
                             completion:nil];
            continue;
        }
        CGRect rect = [cap[@"rect"] CGRectValue];
        UIImageView *iconView = (UIImageView *)[capView viewWithTag:2];
        if (cap[@"icon"] && iconView.image != cap[@"icon"]) {
            iconView.image = cap[@"icon"];
        }
        UILabel *labelView = (UILabel *)[capView viewWithTag:3];
        NSString *label = cap[@"label"];
        BOOL capHidden = wasHidden || capView.alpha < 0.01;
        if (label.length && ![labelView.text isEqualToString:label]) {
            labelView.text = label;
        }
        CGRect iconFrame = CGRectMake(52, label.length ? 12 : 27, 56, 56);
        BOOL sameGeometry = !changed && !capHidden &&
            fabs(capView.bounds.size.width - rect.size.width) < 0.01 &&
            fabs(capView.bounds.size.height - rect.size.height) < 0.01 &&
            fabs(capView.layer.cornerRadius - [cap[@"corner"] doubleValue]) < 0.01 &&
            CGRectEqualToRect(iconView.frame, iconFrame) &&
            labelView.alpha == (label.length ? 1 : 0);
        void (^layoutCap)(void) = ^{
            capView.alpha = 1;
            if (sameGeometry) {
                capView.center = CGPointApplyAffineTransform(
                    CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)),
                    layout.transform);
                capView.transform = layout.snapped;
                return;
            }
            capView.transform = CGAffineTransformIdentity;
            capView.bounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
            capView.center = CGPointApplyAffineTransform(
                CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)), layout.transform);
            capView.transform = layout.snapped;
            capView.layer.cornerRadius = [cap[@"corner"] doubleValue];
            [capView viewWithTag:4].center =
                CGPointMake(rect.size.width * 0.5, rect.size.height * 0.5);
            iconView.frame = iconFrame;
            labelView.alpha = label.length ? 1 : 0;
        };
        if (!capHidden) {
            [UIView animateWithDuration:duration
                                  delay:0
                 usingSpringWithDamping:damping
                  initialSpringVelocity:0
                                options:4
                             animations:layoutCap
                             completion:nil];
        } else {
            [UIView performWithoutAnimation:^{
                layoutCap();
                capView.alpha = 0;
            }];
            [UIView animateWithDuration:0.2
                             animations:^{
                                 capView.alpha = 1;
                             }];
        }
    }
}

void jqsSwapSplitRole(NSInteger role, NSString *bundleId) {
    NSString *target = role == 1 ? jqsSplitTopBundleId : jqsSplitBottomBundleId;
    NSString *other = role == 1 ? jqsSplitBottomBundleId : jqsSplitTopBundleId;
    if (!target || !other || [bundleId isEqualToString:other]) {
        return;
    }
    NSString *result = role == 1 ? jqsStartSplit(bundleId, other)
                                 : jqsStartSplit(jqsSplitTopBundleId, bundleId);
    if (!result) {
        jqsCloseItemForBundle(target);
    } else {
        jqsShowToast(result, 0, 2);
    }
}

NSString *jqsGestureManagerClassName(void) {
    static const unsigned char cipher[] = {
        55, 183, 203, 118, 193, 87, 142, 50, 159, 13, 98, 254, 73, 146, 43, 144,
        0, 96, 251, 96, 221, 58, 174, 30, 142, 232, 83, 206, 46, 176, 5, 150, 246};
    return jqsDecodeString10(cipher, sizeof(cipher), -0x6f, 100);
}


static BOOL jqsAppNotRunning(NSString *bundleId) {
    id manager = [NSClassFromString(jqsApplicationControllerClassName()) sharedInstance];
    id app = [manager applicationWithBundleIdentifier:bundleId];
    return ![[app processState] isRunning];
}

static void jqsAddShot(UIView *view, UIImage *shot, BOOL loading) {
    CGRect bounds = view.bounds;
    UIImageView *imageView = [[UIImageView alloc] initWithImage:shot];
    imageView.tag = 11;
    if (shot) {
        double scale = shot.size.width > 0 ? bounds.size.width / shot.size.width : 1.0;
        imageView.frame = CGRectMake(0, 0, bounds.size.width, scale * shot.size.height);
    }
    [view addSubview:imageView];
    if (loading) {
        UIView *dim = [[UIView alloc] initWithFrame:bounds];
        dim.tag = 12;
        dim.autoresizingMask = 0x12;
        dim.backgroundColor = [UIColor colorWithWhite:0 alpha:jqsPrefDimInactive ? 0.3 : 0];
        [view addSubview:dim];
        UIActivityIndicatorView *spinner =
            [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:100];
        spinner.tag = 13;
        spinner.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        spinner.autoresizingMask = 0x2d;
        [spinner startAnimating];
        [view addSubview:spinner];
    }
}

static BOOL jqsSceneHasContent(_JQS573996df *item) {
    UIImage *image = jqsSnapshotItem(item);
    CGImageRef cgImage = image.CGImage;
    if (!cgImage) {
        return NO;
    }
    unsigned char pixels[256] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 8, 8, 8, 32, colorSpace, 1);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        return NO;
    }
    double scale = image.scale == 0 ? 1.0 : image.scale;
    CGRect clipBounds = item.clip.bounds;
    double cropWidth = fmin(clipBounds.size.width * scale, CGImageGetWidth(cgImage));
    double cropHeight = fmin(clipBounds.size.height * scale, CGImageGetHeight(cgImage));
    CGImageRef cropped = CGImageCreateWithImageInRect(
        cgImage, CGRectMake(0, 0, cropWidth, cropHeight));
    CGContextDrawImage(context, CGRectMake(0, 0, 8, 8), cropped ?: cgImage);
    if (cropped) {
        CGImageRelease(cropped);
    }
    CGContextRelease(context);
    double sum = 0;
    double sumSquares = 0;
    for (int index = 0; index < 64; index++) {
        double luminance = pixels[index * 4 + 1] * 0.587 + pixels[index * 4] * 0.299 +
                           pixels[index * 4 + 2] * 0.114;
        sum += luminance;
        sumSquares += luminance * luminance;
    }
    double mean = sum * 0.015625;
    return sumSquares * 0.015625 - mean * mean > 30.0;
}

void jqsOpenSplitPair(_JQS1027eee4 *pair) {
    [jqsSplitGroups removeObject:pair];
    jqsOpeningSplitPair = YES;
    jqsResetSplitHostLaunchRetries();
    jqsCurrentSplitPair = pair;
    jqsClearVisibleItemContainers();
    if (jqsSplitTopBundleId) {
        jqsTeardownSplitKeeping([NSSet setWithObjects:pair.top, pair.bottom, nil]);
    }
    double ratio = pair.ratio > 0.05 && pair.ratio < 0.95 ? pair.ratio : 0.5;
    jqsSplitRatioCurrent = ratio;
    CGSize base = jqsFixedSize();
    void (^fail)(NSString *) = ^(NSString *error) {
        jqsOpeningSplitPair = NO;
        jqsSplitLaunchActive = NO;
        jqsCurrentSplitPair = nil;
        jqsShowToast([NSString stringWithFormat:@"无法打开分屏：%@", error], 0, 2);
        for (NSString *bundleId in @[pair.top, pair.bottom]) {
            if (jqsItemsByBundle[bundleId]) {
                jqsCloseItemForBundle(bundleId);
            }
        }
        if (![jqsSplitGroups containsObject:pair]) {
            [jqsSplitGroups addObject:pair];
        }
        if (jqsSplitOverlayWindow) {
            jqsSplitOverlayWindow.hidden = YES;
            jqsSplitOverlayWindow = nil;
        }
        jqsClearVisibleItemContainers();
    };
    BOOL topLoading = jqsAppNotRunning(pair.top);
    BOOL bottomLoading = jqsAppNotRunning(pair.bottom);
    NSInteger orientation = jqsCurrentGeometry().orientation;
    if ((topLoading || bottomLoading) && orientation >= 1 && orientation <= 2) {
        [jqsSplitOverlayWindow removeFromSuperview];
        jqsSplitOverlayWindow.hidden = YES;
        id scene = [jqsSceneManager() windowScene];
        _JQS0d5e4b2e *window = jqsWindowWithScene([_JQS0d5e4b2e class], scene);
        window.frame = [UIScreen mainScreen].bounds;
        window.userInteractionEnabled = NO;
        window.windowLevel = UIWindowLevelStatusBar - 1.0;
        window.backgroundColor = jqsSplitCapColor();
        window.alpha = 0;
        jqsSwitcherPanActive = NO;
        jqsSplitOverlayWindow = window;
        NSMutableArray *shots = [NSMutableArray array];
        for (NSInteger role = 1; role <= 2; role++) {
            UIView *shotView = [[UIView alloc] initWithFrame:jqsSplitRectForRole(ratio, role)];
            shotView.tag = role | 900;
            shotView.clipsToBounds = YES;
            shotView.layer.cornerRadius = 26;
            shotView.layer.cornerCurve = kCACornerCurveContinuous;
            shotView.backgroundColor = [UIColor systemBackgroundColor];
            jqsAddShot(shotView, role == 1 ? pair.topShot : pair.bottomShot,
                      role == 1 ? topLoading : bottomLoading);
            [window addSubview:shotView];
            [shots addObject:shotView];
        }
        NSArray *bundles = @[@"", pair.top, pair.bottom];
        NSMutableIndexSet *ready = [NSMutableIndexSet indexSet];
        NSMutableIndexSet *shown = [NSMutableIndexSet indexSet];
        NSMutableIndexSet *done = [NSMutableIndexSet indexSet];
        BOOL flag = jqsIsSwitcherVisible();
        double start = CACurrentMediaTime();
        __block BOOL shownWindow = NO;
        NSTimer *timer = [NSTimer
            scheduledTimerWithTimeInterval:0.08
                                   repeats:YES
                                     block:^(NSTimer *timer) {
            if (jqsSplitOverlayWindow != window) {
                [timer invalidate];
                window.hidden = YES;
                return;
            }
            double elapsed = CACurrentMediaTime() - start;
            if (shownWindow) {
                if (jqsSwitcherPanActive || jqsIsSwitcherVisible()) {
                    [timer invalidate];
                    jqsSplitOverlayWindow = nil;
                    [UIView animateWithDuration:0.15
                                     animations:^{
                                         window.alpha = 0;
                                     }
                                     completion:^(BOOL finished) {
                                         window.hidden = YES;
                                     }];
                    return;
                }
            } else {
                if (flag && jqsSwitcherTransitioning() && elapsed < 2.0) {
                    return;
                }
                shownWindow = YES;
                window.hidden = NO;
                window.alpha = 1;
            }
            for (NSInteger role = 1; role <= 2; role++) {
                if ([ready containsIndex:role]) {
                    continue;
                }
                _JQS573996df *item = jqsItemsByBundle[bundles[role]];
                if (item.scene && [[item.app processState] isRunning] &&
                    jqsSceneHasContent(item)) {
                    [ready addIndex:role];
                    UIView *dim = [shots[role - 1] viewWithTag:12];
                    UIView *spinner = [shots[role - 1] viewWithTag:13];
                    [UIView animateWithDuration:0.25
                                     animations:^{
                                         dim.alpha = 0;
                                         spinner.alpha = 0;
                                     }];
                }
            }
            BOOL allShown = YES;
            for (NSInteger role = 1; role <= 2; role++) {
                if ([shown containsIndex:role]) {
                    continue;
                }
                _JQS573996df *item = jqsItemsByBundle[bundles[role]];
                BOOL notTop = jqsSplitTopBundleId && !([jqsSplitTopBundleId isEqualToString:pair.top] ||
                                             jqsOpeningSplitPair);
                BOOL visible = item.splitRole != 0 && !jqsSplitGestureArmed && item.window &&
                               !item.window.hidden && item.clip;
                if (visible || elapsed >= 10.0 || notTop) {
                    [shown addIndex:role];
                    if (visible) {
                        UIView *overlay =
                            [[UIView alloc] initWithFrame:item.clip.bounds];
                        overlay.userInteractionEnabled = NO;
                        overlay.autoresizingMask = 0x12;
                        jqsAddShot(overlay,
                                  role == 1 ? pair.topShot : pair.bottomShot,
                                  role == 1 ? topLoading : bottomLoading);
                        [item.clip addSubview:overlay];
                        id sceneView = item.sceneView;
                        __weak _JQS573996df *weakItem = item;
                        __block double readyTime = 0;
                        double overlayStart = CACurrentMediaTime();
                        NSTimer *overlayTimer = [NSTimer
                            scheduledTimerWithTimeInterval:0.2
                                                   repeats:YES
                                                     block:^(NSTimer *overlayTimer) {
                            _JQS573996df *item = weakItem;
                            id currentSceneView = item.sceneView;
                            SEL firstSelector = NSSelectorFromString(jqsDisplayModeName());
                            NSInteger first = [currentSceneView respondsToSelector:firstSelector]
                                           ? ((NSInteger (*)(id, SEL))objc_msgSend)(currentSceneView, firstSelector)
                                           : -1;
                            SEL secondSelector = NSSelectorFromString(jqsEffectiveDisplayModeName());
                            NSInteger second = [currentSceneView respondsToSelector:secondSelector]
                                            ? ((NSInteger (*)(id, SEL))objc_msgSend)(currentSceneView, secondSelector)
                                            : first;
                            if (item && first == second &&
                                ([ready containsIndex:role] || jqsSceneHasContent(item)) &&
                                readyTime == 0) {
                                readyTime = CACurrentMediaTime();
                                UIView *dim = [shots[role - 1] viewWithTag:12];
                                UIView *spinner = [shots[role - 1] viewWithTag:13];
                                [UIView animateWithDuration:0.25
                                                 animations:^{
                                                     dim.alpha = 0;
                                                     spinner.alpha = 0;
                                                 }];
                            }
                            if (overlay.superview && item.sceneView == sceneView &&
                                !jqsSplitGestureArmed &&
                                CACurrentMediaTime() - overlayStart < 15.0) {
                                if (readyTime == 0 ||
                                    CACurrentMediaTime() - readyTime <= 0.5) {
                                    return;
                                }
                            }
                            [overlayTimer invalidate];
                            [done addIndex:role];
                            [UIView animateWithDuration:0.25
                                             animations:^{
                                                 overlay.alpha = 0;
                                             }
                                             completion:^(BOOL finished) {
                                                 [overlay removeFromSuperview];
                                             }];
                        }];
                        [[NSRunLoop mainRunLoop] addTimer:overlayTimer
                                                  forMode:NSRunLoopCommonModes];
                    } else {
                        [done addIndex:role];
                    }
                } else {
                    allShown = NO;
                }
            }
            if (allShown && !(done.count < 2 && elapsed < 20.0)) {
                [timer invalidate];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000),
                               dispatch_get_main_queue(), ^{
                                   if (jqsSplitOverlayWindow == window) {
                                       jqsSplitOverlayWindow = nil;
                                   }
                                   window.hidden = YES;
                               });
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    }
    jqsSplitLaunchActive = YES;
    __block NSString *firstError = nil;
    __block NSInteger remaining = 2;
    void (^finish)(NSString *, NSString *) = ^(NSString *bundleId, NSString *error) {
        if (!error) {
            ((_JQS573996df *)jqsItemsByBundle[bundleId]).window.hidden = YES;
        } else if (!firstError) {
            firstError = error;
        }
        remaining--;
        if (remaining == 0 || remaining < 0) {
            jqsSplitLaunchActive = NO;
            jqsCurrentSplitPair = nil;
            if (!firstError) {
                jqsOpeningSplitPair = NO;
                jqsSplitStarting = YES;
                NSString *result = jqsStartSplit(pair.top, pair.bottom);
                jqsSplitStarting = NO;
                if (!result) {
                    if (pair.mini) {
                        jqsSetSplitFocus(pair.mini);
                    }
                    if ((jqsSwitcherTransitioning() || jqsIsSwitcherVisible()) && jqsSplitTopBundleId && !jqsSplitGestureArmed) {
                        jqsSplitGestureArmed = YES;
                        jqsSetSplitWindowsVisible(0);
                    }
                } else {
                    fail(result);
                }
            } else {
                fail(firstError);
            }
        }
    };
    CGPoint spot = CGPointMake(base.width * 0.5, base.height * 0.5);
    jqsOpenFloatWindow(spot, pair.top, ^(NSString *error) {
        finish(pair.top, error);
    });
    jqsOpenFloatWindow(spot, pair.bottom, ^(NSString *error) {
        finish(pair.bottom, error);
    });
}
