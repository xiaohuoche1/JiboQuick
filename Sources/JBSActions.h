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

/* 面板展开时在后台把自定义槽的「显示名」解析成 bundle id，
 * 点下去才能直开。主线程不参与。 */
void JBSWarmCustomTargets(void);
/* 注销（按 RespringMode 走软重载 / killall SpringBoard / ldrestart） */
void JBSRespringNow(void);

/* 自定义槽显示 App 真实图标：填了 App（bundle id / 已解析的名字）就返回它的图标，
 * 链接或解析不到返回 nil。只查缓存，不枚举，可在主线程调。 */
UIImage * _Nullable JBSAppIconForCustomSlot(NSString *ident);

/* 默认动作集，受偏好开关过滤。 */
NSArray<JBSQuickAction *> *JBSDefaultQuickActions(void);

NS_ASSUME_NONNULL_END

#endif /* JBS_ACTIONS_H */