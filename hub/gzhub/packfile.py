"""Packs as a file: the hub's packs (stickers, papers, wallpapers, ornaments)
written out to keep or to give to another hub, and read back in.

A packs file is a ZIP (nothing in it compressed again: the pictures are
already) with

    packs.json                     what's in it (below)
    files/<kind>/<id>.<type>       a picture, named as the hub names it (the first 16 hex digits of its SHA-256)
    tiles/<kind>/<id>.png          the small picture a Kindle's window shows for one

    packs.json = { "format": "gzreader-packs", "version": 1, "made": "2026-12-05",
      "libraries": { "<kind>": [ { "slug", "name", "tint", "edge", "own",
          "groups": [ { "name", "in": <place in this list of the sub-pack it's in, or null> } ],
          "items": [ { "name", "file": "<id>.<type>", "tile": "<id>.png", "group": <place in groups, or null>,
                       "ref": "<one of GZreader's own pages, in place of a file>", "meta": { an ornament's extras } } ] } ] } }

One pack, one kind's packs, or everything: the same file. Nothing about
people, devices or sign-ins is ever in it.

Reading one in trusts nothing in it. Every picture goes through the same
checks as an upload on its page (stickers.inspect, pictures.Library.inspect),
with the same limits; what fails is left out and counted. Members are read
by the names the list gives, never unpacked to disk, and never more of one
than a picture may be. A pack whose slug is here already is added beside it
under another slug, or, when asked, put in its place (the same slug, so the
Kindles that downloaded it follow).
"""
import datetime
import json
import re
import zipfile

from . import pictures, stickers
from .stickers import Refused, clean, slugify

FORMAT = "gzreader-packs"
VERSION = 1
MANIFEST = "packs.json"
KINDS = ("stickers", "papers", "wallpapers", "ornaments")
WORDS = {"stickers": "sticker", "papers": "paper", "wallpapers": "wallpaper", "ornaments": "ornament"}
MAX_IMPORT = 1024 * 1024 * 1024      # a file read in: 1 GB at most
MAX_MANIFEST = 32 * 1024 * 1024
MAX_MEMBERS = 100000
COLOUR = re.compile(r"#[0-9A-Fa-f]{6}")
MEMBER = re.compile(r"[0-9a-f]{16}\.(svg|png|jpg|pdf)")


def tables(kind):
    """(the packs' table, the items' table) of a kind."""
    return ("sticker_packs", "stickers") if kind == "stickers" else ("picture_packs", "pictures")


def chosen(hub, kind=None, pack_id=None):
    """[(kind, library, [pack rows])] for what's asked: everything, a kind's packs, or one pack. Raises Refused."""
    if kind is not None and kind not in KINDS:
        raise Refused("There are no packs of that kind.")
    out = []
    for one in ([kind] if kind else KINDS):
        library = getattr(hub, one)
        packs = library.packs()
        if pack_id is not None:
            packs = [pack for pack in packs if pack["id"] == pack_id]
            if not packs:
                raise Refused("That pack is gone.")
        out.append((one, library, packs))
    return out


def describe(library, kind, pack, archive, written):
    """One pack for packs.json, its pictures written into `archive` (each file once: `written`)."""
    _packs, items_table = tables(kind)
    db = library.db
    groups = library.groups.of(pack["id"])
    place = {row["id"]: n for n, row in enumerate(groups)}
    out = {"slug": pack["slug"], "name": pack["name"], "tint": pack["tint"], "edge": pack["edge"],
           "own": pack["origin"] in ("gzreader", "gzreader-builtin"),
           "groups": [{"name": row["name"], "in": place.get(row["parent"])} for row in groups], "items": []}
    if kind == "papers":
        out.update(library.tags_of(pack))

    def put(name, data):
        if name not in written:
            written.add(name)
            archive.writestr(zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0)), bytes(data))

    for row in db.all("SELECT id FROM %s WHERE pack_id = ? ORDER BY pos, id" % items_table, (pack["id"],)):
        # (one picture at a time: a pack's pictures together can be hundreds of megabytes)
        item = db.one("SELECT * FROM %s WHERE id = ?" % items_table, (row["id"],))
        if not item:
            continue
        entry = {"name": item["name"], "group": place.get(item["grp"])}
        if kind == "papers":
            entry.update(library.tags_of(item))
        if item["type"] == "builtin":
            entry["ref"] = bytes(item["data"]).decode("ascii")
        else:
            entry["file"] = "%s.%s" % (item["file"], item["type"])
            put("files/%s/%s" % (kind, entry["file"]), item["data"])
        if kind != "stickers":
            if item["tile_file"] and item["tile"] is not None:
                entry["tile"] = "%s.png" % item["tile_file"]
                put("tiles/%s/%s" % (kind, entry["tile"]), item["tile"])
            meta = library.meta_of(item)
            if meta and library.what.get("extras"):
                entry["meta"] = meta
        out["items"].append(entry)
    return out


def export(hub, out, kind=None, pack_id=None):
    """Writes a packs file to `out` (a file open for writing): everything, a kind's packs, or one pack.
    Returns (how many packs, a name for the file). Raises Refused."""
    what = chosen(hub, kind, pack_id)
    libraries, count, written, only = {}, 0, set(), None
    with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED, allowZip64=True) as archive:
        for one, library, packs in what:
            if packs:
                libraries[one] = [describe(library, one, pack, archive, written) for pack in packs]
                count += len(packs)
                only = packs[0]
        today = datetime.date.today().isoformat()
        manifest = {"format": FORMAT, "version": VERSION, "made": today, "libraries": libraries}
        archive.writestr(zipfile.ZipInfo(MANIFEST, date_time=(2026, 1, 1, 0, 0, 0)), json.dumps(manifest, indent=1))
    if pack_id is not None and only is not None:
        name = "gzreader-%s-%s.zip" % (WORDS[kind], only["slug"])
    elif kind:
        name = "gzreader-%s-packs-%s.zip" % (WORDS[kind], today)
    else:
        name = "gzreader-packs-%s.zip" % today
    return count, name


class Reader:
    """A packs file being read: its list, and its members by the names the list gives."""

    def __init__(self, handle):
        try:
            self.archive = zipfile.ZipFile(handle)
            infos = self.archive.infolist()
        except (zipfile.BadZipFile, OSError, ValueError, NotImplementedError):
            raise Refused("That isn't a GZreader packs file.") from None
        if len(infos) > MAX_MEMBERS:
            raise Refused("That file holds too much to be a packs file.")
        self.sizes = {info.filename: info.file_size for info in infos}
        if self.sizes.get(MANIFEST) is None or self.sizes[MANIFEST] > MAX_MANIFEST:
            raise Refused("That isn't a GZreader packs file.")
        try:
            manifest = json.loads(self.archive.read(MANIFEST).decode("utf-8"))
        except (ValueError, UnicodeDecodeError, zipfile.BadZipFile, OSError, RuntimeError, NotImplementedError):
            raise Refused("That isn't a GZreader packs file.") from None
        if not isinstance(manifest, dict) or manifest.get("format") != FORMAT or not isinstance(manifest.get("libraries"), dict):
            raise Refused("That isn't a GZreader packs file.")
        if manifest.get("version") != VERSION:
            raise Refused("That packs file is from a newer GZreader hub. Update this hub first.")
        self.libraries = manifest["libraries"]

    def member(self, folder, kind, name, limit):
        """The bytes of files/<kind>/<name> (or tiles/…), or None: not a picture's name, not there, bigger than `limit`."""
        if not isinstance(name, str) or not MEMBER.fullmatch(name):
            return None
        path = "%s/%s/%s" % (folder, kind, name)
        size = self.sizes.get(path)
        if size is None or size > limit:
            return None
        try:
            with self.archive.open(path) as member:
                data = member.read(limit + 1)
        except (zipfile.BadZipFile, OSError, RuntimeError, NotImplementedError, KeyError):
            return None
        return data if len(data) <= limit else None


def own_origin(library, kind, slug):
    """What a pack marked GZreader's own is here: one of GZreader's (by its slug), or a pack like any other."""
    if kind == "stickers":
        return "gzreader" if any(pack["slug"] == slug for pack in stickers.defaults(library.folder)) else ""
    for pack in library.all_defaults():
        if pack["slug"] == slug:
            return "gzreader-builtin" if pack.get("builtin") else "gzreader"
    return ""


def add_pack(library, kind, pack, reader, replace, result):
    """One pack of the file put into `library`. Counts into `result`."""
    packs_table, items_table = tables(kind)
    db = library.db
    name = clean(pack.get("name"))
    if not name or not isinstance(pack.get("items"), list):
        result["left_packs"] += 1
        return
    if kind == "papers":
        # Check the defaults before replacing any existing pack.
        try:
            tags = pictures.drawing_tags(pack.get("tags"))
        except Refused as err:
            result["left_packs"] += 1
            result["why"] = result["why"] or str(err)
            return
    slug = slugify(pack["slug"]) if isinstance(pack.get("slug"), str) and pack["slug"] else slugify(name)
    tint = pack.get("tint") if isinstance(pack.get("tint"), str) and COLOUR.fullmatch(pack["tint"]) else None
    edge = pack.get("edge") if isinstance(pack.get("edge"), str) and COLOUR.fullmatch(pack["edge"]) else None
    limit = (max(stickers.MAX_SVG, stickers.MAX_PNG) if kind == "stickers" else library.what["max_bytes"])
    with db.lock:
        old = next((row for row in library.packs() if row["slug"] == slug), None)
        pos = owner = None
        if old and replace:
            pos, owner = old["pos"], old["owner"]  # (a person's own pack stays theirs; a file says nothing of whose a pack is)
            library.remove_pack(old["id"])
            result["replaced"] += 1
        try:
            pack_id = library.add_pack(name, slug, tint if tint and edge else None, edge if tint and edge else None,
                                       own_origin(library, kind, slug) if pack.get("own") is True and not (old and not replace) else "", owner=owner)
        except Refused as err:
            result["left_packs"] += 1
            result["why"] = result["why"] or str(err.args[0])
            return
        if kind == "papers" and tags is not None:
            db.run("UPDATE picture_packs SET drawing_tags = ? WHERE id = ?", (tags, pack_id))
        if pos is not None:
            db.run("UPDATE %s SET pos = ? WHERE id = ?" % packs_table, (pos, pack_id))
        ids = []
        for group in (pack.get("groups") if isinstance(pack.get("groups"), list) else []):
            made = None
            if isinstance(group, dict):
                inside = group.get("in")
                parent = ids[inside] if isinstance(inside, int) and not isinstance(inside, bool) and 0 <= inside < len(ids) else None
                try:
                    made = library.groups.add(pack_id, group.get("name"), parent)
                except Refused:
                    made = None
            ids.append(made)
        for item in pack["items"]:
            if not isinstance(item, dict):
                result["left"] += 1
                continue
            try:
                item_tags = pictures.drawing_tags(item.get("tags")) if kind == "papers" else None
                tile = reader.member("tiles", kind, item.get("tile"), pictures.MAX_TILE) if kind != "stickers" else None
                if kind != "stickers" and isinstance(item.get("ref"), str):
                    made = library.add_builtin(pack_id, item["ref"], item.get("name"), tile)
                else:
                    book = kind == "papers" and str(item.get("file")).endswith(".pdf")
                    data = reader.member("files", kind, item.get("file"), pictures.MAX_BOOK if book else limit)
                    if data is None:
                        raise Refused("A picture the file lists isn't in it, or is too big.")
                    if kind == "stickers":
                        made = library.add_sticker(pack_id, item.get("name"), data)
                    else:
                        made = library.add_picture(pack_id, item.get("name"), data, tile,
                                                   item.get("meta") if isinstance(item.get("meta"), dict) else None, book=book)
                if item_tags is not None:
                    db.run("UPDATE pictures SET drawing_tags = ? WHERE id = ?", (item_tags, made))
                place = item.get("group")
                if isinstance(place, int) and not isinstance(place, bool) and 0 <= place < len(ids) and ids[place]:
                    db.run("UPDATE %s SET grp = ? WHERE id = ?" % items_table, (ids[place], made))
                result["items"] += 1
            except Refused as err:
                result["left"] += 1
                result["why"] = result["why"] or str(err.args[0])
        library.bump()
    result["packs"][kind] = result["packs"].get(kind, 0) + 1


def load(hub, handle, replace=False):
    """Reads a packs file (`handle`: a file open for reading) into the hub's libraries. Returns what was done:
    { packs: { kind: n }, items, replaced, left (pictures left out), left_packs, why (the first reason), words }.
    Raises Refused when it isn't a packs file."""
    reader = Reader(handle)
    result = {"packs": {}, "items": 0, "replaced": 0, "left": 0, "left_packs": 0, "why": ""}
    for kind in KINDS:
        packs = reader.libraries.get(kind)
        if not isinstance(packs, list):
            continue
        library = getattr(hub, kind)
        for pack in packs:
            if isinstance(pack, dict):
                add_pack(library, kind, pack, reader, replace, result)
            else:
                result["left_packs"] += 1
    total = sum(result["packs"].values())
    if not total and not result["left_packs"]:
        raise Refused("That packs file has no packs in it.")
    parts = ["%d %s" % (n, WORDS[kind]) for kind, n in result["packs"].items()]
    words = ("Imported %d pack%s (%s), %d picture%s." % (total, "" if total == 1 else "s", ", ".join(parts), result["items"], "" if result["items"] == 1 else "s")
             if total else "Nothing was imported.")
    if result["replaced"]:
        words += " %d replaced the pack that was here." % result["replaced"]
    if result["left_packs"]:
        words += " %d pack%s couldn't be added." % (result["left_packs"], "" if result["left_packs"] == 1 else "s")
    if result["left"]:
        words += " %d picture%s left out." % (result["left"], " was" if result["left"] == 1 else "s were")
    if result["why"] and (result["left"] or result["left_packs"]):
        words += " (%s)" % result["why"]
    result["words"] = words
    return result
