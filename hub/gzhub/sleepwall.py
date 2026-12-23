"""Sleep and wallpaper: a person's Home background and sleep screen, the same on all their Kindles.

The Kindles keep them in the "wallpaper" document each person's devices share through the hub (gzreader_hubsync.lua's
check-in, `state`; gzreader_wallsync.lua on the Kindle says what each part means there):

    home  = { pic: "none" | "pack" | "file" | "immich" | "other",
              pack, id      (pic "pack": a wallpaper pack's slug and one of its pictures' id),
              name          (pic "file": a picture of the Kindle's own, in its resources/wallpapers folder),
              opacity       (0-100), invert (the picture inverted with dark mode) }
    sleep = { mode: "auto" | "cover" | "random_image" | "readingprogress" | "bookstatus" | "gz_calendar"
                    | "gz_calendar_week" | "disable" (or another a Kindle knows),
              source: "folder" | "immich" | "hub" (where a picture comes from), pack (source "hub": a wallpaper pack's slug) }

The Customization tab's Sleep and wallpaper page (static/sleepwall.js) reads it and writes a new version of it as the
Play tab writes the game board's (gzhub/solo.py): under the database's lock and only on top of the version the page
was given, so a change a Kindle made meanwhile is never lost (the page is told to look again). The Kindles take the
new version at their next check-in. Pictures uploaded there go into the person's own wallpaper pack "Your pictures"
(gzhub/pictures.py, origin "pictures"), made the first time; any wallpaper pack the person's Kindles can download
(the household's and their own) can be chosen.
"""
import json
import re

from .solo import STATE_LIMIT, as_dict, pack, unpack

KEY = "wallpaper"
PICS = ("none", "pack", "file", "immich", "other")
SOURCES = ("folder", "immich", "hub")
# the sleep screens the page offers, in its order (a Kindle may have another: kept as it is)
MODES = ("auto", "cover", "random_image", "readingprogress", "bookstatus", "gz_calendar", "gz_calendar_week", "disable")
OWN_PACK = "Your pictures"
OWN_ORIGIN = "pictures"
SLUG = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,39}")
FILE_ID = re.compile(r"[0-9a-f]{16}")
MODE = re.compile(r"[a-z][a-z0-9_]{0,31}")
DEFAULT = {"home": {"pic": "none", "opacity": 100, "invert": True}, "sleep": {"mode": "auto", "source": "folder"}}


class Stale(Exception):
    """The document changed since the page read it (a Kindle's check-in, or another page): look again."""


def clean_home(home):
    """A document's `home`, as the page shows it (anything it doesn't know of left out, defaults filled in)."""
    home = as_dict(home)
    out = {"pic": home.get("pic") if home.get("pic") in PICS else "none"}
    if out["pic"] == "pack":
        if isinstance(home.get("pack"), str) and SLUG.fullmatch(home["pack"]) and isinstance(home.get("id"), str) and FILE_ID.fullmatch(home["id"]):
            out["pack"], out["id"] = home["pack"], home["id"]
        else:
            out["pic"] = "other"
    elif out["pic"] == "file":
        name = home.get("name")
        if isinstance(name, str) and 0 < len(name) <= 255 and name.isprintable() and "/" not in name:
            out["name"] = name
        else:
            out["pic"] = "other"
    opacity = home.get("opacity")
    out["opacity"] = max(0, min(100, int(round(opacity)))) if isinstance(opacity, (int, float)) and not isinstance(opacity, bool) else 100
    out["invert"] = home.get("invert") is not False
    return out


def clean_sleep(sleep):
    sleep = as_dict(sleep)
    out = {"mode": sleep.get("mode") if isinstance(sleep.get("mode"), str) and MODE.fullmatch(sleep["mode"]) else "auto",
           "source": sleep.get("source") if sleep.get("source") in SOURCES else "folder"}
    if out["source"] == "hub":
        if isinstance(sleep.get("pack"), str) and SLUG.fullmatch(sleep["pack"]):
            out["pack"] = sleep["pack"]
        else:
            out["source"] = "folder"
    return out


def read(db, user_id):
    """The person's settings as their Kindles keep them: (document, the hub's version of it, whether any Kindle or page
    has given one yet). The document is the whole one (what the Kindles put in it that the page doesn't know stays)."""
    text, rev = db.state(user_id, KEY)
    doc = {}
    if text:
        try:
            got = json.loads(text)
            doc = as_dict(unpack(got.get("data"))) if isinstance(got, dict) else {}
        except ValueError:
            doc = {}
    return doc, rev, bool(text)


def shown(doc):
    """The document as the page shows it: { home, sleep }, checked."""
    return {"home": clean_home(doc.get("home") if doc else DEFAULT["home"]), "sleep": clean_sleep(doc.get("sleep") if doc else DEFAULT["sleep"])}


def save(db, user_id, rev, home, sleep):
    """`home` and `sleep` (as the page sends them: checked here) kept as a new version of the person's document, on top
    of version `rev` (raises Stale when it isn't the hub's any more). Returns the new version."""
    with db.lock:
        doc, now, _known = read(db, user_id)
        if rev != now:
            raise Stale()
        for key, value in (("home", clean_home(home)), ("sleep", clean_sleep(sleep))):
            # (the parts the page set, over what was there: anything a Kindle keeps there that the page doesn't know stays)
            kept = as_dict(doc.get(key))
            for drop in ("pack", "id", "name"):
                kept.pop(drop, None)
            kept.update(value)
            doc[key] = kept
        doc["v"] = 1
        text = json.dumps({"v": 1, "data": pack(doc)}, separators=(",", ":"), sort_keys=True)
        if len(text.encode()) > STATE_LIMIT:
            raise ValueError("too big")
        return db.set_state(user_id, KEY, text)


def own_pack(library, person, make=False):
    """The person's own "Your pictures" wallpaper pack (where this page's uploads go): its id, or None (made when `make`)."""
    with library.db.lock:
        row = library.db.one("SELECT id FROM picture_packs WHERE kind = ? AND owner = ? AND origin = ? ORDER BY id LIMIT 1",
                             (library.kind, person, OWN_ORIGIN))
        if row:
            return row["id"]
        return library.add_pack(OWN_PACK, origin=OWN_ORIGIN, owner=person) if make else None


def view(hub, person):
    """What the page shows for `person` (a users row): their settings, the hub's version of them, and the wallpaper packs
    their Kindles can download (their own first), each picture with its tile."""
    library = hub.wallpapers
    doc, rev, known = read(hub.db, person["id"])
    packs = []
    for one in library.packs((person["id"], True)):
        items = [{"id": item["file"], "name": item["name"], "type": item["type"], "tile": item["tile_file"]}
                 for item in library.items(one["id"]) if item["type"] in ("jpg", "png")]
        packs.append({"id": one["id"], "slug": one["slug"], "name": one["name"], "own": one["owner"] == person["id"], "items": items})
    packs.sort(key=lambda one: not one["own"])  # (theirs first, each in its place)
    return {"rev": rev, "known": known, "settings": shown(doc), "packs": packs, "upload": own_pack(library, person["id"]),
            "limits": {"bytes": library.what["max_bytes"], "items": library.what["max_items"]}}
