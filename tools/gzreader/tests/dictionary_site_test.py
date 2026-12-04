#!/usr/bin/env python3
"""GZreader's English dictionary on its site (docs/dictionary, beside the packs): the list names the zip that's there
(its size and SHA-256), and it's the version tools/gzreader/make-dictionary.sh would build now. When the converter or
WordNet's edition changes, refresh it with tools/gzreader/publish-dictionary.sh --site."""
import hashlib
import json
import os
import re
import subprocess
import sys
import zipfile

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
HERE = os.path.join(REPO, "docs", "dictionary")
failed = 0


def check(ok, what):
    global failed
    print(("  ok   " if ok else "  FAIL ") + what)
    if not ok:
        failed += 1


with open(os.path.join(HERE, "index.json")) as f:
    info = json.load(f)
with open(os.path.join(HERE, "gzreader-dictionary.zip"), "rb") as f:
    data = f.read()
check(sorted(info) == ["file", "sha256", "size", "version"] and info["file"] == "gzreader-dictionary.zip",
      "index.json: version, size, sha256 and the zip's name, nothing else")
check(info["size"] == len(data) and info["sha256"] == hashlib.sha256(data).hexdigest(), "…its size and SHA-256 are the zip's")
want = subprocess.run(["bash", os.path.join(REPO, "tools", "gzreader", "make-dictionary.sh"), "--version"], capture_output=True, text=True).stdout.strip()
check(re.fullmatch(r"oewn-\d{4}-[0-9a-f]{10}", want or "") and info["version"] == want,
      "…the version make-dictionary.sh builds now (%s; the site has %s): else run publish-dictionary.sh --site" % (want, info["version"]))
with zipfile.ZipFile(os.path.join(HERE, "gzreader-dictionary.zip")) as z:
    names = sorted(z.namelist())
check(names == ["oewn/README.txt", "oewn/oewn.dict.dz", "oewn/oewn.idx", "oewn/oewn.ifo", "oewn/oewn.syn"],
      "the zip holds the dictionary's own five files only")
check(sorted(os.listdir(HERE)) == ["gzreader-dictionary.zip", "index.json"], "docs/dictionary holds those two files only")
print("%d passed, %d failed" % (5 - failed, failed))
sys.exit(1 if failed else 0)
