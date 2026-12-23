"""The game board's tile and picture games on the hub's Play tab: Mahjong, Pattern Tiles and Triangles, kept where the
Kindle keeps them (store.games.mahjong, .pattern and .triangles, in the person's game board record: gzhub/solo.py), so
a game begun on a Kindle goes on here and the other way round.

Ported from gzreader_mahjong.lua, gzreader_patterntiles.lua and gzreader_triangles.lua; their layouts and pictures come
from the plugin itself (play_data.json, made by tools/gzreader/make_hub_play_data.py). A game dealt here is dealt with
the hub's own chance (a Kindle deals with its own too); every Mahjong deal can be cleared, and a Pattern Tiles tray
always can, as on a Kindle. A finished game goes into the board's history and totals as on a Kindle
(gzhub/puzzles.py's record); its trophies are won by the Kindle when it takes the record.
"""
import random
import time

from .puzzles import Rng, record
from .solo import as_dict, data, num


def _rand(seed=None):
    r = random.Random(seed)
    return lambda n: r.randint(1, n)


def _stats(games):
    games["stats"] = as_dict(games.get("stats"))
    return games["stats"]


# ---------------------------------------------------------------- Mahjong (gzreader_mahjong.lua)
CLASSES = [{"s": s, "n": n} for s in ("dots", "bamboo", "chars") for n in range(1, 10)]
CLASSES += [{"s": "wind", "n": n} for n in range(1, 5)] + [{"s": "dragon", "n": n} for n in range(1, 4)]
CLASSES += [{"s": "flower"}, {"s": "season"}]
LAYOUT_NAMES = {"pyramid": "Pyramid", "towers": "Towers"}


def layouts():
    return data()["mahjong_layouts"]


def layout(layout_id):
    return next((l for l in layouts() if l["id"] == layout_id), layouts()[0])


def places(lay):
    out = []
    for z, rows in enumerate(lay["layers"]):
        for y, row in enumerate(rows):
            for x, ch in enumerate(row):
                if ch == "#":
                    out.append({"x": x, "y": y, "z": z})
    return out


def match(a, b):
    if a.get("s") != b.get("s"):
        return False
    if a.get("s") in ("flower", "season"):
        return True
    return a.get("n") == b.get("n")


def occupied(tiles):
    return {(t["x"], t["y"], t["z"]): i for i, t in enumerate(tiles, 1) if not t.get("gone")}


def free(tiles, i, at=None):
    t = tiles[i - 1] if 1 <= i <= len(tiles) else None
    if not t or t.get("gone"):
        return False
    at = at if at is not None else occupied(tiles)
    if (t["x"], t["y"], t["z"] + 1) in at:
        return False
    return (t["x"] - 1, t["y"], t["z"]) not in at or (t["x"] + 1, t["y"], t["z"]) not in at


def free_tiles(tiles):
    at = occupied(tiles)
    return [i for i, t in enumerate(tiles, 1) if not t.get("gone") and free(tiles, i, at)]


def pairs_now(tiles):
    fr, out = free_tiles(tiles), []
    for i in range(len(fr)):
        for j in range(i + 1, len(fr)):
            if match(tiles[fr[i] - 1], tiles[fr[j] - 1]):
                out.append([fr[i], fr[j]])
    return out


def _shuffle(items, rand):
    for i in range(len(items), 1, -1):
        j = rand(i)
        items[i - 1], items[j - 1] = items[j - 1], items[i - 1]
    return items


def order(pls, rand):
    """A way to take places off two by two as play allows: [[a, b]] (from 1), or None when it got stuck."""
    tiles = [dict(p) for p in pls]
    out, left = [], len(tiles)
    while left > 0:
        fr = free_tiles(tiles)
        if len(fr) < 2:
            return None
        _shuffle(fr, rand)
        a, b = fr[0], fr[1]
        tiles[a - 1]["gone"] = tiles[b - 1]["gone"] = True
        out.append([a, b])
        left -= 2
    return out


def clearable(tiles, rand):
    pls = [{"x": t["x"], "y": t["y"], "z": t["z"]} for t in tiles if not t.get("gone")]
    if not pls:
        return True
    return any(order(pls, rand) for _try in range(6))


def planned(tiles, plan):
    if not isinstance(plan, list):
        return None
    first = None
    for p in plan:
        if not (isinstance(p, list) and len(p) == 2 and all(isinstance(i, int) and 1 <= i <= len(tiles) for i in p)):
            return None
        ta, tb = tiles[p[0] - 1], tiles[p[1] - 1]
        if bool(ta.get("gone")) != bool(tb.get("gone")):
            return None
        if not ta.get("gone") and not first:
            first = p
    if first and free(tiles, first[0]) and free(tiles, first[1]) and match(tiles[first[0] - 1], tiles[first[1] - 1]):
        return first
    return None


def hint(tiles, rand, plan=None):
    p = planned(tiles, plan)
    if p:
        return p
    lst = pairs_now(tiles)
    if not lst:
        return None
    lst.sort(key=lambda q: (-(tiles[q[0] - 1]["z"] + tiles[q[1] - 1]["z"]), q[0], q[1]))
    for q in lst[:8]:
        tiles[q[0] - 1]["gone"] = tiles[q[1] - 1]["gone"] = True
        ok = clearable(tiles, rand)
        tiles[q[0] - 1].pop("gone")
        tiles[q[1] - 1].pop("gone")
        if ok:
            return q
    return lst[0]


def left(tiles):
    return sum(1 for t in tiles if not t.get("gone"))


def faces(n_pairs, rand):
    classes = _shuffle([dict(c) for c in CLASSES], rand)
    out, k = [], 0
    while len(out) < n_pairs:
        k += 1
        c = classes[(k - 1) % len(classes)]
        for half in (1, 2):
            if len(out) < n_pairs:
                if c["s"] in ("flower", "season"):
                    out.append([{"s": c["s"], "n": half * 2 - 1}, {"s": c["s"], "n": half * 2}])
                else:
                    out.append([{"s": c["s"], "n": c["n"]}, {"s": c["s"], "n": c["n"]}])
    return _shuffle(out, rand)


def new_mahjong(layout_id, rand):
    lay = layout(layout_id)
    pls = places(lay)
    plan = None
    for _try in range(60):
        plan = order(pls, rand)
        if plan:
            break
    tiles = [dict(p) for p in pls]
    f = faces(len(plan), rand)
    for k, pr in enumerate(plan):
        for side in (0, 1):
            t = tiles[pr[side] - 1]
            t["s"] = f[k][side]["s"]
            if f[k][side].get("n") is not None:
                t["n"] = f[k][side]["n"]
    return {"layout": lay["id"], "tiles": tiles, "moves": [], "hints": 0, "shuffles": 0, "undos": 0, "plan": plan}


def mahjong_shuffle(g, rand):
    idx = [i for i, t in enumerate(g["tiles"], 1) if not t.get("gone")]
    if len(idx) < 2:
        return False
    pls = [{"x": g["tiles"][i - 1]["x"], "y": g["tiles"][i - 1]["y"], "z": g["tiles"][i - 1]["z"]} for i in idx]
    plan = None
    for _try in range(60):
        plan = order(pls, rand)
        if plan:
            break
    if not plan:
        return False
    by, prs = {}, []
    for i in idx:
        t = g["tiles"][i - 1]
        c = t["s"] if t["s"] in ("flower", "season") else "%s%s" % (t["s"], t.get("n"))
        by.setdefault(c, []).append({"s": t["s"], "n": t.get("n")})
        if len(by[c]) == 2:
            prs.append(by.pop(c))
    _shuffle(prs, rand)
    g["plan"] = []
    for k, pr in enumerate(plan):
        g["plan"].append([idx[pr[0] - 1], idx[pr[1] - 1]])
        for side in (0, 1):
            t = g["tiles"][idx[pr[side] - 1] - 1]
            f = prs[k][side] if k < len(prs) else None
            if f:
                t["s"] = f["s"]
                if f.get("n") is None:
                    t.pop("n", None)
                else:
                    t["n"] = f["n"]
    g["shuffles"] = num(g.get("shuffles")) + 1
    return True


def empty_list(k, name):
    """A list the record gave back as an empty table (an empty Lua table has no shape) made a list again."""
    if isinstance(k, dict) and k.get(name) == {}:
        k[name] = []


def mahjong_valid(g):
    empty_list(g, "moves")
    if not isinstance(g, dict) or not isinstance(g.get("tiles"), list) or len(g["tiles"]) < 2 or not isinstance(g.get("moves"), list):
        return False
    return all(isinstance(t, dict) and all(isinstance(t.get(k), int) and not isinstance(t.get(k), bool) for k in ("x", "y", "z"))
               and isinstance(t.get("s"), str) for t in g["tiles"])


class Mahjong:
    KIND, TITLE = "mahjong", "Mahjong"
    WHAT = "Take the tiles off in matching pairs. Only a free tile comes off: nothing on it, and its left or right side open."

    @staticmethod
    def kept(games):
        return as_dict(games.get("mahjong"))

    @staticmethod
    def standing(games):
        g = Mahjong.kept(games).get("game")
        if not mahjong_valid(g):
            return "none", None
        if g.get("over"):
            return "done", None
        return ("started" if g["moves"] else "none"), None

    @staticmethod
    def deal(games, layout_id=None, rand=None):
        m = Mahjong.kept(games)
        games["mahjong"] = m
        if layout_id not in [l["id"] for l in layouts()]:
            last = as_dict(m.get("game")).get("layout")
            layout_id = layouts()[0]["id"]
            for i, l in enumerate(layouts()):
                if l["id"] == last:
                    layout_id = layouts()[(i + 1) % len(layouts())]["id"]
        m["played"] = num(m.get("played")) + 1
        m["game"] = new_mahjong(layout_id, rand or _rand())
        m.pop("recorded", None)
        return m

    @staticmethod
    def view(games, lists=None):
        m = Mahjong.kept(games)
        out = {"played": num(m.get("played")), "wins": num(m.get("wins")), "clean": num(m.get("clean")),
               "layouts": [{"id": l["id"], "title": LAYOUT_NAMES.get(l["id"], l["id"].title())} for l in layouts()]}
        g = m.get("game")
        if not mahjong_valid(g):
            return dict(out, game=None)
        tiles = g["tiles"]
        at = occupied(tiles)
        shown = [{"x": t["x"], "y": t["y"], "z": t["z"], "s": t["s"], "n": t.get("n"), "gone": t.get("gone") is True,
                  "free": free(tiles, i, at)} for i, t in enumerate(tiles, 1)]
        lay = layout(g.get("layout"))
        cols = max(len(r) for r in lay["layers"][0])
        return dict(out, game={"layout": lay["id"], "name": LAYOUT_NAMES.get(lay["id"], lay["id"]), "cols": cols, "rows": len(lay["layers"][0]),
                               "tiles": shown, "left": left(tiles), "moves": len(g["moves"]), "over": g.get("over") is True,
                               "stuck": not g.get("over") and left(tiles) > 0 and not pairs_now(tiles),
                               "pairs": len(pairs_now(tiles)), "hints": num(g.get("hints")), "shuffles": num(g.get("shuffles"))})

    @staticmethod
    def act(name, games, d, lists=None, now=None, rand=None):
        now = int(now if now is not None else time.time())
        m = Mahjong.kept(games)
        if name == "new":
            Mahjong.deal(games, d.get("layout"), rand)
            return {}, True
        g = m.get("game")
        if not mahjong_valid(g):
            Mahjong.deal(games, None, rand)
            g = games["mahjong"]["game"]
        if name == "hint":
            p = hint(g["tiles"], rand or _rand(), g.get("plan"))
            if not p:
                return {"stuck": True}, False
            g["hints"] = num(g.get("hints")) + 1
            return {"pair": p}, True
        if name == "shuffle":
            if g.get("over") or not mahjong_shuffle(g, rand or _rand()):
                return {"error": "over"}, False
            return {}, True
        if name == "undo":
            if not g["moves"]:
                return {"error": "none"}, False
            a, b = g["moves"].pop()
            for i in (a, b):
                g["tiles"][i - 1].pop("gone", None)
            g.pop("over", None)
            g["undos"] = num(g.get("undos")) + 1
            return {}, True
        if name != "take":
            return {"error": "not_found"}, False
        if g.get("over"):
            return {"error": "over"}, False
        a, b = d.get("a"), d.get("b")
        if not all(isinstance(v, int) and not isinstance(v, bool) for v in (a, b)):
            return {"error": "gone"}, False
        tiles = g["tiles"]
        ta = tiles[a - 1] if 1 <= a <= len(tiles) else None
        tb = tiles[b - 1] if 1 <= b <= len(tiles) else None
        if not ta or not tb or ta.get("gone") or tb.get("gone"):
            return {"error": "gone"}, False
        if a == b:
            return {"error": "same"}, False
        at = occupied(tiles)
        if not free(tiles, a, at) or not free(tiles, b, at):
            return {"error": "blocked"}, False
        if not match(ta, tb):
            return {"error": "different"}, False
        if not num(g.get("began")):
            g["began"] = now
        ta["gone"] = tb["gone"] = True
        g["moves"].append([a, b])
        out = {}
        if left(tiles) == 0:
            g["over"] = out["over"] = True
            if not m.get("recorded"):
                m["recorded"] = True
                m["wins"] = num(m.get("wins")) + 1
                clean = not num(g.get("hints")) and not num(g.get("shuffles")) and not num(g.get("undos"))
                if clean:
                    m["clean"] = num(m.get("clean")) + 1
                m["layouts"] = as_dict(m.get("layouts"))
                m["layouts"][g["layout"]] = True
                stats = _stats(games)
                if clean:
                    stats["mahjong_clean"] = num(stats.get("mahjong_clean")) + 1
                stats["mahjong_layouts"] = len(m["layouts"])
                record(games, "mahjong", LAYOUT_NAMES.get(g["layout"], "Pyramid"), began=g.get("began"), helped=not clean, now=now)
        return out, True


# ---------------------------------------------------------------- Pattern Tiles (gzreader_patterntiles.lua)
P_COLS, P_ROWS, P_LAYERS, P_KINDS = 5, 6, 3, (6, 5, 5)


def pattern_make(R, cols=P_COLS, rows=P_ROWS):
    count = cols * rows
    layers = []
    for layer in range(P_LAYERS):
        lst = []
        for _i in range(count // 2):
            ch = chr(96 + R.pick(P_KINDS[layer]))
            lst += [ch, ch]
        layers.append(R.shuffle(lst))
    cells = [layers[0][i] + layers[1][i] + layers[2][i] for i in range(count)]
    return {"cols": cols, "rows": rows, "cells": cells, "at": 0, "run": 0, "best": 0, "breaks": 0, "moves": 0}


def pattern_valid(k):
    if not (isinstance(k, dict) and isinstance(k.get("cells"), list) and isinstance(k.get("cols"), int) and isinstance(k.get("rows"), int)
            and len(k["cells"]) == k["cols"] * k["rows"]):
        return False
    if not all(isinstance(c, str) and len(c) == P_LAYERS for c in k["cells"]):
        return False
    return isinstance(k.get("run"), (int, float)) and isinstance(k.get("best"), (int, float))


def bare(cell):
    return cell == "-" * P_LAYERS


def shared(a, b):
    return [layer for layer in range(1, P_LAYERS + 1) if a[layer - 1] != "-" and a[layer - 1] == b[layer - 1]]


def pattern_left(k):
    return sum(1 for c in k["cells"] for ch in c if ch != "-")


def _strip(cell, layers):
    for layer in layers:
        cell = cell[:layer - 1] + "-" + cell[layer:]
    return cell


def pattern_choose(k, i):
    if k.get("over"):
        return None, "over"
    cell = k["cells"][i - 1] if isinstance(i, int) and not isinstance(i, bool) and 1 <= i <= len(k["cells"]) else None
    if not cell or bare(cell):
        return None, "bare"
    at = int(num(k.get("at")))
    if at == i:
        return None, "same"
    frm = k["cells"][at - 1] if at > 0 else None
    if not frm or bare(frm):
        k["at"] = i
        return {"chose": True, "free": frm is not None}, None
    sh = shared(frm, cell)
    k["moves"] = num(k.get("moves")) + 1
    if not sh:
        k["run"] = 0
        k["breaks"] = num(k.get("breaks")) + 1
        k["at"] = i
        return {"chose": True, "broke": True}, None
    k["cells"][at - 1] = _strip(frm, sh)
    k["cells"][i - 1] = _strip(cell, sh)
    k["run"] = num(k.get("run")) + 1
    if k["run"] > num(k.get("best")):
        k["best"] = k["run"]
    k["at"] = i
    out = {"chose": True, "matched": len(sh)}
    if pattern_left(k) == 0:
        k["over"], k["at"] = True, 0
        out["won"] = True
    return out, None


def pattern_hint(k):
    at = int(num(k.get("at")))
    frm = k["cells"][at - 1] if at > 0 else None
    if not frm or bare(frm):
        return None
    for i, c in enumerate(k["cells"], 1):
        if i != at and shared(frm, c):
            return i
    return None


def pattern_result(k):
    return "unbroken" if not num(k.get("breaks")) else "a run of %d" % num(k.get("best"))


class PatternTiles:
    KIND, TITLE = "pattern", "Pattern Tiles"
    WHAT = "Match tiles that share a ground, a frame or a heart. Clear the tray in the longest run you can."

    @staticmethod
    def kept(games):
        return as_dict(games.get("pattern"))

    @staticmethod
    def standing(games):
        k = PatternTiles.kept(games).get("game")
        if not pattern_valid(k):
            return "none", None
        if k.get("over"):
            return "done", None
        return ("started" if num(k.get("moves")) > 0 else "none"), None

    @staticmethod
    def deal(games, now=None):
        m = PatternTiles.kept(games)
        games["pattern"] = m
        m["played"] = num(m.get("played")) + 1
        m["wins"] = num(m.get("wins"))
        m["game"] = pattern_make(Rng("pattern:%d:%d:%d" % (int(now or time.time()), m["played"], random.getrandbits(30))))
        m.pop("recorded", None)
        return m

    @staticmethod
    def view(games, lists=None):
        m = PatternTiles.kept(games)
        out = {"played": num(m.get("played")), "wins": num(m.get("wins"))}
        k = m.get("game")
        if not pattern_valid(k):
            return dict(out, game=None)
        return dict(out, game={"cols": k["cols"], "rows": k["rows"], "cells": k["cells"], "at": int(num(k.get("at"))), "run": num(k.get("run")),
                               "best": num(k.get("best")), "breaks": num(k.get("breaks")), "moves": num(k.get("moves")),
                               "left": pattern_left(k), "over": k.get("over") is True})

    @staticmethod
    def act(name, games, d, lists=None, now=None):
        now = int(now if now is not None else time.time())
        if name == "new":
            PatternTiles.deal(games, now)
            return {}, True
        m = PatternTiles.kept(games)
        if not pattern_valid(m.get("game")):
            m = PatternTiles.deal(games, now)
        k = m["game"]
        if name == "hint":
            i = pattern_hint(k)
            return ({"tile": i}, False) if i else ({"none": True}, False)
        if name != "choose":
            return {"error": "not_found"}, False
        out, why = pattern_choose(k, d.get("i"))
        if not out:
            return {"error": why}, False
        if k.get("over") and not m.get("recorded"):
            m["recorded"] = True
            m["wins"] = num(m.get("wins")) + 1
            stats = _stats(games)
            if not num(k.get("breaks")):
                stats["pattern_unbroken"] = num(stats.get("pattern_unbroken")) + 1
            record(games, "pattern", pattern_result(k), now=now)
        return out, True


# ---------------------------------------------------------------- Triangles (gzreader_triangles.lua)
def pictures():
    return data()["triangles"]


def picture(pic_id):
    return next((p for p in pictures() if p["id"] == pic_id), None)


def line_key(a, b):
    return "%d-%d" % (min(a, b), max(a, b))


_BUILT = {}


def build(pic):
    if pic["id"] in _BUILT:
        return _BUILT[pic["id"]]
    dots, at, lines, line, tris = [], {}, [], {}, []

    def dot(x, y):
        if (x, y) not in at:
            dots.append({"x": x, "y": y})
            at[(x, y)] = len(dots)
        return at[(x, y)]

    def add(a, b):
        kk = line_key(a, b)
        if kk not in line:
            lines.append({"a": min(a, b), "b": max(a, b), "key": kk})
            line[kk] = len(lines)
    for t in pic["tris"]:
        a, b, c = dot(t[0], t[1]), dot(t[2], t[3]), dot(t[4], t[5])
        tris.append({"a": a, "b": b, "c": c, "colour": t[6]})
        add(a, b)
        add(b, c)
        add(a, c)
    _BUILT[pic["id"]] = {"dots": dots, "lines": lines, "line": line, "tris": tris}
    return _BUILT[pic["id"]]


def tri_counts(k):
    B = build(picture(k["pic"]))
    drawn = set(k["drawn"])
    out = [0] * len(B["dots"])
    for l in B["lines"]:
        if l["key"] not in drawn:
            out[l["a"] - 1] += 1
            out[l["b"] - 1] += 1
    return out


def tri_filled(k):
    B = build(picture(k["pic"]))
    drawn = set(k["drawn"])
    return [i for i, t in enumerate(B["tris"], 1)
            if line_key(t["a"], t["b"]) in drawn and line_key(t["b"], t["c"]) in drawn and line_key(t["a"], t["c"]) in drawn]


def tri_join(k, a, b):
    if k.get("over"):
        return None, "over"
    if a == b:
        return None, "same"
    B = build(picture(k["pic"]))
    kk = line_key(a, b)
    if kk not in B["line"]:
        k["misses"] = num(k.get("misses")) + 1
        return {"miss": True}, None
    if kk in k["drawn"]:
        return None, "there"
    before = len(tri_filled(k))
    k["drawn"].append(kk)
    out = {"drawn": True, "filled": len(tri_filled(k)) - before}
    if len(k["drawn"]) == len(B["lines"]):
        k["over"] = out["won"] = True
    return out, None


def tri_undrawn(k, frm=None):
    B = build(picture(k["pic"]))
    drawn = set(k["drawn"])
    anyl = None
    for l in B["lines"]:
        if l["key"] not in drawn:
            if frm and frm in (l["a"], l["b"]):
                return l["a"], l["b"]
            anyl = anyl or l
    return (anyl["a"], anyl["b"]) if anyl else None


def tri_valid(k):
    empty_list(k, "drawn")
    return (isinstance(k, dict) and isinstance(k.get("pic"), str) and picture(k["pic"]) is not None and isinstance(k.get("drawn"), list)
            and isinstance(k.get("misses"), (int, float)) and not isinstance(k.get("misses"), bool))


class Triangles:
    KIND, TITLE = "triangles", "Triangles"
    WHAT = "Join the dots with the picture's lines. Every triangle closed colours in."

    @staticmethod
    def kept(games):
        return as_dict(games.get("triangles"))

    @staticmethod
    def standing(games):
        k = Triangles.kept(games).get("game")
        if not tri_valid(k):
            return "none", None
        if k.get("over"):
            return "done", None
        return ("started" if k["drawn"] else "none"), None

    @staticmethod
    def deal(games, now=None):
        m = Triangles.kept(games)
        games["triangles"] = m
        m["played"] = num(m.get("played")) + 1
        m["wins"] = num(m.get("wins"))
        if not num(m.get("first")):
            m["first"] = Rng("triangles:%d" % int(now or time.time())).pick(len(pictures()))
        pic = pictures()[(int(m["first"]) + int(m["played"]) - 2) % len(pictures())]
        m["game"] = {"pic": pic["id"], "drawn": [], "misses": 0, "hints": 0}
        m.pop("recorded", None)
        return m

    @staticmethod
    def view(games, lists=None):
        m = Triangles.kept(games)
        out = {"played": num(m.get("played")), "wins": num(m.get("wins")), "colours": data()["triangle_colours"]}
        k = m.get("game")
        if not tri_valid(k):
            return dict(out, game=None)
        pic = picture(k["pic"])
        B = build(pic)
        over = k.get("over") is True
        return dict(out, game={"pic": pic["id"], "title": pic["title"] if over else None, "dots": [[d["x"], d["y"]] for d in B["dots"]],
                               "tris": [[t["a"], t["b"], t["c"], t["colour"]] for t in B["tris"]], "counts": tri_counts(k),
                               "drawn": [[int(n) for n in kk.split("-")] for kk in k["drawn"] if kk in B["line"]], "filled": tri_filled(k),
                               "lines": len(B["lines"]), "misses": num(k.get("misses")), "hints": num(k.get("hints")), "over": over})

    @staticmethod
    def finish(games, m, k, out, now):
        if k.get("over") and not m.get("recorded"):
            m["recorded"] = True
            m["wins"] = num(m.get("wins")) + 1
            stats = _stats(games)
            if not num(k.get("misses")) and not num(k.get("hints")):
                stats["triangles_clean"] = num(stats.get("triangles_clean")) + 1
            stats["triangles_seen"] = as_dict(stats.get("triangles_seen"))
            stats["triangles_seen"][k["pic"]] = True
            record(games, "triangles", picture(k["pic"])["title"], now=now)
            out["title"] = picture(k["pic"])["title"]
        return out

    @staticmethod
    def act(name, games, d, lists=None, now=None):
        now = int(now if now is not None else time.time())
        if name == "new":
            Triangles.deal(games, now)
            return {}, True
        m = Triangles.kept(games)
        if not tri_valid(m.get("game")):
            m = Triangles.deal(games, now)
        k = m["game"]
        n_dots = len(build(picture(k["pic"]))["dots"])
        if name == "hint":
            if k.get("over"):
                return {"error": "over"}, False
            frm = d.get("from") if isinstance(d.get("from"), int) and not isinstance(d.get("from"), bool) else None
            pr = tri_undrawn(k, frm)
            if not pr:
                return {"error": "over"}, False
            k["hints"] = num(k.get("hints")) + 1
            out, _why = tri_join(k, pr[0], pr[1])
            out.update(a=pr[0], b=pr[1])
            return Triangles.finish(games, m, k, out, now), True
        if name != "join":
            return {"error": "not_found"}, False
        a, b = d.get("a"), d.get("b")
        if not all(isinstance(v, int) and not isinstance(v, bool) and 1 <= v <= n_dots for v in (a, b)):
            return {"error": "dot"}, False
        out, why = tri_join(k, a, b)
        if not out:
            return {"error": why}, False
        return Triangles.finish(games, m, k, out, now), True


GAMES = {c.KIND: c for c in (Mahjong, PatternTiles, Triangles)}
WHY = {
    "gone": "That tile is gone.", "same": "Choose two different ones.", "blocked": "That tile isn't free: something is on it, or both its sides are closed.",
    "different": "Those two don't match.", "bare": "Nothing on that one.", "there": "That line is drawn already.", "dot": "Choose two dots.",
}
