#!/usr/bin/env python3
"""The hub's app icons (hub/gzhub/static/icons/), for its web pages added to a phone's home screen: the mark at the
top of every page (a cream disc with GZ in the page's own Lora) on the header's wood.

    python3 tools/gzreader/make_hub_icons.py        (needs Pillow, fontTools and brotli)

Written once and kept in the repository; run again only to change them.
- icon-192.png, icon-512.png: the icon as it is ("any").
- icon-maskable-512.png: the same with the disc inside the middle four fifths, for a launcher that cuts its own shape.
- apple-touch-icon.png (180): a full square, no see-through corners (iOS rounds them itself).
"""
import io
import os

from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
STATIC = os.path.join(HERE, "..", "..", "hub", "gzhub", "static")
WOOD, WOOD2, CREAM, TERRA = (0x3D, 0x2B, 0x22), (0x8D, 0x6A, 0x48), (0xFA, 0xF1, 0xE4), (0xB5, 0x58, 0x3A)


def lora_bold():
    """The pages' own bold (a .woff2), as bytes PIL can read."""
    font = TTFont(os.path.join(STATIC, "fonts", "lora-700.woff2"))
    font.flavor = None
    out = io.BytesIO()
    font.save(out)
    return out.getvalue()


def icon(size, disc, font_bytes):
    """A square of `size`: the header's wood (lighter towards the top right, as the header is), a cream disc `disc`
    of the side across with a terracotta ring, and GZ on it."""
    big = size * 4  # (drawn large and brought down: smooth edges)
    img = Image.new("RGB", (big, big), WOOD)
    px = img.load()
    cx, cy, reach = big * 0.78, 0.0, big * 0.95
    for y in range(big):
        for x in range(big):
            t = min(1.0, (((x - cx) / 1.25) ** 2 + (y - cy) ** 2) ** 0.5 / reach / 0.58)
            px[x, y] = tuple(round(WOOD2[i] + (WOOD[i] - WOOD2[i]) * t) for i in range(3))
    draw = ImageDraw.Draw(img)
    r = big * disc / 2
    mid = big / 2
    ring = big * 0.022
    draw.ellipse([mid - r - ring, mid - r - ring, mid + r + ring, mid + r + ring], fill=TERRA)
    draw.ellipse([mid - r, mid - r, mid + r, mid + r], fill=CREAM)
    font = ImageFont.truetype(io.BytesIO(font_bytes), round(r * 0.92))
    box = draw.textbbox((0, 0), "GZ", font=font)
    draw.text((mid - (box[0] + box[2]) / 2, mid - (box[1] + box[3]) / 2), "GZ", font=font, fill=WOOD)
    return img.resize((size, size), Image.LANCZOS)


def main():
    font_bytes = lora_bold()
    out = os.path.join(STATIC, "icons")
    os.makedirs(out, exist_ok=True)
    for name, size, disc in (("icon-192.png", 192, 0.72), ("icon-512.png", 512, 0.72), ("icon-maskable-512.png", 512, 0.56),
                             ("apple-touch-icon.png", 180, 0.72)):
        icon(size, disc, font_bytes).save(os.path.join(out, name), optimize=False)
        print(name, os.path.getsize(os.path.join(out, name)), "bytes")


if __name__ == "__main__":
    main()
