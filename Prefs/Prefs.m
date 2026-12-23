#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#import "PSListController.h"
#import "../Sources/JBSQuick.h"
#import <sqlite3.h>
#include <stdarg.h>

/* 设置页是独立进程（Preferences），**不能**引用主插件的类：
 * JBSClipStore 只编进 SpringBoard 的 dylib，Preferences 里没有这个符号，
 * 1.0.0 表现就是整页 "symbol not found in flat namespace '_OBJC_CLASS_$_JBSClipStore'"。
 * 这里改成直接读同一个 sqlite 文件，功能一样却不跨进程依赖。 */
static NSString *const kClipDBPath = @"/var/mobile/Library/JiboQuick/clip.db";

static sqlite3 *JBSClipDBOpen(void) {
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(kClipDBPath.fileSystemRepresentation, &db,
                        SQLITE_OPEN_READWRITE, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return NULL;
    }
    return db;
}

static NSInteger JBSClipRowCount(void) {
    sqlite3 *db = JBSClipDBOpen();
    if (!db) return 0;
    NSInteger n = 0;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM clips", -1, &st, NULL) == SQLITE_OK
        && sqlite3_step(st) == SQLITE_ROW) {
        n = (NSInteger)sqlite3_column_int64(st, 0);
    }
    sqlite3_finalize(st);
    sqlite3_close(db);
    return n;
}

static unsigned long long JBSClipDiskBytes(void) {
    NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:kClipDBPath error:NULL];
    return attr ? [attr fileSize] : 0;
}

static BOOL JBSClipDeleteAll(void) {
    sqlite3 *db = JBSClipDBOpen();
    if (!db) return NO;
    BOOL ok = sqlite3_exec(db, "DELETE FROM clips", NULL, NULL, NULL) == SQLITE_OK;
    if (ok) sqlite3_exec(db, "VACUUM", NULL, NULL, NULL);
    sqlite3_close(db);
    return ok;
}

/* 设置页。
 * 沿用 JiboSplit 已验证的形态：真正的 PreferenceBundle 可执行文件
 * （ldid + entitlements 签名），不在 DynamicLibraries 里留注入副本。
 *
 * 两个必须自己画的控件（系统 specifier 在这套 Preferences 里不工作）：
 *   1) 滑块：PSSliderCell 在 iOS 15+ 不响应拖动
 *   2) 单选：PSRadioGroupSpecifier 只画标题、不画选项
 * 所以都用自绘 cell + 直接写偏好域。
 */

static NSString *const kDomain = @"com.jiboteng.quick";
static NSString *const kLogPath = @"/var/mobile/Library/JiboQuick/quick.log";

/* 设置页自己的日志：和主插件写同一个文件，这样"设置项一闪退"时
 * 用户还能从「查看运行日志」看到崩溃前的最后一句。 */
static void JBSPrefsLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"[prefs] %@\n", body];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:kLogPath]) {
        [fm createDirectoryAtPath:[kLogPath stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kLogPath];
    if (fh) {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:data];
            [fh closeFile];
        } @catch (id e) { }
    } else {
        [data writeToFile:kLogPath atomically:NO];
    }
}

/* PreferenceLoader / Preferences 在别的进程里给我们发消息，任何未捕获异常
 * 都等于"设置页点一下就闪退、还查不到原因"。这里装一个兜底：
 * 崩溃前把异常名、原因（含 unrecognized selector 的目标对象和 selector）
 * 和调用栈写进 quick.log，用户下次能在「查看运行日志」里看到。 */
static void JBSPrefsUncaught(NSException *e) {
    JBSPrefsLog(@"未捕获异常 %@：%@", e.name, e.reason);
    JBSPrefsLog(@"栈：%@", [e.callStackSymbols componentsJoinedByString:@" | "]);
}

__attribute__((constructor)) static void JBSPrefsInstallCrashLogger(void) {
    NSSetUncaughtExceptionHandler(&JBSPrefsUncaught);
}

static NSString *JBSSegmentDomain(id specifier) {
    NSString *d = [specifier propertyForKey:@"defaults"];
    return d.length ? d : kDomain;
}

static void JBSPostChanged(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.jiboteng.quick/preferences"),
                                         NULL, NULL, true);
}

#pragma mark - 自绘分段控件

@interface JBSSegmentCell : PSTableCell
@end

/* 这两个 cell 一律不许声明 ivar。
 * 原因（真机崩溃日志 2026-12-23 10:03 Preferences-….ips）：
 *   我们的 PSTableCell 只是编译期声明，真正的 PSTableCell 还有自己的一堆 ivar，
 *   编译器按"假父类大小"算子类 ivar 偏移，运行时就踩到系统对象字段上，
 *   紧接着 -[PSListController controllerForSpecifier:] 里给一个被写坏的
 *   UIResponder 发消息 → doesNotRecognizeSelector → SIGABRT。
 *   所有状态改放关联对象，类里一个 ivar 都不留。 */
static const void *kJBSSeqKey = &kJBSSeqKey;
static const void *kJBSSegValuesKey = &kJBSSegValuesKey;

@implementation JBSSegmentCell

- (UISegmentedControl *)segView {
    return objc_getAssociatedObject(self, kJBSSeqKey);
}

- (NSArray<NSNumber *> *)segValues {
    return objc_getAssociatedObject(self, kJBSSegValuesKey);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(id)specifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.textLabel.hidden = YES;
        self.detailTextLabel.hidden = YES;
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[]];
        seg.apportionsSegmentWidthsByContent = NO;
        seg.selectedSegmentIndex = UISegmentedControlNoSegment;
        if (@available(iOS 13.0, *)) seg.selectedSegmentTintColor = UIColor.systemBlueColor;
        [seg addTarget:self action:@selector(segmentChanged:)
      forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:seg];
        objc_setAssociatedObject(self, kJBSSeqKey, seg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self refreshCellContentsWithSpecifier:specifier];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(id)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    UISegmentedControl *seg = self.segView;
    NSArray *titles = [specifier propertyForKey:@"segmentTitles"];
    NSArray *values = [specifier propertyForKey:@"segmentValues"];
    NSArray<NSNumber *> *nums = nil;
    if ([values isKindOfClass:NSArray.class] && values.count) {
        NSMutableArray<NSNumber *> *tmp = [NSMutableArray array];
        for (id v in values) [tmp addObject:@([v integerValue])];
        nums = tmp;
    }
    objc_setAssociatedObject(self, kJBSSegValuesKey, nums, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([titles isKindOfClass:NSArray.class] && titles.count) {
        [seg removeAllSegments];
        for (NSInteger i = (NSInteger)titles.count - 1; i >= 0; i--) {
            NSString *t = titles[(NSUInteger)i];
            [seg insertSegmentWithTitle:([t isKindOfClass:NSString.class] ? t : @"")
                                atIndex:0 animated:NO];
        }
    }
    NSString *key = [specifier propertyForKey:@"key"];
    NSInteger current = [specifier propertyForKey:@"default"]
        ? [[specifier propertyForKey:@"default"] integerValue] : 0;
    if (key.length) {
        id saved = (__bridge_transfer id)CFPreferencesCopyAppValue(
            (__bridge CFStringRef)key, (__bridge CFStringRef)JBSSegmentDomain(specifier));
        if (saved) current = [saved integerValue];
    }
    NSInteger idx = nums ? (NSInteger)[nums indexOfObject:@(current)] : current;
    if (idx >= 0 && idx < (NSInteger)seg.numberOfSegments) seg.selectedSegmentIndex = idx;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    if (w < 60 || h < 24) return;
    self.segView.frame = CGRectMake(16, floor((h - 32) / 2), w - 32, 32);
}

- (void)segmentChanged:(UISegmentedControl *)seg {
    id specifier = self.specifier;
    NSString *key = [specifier propertyForKey:@"key"];
    NSArray<NSNumber *> *values = self.segValues;
    if (!key.length || !values) return;
    NSInteger idx = seg.selectedSegmentIndex;
    if (idx < 0 || idx >= (NSInteger)values.count) return;
    NSInteger value = [values[(NSUInteger)idx] integerValue];
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(value),
                             (__bridge CFStringRef)JBSSegmentDomain(specifier));
    JBSPostChanged();
}
@end

#pragma mark - 自绘滑块

@interface JBSSliderCell : PSTableCell
@end

/* 同上：不留 ivar，状态全在关联对象里 */
static const void *kJBSSliderKey = &kJBSSliderKey;
static const void *kJBSSliderLabelKey = &kJBSSliderLabelKey;
static const void *kJBSSliderRangeKey = &kJBSSliderRangeKey;

@implementation JBSSliderCell

- (UISlider *)sliderView {
    return objc_getAssociatedObject(self, kJBSSliderKey);
}

- (UILabel *)valueLabel {
    return objc_getAssociatedObject(self, kJBSSliderLabelKey);
}

- (NSArray<NSNumber *> *)range {
    return objc_getAssociatedObject(self, kJBSSliderRangeKey);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(id)specifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.textLabel.hidden = YES;
        self.detailTextLabel.hidden = YES;
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectZero];
        [slider addTarget:self action:@selector(sliderChanged:)
         forControlEvents:UIControlEventValueChanged];
        [slider addTarget:self action:@selector(sliderReleased:)
         forControlEvents:UIControlEventTouchUpInside];
        [slider addTarget:self action:@selector(sliderReleased:)
         forControlEvents:UIControlEventTouchUpOutside];
        [self.contentView addSubview:slider];
        objc_setAssociatedObject(self, kJBSSliderKey, slider, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
        label.textColor = UIColor.secondaryLabelColor;
        label.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:label];
        objc_setAssociatedObject(self, kJBSSliderLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self refreshCellContentsWithSpecifier:specifier];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(id)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    UISlider *slider = self.sliderView;
    double lo = [[specifier propertyForKey:@"min"] doubleValue];
    double hi = [[specifier propertyForKey:@"max"] doubleValue];
    if (hi <= lo) { lo = 60; hi = 220; }
    objc_setAssociatedObject(self, kJBSSliderRangeKey, @[@(lo), @(hi)],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    slider.minimumValue = (float)lo;
    slider.maximumValue = (float)hi;
    CGFloat current = [[specifier propertyForKey:@"default"] doubleValue];
    if (current <= 0) current = 140;
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length) {
        id saved = (__bridge_transfer id)CFPreferencesCopyAppValue(
            (__bridge CFStringRef)key, (__bridge CFStringRef)JBSSegmentDomain(specifier));
        if ([saved respondsToSelector:@selector(doubleValue)]) current = [saved doubleValue];
    }
    if (current < lo) current = lo;
    if (current > hi) current = hi;
    slider.value = (float)current;
    self.valueLabel.text = [NSString stringWithFormat:@"%.0f", current];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    if (w < 100 || h < 24) return;
    self.valueLabel.frame = CGRectMake(w - 60, floor((h - 18) / 2), 44, 18);
    self.sliderView.frame = CGRectMake(16, floor((h - 31) / 2), w - 16 - 60 - 12, 31);
}

/* 拖动过程中不要存偏好（每次写都会发 Darwin 通知，SpringBoard 会重排 10 次）。
 * 这里只更新数字，松手时（TouchUp）才真正写。 */
- (void)sliderChanged:(UISlider *)s {
    self.valueLabel.text = [NSString stringWithFormat:@"%.0f", s.value];
}

- (void)sliderReleased:(UISlider *)s {
    [self commit];
}

- (void)commit {
    id specifier = self.specifier;
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return;
    NSInteger rounded = (NSInteger)lroundf(self.sliderView.value);
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(rounded),
                             (__bridge CFStringRef)JBSSegmentDomain(specifier));
    JBSPostChanged();
}
@end

#pragma mark - 设置页主体

static NSBundle *panel;   /* panelBundle() 的缓存，避免每次都走 dladdr */

/* 这里同样不声明 ivar：PSListController 只是编译期声明，按它算出来的 ivar
 * 偏移跟系统真实的 PSListController 对不上，写进去就是内存损坏。
 * 设置页进程里只会有一个控制器实例，用静态变量缓存 specifier 就够了。 */
@interface JBSQuickPrefsController : PSListController
@end

static NSArray *gJBSSpecifiers;


static NSBundle *panelBundle(void) {
    if (panel && [panel pathForResource:@"Root" ofType:@"plist"]) return panel;
    /* <jbroot>/Library/MobileSubstrate/DynamicLibraries/JiboQuickPrefs.dylib
     *   → <jbroot>/Library/PreferenceBundles/JiboQuickPrefs.bundle
     * rootless 下 jbroot 是 /var/jb，roothide 下是 /。用 dladdr 推导，
     * 两种方案都不用写死路径。 */
    Dl_info info;
    if (dladdr((void *)&panelBundle, &info) && info.dli_fname) {
        NSString *dylib = [NSString stringWithUTF8String:info.dli_fname];
        NSString *library = [[[dylib stringByDeletingLastPathComponent]
                              stringByDeletingLastPathComponent]
                             stringByDeletingLastPathComponent];
        NSString *path = [library stringByAppendingPathComponent:@"PreferenceBundles/JiboQuickPrefs.bundle"];
        NSBundle *found = [NSBundle bundleWithPath:path];
        if (found) panel = found;
    }
    if (!panel) panel = [NSBundle bundleForClass:JBSQuickPrefsController.class];
    return panel;
}

static void message(UIViewController *page, NSString *text) {
    if (page.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"季伯快捷"
                                                              message:text
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [page presentViewController:a animated:YES completion:nil];
}

@implementation JBSQuickPrefsController

/* 最后一道保险：万一 Preferences 给我们发了一个没实现的方法，
 * 默认实现是抛 NSException → 进程直接 abort（就是"设置页点一下闪退"）。
 * 这里只记日志、不抛，页面还能继续用；日志里带 selector 名，方便事后补实现。 */
- (void)doesNotRecognizeSelector:(SEL)aSelector {
    JBSPrefsLog(@"忽略未实现的方法 -%@", NSStringFromSelector(aSelector));
}

/* 这两条只为留痕：真机日志里出现哪一条，就能确认 Preferences 是用哪条路
 * 建的控制器。两条都没有却仍闪退，说明消息根本不是发给我们的。 */
- (instancetype)init {
    if ((self = [super init])) JBSPrefsLog(@"控制器 -init");
    return self;
}

- (instancetype)initForContentSize:(CGSize)size {
    if ((self = [super initForContentSize:size])) JBSPrefsLog(@"控制器 -initForContentSize");
    return self;
}

- (NSArray *)specifiers {
    if (!gJBSSpecifiers) {
        gJBSSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        /* Root.plist 用 PSSegmentCell / PSSliderCell 声明，这里把它们映射到自绘类。
         * 逐个替换 class 比改 plist 稳：plist 里保留标准名字，系统自身也能解析。 */
        for (id spec in gJBSSpecifiers) {
            @try {
                NSString *cell = [spec propertyForKey:@"cell"];
                if ([cell isEqualToString:@"PSSegmentCell"])
                    [spec setProperty:@"JBSSegmentCell" forKey:@"cellClass"];
                else if ([cell isEqualToString:@"PSSliderCell"])
                    [spec setProperty:@"JBSSliderCell" forKey:@"cellClass"];
            } @catch (NSException *e) {
                JBSPrefsLog(@"映射 cell 失败：%@", e.reason);
            }
        }
        JBSPrefsLog(@"载入 %lu 个 specifier", (unsigned long)[gJBSSpecifiers count]);
    }
    return gJBSSpecifiers;
}

#pragma mark - 按钮动作

/* PSButtonCell 的 action 是字符串，Preferences 会转成
 * [target performSelector:NSSelectorFromString(action)]。
 * 所以方法名必须和 Root.plist 里的 action 完全一致，且在运行时可见。 */
- (void)jbsImpl_clearClipboard:(id)sender {
    NSInteger n = JBSClipRowCount();
    if (n == 0) { message(self, @"剪贴板历史已经是空的。"); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"清空剪贴板历史"
                                                              message:[NSString stringWithFormat:
                                    @"将删除 %ld 条记录，无法恢复。固定的条目也会一起删。", (long)n]
                                                       preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive
                                       handler:^(UIAlertAction *act) {
        if (JBSClipDeleteAll()) {
            message(self, @"已清空。");
        } else {
            message(self, @"清空失败：数据库不可写。可以回桌面点环里的剪贴板，在面板里删。");
        }
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    /* iPad/横屏下 actionSheet 需要 popover 锚点，否则会崩 */
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds),
                                                           CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

- (void)jbsImpl_showStats:(id)sender {
    NSInteger n = JBSClipRowCount();
    unsigned long long bytes = JBSClipDiskBytes();
    message(self, [NSString stringWithFormat:@"共 %ld 条，占用 %.1f KB。\n上限 200 条 / 2 MB，超出后自动淘汰最老的。",
                   (long)n, bytes / 1024.0]);
}

- (void)jbsImpl_showLog:(id)sender {
    NSString *path = @"/var/mobile/Library/JiboQuick/quick.log";
    NSString *content = [NSString stringWithContentsOfFile:path
                                                  encoding:NSUTF8StringEncoding error:NULL];
    if (!content.length) { message(self, @"还没有日志。\n先复制一段文字，或点一下短柄，再回来看。"); return; }
    /* 只显示最后 40 行：整份日志在手机上没法读 */
    NSArray<NSString *> *lines = [content componentsSeparatedByString:@"\n"];
    NSUInteger from = lines.count > 40 ? lines.count - 40 : 0;
    NSString *tail = [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)]
                      componentsJoinedByString:@"\n"];
    UIViewController *vc = [UIViewController new];
    vc.title = @"运行日志";
    UITextView *tv = [[UITextView alloc] initWithFrame:vc.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    tv.text = tail;
    [vc.view addSubview:tv];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)jbsImpl_resetHandlePosition:(id)sender {
    CFPreferencesSetAppValue(CFSTR("HandleCenterY"), NULL, (__bridge CFStringRef)kDomain);
    CFPreferencesSetAppValue(CFSTR("HandleEdgeRight"), (__bridge CFPropertyListRef)@YES,
                             (__bridge CFStringRef)kDomain);
    JBSPostChanged();
    message(self, @"已恢复到右边缘、竖向 46% 的位置。");
}

- (void)jbsImpl_openNow:(id)sender {
    /* 让 SpringBoard 侧直接展开环，不需要去划短柄 */
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.jiboteng.quick/open"), NULL, NULL, true);
}

#pragma mark - 赞助与帮助

/* 赞助面板：二维码从 bundle 里找，找不到就提示。
 * 用 panelBundle() 而不是 [NSBundle bundleForClass:] —— rootless/roothide
 * 下 dylib 实际安装路径和 bundleForClass 猜的路径不一定一致。 */
- (void)jbsImpl_showSponsor:(id)sender {
    NSBundle *owner = panelBundle();
    UIImage *image = [UIImage imageNamed:@"SponsorQR.png" inBundle:owner
              compatibleWithTraitCollection:nil];
    if (!image) {
        /* 私有收款码不进仓库，允许放在 bundle 外的本地路径 */
        NSString *library = [[owner.bundlePath stringByDeletingLastPathComponent]
                             stringByDeletingLastPathComponent];
        NSString *path = [library stringByAppendingPathComponent:
                          @"PreferenceLoader/Preferences/JiboQuick/SponsorQR.png"];
        image = [UIImage imageWithContentsOfFile:path];
    }
    if (!image) {
        message(self, @"这个包没带收款码图片。\n赞助完全自愿，不影响任何功能。");
        return;
    }
    UIViewController *vc = [UIViewController new];
    vc.modalPresentationStyle = 2;   /* UIModalPresentationOverFullScreen */
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [UIControl new];
    backdrop.frame = vc.view.bounds;
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [backdrop addTarget:self action:@selector(closeSponsorPanel)
       forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    CGFloat cw = MIN(300.0, vc.view.bounds.size.width - 48.0);
    CGFloat ch = MIN(400.0, vc.view.bounds.size.height - 140.0);
    card.frame = CGRectMake((vc.view.bounds.size.width - cw) / 2,
                            (vc.view.bounds.size.height - ch) / 2, cw, ch);
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                          | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 16, cw - 32, 24)];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UIImageView *qr = [[UIImageView alloc] initWithImage:image];
    qr.contentMode = 1;   /* ScaleAspectFit */
    qr.frame = CGRectMake(20, 52, cw - 40, ch - 130);
    qr.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(16, ch - 70, cw - 32, 34)];
    hint.text = @"微信扫一扫上面的二维码即可，截图后从相册选图也行";
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(16, ch - 34, cw - 32, 28);
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    [close addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    [self presentViewController:vc animated:YES completion:nil];
}

- (void)closeSponsorPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)jbsImpl_showGuide:(id)sender {
    message(self, @"① 桌面边缘会有一根短柄（默认右边、竖向 46% 的位置）。\n"
                  @"② 点一下短柄 = 弹出环形快捷菜单。\n"
                  @"③ 环里点到哪个就执行哪个；点空白处收起。\n"
                  @"④ 长按短柄 = 换到另一边。上下拖 = 调位置。\n"
                  @"⑤ 设置里的开关可以关掉不想要的动作。\n\n"
                  @"扫码/付款/乘车都走各应用自己的 URL scheme，"
                  @"对应应用没装就不会有反应，属正常。");
}

- (void)jbsImpl_joinQQGroup:(id)sender {
    message(self, @"QQ 群：934601686");
}

#pragma mark - 状态

- (id)readPreferenceValue:(id)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return [specifier propertyForKey:@"default"];
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kDomain);
    return v ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(id)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)kDomain);
    JBSPostChanged();
}


#pragma mark - 异常保护包装

- (void)clearClipboard:(id)sender {
    @try {
        [self jbsImpl_clearClipboard:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 clearClipboard 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showStats:(id)sender {
    @try {
        [self jbsImpl_showStats:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showStats 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showLog:(id)sender {
    @try {
        [self jbsImpl_showLog:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showLog 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)resetHandlePosition:(id)sender {
    @try {
        [self jbsImpl_resetHandlePosition:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 resetHandlePosition 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)openNow:(id)sender {
    @try {
        [self jbsImpl_openNow:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 openNow 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showSponsor:(id)sender {
    @try {
        [self jbsImpl_showSponsor:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showSponsor 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showGuide:(id)sender {
    @try {
        [self jbsImpl_showGuide:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showGuide 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)joinQQGroup:(id)sender {
    @try {
        [self jbsImpl_joinQQGroup:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 joinQQGroup 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

@end