#!/usr/bin/env python3
"""GZreader's wallpaper packs: surfaces to put behind Home and the tabs (a
desk's wood, leather, felt; linen, kraft paper, cork…). They aren't part of
GZreader: each pack is downloaded from the Wallpaper window's "+ Packs" tab
and kept on the Kindle (gzreader_wallpapers.lua, gzreader_packs.lua).

    python3 tools/gzreader/make_wallpapers.py [--force]

writes docs/wallpapers/index.json and docs/wallpapers/files/<id>.jpg (the
wallpaper, 900 x 1200, in colour: a grey screen shows it grey) and
files/<id>.png (its tile, 200 px), <id> being the first 16 hex digits of the
file's SHA-256. The same files go to hub/gzhub/wallpaper_packs.

All of them are drawn here from noise and lines (numpy, Pillow): no photos.
They are kept light, so what's on Home stays readable over them; the darker
ones say so in their names. Files that are there are kept (another Pillow
writes other bytes) unless --force.
"""
import hashlib
import io
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUTS = [os.path.join(ROOT, "docs", "wallpapers"), os.path.join(ROOT, "hub", "gzhub", "wallpaper_packs")]
W, H = 900, 1200


def rng(seed):
    return np.random.default_rng(seed)


def blur(a, radius):
    im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
    return np.asarray(im.filter(ImageFilter.GaussianBlur(radius)), dtype=np.float32)


def noise(seed, radius, w=W, h=H):
    """Soft noise in -1..1."""
    a = rng(seed).integers(0, 256, (h, w)).astype(np.float32)
    a = blur(a, radius) if radius else a
    a -= a.mean()
    return a / (np.abs(a).max() or 1)


def colour(shade, low, high):
    """`shade` (0..1, h x w) between two colours."""
    low, high = np.array(low, dtype=np.float32), np.array(high, dtype=np.float32)
    return low + (high - low) * np.clip(shade, 0, 1)[..., None]


def image(a):
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")


def wood(seed, low, high, planks=5):
    """Planks running down the page, each with its own grain."""
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    out = np.zeros((H, W), dtype=np.float32)
    pw = W / planks
    r = rng(seed)
    for k in range(planks):
        x0, x1 = int(round(k * pw)), int(round((k + 1) * pw))
        warp = noise(seed + 10 + k, 60)[:, x0:x1] * 26 + noise(seed + 30 + k, 14)[:, x0:x1] * 5
        rings = np.sin((x[:, x0:x1] + warp) * (0.22 + 0.05 * r.random()) + r.random() * 6)
        fine = noise(seed + 50 + k, 0)[:, x0:x1]
        fine = blur((fine + 1) * 127, 0.8) / 127 - 1
        streak = np.asarray(Image.fromarray(((noise(seed + 70 + k, 0)[:8, x0:x1] + 1) * 127).astype(np.uint8)).resize((x1 - x0, H), Image.BICUBIC), dtype=np.float32) / 127 - 1
        out[:, x0:x1] = 0.55 + 0.16 * rings + 0.10 * fine + 0.16 * streak + (r.random() - 0.5) * 0.14
        out[:, max(x0, 0):x0 + 2] -= 0.45  # (the gap between two planks)
    return image(colour(out, low, high))


def leather(seed, low, high):
    grain = noise(seed, 1.2) * 0.5 + noise(seed + 1, 6) * 0.3 + noise(seed + 2, 60) * 0.2
    im = image(colour(0.5 + 0.45 * grain, low, high))
    d = ImageDraw.Draw(im)
    edge = tuple(int(c * 0.72) for c in low)
    stitch = tuple(min(255, int(c * 1.12)) for c in high)
    d.rounded_rectangle([40, 40, W - 40, H - 40], radius=26, outline=edge, width=4)
    x = 70
    while x < W - 70:
        d.line([(x, 58), (x + 12, 58)], fill=stitch, width=3)
        d.line([(x, H - 58), (x + 12, H - 58)], fill=stitch, width=3)
        x += 22
    y = 70
    while y < H - 70:
        d.line([(58, y), (58, y + 12)], fill=stitch, width=3)
        d.line([(W - 58, y), (W - 58, y + 12)], fill=stitch, width=3)
        y += 22
    return im


def felt(seed, low, high):
    fibres = noise(seed, 0.7) * 0.6 + noise(seed + 1, 3) * 0.25 + noise(seed + 2, 80) * 0.15
    return image(colour(0.5 + 0.4 * fibres, low, high))


def mat(seed):
    """A cutting mat: pale green, a fine grid, a heavier line every fifth."""
    base = colour(0.5 + 0.25 * noise(seed, 2), (176, 206, 186), (196, 222, 204))
    im = image(base)
    d = ImageDraw.Draw(im)
    step = 30
    for k, x in enumerate(range(0, W + 1, step)):
        d.line([(x, 0), (x, H)], fill=(150, 186, 164) if k % 5 else (112, 156, 130), width=1 if k % 5 else 2)
    for k, y in enumerate(range(0, H + 1, step)):
        d.line([(0, y), (W, y)], fill=(150, 186, 164) if k % 5 else (112, 156, 130), width=1 if k % 5 else 2)
    return im


def linen(seed):
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    warp = np.sin(x * 2.1) * 0.5 + np.sin(y * 2.1) * 0.5
    threads_x = np.asarray(Image.fromarray(((noise(seed, 0)[:1, :] + 1) * 127).astype(np.uint8)).resize((W, H), Image.NEAREST), dtype=np.float32) / 127 - 1
    threads_y = np.asarray(Image.fromarray(((noise(seed + 1, 0)[:, :1] + 1) * 127).astype(np.uint8)).resize((W, H), Image.NEAREST), dtype=np.float32) / 127 - 1
    shade = 0.62 + 0.10 * warp + 0.10 * threads_x + 0.10 * threads_y + 0.06 * noise(seed + 2, 40)
    return image(colour(shade, (206, 196, 176), (244, 238, 224)))


def kraft(seed):
    shade = 0.55 + 0.20 * noise(seed, 1) + 0.18 * noise(seed + 1, 30)
    a = colour(shade, (176, 140, 98), (214, 182, 140))
    im = image(a)
    d = ImageDraw.Draw(im)
    r = rng(seed + 5)
    for _ in range(900):  # (the paper's fibres)
        x, y = r.integers(0, W), r.integers(0, H)
        length, tilt = r.integers(6, 26), r.random() * 3.14
        light = r.random() < 0.5
        d.line([(x, y), (x + length * np.cos(tilt), y + length * np.sin(tilt))], fill=(226, 200, 162) if light else (150, 116, 78), width=1)
    return im


def cork(seed):
    r = rng(seed)
    im = image(colour(0.5 + 0.3 * noise(seed, 3), (190, 150, 106), (216, 180, 136)))
    d = ImageDraw.Draw(im)
    for _ in range(5200):
        x, y, s = r.integers(0, W), r.integers(0, H), r.integers(1, 6)
        tone = r.random()
        fill = (146, 104, 66) if tone < 0.45 else ((228, 198, 156) if tone < 0.8 else (112, 78, 48))
        d.ellipse([x, y, x + s, y + s * (0.6 + r.random() * 0.8)], fill=fill)
    return im.filter(ImageFilter.GaussianBlur(0.6))


def marble(seed):
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    turb = noise(seed, 70) * 160 + noise(seed + 1, 22) * 50 + noise(seed + 2, 6) * 12
    veins = np.abs(np.sin((x * 0.6 + y * 0.9 + turb) / 70))
    veins = np.clip(1 - veins * 6, 0, 1) ** 2
    shade = 0.9 - 0.42 * veins + 0.06 * noise(seed + 3, 30)
    return image(colour(shade, (150, 152, 160), (246, 245, 242)))


def composition(seed):
    """A composition book's cover: black and white marbling, a label."""
    blobs = noise(seed, 5) + 0.5 * noise(seed + 1, 2)
    shade = (blobs > 0.02).astype(np.float32)
    shade = blur(shade * 255, 0.9) / 255
    im = image(colour(shade, (38, 38, 40), (238, 236, 230)))
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, 70, H], fill=(24, 24, 26))  # (its taped spine)
    d.rounded_rectangle([230, 250, W - 130, 560], radius=18, fill=(244, 242, 236), outline=(24, 24, 26), width=5)
    d.rounded_rectangle([246, 266, W - 146, 544], radius=10, outline=(24, 24, 26), width=2)
    for y in (400, 450, 500):
        d.line([(290, y), (W - 190, y)], fill=(120, 120, 124), width=2)
    return im


# (slug, name, tab tint, tab edge, [(name, how it's made)])
PACKS = [
    ("desk", "Desk", "#F3E3CF", "#B5722E", [
        ("Light oak", lambda: wood(11, (176, 134, 84), (232, 200, 152))),
        ("Walnut (dark)", lambda: wood(23, (74, 48, 30), (140, 98, 64), 6)),
        ("Leather blotter (dark)", lambda: leather(31, (86, 44, 36), (130, 72, 58))),
        ("Green felt", lambda: felt(41, (70, 128, 92), (112, 168, 128))),
        ("Cutting mat", lambda: mat(51)),
    ]),
    ("paper-cloth", "Paper and cloth", "#EFEAE0", "#8A7A5C", [
        ("Linen", lambda: linen(61)),
        ("Kraft paper", lambda: kraft(71)),
        ("Cork", lambda: cork(81)),
        ("Marble", lambda: marble(91)),
        ("Composition book (dark)", lambda: composition(101)),
    ]),
]


def jpeg(im):
    out = io.BytesIO()
    im.save(out, format="JPEG", quality=78, optimize=True)
    return out.getvalue()


def tile_png(im):
    out = io.BytesIO()
    side = min(im.size)
    small = im.crop((0, 0, side, side)).resize((200, 200), Image.LANCZOS)
    small.quantize(64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(out, format="PNG", optimize=True)
    return out.getvalue()


def file_id(data):
    return hashlib.sha256(data).hexdigest()[:16]


def read(out):
    try:
        with open(os.path.join(out, "index.json"), encoding="utf-8") as f:
            index = json.load(f)
    except (OSError, ValueError):
        return None, {}
    files = {}
    folder = os.path.join(out, "files")
    for name in os.listdir(folder) if os.path.isdir(folder) else []:
        with open(os.path.join(folder, name), "rb") as f:
            files[name] = f.read()
    return index, files


def build(old):
    files, packs = {}, []
    old_items = {}
    for p in (old[0] or {}).get("packs", []):
        for it in p["items"]:
            old_items[(p["slug"], it["name"])] = it
    for slug, name, tint, edge, papers in PACKS:
        items = []
        for title, make in papers:
            was = old_items.get((slug, title))
            if was and was["id"] + ".jpg" in old[1] and was.get("tile", "") + ".png" in old[1]:
                files[was["id"] + ".jpg"] = old[1][was["id"] + ".jpg"]
                files[was["tile"] + ".png"] = old[1][was["tile"] + ".png"]
                items.append(was)
                continue
            im = make()
            data, small = jpeg(im), tile_png(im)
            files[file_id(data) + ".jpg"] = data
            files[file_id(small) + ".png"] = small
            items.append({"id": file_id(data), "name": title, "type": "jpg", "w": W, "h": H, "tile": file_id(small)})
        packs.append({"slug": slug, "name": name, "tint": tint, "edge": edge, "items": items})
    return {"version": 1, "packs": packs}, files


def write(out, index, files):
    os.makedirs(os.path.join(out, "files"), exist_ok=True)
    for name in os.listdir(os.path.join(out, "files")):
        if name not in files:
            os.remove(os.path.join(out, "files", name))
    for name, data in files.items():
        with open(os.path.join(out, "files", name), "wb") as f:
            f.write(data)
    with open(os.path.join(out, "index.json"), "w", encoding="utf-8") as f:
        json.dump(index, f, indent=1, ensure_ascii=False)
        f.write("\n")


def main():
    old = (None, {}) if "--force" in sys.argv else read(OUTS[0])
    index, files = build(old)
    for out in OUTS:
        write(out, index, files)
    print("wallpapers:", ", ".join("%s %d" % (p["name"], len(p["items"])) for p in index["packs"]), "· %d kB" % (sum(len(v) for v in files.values()) // 1024))


if __name__ == "__main__":
    main()
