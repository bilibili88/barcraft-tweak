#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
BarCraft 原创设置图标生成器
- 生成 PNG 到 preference/Resources/（供设置面板直接使用）
- 生成 SVG 源文件到 Resources/icons/（便于后续修改与再导出）
所有图形为本项目原创简单几何绘制，不复制任何第三方插件素材。
"""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PNG_DIR = ROOT / "preference" / "Resources"
SVG_DIR = ROOT / "Resources" / "icons"
SIZE = 60          # 绘制画布尺寸（SVG 源文件保持 60）
PNG_SIZE = 90      # 导出 90px + 216DPI => 系统按 @3x 显示为 30pt，清晰且不放大
PNG_DPI = 216      # 72*3，让 UIImage 识别 scale=3

# (文件名, 背景色, 图形名)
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


def draw_png(name, bg, shape, out_path):
    from PIL import Image, ImageDraw
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    radius = 14
    d.rounded_rectangle((2, 2, SIZE - 3, SIZE - 3), radius=radius, fill=bg)
    if shape == "bars":
        d.rounded_rectangle((14, 20, 46, 24), radius=2, fill="white")
        d.rounded_rectangle((14, 28, 36, 32), radius=2, fill="white")
        d.rounded_rectangle((14, 36, 26, 40), radius=2, fill="white")
    elif shape == "clock":
        d.ellipse((13, 13, 47, 47), outline="white", width=4)
        d.line((30, 30, 30, 19), fill="white", width=4)
        d.line((30, 30, 39, 35), fill="white", width=4)
    elif shape == "signal":
        for i, (x, top) in enumerate(((12, 34), (22, 28), (32, 22), (42, 16))):
            d.rounded_rectangle((x, top, x + 6, 46), radius=2, fill="white")
    elif shape == "wifi":
        d.arc((12, 16, 48, 36), start=200, end=340, fill="white", width=4)
        d.arc((18, 25, 42, 40), start=200, end=340, fill="white", width=4)
        d.ellipse((26, 39, 34, 47), fill="white")
    elif shape == "battery":
        d.rounded_rectangle((12, 20, 42, 40), radius=4, outline="white", width=4)
        d.rounded_rectangle((44, 26, 48, 34), radius=2, fill="white")
        d.rounded_rectangle((16, 24, 32, 36), radius=2, fill="white")
    elif shape == "dots":
        for y in (20, 30, 40):
            for x in (20, 30, 40):
                d.ellipse((x - 4, y - 4, x + 4, y + 4), fill="white")
    elif shape == "sliders":
        for y, cx in ((20, 24), (32, 38), (44, 28)):
            d.rounded_rectangle((13, y - 2, 47, y + 2), radius=2, fill="white")
            d.ellipse((cx - 5, y - 5, cx + 5, y + 5), fill=bg, outline="white", width=3)
    elif shape == "arrows":
        d.polygon([(30, 10), (39, 23), (33, 23), (33, 33), (27, 33), (27, 23), (21, 23)], fill="white")
        d.polygon([(30, 50), (21, 37), (27, 37), (27, 27), (33, 27), (33, 37), (39, 37)], fill="white")
    elif shape == "halfcircle":
        d.ellipse((13, 13, 47, 47), outline="white", width=4)
        d.pieslice((13, 13, 47, 47), start=270, end=90, fill="white")
    out_dir = out_path.parent
    # 基础名也输出 90px+216DPI（scale=3），保证 imageWithContentsOfFile 直接读时也清晰
    hi = img.resize((90, 90), Image.LANCZOS)
    hi.save(out_dir / f"{name}.png", "PNG", dpi=(216, 216))
    img.resize((60, 60), Image.LANCZOS).save(out_dir / f"{name}@2x.png", "PNG")
    hi.save(out_dir / f"{name}@3x.png", "PNG")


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
        draw_png(name, bg, shape, PNG_DIR / f"{name}.png")
        write_svg(name, bg, shape, SVG_DIR / f"{name}.svg")
        print(f"generated {name}.png / {name}.svg")


if __name__ == "__main__":
    main()
