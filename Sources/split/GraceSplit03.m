#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>


@interface NSObject (JQSPrivate)
- (id)processState;
- (int)pid;
- (BOOL)isRunning;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
+ (id)defaultWorkspace;
- (BOOL)openApplicationWithBundleID:(NSString *)bundleId;
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (void)activateApplication:(id)app;
- (NSString *)identifier;
- (id)settings;
- (NSInteger)taskState;
- (NSInteger)visibility;
- (BOOL)isForeground;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (double)statusBarHeight;
- (double)defaultStatusBarHeightForOrientation:(NSInteger)orientation;
- (CGRect)frame;
- (UIEdgeInsets)peripheryInsets;
- (void)fire:(id)sender;
@end






static void jqsShowKbModeList(NSInteger selected);

void jqsReapDeadItems(void) {
    for (_JQS573996df *item in [jqsItemsByBundle allValues]) {
        if (jqsItemsByBundle[item.bundleId] != item) {
            continue;
        }
        id processState = [item.app processState];
        int pid = (int)[processState pid];
        if (pid > 0 && jqsTouchBridgeHasBundle(item.bundleId) && pid != jqsTouchPidForBundle(item.bundleId)) {
            jqsRecordFloatPid(item.bundleId, pid);
        }
        if (![processState isRunning]) {
            if (item.splitRole == 0 || !jqsSplitTopBundleId || !jqsSplitBottomBundleId) {
                jqsCloseItem(item, NO);
            } else if (jqsSplitHostActive && !jqsSplitGestureArmed) {
                BOOL alive = jqsIsSwitcherVisible();
                NSString *key = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId);
                if (!alive) {
                    jqsSaveAndTeardownSplit();
                    id saved = jqsSavedSplitGroup(key);
                    if (saved) {
                        jqsOpenSplitPair(saved);
                    }
                } else {
                    jqsLastSplitPairKey = key;
                    jqsSaveAndTeardownSplit();
                }
            } else {
                jqsLastSplitPairKey = [NSString stringWithFormat:@"%@|%@", jqsSplitTopBundleId, jqsSplitBottomBundleId];
                jqsSaveAndTeardownSplit();
            }
        } else if (item.splitRole == 0 && jqsAppIsForeground(item.bundleId)) {
            jqsCloseItem(item, NO);
        }
    }
}

void jqsSplitTick(void) {
    UIUserInterfaceStyle style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    NSInteger styleValue = style == UIUserInterfaceStyleDark ? 2 : 1;
    if (styleValue != jqsKeyboardStyleValue) {
        BOOL hadStyle = jqsKeyboardStyleValue >= 0;
        jqsKeyboardStyleValue = styleValue;
        if (hadStyle) {
            NSMutableArray *scenes = [NSMutableArray array];
            for (_JQS573996df *item in [jqsItemsByBundle allValues]) {
                if (item.scene) {
                    [scenes addObject:item.scene];
                }
            }
            for (NSInteger role = 1; role < 3; role++) {
                _JQS573996df *item = jqsSplitItem(role);
                if (item.splitCover) {
                    jqsSetSplitCover(item, YES);
                }
            }
            for (id scene in scenes) {
                if ([scene respondsToSelector:@selector(updateSettingsWithBlock:)]) {
                    @try {
                        [scene updateSettingsWithBlock:^(id settings) {
                            jqsApplyInterfaceStyle(settings);
                        }];
                    } @catch (NSException *exception) {
                    }
                }
            }
        }
    }
    double now = CACurrentMediaTime();
    if (now - jqsSplitTickAt < 0.04) {
        goto layoutItems;
    }
    jqsSplitTickAt = now;
    jqsHandleLayoutState(nil);
    if (!jqsSplitTopBundleId) {
        goto layoutItems;
    }
    {
        NSString *key = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId);
        NSString *saved = jqsSplitClipIdForPair(key);
        BOOL splitAlive = NO;
        if (!saved) {
            // 0.8.2：不再创建主屏幕「A | B」webclip 之后，这一支以前会把 jqsSplitHostActive
            // 强行置 NO，于是下面「1.5 秒没宿主就收掉」的逻辑会在一两秒后把分屏自动拆掉
            //（表现：上下分屏过一会儿自己退出了）。没有剪辑时直接跳过这套判断，
            // 保持 jqsSyncSplitWebClip 里标好的“已同步/存活”。
        } else if ([jqsForegroundWebClipId() isEqualToString:saved]) {
            splitAlive = YES;
            if (!jqsSplitHostActive) {
                jqsSplitHostSynced = YES;
                jqsSplitHostActive = YES;
                jqsPendingSplitPairId = nil;
                jqsHostRecoveryEstablished();
            }
        } else if (jqsSplitHostActive) {
            jqsSplitHostActive = NO;
        }
        jqsUpdateStatusBarVisibility(NO);
        BOOL flagA = jqsSwitcherTransitioning();
        BOOL flagB = jqsIsSwitcherVisible();
        BOOL flagC = jqsRetrySplitHostLaunch() || jqsPendingSplitPair();
        BOOL anyAway = NO;
        for (NSInteger role = 1; role < 3; role++) {
            _JQS573996df *item = jqsSplitItem(role);
            if (!item) {
                continue;
            }
            if (![[item.app processState] isRunning]) {
                continue;
            }
            BOOL known = jqsAppIsForeground(item.bundleId);
            if (!known) {
                if (jqsSplitAwaySince[role] == 0) {
                    jqsSplitAwaySince[role] = now;
                }
            } else {
                jqsSplitAwaySince[role] = 0;
                if (!item.splitAway && !flagC) {
                    if (!jqsSplitGestureArmed && jqsSplitTopBundleId) {
                        jqsSplitGestureArmed = YES;
                        jqsSetSplitWindowsVisible(NO);
                    }
                    jqsShelveSplitItem(item);
                    goto nextRole;
                }
            }
            if ((!known && item.splitAway) && !flagA && now - jqsSplitAwaySince[role] > 0.5 &&
                now - jqsDeletedItemAt > 1.0) {
                item.splitAway = NO;
                jqsRecordFloatPid(item.bundleId, (int)[[item.app processState] pid]);
                item.orientation = 1;
                jqsApplyOrientation(item);
                jqsUpdateSceneSettings(item);
                item.sceneView = jqsMakeSceneView(item);
                if (item.clip && item.sceneView) {
                    [item.clip insertSubview:item.sceneView atIndex:0];
                }
                if (item.splitCover) {
                    item.sceneView.hidden = YES;
                }
                if (item.clip && item.splitShot && !item.splitCover) {
                    UIImageView *shot = [[UIImageView alloc] initWithImage:item.splitShot];
                    shot.userInteractionEnabled = NO;
                    shot.frame = CGRectMake(0, 0, item.splitShot.size.width, item.splitShot.size.height);
                    [item.clip insertSubview:shot aboveSubview:item.sceneView];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000), dispatch_get_main_queue(), ^{
                        [UIView animateWithDuration:0.2 animations:^{
                            shot.alpha = 0;
                        } completion:^(BOOL finished) {
                            [shot removeFromSuperview];
                        }];
                    });
                }
                if (jqsSplitGestureArmed) {
                    jqsClearVisibleItemContainers();
                } else {
                    jqsLayoutSplitItem(item);
                }
            }
        nextRole:
            anyAway = anyAway || item.splitAway;
            if (!jqsSplitGestureArmed && !item.splitAway) {
                jqsClearSceneBackground(item);
            }
        }
if (!jqsSplitHostActive && !anyAway && !flagA) {
            if (flagC || jqsOpeningSplitPair || flagB || jqsSplitCardBundleId) {
                jqsSplitAwayAt = 0;
            } else if (jqsSplitAwayAt == 0) {
                jqsSplitAwayAt = now;
            } else if (now - jqsSplitAwayAt > 1.5) {
                jqsSplitAwayAt = 0;
                jqsSaveAndTeardownSplit();
                goto layoutItems;
            }
        } else {
            jqsSplitAwayAt = 0;
        }
        {
            Class keyboardClass = NSClassFromString(jqsRemoteKeyboardsClassName());
            id keyboards = nil;
            if ([keyboardClass respondsToSelector:@selector(sharedRemoteKeyboards)]) {
                keyboards = [keyboardClass performSelector:@selector(sharedRemoteKeyboards)];
            }
            NSString *focused = nil;
            @try {
                focused = [[keyboards valueForKey:@"focusedSceneIdentityStringOrIdentifier"] description];
            } @catch (NSException *exception) {
                focused = nil;
            }
            for (NSInteger role = 1; role < 3; role++) {
                _JQS573996df *item = jqsSplitItem(role);
                NSString *identifier = [item.scene identifier];
                if (focused.length && identifier.length && [focused containsString:identifier] &&
                    jqsFocusedSplitRole != role) {
                    if (jqsFocusedSplitRole >= 1 && jqsFocusedSplitRole == jqsKeyboardClaimRole &&
                        role != jqsKeyboardClaimRole) {
                        UIView *claimHost = jqsFindSceneHost(jqsSplitItem(jqsKeyboardClaimRole).sceneView);
                        BOOL claimLive = claimHost && claimHost.window && !claimHost.hidden &&
                                         claimHost.bounds.size.width > 1.0 &&
                                         claimHost.bounds.size.height > 1.0;
                        BOOL kbVisible = jqsKeyboardHeight(NULL);
                        if (claimLive && kbVisible) {
                            jqsKeyboardClaimAt = now;
                        }
                        if (now - jqsKeyboardClaimAt < 2.0 && (claimLive || kbVisible)) {
                            continue;
                        }
                    }
                    jqsKeyboardLayoutDirty = YES;
                    jqsFocusedSplitRole = role;
                    jqsUpdateWindowLevels();
                    for (NSInteger other = 1; other < 3; other++) {
                        _JQS573996df *otherItem = jqsSplitItem(other);
                        if (otherItem.splitMenu) {
                            jqsLayoutSplitMenu(otherItem, otherItem.splitMenu.bounds.size.width, otherItem.splitMenu.bounds.size.height);
                        }
                    }
                }
            }
        }
        jqsPublishKeyboardOrientation();
        if (jqsSplitGestureArmed) {
            jqsPublishKeyboardRadius(0);
        }
        jqsPublishCompactKeyboardState(YES);
        double kbHeight = 0;
        BOOL kbShown = NO;
        if (!jqsSplitGestureArmed) {
            UIView *focusedHost = jqsFocusedSplitRole >= 1
                ? jqsFindSceneHost(jqsSplitItem(jqsFocusedSplitRole).sceneView) : nil;
            BOOL focusedLive = focusedHost && focusedHost.window && !focusedHost.hidden &&
                               focusedHost.bounds.size.width > 1.0 &&
                               focusedHost.bounds.size.height > 1.0;
            if (!focusedLive) {
                for (NSInteger role = 1; role < 3; role++) {
                    if (role == jqsFocusedSplitRole) {
                        continue;
                    }
                    _JQS573996df *item = jqsSplitItem(role);
                    UIView *host = item.sceneView ? jqsFindSceneHost(item.sceneView) : nil;
                    if (host && host.window && !host.hidden &&
                        host.bounds.size.width > 1.0 && host.bounds.size.height > 1.0 &&
                        jqsKeyboardHeight(NULL)) {
                        jqsFocusedSplitRole = role;
                        jqsKeyboardClaimRole = role;
                        jqsKeyboardClaimAt = now;
                        jqsKeyboardLayoutDirty = YES;
                        jqsUpdateWindowLevels();
                        break;
                    }
                }
            }
        }
        if (!jqsSplitGestureArmed && jqsFocusedSplitRole >= 1 && jqsKeyboardHeight(&kbHeight)) {
            _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
            UIView *host = jqsFindSceneHost(item.sceneView);
            BOOL present = host != nil;
            if (jqsSplitEnabled != present) {
                jqsSplitEnabled = present;
                jqsKeyboardLayoutDirty = present;
                if (present) {
                    jqsEnsureKeyboardWindow();
                    kbShown = YES;
                } else {
                    jqsHideKbModeList();
                    jqsKeyboardWindow.hidden = YES;
                    kbShown = NO;
                }
                jqsKeyboardWindow.alpha = 0;
                jqsUpdateWindowLevels();
            } else {
                kbShown = present;
            }
        } else if (jqsSplitEnabled) {
            jqsSplitEnabled = NO;
            jqsKeyboardLayoutDirty = NO;
            jqsHideKbModeList();
            jqsKeyboardWindow.hidden = YES;
            jqsKeyboardWindow.alpha = 0;
            jqsUpdateWindowLevels();
        }
        uint64_t pidState = 0;
        if (jqsSplitTopBundleId && !jqsSplitGestureArmed) {
            int pid1 = (int)[[jqsSplitItem(1).app processState] pid];
            int pid2 = (int)[[jqsSplitItem(2).app processState] pid];
            pidState = ((uint64_t)(uint32_t)MAX(pid1, 0) << 32) | (uint32_t)MAX(pid2, 0);
        }
        if (jqsKbNoAvoidToken < 0) {
            notify_register_check("com.zer0.gracesplit.kbnoavoid", &jqsKbNoAvoidToken);
        }
        if (jqsKbNoAvoidToken >= 0 && pidState != jqsKbNoAvoidState) {
            jqsKbNoAvoidState = pidState;
            notify_set_state(jqsKbNoAvoidToken, pidState);
            notify_post("com.zer0.gracesplit.kbnoavoid");
        }
        double lift = 0;
        if (kbShown && jqsFocusedSplitRole == 2 && (NSUInteger)(jqsOrientation - 3) > 1) {
            NSInteger index = jqsSplitSlotIndex(2);
            CGRect rect = jqsSplitSavedFrames[index];
            UIView *host = jqsFindSceneHost(jqsSplitItem(2).sceneView);
            if (host) {
                CGAffineTransform transform = jqsNormalizedTransform(host);
                CGRect frame = jqsKeyboardHostFrame(kbHeight, host, transform);
                if (frame.size.width > 1.0) {
                    CGSize screen = jqsFixedSize();
                    double dimension = (NSUInteger)(jqsOrientation - 3) < 2 ? screen.height : screen.width;
                    kbHeight = frame.size.height * MIN(1.0, dimension / frame.size.width);
                }
            }
            if (CGRectIsNull(rect) || jqsSplitDocked[jqsSplitSlotIndex(2)]) {
                kbHeight -= 20.0;
                if (kbHeight >= 0) {
                    lift = kbHeight;
                    if (lift > 0) {
                        lift = MIN(lift, jqsSplitRectForRole(jqsSplitRatioCurrent, 2).origin.y);
                    }
                }
            }
        }
        if (fabs(lift - jqsSplitLift) > 0.5) {
            jqsSplitLift = lift;
            [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                jqsLayoutSplitWindows();
            } completion:nil];
        }
        if (jqsSplitTopBundleId && !jqsSplitGestureArmed) {
            for (NSInteger role = 1; role < 3; role++) {
                _JQS573996df *item = jqsSplitItem(role);
                if (!item.scene || role == jqsSplitMiniRole) {
                    continue;
                }
                if (jqsSplitOrientationForItem(item) == item.orientation) {
                    NSString *identifier = [item.scene identifier];
                    NSInteger asked = jqsDeviceOrientationForItem(item);
                    if (identifier && [jqsSceneDeviceOrientations[identifier] integerValue] != asked) {
                        jqsApplyOrientation(item);
                    }
                } else {
                    jqsSetSplitCover(item, YES);
                    jqsUpdateSceneSettings(item);
                    jqsLayoutSplitItem(item);
                    __weak _JQS573996df *weakItem = item;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500000000), dispatch_get_main_queue(), ^{
                        _JQS573996df *strongItem = weakItem;
                        if (strongItem.splitRole != 0 && strongItem.splitRole != jqsSplitMiniRole) {
                            jqsSetSplitCover(strongItem, NO);
                        }
                    });
                }
            }
        }
        for (NSInteger role = 1; role < 3; role++) {
            jqsLayoutKeyboardHost(jqsSplitItem(role));
        }
        if (!jqsSplitHostSynced) {
            if (now - jqsSplitHostSyncAt > 5.0 && !jqsSplitGestureArmed && now - jqsSplitSyncAt > 30.0) {
                jqsSplitSyncAt = now;
            }
        } else {
            if (splitAlive || (!flagB && !flagA)) {
                JQSHostLayout host = jqsCurrentGeometry();
                if (host.orientation != 0 && host.orientation != jqsOrientation) {
                    if (!jqsSplitGestureArmed && jqsSplitTopBundleId) {
                        jqsSplitGestureArmed = YES;
                        jqsSetSplitWindowsVisible(NO);
                    }
                    jqsOrientation = host.orientation;
                    jqsSplitHostCheckAt = now;
                    for (NSInteger role = 1; role < 3; role++) {
                        _JQS573996df *item = jqsSplitItem(role);
                        if (item && !item.splitAway) {
                            jqsUpdateSceneSettings(item);
                        }
                    }
                    jqsClearVisibleItemContainers();
                }
            }
            BOOL stale = NO;
            if (splitAlive && !anyAway && !flagB && now - jqsSplitGestureTime > 0.7 &&
                now - jqsSplitHostCheckAt > 0.6 && !flagA) {
                stale = YES;
                jqsSplitHostSyncPending = YES;
            }
            if (!jqsSplitHostSyncPending && !jqsSplitGestureArmed && !flagB && now - jqsSplitGestureTime > 0.7) {
                goto layoutItems;
            }
            BOOL visible = NO;
            if (stale) {
                id containers = jqsValueForKeySafe(jqsSwitcherController, @"visibleItemContainers");
                UIView *pageView = nil;
                if ([containers isKindOfClass:[NSDictionary class]]) {
                    NSString *key = jqsSplitClipIdForPair(jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId)) ?: @"";
                    UIView *found = nil;
                    for (id value in [containers allValues]) {
                        if ([value isKindOfClass:[UIView class]] && [value window]) {
                            NSString *name = jqsWebClipIdFromLayout(jqsValueForKeySafe(value, @"appLayout"));
                            if ([name isEqualToString:key]) {
                                found = value;
                                break;
                            }
                        }
                    }
                    if (found) {
                        pageView = jqsValueForKeySafe(found, @"_pageView");
                    }
                }
                if (![pageView isKindOfClass:[UIView class]] || !pageView.window) {
                    visible = YES;
                } else {
                    CGRect rect = [pageView convertRect:pageView.bounds toView:nil];
                    CGSize screen = jqsFixedSize();
                    visible = screen.width * screen.height * 0.9 <= rect.size.width * rect.size.height;
                }
            }
            if (jqsSplitTopBundleId && jqsSplitGestureArmed != !visible) {
                jqsSplitGestureArmed = !visible;
                jqsSetSplitWindowsVisible(visible);
            }
        }
    }
layoutItems:
    for (_JQS573996df *item in [jqsItemsByBundle allValues]) {
        if (!item.splitAway && item.window) {
            JQSWindowLayout layout = jqsWindowGeom(item.window);
            NSInteger hostSeen = item.hostSeen;
            NSInteger orientation = jqsPickOrientation(item, layout.orientation);
            if (orientation != item.orientation || layout.orientation != hostSeen) {
                BOOL changed = orientation != item.orientation;
                item.orientation = orientation;
                if (changed) {
                    jqsApplyOrientation(item);
                }
                [UIView animateWithDuration:0.35 delay:0 options:0 animations:^{
                    jqsLayoutFloatWindow(item);
                    if (item.minimized) {
                        jqsLayoutSidebar(YES);
                    }
                } completion:nil];
            }
        }
    }
    if (jqsPanel.window && !jqsPanel.window.hidden) {
        JQSHostLayout host = jqsCurrentGeometry();
        if (host.orientation != jqsPanel.hostSeen) {
            [UIView animateWithDuration:0.35 delay:0 options:0 animations:^{
                jqsLayoutSidebar(YES);
            } completion:nil];
        }
    }
}

void jqsSetMinimized(NSString *bundleId, BOOL minimized, NSNumber *right, NSNumber *y) {
    _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
    UIWindow *window = item.window;
    if (!window || item.minimized == minimized) {
        return;
    }
    if (minimized) {
        if (item.splitRole != 0) {
            jqsTeardownSplit(NO);
        }
        if (jqsItemIsLocked(item) && jqsBridgeState(bundleId) != 1) {
            dispatch_async(dispatch_get_global_queue(25, 0), ^{
                BOOL ok = jqsPingTouchBridge(bundleId, NO);
                dispatch_async(dispatch_get_main_queue(), ^{
                    _JQS573996df *current = jqsItemsByBundle[bundleId];
                    if (ok && current && !jqsItemIsLocked(current)) {
                        jqsSetMinimized(bundleId, YES, right, y);
                    } else if (current) {
                        jqsShowUnsupportedItem(current);
                    }
                });
            });
            return;
        }
        if (jqsItemIsLocked(item)) {
            jqsShowUnsupportedItem(item);
            return;
        }
    }
    if (!item.controls.hidden) {
        jqsSetControlsVisible(item, NO);
    }
    __weak _JQS573996df *weakItem = item;
    if (!minimized) {
        double size = 0;
        CGPoint point = jqsPanelAnchorPoint(item, &size);
        item.minimized = NO;
        [window.layer removeAllAnimations];
        window.transform = CGAffineTransformIdentity;
        window.alpha = 1;
        jqsLayoutFloatWindow(item);
        window.hidden = NO;
        jqsRaiseItem(item);
        jqsRefreshPanelCells();
        jqsSetPanelExpanded(NO);
        CGPoint center = window.center;
        double scale = 0.06;
        if (size > 0 && item.content.bounds.size.width > 0) {
            scale = size / item.content.bounds.size.width;
        }
        window.transform = CGAffineTransformScale(
            CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), scale, scale);
        window.alpha = size > 0 ? 1 : 0;
        [UIView animateWithDuration:0.34 delay:0 usingSpringWithDamping:0.88
            initialSpringVelocity:0 options:0 animations:^{
            window.transform = CGAffineTransformIdentity;
            window.alpha = 1;
        } completion:nil];
    } else {
        NSUInteger count = jqsMinimizedItems().count;
        _JQS554d6b94 *bar = jqsSidebar();
        if (!right) {
            if (count == 0) {
                bar.right = item.spot.x >= 0.5;
            }
        } else {
            bar.right = right.boolValue;
            bar.y = y.doubleValue;
        }
        item.minimized = YES;
        item.shelvedAt = ++jqsShelveCounter;
        jqsRefreshPanelCells();
        CGPoint point = jqsPanelAnchorPoint(item, NULL);
        CGPoint center = window.center;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            window.transform = CGAffineTransformScale(
                CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), 0.06, 0.06);
            window.alpha = 0;
        } completion:^(BOOL finished) {
            _JQS573996df *strongItem = weakItem;
            if (strongItem.minimized && strongItem.window == window) {
                window.hidden = YES;
                window.transform = CGAffineTransformIdentity;
                window.alpha = 1;
                jqsRefreshPanelCells();
                jqsHaptic(NO);
                if (!jqsPanel.expanded) {
                    [UIView animateWithDuration:0.12 animations:^{
                        jqsSidebarFlashBar(jqsPanel);
                    }];
                }
            }
        }];
    }
}

void jqsCloseItemForBundle(NSString *bundleId) {
    _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
    if (item) {
        jqsCloseItem(item, YES);
    }
}

void jqsCloseItem(_JQS573996df *item, BOOL background) {
    jqsCloseItemEx(item, background, YES);
}

// 0.8.40：全屏切系统前台时不能在这里截图（整屏 renderInContext 要一两百毫秒，
// 正好卡在用户点下去那一下）。saveShot=NO 就跳过截图。
void jqsCloseItemEx(_JQS573996df *item, BOOL background, BOOL saveShot) {
    // 0.8.23：关之前先留一张截图，下次「全屏打开」这张直接铺满整屏，看起来就像已经开着
    if (saveShot && item.window && item.bundleId.length && !item.minimized) {
        @try {
            UIImage *shot = jqsSnapshotItem(item);
            if (shot) jqsSaveAppShot(item.bundleId, shot);
        } @catch (NSException *e) {
        }
    }
    if (item.bundleId.length && jqsFullscreenBundle &&
        [jqsFullscreenBundle isEqualToString:item.bundleId]) {
        jqsFullscreenBundle = nil;
        if (jqsHandOffItem == item) {
            jqsHandOffItem = nil;
        }
    }
    if (item.splitRole != 0) {
        jqsTeardownSplit(!jqsSplitGestureArmed);
    }
    [jqsItemsByBundle removeObjectForKey:item.bundleId];
    NSString *identifier = [item.scene identifier];
    if (identifier) {
        [jqsSceneOrientations removeObjectForKey:identifier];
        [jqsSceneSettingsValues removeObjectForKey:identifier];
    }
    jqsRecordFloatPid(item.bundleId, 0);
    if ([item.underLock respondsToSelector:@selector(invalidate)]) {
        [item.underLock invalidate];
    }
    item.underLock = nil;
    jqsInvalidateSceneView(item.sceneView);
    UIWindow *window = item.window;
    [UIView animateWithDuration:0.2 animations:^{
        window.alpha = 0;
        window.transform = CGAffineTransformMakeScale(0.85, 0.85);
    } completion:^(BOOL finished) {
        window.hidden = YES;
    }];
    if (background && item.scene && !jqsAppIsForeground(item.bundleId)) {
        [item.scene updateSettingsWithBlock:^(id settings) {
            [settings setForeground:NO];
            if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
                [settings setBackgrounded:YES];
            }
        }];
    }
    jqsRefreshPanelCells();
    if (jqsItemsByBundle.count == 0) {
        [jqsReapTimer invalidate];
        jqsReapTimer = nil;
        [jqsSplitTickTimer invalidate];
        jqsSplitTickTimer = nil;
    }
}

BOOL jqsRecentlyClosed(NSString *bundleId) {
    if (!bundleId.length) {
        return NO;
    }
    @synchronized ([_JQS67543cb4 class]) {
        NSDate *date = jqsClosedDates[bundleId];
        return date && date.timeIntervalSinceNow > -4.0;
    }
}

// 0.8.39：App 进程还在后台时，别再走 LaunchServices 整条启动链（LS→FB→起场景），
// 直接让 SpringBoard 把已有进程切到前台，省掉几百毫秒。
static BOOL jqsActivateRunningApplication(NSString *bundleId) {
    if (!bundleId.length) return NO;
    @try {
        id controller = [NSClassFromString(jqsApplicationControllerClassName()) sharedInstance];
        if (!controller) return NO;
        id app = [controller applicationWithBundleIdentifier:bundleId];
        if (!app) return NO;
        id ps = [app respondsToSelector:@selector(processState)] ? [app processState] : nil;
        int pid = (ps && [ps respondsToSelector:@selector(pid)]) ? (int)[ps pid] : 0;
        if (pid <= 1) return NO;
        char name2[15];
        const unsigned char bytes2[] = {0x36, 0x6e, 0xa6, 0xf3, 0xc2, 0x27, 0x61,
                                        0xa2, 0xef, 0x0b, 0x47, 0x9e, 0xdc, 0xf2};
        for (NSInteger i = 0; i < 14; i++) {
            name2[i] = (char)(bytes2[i] ^ (i * -0x39 + 0x65));
        }
        name2[14] = 0;
        NSString *className2 = [NSString stringWithUTF8String:name2];
        memset(name2, 0, 15);
        id manager = [NSClassFromString(className2) sharedInstance];
        if (manager && [manager respondsToSelector:@selector(activateApplication:)]) {
            [manager activateApplication:app];
            return YES;
        }
    } @catch (NSException *e) {
    }
    return NO;
}

// 0.8.41：只发 LS 请求、不做任何等待的打开方式。
// 真机日志实测：主线程上调 openApplicationWithBundleID: 会同步等 XPC，
// 点了「全屏」能堵 10 秒（0.8.38 10010ms、0.8.39 10008ms 都是它），
// 表现就是整屏卡住不动。这个函数必须在后台线程调用。
BOOL jqsOpenApplicationQuick(NSString *bundleId) {
    if (!bundleId.length) return NO;
    char name[23];
    const unsigned char bytes[] = {0x5e, 0x8e, 0xe9, 0x03, 0x4e, 0x65, 0xbd, 0xfc, 0x0b, 0x41,
                                   0x69, 0xa4, 0xf8, 0x36, 0x43, 0x85, 0xa9, 0xfe, 0x28, 0x42,
                                   0x8d, 0xdc};
    for (NSInteger i = 0; i < 22; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x35 + 0x12));
    }
    name[22] = 0;
    BOOL opened = NO;
    @try {
        NSString *className = [NSString stringWithUTF8String:name];
        memset(name, 0, 23);
        id workspace = [NSClassFromString(className) defaultWorkspace];
        opened = [workspace respondsToSelector:@selector(openApplicationWithBundleID:)] &&
                 [workspace openApplicationWithBundleID:bundleId];
    } @catch (NSException *exception) {
    }
    return opened;
}

void jqsOpenApplication(NSString *bundleId) {
    if (!bundleId.length) {
        return;
    }
    if (jqsActivateRunningApplication(bundleId)) {
        jqsLog(@"前台切换 %@（进程已在后台，直接激活）", bundleId);
        return;
    }
    char name[23];
    const unsigned char bytes[] = {0x5e, 0x8e, 0xe9, 0x03, 0x4e, 0x65, 0xbd, 0xfc, 0x0b, 0x41,
                                   0x69, 0xa4, 0xf8, 0x36, 0x43, 0x85, 0xa9, 0xfe, 0x28, 0x42,
                                   0x8d, 0xdc};
    for (NSInteger i = 0; i < 22; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x35 + 0x12));
    }
    name[22] = 0;
    BOOL opened = NO;
    @try {
        NSString *className = [NSString stringWithUTF8String:name];
        memset(name, 0, 23);
        id workspace = [NSClassFromString(className) defaultWorkspace];
        opened = [workspace respondsToSelector:@selector(openApplicationWithBundleID:)] &&
                 [workspace openApplicationWithBundleID:bundleId];
    } @catch (NSException *exception) {
    }
    if (!opened) {
        dispatch_async(dispatch_get_main_queue(), ^{
            id controller = [NSClassFromString(jqsApplicationControllerClassName()) sharedInstance];
            id app = [controller applicationWithBundleIdentifier:bundleId];
            char name2[15];
            const unsigned char bytes2[] = {0x36, 0x6e, 0xa6, 0xf3, 0xc2, 0x27, 0x61,
                                            0xa2, 0xef, 0x0b, 0x47, 0x9e, 0xdc, 0xf2};
            for (NSInteger i = 0; i < 14; i++) {
                name2[i] = (char)(bytes2[i] ^ (i * -0x39 + 0x65));
            }
            name2[14] = 0;
            NSString *className2 = [NSString stringWithUTF8String:name2];
            memset(name2, 0, 15);
            id manager = [NSClassFromString(className2) sharedInstance];
            if (app && [manager respondsToSelector:@selector(activateApplication:)]) {
                [manager activateApplication:app];
            }
        });
    }
}

void jqsCloseAndRelaunch(NSString *bundleId) {
    _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
    if (!item) {
        return;
    }
    @synchronized ([_JQS67543cb4 class]) {
        if (!jqsClosedDates) {
            jqsClosedDates = [NSMutableDictionary dictionary];
        }
        jqsClosedDates[bundleId] = [NSDate date];
    }
    jqsCloseItem(item, NO);
    // 别再排到后台队列（QOS 25）去等，直接在主线程下一轮就拉起，切全屏才不“卡一会”
    dispatch_async(dispatch_get_main_queue(), ^{
        jqsOpenApplication(bundleId);
    });
}

static NSMutableDictionary *jqsItemState(_JQS573996df *item) {
    id processState = [item.app processState];
    id settings = [item.scene settings];
    NSMutableDictionary *state = [NSMutableDictionary dictionary];
    state[@"task_state"] = @([processState taskState]);
    state[@"visibility"] = @([processState visibility]);
    state[@"process_foreground"] = @([processState isForeground]);
    state[@"scene_foreground"] = @([settings isForeground]);
    char name[10];
    const unsigned char bytes[] = {0xdd, 0x31, 0x72, 0xa8, 0xf6, 0x77, 0x9d, 0xca, 0x0b};
    for (NSInteger i = 0; i < 9; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x49 + 0xa8));
    }
    name[9] = 0;
    NSString *selectorName = [NSString stringWithUTF8String:name];
    memset(name, 0, 10);
    SEL selector = NSSelectorFromString(selectorName);
    if ([settings respondsToSelector:selector]) {
        state[@"under_lock"] = @(((BOOL (*)(id, SEL))objc_msgSend)(settings, selector));
    }
    state[@"ignore_lock"] = @(item.underLock != nil);
    state[@"bridge"] = @(jqsBridgeState(item.bundleId));
    if ([settings respondsToSelector:@selector(safeAreaInsetsPortrait)]) {
        state[@"safe_portrait"] = NSStringFromUIEdgeInsets([settings safeAreaInsetsPortrait]);
    }
    if ([settings respondsToSelector:@selector(statusBarHeight)]) {
        state[@"status_bar"] = @([settings statusBarHeight]);
    }
    if ([settings respondsToSelector:@selector(defaultStatusBarHeightForOrientation:)]) {
        state[@"default_bar"] = @([settings defaultStatusBarHeightForOrientation:1]);
    }
    if ([settings respondsToSelector:@selector(frame)]) {
        state[@"scene_frame"] = NSStringFromCGRect([settings frame]);
    }
    if (jqsFullInsetsFrom) {
        state[@"full_insets_from"] = jqsFullInsetsFrom;
    }
    if ([settings respondsToSelector:@selector(peripheryInsets)]) {
        state[@"periphery"] = NSStringFromUIEdgeInsets([settings peripheryInsets]);
    }
    return state;
}

int jqsItemInfo(NSString *bundleId, NSDictionary **info) {
    __block NSDictionary *result = nil;
    __block int pid = 0;
    int storedPid = jqsTouchPidForBundle(bundleId);
    void (^block)(void) = ^{
        _JQS573996df *item = bundleId ? jqsItemsByBundle[bundleId] : nil;
        if (!item) {
            result = @{@"window": @NO};
        } else {
            pid = (int)[[item.app processState] pid];
            result = @{
                @"window": [NSNumber numberWithInt:(item.window != nil)],
                @"live_pid": @(pid),
                @"minimized": @(item.minimized),
                @"scene": item.scene ? @YES : @NO,
                @"state": jqsItemState(item),
            };
            if (pid > 0 && storedPid > 0 && pid != storedPid) {
                jqsRecordFloatPid(bundleId, pid);
            }
        }
    };
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
    if (info) {
        NSMutableDictionary *copy = [result mutableCopy];
        copy[@"stored_pid"] = @(storedPid);
        *info = copy;
    }
    return pid;
}

NSArray *jqsItemsSnapshot(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (_JQS573996df *item in [jqsItemsByBundle allValues]) {
        if (!item.window) {
            continue;
        }
        CGRect bounds = item.window.bounds;
        CGPoint center = item.window.center;
        CGRect frame = CGRectInset(CGRectMake(center.x - bounds.size.width * 0.5,
                                              center.y - bounds.size.height * 0.5,
                                              bounds.size.width, bounds.size.height), 28, 28);
        NSString *orientation = @"unknown";
        if (item.orientation >= 1 && item.orientation <= 4) {
            static NSString *const names[] = {@"portrait", @"portrait_upside_down",
                                              @"landscape_right", @"landscape_left"};
            orientation = names[item.orientation - 1];
        }
        NSString *split = item.splitRole == 1 ? @"top" : item.splitRole == 2 ? @"bottom" : @"";
        [items addObject:@{
            @"bundle_id": item.bundleId,
            @"pid": @((int)[[item.app processState] pid]),
            @"frame": @{
                @"x": @(frame.origin.x),
                @"y": @(center.y - bounds.size.height * 0.5),
                @"width": @(bounds.size.width),
                @"height": @(bounds.size.height),
            },
            @"scale": @(item.scale),
            @"orientation": orientation,
            @"minimized": @(item.minimized),
            @"split": split,
            @"state": jqsItemState(item),
        }];
    }
    return items;
}

NSString *jqsKeyboardHostClassName(void) {
    char name[25];
    const unsigned char bytes[] = {0x79, 0x78, 0x7d, 0x70, 0x27, 0x30, 0x32, 0x38, 0x3f, 0x17,
                                   0x08, 0x3f, 0x1b, 0xf8, 0xed, 0xfd, 0xde, 0xf2, 0xd7, 0xdf,
                                   0xe4, 0xd0, 0xa5, 0xb0};
    for (NSInteger i = 0; i < 24; i++) {
        name[i] = (char)(bytes[i] ^ (i * 7 + 0x26));
    }
    name[24] = 0;
    NSString *result = [NSString stringWithUTF8String:name];
    memset(name, 0, 25);
    return result;
}

static void jqsKeyboardHostDidMoveToWindow(id self, SEL _cmd) {
    ((void (*)(id, SEL))jqsOrigDidMoveToWindow)(self, _cmd);
    jqsTrackSceneHost(self);
}

static void jqsKeyboardHostLayoutSubviews(id self, SEL _cmd) {
    ((void (*)(id, SEL))jqsOrigLayoutSubviews)(self, _cmd);
    jqsTrackSceneHost(self);
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsInstallKeyboardHostHooks(void) {
    if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        return;
    }
    Class cls = NSClassFromString(jqsKeyboardHostClassName());
    if (!cls) {
        return;
    }
    struct {
        SEL selector;
        IMP implementation;
        IMP *original;
    } hooks[] = {
        {@selector(didMoveToWindow), (IMP)jqsKeyboardHostDidMoveToWindow, &jqsOrigDidMoveToWindow},
        {@selector(layoutSubviews), (IMP)jqsKeyboardHostLayoutSubviews, &jqsOrigLayoutSubviews},
    };
    for (NSInteger i = 0; i < 2; i++) {
        Method method = class_getInstanceMethod(cls, hooks[i].selector);
        Method superMethod = class_getInstanceMethod(class_getSuperclass(cls), hooks[i].selector);
        if (method == superMethod) {
            *hooks[i].original = method_getImplementation(superMethod);
            class_addMethod(cls, hooks[i].selector, hooks[i].implementation,
                            method_getTypeEncoding(superMethod));
        } else {
            *hooks[i].original = method_setImplementation(method, hooks[i].implementation);
        }
    }
}

_JQS573996df *jqsSplitItem(NSInteger role) {
    NSString *bundleId = role == 1 ? jqsSplitTopBundleId : role == 2 ? jqsSplitBottomBundleId : nil;
    return bundleId ? jqsItemsByBundle[bundleId] : nil;
}

void jqsUpdateWindowLevels(void) {
    NSArray *items = [[jqsItemsByBundle allValues] sortedArrayUsingComparator:^NSComparisonResult(
        _JQS573996df *a, _JQS573996df *b) {
        BOOL aShelved = jqsItemIsLocked(a);
        BOOL bShelved = jqsItemIsLocked(b);
        if (aShelved == bShelved) {
            if (a.raisedAt < b.raisedAt) {
                return NSOrderedAscending;
            }
            return a.raisedAt > b.raisedAt ? NSOrderedDescending : NSOrderedSame;
        }
        return aShelved ? NSOrderedDescending : NSOrderedAscending;
    }];
    NSUInteger index = 0;
    for (_JQS573996df *item in items) {
        if (!item.window) {
            continue;
        }
        double level;
        // 0.8.30：直接全屏的那扇窗要压到状态栏下面一层——
        // 压在上面会把系统状态栏整条盖掉（时间/电量看不见），
        // 顺带把短柄（层 1003）也盖住，人就没有出口了。
        if (item.splitRole == 0 && jqsFullscreenBundle.length &&
            [item.bundleId isEqualToString:jqsFullscreenBundle]) {
            if (item.window.windowLevel != UIWindowLevelStatusBar - 1.0)
                item.window.windowLevel = UIWindowLevelStatusBar - 1.0;
            index++;
            continue;
        }
        if (item.splitRole == 0) {
            level = UIWindowLevelStatusBar + 20.0 + 0.01 * index++;
        } else {
            double offset = jqsSplitEnabled ? 1.5 : 0.1;
            if (item.splitRole != jqsFocusedSplitRole) {
                offset = 0;
            }
            level = UIWindowLevelStatusBar - 2.0 + offset;
        }
        if (item.window.windowLevel != level) {
            item.window.windowLevel = level;
        }
    }
}

void jqsLayoutKeyboardHost(_JQS573996df *item) {
    if (!item.sceneView) {
        return;
    }
    UIView *host = jqsCachedSceneHost(item.sceneView);
    if (!host) {
        if (!jqsKeyboardHeight(NULL)) {
            return;
        }
        host = jqsFindSceneHost(item.sceneView);
        if (!host) {
            return;
        }
    }
    CGAffineTransform base = jqsNormalizedTransform(host);
    CGAffineTransform transform = base;
    double kbHeight = 0;
    BOOL transformed = NO;
    BOOL kbFresh = NO;
    BOOL maskPath = YES;
    if (item.splitRole == jqsFocusedSplitRole && !jqsSplitGestureArmed && jqsKeyboardHeight(&kbHeight)) {
        double stored = [jqsKeyboardHeights[item.bundleId] doubleValue];
        BOOL recent = jqsKeyboardLayoutDirty ||
                      (jqsKeyboardLayoutAt <= jqsKeyboardShownAt && CACurrentMediaTime() - jqsKeyboardShownAt < 0.8);
        if (stored > 100.0 && recent) {
            kbHeight = stored;
            kbFresh = YES;
        }
        CGRect frame = jqsKeyboardHostFrame(kbHeight, host, base);
        double width = frame.size.width;
        double height = frame.size.height;
        if (jqsKeyboardHostWidth > 1.0 && height > 1.0 && jqsKeyboardHostHeight > 1.0) {
            width = jqsKeyboardHostWidth;
            height = jqsKeyboardHostHeight;
        }
        if (width > 1.0 && height > 1.0) {
            jqsKeyboardHostWidth = width;
            jqsKeyboardHostHeight = height;
            jqsSplitFrameStamp = width;
            CGRect rect = jqsSplitFrameRect(width, height, item.splitRole);
            double scale = rect.size.width / width;
            UIView *superview = host.superview;
            CGPoint center = host.center;
            CGAffineTransform orient = jqsOrientationTransform(jqsOrientation);
            CGPoint point = CGPointApplyAffineTransform(
                CGPointMake(rect.origin.x, rect.size.width), orient);
            point = [superview convertPoint:point
                        fromCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
            transform = CGAffineTransformConcat(
                CGAffineTransformConcat(base, CGAffineTransformMakeScale(scale, scale)),
                CGAffineTransformMakeTranslation(
                    point.x - center.x - (frame.origin.x - center.x) * scale,
                    point.y - center.y - (frame.origin.y - center.y) * scale));
            jqsKeyboardToolbar = width > 600.0;
            jqsKeyboardScale = scale;
            jqsLayoutKeyboardWindow(rect);
            if (host.layer.mask) {
                host.layer.mask = nil;
            }
            jqsPublishKeyboardRadius(14.0 / MAX(scale, 0.1));
            transformed = YES;
        }
        maskPath = NO;
    }
    if (maskPath) {
        if (host.layer.mask) {
            host.layer.mask = nil;
        }
        kbFresh = NO;
    }
    if (!CGAffineTransformEqualToTransform(host.transform, transform)) {
        host.transform = transform;
    }
    NSInteger role = item.splitRole;
    double now = CACurrentMediaTime();
    BOOL needsHide = kbFresh || !transformed || role != jqsFocusedSplitRole;
    if (!needsHide && !jqsKeyboardLayoutDirty) {
        jqsKeyboardHeightValue = kbHeight;
        goto alphaByRole;
    }
    {
        BOOL flag = needsHide && !jqsKeyboardLayoutDirty;
        if (role != jqsFocusedSplitRole) {
            flag = YES;
        }
        if (transformed && !flag) {
            if (jqsKeyboardHeightChangedAt == 0 || now - jqsKeyboardHeightChangedAt > 2.0) {
                jqsKeyboardHeightChangedAt = now;
            }
            if (host.alpha < 1.0) {
                host.alpha = 1;
            }
            if (fabs(kbHeight - jqsKeyboardHeightSeen) > 0.5) {
                jqsKeyboardHeightSeen = kbHeight;
                jqsKeyboardHeightSeenAt = now;
            }
            if ((jqsKeyboardHeightChangedAt - 0.5 < jqsKeyboardLayoutAt && jqsKeyboardShownAt < jqsKeyboardLayoutAt &&
                 now - jqsKeyboardHeightSeenAt >= 0.12) ||
                now - jqsKeyboardHeightChangedAt >= 0.8) {
                jqsKeyboardLayoutDirty = NO;
                jqsKeyboardHeightChangedAt = 0;
                [UIView animateWithDuration:0.12 delay:0 options:2 animations:^{
                    jqsKeyboardWindow.alpha = 1;
                } completion:nil];
            } else {
                if (jqsKeyboardWindow.alpha > 0) {
                    jqsKeyboardWindow.alpha = 0;
                }
                __weak _JQS573996df *weakItem = item;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30000000),
                               dispatch_get_main_queue(), ^{
                    _JQS573996df *strongItem = weakItem;
                    if (strongItem) {
                        jqsLayoutKeyboardHost(strongItem);
                    }
                });
            }
            goto clips;
        }
        if (!flag) {
            if (role == jqsFocusedSplitRole && jqsKeyboardHeight(NULL)) {
                jqsKeyboardLayoutDirty = NO;
                goto alphaByRole;
            }
            if (host.alpha > 0) {
                host.alpha = 0;
            }
            if (jqsKeyboardWindow.alpha > 0) {
                jqsKeyboardWindow.alpha = 0;
            }
            goto clips;
        }
    }
alphaByRole:
    if (role == jqsFocusedSplitRole) {
        if (host.alpha < 1.0 && ![host.layer animationForKey:@"opacity"] &&
            now - jqsKeyboardHeightSavedAt > 0.8) {
            host.alpha = 1;
        }
    } else if (host.alpha > 0) {
        host.alpha = 0;
    }
clips:
    if (!CGAffineTransformEqualToTransform(transform, base)) {
        for (UIView *view = host.superview; view && view != item.window; view = view.superview) {
            if (view.clipsToBounds) {
                view.clipsToBounds = NO;
            }
            if (view.layer.masksToBounds) {
                view.layer.masksToBounds = NO;
            }
        }
    }
}

static BOOL jqsIsSpringBoard(void) {
    return [[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"];
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsRegisterKbWillShow(void) {
    if (!jqsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbwillshow", &jqsKbWillShowToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!jqsSplitTopBundleId || jqsSplitGestureArmed) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        for (NSInteger role = 1; role < 3; role++) {
            _JQS573996df *item = jqsSplitItem(role);
            if (item && (int)[[item.app processState] pid] == (int)(state >> 16)) {
                if (jqsFocusedSplitRole != role) {
                    jqsFocusedSplitRole = role;
                    jqsUpdateWindowLevels();
                }
                jqsKeyboardShownAt = CACurrentMediaTime();
                jqsKeyboardClaimRole = role;
                jqsKeyboardClaimAt = jqsKeyboardShownAt;
                jqsKeyboardLayoutDirty = YES;
                jqsKbRadiusState = -1;
                jqsLayoutKeyboardHost(item);
                break;
            }
        }
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsLoadKbHeights(void) {
    if (!jqsIsSpringBoard()) {
        return;
    }
    id heights = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"HXSSplitKbHeights"];
    if ([heights isKindOfClass:[NSDictionary class]]) {
        jqsKeyboardHeights = [heights mutableCopy];
    }
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsRegisterKbWillHide(void) {
    if (!jqsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbwillhide", &jqsKbWillHideToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!jqsSplitTopBundleId || jqsSplitGestureArmed) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
        if (!item || (int)[[item.app processState] pid] != (int)(state >> 16)) {
            return;
        }
        if (jqsKeyboardHeightValue > 100.0 && item.bundleId) {
            if (!jqsKeyboardHeights) {
                jqsKeyboardHeights = [NSMutableDictionary dictionary];
            }
            jqsKeyboardHeights[item.bundleId] = @(jqsKeyboardHeightValue);
            [[NSUserDefaults standardUserDefaults] setObject:jqsKeyboardHeights
                                                      forKey:@"HXSSplitKbHeights"];
        }
        jqsKeyboardHeightSavedAt = CACurrentMediaTime();
        [UIView animateWithDuration:0.1 delay:0 options:4 animations:^{
            jqsKeyboardWindow.alpha = 0;
        } completion:nil];
    });
}

void jqsHideKbModeList(void) {
    [[jqsKeyboardRoot viewWithTag:30] removeFromSuperview];
}

static void jqsShowKbModeList(NSInteger selected) {
    jqsHideKbModeList();
    UIView *anchor = [jqsKeyboardRoot viewWithTag:20];
    if (!anchor || anchor.hidden) {
        anchor = [jqsKeyboardRoot viewWithTag:25];
    }
    char name[30];
    const unsigned char bytes[] = {0xac, 0x6f, 0x18, 0xe5, 0xd4, 0xb8, 0x68, 0x55, 0x13, 0xea,
                                   0xf2, 0x86, 0x65, 0x1b, 0xd1, 0xa6, 0x92, 0x46, 0x13, 0x12,
                                   0xc4, 0xa3, 0x76, 0x5e, 0x32, 0xe7, 0xdd, 0x97, 0x45};
    for (NSInteger i = 0; i < 29; i++) {
        name[i] = (char)(bytes[i] ^ (i * 0x2d - 7));
    }
    name[29] = 0;
    NSString *className = [NSString stringWithUTF8String:name];
    memset(name, 0, 30);
    Class controllerClass = NSClassFromString(className);
    char name2[26];
    const unsigned char bytes2[] = {0x45, 0x9b, 0xd1, 0x1f, 0x4f, 0x83, 0xed, 0x0f, 0x6e,
                                    0xae, 0xec, 0x18, 0x7d, 0xab, 0xe9, 0x0a, 0x69, 0xad,
                                    0xf4, 0x4f, 0x95, 0xdb, 0x18, 0x54, 0x9c};
    for (NSInteger i = 0; i < 25; i++) {
        name2[i] = (char)(bytes2[i] ^ (i * -0x43 + 0x36));
    }
    name2[25] = 0;
    NSString *selectorName = [NSString stringWithUTF8String:name2];
    memset(name2, 0, 26);
    id controller = nil;
    @try {
        if ([controllerClass respondsToSelector:NSSelectorFromString(selectorName)]) {
            controller = [controllerClass valueForKey:@"sharedInputModeController"];
        }
    } @catch (NSException *exception) {
        controller = nil;
    }
    id keyboards = (__bridge_transfer id)CFPreferencesCopyValue(
        CFSTR("AppleKeyboards"), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
        kCFPreferencesAnyHost);
    if (![keyboards isKindOfClass:[NSArray class]]) {
        keyboards = nil;
    }
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *identifier in keyboards) {
        char name3[25];
        const unsigned char bytes3[] = {0xa1, 0x0b, 0xea, 0x68, 0xf3, 0x77, 0x19, 0x94,
                                        0x48, 0xea, 0x72, 0x0b, 0xba, 0x1b, 0x5e, 0x86,
                                        0x37, 0x71, 0x99, 0x44, 0x8e, 0xa7, 0x20, 0xba};
        for (NSInteger i = 0; i < 24; i++) {
            name3[i] = (char)(bytes3[i] ^ (i * -99 - 0x38));
        }
        name3[24] = 0;
        NSString *modeSelectorName = [NSString stringWithUTF8String:name3];
        memset(name3, 0, 25);
        SEL modeSelector = NSSelectorFromString(modeSelectorName);
        id mode = nil;
        if ([controller respondsToSelector:modeSelector]) {
            mode = ((id (*)(id, SEL, id))objc_msgSend)(controller, modeSelector, identifier);
        }
        NSString *displayName = nil;
        for (NSString *key in @[@"extendedDisplayName", @"displayName", @"identifier"]) {
            @try {
                id value = [mode valueForKey:key];
                if ([value isKindOfClass:[NSString class]] && [value length]) {
                    displayName = value;
                    break;
                }
            } @catch (NSException *exception) {
            }
        }
        if (!displayName.length || [displayName isEqualToString:identifier]) {
            NSString *base = [identifier stringByDeletingPathExtension];
            SEL selector = NSSelectorFromString(jqsApplicationProxySelectorName());
            Class cls = NSClassFromString(jqsLSApplicationProxyClassName());
            id info = nil;
            if ([cls respondsToSelector:selector]) {
                info = ((id (*)(id, SEL, id))objc_msgSend)(cls, selector, base);
            }
            NSString *localized = nil;
            @try {
                localized = [info valueForKey:@"localizedName"];
            } @catch (NSException *exception) {
                localized = nil;
            }
            displayName = localized.length ? localized : identifier;
        }
        [names addObject:displayName];
        if (names.count > 47) {
            break;
        }
    }
    if (!names.count) {
        return;
    }
    NSArray *titles = [@[@"键盘设置…"] arrayByAddingObjectsFromArray:names];
    UIVisualEffectView *panel = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    panel.tag = 30;
    panel.contentView.backgroundColor =
        [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.92];
    panel.layer.cornerRadius = 12;
    panel.clipsToBounds = YES;
    CGFloat x;
    CGFloat y;
    if (!anchor || anchor.hidden) {
        CGFloat margin = jqsKeyboardToolbar ? 34 : 14;
        y = jqsSplitFrame.size.height + margin - jqsKeyboardScale * 52.0 - titles.count * 42.0;
        if (y <= margin) {
            y = margin;
        }
        x = 20;
    } else {
        x = CGRectGetMinX(anchor.frame) + 4;
        y = CGRectGetMaxY(anchor.frame) + 4;
    }
    panel.frame = CGRectMake(x, y, 210, titles.count * 42.0);
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(0, i * 42.0, 210, 42);
        button.backgroundColor = [UIColor colorWithWhite:0 alpha:1.0 / 255.0];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
        BOOL current = i != 0 && (NSInteger)i - 1 == selected;
        [button setTitle:titles[i] forState:UIControlStateNormal];
        [button setTitleColor:current ? UIColor.whiteColor : UIColor.labelColor
                     forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16
                                                   weight:current ? UIFontWeightSemibold
                                                                  : UIFontWeightRegular];
        if (current) {
            UIView *background = [[UIView alloc] initWithFrame:button.bounds];
            background.backgroundColor = UIColor.systemBlueColor;
            background.userInteractionEnabled = NO;
            [button insertSubview:background atIndex:0];
        }
        _JQS61912705 *action = [_JQS61912705 new];
        int index = (int)i + 15;
        BOOL first = i == 0;
        action.block = ^{
            jqsKeyboardButtonAction(index, first, current);
        };
        objc_setAssociatedObject(button, &jqsKeyboardTargetKey, action,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addTarget:action action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
        [panel.contentView addSubview:button];
        if (i != 0) {
            UIView *separator = [[UIView alloc] initWithFrame:CGRectMake(
                16, i * 42.0, 194, 1.0 / UIScreen.mainScreen.scale)];
            separator.backgroundColor = UIColor.separatorColor;
            [panel.contentView addSubview:separator];
        }
    }
    [jqsKeyboardRoot addSubview:panel];
    __weak UIVisualEffectView *weakPanel = panel;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8000000000), dispatch_get_main_queue(), ^{
        [weakPanel removeFromSuperview];
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsRegisterKbModeList(void) {
    if (!jqsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbmodelist", &jqsKbModeListToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!jqsSplitTopBundleId || jqsSplitGestureArmed || !jqsSplitEnabled) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
        if (!item || (int)[[item.app processState] pid] != (int)(state >> 8)) {
            return;
        }
        if ([jqsKeyboardRoot viewWithTag:30]) {
            jqsHideKbModeList();
        } else if (CACurrentMediaTime() - jqsSplitKeyboardDismissedAt > 0.5) {
            jqsShowKbModeList((NSInteger)(state & 0xff) - 1);
        }
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void jqsRegisterKbDidShow(void) {
    if (!jqsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbdidshow", &jqsKbDidShowToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!jqsSplitTopBundleId || jqsSplitGestureArmed) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        _JQS573996df *item = jqsSplitItem(jqsFocusedSplitRole);
        if (!item || (int)[[item.app processState] pid] != (int)state) {
            return;
        }
        jqsKeyboardLayoutAt = CACurrentMediaTime();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40000000), dispatch_get_main_queue(), ^{
            jqsLayoutKeyboardHost(item);
        });
    });
}
