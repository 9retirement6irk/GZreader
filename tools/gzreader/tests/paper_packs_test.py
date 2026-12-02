#!/usr/bin/env python3
"""GZreader's paper packs as its site serves them (docs/papers), for Kindles to download.

    python3 tools/gzreader/tests/paper_packs_test.py

(The pages are made by tools/gzreader/make_paper_packs.py, which needs Pillow;
this only reads what it wrote.)
"""
import hashlib
import json
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "docs", "papers")
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL", what)


def png_size(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return struct.unpack(">II", data[16:24])


with open(os.path.join(OUT, "index.json")) as fh:
    index = json.load(fh)
files = {}
for name in sorted(os.listdir(os.path.join(OUT, "files"))):
    with open(os.path.join(OUT, "files", name), "rb") as fh:
        files[name] = fh.read()

check(index.get("version") == 1 and [(p["slug"], len(p["items"])) for p in index["packs"]]
      == [("music", 7), ("games", 6)],
      "the packs: Music 7 (GZreader's own music page first), Games 6 (Hangman first); Work and School are gone")
check(index["packs"][0]["items"][0].get("type") == "builtin" and index["packs"][0]["items"][0].get("ref") == "music"
      and index["packs"][1]["items"][0]["name"] == "Hangman",
      "Music starts with GZreader's own music page (a Kindle draws it; only its tile is here); Games with Hangman")
wrong = [n for n, d in files.items() if hashlib.sha256(d).hexdigest()[:16] + ".png" != n]
check(not wrong, "every file is named by its SHA-256's first 16 hex digits, as a Kindle checks it (%s)" % " ".join(wrong))
ok, listed, big = True, set(), []
for pack in index["packs"]:
    ok = ok and re.fullmatch(r"[a-z0-9][a-z0-9-]*", pack["slug"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["tint"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["edge"])
    for item in pack["items"]:
        page, tile = files.get(item["id"] + ".png"), files.get(item.get("tile", "") + ".png")
        if item["type"] == "builtin":
            ok = ok and item["name"] and item.get("ref") and tile and png_size(tile) == (200, 200)
            listed.add(item.get("tile", "") + ".png")
            continue
        ok = ok and item["type"] == "png" and item["name"] and page and tile and png_size(page) == (1113, 1440) == (item["w"], item["h"]) \
            and png_size(tile) == (200, 200)
        listed.update((item["id"] + ".png", item.get("tile", "") + ".png"))
        if page and len(page) > 120 * 1024:
            big.append(item["name"])
check(bool(ok), "each pack has a plain slug and its tab's colours; each page is a letter page (1113 x 1440) with a name and a 200 px tile")
check(listed == set(files), "the files are exactly the packs' pages and tiles (%d files, %d listed)" % (len(files), len(listed)))
check(not big, "a page is small (it goes into every drawing page drawn on it): under 120 kB (%s)" % ", ".join(big))
ids = [item["id"] for pack in index["packs"] for item in pack["items"]]
check(len(set(ids)) == len(ids), "no page twice")
names = [item["name"] for pack in index["packs"] for item in pack["items"] if item["type"] != "builtin"]
plugin_papers = open(os.path.join(ROOT, "plugins", "gzreader.koplugin", "gzreader_notepaper.lua"), encoding="utf-8").read()
check(not [n for n in names if '_("%s")' % n in plugin_papers], "no pack's own page has the name of a paper that comes with GZreader (GZreader's own pages in a pack are those papers)")
check(sum(len(d) for d in files.values()) < 600 * 1024, "all the packs together are under 600 kB on the site")

print("paper packs: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
