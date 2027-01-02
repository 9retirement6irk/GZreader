"""A private practice room. Computer moves go through the same rules as human moves."""
import random
import time
from collections import Counter

from . import tables, play
from . import tables_checkers, tables_dotsandboxes, tables_fivedice, tables_fourinarow
from . import tables_propertylane, tables_rummy, tilegames

RNG = random.SystemRandom()


def player(db):
    with db.lock:
        # A non-login player, its own host so it is never in anyone's guest picker.
        row = db.one("SELECT user_id FROM guests WHERE host = user_id")
        if row:
            bot = row["user_id"]
        else:
            bot = db.run("INSERT INTO users (username,display_name,created) VALUES (?,?,?)",
                         ("~guest~computer", "Computer", int(time.time()))).lastrowid
            db.run("INSERT INTO guests (user_id,host,name,last_used) VALUES (?,?,?,?)",
                   (bot, bot, "Computer", int(time.time())))
        return bot


def create(hub, me, kind, mode="versus", theme=None):
    if not kind:
        return None, "bad_kind"
    if kind.KIND == "wordcoop":
        mode = "team"
    elif kind.KIND not in ("sharedcross", "sharedhive"):
        mode = "versus"
    db = hub.db
    with db.lock:
        bot = player(db)
        setup = dict(kind.setup(2) if getattr(kind, "SEAT_CHOICES", None) else kind.setup(), seats=2)
        setup = tables.with_theme(kind.KIND, setup, theme, hub, me)
        game, why = hub.games.create(me, kind.KIND, [bot], setup, me if kind.TURNS else None, computer=mode)
    if game:
        if tables.is_table(kind.KIND):
            tables.begin(hub, game)
        game = advance(hub, game)
    return game, why


def four(grid, seat):
    options = {}
    for col in range(7):
        row = tables_fourinarow.lowest(grid, col)
        if row is None:
            continue
        options[col] = -abs(3 - col)
        for player in (1 - seat, seat):
            grid[row][col] = player
            if tables_fourinarow.lines_through(grid, row, col):
                options[col] = 20 if player == seat else 10
        grid[row][col] = None
    return "drop:%d" % max(options, key=options.get)


def dots(s, rules):
    moves = []
    for way in ("h", "v"):
        for row, line in enumerate(s[way]):
            for col, owner in enumerate(line):
                if owner is not None:
                    continue
                counts = [sum(bool(rules.drawn(s, *side)) for side in tables_dotsandboxes.sides(r, c))
                          for r, c in tables_dotsandboxes.beside(way, row, col, s["cols"], s["rows"])]
                moves.append((3 * counts.count(3) - counts.count(2), RNG.random(), "%s:%d:%d" % (way, row, col)))
    return max(moves)[2]


def table_move(k, s, seat=1):
    rules = tables.GAMES[k]
    if k == "fivedice":
        dice = s["dice"]
        if not s["rolls"]:
            return "roll", []
        boxes = [b for b in tables_fivedice.BOXES if b not in s["cards"][seat]]
        points = lambda b: tables_fivedice.score(b, dice)
        box = max(boxes, key=points)
        if s["rolls"] < 3 and len(set(dice)) > 1 and points(box) < 24:
            keep = max(dice, key=lambda d: (dice.count(d), d))
            return "roll", [i for i, v in enumerate(dice) if v == keep]
        return "score:" + box, None
    if k == "fourinarow":
        return four(s["grid"], seat), None
    if k == "dotsandboxes":
        return dots(s, rules), None
    if k == "checkers":
        return RNG.choice(["m:%d%d:%d%d" % (r, c, y, x) for (r, c), moves in tables_checkers.legal(s).items()
                           for y, x, taken in moves]), None
    if k == "mahjongturns":
        return "pair", list(RNG.choice(tilegames.pairs_now(s["game"]["tiles"])))
    if k == "propertylane":
        if s["debts"]:
            return "bust", None
        if s["step"] == "buy" and s["cash"][seat] < tables_propertylane.BOARD[s["pos"][seat]]["price"]:
            return "pass", None
        return s["step"], None
    if k == "tripoly":
        return rules.computer(s, seat), None
    if k == "rummy":
        if "drawn" not in s:
            return ("deck" if s["deck"] else "pile"), None
        def cost(card):
            hand = list(s["hands"][seat])
            hand.remove(card)
            return tables_rummy.best(hand)[0]
        return "drop:" + min(rules.discards(s), key=cost), None
    if k == "sharedhive":
        game = s["game"]
        return "add", [min((w for w in game["words"] if w not in game["found"]), key=len)]
    if k in ("sharedcross", "crossrace"):
        i = rules.current(s, seat)
        return "solve:%d" % i, [s["puzzle"]["words"][i]["word"]]
    if k in ("wordrace", "wordcoop"):
        p = s["puzzle"]
        w = RNG.choice([w for w in p["words"] if w["word"] not in s["claims"]])
        start = (w["y"] - 1) * p["size"] + w["x"] - 1
        return "claim", [start, start + (len(w["word"]) - 1) * (w["dx"] + w["dy"] * p["size"])]
    if k == "categoryrush":
        if s["phase"] != "write":
            return "ready", None
        from .computer_words import answers
        return "done", answers(rules.letter(s), rules.cats(s))
    # The visible cards only, including suit and player selection.
    view = rules.view(s, seat, ["Player", "Computer"])
    cards = [c["act"] for a in view["areas"] for c in a.get("cards", []) if c.get("act")]
    return RNG.choice(cards or [b["id"] for b in view["buttons"] if b["id"] != "change"]), None


def tiles_move(view, words):
    """Try short words through an existing letter, checking all crosses."""
    board, rack = list(view["board"]), Counter(view["rack"])
    anchors = [i for i, t in enumerate(board) if t != "."]
    RNG.shuffle(anchors)
    best, points = None, 0
    # Bounded search. A blank stands in for a missing letter.
    for anchor in anchors[:18] or [112]:
        for step in (1, 15):
            for offset in range(3):
                start = anchor - offset * step
                if start < 0 or (step == 1 and start // 15 != anchor // 15):
                    continue
                def extend(i, left, tiles):
                    nonlocal best, points
                    if i >= 225 or (step == 1 and i // 15 != start // 15) or i > start + 2 * step:
                        return
                    if board[i] != ".":
                        extend(i + step, left, tiles)
                        return
                    for letter in left:
                        if not left[letter]:
                            continue
                        for ch in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ" if letter == "?" else [letter]):
                            placed = tiles + [dict(i=i + 1, l=ch, blank=letter == "?")]
                            got, _, _ = play.WordTiles.check(board, placed, words)
                            if got and got["score"] > points:
                                best, points = placed, got["score"]
                            if len(placed) < 2:
                                left[letter] -= 1
                                extend(i + step, left, placed)
                                left[letter] += 1
                extend(start, rack, [])
        if best:
            break
    return ("play", {"tiles": best}) if best else ("pass", {})


def classic(hub, game, bot):
    k, g = game["kind"], hub.games
    rule = play.rules(k)
    game = dict(game, my_keep=g.keep_of(game["id"], bot))
    events = play.all_events(g, game["id"], game["seq"], bot)
    extra = play.extra(hub, rule)
    view = rule.view(game, events, bot, {}, **extra)
    if view.get("over"):
        return None
    if k == "bingo":
        if view["can_ready"]:
            return "ready", {}
        room = rule.replay(game, events)
        for line in range(1, len(rule.LINES) + 1):
            if rule.good_claim(game, room, bot, line):
                return "claim", {"line": line}
    if k == "battleship" and not view["placed"]:
        return "fleet", {"fleet": rule.random(RNG.getrandbits(64))}
    if k == "wordguess":
        bank = play.solo.data()["five_letters"]
        if view["choose"]:
            return "word", {"word": RNG.choice(bank)}
        if view["can_guess"] and (view["their_done"] or len(view["rows"]) < len(view["their_rows"])):
            possible = [w for w in bank if all(play.hubgames.match_marks(w, row["word"]) == row["marks"] for row in view["rows"])]
            return "guess", {"word": RNG.choice(possible or bank)}
    if not view.get("my_turn"):
        return None
    if k == "mancala":
        return "move", {"pit": max(view["moves"], key=lambda p: (view["pits"][p-1] == 7-p, view["pits"][p-1]))}
    if k == "mosaic":
        board = rule.replay(game, events)["g"]
        player = board["players"][board["turn"] - 1]
        options = [(row, src, color) for src in range(6) for color in range(1, 6) if rule.count(board, src, color)
                   for row in range(6) if rule.fits(player, color, row)]
        row, src, color = min(options, key=lambda m: (m[0] == 0, abs(m[0] - rule.count(board, m[1], m[2]))))
        return "move", {"from": src, "kind": color, "row": row}
    if k == "battleship":
        return "move", {"at": RNG.choice([i+1 for i, cell in enumerate(view["out"]) if cell == "."])}
    if k == "hangman":
        return "move", {"letter": next(ch for ch in "ETAOINSHRDLUCMFPGWYBVKXJQZ" if ch not in view["tried"])}
    if k == "wordtiles":
        return tiles_move(view, extra["words"])


def advance(hub, game):
    """Run forced turns on demand. No background worker or client-side bot state."""
    mode = game["setup"].get("computer")
    if game["kind"] == "challenge" or mode not in ("team", "versus") or game["state"] == "over" or len(game["players"]) != 2:
        return game
    gid, kind = game["id"], game["kind"]
    db, g = hub.db, hub.games
    with db.lock:
        game = g.game(gid)
        bot = game["players"][1]
        if not db.one("SELECT 1 FROM guests WHERE user_id = ? AND host = user_id", (bot,)):
            return game
        now = int(time.time())
        for _ in range(32):
            if game["state"] == "over":
                break
            if tables.is_table(kind):
                tables.settle(hub, gid, now)
                saved = tables.load(db, gid)
                if saved is None:
                    break
                state, rev, _ = saved
                if 1 not in tables.GAMES[kind].waits(state):
                    break
                if kind == "wordcoop":
                    # Answer once per human find. Reading or resuming the room never starts a timer.
                    claims = list(state["claims"].values())
                    if claims.count(1) >= claims.count(0):
                        break
                elif kind in ("sharedcross", "crossrace", "sharedhive", "wordrace"):
                    scores = state.get("points", [0, 0])
                    if mode == "team":
                        if scores[1] >= scores[0]:
                            break
                    else:
                        # A room resumed after a pause owes at most one answer.
                        if now - state.get("last_computer", game["created"]) < (18 if kind == "wordrace" else 35):
                            break
                name, pick = table_move(kind, state)
                with tables.Whole(db) as whole:
                    why = tables.move(hub, gid, bot, name, dict(rev=rev, pick=pick), now)
                    whole.undo = bool(why)
            else:
                if kind == "hangman" and now < game["updated"] + 2:
                    break
                play.follow(g, gid, bot)
                game = g.game(gid)
                if game["state"] == "over":
                    break
                move = classic(hub, game, bot)
                if not move:
                    break
                events = play.all_events(g, gid, game["seq"], bot)
                rule = play.rules(kind)
                event, why = rule.act(move[0], game, events, bot, move[1], **play.extra(hub, rule))
                if event:
                    why = play.post(g, game, bot, event)
            game = g.game(gid)
            if why:
                hub.log("computer: %s declined move (%s)" % (kind, why))
                break
        return game
