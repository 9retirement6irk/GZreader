"""The daily paper's feeds, kept for each person (the hub's Daily paper page).

A person's paper has two parts. The plain part, { "enabled": bool,
"defaults": { id: bool }, "sections"?: { name: false } }: whether the paper
is on, which of GZreader's own feeds are ticked (for a paper a Kindle makes
itself), and the sections the person turned off (set only on the hub, on
their page: a device's state never changes them; a device leaves them out of
the paper it makes itself, and the hub out of the one it makes). And their own feeds, whose addresses can carry a key:
those the hub keeps only sealed under the person's vault key (see "The
vault" in README.md; label "gzhub:paper:<person id>"), a JSON list of
{ "url", "name"?, "topic"?, "on" } that the hub can't read. They're edited
on a manager's Users page (whose padlock has the passphrase) or on the person's
devices (which hold their key). Devices send and take both parts at
check-in.
"""
import json
import re

MAX_FEEDS = 24      # (gzreader_daily.lua's MAX_FEEDS)
SEALED_LIMIT = 24 * 1024   # bytes of the sealed list of a person's own feeds

# GZreader's own feeds, as in plugins/gzreader.koplugin/gzreader_daily.lua
# (DEFAULT_FEEDS; a test keeps the two the same): id, topic, name, site, and
# whether it's there to tick on rather than on from the start.
DEFAULT_FEEDS = [
    ("bbc-world", "World", "BBC News", "bbci.co.uk", False),
    ("npr-news", "World", "NPR", "npr.org", False),
    ("ars", "Technology", "Ars Technica", "arstechnica.com", False),
    ("bbc-tech", "Technology", "BBC News", "bbci.co.uk", False),
    ("hn", "Technology", "Hacker News", "hnrss.org", True),
    ("nasa", "Science", "NASA", "nasa.gov", False),
    ("bbc-science", "Science", "BBC News", "bbci.co.uk", False),
    ("npr-science", "Science", "NPR", "npr.org", True),
    ("lithub", "Books", "Literary Hub", "lithub.com", False),
    ("atlas", "Curiosities", "Atlas Obscura", "atlasobscura.com", False),
    ("npr-strange", "Curiosities", "NPR Strange News", "npr.org", False),
    ("gnn", "Good news", "Good News Network", "goodnewsnetwork.org", False),
    ("positive-news", "Good news", "Positive News", "positive.news", False),
    ("reasons-cheerful", "Good news", "Reasons to be Cheerful", "reasonstobecheerful.world", True),
]


def default_on(state, feed_id, off_at_first):
    value = (state or {}).get("defaults", {}).get(feed_id)
    return value if isinstance(value, bool) else not off_at_first


def clean(state):
    """The plain part from a device or a form, kept to known shapes; None if it isn't one."""
    if not isinstance(state, dict):
        return None
    defaults = {}
    raw = state.get("defaults")
    for key, value in (raw.items() if isinstance(raw, dict) else []):
        if isinstance(key, str) and re.fullmatch(r"[a-z0-9-]{1,40}", key) and isinstance(value, bool) and len(defaults) < 100:
            defaults[key] = value
    out = {"enabled": state.get("enabled") is True, "defaults": defaults}
    off = sections_off(state)
    if off:
        out["sections"] = {name: False for name in sorted(off)}
    return out


def sections_off(state):
    """The names of the sections a person turned off (a set): from a state's `sections`, { name: false }."""
    raw = (state or {}).get("sections")
    off = set()
    for key, value in (raw.items() if isinstance(raw, dict) else []):
        if isinstance(key, str) and value is False and 0 < len(key.strip()) <= 40 and len(off) < 40:
            off.add(key.strip())
    return off


def empty():
    return {"enabled": False, "defaults": {}}


def scrub(db):
    """Take out of the database any feed addresses an earlier hub kept readable (the devices have them, and bring them back sealed)."""
    for row in db.all("SELECT user_id, state FROM papers WHERE state LIKE '%\"feeds\"%'"):
        try:
            kept = clean(json.loads(row["state"])) or empty()
        except ValueError:
            kept = empty()
        db.run("UPDATE papers SET state = ?, rev = rev + 1 WHERE user_id = ?", (json.dumps(kept, sort_keys=True), row["user_id"]))
