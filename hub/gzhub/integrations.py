"""Home Assistant (and any other program a manager lets in): the hub's Kindles and their people, read; and
notifications, sent to Kindles and shown at their next check-in.

A manager makes a token on the Devices page (Home Assistant card); the program sends it as
`Authorization: Bearer gzha_…`. The hub keeps only its SHA-256, and shows it once. Each token sees every Kindle on
the hub, as a manager does, and can ask a Kindle to do what a manager can from its card.

    GET  /api/v1/ha/status    the hub, its Kindles (battery, storage, last check-in, version, …) and its people
    POST /api/v1/ha/notify    {title, message, timeout?, devices?: [id], people?: [id], all?: true}: a notification
                              for each Kindle named (and each of the people's), given at its next check-in
    POST /api/v1/ha/action    {device, action}: one of a Kindle card's actions (update, restart, signins, backup)

A notification waits for the Kindle's next check-in, which hands it over (`notices`: [{id, title, message,
timeout}]); the Kindle shows it and says so in the check-in after (`notices_shown`: [id]).

The Home Assistant integration that uses these is custom_components/gzreader in GZreader's repository. What's kept
for it is in its own tables, made here the first time they're needed (nothing else in the hub reads them).
"""
import json
import re
import secrets
import time

from .db import digest

TOKEN_PREFIX = "gzha_"
TITLE_MAX, MESSAGE_MAX, TIMEOUT_MAX, NAME_MAX = 80, 500, 3600, 40
PATH = re.compile(r"/integrations/(add|(\d+)/remove)")
NOTICES_KEPT = 20  # (each Kindle's last notifications, shown and not)
NOTICES_HANDED = 10  # (at most at one check-in: the rest at the next)
TABLES = """
CREATE TABLE IF NOT EXISTS api_tokens (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    token_hash TEXT NOT NULL UNIQUE,
    by_user INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created INTEGER NOT NULL,
    used INTEGER
);
CREATE TABLE IF NOT EXISTS device_notices (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    title TEXT NOT NULL DEFAULT '',
    message TEXT NOT NULL,
    timeout INTEGER,
    token TEXT NOT NULL DEFAULT '',
    at INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'waiting',
    sent_at INTEGER,
    shown_at INTEGER
);
CREATE INDEX IF NOT EXISTS device_notices_device ON device_notices (device_id, id);
"""


def ready(db):
    """The tables, made the first time (each database once)."""
    if not getattr(db, "integrations_ready", False):
        with db.lock:
            if not getattr(db, "integrations_ready", False):
                db.conn.executescript(TABLES)
                db.integrations_ready = True
    return db


# ---------------------------------------------------------------- tokens
def add_token(db, name, token, by_user):
    return ready(db).run("INSERT INTO api_tokens (name, token_hash, by_user, created) VALUES (?, ?, ?, ?)",
                         (name, digest(token), by_user, int(time.time()))).lastrowid


def find_token(db, token):
    """The token's row, marked used now; None for one that isn't the hub's."""
    with ready(db).lock:
        row = db.one("SELECT * FROM api_tokens WHERE token_hash = ?", (digest(token),))
        if row:
            db.run("UPDATE api_tokens SET used = ? WHERE id = ?", (int(time.time()), row["id"]))
        return row


def tokens(db):
    return ready(db).all("SELECT * FROM api_tokens ORDER BY id")


def remove_token(db, token_id):
    return ready(db).run("DELETE FROM api_tokens WHERE id = ?", (token_id,)).rowcount > 0


# ---------------------------------------------------------------- notifications
def add_notice(db, device_id, title, message, timeout, by):
    with ready(db).lock:
        new_id = db.run("INSERT INTO device_notices (device_id, title, message, timeout, token, at) VALUES (?, ?, ?, ?, ?, ?)",
                        (device_id, title, message, timeout, by, int(time.time()))).lastrowid
        db.run("DELETE FROM device_notices WHERE device_id = ? AND id NOT IN (SELECT id FROM device_notices WHERE device_id = ? ORDER BY id DESC LIMIT ?)",
               (device_id, device_id, NOTICES_KEPT))
        return new_id


def waiting_notices(db, device_id):
    return ready(db).one("SELECT COUNT(*) AS n FROM device_notices WHERE device_id = ? AND state = 'waiting'", (device_id,))["n"]


def checkin(handler, dev, data, answer):
    """A Kindle checks in: the notifications it showed (`notices_shown`), and those waiting for it (`notices`)."""
    db = ready(handler.hub.db)
    now = int(time.time())
    shown = [n for n in data.get("notices_shown") if isinstance(n, int) and not isinstance(n, bool)][:50] \
        if isinstance(data.get("notices_shown"), list) else []
    for notice_id in shown:
        with db.lock:
            row = db.one("SELECT * FROM device_notices WHERE id = ? AND device_id = ? AND state = 'sent'", (notice_id, dev["id"]))
            if row:
                db.run("UPDATE device_notices SET state = 'shown', shown_at = ? WHERE id = ?", (now, notice_id))
        if row:
            # (never its words: the activity log is every manager's)
            handler.note("notice_shown", "The Kindle \"%s\" showed a notification from %s." % (dev["name"], row["token"] or "Home Assistant"),
                         None, dev["user_id"], dev["id"])
    with db.lock:
        rows = db.all("SELECT * FROM device_notices WHERE device_id = ? AND state = 'waiting' ORDER BY id LIMIT ?", (dev["id"], NOTICES_HANDED))
        for row in rows:
            db.run("UPDATE device_notices SET state = 'sent', sent_at = ? WHERE id = ?", (now, row["id"]))
    if rows:
        answer["notices"] = [dict({"id": r["id"], "message": r["message"]}, **({"title": r["title"]} if r["title"] else {}),
                                  **({"timeout": r["timeout"]} if r["timeout"] else {})) for r in rows]


def clean_text(value, most):
    """Plain words: no control characters, at most `most` characters."""
    if not isinstance(value, str):
        return ""
    return re.sub(r"[\x00-\x08\x0b-\x1f\x7f]+", " ", value).strip()[:most]


def number(value):
    return value if isinstance(value, int) and not isinstance(value, bool) else None


# ---------------------------------------------------------------- what's read
def device_info(hub, dev, now):
    """One Kindle as a program sees it: what its card shows, in plain fields."""
    import json
    db = hub.db
    try:
        health = json.loads(dev["health"] or "{}")
    except ValueError:
        health = {}
    last = hub.backups.last_of_device(dev["id"])
    waiting = [row for row in db.actions(dev["id"]) if row["state"] == "waiting"]
    problem = health.get("problem") if isinstance(health.get("problem"), dict) else None
    return {
        "id": dev["id"], "name": dev["name"], "person_id": dev["user_id"], "person": dev["owner_name"] or dev["owner"],
        "model": dev["model"] or None, "version": dev["version"] or None, "firmware": health.get("firmware"),
        "battery": dev["battery"], "charging": bool(dev["charging"]) if dev["battery"] is not None else None,
        "last_seen": dev["last_seen"], "seconds_since": max(0, int(now) - dev["last_seen"]) if dev["last_seen"] else None,
        "online": bool(dev["last_seen"]) and now - dev["last_seen"] <= 600,  # (as the Devices page's "On now")
        "storage_free": health.get("free"), "storage_total": health.get("total"), "memory": health.get("memory"), "uptime": health.get("uptime"),
        "problem": {"level": problem.get("level"), "text": problem.get("text"), "at": problem.get("at")} if problem else None,
        "auto_update": bool(dev["auto_update"]), "backup_every": dev["backup_every"], "last_backup": last["made_at"] if last else None,
        # (notifications and actions not yet handed over at a check-in)
        "waiting": len(waiting) + waiting_notices(db, dev["id"]),
    }


def status(hub, now=None):
    from .server import API, VERSION
    now = int(now or time.time())
    devices = [device_info(hub, dev, now) for dev in hub.db.devices()]
    people = []
    for person in hub.games.people():
        if person.get("guest_of") is not None:
            continue
        online = hub.games.person_stats(person["id"]).get("online") or {}
        sent = (person.get("stats") or {}).get("all") or {}
        people.append({"id": person["id"], "name": person["name"], "devices": [d["id"] for d in devices if d["person_id"] == person["id"]],
                       "games": {"online_played": online.get("played", 0), "online_won": online.get("won", 0), "going": online.get("going", 0),
                                 "finished": sent.get("played"), "this_week": sent.get("wk"), "this_month": sent.get("mo"), "best_run": sent.get("best")}})
    return {"hub": {"name": "GZreader hub", "version": VERSION, "api": API, "build": hub.config.build or None, "time": now},
            "devices": devices, "people": people}


# ---------------------------------------------------------------- the API
def api(handler, path, get):
    """/api/v1/ha/…: a program with a token."""
    from .server import ACTIONS
    hub = handler.hub
    auth = handler.headers.get("Authorization") or ""
    token = auth[7:].strip() if auth.startswith("Bearer ") else ""
    row = find_token(hub.db, token) if token.startswith(TOKEN_PREFIX) else None
    if not row:
        return handler.json(401, {"error": "unknown_token"})
    if path == "/api/v1/ha/status" and get:
        return handler.json(200, status(hub))
    if get:
        return handler.json(404, {"error": "not_found"})
    data = handler.body_json()
    if data is None:
        return handler.json(400, {"error": "bad_request"})
    if path == "/api/v1/ha/notify":
        message = clean_text(data.get("message"), MESSAGE_MAX)
        title = clean_text(data.get("title"), TITLE_MAX)
        timeout = number(data.get("timeout"))
        if not message:
            return handler.json(400, {"error": "no_message"})
        if timeout is not None and not 0 <= timeout <= TIMEOUT_MAX:
            return handler.json(400, {"error": "bad_timeout"})
        devices = {dev["id"]: dev for dev in hub.db.devices()}
        chosen = set()
        if data.get("all") is True:
            chosen.update(devices)
        for item in data.get("devices") if isinstance(data.get("devices"), list) else []:
            if number(item) not in devices:
                return handler.json(404, {"error": "unknown_device", "device": item})
            chosen.add(item)
        for item in data.get("people") if isinstance(data.get("people"), list) else []:
            theirs = [d for d, dev in devices.items() if dev["user_id"] == number(item)]
            if number(item) is None or not hub.db.user(item):
                return handler.json(404, {"error": "unknown_person", "person": item})
            chosen.update(theirs)
        if not chosen:
            return handler.json(400, {"error": "no_devices"})
        sent = []
        for device_id in sorted(chosen):
            sent.append({"device": device_id, "id": add_notice(hub.db, device_id, title, message, timeout or None, row["name"])})
            dev = devices[device_id]
            # (not the words: they may be private; the activity log is seen by every manager)
            handler.note("notice_asked", "%s sent a notification to the Kindle \"%s\"." % (row["name"], dev["name"]), None, dev["user_id"], device_id)
        return handler.json(200, {"sent": sent})
    if path == "/api/v1/ha/action":
        dev = hub.db.device(number(data.get("device")) or -1)
        if not dev:
            return handler.json(404, {"error": "unknown_device"})
        if data.get("action") not in ACTIONS:
            return handler.json(400, {"error": "unknown_action"})
        action_id, new = hub.db.ask_action(dev["id"], data["action"], None)
        if new:
            handler.note("action_asked", "%s asked the Kindle \"%s\" to %s." % (row["name"], dev["name"], ACTIONS[data["action"]][1]), None, dev["user_id"], dev["id"])
        return handler.json(200, {"id": action_id, "new": new})
    return handler.json(404, {"error": "not_found"})


# ---------------------------------------------------------------- the Devices page's card (managers)
def card(hub, csrf, made=None):
    from .pages import escape, hidden, ago, stamp
    config, db = hub.config, ready(hub.db)
    rows = "".join('<li data-token="%d"><b>%s</b> · made %s · %s<form method="post" action="%s/integrations/%d/remove">%s'
                   '<button class="link">Remove</button></form></li>'
                   % (t["id"], escape(t["name"]), escape(stamp(t["created"])), escape("last used " + ago(t["used"]) if t["used"] else "not used yet"),
                      escape(config.prefix), t["id"], hidden(csrf)) for t in tokens(db))
    said = {"waiting": "waiting for its next check-in", "sent": "handed to it", "shown": "shown"}
    lately = "".join('<li data-notice="%d"><b>%s</b> · %s%s · %s</li>'
                     % (n["id"], escape(n["device_name"] or "a Kindle"), escape(said.get(n["state"], n["state"])),
                        escape(" " + ago(n["shown_at"]) if n["shown_at"] else ""), escape("from %s, %s" % (n["token"] or "Home Assistant", ago(n["at"]))))
                     for n in db.all("SELECT device_notices.*, devices.name AS device_name FROM device_notices LEFT JOIN devices ON devices.id = device_id "
                                     "ORDER BY device_notices.id DESC LIMIT 8"))
    shown = ""
    if made:
        shown = ('<div class="flash ok" role="status"><p>Copy this token into Home Assistant now: the hub won\'t show it again.</p>'
                 '<p><code data-new-token>%s</code></p></div>' % escape(made))
    return ('<div class="card pad" id="integrations" style="margin-top:24px"><h2>Home Assistant</h2>%s'
            '<p class="note">Home Assistant\'s GZreader integration shows each Kindle\'s battery, storage and last check-in, and sends '
            'notifications that a Kindle shows when it next checks in. Make a token for it here and give Home Assistant this hub\'s '
            'address and the token. A token sees every Kindle on the hub.</p>%s'
            '<form method="post" action="%s/integrations/add" class="tools">%s<label for="tokname">Name</label>'
            '<input id="tokname" name="name" value="Home Assistant" maxlength="%d"><button>Make a token</button></form>%s</div>'
            % (shown, ('<ul class="feed">%s</ul>' % rows) if rows else '<p class="note">No tokens yet.</p>',
               escape(config.prefix), hidden(csrf), NAME_MAX,
               ('<h3>Notifications lately</h3><ul class="feed">%s</ul>' % lately) if lately else ""))


def portal(handler, path, user, session):
    """POST /integrations/add, /integrations/<id>/remove (managers): then the Devices page again."""
    match = PATH.fullmatch(path)
    data = handler.form()
    if not (user["is_admin"] and match and data is not None):
        return handler.reply(403, "Not allowed.", "text/plain; charset=utf-8")
    if not secrets.compare_digest(data.get("csrf") or "", session["csrf"]):
        return handler.reply(403, "This page is out of date. Load it again.", "text/plain; charset=utf-8")
    db = handler.hub.db
    if match.group(1) == "add":
        name = clean_text(data.get("name"), NAME_MAX) or "Home Assistant"
        token = TOKEN_PREFIX + secrets.token_urlsafe(32)
        add_token(db, name, token, user["id"])
        handler.note("token_made", "%s made a token for %s." % (handler.who(user), name), user["id"])
        return handler.devices_page(user, session, made=token)
    if remove_token(db, int(match.group(2))):
        handler.note("token_removed", "%s removed a token." % handler.who(user), user["id"])
    return handler.redirect("/devices#integrations")
