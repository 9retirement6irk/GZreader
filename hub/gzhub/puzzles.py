"""The game board's puzzle games on the hub's Play tab: the crossword, the word search, the scramble, the maze and the
sudoku, each on a set of its own, kept where the Kindle keeps it: the person's game board record (store.games.play[kind],
the "games" document their Kindles share through the hub: gzhub/solo.py). A puzzle begun on a Kindle goes on here and
the other way round.

Ported from gzreader_puzzles.lua (the puzzles, made from the same seed with the same generator, so a set gives the same
puzzle on the hub as on a Kindle: hub/tests/test_play.py has luajit check) and gzreader_gameboard.lua (the sets, their
themes and how a finished puzzle goes into the board's history and totals). A theme here is one of the board's
categories or seasons, or "A bit of everything" (play_data.json's themes); a set the Kindle made from a book, today's
paper, flashcards or the AI is played here as it is, and "New game, same theme" shuffles its words again.

The maze's size: a Kindle sizes a maze for its screen, and starts again when the size changes. One made here, or one
not yet begun, is given a size of its own (`maze_size`, as a challenge's is), so the Kindle plays the same maze.
"""
import math
import re
import time

from . import meowdoku
from .solo import as_dict, as_list, data, num

SET_KINDS = ["cross", "words", "scramble", "maze"]
KINDS = ("cross", "words", "scramble", "maze", "sudoku", "meowdoku")
WORD_GAMES = ("cross", "words", "scramble")
CROSS_SIZE, CROSS_WORDS = 11, 9
WORDS_SIZE, WORDS_COUNT, WORDS_DIRS = 10, 8, 6
SUDOKU_GIVEN = 34
SCRAMBLE_WORDS = 6
QUICK = 180
HISTORY_MAX = 200
DAYS_MAX = 400
MIX_EACH = 3
DIRS = [(1, 0), (0, 1), (1, 1), (1, -1), (-1, 0), (0, -1), (-1, -1), (-1, 1)]
# (a maze cell's open sides, added up: north 1, east 2, south 4, west 8; each with its step and the side opposite)
SIDES = {"n": (1, 0, -1, 4), "e": (2, 1, 0, 8), "s": (4, 0, 1, 1), "w": (8, -1, 0, 2)}
SIDE_NAMES = ("n", "e", "s", "w")
# (a maze made here, or one not begun: its size by level, about what a Paperwhite shows)
MAZE_SIZES = {"easy": (10, 13), "normal": (14, 18), "hard": (19, 25)}
LEVELS = ("easy", "normal", "hard")


# ---------------------------------------------------------------- chance (Puzzles.rng)
class Rng:
    """The day's numbers: the same text always gives the same run (Park-Miller, as the Kindle's)."""

    def __init__(self, text):
        s = 7
        for b in str(text).encode("utf-8"):
            s = (s * 31 + b) % 2147483647
        if s == 0:
            s = 1
        for _i in range(5):
            s = (s * 16807) % 2147483647
        self.s = s

    def pick(self, n):
        """1..n"""
        self.s = (self.s * 16807) % 2147483647
        return self.s % n + 1

    def shuffle(self, items):
        for i in range(len(items), 1, -1):
            j = self.pick(i)
            items[i - 1], items[j - 1] = items[j - 1], items[i - 1]
        return items


def level_spec(kind, level):
    """What a level means for a game (gzreader_gamelevel.lua's Level.spec): Normal's for a level that isn't one."""
    spec = data()["levels"].get(kind) or {}
    return spec.get(level if level in LEVELS else "normal") or {}


def word_list():
    return data()["puzzle_words"]


def clues():
    return data()["clues"]


# ---------------------------------------------------------------- sudoku
def _box(r, c):
    return (r // 3) * 3 + (c // 3)


def sudoku_count(cells, limit):
    """How many answers a grid (81 numbers, 0 = empty) has, counted up to `limit`."""
    rows, cols, boxes, g = [0] * 9, [0] * 9, [0] * 9, list(cells)
    for i in range(81):
        v = g[i]
        if v:
            r, c = divmod(i, 9)
            m = 1 << v
            if rows[r] & m or cols[c] & m or boxes[_box(r, c)] & m:
                return 0
            rows[r] |= m
            cols[c] |= m
            boxes[_box(r, c)] |= m
    count = [0]

    def go():
        best = best_n = best_used = None
        for i in range(81):
            if g[i] == 0:
                r, c = divmod(i, 9)
                used = rows[r] | cols[c] | boxes[_box(r, c)]
                n = sum(1 for v in range(1, 10) if not used & (1 << v))
                if n == 0:
                    return
                if best is None or n < best_n:
                    best, best_n, best_used = i, n, used
                if n == 1:
                    break
        if best is None:
            count[0] += 1
            return
        r, c = divmod(best, 9)
        b = _box(r, c)
        for v in range(1, 10):
            m = 1 << v
            if not best_used & m:
                g[best] = v
                rows[r] |= m
                cols[c] |= m
                boxes[b] |= m
                go()
                rows[r] &= ~m
                cols[c] &= ~m
                boxes[b] &= ~m
                g[best] = 0
                if count[0] >= limit:
                    return
    go()
    return count[0]


def sudoku(seed, wanted=None):
    """{given: 81 digits (0 where you write), answer: 81 digits}, one answer only (Puzzles.sudoku)."""
    wanted = wanted if isinstance(wanted, (int, float)) and not isinstance(wanted, bool) else SUDOKU_GIVEN
    R = Rng("sudoku:" + str(seed))

    def order():
        out = []
        for band in R.shuffle([0, 1, 2]):
            for k in R.shuffle([0, 1, 2]):
                out.append(band * 3 + k)
        return out
    rs = order()
    cs = order()
    nums = R.shuffle([1, 2, 3, 4, 5, 6, 7, 8, 9])
    answer = [0] * 81
    for r in range(9):
        for c in range(9):
            answer[r * 9 + c] = nums[(3 * (rs[r] % 3) + rs[r] // 3 + cs[c]) % 9]
    given, left = list(answer), 81
    spots = R.shuffle(list(range(1, 42)))
    for a in spots:
        if left <= wanted:
            break
        b = 82 - a
        va, vb = given[a - 1], given[b - 1]
        given[a - 1], given[b - 1] = 0, 0
        if sudoku_count(given, 2) == 1:
            left -= 1 if a == b else 2
        else:
            given[a - 1], given[b - 1] = va, vb
    return {"given": "".join(map(str, given)), "answer": "".join(map(str, answer))}


# ---------------------------------------------------------------- word search
def word_search(seed, size=None, count=None, first=None, only=False, dirs=None):
    """{size, grid (row by row), words: [{word, x, y, dx, dy}]} (x, y from 1) (Puzzles.wordSearch)."""
    size, count = size or WORDS_SIZE, count or WORDS_COUNT
    dirs = max(1, min(len(DIRS), int(dirs) if isinstance(dirs, (int, float)) and not isinstance(dirs, bool) else WORDS_DIRS))
    R = Rng("words:" + str(seed))
    pool, own, has = [], [], set()
    for w in first or []:
        if isinstance(w, str) and re.fullmatch(r"[A-Z]+", w) and 4 <= len(w) <= size - 2 and w not in has:
            has.add(w)
            pool.append(w)
    R.shuffle(pool)
    if not (only and len(pool) >= count):
        own = [w for w in word_list() if 4 <= len(w) <= size - 2 and w not in has]
    R.shuffle(own)
    pool += own
    cells, words = {}, []

    def fits(w, x, y, dx, dy):
        ex, ey = x + dx * (len(w) - 1), y + dy * (len(w) - 1)
        if ex < 1 or ex > size or ey < 1 or ey > size:
            return False
        for i in range(len(w)):
            at = cells.get((y + dy * i - 1) * size + x + dx * i)
            if at and at != w[i]:
                return False
        return True
    for w in pool:
        if len(words) >= count:
            break
        for _try in range(60):
            d = DIRS[R.pick(dirs) - 1]
            x = R.pick(size)
            y = R.pick(size)
            if fits(w, x, y, d[0], d[1]):
                for i in range(len(w)):
                    cells[(y + d[1] * i - 1) * size + x + d[0] * i] = w[i]
                words.append({"word": w, "x": x, "y": y, "dx": d[0], "dy": d[1]})
                break
    out = []
    for i in range(1, size * size + 1):
        out.append(cells.get(i) or chr(64 + R.pick(26)))
    words.sort(key=lambda w: w["word"])
    return {"size": size, "grid": "".join(out), "words": words}


def word_at(ws, x1, y1, x2, y2):
    """Which word lies exactly from one cell to the other (either way round): its number from 1, or None."""
    for i, w in enumerate(ws["words"], 1):
        ex, ey = w["x"] + w["dx"] * (len(w["word"]) - 1), w["y"] + w["dy"] * (len(w["word"]) - 1)
        if (w["x"], w["y"], ex, ey) == (x1, y1, x2, y2) or (w["x"], w["y"], ex, ey) == (x2, y2, x1, y1):
            return i
    return None


def pack_words(ws):
    return ",".join("%s:%d:%d:%d:%d" % (w["word"], w["x"], w["y"], w["dx"], w["dy"]) for w in ws["words"])


def unpack_words(p):
    if not isinstance(p, dict) or not isinstance(p.get("grid"), str) or not isinstance(p.get("placed"), str):
        return None
    size = int(math.sqrt(len(p["grid"])) + 0.5)
    if size < 4 or size * size != len(p["grid"]) or re.search(r"[^A-Z]", p["grid"]):
        return None
    words = [{"word": w, "x": int(x), "y": int(y), "dx": int(dx), "dy": int(dy)}
             for w, x, y, dx, dy in re.findall(r"([A-Z]+):(\d+):(\d+):(-?\d):(-?\d)", p["placed"])]
    if not words:
        return None
    return {"size": size, "grid": p["grid"], "words": words, "src": p.get("src")}


# ---------------------------------------------------------------- crossword
def crossword(seed, entries, size=None, count=None):
    """{cols, rows, words: [{word, clue, x, y, d ("a" | "d"), n}]} (Puzzles.crossword): every word crosses another, no
    two touch except where they cross; numbered as crosswords are."""
    size, count = size or CROSS_SIZE, count or CROSS_WORDS
    pool, has = [], set()
    for e in entries or []:
        w = e.get("word") if isinstance(e, dict) else None
        if isinstance(w, str) and re.fullmatch(r"[A-Z]+", w) and 3 <= len(w) <= size and isinstance(e.get("clue"), str) and e["clue"] \
                and w not in has:
            has.add(w)
            pool.append(e)

    def attempt(order):
        letters, dirs, placed = {}, {}, []

        def at(x, y):
            return letters.get((y - 1) * size + x)

        def inside(x, y):
            return 1 <= x <= size and 1 <= y <= size

        def fits(w, x, y, d):
            dx, dy = (1, 0) if d == "a" else (0, 1)
            ex, ey = x + dx * (len(w) - 1), y + dy * (len(w) - 1)
            if not inside(x, y) or not inside(ex, ey):
                return None
            if (inside(x - dx, y - dy) and at(x - dx, y - dy)) or (inside(ex + dx, ey + dy) and at(ex + dx, ey + dy)):
                return None
            shared = 0
            for i in range(len(w)):
                cx, cy = x + dx * i, y + dy * i
                have = at(cx, cy)
                if have:
                    if have != w[i] or dirs[(cy - 1) * size + cx].get(d):
                        return None
                    shared += 1
                elif (inside(cx + dy, cy + dx) and at(cx + dy, cy + dx)) or (inside(cx - dy, cy - dx) and at(cx - dy, cy - dx)):
                    return None
            return shared

        def put(e, x, y, d):
            dx, dy = (1, 0) if d == "a" else (0, 1)
            for i in range(len(e["word"])):
                idx = (y + dy * i - 1) * size + x + dx * i
                letters[idx] = e["word"][i]
                dirs.setdefault(idx, {})[d] = True
            placed.append({"word": e["word"], "clue": e["clue"], "x": x, "y": y, "d": d})
        used = set()
        if not order:
            return placed
        e1 = order[0]
        put(e1, (size - len(e1["word"])) // 2 + 1, size // 2 + 1, "a")
        used.add(0)
        for _pass in range(2):
            for k in range(1, len(order)):
                if len(placed) >= count:
                    break
                if k in used:
                    continue
                w = order[k]["word"]
                best = best_score = None
                for i in range(1, len(w) + 1):
                    ch = w[i - 1]
                    for idx, have in list(letters.items()):
                        if have != ch:
                            continue
                        cx, cy = (idx - 1) % size + 1, (idx - 1) // size + 1
                        for d in ("a", "d"):
                            x, y = cx - (i - 1 if d == "a" else 0), cy - (i - 1 if d == "d" else 0)
                            shared = fits(w, x, y, d)
                            if shared and shared >= 1:
                                mid = (size + 1) / 2
                                mx = x + ((len(w) - 1) / 2 if d == "a" else 0)
                                my = y + ((len(w) - 1) / 2 if d == "d" else 0)
                                score = shared * 100 - (abs(mx - mid) + abs(my - mid)) - (y * size + x) / 10000 - (0.00001 if d == "d" else 0)
                                if best_score is None or score > best_score:
                                    best, best_score = (x, y, d), score
                if best:
                    put(order[k], best[0], best[1], best[2])
                    used.add(k)
        return placed
    best = []
    for t in range(1, min(6, len(pool)) + 1):
        order = list(pool)
        order[0], order[t - 1] = order[t - 1], order[0]
        placed = attempt(order)
        if len(placed) > len(best):
            best = placed
        if len(best) >= count:
            break
    if not best:
        return {"cols": 0, "rows": 0, "words": []}
    x1 = y1 = size
    x2 = y2 = 1
    for w in best:
        ex = w["x"] + (len(w["word"]) - 1 if w["d"] == "a" else 0)
        ey = w["y"] + (len(w["word"]) - 1 if w["d"] == "d" else 0)
        x1, y1, x2, y2 = min(x1, w["x"]), min(y1, w["y"]), max(x2, ex), max(y2, ey)
    for w in best:
        w["x"], w["y"] = w["x"] - x1 + 1, w["y"] - y1 + 1
    out = {"cols": x2 - x1 + 1, "rows": y2 - y1 + 1, "words": best}
    return cross_number(out)


def cross_number(cw):
    starts = sorted({(w["y"] - 1) * cw["cols"] + w["x"] for w in cw["words"]})
    number = {k: n for n, k in enumerate(starts, 1)}
    for w in cw["words"]:
        w["n"] = number[(w["y"] - 1) * cw["cols"] + w["x"]]
    cw["words"].sort(key=lambda w: (0 if w["d"] == "a" else 1, w["n"]))
    return cw


def cross_first(cw):
    """An empty crossword with each word's first letter written in (an easy one's)."""
    fill = ["."] * (cw["cols"] * cw["rows"])
    for w in cw["words"]:
        fill[(w["y"] - 1) * cw["cols"] + w["x"] - 1] = w["word"][0]
    return "".join(fill)


def cross_cells(cw):
    """{cell (from 1): {letter, n, a, d}}: each square, its number shown and its words' places in cw.words (from 1)."""
    cells = {}
    for i, w in enumerate(cw["words"], 1):
        for k in range(len(w["word"])):
            idx = (w["y"] + (k if w["d"] == "d" else 0) - 1) * cw["cols"] + w["x"] + (k if w["d"] == "a" else 0)
            c = cells.setdefault(idx, {"letter": w["word"][k]})
            c[w["d"]] = i
            if k == 0:
                c["n"] = w["n"]
    return cells


def cross_check(cw, fill):
    """(wrong cells, how many squares are still empty, solved)."""
    wrong, left = [], 0
    for cell, c in cross_cells(cw).items():
        ch = fill[cell - 1:cell]
        if ch in (".", ""):
            left += 1
        elif ch != c["letter"]:
            wrong.append(cell)
    return sorted(wrong), left, left == 0 and not wrong


# ---------------------------------------------------------------- maze
def maze(seed, cols, rows):
    """{cols, rows, cells: open sides of each cell} (Puzzles.maze): one way between any two cells."""
    R = Rng("maze:%s:%dx%d" % (seed, cols, rows))
    cells, seen = [0] * (cols * rows + 1), {1}
    stack = [1]
    while stack:
        at = stack[-1]
        x, y = (at - 1) % cols, (at - 1) // cols
        ways = []
        for name in SIDE_NAMES:
            d = SIDES[name]
            nx, ny = x + d[1], y + d[2]
            if 0 <= nx < cols and 0 <= ny < rows and (ny * cols + nx + 1) not in seen:
                ways.append(d)
        if not ways:
            stack.pop()
        else:
            d = ways[R.pick(len(ways)) - 1]
            to = (y + d[2]) * cols + x + d[1] + 1
            cells[at] |= d[0]
            cells[to] |= d[3]
            seen.add(to)
            stack.append(to)
    return {"cols": cols, "rows": rows, "cells": cells[1:]}


def maze_open(mz, at, side):
    return 1 <= at <= len(mz["cells"]) and bool(mz["cells"][at - 1] & SIDES[side][0])


def maze_walk(mz, at, side):
    """From a cell towards a side until a wall, a turning or a crossing: the cells passed."""
    d, path, last = SIDES[side], [], mz["cols"] * mz["rows"]
    while maze_open(mz, at, side):
        at = at + d[2] * mz["cols"] + d[1]
        path.append(at)
        if at == last:
            break
        if sum(1 for o in SIDES.values() if mz["cells"][at - 1] & o[0]) > 2:
            break
    return path


def maze_side(mz, at, to):
    cols = mz["cols"]
    if to == at - cols:
        return "n"
    if to == at + cols and to <= cols * mz["rows"]:
        return "s"
    if to == at + 1 and at % cols != 0:
        return "e"
    if to == at - 1 and at % cols != 1:
        return "w"
    return None


def maze_trace(mz, at, cells):
    """The squares walked for a line drawn through the maze (Puzzles.mazeTrace)."""
    path, last, started = [], mz["cols"] * mz["rows"], False
    cols = mz["cols"]
    for c in cells or []:
        if not isinstance(c, int) or isinstance(c, bool):
            continue
        if at == last:
            break
        if c != at and 1 <= c <= last:
            side = maze_side(mz, at, c)
            if side:
                if maze_open(mz, at, side):
                    at = c
                    path.append(at)
                    started = True
                elif started:
                    break
            else:
                step = None
                ax, ay = (at - 1) % cols, (at - 1) // cols
                cx, cy = (c - 1) % cols, (c - 1) // cols
                if ay == cy and abs(cx - ax) <= 3:
                    step = "e" if cx > ax else "w"
                elif ax == cx and abs(cy - ay) <= 3:
                    step = "s" if cy > ay else "n"
                run, here = [], at
                while step and here != c:
                    if not maze_open(mz, here, step):
                        run = None
                        break
                    here = here + SIDES[step][2] * cols + SIDES[step][1]
                    run.append(here)
                if step and run is not None:
                    for r in run:
                        path.append(r)
                        if r == last:
                            break
                    at = path[-1]
                    started = True
                elif started:
                    break
        elif c == at:
            started = True
    return path


# ---------------------------------------------------------------- scramble
def jumble(word, seed, keep_first=False):
    """A word's letters in another order (never the word itself when they allow another) (Puzzles.jumble)."""
    R = Rng("jumble:%s:%s" % (seed, word))
    rest = word[1:]
    if keep_first and len(rest) >= 2 and any(ch != rest[0] for ch in rest):
        letters = list(rest)
        for _try in range(8):
            R.shuffle(letters)
            if "".join(letters) != rest:
                break
        return word[0] + "".join(letters)
    letters = list(word)
    for _try in range(8):
        R.shuffle(letters)
        if "".join(letters) != word:
            break
    return "".join(letters)


def scramble(seed, entries, count=None, o=None):
    """{words: [{w, c, cur}], at: 1, first} (Puzzles.scramble)."""
    count, o = count or SCRAMBLE_WORDS, o or {}
    lo, hi = o.get("min") or 4, o.get("max") or 9
    out, has = [], set()
    for e in entries or []:
        if len(out) >= count:
            break
        w = e.get("word") if isinstance(e, dict) else None
        if isinstance(w, str) and re.fullmatch(r"[A-Z]+", w) and lo <= len(w) <= hi and w not in has and any(ch != w[0] for ch in w):
            has.add(w)
            one = {"w": w, "cur": jumble(w, seed, o.get("first"))}
            if e.get("clue"):
                one["c"] = e["clue"]
            out.append(one)
    sc = {"words": out, "at": 1}
    if o.get("first"):
        sc["first"] = True
    return sc


def scramble_done(sc):
    words = as_list(as_dict(sc).get("words"))
    return bool(words) and all(isinstance(e, dict) and e.get("cur") == e.get("w") for e in words)


# ---------------------------------------------------------------- a set and its puzzles (Puzzles.* on a set)
def set_entries(p, most=11):
    out = []
    for e in as_list(p.get("entries")):
        w = e.get("word") if isinstance(e, dict) and isinstance(e.get("word"), str) else None
        if w and re.fullmatch(r"[A-Za-z]+", w) and 3 <= len(w) <= most:
            w = w.upper()
            c = e.get("clue")
            out.append({"word": w, "clue": c if isinstance(c, str) and c else None})
    return out


def own_padding(has, seed):
    own = [{"word": w, "clue": clues()[w]} for w in word_list() if clues().get(w) and w not in has]
    Rng(seed).shuffle(own)
    return own


def set_cross(p):
    """The set's crossword: (cw, fill), made the first time (Puzzles.dayCross on a set)."""
    c = as_dict(p.get("cross"))
    cw = None
    if isinstance(c.get("words"), list) and num(c.get("cols")) and num(c.get("rows")):
        cw = {"cols": int(c["cols"]), "rows": int(c["rows"]), "src": c.get("src"), "words": []}
        for w in c["words"]:
            if isinstance(w, dict) and isinstance(w.get("w"), str) and re.fullmatch(r"[A-Z]+", w["w"]) and num(w.get("x")) and num(w.get("y")) \
                    and w.get("d") in ("a", "d"):
                cw["words"].append({"word": w["w"], "clue": str(w.get("c") or ""), "x": int(w["x"]), "y": int(w["y"]), "d": w["d"]})
        if len(cw["words"]) < 2 or len(cw["words"]) != len(c["words"]):
            cw = None
        else:
            cross_number(cw)
    if not cw:
        L = level_spec("cross", p.get("level"))
        entries, has = [], set()
        for e in set_entries(p, L.get("size", CROSS_SIZE)):
            if e["clue"]:
                entries.append(e)
                has.add(e["word"])
        if len(entries) < max(8, L.get("count", CROSS_WORDS)) and not (p.get("own") and len(entries) >= 2):
            entries += own_padding(has, "cross:" + str(p.get("day")))[:30]
        cw = crossword(str(p.get("day")), entries, L.get("size"), L.get("count"))
        cw["src"] = "set"
        kept = [{"w": w["word"], "c": w["clue"], "x": w["x"], "y": w["y"], "d": w["d"]} for w in cw["words"]]
        p["cross"] = {"src": "set", "cols": cw["cols"], "rows": cw["rows"], "words": kept,
                      "fill": cross_first(cw) if L.get("first") else "." * (cw["cols"] * cw["rows"])}
        if L.get("first"):
            p["cross"]["first"] = True
    fill = p["cross"].get("fill")
    if not isinstance(fill, str) or len(fill) != cw["cols"] * cw["rows"] or re.search(r"[^A-Z.]", fill):
        fill = "." * (cw["cols"] * cw["rows"])
        p["cross"]["fill"] = fill
    return cw, fill


def set_words(p):
    """The set's word search and the numbers found: (ws, {n}) (Puzzles.dayWords on a set)."""
    ws = unpack_words(p.get("words"))
    if not ws:
        L = level_spec("words", p.get("level"))
        size = L.get("size", WORDS_SIZE)
        first = [e["word"] for e in set_entries(p, size - 2)]
        long_ = sum(1 for w in first if len(w) >= 4)
        count = min(L.get("count", WORDS_COUNT), long_) if (p.get("own") and long_ >= 2) else L.get("count", WORDS_COUNT)
        ws = word_search(str(p.get("day")), size, count, first, True, L.get("dirs"))
        ws["src"] = "set"
        p["words"] = {"grid": ws["grid"], "placed": pack_words(ws), "src": "set", "of": len(ws["words"])}
    found = set()
    for n in re.findall(r"\d+", str(as_dict(p.get("words")).get("found") or "")):
        if 1 <= int(n) <= len(ws["words"]):
            found.add(int(n))
    return ws, found


def set_scramble(p):
    """The set's scramble (Puzzles.dayScramble on a set)."""
    sc = p.get("scramble")
    ok = isinstance(sc, dict) and isinstance(sc.get("words"), list) and len(sc["words"]) > 0
    for e in as_list(sc.get("words")) if ok else []:
        if not (isinstance(e, dict) and isinstance(e.get("w"), str) and isinstance(e.get("cur"), str) and len(e["cur"]) == len(e["w"])):
            ok = False
    if not ok:
        entries = set_entries(p, 9)
        if len(entries) < SCRAMBLE_WORDS and not (p.get("own") and len(entries) >= 2):
            has = {e["word"] for e in entries}
            own = [{"word": w, "clue": clues().get(w)} for w in word_list() if w not in has]
            Rng("scramble:" + str(p.get("day"))).shuffle(own)
            entries += own
        L = level_spec("scramble", p.get("level"))
        if L.get("long"):
            entries = [e for _i, e in sorted(enumerate(entries), key=lambda ie: (-len(ie[1]["word"]), ie[0]))]
        sc = scramble(str(p.get("day")), entries, None, L)
        if len(sc["words"]) < 2 and (L.get("min") or L.get("max")):
            sc = scramble(str(p.get("day")), entries)
        p["scramble"] = sc
    n = num(sc.get("at"), 1)
    sc["at"] = int(max(1, min(len(sc["words"]), n)))
    return sc


def maze_size(p):
    """The size the set's maze is played at: its own (a challenge's, or one made here); else the size it's going at
    on a Kindle (begun); else one by its level, written in the set so a Kindle plays the same."""
    fixed = as_dict(p.get("maze_size"))
    if num(fixed.get("cols")) and num(fixed.get("rows")):
        return int(fixed["cols"]), int(fixed["rows"])
    m = as_dict(p.get("maze"))
    if num(m.get("cols")) and num(m.get("rows")) and num(m.get("at"), 1) > 1:
        cols, rows = int(m["cols"]), int(m["rows"])
    else:
        cols, rows = MAZE_SIZES.get(p.get("level") if p.get("level") in LEVELS else "normal")
    p["maze_size"] = {"cols": cols, "rows": rows}
    return cols, rows


def set_maze(p):
    """The set's maze, where you are and where you've been: (mz, at, {seen}) (Puzzles.dayMaze on a set)."""
    cols, rows = maze_size(p)
    mz = maze(str(p.get("day")), cols, rows)
    m = p.get("maze")
    if not (isinstance(m, dict) and m.get("cols") == cols and m.get("rows") == rows and num(m.get("at"), 0) >= 1 and m["at"] <= cols * rows):
        m = {"cols": cols, "rows": rows, "at": 1, "seen": "1"}
        p["maze"] = m
    seen = {int(n) for n in re.findall(r"\d+", str(m.get("seen") or ""))}
    seen.add(int(m["at"]))
    return mz, int(m["at"]), seen


def set_sudoku(p):
    """The set's sudoku: {given, answer, fill} (Puzzles.daySudoku on a set)."""
    s = p.get("sudoku")
    if not (isinstance(s, dict) and isinstance(s.get("given"), str) and len(s["given"]) == 81 and isinstance(s.get("answer"), str) and len(s["answer"]) == 81):
        s = sudoku(p.get("day"), level_spec("sudoku", p.get("level")).get("given"))
        s["fill"] = s["given"]
        p["sudoku"] = s
    if not isinstance(s.get("fill"), str) or len(s["fill"]) != 81:
        s["fill"] = s["given"]
    return s


def set_meowdoku(p):
    spec = level_spec("meowdoku", p.get("level"))
    n = spec["size"]
    m = as_dict(p.get("meowdoku"))
    if m.get("n") != n or any(not isinstance(m.get(k), str) or len(m[k]) != n * n for k in ("regions", "answer", "fill")):
        regions, answer = meowdoku.generate(n, p["day"], Rng)
        m = dict(n=n, regions=regions, answer=answer, auto=spec["auto"], stage=p.get("stage", 1), bank=p.get("bank", 0), hints=0)
        meowdoku.reset(m)
        p["meowdoku"] = m
    return m


def finished(p):
    """Which of a set's puzzles are finished, without making any (Puzzles.finished)."""
    out = {"meowdoku": meowdoku.done(as_dict(p.get("meowdoku"))), "sudoku": False, "words": False, "cross": False, "maze": False, "scramble": False}
    s = as_dict(p.get("sudoku"))
    if s.get("fill") and s.get("fill") == s.get("answer"):
        out["sudoku"] = True
    w = as_dict(p.get("words"))
    if isinstance(w.get("found"), str):
        out["words"] = len(re.findall(r"\d+", w["found"])) >= num(w.get("of"), WORDS_COUNT)
    m = as_dict(p.get("maze"))
    if num(m.get("cols")) and m.get("at") == m["cols"] * num(m.get("rows")):
        out["maze"] = True
    c = as_dict(p.get("cross"))
    if isinstance(c.get("fill"), str) and re.search(r"[A-Z]", c["fill"]):
        try:
            cw, fill = set_cross(p)
            out["cross"] = cross_check(cw, fill)[2]
        except (KeyError, TypeError, ValueError):
            pass
    if isinstance(p.get("scramble"), dict):
        out["scramble"] = scramble_done(p["scramble"])
    return out


# ---------------------------------------------------------------- the board's sets (gzreader_gameboard.lua)
def make_set(src, title, entries, now=None):
    """A new set of puzzles (Board.makeSet): its words shuffled by its seed, the ones with a clue first."""
    now = int(now if now is not None else time.time())
    seed = "%s:%s:%s" % (src.get("kind"), src.get("id") if src.get("id") is not None else "", now)
    items = [{"word": e.get("word"), "clue": e.get("clue")} for e in entries or [] if isinstance(e, dict)]
    Rng("set:" + seed).shuffle(items)
    clued = [e for e in items if e.get("clue")] + [e for e in items if not e.get("clue")]
    for e in clued:
        if not e.get("clue"):
            e.pop("clue", None)
    s = {"fixed": True, "day": seed, "kinds": list(SET_KINDS), "title": title, "src": {k: v for k, v in src.items() if v is not None},
         "made": now, "entries": clued}
    if src.get("kind") == "flashcards":
        s["own"] = True
    return s


def themes():
    return data()["themes"]


def theme(theme_id):
    return next((t for t in themes() if t["id"] == theme_id), None)


def entries_of(t):
    out, has = [], set()
    for pair in t.get("words") or []:
        if pair[0] not in has:
            has.add(pair[0])
            out.append({"word": pair[0], "clue": pair[1]})
    return out


def season_now(now=None):
    month = time.localtime(now if now is not None else time.time()).tm_mon
    return next((t for t in themes() if t.get("season") and month in (t.get("months") or [])), None)


def theme_set(choice, now=None):
    """A set for a theme chosen on the hub: "season" (this season's), "mix" (a bit of everything), or a category's or
    season's id. None when it isn't one."""
    now = int(now if now is not None else time.time())
    if choice == "season":
        t = season_now(now)
        return make_set({"kind": "season", "id": t["id"]}, t["title"], entries_of(t), now) if t else None
    if choice == "mix":
        R = Rng("mix:%d" % now)
        entries = []
        for t in themes():
            if not t.get("season"):
                entries += R.shuffle(entries_of(t))[:MIX_EACH]
        return make_set({"kind": "mix"}, "A bit of everything", entries, now)
    t = theme(choice)
    if not t:
        return None
    return make_set({"kind": "season" if t.get("season") else "category", "id": t["id"]}, t["title"], entries_of(t), now)


def again_set(old, now=None):
    """The same theme, a new puzzle (Board.againSet): "A bit of everything" chosen again; any other (a season, a
    category, a book, the paper, flashcards, the dictionary, the AI's) its words shuffled again."""
    src = as_dict(old.get("src"))
    if src.get("kind") == "mix":
        return theme_set("mix", now)
    return make_set(src, old.get("title") or "Puzzles", as_list(old.get("entries")), now)


def board(games):
    """Board.store: the record's tables."""
    for k in ("history", "books"):
        games[k] = as_list(games.get(k))
    for k in ("stats", "unlocked", "play"):
        games[k] = as_dict(games.get(k))
    return games


def playing(games, kind):
    """The set a game is on (Board.playing), or None. (A set with no words, a maze's or a sudoku's: its empty list
    comes back from the record as an empty table.)"""
    s = as_dict(games.get("play")).get(kind)
    if not (isinstance(s, dict) and s.get("fixed") and isinstance(s.get("entries"), (list, dict))):
        return None
    if isinstance(s["entries"], dict):
        if s["entries"]:
            return None
        s["entries"] = []
    return s


def progress(games, kind):
    """("none" | "chosen" | "started" | "done", the set) (Board.progress)."""
    s = playing(games, kind)
    if not s:
        return "none", None
    if finished(s).get(kind):
        return "done", s
    if as_dict(s.get("began")).get(kind):
        return "started", s
    return "chosen", s


def start(games, kind, s):
    """Play a game on a set (Board.start). (Its level: the one chosen on the page, written in the set. A Kindle's own
    choice of level stays on the Kindle: it isn't in the record it shares.)"""
    board(games)
    if kind == "meowdoku":
        old = as_dict(games["play"].get(kind))
        m = as_dict(old.get(kind))
        won = meowdoku.done(m)
        s["stage"] = old.get("stage", 1) + int(won)
        s["bank"] = m["score"] if won else old.get("bank", 0)
        s["kinds"] = [kind]
    games["play"][kind] = s
    return s


def day_of(t):
    return time.strftime("%Y-%m-%d", time.localtime(t))


def record(games, kind, title=None, src=None, began=None, helped=False, set_=None, now=None):
    """A puzzle finished, into the history and the totals (Board.record). Achievements are worked out by the Kindle
    when it takes the record."""
    now = int(now if now is not None else time.time())
    board(games)
    s = games["stats"]
    s["counts"] = as_dict(s.get("counts"))
    s["days"] = as_dict(s.get("days"))
    for k in ("books", "seasons", "categories"):
        s[k] = as_dict(s.get(k))
    today = day_of(now)
    s["total"] = num(s.get("total")) + 1
    s["counts"][kind] = num(s["counts"].get(kind)) + 1
    s["days"][today] = num(s["days"].get(today)) + 1
    if len(s["days"]) > DAYS_MAX:
        for day in sorted(s["days"])[:len(s["days"]) - DAYS_MAX]:
            del s["days"][day]
    src = src if src is not None else as_dict(as_dict(set_).get("src")) or None
    if src and src.get("kind") == "paper" and kind in WORD_GAMES:
        day = str(src.get("id"))
        if not isinstance(s.get("paper_day"), dict) or s["paper_day"].get("day") != day:
            s["paper_day"] = {"day": day}
        s["paper_day"][kind] = True
        pd = s["paper_day"]
        if pd.get("cross") and pd.get("words") and pd.get("scramble") and not pd.get("counted"):
            pd["counted"] = True
            s["paper"] = num(s.get("paper")) + 1
    if src and src.get("kind") == "book" and src.get("id"):
        s["books"][str(src["id"])] = True
    if src and src.get("kind") == "books":
        for k in as_list(src.get("ids")):
            s["books"][str(k)] = True
    if src and src.get("kind") == "season" and src.get("id"):
        s["seasons"][str(src["id"])] = True
    if src and src.get("kind") == "category" and src.get("id"):
        s["categories"][str(src["id"])] = True
    if src and src.get("kind") == "ai":
        s["ai"] = num(s.get("ai")) + 1
    if kind == "cross" and not helped:
        s["unaided"] = num(s.get("unaided")) + 1
    took = now - began if isinstance(began, (int, float)) and not isinstance(began, bool) else None
    if took is not None and 0 <= took <= QUICK:
        s["quick"] = num(s.get("quick")) + 1
    hour = time.localtime(now).tm_hour
    if hour < 5:
        s["night"] = num(s.get("night")) + 1
    elif hour < 7:
        s["early"] = num(s.get("early")) + 1
    entry = {"t": now, "k": kind, "src": src.get("kind") if src else "paper"}
    if title:
        entry["s"] = title
    if took is not None:
        entry["d"] = int(took)
    if helped:
        entry["h"] = True
    games["history"].insert(0, entry)
    del games["history"][HISTORY_MAX:]


def set_done(games, p, kind, now=None):
    """A set's puzzle just finished: recorded once (Board.solved)."""
    rec = as_dict(p.get("recorded"))
    if rec.get(kind):
        return False
    rec[kind] = True
    p["recorded"] = rec
    record(games, kind, p.get("title"), began=as_dict(p.get("began")).get(kind), helped=as_dict(p.get("helped")).get(kind) is True,
           set_=p, now=now)
    p["began"] = as_dict(p.get("began")) or {kind: int(now or time.time())}
    return True


def began(p, kind, now=None):
    b = as_dict(p.get("began"))
    if not b.get(kind):
        b[kind] = int(now if now is not None else time.time())
    p["began"] = b


def helped(p, kind):
    h = as_dict(p.get("helped"))
    h[kind] = True
    p["helped"] = h


# ---------------------------------------------------------------- what the page sees and does
THEME_WHAT = "Choose a theme"
WHY = {
    "theme": "Choose one of the themes.", "cell": "That square isn't in the puzzle.", "letter": "One letter, A to Z.",
    "number": "A number from 1 to 9.", "given": "That number is printed: it stays.", "line": "That isn't one of the hidden words.",
    "side": "There's a wall that way.", "none": "Start a game first: choose a theme.", "done": "This one's finished. Start a new one.",
}


def theme_choices():
    """The themes the hub offers: this season, a bit of everything, each category and each season."""
    out = [{"id": "season", "title": "This season"}, {"id": "mix", "title": "A bit of everything"}]
    out += [{"id": t["id"], "title": t["title"], "season": bool(t.get("season"))} for t in themes()]
    return out


def new_game(games, kind, choice, level=None, now=None):
    """A new game of `kind` on a theme chosen here ("again": the one it's on, anew). (result, changed)."""
    board(games)
    old = playing(games, kind)
    if old and isinstance(old.get("made"), int) and now <= old["made"]:
        now = old["made"] + 1  # (a set's seed is the moment it's made: another the same second would be the same puzzle)
    if kind in WORD_GAMES:
        s = again_set(old, now) if choice == "again" and old else theme_set(choice, now)
        if not s:
            return {"error": "theme"}, False
    else:
        s = make_set({"kind": kind}, "Maze" if kind == "maze" else "Sudoku", [], now)
    if level in ("easy", "hard"):
        s["level"] = level
    start(games, kind, s)
    # (the puzzle made now and kept in the set: a Kindle plays the same one without making it again, which takes an
    # old Kindle a while for a sudoku; and the maze's size, so a Kindle plays it at that size)
    {"cross": set_cross, "words": set_words, "scramble": set_scramble, "maze": set_maze, "meowdoku": set_meowdoku, "sudoku": set_sudoku}[kind](s)
    return {}, True


class SetGame:
    """What the five set games share: a set kept in games.play[kind]."""
    KIND = TITLE = WHAT = ""
    THEMED = False

    @classmethod
    def standing(cls, games):
        how, s = progress(games, cls.KIND)
        return how, (s.get("title") if s and cls.THEMED else None)

    @classmethod
    def view(cls, games, lists=None):
        how, s = progress(games, cls.KIND)
        out = {"how": how, "themed": cls.THEMED, "levels": cls.KIND in data()["levels"]}
        if cls.THEMED:
            out["themes"] = theme_choices()
        if not s:
            return dict(out, game=None)
        out["theme"] = s.get("title") if cls.THEMED else None
        out["set_level"] = s.get("level") or "normal"
        return dict(out, game=cls.game_view(s))

    @classmethod
    def act(cls, name, games, data_, lists=None, now=None):
        now = int(now if now is not None else time.time())
        if name == "new":
            return new_game(games, cls.KIND, data_.get("theme"), data_.get("level"), now)
        s = playing(games, cls.KIND)
        if not s:
            return {"error": "none"}, False
        if name == "clear":
            cls.clear(s)
            return {}, True
        result, changed = cls.move(name, s, data_, now)
        if changed and not result.get("error"):
            began(s, cls.KIND, now)
            if finished(s).get(cls.KIND):
                result["done"] = True
                set_done(games, s, cls.KIND, now)
        return result, changed


class Crossword(SetGame):
    KIND, TITLE, THEMED = "cross", "Crossword", True
    WHAT = "Fill in the squares from the clues."

    @staticmethod
    def game_view(s):
        cw, fill = set_cross(s)
        cells = cross_cells(cw)
        clue_list = {"a": [], "d": []}
        for i, w in enumerate(cw["words"], 1):
            sq = [(w["y"] + (k if w["d"] == "d" else 0) - 1) * cw["cols"] + w["x"] + (k if w["d"] == "a" else 0) for k in range(len(w["word"]))]
            clue_list[w["d"]].append({"i": i, "n": w["n"], "clue": w["clue"], "len": len(w["word"]), "cells": sq})
        _wrong, left, done = cross_check(cw, fill)
        return {"cols": cw["cols"], "rows": cw["rows"], "fill": fill, "squares": sorted(cells),
                "numbers": {str(k): c["n"] for k, c in cells.items() if c.get("n")}, "across": clue_list["a"], "down": clue_list["d"],
                "left": left, "done": done, "answer": "".join(cells[k]["letter"] if k in cells else "." for k in range(1, cw["cols"] * cw["rows"] + 1)) if done else None}

    @staticmethod
    def clear(s):
        cw, _fill = set_cross(s)
        s["cross"]["fill"] = cross_first(cw) if s["cross"].get("first") else "." * (cw["cols"] * cw["rows"])

    @staticmethod
    def move(name, s, d, now):
        cw, fill = set_cross(s)
        if name == "check":
            helped(s, "cross")
            wrong, left, done = cross_check(cw, fill)
            return {"wrong": wrong, "left": left}, True
        if name != "set":
            return {"error": "not_found"}, False
        cells = cross_cells(cw)
        cell = d.get("cell")
        if not isinstance(cell, int) or isinstance(cell, bool) or cell not in cells:
            return {"error": "cell"}, False
        letter = d.get("letter") if isinstance(d.get("letter"), str) else ""
        letter = letter.upper()
        if letter and not re.fullmatch(r"[A-Z]", letter):
            return {"error": "letter"}, False
        ch = letter or "."
        if fill[cell - 1] == ch:
            return {}, False
        s["cross"]["fill"] = fill[:cell - 1] + ch + fill[cell:]
        return {}, True


class WordSearch(SetGame):
    KIND, TITLE, THEMED = "words", "Word search", True
    WHAT = "Find the hidden words: across, down and on the slant."

    @staticmethod
    def game_view(s):
        ws, found = set_words(s)
        words = []
        for i, w in enumerate(ws["words"], 1):
            one = {"word": w["word"], "found": i in found}
            if i in found:
                one["from"], one["to"] = [w["x"], w["y"]], [w["x"] + w["dx"] * (len(w["word"]) - 1), w["y"] + w["dy"] * (len(w["word"]) - 1)]
            words.append(one)
        return {"size": ws["size"], "grid": ws["grid"], "words": words, "done": len(found) >= len(ws["words"])}

    @staticmethod
    def clear(s):
        s["words"]["found"] = ""

    @staticmethod
    def move(name, s, d, now):
        if name != "find":
            return {"error": "not_found"}, False
        ws, found = set_words(s)
        pts = [d.get(k) for k in ("x1", "y1", "x2", "y2")]
        if not all(isinstance(v, int) and not isinstance(v, bool) for v in pts):
            return {"error": "line"}, False
        n = word_at(ws, *pts)
        if not n:
            return {"error": "line"}, False
        if n in found:
            return {"word": ws["words"][n - 1]["word"], "again": True}, False
        found.add(n)
        s["words"]["found"] = ",".join(str(i) for i in sorted(found))
        s["words"]["of"] = len(ws["words"])
        return {"word": ws["words"][n - 1]["word"]}, True


class Scramble(SetGame):
    KIND, TITLE, THEMED = "scramble", "Scramble", True
    WHAT = "Put each word's letters back in order."

    @staticmethod
    def game_view(s):
        sc = set_scramble(s)
        return {"at": sc["at"], "first": sc.get("first") is True, "done": scramble_done(sc),
                "words": [{"cur": e["cur"], "len": len(e["w"]), "clue": e.get("c"), "done": e["cur"] == e["w"]} for e in sc["words"]]}

    @staticmethod
    def clear(s):
        sc = set_scramble(s)
        for e in sc["words"]:
            e["cur"] = jumble(e["w"], s.get("day"), sc.get("first"))
        sc["at"] = 1

    @staticmethod
    def move(name, s, d, now):
        sc = set_scramble(s)
        if name == "go":
            n = d.get("n")
            if not isinstance(n, int) or isinstance(n, bool) or not 1 <= n <= len(sc["words"]) or n == sc["at"]:
                return {}, False
            sc["at"] = n
            return {}, True
        if name == "hint":
            e = sc["words"][sc["at"] - 1]
            if e["cur"] == e["w"]:
                return {}, False
            for i in range(len(e["w"])):
                if e["cur"][i] != e["w"][i]:
                    j = e["cur"].find(e["w"][i], i + 1)
                    if j >= 0:
                        helped(s, "scramble")
                        return Scramble.swap(sc, i + 1, j + 1)
            return {}, False
        if name != "swap":
            return {"error": "not_found"}, False
        a, b = d.get("a"), d.get("b")
        if not all(isinstance(v, int) and not isinstance(v, bool) for v in (a, b)):
            return {"error": "not_found"}, False
        return Scramble.swap(sc, a, b)

    @staticmethod
    def swap(sc, a, b):
        e = sc["words"][sc["at"] - 1]
        if e["cur"] == e["w"] or a == b or a < 1 or b < 1 or a > len(e["cur"]) or b > len(e["cur"]):
            return {}, False
        t = list(e["cur"])
        t[a - 1], t[b - 1] = t[b - 1], t[a - 1]
        e["cur"] = "".join(t)
        spelled = e["cur"] == e["w"]
        if spelled:
            n = len(sc["words"])
            for k in range(1, n + 1):
                i = (sc["at"] + k - 1) % n + 1
                if sc["words"][i - 1]["cur"] != sc["words"][i - 1]["w"]:
                    sc["at"] = i
                    break
        return {"spelled": spelled}, True


class Maze(SetGame):
    KIND, TITLE = "maze", "Maze"
    WHAT = "Find your way from the top left to the bottom right."

    @staticmethod
    def game_view(s):
        mz, at, seen = set_maze(s)
        return {"cols": mz["cols"], "rows": mz["rows"], "cells": mz["cells"], "at": at, "seen": sorted(seen),
                "done": at == mz["cols"] * mz["rows"]}

    @staticmethod
    def clear(s):
        s.pop("maze", None)

    @staticmethod
    def move(name, s, d, now):
        mz, at, seen = set_maze(s)
        last = mz["cols"] * mz["rows"]
        if at == last:
            return {"error": "done"}, False
        if name == "walk":
            if d.get("side") not in SIDES:
                return {"error": "side"}, False
            path = maze_walk(mz, at, d["side"])
        elif name == "trace":
            cells = d.get("cells")
            path = maze_trace(mz, at, cells[:400] if isinstance(cells, list) else [])
        else:
            return {"error": "not_found"}, False
        if not path:
            return {"error": "side"} if name == "walk" else {}, False
        seen.update(path)
        s["maze"].update(at=path[-1], seen=",".join(str(i) for i in sorted(seen)))
        return {"path": path}, True


class Sudoku(SetGame):
    KIND, TITLE = "sudoku", "Sudoku"
    WHAT = "Fill every row, column and box with 1 to 9."

    @staticmethod
    def game_view(s):
        su = set_sudoku(s)
        return {"given": su["given"], "fill": su["fill"], "done": su["fill"] == su["answer"]}

    @staticmethod
    def clear(s):
        su = set_sudoku(s)
        su["fill"] = su["given"]

    @staticmethod
    def move(name, s, d, now):
        su = set_sudoku(s)
        if name == "check":
            helped(s, "sudoku")
            return {"wrong": [i + 1 for i in range(81) if su["fill"][i] != "0" and su["fill"][i] != su["answer"][i]]}, True
        if name != "set":
            return {"error": "not_found"}, False
        i, v = d.get("i"), d.get("v")
        if not (isinstance(i, int) and not isinstance(i, bool) and 1 <= i <= 81):
            return {"error": "cell"}, False
        if not (isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= 9):
            return {"error": "number"}, False
        if su["given"][i - 1] != "0":
            return {"error": "given"}, False
        if su["fill"][i - 1] == str(v):
            return {}, False
        su["fill"] = su["fill"][:i - 1] + str(v) + su["fill"][i:]
        return {}, True


class Meowdoku(SetGame):
    KIND, TITLE = "meowdoku", "Meowdoku"
    WHAT = "Find one cat in each region, row and column. No touching, even diagonally."

    @staticmethod
    def game_view(s):
        m = set_meowdoku(s)
        return dict({k: m[k] for k in ("n", "regions", "fill", "auto", "stage", "score", "lives")}, palette=data()["cat_palette"], done=meowdoku.done(m))

    @staticmethod
    def clear(s):
        m = set_meowdoku(s)
        if not meowdoku.done(m):
            meowdoku.reset(m)

    @classmethod
    def move(cls, name, s, d, now):
        m = set_meowdoku(s)
        before = m["lives"]
        i = meowdoku.move(m, name, d.get("i"))
        if i is None:
            return {"error": "cell"}, False
        if name == "hint":
            helped(s, cls.KIND)
        return {"i": i, "miss": m["lives"] < before}, True


GAMES = {c.KIND: c for c in (Crossword, WordSearch, Scramble, Maze, Sudoku, Meowdoku)}
