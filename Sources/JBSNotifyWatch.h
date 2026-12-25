//
//  JBSNotifyWatch.h
//  JiboQuick
//
//  未读通知感知（1.3.90）。
//
//  需求：有未读通知时短柄轻微呼吸，面板里点一下能直接跳到对应 App。
//  做法不去轮询通知数据库（太重、还容易碰到加密库），而是在 SpringBoard 里
//  给"通知条目进/出列表"这两个调用点挂计数：
//
//    SBBulletinListController  -_addBulletin: / -_removeBulletin:
//
//  锁屏和通知中心的通知都会经过它。横幅（banner）不在这里，所以"横幅一来
//  就呼吸"这件事不做 —— 宁可少亮，也不要因为误判一直呼吸。
//
//  所有探测都带 respondsToSelector / @try，类或方法名变了就整段不生效，
//  日志里会写清楚"没挂上"，不会崩。
//

#ifndef JBS_NOTIFY_WATCH_H
#define JBS_NOTIFY_WATCH_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* 在 SpringBoard 启动时调一次（重复调用安全） */
void JBSNotifyWatchStart(void);

/* 当前未读条数（缓存值，可在主线程随便调） */
NSInteger JBSNotifyUnreadCount(void);

/* 最近一条通知来自哪个 App（bundle id），没有就 nil */
NSString * _Nullable JBSNotifyMostRecentBundleId(void);

/* 最近通知涉及的 App，新的在前，最多 8 个，已去重 */
NSArray<NSString *> *JBSNotifyRecentBundleIds(void);

/* 打开最近一条通知对应的 App。找不到就返回 NO。 */
BOOL JBSNotifyOpenMostRecent(void);

/* 用户主动看过通知中心（或手动清零）时把计数归零 */
void JBSNotifyResetCount(void);

NS_ASSUME_NONNULL_END

#endif /* JBS_NOTIFY_WATCH_H */
