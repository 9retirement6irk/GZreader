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
  the game's news, so a room nobody has open waits. With `setup.ready` too
  (Bingo's Ready, the owner, 2026-12-21: "the players will all have a ready
  button instead of start calling, so once all players are ready the calling
  will start"), nobody draws the first: each player says they're ready (an
  event `ready`, once), and the hub draws the first itself once all of them
  are, there are two or more, and nobody asked is still to answer
  (`start_if_ready`, again after a decline or an invite taken back). A
  GZreader from before Ready asks to draw the first: that says it's ready
  (`auto`). The game's maker may change `every` while it's on (`settings`).
- hands (`setup.hands: true`), for a game where each player holds what they
  drew and the others mustn't see it (Word Tiles' racks): a draw can be
  private (`private: true`: the others see only how many), the hub keeps
  every player's hand, and an event can spend items from it (`spend`; the
  hub refuses what isn't held), put them back in the deck (`back`) and draw
  again (`draw: n`) in one go. A spend is shown to everyone unless it's
  `secret`. When the game is over the hub shows every hand (`hands`), so
  the devices can count what was left.

- keeps, for a game where each player hides something the others ask about
  one piece at a time (Battleship's fleet, Hangman's word): an event can
  carry `keep`, a small table of keys and values (KEEP_KEYS keys at most)
  that the hub keeps for its player, unseen by the others; once per player
  and game (`kept_already`). A move can look one key up in another
  player's (`probe: {of, key}`): the hub puts what it found (the value, or
  null) into the move's body as `found`, for everyone, and takes `found`
  out of any body that didn't ask, so no device can make one up. When the
  game is over the hub shows every keep (`kept`). What a key or a value
  means is the devices' business.
  A kept value can be a text nobody may read, only guess at (Five Letters
  with people: the word each chose for the other): it's kept as
  `{match: "TEXT"}`, and a move guesses at it with `probe: {of, key, match:
  "GUESS"}`. The hub puts `found` = a mark for each character of the guess:
  "g" (the same character in the same place), "y" (that character is
  elsewhere in the text: as many times as it's there and not marked
  already, from the left), "." (not in it); null when the two aren't the
  same length. A probe without `match` never reads such a value (`found`
  is null). A game says this hub can do it with `matches: true`.

- invites: a game can be made for people asked by name (`invite`: their
  ids). It isn't open to anyone else; each one asked sees it among their
  games (`invited`) and joins it (`join`) or says no (`decline`), and its
  maker can take an invite back (`uninvite`). Each is a hub event on the
  game's list (`join`, `decline`, `uninvite`), so the players see it.
- playing again: a game made `after` another (a player of that one asks)
  is tied to it as its `next` (table `game_next`; the latest made wins).
  Each player of the one before sees it in that game's news (`next`: the
  game after, when they may see it), and a finished game's news can be
  held until there is one (`follow`, with `wait`), so the others hear of a
  rematch at once while its table is still open. Someone asked to a `next`
  that's still on who asks for another one `after` the same game is told
  so (`next_taken`, with that game) instead: two who press Play again at
  once get one game.
- guests without a Kindle: a player asks a guest of theirs to a game by name
  (`add_guest`: the same guest as one handed a device, by the same name) and
  gets a link for them (`make_link`; kept here only as its SHA-256). The link
  is all the guest needs on the hub's guest page (gzhub/play.py): it opens the
  games that guest plays in or is asked to (`guest_games`), nothing else of
  the hub, and keeps them from being forgotten while they play.
- a code to join (`make_code`, `join_by_code`): six digits a player gives to
  people without a Kindle, typed with their own name on the hub's /join page,
  each then a new guest of that player with a link of their own, until the
  game's seats are taken. A browser that already holds a link of a guest of
  that player joins as that guest; a name alone is never let in as someone's
  existing guest (`name_taken`).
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

- challenges (kind `challenge`): the same puzzle for everyone asked (a
  crossword, a word search, a scramble, a maze, a sudoku, Mahjong, or one of
  the board's own games dealt from a seed: `setup.game`,
  and `setup.spec`, what each device needs to make it the same), played by
  each on their own. Each player puts one `result` event ({done, d: seconds,
  h: help taken}); a second is refused (`done_already`). The hub ends it
  (`settle`) once every player has one and nobody's still asked, or
  CHALLENGE_DAYS after it began, with a `settled` event and its ranking as
  the result ({winner, ranking: [{who, done, d, h, place}]}): finished
  first, then the time with CHALLENGE_HELP seconds added for each help.
- a leaderboard (`leaderboard`): from the totals the devices send (each
  game's count all told, this week's and this month's, its best time; days
  running), for everyone who hasn't said to leave them off it, and the
  challenges each has won.

Message texts and game events are kept readable in the database (the hub
has to hand them out) and never logged.
"""
import hashlib
import json
import re
import secrets
import threading
import time
import unicodedata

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
RESERVED = ("draw", "join", "decline", "uninvite", "skip", "lobby", "settings", "closed", "settled", "table", "start", "left")  # event kinds only the hub puts on a list
TABLE_KINDS = ("fivedice", "fourinarow", "categoryrush", "dotsandboxes", "checkers", "propertylane", "crazyeights", "gofish", "rummy", "sharedhive", "wordrace", "wordcoop", "sharedcross", "crossrace", "mahjongturns", "lastcard", "propertysets", "tripoly")  # the table games the hub referees (gzhub/tables.py: `setup.table`, the rules' number)
KINDS = ("bingo", "mancala", "wordtiles", "mosaic", "hangman", "battleship", "wordguess", "challenge") + TABLE_KINDS  # the games GZreader plays online (the household's settings turn each on or off)
EVERY = (3, 120)  # seconds between the hub's own draws (setup.every), at least and at most
GLANCE_LIMIT = 2048  # a game's glance, bytes of JSON
PACE_DAYS = (1, 14)  # setup.pace: days a turn may take, at least and at most
KEEP_KEYS = 128  # keys in what a player has the hub keep (Battleship: a key a square of a ship; Hangman: a letter)
KEEP_LIMIT = 2048  # ...and its size, bytes of JSON
KEEP_KEY = re.compile(r"[A-Za-z0-9_-]{1,16}")
MATCH_LIMIT = 32  # characters of a guess at a kept text (`probe.match`)


def waiting_in(glance_text):
    """The people a game without turns waits on, as its glance says (`wait`: a list of ids). [] when it says none."""
    try:
        wait = json.loads(glance_text).get("wait") if glance_text else None
    except (ValueError, AttributeError):
        return []
    return [p for p in wait if isinstance(p, int) and not isinstance(p, bool)] if isinstance(wait, list) else []


def match_marks(text, guess):
    """A guess at a kept text, marked a character at a time (as gzreader_wordguess.lua's G.marks): "g" in its place,
    "y" elsewhere in the text (once for each time it's there and not marked already), "." not in it."""
    out, left = [], {}
    for a, b in zip(text, guess):
        if a == b:
            out.append("g")
        else:
            out.append(".")
            left[a] = left.get(a, 0) + 1
    for i, b in enumerate(guess):
        if out[i] == "." and left.get(b, 0) > 0:
            out[i] = "y"
            left[b] -= 1
    return "".join(out)
MAX_REFILL = 20  # items an event may draw for its player (`draw: n`)
STAT_GAMES = 60
STAT_FIELDS = 16
CHALLENGE = "challenge"
CHALLENGE_GAMES = ("cross", "words", "scramble", "maze", "sudoku", "meowdoku", "mahjong", "wordguess", "groups", "hive", "square", "pattern", "triangles")
CHALLENGE_DAYS = 7  # a challenge ends this long after it began, with the results there are
CHALLENGE_HELP = 30  # seconds a help (a hint, a check) adds to a challenge's time
PERIODS = ("week", "month", "all")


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

    def hides(self, user_id):
        """Has this person said to be left off the leaderboard (their Kindle's setting, sent with their totals)?"""
        row = self.db.one("SELECT stats FROM game_stats WHERE user_id = ? AND game = 'all'", (user_id,))
        return bool(row and json.loads(row["stats"]).get("hide"))

    def person_stats(self, user_id, recent=8):
        """One person's games, for their page on the hub: what the hub itself saw (the games played with people here:
        `online` = {played, won, lost, drawn, going, kinds: {kind: {played, won, lost, drawn}}}, `versus` = against
        each other person [{id, played, won, lost}], most played first, `recent` = the last finished games), and what
        their Kindles sent (`sent` = {game: {played, wk, mo, best, …}}: every game finished, alone or not)."""
        online = {"played": 0, "won": 0, "lost": 0, "drawn": 0, "going": 0, "kinds": {}}
        versus, lately = {}, []
        rows = self.db.all("SELECT games.id AS gid, games.state AS state FROM game_players JOIN games ON games.id = game_players.game_id "
                           "WHERE game_players.user_id = ? ORDER BY games.updated_at DESC, games.id DESC", (user_id,))
        left = self.hidden(user_id)
        for row in rows:
            if row["state"] != "over":
                online["going"] += 0 if row["gid"] in left else 1  # (one they left isn't one they have going)
                continue
            game = self.game(row["gid"])
            others = [p for p in game["players"] if p != user_id]
            if not others or (isinstance(game["result"], dict) and game["result"].get("closed")):
                continue  # (a room nobody joined, or one closed on the hub: not a game played)
            if game["kind"] == "wordcoop":
                # Record a team finish without putting teammates in head-to-head standings.
                if (game["result"] or {}).get("solved") and len(lately) < recent:
                    lately.append(dict(game, how="solved"))
                continue
            won = self.winner_of(game)
            how = "won" if won == user_id else "lost" if won in others else "drawn"
            kind = online["kinds"].setdefault(game["kind"], {"played": 0, "won": 0, "lost": 0, "drawn": 0})
            for tally in (online, kind):
                tally["played"] += 1
                tally[how] += 1
            for other in others:
                against = versus.setdefault(other, {"id": other, "played": 0, "won": 0, "lost": 0})
                against["played"] += 1
                if how == "won":
                    against["won"] += 1
                elif won == other:
                    against["lost"] += 1
            if len(lately) < recent:
                lately.append(dict(game, how=how))
        sent = {row["game"]: json.loads(row["stats"]) for row in self.db.all("SELECT game, stats FROM game_stats WHERE user_id = ?", (user_id,))}
        return {"id": user_id, "online": online, "versus": sorted(versus.values(), key=lambda v: (-v["played"], v["id"])),
                "recent": lately, "sent": sent}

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
                "hands": self.hands(game_id) if row["state"] == "over" else None,
                # (keeps: this hub can keep and look up; who has one; every one, once the game is over.
                # matches: and keep a text that can only be guessed at)
                "keeps": True, "matches": True, "tables": True, "keepers": self.keepers(game_id),
                "kept": self.kept(game_id) if row["state"] == "over" else None}

    def keepers(self, game_id):
        return [row["user_id"] for row in self.db.all("SELECT user_id FROM game_keeps WHERE game_id = ? ORDER BY user_id", (game_id,))]

    def kept(self, game_id):
        """Every player's keep: {"<id>": {key: value}}."""
        return {str(row["user_id"]): json.loads(row["data"])
                for row in self.db.all("SELECT user_id, data FROM game_keeps WHERE game_id = ?", (game_id,))}

    def keep_of(self, game_id, user_id):
        row = self.db.one("SELECT data FROM game_keeps WHERE game_id = ? AND user_id = ?", (game_id, user_id))
        return json.loads(row["data"]) if row else None

    @staticmethod
    def good_keep(keep):
        return (isinstance(keep, dict) and 0 < len(keep) <= KEEP_KEYS
                and all(isinstance(k, str) and KEEP_KEY.fullmatch(k) for k in keep) and packed(keep, KEEP_LIMIT) is not None)

    @staticmethod
    def pace(setup):
        """The days a turn may take (setup.pace), or None."""
        days = setup.get("pace") if isinstance(setup, dict) else None
        if isinstance(days, int) and not isinstance(days, bool) and PACE_DAYS[0] <= days <= PACE_DAYS[1]:
            return days
        return None

    def is_late(self, row, now=None):
        """Has the turn of a game with a turn limit not moved for longer than it?"""
        setup = json.loads(row["setup"])
        days = self.pace(setup)
        # (a table the hub referees: its turn is the rules' to move, so a late one isn't skipped from outside them)
        if not days or row["state"] != "playing" or row["turn"] is None or setup.get("table"):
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

    def skip(self, game_id, user_id, to=None):
        """A late turn skipped by another player: the turn goes to the next seat after the late one's. Or to `to`,
        when whoever asks knows the game's rules and who is next still playing (play.skip_to): someone who gave up
        or left keeps their seat, and the next seat used to be theirs however long they'd been gone."""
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
            if to is not None and to in seats and to != late:
                nxt = to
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

    def may_close(self, game, user_id, manager=False):
        """May this person close the game? Whoever made it, or a manager of the hub; not once it's over. (The hub's
        Games page, a Kindle's Your games and a person's Play page all ask this.)"""
        return bool(game) and game["state"] != "over" and (bool(manager) or game["by"] == user_id)

    def close(self, game_id, by_user):
        """A game closed (from the hub's Games page, a Kindle's Your games or a person's Play page): over for everyone,
        with nobody winning ({closed: true, by}). Whoever calls this has asked may_close."""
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

    def create(self, user_id, kind, players, setup, turn=None, open_=False, invite=None, after=None, computer=None):
        """A new game. Returns (game, None) or (None, why). `invite`: the ids of people asked to it (it isn't open then).
        `after`: a game of the asker's that this one follows (playing again): it becomes that game's `next`, unless the
        asker is still asked to the `next` it has (`next_taken`: they answer that one)."""
        if not (isinstance(kind, str) and NAME.fullmatch(kind)):
            return None, "bad_kind"
        if after is not None:
            if not (isinstance(after, int) and not isinstance(after, bool)):
                return None, "bad_request"
            before = self.game(after)
            if not before or user_id not in before["players"]:
                return None, "not_found"
        house = self.household()
        if kind in house["off"]:
            return None, "kind_off"
        if isinstance(setup, dict):
            if "computer" in setup:
                return None, "bad_setup"
            if computer:
                setup = dict(setup, computer=computer)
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
        if not computer and any(self.db.one("SELECT 1 FROM guests WHERE user_id = ? AND host = user_id", (p,)) for p in seats + asked):
            return None, "bad_players"
        if turn is not None and turn not in seats:
            return None, "bad_turn"
        deck, why = self.deck_of(setup)
        if why:
            return None, why
        with self.db.lock:
            if after is not None:
                taken = self.next_of(after, user_id)
                if taken and taken["state"] != "over" and user_id in taken["invited"]:
                    return None, "next_taken"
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
            if after is not None:
                self.db.run("INSERT OR REPLACE INTO game_next (game_id, next_id, by_user, at) VALUES (?, ?, ?, ?)", (after, cur.lastrowid, user_id, now))
            made = self.game(cur.lastrowid)
        if after is not None:
            # (a table that follows the game before hears of this one at once: wait_next)
            with self.news:
                self.generation += 1
                self.news.notify_all()
        return made, None

    def next_of(self, game_id, viewer):
        """The game made after this one (playing again), as its players see it, if `viewer` may see it; else None."""
        row = self.db.one("SELECT next_id FROM game_next WHERE game_id = ?", (game_id,))
        game = self.game(row["next_id"]) if row else None
        if not game or not self.may_see(game, viewer):
            return None
        return {"id": game["id"], "kind": game["kind"], "by": game["by"], "players": game["players"], "invited": game["invited"],
                "state": game["state"]}

    def wait_next(self, game_id, viewer, seconds):
        """Hold on until there's a game after this one that `viewer` may see (next_of), or `seconds` have gone."""
        deadline = time.monotonic() + max(0, min(seconds, MAX_WAIT))
        with self.news:
            if self.waiting >= MAX_WAITERS:
                return
            self.waiting += 1
        try:
            while True:
                with self.news:
                    seen = self.generation
                # (the database is never asked while `news` is held: create takes them the other way round)
                if self.next_of(game_id, viewer) is not None:
                    break
                left = deadline - time.monotonic()
                if left <= 0:
                    break
                with self.news:
                    if self.generation == seen:
                        self.news.wait(left)
        finally:
            with self.news:
                self.waiting -= 1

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
        # (Ready, `ready: true`: only with the hub's own draws, which it starts)
        if isinstance(setup, dict) and "ready" in setup and not (setup["ready"] is True and every is not None):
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
            if game["setup"].get("ready") and game["setup"].get("every") and self.last_draw(game_id) is None:
                # (a GZreader from before Ready presses Start calling: that player is ready; the hub draws the first
                # once everyone is)
                self.add_event(game_id, user_id, None, "ready", {})
                return None, "auto"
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

    def start_if_ready(self, game_id):
        """(with the lock held) A game with `setup.ready` (Bingo's Ready): its first draw, by the hub, once every player
        has said they're ready (an event `ready`), there are two or more of them, and nobody asked is still to answer.
        Returns the draw ((seq, items, left)) or None."""
        game = self.game(game_id)
        if not game or game["state"] == "over" or not game["setup"].get("ready") or len(game["players"]) < 2 or game["invited"]:
            return None
        if self.last_draw(game_id) is not None:
            return None
        ready = {row["user_id"] for row in self.db.all("SELECT DISTINCT user_id FROM game_events WHERE game_id = ? AND kind = 'ready'", (game_id,))}
        if not set(game["players"]) <= ready:
            return None
        secret = self.db.one("SELECT deck FROM game_secrets WHERE game_id = ?", (game_id,))
        deck = json.loads(secret["deck"]) if secret and secret["deck"] else []
        if not deck:
            return None
        got, _why = self.take(game, game["by"], deck, 1, False)
        return got

    def start_anyway(self, game_id, user_id):
        """Bingo's Start anyway (the owner, 2026-12-21: "Yes start anyway for bingo"): whoever made a room with Ready
        starts the calling without waiting for everyone: for someone asked who hasn't answered, or someone in the
        room who hasn't pressed Ready. Two in the room at least. The hub says so on the list (`start` {anyway: true},
        by whoever started it), draws the first ball, and calls by itself from there as ever; whoever was asked can
        still come in. (game, None) or (None, why): not_found, over, no_ready, not_maker, started, too_few, empty."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["players"]:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            if not (game["setup"].get("ready") and game["setup"].get("every")):
                return None, "no_ready"
            if game["by"] != user_id:
                return None, "not_maker"
            if self.last_draw(game_id) is not None:
                return None, "started"
            if len(game["players"]) < 2:
                return None, "too_few"
            secret = self.db.one("SELECT deck FROM game_secrets WHERE game_id = ?", (game_id,))
            deck = json.loads(secret["deck"]) if secret and secret["deck"] else []
            if not deck:
                return None, "empty"
            self.add_event(game_id, user_id, None, "start", {"anyway": True}, hub=True)
            got, why = self.take(self.game(game_id), user_id, deck, 1, False)
            if not got:
                return None, why
            return self.game(game_id), None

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
        """The games a person is in, and the open rooms anyone may join: those going on, and those that ended lately;
        not the ones they left (`hide`).
        `code`: true on one they made a code for that still works (people without a Kindle can still join it)."""
        now = int(time.time())
        since = now - KEEP_OVER
        coded = {r["game_id"] for r in self.db.all("SELECT DISTINCT game_id FROM game_codes WHERE by_user = ? AND expires >= ?", (user_id, now))}
        rows = self.db.all(
            "SELECT DISTINCT id FROM games LEFT JOIN game_players p ON p.game_id = id AND p.user_id = ? "
            "LEFT JOIN game_invites i ON i.game_id = id AND i.user_id = ? "
            "WHERE (p.user_id IS NOT NULL OR (open = 1 AND state != 'over') OR (i.user_id IS NOT NULL AND state != 'over')) "
            "AND (state != 'over' OR updated_at >= ?) "
            # (Leave game: one they left that goes on without them is off their lists, over or not)
            "AND NOT EXISTS (SELECT 1 FROM game_left l WHERE l.game_id = id AND l.user_id = ?) "
            "ORDER BY updated_at DESC LIMIT 100",
            (user_id, user_id, since, user_id))
        out = []
        for row in rows:
            game = self.game(row["id"])
            if game["kind"] == CHALLENGE:
                game = self.settle(game["id"]) or game
                setup = game["setup"]
                game["challenge"] = {"game": setup.get("game"), "title": clean_text(setup.get("title"), 80),
                                     "results": sorted(self.results_of(game["id"]))}
            del game["setup"]
            if game["id"] in coded and game["state"] != "over" and len(game["players"]) + len(game["invited"]) < game["seats"]:
                game["code"] = True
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

    def unseat(self, game_id, user_id, turn=None, set_turn=False):
        """Someone leaves a game that goes on without them and needs no place kept for them (Leave game: the owner,
        2026-12-21, "any player should be able to close a game their in, it should say leave game"): a Bingo room, a
        table that hasn't been dealt, one guesser of several. They're a player no more: their seat is free again, the
        game is off their lists, and the others see it (a hub event `left` {who}, theirs; `turn` with `set_turn`:
        whose go it is now, when it was theirs).
        A game's maker is always one of its players (the hub's own events are put on the list in their name: a ball
        called, a table dealt), so when the maker leaves, the game passes to the first player left who isn't a guest
        with a link (to the first left, when all are): `by` in the event, and the game's `by` from then on. Theirs to
        start early, set the pace of, or close.
        The last one out closes the game. Whoever calls this knows the game's rules let it go on (play.leave).
        (game, None) or (None, why)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["players"]:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            rest = [p for p in game["players"] if p != user_id]
            if not rest:
                return self.close(game_id, user_id)
            if set_turn and turn is not None and turn not in rest:
                return None, "bad_turn"
            body = {"who": user_id}
            heir = None
            if game["by"] == user_id:
                heir = next((p for p in rest if not self.db.is_guest(p)), rest[0])
                body["by"] = heir
            seq, why = self.add_event(game_id, user_id, None, "left", body, turn=turn, set_turn=set_turn, hub=True)[:2]
            if seq is None:
                return None, why
            seat = self.db.one("SELECT seat FROM game_players WHERE game_id = ? AND user_id = ?", (game_id, user_id))["seat"]
            self.db.run("DELETE FROM game_players WHERE game_id = ? AND user_id = ?", (game_id, user_id))
            # (the seats stay 0, 1, 2…: the next to join takes the last)
            self.db.run("UPDATE game_players SET seat = seat - 1 WHERE game_id = ? AND seat > ?", (game_id, seat))
            # (what the hub held for them in this game goes with them: coming back, they start afresh)
            self.db.run("DELETE FROM game_hands WHERE game_id = ? AND user_id = ?", (game_id, user_id))
            self.db.run("DELETE FROM game_keeps WHERE game_id = ? AND user_id = ?", (game_id, user_id))
            if heir is not None:
                self.db.run("UPDATE games SET created_by = ? WHERE id = ?", (heir, game_id))
            if game["turn"] == user_id and not set_turn:
                self.db.run("UPDATE games SET turn = NULL WHERE id = ?", (game_id,))  # (never the go of someone who's gone)
            if game["setup"].get("ready"):
                self.start_if_ready(game_id)  # (the one it waited on has gone: everyone left may be ready)
            after = self.game(game_id)
        with self.news:
            self.generation += 1
            self.news.notify_all()
        return after, None

    def hide(self, game_id, user_id):
        """Leave game, in a game that keeps a place for whoever left (they gave up, and it goes on without them): it
        comes off their lists (`mine`), and that's all: they're still one of its players, out of the game."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["players"]:
                return False
            self.db.run("INSERT OR IGNORE INTO game_left (game_id, user_id, at) VALUES (?, ?, ?)", (game_id, user_id, int(time.time())))
        with self.news:
            self.generation += 1
            self.news.notify_all()
        return True

    def hidden(self, user_id):
        """The games off this person's lists (they left them: `hide`)."""
        return {row["game_id"] for row in self.db.all("SELECT game_id FROM game_left WHERE user_id = ?", (user_id,))}

    def decline(self, game_id, user_id):
        """Someone asked to a game says no: their invite goes, and the players see it (a `decline` event)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or user_id not in game["invited"]:
                return None, "not_found"
            self.db.run("DELETE FROM game_invites WHERE game_id = ? AND user_id = ?", (game_id, user_id))
            # (the event is the maker's: someone who said no isn't a player)
            self.add_event(game_id, game["by"], None, "decline", {"who": user_id}, hub=True)
            return self.settle(game_id), None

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
            return self.settle(game_id), None

    def add_event(self, game_id, user_id, after, kind, body, turn=None, over=None, set_turn=False, hub=False,
                  private=None, spend=None, secret=False, back=False, refill=0, drawn=None, anyone=False,
                  keep=None, probe=None):
        """Put an event on a game's list. Returns (seq, None) or (None, why[, seq]).
        A device can't put the hub's own kinds (RESERVED) on a list: a ball "drawn" by a player isn't the hub's.
        In a game with hands: `spend` (items out of the player's hand; shown to everyone unless `secret`),
        `back` (those go back into the deck, shuffled), `refill` (then draw that many, privately; the items
        go into `drawn`, a list, and the draw is the event after this one).
        `keep`: a table the hub keeps for this player, unseen by the others (once). `probe` {of, key}, on a move:
        what `of`'s keep has under `key` goes into the body as `found`; a body's own `found` is never taken."""
        if not (isinstance(kind, str) and NAME.fullmatch(kind)) or (kind in RESERVED and not hub):
            return None, "bad_kind"
        if spend is not None and not self.good_items(spend):
            return None, "bad_request"
        if not (isinstance(refill, int) and not isinstance(refill, bool) and 0 <= refill <= MAX_REFILL) or (back and spend is None):
            return None, "bad_request"
        if keep is not None and not self.good_keep(keep):
            return None, "bad_request"
        if probe is not None and not (kind == "move" and isinstance(body, dict) and isinstance(probe, dict)
                                      and isinstance(probe.get("of"), int) and not isinstance(probe.get("of"), bool)
                                      and isinstance(probe.get("key"), str) and KEEP_KEY.fullmatch(probe["key"])
                                      and ("match" not in probe or (isinstance(probe["match"], str) and 0 < len(probe["match"]) <= MATCH_LIMIT))):
            return None, "bad_request"
        if isinstance(body, dict) and "found" in body:
            body = {k: v for k, v in body.items() if k != "found"}  # (only the hub says what was found)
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
            if game["kind"] == CHALLENGE and kind == "result" and self.db.one(
                    "SELECT 1 FROM game_events WHERE game_id = ? AND user_id = ? AND kind = 'result'", (game_id, user_id)):
                return None, "done_already"
            if kind == "move":
                if game["turn"] is not None and game["turn"] != user_id:
                    return None, "not_your_turn"
                if after != game["seq"]:
                    return None, "stale"
            if keep is not None and self.keep_of(game_id, user_id) is not None:
                return None, "kept_already"
            if kind == "ready" and (self.last_draw(game_id) is not None or self.db.one(
                    "SELECT 1 FROM game_events WHERE game_id = ? AND user_id = ? AND kind = 'ready'", (game_id, user_id))):
                return game["seq"], None  # (once each, and only before the first draw: nothing to add)
            if probe is not None:
                theirs = self.keep_of(game_id, probe["of"]) if probe["of"] in game["players"] and probe["of"] != user_id else None
                if theirs is None:
                    return None, "no_keep"
                value = theirs.get(probe["key"])
                # (a text kept to be guessed at is never read: only marked against a guess of its length)
                hidden = isinstance(value, dict) and isinstance(value.get("match"), str)
                if "match" in probe:
                    found = match_marks(value["match"], probe["match"]) if hidden and len(value["match"]) == len(probe["match"]) else None
                else:
                    found = None if hidden else value
                body_text = packed(dict(body, found=found), BODY_LIMIT)
                if body_text is None:
                    return None, "bad_body"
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
            if set_turn and (kind == "move" or (hub and kind in ("skip", "table", "left"))):
                if turn is not None and turn not in game["players"]:
                    return None, "bad_turn"
                new_turn = turn
            seq, now = game["seq"] + 1, int(time.time())
            self.db.run("INSERT INTO game_events (game_id, seq, user_id, kind, body, at) VALUES (?, ?, ?, ?, ?, ?)", (game_id, seq, user_id, kind, body_text, now))
            if keep is not None:
                self.db.run("INSERT INTO game_keeps (game_id, user_id, data) VALUES (?, ?, ?)", (game_id, user_id, json.dumps(keep)))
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
            if over is None and kind in ("ready", "decline", "uninvite") and game["setup"].get("ready"):
                self.start_if_ready(game_id)  # (everyone ready, and nobody asked still to answer: the first ball)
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

    # ------------------------------------------------------------ guests without a Kindle
    GUEST_NAME = 30  # characters of a guest's name

    def add_guest(self, game_id, by_user, name=None, who=None):
        """A guest without a Kindle asked to a game by one of its players, for a link of their own (`make_link`): a
        guest of theirs called `name` (made the first time, as gzhub/db.py's guest_for), or `who`, a guest already
        playing in it or asked to it. Returns (guest id, None) or (None, why)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or game["kind"] == CHALLENGE or by_user not in game["players"]:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            if self.db.is_guest(by_user):
                return None, "not_yours"  # (a guest doesn't ask guests of their own)
            if game["setup"].get("computer"):
                return None, "not_found"
            if who is not None:
                if not (isinstance(who, int) and not isinstance(who, bool)) or not self.db.is_guest(who) \
                        or not (who in game["players"] or who in game["invited"]):
                    return None, "not_found"
                return who, None
            name = clean_text(name, self.GUEST_NAME)
            if not name:
                return None, "bad_request"
            guest = self.db.guest_for(by_user, name)
            if guest is None:
                return None, "too_many_guests"
            if guest in game["players"] or guest in game["invited"]:
                return guest, None
            if len(game["players"]) + len(game["invited"]) >= game["seats"]:
                return None, "full"
            self.db.run("INSERT INTO game_invites (game_id, user_id, invited_by, at) VALUES (?, ?, ?, ?)", (game_id, guest, by_user, int(time.time())))
            return guest, None

    def make_link(self, guest_id, game_id, by_user):
        """A new link for a guest (a guest may have several: each opens their games). Returns what the link holds; only
        its SHA-256 is kept."""
        token = secrets.token_urlsafe(24)
        self.db.run("INSERT INTO guest_links (token_hash, guest_id, game_id, by_user, created_at) VALUES (?, ?, ?, ?, ?)",
                    (hashlib.sha256(token.encode()).hexdigest(), guest_id, game_id, by_user, int(time.time())))
        return token

    def link_of(self, token):
        """The link a guest's page holds: {id, guest_id, game_id, by_user, first (never used before)}, or None. Using it
        keeps its guest from being forgotten."""
        if not (isinstance(token, str) and 20 <= len(token) <= 64 and re.fullmatch(r"[A-Za-z0-9_-]+", token)):
            return None
        row = self.db.one("SELECT * FROM guest_links WHERE token_hash = ?", (hashlib.sha256(token.encode()).hexdigest(),))
        if not row or not self.db.is_guest(row["guest_id"]):
            return None
        now = int(time.time())
        self.db.run("UPDATE guest_links SET used_at = ? WHERE id = ?", (now, row["id"]))
        self.db.run("UPDATE guests SET last_used = ? WHERE user_id = ?", (now, row["guest_id"]))
        return {"id": row["id"], "guest_id": row["guest_id"], "game_id": row["game_id"], "by_user": row["by_user"], "first": not row["used_at"]}

    def guest_games(self, guest_id):
        """The games a guest plays in, or is asked to and hasn't answered: those going on and those that ended lately,
        newest first (a guest's page shows these and nothing else)."""
        since = int(time.time()) - KEEP_OVER
        rows = self.db.all(
            "SELECT DISTINCT id FROM games LEFT JOIN game_players p ON p.game_id = id AND p.user_id = ? "
            "LEFT JOIN game_invites i ON i.game_id = id AND i.user_id = ? "
            "WHERE (p.user_id IS NOT NULL OR (i.user_id IS NOT NULL AND state != 'over')) AND kind != ? "
            "AND (state != 'over' OR updated_at >= ?) "
            "AND NOT EXISTS (SELECT 1 FROM game_left l WHERE l.game_id = id AND l.user_id = ?) "  # (not one they left)
            "ORDER BY updated_at DESC, id DESC LIMIT 20",
            (guest_id, guest_id, CHALLENGE, since, guest_id))
        return [self.game(row["id"]) for row in rows]

    # ------------------------------------------------------------ a code to join a game (people without a Kindle)
    CODE_HOURS = 24  # how long a code works (while its game has a seat free)
    KNOWN_LINKS = 8  # guest links a browser may offer at once (the /join page keeps the ones it was given)

    @staticmethod
    def clean_game_code(text):
        """A typed code: its six digits (spaces, dashes and other forms of the digits are fine), or None."""
        if not isinstance(text, str) or len(text) > 40:
            return None
        digits = "".join(ch for ch in unicodedata.normalize("NFKC", text) if ch in "0123456789")
        return digits if len(digits) == 6 else None

    @staticmethod
    def code_hash(code):
        return hashlib.sha256(("game code " + code).encode()).hexdigest()

    def make_code(self, game_id, by_user):
        """A code for people without a Kindle to join game `game_id` with, on the hub's /join page: six digits, kept
        only as a SHA-256, that work for CODE_HOURS while the game has a seat free (a game may have several). Made by
        one of its players, not a guest. Returns ({code, expires, left}, None) or (None, why)."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or game["kind"] == CHALLENGE or by_user not in game["players"]:
                return None, "not_found"
            if game["state"] == "over":
                return None, "over"
            if self.db.is_guest(by_user):
                return None, "not_yours"  # (a guest doesn't ask guests of their own)
            left = game["seats"] - len(game["players"]) - len(game["invited"])
            if left <= 0:
                return None, "full"
            now = int(time.time())
            self.db.run("DELETE FROM game_codes WHERE expires < ?", (now,))
            for _try in range(50):
                code = "%06d" % secrets.randbelow(10 ** 6)
                if not self.db.one("SELECT 1 FROM game_codes WHERE code_hash = ?", (self.code_hash(code),)):
                    expires = now + self.CODE_HOURS * 3600
                    self.db.run("INSERT INTO game_codes (code_hash, game_id, by_user, created_at, expires) VALUES (?, ?, ?, ?, ?)",
                                (self.code_hash(code), game_id, by_user, now, expires))
                    return {"code": code, "expires": expires, "left": left}, None
            return None, "busy"

    def join_by_code(self, code, name=None, known=(), kinds=None):
        """Someone without a Kindle joins a game with its code (the hub's /join page), as a guest of whoever made the
        code: the guest of theirs this browser already is (a link in `known`, the ones the browser keeps), or else a
        new one called `name`. A name alone never makes someone an existing guest: that guest's link does.
        Returns ({game, host, guest, token}, None), where `token` is the guest's link (a new one for a new guest); or
        ({game, host}, "need_name") when a name is wanted; or (None, why): bad_code (also for a game whose kind isn't
        in `kinds`, when given), over, full, name_taken, too_many_guests, bad_request."""
        code = self.clean_game_code(code)
        if not code:
            return None, "bad_code"
        now = int(time.time())
        with self.db.lock:
            row = self.db.one("SELECT * FROM game_codes WHERE code_hash = ? AND expires >= ?", (self.code_hash(code), now))
            game = self.game(row["game_id"]) if row else None
            if not game or (kinds is not None and game["kind"] not in kinds):
                return None, "bad_code"
            host = row["by_user"]
            info = {"game": game, "host": host}
            guest = token = None
            for secret in list(known if isinstance(known, (list, tuple)) else ())[:self.KNOWN_LINKS]:
                link = self.link_of(secret) if isinstance(secret, str) else None
                if link and self.db.one("SELECT 1 FROM guests WHERE user_id = ? AND host = ?", (link["guest_id"], host)):
                    guest, token = link["guest_id"], secret
                    break
            if guest is not None and guest in game["players"]:
                return dict(info, guest=guest, token=token), None
            if game["state"] == "over":
                return None, "over"
            asked = guest is not None and guest in game["invited"]
            if not asked and len(game["players"]) + len(game["invited"]) >= game["seats"]:
                return None, "full"
            if guest is None:
                if name is None:
                    return info, "need_name"
                name = clean_text(name, self.GUEST_NAME)
                if not name:
                    return None, "bad_request"
                if self.db.one("SELECT 1 FROM guests WHERE host = ? AND name = ? COLLATE NOCASE AND last_used >= ?",
                               (host, name, now - self.db.GUEST_DAYS * 86400)):
                    return None, "name_taken"
                guest = self.db.guest_for(host, name)
                if guest is None:
                    return None, "too_many_guests"
                token = self.make_link(guest, game["id"], host)
            if not asked:
                self.db.run("INSERT INTO game_invites (game_id, user_id, invited_by, at) VALUES (?, ?, ?, ?)", (game["id"], guest, host, now))
            game, why = self.join(game["id"], guest)
            if why:
                return None, why
            return dict(info, game=game, guest=guest, token=token), None

    # ------------------------------------------------------------ challenges
    def results_of(self, game_id):
        """A challenge's results: {person: the body of their `result`}."""
        out = {}
        for row in self.db.all("SELECT user_id, body FROM game_events WHERE game_id = ? AND kind = 'result' ORDER BY seq", (game_id,)):
            out.setdefault(row["user_id"], json.loads(row["body"]))
        return out

    @staticmethod
    def ranking(results):
        """The results best first: [{who, done, d, h, place}]. Finished before not; then the time, with
        CHALLENGE_HELP seconds for each help; the same time and help, the same place."""
        rows = []
        for who, r in results.items():
            r = r if isinstance(r, dict) else {}
            def count(v):
                return v if isinstance(v, int) and not isinstance(v, bool) and 0 <= v < 10 ** 7 else None
            done = r.get("done") is True
            d, h = count(r.get("d")), count(r.get("h")) or 0
            rows.append({"who": who, "done": done, "d": d, "h": h,
                         "score": (d if d is not None else 10 ** 7) + CHALLENGE_HELP * h if done else 10 ** 9})
        rows.sort(key=lambda r: (r["score"], r["who"]))
        last = None
        for i, r in enumerate(rows):
            if r["score"] != last:
                place, last = i + 1, r["score"]
            r["place"] = place
            del r["score"]
        return rows

    def settle(self, game_id, now=None):
        """End a challenge that's done: every player with a result and nobody still asked, or CHALLENGE_DAYS
        gone. Its result: {winner (the first, when they finished alone in first place and someone else
        played; else 0), ranking}. Returns the game (as it is now), or None."""
        with self.db.lock:
            game = self.game(game_id)
            if not game or game["kind"] != CHALLENGE or game["state"] == "over":
                return game
            results = self.results_of(game_id)
            everyone = all(p in results for p in game["players"]) and not game["invited"]
            expired = (now or time.time()) - game["created"] >= CHALLENGE_DAYS * 86400
            if not (everyone or expired):
                return game
            rank = self.ranking(results)
            alone = rank and rank[0]["done"] and (len(rank) < 2 or rank[1]["place"] != 1)
            winner = rank[0]["who"] if alone and len(game["players"]) > 1 else 0
            self.db.run("DELETE FROM game_invites WHERE game_id = ?", (game_id,))
            self.add_event(game_id, game["by"], None, "settled", {"expired": not everyone}, hub=True,
                           over={"winner": winner, "ranking": rank})
            return self.game(game_id)

    # ------------------------------------------------------------ the leaderboard
    @staticmethod
    def week_of(t):
        """The Monday a time's week began on, as YYYY-MM-DD (the hub's own clock)."""
        lt = time.localtime(t)
        return time.strftime("%Y-%m-%d", time.localtime(t - lt.tm_wday * 86400))

    def leaderboard(self, period="week", now=None):
        """Who's finished the most, for `period` (week, month, all): {period, week, month, people: [{id, name}],
        total: [{id, n}], games: {game: [{id, n, best}]}, running: [{id, n, best}], challenges: [{id, n}]},
        each list most first. The counts are the devices' (Board's history and counts): this week's and this
        month's count only while the device said which week or month they're of."""
        if period not in PERIODS:
            period = "week"
        now = now or time.time()
        week, month = self.week_of(now), time.strftime("%Y-%m", time.localtime(now))
        stats = {}
        for row in self.db.all("SELECT user_id, game, stats FROM game_stats"):
            stats.setdefault(row["user_id"], {})[row["game"]] = json.loads(row["stats"])
        names = {row["id"]: row["display_name"] or row["username"] for row in self.db.all("SELECT id, username, display_name FROM users")}
        hidden = {uid for uid, games in stats.items() if isinstance(games.get("all"), dict) and games["all"].get("hide")}

        def count(fields):
            if not isinstance(fields, dict):
                return 0
            if period == "week":
                n = fields.get("wk") if fields.get("week") == week else 0
            elif period == "month":
                n = fields.get("mo") if fields.get("month") == month else 0
            else:
                n = fields.get("played")
            return n if isinstance(n, (int, float)) and not isinstance(n, bool) and n > 0 else 0

        out = {"period": period, "week": week, "month": month, "total": [], "games": {}, "running": [], "challenges": []}
        people = set()
        for uid, games in stats.items():
            if uid in hidden or uid not in names:
                continue
            total = count(games.get("all"))
            if total:
                out["total"].append({"id": uid, "n": total})
                people.add(uid)
            for game, fields in games.items():
                if game == "all":
                    continue
                n = count(fields)
                if n:
                    best = fields.get("best") if isinstance(fields.get("best"), int) and not isinstance(fields.get("best"), bool) else None
                    out["games"].setdefault(game, []).append({"id": uid, "n": n, "best": best})
                    people.add(uid)
            run = games.get("all", {}).get("run") if isinstance(games.get("all"), dict) else None
            if isinstance(run, int) and not isinstance(run, bool) and run > 0:
                best_run = games["all"].get("best_run")
                out["running"].append({"id": uid, "n": run, "best": best_run if isinstance(best_run, int) and not isinstance(best_run, bool) else None})
                people.add(uid)
        since = {"week": now - 7 * 86400 - 86400, "month": now - 31 * 86400, "all": 0}[period]
        wins = {}
        for row in self.db.all("SELECT id, result, updated_at FROM games WHERE kind = ? AND state = 'over' AND updated_at >= ?", (CHALLENGE, since)):
            if period == "week" and self.week_of(row["updated_at"]) != week:
                continue
            if period == "month" and time.strftime("%Y-%m", time.localtime(row["updated_at"])) != month:
                continue
            result = json.loads(row["result"]) if row["result"] else {}
            who = result.get("winner") if isinstance(result, dict) else None
            if isinstance(who, int) and not isinstance(who, bool) and who and who in names and who not in hidden:
                wins[who] = wins.get(who, 0) + 1
        out["challenges"] = [{"id": uid, "n": n} for uid, n in wins.items()]
        people |= set(wins)
        for key in ("total", "running", "challenges"):
            out[key].sort(key=lambda r: (-r["n"], names.get(r["id"], "").lower()))
        for rows in out["games"].values():
            rows.sort(key=lambda r: (-r["n"], r["best"] if r["best"] is not None else 10 ** 9, names.get(r["id"], "").lower()))
        out["people"] = [{"id": uid, "name": names[uid]} for uid in sorted(people, key=lambda u: names[u].lower())]
        return out

    def invite_ids(self, user_id):
        """Pending incoming invites, independent of the room list's sort order and 100-game limit."""
        rows = self.db.all("SELECT game_id FROM game_invites JOIN games ON games.id = game_id "
                           "WHERE user_id = ? AND state != 'over' ORDER BY game_id", (user_id,))
        return [row["game_id"] for row in rows]

    def summary(self, user_id):
        """What a check-in tells a device: unread messages, and games waiting for this person's move."""
        turn = self.db.one("SELECT COUNT(*) AS n FROM games WHERE turn = ? AND state = 'playing'", (user_id,))["n"]
        # (a game without turns says who it waits on in its glance, `wait`: Five Letters with two)
        for row in self.db.all("SELECT gl.body FROM game_glance gl JOIN games ON games.id = gl.game_id "
                               "JOIN game_players p ON p.game_id = games.id AND p.user_id = ? WHERE games.state = 'playing' AND games.turn IS NULL", (user_id,)):
            turn += 1 if user_id in waiting_in(row["body"]) else 0
        ids = self.invite_ids(user_id)
        return {"unread": self.unread(user_id), "your_turn": turn, "invites": len(ids), "invite_ids": ids}
