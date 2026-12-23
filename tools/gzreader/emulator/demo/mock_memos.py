"""A small Memos v0.31 server for the Notes tab's tests and the emulator.

Mirrors the parts of Memos' REST API (v0.31.0, /api/v1) GZreader uses:
  GET   /api/v1/auth/me
  GET   /api/v1/memos            pageSize, pageToken, orderBy, filter (CEL subset), state (NORMAL / ARCHIVED)
  POST  /api/v1/memos            {content, visibility, space, location} (content may be empty, as in Memos)
  POST  /api/v1/attachments      {filename, type, content (base64), memo}: memo links it to that note
  POST  /api/v1/attachments:upload  Memos' resumable upload ({spec, upload_id, write_offset, data, finish_write});
                                 spec.replace_attachment puts the new file over that attachment (same name and
                                 note). --old-upload: no replace_attachment, as Memos v0.31 (400 unknown field).
                                 An attachment whose id starts with "foreign" is someone else's: 403.
  DELETE /api/v1/attachments/<id>
  DELETE /api/v1/memos/<id>        the note and its attachments
  GET   /api/v1/memos/<id>         one note
  PATCH /api/v1/memos/<id>/attachments  {name, attachments: [{name}]}: SetMemoAttachments, in that order
  (a note's attachments are listed newest first, as Memos orders them: updated_ts desc)
  PATCH /api/v1/memos/<id>       ?updateMask=content,visibility,space,pinned,state
  GET   /api/v1/spaces           (--spaces: the spaces you're a member of)
  GET   /file/attachments/<uid>/<filename>
A new note's `attachments: [{name}]`: attachments sent before without a note become its own.
--journal / --immich (the fork): a picture in a note's text must be one of its attachments, else 400.
--immich: the fork's Immich connection (github.com/9retirement6irk/memos, server/immich), set up:
  GET   /api/immich/connection   {configured, url}; with --journal but no --immich: {configured: false}
  GET   /api/immich/albums       [{id, name, photoCount, thumbnailPhotoId}]
  GET   /api/immich/photos       ?album=&next= -> {photos: [{id, fileName, mimeType, takenAt, width, height}], next ("p:2")}
  GET   /api/immich/photos/<id>/thumbnail | /preview  (a small JPEG)
Comments: a memo created with "parent" (newer Memos and the fork) is a comment, listed with the notes unless the
filter has `parent == null`; `parent == "memos/…"` lists a note's comments. Before 26.10:
  POST/GET /api/v1/memos/<id>/comments.
--flashcards: the fork's flashcard quiz with text generation set up (without it: 404, as a stock Memos):
  POST  /api/flashcards/choices  {memo, questions?} -> {cards: [{question, answer, wrong: [3]}]}: the note's cards (Q:/A: lines or
                                 folded sections), each with the deck's other answers as its wrong ones (and "None of
                                 these" to make three); another user's or a missing note: 404 "memo not found".
                                 /__state's "flashcard_choices": the notes asked about.
--stickers: the fork's Kid Pix stickers as gzipped SVG pictures (public files, no sign-in; without it: 404, as a stock Memos):
  GET   /api/extensions                      what's installed: a theme, and the Kid Pix plugin with its revision
  GET   /api/extensions/plugin/files/<revision>/library/sticker-svg/index.json       two small categories (STICKER_INDEX)
  GET   /api/extensions/plugin/files/<revision>/library/sticker-svg/<slug>/<n>.svgz  a coloured disc on a clear ground, gzipped
--transcribe: the fork's AI transcription (without it: 404, as a stock Memos; --transcribe-off: there, but no provider set up):
  POST  /api/ai:transcribe  {audio: {content (base64), filename, contentType}} -> {text}
                            GET /__transcribed: what was sent (name, type, bytes, whether it's a WAV, its rate, channels, seconds).
                            POST /__transcript?text=…&busy=1|0 sets what it "hears" and whether it answers 429.
Sign-in: "Authorization: Bearer <token>" (TOKEN below).
--sso (with --prefix /api or --memos26: Memos 26.10+ and the fork): an identity provider set up, with a stand-in at /idp:
  GET   /api/identity-providers  (no sign-in) {identityProviders: [{name, type, title, config: {oauth2Config}}]}; without --sso: none
  GET   /idp/authorize           the provider: back to redirect_uri with ?code&state (or ?error)
  POST  /api/auth/signin         {ssoCredentials: {identityProvider, code, redirectUri, codeVerifier}} -> {user, accessToken}
                                 and a memos_refresh cookie (the session)
  POST  /api/users/1/personalAccessTokens  (the session's access token) {description} -> {personalAccessToken, token}
  POST  /api/auth/signout        ends the session whose memos_refresh cookie came along
  A token made that way signs in like TOKEN. Test helpers: POST /__sso?deny=1|0&refuse=1|0 (a sign-in cancelled at
  the provider; access tokens refused); /__state's "sso": the tokens made (descriptions), sessions open and ended.

  python3 -I mock_memos.py PORT [--sample] [--prefix /api] [--memos26] [--spaces] [--journal] [--drawings]

--sample fills it with a few notes (with a picture and a PDF), as in the
mockup. --many N adds N long notes (a big account: replies over 64 KB). --prefix /api serves the newer layout (no /api/v1) instead. --memos26 is
Memos 26.10+: /api, with /api/v1 answering 410 Gone, and user stats' tagCounts.
--pictures N KB adds N notes, the newest, each with one picture of about KB kilobytes (noise, so it
doesn't pack): more than the Kindle's attachment limit holds, to see what the Notes tab does then.
--spaces: Memos v0.31's Spaces (Family and Book club; with --sample two notes
in them). Without it the server is older: no /spaces, and a note with a
`space` field is refused (400, an unknown field) as gRPC-gateway does.
Test helpers: GET /__state (all notes), POST /__reset, POST /__offline?on=1, POST /__extensions?revision=&other=&off=.
--ai (Memos 26.12, its AI set up): GET /api/instance/profile says so (aiFeatures: semanticSearch,
tagSuggestions); GET /api/memos:semanticSearch?query= ranks the notes by the words (and a few
look-alikes, AI_NEAR) they share with the question, closest first; POST /api/ai:suggestTags
{content, candidateTags} gives up to three of the candidates found in the text, else one new tag.
Without --ai the profile says neither, and the two answer 400 (FAILED_PRECONDITION).
--ai-limit N: after N AI searches, 429 (Memos' hourly limit).
"""
import os
import base64, hashlib, html, json, re, secrets, sys, time, threading, zlib, struct
from datetime import datetime, timezone, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs, urlencode

TOKEN = "memos-test-token"
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 0
SAMPLE = "--sample" in sys.argv
PREFIX = "/api/v1"
if "--prefix" in sys.argv:
    PREFIX = sys.argv[sys.argv.index("--prefix") + 1]
MEMOS26 = "--memos26" in sys.argv
SPACES = "--spaces" in sys.argv
OLD_UPLOAD = "--old-upload" in sys.argv
# --journal: a Memos with journaling mode (github.com/9retirement6irk/memos): each user's
# journal settings at /api/journal/settings (beside the API, not under it)
JOURNAL = "--journal" in sys.argv
DAWARICH = "--dawarich" in sys.argv  # (with --journal: Dawarich connected to the fork)
IMMICH = "--immich" in sys.argv
STICKERS = "--stickers" in sys.argv  # (the fork's Kid Pix plugin with its stickers as gzipped SVGs: /api/extensions…)
# a small grey JPEG (96 x 64): what the Immich proxy sends as a thumbnail or a preview
TEST_JPEG = base64.b64decode("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQYEpRUk//wAALCABAAGABAREA/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/9oACAEBAAA/AL/iTxC+hyWccVi1290WVVV9pyNuABg5zurO/wCEt1j/AKFK+/N//iKP+Et1j/oUr783/wDiKP8AhLdY/wChSvvzf/4ij/hLdY/6FK+/N/8A4ij/AIS3WP8AoUr783/+Io/4S3WP+hSvvzf/AOIo/wCEt1j/AKFK+/N//iKP+Et1j/oUr783/wDiKP8AhLdY/wChSvvzf/4ij/hLdY/6FK+/N/8A4itHw34hfXJLyOWxa0e1Kqys+45O7IIwMY21neMv+Rh8M/8AX3/7PHXXUUUVRutZ020fZPdxhskELliCOoOM4/GmQa9pU7lUvYwQM/OCg/NgK0aKKK5Hwb/yMPib/r7/APZ5KPGX/Iw+Gf8Ar7/9njrrqKK4/wAR+IPP32Vg/wC66SSg/f8AYe3v3+nXmaK3PD2utpzi3uSWtGP1MZ9R7eo/H69yjK6K6MGVhkEHII9aWiuR8G/8jD4m/wCvv/2eSjxl/wAjD4Z/6+//AGeOuuoqjrly1po11MmdwTaCGwQWOM59s5rzeiiiu98J3LXGior5zC5jyWzkcEfocfhWzRXI+Df+Rh8Tf9ff/s8lHjL/AJGHwz/19/8As8dddRWd4hhafQrtEIBCb+fRSGP6CvOqKKK7rwfC0Wi72IxLKzrjsOF5/FTW5RXI+Df+Rh8Tf9ff/s8lHjL/AJGHwz/19/8As8dddRRXC+IdCbTnNxbAtaMfqYz6H29D+H1w6K1ND0aXVZ8nKWyH55PX2Hv/AC/n6BFGkMKRRjakahVGc4A4FOorkfBv/Iw+Jv8Ar7/9nko8Zf8AIw+Gf+vv/wBnjrrqKKR1V0ZHUMrDBBGQR6Vj3XhjTLh9ypJAcknymwDn2OcfhimQeFNMics/nTDGNrvgD3+UCtqKKOGMRwxpGg6KowB+FOoorkfBv/Iw+Jv+vv8A9nkrR8SeHn1ySzkivmtHtSzKypuOTtwQcjGNtZ3/AAiWsf8AQ2335P8A/F0f8IlrH/Q2335P/wDF0f8ACJax/wBDbffk/wD8XR/wiWsf9Dbffk//AMXR/wAIlrH/AENt9+T/APxdH/CJax/0Nt9+T/8AxdH/AAiWsf8AQ2335P8A/F0f8IlrH/Q2335P/wDF0f8ACJax/wBDbffk/wD8XR/wiWsf9Dbffk//AMXWj4b8PPocl5JLfNdvdFWZmTacjdkk5Oc7q//Z")


def immich_id(n, kind="a"):
    return "%08x-0000-4000-8000-%s%011x" % (n, kind, n)


# the fork's Immich: "Garden" (70 photos: two pages of 60) and "Kids" (3)
IMMICH_ALBUMS = [
    {"id": immich_id(1, "b"), "name": "Garden", "photos": [immich_id(i) for i in range(1, 71)]},
    {"id": immich_id(2, "b"), "name": "Kids", "photos": [immich_id(i) for i in range(101, 104)]},
]
IMMICH_PHOTOS = {}
for _a in IMMICH_ALBUMS:
    for _k, _pid in enumerate(_a["photos"]):
        IMMICH_PHOTOS[_pid] = {"id": _pid, "fileName": "IMG_%04d.HEIC" % int(_pid[:8], 16), "mimeType": "image/heic",
                               "takenAt": "2026-11-%02dT10:00:00.000Z" % (1 + _k % 28), "width": 4032, "height": 3024}
JOURNAL_SETTINGS = {
    "space": "spaces/family" if "--spaces" in sys.argv else "",
    "openInJournalMode": True, "moodTagPrefix": "mood/", "feelingTagPrefix": "felt/", "impactTagPrefix": "impact/",
    "hiddenImpacts": ["dating"], "activityTagPrefix": "did/",
    "activities": [{"id": "work", "label": "Work", "icon": "briefcase"}, {"id": "reading", "label": "Reading", "icon": "book-open"},
                   {"id": "walk", "label": "A walk", "icon": "tree"}, {"id": "family", "label": "Family", "icon": "users"}],
    "goals": ["Read 20 pages", "Stretch"], "showPrompt": True, "dateHeading": False,
    "reminderToken": "not-for-the-kindle",
}
UPLOADS = {}  # upload id -> {spec, data}
# (the spaces user 1 is a member of; "spaces/other" exists but isn't theirs)
SPACE_LIST = [
    {"name": "spaces/family", "title": "Family", "description": "", "currentUserRole": "ADMIN", "memberCount": 3,
     "icon": {"emoji": "\U0001F3E1"}},
    {"name": "spaces/book-club", "title": "Book club", "description": "Monthly picks", "currentUserRole": "USER",
     "memberCount": 7},
]
if MEMOS26:
    PREFIX = "/api"
GONE_MESSAGE = ("API v1 has been removed. Use /api/... for REST and /memos.api.<Service>/<Method> for Connect. "
                "See https://github.com/usememos/memos/blob/main/proto/api/CHANGELOG.md")

LOCK = threading.Lock()
STATE = {"memos": [], "next": 1, "log": [], "offline": False, "files": {}, "loose": {}}
SSO = "--sso" in sys.argv
SSO_STATE = {"made": [], "open": 0, "ended": 0, "deny": False, "refuse": False}
# (sign-in secrets, never in /__state)
SSO_CODES = {}     # the provider's code -> {challenge, redirect_uri}
SSO_SESSIONS = {}  # a session's access token -> its refresh cookie's value (None once signed out)
SSO_TOKENS = set() # access tokens made over a session
# the fork (journaling mode or its Immich): a picture in a note's text must be one of the note's
# attachments, as its UpdateMemo / CreateMemo check ("managed image attachment … must be bound to the memo")
FORK = "--journal" in sys.argv or "--immich" in sys.argv
AI = "--ai" in sys.argv
AI_LIMIT = int(sys.argv[sys.argv.index("--ai-limit") + 1]) if "--ai-limit" in sys.argv else None
# (what "by meaning" finds beyond the same words: a question's word, and words that mean much the same)
AI_NEAR = {"dentist": ["tooth", "teeth", "root", "canal", "filling"], "holiday": ["trip", "travel", "beach", "flight"],
           "money": ["budget", "bank", "pay", "rent"], "food": ["recipe", "dinner", "lunch", "cook"]}


def ai_words(text):
    return set(re.findall(r"[a-z]{3,}", (text or "").lower()))


def ai_score(question, content):
    have = ai_words(content)
    score = 0
    for w in ai_words(question):
        if w in have:
            score += 2
        score += sum(1 for n in AI_NEAR.get(w, []) if n in have)
    return score


def unbound_picture(content, attachments):
    """The first /file/attachments/<uid> in `content` that isn't one of `attachments`, or None."""
    have = {a["name"].split("/")[-1] for a in attachments}
    for uid in re.findall(r"\(/file/attachments/([\w\-]+)", content or ""):
        if uid not in have:
            return uid
    return None


def png(w, h):
    """A gray test picture (stripes and a frame), as a PNG."""
    rows = b""
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            edge = x < 4 or y < 4 or x >= w - 4 or y >= h - 4
            v = 0 if edge else (60 if (x // 20 + y // 20) % 2 else 200)
            row.append(v)
        rows += bytes(row)
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def sticker_svgz(w, h, rgb):
    """A test sticker: a coloured disc with an outline on a clear ground, as a gzipped SVG."""
    import gzip
    r = min(w, h) / 2 - 1
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">'
           '<circle cx="%g" cy="%g" r="%g" fill="#%02x%02x%02x" stroke="#000000" stroke-width="1"/></svg>\n') % (
        w, h, w, h, w / 2, h / 2, r, rgb[0], rgb[1], rgb[2])
    return gzip.compress(svg.encode(), mtime=0)


# the fork's index.json (two small categories); each picture twice its size
STICKER_INDEX = {"version": 1, "categories": [
    {"slug": "animals", "name": "Animals", "items": [
        {"name": "Armadillo", "file": "animals/0.svgz", "width": 40, "height": 30},
        {"name": "Baby Zebra", "file": "animals/1.svgz", "width": 30, "height": 40},
        {"name": "Blue Bunny", "file": "animals/2.svgz", "width": 20, "height": 20}]},
    {"slug": "food", "name": "Food", "items": [
        {"name": "Apple", "file": "food/0.svgz", "width": 25, "height": 25},
        {"name": "Pie", "file": "food/1.svgz", "width": 35, "height": 20}]},
]}
STICKER_COLOURS = {"animals": (200, 40, 40), "food": (40, 160, 60)}


def pdf():
    text = "BT /F1 24 Tf 72 720 Td (Trail map: Springer Mountain to Neels Gap) Tj ET"
    objs = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
        "<< /Length %d >>\nstream\n%s\nendstream" % (len(text), text),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    out = "%PDF-1.4\n"
    offs = []
    for i, o in enumerate(objs, 1):
        offs.append(len(out))
        out += "%d 0 obj\n%s\nendobj\n" % (i, o)
    x = len(out)
    out += "xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
    for o in offs:
        out += "%010d 00000 n \n" % o
    out += "trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, x)
    return out.encode()


def iso(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


TAG_RE = re.compile(r"(?:^|[\s(])#([\w\-/]+)")


def tags_of(content):
    seen = []
    for t in TAG_RE.findall(content or ""):
        if t not in seen:
            seen.append(t)
    return seen


def add(content, visibility="PRIVATE", pinned=False, ago=timedelta(0), place=None, attachments=None, space=None):
    with LOCK:
        n = STATE["next"]
        STATE["next"] += 1
    t = datetime.now(timezone.utc) - ago
    m = {
        "name": "memos/m%03d" % n, "state": "NORMAL", "creator": "users/1",
        "createTime": iso(t), "updateTime": iso(t), "displayTime": iso(t),
        "content": content, "visibility": visibility, "tags": tags_of(content), "pinned": pinned,
        "attachments": attachments or [], "relations": [], "reactions": [],
        "property": {"hasLink": False, "hasTaskList": "- [" in content, "hasCode": False, "hasIncompleteTasks": "- [ ]" in content},
        "snippet": content[:60],
    }
    if place:
        m["location"] = {"placeholder": place, "latitude": 34.56, "longitude": -84.25}
    if space:
        m["space"] = space  # (protojson leaves an unset optional field out)
    STATE["memos"].append(m)
    return m


FLASHCARDS = "--flashcards" in sys.argv


def split_answer(text):
    """A card's answer and its note, as the fork's splitFlashcardAnswer (callouts at the top level, simply)."""
    lines, kept, notes, i = text.split("\n"), [], [], 0
    while i < len(lines):
        m = re.match(r"^\s*>\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\][+-]?\s*(.*)$", lines[i], re.I)
        if m:
            body = [m.group(2).strip()] if m.group(2).strip() else []
            while i + 1 < len(lines) and re.match(r"^\s*>", lines[i + 1]):
                body.append(re.sub(r"^\s*>\s?", "", lines[i + 1]))
                i += 1
            if "\n".join(body).strip():
                notes.append("\n".join(body).strip())
        else:
            kept.append(lines[i])
        i += 1
    if notes:
        answer = re.sub(r"\n{3,}", "\n\n", "\n".join(kept)).strip()
        return (answer, "\n\n".join(notes)) if answer else ("\n\n".join(notes), "")
    parts = text.strip().split("\n\n", 1)
    return parts[0].strip(), (parts[1].strip() if len(parts) > 1 else "")


def flashcards_of(content):
    """The cards of a #flashcards note, as the fork reads them (server/api/flashcards.go), simply."""
    lines, cards, i = (content or "").replace("\r\n", "\n").split("\n"), [], 0
    while i < len(lines):
        m = re.match(r"^\s*<summary>(.*?)</summary>\s*$", lines[i + 1]) if (
            re.match(r"^\s*<details(\s[^>]*)?>\s*$", lines[i]) and i + 1 < len(lines)) else None
        if m:
            j = i + 2
            while j < len(lines) and not re.match(r"^\s*</details>\s*$", lines[j]):
                j += 1
            answer = "\n".join(lines[i + 2:j]).strip()
            if m.group(1).strip() and answer:
                cards.append((html.unescape(m.group(1)).strip(), answer))
            i = j + 1
            continue
        q = re.match(r"^\s*Q:\s*(.*)$", lines[i])
        a = re.match(r"^\s*A:\s*(.*)$", lines[i + 1]) if q and i + 1 < len(lines) else None
        if a:
            parts, j = [a.group(1)], i + 2
            while j < len(lines) and lines[j].strip() and not re.match(r"^\s*Q:", lines[j]):
                parts.append(lines[j])
                j += 1
            if q.group(1).strip() and "\n".join(parts).strip():
                cards.append((q.group(1).strip(), "\n".join(parts).strip()))
            i = j
            continue
        i += 1
    return cards


def attachment(uid, filename, typ, data):
    STATE["files"][uid] = data
    return {"name": "attachments/" + uid, "createTime": iso(datetime.now(timezone.utc)), "filename": filename,
            "content": "", "externalLink": "", "type": typ, "size": str(len(data)), "memo": ""}


def sample():
    add("Finish A Walk in the Woods before the trip. Bryson's chapter on the Smokies is the funniest so far. #reading",
        pinned=True, ago=timedelta(minutes=20))
    add("## Georgia section\n\nTrail plan for the Georgia section. Permit is booked. Map attached.\n\n"
        "- [x] permit\n- [ ] trail map printed\n- [ ] **bear bag**\n\n#travel #hiking",
        ago=timedelta(hours=7), place="Amicalola Falls",
        attachments=[attachment("trailmap", "Trail map.pdf", "application/pdf", pdf())])
    add("\"The woods were full of ghosts.\" Think about using this as the opening line. #quotes", ago=timedelta(days=1, hours=2))
    add("Notes tab for the Kindle: sticky notes, open with a letter key, filter by tag. #ideas #gzreader",
        ago=timedelta(days=3))
    add("- [ ] headlamp batteries\n- [x] water filter\n- [ ] wool socks\n\n#shopping", ago=timedelta(days=5), place="Home")
    pic = attachment("ridge", "ridge.png", "image/png", png(320, 200))
    add("The view from the ridge, for the sleep screen.\n\n![ridge](/file/attachments/ridge/ridge.png)\n\n#travel",
        ago=timedelta(days=8), place="Blood Mountain", attachments=[pic])
    add("Ask the library about the large-print edition. #reading", ago=timedelta(days=40))
    if "--drawings" in sys.argv:
        # (a note with two sheets, as drawn on a touch Kindle: pictures named like memos' drawings)
        # (demo/make_sketches.py's shelf plan when it's next to this file, for screenshots; else test stripes)
        here = os.path.dirname(os.path.abspath(__file__))
        def sheet(name, fallback):
            path = os.path.join(here, name)
            if os.path.exists(path):
                with open(path, "rb") as f:
                    return f.read()
            return fallback
        add("## Shelf sketch\n\nTwo pages of measurements. #ideas", ago=timedelta(hours=1), attachments=[
            attachment("sheet1", "drawing-20261114-100000.canvas.png", "image/png", sheet("sketch-front.png", png(300, 388))),
            attachment("sheet2", "drawing-20261114-100500.canvas.png", "image/png", sheet("sketch-side.png", png(300, 388)))])
    if SPACES:
        add("Grocery run Saturday: who needs what?\n\n- [ ] milk\n- [ ] coffee", visibility="SPACE",
            ago=timedelta(hours=3), space="spaces/family")
        add("Next month's pick: The Overstory. #reading", visibility="SPACE", ago=timedelta(days=2), space="spaces/book-club")


def own_space(name):
    return any(sp["name"] == name for sp in SPACE_LIST)


# --- the CEL subset GZreader sends ------------------------------------------

def matcher(f):
    if not f:
        return lambda m: True
    tests = []
    for part in [p.strip() for p in f.split("&&")]:
        while part.startswith("(") and part.endswith(")"):
            part = part[1:-1].strip()
        mm = re.fullmatch(r'tag in \[(.*)\]', part)
        if mm:
            wanted = json.loads("[" + mm.group(1) + "]")
            tests.append(lambda m, wanted=wanted: any(t in m["tags"] for t in wanted))
            continue
        mm = re.fullmatch(r'"((?:[^"\\]|\\.)*)" in tags', part)
        if mm:
            tag = json.loads('"%s"' % mm.group(1))
            tests.append(lambda m, tag=tag: tag in m["tags"] or any(t.startswith(tag + "/") for t in m["tags"]))
            continue
        if part == "pinned == true" or part == "pinned":
            tests.append(lambda m: m["pinned"])
            continue
        mm = re.fullmatch(r'created_ts > now - duration\("(\d+)h"\)', part)
        if mm:
            since = datetime.now(timezone.utc) - timedelta(hours=int(mm.group(1)))
            tests.append(lambda m, since=since: datetime.strptime(m["createTime"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc) > since)
            continue
        mm = re.fullmatch(r'content\.contains\("((?:[^"\\]|\\.)*)"\)', part)
        if mm:
            needle = json.loads('"%s"' % mm.group(1))
            tests.append(lambda m, needle=needle: needle in m["content"])
            continue
        mm = re.fullmatch(r'space == "((?:[^"\\]|\\.)*)"', part)
        if mm and SPACES:
            sp = json.loads('"%s"' % mm.group(1))
            tests.append(lambda m, sp=sp: m.get("space") == sp)
            continue
        if part == "space == null" and SPACES:
            tests.append(lambda m: not m.get("space"))
            continue
        mm = re.fullmatch(r'parent == "((?:[^"\\]|\\.)*)"', part)
        if mm:  # (a note's comments: newer Memos and the fork)
            par = json.loads('"%s"' % mm.group(1))
            tests.append(lambda m, par=par: m.get("parent") == par)
            continue
        if part == "parent == null":
            tests.append(lambda m: not m.get("parent"))
            continue
        if part == "has_task_list":
            tests.append(lambda m: m["property"]["hasTaskList"])
            continue
        return None  # Memos answers 400 for filters it can't parse
    return lambda m: all(t(m) for t in tests)


ALLOW_HEADERS = None


class H(BaseHTTPRequestHandler):

    # (the sync page, docs/sync, asks from a browser: cross-origin, like the real server)
    def end_headers(self):
        o = self.headers.get("Origin")
        if o:
            self.send_header("Access-Control-Allow-Origin", o)
            self.send_header("Access-Control-Allow-Credentials", "true")
            self.send_header("Access-Control-Expose-Headers", "Content-Disposition, Accept-Ranges, Content-Range, Content-Length")
        super().end_headers()

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Methods", "GET, HEAD, POST, PUT, DELETE, OPTIONS, PATCH, REPORT, PROPFIND")
        self.send_header("Access-Control-Allow-Headers", ALLOW_HEADERS or (self.headers.get("Access-Control-Request-Headers") or ""))
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *a):
        pass

    def send(self, code, obj=None, ctype="application/json", raw=None):
        body = raw if raw is not None else (json.dumps(obj).encode() if obj is not None else b"")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def authed(self):
        a = self.headers.get("Authorization", "")
        if a.startswith("Bearer ") and a[7:] in SSO_TOKENS:
            return True
        if a != "Bearer " + TOKEN:
            self.send(401, {"code": 16, "message": "Unauthenticated"})
            return False
        return True

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw or b"{}")
        except ValueError:
            return {}

    def api(self, path):
        """The API path without the prefix, or None (404: other layout)."""
        if path.startswith(PREFIX + "/"):
            rest = path[len(PREFIX):]
            if PREFIX == "/api" and rest.startswith("/v1/"):
                return None
            return rest
        return None

    def missing(self, u):
        """No such API address: 410 Gone for /api/v1 on Memos 26.10+, else 404."""
        if MEMOS26 and u.path.startswith("/api/v1/"):
            return self.send(410, {"code": 12, "message": GONE_MESSAGE})
        return self.send(404, raw=b"404 page not found", ctype="text/plain")

    def note(self, u):
        STATE["log"].append(self.command + " " + u.path + ("?" + u.query if u.query else ""))
        if self.headers.get("Authorization"):
            assert TOKEN not in u.path and TOKEN not in u.query

    def do_GET(self):
        u = urlparse(self.path)
        if u.path == "/__transcribed":  # (test helper: the recordings sent to be transcribed)
            return self.send(200, {"transcribed": STATE.get("transcribed", [])})
        self.note(u)
        if u.path == "/__state":
            return self.send(200, {"memos": STATE["memos"], "log": STATE["log"], "immich_fetched": STATE.get("immich_fetched", []), "stickers_fetched": STATE.get("stickers_fetched", []), "stickers_old_path": STATE.get("stickers_old_path", []), "extensions_asked": STATE.get("extensions_asked", 0), "meteo": STATE.get("meteo", []),
                                   "loose": sorted(STATE["loose"].keys()), "flashcard_choices": STATE.get("flashcard_choices", []),
                                   "sso": {"made": SSO_STATE["made"], "open": SSO_STATE["open"], "ended": SSO_STATE["ended"]},
                                   "ai_searches": STATE.get("ai_searches", 0), "ai_tag_asks": STATE.get("ai_tag_asks", [])})
        if u.path == "/idp/authorize" and SSO:
            # the identity provider: Memos' client, a registered redirect address, a PKCE challenge
            q = parse_qs(u.query)
            ru, st = q.get("redirect_uri", [""])[0], q.get("state", [""])[0]
            if q.get("client_id") != ["memos"] or q.get("response_type") != ["code"] or not st \
                    or q.get("code_challenge_method") != ["S256"] or not q.get("code_challenge") or q.get("scope") != ["openid profile email"]:
                return self.send(400, {"error": "invalid_request"})
            if not ru.endswith("/oauth2-callback"):
                return self.send(400, ctype="text/html", raw=b"<h1>Invalid redirect URI</h1>")
            if SSO_STATE["deny"]:
                loc = ru + "?" + urlencode({"error": "access_denied", "error_description": "User cancelled", "state": st})
            else:
                code = secrets.token_hex(8)
                SSO_CODES[code] = {"challenge": q["code_challenge"][0], "redirect_uri": ru}
                loc = ru + "?" + urlencode({"code": code, "state": st})
            self.send_response(302)
            self.send_header("Location", loc)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if u.path == PREFIX + "/identity-providers" and PREFIX == "/api":
            base = "http://" + (self.headers.get("Host") or ("127.0.0.1:%d" % PORT))
            idps = [{"name": "identity-providers/authentik", "type": "OAUTH2", "title": "Authentik", "identifierFilter": "",
                     "config": {"oauth2Config": {"clientId": "memos", "clientSecret": "", "authUrl": base + "/idp/authorize",
                                                 "tokenUrl": base + "/idp/token", "userInfoUrl": base + "/idp/userinfo",
                                                 "scopes": ["openid", "profile", "email"],
                                                 "fieldMapping": {"identifier": "preferred_username", "displayName": "name", "email": "email"}}}}]
            return self.send(200, {"identityProviders": idps if SSO else []})
        if STATE["offline"]:
            self.close_connection = True
            return
        if u.path.startswith("/file/attachments/"):
            if not self.authed():
                return
            parts = u.path.split("/")
            uid = parts[3] if len(parts) > 3 else ""
            data = STATE["files"].get(uid)
            if data is None:
                return self.send(404, {"message": "not found"})
            typ = "application/pdf" if data.startswith(b"%PDF") else ("image/jpeg" if data.startswith(b"\xff\xd8") else "image/png")
            return self.send(200, ctype=typ, raw=data)
        # the fork's Dawarich (--dawarich: connected), and stand-ins for Open-Meteo and OpenStreetMap
        # (a journal entry's place and weather: gzreader_journalplace.lua; a tour points them here)
        if u.path.startswith("/api/dawarich/"):
            if not JOURNAL:
                return self.send(404, raw=b"404 page not found", ctype="text/plain")
            if not self.authed():
                return
            rest = u.path[len("/api/dawarich"):]
            if rest == "/connection":
                return self.send(200, {"configured": DAWARICH, "url": "https://where.example.com" if DAWARICH else ""})
            if not DAWARICH:
                return self.send(404, {"message": "connect Dawarich in Settings first"})
            now = datetime.now(timezone.utc)
            if rest == "/visits":
                return self.send(200, {"visits": [{"name": "Example Park", "start": iso(now - timedelta(hours=2)),
                                                   "end": iso(now + timedelta(hours=2)), "lat": 42.31, "lon": -71.11}]})
            if rest == "/points":
                return self.send(200, {"points": [{"lat": 42.3, "lon": -71.1, "time": iso(now)}], "distanceMeters": 0})
            return self.send(404, {"message": "not found"})
        if u.path == "/__meteo/forecast" or u.path == "/__meteo/archive":
            q = parse_qs(u.query)
            STATE.setdefault("meteo", []).append({k: v[0] for k, v in q.items()})
            day = q.get("start_date", ["2026-11-18"])[0]
            hours = ["%sT%02d:00" % (day, h) for h in range(24)]
            celsius = q.get("temperature_unit", [""])[0] == "celsius"
            return self.send(200, {"hourly": {"time": hours, "temperature_2m": [(10 if celsius else 50) + h * 0.3 for h in range(24)],
                                              "weather_code": [0] * 24}})
        if u.path == "/__meteo/geo":
            return self.send(200, {"results": [{"latitude": 41.0, "longitude": -70.0, "name": "Exampleton", "admin1_code": "MA", "country_code": "US"}]})
        if u.path == "/__osm/search":
            return self.send(200, [{"lat": "42.36", "lon": "-71.06", "name": "Example Deli", "display_name": "Example Deli, Exampleton"}])
        if u.path == "/__osm/reverse":
            return self.send(200, {"name": "", "address": {"suburb": "Example Square", "city": "Exampleton"}})
        if u.path.startswith("/kidpix/sticker-svg/"):
            # (where the fork kept them until December 2026: gone, with or without the plugin)
            STATE.setdefault("stickers_old_path", []).append(u.path)
            return self.send(404, raw=b"404 page not found", ctype="text/plain")
        if u.path == "/api/extensions" or u.path.startswith("/api/extensions/"):
            # (the fork's extensions: public, no sign-in. Kid Pix is its plugin; its files' address has the upload's revision)
            if STATE.get("extensions_off") or not (STICKERS or "--extensions" in sys.argv):
                if "--web-app" in sys.argv:
                    # (upstream Memos: its web app's page for any path it doesn't know)
                    return self.send(200, raw=b"<!doctype html><html><head><title>Memos</title></head><body></body></html>", ctype="text/html")
                return self.send(404, raw=b"404 page not found", ctype="text/plain")
            rev = STATE.get("plugin_revision", "r1-0a1b2c")
            if u.path == "/api/extensions":
                STATE["extensions_asked"] = STATE.get("extensions_asked", 0) + 1
                found = [{"kind": "theme", "revision": "t1", "size": 10, "files": 2, "installedTs": 1, "manifest": {"kind": "theme", "id": "sample", "name": "Sample", "version": "1.0.0"}}]
                if STICKERS and not STATE.get("plugin_other"):
                    found.append({"kind": "plugin", "revision": rev, "size": 1000, "files": 940, "installedTs": 1,
                                  "manifest": {"kind": "plugin", "id": "kidpix", "name": "Kid Pix", "version": "1.0.0", "script": "plugin.js"}})
                elif STATE.get("plugin_other"):
                    found.append({"kind": "plugin", "revision": rev, "size": 5, "files": 2, "installedTs": 1,
                                  "manifest": {"kind": "plugin", "id": "sample-paint", "name": "Sample Paint", "version": "1.0.0", "script": "plugin.js"}})
                return self.send(200, {"extensions": found})
            prefix = "/api/extensions/plugin/files/" + rev + "/library/sticker-svg/"
            if not STICKERS or not u.path.startswith(prefix):
                # (another revision's address: that upload is gone)
                return self.send(404, raw=b"not found", ctype="text/plain")
            rest = u.path[len(prefix):]
            STATE.setdefault("stickers_fetched", []).append(rest)
            if rest == "index.json":
                return self.send(200, STICKER_INDEX)
            for cat in STICKER_INDEX["categories"]:
                for it in cat["items"]:
                    if it["file"] == rest:
                        return self.send(200, raw=sticker_svgz(it["width"], it["height"], STICKER_COLOURS[cat["slug"]]), ctype="application/gzip")
            return self.send(404, raw=b"404 page not found", ctype="text/plain")
        if u.path.startswith("/api/immich/"):
            if not (IMMICH or JOURNAL):  # (stock Memos: no such address)
                return self.send(404, raw=b"404 page not found", ctype="text/plain")
            if not self.authed():
                return
            rest = u.path[len("/api/immich"):]
            if rest == "/connection":
                return self.send(200, {"configured": IMMICH, "url": "https://photos.example.com" if IMMICH else ""})
            if not IMMICH:
                return self.send(404, {"message": "connect Immich in Settings first"})
            if rest == "/albums":
                return self.send(200, [{"id": a["id"], "name": a["name"], "photoCount": len(a["photos"]),
                                        "thumbnailPhotoId": a["photos"][0]} for a in IMMICH_ALBUMS])
            if rest == "/photos":
                q = parse_qs(u.query)
                album = q.get("album", [""])[0]
                ids = []
                for a in IMMICH_ALBUMS:
                    if not album or a["id"] == album:
                        ids += a["photos"]
                nxt = q.get("next", [""])[0]
                page = int(nxt[2:]) if nxt.startswith("p:") else 1
                chunk = ids[(page - 1) * 60: page * 60]
                return self.send(200, {"photos": [IMMICH_PHOTOS[i] for i in chunk],
                                       "next": ("p:%d" % (page + 1)) if page * 60 < len(ids) else ""})
            m = re.match(r"^/photos/([0-9a-f-]+)/(thumbnail|preview|original)$", rest)
            if m and m.group(1) in IMMICH_PHOTOS:
                STATE.setdefault("immich_fetched", []).append(m.group(2) + " " + m.group(1))
                return self.send(200, ctype="image/jpeg", raw=TEST_JPEG)
            return self.send(404, {"message": "not found"})
        if u.path == "/api/journal/settings":
            if not JOURNAL:  # (stock Memos: its web page, or no such address)
                return self.send(404, raw=b"404 page not found", ctype="text/plain")
            if not self.authed():
                return
            return self.send(200, JOURNAL_SETTINGS)
        p = self.api(u.path)
        if p is None:
            return self.missing(u)
        if p == "/instance/profile":
            # (public, as Memos' is: what its AI does for users)
            return self.send(200, {"version": "26.12.0", "aiFeatures": {"transcription": False, "tagSuggestions": AI, "semanticSearch": AI}})
        if not self.authed():
            return
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        if p == "/memos:semanticSearch":
            if not AI:
                return self.send(400, {"code": 9, "message": "semantic search is not enabled"})
            STATE["ai_searches"] = STATE.get("ai_searches", 0) + 1
            if AI_LIMIT is not None and STATE["ai_searches"] > AI_LIMIT:
                return self.send(429, {"code": 8, "message": "rate limit exceeded"})
            question = q.get("query") or ""
            if not 1 <= len(question) <= 1024:
                return self.send(400, {"code": 3, "message": "query must be 1 to 1024 characters"})
            ok = matcher(q.get("filter"))
            if ok is None:
                return self.send(400, {"code": 3, "message": "invalid filter"})
            want = q.get("state") or "NORMAL"
            scored = [(ai_score(question, m["content"]), m) for m in STATE["memos"] if m["state"] == want and ok(m) and not m.get("parent")]
            items = [m for sc, m in sorted(scored, key=lambda x: -x[0]) if sc > 0]
            size = min(int(q.get("pageSize") or 50), 1000)
            start = int(q.get("pageToken") or 0)
            nxt = str(start + size) if start + size < len(items) else ""
            return self.send(200, {"memos": items[start:start + size], "nextPageToken": nxt})
        if p == "/auth/me":
            return self.send(200, {"user": {"name": "users/1", "username": "will", "displayName": "Will", "role": "HOST"}})
        if p == "/users/1/settings/TAGS":
            # Memos' Settings → Tags: a tag name or pattern and its label's colour (google.type.Color)
            return self.send(200, {"name": "users/1/settings/TAGS", "tagsSetting": {"tags": {
                "kindle": {"backgroundColor": {"red": 0.098, "green": 0.443, "blue": 0.761}},
                "project/.*": {"backgroundColor": {"red": 0.184, "green": 0.62, "blue": 0.267}},
                "secret": {"blurContent": True}}}})
        if p == "/users/1:getStats":
            counts = {}
            for m in STATE["memos"]:
                for t in m["tags"]:
                    counts[t] = counts.get(t, 0) + 1
            return self.send(200, {"name": "users/1", ("tagCounts" if MEMOS26 else "tagCount"): counts,
                                   "totalMemoCount": len(STATE["memos"])})
        if p == "/spaces" and SPACES:
            return self.send(200, {"spaces": SPACE_LIST, "nextPageToken": ""})
        one = re.fullmatch(r"/(memos/[\w\-]+)", p)
        if one:
            m = next((x for x in STATE["memos"] if x["name"] == one.group(1)), None)
            return self.send(200, m) if m else self.send(404, {"code": 5, "message": "memo not found"})
        mc = re.fullmatch(r"/memos/([^/]+)/comments", p)
        if mc:  # (Memos before 26.10)
            return self.send(200, {"memos": [m for m in STATE["memos"] if m.get("parent") == "memos/" + mc.group(1)]})
        if p == "/memos":
            ok = matcher(q.get("filter"))
            if ok is None:
                return self.send(400, {"code": 3, "message": "invalid filter"})
            # state: NORMAL (Memos' default) or ARCHIVED, as ListMemosRequest.state
            want = q.get("state") or "NORMAL"
            if want not in ("NORMAL", "ARCHIVED"):
                return self.send(400, {"code": 3, "message": "invalid state"})
            items = [m for m in STATE["memos"] if m["state"] == want and ok(m)]
            # orderBy: "pinned desc, create_time desc" (Memos' default) or other
            # fields of pinned, create_time, update_time, each asc or desc
            order = [o.split() for o in (q.get("orderBy") or "create_time desc").split(",") if o.strip()]
            fields = {"pinned": "pinned", "create_time": "createTime", "update_time": "updateTime"}
            for spec in reversed(order):
                if spec[0] not in fields:
                    return self.send(400, {"code": 3, "message": "invalid order_by: unsupported field " + spec[0]})
                desc = len(spec) > 1 and spec[1].lower() == "desc"
                items.sort(key=lambda m, f=fields[spec[0]]: m[f], reverse=desc)
            size = int(q.get("pageSize") or 10)
            start = int(q.get("pageToken") or 0)
            page = items[start:start + size]
            nxt = str(start + size) if start + size < len(items) else ""
            return self.send(200, {"memos": page, "nextPageToken": nxt})
        return self.send(404, {"message": "not found"})

    def do_POST(self):
        u = urlparse(self.path)
        self.note(u)
        if u.path == "/__reset":
            STATE["memos"].clear(); STATE["log"].clear(); STATE["files"].clear(); STATE["loose"].clear(); STATE["next"] = 1
            if "sample=1" in u.query:
                sample()
            return self.send(200, {})
        if u.path == "/__offline":
            STATE["offline"] = "on=1" in u.query
            return self.send(200, {})
        if u.path == "/__extensions":
            # (a new upload of the plugin: ?revision=…; another plugin in its place: ?other=1; no extensions at all: ?off=1)
            q = parse_qs(u.query, keep_blank_values=True)
            if "revision" in q:
                STATE["plugin_revision"] = q["revision"][0]
            if "other" in q:
                STATE["plugin_other"] = q["other"][0] == "1"
            if "off" in q:
                STATE["extensions_off"] = q["off"][0] == "1"
            return self.send(200, {})
        if u.path == "/__sso":
            for name in ("deny", "refuse"):
                if name + "=" in u.query:
                    SSO_STATE[name] = (name + "=1") in u.query
            return self.send(200, {})
        if STATE["offline"]:
            self.close_connection = True
            return
        if u.path == "/__transcript":
            q = parse_qs(u.query, keep_blank_values=True)
            if "text" in q:
                STATE["transcript"] = q["text"][0]
            if "busy" in q:
                STATE["transcribe_busy"] = q["busy"][0] == "1"
            return self.send(200, {})
        if u.path == "/api/ai:transcribe":
            if "--transcribe" not in sys.argv and "--transcribe-off" not in sys.argv:  # (stock Memos: no such address)
                return self.send(404, raw=b"404 page not found", ctype="text/plain")
            if not self.authed():
                return
            audio = (self.body() or {}).get("audio") or {}
            try:
                data = base64.b64decode(audio.get("content") or "", validate=True)
            except ValueError:
                return self.send(400, {"code": 3, "message": "audio content is required"})
            wav = data[:4] == b"RIFF" and data[8:12] == b"WAVE" and len(data) >= 44
            rate = struct.unpack("<I", data[24:28])[0] if wav else 0
            channels = struct.unpack("<H", data[22:24])[0] if wav else 0
            declared = struct.unpack("<I", data[40:44])[0] if wav else 0
            STATE.setdefault("transcribed", []).append({
                "filename": audio.get("filename"), "type": audio.get("contentType"), "bytes": len(data), "wav": wav, "rate": rate,
                "channels": channels, "data_bytes": declared, "seconds": round(declared / 2 / rate, 2) if rate else 0})
            if not data:
                return self.send(400, {"code": 3, "message": "audio content is required"})
            if "--transcribe-off" in sys.argv:
                return self.send(400, {"code": 9, "message": "transcription is not configured"})
            if STATE.get("transcribe_busy"):
                return self.send(429, {"code": 8, "message": "too many requests"})
            if audio.get("contentType") not in ("audio/wav", "audio/x-wav", "audio/webm", "audio/mp4", "audio/ogg", "audio/mpeg"):
                return self.send(400, {"code": 3, "message": 'audio content type "%s" is not supported' % audio.get("contentType")})
            return self.send(200, {"text": STATE.get("transcript", "Buy oat milk, and call the vet about Biscuit.")})
        if u.path == "/api/flashcards/choices":
            if not FLASHCARDS:  # (stock Memos: no such address)
                return self.send(404, raw=b"404 page not found", ctype="text/plain")
            if not self.authed():
                return
            req = self.body() or {}
            name = req.get("memo", "")
            wanted = set(q for q in (req.get("questions") or []) if isinstance(q, str))
            memo = next((m for m in STATE["memos"] if m["name"] == name), None)
            STATE.setdefault("flashcard_choices", []).append(name)
            if memo is None:
                return self.send(404, {"message": "memo not found"})
            cards = flashcards_of(memo["content"])
            out = []
            cards = [(q,) + split_answer(a) for (q, a) in cards]
            if wanted:  # (the fork's PR #61: only the quiz's cards; the others' answers still serve as wrong ones)
                STATE.setdefault("flashcard_questions", []).append(sorted(wanted))
            for k, (q, a, note) in enumerate(cards):
                others = [b for (_q, b, _n) in cards if b != a][:3]
                others += ["None of these", "All of these", "Neither"][:3 - len(others)]
                if not wanted or q in wanted:
                    out.append({"question": q, "answer": a, "note": note, "wrong": others})
            return self.send(200, {"cards": out})
        p = self.api(u.path)
        if p is None:
            return self.missing(u)
        if SSO and PREFIX == "/api" and p in ("/auth/signin", "/users/1/personalAccessTokens", "/auth/signout"):
            return self.sso(p, self.body())
        if not self.authed():
            return
        if p == "/ai:suggestTags":
            if not AI:
                return self.send(400, {"code": 9, "message": "tag suggestions are not enabled"})
            b = self.body()
            content = b.get("content") or ""
            have = ai_words(content)
            already = set(re.findall(r"#([\w/-]+)", content))
            tags = [t for t in (b.get("candidateTags") or []) if t.lower() in have and t not in already][:3]
            if not tags:
                longest = sorted(have, key=lambda w: (-len(w), w))
                tags = longest[:1]
            STATE.setdefault("ai_tag_asks", []).append(len(content))
            return self.send(200, {"tags": tags})
        if p == "/memos":
            b = self.body()
            # (Memos checks only the length: a note can be just its attachments)
            if len(b.get("content") or "") > 8192:
                return self.send(400, {"code": 3, "message": "content too long"})
            if "space" in b and not SPACES:
                return self.send(400, {"code": 3, "message": 'proto: (line 1:2): unknown field "space"'})
            vis = b.get("visibility") or "PRIVATE"
            space = b.get("space") or None
            if space and not own_space(space):
                return self.send(403, {"code": 7, "message": "not a member of the space"})
            if vis == "SPACE" and not space:
                return self.send(400, {"code": 3, "message": "SPACE visibility requires a space"})
            # attachments sent before (unlinked): the note is made with them
            linked = []
            for r in b.get("attachments") or []:
                a = STATE["loose"].pop(r.get("name"), None)
                if a is None:
                    return self.send(404, {"code": 5, "message": "attachment not found: " + str(r.get("name"))})
                linked.append(a)
            if FORK:
                uid = unbound_picture(b.get("content") or "", linked)
                if uid:
                    for a in linked:
                        STATE["loose"][a["name"]] = a
                    return self.send(400, {"code": 9, "message": "managed image attachment %s must be bound to the memo" % uid})
            parent = b.get("parent") or None
            if parent and not any(x["name"] == parent for x in STATE["memos"]):
                return self.send(404, {"code": 5, "message": "parent memo not found"})
            m = add(b.get("content") or "", visibility=vis, space=space)
            if parent:  # (a comment: newer Memos and the fork list it with the notes, its parent set)
                m["parent"] = parent
            loc = b.get("location")
            if isinstance(loc, dict):  # (a journal entry's place: Memos keeps it as the note's location)
                m["location"] = {"placeholder": str(loc.get("placeholder", "")), "latitude": loc.get("latitude"), "longitude": loc.get("longitude")}
            for a in linked:
                a["memo"] = m["name"]
                m["attachments"].insert(0, a)
            return self.send(200, m)
        mc = re.fullmatch(r"/memos/([^/]+)/comments", p)
        if mc:  # (Memos before 26.10: a note's comments address)
            parent = "memos/" + mc.group(1)
            if not any(x["name"] == parent for x in STATE["memos"]):
                return self.send(404, {"code": 5, "message": "memo not found"})
            b = self.body()
            m = add(b.get("content") or "", visibility=b.get("visibility") or "PRIVATE")
            m["parent"] = parent
            return self.send(200, m)
        if p == "/attachments:upload":
            b = self.body()
            try:
                chunk = base64.b64decode(b.get("data") or "", validate=True)
            except ValueError:
                return self.send(400, {"code": 3, "message": "data is not base64"})
            if b.get("spec"):
                spec = b["spec"]
                if spec.get("replace_attachment") and OLD_UPLOAD:
                    return self.send(400, {"code": 3, "message": "unknown field \"replace_attachment\" in memos.api.v1.UploadAttachmentSpec"})
                target = spec.get("replace_attachment")
                if target:
                    if not any(a["name"] == target for m in STATE["memos"] for a in m["attachments"]):
                        return self.send(404, {"code": 5, "message": "attachment not found"})
                    if target.split("/")[-1].startswith("foreign"):
                        return self.send(403, {"code": 7, "message": "permission denied"})
                with LOCK:
                    uid = "up%d" % STATE["next"]
                    STATE["next"] += 1
                UPLOADS[uid] = {"spec": spec, "data": b""}
            else:
                uid = b.get("upload_id")
                if uid not in UPLOADS:
                    return self.send(404, {"code": 5, "message": "upload not found"})
            up = UPLOADS[uid]
            if int(b.get("write_offset") or 0) != len(up["data"]):
                return self.send(400, {"code": 3, "message": "write_offset is not the committed size"})
            up["data"] += chunk
            res = {"uploadId": uid, "committedSize": str(len(up["data"])), "maxChunkSize": 2 << 20}
            if b.get("finish_write"):
                spec, att = up["spec"], up["spec"].get("attachment") or {}
                target = spec.get("replace_attachment")
                if target:
                    for m in STATE["memos"]:
                        for a in m["attachments"]:
                            if a["name"] == target:
                                STATE["files"][target.split("/")[-1]] = up["data"]
                                a["filename"], a["type"], a["size"] = att.get("filename", a["filename"]), att.get("type", a["type"]), str(len(up["data"]))
                                res["attachment"] = a
                                # (its updated time is now: Memos lists it first)
                                m["attachments"].remove(a)
                                m["attachments"].insert(0, a)
                                break
                else:
                    with LOCK:
                        new_uid = spec.get("attachment_id") or ("att%d" % STATE["next"])
                        STATE["next"] += 1
                    a = attachment(new_uid, att.get("filename", "file"), att.get("type", "application/octet-stream"), up["data"])
                    m = next((x for x in STATE["memos"] if x["name"] == att.get("memo")), None)
                    if m is not None:
                        a["memo"] = m["name"]
                        m["attachments"].insert(0, a)  # (Memos lists a note's attachments newest first)
                    res["attachment"] = a
                del UPLOADS[uid]
            return self.send(200, res)
        if p == "/attachments":
            b = self.body()
            if not b.get("filename") or not b.get("type"):
                return self.send(400, {"code": 3, "message": "filename and type are required"})
            try:
                data = base64.b64decode(b.get("content") or "", validate=True)
            except ValueError:
                return self.send(400, {"code": 3, "message": "content is not base64"})
            memo = None
            if b.get("memo"):
                memo = next((x for x in STATE["memos"] if x["name"] == b["memo"]), None)
                if memo is None:
                    return self.send(404, {"code": 5, "message": "memo not found: " + b["memo"]})
            with LOCK:
                uid = "att%d" % STATE["next"]
                STATE["next"] += 1
            a = attachment(uid, b["filename"], b["type"], data)
            if memo is not None:
                a["memo"] = memo["name"]
                memo["attachments"].insert(0, a)  # (Memos lists a note's attachments newest first)
            else:
                STATE["loose"][a["name"]] = a  # (not a note's yet: a note made later can have it)
            return self.send(200, a)
        return self.send(404, {"message": "not found"})

    def sso(self, p, b):
        if p == "/auth/signin":
            cred = b.get("ssoCredentials") if isinstance(b.get("ssoCredentials"), dict) else None
            if not cred:
                return self.send(400, {"code": 3, "message": "invalid credentials"})
            if cred.get("identityProvider") != "identity-providers/authentik":
                return self.send(400, {"code": 3, "message": "identity provider not found"})
            grant = SSO_CODES.pop(str(cred.get("code")), None)
            proof = base64.urlsafe_b64encode(hashlib.sha256(str(cred.get("codeVerifier") or "").encode()).digest()).decode().rstrip("=")
            if not grant or grant["redirect_uri"] != cred.get("redirectUri") or grant["challenge"] != proof:
                return self.send(500, {"code": 13, "message": "failed to exchange token, error: invalid_grant"})
            access, refresh = "sess-" + secrets.token_urlsafe(18), secrets.token_urlsafe(18)
            SSO_SESSIONS[access] = refresh
            SSO_STATE["open"] += 1
            body = json.dumps({"user": {"name": "users/1", "username": "will", "displayName": "Will", "role": "HOST"},
                               "accessToken": access, "accessTokenExpireTime": "2030-01-01T00:15:00Z"}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Set-Cookie", "memos_refresh=%s; Path=/; Expires=Wed, 01 Jan 2031 00:00:00 GMT; HttpOnly; SameSite=Lax" % refresh)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        a = self.headers.get("Authorization", "")
        access = a[7:] if a.startswith("Bearer ") else ""
        if access not in SSO_SESSIONS:
            return self.send(401, {"code": 16, "message": "Unauthenticated"})
        if p == "/users/1/personalAccessTokens":
            if SSO_STATE["refuse"]:
                return self.send(403, {"code": 7, "message": "permission denied"})
            token = "memos_pat_" + secrets.token_urlsafe(18)
            SSO_TOKENS.add(token)
            SSO_STATE["made"].append(str(b.get("description") or ""))
            return self.send(200, {"personalAccessToken": {"name": "users/1/personalAccessTokens/%d" % len(SSO_TOKENS),
                                                           "description": b.get("description") or "", "createTime": "2026-01-01T00:00:00Z"},
                                   "token": token})
        # /auth/signout: the session whose refresh cookie came along is ended
        cookie = self.headers.get("Cookie") or ""
        if SSO_SESSIONS.get(access) and ("memos_refresh=" + SSO_SESSIONS[access]) in cookie:
            SSO_SESSIONS[access] = None
            SSO_STATE["open"] -= 1
            SSO_STATE["ended"] += 1
        return self.send(200, {})

    def do_PATCH(self):
        u = urlparse(self.path)
        self.note(u)
        if STATE["offline"]:
            self.close_connection = True
            return
        p = self.api(u.path)
        if p is None:
            return self.missing(u)
        if not self.authed():
            return
        ma = re.fullmatch(r"/(memos/[\w\-]+)/attachments", p)
        if ma:
            # SetMemoAttachments: the note's attachments, in the order given (Memos sets
            # their updated times so they're listed that way); left out: unlinked
            m = next((x for x in STATE["memos"] if x["name"] == ma.group(1)), None)
            if not m:
                return self.send(404, {"code": 5, "message": "memo not found"})
            b = self.body()
            by_name = {a["name"]: a for a in m["attachments"]}
            order = []
            for r in b.get("attachments") or []:
                a = by_name.get(r.get("name"))
                if a is None:
                    return self.send(404, {"code": 5, "message": "attachment not found: " + str(r.get("name"))})
                order.append(a)
            m["attachments"] = order
            return self.send(200, {})
        mm = re.fullmatch(r"/(memos/[\w\-]+)", p)
        if not mm:
            return self.send(404, {"message": "not found"})
        m = next((x for x in STATE["memos"] if x["name"] == mm.group(1)), None)
        if not m:
            return self.send(404, {"code": 5, "message": "memo not found"})
        mask = parse_qs(u.query).get("updateMask", [""])[0]
        if not mask:
            return self.send(400, {"code": 3, "message": "update mask is required"})
        b = self.body()
        if "space" in b and not SPACES:
            return self.send(400, {"code": 3, "message": 'proto: (line 1:2): unknown field "space"'})
        fields = mask.split(",")
        # placement and visibility are checked together (Memos' UpdateMemo)
        next_space, next_vis = m.get("space"), m["visibility"]
        if "space" in fields:
            next_space = b.get("space") or None
            if next_space and not own_space(next_space):
                return self.send(403, {"code": 7, "message": "not a member of the space"})
        if "visibility" in fields:
            next_vis = b.get("visibility")
        if next_vis == "SPACE" and not next_space:
            return self.send(400, {"code": 3, "message": "SPACE visibility requires a space"})
        if m["visibility"] == "SPACE" and next_space != m.get("space") and "visibility" not in fields:
            return self.send(400, {"code": 3, "message": "moving a memo with SPACE visibility requires an explicit visibility update"})
        for field in fields:
            if field == "content":
                if FORK and unbound_picture(b.get("content", m["content"]), m["attachments"]):
                    return self.send(400, {"code": 9, "message": "managed image attachment %s must be bound to the memo"
                                           % unbound_picture(b.get("content", m["content"]), m["attachments"])})
                m["content"] = b.get("content", m["content"])
                m["tags"] = tags_of(m["content"])
                m["property"]["hasTaskList"] = "- [" in m["content"]
            elif field == "visibility":
                if b.get("visibility") not in ("PRIVATE", "PROTECTED", "PUBLIC") + (("SPACE",) if SPACES else ()):
                    return self.send(400, {"code": 3, "message": "invalid visibility"})
                m["visibility"] = b["visibility"]
            elif field == "space" and SPACES:
                if next_space:
                    m["space"] = next_space
                else:
                    m.pop("space", None)
            elif field == "pinned":
                m["pinned"] = bool(b.get("pinned"))
            elif field == "state":
                if b.get("state") not in ("NORMAL", "ARCHIVED"):
                    return self.send(400, {"code": 3, "message": "invalid state"})
                m["state"] = b["state"]
            else:
                return self.send(400, {"code": 3, "message": "unsupported update mask: " + field})
        m["updateTime"] = iso(datetime.now(timezone.utc))
        return self.send(200, m)


def _delete(self):
    u = urlparse(self.path)
    self.note(u)
    if STATE["offline"]:
        self.close_connection = True
        return
    p = self.api(u.path)
    if p is None:
        return self.missing(u)
    if not self.authed():
        return
    md = re.fullmatch(r"/(memos/[\w\-]+)", p)
    if md:
        # DeleteMemo: the note and its attachments
        m = next((x for x in STATE["memos"] if x["name"] == md.group(1)), None)
        if not m:
            return self.send(404, {"code": 5, "message": "memo not found"})
        STATE["memos"].remove(m)
        for a in m["attachments"]:
            STATE["files"].pop(a["name"].split("/")[-1], None)
        return self.send(200, {})
    mm = re.fullmatch(r"/(attachments/[\w\-]+)", p)
    if not mm:
        return self.send(404, {"message": "not found"})
    for m in STATE["memos"]:
        for a in list(m["attachments"]):
            if a["name"] == mm.group(1):
                m["attachments"].remove(a)
                STATE["files"].pop(mm.group(1).split("/")[-1], None)
                return self.send(200, {})
    if STATE["loose"].pop(mm.group(1), None) is not None:
        STATE["files"].pop(mm.group(1).split("/")[-1], None)
        return self.send(200, {})
    return self.send(404, {"code": 5, "message": "attachment not found"})


H.do_DELETE = _delete

if SAMPLE:
    sample()
if "--many" in sys.argv:
    for i in range(int(sys.argv[sys.argv.index("--many") + 1])):
        add(("Journal entry %d. " % (i + 1)) + "Walked the ridge trail and wrote it all down. " * 40
            + "\n\n- [ ] follow up\n\n#journal", ago=timedelta(days=10 + i))
if "--pictures" in sys.argv:
    def noise_png(kb):
        """A gray picture of about `kb` kilobytes: noise, which doesn't pack."""
        side = max(8, int((kb * 1024) ** 0.5))
        rows = b"".join(b"\0" + os.urandom(side) for _y in range(side))
        def chunk(t, d):
            return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
        return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 0, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b""))
    at = sys.argv.index("--pictures")
    for i in range(int(sys.argv[at + 1])):
        add("Photo %d from the trip. #photos" % (i + 1), ago=timedelta(seconds=30 + i), attachments=[
            attachment("big%d" % (i + 1), "photo-%d.png" % (i + 1), "image/png", noise_png(int(sys.argv[at + 2])))])
srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
print("mock memos on", srv.server_address[1], flush=True)
srv.serve_forever()
