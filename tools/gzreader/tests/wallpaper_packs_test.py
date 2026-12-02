#!/usr/bin/env python3
"""GZreader's wallpaper packs as its site serves them (docs/wallpapers), for Kindles to download.

    python3 tools/gzreader/tests/wallpaper_packs_test.py

(They are made by tools/gzreader/make_wallpapers.py, which needs Pillow and numpy; this only reads what it wrote.)
"""
import hashlib
import json
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "docs", "wallpapers")
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL", what)


def jpeg_size(data):
    """A JPEG's (width, height) from its first frame header."""
    if data[:3] != b"\xff\xd8\xff":
        return None
    at = 2
    while at + 9 < len(data):
        if data[at] != 0xFF:
            return None
        kind = data[at + 1]
        size = struct.unpack(">H", data[at + 2:at + 4])[0]
        if 0xC0 <= kind <= 0xCF and kind not in (0xC4, 0xC8, 0xCC):
            height, width = struct.unpack(">HH", data[at + 5:at + 9])
            return width, height
        at += 2 + size
    return None


with open(os.path.join(OUT, "index.json")) as fh:
    index = json.load(fh)
files = {}
for name in sorted(os.listdir(os.path.join(OUT, "files"))):
    with open(os.path.join(OUT, "files", name), "rb") as fh:
        files[name] = fh.read()

check(index.get("version") == 1 and [(p["slug"], len(p["items"])) for p in index["packs"]] == [("desk", 5), ("paper-cloth", 5)],
      "the packs: Desk 5, Paper and cloth 5")
wrong = [n for n, d in files.items() if hashlib.sha256(d).hexdigest()[:16] != n.split(".")[0]]
check(not wrong, "every file is named by its SHA-256's first 16 hex digits, as a Kindle checks it (%s)" % " ".join(wrong))
ok, listed, big = True, set(), []
for pack in index["packs"]:
    ok = ok and re.fullmatch(r"[a-z0-9][a-z0-9-]*", pack["slug"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["tint"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["edge"])
    for item in pack["items"]:
        picture, tile = files.get(item["id"] + ".jpg"), files.get(item.get("tile", "") + ".png")
        ok = ok and item["type"] == "jpg" and item["name"] and picture and tile and jpeg_size(picture) == (900, 1200) == (item["w"], item["h"]) \
            and tile[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", tile[16:24]) == (200, 200)
        listed.update((item["id"] + ".jpg", item.get("tile", "") + ".png"))
        if picture and len(picture) > 300 * 1024:
            big.append(item["name"])
check(bool(ok), "each pack has a plain slug and its tab's colours; each wallpaper is a 900 x 1200 JPEG with a name and a 200 px tile")
check(listed == set(files), "the files are exactly the packs' wallpapers and tiles (%d files, %d listed)" % (len(files), len(listed)))
check(not big, "a wallpaper is under 300 kB (%s)" % ", ".join(big))
check(sum(len(d) for d in files.values()) < 1500 * 1024, "all the packs together are under 1.5 MB on the site")
for copy in ("hub/gzhub/wallpaper_packs",):
    folder = os.path.join(ROOT, copy)
    if os.path.isdir(folder):
        with open(os.path.join(folder, "index.json")) as fh:
            same = json.load(fh) == index and sorted(os.listdir(os.path.join(folder, "files"))) == sorted(files)
        check(same, "%s is the site's copy" % copy)

print("wallpaper packs: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
