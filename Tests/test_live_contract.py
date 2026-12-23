#!/usr/bin/env python3
"""静态契约检查：源码里出现的每个私有类名/选择器，都必须有防御性判空。

越狱插件最常见的崩溃不是"逻辑错"，而是"我以为这个类存在"。
iOS 小版本更新会把私有类改名或删掉，直接 objc_msgSend 就是 EXC_BAD_ACCESS。
本测试扫描源码，凡是 objc_getClass("X") 之后立刻发消息的地方，
断言有对应的 respondsToSelector: 或判空 —— 没有就报出来。

另外检查几件具体的事：
  1) 所有窗口都必须 initWithWindowScene:（iOS 13+ 只给 frame 的窗口永不上屏）
  2) 短柄/环窗口的 hidden 必须被真正设置过
  3) updateSettingsWithBlock: 这种跨进程改别人 scene 的调用不能出现在本项目
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / 'Sources'

fails = []
checks = 0


def check(cond, msg):
    global checks
    checks += 1
    if not cond:
        fails.append(msg)


def strip_comments(src):
    """去掉 // 与 /* */ 注释，保留字符串字面量。

    为什么必须去注释：切片后判「哪一行在前」时，注释里提到的
    "pb.string" 会被当成真实读取点。本次真实翻车 —— 方法体里的注释
    写着「这个检查必须排在 pb.string 之前」，它的偏移比真正的过滤代码更靠前，
    CI 上稳定误报，而源码顺序其实是对的。
    顺序：先把字符串替换成占位符（避免里面的 // 被当注释），再删块注释、行注释。
    """
    s = re.sub(r'"(?:[^"\\\n]|\\.)*"', '""', src)
    s = re.sub(r'/\*.*?\*/', '', s, flags=re.S)
    s = re.sub(r'//[^\n]*', '', s)
    return s


def main():
    files = sorted(SRC.glob('*.m'))
    check(len(files) >= 6, f'expected >=6 sources, found {len(files)}')

    for f in files:
        raw = f.read_text()

        # ---- 1) objc_getClass 之后必须有防御
        for m in re.finditer(r'objc_getClass\("(\w+)"\)', raw):
            cls = m.group(1)
            tail = raw[m.end():m.end() + 900]
            guarded = ('if (!cls)' in tail or 'if (cls)' in tail
                       or '? cls' in tail or 'cls ?' in tail
                       or 'if (shared' in tail or 'if (d)' in tail
                       or '&& [shared respondsToSelector' in tail
                       or '&& [' in tail)
            check(guarded,
                  f'{f.name}: objc_getClass("{cls}") is used without a nil guard — '
                  f'a missing private class would crash on this line')

        # ---- 2) respondsToSelector 必须先于调用（有 @try 的也算合格）
        for m in re.finditer(r'Class (\w+) = objc_getClass\("(\w+)"\)', raw):
            name = m.group(1)
            tail = raw[m.end():m.end() + 1200]
            check(('respondsToSelector' in tail) or ('@try' in tail),
                  f'{f.name}: class {name} is used but never checked with '
                  f'respondsToSelector: nor wrapped in @try')

    # ---- 3) 窗口必须带 scene
    ctrl = (SRC / 'JBSQuickController.m')
    check(ctrl.exists(), 'JBSQuickController.m missing')
    if ctrl.exists():
        c = ctrl.read_text()
        check('initWithWindowScene:' in c,
              'JBSQuickController must create windows with initWithWindowScene:')
        check('initWithFrame:CGRectMake(0,0,56,140)' not in c.replace(' ', ''),
              'found a frame-only window creation (would never appear on iOS 13+)')

        for m in re.finditer(r'initWithWindowScene:', c):
            tail = c[m.end():m.end() + 700]
            check('.hidden = NO' in tail or 'hidden = NO' in tail,
                  'a window is created without ever setting hidden = NO — '
                  'it would be created but never shown')

        # ---- 5) 短柄窗口的 hitTest 必须让背景穿透
        check('hitTest:(CGPoint)point withEvent:' in c,
              'JBSHandleWindow must override hitTest:withEvent: to let background taps through')
        tail = c[c.find('hitTest:(CGPoint)point withEvent:'):][:900]
        check('return nil' in tail,
              'hitTest: override must return nil for non-handle areas (background passthrough)')

    # ---- 4) 禁止跨进程改别人 scene
    forbidden = ['updateSettingsWithBlock:', 'RBSAssertion', 'setPaneFrame:',
                 'reassertForeground', 'applyFrame:toScene:']
    for f in files:
        raw = f.read_text()
        for token in forbidden:
            check(token not in raw,
                  f'{f.name} contains "{token}" — that path mutated other apps\' '
                  f'scenes from SpringBoard and crashed the desktop (0.9.0 post-mortem)')

    # ---- 6) 每次 CFPreferences 读取都要有 fallback
    common = (SRC / 'JBSCommon.m')
    check(common.exists(), 'JBSCommon.m missing')
    if common.exists():
        cs = common.read_text()
        check('JBSQuickSeedDefaults' in cs, 'seed function missing')
        check('CFPreferencesAppSynchronize' in cs,
              'seeding must synchronize, otherwise the write may not be visible immediately')

    # ---- 7/8) 剪贴板：轮询与敏感过滤顺序（都要在去注释后的文本上判）
    clip = (SRC / 'JBSClipStore.m')
    check(clip.exists(), 'JBSClipStore.m missing')
    if clip.exists():
        cl = strip_comments(clip.read_text())

        poll = cl[cl.find('- (void)poll'):][:900]
        check('changeCount' in poll, 'poll must use changeCount to detect changes')
        # 关键：必须是"比较之后提前返回"，只出现 changeCount 不算数。
        check(re.search(r'if\s*\(\s*\w+\s*==\s*self\.lastChangeCount\s*\)\s*return', poll) is not None,
              'poll must compare changeCount and return early; without the comparison it '
              'reads pasteboard contents on every tick and triggers the system paste prompt')
        idx_cc = poll.find('changeCount')
        idx_str = poll.find('.string')
        check(idx_str == -1 or idx_cc < idx_str,
              'poll reads pasteboard contents BEFORE checking changeCount — '
              'that would trigger the system paste prompt on every tick')

        # 定位基准必须是方法体的开括号，而不是方法名/签名 ——
        # 签名里有 "(UIPasteboard *)pb"，用 find('pb.string') 会把签名误判成读取。
        sig = cl.find('- (void)captureFromPasteboard')
        check(sig != -1, 'captureFromPasteboard: method missing')
        if sig != -1:
            body_start = cl.find('{', sig)
            check(body_start != -1, 'cannot locate capture method body')
            if body_start != -1:
                nxt = cl.find('\n- (', body_start)
                cap = cl[body_start:(nxt if nxt != -1 else body_start + 2000)]
                idx_concealed = cap.find('kJBSConcealedType')
                idx_string = cap.find('pb.string')
                check(idx_concealed != -1, 'concealed type filter missing from the method body')
                # 1.3.23 起 SpringBoard 侧根本不再用公开的 pb.string（会触发系统
                # 粘贴授权，真机上把 SpringBoard 直接带走），改成私有取法。
                # 所以"完全不出现 pb.string"是最好的状态；若以后有人写回去，
                # 仍然要求它排在敏感类型过滤之后。
                check(idx_string == -1 or idx_concealed < idx_string,
                      'concealed-type filter must run BEFORE reading pasteboard.string, '
                      'otherwise the sensitive content is already read and shown in the prompt')

    print(f'live contract: checks={checks} failures={len(fails)}')
    for x in fails:
        print('  FAIL:', x)
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())