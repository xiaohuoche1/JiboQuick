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

NS_ASSUME_NONNULL_END

#endif
