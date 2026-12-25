#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <dlfcn.h>
int proc_name(int, void *, uint32_t);
#import <math.h>
#import <string.h>
#import <stdint.h>






static NSString *jqsDecode(const uint8_t *cipher, NSInteger length, NSInteger step, NSInteger seed) {
    char buffer[64];
    for (NSInteger i = 0; i < length; i++) {
        buffer[i] = (char)(cipher[i] ^ (uint8_t)(i * step + seed));
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}

@interface NSObject (JQSPrivate07)
- (id)settings;
- (id)appLayout;
- (id)allItems;
- (NSString *)bundleIdentifier;
- (id)pageURL;
- (NSString *)identifier;
- (id)processState;
- (BOOL)isRunning;
- (int)pid;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
- (void)setDeactivationReasons:(NSInteger)reasons;
- (void)setFrame:(CGRect)frame;
- (void)setSafeAreaInsetsPortrait:(UIEdgeInsets)insets;
- (void)setStatusBarHeight:(double)height;
- (void)setDefaultStatusBarHeight:(double)height forOrientation:(NSInteger)orientation;
- (void)setPeripheryInsets:(UIEdgeInsets)insets;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (double)defaultStatusBarHeightForOrientation:(NSInteger)orientation;
- (UIEdgeInsets)peripheryInsets;
- (CGRect)frame;
- (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (NSString *)displayName;
@end

NSString *jqsAddIconSelectorName(void) {
    static const uint8_t cipher[] = {150, 202, 1, 82, 182, 253, 8, 155, 192, 8, 73, 187, 207, 39, 138, 217, 0, 112, 180, 248, 38, 158, 253, 7, 124, 183, 249, 45, 148, 220, 83, 79, 167, 250, 44, 147, 221, 25, 27, 120, 188, 235};
    return jqsDecode(cipher, 0x27, -0x49, -9);
}

void jqsSplitNameConfirmBlock(NSString *top, NSString *bottom, NSString *name) {
    jqsSaveSplitPairName(top, bottom, name);
    jqsSplitClipTitleLocked = YES;
    for (NSString *pair in @[jqsPairKey(top, bottom), jqsPairKey(bottom, top)]) {
        NSString *saved = jqsSplitClipIdForPair(pair);
        if (saved) {
            jqsSyncWebClip(pair, saved, NO);
        }
    }
    jqsSplitClipTitleLocked = NO;
    jqsClearVisibleItemContainers();
}

void jqsAlertTextFieldConfigBlock(NSString *text, NSString *placeholder, UITextField *field) {
    field.text = text;
    field.placeholder = placeholder;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.returnKeyType = UIReturnKeyDone;
}

void jqsDismissAlertWindowBlock(void) {
    jqsRenameAlertWindow.hidden = YES;
    jqsRenameAlertWindow = nil;
}

void jqsAlertCancelBlock(void (^dismiss)(void), UIAlertAction *action) {
    dismiss();
}

void jqsAlertConfirmBlock(void (^dismiss)(void), void (^handler)(NSString *), __weak UIAlertController *alert, UIAlertAction *action) {
    NSString *text = alert.textFields.firstObject.text ?: @"";
    dismiss();
    if (handler) {
        handler(text);
    }
}

void jqsForwardTouchBlock(id object) {
    jqsSetSplitMenuMode(object, NO);
}

void jqsInstallKeyboardObservers(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        NSNumber *local = note.userInfo[UIKeyboardIsLocalUserInfoKey];
        if (!local || local.boolValue) {
            CGRect frame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
            CGRect bounds = [UIScreen mainScreen].bounds;
            jqsKeyboardFrame = frame.origin.y < bounds.size.height ? frame : CGRectZero;
        }
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillHideNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        NSNumber *local = note.userInfo[UIKeyboardIsLocalUserInfoKey];
        if (!local || local.boolValue) {
            jqsKeyboardFrame = CGRectZero;
        }
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UITextFieldTextDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        for (_JQS573996df *item in jqsItemsByBundle.allValues) {
            if (item.splitMenu && [item.splitMenu viewWithTag:0x20] == note.object) {
                jqsLayoutSplitMenuApps(item);
                break;
            }
        }
    }];
}

void jqsResignSplitMenuFieldBlock(_JQS573996df *item) {
    [[item.splitMenu viewWithTag:0x20] resignFirstResponder];
}

NSString *jqsLSApplicationProxyClassName(void) {
    static const uint8_t cipher[] = {120, 188, 235, 21, 80, 183, 255, 50, 109, 179, 235, 82, 150, 227, 28, 70, 156, 230};
    return jqsDecode(cipher, 0x12, -0x45, 0x34);
}

NSString *jqsApplicationProxySelectorName(void) {
    static const uint8_t cipher[] = {126, 168, 225, 38, 106, 223, 20, 90, 142, 207, 55, 66, 185, 235, 69, 143, 233, 7, 83, 147, 247, 41, 107, 202, 30, 86, 128, 199, 41, 46};
    return jqsDecode(cipher, 0x1e, -0x47, 0x1f);
}

NSString *jqsBundleURLSelectorName(void) {
    static const uint8_t cipher[] = {214, 154, 68, 1, 204, 190, 67, 3, 192};
    return jqsDecode(cipher, 9, ';', 0xb4);
}

CAGradientLayer *jqsToneGradientLayer(UIView *view) {
    CAGradientLayer *tone = nil;
    for (CALayer *layer in view.layer.sublayers) {
        if ([layer.name isEqualToString:@"hxsTone"]) {
            tone = (CAGradientLayer *)layer;
        }
    }
    if (tone) {
        return tone;
    }
    tone = [CAGradientLayer layer];
    tone.name = @"hxsTone";
    tone.startPoint = CGPointMake(0, 0);
    tone.endPoint = CGPointMake(1, 1);
    tone.locations = @[@0.15, @0.85];
    [view.layer insertSublayer:tone atIndex:0];
    CALayer *wash = [CALayer layer];
    wash.name = @"hxsWash";
    [view.layer insertSublayer:wash atIndex:1];
    return tone;
}

UIColor *jqsWashColor(BOOL dark) {
    return [UIColor colorWithWhite:dark ? 0 : 1 alpha:dark ? 0.32 : 0.5];
}

void jqsStartRingSpin(id owner) {
    if (![owner ringGradient]) {
        return;
    }
    if ([owner ring].hidden) {
        return;
    }
    if ([[owner ringGradient] animationForKey:@"spin"]) {
        return;
    }
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0;
    spin.toValue = @(M_PI * 2);
    spin.duration = 3;
    spin.repeatCount = 2.0f;
    spin.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [[owner ringGradient] addAnimation:spin forKey:@"spin"];
}

void jqsMatchOpacityBlock(UIView *view, UIView *parent, UIView *source, CGRect frame) {
    if (view.superview == parent) {
        if (parent.subviews.lastObject != view) {
            [parent bringSubviewToFront:view];
        }
    } else {
        [parent addSubview:view];
    }
    view.hidden = (NSUInteger)(jqsOrientation - 3) < 2;
    CGSize screen = jqsFixedSize();
    double width = (NSUInteger)(jqsOrientation - 3) < 2 ? screen.height : screen.width;
    UIEdgeInsets insets;
    double statusHeight = 0;
    UIEdgeInsets periphery;
    double height = jqsScreenInsets(&insets, &statusHeight, &periphery) && statusHeight > 0 ? statusHeight : 54;
    view.transform = CGAffineTransformIdentity;
    view.bounds = CGRectMake(0, 0, width, height);
    if (width > 0 && height > 0) {
        view.transform = CGAffineTransformMakeScale(frame.size.width / width, frame.size.height / height);
    }
    view.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CALayer *sourceLayer = source.layer;
    CAAnimation *existing = [view.layer animationForKey:@"hxsMatchOpacity"];
    if (!sourceLayer) {
        if (existing) {
            [view.layer removeAnimationForKey:@"hxsMatchOpacity"];
        }
        jqsSplitHostSourceLayer = nil;
        view.alpha = 1;
    } else if (!existing || jqsSplitHostSourceLayer != sourceLayer) {
        view.alpha = source.alpha;
        static const uint8_t cipher[] = {196, 45, 28, 87, 111, 99, 141, 154, 221, 251, 9, 59, 49, 92, 116, 179, 185, 213, 204, 231, 31, 57, 90, 116};
        Class cls = NSClassFromString(jqsDecode(cipher, 0x18, -0x1b, 0x87));
        CAAnimation *animation = [cls animation];
        @try {
            [animation setValue:sourceLayer forKey:@"sourceLayer"];
            [animation setValue:@"opacity" forKey:@"keyPath"];
            animation.duration = HUGE_VAL;
            animation.fillMode = kCAFillModeBoth;
            animation.removedOnCompletion = NO;
            if (animation) {
                [view.layer addAnimation:animation forKey:@"hxsMatchOpacity"];
            }
        } @catch (NSException *exception) {
        }
        jqsSplitHostSourceLayer = sourceLayer;
    }
}

void jqsMatchAlphaBlock(UIView *view, UIView *source) {
    view.alpha = source.alpha;
}

BOOL jqsReadSceneSettings(id settings, UIEdgeInsets *insets, double *statusHeight, UIEdgeInsets *periphery) {
    if (![settings respondsToSelector:@selector(safeAreaInsetsPortrait)] ||
        ![settings respondsToSelector:@selector(defaultStatusBarHeightForOrientation:)] ||
        ![settings respondsToSelector:@selector(peripheryInsets)]) {
        return NO;
    }
    if ([settings respondsToSelector:@selector(frame)]) {
        CGRect frame = [settings frame];
        CGSize screen = jqsFixedSize();
        if (frame.size.width != screen.width || frame.size.height != screen.height) {
            return NO;
        }
    }
    UIEdgeInsets safe = [settings safeAreaInsetsPortrait];
    double height = [settings defaultStatusBarHeightForOrientation:1];
    if (safe.top <= 0 || height <= 0) {
        return NO;
    }
    *insets = safe;
    *statusHeight = height;
    *periphery = [settings peripheryInsets];
    return YES;
}

NSString *jqsFBSceneManagerClassName(void) {
    static const uint8_t cipher[] = {6, 253, 109, 222, 89, 213, 95, 244, 89, 217, 87, 210, 81, 193};
    return jqsDecode(cipher, 0xe, 0x7f, 0x40);
}

BOOL jqsScreenInsets(UIEdgeInsets *insets, double *statusHeight, UIEdgeInsets *periphery) {
    if (!jqsSceneInsetsReady) {
        id scene = [jqsSceneManager() windowScene];
        static const uint8_t sceneCipher[] = {145, 123, 238, 72, 217, 154, 13, 185, 35};
        SEL selector = NSSelectorFromString(jqsDecode(sceneCipher, 9, 'o', -0x32));
        id fbScene = [scene respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(scene, selector) : nil;
        BOOL ok = NO;
        if ([fbScene respondsToSelector:@selector(settings)]) {
            ok = jqsReadSceneSettings([fbScene settings], &jqsSceneInsets, &jqsSceneStatusBarHeight, &jqsScenePeripheryInsets);
        } else {
            ok = jqsReadSceneSettings(nil, &jqsSceneInsets, &jqsSceneStatusBarHeight, &jqsScenePeripheryInsets);
        }
        if (ok) {
            jqsFullInsetsFrom = @"springboard";
            jqsSceneInsetsReady = YES;
        } else if (!jqsSceneInsetsReady) {
            Class managerClass = NSClassFromString(jqsFBSceneManagerClassName());
            id manager = [managerClass respondsToSelector:@selector(sharedInstance)] ? [NSClassFromString(jqsFBSceneManagerClassName()) sharedInstance] : nil;
            static const uint8_t enumCipher[] = {162, 80, 192, 65, 198, 104, 240, 124, 26, 165, 14, 129, 53, 183, 58, 151, 94, 218, 77, 222, 127, 229, 98, 19, 213};
            SEL enumerate = NSSelectorFromString(jqsDecode(enumCipher, 0x19, 'w', -0x39));
            if ([manager respondsToSelector:enumerate]) {
                __block NSString *foundId = nil;
                __block UIEdgeInsets foundInsets = UIEdgeInsetsZero;
                __block double foundHeight = 0;
                __block UIEdgeInsets foundPeriphery = UIEdgeInsetsZero;
                ((void (*)(id, SEL, void (^)(id)))objc_msgSend)(manager, enumerate, ^(id each) {
                    if (foundId) {
                        return;
                    }
                    NSString *identifier = [each identifier] ?: @"";
                    if (jqsSceneOrientations[identifier]) {
                        return;
                    }
                    UIEdgeInsets eachInsets;
                    double eachHeight;
                    UIEdgeInsets eachPeriphery;
                    if (jqsReadSceneSettings([each settings], &eachInsets, &eachHeight, &eachPeriphery)) {
                        foundInsets = eachInsets;
                        foundPeriphery = eachPeriphery;
                        foundHeight = eachHeight;
                        foundId = [each identifier];
                    }
                });
                if (foundId) {
                    jqsSceneInsets = foundInsets;
                    jqsSceneStatusBarHeight = foundHeight;
                    jqsScenePeripheryInsets = foundPeriphery;
                    jqsSceneInsetsReady = YES;
                    jqsFullInsetsFrom = foundId;
                }
            }
            if (!jqsSceneInsetsReady) {
                jqsFullInsetsFrom = @"none";
                return NO;
            }
        }
    }
    *insets = jqsSceneInsets;
    *statusHeight = jqsSceneStatusBarHeight;
    *periphery = jqsScenePeripheryInsets;
    return YES;
}

void jqsBarButtonsAlphaBlock(_JQS91a3b30d *bar, BOOL visible) {
    bar.buttons.alpha = visible ? 1 : 0;
    bar.buttons.transform = visible ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.8, 0.8);
    bar.pill.alpha = visible ? 0 : 1;
}

void jqsBarButtonsHideBlock(_JQS91a3b30d *bar, NSUInteger seq, BOOL visible, BOOL finished) {
    if (!visible && bar.buttonsSeq == seq) {
        bar.buttons.hidden = YES;
        bar.buttons.transform = CGAffineTransformIdentity;
        jqsLayoutSplitDivider();
    }
}

void jqsBarButtonsTimeoutBlock(_JQS91a3b30d *bar, NSUInteger seq) {
    if (jqsBar == bar && bar.buttonsSeq == seq) {
        jqsSetSplitButtonsVisible(NO);
    }
}

BOOL jqsSyncSplitHost(UIView *host) {
    if (!jqsSplitWatchdogArmed) {
        NSString *key = jqsWebClipIdFromLayout(jqsValueForKeySafe(host, @"appLayout"));
        NSString *pair = jqsSplitPairKeyForClipId(key);
        if (pair) {
            BOOL live = jqsIsSplitPair(pair, jqsSplitTopBundleId, jqsSplitBottomBundleId);
            _JQS1027eee4 *group = live ? nil : jqsSplitGroupForKey(pair);
            if (live || group) {
                if (!live && jqsSplitHostView.superview == host) {
                    [jqsSplitHostView removeFromSuperview];
                }
                @try {
                    jqsUpdateSplitTitle(host, YES, group);
                } @catch (NSException *exception) {
                }
                UIView *page = jqsValueForKeySafe(host, @"_pageView");
                if ([page isKindOfClass:[UIView class]]) {
                    UIView *overlay = objc_getAssociatedObject(host, &jqsHostOverlayKey);
                    if (!overlay) {
                        overlay = [UIView new];
                        overlay.userInteractionEnabled = NO;
                        overlay.clipsToBounds = YES;
                        overlay.layer.zPosition = 999;
                        overlay.layer.cornerCurve = kCACornerCurveContinuous;
                        for (NSInteger i = 0; i < 2; i++) {
                            UIView *clip = [UIView new];
                            clip.clipsToBounds = YES;
                            clip.layer.cornerCurve = kCACornerCurveContinuous;
                            clip.backgroundColor = [UIColor systemBackgroundColor];
                            [clip addSubview:[UIImageView new]];
                            UIView *cover = jqsMakeSplitCover();
                            cover.tag = 0x6d;
                            cover.layer.zPosition = 10;
                            [clip addSubview:cover];
                            [overlay addSubview:clip];
                        }
                        UIView *divider = [UIView new];
                        divider.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
                        [overlay addSubview:divider];
                        objc_setAssociatedObject(host, &jqsHostOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    if (!jqsSplitOverlays) {
                        jqsSplitOverlays = [NSHashTable weakObjectsHashTable];
                    }
                    [jqsSplitOverlays addObject:overlay];
                    if (overlay.superview == page) {
                        if (page.subviews.lastObject != overlay) {
                            [page bringSubviewToFront:overlay];
                        }
                    } else {
                        [page addSubview:overlay];
                    }
                    CGRect bounds = page.bounds;
                    CGSize screen = jqsFixedSize();
                    BOOL landscape = bounds.size.width > bounds.size.height;
                    double matchHeight = landscape ? screen.width : screen.height;
                    double matchWidth = landscape ? screen.height : screen.width;
                    if (matchWidth >= 1 && matchHeight >= 1) {
                        UIUserInterfaceStyle style = [UIScreen mainScreen].traitCollection.userInterfaceStyle;
                        if (overlay.overrideUserInterfaceStyle != style) {
                            overlay.overrideUserInterfaceStyle = style;
                        }
                        [UIView performWithoutAnimation:^{
                            jqsLayoutSplitOverlayBlock(overlay, host, page, pair, group, bounds,
                                                      bounds.size.width / matchWidth,
                                                      bounds.size.height / matchHeight,
                                                      style, matchWidth, matchHeight, landscape, live);
                        }];
                        UIView *hit = nil;
                        for (UIView *sub in page.subviews) {
                            for (UIView *inner in sub.subviews) {
                                if (!hit) {
                                    hit = inner;
                                    if (hit.layer.masksToBounds &&
                                        [NSStringFromClass([hit class]) isEqualToString:@"SBHitTestExtendedView"]) {
                                        continue;
                                    }
                                    hit = nil;
                                }
                            }
                        }
                        UIView *shield = objc_getAssociatedObject(overlay, &jqsOverlayShieldKey);
                        if (!hit) {
                            [shield removeFromSuperview];
                        } else {
                            if (!shield) {
                                shield = [UIView new];
                                shield.userInteractionEnabled = NO;
                                shield.layer.zPosition = 999;
                                objc_setAssociatedObject(overlay, &jqsOverlayShieldKey, shield, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                            if (shield.superview != hit) {
                                [hit addSubview:shield];
                            }
                            [UIView performWithoutAnimation:^{
                                jqsLayoutSplitShieldBlock(shield, overlay, hit);
                            }];
                        }
                        CALayer *pageLayer = page.layer;
                        CABasicAnimation *follow = nil;
                        double fromWidth = bounds.size.width;
                        double fromHeight = bounds.size.height;
                        for (NSString *name in pageLayer.animationKeys) {
                            CAAnimation *animation = [pageLayer animationForKey:name];
                            if (![animation isKindOfClass:[CABasicAnimation class]]) {
                                continue;
                            }
                            CABasicAnimation *basic = (CABasicAnimation *)animation;
                            if (![basic.fromValue isKindOfClass:[NSValue class]]) {
                                continue;
                            }
                            const char *type = [(NSValue *)basic.fromValue objCType];
                            double width;
                            double height;
                            if ([basic.keyPath isEqualToString:@"bounds"] &&
                                strcmp(type, "{CGRect={CGPoint=dd}{CGSize=dd}}") == 0) {
                                CGSize size = [(NSValue *)basic.fromValue CGRectValue].size;
                                width = size.width;
                                height = size.height;
                            } else if ([basic.keyPath isEqualToString:@"bounds.size"] &&
                                       strcmp(type, "{CGSize=dd}") == 0) {
                                CGSize size = [(NSValue *)basic.fromValue CGSizeValue];
                                width = size.width;
                                height = size.height;
                            } else {
                                continue;
                            }
                            if (basic.isAdditive) {
                                width += bounds.size.width;
                                height += bounds.size.height;
                            }
                            if (width >= 1 && height >= 1 &&
                                (fabs(width - bounds.size.width) >= 0.5 ||
                                 fabs(height - bounds.size.height) >= 0.5)) {
                                follow = basic;
                                fromWidth = width;
                                fromHeight = height;
                                break;
                            }
                        }
                        if (follow) {
                            NSString *stamp = [NSString stringWithFormat:@"%@ %.3f", follow.fromValue, follow.duration];
                            if (![overlay.layer animationForKey:@"hxsFollowSize"] ||
                                ![objc_getAssociatedObject(overlay, &jqsOverlayStampKey) isEqual:stamp]) {
                                objc_setAssociatedObject(overlay, &jqsOverlayStampKey, stamp, OBJC_ASSOCIATION_COPY_NONATOMIC);
                                double denomWidth = fromWidth > fromHeight ? screen.height : screen.width;
                                double denomHeight = fromWidth > fromHeight ? screen.width : screen.height;
                                jqsFollowSizeAnimation(CGRectMake(0, 0, fromWidth, fromHeight), overlay.layer, follow);
                                double scaleX = fromWidth / denomWidth;
                                double scaleY = fromHeight / denomHeight;
                                for (NSInteger role = 1; role < 3; role++) {
                                    UIView *clip = overlay.subviews[role - 1];
                                    CGRect frame;
                                    if (!jqsSplitPairFrame(pair, role, fromHeight < fromWidth, &frame)) {
                                        continue;
                                    }
                                    CGRect scaled = CGRectMake(scaleX * frame.origin.x, scaleY * frame.origin.y,
                                                               scaleX * frame.size.width, scaleY * frame.size.height);
                                    jqsFollowSizeAnimation(scaled, clip.layer, follow);
                                    UIView *cover = [clip viewWithTag:0x6d];
                                    jqsFollowSizeAnimation(CGRectMake(0, 0, scaled.size.width, scaled.size.height), cover.layer, follow);
                                    UIView *toneView = [clip viewWithTag:0x6e];
                                    if (toneView && !toneView.hidden) {
                                        for (CALayer *layer in toneView.layer.sublayers) {
                                            if ([layer.name isEqualToString:@"hxsTone"]) {
                                                jqsFollowSizeAnimation(CGRectMake(-scaled.origin.x, -scaled.origin.y, fromWidth, fromHeight), layer, follow);
                                            }
                                            if ([layer.name isEqualToString:@"hxsWash"]) {
                                                jqsFollowSizeAnimation(CGRectMake(0, 0, scaled.size.width, scaled.size.height), layer, follow);
                                            }
                                        }
                                        UIView *icon = toneView.subviews.firstObject;
                                        CGPoint center = jqsSplitMenuCenter(frame.size.width, frame.size.height, role, fromHeight < fromWidth);
                                        CGSize iconSize = icon.bounds.size;
                                        jqsFollowSizeAnimation(CGRectMake(-iconSize.width * 0.5 + scaleX * center.x,
                                                                         -iconSize.height * 0.5 + scaleY * center.y,
                                                                         iconSize.width, iconSize.height),
                                                              icon.layer, follow);
                                    }
                                }
                            }
                        }
                    }
                }
                return YES;
            }
        }
    }
    if (jqsSplitHostView.superview == host) {
        [jqsSplitHostView removeFromSuperview];
    }
    UIView *overlay = objc_getAssociatedObject(host, &jqsHostOverlayKey);
    if (overlay) {
        jqsRemoveOverlayView(overlay);
        objc_setAssociatedObject(host, &jqsHostOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    @try {
        jqsUpdateSplitTitle(host, NO, nil);
    } @catch (NSException *exception) {
    }
    UIView *page = jqsValueForKeySafe(host, @"_pageView");
    NSString *bundleId = jqsSingleAppBundleId(host);
    UIView *cover = objc_getAssociatedObject(host, &jqsHostCoverKey);
    if (![page isKindOfClass:[UIView class]] || !bundleId ||
        [bundleId isEqualToString:@"com.apple.webapp"]) {
        if (cover) {
            [jqsCoverBundleIds removeObjectForKey:cover];
            cover.alpha = 0;
        }
    } else {
        if (!cover) {
            cover = jqsMakeSplitCover();
            cover.layer.cornerCurve = kCACornerCurveContinuous;
            cover.layer.zPosition = 998;
            objc_setAssociatedObject(host, &jqsHostCoverKey, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (cover.superview != page) {
            [page addSubview:cover];
        }
        [UIView performWithoutAnimation:^{
            cover.frame = page.bounds;
            cover.layer.cornerRadius = jqsHostCornerRadius(host, page);
        }];
        if (![[jqsCoverBundleIds objectForKey:cover] isEqualToString:bundleId]) {
            [jqsCoverBundleIds removeObjectForKey:cover];
        }
        jqsTrackSplitCover(cover, bundleId);
    }
    return NO;
}

void jqsUpdateSplitTitle(UIView *host, BOOL split, _JQS1027eee4 *group) {
    id header = jqsValueForKeySafe(host, @"_accessibilityItemContainerHeaderView");
    if (![header respondsToSelector:@selector(titleItems)]) {
        @try {
            header = [host valueForKey:@"_headerView"];
        } @catch (NSException *exception) {
            header = nil;
        }
    }
    if (![header respondsToSelector:@selector(titleItems)] ||
        ![header respondsToSelector:@selector(setTitleItems:)]) {
        return;
    }
    NSArray *items = [header valueForKey:@"titleItems"];
    id first = [items isKindOfClass:[NSArray class]] ? items.firstObject : nil;
    if (![first respondsToSelector:@selector(titleText)] ||
        ![first respondsToSelector:@selector(copyWithZone:)]) {
        return;
    }
    NSString *saved = objc_getAssociatedObject(host, &jqsHostSavedTitleKey);
    NSString *title = nil;
    if (!split) {
        if (!saved) {
            return;
        }
        title = saved.length ? saved : nil;
        objc_setAssociatedObject(host, &jqsHostSavedTitleKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(header, &jqsHeaderTitleKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(header, &jqsHeaderClipIdKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    } else {
        NSString *topName;
        NSString *bottomName;
        NSString *top;
        NSString *bottom;
        if (!group) {
            topName = [jqsSplitItem(1).app displayName];
            bottomName = [jqsSplitItem(2).app displayName];
            top = jqsSplitTopBundleId;
            bottom = jqsSplitBottomBundleId;
        } else {
            topName = group.topName;
            bottomName = group.bottomName;
            top = group.top;
            bottom = group.bottom;
        }
        title = jqsSplitPairName(top, bottom);
        if (!title) {
            title = [NSString stringWithFormat:@"%@ | %@", topName, bottomName];
        }
        if (!saved) {
            NSString *current = [first valueForKey:@"titleText"] ?: @"";
            objc_setAssociatedObject(host, &jqsHostSavedTitleKey, current, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        objc_setAssociatedObject(header, &jqsHeaderTitleKey, title, OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(header, &jqsHeaderClipIdKey, jqsWebClipIdFromLayout(jqsValueForKeySafe(host, @"appLayout")), OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    if (!title) {
        return;
    }
    BOOL same = [[first valueForKey:@"titleText"] isEqual:title];
    if (!same || !split) {
        if (same) {
            return;
        }
    } else if (items.count == 1) {
        return;
    }
    id copy = [first copy];
    [copy setValue:title forKey:@"titleText"];
    NSMutableArray *next = [items mutableCopy];
    next[0] = copy;
    if (split && next.count > 1) {
        [next removeObjectsInRange:NSMakeRange(1, next.count - 1)];
    }
    [header setValue:next forKey:@"titleItems"];
}

NSString *jqsSingleAppBundleId(UIView *host) {
    NSArray *items = jqsValueForKeySafe(jqsValueForKeySafe(host, @"appLayout"), @"allItems");
    if (![items isKindOfClass:[NSArray class]] || items.count != 1) {
        return nil;
    }
    NSString *bundleId = jqsValueForKeySafe(items.firstObject, @"bundleIdentifier");
    if ([bundleId isEqual:@"com.apple.webapp"]) {
        return nil;
    }
    if (![bundleId isKindOfClass:[NSString class]] || !bundleId.length) {
        return nil;
    }
    return bundleId;
}

UIView *jqsMakeSplitCover(void) {
    UIView *cover = [UIView new];
    cover.userInteractionEnabled = NO;
    cover.backgroundColor = [UIColor colorWithWhite:0 alpha:jqsPrefDimInactive ? 0.3 : 0];
    cover.alpha = 0;
    return cover;
}

double jqsHostCornerRadius(UIView *host, UIView *page) {
    NSMutableArray *views = [NSMutableArray array];
    if (page) {
        UIView *view = page;
        while (view && view != host.superview) {
            [views addObject:view];
            view = view.superview;
        }
    }
    [views addObjectsFromArray:page.subviews];
    double scale = jqsViewScaleFactor(page);
    for (UIView *view in views) {
        if (view.layer.cornerRadius > 0 && view.layer.zPosition < 999) {
            double radius = view.layer.cornerRadius * jqsViewScaleFactor(view) / MAX(0.01, scale);
            radius = MIN(radius, jqsDisplayCornerRadius());
            if (!jqsCornerRadiusFound) {
                jqsCornerRadiusFound = YES;
            }
            return radius;
        }
    }
    return jqsDisplayCornerRadius();
}

void jqsTrackSplitCover(UIView *cover, NSString *bundleId) {
    if (!jqsAppIsRunning(bundleId)) {
        [UIView performWithoutAnimation:^{
            cover.alpha = 1;
        }];
        if (!jqsCoverBundleIds) {
            jqsCoverBundleIds = [NSMapTable weakToStrongObjectsMapTable];
        }
        [jqsCoverBundleIds setObject:bundleId forKey:cover];
        if (!jqsCoverTimer) {
            jqsCoverTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
                jqsSplitCoverTimerBlock(timer);
            }];
            [[NSRunLoop mainRunLoop] addTimer:jqsCoverTimer forMode:NSRunLoopCommonModes];
        }
    } else if (cover.alpha <= 0.01 || ![jqsCoverBundleIds objectForKey:cover]) {
        if (![jqsCoverBundleIds objectForKey:cover]) {
            cover.alpha = 0;
        }
    } else {
        jqsFadeSplitCover(cover);
    }
}

NSString *jqsSplitPairKeyForClipId(id key) {
    if (!key || [jqsSplitClipPending containsObject:key] || [jqsSplitClipMissedIds containsObject:key]) {
        return nil;
    }
    NSDictionary *clips = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"hxsSplitClips"];
    for (NSString *name in clips) {
        if ([clips[name] isEqual:key]) {
            return name;
        }
    }
    NSString *pair = nil;
    @try {
        NSURL *url = [jqsWebClipWithId(key) valueForKey:@"pageURL"];
        if ([url isKindOfClass:[NSURL class]] && [url.path isEqualToString:@"/hxssplit"] &&
            [url.host isEqualToString:@"127.0.0.1"]) {
            NSString *top = nil;
            NSString *bottom = nil;
            for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
                if ([item.name isEqualToString:@"top"]) {
                    top = item.value;
                }
                if ([item.name isEqualToString:@"bottom"]) {
                    bottom = item.value;
                }
            }
            if (top.length && bottom.length && ![top isEqualToString:bottom]) {
                pair = jqsPairKey(top, bottom);
            }
        }
    } @catch (NSException *exception) {
    }
    if (!pair) {
        if (!jqsSplitClipMissedIds) {
            jqsSplitClipMissedIds = [NSMutableSet set];
        }
        [jqsSplitClipMissedIds addObject:key];
        return nil;
    }
    if (!jqsSplitClipIdForPair(pair)) {
        jqsSetSplitClipId(pair, key);
    }
    return pair;
}

BOOL jqsIsSplitPair(NSString *pair, NSString *top, NSString *bottom) {
    if (!pair || !top || !bottom || pair.length != top.length + bottom.length + 1) {
        return NO;
    }
    return [pair characterAtIndex:top.length] == '|' &&
           [pair hasPrefix:top] && [pair hasSuffix:bottom];
}

_JQS1027eee4 *jqsSplitGroupForKey(NSString *pair) {
    _JQS1027eee4 *group = jqsSavedSplitGroup(pair);
    if (!group && jqsCurrentSplitPair &&
        jqsIsSplitPair(pair, jqsCurrentSplitPair.top, jqsCurrentSplitPair.bottom)) {
        group = jqsCurrentSplitPair;
    }
    return group;
}

void jqsLayoutSplitOverlayBlock(UIView *overlay, UIView *host, UIView *page, NSString *pair,
                               _JQS1027eee4 *group, CGRect bounds, double scaleX, double scaleY,
                               NSInteger style, double matchWidth, double matchHeight,
                               BOOL landscape, BOOL live) {
    overlay.frame = bounds;
    overlay.backgroundColor = jqsSplitCapColor();
    overlay.layer.cornerRadius = jqsHostCornerRadius(host, page);
    overlay.subviews.lastObject.frame = bounds;
    for (NSInteger role = 1; role < 3; role++) {
        UIView *clip = overlay.subviews[role - 1];
        UIImageView *image = clip.subviews.firstObject;
        CGRect frame;
        if (!jqsSplitPairFrame(pair, role, landscape, &frame)) {
            continue;
        }
        clip.frame = CGRectMake(frame.origin.x * scaleX, frame.origin.y * scaleY,
                                frame.size.width * scaleX, frame.size.height * scaleY);
        clip.layer.cornerRadius = scaleX * 26;
        UIView *cover = [clip viewWithTag:0x6d];
        cover.frame = clip.bounds;
        if (!group) {
            jqsTrackSplitCover(cover, role == 1 ? jqsSplitTopBundleId : jqsSplitBottomBundleId);
        } else {
            jqsTrackSplitCover(cover, role == 1 ? group.top : group.bottom);
        }
        _JQS573996df *item = group ? nil : jqsSplitItem(role);
        UIView *tone = [clip viewWithTag:0x6e];
        if (live && jqsSplitMiniRole == role) {
            if (!tone) {
                tone = [UIView new];
                tone.tag = 0x6e;
                tone.userInteractionEnabled = NO;
                tone.layer.zPosition = 5;
                jqsToneGradientLayer(tone);
                UIImageView *icon = [UIImageView new];
                icon.bounds = CGRectMake(0, 0, 40, 40);
                icon.layer.cornerRadius = 9;
                icon.layer.cornerCurve = kCACornerCurveContinuous;
                icon.clipsToBounds = YES;
                [tone addSubview:icon];
                [clip addSubview:tone];
            }
            tone.hidden = NO;
            tone.frame = clip.bounds;
            UIImage *topIcon = jqsSplitItem(1).iconImage ?: jqsAppIcon(jqsSplitTopBundleId);
            UIImage *bottomIcon = jqsSplitItem(2).iconImage ?: jqsAppIcon(jqsSplitBottomBundleId);
            UIImageView *icon = tone.subviews.firstObject;
            UIImage *iconImage = role == 1 ? topIcon : bottomIcon;
            if (icon.image != iconImage) {
                icon.image = iconImage;
            }
            CGPoint center = jqsSplitMenuCenter(frame.size.width, frame.size.height, role, landscape);
            icon.transform = CGAffineTransformMakeScale(scaleX, scaleY);
            icon.center = CGPointMake(scaleX * center.x, scaleY * center.y);
            NSString *stamp = [NSString stringWithFormat:@"%p %p %d", topIcon, bottomIcon, (int)style];
            BOOL changed = ![objc_getAssociatedObject(tone, &jqsToneStampKey) isEqual:stamp];
            if (changed) {
                objc_setAssociatedObject(tone, &jqsToneStampKey, stamp, OBJC_ASSOCIATION_COPY_NONATOMIC);
            }
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            for (CALayer *layer in tone.layer.sublayers) {
                if ([layer.name isEqualToString:@"hxsTone"]) {
                    layer.frame = CGRectMake(-clip.frame.origin.x, -clip.frame.origin.y,
                                             bounds.size.width, bounds.size.height);
                    if (changed) {
                        ((CAGradientLayer *)layer).colors = jqsToneColors(topIcon, bottomIcon, style == 2);
                    }
                }
                if ([layer.name isEqualToString:@"hxsWash"]) {
                    layer.frame = tone.bounds;
                    if (changed) {
                        layer.backgroundColor = jqsWashColor(style == 2).CGColor;
                    }
                }
            }
            [CATransaction commit];
        } else {
            tone.hidden = YES;
        }
        UIView *sceneView = nil;
        if (!group && jqsSplitGestureArmed && !item.splitAway &&
            landscape == ((NSUInteger)(jqsOrientation - 3) < 2)) {
            sceneView = item.sceneView;
        }
        UIImage *shot = group ? (role == 1 ? group.topShot : group.bottomShot) : item.splitShot;
        if (!sceneView) {
            if (item.sceneView.superview == clip && item.clip) {
                [item.clip insertSubview:item.sceneView atIndex:0];
            }
            image.hidden = shot == nil;
            image.image = shot;
            CGSize clipSize = clip.bounds.size;
            if (shot && (shot.size.width > shot.size.height) == (frame.size.width <= frame.size.height) &&
                shot.size.width > 0 && shot.size.height > 0) {
                double scale = MAX(clipSize.width / shot.size.width, clipSize.height / shot.size.height);
                image.frame = CGRectMake(0, 0, shot.size.width * scale, shot.size.height * scale);
            } else {
                image.frame = CGRectMake(0, 0, shot.size.width * scaleX, shot.size.height * scaleY);
            }
        } else {
            image.hidden = YES;
            if (sceneView.superview != clip) {
                [clip addSubview:sceneView];
            }
            CGSize screen = jqsFixedSize();
            double width = (NSUInteger)(jqsOrientation - 3) < 2 ? frame.size.width : screen.width;
            double height = (NSUInteger)(jqsOrientation - 3) < 2 ? frame.size.height : screen.height;
            sceneView.transform = CGAffineTransformIdentity;
            sceneView.bounds = CGRectMake(0, 0, width, height);
            sceneView.transform = CGAffineTransformMakeScale(scaleX, scaleY);
            sceneView.center = CGPointMake(width * 0.5 * scaleX, height * 0.5 * scaleY);
        }
    }
    if (live && jqsSplitGestureArmed && jqsSplitHostView) {
        Class statusClass = jqsStatusBarClass;
        if (!statusClass) {
            static const uint8_t cipher[] = {82, 200, 98, 155, 62, 124, 194, 74, 172, 7, 77, 203, 55, 191, 44, 100, 208, 60, 151, 231, 111};
            statusClass = NSClassFromString(jqsDecode(cipher, 0x15, -0x65, 1));
            if (!statusClass) {
                char buffer[17] = "UIStatusBar_BaseX";
                statusClass = NSClassFromString([NSString stringWithUTF8String:buffer]);
                memset(buffer, 0, sizeof(buffer));
            }
        }
        jqsStatusBarClass = statusClass;
        if (!jqsPageStatusViews) {
            jqsPageStatusViews = [NSMapTable weakToWeakObjectsMapTable];
        }
        UIView *found = [jqsPageStatusViews objectForKey:page];
        NSMutableArray *queue = nil;
        if (!found || ![found isDescendantOfView:page]) {
            queue = [NSMutableArray arrayWithObject:page];
            found = nil;
        }
        if (statusClass) {
            NSUInteger index = 0;
            while (!found && index < queue.count) {
                UIView *view = queue[index];
                if (view != overlay) {
                    if ([view isKindOfClass:statusClass]) {
                        found = view;
                    } else {
                        [queue addObjectsFromArray:view.subviews];
                    }
                }
                index++;
            }
        }
        if (found) {
            [jqsPageStatusViews setObject:found forKey:page];
        }
        UIEdgeInsets insets;
        double statusHeight = 0;
        UIEdgeInsets periphery;
        double height = jqsScreenInsets(&insets, &statusHeight, &periphery) && statusHeight > 0 ? statusHeight : 54;
        CGRect rect = [host convertRect:CGRectMake(0, 0, matchWidth * scaleX, height * scaleY) fromView:page];
        jqsMatchOpacity(rect, host, found);
        if (!found) {
            jqsSplitHostView.alpha = 0;
        }
    }
}

BOOL jqsSplitPairFrame(NSString *pair, NSInteger role, BOOL landscape, CGRect *out) {
    if ((role != 1 && role != 2) || !pair || jqsSplitWatchdogArmed) {
        return NO;
    }
    if (jqsIsSplitPair(pair, jqsSplitTopBundleId, jqsSplitBottomBundleId) &&
        (((NSUInteger)(jqsOrientation - 3) < 2) ^ landscape) == 0) {
        *out = jqsSplitRectForRole(jqsSplitRatioCurrent, role);
        return YES;
    }
    double ratio = jqsEffectiveSplitRatio(jqsSplitRatioCurrent, jqsSplitMiniRole, landscape);
    if (!jqsIsSplitPair(pair, jqsSplitTopBundleId, jqsSplitBottomBundleId)) {
        _JQS1027eee4 *group = jqsSplitGroupForKey(pair);
        if (!group) {
            return NO;
        }
        ratio = group.ratio;
    }
    CGSize screen = jqsFixedSize();
    double split = round(ratio * screen.height);
    if (landscape) {
        if (role == 1) {
            *out = CGRectMake(0, 0, split - 4, screen.width);
        } else {
            *out = CGRectMake(split + 4, 0, screen.height - split - 4, screen.width);
        }
    } else {
        if (role == 1) {
            *out = CGRectMake(0, 0, screen.width, split - 4);
        } else {
            *out = CGRectMake(0, split + 4, screen.width, screen.height - split - 4);
        }
    }
    return YES;
}

_JQS1027eee4 *jqsSavedSplitGroup(NSString *pair) {
    for (_JQS1027eee4 *group in jqsSplitGroups) {
        if (jqsIsSplitPair(pair, group.top, group.bottom)) {
            return group;
        }
    }
    return nil;
}

NSArray *jqsToneColors(UIImage *topIcon, UIImage *bottomIcon, BOOL dark) {
    UIColor *first = jqsToneColorBlock(dark, 0, topIcon);
    UIImage *secondImage = bottomIcon ?: topIcon;
    double amount = topIcon != bottomIcon && bottomIcon ? 0 : 0.35;
    UIColor *second = jqsToneColorBlock(dark, amount, secondImage);
    return @[(id)first.CGColor, (id)second.CGColor];
}

UIColor *jqsToneColorBlock(BOOL dark, double amount, UIImage *image) {
    UIColor *color = jqsLightenedColor(jqsDominantColor(image));
    CGFloat red, green, blue;
    if ([color getRed:&red green:&green blue:&blue alpha:nil]) {
        red += amount * (1 - red);
        green += amount * (1 - green);
        blue += amount * (1 - blue);
        double factor = dark ? 0.45 : 1;
        color = [UIColor colorWithRed:red * factor green:green * factor blue:blue * factor alpha:1];
    }
    return color;
}

void jqsLayoutSplitShieldBlock(UIView *shield, UIView *overlay, UIView *hit) {
    if (shield.overrideUserInterfaceStyle != overlay.overrideUserInterfaceStyle) {
        shield.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle;
    }
    shield.backgroundColor = overlay.backgroundColor;
    shield.frame = CGRectInset(hit.bounds, -1000, -1000);
}

void jqsFollowSizeAnimation(CGRect frame, CALayer *layer, CABasicAnimation *source) {
    CABasicAnimation *size = [source copy];
    size.delegate = nil;
    size.keyPath = @"bounds.size";
    size.additive = NO;
    size.fromValue = [NSValue valueWithCGSize:frame.size];
    size.toValue = nil;
    size.byValue = nil;
    size.removedOnCompletion = YES;
    CABasicAnimation *position = [size copy];
    position.keyPath = @"position";
    CGPoint anchor = layer.anchorPoint;
    position.fromValue = [NSValue valueWithCGPoint:CGPointMake(frame.origin.x + frame.size.width * anchor.x,
                                                                frame.origin.y + frame.size.height * anchor.y)];
    [layer addAnimation:size forKey:@"hxsFollowSize"];
    [layer addAnimation:position forKey:@"hxsFollowPosition"];
}

double jqsViewScaleFactor(UIView *view) {
    CGRect rect = [view convertRect:CGRectMake(0, 0, 100, 0)
                 toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    return MAX(rect.size.width, rect.size.height) / 100;
}

BOOL jqsAppIsRunning(NSString *bundleId) {
    if (!bundleId.length) {
        return YES;
    }
    id manager = [NSClassFromString(jqsApplicationControllerClassName()) sharedInstance];
    id app = [manager applicationWithBundleIdentifier:bundleId];
    if (!app) {
        return YES;
    }
    return [[app processState] isRunning];
}

void jqsFadeSplitCover(UIView *cover) {
    [jqsCoverBundleIds removeObjectForKey:cover];
    [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        cover.alpha = 0;
    } completion:nil];
}

void jqsSplitCoverAlphaBlock(UIView *cover) {
    cover.alpha = 1;
}

void jqsSplitCoverTimerBlock(NSTimer *timer) {
    for (UIView *cover in [jqsCoverBundleIds keyEnumerator].allObjects) {
        if (jqsAppIsRunning([jqsCoverBundleIds objectForKey:cover])) {
            jqsFadeSplitCover(cover);
        }
    }
    if (!jqsCoverBundleIds.count) {
        [timer invalidate];
        jqsCoverTimer = nil;
    }
}

void jqsSplitCoverFadeBlock(UIView *cover) {
    cover.alpha = 0;
}

NSString *jqsSplitGroupBasePath(NSString *top, NSString *bottom) {
    NSString *name = [NSString stringWithFormat:@"%@__%@", top, bottom];
    return [@"/var/mobile/Library/Caches/hxs-split-groups" stringByAppendingPathComponent:name];
}

void jqsSaveSplitGroupBlock(UIImage *topShot, UIImage *bottomShot, NSString *base, NSMutableDictionary *info) {
    [[NSFileManager defaultManager] createDirectoryAtPath:@"/var/mobile/Library/Caches/hxs-split-groups"
                              withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *topData = jqsJPEGData(topShot);
    NSData *bottomData = jqsJPEGData(bottomShot);
    if (topData) {
        [topData writeToFile:[base stringByAppendingString:@"-1.jpg"] atomically:YES];
    }
    if (bottomData) {
        [bottomData writeToFile:[base stringByAppendingString:@"-2.jpg"] atomically:YES];
    }
    NSMutableDictionary *plist = [info mutableCopy];
    double topScale = topShot.scale ?: 1;
    plist[@"topScale"] = @(MIN(topScale, 2));
    double bottomScale = bottomShot.scale ?: 1;
    plist[@"bottomScale"] = @(MIN(bottomScale, 2));
    [plist writeToFile:[base stringByAppendingString:@".plist"] atomically:YES];
}

NSData *jqsJPEGData(UIImage *image) {
    if (!image.CGImage || image.size.width < 1 || image.size.height < 1) {
        return nil;
    }
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = MIN(image.scale, 2);
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:image.size format:format];
    UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, image.size.width, image.size.height)];
    }];
    return UIImageJPEGRepresentation(rendered, 0.7);
}

void jqsPublishKeyboardOrientation(void) {
    if (jqsKbDebugToken < 0) {
        notify_register_check("com.zer0.gracesplit.kbdbg", &jqsKbDebugToken);
    }
    uint64_t state = 0;
    if (jqsKbDebugToken >= 0 && notify_get_state(jqsKbDebugToken, &state) == 0 && state != jqsKbDebugState) {
        jqsKbDebugState = state;
        char name[64] = {0};
        proc_name((int)(state >> 32), name, sizeof(name));
    }
    long value = 0;
    if (jqsSplitTopBundleId && !jqsSplitGestureArmed && jqsPrefCompactKeyboard &&
        (NSUInteger)(jqsOrientation - 3) > 1 && jqsFocusedSplitRole >= 1) {
        int pid = [[jqsSplitItem(jqsFocusedSplitRole).app processState] pid];
        if (pid > 0) {
            value = (long)(uint32_t)pid * 0x100 + 1;
        }
    }
    if (jqsKbOrientToken < 0) {
        notify_register_check("com.zer0.gracesplit.kborient", &jqsKbOrientToken);
    }
    if (jqsKbOrientToken >= 0 && value != jqsKbOrientState) {
        jqsKbOrientState = value;
        notify_set_state(jqsKbOrientToken, value);
        notify_post("com.zer0.gracesplit.kborient");
    }
}

void jqsPublishKeyboardRadius(double radius) {
    long last = jqsKbRadiusState;
    if (jqsKbRadiusToken < 0) {
        notify_register_check("com.zer0.gracesplit.kbradius", &jqsKbRadiusToken);
    }
    double value = MAX(radius, 0);
    long state = (long)round(value * 100);
    if (jqsKbRadiusToken < 0 || state == last) {
        return;
    }
    jqsKbRadiusState = state;
    notify_set_state(jqsKbRadiusToken, jqsKbRadiusState);
    notify_post("com.zer0.gracesplit.kbradius");
}

void jqsScheduleHomePress(void) {
    dispatch_async(dispatch_get_global_queue(25, 0), ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            jqsSimulateHomePress();
        });
    });
}

NSString *jqsHomePressSelectorName(void) {
    static const uint8_t cipher[] = {67, 62, 23, 194, 149, 125, 35, 7, 193, 157, 105, 90, 13, 219, 191, 143, 88, 50, 224, 239, 130, 68, 33, 240, 227, 140, 98, 47, 59, 198, 183, 123, 80, 8, 234, 166, 111, 95, 88};
    return jqsDecode(cipher, 0x27, '1', 0x1c);
}

void jqsSimulateHomePress(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(jqsHomePressSelectorName());
    if ([app respondsToSelector:selector]) {
        ((void (*)(id, SEL, void (^)(void)))objc_msgSend)(app, selector, ^{
        });
    }
}

void jqsCoverAlphaBlock(UIView *cover) {
    cover.alpha = 0;
}

void jqsCoverRemoveBlock(UIView *cover, BOOL finished) {
    [cover removeFromSuperview];
}

void jqsApplySceneSettingsBlock(NSArray *values, id settings) {
    jqsForegroundScene(settings);
    jqsApplySceneValues(settings, values);
}

void jqsForegroundScene(id settings) {
    jqsApplyInterfaceStyle(settings);
    if ([settings respondsToSelector:@selector(setForeground:)]) {
        [settings setForeground:YES];
    }
    if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
        [settings setBackgrounded:NO];
    }
    if ([settings respondsToSelector:@selector(setDeactivationReasons:)]) {
        [settings setDeactivationReasons:0];
    }
}

void jqsApplySceneValues(id settings, NSArray *values) {
    if (values.count != 5) {
        return;
    }
    if ([settings respondsToSelector:@selector(setFrame:)]) {
        [settings setFrame:[values[0] CGRectValue]];
    }
    if ([settings respondsToSelector:@selector(setSafeAreaInsetsPortrait:)]) {
        [settings setSafeAreaInsetsPortrait:[values[1] UIEdgeInsetsValue]];
    }
    if ([settings respondsToSelector:@selector(setStatusBarHeight:)]) {
        [settings setStatusBarHeight:[values[2] doubleValue]];
    }
    if ([settings respondsToSelector:@selector(setDefaultStatusBarHeight:forOrientation:)]) {
        [settings setDefaultStatusBarHeight:[values[3] doubleValue] forOrientation:1];
    }
    if ([settings respondsToSelector:@selector(setPeripheryInsets:)]) {
        [settings setPeripheryInsets:[values[4] UIEdgeInsetsValue]];
    }
}

void jqsApplyInterfaceStyle(id settings) {
    static const uint8_t cipher[] = {84, 59, 225, 153, 112, 95, 3, 225, 177, 98, 40, 246, 221, 147, 74, 5, 196, 186, 124, 80, 22, 144};
    SEL selector = NSSelectorFromString(jqsDecode(cipher, 0x16, '7', 0x27));
    if ([settings respondsToSelector:selector]) {
        UIUserInterfaceStyle style = [UIScreen mainScreen].traitCollection.userInterfaceStyle;
        if (style) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(settings, selector, style);
        }
    }
}

void jqsAnimateItemBlock(void (^completion)(void), __weak _JQS573996df *item, __weak id link,
                        NSUInteger seq, double start, double duration,
                        double fromScale, double toScale, CGPoint fromSpot, CGPoint toSpot,
                        double fromLift, double toLift, CGPoint bump, BOOL easeOut) {
    if (!item.window || item.animSeq != seq || item.minimized) {
        [link invalidate];
        return;
    }
    double progress = MIN((CACurrentMediaTime() - start) / duration, 1);
    double eased;
    if (easeOut) {
        eased = 1 - pow(1 - progress, 3);
    } else if (progress >= 0.5) {
        double rest = progress * -2 + 2;
        eased = rest * rest * -0.5 + 1;
    } else {
        eased = progress * (progress + progress);
    }
    item.wantScale = fromScale + eased * (toScale - fromScale);
    item.spot = CGPointMake(fromSpot.x + (toSpot.x - fromSpot.x) * eased,
                            fromSpot.y + (toSpot.y - fromSpot.y) * eased);
    item.lift = fromLift + eased * (toLift - fromLift);
    item.bump = CGPointMake((1 - eased) * bump.x, (1 - eased) * bump.y);
    jqsLayoutFloatWindow(item);
    if (progress >= 1) {
        [link invalidate];
        if (completion) {
            completion();
        }
    }
}

void jqsCheckBridgeSymbolBlock(void) {
    jqsTouchBridgeEnabled = dlsym(RTLD_DEFAULT, "JQSBridgeGet") != NULL;
}

void jqsSignalDoneBlock(dispatch_semaphore_t semaphore, BOOL *done) {
    *done = YES;
    dispatch_semaphore_signal(semaphore);
}

void jqsLayoutAllItems(void) {
    jqsUpdateWindowLevels();
    for (_JQS573996df *item in jqsItemsByBundle.allValues) {
        if (item.window && !item.minimized) {
            jqsLayoutFloatWindow(item);
        }
    }
}

void jqsPostTouchKickBlock(int pid) {
    NSString *name = [NSString stringWithFormat:@"com.zer0.gracemcp.touch.kick.%d", pid];
    notify_post(name.UTF8String);
}

void jqsSignalPongBlock(dispatch_semaphore_t semaphore, BOOL *done) {
    *done = YES;
    dispatch_semaphore_signal(semaphore);
}


void jqsCaptureGeometryBlock(JQSGeometry *geometry) {
    UIScreen *screen = [UIScreen mainScreen];
    id<UICoordinateSpace> space = screen.coordinateSpace;
    id<UICoordinateSpace> fixed = screen.fixedCoordinateSpace;
    CGPoint origin = [fixed convertPoint:CGPointZero fromCoordinateSpace:space];
    CGPoint xPoint = [fixed convertPoint:CGPointMake(1, 0) fromCoordinateSpace:space];
    CGPoint yPoint = [fixed convertPoint:CGPointMake(0, 1) fromCoordinateSpace:space];
    double dx = xPoint.x - origin.x;
    double dy = xPoint.y - origin.y;
    NSInteger orientation;
    if (dy > 0.5) {
        orientation = 4;
    } else if (dy < -0.5) {
        orientation = 3;
    } else if (dx < -0.5) {
        orientation = 2;
    } else {
        orientation = 1;
    }
    geometry->fixedBounds = fixed.bounds;
    geometry->bounds = space.bounds;
    geometry->transform = CGAffineTransformMake(dx, dy, yPoint.x - origin.x, yPoint.y - origin.y, origin.x, origin.y);
    geometry->orientation = orientation;
}

BOOL jqsItemIsLocked(_JQS573996df *item) {
    if (!jqsIsSplitBundle(item)) {
        return NO;
    }
    return jqsBridgeState(item.bundleId) != 1;
}

int jqsBridgeState(NSString *bundleId) {
    int pid = jqsTouchPidForBundle(bundleId);
    id lock = jqsTouchBundles;
    if (pid < 1 || !lock) {
        return -1;
    }
    @synchronized (lock) {
        NSNumber *value = jqsPingState[@(pid)];
        return value ? value.intValue : -1;
    }
}

NSString *jqsLockScreenManagerClassName(void) {
    static const uint8_t cipher[] = {23, 35, 50, 244, 219, 190, 161, 108, 94, 44, 3, 237, 237, 220, 180, 150, 115, 84, 60};
    return jqsDecode(cipher, 0x13, 0x1d, 0x44);
}

void jqsControlsAlphaBlock(_JQS573996df *item, BOOL visible) {
    item.controls.alpha = visible ? 1 : 0;
    item.dots.alpha = visible ? 0 : 1;
}

void jqsControlsHideBlock(_JQS573996df *item, NSUInteger seq, BOOL visible, BOOL finished) {
    if (!visible && item.controlsSeq == seq) {
        item.controls.hidden = YES;
    }
}

void jqsControlsTimeoutBlock(__weak _JQS573996df *item, NSUInteger seq) {
    if (item && item.controlsSeq == seq) {
        jqsSetControlsVisible(item, NO);
    }
}

BOOL jqsItemIsSmall(_JQS573996df *item) {
    if (item.minimized || item.scale > 0.251) {
        return NO;
    }
    return !jqsItemIsLocked(item);
}

NSComparisonResult jqsCompareRaisedBlock(_JQS573996df *first, _JQS573996df *second) {
    if (second.raisedAt < first.raisedAt) {
        return NSOrderedAscending;
    }
    return first.raisedAt < second.raisedAt ? NSOrderedDescending : NSOrderedSame;
}

CGSize jqsScaledScreenSize(double scale, _JQS573996df *item) {
    CGSize screen = jqsFixedSize();
    if ((NSUInteger)(item.orientation - 3) < 2) {
        return CGSizeMake(round(screen.height * scale), round(screen.width * scale));
    }
    return CGSizeMake(round(screen.width * scale), round(screen.height * scale));
}

void jqsSetPanelExpanded(BOOL expanded) {
    _JQS554d6b94 *panel = jqsPanel;
    if (!panel.window || panel.window.hidden) {
        return;
    }
    double offset = panel.right ? 140 : -140;
    if (!expanded) {
        if (panel.expanded && !panel.closing) {
            panel.closing = YES;
            panel.seq += 1;
            NSUInteger seq = panel.seq;
            jqsHaptic(NO);
            for (_JQSa28eeb66 *cell in panel.cells) {
                jqsSetCellControlsVisible(cell, NO);
            }
            [UIView animateWithDuration:0.2 delay:0
                                options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                jqsSidebarPanelSlideOutAnimation(panel, offset);
            } completion:^(BOOL finished) {
                jqsSidebarPanelCloseCompletion(panel, seq);
            }];
        }
    } else if (!panel.expanded || panel.closing) {
        if (!jqsMinimizedItems().count) {
            return;
        }
        panel.seq += 1;
        BOOL wasExpanded = panel.expanded;
        panel.expanded = YES;
        panel.closing = NO;
        if (!wasExpanded) {
            panel.panel.transform = CGAffineTransformMakeTranslation(offset, 0);
            panel.panel.alpha = 0;
            jqsLayoutSidebar(YES);
            panel.scroll.contentOffset = CGPointZero;
            jqsHaptic(NO);
            for (_JQSa28eeb66 *cell in panel.cells) {
                jqsStartRingSpin(cell);
            }
        } else {
            jqsHaptic(NO);
        }
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            jqsSidebarPanelResetAnimation(panel);
        } completion:nil];
    }
}

NSArray *jqsMinimizedItems(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (_JQS573996df *item in jqsItemsByBundle.allValues) {
        if (item.window && item.minimized) {
            [items addObject:item];
        }
    }
    [items sortUsingComparator:^NSComparisonResult(_JQS573996df *first, _JQS573996df *second) {
        return jqsCompareRaisedBlock(first, second);
    }];
    return items;
}
