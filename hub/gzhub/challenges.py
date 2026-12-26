"""Challenges on the hub's Play page (the owner, 2026-12-21: "make sure all new games and modes are playable on the
web ui"): one puzzle for everyone asked, each on their own, fastest wins. On a Kindle this is gzreader_challenge.lua;
games.py keeps the game, each player's one `result` and the ranking.

The page plays the challenge's own copy of the puzzle, made from the game's setup exactly as a Kindle makes it
(`make`, a port of Ch.make: test_play.py checks every kind against the Kindle's own code), and kept here for each
player (table challenge_plays): never in the record their Kindles share, so their own game of that kind stays where
it was. The copy is a games record of its own that the puzzle's usual code plays on (puzzles.py's set games,
solo.py's and tilegames.py's board games): {"play": {kind: set}} or {kind: {"game": …}}.

The clock and the helps are counted as a Kindle counts them: a set puzzle from its first move (the set's `began`),
one help if Check or a hint was used; a board game from its first move, a help for each hint; Mahjong from its first
pair, a help for each hint, shuffle and undo. When the puzzle is finished the result goes on the game's list as the
player's own (`result`: {done, d, h}), and the finished puzzle into their history, as on a Kindle.

Every kind a Kindle challenges with is dealt here with the Kindle's own numbers (puzzles.Rng), in the order the
Kindle draws them: Mahjong's tiles and Groups of Four's words by the hub's ports of their dealing; Spelling Hive and
Letter Square from GZreader's word lists as well (the hub's download: solo.dictionary_pick chooses a hive's words from
places in the list's file, as the Kindle does), with what the deal came to in the spec (`sig`), so a hub or a Kindle
whose lists are another version says so in place of dealing a different game.
"""
import json
import random
import time

from . import puzzles, solo, tilegames
from .puzzles import Rng, as_dict, as_list, num

V = 1                      # how a challenge's puzzle is made from its spec (gzreader_challenge.lua's Ch.V)
V_OF = {"sudoku": 2, "meowdoku": 2}       # …and the kinds made another way since (Ch.V_OF)
ENTRIES, CLUE = 24, 110    # a word game's words sent, and the bytes of a clue (Ch.ENTRIES, Ch.CLUE)
MAZE = (12, 16)            # Ch.MAZE
MAX_ASKED = 7              # friends asked to one (Ch.MAX)
# Practice opponents have a displayed target time. No hidden solver or network service.
PACE = dict(cross=240, words=120, scramble=90, maze=90, sudoku=600, meowdoku=600, mahjong=420,
            wordguess=120, groups=180, hive=480, square=120, pattern=240, triangles=240)
GAMES = ("cross", "words", "scramble", "maze", "sudoku", "meowdoku", "mahjong", "wordguess", "groups", "hive", "square", "pattern", "triangles")
THEMED = ("cross", "words", "scramble")  # made from the words of the set you're playing
LISTS = ("hive", "square")               # made from GZreader's word lists (Ch.DEALT's `lists`)
WON = ("wordguess", "groups", "square")  # board games that can end unsolved: that counts as not finished (Ch.DEALT's `over`)
# (what a board game counts towards its trophies as it's played; a challenge's Mahjong counts none on a Kindle)
TROPHY_COUNTS = ("wordguess_quick", "groups_clean", "hive_pangrams", "hive_full", "square_two", "pattern_unbroken", "triangles_clean")
NOT_MOVES = ("shuffle", "undo", "solution")  # what doesn't start a board game's clock (gzreader_gameslot.lua's MOVES are play and hint)
PUZZLES = dict(solo.PUZZLES)
PUZZLES.update(puzzles.GAMES)
PUZZLES.update(tilegames.GAMES)
TITLES = {"cross": "Crossword", "words": "Word search", "scramble": "Scramble", "maze": "Maze", "sudoku": "Sudoku", "meowdoku": "Meowdoku", "mahjong": "Mahjong",
          "wordguess": "Five Letters", "groups": "Groups of Four", "hive": "Spelling Hive", "square": "Letter Square",
          "pattern": "Pattern Tiles", "triangles": "Triangles"}
WHY = {
    "lists": "This one needs GZreader's word lists, which the hub downloads from GZreader's site: it hasn't got them yet.",
    "lists_differ": "The hub's word lists aren't the ones this challenge was made with, so it would deal a different game. Update the hub and the Kindles, then try again.",
    "rules_newer": "This challenge was made by a newer GZreader. Update the hub to play it here.",
    "rules_older": "This challenge was made by an older GZreader than this hub plays.",
    "bad": "This challenge can't be played here.",
    "no_theme": "Start a game of it first, to choose a theme: the challenge is made from its words.",
    "done_already": "You've finished this one.",
    "not_playing": "You're not in this challenge.",
    "nobody_asked": "Choose who to challenge.",
}


# (what the page says counts as help in each puzzle that has any, and of how one ends where that needs saying: what
# counts as not finished in one that can end unsolved, and when the hive, which has no last word, is finished)
HELP_SAID = {"cross": "using Check", "sudoku": "using Check", "meowdoku": "each hint", "scramble": "using a hint", "pattern": "each hint", "triangles": "each hint",
             "mahjong": "each hint, shuffle or undo"}
LOST_SAID = {"wordguess": "Running out of guesses counts as not finished.", "groups": "Running out of tries counts as not finished.",
             "square": "Asking for the solution counts as not finished.", "hive": "It's finished when you reach Brilliant."}


def how_said(kind, help_seconds):
    """What a challenge's page says while its puzzle is yours to play: the rules of the race, for this puzzle."""
    said = "The same puzzle for each of you: fastest wins. The clock starts with your first move"
    said += ", and %s counts as %d seconds more." % (HELP_SAID[kind], help_seconds) if kind in HELP_SAID else "."
    return said + (" " + LOST_SAID[kind] if kind in LOST_SAID else "")


def v_of(kind):
    return V_OF.get(kind, V)


def title_of(kind):
    return TITLES.get(kind, str(kind or "puzzle").capitalize())


class Dice(Rng):
    """The Kindle's numbers for the hub's own dealing code, which asks Python's random for them: the two calls it makes."""

    def randrange(self, n):
        return self.pick(n) - 1


def hive_sig(k):
    """What a Spelling Hive's deal came to (Ch.DEALT.hive.sig)."""
    return "%s:%s" % (k["letters"], lua_number(k["total"]))


def square_sig(k):
    """…and a Letter Square's (Ch.DEALT.square.sig)."""
    return ":".join(as_list(k["sides"]))


def lua_number(n):
    """A number as a Kindle writes it in a text: a whole one without a fraction."""
    return str(int(n)) if isinstance(n, (int, float)) and not isinstance(n, bool) and n == int(n) else str(n)


def deal_lists(kind, seed, lists):
    """A Spelling Hive or a Letter Square from `seed`, as gzreader_hive.lua's and gzreader_lettersquare.lua's fresh()
    deal it on a Kindle; None when the hub hasn't the word lists (or they're too short to make one)."""
    if not lists or not lists.get("text"):
        return None
    if kind == "hive":
        files = as_dict(lists.get("files"))
        r = Dice("hive:challenge:" + seed)
        # (H.seeds: sixty everyday words from the easy list, sixty more, then sixty from the hard one)
        seeds = [w.lower() for level in ("easy", "easy", "hard") for w in solo.dictionary_pick(files.get(level) or b"", 60, r.pick)]
        return solo.SpellingHive.make(r, lists["text"], seeds) if seeds else None
    seeds = solo.LetterSquare.seeds(lists)
    return solo.LetterSquare.make(Dice("square:challenge:" + seed), seeds) if seeds else None


def make(game_id, setup, lists=None):
    """The challenge's puzzle for one player, as a games record its usual code plays on, made from the game's setup
    exactly as a Kindle makes it (Ch.make). `lists`: GZreader's word lists (play.game_lists), which Spelling Hive and
    Letter Square are made from. (record, None) or (None, why): "rules_newer", "rules_older", "bad", "lists" (the hub
    hasn't the word lists), "lists_differ" (its lists deal another game than the one the challenge was made with)."""
    if not isinstance(setup, dict) or not isinstance(setup.get("spec"), dict):
        return None, "bad"
    kind, spec = setup.get("game"), setup["spec"]
    v = setup.get("v") if isinstance(setup.get("v"), int) and not isinstance(setup.get("v"), bool) else 0
    if kind not in GAMES:
        return None, ("rules_newer" if v > V else "bad")  # (a puzzle only a newer GZreader has)
    if v > v_of(kind):
        return None, "rules_newer"
    if v < v_of(kind):
        return None, "rules_older"
    seed = spec.get("seed") if spec.get("seed") is not None and not isinstance(spec.get("seed"), (dict, list, bool)) else game_id
    seed = str(seed)
    if kind == "mahjong":
        return {kind: {"played": 1, "wins": 0, "game": tilegames.new_mahjong(spec.get("layout"), Rng("mahjong:" + seed).pick)}}, None
    if kind == "groups":
        return {kind: {"played": 1, "wins": 0, "game": solo.GroupsOfFour.make(Dice("challenge groups:" + seed))}}, None
    if kind in LISTS:
        k = deal_lists(kind, seed, lists)
        if not k:
            return None, "lists"
        if isinstance(spec.get("sig"), str) and (hive_sig(k) if kind == "hive" else square_sig(k)) != spec["sig"]:
            return None, "lists_differ"
        return {kind: {"played": 1, "wins": 0, "game": k}}, None
    if kind == "wordguess":
        words = solo.data()["five_letters"]
        return {kind: {"played": 1, "wins": 0, "game": {"answer": words[Rng("challenge five letters:" + seed).pick(len(words)) - 1], "guesses": []}}}, None
    if kind == "pattern":
        return {kind: {"played": 1, "wins": 0, "game": tilegames.pattern_make(Rng("challenge pattern:" + seed))}}, None
    if kind == "triangles":
        pics = tilegames.pictures()
        pic = pics[Rng("challenge triangles:" + seed).pick(len(pics)) - 1]
        return {kind: {"played": 1, "wins": 0, "first": 1, "game": {"pic": pic["id"], "drawn": [], "misses": 0, "hints": 0}}}, None
    entries = []
    for e in spec.get("entries") if isinstance(spec.get("entries"), list) else []:
        if isinstance(e, dict) and isinstance(e.get("word"), str):
            entry = {"word": e["word"]}
            if isinstance(e.get("clue"), str):
                entry["clue"] = e["clue"]
            entries.append(entry)
    if kind not in ("maze", "sudoku", "meowdoku") and not entries:
        return None, "bad"
    s = {"fixed": True, "day": "challenge:" + seed, "kinds": [kind], "title": str(setup.get("title") or title_of(kind)),
         "src": {"kind": "challenge"}, "entries": entries, "challenge": game_id}
    if spec.get("own"):
        s["own"] = True
    if kind == "maze":
        cols = spec.get("cols") if isinstance(spec.get("cols"), (int, float)) and not isinstance(spec.get("cols"), bool) else MAZE[0]
        rows = spec.get("rows") if isinstance(spec.get("rows"), (int, float)) and not isinstance(spec.get("rows"), bool) else MAZE[1]
        s["maze_size"] = {"cols": int(max(4, min(30, cols))), "rows": int(max(4, min(40, rows)))}
    return {"play": {kind: s}}, None


def spec_for(kind, games, now=None, salt=None, lists=None):
    """What makes a new challenge of `kind` the same for everyone (its setup's spec), as Ch.spec makes it; a word
    puzzle's from the set the person is playing (`games`: their record), Mahjong's on the layout after their last
    game's. (spec, None) or (None, why): "no_theme", "lists", "bad"."""
    now = int(now if now is not None else time.time())
    seed = "%d:%d" % (now, salt if salt is not None else random.SystemRandom().randint(1, 999999))
    if kind not in GAMES:
        return None, "bad"
    if kind in LISTS:
        k = deal_lists(kind, seed, lists)
        if not k:
            return None, "lists"
        return {"seed": seed, "sig": hive_sig(k) if kind == "hive" else square_sig(k)}, None
    if kind == "mahjong":
        ids = [lay["id"] for lay in tilegames.layouts()]
        last = as_dict(as_dict(as_dict(games).get("mahjong")).get("game")).get("layout")
        layout = ids[(ids.index(last) + 1) % len(ids)] if last in ids else random.SystemRandom().choice(ids)
        return {"seed": seed, "layout": layout, "title": tilegames.LAYOUT_NAMES.get(layout, layout.title())}, None
    if kind == "maze":
        return {"seed": seed, "cols": MAZE[0], "rows": MAZE[1]}, None
    if kind not in THEMED:
        return {"seed": seed}, None
    s = puzzles.playing(games, kind)
    if not s:
        return None, "no_theme"
    entries = []
    for e in as_list(s.get("entries")):
        if len(entries) >= ENTRIES:
            break
        if isinstance(e, dict) and isinstance(e.get("word"), str):
            entry = {"word": e["word"]}
            clue = e.get("clue") if isinstance(e.get("clue"), str) else None
            if clue:
                raw = clue.encode("utf-8")
                if len(raw) > CLUE:
                    # (cut as the Kindle cuts it: the bytes of a character begun at the cut go, its first byte too)
                    cut = raw[:CLUE]
                    while cut and 0x80 <= cut[-1] <= 0xBF:
                        cut = cut[:-1]
                    if cut and cut[-1] >= 0xC0:
                        cut = cut[:-1]
                    clue = cut.decode("utf-8", "ignore") + "…"
                entry["clue"] = clue
            entries.append(entry)
    if not entries:
        return None, "no_theme"
    spec = {"seed": seed, "title": s.get("title"), "entries": entries}
    if s.get("own"):
        spec["own"] = True
    return spec, None


def setup_for(kind, spec, asked):
    """The hub's setup for a challenge of `kind` with `asked` friends (Ch.setup)."""
    return {"game": kind, "title": spec.get("title") or title_of(kind), "spec": spec, "v": v_of(kind), "seats": max(2, asked + 1)}


# ---------------------------------------------------------------- a player's copy
def load(db, game_id, user_id):
    row = db.one("SELECT body, began, helps FROM challenge_plays WHERE game_id = ? AND user_id = ?", (game_id, user_id))
    if not row:
        return None
    try:
        record = json.loads(row["body"])
    except ValueError:
        return None
    return {"record": record if isinstance(record, dict) else {}, "began": row["began"], "helps": row["helps"] or 0}


def save(db, game_id, user_id, play, now):
    db.run("INSERT INTO challenge_plays (game_id, user_id, body, began, helps, updated_at) VALUES (?, ?, ?, ?, ?, ?) "
           "ON CONFLICT(game_id, user_id) DO UPDATE SET body = excluded.body, began = excluded.began, helps = excluded.helps, updated_at = excluded.updated_at",
           (game_id, user_id, json.dumps(play["record"], separators=(",", ":"), sort_keys=True), play["began"], play["helps"], now))


def mine(db, game, user_id, lists=None):
    """This player's copy of the challenge's puzzle (made the first time): ({record, began, helps}, None) or (None, why)."""
    play = load(db, game["id"], user_id)
    if play:
        return play, None
    record, why = make(game["id"], game["setup"], lists)
    if not record:
        return None, why
    return {"record": record, "began": None, "helps": 0}, None


def standing(kind, play):
    """(over, won, seconds or None since its first move, helps) of a player's copy, as a Kindle counts them."""
    record = play["record"]
    if kind in puzzles.GAMES:
        s = puzzles.playing(record, kind)
        if not s:
            return False, False, None, 0
        began = as_dict(s.get("began")).get(kind)
        helps = 1 if as_dict(s.get("helped")).get(kind) else 0
        if kind == "meowdoku":
            helps = as_dict(s.get(kind)).get("hints", 0)
        return bool(puzzles.finished(s).get(kind)), True, began, helps
    k = as_dict(as_dict(record.get(kind)).get("game"))
    over = k.get("over") is True
    if kind == "mahjong":
        # (the table cleared; from its first pair; a help for each hint, shuffle and undo: Ch.mahjongDone)
        return over, over, k.get("began") if num(k.get("began")) else None, int(num(k.get("hints")) + num(k.get("shuffles")) + num(k.get("undos")))
    won = k.get("won") is True if kind in WON else over
    return over, won, play["began"], int(play["helps"] + num(k.get("hints")))


def act(hub, game, me, name, data, lists=None, now=None):
    """A move in the challenge's puzzle, on the player's own copy. Returns (result, None) or (None, why). When it
    finishes the puzzle, the player's result goes on the game's list and the hub settles the challenge if that
    was the last one (`result["sent"]`: {done, d, h})."""
    now = int(now if now is not None else time.time())
    g, db = hub.games, hub.db
    setup = game["setup"]
    kind = setup.get("game")
    if me not in game["players"]:
        return None, "not_playing"
    if game["state"] == "over":
        return None, "over"
    if name in ("new", "deal") or not isinstance(name, str):
        return None, "not_found"  # (a challenge is one puzzle: there's no new one)
    with db.lock:
        if me in g.results_of(game["id"]):
            return None, "done_already"
        play, why = mine(db, game, me, lists)
        if not play:
            return None, why
        record = play["record"]
        history_was = len(as_list(record.get("history")))
        result, changed = PUZZLES[kind].act(name, record, data, lists, now)
        if play["began"] is None and name not in NOT_MOVES:
            # (a board game's clock starts with its first go or hint, taken or not, as a Kindle's does: Ch.moved. The
            # set puzzles and Mahjong keep their own.)
            play["began"] = now
            changed = True
        if kind == "pattern" and name == "hint" and result.get("tile"):
            play["helps"] += 1  # (a hint the game doesn't count itself: Ch.moved)
            changed = True
        if changed:
            save(db, game["id"], me, play, now)
        if result.get("error"):
            return None, result["error"]
        over, won, began, helps = standing(kind, play)
        if over:
            sent = {"done": bool(won), "d": max(0, now - int(began)) if began else 0, "h": helps}
            seq, why = g.add_event(game["id"], me, None, "result", sent)
            if seq is None:
                return None, why
            g.settle(game["id"], now)
            result = dict(result, sent=sent)
            # (the finished puzzle into the player's own history, as a Kindle records a challenge it finished: the
            # line the puzzle's code just wrote in the copy's history, src "challenge"; and what the game counted
            # towards its trophies while it was played)
            history = as_list(record.get("history"))
            line = history[0] if won and len(history) > history_was and isinstance(history[0], dict) else None
            counted = as_dict(record.get("stats")) if kind not in puzzles.GAMES and kind != "mahjong" else {}
            if line or any(num(counted.get(key)) for key in TROPHY_COUNTS) or as_dict(counted.get("triangles_seen")):
                solo.change(db, me, lambda games: (None, carry(games, kind, line, counted, began, helps, now)))
    return result, None


def carry(games, kind, line, counted, began, helps, now):
    """A challenge finished on the page, into the person's own game board record (`games`): its line in the history
    and the totals (`line`: the one the puzzle wrote in the copy's own history; None when it ended unsolved), and
    the trophy counts a board game made while it was played (`counted`: the copy's stats), which a Kindle adds to
    the person's own as they happen. Returns True (the record changed)."""
    if line:
        puzzles.record(games, kind, line.get("s"), {"kind": "challenge"}, began, helps > 0, now=now)
    stats = solo.store(games)["stats"]
    for key in TROPHY_COUNTS:
        if num(counted.get(key)):
            stats[key] = num(stats.get(key)) + num(counted[key])
    seen = as_dict(counted.get("triangles_seen"))
    if seen:
        stats["triangles_seen"] = dict(as_dict(stats.get("triangles_seen")), **{str(k): True for k in seen})
    return True


def puzzle_view(hub, game, me, lists=None):
    """The player's copy as its page draws it (the puzzle's own view), or (None, why) when the page can't play it."""
    play, why = mine(hub.db, game, me, lists)
    if not play:
        return None, why
    kind = game["setup"].get("game")
    p = PUZZLES[kind]
    return dict(p.view(play["record"], lists), kind=kind, title=p.TITLE, what=p.WHAT), None


def took(seconds):
    seconds = int(seconds)
    return "%d:%02d" % (seconds // 60, seconds % 60) if seconds < 3600 else "%d:%02d:%02d" % (seconds // 3600, seconds % 3600 // 60, seconds % 60)


def standings(g, game, me, names):
    """The results best first, as the page's table shows them, and who's still to finish (Ch.standings)."""
    result = game.get("result") if isinstance(game.get("result"), dict) else {}
    results = g.results_of(game["id"])
    rank = result.get("ranking") if isinstance(result.get("ranking"), list) else g.ranking(results)
    rows = []
    for r in rank:
        if not isinstance(r, dict):
            continue
        d = r.get("d")
        rows.append({"place": r.get("place"), "name": names.get(r.get("who"), "Someone"), "me": r.get("who") == me, "done": r.get("done") is True,
                     "time": took(d) if isinstance(d, (int, float)) and not isinstance(d, bool) and d >= 0 else None, "helps": r.get("h") or 0})
    waiting = [] if game["state"] == "over" else \
        [names.get(p, "Someone") for p in game["players"] if p not in results] + [names.get(p, "Someone") for p in game["invited"]]
    return rows, waiting
