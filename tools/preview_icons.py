"""Desktop test for LGIconStyler.c: styles sample icons in every style and
draws a preview sheet over a wallpaper. Usage: preview_icons.py LIB OUT.png"""
import ctypes, sys, math
import numpy as np
import skia

lib = ctypes.CDLL(sys.argv[1])
class P(ctypes.Structure):
    _fields_ = [("style", ctypes.c_int), ("tint", ctypes.c_float * 3), ("rim", ctypes.c_float), ("corner", ctypes.c_float)]
lib.lg_style_icon.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_size_t, ctypes.POINTER(P)]

S = 180
def squircle(s=S):
    # iOS-like continuous corner: superellipse n=5
    path = skia.Path(); n = 5; c = s / 2
    for k in range(361):
        t = math.radians(k); ct, st = math.cos(t), math.sin(t)
        x = c + c * math.copysign(abs(ct) ** (2 / n), ct); y = c + c * math.copysign(abs(st) ** (2 / n), st)
        path.moveTo(x, y) if k == 0 else path.lineTo(x, y)
    path.close(); return path

def icon(draw):
    surf = skia.Surface(S, S); cv = surf.getCanvas(); cv.clear(skia.ColorTRANSPARENT)
    cv.save(); cv.clipPath(squircle(), doAntiAlias=True); draw(cv); cv.restore()
    return surf.makeImageSnapshot().toarray(colorType=skia.kRGBA_8888_ColorType, alphaType=skia.kPremul_AlphaType).copy()

def fill(c): return skia.Paint(Color=c, AntiAlias=True)
def lin(c1, c2, y0=0, y1=S, x0=0, x1=0):
    return skia.Paint(AntiAlias=True, Shader=skia.GradientShader.MakeLinear([(x0, y0), (x1, y1)], [c1, c2]))

samples = [
    ("white on green", lambda cv: (cv.drawPaint(lin(0xFF4CD964, 0xFF1FAF4B)),
        cv.drawRRect(skia.RRect.MakeRectXY(skia.Rect(55, 40, 125, 140), 22, 22), fill(0xFFFFFFFF)),
        cv.drawCircle(90, 122, 7, fill(0xFF27B851)))),
    ("red on white", lambda cv: (cv.drawPaint(fill(0xFFFFFFFF)),
        cv.drawCircle(70, 78, 24, fill(0xFFFF3B30)), cv.drawCircle(110, 78, 24, fill(0xFFFF3B30)),
        cv.drawPath(skia.Path().moveTo(48, 88).lineTo(90, 138).lineTo(132, 88).close(), fill(0xFFFF3B30)))),
    ("gradient", lambda cv: (cv.drawPaint(lin(0xFF3A7BFF, 0xFF9B4DFF, 0, S, 0, S)),
        cv.drawPath(skia.Path().moveTo(70, 52).lineTo(130, 90).lineTo(70, 128).close(), fill(0xFFFFFFFF)))),
    ("photo-like", lambda cv: (cv.drawPaint(lin(0xFF2E9BFF, 0xFFFFB46B)),
        cv.drawCircle(120, 62, 20, fill(0xFFFFF4C2)),
        cv.drawPath(skia.Path().moveTo(0, 150).lineTo(60, 90).lineTo(110, 135).lineTo(150, 100).lineTo(S, 130).lineTo(S, S).lineTo(0, S).close(), fill(0xFF2F6B3A)))),
    ("black on yellow", lambda cv: (cv.drawPaint(fill(0xFFFFE600)),
        cv.drawRRect(skia.RRect.MakeRectXY(skia.Rect(52, 45, 128, 135), 36, 36), fill(0xFF000000)),
        cv.drawCircle(76, 82, 8, fill(0xFFFFE600)), cv.drawCircle(104, 82, 8, fill(0xFFFFE600)))),
    ("big symbol on white", lambda cv: (cv.drawPaint(fill(0xFFFFFFFF)),
        cv.drawCircle(90, 90, 74, fill(0xFF9A9CA3)), cv.drawCircle(90, 90, 66, fill(0xFFD9DADF)),
        [cv.drawLine(90 + 58 * math.cos(math.radians(k)), 90 + 58 * math.sin(math.radians(k)),
                     90 + 66 * math.cos(math.radians(k)), 90 + 66 * math.sin(math.radians(k)),
                     skia.Paint(Color=0xFF6E7077, StrokeWidth=2, AntiAlias=True)) for k in range(0, 360, 10)],
        cv.drawPath(skia.Path().moveTo(132, 48).lineTo(98, 98).lineTo(82, 82).close(), fill(0xFFE8473C)),
        cv.drawPath(skia.Path().moveTo(48, 132).lineTo(82, 82).lineTo(98, 98).close(), fill(0xFFFFFFFF)))),
    ("big logo, white bg", lambda cv: (cv.drawPaint(fill(0xFFFFFFFF)),
        cv.drawCircle(90, 90, 76, fill(0xFF111111)),
        cv.drawCircle(90, 84, 34, fill(0xFFFFFFFF)), cv.drawRect(skia.Rect(80, 110, 100, 166), fill(0xFFFFFFFF)))),
    ("gear, light gradient", lambda cv: (cv.drawPaint(lin(0xFFF2F2F4, 0xFFB9BBC2)),
        [cv.drawRect(skia.Rect(84, 6, 96, 30), skia.Paint(Color=0xFF8E9098, AntiAlias=True)) if False else None for _ in [0]],
        [(cv.save(), cv.rotate(k, 90, 90), cv.drawRRect(skia.RRect.MakeRectXY(skia.Rect(82, 10, 98, 34), 3, 3), fill(0xFF6E7078)), cv.restore()) for k in range(0, 360, 20)],
        cv.drawCircle(90, 90, 62, fill(0xFF6E7078)), cv.drawCircle(90, 90, 50, fill(0xFFD8D9DE)),
        cv.drawCircle(90, 90, 16, fill(0xFF6E7078)))),
    ("big M, white bg", lambda cv: (cv.drawPaint(fill(0xFFFFFFFF)),
        cv.drawPath(skia.Path().moveTo(22, 140).lineTo(22, 46).lineTo(90, 100).lineTo(158, 46).lineTo(158, 140),
            skia.Paint(AntiAlias=True, Style=skia.Paint.kStroke_Style, StrokeWidth=24, Color=0xFFE8473C, StrokeJoin=skia.Paint.kRound_Join)),
        cv.drawRect(skia.Rect(10, 46, 34, 152), fill(0xFF4285F4)), cv.drawRect(skia.Rect(146, 46, 170, 152), fill(0xFF34A853)))),
    ("game art", lambda cv: (cv.drawPaint(lin(0xFF8FB7D9, 0xFF39424E)),
        [cv.drawCircle(20 + (k * 37) % 150, 15 + (k * 53) % 160, 6 + (k * 7) % 18, fill([0xFFE9D7B5, 0xFF7A3B2E, 0xFFDDE4EA, 0xFF27303A, 0xFFC9A15A][k % 5])) for k in range(40)],
        cv.drawRRect(skia.RRect.MakeRectXY(skia.Rect(60, 40, 120, 150), 18, 18), fill(0xFFB8C2CC)),
        cv.drawCircle(90, 70, 16, fill(0xFF2A3440)))),
    ("gear to the edge", lambda cv: (cv.drawPaint(lin(0xFFEDEDF0, 0xFFC4C6CC)),
        [(cv.save(), cv.rotate(k, 90, 90), cv.drawRRect(skia.RRect.MakeRectXY(skia.Rect(83, 4, 97, 30), 3, 3), fill(0xFF5E6068)), cv.restore()) for k in range(0, 360, 15)],
        cv.drawCircle(90, 90, 70, fill(0xFF5E6068)), cv.drawCircle(90, 90, 58, fill(0xFFE4E5E9)),
        [(cv.save(), cv.rotate(k, 90, 90), cv.drawRect(skia.Rect(87, 34, 93, 90), fill(0xFF5E6068)), cv.restore()) for k in (0, 120, 240)],
        cv.drawCircle(90, 90, 12, fill(0xFF5E6068)))),
    ("red box on white", lambda cv: (cv.drawPaint(fill(0xFFFFFFFF)),
        cv.drawRRect(skia.RRect.MakeRectXY(skia.Rect(30, 52, 150, 128), 22, 22), fill(0xFFFF0000)),
        cv.drawPath(skia.Path().moveTo(78, 70).lineTo(110, 90).lineTo(78, 110).close(), fill(0xFFFFFFFF)))),
    ("black spiral on yellow", lambda cv: (cv.drawPaint(lin(0xFFFFD84A, 0xFFF6B800)),
        cv.drawPath((lambda p: [p.moveTo(90, 90)] and [p.lineTo(90 + 3.2 * t / 10 * math.cos(t / 10), 90 + 3.2 * t / 10 * math.sin(t / 10)) for t in range(1, 200)] and p)(skia.Path()),
            skia.Paint(AntiAlias=True, Style=skia.Paint.kStroke_Style, StrokeWidth=11, Color=0xFF111111, StrokeCap=skia.Paint.kRound_Cap)))),
    ("multicolour", lambda cv: (cv.drawPaint(fill(0xFFFFFFFF)),
        cv.drawCircle(68, 68, 20, fill(0xFFEA4335)), cv.drawCircle(112, 68, 20, fill(0xFF4285F4)),
        cv.drawCircle(68, 112, 20, fill(0xFFFBBC05)), cv.drawCircle(112, 112, 20, fill(0xFF34A853)))),
]
styles = [("Original", None), ("Default", 0), ("Dark", 1), ("Clear light", 2), ("Clear dark", 3), ("Tinted light", 4), ("Tinted dark", 5)]
import os
if os.environ.get("ONLY"): styles = [x for x in styles if x[0] in os.environ["ONLY"].split(",")]
tint = (0.25, 0.55, 1.0)

base = [icon(d) for _, d in samples]
pad, lab = 24, 150
W = lab + len(samples) * (S + pad) + pad; H = pad + len(styles) * (S + pad + 10)
sheet = skia.Surface(W, H); cv = sheet.getCanvas()
cv.drawPaint(skia.Paint(Shader=skia.GradientShader.MakeLinear([(0, 0), (W, H)], [0xFF7A2E8E, 0xFF1F6FB2, 0xFF1C9C7A])))
for k in range(9):   # some wallpaper detail, so see-through styles are visible
    cv.drawCircle(80 + k * 160, 120 + (k % 3) * 400, 90, fill(0x55FFC870 if k % 2 else 0x4430E0FF))
font = skia.Font(None, 22)
for r, (name, st) in enumerate(styles):
    y = pad + r * (S + pad + 10)
    cv.drawString(name, 12, y + S / 2 + 8, font, fill(0xFFFFFFFF))
    for c, arr in enumerate(base):
        a = arr.copy()
        if st is not None:
            p = P(st, (ctypes.c_float * 3)(*tint), 1.0, 0.225)
            lib.lg_style_icon(a.ctypes.data, S, S, S * 4, ctypes.byref(p))
        img = skia.Image.fromarray(a, colorType=skia.kRGBA_8888_ColorType, alphaType=skia.kPremul_AlphaType)
        cv.drawImage(img, lab + pad + c * (S + pad), y)
sheet.makeImageSnapshot().save(sys.argv[2], skia.kPNG)
print("ok", W, H)
