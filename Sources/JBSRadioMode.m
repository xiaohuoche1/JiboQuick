#import "JBSQuick.h"
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 4G / 5G 两档切换（LTE ↔ NR）。
 *
 * iOS 16.5 上真正生效的通道是 CoreTelephonyClient 的 RAT 选择接口（对照
 * BandLock / iOS16 运行时头）：
 *   getPreferredDataSubscriptionContextSync:  取当前数据线路上下文
 *   getRatSelection:completion:               读当前 RAT 选择
 *   setRatSelection:selection:preferred:completion:  写 RAT 选择
 * selection 是 kCTRegistrationRATSelection 字符串（6=LTE，11=NR），
 * preferred 可与 selection 同值。老式 CTServerConnection C API 在本机
 * 实测下发不生效（1.3.114 状态栏不变），不再使用。
 * 全部走 NSClassFromString + 运行时选择器，缺接口只记日志、不崩。
 */

static id gRadioClient = nil;
static CFStringRef gConstLTE = NULL;
static CFStringRef gConstNR = NULL;

static CFStringRef JBRadioReadExtern(NSString *bare) {
    NSArray<NSString *> *names = @[
        bare,
        [@"_" stringByAppendingString:bare],
        [@"__" stringByAppendingString:bare]
    ];
    for (NSString *n in names) {
        void *addr = dlsym(RTLD_DEFAULT, [n UTF8String]);
        if (addr) return *(CFStringRef *)addr;
    }
    return NULL;
}

static void JBRadioEnsureLoaded(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gConstLTE = JBRadioReadExtern(@"kCTRegistrationRATSelection6");
        gConstNR = JBRadioReadExtern(@"kCTRegistrationRATSelection11");
        JBSQuickLog(@"蜂窝切换: constLTE=%p constNR=%p", gConstLTE, gConstNR);
    });
}

static Class JBRadioClientClass(void) {
    return NSClassFromString(@"CoreTelephonyClient");
}

static id JBRadioClient(void) {
    if (gRadioClient) return gRadioClient;
    Class c = JBRadioClientClass();
    if (!c) {
        JBSQuickLog(@"蜂窝切换: 找不到 CoreTelephonyClient 类");
        return nil;
    }
    gRadioClient = ((id (*)(id, SEL))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)(c, sel_registerName("alloc")),
        sel_registerName("init"));
    return gRadioClient;
}

typedef id (*JBClientErrFn)(id, SEL, NSError **);

/* 当前数据线路上下文；优先同步方法，回退订阅列表第一项。 */
static id JBRadioContext(id client) {
    if (!client) return nil;
    SEL sync = sel_registerName("getPreferredDataSubscriptionContextSync:");
    if ([client respondsToSelector:sync]) {
        NSError *err = nil;
        id ctx = ((JBClientErrFn)objc_msgSend)(client, sync, &err);
        if (err) JBSQuickLog(@"蜂窝切换: 取线路上下文 err=%@", err);
        if (ctx) return ctx;
    }
    SEL list = sel_registerName("getSubscriptionInfoWithError:");
    if ([client respondsToSelector:list]) {
        NSError *err = nil;
        id listObj = ((JBClientErrFn)objc_msgSend)(client, list, &err);
        if ([listObj isKindOfClass:NSArray.class] && [(NSArray *)listObj count] > 0) {
            return [listObj firstObject];
        }
    }
    JBSQuickLog(@"蜂窝切换: 取不到数据线路上下文");
    return nil;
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

/* 读 RAT 选择；返回 NR/LTE/Unknown。同步等待 completion，超时 2 秒。 */
static JBRadioMode JBRadioReadSelection(id client, id ctx) {
    if (!client || !ctx) return JBRadioModeUnknown;
    SEL s = sel_registerName("getRatSelection:completion:");
    if (![client respondsToSelector:s]) {
        JBSQuickLog(@"蜂窝切换: 无 getRatSelection:completion: 选择器");
        return JBRadioModeUnknown;
    }
    __block NSString *sel = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    void (^handler)(id, id, id) = ^(id a, id b, id err) {
        if ([a isKindOfClass:NSString.class]) sel = (NSString *)a;
        dispatch_semaphore_signal(sem);
    };
    ((void (*)(id, SEL, id, id))objc_msgSend)(client, s, ctx, handler);
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    JBSQuickLog(@"蜂窝切换: 当前 RAT 选择 = %@", sel);
    if (!sel) return JBRadioModeUnknown;
    if ([sel containsString:@"NR"]) return JBRadioModeNR;
    if ([sel containsString:@"LTE"]) return JBRadioModeLTE;
    return JBRadioModeUnknown;
}

JBRadioMode JBRadioCurrentMode(void) {
    id client = JBRadioClient();
    id ctx = JBRadioContext(client);
    JBRadioMode fromClient = JBRadioReadSelection(client, ctx);
    if (fromClient != JBRadioModeUnknown) return fromClient;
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
    id client = JBRadioClient();
    id ctx = JBRadioContext(client);
    CFStringRef target = (mode == JBRadioModeNR) ? gConstNR : gConstLTE;
    if (!client || !ctx || !target) {
        JBSQuickLog(@"蜂窝切换: 接口不全（client/上下文/常量缺失），无法切换");
        return NO;
    }
    NSString *targetStr = (__bridge NSString *)target;

    SEL setSel = sel_registerName("setRatSelection:selection:preferred:completion:");
    if (![client respondsToSelector:setSel]) {
        JBSQuickLog(@"蜂窝切换: 无 setRatSelection:selection:preferred:completion: 选择器");
        return NO;
    }

    __block NSError *err = nil;
    __block BOOL done = NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    void (^completion)(id) = ^(id e) {
        err = e;
        done = YES;
        dispatch_semaphore_signal(sem);
    };
    @try {
        ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(
            client, setSel, ctx, targetStr, targetStr, completion);
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    } @catch (id e) {
        JBSQuickLog(@"蜂窝切换: 下发异常 %@", e);
        return NO;
    }

    if (err) {
        JBSQuickLog(@"蜂窝切换: 写 RAT 返回错误 %@", err);
        return NO;
    }
    if (!done) JBSQuickLog(@"蜂窝切换: 写 RAT 超时未回包");
    JBSQuickSetPref(@"RadioMode", mode == JBRadioModeNR ? @"NR" : @"LTE");
    JBSQuickLog(@"蜂窝切换: 已下发 %@", mode == JBRadioModeNR ? @"NR(5G)" : @"LTE(4G)");
    return YES;
}

JBRadioMode JBRadioToggle(void) {
    JBRadioMode current = JBRadioCurrentMode();
    JBRadioMode target = (current == JBRadioModeLTE) ? JBRadioModeNR : JBRadioModeLTE;
    return JBRadioSetMode(target) ? target : JBRadioModeUnknown;
}
