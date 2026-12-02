#!/usr/bin/env python3
"""A BookOrbit stand-in with the demo library, for screenshots and videos.

  demo_bookorbit.py <mock_bookorbit.py> <library dir from make_library.py> <port>

Reuses the test suite's mock BookOrbit (sign-in, the KOReader API, the main
API with an API key, requests…) and replaces its made-up books with the demo
library: real EPUBs and covers, the library's audiobooks (the test suite's
tone as each chapter, with their covers), and a few book requests in
different states. Sign-in as the mock's: KOReader user "will-kindle",
password "hunter22", API key as mock_bookorbit.API_KEY.
"""
import hashlib, importlib.util, json, os, re, sys
from http.server import ThreadingHTTPServer

mock_path, LIB, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
sys.argv = [mock_path, str(port)]
spec = importlib.util.spec_from_file_location("mock_bookorbit", mock_path)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

lib = json.load(open(os.path.join(LIB, "library.json")))
names = sorted({b["library"] for b in lib})
m.LIBRARIES.clear()
for i, n in enumerate(names):
    m.LIBRARIES[i + 1] = n
lib_id = {n: i + 1 for i, n in enumerate(names)}
GENRES = {"Classics": ["Classics"], "Mystery": ["Mystery"], "Children": ["Children's"], "Plays": ["Drama"], "Poetry": ["Poetry"]}

COVERS = {}
m.BOOKS[:] = []
for b in lib:
    data = open(os.path.join(LIB, "%d.epub" % b["id"]), "rb").read()
    e = m.book(b["id"], b["title"], [b["author"]], lib_id[b["library"]], b["series"], b["number"],
               genres=(["Romance"] if "Austen" in b["author"] else []) + GENRES.get(b["library"], []))
    e["data"], e["hash"] = data, hashlib.md5(data).hexdigest()
    m.BOOKS.append(e)
    jpg = os.path.join(LIB, "%d.jpg" % b["id"])
    if os.path.exists(jpg):
        COVERS[b["id"]] = open(jpg, "rb").read()
m.COLLECTIONS.clear()
m.COLLECTIONS.update({11: "Winter reading", 12: "Book club"})
for e in m.BOOKS:
    e["collections"] = [11] if e["id"] in (1, 4, 6) else ([12] if e["id"] in (2, 9) else [])

# the library's audiobooks: each chapter the test suite's tone
tone = open(os.path.join(os.path.dirname(os.path.abspath(mock_path)), "media", "tone.mp3"), "rb").read()
m.AUDIOBOOKS.clear()
audio_json = os.path.join(LIB, "audio.json")
if os.path.exists(audio_json):
    for a in json.load(open(audio_json))["audiobooks"]:
        aid = a["id"]
        m.AUDIOBOOKS[aid] = {
            "id": aid, "title": a["title"], "authors": [a["author"]], "narrators": [a["narrator"]],
            "genres": a.get("genres") or ["Classics"],
            "assets": [{"assetId": "aud_%08d-0000-4000-8000-%012d" % (aid, k), "fileId": 60000 + aid * 10 + k,
                        "sequence": k, "format": "mp3", "durationMs": 1500000 + 90000 * k, "data": tone}
                       for k in range(a["chapters"])],
        }
        jpg = os.path.join(LIB, "a%d.jpg" % aid)
        if os.path.exists(jpg):
            COVERS[aid] = open(jpg, "rb").read()

# requests already made, in a few states (newest first on the page)
REQUESTS = [("The Secret Garden", ["Frances Hodgson Burnett"], "available"),
            ("A Room with a View", ["E. M. Forster"], "downloading"),
            ("The Railway Children", ["E. Nesbit"], "approved")]
for k, (title, authors, status) in enumerate(REQUESTS):
    m.STATE["requests"].append({"id": 501 + k, "userId": 1, "title": title, "authors": authors,
                                "mediaKind": "ebook", "status": status,
                                "createdAt": "2026-11-%02dT10:00:00.000Z" % (20 + k),
                                "updatedAt": "2026-11-%02dT12:00:00.000Z" % (24 + k)})

THUMB = re.compile(r"/books/(\d+)/thumbnail")
send = m.Handler.send


def send_cover(self, code, body=None, ctype="application/json", headers=None):
    # the mock's plain grey cover: the book's own instead
    if body is m.PNG:
        mt = THUMB.search(self.path)
        if mt and int(mt.group(1)) in COVERS:
            return send(self, code, COVERS[int(mt.group(1))], "image/jpeg", headers)
    return send(self, code, body, ctype, headers)


m.Handler.send = send_cover

if __name__ == "__main__":
    print("demo BookOrbit on 127.0.0.1:%d: %d books, %d audiobooks" % (port, len(m.BOOKS), len(m.AUDIOBOOKS)), flush=True)
    ThreadingHTTPServer(("127.0.0.1", port), m.Handler).serve_forever()
