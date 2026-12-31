"""The hub's packs of pictures, other than stickers, that a GZreader joined to
this hub can download: the paper packs (pages to draw and write on), the
wallpaper packs (pictures behind Home and the tabs) and the ornament packs
(things standing on the bookshelves: a PNG in greys with transparency, its
`tile` its colour picture, and `tall`, `season`, `when` and `key` as GZreader's
own have them, kept in the picture's `meta`).

An ornament's season (when it stands on the shelves, unless ticked by hand on the Kindle) is changed on the
Ornaments page, and new ones are uploaded with one (`set_season`, `season_of`, `season_words`).

A manager edits them on the portal's Papers and Wallpapers pages (static/pictures.js), as the
Stickers page edits the stickers (gzhub/stickers.py, whose words and checks
this follows): new packs, pictures uploaded, names, the order of the pictures
and of the packs, pictures and packs removed. A pack of your own is how your
own backgrounds reach every Kindle of the hub. GZreader's own packs
(gzhub/paper_packs/, the same files GZreader's site has) are put in the first
time the hub starts; "Put GZreader's packs back" adds again the ones that are
gone.

Devices read a library as they read GZreader's site (the same shapes):

    GET /api/v1/<kind>/index.json   { version, rev, packs: [ { slug, name, tint, edge, items: [ { id, name, type, w, h, tile } ] } ] }
    GET /api/v1/<kind>/files/<id>.<type>

A picture's id is the first 16 hex digits of its file's SHA-256; a Kindle
keeps a file only when that matches. `tile` is the id of a small PNG among
the files (what the Kindle's window shows for the picture), when it has one.
`rev` goes up with every change and each check-in's answer carries it.

A pack is the household's or one person's own, as the stickers' are
(gzhub/stickers.py: `scope`, `set_owner`): a person's own reach only their
Kindles, and a member's page shows only theirs.

What's uploaded is checked before it's kept: a PNG or (wallpapers) a JPEG by
its header, its size and its sides. The page makes a photo fit in the browser
first (a page's size and few greys; a screen's size for a wallpaper): the hub
itself changes no picture. A Paper book is a PDF kept byte for byte.
Poppler checks it and renders a small cover for both pickers.
"""
import json
import os
import re
import struct
import subprocess
import threading

from .stickers import MAX_OWN_PACKS, PALETTE, PNG, Refused, clean, file_id, name_from_file, png_size, scope_where, slugify  # noqa: F401

# what each kind of library holds
KINDS = {
    "papers": {
        "noun": "page", "nouns": "pages", "folder": "paper_packs", "site": "papers", "types": ("png",),
        "max_bytes": 700 * 1024, "max_side": 1440, "max_items": 60, "max_packs": 40, "max_total": 96 * 1024 * 1024,
        "why_big": "A page can be 700 kB at most.", "why_side": "A page can be 1440 pixels a side at most.", "builtin": True,
    },
    "wallpapers": {
        "noun": "wallpaper", "nouns": "wallpapers", "folder": "wallpaper_packs", "site": "wallpapers", "types": ("jpg", "png"),
        "max_bytes": 1000 * 1024, "max_side": 4096, "max_items": 40, "max_packs": 40, "max_total": 96 * 1024 * 1024,
        "why_big": "A wallpaper can be 1000 kB at most.", "why_side": "A wallpaper can be 4096 pixels a side at most.",
    },
    "ornaments": {
        "noun": "ornament", "nouns": "ornaments", "folder": "ornament_packs", "site": "ornaments", "types": ("png",),
        "max_bytes": 512 * 1024, "max_side": 1024, "max_items": 60, "max_packs": 40, "max_total": 64 * 1024 * 1024,
        "why_big": "An ornament can be 512 kB at most.", "why_side": "An ornament can be 1024 pixels a side at most.", "extras": True,
    },
}
SAFE_KEY = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")


def drawing_tags(value):
    """Memos tag names, separated by a space. None inherits, an empty string opts out."""
    if value is None or value == "":
        return value
    if not isinstance(value, str) or len(value) > 512:
        raise Refused("Enter up to eight short tags.")
    tags = []
    for word in re.split(r"[,\s]+", value.strip()):
        if not word:
            continue
        tag = word.removeprefix("#")
        if not re.fullmatch(r"[\w/-]+", tag) or tag.endswith("-") or not re.search(r"\w", tag):
            raise Refused("Use letters, numbers, underscores, hyphens or / in a tag.")
        if tag not in tags:
            tags.append(tag)
    names = " ".join(tags)
    if not names:
        raise Refused("Enter a tag or choose No tags.")
    if len(tags) > 8 or len(names.encode("utf-8")) > 160:
        raise Refused("Use up to eight tags and keep the names under 160 bytes together.")
    return names


def extras(item):
    """An ornament's extras, checked: { tall (0.2–1), season ([month, day, month, day]), when, key }, only those it has."""
    out = {}
    tall = item.get("tall")
    if isinstance(tall, (int, float)) and not isinstance(tall, bool) and 0.2 <= tall <= 1:
        out["tall"] = float(tall)
    season = item.get("season")
    if (isinstance(season, list) and len(season) == 4 and all(isinstance(n, int) and not isinstance(n, bool) for n in season)
            and 1 <= season[0] <= 12 and 1 <= season[2] <= 12 and 1 <= season[1] <= 31 and 1 <= season[3] <= 31):
        out["season"] = season
        if isinstance(item.get("when"), str) and clean(item["when"]):
            out["when"] = clean(item["when"])[:60]
    if isinstance(item.get("key"), str) and SAFE_KEY.fullmatch(item["key"]):
        out["key"] = item["key"]
    return out
# an ornament's season (the owner, 2026-12-20: "Allow changing the date for seasonal ornaments in the hub and enable
# adding new seasonal ornaments with dates"): from a day to a day, inclusive, as a Kindle reads it
# (gzreader_shelftheme.lua's inSeason: it may run over New Year); its words made from the dates
MONTHS = ("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December")
DAYS = (31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)


def season_of(value):
    """A season as sent: [from month, day, to month, day] (each a real day; 29 February is one), or None for all year
    (None, or an empty list). Raises Refused for anything else."""
    if value is None or value == []:
        return None
    if (isinstance(value, list) and len(value) == 4 and all(isinstance(n, int) and not isinstance(n, bool) for n in value)
            and 1 <= value[0] <= 12 and 1 <= value[2] <= 12 and 1 <= value[1] <= DAYS[value[0] - 1] and 1 <= value[3] <= DAYS[value[2] - 1]):
        return list(value)
    raise Refused("That isn't a season: a day it starts and a day it ends.")


def season_words(season):
    """A season in words: "20 November to 6 January", "25 December", "October", "June to August"."""
    m1, d1, m2, d2 = season
    if (m1, d1) == (m2, d2):
        return "%d %s" % (d1, MONTHS[m1 - 1])
    if d1 == 1 and d2 == DAYS[m2 - 1]:
        return MONTHS[m1 - 1] if m1 == m2 else "%s to %s" % (MONTHS[m1 - 1], MONTHS[m2 - 1])
    return "%d %s to %d %s" % (d1, MONTHS[m1 - 1], d2, MONTHS[m2 - 1])


TYPES = {"png": "image/png", "jpg": "image/jpeg", "pdf": "application/pdf"}
MAX_BOOK = 24 * 1024 * 1024
MAX_BOOKS = 256 * 1024 * 1024  # separate from the allowance for pictures
BOOK_TOO_BIG = "A PDF book can be 24 MB at most."
_cover_lock = threading.Lock()
OWN_SHARE = 4  # one person's own pictures of a kind can be a quarter of what the hub keeps of it
JPEG = b"\xff\xd8\xff"
MAX_TILE = 200 * 1024
TILE_SIDE = 400
FILE = re.compile(r"([0-9a-f]{16})\.(png|jpg|pdf)")


def book_cover(data):
    """Check a book and render only its cover. Never rewrite the PDF or send it elsewhere."""
    if len(data) > MAX_BOOK:
        raise Refused(BOOK_TOO_BIG)
    if not data.startswith(b"%PDF-") or b"%%EOF" not in data[-1024:]:
        raise Refused("Choose a complete PDF file.")

    def run(*args):
        try:
            return subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  timeout=20, check=True, env={"PATH": os.defpath, "LC_ALL": "C"}).stdout
        except OSError:
            raise Refused("This hub needs Poppler (poppler-utils) to read PDF books.") from None
        except subprocess.SubprocessError:
            raise Refused("Can't open that book. Choose a readable PDF without a password.") from None

    with _cover_lock:
        info = run("pdfinfo", "-")
        if not re.search(rb"^Pages:\s+[1-9]", info, re.M) or re.search(rb"^Encrypted:\s+yes", info, re.M):
            raise Refused("Choose a PDF with pages and no password protection.")
        tile = run("pdftoppm", "-f", "1", "-l", "1", "-singlefile", "-scale-to", "240", "-png", "-")
    size = png_size(tile)
    if not size or max(size) > TILE_SIDE or len(tile) > MAX_TILE:
        raise Refused("Can't read the first page of this PDF.")
    return tile, size


def jpeg_size(data):
    """A JPEG's (width, height) from its first frame header, or None."""
    at = 2
    while at + 9 < len(data):
        if data[at] != 0xFF:
            return None
        kind = data[at + 1]
        if kind == 0xFF:
            at += 1
            continue
        size = struct.unpack(">H", data[at + 2:at + 4])[0]
        if 0xC0 <= kind <= 0xCF and kind not in (0xC4, 0xC8, 0xCC):
            height, width = struct.unpack(">HH", data[at + 5:at + 9])
            return (width, height) if width and height else None
        if size < 2:
            return None
        at += 2 + size
    return None


BUILTIN_W, BUILTIN_H = 1113, 1440
BUILTIN_REF = re.compile(r"[A-Za-z0-9_:-]{1,64}")


def builtin_defaults(folder=None):
    """GZreader's own papers as packs (Paper, Planners, Health, Money; their groups the sub-packs), from
    gzhub/builtin_papers (tools/gzreader/make_builtin_papers.py): [ { slug, name, tint, edge, groups, builtin,
    items: [ { ref, name, group, tile } ] } ]. A Kindle draws these pages itself; the hub only arranges them."""
    folder = folder or os.path.join(os.path.dirname(os.path.abspath(__file__)), "builtin_papers")
    try:
        with open(os.path.join(folder, "index.json"), encoding="utf-8") as handle:
            index = json.load(handle)
        packs = []
        for pack in index["packs"]:
            items = []
            for item in pack["items"]:
                if not BUILTIN_REF.fullmatch(item.get("ref") or "") or not re.fullmatch(r"[0-9a-f]{16}", item.get("tile") or ""):
                    continue
                with open(os.path.join(folder, "tiles", item["tile"] + ".png"), "rb") as handle:
                    tile = handle.read()
                items.append({"ref": item["ref"], "name": clean(item["name"]) or item["ref"], "group": clean(item.get("group") or ""), "tile": tile})
            packs.append({"slug": slugify(pack["slug"]), "name": clean(pack["name"]) or pack["slug"], "tint": pack["tint"], "edge": pack["edge"],
                          "groups": [clean(g) for g in pack.get("groups") or [] if clean(g)], "builtin": True, "items": items})
        return packs
    except (OSError, ValueError, KeyError, TypeError):
        return []


def default_dir(kind):
    """Where GZreader's own packs of this kind are: in the image beside this file; in the repository, the site's copy."""
    here = os.path.dirname(os.path.abspath(__file__))
    for where in (os.path.join(here, KINDS[kind]["folder"]), os.path.join(here, "..", "..", "docs", KINDS[kind]["site"])):
        if os.path.isfile(os.path.join(where, "index.json")):
            return where
    return None


def defaults(kind, folder=None):
    """GZreader's own packs, read from `folder`: [ { slug, name, tint, edge, items: [ { name, data, tile } ] } ] (none when it isn't there)."""
    folder = folder or default_dir(kind)
    if not folder:
        return []
    try:
        with open(os.path.join(folder, "index.json"), encoding="utf-8") as handle:
            index = json.load(handle)
        packs = []
        for pack in index["packs"]:
            items = []
            for item in pack["items"]:
                if item.get("type") == "builtin" and KINDS[kind].get("builtin"):
                    # (one of GZreader's own pages in this pack: a Kindle draws it; the pack has its tile)
                    if not BUILTIN_REF.fullmatch(item.get("ref") or "") or not re.fullmatch(r"[0-9a-f]{16}", item.get("tile") or ""):
                        continue
                    with open(os.path.join(folder, "files", item["tile"] + ".png"), "rb") as handle:
                        items.append({"name": clean(item["name"]) or item["ref"], "ref": item["ref"], "tile": handle.read(),
                                      "group": clean(item.get("group") or "")})
                    continue
                if not FILE.fullmatch("%s.%s" % (item["id"], item["type"])) or item["type"] not in KINDS[kind]["types"]:
                    continue
                with open(os.path.join(folder, "files", "%s.%s" % (item["id"], item["type"])), "rb") as handle:
                    data = handle.read()
                tile = None
                if re.fullmatch(r"[0-9a-f]{16}", item.get("tile") or ""):
                    with open(os.path.join(folder, "files", item["tile"] + ".png"), "rb") as handle:
                        tile = handle.read()
                items.append({"name": clean(item["name"]) or "Page", "data": data, "tile": tile, "group": clean(item.get("group") or ""),
                              "meta": extras(item) if KINDS[kind].get("extras") else {}})
            packs.append({"slug": slugify(pack["slug"]), "name": clean(pack["name"]) or pack["slug"], "tint": pack["tint"], "edge": pack["edge"], "items": items,
                          "groups": [clean(g) for g in pack.get("groups") or [] if isinstance(g, str) and clean(g)]})
        return packs
    except (OSError, ValueError, KeyError, TypeError):
        return []


class Library:
    def __init__(self, db, kind, folder=None):
        from .subpacks import Subpacks
        self.db = db
        self.kind = kind
        self.what = KINDS[kind]
        self.folder = folder
        self.groups = Subpacks(db, "picture_groups", "pictures", lambda pack_id: self.pack(pack_id) is not None, self.bump)
        from .subpacks import ensure_column
        ensure_column(db, "pictures", "meta")  # (an ornament's tall, season, when and key: JSON text)
        with db.lock:
            if self.meta("seeded") is None:
                self.restore()
                self.set_meta("seeded", "1")
            if self.what.get("builtin") and self.meta("builtin_seeded") is None:
                # (GZreader's own papers, first: on a new hub, and on one from before they were packs)
                if self.restore(builtin_only=True):
                    first = [pack["id"] for pack in self.packs() if pack["origin"] == "gzreader-builtin"]
                    self.order_packs(first + [pack["id"] for pack in self.packs() if pack["id"] not in first])
                self.set_meta("builtin_seeded", "1")
            if self.what.get("builtin"):
                self.add_new_pages()

    # ------------------------------------------------------------ plumbing
    def meta(self, key):
        row = self.db.one("SELECT value FROM meta WHERE key = ?", ("%s_%s" % (self.kind, key),))
        return row["value"] if row else None

    def set_meta(self, key, value):
        self.db.run("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", ("%s_%s" % (self.kind, key), str(value)))

    def rev(self):
        return int(self.meta("rev") or 0)

    def bump(self):
        self.set_meta("rev", self.rev() + 1)

    def pack(self, pack_id, scope=None):
        """Pack `pack_id` of this kind when `scope` sees it (stickers.scope_where), or None."""
        if not isinstance(pack_id, int) or isinstance(pack_id, bool):
            return None
        where, args = scope_where(scope)
        return self.db.one("SELECT * FROM picture_packs WHERE id = ? AND kind = ? AND " + where, (pack_id, self.kind) + args)

    def picture(self, picture_id, scope=None):
        if not isinstance(picture_id, int) or isinstance(picture_id, bool):
            return None
        where, args = scope_where(scope, "k.owner")
        return self.db.one("SELECT p.id, p.pack_id, p.pos, p.name, p.type, p.w, p.h, p.file, p.tile_file FROM pictures p JOIN picture_packs k ON k.id = p.pack_id "
                           "WHERE p.id = ? AND k.kind = ? AND " + where, (picture_id, self.kind) + args)

    def packs(self, scope=None):
        where, args = scope_where(scope)
        return self.db.all("SELECT * FROM picture_packs WHERE kind = ? AND %s ORDER BY pos, id" % where, (self.kind,) + args)

    def owners_packs(self, owner):
        """How many packs of this kind `owner` has (None: the household)."""
        if owner is None:
            return self.db.one("SELECT COUNT(*) AS n FROM picture_packs WHERE kind = ? AND owner IS NULL", (self.kind,))["n"]
        return self.db.one("SELECT COUNT(*) AS n FROM picture_packs WHERE kind = ? AND owner = ?", (self.kind, owner))["n"]

    def check_group(self, group_id, scope):
        """Raises Refused unless sub-pack `group_id` is in a pack `scope` may change."""
        group = self.groups.get(group_id)
        if not group or not self.pack(group["pack_id"], scope):
            raise Refused("That sub-pack is gone.")

    def items(self, pack_id):
        return self.db.all("SELECT id, name, type, w, h, file, tile_file, grp, meta, drawing_tags, CASE WHEN type = 'builtin' THEN data END AS ref "
                           "FROM pictures WHERE pack_id = ? ORDER BY pos, id", (pack_id,))

    @staticmethod
    def meta_of(item):
        """A picture's extras (an ornament's), as kept."""
        try:
            got = json.loads(item["meta"]) if item["meta"] else {}
        except (ValueError, TypeError):
            got = {}
        return extras(got) if isinstance(got, dict) else {}

    # ------------------------------------------------------------ reading
    def tags_of(self, row):
        if self.kind == "papers" and row["drawing_tags"] is not None:
            return {"tags": row["drawing_tags"]}
        return {}

    def index(self, scope=None):
        """The library as devices read it (a device: the household's packs and its person's own)."""
        def entry(item, group):
            out = {"id": item["file"], "name": item["name"], "type": item["type"], "w": item["w"], "h": item["h"], **self.tags_of(item)}
            if item["type"] == "builtin":
                out["ref"] = bytes(item["ref"]).decode("ascii")  # (GZreader's own page: the Kindle draws it; no file to fetch)
            elif item["tile_file"]:
                out["tile"] = item["tile_file"]
            if group:
                out["group"] = group
            if self.what.get("extras"):
                out.update(self.meta_of(item))
            return out

        def one(pack):
            items = self.items(pack["id"])
            order, group_of = self.groups.for_index(pack["id"], items)
            out = {"slug": pack["slug"], "name": pack["name"], "tint": pack["tint"], "edge": pack["edge"],
                   "items": [entry(item, group_of.get(item["id"])) for item in items], **self.tags_of(pack)}
            if order:
                out["groups"] = order
            return out
        with self.db.lock:
            return {"version": 1, "rev": self.rev(), "packs": [one(pack) for pack in self.packs(scope)]}

    def state(self, scope=None):
        """The library as the portal's page shows it: a manager's every pack (scope None), a member's own."""
        with self.db.lock:
            have = {pack["slug"] for pack in self.packs()}
            left_out = self.left_out()
            return {"rev": self.rev(), "packs": [
                {"id": pack["id"], "slug": pack["slug"], "name": pack["name"], "tint": pack["tint"], "edge": pack["edge"], "own": pack["origin"] in ("gzreader", "gzreader-builtin"),
                 "owner": pack["owner"], "groups": self.groups.for_page(pack["id"]), **self.tags_of(pack),
                 "items": [dict({"id": item["id"], "file": "%s.%s" % (item["tile_file"] or item["file"], "png" if item["tile_file"] else item["type"]),
                                 "name": item["name"], "group": item["grp"], "builtin": item["type"] == "builtin", **self.tags_of(item),
                                 "book": item["type"] == "pdf" or (item["type"] == "builtin" and bytes(item["ref"]).startswith(b"planner:"))},
                                # (an ornament's season and its words: the page shows them and changes them)
                                **({k: v for k, v in self.meta_of(item).items() if k in ("season", "when")} if self.what.get("extras") else {}))
                           for item in self.items(pack["id"])],
                 "left_out": [{"ref": one["ref"], "name": one["name"], "group": one["group"], "book": one["ref"].startswith("planner:")}
                              for one in left_out.get(pack["slug"], [])]}
                for pack in self.packs(scope)],
                "missing": [pack["name"] for pack in self.all_defaults() if pack["slug"] not in have] if scope is None else [],
                "limits": {"packs": self.what["max_packs"] if scope is None else MAX_OWN_PACKS, "items": self.what["max_items"], "bytes": self.what["max_bytes"],
                           "side": self.what["max_side"], **({"book": MAX_BOOK} if self.kind == "papers" else {})}}

    def file(self, name, scope=None):
        """A picture (or a tile) by its file name (<id>.<type>), when it's in a pack `scope` sees: (bytes, content type), or None."""
        match = FILE.fullmatch(name or "")
        if not match or not (match.group(2) in self.what["types"] or match.group(2) == "png"
                             or (self.kind == "papers" and match.group(2) == "pdf")):
            return None
        where, args = scope_where(scope, "k.owner")
        row = self.db.one("SELECT p.data FROM pictures p JOIN picture_packs k ON k.id = p.pack_id WHERE p.file = ? AND p.type = ? AND k.kind = ? AND %s LIMIT 1"
                          % where, (match.group(1), match.group(2), self.kind) + args)
        if not row and match.group(2) == "png":
            row = self.db.one("SELECT p.tile AS data FROM pictures p JOIN picture_packs k ON k.id = p.pack_id WHERE p.tile_file = ? AND k.kind = ? AND %s LIMIT 1"
                              % where, (match.group(1), self.kind) + args)
        return (bytes(row["data"]), TYPES[match.group(2)]) if row else None

    # ------------------------------------------------------------ changing
    def inspect(self, data):
        """What an uploaded picture is: (type, w, h). Raises Refused."""
        if not isinstance(data, (bytes, bytearray)) or not data:
            raise Refused("Nothing arrived.")
        data = bytes(data)
        if data[:8] == PNG:
            kind = "png"
        elif data[:3] == JPEG and "jpg" in self.what["types"]:
            kind = "jpg"
        else:
            raise Refused("That isn't a PNG picture." if self.what["types"] == ("png",) else "That isn't a JPEG or PNG picture.")
        if len(data) > self.what["max_bytes"]:
            raise Refused(self.what["why_big"])
        size = png_size(data) if kind == "png" else jpeg_size(data)
        if not size:
            raise Refused("That picture can't be read.")
        if max(size) > self.what["max_side"]:
            raise Refused(self.what["why_side"])
        return kind, size[0], size[1]

    def next_pos(self, table, where="", args=()):
        row = self.db.one("SELECT COALESCE(MAX(pos), 0) + 1 AS pos FROM %s %s" % (table, where), args)
        return row["pos"]

    def add_pack(self, name, slug=None, tint=None, edge=None, origin="", owner=None):
        """A new pack: the household's, or person `owner`'s own."""
        name = clean(name)
        if not name:
            raise Refused("Give the pack a name.")
        with self.db.lock:
            count = len(self.packs())
            if owner is None and self.owners_packs(None) >= self.what["max_packs"]:
                raise Refused("That's as many packs as a hub keeps (%d)." % self.what["max_packs"])
            if owner is not None and self.owners_packs(owner) >= MAX_OWN_PACKS:
                raise Refused("That's as many packs of their own as a person keeps (%d)." % MAX_OWN_PACKS)
            taken = {pack["slug"] for pack in self.packs()}
            base = slug or slugify(name)
            slug, n = base, 1
            while slug in taken:
                n += 1
                slug = "%s-%d" % (base, n)
            if not (tint and edge):
                tint, edge = PALETTE[count % len(PALETTE)]
            pack_id = self.db.run("INSERT INTO picture_packs (kind, slug, name, tint, edge, pos, origin, owner) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                  (self.kind, slug, name, tint, edge, self.next_pos("picture_packs", "WHERE kind = ?", (self.kind,)), origin, owner)).lastrowid
            self.bump()
            return pack_id

    def set_owner(self, pack_id, owner):
        """Pack `pack_id` made person `owner`'s own, or the household's again (None). (A manager's: the person is checked
        by the caller.)"""
        with self.db.lock:
            pack = self.pack(pack_id)
            if not pack:
                raise Refused("That pack is gone.")
            if pack["owner"] == owner:
                return
            if owner is None and self.owners_packs(None) >= self.what["max_packs"]:
                raise Refused("That's as many packs as a hub keeps (%d)." % self.what["max_packs"])
            if owner is not None and self.owners_packs(owner) >= MAX_OWN_PACKS:
                raise Refused("They have as many packs of their own as a person keeps (%d)." % MAX_OWN_PACKS)
            self.db.run("UPDATE picture_packs SET owner = ? WHERE id = ?", (owner, pack_id))
            self.bump()

    def rename_pack(self, pack_id, name, scope=None):
        name = clean(name)
        if not name or not self.pack(pack_id, scope):
            raise Refused("Give the pack a name.")
        self.db.run("UPDATE picture_packs SET name = ? WHERE id = ?", (name, pack_id))
        self.bump()

    def remove_pack(self, pack_id, scope=None):
        if not self.pack(pack_id, scope):
            raise Refused("That pack is gone already.")
        self.db.run("DELETE FROM picture_packs WHERE id = ?", (pack_id,))
        self.bump()

    def order_packs(self, ids, scope=None):
        """The packs `scope` sees, put in the order of `ids` (all of them). Others keep their places: the ones seen take
        each other's."""
        with self.db.lock:
            seen = self.packs(scope)
            if not isinstance(ids, list) or sorted(ids, key=str) != sorted((pack["id"] for pack in seen), key=str):
                raise Refused("The packs changed meanwhile. Look again.")
            places = list(range(1, len(ids) + 1)) if scope is None else sorted(pack["pos"] for pack in seen)
            for pos, pack_id in zip(places, ids):
                self.db.run("UPDATE picture_packs SET pos = ? WHERE id = ?", (pos, pack_id))
            self.bump()

    def add_picture(self, pack_id, name, data, tile=None, meta=None, scope=None, *, book=False):
        if book:
            if self.kind != "papers" or not self.pack(pack_id, scope):
                raise Refused("That paper pack is gone.")
            tile, (width, height) = book_cover(data)
            kind = "pdf"
        else:
            kind, width, height = self.inspect(data)
        with self.db.lock:
            pack = self.pack(pack_id, scope)
            if not pack:
                raise Refused("That pack is gone.")
            if len(self.items(pack_id)) >= self.what["max_items"]:
                raise Refused("That's as many %s as a pack holds (%d)." % (self.what["nouns"], self.what["max_items"]))
            limit = MAX_BOOKS if book else self.what["max_total"]
            noun = "PDF books" if book else self.what["nouns"]
            total = self.db.one("SELECT COALESCE(SUM(LENGTH(data)), 0) AS n FROM pictures WHERE (type = 'pdf') = ?", (book,))["n"]
            if total + len(data) > limit:
                raise Refused("The hub's %s are full. Remove some first." % noun)
            if pack["owner"] is not None:
                theirs = self.db.one("SELECT COALESCE(SUM(LENGTH(p.data)), 0) AS n FROM pictures p JOIN picture_packs k ON k.id = p.pack_id "
                                     "WHERE k.kind = ? AND k.owner = ? AND (p.type = 'pdf') = ?", (self.kind, pack["owner"], book))["n"]
                if theirs + len(data) > limit // OWN_SHARE:
                    raise Refused("A person's own %s can be %d MB together at most. Remove some first."
                                  % (noun, limit // OWN_SHARE // (1024 * 1024)))
            picture_id = self.db.run("INSERT INTO pictures (pack_id, pos, name, type, w, h, file, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                     (pack_id, self.next_pos("pictures", "WHERE pack_id = ?", (pack_id,)), clean(name) or self.what["noun"].capitalize(),
                                      kind, width, height, file_id(bytes(data)), bytes(data))).lastrowid
            if tile:
                self.set_tile(picture_id, tile, False)
            if meta and self.what.get("extras"):
                self.db.run("UPDATE pictures SET meta = ? WHERE id = ?", (json.dumps(extras(meta)), picture_id))
            self.bump()
            return picture_id

    def set_tile(self, picture_id, data, bump=True, scope=None):
        """The small picture the Kindle's window shows for picture `picture_id` (a PNG, at most TILE_SIDE a side)."""
        if not isinstance(data, (bytes, bytearray)) or bytes(data[:8]) != PNG or len(data) > MAX_TILE:
            raise Refused("That tile can't be used.")
        size = png_size(bytes(data))
        if not size or max(size) > TILE_SIDE or not self.picture(picture_id, scope):
            raise Refused("That tile can't be used.")
        self.db.run("UPDATE pictures SET tile_file = ?, tile = ? WHERE id = ?", (file_id(bytes(data)), bytes(data), picture_id))
        if bump:
            self.bump()

    def rename_picture(self, picture_id, name, scope=None):
        name = clean(name)
        if not name or not self.picture(picture_id, scope):
            raise Refused("Give the %s a name." % self.what["noun"])
        self.db.run("UPDATE pictures SET name = ? WHERE id = ?", (name, picture_id))
        self.bump()

    def set_tags(self, target, value, scope=None, *, pack=False):
        """Set defaults for new notes only. A paper keeps its override when moved."""
        with self.db.lock:
            lookup, table = (self.pack, "picture_packs") if pack else (self.picture, "pictures")
            if self.kind != "papers" or not lookup(target, scope):
                raise Refused("That paper or pack is gone.")
            self.db.run("UPDATE %s SET drawing_tags = ? WHERE id = ?" % table, (drawing_tags(value), target))
            self.bump()

    def set_season(self, picture_id, season, scope=None):
        """Ornament `picture_id`'s season: [from month, day, to month, day] (it may run over New Year), or None to stand
        all year. Its words (`when`) are made from the dates; its height and key stay. A Kindle takes the change at its
        next check-in, as any other (the index's rev)."""
        if not self.what.get("extras"):
            raise Refused("Only ornaments have seasons.")
        season = season_of(season)
        with self.db.lock:
            if not self.picture(picture_id, scope):
                raise Refused("That %s is gone." % self.what["noun"])
            row = self.db.one("SELECT meta FROM pictures WHERE id = ?", (picture_id,))
            meta = {k: v for k, v in self.meta_of(row).items() if k not in ("season", "when")}
            if season:
                meta.update(season=season, when=season_words(season))
            self.db.run("UPDATE pictures SET meta = ? WHERE id = ?", (json.dumps(meta) if meta else None, picture_id))
            self.bump()

    def remove_picture(self, picture_id, scope=None):
        if not self.picture(picture_id, scope):
            raise Refused("That %s is gone already." % self.what["noun"])
        self.db.run("DELETE FROM pictures WHERE id = ?", (picture_id,))
        self.bump()

    def order_pictures(self, pack_id, ids, scope=None):
        with self.db.lock:
            if not self.pack(pack_id, scope) or not isinstance(ids, list) or sorted(ids, key=str) != sorted((item["id"] for item in self.items(pack_id)), key=str):
                raise Refused("The pack changed meanwhile. Look again.")
            for pos, picture_id in enumerate(ids, 1):
                self.db.run("UPDATE pictures SET pos = ? WHERE id = ?", (pos, picture_id))
            self.bump()

    def move_picture(self, picture_id, pack_id, group_id=None, before=None, scope=None):
        """Picture `picture_id` put in pack `pack_id`, in its sub-pack `group_id` (None: none), before picture `before` (None: at
        the end of that sub-pack)."""
        with self.db.lock:
            picture = self.picture(picture_id, scope)
            if not picture or not self.pack(pack_id, scope):
                raise Refused("That %s or pack is gone." % self.what["noun"])
            self.groups.check_target(pack_id, group_id)
            if picture["pack_id"] != pack_id:
                if len(self.items(pack_id)) >= self.what["max_items"]:
                    raise Refused("That's as many %s as a pack holds (%d)." % (self.what["nouns"], self.what["max_items"]))
                self.db.run("UPDATE pictures SET pack_id = ?, pos = ? WHERE id = ?", (pack_id, self.next_pos("pictures", "WHERE pack_id = ?", (pack_id,)), picture_id))

            def set_pos(ids):
                for pos, one in enumerate(ids, 1):
                    self.db.run("UPDATE pictures SET pos = ? WHERE id = ?", (pos, one))
            self.groups.place(picture_id, pack_id, group_id, before, set_pos)

    def here_refs(self):
        """The GZreader pages in this library now, in whichever pack (by ref)."""
        return {bytes(row["data"]).decode("ascii") for row in self.db.all(
            "SELECT p.data FROM pictures p JOIN picture_packs k ON k.id = p.pack_id WHERE k.kind = ? AND p.type = 'builtin'", (self.kind,))}

    def left_out(self):
        """{ slug of one of GZreader's packs that's here: [ its default pages that are in no pack here ] }: what Put back offers."""
        if not self.what.get("builtin"):
            return {}
        here = self.here_refs()
        have = {pack["slug"] for pack in self.packs()}
        out = {}
        for pack in self.all_defaults():
            if pack["slug"] in have:
                gone = [item for item in pack["items"] if item.get("ref") and item["ref"] not in here]
                if gone:
                    out[pack["slug"]] = gone
        return out

    def put_back(self, pack_id, ref, scope=None):
        """GZreader's page `ref`, left out of pack `pack_id` (one of GZreader's), put back as it comes: into its sub-pack (made
        again when it's gone), at the end. Returns the new picture's id."""
        with self.db.lock:
            pack = self.pack(pack_id, scope)
            item = next((one for one in self.left_out().get(pack["slug"] if pack else "", []) if one["ref"] == ref), None)
            if not item:
                raise Refused("That page is in a pack already.")
            made = self.add_builtin(pack_id, ref, item["name"], item["tile"])
            if item.get("group"):
                group = next((g["id"] for g in self.groups.of(pack_id) if g["name"].casefold() == item["group"].casefold()), None)
                group = group or self.groups.add(pack_id, item["group"])
                self.groups.place(made, pack_id, group, None, lambda ids: [self.db.run("UPDATE pictures SET pos = ? WHERE id = ?", (n, one))
                                                                          for n, one in enumerate(ids, 1)])
            self.bump()
            return made

    def add_new_pages(self):
        """Pages GZreader has gained since this hub last looked (in its packs here, never seen before): put in their packs,
        once. A page a manager took out afterwards stays out (Put back offers it). How many."""
        if not self.what.get("builtin"):
            return 0
        known = set(json.loads(self.meta("builtin_known") or "[]"))
        every = {item["ref"] for pack in self.all_defaults() for item in pack["items"] if item.get("ref")}
        added = 0
        if known:
            here = self.here_refs()
            for pack in self.packs():
                for item in self.left_out().get(pack["slug"], []):
                    if item["ref"] not in known and item["ref"] not in here:
                        self.put_back(pack["id"], item["ref"])
                        added += 1
        self.set_meta("builtin_known", json.dumps(sorted(every | known)))
        return added

    def all_defaults(self):
        """GZreader's own packs of this kind: its own papers (they come with GZreader), then the site's packs."""
        return (builtin_defaults() if self.what.get("builtin") else []) + defaults(self.kind, self.folder)

    def add_builtin(self, pack_id, ref, name, tile):
        """GZreader's own page `ref` (the Kindle draws it) put in pack `pack_id`, with a tile for this page."""
        if not BUILTIN_REF.fullmatch(ref or ""):
            raise Refused("That isn't one of GZreader's pages.")
        with self.db.lock:
            if not self.pack(pack_id):
                raise Refused("That pack is gone.")
            if len(self.items(pack_id)) >= self.what["max_items"]:
                raise Refused("That's as many %s as a pack holds (%d)." % (self.what["nouns"], self.what["max_items"]))
            data = ref.encode("ascii")
            picture_id = self.db.run("INSERT INTO pictures (pack_id, pos, name, type, w, h, file, data) VALUES (?, ?, ?, 'builtin', ?, ?, ?, ?)",
                                     (pack_id, self.next_pos("pictures", "WHERE pack_id = ?", (pack_id,)), clean(name) or ref,
                                      BUILTIN_W, BUILTIN_H, file_id(b"builtin:" + data), data)).lastrowid
            if tile:
                self.set_tile(picture_id, tile, False)
            self.bump()
            return picture_id

    def restore(self, builtin_only=False):
        """GZreader's own packs that aren't here (by their slug) put in again, as they come. How many."""
        added = 0
        with self.db.lock:
            have = {pack["slug"] for pack in self.packs()}
            for pack in (builtin_defaults() if builtin_only else self.all_defaults()):
                if pack["slug"] in have or self.owners_packs(None) >= self.what["max_packs"]:
                    continue
                pack_id = self.add_pack(pack["name"], pack["slug"], pack["tint"], pack["edge"], "gzreader-builtin" if pack.get("builtin") else "gzreader")
                group_ids = {}
                for name in pack.get("groups", []):
                    try:
                        group_ids[name] = self.groups.add(pack_id, name)
                    except Refused:
                        pass
                for item in pack["items"]:
                    try:
                        if item.get("ref"):
                            made = self.add_builtin(pack_id, item["ref"], item["name"], item["tile"])
                        else:
                            made = self.add_picture(pack_id, item["name"], item["data"], item["tile"], item.get("meta"))
                        if group_ids.get(item.get("group")):
                            self.db.run("UPDATE pictures SET grp = ? WHERE id = ?", (group_ids[item["group"]], made))
                    except Refused:
                        pass
                added += 1
        return added
