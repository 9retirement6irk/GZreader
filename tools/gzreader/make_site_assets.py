#!/usr/bin/env python3
"""Downloads of their own on GZreader's site, beside the sticker, paper,
ornament and wallpaper packs and the dictionary: files that aren't in
GZreader's packages, so updates are smaller (the owner, 2026-12-04). A device
downloads one when it first needs it (gzreader_assets.lua):

  docs/games/   gzreader-game-words.zip    Word Tiles' word list and the
                                           game board's dictionary themes
                                           (plugins/gzreader.koplugin/data/games)
  docs/fonts/   gzreader-colour-emoji.zip  OpenMoji's colour font, for colour
                                           screens only (plugins/gzreader.koplugin/fonts)

Each folder has index.json: { version, size, sha256, file }. The version is
the files' SHA-256, so it only changes when they do (the zip's own bytes can
differ between machines' zlib; --check looks at what's in it).

    python3 tools/gzreader/make_site_assets.py           # (re)build them into docs/
    python3 tools/gzreader/make_site_assets.py --check   # are docs/ up to date? (the test suite)
"""
import hashlib
import io
import json
import os
import sys
import zipfile

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PLUGIN = os.path.join(REPO, "plugins", "gzreader.koplugin")

ASSETS = [
    {"id": "game-words", "folder": "games", "file": "gzreader-game-words.zip",
     "from": os.path.join(PLUGIN, "data", "games"),
     "names": ["NOTICE.md", "dictionary_easy_en.txt", "dictionary_hard_en.txt", "words_en.txt"]},
    {"id": "colour-emoji", "folder": "fonts", "file": "gzreader-colour-emoji.zip",
     "from": os.path.join(PLUGIN, "fonts"),
     "names": ["OpenMoji-color-glyf_colr_0.ttf"]},
]


def build(asset):
    """The zip's bytes and its index.json (as a dict)."""
    files = {}
    for name in asset["names"]:
        with open(os.path.join(asset["from"], name), "rb") as f:
            files[name] = f.read()
    h = hashlib.sha256()
    for name in sorted(files):
        h.update(name.encode() + b"\0" + hashlib.sha256(files[name]).digest())
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        for name in sorted(files):
            info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, files[name], compresslevel=9)
    data = buf.getvalue()
    index = {"version": "%s-%s" % (asset["id"], h.hexdigest()[:10]), "size": len(data),
             "sha256": hashlib.sha256(data).hexdigest(), "file": asset["file"]}
    return data, index


def index_text(index):
    return json.dumps(index, separators=(",", ":")) + "\n"


def main():
    check = "--check" in sys.argv[1:]
    stale = []
    for asset in ASSETS:
        data, index = build(asset)
        here = os.path.join(REPO, "docs", asset["folder"])
        zpath, ipath = os.path.join(here, asset["file"]), os.path.join(here, "index.json")
        if check:
            # (zlib differs between machines, so the zip's bytes may too: what's
            # checked is that it holds these files exactly, and that its list
            # names it by its own size and SHA-256 at this version)
            try:
                have = open(zpath, "rb").read()
                with zipfile.ZipFile(io.BytesIO(have)) as z:
                    inside = {n: z.read(n) for n in z.namelist()}
                listed = json.load(open(ipath))
                want = {n: open(os.path.join(asset["from"], n), "rb").read() for n in asset["names"]}
                same = (inside == want and listed == {"version": index["version"], "size": len(have),
                        "sha256": hashlib.sha256(have).hexdigest(), "file": asset["file"]})
            except (OSError, ValueError, zipfile.BadZipFile):
                same = False
            if not same:
                stale.append(asset["folder"])
            continue
        os.makedirs(here, exist_ok=True)
        with open(zpath, "wb") as f:
            f.write(data)
        with open(ipath, "w") as f:
            f.write(index_text(index))
        print("%s: %s, %d bytes -> docs/%s" % (asset["id"], index["version"], len(data), asset["folder"]))
    if check:
        if stale:
            print("out of date: docs/%s (run python3 tools/gzreader/make_site_assets.py)" % ", docs/".join(stale))
            sys.exit(1)
        print("docs/games and docs/fonts are up to date")


if __name__ == "__main__":
    main()
