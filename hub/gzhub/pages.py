"""The portal's pages: plain HTML made here, no scripts, no outside files."""
import json
import time
from html import escape

from . import paper

STYLE = """
:root { color-scheme: light dark; --ink: #1c1b19; --soft: #6b675f; --line: #d9d5cc; --paper: #f7f5f0; --card: #fff; --accent: #2f5d50; --bad: #a03b2a; }
@media (prefers-color-scheme: dark) { :root { --ink: #ece9e2; --soft: #a39f96; --line: #3a3833; --paper: #1b1a18; --card: #262522; --accent: #8fc7b3; --bad: #e08a78; } }
* { box-sizing: border-box; }
body { margin: 0; font: 16px/1.5 Georgia, 'Iowan Old Style', serif; color: var(--ink); background: var(--paper); }
header { display: flex; align-items: baseline; gap: 16px; padding: 18px 24px; border-bottom: 1px solid var(--line); }
header h1 { font-size: 20px; margin: 0; flex: 1; letter-spacing: .02em; }
header form { margin: 0; }
header a.nav { color: var(--accent); text-decoration: none; }
select { font: inherit; padding: 7px 9px; border: 1px solid var(--line); border-radius: 7px; background: var(--paper); color: var(--ink); }
.person { display: grid; grid-template-columns: 1fr auto; gap: 4px 16px; }
.person h3 { margin: 0; font-size: 18px; }
.person .tools { grid-column: 1 / -1; display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-top: 8px; }
.person .tools form { display: flex; gap: 6px; margin: 0; }
.row { display: flex; flex-wrap: wrap; gap: 8px; align-items: end; }
.row label { margin: 0 0 4px; }
#vault h3 { margin: 0 0 6px; font-size: 18px; }
#vault .people { display: flex; flex-wrap: wrap; gap: 6px; margin: 0 0 12px; }
#vault .who, #vault .cat { background: transparent; color: var(--ink); border: 1px solid var(--line); border-radius: 10px; padding: 7px 14px; }
#vault .who.on, #vault .cat.on { background: var(--accent); border-color: var(--accent); color: var(--paper); }
#vault .layout { display: grid; grid-template-columns: 1fr; gap: 14px; margin-top: 14px; }
#vault nav.cats { display: flex; flex-wrap: wrap; gap: 6px; }
#vault .cat { display: flex; align-items: center; justify-content: space-between; gap: 10px; text-align: left; }
#vault .dot { width: 9px; height: 9px; border-radius: 50%; background: var(--line); flex: none; }
#vault .dot.on { background: var(--accent); }
#vault .cat.on .dot.on { background: var(--paper); }
#vault .panel { min-width: 0; }
#vault .panel form.card, #vault .panel .card { margin: 10px 0 0; }
#vault .link { display: grid; grid-template-columns: minmax(0, 1fr); gap: 6px; margin: 0 0 12px; padding-bottom: 12px; border-bottom: 1px solid var(--line); }
#vault .link input { max-width: none; }
@media (min-width: 760px) { #vault .link { grid-template-columns: minmax(120px, 1fr) minmax(0, 2.4fr) auto; align-items: center; border-bottom: 0; padding-bottom: 0; margin-bottom: 8px; } }
#vault .panel input[type=text], #vault .panel input[type=password] { width: 100%; max-width: 520px; display: block; }
@media (min-width: 760px) { #vault .layout { grid-template-columns: 180px minmax(0, 1fr); gap: 24px; } #vault nav.cats { flex-direction: column; } }
#vault .tools { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin: 8px 0; }
#vault .card .card { margin: 10px 0 0; }
main { max-width: 860px; margin: 0 auto; padding: 24px; }
h2 { font-size: 18px; margin: 28px 0 10px; }
p.note, td.note, span.note { color: var(--soft); font-size: 14px; }
.card { background: var(--card); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; margin: 0 0 14px; }
.device { display: grid; grid-template-columns: 1fr auto; gap: 4px 16px; }
.device h3 { margin: 0; font-size: 18px; }
.device .seen { text-align: right; white-space: nowrap; }
.device .facts { grid-column: 1 / -1; color: var(--soft); font-size: 14px; }
.device .tools { grid-column: 1 / -1; display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-top: 8px; }
.device .tools form { display: flex; gap: 6px; margin: 0; }
.pill { display: inline-block; border: 1px solid var(--line); border-radius: 999px; padding: 1px 9px; margin: 2px 4px 2px 0; font-size: 13px; color: var(--ink); }
input[type=text], input[type=password] { font: inherit; padding: 7px 9px; border: 1px solid var(--line); border-radius: 7px; background: var(--paper); color: var(--ink); min-width: 0; }
label { display: block; margin: 12px 0 4px; }
button, a.button { font: inherit; padding: 7px 14px; border: 1px solid var(--accent); border-radius: 7px; background: var(--accent); color: var(--paper); cursor: pointer; text-decoration: none; display: inline-block; }
button.plain, a.plain { background: transparent; color: var(--accent); }
button.danger { background: transparent; border-color: var(--bad); color: var(--bad); }
.err { color: var(--bad); }
.ok { color: var(--accent); }
label.tick { display: block; margin: 4px 0; }
.topic { margin: 12px 0 2px; }
.paper h3 { margin: 0; font-size: 18px; }
.paper .tools { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 8px; }
.paper .tools form { margin: 0; }
textarea { font: inherit; width: 100%; box-sizing: border-box; padding: 7px 9px; border: 1px solid var(--line); border-radius: 7px; background: var(--paper); color: var(--ink); }
.code { font: 700 34px/1.2 ui-monospace, Menlo, monospace; letter-spacing: .12em; margin: 8px 0; }
code { font-family: ui-monospace, Menlo, monospace; font-size: 14px; }
.or { color: var(--soft); margin: 14px 0; }
@media (max-width: 560px) { .device { grid-template-columns: 1fr; } .device .seen { text-align: left; } }
"""

SERVICES = {
    "books": "Books", "audiobooks": "Audiobooks", "music": "Music", "notes": "Notes", "calendar": "Calendar",
    "photos": "Photos", "house": "House", "recipes": "Recipes",
}


def page(config, title, body, user=None, csrf=None):
    top = ""
    if user is not None:
        if not user["is_admin"]:
            top += '<a class="nav" href="%s/">Devices</a>' % escape(config.prefix)
        if user["is_admin"]:
            top += ('<a class="nav" href="%s/">Devices</a><a class="nav" href="%s/people">People</a><a class="nav" href="%s/credentials">Credentials</a>'
                    % (escape(config.prefix), escape(config.prefix), escape(config.prefix)))
        top += '<a class="nav" href="%s/paper">Daily paper</a><a class="nav" href="%s/games">Games</a>' % (escape(config.prefix), escape(config.prefix))
        top += ('<span class="note">%s</span><form method="post" action="%s/logout">%s<button class="plain">Sign out</button></form>'
               % (escape(user["display_name"] or user["username"]), escape(config.prefix), hidden(csrf)))
    return ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
            "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            "<meta name=\"robots\" content=\"noindex\"><title>%s · GZreader hub</title><style>%s</style></head>"
            "<body><header><h1><a href=\"%s/\" style=\"color:inherit;text-decoration:none\">GZreader hub</a></h1>%s</header><main>%s%s</main></body></html>"
            % (escape(title), STYLE, escape(config.prefix), top, body,
               ('<p class="note" id="build" style="margin-top:32px">Test build %s</p>' % escape(config.build)) if getattr(config, "build", "") else ""))


def hidden(csrf):
    return '<input type="hidden" name="csrf" value="%s">' % escape(csrf or "")


def ago(then, now=None):
    """"3 minutes ago" for a time in seconds; "never" for none."""
    if not then:
        return "never"
    gap = max(0, int((now or time.time()) - then))
    if gap < 90:
        return "just now"
    for size, one, many in ((86400, "day", "days"), (3600, "hour", "hours"), (60, "minute", "minutes")):
        if gap >= size:
            count = gap // size
            return "%d %s ago" % (count, one if count == 1 else many)
    return "just now"


def stamp(then):
    return time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime(then)) if then else ""


def login(config, error=None, username=""):
    parts = ["<h2>Sign in</h2>"]
    if error:
        parts.append('<p class="err">%s</p>' % escape(error))
    if config.oidc:
        parts.append('<p><a class="button" href="%s/login/oidc">Sign in with %s</a></p>' % (escape(config.prefix), escape(config.oidc_name)))
    if config.oidc and config.password_login:
        parts.append('<p class="or">or with the hub\'s own account</p>')
    if config.password_login:
        parts.append(
            '<form method="post" action="%s/login" class="card">'
            '<label for="u">User name</label><input id="u" type="text" name="username" value="%s" autocomplete="username" autocapitalize="none" required>'
            '<label for="p">Password</label><input id="p" type="password" name="password" autocomplete="current-password" required>'
            '<p><button>Sign in</button></p></form>' % (escape(config.prefix), escape(username)))
    return page(config, "Sign in", "".join(parts))


def setup(config, error=None, username=""):
    body = ("<h2>Set up the hub</h2><p class=\"note\">Nobody has an account yet. Make the first one: it's the hub's administrator.</p>"
            + ('<p class="err">%s</p>' % escape(error) if error else "")
            + '<form method="post" action="%s/setup" class="card">'
              '<label for="u">User name</label><input id="u" type="text" name="username" value="%s" autocomplete="username" autocapitalize="none" required>'
              '<label for="p">Password (12 characters or more)</label><input id="p" type="password" name="password" autocomplete="new-password" minlength="12" required>'
              '<label for="p2">Password again</label><input id="p2" type="password" name="password2" autocomplete="new-password" minlength="12" required>'
              '<p><button>Create the account</button></p></form>' % (escape(config.prefix), escape(username)))
    if config.oidc:
        body += ('<p class="or">or</p><p><a class="button" href="%s/login/oidc">Sign in with %s</a> '
                 '<span class="note">The first person to sign in becomes the administrator.</span></p>'
                 % (escape(config.prefix), escape(config.oidc_name)))
    return page(config, "Set up", body)


def accounts_html(raw):
    try:
        accounts = json.loads(raw or "[]")
    except ValueError:
        accounts = []
    pills = []
    for acc in accounts if isinstance(accounts, list) else []:
        if not isinstance(acc, dict):
            continue
        label = SERVICES.get(str(acc.get("service")), str(acc.get("service") or "?"))
        detail = " · ".join(str(x) for x in (acc.get("server"), acc.get("user"), acc.get("host")) if x)
        pills.append('<span class="pill">%s%s</span>' % (escape(label), (": " + escape(detail)) if detail else ""))
    return "".join(pills) or '<span class="note">No accounts connected</span>'


def person_name(person):
    return person["display_name"] or person["username"]


def people_options(people, chosen=None):
    return "".join('<option value="%d"%s>%s</option>' % (p["id"], " selected" if p["id"] == chosen else "", escape(person_name(p)))
                   for p in people)


def device_card(config, dev, csrf, show_owner, people=None):
    facts = [x for x in (dev["model"], ("GZreader " + dev["version"]) if dev["version"] else "") if x]
    if dev["battery"] is not None:
        facts.append("battery %d%%%s" % (dev["battery"], ", charging" if dev["charging"] else ""))
    if show_owner:
        facts.append("owner: " + (dev["owner_name"] or dev["owner"]))
    base = "%s/devices/%d" % (config.prefix, dev["id"])
    auto = bool(dev["auto_update"])
    return (
        '<div class="card device" id="device-%d"><h3>%s</h3>'
        '<div class="seen">Last seen <time datetime="%s" title="%s">%s</time></div>'
        '<div class="facts">%s</div><div class="facts">%s</div>'
        '<div class="tools">'
        '<form method="post" action="%s/rename">%s<input type="text" name="name" value="%s" maxlength="60" aria-label="Device name" required><button class="plain">Rename</button></form>'
        '<form method="post" action="%s/auto-update">%s<input type="hidden" name="on" value="%s"><button class="plain">%s</button></form>'
        '%s<form method="post" action="%s/remove">%s<button class="danger">Remove</button></form>'
        '</div><div class="facts">Install updates automatically: <strong>%s</strong>. Changes reach the device at its next check-in.</div></div>'
        % (dev["id"], escape(dev["name"]),
           time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(dev["last_seen"])) if dev["last_seen"] else "", escape(stamp(dev["last_seen"])),
           escape(ago(dev["last_seen"])),
           escape(" · ".join(facts)), accounts_html(dev["accounts"]),
           escape(base), hidden(csrf), escape(dev["name"]),
           escape(base), hidden(csrf), "0" if auto else "1", "Turn automatic updates off" if auto else "Turn automatic updates on",
           ('<form method="post" action="%s/move">%s<select name="person" aria-label="Whose device">%s</select><button class="plain">Move</button></form>'
            % (escape(base), hidden(csrf), people_options(people, dev["user_id"]))) if people and len(people) > 1 else "",
           escape(base), hidden(csrf), "on" if auto else "off"))


def devices(config, user, csrf, rows, notice=None, people=None):
    """`people`: for a manager, everyone (devices are shown under their person)."""
    parts = []
    if notice:
        parts.append('<p class="note">%s</p>' % escape(notice))
    if not rows:
        parts.append('<h2>Devices</h2><p class="note">No device has joined yet.</p>')
    elif people:
        for person in people:
            theirs = [dev for dev in rows if dev["user_id"] == person["id"]]
            if theirs:
                parts.append('<h2>%s</h2>' % escape(person_name(person)))
                parts.extend(device_card(config, dev, csrf, False, people) for dev in theirs)
    else:
        parts.append('<h2>Devices</h2>')
        parts.extend(device_card(config, dev, csrf, False) for dev in rows)
    who = ""
    if people and len(people) > 1:
        who = '<label for="for">For</label><select id="for" name="person">%s</select>' % people_options(people, user["id"])
    parts.append('<form method="post" action="%s/devices/add" class="row">%s<div>%s</div><button>Add a device</button></form>'
                 % (escape(config.prefix), hidden(csrf), who))
    if getattr(config, "oidc", False) and not user["oidc_sub"]:
        # (signed in with the hub's own password: the provider's sign-in can be added to this same account)
        parts.append('<h2>Your account</h2><form method="post" action="%s/account/link-oidc" class="card" id="link-oidc">%s'
                     '<p>You sign in to this account (%s) with its password. To sign in to it with %s as well, link the two: '
                     'you\'ll be sent to %s to sign in there once.</p><p><button class="plain">Link %s</button></p></form>'
                     % (escape(config.prefix), hidden(csrf), escape(user["username"]), escape(config.oidc_name), escape(config.oidc_name), escape(config.oidc_name)))
    return page(config, "Devices", "".join(parts), user, csrf)


def people_page(config, user, csrf, rows, error=None):
    parts = ["<h2>People</h2>",
             '<p class="note">Everyone in the household. A manager sees and changes everything here; a member sees their own devices. '
             'Someone with no way to sign in (a child, say) still has devices: you add and manage them.</p>']
    if error:
        parts.append('<p class="err">%s</p>' % escape(error))
    for person in rows:
        base = "%s/people/%d" % (config.prefix, person["id"])
        ways = [w for w in ("single sign-on" if person["oidc_sub"] else "", "a password" if person["pw_hash"] else "") if w]
        facts = ["manager" if person["is_admin"] else "member",
                 "%d device%s" % (person["device_count"], "" if person["device_count"] == 1 else "s"),
                 ("signs in with " + " and ".join(ways)) if ways else "no sign-in"]
        tools = ['<form method="post" action="%s/rename">%s<input type="text" name="display_name" value="%s" maxlength="60" aria-label="Name" required>'
                 '<button class="plain">Rename</button></form>' % (escape(base), hidden(csrf), escape(person_name(person)))]
        if person["id"] != user["id"]:
            tools.append('<form method="post" action="%s/role">%s<input type="hidden" name="manager" value="%s"><button class="plain">%s</button></form>'
                         % (escape(base), hidden(csrf), "0" if person["is_admin"] else "1",
                            "Make a member" if person["is_admin"] else "Make a manager"))
        if config.password_login:
            tools.append('<form method="post" action="%s/password">%s<input type="password" name="password" minlength="12" placeholder="New password" '
                         'autocomplete="new-password" aria-label="New password" required><button class="plain">Set password</button></form>'
                         % (escape(base), hidden(csrf)))
        if person["id"] != user["id"]:
            tools.append('<form method="post" action="%s/remove">%s<button class="danger">Remove</button></form>' % (escape(base), hidden(csrf)))
        parts.append('<div class="card person" id="person-%d"><h3>%s</h3><div class="note">%s</div><div class="note" style="grid-column:1/-1">%s</div>'
                     '<div class="tools">%s</div></div>'
                     % (person["id"], escape(person_name(person)), escape(person["username"]), escape(" · ".join(facts)), "".join(tools)))
    parts.append(
        '<h2>Add a person</h2><form method="post" action="%s/people/add" class="card">%s'
        '<label for="nu">User name</label><input id="nu" type="text" name="username" autocapitalize="none" autocomplete="off" required>'
        '<label for="nd">Name</label><input id="nd" type="text" name="display_name" maxlength="60" autocomplete="off">'
        '%s<p><button>Add</button></p>'
        '<p class="note">With single sign-on, use the user name your identity provider gives them: their first sign-in then takes this account. '
        'Removing a person removes their devices from the hub.</p></form>'
        % (escape(config.prefix), hidden(csrf),
           '<label for="np">Password (optional, 12 characters or more)</label><input id="np" type="password" name="password" autocomplete="new-password">'
           if config.password_login else ""))
    return page(config, "People", "".join(parts), user, csrf)


def paper_page(config, user, csrf, rows, notice=None, error=None):
    """The Daily paper page: for each person (`rows` = [(person, state, rev, how many feeds of their own)]), the paper's switch and GZreader's own feeds.

    Their own feeds aren't here: the hub keeps those sealed (the Credentials page and their devices open them)."""
    parts = ["<h2>Daily paper</h2>",
             '<p class="note">Whether each person\'s daily paper is on, and which of GZreader\'s own feeds it\'s made from. '
             'Their devices take a change at their next check-in, and a change made on one of their devices comes here and goes on to the others.</p>'
             '<p class="note">A person\'s own feeds are kept sealed, because a feed\'s address can carry a key: the hub stores them but can\'t read them. '
             '%s</p>' % ('Add or change them on the <a href="%s/credentials">Credentials</a> page, or on one of their devices.' % escape(config.prefix)
                         if user["is_admin"] else "Add or change them on one of your devices, or ask a manager.")]
    if notice:
        parts.append('<p class="ok">%s</p>' % escape(notice))
    if error:
        parts.append('<p class="err">%s</p>' % escape(error))
    for person, state, rev, own in rows:
        base = "%s/paper/%d" % (config.prefix, person["id"])
        boxes, topic_now = [], None
        for feed_id, topic, name, site, off in paper.DEFAULT_FEEDS:
            if topic != topic_now:
                boxes.append('<div class="note topic">%s</div>' % escape(topic))
                topic_now = topic
            boxes.append('<label class="tick"><input type="checkbox" name="d_%s" value="1"%s> %s <span class="note">%s</span></label>'
                         % (feed_id, " checked" if paper.default_on(state, feed_id, off) else "", escape(name), escape(site)))
        parts.append(
            '<div class="card paper" id="paper-%d"><h3>%s</h3><p class="note">%s %s</p>'
            '<form method="post" action="%s/save">%s'
            '<label class="tick"><input type="checkbox" name="enabled" value="1"%s> <b>Daily paper on</b></label>%s'
            '<p><button>Save</button></p></form></div>'
            % (person["id"], escape(person_name(person)),
               "Not kept here yet: their first device to check in brings its own, or save this to set it." if not rev else "Kept here, and on their devices.",
               "%d of their own feed%s, sealed." % (own, "" if own == 1 else "s") if own else "None of their own feeds here.",
               escape(base), hidden(csrf), " checked" if state["enabled"] else "", "".join(boxes)))
    return page(config, "Daily paper", "".join(parts), user, csrf)


def games_page(config, user, csrf, people, games):
    """The Games page: everyone's game totals as their devices sent them, and the games you're in. Nothing is changed here."""
    names = {person["id"]: person["name"] for person in people}
    parts = ["<h2>Games</h2>",
             '<p class="note">Games are played on the Kindles; the hub passes the moves along and keeps the totals each device sends. '
             'This page only shows them.</p>']
    rows = []
    for person in people:
        for game, fields in sorted(person["stats"].items()):
            facts = " · ".join("%s %s" % (escape(name.replace("_", " ")), escape(str(value))) for name, value in sorted(fields.items()))
            rows.append("<tr><td>%s</td><td>%s</td><td class=\"note\">%s</td></tr>" % (escape(person["name"]), escape(game.replace("_", " ")), facts))
    parts.append('<div class="card"><h3 style="margin:0 0 6px;font-size:18px">Totals</h3>%s</div>'
                 % (('<table style="border-collapse:collapse;width:100%%">%s</table>' % "".join(rows)) if rows
                    else '<p class="note">No device has sent any yet.</p>'))
    lines = []
    for game in games:
        who = ", ".join(escape(names.get(player, "someone")) for player in game["players"])
        if game["state"] == "over":
            status = "over"
        elif game["turn"] is not None:
            status = "%s to move" % escape(names.get(game["turn"], "someone"))
        else:
            status = "open room" if game["open"] else "going on"
        lines.append('<div class="tools"><strong>%s</strong><span class="note">%s · %s · %d move%s · %s</span></div>'
                     % (escape(game["kind"].replace("_", " ")), who, status, game["seq"], "" if game["seq"] == 1 else "s", escape(ago(game["updated"]))))
    parts.append('<div class="card"><h3 style="margin:0 0 6px;font-size:18px">Your games</h3>%s</div>'
                 % ("".join(lines) if lines else '<p class="note">None yet. Start one from a Kindle.</p>'))
    return page(config, "Games", "".join(parts), user, csrf)


def link_oidc(config, user, csrf, address):
    """The step between pressing Link and the provider: a link to follow (see the server's note on why not a redirect)."""
    body = ('<h2>Link %s</h2><div class="card"><p>Sign in at %s once, and it will open this account (%s) from then on.</p>'
            '<p><a class="button" id="link-go" href="%s" rel="noreferrer">Continue to %s</a> '
            '<a class="button plain" href="%s/">Cancel</a></p></div>'
            % (escape(config.oidc_name), escape(config.oidc_name), escape(user["username"]), escape(address), escape(config.oidc_name), escape(config.prefix)))
    return page(config, "Link single sign-on", body, user, csrf)


def added(config, user, csrf, code, minutes, for_person=None):
    address = config.base_url or "this hub's address"
    body = (
        "<h2>Add a device</h2><div class=\"card\"><p>On the Kindle: Settings → Accounts and services → Device hub "
        "(or the setup page's Hub tab), then enter</p>"
        "<p>Hub address<br><code>%s</code></p><p>Code</p><div class=\"code\">%s</div>"
        "<p class=\"note\">The code works once, for %d minutes. The device joins as %s.</p></div>"
        '<p><a class="button plain" href="%s/">Back to devices</a></p>'
        % (escape(address), escape(code), minutes, (escape(for_person) + "'s") if for_person else "yours", escape(config.prefix)))
    return page(config, "Add a device", body, user, csrf)


def credentials(config, user, csrf):
    """The Credentials page: an empty frame its script (static/vault.js) fills. Everything secret stays in the browser."""
    body = (
        '<h2>Credentials</h2>'
        '<p class="note">The sign-ins of each person\'s services, kept here so every one of their devices picks them up, also when they change. '
        'They\'re encrypted in this browser before they\'re saved: the hub stores them but can\'t read them. '
        'Only your vault passphrase, or a device they were handed to, opens them.</p>'
        '<div id="vault" data-prefix="%s" data-csrf="%s"><p class="note">This page needs JavaScript.</p></div>'
        '<script src="%s/static/vault.js"></script>'
        % (escape(config.prefix), escape(csrf or ""), escape(config.prefix)))
    return page(config, "Credentials", body, user, csrf)


def message(config, title, text, user=None, csrf=None):
    body = "<h2>%s</h2><p>%s</p><p><a class=\"button plain\" href=\"%s/\">Back</a></p>" % (escape(title), escape(text), escape(config.prefix))
    return page(config, title, body, user, csrf)
