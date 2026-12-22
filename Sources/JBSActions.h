#ifndef JBS_ACTIONS_H
#define JBS_ACTIONS_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class JBSQuickAction;

/* 某个 URL scheme 是否至少有应用能处理。
 * SpringBoard 里带 no-sandbox，不受 LSApplicationQueriesSchemes 限制。 */
BOOL JBSSchemeIsAvailable(NSString *scheme);

/* 执行动作：handler 优先，否则按 urlSchemes 顺序逐级尝试。 */
BOOL JBSRunQuickAction(JBSQuickAction *action);

/* 默认动作集，受偏好开关过滤。 */
NSArray<JBSQuickAction *> *JBSDefaultQuickActions(void);

NS_ASSUME_NONNULL_END

#endif /* JBS_ACTIONS_H */