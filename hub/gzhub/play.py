"""Playing the games on the hub's own pages (the Play tab): the same rooms the Kindles play in, so a game started on
a Kindle can go on in a browser and the other way round.

A browser plays exactly as a Kindle does: it puts the same events on the game's list (games.Games.add_event), and
every Kindle plays them again with its own rules (gzreader_<game>room.lua). The rules a browser needs are here, in
Python, kept the same as the Kindle's (hub/tests/test_play.py plays games here and has GZreader's own room code,
run with luajit, follow them). The page itself only draws what it's told and sends what was tapped (static/play.js).

Signed-in people only: each plays as themselves (their account on the hub, the one their Kindles use).
"""
import re

KIND_RULES = {}


def rules(kind):
    return KIND_RULES.get(kind)


def number(value):
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def name_of(names, who):
    return names.get(who, "Someone")


def stones(n):
    return "1 stone" if n == 1 else "%d stones" % n


# ---------------------------------------------------------------- Mancala (gzreader_mancala.lua, gzreader_mancalaroom.lua)
class Mancala:
    """Kalah with four stones a pit. The board's list: 1-6 the first player's pits, 7 their store, 8-13 the second's,
    14 theirs. A move's body is {pit} (the board's number); its `turn` is whoever's next and the last move carries
    `over` = {winner (the person's id, 0 for a draw), stores}."""
    KIND, TITLE, RULES, SEATS, TURNS = "mancala", "Mancala", 1, 2, True
    STONES, STORE = 4, {1: 7, 2: 14}

    @staticmethod
    def setup():
        return {"rules": Mancala.RULES, "seats": Mancala.SEATS}

    @staticmethod
    def side(player):
        return (1, 6) if player == 1 else (8, 13)

    @staticmethod
    def new():
        pits = [0] * 15  # (1-based, as the Kindle's)
        for i in range(1, 15):
            pits[i] = 0 if i in (7, 14) else Mancala.STONES
        return {"pits": pits, "turn": 1, "moves": 0, "over": False, "winner": None}

    @staticmethod
    def sow(g, pit):
        """The player to play sows from `pit` (Mancala.sow): what happened, or None when it isn't allowed."""
        if g["over"]:
            return None
        turn, pits = g["turn"], g["pits"]
        a, b = Mancala.side(turn)
        if number(pit) is None or not a <= pit <= b or pits[pit] == 0:
            return None
        count = pits[pit]
        what = {"player": turn, "pit": pit, "count": count}
        pits[pit] = 0
        other_store = Mancala.STORE[2 if turn == 1 else 1]
        at = pit
        for _i in range(count):
            at = at % 14 + 1
            if at == other_store:
                at = at % 14 + 1
            pits[at] += 1
        next_turn = 2 if turn == 1 else 1
        if at == Mancala.STORE[turn]:
            what["again"] = True
            next_turn = turn
        elif a <= at <= b and pits[at] == 1 and pits[14 - at] > 0:
            what["captured"] = pits[14 - at] + 1
            pits[Mancala.STORE[turn]] += what["captured"]
            pits[at] = pits[14 - at] = 0
        over = False
        if all(pits[i] == 0 for i in range(1, 7)) or all(pits[i] == 0 for i in range(8, 14)):
            over = True
            for p in (1, 2):
                s, e = Mancala.side(p)
                left = sum(pits[s:e + 1])
                for i in range(s, e + 1):
                    pits[i] = 0
                pits[Mancala.STORE[p]] += left
                if left > 0:
                    what["swept"] = {"player": p, "count": left}
        g["turn"] = next_turn
        g["moves"] += 1
        if over:
            g["over"] = True
            g["winner"] = 1 if pits[7] > pits[14] else 2 if pits[14] > pits[7] else 0
        return what

    @staticmethod
    def replay(game, events):
        """The room after its events, as every Kindle plays it again (Room.apply)."""
        g = Mancala.new()
        room = {"g": g, "players": list(game["players"]), "broken": False, "resigned": None, "closed": False, "lines": [], "last": None}
        for e in events:
            by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
            if e.get("kind") == "join" and by not in room["players"]:
                room["players"].append(by)
            elif e.get("kind") == "move" and not room["broken"] and room["resigned"] is None:
                seat = next((i + 1 for i, p in enumerate(room["players"][:2]) if p == by), None)
                what = Mancala.sow(g, number(body.get("pit"))) if seat and seat == g["turn"] else None
                if what:
                    room["last"] = what
                    room["lines"].append((e.get("seq"), what))
                else:
                    room["broken"] = True
            elif e.get("kind") == "closed":
                room["closed"] = True
            elif e.get("kind") == "resign" and room["resigned"] is None and not g["over"]:
                room["resigned"] = by
        return room

    @staticmethod
    def mine(room, me):
        return next((i + 1 for i, p in enumerate(room["players"][:2]) if p == me), None)

    @staticmethod
    def turned(seat, pit):
        """The board's pit for one of the view's, and back (Room.turned): seat 2 sees the board turned round."""
        return pit if seat != 2 else (pit + 6) % 14 + 1

    @staticmethod
    def move_text(room, what, me, names):
        mine = Mancala.mine(room, me) or 1
        yours = what["player"] == Mancala.mine(room, me)
        vp = Mancala.turned(mine, what["pit"])
        num = 14 - vp if vp >= 8 else vp
        who = name_of(names, room["players"][what["player"] - 1])
        line = ("You sowed %s from pit %d." % (stones(what["count"]), num)) if yours else ("%s sowed %s from pit %d." % (who, stones(what["count"]), num))
        if what.get("captured"):
            line += " " + ("You captured %d." % what["captured"] if yours else "%s captured %d." % (who, what["captured"]))
        if what.get("again") and not what.get("swept"):
            line += " " + ("You go again." if yours else "%s goes again." % who)
        if what.get("swept"):
            n, owner = what["swept"]["count"], what["swept"]["player"]
            if owner == Mancala.mine(room, me):
                line += " " + ("The stone left on your side goes to your store." if n == 1 else "The %d stones left on your side go to your store." % n)
            else:
                who_left = name_of(names, room["players"][owner - 1])
                line += " " + ("The stone left on %s's side goes to their store." % who_left if n == 1 else "The %d stones left on %s's side go to their store." % (n, who_left))
        return line

    @staticmethod
    def view(game, events, me, names):
        room = Mancala.replay(game, events)
        g, seat = room["g"], Mancala.mine(room, me)
        look = seat or 1
        pits = [g["pits"][Mancala.turned(look, i)] for i in range(1, 15)]
        over = g["over"] or room["resigned"] is not None or room["closed"] or game["state"] == "over"
        winner = None  # (1: you, 2: the other, 0: a draw: as the Kindle says it)
        if room["resigned"] is not None:
            winner = 2 if room["resigned"] == me else 1
        elif g["winner"] is not None:
            winner = 0 if g["winner"] == 0 else (1 if g["winner"] == look else 2)
        full = len(room["players"]) >= 2
        my_turn = bool(seat) and full and not room["broken"] and not over and g["turn"] == seat
        moves = [i for i in range(1, 7) if pits[i - 1] > 0] if my_turn else []
        last = None
        if room["last"]:
            last = Mancala.turned(look, room["last"]["pit"])
        return {"pits": pits, "seat": seat, "my_turn": my_turn, "moves": moves, "over": over, "winner": winner,
                "broken": room["broken"], "resigned": room["resigned"], "full": full, "last": last,
                "lines": [{"seq": seq, "text": Mancala.move_text(room, what, me, names)} for seq, what in room["lines"][-12:]]}

    @staticmethod
    def move(game, events, me, data):
        """The event a move from the page makes (Room.sow): (event, None) or (None, why)."""
        room = Mancala.replay(game, events)
        g, seat = room["g"], Mancala.mine(room, me)
        if not seat:
            return None, "not_playing"
        if len(room["players"]) < 2:
            return None, "waiting"
        if room["broken"] or g["over"] or room["resigned"] is not None:
            return None, "over"
        if g["turn"] != seat:
            return None, "not_your_turn"
        vpit = number(data.get("pit"))
        if vpit is None or not 1 <= vpit <= 6:
            return None, "bad_move"
        pit = Mancala.turned(seat, vpit)
        what = Mancala.sow(g, pit)
        if not what:
            return None, "bad_move"
        event = {"kind": "move", "body": {"pit": pit}, "turn": room["players"][g["turn"] - 1]}
        if g["over"]:
            event["over"] = {"winner": 0 if g["winner"] == 0 else room["players"][g["winner"] - 1], "stores": [g["pits"][7], g["pits"][14]]}
        return event, None

    @staticmethod
    def resign(game, events, me):
        room = Mancala.replay(game, events)
        if Mancala.mine(room, me) is None:
            return None, "not_playing"
        if room["g"]["over"] or room["resigned"] is not None:
            return None, "over"
        other = next((p for p in room["players"][:2] if p != me), 0)
        return {"kind": "resign", "body": {"by": me}, "over": {"winner": other or 0, "resigned": me}}, None


KIND_RULES["mancala"] = Mancala



# ---------------------------------------------------------------- the pages and what their script asks for
ROOM_PATH = re.compile(r"/play/api/(\d+)(/move|/join|/resign)?")
PAGE_PATH = re.compile(r"/play/(\d+)")
WHY = {
    "not_your_turn": "It's not your turn.", "stale": "The board changed. Have another look.", "over": "The game is over.",
    "waiting": "Wait for someone to join.", "bad_move": "That move isn't allowed.", "not_playing": "You're not playing in this game.",
    "full": "That game is full.", "not_found": "There's no such game.", "kind_off": "That game is turned off on this hub.",
    "too_many": "You have too many games going on. Finish one first.", "out_of_date": "This page is out of date. Load it again.",
}
FILES = {"/static/play.js": ("play.js", "text/javascript; charset=utf-8")}


def style():
    """The Play tab's own look (static/play.css), in the page: the hub's pages take no style sheet from a file."""
    import os
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "play.css"), encoding="utf-8") as handle_:
        return handle_.read()


def all_events(games, game_id, upto, viewer):
    events, after = [], 0
    while after < upto:
        more = games.events(game_id, after, viewer)
        if not more:
            break
        events += more
        after = more[-1]["seq"]
    return events


def room_summary(game, me, names):
    players = game["players"]
    return {"id": game["id"], "kind": game["kind"], "title": KIND_RULES[game["kind"]].TITLE, "state": game["state"],
            "mine": me in players, "by": name_of(names, game["by"]), "players": [name_of(names, p) for p in players],
            "seats": game["seats"], "my_turn": game["turn"] == me and game["state"] != "over", "updated": game["updated"],
            "can_join": me not in players and game["state"] != "over" and len(players) < game["seats"] and (game["open"] or me in game["invited"])}


def room_state(hub, game, me):
    g = hub.games
    names = {p["id"]: p["name"] for p in g.people()}
    events = all_events(g, game["id"], game["seq"], me)
    kind = KIND_RULES[game["kind"]]
    view = kind.view(game, events, me, names)
    return dict(view, id=game["id"], kind=game["kind"], title=kind.TITLE, seq=game["seq"], state=game["state"], me=me,
                players=[{"id": p, "name": name_of(names, p), "me": p == me} for p in game["players"]],
                can_join=me not in game["players"] and game["state"] != "over" and len(game["players"]) < game["seats"])


def page_html(pages, config, user, csrf, game_id=None):
    """The Play tab's page: the script draws it (static/play.js); without it, a line saying so."""
    prefix = pages.escape(config.prefix)
    body = ('<style>%s</style>'
            '<div id="play" class="play" data-prefix="%s" data-csrf="%s"%s><p class="note">Loading…</p>'
            '<noscript><p class="note">Playing here needs JavaScript.</p></noscript></div>'
            '<script src="%s/static/play.js"></script>'
            % (style().replace("</", ""), prefix, pages.escape(csrf), (' data-game="%d"' % game_id) if game_id else "", prefix))
    return pages.page(config, "Play", body, user, csrf, "play")


def handle(handler, path, get, user, session):
    """/play, /play/<id> and /play/api/...: a page, its script, or what the script asks for (JSON)."""
    import os
    import secrets
    from . import pages
    hub, config, me = handler.hub, handler.hub.config, user["id"]
    g = hub.games
    if path in FILES and get:
        name, ctype = FILES[path]
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", name), "rb") as handle_:
            return handler.reply(200, handle_.read(), ctype)
    if path == "/play" and get:
        return handler.reply(200, page_html(pages, config, user, session["csrf"]), scripted=True)
    match = PAGE_PATH.fullmatch(path)
    if match and get:
        return handler.reply(200, page_html(pages, config, user, session["csrf"], int(match.group(1))), scripted=True)
    if not path.startswith("/play/api/"):
        return handler.reply(404, pages.message(config, "Not found", "There's nothing at this address.", user, session["csrf"]))

    def refuse(why, status=None):
        return handler.json(status or (404 if why == "not_found" else 409 if why in ("over", "not_your_turn", "stale", "full", "too_many", "kind_off") else 400),
                            {"error": why, "why": WHY.get(why, "That didn't work.")})

    data = {}
    if not get:
        data = handler.body_json()
        if not secrets.compare_digest(handler.headers.get("X-CSRF-Token") or "", session["csrf"]):
            return refuse("out_of_date", 403)
        if not isinstance(data, dict):
            return refuse("bad_request")
    if path == "/play/api/rooms" and get:
        names = {p["id"]: p["name"] for p in g.people()}
        off = g.household()["off"]
        rooms = [room_summary(game, me, names) for game in g.mine(me) if game["kind"] in KIND_RULES]
        kinds = [{"kind": k, "title": r.TITLE, "seats": r.SEATS} for k, r in KIND_RULES.items() if k not in off]
        return handler.json(200, {"me": me, "kinds": kinds, "rooms": rooms})
    if path == "/play/api/start" and not get:
        kind = rules(data.get("kind"))
        if not kind:
            return refuse("bad_kind")
        game, why = g.create(me, kind.KIND, None, kind.setup(), me if kind.TURNS else None, True)
        if not game:
            return refuse(why)
        hub.log("play: %s started a game of %s on the hub's page" % (me, kind.KIND))
        return handler.json(200, room_state(hub, game, me))
    match = ROOM_PATH.fullmatch(path)
    if not match:
        return refuse("not_found")
    game_id, part = int(match.group(1)), match.group(2)
    game = g.game(game_id)
    if not g.may_see(game, me) or game["kind"] not in KIND_RULES:
        return refuse("not_found")
    kind = KIND_RULES[game["kind"]]
    if part is None and get:
        after, wait = str(handler.query.get("after") or ""), str(handler.query.get("wait") or "")
        if after.isdigit() and wait.isdigit() and game["state"] != "over":
            g.wait(game_id, int(after), int(wait))
            game = g.game(game_id)
        return handler.json(200, room_state(hub, game, me))
    if part == "/join" and not get:
        joined, why = g.join(game_id, me)
        return handler.json(200, room_state(hub, joined, me)) if joined else refuse(why)
    if part in ("/move", "/resign") and not get:
        if number(data.get("after")) != game["seq"]:
            return refuse("stale")
        events = all_events(g, game_id, game["seq"], me)
        event, why = (kind.move(game, events, me, data) if part == "/move" else kind.resign(game, events, me))
        if not event:
            return refuse(why)
        seq, why = g.add_event(game_id, me, game["seq"] if event["kind"] == "move" else None, event["kind"], event.get("body"),
                               turn=event.get("turn"), over=event.get("over"), set_turn="turn" in event)
        if seq is None:
            return refuse(why)
        return handler.json(200, room_state(hub, g.game(game_id), me))
    return refuse("not_found")
