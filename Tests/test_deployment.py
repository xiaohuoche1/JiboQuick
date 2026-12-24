#!/usr/bin/env python3
"""元数据可部署性检查。

编译能过、包能打出来，不代表装上能用。这个脚本检查那些"装上去才发现"的问题：
  1) control 里的包名/版本/架构和 generate_metadata.py 一致
  2) 注入过滤器只指向 com.apple.springboard（打错字=插件永不加载）
  3) PreferenceLoader 入口的 bundle/detail/icon 名字必须和真实文件对得上
     （对不上 = 设置页出现一行点了没反应，或者一行空白）
  4) 图标三档尺寸与 PNG 头一致，且 bundle 与入口目录各一份、内容相同
  5) Info.plist 的 CFBundleExecutable 必须等于 Makefile 期望的文件名
  6) Root.plist 里所有 cell 类型必须是系统认识的那几种
"""
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUNDLE = ROOT / 'layout/Library/PreferenceBundles/JiboQuickPrefs.bundle'
ENTRY = ROOT / 'layout/Library/PreferenceLoader/Preferences/JiboQuick.plist'
FILTER = ROOT / 'JiboQuick.plist'
CONTROL = ROOT / 'control'
MAKE = ROOT / 'Makefile'
ICON = 'JiboQuickIcon'

fails = []
checks = 0


def check(cond, msg):
    global checks
    checks += 1
    if not cond:
        fails.append(msg)


def main():
    for need in [BUNDLE / 'Root.plist', BUNDLE / 'Info.plist', ENTRY, FILTER, CONTROL]:
        check(need.exists(), f'missing {need.relative_to(ROOT)}')
        if not need.exists():
            print(f'FAIL early: {need} not generated; run generate_metadata.py')
            return 1

    # ---- 1) control
    ctrl = CONTROL.read_text()
    def field(name):
        m = re.search(rf'(?m)^{name}:\s*(.+)$', ctrl)
        return m.group(1).strip() if m else ''

    check(field('Package') == 'com.jiboteng.quick', f'Package is {field("Package")!r}')
    check(re.fullmatch(r'\d+\.\d+\.\d+', field('Version')) is not None,
          f'Version is {field("Version")!r} (want x.y.z)')
    check(field('Architecture') == 'iphoneos-arm64',
          f'Architecture is {field("Architecture")!r} (rootless expected here; '
          f'roothide is rewritten at package time)')
    check('季伯快捷' in field('Name'), f'Name is {field("Name")!r}')
    check('mobilesubstrate' in field('Depends'), 'Depends must include mobilesubstrate')
    check('firmware (>= 15.0)' in field('Depends'), 'Depends must declare firmware >= 15.0')

    # ---- 2) 注入过滤器
    filt = plistlib.loads(FILTER.read_bytes())
    bundles = filt.get('Filter', {}).get('Bundles', [])
    check(bundles == ['com.apple.springboard'],
          f'filter bundles = {bundles} — a typo here means the tweak never loads')

    # ---- 3) PreferenceLoader 入口
    entry = plistlib.loads(ENTRY.read_bytes())['entry']
    check(entry.get('bundle') == 'JiboQuickPrefs', f'entry bundle = {entry.get("bundle")!r}')
    info = plistlib.loads((BUNDLE / 'Info.plist').read_bytes())
    # 两种写法都合法，但只能二选一：
    #   a) 老写法 detail + isController（PreferenceLoader 自己实例化）
    #   b) 通用写法只给 bundle（Preferences 按 NSPrincipalClass 实例化）
    # 现在的约定是 b：a 在 roothide 上会给不完整的对象发消息，一点行就闪退。
    if entry.get('detail'):
        check(entry.get('isController') is True,
              'entry with detail must also set isController')
        check(entry.get('detail') == info.get('NSPrincipalClass'),
              f'entry detail {entry.get("detail")!r} != Info NSPrincipalClass')
    else:
        check(not entry.get('isController'),
              'entry without detail must not set isController')
        check(bool(info.get('NSPrincipalClass')),
              'bundle Info.plist must declare NSPrincipalClass when entry has no detail')
    check(entry.get('bundle') == BUNDLE.name.replace('.bundle', ''),
          f'entry bundle {entry.get("bundle")!r} must match directory {BUNDLE.name}')
    icon_name = entry.get('icon', '')
    check(icon_name.startswith(ICON) and icon_name.endswith('.png'),
          f'entry icon {icon_name!r} does not look like {ICON}*.png')

    # ---- 4) 图标
    for suffix, size in [('', 29), ('@2x', 58), ('@3x', 87)]:
        name = f'{ICON}{suffix}.png'
        for base in [BUNDLE, ENTRY.parent]:
            f = base / name
            check(f.exists(), f'missing {name} in {base.name}')
            if not f.exists():
                continue
            raw = f.read_bytes()
            check(raw[:8] == b'\x89PNG\r\n\x1a\n', f'{name} is not a PNG')
            w = int.from_bytes(raw[16:20], 'big')
            h = int.from_bytes(raw[20:24], 'big')
            check((w, h) == (size, size), f'{name} is {w}x{h}, expected {size}x{size}')
        a, b = BUNDLE / name, ENTRY.parent / name
        if a.exists() and b.exists():
            check(a.read_bytes() == b.read_bytes(), f'{name} differs between bundle and entry dir')

    # ---- 5) 可执行文件名
    exe = info.get('CFBundleExecutable')
    check(exe == 'JiboQuickPrefs', f'CFBundleExecutable is {exe!r}')
    mk = MAKE.read_text()
    check('JiboQuickPrefs_FILES' in mk, 'Makefile lost the Prefs target')
    check(exe in mk, 'Makefile does not reference the prefs executable')

    # ---- 6) cell 类型白名单
    known = {'PSGroupCell', 'PSSwitchCell', 'PSButtonCell', 'PSLinkCell',
             'PSSliderCell', 'PSSegmentCell', 'PSListGroup', 'PSStaticTextCell',
             'PSEditTextCell'}
    root = plistlib.loads((BUNDLE / 'Root.plist').read_bytes())
    for it in root['items']:
        c = it.get('cell')
        check(c in known, f'unknown cell type {c!r} — Preferences will render it as an empty row')

    # ---- 7) 所有 switch 的 PostNotification 必须带斜杠域名格式
    for it in root['items']:
        pn = it.get('PostNotification')
        if pn:
            check('/' in pn, f'PostNotification {pn!r} malformed (want domain/name)')

    # ---- 8) title 与设置页 label 一致
    check(root.get('title') == entry.get('label'),
          f'Root.title {root.get("title")!r} != entry.label {entry.get("label")!r}')

    # ---- 9) 版本号三处必须一致，且这版在更新内容表里有条目
    #      （漏写 changelog = 用户升级后弹窗空白，等于没弹）
    ver_control = None
    for line in CONTROL.read_text(errors='replace').splitlines():
        if line.startswith('Version:'):
            ver_control = line.split(':', 1)[1].strip()
            break
    common = (ROOT / 'Sources/JBSCommon.m').read_text(errors='replace')
    m = re.search(r'JBSPluginVersion\(void\)\s*\{\s*return\s*@"([^"]+)"', common)
    check(bool(m), 'JBSPluginVersion() not found in JBSCommon.m')
    if m:
        check(m.group(1) == ver_control,
              f'JBSPluginVersion {m.group(1)!r} != control Version {ver_control!r}')
        check(f'@"v": @"{ver_control}"' in common,
              f'changelog has no entry for {ver_control} — update dialog would be empty')
        check('LastSeenVersion' in common, 'LastSeenVersion key missing')
    entry_m = (ROOT / 'Sources/JBSEntry.m').read_text(errors='replace')
    check('JBSShowUpdateNotesIfNeeded()' in entry_m,
          'JBSEntry never calls JBSShowUpdateNotesIfNeeded()')

    print(f'deployment: checks={checks} failures={len(fails)}')
    for x in fails:
        print('  FAIL:', x)
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())