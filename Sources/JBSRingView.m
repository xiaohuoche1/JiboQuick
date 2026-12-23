#import "JBSRingView.h"
#import "JBSQuick.h"
#import "JBSActions.h"
#import "../Core/JBSRingGeometry.h"
#include <math.h>

/* 偏好读取统一走 JBSCommon.m，这里不再重复定义 ——
 * 两处各写一份 static 的话，改规则必然漏掉一个。 */
#define JBSPrefDouble(k, f)  JBSQuickPrefDouble((k), (f))
#define JBSPrefBool(k, f)    JBSQuickPrefBool((k), (f))

#pragma mark - JBSQuickAction

@implementation JBSQuickAction
+ (instancetype)actionWithIdentifier:(NSString *)ident title:(NSString *)title
                              symbol:(NSString *)symbol {
    JBSQuickAction *a = [JBSQuickAction new];
    a.identifier = ident;
    a.title = title;
    a.symbol = symbol;
    return a;
}
@end

#pragma mark - 单个条目视图

@interface JBSRingItemView : UIControl
@property(nonatomic, strong) UIView *bubble;
@property(nonatomic, strong) UIImageView *glyph;
@property(nonatomic, strong) UILabel *fallbackLabel;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) JBSQuickAction *action;
/* 不能叫 highlighted：UIControl 自带 getter=isHighlighted 的同名属性，
 * 直接同名声明在 -Werror 下是 getter 属性不匹配 + 无法合成。 */
@property(nonatomic, getter=isJitHighlighted, setter=setJitHighlighted:) BOOL jitHighlighted;
@end

@implementation JBSRingItemView

- (instancetype)initWithAction:(JBSQuickAction *)action diameter:(CGFloat)d {
    /* 这里传进来的 "diameter" 现在当行高用：环改成了贴边的列表卡片，
     * 每一项是一整行（左边图标、右边文字），不再是一个散落的圆。 */
    CGFloat rowH = d > 40.0 ? d : 54.0;
    CGFloat rowW = 164.0;
    if ((self = [super initWithFrame:CGRectMake(0, 0, rowW, rowH)])) {
        _action = action;
        self.backgroundColor = UIColor.clearColor;
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = action.title;
        self.accessibilityTraits = UIAccessibilityTraitButton;

        _bubble = [[UIView alloc] initWithFrame:self.bounds];
        _bubble.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _bubble.backgroundColor = UIColor.clearColor;
        _bubble.layer.cornerRadius = 10;
        _bubble.layer.cornerCurve = kCACornerCurveContinuous;
        _bubble.userInteractionEnabled = NO;
        [self addSubview:_bubble];

        CGFloat iconSide = 22.0;
        CGFloat iconX = 12.0;
        _glyph = [[UIImageView alloc] initWithFrame:CGRectMake(iconX, (rowH - iconSide) / 2,
                                                               iconSide, iconSide)];
        _glyph.contentMode = UIViewContentModeScaleAspectFit;
        _glyph.tintColor = [UIColor colorWithWhite:1 alpha:0.96];
        _glyph.userInteractionEnabled = NO;
        if (action.symbol) {
            UIImage *img = [UIImage systemImageNamed:action.symbol];
            if (img) _glyph.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }

        CGFloat textX = iconX + iconSide + 10.0;
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(textX, 0, rowW - textX - 12.0, rowH)];
        _titleLabel.text = action.title;
        _titleLabel.textColor = [UIColor colorWithWhite:1 alpha:0.96];
        _titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
        _titleLabel.userInteractionEnabled = NO;

        if (!_glyph.image) {
            /* 老系统没这个符号：用第一个汉字顶替，别留空 */
            _fallbackLabel = [[UILabel alloc] initWithFrame:CGRectMake(iconX, (rowH - 20) / 2, 22, 20)];
            NSString *fb = action.fallback.length ? action.fallback : [action.title substringToIndex:1];
            _fallbackLabel.text = fb;
            _fallbackLabel.textColor = [UIColor colorWithWhite:1 alpha:0.96];
            _fallbackLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            _fallbackLabel.textAlignment = NSTextAlignmentCenter;
            _fallbackLabel.userInteractionEnabled = NO;
            [self addSubview:_fallbackLabel];
        } else {
            [self addSubview:_glyph];
        }
        [self addSubview:_titleLabel];
        self.accessibilityFrame = UIAccessibilityConvertFrameToScreenCoordinates(self.bounds, self);
    }
    return self;
}

/* UIControl 的 highlighted setter 由系统在触摸进出时调用，这里转成自己的存储属性。 */
- (void)setHighlighted:(BOOL)highlighted {
    [self setJitHighlighted:highlighted];
}

- (void)setJitHighlighted:(BOOL)highlighted {
    if (_jitHighlighted == highlighted) return;
    _jitHighlighted = highlighted;
    [UIView animateWithDuration:0.14 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.bubble.backgroundColor = highlighted
            ? [UIColor colorWithWhite:1 alpha:0.16]
            : UIColor.clearColor;
        self.titleLabel.alpha = highlighted ? 1.0 : 0.92;
    } completion:nil];
    if (highlighted) {
        UIImpactFeedbackGenerator *fb =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [fb impactOccurred];
    }
}
@end

#pragma mark - 环本体

@interface JBSRingView () {
    JBSRingPoint _centers[12];
    NSInteger _count;
}
@property(nonatomic) BOOL edgeRight;
@property(nonatomic) UIEdgeInsets safeInsets;
@property(nonatomic) CGPoint anchor;
@property(nonatomic) CGFloat radius;
@property(nonatomic, strong) NSArray<JBSRingItemView *> *itemViews;
@property(nonatomic, strong) UIView *hub;
@property(nonatomic, strong) UIView *tray;      /* 环心的"取消"提示 */
@property(nonatomic, strong) UIView *panel;      /* 贴边的深色玻璃卡片，所有行都在它里面 */
@property(nonatomic, strong) UIView *dim;        /* 轻轻压暗背景，点一下等于取消 */
@property(nonatomic) NSInteger highlighted;
@end

@implementation JBSRingView

/* NS_UNAVAILABLE 只是"对外不可用"，实现仍然必须给出 ——
 * 否则 -Wincomplete-implementation 会在 -Werror 下把构建打掉。
 * 抛异常而不是 return nil：真有人走到这里说明调用点写错了，要立刻暴露。 */
- (instancetype)initWithFrame:(CGRect)frame {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException
                                   reason:@"JBSRingView 必须用 initWithAnchor:edgeRight:safeInsets:items:"
                                 userInfo:nil];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException
                                   reason:@"JBSRingView 不支持从 nib 加载"
                                 userInfo:nil];
}

- (instancetype)initWithAnchor:(CGPoint)anchor edgeRight:(BOOL)edgeRight
                    safeInsets:(UIEdgeInsets)safeInsets
                         items:(NSArray<JBSQuickAction *> *)items {
    CGRect frame = UIScreen.mainScreen.bounds;
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.anchor = anchor;
        self.edgeRight = edgeRight;
        self.safeInsets = safeInsets;
        self.highlighted = -1;
        self.userInteractionEnabled = YES;
        /* 环只是显示层，触摸全部交给宿主窗口转发（trackFinger:），
         * 这样手势识别器还在原窗口上，不会被这一层截断。 */
        self.accessibilityViewIsModal = YES;

        NSMutableArray<JBSQuickAction *> *usable = [NSMutableArray array];
        for (JBSQuickAction *a in items) {
            if (a.requiresAppInstalled) {
                BOOL any = NO;
                for (NSString *s in a.urlSchemes) if (JBSSchemeIsAvailable(s)) { any = YES; break; }
                if (!any) continue;
            }
            [usable addObject:a];
        }
        if (usable.count > 12) [usable removeObjectsInRange:NSMakeRange(12, usable.count - 12)];

        CGFloat diameter = JBSPrefDouble(@"RingItemDiameter", 46.0);
        if (diameter < 36.0) diameter = 36.0;
        if (diameter > 60.0) diameter = 60.0;
        self.radius = JBSRingRadius(frame.size.width, frame.size.height,
                                    JBSPrefDouble(@"RingRadius", 86.0));

        /* 贴边卡片：不再是散落在屏幕上的气泡，也不再是一大块灰板。
         * 一块窄长的深色玻璃卡片贴着短柄那一侧，行内左图标右文字，
         * 视觉上就是"从短柄拉出来的一列快捷方式"。 */
        _dim = [[UIView alloc] initWithFrame:self.bounds];
        _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _dim.backgroundColor = UIColor.blackColor;
        _dim.alpha = 0.0;
        _dim.userInteractionEnabled = NO;
        [self addSubview:_dim];

        _panel = [[UIView alloc] initWithFrame:CGRectZero];
        _panel.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.80];
        _panel.layer.cornerRadius = 18;
        _panel.layer.cornerCurve = kCACornerCurveContinuous;
        _panel.layer.borderWidth = 0.6;
        _panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor;
        _panel.layer.shadowColor = UIColor.blackColor.CGColor;
        _panel.layer.shadowOpacity = 0.35;
        _panel.layer.shadowRadius = 18;
        _panel.layer.shadowOffset = CGSizeMake(0, 6);
        _panel.alpha = 0.0;
        [self addSubview:_panel];

        NSMutableArray<JBSRingItemView *> *views = [NSMutableArray array];
        for (JBSQuickAction *a in usable) {
            JBSRingItemView *iv = [[JBSRingItemView alloc] initWithAction:a diameter:diameter];
            iv.alpha = 1.0;
            [_panel addSubview:iv];
            [views addObject:iv];
        }
        self.itemViews = views;
        _count = (NSInteger)views.count;

        /* 环心的取消区：手指回到环心即取消。视觉上是个小圆点，不用文字。 */
        CGFloat hubSide = diameter * 0.34;
        _hub = [[UIView alloc] initWithFrame:CGRectMake(0, 0, hubSide, hubSide)];
        _hub.center = anchor;
        _hub.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.55];
        _hub.layer.cornerRadius = hubSide * 0.5;
        _hub.layer.borderWidth = 0.5;
        _hub.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
        _hub.alpha = 0.0;
        _hub.hidden = YES;
        _hub.userInteractionEnabled = NO;
        [self addSubview:_hub];
        [self relayoutPositions];

        /* 点按式的触摸入口。拖出式下 userInteractionEnabled 由宿主控制，
         * 事件全部落到宿主窗口的手势识别器上，这个 recognizer 收不到东西，
         * 所以两种模式可以共用一个 view 而不打架。 */
        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.cancelsTouchesInView = YES;
        [self addGestureRecognizer:tap];
    }
    return self;
}

/* 计算所有条目落点并写进 _centers。任何尺寸变化都调这个。 */
- (void)relayoutPositions {
    if (_count <= 0) return;
    CGFloat rowH = self.itemViews.firstObject.bounds.size.height;
    CGFloat rowW = self.itemViews.firstObject.bounds.size.width;
    CGFloat padY = 6.0;
    CGFloat gap = 1.0;

    CGFloat panelH = padY * 2 + rowH * _count + gap * (_count - 1);
    CGFloat panelW = rowW + 12.0;                 /* 左右各 6pt 内边距 */
    CGFloat x = self.edgeRight ? (self.bounds.size.width - panelW - 8.0) : 8.0;
    CGFloat y = self.anchor.y - panelH * 0.5;
    CGFloat minY = self.safeInsets.top + 10.0;
    CGFloat maxY = self.bounds.size.height - self.safeInsets.bottom - panelH - 10.0;
    if (maxY < minY) maxY = minY;
    if (y < minY) y = minY;
    if (y > maxY) y = maxY;

    self.panel.frame = CGRectMake(x, y, panelW, panelH);
    for (NSInteger i = 0; i < _count; i++) {
        JBSRingItemView *iv = self.itemViews[(NSUInteger)i];
        iv.frame = CGRectMake(6.0, padY + i * (rowH + gap), rowW, rowH);
        CGRect inSelf = [iv convertRect:iv.bounds toView:self];
        _centers[i] = (JBSRingPoint){CGRectGetMidX(inSelf), CGRectGetMidY(inSelf)};
    }
}

- (void)relayoutWithAnchor:(CGPoint)anchor edgeRight:(BOOL)edgeRight
                safeInsets:(UIEdgeInsets)safeInsets {
    self.anchor = anchor;
    self.edgeRight = edgeRight;
    self.safeInsets = safeInsets;
    self.radius = JBSRingRadius(self.bounds.size.width, self.bounds.size.height,
                                JBSPrefDouble(@"RingRadius", 86.0));
    self.hub.center = anchor;
    [self relayoutPositions];
    CGFloat progress = self.itemViews.firstObject.alpha > 0.5 ? 1.0 : 0.0;
    [self revealWithProgress:progress];
}

- (void)revealWithProgress:(CGFloat)progress {
    CGFloat p = MAX(0.0, MIN(1.0, progress));
    CGFloat eased = (CGFloat)JBSRingEase(p);
    CGFloat a = MIN(1.0, eased);

    self.dim.alpha = 0.22 * a;
    self.panel.alpha = a;
    /* 从短柄那一侧推进来 22pt，收起时原路退回，像卡片"贴回"边缘 */
    CGFloat dx = (self.edgeRight ? 1.0 : -1.0) * 22.0 * (1.0 - a);
    self.panel.transform = CGAffineTransformMakeTranslation(dx, 0);
}

- (NSInteger)trackFinger:(CGPoint)finger {
    if (_count <= 0) return -1;
    CGFloat itemD = self.itemViews.firstObject.bounds.size.width;
    /* 手指离环心太近 → 视为取消意图，不高亮任何条目 */
    CGPoint d = CGPointMake(finger.x - self.anchor.x, finger.y - self.anchor.y);
    CGFloat distFromAnchor = sqrt(d.x * d.x + d.y * d.y);
    NSInteger hit = -1;
    if (distFromAnchor > itemD * 0.55) {
        hit = JBSRingHitTest((JBSRingPoint){finger.x, finger.y}, _centers,
                             (int)_count, itemD * 1.35);
    }
    if (hit != self.highlighted) {
        for (NSInteger i = 0; i < _count; i++)
            ((JBSRingItemView *)self.itemViews[(NSUInteger)i]).highlighted = (i == hit);
        self.highlighted = hit;
        if (hit >= 0) {
            /* 高亮时把环心提示收掉，视觉上聚焦到选中项 */
            [UIView animateWithDuration:0.12 animations:^{ self.hub.alpha = 0.0; }];
        } else {
            [UIView animateWithDuration:0.12 animations:^{ self.hub.alpha = 0.9; }];
        }
    }
    return hit;
}

- (NSInteger)highlightedIndex { return self.highlighted; }

- (void)setHighlightedIndex:(NSInteger)index {
    if (index < -1 || index >= _count) index = -1;
    if (index == self.highlighted) return;
    for (NSInteger i = 0; i < _count; i++)
        ((JBSRingItemView *)self.itemViews[(NSUInteger)i]).highlighted = (i == index);
    self.highlighted = index;
}

- (UIView *)itemViewAtPoint:(CGPoint)point {
    if (!self.tapSelectEnabled) return nil;
    /* 不能"第一个包含点的就算" —— 环形排布时相邻气泡的外接矩形会重叠，
     * 按下"付款码"很可能先命中排在它前面的"扫一扫"，表现就是点付款码弹出扫一扫。
     * 所以在所有包含该点的条目里，取圆心离手指最近的那个。 */
    JBSRingItemView *best = nil;
    CGFloat bestDist = CGFLOAT_MAX;
    for (JBSRingItemView *iv in self.itemViews) {
        /* 命中区按气泡本身算，但往外放 6pt —— 手指不会正好点在圆心，
         * 而且标题在气泡下面，点标题也该算选中。 */
        CGRect bubble = CGRectInset(iv.bubble.frame, -6, -6);
        bubble = [iv convertRect:bubble toView:self];
        CGRect withTitle = CGRectUnion(bubble, [iv convertRect:iv.titleLabel.frame toView:self]);
        if (!CGRectContainsPoint(withTitle, point)) continue;
        CGPoint c = iv.center;
        CGFloat dx = point.x - c.x, dy = point.y - c.y;
        CGFloat d = sqrt(dx * dx + dy * dy);
        if (d < bestDist) { bestDist = d; best = iv; }
    }
    return best;
}

- (void)handleTap:(UITapGestureRecognizer *)g {
    if (!self.tapSelectEnabled) return;
    /* UIGestureRecognizerStateRecognized 在 UIKit 里就是 Ended 的别名（同值），
     * 这里只需要确认"手势已结束"。 */
    if (g.state != UIGestureRecognizerStateEnded)
        return;
    CGPoint p = [g locationInView:self];
    UIView *hit = [self itemViewAtPoint:p];
    JBSQuickLog(@"环：点击 (%.0f,%.0f) 命中=%@", p.x, p.y,
                hit ? ((JBSRingItemView *)hit).action.identifier : @"空白");
    if (!hit) {
        /* 点空白 = 取消。这个反馈很重要：用户点歪了要知道是"关掉了"。 */
        if (self.onCancel) self.onCancel();
        return;
    }
    [self itemTapped:(JBSRingItemView *)hit];
}

- (void)itemTapped:(JBSRingItemView *)iv {
    if (!self.tapSelectEnabled) return;
    NSUInteger found = [self.itemViews indexOfObject:iv];
    if (found == NSNotFound) return;
    NSInteger idx = (NSInteger)found;
    [self setHighlightedIndex:idx];
    JBSQuickAction *a = iv.action;
    void (^cb)(JBSQuickAction *) = self.onItemSelected;
    UIImpactFeedbackGenerator *fb =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [fb impactOccurred];
    if (cb) cb(a);
}

- (BOOL)containsFinger:(CGPoint)finger {
    CGFloat itemD = self.itemViews.firstObject.bounds.size.width;
    CGFloat maxR = self.radius + itemD * 1.6;
    CGPoint d = CGPointMake(finger.x - self.anchor.x, finger.y - self.anchor.y);
    return sqrt(d.x * d.x + d.y * d.y) <= maxR;
}

- (JBSQuickAction *)commit {
    NSInteger i = self.highlighted;
    if (i < 0 || i >= _count) return nil;
    JBSRingItemView *iv = self.itemViews[(NSUInteger)i];
    UIImpactFeedbackGenerator *fb =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [fb impactOccurred];
    return iv.action;
}

- (void)dismissWithSelection:(BOOL)selection completion:(void (^)(void))completion {
    NSInteger sel = self.highlighted;
    [UIView animateWithDuration:selection ? 0.10 : 0.18 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionCurveEaseIn
                     animations:^{
        for (NSInteger i = 0; i < self->_count; i++) {
            JBSRingItemView *iv = self.itemViews[(NSUInteger)i];
            iv.alpha = 0.0;
            CGFloat s = (i == sel) ? 1.22 : 0.30;
            iv.transform = CGAffineTransformMakeScale(s, s);
            iv.center = self.anchor;
        }
        self.hub.alpha = 0.0;
        /* 面板和压暗层以前不参与淡出：行里的图标文字先没了，深色卡片还
         * 挂在屏幕上，真机看起来就是"右边缘一块空黑框"。现在一起淡。 */
        self.panel.alpha = 0.0;
        self.dim.alpha = 0.0;
    } completion:^(BOOL finished) {
        self.hidden = YES;
        [self removeFromSuperview];
        if (completion) completion();
    }];
}

@end