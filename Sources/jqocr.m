/* jqocr —— 取字守护进程
 *
 * 为什么必须有这么一个独立进程：
 *   SpringBoard 这个宿主里 Vision 的 Accurate 档每次都报
 *   "Error computing NN outputs."（1.3.90 起的真机日志反复实锤），
 *   Fast 档能跑但不认汉字。把识别塞进前台 App 也不行：
 *   App 侧被注入的 dylib 起不来应答（剪贴板通道 6 秒无回音），
 *   文件通道又被 App 沙盒挡住。
 *   所以这里用 root LaunchDaemon：不受 App 沙盒限制、不依赖任何前台进程，
 *   只管盯着共享目录里的请求文件，跑完把文字写回去。
 *
 * 协议（目录 /var/mobile/Library/JiboQuick/ocr）：
 *   请求  req-<id>.png     SpringBoard 写完 png 后原子改名成这个
 *   应答  res-<id>.txt     正文是识别到的文字；失败是 "ERR:<原因>"
 * 处理完删掉请求文件。四个方向都用 mkstemp + rename，避免读到半个文件。
 */

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <notify.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const kJQOCRDir = @"/var/mobile/Library/JiboQuick/ocr";

static void JQLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                      [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                     dateStyle:NSDateFormatterNoStyle
                                                     timeStyle:NSDateFormatterMediumStyle],
                      msg];
    NSString *path = [kJQOCRDir stringByAppendingPathComponent:@"daemon.log"];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        return;
    }
    @try {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } @catch (id e) {}
}

/* 统一成 8bit 无 alpha 的 sRGB 位图。带 alpha 的图会让中文模型直接放弃推理。 */
static CGImageRef JQCopyOpaqueImage(CGImageRef src) {
    if (!src) return NULL;
    size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
    if (!w || !h) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrderDefault);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h));
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), src);
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

static NSString *JQTextOnce(CGImageRef cg, NSInteger level, NSArray<NSString *> *langs,
                            NSInteger revision, BOOL cpuOnly, NSString **errOut) {
    NSError *err = nil;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
    if (!handler) { if (errOut) *errOut = @"handler 建不起来"; return nil; }
    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
    if (revision > 0) {
        @try { req.revision = (NSUInteger)revision; } @catch (id e) {}
    }
    @try { req.usesCPUOnly = cpuOnly; } @catch (id e) {}
    req.recognitionLevel = (VNRequestTextRecognitionLevel)level;
    req.usesLanguageCorrection = (level == VNRequestTextRecognitionLevelAccurate);
    if (langs.count) req.recognitionLanguages = langs;
    [handler performRequests:@[req] error:&err];
    if (err) { if (errOut) *errOut = err.localizedDescription; return nil; }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (VNRecognizedTextObservation *obs in req.results) {
        VNRecognizedText *best = [[obs topCandidates:1] firstObject];
        if (best.string.length) [lines addObject:best.string];
    }
    return [lines componentsJoinedByString:@"\n"];
}

static NSString *JQRecognizeFile(NSString *pngPath, NSString **errOut) {
    NSData *data = [NSData dataWithContentsOfFile:pngPath];
    if (!data.length) { if (errOut) *errOut = @"请求图读不到"; return nil; }
    UIImage *img = [UIImage imageWithData:data];
    if (!img.CGImage) { if (errOut) *errOut = @"请求图解不开"; return nil; }
    CGImageRef cg = JQCopyOpaqueImage(img.CGImage);
    if (!cg) { if (errOut) *errOut = @"位图建不起来"; return nil; }

    NSArray *attempts = @[
        @{@"lv": @(VNRequestTextRecognitionLevelAccurate), @"name": @"rev2-中英",
          @"langs": @[@"zh-Hans", @"en-US"], @"rev": @2, @"cpu": @NO},
        @{@"lv": @(VNRequestTextRecognitionLevelAccurate), @"name": @"rev2-中英-纯CPU",
          @"langs": @[@"zh-Hans", @"en-US"], @"rev": @2, @"cpu": @YES},
        @{@"lv": @(VNRequestTextRecognitionLevelAccurate), @"name": @"rev3-中英",
          @"langs": @[@"zh-Hans", @"zh-Hant", @"en-US"], @"rev": @3, @"cpu": @NO},
        @{@"lv": @(VNRequestTextRecognitionLevelFast), @"name": @"Fast", @"rev": @0, @"cpu": @NO},
    ];
    NSString *out = nil;
    NSMutableArray<NSString *> *errs = [NSMutableArray array];
    for (NSDictionary *a in attempts) {
        NSString *err = nil;
        NSString *text = nil;
        @try {
            text = JQTextOnce(cg, [a[@"lv"] integerValue], a[@"langs"],
                              [a[@"rev"] integerValue], [a[@"cpu"] boolValue], &err);
        } @catch (id e) {
            err = [e description] ?: @"异常";
        }
        JQLog(@"识别 %@ 字=%lu 错误=%@", a[@"name"], (unsigned long)text.length,
              err.length ? err : @"无");
        if (err.length) [errs addObject:[NSString stringWithFormat:@"%@:%@", a[@"name"], err]];
        if (text.length) { out = text; break; }
    }
    CGImageRelease(cg);
    if (!out && errs.count) { if (errOut) *errOut = [errs componentsJoinedByString:@" | "]; }
    return out ?: @"";
}

static void JQWriteResult(NSString *dir, NSString *name, NSString *text) {
    NSString *tmp = [dir stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".%@.tmp", name]];
    NSString *dst = [dir stringByAppendingPathComponent:name];
    [text writeToFile:tmp atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    [[NSFileManager defaultManager] removeItemAtPath:dst error:NULL];
    [[NSFileManager defaultManager] moveItemAtPath:tmp toPath:dst error:NULL];
    chmod(dst.fileSystemRepresentation, 0644);
    chown(dst.fileSystemRepresentation, 501, 501);   /* mobile:mobile，桌面那边要读 */
}

/* 心跳：桌面靠这个文件的修改时间判断守护进程是不是活着（15 秒内算活） */
static void JQHeartbeat(void) {
    static time_t last = 0;
    time_t now = time(NULL);
    if (now - last < 4) return;
    last = now;
    NSString *p = [kJQOCRDir stringByAppendingPathComponent:@"alive"];
    [[NSString stringWithFormat:@"%ld", (long)now] writeToFile:p atomically:YES
                                                       encoding:NSUTF8StringEncoding error:NULL];
    chmod(p.fileSystemRepresentation, 0644);
    chown(p.fileSystemRepresentation, 501, 501);
}

static void JQScanOnce(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:kJQOCRDir error:NULL];
    for (NSString *name in items) {
        if (![name hasPrefix:@"req-"] || ![name hasSuffix:@".png"]) continue;
        NSString *path = [kJQOCRDir stringByAppendingPathComponent:name];
        NSString *ident = [name substringWithRange:NSMakeRange(4, name.length - 8)];
        /* 先落一个「已接单」标记：桌面据此区分"进程没跑"和"跑了但识别中途崩" */
        JQWriteResult(kJQOCRDir, [NSString stringWithFormat:@"busy-%@.txt", ident], @"1");
        NSString *err = nil;
        NSString *text = nil;
        @try {
            text = JQRecognizeFile(path, &err);
        } @catch (id e) {
            err = [e description] ?: @"异常";
        }
        if (text.length) {
            JQWriteResult(kJQOCRDir, [NSString stringWithFormat:@"res-%@.txt", ident], text);
        } else {
            JQWriteResult(kJQOCRDir,
                          [NSString stringWithFormat:@"res-%@.txt", ident],
                          [NSString stringWithFormat:@"ERR:%@", err.length ? err : @"没认到字"]);
        }
        [fm removeItemAtPath:path error:NULL];
    }
    /* 清掉一天前的旧应答，免得越堆越多 */
    NSDate *old = [NSDate dateWithTimeIntervalSinceNow:-86400];
    for (NSString *name in items) {
        if (![name hasPrefix:@"res-"]) continue;
        NSString *p = [kJQOCRDir stringByAppendingPathComponent:name];
        NSDictionary *attr = [fm attributesOfItemAtPath:p error:NULL];
        if (attr[NSFileModificationDate] && [attr[NSFileModificationDate] compare:old] == NSOrderedAscending) {
            [fm removeItemAtPath:p error:NULL];
        }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [[NSFileManager defaultManager] createDirectoryAtPath:kJQOCRDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
        chown(kJQOCRDir.fileSystemRepresentation, 501, 501);
        JQLog(@"守护进程启动 pid=%d", getpid());

        /* 有活就干，没活就睡：0.12s 一轮，功耗可以忽略，延迟也在手感以内 */
        for (;;) {
            @autoreleasepool {
                JQHeartbeat();
                JQScanOnce();
                usleep(120 * 1000);
            }
        }
    }
    return 0;
}
