#!/usr/bin/env python3
"""GZreader's shelf ornaments as packs its site serves (docs/ornaments) and a hub starts with
(hub/gzhub/ornament_packs): none of them in the plugin any more.

    python3 tools/gzreader/tests/ornament_packs_test.py

(Made by tools/gzreader/make_ornament_packs.py; this only reads what it wrote.)
"""
import hashlib
import json
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "docs", "ornaments")
HUB = os.path.join(ROOT, "hub", "gzhub", "ornament_packs")
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL", what)


def png(data):
    """(width, height, colour type) of a PNG, or None."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    w, h = struct.unpack(">II", data[16:24])
    return w, h, data[25]


with open(os.path.join(OUT, "index.json"), encoding="utf-8") as fh:
    index = json.load(fh)
files = {}
for name in os.listdir(os.path.join(OUT, "files")):
    with open(os.path.join(OUT, "files", name), "rb") as fh:
        files[name] = fh.read()

check(index.get("version") == 1 and [(p["slug"], len(p["items"])) for p in index["packs"]]
      == [("plants", 3), ("clocks-and-lights", 4), ("vases", 3), ("curios", 7), ("seasonal", 2)],
      "the packs: Plants, Clocks and lights, Vases and jugs, Curios, Seasonal (19 ornaments)")
curios = index["packs"][3]
check(curios["groups"] == ["Figures", "Seaside"] and all(item.get("group") in ("Figures", "Seaside") for item in curios["items"]),
      "Curios has two sub-packs: Figures and Seaside")
wrong = [n for n, d in files.items() if hashlib.sha256(d).hexdigest()[:16] + ".png" != n]
check(not wrong, "every file is named by its SHA-256's first 16 hex digits (%s)" % " ".join(wrong))
ok, listed, keys = True, set(), []
for pack in index["packs"]:
    ok = ok and re.fullmatch(r"[a-z0-9][a-z0-9-]*", pack["slug"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["tint"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["edge"])
    for item in pack["items"]:
        grey, colour = files.get(item["id"] + ".png"), files.get(item["tile"] + ".png")
        g, c = png(grey or b""), png(colour or b"")
        # (4: grey with transparency; 6: colour with transparency)
        ok = ok and item["type"] == "png" and g and c and g[2] == 4 and c[2] == 6 and g[:2] == c[:2] == (item["w"], item["h"]) \
            and max(g[:2]) <= 400 and len(colour) <= 200 * 1024 and (item.get("tall") is None or 0.2 <= item["tall"] <= 1)
        keys.append(item["key"])
        listed.update((item["id"] + ".png", item["tile"] + ".png"))
check(bool(ok), "each ornament: a grey PNG with transparency, its colour one (its tile) the same size, 400 px at most, its height of the shelf")
check(listed == set(files), "the files are exactly the ornaments and their colour pictures")
check(len(set(keys)) == 19 and all(re.fullmatch(r"ornament-photo-[a-z0-9-]+\.png", k) for k in keys),
      "each keeps the name it had in GZreader (what was ticked in Settings stays ticked)")
seasonal = {item["name"]: item.get("season") for pack in index["packs"] for item in pack["items"] if item.get("season")}
check(seasonal == {"Pumpkin": [9, 15, 11, 30], "Christmas tree": [11, 20, 1, 6]}, "the pumpkin and the Christmas tree keep their seasons")
same = sorted(os.listdir(os.path.join(HUB, "files"))) == sorted(files) and open(os.path.join(HUB, "index.json"), "rb").read() == open(os.path.join(OUT, "index.json"), "rb").read()
check(same and os.path.isfile(os.path.join(OUT, "CREDITS.md")) and os.path.isfile(os.path.join(HUB, "CREDITS.md")),
      "the hub's copy is the site's, credits beside them")
shelf = os.path.join(ROOT, "plugins", "gzreader.koplugin", "icons", "shelf")
left = [n for d in (shelf, os.path.join(shelf, "colour")) for n in os.listdir(d) if n.startswith("ornament")]
check(not left, "none in the plugin any more (%s)" % " ".join(left))
print("ornament packs: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
