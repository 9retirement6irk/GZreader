#!/usr/bin/env python3
"""Build the game board's dictionary word lists: everyday and harder English
words, each with a short definition to use as a crossword clue.

Usage: build-game-dictionary.py english-wordnet-2025.xml.gz hwr_words_en.txt OUTDIR

Words and definitions come from Open English WordNet (CC BY 4.0,
https://github.com/globalwordnet/english-wordnet). How common a word is comes
from the handwriting word list already in GZreader (SCOWL's size groups: 10
and 20 are everyday words, 35 harder ones). Writes OUTDIR/dictionary_easy_en.txt
and OUTDIR/dictionary_hard_en.txt: one "WORD<tab>Clue" a line, A-Z words of 4
to 9 letters, sorted. The files are kept in the repo (the lists the devices
get are these, not rebuilt at packaging), so a rebuild is a reviewed change.
"""
import gzip
import hashlib
import re
import sys
import xml.etree.ElementTree as ET

EACH = 4000          # words kept per list
MAX_CLUE = 72        # characters
POS_ORDER = {"n": 0, "v": 1, "a": 2, "s": 2, "r": 3}
# definitions that mark a word the puzzles shouldn't offer
UNWANTED = re.compile(
    r"vulgar|pregnan|obscen|offensive|derogatory|disparag|slur|slang|sexual|genital|prostitut|excrement|"
    r"narcotic|ethnic|racial|racist|buttocks|copulat|intercourse|erotic|pornograph|"
    r"\bkill|murder|suicide|rape|corpse|drug\b", re.I)
SKIP_WORDS = set("""
abort abortion abuse addict bastard bitch bloody booze boozy bugger butt crap cripple damn damned dope drunk dyke
fatso gypsy harlot hell hooker idiot imbecile junkie lunatic midget moron negro nazi opium pimp piss queer
retard savage screw slave slut spastic strip stoned tramp trollop whore wench""".split())


def clue_of(word, text):
    """A definition as a clue: its first clause, no brackets, not naming the word."""
    text = re.sub(r"\([^)]*\)", "", text)
    text = re.split(r";|\s--\s|:", text)[0]
    text = re.sub(r"\s+", " ", text).strip(" ,.")
    if not text or len(text) > MAX_CLUE or len(text) < 8:
        return None
    if not re.fullmatch(r"[A-Za-z0-9 ,'/-]+", text):
        return None
    low = text.lower()
    stem = word[: max(4, len(word) - 3)]
    if stem in low or UNWANTED.search(low):
        return None
    return text[0].upper() + text[1:]


def main(src, words_file, outdir):
    group, level = None, {}
    for line in open(words_file, encoding="utf-8"):
        line = line.strip()
        if line.startswith("#"):
            group = int(line[1:])
        elif line and group:
            level.setdefault(line, group)

    definitions, entries, first = {}, {}, {}
    opener = gzip.open if src.endswith(".gz") else open
    with opener(src, "rb") as fh:
        for _event, el in ET.iterparse(fh, events=("end",)):
            tag = el.tag.rsplit("}", 1)[-1]
            if tag == "LexicalEntry":
                lemma = el.find("{*}Lemma")
                if lemma is None:
                    lemma = el.find("Lemma")
                if lemma is not None:
                    w = lemma.get("writtenForm") or ""
                    pos = lemma.get("partOfSpeech") or ""
                    if re.fullmatch(r"[a-z]{4,9}", w) and w in level and pos in POS_ORDER:
                        n = 0
                        for s in el.iter():
                            if s.tag.rsplit("}", 1)[-1] == "Sense":
                                n = n + 1
                                entries.setdefault(w, []).append((POS_ORDER[pos], n, s.get("synset"), el.get("id")))
                el.clear()
            elif tag == "Synset":
                d = None
                for child in el:
                    if child.tag.rsplit("}", 1)[-1] == "Definition":
                        d = child.text
                        break
                if d:
                    definitions[el.get("id")] = d
                    first[el.get("id")] = (el.get("members") or "").split(" ")[0]
                el.clear()

    lists = {"easy": [], "hard": []}
    for w, senses in entries.items():
        if w in SKIP_WORDS:
            continue
        clue = None
        # a meaning the word is the main word for (the first of its synonyms):
        # "jazz" is the music, not the "empty talk" it's a fifth name for
        for _pos, _n, synset, entry in sorted(senses):
            if first.get(synset) == entry:
                clue = clue_of(w, definitions.get(synset, ""))
                if clue:
                    break
        if not clue:
            continue
        g = level[w]
        if g <= 20:
            lists["easy"].append((w, clue))
        elif g <= 35:
            lists["hard"].append((w, clue))
    for name, items in lists.items():
        # the same words whatever order the XML gives them in
        items.sort(key=lambda it: hashlib.sha256(it[0].encode()).hexdigest())
        kept = sorted(items[:EACH])
        with open("%s/dictionary_%s_en.txt" % (outdir, name), "w", encoding="utf-8", newline="\n") as out:
            for w, clue in kept:
                out.write("%s\t%s\n" % (w.upper(), clue))
        print("%s: %d of %d" % (name, len(kept), len(items)))


if __name__ == "__main__":
    main(*sys.argv[1:4])
