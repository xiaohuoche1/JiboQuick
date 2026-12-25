#import "JBSSplitBridge.h"
#import "JBSQuick.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>

/* 分屏把 gsOpenFloatWindow 做成了全局 C 函数（不是 ObjC 方法），
 * 所以这里只要拿到函数指针就能用，不需要它的头文件、也不需要链它的库。
 *
 * 找符号两条路：
 *   1) dlsym(RTLD_DEFAULT)：tweak 被以 RTLD_GLOBAL 加载时直接能命中；
 *   2) dlopen(RTLD_NOLOAD) 已知路径再 dlsym：ellekit / Substrate 常用
 *      RTLD_LOCAL，这时全局空间里看不到，但镜像确实已经在这个进程里，
 *      RTLD_NOLOAD 只会拿句柄、不会重跑 constructor（重跑会把分屏的
 *      状态机再初始化一遍，桌面直接乱）。
 * 两条都失败 = 没装分屏，安静回退。 */

static const char *kJBSSplitDylibPaths[] = {
    "/var/jb/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib",
    "/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib",
    "/var/jb/usr/lib/TweakInject/JiboSplitCore.dylib",
    "/usr/lib/TweakInject/JiboSplitCore.dylib",
    NULL
};

static void *JBSSplitFloatFn(void) {
    static void *cached = NULL;
    static BOOL looked = NO;
    if (looked) return cached;
    looked = YES;
    cached = dlsym(RTLD_DEFAULT, "gsOpenFloatWindow");
    if (cached) {
        JBSQuickLog(@"分屏：全局符号命中 gsOpenFloatWindow=%p", cached);
        return cached;
    }
    for (int i = 0; kJBSSplitDylibPaths[i]; i++) {
        void *h = dlopen(kJBSSplitDylibPaths[i], RTLD_LAZY | RTLD_NOLOAD);
        if (!h) continue;
        cached = dlsym(h, "gsOpenFloatWindow");
        if (cached) {
            JBSQuickLog(@"分屏：镜像句柄命中 %s -> %p", kJBSSplitDylibPaths[i], cached);
            return cached;
        }
    }
    JBSQuickLog(@"分屏：没找到 gsOpenFloatWindow（未装或未注入），长按回退全屏");
    return NULL;
}

BOOL JBSSplitAvailable(void) {
    return JBSSplitFloatFn() != NULL;
}

BOOL JBSSplitOpenFloat(NSString *bundleId, NSString *title) {
    void (*fn)(CGPoint, NSString *, void (^)(NSString *)) = JBSSplitFloatFn();
    if (!fn || !bundleId.length) return NO;
    /* 分屏要建窗口，必须主线程 */
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSSplitOpenFloat(bundleId, title);
        });
        return YES;
    }
    UIScreen *sc = UIScreen.mainScreen;
    CGSize s = sc.bounds.size;
    /* spot 只是小窗的落点参考：给屏幕中上方，跟分屏面板自己调的落点一致 */
    CGPoint spot = CGPointMake(s.width * 0.5, s.height * 0.34);
    JBSQuickLog(@"分屏：打开小窗 %@（%@）", bundleId, title ?: @"-");
    fn(spot, bundleId, ^(NSString *error) {
        if (error.length) {
            JBSQuickLog(@"分屏：小窗打开失败 %@ -> %@", bundleId, error);
            JBSHapticNotify(NO);
            /* 不弹窗：桌面这一层弹出来的卡片会被短柄/环自己的窗口挡掉点击，
             * 用户只会看到一个点不动的框。失败就让调用方回退全屏，行为可感知。 */
        } else {
            JBSQuickLog(@"分屏：小窗已打开 %@", bundleId);
            JBSHapticNotify(YES);
        }
    });
    return YES;
}
