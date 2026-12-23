"""Category Rush: a letter, a list of categories and a clock (the owner, 2026-12-21: "Can you also add a scattegories
game"). GZreader's own name, its own categories and its own wording; the game itself is the old parlour game of
categories that everyone knows.

Two to eight play, all at once. A round: the hub gives a letter and a list of categories, and everyone writes, unseen,
something for each category that begins with the letter, until they press Done or the round's time runs out. Then
every answer is shown. An answer scores a point if it begins with the letter and nobody else wrote the same. Anyone
may object to someone else's answer; one that most of the others object to scores nothing. When everyone is ready the
next round starts, and after the last one the highest total wins.

Before the first round whoever sits first (whoever made the game, while they're in it) chooses how long a round
lasts, how many categories it has and how many rounds are played. Nothing starts by itself: each round waits for
everyone's Ready (or for whoever sits first to start it anyway), so nobody's clock runs while they're away.

The state: {n, opts: {minutes, count, rounds}, letters: [one a round, drawn at the deal], deck: [every category, in
the order drawn at the deal], phase: "ready" | "write", round (the one being written or written last; 0 before the
first), folded (the rounds whose points are in `scores`), ends (the hub's clock when the writing stops), answers:
[a seat's [a text a category]], wrote: [seats that pressed Done], ready: [seats], objections: {"<category>:<seat>": [seats]},
scores: [a seat's points from the rounds folded in], finished, out}. Everything the luck decides is drawn at the
deal, so a round can begin whoever's move it follows (a Ready, someone giving up).

What a player writes is never put on the game's list of moves or in a log: the others see it when the round ends,
in the table's view, and nowhere before.
"""
import unicodedata

from . import tables
from .tables import Quiet, Refused

# (the letters of the game's twenty-sided die: the ones few things begin with are left out)
LETTERS = "ABCDEFGHIJKLMNOPRSTW"
MINUTES = (2, 3, 4, 5, 8, 10)
COUNTS = (4, 6, 8, 10, 12)
ROUNDS = (1, 2, 3, 4, 5)
DEFAULTS = {"minutes": 5, "count": 6, "rounds": 3}  # (generous: a Kindle's keyboard is slow to type on)
MAX_ANSWER = 40
ARTICLES = ("a ", "an ", "the ")

CATEGORIES = (
    "A boy's name", "A girl's name", "A famous person", "A job", "Someone in a story or a film", "A country", "A town or city",
    "A place to go on holiday", "A river, lake or sea", "Something at the beach", "Something in a park", "Something at school",
    "A room, or part of a house", "A shop", "Something in a kitchen", "Something in a bathroom", "Something in a bedroom",
    "Something in a garden", "Something in a shed or garage", "Something in an office", "Something at a party", "Something at a wedding",
    "Something in a hospital", "Something on a farm", "Something at a fair or circus", "Something at the zoo", "A fruit", "A vegetable",
    "Something for breakfast", "A drink", "Something sweet", "Something on a pizza", "Something in the fridge", "Something in a sandwich",
    "A food eaten with fingers", "Something you bake", "A herb, spice or sauce", "A pudding or dessert", "An animal", "A bird",
    "Something that lives in water", "An insect or small creature", "A flower or plant", "A tree", "A kind of weather",
    "Something in the sky", "Something in space", "An animal with four legs", "A pet", "Something you wear", "Something worn on your feet",
    "A toy or game", "A sport", "Something used in a sport", "A hobby", "A musical instrument", "A song", "A film", "A book",
    "A television programme", "A board or card game", "Something with wheels", "A way to travel", "A tool", "Something made of wood",
    "Something made of metal", "Something made of glass", "Something you plug in", "Something in a bag or pocket", "Something you take camping",
    "Something for a journey", "A present for a grandparent", "A present for a child", "Something round", "Something square",
    "Something cold", "Something hot", "Something soft", "Something sharp", "Something heavy", "Something tiny", "Something huge",
    "Something red", "Something green", "Something yellow", "Something that makes a noise", "Something that smells good",
    "Something sticky", "Something that flies", "Something that floats", "Something you can break", "Something you can fold",
    "Something you can climb", "Something kept in a drawer", "Something people collect", "Something you lose easily",
    "Something people fear", "Something that makes you laugh", "A reason to be late", "A reason to celebrate",
    "Something done at the weekend", "Something done in the morning", "A job around the house", "Something you do on holiday",
    "A school subject", "A language", "A part of the body", "A colour or shade", "A word of four letters", "A word that ends in a vowel",
    "A word of three syllables", "Something that comes in pairs", "Something sold by weight", "Something you write with",
    "Something that grows", "Something that melts", "Something found underground", "Something on a map", "Something in a museum",
    "Something from long ago", "Something on a ship", "Something at a station", "A festival or holiday",
    "A dance or a kind of music",
)


def clean(text):
    """An answer as it's kept: one line, its spaces single, nothing unprintable, at most MAX_ANSWER long. None for
    what isn't a text."""
    if not isinstance(text, str):
        return None
    text = "".join(ch if ch.isprintable() else " " for ch in text)
    return " ".join(text.split())[:MAX_ANSWER].strip()


def key(text):
    """An answer as it's compared with the others': its letters and digits in lower case, accents dropped, without a
    leading a, an or the ("The Beatles" is under B, and the same as "beatles")."""
    low = "".join(ch for ch in unicodedata.normalize("NFKD", str(text)) if not unicodedata.combining(ch)).casefold().strip()
    for article in ARTICLES:
        if low.startswith(article):
            low = low[len(article):]
            break
    return "".join(ch for ch in low if ch.isalnum())


def begins(text, letter):
    found = key(text)
    return bool(found) and found[0] == str(letter).casefold()


def said_of(names):
    return names[0] if len(names) == 1 else "%s and %s" % (", ".join(names[:-1]), names[-1])


class CategoryRush(tables.Rules):
    KIND, TITLE, V = "categoryrush", "Category Rush", 1
    MIN, MAX = 2, 8
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    LOOSE = True
    CLOCK = True
    WHAT = "A letter, a list of categories and a clock. Write something beginning with the letter for each one. An answer nobody else wrote scores a point."
    ICON = "M5 4h14v16H5zM8 8h8M8 12h8M8 16h5"
    RULES = "\n\n".join((
        "Category Rush is for two to eight players, everyone at once. It is played in rounds. In each round the hub gives one letter and a list of categories, the same for everybody.",
        "WRITE. For each category write something that begins with the letter: tap a category and type. Nobody sees what you write until the round ends. Press Done when you have finished. The round also ends when its time runs out, with whatever you have written by then.",
        "SCORE. Every answer is then shown. An answer scores 1 point if it begins with the letter and nobody else wrote the same thing. The same answer from two players scores nothing for either. A, An and The at the front don't count: The Beatles begins with B.",
        "OBJECT. If you don't accept someone's answer, press it. An answer that most of the other players object to scores nothing. Press it again to take your objection back.",
        "READY. Press Ready for the next round. It starts when everyone is ready, so nobody's time runs while they are away. Whoever sits first can start it without waiting. After the last round the highest total wins.",
        "BEFORE THE FIRST ROUND whoever sits first chooses how long a round lasts, how many categories it has and how many rounds are played.",
    ))

    # ---------------------------------------------------------------- the table
    def new(self, n, setup, rng):
        deck = list(range(len(CATEGORIES)))
        if setup.get("computer"):
            from .computer_words import DECK
            deck = list(DECK)
        rng.shuffle(deck)
        return {"n": n, "opts": dict(DEFAULTS), "letters": rng.sample(LETTERS, max(ROUNDS)), "deck": deck, "phase": "ready", "round": 0,
                "folded": 0, "ends": None, "answers": [[] for _i in range(n)], "wrote": [], "ready": [], "objections": {},
                "scores": [0] * n}

    def turn(self, state):
        return None  # (everyone at once)

    def ins(self, state):
        return [s for s in range(state["n"]) if s not in state.get("out", [])]

    def first(self, state):
        """Whoever sits first of those still in: theirs to set the game up and to start a round without waiting."""
        ins = self.ins(state)
        return ins[0] if ins else None

    def waits(self, state):
        if state.get("finished"):
            return []
        held = state["wrote"] if state["phase"] == "write" else state["ready"]
        return [s for s in self.ins(state) if s not in held]

    def letter(self, state):
        return state["letters"][state["round"] - 1] if state["round"] >= 1 else None

    def cats(self, state):
        """The categories of the round being written, or written last: the next `count` off the deck."""
        if state["round"] < 1:
            return []
        count, deck = state["opts"]["count"], state["deck"]
        at = (state["round"] - 1) * count
        return [deck[(at + i) % len(deck)] for i in range(count)]

    def marks(self, state):
        """How every answer of the round written last stands: [a seat's [a category's {t, pts, why}]]. `why` it
        scores nothing: "letter" (it doesn't begin with the round's), "same" (someone else wrote it too), "struck"
        (most of the others object); None for one that scores, and for nothing written.

        The same thing written twice scores for neither whatever is objected to: an objection to one of the two
        can't hand the other its point."""
        n, letter, count = state["n"], self.letter(state), len(self.cats(state))
        ins = self.ins(state)
        out = [[{"t": "", "pts": 0, "why": None} for _c in range(count)] for _s in range(n)]
        for c in range(count):
            good = {}
            for s in ins:
                text = state["answers"][s][c] if c < len(state["answers"][s]) else ""
                mark = out[s][c]
                mark["t"] = text
                if not text:
                    continue
                if not begins(text, letter):
                    mark["why"] = "letter"
                    continue
                good.setdefault(key(text), []).append(s)
            for seats in good.values():
                for s in seats:
                    mark = out[s][c]
                    if len(seats) > 1:
                        mark["why"] = "same"
                        continue
                    others = [o for o in ins if o != s]
                    against = [o for o in state["objections"].get("%d:%d" % (c, s), []) if o in others]
                    if others and len(against) * 2 > len(others):
                        mark["why"] = "struck"
                    else:
                        mark["pts"] = 1
        return out

    def reviewing(self, state):
        """Is a round written and not yet folded into the scores (its answers shown, objections open)?"""
        return state["phase"] == "ready" and state["round"] > state["folded"]

    def scores(self, state):
        totals = list(state["scores"])
        if self.reviewing(state):
            for s, row in enumerate(self.marks(state)):
                totals[s] += sum(mark["pts"] for mark in row)
        return totals

    # ---------------------------------------------------------------- how a round begins and ends
    def fold(self, state):
        if state["round"] > state["folded"]:
            state["scores"] = self.scores(state)
            state["folded"] = state["round"]

    def begin_round(self, state):
        self.fold(state)
        state["round"] += 1
        count = state["opts"]["count"]
        state["answers"] = [[""] * count for _i in range(state["n"])]
        state["wrote"], state["ready"], state["objections"] = [], [], {}
        state["phase"] = "write"
        state["ends"] = int(state.get("now") or 0) + state["opts"]["minutes"] * 60

    def close_round(self, state):
        state["phase"], state["ends"] = "ready", None
        state["wrote"], state["ready"] = [], []

    def onward(self, state):
        """After the last round the game is over; else the next round begins."""
        if state["round"] >= state["opts"]["rounds"]:
            self.fold(state)
            state["finished"] = True
        else:
            self.begin_round(state)

    def advance(self, state):
        """Everyone's done writing: the round ends. Everyone's ready: the next one begins, or the game is over."""
        ins = self.ins(state)
        if not ins or state.get("finished"):
            return
        if state["phase"] == "write" and all(s in state["wrote"] for s in ins):
            self.close_round(state)
        elif state["phase"] == "ready" and all(s in state["ready"] for s in ins):
            self.onward(state)

    def tick(self, state, now):
        if state["phase"] == "write" and not state.get("finished") and state["ends"] is not None and now >= state["ends"]:
            self.close_round(state)
            return "Time's up."
        return None

    def resign(self, state, seat):
        text = super().resign(state, seat)
        for held in (state["wrote"], state["ready"]):
            if seat in held:
                held.remove(seat)
        if "gave_up" not in state:
            self.advance(state)
        return text

    # ---------------------------------------------------------------- what a player does
    def act(self, state, seat, name, pick, rng):
        if state.get("finished"):
            raise Refused("over")
        phase, first = state["phase"], self.first(state)
        if name.startswith("opt:"):
            option = name[4:]
            choices = {"minutes": MINUTES, "count": COUNTS, "rounds": ROUNDS}.get(option)
            if choices is None or phase != "ready" or state["round"] != 0 or seat != first:
                raise Refused("bad_move")
            now = state["opts"][option]
            value = choices[(choices.index(now) + 1) % len(choices)] if now in choices else choices[0]
            state["opts"][option] = value
            state["ready"] = []  # (what everyone said Ready to has changed)
            if option == "minutes":
                return "set a round's time to %d minutes" % value
            if option == "count":
                return "set %d categories a round" % value
            return "set 1 round" if value == 1 else "set %d rounds" % value
        if name == "ready":
            if phase != "ready" or seat in state["ready"]:
                raise Refused("bad_move")
            state["ready"].append(seat)
            self.advance(state)
            return "pressed Ready"  # (said after its subject: "Maya pressed Ready.", "You pressed Ready.")
        if name == "go":
            # (Start anyway: whoever sits first doesn't wait for the rest)
            if phase != "ready" or seat != first:
                raise Refused("bad_move")
            last = state["round"] >= state["opts"]["rounds"]
            self.onward(state)
            return "ended the game without waiting" if last else "started round %d without waiting" % state["round"]
        if name.startswith("answer:"):
            at = name[7:]
            count = len(self.cats(state))
            if phase != "write" or seat in state["wrote"] or not at.isdigit() or int(at) >= count:
                raise Refused("bad_move")
            text = clean(pick)
            if text is None:
                raise Refused("bad_move")
            state["answers"][seat][int(at)] = text
            return Quiet("")
        if name == "done":
            count = len(self.cats(state))
            if phase != "write" or seat in state["wrote"]:
                raise Refused("bad_move")
            if pick is not None:
                # (everything on the form, sent with Done: what a device hadn't sent one by one isn't lost)
                if not isinstance(pick, list) or len(pick) != count:
                    raise Refused("bad_move")
                for i, value in enumerate(pick):
                    if value is None:
                        continue
                    text = clean(value)
                    if text is None:
                        raise Refused("bad_move")
                    state["answers"][seat][i] = text
            state["wrote"].append(seat)
            self.advance(state)
            return "finished writing"
        if name.startswith("object:"):
            parts = name[7:].split(":")
            if not self.reviewing(state) or len(parts) != 2 or not all(p.isdigit() for p in parts):
                raise Refused("bad_move")
            c, s = int(parts[0]), int(parts[1])
            ins = self.ins(state)
            if c >= len(self.cats(state)) or s not in ins or s == seat:
                raise Refused("bad_move")
            mark = self.marks(state)[s][c]
            if not mark["t"] or mark["why"] in ("letter", "same"):
                raise Refused("bad_move")  # (nothing to object to: it scores nothing as it is)
            held = state["objections"].setdefault("%d:%d" % (c, s), [])
            if seat in held:
                held.remove(seat)
                return "took back an objection"
            held.append(seat)
            return "objected to an answer"
        raise Refused("bad_move")

    def result(self, state):
        if not state.get("finished"):
            return None
        totals = self.scores(state)
        ins = self.ins(state)
        best = max(totals[s] for s in ins) if ins else 0
        top = [s for s in ins if totals[s] == best]
        return {"winner": top[0] if len(top) == 1 else None, "scores": totals}

    def glance(self, state, names):
        totals = self.scores(state)
        line = " · ".join("%s %d" % (names[s], totals[s]) for s in range(state["n"]))
        if state.get("finished") or state["round"] < 1:
            return line
        return "Round %d of %d · %s" % (state["round"], state["opts"]["rounds"], line)

    # ---------------------------------------------------------------- what a player sees
    def ready_line(self, state, seat, names, held):
        ins = self.ins(state)
        yes = [tables.who(names, s, seat) for s in ins if s in held]
        no = [tables.who(names, s, seat) for s in ins if s not in held]
        parts = []
        if yes:
            parts.append("%s: %s" % ("Ready" if state["phase"] == "ready" else "Done", ", ".join(yes)))
        if no:
            parts.append("Not yet: %s" % ", ".join(no))
        return " · ".join(parts)

    def review(self, state, seat, open_):
        """The answers of the round written last, a category a row, every player's under it. `open_`: objections
        can still be made."""
        marks, ins = self.marks(state), self.ins(state)
        rows = []
        for c, cat in enumerate(self.cats(state)):
            cells = []
            for s in ins:
                mark = marks[s][c]
                cell = {"seat": s, "me": s == seat, "t": mark["t"], "pts": mark["pts"], "why": mark["why"]}
                against = [o for o in state["objections"].get("%d:%d" % (c, s), []) if o in ins and o != s]
                if against:
                    cell["n"] = len(against)
                if open_ and seat is not None and seat in ins and s != seat and mark["t"] and mark["why"] not in ("letter", "same"):
                    cell["act"] = "object:%d:%d" % (c, s)
                    cell["on"] = seat in against
                cells.append(cell)
            rows.append({"t": CATEGORIES[cat], "cells": cells})
        return rows

    def view(self, state, seat, names):
        n, opts, phase, rnd = state["n"], state["opts"], state["phase"], state["round"]
        ins = self.ins(state)
        first = self.first(state)
        mine = seat is not None and seat in ins
        over = bool(state.get("finished")) or "gave_up" in state or state.get("done") is True
        totals = self.scores(state)
        letter = self.letter(state)
        areas, buttons, status = [], [], ""

        def named(rows):
            for row in rows:
                for cell in row["cells"]:
                    cell["name"] = names[cell.pop("seat")]
            return rows

        if over:
            if rnd >= 1:
                areas.append({"type": "answers", "head": letter, "rows": named(self.review(state, seat, False))})
        elif phase == "ready" and rnd == 0:
            # before the first round: the game set up by whoever sits first, and everyone's Ready
            may = mine and seat == first
            rows = [
                {"t": "Time for a round", "v": "%d minutes" % opts["minutes"]},
                {"t": "Categories a round", "v": str(opts["count"])},
                {"t": "Rounds", "v": str(opts["rounds"])},
            ]
            if may:
                for row, option in zip(rows, ("minutes", "count", "rounds")):
                    row["act"], row["press"] = "opt:" + option, True
            areas.append({"type": "form", "id": "setup", "rows": rows})
            areas.append({"type": "text", "t": self.ready_line(state, seat, names, state["ready"])})
            if may:
                status = "Yours to set up: press a line to change it. Then press Ready." if seat not in state["ready"] else "You're ready. Waiting for the others."
            elif mine:
                status = ("%s sets the game up. Press Ready when you are." % names[first]) if seat not in state["ready"] else "You're ready. Waiting for the others."
            else:
                status = "Waiting for everyone to be ready."
        elif phase == "write":
            count = len(self.cats(state))
            left = max(0, int(state["ends"] or 0) - int(state.get("now") or 0))
            done = mine and seat in state["wrote"]
            if mine:
                rows = []
                for c, cat in enumerate(self.cats(state)):
                    row = {"t": CATEGORIES[cat], "v": state["answers"][seat][c] if c < len(state["answers"][seat]) else ""}
                    if not done:
                        row["act"], row["max"] = "answer:%d" % c, MAX_ANSWER
                    rows.append(row)
                areas.append({"type": "form", "id": "answers", "key": "r%d" % rnd, "head": letter, "left": left, "rows": rows})
                if done:
                    waiting = [names[s] for s in ins if s not in state["wrote"]]
                    status = "You're done. Waiting for %s." % said_of(waiting) if waiting else "You're done."
                else:
                    status = "Round %d of %d. Write something beginning with %s for each of the %d." % (rnd, opts["rounds"], letter, count)
                    buttons.append({"id": "done", "label": "Done", "main": True, "pick": "answers"})
            else:
                areas.append({"type": "form", "id": "answers", "key": "r%d" % rnd, "head": letter, "left": left,
                              "rows": [{"t": CATEGORIES[cat], "v": ""} for cat in self.cats(state)]})
                status = "Round %d of %d: everyone is writing." % (rnd, opts["rounds"])
            areas.append({"type": "text", "t": self.ready_line(state, seat, names, state["wrote"])})
        else:
            # a round written: its answers, objections open, and everyone's Ready for what comes next
            last = rnd >= opts["rounds"]
            areas.append({"type": "answers", "head": letter, "rows": named(self.review(state, seat, True))})
            areas.append({"type": "text", "t": self.ready_line(state, seat, names, state["ready"])})
            ahead = "to see who won" if last else "for round %d" % (rnd + 1)
            if mine and seat not in state["ready"]:
                status = "Round %d, the letter %s. Press an answer you don't accept. Then press Ready %s." % (rnd, letter, ahead)
            elif mine:
                status = "You're ready %s. Waiting for the others." % ahead
            else:
                status = "Round %d of %d is written." % (rnd, opts["rounds"])
        if not over and phase == "ready" and mine:
            if seat not in state["ready"]:
                buttons.append({"id": "ready", "label": "Ready", "main": True})
            if seat == first and any(s not in state["ready"] for s in ins if s != seat):
                last = rnd >= opts["rounds"]
                buttons.append({"id": "go", "label": "Start anyway" if not last else "Finish anyway", "main": seat in state["ready"]})
        scores = " · ".join("%s %d" % (names[s], totals[s]) for s in range(n))
        return {"status": status, "areas": areas, "buttons": buttons, "seats": [str(t) for t in totals], "scores": scores,
                "over": "A tie for first place."}


tables.register(CategoryRush())
