#import "GraceSplit.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdint.h>
#import <string.h>
#import <time.h>





static char jqsLoopKey;


static NSString *jqsDecodeString(const uint8_t *cipher, NSInteger length,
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

void jqsDrawSplitIcon(UIColor *firstColor, UIColor *secondColor,
                     UIImage *firstImage, UIImage *secondImage,
                     CGFloat width, CGFloat height,
                     UIGraphicsImageRendererContext *context) {
    CGContextRef ctx = context.CGContext;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = @[(id)firstColor.CGColor, (id)secondColor.CGColor];
    CGFloat locations[2] = {0.15, 0.85};
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
    CGColorSpaceRelease(space);
    void (^drawGradient)(void) = ^{
        CGContextDrawLinearGradient(ctx, gradient, CGPointZero,
                                    CGPointMake(width, height),
                                    kCGGradientDrawsBeforeStartLocation |
                                    kCGGradientDrawsAfterEndLocation);
    };
    drawGradient();
    CGFloat x = width - 16 - 104;
    CGFloat y = height - 16 - 104;
    CGContextSaveGState(ctx);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(16, 16, 104, 104)
                                cornerRadius:24] addClip];
    [firstImage drawInRect:CGRectMake(16, 16, 104, 104)];
    CGContextRestoreGState(ctx);
    CGContextSaveGState(ctx);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(x, y, 104, 104), -5, -5)
                                cornerRadius:29] addClip];
    drawGradient();
    CGContextRestoreGState(ctx);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, 104, 104)
                                cornerRadius:24] addClip];
    [secondImage drawInRect:CGRectMake(x, y, 104, 104)];
    CGGradientRelease(gradient);
}

NSString *jqsSBIconControllerClassName(void) {
    char buffer[17] = "SBIconController";
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, 17);
    return result;
}

NSString *jqsBookmarkIconSelectorName(void) {
    static const uint8_t cipher[] = {45, 213, 74, 251, 150, 7, 163, 87, 238, 113, 18, 134, 21, 209, 91, 195, 154, 8, 150, 44, 194, 102, 200, 136, 50, 172, 89, 241, 101, 7, 188, 54, 149};
    return jqsDecodeString(cipher, 0x21, 'k', 0x4f);
}

NSString *jqsWebClipKeyName(void) {
    static const uint8_t cipher[] = {124, 57, 207, 189, 35, 201, 129};
    return jqsDecodeString(cipher, 7, 'Q', 0x0b);
}

UIColor *jqsSplitTrackColor(UITraitCollection *traits) {
    if (traits.userInterfaceStyle == UIUserInterfaceStyleDark) {
        return [UIColor colorWithWhite:1 alpha:0.12];
    }
    return [UIColor colorWithWhite:0 alpha:0.1];
}


void jqsCloseSplitPartner(NSString *bundleId) {
    if (jqsSplitTopBundleId == nil || jqsSplitBottomBundleId == nil || jqsSplitGestureArmed) return;
    NSString *other = nil;
    if ([bundleId isEqualToString:jqsSplitTopBundleId]) {
        other = jqsSplitBottomBundleId;
    } else if ([bundleId isEqualToString:jqsSplitBottomBundleId]) {
        other = jqsSplitTopBundleId;
    }
    if (bundleId != nil && other != nil) {
        jqsAnimateSplitClose(bundleId, ^{
            jqsSplitFlashing = YES;
            jqsTeardownSplit(NO);
            jqsSplitFlashing = NO;
            jqsCloseItemForBundle(other);
            jqsCloseAndRelaunch(bundleId);
        });
    }
}


void jqsAnimateSplitClose(NSString *bundleId, void (^completion)(void)) {
    _JQS573996df *item = jqsItemsByBundle[bundleId];
    NSString *otherId = [bundleId isEqualToString:jqsSplitTopBundleId] ? jqsSplitBottomBundleId : jqsSplitTopBundleId;
    _JQS573996df *other = jqsItemsByBundle[otherId];
    for (NSInteger role = 1; role < 3; role++) {
        jqsSetSplitMenuMode(jqsSplitItem(role), NO);
    }
    jqsSetSplitButtonsVisible(NO);
    if (item.window == nil || item.splitAway || jqsSplitGestureArmed) {
        completion();
        return;
    }
    jqsSetSplitCover(item, NO);
    item.content.clipsToBounds = YES;
    item.content.layer.cornerRadius = 26;
    item.content.layer.cornerCurve = kCACornerCurveContinuous;
    jqsShowClip(item, YES, item.iconImage, nil);
    item.window.windowLevel = UIWindowLevelStatusBar - 2 + 1.7;
    CGSize size = jqsFixedSize();
    BOOL landscape = (NSUInteger)(jqsOrientation - 3) < 2;
    CGFloat first = landscape ? size.height : size.width;
    CGFloat second = landscape ? size.width : size.height;
    UIWindow *otherWindow = other.window;
    [UIView animateWithDuration:0.2 animations:^{
        jqsBar.window.alpha = 0;
    }];
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.92
          initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        jqsApplySplitFrame(CGRectMake(0, 0, first, second), item);
        item.content.layer.cornerRadius = jqsDisplayCornerRadius();
        otherWindow.alpha = 0;
        otherWindow.transform = CGAffineTransformMakeScale(0.9, 0.9);
    } completion:^(BOOL finished) {
        _JQS573996df *closing = jqsItemsByBundle[bundleId];
        UIWindow *cover = jqsSnapshotCoverWindow(closing);
        if (closing != nil) {
            UIView *loop = objc_getAssociatedObject(closing, &jqsLoopKey);
            [loop removeFromSuperview];
            objc_setAssociatedObject(closing, &jqsLoopKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            closing.content.clipsToBounds = NO;
            closing.content.layer.cornerRadius = 0;
        }
        otherWindow.alpha = 1;
        otherWindow.transform = CGAffineTransformIdentity;
        if (jqsSplitTopBundleId != nil) {
            jqsLayoutSplitWindows();
        }
        jqsUpdateWindowLevels();
        jqsSplitSwapPendingId = bundleId;
        jqsSplitSwapTime = CACurrentMediaTime();
        completion();
        jqsFadeSnapshotCover(CACurrentMediaTime(), cover, bundleId);
    }];
}

UIWindow *jqsWindowWithScene(Class cls, UIWindowScene *scene) {
    if (scene == nil) {
        return [[cls alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }
    return [[cls alloc] initWithWindowScene:scene];
}

UIWindow *jqsSnapshotCoverWindow(_JQS573996df *item) {
    if (item.window == nil) return nil;
    UIView *snapshot = [item.window snapshotViewAfterScreenUpdates:NO];
    if (snapshot == nil) return nil;
    UIWindowScene *scene = [jqsSceneManager() windowScene];
    UIWindow *cover = jqsWindowWithScene([_JQS0d5e4b2e class], scene);
    cover.userInteractionEnabled = NO;
    cover.backgroundColor = [UIColor clearColor];
    cover.windowLevel = UIWindowLevelStatusBar + 30;
    cover.frame = item.window.frame;
    snapshot.frame = cover.bounds;
    [cover addSubview:snapshot];
    cover.hidden = NO;
    return cover;
}


void jqsFadeSnapshotCover(double startedAt, UIWindow *cover, NSString *bundleId) {
    if (cover == nil) return;
    if ([jqsForegroundBundleId() isEqualToString:bundleId] ||
        CACurrentMediaTime() - startedAt >= 2.5) {
        if (jqsBar != nil && !jqsSplitGestureArmed) {
            jqsBar.window.alpha = 1;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120000000),
                       dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
                cover.alpha = 0;
            } completion:^(BOOL finished) {
                cover.hidden = YES;
            }];
        });
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50000000),
                       dispatch_get_main_queue(), ^{
            jqsFadeSnapshotCover(startedAt, cover, bundleId);
        });
    }
}

NSString *jqsFrontMostApplicationSelectorName(void) {
    static const uint8_t cipher[] = {97, 254, 99, 2, 167, 80, 247, 140, 36, 206, 100, 0, 190, 82, 202, 159, 33, 193, 100, 60, 189, 64, 224, 180, 38, 199, 116, 16, 185, 90, 232, 148, 49, 209};
    return jqsDecodeString(cipher, 0x22, 'a', 0x3e);
}

NSString *jqsForegroundBundleId(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(jqsFrontMostApplicationSelectorName());
    id front = nil;
    if ([app respondsToSelector:selector]) {
        front = ((id (*)(id, SEL))objc_msgSend)(app, selector);
    }
    id bundleId = jqsValueForKeySafe(front, @"bundleIdentifier");
    if (![bundleId isKindOfClass:[NSString class]] ||
        [bundleId length] == 0 || !jqsAppIsForeground(bundleId) ||
        ([bundleId isEqualToString:@"com.apple.webapp"] &&
         (jqsSplitTopBundleId == nil || !jqsSplitHostActive))) {
        return nil;
    }
    return bundleId;
}

void jqsWarmBundleAsync(NSString *bundleId) {
    // 用默认 QOS 的主线程下一轮拉起；后台 QOS(25) 会被系统延后，表现为“点全屏卡一会”
    dispatch_async(dispatch_get_main_queue(), ^{
        jqsOpenApplication(bundleId);
    });
}

void jqsLayoutSplitTick(void) {
    jqsLayoutSplitWindows();
}

void jqsRestoreSplitChromeIfNeeded(__weak _JQS573996df *item) {
    if (item.splitRole != 0 && item.splitRole != jqsSplitMiniRole) {
        jqsSetSplitCover(item, NO);
    }
}

void jqsShowToast(NSString *text, NSInteger style, NSInteger seconds) {
    if (text.length == 0) return;
    NSRange range = [text rangeOfString:@" 打不开，系统拒绝启动"];
    if (range.location == NSNotFound) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [jqsToastWindow setHidden:YES];
            jqsToastWindow = nil;
            UIFont *font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
            CGRect screen = [UIScreen mainScreen].bounds;
            CGFloat limit = MIN(screen.size.width, screen.size.height) - 64;
            NSDictionary *attributes = @{NSFontAttributeName: font};
            CGRect textRect = [text boundingRectWithSize:CGSizeMake(limit, 200)
                                                 options:NSStringDrawingUsesLineFragmentOrigin
                                              attributes:attributes context:nil];
            CGFloat width = ceil(textRect.size.width) + 32;
            CGFloat height = ceil(textRect.size.height) + 18;
            id scene = [jqsSceneManager() windowScene];
            UIWindow *window = nil;
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                window = [[UIWindow alloc] initWithWindowScene:scene];
            } else {
                window = [UIWindow new];
            }
            window.frame = CGRectMake((screen.size.width - width) * 0.5, 54, width, height);
            window.windowLevel = UIWindowLevelStatusBar + 40;
            window.userInteractionEnabled = NO;
            BOOL colored = (NSUInteger)(style - 1) < 2;
            if (colored) {
                window.backgroundColor = [UIColor colorWithRed:1 green:0.867 blue:0.341 alpha:1];
            } else {
                window.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.92];
            }
            window.layer.cornerRadius = height * 0.5;
            window.layer.cornerCurve = kCACornerCurveContinuous;
            UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(window.bounds, 16, 0)];
            label.text = text;
            label.font = font;
            label.numberOfLines = 0;
            label.textAlignment = NSTextAlignmentCenter;
            if (colored) {
                label.textColor = [UIColor colorWithWhite:0 alpha:0.8];
            } else {
                label.textColor = [UIColor whiteColor];
            }
            [window addSubview:label];
            window.alpha = 0;
            window.hidden = NO;
            [UIView animateWithDuration:0.2 animations:^{
                window.alpha = 1;
            }];
            NSInteger seq = jqsToastSeq + 1;
            NSInteger delay = seconds < 2 ? 1 : seconds;
            jqsToastWindow = window;
            jqsToastSeq = seq;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * 1000000000LL),
                           dispatch_get_main_queue(), ^{
                if (seq != jqsToastSeq) return;
                [UIView animateWithDuration:0.25 animations:^{
                    window.alpha = 0;
                } completion:^(BOOL finished) {
                    if (seq == jqsToastSeq) {
                        window.hidden = YES;
                        jqsToastWindow = nil;
                    }
                }];
            });
        });
    } else {
        NSString *name = [text substringToIndex:range.location];
        NSString *title = [NSString stringWithFormat:@"无法打开“%@”", name];
        NSString *message = @"系统拒绝启动这个 App，可能已不再可用或证书已失效。请在主屏幕上点开看看，或重新安装后再试。";
        dispatch_async(dispatch_get_main_queue(), ^{
            if (jqsAlertWindow != nil) return;
            id scene = [jqsSceneManager() windowScene];
            UIWindow *window = [UIWindow alloc];
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                window = [window initWithWindowScene:scene];
            } else {
                window = [window initWithFrame:[UIScreen mainScreen].bounds];
            }
            window.windowLevel = UIWindowLevelStatusBar + 50;
            window.backgroundColor = [UIColor clearColor];
            UIViewController *root = [UIViewController new];
            root.view.backgroundColor = [UIColor clearColor];
            window.rootViewController = root;
            window.hidden = NO;
            jqsAlertWindow = window;
            UIAlertController *alert =
                [UIAlertController alertControllerWithTitle:title
                                                    message:message
                                             preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好"
                                                       style:UIAlertActionStyleDefault
                                                     handler:^(UIAlertAction *action) {
                jqsAlertWindow.hidden = YES;
                jqsAlertWindow = nil;
            }]];
            [root presentViewController:alert animated:YES completion:nil];
        });
    }
}

void jqsHideToastWindow(UIWindow *window) {
    window.hidden = YES;
    jqsToastWindow = nil;
}

NSString *jqsSearchFieldText(UITextField *field) {
    NSString *text = field.text ?: @"";
    UITextRange *marked = field.markedTextRange;
    NSString *markedText = marked ? [field textInRange:marked] : nil;
    if (markedText.length != 0 && ![text containsString:markedText]) {
        text = [text stringByAppendingString:markedText];
    }
    return text;
}

BOOL jqsIsNotSplitBundle(NSString *bundleId) {
    if ([bundleId isEqualToString:jqsSplitTopBundleId ?: @""]) return NO;
    return ![bundleId isEqualToString:jqsSplitBottomBundleId ?: @""];
}

NSString *jqsIsIconVisibleSelectorName(void) {
    static const uint8_t cipher[] = {176, 133, 90, 83, 34, 4, 209, 205, 178, 183, 153, 116, 80, 104};
    return jqsDecodeString(cipher, 0xe, 0x1d, -0x27);
}


void jqsLayoutSplitMenuApps(_JQS573996df *item) {
    UIView *container = [item.splitMenu viewWithTag:3];
    UIScrollView *scroll = (UIScrollView *)[container viewWithTag:33];
    UITextField *field = (UITextField *)[container viewWithTag:32];
    if (scroll == nil) return;
    for (UIView *subview in [scroll.subviews copy]) {
        if (subview.tag > 999) {
            [subview removeFromSuperview];
        }
    }
    NSMutableArray *targets = [item.splitMenuTargets mutableCopy];
    [targets filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
        return ![[object accessibilityHint] isEqualToString:@"cell"];
    }]];
    NSString *query = [jqsSearchFieldText(field)
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
    container.accessibilityValue = query;
    NSMutableArray *apps = nil;
    if (jqsSplitAppListCache == nil ||
        CACurrentMediaTime() - jqsSplitAppListCacheAt >= 30) {
        apps = [NSMutableArray array];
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
                if (![bundleId isKindOfClass:[NSString class]] ||
                    [bundleId length] == 0 || [seen containsObject:bundleId]) {
                    continue;
                }
                if ([model respondsToSelector:visibleSelector] &&
                    !((BOOL (*)(id, SEL, id))objc_msgSend)(model, visibleSelector, icon)) {
                    continue;
                }
                id name = jqsValueForKeySafe(icon, @"displayName");
                if (![name isKindOfClass:[NSString class]] || [name length] == 0) {
                    name = bundleId;
                }
                [seen addObject:bundleId];
                if (jqsPinyinCache == nil) {
                    jqsPinyinCache = [NSMutableDictionary dictionary];
                }
                NSArray *pinyin = jqsPinyinCache[name];
                if (pinyin == nil) {
                    NSMutableString *latin = [name mutableCopy];
                    CFStringTransform((__bridge CFMutableStringRef)latin, NULL,
                                      kCFStringTransformToLatin, NO);
                    CFStringTransform((__bridge CFMutableStringRef)latin, NULL,
                                      kCFStringTransformStripDiacritics, NO);
                    NSArray *words = [[latin lowercaseString]
                        componentsSeparatedByCharactersInSet:
                            [NSCharacterSet whitespaceCharacterSet]];
                    NSMutableString *initials = [NSMutableString string];
                    for (NSString *word in words) {
                        if (word.length != 0) {
                            [initials appendString:[word substringToIndex:1]];
                        }
                    }
                    pinyin = @[[words componentsJoinedByString:@""], initials];
                    jqsPinyinCache[name] = pinyin;
                }
                [apps addObject:@{@"bid": bundleId, @"name": name,
                                  @"py": pinyin[0], @"pyi": pinyin[1]}];
            }
        } @catch (NSException *exception) {
        }
        [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"name"] localizedStandardCompare:b[@"name"]];
        }];
        jqsSplitAppListCache = apps;
        jqsSplitAppListCacheAt = CACurrentMediaTime();
    } else {
        apps = jqsSplitAppListCache;
    }
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (NSDictionary *entry in apps) {
        names[entry[@"bid"]] = entry[@"name"];
    }
    CGFloat width = scroll.bounds.size.width;
    CGFloat contentWidth = width - 20;
    NSInteger columns = (NSInteger)floor(contentWidth / 78);
    if (columns < 5) columns = 4;
    NSMutableArray *sections = [NSMutableArray array];
    NSMutableArray *shown = [NSMutableArray array];
    NSString *title = nil;
    if (query.length == 0) {
        NSMutableArray *recentIds = [NSMutableArray array];
        id source = jqsMainSwitcherModel();
        SEL selector = NSSelectorFromString(jqsAppLayoutsSelectorName());
        id groups = nil;
        if ([source respondsToSelector:selector]) {
            groups = ((id (*)(id, SEL, BOOL))objc_msgSend)(source, selector, NO);
        }
        for (id group in groups) {
            for (id entry in jqsValueForKeySafe(group, @"allItems") ?: @[]) {
                id bundleId = jqsValueForKeySafe(entry, @"bundleIdentifier");
                if ([bundleId isKindOfClass:[NSString class]] &&
                    [bundleId length] != 0 &&
                    ![recentIds containsObject:bundleId] &&
                    ![bundleId isEqualToString:jqsSplitTopBundleId] &&
                    ![bundleId isEqualToString:jqsSplitBottomBundleId]) {
                    [recentIds addObject:bundleId];
                }
            }
            if (recentIds.count > 5) break;
        }
        NSMutableArray *recent = [NSMutableArray array];
        for (NSString *bundleId in recentIds) {
            if (jqsIsNotSplitBundle(bundleId) && (NSInteger)recent.count < columns) {
                [recent addObject:@{@"bid": bundleId,
                                    @"name": names[bundleId] ?: bundleId}];
            }
        }
        if (recent.count != 0) {
            [sections addObject:@[@"最近使用", recent]];
        }
        for (NSDictionary *entry in apps) {
            if (jqsIsNotSplitBundle(entry[@"bid"])) {
                [shown addObject:entry];
            }
        }
        title = @"全部 App";
    } else {
        NSString *needle = [[[query stringByReplacingOccurrencesOfString:@" " withString:@""]
            stringByReplacingOccurrencesOfString:@"'" withString:@""] lowercaseString];
        for (NSDictionary *entry in apps) {
            if (!jqsIsNotSplitBundle(entry[@"bid"])) continue;
            if ([entry[@"name"] localizedCaseInsensitiveContainsString:query] ||
                [entry[@"bid"] localizedCaseInsensitiveContainsString:query] ||
                (needle.length != 0 &&
                 ([entry[@"py"] containsString:needle] ||
                  [entry[@"pyi"] hasPrefix:needle]))) {
                [shown addObject:entry];
            }
        }
        title = @"搜索结果";
    }
    [sections addObject:@[title, shown]];
    __weak _JQS573996df *weakItem = item;
    CGFloat y = sections.count == 0 ? 10 : 2;
    if (sections.count != 0) {
        CGFloat cellWidth = contentWidth / columns;
        for (NSArray *section in sections) {
            UILabel *header = [UILabel new];
            header.tag = 1000;
            header.text = section[0];
            header.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
            header.textColor = [UIColor secondaryLabelColor];
            header.frame = CGRectMake(16, y, contentWidth, 22);
            [scroll addSubview:header];
            NSArray *entries = section[1];
            y += 26;
            CGFloat sectionHeight = 0;
            if (entries.count == 0) {
                UILabel *empty = [UILabel new];
                empty.tag = 1000;
                empty.text = @"没有找到";
                empty.font = [UIFont systemFontOfSize:14];
                empty.textColor = [UIColor tertiaryLabelColor];
                empty.textAlignment = NSTextAlignmentCenter;
                empty.frame = CGRectMake(0, y + 10, width, 30);
                [scroll addSubview:empty];
                sectionHeight = 50;
            } else {
                for (NSUInteger i = 0; i < entries.count; i++) {
                    NSString *bundleId = entries[i][@"bid"];
                    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
                    button.tag = 1000;
                    button.backgroundColor = [UIColor colorWithWhite:0 alpha:1.0 / 255];
                    button.frame = CGRectMake(cellWidth * (i % columns) + 10,
                                              y + 82 * (i / columns),
                                              cellWidth, 82);
                    UIImageView *icon = [[UIImageView alloc]
                        initWithImage:jqsAppIcon(bundleId)];
                    icon.frame = CGRectMake((cellWidth - 50) * 0.5, 6, 50, 50);
                    icon.layer.cornerRadius = 11;
                    icon.layer.cornerCurve = kCACornerCurveContinuous;
                    icon.clipsToBounds = YES;
                    icon.userInteractionEnabled = NO;
                    [button addSubview:icon];
                    UILabel *label = [UILabel new];
                    label.text = entries[i][@"name"];
                    label.font = [UIFont systemFontOfSize:11];
                    label.textAlignment = NSTextAlignmentCenter;
                    label.lineBreakMode = NSLineBreakByTruncatingTail;
                    label.frame = CGRectMake(2, 60, cellWidth - 4, 16);
                    label.userInteractionEnabled = NO;
                    [button addSubview:label];
                    _JQS61912705 *target = [_JQS61912705 new];
                    target.accessibilityHint = @"cell";
                    target.block = ^{
                        _JQS573996df *strongItem = weakItem;
                        if (strongItem == nil) return;
                        NSString *selfId = strongItem.bundleId;
                        jqsSetSplitMenuMode(strongItem, NO);
                        jqsShowClip(strongItem, YES, jqsAppIcon(bundleId), nil);
                        BOOL isTop = [selfId isEqualToString:jqsSplitTopBundleId];
                        NSString *other = isTop ? jqsSplitBottomBundleId : jqsSplitTopBundleId;
                        if (other == nil) {
                            jqsShowClip(jqsItemsByBundle[selfId], NO, nil, nil);
                        } else {
                            NSInteger role = isTop ? 1 : 2;
                            jqsLaunchSplitPartner(bundleId, ^(NSString *error) {
                                if (error == nil) {
                                    ((_JQS573996df *)jqsItemsByBundle[bundleId]).window.hidden = YES;
                                    jqsSplitStarting = YES;
                                    NSString *result = jqsStartSplit(
                                        role == 1 ? bundleId : other,
                                        role == 1 ? other : bundleId);
                                    jqsSplitStarting = NO;
                                    if (result == nil) {
                                        _JQS573996df *launched = jqsItemsByBundle[bundleId];
                                        launched.window.hidden = NO;
                                        jqsShowClip(launched, YES, launched.iconImage, nil);
                                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450000000),
                                                       dispatch_get_main_queue(), ^{
                                            jqsShowClip(jqsItemsByBundle[bundleId], NO, nil, nil);
                                        });
                                        _JQS573996df *replaced = jqsItemsByBundle[selfId];
                                        [replaced.window.layer removeAllAnimations];
                                        replaced.window.hidden = YES;
                                        jqsCloseItemForBundle(selfId);
                                    } else {
                                        jqsShowClip(jqsItemsByBundle[selfId], NO, nil, nil);
                                    }
                                } else {
                                    jqsShowClip(jqsItemsByBundle[selfId], NO, nil, nil);
                                    jqsShowToast(error, 0, 2);
                                }
                            });
                        }
                    };
                    [button addTarget:target action:@selector(fire:)
                     forControlEvents:UIControlEventTouchUpInside];
                    [targets addObject:target];
                    [scroll addSubview:button];
                }
                NSUInteger rows = (entries.count + columns - 1) / columns;
                sectionHeight = 82 * rows + 8;
            }
            y += sectionHeight;
        }
        y += 8;
    }
    item.splitMenuTargets = targets;
    scroll.contentSize = CGSizeMake(width, y);
}

void jqsSplitMenuSearchTick(__weak _JQS573996df *item, NSTimer *timer) {
    UIView *container = [item.splitMenu viewWithTag:3];
    if (item == nil || container == nil || container.hidden ||
        container.alpha < 0.01) {
        [timer invalidate];
        return;
    }
    UITextField *field = (UITextField *)[container viewWithTag:32];
    NSString *query = [jqsSearchFieldText(field)
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
    NSString *shown = container.accessibilityValue ?: @"";
    if (![query isEqualToString:shown]) {
        jqsLayoutSplitMenuApps(item);
    }
}

void jqsLaunchSplitPartner(NSString *bundleId, void (^completion)(NSString *)) {
    if (jqsSplitLaunching == nil) {
        jqsSplitLaunching = [NSMutableSet set];
    }
    if (((_JQS573996df *)jqsItemsByBundle[bundleId]).window == nil) {
        [jqsSplitLaunching addObject:bundleId];
    }
    CGRect bounds = [UIScreen mainScreen].fixedCoordinateSpace.bounds;
    jqsOpenFloatWindow(CGPointMake(bounds.size.width * 0.5, bounds.size.height * 0.5),
              bundleId, ^(NSString *error) {
        [jqsSplitLaunching removeObject:bundleId];
        if (completion != nil) {
            completion(error);
        }
    });
}

BOOL jqsIsWebAppSplit(NSString *bundleId) {
    if (jqsSplitTopBundleId == nil || !jqsSplitHostActive) return NO;
    return [bundleId isEqualToString:@"com.apple.webapp"];
}

void jqsStopThrowing(_JQS573996df *item, BOOL applyBump) {
    if (!item.throwing) return;
    item.throwing = NO;
    CALayer *layer = item.window.layer;
    CALayer *presentation = layer.presentationLayer;
    CGAffineTransform transform = CGAffineTransformIdentity;
    if (presentation != nil) {
        transform = CATransform3DGetAffineTransform(presentation.transform);
    }
    [layer removeAnimationForKey:@"throw"];
    if (applyBump) {
        JQSWindowLayout layout = jqsWindowGeom(item.window);
        CGAffineTransform inverse = CGAffineTransformInvert(layout.transform);
        CGPoint bump = item.bump;
        bump.x += inverse.tx + transform.ty * inverse.c + transform.tx * inverse.a;
        bump.y += inverse.ty + transform.ty * inverse.d + transform.tx * inverse.b;
        item.bump = bump;
        jqsLayoutFloatWindow(item);
    }
}

NSInteger jqsSplitOrientationForItem(_JQS573996df *item) {
    NSInteger orientation = jqsOrientation;
    if ((NSUInteger)(orientation - 3) >= 2) {
        orientation = 3;
    }
    if (item.bundleId != nil) {
        NSNumber *mark = jqsLandscapeToggleTimes[item.bundleId];
        if (mark != nil && CACurrentMediaTime() - mark.doubleValue < 1.5) {
            orientation = jqsIsLandscapeOnly(item) ? orientation + 1 : 1;
            return orientation;
        }
    }
    id settings = ((id (*)(id, SEL))objc_msgSend)(item.scene, @selector(clientSettings));
    SEL selector = @selector(supportedInterfaceOrientations);
    NSUInteger mask = 0;
    if ([settings respondsToSelector:selector]) {
        mask = [settings supportedInterfaceOrientations];
    }
    if (mask == 0 || (mask & 2) != 0 || (mask & 0x18) == 0) {
        settings = ((id (*)(id, SEL))objc_msgSend)(item.scene, @selector(clientSettings));
        mask = 0;
        if ([settings respondsToSelector:selector]) {
            mask = [settings supportedInterfaceOrientations];
        }
        if (jqsIsLandscapeOnly(item) == 0 || (mask != 0 && (mask & 0x18) == 0)) {
            orientation = 1;
        }
    }
    return orientation;
}

void jqsSetSplitChrome(BOOL flag) {
    for (NSInteger role = 1; role < 3; role++) {
        BOOL value = role == jqsSplitMiniRole ? YES : flag;
        jqsSetSplitCover(jqsSplitItem(role), value);
    }
}

UIColor *jqsSplitPillColor(UITraitCollection *traits) {
    CGFloat white = traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.92 : 0.32;
    return [UIColor colorWithWhite:white alpha:1];
}

UIButton *jqsSplitBarButton(NSString *imageName, NSString *label, id target) {
    // 0.7.34：分隔条上那三个按钮不再画图标，直接写中文（关闭 / 切换 / 添加），
    // 图标对中文用户不直观，认字最快。宽度按字数自适应，高度仍是 30 的胶囊。
    (void)imageName;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:label forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.95];
    button.layer.cornerRadius = 15;
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 11, 0, 11);
    button.accessibilityLabel = label;
    [button addTarget:target action:@selector(fire:)
     forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintEqualToConstant:30].active = YES;
    return button;
}

id jqsStatusBarHost(void) {
    id scene = [jqsSceneManager() windowScene];
    id manager = nil;
    if ([scene respondsToSelector:@selector(statusBarManager)]) {
        manager = [scene statusBarManager];
    }
    static const uint8_t reuseCipher[] = {233, 143, 76, 251, 178, 118, 26, 171, 127};
    SEL selector = NSSelectorFromString(jqsDecodeString(reuseCipher, 9, 'O', 0x9b));
    if (![manager respondsToSelector:selector]) {
        static const uint8_t classCipher[] = {46, 148, 120, 225, 143, 94, 252, 155, 22, 253, 146, 62, 204, 81, 47, 213, 121, 19, 204, 90, 16, 184, 110, 29, 187, 79, 224, 133, 75};
        Class cls = NSClassFromString(jqsDecodeString(classCipher, 0x1d, 'Y', 0x7d));
        static const uint8_t managerCipher[] = {172, 207, 31, 88, 104, 165, 206, 11, 86, 144, 172, 199, 43, 75, 129, 181, 248, 20, 64, 158, 250, 227, 35, 121, 132, 203, 11, 2, 96, 168, 224, 29, 89, 99, 181, 248, 2, 86, 185, 161, 224, 46, 69, 149, 198};
        SEL managerSelector = NSSelectorFromString(
            jqsDecodeString(managerCipher, 0x2d, -0x35, -0x25));
        if ([cls respondsToSelector:managerSelector]) {
            manager = ((id (*)(id, SEL))objc_msgSend)(cls, managerSelector);
        } else {
            manager = nil;
        }
    }
    if ([manager respondsToSelector:selector]) {
        return ((id (*)(id, SEL))objc_msgSend)(manager, selector);
    }
    return nil;
}

void jqsUpdateStatusBarVisibility(BOOL force) {
    UIView *view = jqsSplitHostView;
    _JQS573996df *item = jqsSplitItem(1);
    if (view == nil || item == nil) return;
    @try {
        id handle = item.handle;
        static const uint8_t requestCipher[] = {67, 72, 40, 5, 241, 223, 186, 174, 110, 67, 39, 60, 8, 240, 192, 182, 163, 121, 75, 51, 17, 242, 220, 218, 170, 166, 102, 86, 32, 12, 212, 198, 177, 168, 159, 100, 64};
        SEL requestSelector = NSSelectorFromString(
            jqsDecodeString(requestCipher, 0x25, 0x1d, 0x20));
        id request = nil;
        if ([handle respondsToSelector:requestSelector]) {
            request = ((id (*)(id, SEL))objc_msgSend)(handle, requestSelector);
        }
        static const uint8_t setCipher[] = {50, 201, 99, 209, 153, 33, 175, 75, 203, 97, 30, 175, 32, 195, 111, 188, 144, 50, 174, 95, 252, 124, 26, 177, 39, 228, 126, 248, 148, 13, 174, 66, 196, 126, 4, 216};
        SEL setSelector = NSSelectorFromString(
            jqsDecodeString(setCipher, 0x24, 'k', 0x41));
        if (request != nil && [view respondsToSelector:setSelector] &&
            (force || ![request isEqual:jqsSplitHostRequest])) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(view, setSelector, request, nil);
            jqsSplitHostRequest = request;
        }
        view.hidden = (NSUInteger)(jqsOrientation - 3) < 2;
    } @catch (NSException *exception) {
    }
}

NSString *jqsStartSplit(NSString *top, NSString *bottom) {
    _JQS573996df *topItem = jqsItemsByBundle[top];
    _JQS573996df *bottomItem = jqsItemsByBundle[bottom];
    if (topItem.window == nil || bottomItem.window == nil || topItem == bottomItem) {
        return @"两个 App 都要先开成浮窗";
    }
    for (_JQS573996df *item in @[topItem, bottomItem]) {
        id settings = ((id (*)(id, SEL))objc_msgSend)(item.scene, @selector(clientSettings));
        if ([settings respondsToSelector:@selector(supportedInterfaceOrientations)]) {
            NSUInteger mask = [settings supportedInterfaceOrientations];
            if (mask != 0 && (mask & 0x1a) == 0) {
                NSString *name = [item.app displayName] ?: item.bundleId;
                return [NSString stringWithFormat:@"%@ 不支持分屏", name];
            }
        }
    }
    NSInteger orientation = 1;
    if (jqsIsWebAppSplit(jqsForegroundBundleId())) {
        orientation = jqsCurrentGeometry().orientation;
        if ((NSUInteger)(orientation - 3) >= 2) {
            orientation = 1;
        }
    }
    if (jqsSplitTopBundleId != nil) {
        jqsSplitFlashing = YES;
        jqsTeardownSplit(YES);
        jqsSplitFlashing = NO;
    }
    jqsSplitTopBundleId = top;
    jqsSplitBottomBundleId = bottom;
    NSString *pair = jqsPairKey(top, bottom);
    for (_JQS1027eee4 *group in [jqsSplitGroups copy]) {
        NSSet *groupSet = [NSSet setWithObjects:group.top, group.bottom, nil];
        NSSet *pairSet = [NSSet setWithObjects:top, bottom, nil];
        if ([groupSet isEqualToSet:pairSet]) {
            [jqsSplitGroups removeObject:group];
            NSString *groupPair = jqsPairKey(group.top, group.bottom);
            if (![groupPair isEqualToString:pair]) {
                jqsRemoveSplitClip(groupPair, YES);
            }
        }
    }
    NSString *reverse = jqsPairKey(bottom, top);
    if (jqsSplitClipIdForPair(pair) && jqsSplitClipIdForPair(reverse)) {
        jqsRemoveSplitClip(reverse, YES);
    }
    jqsOrientation = orientation;
    NSInteger role = 1;
    for (_JQS573996df *item in @[topItem, bottomItem]) {
        if (item.minimized) {
            item.minimized = NO;
            item.window.transform = CGAffineTransformIdentity;
            item.window.alpha = 1;
            item.window.hidden = NO;
        }
        jqsStopThrowing(item, NO);
        item.animSeq = item.animSeq + 1;
        item.splitSavedSpot = item.spot;
        item.splitSavedScale = item.wantScale;
        item.splitRole = role;
        item.orientation = jqsSplitOrientationForItem(item);
        jqsApplyOrientation(item);
        jqsUpdateSceneSettings(item);
        jqsRaiseItem(item);
        role++;
    }
    jqsRefreshPanelCells();
    if (jqsSplitHostView == nil) {
        id host = jqsStatusBarHost();
        static const uint8_t cipher[] = {199, 94, 162, 35, 105, 210, 49, 188, 26, 127, 203, 26, 144, 30, 110, 192, 35, 169, 231, 83, 235, 62, 134, 229, 122, 166, 63, 138, 251, 65, 240, 18, 105, 239, 94, 151, 30, 102, 207, 88, 226};
        SEL selector = NSSelectorFromString(jqsDecodeString(cipher, 0x29, -0x65, 0xa0));
        CGSize size = jqsFixedSize();
        UIEdgeInsets insets = UIEdgeInsetsZero;
        UIEdgeInsets periphery = UIEdgeInsetsZero;
        CGFloat statusHeight = 0;
        BOOL ok = jqsScreenInsets(&insets, &statusHeight, &periphery);
        CGFloat height = ok && statusHeight > 0 ? statusHeight : 54;
        id view = nil;
        @try {
            if ([host respondsToSelector:selector]) {
                view = ((id (*)(id, SEL, id, CGRect))objc_msgSend)(
                    host, selector, @"hxs-split",
                    CGRectMake(0, 0, size.width, height));
            }
        } @catch (NSException *exception) {
            view = nil;
        }
        if ([view isKindOfClass:[UIView class]]) {
            [view setUserInteractionEnabled:NO];
            jqsSplitHostRequest = nil;
            jqsSplitHostView = view;
            jqsUpdateStatusBarVisibility(YES);
        }
    }
    if (jqsBar == nil) {
        _JQS91a3b30d *bar = [_JQS91a3b30d new];
        UIWindowScene *scene = [jqsSceneManager() windowScene];
        _JQS0d5e4b2e *window = (_JQS0d5e4b2e *)jqsWindowWithScene([_JQS0d5e4b2e class], scene);
        window.windowLevel = UIWindowLevelStatusBar - 2 + 1;
        window.backgroundColor = [UIColor clearColor];
        bar.window = window;
        UIWindow *back = jqsWindowWithScene([UIWindow class], scene);
        back.frame = [UIScreen mainScreen].bounds;
        back.windowLevel = UIWindowLevelStatusBar - 2 - 0.1;
        back.backgroundColor = jqsSplitCapColor();
        back.userInteractionEnabled = NO;
        back.hidden = jqsSplitGestureArmed;
        bar.back = back;
        UIView *root = [UIView new];
        root.backgroundColor = [UIColor colorWithWhite:0 alpha:1.0 / 255];
        [window addSubview:root];
        bar.root = root;
        UIView *line = [UIView new];
        line.backgroundColor = [UIColor clearColor];
        line.userInteractionEnabled = NO;
        [root addSubview:line];
        bar.line = line;
        UIView *pill = [UIView new];
        pill.bounds = CGRectMake(0, 0, 56, 5);
        pill.layer.cornerRadius = 2.5;
        pill.backgroundColor = [UIColor colorWithWhite:0.75 alpha:0.95];
        pill.userInteractionEnabled = NO;
        [root addSubview:pill];
        bar.pill = pill;
        _JQS61912705 *swapTarget = [_JQS61912705 new];
        swapTarget.block = ^{
            jqsSetSplitButtonsVisible(NO);
            if (!jqsSplitGestureArmed) {
                jqsSwapSplitRoles(YES);
            }
        };
        _JQS61912705 *closeTarget = [_JQS61912705 new];
        closeTarget.block = ^{
            if (jqsSplitTopBundleId == nil || jqsSplitBottomBundleId == nil || jqsSplitGestureArmed) return;
            // 0.8.10：「关闭」= 上下分屏整体关掉（上下两半的窗口都收，回到桌面），
            // 不再像以前那样只收掉没焦点的那一半、把另一半顶成全屏。
            NSString *topId = jqsSplitTopBundleId;
            NSString *bottomId = jqsSplitBottomBundleId;
            jqsAnimateSplitClose(topId, ^{
                jqsSplitFlashing = YES;
                jqsTeardownSplit(NO);
                jqsSplitFlashing = NO;
                jqsCloseItemForBundle(topId);
                jqsCloseItemForBundle(bottomId);
            });
        };
        _JQS61912705 *tapTarget = [_JQS61912705 new];
        tapTarget.block = ^{
            jqsSetSplitButtonsVisible(jqsBar.buttons.hidden);
        };
        _JQS61912705 *panTarget = [_JQS61912705 new];
        panTarget.block = (id)^(UIPanGestureRecognizer *gesture) {
            _JQS91a3b30d *strongBar = jqsBar;
            if (strongBar == nil) return;
            CGPoint point = [gesture locationInView:strongBar.root];
            point = [strongBar.root convertPoint:point
                             toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
            CGAffineTransform inverse =
                CGAffineTransformInvert(jqsOrientationTransform(jqsOrientation));
            CGSize size = jqsFixedSize();
            BOOL landscape = (NSUInteger)(jqsOrientation - 3) < 2;
            CGFloat ratio = (point.y * (landscape ? inverse.c : inverse.d) +
                             (landscape ? inverse.a : inverse.b) * point.x +
                             (landscape ? inverse.tx : inverse.ty)) / size.height;
            if (gesture.state == UIGestureRecognizerStateBegan ||
                gesture.state == UIGestureRecognizerStateChanged) {
                if (gesture.state == UIGestureRecognizerStateBegan) {
                    if (jqsSplitMiniRole != 0) {
                        jqsSplitRatioCurrent = jqsEffectiveSplitRatio(jqsSplitRatioCurrent, jqsSplitMiniRole, landscape);
                        jqsSplitMiniRole = 0;
                    }
                    jqsSplitScaleBeforeDrag = jqsSplitRatioCurrent;
                    jqsSetSplitButtonsVisible(NO);
                    jqsSetSplitChrome(YES);
                    strongBar.pill.backgroundColor =
                        [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
                            return jqsSplitPillColor(traits);
                        }];
                }
                BOOL edge = ratio < 0.12 || ratio > 0.88;
                BOOL outer = ratio < 0.25 || ratio > 0.75;
                NSInteger zone = edge ? 2 : (NSInteger)outer;
                strongBar.window.alpha = edge ? 0.5 : 1;
                if (gesture.state == UIGestureRecognizerStateBegan) {
                    jqsSplitBarDragZone = zone;
                }
                BOOL middle = !edge;
                if (middle && outer && jqsSplitBarDragZone == 0) {
                    jqsHaptic(2);
                }
                if (jqsSplitBarDragZone == 2) {
                    middle = YES;
                }
                if (!middle) {
                    jqsHaptic(2);
                }
                jqsSplitRatioCurrent = MIN(MAX(ratio, 0.06), 0.94);
                jqsSplitBarDragZone = zone;
                jqsLayoutSplitWindows();
                return;
            }
            strongBar.window.alpha = 1;
            strongBar.pill.backgroundColor =
                [UIColor colorWithWhite:0.75 alpha:0.95];
            if (gesture.state == UIGestureRecognizerStateEnded &&
                (ratio < 0.12 || ratio > 0.88)) {
                NSString *bundleId = ratio >= 0.5 ? jqsSplitTopBundleId : jqsSplitBottomBundleId;
                jqsSplitRatioCurrent = jqsSplitScaleBeforeDrag;
                jqsSetSplitChrome(NO);
                jqsLaunchOtherSplitApp(bundleId);
                return;
            }
            if (gesture.state == UIGestureRecognizerStateEnded &&
                ratio >= 0.25 && ratio < 0.75) {
                jqsSplitRatioCurrent = 0.5;
                jqsSetSplitFocus(ratio < 0.5 ? 1 : 2);
                return;
            }
            CGFloat clamped = MIN(MAX(ratio, 0.25), 0.75);
            CGFloat scale = fabs(clamped - 0.5) >= 0.03 ? clamped : 0.5;
            jqsSplitRatioCurrent = scale;
            for (NSInteger itemRole = 1; itemRole < 3; itemRole++) {
                jqsUpdateSceneSettings(jqsSplitItem(itemRole));
            }
            [UIView animateWithDuration:0.25 animations:^{
                jqsLayoutSplitWindows();
            }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000),
                           dispatch_get_main_queue(), ^{
                jqsSetSplitChrome(NO);
            });
        };
        [root addGestureRecognizer:[[UIPanGestureRecognizer alloc]
            initWithTarget:panTarget action:@selector(fire:)]];
        [root addGestureRecognizer:[[UITapGestureRecognizer alloc]
            initWithTarget:tapTarget action:@selector(fire:)]];
        // 0.8.9：按作者要求去掉第三个「添加」按钮（保存到主屏幕那套已不用），
        // 分隔条上只保留「关闭 / 换位」两颗，胶囊靠栈居中，不会再空出位置。
        UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[
            jqsSplitBarButton(nil, @"关闭", closeTarget),
            jqsSplitBarButton(nil, @"换位", swapTarget),
        ]];
        [(UIButton *)buttons.arrangedSubviews[0]
            setTitleColor:[UIColor colorWithRed:1 green:0.37 blue:0.34 alpha:1]
                 forState:UIControlStateNormal];   // 「关闭」用红色，和原来那个红图标一致
        buttons.spacing = 12;
        buttons.translatesAutoresizingMaskIntoConstraints = NO;
        buttons.hidden = YES;
        buttons.alpha = 0;
        [root addSubview:buttons];
        [NSLayoutConstraint activateConstraints:@[
            [buttons.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
            [buttons.centerYAnchor constraintEqualToAnchor:root.centerYAnchor],
        ]];
        bar.buttons = buttons;
        bar.targets = @[swapTarget, closeTarget, tapTarget, panTarget];
        __weak _JQS91a3b30d *weakBar = bar;
        UIColor * (^pillColor)(BOOL) = ^UIColor *(BOOL pressed) {
            if (!pressed) {
                return [UIColor colorWithWhite:0.75 alpha:0.95];
            }
            return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
                return jqsSplitPillColor(traits);
            }];
        };
        window.onTouchDown = ^{
            _JQS91a3b30d *strongBar = weakBar;
            if (strongBar == nil || !strongBar.buttons.hidden) return;
            strongBar.pressed = YES;
            [UIView animateWithDuration:0.18 delay:0 usingSpringWithDamping:0.7
                  initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                strongBar.pill.backgroundColor = pillColor(YES);
                jqsLayoutSplitDivider();
            } completion:nil];
        };
        window.onTouchUp = ^{
            _JQS91a3b30d *strongBar = weakBar;
            if (strongBar == nil || !strongBar.pressed) return;
            strongBar.pressed = NO;
            [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.8
                  initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                strongBar.pill.backgroundColor = pillColor(NO);
                jqsLayoutSplitDivider();
            } completion:nil];
        };
        jqsBar = bar;
        jqsLayoutSplitDivider();
        window.hidden = NO;
    }
    jqsUpdateWindowLevels();
    if (jqsSplitStarting) {
        jqsLayoutSplitWindows();
    } else {
        [UIView animateWithDuration:0.3 delay:0 options:0 animations:^{
            jqsLayoutSplitWindows();
        } completion:nil];
    }
    for (_JQS573996df *item in @[topItem, bottomItem]) {
        item.window.alpha = 1;
        item.window.hidden = NO;
    }
    jqsSplitGestureArmed = NO;
    jqsResetSplitHostLaunchRetries();
    jqsSyncSplitWebClip();
    return nil;
}


void jqsSaveSplitToHome(NSString *top, NSString *bottom) {
    // 0.7.20：作者要求主屏幕不要出现「分屏记录」图标，保存到桌面这条路径整体停掉
    if (top == nil || bottom == nil) return;
    jqsShowToast(@"分屏不生成桌面记录", 0, 2);
    return;
    if (jqsIsSwitcherVisible() || jqsSplitGestureArmed) {
        jqsHostRecoverySuppressPair(top, bottom);
    }
    NSArray *pairs = @[[NSString stringWithFormat:@"%@|%@", top, bottom],
                       [NSString stringWithFormat:@"%@|%@", bottom, top]];
    for (NSString *pair in pairs) {
        NSString *key = jqsSplitClipIdForPair(pair);
        if (key != nil && jqsSplitClipIsShown(key)) {
            NSString *path = [NSString stringWithFormat:
                @"/var/mobile/Library/WebClips/%@.webclip", key];
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                NSString *topName = jqsAppDisplayName(top) ?: top;
                NSString *bottomName = jqsAppDisplayName(bottom) ?: bottom;
                NSString *placeholder = [NSString stringWithFormat:@"%@ | %@",
                                         topName, bottomName];
                NSString *text = jqsSplitPairName(top, bottom);
                jqsShowRenameAlert(@"给这一组改名",
                                  @"主屏幕图标和多任务卡片一起改，空着就用两个 App 的名字",
                                  text, placeholder, @"好",
                                  ^(NSString *name) {
                    jqsSplitNameConfirmBlock(top, bottom, name);
                });
                return;
            }
        }
    }
    NSString *topName = jqsAppDisplayName(top) ?: top;
    NSString *bottomName = jqsAppDisplayName(bottom) ?: bottom;
    NSString *placeholder = [NSString stringWithFormat:@"%@+%@", topName, bottomName];
    NSString *text = jqsSplitPairName(top, bottom) ?: placeholder;
    jqsShowRenameAlert(@"存到主屏幕", @"点这个图标就打开这一组分屏",
                      text, placeholder, @"添加", ^(NSString *name) {
        if (name.length == 0) {
            name = placeholder;
        }
        NSString *custom = [name isEqualToString:placeholder] ? nil : name;
        jqsSaveSplitPairName(top, bottom, custom);
        NSString *pair = jqsPairKey(top, bottom);
        NSString *clipId = jqsEnsureSplitWebClip(pair);
        id clip = jqsWebClipWithId(clipId);
        if (clip == nil) {
            jqsShowToast(@"暂时无法添加到主屏幕", 0, 2);
            return;
        }
        [clip setValue:name forKey:@"title"];
        SEL saveSelector = NSSelectorFromString(jqsUpdateOnDiskSelector());
        ((void (*)(id, SEL))objc_msgSend)(clip, saveSelector);
        NSMutableArray *shown = [[NSUserDefaults standardUserDefaults]
            arrayForKey:@"hxsSplitShownClips"].mutableCopy;
        if (shown == nil) {
            shown = [NSMutableArray array];
        }
        if (![shown containsObject:clipId]) {
            [shown addObject:clipId];
        }
        [[NSUserDefaults standardUserDefaults] setObject:shown
                                                  forKey:@"hxsSplitShownClips"];
        jqsNoteInstalledWebClipsChanged();
        Class controllerClass = NSClassFromString(jqsSBIconControllerClassName());
        id controller = ((id (*)(id, SEL))objc_msgSend)(controllerClass, @selector(sharedInstance));
        id model = jqsValueForKeySafe(controller, @"model");
        id icon = nil;
        @try {
            static const uint8_t visibilityCipher[] = {247, 86, 150, 199, 41, 156, 247, 47, 149, 199, 51, 125, 193, 40, 112, 140, 23, 76, 188, 242, 103, 182, 250, 85, 186, 242, 57, 144, 202, 59, 99, 225, 5, 116, 177, 75, 72, 166, 26, 73, 185, 229, 110, 136, 255, 52, 204};
            SEL visibilitySelector = NSSelectorFromString(
                jqsDecodeString(visibilityCipher, 0x2f, -0x51, 0x84));
            if ([model respondsToSelector:visibilitySelector]) {
                id visible = jqsValueForKeySafe(model, @"visibleIconTags");
                id hidden = jqsValueForKeySafe(model, @"hiddenIconTags");
                ((void (*)(id, SEL, id, id))objc_msgSend)(
                    model, visibilitySelector, visible, hidden);
            }
            SEL bookmarkSelector = NSSelectorFromString(jqsBookmarkIconSelectorName());
            icon = ((id (*)(id, SEL, id))objc_msgSend)(model, bookmarkSelector, clipId);
            if (icon == nil) {
                static const uint8_t addCipher[] = {17, 247, 210, 155, 147, 112, 41, 8, 233, 217, 165, 184, 119, 88, 52, 59, 207, 177, 177, 108, 78, 12, 30, 252, 200, 225};
                SEL addSelector = NSSelectorFromString(
                    jqsDecodeString(addCipher, 0x1a, '#', 0x70));
                icon = ((id (*)(id, SEL, id))objc_msgSend)(model, addSelector, clip);
            }
            id iconManager = jqsValueForKeySafe(controller, @"iconManager");
            if (icon != nil) {
                SEL selector = NSSelectorFromString(jqsAddIconSelectorName());
                if ([iconManager respondsToSelector:selector]) {
                    SEL addSelector = NSSelectorFromString(jqsAddIconSelectorName());
                    ((void (*)(id, SEL, id, id))objc_msgSend)(
                        iconManager, addSelector, icon, nil);
                }
            }
        } @catch (NSException *exception) {
            icon = nil;
        }
        if (icon == nil) {
            jqsShowToast(@"添加失败，请再试一次", 0, 2);
        } else {
            jqsShowToast([NSString stringWithFormat:@"「%@」已加到主屏幕", name], 0, 2);
        }
    });
}

void jqsShowRenameAlert(NSString *title, NSString *message, NSString *text,
                       NSString *placeholder, NSString *confirmTitle,
                       void (^handler)(NSString *)) {
    UIWindowScene *scene = [jqsSceneManager() windowScene];
    UIWindow *window = jqsWindowWithScene([UIWindow class], scene);
    window.windowLevel = UIWindowLevelAlert + 10;
    window.backgroundColor = [UIColor clearColor];
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    jqsRenameAlertWindow = window;
    window.hidden = NO;
    [window makeKeyWindow];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        jqsAlertTextFieldConfigBlock(text, placeholder, field);
    }];
    void (^dismiss)(void) = ^{
        jqsDismissAlertWindowBlock();
    };
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                               style:UIAlertActionStyleCancel
                                             handler:^(UIAlertAction *action) {
        jqsAlertCancelBlock(dismiss, action);
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:confirmTitle
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        jqsAlertConfirmBlock(dismiss, handler, weakAlert, action);
    }]];
    [root presentViewController:alert animated:YES completion:nil];
}

void jqsSaveSplitPairName(NSString *top, NSString *bottom, NSString *name) {
    NSString *key = jqsSplitPairKeyForBundles(top, bottom);
    if (key == nil) return;
    NSMutableDictionary *names = [[NSUserDefaults standardUserDefaults]
        dictionaryForKey:@"MCPSplitPairNames"].mutableCopy;
    if (names == nil) {
        names = [NSMutableDictionary dictionary];
    }
    NSString *trimmed = [name stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        [names removeObjectForKey:key];
    } else {
        names[key] = trimmed;
    }
    [[NSUserDefaults standardUserDefaults] setObject:names
                                              forKey:@"MCPSplitPairNames"];
}
