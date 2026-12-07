"""BarCraft 图标绘制公共模块。

所有图形使用 60x60 设计坐标，按目标尺寸直接矢量式重绘，
不做小图放大插值，避免系统设置入口出现模糊。

iOS 风格质感的四个关键（之前只有纯平涂，所以显得很廉价）：
  1. 背景用左上 -> 右下的对角渐变，而不是一块死板的纯色；
  2. 顶部叠一层白色高光，底部叠一层内阴影，做出玻璃片的厚度；
  3. 白色符号带一层柔和投影，和底色拉开层次；
  4. 圆角用接近 iOS squircle 的比例（半径 13/56）。
"""
import math

from PIL import Image, ImageDraw, ImageFilter

DESIGN = 60.0
SUPERSAMPLE = 4


def _hex_to_rgb(value: str):
    value = value.lstrip("#")
    return (int(value[0:2], 16), int(value[2:4], 16), int(value[4:6], 16))


def _bg_pair(bg):
    """支持 '#RRGGBB' 或 ('#RRGGBB', '#RRGGBB')。

    只给一个颜色时自动推一个略暗的同色作为渐变末端，避免退化成平涂。
    """
    if isinstance(bg, (tuple, list)):
        return _hex_to_rgb(bg[0]), _hex_to_rgb(bg[1])
    c = _hex_to_rgb(bg)
    return c, (int(c[0] * 0.76), int(c[1] * 0.76), int(c[2] * 0.76))


def _diagonal_gradient(size, top, bottom):
    """左上 -> 右下 的线性渐变。

    先在 64x64 上算出颜色再放大：直接在高分辨率上逐像素算太慢，
    64 级渐变经过双线性插值后肉眼看不出色阶。
    """
    steps = 64
    small = Image.new("RGB", (steps, steps))
    px = small.load()
    for y in range(steps):
        for x in range(steps):
            t = (x / (steps - 1.0)) * 0.42 + (y / (steps - 1.0)) * 0.58
            t = max(0.0, min(1.0, t))
            px[x, y] = (
                int(top[0] + (bottom[0] - top[0]) * t),
                int(top[1] + (bottom[1] - top[1]) * t),
                int(top[2] + (bottom[2] - top[2]) * t),
            )
    return small.resize((size, size), Image.BILINEAR).convert("RGBA")


def _apply_gloss(img, size):
    """顶部一道向下淡出的白色高光。"""
    gloss = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(gloss)
    for y in range(size):
        a = int(52 * max(0.0, 1.0 - (y / size) * 2.3))
        if a <= 0:
            continue
        d.line([(0, y), (size, y)], fill=(255, 255, 255, a))
    return Image.alpha_composite(img, gloss)


def _apply_inner_shadow(img, size):
    """底部向上淡出的内阴影，制造厚度。"""
    shade = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(shade)
    for y in range(size):
        t = max(0.0, (y / size - 0.52) / 0.48)
        a = int(64 * t * t)
        if a <= 0:
            continue
        d.line([(0, y), (size, y)], fill=(0, 0, 0, a))
    return Image.alpha_composite(img, shade)


def _round_line(d, k, x1, y1, x2, y2, w, fill):
    """用圆头线段画一条带 round cap 的线。"""
    d.line([(int(x1 * k), int(y1 * k)), (int(x2 * k), int(y2 * k))],
           fill=fill, width=max(1, int(round(w * k))))
    r = w / 2.0
    d.ellipse([int((x1 - r) * k), int((y1 - r) * k),
               int((x1 + r) * k), int((y1 + r) * k)], fill=fill)
    d.ellipse([int((x2 - r) * k), int((y2 - r) * k),
               int((x2 + r) * k), int((y2 + r) * k)], fill=fill)


def _draw_shape(d, shape, k, bg_rgb):
    """把符号画到 ImageDraw 上。bg_rgb 用于需要「挖空」的部分。"""
    white = "white"
    hole = bg_rgb

    def box(x1, y1, x2, y2):
        return (int(round(x1 * k)), int(round(y1 * k)),
                int(round(x2 * k)), int(round(y2 * k)))

    def poly(points):
        return [(int(round(x * k)), int(round(y * k))) for x, y in points]

    def width(v):
        return max(1, int(round(v * k)))

    def radius(v):
        return max(1, int(round(v * k)))

    if shape == "bars":
        d.rounded_rectangle(box(14, 19, 46, 23.5), radius=radius(2.25), fill=white)
        d.rounded_rectangle(box(14, 28, 37, 32.5), radius=radius(2.25), fill=white)
        d.rounded_rectangle(box(14, 37, 27, 41.5), radius=radius(2.25), fill=white)

    elif shape == "clock":
        d.ellipse(box(13, 13, 47, 47), outline=white, width=width(3.6))
        _round_line(d, k, 30, 19.5, 30, 30, 3.6, white)
        _round_line(d, k, 30, 30, 38.5, 34.5, 3.6, white)
        d.ellipse(box(28.2, 28.2, 31.8, 31.8), fill=white)

    elif shape == "sun":
        d.ellipse(box(21, 21, 39, 39), outline=white, width=width(3.4))
        for i in range(8):
            a = i * math.pi / 4.0
            x1 = 30 + 11.5 * math.cos(a)
            y1 = 30 + 11.5 * math.sin(a)
            x2 = 30 + 16.0 * math.cos(a)
            y2 = 30 + 16.0 * math.sin(a)
            _round_line(d, k, x1, y1, x2, y2, 3.2, white)

    elif shape == "cloud":
        d.ellipse(box(12, 26, 32, 44), fill=white)
        d.ellipse(box(22, 18, 44, 40), fill=white)
        d.rectangle(box(16, 32, 42, 44), fill=white)
        d.rounded_rectangle(box(12, 38, 44, 44), radius=radius(3), fill=white)

    elif shape == "battery":
        d.rounded_rectangle(box(11, 19, 43, 41), radius=radius(6),
                            outline=white, width=width(3.4))
        d.rounded_rectangle(box(45, 25, 48.5, 35), radius=radius(1.75), fill=white)
        # 电池内部的闪电
        d.polygon(poly([(28, 23), (21, 33), (26, 33), (23, 40),
                        (33, 29), (28, 29), (31, 23)]), fill=white)

    elif shape == "globe":
        d.ellipse(box(13, 13, 47, 47), outline=white, width=width(3.4))
        d.ellipse(box(22, 13, 38, 47), outline=white, width=width(2.4))
        d.line([(int(14 * k), int(30 * k)), (int(46 * k), int(30 * k))],
               fill=white, width=width(2.4))

    elif shape == "signal":
        # 左下角发散的三段波纹
        d.ellipse(box(12, 37, 22, 47), fill=white)
        d.arc(box(15, 29, 39, 53), start=265, end=355, fill=white, width=width(3.4))
        d.arc(box(21, 21, 53, 53), start=265, end=355, fill=white, width=width(3.4))

    elif shape == "cellular":
        for x, top in ((11, 38), (20, 31), (29, 24), (38, 17)):
            d.rounded_rectangle(box(x, top, x + 7, 48), radius=radius(2.5), fill=white)

    elif shape == "wifi":
        d.arc(box(11, 15, 49, 37), start=200, end=340, fill=white, width=width(3.6))
        d.arc(box(18, 25, 42, 43), start=200, end=340, fill=white, width=width(3.6))
        d.ellipse(box(26, 40, 34, 48), fill=white)

    elif shape == "palette":
        d.ellipse(box(13, 13, 47, 47), outline=white, width=width(3.4))
        d.ellipse(box(19, 19, 27, 27), fill=white)
        d.ellipse(box(33, 19, 41, 27), fill=white)
        d.ellipse(box(19, 33, 27, 41), fill=white)
        d.ellipse(box(33, 33, 41, 41), fill=white)

    elif shape == "dots":
        for y in (19, 30, 41):
            for x in (19, 30, 41):
                d.ellipse(box(x - 4.5, y - 4.5, x + 4.5, y + 4.5), fill=white)

    elif shape == "sliders":
        for y, cx in ((20, 24), (32, 38), (44, 28)):
            d.rounded_rectangle(box(13, y - 2, 47, y + 2),
                                radius=radius(2), fill=white)
            d.ellipse(box(cx - 5, y - 5, cx + 5, y + 5),
                      fill=hole, outline=white, width=width(3))

    elif shape == "arrows":
        d.polygon(poly([(30, 8), (40, 22), (33, 22), (33, 32),
                        (27, 32), (27, 22), (20, 22)]), fill=white)
        d.polygon(poly([(30, 52), (20, 38), (27, 38), (27, 28),
                        (33, 28), (33, 38), (40, 38)]), fill=white)

    elif shape == "halfcircle":
        d.ellipse(box(13, 13, 47, 47), outline=white, width=width(3.4))
        d.pieslice(box(13, 13, 47, 47), start=270, end=90, fill=white)

    elif shape == "shield":
        d.polygon(poly([(30, 8), (47, 15), (47, 30), (43, 41),
                        (30, 52), (17, 41), (13, 30), (13, 15)]),
                  outline=white, width=width(3.2))
        d.polygon(poly([(33, 16), (21, 33), (29, 33),
                        (26, 45), (40, 27), (32, 27)]), fill=white)

    elif shape == "hand":
        # 三根手指：彼此留出 2pt 间隙，底部只探进手掌 2pt，避免糊成一团
        for x1, x2, top in ((20, 27, 16), (29, 36, 12), (38, 45, 17)):
            d.rounded_rectangle(box(x1, top, x2, 30),
                                radius=radius(3.5), outline=white, width=width(2.8))
        # 手掌
        d.rounded_rectangle(box(13, 28, 46, 48), radius=radius(9),
                            outline=white, width=width(2.8))
        # 拇指
        d.rounded_rectangle(box(6, 31, 17, 42), radius=radius(4),
                            outline=white, width=width(2.8))

    elif shape == "gear":
        for i in range(8):
            a = i * math.pi / 4.0
            cx = 30 + 15.5 * math.cos(a)
            cy = 30 + 15.5 * math.sin(a)
            d.ellipse(box(cx - 4, cy - 4, cx + 4, cy + 4), fill=white)
        d.ellipse(box(17, 17, 43, 43), outline=white, width=width(4.5))
        d.ellipse(box(25, 25, 35, 35), fill=white)

    elif shape == "float":
        d.rounded_rectangle(box(9, 15, 51, 45), radius=radius(7),
                            outline=white, width=width(3.2))
        _round_line(d, k, 16, 26, 30, 26, 3, white)
        _round_line(d, k, 16, 34, 24, 34, 3, white)
        d.ellipse(box(32, 25, 45, 38), outline=white, width=width(3))

    else:
        raise ValueError("unknown icon shape: " + shape)


def render_icon(bg, shape, size) -> Image.Image:
    hi = size * SUPERSAMPLE
    k = hi / DESIGN

    top_rgb, bottom_rgb = _bg_pair(bg)

    # 1) 渐变底 + 高光 + 内阴影，再用圆角蒙版裁出来
    base = _diagonal_gradient(hi, top_rgb, bottom_rgb)
    base = _apply_gloss(base, hi)
    base = _apply_inner_shadow(base, hi)

    mask = Image.new("L", (hi, hi), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (int(2 * k), int(2 * k), int(58 * k), int(58 * k)),
        radius=int(13 * k), fill=255)

    plate = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    plate.paste(base, (0, 0), mask)

    # 2) 符号层（单独画，方便做投影）
    symbol = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    _draw_shape(ImageDraw.Draw(symbol), shape, k, bottom_rgb)

    # 3) 符号投影：偏移 + 模糊 + 降透明
    shadow = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    shadow.paste(symbol, (int(0.9 * k), int(1.4 * k)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(0.9 * k))
    alpha = shadow.split()[3].point(lambda v: int(v * 0.38))
    shadow.putalpha(alpha)

    out = Image.alpha_composite(plate, shadow)
    out = Image.alpha_composite(out, symbol)
    return out.resize((size, size), Image.LANCZOS)
