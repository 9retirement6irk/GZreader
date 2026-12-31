"""Playing the games on the hub's own pages (the Play tab): the same rooms the Kindles play in, so a game started on
a Kindle can go on in a browser and the other way round.

A browser plays exactly as a Kindle does: it puts the same events on the game's list (games.Games.add_event), and
every Kindle plays them again with its own rules (gzreader_<game>room.lua). The rules a browser needs are here, in
Python, kept the same as the Kindle's (hub/tests/test_play.py plays games here and has GZreader's own room code,
run with luajit, follow them). The page itself only draws what it's told and sends what was tapped (static/play.js).

Signed-in people play as themselves (their account on the hub, the one their Kindles use). A guest without a Kindle
plays with a link instead (`guest`: /play/guest#<what the link holds>; gzhub/games.py's guest links): no account, and
nothing of the hub but the games they play in or are asked to. The link's secret is after the #, so it never reaches
a server's log; the page sends it with each request (X-GZ-Guest-Link).

People without a Kindle get there with a code instead (`join`: /join, static/join.js): six digits a player made for
the game (on their Kindle, or `code` here), then their own name. Each is then a guest with a link of their own, which
their browser keeps (so /join takes them back to their games, and a later code as the same guest).

At a game's end the page asks, as a Kindle's table does (gzreader_gameagain.lua): Play again, or another game with
the same people (a guest: the same game), or an invite to the game someone made after it (`again`; games.py `next`).
"""
import re
import time

from . import challenges, gameboard, solo, tables
from .solo import data as play_data
from . import games as hubgames  # (not `games`: that's a person's record in the puzzles' functions here)

KIND_RULES = {}
BONUS_SQUARES = {}  # (Word Tiles' bonus squares: filled in below, from boards.py)


def rules(kind):
    return KIND_RULES.get(kind)


def number(value):
    return value if isinstance(value, int) and not isinstance(value, bool) else None


ANYONE = "Anyone on the hub can join from their Kindle or this page."  # (in the table games' "waiting" lines)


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
            elif e.get("kind") == "left":
                # (Leave game: a guesser among several left; the others guess on)
                if by in room["players"]:
                    room["players"].remove(by)
                room["lines"].append((e.get("seq"), by, {"left": True}, room["g"]["misses"] if room["g"] else 0))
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
            if what.get("left"):
                lines.append({"seq": seq, "text": "You left the game." if yours else "%s left the game." % name_of(names, who)})
                continue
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
    out every card the same. A line of five daubed is a claim (kind `claim`, body {line}); the first good one wins.

    A room made now has Ready (`setup.ready`; gzreader_bingoroom.lua): each player says they're ready (kind `ready`)
    in place of Start calling, and the hub calls the first ball once everyone is (games.py's start_if_ready). The
    room's maker sets how often a ball comes (`every`: `every` here, the hub's settings), before and while it's on."""
    KIND, TITLE, RULES, SEATS, TURNS, EVERY, BALLS = "bingo", "Bingo", 1, 12, False, 8, 75
    EVERY_CHOICES = (5, 8, 10, 15, 20, 30, 45, 60)  # (seconds, for the room's maker to choose; the Kindle's are the same)
    LINES = ([[r * 5 + c for c in range(1, 6)] for r in range(5)] + [[c + 5 * r for r in range(5)] for c in range(1, 6)]
             + [[1, 7, 13, 19, 25], [5, 9, 13, 17, 21]])

    @staticmethod
    def setup():
        return {"rules": Bingo.RULES, "deck": {"size": Bingo.BALLS}, "draw": "any", "every": Bingo.EVERY, "ready": True}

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
        room = {"players": list(game["players"]), "calls": [], "winner": None, "won_at": None, "closed": False, "lines": [], "every": game["setup"].get("every"),
                "ready": []}
        for e in events:
            by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
            if e.get("kind") == "ready" and by not in room["ready"]:
                room["ready"].append(by)
            elif e.get("kind") == "draw":
                for n in body.get("items") if isinstance(body.get("items"), list) else []:
                    if number(n) is not None and 1 <= n <= Bingo.BALLS and n not in room["calls"]:
                        room["calls"].append(n)
            elif e.get("kind") == "join" and by not in room["players"]:
                room["players"].append(by)
            elif e.get("kind") == "left":
                # (Leave game: out of the room; it goes on without them. Ready stays said, as the hub counts it:
                # whoever comes back needn't say it again. `by`: the room was theirs, and passes to that player)
                if by in room["players"]:
                    room["players"].remove(by)
                room["lines"].append((e.get("seq"), by, "left"))
                if number(body.get("by")) is not None:
                    room["lines"].append((e.get("seq"), body["by"], "heir"))
            elif e.get("kind") == "claim" and room["winner"] is None:
                good = Bingo.good_claim(game, room, by, number(body.get("line")))
                if good:
                    room["winner"], room["won_at"] = by, len(room["calls"])
                room["lines"].append((e.get("seq"), by, good))
            elif e.get("kind") == "settings" and number(body.get("every")):
                room["every"] = body["every"]
            elif e.get("kind") == "start":
                # (Start anyway: whoever made the room began the calling without waiting for everyone)
                room["lines"].append((e.get("seq"), by, "start"))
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
        # (Ready: who is and who isn't yet, those asked too, till the first ball)
        readying = bool(game["setup"].get("ready") and room["every"]) and not over
        ready = [{"name": name_of(names, p), "me": p == me} for p in room["players"] if p in room["ready"]]
        waiting = [{"name": name_of(names, p), "me": p == me} for p in room["players"] if p not in room["ready"]] \
            + [{"name": name_of(names, p), "me": p == me, "asked": True} for p in game["invited"]]
        if room["winner"] is not None:
            status = ("BINGO! You won in %d calls." if room["winner"] == me else name_of(names, room["winner"]) + " won, in %d calls.") % (room["won_at"] or len(calls))
        elif over:
            status = "This game is over."
        elif not calls and readying:
            status = ("You're ready. Calling starts when everyone is: a ball every %d seconds." if me in room["ready"]
                      else "Press Ready when you're set. Calling starts when everyone is: a ball every %d seconds.") % room["every"] \
                if len(room["players"]) > 1 else "Waiting for others to join…"
        elif not calls:
            status = (("Start calling when everyone's here: then a ball every %d seconds." % room["every"]) if room["every"] else "Call the first ball when everyone's here.") \
                if len(room["players"]) > 1 else "Waiting for others to join…"
        else:
            status = "Ball %d of %d: %s" % (len(calls), Bingo.BALLS, Bingo.ball(calls[-1]))
        lines = []
        for seq, who, good in room["lines"][-12:]:
            if good == "start":
                text = "You started the calling." if who == me else "%s started the calling." % name_of(names, who)
            elif good == "left":
                text = "You left the room." if who == me else "%s left the room." % name_of(names, who)
            elif good == "heir":
                text = "The room is yours now: its call time, and closing it." if who == me else "The room is %s's now." % name_of(names, who)
            elif good:
                text = "BINGO! You won." if who == me else "%s called BINGO." % name_of(names, who)
            else:
                text = "That wasn't a line yet." if who == me else "%s called BINGO, but it wasn't a line. Play on." % name_of(names, who)
            lines.append({"seq": seq, "text": text})
        return {"status": status, "seat": playing or None, "full": len(room["players"]) >= 2, "over": over,
                "winner": room["winner"], "card": Bingo.card(game["hub_seed"], me) if playing else None, "calls": calls,
                "can_call": playing and not over and len(calls) < Bingo.BALLS and (not room["every"] or not calls) and not readying,
                "call_label": "Call the next ball" if not room["every"] else "Start calling",
                "readying": readying and not calls, "ready": ready if readying and not calls else [], "waiting": waiting if readying and not calls else [],
                "can_ready": readying and not calls and playing and me not in room["ready"],
                # (Start anyway: whoever made the room, once they're ready themselves, with two or more in it and
                # someone still to press Ready or to answer; with nobody to wait for the hub starts it by itself)
                "can_start": bool(readying and not calls and me == game["by"] and me in room["ready"] and len(room["players"]) >= 2 and waiting),
                # (the room's maker sets how often a ball comes, before and while it's on)
                "every_choices": list(Bingo.EVERY_CHOICES) if room["every"] and not over and me == game["by"] else [],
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
        if name == "ready" and game["setup"].get("ready") and not room["calls"]:
            return {"kind": "ready", "body": {"ready": True}}, None  # (as a Kindle sends it)
        return None, "not_found"

    @staticmethod
    def quiet(e):
        """What comes while you get ready changes nothing on your card: another's Ready, a join, a new pace."""
        return e.get("kind") in ("ready", "join", "decline", "uninvite", "settings", "start", "left")

    @staticmethod
    def follow(game, events, me):
        room = Bingo.replay(game, events)
        if room["winner"] is not None and game["state"] != "over":
            return {"kind": "end", "body": {"winner": room["winner"]}, "over": {"winner": room["winner"], "calls": room["won_at"]}}
        return None


KIND_RULES["bingo"] = Bingo


# ---------------------------------------------------------------- Mosaic (gzreader_mosaic.lua, gzreader_mosaicroom.lua)
class Mosaic:
    """A tile-laying game for two, dealt from the hub's seed for the room (every Kindle and this page deal the same
    trays). A move is {from (a tray 1-5, 0 the middle), kind (1-5), row (1-5, 0 the floor)}."""
    KIND, TITLE, RULES, SEATS, TURNS = "mosaic", "Mosaic", 1, 2, True
    KINDS, EACH, TRAYS, TRAY, FLOOR, MARKER = 5, 20, 5, 4, (1, 1, 2, 2, 2, 3, 3), 0
    NAMES = ("green", "purple", "rose", "brown", "gold")

    @staticmethod
    def setup():
        return {"rules": Mosaic.RULES, "seats": Mosaic.SEATS}

    @staticmethod
    def column(kind, row):
        return (kind - 1 + row - 1) % 5 + 1

    @staticmethod
    def walled(pl, row, col):
        return pl["wall"][(row - 1) * 5 + col - 1] == "1"

    @staticmethod
    def rand(g, n):
        g["rnd"] = (g["rnd"] * 16807) % 2147483647
        return g["rnd"] % n + 1

    @staticmethod
    def draw(g):
        if sum(g["bag"]) == 0:
            g["bag"], g["box"] = g["box"], [0] * 5
            if sum(g["bag"]) == 0:
                return None
        at = Mosaic.rand(g, sum(g["bag"]))
        for k in range(5):
            at -= g["bag"][k]
            if at <= 0:
                g["bag"][k] -= 1
                return k + 1
        return None

    @staticmethod
    def fill(g):
        g["trays"] = []
        for _t in range(Mosaic.TRAYS):
            tray = []
            for _i in range(Mosaic.TRAY):
                k = Mosaic.draw(g)
                if k:
                    tray.append(k)
            g["trays"].append(tray)
        g["middle"] = [0] * 5
        g["marker"] = True

    @staticmethod
    def new(seed):
        g = {"rnd": 7, "bag": [Mosaic.EACH] * 5, "box": [0] * 5, "turn": 1, "round": 1, "over": False, "winner": None, "summary": None,
             "players": [{"rows": [[0, 0] for _r in range(5)], "wall": "0" * 25, "floor": [], "score": 0} for _p in range(2)]}
        for byte in str(seed).encode():
            g["rnd"] = (g["rnd"] * 31 + byte) % 2147483647
        if g["rnd"] == 0:
            g["rnd"] = 1
        for _i in range(5):
            Mosaic.rand(g, 2)
        Mosaic.fill(g)
        return g

    @staticmethod
    def count(g, src, kind):
        if src == 0:
            return g["middle"][kind - 1]
        return sum(1 for k in g["trays"][src - 1] if k == kind)

    @staticmethod
    def fits(pl, kind, row):
        if row == 0:
            return True
        kind_, count_ = pl["rows"][row - 1]
        if count_ >= row or (count_ > 0 and kind_ != kind):
            return False
        return not Mosaic.walled(pl, row, Mosaic.column(kind, row))

    @staticmethod
    def empty(g):
        return sum(g["middle"]) == 0 and all(not t for t in g["trays"])

    @staticmethod
    def to_floor(g, pl, kind):
        if len(pl["floor"]) < len(Mosaic.FLOOR):
            pl["floor"].append(kind)
        elif kind != Mosaic.MARKER:
            g["box"][kind - 1] += 1

    @staticmethod
    def points(pl, row, col):
        def run(dr, dc):
            c, r, k = 0, row + dr, col + dc
            while 1 <= r <= 5 and 1 <= k <= 5 and Mosaic.walled(pl, r, k):
                c, r, k = c + 1, r + dr, k + dc
            return c
        across, down = run(0, -1) + run(0, 1), run(-1, 0) + run(1, 0)
        if across == 0 and down == 0:
            return 1
        return (across + 1 if across > 0 else 0) + (down + 1 if down > 0 else 0)

    @staticmethod
    def complete(pl):
        rows = cols = kinds = 0
        for i in range(1, 6):
            rows += all(Mosaic.walled(pl, i, j) for j in range(1, 6))
            cols += all(Mosaic.walled(pl, j, i) for j in range(1, 6))
            kinds += all(Mosaic.walled(pl, j, Mosaic.column(i, j)) for j in range(1, 6))
        return rows, cols, kinds

    @staticmethod
    def end_round(g):
        summary, ended, starts = [], False, g["turn"]
        for p, pl in enumerate(g["players"], 1):
            gained = 0
            for row in range(1, 6):
                kind, count = pl["rows"][row - 1]
                if count == row:
                    col = Mosaic.column(kind, row)
                    at = (row - 1) * 5 + col - 1
                    pl["wall"] = pl["wall"][:at] + "1" + pl["wall"][at + 1:]
                    gained += Mosaic.points(pl, row, col)
                    g["box"][kind - 1] += row - 1
                    pl["rows"][row - 1] = [0, 0]
            cost = sum(Mosaic.FLOOR[:min(len(pl["floor"]), len(Mosaic.FLOOR))])
            for k in pl["floor"]:
                if k == Mosaic.MARKER:
                    starts = p
                else:
                    g["box"][k - 1] += 1
            pl["floor"] = []
            pl["score"] = max(0, pl["score"] + gained - cost)
            summary.append({"gained": gained, "floor": cost})
            if Mosaic.complete(pl)[0] > 0:
                ended = True
        g["summary"] = {"players": summary, "round": g["round"]}
        if ended:
            g["over"] = True
            for pl in g["players"]:
                rows, cols, kinds = Mosaic.complete(pl)
                pl["score"] += rows * 2 + cols * 7 + kinds * 10
            a, b = g["players"]
            if a["score"] != b["score"]:
                g["winner"] = 1 if a["score"] > b["score"] else 2
            else:
                ra, rb = Mosaic.complete(a)[0], Mosaic.complete(b)[0]
                g["winner"] = 1 if ra > rb else 2 if rb > ra else 0
            return
        g["round"] += 1
        g["turn"] = starts
        Mosaic.fill(g)
        if Mosaic.empty(g):
            g["over"] = True
            a, b = g["players"]
            g["winner"] = 1 if a["score"] > b["score"] else 2 if b["score"] > a["score"] else 0

    @staticmethod
    def take(g, src, kind, row):
        """The player to play takes every `kind` from `src` for `row` (Mosaic.take): the move, or None."""
        if g["over"] or src is None or kind is None or row is None or not (0 <= src <= 5 and 1 <= kind <= 5 and 0 <= row <= 5):
            return None
        c = Mosaic.count(g, src, kind)
        if c == 0:
            return None
        pl = g["players"][g["turn"] - 1]
        if not Mosaic.fits(pl, kind, row):
            return None
        move = {"player": g["turn"], "from": src, "kind": kind, "row": row, "count": c, "floor": 0}
        if src == 0:
            g["middle"][kind - 1] = 0
            if g["marker"]:
                g["marker"] = False
                move["marker"] = True
                Mosaic.to_floor(g, pl, Mosaic.MARKER)
        else:
            for k in g["trays"][src - 1]:
                if k != kind:
                    g["middle"][k - 1] += 1
            g["trays"][src - 1] = []
        room = 0
        if row > 0:
            room = min(c, row - pl["rows"][row - 1][1])
            pl["rows"][row - 1] = [kind, pl["rows"][row - 1][1] + room]
        for _i in range(c - room):
            Mosaic.to_floor(g, pl, kind)
        move["floor"] = c - room
        g["turn"] = 2 if g["turn"] == 1 else 1
        g["summary"] = None
        if Mosaic.empty(g):
            Mosaic.end_round(g)
        return move

    @staticmethod
    def replay(game, events):
        g = Mosaic.new("hub:%s" % game["hub_seed"])
        room = {"g": g, "players": list(game["players"]), "broken": False, "resigned": None, "closed": False, "lines": [], "last": None}
        for e in events:
            by, body = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}
            if e.get("kind") == "join" and by not in room["players"]:
                room["players"].append(by)
            elif e.get("kind") == "move" and not room["broken"] and room["resigned"] is None and not room["closed"]:
                seat = next((i + 1 for i, p in enumerate(room["players"][:2]) if p == by), None)
                move = Mosaic.take(g, number(body.get("from")), number(body.get("kind")), number(body.get("row"))) if seat and seat == g["turn"] else None
                if move:
                    room["last"] = move
                    room["lines"].append((e.get("seq"), move, g["summary"]))
                else:
                    room["broken"] = True
            elif e.get("kind") == "resign" and room["resigned"] is None and not g["over"]:
                room["resigned"] = by
            elif e.get("kind") == "closed" and not g["over"]:
                room["closed"] = True
        return room

    @staticmethod
    def view(game, events, me, names):
        room = Mosaic.replay(game, events)
        g = room["g"]
        seat = next((i + 1 for i, p in enumerate(room["players"][:2]) if p == me), None)
        look = seat or 1
        other_id = room["players"][2 - look] if len(room["players"]) >= 2 and seat else (room["players"][1] if len(room["players"]) >= 2 else None)
        other = name_of(names, other_id) if other_id is not None else "someone"
        over = g["over"] or room["resigned"] is not None or room["closed"] or game["state"] == "over"
        winner = None
        if room["resigned"] is not None:
            winner = 2 if room["resigned"] == me else 1
        elif room["closed"]:
            winner = 0
        elif g["winner"] is not None:
            winner = 0 if g["winner"] == 0 else (1 if g["winner"] == look else 2)
        players = [g["players"][look - 1], g["players"][2 - look]]
        mine, theirs = players[0]["score"], players[1]["score"]
        full = len(room["players"]) >= 2
        my_turn = bool(seat) and full and not room["broken"] and not over and g["turn"] == seat
        if room["broken"]:
            status = "A move in this game doesn't follow GZreader's rules. Update GZreader on every device and start again."
        elif room["closed"]:
            status = "This game was closed on the hub: %d to %d. Nobody wins." % (mine, theirs)
        elif room["resigned"] is not None:
            status = "You gave up." if room["resigned"] == me else "%s gave up: you win!" % other
        elif over:
            status = ("The game is over: you win, %d to %d!" % (mine, theirs)) if winner == 1 else \
                ("The game is over: %s wins, %d to %d." % (other, theirs, mine)) if winner == 2 else "The game is over: a draw, %d each." % mine
        elif not seat:
            status = "You can join this game." if not full else "You're watching this game."
        elif not full:
            status = "Waiting for someone to join. Anyone on the hub can join from their Kindle or this page."
        else:
            status = "Your turn: tap tiles on a tray or in the middle, then a row (or the floor)." if my_turn else "Waiting for %s." % other
        lines = []
        for seq, move, summary in room["lines"][-12:]:
            p = room["players"][move["player"] - 1]
            who = "You" if p == me else name_of(names, p)
            text = "%s took %d %s from %s for %s." % (who, move["count"], Mosaic.NAMES[move["kind"] - 1],
                                                     "the middle" if move["from"] == 0 else "tray %d" % move["from"],
                                                     "the floor" if move["row"] == 0 else "row %d" % move["row"])
            if move["floor"] > 0 and move["row"] != 0:
                text += " %d fell to the floor." % move["floor"]
            if summary:
                a, b = summary["players"][look - 1], summary["players"][2 - look]
                text += " Round %d scored: you %+d, %s %+d." % (summary["round"], a["gained"] - a["floor"], other, b["gained"] - b["floor"])
            lines.append({"seq": seq, "text": text})
        return {"status": status, "seat": seat, "full": full, "over": over, "winner": winner, "broken": room["broken"],
                "my_turn": my_turn, "round": g["round"], "trays": g["trays"], "middle": g["middle"], "marker": g["marker"],
                "boards": [{"rows": pl["rows"], "wall": pl["wall"], "floor": pl["floor"], "score": pl["score"]} for pl in players],
                "names": ["You" if seat else name_of(names, room["players"][0]) if room["players"] else "", other],
                "may_resign": bool(seat) and full and not over, "lines": lines, "kinds": list(Mosaic.NAMES)}

    @staticmethod
    def act(name, game, events, me, data):
        room = Mosaic.replay(game, events)
        g = room["g"]
        seat = next((i + 1 for i, p in enumerate(room["players"][:2]) if p == me), None)
        if not seat:
            return None, "not_playing"
        if g["over"] or room["resigned"] is not None or room["closed"] or room["broken"] or game["state"] == "over":
            return None, "over"
        if name == "resign":
            other = next((p for p in room["players"][:2] if p != me), 0)
            return {"kind": "resign", "body": {"by": me}, "over": {"winner": other or 0, "resigned": me}}, None
        if name != "move":
            return None, "not_found"
        if len(room["players"]) < 2:
            return None, "waiting"
        if g["turn"] != seat:
            return None, "not_your_turn"
        src, kind, row = number(data.get("from")), number(data.get("kind")), number(data.get("row"))
        if not Mosaic.take(g, src, kind, row):
            return None, "bad_move"
        event = {"kind": "move", "body": {"from": src, "kind": kind, "row": row}, "turn": room["players"][g["turn"] - 1]}
        if g["over"]:
            event["over"] = {"winner": 0 if g["winner"] == 0 else room["players"][g["winner"] - 1], "scores": [g["players"][0]["score"], g["players"][1]["score"]]}
        return event, None

    @staticmethod
    def follow(game, events, me):
        return None

    @staticmethod
    def glance(game, events):
        room = Mosaic.replay(game, events)
        g = room["g"]
        out = {"scores": {str(p): g["players"][i]["score"] for i, p in enumerate(room["players"][:2])}, "round": g["round"]}
        if g["over"]:
            out["winner"] = 0 if g["winner"] == 0 else room["players"][g["winner"] - 1]
        return out


KIND_RULES["mosaic"] = Mosaic


# ---------------------------------------------------------------- the games' word list (GZreader's site: docs/games)
WORDS_FILE = "gzreader-game-words.zip"


def words_of(body):
    """What GZreader's game-words download holds (`body`: the zip's bytes), as game_lists keeps it: {"text": the word
    list, a word a line, "words": the same as a set, "easy"/"hard": the board's dictionary lists [(WORD, clue)],
    "files": those two lists' own bytes (a challenge's Spelling Hive and Letter Square are made from them as a Kindle
    makes them: from places in the file, and from its lines)}. KeyError, zipfile.BadZipFile: it isn't that download."""
    import io
    import zipfile
    with zipfile.ZipFile(io.BytesIO(body)) as z:
        text = z.read("words_en.txt").decode("utf-8", "replace")
        lists, files = {}, {}
        for level in ("easy", "hard"):
            try:
                files[level] = z.read("dictionary_%s_en.txt" % level)
            except KeyError:
                files[level] = b""
            raw = files[level].decode("utf-8", "replace")
            lists[level] = [tuple(line.split("\t", 1)) for line in raw.split("\n") if re.fullmatch(r"[A-Z]+\t.+", line)]
    return dict(lists, files=files, text=text, words=frozenset(w for w in text.split("\n") if w))


def game_lists(hub):
    """GZreader's game-words download (fetched from GZreader's site beside the dictionary and checked the same way):
    {"words": the word list Word Tiles and the word puzzles check against (a set of small-letter words), "text": the
    same as one text, a word a line, "easy"/"hard": the board's dictionary lists [(WORD, clue)], "files": those two
    lists' own bytes}, or None when the hub can't have it."""
    import threading
    import zipfile
    from . import dictionary
    cache = getattr(hub, "play_words", None)
    if cache is None:
        site = hub.config.dictionary_site
        site = site[:-len("/dictionary")] + "/games" if site.endswith("/dictionary") else ""
        cache = hub.play_words = {"src": dictionary.Dictionary(hub.config.data_dir, site, lambda line: hub.log(line), file=WORDS_FILE,
                                                               folder="game-words", what="game words"), "words": None, "lock": threading.Lock()}
    if cache.get("words") is None and cache.get("src") is not None:
        with cache.setdefault("lock", threading.Lock()):
            if cache.get("words") is None:
                body = cache["src"].file()
                if body:
                    try:
                        cache.update(words_of(body))
                    except (KeyError, zipfile.BadZipFile, OSError):
                        hub.log("game words: the download has no words_en.txt")
    if cache.get("words") is None:
        return None
    if "text" not in cache:
        cache["text"] = "\n".join(sorted(cache["words"])) + "\n"
    return {"words": cache["words"], "text": cache["text"], "easy": cache.get("easy") or [], "hard": cache.get("hard") or [],
            "files": cache.get("files") or {}}


def game_words(hub):
    """The word list Word Tiles checks words against on the Kindles (game_lists' words), or None."""
    lists = game_lists(hub)
    return lists["words"] if lists else None


# ---------------------------------------------------------------- Five Letters, head to head (gzreader_wordguess.lua, gzreader_wordguessroom.lua)
class WordDuel:
    """Five Letters for two (the owner, 2026-12-21: "Five Letters, head to head"): each chooses a five-letter word for
    the other (kind `word`, the hub keeping it as a text nobody may read: `keep: {w: {match: WORD}}`), then guesses the
    other's in six tries, each in their own time (no turns). A guess is a move {g} that asks the hub to mark it against
    the other's word (`probe: {of, key: "w", match: g}`); the hub writes the marks into `found` ("g" in its place, "y"
    elsewhere, "." not in the word), so no device ever has the other's word until the game is over (`kept`). Whoever
    gets theirs in fewer guesses wins; the same number, or neither: a draw. This needs a hub that marks guesses
    (`game.matches`)."""
    KIND, TITLE, RULES, SEATS, TURNS = "wordguess", "Five Letters", 1, 2, False
    TRIES, LENGTH = 6, 5
    NEEDS_WORDS = True
    _five = None

    @staticmethod
    def setup():
        return {"rules": WordDuel.RULES, "seats": WordDuel.SEATS, "tries": WordDuel.TRIES}

    @staticmethod
    def tries(game):
        n = number(game["setup"].get("tries"))
        return n if n is not None and 3 <= n <= 10 else WordDuel.TRIES

    @staticmethod
    def clean(text, words, secret=False):
        """A word as it's played (capitals): (word, None), or (None, why): "short" (not five letters A to Z), "word"
        (not in the word list), "list" (a word to hide that isn't among GZreader's own, before the full list is here)."""
        if WordDuel._five is None:
            WordDuel._five = frozenset(solo.data()["five_letters"])
        if not isinstance(text, str):
            return None, "short"
        word = re.sub(r"\s", "", text).upper()
        if not re.fullmatch(r"[A-Z]{5}", word):
            return None, "short"
        if word in WordDuel._five:
            return word, None
        if words is not None:
            return (word, None) if word.lower() in words else (None, "word")
        # (a guess is taken on trust without the list, as on a Kindle; a word to hide must be one the other can guess)
        return (None, "list") if secret else (word, None)

    @staticmethod
    def replay(game, events):
        room = {"players": list(game["players"]), "chosen": [], "rows": {}, "done": {}, "resigned": None, "closed": False, "broken": False, "lines": []}
        tries = WordDuel.tries(game)
        for e in events:
            by, body, kind = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}, e.get("kind")
            if kind == "join":
                if by not in room["players"]:
                    room["players"].append(by)
                room["lines"].append((e.get("seq"), by, "join", None))
            elif kind == "word" and by in room["players"] and by not in room["chosen"]:
                room["chosen"].append(by)
                room["lines"].append((e.get("seq"), by, "word", None))
            elif kind == "move" and by in room["players"] and not room["broken"] and not WordDuel.settled(room) and by not in room["done"]:
                word, marks = body.get("g"), body.get("found")
                if not (isinstance(word, str) and re.fullmatch(r"[A-Z]{5}", word) and isinstance(marks, str) and re.fullmatch(r"[gy.]{5}", marks)):
                    room["broken"] = True  # (not a guess the hub marked: this game can't be followed)
                    continue
                rows = room["rows"].setdefault(by, [])
                rows.append({"word": word, "marks": marks})
                room["lines"].append((e.get("seq"), by, "guess", rows[-1]))
                if marks == "ggggg":
                    room["done"][by] = "won"
                elif len(rows) >= tries:
                    room["done"][by] = "lost"
            elif kind == "closed":
                room["closed"] = True
            elif kind == "resign" and room["resigned"] is None and WordDuel.winner(room) is None:
                room["resigned"] = by
        return room

    @staticmethod
    def score(room, who):
        """The guesses `who` took to get the word (None: didn't, or not yet)."""
        return len(room["rows"].get(who, [])) if room["done"].get(who) == "won" else None

    @staticmethod
    def winner(room):
        """Once both have finished: who took fewer guesses (0: the same, or neither got it). None before."""
        two = room["players"][:2]
        if len(two) < 2 or any(p not in room["done"] for p in two):
            return None
        a, b = WordDuel.score(room, two[0]), WordDuel.score(room, two[1])
        if a is not None and (b is None or a < b):
            return two[0]
        if b is not None and (a is None or b < a):
            return two[1]
        return 0

    @staticmethod
    def settled(room):
        return WordDuel.winner(room) is not None or room["resigned"] is not None or room["closed"]

    @staticmethod
    def is_over(game, room):
        return WordDuel.settled(room) or game["state"] == "over"

    @staticmethod
    def other(room, me):
        for p in room["players"][:2]:
            if p != me:
                return p
        return None

    @staticmethod
    def word_of(game, who, me):
        """`who`'s hidden word, when the one looking may know it: their own, or anyone's once the game is over."""
        kept = (game.get("kept") or {}).get(str(who)) if game["state"] == "over" else None
        if kept is None and who == me:
            kept = game.get("my_keep")
        hidden = kept.get("w") if isinstance(kept, dict) else None
        word = hidden.get("match") if isinstance(hidden, dict) else None
        return word if isinstance(word, str) and re.fullmatch(r"[A-Z]{5}", word) else None

    @staticmethod
    def tally(n):
        return "didn't get it" if n is None else "1 guess" if n == 1 else "%d guesses" % n

    @staticmethod
    def marks_text(marks):
        g, y = marks.count("g"), marks.count("y")
        if g == 5:
            return "that's it"
        if not g and not y:
            return "nothing"
        return ", ".join(t for t in ("%d in place" % g if g else "", "%d elsewhere" % y if y else "") if t)

    @staticmethod
    def may_guess(game, room, me):
        other = WordDuel.other(room, me)
        return (me in room["players"][:2] and not room["broken"] and not WordDuel.is_over(game, room) and me in room["chosen"]
                and other is not None and other in room["chosen"] and me not in room["done"])

    @staticmethod
    def view(game, events, me, names, words=None):
        room = WordDuel.replay(game, events)
        over, other, tries = WordDuel.is_over(game, room), WordDuel.other(room, me), WordDuel.tries(game)
        playing = me in room["players"][:2]
        them = name_of(names, other) if other is not None else None
        mine, theirs = room["rows"].get(me, []), room["rows"].get(other, []) if other is not None else []
        my_word, their_word = WordDuel.word_of(game, me, me), WordDuel.word_of(game, other, me) if other is not None else None
        win = WordDuel.winner(room)
        if win is None and game["state"] == "over" and isinstance(game.get("result"), dict) and number(game["result"].get("winner")) is not None:
            win = game["result"]["winner"]
        if over:
            if room["resigned"] is not None:
                status = "You gave up." if room["resigned"] == me else "%s gave up." % name_of(names, room["resigned"])
            elif room["closed"]:
                status = "This game was closed on the hub. Nobody wins."
            elif win is None:
                status = "This game is over."
            else:
                status = "A draw." if win == 0 else "You win!" if win == me else "%s wins." % name_of(names, win)
                if playing and other is not None:
                    status += " You: %s. %s: %s." % (WordDuel.tally(WordDuel.score(room, me)), them, WordDuel.tally(WordDuel.score(room, other)))
            if playing and their_word:
                status += " %s's word was %s." % (them, their_word)
        elif room["broken"]:
            status = "This game can't go on here."
        elif not playing:
            status = "You can join this game."
        elif me not in room["chosen"]:
            status = "Choose a five-letter word for %s to guess." % (them or "whoever joins")
        elif other is None:
            status = "Waiting for someone to join. " + ANYONE
        elif other not in room["chosen"]:
            status = "%s is choosing a word for you." % them
        elif room["done"].get(me) == "won":
            status = "You got it in %s. %s is still guessing your word." % (WordDuel.tally(len(mine)), them)
        elif room["done"].get(me) == "lost":
            status = "No more guesses. You'll see the word when %s has finished." % them
        else:
            left = tries - len(mine)
            status = "Guess %s's word: %s left." % (them, "1 guess" if left == 1 else "%d guesses" % left)
        rank, letters = {".": 1, "y": 2, "g": 3}, {}
        for row in mine:
            for letter, mark in zip(row["word"], row["marks"]):
                if letter not in letters or rank[mark] > rank[letters[letter]]:
                    letters[letter] = mark
        lines = []
        for seq, who, what, row in room["lines"][-8:]:
            if who == me:
                continue
            if what == "join":
                lines.append({"seq": seq, "text": "%s joined." % name_of(names, who)})
            elif what == "word":
                lines.append({"seq": seq, "text": "%s has chosen a word." % name_of(names, who)})
            else:
                lines.append({"seq": seq, "text": "%s guessed %s: %s." % (name_of(names, who), row["word"], WordDuel.marks_text(row["marks"]))})
        return {"status": status, "seat": playing or None, "full": len(room["players"]) >= 2, "over": over, "winner": win, "broken": room["broken"],
                "resigned": room["resigned"], "tries": tries, "rows": mine, "letters": letters, "done": room["done"].get(me),
                "choose": playing and not over and not room["broken"] and me not in room["chosen"],
                "can_guess": WordDuel.may_guess(game, room, me), "my_word": my_word if playing else None, "their_word": their_word if playing else None,
                "them": them, "their_rows": theirs if playing else [], "their_done": room["done"].get(other) if other is not None else None,
                "their_chosen": other is not None and other in room["chosen"], "listed": words is not None,
                # (giving up is for someone still guessing: once you've finished you wait for the other)
                "my_turn": False, "may_resign": playing and not over and len(room["players"]) >= 2 and me not in room["done"], "lines": lines}

    @staticmethod
    def act(name, game, events, me, data, words=None):
        room = WordDuel.replay(game, events)
        if me not in room["players"][:2]:
            return None, "not_playing"
        if WordDuel.is_over(game, room):
            return None, "over"
        if game.get("matches") is not True:
            return None, "bad_move"
        other = WordDuel.other(room, me)
        if name == "word":
            if me in room["chosen"]:
                return None, "bad_move"
            word, why = WordDuel.clean(data.get("word"), words, secret=True)
            if not word:
                return None, "five_" + why
            return {"kind": "word", "body": {"len": WordDuel.LENGTH}, "keep": {"w": {"match": word}}}, None
        if name == "guess":
            if room["broken"] or me in room["done"]:
                return None, "bad_move"
            if me not in room["chosen"]:
                return None, "five_first"
            if other is None or other not in room["chosen"]:
                return None, "five_wait"
            word, why = WordDuel.clean(data.get("word"), words)
            if not word:
                return None, "five_" + why
            return {"kind": "move", "body": {"g": word}, "probe": {"of": other, "key": "w", "match": word}}, None
        if name == "resign":
            if other is None or me in room["done"]:
                return None, "bad_move"
            return {"kind": "resign", "body": {"by": me}, "over": {"winner": other, "resigned": me}}, None
        return None, "not_found"

    @staticmethod
    def quiet(e):
        """What the other does while you think changes nothing of your guess: their guesses, their word, a join."""
        return e.get("kind") in ("move", "word", "join", "decline", "uninvite")

    @staticmethod
    def result(room):
        """What the hub is told at the end: who won, and the guesses each took (0: didn't get it)."""
        two = room["players"][:2]
        return {"winner": WordDuel.winner(room), "tries": [WordDuel.score(room, p) or 0 for p in two]}

    @staticmethod
    def follow(game, events, me):
        room = WordDuel.replay(game, events)
        if WordDuel.winner(room) is not None and game["state"] != "over":
            over = WordDuel.result(room)
            return {"kind": "end", "body": {"winner": over["winner"]}, "over": over}
        return None

    @staticmethod
    def waiting_on(game, room):
        """Who the game waits on (there are no turns): whoever has still to choose a word, and once both have, whoever
        still has guesses to make."""
        if WordDuel.is_over(game, room) or room["broken"]:
            return []
        two = room["players"][:2]
        both = len(two) == 2 and all(p in room["chosen"] for p in two)
        return [p for p in two if p not in room["chosen"] or (both and p not in room["done"])]

    @staticmethod
    def glance(game, events, words=None):
        room = WordDuel.replay(game, events)
        tries = [len(room["rows"].get(p, [])) for p in room["players"][:2]]
        out = {"tries": tries + [0] * (2 - len(tries)), "wait": WordDuel.waiting_on(game, room)}
        if WordDuel.is_over(game, room):
            win = WordDuel.winner(room)
            out["winner"] = win if win is not None else (WordDuel.other(room, room["resigned"]) if room["resigned"] is not None else 0) or 0
        return out


KIND_RULES["wordguess"] = WordDuel


# ---------------------------------------------------------------- Word Tiles (gzreader_wordtiles.lua, gzreader_wordtilesroom.lua)
class WordTiles:
    """A crossword game for two to four. The hub keeps the bag (the game's deck) and each player's hand. A turn is a
    move on top of the newest event: play {type, tiles: [{i, l, b}]} with the tiles spent (and as many drawn again),
    swap {type, n} (the tiles spent secretly and put back), or pass. Every Kindle checks every turn with the word
    list and scores it itself; so does this page."""
    KIND, TITLE, RULES, SEATS, TURNS, SEAT_CHOICES = "wordtiles", "Word Tiles", 1, 4, True, (2, 3, 4)
    RACK, ALL, CENTRE = 7, 40, 113
    TILES = {"A": (9, 1), "B": (2, 4), "C": (2, 4), "D": (4, 2), "E": (11, 1), "F": (2, 4), "G": (3, 3), "H": (3, 3), "I": (8, 1),
             "J": (1, 9), "K": (1, 5), "L": (4, 2), "M": (2, 3), "N": (6, 1), "O": (8, 1), "P": (2, 3), "Q": (1, 10), "R": (6, 1),
             "S": (5, 1), "T": (6, 1), "U": (4, 2), "V": (2, 5), "W": (2, 4), "X": (1, 8), "Y": (2, 4), "Z": (1, 10), "?": (2, 0)}
    BONUS = None  # (below: boards.bonus_squares, the same squares)
    NEEDS_WORDS = True

    @staticmethod
    def setup(seats=2):
        seats = seats if seats in (2, 3, 4) else 2
        bag = [l for l in "ABCDEFGHIJKLMNOPQRSTUVWXYZ?" for _i in range(WordTiles.TILES[l][0])]
        return {"rules": WordTiles.RULES, "seats": seats, "hands": True, "draw": "any", "deck": {"items": bag}}

    @staticmethod
    def value(ch):
        t = WordTiles.TILES.get(ch)
        return t[1] if t else 0

    @staticmethod
    def check(board, tiles, words):
        """Lay `tiles` ([{i, l, blank}]) on `board` (a list of 225): (score, words, all) or (None, why, word) (WT.check)."""
        n = len(tiles)
        if n == 0:
            return None, "none", None
        if n > WordTiles.RACK:
            return None, "line", None
        placed = {}
        for t in tiles:
            i = number(t.get("i"))
            if i is None or not 1 <= i <= 225 or board[i - 1] != "." or i in placed:
                return None, "taken", None
            if not (isinstance(t.get("l"), str) and re.fullmatch(r"[A-Za-z]", t["l"])):
                return None, "taken", None
            placed[i] = t["l"].lower() if t.get("blank") else t["l"].upper()

        def at(r, c):
            if not (1 <= r <= 15 and 1 <= c <= 15):
                return None
            i = (r - 1) * 15 + c
            ch = placed.get(i) or board[i - 1]
            return ch if ch != "." else None

        def rc(i):
            return (i - 1) // 15 + 1, (i - 1) % 15 + 1
        r1, c1 = rc(tiles[0]["i"])
        across = all(rc(t["i"])[0] == r1 for t in tiles)
        down = all(rc(t["i"])[1] == c1 for t in tiles)
        if not across and not down:
            return None, "line", None
        if n == 1:
            across = at(r1, c1 - 1) is not None or at(r1, c1 + 1) is not None
        dr, dc = (0, 1) if across else (1, 0)
        ks = [rc(t["i"])[1] if across else rc(t["i"])[0] for t in tiles]
        lo, hi = min(ks), max(ks)
        for k in range(lo, hi + 1):
            if not (at(r1, k) if across else at(k, c1)):
                return None, "gap", None

        def word(r, c, wr, wc):
            while at(r - wr, c - wc):
                r, c = r - wr, c - wc
            letters, total, mult = [], 0, 1
            while at(r, c):
                i = (r - 1) * 15 + c
                ch = at(r, c)
                v = WordTiles.value(ch)
                if i in placed:
                    b = BONUS_SQUARES.get(i)
                    if b == "DL":
                        v *= 2
                    elif b == "TL":
                        v *= 3
                    elif b == "DW":
                        mult *= 2
                    elif b == "TW":
                        mult *= 3
                total += v
                letters.append(ch.upper())
                r, c = r + wr, c + wc
            return "".join(letters), total * mult
        found, touches = [], False
        sr, sc = (r1, lo) if across else (lo, c1)
        main, main_score = word(sr, sc, dr, dc)
        if len(main) >= 2:
            found.append({"word": main, "score": main_score})
            if len(main) > n:
                touches = True
        for t in tiles:
            r, c = rc(t["i"])
            w, sc_ = word(r, c, dc, dr)
            if len(w) >= 2:
                found.append({"word": w, "score": sc_})
                touches = True
        if all(ch == "." for ch in board):
            if WordTiles.CENTRE not in placed:
                return None, "start", None
        elif not touches:
            return None, "alone", None
        if not found:
            return None, "short", None
        total = 0
        for f in found:
            if words is None:
                return None, "nolist", None
            if f["word"].lower() not in words:
                return None, "word", f["word"]
            total += f["score"]
        if n == WordTiles.RACK:
            total += WordTiles.ALL
        return {"words": found, "score": total, "all": n == WordTiles.RACK}, None, None

    @staticmethod
    def without(rack, letters):
        left = list(rack)
        for l in letters:
            if l not in left:
                return None
            left.remove(l)
        return "".join(left)

    @staticmethod
    def spent(tiles):
        return ["?" if t.get("blank") else t["l"].upper() for t in tiles]

    @staticmethod
    def final(scores, racks, out):
        final, lost, gained = [], [], 0
        for p, score in enumerate(scores):
            lost.append(sum(WordTiles.value(ch) for ch in racks[p]))
            final.append(score - lost[p])
            gained += lost[p]
        if out is not None:
            final[out] = scores[out] + gained
            lost[out] = -gained
        best, winner = None, 0
        for p, f in enumerate(final):
            if best is None or f > best:
                best, winner = f, p + 1
            elif f == best:
                winner = 0
        return final, winner, lost

    @staticmethod
    def replay(game, events, me, words):
        """The room as `me`'s Kindle plays it again (Room.apply): words checked with `words`."""
        room = {"players": list(game["players"]), "seats": number(game["setup"].get("seats")) or game.get("seats") or 2,
                "board": ["."] * 225, "rack": "", "left": 100, "scores": {}, "held": {}, "drew": set(), "resigned": set(),
                "turn": None, "scoreless": 0, "over": False, "ended": None, "ended_by": None, "broken": False, "last": None,
                "lines": [], "final": None, "winner": None, "lost": None, "state": game["state"]}

        def active():
            return [p for p in room["players"] if p not in room["resigned"]]

        def after(p):
            if not active():
                return None
            at = room["players"].index(p) + 1 if p in room["players"] else 0
            for k in range(1, len(room["players"]) + 1):
                q = room["players"][(at + k - 1) % len(room["players"])]
                if q not in room["resigned"]:
                    return q
            return None

        def resign(p):
            if p in room["resigned"]:
                return
            room["resigned"].add(p)
            room["lines"].append((None, p, {"kind": "resign"}))
            if len(active()) <= 1:
                room["over"], room["ended"], room["ended_by"] = True, "resign", p
            elif room["turn"] == p:
                room["turn"] = after(p)

        for e in events:
            p, body, kind = e.get("by"), e.get("body") if isinstance(e.get("body"), dict) else {}, e.get("kind")
            if room["turn"] is None and room["players"]:
                room["turn"] = room["players"][0]
            if kind == "join":
                if p not in room["players"]:
                    room["players"].append(p)
            elif room["broken"]:
                continue
            elif kind == "draw" and p is not None:
                mine = e.get("mine") if isinstance(e.get("mine"), dict) else {}
                items = mine.get("items") if isinstance(mine.get("items"), list) else None
                n = len(items) if items is not None else number(body.get("count")) or (len(body["items"]) if isinstance(body.get("items"), list) else 0)
                room["held"][p] = room["held"].get(p, 0) + n
                room["drew"].add(p)
                room["left"] = number(body.get("left")) if number(body.get("left")) is not None else room["left"]
                if room["held"][p] > WordTiles.RACK:
                    room["broken"] = True
                elif p == me and items is not None:
                    room["rack"] += "".join(str(x) for x in items)
            elif kind == "move" and body.get("type") == "resign" and not room["over"]:
                resign(p)
            elif kind == "move":
                if p != room["turn"] or room["over"]:
                    room["broken"] = True
                    continue
                what = {"kind": body.get("type"), "score": 0}
                if body.get("type") == "play":
                    tiles = [{"i": number(t.get("i")), "l": str(t.get("l") or ""), "blank": t.get("b") is True}
                             for t in (body.get("tiles") if isinstance(body.get("tiles"), list) else []) if isinstance(t, dict)]
                    got = WordTiles.check(room["board"], tiles, words)[0] if tiles and all(t["i"] is not None for t in tiles) else None
                    spent = sorted(str(x) for x in (e.get("spent") if isinstance(e.get("spent"), list) else []))
                    if not got or sorted(WordTiles.spent(tiles)) != spent or len(tiles) > room["held"].get(p, 0):
                        room["broken"] = True
                        continue
                    for t in tiles:
                        room["board"][t["i"] - 1] = t["l"].lower() if t["blank"] else t["l"].upper()
                    room["scores"][p] = room["scores"].get(p, 0) + got["score"]
                    room["held"][p] -= len(tiles)
                    if p == me:
                        room["rack"] = WordTiles.without(room["rack"], WordTiles.spent(tiles)) or ""
                    room["scoreless"] = 0
                    what.update(words=got["words"], score=got["score"], all=got["all"], tiles=[t["i"] for t in tiles])
                elif body.get("type") == "swap":
                    n = number(body.get("n")) or 0
                    if n < 1 or n > room["held"].get(p, 0) or room["left"] < WordTiles.RACK:
                        room["broken"] = True
                        continue
                    room["held"][p] -= n
                    room["left"] += n
                    if p == me:
                        mine = e.get("mine") if isinstance(e.get("mine"), dict) else {}
                        room["rack"] = WordTiles.without(room["rack"], [str(x) for x in mine.get("spent") or []]) or ""
                    room["scoreless"] += 1
                    what["n"] = n
                else:
                    what["kind"] = "pass"
                    room["scoreless"] += 1
                room["last"] = {"player": p, "kind": what["kind"], "tiles": what.get("tiles")}
                room["lines"].append((e.get("seq"), p, what))
                if what["kind"] == "play" and room["held"][p] == 0 and room["left"] == 0:
                    room["over"], room["ended"], room["ended_by"] = True, "out", p
                elif room["scoreless"] >= 2 * len(active()):
                    room["over"], room["ended"], room["ended_by"] = True, "stuck", p
                else:
                    room["turn"] = after(p)
            elif kind == "closed" and not room["over"]:
                room["state"], room["over"], room["ended"] = "over", True, "closed"
            elif kind == "resign" and not room["over"]:
                resign(p)
            elif kind == "skip" and not room["over"] and number(body.get("who")) == room["turn"]:
                late = room["turn"]
                room["lines"].append((e.get("seq"), late, {"kind": "skip"}))
                room["scoreless"] += 1
                if room["scoreless"] >= 2 * len(active()):
                    room["over"], room["ended"], room["ended_by"] = True, "stuck", late
                else:
                    room["turn"] = after(late)
        if room["state"] == "over" and not room["over"]:
            room["over"], room["ended"] = True, "resign"
        if room["over"]:
            WordTiles.count(room, game.get("hands"), active())
        room["active"] = active()
        room["after"] = after
        return room

    @staticmethod
    def count(room, hands, active):
        if room["ended"] == "closed":
            room["final"], room["winner"] = {p: room["scores"].get(p, 0) for p in room["players"]}, 0
            return
        if room["ended"] == "resign":
            room["final"], room["winner"] = {p: room["scores"].get(p, 0) for p in room["players"]}, (active[0] if active else 0)
            return
        if not isinstance(hands, dict):
            return
        scores = [room["scores"].get(p, 0) for p in room["players"]]
        racks = ["".join(str(x) for x in hands.get(str(p)) or []) if isinstance(hands.get(str(p)), list) else "" for p in room["players"]]
        out = room["players"].index(room["ended_by"]) if room["ended"] == "out" and room["ended_by"] in room["players"] else None
        final, winner, lost = WordTiles.final(scores, racks, out)
        room["final"] = dict(zip(room["players"], final))
        room["lost"] = dict(zip(room["players"], lost))
        room["winner"] = 0 if winner == 0 else room["players"][winner - 1]

    @staticmethod
    def full(room):
        return len(room["players"]) >= room["seats"]

    @staticmethod
    def view(game, events, me, names, words=None):
        room = WordTiles.replay(game, events, me, words)
        playing = me in room["players"]
        my_turn = (WordTiles.full(room) and not room["broken"] and not room["over"] and game["state"] != "over"
                   and room["turn"] == me and len(room["rack"]) > 0)
        who = lambda p: "You" if p == me else name_of(names, p)  # noqa: E731
        lines = []
        for seq, p, what in room["lines"][-14:]:
            if what["kind"] == "play":
                ws = [w["word"] for w in what["words"]]
                said = ws[0] if len(ws) == 1 else "%s and %s" % (", ".join(ws[:-1]), ws[-1])
                text = ("You played %s for %d." % (said, what["score"])) if p == me else ("%s played %s for %d." % (who(p), said, what["score"]))
                if what.get("all"):
                    text += " All seven tiles: %d more!" % WordTiles.ALL
            elif what["kind"] == "swap":
                text = ("You swapped %d tiles." % what["n"]) if p == me else ("%s swapped %d tiles." % (who(p), what["n"]))
            elif what["kind"] == "resign":
                text = "You gave up." if p == me else "%s gave up." % who(p)
            elif what["kind"] == "skip":
                text = "Your turn took too long: it was skipped." if p == me else "%s's turn took too long: it was skipped." % who(p)
            else:
                text = "You passed." if p == me else "%s passed." % who(p)
            lines.append({"seq": seq, "text": text})
        if room["broken"]:
            status = "A turn in this game doesn't follow GZreader's rules. Update GZreader on every device and start again."
        elif room["final"] is not None:
            parts = ", ".join("%s %d" % (who(p), room["final"].get(p, 0)) for p in room["players"])
            if room["ended"] == "closed":
                status = "This game was closed on the hub: %s. Nobody wins." % parts
            else:
                status = "The game is over: %s. " % parts
                if room["ended"] == "resign":
                    status += "The others gave up, so you win!" if room["winner"] == me else ("%s wins: the others gave up." % who(room["winner"]) if room["winner"] else "")
                else:
                    status += "You win!" if room["winner"] == me else ("%s wins." % who(room["winner"]) if room["winner"] else "A draw.")
        elif room["over"]:
            status = "The game is over. Counting the tiles left…"
        elif not playing:
            status = "You can join this game." if not WordTiles.full(room) else "You're watching this game."
        elif not WordTiles.full(room):
            more = room["seats"] - len(room["players"])
            status = "Waiting for %s. Anyone on the hub can join from their Kindle or this page." % ("1 more player" if more == 1 else "%d more players" % more)
        elif my_turn:
            status = "Your turn: tap a tile on your rack, then a square. Play it when your word is down."
        else:
            status = "Waiting for %s." % who(room["turn"])
        return {"status": status, "seat": playing or None, "full": WordTiles.full(room), "over": room["over"], "broken": room["broken"],
                "board": "".join(room["board"]), "rack": room["rack"] if playing else "", "left": room["left"], "my_turn": my_turn,
                "scores": [{"name": who(p), "score": (room["final"] or room["scores"]).get(p, 0), "turn": not room["over"] and room["turn"] == p and WordTiles.full(room),
                            "out": p in room["resigned"], "me": p == me} for p in room["players"]],
                "last": room["last"]["tiles"] if room["last"] and room["last"].get("tiles") else None,
                "can_swap": room["left"] >= WordTiles.RACK, "words_ok": words is not None,
                # (not for someone who gave up already: they're out, and Leave game takes it off their lists)
                "may_resign": playing and not room["over"] and me not in room["resigned"], "lines": lines,
                "bonus": {str(i): b for i, b in BONUS_SQUARES.items()}, "values": {l: v for l, (_n, v) in WordTiles.TILES.items()}}

    @staticmethod
    def act(name, game, events, me, data, words=None):
        room = WordTiles.replay(game, events, me, words)
        if me not in room["players"]:
            return None, "not_playing"
        if room["over"] or game["state"] == "over":
            return None, "over"
        if name == "resign":
            act = room["active"]
            if me not in act:
                # (out already. Asked again, it used to count the two still playing as all that were left, and end
                # their game with one of them the winner)
                return None, "out"
            if room["turn"] == me and len(act) > 2:
                return {"kind": "move", "body": {"type": "resign"}, "turn": room["after"](me)}, None
            event = {"kind": "resign", "body": {"by": me}}
            if len(act) <= 2:
                other = next((p for p in act if p != me), 0)
                event["over"] = {"reason": "resign", "by": me, "winner": other or 0}
            return event, None
        if not WordTiles.full(room):
            return None, "waiting"
        if room["broken"]:
            return None, "over"
        if room["turn"] != me:
            return None, "not_your_turn"
        event = {"kind": "move"}
        scoreless, over = room["scoreless"], None
        if name == "play":
            tiles = []
            for t in data.get("tiles") if isinstance(data.get("tiles"), list) else []:
                if not isinstance(t, dict):
                    return None, "bad_move"
                tiles.append({"i": number(t.get("i")), "l": t.get("l") if isinstance(t.get("l"), str) else "", "blank": t.get("blank") is True})
            if not tiles or any(t["i"] is None for t in tiles):
                return None, "bad_move"
            got, why, bad = WordTiles.check(room["board"], tiles, words)
            if not got:
                return None, ("not_a_word:" + bad) if why == "word" else "tiles_" + why
            spent = WordTiles.spent(tiles)
            if WordTiles.without(room["rack"], spent) is None:
                return None, "not_on_rack"
            event["body"] = {"type": "play", "tiles": [dict({"i": t["i"], "l": t["l"].upper()}, **({"b": True} if t["blank"] else {})) for t in tiles]}
            event["spend"] = spent
            draw = min(len(spent), room["left"])
            if draw:
                event["draw"] = draw
            scoreless = 0
            if len(room["rack"]) == len(spent) and room["left"] == 0:
                over = {"reason": "out", "by": me}
        elif name == "swap":
            letters = data.get("letters")
            if room["left"] < WordTiles.RACK:
                return None, "no_swap"
            if not (isinstance(letters, list) and letters and all(isinstance(l, str) for l in letters)) or WordTiles.without(room["rack"], letters) is None:
                return None, "bad_move"
            event.update(body={"type": "swap", "n": len(letters)}, spend=letters, secret=True, back=True, draw=len(letters))
            scoreless += 1
        elif name == "pass":
            event["body"] = {"type": "pass"}
            scoreless += 1
        else:
            return None, "not_found"
        if over is None and scoreless >= 2 * len(room["active"]):
            over = {"reason": "stuck", "by": me}
        if over:
            event["over"] = over
            event.pop("draw", None)
        else:
            event["turn"] = room["after"](me)
        return event, None

    @staticmethod
    def follow(game, events, me):
        """Your first seven, once you're in (as the Kindle draws them when it opens the room)."""
        if me in game["players"] and game["state"] != "over" and not any(e.get("kind") == "draw" and e.get("by") == me for e in events):
            return {"first_draw": WordTiles.RACK}
        return None

    @staticmethod
    def glance(game, events, words=None):
        room = WordTiles.replay(game, events, None, words)
        out = {"scores": {str(p): (room["final"] or room["scores"]).get(p, 0) for p in room["players"]},
               "board": "".join("0" if ch == "." else "1" for ch in room["board"])}
        if room["final"] is not None:
            out.update(final=True, winner=room["winner"])
        return out


WordTiles.quiet = staticmethod(lambda e: e.get("kind") == "draw")
KIND_RULES["wordtiles"] = WordTiles
from . import boards as _boards  # noqa: E402
BONUS_SQUARES.update(_boards.BONUS)


# ---------------------------------------------------------------- the pages and what their script asks for
# ---------------------------------------------------------------- the tables the hub referees (gzhub/tables.py)
class Table:
    """A table game as this page's games are asked about theirs. Its rules aren't played again from the events here:
    the hub has the table (tables.py), and the page draws what tables.view says, as a Kindle does."""
    TABLE, TURNS, RULES = True, False, 1

    def __init__(self, rules):
        self.rules = rules
        # (a game for one number of players only doesn't ask how many: "Open game")
        self.KIND, self.TITLE, self.SEATS = rules.KIND, rules.TITLE, rules.MAX
        self.SEAT_CHOICES = tuple(rules.SEAT_CHOICES) if len(rules.SEAT_CHOICES) > 1 else None

    def setup(self, seats=None):
        return self.rules.setup(seats)

    def view(self, game, events, me, names, hub=None):
        table = tables.view(hub, game, me)
        playing = table["state"] == "playing" and table["me"] is not None
        return {"table": table, "status": table["status"], "my_turn": table["my_turn"],
                "lines": [{"seq": i, "text": text} for i, text in enumerate(table.get("said") or [])],
                "may_resign": playing and not any(s["me"] and s["out"] for s in table["seats"]),
                "over": table["state"] == "over"}

    @staticmethod
    def follow(game, events, me):
        return None

    @staticmethod
    def quiet(event):
        return True


for _rules in tables.GAMES.values():
    KIND_RULES[_rules.KIND] = Table(_rules)


ROOM_PATH = re.compile(r"/play/api/(\d+)(?:/([a-z]+))?")
GUEST_PATH = re.compile(r"/play/guest/api/(\d+)(?:/([a-z]+))?")
PAGE_PATH = re.compile(r"/play/(\d+)")
SOLO_PAGE = re.compile(r"/play/solo/([a-z]+)")
CHALLENGE_PAGE = re.compile(r"/play/challenge/(\d+)")
CHALLENGE_PATH = re.compile(r"/play/api/challenge/(\d+)(?:/([a-z]+))?")
SOLO_PATH = re.compile(r"/play/api/solo/([a-z]+)(?:/([a-z]+))?")
WHY = {
    "not_your_turn": "It's not your turn.", "stale": "The board changed. Have another look.", "over": "The game is over.",
    "theme_limit": "Delete a set under Customization → Card themes to make room.",
    "waiting": "Wait for someone to join.", "bad_move": "That move isn't allowed.", "not_playing": "You're not playing in this game.",
    "full": "That game is full.", "not_found": "There's no such game.", "kind_off": "That game is turned off on this hub.",
    "too_many": "You have too many games going on. Finish one first.", "no_keep": "They're not ready yet.",
    "word_letters": "Only the letters A to Z, and spaces between words.", "word_long": "At most 24 characters.",
    "word_short": "At least 3 letters.", "not_on_rack": "Those tiles aren't on your rack.", "no_swap": "You can swap only while the bag has 7 tiles or more.",
    "tiles_none": "Lay some tiles first.", "tiles_taken": "A square there is taken.", "tiles_line": "Lay your tiles in one row or one column.",
    "tiles_gap": "Your tiles must make one line, with no gaps.", "tiles_start": "The first word must cover the star in the middle.",
    "tiles_alone": "Your word must join the tiles on the board.", "tiles_short": "A word is two letters or more.",
    "tiles_nolist": "The hub couldn't get GZreader's word list to check words. Try again later.", "not_in_hand": "The hub doesn't have those tiles on your rack.", "not_a_line": "That isn't a line of called numbers yet.", "empty": "Every ball has been called.", "kept_already": "That's done already.", "out_of_date": "This page is out of date. Load it again.",
    "no_link": "This link has ended, or it isn't for this hub. Ask whoever invited you for a new one.",
    "no_games": "There's no game for you here now. Ask whoever invited you to start one.",
    "not_again": "That can't be played again here.", "next_taken": "Someone asked first: have a look.",
    "too_many_guests": "You have the most guests the hub keeps. A guest not played with for a month is forgotten; or use a name you've used before.",
    "bad_request": "That didn't work.",
    "too_many_people": "That's more people than this game takes.",
    "five_short": "Five letters, A to Z.", "five_word": "That isn't in the word list.",
    "five_list": "Choose an everyday word: the hub hasn't got the full word list yet.",
    "five_first": "Choose your own word first.", "five_wait": "The other player is still choosing a word.",
    "bad_every": "A ball every 5 to 60 seconds: choose one of those.",
    "not_maker": "Only whoever made the game can change that.",
    "not_closer": "Only whoever started a game, or a manager of your hub, can close it.",
    "out": "You gave up this game already.",
    "bad_players": "Someone you asked isn't on the hub any more.",
    "nobody": "Choose who to invite.",
    "bad_code": "That code isn't right, or it has ended. Check it with whoever gave it to you.",
    "name_taken": "Someone already plays here by that name. If that's you, use the phone or the link you played with before; or add a letter to your name.",
    "too_many_tries": "Too many wrong codes. Wait a few minutes, then try again.",
    "busy": "The hub couldn't make a code just now. Try again.",
}
for _why, _said in tables.WHY.items():
    WHY.setdefault(_why, _said)  # (what a table's rules refuse, where the games before didn't say it already)
FILES = {"/static/cardart.js": ("cardart.js", "text/javascript; charset=utf-8"), "/static/play.js": ("play.js", "text/javascript; charset=utf-8"), "/static/join.js": ("join.js", "text/javascript; charset=utf-8")}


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


def may_join(game, me):
    """Whether `me` can take a seat in `game` (as Games.join decides): an open game's free seats are anyone's, but a
    seat kept for someone asked (a guest with a link too) is theirs."""
    asked = me in game["invited"]
    return me not in game["players"] and game["state"] != "over" and (game["open"] or asked) and \
        len(game["players"]) + (0 if asked else len(game["invited"])) < game["seats"]


def room_summary(game, me, names):
    players = game["players"]
    return {"id": game["id"], "kind": game["kind"], "title": KIND_RULES[game["kind"]].TITLE, "state": game["state"],
            "mine": me in players, "by": name_of(names, game["by"]), "players": [name_of(names, p) for p in players],
            "seats": game["seats"], "my_turn": game["turn"] == me and game["state"] != "over", "updated": game["updated"],
            "can_join": may_join(game, me)}


def post(g, game, me, event):
    """Put an event a page made on the game's list, as a Kindle would: None, or why not."""
    if event.get("draw") is True:
        drawn = g.draw(game["id"], me, 1, game["seq"], False)
        return None if drawn[0] is not None or drawn[1] == "auto" else drawn[1]
    if event.get("first_draw"):
        drawn = g.draw(game["id"], me, event["first_draw"], None, True)
        return None if drawn[0] is not None else drawn[1]
    seq, why = g.add_event(game["id"], me, game["seq"] if event["kind"] == "move" else None, event["kind"], event.get("body"),
                           turn=event.get("turn"), over=event.get("over"), set_turn="turn" in event,
                           keep=event.get("keep"), probe=event.get("probe"), spend=event.get("spend"),
                           secret=event.get("secret") is True, back=event.get("back") is True, refill=event.get("draw") or 0, drawn=[])
    return None if seq is not None else why


def extra(hub, kind):
    """What a kind's rules need besides the game: Word Tiles, the word list; a table the hub referees, the hub."""
    if getattr(kind, "TABLE", False):
        return {"hub": hub}
    return {"words": game_words(hub)} if getattr(kind, "NEEDS_WORDS", False) else {}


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


def glance(hub, game_id, me):
    """What the hub's lists show of a game (its glance), as a Kindle sends it after its turn."""
    g = hub.games
    game = g.game(game_id)
    kind = KIND_RULES[game["kind"]]
    if game and me in game["players"] and hasattr(kind, "glance"):
        g.set_glance(game_id, me, kind.glance(game, all_events(g, game_id, game["seq"], me), **extra(hub, kind)))


def skip_to(hub, game, me):
    """Whose turn a late one's becomes when another player skips it (games.skip). In Word Tiles: the next player still
    in the game, as its Kindles count it. Someone who gave up or left keeps their seat there, and it's never their
    turn; given the next seat, the hub waited on them while everyone's Kindle said it was the next player's, whose
    move the hub then refused. When the hub's turn has strayed onto someone who's out, it goes back to whose it is.
    None for any other game (the next seat), or when there's nobody to say."""
    if not game or game["kind"] != "wordtiles" or game["state"] == "over" or game["turn"] is None:
        return None
    g = hub.games
    room = WordTiles.replay(dict(game, my_keep=g.keep_of(game["id"], me)), all_events(g, game["id"], game["seq"], me), me, game_words(hub))
    if room["over"] or room["broken"]:
        return None
    late = game["turn"]
    if room["turn"] is not None and room["turn"] != late:
        return room["turn"]
    return room["after"](late)


# Leave game (the owner, 2026-12-21: "any player should be able to close a game their in, it should say leave game, and
# show a message that they are forfeiting"). Anyone in a game that's on can leave it: from the lists of games (a
# Kindle's Your online games, this page's) and from a game's own page. What leaving does depends on the game and how far
# it's got. `how` is the word for it, and whoever leaves is told before anything is done:
#   "forfeit": two are playing: it ends, and the other (`to`) wins. The game's own Give up.
#   "out": more are playing (or it's a Bingo room with balls called): they're out of it, and it goes on.
#   "end": Hangman, for whoever chose the word: it ends for everyone, and nobody wins.
#   "room": it hasn't begun (a Bingo room before the first ball, a table before it's dealt, Hangman's guessers before
#           there's a word): nothing to forfeit; they're just out of it.
#   "off": they gave up in it already and it's still going: it comes off their lists (once: then there's no more
#          leaving it).
#   "close": nobody else is in it: it closes.
# `heir`: they made it and it goes on, so it passes to that player (games.unseat). A game left that goes on is off the
# lists of whoever left (games.hide, when the game keeps their place; else they're a player no more).
LEAVE_SAID = {
    "forfeit": "You forfeit the game.",
    "out": "You forfeit the game. It goes on without you.",
    "end": "You forfeit the game, and it ends for everyone: nobody wins.",
    "room": "It hasn't begun, so there's nothing to forfeit: you just leave it.",
    "off": "You gave up in it already. It comes off your list of games.",
    "close": "Nobody else is in it, so it closes.",
}


def leave_plan(hub, game, me):
    """What leaving `game` would be for `me`: {how, do, to, heir, …} (see above; `do`: how the hub does it), or None
    when there's no leaving it: they aren't one of its players, it's over, or it's a challenge (each plays that
    alone; whoever made it can close it)."""
    if not game or game["state"] == "over" or me not in game["players"] or game["kind"] not in KIND_RULES:
        return None
    g, kind, game_id = hub.games, KIND_RULES[game["kind"]], game["id"]
    if "setup" not in game:
        game = g.game(game_id)  # (one from a list of games, which leaves the setup out: the rules want it)
        if not game:
            return None
    others = [p for p in game["players"] if p != me]
    if not others:
        return {"how": "close", "do": "close"}
    # (theirs, and it goes on: whose it becomes, as games.unseat chooses)
    heir = next((p for p in others if not hub.db.is_guest(p)), others[0]) if game["by"] == me else None
    if game["kind"] == "bingo":
        return {"how": "out" if g.last_draw(game_id) is not None else "room", "do": "unseat", "heir": heir}
    if getattr(kind, "TABLE", False):
        table = tables.load(hub.db, game_id)
        if table is None:
            return {"how": "room", "do": "unseat", "heir": heir}
        state, _rev, seats = table
        outs = state.get("out") or []
        if me not in seats:
            return None
        seat = seats.index(me)
        if seat in outs:
            return None if game_id in g.hidden(me) else {"how": "off", "do": "hide"}
        rest = [s for s in range(len(seats)) if s != seat and s not in outs]
        if game["kind"] == "wordcoop":
            if rest and not game["setup"].get("computer"):
                return {"how": "out", "do": "table", "hide": True}
            return {"how": "end", "do": "table"}
        if len(rest) <= 1:
            return {"how": "forfeit", "do": "table", "to": seats[rest[0]] if rest else None}
        return {"how": "out", "do": "table", "hide": True}
    events = all_events(g, game_id, game["seq"], me)
    if game["kind"] == "hangman":
        room = Hangman.replay(game, events)
        if Hangman.is_over(game, room):
            return None
        if me == game["by"]:
            return {"how": "end", "do": "resign"}
        guessers = Hangman.guessers(game, room)
        if len(guessers) <= 1:
            return {"how": "forfeit", "do": "resign", "to": game["by"]}
        # (one guesser of several: out of the game, the go passed on when it was theirs)
        mine = Hangman.next(game, room) == me
        return {"how": "out" if room["g"] else "room", "do": "unseat", "pass": mine, "turn": Hangman.after(game, room, me) if mine else None}
    if game["kind"] == "wordtiles":
        room = WordTiles.replay(dict(game, my_keep=g.keep_of(game_id, me)), events, me, game_words(hub))
        if room["over"]:
            return None
        if me not in room["active"]:
            return None if game_id in g.hidden(me) else {"how": "off", "do": "hide"}
        rest = [p for p in room["active"] if p != me]
        if len(rest) <= 1:
            return {"how": "forfeit", "do": "resign", "to": rest[0] if rest else None}
        return {"how": "out", "do": "resign", "hide": True}
    if game["kind"] == "wordguess":
        room = WordDuel.replay(game, events)
        if WordDuel.settled(room):
            return None
        # (finished their own guesses and waiting on the other: the game has no Give up for that, so the hub writes it)
        return {"how": "forfeit", "do": "resign", "to": others[0], "direct": me in room["done"]}
    return {"how": "forfeit", "do": "resign", "to": others[0]}  # (the other games for two: Mancala, Mosaic, Battleship)


def leave_said(plan, names):
    """What leaving will do, in a line or two: said before it's done (the page's own words; a Kindle has its own)."""
    said = LEAVE_SAID[plan["how"]]
    if plan["how"] == "forfeit" and plan.get("to") is not None:
        said = "You forfeit the game, and %s wins." % name_of(names, plan["to"])
    if plan.get("heir") is not None:
        said += " You made it, so it passes to %s." % name_of(names, plan["heir"])
    return said


def leave_word(hub, game, me, names=None):
    """{how, to, heir, said} for a list or a page (None when there's no leaving it)."""
    plan = leave_plan(hub, game, me)
    if plan is None:
        return None
    names = names if names is not None else {p["id"]: p["name"] for p in hub.games.people()}
    return {"how": plan["how"], "to": plan.get("to"), "heir": plan.get("heir"), "said": leave_said(plan, names)}


def leave(hub, game, me, now=None):
    """`me` leaves `game` (see above): (the word for how it went, the game as it is now) or (None, why). All of it
    is done or none of it, with the hub's lock held from deciding what leaving is to doing it."""
    g = hub.games
    if not game:
        return None, "not_found"
    game_id = game["id"]
    with tables.Whole(hub.db) as whole:
        game = g.game(game_id)  # (asked again with the lock held)
        plan = leave_plan(hub, game, me)
        if plan is None:
            if not game or me not in game["players"] or game["kind"] not in KIND_RULES:
                return None, "not_found"
            if game["state"] != "over" and game_id not in g.hidden(me):
                # (won already, and the hub not told yet: told now, as it is when one of its players looks at it)
                follow(g, game_id, me)
                game = g.game(game_id)
            return None, "over" if game["state"] == "over" else "not_found"
        why = leave_do(hub, game, me, plan, int(now if now is not None else time.time()))
        if why:
            whole.undo = True
            return None, why
        if plan.get("hide"):
            g.hide(game_id, me)
        hub.log("play: game %d (%s) left: %s" % (game_id, game["kind"], plan["how"]))
        return plan["how"], g.game(game_id)


def leave_do(hub, game, me, plan, now):
    """leave's work, with the lock held: None, or why not."""
    g, game_id, do = hub.games, game["id"], plan["do"]
    if do == "close":
        return g.close(game_id, me)[1]
    if do == "unseat":
        return g.unseat(game_id, me, turn=plan.get("turn"), set_turn=plan.get("pass") is True)[1]
    if do == "hide":
        return None if g.hide(game_id, me) else "not_found"
    if do == "table":
        return tables.move(hub, game_id, me, "resign", {}, now)
    # (the game's own rule for giving up, as its Give up does it: the others' Kindles know it already)
    kind = KIND_RULES[game["kind"]]
    if plan.get("direct"):
        event = {"kind": "resign", "body": {"by": me}, "over": {"winner": plan.get("to") or 0, "resigned": me}}
    else:
        event, why = kind.act("resign", dict(game, my_keep=g.keep_of(game_id, me)), all_events(g, game_id, game["seq"], me), me, {},
                              **extra(hub, kind))
        if not event:
            return why or "bad_move"
    why = post(g, game, me, event)
    if why:
        return why
    follow(g, game_id, me)
    glance(hub, game_id, me)
    return None


# (the games offered again at the end, in a Kindle's order: gzreader_gameagain.lua's KINDS)
AGAIN_ORDER = ("wordtiles", "mancala", "mosaic", "hangman", "battleship", "bingo", "wordguess") + hubgames.TABLE_KINDS
CLOSED = "This game was closed on the hub. Nobody wins."  # (as gzreader_wordguessroom.lua says it)


def again_state(hub, game, me, names, guest=False):
    """At the end of a game with people, what its page offers, as a Kindle's table asks (gzreader_gameagain.lua):
    `kinds`, the games the same people can play again (a guest: this one only); `next`, the game made after it
    that the one looking may see (an invite to answer, or one they're in). None for a game that doesn't ask (still
    going, nobody joined, closed on the hub's Games page)."""
    if game["state"] != "over" or me not in game["players"] or len(game["players"]) < 2:
        return None
    if (game.get("result") or {}).get("closed"):
        return None
    g = hub.games
    off = g.household()["off"]
    count = len(game["players"])
    kinds = [k for k in AGAIN_ORDER if k in KIND_RULES and k not in off and KIND_RULES[k].SEATS >= count and (k == game["kind"] or not guest)]
    kinds.sort(key=lambda k: k != game["kind"])  # (Play again first, then the others in their order)
    out = {"kinds": [{"kind": k, "title": KIND_RULES[k].TITLE} for k in kinds],
           "with": [name_of(names, p) for p in game["players"] if p != me]}
    # Only offer categories that contain an eligible alternative. Keep the rematch separate.
    out["categories"] = []
    for tab in gameboard.TABS:
        choices = [k for k in kinds if k != game["kind"] and gameboard.TAB_OF[k] == tab["id"]]
        if choices:
            out["categories"].append(dict(id=tab["id"], title=tab["title"], kinds=choices))
    out["category"] = gameboard.TAB_OF[game["kind"]]
    nxt = g.next_of(game["id"], me)
    if nxt and nxt["kind"] in KIND_RULES:
        out["next"] = {"id": nxt["id"], "kind": nxt["kind"], "title": KIND_RULES[nxt["kind"]].TITLE, "by": name_of(names, nxt["by"]),
                       "mine": nxt["by"] == me, "asked": me in nxt["invited"], "playing": me in nxt["players"], "over": nxt["state"] == "over"}
    return out


def room_state(hub, game, me, guest=False, manager=False):
    """What a game's page draws. `may_close`: the one looking may close the game (its maker, or `manager`: they manage
    the hub; never a guest with a link)."""
    g = hub.games
    from . import computer
    game = computer.advance(hub, game)
    names = {p["id"]: p["name"] for p in g.people()}
    events = all_events(g, game["id"], game["seq"], me)
    kind = KIND_RULES[game["kind"]]
    view = kind.view(dict(game, my_keep=g.keep_of(game["id"], me)), events, me, names, **extra(hub, kind))
    going = game["state"] != "over"
    status = view.get("status")
    if going and (game["invited"] or not game["open"]) and isinstance(status, str) and ANYONE in status:
        # (the games say anyone can join; seats are kept for those asked, and a game that isn't open takes the rest
        # with a code only (people without a Kindle): say who it waits for)
        free = game["seats"] - len(game["players"]) - len(game["invited"])
        more = "1 more" if free == 1 else "%d more" % free
        asked = [name_of(names, p) for p in game["invited"]]
        asked = (asked[0] if len(asked) == 1 else "%s and %s" % (", ".join(asked[:-1]), asked[-1])) if asked else None
        if game["open"]:
            said = ("Waiting for %s to join." % asked) if free <= 0 else \
                "Waiting for %s to join, and %s: anyone on the hub can join from their Kindle or this page." % (asked, more + (" player" if free == 1 else " players"))
        elif asked:
            said = ("Waiting for %s to join." % asked) if free <= 0 else "Waiting for %s to join, and %s with the game's code." % (asked, more)
        else:
            said = "Waiting for %s to join with the game's code." % more
        view = dict(view, status=said)
    elif going and isinstance(status, str) and status == "You can join this game." and not may_join(game, me):
        view = dict(view, status="You're watching this game.")
    elif not going and (game.get("result") or {}).get("closed") and "closed" not in str(status):
        # (closed, from the hub's Games page, a Kindle's Your games or a page: nobody won, whatever the board would
        # make of it. Mosaic and Word Tiles say so themselves, with the scores as they stood.)
        view = dict(view, status=CLOSED)
    return dict(view, id=game["id"], kind=game["kind"], title=kind.TITLE, seq=game["seq"], state=game["state"], me=me,
                players=[{"id": p, "name": name_of(names, p), "me": p == me} for p in game["players"]],
                can_join=may_join(game, me),
                by=name_of(names, game["by"]), asked=me in game["invited"], invited=[{"name": name_of(names, p), "me": p == me} for p in game["invited"]],
                again=again_state(hub, game, me, names, guest),
                may_close=not guest and g.may_close(game, me, manager),
                # (Leave game: what leaving would be for the one looking, and the line that says so before it's done)
                leave=leave_word(hub, game, me, names),
                # (a guest without a Kindle asked here, with a link: a player, while there's a seat; not a guest themselves)
                can_invite_guest=not guest and me in game["players"] and going and len(game["players"]) + len(game["invited"]) < game["seats"])


def solo_view(p, games, lists):
    """A puzzle on your own as its page draws it: the game, with what a new one can be (gzhub/gameboard.py)."""
    view = dict(p.view(games, lists), kind=p.KIND, title=p.TITLE, what=p.WHAT)
    view.setdefault("levels", p.KIND in gameboard.level_kinds())
    if view.get("themed"):
        season = gameboard.puzzles.season_now()
        view["season"] = season["title"] if season else None
    return view


def challenge_state(hub, game, me, manager=False, lists=None):
    """A challenge as its page draws it: the player's own copy of the puzzle (as a puzzle on your own is drawn: its
    view, with `game` None when there's nothing of it to show: not joined, over before they finished, finished on a
    Kindle, or one the hub can't deal), and `challenge`: who's in it, what to say, whether the puzzle is theirs to
    play now (`live`; once they've finished, it's shown as they left it), and the results so far once they're this
    person's to see (as on a Kindle: when they've finished, or it's over; someone who's playing it sees the puzzle,
    not the others' times)."""
    g = hub.games
    names = {p["id"]: p["name"] for p in g.people()}
    setup = game["setup"]
    kind = setup.get("game")
    results = g.results_of(game["id"])
    rows, waiting = challenges.standings(g, game, me, names)
    playing, asked, over = me in game["players"], me in game["invited"], game["state"] == "over"
    result = game.get("result") if isinstance(game.get("result"), dict) else {}
    sent = results.get(me) if isinstance(results.get(me), dict) else None
    by = name_of(names, game["by"])
    live = playing and not over and sent is None
    view, cant = None, None
    if live:
        view, cant = challenges.puzzle_view(hub, game, me, lists)
        live = view is not None
    elif playing and sent is not None and challenges.load(hub.db, game["id"], me):
        view, _why = challenges.puzzle_view(hub, game, me, lists)  # (finished here: as they left it, to look at)
    title = challenges.title_of(kind)
    winner = result.get("winner") if isinstance(result.get("winner"), int) and not isinstance(result.get("winner"), bool) else None
    if over:
        if result.get("closed"):
            status = "This challenge was closed on the hub. Nobody wins."
        elif winner == me:
            status = "You won!"
        elif winner:
            status = "%s won." % name_of(names, winner)
        elif len(rows) > 1 and rows[0]["place"] == rows[1]["place"] and rows[0]["done"]:
            status = "A tie for first place."
        else:
            status = "This challenge is over."
    elif asked:
        status = "%s challenges you: %s. The same puzzle for each of you. Fastest wins." % (by, title)
    elif not playing:
        status = "You're not in this challenge."
    elif sent is not None:
        status = ("Your time: %s. You'll see who won once everyone has finished." % challenges.took(sent.get("d") or 0)) if sent.get("done") is True \
            else "That counts as not finished. You'll see who won once everyone has finished."
    elif cant:
        status = challenges.WHY.get(cant, challenges.WHY["bad"])
    else:
        status = challenges.how_said(kind, hubgames.CHALLENGE_HELP)
        if setup.get("computer") == "pace":
            status = "Beat the computer time of %s. Each hint adds 30 seconds." % challenges.took(challenges.PACE[kind])
    shown = over or sent is not None or not (playing or asked)
    if not shown:
        rows, waiting = [], []
    info = {"id": game["id"], "game": kind, "name": str(setup.get("title") or title)[:80], "by": by, "mine": game["by"] == me,
            "with": [name_of(names, p) for p in game["players"] + game["invited"] if p != me], "asked": asked, "playing": playing,
            "over": over, "closed": bool(result.get("closed")), "sent": sent is not None, "live": live, "status": status, "cant": cant,
            "results": shown, "standings": rows, "waiting": waiting, "may_close": g.may_close(game, me, manager), "help": hubgames.CHALLENGE_HELP}
    return dict(view or {"kind": kind, "title": title, "what": "", "game": None}, challenge=info, title=title + " challenge")


def start_challenge(handler, me, data):
    """Challenge friends, from a puzzle's card on the page (a Kindle's Challenge friends…): a challenge of `kind` with
    the people ticked asked to it. A word puzzle's is made from the words of the set this person is playing."""
    hub = handler.hub
    kind, invite = data.get("kind"), data.get("invite")
    if kind not in challenges.GAMES:
        return refusal(handler, "bad_kind")
    if not isinstance(invite, list) or not all(isinstance(n, int) and not isinstance(n, bool) for n in invite) or me in invite or len(set(invite)) != len(invite):
        return refusal(handler, "bad_request")
    timed = data.get("computer") is True
    if timed and invite:
        return refusal(handler, "bad_players")
    if not timed and not invite:
        return challenge_refusal(handler, "nobody_asked")
    if len(invite) > challenges.MAX_ASKED:
        return refusal(handler, "too_many_people")
    # (people with a place on the hub: a guest's page shows only the table games they're asked to, so not a challenge)
    people = {p["id"] for p in hub.games.people() if p.get("guest_of") is None}
    if any(n not in people for n in invite):
        return refusal(handler, "bad_players")
    record, _rev = solo.read(hub.db, me)
    spec, why = challenges.spec_for(kind, record, lists=game_lists(hub) if kind in challenges.LISTS else None)
    if not spec:
        return challenge_refusal(handler, why)
    if timed:
        from . import computer
        with hub.db.lock:
            opponent = computer.player(hub.db)
            game, why = hub.games.create(me, hubgames.CHALLENGE, [opponent], challenges.setup_for(kind, spec, 1), computer="pace")
            if game:
                hub.games.add_event(game["id"], opponent, None, "result", {"done": True, "d": challenges.PACE[kind], "h": 0})
    else:
        game, why = hub.games.create(me, hubgames.CHALLENGE, None, challenges.setup_for(kind, spec, len(invite)), None, False, invite=invite)
    if not game:
        return refusal(handler, "too_many_people" if why == "bad_players" else why)
    hub.log("play: %s made a %s challenge on the hub's page with %d asked" % (me, kind, len(invite)))
    return handler.json(200, {"id": game["id"]})


def challenge_refusal(handler, why):
    """Why something asked of a challenge wasn't done, said for the page (the puzzle's own words where it has them)."""
    said = challenges.WHY.get(why) or gameboard.WHY.get(why) or WHY.get(why, "That didn't work.")
    status = 404 if why == "not_found" else 409 if why in ("over", "done", "done_already", "not_playing", "not_closer", "kind_off", "full") else 400
    return handler.json(status, {"error": why, "why": said})


def challenge(handler, game, part, get, me, data, manager=False):
    """One challenge's part of the page's API: the challenge, join (say yes), decline, close, and a move in its puzzle."""
    hub = handler.hub
    g = hub.games
    kind = game["setup"].get("game")
    p = challenges.PUZZLES.get(kind)
    lists = game_lists(hub) if p is not None and (getattr(p, "NEEDS_LISTS", False) or part == "guess") else None
    if part is None and get:
        return handler.json(200, challenge_state(hub, game, me, manager, lists))
    if get or part is None:
        return refusal(handler, "not_found")
    if part == "join":
        joined, why = g.join(game["id"], me)
        return handler.json(200, challenge_state(hub, joined, me, manager, lists)) if joined else challenge_refusal(handler, why)
    if part == "decline":
        declined, why = g.decline(game["id"], me)
        return handler.json(200, {"ok": True}) if declined else challenge_refusal(handler, why)
    if part == "close":
        closed, why = handler.close_game(me, game, manager, "their Play page")
        return handler.json(200, challenge_state(hub, closed, me, manager, lists)) if closed else challenge_refusal(handler, why)
    result, why = challenges.act(hub, game, me, part, data, lists)
    if result is None:
        return challenge_refusal(handler, why)
    if result.get("sent"):
        hub.log("play: %s finished challenge %d on the hub's page" % (me, game["id"]))
    return handler.json(200, dict(challenge_state(hub, g.game(game["id"]), me, manager, lists), result=result))


def page_html(pages, config, user, csrf, game_id=None, solo=None, challenge=None):
    """The Play tab's page: the script draws it (static/play.js); without it, a line saying so. `challenge`: a
    challenge's number, with `solo` the puzzle it's of (its page is drawn as that puzzle's)."""
    prefix = pages.escape(config.prefix)
    # (the list of games: under the Games tab's heading and its own tabs; a game or puzzle has its own heading)
    head = "" if game_id or solo else '<style>%s</style><div class="userhead"><h1>Games</h1></div>%s' % (pages.NOTES_STYLE, pages.games_tabs(config, "play"))
    if not game_id and solo in (None, "meowdoku"):
        # Fixed vector drawings exported from the reader, never supplied by a player.
        faces = play_data()["cats"]
        head += '<svg width="0" height="0" aria-hidden="true" style="position:absolute"><defs>' + "".join(
            '<symbol id="cat-%d" viewBox="0 0 100 100">%s</symbol>' % (i, face)
            for i, face in enumerate(faces, 1) if solo or i == 1) + '</defs></svg>'
    body = (head + '<style>%s</style>'
            '<div id="play" class="play" data-prefix="%s" data-csrf="%s"%s><p class="note">Loading…</p>'
            '<noscript><p class="note">Playing here needs JavaScript.</p></noscript></div>'
            '<script src="%s/static/cardart.js"></script><script src="%s/static/play.js"></script>'
            % (style().replace("</", ""), prefix, pages.escape(csrf),
               (' data-game="%d"' % game_id) if game_id else
               (' data-solo="%s"%s' % (pages.escape(solo), (' data-challenge="%d"' % challenge) if challenge else "")) if solo else "", prefix, prefix))
    return pages.page(config, "Play" if game_id or solo else "Games", body, user, csrf, "play")


def guest_page_html(pages, config):
    """The page a guest's link opens (/play/guest#…), drawn by the same script. The script reads the link's secret
    from after the #, which a browser never sends: it isn't in any address the hub or a proxy sees."""
    prefix = pages.escape(config.prefix)
    body = ('<style>%s</style>'
            '<div id="play" class="play guestplay" data-prefix="%s" data-guest="1"><p class="note">Loading…</p>'
            '<noscript><p class="note">Playing here needs JavaScript.</p></noscript></div>'
            '<script src="%s/static/cardart.js"></script><script src="%s/static/play.js"></script>' % (style().replace("</", ""), prefix, prefix, prefix))
    from . import webapp  # (added to a home screen, a guest's page opens at /join)
    return webapp.for_guest(config, pages.page(config, "Play", body))


def join_page_html(pages, config):
    """The /join page (static/join.js): a game's code, then a name, for people without a Kindle; and the games of the
    guests this browser already is. A code in the address (from a QR code) comes after the #, which a browser never
    sends."""
    prefix = pages.escape(config.prefix)
    body = ('<style>%s</style>'
            '<div id="join" class="play joinplay" data-prefix="%s"><p class="note">Loading…</p>'
            '<noscript><p class="note">Joining a game needs JavaScript.</p></noscript></div>'
            '<script src="%s/static/join.js"></script>' % (style().replace("</", ""), prefix, prefix))
    from . import webapp
    return webapp.for_guest(config, pages.page(config, "Join a game", body))


def join(handler, path, get):
    """/join: people without a Kindle join a game with the code a player gave them (games.py's join_by_code): the page,
    its script, and POST /join/api {code, name, known} → {joined, token, game, title, host}, or {need_name, title,
    host, left} when the code is right and a name is wanted. Open to anyone: wrong codes are counted, from the address
    they came from and in all, and too many make everyone wait (429 too_many_tries)."""
    import os
    from . import pages
    hub, config = handler.hub, handler.hub.config
    if path == "/static/join.js" and get:
        name, ctype = FILES[path]
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", name), "rb") as handle_:
            return handler.reply(200, handle_.read(), ctype)
    if path == "/join" and get:
        return handler.reply(200, join_page_html(pages, config), scripted=True)
    if path != "/join/api" or get:
        return handler.reply(404, pages.message(config, "Not found", "There's nothing at this address."))
    where = handler.origin() or "?"
    if hub.join_tries.blocked(where) or hub.join_tries_all.blocked("all"):
        return handler.json(429, {"error": "too_many_tries", "why": WHY["too_many_tries"]})
    data = handler.body_json()
    if not isinstance(data, dict):
        return refusal(handler, "bad_request")
    name = data.get("name") if isinstance(data.get("name"), str) else None
    out, why = hub.games.join_by_code(data.get("code"), name, data.get("known"), kinds=KIND_RULES)
    if why == "bad_code":
        hub.join_tries.failed(where)
        hub.join_tries_all.failed("all")
        return handler.json(404, {"error": "bad_code", "why": WHY["bad_code"]})
    if why and why != "need_name":
        return refusal(handler, why)
    game = out["game"]
    names = {p["id"]: p["name"] for p in hub.games.people()}
    title, host = KIND_RULES[game["kind"]].TITLE, name_of(names, out["host"])
    if why == "need_name":
        return handler.json(200, {"need_name": True, "title": title, "host": host,
                                  "left": max(0, game["seats"] - len(game["players"]) - len(game["invited"]))})
    hub.join_tries.passed(where)
    handler.note("game_code_used", "%s joined %s's %s game with a code." % (handler.who(out["guest"]), host, title), out["guest"], out["guest"])
    return handler.json(200, {"joined": True, "token": out["token"], "game": game["id"], "title": title, "host": host})


PACE_KINDS = ("wordtiles",)  # (a turn limit to choose, as a Kindle's New game with friends has: gzreader_gamefriends.lua)


def start_with_people(handler, kind, me, invite, extra, pace, theme=None):
    """New game with people, from a person's page (the owner, 2026-12-20: "invite people on the hub to a game and also
    invite people [without a Kindle] to play on their phones"): those on the hub asked (`invite`: their ids; they answer
    on their Kindle or on this page), and `extra` seats kept for people without a Kindle, who join with a code (the
    page makes one next). The game takes as many as are chosen and you (Word Tiles, Hangman), or its own seats. Not open:
    nobody else takes those seats."""
    hub = handler.hub
    if invite is None:
        invite = []
    if not isinstance(invite, list) or not all(isinstance(n, int) and not isinstance(n, bool) for n in invite) or me in invite \
            or len(set(invite)) != len(invite) or not 0 <= extra <= kind.SEATS:
        return refusal(handler, "bad_request")
    if not invite and not extra:
        return refusal(handler, "nobody")
    n = 1 + len(invite) + extra
    if n > kind.SEATS:
        return refusal(handler, "too_many_people")
    setup = kind.setup(n) if getattr(kind, "SEAT_CHOICES", None) else kind.setup()
    setup = tables.with_theme(kind.KIND, setup, theme, hub, me)
    if "seats" in setup and kind.SEATS > 2:
        setup = dict(setup, seats=max(2, n))
    if kind.KIND in PACE_KINDS and pace in (1, 3, 7):
        setup = dict(setup, pace=pace)
    game, why = hub.games.create(me, kind.KIND, None, setup, me if kind.TURNS else None, False, invite=invite or None)
    if not game:
        return refusal(handler, "too_many_people" if why == "bad_players" and n > hub.games.seats(setup) else why)
    hub.log("play: %s started a game of %s on the hub's page with %d asked and %d seats for a code" % (me, kind.KIND, len(invite), extra))
    return handler.json(200, room_state(hub, game, me))


def refusal(handler, why, status=None):
    """Why something a page asked for wasn't done, said for the page."""
    said = WHY.get(why, "That didn't work.")
    if why.startswith("not_a_word:"):
        why, said = "not_a_word", "%s isn't in the word list." % why.split(":", 1)[1]
    return handler.json(status or (404 if why in ("not_found", "no_link", "no_games") else
                                   409 if why in ("over", "not_your_turn", "stale", "full", "too_many", "kind_off", "next_taken", "too_many_guests", "not_yours", "name_taken", "busy", "not_closer", "out") else 400),
                        {"error": why, "why": said})


def play_again(hub, game, me, data, guest=False):
    """A game after this one with the same people, made by `me` (`data.kind`: this game, or another again_state
    offers): (game, None) or (None, why); `next_taken` when `me` is asked to the one made after it already."""
    g = hub.games
    names = {p["id"]: p["name"] for p in g.people()}
    again = again_state(hub, game, me, names, guest)
    want = data.get("kind") or game["kind"]
    if not again or want not in [k["kind"] for k in again["kinds"]]:
        return None, "not_again"
    kind = KIND_RULES[want]
    theme = data.get("theme") or (game["setup"].get("theme") if want == game["kind"] else None)
    if game["setup"].get("computer"):
        from . import computer
        return computer.create(hub, me, kind, game["setup"]["computer"], theme)
    setup = kind.setup(len(game["players"])) if getattr(kind, "SEAT_CHOICES", None) else kind.setup()
    setup = tables.with_theme(want, setup, theme, hub, me)
    if want == game["kind"] and "pace" in game["setup"]:
        setup = dict(setup, pace=game["setup"]["pace"])  # (the same turn limit, as a Kindle's Play again)
    return g.create(me, kind.KIND, None, setup, me if kind.TURNS else None, False, [p for p in game["players"] if p != me], after=game["id"])


def room(handler, game, part, get, me, data, guest=False, manager=False):
    """One game's part of the page's API, for someone signed in or (`guest`) a guest with a link: the game (and, held,
    its news; at its end, held till a game after it is made: `follow`), join, decline, a move, Play again, and (not a
    guest) a guest without a Kindle asked with a link, and closing the game (its maker, or `manager`: they manage
    the hub)."""
    hub = handler.hub
    g = hub.games
    game_id = game["id"]
    kind = KIND_RULES[game["kind"]]

    if part == "close" and not get:
        # (closed from the page: over for everyone, with nobody winning; the Kindles see it with their next news)
        if guest:
            return refusal(handler, "not_found")
        closed, why = handler.close_game(me, game, manager, "their Play page")
        if not closed:
            return refusal(handler, why)
        hub.log("play: game %d closed on the hub's page" % game_id)
        return handler.json(200, room_state(hub, closed, me, guest, manager))
    if part is None and get:
        if game["state"] != "over" and game["setup"].get("every"):
            g.auto(game_id)  # (a ball the hub owes, before what's asked)
        follow(g, game_id, me)
        game = g.game(game_id)
        after, wait = str(handler.query.get("after") or ""), str(handler.query.get("wait") or "")
        if after.isdigit() and wait.isdigit() and game["state"] != "over":
            g.wait(game_id, int(after), min(2, int(wait)) if game["setup"].get("computer") else int(wait))
            game = g.game(game_id)
        elif wait.isdigit() and handler.query.get("follow") == "1" and game["state"] == "over":
            g.wait_next(game_id, me, int(wait))  # (a finished game's page, till a game after it is made)
        return handler.json(200, room_state(hub, game, me, guest, manager))
    if part == "join" and not get:
        joined, why = g.join(game_id, me)
        if not joined:
            return refusal(handler, why)
        follow(g, game_id, me)
        if getattr(kind, "waiting_on", None):
            glance(hub, game_id, me)  # (a game without turns: the hub's lists say who it waits on, the one who joined too)
        return handler.json(200, room_state(hub, g.game(game_id), me, guest, manager))
    if part == "decline" and not get:
        declined, why = g.decline(game_id, me)
        return handler.json(200, {"ok": True}) if declined else refusal(handler, why)
    if part == "again" and not get:
        made, why = play_again(hub, game, me, data, guest)
        if not made:
            return refusal(handler, why)
        hub.log("play: game %d followed by game %d (%s) on the hub's page" % (game_id, made["id"], made["kind"]))
        return handler.json(200, room_state(hub, made, me, guest, manager))
    if part == "guest" and not get:
        if guest:
            return refusal(handler, "not_found")
        return handler.guest_link(me, game, data.get("name"), None)
    if part == "code" and not get:
        # (a code for people without a Kindle to join with on the /join page: a player's, not a guest's)
        if guest:
            return refusal(handler, "not_found")
        return handler.game_code(me, game)
    if part == "every" and not get:
        # (Bingo's pace, set by the room's maker: a ball every so many seconds, before and while it's on)
        every = number(data.get("every"))
        if game["kind"] != "bingo" or game["by"] != me:
            return refusal(handler, "not_maker", 409)
        if every not in Bingo.EVERY_CHOICES:
            return refusal(handler, "bad_every")
        changed, why = g.set_settings(game_id, me, every=every)
        if not changed:
            return refusal(handler, why)
        hub.log("play: game %d's pace set to %d seconds on the hub's page" % (game_id, every))
        return handler.json(200, room_state(hub, changed, me, guest, manager))
    if part == "leave" and not get:
        # (Leave game, from a list or the game's own page: what it is, leave_plan says; the page asked first)
        how, after = leave(hub, game, me)
        if how is None:
            return refusal(handler, after, None if after == "not_found" else 409)
        handler.note("game_leave", "%s left a game of %s (game %d) from %s." % (
            handler.who(me), kind.TITLE, game_id, "a guest's page" if guest else "their Play page"), me)
        if me not in after["players"]:
            return handler.json(200, {"left": how, "gone": True})  # (a player no more: there's no page of it for them)
        return handler.json(200, dict(room_state(hub, after, me, guest, manager), left=how))
    if part == "start" and not get and game["kind"] == "bingo":
        # (Bingo's Start anyway: whoever made the room starts the calling without waiting for everyone)
        started, why = g.start_anyway(game_id, me)
        if not started:
            return refusal(handler, why, None if why == "not_found" else 409)
        hub.log("play: game %d's calling started on the hub's page, without waiting" % game_id)
        return handler.json(200, room_state(hub, started, me, guest, manager))
    if part and not get and getattr(kind, "TABLE", False):
        # (a table the hub referees: what the player did goes to its rules, which put the event on the list themselves)
        if part not in ("act", "resign"):
            return refusal(handler, "not_found")
        _table, why = tables.act(hub, game_id, me, {"act": "resign"} if part == "resign" else data)
        if why:
            return refusal(handler, why, None if why == "not_found" else 409)
        return handler.json(200, room_state(hub, g.game(game_id), me, guest, manager))
    if part and not get:
        events = all_events(g, game_id, game["seq"], me)
        after = number(data.get("after"))
        # (a move on the board the page showed: what came since may only be what changes nothing on it, such as
        # Hangman's first turn given by the chooser's Kindle a moment before)
        if after is None or after > game["seq"] or any(not getattr(kind, "quiet", lambda e: False)(e) for e in events if e["seq"] > after):
            return refusal(handler, "stale")
        game = dict(game, my_keep=g.keep_of(game_id, me))
        event, why = kind.act(part, game, events, me, data, **extra(hub, kind))
        if not event:
            return refusal(handler, why)
        why = post(g, game, me, event)
        if why:
            return refusal(handler, why)
        follow(g, game_id, me)
        glance(hub, game_id, me)
        return handler.json(200, room_state(hub, g.game(game_id), me, guest, manager))
    return refusal(handler, "not_found")


def guest(handler, path, get):
    """A guest without a Kindle, with a link from a player (games.py's guest links): their page, its script, and what
    the script asks for. No account and no cookie: the link's secret comes with each request (X-GZ-Guest-Link), and
    it opens only the games the guest plays in or is asked to."""
    import os
    from . import pages
    hub, config = handler.hub, handler.hub.config
    g = hub.games
    if path in FILES and get:
        name, ctype = FILES[path]
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", name), "rb") as handle_:
            return handler.reply(200, handle_.read(), ctype)
    if path == "/play/guest" and get:
        return handler.reply(200, guest_page_html(pages, config), scripted=True)
    if not path.startswith("/play/guest/api/"):
        return handler.reply(404, pages.message(config, "Not found", "There's nothing at this address."))
    link = g.link_of((handler.headers.get("X-GZ-Guest-Link") or "").strip())
    if not link:
        return refusal(handler, "no_link")
    me = link["guest_id"]
    if link["first"]:
        handler.note("guest_link_opened", "%s opened their link to play on the hub's page." % handler.who(me), me, me)
    data = {}
    if not get:
        data = handler.body_json()
        if not isinstance(data, dict):
            return refusal(handler, "bad_request")
    if path == "/play/guest/api/games" and get:
        names = {p["id"]: p["name"] for p in g.people()}
        games = [x for x in g.guest_games(me) if x["kind"] in KIND_RULES]
        if not games:
            return refusal(handler, "no_games")
        waiting = [x for x in games if x["state"] != "over" and (me in x["invited"] or x["turn"] == me)]
        going = [x for x in games if x["state"] != "over"]
        row = hub.db.one("SELECT name, host FROM guests WHERE user_id = ?", (me,))
        return handler.json(200, {"me": me, "name": row["name"] if row else name_of(names, me), "host": name_of(names, row["host"]) if row else "",
                                  "current": (waiting or going or games)[0]["id"],
                                  "games": [{"id": x["id"], "title": KIND_RULES[x["kind"]].TITLE, "state": x["state"],
                                             "with": [name_of(names, p) for p in x["players"] + x["invited"] if p != me],
                                             "asked": me in x["invited"], "my_turn": x["turn"] == me and x["state"] != "over"} for x in games]})
    match = GUEST_PATH.fullmatch(path)
    if not match:
        return refusal(handler, "not_found")
    game = g.game(int(match.group(1)))
    if not game or game["kind"] not in KIND_RULES or not (me in game["players"] or me in game["invited"]):
        return refusal(handler, "not_found")
    return room(handler, game, match.group(2), get, me, data, guest=True)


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
    match = SOLO_PAGE.fullmatch(path)
    if match and get and match.group(1) in gameboard.SOLO:
        return handler.reply(200, page_html(pages, config, user, session["csrf"], solo=match.group(1)), scripted=True)
    match = CHALLENGE_PAGE.fullmatch(path)
    if match and get:
        # (a challenge's page: drawn as the puzzle it's of, on the player's own copy)
        asked = g.game(int(match.group(1)))
        if asked and asked["kind"] == hubgames.CHALLENGE and g.may_see(asked, me) and asked["setup"].get("game") in challenges.GAMES:
            return handler.reply(200, page_html(pages, config, user, session["csrf"], solo=asked["setup"]["game"], challenge=asked["id"]), scripted=True)
        return handler.reply(404, pages.message(config, "Not found", "There's no such challenge.", user, session["csrf"]))
    if not path.startswith("/play/api/"):
        return handler.reply(404, pages.message(config, "Not found", "There's nothing at this address.", user, session["csrf"]))

    def refuse(why, status=None):
        return refusal(handler, why, status)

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
        kinds = [{"kind": k, "title": r.TITLE, "seats": r.SEATS, "seat_choices": getattr(r, "SEAT_CHOICES", None)} for k, r in KIND_RULES.items() if k not in off]
        return handler.json(200, {"me": me, "kinds": kinds, "rooms": rooms})
    if path == "/play/api/board" and get:
        out = gameboard.board(hub, me, manager=bool(user["is_admin"]))
        for card in out["games"]:
            rules_ = KIND_RULES.get(card["kind"])
            if card.get("room") and rules_ and getattr(rules_, "SEAT_CHOICES", None):
                card["seat_choices"] = list(rules_.SEAT_CHOICES)
            # (Leave game: what leaving each of your games would be, for the lists' Leave game key)
            names = None
            for listed in card.get("rooms") or []:
                names = names if names is not None else {p["id"]: p["name"] for p in g.people()}
                listed["leave"] = leave_word(hub, g.game(listed["id"]), me, names)
        return handler.json(200, out)
    if path == "/play/api/solo" and get:
        games, _rev = solo.read(hub.db, me)
        out = []
        for title, kinds in solo.GROUPS:
            items = []
            for k in kinds:
                p = solo.PUZZLES[k]
                kept = solo.as_dict(games.get(k))
                game = solo.as_dict(kept.get("game"))
                items.append({"kind": k, "title": p.TITLE, "what": p.WHAT, "going": p.valid(game) and not game.get("over"),
                              "played": solo.num(kept.get("played")), "wins": solo.num(kept.get("wins"))})
            out.append({"title": title, "puzzles": items})
        return handler.json(200, {"groups": out, "synced": bool(games)})
    match = SOLO_PATH.fullmatch(path)
    if match and match.group(1) in gameboard.SOLO:
        p = gameboard.SOLO[match.group(1)]
        lists = game_lists(hub) if getattr(p, "NEEDS_LISTS", False) or (not get and match.group(2) == "guess") else None
        if not get:
            if not match.group(2):
                return refuse("not_found")

            def act(games):
                result, changed = p.act(match.group(2), games, data, lists)
                if changed and match.group(2) == "new":
                    gameboard.with_level(p.KIND, games, data.get("level"))
                return result, changed
            result, games, _rev = solo.change(hub.db, me, act)
            if result.get("error"):
                why = result["error"]
                return handler.json(409 if why in ("over", "done") else 400, {"error": why, "why": gameboard.WHY.get(why, WHY.get(why, "That didn't work."))})
            if match.group(2) == "new":
                hub.log("play: %s dealt a new %s on the hub's page" % (me, p.KIND))
            return handler.json(200, dict(solo_view(p, games, lists), result=result))
        if match.group(2):
            return refuse("not_found")
        games, _rev = solo.read(hub.db, me)
        return handler.json(200, solo_view(p, games, lists))
    if path == "/play/api/people/guest" and not get:
        return handler.manage_guest(me, data)
    if path == "/play/api/people" and get:
        # (New game with people: everyone on the hub but guests, and this person's own guests; how many a game takes)
        kind = rules(handler.query.get("kind"))
        own = {row["user_id"]: row["name"] for row in hub.db.all("SELECT user_id, name FROM guests WHERE host = ?", (me,))}
        people = [{"id": p["id"], "name": own.get(p["id"], p["name"]), "guest": p.get("guest_of") is not None}
                  for p in g.people(me) if p["id"] != me and p.get("guest_of") in (None, me)]
        most = challenges.MAX_ASKED if handler.query.get("kind") == hubgames.CHALLENGE else (kind.SEATS - 1) if kind else None
        return handler.json(200, {"me": me, "people": people, "max": most,
                                  "paces": [1, 3, 7] if kind and kind.KIND in PACE_KINDS else []})
    if path == "/play/api/challenge/start" and not get:
        return start_challenge(handler, me, data)
    match = CHALLENGE_PATH.fullmatch(path)
    if match:
        asked = g.game(int(match.group(1)))
        if not asked or asked["kind"] != hubgames.CHALLENGE or not g.may_see(asked, me) or asked["setup"].get("game") not in challenges.GAMES:
            return refuse("not_found")
        asked = g.settle(asked["id"]) or asked  # (one that's run its time ends when looked at)
        return challenge(handler, asked, match.group(2), get, me, data, manager=bool(user["is_admin"]))
    if path == "/play/api/start" and not get:
        kind = rules(data.get("kind"))
        if not kind:
            return refuse("bad_kind")
        if data.get("computer") in ("team", "versus"):
            from . import computer
            game, why = computer.create(hub, me, kind, data["computer"], data.get("theme"))
            return handler.json(200, room_state(hub, game, me)) if game else refuse(why)
        invite, extra = data.get("invite"), number(data.get("extra")) or 0
        if invite is not None or extra:
            return start_with_people(handler, kind, me, invite, extra, data.get("pace"), data.get("theme"))
        seats = number(data.get("seats"))
        setup = tables.with_theme(kind.KIND, kind.setup(seats) if seats else kind.setup(), data.get("theme"), hub, me)
        game, why = g.create(me, kind.KIND, None, setup, me if kind.TURNS else None, True)
        if not game:
            return refuse(why)
        hub.log("play: %s started a game of %s on the hub's page" % (me, kind.KIND))
        return handler.json(200, room_state(hub, game, me))
    match = ROOM_PATH.fullmatch(path)
    if not match:
        return refuse("not_found")
    game = g.game(int(match.group(1)))
    if not g.may_see(game, me) or game["kind"] not in KIND_RULES:
        return refuse("not_found")
    return room(handler, game, match.group(2), get, me, data, manager=bool(user["is_admin"]))
