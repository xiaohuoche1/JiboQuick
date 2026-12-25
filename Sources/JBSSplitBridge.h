#ifndef JBS_SPLIT_BRIDGE_H
#define JBS_SPLIT_BRIDGE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 季伯分屏（com.jiboteng.split）的悬浮小窗，不搬它那一万六千行代码，
 * 直接在同一个 SpringBoard 进程里按符号调它已经有验证的入口：
 *   void gsOpenFloatWindow(CGPoint spot, NSString *bundleId, void (^done)(NSString *error));
 * 两个插件同时只装一个时也能用：找不到符号就返回 NO，让调用方回退全屏打开。 */

/* 分屏是否在本进程里加载好（符号能找到）。 */
BOOL JBSSplitAvailable(void);

/* 把某个 App 以悬浮小窗浮起来。返回 NO 表示分屏没装/没加载/参数不合法，
 * 调用方应当回退到原来的全屏打开，不要当成错误弹窗。 */
BOOL JBSSplitOpenFloat(NSString *bundleId, NSString *_Nullable title);

NS_ASSUME_NONNULL_END

#endif
