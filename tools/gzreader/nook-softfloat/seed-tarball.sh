# seed <package> <file> <GNU directory>: put a tarball crosstool-NG needs in
# $TARBALLS (its local tarballs folder), fetched from GNU's mirrors and only if
# its SHA-512 is the one crosstool-NG ($CTNG_DIR) lists. Sourced by toolchain.sh;
# tested by tools/gzreader/tests/nook_seed_test.sh.
seed() { # <package> <file> <GNU directory>
    local want got url
    want=$(awk -v f="$2" '$1 == "sha512" && $2 == f { print $3 }' "$CTNG_DIR"/packages/"$1"/*/chksum | head -1)
    [ -n "$want" ] || { echo "no checksum for $2 in crosstool-NG" >&2; return 1; }
    for url in "https://ftpmirror.gnu.org/gnu/$3/$2" "https://ftp.gnu.org/gnu/$3/$2" "https://mirrors.kernel.org/gnu/$3/$2"; do
        rm -f "$TARBALLS/$2.part"
        curl -fsSL --retry 3 -m 300 -o "$TARBALLS/$2.part" "$url" || continue
        got=$(sha512sum "$TARBALLS/$2.part" | cut -d' ' -f1)
        if [ "$got" = "$want" ]; then mv "$TARBALLS/$2.part" "$TARBALLS/$2"; echo "$2: from $url"; return 0; fi
        echo "$2 from $url: wrong checksum" >&2
    done
    rm -f "$TARBALLS/$2.part"
    echo "$2: no mirror had the right file; crosstool-NG will try its own" >&2
}
