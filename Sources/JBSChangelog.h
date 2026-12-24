#ifndef JBS_CHANGELOG_H
#define JBS_CHANGELOG_H

#import <Foundation/Foundation.h>

/* 版本号与更新内容的**唯一数据源**。
 *
 * 为什么放在头文件里用 static inline，而不是放 JBSCommon.m 里做全局函数：
 * 设置页（Preferences）是独立进程、独立的编译单元，只编 Prefs.m + JBSLicense.m，
 * 主插件 dylib 里的符号它一个都链不到（-undefined dynamic_lookup 让编译过得去，
 * 真机 dlopen 时才报 "symbol not found in flat namespace '_JBSQuickLog'"）。
 * static inline 各自内联一份，两边都能用，不产生跨 TU 符号。 */

/* 出包时这一行的版本必须与 control 的 Version 一致（Tests/test_deployment.py 会查）。 */
static inline NSString *JBSChangelogVersion(void) { return @"1.3.56"; }

/* 每出一版在末尾追加一条，顺序即时间顺序。只写用户能感知的变化。 */
static inline NSArray<NSDictionary *> *JBSChangelogTable(void) {
    return @[
        @{@"v": @"1.3.47", @"n": @[@"注销方式只剩「彻底注销」和「ldrestart」，去掉了软重载",
                                  @"面板行尾的长按提示默认不显示，说明挪进设置页"]},
        @{@"v": @"1.3.48", @"n": @[@"打开 App 的请求全部移到后台队列，点下去面板不再卡住"]},
        @{@"v": @"1.3.49", @"n": @[@"修掉每分钟刷满日志的短柄布局记录",
                                  @"隐藏名单轮询放慢到 2 秒，短柄不再每两秒重排"]},
        @{@"v": @"1.3.50", @"n": @[@"点开 App 后 1 秒回头看一眼前台，没上屏就自动补激活"]},
        @{@"v": @"1.3.51", @"n": @[@"扫一扫：点=微信，长按=支付宝",
                                  @"付款码：点=支付宝，长按=微信（微信只能到收付款页）"]},
        @{@"v": @"1.3.52", @"n": @[@"自定义槽位从两个增加到五个",
                                  @"槽位的图标、预启动跟着改为五槽通用"]},
        @{@"v": @"1.3.53", @"n": @[@"每次更新后自动弹一次「更新内容」"]},
        @{@"v": @"1.3.54", @"n": @[@"修好设置页打不开的问题（1.3.53 引入的符号找不到）"]},
        @{@"v": @"1.3.55", @"n": @[@"更新内容不再弹到桌面上（会挡住桌面、点不掉）",
                                  @"改成打开设置页时弹，点「知道了」就不再打扰"]},
        @{@"v": @"1.3.56", @"n": @[@"删掉设置里「扫一扫 / 付款码 用哪个 App」那组开关",
                                  @"扫一扫固定：点=微信，长按=支付宝"]},
    ];
}

#endif
