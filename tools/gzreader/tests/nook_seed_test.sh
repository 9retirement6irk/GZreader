#!/usr/bin/env bash
# The Nook toolchain's seed (nook-softfloat/seed-tarball.sh): a tarball goes in
# crosstool-NG's local folder only with the SHA-512 crosstool-NG lists, from
# the first GNU mirror that has it right; none right leaves nothing. curl is a
# stand-in here (nothing is downloaded).
#   nook_seed_test.sh <repo>
REPO=$1
pass=0 fail=0
check() { if [ "$1" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $2"; fi; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/ct/packages/ncurses/6.4" "$W/tb"
printf 'the real ncurses' > "$W/good"; printf 'something else' > "$W/bad"
echo "sha512 ncurses-6.4.tar.gz $(sha512sum "$W/good" | cut -d' ' -f1)" > "$W/ct/packages/ncurses/6.4/chksum"
. "$REPO/tools/gzreader/nook-softfloat/seed-tarball.sh"
SERVE=() TRIED=()
curl() { # (the stand-in: the next file in SERVE, or a failed download)
    local o url; while [ $# -gt 0 ]; do case $1 in -o) o=$2; shift ;; https://*) url=$1 ;; esac; shift; done
    TRIED+=("$url"); local f=${SERVE[0]:-none}; SERVE=("${SERVE[@]:1}")
    [ "$f" = none ] && return 22; cp "$W/$f" "$o"
}
TARBALLS="$W/tb"
SERVE=(bad good); TRIED=()
out=$(CTNG_DIR="$W/ct" seed ncurses ncurses-6.4.tar.gz ncurses 2>&1)
cmp -s "$W/tb/ncurses-6.4.tar.gz" "$W/good"; check $? "the first mirror's wrong file is passed over, the second's right one kept ($out)"
[ ! -e "$W/tb/ncurses-6.4.tar.gz.part" ]; check $? "no half-done file left"
rm -f "$W/tb/"*; SERVE=(none bad bad); TRIED=()
CTNG_DIR="$W/ct" seed ncurses ncurses-6.4.tar.gz ncurses > /dev/null 2>&1; r=$?
[ $r = 0 ] && [ -z "$(ls -A "$W/tb")" ] && [ ${#TRIED[@]} = 3 ]; check $? "no mirror right: nothing kept, all three tried, crosstool-NG left to try its own"
case "${TRIED[*]}" in *ftpmirror.gnu.org/gnu/ncurses/ncurses-6.4.tar.gz*ftp.gnu.org/gnu/ncurses/ncurses-6.4.tar.gz*) check 0 "" ;; *) check 1 "GNU's mirrors, in order (${TRIED[*]})" ;; esac
CTNG_DIR="$W/ct" seed zlib zlib-1.3.tar.xz zlib > /dev/null 2>&1; check $(( $? == 0 )) "a package crosstool-NG has no checksum for: an error"
echo "the Nook toolchain's tarballs: $pass passed, $fail failed"
[ "$fail" = 0 ]
