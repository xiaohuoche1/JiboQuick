/* 长截图（滚动截屏）
 *
 * iOS 没有公开的长截图接口，越狱侧也只能自己拼：
 *   1) 定时抓当前屏幕（复用区域截屏那条 SSScreenCapturer 取图通道）；
 *   2) 用户自己往上滑页面，每抓一帧就和已拼好的尾部做重叠匹配；
 *   3) 去掉重叠部分后往累积图上接，点「完成」输出一张长图。
 *
 * 全程不 hook 目标 App 的滚动视图，所以不管是微信、浏览器还是设置页都能用。
 * 唯一的代价是"手动滑"，换来的是不会因为 App 内部结构不同而崩。
 */
#import "JBSQuick.h"
#import "JBSQuickController.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

extern UIImage *JBSQuickCaptureScreen(void);
extern void JBSToastShow(NSString *text);   /* 区域截屏文件里那条共用轻提示 */
@class JBSLongShotSession;

#define JBSLS_OutWidth      860      /* 输出宽度（px），够清楚又不撑内存 */
#define JBSLS_MaxHeight     12000    /* 天花板：约 4~5 屏，再高内存吃不消 */
#define JBSLS_ThumbWidth    120      /* 匹配用的灰度缩略图宽度 */
#define JBSLS_MinOverlap    8        /* 缩略图行数，小于它算没匹配上 */
#define JBSLS_ShotInterval  0.55     /* 抓帧间隔：够快跟手，又不至于卡住滚动 */
#define JBSLS_MaxFrames     40

#pragma mark - 图像工具

/* 缩略灰度图：按宽 120 等比缩放，返回从上到下的灰度行 */
static NSData *JBSLSGrayThumb(UIImage *img, NSInteger *rowsOut, NSInteger *rowBytesOut) {
    if (!img.CGImage || img.size.width < 1) return nil;
    NSInteger tw = JBSLS_ThumbWidth;
    NSInteger th = MAX(1, (NSInteger)lround(img.size.height * tw / img.size.width));
    uint8_t *buf = calloc((size_t)tw * (size_t)th, 1);
    if (!buf) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)tw, (size_t)th, 8, (size_t)tw,
                                             cs, kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return nil; }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextTranslateCTM(ctx, 0, th);
    CGContextScaleCTM(ctx, 1.0, -1.0);         /* 变成从上往下第 0 行在顶部 */
    CGContextDrawImage(ctx, CGRectMake(0, 0, tw, th), img.CGImage);
    CGContextRelease(ctx);
    NSData *d = [NSData dataWithBytes:buf length:(NSUInteger)(tw * th)];
    free(buf);
    if (rowsOut) *rowsOut = th;
    if (rowBytesOut) *rowBytesOut = tw;
    return d;
}

/* 每行取 16 个等距采样点，压成一个 64 位指纹 */
static NSMutableData *JBSLSSignatures(NSData *gray, NSInteger rows, NSInteger rowBytes) {
    if (!gray.length || rows < 1) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)rows * sizeof(uint64_t)];
    if (!out) return nil;
    const uint8_t *p = gray.bytes;
    uint64_t *dst = out.mutableBytes;
    for (NSInteger r = 0; r < rows; r++) {
        const uint8_t *line = p + r * rowBytes;
        uint64_t h = 1469598103934665603ULL;
        for (NSInteger i = 0; i < 16; i++) {
            NSInteger col = (NSInteger)((i + 0.5) * rowBytes / 16.0);
            if (col >= rowBytes) col = rowBytes - 1;
            h ^= line[col];
            h *= 1099511628211ULL;
        }
        dst[r] = h;
    }
    return out;
}

/* 找新图顶部（跳过状态栏）与累积图尾部的最大重叠行数。
 * 允许少量行不一样：滚动惯性、渐变蒙层都会让个别行对不上。 */
static NSInteger JBSLSFindOverlap(NSMutableData *acc, NSMutableData *fresh,
                                  NSInteger topInsetRows) {
    NSInteger accRows = (NSInteger)(acc.length / sizeof(uint64_t));
    NSInteger freshRows = (NSInteger)(fresh.length / sizeof(uint64_t));
    if (accRows < JBSLS_MinOverlap || freshRows < JBSLS_MinOverlap) return 0;
    const uint64_t *a = acc.bytes;
    const uint64_t *b = fresh.bytes;
    NSInteger maxK = MIN(accRows, freshRows - topInsetRows);
    if (maxK < JBSLS_MinOverlap) return 0;

    NSInteger bestK = 0;
    double bestScore = 0.0;
    /* 从大往小试：先命中的就是"重叠最多"的解释 */
    for (NSInteger k = maxK; k >= JBSLS_MinOverlap; k--) {
        NSInteger match = 0;
        NSInteger aFrom = accRows - k;
        for (NSInteger i = 0; i < k; i++) {
            if (a[aFrom + i] == b[topInsetRows + i]) match++;
        }
        double score = (double)match / (double)k;
        if (score > bestScore) { bestScore = score; bestK = k; }
        if (score >= 0.97) break;
    }
    if (bestScore < 0.55) return 0;   /* 差太多：宁可整张接上，也别错位砍掉内容 */
    return bestK;
}

#pragma mark - 宿主视图

/* 长截图那条横幅是独立窗口，窗口本身的 root view 是整屏大小。
 * 如果它照常接收触摸，用户在上面想滑页面就全被这层挡住 —— 表现是
 * "长截图开始了但页面滑不动"。所以空白区域一律返回 nil，把事件放给下面的窗口。 */
@interface JBSLongShotHostView : UIView
@end

@implementation JBSLongShotHostView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
@end

#pragma mark - 会话

static JBSLongShotSession *gJBSLongShot = nil;   /* 前置声明，teardown 里要清 */

@interface JBSLongShotSession : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIButton *doneButton;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, assign) CGContextRef canvas;
@property (nonatomic, assign) NSInteger canvasHeight;   /* 已分配高度（px） */
@property (nonatomic, assign) NSInteger written;        /* 已写高度（px） */
@property (nonatomic, assign) NSInteger frames;
@property (nonatomic, assign) NSInteger topInsetPt;     /* 顶部不参与匹配的 pt 高 */
@property (nonatomic, strong) NSMutableData *sig;       /* 累积签名（每行 8B） */
@property (nonatomic, assign) NSInteger sigRows;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL finishing;
@end

@implementation JBSLongShotSession

- (void)dealloc {
    [_timer invalidate];
    if (_canvas) CGContextRelease(_canvas);
}

- (void)start {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (screen.width < 1 || screen.height < 1) return;

    self.workQueue = dispatch_queue_create("com.jiboteng.quick.longshot", DISPATCH_QUEUE_SERIAL);
    self.canvasHeight = JBSLS_MaxHeight;
    self.written = 0;
    self.frames = 0;
    self.topInsetPt = MAX(44.0, (double)CGRectGetHeight(
        UIApplication.sharedApplication.statusBarFrame));

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    self.canvas = CGBitmapContextCreate(NULL, JBSLS_OutWidth, (size_t)self.canvasHeight, 8,
                                        (size_t)JBSLS_OutWidth * 4, cs,
                                        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!self.canvas) {
        JBSQuickLog(@"长截图：累积画布建不起来");
        return;
    }
    [self buildBar];

    /* 首帧：这时顶部条还没显示，直接抓，抓完再亮条 */
    UIImage *first = JBSQuickCaptureScreen();
    if (!first) {
        JBSQuickLog(@"长截图：首帧取不到画面");
        [self teardown];
        return;
    }
    [self appendImage:first sync:YES];
    [self showBar];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:JBSLS_ShotInterval
                                                  target:self
                                                selector:@selector(tick)
                                                userInfo:nil
                                                 repeats:YES];
    JBSQuickLog(@"长截图：开始，首帧 %.0fx%.0f", first.size.width, first.size.height);
}

- (void)buildBar {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    /* 比短柄窗口（Normal+200）高，比系统 alert 低 */
    w.windowLevel = UIWindowLevelAlert - 10.0;
    w.backgroundColor = UIColor.clearColor;
    UIViewController *root = [UIViewController new];
    JBSLongShotHostView *host = [[JBSLongShotHostView alloc]
                                 initWithFrame:UIScreen.mainScreen.bounds];
    host.backgroundColor = UIColor.clearColor;
    root.view = host;
    w.rootViewController = root;

    CGFloat sw = UIScreen.mainScreen.bounds.size.width;
    CGFloat top = MAX(24.0, CGRectGetHeight(UIApplication.sharedApplication.statusBarFrame));
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(8, top + 6, sw - 16, 46)];
    bar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
    bar.layer.cornerRadius = 14;
    bar.layer.masksToBounds = YES;

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, bar.bounds.size.width - 150, 46)];
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.text = @"长截图：往上滑页面";
    [bar addSubview:label];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(bar.bounds.size.width - 132, 0, 56, 46);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:13];
    [cancel setTitleColor:[UIColor colorWithWhite:0.72 alpha:1.0] forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:cancel];

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    done.frame = CGRectMake(bar.bounds.size.width - 70, 0, 60, 46);
    [done setTitle:@"完成" forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [done setTitleColor:[UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0]
               forState:UIControlStateNormal];
    [done addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:done];

    [host addSubview:bar];
    bar.alpha = 0.0;
    w.hidden = NO;

    self.window = w;
    self.bar = bar;
    self.label = label;
    self.doneButton = done;
}

- (void)showBar {
    [UIView animateWithDuration:0.2 animations:^{ self.bar.alpha = 1.0; }];
}

- (void)updateLabel {
    CGFloat pxPerPt = JBSLS_OutWidth / UIScreen.mainScreen.bounds.size.width;
    NSInteger pt = (NSInteger)lround(self.written / pxPerPt);
    self.label.text = [NSString stringWithFormat:@"长截图：%ld 屏 · %ld pt", (long)self.frames, (long)pt];
}

- (void)tick {
    if (self.busy || self.finishing) return;
    if (self.frames >= JBSLS_MaxFrames) { [self finish]; return; }
    self.busy = YES;
    /* 抓屏要把自己这条横幅藏掉，否则每帧顶部都压着一条黑条 */
    self.bar.alpha = 0.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIImage *img = JBSQuickCaptureScreen();
        if (!self.finishing) self.bar.alpha = 1.0;
        if (!img) {
            self.busy = NO;
            JBSQuickLog(@"长截图：这一帧没取到画面");
            return;
        }
        dispatch_async(self.workQueue, ^{
            [self appendImage:img sync:NO];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.busy = NO;
                [self updateLabel];
            });
        });
    });
}

/* 把一帧接进累积图。sync=YES 时直接在主线程跑（首帧）。 */
- (void)appendImage:(UIImage *)img sync:(BOOL)sync {
    if (self.finishing || !self.canvas || !img.CGImage) return;

    NSInteger thumbRows = 0, thumbBytes = 0;
    NSData *gray = JBSLSGrayThumb(img, &thumbRows, &thumbBytes);
    NSMutableData *freshSig = gray ? JBSLSSignatures(gray, thumbRows, thumbBytes) : nil;
    if (!gray || !freshSig) return;

    CGFloat pxPerPt = JBSLS_OutWidth / img.size.width;
    NSInteger topInsetRows = (NSInteger)lround(self.topInsetPt * thumbRows / img.size.height);
    if (topInsetRows < 0) topInsetRows = 0;
    if (topInsetRows > thumbRows - JBSLS_MinOverlap) topInsetRows = 0;

    NSInteger overlapRows = 0;
    if (self.sigRows > 0) {
        overlapRows = JBSLSFindOverlap(self.sig, freshSig, topInsetRows);
    }

    /* 缩略行 -> 输出 px */
    CGFloat thumbPx = (CGFloat)thumbRows / (img.size.height * pxPerPt);
    NSInteger skipPx = (NSInteger)lround((overlapRows + topInsetRows) * 1.0 / (thumbPx > 0 ? thumbPx : 1));
    NSInteger imgPxH = (NSInteger)lround(img.size.height * pxPerPt);
    if (skipPx > imgPxH) skipPx = imgPxH;
    NSInteger takePx = imgPxH - skipPx;

    if (self.frames > 0 && takePx < 8) {
        /* 整屏都重叠：这帧说明用户还没滑，跳过，别把同一段接两遍 */
        JBSQuickLog(@"长截图：第 %ld 帧无新增内容，跳过", (long)self.frames + 1);
        return;
    }
    if (self.written + takePx > self.canvasHeight) {
        JBSQuickLog(@"长截图：已达高度上限 %d px，自动收尾", JBSLS_MaxHeight);
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
        return;
    }

    /* 只把不重叠的那一段画上去 */
    CGRect dst = CGRectMake(0, self.written, JBSLS_OutWidth, takePx);
    CGImageRef sub = nil;
    if (skipPx > 0) {
        CGFloat scale = img.scale > 0 ? img.scale : 1.0;
        CGRect cropPx = CGRectMake(0, skipPx / pxPerPt * scale,
                                   img.size.width * scale,
                                   takePx / pxPerPt * scale);
        sub = CGImageCreateWithImageInRect(img.CGImage, cropPx);
    }
    CGContextDrawImage(self.canvas, dst, sub ? sub : img.CGImage);
    if (sub) CGImageRelease(sub);
    self.written += takePx;
    self.frames += 1;

    /* 累积签名：只保留尾部（最多 4 屏的缩略行），否则越拼越慢 */
    NSInteger keep = (NSInteger)lround(4.0 * thumbRows);
    if (self.sigRows + thumbRows > keep) {
        NSInteger drop = MAX(0, self.sigRows + thumbRows - keep);
        NSInteger keepBytes = (keep - thumbRows) * (NSInteger)sizeof(uint64_t);
        if (keepBytes < 0) keepBytes = 0;
        NSMutableData *trimmed = [NSMutableData dataWithLength:(NSUInteger)keepBytes];
        if (trimmed.length && self.sig.length >= (NSUInteger)keepBytes) {
            memcpy(trimmed.mutableBytes,
                   (uint8_t *)self.sig.bytes + (self.sig.length - (NSUInteger)keepBytes),
                   (NSUInteger)keepBytes);
        }
        self.sig = trimmed;
        self.sigRows = (NSInteger)(trimmed.length / sizeof(uint64_t));
        (void)drop;
    }
    if (!self.sig) self.sig = [NSMutableData data];
    [self.sig appendData:freshSig];
    self.sigRows += thumbRows;

    JBSQuickLog(@"长截图：第 %ld 帧 重叠 %ld 行 新增 %ld px 累计 %ld px",
                (long)self.frames, (long)overlapRows, (long)takePx, (long)self.written);
}

- (void)doneTapped {
    [self finish];
}

- (void)cancelTapped {
    JBSQuickLog(@"长截图：用户取消");
    [self teardown];
    JBSToastShow(@"长截图已取消");
}

- (void)finish {
    if (self.finishing) return;
    self.finishing = YES;
    [self.timer invalidate];
    self.timer = nil;
    if (self.written < 40) {
        JBSQuickLog(@"长截图：只拼了 %ld px，不保存", (long)self.written);
        [self teardown];
        JBSToastShow(@"长截图太短，没有保存");
        return;
    }
    self.bar.alpha = 0.0;
    NSInteger w = JBSLS_OutWidth, h = self.written;
    CGImageRef full = CGBitmapContextCreateImage(self.canvas);
    UIImage *out = nil;
    if (full) {
        /* 画布是翻转坐标系（y=0 在顶），CGImage 的 y 从底部算，
         * 所以已写区域是底部 h 行 */
        CGRect crop = CGRectMake(0, self.canvasHeight - h, w, h);
        CGImageRef part = CGImageCreateWithImageInRect(full, crop);
        if (part) {
            out = [UIImage imageWithCGImage:part scale:1.0 orientation:UIImageOrientationUp];
            CGImageRelease(part);
        }
        CGImageRelease(full);
    }
    NSInteger frames = self.frames;
    [self teardown];
    if (!out) {
        JBSQuickLog(@"长截图：合成失败");
        JBSToastShow(@"长截图合成失败");
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                 attributes:nil error:NULL];
        NSDateFormatter *f = [NSDateFormatter new];
        f.dateFormat = @"yyyyMMdd-HHmmss";
        NSString *path = [dir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"long-%@.png", [f stringFromDate:NSDate.date]]];
        NSData *png = UIImagePNGRepresentation(out);
        BOOL wrote = png && [png writeToFile:path atomically:YES];
        UIImageWriteToSavedPhotosAlbum(out, nil, NULL, NULL);
        JBSQuickLog(@"长截图：保存 %@（%ld 屏 %.0fx%.0f）写入=%d", path, (long)frames,
                    out.size.width, out.size.height, wrote);
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSToastShow([NSString stringWithFormat:@"长截图已保存：%ld 屏，已存相册", (long)frames]);
        });
    });
}

- (void)teardown {
    [self.timer invalidate];
    self.timer = nil;
    self.window.hidden = YES;
    self.window = nil;
    self.bar = nil;
    self.label = nil;
    if (self.canvas) { CGContextRelease(self.canvas); self.canvas = NULL; }
    self.sig = nil;
    self.sigRows = 0;
    self.written = 0;
    self.frames = 0;
    /* 长截图期间短柄是藏起来的，收尾必须放回来 */
    [[JBSQuickController shared] endScreenshotHiding];
    if (gJBSLongShot == self) gJBSLongShot = nil;
}

@end

#pragma mark - 对外

BOOL JBSQuickLongShotStart(void) {
    if (gJBSLongShot) {
        JBSQuickLog(@"长截图：已经在一个会话里了");
        return YES;
    }
    JBSLongShotSession *s = [JBSLongShotSession new];
    gJBSLongShot = s;
    [s start];
    if (!s.canvas) { gJBSLongShot = nil; return NO; }
    return YES;
}

void JBSQuickLongShotCancel(void) {
    [gJBSLongShot teardown];
    gJBSLongShot = nil;
}

BOOL JBSQuickLongShotActive(void) {
    return gJBSLongShot != nil;
}
