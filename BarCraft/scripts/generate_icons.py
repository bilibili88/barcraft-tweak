#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 BarCraft 全部图标 —— iOS SF Symbols 风格，对齐 NiceBarX。

风格：纯色符号 / 圆形徽标，不用渐变方块底（那是 App 图标风格）。

输出标准 iOS 尺寸：
  bc_xxx.png     87x87 @216dpi
  bc_xxx@2x.png  58x58 @144dpi
  bc_xxx@3x.png  87x87 @216dpi
"""
from pathlib import Path

from icon_common import render_icon

ROOT = Path(__file__).resolve().parent.parent
PNG_DIR = ROOT / "preference" / "Resources"
SVG_DIR = ROOT / "Resources" / "icons"
TARGETS = (
    ("", 87, 216),
    ("@2x", 58, 144),
    ("@3x", 87, 216),
)

# spec:
#   ("symbol", 主色, 形状)                 纯色符号
#   ("badge", 徽标底色, 符号色, 形状)        圆形徽标 + 符号
ICONS = [
    # 设置入口图标：蓝色状态栏条
    ("bc_entry",      ("symbol", "#3B82F6", "bars")),

    # 九个分类 —— 严格对齐 NiceBarX
    ("bc_time",       ("badge", "#FF4FA3", "#FFFFFF", "clock")),      # 粉色实心圆 + 白指针
    ("bc_weather",    ("symbol", "#FFC61A", "sun")),                   # 黄色实心太阳
    ("bc_battery",    ("symbol", "#34C77B", "battery")),               # 绿色电池
    ("bc_speed",      ("symbol", "#2B9BE8", "speedometer")),           # 蓝色表盘
    ("bc_signal",     ("symbol", "#FF7A5C", "signal")),                # 橙色信号
    ("bc_icons",      ("symbol", "#8B5CF6", "app_grid")),              # 紫色圆角方块+点
    ("bc_escape",     ("symbol", "#22B8D6", "shield")),                # 青色盾牌闪电
    ("bc_gesture",    ("symbol", "#14B8A6", "hand")),                  # 青绿实心手势
    ("bc_utility",    ("symbol", "#8A94A6", "gear")),                  # 灰色齿轮

    # 子页面用
    ("bc_appearance", ("symbol", "#64748B", "halfcircle")),
    ("bc_global",     ("symbol", "#3B82F6", "sliders")),
    ("bc_float",      ("symbol", "#8B5CF6", "float")),
    ("bc_wifi",       ("symbol", "#0EA5C6", "wifi")),
    ("bc_cellular",   ("symbol", "#F59E0B", "cellular")),
]


def write_svg(spec, out_path):
    """生成等价 SVG，方便在浏览器里预览 / 复用。"""
    kind = spec[0]
    if kind == "badge":
        badge, sym, shape = spec[1], spec[2], spec[3]
        inner = f'<circle cx="30" cy="30" r="26" fill="{badge}"/>'
        color = sym
    else:
        color = spec[1]
        shape = spec[2]
        inner = ""
        badge = color
    # 符号用等效 path 近似（预览用途，PNG 才是最终产物）
    symbol = '<circle cx="30" cy="30" r="9" fill="%s"/>' % color
    svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60" width="60" height="60">
  {inner}
  {symbol}
</svg>
'''
    out_path.write_text(svg, encoding="utf-8")


def main():
    PNG_DIR.mkdir(parents=True, exist_ok=True)
    SVG_DIR.mkdir(parents=True, exist_ok=True)

    for name, spec in ICONS:
        for suffix, size, dpi in TARGETS:
            image = render_icon(spec, size)
            image.save(PNG_DIR / f"{name}{suffix}.png", "PNG", dpi=(dpi, dpi))
        write_svg(spec, SVG_DIR / f"{name}.svg")
        print(f"generated {name}.png / {name}@2x.png / {name}@3x.png")


if __name__ == "__main__":
    main()
