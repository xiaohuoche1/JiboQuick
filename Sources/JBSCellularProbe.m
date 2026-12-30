#import "JBSQuick.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 蜂窝模式探针（只读，不改任何设置）。
 *
 * 目的：在 SpringBoard 进程里先摸清 iOS 16.5 上能读到哪些蜂窝类、实例、
 * 私有接口和偏好键，判断后面做「5G 自动 / 5G 打开 / LTE」点按切换有没有
 * 可读的当前档、可写的通道。本包只读取、写 quick.log，不调用任何写入接口。
 *
 * 第一版探测的是 CoreTelephonyClient 这个 ObjC 类，结果参考代码里猜的
 * RAT 偏好选择器全部不存在。这一版改探老式 C API CTServerConnection
 * （和现成 NetworkManagerReborn 同一条路），只解析符号、读常量、建连接，
 * 绝不调用 setter。日志前缀 [JiBoRadio]。
 */

typedef void *CTServerConnectionRef;

/* 连接事件回调：探针阶段空实现即可。 */
static void JBSRadioNoopCallback(void *a, void *b) {}

static BOOL JBSRadioKeyMatches(NSString *key) {
    static NSString *needles[] = {
        @"mode", @"data", @"nr", @"5g", @"lte", @"radio",
        @"cellular", @"voice", @"network", @"access", @"rat",
        @"subs", @"carrier", @"preferred", nil
    };
    NSString *k = key.lowercaseString;
    for (NSInteger i = 0; needles[i]; i++) {
        if ([k containsString:needles[i]]) return YES;
    }
    return NO;
}

static void JBSRadioProbePrefDomain(NSString *domain) {
    CFStringRef d = (__bridge CFStringRef)domain;
    CFArrayRef keys = CFPreferencesCopyKeyList(d, kCFPreferencesCurrentUser,
                                                kCFPreferencesCurrentHost);
    if (!keys) {
        JBSQuickLog(@"[JiBoRadio] 域 %@ 无键表", domain);
        return;
    }
    @try {
        NSArray *list = (__bridge NSArray *)keys;
        for (NSString *k in list) {
            if (!JBSRadioKeyMatches(k)) continue;
            CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, d);
            if (v) {
                JBSQuickLog(@"[JiBoRadio] %@ :: %@ = %@", domain, k, (__bridge id)v);
                CFRelease(v);
            } else {
                JBSQuickLog(@"[JiBoRadio] %@ :: %@ = <nil>", domain, k);
            }
        }
    } @catch (id e) {
        JBSQuickLog(@"[JiBoRadio] 读域 %@ 异常 %@", domain, e);
    }
    CFRelease(keys);
}

static void JBSRadioProbeClassExists(NSString *name) {
    Class cls = NSClassFromString(name);
    JBSQuickLog(@"[JiBoRadio] 类%@: %@", cls ? @"存在" : @"不存在", name);
}

static void JBSRadioProbeNetworkInfo(void) {
    Class niCls = NSClassFromString(@"CTTelephonyNetworkInfo");
    if (!niCls) { JBSQuickLog(@"[JiBoRadio] CTTelephonyNetworkInfo 不存在"); return; }
    @try {
        id alloc = ((id (*)(id, SEL))objc_msgSend)(niCls, sel_registerName("alloc"));
        id ni = nil;
        if (alloc) ni = ((id (*)(id, SEL))objc_msgSend)(alloc, sel_registerName("init"));
        if (!ni) { JBSQuickLog(@"[JiBoRadio] networkInfo 实例为空"); return; }

        SEL raSel = sel_registerName("currentRadioAccessTechnology");
        if ([ni respondsToSelector:raSel]) {
            id ra = ((id (*)(id, SEL))objc_msgSend)(ni, raSel);
            JBSQuickLog(@"[JiBoRadio] 当前接入技术 = %@", ra);
        }

        SEL carrierSel = sel_registerName("subscriberCellularProvider");
        if ([ni respondsToSelector:carrierSel]) {
            id carrier = ((id (*)(id, SEL))objc_msgSend)(ni, carrierSel);
            if (carrier) {
                SEL nameSel = sel_registerName("carrierName");
                SEL mccSel = sel_registerName("mobileCountryCode");
                SEL mncSel = sel_registerName("mobileNetworkCode");
                SEL isoSel = sel_registerName("isoCountryCode");
                if ([carrier respondsToSelector:nameSel])
                    JBSQuickLog(@"[JiBoRadio] 运营商 = %@",
                                ((id (*)(id, SEL))objc_msgSend)(carrier, nameSel));
                if ([carrier respondsToSelector:mccSel])
                    JBSQuickLog(@"[JiBoRadio] MCC = %@",
                                ((id (*)(id, SEL))objc_msgSend)(carrier, mccSel));
                if ([carrier respondsToSelector:mncSel])
                    JBSQuickLog(@"[JiBoRadio] MNC = %@",
                                ((id (*)(id, SEL))objc_msgSend)(carrier, mncSel));
                if ([carrier respondsToSelector:isoSel])
                    JBSQuickLog(@"[JiBoRadio] ISO = %@",
                                ((id (*)(id, SEL))objc_msgSend)(carrier, isoSel));
            }
        }
    } @catch (id e) {
        JBSQuickLog(@"[JiBoRadio] networkInfo 异常 %@", e);
    }
}

/* 同一个 C 符号在 Mach-O 里可能有单下划线 / 双下划线前缀，逐个试。 */
static void *JBSRadioSym(void *handle, NSString *bare) {
    NSArray<NSString *> *names = @[
        bare,
        [@"_" stringByAppendingString:bare],
        [@"__" stringByAppendingString:bare]
    ];
    for (NSString *n in names) {
        void *p = dlsym(handle, [n UTF8String]);
        if (p) {
            JBSQuickLog(@"[JiBoRadio] 符号 %@ 命中", n);
            return p;
        }
    }
    JBSQuickLog(@"[JiBoRadio] 符号 %@ 不存在", bare);
    return NULL;
}

/* 读导出的 CFStringRef 全局变量（kCTRegistrationRATSelection*）。 */
static CFStringRef JBSRadioReadExtern(void *handle, NSString *bare) {
    NSArray<NSString *> *names = @[
        bare,
        [@"_" stringByAppendingString:bare],
        [@"__" stringByAppendingString:bare]
    ];
    for (NSString *n in names) {
        void *addr = dlsym(handle, [n UTF8String]);
        if (addr) {
            CFStringRef *ref = (CFStringRef *)addr;
            JBSQuickLog(@"[JiBoRadio] 常量 %@ = %@", n,
                        (__bridge id)(*ref ?: CFSTR("<nil>")));
            return *ref;
        }
    }
    JBSQuickLog(@"[JiBoRadio] 常量 %@ 不存在", bare);
    return NULL;
}

static void JBSRadioProbeLegacyCTServer(void) {
    void *h = dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony",
                     RTLD_LAZY);
    if (!h) h = dlopen("CoreTelephony", RTLD_LAZY);
    if (!h) {
        JBSQuickLog(@"[JiBoRadio] dlopen CoreTelephony 失败: %s", dlerror());
        return;
    }
    JBSQuickLog(@"[JiBoRadio] CoreTelephony 句柄 = %p", h);

    typedef CTServerConnectionRef (*JBSCreateFn)(CFAllocatorRef, void *, void *);
    JBSCreateFn create = (JBSCreateFn)JBSRadioSym(h, @"CTServerConnectionCreate");
    void *setSel = JBSRadioSym(h, @"CTServerConnectionSetRATSelection");
    void *getSel = JBSRadioSym(h, @"CTServerConnectionGetRATSelection");
    (void)setSel; (void)getSel;

    /* RAT 选择常量：6=LTE, 7=自动, 9=NR SA, 10=NR NSA, 11=NR(5G)。 */
    JBSRadioReadExtern(h, @"kCTRegistrationRATSelection6");
    JBSRadioReadExtern(h, @"kCTRegistrationRATSelection7");
    JBSRadioReadExtern(h, @"kCTRegistrationRATSelection9");
    JBSRadioReadExtern(h, @"kCTRegistrationRATSelection10");
    JBSRadioReadExtern(h, @"kCTRegistrationRATSelection11");

    if (create) {
        CTServerConnectionRef conn = create(kCFAllocatorDefault,
                                           (void *)JBSRadioNoopCallback, NULL);
        JBSQuickLog(@"[JiBoRadio] CTServerConnectionCreate 返回 = %p", conn);
    } else {
        JBSQuickLog(@"[JiBoRadio] create 符号解析失败，无法建连接");
    }
}

void JBSCellularProbeRun(void) {
    JBSQuickLog(@"[JiBoRadio] 开始只读探测（不改任何设置）");

    NSString *classNames[] = {
        @"CoreTelephonyClient", @"CTTelephonyNetworkInfo", @"CTCellularData",
        @"CTCellularDataPlan", @"CTCarrier", @"CTCellularController",
        @"CTCellularPlanManager", @"CTSubscriber", @"CTSubscriberInfo",
        @"CTSubscription", @"CTSubscriptionDescriptor", @"CTPlan",
        @"CTXPCServiceSubscriptionController", @"CTCellularCarrierService", nil
    };
    for (NSInteger i = 0; classNames[i]; i++) JBSRadioProbeClassExists(classNames[i]);

    JBSRadioProbeNetworkInfo();
    JBSRadioProbeLegacyCTServer();

    NSString *domains[] = {
        @"com.apple.carrier", @"com.apple.coretelephony",
        @"com.apple.telephony", @"com.apple.Cellular",
        @"com.apple.preferences.cellular", @"com.apple.phone", nil
    };
    for (NSInteger i = 0; domains[i]; i++) JBSRadioProbePrefDomain(domains[i]);

    JBSQuickLog(@"[JiBoRadio] 探测结束");
}
