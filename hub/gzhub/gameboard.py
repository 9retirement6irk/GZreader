"""The game board on the hub's Play tab, laid out as a Kindle lays its own out (gzreader_gameboardscreen.lua): "Keep
playing", the invites, the games under four tabs (Words, Puzzles, Tables, Cards) with how each stands, and Trophies, This
week and Friends at the foot. /play/api/board gives it to the page's script (static/play.js), which draws it.

Every game on a Kindle's board is here. The ones played on your own (the crossword, the word search, the scramble, the
maze, the sudoku, Mahjong, Pattern Tiles, Triangles, Five Letters, Groups of Four, Spelling Hive, Letter Square) are
played on the hub in the person's own game board record, the one their Kindles keep (gzhub/solo.py, gzhub/puzzles.py,
gzhub/tilegames.py). The table games (Bingo, Mosaic, Mancala, Word Tiles, Hangman, Battleship) are played here with
the people on the hub, in the same rooms the Kindles play in (gzhub/play.py); a Kindle's games against the computer
stay on the Kindle.

Trophies: the hub doesn't award them (a Kindle does, from the totals, when it takes the record at its next check-in);
it shows the ones won and how near the next one is from the same totals.
"""
import time

from . import challenges, puzzles, solo, tables, tilegames
from .games import TABLE_KINDS

GAMES = ["cross", "words", "scramble", "maze", "sudoku", "meowdoku", "bingo", "mosaic", "mancala", "wordtiles", "mahjong", "hangman", "battleship",
         "wordguess", "groups", "hive", "square", "pattern", "triangles"]
TABS = [{"id": "words", "title": "Words", "colour": "#1c7ed6"}, {"id": "puzzles", "title": "Puzzles", "colour": "#2b8a3e"},
        {"id": "tables", "title": "Tables", "colour": "#e8590c"}, {"id": "cards", "title": "Cards", "colour": "#7048a8"}]
TAB_OF = {"cross": "words", "words": "words", "scramble": "words", "wordtiles": "words", "hangman": "words", "wordguess": "words",
          "groups": "words", "hive": "words", "square": "words", "maze": "puzzles", "sudoku": "puzzles", "meowdoku": "puzzles", "mosaic": "puzzles",
          "mahjong": "puzzles", "pattern": "puzzles", "triangles": "puzzles", "bingo": "tables", "mancala": "tables", "battleship": "tables"}
NAMES = {"cross": "Crossword", "words": "Word search", "scramble": "Scramble", "maze": "Maze", "sudoku": "Sudoku", "meowdoku": "Meowdoku", "bingo": "Bingo",
         "mosaic": "Mosaic", "mancala": "Mancala", "wordtiles": "Word Tiles", "mahjong": "Mahjong", "hangman": "Hangman",
         "battleship": "Battleship", "wordguess": "Five Letters", "groups": "Groups of Four", "hive": "Spelling Hive",
         "square": "Letter Square", "pattern": "Pattern Tiles", "triangles": "Triangles"}
MODES = {"words": ("wordcoop", "wordrace"), "hive": ("sharedhive",), "cross": ("sharedcross", "crossrace"), "mahjong": ("mahjongturns",)}
ROOMS = ("bingo", "mosaic", "mancala", "wordtiles", "hangman", "battleship") + TABLE_KINDS
# (the tables the hub referees, gzhub/tables.py: with people only, after the other games)
for _kind in TABLE_KINDS:
    GAMES.append(_kind)
    TAB_OF[_kind] = "tables"
    NAMES[_kind] = tables.GAMES[_kind].TITLE
for _puzzle, _modes in MODES.items():
    for _mode in _modes:
        TAB_OF[_mode] = TAB_OF[_puzzle]
for _kind in ("crazyeights", "gofish", "rummy", "lastcard", "propertysets", "tripoly"):
    TAB_OF[_kind] = "cards"
# (played on your own and with people too: the card is the game on your own, with the hub's games of it besides)
BOTH = ("wordguess",)
KEEP = 2
# (the games played on your own on the hub: each with view/act, as gzhub/solo.py's)
SOLO = dict(solo.PUZZLES)
SOLO.update(puzzles.GAMES)
SOLO.update(tilegames.GAMES)
LEVELS = ("easy", "normal", "hard")
WHY = dict(solo.WHY, **puzzles.WHY, **tilegames.WHY)


def level_kinds():
    return [k for k in solo.data()["levels"] if k in SOLO]


# ---------------------------------------------------------------- how a game stands
def standing(games, kind):
    """("none" | "chosen" | "started" | "done", the theme or None), as gzreader_gameboardscreen.lua's Screen_.standing."""
    if kind in puzzles.GAMES:
        return puzzles.GAMES[kind].standing(games)
    if kind in tilegames.GAMES:
        return tilegames.GAMES[kind].standing(games)
    if kind in solo.PUZZLES:
        k = solo.as_dict(solo.as_dict(games.get(kind)).get("game"))
        if not solo.PUZZLES[kind].valid(k):
            return "none", None
        if k.get("over"):
            return "done", None
        begun = {"wordguess": lambda: bool(solo.as_list(k.get("guesses"))),
                 "groups": lambda: bool(solo.as_list(k.get("found"))) or solo.num(k.get("mistakes")) > 0,
                 "hive": lambda: bool(solo.as_list(k.get("found"))),
                 "square": lambda: bool(solo.as_list(k.get("words")))}[kind]()
        return ("started" if begun else "none"), None
    return "none", None


def card_note(how, theme):
    """The line under a game's name (Screen_.cardNote)."""
    if how == "started":
        return "%s · started" % theme if theme else "Started"
    if how == "done":
        return "%s · done" % theme if theme else "Done"
    if how == "chosen":
        return theme
    return None


# ---------------------------------------------------------------- trophies and days
def day_of(t):
    return time.strftime("%Y-%m-%d", time.localtime(t))


def streak(days, now):
    """Days on end with a puzzle finished, to today (or to yesterday when none is finished yet today) (Board.streak)."""
    days = solo.as_dict(days)
    t = time.mktime(time.localtime(now)[:3] + (12, 0, 0, 0, 0, -1))
    if not days.get(day_of(t)):
        t -= 86400
    n = 0
    while days.get(day_of(t)):
        n += 1
        t -= 86400
    return n


def progress(a, stats, now):
    """(have, need) for a trophy with a count to reach (Board.trophyProgress), or None."""
    if not a.get("need"):
        return None
    have_of = a.get("have")
    if have_of == "total":
        have = solo.num(stats.get("total"))
    elif have_of == "streak":
        have = streak(stats.get("days"), now)
    elif isinstance(stats.get(have_of), (int, float)) and not isinstance(stats.get(have_of), bool):
        have = stats[have_of]
    else:
        v = stats.get(have_of)
        have = len(v) if isinstance(v, (dict, list)) else 0
    return min(have, a["need"]), a["need"]


def reached(a, stats, now):
    """Do the totals win this trophy (its test on a Kindle, as the rule play_data.json read from it)?"""
    r = a.get("rule")
    if not r:
        return False
    counts, n = solo.as_dict(stats.get("counts")), 0
    for term in r["sum"]:
        if term == "streak":
            n += streak(stats.get("days"), now)
        elif term.startswith("count:"):
            v = stats.get(term[6:])
            n += len(v) if isinstance(v, (dict, list)) else 0
        elif term.startswith("counts."):
            n += solo.num(counts.get(term[7:]))
        else:
            n += solo.num(stats.get(term))
    return n >= r["at"]


def trophies(games, now):
    """Won (by a Kindle, or won by the totals and given by a Kindle when it next takes the record), the latest, and
    the next one's progress (Board.nextUp)."""
    stats, unlocked = solo.as_dict(games.get("stats")), solo.as_dict(games.get("unlocked"))
    listed = solo.data()["trophies"]
    given = sorted((a for a in listed if a["id"] in unlocked), key=lambda a: -(solo.num(unlocked[a["id"]])))
    coming = [a for a in listed if a["id"] not in unlocked and reached(a, stats, now)]
    best, share = None, None
    for a in listed:
        if a["id"] in unlocked or a in coming:
            continue
        p = progress(a, stats, now)
        if p and (share is None or p[0] / p[1] > share):
            best, share = {"title": a["title"], "text": a["text"], "have": p[0], "need": p[1]}, p[0] / p[1]
    latest = (coming[-1] if coming else given[0] if given else None)
    return {"won": len(given) + len(coming), "of": len(listed), "latest": latest["title"] if latest else None, "next": best}


def week(games, now):
    days = solo.as_dict(solo.as_dict(games.get("stats")).get("days"))
    tm = time.localtime(now)
    out = []
    for i in range(7):
        t = time.mktime(tm[:2] + (tm.tm_mday - tm.tm_wday + i, 12, 0, 0, 0, 0, -1))
        out.append({"letter": "MTWTFSS"[i], "played": solo.num(days.get(day_of(t))) > 0, "future": i > tm.tm_wday, "today": i == tm.tm_wday})
    return {"run": streak(days, now), "days": out, "total": solo.num(solo.as_dict(games.get("stats")).get("total"))}


# ---------------------------------------------------------------- the board
def rooms_of(g, me, names, manager=False):
    """The table games' rooms this person is in or asked to: { kind: [ {id, who, my_turn, invited, can_join, no_turns} ] }
    (`no_turns`: nobody's turn is set, a game without turns or one not begun: the lists say "Going", not "Their turn")."""
    out = {}
    for game in g.mine(me):
        if (game["kind"] not in ROOMS and game["kind"] not in BOTH) or game["state"] == "over":
            continue
        mine = me in game["players"]
        invited = not mine and me in game.get("invited", [])
        can_join = not mine and not invited and bool(game.get("open")) and len(game["players"]) < game["seats"]
        if not (mine or invited or can_join):
            continue
        others = [names.get(p, "someone") for p in game["players"] if p != me]
        # (a game without turns says who it waits on in its glance: Five Letters with two)
        wait = (game.get("glance") or {}).get("wait") if isinstance(game.get("glance"), dict) else None
        out.setdefault(game["kind"], []).append({
            "id": game["id"], "who": ", ".join(others) or "waiting for someone to join",
            "my_turn": mine and (game["turn"] == me or (game["turn"] is None and isinstance(wait, list) and me in wait and len(game["players"]) > 1)),
            "invited": invited, "can_join": can_join, "by": names.get(game["by"], "someone"), "updated": game["updated"],
            "no_turns": game["turn"] is None,
            # (this person may close it from the lists: its maker, or a manager of the hub)
            "may_close": g.may_close(game, me, manager)})
    return out


def challenges_of(g, me, names, manager=False):
    """The challenges this person is in or asked to, by the puzzle they're of: { kind: [ {id, who, by, invited, my_turn
    (their go: not finished it yet), done, of, may_close, updated} ] }, those going on."""
    out = {}
    for game in g.mine(me):
        if game["kind"] != "challenge" or game["state"] == "over":
            continue
        ch = game.get("challenge") or {}
        mine, invited = me in game["players"], me in game.get("invited", [])
        if not (mine or invited):
            continue
        results = ch.get("results") or []
        others = [names.get(p, "someone") for p in game["players"] + game.get("invited", []) if p != me]
        out.setdefault(ch.get("game"), []).append({
            "id": game["id"], "who": ", ".join(others) or "nobody yet", "by": names.get(game["by"], "someone"), "invited": invited,
            "my_turn": mine and me not in results, "done": len(results), "of": len(game["players"]) + len(game.get("invited", [])),
            "may_close": g.may_close(game, me, manager), "updated": game["updated"]})
    for rows in out.values():
        rows.sort(key=lambda r: (not r["invited"], not r["my_turn"], -r["updated"]))
    return out


def board(hub, me, now=None, manager=False):
    """What the page draws (/play/api/board). `manager`: this person manages the hub (they may close anyone's game)."""
    now = int(now if now is not None else time.time())
    games, _rev = solo.read(hub.db, me)
    g = hub.games
    names = {p["id"]: p["name"] for p in g.people()}
    off = set(g.household()["off"])
    rooms = rooms_of(g, me, names, manager)
    # (challenges: one puzzle for everyone asked, each on their own; on the card of the puzzle they're of)
    asked_to = challenges_of(g, me, names, manager)
    waiting = sum(1 for lst in rooms.values() for r in lst if r["my_turn"]) + sum(1 for lst in asked_to.values() for r in lst if r["my_turn"])
    invites = sum(1 for lst in rooms.values() for r in lst if r["invited"]) + sum(1 for lst in asked_to.values() for r in lst if r["invited"])
    open_ = sum(1 for lst in rooms.values() for r in lst if r["can_join"])
    # (a game with a card of either kind)
    invite_names = [NAMES[k] for k in GAMES if any(r["invited"] for r in rooms.get(k, [])) or any(r["invited"] for r in asked_to.get(k, []))]
    cards, going = [], []
    for kind in GAMES:
        card = {"kind": kind, "title": NAMES[kind], "tab": TAB_OF[kind]}
        if kind in ROOMS:
            mine = [r for r in rooms.get(kind, []) if not r["invited"] and not r["can_join"]]
            asked = [r for r in rooms.get(kind, []) if r["invited"]]
            joinable = [r for r in rooms.get(kind, []) if r["can_join"]]
            yours = [r for r in mine if r["my_turn"]]
            how = "started" if mine else "none"
            card.update(how=how, note="Started" if mine else None, room=True, off=kind in off, table=kind in TABLE_KINDS,
                        what=tables.GAMES[kind].WHAT if kind in TABLE_KINDS else None,
                        rooms=sorted(rooms.get(kind, []), key=lambda r: (not r["my_turn"], not r["invited"], r["can_join"], -r["updated"])))
            if kind in TABLE_KINDS and tables.GAMES[kind].THEME_NAMES:
                card["table_themes"] = list(tables.GAMES[kind].THEME_NAMES)
                if kind in ("lastcard", "propertysets"):
                    from . import table_themes
                    card["table_themes"].extend(entry["label"] for entry in table_themes.collection(hub.db, me))
            if asked:
                card["badge"] = "Invite + turn" if yours else "Invite"
            elif yours:
                card["badge"] = "Your turn"
            elif joinable:
                card["badge"] = "Open game"
            first = (yours or mine or [None])[0]
            card["href"] = "/play/%d" % first["id"] if first else None
        else:
            how, theme = standing(games, kind)
            note = card_note(how, theme)
            if not note and kind in puzzles.WORD_GAMES:
                note = "Choose a theme"
            card.update(how=how, theme=theme, note=note, solo=True, href="/play/solo/%s" % kind,
                        themed=kind in puzzles.WORD_GAMES, levels=kind in level_kinds())
            if kind in puzzles.GAMES:
                s = puzzles.playing(games, kind)
                card["level"] = (s or {}).get("level") or "normal"
            if kind in BOTH:
                # (with people too: its games on the hub, and an invite or an open game said on the card)
                theirs = rooms.get(kind, [])
                card.update(with_people=True, off=kind in off,
                            rooms=sorted(theirs, key=lambda r: (not r["my_turn"], not r["invited"], r["can_join"], -r["updated"])))
                if any(r["invited"] for r in theirs):
                    card["badge"] = "Invite + turn" if any(r["my_turn"] for r in theirs) else "Invite"
                elif any(r["my_turn"] for r in theirs):
                    card["badge"] = "Your turn"
                elif any(r["can_join"] for r in theirs):
                    card["badge"] = "Open game"
        if kind in challenges.GAMES:
            # (Challenge friends…, unless the household has challenges turned off)
            theirs = asked_to.get(kind, [])
            card.update(challenges=theirs, can_challenge="challenge" not in off)
            if kind not in ("words", "cross"):
                card["computer_time"] = challenges.took(challenges.PACE[kind])
            if "badge" not in card:
                if any(r["invited"] for r in theirs):
                    card["badge"] = "Invite + turn" if any(r["my_turn"] for r in theirs) else "Invite"
                elif any(r["my_turn"] for r in theirs):
                    card["badge"] = "Your turn"
        if card["how"] == "started":
            going.append(kind)
        cards.append(card)
    # Retain room cards for deep links and Keep playing, but group their launchers.
    by_kind = {c["kind"]: c for c in cards}
    for puzzle, modes in MODES.items():
        card = by_kind[puzzle]
        card["modes"] = list(modes)
        for mode in modes:
            by_kind[mode]["parent"] = puzzle
        badges = {by_kind[k].get("badge") for k in (puzzle, *modes)}
        if "Invite + turn" in badges or {"Invite", "Your turn"} <= badges:
            card["badge"] = "Invite + turn"
        else:
            for badge in ("Invite", "Your turn", "Open game"):
                if badge in badges:
                    card["badge"] = badge
                    break
    tabs = [dict(t, count=sum(1 for c in cards if c["tab"] == t["id"] and not c.get("parent"))) for t in TABS]
    season = puzzles.season_now(now)
    tm = time.localtime(now)
    return {"date": "%s, %s %d" % (time.strftime("%A", tm), time.strftime("%B", tm), tm.tm_mday), "tabs": tabs, "games": cards, "going": going, "keep": KEEP,
            "trophies": trophies(games, now), "week": week(games, now),
            "friends": {"waiting": waiting, "invites": invites, "open": open_, "names": invite_names},
            "themes": puzzles.theme_choices(), "season": season["title"] if season else None,
            "layouts": [{"id": l["id"], "title": tilegames.LAYOUT_NAMES.get(l["id"], l["id"])} for l in tilegames.layouts()],
            "synced": bool(games)}


def with_level(kind, games, level):
    """A new Five Letters or Groups of Four at a level (gzreader_gamelevel.lua's Level.set on a game not begun)."""
    if level not in ("easy", "hard") or kind not in ("wordguess", "groups"):
        return
    k = solo.as_dict(solo.as_dict(games.get(kind)).get("game"))
    spec = puzzles.level_spec(kind, level)
    if kind == "wordguess" and spec.get("tries"):
        k.update(level=level, tries=spec["tries"])
    if kind == "groups" and spec.get("mistakes"):
        k.update(level=level, max=spec["mistakes"])
