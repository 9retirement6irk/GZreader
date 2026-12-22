"""Dots and Boxes: a square of dots. Players take turns joining two dots that are next to each other with a line.
Whoever draws the fourth side of a box takes the box and goes again. When every box is taken, whoever has the most
wins (the owner, 2026-12-21: "Four in a Row, Dots and Boxes, Checkers"). The old pencil-and-paper game, under its
common name; the wording is GZreader's own.

Two to four play, on five boxes by five (six dots by six): 60 lines, 25 boxes.

The state: {n, cols, rows, turn, first (the seat that went first), h: [rows + 1 lists of cols: None, or the seat
that drew it] (the lines across, from the top), v: [rows lists of cols + 1] (the lines down, from the left), boxes:
[rows lists of cols: None, or the seat that took it], lines (how many are drawn), last: ["h" | "v", row, col] or
None, took: [[row, col], ...] (the boxes the last line took), out}.
"""
from . import tables
from .tables import Refused

COLS, ROWS = 5, 5


def sides(row, col):
    """The four lines round box (row, col): [("h" | "v", row, col), ...]."""
    return (("h", row, col), ("h", row + 1, col), ("v", row, col), ("v", row, col + 1))


def beside(way, row, col, cols=COLS, rows=ROWS):
    """The boxes a line is a side of (one at the edge of the board, else two): [(row, col), ...]."""
    if way == "h":
        found = [(row - 1, col), (row, col)]
    else:
        found = [(row, col - 1), (row, col)]
    return [(r, c) for r, c in found if 0 <= r < rows and 0 <= c < cols]


def marks_for(names):
    """A letter or two to write in a seat's boxes: its name's first letter; two letters where two names begin alike;
    the seat's number where those are alike too (or the name has no letter to take)."""
    def letters(name, count):
        found = [ch for ch in str(name) if ch.isalnum()]
        return "".join(found[:count]).capitalize()
    one = [letters(name, 1) for name in names]
    two = [mark if mark and one.count(mark) == 1 else letters(names[i], 2) for i, mark in enumerate(one)]
    return [mark if mark and two.count(mark) == 1 else str(i + 1) for i, mark in enumerate(two)]


class DotsAndBoxes(tables.Rules):
    KIND, TITLE, V = "dotsandboxes", "Dots and Boxes", 1
    MIN, MAX = 2, 4
    SEAT_CHOICES = (2, 3, 4)
    WHAT = "Take turns joining two dots with a line. Draw the fourth side of a box and it's yours, and you go again. The most boxes wins."
    ICON = "M5 5h.01M12 5h.01M19 5h.01M5 12h.01M12 12h.01M19 12h.01M5 19h.01M12 19h.01M19 19h.01M5 5h7v7H5z"
    RULES = "\n\n".join((
        "Dots and Boxes is for two to four players, on a square of dots: six by six, which makes twenty-five boxes.",
        "YOUR TURN. Draw one line between two dots that are next to each other, across or up and down. Press between the two dots.",
        "A BOX. If your line is the fourth side of a box, the box is yours: your letter goes in it, and you go again. One line can finish two boxes at once. You must go again when you take a box, even if the only lines left give boxes away.",
        "THE END. When every box is taken, whoever has the most wins. The same number for the leaders is a tie.",
        "WHO GOES FIRST. The hub chooses. After that the turn goes round in the order of the names at the top.",
    ))

    # ---------------------------------------------------------------- the table
    def new(self, n, setup, rng):
        first = rng.randrange(n)
        return {"n": n, "cols": COLS, "rows": ROWS, "turn": first, "first": first,
                "h": [[None] * COLS for _r in range(ROWS + 1)], "v": [[None] * (COLS + 1) for _r in range(ROWS)],
                "boxes": [[None] * COLS for _r in range(ROWS)], "lines": 0, "last": None, "took": []}

    def total(self, state):
        return state["cols"] * (state["rows"] + 1) + state["rows"] * (state["cols"] + 1)

    def full(self, state):
        return state["lines"] >= self.total(state)

    def turn(self, state):
        return None if self.full(state) else state.get("turn")

    def line(self, state, way, row, col):
        """The list a line is kept in and its place there, or None when there's no such line."""
        cols, rows = state["cols"], state["rows"]
        if way == "h" and 0 <= row <= rows and 0 <= col < cols:
            return state["h"][row]
        if way == "v" and 0 <= row < rows and 0 <= col <= cols:
            return state["v"][row]
        return None

    def drawn(self, state, way, row, col):
        held = self.line(state, way, row, col)
        return held is not None and held[col] is not None

    def scores(self, state):
        totals = [0] * state["n"]
        for row in state["boxes"]:
            for owner in row:
                if owner is not None:
                    totals[owner] += 1
        return totals

    # ---------------------------------------------------------------- what a player does
    def act(self, state, seat, name, pick, rng):
        if self.turn(state) != seat:
            raise Refused("not_your_turn")
        parts = name.split(":")
        if len(parts) != 3 or parts[0] not in ("h", "v") or not parts[1].isdigit() or not parts[2].isdigit() or len(name) > 8:
            raise Refused("bad_move")
        way, row, col = parts[0], int(parts[1]), int(parts[2])
        held = self.line(state, way, row, col)
        if held is None or held[col] is not None:
            raise Refused("bad_move")  # (no such line, or it's drawn already)
        held[col] = seat
        state["lines"] += 1
        state["last"] = [way, row, col]
        took = []
        for r, c in beside(way, row, col, state["cols"], state["rows"]):
            if state["boxes"][r][c] is None and all(self.drawn(state, *side) for side in sides(r, c)):
                state["boxes"][r][c] = seat
                took.append([r, c])
        state["took"] = took
        if not took and not self.full(state):
            self.pass_on(state)
        if not took:
            return "drew a line"
        return "drew a line and took a box" if len(took) == 1 else "drew a line and took %d boxes" % len(took)

    def result(self, state):
        if not self.full(state):
            return None
        totals = self.scores(state)
        playing = [s for s in range(state["n"]) if s not in state.get("out", [])]
        best = max(totals[s] for s in playing) if playing else 0
        top = [s for s in playing if totals[s] == best]
        return {"winner": top[0] if len(top) == 1 else None, "scores": totals}

    def glance(self, state, names):
        totals = self.scores(state)
        return " · ".join("%s %d" % (names[s], totals[s]) for s in range(state["n"]))

    # ---------------------------------------------------------------- what a player sees
    def view(self, state, seat, names):
        cols, rows, n = state["cols"], state["rows"], state["n"]
        over = self.result(state) is not None or "gave_up" in state or state.get("done") is True
        turn = None if over else state["turn"]
        mine = seat is not None and seat == turn and seat not in state.get("out", [])
        last = tuple(state["last"]) if state.get("last") else None
        took = {tuple(box) for box in state.get("took") or []}

        def lines(way, held):
            out = []
            for r, row in enumerate(held):
                cells = []
                for c, by in enumerate(row):
                    cell = {}
                    if by is not None:
                        cell["on"] = True
                        if (way, r, c) == last:
                            cell["m"] = "last"
                    elif mine:
                        cell["act"] = "%s:%d:%d" % (way, r, c)
                    cells.append(cell)
                out.append(cells)
            return out
        boxes = []
        for r in range(rows):
            cells = []
            for c in range(cols):
                owner = state["boxes"][r][c]
                cell = {}
                if owner is not None:
                    cell["s"] = owner
                    if (r, c) in took:
                        cell["m"] = "new"
                cells.append(cell)
            boxes.append(cells)
        area = {"type": "dots", "id": "board", "cols": cols, "rows": rows, "h": lines("h", state["h"]), "v": lines("v", state["v"]),
                "boxes": boxes, "marks": marks_for(names), "mine": seat}
        totals = self.scores(state)
        left = cols * rows - sum(totals)
        if over:
            status = ""
        elif mine and took and last is not None and self.line(state, *last)[last[2]] == seat:
            status = "Your turn again: you took a box. Draw another line."
        elif mine:
            status = "Your turn: draw a line between two dots."
        else:
            status = "%s's turn." % names[turn]
        text = {"type": "text", "t": "1 box left" if left == 1 else "%d boxes left" % left} if not over else None
        return {"status": status, "areas": [area] + ([text] if text else []), "buttons": [], "seats": [str(t) for t in totals],
                "scores": " · ".join("%s %d" % (names[s], totals[s]) for s in range(n)), "over": "A tie for first place."}


tables.register(DotsAndBoxes())
