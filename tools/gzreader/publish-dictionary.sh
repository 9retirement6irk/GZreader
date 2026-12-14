#!/usr/bin/env bash
# The English dictionary on GZreader's site, beside the paper and sticker
# packs (the owner, 2026-12-04: served from docs like them, not with releases
# or on the "updates" branch):
#   tools/gzreader/publish-dictionary.sh [--site]
# builds gzreader-dictionary.zip into docs/dictionary with its index.json
# (version, size, SHA-256), for a commit. Kindles, hubs and the sync page
# download it from there. dictionary_site_test.py fails until that's done
# after a change to the converter or WordNet's edition.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
V=$("$HERE/make-dictionary.sh" --version)
case "${1:---site}" in --site) ;; *) echo "usage: $0 [--site]" >&2; exit 1 ;; esac
{
    SITE="$HERE/../../docs/dictionary"
    mkdir -p "$SITE"
    "$HERE/make-dictionary.sh" "$SITE/gzreader-dictionary.zip" >/dev/null
    python3 -I - "$SITE" "$V" <<'PY'
import hashlib, json, os, sys
site, version = sys.argv[1], sys.argv[2]
data = open(os.path.join(site, "gzreader-dictionary.zip"), "rb").read()
with open(os.path.join(site, "index.json"), "w") as f:
    f.write(json.dumps({"version": version, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                        "file": "gzreader-dictionary.zip"}, separators=(",", ":")) + "\n")
PY
    echo "dictionary: $V in docs/dictionary"
}
