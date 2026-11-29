"""The daily paper's feeds, kept for each person (the hub's Daily paper page).

A person's paper is { "enabled": bool, "defaults": { id: bool }, "feeds":
[ { "url", "name"?, "topic"?, "on": bool } ] }: whether the paper is on,
which of GZreader's own feeds are ticked, and their own feeds. Devices send
and take it at check-in (see README.md). A feed's address can carry a key:
pages show a feed by its name and site, and nothing here is ever logged.
"""
import re

MAX_FEEDS = 24      # (gzreader_daily.lua's MAX_FEEDS)
URL_LIMIT = 500
NAME_LIMIT = 80
TOPIC_LIMIT = 40
OWN_TOPIC = "Your feeds"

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


def one_line(text, limit):
    return re.sub(r"[\x00-\x1f\x7f]+", " ", str(text or "")).strip()[:limit]


def normalize_url(text):
    """A feed's address as typed or pasted (feed:// and no scheme allowed), or None."""
    if not isinstance(text, str):
        return None
    text = text.strip()
    if not text or len(text) > URL_LIMIT:
        return None
    if re.match(r"(?i)feed:https?://", text):
        text = text[5:]
    text = re.sub(r"(?i)^feed://", "https://", text)
    if not re.match(r"[A-Za-z][A-Za-z0-9+.-]*://", text):
        text = "https://" + text
    if not re.match(r"https?://[^/\s?#]+\.[^/\s?#]+", text) or re.search(r"[\s\x00-\x1f\x7f]", text):
        return None
    return text


def site(url):
    """How a feed shows in lists: its site only."""
    match = re.match(r"https?://([^/?#:]+)", url or "")
    name = match.group(1) if match else "?"
    return re.sub(r"^feeds?\.", "", re.sub(r"^www\.", "", name))


def default_on(state, feed_id, off_at_first):
    value = (state or {}).get("defaults", {}).get(feed_id)
    return value if isinstance(value, bool) else not off_at_first


def clean(state):
    """`state` from a device or a form, kept to known shapes; None if it isn't one."""
    if not isinstance(state, dict):
        return None
    defaults = {}
    raw = state.get("defaults")
    for key, value in (raw.items() if isinstance(raw, dict) else []):
        if isinstance(key, str) and re.fullmatch(r"[a-z0-9-]{1,40}", key) and isinstance(value, bool) and len(defaults) < 100:
            defaults[key] = value
    feeds, seen = [], set()
    for item in state.get("feeds") if isinstance(state.get("feeds"), list) else []:
        url = normalize_url(item.get("url")) if isinstance(item, dict) else None
        if not url or url in seen or len(feeds) >= MAX_FEEDS:
            continue
        seen.add(url)
        entry = {"url": url, "on": item.get("on") is not False}
        name, topic = one_line(item.get("name"), NAME_LIMIT), one_line(item.get("topic"), TOPIC_LIMIT)
        if name:
            entry["name"] = name
        if topic:
            entry["topic"] = topic
        feeds.append(entry)
    return {"enabled": state.get("enabled") is True, "defaults": defaults, "feeds": feeds}


def empty():
    return {"enabled": False, "defaults": {}, "feeds": []}


def parse_lines(text):
    """Pasted feeds, one a line: an address, "Name | address" or "Section | Name | address"; "#" starts a comment.

    Returns (entries, how many lines weren't an address)."""
    out, bad = [], 0
    for line in str(text or "").replace("\r", "").split("\n"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = [part.strip() for part in line.split("|")]
        url = normalize_url(parts[-1])
        if not url:
            bad += 1
            continue
        entry = {"url": url, "on": True}
        if len(parts) >= 2 and parts[-2]:
            entry["name"] = one_line(parts[-2], NAME_LIMIT)
        if len(parts) >= 3 and parts[-3]:
            entry["topic"] = one_line(parts[-3], TOPIC_LIMIT)
        out.append(entry)
    return out, bad
