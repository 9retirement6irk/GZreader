#!/usr/bin/env python3
"""GZreader's sticker packs as its site serves them (docs/stickers), for Kindles to download.

    python3 tools/gzreader/tests/sticker_packs_test.py
"""
import hashlib
import importlib.util
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL", what)


spec = importlib.util.spec_from_file_location("make_stickers", os.path.join(ROOT, "tools", "gzreader", "make_stickers.py"))
make = importlib.util.module_from_spec(spec)
spec.loader.exec_module(make)
index, files = make.build()

for out in make.OUTS:
    where = os.path.relpath(out, ROOT)
    with open(os.path.join(out, "index.json")) as fh:
        on_disk = json.load(fh)
    check(on_disk == index, "%s/index.json is what make_stickers.py makes (run it again after changing a sticker)" % where)
    names = sorted(os.listdir(os.path.join(out, "files")))
    check(names == sorted(files), "%s/files holds exactly the packs' pictures (%d, %d listed)" % (where, len(names), len(files)))
    wrong = []
    for name in names:
        with open(os.path.join(out, "files", name), "rb") as fh:
            data = fh.read()
        if hashlib.sha256(data).hexdigest()[:16] != name.split(".")[0] or files.get(name, "").encode() != data:
            wrong.append(name)
    check(not wrong, "%s: every picture is named by its SHA-256's first 16 hex digits, as a Kindle checks it (%s)" % (where, " ".join(wrong)))

check([(p["slug"], len(p["items"])) for p in index["packs"]] == [("whimsy", 21), ("neon-dream", 15), ("planner", 17)],
      "the packs: Whimsy 21, Neon dream 15, Planner 17")
ok = True
for pack in index["packs"]:
    ok = ok and re.fullmatch(r"[a-z0-9][a-z0-9-]*", pack["slug"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["tint"]) and re.fullmatch(r"#[0-9A-F]{6}", pack["edge"])
    for item in pack["items"]:
        ok = ok and re.fullmatch(r"[0-9a-f]{16}", item["id"]) and item["type"] == "svg" and item["w"] == 72 and item["h"] == 72 and item["name"]
check(bool(ok), "each pack has a plain slug and its tab's colours; each sticker an id, a name and its size")
ids = [item["id"] for pack in index["packs"] for item in pack["items"]]
check(len(set(ids)) == len(ids), "no sticker twice")
check(not os.path.exists(os.path.join(ROOT, "plugins", "gzreader.koplugin", "stickers")), "no pack ships inside GZreader's plugin")

print("sticker packs: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
