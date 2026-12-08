#!/usr/bin/env python3
"""Writes plugins/gzreader.koplugin/gzreader_guidefold.lua: how a story guide counts letters
(BookOrbit's .storyguide format, docs/STORY_GUIDE_FILE.md there: "Folding", fold 1): each code
point that is a letter or a number (Unicode categories L and N), decomposed with NFKD, in lower
case, its letters and numbers kept, each as its low 16 bits.

The table is every code point's fold as runs (Hangul syllables are worked out instead), packed
in base64 so the Kindle unpacks it once:

  per run: varint  code points since the previous run's start
           byte    kind: 0 skip, 1 one letter (cp + delta), 2 alternating (two states: even
                   and odd offsets from the start, each skip or cp + delta), 3 several letters
           kind 1: zigzag varint delta; kind 2: state, state (byte 0/1, zigzag varint delta);
           kind 3: byte count, then count varints (the letters)

    python3 tools/gzreader/make_guide_fold.py           # (re)write it
    python3 tools/gzreader/make_guide_fold.py --check   # is it up to date? (the test suite)
"""
import base64, os, sys, unicodedata

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(REPO, "plugins", "gzreader.koplugin", "gzreader_guidefold.lua")
SB, SE = 0xAC00, 0xD7A3


def fold(c):
    if 0xD800 <= c <= 0xDFFF:
        return ()
    ch = chr(c)
    if unicodedata.category(ch)[0] not in "LN":
        return ()
    return tuple(ord(d) & 0xFFFF for d in unicodedata.normalize("NFKD", ch).lower() if unicodedata.category(d)[0] in "LN")


def state(f, c):
    return ("s", 0) if len(f) == 0 else ("d", f[0] - c) if len(f) == 1 else ("m", f)


def runs():
    items = []
    for c in range(0x110000):
        if SB <= c <= SE:
            continue
        items.append((c, state(fold(c), c)))
    out, i, n = [], 0, len(items)
    while i < n:
        c, s = items[i]
        if s[0] == "m":
            out.append((c, 3, s[1]))
            i += 1
            continue
        j = i
        while j + 1 < n and items[j + 1][0] == items[j][0] + 1 and items[j + 1][1] == s:
            j += 1
        j2 = i
        if i + 1 < n and items[i + 1][0] == c + 1 and items[i + 1][1][0] != "m":
            a, b = s, items[i + 1][1]
            j2 = i + 1
            while j2 + 1 < n and items[j2 + 1][0] == items[j2][0] + 1 and items[j2 + 1][1] == (a if (j2 + 1 - i) % 2 == 0 else b):
                j2 += 1
        if j2 - i + 1 > j - i + 1 and j2 - i + 1 >= 4:
            out.append((c, 2, (s, items[i + 1][1])))
            i = j2 + 1
        else:
            out.append((c, 0 if s[0] == "s" else 1, s[1]))
            i = j + 1
    return out


def varint(v, b):
    while True:
        x = v & 0x7F
        v >>= 7
        if v:
            b.append(x | 0x80)
        else:
            b.append(x)
            return


def zz(v):
    return v * 2 if v >= 0 else -v * 2 - 1


def pack():
    b, prev = bytearray(), 0
    for c, kind, val in runs():
        varint(c - prev, b)
        prev = c
        b.append(kind)
        if kind == 1:
            varint(zz(val), b)
        elif kind == 2:
            for st in val:
                b.append(0 if st[0] == "s" else 1)
                varint(zz(st[1]), b)
        elif kind == 3:
            b.append(len(val))
            for x in val:
                varint(x, b)
    return base64.b64encode(bytes(b)).decode()


def source():
    data = pack()
    lines = [data[i:i + 100] for i in range(0, len(data), 100)]
    return ("-- Made by tools/gzreader/make_guide_fold.py (Unicode %s): don't edit. How a story guide\n"
            "-- counts letters (gzreader_guidefile.lua unpacks it).\nreturn [[\n%s\n]]\n") % (unicodedata.unidata_version, "\n".join(lines))


if __name__ == "__main__":
    text = source()
    if "--check" in sys.argv[1:]:
        try:
            have = open(OUT).read()
        except OSError:
            have = ""
        # (a Python with another Unicode version can't tell: then only that it's there)
        made_with = have[have.find("(Unicode ") + 9:have.find(")")] if "(Unicode " in have else ""
        if made_with != unicodedata.unidata_version:
            print("the story guide's letter table is there (made with Unicode %s; this Python has %s)" % (made_with, unicodedata.unidata_version))
            sys.exit(0 if have.startswith("-- Made by") else 1)
        if have.split("return [[", 1)[-1] != text.split("return [[", 1)[-1]:
            print("out of date: %s (run python3 tools/gzreader/make_guide_fold.py)" % os.path.relpath(OUT, REPO))
            sys.exit(1)
        print("the story guide's letter table is up to date")
    else:
        open(OUT, "w").write(text)
        print("wrote %s (%d bytes)" % (os.path.relpath(OUT, REPO), len(text)))
