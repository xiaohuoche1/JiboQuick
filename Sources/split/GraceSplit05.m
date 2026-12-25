#import "GraceSplit.h"
#import <CoreImage/CoreImage.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdint.h>
#import <string.h>

@interface NSObject (JQSPrivate)
+ (id)sharedInstance;
- (id)currentLayoutState;
- (id)elements;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (NSString *)displayName;
@end




static NSString *jqsDecodeObfuscated(const uint8_t *cipher, NSInteger length,
                                    NSInteger step, NSInteger seed) {
    char buffer[64];
    for (NSInteger i = 0; i < length; i++) {
        buffer[i] = (char)((i * step + seed) ^ cipher[i]);
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}

CGPoint jqsSplitMenuCenter(double width, double height, NSInteger role, BOOL landscape) {
    double x;
    double y;
    if (landscape) {
        x = width * 0.5;
        if (jqsIslandSide(1) == role) {
            x += role == 1 ? 27.0 : -27.0;
        }
        y = height * 0.5;
    } else {
        x = width * 0.5;
        y = (height + (role == 1 ? 82.0 : 32.0)) * 0.5;
    }
    return CGPointMake(x, y);
}

void jqsUpdateWashLayer(UIView *view, CGRect frame, NSInteger style) {
    CALayer *wash = jqsToneGradientLayer(view);
    CALayer *found = nil;
    for (CALayer *layer in view.layer.sublayers) {
        if ([layer.name isEqualToString:@"hxsWash"]) {
            found = layer;
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (view.window) {
        CGRect screen = [UIScreen mainScreen].bounds;
        CGRect converted = [view convertRect:screen
                       fromCoordinateSpace:[UIScreen mainScreen].coordinateSpace];
        wash.frame = converted;
    }
    found.frame = view.bounds;
    found.backgroundColor = jqsWashColor(style).CGColor;
    [CATransaction commit];
}

BOOL jqsIsSplitBundle(_JQS573996df *item) {
    if (jqsCurrentVScreenTarget) {
        if ([item.bundleId isEqualToString:jqsCurrentVScreenTarget]) {
            return YES;
        }
        if (!jqsFocusedBundleId) {
            return NO;
        }
    } else if (!jqsFocusedBundleId) {
        return NO;
    }
    return [item.bundleId isEqualToString:jqsFocusedBundleId];
}

void jqsUpdateRing(_JQS573996df *item, CGSize size, BOOL show, BOOL spin) {
    if (!item.ring) {
        return;
    }
    if (!show) {
        if (!item.ring.hidden) {
            item.ring.hidden = YES;
            [item.ringGradient removeAnimationForKey:@"spin"];
        }
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    item.ring.frame = CGRectMake(0, 0, size.width, size.height);
    item.ringMask.frame = CGRectMake(0, 0, size.width, size.height);
    item.ringMask.lineWidth = 3.0;
    CGRect inset = CGRectInset(CGRectMake(0, 0, size.width, size.height), 1.5, 1.5);
    double radius = item.clip.layer.cornerRadius - 1.5;
    if (radius < 1.0) {
        radius = 1.0;
    }
    item.ringMask.path = [UIBezierPath bezierPathWithRoundedRect:inset
                                                    cornerRadius:radius].CGPath;
    double side = ceil(hypot(size.width, size.height));
    item.ringGradient.bounds = CGRectMake(0, 0, side, side);
    item.ringGradient.position = CGPointMake(size.width * 0.5, size.height * 0.5);
    BOOL wasHidden = item.ring.hidden;
    item.ring.hidden = NO;
    [CATransaction commit];
    CABasicAnimation *spinAnim = (CABasicAnimation *)[item.ringGradient animationForKey:@"spin"];
    if (!spin && (!spinAnim || spinAnim.repeatCount != INFINITY)) {
        if (wasHidden) {
            jqsStartRingSpin(item);
        }
        return;
    }
    spinAnim = (CABasicAnimation *)[item.ringGradient animationForKey:@"spin"];
    BOOL spinning = spinAnim && spinAnim.repeatCount == INFINITY;
    if (spinning == spin) {
        return;
    }
    [item.ringGradient removeAnimationForKey:@"spin"];
    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    if (spin) {
        anim.fromValue = @0;
        anim.toValue = @(2.0 * M_PI);
        anim.duration = 3.0;
        anim.repeatCount = INFINITY;
    } else {
        double current = [[item.ringGradient.presentationLayer
            valueForKeyPath:@"transform.rotation.z"] doubleValue];
        double from = current < 0 ? current + 2.0 * M_PI : current;
        anim.fromValue = @(from);
        anim.toValue = @(2.0 * M_PI);
        double duration = (2.0 * M_PI - from) * 3.0 / (2.0 * M_PI);
        anim.duration = duration < 0.05 ? 0.05 : duration;
    }
    [item.ringGradient addAnimation:anim forKey:@"spin"];
}

void jqsMatchOpacity(CGRect frame, UIView *parent, UIView *source) {
    UIView *view = jqsSplitHostView;
    if (!parent || !view) {
        return;
    }
    if ((NSUInteger)(jqsOrientation - 3) < 2 && jqsOrientation >= 3) {
        if (view.superview) {
            [view.layer removeAnimationForKey:@"hxsMatchOpacity"];
            jqsSplitHostSourceLayer = nil;
            [view removeFromSuperview];
        }
        return;
    }
    [UIView performWithoutAnimation:^{
        jqsMatchOpacityBlock(view, parent, source, frame);
    }];
    if (source && fabs(view.alpha - source.alpha) > 0.01) {
        [UIView animateWithDuration:0.3 delay:0 options:6 animations:^{
            jqsMatchAlphaBlock(view, source);
        } completion:nil];
    }
}

UIColor *jqsBarColor(UITraitCollection *traits) {
    if (traits.userInterfaceStyle == UIUserInterfaceStyleDark) {
        return [UIColor colorWithWhite:0.13 alpha:1.0];
    }
    return [UIColor colorWithRed:0.9 green:0.9 blue:0.92 alpha:1.0];
}


void jqsRefreshSplitMenuIcons(_JQS573996df *item) {
    UIView *menu = item.splitMenu;
    if (!menu) {
        return;
    }
    // 0.8.2：菜单条统一用中文文字，这里不再往按钮上补图标（以前会变成图标+文字并存）。
    // 方向状态只体现在无障碍标签里，不再画箭头。
    NSString *direction = @"outward";
    if (jqsSplitMiniRole != 0 && jqsSplitMiniRole != item.splitRole) {
        direction = @"inward";
    }
    UIButton *swap = (UIButton *)[menu viewWithTag:20];
    swap.accessibilityLabel = [direction isEqualToString:@"outward"] ? @"换到另一半" : @"换回来";
    UIButton *focus = (UIButton *)[menu viewWithTag:22];
    focus.accessibilityLabel = @"全屏";
}

BOOL jqsIsLandscapeOnly(_JQS573996df *item) {
    NSString *bundleId = item.bundleId;
    BOOL landscapeOnly = NO;
    if (bundleId) {
        if (!jqsLandscapeOnlyCache) {
            jqsLandscapeOnlyCache = [NSMutableDictionary dictionary];
        }
        NSNumber *cached = jqsLandscapeOnlyCache[bundleId];
        if (cached) {
            landscapeOnly = cached.boolValue;
        } else {
            @try {
                Class cls = NSClassFromString(jqsLSApplicationProxyClassName());
                id app = nil;
                SEL sel = NSSelectorFromString(jqsApplicationProxySelectorName());
                if ([cls respondsToSelector:sel]) {
                    app = ((id (*)(id, SEL, id))objc_msgSend)(cls, sel, bundleId);
                }
                NSDictionary *info = nil;
                SEL urlSel = NSSelectorFromString(jqsBundleURLSelectorName());
                if ([app respondsToSelector:urlSel]) {
                    NSURL *url = ((id (*)(id, SEL))objc_msgSend)(app, urlSel);
                    if (url) {
                        info = [NSDictionary dictionaryWithContentsOfURL:
                            [url URLByAppendingPathComponent:@"Info.plist"]];
                    }
                }
                id orientations = info[@"UISupportedInterfaceOrientations~iphone"];
                if (!orientations) {
                    orientations = info[@"UISupportedInterfaceOrientations"];
                }
                if ([orientations isKindOfClass:[NSArray class]] &&
                    [orientations count] > 0) {
                    BOOL portrait = NO;
                    BOOL landscape = NO;
                    for (id entry in orientations) {
                        if ([entry isKindOfClass:[NSString class]]) {
                            portrait |= [entry hasPrefix:@"UIInterfaceOrientationPortrait"];
                            landscape |= [entry hasPrefix:@"UIInterfaceOrientationLandscape"];
                        }
                    }
                    landscapeOnly = landscape && !portrait;
                }
                jqsLandscapeOnlyCache[bundleId] = @(landscapeOnly);
            } @catch (NSException *exception) {
                landscapeOnly = NO;
            }
        }
    }
    BOOL forced = [jqsLandscapeForcedIds containsObject:bundleId ?: @""];
    return landscapeOnly ^ forced;
}

UIImage *jqsSymbolImage(double pointSize, NSString *name, NSInteger weight) {
    if ([name isEqualToString:@"hxs.swap"]) {
        return jqsSwapIcon(pointSize * 20.0 / 15.0, 0);
    }
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
    });
    NSString *key = name ? [NSString stringWithFormat:@"%@|%.3f|%ld", name,
                             pointSize, (long)weight] : nil;
    if (key) {
        @synchronized (cache) {
            UIImage *cached = cache[key];
            if (cached) {
                return cached;
            }
        }
    }
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:weight];
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:config];
    if (!image) {
        if (!jqsSymbolFallbacks) {
            jqsSymbolFallbacks = @{
                @"rectangle.landscape.rotate": @"iphone.landscape",
                @"rectangle.portrait.rotate": @"iphone",
            };
        }
        NSString *fallback = jqsSymbolFallbacks[name];
        if (fallback) {
            image = [UIImage systemImageNamed:fallback withConfiguration:config];
        }
    }
    if (key && image) {
        @synchronized (cache) {
            cache[key] = image;
        }
    }
    return image;
}

_JQS61912705 *jqsMakeTarget(NSMutableArray *targets, _JQS573996df *item, void (^handler)(_JQS573996df *)) {
    _JQS61912705 *target = [_JQS61912705 new];
    __weak _JQS573996df *weakItem = item;
    target.block = ^{
        _JQS573996df *strongItem = weakItem;
        if (strongItem) {
            handler(strongItem);
        }
    };
    [targets addObject:target];
    return target;
}

void jqsSplitMenuButtonHighlight(_JQS573996df *item) {
    UIButton *button = [item.splitMenu viewWithTag:1];
    double alpha = button.highlighted ? 0.06 : 1.0 / 255.0;
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:alpha];
}

void jqsSplitMenuToggle(_JQS573996df *item) {
    UIView *button = [item.splitMenu viewWithTag:2];
    jqsSetSplitMenuMode(item, button.hidden);
}


void jqsSplitItemDrag(_JQS573996df *item, CGRect frame, UIGestureRecognizer *gesture) {
    if (!item || item.splitRole == 0 || jqsSplitGestureArmed) {
        return;
    }
    _JQS573996df *other = jqsSplitItem(3 - item.splitRole);
    if (!other.window) {
        return;
    }
    CGPoint point = [gesture locationInView:gesture.view];
    point = [gesture.view convertPoint:point
                   toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    CGAffineTransform inverse = CGAffineTransformInvert(jqsOrientationTransform(jqsOrientation));
    CGPoint fixed = CGPointMake(inverse.tx + point.x * inverse.a + point.y * inverse.c,
                                inverse.ty + point.x * inverse.b + point.y * inverse.d);
    BOOL landscape = jqsOrientation == 3 || jqsOrientation == 4;
    CGSize screen = jqsFixedSize();
    double screenWidth = landscape ? screen.height : screen.width;
    double screenHeight = landscape ? screen.width : screen.height;
    double axis = landscape ? fixed.x : fixed.y;
    double dimension = landscape ? screenWidth : screenHeight;
    double ratio = jqsEffectiveSplitRatio(jqsSplitRatioCurrent, jqsSplitMiniRole, landscape);
    double split = round(ratio * dimension);
    BOOL inZone;
    BOOL deep;
    if (item.splitRole == 2) {
        inZone = axis < split;
        deep = split * 0.7 <= axis;
    } else {
        inZone = split < axis;
        deep = axis <= split + 0.3 * (dimension - split);
    }
    CGRect ownRect = jqsSplitRectForRole(jqsSplitRatioCurrent, item.splitRole);
    CGRect otherRect = jqsSplitRectForRole(jqsSplitRatioCurrent, 3 - item.splitRole);
    NSInteger zone;
    CGSize size;
    CGRect target;
    BOOL shrunk = NO;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        jqsSplitDragAnchorX = (fixed.x - ownRect.origin.x) / MAX(1.0, frame.size.width);
        jqsSplitDragAnchorY = (fixed.y - ownRect.origin.y) / MAX(1.0, frame.size.height);
        zone = 0;
        size = frame.size;
        target = CGRectInset(ownRect, frame.size.width * 0.06 * 0.5,
                             frame.size.height * 0.06 * 0.5);
    } else {
        zone = inZone ? (deep ? 2 : 1) : 0;
        size = screen;
        if (inZone && deep) {
            size = CGSizeMake(size.width * jqsPrefFloatScale, size.height * jqsPrefFloatScale);
            shrunk = YES;
            zone = 2;
            target = CGRectMake(0, 0, size.width, size.height);
        } else {
            size = frame.size;
            target = CGRectInset(ownRect, frame.size.width * 0.06 * 0.5,
                                 frame.size.height * 0.06 * 0.5);
        }
    }
    double x = fixed.x - size.width * jqsSplitDragAnchorX;
    double y = fixed.y - size.height * jqsSplitDragAnchorY;
    x = MIN(MAX(0.0, x), screenWidth - size.width);
    y = MIN(MAX(0.0, y), screenHeight - size.height);
    CGRect dragFrame = CGRectMake(x, y, size.width, size.height);
    CGRect otherTarget = target;
    if (!shrunk) {
        CGRect base = zone == 1 ? ownRect : otherRect;
        otherTarget = CGRectInset(base, base.size.width * 0.06 * 0.5,
                                  base.size.height * 0.06 * 0.5);
        if (zone == 1) {
            otherTarget = target;
        }
    }
    if (gesture.state != UIGestureRecognizerStateChanged &&
        gesture.state != UIGestureRecognizerStateBegan) {
        [UIView animateWithDuration:0.25 animations:^{
            jqsBar.window.alpha = 1.0;
        }];
        __weak _JQS573996df *weakItem = item;
        void (^reset)(void) = ^{
            jqsResetSplitClips(weakItem, other);
        };
        if (shrunk && gesture.state == UIGestureRecognizerStateEnded) {
            for (_JQS573996df *each in @[item, other]) {
                UIView *clip = objc_getAssociatedObject(each, &jqsSplitClipKey);
                [clip removeFromSuperview];
                objc_setAssociatedObject(each, &jqsSplitClipKey, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            reset();
            jqsSplitSwapAtPoint(CGPointMake(CGRectGetMidX(dragFrame),
                                           CGRectGetMidY(dragFrame)),
                               item.bundleId);
        } else {
            if (gesture.state == UIGestureRecognizerStateEnded && zone == 1 &&
                !jqsSplitGestureArmed) {
                jqsSwapSplitRoles(YES);
            } else {
                [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.9
                      initialSpringVelocity:0 options:0 animations:^{
                    jqsLayoutSplitWindows();
                } completion:nil];
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350000000),
                           dispatch_get_main_queue(), ^{
                jqsUpdateWindowLevels();
                jqsShowClip(other, NO, nil, nil);
                jqsShowClip(weakItem, NO, nil, nil);
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 650000000),
                           dispatch_get_main_queue(), reset);
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        jqsSplitItemDragZone = -1;
        jqsSetSplitMenuMode(item, 0);
        jqsHaptic(1);
        item.window.windowLevel = UIWindowLevelStatusBar - 2.0 + 1.7;
        for (_JQS573996df *each in @[item, other]) {
            each.content.clipsToBounds = YES;
            each.content.layer.cornerRadius = 26.0;
            each.content.layer.cornerCurve = kCACornerCurveContinuous;
            jqsShowClip(each, YES, each.iconImage, nil);
        }
        [UIView animateWithDuration:0.2 animations:^{
            jqsBar.window.alpha = 0;
        }];
    }
    BOOL zoneChanged = zone != jqsSplitItemDragZone;
    if (zoneChanged && jqsSplitItemDragZone != -1) {
        jqsHaptic(0);
    }
    [UIView animateWithDuration:zoneChanged ? 0.35 : 0.08 delay:0
          usingSpringWithDamping:zoneChanged ? 0.82 : 1.0
          initialSpringVelocity:0 options:6 animations:^{
        jqsApplySplitFrame(dragFrame, item);
        if (zoneChanged) {
            jqsApplySplitFrame(otherTarget, other);
        }
    } completion:nil];
    jqsShowClip(item, YES, nil, shrunk ? @"浮窗" : nil);
    jqsSplitItemDragZone = zone;
}

UIButton *jqsSplitMenuButton(NSString *symbol, NSString *label, _JQS61912705 *target) {
    // 0.7.35：分屏菜单条也改成中文文字（关闭/全屏/悬浮/居中/横屏/菜单）。
    // 不显式设 titleColor，让按钮继续吃 tintColor —— 调用处那两处红/绿颜色照样生效。
    (void)symbol;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:label forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    button.tintColor = [UIColor labelColor];
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:1.0 / 255.0];
    button.accessibilityLabel = label;
    [button addTarget:target action:@selector(fire:)
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}


void jqsSwapToOtherApp(NSString *bundleId) {
    NSString *other = [bundleId isEqualToString:jqsSplitTopBundleId] ? jqsSplitBottomBundleId : jqsSplitTopBundleId;
    jqsLaunchOtherSplitApp(other);
}

void jqsLaunchOtherSplitApp(NSString *bundleId) {
    if (jqsPrefBreakOnClose) {
        jqsCloseSplitPartner(bundleId);
    } else if (bundleId && !jqsSplitGestureArmed && jqsSplitTopBundleId && jqsSplitBottomBundleId) {
        jqsWarmBundleAsync(bundleId);            // 先让系统开始拉起，收拢动画同时进行
        jqsAnimateSplitClose(bundleId, ^{
        });
    }
}

void jqsSplitMenuSwap(_JQS573996df *item) {
    jqsSetSplitMenuMode(item, 0);
    CGRect rect = jqsSplitRectForRole(jqsSplitRatioCurrent, item.splitRole);
    jqsSplitSwapAtPoint(CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)),
                       item.bundleId);
}

void jqsSplitSwapAtPoint(CGPoint point, NSString *bundleId) {
    NSString *other = [bundleId isEqualToString:jqsSplitTopBundleId] ? jqsSplitBottomBundleId : jqsSplitTopBundleId;
    if (!other) {
        return;
    }
    id handle = jqsItemsByBundle[other];
    id token = jqsSnapshotCoverWindow(handle);
    jqsSplitFlashing = YES;
    jqsTeardownSplit(0);
    jqsSplitFlashing = NO;
    _JQS573996df *item = jqsItemsByBundle[bundleId];
    if (item.window) {
        JQSWindowLayout layout = jqsWindowGeom(item.window);
        CGRect bounds = CGRectMake(0, 0, layout.size.width, layout.size.height);
        item.wantScale = jqsPrefFloatScale;
        item.spot = CGPointMake(point.x / bounds.size.width,
                                point.y / bounds.size.height);
        jqsLayoutFloatWindow(item);
        jqsRaiseItem(item);
    }
    jqsSplitSwapPendingId = other;
    jqsSplitSwapTime = CACurrentMediaTime();
    jqsCloseAndRelaunch(other);
    jqsFadeSnapshotCover(CACurrentMediaTime(), token, other);
}


void jqsSetSplitFocus(NSInteger role) {
    if (jqsSplitMiniRole == role) {
        return;
    }
    jqsSplitMiniRole = role;
    for (NSInteger i = 1; i < 3; i++) {
        jqsUpdateSceneSettings(jqsSplitItem(i));
    }
    for (NSInteger i = 1; i < 3; i++) {
        jqsSetSplitCover(jqsSplitItem(i), role == i);
    }
    [UIView animateWithDuration:0.3 animations:^{
        jqsLayoutSplitWindows();
    }];
}

void jqsSplitMenuFocus(_JQS573996df *item) {
    jqsSetSplitMenuMode(item, 0);
    NSInteger role = 0;
    if (jqsSplitMiniRole == 0) {
        role = item.splitRole == 1 ? 2 : 1;
    }
    jqsSetSplitFocus(role);
}

void jqsSplitMenuOrientation(_JQS573996df *item) {
    jqsSetSplitMenuMode(item, 0);
    if (item.splitRole == 0) {
        return;
    }
    NSString *name = item.app ? [item.app displayName] : nil;
    if (!name) {
        name = item.bundleId;
    }
    if (!jqsLandscapeForcedIds) {
        jqsLandscapeForcedIds = [NSMutableSet set];
    }
    if ([jqsLandscapeForcedIds containsObject:item.bundleId]) {
        [jqsLandscapeForcedIds removeObject:item.bundleId];
    } else if (item.bundleId) {
        [jqsLandscapeForcedIds addObject:item.bundleId];
    }
    if (!jqsLandscapeToggleTimes) {
        jqsLandscapeToggleTimes = [NSMutableDictionary dictionary];
    }
    if (item.bundleId) {
        jqsLandscapeToggleTimes[item.bundleId] = @(CACurrentMediaTime());
    }
    BOOL landscape = jqsIsLandscapeOnly(item);
    jqsShowToast([NSString stringWithFormat:@"%@ 已切换为%@", name,
               landscape ? @"横屏" : @"竖屏"], 0, 2);
    jqsSetSplitCover(item, YES);
    jqsUpdateSceneSettings(item);
    jqsApplyOrientation(item);
    jqsLayoutSplitItem(item);
    __weak _JQS573996df *weakItem = item;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500000000),
                   dispatch_get_main_queue(), ^{
        jqsRestoreSplitChromeIfNeeded(weakItem);
    });
}

void jqsSplitMenuRename(_JQS573996df *item, CGSize size) {
    UIView *panel = [item.splitMenu viewWithTag:3];
    UILabel *field = [panel viewWithTag:32];
    field.text = @"";
    jqsLayoutSplitMenu(item, size.width, size.height);
    jqsLayoutSplitMenuApps(item);
    UIScrollView *scroll = [panel viewWithTag:33];
    scroll.contentOffset = CGPointZero;
    jqsSetSplitMenuMode(item, 2);
    NSTimer *old = objc_getAssociatedObject(panel, &jqsSplitMenuTimerKey);
    [old invalidate];
    __weak _JQS573996df *weakItem = item;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES
                                                       block:^(NSTimer *t) {
        jqsSplitMenuSearchTick(weakItem, t);
    }];
    if (panel) {
        objc_setAssociatedObject(panel, &jqsSplitMenuTimerKey, timer,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void jqsHaptic(NSInteger style) {
    if (!jqsHapticLight) {
        jqsHapticLight = [[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleLight];
        jqsHapticMedium = [[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleMedium];
        jqsHapticHeavy = [[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleHeavy];
    }
    UIImpactFeedbackGenerator *generator =
        style == 2 ? jqsHapticHeavy : style == 1 ? jqsHapticMedium : jqsHapticLight;
    [generator impactOccurred];
    [generator prepare];
}

void jqsShowClip(_JQS573996df *item, BOOL show, UIImage *icon, NSString *label) {
    if (!item) {
        return;
    }
    UIView *clip = objc_getAssociatedObject(item, &jqsSplitClipKey);
    if (!show) {
        if (!clip) {
            return;
        }
        objc_setAssociatedObject(item, &jqsSplitClipKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView animateWithDuration:0.25 delay:0 options:4 animations:^{
            clip.alpha = 0;
        } completion:^(BOOL finished) {
            [clip removeFromSuperview];
        }];
        return;
    }
    UIView *content = item.content;
    if (!content) {
        return;
    }
    if (!clip) {
        clip = [UIView new];
        clip.userInteractionEnabled = NO;
        clip.clipsToBounds = YES;
        clip.layer.cornerCurve = kCACornerCurveContinuous;
        clip.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                UIViewAutoresizingFlexibleHeight;
        BOOL blurred = NO;
        if (content.clipsToBounds) {
            UIImage *shot = jqsSnapshotItem(item);
            UIImage *blurredImage = nil;
            if (shot.CGImage) {
                if (!jqsBlurContext) {
                    jqsBlurContext = [CIContext contextWithOptions:nil];
                }
                CIImage *image = [CIImage imageWithCGImage:shot.CGImage];
                image = [image imageByApplyingTransform:
                    CGAffineTransformMakeScale(0.15, 0.15)];
                CGRect extent = image.extent;
                image = [[image imageByClampingToExtent]
                    imageByApplyingGaussianBlurWithSigma:7.0];
                image = [image imageByCroppingToRect:extent];
                CGImageRef cg = [jqsBlurContext createCGImage:image fromRect:extent];
                if (cg) {
                    blurredImage = [UIImage imageWithCGImage:cg];
                    CGImageRelease(cg);
                }
            }
            if (blurredImage) {
                blurred = YES;
                UIImageView *background = [[UIImageView alloc] initWithImage:blurredImage];
                background.contentMode = UIViewContentModeScaleAspectFill;
                background.backgroundColor = [UIColor colorWithWhite:0.25 alpha:1.0];
                background.tag = 1;
                background.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                              UIViewAutoresizingFlexibleHeight;
                [clip addSubview:background];
                UIView *tint = [UIView new];
                tint.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.6];
                tint.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                        UIViewAutoresizingFlexibleHeight;
                [clip addSubview:tint];
            }
        }
        if (!blurred) {
            UIVisualEffectView *effect = [[UIVisualEffectView alloc]
                initWithEffect:[UIBlurEffect effectWithStyle:18]];
            effect.tag = 1;
            effect.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                      UIViewAutoresizingFlexibleHeight;
            [clip addSubview:effect];
        }
        UIView *container = [UIView new];
        container.tag = 4;
        container.bounds = CGRectMake(0, 0, 160.0, 110.0);
        container.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                     UIViewAutoresizingFlexibleRightMargin |
                                     UIViewAutoresizingFlexibleTopMargin |
                                     UIViewAutoresizingFlexibleBottomMargin;
        UIImageView *iconView = [UIImageView new];
        iconView.tag = 2;
        iconView.layer.cornerRadius = 13.0;
        iconView.layer.cornerCurve = kCACornerCurveContinuous;
        iconView.clipsToBounds = YES;
        iconView.layer.shadowOpacity = 0;
        [container addSubview:iconView];
        UILabel *labelView = [UILabel new];
        labelView.tag = 3;
        labelView.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        labelView.textColor = [UIColor whiteColor];
        labelView.textAlignment = NSTextAlignmentCenter;
        [container addSubview:labelView];
        [clip addSubview:container];
        clip.alpha = 0;
        objc_setAssociatedObject(item, &jqsSplitClipKey, clip,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView animateWithDuration:0.2 animations:^{
            clip.alpha = 1.0;
        }];
    }
    [clip.layer removeAnimationForKey:@"opacity"];
    clip.alpha = 1.0;
    BOOL attached = clip.superview == content;
    if (!attached) {
        [content addSubview:clip];
        if (item.splitRole == 0 && item.clip.superview == content) {
            clip.frame = item.clip.frame;
        } else {
            clip.frame = content.bounds;
        }
        if (content.clipsToBounds) {
            clip.frame = CGRectInset(content.bounds, -40.0, -40.0);
        }
    }
    [content bringSubviewToFront:clip];
    clip.layer.cornerRadius = item.splitRole == 0
        ? item.clip.layer.cornerRadius : 26.0;
    UIImageView *iconView = [clip viewWithTag:2];
    if (icon) {
        iconView.image = icon;
    }
    UILabel *labelView = [clip viewWithTag:3];
    labelView.text = label;
    labelView.hidden = label.length == 0;
    iconView.frame = CGRectMake(52.0, label.length ? 12.0 : 27.0, 56.0, 56.0);
    labelView.frame = CGRectMake(0, 74.0, 160.0, 22.0);
    UIView *container = [clip viewWithTag:4];
    if (!attached) {
        container.center = CGPointMake(clip.bounds.size.width * 0.5,
                                       clip.bounds.size.height * 0.5);
    }
    CGRect converted = [clip convertRect:clip.bounds toView:item.window];
    double ratio = MAX(converted.size.width, converted.size.height) /
                   MAX(MAX(clip.bounds.size.width, clip.bounds.size.height), 1.0);
    CGAffineTransform transform = item.window ? item.window.transform
                                              : CGAffineTransformMake(0, 0, 0, 0, 0, 0);
    double scale = hypot(transform.a, transform.b);
    if (scale <= 0.01) {
        scale = 1.0;
    }
    double factor = MAX(0.05, ratio * scale);
    container.transform = CGAffineTransformMakeScale(1.0 / factor, 1.0 / factor);
}

void jqsApplySplitFrame(CGRect frame, _JQS573996df *item) {
    UIWindow *window = item.window;
    if (!window) {
        return;
    }
    CGAffineTransform transform = jqsOrientationTransform(jqsOrientation);
    CGRect applied = CGRectApplyAffineTransform(frame, transform);
    applied = jqsConvertRectToWindow(applied, window);
    CGRect padded = CGRectInset(applied, -28.0, -28.0);
    window.transform = CGAffineTransformIdentity;
    window.bounds = CGRectMake(0, 0, padded.size.width, padded.size.height);
    window.center = CGPointMake(CGRectGetMidX(padded), CGRectGetMidY(padded));
    item.content.transform = CGAffineTransformIdentity;
    item.content.bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    item.content.center = CGPointMake(applied.size.width * 0.5 + 28.0,
                                      applied.size.height * 0.5 + 28.0);
    CGAffineTransform contentTransform = jqsOrientationTransform(jqsOrientation);
    contentTransform.a = round(contentTransform.a);
    contentTransform.b = round(contentTransform.b);
    contentTransform.c = round(contentTransform.c);
    contentTransform.d = round(contentTransform.d);
    contentTransform.tx = 0;
    contentTransform.ty = 0;
    item.content.transform = contentTransform;
}

void jqsResetSplitClips(_JQS573996df *item, _JQS573996df *other) {
    for (id each in @[item ?: [NSNull null], other ?: [NSNull null]]) {
        if ([each isKindOfClass:[_JQS573996df class]]) {
            _JQS573996df *entry = each;
            entry.content.clipsToBounds = NO;
            entry.content.layer.cornerRadius = 0;
        }
    }
}

void jqsSwapSplitRoles(BOOL animated) {
    if (!jqsSplitTopBundleId || !jqsSplitBottomBundleId) {
        return;
    }
    NSString *pair = [NSString stringWithFormat:@"%@|%@", jqsSplitTopBundleId, jqsSplitBottomBundleId];
    jqsSyncSplitClipPair(pair, jqsPairKey(jqsSplitBottomBundleId, jqsSplitTopBundleId));
    NSString *top = jqsSplitTopBundleId;
    jqsSplitTopBundleId = jqsSplitBottomBundleId;
    jqsSplitBottomBundleId = top;
    jqsSplitRatioCurrent = 1.0 - jqsSplitRatioCurrent;
    if (jqsSplitMiniRole != 0) {
        jqsSplitMiniRole = 3 - jqsSplitMiniRole;
    }
    if (jqsFocusedSplitRole == 1 || jqsFocusedSplitRole == 2) {
        jqsFocusedSplitRole = 3 - jqsFocusedSplitRole;
    }
    for (NSInteger i = 1; i < 3; i++) {
        _JQS573996df *item = jqsSplitItem(i);
        item.splitRole = i;
        jqsUpdateSceneSettings(item);
    }
    if (animated) {
        [UIView animateWithDuration:0.3 animations:^{
            jqsLayoutSplitWindows();
        }];
    } else {
        [UIView performWithoutAnimation:^{
            jqsLayoutSplitWindows();
        }];
    }
}


void jqsSyncSplitClipPair(NSString *pair, NSString *clipId) {
    NSString *existing = jqsSplitClipIdForPair(pair);
    if (!clipId || !existing) {
        return;
    }
    if (!jqsSplitClipIdForPair(clipId)) {
        jqsSetSplitClipId(pair, nil);
        jqsSetSplitClipId(clipId, existing);
        @try {
            id clip = jqsWebClipWithId(existing);
            [clip setValue:jqsSplitPairURL(clipId) forKey:@"pageURL"];
            SEL sel = NSSelectorFromString(jqsUpdateOnDiskSelector());
            ((void (*)(id, SEL))objc_msgSend)(clip, sel);
        } @catch (NSException *exception) {
        }
        jqsSyncWebClip(clipId, existing, YES);
    } else {
        jqsRemoveSplitClip(pair, YES);
        dispatch_async(dispatch_get_main_queue(), ^{
            jqsSyncSplitWebClip();
        });
    }
}

NSString *jqsSplitClipIdForPair(NSString *pair) {
    id value = nil;
    if (pair) {
        value = [[NSUserDefaults standardUserDefaults]
            dictionaryForKey:@"hxsSplitClips"][pair];
    }
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
        return value;
    }
    return nil;
}

void jqsRemoveSplitClip(NSString *pair, BOOL force) {
    NSString *clipId = jqsSplitClipIdForPair(pair);
    if (!clipId) {
        return;
    }
    if (!jqsSplitClipIsShown(clipId)) {
        jqsSetSplitClipId(pair, nil);
    }
    if (!jqsSplitClipPending) {
        jqsSplitClipPending = [NSMutableSet set];
    }
    [jqsSplitClipPending addObject:clipId];
    jqsCleanupSplitClip(clipId, force, 0);
}

static NSString *jqsHostRecoveryPair;
static NSString *jqsHostEstablishedPair;
static NSString *jqsHostRecoverySuppressedPair;
static NSInteger jqsHostRecoveryStage;
static NSInteger jqsHostRecoveryPolls;
static NSInteger jqsHostDropEpisodes;
static double jqsHostRecoveryNextAt;
static double jqsHostRecoveryDeadline;
static double jqsHostRecoveryStartedAt;
static BOOL jqsHostRecoveryLaunching;

static void jqsHostRecoveryClearEpisode(void) {
    jqsHostRecoveryPair = nil;
    jqsHostRecoveryStage = 0;
    jqsHostRecoveryPolls = 0;
    jqsHostRecoveryNextAt = 0;
    jqsHostRecoveryDeadline = 0;
    jqsHostRecoveryStartedAt = 0;
}

static void jqsHostRecoveryBegin(NSString *pair, NSInteger stage, double delay,
                                BOOL fresh) {
    double now = CACurrentMediaTime();
    jqsHostRecoveryPair = [pair copy];
    jqsHostRecoveryStage = stage;
    jqsHostRecoveryPolls = 0;
    jqsHostRecoveryStartedAt = now;
    jqsHostRecoveryNextAt = now + delay;
    jqsHostRecoveryDeadline = now + 10.0;
    if (fresh) {
        jqsHostDropEpisodes = 0;
    }
}

void jqsResetSplitHostLaunchRetries(void) {
    jqsHostRecoveryClearEpisode();
    jqsHostDropEpisodes = 0;
    jqsHostRecoverySuppressedPair = nil;
}

void jqsHostRecoverySuppressPair(NSString *top, NSString *bottom) {
    if (!top || !bottom) {
        return;
    }
    NSString *pair = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId);
    BOOL sameSet = pair &&
        (([top isEqualToString:jqsSplitTopBundleId] &&
          [bottom isEqualToString:jqsSplitBottomBundleId]) ||
         ([top isEqualToString:jqsSplitBottomBundleId] &&
          [bottom isEqualToString:jqsSplitTopBundleId]));
    if (!sameSet) {
        pair = jqsPairKey(top, bottom);
    }
    jqsHostRecoverySuppressedPair = [pair copy];
    if ([jqsHostRecoveryPair isEqualToString:pair]) {
        jqsHostRecoveryClearEpisode();
    }
    if ([jqsHostEstablishedPair isEqualToString:pair]) {
        jqsHostEstablishedPair = nil;
    }
}

void jqsHostRecoveryEstablished(void) {
    NSString *pair = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId);
    if (pair) {
        jqsHostEstablishedPair = [pair copy];
    }
    jqsHostRecoverySuppressedPair = nil;
    jqsHostRecoveryClearEpisode();
}

static id jqsHostIconModel(void) {
    @try {
        Class cls = NSClassFromString(jqsSBIconControllerClassName());
        if (![cls respondsToSelector:@selector(sharedInstance)]) {
            return nil;
        }
        id controller = ((id (*)(id, SEL))objc_msgSend)(cls,
                                                         @selector(sharedInstance));
        return jqsValueForKeySafe(controller, @"model");
    } @catch (NSException *exception) {
        return nil;
    }
}

static id jqsHostBookmarkIcon(NSString *clipId) {
    @try {
        id model = jqsHostIconModel();
        SEL sel = NSSelectorFromString(jqsBookmarkIconSelectorName());
        if (!clipId || ![model respondsToSelector:sel]) {
            return nil;
        }
        return ((id (*)(id, SEL, id))objc_msgSend)(model, sel, clipId);
    } @catch (NSException *exception) {
        return nil;
    }
}

static BOOL jqsRegisterHostBookmarkIcon(NSString *clipId) {
    @try {
        id model = jqsHostIconModel();
        if (!clipId || !model) {
            return NO;
        }
        static const uint8_t visibilityCipher[] = {247, 86, 150, 199, 41, 156,
            247, 47, 149, 199, 51, 125, 193, 40, 112, 140, 23, 76, 188, 242,
            103, 182, 250, 85, 186, 242, 57, 144, 202, 59, 99, 225, 5, 116,
            177, 75, 72, 166, 26, 73, 185, 229, 110, 136, 255, 52, 204};
        SEL visibilitySelector = NSSelectorFromString(
            jqsDecodeObfuscated(visibilityCipher, 47, -0x51, 0x84));
        if ([model respondsToSelector:visibilitySelector]) {
            id visible = jqsValueForKeySafe(model, @"visibleIconTags");
            id hidden = jqsValueForKeySafe(model, @"hiddenIconTags");
            ((void (*)(id, SEL, id, id))objc_msgSend)(
                model, visibilitySelector, visible, hidden);
        }
        id icon = jqsHostBookmarkIcon(clipId);
        if (!icon) {
            id clip = jqsWebClipWithId(clipId);
            static const uint8_t addCipher[] = {17, 247, 210, 155, 147, 112,
                41, 8, 233, 217, 165, 184, 119, 88, 52, 59, 207, 177, 177,
                108, 78, 12, 30, 252, 200, 225};
            SEL addSelector = NSSelectorFromString(
                jqsDecodeObfuscated(addCipher, 26, 0x23, 0x70));
            if (clip && [model respondsToSelector:addSelector]) {
                icon = ((id (*)(id, SEL, id))objc_msgSend)(model, addSelector,
                                                            clip);
            }
        }
        if (!icon) {
            icon = jqsHostBookmarkIcon(clipId);
        }
        return icon != nil;
    } @catch (NSException *exception) {
        return NO;
    }
}

BOOL jqsSyncSplitWebClip(void) {
    // 0.7.20：分屏不再创建主屏幕「分屏记录」webclip（就是桌面上那个「A | B」图标）。
    // 上下分屏本来由两个浮窗承载，这里只标记状态已同步，避免看门狗反复去拉起剪辑。
    jqsSplitHostSynced = YES;
    jqsSplitHostActive = YES;
    jqsSplitHostSyncPending = NO;
    jqsSplitHostSyncAt = CACurrentMediaTime();
    jqsPendingSplitPairId = nil;
    if (jqsSplitTopBundleId && jqsSplitBottomBundleId) {
        jqsHostEstablishedPair = [jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId) copy];
        jqsHostRecoveryClearEpisode();
    }
    if (!jqsSplitWatchdogStarted) {
        jqsSplitWatchdogStarted = YES;
        jqsSplitWindowCount = 1;
        jqsSplitWatchdogStamp = CACurrentMediaTime();
        [NSThread detachNewThreadWithBlock:^{
            jqsSplitWatchdog();
        }];
    }
    // 0.7.33：真正不再创建「A | B」那个主屏幕图标。
    // 0.7.20 只把这里的注释改了，下面仍会 jqsEnsureSplitWebClip(pair) 造一个 webclip，
    // 于是每开一次上下分屏桌面就多一个图标。现在彻底不造、也不去激活剪辑：
    // 分屏由两个浮窗承载，状态标记为已同步即可。
    return YES;
}

static BOOL jqsRelaunchSplitHost(void) {
    jqsPendingSplitPairId = nil;
    jqsHostRecoveryLaunching = YES;
    BOOL launched = jqsSyncSplitWebClip();
    jqsHostRecoveryLaunching = NO;
    return launched;
}

BOOL jqsHostRecoveryProtects(void) {
    if (!jqsSplitTopBundleId || !jqsSplitBottomBundleId) {
        return NO;
    }
    if (jqsOpeningSplitPair) {
        return YES;
    }
    NSString *pair = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId);
    if ([jqsHostRecoverySuppressedPair isEqualToString:pair]) {
        return NO;
    }
    double now = CACurrentMediaTime();
    if (jqsSplitHostActive) {
        if ([jqsHostRecoveryPair isEqualToString:pair]) {
            jqsHostEstablishedPair = [pair copy];
            jqsHostRecoveryClearEpisode();
        }
        return NO;
    }
    if ([jqsHostRecoveryPair isEqualToString:pair]) {
        if (now < jqsHostRecoveryDeadline) {
            if (jqsSplitGestureArmed &&
                jqsSplitGestureTime > jqsHostRecoveryStartedAt) {
                jqsHostRecoveryClearEpisode();
                jqsHostEstablishedPair = nil;
                return NO;
            }
            return YES;
        }
        jqsHostRecoveryClearEpisode();
        jqsHostEstablishedPair = nil;
        if ([jqsPendingSplitPairId isEqualToString:pair]) {
            jqsPendingSplitPairId = nil;
        }
        return NO;
    }
    if (![jqsHostEstablishedPair isEqualToString:pair]) {
        return NO;
    }
    if (jqsHostDropEpisodes >= 3) {
        jqsHostEstablishedPair = nil;
        return NO;
    }
    if (jqsIsSwitcherVisible() || jqsSplitCardBundleId) {
        return NO;
    }
    if (jqsSplitGestureArmed && now - jqsSplitGestureTime < 3.0) {
        return NO;
    }
    _JQS573996df *topItem = jqsSplitItem(1);
    _JQS573996df *bottomItem = jqsSplitItem(2);
    if (!topItem || !bottomItem || topItem.splitAway || bottomItem.splitAway) {
        return NO;
    }
    if (jqsSplitGestureArmed &&
        !jqsAppIsForeground(jqsSplitTopBundleId) &&
        !jqsAppIsForeground(jqsSplitBottomBundleId)) {
        return NO;
    }
    jqsHostDropEpisodes++;
    double delay = 0.6;
    if ([jqsPendingSplitPair() isEqualToString:pair]) {
        double remain = jqsPendingSplitPairTime + 2.5 - now;
        if (remain > delay) {
            delay = remain;
        }
    }
    jqsHostRecoveryBegin(pair, 0, delay, NO);
    return YES;
}

BOOL jqsRetrySplitHostLaunch(void) {
    if (!jqsHostRecoveryProtects()) {
        return NO;
    }
    if (jqsOpeningSplitPair || jqsIsSwitcherVisible() || jqsSplitCardBundleId) {
        return YES;
    }
    double now = CACurrentMediaTime();
    if (now < jqsHostRecoveryNextAt) {
        return YES;
    }
    NSString *pair = [jqsHostRecoveryPair copy];
    if (!pair) {
        return YES;
    }
    NSInteger stage = jqsHostRecoveryStage;
    NSString *clipId = jqsSplitClipIdForPair(pair);
    if (stage == 1) {
        if (clipId) {
            jqsRegisterHostBookmarkIcon(clipId);
        }
        jqsRelaunchSplitHost();
        if (![jqsHostRecoveryPair isEqualToString:pair]) {
            return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
        }
        jqsHostRecoveryStage = 2;
        jqsHostRecoveryPolls = 0;
        jqsHostRecoveryNextAt = now + 0.6;
    } else if (stage == 2) {
        if (jqsHostRecoveryPolls == 0) {
            jqsNoteInstalledWebClipsChanged();
        }
        jqsHostRecoveryPolls++;
        id icon = clipId ? jqsHostBookmarkIcon(clipId) : nil;
        if (icon || jqsHostRecoveryPolls >= 5) {
            if (!icon && clipId) {
                jqsRegisterHostBookmarkIcon(clipId);
            }
            jqsRelaunchSplitHost();
            if (![jqsHostRecoveryPair isEqualToString:pair]) {
                return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
            }
            jqsHostRecoveryStage = 3;
            jqsHostRecoveryNextAt = now + 0.6;
        } else {
            jqsHostRecoveryNextAt = now + 0.1;
        }
    } else if (stage == 3) {
        id icon = clipId ? jqsHostBookmarkIcon(clipId) : nil;
        BOOL known = jqsAppIsForeground(jqsSplitTopBundleId) ||
                     jqsAppIsForeground(jqsSplitBottomBundleId);
        if (icon && known) {
            jqsSimulateHomePress();
            jqsHostRecoveryStage = 4;
            jqsHostRecoveryNextAt = now + 0.8;
        } else {
            if (clipId) {
                jqsRegisterHostBookmarkIcon(clipId);
            }
            jqsRelaunchSplitHost();
            if (![jqsHostRecoveryPair isEqualToString:pair]) {
                return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
            }
            jqsHostRecoveryStage = 5;
            jqsHostRecoveryNextAt = now + 2.2;
        }
    } else if (stage == 4) {
        jqsRelaunchSplitHost();
        if (![jqsHostRecoveryPair isEqualToString:pair]) {
            return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
        }
        jqsHostRecoveryStage = 5;
        jqsHostRecoveryNextAt = now + 2.2;
    } else if (stage == 5) {
        jqsRelaunchSplitHost();
        if (![jqsHostRecoveryPair isEqualToString:pair]) {
            return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
        }
        jqsHostRecoveryStage = 6;
        jqsHostRecoveryNextAt = now + 2.5;
    } else if (stage == 6) {
        jqsRelaunchSplitHost();
        if (![jqsHostRecoveryPair isEqualToString:pair]) {
            return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
        }
        jqsHostRecoveryStage = 7;
        jqsHostRecoveryNextAt = jqsHostRecoveryDeadline;
    } else if (stage == 0) {
        jqsRelaunchSplitHost();
        if (![jqsHostRecoveryPair isEqualToString:pair]) {
            return jqsSplitHostActive || !jqsSplitTopBundleId ? NO : YES;
        }
        jqsHostRecoveryStage = 1;
        jqsHostRecoveryNextAt = now + 0.6;
    } else {
        jqsHostRecoveryNextAt = jqsHostRecoveryDeadline;
    }
    return YES;
}

void jqsSetSplitClipId(NSString *pair, NSString *clipId) {
    NSMutableDictionary *clips = [[[NSUserDefaults standardUserDefaults]
        dictionaryForKey:@"hxsSplitClips"] mutableCopy];
    if (!clips) {
        clips = [NSMutableDictionary dictionary];
    }
    if (clipId) {
        clips[pair] = clipId;
    } else {
        [clips removeObjectForKey:pair];
    }
    [[NSUserDefaults standardUserDefaults] setObject:clips forKey:@"hxsSplitClips"];
}

id jqsWebClipWithId(NSString *clipId) {
    static const uint8_t cipher[] = {57, 210, 157, 156, 74, 20, 234, 220, 148};
    Class cls = NSClassFromString(jqsDecodeObfuscated(cipher, 9, 0x2f, 0x6c));
    SEL sel = @selector(webClipWithIdentifier:);
    if (clipId && [cls respondsToSelector:sel]) {
        return [cls performSelector:sel withObject:clipId];
    }
    return nil;
}

NSURL *jqsSplitPairURL(NSString *pair) {
    NSArray *parts = [pair componentsSeparatedByString:@"|"];
    if (parts.count != 2) {
        return nil;
    }
    if (jqsLocalServerOnce != -1) {
        jqsEnsureLocalServerStarted();
    }
    unsigned port = 18094;
    if (!jqsLocalServerStarted) {
        char name[5] = {'p', 'o', 'r', 't', 0};
        SEL sel = NSSelectorFromString([NSString stringWithUTF8String:name]);
        memset(name, 0, sizeof(name));
        id server = nil;
        if ([server respondsToSelector:sel]) {
            port = (unsigned)((NSInteger (*)(id, SEL))objc_msgSend)(server, sel);
        }
    }
    NSString *urlString = [NSString stringWithFormat:@"http://127.0.0.1:%u%@", port,
                           @"/hxssplit"];
    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"top" value:parts[0]],
        [NSURLQueryItem queryItemWithName:@"bottom" value:parts[1]],
        [NSURLQueryItem queryItemWithName:@"v" value:@"2"],
    ];
    return components.URL;
}

NSString *jqsUpdateOnDiskSelector(void) {
    static const uint8_t cipher[] = {35, 65, 104, 134, 182, 248, 55, 61, 106, 96,
        151, 212};
    return jqsDecodeObfuscated(cipher, 12, -0x25, 0x56);
}

void jqsSyncWebClip(NSString *pair, NSString *clipId, BOOL reload) {
    id clip = jqsWebClipWithId(clipId);
    if (!clip) {
        return;
    }
    @try {
        NSArray *parts = [pair componentsSeparatedByString:@"|"];
        NSString *currentTitle = [clip valueForKey:@"title"];
        NSString *title = jqsSplitClipTitle(pair, clipId, currentTitle);
        BOOL changed = ![title isEqualToString:currentTitle ?: @""];
        if (changed) {
            [clip setValue:title forKey:@"title"];
        }
        NSURL *currentURL = [clip valueForKey:@"pageURL"];
        NSURL *url = jqsSplitPairURL(pair);
        if (url && [currentURL isKindOfClass:[NSURL class]]) {
            BOOL same = [currentURL.port isEqual:url.port] &&
                        [currentURL.query containsString:@"v=2"];
            if (!same) {
                [clip setValue:url forKey:@"pageURL"];
                changed = YES;
            }
        }
        if (!reload || parts.count != 2) {
            if (!changed) {
                return;
            }
        } else {
            SEL sel = NSSelectorFromString(jqsSetIconImageSelector());
            UIImage *icon = jqsSplitClipIcon(jqsAppIcon(parts[0]), jqsAppIcon(parts[1]));
            ((void (*)(id, SEL, id, BOOL))objc_msgSend)(clip, sel, icon, NO);
        }
        SEL update = NSSelectorFromString(jqsUpdateOnDiskSelector());
        ((void (*)(id, SEL))objc_msgSend)(clip, update);
        Class coordinatorClass = NSClassFromString(jqsSBIconControllerClassName());
        id model = jqsValueForKeySafe([(id)coordinatorClass sharedInstance], @"model");
        SEL itemSel = NSSelectorFromString(jqsBookmarkIconSelectorName());
        id item = nil;
        if ([model respondsToSelector:itemSel]) {
            item = ((id (*)(id, SEL, id))objc_msgSend)(model, itemSel, clipId);
        }
        SEL clipSel = NSSelectorFromString(jqsWebClipKeyName());
        if ([item respondsToSelector:clipSel]) {
            id otherClip = [item valueForKey:@"webClip"];
            if (otherClip && otherClip != clip) {
                if (![[otherClip valueForKey:@"title"] isEqual:title]) {
                    [otherClip setValue:title forKey:@"title"];
                }
                if (reload) {
                    SEL sel = NSSelectorFromString(jqsSetIconImageSelector());
                    UIImage *icon = jqsSplitClipIcon(jqsAppIcon(parts[0]),
                                                    jqsAppIcon(parts[1]));
                    ((void (*)(id, SEL, id, BOOL))objc_msgSend)(otherClip, sel, icon, NO);
                }
            }
        }
        if (item) {
            char name[17] = "activeDataSource";
            SEL activeSel = NSSelectorFromString([NSString stringWithUTF8String:name]);
            memset(name, 0, sizeof(name));
            id dataSource = nil;
            if ([item respondsToSelector:activeSel]) {
                dataSource = [item valueForKey:@"activeDataSource"];
            }
            static const uint8_t cipher1[] = {48, 24, 18, 240, 238, 219, 250, 207, 201,
                234, 212, 200, 162, 153, 190, 173, 173, 133, 136, 176, 146, 102, 74, 120,
                118, 112, 66, 73};
            SEL noteSel = NSSelectorFromString(jqsDecodeObfuscated(cipher1, 28, 7, 0x6f));
            if ([dataSource respondsToSelector:noteSel]) {
                ((void (*)(id, SEL))objc_msgSend)(dataSource, noteSel);
            }
            static const uint8_t cipher2[] = {124, 14, 242, 174, 114, 21, 242, 186, 98,
                62, 224, 134, 158, 72, 24, 229, 156, 69, 31, 201, 130, 96, 8, 250, 152,
                112, 52, 252, 168, 105, 8, 232, 167, 82, 88, 22, 216, 149, 85, 39, 200,
                135, 75, 88};
            SEL reloadSel = NSSelectorFromString(jqsDecodeObfuscated(cipher2, 44, 0x3d, 0x23));
            if ([item respondsToSelector:reloadSel]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(item, reloadSel, reload);
            }
        }
        jqsNoteInstalledWebClipsChanged();
    } @catch (NSException *exception) {
    }
}

BOOL jqsSplitClipIsShown(NSString *clipId) {
    if (!clipId) {
        return NO;
    }
    return [[[NSUserDefaults standardUserDefaults]
        arrayForKey:@"hxsSplitShownClips"] containsObject:clipId];
}

void jqsCleanupSplitClip(NSString *clipId, BOOL force, int attempt) {
    if (attempt < 30 && force) {
        if ([jqsForegroundWebClipId() isEqualToString:clipId] ||
            jqsSwitcherTransitioning()) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300000000),
                           dispatch_get_main_queue(), ^{
                jqsCleanupSplitClip(clipId, force, attempt + 1);
            });
            return;
        }
    }
    [jqsSplitClipPending removeObject:clipId];
    NSString *pair = jqsPairKey(jqsSplitTopBundleId, jqsSplitBottomBundleId);
    if ([jqsSplitClipIdForPair(pair) isEqualToString:clipId]) {
        return;
    }
    if (force) {
        for (id layout in jqsSwitcherAppLayouts()) {
            if ([jqsWebClipIdFromLayout(layout) isEqualToString:clipId]) {
                jqsDeleteAppLayout(layout);
                break;
            }
        }
    }
    if (!jqsSplitClipIsShown(clipId)) {
        id clip = jqsWebClipWithId(clipId);
        static const uint8_t cipher[] = {220, 28, 41, 96, 172, 192, 54, 73, 105,
            188, 216, 14, 65, 150};
        SEL sel = NSSelectorFromString(jqsDecodeObfuscated(cipher, 14, -0x35, 0xae));
        if ([clip respondsToSelector:sel]) {
            ((void (*)(id, SEL))objc_msgSend)(clip, sel);
        }
        jqsNoteInstalledWebClipsChanged();
    }
}


NSString *jqsForegroundWebClipId(void) {
    id workspace = jqsSceneManager();
    id state = [(id)workspace currentLayoutState];
    return jqsExtractWebClipId(state);
}

BOOL jqsSwitcherTransitioning(void) {
    Class workspaceClass = NSClassFromString(jqsSBMainWorkspaceName());
    id workspace = nil;
    if ([workspaceClass respondsToSelector:@selector(sharedInstance)]) {
        workspace = [(id)NSClassFromString(jqsSBMainWorkspaceName()) sharedInstance];
    }
    id current = jqsValueForKeySafe(workspace, @"currentTransaction");
    id coordinator = [(id)NSClassFromString(jqsSBMainSwitcherCoordinatorName())
        sharedInstance];
    id gesture = jqsValueForKeySafe(coordinator, @"activeGestureTransaction");
    BOOL active = current != nil || gesture != nil;
    if (jqsSwitcherTransitionActive != active) {
        jqsSwitcherTransitionActive = active;
    }
    return active;
}

NSArray *jqsSwitcherAppLayouts(void) {
    SEL sel = NSSelectorFromString(jqsAppLayoutsSelectorName());
    id model = jqsMainSwitcherModel();
    id layouts = nil;
    if ([model respondsToSelector:sel]) {
        layouts = ((id (*)(id, SEL, BOOL))objc_msgSend)(model, sel, NO);
    }
    if (![layouts isKindOfClass:[NSArray class]]) {
        layouts = @[];
    }
    return layouts;
}

NSString *jqsWebClipIdFromLayout(id layout) {
    id items = jqsValueForKeySafe(layout, @"allItems");
    if ([items isKindOfClass:[NSArray class]] && [items count] == 1) {
        id item = [items firstObject];
        if ([jqsValueForKeySafe(item, @"bundleIdentifier")
                isEqual:@"com.apple.webapp"]) {
            id identifier = jqsValueForKeySafe(item, @"uniqueIdentifier");
            if ([identifier isKindOfClass:[NSString class]]) {
                NSString *prefix = [@"com.apple.webapp" stringByAppendingString:@"-"];
                NSRange range = [identifier rangeOfString:prefix];
                if (range.location != NSNotFound) {
                    return [identifier substringFromIndex:
                        range.location + range.length];
                }
            }
            return nil;
        }
    }
    return nil;
}

void jqsDeleteAppLayout(id layout) {
    id coordinator = [(id)NSClassFromString(jqsSBMainSwitcherCoordinatorName())
        sharedInstance];
    static const uint8_t cipher[] = {174, 204, 228, 2, 50, 64, 69, 147, 178, 237,
        225, 38, 81, 104, 136, 157, 213, 235, 60, 62, 69, 101, 152, 178, 203, 216,
        4, 42, 67, 55};
    SEL sel = NSSelectorFromString(jqsDecodeObfuscated(cipher, 30, -0x21, -0x36));
    if ([coordinator respondsToSelector:sel]) {
        @try {
            id item = [jqsValueForKeySafe(layout, @"allItems") firstObject];
            ((void (*)(id, SEL, id))objc_msgSend)(coordinator, sel, item);
        } @catch (NSException *exception) {
        }
    }
}

void jqsNoteInstalledWebClipsChanged(void) {
    static const uint8_t cipher[] = {157, 93, 5, 213, 166, 64, 30, 216, 138, 70,
        5, 205, 131, 113, 0, 198, 160, 78, 8, 208, 172, 90, 52, 248, 152, 114, 56,
        246, 176, 115};
    SEL sel = NSSelectorFromString(jqsDecodeObfuscated(cipher, 30, 0x3f, -0xd));
    UIApplication *app = [UIApplication sharedApplication];
    if ([app respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(app, sel);
    }
}

NSString *jqsExtractWebClipId(id layoutState) {
    NSString *description = jqsLayoutStateDescription(layoutState);
    if (!description) {
        return nil;
    }
    NSString *prefix = [@"com.apple.webapp" stringByAppendingString:@"-"];
    NSRange range = [description rangeOfString:prefix];
    if (range.location == NSNotFound) {
        return nil;
    }
    if (!jqsHexCharacterSet) {
        jqsHexCharacterSet = [NSCharacterSet
            characterSetWithCharactersInString:@"0123456789ABCDEFabcdef-"];
    }
    NSUInteger start = range.location + range.length;
    if (start >= description.length) {
        return nil;
    }
    NSUInteger end = start;
    while (end < description.length &&
           [jqsHexCharacterSet characterIsMember:
               [description characterAtIndex:end]]) {
        end++;
    }
    if (end == start) {
        return nil;
    }
    return [description substringWithRange:NSMakeRange(start, end - start)];
}

NSString *jqsLayoutStateDescription(id layoutState) {
    if (![NSThread isMainThread]) {
        id elements = nil;
        if ([layoutState respondsToSelector:@selector(elements)]) {
            elements = [(id)layoutState elements];
        }
        return [elements description];
    }
    double now = CACurrentMediaTime();
    if (layoutState && jqsLayoutStateCacheKey == layoutState &&
        now - jqsLayoutStateCacheTime < 0.03) {
        return jqsLayoutStateCacheText;
    }
    id elements = nil;
    if ([layoutState respondsToSelector:@selector(elements)]) {
        elements = [(id)layoutState elements];
    }
    jqsLayoutStateCacheKey = layoutState;
    jqsLayoutStateCacheText = [elements description];
    jqsLayoutStateCacheTime = now;
    return jqsLayoutStateCacheText;
}

NSString *jqsSBMainWorkspaceName(void) {
    static const uint8_t cipher[] = {200, 12, 76, 213, 14, 116, 154, 239, 65,
        141, 234, 60, 158, 209, 0};
    return jqsDecodeObfuscated(cipher, 15, -0x4d, 0x9b);
}

id jqsValueForKeySafe(id object, NSString *key) {
    SEL sel = NSSelectorFromString(key);
    if (![object respondsToSelector:sel]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(object, sel);
}

NSString *jqsSBMainSwitcherCoordinatorName(void) {
    static const uint8_t cipher[] = {94, 196, 178, 25, 152, 4, 176, 43, 188, 58,
        164, 40, 220, 64, 232, 75, 243, 98, 253, 103, 237, 150, 22, 158, 38, 177,
        56, 162, 45, 171, 85, 213, 89, 201, 109};
    return jqsDecodeObfuscated(cipher, 35, 0x79, 0xd);
}

NSString *jqsAppLayoutsSelectorName(void) {
    static const uint8_t cipher[] = {95, 193, 84, 219, 107, 4, 159, 22, 162, 58,
        245, 65, 193, 121, 253, 159, 7, 143, 51, 143, 83, 201, 68, 246, 104, 56,
        156, 47, 158, 36, 193, 68, 235, 101, 247, 205};
    return jqsDecodeObfuscated(cipher, 36, 0x73, 0x3e);
}

id jqsMainSwitcherModel(void) {
    id coordinator = [(id)NSClassFromString(jqsSBMainSwitcherCoordinatorName())
        sharedInstance];
    @try {
        return [coordinator valueForKey:@"_mainSwitcherModel"];
    } @catch (NSException *exception) {
        return nil;
    }
}

NSString *jqsEnsureSplitWebClip(NSString *pair) {
    NSString *clipId = jqsSplitClipIdForPair(pair);
    if (clipId) {
        NSString *path = [NSString stringWithFormat:
            @"/var/mobile/Library/WebClips/%@.webclip", clipId];
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            jqsSyncSplitClipOnce(pair, clipId);
            return clipId;
        }
    }
    NSArray *parts = [pair componentsSeparatedByString:@"|"];
    if (parts.count != 2) {
        return nil;
    }
    NSString *reversed = jqsPairKey(parts[1], parts[0]);
    NSString *reversedId = jqsSplitClipIdForPair(reversed);
    if (reversedId && !jqsSplitClipIsShown(reversedId)) {
        NSString *path = [NSString stringWithFormat:
            @"/var/mobile/Library/WebClips/%@.webclip", reversedId];
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            jqsSetSplitClipId(pair, nil);
            jqsSyncSplitClipPair(reversed, pair);
            return reversedId;
        }
    }
    @try {
        clipId = [[[NSUUID UUID] UUIDString]
            stringByReplacingOccurrencesOfString:@"-" withString:@""];
        id clip = jqsWebClipWithId(clipId);
        if (!clip) {
            return nil;
        }
        [clip setValue:jqsSplitPairURL(pair) forKey:@"pageURL"];
        [clip setValue:jqsSplitClipTitle(pair, clipId, nil) forKey:@"title"];
        static const uint8_t cipher1[] = {12, 159, 1, 182, 30, 138, 13, 143, 52, 160,
            40, 173, 45, 132};
        SEL fullScreen = NSSelectorFromString(jqsDecodeObfuscated(cipher1, 14, 0x7b, 0x7f));
        ((void (*)(id, SEL, BOOL))objc_msgSend)(clip, fullScreen, YES);
        SEL iconSel = NSSelectorFromString(jqsSetIconImageSelector());
        UIImage *icon = jqsSplitClipIcon(jqsAppIcon(parts[0]), jqsAppIcon(parts[1]));
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(clip, iconSel, icon, NO);
        static const uint8_t cipher2[] = {209, 47, 109, 210, 42, 108, 251, 49, 78,
            220, 19, 96};
        SEL create = NSSelectorFromString(jqsDecodeObfuscated(cipher2, 12, -0x55, 0xb2));
        BOOL created = ((BOOL (*)(id, SEL))objc_msgSend)(clip, create);
        if (!created) {
            return nil;
        }
        jqsSetSplitClipId(pair, clipId);
        if (!jqsSplitClipSynced) {
            jqsSplitClipSynced = [NSMutableSet set];
        }
        [jqsSplitClipSynced addObject:clipId];
        jqsNoteInstalledWebClipsChanged();
        return clipId;
    } @catch (NSException *exception) {
        return nil;
    }
}

NSString *jqsPendingSplitPair(void) {
    if (!jqsPendingSplitPairId || CACurrentMediaTime() - jqsPendingSplitPairTime >= 2.5) {
        return nil;
    }
    return jqsPendingSplitPairId;
}

void jqsSetPendingSplitPair(NSString *pair) {
    jqsPendingSplitPairId = pair;
    jqsPendingSplitPairTime = CACurrentMediaTime();
}

void jqsSplitWatchdog(void) {
    BOOL wasActive = NO;
    double lastActive = 0;
    double lastReload = -1000.0;
    BOOL counted;
    BOOL reloaded;
    double activeSince;
    double now = 0;
nextRound:
    counted = NO;
    reloaded = NO;
    activeSince = lastActive;
    while (YES) {
        int idleCount = 0;
        lastActive = activeSince;
        BOOL previous;
        do {
            while (YES) {
                previous = wasActive;
                activeSince = lastActive;
                [NSThread sleepForTimeInterval:1.0];
                dispatch_async(dispatch_get_main_queue(), ^{
                    jqsSplitWatchdogStamp = CACurrentMediaTime();
                    jqsSplitWindowCount = (NSInteger)[jqsItemsByBundle count];
                });
                now = CACurrentMediaTime();
                wasActive = now - jqsSplitWatchdogStamp >= 3.0;
                lastActive = activeSince;
                if (wasActive) {
                    break;
                }
                lastActive = now;
                if (jqsSplitWindowCount == 0 && !counted) {
                    if (idleCount > 8) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            jqsSplitWatchdogStarted = NO;
                        });
                        return;
                    }
                    counted = NO;
                    idleCount++;
                    if (!previous) {
                        lastActive = activeSince;
                    }
                } else {
                    idleCount = 0;
                    if (!previous) {
                        lastActive = activeSince;
                    }
                    if (!reloaded && counted && now - lastActive >= 10.0) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            jqsSplitWatchdogArmed = NO;
                        });
                        lastReload = now;
                        goto nextRound;
                    }
                }
            }
            idleCount = 0;
        } while (previous || jqsSplitWatchdogArmed);
        counted = YES;
        jqsSplitWatchdogArmed = YES;
        reloaded = now - lastReload < 120.0;
    }
}

void jqsSyncSplitClipOnce(NSString *pair, NSString *clipId) {
    if (!jqsSplitClipSynced) {
        jqsSplitClipSynced = [NSMutableSet set];
    }
    if (![jqsSplitClipSynced containsObject:clipId]) {
        [jqsSplitClipSynced addObject:clipId];
        jqsSyncWebClip(pair, clipId, YES);
    }
}


NSString *jqsSplitClipTitle(NSString *pair, NSString *clipId, NSString *current) {
    NSArray *parts = [pair componentsSeparatedByString:@"|"];
    if (parts.count == 2) {
        NSString *saved = jqsSplitPairName(parts[0], parts[1]);
        if (saved) {
            return saved;
        }
        if (jqsSplitClipTitleLocked || !jqsSplitClipIsShown(clipId) ||
            current.length == 0) {
            return [NSString stringWithFormat:@"%@ | %@",
                    jqsAppDisplayName(parts[0]), jqsAppDisplayName(parts[1])];
        }
    }
    return current;
}

NSString *jqsSetIconImageSelector(void) {
    static const uint8_t cipher[] = {46, 53, 55, 127, 74, 115, 97, 75, 152, 137,
        188, 171, 251, 221, 212, 202, 255, 229, 16, 9, 52, 60, 80, 65, 64, 124, 49};
    return jqsDecodeObfuscated(cipher, 27, -0xd, 0x5d);
}

UIImage *jqsSplitClipIcon(UIImage *top, UIImage *bottom) {
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1.0;
    format.opaque = YES;
    UIColor *topColor = jqsLightenedColor(jqsDominantColor(top));
    UIColor *bottomColor = jqsLightenedColor(jqsDominantColor(bottom));
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(180.0, 180.0) format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        jqsDrawSplitIcon(topColor, bottomColor, top, bottom,
                  180.0, 180.0, context);
    }];
}

UIImage *jqsAppIcon(NSString *bundleId) {
    if (!jqsAppIconCache) {
        jqsAppIconCache = [NSCache new];
    }
    if (!bundleId) {
        return nil;
    }
    UIImage *icon = [jqsAppIconCache objectForKey:bundleId];
    if (icon) {
        return icon;
    }
    SEL sel = sel_registerName("_applicationIconImageForBundleIdentifier:format:scale:");
    if (![UIImage respondsToSelector:sel]) {
        return nil;
    }
    double scale = [UIScreen mainScreen].scale;
    icon = ((id (*)(id, SEL, id, NSInteger, double))objc_msgSend)(
        [UIImage class], sel, bundleId, 2, scale);
    if (icon) {
        [jqsAppIconCache setObject:icon forKey:bundleId];
    }
    return icon;
}

NSString *jqsSplitPairName(NSString *top, NSString *bottom) {
    NSString *key = jqsSplitPairKeyForBundles(top, bottom);
    id value = nil;
    NSDictionary *names = [[NSUserDefaults standardUserDefaults]
        dictionaryForKey:@"MCPSplitPairNames"];
    if (key) {
        value = names[key];
    }
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
        return value;
    }
    return nil;
}

NSString *jqsAppDisplayName(NSString *bundleId) {
    Class cls = NSClassFromString(jqsApplicationControllerClassName());
    id app = [[(id)cls sharedInstance] applicationWithBundleIdentifier:bundleId];
    NSString *name = [app displayName];
    return name ?: bundleId;
}

NSString *jqsSplitPairKeyForBundles(NSString *top, NSString *bottom) {
    if (top.length == 0 || bottom.length == 0) {
        return nil;
    }
    if ([top compare:bottom] == NSOrderedAscending) {
        return [NSString stringWithFormat:@"%@|%@", top, bottom];
    }
    return [NSString stringWithFormat:@"%@|%@", bottom, top];
}

UIColor *jqsLightenedColor(UIColor *color) {
    double red, green, blue;
    if ([color getRed:&red green:&green blue:&blue alpha:NULL]) {
        return [UIColor colorWithRed:red + 0.35 * (1.0 - red)
                               green:green + 0.35 * (1.0 - green)
                                blue:blue + 0.35 * (1.0 - blue) alpha:1.0];
    }
    return color;
}

static NSMapTable *jqsDominantColorCacheTable(void) {
    static NSMapTable *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMapTable weakToStrongObjectsMapTable];
    });
    return cache;
}

static UIColor *jqsStoreDominantColor(UIImage *image, UIColor *color) {
    if (image && color) {
        NSMapTable *cache = jqsDominantColorCacheTable();
        @synchronized (cache) {
            [cache setObject:color forKey:image];
        }
    }
    return color;
}

UIColor *jqsDominantColor(UIImage *image) {
    if (image) {
        NSMapTable *cache = jqsDominantColorCacheTable();
        @synchronized (cache) {
            UIColor *cached = [cache objectForKey:image];
            if (cached) {
                return cached;
            }
        }
    }
    CGImageRef cgImage = image.CGImage;
    if (cgImage) {
        uint8_t pixels[2304];
        bzero(pixels, sizeof(pixels));
        CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(pixels, 24, 24, 8, 96,
                                                     colorSpace, 1);
        CGColorSpaceRelease(colorSpace);
        if (context) {
            CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
            CGContextDrawImage(context, CGRectMake(0, 0, 24.0, 24.0), cgImage);
            CGContextRelease(context);
            double buckets[36] = {0};
            double weights[12] = {0};
            double totalRed = 0, totalGreen = 0, totalBlue = 0;
            double count = 0;
            for (int i = 0; i < 576; i++) {
                double alpha = pixels[i * 4 + 3] / 255.0;
                if (alpha < 0.5) {
                    continue;
                }
                double red = (pixels[i * 4] / 255.0) / alpha;
                double green = (pixels[i * 4 + 1] / 255.0) / alpha;
                double blue = (pixels[i * 4 + 2] / 255.0) / alpha;
                UIColor *color = [UIColor colorWithRed:MIN(red, 1.0)
                                                 green:MIN(green, 1.0)
                                                  blue:MIN(blue, 1.0)
                                                 alpha:1.0];
                double hue, saturation, brightness;
                [color getHue:&hue saturation:&saturation brightness:&brightness
                        alpha:NULL];
                if (saturation >= 0.25 && brightness >= 0.2) {
                    int bucket = (int)(hue * 12.0);
                    if (bucket > 11) {
                        bucket = 11;
                    }
                    double weight = saturation * brightness;
                    weights[bucket] += weight;
                    buckets[bucket * 3] += weight * red;
                    buckets[bucket * 3 + 1] += weight * green;
                    buckets[bucket * 3 + 2] += weight * blue;
                }
                totalRed += red;
                totalGreen += green;
                totalBlue += blue;
                count += 1.0;
            }
            int best = 0;
            for (int i = 1; i < 12; i++) {
                if (weights[i] > weights[best]) {
                    best = i;
                }
            }
            double red, green, blue;
            if (count <= 0 || weights[best] <= count * 0.08) {
                if (count <= 0) {
                    return jqsStoreDominantColor(image,
                        [UIColor colorWithWhite:0.93 alpha:1.0]);
                }
                red = totalRed / count;
                green = totalGreen / count;
                blue = totalBlue / count;
            } else {
                red = buckets[best * 3] / weights[best];
                green = buckets[best * 3 + 1] / weights[best];
                blue = buckets[best * 3 + 2] / weights[best];
            }
            return jqsStoreDominantColor(image,
                [UIColor colorWithRed:red green:green blue:blue alpha:1.0]);
        }
    }
    return jqsStoreDominantColor(image,
        [UIColor colorWithWhite:0.93 alpha:1.0]);
}
