#!/usr/bin/env python3
"""A small book and a BookOrbit story guide for it, for the story guide's tests: the guide is
written as BookOrbit's description of the format says (docs/STORY_GUIDE_FILE.md there, format
1, fold 1), counting the book's letters the reference way (Python's own Unicode tables).

  make_storyguide.py <out.epub> <out.storyguide>   the book and its guide
  make_storyguide.py --vectors <out.json>          texts, their letters and spot hashes

The book: three chapters. Mara Quill and the Captain in Saltmarsh (chapter 1); the Captain turns
out to be Ivo Brand (chapter 2); they sail together (chapter 3). The guide: those three and the
place, the Captain a join of Ivo Brand, a tie, a summary per chapter, and two fixes.
"""
import base64, gzip, json, re, sys, unicodedata, zipfile

M = 0xFFFFFFFF


def fold(text):
    out = []
    for ch in text:
        if unicodedata.category(ch)[0] not in "LN":
            continue
        for d in unicodedata.normalize("NFKD", ch).lower():
            if unicodedata.category(d)[0] in "LN":
                out.append(ord(d) & 0xFFFF)
    return out


def mix(h):
    h ^= h >> 16
    h = (h * 0x85EBCA6B) & M
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & M
    return h ^ (h >> 16)


def spot_hash(letters):
    h = 0x811C9DC5
    for c in letters:
        h = ((h ^ c) * 0x01000193) & M
    return mix(h) & 0xFFFFFF


def varint(v, b):
    while True:
        x = v & 0x7F
        v >>= 7
        if v:
            b.append(x | 0x80)
        else:
            b.append(x)
            return


CHAPTERS = [
    ("Chapter One", [
        "Mara Quill came down to Saltmarsh at dawn, when the tide was out and the boats lay on their sides.",
        "A man in a blue coat stood by the harbour wall. Everyone called him the Captain, and nobody knew his name.",
        "The Café Élan was shut, so she bought ﬁsh from a naïve boy and waited for the water to come back.",
        "“You’re late,” the Captain said. She was not; the tide was early. Saltmarsh had always been like that.",
    ] * 3),
    ("Chapter Two", [
        "The second morning the Captain took off his coat and said his name was Ivo Brand.",
        "Ivo Brand had sailed out of Saltmarsh for twenty years, and had come back for one more voyage.",
        "Mara listened, and wrote it all down in the book she kept for the harbour master.",
    ] * 4),
    ("Chapter Three", [
        "On the third day Mara Quill sailed with Ivo Brand, past the light and out of the bay.",
        "The water was grey and then green, and the gulls followed them as far as the rocks.",
        "By evening Saltmarsh was a line of roofs, and then nothing at all.",
    ] * 4),
]


def book():
    """The EPUB's documents in reading order: (file name, title, XHTML)."""
    docs = [("title.xhtml", None, "<h1>The Tide Book</h1><p>A story for the tests.</p>")]
    for i, (title, paras) in enumerate(CHAPTERS, 1):
        body = "<h2>%s</h2>" % title + "".join("<p>%s</p>" % p for p in paras)
        docs.append(("ch%d.xhtml" % i, title, body))
    return docs


def write_epub(path):
    docs = book()
    z = zipfile.ZipFile(path, "w")
    z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
               '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    items = "".join('<item id="d%d" href="%s" media-type="application/xhtml+xml"/>' % (i, d[0]) for i, d in enumerate(docs))
    spine = "".join('<itemref idref="d%d"/>' % i for i in range(len(docs)))
    z.writestr("OEBPS/content.opf", '<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
               '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">tide-book</dc:identifier><dc:title>The Tide Book</dc:title>'
               '<dc:creator>Test Author</dc:creator><dc:language>en</dc:language></metadata><manifest>' + items
               + '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest><spine>' + spine + '</spine></package>')
    nav = "".join('<li><a href="%s">%s</a></li>' % (d[0], d[1]) for d in docs if d[1])
    z.writestr("OEBPS/nav.xhtml", '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
               '<head><title>Contents</title></head><body><nav epub:type="toc"><ol>' + nav + '</ol></nav></body></html>')
    for name, title, body in docs:
        z.writestr("OEBPS/" + name, '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>%s</title></head>'
                   '<body>%s</body></html>' % (title or "Title", body))
    z.close()


def guide():
    """The guide, as a dict, and what the tests need to know about it."""
    docs = book()
    letters, starts, paras = [], [], []  # paras: (letter position, letters, doc index)
    texts = []  # (each paragraph's text, in order: the book's text as a reader gives it)
    for di, (_n, title, body) in enumerate(docs):
        starts.append(len(letters))
        for chunk in re.findall(r">([^<]+)<", "<x>" + body + "</x>"):
            if not chunk.strip():
                continue
            at = len(letters)
            got = fold(chunk)
            texts.append(chunk)
            letters.extend(got)
            paras.append((at, len(got), di))
    ends = starts[1:] + [len(letters)]
    # a spot at each paragraph, and one at each document's end
    spots = []
    for di in range(len(docs)):
        for at, n, d in paras:
            if d == di:
                spots.append((at, n, False))
        spots.append((ends[di], 0, True))

    def spot_of(letter):  # the last spot at or before a letter
        best = 0
        for i, (at, _n, _e) in enumerate(spots):
            if at <= letter:
                best = i
        return best

    def first(name):
        f = fold(name)
        for i in range(len(letters) - len(f) + 1):
            if letters[i:i + len(f)] == f:
                return spot_of(i)
        raise SystemExit("not in the book: " + name)

    packed = bytearray()
    prev = 0
    for at, n, end in spots:
        varint(at - prev, packed)
        prev = at
        varint(n, packed)
        after = spot_hash(letters[at:at + 24]) if at + 24 <= len(letters) else 0
        before = spot_hash(letters[at - 24:at]) if at >= 24 else 0
        packed += after.to_bytes(3, "big") + before.to_bytes(3, "big") + bytes([1 if end else 0])
    ch_end = {i: spot_of(ends[i] - 1) for i in range(len(docs))}
    captain, ivo = first("the Captain"), first("Ivo Brand")
    sail = first("sailed with Ivo Brand")
    g = {
        "format": "bookorbit-story-guide", "version": 1, "minReader": 1, "exportedOn": "2026-12-05",
        "app": {"name": "gzreader-tests", "version": "1"},
        "book": {"title": "The Tide Book", "authors": ["Test Author"], "isbns": [], "series": None, "language": "en",
                 "words": 900, "letters": len(letters)},
        "guide": {
            "pipeline": "test", "builtOn": "2026-12-01", "models": {"fast": "test", "careful": "test"}, "coverage": 1,
            "entities": [
                {"key": "mara-quill", "name": "Mara Quill", "kind": "character",
                 "names": [{"text": "Mara Quill", "at": first("Mara Quill")}, {"text": "Mara", "at": first("Mara listened")}],
                 "lines": [{"through": first("Mara Quill"), "text": "A clerk who comes to Saltmarsh"},
                           {"through": first("Mara listened"), "text": "Keeps the harbour master's book"}],
                 "profiles": [], "joins": []},
                {"key": "ivo-brand", "name": "Ivo Brand", "kind": "character",
                 "names": [{"text": "Ivo Brand", "at": ivo}],
                 "lines": [{"through": ivo, "text": "A sailor back for one more voyage"}], "profiles": [],
                 "joins": [{"key": "the-captain", "name": "the Captain", "at": ivo,
                            "names": [{"text": "the Captain", "at": captain}],
                            "lines": [{"through": captain, "text": "A man in a blue coat whose name nobody knows"}], "profiles": []}]},
                {"key": "saltmarsh", "name": "Saltmarsh", "kind": "place", "names": [{"text": "Saltmarsh", "at": first("Saltmarsh")}],
                 "lines": [{"through": first("Saltmarsh"), "text": "A harbour town with early tides"}], "profiles": [], "joins": []},
                {"key": "cafe-elan", "name": "Café Élan", "kind": "place", "names": [{"text": "Café Élan", "at": first("Café Élan")}],
                 "lines": [], "profiles": [], "joins": []},
                {"key": "the-light", "name": "the light", "kind": "object", "names": [{"text": "the light", "at": first("the light")}],
                 "lines": [{"through": first("the light"), "text": "The lighthouse at the mouth of the bay"}], "profiles": [], "joins": []},
            ],
            "ties": [{"key": "mara-quill|sails_with|ivo-brand", "a": "mara-quill", "type": "sails_with", "b": "ivo-brand",
                      "label": "sails with", "quotes": [sail], "count": 1}],
            "summaries": [{"through": ch_end[1], "text": "Mara arrives in Saltmarsh and meets the Captain."},
                          {"through": ch_end[2], "text": "The Captain says he is Ivo Brand."},
                          {"through": ch_end[3], "text": "Mara and Ivo sail out of the bay."}],
        },
        "text": {"fold": 1, "sketch": "", "marks": "", "spots": base64.b64encode(bytes(packed)).decode(),
                 "chapters": [{"title": d[1] or "", "from": starts[i], "to": ends[i]} for i, d in enumerate(docs) if d[1]]},
        "fixes": [
            {"id": "11111111-1111-4111-8111-111111111111", "kind": "rename", "target": {"key": "saltmarsh", "names": ["saltmarsh"]},
             "data": {"name": "Saltmarsh harbour"}, "from": None},
            {"id": "22222222-2222-4222-8222-222222222222", "kind": "hide", "target": {"key": "the-light", "names": ["the light"]},
             "data": {}, "from": None},
        ],
    }
    facts = {"letters": len(letters), "spots": len(spots), "captain": captain, "ivo": ivo, "sail": sail,
             "chapter_ends": [ch_end[1], ch_end[2], ch_end[3]], "doc_starts": starts,
             "spot_letters": [s[0] for s in spots], "texts": texts}
    return g, facts


VECTORS = [
    "It was the best of times, it was the worst of times.",
    "Café Élan, naïve, façade, Ångström, Øre, straße, Œuvre",
    "ﬁsh ﬂour ½ ² ⅷ Ⅻ ①",
    "Ελληνικά ΣΟΦΙΑ, Русский ЁЖИК, עברית, العربية ١٢٣",
    "한국어 텍스트, 日本語のテキスト, 中文文本, ｆｕｌｌ ｗｉｄｔｈ",
    "“Quotes” — dashes – and… ellipses; tabs\tand\nnewlines 42",
    "İstanbul ǅemal ﬀ ǈ ß ẞ ŉ ʼn",
]


def vectors():
    out = []
    for t in VECTORS:
        L = fold(t)
        out.append({"text": t, "letters": L, "spots": [spot_hash(L[i:i + 24]) for i in range(0, max(0, len(L) - 23))]})
    return {"unicode": unicodedata.unidata_version, "texts": out}


if __name__ == "__main__":
    if sys.argv[1] == "--vectors":
        json.dump(vectors(), open(sys.argv[2], "w"), ensure_ascii=False)
    else:
        write_epub(sys.argv[1])
        g, facts = guide()
        open(sys.argv[2], "wb").write(gzip.compress(json.dumps(g, ensure_ascii=False).encode()))
        json.dump(facts, open(sys.argv[2] + ".facts.json", "w"))
