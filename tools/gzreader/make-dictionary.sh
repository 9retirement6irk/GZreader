#!/usr/bin/env bash
# GZreader's English dictionary, a download of its own (no longer inside the
# packages, the owner 2026-12-01): Open English WordNet (CC BY 4.0) as
# StarDict, in gzreader-dictionary.zip:
#   oewn/oewn.ifo, oewn.idx, oewn.syn, oewn.dict.dz, README.txt
# Unzipped into KOReader's data/dict it's a dictionary like any other. It goes
# on the "updates" branch with dictionary.json (publish-updates.sh dictionary),
# where GZreader downloads it (gzreader_dictionary.lua) and the sync page brings
# it to Kindles without Wi-Fi; each release has it too, for copying by hand.
#
#   tools/gzreader/make-dictionary.sh --version   what a build would be called
#   tools/gzreader/make-dictionary.sh <out.zip>   build it (needs dictzip)
#
# The version: WordNet's edition and the converter's own hash, so it's built
# and published again only when one of them changes. The zip is the same
# bytes for the same version (its files' dates fixed).
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
EDITION=2025
OEWN_URL="https://github.com/globalwordnet/english-wordnet/releases/download/${EDITION}-edition/english-wordnet-${EDITION}.xml.gz"

version() {
    local h
    h=$(cat "$REPO/tools/gzreader/build-wordnet-stardict.py" "$REPO/tools/gzreader/make-dictionary.sh" | sha256sum | cut -c1-10)
    echo "oewn-${EDITION}-${h}"
}

if [ "${1:-}" = "--version" ]; then version; exit 0; fi
OUT=${1:?out.zip or --version}
command -v dictzip >/dev/null || { echo "make-dictionary: dictzip is needed (apt install dictzip)" >&2; exit 1; }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
OEWN_XML=${OEWN_XML:-"$REPO/tools/gzreader/cache/english-wordnet-${EDITION}.xml.gz"}
if [ ! -f "$OEWN_XML" ]; then
    mkdir -p "$(dirname "$OEWN_XML")"
    curl -fsSL -o "$OEWN_XML" "$OEWN_URL"
fi
mkdir -p "$W/oewn"
python3 -I "$REPO/tools/gzreader/build-wordnet-stardict.py" "$OEWN_XML" "$W/oewn"
touch -d @1767225600 "$W/oewn/oewn.dict" # (dictzip writes its date in: the same bytes each build)
dictzip "$W/oewn/oewn.dict"
cat > "$W/oewn/README.txt" <<TXT
Open English WordNet ${EDITION} (https://en-word.net,
https://github.com/globalwordnet/english-wordnet), licensed under
Creative Commons Attribution 4.0 (https://creativecommons.org/licenses/by/4.0/).
Converted to StarDict format (definitions, examples, synonyms and word forms)
for GZreader by tools/gzreader/build-wordnet-stardict.py.

To add it by hand: unzip this into KOReader's data/dict folder, so there is a
data/dict/oewn folder (on a Kindle: GZreader/app/data/dict/oewn).
TXT
mkdir -p "$(dirname "$OUT")"
python3 -I - "$W" "$OUT" <<'PY'
import os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
names = ["oewn.ifo", "oewn.idx", "oewn.syn", "oewn.dict.dz", "README.txt"]
with zipfile.ZipFile(out + ".part", "w") as z:
    for n in names:
        info = zipfile.ZipInfo("oewn/" + n, date_time=(2026, 1, 1, 0, 0, 0))
        info.external_attr = 0o644 << 16
        # (the .dz is compressed already; the rest squeezes)
        info.compress_type = zipfile.ZIP_STORED if n.endswith(".dz") else zipfile.ZIP_DEFLATED
        with open(os.path.join(src, "oewn", n), "rb") as fh:
            z.writestr(info, fh.read(), compresslevel=9)
os.replace(out + ".part", out)
PY
ls -l "$OUT" >&2
version
