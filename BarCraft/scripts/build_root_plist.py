"""生成 BarCraft 根页面 Root.plist。

页面结构严格对齐参考截图：
  每个分类 = 一个分组（PSGroupCell，带 footerText 灰色说明）+ 一张卡片行（PSLinkCell）
  底部    = 一个信息卡分组（3 行纯文字）+ 一段灰色多行说明
"""
import plistlib

CATEGORIES = [
    ("时间显示设置", "\U000023F0", "颜色,大小,内容,字体等自定义设置", "BCTimeListController"),
    ("天气显示设置", "☀️", "丰富实用的天气信息显示", "BCWeatherListController"),
    ("电池显示设置", "\U0001F50B", "电池百分比,电池图标等个性化设置", "BCBatteryListController"),
    ("网速显示设置", "\U0001F310", "实时网速显示", "BCExtrasListController"),
    ("系统图标,运营商,蜂窝,WIFI显示设置", "\U0001F4F6",
     "系统图标,运营商,蜂窝 Wifi 等自定义设置", "BCSystemStatusListController"),
    ("图标显示设置", "\U0001F3A8", "在状态栏显示指定APP的图标", "BCAppIconsListController"),
    ("临退模式设置", "\U0001F6E1️", "开启临退模式下可隐藏指定APP", "BCEscapeListController"),
    ("常用手势设置", "\U0001F446", "一些实用的快捷操作手势,可显示电池详情", "BCGestureListController"),
    ("实用功能设置", "⚙️", "一些实用的小功能", "BCUtilityListController"),
]

ABOUT = "\n".join([
    "项目主页: https://github.com/bilibili88/barcraft-tweak",
    "官方源址: https://github.com/bilibili88/barcraft-tweak",
    "教程帮助: 面板内各分类页",
    "联系我们: QQ 交流群 1121243020",
    "BarCraft © 2026 独立研究 · 零依赖实现",
])

items = []
for title, emoji, subtitle, child in CATEGORIES:
    items.append({
        "cell": "PSGroupCell",
        "label": "",
        "footerText": subtitle,
    })
    items.append({
        "cell": "PSLinkCell",
        "label": title,
        "bcEmoji": emoji,
        "bcChild": child,
    })

# 底部信息卡
items.append({
    "cell": "PSGroupCell",
    "label": "",
    "footerText": ABOUT,
})
items.append({
    "cell": "PSLinkCell",
    "bcStyle": "info-left",
    "label": "BarCraft @VERSION@ · 原创实现 · 零依赖",
})
items.append({
    "cell": "PSLinkCell",
    "bcStyle": "info-center",
    "label": "查看更新日志",
})
items.append({
    "cell": "PSLinkCell",
    "bcStyle": "info-center",
    "label": "关于 BarCraft",
})

root = {
    "PreferenceSpecifiers": items,
    "title": "BarCraft",
}

with open("BarCraft/preference/Resources/BCRoot.plist", "wb") as fh:
    plistlib.dump(root, fh, sort_keys=True)

print("BCRoot.plist written, items =", len(items))
