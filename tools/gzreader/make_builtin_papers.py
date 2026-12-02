#!/usr/bin/env python3
"""GZreader's own papers as the device hub's default paper packs: Paper,
Planners, Health and Money, each tab's groups as the pack's sub-packs.

These pages come with GZreader: a Kindle draws them itself (a planner page
the first time it's used, for this month or year). A hub only arranges them:
it can rename them, reorder them, move them to other packs or sub-packs, or
leave some out. So a pack here holds no pictures for a Kindle to download,
only which of GZreader's pages it has (`ref`, the page's id on the Kindle)
and a small picture of each for the hub's Papers page.

    GZ_EMU_TREE=<tree>/koreader tools/gzreader/emulator/run.sh tools/gzreader/emulator/export_builtin_papers.lua /tmp/bp
    python3 tools/gzreader/make_builtin_papers.py /tmp/bp

writes hub/gzhub/builtin_papers/index.json and its tiles/<id>.png (<id>: the
first 16 hex digits of the tile's SHA-256). Run again when GZreader's own
papers change (a test compares the list with Notepaper.TABS).
"""
import hashlib
import io
import json
import os
import sys

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "hub", "gzhub", "builtin_papers")
TILE = (200, 260)
# (each tab's slug at the hub, and its colours where GZreader's tab has none)
SLUGS = {"paper": "gzreader-paper", "plan": "gzreader-planners", "health": "gzreader-health", "money": "gzreader-money"}
PAPER_COLOURS = ("#F3F1EA", "#6B6B6B")


def hexcolour(rgb):
    return "#%02X%02X%02X" % tuple(rgb) if rgb else None


def file_id(data):
    return hashlib.sha256(data).hexdigest()[:16]


def tile_of(path):
    """A small picture of the whole page, white behind it."""
    with Image.open(path) as im:
        im = im.convert("RGBA")
        page = Image.new("RGB", im.size, (255, 255, 255))
        page.paste(im, mask=im.split()[3])
        page.thumbnail(TILE, Image.LANCZOS)
        out = io.BytesIO()
        page.quantize(colors=48).save(out, "PNG", optimize=True)
        return out.getvalue()


def blank_tile():
    page = Image.new("RGB", (TILE[0], round(TILE[0] * 1440 / 1113)), (255, 255, 255))
    out = io.BytesIO()
    page.convert("P").save(out, "PNG", optimize=True)
    return out.getvalue()


def main(source):
    with open(os.path.join(source, "builtin.json"), encoding="utf-8") as handle:
        exported = json.load(handle)
    os.makedirs(os.path.join(OUT, "tiles"), exist_ok=True)
    tiles = {}
    packs = []
    for tab in exported["tabs"]:
        tint, edge = hexcolour(tab.get("tint")), hexcolour(tab.get("edge"))
        if not (tint and edge):
            tint, edge = PAPER_COLOURS
        pack = {"slug": SLUGS[tab["id"]], "tab": tab["id"], "name": tab["label"], "tint": tint, "edge": edge, "groups": [], "items": []}
        for group in tab["groups"]:
            pack["groups"].append(group["label"])
            for item in group["items"]:
                data = tile_of(os.path.join(source, item["file"])) if item.get("file") else blank_tile()
                tiles[file_id(data)] = data
                entry = {"ref": item["ref"], "name": item["label"], "group": group["label"], "tile": file_id(data)}
                if item.get("book"):
                    entry["book"] = True  # (a planner book: a note of many linked pages, for a new drawing only)
                pack["items"].append(entry)
        packs.append(pack)
    for name in os.listdir(os.path.join(OUT, "tiles")):
        if name[:-4] not in tiles:
            os.remove(os.path.join(OUT, "tiles", name))
    for name, data in tiles.items():
        with open(os.path.join(OUT, "tiles", name + ".png"), "wb") as handle:
            handle.write(data)
    with open(os.path.join(OUT, "index.json"), "w", encoding="utf-8") as handle:
        json.dump({"version": 1, "packs": packs}, handle, indent=1, ensure_ascii=False)
        handle.write("\n")
    total = sum(len(d) for d in tiles.values())
    print("%d packs, %d pages, %d tiles (%d kB)" % (len(packs), sum(len(p["items"]) for p in packs), len(tiles), total // 1024))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/tmp/bp")
