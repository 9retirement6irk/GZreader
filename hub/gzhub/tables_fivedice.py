"""Five Dice: the dice game of thirteen boxes (the owner, 2026-12-21: "a Yahtzee-style dice game"). GZreader's own
name and wording; the game itself is the old one everyone knows.

Two to six play, a turn each in order. On your turn you roll five dice up to three times, keeping the ones you like
between rolls, then write the roll into one of your thirteen boxes: each box is filled once, and a roll that doesn't
fit a box scores 0 there. Thirteen turns each, and the highest total wins.

The state: {n, turn, rolls (made this turn), dice: [5 × 1-6, 0 before the first roll], held: [5 × bool],
cards: [a seat's {box: score}], out}.
"""
from . import tables
from .tables import Refused

UPPER = (("ones", "Ones", 1), ("twos", "Twos", 2), ("threes", "Threes", 3), ("fours", "Fours", 4), ("fives", "Fives", 5), ("sixes", "Sixes", 6))
LOWER = (("three", "Three of a kind"), ("four", "Four of a kind"), ("house", "Full house"), ("small", "Small straight"),
         ("large", "Large straight"), ("five", "Five of a kind"), ("chance", "Chance"))
BOXES = tuple(b[0] for b in UPPER) + tuple(b[0] for b in LOWER)
NAMES = dict([(b[0], b[1]) for b in UPPER] + list(LOWER))
BONUS_AT, BONUS = 63, 35
ROLLS = 3


def score(box, dice):
    """What five dice score in a box."""
    counts = [dice.count(v) for v in range(1, 7)]
    total = sum(dice)
    for key, _name, pip in UPPER:
        if box == key:
            return pip * counts[pip - 1]
    if box == "three":
        return total if max(counts) >= 3 else 0
    if box == "four":
        return total if max(counts) >= 4 else 0
    if box == "house":
        return 25 if sorted(c for c in counts if c) == [2, 3] else 0
    if box == "small":
        faces = set(dice)
        return 30 if any(all(v in faces for v in run) for run in ((1, 2, 3, 4), (2, 3, 4, 5), (3, 4, 5, 6))) else 0
    if box == "large":
        return 40 if sorted(dice) in ([1, 2, 3, 4, 5], [2, 3, 4, 5, 6]) else 0
    if box == "five":
        return 50 if max(counts) == 5 else 0
    if box == "chance":
        return total
    return 0


def upper_sum(card):
    return sum(card.get(b[0]) or 0 for b in UPPER)


def total_of(card):
    upper = upper_sum(card)
    return upper + (BONUS if upper >= BONUS_AT else 0) + sum(card.get(b[0]) or 0 for b in LOWER)


class FiveDice(tables.Rules):
    KIND, TITLE, V = "fivedice", "Five Dice", 1
    MIN, MAX = 2, 6
    SEAT_CHOICES = (2, 3, 4)
    WHAT = "Roll five dice up to three times a turn, keep the ones you like, and fill thirteen boxes. The highest total wins."
    ICON = "M4 4h16v16H4zM8.5 8.5h.01M15.5 8.5h.01M12 12h.01M8.5 15.5h.01M15.5 15.5h.01"
    RULES = "\n\n".join((
        "Five Dice is for two to six players, a turn each in order. Everyone has a card of thirteen boxes. After thirteen turns each, every box is filled, and the highest total wins.",
        "YOUR TURN. Roll the five dice. You may roll up to three times: before the second and third roll, choose the dice to keep, and the others are rolled again. You can stop after any roll.",
        "THEN FILL A BOX. Write the roll into one of your empty boxes: the card shows what it would score in each. Every box is filled once. A roll that doesn't fit a box scores 0 there, and you must fill one.",
        "ONES TO SIXES score the total of the dice showing that number. If those six boxes add up to 63 or more (three of each number does it), you get 35 more.",
        "THREE OF A KIND and FOUR OF A KIND score the total of all five dice. FULL HOUSE (three of one number and two of another) scores 25. SMALL STRAIGHT (four in a row, such as 2 3 4 5) scores 30. LARGE STRAIGHT (five in a row) scores 40. FIVE OF A KIND scores 50. CHANCE scores the total of the dice, whatever they are.",
    ))

    def new(self, n, setup, rng):
        return {"n": n, "turn": 0, "rolls": 0, "dice": [0] * 5, "held": [False] * 5, "cards": [{} for _i in range(n)]}

    def scores(self, state):
        return [total_of(card) for card in state["cards"]]

    def left(self, state, seat):
        return [b for b in BOXES if b not in state["cards"][seat]]

    def pass_on(self, state):
        """To the next seat that is still playing and has a box to fill."""
        seat = state["turn"]
        for _i in range(state["n"]):
            seat = (seat + 1) % state["n"]
            if seat not in state.get("out", []) and self.left(state, seat):
                break
        state["turn"] = seat
        state["rolls"], state["dice"], state["held"] = 0, [0] * 5, [False] * 5

    def act(self, state, seat, name, pick, rng):
        if state["turn"] != seat:
            raise Refused("not_your_turn")
        if name == "roll":
            if state["rolls"] >= ROLLS:
                raise Refused("bad_move")
            keep = set()
            if state["rolls"] > 0:
                if not isinstance(pick, list) or any(not isinstance(i, int) or isinstance(i, bool) or not 0 <= i < 5 for i in pick):
                    raise Refused("bad_move")
                keep = set(pick)
                if len(keep) == 5:
                    raise Refused("bad_move")  # (every die kept: there's nothing to roll)
            for i in range(5):
                state["held"][i] = i in keep
                if i not in keep:
                    state["dice"][i] = rng.randint(1, 6)
            state["rolls"] += 1
            return "rolled %s" % " ".join(str(v) for v in state["dice"])
        if name.startswith("score:"):
            box = name[6:]
            if state["rolls"] == 0 or box not in BOXES or box in state["cards"][seat]:
                raise Refused("bad_move")
            got = score(box, state["dice"])
            state["cards"][seat][box] = got
            self.pass_on(state)
            return "scored %d in %s" % (got, NAMES[box])
        raise Refused("bad_move")

    def result(self, state):
        playing = [s for s in range(state["n"]) if s not in state.get("out", [])]
        if any(self.left(state, s) for s in playing):
            return None
        totals = self.scores(state)
        best = max(totals[s] for s in playing) if playing else 0
        first = [s for s in playing if totals[s] == best]
        return {"winner": first[0] if len(first) == 1 else None, "scores": totals}

    def glance(self, state, names):
        totals = self.scores(state)
        return " · ".join("%s %d" % (names[s], totals[s]) for s in range(state["n"]))

    def view(self, state, seat, names):
        n, turn, rolls = state["n"], state["turn"], state["rolls"]
        outs = state.get("out", [])
        mine = seat is not None and seat == turn and seat not in outs
        totals = self.scores(state)
        over = self.result(state) is not None or "gave_up" in state or state.get("done") is True
        cols = [{"t": names[s], "me": s == seat, "turn": s == turn and not over} for s in range(n)]

        def cell(s, box):
            card = state["cards"][s]
            if box in card:
                return {"t": str(card[box])}
            if mine and s == seat and rolls > 0 and not over:
                return {"t": str(score(box, state["dice"])), "act": "score:" + box, "maybe": True}
            return {"t": ""}
        rows = [{"t": name, "cells": [cell(s, key) for s in range(n)]} for key, name, _pip in UPPER]
        rows.append({"t": "Sum", "rule": True, "cells": [{"t": "%d of %d" % (upper_sum(state["cards"][s]), BONUS_AT)} for s in range(n)]})
        rows.append({"t": "Bonus", "cells": [{"t": str(BONUS) if upper_sum(state["cards"][s]) >= BONUS_AT else ""} for s in range(n)]})
        rows += [{"t": name, "rule": i == 0, "cells": [cell(s, key) for s in range(n)]} for i, (key, name) in enumerate(LOWER)]
        rows.append({"t": "Total", "bold": True, "rule": True, "cells": [{"t": str(totals[s])} for s in range(n)]})
        left = ROLLS - rolls
        if over:
            status = ""
        elif mine and rolls == 0:
            status = "Your turn: roll the dice."
        elif mine and left > 0:
            status = "Your turn: keep the dice you like and roll again (%d left), or fill a box." % left
        elif mine:
            status = "Your turn: fill a box."
        elif rolls == 0:
            status = "%s's turn." % names[turn]
        else:
            status = "%s's turn: %s." % (names[turn], "1 roll left" if left == 1 else "%d rolls left" % left if left else "choosing a box")
        buttons = []
        if mine and left > 0 and not over:
            buttons.append({"id": "roll", "label": "Roll" if rolls == 0 else "Roll again (%d left)" % left, "main": True, "pick": "dice"})
        dice = {"type": "dice", "id": "dice", "dice": [{"v": state["dice"][i], "held": bool(state["held"][i])} for i in range(5)],
                "pick": bool(mine and 0 < rolls < ROLLS and not over)}
        # (once it's over there are no dice to show: the sheet is the table)
        return {"status": status, "areas": ([] if over else [dice]) + [{"type": "sheet", "cols": cols, "rows": rows}], "buttons": buttons,
                "seats": [str(t) for t in totals], "scores": self.glance(state, names), "over": "A tie for first place."}


tables.register(FiveDice())
