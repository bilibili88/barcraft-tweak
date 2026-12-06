#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""补充生成 4 个原创模块图标：天气 / 临退模式 / 常用手势 / 实用功能。"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PNG_DIR = ROOT / "preference" / "Resources"
SVG_DIR = ROOT / "Resources" / "icons"
SIZE = 60
PNG_SIZE = 90
PNG_DPI = 216

# (文件名, 背景色, 图形名)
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


def draw_png(name, bg, shape, out_path):
    from PIL import Image, ImageDraw
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((2, 2, SIZE - 3, SIZE - 3), radius=14, fill=bg)
    if shape == "weather":
        d.ellipse((15, 15, 33, 33), outline="white", width=3)
        for x1, y1, x2, y2 in [(24,7,24,12),(24,36,24,41),(7,24,12,24),(36,24,41,24),(12,12,15,15),(33,33,36,36),(33,12,36,15),(12,33,15,36)]:
            d.line((x1, y1, x2, y2), fill="white", width=3)
        d.ellipse((16, 30, 36, 46), fill="white")
        d.ellipse((26, 26, 48, 46), fill="white")
        d.rectangle((16, 38, 48, 46), fill="white")
    elif shape == "shield":
        d.polygon([(30,9),(48,16),(48,30),(44,41),(30,51),(16,41),(12,30),(12,16)], outline="white", width=3)
        d.line((30,9,30,51), fill="white", width=3)
        d.polygon([(33,16),(21,33),(29,33),(26,45),(40,27),(32,27)], fill="white")
    elif shape == "hand":
        for cx in (26, 34, 42):
            d.rounded_rectangle((cx-4, 14 if cx==26 else (12 if cx==34 else 18), cx+4, 34), radius=4, outline="white", width=3)
        d.rounded_rectangle((12, 26, 46, 48), radius=8, outline="white", width=3)
        d.rounded_rectangle((8, 30, 18, 42), radius=4, outline="white", width=3)
    elif shape == "gear":
        d.ellipse((19, 19, 41, 41), outline="white", width=5)
        d.ellipse((26, 26, 34, 34), fill="white")
        import math
        for i in range(8):
            a = i * math.pi / 4
            cx = 30 + 15 * math.cos(a)
            cy = 30 + 15 * math.sin(a)
            d.ellipse((cx-3.5, cy-3.5, cx+3.5, cy+3.5), fill="white")
    elif shape == "float":
        d.rounded_rectangle((10, 16, 50, 44), radius=6, outline="white", width=3)
        d.line((16, 26, 30, 26), fill="white", width=3)
        d.line((16, 34, 24, 34), fill="white", width=3)
        d.ellipse((32, 25, 46, 39), outline="white", width=3)
    out_dir = out_path.parent
    # 基础名也输出 90px+216DPI（scale=3），保证 imageWithContentsOfFile 直接读时也清晰
    hi = img.resize((90, 90), Image.LANCZOS)
    hi.save(out_dir / f"{name}.png", "PNG", dpi=(216, 216))
    img.resize((60, 60), Image.LANCZOS).save(out_dir / f"{name}@2x.png", "PNG")
    hi.save(out_dir / f"{name}@3x.png", "PNG")


def main():
    PNG_DIR.mkdir(parents=True, exist_ok=True)
    SVG_DIR.mkdir(parents=True, exist_ok=True)
    for name, bg, shape in EXTRA:
        draw_png(name, bg, shape, PNG_DIR / f"{name}.png")
        (SVG_DIR / f"{name}.svg").write_text(
            f'<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60" width="60" height="60">\n  <rect x="2" y="2" width="56" height="56" rx="14" fill="{bg}"/>\n  {SVG_SHAPES[shape]}\n</svg>\n',
            encoding="utf-8")
        print("generated", name)


if __name__ == "__main__":
    main()
