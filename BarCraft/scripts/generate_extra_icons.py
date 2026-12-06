#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 BarCraft 补充模块图标：天气 / 临退 / 手势 / 实用 / 悬浮。"""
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

EXTRA = [
    ("bc_weather", "#F5A623", "weather"),
    ("bc_escape",  "#1EB8C4", "shield"),
    ("bc_gesture", "#2BB89A", "hand"),
    ("bc_utility", "#8A94A6", "gear"),
    ("bc_float",   "#6C5CE7", "float"),
]

SVG_SHAPES = {
    "weather": '<circle cx="24" cy="24" r="9" fill="none" stroke="white" stroke-width="3.5"/><path d="M24 10 V6 M24 42 V38 M10 24 H6 M42 24 H38 M14 14 L11 11 M37 37 L34 34 M34 14 L37 11 M11 37 L14 34" stroke="white" stroke-width="3" stroke-linecap="round"/><path d="M20 44 h22 a7 7 0 0 0 0-14 a10 10 0 0 0-18-3 a8 8 0 0 0-4 17 z" fill="white"/>',
    "shield": '<path d="M30 9 L48 16 V30 C48 40 40 47 30 51 C20 47 12 40 12 30 V16 Z" fill="none" stroke="white" stroke-width="3.5"/><path d="M32 17 L22 32 H29 L27 44 L39 27 H31 Z" fill="white"/>',
    "hand": '<path d="M22 34 V16 a4 4 0 0 1 8 0 V30 M30 30 V13 a4 4 0 0 1 8 0 V30 M38 28 V18 a4 4 0 0 1 8 0 V34 C46 46 40 50 30 50 C22 50 17 45 14 38 L10 30 a4 4 0 0 1 7-4 Z" fill="none" stroke="white" stroke-width="3" stroke-linejoin="round"/>',
    "gear": '<path d="M30 10 l4 6 h-8 z M30 50 l-4-6 h8 z M10 30 l6-4 v8 z M50 30 l-6 4 v-8 z M16 16 l7 2 -3 6 z M44 44 l-7-2 3-6 z M44 16 l-2 7 -6-3 z M16 44 l2-7 6 3 z" fill="white"/><circle cx="30" cy="30" r="11" fill="none" stroke="white" stroke-width="5"/><circle cx="30" cy="30" r="5" fill="white"/>',
    "float": '<rect x="10" y="16" width="40" height="28" rx="6" fill="none" stroke="white" stroke-width="3.5"/><path d="M16 26 H30 M16 34 H24" stroke="white" stroke-width="3" stroke-linecap="round"/><circle cx="39" cy="32" r="7" fill="none" stroke="white" stroke-width="3"/>',
}


def main():
    PNG_DIR.mkdir(parents=True, exist_ok=True)
    SVG_DIR.mkdir(parents=True, exist_ok=True)

    for name, bg, shape in EXTRA:
        for suffix, size, dpi in TARGETS:
            image = render_icon(bg, shape, size)
            image.save(PNG_DIR / f"{name}{suffix}.png", "PNG", dpi=(dpi, dpi))
        svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60" width="60" height="60">
  <rect x="2" y="2" width="56" height="56" rx="14" fill="{bg}"/>
  {SVG_SHAPES[shape]}
</svg>
'''
        (SVG_DIR / f"{name}.svg").write_text(svg, encoding="utf-8")
        print(f"generated {name}.png / {name}@2x.png / {name}@3x.png")


if __name__ == "__main__":
    main()
