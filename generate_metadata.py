#!/usr/bin/env python3
"""生成 1.0.0 的元数据、设置页 Root.plist 和图标。

设计原则（和 JiboSplit 一致）：
  - Root.plist 里的每个 key 都必须在 JBSCommon.m 的 JBSQuickSeedDefaults()
    里有对应的种子值。Root.plist 的 default 只是设置页显示用，
    偏好域里没有键时 CFPreferences 返回 NO/0，不是 default。
    Tests/test_prefs_contract.py 会把这两边对照检查。
  - 图标由 tools/render_icon.py 在本地确定性绘制并编码成 PNG，
    不再从 Assets/*.b64 解码 —— 二进制资产走过文本渠道会被静默改坏，
    而「PNG magic + 宽高」这两项校验拦不住（本次真实翻车：
    本地 87pt 2544B，CI 解码出来 2035B，宽高都对、PNG 也合法，像素却变了）。
    确定性渲染的副产品：任何机器上产出的 PNG 逐字节相同，可以放心断言 sha256。
"""
from pathlib import Path
import hashlib
import plistlib
import re
import shutil
import sys

p = Path(__file__).resolve().parent

def _version_from_control():
    """版本号只认 control 一个地方。之前写死 '1.0.0'，改版本时会被这个生成器
    悄悄改回去 —— 打出来的包永远叫 1.0.0。"""
    ctrl = p / 'control'
    if ctrl.exists():
        m = re.search(r'(?m)^Version:\s*(\S+)', ctrl.read_text())
        if m:
            return m.group(1)
    return '1.0.0'


VERSION = _version_from_control()
BUNDLE_VERSION = '1'
PREFS_CLASS = 'JiboQuickPrefsController'
DOMAIN = 'com.jiboteng.quick'
NOTIFY = 'com.jiboteng.quick/preferences'

BUNDLE_DIR = 'layout/Library/PreferenceBundles/JiboQuickPrefs.bundle'
ENTRY_DIR = 'layout/Library/PreferenceLoader/Preferences'
ICON = 'JiboQuickIcon'

PLISTS = {}


def add_plist(path, data):
    PLISTS[path] = data


def b(spec):
    """Switch cell helper."""
    return dict(spec, cell='PSSwitchCell', defaults=DOMAIN, PostNotification=NOTIFY)


ROOT_ITEMS = [
    {'cell': 'PSGroupCell', 'label': '基础',
     'footerText': '打开后注销一次桌面（respring），SpringBoard 才会加载插件。'},
    b({'label': '启用季伯快捷', 'key': 'Enabled', 'default': True}),

    {'cell': 'PSGroupCell', 'label': '短柄',
     'footerText': '桌面边缘那根短柄。点一下弹出环形菜单；长按换边；上下拖动调位置。'},
    b({'label': '短柄放在右边缘', 'key': 'HandleEdgeRight', 'default': True}),
    dict(label='短柄长度', key='HandleLength', default=140, min=60, max=220,
         cell='PSSliderCell', defaults=DOMAIN, PostNotification=NOTIFY),

    {'cell': 'PSGroupCell', 'label': '环形菜单尺寸',
     'footerText': '半径和按钮直径都是近似值，会按屏幕短边自动缩放并夹在合理区间内。'},
    dict(label='环半径', key='RingRadius', default=86, min=64, max=132,
         cell='PSSliderCell', defaults=DOMAIN, PostNotification=NOTIFY),
    dict(label='按钮直径', key='RingItemDiameter', default=56, min=40, max=76,
         cell='PSSliderCell', defaults=DOMAIN, PostNotification=NOTIFY),

    {'cell': 'PSGroupCell', 'label': '环里的动作',
     'footerText': '关掉不需要的。扫码/付款/乘车都走各应用自己的 URL scheme；'
                   '对应应用没装就不会有反应，属正常。'},
    b({'label': '扫一扫（微信 / 支付宝）', 'key': 'ActionScan', 'default': True}),
    b({'label': '付款码（微信 / 支付宝）', 'key': 'ActionPay', 'default': True}),
    b({'label': '乘车码（支付宝）', 'key': 'ActionTransit', 'default': True}),
    b({'label': '剪贴板历史', 'key': 'ActionClipboard', 'default': True}),
    b({'label': '截屏', 'key': 'ActionScreenshot', 'default': True}),
    b({'label': '手电筒', 'key': 'ActionTorch', 'default': False}),
    b({'label': '设置', 'key': 'ActionSettings', 'default': False}),

    {'cell': 'PSGroupCell', 'label': '剪贴板历史',
     'footerText': '只记录纯文本和链接。图片、文件、密码管理器标记的敏感内容、'
                   '验证码形态的短数字都不记录。上限 200 条 / 2MB，超出自动淘汰最老的。'},
    b({'label': '记录剪贴板历史', 'key': 'ClipHistoryEnabled', 'default': True}),
    dict(label='保留条数上限', key='ClipMaxEntries', default=200, min=20, max=500,
         cell='PSSliderCell', defaults=DOMAIN, PostNotification=NOTIFY),
    {'cell': 'PSButtonCell', 'label': '查看已存条数与占用', 'action': 'showStats'},
    {'cell': 'PSButtonCell', 'label': '清空剪贴板历史', 'action': 'clearClipboard'},

    {'cell': 'PSGroupCell', 'label': '操作'},
    {'cell': 'PSButtonCell', 'label': '立即弹出环形菜单', 'action': 'openNow'},
    {'cell': 'PSButtonCell', 'label': '恢复短柄默认位置', 'action': 'resetHandlePosition'},
    {'cell': 'PSButtonCell', 'label': '查看运行日志', 'action': 'showLog'},

    {'cell': 'PSGroupCell', 'label': '说明与帮助',
     'footerText': '季伯快捷 · 由 季伯腾 制作。赞助完全自愿，不影响任何功能。QQ群：934601686。'},
    {'cell': 'PSButtonCell', 'label': '使用说明', 'action': 'showGuide'},
    {'cell': 'PSButtonCell', 'label': '赞助一下（喝杯饮料）', 'action': 'showSponsor'},
    {'cell': 'PSButtonCell', 'label': '加入 QQ 群（934601686）', 'action': 'joinQQGroup'},
]

add_plist(BUNDLE_DIR + '/Root.plist', {'title': '季伯快捷', 'items': ROOT_ITEMS})

add_plist(BUNDLE_DIR + '/Info.plist', {
    'CFBundleDevelopmentRegion': 'zh_CN',
    'CFBundleDisplayName': '季伯快捷',
    'CFBundleIdentifier': 'com.jiboteng.quick.prefs',
    'CFBundleInfoDictionaryVersion': '6.0',
    'CFBundleName': '季伯快捷',
    'CFBundlePackageType': 'BNDL',
    'CFBundleShortVersionString': VERSION,
    'CFBundleSignature': '????',
    'CFBundleVersion': BUNDLE_VERSION,
    'CFBundleExecutable': 'JiboQuickPrefs',
    'NSPrincipalClass': PREFS_CLASS,
})

# 入口用 PreferenceLoader 的标准写法：只给 bundle，不写 detail / isController。
# 写了 detail 的话，注入的 PreferenceLoader 会自己 NSClassFromString 再实例化，
# 在 roothide 上这条老路径会给控制器发它不认识的消息，落成
# "-[PSListController controllerForSpecifier:] → doesNotRecognizeSelector → SIGABRT"，
# 表现就是点"季伯快捷"这一行直接闪退、设置页根本进不去。
# 只给 bundle，让 Preferences 按 bundle 的 NSPrincipalClass 建控制器，是各家插件通用的路。
add_plist(ENTRY_DIR + '/JiboQuick.plist', {'entry': {
    'bundle': 'JiboQuickPrefs',
    'cell': 'PSLinkCell',
    'label': '季伯快捷',
    'icon': ICON + '.png',
}})


def generate_icons():
    """三张 29/58/87 方图，全部由 tools/render_icon.py 现场绘制。

    校验只留「渲染器是否真的产出了合法 PNG」：
      - PNG magic
      - 头里的宽高 == 目标尺寸
      - 颜色类型必须是 6（RGBA 8bit），否则设置页可能在老系统上画不出来
    像素内容本身由 Tests/test_icon.py 保证 —— 那层才检查中心点颜色、
    圆角透明度这些真正说明"图对不对"的东西。
    """
    sys.path.insert(0, str(p / 'tools'))
    from render_icon import icon_png   # noqa: E402

    dest = p / BUNDLE_DIR
    dest.mkdir(parents=True, exist_ok=True)
    (p / ENTRY_DIR).mkdir(parents=True, exist_ok=True)

    specs = [('@3x', 87), ('@2x', 58), ('', 29)]
    for suffix, size in specs:
        data = icon_png(size)
        assert data[:8] == b'\x89PNG\r\n\x1a\n', f'renderer produced non-PNG for {size}'
        w = int.from_bytes(data[16:20], 'big')
        h = int.from_bytes(data[20:24], 'big')
        assert w == size and h == size, f'renderer produced {w}x{h}, expected {size}x{size}'
        assert data[25] == 6, f'renderer emitted colour type {data[25]}, expected 6 (RGBA)'
        name = ICON + suffix + '.png'
        (dest / name).write_bytes(data)
        # PreferenceLoader 从入口目录找图标，Preferences 从 bundle 找 —— 两处都要放
        shutil.copyfile(dest / name, p / ENTRY_DIR / name)
        print(f'  {name}: {size}x{size} {len(data)}B '
              f'sha256={hashlib.sha256(data).hexdigest()[:12]}')
    print(f'icons: {len(specs)}/{len(specs)}')
    return len(specs)


CONTROL = f'''Package: com.jiboteng.quick
Name: 季伯快捷
Version: {VERSION}
Architecture: iphoneos-arm64
Description: 季伯快捷 —— 桌面边缘一根短柄，点开就是环形快捷菜单：扫一扫 / 付款码 / 乘车码 / 剪贴板 / 截屏。
 环上的动作点哪个执行哪个，点空白处收起。
 短柄：点按呼出，长按换边，上下拖动调位置，位置自动记住。
 扫一扫：微信 weixin://dl/scan，支付宝 alipayqr://...saId=10000007 逐级尝试。
 付款码：微信 weixin://dl/offlinepay，支付宝 saId=20000056。
 乘车码：支付宝 saId=200011235。
 剪贴板历史：常驻记录纯文本与链接，列表里点一条即写回剪贴板；
 左滑可固定或删除。图片、文件、密码管理器内容、验证码形态的数字都不记录。
 截屏：直接调系统截屏，省一次组合键。
 环的落点按屏幕尺寸与安全区计算，从 4.7 寸到 6.7 寸、横竖屏、上下分屏都做过离线穷举断言。
 适配 iOS 15.0 - 17.3.1，无根（Dopamine 等）与隐根（roothide）双包可选。
Maintainer: 季伯腾
Author: 季伯腾
Section: Tweaks
Depends: mobilesubstrate, preferenceloader, firmware (>= 15.0), firmware (<= 17.3.1)
'''


def generate():
    n = generate_icons()
    for path, data in PLISTS.items():
        f = p / path
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML, sort_keys=False))
    (p / 'control').write_text(CONTROL)
    (p / 'dist').mkdir(exist_ok=True)
    print(f'Generated {VERSION} metadata, {len(PLISTS)} plists, {n} icons; nothing installed.')


if __name__ == '__main__':
    generate()