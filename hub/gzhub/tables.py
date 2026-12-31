"""Table games the hub referees (the owner, 2026-12-21: "build all of those", a dice game, card games, Four in a
Row and the rest; and "make sure all new games and modes are playable on the web ui").

The games before these keep their rules on the devices: every Kindle and the hub's page play each move again from
the game's list of events (games.py). These don't. Their rules are here, once, a module a game (tables_<game>.py),
and the hub keeps the table itself (the dice, the deck, every hand) in `table_states`, unseen. A Kindle or a page
asks for the table as its player sees it (`view`: what to draw, and what that player may do now) and says what the
player did (`act`). The hub checks it against the rules, rolls and deals itself (no device decides the luck or sees
another's cards), and puts a `table` event on the game's list, so everyone at the table hears of it at once, as
with any game on the hub. The game is still games.py's: its players, invites, turn, result, lists, Play again and
Close are what they are for every game.

What a view says to draw is the same for every game, so one screen on a Kindle (gzreader_tablescreen.lua) and one
function on the page (static/play.js's tableBoard) draw them all:

    {v (the layout its areas need), kind, title, rev, state: "lobby"|"playing"|"over", status, note (the newest line of
     what happened that is news), said: [the lines kept, oldest first], log: true (a game with much between a
     player's turns: the device offers `said` as a list to read), me (seat or None), my_turn,
     seats: [{name, me, turn, text, out, tone (0 the dark pieces, 1 the light, in a game with pieces)}], areas: [...],
     buttons: [{id, label, main, pick, ask (a question to put first, for a press that can't be taken back: the
     device sends it only when the player says yes)}], rules, winner (once it's over: the seat that won, or None)}

    an area is one of
      {type: "dice", id, dice: [{v (0: not rolled), held}], pick: true (the player may tap dice to keep)}
      {type: "sheet", cols: [{t, me, turn}], rows: [{t, bold, rule, cells: [{t, act, maybe}]}]}
      {type: "text", t}
      {type: "hand", cols (optional maximum), cards: [{t, suit, selected, act (if playable)}]} (private, layout 7)
      {type: "hand", mat: true, cards: [{t, chips}]} (Tripoly's five public rank pots)
      {type: "letters", cols, rows, cells (row-major string), marked (zero-based indices), act (takes two endpoints)} (layout 8)
      {type: "crossgrid", cols, rows, cells (# blocked, . empty), marked (current clue), act (takes one square)} (layout 9)
      {type: "tiles", cols, rows, tiles (id, x, y, z, s, n, free), act (takes two free tile ids)} (layout 10)
      {type: "grid", id, look: "holes" (a frame discs drop into), cols, rows, cells: [rows from the top, each a
       list of {p: 0|1 (a piece, by its tone), m: "last"|"win"|"drop" (the last one played; one of a winning line;
       where a disc would land), act}], col_acts: [an act a column, or None] (a tap anywhere in the column), mine
       (the viewer's tone)}                                                                            (layout 2)

      {type: "form", id, local_only (keep typing on this device until submitted), key (a name for what's being filled in: a device drops what it kept of another), head (a
       big letter or word over it), left (seconds the round has left, when it's timed), rows: [{t (what's asked),
       v (what the player has put), act, press: true (a tap does the act: a choice that goes round its values) or
       max (a text the player types, at most so long, sent as the act's `pick`)}]}. A button that names the form
       (`pick`: its id) is sent with everything on it: a list, a text a row.                           (layout 3)
      {type: "answers", head, rows: [{t (what was asked), cells: [{name, me, t (what they put), pts, why ("same",
       "letter", "struck": why it scores nothing), act (the viewer may object, or take that back), on (the viewer
       objects), n (how many object)}]}]}                                                             (layout 3)

      {type: "dots", id, cols, rows (boxes across and down: one more dot each way), h: [rows + 1 lists of cols],
       v: [rows lists of cols + 1] (the lines across, from the top, and the lines down, from the left: each {} not
       drawn, {on: true} drawn, {on: true, m: "last"} the last one drawn, {act} one the viewer may draw now), boxes:
       [rows lists of cols: {} or {s: the seat that took it, m: "new" (taken by the last line)}], marks: [what to
       write in a seat's boxes: a letter or two], mine (the viewer's seat)}                              (layout 4)

      {type: "board", id, cols, rows, shade (1: the squares whose row + column is odd are the dark ones), cells:
       [rows from the top, each a list of {p: 0|1 (a piece, by its tone), k: true (a king), m: "last" (the piece
       that just moved) | "from" (the square it left) | "gone" (the square of a piece just taken), to: [{r, c, act,
       x: true (it takes a piece)}] (a piece the viewer may move now, and where to: the squares as this viewer
       sees them)}], mine (the viewer's tone)}. A piece is pressed, then one of its squares: the device keeps
       which piece is picked.                                                                           (layout 5)

      {type: "track", id, spaces: [40, round a square: the first is the corner at the foot on the right, then
       clockwise along the foot, up the left, along the top and down the right, every tenth a corner; each {k
       ("start", "jail", "rest", "gotojail", "street", "station", "works", "luck", "fund", "tax"), t (its name),
       lines: [what's on its card], g (a street's set, from 0), p (what it costs), pay (what a tax takes), o (the
       seat that owns it), h (its houses; 5 a hotel), m: true (mortgaged), st (how it stands, a line), acts:
       [{id, label}] (what the viewer may do with it now), w: [the seats standing on it]}], players: [{cash, at,
       jail: true, gone: "bankrupt"|"gave up"}], marks: [a letter or two a seat], mine (the viewer's seat), money
       (its sign), turn, dice: [two, or None], focus (the space to show: where the last move ended), last: [from,
       to], card: {t (its deck), x (what it says)} (the card just turned over)}. A space is pressed to see its
       card and what may be done with it: the device keeps which.                                       (layout 6)

`act` on a cell or a button's `id` is what the device sends back: {act, rev, pick}. `rev` is the table's number as
the device saw it (a move made on an older table is refused, `stale`: a double tap can't roll twice); `pick`, for a
button that says so, is what the player chose in the area it names (the dice kept).

A game where several write at once and unseen (Category Rush) is LOOSE: a move isn't refused for the table having
moved on, and what a player writes down is kept quietly (`Quiet`: no line on the game's list, the table's number as
it was), so nobody's Kindle is woken for another's answer. A game with a clock has `tick`: the hub looks at the
clock whenever anyone looks at the table or does anything at it, and what the clock did (a round's time ran out) is
a move like any other, the hub's own.

What a move did is said without its subject ("rolled 3 5 5 6 1"): the table puts the player's name before it, or
"You" for the player's own. Another player in it is written {0}, {1}… by seat ("paid {1} $40 rent"), and reads as
that player's name, or "you" (`named`).

A game starts when its seats are taken and nobody asked is still to answer; whoever made it can start it sooner
with those who are there, once there are enough (`start`). Giving up is `resign`.

Nothing of a table is logged but its number and how many played.
"""
import json
import random
import re
import time

VIEW = 10  # how a view is laid out (a device that knows only an older one says to update)
AREA_V = {"dice": 1, "sheet": 1, "text": 1, "grid": 2, "form": 3, "answers": 3, "dots": 4, "board": 5, "track": 6, "hand": 7, "letters": 8, "crossgrid": 9, "tiles": 10}  # the layout each kind of area came with: a view says the newest its own areas need
SAID = 6  # lines of what happened kept on a table
GAMES = {}  # kind → its rules


class Refused(Exception):
    """A move the rules don't allow: `why`, said to the player."""

    def __init__(self, why):
        super().__init__(why)
        self.why = why


class Quiet(str):
    """What a player did that nobody else is told of, and that changes nothing the others see (an answer written
    down, unseen till the round ends): the table is kept, with no line on the game's list and its number as it was."""


class Minor(str):
    """What a player did that everyone is told of, but that is no news by itself (a turn ended): a line like any
    other on the table and on the game's list, but the table's note goes on saying the news before it."""


WHY = {
    "not_started": "The game hasn't started yet.",
    "not_your_turn": "It isn't your turn.",
    "not_maker": "Whoever made the game starts it.",
    "too_few": "It needs more players to start.",
    "started": "The game has started.",
    "bad_move": "That can't be done now.",
    "stale": "The table moved on. Look again.",
    "not_playing": "You're not in this game.",
    "out": "You gave up this game.",
    "too_long": "This game has gone on too long to take another move. Close it and start another.",
}


class Rules:
    """A table game's rules. A state is plain JSON (dicts, lists, numbers, texts); seats are numbered from 0, in
    the order the players joined; `rng` is a random.Random (the hub's own dice)."""
    THEME_NAMES = ()
    KIND, TITLE, V = "", "", 1
    MIN, MAX = 2, 2          # how many play
    SEAT_CHOICES = (2,)      # ...and what an open game is started for
    LOOSE = False            # several act at once: a move isn't refused for the table having moved on since it was seen
    CLOCK = False            # it has a clock: `tick` is asked whenever anyone looks at the table or does anything at it
    SAID = SAID              # how many lines of what happened a table keeps; with more than the usual few, its view says `log`
    WHAT = ""                # a line on the game, for its card and its lobby
    ICON = "M4 4h16v16H4z"   # its little picture on the portal: one stroked path, 24 × 24
    RULES = ""               # the rules, as its screen shows them

    def setup(self, seats=None, options=None):
        n = seats if isinstance(seats, int) and not isinstance(seats, bool) and self.MIN <= seats <= self.MAX else self.SEAT_CHOICES[0]
        return {"table": self.V, "seats": max(2, n)}

    def new(self, n, setup, rng):
        raise NotImplementedError

    def turn(self, state):
        """The seat whose go it is, or None (several may act, or nobody)."""
        return state.get("turn")

    def waits(self, state):
        """The seats the game waits on."""
        seat = self.turn(state)
        return [] if seat is None else [seat]

    def act(self, state, seat, name, pick, rng):
        """Do it, or raise Refused. Returns what happened, said without its subject ("rolled 3 5 5 6 1"); or a Quiet
        (see above). While it's asked, and `resign` and `tick` too, `state["now"]` is the hub's clock."""
        raise NotImplementedError

    def tick(self, state, now):
        """What the clock did at this table, if anything (a round's time ran out): a whole line for the table
        ("Time's up."), or None."""
        return None

    def resign(self, state, seat):
        """`seat` gives up. With two at the table the other wins; with more the game goes on without them."""
        out = state.setdefault("out", [])
        if seat in out:
            raise Refused("out")
        out.append(seat)
        left = [s for s in range(state["n"]) if s not in out]
        if len(left) <= 1:
            state["gave_up"] = left[0] if left else None
        elif self.turn(state) == seat:
            self.pass_on(state)
        return "gave up"

    def pass_on(self, state):
        """The turn to the next seat still playing."""
        n, out = state["n"], state.get("out", [])
        seat = state["turn"]
        for _i in range(n):
            seat = (seat + 1) % n
            if seat not in out:
                break
        state["turn"] = seat

    def result(self, state):
        """None while it's on; once it's over {winner: seat or None (nobody, or a tie), scores: [a number a seat]}."""
        raise NotImplementedError

    def scores(self, state):
        """A number a seat, as the game stands (None: this game has none)."""
        return None

    def view(self, state, seat, names):
        """{status, areas, buttons, seats: [a text a seat]} for `seat` (None: someone watching). A state with `done`
        is a game that's over, however it ended (closed, say): drawn for its player, with nothing to press."""
        raise NotImplementedError

    def glance(self, state, names):
        """A line for the lists of games ("will 63 · Maya 48")."""
        return ""


def register(rules):
    GAMES[rules.KIND] = rules
    return rules


def is_table(kind):
    return kind in GAMES


def who(names, seat, viewer, cap=False):
    """A seat's name as `viewer` reads it."""
    if seat == viewer and viewer is not None:
        return "You" if cap else "you"
    return names[seat] if 0 <= seat < len(names) else "Someone"


SEAT_IN_A_LINE = re.compile(r"\{(\d)\}")


def named(text, names, viewer=None):
    """A line that names other players as "{seat}", with their names in ("you" for whoever reads it)."""
    return SEAT_IN_A_LINE.sub(lambda found: who(names, int(found.group(1)), viewer), str(text))


def said(state, seat, text, keep=SAID):
    """What `seat` just did, kept on the table for its note (the newest few: `keep`). A Minor line is marked."""
    log = state.setdefault("said", [])
    log.append([seat, str(text), 1] if isinstance(text, Minor) else [seat, text])
    del log[:-max(1, keep)]


def said_lines(state, names, viewer, news=False):
    """The lines kept on a table, oldest first, as `viewer` reads them. `news`: without the Minor ones."""
    out = []
    for item in state.get("said") or []:
        if isinstance(item, list) and len(item) in (2, 3) and not (news and len(item) == 3):
            seat, text = item[0], item[1]
            out.append(named(text, names, viewer) if seat is None else "%s %s." % (who(names, seat, viewer, True), named(text, names, viewer)))
    return out


# ---------------------------------------------------------------- kept
def load(db, game_id):
    """(state, rev, seats: the players' ids in seat order), or None before the game has started."""
    row = db.one("SELECT body, rev FROM table_states WHERE game_id = ?", (game_id,))
    if not row:
        return None
    try:
        body = json.loads(row["body"])
    except ValueError:
        return None
    if not isinstance(body, dict) or not isinstance(body.get("state"), dict) or not isinstance(body.get("seats"), list):
        return None
    return body["state"], row["rev"], body["seats"]


def save(db, game_id, state, rev, seats, now):
    db.run("INSERT INTO table_states (game_id, body, rev, updated_at) VALUES (?, ?, ?, ?) "
           "ON CONFLICT(game_id) DO UPDATE SET body = excluded.body, rev = excluded.rev, updated_at = excluded.updated_at",
           (game_id, json.dumps({"state": state, "seats": seats}, separators=(",", ":")), rev, now))


def dice_of(hub):
    """The hub's own dice (a test's, when it set some: `hub.table_rng`)."""
    return getattr(hub, "table_rng", None) or random.SystemRandom()


class Whole:
    """Everything done inside happens, or none of it: a move's line on the game's list, the table kept and what the
    lists of games say are changed together, so a hub stopped halfway leaves no table a move ahead of its game.
    `undo` set inside takes it all back (a move refused after something was changed). Holds the database's lock."""

    def __init__(self, db):
        self.db, self.mine, self.undo = db, False, False

    def __enter__(self):
        self.db.lock.acquire()
        try:
            self.mine = not self.db.conn.in_transaction
            if self.mine:
                self.db.run("BEGIN")
        except Exception:
            self.db.lock.release()
            raise
        return self

    def __exit__(self, kind, _error, _trace):
        try:
            if self.mine:
                self.db.run("ROLLBACK" if kind is not None or self.undo else "COMMIT")
        finally:
            self.db.lock.release()
        return False


def full(game):
    return len(game["players"]) >= game["seats"] and not game["invited"]


def names_in(hub, ids):
    people = {p["id"]: p["name"] for p in hub.games.people()}
    return [people.get(i, "Someone") for i in ids]


def result_for(result, seats):
    """A table's result as the hub keeps a game's: the winner's id (0: nobody, or a tie) and the scores by person."""
    winner = result.get("winner")
    out = {"winner": seats[winner] if isinstance(winner, int) and not isinstance(winner, bool) and 0 <= winner < len(seats) else 0}
    if "solved" in result:
        out["solved"] = result["solved"]
    scores = result.get("scores")
    if isinstance(scores, list) and len(scores) == len(seats):
        out["scores"] = {str(seats[i]): scores[i] for i in range(len(seats))}
    return out


def with_theme(kind, setup, theme, hub=None, me=None):
    """Snapshot only a preset or a set belonging to this player. Never accept a deck from a client."""
    from . import table_themes
    if hub and kind in table_themes.KINDS and isinstance(theme, str):
        for entry in table_themes.collection(hub.db, me):
            if entry["label"] == theme:
                return dict(setup, theme=theme, card_labels=entry["names"])
    if kind in GAMES and theme in GAMES[kind].THEME_NAMES:
        return dict(setup, theme=theme)
    return setup


def setup_for(kind, asked, hub=None, me=None):
    """A new table's setup from what a device asked for: its seats and the game's own choices. The rules' number is
    the hub's, whatever the device said."""
    asked = asked if isinstance(asked, dict) else {}
    return with_theme(kind, GAMES[kind].setup(asked.get("seats"), asked), asked.get("theme"), hub, me)


def begin(hub, game, now=None):
    """Deal the table once its seats are taken and nobody asked is still to answer. (the game as it is now, its
    table or None)."""
    now = int(now if now is not None else time.time())
    rules, g, db = GAMES[game["kind"]], hub.games, hub.db
    with Whole(db):
        # (asked again with the lock held: two who look at once deal one table)
        game = g.game(game["id"]) or game
        table = load(db, game["id"])
        if table is None and game["state"] != "over" and full(game) and len(game["players"]) >= max(2, rules.MIN):
            table = start(hub, game, now)
            game = g.game(game["id"])
    return game, table


def start(hub, game, now):
    """Deal: the table's first state, with those who are there, in the order they joined. (state, rev, seats), or
    None when the game can't take it (it's over, or its list is full). Called inside a Whole."""
    rules, g, db = GAMES[game["kind"]], hub.games, hub.db
    seats = list(game["players"])
    state = rules.new(len(seats), game["setup"], dice_of(hub))
    if game["kind"] in ("sharedhive", "sharedcross") and game["setup"].get("computer"):
        state.update(points=[0, 0], race=game["setup"]["computer"] == "versus")
    state["n"] = len(seats)
    state.pop("now", None)
    turn = rules.turn(state)
    seq = g.add_event(game["id"], game["by"], None, "table", {"rev": 1, "t": "begin"}, turn=seats[turn] if turn is not None else None,
                      set_turn=True, hub=True)[0]
    if seq is None:
        return None
    save(db, game["id"], state, 1, seats, now)
    post_glance(hub, g.game(game["id"]), rules, state, seats)
    hub.log("tables: game %d (%s) began with %d" % (game["id"], game["kind"], len(seats)))
    return state, 1, seats


def post_glance(hub, game, rules, state, seats):
    """What the lists of games show of a table: a line of the hub's own, who it waits on, and the winner."""
    names = names_in(hub, seats)
    body = {"text": str(rules.glance(state, names))[:200]}
    result = rules.result(state)
    if result is None:
        turn = rules.turn(state)
        waits = [seats[s] for s in rules.waits(state) if 0 <= s < len(seats)]
        if turn is None and waits:
            body["wait"] = waits  # (a game that waits on several at once: the lists say Your turn from this)
    else:
        body["winner"] = result_for(result, seats)["winner"]
    hub.games.set_glance(game["id"], seats[0], body)


def early(hub, game, me, now):
    """Whoever made the game starts it with those who are there: the seats nobody took are closed, and anyone still
    asked isn't any more. (state, rev, seats) or (None, why). Called with the lock held."""
    rules, g = GAMES[game["kind"]], hub.games
    if game["by"] != me:
        return None, "not_maker"
    if len(game["players"]) < max(2, rules.MIN):
        return None, "too_few"
    for asked in list(game["invited"]):
        g.uninvite(game["id"], me, asked)
    game = g.game(game["id"])
    if game["seats"] != len(game["players"]):
        changed, why = g.set_settings(game["id"], me, seats=len(game["players"]))
        if not changed:
            return None, why
    table = start(hub, g.game(game["id"]), now)
    return (table, None) if table is not None else (None, "too_long")


# ---------------------------------------------------------------- what a player sees and does
def view(hub, game, me, now=None):
    """The table as `me` sees it (someone at it, asked to it, or looking on)."""
    now = int(now if now is not None else time.time())
    rules, g = GAMES[game["kind"]], hub.games
    game, table = begin(hub, game, now)
    if table is not None and game["state"] != "over" and rules.CLOCK and settle(hub, game["id"], now):
        game, table = g.game(game["id"]), load(hub.db, game["id"])  # (the clock moved the table: as it is now)
    people = {p["id"]: p["name"] for p in g.people()}
    out = {"v": 1, "kind": game["kind"], "title": rules.TITLE, "rules": rules.RULES, "rev": 0, "me": None, "my_turn": False,
           "areas": [], "buttons": [], "note": ""}
    over = game["state"] == "over"
    result = game["result"] if isinstance(game.get("result"), dict) else {}
    if table is None:
        # (the lobby: who's here, who's still to come, and Start for whoever made it)
        here = [people.get(p, "Someone") for p in game["players"]]
        out["seats"] = [{"name": people.get(p, "Someone"), "me": p == me, "turn": False, "text": "", "out": False} for p in game["players"]]
        out["state"] = "over" if over else "lobby"
        out["areas"] = [{"type": "text", "t": rules.WHAT}]
        if over:
            out["status"] = "This game was closed on the hub. Nobody wins." if result.get("closed") else "This game is over."
            return out
        asked = [people.get(p, "Someone") for p in game["invited"]]
        free = game["seats"] - len(game["players"]) - len(game["invited"])
        waiting = []
        if asked:
            waiting.append("%s to answer" % listed(asked))
        if free > 0:
            waiting.append("%d more to join" % free if game["open"] else "%d more with the game's code" % free)
        enough = len(game["players"]) >= max(2, rules.MIN)
        line = "Waiting for %s." % " and ".join(waiting) if waiting else "Starting…"
        if me == game["by"] and enough and waiting:
            line += " Or start now with %s." % ("the two of you" if len(here) == 2 else "the %d of you" % len(here))
            out["buttons"] = [{"id": "start", "label": "Start with %d" % len(here), "main": True}]
        elif enough and waiting:
            line += " %s can start it sooner." % people.get(game["by"], "Whoever made it")
        elif not enough and free > 0 and game["open"]:
            line += " Anyone on the hub can join from their Kindle or the hub's page."
        out["status"] = line
        return out
    state, rev, seats = table
    names = [people.get(p, "Someone") for p in seats]
    seat = seats.index(me) if me in seats else None
    # (once it's over the table is drawn for its player still, with nothing left to do at it: `done`)
    part = rules.view(dict(state, done=True, now=now) if over else dict(state, now=now), seat, names)
    waits = [] if over else rules.waits(state)
    outs = state.get("out") or []
    texts = part.get("seats") or []
    def seat_of(i):
        # (what the rules say of a seat: a text, or {t, tone}: whose pieces are the dark ones (0) and the light (1))
        of = texts[i] if i < len(texts) else ""
        one = {"name": names[i], "me": i == seat, "turn": not over and i in waits,
               "text": str(of.get("t", "")) if isinstance(of, dict) else str(of), "out": i in outs}
        if isinstance(of, dict) and of.get("tone") in (0, 1):
            one["tone"] = of["tone"]
        return one
    out.update(rev=rev, me=seat, state="over" if over else "playing", areas=part.get("areas") or [],
               buttons=[] if over or seat is None or seat in outs else (part.get("buttons") or []),
               my_turn=seat is not None and not over and seat in waits and seat not in outs,
               seats=[seat_of(i) for i in range(len(seats))])
    # (a Kindle that knows only older layouts plays on what it can draw: Five Dice's table stays a 1 whatever comes later)
    out["v"] = max([1] + [AREA_V.get(a.get("type"), VIEW) for a in out["areas"]])
    lines = said_lines(state, names, seat)
    # (the note: the newest line that is news; "ended the turn" isn't, while anything else is kept)
    news = said_lines(state, names, seat, True) or lines
    out["note"] = news[-1] if news else ""
    out["said"] = lines
    if rules.SAID > SAID:
        out["log"] = True
    out["winner"] = None
    if over:
        winner = result.get("winner")
        out["winner"] = seats.index(winner) if winner in seats else None
        if result.get("closed"):
            out["status"] = "This game was closed on the hub. Nobody wins."
        elif winner and winner == me:
            out["status"] = "You won!"
        elif winner:
            out["status"] = "%s won." % people.get(winner, "Someone")
        else:
            out["status"] = part.get("over") or "It's a tie."
        if part.get("scores"):
            out["status"] += " " + part["scores"]
    else:
        out["status"] = part.get("status") or ""
    return out


def listed(names):
    return names[0] if len(names) == 1 else "%s and %s" % (", ".join(names[:-1]), names[-1])


def act(hub, game_id, me, data, now=None):
    """What a player did at a table: {act, rev, pick}. (the table as they see it now, None) or (None, why)."""
    now = int(now if now is not None else time.time())
    g, db = hub.games, hub.db
    data = data if isinstance(data, dict) else {}
    name = data.get("act")
    if not isinstance(name, str) or not name or len(name) > 64:
        return None, "bad_move"
    settle(hub, game_id, now)  # (the clock first, in a move of its own: a round whose time ran out is closed whatever comes of this)
    with Whole(db) as whole:
        why = move(hub, game_id, me, name, data, now)
        if why:
            whole.undo = True
            return None, why
    from . import computer
    return view(hub, computer.advance(hub, g.game(game_id)), me, now), None


def settle(hub, game_id, now):
    """The clock's own moves at a table (`tick`: a round whose time ran out), made when anyone looks at the table or
    does anything at it. True when the clock did something."""
    g, db = hub.games, hub.db
    with Whole(db) as whole:
        game = g.game(game_id)
        if not game or game["state"] == "over" or not is_table(game["kind"]) or not GAMES[game["kind"]].CLOCK:
            return False
        rules = GAMES[game["kind"]]
        table = load(db, game_id)
        if table is None:
            return False
        state, rev, seats = table
        state["now"] = now
        text = rules.tick(state, now)
        state.pop("now", None)
        if not text:
            return False
        if commit(hub, game, rules, state, rev, seats, None, text, now):
            whole.undo = True
            return False
    return True


def commit(hub, game, rules, state, rev, seats, seat, text, now):
    """A move made at a table: its line kept on the table and put on the game's list (`seat`'s; None: the clock's,
    put there in the name of whoever made the game, with `clock` in it), the table kept one number on, the lists
    of games told. None, or why not. Called inside a Whole."""
    g, game_id = hub.games, game["id"]
    said(state, seat, text, rules.SAID)
    result = rules.result(state)
    if result is None and "gave_up" in state:
        # (everyone else gave up: whoever is left wins, with the scores as they stand)
        result = {"winner": state["gave_up"], "scores": rules.scores(state)}
    rev += 1
    turn = None if result is not None else rules.turn(state)
    body = {"rev": rev, "seat": seat, "t": named(text, names_in(hub, seats))[:300]}
    if seat is None:
        body["clock"] = True
    seq, why = g.add_event(game_id, seats[seat] if seat is not None else game["by"], None, "table", body,
                           turn=seats[turn] if turn is not None else None, set_turn=True, hub=True,
                           over=result_for(result, seats) if result is not None else None)[:2]
    if seq is None:
        return "too_long" if why == "full" else why
    save(db_of(hub), game_id, state, rev, seats, now)
    post_glance(hub, g.game(game_id), rules, state, seats)
    if result is not None:
        hub.log("tables: game %d (%s) is over" % (game_id, game["kind"]))
    return None


def db_of(hub):
    return hub.db


def move(hub, game_id, me, name, data, now):
    """act's work, with the lock held and everything it changes taken back if it says why not."""
    g, db = hub.games, hub.db
    game = g.game(game_id)
    if not game or not is_table(game["kind"]):
        return "not_found"
    rules = GAMES[game["kind"]]
    if game["state"] == "over":
        return "over"
    if me not in game["players"]:
        return "not_playing"
    table = load(db, game_id)
    if table is None:
        if name != "start":
            return "not_started"
        table, why = early(hub, game, me, now)
        return None if table is not None else why
    if name == "start":
        return "started"
    state, rev, seats = table
    if me not in seats:
        return "not_playing"
    asked = data.get("rev")
    if not rules.LOOSE and isinstance(asked, int) and not isinstance(asked, bool) and asked != rev:
        return "stale"
    seat = seats.index(me)
    if seat in (state.get("out") or []):
        return "out"
    state["now"] = now
    try:
        if name == "resign":
            text = rules.resign(state, seat)
        else:
            text = rules.act(state, seat, name, data.get("pick"), dice_of(hub))
            if name == "custom" and game["kind"] in ("lastcard", "propertysets") and not db.is_guest(me):
                from . import table_themes
                if not table_themes.save(db, me, state["theme"]):
                    return "theme_limit"
    except Refused as refused:
        return refused.why
    finally:
        state.pop("now", None)
    if isinstance(text, Quiet):
        # (kept, and nobody told: nothing the others see has changed)
        save(db, game_id, state, rev, seats, now)
        return None
    if game["setup"].get("computer") and seat == 1 and game["kind"] in ("sharedcross", "crossrace", "sharedhive", "wordrace"):
        state["last_computer"] = now
    if "points" in state and game["kind"] == "sharedhive" and name != "resign":
        state["points"][seat] += 1
    return commit(hub, game, rules, state, rev, seats, seat, text, now)


# ---------------------------------------------------------------- the games
from . import tables_fivedice, tables_fourinarow, tables_categoryrush, tables_dotsandboxes, tables_checkers, tables_propertylane, tables_crazyeights, tables_gofish, tables_rummy, tables_sharedhive, tables_wordrace, tables_sharedcross, tables_mahjongturns, tables_lastcard, tables_propertysets, tables_tripoly  # noqa: E402,F401  (each registers itself)
