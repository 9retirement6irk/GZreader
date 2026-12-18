"""Home Assistant (and any other program a manager lets in): the hub's Kindles and their people, read; and
notifications, sent to Kindles and shown at their next check-in.

A manager makes a token on the Devices page (Home Assistant card); the program sends it as
`Authorization: Bearer gzha_…`. The hub keeps only its SHA-256, and shows it once. Each token sees every Kindle on
the hub, as a manager does, and can ask a Kindle to do what a manager can from its card.

    GET  /api/v1/ha/status    the hub, its Kindles (battery, storage, last check-in, version, …) and its people
    POST /api/v1/ha/notify    {title, message, timeout?, devices?: [id], people?: [id], all?: true}: a notification
                              for each Kindle named (and each of the people's), given at its next check-in
    POST /api/v1/ha/action    {device, action}: one of a Kindle card's actions (update, restart, signins, backup)

The Home Assistant integration that uses these is custom_components/gzreader in GZreader's repository.
"""
import re
import secrets
import time

TOKEN_PREFIX = "gzha_"
TITLE_MAX, MESSAGE_MAX, TIMEOUT_MAX, NAME_MAX = 80, 500, 3600, 40
PATH = re.compile(r"/integrations/(add|(\d+)/remove)")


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
    waiting = [row for row in db.actions(dev["id"]) if row["state"] in ("waiting", "sent")]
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
        "waiting": len([row for row in waiting if row["state"] == "waiting"]),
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
    row = hub.db.api_token(token) if token.startswith(TOKEN_PREFIX) else None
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
        body = {"message": message}
        if title:
            body["title"] = title
        if timeout:
            body["timeout"] = timeout
        sent = []
        for device_id in sorted(chosen):
            sent.append({"device": device_id, "id": hub.db.add_notice(device_id, body)})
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
def card(config, csrf, tokens, made=None):
    from .pages import escape, hidden, ago, stamp
    rows = "".join('<li data-token="%d"><b>%s</b> · made %s · %s<form method="post" action="%s/integrations/%d/remove">%s'
                   '<button class="link">Remove</button></form></li>'
                   % (t["id"], escape(t["name"]), escape(stamp(t["created"])), escape("last used " + ago(t["used"]) if t["used"] else "not used yet"),
                      escape(config.prefix), t["id"], hidden(csrf)) for t in tokens)
    shown = ""
    if made:
        shown = ('<div class="flash ok" role="status"><p>Copy this token into Home Assistant now: the hub won\'t show it again.</p>'
                 '<p><code data-new-token>%s</code></p></div>' % escape(made))
    return ('<div class="card pad" id="integrations" style="margin-top:24px"><h2>Home Assistant</h2>%s'
            '<p class="note">Home Assistant\'s GZreader integration shows each Kindle\'s battery, storage and last check-in, and sends '
            'notifications that a Kindle shows when it next checks in. Make a token for it here and give Home Assistant this hub\'s '
            'address and the token. A token sees every Kindle on the hub.</p>%s'
            '<form method="post" action="%s/integrations/add" class="tools">%s<label for="tokname">Name</label>'
            '<input id="tokname" name="name" value="Home Assistant" maxlength="%d"><button>Make a token</button></form></div>'
            % (shown, ('<ul class="feed">%s</ul>' % rows) if rows else '<p class="note">No tokens yet.</p>',
               escape(config.prefix), hidden(csrf), NAME_MAX))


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
        db.add_api_token(name, token, user["id"])
        handler.note("token_made", "%s made a token for %s." % (handler.who(user), name), user["id"])
        return handler.devices_page(user, session, made=token)
    if db.remove_api_token(int(match.group(2))):
        handler.note("token_removed", "%s removed a token." % handler.who(user), user["id"])
    return handler.redirect("/devices#integrations")
