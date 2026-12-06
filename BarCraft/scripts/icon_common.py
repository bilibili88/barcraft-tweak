"""BarCraft 图标绘制公共模块。

所有图形使用 60x60 设计坐标，按目标尺寸直接矢量式重绘，
不做小图放大插值，避免系统设置入口出现模糊。
"""
from PIL import Image, ImageDraw

DESIGN = 60.0
SUPERSAMPLE = 4


def render_icon(bg: str, shape: str, size: int) -> Image.Image:
    hi = size * SUPERSAMPLE
    k = hi / DESIGN
    img = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def box(x1, y1, x2, y2):
        return (int(round(x1 * k)), int(round(y1 * k)),
                int(round(x2 * k)), int(round(y2 * k)))

    def poly(points):
        return [(int(round(x * k)), int(round(y * k))) for x, y in points]

    def width(v):
        return max(1, int(round(v * k)))

    def radius(v):
        return max(1, int(round(v * k)))

    white = "white"
    d.rounded_rectangle(box(2, 2, 58, 58), radius=radius(14), fill=bg)

    if shape == "bars":
        d.rounded_rectangle(box(14, 20, 46, 24), radius=radius(2), fill=white)
        d.rounded_rectangle(box(14, 28, 36, 32), radius=radius(2), fill=white)
        d.rounded_rectangle(box(14, 36, 26, 40), radius=radius(2), fill=white)

    elif shape == "clock":
        d.ellipse(box(13, 13, 47, 47), outline=white, width=width(4))
        d.line([(int(30 * k), int(30 * k)), (int(30 * k), int(19 * k))],
               fill=white, width=width(4))
        d.line([(int(30 * k), int(30 * k)), (int(39 * k), int(35 * k))],
               fill=white, width=width(4))

    elif shape == "signal":
        for x, top in ((12, 34), (22, 28), (32, 22), (42, 16)):
            d.rounded_rectangle(box(x, top, x + 6, 46), radius=radius(2), fill=white)

    elif shape == "wifi":
        d.arc(box(12, 16, 48, 36), start=200, end=340, fill=white, width=width(4))
        d.arc(box(18, 25, 42, 40), start=200, end=340, fill=white, width=width(4))
        d.ellipse(box(26, 39, 34, 47), fill=white)

    elif shape == "battery":
        d.rounded_rectangle(box(12, 20, 42, 40), radius=radius(4),
                            outline=white, width=width(4))
        d.rounded_rectangle(box(44, 26, 48, 34), radius=radius(2), fill=white)
        d.rounded_rectangle(box(16, 24, 32, 36), radius=radius(2), fill=white)

    elif shape == "dots":
        for y in (20, 30, 40):
            for x in (20, 30, 40):
                d.ellipse(box(x - 4, y - 4, x + 4, y + 4), fill=white)

    elif shape == "sliders":
        for y, cx in ((20, 24), (32, 38), (44, 28)):
            d.rounded_rectangle(box(13, y - 2, 47, y + 2),
                                radius=radius(2), fill=white)
            d.ellipse(box(cx - 5, y - 5, cx + 5, y + 5),
                      fill=bg, outline=white, width=width(3))

    elif shape == "arrows":
        d.polygon(poly([(30, 10), (39, 23), (33, 23), (33, 33),
                        (27, 33), (27, 23), (21, 23)]), fill=white)
        d.polygon(poly([(30, 50), (21, 37), (27, 37), (27, 27),
                        (33, 27), (33, 37), (39, 37)]), fill=white)

    elif shape == "halfcircle":
        d.ellipse(box(13, 13, 47, 47), outline=white, width=width(4))
        d.pieslice(box(13, 13, 47, 47), start=270, end=90, fill=white)

    elif shape == "weather":
        d.ellipse(box(15, 15, 33, 33), outline=white, width=width(3))
        rays = [(24, 7, 24, 12), (24, 36, 24, 41), (7, 24, 12, 24),
                (36, 24, 41, 24), (12, 12, 15, 15), (33, 33, 36, 36),
                (33, 12, 36, 15), (12, 33, 15, 36)]
        for x1, y1, x2, y2 in rays:
            d.line([(int(x1 * k), int(y1 * k)), (int(x2 * k), int(y2 * k))],
                   fill=white, width=width(3))
        d.ellipse(box(16, 30, 36, 46), fill=white)
        d.ellipse(box(26, 26, 48, 46), fill=white)
        d.rectangle(box(16, 38, 48, 46), fill=white)

    elif shape == "shield":
        d.polygon(poly([(30, 9), (48, 16), (48, 30), (44, 41),
                        (30, 51), (16, 41), (12, 30), (12, 16)]),
                  outline=white, width=width(3))
        d.polygon(poly([(33, 16), (21, 33), (29, 33),
                        (26, 45), (40, 27), (32, 27)]), fill=white)

    elif shape == "hand":
        for cx, top in ((26, 16), (34, 12), (42, 18)):
            d.rounded_rectangle(box(cx - 4, top, cx + 4, 34),
                                radius=radius(4), outline=white, width=width(3))
        d.rounded_rectangle(box(12, 26, 46, 48), radius=radius(8),
                            outline=white, width=width(3))
        d.rounded_rectangle(box(8, 30, 18, 42), radius=radius(4),
                            outline=white, width=width(3))

    elif shape == "gear":
        d.ellipse(box(19, 19, 41, 41), outline=white, width=width(5))
        d.ellipse(box(26, 26, 34, 34), fill=white)
        import math
        for i in range(8):
            a = i * math.pi / 4
            cx = 30 + 15 * math.cos(a)
            cy = 30 + 15 * math.sin(a)
            d.ellipse(box(cx - 3.5, cy - 3.5, cx + 3.5, cy + 3.5), fill=white)

    elif shape == "float":
        d.rounded_rectangle(box(10, 16, 50, 44), radius=radius(6),
                            outline=white, width=width(3))
        d.line([(int(16 * k), int(26 * k)), (int(30 * k), int(26 * k))],
               fill=white, width=width(3))
        d.line([(int(16 * k), int(34 * k)), (int(24 * k), int(34 * k))],
               fill=white, width=width(3))
        d.ellipse(box(32, 25, 46, 39), outline=white, width=width(3))

    else:
        raise ValueError("unknown icon shape: " + shape)

    return img.resize((size, size), Image.LANCZOS)
