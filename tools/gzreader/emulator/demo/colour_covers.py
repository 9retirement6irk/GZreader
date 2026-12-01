#!/usr/bin/env python3
"""Colour covers for a demo library (from make_library.py), for colour
screens: each grey cover becomes a duotone in a cloth colour (its dark parts
the colour, its light parts a warm paper), in <id>.jpg and inside <id>.epub,
and the audiobooks' and albums' covers too.

  colour_covers.py <library dir> <out dir>

<out dir> gets a copy of the library with the covers in colour."""
import io, os, shutil, sys, zipfile
from PIL import Image, ImageOps

SRC, OUT = sys.argv[1], sys.argv[2]
os.makedirs(OUT, exist_ok=True)

# book cloth: deep colours a shelf of old books has
CLOTH = [(122, 31, 43), (31, 62, 105), (36, 92, 66), (160, 86, 26), (84, 46, 102), (22, 104, 112),
         (150, 40, 32), (58, 74, 40), (176, 126, 36), (44, 52, 92), (118, 60, 38), (30, 120, 98),
         (136, 52, 90), (70, 100, 140), (164, 64, 48), (52, 82, 58)]
PAPER = (246, 238, 220)


def duo(data, k):
    im = Image.open(io.BytesIO(data)).convert("L")
    dark = CLOTH[k % len(CLOTH)]
    # (a grey cover's light parts are its background on dark covers: keep the lettering readable)
    deep = tuple(int(c * 0.45) for c in dark)
    out = ImageOps.colorize(im, black=deep, white=PAPER, mid=dark, blackpoint=0, whitepoint=235, midpoint=120)
    buf = io.BytesIO()
    out.save(buf, "JPEG", quality=88)
    return buf.getvalue()


for name in sorted(os.listdir(SRC)):
    src = os.path.join(SRC, name)
    dst = os.path.join(OUT, name)
    stem, ext = os.path.splitext(name)
    num = int("".join(c for c in stem if c.isdigit()) or 0)
    if ext == ".jpg":
        open(dst, "wb").write(duo(open(src, "rb").read(), num))
    elif ext == ".epub":
        zin = zipfile.ZipFile(src)
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as zout:
            for item in zin.infolist():
                data = zin.read(item.filename)
                if item.filename.lower().endswith("cover.jpg"):
                    data = duo(data, num)
                zout.writestr(item, data, compress_type=item.compress_type)
        open(dst, "wb").write(buf.getvalue())
    elif os.path.isfile(src):
        shutil.copyfile(src, dst)
print("coloured covers in", OUT)
