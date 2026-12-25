#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <os/lock.h>
#import <math.h>
#import <string.h>
#import <time.h>

@interface NSObject (JQSPrivate11)
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (void)activateApplication:(id)app;
- (NSString *)displayName;
- (id)processState;
- (int)pid;
- (NSString *)identifier;
- (id)settings;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (id)currentLayoutState;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
- (void)setDisplayMode:(NSInteger)mode animationFactory:(id)factory completion:(id)completion;
@end

@interface _JQS61912705 (JQSFire11)
- (void)fire:(id)sender;
@end






static NSString *jqsDecodeString(const unsigned char *cipher, NSInteger length, NSInteger step, NSInteger seed) {
    char buffer[64];
    for (NSInteger i = 0; i < length; i++) {
        buffer[i] = (char)((i * step + seed) ^ cipher[i]);
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}


void jqsHideFloatingWindow(UIView *window) {
    if (jqsSplitOverlayWindow == window) {
        jqsSplitOverlayWindow = nil;
    }
    window.hidden = YES;
}

void jqsRestoreMinimizedItem(_JQS573996df *item) {
    jqsLayoutFloatWindow(item);
    if (item.minimized) {
        jqsLayoutSidebar(YES);
    }
}

void jqsShowPanelBlock(void) {
    jqsLayoutSidebar(YES);
}

void jqsShowUnsupportedItem(_JQS573996df *item) {
    NSString *name = [[item.app displayName] copy];
    if (!name) {
        name = item.bundleId;
    }
    jqsShowToast([NSString stringWithFormat:@"%@ 正在运行任务，完成后才能收起", name], 2, 3);
}

void jqsOpenFloatAfterCheck(NSString *bundleId, id a, id b) {
    BOOL ok = jqsPingTouchBridge(bundleId, NO);
    dispatch_async(dispatch_get_main_queue(), ^{
        _JQS573996df *item = jqsItemsByBundle[bundleId];
        if (ok == YES && item) {
            if (!jqsItemIsLocked(item)) {
                jqsSetMinimized(bundleId, YES, a, b);
                return;
            }
        } else if (!item) {
            return;
        }
        jqsShowUnsupportedItem(item);
    });
}

CGPoint jqsPanelAnchorPoint(_JQS573996df *item, double *size) {
    _JQS554d6b94 *panel = jqsPanel;
    UIView *view = panel.bar;
    if (size) {
        *size = 0;
    }
    if (panel.expanded) {
        view = panel.root;
        for (_JQSa28eeb66 *cell in panel.cells) {
            if (cell.item == item) {
                if (size) {
                    *size = 110.0;
                }
                view = cell;
            }
        }
    }
    id space = item.window.windowScene ? item.window.windowScene.coordinateSpace
                                        : UIScreen.mainScreen.fixedCoordinateSpace;
    CGRect bounds = view.bounds;
    return [view convertPoint:CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds))
          toCoordinateSpace:space];
}

void jqsShrinkViewToPoint(UIView *view, CGPoint from, CGPoint to) {
    view.transform = CGAffineTransformScale(
        CGAffineTransformMakeTranslation(from.x - to.x, from.y - to.y), 0.06, 0.06);
    view.alpha = 0;
}

void jqsResetViewTransform(UIView *view) {
    view.transform = CGAffineTransformIdentity;
    view.alpha = 1.0;
}

void jqsFinishMinimize(UIWindow *window, __weak _JQS573996df *weakItem) {
    _JQS573996df *item = weakItem;
    if (item.minimized && item.window == window) {
        window.hidden = YES;
        window.transform = CGAffineTransformIdentity;
        window.alpha = 1.0;
        jqsRefreshPanelCells();
        jqsHaptic(NO);
        _JQS554d6b94 *panel = jqsPanel;
        if (!panel.expanded) {
            [UIView animateWithDuration:0.12 animations:^{
                jqsSidebarFlashBar(panel);
            }];
        }
    }
}

void jqsInvalidateSceneView(UIView *view) {
    if (view) {
        if ([view respondsToSelector:@selector(setDisplayMode:animationFactory:completion:)]) {
            [view setDisplayMode:0 animationFactory:nil completion:nil];
        }
        if ([view respondsToSelector:@selector(invalidate)]) {
            [(id)view invalidate];
        }
    }
}

void jqsFadeShrinkView(UIView *view) {
    view.alpha = 0;
    view.transform = CGAffineTransformMakeScale(0.85, 0.85);
}

void jqsHideView(UIView *view) {
    view.hidden = YES;
}

void jqsBackgroundApp(id app) {
    [app setForeground:NO];
    if ([app respondsToSelector:@selector(setBackgrounded:)]) {
        [app setBackgrounded:YES];
    }
}

void jqsActivateApp(NSString *bundleId) {
    Class cls = NSClassFromString(jqsApplicationControllerClassName());
    id app = [[[cls sharedInstance] applicationWithBundleIdentifier:bundleId] copy];
    static const unsigned char cipher[] = {54, 110, 166, 243, 194, 39, 97, 162, 239, 11, 71, 158, 220, 242};
    Class controllerClass = NSClassFromString(jqsDecodeString(cipher, 14, -0x39, 0x65));
    id controller = [controllerClass sharedInstance];
    if (app && [controller respondsToSelector:@selector(activateApplication:)]) {
        [controller activateApplication:app];
    }
}

void jqsTrackSceneHost(UIView *view) {
    if (!jqsSceneHostTracking && jqsSplitTopBundleId && view.window) {
        for (NSInteger role = 1; role < 3; role++) {
            _JQS573996df *item = jqsSplitItem(role);
            if (item.sceneView && [view isDescendantOfView:item.sceneView]) {
                if (!jqsSceneHostMap) {
                    jqsSceneHostMap = [NSMapTable weakToWeakObjectsMapTable];
                }
                UIView *old = [jqsSceneHostMap objectForKey:item.sceneView];
                [jqsSceneHostMap setObject:view forKey:item.sceneView];
                if (old != view && jqsFocusedSplitRole == role) {
                    jqsKeyboardLayoutDirty = YES;
                }
                jqsSceneHostTracking = YES;
                jqsLayoutKeyboardHost(item);
                jqsSceneHostTracking = NO;
                return;
            }
        }
    }
}

void jqsResetKeyboardLayoutBlock(void) {
    jqsSetSplitButtonsVisible(NO);
}


void jqsSetKeyboardCorners(BOOL shown) {
    jqsSplitCornerSeq++;
    jqsKeyboardCornersShown = shown;
    if (jqsKeyboardCornersToken < 0) {
        notify_register_check("com.zer0.gracesplit.kbcorners", &jqsKeyboardCornersToken);
    }
    if (jqsKeyboardCornersToken >= 0) {
        notify_set_state(jqsKeyboardCornersToken, shown);
        notify_post("com.zer0.gracesplit.kbcorners");
    }
    jqsEnsureKeyboardWindow();
    for (NSInteger tag = 10; tag < 14; tag++) {
        UIView *view = [jqsKeyboardRoot viewWithTag:tag];
        view.hidden = !shown;
        view.alpha = 1.0;
    }
    UIView *pill = [jqsKeyboardRoot viewWithTag:3];
    pill.hidden = NO;
    [UIView animateWithDuration:0.2 animations:^{
        pill.backgroundColor = shown
            ? [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
                  return jqsKeyboardArcColor(trait);
              }]
            : [UIColor colorWithWhite:0.75 alpha:0.95];
    }];
    jqsKeyboardWindow.hidden = !jqsSplitEnabled;
}

CGRect jqsDefaultSplitFrame(double width, double height, NSInteger role) {
    CGSize screen = jqsFixedSize();
    BOOL landscape = (NSUInteger)(jqsOrientation - 3) < 2;
    double availW = landscape ? screen.height : screen.width;
    double availH = landscape ? screen.width : screen.height;
    double top = width > 600.0 ? 34.0 : 8.0;
    double scale, x, y;
    if (landscape && width > 600.0) {
        UIEdgeInsets insets = UIEdgeInsetsZero;
        double statusBar = 0;
        UIEdgeInsets periphery = UIEdgeInsetsZero;
        BOOL ok = jqsScreenInsets(&insets, &statusBar, &periphery);
        double side = (ok && insets.top > 20.0) ? insets.top : 54.0;
        scale = MIN(MIN((availW - side * 2.0) / width, (availH - top) / height), 1.0);
        width *= scale;
        height *= scale;
        x = availW * 0.5 - width * 0.5;
        y = availH - height;
    } else if (landscape) {
        scale = MIN(MIN(availW / width, (availH - top - 20.0) / height), 1.0);
        width *= scale;
        height *= scale;
        x = availW * 0.5 - width * 0.5;
        y = availH - height - 20.0;
    } else if (role == 2) {
        scale = MIN(availW / width, 1.0);
        x = availW * 0.5 - width * scale * 0.5;
        y = availH - height * scale;
        width *= scale;
        height *= scale;
    } else {
        CGRect other = jqsSplitRectForRole(jqsSplitRatioCurrent, role == 1 ? 2 : 1);
        scale = MIN(MIN(other.size.width / width, (other.size.height - 8.0) / height), 1.0);
        double inset = landscape ? 20.0 : 0.0;
        scale = MIN(scale, (other.size.height - 8.0 - inset) / height);
        if (scale >= 0.75) {
            width *= scale;
            height *= scale;
            x = CGRectGetMidX(other) - width * 0.5;
            y = CGRectGetMaxY(other) - height - inset;
        } else {
            CGRect own = jqsSplitRectForRole(jqsSplitRatioCurrent, role);
            scale = MIN(MIN(availW / width, (availH - 8.0) / height), 1.0);
            width *= scale;
            height *= scale;
            x = availW * 0.5 - width * 0.5;
            x = MIN(x, CGRectGetMaxX(own) - width);
            x = MAX(x, CGRectGetMinX(own));
            y = availH - height;
            double drop = MIN(y - 8.0, 20.0);
            if (!landscape) {
                drop = 0;
            }
            y -= drop;
        }
    }
    return CGRectMake(x, y, width, height);
}

void jqsScheduleKeyboardCornersHide(void) {
    NSInteger seq = ++jqsSplitCornerSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3000000000), dispatch_get_main_queue(), ^{
        if (jqsSplitCornerSeq == seq) {
            jqsSetKeyboardCorners(NO);
        }
    });
}

NSInteger jqsSplitSlotIndex(NSInteger role) {
    if (!jqsSplitSlotsReady) {
        for (NSInteger i = 0; i < 8; i++) {
            jqsSplitSavedFrames[i] = CGRectNull;
        }
        jqsSplitSlotsReady = YES;
    }
    _JQS573996df *item = jqsSplitItem(role);
    return (role == 2) | ((NSUInteger)(item.orientation - 3) < 2) << 2 |
           ((NSUInteger)(jqsOrientation - 3) < 2) << 1;
}

UIColor *jqsKeyboardArcColor(UITraitCollection *trait) {
    return [UIColor colorWithWhite:trait.userInterfaceStyle == 2 ? 0.82 : 0.32 alpha:1.0];
}

UIView *jqsKeyboardPlaceholderView(double width, double height, NSInteger tag) {
    UIView *view = [UIView new];
    view.bounds = CGRectMake(0, 0, width, height);
    view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    view.tag = tag;
    return view;
}

void jqsEnsureKeyboardWindow(void) {
    if (jqsKeyboardWindow) {
        return;
    }
    id scene = [jqsSceneManager() windowScene];
    UIWindow *window = jqsWindowWithScene([_JQS0d5e4b2e class], scene);
    window.windowLevel = UIWindowLevelStatusBar - 2.0 + 1.8;
    window.backgroundColor = UIColor.clearColor;
    _JQS6151d131 *root = [_JQS6151d131 new];
    root.backgroundColor = UIColor.clearColor;
    [window addSubview:root];
    UIColor *arcColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return jqsKeyboardArcColor(trait);
    }];
    UIView *pill = [UIView new];
    pill.bounds = CGRectMake(0, 0, 40.0, 5.0);
    pill.layer.cornerRadius = 2.5;
    pill.backgroundColor = [UIColor colorWithWhite:0.75 alpha:0.95];
    pill.userInteractionEnabled = NO;
    pill.tag = 3;
    UIView *topStrip = jqsKeyboardPlaceholderView(10.0, 10.0, 4);
    topStrip.userInteractionEnabled = NO;
    [root addSubview:topStrip];
    [root addSubview:pill];
    for (NSInteger tag = 5; tag < 7; tag++) {
        BOOL first = tag == 5;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = tag;
        button.bounds = CGRectMake(0, 0, 44.0, 28.0);
        button.layer.cornerRadius = 14.0;
        button.clipsToBounds = YES;
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:9]];
        blur.frame = button.bounds;
        blur.userInteractionEnabled = NO;
        [button insertSubview:blur atIndex:0];
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:5];
        [button setImage:[UIImage systemImageNamed:first ? @"keyboard"
                                                           : @"keyboard.chevron.compact.down"
                                 withConfiguration:config]
                forState:UIControlStateNormal];
        button.tintColor = UIColor.labelColor;
        [button bringSubviewToFront:button.imageView];
        _JQS61912705 *target = [_JQS61912705 new];
        NSInteger code = first ? 2 : 1;
        target.block = ^{
            jqsSendKeyboardAction(code);
        };
        objc_setAssociatedObject(button, &jqsKeyboardTargetKey, target,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addTarget:target action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
        button.hidden = YES;
        [root addSubview:button];
    }
    for (NSInteger i = 0; i < 6; i++) {
        if (i != 3) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.tag = i + 20;
            button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
            _JQS61912705 *target = [_JQS61912705 new];
            NSInteger code = 2;
            if (i != 0) {
                if (i == 1) {
                    code = 3;
                } else if (i != 5 && (code = 7, i != 4)) {
                    code = 1;
                }
            }
            target.block = ^{
                if (code == 2) {
                    if ([jqsKeyboardRoot viewWithTag:30]) {
                        jqsHideKbModeList();
                        return;
                    }
                    if (CACurrentMediaTime() - jqsSplitKeyboardDismissedAt <= 0.5) {
                        return;
                    }
                    jqsSendKeyboardAction(6);
                    return;
                }
                jqsSendKeyboardAction(code);
            };
            objc_setAssociatedObject(button, &jqsKeyboardTargetKey, target,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [button addTarget:target action:@selector(fire:)
              forControlEvents:UIControlEventTouchUpInside];
            button.hidden = YES;
            [root addSubview:button];
        }
    }
    for (NSInteger i = 0; i < 4; i++) {
        UIView *view = jqsKeyboardPlaceholderView(40.0, 40.0, i + 10);
        CAShapeLayer *layer = [CAShapeLayer layer];
        double centerY = i < 2 ? 28.0 : 12.0;
        double base = i < 2 ? -1.5707963267948966 : 0;
        double centerX = 12.0;
        if (i == 0 || i == 3) {
            centerX = 28.0;
            base = i > 1 ? 1.5707963267948966 : 3.141592653589793;
        }
        UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(centerX, centerY)
                                                            radius:9.0
                                                        startAngle:base + 0.12
                                                          endAngle:base + 1.5707963267948966 - 0.12
                                                         clockwise:YES];
        layer.path = path.CGPath;
        layer.fillColor = nil;
        layer.strokeColor = arcColor.CGColor;
        layer.lineWidth = 4.0;
        layer.lineCap = kCALineCapRound;
        [view.layer addSublayer:layer];
        view.userInteractionEnabled = NO;
        view.hidden = YES;
        view.alpha = 0;
        [root addSubview:view];
    }
    NSMutableArray *targets = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) {
        _JQS61912705 *target = jqsMakeCornerPanTarget(targets, i);
        UIView *view = [root viewWithTag:i + 10];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:target
                                                                              action:@selector(fire:)];
        [view addGestureRecognizer:pan];
        [targets addObject:target];
    }
    jqsKeyboardPanTargets = targets;
    jqsKeyboardWindow = window;
    jqsKeyboardRoot = root;
}

void jqsSendKeyboardAction(NSInteger code) {
    _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
    int pid = [[item.app processState] pid];
    double height = 0;
    if (pid > 0) {
        if (jqsKeyboardActionToken < 0) {
            notify_register_check("com.zer0.gracesplit.kbaction", &jqsKeyboardActionToken);
            if (jqsKeyboardActionToken < 0) {
                return;
            }
        }
        notify_set_state(jqsKeyboardActionToken, (uint64_t)code | (uint64_t)(uint32_t)pid << 8);
        notify_post("com.zer0.gracesplit.kbaction");
    }
}

_JQS61912705 *jqsMakeCornerPanTarget(NSArray *targets, NSInteger corner) {
    (void)targets;
    _JQS61912705 *target = [_JQS61912705 new];
    __block CGPoint start = CGPointZero;
    __block CGRect frame = CGRectZero;
    target.block = (void (^)(void))^(UIPanGestureRecognizer *gesture) {
        NSInteger role = jqsFocusedSplitRole;
        if (role != 1 && role != 2) {
            return;
        }
        CGPoint point = [jqsKeyboardRoot convertPoint:[gesture locationInView:jqsKeyboardRoot]
                                 toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
        CGAffineTransform inverse = CGAffineTransformInvert(jqsOrientationTransform(jqsOrientation));
        point = CGPointMake(inverse.tx + inverse.c * point.y + inverse.a * point.x,
                            inverse.ty + inverse.d * point.y + inverse.b * point.x);
        BOOL ended = gesture.state != UIGestureRecognizerStateBegan &&
                     gesture.state != UIGestureRecognizerStateChanged;
        if (gesture.state == UIGestureRecognizerStateBegan) {
            start = point;
            frame = jqsSplitFrame;
            jqsSplitCornerSeq++;
            if (!jqsKeyboardCornersShown) {
                jqsSetKeyboardCorners(YES);
            }
        }
        CGSize screen = jqsFixedSize();
        double availW = screen.width;
        double availH = screen.height;
        if ((NSUInteger)(jqsOrientation - 3) < 2) {
            availW = screen.height;
            availH = screen.width;
        }
        double dx = point.x - start.x;
        double dy = point.y - start.y;
        double x, y, width = frame.size.width, height = frame.size.height;
        if (corner < 0) {
            x = frame.origin.x + dx;
            y = frame.origin.y + dy;
            if (!ended) {
                NSInteger index = jqsSplitSlotIndex(role);
                jqsSplitSavedFrames[index] = CGRectMake(x, y, width, height);
                jqsSplitFrameStamps[index] = jqsSplitFrameStamp;
                jqsLayoutKeyboardHost(jqsSplitItem(role));
                return;
            }
            if (availH - CGRectGetMaxY(CGRectMake(x, y, width, height)) < 30.0) {
                y = availH - height;
            }
        } else {
            if (corner < 2) {
                dy = -dy;
            }
            double widthFromHeight = frame.size.width * dy / frame.size.height;
            double dw = (corner == 0 || corner == 3) ? -dx : dx;
            if (fabs(dx) <= fabs(widthFromHeight)) {
                dw = widthFromHeight;
            }
            width = MIN(MAX(frame.size.width + dw, 220.0), availW);
            x = (corner == 0 || corner == 3) ? CGRectGetMaxX(frame) - width : frame.origin.x;
            height = frame.size.height * width / frame.size.width;
            y = corner < 2 ? CGRectGetMaxY(frame) - height : frame.origin.y;
        }
        NSInteger index = jqsSplitSlotIndex(role);
        jqsSplitSavedFrames[index] = CGRectMake(x, y, width, height);
        jqsSplitFrameStamps[index] = jqsSplitFrameStamp;
        jqsLayoutKeyboardHost(jqsSplitItem(role));
        if (ended) {
            jqsScheduleKeyboardCornersHide();
        }
    };
    return target;
}


void jqsStartSplitPair(NSString *top, NSString *bottom) {
    NSDictionary *request = @{@"top": top, @"bottom": bottom, @"new": @YES};
    NSString *error = nil;
    jqsHandleSplitPairRequest(request, &error);
    if (error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            jqsShowToast(error, 0, 2);
        });
    }
}

void jqsRunOnMainSync(void (^block)(void)) {
    if (!NSThread.isMainThread) {
        dispatch_sync(dispatch_get_main_queue(), block);
    } else {
        block();
    }
}

NSDictionary *jqsHandleSplitPairRequest(NSDictionary *request, NSString **errorOut) {
    NSString *top = [request[@"top"] isKindOfClass:NSString.class] ? request[@"top"] : nil;
    NSString *bottom = [request[@"bottom"] isKindOfClass:NSString.class] ? request[@"bottom"] : nil;
    if (!top.length || !bottom.length || [top isEqualToString:bottom]) {
        return nil;
    }
    __block BOOL isNew = NO;
    id newValue = request[@"new"];
    if ([newValue respondsToSelector:@selector(boolValue)] && [newValue boolValue]) {
        jqsRunOnMainSync(^{
            if (jqsSplitTopBundleId) {
                jqsTeardownSplitKeeping([NSSet setWithObjects:top, bottom, nil]);
            }
        });
        isNew = YES;
    }
    JQSHostLayout host = jqsCurrentGeometry();
    for (NSString *bundleId in @[top, bottom]) {
        __block BOOL hasWindow = NO;
        jqsRunOnMainSync(^{
            hasWindow = jqsItemsByBundle[bundleId] && [jqsItemsByBundle[bundleId] window] != nil;
        });
        if (hasWindow) {
            continue;
        }
        __block BOOL launched = NO;
        jqsRunOnMainSync(^{
            launched = jqsAppIsForeground(bundleId);
            if (launched) {
                jqsSplitLaunchActive = YES;
                if (!jqsSplitLaunching) {
                    jqsSplitLaunching = [NSMutableSet set];
                }
                [jqsSplitLaunching addObject:bundleId];
            }
        });
        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
        __block NSString *error = nil;
        double centerX = host.fields[6] * 0.5;
        double centerY = host.fields[7] * 0.5;
        dispatch_async(dispatch_get_main_queue(), ^{
            jqsOpenFloatWindow(CGPointMake(centerX, centerY), bundleId, ^(NSString *result) {
                error = result;
                dispatch_semaphore_signal(semaphore);
            });
        });
        if (dispatch_semaphore_wait(semaphore,
                                    dispatch_time(DISPATCH_TIME_NOW, 8000000000)) != 0) {
            error = @"打开超时";
        }
        if (launched) {
            jqsRunOnMainSync(^{
                jqsSplitLaunchActive = NO;
                [jqsSplitLaunching removeObject:bundleId];
                _JQS573996df *item = jqsItemsByBundle[bundleId];
                item.window.hidden = YES;
            });
        }
        if (errorOut && error) {
            *errorOut = error;
        }
        if (error) {
            return nil;
        }
    }
    __block NSString *result = nil;
    jqsRunOnMainSync(^{
        result = isNew ? jqsCreateSplitPair(top, bottom) : jqsStartSplit(top, bottom);
    });
    if (!result) {
        return @{@"split": @YES};
    }
    if (errorOut) {
        *errorOut = result;
    }
    return nil;
}

void jqsEmptyBlock(void) {
}

void jqsRetrySplitTap(id controller, NSString *identifier, SEL selector,
                     __weak _JQS573996df *weakItem, int *count, id *retryBlock) {
    _JQS573996df *item = weakItem;
    Class cls = NSClassFromString(jqsSBMainWorkspaceName());
    id shared = [cls respondsToSelector:@selector(sharedInstance)]
                    ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance)) : nil;
    id resolved = jqsValueForKeySafe(shared, @"keyboardFocusController");
    if (!resolved) {
        resolved = controller;
    }
    id scene = jqsValueForKeySafe(resolved, @"sceneWithFocusIncludingSpringBoard");
    NSString *sceneId = [scene respondsToSelector:@selector(identifier)]
                            ? [scene identifier]
                            : [scene description];
    if ((!identifier.length || ![sceneId isEqualToString:identifier]) && *count < 6 && item &&
        item.scene && item.splitRole == jqsFocusedSplitRole && !jqsSplitGestureArmed) {
        (*count)++;
        @try {
            if ([resolved respondsToSelector:selector]) {
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(resolved, selector, item.scene,
                                                               @"hxs-split-tap-retry", ^{
                                                               });
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250000000),
                           dispatch_get_main_queue(), *retryBlock);
        } @catch (NSException *exception) {
            *retryBlock = nil;
        }
    } else {
        *retryBlock = nil;
    }
}

void jqsNoopBlock(void) {
}

NSComparisonResult jqsCompareItemsByRaised(_JQS573996df *a, _JQS573996df *b) {
    BOOL aRaised = jqsItemIsLocked(a);
    BOOL bRaised = jqsItemIsLocked(b);
    if (aRaised == bRaised) {
        if (a.raisedAt < b.raisedAt) {
            return NSOrderedAscending;
        }
        return b.raisedAt < a.raisedAt ? NSOrderedDescending : NSOrderedSame;
    }
    return aRaised ? NSOrderedDescending : NSOrderedAscending;
}

UIView *jqsCachedSceneHost(UIView *sceneView) {
    if (!sceneView) {
        return nil;
    }
    UIView *host = [jqsSceneHostMap objectForKey:sceneView];
    if (!host || ![host isDescendantOfView:sceneView]) {
        return nil;
    }
    return host;
}

NSString *jqsRemoteKeyboardsClassName(void) {
    static const unsigned char cipher[] = {131, 8, 151, 13, 133, 12, 141, 23, 129,
                                           46, 131, 30, 138, 6, 139, 25, 136, 30};
    return jqsDecodeString(cipher, 18, -0x7f, -0x24);
}

double jqsRefreshKeyboardHeight(void) {
    _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
    int pid = [[item.app processState] pid];
    double height = 0;
    if (pid > 0) {
        if (pid != jqsKeyboardReportedPid) {
            if (jqsKeyboardHeightToken >= 0) {
                notify_cancel(jqsKeyboardHeightToken);
            }
            jqsKeyboardHeightToken = -1;
            NSString *name = [NSString stringWithFormat:@"com.zer0.gracesplit.kbheight.%d", pid];
            notify_register_check(name.UTF8String, &jqsKeyboardHeightToken);
            jqsKeyboardReportedPid = pid;
        }
        uint64_t state = 0;
        if (jqsKeyboardHeightToken >= 0 && notify_get_state(jqsKeyboardHeightToken, &state) == 0) {
            jqsKeyboardReportedWidth = (double)((state >> 16) & 0xffff);
            jqsKeyboardReportedExtra = (double)((state >> 32) & 0xffff);
            jqsKeyboardExtA = (state >> 48) & 1;
            jqsKeyboardReportedA = (state >> 49) & 1;
            jqsKeyboardReportedB = (state >> 51) & 1;
            if (jqsKeyboardGlobeToken < 0 &&
                (notify_register_check("com.zer0.gracesplit.kbextglobe", &jqsKeyboardGlobeToken),
                 jqsKeyboardGlobeToken < 0)) {
                jqsKeyboardExtGlobe = NO;
            } else {
                uint64_t globe = 0;
                notify_get_state(jqsKeyboardGlobeToken, &globe);
                jqsKeyboardExtGlobe = globe & 1;
            }
            if (state != jqsKeyboardReportedState) {
                jqsKeyboardReportedState = state;
            }
            height = (double)(state & 0xffff);
        }
    }
    return height;
}

BOOL jqsKeyboardHeight(double *height) {
    Class cls = NSClassFromString(jqsRemoteKeyboardsClassName());
    id keyboards = nil;
    if ([cls respondsToSelector:@selector(sharedRemoteKeyboards)]) {
        keyboards = [cls performSelector:@selector(sharedRemoteKeyboards)];
    }
    @try {
        if (![[keyboards valueForKey:@"keyboardVisible"] boolValue]) {
            if (CACurrentMediaTime() - jqsKeyboardShownAt > 0.6) {
                return NO;
            }
            double reported = jqsRefreshKeyboardHeight();
            if (!height) {
                return reported >= 40.0;
            }
            if (reported < 40.0) {
                return reported >= 40.0;
            }
            *height = reported;
            return YES;
        }
        id frameValue = [keyboards valueForKey:@"keyboardFrameIncludingRemoteIAV"];
        id positionValue = [keyboards valueForKey:@"keyboardPosition"];
        double frameHeight = 0;
        if ([frameValue isKindOfClass:NSValue.class]) {
            frameHeight = [frameValue CGRectValue].size.height;
        }
        double positionHeight = 0;
        if ([positionValue isKindOfClass:NSValue.class]) {
            positionHeight = [positionValue CGRectValue].size.height;
        }
        double result = jqsRefreshKeyboardHeight();
        if (result < 150.0) {
            _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
            double saved = [jqsKeyboardHeights[item.bundleId] doubleValue];
            if (saved > 100.0) {
                result = saved;
            } else {
                result = frameHeight;
                if (frameHeight <= positionHeight + 10.0) {
                    result = positionHeight + 60.0;
                    if (positionHeight <= 40.0) {
                        result = 0;
                    }
                }
            }
        }
        if (height) {
            *height = result <= 40.0 ? 340.0 : result;
        }
        return YES;
    } @catch (NSException *exception) {
    }
    return NO;
}

UIView *jqsFindSceneHost(UIView *sceneView) {
    UIView *host = jqsCachedSceneHost(sceneView);
    if (host) {
        return host;
    }
    if (!jqsSceneHostClass) {
        jqsSceneHostClass = NSClassFromString(jqsKeyboardHostClassName());
    }
    if (!sceneView || !jqsSceneHostClass) {
        return nil;
    }
    NSMutableArray *queue = [NSMutableArray arrayWithObject:sceneView];
    for (NSUInteger i = 0; i < queue.count; i++) {
        UIView *view = queue[i];
        if ([view class] == jqsSceneHostClass) {
            if (!jqsSceneHostMap) {
                jqsSceneHostMap = [NSMapTable weakToWeakObjectsMapTable];
            }
            [jqsSceneHostMap setObject:view forKey:sceneView];
            return view;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

CGAffineTransform jqsNormalizedTransform(UIView *view) {
    CGAffineTransform transform = view.transform;
    double length = hypot(transform.a, transform.b);
    if (length >= 0.01) {
        return CGAffineTransformMake(round(transform.a / length), round(transform.b / length),
                                     round(transform.c / length), round(transform.d / length), 0, 0);
    }
    return CGAffineTransformIdentity;
}

CGRect jqsKeyboardHostFrame(double height, UIView *host, CGAffineTransform transform) {
    CGRect bounds = host.bounds;
    CGRect rect = CGRectApplyAffineTransform(
        CGRectMake(-bounds.size.width * 0.5, -bounds.size.height * 0.5,
                   bounds.size.width, bounds.size.height),
        transform);
    rect = CGRectOffset(rect, host.center.x, host.center.y);
    if (jqsKeyboardReportedWidth > 100.0 &&
        fabs(jqsKeyboardReportedWidth - rect.size.width) > 20.0) {
        double delta = MIN(jqsKeyboardReportedExtra, rect.size.width - jqsKeyboardReportedWidth);
        if (jqsKeyboardReportedWidth > rect.size.width) {
            delta = 0;
        }
        rect.origin.x += delta;
        rect.size.width = jqsKeyboardReportedWidth;
    }
    double resultHeight = MIN(height, rect.size.height);
    return CGRectMake(rect.origin.x, CGRectGetMaxY(rect) - resultHeight,
                      rect.size.width, resultHeight);
}

CGRect jqsSplitFrameRect(double width, double height, NSInteger role) {
    CGSize screen = jqsFixedSize();
    BOOL landscape = (NSUInteger)(jqsOrientation - 3) < 2;
    double availW = landscape ? screen.height : screen.width;
    double availH = landscape ? screen.width : screen.height;
    NSInteger index = jqsSplitSlotIndex(role);
    CGRect saved = jqsSplitSavedFrames[index];
    double top = width > 600.0 ? 34.0 : 8.0;
    double x, y;
    if (jqsSplitDocked[jqsSplitSlotIndex(role)] == YES && !jqsSplitDragging) {
        double scale = MIN(availW / width, (availH - top) / height);
        width *= scale;
        height *= scale;
        x = availW * 0.5 - width * 0.5;
        y = availH - height;
    } else if (!CGRectIsNull(saved)) {
        double stamp = jqsSplitFrameStamps[jqsSplitSlotIndex(role)];
        double baseWidth = stamp > 1.0 ? stamp : width;
        double scale = MIN(MIN(saved.size.width / baseWidth, availW / width),
                           (availH - top) / height);
        width *= scale;
        height *= scale;
        x = saved.origin.x;
        y = CGRectGetMaxY(saved) - height;
    } else {
        CGRect frame = jqsDefaultSplitFrame(width, height, role);
        x = frame.origin.x;
        y = frame.origin.y;
        width = frame.size.width;
        height = frame.size.height;
    }
    x = MIN(MAX(x, 0.0), availW - width);
    y = MIN(MAX(y, top), availH - height);
    return CGRectMake(x, y, width, height);
}

void jqsLayoutKeyboardWindow(CGRect frame) {
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
        !isfinite(frame.size.width) || !isfinite(frame.size.height) ||
        frame.size.width < 1.0) {
        return;
    }
    jqsEnsureKeyboardWindow();
    double top = jqsKeyboardToolbar ? 34.0 : 14.0;
    jqsSplitFrame = frame;
    CGRect expanded = CGRectMake(frame.origin.x - 14.0, frame.origin.y - top,
                                 frame.size.width + 28.0, frame.size.height + top + 14.0);
    CGRect placed = jqsConvertRectToWindow(
        CGRectApplyAffineTransform(expanded, jqsOrientationTransform(jqsOrientation)), jqsKeyboardWindow);
    jqsKeyboardWindow.bounds = CGRectMake(0, 0, expanded.size.width, expanded.size.height);
    jqsKeyboardWindow.center = CGPointMake(CGRectGetMidX(placed), CGRectGetMidY(placed));
    jqsKeyboardRoot.transform = CGAffineTransformIdentity;
    jqsKeyboardRoot.bounds = CGRectMake(0, 0, expanded.size.width, expanded.size.height);
    jqsKeyboardRoot.center = CGPointMake(expanded.size.width * 0.5, expanded.size.height * 0.5);
    jqsKeyboardRoot.transform = jqsOrientationTransform(jqsOrientation);
    CGPoint corners[4] = {
        CGPointMake(14.0, top),
        CGPointMake(frame.size.width + 14.0, top),
        CGPointMake(frame.size.width + 14.0, frame.size.height + top),
        CGPointMake(14.0, frame.size.height + top),
    };
    for (NSInteger i = 0; i < 4; i++) {
        UIView *view = [jqsKeyboardRoot viewWithTag:i + 10];
        double dx = (i == 0 || i == 3) ? 6.0 : -6.0;
        double dy = i < 2 ? 6.0 : -6.0;
        view.center = CGPointMake(corners[i].x + dx, corners[i].y + dy);
    }
    double top2 = jqsKeyboardToolbar ? 34.0 : 14.0;
    [jqsKeyboardRoot viewWithTag:4].frame =
        CGRectMake(14.0, top - top2, frame.size.width, top2 + 8.0);
    [jqsKeyboardRoot viewWithTag:3].center =
        CGPointMake(frame.size.width * 0.5 + 14.0, jqsKeyboardToolbar ? top - 17.0 : top + 7.0);
    double scale = jqsKeyboardScale;
    double buttonWidth = scale * 44.0;
    double buttonHeight = scale * 45.0;
    for (NSInteger i = 3; i >= 1; i--) {
        UIView *view = [jqsKeyboardRoot viewWithTag:23 - i];
        if (jqsKeyboardExtA == YES && !jqsKeyboardReportedA) {
            view.hidden = (i == 2 && jqsKeyboardReportedB);
        } else {
            view.hidden = YES;
        }
        double x = i == 3 ? 14.0 : frame.size.width + 14.0 - (double)i * buttonWidth;
        view.frame = CGRectMake(x, top, buttonWidth, buttonHeight);
    }
    UIView *view = [jqsKeyboardRoot viewWithTag:24];
    view.hidden = !(jqsKeyboardExtA && jqsKeyboardReportedA);
    view.frame = CGRectMake(frame.size.width + 14.0 - buttonWidth, top,
                            buttonWidth, buttonHeight);
    view = [jqsKeyboardRoot viewWithTag:25];
    view.hidden = !jqsKeyboardExtGlobe;
    view.frame = CGRectMake(scale * 50.0 + 14.0, top, scale * 42.0, scale * 52.0);
    for (NSInteger i = 0; i < 2; i++) {
        view = [jqsKeyboardRoot viewWithTag:5 + i];
        view.hidden = !jqsKeyboardToolbar;
        view.center = CGPointMake(i == 0 ? 44.0 : frame.size.width + 14.0 - 30.0, top - 17.0);
    }
    if (jqsKeyboardLayoutDirty && jqsKeyboardWindow.alpha > 0) {
        jqsKeyboardWindow.alpha = 0;
    }
    jqsKeyboardWindow.hidden = NO;
}

void jqsShowKeyboardWindowBlock(void) {
    jqsKeyboardWindow.alpha = 1.0;
}

void jqsRelayoutItem(__weak _JQS573996df *weakItem) {
    _JQS573996df *item = weakItem;
    if (item) {
        jqsLayoutKeyboardHost(item);
    }
}

void jqsKeyboardButtonAction(NSInteger code, BOOL openSettings, BOOL ignore) {
    jqsHideKbModeList();
    if (openSettings) {
        NSURL *url = [NSURL URLWithString:@"prefs:root=General&path=Keyboard"];
        [UIApplication.sharedApplication openURL:url options:@{}
                              completionHandler:^(BOOL success) {
                                  if (!success) {
                                      [UIApplication.sharedApplication openURL:url];
                                  }
                              }];
    } else if (!ignore) {
        jqsSendKeyboardAction(code);
    }
}

void jqsRemoveViewBlock(__weak UIView *weakView) {
    [weakView removeFromSuperview];
}

void jqsHandleLayoutState(id layoutState) {
    id layout = layoutState ? jqsExtractWebClipId(layoutState)
                            : jqsExtractWebClipId([jqsSceneManager() currentLayoutState]);
    if (!layout) {
        return;
    }
    NSString *key = jqsSplitPairKeyForClipId(layout);
    if (!key) {
        return;
    }
    NSString *pair = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId) ?: @"";
    if (![key isEqualToString:pair]) {
        if (!jqsOpeningSplitPair &&
            (![jqsHandledLayoutKey isEqualToString:key] || CACurrentMediaTime() - jqsHandledLayoutAt >= 8.0)) {
            if ([key isEqualToString:jqsLastSplitPairKey]) {
                if (jqsIsSwitcherVisible() && !jqsSwitcherTransitioning()) {
                    return;
                }
                jqsLastSplitPairKey = nil;
            }
            jqsHandledLayoutKey = key;
            jqsHandledLayoutAt = CACurrentMediaTime();
            jqsSetPendingSplitPair(key);
            id group = jqsSavedSplitGroup(key);
            if (!group) {
                NSArray *parts = [key componentsSeparatedByString:@"|"];
                dispatch_async(dispatch_get_global_queue(0x19, 0), ^{
                    NSDictionary *request = @{@"top": parts[0], @"bottom": parts[1], @"new": @YES};
                    NSString *error = nil;
                    jqsHandleSplitPairRequest(request, &error);
                    if (error) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            jqsShowToast(error, 0, 2);
                        });
                    }
                });
            } else {
                jqsOpenSplitPair(group);
            }
        }
    } else if (!jqsSplitHostActive) {
        if (![jqsPendingSplitPair() isEqualToString:key]) {
            jqsSetPendingSplitPair(key);
        }
    }
}

void jqsShelveSplitItem(_JQS573996df *item) {
    id shot = jqsSnapshotItem(item);
    item.splitShot = shot ?: item.splitShot;
    NSString *identifier = [item.scene identifier];
    if (identifier) {
        [jqsSceneOrientations removeObjectForKey:identifier];
        [jqsSceneSettingsValues removeObjectForKey:identifier];
        UIEdgeInsets insets = UIEdgeInsetsZero;
        double statusBar = 0;
        UIEdgeInsets periphery = UIEdgeInsetsZero;
        if (jqsScreenInsets(&insets, &statusBar, &periphery)) {
            CGSize screen = jqsFixedSize();
            NSArray *values = @[
                [NSValue valueWithCGRect:CGRectMake(0, 0, screen.width, screen.height)],
                [NSValue valueWithUIEdgeInsets:insets],
                @0,
                @(statusBar),
                [NSValue valueWithUIEdgeInsets:periphery],
            ];
            id scene = item.scene;
            void (^apply)(id) = ^(id settings) {
                jqsApplySceneValues(settings, values);
            };
            @try {
                id windowScene = [jqsSceneManager() windowScene];
                static const unsigned char cipherA[] = {241, 168, 113, 91, 1, 231, 206, 134, 120,
                                                       42, 10, 248, 174, 179, 86, 48, 9, 194,
                                                       182, 98, 116, 58, 226, 218, 131};
                SEL synchronizedSelector =
                    NSSelectorFromString(jqsDecodeString(cipherA, 25, '-', 0xae));
                static const unsigned char cipherB[] = {201, 196, 252, 46, 56, 84, 73, 106, 134,
                                                       176, 175, 201, 200, 16, 50, 32, 79, 43};
                SEL fenceSelector = NSSelectorFromString(jqsDecodeString(cipherB, 18, -0x19, 0xba));
                static const unsigned char cipherC[] = {192, 188, 135, 155, 101, 77, 108, 51, 25,
                                                       240, 242, 220, 174, 147, 205, 121, 76, 72,
                                                       59, 62, 243, 249, 193, 181, 180, 128,
                                                       98, 77, 87, 19, 8, 16, 225, 201, 187,
                                                       174, 203};
                SEL updateSelector = NSSelectorFromString(jqsDecodeString(cipherC, 37, 0x17, 0xb5));
                id fence = [windowScene respondsToSelector:synchronizedSelector]
                               ? ((id (*)(id, SEL))objc_msgSend)(windowScene, synchronizedSelector)
                               : nil;
                static const unsigned char cipherD[] = {236, 157, 174, 122, 85, 44, 50, 21, 240,
                                                       216, 174, 141, 147, 75, 80, 43, 7, 225,
                                                       203, 200, 180, 158, 120, 79, 53, 53,
                                                       24, 252, 238, 167, 141, 138, 124, 76, 59};
                Class contextClass =
                    NSClassFromString(jqsDecodeString(cipherD, 35, 0x1b, 0xb9));
                if (!contextClass) {
                    static const unsigned char cipherE[] = {21, 234, 174, 1, 196, 153, 63, 195, 175,
                                                           34, 196, 148, 60, 205, 141, 39, 204,
                                                           150, 14, 205, 153, 56, 196, 142, 63};
                    contextClass = NSClassFromString(jqsDecodeString(cipherE, 25, 'U', 0x53));
                }
                static const unsigned char cipherF[] = {30, 249, 205, 163, 157, 102, 68, 56, 29,
                                                       253, 247, 186, 152, 99, 93, 33, 14};
                SEL contextSelector =
                    NSSelectorFromString(jqsDecodeString(cipherF, 17, '!', 0x6a));
                id context = [contextClass respondsToSelector:contextSelector]
                                 ? ((id (*)(id, SEL))objc_msgSend)(contextClass, contextSelector)
                                 : nil;
                id settings = [[scene settings] mutableCopy];
                if (!fence || !settings || ![context respondsToSelector:fenceSelector] ||
                    ![scene respondsToSelector:updateSelector]) {
                    [scene updateSettingsWithBlock:apply];
                } else {
                    apply(settings);
                    ((void (*)(id, SEL, id))objc_msgSend)(context, fenceSelector, fence);
                    ((void (*)(id, SEL, id, id))objc_msgSend)(scene, updateSelector, settings, context);
                }
            } @catch (NSException *exception) {
            }
        }
    }
    jqsRecordFloatPid(item.bundleId, 0);
    [item.sceneView removeFromSuperview];
    jqsInvalidateSceneView(item.sceneView);
    item.sceneView = nil;
    item.splitAway = YES;
    jqsClearVisibleItemContainers();
}

void jqsApplySettingsBlock(id settings) {
    jqsApplyInterfaceStyle(settings);
}

void jqsFadeOutRemoveView(UIView *view) {
    [UIView animateWithDuration:0.2
                     animations:^{
                         view.alpha = 0;
                     }
                     completion:^(BOOL finished) {
                         [view removeFromSuperview];
                     }];
}

void jqsThunkBlock(void) {
    jqsLayoutSplitWindows();
}

void jqsCheckSplitRole(__weak _JQS573996df *weakItem) {
    _JQS573996df *item = weakItem;
    if (item.splitRole != 0 && jqsSplitMiniRole != item.splitRole) {
        jqsSetSplitCover(item, NO);
    }
}

void jqsFadeShrinkView80(UIView *view) {
    view.alpha = 0;
    view.transform = CGAffineTransformMakeScale(0.8, 0.8);
}

void jqsHideResetView(UIView *view, BOOL finished) {
    (void)finished;
    view.hidden = YES;
    view.transform = CGAffineTransformIdentity;
}

void jqsShowView(UIView *view) {
    view.alpha = 1.0;
}

void jqsShowResetView(UIView *view) {
    view.alpha = 1.0;
    view.transform = CGAffineTransformIdentity;
}

void jqsCloseSplitMenuIfCurrent(__weak _JQS573996df *weakItem, NSInteger seq) {
    _JQS573996df *item = weakItem;
    if (item && [item.splitMenu.accessibilityValue integerValue] == seq) {
        jqsSetSplitMenuMode(item, NO);
    }
}

NSString *jqsSwitcherClassName(void) {
    static const unsigned char cipher[] = {48, 28, 31, 56, 58, 35, 33, 19, 76, 95,
                                           69, 79, 79, 71, 111, 95, 118, 125, 125, 113,
                                           141, 159, 184, 145, 133, 135, 134, 185, 165};
    return jqsDecodeString(cipher, 29, -5, 99);
}

BOOL jqsShouldBeginBottomEdgePan(id self, SEL _cmd, id gesture) {
    UIView *view = [gesture view];
    if (view) {
        CGPoint point = [gesture locationInView:view];
        point = [view convertPoint:point
               toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
        if (jqsPointInSplitHandle(point)) {
            return NO;
        }
    }
    return ((BOOL (*)(id, SEL, id))jqsOrigShouldBeginBottomEdgePan)(self, _cmd, gesture);
}

NSString *jqsHomeGestureClassName(void) {
    static const unsigned char cipher[] = {204, 106, 249, 85, 174, 41, 146, 59, 148, 4,
                                           140, 240, 110, 199, 106, 207, 91, 219, 41, 175,
                                           33, 145, 10, 138, 30, 102, 224, 119, 233};
    return jqsDecodeString(cipher, 29, -0x77, 0x9f);
}


void jqsSwitcherPanBegan(id self, SEL _cmd, id gesture) {
    jqsSwitcherPanning = YES;
    jqsSwitcherPanBeganAt = CACurrentMediaTime();
    jqsSwitcherPanActive = YES;
    if (jqsSwitcherPanState == 2 && !jqsSplitCardBundleId) {
        jqsHideIslandCard();
    }
    if (jqsSwitcherPanState != 0) {
        jqsShowSwitcherHint(nil);
    }
    jqsSwitcherPanState = 0;
    jqsSwitcherBundleId = nil;
    NSString *bundleId = jqsForegroundBundleId();
    if (jqsIsSwitcherVisible()) {
        NSDictionary *containers = jqsValueForKeySafe(jqsSwitcherController, @"visibleItemContainers");
        if (![containers isKindOfClass:NSDictionary.class]) {
            bundleId = nil;
        } else {
            double screenWidth = CGRectGetWidth(UIScreen.mainScreen.bounds);
            double best = DBL_MAX;
            bundleId = nil;
            for (id key in containers) {
                UIView *view = containers[key];
                if (![view isKindOfClass:UIView.class] || !view.window) {
                    continue;
                }
                NSArray *items = jqsValueForKeySafe(key, @"allItems");
                if (![items isKindOfClass:NSArray.class] || items.count != 1) {
                    continue;
                }
                NSString *candidate = jqsValueForKeySafe(items.firstObject, @"bundleIdentifier");
                if (![candidate isKindOfClass:NSString.class]) {
                    continue;
                }
                CGRect rect = [view convertRect:view.bounds
                            toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
                double distance = fabs(CGRectGetMidX(rect) - screenWidth * 0.5);
                if (distance < best) {
                    best = distance;
                    bundleId = candidate;
                }
            }
        }
    }
    if ([bundleId isEqualToString:@"com.apple.webapp"]) {
        bundleId = nil;
    }
    CGPoint point = jqsGestureFixedPoint(gesture);
    if (jqsPrefEnabled == YES && jqsPrefHoldPair == YES) {
        if (bundleId && !jqsIsWebAppSplit(bundleId) && !jqsSplitCardBundleId) {
            jqsSwitcherBundleId = bundleId;
            jqsSwitcherPanX = point.x;
            jqsSwitcherPanY = point.y;
            jqsSwitcherPanStillSince = CACurrentMediaTime();
        }
    }
    ((void (*)(id, SEL, id))jqsOrigSwitcherPanBegan)(self, _cmd, gesture);
}

void jqsSwitcherPanChanged(id self, SEL _cmd, id gesture) {
    if (jqsSwitcherBundleId) {
        CGPoint point = jqsGestureFixedPoint(gesture);
        JQSHostLayout host = jqsCurrentGeometry();
        double height = host.fields[7];
        double now = CACurrentMediaTime();
        if (hypot(point.x - jqsSwitcherPanX, point.y - jqsSwitcherPanY) > 12.0) {
            jqsSwitcherPanX = point.x;
            jqsSwitcherPanY = point.y;
            jqsSwitcherPanStillSince = now;
        }
        double stillSince = jqsSwitcherPanStillSince;
        _JQS573996df *item = jqsItemsByBundle[jqsSwitcherBundleId];
        BOOL eligible;
        if ([jqsSwitcherBundleId isEqualToString:@"com.apple.webapp"]) {
            eligible = NO;
        } else if (!item) {
            eligible = YES;
        } else {
            eligible = item.splitRole != 0;
        }
        double lift = height - point.y;
        NSInteger state = jqsSwitcherPanState;
        NSInteger next;
        if (state == 1) {
            if (!(lift <= height * 0.45)) {
                next = 2;
            } else {
                next = lift >= height * 0.25 ? 1 : 0;
                if (next == state) {
                    goto done;
                }
                goto apply;
            }
        } else if (state == 0) {
            next = 2;
            if (((now - stillSince <= 0.1 || lift <= height * 0.45) &&
                 (next = 0, now - stillSince > 0.1)) && eligible) {
                next = lift <= height * 0.3 ? 0 : 1;
            }
            if (now - jqsSwitcherPanHintAt > 0.2 && jqsIsSwitcherVisible()) {
                jqsSwitcherPanHintAt = now;
            }
            if (next == state) {
                goto done;
            }
            if (next != 2) {
                goto apply;
            }
        } else {
            if (lift < height * 0.4) {
                next = lift >= height * 0.25 && eligible ? 1 : 0;
            } else {
                next = 2;
            }
            if (next == state) {
                goto done;
            }
            if (next != 2) {
                goto apply;
            }
        }
        jqsSwitcherPanState = next;
        jqsHaptic(YES);
        jqsShowSwitcherHint(@"松手保留，再选另一个 App");
        jqsShowSplitCardWindow(jqsAppIcon(jqsSwitcherBundleId), YES);
        goto done;
    apply:;
        BOOL wasTwo = jqsSwitcherPanState == 2;
        jqsSwitcherPanState = next;
        if (wasTwo) {
            jqsHideIslandCard();
        }
        NSString *hint = nil;
        if (next == 1) {
            jqsHaptic(NO);
            hint = @"松手变浮窗";
        }
        jqsShowSwitcherHint(hint);
    }
done:
    ((void (*)(id, SEL, id))jqsOrigSwitcherPanChanged)(self, _cmd, gesture);
}

void jqsSwitcherPanEnded(id self, SEL _cmd, id gesture) {
    jqsSwitcherPanning = NO;
    jqsCardDeckSampledAt = CACurrentMediaTime();
    NSString *bundleId = jqsSwitcherBundleId;
    NSInteger state = bundleId ? jqsSwitcherPanState : 0;
    if (state != 0) {
        _JQS573996df *item = jqsItemsByBundle[bundleId];
        if (item.splitRole != 0 && jqsSplitTopBundleId) {
            jqsSaveAndTeardownSplit();
        }
        if (state == 1 && !jqsItemsByBundle[bundleId]) {
            jqsDismissSnapshot(NO);
            NSDictionary *containers = jqsValueForKeySafe(jqsSwitcherController, @"visibleItemContainers");
            UIView *container = nil;
            if ([containers isKindOfClass:NSDictionary.class]) {
                for (id key in containers) {
                    UIView *view = containers[key];
                    if (![view isKindOfClass:UIView.class] || !view.window) {
                        continue;
                    }
                    NSArray *items = jqsValueForKeySafe(key, @"allItems");
                    if (![items isKindOfClass:NSArray.class] || items.count != 1) {
                        continue;
                    }
                    id candidate = jqsValueForKeySafe(items.firstObject, @"bundleIdentifier");
                    if ([candidate isEqual:bundleId]) {
                        container = view;
                        break;
                    }
                }
            }
            if (container) {
                if (!jqsSnapshotWindow) {
                    id scene = [jqsSceneManager() windowScene];
                    UIWindow *window = jqsWindowWithScene([_JQS0d5e4b2e class], scene);
                    window.userInteractionEnabled = NO;
                    window.backgroundColor = UIColor.clearColor;
                    window.windowLevel = UIWindowLevelStatusBar + 25.0;
                    jqsSnapshotWindow = window;
                }
                UIWindow *window = jqsSnapshotWindow;
                window.frame = UIScreen.mainScreen.bounds;
                JQSWindowLayout layout = jqsWindowGeom(window);
                CGAffineTransform transform = CGAffineTransformMake(
                    layout.fields[8], layout.fields[9], layout.fields[10],
                    layout.fields[11], layout.fields[12], layout.fields[13]);
                if (CGAffineTransformIsIdentity(transform)) {
                    UIView *pageView = jqsValueForKeySafe(container, @"_pageView");
                    UIView *source = container;
                    if ([pageView isKindOfClass:UIView.class] && pageView.window) {
                        source = pageView;
                    }
                    CGRect rect = [source convertRect:source.bounds toCoordinateSpace:window];
                    double radius = source == pageView ? jqsHostCornerRadius(container, pageView)
                                                       : jqsDisplayCornerRadius();
                    double scale = MAX(layout.fields[0], 1.0);
                    NSMutableArray *saved = [NSMutableArray array];
                    for (UIView *view = source; view; view = view.superview) {
                        if (view == container.superview) {
                            break;
                        }
                        if (view.layer.cornerRadius > 0) {
                            [saved addObject:@[view, @(view.layer.cornerRadius)]];
                        }
                    }
                    for (UIView *view in source.subviews) {
                        if (view.layer.cornerRadius > 0) {
                            [saved addObject:@[view, @(view.layer.cornerRadius)]];
                        }
                    }
                    UIView *associated = objc_getAssociatedObject(
                        container, &jqsCardMenuKey);
                    BOOL associatedHidden = associated.hidden;
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    associated.hidden = YES;
                    for (NSArray *entry in saved) {
                        ((UIView *)entry[0]).layer.cornerRadius = 0;
                    }
                    UIView *snapshot = [source snapshotViewAfterScreenUpdates:YES];
                    for (NSArray *entry in saved) {
                        ((UIView *)entry[0]).layer.cornerRadius = [entry[1] doubleValue];
                    }
                    associated.hidden = associatedHidden;
                    [CATransaction commit];
                    if (snapshot) {
                        UIView *card = [[UIView alloc] initWithFrame:rect];
                        card.tag = 1;
                        card.backgroundColor = UIColor.clearColor;
                        card.layer.shadowColor = UIColor.blackColor.CGColor;
                        card.layer.shadowRadius = 14.0;
                        card.layer.shadowOffset = CGSizeMake(0, 6.0);
                        card.layer.shadowOpacity = 0;
                        UIView *clip = [[UIView alloc] initWithFrame:card.bounds];
                        clip.tag = 5;
                        clip.autoresizingMask =
                            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                        clip.clipsToBounds = YES;
                        clip.layer.cornerCurve = kCACornerCurveContinuous;
                        clip.layer.cornerRadius = rect.size.width * radius / scale;
                        snapshot.frame = clip.bounds;
                        snapshot.autoresizingMask =
                            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                        [clip addSubview:snapshot];
                        [card addSubview:clip];
                        [window addSubview:card];
                        window.hidden = NO;
                        container.hidden = YES;
                        jqsSnapshotSource = container;
                        CGSize target = CGSizeMake(round(layout.fields[0] * jqsPrefFloatScale),
                                                   round(layout.fields[1] * jqsPrefFloatScale));
                        CGPoint origin = CGPointMake(
                            round((layout.fields[0] - target.width) * 0.5),
                            round((layout.fields[1] - target.height) * 0.5));
                        [UIView animateWithDuration:0.45
                                              delay:0
                             usingSpringWithDamping:0.9
                              initialSpringVelocity:0
                                            options:UIViewAnimationOptionBeginFromCurrentState
                                         animations:^{
                                             card.frame = CGRectMake(origin.x, origin.y,
                                                                     target.width, target.height);
                                             double corner = MAX(
                                                 round(jqsPrefFloatScale * jqsDisplayCornerRadius() * 10.0) / 10.0, 8.0);
                                             clip.layer.cornerRadius = corner;
                                         }
                                         completion:nil];
                        CABasicAnimation *shadow =
                            [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
                        shadow.fromValue = @0;
                        shadow.toValue = @0.35;
                        shadow.duration = 0.4;
                        shadow.timingFunction = [CAMediaTimingFunction
                            functionWithName:kCAMediaTimingFunctionEaseOut];
                        card.layer.shadowOpacity = 0.35f;
                        [card.layer addAnimation:shadow forKey:@"hxsShadowIn"];
                        NSInteger seq = ++jqsSnapshotSeq;
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4000000000),
                                       dispatch_get_main_queue(), ^{
                                           if (jqsSnapshotSeq == seq && jqsSnapshotSource) {
                                               jqsDismissSnapshot(YES);
                                           }
                                       });
                    }
                }
            }
        }
    }
    ((void (*)(id, SEL, id))jqsOrigSwitcherPanEnded)(self, _cmd, gesture);
    jqsSwitcherPanState = 0;
    jqsSwitcherBundleId = nil;
    jqsShowSwitcherHint(nil);
    if (state == 2) {
        jqsShowSplitCard(bundleId, YES);
    } else if (state == 1) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150000000),
                       dispatch_get_main_queue(), ^{
                           jqsLaunchSplitApp(bundleId, 60);
                       });
    }
}

BOOL jqsInMultitasking(id self, SEL _cmd, NSInteger location, CGPoint translation) {
    if (jqsSwitcherPanState == 0) {
        return ((BOOL (*)(id, SEL, NSInteger, CGPoint))jqsOrigInMultitasking)(
            self, _cmd, location, translation);
    }
    return NO;
}

id jqsEventGestureResponse(id self, SEL _cmd, id event, NSInteger *finalDestination) {
    return ((id (*)(id, SEL, id, NSInteger *))jqsOrigEventGestureEndResponse)(self, _cmd, event, finalDestination);
}

id jqsActivatingResponse(id self, SEL _cmd, NSInteger destination) {
    if (jqsSwitcherPanState != 0 && destination == 3) {
        destination = 4;
    }
    return ((id (*)(id, SEL, NSInteger))jqsOrigActivatingResponse)(self, _cmd, destination);
}

void jqsShowSwitcherHint(NSString *text) {
    if (!text) {
        UIWindow *window = jqsSwitcherHintWindow;
        [UIView animateWithDuration:0.2
                         animations:^{
                             window.alpha = 0;
                         }
                         completion:^(BOOL finished) {
                             if (window.alpha < 0.01) {
                                 window.hidden = YES;
                             }
                         }];
        return;
    }
    if (!jqsSwitcherHintWindow) {
        id scene = [jqsSceneManager() windowScene];
        UIWindow *window = jqsWindowWithScene([_JQS0d5e4b2e class], scene);
        window.userInteractionEnabled = NO;
        window.backgroundColor = UIColor.clearColor;
        window.windowLevel = UIWindowLevelStatusBar + 20.0;
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:19]];
        blur.tag = 1;
        blur.clipsToBounds = YES;
        blur.layer.cornerCurve = kCACornerCurveContinuous;
        UILabel *label = [UILabel new];
        label.tag = 2;
        label.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentCenter;
        [blur.contentView addSubview:label];
        [window addSubview:blur];
        jqsSwitcherHintWindow = window;
    }
    UIWindow *window = jqsSwitcherHintWindow;
    window.frame = UIScreen.mainScreen.bounds;
    UIVisualEffectView *blur = [window viewWithTag:1];
    UILabel *label = [window viewWithTag:2];
    label.text = text;
    CGSize size = [label sizeThatFits:CGSizeMake(320.0, 40.0)];
    JQSWindowLayout layout = jqsWindowGeom(window);
    blur.transform = CGAffineTransformIdentity;
    blur.bounds = CGRectMake(0, 0, size.width + 36.0, 40.0);
    blur.layer.cornerRadius = 20.0;
    label.frame = blur.bounds;
    double offset = MAX(90.0, layout.fields[1] * 0.16);
    double width = layout.fields[0];
    blur.center = CGPointMake(layout.fields[6] + layout.fields[4] * offset +
                                  layout.fields[2] * width * 0.5,
                              layout.fields[7] + layout.fields[5] * offset +
                                  layout.fields[3] * width * 0.5);
    blur.transform = CGAffineTransformMake(layout.fields[8], layout.fields[9],
                                           layout.fields[10], layout.fields[11],
                                           layout.fields[12], layout.fields[13]);
    if (window.hidden || window.alpha < 1.0) {
        window.hidden = NO;
        [UIView animateWithDuration:0.2
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
                             window.alpha = 1.0;
                         }
                         completion:nil];
    }
}

CGPoint jqsGestureFixedPoint(id gesture) {
    UIView *view = [gesture respondsToSelector:@selector(view)] ? [gesture view] : nil;
    if (view.window && [gesture respondsToSelector:@selector(locationInView:)]) {
        CGPoint point = [gesture locationInView:view];
        point = [view convertPoint:point
               toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
        JQSHostLayout host = jqsCurrentGeometry();
        CGAffineTransform transform = CGAffineTransformMake(
            host.fields[8], host.fields[9], host.fields[10], host.fields[11],
            host.fields[12], host.fields[13]);
        CGAffineTransform inverse = CGAffineTransformInvert(transform);
        return CGPointMake(inverse.tx + inverse.c * point.y + inverse.a * point.x,
                           inverse.ty + inverse.d * point.y + inverse.b * point.x);
    }
    return CGPointMake(-1.0, -1.0);
}

void jqsLaunchSplitApp(NSString *bundleId, NSInteger retries) {
    if (retries < 1 || !jqsSwitcherTransitioning()) {
        CGRect bounds = UIScreen.mainScreen.bounds;
        double x = CGRectGetMidX(bounds);
        double y = CGRectGetMidY(bounds);
        if (!jqsAppIsForeground(bundleId)) {
            jqsRevealFloatWindow(x, y, bundleId, 60);
        } else {
            UIApplication *app = UIApplication.sharedApplication;
            SEL selector = NSSelectorFromString(jqsHomePressSelectorName());
            if (![app respondsToSelector:selector]) {
                jqsScheduleHomePress();
            } else {
                ((void (*)(id, SEL, id))objc_msgSend)(app, selector, ^{
                });
            }
            jqsRevealFloatWindow(x, y, bundleId, 60);
        }
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50000000),
                       dispatch_get_main_queue(), ^{
                           jqsLaunchSplitApp(bundleId, retries - 1);
                       });
    }
}

void jqsDismissSnapshot(BOOL animated) {
    UIView *source = jqsSnapshotSource;
    jqsSnapshotSource = nil;
    source.hidden = NO;
    UIWindow *window = jqsSnapshotWindow;
    if (window && !window.hidden) {
        UIView *card = [window viewWithTag:1];
        void (^completion)(BOOL) = ^(BOOL finished) {
            window.hidden = YES;
            [card removeFromSuperview];
        };
        if (!animated) {
            completion(YES);
        } else {
            [UIView animateWithDuration:0.15
                             animations:^{
                                 card.alpha = 0;
                             }
                             completion:completion];
        }
    }
}
