#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 BarCraft 主图标。

输出标准 iOS 设置入口尺寸：
  bc_entry.png     87x87 @216dpi -> 29pt @3x
  bc_entry@2x.png  58x58 @144dpi -> 29pt @2x
  bc_entry@3x.png  87x87 @216dpi -> 29pt @3x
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

ICONS = [
    ("bc_entry",      "#2B7FE0", "bars"),
    ("bc_time",       "#7B5CFF", "clock"),
    ("bc_signal",     "#34B37A", "signal"),
    ("bc_wifi",       "#22A7C4", "wifi"),
    ("bc_battery",    "#F0A33A", "battery"),
    ("bc_icons",      "#E4668A", "dots"),
    ("bc_global",     "#5A67D8", "sliders"),
    ("bc_speed",      "#2BB6A8", "arrows"),
    ("bc_appearance", "#66788A", "halfcircle"),
]

SVG_SHAPES = {
    "bars": '<rect x="14" y="20" width="32" height="4" rx="2" fill="white"/><rect x="14" y="28" width="22" height="4" rx="2" fill="white"/><rect x="14" y="36" width="12" height="4" rx="2" fill="white"/>',
    "clock": '<circle cx="30" cy="30" r="17" fill="none" stroke="white" stroke-width="4"/><path d="M30 19 V30 L38 35" stroke="white" stroke-width="4" fill="none" stroke-linecap="round"/>',
    "signal": '<rect x="12" y="34" width="6" height="12" rx="2" fill="white"/><rect x="22" y="28" width="6" height="18" rx="2" fill="white"/><rect x="32" y="22" width="6" height="24" rx="2" fill="white"/><rect x="42" y="16" width="6" height="30" rx="2" fill="white"/>',
    "wifi": '<path d="M12 24 Q30 10 48 24" stroke="white" stroke-width="4" fill="none" stroke-linecap="round"/><path d="M18 32 Q30 22 42 32" stroke="white" stroke-width="4" fill="none" stroke-linecap="round"/><circle cx="30" cy="42" r="3.5" fill="white"/>',
    "battery": '<rect x="12" y="20" width="30" height="20" rx="4" fill="none" stroke="white" stroke-width="3.5"/><rect x="44" y="26" width="4" height="8" rx="2" fill="white"/><rect x="16" y="24" width="16" height="12" rx="2" fill="white"/>',
    "dots": ''.join(f'<circle cx={x} cy={y} r="4" fill="white"/>' for y in (20, 30, 40) for x in (20, 30, 40)),
    "sliders": '<rect x="13" y="18" width="34" height="4" rx="2" fill="white"/><circle cx="24" cy="20" r="5" fill="white"/><rect x="13" y="30" width="34" height="4" rx="2" fill="white"/><circle cx="38" cy="32" r="5" fill="white"/><rect x="13" y="42" width="34" height="4" rx="2" fill="white"/><circle cx="28" cy="44" r="5" fill="white"/>',
    "arrows": '<path d="M30 10 L38 22 H33 V33 H27 V22 H22 Z" fill="white"/><path d="M30 50 L22 38 H27 V27 H33 V38 H38 Z" fill="white"/>',
    "halfcircle": '<circle cx="30" cy="30" r="17" fill="none" stroke="white" stroke-width="3.5"/><path d="M30 13 A17 17 0 0 1 30 47 Z" fill="white"/>',
}


def write_svg(name, bg, shape, out_path):
    svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60" width="60" height="60">
  <rect x="2" y="2" width="56" height="56" rx="14" fill="{bg}"/>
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
