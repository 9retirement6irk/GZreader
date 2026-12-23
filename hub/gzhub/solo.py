"""The game board's puzzles on your own, played on the hub's Play tab (gzhub/play.py), kept in the same record your
Kindles keep: the "games" document each person's Kindles share through the hub (gzreader_hubsync.lua's check-in,
`state`). A puzzle played here is the one your Kindle has going, and the other way round; a finished one goes into
the board's history and totals as it does on a Kindle, and the Kindles pick the record up at their next check-in.

The document travels in the shape GZreader keeps Lua tables in (`{"#": [[key, value], ...]}`, keys in a fixed
order: pack/unpack below, as Sync.pack/unpack). It's changed here only under the database's lock, on top of the
version the hub has, so a Kindle checking in at the same moment can't lose it: one that changed it too gets the
hub's back as a conflict and puts the two together (Sync.mergeGames), as it does with another Kindle's.

The rules are ported from the plugin (gzreader_wordguess.lua, gzreader_groups.lua, gzreader_hive.lua,
gzreader_lettersquare.lua); the lists the hub deals from are GZreader's own (play_data.json, made from the plugin by
tools/gzreader/make_hub_play_data.py; the word lists from GZreader's site: play.game_lists).
"""
import json
import math
import os
import random
import re
import time

KEY = "games"
HISTORY_MAX = 200
DAYS_MAX = 400
QUICK = 180
STATE_LIMIT = 384 * 1024  # (server.STATE_LIMIT: what a Kindle may send, and so what the hub keeps)

_DATA = None


def data():
    """Five Letters' hidden words and the board's themes (play_data.json)."""
    global _DATA
    if _DATA is None:
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "play_data.json"), encoding="utf-8") as fh:
            _DATA = json.load(fh)
    return _DATA


# ---------------------------------------------------------------- the travelling shape
def _order(key):
    return (0, key, "") if isinstance(key, (int, float)) and not isinstance(key, bool) else (1, 0, str(key))


def pack(v, depth=0):
    """A value as GZreader keeps it (Sync.pack): every table {"#": [[key, value], ...]}, numbers first, then names."""
    if isinstance(v, bool) or isinstance(v, str):
        return v
    if isinstance(v, (int, float)):
        return v if v == v and v not in (float("inf"), float("-inf")) else None
    if depth > 40:
        return None
    if isinstance(v, list):
        items = list(enumerate(v, 1))
    elif isinstance(v, dict):
        items = sorted(v.items(), key=lambda kv: _order(kv[0]))
    else:
        return None
    out = []
    for k, x in items:
        px = pack(x, depth + 1)
        if px is not None:
            out.append([k, px])
    return {"#": out}


def unpack(v, depth=0):
    """…and back (Sync.unpack): a table whose keys are 1..n is a list; any other, a dict."""
    if isinstance(v, (bool, str, int, float)):
        return v
    if not isinstance(v, dict) or depth > 40 or not isinstance(v.get("#"), list):
        return None
    out = {}
    for pair in v["#"]:
        if isinstance(pair, list) and len(pair) == 2 and isinstance(pair[0], (str, int, float)) and not isinstance(pair[0], bool):
            key = int(pair[0]) if isinstance(pair[0], float) and pair[0].is_integer() else pair[0]
            value = unpack(pair[1], depth + 1)
            if value is not None:
                out[key] = value
    if out and all(isinstance(k, int) for k in out) and sorted(out) == list(range(1, len(out) + 1)):
        return [out[i] for i in range(1, len(out) + 1)]
    return out


def as_list(v):
    return v if isinstance(v, list) else []


def as_dict(v):
    return v if isinstance(v, dict) else {}


def num(v, default=0):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else default


# ---------------------------------------------------------------- the record, read and changed
def read(db, user_id):
    """The person's game board as their Kindles keep it ({} when none has sent it yet), and the hub's version of it."""
    text, rev = db.state(user_id, KEY)
    games = {}
    if text:
        try:
            doc = json.loads(text)
            games = as_dict(unpack(doc.get("data"))) if isinstance(doc, dict) else {}
        except ValueError:
            games = {}
    return games, rev


def change(db, user_id, fn):
    """fn(games) changes the board (returns (result, changed)); kept as a new version of the person's document when
    it changed. Returns (result, games, rev)."""
    with db.lock:
        games, rev = read(db, user_id)
        result, changed = fn(games)
        if changed:
            text = json.dumps({"v": 1, "data": pack(games)}, separators=(",", ":"), sort_keys=True)
            if len(text.encode()) > STATE_LIMIT:
                return {"error": "too_big"}, games, rev
            rev = db.set_state(user_id, KEY, text)
        return result, games, rev


def store(games):
    """The board's tables as Board.store makes them."""
    for k in ("history", "books"):
        games[k] = as_list(games.get(k))
    for k in ("stats", "unlocked"):
        games[k] = as_dict(games.get(k))
    return games


def record(games, kind, title, now=None):
    """A puzzle finished, into the history and the totals (Board.record). Achievements are worked out by the
    Kindle when it takes the record (they're tests on these totals)."""
    now = int(now or time.time())
    store(games)
    s = games["stats"]
    s["counts"] = as_dict(s.get("counts"))
    s["days"] = as_dict(s.get("days"))
    today = time.strftime("%Y-%m-%d", time.localtime(now))
    s["total"] = num(s.get("total")) + 1
    s["counts"][kind] = num(s["counts"].get(kind)) + 1
    s["days"][today] = num(s["days"].get(today)) + 1
    if len(s["days"]) > DAYS_MAX:
        for day in sorted(s["days"])[:len(s["days"]) - DAYS_MAX]:
            del s["days"][day]
    hour = time.localtime(now).tm_hour
    if hour < 5:
        s["night"] = num(s.get("night")) + 1
    elif hour < 7:
        s["early"] = num(s.get("early")) + 1
    games["history"].insert(0, {"t": now, "k": kind, "s": title, "src": "paper"})
    del games["history"][HISTORY_MAX:]


def rng(seed=None):
    return random.Random(seed if seed is not None else os.urandom(8))


def dictionary_pick(body, count, pick):
    """`count` different words from one of the board's dictionary lists (`body`: the file's bytes), chosen by `pick`
    (pick(n) gives 1..n) exactly as a Kindle chooses them (gzreader_gamewords.lua's W.dictionary): the line after the
    one a place in the file falls in; the file's first when that was its last."""
    size = len(body)
    out, has, tries = [], set(), 0
    if size < 16:
        return out
    while len(out) < count and tries < count * 8:
        tries += 1
        nl = body.find(b"\n", pick(size) - 1)
        line = None
        if nl >= 0 and nl + 1 < size:
            end = body.find(b"\n", nl + 1)
            line = body[nl + 1:end if end >= 0 else size]
        if line is None:
            end = body.find(b"\n")
            line = body[:end if end >= 0 else size]
        got = re.match(rb"([A-Z]+)\t.", line)
        if got and got.group(1) not in has:
            has.add(got.group(1))
            out.append(got.group(1).decode("ascii"))
    return out if len(out) >= 4 else []  # (fewer than four: the list is too short to use)


# ---------------------------------------------------------------- Five Letters (gzreader_wordguess.lua)
class FiveLetters:
    KIND, TITLE, TRIES, LENGTH = "wordguess", "Five Letters", 6, 5
    WHAT = "Guess the hidden five-letter word in six tries."

    @staticmethod
    def tries(k):
        n = num(k.get("tries"), None)
        return int(n) if n and 3 <= n <= 10 and n == int(n) else FiveLetters.TRIES

    @staticmethod
    def valid(k):
        return (isinstance(k, dict) and isinstance(k.get("answer"), str) and len(k["answer"]) == 5
                and isinstance(k.get("guesses", []), (list, dict)) and len(as_list(k.get("guesses"))) <= FiveLetters.tries(k)
                and all(isinstance(g, str) and len(g) == 5 for g in as_list(k.get("guesses"))))

    @staticmethod
    def marks(answer, guess):
        out, left = [], {}
        for a, g in zip(answer, guess):
            if a == g:
                out.append("g")
            else:
                out.append(".")
                left[a] = left.get(a, 0) + 1
        for i, g in enumerate(guess):
            if out[i] == "." and left.get(g, 0) > 0:
                out[i] = "y"
                left[g] -= 1
        return "".join(out)

    @staticmethod
    def deal(games, now=None):
        m = as_dict(games.get("wordguess"))
        games["wordguess"] = m
        m["played"] = num(m.get("played")) + 1
        m["game"] = {"answer": rng().choice(data()["five_letters"]), "guesses": []}
        m.pop("recorded", None)
        return m

    @staticmethod
    def view(games, lists):
        m = as_dict(games.get("wordguess"))
        k = m.get("game") if FiveLetters.valid(m.get("game")) else None
        out = {"played": num(m.get("played")), "wins": num(m.get("wins")), "run": num(m.get("run")), "best_run": num(m.get("best_run"))}
        if not k:
            return dict(out, game=None)
        guesses = as_list(k.get("guesses"))
        rank, letters = {".": 1, "y": 2, "g": 3}, {}
        rows = []
        for g in guesses:
            marks = FiveLetters.marks(k["answer"], g)
            rows.append({"word": g, "marks": marks})
            for l, mk in zip(g, marks):
                if l not in letters or rank[mk] > rank[letters[l]]:
                    letters[l] = mk
        over = k.get("over") is True
        return dict(out, game={"guesses": rows, "tries": FiveLetters.tries(k), "over": over, "won": k.get("won") is True,
                               "answer": k["answer"] if over else None, "letters": letters})

    @staticmethod
    def act(name, games, data_, lists, now=None):
        m = as_dict(games.get("wordguess"))
        if name == "new":
            FiveLetters.deal(games, now)
            return {}, True
        if name != "guess":
            return {"error": "not_found"}, False
        if not FiveLetters.valid(m.get("game")):
            m = FiveLetters.deal(games, now)
        k = m["game"]
        k["guesses"] = as_list(k.get("guesses"))
        if k.get("over"):
            return {"error": "over"}, False
        word = re.sub(r"\s", "", data_.get("word") or "").upper() if isinstance(data_.get("word"), str) else ""
        if len(word) != 5 or not re.fullmatch(r"[A-Z]{5}", word):
            return {"error": "short"}, False
        if word not in data()["five_letters"] and lists and word.lower() not in lists["words"]:
            return {"error": "word"}, False
        k["guesses"].append(word)
        out = {"marks": FiveLetters.marks(k["answer"], word)}
        if word == k["answer"]:
            k["over"] = k["won"] = out["won"] = True
        elif len(k["guesses"]) >= FiveLetters.tries(k):
            k["over"], k["won"], out["lost"] = True, False, True
        if k.get("over") and not m.get("recorded"):
            m["recorded"] = True
            if k.get("won"):
                m["wins"] = num(m.get("wins")) + 1
                m["run"] = num(m.get("run")) + 1
                if m["run"] > num(m.get("best_run")):
                    m["best_run"] = m["run"]
                stats = store(games)["stats"]
                if len(k["guesses"]) <= 3:
                    stats["wordguess_quick"] = num(stats.get("wordguess_quick")) + 1
                record(games, "wordguess", "%s, in %d" % (k["answer"], len(k["guesses"])), now)
            else:
                m["run"] = 0
        return out, True


# ---------------------------------------------------------------- Groups of Four (gzreader_groups.lua)
class GroupsOfFour:
    KIND, TITLE, MISTAKES, MAX_LETTERS = "groups", "Groups of Four", 4, 9
    WHAT = "Sixteen words in four groups of four: find the groups."

    @staticmethod
    def make(r):
        themes = list(data()["themes"])
        r.shuffle(themes)
        groups, used = [], set()
        for theme in themes:
            if len(groups) == 4:
                break
            pool = [w for w, _clue in theme["words"] if len(w) <= GroupsOfFour.MAX_LETTERS and w not in used]
            if len(pool) >= 4:
                r.shuffle(pool)
                for w, _clue in theme["words"]:
                    used.add(w)
                groups.append({"title": theme["title"], "words": pool[:4]})
        words = [w for g in groups for w in g["words"]]
        r.shuffle(words)
        return {"words": words, "groups": groups, "found": [], "mistakes": 0}

    @staticmethod
    def valid(k):
        return (isinstance(k, dict) and len(as_list(k.get("words"))) == 16 and len(as_list(k.get("groups"))) == 4
                and all(isinstance(g, dict) and len(as_list(g.get("words"))) == 4 for g in as_list(k.get("groups")))
                and isinstance(k.get("found", []), (list, dict)) and isinstance(num(k.get("mistakes"), None), (int, float)))

    @staticmethod
    def allowed(k):
        n = num(k.get("max"), None)
        return int(n) if n and 1 <= n <= 12 and n == int(n) else GroupsOfFour.MISTAKES

    @staticmethod
    def group_of(k, word):
        for i, g in enumerate(as_list(k["groups"]), 1):
            if word in as_list(g.get("words")):
                return i
        return None

    @staticmethod
    def deal(games, now=None):
        m = as_dict(games.get("groups"))
        games["groups"] = m
        m["played"] = num(m.get("played")) + 1
        m["game"] = GroupsOfFour.make(rng())
        m.pop("recorded", None)
        return m

    @staticmethod
    def view(games, lists):
        m = as_dict(games.get("groups"))
        out = {"played": num(m.get("played")), "wins": num(m.get("wins"))}
        k = m.get("game") if GroupsOfFour.valid(m.get("game")) else None
        if not k:
            return dict(out, game=None)
        found = [int(f) for f in as_list(k.get("found"))]
        over = k.get("over") is True
        groups = as_list(k["groups"])
        shown = found + ([i for i in range(1, 5) if i not in found] if over else [])
        return dict(out, game={"left": [w for w in as_list(k["words"]) if GroupsOfFour.group_of(k, w) not in found],
                               "found": [{"title": groups[i - 1].get("title"), "words": as_list(groups[i - 1].get("words")), "found": i in found} for i in shown],
                               "mistakes": int(num(k.get("mistakes"))), "allowed": GroupsOfFour.allowed(k), "over": over, "won": k.get("won") is True})

    @staticmethod
    def act(name, games, data_, lists, now=None):
        if name == "new":
            GroupsOfFour.deal(games, now)
            return {}, True
        m = as_dict(games.get("groups"))
        if not GroupsOfFour.valid(m.get("game")):
            m = GroupsOfFour.deal(games, now)
        k = m["game"]
        k["found"], k["tried"] = as_list(k.get("found")), as_list(k.get("tried"))
        if name == "shuffle":
            found = [w for w in as_list(k["words"]) if GroupsOfFour.group_of(k, w) in k["found"]]
            rest = [w for w in as_list(k["words"]) if GroupsOfFour.group_of(k, w) not in k["found"]]
            rng().shuffle(rest)
            k["words"] = found + rest
            return {}, True
        if name != "submit":
            return {"error": "not_found"}, False
        if k.get("over"):
            return {"error": "over"}, False
        four = data_.get("words")
        if not (isinstance(four, list) and len(four) == 4 and all(isinstance(w, str) for w in four)):
            return {"error": "four"}, False
        count, seen = {}, set()
        for w in four:
            g = GroupsOfFour.group_of(k, w)
            if not g or w in seen or g in k["found"]:
                return {"error": "four"}, False
            seen.add(w)
            count[g] = count.get(g, 0) + 1
        key = " ".join(sorted(four))
        if key in k["tried"]:
            return {"error": "again"}, False
        out = {}
        right = next((g for g, n in count.items() if n == 4), None)
        if right:
            k["found"].append(right)
            out["right"] = right
            if len(k["found"]) == 4:
                k["over"] = k["won"] = out["won"] = True
        else:
            k["tried"].append(key)
            k["mistakes"] = int(num(k.get("mistakes"))) + 1
            out["wrong"] = True
            out["close"] = any(n == 3 for n in count.values())
            if k["mistakes"] >= GroupsOfFour.allowed(k):
                k["over"], k["won"], out["lost"] = True, False, True
        if k.get("over") and not m.get("recorded"):
            m["recorded"] = True
            if k.get("won"):
                m["wins"] = num(m.get("wins")) + 1
                stats = store(games)["stats"]
                mistakes = int(num(k.get("mistakes")))
                if mistakes == 0:
                    stats["groups_clean"] = num(stats.get("groups_clean")) + 1
                record(games, "groups", "no mistakes" if mistakes == 0 else "1 mistake" if mistakes == 1 else "%d mistakes" % mistakes, now)
        return out, True


# ---------------------------------------------------------------- Spelling Hive (gzreader_hive.lua)
class SpellingHive:
    KIND, TITLE, MIN, GOAL, FEW, MANY, WANT, TRIES, PANGRAM = "hive", "Spelling Hive", 4, 0.7, 18, 60, 34, 5, 7
    WHAT = "Make words from seven letters, always with the middle one."
    RANKS = ((0, "Beginner"), (0.04, "Good start"), (0.1, "Moving up"), (0.2, "Good"), (0.32, "Solid"), (0.45, "Great"),
             (0.58, "Amazing"), (0.7, "Brilliant"), (1, "Full hive"))
    NEEDS_LISTS = True

    @staticmethod
    def pangram(word, letters):
        return all(ch in word for ch in letters)

    @staticmethod
    def points(word, letters):
        return (1 if len(word) == SpellingHive.MIN else len(word)) + (SpellingHive.PANGRAM if SpellingHive.pangram(word, letters) else 0)

    @staticmethod
    def rank(score, total):
        at = 0
        for i, (share, _name) in enumerate(SpellingHive.RANKS):
            if score >= math.ceil(share * total):
                at = i
        nxt = SpellingHive.RANKS[at + 1] if at + 1 < len(SpellingHive.RANKS) else None
        return SpellingHive.RANKS[at][1], at, math.ceil(nxt[0] * total) if nxt else None

    @staticmethod
    def make(r, text, seeds):
        best, best_off, tried = None, None, 0
        for seed in seeds:
            letters = "".join(sorted(set(seed)))
            if len(letters) != 7 or "s" in letters:
                continue
            tried += 1
            every = [w for w in re.findall(r"^[%s]+$" % letters, text, re.M) if len(w) >= SpellingHive.MIN]
            order = list(letters)
            r.shuffle(order)
            for centre in order:
                count = sum(1 for w in every if centre in w)
                off = (SpellingHive.FEW - count + 100) if count < SpellingHive.FEW else (count - SpellingHive.MANY + 100) if count > SpellingHive.MANY else abs(count - SpellingHive.WANT)
                if best_off is None or off < best_off:
                    words = [w for w in every if centre in w]
                    if any(SpellingHive.pangram(w, letters) for w in words):
                        rest = [ch for ch in letters if ch != centre]
                        r.shuffle(rest)
                        best, best_off = {"letters": centre + "".join(rest), "words": words, "found": [], "score": 0,
                                          "total": sum(SpellingHive.points(w, letters) for w in words)}, off
            if (best_off is not None and best_off < 12) or tried >= SpellingHive.TRIES:
                break
        return best

    @staticmethod
    def valid(k):
        return (isinstance(k, dict) and isinstance(k.get("letters"), str) and len(k["letters"]) == 7 and len(as_list(k.get("words"))) > 0
                and isinstance(k.get("found", []), (list, dict)) and num(k.get("total")) > 0)

    @staticmethod
    def deal(games, lists, now=None):
        m = as_dict(games.get("hive"))
        games["hive"] = m
        m["played"], m["wins"] = num(m.get("played")), num(m.get("wins"))
        r = rng()
        pool = [w.lower() for level in ("easy", "easy", "hard") for w, _clue in r.sample(lists[level], min(60, len(lists[level])))] if lists else []
        k = SpellingHive.make(r, lists["text"], pool) if pool else None
        m["game"] = k
        m.pop("recorded", None)
        if k:
            m["played"] += 1
        return m

    @staticmethod
    def view(games, lists):
        m = as_dict(games.get("hive"))
        out = {"played": num(m.get("played")), "wins": num(m.get("wins")), "lists": lists is not None}
        k = m.get("game") if SpellingHive.valid(m.get("game")) else None
        if not k:
            return dict(out, game=None)
        found = as_list(k.get("found"))
        name, _at, nxt = SpellingHive.rank(num(k.get("score")), num(k["total"]))
        return dict(out, game={"letters": k["letters"], "found": found, "score": num(k.get("score")), "total": num(k["total"]), "rank": name,
                               "next": nxt, "goal": math.ceil(SpellingHive.GOAL * num(k["total"])), "over": k.get("over") is True,
                               "full": k.get("full") is True, "count": len(as_list(k["words"])),
                               "words": as_list(k["words"]) if k.get("shown") else None})

    @staticmethod
    def act(name, games, data_, lists, now=None):
        if name == "new":
            m = SpellingHive.deal(games, lists, now)
            return ({}, True) if m.get("game") else ({"error": "lists"}, False)
        m = as_dict(games.get("hive"))
        if not SpellingHive.valid(m.get("game")):
            m = SpellingHive.deal(games, lists, now)
            if not m.get("game"):
                return {"error": "lists"}, False
        k = m["game"]
        k["found"] = as_list(k.get("found"))
        if name == "shuffle":
            rest = list(k["letters"][1:])
            rng().shuffle(rest)
            k["letters"] = k["letters"][0] + "".join(rest)
            return {}, True
        if name != "word":
            return {"error": "not_found"}, False
        word = (data_.get("word") if isinstance(data_.get("word"), str) else "").strip().lower()
        letters = k["letters"]
        if len(word) < SpellingHive.MIN:
            return {"error": "hive_short"}, False
        if re.search("[^%s]" % re.escape(letters), word):
            return {"error": "hive_letters"}, False
        if letters[0] not in word:
            return {"error": "hive_centre"}, False
        if word in k["found"]:
            return {"error": "hive_found"}, False
        if word not in as_list(k["words"]):
            return {"error": "hive_word"}, False
        before = SpellingHive.rank(num(k.get("score")), num(k["total"]))[1]
        p = SpellingHive.points(word, letters)
        k["found"].append(word)
        k["score"] = num(k.get("score")) + p
        name_, at, _nxt = SpellingHive.rank(k["score"], num(k["total"]))
        out = {"points": p, "pangram": SpellingHive.pangram(word, letters), "rank": name_, "up": name_ if at > before else None}
        if not k.get("over") and k["score"] >= math.ceil(SpellingHive.GOAL * num(k["total"])):
            k["over"] = out["goal"] = True
        if len(k["found"]) == len(as_list(k["words"])) and not k.get("full"):
            k["full"] = out["full"] = True
        stats = store(games)["stats"]
        if out["pangram"]:
            stats["hive_pangrams"] = num(stats.get("hive_pangrams")) + 1
        if out.get("full"):
            stats["hive_full"] = num(stats.get("hive_full")) + 1
        if k.get("over") and not m.get("recorded"):
            m["recorded"] = True
            m["wins"] = num(m.get("wins")) + 1
            record(games, "hive", "%d points" % k["score"], now)
        return out, True


# ---------------------------------------------------------------- Letter Square (gzreader_lettersquare.lua)
class LetterSquare:
    KIND, TITLE, MIN = "square", "Letter Square", 3
    WHAT = "Join twelve letters round a square into words until all are used."
    NEEDS_LISTS = True

    @staticmethod
    def lay(first, second, r):
        letters = sorted(set(first + second))
        if len(letters) != 12:
            return None
        apart = set()
        for word in (first, second):
            for a, b in zip(word, word[1:]):
                apart.update({a + b, b + a})
        r.shuffle(letters)
        sides = [[], [], [], []]
        order = [0, 1, 2, 3]  # (mixed again for each letter from where the last left it, as LS.lay does: a challenge's square is the Kindle's)

        def place(i):
            if i >= 12:
                return True
            ch = letters[i]
            r.shuffle(order)
            for s in list(order):
                if len(sides[s]) < 3 and not any(ch + o in apart for o in sides[s]):
                    sides[s].append(ch)
                    if place(i + 1):
                        return True
                    sides[s].pop()
            return False
        return ["".join(s) for s in sides] if place(0) else None

    @staticmethod
    def make(r, seeds):
        by, pool = {}, []
        for w in seeds:
            if 4 <= len(w) <= 10 and all(a != b for a, b in zip(w, w[1:])):
                pool.append(w)
                by.setdefault(w[0], []).append(w)
        r.shuffle(pool)
        for first in pool:
            nexts = by.get(first[-1])
            if nexts:
                start = r.randrange(len(nexts))
                for j in range(len(nexts)):
                    second = nexts[(start + j) % len(nexts)]
                    if second != first and len(set(first + second)) == 12:
                        sides = LetterSquare.lay(first, second, r)
                        if sides:
                            return {"sides": sides, "words": [], "answer": [first, second]}
        return None

    @staticmethod
    def seeds(lists):
        """Every word of the easy dictionary list that's in the word list, small letters, in the list's order (LS.seeds:
        read from the file's own lines where the hub has them, as the Kindle reads them)."""
        if not lists:
            return []
        body = as_dict(lists.get("files")).get("easy")
        found = [m.group(1).decode("ascii").lower() for m in re.finditer(rb"^([A-Z]+)\t", body, re.M)] if body else [w.lower() for w, _clue in lists["easy"]]
        return [w for w in found if w in lists["words"]]

    @staticmethod
    def valid(k):
        return (isinstance(k, dict) and len(as_list(k.get("sides"))) == 4 and all(isinstance(s, str) and len(s) == 3 for s in as_list(k.get("sides")))
                and isinstance(k.get("words", []), (list, dict)) and isinstance(k.get("answer"), (list, dict)))

    @staticmethod
    def side_of(k, ch):
        return next((i for i, side in enumerate(as_list(k["sides"]), 1) if ch in side), None)

    @staticmethod
    def used(k):
        return {ch for w in as_list(k.get("words")) for ch in w if LetterSquare.side_of(k, ch)}

    @staticmethod
    def deal(games, lists, now=None):
        m = as_dict(games.get("square"))
        games["square"] = m
        m["played"], m["wins"] = num(m.get("played")), num(m.get("wins"))
        seeds = LetterSquare.seeds(lists)
        k = LetterSquare.make(rng(), seeds) if seeds else None
        m["game"] = k
        m.pop("recorded", None)
        if k:
            m["played"] += 1
        return m

    @staticmethod
    def view(games, lists):
        m = as_dict(games.get("square"))
        out = {"played": num(m.get("played")), "wins": num(m.get("wins")), "lists": lists is not None}
        k = m.get("game") if LetterSquare.valid(m.get("game")) else None
        if not k:
            return dict(out, game=None)
        words = as_list(k.get("words"))
        over = k.get("over") is True
        return dict(out, game={"sides": as_list(k["sides"]), "words": words, "used": "".join(sorted(LetterSquare.used(k))),
                               "start": words[-1][-1] if words else None, "over": over, "won": k.get("won") is True,
                               "answer": as_list(k.get("answer")) if over else None})

    @staticmethod
    def act(name, games, data_, lists, now=None):
        if name == "new":
            m = LetterSquare.deal(games, lists, now)
            return ({}, True) if m.get("game") else ({"error": "lists"}, False)
        m = as_dict(games.get("square"))
        if not LetterSquare.valid(m.get("game")):
            m = LetterSquare.deal(games, lists, now)
            if not m.get("game"):
                return {"error": "lists"}, False
        k = m["game"]
        k["words"] = as_list(k.get("words"))
        if name == "undo":
            if k.get("over") or not k["words"]:
                return {"error": "over" if k.get("over") else "none"}, False
            k["words"].pop()
            return {}, True
        if name == "solution":
            if k.get("over"):
                return {"error": "over"}, False
            k["over"], k["won"], k["shown"] = True, False, True
            return {}, True
        if name != "word":
            return {"error": "not_found"}, False
        if k.get("over"):
            return {"error": "over"}, False
        word = (data_.get("word") if isinstance(data_.get("word"), str) else "").strip().lower()
        if len(word) < LetterSquare.MIN:
            return {"error": "square_short"}, False
        must = k["words"][-1][-1] if k["words"] else None
        for i, ch in enumerate(word):
            side = LetterSquare.side_of(k, ch)
            if not side:
                return {"error": "square_letters"}, False
            if i == 0 and must and ch != must:
                return {"error": "square_start"}, False
            if i > 0 and LetterSquare.side_of(k, word[i - 1]) == side:
                return {"error": "square_side"}, False
        if word in k["words"]:
            return {"error": "square_again"}, False
        if lists is None:
            return {"error": "lists"}, False
        if word not in lists["words"]:
            return {"error": "square_word"}, False
        k["words"].append(word)
        left = 12 - len(LetterSquare.used(k))
        if left == 0:
            k["over"] = k["won"] = True
        if k.get("won") and not m.get("recorded"):
            m["recorded"] = True
            m["wins"] = num(m.get("wins")) + 1
            stats = store(games)["stats"]
            if len(k["words"]) <= 2:
                stats["square_two"] = num(stats.get("square_two")) + 1
            record(games, "square", "in 1 word" if len(k["words"]) == 1 else "in %d words" % len(k["words"]), now)
        return {"left": left, "won": k.get("won") is True}, True


PUZZLES = {c.KIND: c for c in (FiveLetters, GroupsOfFour, SpellingHive, LetterSquare)}
GROUPS = (("Daily word puzzles", ("wordguess", "groups", "hive", "square")),)
WHY = {
    "short": "Five letters, A to Z.", "word": "That isn't in the word list.", "over": "This puzzle is over: start a new one.",
    "four": "Choose four different words still in play.", "again": "You've tried those four already.",
    "lists": "The hub couldn't get GZreader's word lists for this puzzle. Try again later.",
    "hive_short": "Four letters at least.", "hive_letters": "Only the hive's letters.", "hive_centre": "Every word has the middle letter.",
    "hive_found": "You've found that one.", "hive_word": "That isn't in the word list.",
    "square_short": "Three letters at least.", "square_letters": "Only the square's letters.",
    "square_start": "Start with the last letter of the word before.", "square_side": "Two letters in a row can't be from one side.",
    "square_again": "You've played that word.", "square_word": "That isn't in the word list.", "none": "There's no word to take back.",
    "too_big": "Your game board's record is too big for the hub to keep.",
}
