#import "JBSQuick.h"
#include <stdarg.h>

NSString *const kJBSQuickDomain = @"com.jiboteng.quick";
NSString *const kJBSQuickPrefsChanged = @"com.jiboteng.quick/preferences";

CGFloat JBSQuickPrefDouble(NSString *key, CGFloat fallback) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kJBSQuickDomain);
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return fallback;
}

BOOL JBSQuickPrefBool(NSString *key, BOOL fallback) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kJBSQuickDomain);
    /* 关键：CFBoolean 只响应 boolValue，NSNumber 也响应。但如果用户存过字符串
     * "0"/"1"（手工改 plist 会这样），boolValue 会返回 YES —— 所以要显式判类型。 */
    if ([v isKindOfClass:NSNumber.class]) return [v boolValue];
    if ([v isKindOfClass:NSString.class]) {
        NSString *s = [(NSString *)v lowercaseString];
        if ([s isEqualToString:@"0"] || [s isEqualToString:@"no"] || [s isEqualToString:@"false"])
            return NO;
        return s.length > 0;
    }
    return fallback;
}

NSString *JBSQuickPrefString(NSString *key, NSString *fallback) {
    if (!key.length) return fallback;
    CFPreferencesAppSynchronize(CFSTR("com.jiboteng.quick"));
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           CFSTR("com.jiboteng.quick"));
    if ([v isKindOfClass:NSString.class]) return v;
    return fallback;
}

NSInteger JBSQuickPrefInt(NSString *key, NSInteger fallback) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kJBSQuickDomain);
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return fallback;
}

void JBSQuickSetPref(NSString *key, id value) {
    if (!key.length) return;
    if (value) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)value,
                                 (__bridge CFStringRef)kJBSQuickDomain);
    } else {
        CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL,
                                 (__bridge CFStringRef)kJBSQuickDomain);
    }
    CFPreferencesAppSynchronize((__bridge CFStringRef)kJBSQuickDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kJBSQuickPrefsChanged,
                                         NULL, NULL, true);
}

static NSString *JBSQuickLogPath(void) {
    static NSString *path = nil;
    if (path) return path;
    /* rootless 前缀是 /var/jb，但 /var/mobile 在所有方案里都是真实路径
     * （rootless 只把系统分区搬进 /var/jb，数据分区不变）。 */
    NSString *dir = @"/var/mobile/Library/JiboQuick";
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions:@(0755)} error:NULL];
    }
    path = [dir stringByAppendingPathComponent:@"quick.log"];
    return path;
}

void JBSQuickLog(NSString *format, ...) {
    if (!format) return;
    va_list ap;
    va_start(ap, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                      [NSDateFormatter localizedStringFromDate:NSDate.date
                                                     dateStyle:NSDateFormatterNoStyle
                                                     timeStyle:NSDateFormatterMediumStyle],
                      msg];
    /* 日志失败必须完全静默：日志本身不能让功能崩。
     * 追加而不是覆盖，否则只能看到最后一次。 */
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:JBSQuickLogPath()];
    if (fh) {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        } @catch (id e) { }
    } else {
        [line writeToFile:JBSQuickLogPath() atomically:YES
                 encoding:NSUTF8StringEncoding error:NULL];
    }
    /* 超过 512KB 就截一半，防止长期使用撑爆 */
    static unsigned long long lastCheck = 0;
    unsigned long long now = (unsigned long long)NSDate.date.timeIntervalSince1970;
    if (now - lastCheck > 60) {
        lastCheck = now;
        NSDictionary *attr = [NSFileManager.defaultManager
                              attributesOfItemAtPath:JBSQuickLogPath() error:NULL];
        if ([attr[NSFileSize] unsignedLongLongValue] > 512 * 1024) {
            NSData *all = [NSData dataWithContentsOfFile:JBSQuickLogPath()];
            NSUInteger half = all.length / 2;
            if (all && half > 0) {
                NSData *tail = [all subdataWithRange:NSMakeRange(half, all.length - half)];
                [tail writeToFile:JBSQuickLogPath() atomically:YES];
            }
        }
    }
}

void JBSQuickSeedDefaults(void) {
    /* 只补缺失键，绝不覆盖用户已改过的值。
     * 这就是 0.8.9 那个坑：Root.plist 的 default 只是设置页显示用，
     * 偏好域里没有键时 CFPreferencesGetAppBooleanValue 返回 NO（不是 default）。 */
    struct { const char *key; id value; } seeds[] = {
        {"Enabled",            @YES},
        {"HandleLength",       @140},
        {"HandleColorIndex",    @0},
        {"HandleEdgeRight",    @YES},
        {"SwipeToOpen",        @NO},
        {"RingRadius",         @86},
        {"RingItemDiameter",   @46},
        {"RevealThreshold",    @28},
        {"ActionScan",         @YES},
        {"ScanWeixinFirst",    @YES},   /* 扫一扫默认微信打头 */
        {"ActionPay",          @YES},
        {"ActionTransit",      @YES},
        {"ActionClipboard",    @YES},
        {"ActionScreenshot",   @YES},
        {"ActionRegion",       @NO},
        {"ActionTorch",        @NO},
        {"ActionRecord",       @YES},
        {"ActionMute",         @YES},
        {"ActionSettings",     @NO},
        {"HideInApps",         @"com.apple.camera"},
        {"HideOnScreenshot",   @YES},
        {"ClipHistoryEnabled", @YES},
        {"ClipMaxEntries",     @200},
    };
    NSInteger added = 0;
    for (size_t i = 0; i < sizeof(seeds) / sizeof(seeds[0]); i++) {
        NSString *key = [NSString stringWithUTF8String:seeds[i].key];
        CFPropertyListRef existing = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                               (__bridge CFStringRef)kJBSQuickDomain);
        if (existing) { CFRelease(existing); continue; }
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)seeds[i].value,
                                 (__bridge CFStringRef)kJBSQuickDomain);
        added++;
    }
    if (added > 0) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kJBSQuickDomain);
        JBSQuickLog(@"播种默认值 %ld 项", (long)added);
    }
}