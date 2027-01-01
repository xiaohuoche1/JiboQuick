#ifndef JBS_SPLIT_PICKER_H
#define JBS_SPLIT_PICKER_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 「点分屏 → 先出来一个 → 在屏幕上选另一个 App」的那个选择器。
 * 传当前小窗的 bundleId（它留在上半），用户在网格里点一个 App 就拼成上下分屏。
 * 返回 NO 表示没弹出来（没有可用 scene 之类），调用方自己退到旧逻辑。 */
BOOL JBSSplitPickerShow(NSString *bundleId);

/* 有没有挂着的选择器（再点一次分屏时用来收掉，不叠加）。 */
BOOL JBSSplitPickerVisible(void);
void JBSSplitPickerDismiss(void);

NS_ASSUME_NONNULL_END

#endif
