"""BarCraft 图标绘制公共模块 —— iOS SF Symbols 风格。

设计语言（对齐 NiceBarX / iOS 设置 App）：
  - 不用渐变方块底、不用玻璃高光内阴影（那是 App 图标风格，不是设置项图标）；
  - 用「纯色符号」：实心填充 + 粗描边，圆头圆角；
  - 少数图标（时间）用「纯色圆形徽标 + 白色符号」；
  - 全部在 60x60 设计坐标里 4x 超采样绘制，再 LANCZOS 缩到目标尺寸，保证清晰。

每个图标由 spec 决定：
  ("symbol", 主色, 形状)      纯色符号，无底色
  ("badge", 底色, 主色, 形状)  圆形/圆角徽标底 + 另一色符号
"""
import math

from PIL import Image, ImageDraw, ImageFilter

DESIGN = 60.0
SUPERSAMPLE = 4


def _hex(value: str):
    value = value.lstrip("#")
    return (int(value[0:2], 16), int(value[2:4], 16), int(value[4:6], 16), 255)


def _round_line(d, k, x1, y1, x2, y2, w, fill):
    d.line([(int(x1 * k), int(y1 * k)), (int(x2 * k), int(y2 * k))],
           fill=fill, width=max(1, int(round(w * k))))
    r = w / 2.0
    for x, y in ((x1, y1), (x2, y2)):
        d.ellipse([int((x - r) * k), int((y - r) * k),
                   int((x + r) * k), int((y + r) * k)], fill=fill)


def _draw_symbol(d, shape, k, color):
    """把符号画在 60x60 坐标上。color 是 RGBA 元组。"""
    c = color

    def box(x1, y1, x2, y2):
        return (int(round(x1 * k)), int(round(y1 * k)),
                int(round(x2 * k)), int(round(y2 * k)))

    def poly(points):
        return [(int(round(x * k)), int(round(y * k))) for x, y in points]

    def w(v):
        return max(1, int(round(v * k)))

    def r(v):
        return max(1, int(round(v * k)))

    if shape == "clock":
        # 实心圆 + 白色指针（由调用方传白色）——这里画的是徽标里的指针
        # 用深色指针版本也支持：color 即指针色
        _round_line(d, k, 30, 19, 30, 30, 4.2, c)
        _round_line(d, k, 30, 30, 39, 33, 4.2, c)

    elif shape == "clock_outline":
        d.ellipse(box(12, 12, 48, 48), outline=c, width=w(4))
        _round_line(d, k, 30, 19, 30, 30, 4, c)
        _round_line(d, k, 30, 30, 38, 34, 4, c)

    elif shape == "sun":
        d.ellipse(box(20, 20, 40, 40), fill=c)
        for i in range(8):
            a = i * math.pi / 4.0
            x1 = 30 + 12.5 * math.cos(a)
            y1 = 30 + 12.5 * math.sin(a)
            x2 = 30 + 18 * math.cos(a)
            y2 = 30 + 18 * math.sin(a)
            _round_line(d, k, x1, y1, x2, y2, 3.4, c)

    elif shape == "battery":
        # 描边电池壳 + 实心电量条 + 正极头
        d.rounded_rectangle(box(9, 19, 45, 41), radius=r(5), outline=c, width=w(3.4))
        d.rounded_rectangle(box(47, 25, 50, 35), radius=r(1.5), fill=c)
        d.rounded_rectangle(box(13, 23, 39, 37), radius=r(2.5), fill=c)

    elif shape == "speedometer":
        # 描边圆表盘 + 刻度点 + 指针
        d.ellipse(box(10, 10, 50, 50), outline=c, width=w(3.6))
        for i in range(9):
            a = math.pi + i * (math.pi / 8.0)
            cx = 30 + 15 * math.cos(a)
            cy = 30 + 15 * math.sin(a)
            d.ellipse(box(cx - 1.2, cy - 1.2, cx + 1.2, cy + 1.2), fill=c)
        d.ellipse(box(26.5, 26.5, 33.5, 33.5), fill=c)
        _round_line(d, k, 30, 30, 41, 21, 3.6, c)

    elif shape == "signal":
        # 中心竖杆 + 三层波纹（iOS 信号风格）
        d.rounded_rectangle(box(28, 33, 32, 51), radius=r(2), fill=c)
        d.ellipse(box(27, 27, 33, 33), fill=c)
        for rad, sw in ((9, 3.6), (16, 3.6), (23, 3.4)):
            d.arc(box(30 - rad, 30 - rad, 30 + rad, 30 + rad),
                  start=205, end=335, fill=c, width=w(sw))

    elif shape == "app_grid":
        # 实心圆角方块 + 右上小圆点（NiceBarX 的图标项）
        d.rounded_rectangle(box(11, 13, 45, 47), radius=r(9), fill=c)
        d.ellipse(box(40, 8, 53, 21), fill=c)

    elif shape == "shield":
        d.polygon(poly([(30, 8), (47, 15), (47, 30), (43, 41),
                        (30, 52), (17, 41), (13, 30), (13, 15)]),
                  outline=c, width=w(3.4))
        # 实心闪电
        d.polygon(poly([(33, 16), (21, 34), (29, 34),
                        (26, 46), (41, 27), (32, 27)]), fill=c)

    elif shape == "hand":
        # 实心手掌 + 三指 + 拇指
        d.rounded_rectangle(box(14, 29, 44, 49), radius=r(9), fill=c)
        for x1, x2, top in ((21, 28, 15), (30, 37, 11), (39, 46, 16)):
            d.rounded_rectangle(box(x1, top, x2, 33), radius=r(3.5), fill=c)
        d.rounded_rectangle(box(7, 32, 18, 43), radius=r(4.5), fill=c)

    elif shape == "gear":
        # 实心齿轮：外圈 8 齿 + 内圆孔
        for i in range(8):
            a = i * math.pi / 4.0
            cx = 30 + 15 * math.cos(a)
            cy = 30 + 15 * math.sin(a)
            d.ellipse(box(cx - 5, cy - 5, cx + 5, cy + 5), fill=c)
        d.ellipse(box(15, 15, 45, 45), fill=c)
        d.ellipse(box(24, 24, 36, 36), fill=(0, 0, 0, 0))

    elif shape == "halfcircle":
        d.ellipse(box(12, 12, 48, 48), outline=c, width=w(3.6))
        d.pieslice(box(12, 12, 48, 48), start=270, end=90, fill=c)

    elif shape == "sliders":
        for y, cx in ((20, 23), (30, 38), (40, 27)):
            d.rounded_rectangle(box(11, y - 2.5, 49, y + 2.5), radius=r(2.5), fill=c)
            d.ellipse(box(cx - 5.5, y - 5.5, cx + 5.5, y + 5.5),
                      fill=(255, 255, 255, 255), outline=c, width=w(3))

    elif shape == "bars":
        for y, x2 in ((18, 48), (30, 40), (42, 30)):
            d.rounded_rectangle(box(12, y - 2.5, x2, y + 2.5), radius=r(2.5), fill=c)

    elif shape == "wifi":
        d.arc(box(9, 16, 51, 40), start=205, end=335, fill=c, width=w(4))
        d.arc(box(18, 27, 42, 47), start=205, end=335, fill=c, width=w(4))
        d.ellipse(box(27, 43, 33, 49), fill=c)

    elif shape == "cellular":
        for x, top in ((10, 38), (20, 31), (30, 24), (40, 17)):
            d.rounded_rectangle(box(x, top, x + 8, 49), radius=r(2.5), fill=c)

    elif shape == "float":
        d.rounded_rectangle(box(9, 14, 51, 46), radius=r(7), outline=c, width=w(3.6))
        _round_line(d, k, 16, 26, 30, 26, 3.2, c)
        _round_line(d, k, 16, 34, 25, 34, 3.2, c)
        d.ellipse(box(35, 26, 46, 37), outline=c, width=w(3.2))

    elif shape == "cloud":
        d.ellipse(box(11, 27, 34, 45), fill=c)
        d.ellipse(box(23, 17, 47, 41), fill=c)
        d.rounded_rectangle(box(15, 34, 43, 45), radius=r(4), fill=c)

    elif shape == "palette":
        d.ellipse(box(10, 10, 50, 50), outline=c, width=w(3.6))
        for x, y in ((22, 22), (38, 22), (22, 38), (38, 38)):
            d.ellipse(box(x - 3, y - 3, x + 3, y + 3), fill=c)

    elif shape == "dots":
        for y in (18, 30, 42):
            for x in (18, 30, 42):
                d.ellipse(box(x - 4, y - 4, x + 4, y + 4), fill=c)

    else:
        raise ValueError("unknown icon shape: " + shape)


def render_icon(spec, size) -> Image.Image:
    """按 spec 渲染一枚图标。

    spec:
      ("symbol", color, shape)          纯色符号
      ("badge", badge_color, sym_color, shape)  圆形徽标 + 符号
    """
    hi = size * SUPERSAMPLE
    k = hi / DESIGN
    kind = spec[0]

    img = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    if kind == "badge":
        badge = _hex(spec[1])
        sym = _hex(spec[2])
        shape = spec[3]
        # 纯色正圆徽标（NiceBarX 时间图标就是纯粉圆，无渐变无描边）
        pad = 4.0
        d.ellipse((int(pad * k), int(pad * k),
                   int((DESIGN - pad) * k), int((DESIGN - pad) * k)), fill=badge)
        _draw_symbol(d, shape, k, sym)

    elif kind == "symbol":
        color = _hex(spec[1])
        _draw_symbol(d, spec[2], k, color)

    else:
        raise ValueError("unknown icon kind: " + kind)

    return img.resize((size, size), Image.LANCZOS)
