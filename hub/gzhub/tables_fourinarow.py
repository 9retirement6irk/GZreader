"""Four in a Row: two take turns dropping a disc into a frame of seven columns, six high; the first with four of
their own in a line wins (the owner, 2026-12-21: "Four in a Row, Dots and Boxes, Checkers"). GZreader's own name and
wording; the game itself is the old one everyone knows.

The state: {n: 2, turn, first (the seat that went first: its discs are the dark ones), grid: [6 rows from the top,
each 7 × None or a seat], moves, last: [row, col] or None, win: [[row, col], ...] or None, won: a seat (once four
are in a line), full: True (the frame filled with no four), out}.
"""
from . import tables
from .tables import Refused

COLS, ROWS, LINE = 7, 6, 4
WAYS = ((0, 1), (1, 0), (1, 1), (1, -1))  # across, down, and the two slants


def lowest(grid, col):
    """The row a disc dropped in `col` comes to rest in, or None when the column is full."""
    for row in range(ROWS - 1, -1, -1):
        if grid[row][col] is None:
            return row
    return None


def lines_through(grid, row, col):
    """The places of every line of four or more of one seat's discs that passes through (row, col), sorted; []
    when there's none."""
    seat = grid[row][col]
    found = set()
    if seat is None:
        return []
    for dr, dc in WAYS:
        run = [(row, col)]
        for way in (1, -1):
            r, c = row + dr * way, col + dc * way
            while 0 <= r < ROWS and 0 <= c < COLS and grid[r][c] == seat:
                run.append((r, c))
                r, c = r + dr * way, c + dc * way
        if len(run) >= LINE:
            found.update(run)
    return [list(p) for p in sorted(found)]


class FourInARow(tables.Rules):
    KIND, TITLE, V = "fourinarow", "Four in a Row", 1
    MIN, MAX = 2, 2
    SEAT_CHOICES = (2,)
    WHAT = "Take turns dropping a disc into the frame. The first with four in a line wins."
    ICON = "M3 4h18v16H3zM7.5 8.5h.01M12 8.5h.01M16.5 8.5h.01M7.5 12h.01M12 12h.01M16.5 12h.01M7.5 15.5h.01M12 15.5h.01M16.5 15.5h.01"
    RULES = "\n\n".join((
        "Four in a Row is for two. You take turns dropping one disc into a frame of seven columns, six high. A disc falls to the lowest empty place in its column.",
        "THE AIM. Be the first to get four of your own discs in a line: across, up and down, or on a slant.",
        "A DRAW. If the frame fills up and nobody has four in a line, nobody wins.",
        "WHO GOES FIRST. The hub chooses. Whoever goes first has the dark discs (red in colour); the other has the light ones (yellow).",
    ))

    def new(self, n, setup, rng):
        first = rng.randrange(2)
        return {"n": 2, "turn": first, "first": first, "grid": [[None] * COLS for _r in range(ROWS)], "moves": 0, "last": None, "win": None}

    def turn(self, state):
        return None if "won" in state or state.get("full") else state.get("turn")

    def act(self, state, seat, name, pick, rng):
        if self.turn(state) != seat:
            raise Refused("not_your_turn")
        if not name.startswith("drop:") or not name[5:].isdigit() or len(name) > 6:
            raise Refused("bad_move")
        col = int(name[5:])
        if not 0 <= col < COLS:
            raise Refused("bad_move")
        row = lowest(state["grid"], col)
        if row is None:
            raise Refused("bad_move")  # (a full column)
        state["grid"][row][col] = seat
        state["moves"] += 1
        state["last"] = [row, col]
        win = lines_through(state["grid"], row, col)
        if win:
            state["win"], state["won"] = win, seat
        elif state["moves"] >= COLS * ROWS:
            state["full"] = True
        else:
            state["turn"] = 1 - seat
        return "dropped a disc in column %d" % (col + 1)

    def result(self, state):
        if "won" in state:
            return {"winner": state["won"]}
        if state.get("full"):
            return {"winner": None}
        return None

    def glance(self, state, names):
        if "won" in state:
            return "Four in a line in %d moves" % state["moves"]
        if state.get("full"):
            return "The frame filled: a draw"
        return "No discs yet" if not state["moves"] else "1 disc in" if state["moves"] == 1 else "%d discs in" % state["moves"]

    def view(self, state, seat, names):
        grid, first = state["grid"], state["first"]
        over = self.result(state) is not None or "gave_up" in state or state.get("done") is True
        turn = None if over else state["turn"]
        mine = seat is not None and seat == turn and seat not in state.get("out", [])

        def tone(s):
            return 0 if s == first else 1
        win = {tuple(p) for p in state.get("win") or []}
        last = tuple(state["last"]) if state.get("last") else None
        lands = {col: lowest(grid, col) for col in range(COLS)} if mine else {}
        cells = []
        for row in range(ROWS):
            line = []
            for col in range(COLS):
                cell = {}
                if grid[row][col] is not None:
                    cell["p"] = tone(grid[row][col])
                    if (row, col) in win:
                        cell["m"] = "win"
                    elif (row, col) == last:
                        cell["m"] = "last"
                elif lands.get(col) == row:
                    cell["m"], cell["act"] = "drop", "drop:%d" % col
                line.append(cell)
            cells.append(line)
        area = {"type": "grid", "id": "frame", "look": "holes", "cols": COLS, "rows": ROWS, "cells": cells,
                "col_acts": ["drop:%d" % col if lands.get(col) is not None else None for col in range(COLS)] if mine else None,
                "mine": tone(seat) if seat is not None else None}
        if over:
            status = ""
        elif mine:
            status = "Your turn: choose a column for your disc."
        else:
            status = "%s's turn." % names[turn]
        return {"status": status, "areas": [area], "buttons": [], "seats": [{"t": "", "tone": tone(s)} for s in range(state["n"])],
                "over": "The frame is full with no four in a line: a draw."}


tables.register(FourInARow())
