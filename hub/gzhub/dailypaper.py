"""The daily paper made on the hub (owner, 2026-12-18: "could the hub act as a daily paper proxy … faster at
fetching articles and ai cost could decrease by just summarizing and laying out articles on the hub itself … include/
remove articles based on what news sources the user has selected", then "make kindles send a persons feeds to the hub
automatically").

A Kindle sends its person's feeds (GZreader's own that are ticked, and their own, addresses and all) only with a request
for an edition, once GET /api/v1/paper/status says the hub makes papers (never at check-in). The hub keeps them in a file of its own for each person
(<data>/paper/feeds/<id>.json, mode 600; not in the database, so the nightly database copies don't carry them: some
addresses carry a key), and deletes them when Make the paper on the hub is turned off. An address is never logged: its
site only.

    POST /api/v1/paper/edition  { day, tz, feeds: [ {url, name, topic} ], full, pictures, ai, ai_order, good, screen: {w, h, colour} }
        → 200 the edition, in the shape gzreader_daily.lua keeps (sections of stories, `failed`, `full`, `summaries`,
          `ai_order` when the hub's AI chose the order, `made_by = "hub"`), each story's picture as `pic = {id, kind}`
        → 202 { wait }: being made; ask again in `wait` seconds (a reverse proxy may cut a long request)
    GET  /api/v1/paper/pictures/<id>   a story's picture (the hub fetched it)

What it saves:
- Every feed, story page and picture is fetched once for the whole household, in parallel, and kept for a while (a
  feed 75 minutes, a page 2 days, a picture 3 days), so the second Kindle's paper costs nothing to fetch.
- A story's summary is asked for once, whoever's paper it's in, and kept 4 days (a story still in the feeds the next
  day isn't summarised again). Through the hub's AI gateway (gzhub/aigateway.py): counted on the AI page under the
  Kindle that asked (under "The hub" for those made ahead), and within its limits. With the hub's AI off, the Kindle
  summarises with its own key as before.
- Made ahead: between 4 and 5 in the morning (the person's time, from their Kindle), the hub warms all of it for
  everyone who read a paper made here in the last week.
- Laid out for the Kindle: of a picture the feed or page offers in several sizes, the smallest that fills the
  Kindle's screen width; with pictures on, the AI's order opens with a story that has a picture.

What the household says (Customization → Daily paper, clean_settings): its sources (which of GZreader's own feeds are
in everyone's paper, whatever a Kindle ticked: a Kindle's own ticks are for a paper it makes itself; and its own feeds,
each on or off), the order for everyone's paper (each Kindle's own, the AI editor's, mixed, newest first or by section), stories to lead with (mentioning given words, or from the
household's own feeds) or leave out, how old a story may be, and what the hub's AI is asked (notes for the editor;
the summaries' length, style and notes). An edition carries `house` for the Kindle's Daily.arrange (house_view).

The AI editor can also pick the stories (Paper.add_pick): from up to twice each feed's number, one report of a story
several outlets carry (the one it finds most factual, complete and even-handed; the story names the others, `also`),
as many from each feed and section as the day deserves within the household's numbers, and which pages aren't worth
fetching. One request a paper, kept for the same stories; without an answer to use, the paper is made as without it.

The feeds are read and the stories cut out as gzreader_feeds.lua and gzreader_article.lua do on a Kindle (the same
patterns, in Python), so a paper looks the same made either way. Standard library only.
"""
import concurrent.futures
import gzip
import hashlib
import html.entities
import json
import os
import re
import threading
import time
import urllib.error
import urllib.request
import zlib

# (gzreader_daily.lua's numbers)
PER_FEED = 5
PER_SECTION = 8
MAX_TEXT = 16000
FULL_ENOUGH = 2500
MAX_PAGE_BYTES = 2 * 1024 * 1024
MAX_FULL = 40
FULL_SECONDS = 300
MAX_BYTES = 1536 * 1024
FRESH = 36 * 3600
MAX_PICTURES = 24
MAX_PICTURE_BYTES = 700 * 1024
PICTURE_SECONDS = 180
AI_MAX = 20
AI_SECONDS = 240
AI_TEXT = 6000
AI_MIN = 600
AI_SUMMARY = 700
AI_GIVE_UP = 3
TOPICS = ["World", "Technology", "Science", "Books", "Curiosities", "Good news"]
OWN_TOPIC = "Your feeds"
MAX_LIST = 48          # feeds in a person's list (GZreader's own and theirs)
MAX_HOUSEHOLD = 12     # the household's own feeds (Customization → Daily paper), added to everyone's

# GZreader's own feeds' addresses (gzreader_daily.lua's DEFAULT_FEEDS; a test keeps them the same): the household's
# sources (Customization → Daily paper → Sources), in everyone's paper made here.
DEFAULT_URLS = {
    "bbc-world": "https://feeds.bbci.co.uk/news/world/rss.xml", "npr-news": "https://feeds.npr.org/1001/rss.xml",
    "ars": "https://feeds.arstechnica.com/arstechnica/index", "bbc-tech": "https://feeds.bbci.co.uk/news/technology/rss.xml",
    "hn": "https://hnrss.org/frontpage", "nasa": "https://www.nasa.gov/news-release/feed/",
    "bbc-science": "https://feeds.bbci.co.uk/news/science_and_environment/rss.xml", "npr-science": "https://feeds.npr.org/1007/rss.xml",
    "lithub": "https://lithub.com/feed/", "atlas": "https://www.atlasobscura.com/feeds/latest", "npr-strange": "https://feeds.npr.org/1146/rss.xml",
    "gnn": "https://www.goodnewsnetwork.org/feed/", "positive-news": "https://www.positive.news/feed/",
    "reasons-cheerful": "https://reasonstobecheerful.world/feed/",
}

FEED_KEEP = 75 * 60
PAGE_KEEP = 2 * 86400
PICTURE_KEEP = 3 * 86400
SUMMARY_KEEP = 4 * 86400
EDITION_KEEP = 30 * 60
WARM_FROM, WARM_TO = 4, 5   # the hours (the person's) the paper is made ahead
WARM_READERS = 7 * 86400    # … for those who read one made here this recently
WAIT = 8                    # seconds a request waits for an edition before it's told to come back

# The household's say in the paper (Customization → Daily paper; owner, 2026-12-18: "can you add more options to the
# daily paper hub for sorting and options for ai prompting"): the order, the stories it leads with or leaves out, how
# fresh they are, and what the hub's AI is asked.
ORDERS = ("kindle", "ai", "mixed_good", "mixed", "newest", "sections")
FRESH_CHOICES = (12, 24, 36, 48, 72)          # hours
LENGTHS = {"short": ("in 1 or 2 plain sentences, about 30 to 45 words", 200, 500),      # (asked, max_tokens, bytes kept)
           "usual": ("in 2 to 4 plain sentences, about 60 to 90 words", 300, AI_SUMMARY),
           "long": ("in 4 to 6 plain sentences, about 110 to 150 words", 450, 1200)}
STYLES = {"neutral": "Neutral tone, no opinion",
          "plain": "Plain, everyday words and short sentences, explaining any term a general reader might not know; neutral tone, no opinion",
          "young": "Written for a reader of about ten: simple words, short sentences, calm and kind, without frightening or graphic detail; no opinion"}
MAX_WORDS = 20            # words or phrases to lead with, or to leave out
MAX_NOTES = 500           # characters of notes for the editor
MAX_SUMMARY_NOTES = 300   # … for the summaries
GOOD_TOPIC, GOOD_WEIGHT = "Good news", 3   # (gzreader_daily.lua's, for its mix)

SUMMARY_TEMPLATE = ("You write the short summaries a newspaper prints under its headlines. "
                    "Given a news story, reply with a summary of it {length}. "
                    "Say what happened, to whom, where and why it matters, using only what the story says. "
                    "{style}, no preamble, no headline, no lists, no formatting: only the summary.")
SUMMARY_SYSTEM = SUMMARY_TEMPLATE.format(length=LENGTHS["usual"][0], style=STYLES["neutral"])
NOTES_FOR_SUMMARY = "\n\nThe household's notes for the summaries (the reply is still only the summary):\n"
NOTES_FOR_ORDER = ("\n\nThe household's notes for the editor (follow them for the order; every story still appears once, "
                   "and the reply is still JSON only):\n")
ORDER_SYSTEM = ("You are the editor of a small daily newspaper read on an e-reader. "
                "You are given the day's stories, numbered, each with its section and how it begins. "
                "Put them in the order the paper should print them: open with good, hopeful or uplifting news, "
                "keep plenty of good news near the front, mix the sections so the same one doesn't run on, "
                "and put what matters or interests most early. Every story once. "
                "Reply with JSON only: {\"order\":[numbers]}.")
ORDER_SYSTEM_PLAIN = ("You are the editor of a small daily newspaper read on an e-reader. "
                      "You are given the day's stories, numbered, each with its section and how it begins. "
                      "Put them in the order the paper should print them: mix the sections so the same one doesn't run on, "
                      "and put what matters or interests most early. Every story once. "
                      "Reply with JSON only: {\"order\":[numbers]}.")
PICTURE_FIRST = (" Stories marked (picture) have a photograph: the paper opens with one of them.")


# The AI editor picks the stories (owner, 2026-12-19: "can the AI editor also be used to make these settings dynamic.
# Like if multiple outlets have the same story it could choose the best most unbiased one"): it reads more of each
# feed than the paper prints and chooses what goes in, one report of a story several outlets carry, as many from each
# feed and section as the day deserves (the household's numbers its limits), and which pages are worth fetching.
POOL_TIMES = 2          # each feed's newest stories it reads: twice the household's number…
POOL_PER_FEED = 12      # … at most this many from a feed
MAX_POOL = 120          # … and in all
POOL_TEXT = 200         # bytes of how a story begins, with its headline
PICK_KEEP = 12 * 3600   # a pick kept for the same stories (any of the household's papers with them)
MAX_ALSO = 4            # other outlets named under a story
PICK_SYSTEM = ("You are the editor of a small daily newspaper read on an e-reader. "
               "You are given today's candidate stories from the reader's news feeds, numbered, each with its section, its outlet, "
               "its headline and how it begins. Choose the stories the paper prints. "
               "When several outlets report the same event, print one report of it: the one that is most factual, complete and even-handed, "
               "with the least loaded, sensational or one-sided language (judge how each is written, not which outlet wrote it), "
               "and list the others under \"same\" with the one you printed. "
               "Leave out trivial, promotional and near-empty items. "
               "Print as many as the day's news deserves, at most {per_feed} from any one outlet and {per_section} in any one section: "
               "with those limits the paper would print {usual} today; print fewer on a quiet day, but at least {least}. "
               "Under \"feed_only\", list the printed stories whose own web page isn't worth fetching: not an article (a video, podcast, "
               "live updates, gallery, listing or advert), or already whole in the feed. "
               "Reply with JSON only: {{\"pick\":[numbers, most important first],\"same\":{{\"printed number\":[numbers]}},\"feed_only\":[numbers]}}.")
NOTES_FOR_PICK = "\n\nThe household's notes for the editor (follow them for what to print; the reply is still JSON only):\n"


def pick_system(per_feed=PER_FEED, per_section=PER_SECTION, usual="N", least="a third of N", notes=""):
    """What the AI editor is told when it picks the stories."""
    return PICK_SYSTEM.format(per_feed=per_feed, per_section=per_section, usual=usual, least=least) + (NOTES_FOR_PICK + notes if notes else "")


def least_of(usual):
    """The fewest stories the AI editor may print: a third of the usual paper, 5 at least (or all when fewer)."""
    return max(min(usual, 5), usual // 3)


def pick_from(reply, count):
    """The AI editor's pick, read from its answer, for `count` candidates: { pick: [n, …] (each once, most important
    first), same: { n: [m, …] } (set aside for a printed one), feed_only: {n, …} (printed, no page fetched) }, or None."""
    m = re.search(r"\{.*\}", reply or "", re.S)
    try:
        data = json.loads(m.group(0)) if m else None
    except ValueError:
        data = None
    if not isinstance(data, dict) or not isinstance(data.get("pick"), list):
        return None

    def num(v):
        n = v if isinstance(v, int) and not isinstance(v, bool) else (int(v) if isinstance(v, str) and v.strip().isdigit() else None)
        return n if n is not None and 1 <= n <= count else None
    pick = []
    for v in data["pick"]:
        n = num(v)
        if n and n not in pick:
            pick.append(n)
    if not pick:
        return None
    printed, used, same = set(pick), set(pick), {}
    groups = data.get("same") if isinstance(data.get("same"), dict) else {}
    for k, vs in groups.items():
        n = num(k)
        if n in printed and isinstance(vs, list):
            others = []
            for x in (num(v) for v in vs):
                if x and x not in used:
                    used.add(x)
                    others.append(x)
            if others:
                same[n] = others
    marks = data.get("feed_only") if isinstance(data.get("feed_only"), list) else []
    feed_only = {n for n in (num(v) for v in marks) if n in printed}
    return {"pick": pick, "same": same, "feed_only": feed_only}


def order_system(good=True, pictures=False, notes=""):
    """What the AI editor is told when it puts a paper in order."""
    return (ORDER_SYSTEM if good else ORDER_SYSTEM_PLAIN) + (PICTURE_FIRST if pictures else "") + (NOTES_FOR_ORDER + notes if notes else "")


def summary_system(length="usual", style="neutral", notes=""):
    """What the AI is told when it summarises a story: the household's length, style and notes."""
    return SUMMARY_TEMPLATE.format(length=LENGTHS.get(length, LENGTHS["usual"])[0], style=STYLES.get(style, STYLES["neutral"])) + (
        NOTES_FOR_SUMMARY + notes if notes else "")


def summary_sig(how):
    """Summaries written another way are kept apart from the usual ones: "" for the usual, else a short mark."""
    length, style, notes = (list(how) + ["usual", "neutral", ""][len(how):]) if how else ("usual", "neutral", "")
    return "" if (length, style, notes) == ("usual", "neutral", "") else _id("%s|%s|%s" % (length, style, notes))[:10]


def summary_key(item, how=None):
    sig = summary_sig(how)
    return _id((item.get("link") or "") + "|" + item["title"] + ("|" + sig if sig else ""))


# Sections the hub's AI writes (owner, 2026-12-19: "I'd like the hub to be able to create sections too with ai, so it
# could create a horoscope"): a name and what to write, written once a day for the household, at the back of the paper.
MAX_AI_SECTIONS = 6
MAX_AI_PROMPT = 600          # characters of what a section's AI is asked to write
AI_SECTION_ITEMS = 12        # pieces in one section, at most
AI_SECTION_TOKENS = 1800
AI_SECTION_RETRY = 15 * 60   # after no answer it could use, not asked again for this long
AI_SECTION_KEEP = 3 * 86400  # a day's section kept this long
AI_WRITER = "Written by the hub's AI"
AI_SECTION_SYSTEM = ("You write one section of a household's small daily newspaper, read on an e-reader. Today is {date}. "
                     "The section is called \"{name}\"; the household's instructions for it follow. Write it fresh for today, "
                     "in plain, warm, clear words for every reader of the household, children included. Give no medical, legal or "
                     "financial advice, and don't present made-up news or facts about the real world as true. "
                     "Reply with JSON only: {{\"items\":[{{\"title\":\"a short headline\",\"text\":\"the piece\"}}]}}, "
                     "1 to {most} items, each headline at most 80 characters and each piece at most 1200.")


def date_text(day):
    """"Saturday, December 20, 2026" for "2026-12-20" (the day itself when it isn't one)."""
    try:
        t = time.strptime(day, "%Y-%m-%d")
    except (ValueError, TypeError):
        return str(day)
    return time.strftime("%A, %B ", t) + str(t.tm_mday) + time.strftime(", %Y", t)


def ai_section_system(name, day):
    """What the AI is told when it writes one of the household's sections for `day`."""
    return AI_SECTION_SYSTEM.format(date=date_text(day), name=name, most=AI_SECTION_ITEMS)


def ai_items_from(reply, name):
    """The pieces of a section the AI wrote ([ {title, text} ], AI_SECTION_ITEMS at most; a piece with no headline
    has the section's name), from its answer, or None."""
    m = re.search(r"\{.*\}", reply or "", re.S)
    try:
        data = json.loads(m.group(0)) if m else None
    except ValueError:
        data = None
    items = data.get("items") if isinstance(data, dict) else None
    out = []
    for it in items if isinstance(items, list) else []:
        if isinstance(it, dict) and isinstance(it.get("text"), str) and it["text"].strip():
            title = re.sub(r"\s+", " ", it["title"]).strip() if isinstance(it.get("title"), str) else ""
            out.append({"title": cut(title, 160) or name, "text": cut(it["text"].strip(), 2400)})
        if len(out) >= AI_SECTION_ITEMS:
            break
    return out or None


def back_order(edition):
    """The stories of the sections at the back of the paper (`back`: the AI's), in their order: [ {s, i} ]."""
    return [{"s": s + 1, "i": i + 1} for s, sec in enumerate(edition.get("sections") or []) if sec.get("back")
            for i in range(len(sec["items"]))]


def words(raw):
    """Words or phrases (the form's "a, b, c", or a list): each once (any case), MAX_WORDS at most, 40 characters each."""
    parts = raw.split(",") if isinstance(raw, str) else (raw if isinstance(raw, list) else [])
    out, seen = [], set()
    for p in parts:
        if not isinstance(p, str):
            continue
        p = re.sub(r"\s+", " ", re.sub(r"[\x00-\x1f\x7f]", " ", p)).strip()[:40].strip()
        if p and p.lower() not in seen:
            seen.add(p.lower())
            out.append(p)
        if len(out) >= MAX_WORDS:
            break
    return out


def notes_text(raw, limit):
    """Notes typed for the AI: control characters out, at most two line breaks running, `limit` characters."""
    if not isinstance(raw, str):
        return ""
    s = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", "", raw.replace("\r\n", "\n").replace("\r", "\n"))
    return re.sub(r"\n{3,}", "\n\n", s).strip()[:limit].strip()


def mentions(item, phrases):
    """Does the story's headline, or how it begins (its first 400 characters), mention one of `phrases`? Whole
    words, any case."""
    if not phrases:
        return False
    hay = (item.get("title") or "") + "\n" + (item.get("text") or "")[:400]
    return any(re.search(r"(?<!\w)" + re.escape(p) + r"(?!\w)", hay, re.I) for p in phrases)


# ---------------------------------------------------------------- text (gzreader_feeds.lua)

def site(url):
    m = re.match(r"^https?://([^/?#:]+)", url or "")
    host = m.group(1) if m else "?"
    return re.sub(r"^feeds?\.", "", re.sub(r"^www\.", "", host))


def _entity(m):
    if m.group(1) == "#":
        name = m.group(2)
        try:
            cp = int(name[1:], 16) if name[:1] in "xX" else int(name)
        except ValueError:
            return m.group(0)
        if cp == 160:
            return " "
        try:
            return chr(cp)
        except (ValueError, OverflowError):
            return m.group(0)
    return html.entities.html5.get(m.group(2) + ";", m.group(0))


def entities(s):
    return re.sub(r"&(#?)(\w+);", _entity, s) if "&" in s else s


def cut(s, limit):
    """`s` cut to at most `limit` bytes of UTF-8, at a word when there's one near, with "…" when something was cut."""
    raw = s.encode("utf-8")
    if len(raw) <= limit:
        return s
    part = raw[:limit].decode("utf-8", "ignore")
    at = max(part.rfind(" "), part.rfind("\n"), part.rfind("\t"))
    if at > 0 and len(part[:at].encode("utf-8")) > limit * 0.8:
        part = part[:at]
    return re.sub(r"[\s\W_]+$", "", part) + "\u2026"


def text(markup):
    """HTML as plain text: paragraphs separated by an empty line, list items as "• …"."""
    s = str(markup or "")
    if not s:
        return ""
    s = re.sub(r"\r\n?", "\n", s)
    s = re.sub(r"<!--.*?-->", "", s, flags=re.S)
    for name in ("script", "style", "figcaption", "iframe", "noscript", "svg"):
        s = re.sub(r"<%s[\s>].*?</%s\s*>" % (name, name), " ", s, flags=re.S | re.I)
    if "<" in s:
        s = re.sub(r"\s*\n\s*", " ", s)
        s = re.sub(r"<br\s*/?>", "\n", s, flags=re.I)
        s = re.sub(r"<li(\s[^>]*)?>", "\n\u2022 ", s, flags=re.I)
        s = re.sub(r"</?p(\s[^>]*)?\s*>", "\n\n", s, flags=re.I)
        s = re.sub(r"</?(div|h\d|blockquote|ul|ol)\b[^>]*>", "\n\n", s, flags=re.I)
        s = re.sub(r"</tr\s*>", "\n", s, flags=re.I)
        s = re.sub(r"<[^>]*>", "", s)
    s = entities(s).replace("\u00a0", " ")
    s = re.sub(r"[ \t\f\v]+", " ", s)
    s = re.sub(r" ?\n ?", "\n", s)
    s = re.sub(r"\n\n\n+", "\n\n", s)
    return s.strip()


def one_line(s):
    return re.sub(r"\s+", " ", text(s))


MONTHS = {m: i + 1 for i, m in enumerate(["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"])}
ZONES = {"gmt": 0, "ut": 0, "utc": 0, "z": 0, "est": -5, "edt": -4, "cst": -6, "cdt": -5, "mst": -7, "mdt": -6, "pst": -8, "pdt": -7}


def _offset(zone):
    zone = (zone or "").lower()
    if zone in ZONES:
        return ZONES[zone] * 3600
    m = re.match(r"^([+-])(\d\d):?(\d\d)$", zone)
    return ((-1 if m.group(1) == "-" else 1) * (int(m.group(2)) * 3600 + int(m.group(3)) * 60)) if m else 0


def _timegm(y, mo, d, hh=0, mm=0, ss=0):
    import calendar
    try:
        return calendar.timegm((int(y), int(mo), int(d), int(hh), int(mm), int(ss or 0)))
    except (ValueError, OverflowError):
        return None


def date(s):
    """A feed's date as UTC seconds (RSS's and Atom's forms), or None."""
    s = (s or "").strip()
    m = re.match(r"^(\d{4})-(\d\d)-(\d\d)[Tt ](\d\d):(\d\d):?(\d*)(.*)$", s)
    if m:
        t = _timegm(m.group(1), m.group(2), m.group(3), m.group(4), m.group(5), m.group(6) or 0)
        return t - _offset(re.sub(r"\s", "", re.sub(r"^[.,]\d+", "", m.group(7)))) if t is not None else None
    m = re.match(r"^(\d{4})-(\d\d)-(\d\d)$", s)
    if m:
        return _timegm(m.group(1), m.group(2), m.group(3), 12)
    m = re.search(r"(\d\d?)\s+([A-Za-z]{3})[A-Za-z]*\s+(\d{2,4})\s+(\d\d?):(\d\d):?(\d*)\s*([A-Za-z\d:+-]*)", s)
    if not m or m.group(2).lower() not in MONTHS:
        return None
    year = int(m.group(3))
    if year < 100:
        year += 2000 if year < 70 else 1900
    t = _timegm(year, MONTHS[m.group(2).lower()], m.group(1), m.group(4), m.group(5), m.group(6) or 0)
    return t - _offset(m.group(7)) if t is not None else None


# ---------------------------------------------------------------- XML, loosely (as gzreader_feeds.lua reads it)

def element(block, name, start=0):
    """(content, attrs, end) of the first <name …>…</name> at or after `start`, or None."""
    m = re.compile(r"<" + re.escape(name) + r"([\s/>])").search(block, start)
    if not m:
        return None
    if m.group(1) == ">":
        attrs, close = "", m.end() - 1
    else:
        close = block.find(">", m.end() - 1)
        if close < 0:
            return None
        attrs = block[m.end() - 1:close]
    if attrs.endswith("/") or m.group(1) == "/":
        return "", attrs, close + 1
    c = re.compile(r"</" + re.escape(name) + r"\s*>").search(block, close + 1)
    if not c:
        return None
    return block[close + 1:c.start()], attrs, c.end()


def unxml(raw):
    if not raw:
        return ""
    out, pos = [], 0
    while True:
        s = raw.find("<![CDATA[", pos)
        if s < 0:
            out.append(entities(raw[pos:]))
            break
        out.append(entities(raw[pos:s]))
        e = raw.find("]]>", s + 9)
        if e < 0:
            out.append(raw[s + 9:])
            break
        out.append(raw[s + 9:e])
        pos = e + 3
    return "".join(out)


def attr(attrs, name):
    if not attrs:
        return None
    m = re.search(r"(?:^|[\s\"'])" + re.escape(name) + r"\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", attrs)
    return entities(m.group(1) if m.group(1) is not None else m.group(2)) if m else None


def _all(block, name):
    start = 0
    while True:
        got = element(block, name, start)
        if not got:
            return
        yield got
        start = got[2]


def _link(block):
    best = None
    for content, attrs, _end in _all(block, "link"):
        href = attr(attrs, "href")
        if href:
            rel = (attr(attrs, "rel") or "alternate").lower()
            if rel == "alternate":
                best = href
                break
            best = best or (href if rel not in ("self", "enclosure", "replies") else None)
        else:
            t = unxml(content).strip()
            if t:
                best = t
                break
    if not best:
        g = element(block, "guid")
        if g and (attr(g[1], "isPermaLink") or "true").lower() != "false":
            best = unxml(g[0]).strip()
    return best if best and re.match(r"^https?://\S+$", best) else None


def without_post_line(s):
    at = s.rfind("The post ")
    if at >= 0 and re.match(r"^The post .*? appeared first on [^\n]*?\.?\s*$", s[at:], re.S):
        return s[:at].rstrip()
    return s


def _body(block, max_text):
    best = ""
    for name in ("content:encoded", "content", "description", "summary"):
        got = element(block, name)
        if got and got[0]:
            kind = (attr(got[1], "type") or "html").lower()
            if kind == "xhtml":
                t = text(got[0])
            elif kind == "text":
                t = text(unxml(got[0]).replace("&", "&amp;").replace("<", "&lt;"))
            else:
                t = text(unxml(got[0]))
            t = without_post_line(t)
            if len(t.encode("utf-8")) > len(best.encode("utf-8")):
                best = t
    return cut(best, max_text)


def _ok_url(u):
    if not isinstance(u, str):
        return None
    u = u.strip()
    if u.startswith("//"):
        u = "https:" + u
    return u if re.match(r"^https?://[^\s\"'<>]+$", u) else None


def _width(attrs):
    try:
        return int(attr(attrs, "width") or 0)
    except ValueError:
        return 0


def _pictures(block):
    """A story's pictures as the feed names them: [ (url, width or 0) ], the feed's choice first (gzreader_feeds.lua's
    `picture`), then the other sizes it offers of it."""
    found = []
    for content, attrs, _e in _all(block, "media:content"):
        kind = (attr(attrs, "type") or attr(attrs, "medium") or "image").lower()
        u = _ok_url(attr(attrs, "url"))
        if u and "image" in kind:
            found.append((u, _width(attrs)))
    if found:
        return found
    t = element(block, "media:thumbnail")
    if t and _ok_url(attr(t[1], "url")):
        return [(_ok_url(attr(t[1], "url")), _width(t[1]))]
    for _c, attrs, _e in _all(block, "enclosure"):
        if (attr(attrs, "type") or "").lower().startswith("image/") and _ok_url(attr(attrs, "url")):
            return [(_ok_url(attr(attrs, "url")), 0)]
    for _c, attrs, _e in _all(block, "link"):
        if (attr(attrs, "rel") or "").lower() == "enclosure" and (attr(attrs, "type") or "").lower().startswith("image/") and _ok_url(attr(attrs, "href")):
            return [(_ok_url(attr(attrs, "href")), 0)]
    for name in ("content:encoded", "content", "description", "summary"):
        got = element(block, name)
        if got and got[0]:
            for tag in re.findall(r"<img\s[^>]*>", unxml(got[0]), re.I):
                m = re.search(r"[\s\"']src\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", tag)
                u = _ok_url(entities(m.group(1) if m and m.group(1) is not None else (m.group(2) if m else "")))
                tiny = re.search(r"width\s*=\s*[\"']?1[\"'\s>/]", tag) or re.search(r"height\s*=\s*[\"']?1[\"'\s>/]", tag)
                if u and not tiny:
                    out = [(u, _width(tag))]
                    ss = re.search(r"srcset\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", tag)
                    for part in (entities(ss.group(1) or ss.group(2) or "").split(",") if ss else []):
                        bits = part.split()
                        if len(bits) == 2 and bits[1].endswith("w") and bits[1][:-1].isdigit() and _ok_url(bits[0]):
                            out.append((_ok_url(bits[0]), int(bits[1][:-1])))
                    return out
    return []


def decode(raw, declared=None):
    """Bytes as text: Latin-1 / Windows-1252 when said so, else UTF-8 (bytes that aren't dropped)."""
    raw = raw[3:] if raw[:3] == b"\xef\xbb\xbf" else raw
    enc = (declared or "").lower()
    if not enc:
        m = re.search(rb"<\?xml[^>]*?encoding\s*=\s*[\"']([^\"']+)[\"']", raw[:200])
        enc = m.group(1).decode("ascii", "ignore").lower() if m else "utf-8"
    if enc in ("iso-8859-1", "windows-1252", "latin1", "iso-8859-15", "us-ascii"):
        return raw.decode("cp1252", "replace")
    return raw.decode("utf-8", "ignore")


def parse(raw, max_items=PER_FEED * 4, max_text=MAX_TEXT):
    """A feed's bytes → { title, items: [ {title, link, text, at, pictures} ] }, or None (not a feed)."""
    xml = decode(raw) if isinstance(raw, bytes) else raw
    atom = False
    first = re.search(r"<item[\s>]", xml)
    if not first:
        first = re.search(r"<entry[\s>]", xml)
        atom = first is not None
    head = xml[:first.start()] if first else xml
    if not first and not re.search(r"<(rss|feed|rdf:RDF|channel)[\s>]", head):
        return None
    feed = {"items": []}
    t = element(head, "title")
    if t:
        title = one_line(unxml(t[0]))
        if title:
            feed["title"] = cut(title, 80)
    name = "entry" if atom else "item"
    pos = first.start() if first else None
    while pos is not None and len(feed["items"]) < max_items:
        got = element(xml, name, pos)
        if not got:
            break
        block = got[0]
        tt = element(block, "title")
        item = {"title": cut(one_line(unxml(tt[0])), 300) if tt else "", "link": _link(block), "pictures": _pictures(block),
                "text": _body(block, max_text)}
        for dn in (("published", "updated") if atom else ("pubDate", "dc:date", "date", "published", "updated")):
            d = element(block, dn)
            at = date(unxml(d[0])) if d else None
            if at:
                item["at"] = at
                break
        if not item["title"] and item["text"]:
            item["title"] = cut(item["text"].split("\n")[0], 100)
        if item["title"]:
            feed["items"].append(item)
        nxt = re.compile(r"<" + name + r"[\s>]").search(xml, got[2])
        pos = nxt.start() if nxt else None
    return feed


# ---------------------------------------------------------------- a story's page (gzreader_article.lua)

MIN_BYTES, MIN_PARAGRAPHS, MAX_HTML = 600, 3, 3 * 1024 * 1024
DROP = ("script", "style", "noscript", "svg", "nav", "header", "footer", "aside", "form", "iframe", "figure", "button", "select", "template")
JUNK = [re.compile(p) for p in (
    r"^advertisement$", r"^advertising$", r"^share this", r"^share$", r"^read more", r"^related", r"^sign up", r"^subscribe", r"^follow us",
    r"^copyright", r"all rights reserved", r"^image source", r"^image caption", r"^photo:", r"^credit:", r"^watch:", r"^listen:", r"^loading",
    r"cookies?\s+policy", r"^we use cookies", r"^skip to", r"^click here", r"^more on this story", r"^media caption", r"^getty images$")]
CAPTION_ENDS = (re.compile(r"hide caption$"), re.compile(r"toggle caption$"), re.compile(r"enlarge this image$"))


def _drop_blocks(markup, name):
    return re.sub(r"<%s[\s>].*?(</%s\s*>|$)" % (name, name), " ", markup, flags=re.S | re.I)


def paragraphs(markup):
    out = []
    pos = 0
    tag = re.compile(r"<([A-Za-z]\w*)[^>]*>")
    while True:
        m = tag.search(markup, pos)
        if not m:
            break
        name = m.group(1).lower()
        if name in ("p", "h2", "h3", "h4", "li"):
            c = re.compile(r"</%s\s*>" % name, re.I).search(markup, m.end())
            n = re.compile(r"<p[\s>]", re.I).search(markup, m.end()) if name == "p" else None
            if not c or (n and n.start() < c.start()):
                end = n.start() if n else len(markup)
                cs, ce = end, end
            else:
                cs, ce = c.start(), c.end()
            t = re.sub(r"\s+", " ", text(markup[m.end():cs])).strip()
            if t:
                low = t.lower()
                junk = len(t.encode("utf-8")) < 90 and any(p.search(low) for p in JUNK)
                if name == "li" and (len(t) < 40 or not re.search(r"[.!?:]", t)):
                    junk = True
                if not junk:
                    out.append({"text": ("\u2022 " if name == "li" else "") + t, "heading": name[0] == "h", "para": name == "p"})
            pos = max(ce, m.end())
        else:
            pos = m.end()
    return out


def _weight(paras):
    good = [p for p in paras if p["para"] and len(p["text"].encode("utf-8")) >= 60]
    return sum(len(p["text"].encode("utf-8")) for p in good), len(good)


def _parts(markup, name):
    out, pos = [], 0
    while True:
        m = re.compile(r"<%s[\s>]" % name, re.I).search(markup, pos)
        if not m:
            return out
        c = re.compile(r"</%s\s*>" % name, re.I).search(markup, m.end())
        if not c:
            out.append(markup[m.end():])
            return out
        out.append(markup[m.end():c.start()])
        pos = c.end()


def is_markup(t):
    return bool(re.search(r"<\s*[A-Za-z][\w-]*\s+[\w:-]+\s*=", t) or re.search(r"<\s*/\s*[A-Za-z][\w-]*\s*>", t) or re.search(r"<\s*iframe", t, re.I))


def tidy(lines, title=None):
    def norm(t):
        return re.sub(r"\s+", " ", (t or "").lower()).strip()
    head, out, started = norm(title), [], False
    for t in lines:
        low = norm(t)
        drop = is_markup(t) or (head and low == head) or any(p.search(low) for p in CAPTION_ENDS)
        if not drop and not started:
            if len(t.encode("utf-8")) < 60 and not re.search(r"[.!?\"\u201d]\s*$", t):
                drop = True
            else:
                started = True
        if not drop:
            out.append(t)
    return out or list(lines)


def lead_image(markup):
    for tag in re.findall(r"<meta\s[^>]*>", markup[:60000], re.I):
        low = tag.lower()
        m = re.search(r"(?:property|name)\s*=\s*[\"']([^\"']+)", low)
        if m and m.group(1) in ("og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src"):
            c = re.search(r"content\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", tag, re.I)
            u = _ok_url(entities(c.group(1) if c.group(1) is not None else c.group(2))) if c else None
            if u:
                return u
    return None


def extract(markup):
    """The story's text from its page (paragraphs separated by an empty line), or None."""
    if not markup or len(markup) > MAX_HTML or not re.search(r"<(p[\s>]|html)", markup, re.I):
        return None
    markup = re.sub(r"<!--.*?-->", " ", re.sub(r"\r\n?", "\n", markup), flags=re.S)
    for name in DROP:
        markup = _drop_blocks(markup, name)
    best, best_bytes, best_n = None, 0, 0
    for name in ("article", "main"):
        for part in _parts(markup, name):
            paras = paragraphs(part)
            b, n = _weight(paras)
            if b > best_bytes:
                best, best_bytes, best_n = paras, b, n
        if best and best_n >= MIN_PARAGRAPHS and best_bytes >= MIN_BYTES:
            break
    if not best or best_n < MIN_PARAGRAPHS or best_bytes < MIN_BYTES:
        m = re.search(r"<body[^>]*>(.*)", markup, re.S | re.I)
        best = paragraphs(m.group(1) if m else markup)
        best_bytes, best_n = _weight(best)
    if best_n < MIN_PARAGRAPHS or best_bytes < MIN_BYTES:
        return None
    while best and best[-1]["heading"]:
        best.pop()
    out, seen = [], set()
    for p in best:
        if p["text"] not in seen:
            seen.add(p["text"])
            out.append(p["text"])
    return "\n\n".join(tidy(out))


def picture_kind(data):
    if not data or len(data) < 16:
        return None
    if data[:3] == b"\xff\xd8\xff":
        return "jpg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "png"
    if data[:4] == b"GIF8":
        return "gif"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    return None


def choose_picture(pictures, width):
    """Of the sizes a story's picture comes in, the one for a screen `width` pixels across: the smallest at least
    two thirds of it, else the biggest; the feed's own choice when no sizes are known."""
    if not pictures:
        return None
    sized = [p for p in pictures if p[1] > 0]
    if not sized or not width:
        return pictures[0][0]
    want = int(width * 2 / 3)
    big = sorted([p for p in sized if p[1] >= want], key=lambda p: p[1])
    return (big[0] if big else max(sized, key=lambda p: p[1]))[0]


# ---------------------------------------------------------------- the network

class _Redirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not re.match(r"^https?://", newurl or ""):
            return None
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch(url, accept, limit, timeout=30):
    """(bytes, content type), or (None, why). Only http(s); gzip read; nothing over `limit`."""
    if not re.match(r"^https?://[^\s]+$", url or ""):
        return None, "bad address"
    req = urllib.request.Request(url, headers={"Accept": accept, "Accept-Encoding": "gzip", "User-Agent": "GZreader-hub (daily paper)"})
    try:
        with urllib.request.build_opener(_Redirects).open(req, timeout=timeout) as r:
            raw = r.read(limit + 1)
            if len(raw) > limit:
                return None, "too big"
            kind = r.headers.get("Content-Type") or ""
            if (r.headers.get("Content-Encoding") or "").lower() == "gzip":
                raw = zlib.decompressobj(16 + zlib.MAX_WBITS).decompress(raw, limit * 4)
            return raw, kind
    except urllib.error.HTTPError as e:
        return None, "http_%d" % e.code
    except (urllib.error.URLError, OSError, ValueError, zlib.error, gzip.BadGzipFile):
        return None, "unreachable"


# ---------------------------------------------------------------- the hub's paper

def _key(item):
    return re.sub(r"[\s\W_]+", " ", (item.get("title") or "").lower())


def _id(s):
    return hashlib.sha256(s.encode("utf-8")).hexdigest()[:16]


def clean_feeds(raw):
    """A Kindle's list of feeds, kept to known shapes: [ {url, name, topic} ], MAX_LIST at most."""
    out = []
    for f in raw if isinstance(raw, list) else []:
        if not isinstance(f, dict) or not isinstance(f.get("url"), str) or not re.match(r"^https?://[^\s]{3,2000}$", f["url"]):
            continue
        out.append({"url": f["url"], "name": f["name"][:80] if isinstance(f.get("name"), str) else None,
                    "topic": f["topic"][:40] if isinstance(f.get("topic"), str) else None})
        if len(out) >= MAX_LIST:
            break
    return out


def clean_settings(raw):
    """The household's settings for the paper made on the hub (Customization → Daily paper)."""
    raw = raw if isinstance(raw, dict) else {}

    def num(key, lo, hi, default):
        v = raw.get(key)
        return v if isinstance(v, int) and not isinstance(v, bool) and lo <= v <= hi else default
    feeds = []
    for f in raw.get("feeds") if isinstance(raw.get("feeds"), list) else []:
        c = clean_feeds([f])
        if c:
            c[0]["topic"] = c[0]["topic"] or "Around here"
            c[0]["on"] = f.get("on") is not False
            feeds.append(c[0])
    # (the household's sources: each of GZreader's own feeds on or off, as it comes when never set)
    from . import paper as plain
    chosen = raw.get("sources") if isinstance(raw.get("sources"), dict) else {}
    sources = {fid: chosen[fid] if isinstance(chosen.get(fid), bool) else not off for fid, _topic, _name, _site, off in plain.DEFAULT_FEEDS}
    # (the sections its AI writes: a name of their own, not one of GZreader's sections, and what to write)
    ai_sections, names = [], {t.casefold() for t in TOPICS + [OWN_TOPIC]}
    for a in raw.get("ai_sections") if isinstance(raw.get("ai_sections"), list) else []:
        if not isinstance(a, dict) or not isinstance(a.get("name"), str):
            continue
        name, prompt = re.sub(r"\s+", " ", a["name"]).strip()[:40], notes_text(a.get("prompt"), MAX_AI_PROMPT)
        if name and prompt and name.casefold() not in names and len(ai_sections) < MAX_AI_SECTIONS:
            names.add(name.casefold())
            ai_sections.append({"name": name, "prompt": prompt, "on": a.get("on") is not False})
    def pick(key, choices, default):
        v = raw.get(key)
        return v if isinstance(v, (str, int)) and not isinstance(v, bool) and v in choices else default
    return {"on": raw.get("on") is not False, "ahead": raw.get("ahead") is not False, "hour": num("hour", 0, 23, WARM_FROM),
            "per_feed": num("per_feed", 1, 10, PER_FEED), "per_section": num("per_section", 3, 16, PER_SECTION),
            "full": raw.get("full") is not False, "feeds": feeds[:MAX_HOUSEHOLD], "sources": sources, "ai_sections": ai_sections,
            # (the order and the choice of stories)
            "order": pick("order", ORDERS, "kindle"), "lead_words": words(raw.get("lead_words")),
            "lead_household": raw.get("lead_household") is True, "leave_out": words(raw.get("leave_out")),
            "fresh_hours": pick("fresh_hours", FRESH_CHOICES, FRESH // 3600),
            # (what the hub's AI is asked; the AI editor picking the stories, off unless chosen)
            "ai_pick": raw.get("ai_pick") is True,
            "ai_good": raw.get("ai_good") is not False, "editor_notes": notes_text(raw.get("editor_notes"), MAX_NOTES),
            "summary_length": pick("summary_length", tuple(LENGTHS), "usual"), "summary_style": pick("summary_style", tuple(STYLES), "neutral"),
            "summary_notes": notes_text(raw.get("summary_notes"), MAX_SUMMARY_NOTES)}


def plain_sections(by_topic, order, per_feed, per_section):
    """The paper without the AI editor picking: in each section, its feeds' newest stories taking turns (`per_feed`
    from each at most, `per_section` in all), each story once (by its headline or address) across the paper."""
    sections, seen = [], set()
    for topic in order:
        items, rnd = [], 0
        while len(items) < per_section and rnd < per_feed:
            anything = False
            for lst in by_topic[topic]:
                if rnd < len(lst):
                    anything = True
                    it = lst[rnd]
                    k = _key(it)
                    if k not in seen and not (it.get("link") and it["link"] in seen) and len(items) < per_section:
                        seen.add(k)
                        if it.get("link"):
                            seen.add(it["link"])
                        items.append(it)
            if not anything:
                break
            rnd += 1
        if items:
            sections.append({"topic": topic, "items": items})
    return sections


def house_of(s):
    """What of the household's settings goes into making an edition (an ask's `house`)."""
    return {"order": s["order"], "lead_words": s["lead_words"], "lead_household": s["lead_household"],
            "household": [f["url"] for f in s["feeds"] if f["on"]], "leave_out": s["leave_out"], "fresh": s["fresh_hours"] * 3600,
            "pick": s["ai_pick"], "ai_good": s["ai_good"], "editor_notes": s["editor_notes"],
            "summary": [s["summary_length"], s["summary_style"], s["summary_notes"]]}


def sources_of(s):
    """GZreader's own feeds the household has on (Customization → Daily paper → Sources), as feeds, in their order."""
    from . import paper as plain
    return [{"url": DEFAULT_URLS[fid], "name": name, "topic": topic} for fid, topic, name, _site, _off in plain.DEFAULT_FEEDS
            if fid in DEFAULT_URLS and s["sources"].get(fid)]


def house_view(house, lead):
    """What an edition tells the Kindle of the household's order (gzreader_daily.lua's Daily.arrange): `style` (the
    Kindle's own Story order replaced), `ai` (the AI's order used, or never), `lead` ([ {s, i} ] put first). None
    when the household leaves the order to each Kindle."""
    order = house.get("order") or "kindle"
    view = {}
    if order == "ai":
        view = {"style": "mixed_good" if house.get("ai_good", True) else "mixed", "ai": True}
    elif order in ("mixed_good", "mixed", "newest", "sections"):
        view = {"style": order, "ai": False}
    if lead:
        view["lead"] = lead
    return view or None


# ---------------------------------------------------------------- the order (gzreader_daily.lua's)

def _rng(seed):
    """gzreader_daily.lua's rng: the same numbers from the same seed."""
    s = "" if seed is None else str(seed)
    h = 5381
    for b in s.encode("utf-8"):
        h = (h * 33 + b) % 2147483647
    state = [h % 2147483646 + 1]

    def step():
        state[0] = (state[0] * 16807) % 2147483647
        return (state[0] - 1) / 2147483646
    for _i in range(4):
        step()
    return step


def mix(edition, seed, good=True):
    """gzreader_daily.lua's Daily.mix: the sections' stories mixed ([ {s, i} ]), never the same section twice running
    while another has stories left, good news leading and more of it in the first half when `good`; the same all
    day (`seed`: the day)."""
    secs = edition.get("sections") or []
    nxt = [1] * len(secs)
    total = sum(len(sec["items"]) for sec in secs)
    rand = _rng(seed)
    out, last = [], None
    while len(out) < total:
        cands = []
        for s, sec in enumerate(secs):
            left = len(sec["items"]) - nxt[s] + 1
            if left > 0:
                w = left
                if good and sec["topic"] == GOOD_TOPIC and len(out) < total / 2:
                    w = w * GOOD_WEIGHT
                cands.append((s, w))
        if len(cands) > 1 and last is not None:
            cands = [c for c in cands if c[0] != last]
        pick = None
        if not out and good:
            for c in cands:
                if secs[c[0]]["topic"] == GOOD_TOPIC:
                    pick = c
        if pick is None:
            r = rand() * sum(c[1] for c in cands)
            for c in cands:
                r -= c[1]
                if r < 0:
                    pick = c
                    break
            pick = pick or cands[-1]
        out.append({"s": pick[0] + 1, "i": nxt[pick[0]]})
        nxt[pick[0]] += 1
        last = pick[0]
    return out


def newest(edition):
    """The newest stories first, by the time their feed gives ([ {s, i} ]); those without one after; at the same
    time, each section's first, then their seconds…"""
    lst = [(s + 1, i + 1, it.get("at") if isinstance(it.get("at"), (int, float)) else None)
           for s, sec in enumerate(edition.get("sections") or []) for i, it in enumerate(sec["items"])]
    lst.sort(key=lambda x: (x[2] is None, -(x[2] or 0), x[1], x[0]))
    return [{"s": s, "i": i} for s, i, _at in lst]


def reading_order(edition):
    """[ (s, i) ] the order a Kindle reads `edition` in, as far as the hub knows it: the household's (edition's
    `house`) or the AI's, else each section's first, then their seconds…; then the household's lead first."""
    secs = edition.get("sections") or []
    house = edition.get("house") or {}
    style = house.get("style")
    if house.get("ai") is not False and edition.get("ai_order"):
        order = [(o["s"], o["i"]) for o in edition["ai_order"]]
    elif style == "newest":
        order = [(o["s"], o["i"]) for o in newest(edition)]
    elif style in ("mixed_good", "mixed"):
        order = [(o["s"], o["i"]) for o in mix(edition, edition.get("day"), style == "mixed_good")]
    elif style == "sections":
        order = [(s + 1, i + 1) for s, sec in enumerate(secs) for i in range(len(sec["items"]))]
    else:
        order, rnd = [], 0
        while True:
            row = [(s + 1, rnd + 1) for s, sec in enumerate(secs) if rnd < len(sec["items"])]
            if not row:
                break
            order += row
            rnd += 1
    seen, out = set(), []
    for s, i in order + [(s + 1, i + 1) for s, sec in enumerate(secs) for i in range(len(sec["items"]))]:
        if (s, i) not in seen and 1 <= s <= len(secs) and 1 <= i <= len(secs[s - 1]["items"]):
            seen.add((s, i))
            out.append((s, i))
    lead = {(o.get("s"), o.get("i")) for o in house.get("lead") or [] if isinstance(o, dict)}
    out = [x for x in out if x in lead] + [x for x in out if x not in lead]
    # (the sections at the back, the AI's, last, each in its order: gzreader_daily.lua's Daily.backLast)
    back = {s + 1 for s, sec in enumerate(secs) if sec.get("back")}
    return [x for x in out if x[0] not in back] + sorted(x for x in out if x[0] in back)


class Paper:
    def __init__(self, db, config, ai=None, log=None):
        self.db, self.config, self.ai = db, config, ai
        self.log = log or (lambda *a: None)
        self.fetch = fetch                                   # (for tests)
        self.clock = time.time
        self.lock = threading.Lock()
        self.generation = 0  # invalidates private paper work when disabled
        self.feeds, self.pages, self.orders = {}, {}, {}     # url → (at, parsed, why); link → (at, text, lead); key → order
        self.picks = {}                                      # the stories' key → (at, the AI editor's pick)
        self.pics = {}                                       # url → (at, id, kind) or (at, None, why)
        self.jobs = {}                                       # device id → { done, edition, started, ask }
        self.previews = {}                                   # what's previewed ("person:3", "household") → the same
        self.busy = {}                                       # url → Event (one fetch at a time of each)
        self.written, self.ai_tried = {}, {}                 # an AI section's key → (at, pieces, why); → when its AI last failed
        self.dir = os.path.join(config.data_dir, "paper")
        for d in (self.dir, os.path.join(self.dir, "feeds"), os.path.join(self.dir, "pictures")):
            os.makedirs(d, mode=0o700, exist_ok=True)
        self.db.run("CREATE TABLE IF NOT EXISTS paper_summaries (key TEXT PRIMARY KEY, summary TEXT NOT NULL, at INTEGER NOT NULL)")
        self.db.run("CREATE TABLE IF NOT EXISTS paper_ai_sections (key TEXT PRIMARY KEY, items TEXT NOT NULL, at INTEGER NOT NULL)")
        if not self.settings()["on"]:
            self._discard_personal_feeds()

    # ------------------------------------------------------------ the household's settings
    def settings(self):
        row = self.db.one("SELECT value FROM hub_settings WHERE key = 'paper_hub'")
        try:
            return clean_settings(json.loads(row["value"]) if row else {})
        except ValueError:
            return clean_settings({})

    def save(self, s):
        s = clean_settings(s)
        with self.lock:
            self.db.run("INSERT INTO hub_settings (key, value) VALUES ('paper_hub', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        (json.dumps(s),))
            if not s["on"]:
                self._discard_personal_feeds()

    def _discard_personal_feeds(self):
        """Under the paper lock (or at startup). Do not touch sealed settings in the DB."""
        self.generation += 1
        self.jobs.clear()
        self.previews.clear()
        self.feeds.clear()
        self.picks.clear()
        folder = os.path.join(self.dir, "feeds")
        for name in os.listdir(folder):
            if re.fullmatch(r"\d+\.json(?:\.tmp)?", name):
                try:
                    os.remove(os.path.join(folder, name))
                except FileNotFoundError:
                    pass

    @staticmethod
    def making(s, ask):
        """How an edition is made: the Kindle's `ask`, with the household's settings `s` (how many stories, whole
        stories, its order and choice of stories, what its AI is asked)."""
        return dict(ask, per_feed=s["per_feed"], per_section=s["per_section"], full=ask.get("full", True) is not False and s["full"],
                    house=house_of(s))

    def with_household(self, feeds, s=None, user_id=None):
        """A person's paper's feeds: GZreader's own the household has on (the same for everyone: the GZreader feeds a
        Kindle sends, ticked or not, are for a paper it makes itself), the person's own, and the household's own that
        are on; then none in a section the person (`user_id`) turned off on their page. Each address once."""
        s = s or self.settings()
        ours = set(DEFAULT_URLS.values())
        out = sources_of(s)
        have = {f["url"] for f in out}
        for f in feeds:
            if f["url"] not in ours and f["url"] not in have:
                out.append(f)
                have.add(f["url"])
        out += [f for f in s["feeds"] if f["on"] and f["url"] not in have]
        off = self.sections_off(user_id) if user_id is not None else set()
        return [f for f in out if (f.get("topic") or OWN_TOPIC) not in off] if off else out

    def sections_off(self, user_id):
        """The sections a person turned off on their page (gzhub/paper.py): a set of names."""
        from . import paper as plain
        text, _rev = self.db.paper(int(user_id))
        try:
            return plain.sections_off(json.loads(text)) if text else set()
        except (ValueError, TypeError):
            return set()

    @staticmethod
    def sections_listed(s):
        """The sections a person can turn on or off, in the paper's order: GZreader's own, then the household's own
        feeds' (on or not). [ (name, any of its feeds on for the household) ]."""
        from . import paper as plain
        out, seen = [], {}
        for fid, topic, _name, _site, _off in plain.DEFAULT_FEEDS:
            if topic not in seen:
                seen[topic] = len(out)
                out.append([topic, False])
            out[seen[topic]][1] = out[seen[topic]][1] or bool(s["sources"].get(fid))
        for f in s["feeds"]:
            topic = f.get("topic") or "Around here"
            if topic not in seen:
                seen[topic] = len(out)
                out.append([topic, False])
            out[seen[topic]][1] = out[seen[topic]][1] or bool(f["on"])
        for a in s.get("ai_sections") or []:
            if a["on"] and a["name"] not in seen:
                seen[a["name"]] = len(out)
                out.append([a["name"], True])
        return [tuple(x) for x in out]

    def ai_ready(self):
        """Is the hub's AI on for the paper?"""
        return self.ai is not None and self.ai.ready() and self.ai.paper(None)["on"]

    def ai_sections_for(self, s, user_id=None):
        """The household's AI sections in a person's paper: those on, less any the person turned off on their page;
        none while the hub's AI is off. [ {name, prompt} ]"""
        if not s.get("ai_sections") or not self.ai_ready():
            return []
        off = self.sections_off(user_id) if user_id is not None else set()
        return [{"name": a["name"], "prompt": a["prompt"]} for a in s["ai_sections"] if a["on"] and a["name"] not in off]

    def today(self, user_id=None):
        """Today, "YYYY-MM-DD", in the time zone of the person's Kindle that last asked for a paper made here, else the hub's."""
        tz = self.kept(user_id).get("tz") if user_id is not None else None
        now = self.clock()
        return time.strftime("%Y-%m-%d", time.gmtime(now + tz) if isinstance(tz, int) else time.localtime(now))

    def ai_section(self, sec, day, who=None):
        """One AI section's pieces for `day` ([ {title, text} ]), written once for the household and kept: asked of the
        hub's AI under `who` when it isn't written yet (two papers at once: one request); `who` None, a preview, only
        takes one written already. None when there's none."""
        key = _id(json.dumps([day, sec["name"], sec["prompt"]]))

        def kept():
            row = self.db.one("SELECT items FROM paper_ai_sections WHERE key = ?", (key,))
            try:
                got = json.loads(row["items"]) if row else None
            except ValueError:
                got = None
            return got if isinstance(got, list) and got else None
        got = kept()
        if got or who is None or not self.ai_ready():
            return got

        def make():
            have = kept()
            if have:
                return have, None
            with self.lock:
                tried = self.ai_tried.get(key)
            if tried and self.clock() - tried < AI_SECTION_RETRY:
                return None, "tried"
            reply, status = self._ask_ai(who, {"system": ai_section_system(sec["name"], day), "max_tokens": AI_SECTION_TOKENS,
                                               "text": "The household's instructions for the section:\n" + sec["prompt"]})
            pieces = ai_items_from(reply, sec["name"])
            if not pieces:
                with self.lock:
                    self.ai_tried[key] = self.clock()
                self.log("paper: an AI section wasn't written (%s)" % status)
                return None, "not written"
            self.db.run("INSERT OR REPLACE INTO paper_ai_sections (key, items, at) VALUES (?, ?, ?)", (key, json.dumps(pieces), int(self.clock())))
            return pieces, None
        return self._once(self.written, key, make, 60)[1]

    def write_now(self, n, who, day):
        """A manager's "Write it now": the household's AI section `n` written again for `day`, now. (pieces or None, why)."""
        s = self.settings()
        if not 0 <= n < len(s["ai_sections"]):
            return None, "none"
        if not self.ai_ready():
            return None, "ai off"
        sec = s["ai_sections"][n]
        key = _id(json.dumps([day, sec["name"], sec["prompt"]]))
        self.db.run("DELETE FROM paper_ai_sections WHERE key = ?", (key,))
        with self.lock:
            self.ai_tried.pop(key, None)
            self.written.pop(key, None)
        pieces = self.ai_section(sec, day, who)
        return pieces, None if pieces else "not written"

    # ------------------------------------------------------------ a person's feeds
    def _path(self, user_id):
        return os.path.join(self.dir, "feeds", "%d.json" % int(user_id))

    def kept(self, user_id):
        """What the hub keeps of a person: { feeds, ask (the last edition's options), read (when), warmed (day) }."""
        try:
            with open(self._path(user_id)) as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return {}

    def _keep(self, user_id, data):
        path = self._path(user_id)
        fd = os.open(path + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(data, f)
        os.replace(path + ".tmp", path)

    def forget(self, user_id):
        try:
            os.remove(self._path(user_id))
        except OSError:
            pass

    # ------------------------------------------------------------ fetching, once for the household
    def _once(self, cache, url, make, keep, generation=None):
        """cache[url]: made by `make()` once, kept `keep` seconds; two asking at once wait for one fetch."""
        while True:
            with self.lock:
                if generation is not None and generation != self.generation:
                    return self.clock(), None, "off"
                got = cache.get(url)
                if got and self.clock() - got[0] < keep:
                    return got
                key = (id(cache), url, generation)
                ev = self.busy.get(key)
                if not ev:
                    ev = self.busy[key] = threading.Event()
                    break
            ev.wait(120)
        try:
            got = (self.clock(),) + tuple(make())
            with self.lock:
                if generation is not None and generation != self.generation:
                    return self.clock(), None, "off"
                cache[url] = got
            return got
        finally:
            with self.lock:
                self.busy.pop(key, None)
            ev.set()

    def feed(self, url, generation=None):
        def make():
            raw, why = self.fetch(url, "application/rss+xml, application/atom+xml, application/xml, text/xml, */*", MAX_BYTES, 45)
            if raw is None:
                return None, why
            parsed = parse(raw)
            return (parsed, None) if parsed else (None, "not a feed")
        _at, parsed, why = self._once(self.feeds, url, make, FEED_KEEP, generation)
        if parsed is None and why != "off":
            self.log("paper: %s failed: %s" % (site(url), why))
        return parsed, why

    def page(self, link):
        def make():
            raw, kind = self.fetch(link, "text/html, application/xhtml+xml", MAX_PAGE_BYTES, 25)
            if raw is None or (kind and "html" not in kind.lower()):
                return None, None
            m = re.search(r"charset\s*=\s*[\"']?([\w-]+)", kind or "", re.I) or re.search(rb"<meta[^>]*?charset\s*=\s*[\"']?([\w-]+)", raw[:4096], re.I)
            cs = m.group(1) if m else ""
            markup = decode(raw, cs.decode("ascii", "ignore") if isinstance(cs, bytes) else cs)
            return extract(markup), lead_image(markup)
        _at, t, lead = self._once(self.pages, link, make, PAGE_KEEP)
        return t, lead

    def picture(self, url):
        def make():
            raw, _kind = self.fetch(url, "image/jpeg, image/png, image/webp, image/gif", MAX_PICTURE_BYTES, 30)
            kind = picture_kind(raw)
            if not kind:
                return None, "not a picture"
            pid = _id(url)
            path = os.path.join(self.dir, "pictures", "%s.%s" % (pid, kind))
            fd = os.open(path + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "wb") as f:
                f.write(raw)
            os.replace(path + ".tmp", path)
            return pid, kind
        _at, pid, kind = self._once(self.pics, url, make, PICTURE_KEEP)
        return (pid, kind) if pid else (None, None)

    def picture_file(self, pid):
        if not re.fullmatch(r"[0-9a-f]{16}", pid or ""):
            return None, None
        for kind in ("jpg", "png", "gif", "webp"):
            path = os.path.join(self.dir, "pictures", "%s.%s" % (pid, kind))
            if os.path.exists(path):
                with open(path, "rb") as f:
                    return f.read(), kind
        return None, None

    def tidy_up(self):
        """Old pictures, summaries and cache entries out."""
        now = self.clock()
        folder = os.path.join(self.dir, "pictures")
        for name in os.listdir(folder):
            try:
                if now - os.path.getmtime(os.path.join(folder, name)) > PICTURE_KEEP + 86400:
                    os.remove(os.path.join(folder, name))
            except OSError:
                pass
        self.db.run("DELETE FROM paper_summaries WHERE at < ?", (int(now - SUMMARY_KEEP),))
        self.db.run("DELETE FROM paper_ai_sections WHERE at < ?", (int(now - AI_SECTION_KEEP),))
        with self.lock:
            for cache, keep in ((self.feeds, FEED_KEEP), (self.pages, PAGE_KEEP), (self.pics, PICTURE_KEEP)):
                for k in [k for k, v in cache.items() if now - v[0] > keep]:
                    cache.pop(k, None)
            for k in [k for k, v in self.jobs.items() if v["done"] and now - v["started"] > EDITION_KEEP]:
                self.jobs.pop(k, None)
            if len(self.orders) > 200:
                self.orders.clear()
            for k in [k for k, v in self.picks.items() if now - v[0] > PICK_KEEP]:
                self.picks.pop(k, None)

    # ------------------------------------------------------------ an edition
    def build(self, feeds, ask, day, now=None, who=None, generation=None):
        """A person's edition. `ask`: { full, pictures, ai, ai_order, good, screen: {w} }; `who`: { user_id, device_id }
        the AI's use is counted under. Returns the edition, or (None, why)."""
        now = now if now is not None else self.clock()
        dated = now > 1704067200
        feeds = clean_feeds(feeds)
        if not feeds:
            return None, "no feeds"
        # (the household's order and choice of stories, and what its AI is asked: Customization → Daily paper)
        house = ask.get("house") if isinstance(ask.get("house"), dict) else house_of(clean_settings({}))
        fresh_for, leave = house.get("fresh") or FRESH, house.get("leave_out") or []
        lead_words = house.get("lead_words") or []
        home = set(house.get("household") or []) if house.get("lead_household") else set()
        per_feed = ask.get("per_feed") or PER_FEED
        per_section = ask.get("per_section") or PER_SECTION
        ai_on = self.ai is not None and self.ai.ready() and self.ai.paper(None)["on"]
        # (the AI editor picking the stories: it reads more of each feed than the paper prints)
        picking = bool(house.get("pick")) and ai_on
        considered = min(POOL_PER_FEED, max(per_feed, per_feed * POOL_TIMES)) if picking else per_feed
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            parsed = list(pool.map(lambda f: self.feed(f["url"], generation), feeds))
        with self.lock:
            if generation is not None and generation != self.generation:
                return None, "off"
        by_topic, order, failed = {t: [] for t in TOPICS}, list(TOPICS), []
        got_any, left_out, leading = False, 0, set()
        for f, (p, _why) in zip(feeds, parsed):
            if not p:
                failed.append(f["name"] or site(f["url"]))
                continue
            got_any = True
            source = f["name"] or p.get("title") or site(f["url"])
            fresh, older = [], []
            for it in p["items"]:
                it = dict(it, source=source)
                (older if dated and it.get("at") and (it["at"] < now - fresh_for or it["at"] > now + 86400) else fresh).append(it)
            if not fresh and older:
                fresh = older[:1]
            if leave:
                # (left out: the stories that mention what the household doesn't want; counted among those it'd have had)
                left_out += sum(1 for it in fresh[:considered] if mentions(it, leave))
                fresh = [it for it in fresh if not mentions(it, leave)]
            for it in fresh[:considered]:
                if f["url"] in home or mentions(it, lead_words):
                    leading.add(id(it))
            topic = f["topic"] or OWN_TOPIC
            if topic not in by_topic:
                by_topic[topic] = []
                order.append(topic)
            by_topic[topic].append(fresh[:considered])
        if not got_any:
            return None, "unreachable" if failed else "no feeds"
        sections = plain_sections(by_topic, order, per_feed, per_section)
        if not sections:
            return None, "empty"
        edition = {"day": day, "at": int(now), "sections": sections, "failed": failed, "made_by": "hub"}
        feed_only = set()
        if picking:
            # (the AI editor's pick, when it gave one: else the newest from each feed, as without it)
            got = self.add_pick(by_topic, order, per_feed, per_section, sum(len(s["items"]) for s in sections),
                                house.get("editor_notes") or "", who)
            if got:
                edition["sections"], edition["picked"], feed_only = got
                sections = edition["sections"]
            else:
                edition["picked"] = {"by": None}
        # (the household's AI sections, at the back: written once a day for the household; a preview has those written)
        for sec in ask.get("ai_sections") or []:
            pieces = self.ai_section(sec, day, dict(who, device_id=None) if who else None)   # (the household's: "The hub" on the AI tab)
            if pieces:
                sections.append({"topic": sec["name"], "back": True, "items": [
                    {"title": p["title"], "text": p["text"], "source": AI_WRITER, "ai_written": True, "full": True, "at": int(now)} for p in pieces]})
        if left_out:
            edition["left_out"] = left_out
        view = house_view(house, [{"s": s + 1, "i": i + 1} for s, sec in enumerate(sections) for i, it in enumerate(sec["items"])
                                  if id(it) in leading])
        if view:
            edition["house"] = view
        front = self.front(edition)
        if ask.get("full", True):
            edition["full"], edition["pages"] = self.add_full_text(front, feed_only)
        width = (ask.get("screen") or {}).get("w") if isinstance(ask.get("screen"), dict) else None
        if ask.get("pictures", True):
            edition["pictures"] = self.add_pictures(front, width if isinstance(width, int) else None)
        for it in (x for s in sections for x in s["items"]):
            it.pop("pictures", None)
        if ai_on:
            mode = house.get("order") or "kindle"
            summary = house.get("summary") or ["usual", "neutral", ""]
            if who:
                # (the AI editor's order: the household's choice for everyone, or each Kindle's with its AI edition)
                if mode == "ai" or (mode == "kindle" and ask.get("ai") and ask.get("ai_order", True)):
                    self.add_order(edition, house.get("ai_good", True) if mode == "ai" else ask.get("good", True), bool(ask.get("pictures", True)),
                                   who, house.get("editor_notes") or "")
                if ask.get("ai"):
                    edition["summaries"], edition["summaries_asked"] = self.add_summaries(self.front(edition), who, summary)
                    edition["ai"] = "hub"
            elif ask.get("ai"):
                # (a preview: the summaries already written, nothing asked for)
                edition["summaries"], edition["summaries_asked"] = self.add_summaries(self.front(edition), None, summary), 0
        return edition

    @staticmethod
    def front(edition):
        """The stories in the order the paper gives them its effort, and the preview shows them: the Kindle's reading
        order as far as the hub knows it (reading_order: the household's, the AI's, else each section's first, then
        their seconds…)."""
        secs = edition["sections"]
        return [secs[s - 1]["items"][i - 1] for s, i in reading_order(edition)]

    def add_pick(self, by_topic, order, per_feed, per_section, usual, notes, who):
        """The AI editor picks the stories from the candidates (each feed's newest, more than the paper prints): the
        sections it gives ([ {topic, items} ], each section's in the AI's order, most important first; each feed and
        section within the household's numbers), `picked` ({ by: "ai", from, kept, same }), and the stories whose
        page isn't fetched (ids). A story it chose over others' reports of the same event names their outlets
        (`also`). Asked once for the same stories and notes (`who`: under whom; None, a preview: only a pick already
        made). None when there's no pick to use."""
        cands, also_exact, seen = [], {}, {}
        rnd = 0
        while len(cands) < MAX_POOL:
            anything = False
            for t, topic in enumerate(order):
                for lst in by_topic[topic]:
                    if rnd < len(lst) and len(cands) < MAX_POOL:
                        anything = True
                        it = lst[rnd]
                        k = _key(it)
                        first = seen.get(k) or (seen.get(it["link"]) if it.get("link") else None)
                        if first is not None:
                            # (the same headline or address from another feed: one candidate, the other outlet named)
                            also_exact.setdefault(id(first), []).append(it.get("source"))
                            continue
                        seen[k] = it
                        if it.get("link"):
                            seen[it["link"]] = it
                        cands.append((t, len(cands), topic, id(lst), it))
            if not anything:
                break
            rnd += 1
        cands.sort(key=lambda c: (c[0], c[1]))
        if len(cands) < 2:
            return None
        least = least_of(usual)
        key = _id(json.dumps([[c[2], c[4].get("source"), _key(c[4]), c[4].get("link")] for c in cands] + [per_feed, per_section, least, notes]))
        with self.lock:
            kept = self.picks.get(key)
        result = kept[1] if kept and self.clock() - kept[0] < PICK_KEEP else None
        if result is None and who:
            lines = []
            for n, (_t, _seq, topic, _f, it) in enumerate(cands, 1):
                opening = cut(re.sub(r"\s+", " ", it.get("text", "")).strip(), POOL_TEXT)
                lines.append("%d. [%s] %s: %s%s" % (n, topic, it.get("source") or "?", it["title"], (" \u2014 " + opening) if opening else ""))
            reply, _status = self._ask_ai(who, {"system": pick_system(per_feed, per_section, usual, least, notes), "max_tokens": 1200,
                                                "text": "The stories:\n" + "\n".join(lines)})
            result = pick_from(reply, len(cands))
            if result:
                with self.lock:
                    self.picks[key] = (self.clock(), result)
        if not result:
            return None
        per_f, per_s, chosen = {}, {}, []
        for n in result["pick"]:
            _t, _seq, topic, feed, it = cands[n - 1]
            if per_f.get(feed, 0) >= per_feed or per_s.get(topic, 0) >= per_section:
                continue
            per_f[feed], per_s[topic] = per_f.get(feed, 0) + 1, per_s.get(topic, 0) + 1
            chosen.append(n)
        if len(chosen) < min(3, usual):
            return None
        sections, set_aside = [], 0
        for topic in order:
            items = []
            for n in chosen:
                it = cands[n - 1][4]
                if cands[n - 1][2] != topic:
                    continue
                others = [cands[m - 1][4].get("source") for m in result["same"].get(n, [])] + also_exact.get(id(it), [])
                set_aside += len(others)
                names = []
                for name in others:
                    if name and name != it.get("source") and name not in names:
                        names.append(name)
                if names:
                    it["also"] = names[:MAX_ALSO]
                items.append(it)
            if items:
                sections.append({"topic": topic, "items": items})
        feed_only = {id(cands[n - 1][4]) for n in chosen if n in result["feed_only"]}
        return sections, {"by": "ai", "from": len(cands), "kept": len(chosen), "same": set_aside}, feed_only

    def add_full_text(self, front, skip=()):
        """Whole stories: the page of each story the feed only begins (`skip`: ids of those the AI editor said aren't
        worth it), in the front page's order, MAX_FULL at most, until FULL_SECONDS have gone."""
        wanted = [it for it in front if it.get("link") and len(it.get("text", "").encode("utf-8")) < FULL_ENOUGH
                  and id(it) not in skip][:MAX_FULL]
        started = self.clock()

        def one(it):
            if self.clock() - started >= FULL_SECONDS:
                return False
            t, lead = self.page(it["link"])
            if lead and not it.get("pictures"):
                it["pictures"] = [(lead, 0)]
            if t and len(t.encode("utf-8")) >= MIN_BYTES and len(t.encode("utf-8")) > len(it.get("text", "").encode("utf-8")) * 1.3:
                it["text"], it["full"] = cut(t, MAX_TEXT), True
                return True
            return False
        with concurrent.futures.ThreadPoolExecutor(6) as pool:
            filled = sum(1 for ok in pool.map(one, wanted) if ok)
        return filled, len(wanted)

    def add_pictures(self, front, width):
        wanted = [it for it in front if it.get("pictures")][:MAX_PICTURES]
        started = self.clock()

        def one(it):
            if self.clock() - started >= PICTURE_SECONDS:
                return False
            pid, kind = self.picture(choose_picture(it["pictures"], width))
            if pid:
                it["pic"] = {"id": pid, "kind": kind}
            return bool(pid)
        with concurrent.futures.ThreadPoolExecutor(6) as pool:
            return sum(1 for ok in pool.map(one, wanted) if ok)

    def _ask_ai(self, who, question):
        dev = {"id": who.get("device_id"), "user_id": who["user_id"]}
        status, answer = self.ai.ask(dev, dict(question, what="paper"))
        return (answer.get("text") if status == 200 else None), status

    def add_order(self, edition, good, pictures, who, notes=""):
        """The hub's AI puts the paper in order (edition["ai_order"]: [ {s, i} ], as gzreader_daily.lua's), opening
        with a story with a picture when the Kindle shows them, and following the household's notes for the editor.
        Kept for the day, for this person, these stories and these notes."""
        lst = [(s + 1, i + 1, sec["topic"], it) for s, sec in enumerate(edition["sections"]) if not sec.get("back")
               for i, it in enumerate(sec["items"])]
        if len(lst) < 3:
            return False
        key = _id("%s|%s|%s|%s|%s|%s" % (who["user_id"], edition["day"], good, pictures, notes, "|".join(_key(x[3]) for x in lst)))
        order = self.orders.get(key)
        if order is None:
            lines = ["%d. [%s] %s%s: %s" % (n + 1, topic, it["title"], " (picture)" if pictures and it.get("pic") else "",
                                            cut(re.sub(r"\s+", " ", it.get("text", "")), 160)) for n, (_s, _i, topic, it) in enumerate(lst)]
            system = order_system(good, pictures and any(x[3].get("pic") for x in lst), notes)
            reply, _status = self._ask_ai(who, {"system": system, "max_tokens": 400, "text": "The stories:\n" + "\n".join(lines)})
            order = order_from(reply, lst)
            if order:
                self.orders[key] = order
        if order:
            edition["ai_order"] = order + back_order(edition)   # (the AI's sections at the back, as written)
        return bool(order)

    def add_summaries(self, front, who, how=None):
        """Each story's summary: one already written (any paper's, the same way), else asked for through the hub's
        AI, under `who` (None: only those already written; returns how many). `how`: the household's [length, style,
        notes]."""
        length, style, notes = (list(how) + ["usual", "neutral", ""][len(how):]) if how else ("usual", "neutral", "")
        system = summary_system(length, style, notes)
        max_tokens, keep = LENGTHS.get(length, LENGTHS["usual"])[1:]
        wanted = [it for it in front if len(it.get("text", "").encode("utf-8")) >= AI_MIN and not it.get("ai_written")][:AI_MAX]
        done, asked, misses, started = 0, 0, [0], self.clock()
        todo = []
        for it in wanted:
            row = self.db.one("SELECT summary FROM paper_summaries WHERE key = ?", (summary_key(it, how),))
            if row:
                it["summary"] = row["summary"]
                done += 1
            else:
                todo.append(it)
        if who is None:
            return done

        def one(it):
            if misses[0] >= AI_GIVE_UP or self.clock() - started >= AI_SECONDS:
                return None
            reply, _status = self._ask_ai(who, {"system": system, "max_tokens": max_tokens,
                                                "text": "Headline: %s\n\nStory:\n%s" % (it["title"], cut(it.get("text", ""), AI_TEXT))})
            if isinstance(reply, str) and len(reply) >= 40:
                it["summary"] = cut(re.sub(r"\s+", " ", reply).strip(), keep)
                self.db.run("INSERT OR REPLACE INTO paper_summaries (key, summary, at) VALUES (?, ?, ?)",
                            (summary_key(it, how), it["summary"], int(self.clock())))
                misses[0] = 0
                return True
            misses[0] += 1
            return False
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            results = list(pool.map(one, todo))
        asked = sum(1 for r in results if r is not None)
        return done + sum(1 for r in results if r), asked

    # ------------------------------------------------------------ asked for by a Kindle
    def request(self, dev, data):
        """POST /api/v1/paper/edition: (status, answer). Starts the edition (or finds the one being made) and waits
        WAIT seconds for it."""
        feeds = clean_feeds(data.get("feeds"))
        day = data.get("day") if isinstance(data.get("day"), str) and re.fullmatch(r"\d{4}-\d\d-\d\d", data.get("day") or "") else None
        screen = data.get("screen") if isinstance(data.get("screen"), dict) else {}
        ask = {k: data.get(k) is not False for k in ("full", "pictures", "ai_order", "good")}
        ask["ai"] = data.get("ai") is True
        ask["screen"] = {"w": screen.get("w") if isinstance(screen.get("w"), int) else None}
        tz = data.get("tz") if isinstance(data.get("tz"), int) and abs(data.get("tz")) <= 14 * 3600 else 0
        with self.lock:
            s = self.settings()
            if not s["on"]:
                return 409, {"error": "off"}
            # A reader with every local source off may still use household sources.
            if not day or (not feeds and (data.get("feeds") != [] or not self.with_household([], s, dev["user_id"]))):
                return 400, {"error": "bad_request"}
            generation = self.generation
            ask["full"] = ask["full"] and s["full"]
            ask.update(per_feed=s["per_feed"], per_section=s["per_section"])
            # (made with the household's settings; a change to them makes a new edition. Only the Kindle's ask is kept.)
            made = dict(self.making(s, ask), ai_sections=self.ai_sections_for(s, dev["user_id"]))
            # (the household's sources and feeds in it: a change to them makes a new edition)
            sig = _id(json.dumps([self.with_household(feeds, s, dev["user_id"]), day, made], sort_keys=True))
            job = self.jobs.get(dev["id"])
            start = not job or job["sig"] != sig or (job["done"].is_set() and self.clock() - job["started"] > EDITION_KEEP)
            if start:
                kept = self.kept(dev["user_id"])
                kept.pop("digest", None)
                kept.update(feeds=feeds, ask=ask, tz=tz, read=int(self.clock()))
                self._keep(dev["user_id"], kept)
                job = self.jobs[dev["id"]] = {"sig": sig, "done": threading.Event(), "edition": None, "why": None, "started": self.clock()}
        if start:
            def run():
                try:
                    got = self.build(self.with_household(feeds, s, dev["user_id"]), made, day, who={"user_id": dev["user_id"], "device_id": dev["id"]},
                                     generation=generation)
                    if isinstance(got, tuple):
                        job["why"] = got[1]
                    else:
                        job["edition"] = got
                except Exception as e:  # (an edition that failed is said so; the hub goes on)
                    job["why"] = "error"
                    self.log("paper: an edition failed: %s" % type(e).__name__)
                finally:
                    job["done"].set()
            threading.Thread(target=run, daemon=True).start()
        done = job["done"].wait(WAIT)
        with self.lock:
            if generation != self.generation:
                return 409, {"error": "off"}
        if not done:
            return 202, {"wait": 10}
        if job["edition"] is None:
            return 502, {"error": job["why"] or "error"}
        return 200, job["edition"]

    # ------------------------------------------------------------ a preview (the hub's pages)
    def preview(self, key, feeds, ask, restart=False, user_id=None, draft=None):
        """A paper to look at on the hub's pages (a person, the household, or a manager's draft): (edition or None, why or None,
        making). Made in the background (a page asks again); nothing asked of the AI (summaries already written only)."""
        with self.lock:
            s = self.settings() if draft is None else draft
            generation = self.generation
            if user_id is not None and s["on"]:
                kept = self.kept(user_id)
                feeds = kept.get("feeds") or feeds
                ask = dict(kept.get("ask") or {}, **ask)
            feeds = self.with_household(clean_feeds(feeds), s, user_id)
            ask = dict(self.making(s, ask), screen={"w": 1200}, ai_sections=self.ai_sections_for(s, user_id))
            sig = _id(json.dumps([feeds, ask], sort_keys=True))
            job = self.previews.get(key)
            fresh = job and job["sig"] == sig and (not job["done"].is_set() or self.clock() - job["started"] < FEED_KEEP) and not restart
            if not fresh:
                job = self.previews[key] = {"sig": sig, "done": threading.Event(), "edition": None, "why": None, "started": self.clock()}
                day = time.strftime("%Y-%m-%d", time.gmtime(self.clock()))

                def run():
                    try:
                        got = self.build(feeds, ask, day, generation=generation)
                        if isinstance(got, tuple):
                            job["why"] = got[1]
                        else:
                            job["edition"] = got
                    except Exception as e:  # (said on the page; the hub goes on)
                        job["why"] = "error"
                        self.log("paper: a preview failed: %s" % type(e).__name__)
                    finally:
                        job["done"].set()
                threading.Thread(target=run, daemon=True).start()
        job["done"].wait(WAIT)
        with self.lock:
            if generation != self.generation:
                return None, None, True
            return job["edition"], job["why"], not job["done"].is_set()

    # ------------------------------------------------------------ made ahead
    def warm(self, now=None):
        """Between WARM_FROM and WARM_TO in each reader's own time: their feeds, pages, pictures and summaries fetched
        ahead, once a day. Returns how many papers were warmed."""
        now = now if now is not None else self.clock()
        warmed = 0
        with self.lock:
            s, generation = self.settings(), self.generation
        if not (s["on"] and s["ahead"]):
            self.tidy_up()
            return 0
        for name in sorted(os.listdir(os.path.join(self.dir, "feeds"))):
            if not re.fullmatch(r"\d+\.json", name):
                continue
            uid = int(name[:-5])
            kept = self.kept(uid)
            if not kept.get("feeds") or not kept.get("ask") or now - kept.get("read", 0) > WARM_READERS:
                continue
            local = time.gmtime(now + (kept.get("tz") or 0))
            day = time.strftime("%Y-%m-%d", local)
            if local.tm_hour != s["hour"] or kept.get("warmed") == day:
                continue
            ask = dict(self.making(s, kept["ask"]), ai_sections=self.ai_sections_for(s, uid))
            got = self.build(self.with_household(kept["feeds"], s, uid), ask, day, now, who={"user_id": uid, "device_id": None},
                             generation=generation)
            with self.lock:
                if generation != self.generation:
                    break
                kept = self.kept(uid)
                if not kept.get("feeds"):
                    continue
                kept["warmed"] = day
                self._keep(uid, kept)
            if not isinstance(got, tuple):
                warmed += 1
        self.tidy_up()
        return warmed

    def start(self):
        def loop():
            while True:
                time.sleep(600)
                try:
                    n = self.warm()
                    if n:
                        self.log("paper: %d made ahead" % n)
                except Exception as e:  # (never the hub)
                    self.log("paper: making ahead failed: %s" % type(e).__name__)
        threading.Thread(target=loop, daemon=True, name="paper-warm").start()


def order_from(reply, lst):
    """The AI's order ([ {s, i} ], every story once, any it left out after) from its answer, or None."""
    m = re.search(r"\{.*\}", reply or "", re.S)
    try:
        nums = json.loads(m.group(0)).get("order") if m else None
    except (ValueError, AttributeError):
        nums = None
    if not isinstance(nums, list):
        return None
    out, used = [], set()
    for v in nums:
        n = v if isinstance(v, int) else (int(v) if isinstance(v, str) and v.isdigit() else None)
        if n and 1 <= n <= len(lst) and n not in used:
            used.add(n)
            out.append({"s": lst[n - 1][0], "i": lst[n - 1][1]})
    if len(out) < max(1, len(lst) // 2):
        return None
    return out + [{"s": x[0], "i": x[1]} for n, x in enumerate(lst, 1) if n not in used]
