#!/bin/sh
# Builds gzencode. Usage: build.sh <zig target> <out>   e.g. arm-linux-musleabihf gzencode-armhf
set -e
D=$(cd "$(dirname "$0")" && pwd)
ZIG=${ZIG:-"python3 -m ziglang"}
SHINE_VERSION=$(sed -n 's/.*toots\/shine at \([0-9a-f]*\).*/\1/p' "$D/shine/README.md")
$ZIG cc -target "$1" ${CPU:+-mcpu=$CPU} -Os -static -s -ffunction-sections -fdata-sections -Wl,--gc-sections \
  -fsigned-char -DGZ_SHINE_VERSION="\"$SHINE_VERSION\"" -I"$D/shine" \
  "$D/gzencode.c" "$D"/shine/*.c -lm -o "$2"
