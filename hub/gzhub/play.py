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
        other = name_of(names, next((p for p in room["players"][:2] if p != me), None)) if len(room["players"]) >= 2 else "someone"
        if room["broken"]:
            status = "A move in this game doesn't follow GZreader's rules. Update GZreader on every device and start again."
        elif room["resigned"] is not None:
            status = ("You gave up. %s wins." % other) if room["resigned"] == me else ("%s gave up. You win!" % name_of(names, room["resigned"]))
        elif over:
            status = "The game is over: you %d, %s %d. %s" % (pits[6], other, pits[13], "You win!" if winner == 1 else "%s wins." % other if winner == 2 else "A draw.")
        elif not seat:
            status = "You can join this game." if not full else "You're watching this game."
        elif not full:
            status = "Waiting for someone to join. Anyone on the hub can join from their Kindle or this page."
        else:
            status = "Your turn: tap one of your pits." if my_turn else "Waiting for %s." % other
        return {"status": status, "may_resign": bool(seat) and full and not over, "pits": pits, "seat": seat, "my_turn": my_turn, "moves": moves, "over": over, "winner": winner,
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
    def act(name, game, events, me, data):
        if name == "move":
            return Mancala.move(game, events, me, data)
        if name == "resign":
            return Mancala.resign(game, events, me)
        return None, "not_found"

    @staticmethod
    def follow(game, events, me):
        return None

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



# ---------------------------------------------------------------- Hangman (gzreader_hangman.lua, gzreader_hangmanroom.lua)
SHIP_NAMES = {1: "Carrier", 2: "Battleship", 3: "Cruiser", 4: "Submarine", 5: "Destroyer"}


class Hangman:
    """Whoever starts the game chooses the word (kind `word`, body {len, gaps}, the hub keeping where each letter
    stands); the others guess a letter a turn (a move {l}, the hub writing where it stands into `found`). Six wrong
    letters and the chooser wins; whoever finishes the word wins. Two to four play."""
    KIND, TITLE, RULES, SEATS, TURNS = "hangman", "Hangman", 1, 4, False
    MISSES, MIN, MAX = 6, 3, 24

    @staticmethod
    def setup():
        return {"rules": Hangman.RULES, "seats": Hangman.SEATS}

    @staticmethod
    def clean(text):
        """The word as it's played (capitals, single spaces), or None and why."""
        if not isinstance(text, str):
            return None, "short"
        word = " ".join(text.upper().split())
        if re.search(r"[^A-Z ]", word):
            return None, "letters"
        if len(word) > Hangman.MAX:
            return None, "long"
        if len(word.replace(" ", "")) < Hangman.MIN:
            return None, "short"
        return word, None

    @staticmethod
    def keep(word):
        out = {}
        for i, letter in enumerate(word, 1):
            if letter != " ":
                out.setdefault(letter, []).append(i)
        return out

    @staticmethod
    def from_keep(kept, n):
        if not isinstance(kept, dict) or not isinstance(n, int):
            return None
        at = {}
        for letter, places in kept.items():
            if not (isinstance(letter, str) and re.fullmatch(r"[A-Z]", letter) and isinstance(places, list)):
                return None
            for p in places:
                if number(p) is None or not 1 <= p <= n or p in at:
                    return None
                at[p] = letter
        return "".join(at.get(i, " ") for i in range(1, n + 1))

    @staticmethod
    def new(n, gaps):
        show = ["_"] * n
        for p in gaps if isinstance(gaps, list) else []:
            if number(p) is not None and 1 <= p <= n:
                show[p - 1] = " "
        return {"len": n, "show": show, "tried": "", "misses": 0, "over": False}

    @staticmethod
    def apply(g, letter, places):
        if g["over"] or not (isinstance(letter, str) and re.fullmatch(r"[A-Z]", letter)) or letter in g["tried"]:
            return None
        good = [p for p in (places if isinstance(places, list) else []) if number(p) is not None and 1 <= p <= g["len"] and g["show"][p - 1] == "_"]
        good = list(dict.fromkeys(good))
        g["tried"] += letter
        out = {"letter": letter, "hit": bool(good), "places": good}
        if good:
            for p in good:
                g["show"][p - 1] = letter
            if "_" not in g["show"]:
                g["over"] = out["won"] = True
        else:
            g["misses"] += 1
            if g["misses"] >= Hangman.MISSES:
                g["over"] = out["lost"] = True
        return out

    @staticmethod
    def replay(game, events):
        room = {"players": list(game["players"]), "g": None, "winner": None, "resigned": None, "broken": False, "closed": False, "lines": []}
        for e in events:
            by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
            over = room["winner"] is not None or room["resigned"] is not None or room["closed"]
            if e.get("kind") == "join" and by not in room["players"]:
                room["players"].append(by)
            elif e.get("kind") == "word" and by == game["by"] and room["g"] is None:
                n = number(body.get("len"))
                if n is not None and Hangman.MIN <= n <= Hangman.MAX:
                    room["g"] = Hangman.new(n, body.get("gaps"))
                else:
                    room["broken"] = True
            elif e.get("kind") == "move" and room["g"] and not room["broken"] and not over and by != game["by"]:
                what = Hangman.apply(room["g"], body.get("l"), body.get("found"))
                if what:
                    room["lines"].append((e.get("seq"), by, what, room["g"]["misses"]))
                    if what.get("won"):
                        room["winner"] = by
                    if what.get("lost"):
                        room["winner"] = game["by"]
                else:
                    room["broken"] = True
            elif e.get("kind") == "closed":
                room["closed"] = True
            elif e.get("kind") == "resign" and room["resigned"] is None and room["winner"] is None:
                room["resigned"] = by
        return room

    @staticmethod
    def guessers(game, room):
        return [p for p in room["players"] if p != game["by"]]

    @staticmethod
    def next(game, room):
        guessers = Hangman.guessers(game, room)
        if not guessers:
            return None
        return game["turn"] if game["turn"] in guessers else guessers[0]

    @staticmethod
    def after(game, room, who):
        guessers = Hangman.guessers(game, room)
        return guessers[(guessers.index(who) + 1) % len(guessers)] if who in guessers else guessers[0]

    @staticmethod
    def is_over(game, room):
        return room["winner"] is not None or room["resigned"] is not None or room["closed"] or game["state"] == "over"

    @staticmethod
    def word(game, room, me):
        if not room["g"]:
            return None
        kept = (game.get("kept") or {}).get(str(game["by"])) if game["state"] == "over" else None
        if kept is None and me == game["by"]:
            kept = game.get("my_keep")
        return Hangman.from_keep(kept, room["g"]["len"]) if kept else None

    @staticmethod
    def my_turn(game, room, me):
        return (room["g"] is not None and not room["broken"] and not Hangman.is_over(game, room) and me != game["by"]
                and Hangman.next(game, room) == me)

    @staticmethod
    def view(game, events, me, names):
        room, by = Hangman.replay(game, events), game["by"]
        g, over, chooser = room["g"], Hangman.is_over(game, room), me == by
        word = Hangman.word(game, room, me)
        said = (" The word was %s." % word) if word and over else ""
        if room["resigned"] is not None:
            status = ("You gave up." if room["resigned"] == me else "%s gave up." % name_of(names, room["resigned"])) + said
        elif room["winner"] is not None:
            if room["winner"] == by:
                status = ("Six wrong letters: nobody guessed your word. You win!" if chooser else "Six wrong letters. %s wins." % name_of(names, by)) + said
            elif room["winner"] == me:
                status = "You finished the word. You win!" + said
            else:
                status = "%s finished the word and wins." % name_of(names, room["winner"]) + said
        elif over:
            status = "The game is over." + said
        elif room["broken"]:
            status = "This game can't go on here."
        elif g is None:
            status = "Choose the word for the others to guess." if chooser else "%s is choosing the word." % name_of(names, by)
        elif not Hangman.guessers(game, room):
            status = "Waiting for someone to join and guess."
        elif Hangman.my_turn(game, room, me):
            status = "Your turn: guess a letter."
        elif chooser:
            status = "Your word. %s guesses." % name_of(names, Hangman.next(game, room))
        else:
            status = "%s's turn to guess." % name_of(names, Hangman.next(game, room))
        lines = []
        for seq, who, what, misses in room["lines"][-12:]:
            yours = who == me
            if what["hit"]:
                n = len(what["places"])
                text = ("%s: yes, %s." % (what["letter"], "one" if n == 1 else "%d of them" % n)) if yours else \
                    ("%s guessed %s: yes, %s." % (name_of(names, who), what["letter"], "one" if n == 1 else "%d of them" % n))
            else:
                left = Hangman.MISSES - misses
                text = ("%s: not in the word." % what["letter"]) if yours else ("%s guessed %s: not in the word." % (name_of(names, who), what["letter"]))
                if left > 0:
                    text += " " + ("One wrong letter left." if left == 1 else "%d wrong letters left." % left)
            lines.append({"seq": seq, "text": text})
        wrong = [l for l in (g["tried"] if g else "") if l not in (g["show"] if g else [])]
        return {"status": status, "chooser": chooser, "seat": me in room["players"] or None, "full": len(room["players"]) >= 2,
                "over": over, "winner": room["winner"], "broken": room["broken"], "resigned": room["resigned"],
                "chosen": g is not None, "show": "".join(g["show"]) if g else "", "tried": g["tried"] if g else "",
                "wrong": "".join(wrong), "misses": g["misses"] if g else 0, "max": Hangman.MISSES, "word": word,
                "my_turn": Hangman.my_turn(game, room, me), "choose": chooser and g is None and not over,
                "may_resign": me in room["players"] and not over and (chooser or len(Hangman.guessers(game, room)) <= 1),
                "lines": lines}

    @staticmethod
    def act(name, game, events, me, data):
        room = Hangman.replay(game, events)
        if me not in room["players"]:
            return None, "not_playing"
        if Hangman.is_over(game, room):
            return None, "over"
        if name == "word":
            if me != game["by"] or room["g"] is not None:
                return None, "bad_move"
            word, why = Hangman.clean(data.get("word"))
            if not word:
                return None, "word_" + why
            return {"kind": "word", "body": {"len": len(word), "gaps": [i for i, ch in enumerate(word, 1) if ch == " "]},
                    "keep": Hangman.keep(word)}, None
        if name == "move":
            letter = data.get("letter")
            if room["broken"] or room["g"] is None or me == game["by"]:
                return None, "bad_move"
            if not Hangman.my_turn(game, room, me):
                return None, "not_your_turn"
            if not (isinstance(letter, str) and re.fullmatch(r"[A-Z]", letter)) or letter in room["g"]["tried"]:
                return None, "bad_move"
            return {"kind": "move", "body": {"l": letter}, "probe": {"of": game["by"], "key": letter},
                    "turn": Hangman.after(game, room, me)}, None
        if name == "resign":
            if not (me == game["by"] or len(Hangman.guessers(game, room)) <= 1):
                return None, "bad_move"
            return {"kind": "resign", "body": {"by": me}, "over": {"winner": 0 if me == game["by"] else game["by"], "resigned": me}}, None
        return None, "not_found"

    @staticmethod
    def follow(game, events, me):
        room = Hangman.replay(game, events)
        if room["winner"] is not None and game["state"] != "over":
            return {"kind": "end", "body": {"winner": room["winner"]}, "over": {"winner": room["winner"], "misses": room["g"]["misses"] if room["g"] else 0}}
        first = (Hangman.guessers(game, room) or [None])[0]
        if (me == game["by"] and room["g"] and first and game["turn"] is None and room["g"]["tried"] == ""
                and not Hangman.is_over(game, room) and not room["broken"]):
            return {"kind": "move", "body": {"start": True}, "turn": first}
        return None


def hangman_glance(game, events):
    room = Hangman.replay(game, events)
    out = {"show": "".join(room["g"]["show"]) if room["g"] else None, "misses": room["g"]["misses"] if room["g"] else 0}
    if Hangman.is_over(game, room):
        out["winner"] = room["winner"] or 0
    return out


Hangman.glance = staticmethod(hangman_glance)
Hangman.quiet = staticmethod(lambda e: e.get("kind") == "move" and isinstance(e.get("body"), dict) and e["body"].get("start") is True)
KIND_RULES["hangman"] = Hangman


# ---------------------------------------------------------------- Battleship (gzreader_battleship.lua, gzreader_battleshiproom.lua)
class Battleship:
    """A ten-by-ten sea each, five ships. Each player's fleet goes to the hub to keep (kind `fleet`, the keep {square:
    ship}); a shot is a move {at}, the hub writing what it found there into `found`. Whoever starts fires first, once
    both fleets are placed. The shot that sinks the last ship ends the game."""
    KIND, TITLE, RULES, SEATS, TURNS = "battleship", "Battleship", 1, 2, True
    SHIPS = ((1, 5), (2, 4), (3, 3), (4, 3), (5, 2))
    SIZE = dict(SHIPS)

    @staticmethod
    def setup():
        return {"rules": Battleship.RULES, "seats": Battleship.SEATS}

    @staticmethod
    def name(cell):
        return "%s%d" % ("ABCDEFGHIJ"[(cell - 1) % 10], (cell - 1) // 10 + 1) if number(cell) is not None and 1 <= cell <= 100 else None

    @staticmethod
    def random(seed):
        import random as random_
        rng, taken, fleet = random_.Random(seed), set(), []
        for ship, size in Battleship.SHIPS:
            while True:
                down = rng.random() < 0.5
                row, col = rng.randint(1, 11 - size if down else 10), rng.randint(1, 10 if down else 11 - size)
                cells = [(row - 1 + (k if down else 0)) * 10 + col + (0 if down else k) for k in range(size)]
                if not taken.intersection(cells):
                    break
            taken.update(cells)
            fleet.append({"id": ship, "cells": cells})
        return fleet

    @staticmethod
    def valid(fleet):
        if not isinstance(fleet, list) or len(fleet) != len(Battleship.SHIPS):
            return False
        seen, taken = set(), set()
        for ship in fleet:
            if not (isinstance(ship, dict) and isinstance(ship.get("cells"), list)):
                return False
            size = Battleship.SIZE.get(number(ship.get("id")))
            if not size or ship["id"] in seen or len(ship["cells"]) != size:
                return False
            seen.add(ship["id"])
            cells = sorted(ship["cells"])
            for c in cells:
                if Battleship.name(c) is None or c in taken:
                    return False
                taken.add(c)
            step = cells[1] - cells[0]
            if step not in (1, 10) or any(b - a != step for a, b in zip(cells, cells[1:])):
                return False
            if step == 1 and len({(c - 1) // 10 for c in cells}) != 1:
                return False
        return True

    @staticmethod
    def from_keep(kept):
        if not isinstance(kept, dict):
            return None
        by = {}
        for key, ship in kept.items():
            if not (isinstance(key, str) and key.isdigit()) or number(ship) not in Battleship.SIZE:
                return None
            by.setdefault(ship, []).append(int(key))
        fleet = [{"id": ship, "cells": sorted(by.get(ship, []))} for ship, _size in Battleship.SHIPS]
        return fleet if Battleship.valid(fleet) else None

    @staticmethod
    def sea():
        return {"s": ["."] * 100, "count": 0, "down": 0}

    @staticmethod
    def mark(sea, cell, ship):
        if Battleship.name(cell) is None or sea["s"][cell - 1] != ".":
            return None
        ship = number(ship) if not isinstance(ship, str) or not ship.isdigit() else int(ship)
        hits = lambda i: sum(1 for ch in sea["s"] if ch == str(i))  # noqa: E731
        hit = ship in Battleship.SIZE and hits(ship) < Battleship.SIZE[ship]
        sea["count"] += 1
        sea["s"][cell - 1] = str(ship) if hit else "o"
        if not hit:
            return {"cell": cell, "hit": False}
        out = {"cell": cell, "hit": True}
        if hits(ship) >= Battleship.SIZE[ship]:
            sea["down"] += 1
            out.update(sunk=True, ship=ship, won=sea["down"] >= len(Battleship.SHIPS))
        return out

    @staticmethod
    def replay(game, events):
        room = {"players": list(game["players"]), "seas": {1: Battleship.sea(), 2: Battleship.sea()}, "ready": set(game.get("keepers") or []),
                "winner": None, "resigned": None, "broken": False, "closed": False, "lines": []}
        for e in events:
            by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
            if e.get("kind") == "join" and by not in room["players"]:
                room["players"].append(by)
            elif e.get("kind") == "fleet":
                room["ready"].add(by)
            elif e.get("kind") == "move" and not room["broken"] and room["resigned"] is None and room["winner"] is None:
                seat = next((i + 1 for i, p in enumerate(room["players"][:2]) if p == by), None)
                what = Battleship.mark(room["seas"][seat], number(body.get("at")), body.get("found")) if seat else None
                if what:
                    room["lines"].append((e.get("seq"), by, what))
                    if what.get("won"):
                        room["winner"] = by
                else:
                    room["broken"] = True
            elif e.get("kind") == "closed":
                room["closed"] = True
            elif e.get("kind") == "resign" and room["resigned"] is None and room["winner"] is None:
                room["resigned"] = by
        return room

    @staticmethod
    def seat(room, me):
        return next((i + 1 for i, p in enumerate(room["players"][:2]) if p == me), None)

    @staticmethod
    def other(room, me):
        seat = Battleship.seat(room, me)
        if seat:
            return room["players"][2 - seat] if len(room["players"]) >= 2 else None
        return room["players"][0] if room["players"] else None

    @staticmethod
    def state_of(game, room, me):
        seat = Battleship.seat(room, me) or 1
        other = Battleship.other(room, me)
        over = room["winner"] is not None or room["resigned"] is not None or room["closed"] or game["state"] == "over"
        placed = me in room["ready"]
        their_ready = other is not None and other in room["ready"]
        my_turn = (placed and their_ready and not over and not room["broken"] and len(room["players"]) >= 2
                   and game["turn"] == me and Battleship.seat(room, me) is not None)
        return seat, other, over, placed, their_ready, my_turn

    @staticmethod
    def view(game, events, me, names):
        room = Battleship.replay(game, events)
        seat, other, over, placed, their_ready, my_turn = Battleship.state_of(game, room, me)
        out, back = room["seas"][seat], room["seas"][3 - seat]
        theirs = name_of(names, other) if other is not None else None
        if room["resigned"] is not None:
            status = ("You gave up. %s wins." % theirs) if room["resigned"] == me else ("%s gave up. You win!" % theirs)
        elif room["winner"] is not None:
            status = ("You sank %s's whole fleet in %d shots. You win!" % (theirs, out["count"])) if room["winner"] == me else ("%s sank your whole fleet. %s wins." % (theirs, theirs))
        elif over:
            status = "The game is over."
        elif room["broken"]:
            status = "This game can't go on here."
        elif not Battleship.seat(room, me):
            status = "You can join this game." if len(room["players"]) < 2 else "You're watching this game."
        elif not placed:
            status = "Place your fleet: shuffle it till you like it, then put it to sea."
        elif len(room["players"]) < 2:
            status = "Waiting for someone to join. Anyone on the hub can join from their Kindle or this page."
        elif not their_ready:
            status = "%s is placing their fleet." % theirs
        else:
            status = "Your turn: fire at a square of %s's sea." % theirs if my_turn else "%s's turn." % theirs
        mine = Battleship.from_keep(game.get("my_keep"))
        kept = game.get("kept") or {}
        revealed = Battleship.from_keep(kept.get(str(other))) if over and other is not None else None
        ships = {}
        for ship in mine or []:
            for c in ship["cells"]:
                ships[c] = ship["id"]
        shown = {}
        for ship in revealed or []:
            for c in ship["cells"]:
                shown[c] = ship["id"]
        lines = []
        for seq, who, what in room["lines"][-12:]:
            at = Battleship.name(what["cell"])
            yours = who == me
            if not what["hit"]:
                text = ("%s: a miss." % at) if yours else ("%s fired at %s: a miss." % (name_of(names, who), at))
            elif what.get("sunk"):
                text = ("%s: a hit. You sank their %s!" % (at, SHIP_NAMES[what["ship"]])) if yours else ("%s fired at %s and sank your %s." % (name_of(names, who), at, SHIP_NAMES[what["ship"]]))
            else:
                text = ("%s: a hit!" % at) if yours else ("%s fired at %s: a hit." % (name_of(names, who), at))
            lines.append({"seq": seq, "text": text})
        last = room["lines"][-1] if room["lines"] else None
        return {"status": status, "seat": Battleship.seat(room, me), "full": len(room["players"]) >= 2, "over": over,
                "winner": None if room["winner"] is None else (1 if room["winner"] == me else 2), "resigned": room["resigned"],
                "broken": room["broken"], "placed": placed, "their_ready": their_ready, "my_turn": my_turn,
                # (each square: the ship of yours there (0: water), and what their shot found ("o", a ship's number, "."))
                "mine": [ships.get(c, 0) for c in range(1, 101)], "back": "".join(back["s"]),
                # (your shots at their sea, and once it's over the ships that were left)
                "out": "".join(out["s"]), "revealed": [shown.get(c, 0) for c in range(1, 101)] if revealed else None,
                "down": out["down"], "lost": back["down"], "shots": out["count"],
                "last": {"cell": last[2]["cell"], "mine": last[1] == me} if last else None,
                "may_resign": Battleship.seat(room, me) is not None and len(room["players"]) >= 2 and not over,
                "lines": lines}

    @staticmethod
    def act(name, game, events, me, data):
        room = Battleship.replay(game, events)
        seat, other, over, placed, their_ready, my_turn = Battleship.state_of(game, room, me)
        if Battleship.seat(room, me) is None:
            return None, "not_playing"
        if over:
            return None, "over"
        if name == "fleet":
            if placed:
                return None, "kept_already"
            fleet = data.get("fleet")
            if not Battleship.valid(fleet):
                return None, "bad_move"
            return {"kind": "fleet", "body": {"ships": len(fleet)},
                    "keep": {str(c): ship["id"] for ship in fleet for c in ship["cells"]}}, None
        if name == "move":
            cell = number(data.get("at"))
            if len(room["players"]) < 2:
                return None, "waiting"
            if room["broken"]:
                return None, "over"
            if not placed or not their_ready:
                return None, "no_keep"
            if not my_turn:
                return None, "not_your_turn"
            if Battleship.name(cell) is None or room["seas"][seat]["s"][cell - 1] != ".":
                return None, "bad_move"
            return {"kind": "move", "body": {"at": cell}, "probe": {"of": other, "key": str(cell)}, "turn": other}, None
        if name == "resign":
            return {"kind": "resign", "body": {"by": me}, "over": {"winner": other or 0, "resigned": me}}, None
        return None, "not_found"

    @staticmethod
    def follow(game, events, me):
        room = Battleship.replay(game, events)
        if room["winner"] is not None and game["state"] != "over":
            seat = next((i + 1 for i, p in enumerate(room["players"][:2]) if p == room["winner"]), 1)
            return {"kind": "end", "body": {"winner": room["winner"]}, "over": {"winner": room["winner"], "shots": room["seas"][seat]["count"]}}
        return None


def battleship_glance(game, events):
    room = Battleship.replay(game, events)
    out = {"scores": {str(p): sum(1 for ch in room["seas"][i + 1]["s"] if ch.isdigit()) for i, p in enumerate(room["players"][:2])}}
    if room["winner"] is not None or room["resigned"] is not None or game["state"] == "over":
        out["winner"] = room["winner"] or 0
        if room["resigned"] is not None:
            out["winner"] = next((p for p in room["players"][:2] if p != room["resigned"]), 0)
    return out


Battleship.glance = staticmethod(battleship_glance)
KIND_RULES["battleship"] = Battleship


# ---------------------------------------------------------------- Bingo (gzreader_bingo.lua, gzreader_bingoroom.lua)
class Bingo:
    """The hub calls the balls (from the deck it keeps, a ball every few seconds once someone starts it). Each card
    comes from the hub's seed for the room and the player's number on the hub, so every Kindle and this page work
    out every card the same. A line of five daubed is a claim (kind `claim`, body {line}); the first good one wins."""
    KIND, TITLE, RULES, SEATS, TURNS, EVERY, BALLS = "bingo", "Bingo", 1, 12, False, 8, 75
    LINES = ([[r * 5 + c for c in range(1, 6)] for r in range(5)] + [[c + 5 * r for r in range(5)] for c in range(1, 6)]
             + [[1, 7, 13, 19, 25], [5, 9, 13, 17, 21]])

    @staticmethod
    def setup():
        return {"rules": Bingo.RULES, "deck": {"size": Bingo.BALLS}, "draw": "any", "every": Bingo.EVERY}

    @staticmethod
    def rng(seed):
        state = 0
        for byte in seed.encode():
            state = (state * 31 + byte) % 2147483647
        if state == 0:
            state = 1
        for _i in range(4):
            state = (state * 16807) % 2147483647
        box = [state]

        def pick(n):
            box[0] = (box[0] * 16807) % 2147483647
            return box[0] % n + 1
        return pick

    @staticmethod
    def card(seed, user):
        """Player `user`'s card in a room with hub seed `seed`: 25 numbers, row by row, 0 in the middle (Room.card)."""
        pick, card = Bingo.rng("card:hub:%s:%s" % (seed, user)), [0] * 25
        for col in range(1, 6):
            pool = [(col - 1) * 15 + n for n in range(1, 16)]
            for row in range(1, 6):
                card[(row - 1) * 5 + col - 1] = pool.pop(pick(len(pool)) - 1)
        card[12] = 0
        return card

    @staticmethod
    def ball(n):
        return "%s %d" % ("BINGO"[(n - 1) // 15], n)

    @staticmethod
    def replay(game, events):
        room = {"players": list(game["players"]), "calls": [], "winner": None, "won_at": None, "closed": False, "lines": [], "every": game["setup"].get("every")}
        for e in events:
            by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
            if e.get("kind") == "draw":
                for n in body.get("items") if isinstance(body.get("items"), list) else []:
                    if number(n) is not None and 1 <= n <= Bingo.BALLS and n not in room["calls"]:
                        room["calls"].append(n)
            elif e.get("kind") == "join" and by not in room["players"]:
                room["players"].append(by)
            elif e.get("kind") == "claim" and room["winner"] is None:
                good = Bingo.good_claim(game, room, by, number(body.get("line")))
                if good:
                    room["winner"], room["won_at"] = by, len(room["calls"])
                room["lines"].append((e.get("seq"), by, good))
            elif e.get("kind") == "settings" and number(body.get("every")):
                room["every"] = body["every"]
            elif e.get("kind") == "closed":
                room["closed"] = True
        result = game.get("result") if isinstance(game.get("result"), dict) else {}
        if room["winner"] is None and number(result.get("winner")):
            room["winner"], room["won_at"] = result["winner"], number(result.get("calls"))
        return room

    @staticmethod
    def good_claim(game, room, user, line):
        if line is None or not 1 <= line <= len(Bingo.LINES) or user not in room["players"]:
            return False
        card = Bingo.card(game["hub_seed"], user)
        return all(card[sq - 1] == 0 or card[sq - 1] in room["calls"] for sq in Bingo.LINES[line - 1])

    @staticmethod
    def view(game, events, me, names):
        room = Bingo.replay(game, events)
        over = room["winner"] is not None or room["closed"] or game["state"] == "over"
        calls, playing = room["calls"], me in room["players"]
        if room["winner"] is not None:
            status = ("BINGO! You won in %d calls." if room["winner"] == me else name_of(names, room["winner"]) + " won, in %d calls.") % (room["won_at"] or len(calls))
        elif over:
            status = "This game is over."
        elif not calls:
            status = (("Start calling when everyone's here: then a ball every %d seconds." % room["every"]) if room["every"] else "Call the first ball when everyone's here.") \
                if len(room["players"]) > 1 else "Waiting for others to join…"
        else:
            status = "Ball %d of %d: %s" % (len(calls), Bingo.BALLS, Bingo.ball(calls[-1]))
        lines = []
        for seq, who, good in room["lines"][-12:]:
            if good:
                text = "BINGO! You won." if who == me else "%s called BINGO." % name_of(names, who)
            else:
                text = "That wasn't a line yet." if who == me else "%s called BINGO, but it wasn't a line. Play on." % name_of(names, who)
            lines.append({"seq": seq, "text": text})
        return {"status": status, "seat": playing or None, "full": len(room["players"]) >= 2, "over": over,
                "winner": room["winner"], "card": Bingo.card(game["hub_seed"], me) if playing else None, "calls": calls,
                "can_call": playing and not over and len(calls) < Bingo.BALLS and (not room["every"] or not calls),
                "call_label": "Call the next ball" if not room["every"] else "Start calling",
                "every": room["every"], "my_turn": False, "may_resign": False, "lines": lines}

    @staticmethod
    def act(name, game, events, me, data):
        room = Bingo.replay(game, events)
        if me not in room["players"]:
            return None, "not_playing"
        if room["winner"] is not None or room["closed"] or game["state"] == "over":
            return None, "over"
        if name == "claim":
            line = number(data.get("line"))
            if not Bingo.good_claim(game, room, me, line):
                return None, "not_a_line"
            return {"kind": "claim", "body": {"line": line}}, None
        if name == "call":
            return {"draw": True}, None
        return None, "not_found"

    @staticmethod
    def follow(game, events, me):
        room = Bingo.replay(game, events)
        if room["winner"] is not None and game["state"] != "over":
            return {"kind": "end", "body": {"winner": room["winner"]}, "over": {"winner": room["winner"], "calls": room["won_at"]}}
        return None


KIND_RULES["bingo"] = Bingo


# ---------------------------------------------------------------- the pages and what their script asks for
ROOM_PATH = re.compile(r"/play/api/(\d+)(?:/([a-z]+))?")
PAGE_PATH = re.compile(r"/play/(\d+)")
WHY = {
    "not_your_turn": "It's not your turn.", "stale": "The board changed. Have another look.", "over": "The game is over.",
    "waiting": "Wait for someone to join.", "bad_move": "That move isn't allowed.", "not_playing": "You're not playing in this game.",
    "full": "That game is full.", "not_found": "There's no such game.", "kind_off": "That game is turned off on this hub.",
    "too_many": "You have too many games going on. Finish one first.", "no_keep": "They're not ready yet.",
    "word_letters": "Only the letters A to Z, and spaces between words.", "word_long": "At most 24 characters.",
    "word_short": "At least 3 letters.", "not_a_line": "That isn't a line of called numbers yet.", "empty": "Every ball has been called.", "kept_already": "That's done already.", "out_of_date": "This page is out of date. Load it again.",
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


def post(g, game, me, event):
    """Put an event a page made on the game's list, as a Kindle would: None, or why not."""
    if event.get("draw"):
        drawn = g.draw(game["id"], me, 1, game["seq"], False)
        return None if drawn[0] is not None or drawn[1] == "auto" else drawn[1]
    seq, why = g.add_event(game["id"], me, game["seq"] if event["kind"] == "move" else None, event["kind"], event.get("body"),
                           turn=event.get("turn"), over=event.get("over"), set_turn="turn" in event,
                           keep=event.get("keep"), probe=event.get("probe"))
    return None if seq is not None else why


def follow(g, game_id, me):
    """What a Kindle does on its own when it sees the game's news (the game ended: the hub is told; the first turn
    given): the page does it too, for whoever is looking."""
    for _i in range(2):
        game = g.game(game_id)
        if not game or me not in game["players"]:
            return
        game = dict(game, my_keep=g.keep_of(game_id, me))
        event = KIND_RULES[game["kind"]].follow(game, all_events(g, game_id, game["seq"], me), me)
        if not event or post(g, game, me, event):
            return


def glance(g, game_id, me):
    """What the hub's lists show of a game (its glance), as a Kindle sends it after its turn."""
    game = g.game(game_id)
    kind = KIND_RULES[game["kind"]]
    if game and me in game["players"] and hasattr(kind, "glance"):
        g.set_glance(game_id, me, kind.glance(game, all_events(g, game_id, game["seq"], me)))


def room_state(hub, game, me):
    g = hub.games
    names = {p["id"]: p["name"] for p in g.people()}
    events = all_events(g, game["id"], game["seq"], me)
    kind = KIND_RULES[game["kind"]]
    view = kind.view(dict(game, my_keep=g.keep_of(game["id"], me)), events, me, names)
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
        if game["state"] != "over" and game["setup"].get("every"):
            g.auto(game_id)  # (a ball the hub owes, before what's asked)
        follow(g, game_id, me)
        game = g.game(game_id)
        after, wait = str(handler.query.get("after") or ""), str(handler.query.get("wait") or "")
        if after.isdigit() and wait.isdigit() and game["state"] != "over":
            g.wait(game_id, int(after), int(wait))
            game = g.game(game_id)
        return handler.json(200, room_state(hub, game, me))
    if part == "join" and not get:
        joined, why = g.join(game_id, me)
        return handler.json(200, room_state(hub, joined, me)) if joined else refuse(why)
    if part and not get:
        events = all_events(g, game_id, game["seq"], me)
        after = number(data.get("after"))
        # (a move on the board the page showed: what came since may only be what changes nothing on it, such as
        # Hangman's first turn given by the chooser's Kindle a moment before)
        if after is None or after > game["seq"] or any(not getattr(kind, "quiet", lambda e: False)(e) for e in events if e["seq"] > after):
            return refuse("stale")
        game = dict(game, my_keep=g.keep_of(game_id, me))
        event, why = kind.act(part, game, events, me, data)
        if not event:
            return refuse(why)
        why = post(g, game, me, event)
        if why:
            return refuse(why)
        follow(g, game_id, me)
        glance(g, game_id, me)
        return handler.json(200, room_state(hub, g.game(game_id), me))
    return refuse("not_found")
