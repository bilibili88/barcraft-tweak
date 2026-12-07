#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 BarCraft 全部图标。

配色对齐 iOS 设置类 App 的常见做法：每个分类一个高饱和主色，
底色用「亮 -> 暗」渐变，符号统一白色，配合 icon_common 里的高光 / 内阴影 /
投影做出玻璃质感。

输出标准 iOS 尺寸：
  bc_xxx.png     87x87 @216dpi -> 29pt @3x
  bc_xxx@2x.png  58x58 @144dpi -> 29pt @2x
  bc_xxx@3x.png  87x87 @216dpi -> 29pt @3x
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

# (名字, (渐变起始色, 渐变结束色), 图形)
ICONS = [
    # 设置入口图标
    ("bc_entry",      ("#6E9BFF", "#2C5FD6"), "bars"),
    # 九个分类
    ("bc_time",       ("#FF9BC4", "#E8479B"), "clock"),
    ("bc_weather",    ("#FFD469", "#EF8F1B"), "sun"),
    ("bc_battery",    ("#7DE8A8", "#22A45F"), "battery"),
    ("bc_speed",      ("#7FD4FF", "#1B7FD6"), "globe"),
    ("bc_signal",     ("#FF9A9A", "#DE3737"), "signal"),
    ("bc_icons",      ("#C7A9FF", "#7443DA"), "palette"),
    ("bc_escape",     ("#8FD3FF", "#2660E6"), "shield"),
    ("bc_gesture",    ("#7CEBDC", "#0E9A8A"), "hand"),
    ("bc_utility",    ("#C6CEDB", "#76839A"), "gear"),
    # 子页面用
    ("bc_appearance", ("#9AA8D8", "#3F4C90"), "halfcircle"),
    ("bc_global",     ("#9FB4FF", "#3351D4"), "sliders"),
    ("bc_float",      ("#C9B6FF", "#6344D6"), "float"),
    ("bc_wifi",       ("#7FE3F5", "#1494BC"), "wifi"),
    ("bc_cellular",   ("#FFC98F", "#E2701F"), "cellular"),
]

SVG_SHAPES = {
    "bars": '<rect x="14" y="19" width="32" height="4.5" rx="2.25" fill="white"/>'
            '<rect x="14" y="28" width="23" height="4.5" rx="2.25" fill="white"/>'
            '<rect x="14" y="37" width="13" height="4.5" rx="2.25" fill="white"/>',
    "clock": '<circle cx="30" cy="30" r="17" fill="none" stroke="white" stroke-width="3.6"/>'
             '<path d="M30 19.5 V30 L38.5 34.5" fill="none" stroke="white" stroke-width="3.6"'
             ' stroke-linecap="round" stroke-linejoin="round"/>'
             '<circle cx="30" cy="30" r="1.8" fill="white"/>',
    "sun": '<circle cx="30" cy="30" r="9" fill="none" stroke="white" stroke-width="3.4"/>'
           '<g stroke="white" stroke-width="3.2" stroke-linecap="round">'
           '<path d="M30 13.5 V9 M30 51 V46.5 M13.5 30 H9 M51 30 H46.5"/>'
           '<path d="M18.2 18.2 L15.1 15.1 M44.9 44.9 L41.8 41.8"/>'
           '<path d="M41.8 18.2 L44.9 15.1 M15.1 44.9 L18.2 41.8"/>'
           '</g>',
    "battery": '<rect x="11" y="19" width="32" height="22" rx="6" fill="none" stroke="white" stroke-width="3.4"/>'
               '<rect x="45" y="25" width="3.5" height="10" rx="1.75" fill="white"/>'
               '<path d="M28 23 L21 33 H26 L23 40 L33 29 H28 L31 23 Z" fill="white"/>',
    "globe": '<circle cx="30" cy="30" r="17" fill="none" stroke="white" stroke-width="3.4"/>'
             '<ellipse cx="30" cy="30" rx="8" ry="17" fill="none" stroke="white" stroke-width="2.4"/>'
             '<path d="M13 30 H47" stroke="white" stroke-width="2.4"/>',
    "signal": '<circle cx="17" cy="42" r="5" fill="white"/>'
              '<path d="M15 41 A12 12 0 0 1 27 53" fill="none" stroke="white" stroke-width="3.4"'
              ' stroke-linecap="round"/>'
              '<path d="M21 33 A21 21 0 0 1 45 57" fill="none" stroke="white" stroke-width="3.4"'
              ' stroke-linecap="round"/>',
    "palette": '<circle cx="30" cy="30" r="17" fill="none" stroke="white" stroke-width="3.4"/>'
               '<circle cx="23" cy="23" r="4" fill="white"/>'
               '<circle cx="37" cy="23" r="4" fill="white"/>'
               '<circle cx="23" cy="37" r="4" fill="white"/>'
               '<circle cx="37" cy="37" r="4" fill="white"/>',
    "shield": '<path d="M30 8 L47 15 V30 C47 41 43 46 30 52 C17 46 13 41 13 30 V15 Z"'
              ' fill="none" stroke="white" stroke-width="3.2"/>'
              '<path d="M33 16 L21 33 H29 L26 45 L40 27 H32 Z" fill="white"/>',
    "hand": '<rect x="20" y="16" width="7" height="14" rx="3.5" fill="none" stroke="white" stroke-width="2.8"/>'
            '<rect x="29" y="12" width="7" height="18" rx="3.5" fill="none" stroke="white" stroke-width="2.8"/>'
            '<rect x="38" y="17" width="7" height="13" rx="3.5" fill="none" stroke="white" stroke-width="2.8"/>'
            '<rect x="13" y="28" width="33" height="20" rx="9" fill="none" stroke="white" stroke-width="2.8"/>'
            '<rect x="6" y="31" width="11" height="11" rx="4" fill="none" stroke="white" stroke-width="2.8"/>',
    "gear": '<g fill="white">'
            '<circle cx="30" cy="14.5" r="4"/><circle cx="30" cy="45.5" r="4"/>'
            '<circle cx="14.5" cy="30" r="4"/><circle cx="45.5" cy="30" r="4"/>'
            '<circle cx="19" cy="19" r="4"/><circle cx="41" cy="41" r="4"/>'
            '<circle cx="41" cy="19" r="4"/><circle cx="19" cy="41" r="4"/>'
            '</g>'
            '<circle cx="30" cy="30" r="13" fill="none" stroke="white" stroke-width="4.5"/>'
            '<circle cx="30" cy="30" r="5" fill="white"/>',
    "halfcircle": '<circle cx="30" cy="30" r="17" fill="none" stroke="white" stroke-width="3.4"/>'
                  '<path d="M30 13 A17 17 0 0 1 30 47 Z" fill="white"/>',
    "sliders": '<g fill="white">'
               '<rect x="13" y="18" width="34" height="4" rx="2"/>'
               '<rect x="13" y="30" width="34" height="4" rx="2"/>'
               '<rect x="13" y="42" width="34" height="4" rx="2"/></g>'
               '<circle cx="24" cy="20" r="5" fill="#1B7FD6" stroke="white" stroke-width="3"/>'
               '<circle cx="38" cy="32" r="5" fill="#1B7FD6" stroke="white" stroke-width="3"/>'
               '<circle cx="28" cy="44" r="5" fill="#1B7FD6" stroke="white" stroke-width="3"/>',
    "float": '<rect x="9" y="15" width="42" height="30" rx="7" fill="none" stroke="white" stroke-width="3.2"/>'
             '<path d="M16 26 H30 M16 34 H24" stroke="white" stroke-width="3" stroke-linecap="round"/>'
             '<circle cx="38.5" cy="31.5" r="6.5" fill="none" stroke="white" stroke-width="3"/>',
    "wifi": '<path d="M11 26 Q30 8 49 26" fill="none" stroke="white" stroke-width="3.6" stroke-linecap="round"/>'
            '<path d="M18 34 Q30 23 42 34" fill="none" stroke="white" stroke-width="3.6" stroke-linecap="round"/>'
            '<circle cx="30" cy="44" r="4" fill="white"/>',
    "cellular": '<rect x="11" y="38" width="7" height="10" rx="2.5" fill="white"/>'
                '<rect x="20" y="31" width="7" height="17" rx="2.5" fill="white"/>'
                '<rect x="29" y="24" width="7" height="24" rx="2.5" fill="white"/>'
                '<rect x="38" y="17" width="7" height="31" rx="2.5" fill="white"/>',
}


def write_svg(name, bg, shape, out_path):
    top, bottom = bg
    svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60" width="60" height="60">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="{top}"/>
      <stop offset="1" stop-color="{bottom}"/>
    </linearGradient>
  </defs>
  <rect x="2" y="2" width="56" height="56" rx="13" fill="url(#g)"/>
  {SVG_SHAPES[shape]}
</svg>
'''
    out_path.write_text(svg, encoding="utf-8")


def main():
    PNG_DIR.mkdir(parents=True, exist_ok=True)
    SVG_DIR.mkdir(parents=True, exist_ok=True)

    for name, bg, shape in ICONS:
        for suffix, size, dpi in TARGETS:
            image = render_icon(bg, shape, size)
            image.save(PNG_DIR / f"{name}{suffix}.png", "PNG", dpi=(dpi, dpi))
        write_svg(name, bg, shape, SVG_DIR / f"{name}.svg")
        print(f"generated {name}.png / {name}@2x.png / {name}@3x.png")


if __name__ == "__main__":
    main()
