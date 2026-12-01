#!/bin/bash
# The feature video: starts the demo servers and a hub, runs feature_video.lua
# on a Kindle Scribe Colorsoft with GZ_EMU_VIDEO=1, and stops them. Then
# make_video.py makes the MP4 (see the end).
#   tools/gzreader/emulator/feature_video.sh <tree>/koreader <library dir> <out> [chapters]
# <library dir>: from demo/make_library.py; [chapters]: e.g. "paper,games" (all by default).
# Ports: 18196 BookOrbit, 18090 Plex, 18091 Memos, 18095 Home Assistant,
# 18097 Mealie, 18098 CalDAV, 18377 the hub. Don't run beside tests/run.sh.
set -u
TREE=${1:?tree (make-tree.sh)}
LIB=${2:?demo library (demo/make_library.py)}
OUT=${3:?out dir}
ONLY=${4:-}
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
TESTS="$REPO/tools/gzreader/tests"
LIB=$(cd "$LIB" && pwd)
rm -rf "$OUT" && mkdir -p "$OUT"
# the library's covers in colour (a colour screen's video)
python3 -I "$HERE/demo/colour_covers.py" "$LIB" "$OUT/lib" > /dev/null && LIB="$OUT/lib"
PIDS=()
stop() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done; wait 2>/dev/null; }
trap stop EXIT
python3 -I "$HERE/demo/demo_bookorbit.py" "$TESTS/mock_bookorbit.py" "$LIB" 18196 > "$OUT/bookorbit.log" 2>&1 & PIDS+=($!)
python3 -I "$HERE/demo/demo_plex.py" "$TESTS/mock_plex.py" "$LIB" 18090 > "$OUT/plex.log" 2>&1 & PIDS+=($!)
python3 -I "$HERE/demo/mock_memos.py" 18091 --sample --journal > "$OUT/memos.log" 2>&1 & PIDS+=($!)
python3 -I "$HERE/demo/mock_homeassistant.py" 18095 > "$OUT/ha.log" 2>&1 & PIDS+=($!)
python3 -I "$HERE/demo/mock_mealie.py" 18097 > "$OUT/mealie.log" 2>&1 & PIDS+=($!)
python3 -I "$HERE/demo/demo_caldav.py" 18098 "$OUT/caldav" > "$OUT/caldav.log" 2>&1 & PIDS+=($!)

# the sample paper's pictures: the shelf's colour ornaments on a soft background, and book covers
PICS="$OUT/pictures"; mkdir -p "$PICS"
python3 - "$REPO/plugins/gzreader.koplugin/icons/shelf/colour" "$LIB" "$PICS" <<'EOF2'
import sys, os
from PIL import Image
src, lib, out = sys.argv[1:4]
ORN = {"ship": ("ornament-photo-dutch-ship-medium", (150, 190, 220), (235, 240, 245)),
       "pumpkin": ("ornament-photo-pumpkin", (225, 170, 110), (250, 235, 215)),
       "binocular": ("ornament-photo-vintage-binocular", (40, 55, 95), (120, 140, 180)),
       "plant4": ("ornament-photo-potted-plant-04", (150, 175, 140), (235, 240, 230)),
       "plant1": ("ornament-photo-potted-plant-01", (235, 205, 120), (250, 245, 225)),
       "plant2": ("ornament-photo-potted-plant-02", (140, 185, 150), (235, 245, 235)),
       "clock": ("ornament-photo-mantel-clock-01", (175, 150, 125), (240, 232, 220)),
       "lantern": ("ornament-photo-lantern-01", (60, 70, 90), (150, 160, 175)),
       "cat": ("ornament-photo-tabby-cat", (200, 180, 160), (245, 238, 230)),
       "jug": ("ornament-photo-jug-01", (190, 160, 130), (245, 236, 225))}
W, H = 900, 600
for name, (file, top, bottom) in ORN.items():
    im = Image.new("RGB", (W, H))
    for y in range(H):
        t = y / (H - 1)
        im.paste(tuple(int(top[k] + (bottom[k] - top[k]) * t) for k in range(3)), (0, y, W, y + 1))
    o = Image.open(os.path.join(src, file + ".png")).convert("RGBA")
    sc = (H * 0.8) / o.height
    o = o.resize((int(o.width * sc), int(o.height * sc)), Image.LANCZOS)
    im.paste(o, ((W - o.width) // 2, H - o.height - 30), o)
    im.save(os.path.join(out, name + ".jpg"), quality=88)
for n in (2, 4, 6):
    c = Image.open(os.path.join(lib, "%d.jpg" % n)).convert("RGB")
    c.save(os.path.join(out, "cover%d.jpg" % n), quality=88)
EOF2

# the hub: Will (the owner) and Maya, a join code for each
PORT=18377
HUB=http://127.0.0.1:$PORT
DATA=$(mktemp -d); JAR=$(mktemp)
(cd "$REPO/hub" && HUB_DATA="$DATA" HUB_HOST=127.0.0.1 HUB_PORT=$PORT PYTHONDONTWRITEBYTECODE=1 exec python3 -m gzhub > "$OUT/hub.log" 2>&1) &
PIDS+=($!)
for _i in $(seq 50); do [ "$(curl -s -o /dev/null -w '%{http_code}' $HUB/healthz)" = 200 ] && break; sleep 0.2; done
portal() { curl -s -b "$JAR" -c "$JAR" "$@"; }
csrf() { portal $HUB/ | sed -n 's/.*name="csrf" value="\([^"]*\)".*/\1/p' | head -1; }
portal -o /dev/null --data-urlencode username=will --data-urlencode 'password=a long password' --data-urlencode 'password2=a long password' $HUB/setup
portal -o /dev/null --data-urlencode "csrf=$(csrf)" --data-urlencode username=maya --data-urlencode display_name=Maya $HUB/people/add
MAYA=$(python3 - "$DATA" <<'EOF'
import sqlite3, sys, glob, os
db = sqlite3.connect(os.path.join(sys.argv[1], "hub.sqlite3"))
print(db.execute("SELECT id FROM users WHERE username = 'maya'").fetchone()[0])
EOF
)
code() { portal --data-urlencode "csrf=$(csrf)" ${1:+--data-urlencode "person=$1"} $HUB/devices/add | sed -n 's/.*class="code">\([A-Z0-9-]*\)<.*/\1/p' | head -1; }
ME=$(code); MAYA_CODE=$(code "$MAYA")
echo "hub $HUB: codes $ME / $MAYA_CODE"
echo "$DATA" > "$OUT/hub-data-dir"
sleep 2

GZ_EMU_VIDEO=1 GZ_DEMO_PICTURES="$PICS" GZ_SHOTS_LIB="$LIB" GZ_DEMO_ONLY="$ONLY" GZ_HUB=$HUB GZ_HUB_CODE_ME=$ME GZ_HUB_CODE_MAYA=$MAYA_CODE GZ_HUB_MAYA_ID=$MAYA \
    GZ_EMU_TREE="$TREE" GZ_EMU_MODEL=scribecs EMU_TIMEOUT=${EMU_TIMEOUT:-3600} \
    bash "$HERE/run.sh" "$HERE/feature_video.lua" "$OUT/run" > "$OUT/tour.txt" 2>&1
echo "frames: $(ls "$OUT/run/video" 2>/dev/null | grep -c png)"
# the hub's own page, while it's still up (its Kindles joined)
if [ -z "$ONLY" ] || echo ",$ONLY," | grep -q ",hub,"; then
    python3 -I "$HERE/hub_video.py" "$HUB" will 'a long password' "$OUT/hub" > "$OUT/hub-video.log" 2>&1
    tail -1 "$OUT/hub-video.log"
fi
echo "then: python3 $HERE/make_video.py $OUT/run/video $OUT/hub <video.mp4> --edit"
