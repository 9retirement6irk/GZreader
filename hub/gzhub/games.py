"""The hub as a game server for the household's GZreaders.

The rules of every game live on the devices. The hub keeps what has to be
shared and puts it in order:

- each person's game totals (played, wins, bests), sent by their devices;
- short messages between people on the hub;
- games: who plays, a numbered list of events (moves, calls, claims, chat),
  whose turn it is, and when it's over;
- the luck, so that no player's device decides it: every game gets a seed
  of the hub's (`hub_seed`, handed to every player alike, for whatever is
  dealt at the start), and a game made with a deck (`setup.deck`: a size,
  or a list of items) has it shuffled by the hub and kept here, unseen. A
  player asks the hub to draw (`draw`): the hub takes the next items off
  the deck and puts them on the game's list as a `draw` event. Bingo's
  caller is this. With `setup.every` (seconds) the hub goes on drawing by
  itself, one item every that many seconds, once a player has drawn the
  first: nobody can draw faster than the rest, and a player's own draw after
  the first is refused (`auto`). It draws only while someone is asking for
  the game's news, so a room nobody has open waits.
- hands (`setup.hands: true`), for a game where each player holds what they
  drew and the others mustn't see it (Word Tiles' racks): a draw can be
  private (`private: true`: the others see only how many), the hub keeps
  every player's hand, and an event can spend items from it (`spend`; the
  hub refuses what isn't held), put them back in the deck (`back`) and draw
  again (`draw: n`) in one go. A spend is shown to everyone unless it's
  `secret`. When the game is over the hub shows every hand (`hands`), so
  the devices can count what was left.

- invites: a game can be made for people asked by name (`invite`: their
  ids). It isn't open to anyone else; each one asked sees it among their
  games (`invited`) and joins it (`join`) or says no (`decline`), and its
  maker can take an invite back (`uninvite`). Each is a hub event on the
  game's list (`join`, `decline`, `uninvite`), so the players see it.
- friends: `people` says, for the person asking, how many games each other
  person has finished with them (`together`), how many of those the one
  asking won and lost against them (`wins`, `losses`: from the game's
  result's `winner`, or its glance's), and whose guest a guest is.
- glance: a player's device says what the game looks like now (`glance`:
  scores, a small board, the winner once it's over; 2 KB at most), for the
  lists of games; the hub keeps the latest, doesn't read it (but `winner`).
- a turn limit: `setup.pace` (days, 1 to 14): a game whose turn hasn't
  moved for that long is `late`, and any other player may skip the late
  one's turn (`skip`: a hub event `skip` {who}, the turn to the next seat).
- from the hub's Games page, a game's maker or a manager can open its room to
  anyone or close it to new players (a hub event `lobby` {open}), change its
  settings while it's on (Bingo's `every`, the turn limit `pace`, `seats`:
  a hub event `settings` {what changed}), and close the game (`closed`
  {by}; it's over, with the result {closed: true}).
- the household's settings (`household`, managers): which games may be played
  online (a new game of one that's off is refused: `kind_off`), Bingo's
  pace for new rooms, and a turn limit for games that don't set one.

A device acts for its person. For a game with turns the hub lets only the
person whose turn it is move, and only on top of the newest event (two
devices of one person can't both move); what a move *means* it doesn't
look at. A device waiting in a live game asks for events "after number N"
and may ask the hub to hold the request until there is one (`wait`).

Message texts and game events are kept readable in the database (the hub
has to hand them out) and never logged.
"""
import json
import re
import secrets
import threading
import time

NAME = re.compile(r"[a-z0-9_-]{1,24}")
TEXT_LIMIT = 500          # a message
BODY_LIMIT = 4096         # an event's body, as JSON
SETUP_LIMIT = 8192        # a game's setup, as JSON
MAX_PLAYERS = 12
MAX_EVENTS = 5000         # in one game
MAX_OPEN_GAMES = 40       # a person's games that aren't over
MAX_WAIT = 25             # seconds a request is held
MAX_WAITERS = 64          # held requests at once (each is a thread)
KEEP_OVER = 14 * 86400    # a finished game is listed this long
MAX_DECK = 500            # items in a game's deck
DRAW_WHO = ("any", "creator", "turn")  # who may ask the hub to draw (setup.draw; "any" unless set)
RESERVED = ("draw", "join", "decline", "uninvite", "skip", "lobby", "settings", "closed")  # event kinds only the hub puts on a list
KINDS = ("bingo", "mancala", "wordtiles", "mosaic")  # the games GZreader plays online (the household's settings turn each on or off)
EVERY = (3, 120)  # seconds between the hub's own draws (setup.every), at least and at most
GLANCE_LIMIT = 2048  # a game's glance, bytes of JSON
PACE_DAYS = (1, 14)  # setup.pace: days a turn may take, at least and at most
MAX_REFILL = 20  # items an event may draw for its player (`draw: n`)
STAT_GAMES = 60
STAT_FIELDS = 16


def packed(value, limit):
    """`value` as compact JSON if it's an object within `limit` bytes, else None."""
    if not isinstance(value, dict):
        return None
    try:
        text = json.dumps(value, separators=(",", ":"), sort_keys=True)
    except (TypeError, ValueError):
        return None
    return text if len(text.encode()) <= limit else None


def clean_text(text, limit=TEXT_LIMIT):
    text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]+", "", str(text or "")).strip()
    return text[:limit]


def clean_stats(value):
    """{ game: { field: number or short text } } kept to known shapes."""
    out = {}
    for game, fields in (value.items() if isinstance(value, dict) else []):
        if not (isinstance(game, str) and NAME.fullmatch(game) and isinstance(fields, dict)) or len(out) >= STAT_GAMES:
            continue
        kept = {}
        for name, number in fields.items():
            if not (isinstance(name, str) and NAME.fullmatch(name)) or len(kept) >= STAT_FIELDS or isinstance(number, bool):
                continue
            if isinstance(number, (int, float)) and abs(number) < 1e12:
                kept[name] = number
            elif isinstance(number, str) and len(number) <= 40:
                kept[name] = clean_text(number, 40)
        if kept:
            out[game] = kept
    return out


class Games:
    def __init__(self, db):
        self.db = db
        self.news = threading.Condition()
        self.generation = 0   # (goes up with every event: a waiter that missed the call sees it moved)
        self.waiting = 0

    # ------------------------------------------------------------ people and their totals
    def put_stats(self, user_id, stats):
        now = int(time.time())
        for game, fields in clean_stats(stats).items():
            self.db.run("INSERT INTO game_stats (user_id, game, stats, updated) VALUES (?, ?, ?, ?) "
                        "ON CONFLICT(user_id, game) DO UPDATE SET stats = excluded.stats, updated = excluded.updated",
                        (user_id, game, json.dumps(fields, sort_keys=True), now))

    def people(self, me=None):
        """Everyone on the hub by name, with their game totals; for `me`, how many games each has finished
        with them (`together`), and for a guest, whose (`guest_of`)."""
        stats = {}
        for row in self.db.all("SELECT user_id, game, stats FROM game_stats"):
            stats.setdefault(row["user_id"], {})[row["game"]] = json.loads(row["stats"])
        together, wins, losses = {}, {}, {}
        if me is not None:
            for row in self.db.all("SELECT other.user_id AS who, games.id AS gid FROM game_players mine "
                                   "JOIN game_players other ON other.game_id = mine.game_id AND other.user_id != mine.user_id "
                                   "JOIN games ON games.id = mine.game_id WHERE mine.user_id = ? AND games.state = 'over'", (me,)):
                who = row["who"]
                together[who] = together.get(who, 0) + 1
                won = self.winner_of(self.game(row["gid"]))
                if won == me:
                    wins[who] = wins.get(who, 0) + 1
                elif won == who:
                    losses[who] = losses.get(who, 0) + 1
        hosts = {row["user_id"]: row["host"] for row in self.db.all("SELECT user_id, host FROM guests")}
        out = []
        for row in self.db.all("SELECT id, username, display_name FROM users ORDER BY username COLLATE NOCASE"):
            person = {"id": row["id"], "name": row["display_name"] or row["username"], "stats": stats.get(row["id"], {})}
            if me is not None:
                person["together"] = together.get(row["id"], 0)
                person["wins"], person["losses"] = wins.get(row["id"], 0), losses.get(row["id"], 0)
            if row["id"] in hosts:
                person["guest_of"] = hosts[row["id"]]
            out.append(person)
        return out

    # ------------------------------------------------------------ messages
    def send(self, from_id, to_id, text):
        text = clean_text(text)
        if not text or from_id == to_id or not self.db.user(to_id):
            return None
        cur = self.db.run("INSERT INTO messages (from_user, to_user, text, at) VALUES (?, ?, ?, ?)", (from_id, to_id, text, int(time.time())))
        return cur.lastrowid

    def messages(self, user_id, after=0):
        rows = self.db.all("SELECT * FROM messages WHERE id > ? AND (to_user = ? OR from_user = ?) ORDER BY id LIMIT 200", (after, user_id, user_id))
        return [{"id": row["id"], "from": row["from_user"], "to": row["to_user"], "text": row["text"], "at": row["at"],
                 "read": row["read_at"] is not None} for row in rows]

    def read(self, user_id, upto):
        self.db.run("UPDATE messages SET read_at = ? WHERE to_user = ? AND id <= ? AND read_at IS NULL", (int(time.time()), user_id, upto))

    def unread(self, user_id):
        return self.db.one("SELECT COUNT(*) AS n FROM messages WHERE to_user = ? AND read_at IS NULL", (user_id,))["n"]

    # ------------------------------------------------------------ games
    def players(self, game_id):
        return [row["user_id"] for row in self.db.all("SELECT user_id FROM game_players WHERE game_id = ? ORDER BY seat", (game_id,))]

    def game(self, game_id):
        row = self.db.one("SELECT * FROM games WHERE id = ?", (game_id,))
        if not row:
            return None
        secret = self.db.one("SELECT seed, deck FROM game_secrets WHERE game_id = ?", (game_id,))
        return {"id": row["id"], "kind": row["kind"], "state": row["state"], "open": bool(row["open"]), "by": row["created_by"],
                "players": self.players(game_id), "turn": row["turn"], "seq": row["seq"], "setup": json.loads(row["setup"]),
                "result": json.loads(row["result"]) if row["result"] else None, "created": row["created_at"], "updated": row["updated_at"],
                "hub_seed": secret["seed"] if secret else None,
                "deck_left": len(json.loads(secret["deck"])) if secret and secret["deck"] else None,
                "seats": self.seats(json.loads(row["setup"])),
                "invited": self.invited(game_id),
                "glance": self.glance_of(game_id),
                "pace": self.pace(json.loads(row["setup"])),
                "late": self.is_late(row),
                "hands": self.hands(game_id) if row["state"] == "over" else None}

    @staticmethod
    def pace(setup):
        """The days a turn may take (setup.pace), or None."""
        days = setup.get("pace") if isinstance(setup, dict) else None
        if isinstance(days, int) and not isinstance(days, bool) and PACE_DAYS[0] <= days <= PACE_DAYS[1]:
            return days
        return None

    def is_late(self, row, now=None):
        """Has the turn of a game with a turn limit not moved for longer than it?"""
        days = self.pace(json.loads(row["setup"]))
        if not days or row["state"] != "playing" or row["turn"] is None:
            return False
        return (now or time.time()) - row["updated_at"] > days * 86400

    def glance_of(self, game_id):
        row = self.db.one("SELECT body FROM game_glance WHERE game_id = ?", (game_id,))
        return json.loads(row["body"]) if row else None

    def set_glance(self, game_id, user_id, body):
        """A player's device says what the game looks like now; the latest is kept."""
        text = packed(body, GLANCE_LIMIT) if isinstance(body, dict) else None
        if text is None:
            return None, "bad_body"
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["players"]:
                return None, "not_found"
            self.db.run("INSERT INTO game_glance (game_id, body, by_user, at) VALUES (?, ?, ?, ?) "
                        "ON CONFLICT(game_id) DO UPDATE SET body = excluded.body, by_user = excluded.by_user, at = excluded.at",
                        (game_id, text, user_id, int(time.time())))
            return True, None

    def skip(self, game_id, user_id):
        """A late turn skipped by another player: the turn goes to the next seat after the late one's."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["players"]:
                return None, "not_found"
            if not game["late"]:
                return None, "not_late"
            if game["turn"] == user_id:
                return None, "your_turn"
            seats = game["players"]
            late = game["turn"]
            nxt = seats[(seats.index(late) + 1) % len(seats)] if late in seats else seats[0]
            self.add_event(game_id, user_id, None, "skip", {"who": late}, turn=nxt, set_turn=True, hub=True)
            return self.game(game_id), None

    @staticmethod
    def winner_of(game):
        """Who won a finished game: its result's `winner`, or its glance's; None when not said (0: nobody)."""
        for part in (game.get("result"), game.get("glance")):
            if isinstance(part, dict) and isinstance(part.get("winner"), int) and not isinstance(part.get("winner"), bool):
                return part["winner"]
        return None

    def invited(self, game_id):
        """The people asked to a game who haven't joined it or said no, in the order asked."""
        return [r["user_id"] for r in self.db.all("SELECT user_id FROM game_invites WHERE game_id = ? ORDER BY at, user_id", (game_id,))]

    def hands(self, game_id):
        """Every player's hand ({id: [items]}): handed out only once the game is over."""
        rows = self.db.all("SELECT user_id, items FROM game_hands WHERE game_id = ?", (game_id,))
        return {str(row["user_id"]): json.loads(row["items"]) for row in rows} or None

    def hand(self, game_id, user_id):
        row = self.db.one("SELECT items FROM game_hands WHERE game_id = ? AND user_id = ?", (game_id, user_id))
        return json.loads(row["items"]) if row else []

    def set_hand(self, game_id, user_id, items):
        self.db.run("INSERT INTO game_hands (game_id, user_id, items) VALUES (?, ?, ?) "
                    "ON CONFLICT (game_id, user_id) DO UPDATE SET items = excluded.items", (game_id, user_id, json.dumps(items)))

    @staticmethod
    def good_items(items):
        return isinstance(items, list) and 1 <= len(items) <= MAX_DECK and all(
            (isinstance(i, int) and not isinstance(i, bool)) or (isinstance(i, str) and 0 < len(i) <= 24) for i in items)

    @staticmethod
    def seats(setup):
        """How many may play: `setup.seats` (2 to MAX_PLAYERS), or MAX_PLAYERS."""
        n = setup.get("seats") if isinstance(setup, dict) else None
        return n if isinstance(n, int) and not isinstance(n, bool) and 2 <= n <= MAX_PLAYERS else MAX_PLAYERS

    # ------------------------------------------------------------ the household's game settings
    HOUSEHOLD = {"off": [], "bingo_every": None, "pace": None}

    def household(self):
        """{off: [kinds not played online], bingo_every: seconds for new Bingo rooms or None, pace: days or None}."""
        row = self.db.one("SELECT value FROM hub_settings WHERE key = 'games'")
        got = json.loads(row["value"]) if row else {}
        out = dict(self.HOUSEHOLD)
        if isinstance(got.get("off"), list):
            out["off"] = [k for k in got["off"] if k in KINDS]
        if isinstance(got.get("bingo_every"), int) and EVERY[0] <= got["bingo_every"] <= EVERY[1]:
            out["bingo_every"] = got["bingo_every"]
        if isinstance(got.get("pace"), int) and PACE_DAYS[0] <= got["pace"] <= PACE_DAYS[1]:
            out["pace"] = got["pace"]
        return out

    def set_household(self, off=None, bingo_every=None, pace=None):
        value = {"off": [k for k in (off or []) if k in KINDS],
                 "bingo_every": bingo_every if isinstance(bingo_every, int) and EVERY[0] <= bingo_every <= EVERY[1] else None,
                 "pace": pace if isinstance(pace, int) and PACE_DAYS[0] <= pace <= PACE_DAYS[1] else None}
        self.db.run("INSERT INTO hub_settings (key, value) VALUES ('games', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    (json.dumps(value, sort_keys=True),))
        return self.household()

    # ------------------------------------------------------------ a game's room, from the hub's page
    def set_open(self, game_id, by_user, open_):
        """A room opened to anyone, or closed to new players (those asked can still come). (game, None) or (None, why)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            if game["open"] == bool(open_):
                return game, None
            self.db.run("UPDATE games SET open = ? WHERE id = ?", (1 if open_ else 0, game_id))
            self.add_event(game_id, by_user, None, "lobby", {"open": bool(open_)}, hub=True, anyone=True)
            return self.game(game_id), None

    def set_settings(self, game_id, by_user, every=None, pace=None, seats=None, no_pace=False):
        """A game's settings changed while it's on: Bingo's pace (`every`, a game with the hub's own draws), the turn
        limit (`pace` days; `no_pace`: none), the seats (not fewer than are taken). (game, None) or (None, why)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            setup, changed = dict(game["setup"]), {}
            if every is not None:
                if not setup.get("every") or not (isinstance(every, int) and EVERY[0] <= every <= EVERY[1]):
                    return None, "bad_setup"
                if every != setup["every"]:
                    setup["every"] = changed["every"] = every
            if no_pace and "pace" in setup:
                del setup["pace"]
                changed["pace"] = None
            elif pace is not None:
                if not (isinstance(pace, int) and PACE_DAYS[0] <= pace <= PACE_DAYS[1]):
                    return None, "bad_setup"
                if pace != setup.get("pace"):
                    setup["pace"] = changed["pace"] = pace
            if seats is not None:
                taken = len(game["players"]) + len(game["invited"])
                if not (isinstance(seats, int) and max(2, taken) <= seats <= MAX_PLAYERS):
                    return None, "bad_setup"
                if seats != self.seats(setup):
                    setup["seats"] = changed["seats"] = seats
            if not changed:
                return game, None
            self.db.run("UPDATE games SET setup = ? WHERE id = ?", (json.dumps(setup, separators=(",", ":"), sort_keys=True), game_id))
            self.add_event(game_id, by_user, None, "settings", changed, hub=True, anyone=True)
            return self.game(game_id), None

    def close(self, game_id, by_user):
        """A game closed from the hub's page: over, with nobody winning ({closed: true, by})."""
        with self.db.lock:
            game = self.game(game_id)
            if not game:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            self.add_event(game_id, by_user, None, "closed", {"by": by_user}, over={"closed": True, "by": by_user}, hub=True, anyone=True)
            return self.game(game_id), None

    def recent(self, user_id, limit=40, kinds=None):
        """What happened lately in the games a person can see (theirs, open rooms): newest first, each with its game's kind.
        `user_id` None: every game (a manager's view)."""
        where = "" if user_id is None else (
            "WHERE g.id IN (SELECT game_id FROM game_players WHERE user_id = ?) OR (g.open = 1 AND g.state != 'over')")
        args = [] if user_id is None else [user_id]
        rows = self.db.all("SELECT e.game_id, e.seq, e.user_id, e.kind, e.body, e.at, g.kind AS game_kind FROM game_events e "
                           "JOIN games g ON g.id = e.game_id %s ORDER BY e.at DESC, e.seq DESC LIMIT ?" % where, args + [limit])
        return [{"game": row["game_id"], "seq": row["seq"], "by": row["user_id"], "kind": row["kind"], "body": json.loads(row["body"]),
                 "at": row["at"], "game_kind": row["game_kind"]} for row in rows]

    def all_games(self, limit=100):
        """Every game that's on, and those that ended lately: a manager's view."""
        since = int(time.time()) - KEEP_OVER
        rows = self.db.all("SELECT id FROM games WHERE state != 'over' OR updated_at >= ? ORDER BY updated_at DESC LIMIT ?", (since, limit))
        return [self.game(row["id"]) for row in rows]

    def create(self, user_id, kind, players, setup, turn=None, open_=False, invite=None):
        """A new game. Returns (game, None) or (None, why). `invite`: the ids of people asked to it (it isn't open then)."""
        if not (isinstance(kind, str) and NAME.fullmatch(kind)):
            return None, "bad_kind"
        house = self.household()
        if kind in house["off"]:
            return None, "kind_off"
        if isinstance(setup, dict):
            # (the household's settings: Bingo's pace for new rooms, and a turn limit where the game sets none)
            if kind == "bingo" and house["bingo_every"] and setup.get("every"):
                setup = dict(setup, every=house["bingo_every"])
            if house["pace"] and "pace" not in setup and turn is not None:
                setup = dict(setup, pace=house["pace"])
        setup_text = packed(setup if setup is not None else {}, SETUP_LIMIT)
        if setup_text is None:
            return None, "bad_setup"
        seats = [user_id]
        for other in players if isinstance(players, list) else []:
            if isinstance(other, int) and not isinstance(other, bool) and other not in seats:
                seats.append(other)
        if isinstance(setup, dict) and "seats" in setup and self.seats(setup) != setup["seats"]:
            return None, "bad_setup"
        if len(seats) > self.seats(setup) or any(not self.db.user(seat) for seat in seats):
            return None, "bad_players"
        asked = []
        if invite is not None:
            if not isinstance(invite, list) or not invite:
                return None, "bad_players"
            for other in invite:
                if not (isinstance(other, int) and not isinstance(other, bool)) or other in seats or other in asked or not self.db.user(other):
                    return None, "bad_players"
                asked.append(other)
            if len(seats) + len(asked) > self.seats(setup):
                return None, "bad_players"
            open_ = False
        if turn is not None and turn not in seats:
            return None, "bad_turn"
        deck, why = self.deck_of(setup)
        if why:
            return None, why
        with self.db.lock:
            mine = self.db.one("SELECT COUNT(*) AS n FROM games JOIN game_players ON game_id = id WHERE user_id = ? AND state != 'over'", (user_id,))["n"]
            if mine >= MAX_OPEN_GAMES:
                return None, "too_many"
            now = int(time.time())
            cur = self.db.run("INSERT INTO games (kind, state, open, created_by, created_at, updated_at, seq, turn, setup) VALUES (?, 'playing', ?, ?, ?, ?, 0, ?, ?)",
                              (kind, 1 if open_ else 0, user_id, now, now, turn, setup_text))
            for seat, player in enumerate(seats):
                self.db.run("INSERT INTO game_players (game_id, user_id, seat) VALUES (?, ?, ?)", (cur.lastrowid, player, seat))
            self.db.run("INSERT INTO game_secrets (game_id, seed, deck) VALUES (?, ?, ?)",
                        (cur.lastrowid, secrets.randbelow(2 ** 31 - 1) + 1, json.dumps(deck) if deck is not None else None))
            for other in asked:
                self.db.run("INSERT INTO game_invites (game_id, user_id, invited_by, at) VALUES (?, ?, ?, ?)", (cur.lastrowid, other, user_id, now))
            return self.game(cur.lastrowid), None

    @staticmethod
    def deck_of(setup):
        """The deck a game's setup asks for, shuffled: (list or None, None) or (None, why).
        `deck: {size: n}` is the numbers 1..n; `deck: {items: [...]}` those items (numbers or short texts)."""
        spec = setup.get("deck") if isinstance(setup, dict) else None
        draw = setup.get("draw", "any") if isinstance(setup, dict) else "any"
        if draw not in DRAW_WHO:
            return None, "bad_setup"
        every = setup.get("every") if isinstance(setup, dict) else None
        if every is not None and not (isinstance(every, int) and not isinstance(every, bool) and EVERY[0] <= every <= EVERY[1] and spec is not None):
            return None, "bad_setup"
        if spec is None:
            return None, None
        if not isinstance(spec, dict):
            return None, "bad_setup"
        size, items = spec.get("size"), spec.get("items")
        if isinstance(size, int) and not isinstance(size, bool) and 1 <= size <= MAX_DECK and items is None:
            deck = list(range(1, size + 1))
        elif isinstance(items, list) and 1 <= len(items) <= MAX_DECK and size is None and all(
                (isinstance(i, int) and not isinstance(i, bool)) or (isinstance(i, str) and 0 < len(i) <= 24) for i in items):
            deck = list(items)
        else:
            return None, "bad_setup"
        secrets.SystemRandom().shuffle(deck)
        return deck, None

    def draw(self, game_id, user_id, count=1, after=None, private=False):
        """Take `count` items off a game's deck, as a `draw` event on its list
        (private: the others see only how many). Returns ((seq, items, left), None) or (None, why[, seq])."""
        if not (isinstance(count, int) and not isinstance(count, bool) and 1 <= count <= MAX_DECK):
            return None, "bad_request"
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["players"]:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            who = game["setup"].get("draw", "any")
            if (who == "creator" and user_id != game["by"]) or (who == "turn" and game["turn"] is not None and user_id != game["turn"]):
                return None, "not_yours"
            if game["setup"].get("every") and self.last_draw(game_id) is not None:
                return None, "auto"  # (the hub draws by itself now: nobody calls faster than the rest)
            if after is not None and after != game["seq"]:
                return None, "stale", game["seq"]
            secret = self.db.one("SELECT deck FROM game_secrets WHERE game_id = ?", (game_id,))
            deck = json.loads(secret["deck"]) if secret and secret["deck"] else None
            if deck is None:
                return None, "no_deck"
            if not deck:
                return None, "empty"
            return self.take(game, user_id, deck, count, private)

    def last_draw(self, game_id):
        row = self.db.one("SELECT MAX(at) AS at FROM game_events WHERE game_id = ? AND kind = 'draw'", (game_id,))
        return row["at"] if row else None

    def auto(self, game_id, now=None):
        """A game with `setup.every`: draw the next item if it's due. Returns the seconds until the next one is
        due (after drawing: a whole `every`), or None (no draws of its own: not begun, over, the deck empty)."""
        now = time.time() if now is None else now
        with self.db.lock:
            row = self.db.one("SELECT state, setup, created_by FROM games WHERE id = ?", (game_id,))
            if not row or row["state"] == "over":
                return None
            every = json.loads(row["setup"]).get("every")
            if not every:
                return None
            last = self.last_draw(game_id)
            if last is None:
                return None
            due = last + every - now
            if due > 0:
                return due
            secret = self.db.one("SELECT deck FROM game_secrets WHERE game_id = ?", (game_id,))
            deck = json.loads(secret["deck"]) if secret and secret["deck"] else []
            if not deck:
                return None
            game = self.game(game_id)
            got, _why = self.take(game, game["by"], deck, 1, False)
            return every if got and got[2] > 0 else None

    def take(self, game, user_id, deck, count, private):
        """(with the lock held) Draw from `deck` for a player; into their hand in a game with hands."""
        game_id = game["id"]
        items, rest = deck[:count], deck[count:]
        self.db.run("UPDATE game_secrets SET deck = ? WHERE game_id = ?", (json.dumps(rest), game_id))
        if game["setup"].get("hands") is True:
            self.set_hand(game_id, user_id, self.hand(game_id, user_id) + items)
        if private:
            seq, why = self.add_event(game_id, user_id, None, "draw", {"count": len(items), "left": len(rest)}, hub=True,
                                      private={"items": items})
        else:
            seq, why = self.add_event(game_id, user_id, None, "draw", {"items": items, "left": len(rest)}, hub=True)
        if seq is None:
            return None, why
        return (seq, items, len(rest)), None

    def may_see(self, game, user_id):
        return bool(game) and (user_id in game["players"] or game["open"] or user_id in game["invited"])

    def mine(self, user_id):
        """The games a person is in, and the open rooms anyone may join: those going on, and those that ended lately."""
        since = int(time.time()) - KEEP_OVER
        rows = self.db.all(
            "SELECT DISTINCT id FROM games LEFT JOIN game_players p ON p.game_id = id AND p.user_id = ? "
            "LEFT JOIN game_invites i ON i.game_id = id AND i.user_id = ? "
            "WHERE (p.user_id IS NOT NULL OR (open = 1 AND state != 'over') OR (i.user_id IS NOT NULL AND state != 'over')) "
            "AND (state != 'over' OR updated_at >= ?) ORDER BY updated_at DESC LIMIT 100",
            (user_id, user_id, since))
        out = []
        for row in rows:
            game = self.game(row["id"])
            del game["setup"]
            out.append(game)
        return out

    def join(self, game_id, user_id):
        with self.db.lock:
            game = self.game(game_id)
            asked = bool(game) and user_id in game["invited"]
            if not game or not (game["open"] or asked) or game["state"] == "over":
                return None, "not_found"
            if user_id not in game["players"]:
                # (an open game's seats may be taken by others; one asked to has a seat kept)
                if len(game["players"]) + (0 if asked else len(game["invited"])) >= game["seats"]:
                    return None, "full"
                self.db.run("DELETE FROM game_invites WHERE game_id = ? AND user_id = ?", (game_id, user_id))
                self.db.run("INSERT INTO game_players (game_id, user_id, seat) VALUES (?, ?, ?)", (game_id, user_id, len(game["players"])))
                self.add_event(game_id, user_id, None, "join", {}, hub=True)
            return self.game(game_id), None

    def decline(self, game_id, user_id):
        """Someone asked to a game says no: their invite goes, and the players see it (a `decline` event)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["invited"]:
                return None, "not_found"
            self.db.run("DELETE FROM game_invites WHERE game_id = ? AND user_id = ?", (game_id, user_id))
            # (the event is the maker's: someone who said no isn't a player)
            self.add_event(game_id, game["by"], None, "decline", {"who": user_id}, hub=True)
            return self.game(game_id), None

    def uninvite(self, game_id, user_id, who):
        """A game's maker takes an invite back."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or game["by"] != user_id:
                return None, "not_found"
            if who not in game["invited"]:
                return None, "not_found"
            self.db.run("DELETE FROM game_invites WHERE game_id = ? AND user_id = ?", (game_id, who))
            self.add_event(game_id, user_id, None, "uninvite", {"who": who}, hub=True)
            return self.game(game_id), None

    def add_event(self, game_id, user_id, after, kind, body, turn=None, over=None, set_turn=False, hub=False,
                  private=None, spend=None, secret=False, back=False, refill=0, drawn=None, anyone=False):
        """Put an event on a game's list. Returns (seq, None) or (None, why[, seq]).
        A device can't put the hub's own kinds (RESERVED) on a list: a ball "drawn" by a player isn't the hub's.
        In a game with hands: `spend` (items out of the player's hand; shown to everyone unless `secret`),
        `back` (those go back into the deck, shuffled), `refill` (then draw that many, privately; the items
        go into `drawn`, a list, and the draw is the event after this one)."""
        if not (isinstance(kind, str) and NAME.fullmatch(kind)) or (kind in RESERVED and not hub):
            return None, "bad_kind"
        if spend is not None and not self.good_items(spend):
            return None, "bad_request"
        if not (isinstance(refill, int) and not isinstance(refill, bool) and 0 <= refill <= MAX_REFILL) or (back and spend is None):
            return None, "bad_request"
        body_text = packed(body if body is not None else {}, BODY_LIMIT)
        result_text = packed(over, BODY_LIMIT) if over is not None else None
        if body_text is None or (over is not None and result_text is None):
            return None, "bad_body"
        with self.db.lock:
            game = self.game(game_id)
            # (`anyone`: the hub's own, for its page: a manager who isn't a player may change a room)
            if not game or (user_id not in game["players"] and not (hub and anyone)):
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            if game["seq"] >= MAX_EVENTS:
                return None, "full"
            if kind == "move":
                if game["turn"] is not None and game["turn"] != user_id:
                    return None, "not_your_turn"
                if after != game["seq"]:
                    return None, "stale"
            hands = game["setup"].get("hands") is True
            if (spend is not None or refill) and not hands:
                return None, "no_hands"
            if spend is not None:
                held = self.hand(game_id, user_id)
                for item in spend:
                    if item not in held:
                        return None, "not_in_hand"
                    held.remove(item)
            new_turn = game["turn"]
            if set_turn and (kind == "move" or (hub and kind == "skip")):
                if turn is not None and turn not in game["players"]:
                    return None, "bad_turn"
                new_turn = turn
            seq, now = game["seq"] + 1, int(time.time())
            self.db.run("INSERT INTO game_events (game_id, seq, user_id, kind, body, at) VALUES (?, ?, ?, ?, ?, ?)", (game_id, seq, user_id, kind, body_text, now))
            if spend is not None:
                self.set_hand(game_id, user_id, held)
                if secret:
                    private = dict(private or {}, spent=spend)
                if back:
                    secret_row = self.db.one("SELECT deck FROM game_secrets WHERE game_id = ?", (game_id,))
                    deck = (json.loads(secret_row["deck"]) if secret_row and secret_row["deck"] else []) + list(spend)
                    secrets.SystemRandom().shuffle(deck)
                    self.db.run("UPDATE game_secrets SET deck = ? WHERE game_id = ?", (json.dumps(deck), game_id))
            if (spend is not None and not secret) or private:
                self.db.run("INSERT INTO game_event_extra (game_id, seq, spent, private) VALUES (?, ?, ?, ?)",
                            (game_id, seq, json.dumps(spend) if spend is not None and not secret else None,
                             json.dumps(private) if private else None))
            self.db.run("UPDATE games SET seq = ?, turn = ?, updated_at = ?, state = ?, result = ? WHERE id = ?",
                        (seq, None if over is not None else new_turn, now, "over" if over is not None else "playing", result_text, game_id))
            if refill and over is None:
                secret_row = self.db.one("SELECT deck FROM game_secrets WHERE game_id = ?", (game_id,))
                deck = json.loads(secret_row["deck"]) if secret_row and secret_row["deck"] else []
                if deck:
                    got, _why = self.take(self.game(game_id), user_id, deck, refill, True)
                    if got and drawn is not None:
                        drawn.extend(got[1])
        with self.news:
            self.generation += 1
            self.news.notify_all()
        return seq, None

    def events(self, game_id, after=0, viewer=None):
        """The list after `after`. Items spent show to everyone; what's private shows only to its player (`mine`)."""
        rows = self.db.all("SELECT e.*, x.spent, x.private FROM game_events e LEFT JOIN game_event_extra x ON x.game_id = e.game_id AND x.seq = e.seq "
                           "WHERE e.game_id = ? AND e.seq > ? ORDER BY e.seq LIMIT 500", (game_id, after))
        out = []
        for row in rows:
            event = {"seq": row["seq"], "by": row["user_id"], "kind": row["kind"], "body": json.loads(row["body"]), "at": row["at"]}
            if row["spent"]:
                event["spent"] = json.loads(row["spent"])
            if row["private"] and viewer is not None and viewer == row["user_id"]:
                event["mine"] = json.loads(row["private"])
            out.append(event)
        return out

    def seq(self, game_id):
        row = self.db.one("SELECT seq FROM games WHERE id = ?", (game_id,))
        return row["seq"] if row else 0

    def wait(self, game_id, after, seconds):
        """Hold on until the game has an event past `after`, or `seconds` have gone."""
        deadline = time.monotonic() + max(0, min(seconds, MAX_WAIT))
        with self.news:
            if self.waiting >= MAX_WAITERS:
                return
            self.waiting += 1
        try:
            while True:
                with self.news:
                    seen = self.generation
                # (the database is never asked while `news` is held: add_event takes them the other way round)
                due = self.auto(game_id)
                if self.seq(game_id) > after:
                    break
                left = deadline - time.monotonic()
                if left <= 0:
                    break
                with self.news:
                    if self.generation == seen:
                        # (woken for the hub's own next draw, when that comes first)
                        self.news.wait(min(left, due + 0.05) if due is not None else left)
        finally:
            with self.news:
                self.waiting -= 1

    def summary(self, user_id):
        """What a check-in tells a device: unread messages, and games waiting for this person's move."""
        turn = self.db.one("SELECT COUNT(*) AS n FROM games WHERE turn = ? AND state = 'playing'", (user_id,))["n"]
        invites = self.db.one("SELECT COUNT(*) AS n FROM game_invites JOIN games ON games.id = game_id WHERE user_id = ? AND state != 'over'", (user_id,))["n"]
        return {"unread": self.unread(user_id), "your_turn": turn, "invites": invites}
