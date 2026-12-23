"""A game's board on its page of the hub (pages.game_page): what the game looks like now, worked out from its list
of events, for the games whose events say enough.

The rules of every game live on the devices; nothing here decides anything. It only draws: a move that doesn't fit
is left out, and a game whose events can't be followed gets no board (the page still lists what happened).

- Word Tiles: the tiles laid, on the board's bonus squares, and the words played in order.
- Battleship: each player's sea with the shots at it; the ships too once the game is over (the hub shows what it
  kept only then: games.Games.kept).
- Hangman: the word as far as it's guessed, the wrong letters, the figure's parts; the word once the game is over.
- Five Letters with two: each player's guesses at the other's word as the hub marked them; the words once it's over.
- Bingo: the balls called, in the order they came.
- Mancala: the pits and stores, sown again from the moves (Kalah, as gzreader_mancala.lua plays it).
- A challenge: everyone's time, fastest first.
Mosaic has no board here (its moves need the whole game's rules): its scores are on the card beside.
"""
from html import escape


def name_of(names, who):
    return names.get(who, "Someone")


def moves(events):
    return [e for e in events if e.get("kind") == "move" and isinstance(e.get("body"), dict)]


# ---------------------------------------------------------------- Word Tiles
def bonus_squares():
    """{square (1-225): "TW" | "DW" | "TL" | "DL"}: one corner's, turned over both ways (gzreader_wordtiles.lua's)."""
    corner = {"TW": [(1, 6), (6, 1)], "DW": [(3, 3), (4, 7), (7, 4)], "TL": [(2, 5), (5, 2), (6, 6)],
              "DL": [(1, 1), (4, 4), (3, 8), (8, 3), (7, 7)]}
    out = {}
    for kind, places in corner.items():
        for r0, c0 in places:
            for r in (r0, 16 - r0):
                for c in (c0, 16 - c0):
                    out[(r - 1) * 15 + c] = kind
    return out


BONUS = bonus_squares()
BONUS_LABEL = {"TW": "3W", "DW": "2W", "TL": "3L", "DL": "2L"}


def wordtiles_plays(events):
    """The board ({square: (letter, blank)}), the plays in order ([{by, word, tiles, at}]) and the last play's squares."""
    board, plays, last = {}, [], set()
    for e in moves(events):
        body = e["body"]
        if body.get("type") != "play" or not isinstance(body.get("tiles"), list):
            continue
        laid = []
        for t in body["tiles"]:
            if (isinstance(t, dict) and isinstance(t.get("i"), int) and not isinstance(t.get("i"), bool) and 1 <= t["i"] <= 225
                    and isinstance(t.get("l"), str) and len(t["l"]) == 1 and t["l"].isalpha() and t["i"] not in board):
                laid.append((t["i"], t["l"].upper(), t.get("b") is True))
        if not laid:
            continue
        for i, letter, blank in laid:
            board[i] = (letter, blank)
        last = {i for i, _l, _b in laid}
        plays.append({"by": e.get("by"), "word": main_word(board, [i for i, _l, _b in laid]), "tiles": len(laid), "at": e.get("at")})
    return board, plays, last


def main_word(board, squares):
    """The word a play made along its own line (one tile: the longer of the two through it)."""
    def line(i, across):
        r, c = (i - 1) // 15, (i - 1) % 15
        at = (lambda n: r * 15 + n + 1) if across else (lambda n: n * 15 + c + 1)
        a = b = c if across else r
        while a > 0 and at(a - 1) in board:
            a -= 1
        while b < 14 and at(b + 1) in board:
            b += 1
        return "".join(board[at(n)][0] for n in range(a, b + 1))
    rows = {(i - 1) // 15 for i in squares}
    cols = {(i - 1) % 15 for i in squares}
    if len(squares) > 1:
        return line(squares[0], len(rows) == 1)
    across, down = line(squares[0], True), line(squares[0], False)
    return across if len(across) >= len(down) else down


def wordtiles_html(game, events, names):
    board, plays, last = wordtiles_plays(events)
    cells = []
    for i in range(1, 226):
        if i in board:
            letter, blank = board[i]
            cells.append('<td class="wtile%s%s">%s</td>' % (" new" if i in last else "", " blank" if blank else "", escape(letter)))
        elif i in BONUS:
            cells.append('<td class="b %s">%s</td>' % (BONUS[i].lower(), BONUS_LABEL[BONUS[i]]))
        else:
            cells.append('<td>%s</td>' % ("★" if i == 113 else ""))
    rows = "".join("<tr>%s</tr>" % "".join(cells[r * 15:r * 15 + 15]) for r in range(15))
    played = "".join('<li><b>%s</b> <span>%s · %d tile%s</span></li>'
                     % (escape(p["word"]), escape(name_of(names, p["by"])), p["tiles"], "" if p["tiles"] == 1 else "s") for p in reversed(plays))
    return ('<table class="gboard wt" data-board="wordtiles" aria-label="The Word Tiles board">%s</table>'
            '<p class="note">The last play has a heavy border; a blank tile\'s letter is in italics. Scores are counted on the Kindles.</p>'
            '%s' % (rows, ('<h3>Words played (%d)</h3><ol class="plays" reversed>%s</ol>' % (len(plays), played)) if plays else ""))


# ---------------------------------------------------------------- Battleship
SHIPS = {1: ("Carrier", 5), 2: ("Battleship", 4), 3: ("Cruiser", 3), 4: ("Submarine", 3), 5: ("Destroyer", 2)}


def battleship_seas(game, events):
    """{player: {"shots": {square: ship or None}, "by": the one who fired them}} for the first two players."""
    players = game["players"][:2]
    seas = {p: {} for p in players}
    for e in moves(events):
        at = e["body"].get("at")
        by = e.get("by")
        if by in players and len(players) == 2 and isinstance(at, int) and not isinstance(at, bool) and 1 <= at <= 100:
            target = players[1] if by == players[0] else players[0]
            found = e["body"].get("found")
            seas[target].setdefault(at, found if isinstance(found, int) and found in SHIPS else None)
    return seas


def battleship_html(game, events, names):
    seas = battleship_seas(game, events)
    kept = game.get("kept") if isinstance(game.get("kept"), dict) else {}
    out = []
    for player, shots in seas.items():
        fleet = kept.get(str(player)) if isinstance(kept.get(str(player)), dict) else {}
        ships = {int(k): v for k, v in fleet.items() if k.isdigit()}
        hits = {}
        for ship in shots.values():
            if ship:
                hits[ship] = hits.get(ship, 0) + 1
        sunk = {ship for ship, n in hits.items() if n >= SHIPS[ship][1]}
        cells = []
        for i in range(1, 101):
            cls, mark = [], ""
            if i in shots:
                if shots[i]:
                    cls.append("sunk" if shots[i] in sunk else "hit")
                    mark = "✕"
                else:
                    cls.append("miss")
                    mark = "○"
            elif i in ships:
                cls.append("ship")
            cells.append('<td class="%s">%s</td>' % (" ".join(cls), mark))
        head = "<tr><th></th>%s</tr>" % "".join("<th>%s</th>" % "ABCDEFGHIJ"[c] for c in range(10))
        rows = "".join("<tr><th>%d</th>%s</tr>" % (r + 1, "".join(cells[r * 10:r * 10 + 10])) for r in range(10))
        down = ", ".join(SHIPS[s][0] for s in sorted(sunk)) or "none"
        out.append('<figure class="sea" data-sea="%d"><figcaption><b>%s\'s sea</b> · %d shot%s at it · sunk: %s</figcaption>'
                   '<table class="gboard bs" aria-label="%s\'s sea">%s%s</table></figure>'
                   % (player, escape(name_of(names, player)), len(shots), "" if len(shots) == 1 else "s", escape(down),
                      escape(name_of(names, player)), head, rows))
    note = ("The ships that were left are grey." if game["state"] == "over"
            else "✕ a hit, ○ a miss. The ships aren't shown while the game is on: the hub shows a fleet to nobody until it's over.")
    return '<div class="seas" data-board="battleship">%s</div><p class="note">%s</p>' % ("".join(out), note)


# ---------------------------------------------------------------- Hangman
def hangman_html(game, events, names):
    length, gaps = None, set()
    for e in events:
        body = e.get("body") if isinstance(e.get("body"), dict) else {}
        if e.get("kind") == "word" and e.get("by") == game["by"] and isinstance(body.get("len"), int) and 3 <= body["len"] <= 24:
            length = body["len"]
            gaps = {p for p in body.get("gaps") or [] if isinstance(p, int)} if isinstance(body.get("gaps"), list) else set()
            break
    if length is None:
        return '<p class="note" data-board="hangman">%s hasn\'t chosen the word yet.</p>' % escape(name_of(names, game["by"]))
    shown, wrong, guesses = {}, [], []
    for e in moves(events):
        letter = e["body"].get("l")
        if e.get("by") == game["by"] or not (isinstance(letter, str) and len(letter) == 1 and letter.isalpha()):
            continue
        letter = letter.upper()
        if any(g[1] == letter for g in guesses):
            continue
        found = [p for p in e["body"].get("found") or [] if isinstance(p, int) and 1 <= p <= length] if isinstance(e["body"].get("found"), list) else []
        for p in found:
            shown[p] = letter
        if not found:
            wrong.append(letter)
        guesses.append((e.get("by"), letter, bool(found)))
    # (once it's over: the whole word, from what the hub kept for whoever chose it)
    kept = game.get("kept") if isinstance(game.get("kept"), dict) else {}
    word = kept.get(str(game["by"])) if isinstance(kept.get(str(game["by"])), dict) else {}
    whole = {}
    for letter, places in word.items():
        for p in places if isinstance(places, list) else []:
            if isinstance(p, int):
                whole[p] = letter
    cells = []
    for p in range(1, length + 1):
        if p in gaps:
            cells.append('<span class="gap"></span>')
        elif p in shown:
            cells.append('<span class="l">%s</span>' % escape(shown[p]))
        elif p in whole:
            cells.append('<span class="l late">%s</span>' % escape(str(whole[p])[:1]))
        else:
            cells.append('<span class="l"></span>')
    said = "".join('<li><b>%s</b> <span>%s · %s</span></li>' % (escape(letter), escape(name_of(names, by)), "in the word" if good else "not in the word")
                   for by, letter, good in reversed(guesses))
    return ('<div class="hang" data-board="hangman"><div class="word" aria-label="The word so far">%s</div>'
            '<p><b>%d of 6</b> wrong letters%s</p></div>%s%s'
            % ("".join(cells), min(len(wrong), 6), (": " + " ".join(escape(letter) for letter in wrong)) if wrong else "",
               '<p class="note">Letters nobody guessed are grey.</p>' if game["state"] == "over" and whole else
               '<p class="note">Chosen by %s. The hub shows the word to nobody until the game is over.</p>' % escape(name_of(names, game["by"])),
               ('<h3>Guesses (%d)</h3><ol class="plays" reversed>%s</ol>' % (len(guesses), said)) if guesses else ""))


# ---------------------------------------------------------------- Five Letters with two
def wordguess_html(game, events, names):
    players = list(game["players"])[:2]
    setup = game.get("setup") if isinstance(game.get("setup"), dict) else {}
    tries = setup.get("tries")
    tries = tries if isinstance(tries, int) and not isinstance(tries, bool) and 3 <= tries <= 10 else 6
    chosen, rows = [], {}
    for e in events:
        by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
        if e.get("kind") == "word" and by in players and by not in chosen:
            chosen.append(by)
        elif e.get("kind") == "move" and by in players:
            word, marks, mine = body.get("g"), body.get("found"), rows.setdefault(by, [])
            # (a guess as the hub marked it; none after the word is got, or the tries are used up)
            if (isinstance(word, str) and len(word) == 5 and word.isascii() and word.isalpha() and isinstance(marks, str) and len(marks) == 5
                    and not set(marks) - set("gy.") and len(mine) < tries and not (mine and mine[-1][1] == "ggggg")):
                mine.append((word.upper(), marks))
    kept = game.get("kept") if isinstance(game.get("kept"), dict) else {}

    def word_of(who):
        """The word `who` chose, once the hub shows it (the game over)."""
        hidden = kept.get(str(who)) if isinstance(kept.get(str(who)), dict) else {}
        word = hidden["w"].get("match") if isinstance(hidden.get("w"), dict) else None
        return word if isinstance(word, str) and len(word) == 5 and word.isascii() and word.isalpha() else None
    out = []
    for i, player in enumerate(players):
        other = players[1 - i] if len(players) == 2 else None
        name, mine = escape(name_of(names, player)), rows.get(player, [])
        if player not in chosen:
            out.append('<figure class="five" data-five="%d"><figcaption><b>%s</b> hasn\'t chosen a word yet.</figcaption></figure>' % (player, name))
            continue
        if other is None:
            out.append('<figure class="five" data-five="%d"><figcaption><b>%s</b> has chosen a word, and waits for someone to join.</figcaption></figure>' % (player, name))
            continue
        got = bool(mine) and mine[-1][1] == "ggggg"
        how = ("got it in %d" % len(mine)) if got else "didn't get it" if len(mine) >= tries else "%d guess%s so far" % (len(mine), "" if len(mine) == 1 else "es")
        word = word_of(other)
        cells = "".join("<tr>%s</tr>" % "".join('<td class="%s">%s</td>' % ({"g": "g", "y": "y"}.get(mark, "n"), escape(letter)) for letter, mark in zip(guess, marks))
                        for guess, marks in mine)
        out.append('<figure class="five" data-five="%d"><figcaption><b>%s</b> at %s\'s word%s · %s</figcaption>%s</figure>'
                   % (player, name, escape(name_of(names, other)), (" (%s)" % escape(word.upper())) if word else "", how,
                      ('<table class="gboard five" aria-label="%s\'s guesses">%s</table>' % (name, cells)) if mine else ""))
    note = ("Green: in its place. Gold: in the word, somewhere else. Grey: not in the word." if rows else "")
    hidden = "" if game["state"] == "over" else " The hub shows the words to nobody until the game is over."
    return '<div class="fives" data-board="wordguess">%s</div><p class="note">%s</p>' % ("".join(out), (note + hidden).strip())


# ---------------------------------------------------------------- Bingo
def bingo_html(game, events, names):
    balls = []
    for e in events:
        items = e.get("body", {}).get("items") if e.get("kind") == "draw" and isinstance(e.get("body"), dict) else None
        for n in items if isinstance(items, list) else []:
            if isinstance(n, int) and not isinstance(n, bool) and 1 <= n <= 75 and n not in balls:
                balls.append(n)
    called = set(balls)
    rows = []
    for row, letter in enumerate("BINGO"):
        cells = "".join('<td class="%s">%d</td>' % ("called" if n in called else "", n) for n in range(row * 15 + 1, row * 15 + 16))
        rows.append("<tr><th>%s</th>%s</tr>" % (letter, cells))
    latest = " ".join("%s%d" % ("BINGO"[(n - 1) // 15], n) for n in reversed(balls[-12:]))
    return ('<table class="gboard bingo" data-board="bingo" aria-label="The balls called">%s</table>'
            '<p class="note">%d of 75 called%s</p>' % ("".join(rows), len(balls), (". Newest first: " + escape(latest)) if balls else "."))


# ---------------------------------------------------------------- Mancala
def mancala_pits(game, events):
    """The fourteen pits after the moves (1-6 the first player's, 7 their store, 8-13 the second's, 14 theirs), and
    how many moves were followed; None when one doesn't fit."""
    players = game["players"][:2]
    pits = [0] + [4] * 6 + [0] + [4] * 6 + [0]  # (1-based)
    turn, done, over = 1, 0, False
    for e in moves(events):
        pit = e["body"].get("pit")
        if not (isinstance(pit, int) and not isinstance(pit, bool)) or over or len(players) < 2 or e.get("by") != players[turn - 1]:
            return None
        lo, store, other_store = (1, 7, 14) if turn == 1 else (8, 14, 7)
        if not (lo <= pit <= lo + 5) or pits[pit] == 0:
            return None
        stones, pits[pit], at = pits[pit], 0, pit
        while stones:
            at = at % 14 + 1
            if at == other_store:
                continue
            pits[at] += 1
            stones -= 1
        again = at == store
        if not again and lo <= at <= lo + 5 and pits[at] == 1 and pits[14 - at] > 0:
            pits[store] += pits[14 - at] + 1
            pits[at] = pits[14 - at] = 0
        done += 1
        for side_lo, side_store in ((1, 7), (8, 14)):
            if sum(pits[side_lo:side_lo + 6]) == 0:
                other_lo, other = (8, 14) if side_lo == 1 else (1, 7)
                pits[other] += sum(pits[other_lo:other_lo + 6])
                for i in range(other_lo, other_lo + 6):
                    pits[i] = 0
                over = True
        if not again:
            turn = 3 - turn
    return pits, done


def mancala_html(game, events, names):
    got = mancala_pits(game, events)
    if got is None or len(game["players"]) < 2:
        return ""
    pits, done = got
    first, second = game["players"][0], game["players"][1]
    top = "".join("<td>%d</td>" % pits[i] for i in range(13, 7, -1))
    bottom = "".join("<td>%d</td>" % pits[i] for i in range(1, 7))
    return ('<table class="gboard mancala" data-board="mancala" aria-label="The Mancala board">'
            '<tr><th rowspan="2" class="store">%d</th>%s<th rowspan="2" class="store">%d</th></tr><tr>%s</tr></table>'
            '<p class="note">%s\'s pits are the bottom row, with their store on the right (%d); %s\'s the top row, store on the left (%d). After %d move%s.</p>'
            % (pits[14], top, pits[7], bottom, escape(name_of(names, first)), pits[7], escape(name_of(names, second)), pits[14], done, "" if done == 1 else "s"))


# ---------------------------------------------------------------- a challenge
def took(seconds):
    seconds = int(seconds)
    return "%d:%02d" % (seconds // 60, seconds % 60) if seconds < 3600 else "%d:%02d:%02d" % (seconds // 3600, seconds % 3600 // 60, seconds % 60)


def challenge_html(game, events, names):
    result = game.get("result") if isinstance(game.get("result"), dict) else {}
    ranking = result.get("ranking") if isinstance(result.get("ranking"), list) else None
    rows = []
    if ranking is None:
        ranking = []
        for e in events:
            body = e.get("body") if isinstance(e.get("body"), dict) else {}
            if e.get("kind") == "result":
                ranking.append({"who": e.get("by"), "done": body.get("done") is True, "d": body.get("d"), "h": body.get("h")})
    for r in ranking:
        if not isinstance(r, dict):
            continue
        d = r.get("d")
        rows.append('<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>'
                    % (escape(str(r.get("place") or "")), escape(name_of(names, r.get("who"))), "finished" if r.get("done") else "gave up",
                       took(d) if isinstance(d, (int, float)) and not isinstance(d, bool) and d >= 0 else "", escape(str(r.get("h") or 0))))
    waiting = [p for p in game["players"] if p not in {r.get("who") for r in ranking if isinstance(r, dict)}]
    setup = game.get("setup") if isinstance(game.get("setup"), dict) else {}
    title = str(setup.get("title") or "")[:80]
    return ('%s<table class="gboard results" data-board="challenge"><tr><th></th><th>Who</th><th></th><th>Time</th><th>Helps</th></tr>%s</table>%s'
            % (('<p><b>%s</b></p>' % escape(title)) if title else "", "".join(rows) or '<tr><td colspan="5">Nobody has finished yet.</td></tr>',
               ('<p class="note">Still to play: %s.</p>' % escape(", ".join(name_of(names, p) for p in waiting))) if waiting and game["state"] != "over" else ""))


# ---------------------------------------------------------------- a table the hub referees (gzhub/tables.py)
def table_html(game, events, names):
    """The scores once it's over. (While it's on, the table is the players': the hub's Play page draws it for each.)"""
    result = game.get("result") if isinstance(game.get("result"), dict) else {}
    scores = result.get("scores") if isinstance(result.get("scores"), dict) else {}
    rows = sorted(((v, k) for k, v in scores.items() if isinstance(v, (int, float)) and not isinstance(v, bool) and str(k).isdigit()), key=lambda r: -r[0])
    if not rows:
        return ""
    return '<table class="gboard results" data-board="table"><tr><th>Who</th><th>Score</th></tr>%s</table>' % "".join(
        "<tr><td>%s</td><td>%s</td></tr>" % (escape(name_of(names, int(k))), escape(str(v))) for v, k in rows)


BOARDS = {"wordtiles": wordtiles_html, "battleship": battleship_html, "hangman": hangman_html, "bingo": bingo_html,
          "mancala": mancala_html, "challenge": challenge_html, "wordguess": wordguess_html}
from .games import TABLE_KINDS  # noqa: E402
for _kind in TABLE_KINDS:
    BOARDS[_kind] = table_html


def board_html(game, events, names):
    """The game's board as HTML ("" when this game has none here, or its events can't be followed)."""
    draw = BOARDS.get(game.get("kind"))
    if not draw:
        return ""
    try:
        return draw(game, events, names)
    except (KeyError, TypeError, ValueError, IndexError, AttributeError):
        return ""  # (events from a device with other rules: the page goes on without a board)


# ---------------------------------------------------------------- the facts beside it
def lasted(seconds):
    seconds = max(0, int(seconds))
    if seconds < 90:
        return "%d seconds" % seconds
    if seconds < 5400:
        return "%d minutes" % round(seconds / 60)
    if seconds < 2 * 86400:
        return "%d hours" % round(seconds / 3600)
    return "%d days" % round(seconds / 86400)


def facts(game, events, names):
    """[(label, value)] about the game: when it began, how long it's run, each player's moves, how it ended."""
    out = [("Started", None, game.get("created"))]
    if events:
        span = (events[-1].get("at") or 0) - (game.get("created") or events[0].get("at") or 0)
        out.append(("Lasted" if game["state"] == "over" else "Going for", lasted(span), None))
    counts = {}
    for e in events:
        if e.get("kind") in ("move", "draw", "claim", "result") and e.get("by") in game["players"]:
            counts[e["by"]] = counts.get(e["by"], 0) + 1
    if counts:
        out.append(("Turns", ", ".join("%s %d" % (name_of(names, p), counts.get(p, 0)) for p in game["players"]), None))
    result = game.get("result") if isinstance(game.get("result"), dict) else {}
    if game["state"] == "over":
        winner = result.get("winner")
        if result.get("closed"):
            how = "Closed on the hub"
        elif isinstance(result.get("resigned"), int):
            how = "%s gave up" % name_of(names, result["resigned"])
        elif isinstance(winner, int) and winner in game["players"]:
            how = "%s won" % name_of(names, winner)
        elif winner == 0:
            how = "A draw"
        else:
            how = "Over"
        out.append(("Result", how, None))
    if game.get("pace"):
        out.append(("A turn within", "%d day%s" % (game["pace"], "" if game["pace"] == 1 else "s"), None))
    return out
