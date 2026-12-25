/* JBSLongShotV2.m — 长截图（JiboLongShot 算法层 + 季伯快捷入口）
 *
 * 算法层来自用户写的 JiboLongShot 1.0.0（Sources/ls 下的纯 C 文件，离线 162 项测试通过），
 * 这里只负责三件事：
 *   1. 出横幅、倒计时、完成/取消
 *   2. 抓屏取帧（CARenderServerRenderDisplay → RGBA）喂给 JLSQueue
 *   3. 结束帧编码 PNG、存相册、弹提醒
 *
 * 为什么抓屏而不是 ReplayKit：真机实测 SpringBoard 里 startCapture 能"成功"
 * 但永远 0 帧（1.8 秒 watchdog 必切），抓屏才是唯一实际能出图的通道。
 * ReplayKit 只在开录时探一次记日志，不往队列送帧，避免两条通道互相覆盖。
 */

#import "JBSQuick.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurfaceRef.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#include <math.h>
#include <stdlib.h>
void JBSToastShow(NSString *text);

/* 采集钩子：JLSStitchCore.c（C 文件）里 extern 调用 */
extern void JLSHostCaptureStart(void);
extern void JLSHostCaptureStop(void);

#include "JLSStitchCore.h"
#include "JLSQueue.h"
#include "JLSFrame.h"
#include "JLSConfig.h"

double JLSMonotonic(void) {
    return (double)CFAbsoluteTimeGetCurrent() - kCFAbsoluteTimeIntervalSince1970;
}

#pragma mark 抓屏（CARenderServerRenderDisplay，5 参数）

static void *JBLS2RenderFn(void) {
    static void *fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = dlsym(RTLD_DEFAULT, "CARenderServerRenderDisplay");
        if (!fn) JBSQuickLog(@"长截图2：找不到 CARenderServerRenderDisplay");
    }
    return fn;
}

static uint32_t JBLS2RenderPort(void) {
    static uint32_t port = 0;
    if (port) return port;
    void *pf = dlsym(RTLD_DEFAULT, "CARenderServerGetServerPort");
    if (pf) port = ((uint32_t (*)(void *))pf)(NULL);
    return port;
}

static CGImageRef JBLS2GrabScreen(void) {
    void *renderFn = JBLS2RenderFn();
    if (!renderFn) return NULL;
    CGSize pt = UIScreen.mainScreen.bounds.size;
    CGFloat scale = UIScreen.mainScreen.scale > 0 ? UIScreen.mainScreen.scale : 3.0;
    size_t w = (size_t)lround(pt.width * scale);
    size_t h = (size_t)lround(pt.height * scale);
    if (w < 16 || h < 16) return NULL;

    NSDictionary *attrs = @{(__bridge NSString *)kIOSurfaceWidth: @(w),
                            (__bridge NSString *)kIOSurfaceHeight: @(h),
                            (__bridge NSString *)kIOSurfaceBytesPerElement: @4,
                            (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241)};
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)attrs);
    if (!surf) return NULL;

    ((void (*)(uint32_t, CFStringRef, IOSurfaceRef, int, int))renderFn)(
        JBLS2RenderPort(), CFSTR("LCD"), surf, 0, 0);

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
    }
    IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surf);
    return img;
}

#pragma mark CGImage → JLSRGBA（降采样到 720 宽，行 0 = 图像顶部）

static int JBLS2RGBAFromCGImage(CGImageRef img, JLSRGBA *out) {
    if (!img || !out) return -1;
    size_t w0 = CGImageGetWidth(img), h0 = CGImageGetHeight(img);
    if (w0 < 16 || h0 < 16) return -1;
    int tw = 720;
    int th = (int)lround((double)h0 * (double)tw / (double)w0);
    if (th < 32) return -1;

    uint8_t *buf = (uint8_t *)malloc((size_t)tw * (size_t)th * 4u);
    if (!buf) return -1;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)tw, (size_t)th, 8,
                                             (size_t)tw * 4u, cs,
                                             kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    if (!ctx) {
        free(buf);
        CGColorSpaceRelease(cs);
        return -1;
    }
    /* 翻转 CTM，让内存第 0 行对应图像顶部（否则整张长图会上下颠倒） */
    CGContextTranslateCTM(ctx, 0, (CGFloat)th);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)tw, (CGFloat)th), img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);

    out->px = buf;
    out->w = tw;
    out->h = th;
    out->stride = tw * 4;
    out->t = 0;
    return 0;
}

#pragma mark 会话

@interface JBSLS2Session : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UILabel *tip;
@property (nonatomic, strong) UIButton *doneBtn;
@property (nonatomic, assign) JLSStitchCore *core;
@property (nonatomic, strong) dispatch_queue_t q;
@property (nonatomic, strong) dispatch_source_t timer;
@property (nonatomic, assign) BOOL capturing;
@property (nonatomic, assign) NSInteger pushed;
@property (nonatomic, assign) NSInteger emptyGrab;
@property (nonatomic, assign) BOOL finishing;
@end

static JBSLS2Session *gLS2 = nil;

@implementation JBSLS2Session

- (void)start {
    self.q = dispatch_queue_create("com.jiboteng.quick.longshot2", DISPATCH_QUEUE_SERIAL);
    self.core = (JLSStitchCore *)calloc(1, sizeof(JLSStitchCore));
    if (!self.core) { JBSQuickLog(@"长截图2：core 分配失败"); return; }
    JLSStitchCoreInit(self.core);

    /* 抓屏是 720 宽，帧高按屏比换算；顶部 7.5% 盖住状态栏和横幅，底部 3.5% 盖住 Home 条 */
    CGSize pt = UIScreen.mainScreen.bounds.size;
    int fh = (int)lround(720.0 * pt.height / MAX(pt.width, 1.0));
    JLSStitchCoreSetInsets(self.core, (int)lround(fh * 0.075), (int)lround(fh * 0.035));

    [self buildBar];
    JLSStitchCoreBegin(self.core, JLSMonotonic());
    [self updateTip];

    __weak typeof(self) weakSelf = self;
    self.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.q);
    dispatch_source_set_timer(self.timer,
                              dispatch_time(DISPATCH_TIME_NOW, 0),
                              (uint64_t)(JLS_TICK * NSEC_PER_SEC),
                              (uint64_t)(0.005 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(self.timer, ^{ [weakSelf tick]; });
    dispatch_resume(self.timer);
    JBSQuickLog(@"长截图2：启动（算法层 JiboLongShot 1.0.0，帧源=抓屏 720 宽）");
}

- (void)buildBar {
    UIWindow *w = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.windowLevel = 1000;
    w.backgroundColor = UIColor.clearColor;
    w.rootViewController = [UIViewController new];
    w.hidden = NO;
    self.window = w;

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w.bounds.size.width, 54)];
    bar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.82];
    [w addSubview:bar];

    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(14, 6, w.bounds.size.width - 14 - 78, 42)];
    tip.numberOfLines = 2;
    tip.font = [UIFont systemFontOfSize:12.5];
    tip.textColor = UIColor.whiteColor;
    tip.text = @"长截图准备中";
    [bar addSubview:tip];
    self.tip = tip;

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    done.frame = CGRectMake(w.bounds.size.width - 70, 8, 62, 38);
    [done setTitle:@"完成" forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    [done addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:done];
    self.doneBtn = done;
}

- (void)tick {
    if (self.finishing || !self.core) return;
    double now = JLSMonotonic();

    /* 倒计时结束才取帧：倒计时期间画面是静止的，喂进去只会让静止计时提前起跑 */
    if (JLSStitchCoreCountdown(self.core, now) <= 0) {
        CGImageRef cg = JBLS2GrabScreen();
        if (cg) {
            JLSRGBA f;
            memset(&f, 0, sizeof f);
            if (JBLS2RGBAFromCGImage(cg, &f) == 0) {
                /* PushLatest 接管这块内存，之后不能 free */
                JLSQueuePushLatest(&f);
                self.pushed += 1;
            }
            CGImageRelease(cg);
        } else {
            self.emptyGrab += 1;
            if (self.emptyGrab == 3) JBSQuickLog(@"长截图2：抓屏连续拿不到图");
        }
    }

    int done = JLSStitchCoreTick(self.core, now);
    [self updateTip];
    if (done) [self finishWithCore];
}

- (void)updateTip {
    if (!self.core) return;
    const char *s = JLSStitchCoreStatus(self.core, JLSMonotonic());
    NSString *txt = s ? @(s) : @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.finishing || !self.tip) return;
        self.tip.text = txt.length ? txt : @"长截图准备中";
    });
}

- (void)doneTapped {
    JBSQuickLog(@"长截图2：用户点完成（已推 %ld 帧）", (long)self.pushed);
    /* 走"结算"而不是"取消"：取消会把画布释放掉，等于白滑 */
    if (self.core) JLSStitchCoreStopNow(self.core, JLSMonotonic());
    [self finishWithCore];
}

- (void)finishWithCore {
    if (self.finishing) return;
    self.finishing = YES;
    if (self.timer) { dispatch_source_cancel(self.timer); self.timer = nil; }
    JLSHostCaptureStop();

    JLSStitchCore *c = self.core;
    self.core = NULL;
    gLS2 = nil;

    dispatch_async(dispatch_get_main_queue(), ^{
        self.window.hidden = YES;
        self.window = nil;
        self.tip = nil;
        self.doneBtn = nil;
    });

    if (!c) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        uint8_t *png = NULL;
        size_t len = 0;
        int ok = JLSStitchCoreEncodePNG(c, &png, &len);
        int rows = c->stitcher.rows;
        int w = c->stitcher.w;
        NSString *path = nil;
        BOOL wrote = NO;
        if (ok == 0 && png && len) {
            NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
            [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                     attributes:nil error:NULL];
            NSDateFormatter *f = [NSDateFormatter new];
            f.dateFormat = @"yyyyMMdd-HHmmss";
            path = [dir stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"long-%@.png", [f stringFromDate:NSDate.date]]];
            NSData *data = [NSData dataWithBytes:png length:len];
            wrote = [data writeToFile:path atomically:YES];
            UIImage *img = [UIImage imageWithData:data];
            if (img) UIImageWriteToSavedPhotosAlbum(img, nil, NULL, NULL);
            free(png);
        }
        JBSQuickLog(@"长截图2：收尾 ok=%d 画布=%dx%d 推帧=%ld 写入=%d 路径=%@",
                    ok, w, rows, (long)self.pushed, wrote, path ?: @"(无)");
        int finishedOk = ok == 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSToastShow(finishedOk
                         ? [NSString stringWithFormat:@"长截图已存到相册 · %d×%d", w, rows]
                         : @"没滑够，这张长图太短（只多出几行），再试一次");
        });
        JLSStitchCoreFree(c);
        free(c);
    });
}

@end

/* 宿主采集钩子：算法层倒计时到点后调这里。
 * 抓屏是常开的（tick 里一直在取），这里只记一次状态，不启 ReplayKit —— 
 * SpringBoard 里那条通道实测永远 0 帧，开了只是白等。 */
void JLSHostCaptureStart(void) {
    if (!gLS2) return;
    gLS2.capturing = YES;
    JBSQuickLog(@"长截图2：开录（帧源=抓屏，ReplayKit 在 SpringBoard 里不出帧，不启用）");
}

void JLSHostCaptureStop(void) {
    if (!gLS2) return;
    gLS2.capturing = NO;
}

#pragma mark 对外入口

BOOL JBSQuickLongShotStart(void) {
    if (gLS2) {
        JBSQuickLog(@"长截图2：已经在一个会话里了");
        return YES;
    }
    JBSLS2Session *s = [JBSLS2Session new];
    gLS2 = s;
    [s start];
    if (!s.core) { gLS2 = nil; return NO; }
    return YES;
}

void JBSQuickLongShotCancel(void) {
    if (!gLS2) return;
    [gLS2 finishWithCore];
}

BOOL JBSQuickLongShotActive(void) {
    return gLS2 != nil;
}
