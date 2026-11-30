#!/bin/bash
# A tour with a real hub (bingo_hub.lua, or mancala_hub.lua): starts hub/gzhub
# on 127.0.0.1:18377 with a fresh data folder, makes the owner (will) and
# Maya, a join code for each, runs the tour and stops the hub.
#   tools/gzreader/emulator/bingo_hub.sh <tree>/koreader <out> [model] [tour]
set -u
TREE=${1:?tree (make-tree.sh)}
OUT=${2:?out dir}
MODEL=${3:-pw3}
TOUR=${4:-bingo_hub}
CHECKS="$OUT/$(echo "$TOUR" | tr _ -)-checks.txt"
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
PORT=18377
HUB=http://127.0.0.1:$PORT
mkdir -p "$OUT"
DATA=$(mktemp -d); JAR=$(mktemp)
(cd "$REPO/hub" && HUB_DATA="$DATA" HUB_HOST=127.0.0.1 HUB_PORT=$PORT PYTHONDONTWRITEBYTECODE=1 exec python3 -m gzhub > "$OUT/hub.log" 2>&1) &
HUB_PID=$!
trap 'kill $HUB_PID 2>/dev/null; rm -rf "$DATA" "$JAR"' EXIT
for _i in $(seq 50); do [ "$(curl -s -o /dev/null -w '%{http_code}' $HUB/healthz)" = 200 ] && break; sleep 0.2; done
portal() { curl -s -b "$JAR" -c "$JAR" "$@"; }
csrf() { portal $HUB/ | sed -n 's/.*name="csrf" value="\([^"]*\)".*/\1/p' | head -1; }
portal -o /dev/null --data-urlencode username=will --data-urlencode 'password=a long password' --data-urlencode 'password2=a long password' $HUB/setup
portal -o /dev/null --data-urlencode "csrf=$(csrf)" --data-urlencode username=maya --data-urlencode display_name=Maya $HUB/people/add
MAYA=$(portal $HUB/people | grep -o 'name="person" value="[0-9]*"' | head -1 | grep -o '[0-9]*')
[ -n "$MAYA" ] || MAYA=$(python3 - "$DATA" <<'EOF'
import sqlite3, sys, os
db = sqlite3.connect(os.path.join(sys.argv[1], "hub.sqlite3")) if os.path.exists(os.path.join(sys.argv[1], "hub.sqlite3")) else None
if db is None:
    import glob
    db = sqlite3.connect(glob.glob(os.path.join(sys.argv[1], "*.sqlite*"))[0])
print(db.execute("SELECT id FROM users WHERE username = 'maya'").fetchone()[0])
EOF
)
code() { portal --data-urlencode "csrf=$(csrf)" ${1:+--data-urlencode "person=$1"} $HUB/devices/add | sed -n 's/.*class="code">\([A-Z0-9-]*\)<.*/\1/p' | head -1; }
ME=$(code); MAYA_CODE=$(code "$MAYA")
echo "hub $HUB · codes $ME / $MAYA_CODE (maya $MAYA)"
GZ_HUB=$HUB GZ_HUB_CODE_ME=$ME GZ_HUB_CODE_MAYA=$MAYA_CODE GZ_EMU_TREE="$TREE" GZ_EMU_MODEL=$MODEL EMU_TIMEOUT=600 \
    bash "$HERE/run.sh" "$HERE/$TOUR.lua" "$OUT" > "$OUT/tour.txt" 2>&1
cat "$CHECKS" 2>/dev/null || { echo "no checks: see $OUT/tour.txt"; exit 1; }
! grep -q FAIL "$CHECKS"
