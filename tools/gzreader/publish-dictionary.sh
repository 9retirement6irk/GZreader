#!/usr/bin/env bash
# The English dictionary on the "updates" branch (gzreader-dictionary.zip and
# dictionary.json), built and published only when it isn't there at this
# version yet (WordNet's edition, the converter's hash: make-dictionary.sh).
# The release and test-build workflows both run it, so it's there whichever
# comes first after a change.
#   tools/gzreader/publish-dictionary.sh [out.zip]
# With out.zip, the zip is built there in any case (the release attaches it).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
V=$("$HERE/make-dictionary.sh" --version)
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
