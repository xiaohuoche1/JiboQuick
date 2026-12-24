#ifndef JBS_QUICK_H
#define JBS_QUICK_H

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
/* CFPreferences 是这套插件读偏好的唯一入口（NSUserDefaults 在 SpringBoard 里
 * 读不到越狱域的 data 容器路径），所以 CoreFoundation 必须显式引入。 */
#import <CoreFoundation/CoreFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 偏好域：所有组件共用一份，设置页写这里，运行时读这里。 */
extern NSString *const kJBSQuickDomain;

/* 偏好读取。两个组件都要用，所以放在公共头里而不是各自的 .m 里做 static ——
 * 同名 static 函数在两个翻译单元里各写一份，改规则时必然漏掉一个。 */
CGFloat JBSQuickPrefDouble(NSString *key, CGFloat fallback);
/* 动作是否处于开启状态：torch / mute / record，其余返回 NO */
BOOL JBSActionIsOn(NSString *ident);
/* 0=light 1=medium 2=heavy；受 HapticEnabled 开关控制 */
void JBSHapticImpact(int style);
void JBSHapticNotify(BOOL ok);
/* 当前前台 App 的 bundle id（无则 nil）；后台线程安全 */
NSString *JBSFrontBundleId(void);
/* bundle id 对应的 App 显示名，查不到返回 nil */
NSString *JBSAppDisplayName(NSString *bundleId);
BOOL JBSQuickPrefBool(NSString *key, BOOL fallback);
NSInteger JBSQuickPrefInt(NSString *key, NSInteger fallback);
NSString * _Nullable JBSQuickPrefString(NSString *key, NSString * _Nullable fallback);
void JBSQuickSetPref(NSString *key, id _Nullable value);

/* 所有偏好变更都通过这个 Darwin 通知广播，SpringBoard 侧立刻重读。 */
extern NSString *const kJBSQuickPrefsChanged;

/* 运行日志（写到 /var/mobile/Library/JiboQuick/quick.log，失败就静默）。 */
void JBSQuickLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/* 接管 RecorderBubble 的 RPDaemonProxyHook -initWithTarget:，捕获录制入口实例。
 * 必须在 SpringBoard 启动早期（install）就装，晚了实例已经建好了。 */
void JBSInstallRecordingHookCapture(void);

/* 剪贴板历史面板。 */
BOOL JBSQuickOpenClipboardHistory(void);

/* 区域截屏：弹出选框，确认后按选区裁剪。返回 NO 表示没有前台 scene 或已开着。 */
BOOL JBSQuickRegionShotOpen(void);

/* 插件版本号：唯一来源，JBSEntry 的载入日志、设置页标题、更新弹窗都读它。
 * 出包时必须与 control 的 Version 一致（Tests/test_deployment.py 会查）。 */
NSString *JBSPluginVersion(void);

/* 本版（以及跨版本升级时中间漏看的那几版）的更新内容。行首已经带「· 」，
 * 直接拼成 message 就能用。fromVer 为空表示首次安装，只回当前版本。 */
NSArray<NSString *> *JBSReleaseNotesSince(NSString * _Nullable fromVer);

/* SpringBoard 侧：版本变了就弹一次"更新内容"，弹完写 LastSeenVersion。
 * 首次安装也弹（让用户知道装了什么）。同一次进程内最多弹一次。 */
void JBSShowUpdateNotesIfNeeded(void);

/* 设置页「查看更新内容」按钮：无条件弹当前版本，不改 LastSeenVersion。 */
void JBSShowUpdateNotesNow(void);

/* 首次安装播种默认值。缺失键就写一份，已有键绝不覆盖 ——
 * 0.8.9 那个"呼出永远失效"就是因为只写不播种，Root.plist 的 default 只是显示值。 */
void JBSQuickSeedDefaults(void);

NS_ASSUME_NONNULL_END

#endif /* JBS_QUICK_H */