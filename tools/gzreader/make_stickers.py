#!/usr/bin/env python3
"""GZreader's sticker packs: draws each sticker as an SVG and writes the packs
as GZreader's site serves them, for Kindles to download (the Stickers window's
"+ Packs" tab: gzreader_stickers.lua).

    python3 tools/gzreader/make_stickers.py

writes docs/stickers/index.json (the packs: names, tab colours, each sticker's
id, name and size) and docs/stickers/files/<id>.svg, where <id> is the first
16 hex digits of the file's SHA-256 (a Kindle keeps a file only when that
matches). The same files go to hub/gzhub/sticker_packs: a device hub starts
its own sticker library from them (hub/gzhub/stickers.py). All drawings are GZreader's own. KOReader draws SVGs with nanosvg:
shapes, paths and gradients only (no text, no filters, no <use>), so every
sticker is made of those. Each has a white edge round it, as a die-cut sticker.
"""
import hashlib
import json
import math
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# (the site's copy, for Kindles without a hub; the hub image's copy, which a hub starts its own library from)
OUTS = [os.path.join(ROOT, "docs", "stickers"), os.path.join(ROOT, "hub", "gzhub", "sticker_packs")]

INK = "#2b2140"
EDGE = 9  # the white die-cut edge's width (each side: half of it)


def fmt(v):
    return ("%.2f" % v).rstrip("0").rstrip(".") if isinstance(v, float) else str(v)


def el(tag, **a):
    attrs = " ".join('%s="%s"' % (k.rstrip("_").replace("_", "-"), fmt(v)) for k, v in a.items() if v is not None)
    return (tag, attrs)


def circle(cx, cy, r, fill, stroke=INK, sw=3, **k):
    return el("circle", cx=cx, cy=cy, r=r, fill=fill, stroke=stroke, stroke_width=sw, **k)


def ellipse(cx, cy, rx, ry, fill, stroke=INK, sw=3, **k):
    return el("ellipse", cx=cx, cy=cy, rx=rx, ry=ry, fill=fill, stroke=stroke, stroke_width=sw, **k)


def path(d, fill, stroke=INK, sw=3, **k):
    return el("path", d=d, fill=fill, stroke=stroke, stroke_width=sw, stroke_linejoin="round", stroke_linecap="round", **k)


def rect(x, y, w, h, fill, rx=0, stroke=INK, sw=3, **k):
    return el("rect", x=x, y=y, width=w, height=h, rx=rx, fill=fill, stroke=stroke, stroke_width=sw, **k)


def poly(points, fill, stroke=INK, sw=3):
    return el("polygon", points=" ".join("%s,%s" % (fmt(float(x)), fmt(float(y))) for x, y in points), fill=fill, stroke=stroke,
              stroke_width=sw, stroke_linejoin="round")


def line(x1, y1, x2, y2, stroke=INK, sw=3):
    return el("line", x1=x1, y1=y1, x2=x2, y2=y2, stroke=stroke, stroke_width=sw, stroke_linecap="round")


def star_pts(cx, cy, r, inner=0.45, n=5, rot=-90):
    pts = []
    for k in range(2 * n):
        rr = r if k % 2 == 0 else r * inner
        a = math.radians(rot + k * 180 / n)
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    return pts


def heart_d(cx, cy, s):
    # a heart s wide, its middle at (cx, cy)
    h = s * 0.9
    return ("M{0},{1} C{2},{3} {4},{5} {0},{6} C{7},{5} {8},{3} {0},{1} Z").format(
        fmt(cx), fmt(cy - h * 0.18), fmt(cx - s * 0.62), fmt(cy - h * 0.75), fmt(cx - s * 0.7), fmt(cy + h * 0.1),
        fmt(cy + h * 0.55), fmt(cx + s * 0.7), fmt(cx + s * 0.62))


def face(cx, cy, s=1.0, cheeks="#ff9ec7", mood="smile"):
    """Kawaii eyes, a smile and pink cheeks, centred at (cx, cy)."""
    out = [circle(cx - 9 * s, cy - 2 * s, 2.8 * s, INK, stroke="none", sw=0),
           circle(cx + 9 * s, cy - 2 * s, 2.8 * s, INK, stroke="none", sw=0),
           circle(cx - 8.2 * s, cy - 3.2 * s, 0.9 * s, "#ffffff", stroke="none", sw=0),
           circle(cx + 9.8 * s, cy - 3.2 * s, 0.9 * s, "#ffffff", stroke="none", sw=0)]
    if cheeks:
        out += [ellipse(cx - 15 * s, cy + 4 * s, 3.6 * s, 2.2 * s, cheeks, stroke="none", sw=0),
                ellipse(cx + 15 * s, cy + 4 * s, 3.6 * s, 2.2 * s, cheeks, stroke="none", sw=0)]
    if mood == "smile":
        out.append(path("M{},{} Q{},{} {},{}".format(fmt(cx - 5 * s), fmt(cy + 3 * s), fmt(cx), fmt(cy + 9 * s), fmt(cx + 5 * s),
                                                      fmt(cy + 3 * s)), "none", sw=2.4 * s))
    else:  # a little open mouth
        out.append(ellipse(cx, cy + 5 * s, 3 * s, 3.4 * s, "#ff6b8b", sw=2 * s))
    return out


def sparkle(cx, cy, r, fill="#ffffff", stroke="none"):
    return poly(star_pts(cx, cy, r, inner=0.22, n=4, rot=-90), fill, stroke=stroke, sw=1.5 if stroke != "none" else 0)


def grad(gid, stops, x2="0", y2="1"):
    # (in percentages: KOReader's SVG reader takes "0"/"1" as one colour, the last)
    s = "".join('<stop offset="%s%%" stop-color="%s"/>' % (fmt(float(o) * 100), c) for o, c in stops)
    return '<linearGradient id="%s" x1="0%%" y1="0%%" x2="%s%%" y2="%s%%">%s</linearGradient>' % (gid, fmt(float(x2) * 100), fmt(float(y2) * 100), s)


def svg(parts, w=120, h=120, defs=""):
    """The sticker: a white edge under every shape (its die-cut), then the shapes."""
    edge, body = [], []
    for tag, attrs in parts:
        body.append("<%s %s/>" % (tag, attrs))
        # the same shape, white and wider, under everything (skipping the face's dots)
        a = attrs
        import re
        sw = re.search(r'stroke-width="([\d.]+)"', a)
        width = (float(sw.group(1)) if sw else 0) + EDGE
        a = re.sub(r'fill="[^"]*"', 'fill="#ffffff"', a)
        a = re.sub(r'stroke="[^"]*"', 'stroke="#ffffff"', a)
        a = re.sub(r'stroke-width="[^"]*"', '', a)
        a = re.sub(r'stroke-line(join|cap)="[^"]*"', '', a)
        a = re.sub(r'stroke-dasharray="[^"]*"', '', a)
        if 'stroke="' not in a:
            a += ' stroke="#ffffff"'
        edge.append('<%s %s stroke-width="%s" stroke-linejoin="round" stroke-linecap="round"/>' % (tag, a.strip(), fmt(width)))
    d = "<defs>%s</defs>" % defs if defs else ""
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">%s%s%s</svg>\n'
            % (w, h, w, h, d, "".join(edge), "".join(body)))


# ------------------------------------------------------------------ Whimsy: colourful, cute

def rainbow():
    parts = []
    for i, c in enumerate(["#ff5b5b", "#ffa53b", "#ffe14d", "#5fd068", "#4fb3ff", "#9b6bff"]):
        r = 46 - i * 6
        parts.append(path("M{},{} A{},{} 0 0 1 {},{}".format(60 - r, 80, r, r, 60 + r, 80), "none", stroke=c, sw=6.5))
    for cx in (24, 96):
        parts += [circle(cx - 7, 84, 9, "#ffffff", sw=2.5), circle(cx + 5, 82, 11, "#ffffff", sw=2.5),
                  rect(cx - 14, 84, 30, 9, "#ffffff", rx=4.5, stroke="none", sw=0)]
    return parts


def sun():
    parts = []
    for k in range(12):
        a = math.radians(k * 30)
        parts.append(poly([(60 + 34 * math.cos(a - 0.18), 60 + 34 * math.sin(a - 0.18)), (60 + 52 * math.cos(a), 60 + 52 * math.sin(a)),
                           (60 + 34 * math.cos(a + 0.18), 60 + 34 * math.sin(a + 0.18))], "#ffb627", sw=2.5))
    parts.append(circle(60, 60, 34, "#ffd93d"))
    return parts + face(60, 62, 1.2)


def cloud():
    return [path("M28,82 C12,82 10,60 28,58 C26,38 52,32 60,46 C68,30 96,34 94,56 C112,56 112,82 96,82 Z", "#dff1ff")] + face(60, 66, 1.05, cheeks="#ffb3cf")


def star_face():
    return [poly(star_pts(60, 63, 52, inner=0.5), "#ffd84d")] + face(60, 66, 1.0)


def heart_face():
    return [path(heart_d(60, 60, 92), "#ff7aa8")] + face(60, 58, 1.05, cheeks="#ff4d8b")


def mushroom():
    return [rect(44, 62, 32, 38, "#fff4e0", rx=12),
            path("M14,66 C14,26 106,26 106,66 Z", "#ff5d5d"),
            circle(38, 46, 7, "#ffffff", sw=2), circle(64, 38, 6, "#ffffff", sw=2), circle(86, 52, 6.5, "#ffffff", sw=2),
            circle(56, 58, 4, "#ffffff", sw=2)] + face(60, 80, 0.75, cheeks="#ffb3b3")


def cupcake():
    return [poly([(30, 62), (90, 62), (82, 104), (38, 104)], "#7ad3ff"),
            line(48, 64, 50, 102, sw=2), line(60, 64, 60, 102, sw=2), line(72, 64, 70, 102, sw=2),
            path("M24,64 C18,48 34,36 44,40 C46,24 74,22 78,40 C90,34 104,48 96,64 Z", "#ffb3d9"),
            circle(60, 22, 7, "#ff4d6d"), line(60, 15, 66, 8, sw=2.5),
            rect(40, 44, 6, 2.5, "#ffe14d", rx=1, stroke="none", sw=0), rect(70, 50, 6, 2.5, "#5fd068", rx=1, stroke="none", sw=0),
            rect(56, 38, 6, 2.5, "#4fb3ff", rx=1, stroke="none", sw=0)]


def ice_cream():
    return [poly([(38, 56), (82, 56), (60, 112)], "#f2b56b"),
            line(44, 66, 72, 86, sw=1.8), line(76, 66, 50, 92, sw=1.8),
            circle(48, 50, 18, "#ff9ec7"), circle(72, 50, 18, "#a8e6cf"), circle(60, 32, 18, "#fff1a8")] + face(60, 34, 0.7)


def moon():
    return [path("M78,16 C46,18 30,48 40,76 C48,98 76,108 98,96 C66,96 52,62 66,36 C70,28 74,22 78,16 Z", "#ffe680"),
            sparkle(92, 30, 9, "#ffd84d", INK), sparkle(22, 30, 6, "#ffd84d", INK), sparkle(98, 62, 5, "#ffd84d", INK)] + \
        [circle(54, 62, 2.4, INK, stroke="none", sw=0), path("M50,72 Q56,77 62,72", "none", sw=2.2),
         ellipse(48, 68, 3, 2, "#ffb3cf", stroke="none", sw=0)]


def daisy():
    parts = []
    for k in range(10):
        a = math.radians(k * 36)
        parts.append(ellipse(60 + 30 * math.cos(a), 60 + 30 * math.sin(a), 16, 9, "#ffffff", sw=2.5,
                             transform="rotate(%s %s %s)" % (fmt(math.degrees(a)), fmt(60 + 30 * math.cos(a)), fmt(60 + 30 * math.sin(a)))))
    parts.append(circle(60, 60, 20, "#ffc93c"))
    return parts + face(60, 61, 0.7, cheeks="#ff9e6b")


def balloon():
    return [path("M60,92 C62,100 54,106 60,114", "none", sw=2.2),
            path("M60,10 C88,10 98,38 88,60 C80,78 66,88 60,90 C54,88 40,78 32,60 C22,38 32,10 60,10 Z", "#b18cff"),
            poly([(55, 90), (65, 90), (60, 96)], "#b18cff", sw=2.5),
            path("M44,26 Q38,36 40,46", "none", stroke="#ffffff", sw=4)]


def cactus():
    return [poly([(34, 84), (86, 84), (80, 112), (40, 112)], "#e07a5f"), rect(30, 78, 60, 10, "#f4a582", rx=3),
            path("M48,78 L48,34 C48,18 72,18 72,34 L72,78 Z", "#6cc070"),
            path("M48,58 L38,58 C30,58 30,46 30,40 C30,34 38,34 38,40 L38,48 L48,48", "#6cc070"),
            path("M72,50 L82,50 C90,50 90,40 90,34 C90,28 82,28 82,34 L82,42 L72,42", "#6cc070"),
            circle(60, 16, 6, "#ff7aa8", sw=2)] + face(60, 52, 0.6, cheeks="#ff9ec7")


def planet():
    return [ellipse(60, 64, 54, 14, "none", stroke="#ff8fab", sw=5),
            circle(60, 60, 30, "#7ad3ff"),
            path("M14,62 C30,76 92,76 106,62", "none", stroke="#ff8fab", sw=5)] + face(60, 60, 0.8) + \
        [sparkle(102, 22, 7, "#ffe14d", INK), sparkle(18, 28, 5, "#ffe14d", INK)]


def snail():
    return [path("M12,96 C12,84 24,80 34,80 L92,80 C104,80 108,92 100,96 Z", "#ffd6a5"),
            line(26, 80, 20, 60, sw=2.5), line(34, 80, 34, 60, sw=2.5), circle(20, 58, 3.5, INK, stroke="none", sw=0),
            circle(34, 58, 3.5, INK, stroke="none", sw=0),
            circle(70, 60, 30, "#c77dff"),
            path("M70,60 m-6,0 a6,6 0 1,1 12,0 a12,12 0 1,1 -24,0 a18,18 0 1,1 36,0", "none", sw=2.8)] + \
        [ellipse(28, 88, 3, 2, "#ff9ec7", stroke="none", sw=0)]


def bee():
    return [ellipse(42, 40, 16, 12, "#e6f7ff", sw=2.5, transform="rotate(-25 42 40)"),
            ellipse(74, 38, 16, 12, "#e6f7ff", sw=2.5, transform="rotate(25 74 38)"),
            ellipse(60, 70, 34, 26, "#ffd23f"),
            path("M48,46 Q44,70 48,94", "none", sw=6), path("M66,45 Q62,70 66,95", "none", sw=6),
            line(94, 70, 104, 70, sw=3)] + face(36, 68, 0.6)


def strawberry():
    return [path("M60,108 C30,96 16,68 22,50 C28,36 46,36 60,42 C74,36 92,36 98,50 C104,68 90,96 60,108 Z", "#ff4d6d"),
            poly([(40, 40), (50, 26), (56, 36), (60, 22), (64, 36), (70, 26), (80, 40), (60, 46)], "#5fd068", sw=2.5)] + \
        [ellipse(x, y, 1.6, 2.6, "#fff1a8", stroke="none", sw=0) for x, y in
         [(38, 58), (50, 66), (68, 66), (80, 58), (44, 80), (60, 82), (76, 80), (52, 94), (66, 94)]] + face(60, 66, 0.6, cheeks=None)


def donut():
    parts = [circle(60, 62, 44, "#f2b56b"),
             path("M20,58 C22,30 44,20 60,20 C86,20 104,40 100,62 C96,70 90,64 84,70 C76,78 70,66 60,72 C50,78 42,66 34,72 C26,76 20,68 20,58 Z",
                  "#ff8fc7"),
             circle(60, 62, 13, "#ffffff")]
    for (x, y, c, a) in [(38, 40, "#4fb3ff", 20), (54, 30, "#ffe14d", -30), (74, 34, "#5fd068", 40), (86, 50, "#ffffff", -10),
                         (32, 56, "#9b6bff", 60), (78, 62, "#ff5b5b", 15)]:
        parts.append(rect(x - 4, y - 1.4, 8, 2.8, c, rx=1.4, stroke="none", sw=0, transform="rotate(%d %d %d)" % (a, x, y)))
    return parts


def teacup():
    return [path("M86,58 C104,56 104,80 84,80", "none", sw=6), path("M86,58 C104,56 104,80 84,80", "none", stroke="#9ad8c8", sw=2.5),
            path("M24,50 L92,50 C92,82 78,98 58,98 C38,98 24,82 24,50 Z", "#9ad8c8"),
            ellipse(58, 104, 44, 7, "#ffd6e0"),
            path("M44,40 C40,32 50,28 46,18", "none", stroke="#b9a6d8", sw=3), path("M62,40 C58,32 68,28 64,18", "none", stroke="#b9a6d8", sw=3)] + \
        face(58, 70, 0.75)


def sparkles():
    return [sparkle(46, 62, 34, "#ffd84d", INK), sparkle(88, 32, 18, "#ff9ec7", INK), sparkle(90, 88, 14, "#7ad3ff", INK)]


def cherries():
    return [path("M40,74 C44,46 56,26 76,16", "none", stroke="#3d8b37", sw=3.5), path("M78,76 C76,50 76,30 76,16", "none", stroke="#3d8b37", sw=3.5),
            ellipse(86, 18, 14, 7, "#6cc070", sw=2.5, transform="rotate(-20 86 18)"),
            circle(38, 84, 20, "#ff3b5c"), circle(80, 86, 20, "#ff3b5c"),
            path("M30,76 Q32,70 38,70", "none", stroke="#ffffff", sw=3.5), path("M72,78 Q74,72 80,72", "none", stroke="#ffffff", sw=3.5)]


def whale():
    return [path("M12,70 C12,44 40,36 64,40 C88,44 100,58 104,70 C110,64 116,56 114,46 C120,58 118,78 104,84 C92,98 60,102 36,96 C20,92 12,84 12,70 Z",
                 "#7cc6fe"),
            path("M18,78 C30,88 62,92 90,84", "none", stroke="#ffffff", sw=3),
            path("M44,36 C42,24 48,18 52,14 M44,36 C38,28 32,26 28,24", "none", stroke="#7cc6fe", sw=3)] + face(42, 64, 0.65)


# ------------------------------------------------------------------ Neon dream: '90s neon rainbows, GZreader's own

NEON = [(0, "#ff3cac"), (0.5, "#a65cff"), (1, "#2bd9fe")]
SUNSET = [(0, "#ffe53b"), (0.55, "#ff6a88"), (1, "#a63cff")]
LIME = [(0, "#c6ff3c"), (1, "#22e3c4")]


def neon_defs():
    return grad("neon", NEON, x2="1", y2="1") + grad("sunset", SUNSET) + grad("lime", LIME, x2="1", y2="1") + \
        grad("rainbow", [(0, "#ff3b3b"), (0.2, "#ff9f1c"), (0.4, "#ffe53b"), (0.6, "#3cff8f"), (0.8, "#2bd9fe"), (1, "#c03cff")], x2="1", y2="0")


def glints(*pts):
    return [sparkle(x, y, r, "#ffffff") for x, y, r in pts]


def twinkles(*pts):
    """Sparkles outside a shape: yellow, outlined (a white one would vanish into the sticker's edge)."""
    return [sparkle(x, y, r * 1.2, "#ffe53b", INK) for x, y, r in pts]


def neon_heart():
    return [path(heart_d(60, 62, 100), "url(#neon)", sw=4)] + glints((40, 40, 9), (80, 74, 6), (62, 30, 4)) + \
        [circle(x, y, 1.8, "#ffffff", stroke="none", sw=0) for x, y in [(50, 58), (70, 50), (58, 80), (82, 44)]]


def shooting_star():
    return [path("M14,96 L60,58 L66,68 Z", "url(#rainbow)", sw=3), path("M8,82 L56,52 L58,62 Z", "url(#neon)", sw=3),
            poly(star_pts(76, 44, 34, inner=0.46, rot=-70), "url(#sunset)", sw=4)] + glints((70, 36, 7)) + twinkles((104, 92, 7))


def bolt():
    return [poly([(66, 8), (26, 66), (54, 66), (42, 112), (94, 46), (64, 46), (82, 8)], "url(#sunset)", sw=4)] + glints((70, 22, 6), (52, 92, 5))


def smiley():
    return [circle(60, 60, 48, "url(#sunset)", sw=4), ellipse(44, 50, 6, 10, INK, stroke="none", sw=0), ellipse(76, 50, 6, 10, INK, stroke="none", sw=0),
            path("M34,68 Q60,98 86,68", "none", sw=5)] + glints((40, 28, 7), (92, 82, 5))


def gem():
    return [poly([(30, 30), (90, 30), (110, 54), (60, 110), (10, 54)], "url(#neon)", sw=4),
            line(10, 54, 110, 54, sw=2.5), line(30, 30, 44, 54, sw=2.5), line(90, 30, 76, 54, sw=2.5), line(60, 30, 44, 54, sw=2.5),
            line(60, 30, 76, 54, sw=2.5), line(44, 54, 60, 110, sw=2.5), line(76, 54, 60, 110, sw=2.5)] + glints((38, 40, 6)) + twinkles((98, 18, 8))


def neon_rainbow():
    parts = []
    for i, c in enumerate(["#ff3cac", "#ffe53b", "#3cff8f", "#2bd9fe", "#a65cff"]):
        r = 48 - i * 7.5
        parts.append(path("M{},{} A{},{} 0 0 1 {},{}".format(60 - r, 86, r, r, 60 + r, 86), "none", stroke=c, sw=7.5))
    parts += [path("M4,90 L116,90", "none", sw=0.01, stroke="none")]
    return parts + twinkles((20, 30, 7), (100, 26, 9), (60, 66, 6))


def neon_planet():
    return [path("M10,70 C24,90 96,90 110,70", "none", stroke="#ffe53b", sw=6),
            circle(60, 60, 32, "url(#lime)", sw=4),
            path("M14,56 C30,40 90,40 106,56", "none", stroke="#ff3cac", sw=6),
            path("M10,70 C24,90 96,90 110,70", "none", stroke="#ff3cac", sw=6)] + glints((48, 44, 6)) + twinkles((104, 20, 8), (16, 24, 6))


def cassette():
    return [rect(10, 28, 100, 66, "url(#neon)", rx=8, sw=4), rect(24, 40, 72, 28, "#1d1530", rx=5, sw=2.5),
            circle(42, 54, 9, "#ffe53b", sw=2.5), circle(78, 54, 9, "#ffe53b", sw=2.5),
            poly([(32, 94), (40, 78), (80, 78), (88, 94)], "#ff9ff3", sw=3)] + glints((100, 34, 6))


def skate():
    return [path("M34,14 L60,14 L62,62 C80,60 104,66 104,82 L104,88 L20,88 L22,62 Z", "url(#neon)", sw=4),
            line(42, 30, 58, 30, stroke="#ffffff", sw=3), line(42, 42, 60, 42, stroke="#ffffff", sw=3),
            rect(18, 88, 90, 8, "#ffe53b", rx=3, sw=3),
            circle(34, 104, 10, "#3cff8f", sw=3), circle(88, 104, 10, "#3cff8f", sw=3),
            circle(108, 92, 7, "#ff3cac", sw=3)] + glints((26, 66, 5))


def shades():
    return [path("M10,48 L110,48", "none", sw=5),
            path(heart_d(36, 62, 46), "url(#neon)", sw=4), path(heart_d(84, 62, 46), "url(#neon)", sw=4),
            path("M52,54 Q60,48 68,54", "none", sw=4)] + glints((30, 56, 5), (78, 56, 5))


def palm_sunset():
    return [circle(60, 62, 44, "url(#sunset)", sw=4),
            rect(16, 70, 88, 3, "#a63cff", stroke="none", sw=0), rect(20, 80, 80, 3, "#a63cff", stroke="none", sw=0),
            rect(28, 90, 64, 3, "#a63cff", stroke="none", sw=0),
            path("M70,104 C66,80 66,60 72,40", "none", stroke="#1d1530", sw=6),
            path("M72,40 C60,30 44,32 34,40 C48,38 60,40 72,40 C66,26 70,16 80,10 C78,22 76,32 72,40 C84,30 98,30 106,38 C94,38 82,38 72,40 "
                 "C86,44 94,54 96,66 C86,56 78,48 72,40", "#1d1530", stroke="#1d1530", sw=2)]


def starburst():
    return [poly(star_pts(60, 60, 54, inner=0.62, n=12), "url(#lime)", sw=4), poly(star_pts(60, 60, 28, inner=0.5, n=5), "url(#neon)", sw=3)] + \
        glints((60, 46, 5))


def ice_pop():
    return [rect(52, 86, 16, 28, "#f2c38b", rx=7, sw=3),
            path("M30,30 C30,10 90,10 90,30 L90,90 L30,90 Z", "url(#neon)", sw=4),
            path("M30,48 C46,56 74,40 90,48", "none", stroke="#ffffff", sw=3),
            path("M30,68 C46,76 74,60 90,68", "none", stroke="#ffffff", sw=3)] + glints((44, 30, 6))


def crown():
    return [poly([(12, 94), (18, 34), (40, 62), (60, 22), (80, 62), (102, 34), (108, 94)], "url(#sunset)", sw=4),
            rect(12, 88, 96, 16, "#a65cff", rx=4, sw=4),
            circle(60, 22, 6, "#2bd9fe", sw=2.5), circle(18, 34, 5, "#3cff8f", sw=2.5), circle(102, 34, 5, "#ff3cac", sw=2.5)] + \
        glints((60, 70, 7), (36, 96, 4), (84, 96, 4))


def disco_ball():
    parts = [line(60, 4, 60, 18, sw=3), circle(60, 64, 46, "url(#neon)", sw=4)]
    for y in (40, 56, 72, 88):
        w = math.sqrt(max(0, 46 ** 2 - (y - 64) ** 2))
        parts.append(line(60 - w, y, 60 + w, y, stroke="#ffffff", sw=1.5))
    for x in (36, 52, 68, 84):
        parts.append(path("M{},{} Q{},64 {},{}".format(x, 20, x + (x - 60) * 0.3, x, 108), "none", stroke="#ffffff", sw=1.5))
    return parts + glints((40, 40, 8)) + twinkles((100, 22, 8), (102, 98, 6))


# ------------------------------------------------------------------ Planner: for planners and to-do pages

def check_badge():
    return [poly(star_pts(60, 60, 52, inner=0.84, n=16), "#5fd068"), path("M36,62 L54,80 L86,42", "none", stroke="#ffffff", sw=9),
            path("M36,62 L54,80 L86,42", "none", sw=2)]


def gold_star():
    return [poly(star_pts(60, 64, 54, inner=0.48), "#ffcf33", sw=3.5), poly(star_pts(60, 64, 30, inner=0.48), "#ffe680", stroke="none", sw=0)] + \
        glints((46, 46, 6))


def arrow():
    return [path("M12,74 C40,74 56,60 70,46 L60,36 L104,30 L98,74 L86,62 C70,80 46,94 12,94 Z", "#ff7a59")]


def pushpin():
    return [line(60, 74, 60, 114, sw=4), ellipse(60, 74, 30, 9, "#ff4d6d"), rect(46, 30, 28, 44, "#ff4d6d", rx=4),
            ellipse(60, 26, 22, 10, "#ff4d6d"), path("M52,36 L52,64", "none", stroke="#ffffff", sw=4)]


def paperclip():
    return [path("M44,98 L44,30 C44,14 74,14 74,30 L74,86 C74,96 58,96 58,86 L58,40", "none", stroke="#8a9bb0", sw=7),
            path("M44,98 L44,30 C44,14 74,14 74,30 L74,86 C74,96 58,96 58,86 L58,40", "none", stroke="#d9e2ec", sw=3)]


def clock():
    parts = [circle(60, 60, 48, "#ffffff", sw=4), circle(60, 60, 42, "#e8f6ff", stroke="none", sw=0)]
    for k in range(12):
        a = math.radians(k * 30)
        parts.append(line(60 + 36 * math.cos(a), 60 + 36 * math.sin(a), 60 + 42 * math.cos(a), 60 + 42 * math.sin(a), sw=2.5))
    return parts + [line(60, 60, 60, 30, sw=4), line(60, 60, 80, 70, sw=4), circle(60, 60, 4, INK, stroke="none", sw=0)]


def alarm():
    return [line(36, 100, 28, 112, sw=5), line(84, 100, 92, 112, sw=5),
            circle(30, 26, 14, "#ff7a59"), circle(90, 26, 14, "#ff7a59"),
            circle(60, 64, 42, "#ffd23f", sw=4), circle(60, 64, 32, "#ffffff", sw=2),
            line(60, 64, 60, 42, sw=4), line(60, 64, 76, 70, sw=4)]


def coffee():
    return [path("M88,54 C108,52 108,84 86,84", "none", sw=6), path("M88,54 C108,52 108,84 86,84", "none", stroke="#c98b5a", sw=2.5),
            path("M22,44 L94,44 L88,104 L28,104 Z", "#c98b5a"), rect(22, 40, 72, 10, "#ffffff", rx=4),
            path("M42,32 C38,24 48,20 44,10", "none", stroke="#a28979", sw=3), path("M60,32 C56,24 66,20 62,10", "none", stroke="#a28979", sw=3),
            path(heart_d(58, 74, 26), "#ffd6e0", sw=2)]


def gift():
    return [rect(16, 50, 88, 58, "#ff7aa8", rx=4), rect(10, 38, 100, 18, "#ff9ec7", rx=4),
            rect(52, 38, 16, 70, "#ffe14d", sw=2.5),
            path("M60,38 C40,14 22,30 34,38 Z", "#ffe14d", sw=2.5), path("M60,38 C80,14 98,30 86,38 Z", "#ffe14d", sw=2.5)]


def cake():
    return [rect(18, 62, 84, 44, "#ffd6a5", rx=6), path("M18,70 C30,80 42,64 54,74 C66,84 78,64 90,74 C96,78 100,74 102,70 L102,62 L18,62 Z",
                                                          "#ff9ec7"),
            rect(34, 40, 6, 22, "#7ad3ff", rx=2, sw=2), rect(57, 36, 6, 26, "#ffe14d", rx=2, sw=2), rect(80, 40, 6, 22, "#5fd068", rx=2, sw=2),
            path("M37,38 C33,32 37,26 37,24 C41,28 41,34 37,38 Z", "#ffb627", sw=1.5),
            path("M60,34 C56,28 60,22 60,20 C64,24 64,30 60,34 Z", "#ffb627", sw=1.5),
            path("M83,38 C79,32 83,26 83,24 C87,28 87,34 83,38 Z", "#ffb627", sw=1.5)]


def plane():
    return [path("M10,66 L104,30 C114,28 116,38 108,42 L72,62 L62,104 L52,104 L54,70 L28,82 L22,96 L14,96 L16,76 Z", "#7ad3ff"),
            path("M40,72 C30,74 18,90 8,92", "none", stroke="#b9e3ff", sw=3, stroke_dasharray="4 6")]


def envelope():
    return [rect(12, 30, 96, 64, "#fff4e0", rx=5), path("M12,34 L60,70 L108,34", "none", sw=3),
            path(heart_d(60, 72, 22), "#ff4d6d", sw=2)]


def bulb():
    return [path("M60,12 C34,12 22,34 28,54 C32,66 42,72 44,84 L76,84 C78,72 88,66 92,54 C98,34 86,12 60,12 Z", "#ffe14d"),
            rect(44, 84, 32, 10, "#c0c7d1", rx=3), rect(46, 94, 28, 10, "#c0c7d1", rx=3), path("M52,106 L68,106", "none", sw=4),
            path("M50,60 L56,48 L62,62 L68,48 L70,60", "none", stroke="#ff9f1c", sw=2.5)] + \
        [line(60 + 44 * math.cos(math.radians(a)), 50 + 44 * math.sin(math.radians(a)), 60 + 52 * math.cos(math.radians(a)),
              50 + 52 * math.sin(math.radians(a)), stroke="#ffb627", sw=3.5) for a in (-160, -135, -45, -20)]


def flag():
    return [line(26, 10, 26, 112, sw=5), path("M28,14 C48,6 64,24 98,14 L98,62 C64,72 48,54 28,62 Z", "#9b6bff"),
            poly(star_pts(62, 38, 12), "#ffe14d", sw=2)]


def house():
    return [rect(24, 56, 72, 50, "#ffd6a5"), poly([(14, 60), (60, 18), (106, 60)], "#ff7a59", sw=3.5),
            rect(52, 76, 18, 30, "#a0704b", rx=2, sw=2.5), rect(32, 66, 14, 14, "#9ad8ff", sw=2.5), rect(76, 66, 14, 14, "#9ad8ff", sw=2.5),
            path(heart_d(60, 46, 14), "#ff4d6d", sw=2)]


def calendar():
    parts = [rect(14, 22, 92, 86, "#ffffff", rx=8), rect(14, 22, 92, 22, "#ff7a59", rx=8), rect(14, 36, 92, 8, "#ff7a59", stroke="none", sw=0),
             rect(30, 12, 8, 20, "#c0c7d1", rx=3, sw=2.5), rect(82, 12, 8, 20, "#c0c7d1", rx=3, sw=2.5)]
    for r in range(3):
        for c in range(4):
            on = (r, c) == (1, 2)
            parts.append(rect(24 + c * 20, 52 + r * 18, 12, 11, "#ffd23f" if on else "#e8eef5", rx=2, stroke=INK if on else "none",
                              sw=2 if on else 0))
    return parts


def heart_plain():
    return [path(heart_d(60, 60, 100), "#ff4d6d")] + glints((40, 40, 8))


PACKS = [
    ("whimsy", "Whimsy", ("#FFE6F0", "#FF5D9E"), [
        ("Rainbow", rainbow), ("Sun", sun), ("Cloud", cloud), ("Star", star_face), ("Heart", heart_face), ("Mushroom", mushroom),
        ("Cupcake", cupcake), ("Ice cream", ice_cream), ("Moon", moon), ("Daisy", daisy), ("Balloon", balloon), ("Cactus", cactus),
        ("Planet", planet), ("Snail", snail), ("Bee", bee), ("Strawberry", strawberry), ("Donut", donut), ("Teacup", teacup),
        ("Sparkles", sparkles), ("Cherries", cherries), ("Whale", whale),
    ]),
    ("neon-dream", "Neon dream", ("#F0E6FF", "#A65CFF"), [
        ("Glitter heart", neon_heart), ("Shooting star", shooting_star), ("Lightning", bolt), ("Smiley", smiley), ("Gem", gem),
        ("Neon rainbow", neon_rainbow), ("Planet", neon_planet), ("Mixtape", cassette), ("Roller skate", skate), ("Heart shades", shades),
        ("Palm sunset", palm_sunset), ("Starburst", starburst), ("Ice pop", ice_pop), ("Crown", crown), ("Disco ball", disco_ball),
    ]),
    ("planner", "Planner", ("#FFF3D9", "#F29F1C"), [
        ("Done", check_badge), ("Gold star", gold_star), ("Arrow", arrow), ("Pin", pushpin), ("Paper clip", paperclip), ("Clock", clock),
        ("Alarm", alarm), ("Coffee", coffee), ("Gift", gift), ("Birthday", cake), ("Trip", plane), ("Letter", envelope), ("Idea", bulb),
        ("Flag", flag), ("Home", house), ("Date", calendar), ("Heart", heart_plain),
    ]),
]

SIZE = 72  # a sticker's size on the page at 1x, in the drawing's units (as Kid Pix's are)


def build():
    """The packs' list and their files: (index, { "<id>.svg": text })."""
    packs, files = [], {}
    for slug, name, (tint, edge), items in PACKS:
        defs = neon_defs() if slug == "neon-dream" else ""
        listed = []
        for iname, fn in items:
            text = svg(fn(), defs=defs)
            sid = hashlib.sha256(text.encode()).hexdigest()[:16]
            files["%s.svg" % sid] = text
            listed.append({"id": sid, "name": iname, "type": "svg", "w": SIZE, "h": SIZE})
        packs.append({"slug": slug, "name": name, "tint": tint, "edge": edge, "items": listed})
    return {"version": 1, "packs": packs}, files


def write(out, index, files):
    where = os.path.join(out, "files")
    os.makedirs(where, exist_ok=True)
    for f in os.listdir(where):
        if f not in files:
            os.remove(os.path.join(where, f))
    for name, text in files.items():
        with open(os.path.join(where, name), "w") as fh:
            fh.write(text)
    with open(os.path.join(out, "index.json"), "w") as fh:
        fh.write(json.dumps(index, indent=1) + "\n")


def main():
    index, files = build()
    for out in OUTS:
        write(out, index, files)
    print("stickers:", ", ".join("%s %d" % (p["name"], len(p["items"])) for p in index["packs"]))


if __name__ == "__main__":
    main()
