"""Checkers: two play on the dark squares of a board of eight by eight, twelve pieces each. A piece moves one square
on a slant; it takes one of the other side's by jumping over it into the empty square beyond. A man moves forward
only; one that reaches the far row is crowned, and a king moves both ways (the owner, 2026-12-21: "Four in a Row,
Dots and Boxes, Checkers"). The old game as most play it in English; the wording is GZreader's own.

The rules kept here: you must jump when you can (any jump you like, when there are several); a piece that has
jumped and can jump again must, in the same turn; a man crowned at the far row ends its move there. Whoever has no
piece left, or no move on their turn, loses. Forty moves each with nothing taken and no man moved is a draw.

The state: {n: 2, turn, first (the seat with the dark pieces: it moves first), board: [8 rows from the top, each 8 ×
None or [seat, king]] (the dark pieces start at the foot and move up the board; the light ones start at the top and
move down), must: [row, col] or None (the piece that jumped and must jump again), quiet (moves in a row with nothing
taken and no man moved), moves, last: [[row, col], ...] (the squares the piece last moved has been on in its turn:
where it came from, each square it landed on, and where it is; [] before the first move), taken: [[row, col], ...]
(the squares of the pieces it took in that turn), won: a seat, draw: True, out}.

A player sees the board from their own side: their pieces start at the foot of it. The squares a view names are as
that player sees them; the acts are the hub's own ("m:<from row><from col>:<to row><to col>", rows and columns of
the state, from 0), so a device only ever sends back what it was offered.
"""
from . import tables
from .tables import Refused

SIZE = 8
QUIET = 80  # (forty moves each)
SLANTS = ((-1, -1), (-1, 1), (1, -1), (1, 1))


def dark(row, col):
    """Is this one of the squares the game is played on?"""
    return (row + col) % 2 == 1


def start_board(first):
    board = [[None] * SIZE for _r in range(SIZE)]
    for row in range(SIZE):
        for col in range(SIZE):
            if dark(row, col) and row < 3:
                board[row][col] = [1 - first, False]
            elif dark(row, col) and row >= SIZE - 3:
                board[row][col] = [first, False]
    return board


def ways(piece, first):
    """The slants a piece may go along: a man forward only (up the board for the dark side), a king all four."""
    seat, king = piece
    if king:
        return SLANTS
    ahead = -1 if seat == first else 1
    return tuple(way for way in SLANTS if way[0] == ahead)


def inside(row, col):
    return 0 <= row < SIZE and 0 <= col < SIZE


def jumps(board, row, col, first):
    """The jumps the piece at (row, col) can make: [(to row, to col, taken row, taken col), ...]."""
    piece = board[row][col]
    found = []
    if piece is None:
        return found
    for dr, dc in ways(piece, first):
        over_r, over_c, to_r, to_c = row + dr, col + dc, row + dr * 2, col + dc * 2
        if inside(to_r, to_c) and board[to_r][to_c] is None and board[over_r][over_c] is not None and board[over_r][over_c][0] != piece[0]:
            found.append((to_r, to_c, over_r, over_c))
    return found


def steps(board, row, col, first):
    """The plain moves the piece at (row, col) can make: [(to row, to col), ...]."""
    piece = board[row][col]
    if piece is None:
        return []
    return [(row + dr, col + dc) for dr, dc in ways(piece, first) if inside(row + dr, col + dc) and board[row + dr][col + dc] is None]


def pieces(board, seat):
    return [(r, c) for r in range(SIZE) for c in range(SIZE) if board[r][c] is not None and board[r][c][0] == seat]


def legal(state, seat=None):
    """What `seat` (whoever's turn it is, when None) may do now: {(row, col): [(to row, to col, taken or None), ...]}.
    A piece that must jump again is the only one that moves; with a jump to make anywhere, only jumps are moves."""
    board, first = state["board"], state["first"]
    seat = state["turn"] if seat is None else seat
    must = state.get("must")
    if must:
        row, col = must
        found = jumps(board, row, col, first)
        return {(row, col): [(r, c, (tr, tc)) for r, c, tr, tc in found]} if found else {}
    out = {}
    for row, col in pieces(board, seat):
        found = jumps(board, row, col, first)
        if found:
            out[(row, col)] = [(r, c, (tr, tc)) for r, c, tr, tc in found]
    if out:
        return out
    for row, col in pieces(board, seat):
        found = steps(board, row, col, first)
        if found:
            out[(row, col)] = [(r, c, None) for r, c in found]
    return out


class Checkers(tables.Rules):
    KIND, TITLE, V = "checkers", "Checkers", 1
    MIN, MAX = 2, 2
    SEAT_CHOICES = (2,)
    WHAT = "Move on the slant, jump to take. Reach the far row for a king. Take all of the other side's pieces, or leave them no move."
    ICON = "M4 4h16v16H4zM4 12h16M12 4v16M8 8h.01M16 16h.01"
    RULES = "\n\n".join((
        "Checkers is for two, on the dark squares of a board of eight by eight. Each side has twelve pieces. You see the board from your own side: your pieces start at the foot of it.",
        "A MOVE. Choose one of your pieces, then the square it goes to. A piece moves one square on a slant, forward, to an empty square.",
        "A JUMP. If one of the other side's pieces is next to yours on a slant with an empty square beyond it, jump over it: it is taken off the board. You must jump when you can. If the same piece can then jump again, it must, in the same turn.",
        "A KING. A piece that reaches the far row is crowned, and its move ends there. A king moves and jumps backward as well as forward, still one square at a time.",
        "THE END. You win when the other side has no pieces left, or cannot move on their turn. Forty moves each with nothing taken and no plain piece moved is a draw.",
        "WHO GOES FIRST. The hub chooses. Whoever goes first has the dark pieces (red in colour); the other has the light ones (yellow).",
    ))

    # ---------------------------------------------------------------- the table
    def new(self, n, setup, rng):
        first = rng.randrange(2)
        return {"n": 2, "turn": first, "first": first, "board": start_board(first), "must": None, "quiet": 0, "moves": 0, "last": [], "taken": []}

    def turn(self, state):
        return None if "won" in state or state.get("draw") else state.get("turn")

    def left(self, state):
        return [len(pieces(state["board"], seat)) for seat in range(2)]

    # ---------------------------------------------------------------- what a player does
    def act(self, state, seat, name, pick, rng):
        if self.turn(state) != seat:
            raise Refused("not_your_turn")
        parts = name.split(":")
        if len(parts) != 3 or parts[0] != "m" or len(parts[1]) != 2 or len(parts[2]) != 2 or any(ch not in "01234567" for ch in parts[1] + parts[2]):
            raise Refused("bad_move")
        from_r, from_c, to_r, to_c = int(parts[1][0]), int(parts[1][1]), int(parts[2][0]), int(parts[2][1])
        found = [move for move in legal(state).get((from_r, from_c), []) if move[0] == to_r and move[1] == to_c]
        if not found:
            raise Refused("bad_move")  # (not a piece of theirs that can move, not a square it can go to, or a jump is waiting)
        board = state["board"]
        taken = found[0][2]
        piece = board[from_r][from_c]
        board[from_r][from_c], board[to_r][to_c] = None, piece
        if taken:
            board[taken[0]][taken[1]] = None
        state["quiet"] = 0 if taken or not piece[1] else state["quiet"] + 1
        crowned = not piece[1] and to_r == (0 if seat == state["first"] else SIZE - 1)
        if crowned:
            piece[1] = True
        state["moves"] += 1
        if state.get("must"):
            # (the same turn going on: the piece's way so far, and everything it has taken)
            state["last"].append([to_r, to_c])
        else:
            state["last"], state["taken"] = [[from_r, from_c], [to_r, to_c]], []
        if taken:
            state["taken"].append(list(taken))
        again = bool(taken) and not crowned and bool(jumps(board, to_r, to_c, state["first"]))
        did = "took a piece" if taken else "moved a piece"
        if again:
            state["must"] = [to_r, to_c]
            return did + ", with another jump to come"
        state["must"] = None
        state["turn"] = 1 - seat
        if not pieces(board, 1 - seat):
            state["won"] = seat
            return "took the last piece"
        if not legal(state):
            state["won"] = seat  # (the other side has pieces, and none of them can move)
            return did + (", crowned a king" if crowned else "") + " and left the other side no move"
        if state["quiet"] >= QUIET:
            state["draw"] = True
        return did + (" and crowned a king" if crowned else "")

    def result(self, state):
        if "won" in state:
            return {"winner": state["won"]}
        if state.get("draw"):
            return {"winner": None}
        return None

    def glance(self, state, names):
        left = self.left(state)
        return " · ".join("%s %d" % (names[seat], left[seat]) for seat in range(2)) + (" (a draw)" if state.get("draw") else "")

    # ---------------------------------------------------------------- what a player sees
    def view(self, state, seat, names):
        board, first = state["board"], state["first"]
        over = self.result(state) is not None or "gave_up" in state or state.get("done") is True
        turn = None if over else state["turn"]
        mine = seat is not None and seat == turn and seat not in state.get("out", [])
        # (a player sees the board from their own side: the light side's is turned round)
        turned = seat is not None and seat != first

        def shown(row, col):
            return (SIZE - 1 - row, SIZE - 1 - col) if turned else (row, col)

        def tone(s):
            return 0 if s == first else 1
        moves = legal(state) if mine else {}
        way = [tuple(square) for square in state.get("last") or []]
        went, came = (way[-1] if way else None), set(way[:-1])
        gone = {tuple(square) for square in state.get("taken") or []}
        cells = [[{} for _c in range(SIZE)] for _r in range(SIZE)]
        for row in range(SIZE):
            for col in range(SIZE):
                cell = cells[shown(row, col)[0]][shown(row, col)[1]]
                piece = board[row][col]
                if piece is not None:
                    cell["p"] = tone(piece[0])
                    if piece[1]:
                        cell["k"] = True
                    if (row, col) == went:
                        cell["m"] = "last"
                    if (row, col) in moves:
                        cell["to"] = [dict({"r": shown(r, c)[0], "c": shown(r, c)[1], "act": "m:%d%d:%d%d" % (row, col, r, c)}, **({"x": True} if taken else {}))
                                      for r, c, taken in moves[(row, col)]]
                elif (row, col) in gone:
                    cell["m"] = "gone"
                elif (row, col) in came:
                    cell["m"] = "from"
        area = {"type": "board", "id": "board", "cols": SIZE, "rows": SIZE, "shade": 1, "cells": cells, "mine": tone(seat) if seat is not None else None}
        jump = any(taken for found in moves.values() for _r, _c, taken in found)
        if over:
            status = ""
        elif mine and state.get("must"):
            status = "Your turn again: jump again with the same piece."
        elif mine and jump:
            status = "Your turn: you must jump. Choose the piece, then where it lands."
        elif mine:
            status = "Your turn: choose a piece, then the square it goes to."
        else:
            status = "%s's turn." % names[turn]
        left = self.left(state)
        return {"status": status, "areas": [area], "buttons": [], "seats": [{"t": str(left[s]), "tone": tone(s)} for s in range(2)],
                "over": "A draw: forty moves each with nothing taken and no plain piece moved."}


tables.register(Checkers())
