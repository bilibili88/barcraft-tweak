"""把生成的图标拼成一张预览图，方便一次性检阅。"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
PNG_DIR = ROOT / "preference" / "Resources"

NAMES = [
    "bc_entry", "bc_time", "bc_weather", "bc_battery",
    "bc_speed", "bc_signal", "bc_icons", "bc_escape",
    "bc_gesture", "bc_utility", "bc_appearance", "bc_global",
    "bc_float", "bc_wifi", "bc_cellular",
]

CELL = 150
COLS = 5
PAD = 24
LABEL_H = 34

out = sys.argv[1] if len(sys.argv) > 1 else "output/_icons_preview.png"
cols = COLS
rows = (len(NAMES) + cols - 1) // cols
W = cols * CELL + (cols + 1) * PAD
H = rows * (CELL + LABEL_H) + (rows + 1) * PAD

sheet = Image.new("RGB", (W, H), (242, 242, 247))
d = ImageDraw.Draw(sheet)

try:
    font = ImageFont.truetype("C:/Windows/Fonts/arial.ttf", 17)
except OSError:
    font = ImageFont.load_default()

for i, name in enumerate(NAMES):
    r, c = divmod(i, cols)
    x = PAD + c * (CELL + PAD)
    y = PAD + r * (CELL + LABEL_H + PAD)
    png = PNG_DIR / f"{name}.png"
    if not png.exists():
        continue
    icon = Image.open(png).convert("RGBA").resize((CELL, CELL), Image.LANCZOS)
    sheet.paste(icon, (x, y), icon)
    d.text((x + CELL / 2, y + CELL + 6), name.replace("bc_", ""),
           fill=(60, 60, 67), anchor="ma", font=font)

Path(out).parent.mkdir(parents=True, exist_ok=True)
sheet.save(out)
print("preview:", out, sheet.size)
