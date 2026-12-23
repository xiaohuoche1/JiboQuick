//
//  JBSRegionShot.m
//  JiboQuick
//
//  区域截屏：点面板里的「区域截屏」，先出一层可拖拽/缩放的选框，
//  确认后按选框把屏幕画面裁下来。
//
//  两个已经踩过的坑写在这里，别再改回去：
//  1) SpringBoard 里不能用 presentViewController —— 所有浮层一律自绘挂窗口。
//  2) 不能靠 renderInContext / drawViewHierarchy 抓前台 App 的画面：
//     别的进程的内容在 CALayerHost 里，那些 API 抓出来是空的。
//     这里走 UIKit 私有的 _UIRenderDisplay（dlsym 拿，符号不存在就不调），
//     拿不到图就退回系统截图，绝不让功能静默失败。
//

#import "JBSQuick.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <QuartzCore/QuartzCore.h>

#pragma mark - 取图

/* UIKit 私有：把当前显示渲染成 CGImage。
 * 签名 CGImageRef _UIRenderDisplay(CGImageRef *out, CGRect rect, CGFloat scale)，
 * 符号不存在时一律不调用（dlsym 为 NULL 直接返回），避免某些系统上崩。 */
typedef CGImageRef (*JBSRenderDisplayFn)(CGImageRef *, CGRect, CGFloat);

static CGImageRef JBSRenderDisplayImage(void) {
    static JBSRenderDisplayFn fn = NULL;
    static BOOL looked = NO;
    if (!looked) {
        looked = YES;
        fn = (JBSRenderDisplayFn)dlsym(RTLD_DEFAULT, "_UIRenderDisplay");
        JBSQuickLog(@"区域截图：_UIRenderDisplay=%p", fn);
    }
    if (!fn) return NULL;
    CGImageRef img = NULL;
    @try {
        fn(&img, UIScreen.mainScreen.bounds, UIScreen.mainScreen.scale);
    } @catch (id e) {
        JBSQuickLog(@"区域截图：_UIRenderDisplay 抛异常 %@", e);
        return NULL;
    }
    return img;
}

static void JBSTriggerSystemShot(void) {
    Class cls = objc_getClass("SSScreenCapturer");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        cls = objc_getClass("SSScreenCapturer");
    }
    if (!cls) {
        JBSQuickLog(@"区域截图：没有 SSScreenCapturer，无法兜底截屏");
        return;
    }
    SEL sel = NSSelectorFromString(@"takeScreenshot");
    if ([(id)cls respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)((id)cls, sel);
        JBSQuickLog(@"区域截图：已退化为系统全屏截屏");
    }
}

/* 按屏幕坐标的选框裁剪；比例按图像实际尺寸换算，不假设等于屏幕 pt。 */
static UIImage *JBSCropToRect(CGImageRef cg, CGRect rect, CGSize screen) {
    if (!cg || screen.width <= 0 || screen.height <= 0) return nil;
    CGFloat sx = (CGFloat)CGImageGetWidth(cg) / screen.width;
    CGFloat sy = (CGFloat)CGImageGetHeight(cg) / screen.height;
    CGRect px = CGRectMake(rect.origin.x * sx, rect.origin.y * sy,
                           rect.size.width * sx, rect.size.height * sy);
    px = CGRectIntersection(px, CGRectMake(0, 0, CGImageGetWidth(cg), CGImageGetHeight(cg)));
    if (px.size.width < 1 || px.size.height < 1) return nil;
    CGImageRef crop = CGImageCreateWithImageInRect(cg, px);
    if (!crop) return nil;
    UIImage *img = [UIImage imageWithCGImage:crop scale:UIScreen.mainScreen.scale
                                 orientation:UIImageOrientationUp];
    CGImageRelease(crop);
    return img;
}

static NSString *JBSShotPath(void) {
    NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                             attributes:nil error:NULL];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyyMMdd-HHmmss";
    return [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"region-%@.png", [f stringFromDate:NSDate.date]]];
}

#pragma mark - 轻提示

/* 这个宿主里 UIAlertController 经常不显示，提示一律自绘。 */
static void JBSShotToast(NSString *text) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.windowLevel = UIWindowLevelAlert + 30;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = root;
    w.hidden = NO;

    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    CGSize max = CGSizeMake(UIScreen.mainScreen.bounds.size.width - 100, 200);
    CGSize need = [label sizeThatFits:max];
    CGFloat pw = need.width + 36, ph = need.height + 24;
    UIView *bg = [[UIView alloc] initWithFrame:CGRectMake((UIScreen.mainScreen.bounds.size.width - pw) / 2,
                                                          UIScreen.mainScreen.bounds.size.height * 0.42,
                                                          pw, ph)];
    bg.backgroundColor = [UIColor colorWithWhite:0 alpha:0.82];
    bg.layer.cornerRadius = 12;
    bg.clipsToBounds = YES;
    label.frame = CGRectMake(18, 12, need.width, need.height);
    [bg addSubview:label];
    [root.view addSubview:bg];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{ bg.alpha = 0; } completion:^(BOOL finished) {
            w.hidden = YES;
        }];
    });
}

#pragma mark - 选区面板

@interface JBSRegionShotPanel : UIViewController
@end

static UIWindow *gShotWindow = nil;
static JBSRegionShotPanel *gShotPanel = nil;

@implementation JBSRegionShotPanel {
    UIView *_dim;
    UIView *_box;
    UILabel *_sizeLabel;
    NSArray<UIView *> *_corners;
    CGRect _startBox;
    CGPoint _startPoint;
    NSInteger _activeCorner;   /* 0..3 = 左上/右上/左下/右下；-1 = 拖整框 */
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    CGSize screen = UIScreen.mainScreen.bounds.size;

    /* 遮罩：框内挖空，所以用户能看清真实画面。 */
    _dim = [[UIView alloc] initWithFrame:self.view.bounds];
    _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42];
    _dim.userInteractionEnabled = NO;
    [self.view addSubview:_dim];

    CGFloat w = round(screen.width * 0.72);
    CGFloat h = round(w * 0.62);
    CGRect boxRect = CGRectMake(round((screen.width - w) / 2), round((screen.height - h) / 2 - 20),
                                w, h);

    _box = [[UIView alloc] initWithFrame:boxRect];
    _box.backgroundColor = UIColor.clearColor;
    _box.layer.borderWidth = 1.5;
    _box.layer.borderColor = UIColor.whiteColor.CGColor;
    [self.view addSubview:_box];

    /* 遮罩挖孔：用 evenOdd 的 CAShapeLayer 当 mask，框内变透明。 */
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.fillRule = kCAFillRuleEvenOdd;
    mask.fillColor = UIColor.blackColor.CGColor;
    _dim.layer.mask = mask;
    [self updateDimMask];

    _sizeLabel = [[UILabel alloc] init];
    _sizeLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    _sizeLabel.textColor = UIColor.whiteColor;
    _sizeLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    _sizeLabel.textAlignment = NSTextAlignmentCenter;
    _sizeLabel.layer.cornerRadius = 4;
    _sizeLabel.clipsToBounds = YES;
    [self.view addSubview:_sizeLabel];

    NSMutableArray *corners = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) {
        UIView *c = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
        c.backgroundColor = UIColor.clearColor;
        c.layer.borderColor = UIColor.whiteColor.CGColor;
        c.layer.borderWidth = 2.5;
        c.layer.cornerRadius = 2.0;
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                                       initWithTarget:self action:@selector(cornerPanned:)];
        c.tag = 100 + i;
        [c addGestureRecognizer:pan];
        [self.view addSubview:c];
        [corners addObject:c];
    }
    _corners = corners;

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(boxPanned:)];
    [_box addGestureRecognizer:pan];

    /* 底部：取消 / 保存 */
    CGFloat barY = screen.height - 96;
    CGFloat barW = 260, barH = 48;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake((screen.width - barW) / 2, barY, barW, barH)];
    bar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.78];
    bar.layer.cornerRadius = 14;
    bar.clipsToBounds = YES;
    [self.view addSubview:bar];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(0, 0, barW / 2, barH);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    [cancel setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16];
    [cancel addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:cancel];

    UIView *vline = [[UIView alloc] initWithFrame:CGRectMake(barW / 2, 12, 0.5, barH - 24)];
    vline.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    [bar addSubview:vline];

    UIButton *save = [UIButton buttonWithType:UIButtonTypeSystem];
    save.frame = CGRectMake(barW / 2, 0, barW / 2, barH);
    [save setTitle:@"保存选区" forState:UIControlStateNormal];
    [save setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    save.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [save addTarget:self action:@selector(saveTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:save];

    [self layoutDecorations];
}

- (void)updateDimMask {
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:self.view.bounds];
    [path appendPath:[UIBezierPath bezierPathWithRect:_box.frame]];
    CAShapeLayer *mask = (CAShapeLayer *)_dim.layer.mask;
    mask.path = path.CGPath;
}

- (void)layoutDecorations {
    CGRect b = _box.frame;
    CGFloat cs = 22;
    NSArray<NSValue *> *pts = @[
        [NSValue valueWithCGPoint:CGPointMake(CGRectGetMinX(b) - cs / 2, CGRectGetMinY(b) - cs / 2)],
        [NSValue valueWithCGPoint:CGPointMake(CGRectGetMaxX(b) - cs / 2, CGRectGetMinY(b) - cs / 2)],
        [NSValue valueWithCGPoint:CGPointMake(CGRectGetMinX(b) - cs / 2, CGRectGetMaxY(b) - cs / 2)],
        [NSValue valueWithCGPoint:CGPointMake(CGRectGetMaxX(b) - cs / 2, CGRectGetMaxY(b) - cs / 2)],
    ];
    for (NSInteger i = 0; i < 4 && i < (NSInteger)_corners.count; i++) {
        CGPoint p = pts[(NSUInteger)i].CGPointValue;
        _corners[(NSUInteger)i].frame = CGRectMake(p.x, p.y, cs, cs);
    }
    CGFloat scale = UIScreen.mainScreen.scale;
    _sizeLabel.text = [NSString stringWithFormat:@" %ld × %ld ",
                       (long)llround(CGRectGetWidth(b) * scale),
                       (long)llround(CGRectGetHeight(b) * scale)];
    CGSize need = [_sizeLabel sizeThatFits:CGSizeMake(300, 40)];
    CGFloat ly = CGRectGetMinY(b) - need.height - 8;
    if (ly < 8) ly = CGRectGetMaxY(b) + 8;
    _sizeLabel.frame = CGRectMake(round(CGRectGetMidX(b) - need.width / 2), ly,
                                  need.width, need.height);
    [self updateDimMask];
}

#pragma mark 手势

- (void)boxPanned:(UIPanGestureRecognizer *)pan {
    CGPoint t = [pan translationInView:self.view];
    if (pan.state == UIGestureRecognizerStateBegan) _startBox = _box.frame;
    CGRect b = _startBox;
    b.origin.x += t.x;
    b.origin.y += t.y;
    /* 贴边不掉出去 */
    b.origin.x = MAX(0, MIN(b.origin.x, self.view.bounds.size.width - b.size.width));
    b.origin.y = MAX(0, MIN(b.origin.y, self.view.bounds.size.height - b.size.height));
    _box.frame = b;
    [self layoutDecorations];
}

- (void)cornerPanned:(UIPanGestureRecognizer *)pan {
    NSInteger idx = pan.view.tag - 100;
    CGPoint t = [pan translationInView:self.view];
    if (pan.state == UIGestureRecognizerStateBegan) _startBox = _box.frame;

    CGRect b = _startBox;
    CGFloat minSide = 48;
    CGFloat x0 = CGRectGetMinX(b), x1 = CGRectGetMaxX(b);
    CGFloat y0 = CGRectGetMinY(b), y1 = CGRectGetMaxY(b);
    switch (idx) {
        case 0: x0 += t.x; y0 += t.y; break;   /* 左上 */
        case 1: x1 += t.x; y0 += t.y; break;   /* 右上 */
        case 2: x0 += t.x; y1 += t.y; break;   /* 左下 */
        default: x1 += t.x; y1 += t.y; break;  /* 右下 */
    }
    x0 = MAX(0, x0); y0 = MAX(0, y0);
    x1 = MIN(self.view.bounds.size.width, x1);
    y1 = MIN(self.view.bounds.size.height, y1);
    if (x1 - x0 < minSide || y1 - y0 < minSide) return;
    _box.frame = CGRectMake(x0, y0, x1 - x0, y1 - y0);
    [self layoutDecorations];
}

#pragma mark 动作

- (void)cancelTapped {
    JBSQuickLog(@"区域截图：取消");
    [self closeUI];
}

- (void)saveTapped {
    CGRect rect = _box.frame;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    JBSQuickLog(@"区域截图：保存选区 %.0f,%.0f %.0f×%.0f",
                rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    [self closeUI];

    /* 先把选框自己撤掉，等一帧再抓图，否则选区框会一起被截进去 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        CGImageRef full = JBSRenderDisplayImage();
        UIImage *cropped = full ? JBSCropToRect(full, rect, screen) : nil;
        if (full) CGImageRelease(full);

        if (!cropped) {
            JBSShotToast(@"这台机器取不到屏幕图像，已改成全屏截图");
            JBSTriggerSystemShot();
            return;
        }
        /* 剪贴板一定能成；相册要看 TCC，失败也不影响上面的结果 */
        UIPasteboard.generalPasteboard.image = cropped;
        NSString *path = JBSShotPath();
        NSData *png = UIImagePNGRepresentation(cropped);
        BOOL wrote = png && [png writeToFile:path atomically:YES];
        UIImageWriteToSavedPhotosAlbum(cropped, nil, NULL, NULL);
        JBSQuickLog(@"区域截图：完成 %ld×%ld 文件=%@ 落盘=%d",
                    (long)cropped.size.width, (long)cropped.size.height, path, wrote);
        JBSShotToast(@"选区已复制到剪贴板");
    });
}

- (void)closeUI {
    gShotPanel = nil;
    UIWindow *w = gShotWindow;
    gShotWindow = nil;
    w.hidden = YES;
}

@end

#pragma mark - 入口

BOOL JBSQuickRegionShotOpen(void) {
    if (gShotWindow) return NO;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    if (!scene) {
        JBSQuickLog(@"区域截图：没有前台 scene");
        return NO;
    }
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert + 20;
    JBSRegionShotPanel *vc = [JBSRegionShotPanel new];
    w.rootViewController = vc;
    w.hidden = NO;
    gShotWindow = w;
    gShotPanel = vc;
    JBSQuickLog(@"区域截图：选层面板已弹出");
    return YES;
}
