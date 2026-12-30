#import "JBSQuick.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 4G / 5G 两档切换（LTE ↔ NR）。
 *
 * 真机探针（1.3.112/1.3.113）已确认：iOS 16.5 上 CoreTelephonyClient 这个
 * ObjC 类上没有 RAT 偏好读写接口；能用的是老式 C API CTServerConnection，
 * 和现成 NetworkManagerReborn 同一条路：
 *   _CTServerConnectionCreate(allocator, callback, info)
 *   _CTServerConnectionSetRATSelection(conn, selection, 0)
 * 常量 kCTRegistrationRATSelection6=LTE，11=NR。符号运行时 dlsym 解析，
 * 不直接链私有符号，缺接口只记日志、不崩。
 */

typedef void *JBRadioConnRef;

typedef JBRadioConnRef (*JBRadioCreateFn)(CFAllocatorRef, void *, void *);
typedef void (*JBRadioSetFn)(JBRadioConnRef, CFStringRef, void *);

static void *gRadioHandle = NULL;
static JBRadioCreateFn gCreate = NULL;
static JBRadioSetFn gSet = NULL;
static CFStringRef gConstLTE = NULL;
static CFStringRef gConstNR = NULL;

static void JBRadioNoopCallback(void *a, void *b) {}

/* 同一个 C 符号在 Mach-O 里可能有单/双下划线前缀，逐个试。 */
static void *JBRadioSym(void *handle, NSString *bare) {
    NSArray<NSString *> *names = @[
        bare,
        [@"_" stringByAppendingString:bare],
        [@"__" stringByAppendingString:bare]
    ];
    for (NSString *n in names) {
        void *p = dlsym(handle, [n UTF8String]);
        if (p) return p;
    }
    return NULL;
}

static CFStringRef JBRadioReadExtern(void *handle, NSString *bare) {
    NSArray<NSString *> *names = @[
        bare,
        [@"_" stringByAppendingString:bare],
        [@"__" stringByAppendingString:bare]
    ];
    for (NSString *n in names) {
        void *addr = dlsym(handle, [n UTF8String]);
        if (addr) return *(CFStringRef *)addr;
    }
    return NULL;
}

static void JBRadioEnsureLoaded(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gRadioHandle = dlopen(
            "/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony",
            RTLD_LAZY);
        if (!gRadioHandle) gRadioHandle = dlopen("CoreTelephony", RTLD_LAZY);
        if (!gRadioHandle) {
            JBSQuickLog(@"蜂窝切换: dlopen CoreTelephony 失败: %s", dlerror());
            return;
        }
        gCreate = (JBRadioCreateFn)JBRadioSym(gRadioHandle, @"CTServerConnectionCreate");
        gSet = (JBRadioSetFn)JBRadioSym(gRadioHandle, @"CTServerConnectionSetRATSelection");
        gConstLTE = JBRadioReadExtern(gRadioHandle, @"kCTRegistrationRATSelection6");
        gConstNR = JBRadioReadExtern(gRadioHandle, @"kCTRegistrationRATSelection11");
        JBSQuickLog(@"蜂窝切换: create=%p set=%p constLTE=%p constNR=%p",
                    (void *)gCreate, (void *)gSet, gConstLTE, gConstNR);
    });
}

/* 按当前驻留技术推断：含 NR 算 5G，其余算 4G/LTE。 */
static JBRadioMode JBRadioInferFromServing(void) {
    Class niCls = NSClassFromString(@"CTTelephonyNetworkInfo");
    if (!niCls) return JBRadioModeUnknown;
    @try {
        id ni = ((id (*)(id, SEL))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)(niCls, sel_registerName("alloc")),
            sel_registerName("init"));
        SEL raSel = sel_registerName("currentRadioAccessTechnology");
        if (ni && [ni respondsToSelector:raSel]) {
            id ra = ((id (*)(id, SEL))objc_msgSend)(ni, raSel);
            NSString *s = [ra description] ?: @"";
            if ([s containsString:@"NR"]) return JBRadioModeNR;
            return JBRadioModeLTE;
        }
    } @catch (id e) {
        JBSQuickLog(@"蜂窝切换: 读驻留技术异常 %@", e);
    }
    return JBRadioModeUnknown;
}

JBRadioMode JBRadioCurrentMode(void) {
    NSString *saved = JBSQuickPrefString(@"RadioMode", nil);
    if ([saved isEqualToString:@"LTE"]) return JBRadioModeLTE;
    if ([saved isEqualToString:@"NR"]) return JBRadioModeNR;
    return JBRadioInferFromServing();
}

NSString *JBRadioModeLabel(JBRadioMode mode) {
    switch (mode) {
        case JBRadioModeLTE: return @"4G";
        case JBRadioModeNR:  return @"5G";
        default:             return @"蜂窝";
    }
}

BOOL JBRadioSetMode(JBRadioMode mode) {
    JBRadioEnsureLoaded();
    CFStringRef sel = (mode == JBRadioModeNR) ? gConstNR : gConstLTE;
    if (!gCreate || !gSet || !gRadioHandle || !sel) {
        JBSQuickLog(@"蜂窝切换: 接口不全（create/set/常量缺失），无法切换");
        return NO;
    }
    @try {
        JBRadioConnRef conn = gCreate(kCFAllocatorDefault, (void *)JBRadioNoopCallback, NULL);
        if (!conn) {
            JBSQuickLog(@"蜂窝切换: 建连接返回空");
            return NO;
        }
        gSet(conn, sel, NULL);
        JBSQuickSetPref(@"RadioMode", mode == JBRadioModeNR ? @"NR" : @"LTE");
        JBSQuickLog(@"蜂窝切换: 已下发 %@", mode == JBRadioModeNR ? @"NR(5G)" : @"LTE(4G)");
        return YES;
    } @catch (id e) {
        JBSQuickLog(@"蜂窝切换: 下发异常 %@", e);
        return NO;
    }
}

JBRadioMode JBRadioToggle(void) {
    JBRadioMode current = JBRadioCurrentMode();
    JBRadioMode target = (current == JBRadioModeLTE) ? JBRadioModeNR : JBRadioModeLTE;
    return JBRadioSetMode(target) ? target : JBRadioModeUnknown;
}
