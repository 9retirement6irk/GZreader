#!/usr/bin/env bash
# The English dictionary on the "updates" branch (gzreader-dictionary.zip and
# dictionary.json), built and published only when it isn't there at this
# version yet (WordNet's edition, the converter's hash: make-dictionary.sh).
# The release and test-build workflows both run it, so it's there whichever
# comes first after a change.
#   tools/gzreader/publish-dictionary.sh [out.zip]
# With out.zip, the zip is built there in any case (the release attaches it).
#   tools/gzreader/publish-dictionary.sh --site
# builds it into docs/dictionary (GZreader's site, beside the packs: where
# Kindles and hubs download it first) with its index.json, for a commit;
# dictionary_site_test.py fails until that's done after a change to the
# converter or WordNet's edition.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
V=$("$HERE/make-dictionary.sh" --version)
if [ "${1:-}" = "--site" ]; then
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
    exit 0
fi
OUT=${1:-}
REPO_NAME=${GITHUB_REPOSITORY:-9retirement6irk/GZreader}
have=$(curl -fsSL "https://raw.githubusercontent.com/$REPO_NAME/updates/dictionary.json" 2>/dev/null || true)
if printf '%s' "$have" | grep -qF "\"version\":\"$V\""; then
    echo "dictionary: $V is on the updates branch already"
    if [ -n "$OUT" ]; then "$HERE/make-dictionary.sh" "$OUT" >/dev/null; fi
    exit 0
fi
ZIP=${OUT:-$(mktemp -d)/gzreader-dictionary.zip}
"$HERE/make-dictionary.sh" "$ZIP" >/dev/null
"$HERE/publish-updates.sh" dictionary "$ZIP" "$V"
