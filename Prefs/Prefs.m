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

static void JBSPostChanged(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.jiboteng.quick/preferences"),
                                         NULL, NULL, true);
}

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

/* ---------------- 自绘浮层 ----------------
 * 1.1.0 的真机日志证明：动作全都进来了（"动作 showStats 开始"），但
 * [self presentViewController:] 什么也不显示，[self.navigationController
 * pushViewController:] 同样没反应 —— Preferences 里这个控制器不是弹层的
 * 合适 owner。所以提示、确认、日志全部自己画，直接挂到窗口上。 */
static UIView *gJBSOverlay;
/* 赞助面板需要一个活着的控制器来撑住它的 view */
static NSMutableArray *gJBSSponsorHolder;

static void JBSCloseOverlay(void) {
    UIView *v = gJBSOverlay;
    gJBSOverlay = nil;
    if (!v) return;
    [UIView animateWithDuration:0.15 animations:^{ v.alpha = 0; }
                     completion:^(BOOL finished) { [v removeFromSuperview]; }];
}

static UIWindow *JBSHostWindow(UIViewController *page) {
    UIWindow *w = page.view.window;
    if (!w) w = UIApplication.sharedApplication.keyWindow;
    if (!w) w = UIApplication.sharedApplication.windows.firstObject;
    return w;
}

/* 遮罩 + 居中卡片。返回卡片，宽度由 outWidth 带出。 */
static UIView *JBSCardBegin(UIViewController *page, CGFloat *outWidth) {
    UIWindow *w = JBSHostWindow(page);
    if (!w) return nil;
    JBSCloseOverlay();

    UIControl *mask = [[UIControl alloc] initWithFrame:w.bounds];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    [mask addTarget:page action:@selector(jbsDismissOverlay)
   forControlEvents:UIControlEventTouchUpInside];
    gJBSOverlay = mask;
    [w addSubview:mask];

    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    [mask addSubview:card];

    CGFloat cw = MIN(320.0, w.bounds.size.width - 56.0);
    if (outWidth) *outWidth = cw;
    return card;
}

static void JBSCardFinish(UIView *card, CGFloat height) {
    UIView *mask = card.superview;
    if (!mask) return;
    card.frame = CGRectMake((mask.bounds.size.width - card.bounds.size.width) / 2,
                            (mask.bounds.size.height - height) / 2,
                            card.bounds.size.width, height);
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                          | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    mask.alpha = 0;
    [UIView animateWithDuration:0.18 animations:^{ mask.alpha = 1; }];
}

static CGFloat JBSLabelHeight(NSString *text, CGFloat width, UIFont *font) {
    CGRect r = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                  options:NSStringDrawingUsesLineFragmentOrigin
                               attributes:@{NSFontAttributeName: font}
                                  context:nil];
    return ceil(r.size.height);
}

/* 一个标题 + 一段正文 + 一到两个按钮的卡片。onTap 收到按钮序号。 */
static void JBSShowCard(UIViewController *page, NSString *title, NSString *body,
                        NSArray<NSString *> *buttons, void (^onTap)(NSInteger index)) {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(page, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);   /* 先占住宽度，高度最后算 */

    CGFloat pad = 20, inner = cw - pad * 2, y = pad;

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 22)];
    t.text = title;
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 22 + 12;

    UILabel *b = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 0)];
    b.text = body;
    b.font = [UIFont systemFontOfSize:14];
    b.textColor = UIColor.labelColor;
    b.numberOfLines = 0;
    CGFloat bh = JBSLabelHeight(body, inner, b.font);
    b.frame = CGRectMake(pad, y, inner, bh);
    [card addSubview:b];
    y += bh + 18;

    CGFloat btnH = 46;
    CGFloat total = y + btnH;
    if (buttons.count) {
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y, cw, 0.5)];
        line.backgroundColor = UIColor.separatorColor;
        [card addSubview:line];
        CGFloat bw = cw / (CGFloat)buttons.count;
        for (NSUInteger i = 0; i < buttons.count; i++) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
            btn.frame = CGRectMake(bw * i, y, bw, btnH);
            btn.tag = (NSInteger)i;
            [btn setTitle:buttons[i] forState:UIControlStateNormal];
            btn.titleLabel.font = [UIFont systemFontOfSize:16];
            btn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            __weak UIView *weakCard = card;
            [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                (void)weakCard;
                JBSCloseOverlay();
                if (onTap) onTap((NSInteger)btn.tag);
            }] forControlEvents:UIControlEventTouchUpInside];
            [card addSubview:btn];
            if (i) {
                UIView *v = [[UIView alloc] initWithFrame:CGRectMake(bw * i, y + 8, 0.5, btnH - 16)];
                v.backgroundColor = UIColor.separatorColor;
                [card addSubview:v];
            }
        }
    }
    JBSCardFinish(card, total);
}

/* 整页文字（运行日志）。白底不透明，顶部一行标题和关闭。 */
static void JBSShowText(UIViewController *page, NSString *title, NSString *text) {
    UIWindow *w = JBSHostWindow(page);
    if (!w) return;
    JBSCloseOverlay();

    UIControl *page0 = [[UIControl alloc] initWithFrame:w.bounds];
    page0.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    page0.backgroundColor = UIColor.systemBackgroundColor;
    [page0 addTarget:page action:@selector(jbsDismissOverlay)
     forControlEvents:UIControlEventTouchUpInside];
    gJBSOverlay = page0;
    [w addSubview:page0];

    CGFloat top = 0;
    if (@available(iOS 11.0, *)) top = w.safeAreaInsets.top;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w.bounds.size.width, top + 44)];
    bar.backgroundColor = UIColor.secondarySystemBackgroundColor;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [page0 addSubview:bar];

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(60, top, w.bounds.size.width - 120, 44)];
    t.text = title;
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:t];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(w.bounds.size.width - 68, top, 60, 44);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        JBSCloseOverlay();
    }] forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:close];

    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(10, top + 48,
                                                                  w.bounds.size.width - 20,
                                                                  w.bounds.size.height - top - 48)];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.alwaysBounceVertical = YES;
    tv.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    tv.text = text;
    [page0 addSubview:tv];
    /* 日志要看的是最后几行，直接滚到底 */
    [tv scrollRangeToVisible:NSMakeRange(text.length ? text.length - 1 : 0, 1)];
}

static void message(UIViewController *page, NSString *text) {
    JBSShowCard(page, @"季伯快捷", text, @[@"好"], nil);
}

@implementation JBSQuickPrefsController

/* 最后一道保险：万一 Preferences 给我们发了一个没实现的方法，
 * 默认实现是抛 NSException → 进程直接 abort（就是"设置页点一下闪退"）。
 * 这里只记日志、不抛，页面还能继续用；日志里带 selector 名，方便事后补实现。 */
- (void)jbsDismissOverlay {
    JBSCloseOverlay();
}

/* 重新开页、或者点完一项回来时，把 specifier 再写回系统一遍。
 * 现象：用完功能后设置页变成空白，退出去重进才恢复。 */
- (void)jbsEnsureSpecifiers {
    if (!gJBSSpecifiers.count) return;
    @try { [self setSpecifiers:gJBSSpecifiers]; } @catch (NSException *e) {}
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    /* 从别的页面回来时偶尔会整页空白，这里只在表格确实是 0 行时补一次 */
    UITableView *tv = nil;
    @try { tv = [self table]; } @catch (NSException *e) {}
    if (tv && gJBSSpecifiers.count && [tv numberOfRowsInSection:0] == 0) {
        JBSPrefsLog(@"表格是空的，重新喂一次 specifier");
        [self jbsEnsureSpecifiers];
        @try { [self reloadSpecifiers]; } @catch (NSException *e) {}
    }
}

- (void)doesNotRecognizeSelector:(SEL)aSelector {
    JBSPrefsLog(@"忽略未实现的方法 -%@", NSStringFromSelector(aSelector));
}

/* 这两条只为留痕：真机日志里出现哪一条，就能确认 Preferences 是用哪条路
 * 建的控制器。两条都没有却仍闪退，说明消息根本不是发给我们的。 */
- (instancetype)init {
    if ((self = [super init])) {
        if (!gJBSSponsorHolder) gJBSSponsorHolder = [NSMutableArray array];
        JBSPrefsLog(@"控制器 -init");
    }
    return self;
}

- (instancetype)initForContentSize:(CGSize)size {
    if ((self = [super initForContentSize:size])) {
        if (!gJBSSponsorHolder) gJBSSponsorHolder = [NSMutableArray array];
        JBSPrefsLog(@"控制器 -initForContentSize");
    }
    return self;
}

/* loadSpecifiersFromPlistName: 读的是 self.bundle —— 由 Preferences 注入。
 * 但我们是 PreferenceLoader 用 detail 直接 alloc/init 出来的，self.bundle 是 nil，
 * 于是 Root.plist 找不到、页面全空（1.0.8 真机就是这个现象）。
 * 这里自己把 bundle 指向真正的 .bundle 目录，bundle 定了 plist 就能读到。 */
- (NSBundle *)bundle {
    NSBundle *b = panelBundle();
    if (b) return b;
    return [super bundle];
}

- (NSArray *)specifiers {
    if (gJBSSpecifiers) return gJBSSpecifiers;
    static BOOL loading = NO;
    if (loading) return gJBSSpecifiers;
    loading = YES;

    NSBundle *b = self.bundle;
    JBSPrefsLog(@"面板 bundle=%@ root=%@", b.bundlePath,
                [b pathForResource:@"Root" ofType:@"plist"]);
    /* 拖进来的控制器没有 bundle，靠上面重写的 -bundle 兜住；名字用 Root */
    NSArray *loaded = [self loadSpecifiersFromPlistName:@"Root" target:self];
    gJBSSpecifiers = loaded ?: @[];

    /* 关键：PSListController 的表格数据源读的是它自己的 ivar，
     * 不是 -specifiers 这个 getter。只重写 getter 的话，日志里会看到
     * "载入 29 个 specifier"，界面上却一片空白（1.0.8 真机现象）。
     * 所以必须回写一次 setSpecifiers:，让系统内部状态也拿到这份数组。 */
    @try {
        [self setSpecifiers:gJBSSpecifiers];
    } @catch (NSException *e) {
        JBSPrefsLog(@"setSpecifiers 失败：%@", e.reason);
    }
    JBSPrefsLog(@"载入 %lu 个 specifier", (unsigned long)gJBSSpecifiers.count);
    loading = NO;
    [self syncCycleLabels];
    return gJBSSpecifiers;
}

#pragma mark - 档位按钮（滑杆在此 Preferences 里拖不动，改成点一下切档）

static NSInteger JBSIntPref(NSString *key, NSInteger fallback) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                            (__bridge CFStringRef)kDomain);
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return fallback;
}

static void JBSSetIntPref(NSString *key, NSInteger value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(value),
                             (__bridge CFStringRef)kDomain);
    JBSPostChanged();
}

/* action 名 → (偏好键, 中文名, 档位)。标题和取值都从这里来，避免两处写死不同的数字。 */
static NSDictionary *JBSCycleTable(void) {
    static NSDictionary *table;
    if (!table) {
        table = @{
            @"cycleHandleLength": @{@"key": @"HandleLength", @"name": @"短柄长度",
                                    @"steps": @[@(90), @(140), @(200)]},
            @"cycleRingRadius":   @{@"key": @"RingRadius", @"name": @"环半径",
                                    @"steps": @[@(72), @(86), @(110)]},
            @"cycleItemDiameter": @{@"key": @"RingItemDiameter", @"name": @"按钮直径",
                                    @"steps": @[@(44), @(56), @(68)]},
            @"cycleClipMax":      @{@"key": @"ClipMaxEntries", @"name": @"保留条数上限",
                                    @"steps": @[@(100), @(200), @(500)]},
        };
    }
    return table;
}

static void JBSSetSpecLabel(id spec, NSString *label) {
    /* 编译期直接写 [spec setProperty:forKey:] 会和 UIKit 里的同名方法签名打架，
     * 用 objc_msgSend 发出去就绕开了 */
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, NSSelectorFromString(@"setProperty:forKey:"),
                                              label, @"label");
}

static NSString *JBSCycleLabel(NSDictionary *info, NSInteger value) {
    return [NSString stringWithFormat:@"%@：%ld（点一下切换）",
            info[@"name"], (long)value];
}

- (void)syncCycleLabels {
    for (id spec in gJBSSpecifiers) {
        NSString *action = [spec propertyForKey:@"action"];
        NSDictionary *info = JBSCycleTable()[action ?: @""];
        if (!info) continue;
        NSInteger v = JBSIntPref(info[@"key"], [info[@"steps"][1] integerValue]);
        JBSSetSpecLabel(spec, JBSCycleLabel(info, v));
    }
}

- (NSString *)cycleValueForAction:(NSString *)action specifier:(id)spec {
    NSDictionary *info = JBSCycleTable()[action];
    if (!info) return nil;
    NSArray *steps = info[@"steps"];
    NSInteger cur = JBSIntPref(info[@"key"], [steps[1] integerValue]);
    NSUInteger idx = 0;
    for (NSUInteger i = 0; i < steps.count; i++) {
        if ([steps[i] integerValue] == cur) { idx = i; break; }
    }
    NSInteger next = [steps[(idx + 1) % steps.count] integerValue];
    JBSSetIntPref(info[@"key"], next);
    JBSPrefsLog(@"档位 %@ → %ld", info[@"key"], (long)next);
    NSString *label = JBSCycleLabel(info, next);
    JBSSetSpecLabel(spec, label);
    return label;
}

- (void)cycleHandleLength:(id)sender { [self cycleValueForAction:@"cycleHandleLength" specifier:sender]; }
- (void)cycleRingRadius:(id)sender   { [self cycleValueForAction:@"cycleRingRadius" specifier:sender]; }
- (void)cycleItemDiameter:(id)sender { [self cycleValueForAction:@"cycleItemDiameter" specifier:sender]; }
- (void)cycleClipMax:(id)sender      { [self cycleValueForAction:@"cycleClipMax" specifier:sender]; }

#pragma mark - 点击分发

/* 真机日志（1.0.9）证明：进了页面、29 个 specifier 都在，但点任何按钮
 * quick.log 里一行痕迹都没有 —— 点根本没到我们身上。
 * 同机的「季伯归类」JBOOrganizer 挂在 PSListController 的
 * tableView:didSelectRowAtIndexPath: 上（崩溃栈里见过它），会把面板里的
 * 行拦下来。这里自己接管：带 action 的行直接分发，不进 super，
 * 第三方 hook 就拿不到这一下。 */
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    id spec = nil;
    @try { spec = [self specifierAtIndexPath:indexPath]; } @catch (NSException *e) {}
    NSString *action = [spec propertyForKey:@"action"];
    if (!action.length) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }

    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    JBSPrefsLog(@"点击 action=%@", action);

    /* 档位按钮自带一套逻辑，直接走 */
    if (JBSCycleTable()[action]) {
        [self cycleValueForAction:action specifier:spec];
        return;
    }

    SEL sel = NSSelectorFromString([action stringByAppendingString:@":"]);
    if (![self respondsToSelector:sel]) {
        JBSPrefsLog(@"没有实现 -%@:（按钮没接上）", action);
        message(self, [NSString stringWithFormat:@"按钮「%@」还没接上，已记进运行日志。",
                       [spec propertyForKey:@"label"] ?: action]);
        return;
    }
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(self, sel, spec);
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 %@ 抛异常：%@ %@", action, e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@", e.reason ?: @"未知原因"]);
    }
}

#pragma mark - 按钮动作

/* PSButtonCell 的 action 是字符串，Preferences 会转成
 * [target performSelector:NSSelectorFromString(action)]。
 * 所以方法名必须和 Root.plist 里的 action 完全一致，且在运行时可见。 */
- (void)jbsImpl_clearClipboard:(id)sender {
    NSInteger n = JBSClipRowCount();
    if (n == 0) { message(self, @"剪贴板历史已经是空的。"); return; }
    JBSShowCard(self, @"清空剪贴板历史",
                [NSString stringWithFormat:@"将删除 %ld 条记录，无法恢复。固定的条目也会一起删。", (long)n],
                @[@"取消", @"清空"], ^(NSInteger index) {
        if (index != 1) return;
        if (JBSClipDeleteAll()) {
            message(self, @"已清空。");
        } else {
            message(self, @"清空失败：数据库不可写。可以回桌面点环里的剪贴板，在面板里删。");
        }
    });
}

- (void)jbsImpl_showStats:(id)sender {
    NSInteger n = JBSClipRowCount();
    unsigned long long bytes = JBSClipDiskBytes();
    message(self, [NSString stringWithFormat:@"共 %ld 条，占用 %.1f KB。\n当前上限 %ld 条 / 2 MB，超出后自动淘汰最老的。",
                   (long)n, bytes / 1024.0, (long)JBSIntPref(@"ClipMaxEntries", 200)]);
}

- (void)jbsImpl_showLog:(id)sender {
    NSString *path = @"/var/mobile/Library/JiboQuick/quick.log";
    NSString *content = [NSString stringWithContentsOfFile:path
                                                  encoding:NSUTF8StringEncoding error:NULL];
    if (!content.length) { message(self, @"还没有日志。\n先复制一段文字，或点一下短柄，再回来看。"); return; }
    /* 整份日志手机上看不完，只取最后 60 行 */
    NSArray<NSString *> *lines = [content componentsSeparatedByString:@"\n"];
    NSUInteger from = lines.count > 60 ? lines.count - 60 : 0;
    NSString *tail = [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)]
                      componentsJoinedByString:@"\n"];
    JBSShowText(self, @"运行日志", tail);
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
    /* 环由 SpringBoard 那一层画，设置页在前台时被盖住。告诉用户去哪儿看，
     * 否则点了"立即弹出"却什么都没发生一样。 */
    message(self, @"已经让桌面展开环形菜单。\n返回桌面（或划掉设置）就能看到它。");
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

    /* 同样不能 present：设置页里 present 不显示。直接把 view 挂到窗口。 */
    UIWindow *w = JBSHostWindow(self);
    if (!w) { message(self, @"打不开赞助面板（找不到窗口）。"); return; }
    JBSCloseOverlay();
    vc.view.frame = w.bounds;
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gJBSOverlay = vc.view;
    [w addSubview:vc.view];
    [gJBSSponsorHolder addObject:vc];   /* 留住控制器，不然 view 会被一起释放 */
}

- (void)closeSponsorPanel {
    [gJBSSponsorHolder removeAllObjects];
    JBSCloseOverlay();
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
    JBSPrefsLog(@"动作 clearClipboard 开始");
    @try {
        [self jbsImpl_clearClipboard:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 clearClipboard 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showStats:(id)sender {
    JBSPrefsLog(@"动作 showStats 开始");
    @try {
        [self jbsImpl_showStats:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showStats 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showLog:(id)sender {
    JBSPrefsLog(@"动作 showLog 开始");
    @try {
        [self jbsImpl_showLog:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showLog 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)resetHandlePosition:(id)sender {
    JBSPrefsLog(@"动作 resetHandlePosition 开始");
    @try {
        [self jbsImpl_resetHandlePosition:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 resetHandlePosition 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)openNow:(id)sender {
    JBSPrefsLog(@"动作 openNow 开始");
    @try {
        [self jbsImpl_openNow:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 openNow 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showSponsor:(id)sender {
    JBSPrefsLog(@"动作 showSponsor 开始");
    @try {
        [self jbsImpl_showSponsor:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showSponsor 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showGuide:(id)sender {
    JBSPrefsLog(@"动作 showGuide 开始");
    @try {
        [self jbsImpl_showGuide:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showGuide 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)joinQQGroup:(id)sender {
    JBSPrefsLog(@"动作 joinQQGroup 开始");
    @try {
        [self jbsImpl_joinQQGroup:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 joinQQGroup 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

@end