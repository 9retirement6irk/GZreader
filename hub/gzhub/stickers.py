"""The hub's stickers: the sticker packs a GZreader joined to this hub can download.

A manager edits them on the portal's Stickers page (static/stickers.js): new
packs, pictures uploaded (SVG or PNG), names, the order of the stickers and
of the packs, stickers and packs removed. GZreader's own packs (Whimsy, Neon
dream, Planner: gzhub/sticker_packs/, the same files GZreader's site has) are put
in the first time the hub starts; after that they are packs like any other,
to change or remove, and "Put GZreader's packs back" adds again the ones
that are gone. Kid Pix isn't here: those stickers come to a Kindle from its
Memos server.

Devices read the library as they read GZreader's site (the same shapes):

    GET /api/v1/stickers/index.json    { version, rev, packs: [ { slug, name, tint, edge, items: [ { id, name, type, w, h } ] } ] }
    GET /api/v1/stickers/files/<id>.<type>

A sticker's id is the first 16 hex digits of its file's SHA-256; a Kindle
keeps a file only when that matches. `rev` goes up with every change, and
each check-in's answer carries it, so a Kindle asks only when it changed. A
Kindle has only the packs chosen on it; those it keeps as they are here.

A pack is the household's (its `owner` none) or one person's own. A person's
own packs reach only their Kindles (a device reads the household's and its
person's: `scope`), and a member's Stickers page shows and changes only their
own. A manager's shows every pack, and makes one a person's own or the
household's again (`set_owner`). A person's packs go when they're removed.

What's uploaded is checked before it's kept: a PNG by its header; an SVG as
XML with no DOCTYPE, scripts, event handlers, foreign content or links out.
Pictures are served with a policy that lets nothing in them run or load.
"""
import hashlib
import json
import os
import re
import struct
import xml.etree.ElementTree as ElementTree

UNIT = 72              # a sticker's longer side on the page at 1x, in the drawing's units
MAX_PACKS = 40
MAX_STICKERS = 1000    # in a pack (200 until 2026-12-05: the owner's pack was full)
MAX_SVG = 512 * 1024
MAX_PNG = 1024 * 1024
MAX_TOTAL = 512 * 1024 * 1024  # every sticker of the hub together (96 MB while a pack held 200)
MAX_SIDE = 8192
NAME_LIMIT = 40
MAX_OWN_PACKS = 10     # one person's own packs (MAX_PACKS is the household's)
MAX_OWN_TOTAL = 64 * 1024 * 1024  # one person's own stickers together
TYPES = {"svg": "image/svg+xml", "png": "image/png"}
# a new pack's tab colours (its tint and its top edge), taken in turn
PALETTE = [("#E3F6E8", "#2F9E5B"), ("#FFEAD6", "#F2762E"), ("#E6ECFF", "#4B6BF5"), ("#FFF6C9", "#D9A400"), ("#FBE3F4", "#D43F9C"), ("#DDF3F5", "#1B98A6")]
PNG = b"\x89PNG\r\n\x1a\n"
FILE = re.compile(r"([0-9a-f]{16})\.(svg|png)")


class Refused(Exception):
    """Something asked for that the library won't do; `args[0]` says why, as the page shows it."""


def clean(text, limit=NAME_LIMIT):
    if not isinstance(text, str):
        return ""
    return " ".join("".join(ch for ch in text if ch.isprintable() or ch.isspace()).split())[:limit].strip()


def name_from_file(filename):
    """A sticker's name from its file's: "gold_star-2.png" -> "Gold star 2"."""
    base = os.path.splitext(os.path.basename((filename or "").replace("\\", "/")))[0]
    words = clean(re.sub(r"[_\-]+", " ", base))
    return (words[:1].upper() + words[1:]) if words else "Sticker"


def file_id(data):
    return hashlib.sha256(data).hexdigest()[:16]


def png_size(data):
    """A PNG's width and height from its header, or None when it isn't one."""
    if len(data) < 45 or data[:8] != PNG or data[12:16] != b"IHDR" or b"IEND" not in data[-16:]:
        return None
    width, height = struct.unpack(">II", data[16:24])
    return (width, height) if 0 < width <= MAX_SIDE and 0 < height <= MAX_SIDE else None


def length(value):
    """An SVG length as a number of units ("72", "72px", "1.5in" → no), or None."""
    match = re.fullmatch(r"\s*([0-9]*\.?[0-9]+)\s*(px)?\s*", value or "")
    return float(match.group(1)) if match else None


def local(tag):
    return tag.rsplit("}", 1)[-1].lower() if isinstance(tag, str) else ""


def svg_size(data):
    """An SVG's width and height, or raises Refused saying what's wrong with it."""
    lowered = data.lower()
    if b"<!doctype" in lowered or b"<!entity" in lowered:
        raise Refused("An SVG with a DOCTYPE isn't taken. Save it as a plain SVG.")
    try:
        root = ElementTree.fromstring(data.decode("utf-8"))
    except (ElementTree.ParseError, UnicodeDecodeError, ValueError):
        raise Refused("That SVG can't be read.") from None
    if local(root.tag) != "svg":
        raise Refused("That isn't an SVG picture.")
    for element in root.iter():
        tag = local(element.tag)
        if tag in ("script", "foreignobject", "iframe", "object", "embed", "audio", "video", "animate", "set", "animatetransform", "animatemotion"):
            raise Refused("An SVG with scripts, animation or other content inside isn't taken.")
        for name, value in element.attrib.items():
            attr = local(name)
            if attr.startswith("on"):
                raise Refused("An SVG with scripts inside isn't taken.")
            if attr == "href" and not value.strip().startswith("#"):
                raise Refused("An SVG that links to other files or has pictures inside isn't taken.")
            if "url(" in value.replace(" ", "").lower() and not re.search(r"url\(\s*['\"]?#", value, re.I):
                raise Refused("An SVG that links to other files isn't taken.")
        if tag == "style" and re.search(r"@import|url\(\s*['\"]?(?!#)", element.text or "", re.I):
            raise Refused("An SVG that links to other files isn't taken.")
    width, height = length(root.get("width")), length(root.get("height"))
    if not (width and height):
        box = re.split(r"[\s,]+", (root.get("viewBox") or "").strip())
        try:
            width, height = float(box[2]), float(box[3])
        except (IndexError, ValueError):
            raise Refused("That SVG doesn't say how big it is (no width and height, no viewBox).") from None
    if not (0 < width <= MAX_SIDE * 8 and 0 < height <= MAX_SIDE * 8):
        raise Refused("That SVG's size can't be used.")
    return width, height


def inspect(data):
    """What an uploaded picture is: (type, w, h), its size on the page with the longer side UNIT. Raises Refused."""
    if not isinstance(data, (bytes, bytearray)) or not data:
        raise Refused("Nothing arrived.")
    data = bytes(data)
    if data[:8] == PNG:
        if len(data) > MAX_PNG:
            raise Refused("A PNG sticker can be 1 MB at most.")
        size, kind = png_size(data), "png"
        if not size:
            raise Refused("That PNG can't be read.")
    elif data.lstrip()[:1] == b"<":
        if len(data) > MAX_SVG:
            raise Refused("An SVG sticker can be 512 kB at most.")
        size, kind = svg_size(data), "svg"
    else:
        raise Refused("Stickers are SVG or PNG pictures.")
    scale = UNIT / max(size)
    return kind, max(1, round(size[0] * scale)), max(1, round(size[1] * scale))


def slugify(name):
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:32].strip("-")
    return slug or "pack"


def scope_where(scope, column="owner"):
    """Whose packs a question is about, as SQL: (condition, args). `scope`: None, every pack (a manager's page);
    (person, True), the household's and that person's own (what their Kindles read); (person, False), that person's
    own only (a member's page)."""
    if scope is None:
        return "1 = 1", ()
    person, household = scope
    if household:
        return "(%s IS NULL OR %s = ?)" % (column, column), (person,)
    return "%s = ?" % column, (person,)


def default_dir():
    """Where GZreader's own packs are: in the image beside this file; in the repository, the site's copy."""
    here = os.path.dirname(os.path.abspath(__file__))
    for where in (os.path.join(here, "sticker_packs"), os.path.join(here, "..", "..", "docs", "stickers")):
        if os.path.isfile(os.path.join(where, "index.json")):
            return where
    return None


def defaults(folder=None):
    """GZreader's own packs, read from `folder`: [ { slug, name, tint, edge, items: [ { name, data } ] } ] (none when it isn't there)."""
    folder = folder or default_dir()
    if not folder:
        return []
    try:
        with open(os.path.join(folder, "index.json"), encoding="utf-8") as handle:
            index = json.load(handle)
        packs = []
        for pack in index["packs"]:
            items = []
            for item in pack["items"]:
                if not FILE.fullmatch("%s.%s" % (item["id"], item["type"])):
                    continue
                with open(os.path.join(folder, "files", "%s.%s" % (item["id"], item["type"])), "rb") as handle:
                    items.append({"name": clean(item["name"]) or "Sticker", "data": handle.read(), "group": clean(item.get("group") or "")})
            packs.append({"slug": slugify(pack["slug"]), "name": clean(pack["name"]) or pack["slug"], "tint": pack["tint"], "edge": pack["edge"], "items": items,
                          "groups": [clean(g) for g in pack.get("groups") or [] if isinstance(g, str) and clean(g)]})
        return packs
    except (OSError, ValueError, KeyError, TypeError):
        return []


class Library:
    def __init__(self, db, folder=None):
        from .subpacks import Subpacks
        self.db = db
        self.folder = folder
        self.groups = Subpacks(db, "sticker_groups", "stickers", lambda pack_id: self.pack(pack_id) is not None, self.bump)
        with db.lock:
            if self.meta("stickers_seeded") is None:
                self.restore()
                self.set_meta("stickers_seeded", "1")

    # ------------------------------------------------------------ plumbing
    def meta(self, key):
        row = self.db.one("SELECT value FROM meta WHERE key = ?", (key,))
        return row["value"] if row else None

    def set_meta(self, key, value):
        self.db.run("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (key, str(value)))

    def rev(self):
        return int(self.meta("stickers_rev") or 0)

    def bump(self):
        self.set_meta("stickers_rev", self.rev() + 1)

    def pack(self, pack_id, scope=None):
        """Pack `pack_id` when `scope` sees it (scope_where), or None."""
        if not isinstance(pack_id, int) or isinstance(pack_id, bool):
            return None
        where, args = scope_where(scope)
        return self.db.one("SELECT * FROM sticker_packs WHERE id = ? AND " + where, (pack_id,) + args)

    def sticker(self, sticker_id, scope=None):
        if not isinstance(sticker_id, int) or isinstance(sticker_id, bool):
            return None
        where, args = scope_where(scope, "k.owner")
        return self.db.one("SELECT s.id, s.pack_id, s.pos, s.name, s.type, s.w, s.h, s.file FROM stickers s JOIN sticker_packs k ON k.id = s.pack_id "
                           "WHERE s.id = ? AND " + where, (sticker_id,) + args)

    def packs(self, scope=None):
        where, args = scope_where(scope)
        return self.db.all("SELECT * FROM sticker_packs WHERE %s ORDER BY pos, id" % where, args)

    def owners_packs(self, owner):
        """How many packs `owner` has (None: the household)."""
        if owner is None:
            return self.db.one("SELECT COUNT(*) AS n FROM sticker_packs WHERE owner IS NULL")["n"]
        return self.db.one("SELECT COUNT(*) AS n FROM sticker_packs WHERE owner = ?", (owner,))["n"]

    def check_group(self, group_id, scope):
        """Raises Refused unless sub-pack `group_id` is in a pack `scope` may change."""
        group = self.groups.get(group_id)
        if not group or not self.pack(group["pack_id"], scope):
            raise Refused("That sub-pack is gone.")

    def items(self, pack_id):
        return self.db.all("SELECT id, name, type, w, h, file, grp FROM stickers WHERE pack_id = ? ORDER BY pos, id", (pack_id,))

    # ------------------------------------------------------------ reading
    def index(self, scope=None):
        """The library as devices read it (a device: the household's packs and its person's own)."""
        def one(pack):
            items = self.items(pack["id"])
            order, group_of = self.groups.for_index(pack["id"], items)
            out = {"slug": pack["slug"], "name": pack["name"], "tint": pack["tint"], "edge": pack["edge"], "items": []}
            for item in items:
                entry = {"id": item["file"], "name": item["name"], "type": item["type"], "w": item["w"], "h": item["h"]}
                if group_of.get(item["id"]):
                    entry["group"] = group_of[item["id"]]
                out["items"].append(entry)
            if order:
                out["groups"] = order
            return out
        with self.db.lock:
            return {"version": 1, "rev": self.rev(), "packs": [one(pack) for pack in self.packs(scope)]}

    def state(self, scope=None):
        """The library as the portal's page shows it: a manager's every pack (scope None), a member's own."""
        with self.db.lock:
            have = {pack["slug"] for pack in self.packs()}
            return {"rev": self.rev(), "packs": [
                {"id": pack["id"], "slug": pack["slug"], "name": pack["name"], "tint": pack["tint"], "edge": pack["edge"], "own": pack["origin"] == "gzreader",
                 "owner": pack["owner"], "groups": self.groups.for_page(pack["id"]),
                 "items": [{"id": item["id"], "file": "%s.%s" % (item["file"], item["type"]), "name": item["name"], "group": item["grp"]}
                           for item in self.items(pack["id"])]}
                for pack in self.packs(scope)],
                "missing": [pack["name"] for pack in defaults(self.folder) if pack["slug"] not in have] if scope is None else [],
                "limits": {"packs": MAX_PACKS if scope is None else MAX_OWN_PACKS, "stickers": MAX_STICKERS, "svg": MAX_SVG, "png": MAX_PNG}}

    def file(self, name, scope=None):
        """A sticker's picture by its file name (<id>.<type>), when it's in a pack `scope` sees: (bytes, content type), or None."""
        match = FILE.fullmatch(name or "")
        if not match:
            return None
        where, args = scope_where(scope, "k.owner")
        row = self.db.one("SELECT s.data FROM stickers s JOIN sticker_packs k ON k.id = s.pack_id WHERE s.file = ? AND s.type = ? AND %s LIMIT 1" % where,
                          (match.group(1), match.group(2)) + args)
        return (bytes(row["data"]), TYPES[match.group(2)]) if row else None

    # ------------------------------------------------------------ changing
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
            if owner is None and self.owners_packs(None) >= MAX_PACKS:
                raise Refused("That's as many packs as a hub keeps (%d)." % MAX_PACKS)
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
            pack_id = self.db.run("INSERT INTO sticker_packs (slug, name, tint, edge, pos, origin, owner) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                  (slug, name, tint, edge, self.next_pos("sticker_packs"), origin, owner)).lastrowid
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
            if owner is None and self.owners_packs(None) >= MAX_PACKS:
                raise Refused("That's as many packs as a hub keeps (%d)." % MAX_PACKS)
            if owner is not None and self.owners_packs(owner) >= MAX_OWN_PACKS:
                raise Refused("They have as many packs of their own as a person keeps (%d)." % MAX_OWN_PACKS)
            self.db.run("UPDATE sticker_packs SET owner = ? WHERE id = ?", (owner, pack_id))
            self.bump()

    def rename_pack(self, pack_id, name, scope=None):
        name = clean(name)
        if not name or not self.pack(pack_id, scope):
            raise Refused("Give the pack a name.")
        self.db.run("UPDATE sticker_packs SET name = ? WHERE id = ?", (name, pack_id))
        self.bump()

    def remove_pack(self, pack_id, scope=None):
        if not self.pack(pack_id, scope):
            raise Refused("That pack is gone already.")
        self.db.run("DELETE FROM sticker_packs WHERE id = ?", (pack_id,))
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
                self.db.run("UPDATE sticker_packs SET pos = ? WHERE id = ?", (pos, pack_id))
            self.bump()

    def add_sticker(self, pack_id, name, data, scope=None):
        kind, width, height = inspect(data)
        with self.db.lock:
            pack = self.pack(pack_id, scope)
            if not pack:
                raise Refused("That pack is gone.")
            if len(self.items(pack_id)) >= MAX_STICKERS:
                raise Refused("That's as many stickers as a pack holds (%d)." % MAX_STICKERS)
            total = self.db.one("SELECT COALESCE(SUM(LENGTH(data)), 0) AS n FROM stickers")["n"]
            if total + len(data) > MAX_TOTAL:
                raise Refused("The hub's stickers are full. Remove some first.")
            if pack["owner"] is not None:
                theirs = self.db.one("SELECT COALESCE(SUM(LENGTH(s.data)), 0) AS n FROM stickers s JOIN sticker_packs k ON k.id = s.pack_id "
                                     "WHERE k.owner = ?", (pack["owner"],))["n"]
                if theirs + len(data) > MAX_OWN_TOTAL:
                    raise Refused("A person's own stickers can be %d MB together at most. Remove some first." % (MAX_OWN_TOTAL // (1024 * 1024)))
            sticker_id = self.db.run("INSERT INTO stickers (pack_id, pos, name, type, w, h, file, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                     (pack_id, self.next_pos("stickers", "WHERE pack_id = ?", (pack_id,)), clean(name) or "Sticker", kind, width, height,
                                      file_id(bytes(data)), bytes(data))).lastrowid
            self.bump()
            return sticker_id

    def rename_sticker(self, sticker_id, name, scope=None):
        name = clean(name)
        if not name or not self.sticker(sticker_id, scope):
            raise Refused("Give the sticker a name.")
        self.db.run("UPDATE stickers SET name = ? WHERE id = ?", (name, sticker_id))
        self.bump()

    def remove_sticker(self, sticker_id, scope=None):
        if not self.sticker(sticker_id, scope):
            raise Refused("That sticker is gone already.")
        self.db.run("DELETE FROM stickers WHERE id = ?", (sticker_id,))
        self.bump()

    def order_stickers(self, pack_id, ids, scope=None):
        with self.db.lock:
            if not self.pack(pack_id, scope) or not isinstance(ids, list) or sorted(ids, key=str) != sorted((item["id"] for item in self.items(pack_id)), key=str):
                raise Refused("The pack changed meanwhile. Look again.")
            for pos, sticker_id in enumerate(ids, 1):
                self.db.run("UPDATE stickers SET pos = ? WHERE id = ?", (pos, sticker_id))
            self.bump()

    def move_sticker(self, sticker_id, pack_id, group_id=None, before=None, scope=None):
        """Sticker `sticker_id` put in pack `pack_id`, in its sub-pack `group_id` (None: none), before sticker `before` (None: at
        the end of that sub-pack)."""
        with self.db.lock:
            sticker = self.sticker(sticker_id, scope)
            if not sticker or not self.pack(pack_id, scope):
                raise Refused("That sticker or pack is gone.")
            self.groups.check_target(pack_id, group_id)
            if sticker["pack_id"] != pack_id:
                if len(self.items(pack_id)) >= MAX_STICKERS:
                    raise Refused("That's as many stickers as a pack holds (%d)." % MAX_STICKERS)
                self.db.run("UPDATE stickers SET pack_id = ?, pos = ? WHERE id = ?", (pack_id, self.next_pos("stickers", "WHERE pack_id = ?", (pack_id,)), sticker_id))

            def set_pos(ids):
                for pos, one in enumerate(ids, 1):
                    self.db.run("UPDATE stickers SET pos = ? WHERE id = ?", (pos, one))
            self.groups.place(sticker_id, pack_id, group_id, before, set_pos)

    def restore(self):
        """GZreader's own packs that aren't here (by their slug) put in again, as they come. How many."""
        added = 0
        with self.db.lock:
            have = {pack["slug"] for pack in self.packs()}
            for pack in defaults(self.folder):
                if pack["slug"] in have or self.owners_packs(None) >= MAX_PACKS:
                    continue
                pack_id = self.add_pack(pack["name"], pack["slug"], pack["tint"], pack["edge"], "gzreader")
                group_ids = {}
                for name in pack.get("groups", []):
                    try:
                        group_ids[name] = self.groups.add(pack_id, name)
                    except Refused:
                        pass
                for item in pack["items"]:
                    try:
                        made = self.add_sticker(pack_id, item["name"], item["data"])
                        if group_ids.get(item.get("group")):
                            self.db.run("UPDATE stickers SET grp = ? WHERE id = ?", (group_ids[item["group"]], made))
                    except Refused:
                        pass
                added += 1
        return added
