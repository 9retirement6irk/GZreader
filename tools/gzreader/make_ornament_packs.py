#!/usr/bin/env python3
"""GZreader's shelf ornaments as packs to download (the owner, 2026-12-01: not
in the package, opt in, in categories, managed by a hub as stickers are).

    python3 tools/gzreader/make_ornament_packs.py <folder of the pictures>

The folder holds each ornament as it was in the plugin: ornament-photo-<x>.png
(greys, with transparency) and colour/ornament-photo-<x>.png (its colour
picture, for colour screens). Writes docs/ornaments (GZreader's site) and
hub/gzhub/ornament_packs (a hub's first packs), the same files:

    index.json  { version, packs: [ { slug, name, tint, edge, groups?, items: [
                  { id, name, type: "png", w, h, tile, tall?, season?, when?, key, group? } ] } ] }
    files/<id>.png

`id` and `tile` are the first 16 hex digits of the file's SHA-256 (a Kindle
keeps a file only when that matches). An ornament's `tile` is its colour
picture: a colour Kindle shows it, the others the grey one. `key` is the file
name GZreader knew it by, so an ornament ticked or unticked in Settings stays
so. The pictures are Poly Haven's CC0 renders and the owner's own photos
(tools/gzreader/ornament_credits.md, written beside them as CREDITS.md).
Run without the plugin's pictures (they're no longer there), it reads them
from docs/ornaments: change the packs here and run it again.
"""
import hashlib
import json
import os
import shutil
import struct
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = [os.path.join(ROOT, "docs", "ornaments"), os.path.join(ROOT, "hub", "gzhub", "ornament_packs")]

# (slug, name, tint, edge, groups, [ (file stem, name, tall, season, when, group) ])
PACKS = [
    ("plants", "Plants", "#E4F2E2", "#3E8E41", [], [
        ("potted-plant-01", "Potted plant", None, None, None, None),
        ("potted-plant-02", "Leafy plant in a clay pot", 0.85, None, None, None),
        ("potted-plant-04", "Succulent", 0.62, None, None, None),
    ]),
    ("clocks-and-lights", "Clocks and lights", "#FBEFD9", "#B7791F", [], [
        ("alarm-clock-01", "Alarm clock", 0.55, None, None, None),
        ("mantel-clock-01", "Mantel clock", 0.5, None, None, None),
        ("lantern-01", "Storm lantern", 0.9, None, None, None),
        ("wooden-candlestick", "Candlestick", 0.72, None, None, None),
    ]),
    ("vases", "Vases and jugs", "#E3ECF8", "#2E6BD6", [], [
        ("antique-ceramic-vase-01", "Blue and white vase", 0.72, None, None, None),
        ("brass-vase-01", "Brass vase", 0.78, None, None, None),
        ("jug-01", "Flowered jug", 0.55, None, None, None),
    ]),
    ("curios", "Curios", "#F1E6F6", "#7A4BD6", ["Figures", "Seaside"], [
        ("concrete-cat-statue", "Stone cat", 0.7, None, None, "Figures"),
        ("tabby-cat", "Tabby cat", 0.7, None, None, "Figures"),
        ("marble-bust-01", "Marble bust", 0.78, None, None, "Figures"),
        ("horse-statue-01", "Porcelain horse", 0.82, None, None, "Figures"),
        ("dutch-ship-medium", "Model ship", 0.9, None, None, "Seaside"),
        ("vintage-binocular", "Binoculars", 0.45, None, None, "Seaside"),
        ("lambis-shell", "Seashell", 0.36, None, None, "Seaside"),
    ]),
    ("seasonal", "Seasonal", "#FCE6DC", "#C2410C", [], [
        ("pumpkin", "Pumpkin", 0.42, [9, 15, 11, 30], "mid-September to November", None),
        ("christmas-tree", "Christmas tree", 0.95, [11, 20, 1, 6], "20 November to 6 January", None),
    ]),
]


def file_id(data):
    return hashlib.sha256(data).hexdigest()[:16]


def png_size(data):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    return struct.unpack(">II", data[16:24])


def pictures(src):
    """(grey, colour) of an ornament by its key: from `src` (the pictures as they were in the plugin) when they're there,
    else from the packs as they are now (docs/ornaments): what this made before."""
    known = {}
    index_path = os.path.join(OUT[0], "index.json")
    if os.path.isfile(index_path):
        with open(index_path, encoding="utf-8") as handle:
            for pack in json.load(handle)["packs"]:
                for item in pack["items"]:
                    known[item["key"]] = (os.path.join(OUT[0], "files", item["id"] + ".png"), os.path.join(OUT[0], "files", item["tile"] + ".png"))

    def get(key):
        grey, colour = os.path.join(src, key), os.path.join(src, "colour", key)
        if not os.path.isfile(grey):
            grey, colour = known[key]
        with open(grey, "rb") as a, open(colour, "rb") as b:
            return a.read(), b.read()
    return get


def main(src):
    files, index = {}, {"version": 1, "packs": []}
    get = pictures(src)
    for slug, name, tint, edge, groups, items in PACKS:
        pack = {"slug": slug, "name": name, "tint": tint, "edge": edge, "items": []}
        if groups:
            pack["groups"] = groups
        for stem, label, tall, season, when, group in items:
            key = "ornament-photo-%s.png" % stem
            grey, colour = get(key)
            w, h = png_size(grey)
            item = {"id": file_id(grey), "name": label, "type": "png", "w": w, "h": h, "tile": file_id(colour), "key": key}
            if tall:
                item["tall"] = tall
            if season:
                item["season"], item["when"] = season, when
            if group:
                item["group"] = group
            files[item["id"]], files[item["tile"]] = grey, colour
            pack["items"].append(item)
        index["packs"].append(pack)
    with open(os.path.join(ROOT, "tools", "gzreader", "ornament_credits.md"), encoding="utf-8") as handle:
        credits = handle.read()
    for out in OUT:
        shutil.rmtree(out, ignore_errors=True)
        os.makedirs(os.path.join(out, "files"))
        with open(os.path.join(out, "index.json"), "w", encoding="utf-8") as handle:
            json.dump(index, handle, ensure_ascii=False, indent=1)
            handle.write("\n")
        with open(os.path.join(out, "CREDITS.md"), "w", encoding="utf-8") as handle:
            handle.write(credits)
        for fid, data in files.items():
            with open(os.path.join(out, "files", fid + ".png"), "wb") as handle:
                handle.write(data)
    n = sum(len(p["items"]) for p in index["packs"])
    print("%d packs, %d ornaments, %d files (%d kB)" % (len(index["packs"]), n, len(files), sum(len(d) for d in files.values()) // 1024))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "plugins", "gzreader.koplugin", "icons", "shelf"))
