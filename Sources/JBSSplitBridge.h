#ifndef JBS_SPLIT_BRIDGE_H
#define JBS_SPLIT_BRIDGE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 悬浮小窗。两套实现，按可用性挑一套，同一时刻只会有一套装钩子：
 *   1) 装了季伯分屏（com.jiboteng.split）→ 直接调它的 gsOpenFloatWindow，
 *      避免两个 dylib 抢同一个 scene settings 的 IMP；
 *   2) 没装 → 用本插件内建的引擎（Sources/split/，从季伯分屏移植过来，
 *      符号统一加了 jqs 前缀，与分屏同时存在也不会撞类名）。
 * 两边都失败才回退全屏打开。 */

BOOL JBSSplitAvailable(void);
BOOL JBSSplitOpenFloat(NSString *bundleId, NSString *_Nullable title);
/* 这个 bundle 的小窗是否开着 */
BOOL JBSSplitHasFloat(NSString *bundleId);
/* 关掉这个 bundle 的小窗（没有就返回 NO） */
BOOL JBSSplitCloseFloat(NSString *bundleId);

/* 分屏另一半的候选列表：桌面上的 App（[{bid,name}]，已按名字排好序）。
 * exclude 那个 bundle 不会出现（它就是已经在手里的这一个）。 */
NSArray<NSDictionary *> *JBSSplitAppChoices(NSString *_Nullable excludeBundleId);

/* 把两个 App 拼成上下分屏：floatBundle 是当前小窗（半个屏），partnerBundle 由选择器挑。
 * floatOnTop=YES 表示当前小窗在上半。返回 NO 表示没发出去（引擎不在或小窗已关）。 */
BOOL JBSSplitPairWith(NSString *floatBundle, NSString *partnerBundle, BOOL floatOnTop);

/* 「结束进程」：把我们开过的 App（小窗 / 上下分屏 / 全屏）窗口先收掉，再逐个 SIGKILL，
 * 和季伯分屏面板里那颗「结束」是同一套做法。返回 NO 表示没有可结束的目标。 */
BOOL JBSEndOpenedApps(void);

NS_ASSUME_NONNULL_END

#endif
