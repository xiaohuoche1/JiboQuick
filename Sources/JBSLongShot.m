/* 长截图（滚动截屏）—— 录屏取帧版
 *
 * 取图通道从"定时抓单张"改成"实时录屏取帧"：
 *   - 抓单张那套走 SSScreenCapturer，真机上经常取不到画面（日志里就是
 *     "首帧取不到画面"），而且间隔 0.5 秒，滑快一点中间就断。
 *   - 改成 RPScreenRecorder 的 startCaptureWithHandler，直接吃视频 CMSampleBuffer，
 *     帧连续、不落文件、不用再解码，顺带还能拿帧间差异判断"屏幕停没停"。
 *
 * 流程：
 *   点「长截图」→ 顶部 3 秒倒计时 → 自动开始采集（横幅立刻隐藏，不能进画面）
 *   → 用户自己往上滑 → 检测到屏幕静止 2 秒 → 自动停止采集
 *   → 把这一路帧按重叠拼接 → 存相册。
 */
#import "JBSQuick.h"
#import "JBSQuickController.h"
#import "JBScreenRecorder.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ReplayKit/ReplayKit.h>
#import <IOSurface/IOSurfaceRef.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

extern void JBSToastShow(NSString *text);

#define JBSLS_OutWidth      900       /* 输出宽度（px） */
#define JBSLS_MaxHeight     12000     /* 天花板：约 4~5 屏 */
#define JBSLS_ThumbWidth    120       /* 判定/匹配用的灰度缩略宽度 */
#define JBSLS_MinOverlap    8
#define JBSLS_MaxFrames     60
#define JBSLS_Countdown     3
#define JBSLS_StillSeconds  2.0       /* 屏幕停多久算结束 */
#define JBSLS_MoveDiff      0.8       /* 帧差超过它算"在动" */
#define JBSLS_CandidateGap  0.14      /* 最多约 7 帧/秒进拼接 */
#define JBSLS_MaxSeconds    45.0
#define JBSLS_ThumbGap      0.05      /* 缩略判定最多 20 帧/秒 */

#pragma mark - 帧工具

/* CVPixelBuffer -> 从上到下的灰度缩略图（只读采样，不做任何图像转换） */
static NSData *JBSLSThumbFromPixelBuffer(CVPixelBufferRef pb) {
    if (!pb) return nil;
    if (CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_32BGRA) return nil;
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    const uint8_t *base = CVPixelBufferGetBaseAddress(pb);
    NSData *out = nil;
    if (base && w > 8 && h > 8) {
        NSInteger tw = JBSLS_ThumbWidth;
        NSInteger th = MAX(1, (NSInteger)(h * tw / w));
        uint8_t *buf = malloc((size_t)(tw * th));
        if (buf) {
            for (NSInteger y = 0; y < th; y++) {
                size_t sy = (size_t)((double)y * h / th);
                const uint8_t *row = base + sy * stride;
                uint8_t *dst = buf + y * tw;
                for (NSInteger x = 0; x < tw; x++) {
                    size_t sx = (size_t)((double)x * w / tw);
                    const uint8_t *p = row + sx * 4;      /* B G R A */
                    dst[x] = (uint8_t)((p[2] * 77 + p[1] * 151 + p[0] * 28) >> 8);
                }
            }
            out = [NSData dataWithBytes:buf length:(NSUInteger)(tw * th)];
            free(buf);
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    return out;
}

static NSData *JBSLSThumbFromCGImage(CGImageRef cg) {
    if (!cg) return nil;
    NSInteger tw = JBSLS_ThumbWidth;
    NSInteger sh = (NSInteger)CGImageGetHeight(cg), sw = (NSInteger)CGImageGetWidth(cg);
    if (sw < 16 || sh < 16) return nil;
    NSInteger th = MAX(1, (NSInteger)lround((CGFloat)sh * tw / (CGFloat)sw));
    uint8_t *buf = calloc((size_t)(tw * th), 1);
    if (!buf) return nil;
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)tw, (size_t)th, 8, (size_t)tw,
                                             gray, kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!ctx) { free(buf); return nil; }
    CGContextTranslateCTM(ctx, 0, th);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextDrawImage(ctx, CGRectMake(0, 0, tw, th), cg);
    CGContextRelease(ctx);
    NSData *d = [NSData dataWithBytes:buf length:(NSUInteger)(tw * th)];
    free(buf);
    return d;
}

static double JBSLSThumbDiff(NSData *a, NSData *b) {
    if (!a.length || a.length != b.length) return 255.0;
    const uint8_t *pa = a.bytes, *pb = b.bytes;
    NSUInteger n = a.length;
    uint64_t sum = 0;
    for (NSUInteger i = 0; i < n; i++) {
        int d = (int)pa[i] - (int)pb[i];
        sum += (uint64_t)(d < 0 ? -d : d);
    }
    return (double)sum / (double)n;
}

/* 每行 16 点指纹 */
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

static NSInteger JBSLSFindOverlap(NSMutableData *acc, NSMutableData *fresh) {
    NSInteger accRows = (NSInteger)(acc.length / sizeof(uint64_t));
    NSInteger freshRows = (NSInteger)(fresh.length / sizeof(uint64_t));
    if (accRows < JBSLS_MinOverlap || freshRows < JBSLS_MinOverlap) return 0;
    const uint64_t *a = acc.bytes;
    const uint64_t *b = fresh.bytes;
    NSInteger maxK = MIN(accRows, freshRows);
    if (maxK < JBSLS_MinOverlap) return 0;
    NSInteger bestK = 0;
    double bestScore = 0.0;
    for (NSInteger k = maxK; k >= JBSLS_MinOverlap; k--) {
        NSInteger match = 0;
        NSInteger aFrom = accRows - k;
        for (NSInteger i = 0; i < k; i++) {
            if (a[aFrom + i] == b[i]) match++;
        }
        double score = (double)match / (double)k;
        if (score > bestScore) { bestScore = score; bestK = k; }
        if (score >= 0.97) break;
    }
    if (bestScore < 0.55) return 0;
    return bestK;
}

/* CVPixelBuffer -> CGImage：整块像素拷贝一份再建图。
 * 这里以前走 CIContext createCGImage，真机上采集刚起来一秒 SpringBoard 就整个重启
 * （日志：采集已开始 → 季伯快捷载入），原因是 SpringBoard 里初始化 Metal 上下文
 * 会把进程带下去。改成纯 CPU 的 memcpy + CGDataProvider，不碰 GPU。 */
static CGImageRef JBSCopyCGImageFromPixelBuffer(CVPixelBufferRef pb) {
    if (!pb) return NULL;
    if (CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_32BGRA) return NULL;
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    const uint8_t *base = CVPixelBufferGetBaseAddress(pb);
    CGImageRef img = NULL;
    if (base && w > 15 && h > 15) {
        size_t len = stride * h;
        NSMutableData *d = [NSMutableData dataWithLength:len];
        if (d.length == len) {
            memcpy(d.mutableBytes, base, len);
            CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
            if (prov) {
                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                img = CGImageCreate(w, h, 8, 32, stride, cs,
                                    kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
                                    prov, NULL, false, kCGRenderingIntentDefault);
                CGColorSpaceRelease(cs);
                CGDataProviderRelease(prov);
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    return img;
}

/* 抓屏：CARenderServerRenderDisplay。
 *
 * 1.3.68 之前的调用缺了签名里最后两个 int（x, y），也没拿真正的 server port：
 *   void CARenderServerRenderDisplay(mach_port_t server, CFStringRef name,
 *                                    IOSurfaceRef surface, int x, int y);
 * 参数错位时它照样返回，但 surface 里什么都没有 —— 表现就是"抓屏不报错、
 * 拼出来 0 px"。这里按真实签名补齐，并把每一环的结果打出来，
 * 下次看日志就能确定卡在哪一环，不用再猜。
 *
 * 它不经过 ReplayKit 的取证服务，也不依赖 entitlement，是 SpringBoard 里
 * 唯一还能拿到"前台 App 合成画面"的同步取图口。 */
static void *JBSCARenderFn(void) {
    static void *fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = dlsym(RTLD_DEFAULT, "CARenderServerRenderDisplay");
        if (!fn) {
            JBSQuickLog(@"长截图：找不到 CARenderServerRenderDisplay");
            return NULL;
        }
    }
    return fn;
}

static uint32_t JBSCARenderPort(void) {
    static uint32_t port = 0;
    static BOOL tried = NO;
    if (tried) return port;
    tried = YES;
    void *pf = dlsym(RTLD_DEFAULT, "CARenderServerGetServerPort");
    if (pf) {
        port = ((uint32_t (*)(void *))pf)(NULL);
    }
    return port;
}

/* 采样平均亮度，用来识别"取到一张全黑图"——全黑说明这一帧是空的，
 * 不能当有效帧拼进去，否则用户拿到的长图开头就是一条黑边。 */
static int JBSCImageMeanLuma(CGImageRef img) {
    if (!img) return -1;
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (w < 8 || h < 8) return -1;
    uint8_t buf[16 * 16];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(buf, 16, 16, 8, 16, gray, kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!ctx) return -1;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 16, 16), img);
    CGContextRelease(ctx);
    int sum = 0;
    for (int i = 0; i < 256; i++) sum += buf[i];
    return sum / 256;
}

static CGImageRef JBSCARenderScreen(void) {
    void *renderFn = JBSCARenderFn();
    if (!renderFn) return NULL;
    CGSize pt = UIScreen.mainScreen.bounds.size;
    CGFloat scale = UIScreen.mainScreen.scale > 0 ? UIScreen.mainScreen.scale : 3.0;
    size_t w = (size_t)lround(pt.width * scale);
    size_t h = (size_t)lround(pt.height * scale);
    if (w < 16 || h < 16) {
        JBSQuickLog(@"长截图：抓屏拿不到屏幕尺寸（%.0fx%.0f pt @%.1fx）", pt.width, pt.height, scale);
        return NULL;
    }
    NSDictionary *attrs = @{(__bridge NSString *)kIOSurfaceWidth: @(w),
                            (__bridge NSString *)kIOSurfaceHeight: @(h),
                            (__bridge NSString *)kIOSurfaceBytesPerElement: @4,
                            (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241)};
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)attrs);
    if (!surf) {
        JBSQuickLog(@"长截图：抓屏 IOSurface 建不起来");
        return NULL;
    }
    uint32_t port = JBSCARenderPort();
    ((void (*)(uint32_t, CFStringRef, IOSurfaceRef, int, int))renderFn)(
        port, CFSTR("LCD"), surf, 0, 0);

    size_t sw = IOSurfaceGetWidth(surf), sh = IOSurfaceGetHeight(surf);
    size_t stride = IOSurfaceGetBytesPerRow(surf);
    CGImageRef img = NULL;
    IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL);
    void *base = IOSurfaceGetBaseAddress(surf);
    if (base && sw >= 16 && sh >= 16 && stride >= sw * 4) {
        size_t len = stride * sh;
        NSMutableData *d = [NSMutableData dataWithLength:len];
        if (d) {
            memcpy(d.mutableBytes, base, len);
            CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
            if (prov) {
                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                img = CGImageCreate(sw, sh, 8, 32, stride, cs,
                                    kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
                                    prov, NULL, false, kCGRenderingIntentDefault);
                CGColorSpaceRelease(cs);
                CGDataProviderRelease(prov);
            }
        }
    } else {
        JBSQuickLog(@"长截图：抓屏 surface 空 base=%d %zux%zu stride=%zu", base != NULL, sw, sh, stride);
    }
    IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surf);

    if (img) {
        static BOOL loggedOnce = NO;
        if (!loggedOnce) {
            loggedOnce = YES;
            JBSQuickLog(@"长截图：抓屏出图 %zux%zu port=%u 亮度=%d",
                        CGImageGetWidth(img), CGImageGetHeight(img), port, JBSCImageMeanLuma(img));
        }
    }
    return img;
}

#pragma mark - 宿主视图

/* 横幅是独立窗口，root view 铺满整屏；不处理触摸穿透的话用户根本滑不动页面 */
@interface JBSLongShotHostView : UIView
@end

@implementation JBSLongShotHostView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
@end

#pragma mark - 会话

@class JBSLongShotSession;
static JBSLongShotSession *gJBSLongShot = nil;

@interface JBSLongShotSession : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UILabel *tipLabel;
@property (nonatomic, strong) NSTimer *ticker;
@property (nonatomic, strong) dispatch_queue_t workQueue;

@property (nonatomic, assign) CGContextRef canvas;
@property (nonatomic, assign) NSInteger canvasHeight;
@property (nonatomic, assign) NSInteger written;
@property (nonatomic, assign) NSInteger frames;
@property (nonatomic, assign) NSInteger topInsetPx;     /* 每帧顶部砍掉的输出像素高 */
@property (nonatomic, strong) NSMutableData *sig;
@property (nonatomic, assign) NSInteger sigRows;

@property (nonatomic, strong) NSData *lastThumb;
@property (nonatomic, assign) NSTimeInterval lastThumbAt;
@property (nonatomic, assign) BOOL moved;
@property (nonatomic, assign) BOOL capturing;
@property (nonatomic, assign) BOOL finishing;
@property (nonatomic, assign) NSTimeInterval beganAt;
@property (nonatomic, assign) NSTimeInterval lastMoveAt;
@property (nonatomic, assign) NSTimeInterval lastCandidateAt;
@property (nonatomic, assign) BOOL busyAppend;
@property (nonatomic, assign) NSInteger countdownLeft;
@property (nonatomic, assign) BOOL polling;          /* 已回退到逐帧抓屏 */
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) NSInteger pollMisses;   /* 抓屏连续落空次数 */
@property (nonatomic, assign) BOOL sysShotMode;       /* 已切到系统截图兜底 */
@property (nonatomic, assign) NSTimeInterval sysShotAskedAt;
@property (nonatomic, strong) NSMutableArray<NSString *> *sysShotFiles;
@property (nonatomic, assign) NSInteger sysShotMisses;
@end

@implementation JBSLongShotSession

- (void)dealloc {
    [_ticker invalidate];
    if (_canvas) CGContextRelease(_canvas);
}

#pragma mark 启动

- (void)start {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (screen.width < 1 || screen.height < 1) return;

    self.workQueue = dispatch_queue_create("com.jiboteng.quick.longshot", DISPATCH_QUEUE_SERIAL);
    self.canvasHeight = JBSLS_MaxHeight;
    self.written = 0;
    self.frames = 0;
    self.sigRows = 0;
    self.countdownLeft = JBSLS_Countdown;

    CGFloat pxPerPt = (CGFloat)JBSLS_OutWidth / screen.width;
    CGFloat statusPt = MAX(44.0, (CGFloat)CGRectGetHeight(
        UIApplication.sharedApplication.statusBarFrame));
    self.topInsetPx = (NSInteger)lround(statusPt * pxPerPt);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    self.canvas = CGBitmapContextCreate(NULL, JBSLS_OutWidth, (size_t)self.canvasHeight, 8,
                                        (size_t)JBSLS_OutWidth * 4, cs,
                                        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!self.canvas) {
        JBSQuickLog(@"长截图：累积画布建不起来");
        [self teardown];
        return;
    }

    [self buildBar];
    [self tickCountdown];
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(tickCountdown)
                                                 userInfo:nil
                                                  repeats:YES];
    JBSQuickLog(@"长截图：倒计时 %d 秒后开始采集", JBSLS_Countdown);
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
    w.windowLevel = UIWindowLevelAlert - 10.0;
    w.backgroundColor = UIColor.clearColor;
    UIViewController *root = [UIViewController new];
    JBSLongShotHostView *host = [[JBSLongShotHostView alloc]
                                 initWithFrame:UIScreen.mainScreen.bounds];
    host.backgroundColor = UIColor.clearColor;
    root.view = host;
    w.rootViewController = root;

    CGFloat sw = UIScreen.mainScreen.bounds.size.width;
    /* 横幅压在状态栏上（y=0，高 50）：拼接时每帧顶部 59pt 都裁掉，
     * 所以既能让用户看到进度，又不会被拼进长图。 */
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sw, 50)];
    bar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    bar.layer.cornerRadius = 0;
    bar.layer.masksToBounds = YES;

    UILabel *big = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, 50, 50)];
    big.textColor = [UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0];
    big.font = [UIFont monospacedDigitSystemFontOfSize:26 weight:UIFontWeightBold];
    big.textAlignment = NSTextAlignmentCenter;
    [bar addSubview:big];

    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(66, 0, bar.bounds.size.width - 190, 50)];
    tip.textColor = UIColor.whiteColor;
    tip.numberOfLines = 2;
    tip.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    [bar addSubview:tip];

    UIButton *doneBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    doneBtn.frame = CGRectMake(bar.bounds.size.width - 118, 0, 56, 50);
    [doneBtn setTitle:@"完成" forState:UIControlStateNormal];
    doneBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [doneBtn setTitleColor:[UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0]
                  forState:UIControlStateNormal];
    [doneBtn addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:doneBtn];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(bar.bounds.size.width - 58, 0, 54, 50);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:13];
    [cancel setTitleColor:[UIColor colorWithWhite:0.72 alpha:1.0] forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:cancel];

    [host addSubview:bar];
    bar.alpha = 1.0;
    w.hidden = NO;

    self.window = w;
    self.bar = bar;
    self.countLabel = big;
    self.tipLabel = tip;
}

- (void)tickCountdown {
    if (self.finishing) return;
    if (self.countdownLeft <= 0) {
        [self beginCapture];
        return;
    }
    self.countLabel.text = [NSString stringWithFormat:@"%ld", (long)self.countdownLeft];
    self.tipLabel.text = @"长截图准备中\n向上滑页面，停 2 秒自动结束";
    self.countdownLeft -= 1;
    if (self.countdownLeft <= 0) [self beginCapture];
}

#pragma mark 采集

- (void)beginCapture {
    [self.ticker invalidate];
    self.ticker = nil;
    if (self.finishing) return;

    JBScreenRecorder *rec = JBScreenRecorder.shared;
    if (rec.isRecording) {
        /* 用户自己开着系统录屏时先把那条停了，两套采集同时开会互相抢 */
        JBSQuickLog(@"长截图：系统正在录屏，先停掉再用采集通道");
        [rec stopSystemRecordingWithHandler:^(NSURL *url, NSError *e) {}];
        [rec stopCaptureWithHandler:^(NSError *e) {}];
    }
    self.capturing = YES;
    self.beganAt = [NSDate.date timeIntervalSince1970];
    self.lastMoveAt = self.beganAt;
    self.lastCandidateAt = 0;
    self.lastThumbAt = 0;
    self.moved = NO;
    self.lastThumb = nil;

    /* 横幅留在状态栏那一格里：拼接时每帧顶部 59pt 整块裁掉，
     * 所以它不会进长图，但用户能一直看到进度、随时点「完成」。 */
    self.countLabel.text = @"●";
    self.tipLabel.text = @"录屏中 · 向上滑页面\n停 2 秒自动结束";
    JBSHapticImpact(1);

    __weak typeof(self) weakSelf = self;
    [rec startCaptureWithHandler:^(CMSampleBufferRef buffer, RPSampleBufferType type, BOOL *stop) {
        if (type != RPSampleBufferTypeVideo) return;
        [weakSelf handleSampleBuffer:buffer];
    }];
    /* 帧回调一旦断流（采集没起来、被系统打断），静止判断就永远等不到下一帧，
     * 所以主线程再挂一个 0.5 秒的兜底检查 */
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                   target:self
                                                 selector:@selector(watchdog)
                                                 userInfo:nil
                                                  repeats:YES];
    JBSQuickLog(@"长截图：采集已请求开始");
}

- (void)handleSampleBuffer:(CMSampleBufferRef)sample {
    @try {
    if (self.finishing || !self.capturing) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;

    /* 帧差判定最高 20 帧/秒，60fps 全算没必要 */
    if (now - self.lastThumbAt >= JBSLS_ThumbGap) {
        self.lastThumbAt = now;
        CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(sample);
        NSData *thumb = JBSLSThumbFromPixelBuffer(pb);
        if (thumb) {
            if (self.lastThumb) {
                double d = JBSLSThumbDiff(self.lastThumb, thumb);
                if (d > JBSLS_MoveDiff) {
                    self.moved = YES;
                    self.lastMoveAt = now;
                }
            }
            self.lastThumb = thumb;
        }
    }

    if (self.moved && now - self.lastMoveAt >= JBSLS_StillSeconds) {
        JBSQuickLog(@"长截图：屏静止 %.1fs，收尾", now - self.lastMoveAt);
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
        return;
    }
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：超过 %.0fs，收尾", JBSLS_MaxSeconds);
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
        return;
    }

    BOOL first = (self.written == 0 && self.frames == 0);
    if (!first) {
        if (!self.moved) return;                                  /* 还没开始滑，不存帧 */
        if (now - self.lastCandidateAt < JBSLS_CandidateGap) return;
    }
    if (self.busyAppend) return;
    self.lastCandidateAt = now;
    self.busyAppend = YES;

    /* 像素必须在回调内拷完：CMSampleBuffer 一出回调就回收，
     * 把它的 CVPixelBuffer 带到别的队列上用，指针悬空就是秒崩。 */
    CGImageRef cg = JBSCopyCGImageFromPixelBuffer(CMSampleBufferGetImageBuffer(sample));
    if (!cg) { self.busyAppend = NO; return; }
    dispatch_async(self.workQueue, ^{
        @autoreleasepool {
            [self appendCGImage:cg];
            CGImageRelease(cg);
            self.busyAppend = NO;
        }
    });
    } @catch (id e) {
        JBSQuickLog(@"长截图：帧处理抛异常 %@", e);
        self.busyAppend = NO;
    }
}

- (void)watchdog {
    if (self.finishing || !self.capturing) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (!self.polling && self.frames == 0 && now - self.beganAt > 1.8) {
        JBSQuickLog(@"长截图：录屏 1.8 秒没来帧，改用逐帧抓屏");
        [self startPollingFallback];
        return;
    }
    if (self.moved && now - self.lastMoveAt >= JBSLS_StillSeconds) {
        JBSQuickLog(@"长截图：兜底判定屏已静止，收尾");
        [self finish];
        return;
    }
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：兜底超时，收尾");
        [self finish];
    }
}

#pragma mark 拼接

/* 只吃"砍掉顶部状态栏之后"的那一段，签名与绘制在同一坐标系 */
- (void)appendCGImage:(CGImageRef)cg {
    if (self.finishing || !self.canvas || !cg) {
        JBSQuickLog(@"长截图：丢帧 收尾中=%d 画布=%d 图=%d",
                    self.finishing, self.canvas != NULL, cg != NULL);
        return;
    }
    size_t sw = CGImageGetWidth(cg), sh = CGImageGetHeight(cg);
    if (sw < 16 || sh < 16) {
        JBSQuickLog(@"长截图：丢帧 尺寸太小 %zux%zu", sw, sh);
        return;
    }

    /* topInsetPx 是输出像素高，换算回源图像素 */
    NSInteger srcTop = (NSInteger)lround((CGFloat)self.topInsetPx * (CGFloat)sw / JBSLS_OutWidth);
    if (srcTop < 0) srcTop = 0;
    if (srcTop > (NSInteger)sh - 16) srcTop = (NSInteger)sh - 16;
    CGRect cropRect = CGRectMake(0, (CGFloat)srcTop, (CGFloat)sw, (CGFloat)((NSInteger)sh - srcTop));
    CGImageRef body = CGImageCreateWithImageInRect(cg, cropRect);
    CGImageRef use = body ? body : CGImageRetain(cg);

    NSInteger bodyW = (NSInteger)CGImageGetWidth(use);
    NSInteger bodyH = (NSInteger)CGImageGetHeight(use);
    if (bodyW < 16 || bodyH < 16) {
        if (body) CGImageRelease(body);
        CGImageRelease(use);
        return;
    }
    NSInteger outH = (NSInteger)lround((CGFloat)bodyH * JBSLS_OutWidth / (CGFloat)bodyW);

    /* 缩略 + 指纹 */
    NSInteger tw = JBSLS_ThumbWidth;
    NSInteger th = MAX(1, (NSInteger)lround((CGFloat)bodyH * tw / (CGFloat)bodyW));
    uint8_t *buf = calloc((size_t)(tw * th), 1);
    if (!buf) { if (body) CGImageRelease(body); CGImageRelease(use); return; }
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef tctx = CGBitmapContextCreate(buf, (size_t)tw, (size_t)th, 8, (size_t)tw,
                                              gray, kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!tctx) { free(buf); if (body) CGImageRelease(body); CGImageRelease(use); return; }
    CGContextTranslateCTM(tctx, 0, th);
    CGContextScaleCTM(tctx, 1.0, -1.0);
    CGContextDrawImage(tctx, CGRectMake(0, 0, tw, th), use);
    CGContextRelease(tctx);
    NSData *thumb = [NSData dataWithBytes:buf length:(NSUInteger)(tw * th)];
    free(buf);
    NSMutableData *fresh = JBSLSSignatures(thumb, th, tw);

    NSInteger overlapRows = 0;
    if (self.sigRows > 0 && fresh.length) overlapRows = JBSLSFindOverlap(self.sig, fresh);
    NSInteger skipPx = (NSInteger)lround((CGFloat)overlapRows * (CGFloat)outH / (CGFloat)th);
    if (skipPx > outH) skipPx = outH;
    NSInteger takePx = outH - skipPx;

    if (self.written > 0 && takePx < 12) {
        JBSQuickLog(@"长截图：这帧全是重叠，跳过（重叠 %ld 行）", (long)overlapRows);
        if (body) CGImageRelease(body);
        CGImageRelease(use);
        return;
    }
    if (self.written + takePx > self.canvasHeight) {
        JBSQuickLog(@"长截图：到高度上限，后续帧不再接");
        if (body) CGImageRelease(body);
        CGImageRelease(use);
        return;
    }

    CGRect dst = CGRectMake(0, self.written, JBSLS_OutWidth, takePx);
    if (skipPx > 0) {
        CGFloat srcPerOut = (CGFloat)bodyH / (CGFloat)outH;
        CGRect sub = CGRectMake(0, (CGFloat)skipPx * srcPerOut,
                                (CGFloat)bodyW, (CGFloat)takePx * srcPerOut);
        CGImageRef piece = CGImageCreateWithImageInRect(use, sub);
        if (piece) {
            CGContextDrawImage(self.canvas, dst, piece);
            CGImageRelease(piece);
        } else {
            CGContextDrawImage(self.canvas, dst, use);
        }
    } else {
        CGContextDrawImage(self.canvas, dst, use);
    }
    self.written += takePx;
    self.frames += 1;

    /* 累积指纹只留尾部 4 屏 */
    NSInteger keep = 4 * th;
    if (self.sigRows + th > keep) {
        NSInteger keepBytes = MAX(0, keep - th) * (NSInteger)sizeof(uint64_t);
        NSMutableData *trimmed = [NSMutableData dataWithLength:(NSUInteger)keepBytes];
        if (trimmed.length && self.sig.length >= (NSUInteger)keepBytes) {
            memcpy(trimmed.mutableBytes,
                   (uint8_t *)self.sig.bytes + (self.sig.length - (NSUInteger)keepBytes),
                   (NSUInteger)keepBytes);
        }
        self.sig = trimmed;
        self.sigRows = (NSInteger)(trimmed.length / sizeof(uint64_t));
    }
    if (!self.sig) self.sig = [NSMutableData data];
    if (fresh.length) [self.sig appendData:fresh];
    self.sigRows += th;

    if (body) CGImageRelease(body);
    CGImageRelease(use);
    JBSQuickLog(@"长截图：第 %ld 帧 重叠 %ld 行 新增 %ld px 累计 %ld px",
                (long)self.frames, (long)overlapRows, (long)takePx, (long)self.written);
}

#pragma mark 抓屏回退

- (void)startPollingFallback {
    if (self.polling || self.finishing) return;
    self.polling = YES;
    [JBScreenRecorder.shared stopCaptureWithHandler:^(NSError *e) {}];
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    self.beganAt = now;
    self.lastMoveAt = now;
    self.lastCandidateAt = 0;
    self.moved = NO;
    self.lastThumb = nil;
    self.bar.hidden = YES;          /* 抓屏抓的是屏幕合成，横幅必须先撤 */
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.30
                                                      target:self
                                                    selector:@selector(pollScreen)
                                                    userInfo:nil
                                                     repeats:YES];
    JBSQuickLog(@"长截图：已切到抓屏模式（0.3 秒一帧）");
}

- (void)pollScreen {
    if (self.finishing || !self.polling) return;
    if (self.busyAppend) return;
    CGImageRef cg = JBSCARenderScreen();
    if (!cg) {
        /* 连续取不到就换"系统截图"那条路（iOS 16 上个别机型渲染服务器不给图） */
        self.pollMisses += 1;
        if (self.pollMisses % 5 == 1) {
            JBSQuickLog(@"长截图：抓屏取不到画面（第 %ld 次）", (long)self.pollMisses);
        }
        if (self.pollMisses >= 5) [self startSystemShotFallback];
        return;
    }
    self.pollMisses = 0;
    /* 全黑图不算画面：渲染服务器还没画出内容时就是一张黑图 */
    int luma = JBSCImageMeanLuma(cg);
    if (luma >= 0 && luma < 3) {
        CGImageRelease(cg);
        self.pollMisses += 1;
        if (self.pollMisses >= 5) [self startSystemShotFallback];
        return;
    }
    NSData *thumb = JBSLSThumbFromCGImage(cg);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (thumb) {
        if (self.lastThumb) {
            double d = JBSLSThumbDiff(self.lastThumb, thumb);
            if (d > JBSLS_MoveDiff) {
                self.moved = YES;
                self.lastMoveAt = now;
            }
        }
        self.lastThumb = thumb;
    }

    BOOL first = (self.written == 0 && self.frames == 0);
    if (first || (self.moved && now - self.lastCandidateAt >= 0.25)) {
        self.lastCandidateAt = now;
        self.busyAppend = YES;
        dispatch_async(self.workQueue, ^{
            @autoreleasepool {
                [self appendCGImage:cg];
                self.busyAppend = NO;
            }
        });
    }
    CGImageRelease(cg);

    if (self.moved && now - self.lastMoveAt >= JBSLS_StillSeconds) {
        JBSQuickLog(@"长截图：屏静止 %.1fs（抓屏模式），收尾", now - self.lastMoveAt);
        [self finish];
        return;
    }
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：抓屏模式超过 %.0f 秒，收尾", JBSLS_MaxSeconds);
        [self finish];
    }
}

#pragma mark 系统截图兜底

/* 渲染服务器和 ReplayKit 都不给图时的最后一条路：
 * 让系统自己截屏（Swift 键+电源那条完全一样的路径，必然能截到前台 App），
 * 再从 DCIM 里把刚生成的那张读出来。截完就删，不在相册里留垃圾。
 * 间隔 0.6 秒，比抓屏慢，但"一定能出图"比"快但空"重要。 */
void JBSQuickTriggerSystemShot(void) {
    Class cls = objc_getClass("SBScreenShotter");
    if (cls) {
        id inst = nil;
        SEL shared = NSSelectorFromString(@"sharedInstance");
        if ([(id)cls respondsToSelector:shared]) {
            inst = ((id (*)(id, SEL))objc_msgSend)((id)cls, shared);
        }
        for (NSString *name in @[@"saveScreenshot:", @"takeScreenshot:"]) {
            SEL sel = NSSelectorFromString(name);
            if (!inst || ![inst respondsToSelector:sel]) continue;
            @try {
                if ([name hasSuffix:@":"]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(inst, sel, YES);
                } else {
                    ((void (*)(id, SEL))objc_msgSend)(inst, sel);
                }
                return;
            } @catch (__unused id e) { }
        }
    }
    Class sc = objc_getClass("SSScreenCapturer");
    if (!sc) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        sc = objc_getClass("SSScreenCapturer");
    }
    SEL take = NSSelectorFromString(@"takeScreenshot");
    if (sc && [(id)sc respondsToSelector:take]) {
        @try { ((void (*)(id, SEL))objc_msgSend)((id)sc, take); } @catch (__unused id e) { }
    }
}

/* DCIM 里 since 之后新出现的截图（按文件名取最大，IMG_ 序号是递增的） */
static NSString *JBSLSNewestShotSince(NSTimeInterval since) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = @"/var/mobile/Media/DCIM";
    NSArray<NSString *> *subs = [fm contentsOfDirectoryAtPath:root error:NULL];
    NSString *best = nil;
    for (NSString *sub in subs) {
        NSString *dir = [root stringByAppendingPathComponent:sub];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
        NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *f in files) {
            NSString *low = f.lowercaseString;
            if (!([low hasSuffix:@".png"] || [low hasSuffix:@".jpg"] ||
                  [low hasSuffix:@".jpeg"] || [low hasSuffix:@".heic"])) continue;
            NSString *p = [dir stringByAppendingPathComponent:f];
            NSDictionary *at = [fm attributesOfItemAtPath:p error:NULL];
            NSTimeInterval t = [at[NSFileModificationDate] timeIntervalSince1970];
            if (t < since) continue;
            if (!best || [p compare:best] == NSOrderedDescending) best = p;
        }
    }
    return best;
}

- (void)startSystemShotFallback {
    if (self.finishing || self.sysShotMode) return;
    self.sysShotMode = YES;
    JBSQuickLog(@"长截图：渲染服务器不给图，改用系统截图通道（0.6 秒一张）");
    self.bar.hidden = YES;
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.6
                                                      target:self
                                                    selector:@selector(pollSystemShot)
                                                    userInfo:nil
                                                     repeats:YES];
    if (!self.sysShotFiles) self.sysShotFiles = [NSMutableArray array];
    self.sysShotAskedAt = NSDate.date.timeIntervalSince1970 - 1.0;
    JBSQuickTriggerSystemShot();
}

- (void)pollSystemShot {
    if (self.finishing || !self.polling) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：系统截图模式超过 %.0f 秒，收尾", JBSLS_MaxSeconds);
        [self finish];
        return;
    }
    /* 上一轮触发的图落地了就读进来 */
    NSString *path = JBSLSNewestShotSince(self.sysShotAskedAt);
    if (path) {
        self.sysShotAskedAt = now;
        [self.sysShotFiles addObject:path];
        UIImage *img = [UIImage imageWithContentsOfFile:path];
        CGImageRef cg = img.CGImage ? CGImageRetain(img.CGImage) : NULL;
        if (cg && !self.busyAppend) {
            NSData *thumb = JBSLSThumbFromCGImage(cg);
            if (thumb) {
                if (self.lastThumb) {
                    double d = JBSLSThumbDiff(self.lastThumb, thumb);
                    if (d > JBSLS_MoveDiff) {
                        self.moved = YES;
                        self.lastMoveAt = now;
                    }
                }
                self.lastThumb = thumb;
            }
            BOOL first = (self.written == 0 && self.frames == 0);
            if (first || (self.moved && now - self.lastCandidateAt >= 0.25)) {
                self.lastCandidateAt = now;
                self.busyAppend = YES;
                dispatch_async(self.workQueue, ^{
                    @autoreleasepool {
                        [self appendCGImage:cg];
                        self.busyAppend = NO;
                    }
                });
            }
        }
        if (cg) CGImageRelease(cg);
    }
    if (path) {
        self.sysShotMisses = 0;
    } else {
        self.sysShotMisses += 1;
        if (self.sysShotMisses == 6) {
            JBSQuickLog(@"长截图：系统截图也没生成新图，检查相册权限/截图服务");
        }
    }
    JBSQuickTriggerSystemShot();

    if (self.moved && now - self.lastMoveAt >= JBSLS_StillSeconds) {
        JBSQuickLog(@"长截图：屏静止 %.1fs（系统截图模式），收尾", now - self.lastMoveAt);
        [self finish];
    }
}

/* 我们自己截的那些，收尾时从相册里删掉 */
- (void)cleanupSystemShots {
    for (NSString *p in self.sysShotFiles) {
        [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
    }
    [self.sysShotFiles removeAllObjects];
}

#pragma mark 收尾

- (void)doneTapped {
    JBSQuickLog(@"长截图：用户点完成");
    [self finish];
}

- (void)cancelTapped {
    JBSQuickLog(@"长截图：用户取消");
    self.finishing = YES;
    if (self.capturing) {
        self.capturing = NO;
        [JBScreenRecorder.shared stopCaptureWithHandler:^(NSError *e) {}];
    }
    [self teardown];
    JBSToastShow(@"长截图已取消");
}

- (void)finish {
    if (self.finishing) return;
    self.finishing = YES;
    [self.ticker invalidate];
    self.ticker = nil;
    if (self.capturing) {
        self.capturing = NO;
        [JBScreenRecorder.shared stopCaptureWithHandler:^(NSError *e) {}];
    }

    /* 等拼接队列把手上那帧画完，再从画布取图 */
    __block UIImage *out = nil;
    __block NSInteger written = 0;
    __block NSInteger frames = 0;
    dispatch_sync(self.workQueue, ^{
        written = self.written;
        frames = self.frames;
        if (written < 40 || !self.canvas) return;
        CGImageRef full = CGBitmapContextCreateImage(self.canvas);
        if (!full) return;
        CGRect crop = CGRectMake(0, self.canvasHeight - written, JBSLS_OutWidth, written);
        CGImageRef part = CGImageCreateWithImageInRect(full, crop);
        if (part) {
            out = [UIImage imageWithCGImage:part scale:1.0 orientation:UIImageOrientationUp];
            CGImageRelease(part);
        }
        CGImageRelease(full);
    });
    [self cleanupSystemShots];
    [self cleanupSystemShots];
    [self teardown];

    if (!out) {
        JBSQuickLog(@"长截图：没拼出内容（%ld px）", (long)written);
        JBSToastShow(@"长截图没拼出内容，再试一次");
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
        JBSQuickLog(@"长截图：保存 %@（%ld 帧）写入=%d", path, (long)frames, wrote);
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSToastShow(@"长截图已保存到相册");
        });
    });
}

- (void)teardown {
    [self.ticker invalidate];
    self.ticker = nil;
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.polling = NO;
    self.window.hidden = YES;
    self.window = nil;
    self.bar = nil;
    self.countLabel = nil;
    self.tipLabel = nil;
    if (self.canvas) { CGContextRelease(self.canvas); self.canvas = NULL; }
    self.sig = nil;
    self.sigRows = 0;
    self.written = 0;
    self.frames = 0;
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
