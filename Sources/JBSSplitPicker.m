#import "JBSSplitPicker.h"
#import "JBSSplitBridge.h"
#import "JBSQuick.h"
#import "split/GraceSplit.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

/* 分屏另一半的选择器。
 *
 * 为什么要自己做一层 UI：内建引擎原本的「分屏」是季伯分屏那套「分组卡片」——
 * 点分屏把当前小窗缩成一张卡片，然后用 SpringBoard 的图标点击钩子去接
 * 「在桌面上点另一个 App」。那套钩子（gsInstallEngineHooks / 图标 tap swizzle）
 * 只存在于季伯分屏本体里，季伯快捷的内建引擎没有装，于是卡片出来了、点图标没人接，
 * 真机表现就是「上下分屏没开启成功」。
 *
 * 现在不依赖任何全局钩子了：点分屏 → 当前小窗留在原位 → 弹出这个网格 →
 * 点一个 App 就直接调内建引擎的 jqsSwitchSplitTo 拼上下分屏。
 */

#pragma mark - 块回调的 target

@interface JBSPickerTarget : NSObject
@property(nonatomic, copy) void (^block)(id sender);
- (void)fire:(id)sender;
@end

@implementation JBSPickerTarget
- (void)fire:(id)sender {
    if (self.block) self.block(sender);
}
@end

static JBSPickerTarget *JBSPickerTargetMake(void (^block)(id sender)) {
    JBSPickerTarget *t = [JBSPickerTarget new];
    t.block = block;
    return t;
}

#pragma mark - 选择器本体

static UIWindow *gJBSPickerWindow = nil;
static NSString *gJBSPickerBundleId = nil;
static NSArray<NSString *> *gJBSPickerTargets = nil;   /* 强引用 target，防被回收 */
static UIScrollView *gJBSPickerScroll = nil;
static UITextField *gJBSPickerField = nil;
static UILabel *gJBSPickerCountLabel = nil;
static NSArray<NSDictionary *> *gJBSPickerApps = nil;

/* target-action 的 target 不被 retain，真机上很容易被当成临时对象回收，
 * 回收后点单元格就是"点了没反应"。所有 target 都挂在这个数组里一起活到窗口收起。 */
static void JBSPickerKeepTarget(JBSPickerTarget *t) {
    if (!t) return;
    NSMutableArray *list = gJBSPickerTargets ? [gJBSPickerTargets mutableCopy]
                                             : [NSMutableArray array];
    [list addObject:t];
    gJBSPickerTargets = list;
}

static void JBSPickerRebuildList(NSString *query);

static void JBSPickerDismissWindow(void) {
    if (gJBSPickerWindow) {
        gJBSPickerWindow.hidden = YES;
        gJBSPickerWindow = nil;
    }
    gJBSPickerScroll = nil;
    gJBSPickerField = nil;
    gJBSPickerCountLabel = nil;
    gJBSPickerApps = nil;
    gJBSPickerTargets = nil;
    gJBSPickerBundleId = nil;
}

BOOL JBSSplitPickerVisible(void) { return gJBSPickerWindow != nil; }

void JBSSplitPickerDismiss(void) {
    if (!gJBSPickerWindow) return;
    JBSQuickLog(@"分屏选 App：收起选择器");
    JBSPickerDismissWindow();
}

static UIWindowScene *JBSPickerScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        if (((UIWindowScene *)scene).activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)scene;
    }
    return nil;
}

static void JBSPickerChoose(NSString *pickBundleId) {
    NSString *from = gJBSPickerBundleId;
    if (!from.length || !pickBundleId.length) return;
    JBSQuickLog(@"分屏选 App：选中 %@，与 %@ 拼（小窗在上）", pickBundleId, from);
    JBSPickerDismissWindow();
    BOOL ok = JBSSplitPairWith(from, pickBundleId, YES);
    if (!ok) {
        JBSQuickLog(@"分屏选 App：配对请求没发出去（引擎不在或小窗已关）");
    }
}

/* 网格里的一个 App 单元格 */
static UIView *JBSPickerCell(NSString *bundleId, NSString *name, CGFloat cellW, CGFloat cellH) {
    UIControl *cell = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, cellW, cellH)];
    cell.backgroundColor = [UIColor clearColor];

    CGFloat iconSide = MIN(52.0, cellW - 12.0);
    UIImageView *icon = [[UIImageView alloc] initWithImage:jqsAppIcon(bundleId)];
    icon.frame = CGRectMake((cellW - iconSide) * 0.5, 4.0, iconSide, iconSide);
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.layer.cornerRadius = iconSide * 0.24;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.userInteractionEnabled = NO;
    [cell addSubview:icon];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(2.0, iconSide + 8.0, cellW - 4.0, 14.0)];
    label.text = name;
    label.font = [UIFont systemFontOfSize:11.0];
    label.textColor = [UIColor colorWithWhite:1 alpha:0.86];
    label.textAlignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.userInteractionEnabled = NO;
    [cell addSubview:label];

    JBSPickerTarget *t = JBSPickerTargetMake(^(id sender) {
        JBSPickerChoose(bundleId);
    });
    JBSPickerKeepTarget(t);
    [cell addTarget:t action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
    return cell;
}

static void JBSPickerRebuildList(NSString *query) {
    UIScrollView *scroll = gJBSPickerScroll;
    if (!scroll) return;
    for (UIView *v in [scroll.subviews copy]) [v removeFromSuperview];

    NSArray<NSDictionary *> *apps = gJBSPickerApps ?: @[];
    NSString *needle = [[query ?: @"" stringByReplacingOccurrencesOfString:@" "
                                                               withString:@""] lowercaseString];
    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    for (NSDictionary *entry in apps) {
        if (needle.length == 0) {
            [shown addObject:entry];
            continue;
        }
        NSString *name = entry[@"name"] ?: @"";
        NSString *bid = entry[@"bid"] ?: @"";
        if ([name localizedCaseInsensitiveContainsString:query ?: @""] ||
            [bid localizedCaseInsensitiveContainsString:query ?: @""] ||
            [[name lowercaseString] containsString:needle]) {
            [shown addObject:entry];
        }
    }
    if (gJBSPickerCountLabel) {
        gJBSPickerCountLabel.text = needle.length == 0
            ? [NSString stringWithFormat:@"共 %lu 个 App", (unsigned long)shown.count]
            : [NSString stringWithFormat:@"找到 %lu 个", (unsigned long)shown.count];
    }

    CGFloat width = scroll.bounds.size.width;
    if (width < 60.0) width = 300.0;
    NSInteger columns = 5;
    CGFloat cellW = floor((width - 16.0) / (CGFloat)columns);
    if (cellW < 56.0) {
        columns = 4;
        cellW = floor((width - 16.0) / 4.0);
        if (cellW < 56.0) cellW = 56.0;
    }
    CGFloat cellH = 86.0;
    if (shown.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(0, 24.0, width, 28.0)];
        empty.text = @"没有找到";
        empty.font = [UIFont systemFontOfSize:14.0];
        empty.textColor = [UIColor colorWithWhite:1 alpha:0.5];
        empty.textAlignment = NSTextAlignmentCenter;
        [scroll addSubview:empty];
        scroll.contentSize = CGSizeMake(width, 80.0);
        return;
    }
    for (NSUInteger i = 0; i < shown.count; i++) {
        NSDictionary *entry = shown[i];
        UIView *cell = JBSPickerCell(entry[@"bid"], entry[@"name"], cellW, cellH);
        cell.frame = CGRectMake(8.0 + cellW * (CGFloat)(i % (NSUInteger)columns),
                                6.0 + cellH * (CGFloat)(i / (NSUInteger)columns),
                                cellW, cellH);
        [scroll addSubview:cell];
    }
    NSInteger rows = (NSInteger)((shown.count + (NSUInteger)columns - 1) / (NSUInteger)columns);
    scroll.contentSize = CGSizeMake(width, 6.0 + cellH * (CGFloat)rows + 10.0);
}

BOOL JBSSplitPickerShow(NSString *bundleId) {
    if (!bundleId.length) return NO;

    /* 已经开着：同一个小窗就当成"再点一次收起"，不同小窗直接换成新的 */
    if (gJBSPickerWindow) {
        if ([gJBSPickerBundleId isEqualToString:bundleId]) {
            JBSSplitPickerDismiss();
            return YES;
        }
        JBSPickerDismissWindow();
    }

    UIWindowScene *scene = JBSPickerScene();
    if (!scene) {
        JBSQuickLog(@"分屏选 App：没有可用 scene，弹不出来");
        return NO;
    }

    NSString *fromName = jqsAppDisplayName(bundleId);
    if (!fromName.length) fromName = bundleId;

    CGRect screen = UIScreen.mainScreen.bounds;
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert + 60.0;
    w.backgroundColor = UIColor.clearColor;
    w.frame = screen;

    /* 压暗背景，点空白处取消 */
    UIControl *dim = [[UIControl alloc] initWithFrame:w.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    [w addSubview:dim];
    JBSPickerTarget *dimTarget = JBSPickerTargetMake(^(id sender) { JBSSplitPickerDismiss(); });
    JBSPickerKeepTarget(dimTarget);
    [dim addTarget:dimTarget action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];

    /* 底部卡片 */
    CGFloat sheetW = MIN(430.0, screen.size.width - 20.0);
    CGFloat sheetH = MIN(screen.size.height * 0.62, 560.0);
    CGFloat sheetY = screen.size.height - sheetH - 26.0;
    UIView *sheet = [[UIView alloc] initWithFrame:CGRectMake((screen.size.width - sheetW) * 0.5,
                                                           sheetY, sheetW, sheetH)];
    sheet.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.96];
    sheet.layer.cornerRadius = 24.0;
    sheet.layer.cornerCurve = kCACornerCurveContinuous;
    sheet.clipsToBounds = YES;
    [w addSubview:sheet];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(18.0, 16.0, sheetW - 80.0, 24.0)];
    title.text = @"选另一个 App";
    title.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightSemibold];
    title.textColor = UIColor.whiteColor;
    [sheet addSubview:title];

    UILabel *subtitle = [[UILabel alloc]
        initWithFrame:CGRectMake(18.0, 42.0, sheetW - 68.0, 18.0)];
    subtitle.text = [NSString stringWithFormat:@"「%@」留上半，点一个 App 放下半拼起来", fromName];
    subtitle.font = [UIFont systemFontOfSize:12.0];
    subtitle.textColor = [UIColor colorWithWhite:1 alpha:0.6];
    subtitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [sheet addSubview:subtitle];

    UIControl *close = [[UIControl alloc] initWithFrame:CGRectMake(sheetW - 46.0, 10.0, 38.0, 38.0)];
    close.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    close.layer.cornerRadius = 19.0;
    UILabel *closeGlyph = [[UILabel alloc] initWithFrame:close.bounds];
    closeGlyph.text = @"✕";
    closeGlyph.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    closeGlyph.textColor = [UIColor colorWithWhite:1 alpha:0.8];
    closeGlyph.textAlignment = NSTextAlignmentCenter;
    closeGlyph.userInteractionEnabled = NO;
    [close addSubview:closeGlyph];
    JBSPickerTarget *closeTarget = JBSPickerTargetMake(^(id sender) { JBSSplitPickerDismiss(); });
    JBSPickerKeepTarget(closeTarget);
    [close addTarget:closeTarget action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
    [sheet addSubview:close];

    /* 搜索框 */
    UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(14.0, 68.0, sheetW - 28.0, 34.0)];
    field.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    field.layer.cornerRadius = 10.0;
    field.layer.cornerCurve = kCACornerCurveContinuous;
    field.textColor = UIColor.whiteColor;
    field.font = [UIFont systemFontOfSize:13.0];
    field.attributedPlaceholder = [[NSAttributedString alloc]
        initWithString:@"搜索 App"
            attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.38]}];
    field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 34)];
    field.leftViewMode = UITextFieldViewModeAlways;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.returnKeyType = UIReturnKeySearch;
    JBSPickerTarget *fieldTarget = JBSPickerTargetMake(^(id sender) {
        JBSPickerRebuildList(((UITextField *)sender).text);
    });
    JBSPickerKeepTarget(fieldTarget);
    [field addTarget:fieldTarget action:@selector(fire:) forControlEvents:UIControlEventEditingChanged];
    [field addTarget:fieldTarget action:@selector(fire:) forControlEvents:UIControlEventEditingDidEndOnExit];
    [sheet addSubview:field];

    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 106.0, sheetW - 32.0, 16.0)];
    count.font = [UIFont systemFontOfSize:11.0];
    count.textColor = [UIColor colorWithWhite:1 alpha:0.42];
    [sheet addSubview:count];

    CGFloat scrollTop = 124.0;
    UIScrollView *scroll = [[UIScrollView alloc]
        initWithFrame:CGRectMake(0, scrollTop, sheetW, sheetH - scrollTop - 8.0)];
    scroll.alwaysBounceVertical = YES;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [sheet addSubview:scroll];

    gJBSPickerWindow = w;
    gJBSPickerBundleId = bundleId;
    gJBSPickerScroll = scroll;
    gJBSPickerField = field;
    gJBSPickerCountLabel = count;
    gJBSPickerApps = nil;
    count.text = @"正在读取 App 列表…";

    w.hidden = NO;
    JBSHapticImpact(1);
    /* 列表放到下一帧再读：枚举桌面图标 + 取图标在主线程是实打实的活，
     * 先让面板出来（手指点下去就有反应），列表随后填满。 */
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gJBSPickerWindow) return;
        gJBSPickerApps = JBSSplitAppChoices(bundleId);
        JBSPickerRebuildList(nil);
        JBSQuickLog(@"分屏选 App：给 %@ 弹选择器，候选 %lu 个", bundleId,
                    (unsigned long)gJBSPickerApps.count);
    });
    return YES;
}
