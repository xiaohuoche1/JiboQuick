#import "JBSQuick.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 蜂窝模式探针（只读，不改任何设置）。
 *
 * 目的：在 SpringBoard 进程里先摸清 iOS 16.5 上能读到哪些蜂窝相关的类、实例、
 * 方法签名和偏好键，判断后面做「5G 自动 / 5G 打开 / LTE」点按切换有没有可读
 * 的当前档、可写的偏好域。本包只读取、写 quick.log，不做任何写入。
 *
 * 所有类名 / 选择器都走动态探测，缺类缺方法只记日志，不抛异常。日志前缀
 * 统一 [JiBoRadio]，真机排障时按这个前缀筛。
 */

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
    if (cls) {
        JBSQuickLog(@"[JiBoRadio] 类存在: %@", name);
    } else {
        JBSQuickLog(@"[JiBoRadio] 类不存在: %@", name);
    }
}

/* 把某个实例/类里方法名命中关键字的选择器列出来，方便对接口名。 */
static void JBSRadioDumpMethods(id target, BOOL isClass) {
    if (!target) return;
    @try {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(isClass ? (Class)target : [target class], &count);
        NSMutableArray<NSString *> *hits = [NSMutableArray array];
        static NSString *kw[] = {
            @"Radio", @"RAT", @"Preference", @"NR", @"DataMode",
            @"Subs", @"Context", @"Carrier", @"Preferred", nil
        };
        for (unsigned int i = 0; i < count; i++) {
            SEL sel = method_getName(methods[i]);
            const char *name = sel_getName(sel);
            if (!name) continue;
            NSString *s = [NSString stringWithUTF8String:name];
            for (NSInteger k = 0; kw[k]; k++) {
                if ([s containsString:kw[k]]) { [hits addObject:s]; break; }
            }
        }
        free(methods);
        JBSQuickLog(@"[JiBoRadio] 方法表命中 %@ (%u 个): %@",
                    [target description], count, [hits componentsJoinedByString:@", "]);
    } @catch (id e) {
        JBSQuickLog(@"[JiBoRadio] dump 方法表异常 %@", e);
    }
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
        } else {
            JBSQuickLog(@"[JiBoRadio] networkInfo 无 currentRadioAccessTechnology");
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
            } else {
                JBSQuickLog(@"[JiBoRadio] carrier 实例为空");
            }
        }
    } @catch (id e) {
        JBSQuickLog(@"[JiBoRadio] networkInfo 异常 %@", e);
    }
}

static void JBSRadioProbeCoreTelephonyClient(void) {
    Class cls = NSClassFromString(@"CoreTelephonyClient");
    if (!cls) {
        JBSQuickLog(@"[JiBoRadio] CoreTelephonyClient 不存在");
        return;
    }

    id client = nil;
    @try {
        dispatch_queue_t q = dispatch_queue_create("com.jibo.radio.probe", DISPATCH_QUEUE_SERIAL);
        id alloc = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("alloc"));
        SEL initQ = sel_registerName("initWithQueue:");
        if (alloc && [cls instancesRespondToSelector:initQ]) {
            client = ((id (*)(id, SEL, dispatch_queue_t))objc_msgSend)(alloc, initQ, q);
        } else {
            client = alloc;
        }
        JBSQuickLog(@"[JiBoRadio] CoreTelephonyClient 实例 = %@", client);
    } @catch (id e) {
        JBSQuickLog(@"[JiBoRadio] 实例化 CoreTelephonyClient 异常 %@", e);
    }

    if (!client) return;

    JBSRadioDumpMethods(client, NO);

    /* 当前数据线路上下文：优先 getCurrentDataSubscriptionContextSync:，
     * 备选 getCurrentDataSubscriptionContext。只读。 */
    id context = nil;
    @try {
        SEL sync = sel_registerName("getCurrentDataSubscriptionContextSync:");
        SEL plain = sel_registerName("getCurrentDataSubscriptionContext");
        if ([client respondsToSelector:sync]) {
            NSError *err = nil;
            context = ((id (*)(id, SEL, NSError **))objc_msgSend)(client, sync, &err);
            JBSQuickLog(@"[JiBoRadio] 数据上下文(getCurrentDataSubscriptionContextSync:) = %@ err=%@",
                        context, err);
        } else if ([client respondsToSelector:plain]) {
            context = ((id (*)(id, SEL))objc_msgSend)(client, plain);
            JBSQuickLog(@"[JiBoRadio] 数据上下文(getCurrentDataSubscriptionContext) = %@", context);
        } else {
            JBSQuickLog(@"[JiBoRadio] client 无取数据上下文的选择器");
        }
    } @catch (id e) {
        JBSQuickLog(@"[JiBoRadio] 取上下文异常 %@", e);
    }

    if (context) JBSRadioDumpMethods(context, NO);

    /* 候选 RAT 偏好读取接口：只记 respondsToSelector，不拿未初始化参数去调。 */
    NSArray<NSString *> *getters = @[
        @"getRadioAccessTechnologyPreference:context:error:",
        @"copyRadioAccessTechnologyPreference:context:error:",
        @"getRATPreference:context:error:",
        @"getRadioAccessTechnologyPreference:error:",
        @"radioAccessTechnologyPreference",
        @"preferredDataMode",
        @"preferredNRMode"
    ];
    for (NSString *name in getters) {
        SEL sel = NSSelectorFromString(name);
        BOOL ok = [client respondsToSelector:sel];
        JBSQuickLog(@"[JiBoRadio] getter respondsToSelector %@ = %d", name, ok);
    }

    /* 候选写入接口同样只记存在性，探针阶段绝不调用。 */
    NSArray<NSString *> *setters = @[
        @"setRadioAccessTechnologyPreference:context:error:",
        @"setRATPreference:context:error:",
        @"setPreferredRadioAccessTechnology:context:error:",
        @"setPreferredDataMode:context:error:"
    ];
    for (NSString *name in setters) {
        SEL sel = NSSelectorFromString(name);
        BOOL ok = [client respondsToSelector:sel];
        JBSQuickLog(@"[JiBoRadio] setter exists %@ = %d", name, ok);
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
    JBSRadioProbeCoreTelephonyClient();

    NSString *domains[] = {
        @"com.apple.carrier", @"com.apple.coretelephony",
        @"com.apple.telephony", @"com.apple.Cellular",
        @"com.apple.preferences.cellular", @"com.apple.phone", nil
    };
    for (NSInteger i = 0; domains[i]; i++) JBSRadioProbePrefDomain(domains[i]);

    JBSQuickLog(@"[JiBoRadio] 探测结束");
}
