//
//  JBSNotice.m
//  季伯快捷 —— 赞助说明弹窗
//
//  为什么要有这个：插件是赞助解锁的，但新用户装上以后只会看到一根短柄，
//  点开面板发现一半动作要激活，却不知道去哪拿激活码。所以未激活时首启弹一次说明卡。
//
//  硬约束（这套宿主里踩过的坑，别改成"更现代"的写法）：
//    * 绝不能 presentViewController: —— SpringBoard 里它不显示，还会带崩进程；
//      所有浮层都是自己建 UIWindow 往上挂（设置页那边也一样）。
//    * 不能在 constructor 阶段弹 —— 那时 scene 还没建好，窗口建了也不显示。
//    * 窗口不要在手势/按钮回调里立刻置 nil，留 2 秒自然退场。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>

void JBSQuickLog(NSString *fmt, ...);
BOOL JBSQuickPrefBool(NSString *key, BOOL fallback);
BOOL JBSLicenseIsUnlocked(void);

static NSString *const kJBSNoticePrefDomain = @"com.jiboteng.quick";
static NSString *const kJBSNoticeQQGroup = @"934601686";

/* QQ 群卡片：点一下直接跳到群资料页（和设置页"加入 QQ 群"同一个链接） */
static NSString *JBSSponsorGroupURL(void) {
    return [NSString stringWithFormat:
            @"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=%@"
            @"&card_type=group&source=qrcode", kJBSNoticeQQGroup];
}

static UILabel *JBSNoticeLabel(NSString *text, UIFont *font, UIColor *color,
                               NSTextAlignment align) {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = font;
    l.textColor = color;
    l.textAlignment = align;
    l.numberOfLines = 0;
    return l;
}

static UIButton *JBSNoticeButton(NSString *title, BOOL primary) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [b setTitleColor:(primary ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.72])
            forState:UIControlStateNormal];
    b.backgroundColor = primary
        ? [UIColor colorWithRed:0.20 green:0.52 blue:1.0 alpha:1.0]
        : [UIColor colorWithWhite:1 alpha:0.10];
    b.layer.cornerRadius = 12;
    b.clipsToBounds = YES;
    return b;
}

/* 说明卡本体。用 tag 找控件，回调里只做"隐藏 + 关窗"，不在回调里拆对象。 */
static void JBSShowSponsorNotice(void) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    if (!scene) {
        JBSQuickLog(@"赞助说明：没有前台 scene，跳过");
        return;
    }

    CGRect bounds = scene.coordinateSpace.bounds;
    CGFloat sw = bounds.size.width, sh = bounds.size.height;

    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert + 40;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = root;
    w.hidden = NO;

    /* 遮罩：吃掉点击，避免用户点到底下 App */
    UIView *mask = [[UIView alloc] initWithFrame:bounds];
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    [root.view addSubview:mask];

    CGFloat cw = MIN(sw - 56.0, 340.0);
    CGFloat ch = 356.0;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((sw - cw) / 2, (sh - ch) / 2, cw, ch)];
    card.backgroundColor = [UIColor colorWithWhite:0.11 alpha:1.0];
    card.layer.cornerRadius = 20;
    card.clipsToBounds = YES;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    [root.view addSubview:card];

    CGFloat pad = 22.0, y = 24.0;

    UILabel *badge = JBSNoticeLabel(@"赞助插件", [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold],
                                    [UIColor colorWithWhite:1 alpha:0.62], NSTextAlignmentCenter);
    badge.frame = CGRectMake(pad, y, cw - pad * 2, 18);
    [card addSubview:badge];
    y += 26;

    UILabel *title = JBSNoticeLabel(@"季伯快捷", [UIFont systemFontOfSize:22 weight:UIFontWeightBold],
                                    UIColor.whiteColor, NSTextAlignmentCenter);
    title.frame = CGRectMake(pad, y, cw - pad * 2, 30);
    [card addSubview:title];
    y += 40;

    NSString *body = @"此为赞助插件。\n进群找群主获取激活码，不限赞助金额，随意即可，心意到了就好。";
    UILabel *desc = JBSNoticeLabel(body, [UIFont systemFontOfSize:14],
                                   [UIColor colorWithWhite:1 alpha:0.86], NSTextAlignmentCenter);
    CGSize need = [desc sizeThatFits:CGSizeMake(cw - pad * 2, 200)];
    desc.frame = CGRectMake(pad, y, cw - pad * 2, need.height);
    [card addSubview:desc];
    y += need.height + 14;

    UILabel *group = JBSNoticeLabel([NSString stringWithFormat:@"QQ 群 %@", kJBSNoticeQQGroup],
                                    [UIFont fontWithName:@"Menlo" size:13] ?: [UIFont systemFontOfSize:13],
                                    [UIColor colorWithWhite:1 alpha:0.55], NSTextAlignmentCenter);
    group.frame = CGRectMake(pad, y, cw - pad * 2, 20);
    [card addSubview:group];
    y += 32;

    UIButton *join = JBSNoticeButton(@"进群拿激活码", YES);
    join.frame = CGRectMake(pad, y, cw - pad * 2, 46);
    join.tag = 901;
    [card addSubview:join];
    y += 54;

    UIButton *later = JBSNoticeButton(@"以后再说", NO);
    later.frame = CGRectMake(pad, y, cw - pad * 2, 44);
    later.tag = 902;
    [card addSubview:later];
    y += 54;

    UILabel *tip = JBSNoticeLabel(@"激活码在「设置 → 季伯快捷」里输入",
                                  [UIFont systemFontOfSize:11.5],
                                  [UIColor colorWithWhite:1 alpha:0.42], NSTextAlignmentCenter);
    tip.frame = CGRectMake(pad, y, cw - pad * 2, 16);
    [card addSubview:tip];

    void (^dismiss)(void) = ^{
        w.hidden = YES;
        /* 不立刻把 window 置 nil：iOS 会在这一帧收尾时还去访问它的 rootViewController */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            w.hidden = YES;
            w.windowScene = nil;   /* 解绑，别让窗口跟着 SpringBoard 的 scene 一直挂着 */
        });
    };

    /* 按钮回调：用 block 包一层 target-action 的替代物 —— 直接给按钮加"事件到 block"的桥 */
    void (^onJoin)(void) = ^{
        NSURL *u = [NSURL URLWithString:JBSSponsorGroupURL()];
        if (u) {
            [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
        }
        JBSQuickLog(@"赞助说明：跳 QQ 群 %@", kJBSNoticeQQGroup);
        dismiss();
    };
    void (^onLater)(void) = ^{
        JBSQuickLog(@"赞助说明：用户选择以后再说");
        dismiss();
    };

    /* 按钮回调用 UIAction 包 block：UIControl 的 addAction:forControlEvents: 从 iOS 14 起就有，
     * 我们的下限是 15.0，够用；不用 target-action 是为了不额外造一个回调类。 */
    [join addAction:[UIAction actionWithHandler:^(UIAction *a) { (void)a; onJoin(); }]
            forControlEvents:UIControlEventTouchUpInside];
    [later addAction:[UIAction actionWithHandler:^(UIAction *a) { (void)a; onLater(); }]
             forControlEvents:UIControlEventTouchUpInside];

    JBSQuickLog(@"赞助说明：已弹出（未激活）");
}

void JBSShowSponsorNoticeIfNeeded(void) {
    if (JBSLicenseIsUnlocked()) return;
    if (JBSQuickPrefBool(@"SponsorNoticeShown", NO)) return;

    /* 记一笔，之后不再打扰。用 CFPreferences 直接写，和插件读的是同一个域。 */
    CFPreferencesSetAppValue(CFSTR("SponsorNoticeShown"), kCFBooleanTrue,
                             (__bridge CFStringRef)kJBSNoticePrefDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kJBSNoticePrefDomain);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        JBSShowSponsorNotice();
    });
}
