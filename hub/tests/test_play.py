#!/usr/bin/env python3
"""The Play tab (gzhub/play.py): the games played on the hub's own pages, in the rooms the Kindles play in.

A real hub on a free port; two people signed in as browsers, a Kindle on the device API. Each game is played to
its end here, and GZreader's own room code (gzreader_<game>room.lua, with luajit when it's there) plays the same
events again and must see the same board: what's played in a browser is what the Kindle shows.

    python3 hub/tests/test_play.py
"""
import hashlib
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from test_hub import Client, HubCase  # noqa: E402
from gzhub import gameboard, games as hub_games, play, puzzles, solo, tilegames  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN = os.path.join(HERE, "..", "..", "plugins", "gzreader.koplugin")


def lua(value):
    """A Python value as a Lua literal (for play_side.lua)."""
    if value is None:
        return "nil"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return repr(value)
    if isinstance(value, str):
        return json.dumps(value)  # (a JSON string is a Lua string for the plain text in these tests)
    if isinstance(value, list):
        return "{" + ", ".join(lua(v) for v in value) + "}"
    if isinstance(value, dict):
        return "{" + ", ".join("[%s] = %s" % (lua(k), lua(v)) for k, v in value.items()) + "}"
    raise TypeError(type(value))


def kindle_sees(kind, me, game, events, words_path=None, names=None):
    """What GZreader's room code shows `me` after these events: {name: value}, and the lines. None without luajit.
    `names`: people's names by id, for a line of the Kindle's compared word for word with the page's."""
    if not shutil.which("luajit"):
        return None
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
        f.write("return " + lua({"kind": kind, "me": me, "game": game, "events": events, "words_path": words_path,
                                 "names": {str(k): v for k, v in (names or {}).items()} or None}))
        name = f.name
    try:
        out = subprocess.run(["luajit", os.path.join(HERE, "play_side.lua"), PLUGIN, name], capture_output=True, text=True, timeout=60)
    finally:
        os.unlink(name)
    if out.returncode != 0:
        raise AssertionError("play_side.lua: " + out.stderr[-600:])
    seen, lines = {}, []
    for line in out.stdout.splitlines():
        key, _eq, value = line.partition("=")
        if key == "line":
            lines.append(value)
        else:
            seen[key] = value
    return seen, lines


class Browser(Client):
    """A browser on the Play page: the page's own requests (JSON, the CSRF token in a header)."""

    def __init__(self, port, prefix, token=""):
        super().__init__(port, prefix)
        self.token = token

    def ask(self, path, data=None):
        headers = {"Content-Type": "application/json", "X-CSRF-Token": self.token} if data is not None else {}
        status, text, _h = self.request("POST" if data is not None else "GET", path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)


class PlayCase(HubCase):
    def setUp(self):
        super().setUp()
        self.make_admin()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya",
                                      "password": "maya's long password", "password2": "maya's long password"})
        self.will = self.browser(self.web)
        maya = Client(self.port, self.hub.config.prefix)
        maya.post("/login", {"username": "maya", "password": "maya's long password"})
        self.maya = self.browser(maya)
        self.will_id = self.hub.db.user_by_name("will")["id"]
        self.maya_id = self.hub.db.user_by_name("maya")["id"]

    def browser(self, client):
        b = Browser(self.port, self.hub.config.prefix)
        b.cookie = client.cookie
        _s, text, _h = b.get("/play")
        found = re.search(r'data-csrf="([^"]+)"', text)
        b.token = found.group(1) if found else ""
        return b

    def events(self, game_id):
        return self.hub.games.events(game_id, 0)


class ComputerPlay(PlayCase):
    def test_private_practice_rooms(self):
        from gzhub import computer
        for kind, rule in play.KIND_RULES.items():
            with self.subTest(kind=kind):
                status, data = self.will.ask("/play/api/start", {"kind": kind, "computer": "versus"})
                self.assertEqual(status, 200, data)
                game = self.hub.games.game(data["id"])
                self.assertFalse(game["open"])
                self.assertEqual(len(game["players"]), 2)
                self.assertEqual(game["setup"]["computer"], "team" if kind == "wordcoop" else "versus")
                self.assertFalse(self.hub.games.may_see(game, self.maya_id))
                self.assertIsNone(self.hub.games.add_guest(game["id"], game["by"], who=game["players"][1])[0])
                self.assertIsNotNone(computer.advance(self.hub, game))
                self.hub.games.close(game["id"], game["by"])

    def test_race_resume_and_private_seats(self):
        from gzhub import computer, tables
        for kind in ("sharedcross", "crossrace", "sharedhive", "wordrace"):
            game, _ = computer.create(self.hub, self.will_id, play.rules(kind))
            gid = game["id"]
            self.hub.db.run("UPDATE games SET created_at=created_at-3600 WHERE id=?", (gid,))
            computer.advance(self.hub, game)
            computer.advance(self.hub, game)
            state, rev, seats = tables.load(self.hub.db, gid)
            self.assertEqual(len(state["claims"]) if kind == "wordrace" else state["points"][1], 1)
            self.assertEqual(self.hub.games.create(self.maya_id, kind, [seats[1]], {"seats": 2})[1], "bad_players")
            self.assertEqual(self.hub.games.create(self.maya_id, kind, None, {"computer": "team"})[1], "bad_setup")

    def test_computer_tables_play_through(self):
        from gzhub import computer, tables
        for kind in tables.GAMES:
            with self.subTest(kind=kind):
                game, why = computer.create(self.hub, self.will_id, play.rules(kind), "team")
                self.assertIsNone(why)
                gid = game["id"]
                if kind == "propertylane":
                    for _ in range(2):
                        tables.act(self.hub, gid, self.will_id, {"act": "opt:length"})
                for i in range(600):
                    game = self.hub.games.game(gid)
                    if game["state"] == "over":
                        break
                    state, rev, seats = tables.load(self.hub.db, gid)
                    if i == 0 and kind in ("propertylane", "lastcard", "propertysets"):
                        name, pick = ("go" if kind == "propertylane" else "startgame"), None
                    else:
                        name, pick = computer.table_move(kind, state, 0)
                    _, why = tables.act(self.hub, gid, self.will_id, dict(act=name, pick=pick))
                    self.assertIsNone(why, (kind, name))
                self.assertEqual(self.hub.games.game(gid)["state"], "over")


class TheTab(PlayCase):
    def test_the_page_and_its_script(self):
        status, text, headers = self.will.get("/play")
        self.assertEqual(status, 200)
        self.assertIn("script-src 'self'", headers["Content-Security-Policy"])
        self.assertIn('/static/play.js"></script>', text)
        # (Play is the Games tab's first page; the hub's rooms and scores its other)
        self.assertIn('<a class="tab on" href="/play" title="Games">', text)
        self.assertRegex(text, r'<a class="subtab on" href="/play" aria-current="page">.*Play</a>')
        self.assertIn('<a class="subtab" href="/games">', text)
        self.assertNotIn('title="Play"', text)  # (no tab of its own)
        self.assertIn('<a class="tab on" href="/play" title="Games">', self.will.get("/games")[1])
        self.assertIn('<a class="tab on" href="/play" title="Games">', self.will.get("/play/12")[1])
        # The shared stylesheet also contains .subtab rules. Only the picker has the navigation.
        self.assertNotIn('class="subtab', self.will.get("/play/12")[1])
        status, text, headers = self.will.get("/static/play.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertNotIn("innerHTML", text)
        self.assertIn('data-game="12"', self.will.get("/play/12")[1])
        # signed out: to the sign-in page; the API says no
        out = Client(self.port, self.hub.config.prefix)
        self.assertEqual(out.get("/play")[0], 303)
        self.assertEqual(out.get("/play/api/rooms")[0], 303)
        self.assertEqual(out.request("POST", "/play/api/start", body={"kind": "mancala"}, headers={"Content-Type": "application/json"})[0], 403)

    def test_rooms_start_and_join(self):
        status, rooms = self.will.ask("/play/api/rooms")
        self.assertEqual(status, 200)
        self.assertIn("mancala", [k["kind"] for k in rooms["kinds"]])
        self.assertEqual(rooms["rooms"], [])
        # a POST needs the page's token
        bare = Browser(self.port, self.hub.config.prefix, "wrong")
        bare.cookie = self.will.cookie
        self.assertEqual(bare.ask("/play/api/start", {"kind": "mancala"})[0], 403)
        self.assertEqual(self.will.ask("/play/api/start", {"kind": "chess"})[1]["error"], "bad_kind")
        status, game = self.will.ask("/play/api/start", {"kind": "mancala"})
        self.assertEqual(status, 200)
        self.assertEqual((game["seat"], game["full"], game["my_turn"], game["pits"]), (1, False, False, [4] * 6 + [0] + [4] * 6 + [0]))
        made = self.hub.games.game(game["id"])
        self.assertEqual((made["kind"], made["open"], made["turn"], made["setup"]), ("mancala", True, self.will_id, {"rules": 1, "seats": 2}))
        # Maya sees the open room and joins it
        rooms = self.maya.ask("/play/api/rooms")[1]["rooms"]
        self.assertEqual([(r["id"], r["can_join"], r["mine"]) for r in rooms], [(game["id"], True, False)])
        self.assertEqual(self.maya.ask("/play/api/%d/move" % game["id"], {"after": 0, "pit": 1})[1]["error"], "not_playing")
        status, joined = self.maya.ask("/play/api/%d/join" % game["id"], {})
        self.assertEqual((status, joined["seat"], joined["full"], joined["my_turn"]), (200, 2, True, False))
        self.assertTrue(self.will.ask("/play/api/%d" % game["id"])[1]["my_turn"])
        # someone not asked can't see a room that isn't open
        self.hub.games.set_open(game["id"], self.will_id, False)
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam = Client(self.port, self.hub.config.prefix)
        sam.post("/login", {"username": "sam", "password": "sam's long password"})
        sam = self.browser(sam)
        self.assertEqual(sam.ask("/play/api/%d" % game["id"])[0], 404)


class ClosingGames(PlayCase):
    """Close a game from a person's page (the owner, 2026-12-21: "close games from the your games menu on the kindle
    and web ui"): the lists and the game's page say whose it is to close (whoever started it, or a manager of the
    hub), and closing ends it for everyone with nobody winning."""

    def rooms(self, who, kind):
        return {r["id"]: r for r in next(c for c in who.ask("/play/api/board")[1]["games"] if c["kind"] == kind)["rooms"]}

    def test_whoever_started_it_or_a_manager(self):
        # Maya's game with Will in it: hers to close, and his too (he manages the hub)
        gid = self.maya.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        self.will.ask("/play/api/%d/join" % gid, {})
        self.assertEqual((self.rooms(self.maya, "mancala")[gid]["may_close"], self.rooms(self.will, "mancala")[gid]["may_close"]), (True, True))
        self.assertEqual((self.maya.ask("/play/api/%d" % gid)[1]["may_close"], self.will.ask("/play/api/%d" % gid)[1]["may_close"]), (True, True))
        # Will's game with Maya in it: she didn't start it and manages nothing
        his = self.will.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        self.maya.ask("/play/api/%d/join" % his, {})
        self.assertEqual((self.rooms(self.maya, "mancala")[his]["may_close"], self.maya.ask("/play/api/%d" % his)[1]["may_close"]), (False, False))
        status, said = self.maya.ask("/play/api/%d/close" % his, {})
        self.assertEqual((status, said["error"], said["why"]), (409, "not_closer", "Only whoever started a game, or a manager of your hub, can close it."))
        self.assertEqual(self.hub.games.game(his)["state"], "playing")
        # Maya closes her own: over for both, nobody's, and nothing asked after it (no Play again)
        status, state = self.maya.ask("/play/api/%d/close" % gid, {})
        self.assertEqual((status, state["state"], state["may_close"], state["again"]), (200, "over", False, None))
        self.assertEqual(self.hub.games.game(gid)["result"], {"by": self.maya_id, "closed": True})
        theirs = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((theirs["state"], theirs["may_close"], theirs["again"]), ("over", False, None))
        # (nobody won: the page says so, not what the board would make of it: "a draw")
        self.assertEqual((state["status"], theirs["status"]), (play.CLOSED, play.CLOSED))
        self.assertTrue(gid not in self.rooms(self.maya, "mancala") and gid not in self.rooms(self.will, "mancala"), "a closed game leaves the lists")
        self.assertEqual(self.maya.ask("/play/api/%d/close" % gid, {})[1]["error"], "over")
        # the manager closes one he didn't start
        hers = self.maya.ask("/play/api/start", {"kind": "hangman"})[1]["id"]
        self.assertEqual(self.rooms(self.will, "hangman")[hers]["may_close"], True)  # (an open game he can join: in his list)
        self.assertEqual(self.will.ask("/play/api/%d/close" % hers, {})[0], 200)
        self.assertEqual(self.hub.games.game(hers)["result"], {"by": self.will_id, "closed": True})
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertTrue("Maya closed a game of Mancala (game %d) from their Play page." % gid in said
                        and "will closed a game of Hangman (game %d) from their Play page." % hers in said, said[:5])
        # a guest with a link closes nothing, whoever asked them
        link = self.will.ask("/play/api/%d/guest" % his, {"name": "Grandma"})
        self.assertEqual(link[0], 409)  # (both seats are taken: nobody to ask; a game with a seat free, then)
        free = self.will.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        token = self.will.ask("/play/api/%d/guest" % free, {"name": "Grandma"})[1]["path"].split("#", 1)[1]
        headers = {"X-GZ-Guest-Link": token, "Content-Type": "application/json"}
        status, text, _h = Client(self.port, self.hub.config.prefix).request("POST", "/play/guest/api/%d/close" % free, body={}, headers=headers)
        self.assertEqual((status, json.loads(text)["error"], self.hub.games.game(free)["state"]), (404, "not_found", "playing"))
        status, text, _h = Client(self.port, self.hub.config.prefix).request("GET", "/play/guest/api/%d" % free, headers={"X-GZ-Guest-Link": token})
        self.assertEqual((status, json.loads(text)["may_close"]), (200, False))

    def test_a_closed_game_says_so_on_the_page_and_the_kindle(self):
        # Five Letters with two, closed while both guess: the page and the Kindle's own room code say the same
        gid = self.will.ask("/play/api/start", {"kind": "wordguess"})[1]["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "crane"})
        joined = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        self.maya.ask("/play/api/%d/word" % gid, {"after": joined["seq"], "word": "tooth"})
        self.assertEqual(self.will.ask("/play/api/%d/close" % gid, {})[0], 200)
        said = self.maya.ask("/play/api/%d" % gid)[1]["status"]
        self.assertEqual(said, "This game was closed on the hub. Nobody wins. will's word was CRANE.")
        game = dict(self.hub.games.game(gid), my_keep=self.hub.games.keep_of(gid, self.maya_id))
        seen = kindle_sees("wordguess", self.maya_id, game, self.events(gid), names={self.will_id: "will", self.maya_id: "Maya"})
        if seen is None:
            self.skipTest("no luajit")
        self.assertEqual((seen[0]["status"], seen[0]["over"]), (said, "true"))
        # Bingo, Hangman, Battleship and Mancala say the same plain line; Mosaic and Word Tiles their own, with the scores
        for kind in ("bingo", "hangman", "battleship", "mancala", "mosaic"):
            gid = self.will.ask("/play/api/start", {"kind": kind})[1]["id"]
            self.maya.ask("/play/api/%d/join" % gid, {})
            self.will.ask("/play/api/%d/close" % gid, {})
            said = self.maya.ask("/play/api/%d" % gid)[1]["status"]
            self.assertTrue("closed on the hub" in said and "Nobody wins." in said and "draw" not in said.lower(), "%s: %r" % (kind, said))


class LeavingGames(PlayCase):
    """Leave game (the owner, 2026-12-21: "any player should be able to close a game their in, it should say leave game,
    and show a message that they are forfeiting"): the lists and each game's page say what leaving would be, the hub
    does it by the game's own rules, and the Kindle's own room code sees the game the same afterwards."""

    FLEET_A = [{"id": 1, "cells": [1, 2, 3, 4, 5]}, {"id": 2, "cells": [11, 12, 13, 14]}, {"id": 3, "cells": [21, 22, 23]},
               {"id": 4, "cells": [31, 32, 33]}, {"id": 5, "cells": [41, 42]}]

    def setUp(self):
        super().setUp()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam = Client(self.port, self.hub.config.prefix)
        sam.post("/login", {"username": "sam", "password": "sam's long password"})
        self.sam = self.browser(sam)
        self.sam_id = self.hub.db.user_by_name("sam")["id"]
        self.names = {self.will_id: "will", self.maya_id: "Maya", self.sam_id: "sam"}

    def rooms(self, who, kind):
        return {r["id"]: r for r in next(c for c in who.ask("/play/api/board")[1]["games"] if c["kind"] == kind)["rooms"]}

    def kindle(self, who=None):
        """A Kindle of `who` (Will's by default): ask(path) reads, ask(path, data) posts, as the device's API."""
        token = self.enrol(code=self.new_code(who) if who else None)[1]["token"]
        client = Client(self.port, self.hub.config.prefix)

        def ask(path, data=None):
            if data is not None:
                return client.api(path, data, token)
            status, text, _h = client.request("GET", path, headers={"Authorization": "Bearer " + token})
            return status, json.loads(text)
        return ask

    def listed(self, kindle, gid):
        """A game in a Kindle's list (GET /api/v1/games), or None."""
        return next((x for x in kindle("/api/v1/games")[1]["games"] if x["id"] == gid), None)

    def sees(self, kind, me, gid, words=None):
        game = dict(self.hub.games.game(gid), my_keep=self.hub.games.keep_of(gid, me))
        seen = kindle_sees(kind, me, game, self.hub.games.events(gid, 0, me), words, names=self.names)
        if seen is None:
            self.skipTest("no luajit")
        return seen

    def test_with_two_leaving_forfeits_and_the_other_wins(self):
        mine = self.kindle()
        for kind in ("mancala", "mosaic", "battleship", "wordguess"):
            gid = self.will.ask("/play/api/start", {"kind": kind})[1]["id"]
            # alone in it: leaving is closing it, and that's what its maker's list offers (Close game alone)
            self.assertEqual(self.rooms(self.will, kind)[gid]["leave"], {"how": "close", "to": None, "heir": None, "said": "Nobody else is in it, so it closes."})
            self.maya.ask("/play/api/%d/join" % gid, {})
            # both lists, both pages and a Kindle's list say the same: forfeit, and who wins
            hers = {"how": "forfeit", "to": self.will_id, "heir": None, "said": "You forfeit the game, and will wins."}
            his = {"how": "forfeit", "to": self.maya_id, "heir": None, "said": "You forfeit the game, and Maya wins."}
            self.assertEqual((self.rooms(self.maya, kind)[gid]["leave"], self.rooms(self.will, kind)[gid]["leave"]), (hers, his), kind)
            self.assertEqual((self.maya.ask("/play/api/%d" % gid)[1]["leave"], self.will.ask("/play/api/%d" % gid)[1]["leave"]), (hers, his), kind)
            self.assertEqual((self.listed(mine, gid)["leave"], mine("/api/v1/games/%d" % gid)[1]["game"]["leave"]), (his, his), kind)
            # Maya leaves: over, Will's win, as her Give up would have made it
            status, state = self.maya.ask("/play/api/%d/leave" % gid, {})
            self.assertEqual((status, state["left"], state["state"], state["leave"]), (200, "forfeit", "over", None), kind)
            game = self.hub.games.game(gid)
            self.assertEqual((game["state"], game["result"]["winner"], game["result"]["resigned"]), ("over", self.will_id, self.maya_id), kind)
            self.assertEqual(self.events(gid)[-1]["kind"], "resign", kind)
            self.assertIn("gave up", self.will.ask("/play/api/%d" % gid)[1]["status"], kind)
            self.assertEqual((self.maya.ask("/play/api/%d/leave" % gid, {})[0], self.maya.ask("/play/api/%d/leave" % gid, {})[1]["error"]), (409, "over"), kind)
            self.assertEqual(self.listed(mine, gid)["leave"], None, kind)
            # …and Will's Kindle sees his win
            seen = self.sees(kind, self.will_id, gid)[0]
            self.assertEqual((seen["broken"], seen.get("over", "true")), ("false", "true"), kind)
            if kind == "wordguess":
                self.assertTrue(seen["status"].startswith("Maya gave up."), seen["status"])
            else:
                self.assertEqual(seen["winner"], "1", kind)  # (theirs: seat 1 as each room counts it)

    def test_five_letters_after_your_own_guesses(self):
        """Finished and waiting on the other: the game has no Give up for that, and Leave game still forfeits."""
        gid = self.will.ask("/play/api/start", {"kind": "wordguess"})[1]["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "crane"})
        joined = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        self.maya.ask("/play/api/%d/word" % gid, {"after": joined["seq"], "word": "robot"})
        seq = self.maya.ask("/play/api/%d" % gid)[1]["seq"]
        state = self.maya.ask("/play/api/%d/guess" % gid, {"after": seq, "word": "crane"})[1]
        self.assertEqual((state["done"], state["may_resign"], state["leave"]["how"], state["leave"]["to"]), ("won", False, "forfeit", self.will_id))
        self.assertEqual(self.maya.ask("/play/api/%d/resign" % gid, {"after": state["seq"]})[1]["error"], "bad_move")
        status, state = self.maya.ask("/play/api/%d/leave" % gid, {})
        self.assertEqual((status, state["left"], state["state"]), (200, "forfeit", "over"))
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": self.will_id, "resigned": self.maya_id})
        for me, said in ((self.will_id, "Maya gave up."), (self.maya_id, "You gave up.")):
            seen = self.sees("wordguess", me, gid)[0]
            self.assertEqual((seen["over"], seen["status"][:len(said)], seen["broken"]), ("true", said, "false"))

    def test_hangman(self):
        # whoever chose the word leaves: it ends for everyone, and nobody wins
        gid = self.will.ask("/play/api/start", {"kind": "hangman"})[1]["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "teapot"})
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["leave"],
                         {"how": "end", "to": None, "heir": None, "said": "You forfeit the game, and it ends for everyone: nobody wins."})
        status, state = self.will.ask("/play/api/%d/leave" % gid, {})
        self.assertEqual((status, state["left"], state["state"], state["status"]), (200, "end", "over", "You gave up. The word was TEAPOT."))
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": 0, "resigned": self.will_id})
        self.assertEqual(self.sees("hangman", self.maya_id, gid)[0]["over"], "true")
        # the only guesser leaves: the chooser wins
        gid = self.will.ask("/play/api/start", {"kind": "hangman"})[1]["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "teapot"})
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.assertEqual(self.maya.ask("/play/api/%d" % gid)[1]["leave"], {"how": "forfeit", "to": self.will_id, "heir": None, "said": "You forfeit the game, and will wins."})
        self.assertEqual(self.maya.ask("/play/api/%d/leave" % gid, {})[1]["left"], "forfeit")
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": self.will_id, "resigned": self.maya_id})
        # one guesser of two leaves on her turn: she's out of it, the turn passes, and the other guesses on to the end
        gid = self.will.ask("/play/api/start", {"kind": "hangman", "invite": [self.maya_id, self.sam_id]})[1]["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "oxo"})
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.sam.ask("/play/api/%d/join" % gid, {})
        self.will.ask("/play/api/%d" % gid)  # (his page gives the first guesser her turn, as his Kindle would)
        self.assertEqual(self.hub.games.game(gid)["turn"], self.maya_id)
        state = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["may_resign"], state["leave"]), (False, {"how": "out", "to": None, "heir": None, "said": "You forfeit the game. It goes on without you."}))
        self.assertEqual(self.maya.ask("/play/api/%d/move" % gid, {"after": state["seq"], "letter": "Z"})[0], 200)   # (a wrong letter; Sam's go)
        self.assertEqual(self.sam.ask("/play/api/%d/move" % gid, {"after": self.sam.ask("/play/api/%d" % gid)[1]["seq"], "letter": "Q"})[0], 200)
        self.assertEqual(self.hub.games.game(gid)["turn"], self.maya_id)
        status, gone = self.maya.ask("/play/api/%d/leave" % gid, {})
        self.assertEqual((status, gone), (200, {"left": "out", "gone": True}))
        game = self.hub.games.game(gid)
        self.assertEqual((game["state"], game["players"], game["turn"], game["by"]), ("playing", [self.will_id, self.sam_id], self.sam_id, self.will_id))
        self.assertEqual((self.events(gid)[-1]["kind"], self.events(gid)[-1]["by"], self.events(gid)[-1]["body"]), ("left", self.maya_id, {"who": self.maya_id}))
        self.assertEqual((self.maya.ask("/play/api/%d" % gid)[0], gid in self.rooms(self.maya, "hangman")), (404, False))
        state = self.sam.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["status"], state["wrong"], state["lines"][-1]["text"], [p["name"] for p in state["players"]]),
                         ("Your turn: guess a letter.", "ZQ", "Maya left the game.", ["will", "sam"]))
        # (Sam is the only guesser now: his leaving would be a forfeit)
        self.assertEqual((state["may_resign"], state["leave"]["how"]), (True, "forfeit"))
        for me in (self.will_id, self.sam_id):
            seen, lines = self.sees("hangman", me, gid)
            self.assertEqual((seen["players"], seen["next"], seen["tried"], seen["misses"], seen["broken"]),
                             ("%d,%d" % (self.will_id, self.sam_id), str(self.sam_id), "ZQ", "2", "false"))
            self.assertEqual(seen["my_turn"], "true" if me == self.sam_id else "false")
            self.assertIn("Maya left the game.", lines)
        for letter in "OX":
            state = self.sam.ask("/play/api/%d/move" % gid, {"after": self.sam.ask("/play/api/%d" % gid)[1]["seq"], "letter": letter})[1]
        self.assertEqual((state["status"], self.hub.games.game(gid)["result"]["winner"]), ("You finished the word. You win! The word was OXO.", self.sam_id))
        # leaving when it isn't your turn leaves the turn where it was; before there's a word there's nothing to forfeit
        gid = self.will.ask("/play/api/start", {"kind": "hangman", "invite": [self.maya_id, self.sam_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.sam.ask("/play/api/%d/join" % gid, {})
        self.assertEqual(self.sam.ask("/play/api/%d" % gid)[1]["leave"],
                         {"how": "room", "to": None, "heir": None, "said": "It hasn't begun, so there's nothing to forfeit: you just leave it."})
        self.will.ask("/play/api/%d/word" % gid, {"after": self.will.ask("/play/api/%d" % gid)[1]["seq"], "word": "oxo"})
        self.will.ask("/play/api/%d" % gid)
        self.assertEqual((self.hub.games.game(gid)["turn"], self.sam.ask("/play/api/%d" % gid)[1]["leave"]["how"]), (self.maya_id, "out"))
        self.assertEqual(self.sam.ask("/play/api/%d/leave" % gid, {})[1], {"left": "out", "gone": True})
        game = self.hub.games.game(gid)
        self.assertEqual((game["players"], game["turn"]), ([self.will_id, self.maya_id], self.maya_id))
        self.assertEqual(self.maya.ask("/play/api/%d/move" % gid, {"after": game["seq"], "letter": "O"})[0], 200)


    def test_with_more_playing_it_goes_on_and_comes_off_your_lists(self):
        self.hub.play_words = {"words": frozenset(WORDS), "src": None}
        words = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False)
        words.write("\n".join(WORDS) + "\n")
        words.close()
        self.addCleanup(os.unlink, words.name)
        hers = self.kindle(self.maya.cookie and self.maya or None)
        out = {"how": "out", "to": None, "heir": None, "said": "You forfeit the game. It goes on without you."}

        def table(kind):
            gid = self.will.ask("/play/api/start", {"kind": kind, "invite": [self.maya_id, self.sam_id]})[1]["id"]
            self.maya.ask("/play/api/%d/join" % gid, {})
            self.sam.ask("/play/api/%d/join" % gid, {})
            for who in (self.will, self.maya, self.sam):
                who.ask("/play/api/%d" % gid)  # (Word Tiles: each draws their seven, as a Kindle opening the room does)
            return gid

        for kind in ("wordtiles", "fivedice"):
            # three at it, Will's turn: Maya leaves. She's out, it's off her lists, and it goes on with the other two
            gid = table(kind)
            self.assertEqual((self.hub.games.game(gid)["turn"], self.rooms(self.maya, kind)[gid]["leave"], self.listed(hers, gid)["leave"]), (self.will_id, out, out), kind)
            going = self.hub.games.person_stats(self.maya_id)["online"]["going"]
            status, state = self.maya.ask("/play/api/%d/leave" % gid, {})
            self.assertEqual((status, state["left"], state["state"], state["leave"], state["may_resign"]), (200, "out", "playing", None, False), kind)
            game = self.hub.games.game(gid)
            self.assertEqual((game["state"], game["players"], game["turn"]), ("playing", [self.will_id, self.maya_id, self.sam_id], self.will_id), kind)
            self.assertEqual((gid in self.rooms(self.maya, kind), self.listed(hers, gid), gid in self.rooms(self.will, kind), gid in self.rooms(self.sam, kind)),
                             (False, None, True, True), kind)
            self.assertEqual(self.hub.games.person_stats(self.maya_id)["online"]["going"], going - 1, kind)
            self.assertEqual((self.maya.ask("/play/api/%d/leave" % gid, {})[0], self.maya.ask("/play/api/%d/leave" % gid, {})[1]["error"]), (404, "not_found"), kind)
            # (the others see that she gave up, and her turn is passed over)
            theirs = self.sam.ask("/play/api/%d" % gid)[1]
            if kind == "wordtiles":
                self.assertEqual(([s["out"] for s in theirs["scores"]], theirs["lines"][-1]["text"]), ([False, True, False], "Maya gave up."))
                seq = self.will.ask("/play/api/%d" % gid)[1]["seq"]
                self.assertEqual(self.will.ask("/play/api/%d/pass" % gid, {"after": seq})[0], 200)
            else:
                self.assertEqual(([s["out"] for s in theirs["table"]["seats"]], theirs["table"]["note"]), ([False, True, False], "Maya gave up."))
                view = self.will.ask("/play/api/%d/act" % gid, {"act": "roll"})[1]["table"]
                cell = [c["act"] for a in view["areas"] if a["type"] == "sheet" for row in a["rows"] for c in row["cells"] if c.get("act")][0]
                self.assertEqual(self.will.ask("/play/api/%d/act" % gid, {"act": cell})[0], 200)
            self.assertEqual(self.hub.games.game(gid)["turn"], self.sam_id, kind)
            # two left: now leaving is a forfeit, and the other of the two wins
            forfeit = {"how": "forfeit", "to": self.will_id, "heir": None, "said": "You forfeit the game, and will wins."}
            self.assertEqual(self.rooms(self.sam, kind)[gid]["leave"], forfeit, kind)
            status, state = self.sam.ask("/play/api/%d/leave" % gid, {})
            self.assertEqual((status, state["left"], state["state"]), (200, "forfeit", "over"), kind)
            self.assertEqual(self.hub.games.game(gid)["result"]["winner"], self.will_id, kind)
            if kind == "wordtiles":
                seen = self.sees(kind, self.will_id, gid, words.name)[0]
                self.assertEqual((seen["winner"], seen["broken"]), (str(self.will_id), "false"))
            # a game she gave up in from its own page (Give up) is still on her lists: Leave game takes it off
            gid = table(kind)
            seq = self.maya.ask("/play/api/%d" % gid)[1]["seq"]
            self.assertEqual(self.maya.ask("/play/api/%d/resign" % gid, {"after": seq})[0], 200, kind)
            off = {"how": "off", "to": None, "heir": None, "said": "You gave up in it already. It comes off your list of games."}
            state = self.maya.ask("/play/api/%d" % gid)[1]
            self.assertEqual((self.rooms(self.maya, kind)[gid]["leave"], state["leave"], state["may_resign"]), (off, off, False), kind)
            # (Give up a second time is refused. In Word Tiles it used to end the game for the two still playing)
            again = self.maya.ask("/play/api/%d/resign" % gid, {"after": state["seq"]})
            self.assertEqual((again[0], again[1]["error"], again[1]["why"][:16], self.hub.games.game(gid)["state"]), (409, "out", "You gave up this", "playing"), kind)
            before = self.hub.games.game(gid)["seq"]
            status, state = self.maya.ask("/play/api/%d/leave" % gid, {})
            self.assertEqual((status, state["left"], state["leave"], self.hub.games.game(gid)["seq"]), (200, "off", None, before), kind)
            self.assertEqual((gid in self.rooms(self.maya, kind), self.listed(hers, gid), gid in self.rooms(self.will, kind)), (False, None, True), kind)
            # leaving on your own turn passes the turn on
            gid = table(kind)
            status, state = self.will.ask("/play/api/%d/leave" % gid, {})
            game = self.hub.games.game(gid)
            self.assertEqual((status, state["left"], game["state"], game["turn"], game["by"]), (200, "out", "playing", self.maya_id, self.will_id), kind)
            self.assertFalse(gid in self.rooms(self.will, kind), kind)

    def test_rooms_bingo_and_a_table_that_has_not_begun(self):
        nothing = "It hasn't begun, so there's nothing to forfeit: you just leave it."
        gid = self.will.ask("/play/api/start", {"kind": "bingo", "invite": [self.maya_id, self.sam_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.sam.ask("/play/api/%d/join" % gid, {})
        # before the first ball there's nothing to forfeit; whoever made the room is told who it passes to
        self.assertEqual(self.sam.ask("/play/api/%d" % gid)[1]["leave"], {"how": "room", "to": None, "heir": None, "said": nothing})
        self.assertEqual(self.rooms(self.will, "bingo")[gid]["leave"],
                         {"how": "room", "to": None, "heir": self.maya_id, "said": nothing + " You made it, so it passes to Maya."})
        status, gone = self.will.ask("/play/api/%d/leave" % gid, {})
        self.assertEqual((status, gone), (200, {"left": "room", "gone": True}))
        game = self.hub.games.game(gid)
        self.assertEqual((game["players"], game["by"], game["state"]), ([self.maya_id, self.sam_id], self.maya_id, "playing"))
        self.assertEqual(self.events(gid)[-1]["body"], {"who": self.will_id, "by": self.maya_id})
        self.assertEqual((gid in self.rooms(self.will, "bingo"), self.will.ask("/play/api/%d" % gid)[1].get("can_join")), (False, None))
        # the room is Maya's now: its call time and closing it are hers, on her page and her Kindle
        mine, theirs = self.maya.ask("/play/api/%d" % gid)[1], self.sam.ask("/play/api/%d" % gid)[1]
        self.assertEqual((bool(mine["every_choices"]), mine["may_close"], theirs["every_choices"], theirs["may_close"]), (True, True, [], False))
        self.assertEqual(([l["text"] for l in mine["lines"]], [l["text"] for l in theirs["lines"]]),
                         (["will left the room.", "The room is yours now: its call time, and closing it."], ["will left the room.", "The room is Maya's now."]))
        for me in (self.maya_id, self.sam_id):
            seen, lines = self.sees("bingo", me, gid)
            self.assertEqual((seen["players"], seen["by"], seen["may_pace"]), ("%d,%d" % (self.maya_id, self.sam_id), str(self.maya_id), "true" if me == self.maya_id else "false"))
            self.assertEqual(lines, ["P%d joined." % self.sam_id if me == self.maya_id else "P%d joined." % self.maya_id] and lines)
            self.assertIn("will left the room.", lines)
            self.assertIn("The room is yours now." if me == self.maya_id else "The room is Maya's now.", lines)
        # both ready: the hub calls, in Maya's name now; and goes on calling by itself
        for who in (self.maya, self.sam):
            who.ask("/play/api/%d/ready" % gid, {"after": who.ask("/play/api/%d" % gid)[1]["seq"]})
        draws = [e for e in self.events(gid) if e["kind"] == "draw"]
        self.assertEqual([e["by"] for e in draws], [self.maya_id])
        self.assertTrue(self.hub.games.auto(gid, now=time.time() + 60))
        self.assertEqual(len([e for e in self.events(gid) if e["kind"] == "draw"]), 2)
        # once balls are called, leaving forfeits: Sam's out, and the room goes on for Maya alone
        self.assertEqual(self.sam.ask("/play/api/%d" % gid)[1]["leave"], {"how": "out", "to": None, "heir": None, "said": "You forfeit the game. It goes on without you."})
        self.assertEqual(self.sam.ask("/play/api/%d/leave" % gid, {})[1], {"left": "out", "gone": True})
        mine = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((mine["state"], [p["name"] for p in mine["players"]], mine["leave"]["how"], mine["lines"][-1]["text"]), ("playing", ["Maya"], "close", "sam left the room."))
        # (alone, and hers: her list has Close game alone; leaving closes it)
        self.assertEqual((self.rooms(self.maya, "bingo")[gid]["may_close"], self.maya.ask("/play/api/%d/leave" % gid, {})[1]["left"]), (True, "close"))
        self.assertEqual(self.hub.games.game(gid)["result"], {"by": self.maya_id, "closed": True})

        # the one the room waited on leaves: everyone left is ready, so the calling starts
        gid = self.will.ask("/play/api/start", {"kind": "bingo", "invite": [self.maya_id, self.sam_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.sam.ask("/play/api/%d/join" % gid, {})
        for who in (self.will, self.sam):
            who.ask("/play/api/%d/ready" % gid, {"after": who.ask("/play/api/%d" % gid)[1]["seq"]})
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["calls"], [])
        self.assertEqual(self.maya.ask("/play/api/%d/leave" % gid, {})[1], {"left": "room", "gone": True})
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((len(state["calls"]), state["readying"]), (1, False))

        # an open room: whoever left can come back, and needn't say Ready again
        gid = self.will.ask("/play/api/start", {"kind": "bingo"})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.sam.ask("/play/api/%d/join" % gid, {})
        self.maya.ask("/play/api/%d/ready" % gid, {"after": self.maya.ask("/play/api/%d" % gid)[1]["seq"]})
        self.assertEqual(self.maya.ask("/play/api/%d/leave" % gid, {})[1], {"left": "room", "gone": True})
        self.assertEqual((self.rooms(self.maya, "bingo")[gid]["can_join"], self.rooms(self.maya, "bingo")[gid]["leave"]), (True, None))
        back = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        self.assertEqual((back["can_ready"], [p["name"] for p in back["ready"]], self.hub.games.game(gid)["players"]),
                         (False, ["Maya"], [self.will_id, self.sam_id, self.maya_id]))
        seen = self.sees("bingo", self.sam_id, gid)[0]
        self.assertEqual((seen["players"], seen["ready"]), (",".join(map(str, sorted([self.will_id, self.sam_id, self.maya_id]))), str(self.maya_id)))

        # a room passes to someone with a Kindle before a guest with a link; to a guest when there's nobody else
        gid = self.will.ask("/play/api/start", {"kind": "bingo", "invite": [self.sam_id], "extra": 1})[1]["id"]
        token = self.will.ask("/play/api/%d/guest" % gid, {"name": "Grandma"})[1]["path"].split("#", 1)[1]
        headers = {"X-GZ-Guest-Link": token, "Content-Type": "application/json"}
        guest = Client(self.port, self.hub.config.prefix)
        self.assertEqual(guest.request("POST", "/play/guest/api/%d/join" % gid, body={}, headers=headers)[0], 200)
        self.sam.ask("/play/api/%d/join" % gid, {})
        grandma = self.hub.games.game(gid)["players"][1]
        self.assertEqual((self.hub.db.is_guest(grandma), self.will.ask("/play/api/%d" % gid)[1]["leave"]["heir"]), (True, self.sam_id))
        self.will.ask("/play/api/%d/leave" % gid, {})
        self.assertEqual((self.hub.games.game(gid)["by"], self.sam.ask("/play/api/%d" % gid)[1]["leave"]["heir"]), (self.sam_id, grandma))
        self.sam.ask("/play/api/%d/leave" % gid, {})
        self.assertEqual((self.hub.games.game(gid)["by"], self.hub.games.game(gid)["players"]), (grandma, [grandma]))
        # (the guest, alone in it: leaving closes it, from the guest's own page)
        status, text, _h = guest.request("GET", "/play/guest/api/%d" % gid, headers={"X-GZ-Guest-Link": token})
        self.assertEqual((status, json.loads(text)["leave"]["how"], json.loads(text)["may_close"]), (200, "close", False))
        status, text, _h = guest.request("POST", "/play/guest/api/%d/leave" % gid, body={}, headers=headers)
        self.assertEqual((status, json.loads(text)["left"], self.hub.games.game(gid)["state"]), (200, "close", "over"))

        # a table that hasn't been dealt: just out of it; its maker's leaving passes it on, to start sooner or close
        gid = self.will.ask("/play/api/start", {"kind": "fivedice", "invite": [self.maya_id, self.sam_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.assertEqual((self.maya.ask("/play/api/%d" % gid)[1]["leave"], self.will.ask("/play/api/%d" % gid)[1]["leave"]),
                         ({"how": "room", "to": None, "heir": None, "said": nothing},
                          {"how": "room", "to": None, "heir": self.maya_id, "said": nothing + " You made it, so it passes to Maya."}))
        self.assertEqual(self.will.ask("/play/api/%d/leave" % gid, {})[1], {"left": "room", "gone": True})
        game = self.hub.games.game(gid)
        self.assertEqual((game["players"], game["by"], game["invited"], game["seats"]), ([self.maya_id], self.maya_id, [self.sam_id], 3))
        table = self.sam.ask("/play/api/%d/join" % gid, {})[1]["table"]
        # (Will's seat is free again; nobody's asked to it, and the table isn't open: a seat for a code)
        self.assertEqual((table["state"], table["status"]), ("lobby", "Waiting for 1 more with the game's code. Maya can start it sooner."))
        self.assertEqual(self.sam.ask("/play/api/%d/act" % gid, {"act": "start"})[1]["error"], "not_maker")
        started = self.maya.ask("/play/api/%d/act" % gid, {"act": "start"})[1]
        self.assertEqual((started["table"]["state"], self.hub.games.game(gid)["players"], started["leave"]["how"], started["leave"]["to"]),
                         ("playing", [self.maya_id, self.sam_id], "forfeit", self.sam_id))
        self.assertEqual(self.maya.ask("/play/api/%d/leave" % gid, {})[1]["left"], "forfeit")
        self.assertEqual(self.hub.games.game(gid)["result"]["winner"], self.sam_id)

    def test_every_game_from_every_seat(self):
        """Each game with people, with two and (where it takes them) three in it, left by each player in turn: what
        the hub says leaving would be is what happens, the game is whole afterwards for everyone still in it, its
        maker is one of its players, and it's never the turn of someone who's gone."""
        self.hub.play_words = {"words": frozenset(WORDS), "src": None}
        words = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False)
        words.write("\n".join(WORDS) + "\n")
        words.close()
        self.addCleanup(os.unlink, words.name)
        people = [(self.will, self.will_id), (self.maya, self.maya_id), (self.sam, self.sam_id)]
        g, tried = self.hub.games, 0
        for kind, n in (("mancala", 2), ("mosaic", 2), ("battleship", 2), ("wordguess", 2), ("hangman", 2), ("hangman", 3), ("wordtiles", 2), ("wordtiles", 3),
                        ("bingo", 2), ("bingo", 3), ("fivedice", 2), ("fivedice", 3), ("fourinarow", 2)):
            for begun in (False, True):
                for leaver in range(n):
                    gid = self.will.ask("/play/api/start", {"kind": kind, "invite": [p[1] for p in people[1:n]]})[1]["id"]
                    for who, _id in people[1:n]:
                        self.assertEqual(who.ask("/play/api/%d/join" % gid, {})[0], 200, kind)
                    if begun:
                        # (as far as a game gets by being looked at, and a little further: a word chosen, everyone
                        # ready, a first go taken)
                        if kind == "hangman":
                            self.will.ask("/play/api/%d/word" % gid, {"after": g.game(gid)["seq"], "word": "teapot"})
                        if kind == "wordguess":
                            for who, word in ((self.will, "crane"), (self.maya, "robot")):
                                who.ask("/play/api/%d/word" % gid, {"after": who.ask("/play/api/%d" % gid)[1]["seq"], "word": word})
                        if kind == "bingo":
                            for who, _id in people[:n]:
                                who.ask("/play/api/%d/ready" % gid, {"after": who.ask("/play/api/%d" % gid)[1]["seq"]})
                        for who, _id in people[:n]:
                            who.ask("/play/api/%d" % gid)
                        if kind == "wordtiles":
                            self.assertEqual(self.will.ask("/play/api/%d/pass" % gid, {"after": g.game(gid)["seq"]})[0], 200)
                        if kind == "hangman":
                            first = next(who for who, uid in people if uid == g.game(gid)["turn"])
                            self.assertEqual(first.ask("/play/api/%d/move" % gid, {"after": g.game(gid)["seq"], "letter": "Z"})[0], 200)
                    who, me = people[leaver]
                    game = g.game(gid)
                    plan = play.leave_plan(self.hub, game, me)
                    label = "%s with %d, %s, seat %d: %r" % (kind, n, "begun" if begun else "just joined", leaver, plan)
                    self.assertIsNotNone(plan, label)
                    if kind == "bingo":
                        expected = "out" if begun else "room"
                    elif kind == "hangman":
                        expected = "end" if leaver == 0 else "forfeit" if n == 2 else "out" if begun else "room"
                    else:
                        expected = "forfeit" if n == 2 else "out"
                    self.assertEqual(plan["how"], expected, label)
                    self.assertEqual(who.ask("/play/api/%d" % gid)[1]["leave"]["how"], plan["how"], label)
                    status, said = who.ask("/play/api/%d/leave" % gid, {})
                    self.assertEqual((status, said.get("left")), (200, plan["how"]), label)
                    after, how = g.game(gid), plan["how"]
                    rest = [uid for uid in game["players"] if uid != me]
                    if how == "forfeit":
                        self.assertEqual((after["state"], after["result"].get("winner")), ("over", plan["to"]), label)
                        self.assertIn(plan["to"], rest, label)
                    elif how == "end":
                        self.assertEqual((after["state"], after["result"].get("winner"), kind), ("over", 0, "hangman"), label)
                    elif how in ("out", "room"):
                        self.assertEqual(after["state"], "playing", label)
                        self.assertTrue(me not in after["players"] or gid in g.hidden(me), label)
                        self.assertFalse(any(x["id"] == gid and me in x["players"] for x in g.mine(me)), label)
                    else:
                        self.fail(label)
                    # whoever's left: the maker is one of them, it isn't the turn of whoever went, and the game is whole
                    self.assertIn(after["by"], after["players"], label)
                    self.assertEqual(after["by"], plan.get("heir") if plan.get("heir") is not None else game["by"], label)
                    if after["state"] != "over":
                        self.assertNotEqual(after["turn"], me, label)
                        self.assertTrue(after["turn"] is None or after["turn"] in after["players"], label)
                    for other, uid in people[:n]:
                        if uid == me:
                            continue
                        status, state = other.ask("/play/api/%d" % gid)
                        self.assertEqual((status, state.get("broken", False)), (200, False), label)
                        self.assertEqual(state["leave"] is None, after["state"] == "over", label)
                        if kind in ("mancala", "mosaic", "battleship", "wordguess", "hangman", "wordtiles", "bingo"):
                            seen = self.sees(kind, uid, gid, words.name if kind == "wordtiles" else None)[0]
                            self.assertEqual(seen["broken"], "false", label)
                    # (out of the way of the next one: a person may have only so many games going)
                    if after["state"] != "over":
                        g.close(gid, after["by"])
                    tried += 1
        self.assertEqual(tried, 2 * (9 * 2 + 4 * 3))

    def test_who_can_from_where_and_what_the_hub_notes(self):
        mine = self.kindle()
        gid = self.will.ask("/play/api/start", {"kind": "mancala", "invite": [self.maya_id]})[1]["id"]
        # asked and not in it yet: there's nothing to leave (No thanks is theirs); nor for someone who can't see it
        self.assertEqual((self.rooms(self.maya, "mancala")[gid]["leave"], self.maya.ask("/play/api/%d" % gid)[1]["leave"]), (None, None))
        self.assertEqual((self.maya.ask("/play/api/%d/leave" % gid, {})[0], self.sam.ask("/play/api/%d/leave" % gid, {})[0]), (404, 404))
        self.assertEqual(self.hub.games.game(gid)["state"], "playing")
        # the page's token is needed, as for any change
        bare = Browser(self.port, self.hub.config.prefix, "wrong")
        bare.cookie = self.will.cookie
        self.assertEqual(bare.ask("/play/api/%d/leave" % gid, {})[0], 403)
        self.maya.ask("/play/api/%d/join" % gid, {})
        # from a Kindle: POST /api/v1/games/<id>/leave
        status, left = mine("/api/v1/games/%d/leave" % gid, {"leave": True})
        self.assertEqual((status, left["left"], left["game"]["state"], left["game"]["result"]), (200, "forfeit", "over", {"winner": self.maya_id, "resigned": self.will_id}))
        self.assertEqual(mine("/api/v1/games/%d/leave" % gid, {"leave": True}), (409, {"error": "over"}))
        self.assertEqual(mine("/api/v1/games/%d/leave" % 99999, {"leave": True})[0], 404)
        # a device can't put the hub's own `left` on a game's list
        other = self.will.ask("/play/api/start", {"kind": "bingo"})[1]["id"]
        self.assertEqual(mine("/api/v1/games/%d/events" % other, {"kind": "left", "body": {"who": self.will_id}}), (400, {"error": "bad_kind"}))
        # an open game someone can see but isn't in: nothing to leave
        self.assertEqual((self.maya.ask("/play/api/%d/leave" % other, {})[0], self.hub.games.game(other)["state"]), (404, "playing"))
        # a challenge has no leaving (each plays it alone; its maker can close it)
        status, made = self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": [self.maya_id]})
        self.assertEqual((status, self.hub.games.game(made["id"])["kind"]), (200, "challenge"))
        self.assertEqual((self.listed(mine, made["id"])["leave"], mine("/api/v1/games/%d/leave" % made["id"], {"leave": True}), self.hub.games.game(made["id"])["state"]),
                         (None, (404, {"error": "not_found"}), "playing"))
        # what the hub's activity log keeps: who left what, from where
        gid = self.maya.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        self.will.ask("/play/api/%d/join" % gid, {})
        self.maya.ask("/play/api/%d/leave" % gid, {})
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertTrue("Maya left a game of Mancala (game %d) from their Play page." % gid in said, said[:4])
        self.assertTrue(any(t.startswith("will left a game of Mancala (game ") and t.endswith(") from a Kindle.") for t in said), said[:6])
        self.assertIn("play: game %d (mancala) left: forfeit" % gid, "\n".join(self.log))


class ChallengesOnThePage(PlayCase):
    """Challenges on the Play page (the owner, 2026-12-21: "make sure all new games and modes are playable on the web
    ui"): made from a puzzle's card, played on the player's own copy of the puzzle (the one a Kindle makes from the
    same setup: BoardGames.test_a_challenges_puzzle_is_the_kindles), timed and ranked as a Kindle's."""

    def card(self, who, kind):
        return next(c for c in who.ask("/play/api/board")[1]["games"] if c["kind"] == kind)

    def copy(self, gid, who_id):
        """A player's copy of the challenge's puzzle (made from the setup until their first move keeps it)."""
        from gzhub import challenges
        return challenges.mine(self.hub.db, self.hub.games.game(gid), who_id, play.game_lists(self.hub))[0]["record"]

    def test_computer_time_trial(self):
        from gzhub import challenges
        self.assertEqual(set(challenges.GAMES), set(challenges.PACE))
        status, data = self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": [], "computer": True})
        self.assertEqual(status, 200, data)
        g = self.hub.games
        game = g.game(data["id"])
        self.assertFalse(game["open"])
        self.assertEqual(g.results_of(game["id"])[game["players"][1]]["d"], 600)
        g.add_event(game["id"], self.will_id, None, "result", {"done": True, "d": 590, "h": 1})
        self.assertEqual(g.settle(game["id"])["result"]["winner"], game["players"][1])

    def test_a_sudoku_challenge_from_start_to_ranking(self):
        from gzhub import challenges
        # nobody ticked, a kind that isn't a puzzle, and then Will challenges Maya
        self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": []})[1]["error"], "nobody_asked")
        self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "chess", "invite": [self.maya_id]})[0], 400)
        self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": [self.will_id]})[0], 400)
        # (as many as a Kindle asks, and no more; the people to tick are the hub's)
        self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": list(range(1000, 1001 + challenges.MAX_ASKED))})[1]["error"], "too_many_people")
        people = self.will.ask("/play/api/people?kind=challenge")[1]
        self.assertEqual((people["max"], [p["name"] for p in people["people"]]), (7, ["Maya"]))
        status, made = self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": [self.maya_id]})
        self.assertEqual(status, 200, made)
        gid = made["id"]
        game = self.hub.games.game(gid)
        self.assertEqual((game["kind"], game["setup"]["game"], game["setup"]["v"], game["setup"]["seats"], game["invited"], game["players"]),
                         ("challenge", "sudoku", 2, 2, [self.maya_id], [self.will_id]))
        self.assertRegex(game["setup"]["spec"]["seed"], r"^\d+:\d+$")
        # the board: on the Sudoku's card, an invite for Maya, Will's go
        hers, his = self.card(self.maya, "sudoku"), self.card(self.will, "sudoku")
        self.assertEqual((hers["badge"], [(c["id"], c["invited"], c["my_turn"], c["who"]) for c in hers["challenges"]], hers["can_challenge"]),
                         ("Invite", [(gid, True, False, "will")], True))
        self.assertEqual((his["badge"], [(c["id"], c["invited"], c["my_turn"], c["who"], c["may_close"]) for c in his["challenges"]]),
                         ("Your turn", [(gid, False, True, "Maya", True)]))
        board = self.maya.ask("/play/api/board")[1]
        self.assertEqual((board["friends"]["invites"], board["friends"]["names"]), (1, ["Sudoku"]))
        self.assertEqual([c["kind"] for c in board["games"] if c.get("can_challenge")], [k for k in gameboard.GAMES if k in challenges.GAMES])  # (every puzzle a Kindle challenges with)
        # its page: Maya is asked; she says yes and gets the puzzle, the same one Will has
        page = self.maya.get("/play/challenge/%d" % gid)[1]
        self.assertTrue('data-solo="sudoku" data-challenge="%d"' % gid in page, "the challenge's page is drawn as its puzzle's")
        self.assertEqual(self.maya.get("/play/challenge/99999")[0], 404)
        asked = self.maya.ask("/play/api/challenge/%d" % gid)[1]
        self.assertEqual((asked["game"], asked["title"], asked["challenge"]["asked"], asked["challenge"]["status"]),
                         (None, "Sudoku challenge", True, "will challenges you: Sudoku. The same puzzle for each of you. Fastest wins."))
        status, hers = self.maya.ask("/play/api/challenge/%d/join" % gid, {})
        his = self.will.ask("/play/api/challenge/%d" % gid)[1]
        self.assertEqual((status, hers["game"]["given"], hers["game"]["done"], hers["challenge"]["with"]), (200, his["game"]["given"], False, ["will"]))
        self.assertEqual(81 - hers["game"]["given"].count("0"), 81 - puzzles.sudoku("challenge:" + game["setup"]["spec"]["seed"], 34)["given"].count("0"))  # (always Normal)
        self.assertEqual(hers["challenge"]["status"], "The same puzzle for each of you: fastest wins. The clock starts with your first move, and using Check counts as 30 seconds more.")
        # (while she's at the puzzle there are no results on her page: as on a Kindle, they're hers to see once she's finished)
        self.assertEqual((hers["challenge"]["results"], hers["challenge"]["standings"], hers["challenge"]["waiting"]), (False, [], []))
        # nothing of it is in the record her Kindles share, and there's no new one of a challenge
        self.assertEqual(solo.read(self.hub.db, self.maya_id)[0], {})
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/new" % gid, {})[0], 404)
        # Maya checks once (a help), then writes every number; Will just writes them
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/check" % gid, {})[1]["result"], {"wrong": []})
        answer = self.copy(gid, self.maya_id)["play"]["sudoku"]["sudoku"]["answer"]
        blanks = [i + 1 for i in range(81) if hers["game"]["given"][i] == "0"]
        for who in (self.maya, self.will):
            for n, i in enumerate(blanks):
                status, state = who.ask("/play/api/challenge/%d/set" % gid, {"i": i, "v": int(answer[i - 1])})
                self.assertEqual(status, 200, state)
                if who is self.maya and n == 0:
                    # (each on their own copy: Will's is as it was)
                    self.assertEqual(self.will.ask("/play/api/challenge/%d" % gid)[1]["game"]["fill"], his["game"]["given"])
            if who is self.maya:
                # (her finished sudoku stays on the page to look at; it isn't hers to play any more)
                self.assertEqual((state["result"]["sent"]["done"], state["result"]["sent"]["h"], state["game"]["done"], state["game"]["fill"], state["challenge"]["live"],
                                  state["challenge"]["sent"], state["challenge"]["over"]), (True, 1, True, answer, False, True, False))
                self.assertRegex(state["challenge"]["status"], r"^Your time: 0:0\d\. You'll see who won once everyone has finished\.$")
                self.assertEqual((state["challenge"]["results"], state["challenge"]["waiting"], [r["me"] for r in state["challenge"]["standings"]]), (True, ["will"], [True]))
                self.assertEqual(self.will.ask("/play/api/challenge/%d" % gid)[1]["challenge"]["standings"], [])  # (Will's still playing: not her time)
                self.assertEqual(self.maya.ask("/play/api/challenge/%d/set" % gid, {"i": blanks[0], "v": 1})[1]["error"], "done_already")
        # both in: the hub settles it. Will took no help, Maya one (30 seconds): Will's
        over = self.hub.games.game(gid)
        self.assertEqual((over["state"], over["result"]["winner"], [(r["who"], r["h"], r["place"]) for r in over["result"]["ranking"]]),
                         ("over", self.will_id, [(self.will_id, 0, 1), (self.maya_id, 1, 2)]))
        self.assertEqual((state["challenge"]["status"], state["challenge"]["over"], [(r["name"], r["me"], r["place"], r["helps"]) for r in state["challenge"]["standings"]]),
                         ("You won!", True, [("will", True, 1, 0), ("Maya", False, 2, 1)]))
        self.assertEqual(self.maya.ask("/play/api/challenge/%d" % gid)[1]["challenge"]["status"], "will won.")
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/set" % gid, {"i": blanks[0], "v": 1})[1]["error"], "over")
        # the finished sudoku is in each one's history, as a Kindle records a challenge it finished; their own sudoku is untouched
        record = solo.read(self.hub.db, self.maya_id)[0]
        self.assertEqual(([(h["k"], h["src"], h.get("h")) for h in record["history"]], record.get("play", {}).get("sudoku")), ([("sudoku", "challenge", True)], None))
        self.assertEqual(self.card(self.maya, "sudoku")["challenges"], [])
        self.assertTrue(challenges.load(self.hub.db, gid, self.will_id) is not None and self.maya.ask("/play/api/solo/sudoku")[1]["game"] is None)

    def test_the_other_kinds_and_who_may(self):
        from gzhub import challenges
        # a word puzzle's challenge is made from the set you're playing: none yet
        self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "cross", "invite": [self.maya_id]})[1],
                         {"error": "no_theme", "why": challenges.WHY["no_theme"]})
        self.will.ask("/play/api/solo/cross/new", {"theme": "space"})
        gid = self.will.ask("/play/api/challenge/start", {"kind": "cross", "invite": [self.maya_id]})[1]["id"]
        setup = self.hub.games.game(gid)["setup"]
        self.assertEqual((setup["title"], len(setup["spec"]["entries"]) <= challenges.ENTRIES, setup["v"]), ("Space", True, 1))
        self.maya.ask("/play/api/challenge/%d/join" % gid, {})
        hers, his = self.maya.ask("/play/api/challenge/%d" % gid)[1], self.will.ask("/play/api/challenge/%d" % gid)[1]
        self.assertTrue(hers["game"] and hers["game"] == his["game"] and hers["theme"] == "Space", "the same crossword for both, on the theme Will was playing")
        # Five Letters: a wrong guess, then the word; and six wrong ones, which counts as not finished
        gid = self.will.ask("/play/api/challenge/start", {"kind": "wordguess", "invite": [self.maya_id]})[1]["id"]
        self.maya.ask("/play/api/challenge/%d/join" % gid, {})
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/guess" % gid, {"word": "zz"})[1]["error"], "short")
        answer = self.copy(gid, self.maya_id)["wordguess"]["game"]["answer"]
        wrong = [w for w in solo.data()["five_letters"] if w != answer][:6]
        self.maya.ask("/play/api/challenge/%d/guess" % gid, {"word": wrong[0]})
        state = self.maya.ask("/play/api/challenge/%d/guess" % gid, {"word": answer})[1]
        self.assertEqual((state["result"]["sent"]["done"], state["result"]["won"]), (True, True))
        for word in wrong:
            state = self.will.ask("/play/api/challenge/%d/guess" % gid, {"word": word})[1]
        self.assertEqual((state["result"]["sent"]["done"], state["challenge"]["over"], state["challenge"]["status"]), (False, True, "Maya won."))
        self.assertEqual(self.hub.games.game(gid)["result"]["winner"], self.maya_id)
        self.assertEqual([r["time"] is not None and r["done"] for r in state["challenge"]["standings"]], [True, False])
        # Pattern Tiles: a hint is a help; Triangles and the maze and the others open with a game to play
        gid = self.will.ask("/play/api/challenge/start", {"kind": "pattern", "invite": [self.maya_id]})[1]["id"]
        self.assertEqual(self.will.ask("/play/api/challenge/%d/hint" % gid, {})[1]["result"], {"none": True})  # (nothing to match yet: not a help)
        self.assertEqual(self.will.ask("/play/api/challenge/%d/choose" % gid, {"i": 1})[0], 200)
        self.assertTrue("tile" in self.will.ask("/play/api/challenge/%d/hint" % gid, {})[1]["result"])
        self.assertEqual(challenges.load(self.hub.db, gid, self.will_id)["helps"], 1)
        for kind in ("triangles", "maze", "words", "scramble"):
            if kind in challenges.THEMED:
                self.will.ask("/play/api/solo/%s/new" % kind, {"theme": "space"})
            status, made = self.will.ask("/play/api/challenge/start", {"kind": kind, "invite": [self.maya_id]})
            self.assertEqual(status, 200, (kind, made))
            self.assertTrue(self.will.ask("/play/api/challenge/%d" % made["id"])[1]["game"], kind)
        # one made from GZreader's word lists, on a hub that hasn't got them: not made here; one a Kindle made is shown
        # with who's in it, and says why it isn't played here
        self.hub.play_words = {"words": None, "src": None}
        self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "hive", "invite": [self.maya_id]})[1],
                         {"error": "lists", "why": challenges.WHY["lists"]})
        mj, _why = self.hub.games.create(self.will_id, "challenge", None, challenges.setup_for("square", {"seed": "1:2", "sig": "abc:def:ghi:jkl"}, 1),
                                          None, False, invite=[self.maya_id])
        state = self.will.ask("/play/api/challenge/%d" % mj["id"])[1]
        self.assertEqual((state["game"], state["challenge"]["live"], state["challenge"]["cant"], state["challenge"]["status"]),
                         (None, False, "lists", challenges.WHY["lists"]))
        self.assertEqual(self.will.ask("/play/api/challenge/%d/word" % mj["id"], {"word": "cat"})[1]["error"], "lists")
        # (…and with lists that deal another square than the one it was made with)
        self.hub.play_words = dict(real_lists(), src=None)
        state = self.will.ask("/play/api/challenge/%d" % mj["id"])[1]
        self.assertEqual((state["game"], state["challenge"]["cant"], state["challenge"]["status"]), (None, "lists_differ", challenges.WHY["lists_differ"]))
        # someone not in it sees nothing of it; someone asked says no; its maker closes it
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam = Client(self.port, self.hub.config.prefix)
        sam.post("/login", {"username": "sam", "password": "sam's long password"})
        sam = self.browser(sam)
        self.assertEqual((sam.ask("/play/api/challenge/%d" % mj["id"])[0], sam.get("/play/challenge/%d" % mj["id"])[0]), (404, 404))
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/close" % mj["id"], {})[1]["error"], "not_closer")
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/decline" % mj["id"], {}), (200, {"ok": True}))
        closed = self.will.ask("/play/api/challenge/%d/close" % mj["id"], {})[1]
        self.assertEqual((closed["challenge"]["closed"], closed["challenge"]["status"]), (True, "This challenge was closed on the hub. Nobody wins."))
        # a game that isn't a challenge isn't one here
        room = self.will.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        self.assertEqual(self.will.ask("/play/api/challenge/%d" % room)[0], 404)
        # only people with a place on the hub are asked: not a guest without a Kindle (their page has only the table
        # games they're asked to), nor someone who isn't there
        self.assertEqual(self.will.ask("/play/api/%d/guest" % room, {"name": "Grandma"})[0], 200)
        guest = self.hub.db.one("SELECT user_id FROM guests")["user_id"]
        for who in (guest, 99999):
            self.assertEqual(self.will.ask("/play/api/challenge/start", {"kind": "sudoku", "invite": [who]})[1]["error"], "bad_players")
        self.assertEqual([p["name"] for p in self.will.ask("/play/api/people?kind=challenge")[1]["people"] if not p["guest"]], ["Maya", "sam"])


    def test_mahjong_groups_the_hive_and_the_square(self):
        """The four dealt here with the Kindle's own numbers, played through on the page's API: timed and helped as a
        Kindle counts them, the finished game left to look at, and their trophy counts into the person's own record."""
        from gzhub import challenges
        self.hub.play_words = dict(real_lists(), src=None)

        def start(kind):
            status, made = self.will.ask("/play/api/challenge/start", {"kind": kind, "invite": [self.maya_id]})
            self.assertEqual(status, 200, (kind, made))
            self.assertEqual(self.maya.ask("/play/api/challenge/%d/join" % made["id"], {})[0], 200)
            return made["id"]

        def go(who, gid, part, body=None):
            status, state = who.ask("/play/api/challenge/%d/%s" % (gid, part), body or {})
            self.assertEqual(status, 200, (part, state))
            return state

        def sent(state):
            return (state["result"]["sent"]["done"], state["result"]["sent"]["h"])
        # Mahjong: on a layout, with its name; a hint and an undo are helps; the table cleared in the order it was dealt
        gid = start("mahjong")
        setup = self.hub.games.game(gid)["setup"]
        self.assertEqual((setup["title"], setup["v"]), (tilegames.LAYOUT_NAMES[setup["spec"]["layout"]], 1))
        his, hers = self.will.ask("/play/api/challenge/%d" % gid)[1], self.maya.ask("/play/api/challenge/%d" % gid)[1]
        self.assertTrue(his["game"]["tiles"] == hers["game"]["tiles"] and his["game"]["left"] == len(his["game"]["tiles"]) and his["challenge"]["live"])
        self.assertTrue(his["challenge"]["status"].endswith("and each hint, shuffle or undo counts as 30 seconds more."), his["challenge"]["status"])
        plan = self.copy(gid, self.will_id)["mahjong"]["game"]["plan"]
        self.assertTrue("pair" in go(self.will, gid, "hint")["result"])
        go(self.will, gid, "take", {"a": plan[0][0], "b": plan[0][1]})
        go(self.will, gid, "undo")
        for a, b in plan:
            state = go(self.will, gid, "take", {"a": a, "b": b})
        self.assertEqual((sent(state), state["game"]["over"], state["challenge"]["live"], state["challenge"]["sent"]), ((True, 2), True, False, True))
        for a, b in plan:
            state = go(self.maya, gid, "take", {"a": a, "b": b})
        self.assertEqual((sent(state), state["challenge"]["status"], self.hub.games.game(gid)["result"]["winner"]), ((True, 0), "You won!", self.maya_id))
        self.assertEqual(self.maya.ask("/play/api/challenge/%d/shuffle" % gid, {})[1]["error"], "over")
        # (in each one's history as a challenge; a challenge's Mahjong counts nothing towards the Mahjong trophies, as on a Kindle)
        record = solo.read(self.hub.db, self.will_id)[0]
        self.assertEqual(([(h["k"], h["src"], h["s"], h.get("h")) for h in record["history"]], record["stats"].get("mahjong_clean"), record.get("mahjong")),
                         ([("mahjong", "challenge", setup["title"], True)], None, None))
        # Groups of Four: Will finds the four groups; Maya runs out of tries, which counts as not finished, and sees the groups
        gid = start("groups")
        k = self.copy(gid, self.will_id)["groups"]["game"]
        self.assertEqual(self.will.ask("/play/api/challenge/%d" % gid)[1]["challenge"]["status"],
                         "The same puzzle for each of you: fastest wins. The clock starts with your first move. Running out of tries counts as not finished.")
        for group in k["groups"]:
            state = go(self.will, gid, "submit", {"words": group["words"]})
        self.assertEqual((sent(state), state["game"]["won"], state["challenge"]["live"]), ((True, 0), True, False))
        tries = [[g["words"][n] for g in k["groups"]] for n in range(4)]
        for four in tries:
            state = go(self.maya, gid, "submit", {"words": four})
        self.assertEqual((sent(state), state["challenge"]["status"], state["game"]["won"], sorted(g["title"] for g in state["game"]["found"])),
                         ((False, 0), "will won.", False, sorted(g["title"] for g in k["groups"])))
        self.assertEqual([(r["name"], r["done"], r["time"] is not None) for r in state["challenge"]["standings"]], [("will", True, True), ("You" if False else "Maya", False, True)])
        stats = solo.read(self.hub.db, self.will_id)[0]
        self.assertEqual((stats["stats"]["groups_clean"], stats["history"][0]["k"], stats["history"][0]["s"], stats["history"][0]["src"]), (1, "groups", "no mistakes", "challenge"))
        self.assertEqual(solo.read(self.hub.db, self.maya_id)[0]["stats"].get("groups_clean"), None)
        # Spelling Hive, from GZreader's word lists: what the deal came to is in the spec; words until Brilliant
        gid = start("hive")
        k = self.copy(gid, self.will_id)["hive"]["game"]
        self.assertEqual(self.hub.games.game(gid)["setup"]["spec"]["sig"], "%s:%d" % (k["letters"], k["total"]))
        self.assertEqual(go(self.will, gid, "shuffle")["challenge"]["live"], True)
        self.assertEqual(challenges.load(self.hub.db, gid, self.will_id)["began"], None)  # (mixing the letters up isn't a go: the clock hasn't started)
        self.assertEqual(self.will.ask("/play/api/challenge/%d/word" % gid, {"word": "zz"})[1]["error"], "hive_short")
        self.assertTrue(challenges.load(self.hub.db, gid, self.will_id)["began"])  # (a word tried is, taken or not)
        pangrams = 0
        for word in sorted(k["words"], key=lambda w: -solo.SpellingHive.points(w, k["letters"])):
            state = go(self.will, gid, "word", {"word": word})
            pangrams += state["result"]["pangram"]
            if state["result"].get("sent"):
                break
        self.assertEqual((sent(state), state["game"]["over"], state["challenge"]["live"], pangrams >= 1), ((True, 0), True, False, True))
        self.assertEqual(self.will.ask("/play/api/challenge/%d/word" % gid, {"word": k["words"][-1]})[1]["error"], "done_already")
        self.assertEqual(solo.read(self.hub.db, self.will_id)[0]["stats"]["hive_pangrams"], pangrams)
        # Letter Square: the two words it was made from; and giving up, which shows them and counts as not finished
        gid = start("square")
        k = self.copy(gid, self.will_id)["square"]["game"]
        self.assertEqual(self.hub.games.game(gid)["setup"]["spec"]["sig"], ":".join(k["sides"]))
        go(self.will, gid, "word", {"word": k["answer"][0]})
        state = go(self.will, gid, "word", {"word": k["answer"][1]})
        self.assertEqual((sent(state), state["game"]["won"], solo.read(self.hub.db, self.will_id)[0]["stats"]["square_two"]), ((True, 0), True, 1))
        state = go(self.maya, gid, "solution")
        self.assertEqual((sent(state), state["game"]["answer"], state["game"]["won"], state["challenge"]["status"]), ((False, 0), k["answer"], False, "will won."))
        # none of it is in the record their Kindles share but the history and the counts
        for who in (self.will_id, self.maya_id):
            record = solo.read(self.hub.db, who)[0]
            self.assertEqual(([k_ for k_ in record if k_ in challenges.GAMES], record.get("play") or {}), ([], {}))


class Tables(PlayCase):
    """The table games the hub referees (gzhub/tables.py): the rules are the hub's, a Kindle and the page each get the
    table as their player sees it and say what the player did. Five Dice (gzhub/tables_fivedice.py)."""

    def kindle(self, who=None):
        """A Kindle of `who` (Will's by default): ask(path) reads, ask(path, data) posts, as the device's API."""
        token = self.enrol(code=self.new_code(who) if who else None)[1]["token"]
        client = Client(self.port, self.hub.config.prefix)

        def ask(path, data=None):
            if data is not None:
                return client.api(path, data, token)
            status, text, _h = client.request("GET", path, headers={"Authorization": "Bearer " + token})
            return status, json.loads(text)
        return ask

    def acts(self, table):
        return [c["act"] for a in table["areas"] if a["type"] == "sheet" for row in a["rows"] for c in row["cells"] if c.get("act")]

    def test_go_fish_rounds(self):
        from gzhub import tables
        rules = tables.GAMES["gofish"]
        for seed in range(50):
            rng = random.Random(seed)
            n = 2 + seed % 5
            state = rules.new(n, {}, rng)
            names = list("ABCDEF")[:n]
            for turn in range(500):
                if rules.result(state):
                    break
                if turn == 10 and n > 2:
                    rules.resign(state, rng.randrange(n))
                    continue
                seat = state["turn"]
                self.assertNotIn(seat, state.get("out", []))
                view = rules.view(state, seat, names)
                moves = [c["act"] for a in view["areas"] for c in a.get("cards", []) if "act" in c]
                if not moves:
                    moves = [b["id"] for b in view["buttons"]]
                rules.act(state, seat, rng.choice(moves), None, rng)
                self.assertEqual(sum(map(len, state["hands"])) + len(state["pond"]) + 4 * sum(rules.scores(state)), 52)
            self.assertEqual(sorted(sum(state["books"], [])), sorted("A23456789TJQK"))
            self.assertEqual(sum(rules.result(state)["scores"]), 13)
            active = [i for i in range(n) if i not in state.get("out", [])]
            high = max(len(state["books"][i]) for i in active)
            best = [i for i in active if len(state["books"][i]) == high]
            self.assertEqual(rules.result(state)["winner"], best[0] if len(best) == 1 else None)

    def test_go_fish_choices(self):
        from gzhub import tables
        rules, rng = tables.GAMES["gofish"], random.Random(2)
        state = dict(n=3, turn=0, pond=["3", "7", "4"], books=[[], [], []], hands=[["A", "A", "4"], ["A", "A", "2"], ["9"]])

        def act(name):
            return rules.act(state, 0, name, None, rng)

        with self.assertRaises(tables.Refused):
            act("who:0")
        act("who:2")
        act("change")
        act("who:1")
        with self.assertRaises(tables.Refused):
            act("ask:2")
        act("ask:A")
        self.assertEqual((state["turn"], state["hands"][1], state["books"][0]), (0, ["2"], ["A"]))
        act("who:2")
        act("ask:4")
        self.assertEqual((state["turn"], state["hands"][0]), (0, ["4", "4"]))
        act("who:2")
        act("ask:4")
        self.assertEqual(state["turn"], 1)

    def test_go_fish_on_page_and_kindle(self):
        from gzhub import tables
        self.hub.table_rng = random.Random(0)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "gofish", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        first = kindle(path)[1]["table"]
        self.assertEqual(kindle(path, {"act": "ask:3", "rev": first["rev"]})[1]["error"], "bad_move")
        again = kindle(path, {"act": "ask:Q", "rev": first["rev"]})[1]["table"]
        self.assertTrue(again["my_turn"])
        self.assertTrue(any(c["t"] == "Q" and c["suit"] == "× 2" for c in again["areas"][1]["cards"]))
        mine = self.will.ask("/play/api/%d" % gid)[1]["table"]
        self.assertFalse(any(c["t"] == "Q" or "act" in c for c in mine["areas"][1]["cards"]))
        watch = tables.view(self.hub, self.hub.games.game(gid), None)
        self.assertEqual([a["type"] for a in watch["areas"]], ["text"])

    def test_tripoly_auctions_privacy_and_betting(self):
        from gzhub import tables
        rules, rng = tables.GAMES["tripoly"], random.Random(64)
        s = rules.new(3, {}, rng)
        names = ["A", "B", "C"]

        def move(p, action):
            return rules.act(s, p, action, None, rng)

        def view(p):
            return rules.view(s, p, names)

        hands = [h[:] for h in s["hands"]]
        extra = s["ghost"][:]
        self.assertEqual(len(set(sum(hands, extra))), 52)
        self.assertEqual([len(h) for h in hands + [extra]], [13] * 4)
        self.assertEqual((s["chips"], s["board"], s["kitty"]), ([92] * 3, dict.fromkeys([*"TJQKA", "KQ", "8910"], 3), 3))
        self.assertFalse(any(a.get("cards") and not a.get("mat") for a in view(None)["areas"]))
        move(0, "sell")
        self.assertCountEqual(rules.waits(s), [1, 2])
        with self.assertRaises(tables.Refused):
            move(0, "bid:1")
        move(1, "bid:5")
        with self.assertRaises(tables.Refused):
            move(1, "bid:5")
        move(2, "bid:1")
        move(1, "pass")
        self.assertEqual((s["hands"][2], s["ghost"], s["chips"]), (extra, hands[2], [98, 92, 86]))
        self.assertCountEqual(rules.waits(s), [0, 1, 2])
        move(2, "bid:1")
        move(1, "pass")
        move(0, "bid:5")
        move(2, "pass")
        self.assertEqual((s["turn"], s["kitty"], s["chips"]), (0, 9, [92, 92, 86]))
        move(0, "suit:H")
        self.assertEqual(s["turn"], 2)
        before = view(1)
        card = s["five"][2][0]
        self.assertIsInstance(move(2, "pick:" + card), tables.Quiet)
        self.assertEqual(before, view(1))
        with self.assertRaises(tables.Refused):
            move(2, "call")
        with self.assertRaises(tables.Refused):
            move(2, "pick:" + s["ghost"][0])
        move(2, "best")
        self.assertEqual(sum(c["selected"] for c in view(2)["areas"][-1]["cards"]), 5)
        move(2, "bet:1")
        move(1, "bet:5")
        move(0, "fold")
        self.assertEqual((s["turn"], s["pot"]), (2, 7))
        move(2, "call")
        self.assertEqual((s["phase"], s["pot"], sum(s["chips"])), ("show", 0, 270))
        revealed = [a for a in view(None)["areas"] if a.get("caption")]
        self.assertEqual(len(revealed), 2)
        self.assertCountEqual([[c["t"].replace("10", "T") + c["code"] for c in a["cards"]] for a in revealed],
                              [s["five"][1], s["five"][2]])
        for i in [2, 0, 1]:
            move(i, "rummy")
        self.assertEqual((s["phase"], s["turn"], s["hands"]), ("rummy", 2, hands[:2] + [extra]))

    def test_tripoly_poker_scores(self):
        from gzhub.tables_tripoly import best, poker, showdown
        examples = ["2C 3C 5C 6H 7S", "2C 2H 5C 6H 7S", "2C 2H 5C 5H 7S", "2C 2H 2D 6H 7S",
                    "AC 2H 3D 4S 5C", "2C 3C 5C 6C 7C", "2C 2H 2D 6H 6S", "2C 2H 2D 2S 7S", "TH JH QH KH AH"]
        self.assertEqual([poker(h.split())[0] for h in examples], list(range(9)))
        self.assertGreater(poker("2S 3S 4C 5C 6D".split()), poker(examples[4].split()))
        self.assertGreater(poker("2D 2S 5S 6C AH".split()), poker(examples[1].split()))
        self.assertEqual(poker(best("2S 3S 4S 5S 6S TH JH QH KH AH".split())), (8, 12))
        s = dict(n=3, out=[], dealer=0, folded=[0], chips=[0, 0, 0], pot=5,
                 five=[[], "2H 3H 4C 5D 6S".split(), "2S 3S 4D 5H 6C".split()])
        showdown(s)
        self.assertEqual(s["chips"], [0, 2, 3])

    def test_tripoly_sequences_and_settlement(self):
        from gzhub import tables
        rules, rng = tables.GAMES["tripoly"], random.Random(9)
        s = rules.new(3, {}, rng)
        s.update(phase="rummy", suit="D", turn=2, need="any", ghost=["8D"],
                 hands=[["3S", "4S", "7S"], ["2H", "4H"], ["7D", "TD"]])

        def move(p, action):
            return rules.act(s, p, action, None, rng)

        move(2, "play:7D")
        self.assertEqual(s["need"], "black")
        with self.assertRaises(tables.Refused):
            move(2, "play:TD")
        move(2, "void")
        move(1, "void")
        with self.assertRaises(tables.Refused):
            move(0, "play:7S")
        move(0, "play:3S")
        self.assertEqual((s["turn"], s["need"]), (0, "4S"))
        move(0, "play:4S")
        move(0, "void")
        move(2, "play:TD")
        self.assertEqual((s["chips"], s["kitty"], s["board"]["T"]), ([91, 90, 101], 0, 0))
        for p in [2, 1, 0]:
            move(p, "next")
        self.assertEqual((s["dealer"], s["round"], s["board"]["T"], s["board"]["A"]), (2, 2, 3, 6))
        self.assertEqual(sum(s["chips"]) + sum(s["board"].values()) + s["kitty"], 300)
        rules.resign(s, 2)
        self.assertEqual(s["chips"], [91, 90, 101])
        self.assertCountEqual(rules.waits(s), [0, 1])
        move(1, "finish")
        self.assertEqual(rules.result(s)["winner"], 0)

    def test_tripoly_bonus_spaces(self):
        from gzhub import tables
        rules, rng = tables.GAMES["tripoly"], random.Random(4)
        s = rules.new(2, {}, rng)
        s.update(phase="rummy", turn=0, need="any", suit="H",
                 hands=[["QH", "KH", "8S", "9S", "TS"], ["2H"]])
        for c in s["hands"][0][:]:
            rules.act(s, 0, "play:" + c, None, rng)
        self.assertEqual((s["board"]["KQ"], s["board"]["8910"], s["board"]["T"]), (0, 0, 2))
        self.assertEqual(s["chips"], [103, 91])  # Q, K, pair, run, kitty, one card
        self.assertEqual(s["phase"], "round")
        for p in (0, 1):
            rules.act(s, p, "next", None, rng)
        self.assertEqual(s["played"], {})
        s.update(phase="rummy", turn=0, need="any", suit="H",
                 hands=[["QH", "9C", "TC"], ["KH", "8D"]])
        rules.act(s, 0, "play:QH", None, rng)
        rules.act(s, 1, "play:KH", None, rng)
        rules.act(s, 1, "void", None, rng)
        rules.act(s, 0, "play:9C", None, rng)
        rules.act(s, 0, "play:TC", None, rng)
        self.assertEqual((s["board"]["KQ"], s["board"]["8910"]), (2, 2))

    def test_tripoly_every_size(self):
        from gzhub import tables
        rules, rng = tables.GAMES["tripoly"], random.Random(92)
        for n in rules.SEAT_CHOICES:
            s = rules.new(n, {}, rng)
            names = [str(i) for i in range(n)]
            for _ in range(200):
                self.assertEqual(sum(s["chips"]) + sum(s["board"].values()) + s["kitty"] + s["pot"], 100 * n)
                self.assertGreaterEqual(min(s["chips"]), 0)
                if rules.result(s):
                    break
                p = rng.choice(rules.waits(s))
                v = rules.view(s, p, names)
                move = rules.computer(s, p)
                offered = [c["act"] for a in v["areas"] for c in a.get("cards", []) if c.get("act")]
                self.assertIn(move, offered + [b["id"] for b in v["buttons"]])
                rules.act(s, p, move, None, rng)
                s = json.loads(json.dumps(s))
            self.assertEqual(s["phase"], "end")

    def test_tripoly_on_page_and_kindle(self):
        self.hub.table_rng = random.Random(0)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "tripoly", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        web = "/play/api/%d/act" % gid
        first = kindle(path)[1]["table"]
        self.assertFalse(first["my_turn"])
        self.assertEqual(len(first["areas"][-1]["cards"]), 18)
        self.will.ask(web, {"act": "swap"})
        self.assertEqual(kindle(path, {"act": "pass", "rev": first["rev"]})[1]["error"], "stale")
        kindle(path, {"act": "pass"})
        self.will.ask(web, {"act": "pass"})
        self.will.ask(web, {"act": "suit:D"})
        poker = kindle(path)[1]["table"]
        self.assertTrue(poker["my_turn"])
        mat = poker["areas"][1]
        self.assertEqual([mat[k] for k in ("id", "suit", "kitty", "pot", "pair", "run")], ["tripoly", "D", 2, 0, 2, 2])
        self.assertEqual([c["chips"] for c in mat["cards"]], [2] * 5)
        self.assertEqual(kindle(path, {"act": "bet:500"})[1]["error"], "bad_move")
        kindle(path, {"act": "fold"})
        self.will.ask(web, {"act": "rummy"})
        rummy = kindle(path, {"act": "rummy"})[1]["table"]
        self.assertTrue(all(c["act"].startswith("play:") for c in rummy["areas"][-1]["cards"]))

    def test_rummy_melds(self):
        from gzhub.tables_rummy import best
        # A run and a set compete for 3C. Giving it to the run still leaves a full set.
        self.assertEqual(best("AC 2C 3C 3D 3H 3S".split())[0], 0)
        self.assertEqual(best("AC 2C 3C 3D 3H".split())[0], 3)
        self.assertEqual(best("QC KC AC".split())[0], 21)
        self.assertEqual(best("TH JH QH KH AS".split())[0], 1)
        self.assertEqual(best("7H 7D 7C 7S".split())[0], 0)
        self.assertEqual(best("7H 8C 9H".split())[0], 24)

    def test_rummy_rounds(self):
        from gzhub import tables
        from gzhub.tables_rummy import best
        rules = tables.GAMES["rummy"]
        for seed in range(25):
            n, rng = 2 + seed % 5, random.Random(seed)
            names = list("ABCDEF")[:n]
            state = rules.new(n, {}, rng)
            for turn in range(61 * n):
                if rules.result(state):
                    break
                seat = state["turn"]
                view = rules.view(state, seat, names)
                moves = [c["act"] for a in view["areas"] for c in a.get("cards", []) if "act" in c]
                moves.extend(b["id"] for b in view["buttons"])
                if n > 2 and turn == 3:
                    rules.resign(state, seat)
                    self.assertNotIn("drawn", state)
                else:
                    rules.act(state, seat, rng.choice(moves), None, rng)
                all_cards = state["deck"] + state["pile"] + sum(state["hands"], [])
                self.assertEqual((len(all_cards), len(set(all_cards))), (52, 52))
                for hand in state["hands"]:
                    points, groups = best(hand)
                    used = sum(groups, [])
                    self.assertEqual(len(set(used)), len(used))
                    self.assertTrue(set(used).issubset(hand))
                    for group in groups:
                        ranks = sorted("A23456789TJQK".index(c[0]) for c in group)
                        self.assertGreaterEqual(len(group), 3)
                        self.assertTrue(len(set(ranks)) == 1 or (len({c[1] for c in group}) == 1
                                        and ranks[-1] - ranks[0] == len(group) - 1))
                    self.assertEqual(points, sum(min(10, "A23456789TJQK".index(c[0]) + 1) for c in hand if c not in used))
            self.assertIsNotNone(rules.result(state))

    def test_rummy_final_turn(self):
        from gzhub import tables
        rules = tables.GAMES["rummy"]
        state = dict(n=2, turn=0, deck=["3C"], pile=["5D"], turns=0, hands=[["AC", "2C", "JS"], ["AD", "AH", "2H"]])
        rules.act(state, 0, "deck", None, None)
        self.assertIsNone(rules.result(state))
        self.assertEqual(rules.view(state, 1, ["A", "B"])["areas"][1]["cards"][0]["t"], "A")
        with self.assertRaises(tables.Refused):
            rules.act(state, 0, "pile", None, None)
        rules.act(state, 0, "drop:JS", None, None)
        self.assertEqual(rules.result(state), {"winner": 0, "scores": [0, 4]})

    def test_rummy_on_page_and_kindle(self):
        self.hub.table_rng = random.Random(0)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "rummy", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        first = kindle(path)[1]["table"]
        drawn = kindle(path, {"act": "pile", "rev": first["rev"]})[1]["table"]
        self.assertEqual(kindle(path, {"act": "drop:5S", "rev": drawn["rev"]})[1]["error"], "bad_move")
        moved = kindle(path, {"act": "drop:9C", "rev": drawn["rev"]})[1]["table"]
        self.assertFalse(moved["my_turn"])
        mine = self.will.ask("/play/api/%d" % gid)[1]["table"]
        self.assertTrue(mine["my_turn"])
        self.assertIn("9 of Clubs", mine["areas"][0]["t"])
        self.assertNotIn("5 of Spades", mine["status"])

    def test_shared_hive_deals(self):
        from gzhub import tables, tables_sharedhive
        rules = tables.GAMES["sharedhive"]
        rng = random.Random(4)
        self.assertEqual(len(tables_sharedhive.deals()), 64)
        for letters, words in tables_sharedhive.deals():
            self.assertEqual(len(set(letters)), 7)
            self.assertTrue(all(letters[0] in w and len(w) >= 4 and set(w) <= set(letters) for w in words))
            self.assertTrue(any(set(w) == set(letters) for w in words))
        for n in range(2, 7):
            state = rules.new(n, {}, rng)
            rules.resign(state, 0)
            self.assertEqual(rules.waits(state), list(range(1, n)))
            for word in state["game"]["words"]:
                rules.act(state, 1, "add", [word], rng)
                if rules.result(state):
                    break
            self.assertEqual(rules.result(state), {"winner": None})
            self.assertFalse(rules.waits(state))
            self.assertGreaterEqual(state["game"]["score"], state["goal"])

    def test_shared_hive_on_page_and_kindle(self):
        from gzhub import tables
        self.hub.table_rng = random.Random(1)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "sharedhive", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        first = kindle(path)[1]["table"]
        self.assertTrue(first["my_turn"])
        words = tables.load(self.hub.db, gid)[0]["game"]["words"]
        watch = tables.view(self.hub, self.hub.games.game(gid), None)
        self.assertNotIn(words[0].upper(), json.dumps(watch))
        self.assertFalse(watch["buttons"])

        def send(word):
            return {"act": "add", "pick": [word], "rev": first["rev"]}

        bad = kindle(path, send("z"))[1]["table"]
        self.assertEqual((bad["rev"], bad["status"]), (first["rev"], "Four letters at least."))
        move = self.will.ask("/play/api/%d/act" % gid, send(words[0]))[1]["table"]
        repeat = kindle(path, send(words[0]))[1]["table"]
        self.assertEqual((repeat["rev"], repeat["status"]), (move["rev"], "You've found that one."))
        both = kindle(path, send(words[1]))[1]["table"]
        self.assertEqual(both["rev"], first["rev"] + 2)
        self.assertEqual(set(both["areas"][-1]["t"].lower().split("  ·  ")), set(words[:2]))
        self.assertEqual(both["areas"][-1], self.will.ask("/play/api/%d" % gid)[1]["table"]["areas"][-1])
        for word in words[2:]:
            end = kindle(path, send(word))[1]["table"]
            if end["state"] == "over":
                break
        self.assertIn("Brilliant!", end["status"])
        self.assertFalse(end["buttons"])

    @staticmethod
    def endpoints(puzzle, word):
        first = (word["y"] - 1) * puzzle["size"] + word["x"] - 1
        return [first, first + (len(word["word"]) - 1) * (word["dx"] + word["dy"] * puzzle["size"])]

    def test_coop_word_search_shared_grid(self):
        from gzhub import tables
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "wordcoop", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        cards = {c["kind"]: c for c in self.maya.ask("/play/api/board")[1]["games"]}
        self.assertEqual((cards["words"]["badge"], cards["wordcoop"]["badge"]), ("Invite", "Invite"))
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        web = "/play/api/%d" % gid
        first = kindle(path)[1]["table"]
        self.assertEqual(first["title"], "Co-op Word Search")
        self.assertTrue(all(not s["text"] for s in first["seats"]))
        self.assertTrue(all(set(w) == {"word"} for w in first["areas"][0]["words"]))
        puzzle = tables.load(self.hub.db, gid)[0]["puzzle"]
        actions = [dict(act="claim", pick=self.endpoints(puzzle, w), rev=first["rev"]) for w in puzzle["words"]]
        mine = self.will.ask(web + "/act", actions[0])[1]["table"]
        self.assertIn("1 of 8 found", mine["status"])
        # Another player selected this word on the same revision.
        late = kindle(path, actions[0])[1]["table"]
        self.assertEqual(late["rev"], mine["rev"])
        self.assertIn("Already found", late["status"])
        self.assertEqual(late["areas"], mine["areas"])
        for action in actions[1:]:
            end = kindle(path, action)[1]["table"]
        self.assertEqual(end["state"], "over")
        self.assertEqual(end["status"], "Solved together! Team · 8 of 8 found")
        self.assertFalse(end["areas"][0]["act"])
        self.assertIsNone(end["winner"])
        self.assertEqual(self.will.ask(web)[1]["table"]["status"], end["status"])
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": 0, "solved": True})
        for player in [self.will_id, self.maya_id]:
            stats = self.hub.games.person_stats(player)
            self.assertEqual(stats["recent"][0]["how"], "solved")
            self.assertEqual(stats["versus"], [])

    def test_coop_teammate_can_continue(self):
        from gzhub import tables
        g, rng = tables.GAMES["wordcoop"], random.Random(7)
        for n in range(2, 7):
            s = g.new(n, {}, rng)
            p = s["puzzle"]
            g.act(s, 0, "claim", self.endpoints(p, p["words"][0]), rng)
            g.resign(s, 0)
            self.assertIsNone(g.result(s))
            self.assertEqual(g.waits(s), list(range(1, n)))
            for i, word in enumerate(p["words"][1:]):
                g.act(s, 1 + i % (n-1), "claim", self.endpoints(p, word)[::-1], rng)
            self.assertEqual(g.result(s), {"winner": None, "solved": True})
            self.assertEqual(g.waits(s), [])
        s = g.new(2, {}, rng)
        g.resign(s, 0)
        g.resign(s, 1)
        self.assertFalse(g.result(s)["solved"])

    def test_coop_word_search_with_computer(self):
        from gzhub import tables
        status, game = self.will.ask("/play/api/start", {"kind": "wordcoop", "computer": "team"})
        self.assertEqual(status, 200)
        gid = game["id"]
        path = "/play/api/%d" % gid
        self.assertEqual(self.hub.games.game(gid)["setup"]["computer"], "team")
        self.hub.db.run("UPDATE games SET created_at=created_at-3600 WHERE id=?", (gid,))
        self.assertIn("0 of 8 found", self.will.ask(path)[1]["table"]["status"])
        for count in range(2, 9, 2):
            state = tables.load(self.hub.db, gid)[0]
            p = state["puzzle"]
            w = next(w for w in p["words"] if w["word"] not in state["claims"])
            move = dict(act="claim", pick=self.endpoints(p, w))
            current = self.will.ask(path + "/act", move)[1]["table"]
            self.assertIn("%d of 8 found" % count, current["status"])
            self.assertEqual(self.will.ask(path)[1]["table"]["rev"], current["rev"])
        self.assertEqual(current["state"], "over")
        self.assertIn("Solved together!", current["status"])

    def test_word_search_race(self):
        from gzhub import tables
        g, rng = tables.GAMES["wordrace"], random.Random(0)
        for n in range(2, 7):
            for _ in range(25):
                s = g.new(n, {}, rng)
                self.assertEqual(len(s["puzzle"]["words"]), 8)
                for bad in (None, [0], [1, False], [-1, 50], [0, 81], "1"):
                    with self.assertRaises(tables.Refused):
                        g.act(s, 0, "claim", bad, rng)
                for i, w in enumerate(s["puzzle"]["words"]):
                    pair = self.endpoints(s["puzzle"], w)
                    g.act(s, i % n, "claim", pair[::-1], rng)
                    self.assertIsInstance(g.act(s, (i + 1) % n, "claim", pair, rng), tables.Quiet)
                    self.assertEqual(sum(g.scores(s)), i + 1)
                self.assertEqual(g.result(s)["winner"], None if 8 % n != 1 else 0)
                self.assertEqual(g.waits(s), [])

    def test_word_race_claims_from_page_and_kindle(self):
        from gzhub import tables
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "wordrace", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        first = kindle(path)[1]["table"]
        self.assertEqual(first["v"], 8)
        self.assertTrue(all(set(w) == {"word"} for w in first["areas"][0]["words"]))
        puzzle = tables.load(self.hub.db, gid)[0]["puzzle"]
        actions = [dict(act="claim", pick=self.endpoints(puzzle, w), rev=first["rev"]) for w in puzzle["words"]]
        theirs = self.will.ask("/play/api/%d/act" % gid, actions[0])[1]["table"]
        words = theirs["areas"][0]["words"]
        self.assertEqual(len(words), 8)
        self.assertEqual([w for w in words if "x" in w], [puzzle["words"][0]])
        late = kindle(path, actions[0])[1]["table"]
        self.assertEqual((late["status"], late["rev"]), ("Already claimed.", theirs["rev"]))
        for action in actions[1:]:
            end = kindle(path, action)[1]["table"]
        self.assertEqual((end["state"], end["winner"]), ("over", 1))
        self.assertFalse(end["areas"][0]["act"])

    def test_cross_race(self):
        from gzhub import tables
        rules, rng = tables.GAMES["crossrace"], random.Random(12)
        s = rules.new(6, {}, rng)
        s["focus"] = [0] * 6
        rules.act(s, 1, "solve:0", ["?"], rng)
        self.assertEqual(s["points"], [0] * 6)
        word = s["puzzle"]["words"][0]["word"]
        rules.act(s, 3, "solve:0", [word], rng)
        with self.assertRaises(tables.Refused):
            rules.act(s, 1, "solve:0", [word], rng)
        self.assertEqual(s["points"], [0, 0, 0, 1, 0, 0])
        while not rules.result(s):
            i = rules.current(s, 4)
            rules.act(s, 4, "solve:%d" % i, [s["puzzle"]["words"][i]["word"]], rng)
        self.assertEqual(rules.result(s)["winner"], 4)
        self.assertEqual(len(rules.view(s, 2, list("ABCDEF"))["seats"]), 6)
        s["points"] = [1, 0, 1, 0, 2, 0]
        s["out"] = [4]
        self.assertIsNone(rules.result(s)["winner"])

    def test_shared_cross_rounds(self):
        from gzhub import tables, puzzles
        g, rng = tables.GAMES["sharedcross"], random.Random(12)
        for n in range(2, 7):
            for _ in range(15):
                state = g.new(n, {}, rng)
                cw = state["puzzle"]
                self.assertGreaterEqual(len(cw["words"]), 2)
                g.resign(state, n - 1)
                self.assertNotIn(n - 1, g.waits(state))
                for turn in range(len(cw["words"])):
                    seat = turn % (n - 1)
                    view = g.view(state, seat, list("ABCDEF")[:n])
                    action = view["buttons"][0]["id"]
                    answer = cw["words"][int(action.split(":")[1])]["word"]
                    before = state["fill"][:]
                    g.act(state, seat, action, ["?"], rng)
                    self.assertEqual(state["fill"], before)
                    g.act(state, seat, action, [answer.lower()], rng)
                    if g.result(state):
                        break
                self.assertEqual(puzzles.cross_check(cw, "".join(state["fill"])), ([], 0, True))
                self.assertFalse(g.waits(state))

    def test_shared_cross_page_and_kindle(self):
        for kind in ("sharedcross", "crossrace"):
            with self.subTest(kind=kind):
                self.cross_page_and_kindle(kind)

    def cross_page_and_kindle(self, kind):
        from gzhub import tables
        self.hub.table_rng = random.Random(0)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": kind, "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        first = kindle(path)[1]["table"]
        self.assertEqual(first["v"], 9)
        cw = tables.load(self.hub.db, gid)[0]["puzzle"]
        self.assertNotIn(cw["words"][0]["word"], json.dumps(first))
        initial = first["areas"][0]["cells"]
        answer = lambda i: dict(act="solve:%d" % i, pick=[cw["words"][i]["word"]], rev=first["rev"])
        page = self.will.ask("/play/api/%d/act" % gid, answer(0))[1]["table"]
        self.assertNotEqual(initial, page["areas"][0]["cells"])
        both = kindle(path, answer(1))[1]["table"]
        self.assertEqual(both["rev"], first["rev"] + 2)
        self.assertEqual(kindle(path, answer(1))[1]["error"], "stale")
        self.assertEqual(both["areas"][0]["cells"], self.will.ask("/play/api/%d" % gid)[1]["table"]["areas"][0]["cells"])
        later = kindle(path, {"act": "next"})[1]["table"]
        self.assertNotEqual(later["buttons"][0]["id"], both["buttons"][0]["id"])
        square = both["areas"][0]["marked"][0]
        chosen = kindle(path, {"act": "square", "pick": square})[1]["table"]
        self.assertIn(square, chosen["areas"][0]["marked"])
        if kind == "crossrace":
            self.assertEqual(tables.load(self.hub.db, gid)[0]["points"], [1, 1])

    def test_mahjong_turns(self):
        from gzhub import tables, tilegames as mj
        rules = tables.GAMES["mahjongturns"]
        shuffled = 0
        for seed in range(60):
            rng = random.Random(seed)
            n = 2 + seed % 5
            s = rules.new(n, {}, rng)
            tiles = s["game"]["tiles"]
            first_seat = s["turn"]
            self.assertEqual(len(tiles), 80)
            for turn in range(40):
                seat = s["turn"]
                available = mj.pairs_now(tiles)
                pair = rng.choice(available)
                if turn == 0:
                    for bad in ([pair[0], pair[0]], [-1, 8], [True, pair[1]], None, "bad"):
                        with self.assertRaises(tables.Refused):
                            rules.act(s, seat, "pair", bad, rng)
                    with self.assertRaises(tables.Refused):
                        rules.act(s, (seat + 1) % n, "pair", pair, rng)
                    waiting = rules.view(s, (seat + 1) % n, list("ABCDEF")[:n])["areas"][0]
                    self.assertFalse(waiting["act"])
                    self.assertNotIn("plan", waiting)
                    self.assertTrue(any("s" not in t for t in waiting["tiles"]))
                rules.act(s, seat, "pair", pair[::-1], rng)
                self.assertEqual(s["turn"], (seat + 1) % n)
                self.assertEqual(sum(rules.scores(s)), turn + 1)
            result = rules.result(s)
            self.assertEqual(sum(result["scores"]), 40)
            self.assertEqual(mj.left(tiles), 0)
            self.assertEqual(result["winner"], first_seat if 40 % n == 1 else None)
            shuffled += s["game"]["shuffles"]
        self.assertGreater(shuffled, 0)

    def test_mahjong_turns_page_and_kindle(self):
        from gzhub import tables, tilegames as mj
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "mahjongturns", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        first = kindle(path)[1]["table"]
        self.assertEqual(first["v"], 10)
        for i in range(2):
            state, rev, seats = tables.load(self.hub.db, gid)
            move = dict(act="pair", pick=mj.pairs_now(state["game"]["tiles"])[0], rev=rev)
            status, got = (kindle(path, move) if seats[state["turn"]] == self.maya_id else self.will.ask("/play/api/%d/act" % gid, move))
            self.assertEqual(status, 200)
            self.assertFalse(got["table"]["my_turn"])
            self.assertEqual(len(got["table"]["areas"][0]["tiles"]), 78 - i * 2)
        self.assertEqual(tables.load(self.hub.db, gid)[0]["scores"], [1, 1])

    def test_card_theme_collection(self):
        from gzhub import tables, table_themes
        from unittest.mock import patch
        csrf = self.web.csrf()
        url = "/card-themes"
        data = dict(action="save", Title="Winter", First="Snow", Second="Ice", Third="Wind", Fourth="Rain")
        self.assertEqual(self.web.post(url, data)[0], 403)
        names = ["Winter", "Snow", "Ice", "Wind", "Rain"]
        with patch.object(self.hub.ai, "ask", return_value=(200, {"text": "\n".join(names)})) as ask:
            status, preview, _ = self.web.post(url, dict(csrf=csrf, action="generate", wish="a cold day"))
            self.assertEqual(status, 200)
            self.assertIn('value="Winter"', preview)
            self.assertEqual(ask.call_args[0][0]["user_id"], self.will_id)
        self.web.post(url, dict(data, csrf=csrf, First="Rain"))
        self.assertFalse(table_themes.collection(self.hub.db, self.will_id))
        for _ in range(2):
            self.assertEqual(self.web.post(url, dict(data, csrf=csrf))[0], 303)
        kindle = self.kindle()
        endpoint = "/api/v1/games/card-theme"
        self.assertEqual(kindle(endpoint, dict(names="invalid"))[0], 400)
        status, saved = kindle(endpoint, dict(names="\n".join(names)))
        self.assertEqual(status, 200)
        entry, = kindle("/api/v1/checkin", {})[1]["card_themes"]
        self.assertEqual(saved, dict(card_themes=[entry], selected=entry["label"]))
        self.assertEqual(entry["names"], names)
        self.assertNotIn("Winter", self.maya.get(url)[1])
        self.maya.post(url, dict(csrf=self.maya.csrf(), action="delete", id=entry["id"]))
        asked = dict(theme=entry["label"], card_labels=["fake"])
        self.assertNotIn("card_labels", tables.setup_for("lastcard", asked, self.hub, self.maya_id))
        self.assertEqual(tables.setup_for("lastcard", asked, self.hub, self.will_id)["card_labels"], names)
        status, game = self.will.ask("/play/api/start", dict(kind="propertysets", theme=entry["label"], computer="versus"))
        self.assertEqual(status, 200, game)
        self.assertEqual(self.web.post(url, dict(csrf=csrf, action="delete", id=entry["id"]))[0], 303)
        self.assertEqual(kindle("/api/v1/checkin", {})[1]["card_themes"], [])
        self.assertEqual(tables.load(self.hub.db, game["id"])[0]["theme"], names)

    def test_start_preset(self):
        from gzhub import tables
        for key, preset, fields in (("lastcard", "Night Sky", {"computer": "versus"}),
                                    ("propertysets", "Garden", {"invite": [self.maya_id]}),
                                    ("propertylane", "Outer Space", {"seats": 2})):
            status, game = self.will.ask("/play/api/start", dict(kind=key, theme=preset, **fields))
            self.assertEqual(status, 200)
            setup = self.hub.games.game(game["id"])["setup"]
            self.assertEqual(setup["theme"], preset)
            state = tables.GAMES[key].new(2, setup, random.Random(1))
            self.assertEqual(state["opts"]["theme"] if key == "propertylane" else state["theme"][0],
                             "space" if key == "propertylane" else preset)
            self.assertNotIn("theme", tables.setup_for(key, {"theme": ["untrusted"]}))
            self.assertEqual(tables.setup_for(key, {"theme": preset})["theme"], preset)

    def test_last_card_actions(self):
        from gzhub import tables
        g, rng = tables.GAMES["lastcard"], random.Random(7)
        for card, next_seat in ((0, 2), (8, 2), (16, 1), (27, 1)):
            s = g.new(3, {}, rng)
            g.act(s, 0, "startgame", None, rng)
            s.update(tops=[28], hands=[[card, 13], [15], [14]])
            g.act(s, 0, str(card), None, rng)
            if card == 27:
                with self.assertRaises(tables.Refused):
                    g.act(s, 0, "suit:9", None, rng)
                g.act(s, 0, "suit:4", None, rng)
                self.assertEqual(s["called"], 4)
            self.assertEqual(s["turn"], next_seat)
            self.assertEqual(len(s["hands"][1]), 3 if card == 16 else 1)
            self.assertEqual(bool(s.get("backwards")), card == 8)
            self.assertEqual(g.view(s, 0, ["A", "B", "C"])["areas"][0]["backwards"], card == 8)

    def test_property_actions(self):
        from gzhub import tables
        rules, rng = tables.GAMES["propertysets"], random.Random(2)
        s = rules.new(2, {}, rng)
        rules.act(s, 0, "startgame", None, rng)
        s.update(plots=[[3, 4, 5], [6, 0, 1, 2]], hands=[[12, 13, 3, 4], [0, 3, 5, 6]])
        hand = rules.view(s, 0, ["A", "B"])["areas"][0]
        self.assertEqual((hand["bank_value"], hand["rent"], hand["banking"]), (2, 2, False))
        self.assertNotIn("bank_value", rules.view(s, None, ["A", "B"])["areas"][0])
        rules.act(s, 0, "play:0", None, rng)
        self.assertEqual(s["cash"], [4, 0])
        rules.act(s, 1, "bank", None, rng)
        self.assertTrue(rules.view(s, 1, ["A", "B"])["areas"][0]["banking"])
        self.assertFalse(rules.view(s, 0, ["A", "B"])["areas"][0]["banking"])
        rules.act(s, 1, "play:0", None, rng)
        rules.act(s, 0, "play:1", None, rng)
        self.assertEqual(s["cash"], [2, 4])
        self.assertEqual(s["plots"], [[3, 4, 5, 6], [0, 1, 2]])
        # A room dealt before the update is still playable.
        old = dict(n=2, setting=False, theme=s["theme"], turn=0, plots=[[], []], market=[1, 2, 3, 4], deck=[5])
        self.assertNotIn("bank_value", rules.view(old, 0, ["A", "B"])["areas"][0])
        rules.act(old, 0, "buy:2", None, rng)
        self.assertEqual(old["plots"][0], [3])

    def test_last_card_rounds(self):
        from gzhub import tables
        g = tables.GAMES["lastcard"]
        for seed in range(100):
            rng, n = random.Random(seed), 2 + seed % 5
            names = list("ABCDEF")[:n]
            s = g.new(n, {}, rng)
            with self.assertRaises(tables.Refused):
                g.act(s, 1, "startgame", None, rng)
            for bad in (None, [], "too short", "Test\nOne\nTwo\nOne\nFour", "Test\nOne\nTwo\n{0}\nFour"):
                with self.assertRaises(tables.Refused):
                    g.act(s, 0, "custom", bad, rng)
            g.act(s, 0, "custom", "Winter\nSnow\nIce\nWind\nRain", rng)
            g.act(s, 0, "startgame", None, rng)
            self.assertEqual(s["theme"][1:], ["Snow", "Ice", "Wind", "Rain"])
            for _ in range(242):
                if g.result(s):
                    break
                seat = s["turn"]
                v = g.view(s, seat, names)
                self.assertEqual(len(s["tops"]), 1)
                self.assertEqual(len(v["areas"][0]["cards"]), 1)
                self.assertNotIn("act", v["areas"][0]["cards"][0])
                moves = [c["act"] for a in v["areas"] for c in a.get("cards", []) if "act" in c]
                moves.extend(b["id"] for b in v["buttons"])
                g.act(s, seat, rng.choice(moves), None, rng)
                self.assertEqual(sorted(s["tops"] + s["deck"] + sum(s["hands"], []) + s["used"]), list(range(56)))
            counts = list(map(len, s["hands"]))
            self.assertEqual(g.result(s)["winner"], counts.index(min(counts)) if counts.count(min(counts)) == 1 else None)

    def test_last_card_one_pile(self):
        from gzhub import tables
        g, rng = tables.GAMES["lastcard"], random.Random(2)
        s = g.new(2, {}, rng)
        g.act(s, 0, "startgame", None, rng)
        s.update(tops=[4], hands=[[12, 5, 32, 13, 24], [15, 11]], used=[])
        v = g.view(s, 0, ["A", "B"])
        self.assertEqual(v["status"], "Match Reef or 2")
        # Suit, number, both and wild are legal. A double match is still one ordinary play.
        self.assertEqual([c.get("act") for c in v["areas"][-1]["cards"]], ["12", "5", "32", None, "24"])
        for invalid in ("left", "right", "13", "draw"):
            with self.assertRaises(tables.Refused):
                g.act(s, 0, invalid, None, rng)
        g.act(s, 0, "32", None, rng)
        self.assertEqual((s["tops"], s["used"], s["turn"]), ([32], [4], 1))
        self.assertEqual(g.view(s, 1, ["A", "B"])["buttons"][0]["id"], "draw")
        s["deck"] = [6]
        g.act(s, 1, "draw", None, rng)
        self.assertEqual(s["turn"], 1)
        g.act(s, 1, "6", None, rng)
        self.assertEqual(g.glance(s, []), "Shell or 2")
        g.act(s, 0, "24", None, rng)
        self.assertEqual(len(g.view(s, 0, ["A", "B"])["buttons"]), 4)
        g.act(s, 0, "suit:4", None, rng)
        self.assertEqual(g.glance(s, []), "Sail or 7")
        self.assertEqual(g.view(s, 1, ["A", "B"])["areas"][0]["cards"], [{"t": "7 Wild", "suit": "Sail"}])
        g.act(s, 1, "15", None, rng)
        self.assertEqual(g.glance(s, []), "Sail or 4")

    def test_last_card_resumed_deal(self):
        from gzhub import tables
        g, rng = tables.GAMES["lastcard"], random.Random(2)
        s = g.new(2, {}, rng)
        g.act(s, 0, "startgame", None, rng)
        s.update(tops=[4, 13], hands=[[12, 5], [15]], used=[], bridge=12)
        self.assertEqual(len(g.view(s, 0, ["A", "B"])["areas"][0]["cards"]), 1)
        g.act(s, 0, "12", None, rng)
        self.assertEqual((s["tops"], s["used"], s["turn"]), ([12], [4, 13], 1))

    def test_last_card_page_and_kindle(self):
        self.hub.table_rng = random.Random(1)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "lastcard", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        self.assertFalse(kindle(path)[1]["table"]["buttons"])
        for name in ("theme", "startgame", "48"):
            status, got = self.will.ask("/play/api/%d/act" % gid, {"act": name})
            self.assertEqual(status, 200)
        table = kindle(path)[1]["table"]
        self.assertTrue(table["my_turn"])
        self.assertEqual(table["areas"][0]["theme"], "Night Sky")
        self.assertEqual(table["areas"][0]["cards"], [{"t": "6", "suit": "Moon"}])
        self.assertEqual([seat["text"] for seat in table["seats"]], ["4", "5"])

    def test_property_sets_games(self):
        from gzhub import tables, tables_propertysets as ps
        self.assertEqual(ps.score([0, 1, 2, 0, 1, 3, 4, 6]), 15)
        self.assertEqual(ps.score([0, 0, 0, 1, 2, 2]), 12)
        self.assertEqual(ps.score([0, 1, 2] * 2), 16)
        rules = tables.GAMES["propertysets"]
        for seed in range(50):
            rng, n = random.Random(seed), 2 + seed % 5
            s = rules.new(n, {}, rng)
            names = list("ABCDEF")[:n]
            rules.act(s, 0, "startgame", None, rng)
            for _ in range(12 * n):
                seat = s["turn"]
                view = rules.view(s, seat, names)
                moves = [c["act"] for c in view["areas"][0]["cards"]]
                self.assertEqual(len(moves), 4)
                rules.act(s, seat, rng.choice(moves), None, rng)
                self.assertEqual(sorted(s["deck"] + sum(s["hands"], []) + sum(s["plots"], []) + s["used"]),
                                 sorted(list(range(12)) * 7 + [12, 13] * 12))
                self.assertTrue(all(n >= 0 for n in s["cash"]))
                self.assertFalse(rules.view(s, None, names)["areas"][0]["cards"])
            points = rules.scores(s)
            expected = points.index(max(points)) if points.count(max(points)) == 1 else None
            self.assertEqual(rules.result(s)["winner"], expected)
            self.assertEqual(s["plays"], [12] * n)

    def test_property_sets_page_and_kindle(self):
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "propertysets", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        for name in ("startgame", "bank", "play:1"):
            self.assertEqual(self.will.ask("/play/api/%d/act" % gid, {"act": name})[0], 200)
        turn = kindle(path)[1]["table"]
        self.assertTrue(turn["my_turn"])
        self.assertEqual(kindle(path, {"act": "buy:4"})[1]["error"], "bad_move")
        turn = kindle(path, {"act": "bank", "rev": turn["rev"]})[1]["table"]
        moved = kindle(path, {"act": "play:3", "rev": turn["rev"]})[1]["table"]
        self.assertEqual([seat["text"] for seat in moved["seats"]], ["2", "2"])

    def test_crazy_eights(self):
        from gzhub import tables
        rules = tables.GAMES["crazyeights"]
        rng = random.Random(19)
        for n in range(2, 7):
            names = list("ABCDEF")[:n]
            for _ in range(10):
                state = rules.new(n, {}, rng)
                self.assertEqual(len(state["hands"][0]), 7 if n == 2 else 5)
                self.assertNotEqual(state["pile"][0][0], "8")
                for _turn in range(500):
                    cards = state["deck"] + state["pile"] + sum(state["hands"], [])
                    self.assertEqual((len(cards), len(set(cards))), (52, 52))
                    if rules.result(state):
                        break
                    seat = state["turn"]
                    view = rules.view(state, seat, names)
                    actions = [card["act"] for a in view["areas"] for card in a.get("cards", []) if "act" in card]
                    actions.extend(b["id"] for b in view["buttons"])
                    self.assertCountEqual(actions, rules.moves(state))
                    rules.act(state, seat, rng.choice(actions), None, rng)
                else:
                    self.fail("round did not end")
                self.assertFalse(state["hands"][rules.result(state)["winner"]])

    def test_eights_draw_and_pass(self):
        from gzhub import tables
        rules = tables.GAMES["crazyeights"]
        state = dict(n=2, turn=0, hands=[["7D"], ["4C"]], deck=[], pile=["8S", "AH"], suit="H", passed=[])

        def act(name):
            return rules.act(state, state["turn"], name, None, random.Random(1))

        for name in ("play:7D", "play:4C", "suit:H", "pass"):
            with self.assertRaises(tables.Refused):
                act(name)
        self.assertEqual(act("draw"), "drew a card")
        self.assertEqual((state["turn"], state["pile"]), (0, ["AH"]))
        act("play:8S")
        with self.assertRaises(tables.Refused):
            act("draw")
        act("suit:D")
        self.assertEqual((state["turn"], state["suit"]), (1, "D"))
        act("draw")
        self.assertEqual(state["turn"], 0)
        act("play:7D")
        self.assertEqual(rules.result(state), {"winner": 0})
        state = dict(n=2, turn=0, hands=[["7D"], ["4C"]], deck=[], pile=["AH"], suit="H", passed=[])
        act("pass")
        act("pass")
        self.assertEqual(rules.result(state), {"winner": None})

    def test_eights_private_hands(self):
        from gzhub import tables
        self.hub.table_rng = random.Random(0)
        kindle = self.kindle(self.maya)
        status, lobby = self.will.ask("/play/api/start", {"kind": "crazyeights", "invite": [self.maya_id]})
        self.assertEqual(status, 200)
        gid = lobby["id"]
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        path = "/api/v1/games/%d/table" % gid
        theirs = kindle(path)[1]["table"]
        mine = self.will.ask("/play/api/%d" % gid)[1]["table"]
        self.assertEqual((theirs["v"], theirs["my_turn"], mine["my_turn"]), (7, True, False))
        hands = [{(c["t"], c["suit"]) for c in v["areas"][-1]["cards"]} for v in (theirs, mine)]
        self.assertEqual((len(hands[0]), len(hands[1]), hands[0] & hands[1]), (7, 7, set()))
        self.assertNotIn("act", json.dumps(mine["areas"]))
        watching = tables.view(self.hub, self.hub.games.game(gid), None)
        self.assertEqual([a["type"] for a in watching["areas"]], ["text"])
        self.assertEqual(kindle(path, {"act": "play:QD", "rev": theirs["rev"]})[1]["error"], "bad_move")
        choose = kindle(path, {"act": "play:8S", "rev": theirs["rev"]})[1]["table"]
        self.assertEqual(kindle(path, {"act": "suit:C", "rev": theirs["rev"]})[1]["error"], "stale")
        self.assertFalse(kindle(path, {"act": "suit:C", "rev": choose["rev"]})[1]["table"]["my_turn"])
        self.assertTrue(self.will.ask("/play/api/%d" % gid)[1]["table"]["my_turn"])

    def test_what_five_dice_score(self):
        from gzhub import tables_fivedice as fd
        for box, dice, want in (("ones", [1, 1, 3, 4, 1], 3), ("sixes", [6, 6, 6, 6, 6], 30), ("fours", [1, 2, 3, 5, 6], 0),
                                ("three", [2, 2, 2, 5, 6], 17), ("three", [2, 2, 3, 5, 6], 0), ("four", [4, 4, 4, 4, 1], 17), ("four", [4, 4, 4, 1, 1], 0),
                                ("house", [3, 3, 5, 5, 5], 25), ("house", [3, 3, 3, 3, 5], 0), ("house", [5, 5, 5, 5, 5], 0),
                                ("small", [1, 2, 3, 4, 4], 30), ("small", [3, 4, 5, 6, 1], 30), ("small", [1, 2, 3, 5, 6], 0),
                                ("large", [1, 2, 3, 4, 5], 40), ("large", [6, 5, 4, 3, 2], 40), ("large", [1, 2, 3, 4, 6], 0),
                                ("five", [2, 2, 2, 2, 2], 50), ("five", [2, 2, 2, 2, 3], 0), ("chance", [1, 2, 3, 4, 6], 16)):
            self.assertEqual(fd.score(box, dice), want, (box, dice))
        # the 35 more comes at 63 in the first six boxes
        card = {"ones": 3, "twos": 6, "threes": 9, "fours": 12, "fives": 15, "sixes": 18, "chance": 20}
        self.assertEqual((fd.upper_sum(card), fd.total_of(card), fd.total_of(dict(card, ones=2))), (63, 118, 82))

    def test_games_played_to_the_end_by_the_rules(self):
        """Many games played through with whatever the table offers, by chance: every one ends, with every box of
        everyone still playing filled once, and the winner is whoever has the most."""
        from gzhub import tables, tables_fivedice as fd
        rules, rng = tables.GAMES["fivedice"], random.Random(11)
        for _game in range(150):
            n = rng.randint(2, 6)
            state = rules.new(n, rules.setup(n), rng)
            names = ["p%d" % i for i in range(n)]
            steps = 0
            while rules.result(state) is None and "gave_up" not in state:
                seat = rules.turn(state)
                view = rules.view(state, seat, names)
                acts = self.acts(view)
                for other in range(n):
                    if other != seat:
                        theirs = rules.view(state, other, names)
                        self.assertEqual((self.acts(theirs), theirs["buttons"]), ([], []), "only whoever's turn it is can do anything")
                        self.assertRaises(tables.Refused, rules.act, state, other, "roll", None, rng)
                if rng.random() < 0.01 and n - len(state.get("out", [])) > 1:
                    rules.resign(state, seat)
                elif view["buttons"] and (not acts or rng.random() < 0.6):
                    self.assertEqual(view["buttons"][0]["id"], "roll")
                    keep = [i for i in range(5) if rng.random() < 0.5][:4] if state["rolls"] else None
                    before = list(state["dice"])
                    rules.act(state, seat, "roll", keep, rng)
                    self.assertTrue(all(state["dice"][i] == before[i] for i in keep or []) and all(1 <= v <= 6 for v in state["dice"]), "kept dice stay")
                else:
                    self.assertEqual(len(acts), len(rules.left(state, seat)))
                    rules.act(state, seat, rng.choice(acts), None, rng)
                steps += 1
                self.assertTrue(steps < 13 * 6 * 4 + 20, "it ends")
            playing = [s for s in range(n) if s not in state.get("out", [])]
            if "gave_up" not in state:
                result = rules.result(state)
                self.assertTrue(all(sorted(state["cards"][s]) == sorted(fd.BOXES) for s in playing))
                best = max(result["scores"][s] for s in playing)
                self.assertEqual(result["winner"], ([s for s in playing if result["scores"][s] == best] + [None])[0] if [result["scores"][s] for s in playing].count(best) == 1 else None)

    def test_a_game_on_a_kindle_and_the_page(self):
        from unittest import mock
        from gzhub import tables
        self.hub.table_rng = random.Random(5)
        kindle = self.kindle()
        # Will starts an open game for two on his Kindle: it waits in its lobby
        status, made = kindle("/api/v1/games", {"kind": "fivedice", "open": True, "setup": tables.GAMES["fivedice"].setup(2)})
        self.assertEqual(status, 200, made)
        gid = made["game"]["id"]
        lobby = kindle("/api/v1/games/%d/table" % gid)[1]["table"]
        self.assertEqual((lobby["state"], lobby["status"], lobby["buttons"], lobby["v"], lobby["rev"]),
                         ("lobby", "Waiting for 1 more to join. Anyone on the hub can join from their Kindle or the hub's page.", [], 1, 0))
        # (the hub says it referees tables: a Kindle told nothing of them by an older hub says the hub needs updating)
        self.assertEqual((made["game"]["tables"], made["game"]["setup"]), (True, {"table": 1, "seats": 2}))
        self.assertEqual(kindle("/api/v1/games/%d/table" % gid, {"act": "roll"}), (409, {"error": "not_started", "why": tables.WHY["not_started"]}))
        self.assertEqual(kindle("/api/v1/games/%d/table" % gid, {"act": "start"})[1]["error"], "too_few")
        # a table isn't any game: a Mancala has none
        other = kindle("/api/v1/games", {"kind": "mancala", "setup": {"rules": 1, "seats": 2}, "turn": self.will_id})[1]["game"]["id"]
        self.assertEqual(kindle("/api/v1/games/%d/table" % other)[0], 404)
        # the rules are the hub's: whatever a Kindle says of them, the setup is the hub's own; and a Kindle puts nothing
        # on a table's list itself, a win least of all. Maya's Kindle joins that one: the last seat, so the hub deals
        odd = kindle("/api/v1/games", {"kind": "fivedice", "open": True, "setup": {"table": 9, "seats": 40, "hands": True, "every": 5}, "turn": self.will_id})[1]["game"]
        self.assertEqual((odd["setup"], odd["turn"], odd["seats"]), ({"table": 1, "seats": 2}, None, 2))
        for part, body in (("events", {"kind": "move", "after": odd["seq"], "body": {}, "over": {"winner": self.will_id}}),
                           ("glance", {"glance": {"text": "x"}}), ("draw", {}), ("skip", {})):
            self.assertEqual(kindle("/api/v1/games/%d/%s" % (odd["id"], part), body), (409, {"error": "hub_referees"}), part)
        hers = self.kindle(self.maya)
        status, joined = hers("/api/v1/games/%d/join" % odd["id"], {})
        self.assertEqual((status, joined["game"]["turn"], joined["game"]["state"], tables.load(self.hub.db, odd["id"])[1]), (200, self.will_id, "playing", 1))
        self.assertEqual(hers("/api/v1/games/%d/table" % odd["id"])[1]["table"]["status"], "will's turn.")
        self.assertEqual(self.will.ask("/play/api/%d/move" % odd["id"], {"after": 0})[0], 404)  # (the page's games' own moves aren't a table's)
        self.assertEqual(kindle("/api/v1/games/%d/close" % odd["id"], {})[0], 200)
        # Maya sees the first on her board and joins on the page: the seats are taken, so it begins, Will first
        card = next(c for c in self.maya.ask("/play/api/board")[1]["games"] if c["kind"] == "fivedice")
        self.assertEqual((card["tab"], card["title"], card["table"], card["badge"], [r["can_join"] for r in card["rooms"]], card["seat_choices"]),
                         ("tables", "Five Dice", True, "Open game", [True], [2, 3, 4]))
        status, state = self.maya.ask("/play/api/%d/join" % gid, {})
        table = state["table"]
        self.assertEqual((status, table["state"], table["status"], table["me"], table["my_turn"], [s["name"] for s in table["seats"]], state["may_resign"]),
                         (200, "playing", "will's turn.", 1, False, ["will", "Maya"], True))
        game = self.hub.games.game(gid)
        self.assertEqual((game["turn"], game["state"], self.hub.games.events(gid)[-1]["kind"]), (self.will_id, "playing", "table"))
        self.assertEqual(self.hub.games.summary(self.will_id)["your_turn"], 2)  # (this one, and the Mancala he started)
        # Will rolls on his Kindle: five dice, two rolls left; then keeps two and rolls the others
        his = kindle("/api/v1/games/%d/table" % gid)[1]["table"]
        self.assertEqual((his["status"], [b["id"] for b in his["buttons"]], his["areas"][0]["pick"], self.acts(his)), ("Your turn: roll the dice.", ["roll"], False, []))
        status, rolled = kindle("/api/v1/games/%d/table" % gid, {"act": "roll", "rev": his["rev"]})
        his = rolled["table"]
        dice = [d["v"] for d in his["areas"][0]["dice"]]
        self.assertTrue(status == 200 and all(1 <= v <= 6 for v in dice) and his["areas"][0]["pick"] and len(self.acts(his)) == 13, his)
        # (a view says the newest layout its own areas need, so a Kindle that knows only this one plays on when others come;
        # an area of a kind the hub has no number for would be the newest there is)
        self.assertEqual((his["v"], sorted(set(a["type"] for a in his["areas"])), [tables.AREA_V[k] for k in ("dice", "sheet", "text")], tables.VIEW >= 2),
                         (1, ["dice", "sheet"], [1, 1, 1], True))
        with mock.patch.object(tables, "VIEW", 3), mock.patch.dict(tables.AREA_V, {"dice": 2}):
            self.assertEqual(kindle("/api/v1/games/%d/table" % gid)[1]["table"]["v"], 2)
        with mock.patch.object(tables, "VIEW", 3), mock.patch.dict(tables.AREA_V, clear=True):
            self.assertEqual(kindle("/api/v1/games/%d/table" % gid)[1]["table"]["v"], 3)
        self.assertEqual((his["status"], his["buttons"][0]["label"], his["note"]),
                         ("Your turn: keep the dice you like and roll again (2 left), or fill a box.", "Roll again (2 left)", "You rolled %s." % " ".join(map(str, dice))))
        # (a move on the table as it was, a double tap: refused, and nothing rolls twice)
        self.assertEqual(kindle("/api/v1/games/%d/table" % gid, {"act": "roll", "rev": his["rev"] - 1, "pick": []})[1]["error"], "stale")
        # (Maya can't move, and sees no dice to keep or boxes to fill; she sees what Will rolled)
        hers = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((self.maya.ask("/play/api/%d/act" % gid, {"act": "roll", "rev": hers["table"]["rev"]})[1]["error"], self.acts(hers["table"]), hers["table"]["buttons"],
                          hers["table"]["note"], hers["table"]["status"], [d["v"] for d in hers["table"]["areas"][0]["dice"]]),
                         ("not_your_turn", [], [], "will rolled %s." % " ".join(map(str, dice)), "will's turn: 2 rolls left.", dice))
        again = kindle("/api/v1/games/%d/table" % gid, {"act": "roll", "rev": his["rev"], "pick": [0, 3]})[1]["table"]
        kept = [d["v"] for d in again["areas"][0]["dice"]]
        self.assertEqual((kept[0], kept[3], [d["held"] for d in again["areas"][0]["dice"]]), (dice[0], dice[3], [True, False, False, True, False]))
        self.assertEqual(kindle("/api/v1/games/%d/table" % gid, {"act": "roll", "rev": again["rev"], "pick": [0, 1, 2, 3, 4]})[1]["error"], "bad_move")  # (nothing left to roll)
        # he fills Chance: the turn is Maya's, and the hub's list of the game says what he did
        from gzhub import tables_fivedice as fd
        done = kindle("/api/v1/games/%d/table" % gid, {"act": "score:chance", "rev": again["rev"]})[1]["table"]
        self.assertEqual((done["status"], done["my_turn"], done["seats"][0]["text"], done["note"]), ("Maya's turn.", False, str(sum(kept)), "You scored %d in Chance." % sum(kept)))
        self.assertEqual(kindle("/api/v1/games/%d/table" % gid, {"act": "score:chance", "rev": done["rev"]})[1]["error"], "not_your_turn")
        game = self.hub.games.game(gid)
        self.assertEqual((game["turn"], game["glance"]["text"], self.hub.games.events(gid)[-1]["body"]["t"]),
                         (self.maya_id, "will %d · Maya 0" % sum(kept), "scored %d in Chance" % sum(kept)))
        # the rest of the game, a roll and the first box each turn: Will on his Kindle, Maya on the page
        for _turn in range(25):
            game = self.hub.games.game(gid)
            if game["turn"] == self.will_id:
                view = kindle("/api/v1/games/%d/table" % gid, {"act": "roll"})[1]["table"]
                view = kindle("/api/v1/games/%d/table" % gid, {"act": self.acts(view)[0], "rev": view["rev"]})[1]["table"]
            else:
                view = self.maya.ask("/play/api/%d/act" % gid, {"act": "roll"})[1]["table"]
                self.assertEqual(self.maya.ask("/play/api/%d/act" % gid, {"act": "score:chance" if "score:chance" not in self.acts(view) else "score:nothing"})[1]["error"], "bad_move")
                view = self.maya.ask("/play/api/%d/act" % gid, {"act": self.acts(view)[0], "rev": view["rev"]})[1]["table"]
        over = self.hub.games.game(gid)
        totals = [fd.total_of(c) for c in tables.load(self.hub.db, gid)[0]["cards"]]
        winner = 0 if totals[0] == totals[1] else (self.will_id, self.maya_id)[totals[1] > totals[0]]
        self.assertEqual((over["state"], over["turn"], over["result"]), ("over", None, {"winner": winner, "scores": {str(self.will_id): totals[0], str(self.maya_id): totals[1]}}))
        self.assertEqual(over["glance"], {"text": "will %d · Maya %d" % tuple(totals), "winner": winner})
        last = kindle("/api/v1/games/%d/table" % gid)[1]["table"]
        want = "It's a tie." if not winner else "You won!" if winner == self.will_id else "Maya won."
        self.assertEqual((last["state"], last["status"], last["buttons"], self.acts(last), last["my_turn"]),
                         ("over", "%s will %d · Maya %d" % (want, totals[0], totals[1]), [], [], False))
        self.assertEqual(kindle("/api/v1/games/%d/table" % gid, {"act": "roll"})[1]["error"], "over")
        # the page asks to play again, Five Dice first; and the portal's page of the game has the scores
        again = self.maya.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual((again["kinds"][0], again["with"]), ({"kind": "fivedice", "title": "Five Dice"}, ["will"]))
        page = self.web.get("/games/%d" % gid)[1]
        self.assertTrue('data-board="table"' in page and "scored %d in Chance." % sum(kept) in page and "The game began." in page, "the portal's page of a table")
        self.assertEqual(again["category"], "tables")
        choices = {c["id"]: c["kinds"] for c in again["categories"]}
        self.assertIn("propertysets", choices["cards"])
        self.assertNotIn("fivedice", choices["tables"])
        status, nxt = self.maya.ask("/play/api/%d/again" % gid, {"kind": "fivedice"})
        self.assertEqual((status, nxt["table"]["state"], nxt["table"]["status"]), (200, "lobby", "Waiting for will to answer."))

    def test_starting_sooner_giving_up_and_closing(self):
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam = Client(self.port, self.hub.config.prefix)
        sam.post("/login", {"username": "sam", "password": "sam's long password"})
        sam = self.browser(sam)
        sam_id = self.hub.db.user_by_name("sam")["id"]
        # Will asks Maya and Sam: a table for three; Maya says yes, Sam hasn't answered
        gid = self.will.ask("/play/api/start", {"kind": "fivedice", "invite": [self.maya_id, sam_id]})[1]["id"]
        self.assertEqual(self.hub.games.game(gid)["seats"], 3)
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["table"]["status"], "Waiting for Maya and sam to answer.")
        hers = self.maya.ask("/play/api/%d/join" % gid, {})[1]["table"]
        self.assertEqual((hers["state"], hers["status"], hers["buttons"]), ("lobby", "Waiting for sam to answer. will can start it sooner.", []))
        his = self.will.ask("/play/api/%d" % gid)[1]["table"]
        self.assertEqual((his["status"], his["buttons"]), ("Waiting for sam to answer. Or start now with the two of you.", [{"id": "start", "label": "Start with 2", "main": True}]))
        # only whoever made it starts it sooner; then it's a table for two, and Sam isn't asked any more
        self.assertEqual(self.maya.ask("/play/api/%d/act" % gid, {"act": "start"})[1]["error"], "not_maker")
        started = self.will.ask("/play/api/%d/act" % gid, {"act": "start"})[1]
        game = self.hub.games.game(gid)
        self.assertEqual((started["table"]["state"], game["seats"], game["invited"], game["players"], started["table"]["status"]),
                         ("playing", 2, [], [self.will_id, self.maya_id], "Your turn: roll the dice."))
        self.assertEqual((sam.ask("/play/api/%d" % gid)[0], self.will.ask("/play/api/%d/act" % gid, {"act": "start"})[1]["error"]), (404, "started"))
        # with two, giving up is the other's win
        over = self.maya.ask("/play/api/%d/resign" % gid, {})[1]
        self.assertEqual((over["state"], over["table"]["status"][:9], self.hub.games.game(gid)["result"]["winner"]), ("over", "will won.", self.will_id))
        # with three, the game goes on without whoever gave up: their turn is passed over
        gid = self.will.ask("/play/api/start", {"kind": "fivedice", "invite": [self.maya_id, sam_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        table = sam.ask("/play/api/%d/join" % gid, {})[1]["table"]
        self.assertEqual((table["state"], table["status"], len(table["seats"])), ("playing", "will's turn.", 3))
        table = self.maya.ask("/play/api/%d/resign" % gid, {})[1]
        self.assertEqual((table["state"], table["may_resign"], [s["out"] for s in table["table"]["seats"]], table["table"]["note"]), ("playing", False, [False, True, False], "You gave up."))
        self.assertEqual(self.maya.ask("/play/api/%d/resign" % gid, {})[1]["error"], "out")
        view = self.will.ask("/play/api/%d/act" % gid, {"act": "roll"})[1]["table"]
        view = self.will.ask("/play/api/%d/act" % gid, {"act": self.acts(view)[0]})[1]["table"]
        self.assertEqual((view["status"], self.hub.games.game(gid)["turn"]), ("sam's turn.", sam_id))
        # a manager closes it: nobody wins, and the table says so
        closed = self.will.ask("/play/api/%d/close" % gid, {})[1]
        # (with the scores as they stood)
        self.assertEqual((closed["state"], closed["status"]), ("over", closed["table"]["status"]))
        self.assertRegex(closed["status"], r"^This game was closed on the hub\. Nobody wins\. will \d+ · Maya 0 · sam 0$")
        # the household can turn it off like any game, and a turn limit doesn't make a table's turn one to skip
        self.web.post("/games/settings", {"csrf": self.web.csrf(), "on_mancala": "1", "pace": "1"})
        self.assertEqual(self.will.ask("/play/api/start", {"kind": "fivedice"})[1]["error"], "kind_off")
        self.web.post("/games/settings", {"csrf": self.web.csrf(), "on_fivedice": "1", "pace": "1"})
        gid = self.will.ask("/play/api/start", {"kind": "fivedice"})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        self.hub.db.run("UPDATE games SET updated_at = updated_at - 3 * 86400 WHERE id = ?", (gid,))
        self.assertEqual((self.hub.games.game(gid)["late"], self.hub.games.skip(gid, self.maya_id)), (False, (None, "not_late")))

    def fours(self, grid):
        """Every line of four of one seat's discs in a frame, found by looking at each place: {(seat, places)}."""
        out = set()
        for r in range(6):
            for c in range(7):
                for dr, dc in ((0, 1), (1, 0), (1, 1), (1, -1)):
                    places = [(r + dr * i, c + dc * i) for i in range(4)]
                    if all(0 <= rr < 6 and 0 <= cc < 7 for rr, cc in places):
                        seats = {grid[rr][cc] for rr, cc in places}
                        if len(seats) == 1 and None not in seats:
                            out.add((grid[r][c], tuple(places)))
        return out

    def test_four_in_a_row_by_the_rules(self):
        """Many games played through by chance: each ends in 42 discs at most; a win is four of the winner's own in
        a line and nobody else's; a draw is a full frame with no four; no disc hangs over an empty place."""
        from gzhub import tables, tables_fourinarow as four
        rules, rng = tables.GAMES["fourinarow"], random.Random(4)
        ends = {"win": 0, "draw": 0}
        for _game in range(1500):
            state = rules.new(2, rules.setup(2), rng)
            self.assertEqual((state["turn"], state["moves"]), (state["first"], 0))
            while rules.result(state) is None:
                seat = rules.turn(state)
                view, theirs = rules.view(state, seat, ["a", "b"]), rules.view(state, 1 - seat, ["a", "b"])
                area = view["areas"][0]
                acts = [a for a in area["col_acts"] if a]
                self.assertEqual(sorted(acts), sorted(c["act"] for row in area["cells"] for c in row if c.get("act")))
                self.assertTrue(theirs["areas"][0]["col_acts"] is None and not any(c.get("act") for row in theirs["areas"][0]["cells"] for c in row))
                self.assertRaises(tables.Refused, rules.act, state, 1 - seat, acts[0], None, rng)
                rules.act(state, seat, rng.choice(acts), None, rng)
                self.assertTrue(state["moves"] <= 42)
            found, result = self.fours(state["grid"]), rules.result(state)
            if result["winner"] is None:
                self.assertTrue(not found and state["moves"] == 42 and state["win"] is None)
                ends["draw"] += 1
            else:
                self.assertTrue(found and all(seat == result["winner"] for seat, _p in found))
                self.assertEqual([tuple(p) for p in state["win"]], sorted({p for _s, places in found for p in places}))
                ends["win"] += 1
            for col in range(7):
                column = [state["grid"][row][col] for row in range(6)]
                self.assertEqual(column, sorted(column, key=lambda v: v is not None), "a disc over an empty place")
            self.assertEqual(rules.turn(state), None)
        self.assertTrue(ends["win"] > 1000 and ends["draw"] > 0, ends)
        # the lines, each way; a full column takes no more; nonsense is refused
        for drops, line in (((0, 1, 0, 1, 0, 1, 0), [[2, 0], [3, 0], [4, 0], [5, 0]]),                 # up and down
                            ((0, 0, 1, 1, 2, 2, 3), [[5, 0], [5, 1], [5, 2], [5, 3]]),                 # across
                            ((0, 1, 1, 2, 2, 3, 2, 3, 3, 6, 3), [[2, 3], [3, 2], [4, 1], [5, 0]]),     # a slant up to the right
                            ((6, 5, 5, 4, 4, 3, 4, 3, 3, 0, 3), [[2, 3], [3, 4], [4, 5], [5, 6]])):    # and to the left
            state = rules.new(2, rules.setup(2), random.Random(1))
            first = state["first"]
            for col in drops:
                rules.act(state, rules.turn(state), "drop:%d" % col, None, rng)
            self.assertEqual((state["win"], rules.result(state), four.lowest(state["grid"], drops[-1]) is not None), (line, {"winner": first}, True), drops)
        state = rules.new(2, rules.setup(2), random.Random(1))
        for _n in range(6):
            rules.act(state, rules.turn(state), "drop:3", None, rng)
        for bad in ("drop:3", "drop:7", "drop:-1", "drop:x", "drop:", "drop:03", "roll", "score:chance"):
            self.assertRaises(tables.Refused, rules.act, state, rules.turn(state), bad, None, rng)
        self.assertEqual((rules.view(state, rules.turn(state), ["a", "b"])["areas"][0]["col_acts"][3], state["moves"]), (None, 6))

    def test_four_in_a_row_on_a_kindle_and_the_page(self):
        from gzhub import tables
        self.hub.table_rng = random.Random(2)
        kindle = self.kindle(self.maya)
        # Will starts one on the page; its card is on the Tables tab, for two only
        status, lobby = self.will.ask("/play/api/start", {"kind": "fourinarow"})
        gid = lobby["id"]
        card = next(c for c in self.maya.ask("/play/api/board")[1]["games"] if c["kind"] == "fourinarow")
        self.assertEqual((status, lobby["table"]["state"], card["tab"], card["title"], card.get("seat_choices"), card["what"]),
                         (200, "lobby", "tables", "Four in a Row", None, tables.GAMES["fourinarow"].WHAT))
        # Maya joins from her Kindle: the hub deals, and chooses who goes first (their discs are the dark ones)
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        hers, his = kindle("/api/v1/games/%d/table" % gid)[1]["table"], self.will.ask("/play/api/%d" % gid)[1]["table"]
        self.assertEqual((hers["v"], hers["state"], hers["my_turn"] != his["my_turn"], [a["type"] for a in hers["areas"]], hers["buttons"]), (2, "playing", True, ["grid"], []))
        first_is_will = his["my_turn"]
        self.assertEqual([s["tone"] for s in his["seats"]], [0, 1] if first_is_will else [1, 0])
        self.assertEqual((his["areas"][0]["mine"], hers["areas"][0]["mine"]), (0, 1) if first_is_will else (1, 0))
        self.assertEqual(self.hub.games.game(gid)["turn"], self.will_id if first_is_will else self.maya_id)

        def drop(will, col, rev=None):
            body = {"act": "drop:%d" % col}
            if rev is not None:
                body["rev"] = rev
            if will:
                status, got = self.will.ask("/play/api/%d/act" % gid, body)
                return status, (got["table"] if status == 200 else got)
            status, got = kindle("/api/v1/games/%d/table" % gid, body)
            return status, (got["table"] if status == 200 else got)
        # whoever is first sees where a disc would land in each column; the other sees nothing to press, and can't drop
        first, second = (his, hers) if first_is_will else (hers, his)
        grid = first["areas"][0]
        self.assertEqual((first["status"], grid["look"], grid["cols"], grid["rows"], grid["col_acts"], [c.get("m") for c in grid["cells"][5]], grid["cells"][4][0]),
                         ("Your turn: choose a column for your disc.", "holes", 7, 6, ["drop:%d" % c for c in range(7)], ["drop"] * 7, {}))
        self.assertEqual((second["status"], second["areas"][0]["col_acts"], second["areas"][0]["cells"][5][0]),
                         ("%s's turn." % ("will" if first_is_will else "Maya"), None, {}))
        self.assertEqual(drop(not first_is_will, 3)[1]["error"], "not_your_turn")
        # four in the first column for the first, three in the second for the other: the last disc is marked, then the line
        status, view = drop(first_is_will, 0, first["rev"])
        self.assertEqual((status, view["areas"][0]["cells"][5][0], view["my_turn"], view["note"]), (200, {"p": 0, "m": "last"}, False, "You dropped a disc in column 1."))
        self.assertEqual(drop(first_is_will, 0, first["rev"])[1]["error"], "stale")  # (a double tap)
        for turn in range(5):
            status, view = drop(first_is_will if turn % 2 else not first_is_will, 0 if turn % 2 else 1)
            self.assertEqual(status, 200, view)
        self.assertEqual((view["areas"][0]["cells"][3][0], view["areas"][0]["cells"][4][0], view["areas"][0]["cells"][3][1], self.hub.games.game(gid)["glance"]["text"]),
                         ({"p": 0}, {"p": 0}, {"p": 1, "m": "last"}, "6 discs in"))
        # (the other has three in a line too: the first drops the fourth and wins)
        status, won = drop(first_is_will, 0)
        over = self.hub.games.game(gid)
        winner = self.will_id if first_is_will else self.maya_id
        self.assertEqual((status, won["state"], won["status"], won["winner"], won["my_turn"], [won["areas"][0]["cells"][r][0] for r in (2, 3, 4, 5)], won["areas"][0]["col_acts"]),
                         (200, "over", "You won!", 0 if first_is_will else 1, False, [{"p": 0, "m": "win"}] * 4, None))
        self.assertEqual((over["state"], over["result"], over["glance"], over["turn"]),
                         ("over", {"winner": winner}, {"text": "Four in a line in 7 moves", "winner": winner}, None))
        lost = kindle("/api/v1/games/%d/table" % gid)[1]["table"] if first_is_will else self.will.ask("/play/api/%d" % gid)[1]["table"]
        self.assertEqual((lost["status"], lost["note"], drop(not first_is_will, 4)[1]["error"]),
                         ("%s won." % ("will" if first_is_will else "Maya"), "%s dropped a disc in column 1." % ("will" if first_is_will else "Maya"), "over"))
        # the page asks to play again, and the portal's page of the game says what happened
        again = self.will.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual((again["kinds"][0], "fivedice" in [k["kind"] for k in again["kinds"]]), ({"kind": "fourinarow", "title": "Four in a Row"}, True))
        page = self.web.get("/games/%d" % gid)[1]
        self.assertTrue("dropped a disc in column 1." in page and "The game began." in page and "Four in a Row" in page, "the portal's page of the game")
        # a frame that fills with no four: nobody wins, and both are told so
        self.hub.table_rng = random.Random(4)
        rules, rng = tables.GAMES["fourinarow"], random.Random(4)
        drawn = None
        while drawn is None:
            state, moves = rules.new(2, rules.setup(2), rng), []
            while rules.result(state) is None:
                col = rng.choice([c for c in range(7) if state["grid"][0][c] is None])
                moves.append(col)
                rules.act(state, rules.turn(state), "drop:%d" % col, None, rng)
            drawn = moves if rules.result(state)["winner"] is None else None
        gid = self.will.ask("/play/api/start", {"kind": "fourinarow"})[1]["id"]
        kindle("/api/v1/games/%d/join" % gid, {})
        first_is_will = self.will.ask("/play/api/%d" % gid)[1]["table"]["my_turn"]
        for n, col in enumerate(drawn):
            status, view = drop(first_is_will if n % 2 == 0 else not first_is_will, col)
            self.assertEqual(status, 200, view)
        over = self.hub.games.game(gid)
        self.assertEqual((view["state"], view["status"], view["winner"], over["result"], over["glance"]),
                         ("over", "The frame is full with no four in a line: a draw.", None, {"winner": 0}, {"text": "The frame filled: a draw", "winner": 0}))

    # ---------------------------------------------------------------- Category Rush (gzhub/tables_categoryrush.py)
    RUSH_WORDS = {  # (things to write for a letter: some said two ways, to be told for the same)
        "plain": ["%sanana", "%sread", "%sell", "%sutton", "%sox"],
        "same": ["The %sanana", "%sANANA!", "a %sanana ", "%s-anana"],
    }

    def rush_score(self, letter, answers, objections, ins):
        """What a round's answers score, worked out another way than the rules do: {seat: [points a category]}.
        `answers`: {seat: [texts]}; `objections`: {(category, seat): {objectors}}."""
        import collections
        import unicodedata

        def norm(text):
            text = unicodedata.normalize("NFD", text)
            text = "".join(ch for ch in text if unicodedata.category(ch) != "Mn").lower().strip()
            text = re.sub(r"^(a|an|the)\s+", "", text)
            return re.sub(r"[^0-9a-z]", "", "".join(ch for ch in text if ch.isalnum() and ch.isascii() or ch.isalnum()))

        count = len(next(iter(answers.values())))
        out = {s: [0] * count for s in ins}
        for c in range(count):
            fits = {s: norm(answers[s][c]) for s in ins if answers[s][c] and norm(answers[s][c]).startswith(letter.lower())}
            tally = collections.Counter(fits.values())
            for s, text in fits.items():
                against = len([o for o in objections.get((c, s), ()) if o in ins and o != s])
                if tally[text] == 1 and not (len(ins) > 1 and against > (len(ins) - 1) / 2):
                    out[s][c] = 1
        return out

    def rush_same(self, letter, answers, ins, c, s):
        """Did someone else of `ins` write what `s` did for category `c` (both under the letter)?"""
        from gzhub import tables_categoryrush as cr
        mine = answers[s][c]
        return bool(mine) and cr.begins(mine, letter) and any(o != s and answers[o][c] and cr.key(answers[o][c]) == cr.key(mine) for o in ins)

    def test_category_rush_by_the_rules(self):
        """Many games played through by chance, each round scored a second way: an answer scores if it begins with
        the letter, nobody else wrote the same and most of the others don't object; nothing written is seen by
        anyone else till the round ends; every game ends after its rounds, the highest total winning."""
        from gzhub import tables, tables_categoryrush as cr
        rules, rng = tables.GAMES["categoryrush"], random.Random(2026)
        self.assertEqual((len(set(cr.CATEGORIES)), len(cr.CATEGORIES) >= 12 * 5, len(set(cr.LETTERS)), max(len(c) for c in cr.CATEGORIES) <= 30),
                         (len(cr.CATEGORIES), True, 20, True))
        self.assertEqual((cr.key("The Beatles"), cr.key(" an \u00c9clair!"), cr.begins("the beatles", "B"), cr.begins("apple", "B"), cr.begins("  ", "B"), cr.begins("!?", "B")),
                         ("beatles", "eclair", True, False, False, False))
        self.assertEqual((cr.clean("  a\tb\n c \x00 d  "), cr.clean("x" * 60), cr.clean(7), cr.clean(None), cr.clean("")), ("a b c d", "x" * 40, None, None, ""))
        for _game in range(160):
            n = rng.randint(2, 8)
            state = rules.new(n, rules.setup(n), rng)
            state["n"] = n
            names = ["p%d" % i for i in range(n)]
            now = 5000
            # set up by whoever sits first, and nobody else
            for _press in range(rng.randint(0, 6)):
                option = rng.choice(("minutes", "count", "rounds"))
                state["now"] = now
                self.assertRaises(tables.Refused, rules.act, state, rng.randint(1, n - 1), "opt:" + option, None, rng)
                rules.act(state, 0, "opt:" + option, None, rng)
            opts = dict(state["opts"])
            self.assertTrue(opts["minutes"] in cr.MINUTES and opts["count"] in cr.COUNTS and opts["rounds"] in cr.ROUNDS)
            letters, cats_seen, totals = [], [], [0] * n
            steps = 0
            while rules.result(state) is None and "gave_up" not in state:
                steps += 1
                self.assertTrue(steps < 40, "it ends")
                ins = [s for s in range(n) if s not in state.get("out", [])]
                self.assertEqual((state["phase"], sorted(rules.waits(state))), ("ready", sorted(s for s in ins if s not in state["ready"])))
                before = state["round"]
                # Ready, in any order; now and then whoever sits first doesn't wait
                order = list(ins)
                rng.shuffle(order)
                for s in order:
                    state["now"] = now
                    if state["round"] != before or rules.result(state) is not None:
                        break
                    if s == ins[0] and rng.random() < 0.3:
                        rules.act(state, s, "go", None, rng)
                    else:
                        rules.act(state, s, "ready", None, rng)
                if rules.result(state) is not None:
                    break
                self.assertEqual((state["round"], state["phase"], state["ends"]), (before + 1, "write", now + opts["minutes"] * 60))
                letter, cats = rules.letter(state), rules.cats(state)
                letters.append(letter)
                cats_seen += cats
                self.assertEqual((len(cats), len(set(cats_seen)), len(set(letters))), (opts["count"], len(cats_seen), len(letters)), "a new letter and new categories each round")
                # everyone writes: some of it the same as another's, some under the wrong letter, some nothing
                wrote = {s: [""] * len(cats) for s in ins}
                for s in ins:
                    for c in range(len(cats)):
                        roll = rng.random()
                        if roll < 0.2:
                            continue
                        wrong = rng.choice([x for x in cr.LETTERS if x != letter])
                        text = (rng.choice(self.RUSH_WORDS["plain"]) % (wrong if roll < 0.3 else letter)) if roll < 0.75 else rng.choice(self.RUSH_WORDS["same"]) % letter
                        state["now"] = now + 5
                        said = rules.act(state, s, "answer:%d" % c, "  " + text + "  ", rng)
                        self.assertTrue(isinstance(said, tables.Quiet), "an answer is kept quietly")
                        wrote[s][c] = cr.clean(text)
                # (nobody sees another's answers, in what they're shown or told, while the round is on)
                for s in ins:
                    view = rules.view(dict(state, now=now + 6), s, names)
                    form = next(a for a in view["areas"] if a["type"] == "form")
                    self.assertEqual([row["v"] for row in form["rows"]], wrote[s], "the form has what its own player wrote")
                    for row in form["rows"]:
                        row["v"] = ""
                    shown = json.dumps(view)
                    for o in ins:
                        for text in wrote[o]:
                            if text:
                                self.assertNotIn(text, shown, "and nothing of anyone's anywhere else")
                self.assertNotIn("anana", json.dumps(rules.view(dict(state, now=now + 6), None, names)) + rules.glance(state, names))
                # Done, or the clock; someone may give up in the middle of it
                quitter = rng.choice(ins) if len(ins) > 2 and rng.random() < 0.08 else None
                finishers = [s for s in ins if s != quitter and rng.random() < 0.7]
                for s in finishers:
                    state["now"] = now + 20
                    if state["phase"] != "write":
                        break
                    self.assertEqual(rules.act(state, s, "done", None, rng), "finished writing")
                    self.assertRaises(tables.Refused, rules.act, state, s, "answer:0", "late", rng)
                if quitter is not None:
                    state["now"] = now + 21
                    rules.resign(state, quitter)
                    ins = [s for s in ins if s != quitter]
                    del wrote[quitter]
                if state["phase"] == "write":
                    self.assertIsNone(rules.tick(state, state["ends"] - 1))
                    self.assertEqual(rules.tick(state, state["ends"]), "Time's up.")
                now += opts["minutes"] * 60 + 30
                self.assertEqual((state["phase"], rules.reviewing(state), state["ready"]), ("ready", True, []))
                self.assertRaises(tables.Refused, rules.act, state, ins[0], "answer:0", "late", rng)
                # objections, some taken back
                objections = {}
                for _o in range(rng.randint(0, 3 * len(ins))):
                    s, target, c = rng.choice(ins), rng.choice(ins), rng.randrange(len(cats))
                    state["now"] = now
                    text = wrote[target][c]
                    if s == target or not text or not cr.begins(text, letter) or self.rush_same(letter, wrote, ins, c, target):
                        self.assertRaises(tables.Refused, rules.act, state, s, "object:%d:%d" % (c, target), None, rng)
                        continue
                    said = rules.act(state, s, "object:%d:%d" % (c, target), None, rng)
                    held = objections.setdefault((c, target), set())
                    self.assertEqual(said, "took back an objection" if s in held else "objected to an answer")
                    held.symmetric_difference_update({s})
                expected = self.rush_score(letter, wrote, objections, ins)
                marks = rules.marks(state)
                for s in ins:
                    self.assertEqual([m["pts"] for m in marks[s]], expected[s], "round %d seat %d: %r" % (state["round"], s, [(m["t"], m["why"]) for m in marks[s]]))
                    totals[s] += sum(expected[s])
                self.assertEqual([rules.scores(state)[s] for s in ins], [totals[s] for s in ins])
                # what everyone is shown agrees with it, and only someone else's standing answer can be objected to
                for s in ins:
                    review = next(a for a in rules.view(dict(state, now=now), s, names)["areas"] if a["type"] == "answers")
                    self.assertEqual((review["head"], len(review["rows"])), (letter, len(cats)))
                    for c, row in enumerate(review["rows"]):
                        self.assertEqual([(cell["name"], cell["t"], cell["pts"]) for cell in row["cells"]], [(names[o], wrote[o][c], expected[o][c]) for o in ins])
                        for cell, o in zip(row["cells"], ins):
                            may = o != s and bool(wrote[o][c]) and cr.begins(wrote[o][c], letter) and not self.rush_same(letter, wrote, ins, c, o)
                            self.assertEqual(("act" in cell, cell.get("on", False)), (may, may and s in objections.get((c, o), ())))
            if "gave_up" in state:
                continue
            result, ins = rules.result(state), [s for s in range(n) if s not in state.get("out", [])]
            self.assertEqual((state["round"], state["folded"], [result["scores"][s] for s in ins]), (opts["rounds"], opts["rounds"], [totals[s] for s in ins]))
            best = max(totals[s] for s in ins)
            self.assertEqual(result["winner"], [s for s in ins if totals[s] == best][0] if [totals[s] for s in ins].count(best) == 1 else None)
            self.assertRaises(tables.Refused, rules.act, state, ins[0], "ready", None, rng)

    def test_category_rush_the_same_thing_twice_and_objections(self):
        """The same thing from two players scores for neither, and no objection changes that; an answer is struck
        when most of the others object; when one of a pair gives up the other's stands alone."""
        from gzhub import tables
        rules, rng = tables.GAMES["categoryrush"], random.Random(3)
        state = rules.new(4, rules.setup(4), rng)
        state["n"], state["now"] = 4, 100
        for s in range(4):
            rules.act(state, s, "ready", None, rng)
        letter = rules.letter(state)
        rules.act(state, 0, "answer:0", letter + "anana", rng)
        rules.act(state, 1, "answer:0", "the %sANANA" % letter.lower(), rng)
        rules.act(state, 2, "answer:0", letter + "read", rng)
        for s in range(4):
            rules.act(state, s, "done", None, rng)

        def stands():
            return [(m[0]["pts"], m[0]["why"]) for m in rules.marks(state)]
        self.assertEqual(stands(), [(0, "same"), (0, "same"), (1, None), (0, None)])
        for seat, target in ((2, 0), (2, 1), (3, 0), (0, 1), (1, 0), (2, 2), (0, 3)):
            self.assertRaises(tables.Refused, rules.act, state, seat, "object:0:%d" % target, None, rng)
        # one of the three others isn't most of them; two are
        rules.act(state, 0, "object:0:2", None, rng)
        self.assertEqual((stands()[2], rules.scores(state)), ((1, None), [0, 0, 1, 0]))
        rules.act(state, 1, "object:0:2", None, rng)
        self.assertEqual((stands()[2], rules.scores(state)), ((0, "struck"), [0, 0, 0, 0]))
        # (an objection to one of a pair, were there one, hands the other nothing)
        state["objections"]["0:1"] = [2, 3]
        self.assertEqual(stands()[:2], [(0, "same"), (0, "same")])
        del state["objections"]["0:1"]
        # seat 1 gives up: seat 0's answer stands alone and scores, and it can be objected to now. Seat 1's objection
        # to seat 2's answer no longer counts: one of the two others left isn't most of them
        rules.resign(state, 1)
        self.assertEqual((stands(), rules.scores(state)), ([(1, None), (0, None), (1, None), (0, None)], [1, 0, 1, 0]))
        self.assertEqual(rules.act(state, 2, "object:0:0", None, rng), "objected to an answer")
        self.assertEqual(stands()[0], (1, None))
        rules.act(state, 3, "object:0:0", None, rng)
        self.assertEqual((stands()[0], stands()[2], rules.scores(state)), ((0, "struck"), (1, None), [0, 0, 1, 0]))
        # (taken back: half of the others isn't most of them)
        self.assertEqual(rules.act(state, 2, "object:0:0", None, rng), "took back an objection")
        self.assertEqual((stands()[0], rules.scores(state)), ((1, None), [1, 0, 1, 0]))

    def test_category_rush_on_a_kindle_and_the_page(self):
        """A whole game for three: Will on the page, Maya on a Kindle, Sam on the page. Set up by whoever made it,
        Ready all round, answers written unseen (never on the game's list, in another's table or in the portal),
        Done and the clock, objections, the next round, and the end."""
        from gzhub import tables, tables_categoryrush as cr
        self.hub.table_rng = random.Random(5)
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam = Client(self.port, self.hub.config.prefix)
        sam.post("/login", {"username": "sam", "password": "sam's long password"})
        sam = self.browser(sam)
        sam_id = self.hub.db.user_by_name("sam")["id"]
        kindle = self.kindle(self.maya)
        g = self.hub.games
        status, lobby = self.will.ask("/play/api/start", {"kind": "categoryrush", "invite": [self.maya_id, sam_id]})
        gid = lobby["id"]
        card = next(c for c in self.will.ask("/play/api/board")[1]["games"] if c["kind"] == "categoryrush")
        self.assertEqual((status, lobby["table"]["state"], card["tab"], card["title"], card["seat_choices"], card["what"]),
                         (200, "lobby", "tables", "Category Rush", [2, 3, 4, 5, 6], tables.GAMES["categoryrush"].WHAT))
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)
        sam.ask("/play/api/%d/join" % gid, {})

        def page(who, act=None, pick=None, now=None):
            """The table as `who`'s page has it; or after what they did there."""
            if act is None:
                return who.ask("/play/api/%d" % gid)[1]["table"]
            body = {"act": act}
            if pick is not None:
                body["pick"] = pick
            status, got = who.ask("/play/api/%d/act" % gid, body)
            return got["table"] if status == 200 else (status, got["error"])

        def hers(act=None, pick=None):
            if act is None:
                return kindle("/api/v1/games/%d/table" % gid)[1]["table"]
            body = {"act": act, "rev": 0}  # (a table this far behind: nothing is refused for that in this game)
            if pick is not None:
                body["pick"] = pick
            status, got = kindle("/api/v1/games/%d/table" % gid, body)
            return got["table"] if status == 200 else (status, got["error"])

        # dealt with the three of them: nothing runs yet. Will, who made it, sets it up; the others can't
        his, theirs = page(self.will), hers()
        self.assertEqual((his["v"], his["state"], his["status"], [a["type"] for a in his["areas"]], [b["id"] for b in his["buttons"]]),
                         (3, "playing", "Yours to set up: press a line to change it. Then press Ready.", ["form", "text"], ["ready", "go"]))
        self.assertEqual(his["areas"][0]["rows"], [{"t": "Time for a round", "v": "5 minutes", "act": "opt:minutes", "press": True},
                                                    {"t": "Categories a round", "v": "6", "act": "opt:count", "press": True},
                                                    {"t": "Rounds", "v": "3", "act": "opt:rounds", "press": True}])
        self.assertEqual((theirs["status"], theirs["areas"][0]["rows"][0], theirs["areas"][1]["t"], [b["id"] for b in theirs["buttons"]], theirs["my_turn"]),
                         ("will sets the game up. Press Ready when you are.", {"t": "Time for a round", "v": "5 minutes"}, "Not yet: will, you, sam", ["ready"], True))
        self.assertEqual((hers("opt:minutes"), g.game(gid)["turn"], sorted(g.game(gid)["glance"]["wait"])), ((409, "bad_move"), None, sorted([self.will_id, self.maya_id, sam_id])))
        self.assertEqual(hers("ready")["status"], "You're ready. Waiting for the others.")
        # (a setting changed after someone said Ready: they're asked again)
        his = page(self.will, "opt:count")
        his = page(self.will, "opt:rounds")
        for _press in range(3):
            his = page(self.will, "opt:rounds")   # (3 → 4 → 5 → 1 → 2)
        self.assertEqual(([r["v"] for r in his["areas"][0]["rows"]], his["areas"][1]["t"], his["note"], hers()["buttons"][0]["id"]),
                         (["5 minutes", "8", "2"], "Not yet: you, Maya, sam", "You set 2 rounds.", "ready"))
        # everyone ready: round 1 begins, with a letter and eight categories, and the clock
        page(self.will, "ready")
        hers("ready")
        self.assertEqual(page(sam)["areas"][1]["t"], "Ready: will, Maya · Not yet: you")
        mine = page(sam, "ready")
        state = tables.load(self.hub.db, gid)[0]
        letter, cats = mine["areas"][0]["head"], [cr.CATEGORIES[i] for i in tables.GAMES["categoryrush"].cats(state)]
        self.assertEqual((mine["status"], [r["t"] for r in mine["areas"][0]["rows"]], mine["areas"][0]["rows"][0], [b for b in mine["buttons"]], 290 <= mine["areas"][0]["left"] <= 300),
                         ("Round 1 of 2. Write something beginning with %s for each of the 8." % letter, cats, {"t": cats[0], "v": "", "act": "answer:0", "max": 40},
                          [{"id": "done", "label": "Done", "main": True, "pick": "answers"}], True))
        self.assertTrue(letter in cr.LETTERS and len(set(cats)) == 8 and g.game(gid)["glance"]["text"].startswith("Round 1 of 2 · "))
        # written unseen: Maya's Kindle sends each as it's typed; nothing of it goes on the game's list or to anyone else
        seq, rev = g.game(gid)["seq"], hers()["rev"]
        secret = [letter + "anana", letter + "ell", "Zebra"]
        for i, text in enumerate(secret):
            got = hers("answer:%d" % i, "  %s  " % text)
            self.assertEqual((got["areas"][0]["rows"][i]["v"], got["rev"]), (text, rev))
        self.assertEqual((g.game(gid)["seq"], hers("answer:9", "x"), hers("answer:0", 7), hers("answer:0", "x" * 60)["areas"][0]["rows"][0]["v"]), (seq, (409, "bad_move"), (409, "bad_move"), "x" * 40))
        hers("answer:0", secret[0])
        leaks = json.dumps([page(self.will), page(sam), self.will.ask("/play/api/%d" % gid)[1], self.events(gid), g.game(gid), self.will.ask("/play/api/board")[1]]) \
            + self.web.get("/games/%d" % gid)[1] + "\n".join(self.log)
        for text in secret:
            self.assertNotIn(text, leaks)
        # Will writes the same first answer another way, and a second of his own; all of it sent with Done
        done = page(self.will, "done", ["the %sANANA!" % letter.lower(), None, letter + "utton", "", None, None, None, None])
        self.assertEqual((done["status"], done["buttons"], "act" in done["areas"][0]["rows"][0], done["areas"][0]["rows"][0]["v"], done["areas"][1]["t"]),
                         ("You're done. Waiting for Maya and sam.", [], False, "the %sANANA!" % letter.lower(), "Done: you · Not yet: Maya, sam"))
        self.assertEqual((page(self.will, "done"), page(self.will, "answer:1", "late"), page(sam, "done", ["one", "two"])), ((409, "bad_move"), (409, "bad_move"), (409, "bad_move")))
        self.assertEqual(hers("done")["areas"][1]["t"], "Done: will, you · Not yet: sam")
        # Sam writes nothing and doesn't press Done: the clock ends the round, whoever looks first
        late = tables.load(self.hub.db, gid)[0]["ends"] + 1
        self.assertEqual(tables.view(self.hub, g.game(gid), sam_id, now=late - 2)["areas"][0]["left"], 1)
        closed = tables.view(self.hub, g.game(gid), sam_id, now=late)
        self.assertEqual((closed["note"], [a["type"] for a in closed["areas"]], self.events(gid)[-1]["body"]["t"], self.events(gid)[-1]["body"].get("clock"), self.events(gid)[-1]["by"]),
                         ("Time's up.", ["answers", "text"], "Time's up.", True, self.will_id))
        self.assertEqual((page(sam, "answer:0", "late"), page(sam, "done")), ((409, "bad_move"), (409, "bad_move")))
        # the answers, for everyone: the same thing twice scores for neither; the wrong letter scores nothing
        rows = closed["areas"][0]["rows"]
        self.assertEqual((closed["areas"][0]["head"], [r["t"] for r in rows], [(c["name"], c["me"]) for c in rows[0]["cells"]]),
                         (letter, cats, [("will", False), ("Maya", False), ("sam", True)]))
        self.assertEqual([(c["t"], c["pts"], c["why"]) for c in rows[0]["cells"]], [("the %sANANA!" % letter.lower(), 0, "same"), (secret[0], 0, "same"), ("", 0, None)])
        self.assertEqual([(c["t"], c["pts"], c["why"]) for c in rows[1]["cells"]], [("", 0, None), (secret[1], 1, None), ("", 0, None)])
        self.assertEqual([(c["t"], c["pts"], c["why"], "act" in c) for c in rows[2]["cells"]], [(letter + "utton", 1, None, True), ("Zebra", 0, "letter", False), ("", 0, None, False)])
        self.assertEqual(([s["text"] for s in closed["seats"]], closed["status"], [b["id"] for b in closed["buttons"]]),
                         (["1", "1", "0"], "Round 1, the letter %s. Press an answer you don't accept. Then press Ready for round 2." % letter, ["ready"]))
        # objections: one of the two others isn't most of them; both are, and Will's answer is struck; taken back, it stands
        self.assertEqual((page(sam, "object:2:2"), page(sam, "object:1:0"), page(sam, "object:2:1"), page(sam, "object:9:0")), ((409, "bad_move"),) * 4)
        one = page(sam, "object:2:0")
        self.assertEqual((one["areas"][0]["rows"][2]["cells"][0], one["note"], one["seats"][0]["text"]),
                         ({"me": False, "t": letter + "utton", "pts": 1, "why": None, "n": 1, "act": "object:2:0", "on": True, "name": "will"}, "You objected to an answer.", "1"))
        two = hers("object:2:0")
        self.assertEqual((two["areas"][0]["rows"][2]["cells"][0]["why"], two["areas"][0]["rows"][2]["cells"][0]["n"], two["seats"][0]["text"], page(self.will)["areas"][0]["rows"][2]["cells"][0].get("act")),
                         ("struck", 2, "0", None))
        back = page(sam, "object:2:0")
        self.assertEqual((back["note"], back["areas"][0]["rows"][2]["cells"][0]["pts"], back["seats"][0]["text"]), ("You took back an objection.", 1, "1"))
        page(sam, "object:2:0")
        # Ready for round 2: Will doesn't wait for Sam
        hers("ready")
        his = page(self.will, "ready")
        self.assertEqual(([b for b in his["buttons"]], his["areas"][1]["t"]), ([{"id": "go", "label": "Start anyway", "main": True}], "Ready: you, Maya · Not yet: sam"))
        self.assertEqual((hers("go"), page(sam, "go")), ((409, "bad_move"), (409, "bad_move")))
        second = page(self.will, "go")
        state = tables.load(self.hub.db, gid)[0]
        self.assertEqual((second["areas"][0]["head"] != letter, second["note"], state["scores"], state["round"], [s["text"] for s in second["seats"]]),
                         (True, "You started round 2 without waiting.", [0, 1, 0], 2, ["0", "1", "0"]))
        # round 2: Sam gives up in the middle of it (the game goes on); the other two press Done, and it's the last round
        letter2 = second["areas"][0]["head"]
        self.assertEqual(sam.ask("/play/api/%d/leave" % gid, {})[1]["left"], "out")
        page(self.will, "answer:0", letter2 + "ox")
        page(self.will, "done")
        review = hers("done", [letter2 + "read"] + [None] * 7)
        self.assertEqual(([c["name"] for c in review["areas"][0]["rows"][0]["cells"]], [s["text"] for s in review["seats"]], [s["out"] for s in review["seats"]], review["buttons"][0]["label"]),
                         (["will", "Maya"], ["1", "2", "0"], [False, False, True], "Ready"))
        self.assertEqual(review["status"], "Round 2, the letter %s. Press an answer you don't accept. Then press Ready to see who won." % letter2)
        self.assertEqual(page(self.will)["buttons"][1]["label"], "Finish anyway")
        # (with two of them, one objection is most of the others)
        self.assertEqual(page(self.will, "object:0:1")["seats"][1]["text"], "1")
        page(self.will, "ready")
        over = hers("ready")
        game = g.game(gid)
        self.assertEqual((over["state"], over["status"], over["winner"], over["buttons"], [a["type"] for a in over["areas"]], game["state"], game["result"]),
                         ("over", "It's a tie. will 1 · Maya 1 · sam 0" if False else over["status"], None, [], ["answers"], "over", {"winner": 0, "scores": {str(self.will_id): 1, str(self.maya_id): 1, str(sam_id): 0}}))
        self.assertEqual((over["status"], page(self.will)["status"], game["glance"]), ("A tie for first place. will 1 · Maya 1 · sam 0",) * 2 + ({"text": "will 1 · Maya 1 · sam 0", "winner": 0},))
        self.assertEqual((hers("ready"), page(self.will, "done")), ((409, "over"), (409, "over")))
        # the portal's page of it says what happened, in the game's own words, and never an answer
        portal = self.web.get("/games/%d" % gid)[1]
        self.assertTrue("Time&#x27;s up." in portal or "Time's up." in portal)
        self.assertIn("objected to an answer", portal)
        for text in secret + [letter + "utton", letter2 + "read"]:
            self.assertNotIn(text, portal + json.dumps(self.events(gid)) + "\n".join(self.log))

    # ---------------------------------------------------------------- Dots and Boxes (gzhub/tables_dotsandboxes.py)
    @staticmethod
    def dots_acts(view):
        area = next(a for a in view["areas"] if a["type"] == "dots")
        return [cell["act"] for way in ("h", "v") for row in area[way] for cell in row if "act" in cell]

    def test_dots_and_boxes_by_the_rules(self):
        """Many games played through by chance, each kept a second way (a set of lines drawn, and who drew the last
        side of each box): only whoever's turn it is can draw, a line is drawn once, a box goes to whoever draws its
        fourth side and they go again, the game ends when all sixty lines are drawn, and the most boxes wins."""
        from gzhub import tables, tables_dotsandboxes as db
        rules, rng = tables.GAMES["dotsandboxes"], random.Random(77)
        self.assertEqual((db.marks_for(["will", "Maya"]), db.marks_for(["Maya", "Mo", "Max"]), db.marks_for(["Sam", "Sam"]), db.marks_for(["", "Bob"])),
                         (["W", "M"], ["1", "Mo", "3"], ["1", "2"], ["1", "B"]))
        self.assertEqual((db.beside("h", 0, 2), db.beside("h", 5, 2), db.beside("h", 2, 2), db.beside("v", 3, 0), db.beside("v", 3, 5), db.beside("v", 3, 1)),
                         ([(0, 2)], [(4, 2)], [(1, 2), (2, 2)], [(3, 0)], [(3, 4)], [(3, 0), (3, 1)]))
        for _game in range(120):
            n = rng.randint(2, 4)
            state = rules.new(n, rules.setup(n), rng)
            state["n"] = n
            names = ["p%d" % i for i in range(n)]
            drawn, owner = set(), {}
            self.assertEqual((state["turn"], rules.total(state), len(self.dots_acts(rules.view(state, state["turn"], names)))), (state["first"], 60, 60))
            steps = 0
            while rules.result(state) is None and "gave_up" not in state:
                steps += 1
                self.assertTrue(steps <= 60 + n, "it ends")
                seat = rules.turn(state)
                self.assertNotIn(seat, state.get("out", []))
                view = rules.view(state, seat, names)
                acts = self.dots_acts(view)
                self.assertEqual(sorted(acts), sorted("%s:%d:%d" % line for line in self.dots_all() if line not in drawn), "every line not drawn, and no other")
                for other in range(n):
                    if other != seat:
                        self.assertEqual(self.dots_acts(rules.view(state, other, names)), [], "only whoever's turn it is can draw")
                        self.assertRaises(tables.Refused, rules.act, state, other, acts[0], None, rng)
                if n - len(state.get("out", [])) > 2 and rng.random() < 0.02:
                    rules.resign(state, seat)
                    self.assertTrue(rules.turn(state) != seat and rules.turn(state) not in state["out"])
                    continue
                if drawn and rng.random() < 0.05:
                    again = "%s:%d:%d" % rng.choice(sorted(drawn))
                    self.assertRaises(tables.Refused, rules.act, state, seat, again, None, rng)
                act = rng.choice(acts)
                way, row, col = act.split(":")
                line = (way, int(row), int(col))
                said = rules.act(state, seat, act, None, rng)
                drawn.add(line)
                # (the boxes this line finished, found from the lines alone)
                took = [box for box in db.beside(*line) if box not in owner and all(side in drawn for side in db.sides(*box))]
                for box in took:
                    owner[box] = seat
                self.assertEqual(said, "drew a line" if not took else "drew a line and took a box" if len(took) == 1 else "drew a line and took 2 boxes")
                self.assertEqual(({(r, c): state["boxes"][r][c] for r in range(5) for c in range(5) if state["boxes"][r][c] is not None}, state["lines"]), (owner, len(drawn)))
                if len(drawn) < 60:
                    after = rules.turn(state)
                    if took:
                        self.assertEqual(after, seat, "a box taken: the same player again")
                    else:
                        expected = seat
                        while True:
                            expected = (expected + 1) % n
                            if expected not in state.get("out", []):
                                break
                        self.assertEqual(after, expected, "no box: the next player still in")
                shown = next(a for a in rules.view(state, None, names)["areas"] if a["type"] == "dots")
                self.assertEqual((shown[way][line[1]][line[2]], sum(1 for w in ("h", "v") for r in shown[w] for cell in r if cell.get("on")),
                                  sorted((r, c) for r in range(5) for c in range(5) if shown["boxes"][r][c].get("m") == "new")),
                                 ({"on": True, "m": "last"}, len(drawn), sorted(took)))
            if "gave_up" in state:
                continue
            totals = [sum(1 for box in owner if owner[box] == s) for s in range(n)]
            playing = [s for s in range(n) if s not in state.get("out", [])]
            best = max(totals[s] for s in playing)
            result = rules.result(state)
            self.assertEqual((len(drawn), len(owner), result["scores"], result["winner"]),
                             (60, 25, totals, [s for s in playing if totals[s] == best][0] if [totals[s] for s in playing].count(best) == 1 else None))
            self.assertRaises(tables.Refused, rules.act, state, playing[0], "h:0:0", None, rng)
        for bad in ("h:6:0", "h:0:5", "v:5:0", "v:0:6", "x:0:0", "h:0", "h:a:b", "h:-1:0", "h:0:0:0", "h:00000:0"):
            fresh = rules.new(2, rules.setup(2), rng)
            self.assertRaises(tables.Refused, rules.act, fresh, fresh["turn"], bad, None, rng)

    @staticmethod
    def dots_all():
        return [("h", r, c) for r in range(6) for c in range(5)] + [("v", r, c) for r in range(5) for c in range(6)]

    def test_dots_and_boxes_on_a_kindle_and_the_page(self):
        from gzhub import tables
        self.hub.table_rng = random.Random(4)
        kindle = self.kindle(self.maya)
        g = self.hub.games
        status, lobby = self.will.ask("/play/api/start", {"kind": "dotsandboxes", "invite": [self.maya_id]})
        gid = lobby["id"]
        card = next(c for c in self.will.ask("/play/api/board")[1]["games"] if c["kind"] == "dotsandboxes")
        self.assertEqual((status, lobby["table"]["state"], card["tab"], card["title"], card["seat_choices"], card["what"]),
                         (200, "lobby", "tables", "Dots and Boxes", [2, 3, 4], tables.GAMES["dotsandboxes"].WHAT))
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)

        def his():
            return self.will.ask("/play/api/%d" % gid)[1]["table"]

        def hers():
            return kindle("/api/v1/games/%d/table" % gid)[1]["table"]

        def draw(will, act, rev=None):
            body = {"act": act}
            if rev is not None:
                body["rev"] = rev
            status, got = self.will.ask("/play/api/%d/act" % gid, body) if will else kindle("/api/v1/games/%d/table" % gid, body)
            return got["table"] if status == 200 else (status, got["error"])
        # dealt: the hub chose who goes first. They see every line to draw; the other sees none, and can't draw
        a, b = his(), hers()
        will_first = a["my_turn"]
        first, other = (a, b) if will_first else (b, a)
        board = first["areas"][0]
        self.assertEqual((first["v"], board["type"], board["cols"], board["rows"], len(board["h"]), len(board["h"][0]), len(board["v"]), len(board["v"][0]), board["marks"],
                          len(self.dots_acts(first)), self.dots_acts(other), first["status"], other["status"], [x["type"] for x in first["areas"]], first["areas"][1]["t"]),
                         (4, "dots", 5, 5, 6, 5, 5, 6, ["W", "M"], 60, [], "Your turn: draw a line between two dots.",
                          "%s's turn." % ("will" if will_first else "Maya"), ["dots", "text"], "25 boxes left"))
        self.assertEqual((board["mine"], other["areas"][0]["mine"], [s["text"] for s in first["seats"]], g.game(gid)["turn"]),
                         (0 if will_first else 1, 1 if will_first else 0, ["0", "0"], self.will_id if will_first else self.maya_id))
        self.assertEqual(draw(not will_first, "h:0:0"), (409, "not_your_turn"))
        # three sides of the top left box, a line each in turn: no box yet, and the turn changes each time
        turn = will_first
        for act in ("h:0:0", "v:0:0", "h:1:0"):
            got = draw(turn, act)
            self.assertEqual((got["my_turn"], got["note"], got["areas"][0][act[0]][int(act[2])][int(act[4])]), (False, "You drew a line.", {"on": True, "m": "last"}))
            turn = not turn
        seen = hers() if turn == False else his()   # noqa: E712  (whoever is to draw now)
        self.assertEqual((seen["my_turn"], seen["areas"][0]["h"][0][0], seen["areas"][0]["h"][1][0], "act" in seen["areas"][0]["v"][0][1], len(self.dots_acts(seen))),
                         (True, {"on": True}, {"on": True, "m": "last"}, True, 57))
        self.assertEqual(draw(turn, "h:0:0"), (409, "bad_move"))  # (drawn already)
        # the fourth side: the box is theirs, with their letter, and they go again
        mover = "will" if turn else "Maya"
        seat = 0 if turn else 1
        took = draw(turn, "v:0:1")
        self.assertEqual((took["my_turn"], took["status"], took["note"], took["areas"][0]["boxes"][0][0], [s["text"] for s in took["seats"]][seat], took["areas"][1]["t"]),
                         (True, "Your turn again: you took a box. Draw another line.", "You drew a line and took a box.", {"s": seat, "m": "new"}, "1", "24 boxes left"))
        theirs = hers() if turn else his()
        self.assertEqual((theirs["my_turn"], theirs["status"], theirs["note"], theirs["areas"][0]["marks"][seat], g.game(gid)["glance"]["text"]),
                         (False, "%s's turn." % mover, "%s drew a line and took a box." % mover, "W" if turn else "M", "will %d · Maya %d" % ((1, 0) if turn else (0, 1))))
        self.assertEqual(draw(turn, "v:0:1", took["rev"] - 1), (409, "stale"))  # (a double tap: the table as it was)
        # the rest of the game, each taking the first line offered: it ends when the last line is drawn
        moves = 4
        while True:
            a, b = his(), hers()
            if a["state"] == "over":
                break
            mine = a if a["my_turn"] else b
            self.assertTrue(a["my_turn"] != b["my_turn"] and moves < 60)
            draw(a["my_turn"], self.dots_acts(mine)[0])
            moves += 1
        a, b = his(), hers()
        totals = [int(s["text"]) for s in a["seats"]]
        game = g.game(gid)
        winner = self.will_id if totals[0] > totals[1] else self.maya_id
        self.assertEqual((moves, sum(totals), b["state"], a["winner"], game["state"], game["result"], game["glance"], self.dots_acts(a), self.dots_acts(b), [x["type"] for x in a["areas"]]),
                         (60, 25, "over", 0 if totals[0] > totals[1] else 1, "over", {"winner": winner, "scores": {str(self.will_id): totals[0], str(self.maya_id): totals[1]}},
                          {"text": "will %d · Maya %d" % tuple(totals), "winner": winner}, [], [], ["dots"]))
        self.assertEqual((a["status"], b["status"]), (("You won!" if totals[0] > totals[1] else "Maya won.") + " will %d · Maya %d" % tuple(totals),
                                                     ("You won!" if totals[1] > totals[0] else "will won.") + " will %d · Maya %d" % tuple(totals)))
        self.assertEqual(draw(True, "h:0:0"), (409, "over"))
        again = self.will.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual((again["kinds"][0], "categoryrush" in [k["kind"] for k in again["kinds"]]), ({"kind": "dotsandboxes", "title": "Dots and Boxes"}, True))
        page = self.web.get("/games/%d" % gid)[1]
        self.assertIn("drew a line and took a box", page)

    # ---------------------------------------------------------------- Checkers (gzhub/tables_checkers.py)
    @staticmethod
    def ck_offered(view):
        """The acts a view offers, with the squares each is shown from and to: {act: ((row, col), (row, col), takes)}."""
        area = next(a for a in view["areas"] if a["type"] == "board")
        out = {}
        for r, row in enumerate(area["cells"]):
            for c, cell in enumerate(row):
                for to in cell.get("to", []):
                    out[to["act"]] = ((r, c), (to["r"], to["c"]), bool(to.get("x")))
        return out

    @staticmethod
    def ck_moves(board, seat, first, must):
        """Every move `seat` may make, found another way than the rules find them: {(from, to): the square taken, or None}.
        A man goes forward only; with anything to take, only takes are moves; a piece that must jump again is the only one."""
        plain, takes = {}, {}
        for r in range(8):
            for c in range(8):
                piece = board[r][c]
                if piece is None or piece[0] != seat or (must is not None and tuple(must) != (r, c)):
                    continue
                for dr in ((-1, 1) if piece[1] else ((-1,) if seat == first else (1,))):
                    for dc in (-1, 1):
                        r1, c1, r2, c2 = r + dr, c + dc, r + 2 * dr, c + 2 * dc
                        if 0 <= r1 < 8 and 0 <= c1 < 8 and board[r1][c1] is None:
                            plain[((r, c), (r1, c1))] = None
                        elif 0 <= r2 < 8 and 0 <= c2 < 8 and board[r1][c1] is not None and board[r1][c1][0] != seat and board[r2][c2] is None:
                            takes[((r, c), (r2, c2))] = (r1, c1)
        return takes if takes or must is not None else plain

    def test_checkers_by_the_rules(self):
        """Many games played through by chance, each kept on a second board with its moves found a second way: only
        whoever's turn it is moves; a jump must be made when there is one; a piece that can jump again must; a man
        crowned stops there; whoever can't move loses."""
        from gzhub import tables
        rules, rng = tables.GAMES["checkers"], random.Random(31)
        names = ["p0", "p1"]
        crowned = doubles = 0
        for _game in range(150):
            state = rules.new(2, rules.setup(2), rng)
            state["n"] = 2
            first = state["first"]
            shadow = [[None if p is None else list(p) for p in row] for row in state["board"]]
            self.assertEqual((rules.left(state), state["turn"], sum(1 for row in shadow for p in row if p is not None),
                              all(shadow[r][c] is None for r in range(8) for c in range(8) if (r + c) % 2 == 0)), ([12, 12], first, 24, True))
            must, steps, way, gone = None, 0, [], []
            while rules.result(state) is None:
                steps += 1
                self.assertTrue(steps < 1500, "it ends")
                seat = rules.turn(state)
                expected = self.ck_moves(shadow, seat, first, must)
                self.assertTrue(expected, "whoever's turn it is has a move (else the game would be over)")
                view = rules.view(state, seat, names)
                offered = self.ck_offered(view)
                self.assertEqual(sorted(offered), sorted("m:%d%d:%d%d" % (a + b) for a, b in expected), "the moves offered are the moves there are")
                # (as its player sees the board: the light side's is turned round, and a move is shown between the same two squares)
                turned = seat != first
                for (a, b), taken in expected.items():
                    came, went, takes = offered["m:%d%d:%d%d" % (a + b)]
                    self.assertEqual((came, went, takes), ((7 - a[0], 7 - a[1]) if turned else a, (7 - b[0], 7 - b[1]) if turned else b, taken is not None))
                self.assertEqual((self.ck_offered(rules.view(state, 1 - seat, names)), self.ck_offered(rules.view(state, None, names))), ({}, {}), "nobody else is offered a move")
                self.assertRaises(tables.Refused, rules.act, state, 1 - seat, sorted(offered)[0], None, rng)
                if any(t is not None for t in expected.values()):
                    # (a jump to make: a plain move isn't one, even one that would be a move otherwise)
                    for (a, b) in self.ck_moves([[p if p is None or p[0] == seat else None for p in row] for row in shadow], seat, first, None):
                        if (a, b) not in expected:
                            self.assertRaises(tables.Refused, rules.act, state, seat, "m:%d%d:%d%d" % (a + b), None, rng)
                            break
                (a, b), taken = rng.choice(sorted(expected.items()))
                said = rules.act(state, seat, "m:%d%d:%d%d" % (a + b), None, rng)
                piece = shadow[a[0]][a[1]]
                shadow[a[0]][a[1]], shadow[b[0]][b[1]] = None, piece
                if taken:
                    shadow[taken[0]][taken[1]] = None
                king = not piece[1] and b[0] == (0 if seat == first else 7)
                if king:
                    piece[1] = True
                    crowned += 1
                # (a turn's whole way is kept: where the piece came from, every square it landed on, everything it took)
                way, gone = (way + [list(b)], gone) if must else ([list(a), list(b)], [])
                gone = gone + ([list(taken)] if taken else [])
                again = bool(taken) and not king and bool(self.ck_moves(shadow, seat, first, b))
                doubles += 1 if again else 0
                must = list(b) if again else None
                self.assertEqual(state["board"], shadow)
                self.assertEqual((state["must"], state["last"], state["taken"]), (must, way, gone))
                theirs = [] if again else self.ck_moves(shadow, 1 - seat, first, None)
                none_left = not any(p is not None and p[0] != seat for row in shadow for p in row)
                did = "took a piece" if taken else "moved a piece"
                self.assertEqual(said, did + ", with another jump to come" if again else "took the last piece" if none_left
                                 else did + (", crowned a king" if king else "") + " and left the other side no move" if not theirs
                                 else did + (" and crowned a king" if king else ""))
                # what each sees of it: the piece where it is now, the squares it left, the squares of what it took
                for viewer in (0, 1, None):
                    turned = viewer is not None and viewer != first
                    cells = rules.view(state, viewer, names)["areas"][0]["cells"]
                    marks = {(r, c): cell["m"] for r, row in enumerate(cells) for c, cell in enumerate(row) if "m" in cell}
                    want = {tuple(sq): "from" for sq in way[:-1] if shadow[sq[0]][sq[1]] is None}
                    want.update({tuple(sq): "gone" for sq in gone})
                    want[tuple(way[-1])] = "last"
                    self.assertEqual(marks, {((7 - r, 7 - c) if turned else (r, c)): m for (r, c), m in want.items()})
                    self.assertEqual([[(cell.get("p"), cell.get("k", False)) for cell in row] for row in cells],
                                     [[(None, False) if p is None else (0 if p[0] == first else 1, p[1]) for p in (row[::-1] if turned else row)]
                                      for row in (shadow[::-1] if turned else shadow)])
                if rules.result(state) is None:
                    self.assertEqual(rules.turn(state), seat if again else 1 - seat)
            result = rules.result(state)
            if "won" in state:
                loser = 1 - state["won"]
                self.assertEqual((result, self.ck_moves(shadow, loser, first, None)), ({"winner": state["won"]}, {}), "whoever can't move (or has nothing left) loses")
            else:
                self.assertEqual((result, state["quiet"] >= 80), ({"winner": None}, True))
        self.assertTrue(crowned > 50 and doubles > 20, "the games had kings and double jumps in them: %d, %d" % (crowned, doubles))

    def test_checkers_set_pieces(self):
        """Positions set up by hand: a double jump, a man crowned in the middle of one, a side shut in, and the draw."""
        from gzhub import tables
        rules, rng = tables.GAMES["checkers"], random.Random(1)

        def table(pieces, turn=0):
            state = rules.new(2, rules.setup(2), rng)
            state.update(n=2, first=0, turn=turn, board=[[None] * 8 for _r in range(8)])
            for (r, c), piece in pieces.items():
                state["board"][r][c] = list(piece)
            return state
        # with a jump to make, a plain move isn't one: the dark man at (5, 4) may not step aside
        state = table({(5, 0): (0, False), (4, 1): (1, False), (2, 3): (1, False), (0, 7): (1, False), (5, 4): (0, False)})
        view = rules.view(state, 0, ["a", "b"])
        self.assertEqual((sorted(self.ck_offered(view)), view["status"]), (["m:50:32"], "Your turn: you must jump. Choose the piece, then where it lands."))
        self.assertRaises(tables.Refused, rules.act, state, 0, "m:54:43", None, rng)
        self.assertEqual((rules.turn(state), state["must"], rules.left(state)), (0, None, [2, 3]))
        # a double jump: the dark man at (5, 0) takes (4, 1), lands on (3, 2), and must take (2, 3) too
        self.assertEqual(rules.act(state, 0, "m:50:32", None, rng), "took a piece, with another jump to come")
        self.assertRaises(tables.Refused, rules.act, state, 0, "m:54:43", None, rng)   # (nor may another piece move in the middle of it)
        view = rules.view(state, 0, ["a", "b"])
        self.assertEqual((rules.turn(state), state["must"], view["status"], sorted(self.ck_offered(view)), view["areas"][0]["cells"][4][1], view["areas"][0]["cells"][5][0]),
                         (0, [3, 2], "Your turn again: jump again with the same piece.", ["m:32:14"], {"m": "gone"}, {"m": "from"}))
        self.assertEqual((rules.act(state, 0, "m:32:14", None, rng), rules.turn(state), rules.left(state), state["last"], state["taken"]),
                         ("took a piece", 1, [2, 1], [[5, 0], [3, 2], [1, 4]], [[4, 1], [2, 3]]))
        # the other side sees the whole of it, from their side of the board: where it came from and passed, what it took
        cells = rules.view(state, 1, ["a", "b"])["areas"][0]["cells"]
        self.assertEqual(({(r, c): cell["m"] for r, row in enumerate(cells) for c, cell in enumerate(row) if "m" in cell}, cells[6][3]),
                         ({(2, 7): "from", (4, 5): "from", (3, 6): "gone", (5, 4): "gone", (6, 3): "last"}, {"p": 0, "m": "last"}))
        # giving up in the middle of a jump that goes on: the other side wins, and nothing is left to press
        state = table({(5, 0): (0, False), (4, 1): (1, False), (2, 3): (1, False), (0, 7): (1, False)})
        rules.act(state, 0, "m:50:32", None, rng)
        self.assertEqual((rules.resign(state, 0), state["gave_up"], self.ck_offered(rules.view(state, 0, ["a", "b"])), self.ck_offered(rules.view(state, 1, ["a", "b"]))),
                         ("gave up", 1, {}, {}))
        # a man that jumps into the far row is crowned and stops, though as a king it could jump again
        state = table({(2, 1): (0, False), (1, 2): (1, False), (1, 4): (1, False), (7, 0): (1, False)})
        self.assertEqual((rules.act(state, 0, "m:21:03", None, rng), state["board"][0][3], state["must"], rules.turn(state)), ("took a piece and crowned a king", [0, True], None, 1))
        # a king goes backward as well; a man doesn't
        state = table({(3, 2): (0, True), (5, 4): (0, False), (0, 1): (1, False)})
        self.assertEqual(sorted(self.ck_offered(rules.view(state, 0, ["a", "b"]))), ["m:32:21", "m:32:23", "m:32:41", "m:32:43", "m:54:43", "m:54:45"])
        # shut in: the light man at the edge has a dark one in front of it and no jump (the square beyond is off the
        # board). Dark moves another piece, light has no move, and dark wins with pieces still on both sides
        state = table({(6, 7): (1, False), (7, 6): (0, False), (5, 0): (0, False)})
        self.assertEqual((rules.act(state, 0, "m:50:41", None, rng), rules.result(state), state.get("won"), rules.left(state), rules.turn(state)),
                         ("moved a piece and left the other side no move", {"winner": 0}, 0, [2, 1], None))
        # the last piece taken ends it too
        state = table({(5, 0): (0, False), (4, 1): (1, False)})
        self.assertEqual((rules.act(state, 0, "m:50:32", None, rng), rules.result(state), rules.left(state), rules.glance(state, ["a", "b"])),
                         ("took the last piece", {"winner": 0}, [1, 0], "a 1 · b 0"))
        # a move that isn't one, said every way it can be: never an error, always refused
        for bad in ("m:50:4", "m:5:41", "m:50:411", "m:50", "m:50:41:1", "x:50:41", "m:5a:41", "m:58:41", "m:50:49", "m:\u00b2\u00b2:41", "m::", "", "m:50:50", "m:00:11", "m:27:16"):
            fresh = table({(5, 0): (0, False), (2, 7): (1, False)})
            self.assertRaises(tables.Refused, rules.act, fresh, 0, bad, None, rng)
            self.assertEqual(fresh["board"][5][0], [0, False])
        # forty moves each of kings going to and fro with nothing taken: a draw; a man's move in between starts the count again
        state = table({(7, 0): (0, True), (0, 7): (1, True), (7, 6): (0, False)})
        for n in range(79):
            seat = rules.turn(state)
            there = (n // 2) % 2 == 0
            rules.act(state, seat, ("m:70:61" if there else "m:61:70") if seat == 0 else ("m:07:16" if there else "m:16:07"), None, rng)
        self.assertEqual((state["quiet"], rules.result(state)), (79, None))
        rules.act(state, rules.turn(state), "m:16:07", None, rng)
        self.assertEqual((state["quiet"], rules.result(state), rules.view(state, 0, ["a", "b"])["over"], rules.glance(state, ["a", "b"])),
                         (80, {"winner": None}, "A draw: forty moves each with nothing taken and no plain piece moved.", "a 2 · b 1 (a draw)"))
        state = table({(7, 0): (0, True), (0, 7): (1, True), (7, 6): (0, False)})
        state["quiet"] = 79
        rules.act(state, 0, "m:76:65", None, rng)
        self.assertEqual((state["quiet"], rules.result(state)), (0, None))

    def test_checkers_on_a_kindle_and_the_page(self):
        from gzhub import tables
        self.hub.table_rng = random.Random(6)
        kindle = self.kindle(self.maya)
        g = self.hub.games
        status, lobby = self.will.ask("/play/api/start", {"kind": "checkers", "invite": [self.maya_id]})
        gid = lobby["id"]
        card = next(c for c in self.will.ask("/play/api/board")[1]["games"] if c["kind"] == "checkers")
        self.assertEqual((status, lobby["table"]["state"], card["tab"], card["title"], card.get("seat_choices"), card["what"]),
                         (200, "lobby", "tables", "Checkers", None, tables.GAMES["checkers"].WHAT))
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)

        def his():
            return self.will.ask("/play/api/%d" % gid)[1]["table"]

        def hers():
            return kindle("/api/v1/games/%d/table" % gid)[1]["table"]

        def move(will, act, rev=None):
            body = {"act": act}
            if rev is not None:
                body["rev"] = rev
            status, got = self.will.ask("/play/api/%d/act" % gid, body) if will else kindle("/api/v1/games/%d/table" % gid, body)
            return got["table"] if status == 200 else (status, got["error"])
        # dealt: the hub chose who goes first, with the dark pieces. Each sees their own twelve at the foot of the
        # board; whoever is first is offered the seven moves a game can open with, the other nothing
        a, b = his(), hers()
        will_first = a["my_turn"]
        first, other = (a, b) if will_first else (b, a)
        board, theirs = first["areas"][0], other["areas"][0]
        self.assertEqual((first["v"], board["type"], board["cols"], board["rows"], board["shade"], board["mine"], theirs["mine"], len(self.ck_offered(first)), self.ck_offered(other),
                          first["status"], other["status"], [x["type"] for x in first["areas"]], first["buttons"]),
                         (5, "board", 8, 8, 1, 0, 1, 7, {}, "Your turn: choose a piece, then the square it goes to.", "%s's turn." % ("will" if will_first else "Maya"), ["board"], []))
        for view, tone in ((first, 0), (other, 1)):
            cells = view["areas"][0]["cells"]
            self.assertEqual(([[cell.get("p") for cell in row] for row in cells[5:]], [[cell.get("p") for cell in row] for row in cells[:3]], cells[3], cells[4]),
                             ([[tone if (r + c) % 2 else None for c in range(8)] for r in (5, 6, 7)], [[1 - tone if (r + c) % 2 else None for c in range(8)] for r in (0, 1, 2)],
                              [{}] * 8, [{}] * 8))
        self.assertEqual(([(s["text"], s["tone"]) for s in a["seats"]], g.game(gid)["turn"], g.game(gid)["glance"]["text"]),
                         ([("12", 0 if will_first else 1), ("12", 1 if will_first else 0)], self.will_id if will_first else self.maya_id, "will 12 · Maya 12"))
        self.assertEqual(move(not will_first, sorted(self.ck_offered(first))[0]), (409, "not_your_turn"))
        # the first move: the piece at the foot's left of the front row steps up. Its player and the other each see it
        # from their own side
        opening = next(act for act, (came, went, takes) in self.ck_offered(first).items() if (came, went, takes) == ((5, 0), (4, 1), False))
        got = move(will_first, opening)
        mover = "will" if will_first else "Maya"
        self.assertEqual((got["my_turn"], got["note"], got["status"], got["areas"][0]["cells"][4][1], got["areas"][0]["cells"][5][0]),
                         (False, "You moved a piece.", "%s's turn." % ("Maya" if will_first else "will"), {"p": 0, "m": "last"}, {"m": "from"}))
        seen = hers() if will_first else his()
        self.assertEqual((seen["my_turn"], seen["note"], seen["status"], seen["areas"][0]["cells"][3][6], seen["areas"][0]["cells"][2][7], len(self.ck_offered(seen))),
                         (True, "%s moved a piece." % mover, "Your turn: choose a piece, then the square it goes to.", {"p": 0, "m": "last"}, {"m": "from"}, 7))
        self.assertEqual(move(not will_first, sorted(self.ck_offered(seen))[0], seen["rev"] - 1), (409, "stale"))  # (a double tap: the table as it was)
        self.assertEqual((move(not will_first, opening), move(not will_first, "m:99:00"), move(not will_first, "nothing")), ((409, "bad_move"),) * 3)
        # the rest of the game, each taking one of the moves offered by chance: it ends, with a winner or as a draw
        rng, moves, took = random.Random(8), 1, 0
        while True:
            a, b = his(), hers()
            if a["state"] == "over":
                break
            mine = a if a["my_turn"] else b
            self.assertTrue(a["my_turn"] != b["my_turn"] and moves < 1500)
            offered = self.ck_offered(mine)
            # (with a jump to make, nothing else is offered)
            self.assertTrue(offered and len({takes for _came, _went, takes in offered.values()}) == 1)
            act = rng.choice(sorted(offered))
            took += 1 if offered[act][2] else 0
            after = move(a["my_turn"], act)
            self.assertEqual(after["rev"], mine["rev"] + 1)
            moves += 1
        a, b = his(), hers()
        left = [int(s["text"]) for s in a["seats"]]
        game = g.game(gid)
        winner = game["result"]["winner"]
        self.assertEqual((b["state"], sum(left), game["state"], game["glance"]["text"].split(" (")[0], self.ck_offered(a), self.ck_offered(b), [x["type"] for x in a["areas"]]),
                         ("over", 24 - took, "over", "will %d · Maya %d" % tuple(left), {}, {}, ["board"]))
        if winner:
            self.assertEqual((a["status"], b["status"], a["winner"], game["glance"]["winner"]),
                             ("You won!" if winner == self.will_id else "Maya won.", "You won!" if winner == self.maya_id else "will won.", 0 if winner == self.will_id else 1, winner))
            self.assertTrue(left[1 if winner == self.will_id else 0] == 0 or a["note"].endswith("left the other side no move."))
        else:
            self.assertEqual((a["status"], a["winner"]), ("A draw: forty moves each with nothing taken and no plain piece moved.", None))
        self.assertEqual(move(True, opening), (409, "over"))
        again = self.will.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual((again["kinds"][0], "dotsandboxes" in [k["kind"] for k in again["kinds"]]), ({"kind": "checkers", "title": "Checkers"}, True))
        page = self.web.get("/games/%d" % gid)[1]
        self.assertIn("moved a piece", page)
        self.assertTrue(took > 0 and "took a piece" in page)

    # ---------------------------------------------------------------- Property Lane (gzhub/tables_propertylane.py)
    class LoadedDice:
        """The hub's dice, loaded: the numbers to come, in order. A deck isn't shuffled (its cards come in their own
        order), and whoever sits first goes first."""
        def __init__(self, *rolls):
            self.rolls = list(rolls)

        def randint(self, _low, _high):
            return self.rolls.pop(0)

        def shuffle(self, _items):
            pass

        def choice(self, items):
            return items[0]

    def lane(self, n=2, **put):
        """A game of Property Lane begun, with loaded dice (none rolled yet), and `put` on its table: owner, houses and
        mort as {space: value}, anything else as it is in the state."""
        from gzhub import tables
        rules = tables.GAMES["propertylane"]
        state = rules.new(n, rules.setup(n), self.LoadedDice())
        state["n"] = n
        rules.act(state, 0, "go", None, self.LoadedDice())
        for key, value in put.items():
            if key in ("owner", "houses", "mort"):
                for at, what in value.items():
                    state[key][at] = what
            else:
                state[key] = value
        return rules, state

    @staticmethod
    def lane_offers(view):
        """What a view lets its player do: its buttons, and what its places offer."""
        board = next((a for a in view["areas"] if a["type"] == "track"), None)
        return [b["id"] for b in view["buttons"]], [act["id"] for space in (board["spaces"] if board else []) for act in space.get("acts", [])]

    def test_property_lane_by_the_rules(self):
        """Many games played through by chance with whatever the table offers, two to six at it, each way of ending.
        After every move the table still makes sense: nobody below nothing, houses only on whole sets and evenly,
        whoever is out owning nothing, a debt only where there isn't the money. Only whoever's go it is is offered
        anything; everything offered is taken; the winner is who the game's ending says."""
        import collections
        from gzhub import tables, tables_propertylane as pl
        rules = tables.GAMES["propertylane"]
        seen = collections.Counter()
        for game in range(48):
            rng = random.Random(400 + game)
            n = rng.randint(2, 6)
            names = ["p%d" % i for i in range(n)]
            state = rules.new(n, rules.setup(n), rng)
            state["n"] = n
            for _press in range(game % 4):
                rules.act(state, 0, "opt:length", None, rng)
            for _press in range(game % 3):
                rules.act(state, 0, "opt:theme", None, rng)
            self.assertEqual((rules.turn(state), self.lane_offers(rules.view(state, 0, names))[0], self.lane_offers(rules.view(state, 1, names))), (0, ["go", "custom"], ([], [])))
            rules.act(state, 0, "go", None, rng)
            length, steps = state["opts"]["length"], 0
            self.assertEqual((state["cash"], state["pos"], len(set(state["decks"]["luck"])), len(set(state["decks"]["fund"])), length), ([1500] * n, [0] * n, 16, 16, pl.LENGTHS[game % 4]))
            while rules.result(state) is None:
                steps += 1
                seat = rules.turn(state)
                away = pl.gone(state)
                self.assertTrue(seat is not None and seat not in away)
                if steps > 2500:
                    # (a game by chance can go on for ever: the players left give up one by one)
                    rules.resign(state, seat)
                    seen["given up"] += 1
                    continue
                view = rules.view(state, seat, names)
                buttons, places = self.lane_offers(view)
                self.assertTrue(buttons, "whoever's go it is always has a button")
                if steps % 7 == 0:
                    for other in range(n):
                        if other != seat:
                            self.assertEqual(self.lane_offers(rules.view(state, other, names)), ([], []), "nobody else is offered anything")
                    other = (seat + 1) % n
                    if other not in away:
                        self.assertRaises(tables.Refused, rules.act, state, other, buttons[0], None, rng)
                    for bad in ("build:1", "sell:39", "mortgage:0", "redeem:5", "build:99", "mortgage:x", "nothing"):
                        if bad not in places:
                            before = json.dumps(state, sort_keys=True)
                            self.assertRaises(tables.Refused, rules.act, state, seat, bad, None, rng)
                            self.assertEqual(json.dumps(state, sort_keys=True), before, "a move refused changes nothing")
                # (by chance, but with a taste for building: games with no hotel in them would say little)
                builds = [act for act in places if act.startswith("build")]
                if state["debts"]:
                    choice = rng.choice(places) if places and rng.random() < 0.9 else "bust"
                elif builds and rng.random() < 0.5:
                    choice = rng.choice(builds)
                elif places and rng.random() < 0.1:
                    choice = rng.choice(places)
                elif "buy" in buttons and rng.random() < 0.85:
                    choice = "buy"
                else:
                    choice = rng.choice(buttons)
                owing = [list(debt) for debt in state["debts"]]
                said = rules.act(state, seat, choice, None, rng)
                seen[choice.split(":")[0]] += 1
                self.assertTrue(isinstance(said, str) and said and all(int(m) < n for m in re.findall(r"\{(\d)\}", said)), said)
                # the table still makes sense
                away = pl.gone(state)
                self.assertTrue(all(cash >= 0 for cash in state["cash"]), "nobody has less than nothing")
                for at in range(40):
                    owner, built = state["owner"][at], state["houses"][at]
                    self.assertTrue(owner is None or (owner not in away and at in pl.OWNABLE))
                    self.assertTrue(not state["mort"][at] or owner is not None)
                    self.assertTrue(0 <= built <= 5 and (not built or pl.BOARD[at]["k"] == "street"))
                for group in pl.GROUPS:
                    built = [state["houses"][at] for at in group]
                    if any(built):
                        self.assertTrue(len({state["owner"][at] for at in group}) == 1 and not any(state["mort"][at] for at in group) and max(built) - min(built) <= 1,
                                        "houses stand on a whole set, none of it mortgaged, and evenly")
                for other in range(n):
                    self.assertTrue(0 <= state["pos"][other] < 40 and 0 <= state["jail"][other] <= 3 and (not state["jail"][other] or state["pos"][other] == 10))
                    if other in away:
                        self.assertEqual((state["cash"][other], [at for at in range(40) if state["owner"][at] == other], other in state["held"].values()), (0, [], False))
                for debtor, to, amount in state["debts"]:
                    self.assertTrue(debtor not in away and to not in away and amount > 0)
                if state["debts"]:
                    self.assertTrue(state["cash"][state["debts"][0][0]] < state["debts"][0][2], "a debt that can be paid is paid")
                if owing and not state["debts"] and choice != "bust":
                    seen["raised"] += 1
                if state["step"] == "buy" and not state["debts"]:
                    self.assertTrue(state["owner"][state["pos"][state["turn"]]] is None)
                seen["hotel"] += 1 if choice.startswith("build") and "hotel" in said else 0
                seen["third double"] += 1 if "third double" in said else 0
                seen["jail"] += 1 if "went to" in said else 0
                seen["card drawn"] += 1 if "drew a" in said else 0
                seen["owes"] += 1 if "couldn't pay" in said else 0
            over, left = state["over"], pl.playing(state)
            seen["ended " + over["why"]] += 1
            worths = sorted((pl.worth(state, other) for other in left), reverse=True)
            if over["why"] == "last":
                self.assertEqual((left, over["winner"]), ([over["winner"]], left[0]))
            else:
                self.assertEqual(over["why"], "first" if length == "first" else "rounds")
                self.assertTrue(len(left) > 1 and (over["winner"] is None) == (worths[0] == worths[1]))
                self.assertTrue(over["winner"] is None or pl.worth(state, over["winner"]) == worths[0])
                self.assertTrue(length != "first" or len(pl.gone(state)) == 1)
                self.assertTrue(length == "first" or state["round"] == int(length[1:]))
            self.assertEqual(rules.result(state), {"winner": over["winner"], "scores": [pl.worth(state, other) for other in range(n)]})
            self.assertEqual((self.lane_offers(rules.view(dict(state, done=True), 0, names)), rules.turn(state)), (([], []), None))
            self.assertRaises(tables.Refused, rules.act, state, left[0] if left else 0, "roll", None, rng)
        if os.environ.get("GZ_LANE_SEEN"):
            print(sorted(seen.items()))
        for what in ("buy", "pass", "build", "sell", "mortgage", "redeem", "pay", "card", "bust", "raised", "hotel", "third double", "jail", "card drawn", "owes",
                     "ended last", "ended first", "ended rounds"):
            self.assertTrue(seen[what] > 0, "the games had this in them: %s (%r)" % (what, sorted(seen.items())))

    def test_property_lane_custom_theme(self):
        from gzhub import tables
        g, rng = tables.GAMES["propertylane"], random.Random(0)
        s = g.new(2, {}, rng)
        names = "Winter\nSnow\nIce\nNight\nFrost"
        with self.assertRaises(tables.Refused):
            g.act(s, 1, "custom", names, rng)
        g.act(s, 0, "custom", names, rng)
        self.assertEqual(g.view(s, 1, ["A", "B"])["areas"][0]["rows"][0]["v"], "Winter")
        g.act(s, 0, "opt:theme", None, rng)
        self.assertNotIn("custom", s)
        g.act(s, 0, "custom", names, rng)
        g.act(s, 0, "go", None, rng)
        self.assertEqual(s["names"]["spaces"][1], "Snow Lane")
        self.assertEqual(s["names"]["spaces"][-1], "Ice Square")
        with self.assertRaises(tables.Refused):
            g.act(s, g.turn(s), "custom", names, rng)

    def test_property_lane_a_turn(self):
        """Setting the game up; then a turn at a time with loaded dice: buying, rent, doubles, jail, the first corner, a tax."""
        from gzhub import tables, tables_propertylane as pl
        Dice, names = self.LoadedDice, ["will", "Maya", "Mo"]
        rules = tables.GAMES["propertylane"]
        # whoever sits first sets it up: a theme and how the game ends; then Start
        state = rules.new(3, rules.setup(3), Dice())
        state["n"] = 3
        self.assertRaises(tables.Refused, rules.act, state, 1, "opt:theme", None, Dice())
        self.assertRaises(tables.Refused, rules.act, state, 1, "go", None, Dice())
        self.assertRaises(tables.Refused, rules.act, state, 0, "roll", None, Dice(1, 2))
        self.assertEqual(rules.act(state, 0, "opt:theme", None, Dice()), "chose the theme Outer Space")
        mine, theirs = rules.view(state, 0, names), rules.view(state, 1, names)
        self.assertEqual((mine["areas"][0], mine["buttons"], mine["status"], mine["areas"][1]["t"]),
                         ({"type": "form", "id": "setup", "rows": [{"t": "Theme", "v": "Outer Space", "act": "opt:theme", "press": True},
                                                                  {"t": "The game ends", "v": "Until one player is left", "act": "opt:length", "press": True}]},
                          [{"id": "go", "label": "Start", "main": True}, dict(id="custom", label="AI theme", generate=pl.table_themes.PROMPT)], "Yours to set up: press a line to change it. Then press Start.",
                          "Outer Space: from Dust Crater to Milky Way."))
        self.assertEqual((theirs["areas"][0]["rows"], theirs["buttons"], theirs["status"], rules.view(state, None, names)["status"]),
                         ([{"t": "Theme", "v": "Outer Space"}, {"t": "The game ends", "v": "Until one player is left"}], [], "will sets the game up.", "will sets the game up."))
        self.assertEqual([rules.act(state, 0, "opt:theme", None, Dice()) for _press in range(3)],
                         ["chose the theme Storybook", "chose the theme Winter Holiday", "chose the theme Harbour Town"])
        self.assertEqual([rules.act(state, 0, "opt:length", None, Dice()) for _press in range(4)],
                         ["set the game's end: until the first player is out", "set the game's end: 15 rounds", "set the game's end: 30 rounds",
                          "set the game's end: until one player is left"])
        self.assertEqual((rules.glance(state, names), rules.scores(state), rules.act(state, 0, "go", None, Dice())), ("Not started yet", None, "started the game"))
        spaces = state["names"]["spaces"]
        self.assertEqual((state["phase"], state["turn"], state["first"], state["cash"], state["pos"], [spaces[at] for at in (0, 1, 2, 4, 5, 7, 10, 12, 20, 30, 38, 39)]),
                         ("play", 0, 0, [1500] * 3, [0] * 3, ["Start", "Mill Lane", "Town Fund", "Harbour dues", "Ferry Terminal", "Luck", "Jail", "Tidal Mill", "The Bandstand",
                                                             "Go to jail", "Mooring fee", "Crown Esplanade"]))
        self.assertEqual((len(set(spaces)), state["decks"]["luck"][:2], state["decks"]["fund"][-1]), (40 - 2 - 2, ["L1", "L2"], "F16"))
        # a turn: roll, land on a place nobody owns, buy it, end the turn
        self.assertRaises(tables.Refused, rules.act, state, 1, "roll", None, Dice(1, 2))
        self.assertEqual(rules.act(state, 0, "roll", None, Dice(1, 2)), "rolled 1 and 2, landed on Ferry Lane")
        mine, theirs = rules.view(state, 0, names), rules.view(state, 1, names)
        self.assertEqual((state["step"], mine["status"], mine["buttons"], theirs["status"], self.lane_offers(theirs)),
                         ("buy", "Ferry Lane is for sale at $60. You have $1500.", [{"id": "buy", "label": "Buy ($60)", "main": True}, {"id": "pass", "label": "Don't buy"}],
                          "will's turn.", ([], [])))
        self.assertRaises(tables.Refused, rules.act, state, 0, "roll", None, Dice(1, 2))
        self.assertRaises(tables.Refused, rules.act, state, 0, "end", None, Dice())
        self.assertEqual((rules.act(state, 0, "buy", None, Dice()), state["cash"][0], state["owner"][3], state["step"]), ("bought Ferry Lane for $60", 1440, 0, "end"))
        mine = rules.view(state, 0, names)
        board = mine["areas"][0]
        self.assertEqual((mine["status"], self.lane_offers(mine), [a["type"] for a in mine["areas"]], mine["areas"][1]["t"], mine["seats"]),
                         ("Press a place of yours to build or mortgage. Then end your turn.", (["end"], ["mortgage:3"]), ["track", "text"], "Round 1. Until one player is left.",
                          [{"t": "$1440"}, {"t": "$1500"}, {"t": "$1500"}]))
        self.assertEqual((board["spaces"][3], board["spaces"][0]["w"], board["players"], board["marks"], board["mine"], board["turn"], board["dice"], board["focus"], board["last"]),
                         ({"k": "street", "t": "Ferry Lane", "g": 0, "p": 60, "base_rent": "$4", "o": 0, "st": "Yours.", "w": [0], "acts": [{"id": "mortgage:3", "label": "Mortgage (+$30)"}],
                           "lines": ["Price $60", "Rent $4, or $8 with the whole set", "With 1 house $20, 2 houses $60", "3 houses $180, 4 houses $320", "With a hotel $450",
                                     "A house costs $50. Mortgage $30", "A set with Mill Lane"]},
                          [1, 2], [{"cash": 1440, "at": 3}, {"cash": 1500, "at": 0}, {"cash": 1500, "at": 0}], ["W", "Ma", "Mo"], 0, 0, [1, 2], 3, [0, 3]))
        self.assertEqual((board["theme"], board["spaces"][5]["base_rent"], board["spaces"][12]["base_rent"]),
                         ("Harbour Town", "$25", "4 × dice"))
        self.assertEqual(board["spaces"][9]["lines"][-1], "A set with Quay Street and Anchor Row")
        self.assertEqual((len(board["spaces"]), [space["k"] for space in board["spaces"]].count("street"), board["spaces"][5]["lines"], board["spaces"][12]["lines"][1:3],
                          board["spaces"][4]["lines"], board["spaces"][7]["lines"], board["spaces"][5]["st"], rules.view(state, 1, names)["areas"][0]["spaces"][3]["st"]),
                         (40, 22, ["Price $200", "Rent $25 with one station, $50 with two", "$100 with three, $200 with all four", "Mortgage $100"],
                          ["Rent: 4 times the dice", "With both works: 10 times the dice"], ["Pay the bank $200."], ["Turn over the top card and do what it says."],
                          "Nobody owns it.", "will's."))
        self.assertEqual((rules.act(state, 0, "end", None, Dice()), state["turn"], state["step"], state["round"]), ("ended the turn", 1, "roll", 0))
        # the next player lands there: rent, paid at once, and said with the owner's name ("you" to the owner)
        said = rules.act(state, 1, "roll", None, Dice(2, 1))
        self.assertEqual((said, state["cash"], state["step"], tables.named(said, names, 0), tables.named(said, names), tables.named(said, names, 1)),
                         ("rolled 2 and 1, landed on Ferry Lane, paid {0} $4 rent", [1444, 1496, 1500], "end", "rolled 2 and 1, landed on Ferry Lane, paid you $4 rent",
                          "rolled 2 and 1, landed on Ferry Lane, paid will $4 rent", "rolled 2 and 1, landed on Ferry Lane, paid will $4 rent"))
        state["owner"][1] = 0   # (with the whole set the rent is twice that)
        state.update(turn=2, step="roll")
        self.assertEqual((rules.act(state, 2, "roll", None, Dice(1, 2)), state["cash"]), ("rolled 1 and 2, landed on Ferry Lane, paid {0} $8 rent", [1452, 1496, 1492]))
        # not buying leaves it with the bank; landing on your own place costs nothing
        rules, state = self.lane(2)
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), rules.act(state, 0, "pass", None, Dice()), state["owner"][3], state["step"], state["cash"]),
                         ("rolled 1 and 2, landed on Ferry Lane", "didn't buy Ferry Lane", None, "end", [1500, 1500]))
        rules, state = self.lane(2, owner={3: 0})
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["step"], state["cash"]), ("rolled 1 and 2, landed on Ferry Lane", "end", [1500, 1500]))
        # too little to buy with: no Buy until something is mortgaged
        rules, state = self.lane(2, owner={5: 0}, cash=[40, 1500])
        rules.act(state, 0, "roll", None, Dice(1, 2))
        mine = rules.view(state, 0, names)
        self.assertEqual((mine["status"], self.lane_offers(mine)), ("Ferry Lane is for sale at $60, and you have $40. Mortgage something to buy it, or leave it.", (["pass"], ["mortgage:5"])))
        self.assertRaises(tables.Refused, rules.act, state, 0, "buy", None, Dice())
        rules.act(state, 0, "mortgage:5", None, Dice())
        self.assertEqual((self.lane_offers(rules.view(state, 0, names))[0], rules.act(state, 0, "buy", None, Dice()), state["cash"][0]), (["buy", "pass"], "bought Ferry Lane for $60", 80))
        # a double: another roll. A third double in a turn: to jail, and the turn is over
        rules, state = self.lane(2)
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(5, 5)), state["step"], state["again"], state["doubles"], state["jail"][0]),
                         ("rolled 5 and 5, landed on Jail", "roll", True, 1, 0))
        mine = rules.view(state, 0, names)
        self.assertEqual((mine["status"], mine["buttons"]), ("You rolled a double: roll again.", [{"id": "roll", "label": "Roll again", "main": True}]))
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(5, 5)), state["pos"][0], state["doubles"]), ("rolled 5 and 5, landed on The Bandstand", 20, 2))
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 1)), state["pos"][0], state["jail"][0], state["step"], state["again"]),
                         ("rolled a third double, went to jail", 10, 1, "end", False))
        # in jail: a roll that isn't a double stays; on the third turn the fine is paid and the roll is moved
        state.update(turn=0, step="roll")
        mine = rules.view(state, 0, names)
        self.assertEqual((mine["status"], [b["id"] for b in mine["buttons"]], mine["buttons"][1]["label"], mine["areas"][0]["players"][0]),
                         ("You're in jail (turn 1 of 3): roll a double, pay $50, or use a card.", ["roll", "pay"], "Pay $50", {"cash": 1500, "at": 10, "jail": True}))
        self.assertRaises(tables.Refused, rules.act, state, 0, "card", None, Dice())
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["jail"][0], state["pos"][0], state["step"]), ("rolled 1 and 2 and stayed in jail", 2, 10, "end"))
        state.update(turn=0, step="roll")
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(6, 2)), state["jail"][0]), ("rolled 6 and 2 and stayed in jail", 3))
        state.update(turn=0, step="roll")
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["jail"][0], state["pos"][0], state["cash"][0], state["step"]),
                         ("rolled 1 and 2, paid the bank $50 to leave jail, landed on Cooper's Yard", 0, 13, 1450, "buy"))
        # ...or: a double gets out and moves, with no second roll; the fine paid first; a card used
        rules, state = self.lane(2, pos=[10, 0], jail=[1, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(3, 3)), state["jail"][0], state["pos"][0], state["again"], state["step"]),
                         ("rolled 3 and 3, a double: out of jail, landed on Orchard Road", 0, 16, False, "buy"))
        rules.act(state, 0, "buy", None, Dice())
        self.assertEqual(state["step"], "end")
        rules, state = self.lane(2, pos=[10, 0], jail=[2, 0], held={"luck": None, "fund": 0})
        self.assertEqual([b["id"] for b in rules.view(state, 0, names)["buttons"]], ["roll", "pay", "card"])
        self.assertEqual((rules.act(state, 0, "pay", None, Dice()), state["jail"][0], state["cash"][0], state["step"], state["held"]["fund"]), ("paid $50 to leave jail", 0, 1450, "roll", 0))
        self.assertRaises(tables.Refused, rules.act, state, 0, "pay", None, Dice())
        rules, state = self.lane(2, pos=[10, 0], jail=[2, 0], held={"luck": None, "fund": 0}, cash=[20, 1500])
        self.assertEqual([b["id"] for b in rules.view(state, 0, names)["buttons"]], ["roll", "card"])
        self.assertRaises(tables.Refused, rules.act, state, 0, "pay", None, Dice())
        self.assertEqual((rules.act(state, 0, "card", None, Dice()), state["jail"][0], state["held"], state["step"]), ("used a card to leave jail", 0, {"luck": None, "fund": None}, "roll"))
        # the corner that sends you there (a double doesn't give another roll); past the first corner, 200; a tax
        rules, state = self.lane(2, pos=[28, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 1)), state["pos"][0], state["jail"][0], state["step"], state["last"]),
                         ("rolled 1 and 1, landed on Go to jail, went to jail", 10, 1, "end", [28, 10]))
        rules, state = self.lane(2, pos=[38, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["pos"][0], state["cash"][0]), ("rolled 1 and 2, passed Start (+$200), landed on Mill Lane", 1, 1700))
        rules, state = self.lane(2, pos=[37, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["pos"][0], state["cash"][0], state["step"]), ("rolled 1 and 2, reached Start (+$200)", 0, 1700, "end"))
        rules, state = self.lane(2, pos=[1, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["cash"][0], state["step"]), ("rolled 1 and 2, landed on Harbour dues, paid the bank $200", 1300, "end"))
        # in another theme the same things have other names
        state = rules.new(2, rules.setup(2), Dice())
        state["n"] = 2
        rules.act(state, 0, "opt:theme", None, Dice())
        rules.act(state, 0, "go", None, Dice())
        state["pos"][0] = 28
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 1)), state["names"]["spaces"][10], rules.view(state, 0, ["a", "b"])["areas"][0]["spaces"][30]["lines"]),
                         ("rolled 1 and 1, landed on Go to the brig, went to the brig", "The brig", ["Go straight to the brig."]))
        self.assertTrue(all(pl.themes.problems(theme) == [] for theme in pl.themes.THEMES) and len({theme["id"] for theme in pl.themes.THEMES}) == 4)

    def test_property_lane_rents_and_cards(self):
        """What landing on someone's place costs; and each of the thirty-two cards, turned over in turn."""
        from gzhub import tables_propertylane as pl
        Dice, names = self.LoadedDice, ["will", "Maya"]
        # rents: a street bare, with the set, with houses; stations by how many; the works by the dice; nothing when mortgaged
        rules, state = self.lane(2, owner={at: 1 for at in pl.OWNABLE})
        rent = pl.rent_of
        self.assertEqual(([rent(state, at) for at in (1, 3, 9, 19, 29, 37, 39)], rent(state, 5), rent(state, 5, card="station"), rent(state, 12, 7), rent(state, 28, 12)),
                         ([4, 8, 16, 32, 48, 70, 100], 200, 400, 70, 120))
        state["houses"].__setitem__(39, 5)
        state["houses"].__setitem__(37, 4)
        state["houses"].__setitem__(1, 1)
        state["houses"].__setitem__(3, 1)
        self.assertEqual([rent(state, at) for at in (39, 37, 1, 3)], [2000, 1300, 10, 20])
        rules, state = self.lane(2, owner={1: 1, 5: 1, 15: 1, 12: 1, 6: 1, 8: 0, 9: 1})
        self.assertEqual((rent(state, 1), rent(state, 6), rent(state, 5), rent(state, 5, card="station"), rent(state, 12, 7), rent(state, 12, 7, card="works"), rent(state, 3), rent(state, 8)),
                         (2, 6, 50, 100, 28, 70, 0, 6))
        state["mort"][1] = state["mort"][5] = True
        self.assertEqual((rent(state, 1), rent(state, 5), rent(state, 15)), (0, 0, 50))
        self.assertEqual((pl.mortgage_of(1), pl.redeem_of(1), pl.mortgage_of(39), pl.redeem_of(39), pl.mortgage_of(12), pl.redeem_of(12), pl.redeem_of(9)), (30, 33, 200, 220, 75, 83, 66))
        # a mortgaged place charges nothing: landed on, and that's all
        rules, state = self.lane(2, owner={3: 1}, mort={3: True})
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["cash"], state["step"]), ("rolled 1 and 2, landed on Ferry Lane", [1500, 1500], "end"))
        # the works charge by the roll that brought you
        rules, state = self.lane(2, owner={12: 1}, pos=[5, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(3, 4)), state["cash"]), ("rolled 3 and 4, landed on Tidal Mill, paid {1} $28 rent", [1472, 1528]))

        # the cards. Luck's are met from space 4 with a 1 and a 2 (space 7); the Fund's from 14 (space 17)
        def turned(card, dice=(1, 2), **put):
            deck = "luck" if card.startswith("L") else "fund"
            at = [c[0] for c in pl.DECKS[deck]].index(card)
            rules_, state_ = self.lane(2, pos=[4 if deck == "luck" else 14, 0], at={"luck": at if deck == "luck" else 0, "fund": at if deck == "fund" else 0}, **put)
            said = rules_.act(state_, 0, "roll", None, Dice(*dice))
            self.assertEqual((state_["card"], said.startswith("rolled 1 and 2, drew a %s card" % ("Luck" if deck == "luck" else "Town Fund"))), ({"deck": deck, "id": card, "seat": 0}, True))
            return state_, said[len("rolled 1 and 2, drew a %s card" % ("Luck" if deck == "luck" else "Town Fund")):]
        built = {"owner": {1: 0, 3: 0}, "houses": {1: 5, 3: 4}}
        for card, want_said, want in (
            ("L1", ", reached Start (+$200)", {"pos": 0, "cash": [1700, 1500], "step": "end", "focus": 0}),
            ("L2", ", landed on Clocktower Place", {"pos": 24, "cash": [1500, 1500], "step": "buy"}),
            ("L3", ", landed on Baker's Row", {"pos": 11, "step": "buy"}),
            ("L4", ", landed on Tidal Mill", {"pos": 12, "step": "buy"}),
            ("L5", ", landed on Tram Depot", {"pos": 15, "step": "buy"}),
            ("L6", ", landed on Tram Depot", {"pos": 15, "step": "buy"}),
            ("L7", ", collected $50", {"pos": 7, "cash": [1550, 1500], "step": "end"}),
            ("L8", ", kept it", {"pos": 7, "held": {"luck": 0, "fund": None}}),
            ("L9", ", landed on Harbour dues, paid the bank $200", {"pos": 4, "cash": [1300, 1500], "last": [4, 4]}),
            ("L10", ", went to jail", {"pos": 10, "jail": [1, 0], "step": "end", "focus": 10}),
            ("L11", "", {"pos": 7, "cash": [1500, 1500]}),
            ("L12", ", paid the bank $15", {"cash": [1485, 1500]}),
            ("L13", ", passed Start (+$200), landed on Ferry Terminal", {"pos": 5, "cash": [1700, 1500], "step": "buy"}),
            ("L14", ", landed on Crown Esplanade", {"pos": 39, "step": "buy"}),
            ("L15", ", paid everyone $50", {"cash": [1450, 1550]}),
            ("L16", ", collected $150", {"cash": [1650, 1500]}),
            ("F1", ", reached Start (+$200)", {"pos": 0, "cash": [1700, 1500]}),
            ("F2", ", collected $200", {"pos": 17, "cash": [1700, 1500]}),
            ("F3", ", paid the bank $50", {"cash": [1450, 1500]}),
            ("F4", ", collected $50", {"cash": [1550, 1500]}),
            ("F5", ", kept it", {"held": {"luck": None, "fund": 0}}),
            ("F6", ", went to jail", {"pos": 10, "jail": [1, 0]}),
            ("F7", ", collected $100", {"cash": [1600, 1500]}),
            ("F8", ", collected $20", {"cash": [1520, 1500]}),
            ("F9", ", collected $10 from everyone", {"cash": [1510, 1490]}),
            ("F10", ", collected $100", {"cash": [1600, 1500]}),
            ("F11", ", paid the bank $100", {"cash": [1400, 1500]}),
            ("F12", ", paid the bank $50", {"cash": [1450, 1500]}),
            ("F13", ", collected $25", {"cash": [1525, 1500]}),
            ("F14", "", {"cash": [1500, 1500]}),
            ("F15", ", collected $10", {"cash": [1510, 1500]}),
            ("F16", ", collected $100", {"cash": [1600, 1500]}),
        ):
            state, said = turned(card)
            got = {key: (state[key][0] if key == "pos" else state[key]) for key in want}
            self.assertEqual((card, said, got), (card, want_said, want))
        self.assertEqual(len(pl.CARDS), 32)
        # repairs, with a hotel and four houses; a station and one of the works that someone owns
        state, said = turned("L11", **built)
        self.assertEqual((said, state["cash"]), (", paid the bank $200", [1300, 1500]))
        state, said = turned("F14", **built)
        self.assertEqual((said, state["cash"]), (", paid the bank $275", [1225, 1500]))
        state, said = turned("L5", owner={15: 1})
        self.assertEqual((said, state["cash"], state["step"]), (", landed on Tram Depot, paid {1} $50 rent", [1450, 1550], "end"))
        state, said = turned("L4", dice=(1, 2, 3, 4), owner={12: 1})
        self.assertEqual((said, state["cash"], state["dice"]), (", landed on Tidal Mill, rolled 3 and 4 for it, paid {1} $70 rent", [1430, 1570], [1, 2]))
        state, said = turned("L13", owner={5: 1, 15: 1})
        self.assertEqual((said, state["cash"]), (", passed Start (+$200), landed on Ferry Terminal, paid {1} $50 rent", [1650, 1550]))
        # the last Luck space sends a station card past the first corner; three back from it is a Fund space
        rules, state = self.lane(2, pos=[33, 0], at={"luck": 4, "fund": 0})
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["pos"][0], state["cash"][0]),
                         ("rolled 1 and 2, drew a Luck card, passed Start (+$200), landed on Ferry Terminal", 5, 1700))
        rules, state = self.lane(2, pos=[33, 0], at={"luck": 8, "fund": 1})
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["pos"][0], state["cash"][0], state["card"]["id"]),
                         ("rolled 1 and 2, drew a Luck card, drew a Town Fund card, collected $200", 33, 1700, "F2"))
        # a card someone keeps isn't in its deck until it's used; the deck comes round again
        rules, state = self.lane(2, pos=[4, 0], at={"luck": 7, "fund": 0}, held={"luck": 1, "fund": None})
        rules.act(state, 0, "roll", None, Dice(1, 2))
        self.assertEqual((state["card"]["id"], state["at"]["luck"], state["held"]["luck"]), ("L9", 9, 1))
        rules, state = self.lane(2, pos=[4, 0], at={"luck": 16 + 6, "fund": 0})
        rules.act(state, 0, "roll", None, Dice(1, 2))
        self.assertEqual((state["card"]["id"], state["cash"][0]), ("L7", 1550))
        # how a card reads: its own first sentence, then what it does, with the theme's names; the table shows the last one
        self.assertEqual((rules.card_text(state, "L2"), rules.card_text(state, "L10"), rules.card_text(state, "F9"), rules.card_text(state, "L11")),
                         ("You're wanted across town. Go on to Clocktower Place. If you pass Start, collect $200.", "Caught! Go straight to jail. You don't pass Start.",
                          "It's your birthday. Collect $10 from every other player.", "Your buildings need looking after. Pay $25 for each house you have and $100 for each hotel."))
        self.assertEqual(rules.view(state, 1, names)["areas"][0]["card"], {"t": "Luck", "x": "Your stall does well at the market. Collect $50."})
        state["names"]["cards"] = {"L7": "Your moon rocks sell well."}
        self.assertEqual(rules.card_text(state, "L7"), "Your moon rocks sell well. Collect $50.")
        for card in pl.CARDS:
            text = rules.card_text(state, card)
            self.assertTrue(20 < len(text) < 190 and text.endswith(".") and "%" not in text and "{" not in text, text)
        # the next roll clears the card away
        rules.act(state, 0, "end", None, Dice())
        rules.act(state, 1, "roll", None, Dice(1, 2))
        self.assertTrue("card" not in rules.view(state, 0, names)["areas"][0] and state["card"] is None)

    def test_property_lane_building_owing_and_the_end(self):
        """Houses and mortgages; owing more than you have, raising it, going bankrupt; and each way the game ends."""
        from gzhub import tables, tables_propertylane as pl
        Dice, names = self.LoadedDice, ["will", "Maya", "Mo"]

        def places(view):
            return {int(act["id"].split(":")[1]): [a["id"].split(":")[0] for a in space["acts"]] for space in view["areas"][0]["spaces"] for act in space.get("acts", [])[:1]}
        # building: on a whole set only, evenly, the fifth a hotel; selling evenly, for half
        rules, state = self.lane(2, owner={1: 0, 3: 0, 6: 0, 8: 0, 9: 1}, cash=[500, 1500])
        self.assertEqual(places(rules.view(state, 0, names)), {1: ["build", "mortgage"], 3: ["build", "mortgage"], 6: ["mortgage"], 8: ["mortgage"]})
        self.assertEqual((rules.act(state, 0, "build:1", None, Dice()), state["cash"][0], state["houses"][1], state["focus"]), ("built a house on Mill Lane", 450, 1, 1))
        for refused, who in (("build:1", 0), ("build:6", 0), ("mortgage:1", 0), ("mortgage:3", 0), ("sell:3", 0), ("build:3", 1), ("sell:1", 1), ("mortgage:9", 1), ("redeem:1", 0)):
            self.assertRaises(tables.Refused, rules.act, state, who, refused, None, Dice())
        self.assertEqual(places(rules.view(state, 0, names)), {1: ["sell"], 3: ["build"], 6: ["mortgage"], 8: ["mortgage"]})
        said = [rules.act(state, 0, "build:%d" % at, None, Dice()) for at in (3, 1, 3, 1, 3, 1, 3, 1, 3)]
        view = rules.view(state, 0, names)
        self.assertEqual((said[5:], state["houses"][1], state["houses"][3], state["cash"][0], places(view), view["areas"][0]["spaces"][1]["acts"], view["areas"][0]["spaces"][1]["st"],
                          rules.view(state, 1, names)["areas"][0]["spaces"][3]["st"], view["areas"][0]["spaces"][1]["h"]),
                         (["built a house on Mill Lane", "built a house on Ferry Lane", "built a hotel on Mill Lane", "built a hotel on Ferry Lane"], 5, 5, 0,
                          {1: ["sell"], 3: ["sell"], 6: ["mortgage"], 8: ["mortgage"]}, [{"id": "sell:1", "label": "Sell a hotel (+$25)"}], "Yours, with a hotel.",
                          "will's, with a hotel.", 5))
        self.assertRaises(tables.Refused, rules.act, state, 0, "build:1", None, Dice())
        self.assertEqual((rules.act(state, 0, "sell:1", None, Dice()), state["cash"][0], state["houses"][1], rules.view(state, 0, names)["areas"][0]["spaces"][1]["st"]),
                         ("sold a hotel on Mill Lane", 25, 4, "Yours, with 4 houses."))
        self.assertRaises(tables.Refused, rules.act, state, 0, "sell:1", None, Dice())   # (Ferry Lane's hotel first: evenly)
        self.assertRaises(tables.Refused, rules.act, state, 0, "build:1", None, Dice())  # (and no money for it)
        self.assertEqual(rules.view(state, 0, names)["areas"][0]["spaces"][3]["acts"][0]["label"], "Sell a hotel (+$25)")
        state["cash"][0] = 60
        self.assertEqual(rules.view(state, 0, names)["areas"][0]["spaces"][1]["acts"], [{"id": "build:1", "label": "Build a hotel ($50)"}])
        state["houses"][3] = 4
        self.assertEqual(rules.view(state, 0, names)["areas"][0]["spaces"][1]["acts"], [{"id": "build:1", "label": "Build a hotel ($50)"}, {"id": "sell:1", "label": "Sell a house (+$25)"}])
        # mortgages: half the price in hand, no rent, a tenth more to pay off; a mortgaged street stops building on its set
        self.assertEqual((rules.act(state, 0, "mortgage:6", None, Dice()), state["cash"][0], state["mort"][6], pl.rent_of(state, 6)), ("mortgaged Quay Street", 110, True, 0))
        view = rules.view(state, 0, names)
        self.assertEqual((view["areas"][0]["spaces"][6]["acts"], view["areas"][0]["spaces"][6]["st"], view["areas"][0]["spaces"][6]["m"]),
                         ([{"id": "redeem:6", "label": "Pay off the mortgage ($55)"}], "Yours, mortgaged.", True))
        self.assertRaises(tables.Refused, rules.act, state, 0, "mortgage:6", None, Dice())
        self.assertEqual((rules.act(state, 0, "redeem:6", None, Dice()), state["cash"][0], state["mort"][6]), ("paid off the mortgage on Quay Street", 55, False))
        rules, state = self.lane(2, owner={1: 0, 3: 0}, mort={3: True})
        self.assertEqual(places(rules.view(state, 0, names)), {1: ["mortgage"], 3: ["redeem"]})
        self.assertRaises(tables.Refused, rules.act, state, 0, "build:1", None, Dice())
        # only on your own turn
        self.assertRaises(tables.Refused, rules.act, state, 1, "mortgage:1", None, Dice())
        state["owner"][5] = 1
        self.assertRaises(tables.Refused, rules.act, state, 1, "mortgage:5", None, Dice())
        self.assertEqual(places(rules.view(state, 1, names)), {})

        # owing more than you have: the game waits for you. Enough raised and it's paid at once, and the turn goes on
        rules, state = self.lane(3, owner={5: 0, 15: 1, 25: 1}, cash=[30, 1500, 1500], pos=[12, 0, 0])
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["debts"], rules.turn(state), state["step"], state["cash"]),
                         ("rolled 1 and 2, landed on Tram Depot, couldn't pay {1} $50 rent", [[0, 1, 50]], 0, "end", [30, 1500, 1500]))
        mine, hers, his = (rules.view(state, seat, names) for seat in (0, 1, 2))
        self.assertEqual((mine["status"], mine["buttons"], places(mine), hers["status"], his["status"], self.lane_offers(hers), mine["areas"][0]["turn"]),
                         ("You owe Maya $50 and have $30. Press your places to sell houses or mortgage, until you have it.", [{"id": "bust", "label": "Go bankrupt", "main": False, "ask": "Go bankrupt? Everything you own goes to Maya, and you are out of the game."}],
                          {5: ["mortgage"]}, "Waiting for will, who owes you $50.", "Waiting for will, who owes Maya $50.", ([], []), 0))
        for refused in ("end", "roll", "buy", "redeem:5", "build:5"):
            self.assertRaises(tables.Refused, rules.act, state, 0, refused, None, Dice(1, 2))
        self.assertRaises(tables.Refused, rules.act, state, 1, "bust", None, Dice())
        self.assertEqual((rules.act(state, 0, "mortgage:5", None, Dice()), state["debts"], state["cash"], rules.turn(state), self.lane_offers(rules.view(state, 0, names))[0]),
                         ("mortgaged Ferry Terminal, paid {1} $50", [], [80, 1550, 1500], 0, ["end"]))
        # going bankrupt to another player: the houses are sold, and everything goes to them
        rules, state = self.lane(3, owner={39: 1, 37: 1, 1: 0, 3: 0, 5: 0}, houses={39: 5, 1: 1, 3: 1}, cash=[100, 1500, 1500], pos=[32, 0, 0], held={"luck": 0, "fund": None},
                                 mort={5: True})
        self.assertEqual(rules.act(state, 0, "roll", None, Dice(3, 4)), "rolled 3 and 4, landed on Crown Esplanade, couldn't pay {1} $2000 rent")
        mine = rules.view(state, 0, names)
        self.assertEqual((mine["status"], mine["buttons"], places(mine), pl.can_raise(state, 0)),
                         ("You owe Maya $2000 and have $100. You can't raise that much.", [{"id": "bust", "label": "Go bankrupt", "main": True, "ask": "Go bankrupt? Everything you own goes to Maya, and you are out of the game."}], {1: ["sell"], 3: ["sell"]}, 210))
        said = rules.act(state, 0, "bust", None, Dice())
        self.assertEqual((said, state["bust"], state["cash"], [state["owner"][at] for at in (1, 3, 5)], state["mort"][5], state["houses"][1], state["held"]["luck"], state["debts"],
                          state["turn"], state["step"], rules.result(state), pl.gone(state), pl.playing(state)),
                         ("went bankrupt, owing {1} $2000", [0], [0, 1650, 1500], [1, 1, 1], True, 0, 1, [], 1, "roll", None, [0], [1, 2]))
        view = rules.view(state, 0, names)
        self.assertEqual((view["seats"], view["areas"][0]["players"][0], self.lane_offers(view), view["status"], "w" in view["areas"][0]["spaces"][39], rules.glance(state, names)),
                         ([{"t": "bankrupt"}, {"t": "$1650"}, {"t": "$1500"}], {"cash": 0, "at": 39, "gone": "bankrupt"}, ([], []), "Maya's turn.", False, "Maya $1650 · Mo $1500"))
        self.assertRaises(tables.Refused, rules.act, state, 0, "roll", None, Dice(1, 2))
        self.assertRaises(tables.Refused, rules.resign, state, 0)
        # ...to the bank: the places go back to it, unmortgaged
        rules, state = self.lane(3, owner={1: 0, 5: 0}, mort={5: True}, cash=[20, 1500, 1500], pos=[1, 0, 0], held={"luck": None, "fund": 0})
        rules.act(state, 0, "roll", None, Dice(1, 2))
        self.assertEqual((state["debts"], rules.view(state, 2, names)["status"]), ([[0, None, 200]], "Waiting for will, who owes the bank $200."))
        self.assertEqual((rules.act(state, 0, "bust", None, Dice()), state["owner"][1], state["owner"][5], state["mort"][5], state["held"]["fund"], state["cash"], state["turn"]),
                         ("went bankrupt, owing the bank $200", None, None, False, None, [0, 1500, 1500], 1))
        # a card that has everyone pay: whoever can't is waited for, out of turn; then the turn goes on where it was
        rules, state = self.lane(3, owner={5: 1}, cash=[1500, 5, 1500], pos=[14, 0, 0], at={"luck": 0, "fund": 8})
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["cash"], state["debts"], rules.turn(state), state["turn"], state["step"]),
                         ("rolled 1 and 2, drew a Town Fund card, asked everyone for $10", [1510, 5, 1490], [[1, 0, 10]], 1, 0, "end"))
        mine, hers = rules.view(state, 0, names), rules.view(state, 1, names)
        self.assertEqual((mine["status"], self.lane_offers(mine), hers["status"], places(hers)),
                         ("Waiting for Maya, who owes you $10.", ([], []), "You owe will $10 and have $5. Press your places to sell houses or mortgage, until you have it.",
                          {5: ["mortgage"]}))
        self.assertRaises(tables.Refused, rules.act, state, 0, "end", None, Dice())
        self.assertEqual((rules.act(state, 1, "mortgage:5", None, Dice()), state["cash"], rules.turn(state), self.lane_offers(rules.view(state, 0, names))[0]),
                         ("mortgaged Ferry Terminal, paid {0} $10", [1520, 95, 1490], 0, ["end"]))
        # a card that has you pay everyone, without enough for all: paid to the first, owed to the next
        rules, state = self.lane(3, cash=[70, 1500, 1500], pos=[4, 0, 0], at={"luck": 14, "fund": 0})
        self.assertEqual((rules.act(state, 0, "roll", None, Dice(1, 2)), state["cash"], state["debts"]),
                         ("rolled 1 and 2, drew a Luck card, couldn't pay everyone $50", [20, 1550, 1500], [[0, 2, 50]]))
        self.assertEqual((rules.act(state, 0, "bust", None, Dice()), state["cash"]), ("went bankrupt, owing {2} $50", [0, 1550, 1520]))

        # the end. One player left: they win
        rules, state = self.lane(2, cash=[20, 1500], pos=[1, 0])
        rules.act(state, 0, "roll", None, Dice(1, 2))
        self.assertEqual((rules.act(state, 0, "bust", None, Dice()), state["over"], rules.result(state), rules.turn(state)),
                         ("went bankrupt, owing the bank $200", {"winner": 1, "why": "last"}, {"winner": 1, "scores": [0, 1500]}, None))
        self.assertTrue("scores" not in rules.view(dict(state, done=True), 1, names[:2]))
        rules, state = self.lane(2)
        self.assertEqual((rules.resign(state, 1), state["over"]["winner"], state["out"], state["bust"]), ("gave up", 0, [1], []))
        # giving up in the middle: the places go back to the bank, and it's the next player's turn
        rules, state = self.lane(3, owner={1: 0, 3: 0, 5: 1}, houses={1: 2, 3: 2})
        self.assertEqual((rules.resign(state, 0), state["out"], state["owner"][1], state["houses"][1], state["turn"], state["step"], "over" in state, rules.view(state, 1, names)["seats"]),
                         ("gave up", [0], None, 0, 1, "roll", False, [{"t": ""}, {"t": "$1500"}, {"t": "$1500"}]))
        # until the first player is out: the richest of the rest wins; level, nobody does
        rules, state = self.lane(3, opts={"theme": "harbour", "length": "first"}, owner={5: 1})
        rules.resign(state, 2)
        over = rules.view(dict(state, done=True), 0, names)
        self.assertEqual((state["over"], rules.result(state), over["scores"], over["over"]),
                         ({"winner": 1, "why": "first"}, {"winner": 1, "scores": [1500, 1700, 0]}, "Worth: will $1500, Maya $1700", "Nobody is ahead: a tie."))
        rules, state = self.lane(3, opts={"theme": "harbour", "length": "first"})
        rules.resign(state, 2)
        self.assertEqual(state["over"], {"winner": None, "why": "first"})
        # what you're worth: money, places at their prices (half when mortgaged), houses at what they cost
        rules, state = self.lane(2, owner={1: 0, 3: 0, 5: 0}, houses={1: 5, 3: 4}, mort={5: True}, cash=[10, 0])
        self.assertEqual((pl.worth(state, 0), pl.can_raise(state, 0), pl.buildings(state, 0)), (10 + 60 + 60 + 100 + 9 * 50, 10 + 9 * 25 + 30 + 30, (4, 1)))
        # a number of rounds: over when the turn comes back to whoever went first for the last time
        rules, state = self.lane(3, opts={"theme": "harbour", "length": "r15"}, round=14, turn=1, step="end", owner={39: 2})
        self.assertEqual((rules.view(state, 1, names)["areas"][1]["t"], rules.act(state, 1, "end", None, Dice()), state["round"], state["turn"], "over" in state),
                         ("Round 15 of 15. The richest wins.", "ended the turn", 14, 2, False))
        state["step"] = "end"
        self.assertEqual((rules.act(state, 2, "end", None, Dice()), state["round"], state["over"]), ("ended the turn", 15, {"winner": 2, "why": "rounds"}))
        # a round is counted past whoever went first even when they're out of the game
        rules, state = self.lane(3, bust=[0], turn=2, step="end")
        state["cash"][0] = 0
        self.assertEqual((rules.act(state, 2, "end", None, Dice()), state["turn"], state["round"]), ("ended the turn", 1, 1))
        # giving up while owing another player is no way round it: everything goes to them, as in a bankruptcy; owing
        # nobody (or the bank), the places go back to the bank
        rules, state = self.lane(3, owner={1: 0, 3: 0, 5: 0, 6: 2}, houses={1: 1, 3: 1}, cash=[20, 1500, 1500], debts=[[0, 1, 300]], held={"luck": 0, "fund": None})
        self.assertEqual((rules.resign(state, 0), state["cash"], [state["owner"][at] for at in (1, 3, 5, 6)], [state["houses"][at] for at in (1, 3)], state["held"]["luck"], state["debts"],
                          state["out"], "over" in state, rules.turn(state)),
                         ("gave up, leaving everything to {1}", [0, 1500 + 20 + 50, 1500], [1, 1, 1, 2], [0, 0], 1, [], [0], False, 1))
        rules, state = self.lane(3, owner={1: 0, 6: 2}, mort={1: True}, cash=[20, 1500, 1500], debts=[[0, None, 200]])
        self.assertEqual((rules.resign(state, 0), state["cash"], state["owner"][1], state["mort"][1], state["debts"]), ("gave up", [0, 1500, 1500], None, False, []))
        self.assertRaises(tables.Refused, rules.resign, state, 0)
        # someone who leaves before the game is set up: the next sets it up, and it starts without them
        state = rules.new(3, rules.setup(3), Dice())
        state["n"] = 3
        self.assertEqual((rules.resign(state, 0), rules.turn(state), "over" in state, rules.view(state, 2, names)["status"]), ("gave up", 1, False, "Maya sets the game up."))
        self.assertRaises(tables.Refused, rules.act, state, 0, "go", None, Dice())
        rules.act(state, 1, "go", None, Dice())
        self.assertEqual((state["turn"], state["first"], state["cash"], pl.playing(state)), (1, 1, [0, 1500, 1500], [1, 2]))
        state = rules.new(2, rules.setup(2), Dice())
        state["n"] = 2
        self.assertEqual((rules.resign(state, 0), state["over"]), ("gave up", {"winner": 1, "why": "last"}))

    def test_property_lane_on_a_kindle_and_the_page(self):
        """A game set up on the page and played from the page and a Kindle with the hub's dice loaded: what each is
        shown and told, the others' names in what's said, a place bought, rent, cards, doubles, jail; then one gives up."""
        from gzhub import tables, tables_propertylane as pl
        self.hub.table_rng = self.LoadedDice(1, 2, 2, 1, 2, 2, 3, 4, 6, 6, 5, 5, 4, 4)
        kindle = self.kindle(self.maya)
        g = self.hub.games
        status, lobby = self.will.ask("/play/api/start", {"kind": "propertylane", "invite": [self.maya_id]})
        gid = lobby["id"]
        card = next(c for c in self.will.ask("/play/api/board")[1]["games"] if c["kind"] == "propertylane")
        self.assertEqual((status, lobby["table"]["state"], card["tab"], card["title"], card.get("seat_choices"), card["what"]),
                         (200, "lobby", "tables", "Property Lane", [2, 3, 4, 5, 6], tables.GAMES["propertylane"].WHAT))
        self.assertEqual(kindle("/api/v1/games/%d/join" % gid, {})[0], 200)

        def his():
            return self.will.ask("/play/api/%d" % gid)[1]["table"]

        def hers():
            return kindle("/api/v1/games/%d/table" % gid)[1]["table"]

        def move(will, act, rev=None):
            body = {"act": act}
            if rev is not None:
                body["rev"] = rev
            status, got = self.will.ask("/play/api/%d/act" % gid, body) if will else kindle("/api/v1/games/%d/table" % gid, body)
            return got["table"] if status == 200 else (status, got["error"])

        def board(view):
            return next(area for area in view["areas"] if area["type"] == "track")
        # set up by whoever made it: a press on a line goes round its choices; the other watches
        a, b = his(), hers()
        self.assertEqual((a["v"], a["state"], a["my_turn"], b["my_turn"], a["status"], b["status"], a["areas"][0]["rows"], b["areas"][0]["rows"], self.lane_offers(a)[0], b["buttons"]),
                         (3, "playing", True, False, "Yours to set up: press a line to change it. Then press Start.", "will sets the game up.",
                          [{"t": "Theme", "v": "Harbour Town", "act": "opt:theme", "press": True}, {"t": "The game ends", "v": "Until one player is left", "act": "opt:length", "press": True}],
                          [{"t": "Theme", "v": "Harbour Town"}, {"t": "The game ends", "v": "Until one player is left"}], ["go", "custom"], []))
        self.assertEqual((move(True, "opt:theme")["note"], hers()["note"], move(True, "opt:length")["note"], [row["v"] for row in hers()["areas"][0]["rows"]], hers()["areas"][1]["t"]),
                         ("You chose the theme Outer Space.", "will chose the theme Outer Space.", "You set the game's end: until the first player is out.",
                          ["Outer Space", "Until the first player is out"], "Outer Space: from Dust Crater to Milky Way."))
        self.assertEqual((move(False, "go"), move(False, "opt:theme")), ((409, "not_maker"),) * 2)
        # started: everyone on the first corner with 1500; whoever sat down first goes first (the dice are loaded)
        a = move(True, "go")
        b = hers()
        track = board(a)
        self.assertEqual((a["v"], [x["type"] for x in a["areas"]], a["status"], b["status"], a["note"], b["note"], self.lane_offers(a), self.lane_offers(b),
                          [s["text"] for s in a["seats"]], track["players"], track["marks"], track["mine"], board(b)["mine"], track["money"], track["turn"], len(track["spaces"]),
                          track["spaces"][0], a["areas"][1]["t"], g.game(gid)["turn"], g.game(gid)["glance"]["text"]),
                         (6, ["track", "text"], "Your turn: roll the dice.", "will's turn.", "You started the game.", "will started the game.", (["roll"], []), ([], []),
                          ["$1500", "$1500"], [{"cash": 1500, "at": 0}, {"cash": 1500, "at": 0}], ["W", "M"], 0, 1, "$", 0, 40,
                          {"k": "start", "t": "Launch Pad", "lines": ["Collect $200 each time you pass."], "w": [0, 1]}, "Round 1. Until the first player is out.",
                          self.will_id, "will $1500 · Maya $1500"))
        self.assertEqual((move(False, "roll"), move(True, "buy"), move(True, "end"), move(True, "build:1"), move(True, "nothing")),
                         ((409, "not_your_turn"), (409, "bad_move"), (409, "bad_move"), (409, "bad_move"), (409, "bad_move")))
        # 1 and 2: a street nobody owns. Bought; then it's the buyer's to mortgage, and nobody else's
        a = move(True, "roll")
        self.assertEqual((a["note"], a["status"], [(x["id"], x["label"], x.get("main")) for x in a["buttons"]], board(a)["dice"], board(a)["focus"], board(a)["last"],
                          board(a)["spaces"][3]["w"], board(a)["spaces"][3]["st"], hers()["note"]),
                         ("You rolled 1 and 2, landed on Rubble Ridge.", "Rubble Ridge is for sale at $60. You have $1500.", [("buy", "Buy ($60)", True), ("pass", "Don't buy", None)],
                          [1, 2], 3, [0, 3], [0], "Nobody owns it.", "will rolled 1 and 2, landed on Rubble Ridge."))
        a = move(True, "buy")
        b = hers()
        mine, theirs = board(a)["spaces"][3], board(b)["spaces"][3]
        self.assertEqual((a["note"], b["note"], [s["text"] for s in b["seats"]], mine["o"], mine["st"], theirs["st"], mine["acts"], "acts" in theirs, self.lane_offers(a), self.lane_offers(b),
                          mine["lines"][0], mine["lines"][-1]),
                         ("You bought Rubble Ridge for $60.", "will bought Rubble Ridge for $60.", ["$1440", "$1500"], 0, "Yours.", "will's.", [{"id": "mortgage:3", "label": "Mortgage (+$30)"}],
                          False, (["end"], ["mortgage:3"]), ([], []), "Price $60", "A set with Dust Crater"))
        self.assertEqual((move(True, "end", a["rev"] - 1), move(False, "mortgage:3")), ((409, "stale"), (409, "not_your_turn")))  # (a double tap; and out of turn)
        # a turn ended is said and kept, but it's no news: the note goes on saying what the turn did. The lines kept
        # are offered as a list to read (`log`), which a game with only a few lines kept doesn't say
        a = move(True, "end")
        self.assertEqual((a["note"], a["said"][-2:], a.get("log"), hers()["note"], hers()["said"][-1], a["status"], self.events(gid)[-1]["body"]["t"]),
                         ("You bought Rubble Ridge for $60.", ["You bought Rubble Ridge for $60.", "You ended the turn."], True, "will bought Rubble Ridge for $60.",
                          "will ended the turn.", "Maya's turn.", "ended the turn"))
        # the other lands on it: rent, and each is told of it with the other's name
        b = move(False, "roll")
        a = his()
        self.assertEqual((b["note"], a["note"], [s["text"] for s in a["seats"]], self.events(gid)[-1]["kind"], self.events(gid)[-1]["body"]["t"], g.game(gid)["glance"]["text"],
                          board(a)["spaces"][3]["w"], self.lane_offers(b)),
                         ("You rolled 2 and 1, landed on Rubble Ridge, paid will $4 rent.", "Maya rolled 2 and 1, landed on Rubble Ridge, paid you $4 rent.", ["$1444", "$1496"], "table",
                          "rolled 2 and 1, landed on Rubble Ridge, paid will $4 rent", "will $1444 · Maya $1496", [0, 1], (["end"], [])))
        move(False, "end")
        # a double: a card from the first deck (the first corner, and 200), and another roll; then a card that sends
        # him on to a street, which he leaves
        a = move(True, "roll")
        self.assertEqual((a["note"], a["status"], [(x["id"], x["label"]) for x in a["buttons"]], board(a)["card"], board(a)["players"][0], board(hers())["card"]["t"]),
                         ("You rolled 2 and 2, drew a Signal card, reached Launch Pad (+$200).", "You rolled a double: roll again.", [("roll", "Roll again")],
                          {"t": "Signal", "x": "%s Go on to Launch Pad and collect $200." % (pl.themes.by_id("space").get("cards", {}).get("L1") or pl.CARDS["L1"][2])},
                          {"cash": 1644, "at": 0}, "Signal"))
        a = move(True, "roll")
        self.assertEqual((a["note"], a["status"], board(a)["players"][0]["at"], move(True, "pass")["note"]),
                         ("You rolled 3 and 4, drew a Signal card, landed on Gas Giant Junction.", "Gas Giant Junction is for sale at $240. You have $1644.", 24, "You didn't buy Gas Giant Junction."))
        # his place: no houses without the whole set; mortgaged and paid off again (a tenth more)
        self.assertEqual(move(True, "build:3"), (409, "bad_move"))
        a = move(True, "mortgage:3")
        self.assertEqual((a["note"], board(a)["spaces"][3].get("m"), board(a)["spaces"][3]["st"], board(a)["spaces"][3]["acts"], a["seats"][0]["text"], board(hers())["spaces"][3]["st"]),
                         ("You mortgaged Rubble Ridge.", True, "Yours, mortgaged.", [{"id": "redeem:3", "label": "Pay off the mortgage ($33)"}], "$1674", "will's, mortgaged."))
        a = move(True, "redeem:3")
        self.assertEqual((a["note"], "m" in board(a)["spaces"][3], a["seats"][0]["text"]), ("You paid off the mortgage on Rubble Ridge.", False, "$1641"))
        move(True, "end")
        # two doubles, a station bought each time; the third double is jail
        self.assertEqual((move(False, "roll")["status"], move(False, "buy")["status"], move(False, "roll")["note"], move(False, "buy")["note"]),
                         ("Beta Spaceport is for sale at $200. You have $1496.", "You rolled a double: roll again.", "You rolled 5 and 5, landed on Gamma Spaceport.",
                          "You bought Gamma Spaceport for $200."))
        b = move(False, "roll")
        a = his()
        self.assertEqual((b["note"], a["note"], board(a)["players"][1], board(a)["spaces"][10]["w"], board(a)["focus"], self.lane_offers(b), [s["text"] for s in a["seats"]],
                          board(a)["spaces"][15]["st"], board(b)["spaces"][25]["st"]),
                         ("You rolled a third double, went to the brig.", "Maya rolled a third double, went to the brig.", {"cash": 1096, "at": 10, "jail": True}, [1], 10,
                          (["end"], ["mortgage:15", "mortgage:25"]), ["$1641", "$1096"], "Maya's.", "Yours."))
        # she gives up from her Kindle: the game is over, his
        status, left = kindle("/api/v1/games/%d/leave" % gid, {"leave": True})
        a, b = his(), hers()
        game = g.game(gid)
        self.assertEqual((status, left["left"], game["state"], game["result"], a["state"], a["winner"], a["status"], b["status"], a["note"], b["note"], self.lane_offers(a),
                          self.lane_offers(b), board(a)["players"][1], [at for at, space in enumerate(board(a)["spaces"]) if "o" in space], [s["text"] for s in a["seats"]],
                          game["glance"]),
                         (200, "forfeit", "over", {"winner": self.will_id, "scores": {str(self.will_id): 1641 + 60, str(self.maya_id): 0}}, "over", 0, "You won!", "will won.",
                          "Maya gave up.", "You gave up.", ([], []), ([], []), {"cash": 0, "at": 10, "gone": "gave up"}, [3], ["$1641", ""],
                          {"text": "will $1641", "winner": self.will_id}))
        self.assertEqual(move(True, "roll"), (409, "over"))
        again = self.will.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual((again["kinds"][0], "checkers" in [k["kind"] for k in again["kinds"]]), ({"kind": "propertylane", "title": "Property Lane"}, True))
        page = self.web.get("/games/%d" % gid)[1]
        for line in ("chose the theme Outer Space", "landed on Rubble Ridge, paid will $4 rent", "rolled a third double, went to the brig"):
            self.assertTrue(line in page, "the game's page on the portal says: " + line)
        self.assertTrue("{0}" not in page and "{1}" not in page, "a line on the portal names a player, not a seat")
        # what's kept of what happened: the newest thirty lines here (six at a table that doesn't ask for more)
        state = {}
        for line in range(40):
            tables.said(state, line % 2, tables.Minor("ended the turn") if line % 4 == 3 else "did %d" % line, pl.PropertyLane.SAID)
        kept, news = tables.said_lines(state, ["will", "Maya"], 0), tables.said_lines(state, ["will", "Maya"], 0, True)
        self.assertEqual((len(kept), kept[0], kept[-1], kept[-2], len(news), news[-1], len(state["said"][-1]), json.loads(json.dumps(state)) == state),
                         (30, "You did 10.", "Maya ended the turn.", "You did 38.", 22, "You did 38.", 3, True))
        tables.said(state, 0, "did one more")
        self.assertEqual((len(state["said"]), tables.GAMES["checkers"].SAID, tables.GAMES["fivedice"].SAID, pl.PropertyLane.SAID), (6, 6, 6, 30))
        # a name in a line that names nobody's seat, and one past the table: as they are
        self.assertEqual((tables.named("paid {1} $4, then {0} and {7}", ["will", "Maya"], 0), tables.named("paid {1} $4", ["will", "Maya"], 1), tables.named("a {b} c", ["will"])),
                         ("paid Maya $4, then you and Someone", "paid you $4", "a {b} c"))
        # a theme made elsewhere is checked before it's kept: every name there, none twice, no braces
        theme = json.loads(json.dumps(pl.themes.by_id("space")))
        self.assertEqual(pl.themes.problems(theme), [])
        theme["streets"][4] = "Comet {1} Trail"
        theme["stations"][0] = theme["stations"][1]
        theme["money"] = ""
        self.assertEqual(pl.themes.problems(dict(theme, jail="x" * 27)), ["jail", "money", "streets", "twice"])

    def test_someone_without_a_kindle_at_the_table(self):
        """A guest with a link plays a table like anyone: the hub referees, so their page needs nothing more."""
        self.hub.table_rng = random.Random(7)

        def guest(link, path, data=None):
            headers = {"X-GZ-Guest-Link": link}
            if data is not None:
                headers["Content-Type"] = "application/json"
            status, text, _h = Client(self.port, self.hub.config.prefix).request("POST" if data is not None else "GET", path, body=data, headers=headers)
            return status, (json.loads(text) if text.startswith("{") else text)

        status, lobby = self.will.ask("/play/api/start", {"kind": "fivedice", "extra": 1})
        gid = lobby["id"]
        self.assertEqual((status, lobby["table"]["status"]), (200, "Waiting for 1 more with the game's code."))
        made = self.will.ask("/play/api/%d/guest" % gid, {"name": "Pat"})[1]
        link = made["path"].split("#", 1)[1]
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["table"]["status"], "Waiting for Pat (will's guest) to answer.")
        status, joined = guest(link, "/play/guest/api/%d/join" % gid, {})
        table = joined["table"]
        self.assertEqual((status, table["state"], table["me"], table["status"], [s["name"] for s in table["seats"]]),
                         (200, "playing", 1, "will's turn.", ["will", "Pat (will's guest)"]))
        # Will's turn, then Pat's: a roll and a box each, hers from her link's page
        view = self.will.ask("/play/api/%d/act" % gid, {"act": "roll"})[1]["table"]
        self.assertEqual(guest(link, "/play/guest/api/%d/act" % gid, {"act": "roll"})[1]["error"], "not_your_turn")
        self.will.ask("/play/api/%d/act" % gid, {"act": self.acts(view)[0], "rev": view["rev"]})
        status, hers = guest(link, "/play/guest/api/%d/act" % gid, {"act": "roll"})
        self.assertEqual((status, hers["table"]["my_turn"], len(self.acts(hers["table"])), hers["table"]["note"][:11]), (200, True, 13, "You rolled "))
        status, hers = guest(link, "/play/guest/api/%d/act" % gid, {"act": "score:chance", "rev": hers["table"]["rev"]})
        self.assertEqual((status, hers["table"]["status"], hers["table"]["seats"][1]["text"] != "0"), (200, "will's turn.", True))
        # she gives up: Will wins, and her page is asked to play again like his
        status, over = guest(link, "/play/guest/api/%d/resign" % gid, {})
        self.assertEqual((status, over["state"], over["table"]["status"][:9], over["again"]["kinds"][0]["kind"]), (200, "over", "will won.", "fivedice"))

    def test_a_move_is_whole_or_not_at_all(self):
        """Something going wrong after the rules said yes leaves the table as it was: nothing rolled, nobody uninvited."""
        from unittest import mock
        from gzhub import games as hubgames, tables
        self.hub.table_rng = random.Random(3)
        gid = self.will.ask("/play/api/start", {"kind": "fivedice", "invite": [self.maya_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        before = tables.load(self.hub.db, gid)
        seq = self.hub.games.game(gid)["seq"]
        with mock.patch.object(hubgames, "MAX_EVENTS", seq):
            status, why = self.will.ask("/play/api/%d/act" % gid, {"act": "roll"})
        self.assertEqual((status, why["error"], why["why"]), (409, "too_long", tables.WHY["too_long"]))
        self.assertEqual((tables.load(self.hub.db, gid), self.hub.games.game(gid)["seq"], self.hub.db.conn.in_transaction), (before, seq, False))
        # (and it plays on once there's room)
        self.assertEqual(self.will.ask("/play/api/%d/act" % gid, {"act": "roll"})[1]["table"]["rev"], before[1] + 1)
        # a table started sooner that can't be dealt: whoever was asked is asked still
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam_id = self.hub.db.user_by_name("sam")["id"]
        gid = self.will.ask("/play/api/start", {"kind": "fivedice", "invite": [self.maya_id, sam_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        real = self.hub.games.add_event

        def no_table(game_id, user_id, after, kind, body, **more):
            return (None, "full") if kind == "table" else real(game_id, user_id, after, kind, body, **more)
        with mock.patch.object(self.hub.games, "add_event", no_table):
            status, why = self.will.ask("/play/api/%d/act" % gid, {"act": "start"})
        game = self.hub.games.game(gid)
        self.assertEqual((status, why["error"], game["invited"], game["seats"], tables.load(self.hub.db, gid)), (409, "too_long", [sam_id], 3, None))
        self.assertEqual(self.will.ask("/play/api/%d/act" % gid, {"act": "start"})[1]["table"]["state"], "playing")


class GuestLinks(PlayCase):
    """Someone without a Kindle: asked to a game with a link (from a Kindle, or a person's page), played on the guest
    page with no account; the link opens their games and nothing else, and is kept only as its SHA-256."""

    def guest(self, link, method, path, data=None):
        headers = {"X-GZ-Guest-Link": link}
        if data is not None:
            headers["Content-Type"] = "application/json"
        status, text, _h = Client(self.port, self.hub.config.prefix).request(method, path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def test_guest_profiles_on_users(self):
        from gzhub import computer
        page, remove = "/users/guests", "/users/guests/remove"
        db = self.hub.db
        self.assertIn('href="/users/guests"', self.will.get("/")[1])
        self.assertIn('href="/users/guests"', self.maya.get("/games")[1])
        bot = computer.player(db)
        self.assertIn("No guest profiles", self.will.get(page)[1])
        own = db.guest_for(self.will_id, "Pat")
        gid = self.maya.ask("/play/api/start", {"kind": "wordtiles", "seats": 2})[1]["id"]
        made = self.maya.ask("/play/api/%d/guest" % gid, {"name": "Jo & Sam"})[1]
        guest, key = made["guest"]["id"], made["path"].split("#")[1]
        member_page = self.maya.get(page)[1]
        self.assertIn("Jo &amp; Sam", member_page)
        self.assertNotIn("<h2>Pat</h2>", member_page)
        self.assertIn("<h2>Pat</h2>", self.will.get(page)[1])
        profile = re.search('name="profile" value="([^"]+)"', member_page).group(1)
        fields = {"csrf": self.will.token, "profile": profile}
        self.assertEqual(self.will.post(remove, dict(fields, csrf=""))[0], 403)
        for who in (self.will_id, self.maya_id, bot):
            self.assertEqual(self.will.post(remove, dict(fields, profile=db.user(who)["username"]))[0], 404)
        self.assertEqual(self.maya.post(remove, {"csrf": self.maya.token, "profile": db.user(own)["username"]})[0], 404)
        self.assertEqual(self.will.post(remove, fields)[0], 303)
        self.assertNotIn(guest, self.hub.games.game(gid)["invited"])
        self.assertEqual(self.guest(key, "GET", "/play/guest/api/games")[1]["error"], "no_link")
        new = db.guest_for(self.maya_id, "Jo & Sam")
        self.assertEqual(self.will.post(remove, fields)[0], 404)  # old confirmation
        self.assertEqual(self.maya.post(remove, {"csrf": self.maya.token, "profile": db.user(new)["username"]})[0], 303)
        self.assertIsNone(db.user(new))
        self.assertTrue(db.is_guest(own) and db.is_guest(bot))

    def test_guest_profiles_recheck_active_seats(self):
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles", "seats": 2})[1]["id"]
        made = self.will.ask("/play/api/%d/guest" % gid, {"name": "Pat"})[1]
        guest, key = made["guest"]["id"], made["path"].split("#")[1]
        fields = {"csrf": self.will.token, "profile": self.hub.db.user(guest)["username"]}
        self.assertEqual(self.guest(key, "POST", "/play/guest/api/%d/join" % gid, {})[0], 200)
        status, body, _h = self.will.post("/users/guests/remove", fields)
        self.assertEqual(status, 409)
        self.assertIn('href="/games/%d"' % gid, body)
        self.assertNotIn("Confirm removal", body)
        self.assertEqual(self.will.post("/people/%d/remove" % guest, fields)[0], 404)
        self.assertTrue(self.hub.db.is_guest(guest))
        self.hub.games.close(gid, self.will_id)
        self.assertEqual(self.will.post("/users/guests/remove", fields)[0], 303)

    def test_manage_own_guests(self):
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles", "seats": 2})[1]["id"]
        made = self.will.ask("/play/api/%d/guest" % gid, {"name": "Pat"})[1]
        guest = made["guest"]["id"]
        old = made["path"].split("#")[1]
        manage = "/play/api/people/guest"
        device = "/api/v1/people/guest"
        kindle = Client(self.port, self.hub.config.prefix)
        token = self.enrol()[1]["token"]
        for action in ("link", "remove"):
            args = {"who": guest, "action": action}
            self.assertEqual(self.maya.ask(manage, args)[0], 404)
            self.assertEqual(self.will.ask(manage, dict(args, who=self.maya_id))[0], 404)
            self.assertEqual(self.will.ask(manage, dict(args, who=True))[0], 400)
            self.assertEqual(self.will.ask(manage, dict(args, who=0))[0], 400)
        link = kindle.api(device, {"who": guest, "action": "link"}, token)[1]["path"].split("#")[1]
        self.assertNotEqual(old, link)
        for key in (old, link):
            self.assertEqual(self.guest(key, "GET", "/play/guest/api/games")[1]["current"], gid)
        self.assertEqual(self.will.ask(manage, {"who": guest, "action": "remove"}), (200, {"removed": True}))
        self.assertNotIn(guest, self.hub.games.game(gid)["invited"])
        self.assertNotIn(guest, [p["id"] for p in self.will.ask("/play/api/people?kind=wordtiles")[1]["people"]])
        self.assertFalse(self.hub.db.is_guest(guest))
        for key in (old, link):
            self.assertEqual(self.guest(key, "GET", "/play/guest/api/games")[1]["error"], "no_link")
        self.assertEqual(self.will.ask(manage, {"who": guest, "action": "remove"})[0], 404)
        # The seat and name can be used again. A seated player cannot be removed mid-game.
        other = self.will.ask("/play/api/%d/guest" % gid, {"name": "Pat"})[1]
        who = other["guest"]["id"]
        path = self.will.ask(manage, {"who": who, "action": "link"})[1]["path"]
        self.assertEqual(self.guest(path.split("#")[1], "POST", "/play/guest/api/%d/join" % gid, {})[0], 200)
        self.assertEqual(kindle.api(device, {"who": who, "action": "remove"}, token)[1]["error"], "playing")
        self.assertIn(who, self.hub.games.game(gid)["players"])
        self.hub.games.close(gid, self.will_id)
        self.assertEqual(kindle.api(device, {"who": who, "action": "remove"}, token)[0], 200)

    def test_a_guest_from_a_kindle(self):
        _s, enrolled = self.enrol()
        token = enrolled["token"]
        kindle = Client(self.port, self.hub.config.prefix)
        made = kindle.api("/api/v1/games", {"kind": "mancala", "setup": {"rules": 1, "seats": 2}, "turn": self.will_id}, token)[1]["game"]
        gid = made["id"]
        # only a player asks a guest, by a name
        self.assertEqual(self.maya.ask("/play/api/%d/guest" % gid, {"name": "Grandma"})[0], 404)
        self.assertEqual(kindle.api("/api/v1/games/%d/guest" % gid, {"name": " \t"}, token), (400, {"error": "bad_request"}))
        status, asked = kindle.api("/api/v1/games/%d/guest" % gid, {"name": "Grandma"}, token)
        self.assertEqual(status, 200)
        link = asked["path"].split("#", 1)[1]
        guest = asked["guest"]["id"]
        self.assertTrue(asked["path"].startswith("/play/guest#") and len(link) >= 30 and asked["url"] is None)
        self.assertEqual((asked["guest"]["name"], self.hub.games.game(gid)["invited"]), ("Grandma (will's guest)", [guest]))
        # the game's two seats are taken (Will, and Grandma asked): no one else; the same guest again: another good link
        self.assertEqual(kindle.api("/api/v1/games/%d/guest" % gid, {"name": "Grandpa"}, token), (409, {"error": "full"}))
        status, again = kindle.api("/api/v1/games/%d/guest" % gid, {"who": guest}, token)
        second = again["path"].split("#", 1)[1]
        self.assertEqual((status, again["guest"]["id"]), (200, guest))
        self.assertNotEqual(second, link)
        # the guest's page: no account, nothing of the link in it; its script, before signing in
        out = Client(self.port, self.hub.config.prefix)
        status, page, headers = out.get("/play/guest")
        self.assertEqual(status, 200)
        self.assertIn('data-guest="1"', page)
        self.assertNotIn(link, page)
        self.assertIn("script-src 'self'", headers["Content-Security-Policy"])
        self.assertEqual(out.get("/static/play.js")[0], 200)
        # without the link, or with another: nothing; with it: their game, theirs to answer
        self.assertEqual(out.get("/play/guest/api/games")[0], 404)
        self.assertEqual(self.guest("x" * 32, "GET", "/play/guest/api/games")[1]["error"], "no_link")
        status, mine = self.guest(link, "GET", "/play/guest/api/games")
        self.assertEqual((status, mine["current"], mine["name"], mine["host"]), (200, gid, "Grandma", "will"))
        self.assertEqual([(g["id"], g["asked"], g["with"]) for g in mine["games"]], [(gid, True, ["will"])])
        view = self.guest(second, "GET", "/play/guest/api/%d" % gid)[1]
        self.assertEqual((view["can_join"], view["asked"], view["by"], view["again"]), (True, True, "will", None))
        # nothing else of the hub: another game (even an open one), the board, the people, a person's pages, making links
        other = self.will.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        self.assertEqual(self.guest(link, "GET", "/play/guest/api/%d" % other)[0], 404)
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/join" % other, {})[0], 404)
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/guest" % gid, {"name": "Grandpa"})[0], 404)
        self.assertEqual(self.guest(link, "GET", "/play/api/board")[0], 303)
        self.assertEqual(self.guest(link, "GET", "/play/guest/api/board")[0], 404)
        self.assertEqual(self.guest(link, "GET", "/api/v1/people")[0], 401)
        # Grandma plays: she says yes, Will sows (his Kindle), she sows on her page; then she gives up
        status, joined = self.guest(link, "POST", "/play/guest/api/%d/join" % gid, {})
        self.assertEqual((status, joined["can_join"], [p["id"] for p in joined["players"]]), (200, False, [self.will_id, guest]))
        self.assertEqual(kindle.api("/api/v1/games/%d/events" % gid, {"kind": "move", "after": 1, "body": {"pit": 2}, "turn": guest}, token)[0], 200)
        state = self.guest(link, "GET", "/play/guest/api/%d" % gid)[1]
        self.assertTrue(state["my_turn"])
        status, after = self.guest(link, "POST", "/play/guest/api/%d/move" % gid, {"after": state["seq"], "pit": state["moves"][0]})
        self.assertEqual((status, self.events(gid)[-1]["by"]), (200, guest))
        status, gave = self.guest(link, "POST", "/play/guest/api/%d/resign" % gid, {"after": after["seq"]})
        self.assertEqual((status, gave["over"]), (200, True))
        # the end: Play again, the same game only (a guest)
        self.assertEqual([k["kind"] for k in gave["again"]["kinds"]], ["mancala"])
        self.assertEqual((gave["again"]["with"], gave["again"].get("next")), (["will"], None))
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/again" % gid, {"kind": "wordtiles"})[1]["error"], "not_again")
        # Will plays again from his Kindle (gzreader_gameagain.lua): her page, following the finished game, hears of it
        heard = {}

        def follow():
            heard["view"] = self.guest(link, "GET", "/play/guest/api/%d?follow=1&wait=10" % gid)[1]
        waiter = threading.Thread(target=follow)
        waiter.start()
        time.sleep(0.5)
        status, rematch = kindle.api("/api/v1/games", {"kind": "mancala", "invite": [guest], "setup": {"rules": 1, "seats": 2}, "turn": self.will_id, "after": gid}, token)
        waiter.join(15)
        nid = rematch["game"]["id"]
        self.assertEqual(heard["view"]["again"]["next"], {"id": nid, "kind": "mancala", "title": "Mancala", "by": "will", "mine": False, "asked": True,
                                                         "playing": False, "over": False})
        # she says yes on her page: the new game is hers too, and her list puts it first
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/join" % nid, {})[0], 200)
        self.assertEqual(self.guest(second, "GET", "/play/guest/api/games")[1]["current"], nid)
        # her own Play again, after that one: Will is asked
        self.guest(link, "POST", "/play/guest/api/%d/resign" % nid, {"after": self.hub.games.game(nid)["seq"]})
        status, hers = self.guest(link, "POST", "/play/guest/api/%d/again" % nid, {"kind": "mancala"})
        third = self.hub.games.game(hers["id"])
        self.assertEqual((status, third["by"], third["invited"], self.hub.games.next_of(nid, self.will_id)["id"]), (200, guest, [self.will_id], hers["id"]))
        # what the link holds is kept only as its SHA-256, and never logged
        with open(self.hub.config.db_path, "rb") as f:
            kept = f.read()
        self.assertNotIn(link.encode(), kept)
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM guest_links WHERE token_hash = ?", (hashlib.sha256(link.encode()).hexdigest(),))["n"], 1)
        self.assertNotIn(link, "\n".join(self.log))
        said = [row["text"] for row in self.hub.db.all("SELECT text FROM activity ORDER BY id")]
        self.assertIn("will asked Grandma (will's guest) to Mancala with a link to play on the hub's page.", said)
        self.assertIn("Grandma (will's guest) opened their link to play on the hub's page.", said)
        # a guest isn't a person of the household, and doesn't ask guests of their own (a Kindle handed to them)
        self.assertTrue(self.hub.db.is_guest(guest))

    def test_a_guest_from_a_persons_page(self):
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles", "seats": 2})[1]["id"]
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertTrue(state["can_invite_guest"])
        theirs = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((theirs["can_invite_guest"], theirs["can_join"]), (False, True))  # (not playing in it; it's open)
        # (the page's token is needed, as for any change)
        bare = Browser(self.port, self.hub.config.prefix, "wrong")
        bare.cookie = self.will.cookie
        self.assertEqual(bare.ask("/play/api/%d/guest" % gid, {"name": "Pat"})[0], 403)
        status, made = self.will.ask("/play/api/%d/guest" % gid, {"name": "Pat"})
        self.assertEqual(status, 200)
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["invited"], state["can_invite_guest"]), ([{"name": "Pat (will's guest)", "me": False}], False))
        # the seat is kept for her: Will's page says whom it waits for, and Maya can't take it
        self.assertEqual(state["status"], "Waiting for Pat (will's guest) to join.")
        theirs = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((theirs["can_join"], theirs["status"]), (False, "You're watching this game."))
        self.assertEqual(self.maya.ask("/play/api/%d/join" % gid, {})[0], 409)
        link = made["path"].split("#", 1)[1]
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/join" % gid, {})[0], 200)
        # a whole Word Tiles game isn't needed: Will gives up; his page offers Play again, or another game for two
        self.will.ask("/play/api/%d/resign" % gid, {"after": self.hub.games.game(gid)["seq"]})
        mine = self.will.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual([k["kind"] for k in mine["kinds"]], ["wordtiles", "mancala", "mosaic", "hangman", "battleship", "bingo", "wordguess"] + list(hub_games.TABLE_KINDS))
        status, next_game = self.will.ask("/play/api/%d/again" % gid, {"kind": "battleship"})
        self.assertEqual((status, next_game["kind"], self.hub.games.game(next_game["id"])["invited"]), (200, "battleship", [self.hub.games.game(gid)["players"][1]]))
        # Pat, on her page, is asked; she presses Play again at the same moment: it's Will's game she's asked to
        theirs = self.guest(link, "GET", "/play/guest/api/%d" % gid)[1]["again"]["next"]
        self.assertEqual((theirs["kind"], theirs["asked"], theirs["by"]), ("battleship", True, "will"))
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/again" % gid, {"kind": "wordtiles"})[1]["error"], "next_taken")
        # No thanks: it's gone from her page
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/decline" % next_game["id"], {})[0], 200)
        self.assertNotIn(next_game["id"], [g["id"] for g in self.guest(link, "GET", "/play/guest/api/games")[1]["games"]])
        # a game for three with one asked by a link: one seat still anyone's
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles", "seats": 3})[1]["id"]
        self.assertEqual(self.will.ask("/play/api/%d/guest" % gid, {"name": "Jo"})[0], 200)
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["status"],
                         "Waiting for Jo (will's guest) to join, and 1 more player: anyone on the hub can join from their Kindle or this page.")
        self.assertTrue(self.maya.ask("/play/api/%d" % gid)[1]["can_join"])

    def test_how_many_guests(self):
        gids = [self.will.ask("/play/api/start", {"kind": "bingo"})[1]["id"] for _i in range(2)]
        for n in range(8):
            self.assertEqual(self.will.ask("/play/api/%d/guest" % gids[0], {"name": "Guest %d" % n})[0], 200)
        status, why = self.will.ask("/play/api/%d/guest" % gids[1], {"name": "One more"})
        self.assertEqual((status, why["error"]), (409, "too_many_guests"))
        # the same name is the same guest: still fine
        self.assertEqual(self.will.ask("/play/api/%d/guest" % gids[1], {"name": "guest 3"})[0], 200)


class NewGameWithPeople(PlayCase):
    """New game with people on a person's page (the owner, 2026-12-20: "invite people on the hub to a game and also
    invite people [without a Kindle] to play on their phones"): people on the hub asked, seats kept for people without a
    Kindle (a code), a turn limit, as a Kindle's New game with friends makes it."""

    def test_who_can_be_asked(self):
        mine = self.hub.db.guest_for(self.will_id, "Grandma")
        self.hub.db.guest_for(self.maya_id, "Theo")
        status, said = self.will.ask("/play/api/people?kind=wordtiles")
        self.assertEqual(status, 200)
        self.assertEqual((said["me"], said["max"], said["paces"]), (self.will_id, 3, [1, 3, 7]))
        self.assertEqual([(p["id"], p["name"], p["guest"]) for p in said["people"]],
                         [(self.maya_id, "Maya", False), (mine, "Grandma", True)])
        self.assertEqual((self.will.ask("/play/api/people?kind=bingo")[1]["max"], self.will.ask("/play/api/people?kind=bingo")[1]["paces"]), (11, []))
        self.assertEqual(self.will.ask("/play/api/people?kind=mancala")[1]["max"], 1)

    def test_word_tiles_with_maya_and_someone_without_a_kindle(self):
        status, state = self.will.ask("/play/api/start", {"kind": "wordtiles", "invite": [self.maya_id], "extra": 1, "pace": 7})
        self.assertEqual(status, 200)
        gid = state["id"]
        game = self.hub.games.game(gid)
        self.assertEqual((game["seats"], game["players"], game["invited"], game["open"], game["setup"]["pace"]),
                         (3, [self.will_id], [self.maya_id], False, 7))
        self.assertEqual((state["can_invite_guest"], state["invited"]), (True, [{"name": "Maya", "me": False}]))
        self.assertEqual(state["status"], "Waiting for Maya to join, and 1 more with the game's code.")
        # Maya: asked, on her page (her Kindle has it too); the seat left: a code's, nobody else's
        mine = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((mine["asked"], mine["can_join"]), (True, True))
        friends = self.maya.ask("/play/api/board")[1]["friends"]
        self.assertEqual((friends["invites"], friends["names"]), (1, ["Word Tiles"]))
        code = self.will.ask("/play/api/%d/code" % gid, {})[1]
        self.assertEqual(code["left"], 1)
        joined = Client(self.port, self.hub.config.prefix).request("POST", "/join/api", body={"code": code["code"], "name": "Grandpa"},
                                                                  headers={"Content-Type": "application/json"})
        self.assertEqual(joined[0], 200)
        self.assertEqual(self.maya.ask("/play/api/%d/join" % gid, {})[0], 200)
        game = self.hub.games.game(gid)
        self.assertEqual((len(game["players"]), game["invited"], game["state"] != "waiting"), (3, [], True))
        self.assertIn("with 1 asked and 1 seats for a code", "\n".join(self.log))

    def test_the_games_seats(self):
        # Mancala and Battleship take two; Bingo twelve; Hangman as many as are chosen and you
        status, state = self.will.ask("/play/api/start", {"kind": "mancala", "invite": [self.maya_id]})
        self.assertEqual((status, self.hub.games.game(state["id"])["seats"], self.hub.games.game(state["id"])["open"]), (200, 2, False))
        self.assertEqual(self.will.ask("/play/api/start", {"kind": "mancala", "invite": [self.maya_id], "extra": 1}),
                         (400, {"error": "too_many_people", "why": "That's more people than this game takes."}))
        status, state = self.will.ask("/play/api/start", {"kind": "bingo", "invite": [self.maya_id], "extra": 3})
        self.assertEqual((status, self.hub.games.game(state["id"])["seats"]), (200, 12))
        status, state = self.will.ask("/play/api/start", {"kind": "wordtiles", "extra": 2})
        self.assertEqual((status, state["status"]), (200, "Waiting for 2 more to join with the game's code."))
        status, state = self.will.ask("/play/api/start", {"kind": "hangman", "extra": 1})
        game = self.hub.games.game(state["id"])
        self.assertEqual((status, game["seats"], game["invited"], game["open"]), (200, 2, [], False))
        # what can't be asked
        for body, why in (({"kind": "wordtiles"}, None), ({"kind": "wordtiles", "invite": []}, "nobody"), ({"kind": "wordtiles", "invite": [self.will_id]}, "bad_request"),
                          ({"kind": "wordtiles", "invite": [self.maya_id, self.maya_id]}, "bad_request"), ({"kind": "wordtiles", "invite": ["2"]}, "bad_request"),
                          ({"kind": "wordtiles", "invite": [999]}, "bad_players"), ({"kind": "wordtiles", "extra": 4}, "too_many_people"),
                          ({"kind": "wordtiles", "invite": [self.maya_id], "extra": -1}, "bad_request")):
            status, said = self.will.ask("/play/api/start", body)
            if why is None:
                self.assertEqual((status, self.hub.games.game(said["id"])["open"]), (200, True))  # (no one asked: an open game, as before)
            else:
                self.assertEqual((status, said["error"]), (400, why), body)
        self.assertEqual(self.will.ask("/play/api/start", {"kind": "wordtiles", "invite": [999]})[1]["why"], "Someone you asked isn't on the hub any more.")


class GameCodes(PlayCase):
    """People without a Kindle join with a game's code (from a Kindle, or a person's page) and their own name, on the
    /join page; each is then a guest with a link of their own, which their browser keeps; wrong codes are counted."""

    def join(self, data, forwarded=None):
        headers = {"Content-Type": "application/json"}
        if forwarded:
            headers["X-Forwarded-For"] = forwarded
        status, text, _h = Client(self.port, self.hub.config.prefix).request("POST", "/join/api", body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def guest(self, link, method, path, data=None):
        headers = {"X-GZ-Guest-Link": link}
        if data is not None:
            headers["Content-Type"] = "application/json"
        status, text, _h = Client(self.port, self.hub.config.prefix).request(method, path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def test_a_code_from_a_kindle(self):
        _s, enrolled = self.enrol()
        token = enrolled["token"]
        kindle = Client(self.port, self.hub.config.prefix)
        gid = kindle.api("/api/v1/games", {"kind": "mancala", "setup": {"rules": 1, "seats": 2}, "turn": self.will_id}, token)[1]["game"]["id"]
        # a player makes it, not someone else
        self.assertEqual(self.maya.ask("/play/api/%d/code" % gid, {})[0], 404)
        status, made = kindle.api("/api/v1/games/%d/code" % gid, {}, token)
        self.assertEqual(status, 200)
        code = made["code"]
        self.assertTrue(re.fullmatch(r"[0-9]{6}", code))
        self.assertEqual((made["path"], made["address"], made["url"], made["left"]), ("/join#" + code, None, None, 1))
        self.assertGreater(made["expires"], time.time() + 23 * 3600)
        # (kept only as a SHA-256)
        self.assertEqual([r["code_hash"] for r in self.hub.db.all("SELECT code_hash FROM game_codes")], [self.hub.games.code_hash(code)])
        # Will's Kindle's list says the game has a code that works (its Show code), while a seat is free
        def listed():
            _st, text, _hd = kindle.request("GET", "/api/v1/games", headers={"Authorization": "Bearer " + token})
            return {x["id"]: x for x in json.loads(text)["games"]}[gid]
        self.assertTrue(listed()["code"])
        # the page, before signing in, and its script
        out = Client(self.port, self.hub.config.prefix)
        status, page, headers = out.get("/join")
        self.assertEqual(status, 200)
        self.assertIn('id="join"', page)
        self.assertIn("/static/join.js", page)
        self.assertIn("script-src 'self'", headers["Content-Security-Policy"])
        self.assertEqual(out.get("/static/join.js")[0], 200)
        self.assertEqual(out.get("/join/api")[0], 404)
        # a wrong code; the right one (as typed: spaces, a phone's other digits): which game, and a name wanted
        wrong = "%06d" % ((int(code) + 1) % 1000000)
        status, said = self.join({"code": wrong})
        self.assertEqual((status, said["error"]), (404, "bad_code"))
        self.assertIn("isn't right", said["why"])
        self.assertEqual(self.join({"code": "abc"})[1]["error"], "bad_code")
        typed = code[:3] + " " + "".join(chr(0xFF10 + int(d)) for d in code[3:])
        status, said = self.join({"code": typed, "known": []})
        self.assertEqual((status, said), (200, {"need_name": True, "title": "Mancala", "host": "will", "left": 1}))
        self.assertEqual(self.join({"code": code, "name": " \t "})[1]["error"], "bad_request")
        # Grandma's name: she's in, with a link of her own
        status, joined = self.join({"code": code, "name": "Grandma", "known": ["x" * 32]})
        self.assertEqual((status, joined["joined"], joined["game"], joined["title"], joined["host"]), (200, True, gid, "Mancala", "will"))
        link = joined["token"]
        grandma = self.hub.games.game(gid)["players"][1]
        self.assertEqual((self.hub.games.game(gid)["players"], self.hub.games.game(gid)["invited"]), ([self.will_id, grandma], []))
        self.assertEqual(self.join({"code": code, "name": "Grandpa"}), (409, {"error": "full", "why": "That game is full."}))
        self.assertNotIn("code", listed())
        status, mine = self.guest(link, "GET", "/play/guest/api/games")
        self.assertEqual((status, mine["name"], mine["host"], mine["current"]), (200, "Grandma", "will", gid))
        # her browser again, with the code: the same Grandma, back to her game (no name asked)
        status, again = self.join({"code": code, "known": ["x" * 32, link]})
        self.assertEqual((status, again["token"], again["game"]), (200, link, gid))
        # a guest makes no codes; the Kindle sees her as a player; nothing of the code in the log
        self.assertEqual(self.guest(link, "POST", "/play/guest/api/%d/code" % gid, {})[0], 404)
        self.assertEqual(self.hub.db.user(grandma)["display_name"], "Grandma (will's guest)")
        self.assertNotIn(code, "\n".join(self.log))
        self.assertNotIn(link, "\n".join(self.log))
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertIn("will made a code for people without a Kindle to join their Mancala game.", said)
        self.assertIn("Grandma (will's guest) joined will's Mancala game with a code.", said)
        # the game ends (Will gives up on his page): a code can't be made for it then
        self.assertEqual(self.will.ask("/play/api/%d/resign" % gid, {"after": self.hub.games.game(gid)["seq"]})[0], 200)
        self.assertEqual(kindle.api("/api/v1/games/%d/code" % gid, {}, token), (409, {"error": "over"}))
        # a code that has run its time
        gid2 = kindle.api("/api/v1/games", {"kind": "mancala", "setup": {"rules": 1, "seats": 2}, "turn": self.will_id}, token)[1]["game"]["id"]
        old = kindle.api("/api/v1/games/%d/code" % gid2, {}, token)[1]["code"]
        self.hub.db.run("UPDATE game_codes SET expires = ? WHERE code_hash = ?", (int(time.time()) - 1, self.hub.games.code_hash(old)))
        self.assertEqual(self.join({"code": old})[1]["error"], "bad_code")

    def test_codes_from_a_persons_page(self):
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles", "seats": 3})[1]["id"]
        self.assertTrue(self.will.ask("/play/api/%d" % gid)[1]["can_invite_guest"])
        # (the page's token is needed, as for any change)
        bare = Browser(self.port, self.hub.config.prefix, "wrong")
        bare.cookie = self.will.cookie
        self.assertEqual(bare.ask("/play/api/%d/code" % gid, {})[0], 403)
        status, made = self.will.ask("/play/api/%d/code" % gid, {})
        self.assertEqual((status, made["left"]), (200, 2))
        code = made["code"]
        # two people type it, then a third finds it full
        status, pat = self.join({"code": code, "name": "Pat"})
        status2, jo = self.join({"code": code, "name": "Jo"})
        self.assertEqual((status, status2, pat["game"], jo["game"]), (200, 200, gid, gid))
        self.assertEqual(len(self.hub.games.game(gid)["players"]), 3)
        self.assertEqual(self.join({"code": code, "name": "Sam"})[1]["error"], "full")
        self.assertFalse(self.will.ask("/play/api/%d" % gid)[1]["can_invite_guest"])
        # another game of Will's: a name alone never makes someone his guest Pat; Pat's own browser does
        gid2 = self.will.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        code2 = self.will.ask("/play/api/%d/code" % gid2, {})[1]["code"]
        status, said = self.join({"code": code2, "name": "pat"})
        self.assertEqual((status, said["error"]), (409, "name_taken"))
        self.assertIn("by that name", said["why"])
        status, back = self.join({"code": code2, "known": [pat["token"]]})
        self.assertEqual((status, back["token"], self.hub.games.game(gid2)["players"][1]), (200, pat["token"], self.hub.games.game(gid)["players"][1]))
        # a guest of someone else's isn't Maya's: Pat's browser is asked a name for Maya's game
        gid3 = self.maya.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        code3 = self.maya.ask("/play/api/%d/code" % gid3, {})[1]["code"]
        status, said = self.join({"code": code3, "known": [pat["token"]]})
        self.assertEqual((status, said.get("need_name"), said.get("host")), (200, True, "Maya"))
        # eight guests at most for each person
        for n in range(6):
            self.hub.db.guest_for(self.will_id, "guest %d" % n)
        gid4 = self.will.ask("/play/api/start", {"kind": "bingo"})[1]["id"]
        code4 = self.will.ask("/play/api/%d/code" % gid4, {})[1]["code"]
        self.assertEqual(self.join({"code": code4, "name": "Ninth"})[1]["error"], "too_many_guests")

    def test_wrong_codes_wait(self):
        gid = self.will.ask("/play/api/start", {"kind": "bingo"})[1]["id"]
        code = self.will.ask("/play/api/%d/code" % gid, {})[1]["code"]
        wrong = "%06d" % ((int(code) + 1) % 1000000)
        for _i in range(8):
            self.assertEqual(self.join({"code": wrong}, "203.0.113.5")[0], 404)
        # from there, even the right code waits; from elsewhere it's fine
        self.assertEqual(self.join({"code": code, "name": "Lee"}, "203.0.113.5"), (429, {"error": "too_many_tries", "why": "Too many wrong codes. Wait a few minutes, then try again."}))
        self.assertEqual(self.join({"code": code, "name": "Lee"}, "203.0.113.6")[0], 200)
        # too many from everywhere: everyone waits
        for n in range(32):
            self.join({"code": wrong}, "198.51.100.%d" % (n // 4 + 1))
        self.assertEqual(self.join({"code": code, "name": "Kim"}, "192.0.2.77")[0], 429)


class MancalaRules(unittest.TestCase):
    def test_against_the_kindles_rules(self):
        """Random games, sown here and by gzreader_mancala.lua: the same board after every move."""
        if not shutil.which("luajit"):
            self.skipTest("no luajit")
        rng = random.Random(7)
        script = ["package.path = %s .. '/?.lua;' .. package.path" % json.dumps(PLUGIN),
                  "package.loaded['gettext'] = function(s) return s end",
                  "package.loaded['ffi/util'] = { template = function(s) return s end }",
                  "local M = require('gzreader_mancala')"]
        expected = []
        for _n in range(40):
            g = play.Mancala.new()
            pits = []
            while not g["over"]:
                a, b = play.Mancala.side(g["turn"])
                pit = rng.choice([i for i in range(a, b + 1) if g["pits"][i] > 0])
                play.Mancala.sow(g, pit)
                pits.append(pit)
            expected.append("%s|%d|%s" % (",".join(map(str, g["pits"][1:])), g["turn"], g["winner"]))
            script.append("do local g = M.new(1); for _i, p in ipairs({%s}) do assert(M.sow(g, p)) end; "
                          "print(table.concat(g.pits, ',') .. '|' .. g.turn .. '|' .. tostring(g.winner)) end" % ",".join(map(str, pits)))
        with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
            f.write("\n".join(script))
        try:
            out = subprocess.run(["luajit", f.name], capture_output=True, text=True, timeout=60)
        finally:
            os.unlink(f.name)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.split(), expected)


class Mancala(PlayCase):
    def start(self):
        game = self.will.ask("/play/api/start", {"kind": "mancala"})[1]
        self.maya.ask("/play/api/%d/join" % game["id"], {})
        return game["id"]

    def test_a_whole_game_in_two_browsers(self):
        gid, rng = self.start(), random.Random(3)
        players = {self.will_id: self.will, self.maya_id: self.maya}
        moves = 0
        while True:
            game = self.hub.games.game(gid)
            if game["state"] == "over":
                break
            who = players[game["turn"]]
            state = who.ask("/play/api/%d" % gid)[1]
            self.assertTrue(state["my_turn"])
            other = self.maya if who is self.will else self.will
            self.assertFalse(other.ask("/play/api/%d" % gid)[1]["my_turn"])
            # not your turn; a move on an old board
            self.assertEqual(other.ask("/play/api/%d/move" % gid, {"after": state["seq"], "pit": 1})[1]["error"], "not_your_turn")
            self.assertEqual(who.ask("/play/api/%d/move" % gid, {"after": state["seq"] - 1, "pit": state["moves"][0]})[1]["error"], "stale")
            empty = [i for i in range(1, 7) if i not in state["moves"]]
            if empty:
                self.assertEqual(who.ask("/play/api/%d/move" % gid, {"after": state["seq"], "pit": empty[0]})[1]["error"], "bad_move")
            self.assertEqual(who.ask("/play/api/%d/move" % gid, {"after": state["seq"], "pit": 7})[1]["error"], "bad_move")
            status, after = who.ask("/play/api/%d/move" % gid, {"after": state["seq"], "pit": rng.choice(state["moves"])})
            self.assertEqual(status, 200, after)
            self.assertEqual(after["seq"], state["seq"] + 1)
            moves += 1
            self.assertLess(moves, 300)
        game = self.hub.games.game(gid)
        will, maya = self.will.ask("/play/api/%d" % gid)[1], self.maya.ask("/play/api/%d" % gid)[1]
        self.assertTrue(will["over"] and maya["over"])
        self.assertEqual(sum(will["pits"]), 48)
        self.assertEqual(will["pits"][6], maya["pits"][13])  # (each sees the board from their own side)
        self.assertEqual(game["result"]["stores"], [will["pits"][6], will["pits"][13]])
        if will["winner"] == 0:
            self.assertEqual((maya["winner"], game["result"]["winner"]), (0, 0))
        else:
            self.assertEqual(3 - will["winner"], maya["winner"])
            self.assertEqual(game["result"]["winner"], self.will_id if will["winner"] == 1 else self.maya_id)
        self.assertEqual(self.will.ask("/play/api/%d/move" % gid, {"after": game["seq"], "pit": 1})[1]["error"], "over")
        # the Kindles' own room code plays the same events and sees the same board, for each of them
        for me, view in ((self.will_id, will), (self.maya_id, maya)):
            seen = kindle_sees("mancala", me, game, self.events(gid))
            if seen is None:
                self.skipTest("no luajit")
            seen = seen[0]
            self.assertEqual(seen["broken"], "false")
            self.assertEqual(seen["pits"], ",".join(map(str, view["pits"])))
            self.assertEqual((seen["over"], seen["winner"]), ("true", str(view["winner"])))

    def test_a_kindle_and_a_browser(self):
        """Will on his Kindle (the device API, as gzreader_mancalaroom.lua asks), Maya in her browser."""
        _s, enrolled = self.enrol()
        token = enrolled["token"]
        kindle = Client(self.port, self.hub.config.prefix)
        status, made = kindle.api("/api/v1/games", {"kind": "mancala", "open": True, "setup": {"rules": 1, "seats": 2}, "turn": self.will_id}, token)
        self.assertEqual(status, 200)
        gid = made["game"]["id"]
        # the browser sees the Kindle's room, joins it, and waits for Will
        rooms = self.maya.ask("/play/api/rooms")[1]["rooms"]
        self.assertEqual([r["id"] for r in rooms if r["can_join"]], [gid])
        self.maya.ask("/play/api/%d/join" % gid, {})
        # Will sows from pit 3 (four stones: the last in his store, so he goes again), then pit 1, as the Kindle sends them
        self.assertEqual(kindle.api("/api/v1/games/%d/events" % gid, {"kind": "move", "after": 1, "body": {"pit": 3}, "turn": self.will_id}, token)[0], 200)
        self.assertEqual(kindle.api("/api/v1/games/%d/events" % gid, {"kind": "move", "after": 2, "body": {"pit": 1}, "turn": self.maya_id}, token)[0], 200)
        state = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertTrue(state["my_turn"])
        # (from Maya's side: her pits 8-13 are her 1-6; Will's pits 1-6 are 8-13 turned round)
        self.assertEqual(state["pits"], [4, 4, 4, 4, 4, 4, 0, 0, 5, 1, 6, 6, 5, 1])
        self.assertEqual([l["text"] for l in state["lines"]],
                         ["will sowed 4 stones from pit 4. will goes again.", "will sowed 4 stones from pit 6."])  # (counted from her side, as her Kindle says it)
        status, after = self.maya.ask("/play/api/%d/move" % gid, {"after": state["seq"], "pit": 6})
        self.assertEqual(status, 200)
        sent = self.events(gid)[-1]
        self.assertEqual((sent["kind"], sent["by"], sent["body"]), ("move", self.maya_id, {"pit": 13}))
        self.assertEqual(self.hub.games.game(gid)["turn"], self.will_id)
        # … and the Kindle takes it
        seen = kindle_sees("mancala", self.will_id, self.hub.games.game(gid), self.events(gid))
        if seen is None:
            self.skipTest("no luajit")
        self.assertEqual(seen[0]["broken"], "false")
        self.assertEqual(seen[0]["my_turn"], "true")
        self.assertEqual(seen[1][-1], "P%d sowed 4 stones from pit 1." % self.maya_id)
        # (the page says each move just as the Kindle does)
        mine = [l["text"] for l in self.will.ask("/play/api/%d" % gid)[1]["lines"]]
        self.assertEqual(mine, [l.replace("P%d" % self.maya_id, "Maya") for l in seen[1][1:]])

    def test_giving_up_and_waiting(self):
        gid = self.start()
        state = self.maya.ask("/play/api/%d" % gid)[1]
        # a question that waits: answered at once when there's news already, after `wait` seconds when there's none
        self.assertEqual(self.maya.ask("/play/api/%d?after=%d&wait=1" % (gid, state["seq"]))[1]["seq"], state["seq"])
        self.assertEqual(self.maya.ask("/play/api/%d?after=0&wait=20" % gid)[1]["seq"], state["seq"])
        status, gave = self.maya.ask("/play/api/%d/resign" % gid, {"after": state["seq"]})
        self.assertEqual(status, 200)
        self.assertEqual((gave["over"], gave["winner"], gave["resigned"]), (True, 2, self.maya_id))
        will = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((will["over"], will["winner"]), (True, 1))
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": self.will_id, "resigned": self.maya_id})
        seen = kindle_sees("mancala", self.will_id, self.hub.games.game(gid), self.events(gid))
        if seen:
            self.assertEqual((seen[0]["over"], seen[0]["winner"]), ("true", "1"))


class Hangman(PlayCase):
    def test_choose_guess_and_the_kindle_follows(self):
        game = self.will.ask("/play/api/start", {"kind": "hangman"})[1]
        gid = game["id"]
        self.assertTrue(game["choose"])
        self.assertEqual(game["status"], "Choose the word for the others to guess.")
        # the word: only A to Z, 3 to 24
        for bad, why in (("ab", "word_short"), ("café", "word_letters"), ("x" * 25, "word_long")):
            self.assertEqual(self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": bad})[1]["error"], why)
        status, chosen = self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "  tea  pot "})
        self.assertEqual(status, 200, chosen)
        self.assertEqual((chosen["show"], chosen["word"]), ("___ ___", "TEA POT"))
        self.assertEqual(self.hub.games.keep_of(gid, self.will_id), {"T": [1, 7], "E": [2], "A": [3], "P": [5], "O": [6]})
        self.assertEqual(self.will.ask("/play/api/%d/word" % gid, {"after": chosen["seq"], "word": "other"})[1]["error"], "bad_move")
        # Maya joins: she never sees the word; the chooser's page gives her the first turn, as his Kindle would
        joined = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        self.assertEqual((joined["word"], joined["show"]), (None, "___ ___"))
        self.assertNotIn("TEA", json.dumps(joined))
        before = joined["seq"]
        self.will.ask("/play/api/%d" % gid)
        self.assertEqual(self.hub.games.game(gid)["turn"], self.maya_id)
        # (a guess on the board she saw before the first turn was given: nothing on it changed, so it goes)
        self.assertGreater(self.hub.games.game(gid)["seq"], before)
        status, first = self.maya.ask("/play/api/%d/move" % gid, {"after": before, "letter": "E"})
        self.assertEqual((status, first["show"]), (200, "_E_ ___"))
        state = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual(state["status"], "Your turn: guess a letter.")
        self.assertEqual(self.will.ask("/play/api/%d/move" % gid, {"after": state["seq"], "letter": "T"})[1]["error"], "bad_move")
        for letter in "TZQXJ":  # (E is in; then four wrong)
            seq = self.maya.ask("/play/api/%d" % gid)[1]["seq"]
            status, state = self.maya.ask("/play/api/%d/move" % gid, {"after": seq, "letter": letter})
            self.assertEqual(status, 200, state)
        self.assertEqual((state["show"], state["wrong"], state["misses"]), ("TE_ __T", "ZQXJ", 4))
        self.assertEqual(state["lines"][-1]["text"], "J: not in the word. 2 wrong letters left.")
        self.assertEqual(self.maya.ask("/play/api/%d/move" % gid, {"after": state["seq"], "letter": "T"})[1]["error"], "bad_move")
        # the Kindles see the same, and his knows the word
        for me, view in ((self.maya_id, state), (self.will_id, self.will.ask("/play/api/%d" % gid)[1])):
            seen = kindle_sees("hangman", me, dict(self.hub.games.game(gid), my_keep=self.hub.games.keep_of(gid, me)), self.events(gid))
            if seen is None:
                self.skipTest("no luajit")
            seen = seen[0]
            self.assertEqual((seen["show"], seen["tried"], seen["misses"], seen["broken"]), (view["show"], "ETZQXJ", "4", "false"))
            self.assertEqual(seen["word"], "TEA POT" if me == self.will_id else "nil")
            self.assertEqual(seen["my_turn"], "true" if me == self.maya_id else "false")
        # two more wrong letters: Will wins, and the page tells the hub it's over (as a Kindle does)
        for letter in "KV":
            seq = self.maya.ask("/play/api/%d" % gid)[1]["seq"]
            state = self.maya.ask("/play/api/%d/move" % gid, {"after": seq, "letter": letter})[1]
        game = self.hub.games.game(gid)
        self.assertEqual((game["state"], game["result"]), ("over", {"winner": self.will_id, "misses": 6}))
        self.assertEqual(state["status"], "Six wrong letters. will wins. The word was TEA POT.")
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["status"], "Six wrong letters: nobody guessed your word. You win! The word was TEA POT.")
        seen = kindle_sees("hangman", self.maya_id, dict(game, my_keep=None), self.events(gid))
        if seen:
            self.assertEqual((seen[0]["over"], seen[0]["winner"], seen[0]["word"]), ("true", str(self.will_id), "TEA POT"))

    def test_a_guess_finishes_it(self):
        gid = self.will.ask("/play/api/start", {"kind": "hangman"})[1]["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": 0, "word": "oxo"})
        self.maya.ask("/play/api/%d/join" % gid, {})
        for letter in "OX":
            seq = self.maya.ask("/play/api/%d" % gid)[1]["seq"]  # (the first look: the turn is hers, given by nobody yet)
            state = self.maya.ask("/play/api/%d/move" % gid, {"after": seq, "letter": letter})[1]
        self.assertEqual(state["status"], "You finished the word. You win! The word was OXO.")
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": self.maya_id, "misses": 0})


class Battleship(PlayCase):
    FLEET_A = [{"id": 1, "cells": [1, 2, 3, 4, 5]}, {"id": 2, "cells": [11, 12, 13, 14]}, {"id": 3, "cells": [21, 22, 23]},
               {"id": 4, "cells": [31, 32, 33]}, {"id": 5, "cells": [41, 42]}]
    FLEET_B = [{"id": 1, "cells": [10, 20, 30, 40, 50]}, {"id": 2, "cells": [97, 98, 99, 100]}, {"id": 3, "cells": [55, 65, 75]},
               {"id": 4, "cells": [57, 58, 59]}, {"id": 5, "cells": [81, 91]}]

    def test_fleets_shots_and_the_end(self):
        gid = self.will.ask("/play/api/start", {"kind": "battleship"})[1]["id"]
        bad = [dict(ship) for ship in self.FLEET_A]
        bad[4] = {"id": 5, "cells": [5, 6]}  # (over the carrier)
        self.assertEqual(self.will.ask("/play/api/%d/fleet" % gid, {"after": 0, "fleet": bad})[1]["error"], "bad_move")
        self.assertEqual(self.will.ask("/play/api/%d/fleet" % gid, {"after": 0, "fleet": self.FLEET_A})[0], 200)
        self.maya.ask("/play/api/%d/join" % gid, {})
        seq = self.maya.ask("/play/api/%d" % gid)[1]["seq"]
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["placed"], state["their_ready"], state["my_turn"]), (True, False, False))
        self.assertEqual(state["status"], "Maya is placing their fleet.")
        self.assertEqual(self.will.ask("/play/api/%d/move" % gid, {"after": state["seq"], "at": 50})[1]["error"], "no_keep")
        self.assertEqual(self.maya.ask("/play/api/%d/fleet" % gid, {"after": seq, "fleet": self.FLEET_B})[0], 200)
        # nobody's page has the other's fleet
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["revealed"], None)
        self.assertNotIn("cells", json.dumps(self.hub.games.events(gid, 0, self.will_id)))
        self.assertEqual(sum(1 for x in self.will.ask("/play/api/%d" % gid)[1]["mine"] if x), 17)  # (only his own)
        rng, shots = random.Random(5), {self.will_id: list(range(1, 101)), self.maya_id: list(range(1, 101))}
        for who in shots:
            rng.shuffle(shots[who])
        players = {self.will_id: self.will, self.maya_id: self.maya}
        while self.hub.games.game(gid)["state"] != "over":
            turn = self.hub.games.game(gid)["turn"]
            state = players[turn].ask("/play/api/%d" % gid)[1]
            self.assertTrue(state["my_turn"])
            status, state = players[turn].ask("/play/api/%d/move" % gid, {"after": state["seq"], "at": shots[turn].pop()})
            self.assertEqual(status, 200, state)
        game = self.hub.games.game(gid)
        will, maya = self.will.ask("/play/api/%d" % gid)[1], self.maya.ask("/play/api/%d" % gid)[1]
        winner = game["result"]["winner"]
        self.assertIn(winner, (self.will_id, self.maya_id))
        self.assertEqual((will["winner"], maya["winner"]), (1, 2) if winner == self.will_id else (2, 1))
        self.assertEqual(will["out"], maya["back"])
        self.assertEqual(sum(1 for x in will["revealed"] if x), 17)  # (both fleets shown once it's over)
        self.assertIn("whole fleet", will["status"])
        for me, view in ((self.will_id, will), (self.maya_id, maya)):
            seen = kindle_sees("battleship", me, dict(game, my_keep=self.hub.games.keep_of(gid, me)), self.events(gid))
            if seen is None:
                self.skipTest("no luajit")
            seen = seen[0]
            self.assertEqual((seen["out"], seen["back"], seen["broken"]), (view["out"], view["back"], "false"))
            self.assertEqual((seen["over"], seen["winner"]), ("true", str(view["winner"])))


class FiveLettersWithTwo(PlayCase):
    """Five Letters, head to head (the owner, 2026-12-21): each chooses a word for the other, the hub keeps both and
    marks every guess; fewer guesses wins. The Kindle's room code follows every game played here."""

    def kindle(self, gid, me):
        game = dict(self.hub.games.game(gid), my_keep=self.hub.games.keep_of(gid, me))
        seen = kindle_sees("wordguess", me, game, self.events(gid), names={self.will_id: "will", self.maya_id: "Maya"})
        if seen is None:
            self.skipTest("no luajit")
        return seen[0]

    def same(self, gid):
        """The Kindle's room shows each player what the page shows them."""
        for who, me in ((self.will, self.will_id), (self.maya, self.maya_id)):
            if me not in self.hub.games.game(gid)["players"]:
                continue  # (a Kindle opens only a game its person is in)
            view, seen = who.ask("/play/api/%d" % gid)[1], self.kindle(gid, me)
            self.assertEqual(seen["rows"], ",".join("%s:%s" % (r["word"], r["marks"]) for r in view["rows"]))
            self.assertEqual(seen["their_rows"], ",".join("%s:%s" % (r["word"], r["marks"]) for r in view["their_rows"]))
            self.assertEqual((seen["done"], seen["over"]), (str(view["done"]).replace("None", "nil"), str(view["over"]).lower()))
            self.assertEqual(seen["typing"], "choose" if view["choose"] else "guess" if view["can_guess"] else "nil")
            self.assertEqual((seen["my_word"], seen["their_word"]), (view["my_word"] or "nil", view["their_word"] or "nil"))
            self.assertEqual(seen["may_resign"], str(view["may_resign"]).lower())
            # (the page's line says anyone can join; the Kindle's says only that it waits)
            self.assertEqual(seen["status"], view["status"].replace(" " + play.ANYONE, ""))
        glance = self.hub.games.game(gid)["glance"] or {}
        self.assertEqual(self.kindle(gid, self.will_id)["wait"], ",".join(map(str, glance.get("wait", []))))

    def start(self, mine="crane", theirs="robot"):
        game = self.will.ask("/play/api/start", {"kind": "wordguess"})[1]
        gid = game["id"]
        self.will.ask("/play/api/%d/word" % gid, {"after": game["seq"], "word": mine})
        joined = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        self.maya.ask("/play/api/%d/word" % gid, {"after": joined["seq"], "word": theirs})
        return gid

    def guess(self, who, gid, word):
        seq = who.ask("/play/api/%d" % gid)[1]["seq"]
        return who.ask("/play/api/%d/guess" % gid, {"after": seq, "word": word})

    def test_words_guesses_and_who_wins(self):
        game = self.will.ask("/play/api/start", {"kind": "wordguess"})[1]
        gid = game["id"]
        self.assertEqual(self.hub.games.game(gid)["setup"], {"rules": 1, "seats": 2, "tries": 6})
        self.assertEqual((game["choose"], game["can_guess"], game["status"]), (True, False, "Choose a five-letter word for whoever joins to guess."))
        # a word to hide: five letters, a word the other can guess (without the full list: one of GZreader's own)
        listed = play.game_words(self.hub) is not None  # (the full word list, when this hub has it)
        for bad, why in (("cran", "five_short"), ("cr4ne", "five_short"), ("zzzzz", "five_word" if listed else "five_list")):
            self.assertEqual(self.will.ask("/play/api/%d/word" % gid, {"after": game["seq"], "word": bad})[1]["error"], why)
        self.assertEqual((play.WordDuel.clean("zzzzz", None, secret=True), play.WordDuel.clean("zzzzz", None), play.WordDuel.clean("zzzzz", {"zebra"})),
                         ((None, "list"), ("ZZZZZ", None), (None, "word")))
        self.assertEqual((play.WordDuel.clean("zebus", {"zebus"}, secret=True), play.WordDuel.clean("crane", set(), secret=True)), (("ZEBUS", None), ("CRANE", None)))
        self.assertEqual(self.will.ask("/play/api/%d/guess" % gid, {"after": game["seq"], "word": "crane"})[1]["error"], "five_first")
        status, mine = self.will.ask("/play/api/%d/word" % gid, {"after": game["seq"], "word": " Crane "})
        self.assertEqual((status, mine["my_word"], mine["choose"], mine["can_guess"]), (200, "CRANE", False, False))
        self.assertEqual(mine["status"], "Waiting for someone to join. " + play.ANYONE)
        self.assertEqual(self.hub.games.keep_of(gid, self.will_id), {"w": {"match": "CRANE"}})
        self.assertEqual(self.will.ask("/play/api/%d/word" % gid, {"after": mine["seq"], "word": "other"})[1]["error"], "bad_move")
        self.same(gid)
        # Maya joins: she never sees his word; she chooses hers; the hub's lists say who the game waits on
        joined = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        self.assertEqual((joined["choose"], joined["status"], joined["their_word"]), (True, "Choose a five-letter word for will to guess.", None))
        self.assertNotIn("CRANE", json.dumps(joined))
        self.assertEqual(self.hub.games.game(gid)["glance"]["wait"], [self.maya_id])
        self.assertEqual((self.hub.games.summary(self.maya_id)["your_turn"], self.hub.games.summary(self.will_id)["your_turn"]), (1, 0))
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["status"], "Maya is choosing a word for you.")
        self.assertEqual(self.will.ask("/play/api/%d/guess" % gid, {"after": joined["seq"], "word": "robot"})[1]["error"], "five_wait")
        status, hers = self.maya.ask("/play/api/%d/word" % gid, {"after": joined["seq"], "word": "robot"})
        self.assertEqual((status, hers["can_guess"], hers["status"]), (200, True, "Guess will's word: 6 guesses left."))
        self.assertEqual(sorted(self.hub.games.game(gid)["glance"]["wait"]), sorted([self.will_id, self.maya_id]))
        self.same(gid)
        # guesses, each marked by the hub; the other sees them (they're at their own word), never the hidden one
        status, state = self.guess(self.will, gid, "booth")
        self.assertEqual((status, state["rows"], state["letters"]), (200, [{"word": "BOOTH", "marks": "ygyy."}], {"B": "y", "O": "g", "T": "y", "H": "."}))
        self.assertEqual(state["status"], "Guess Maya's word: 5 guesses left.")
        seen = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((seen["their_rows"], seen["lines"][-1]["text"]), ([{"word": "BOOTH", "marks": "ygyy."}], "will guessed BOOTH: 1 in place, 3 elsewhere."))
        self.assertEqual(self.guess(self.will, gid, "boot")[1]["error"], "five_short")
        # a guess sent on a board that hasn't seen the other's guess still goes (nothing of yours changed)
        stale = self.maya.ask("/play/api/%d" % gid)[1]["seq"]
        self.guess(self.will, gid, "about")
        status, state = self.maya.ask("/play/api/%d/guess" % gid, {"after": stale, "word": "react"})
        self.assertEqual((status, state["rows"]), (200, [{"word": "REACT", "marks": "yygy."}]))
        self.same(gid)
        # Will gets it on his third; he waits for Maya, who still guesses
        status, state = self.guess(self.will, gid, "robot")
        self.assertEqual((status, state["done"], state["can_guess"], state["over"]), (200, "won", False, False))
        self.assertEqual(state["status"], "You got it in 3 guesses. Maya is still guessing your word.")
        self.assertEqual(self.guess(self.will, gid, "other")[1]["error"], "bad_move")
        self.assertEqual(self.hub.games.game(gid)["glance"]["wait"], [self.maya_id])
        self.assertEqual((self.hub.games.summary(self.maya_id)["your_turn"], self.hub.games.summary(self.will_id)["your_turn"]), (1, 0))
        for word in ("about", "above", "actor", "adult"):
            status, state = self.guess(self.maya, gid, word)
            self.assertEqual((status, state["over"]), (200, False), state)
        self.same(gid)
        # her sixth is wrong too: both have finished, the hub is told, and the words are shown
        status, state = self.guess(self.maya, gid, "after")
        self.assertEqual((status, state["over"], state["done"], state["winner"]), (200, True, "lost", self.will_id))
        game = self.hub.games.game(gid)
        self.assertEqual((game["state"], game["result"]), ("over", {"winner": self.will_id, "tries": [3, 0]}))
        self.assertEqual(state["status"], "will wins. You: didn't get it. will: 3 guesses. will's word was CRANE.")
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["status"], "You win! You: 3 guesses. Maya: didn't get it. Maya's word was ROBOT.")
        self.assertEqual((game["glance"]["winner"], game["glance"]["wait"], self.hub.games.summary(self.maya_id)["your_turn"]), (self.will_id, [], 0))
        self.assertEqual(self.guess(self.maya, gid, "crane")[1]["error"], "over")
        self.same(gid)
        # the hub's own pages say each guess, and the game board's card has it under Five Letters
        text = self.will.get("/games/%d" % gid)[1].replace("&#x27;", "'")
        self.assertTrue("will guessed ROBOT: that's it." in text, "the game's page says the guess that got it")
        self.assertTrue(" chose a word." in text, "the game's page says a word was chosen")

    def test_a_draw_fewer_guesses_and_giving_up(self):
        # both in two: a draw
        gid = self.start()
        for who, words in ((self.will, ("about", "robot")), (self.maya, ("about", "crane"))):
            for word in words:
                status, state = self.guess(who, gid, word)
                self.assertEqual(status, 200, state)
        self.assertEqual((state["over"], state["winner"], state["status"]), (True, 0, "A draw. You: 2 guesses. will: 2 guesses. will's word was CRANE."))
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": 0, "tries": [2, 2]})
        self.same(gid)
        # Maya in one, Will in two: Maya wins (having finished, she has nothing to give up while he guesses on)
        gid = self.start()
        status, state = self.guess(self.maya, gid, "crane")
        self.assertEqual((state["may_resign"], self.will.ask("/play/api/%d" % gid)[1]["may_resign"]), (False, True))
        self.assertEqual(self.maya.ask("/play/api/%d/resign" % gid, {"after": state["seq"]})[0], 400)
        self.same(gid)
        self.guess(self.will, gid, "about")
        status, state = self.guess(self.will, gid, "robot")
        self.assertEqual((state["winner"], state["status"]), (self.maya_id, "Maya wins. You: 2 guesses. Maya: 1 guess. Maya's word was ROBOT."))
        self.same(gid)
        # giving up: the other wins, and the words are shown
        gid = self.start()
        self.guess(self.will, gid, "about")
        seq = self.will.ask("/play/api/%d" % gid)[1]["seq"]
        status, state = self.will.ask("/play/api/%d/resign" % gid, {"after": seq})
        self.assertEqual((status, state["over"], state["status"]), (200, True, "You gave up. Maya's word was ROBOT."))
        self.assertEqual(self.hub.games.game(gid)["result"], {"winner": self.maya_id, "resigned": self.will_id})
        self.assertEqual(self.maya.ask("/play/api/%d" % gid)[1]["status"], "will gave up. will's word was CRANE.")
        self.same(gid)

    def test_the_card_has_both(self):
        """Five Letters' card on the page's game board: the game on your own, and with people too."""
        card = next(c for c in self.will.ask("/play/api/board")[1]["games"] if c["kind"] == "wordguess")
        self.assertEqual((card.get("solo"), card.get("with_people"), card["rooms"], card["href"]), (True, True, [], "/play/solo/wordguess"))
        gid = self.start()
        mine = next(c for c in self.will.ask("/play/api/board")[1]["games"] if c["kind"] == "wordguess")
        self.assertEqual([(r["id"], r["who"], r["my_turn"], r["no_turns"]) for r in mine["rooms"]], [(gid, "Maya", True, True)])
        self.assertEqual(mine["badge"], "Your turn")
        board = self.will.ask("/play/api/board")[1]
        self.assertEqual(board["friends"]["waiting"], 1)
        # (a game with turns says so: the lists say Their turn for it, Going for one without)
        mancala = self.will.ask("/play/api/start", {"kind": "mancala"})[1]["id"]
        self.maya.ask("/play/api/%d/join" % mancala, {})
        rooms = next(c for c in self.maya.ask("/play/api/board")[1]["games"] if c["kind"] == "mancala")["rooms"]
        self.assertEqual([(r["id"], r["my_turn"], r["no_turns"]) for r in rooms], [(mancala, False, False)])
        # played with people it's among the games offered again to two
        self.guess(self.will, gid, "robot")
        self.guess(self.maya, gid, "crane")
        again = self.will.ask("/play/api/%d" % gid)[1]["again"]
        self.assertEqual(again["kinds"][0], {"kind": "wordguess", "title": "Five Letters"})
        # an older hub (it can't mark guesses) never gets a word: the page says no
        game = self.hub.games.game(self.start())
        self.assertEqual(play.WordDuel.act("guess", dict(game, matches=None), self.events(game["id"]), self.will_id, {"word": "about"})[1], "bad_move")


class Bingo(PlayCase):
    def test_start_anyway(self):
        """Whoever made the room starts the calling without waiting (the owner, 2026-12-21: "Yes start anyway for
        bingo"): offered once they're ready, with two or more in the room and someone still to press Ready or answer."""
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "password": "sam's long password", "password2": "sam's long password"})
        sam = Client(self.port, self.hub.config.prefix)
        sam.post("/login", {"username": "sam", "password": "sam's long password"})
        sam = self.browser(sam)
        sam_id = self.hub.db.user_by_name("sam")["id"]
        gid = self.will.ask("/play/api/start", {"kind": "bingo", "invite": [self.maya_id, sam_id]})[1]["id"]
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["can_ready"], state["can_start"]), (True, False))  # (alone, and not ready himself)
        state = self.will.ask("/play/api/%d/ready" % gid, {"after": state["seq"]})[1]
        self.assertEqual((state["can_start"], self.will.ask("/play/api/%d/start" % gid, {})[1]["error"]), (False, "too_few"))
        # Maya comes in, not ready; Sam hasn't answered: Will is offered Start anyway, and nobody else is
        theirs = self.maya.ask("/play/api/%d/join" % gid, {})[1]
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["can_start"], theirs["can_start"], [p["name"] for p in state["waiting"]], state["waiting"][1].get("asked")),
                         (True, False, ["Maya", "sam"], True))
        status, why = self.maya.ask("/play/api/%d/start" % gid, {})
        self.assertEqual((status, why["error"]), (409, "not_maker"))
        status, state = self.will.ask("/play/api/%d/start" % gid, {})
        self.assertEqual((status, len(state["calls"]), state["readying"], state["can_start"], state["lines"][-1]["text"]), (200, 1, False, False, "You started the calling."))
        theirs = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((len(theirs["calls"]), theirs["lines"][-1]["text"], theirs["status"][:14], theirs["readying"]), (1, "will started the calling.", "Ball 1 of 75: ", False))
        self.assertEqual(self.will.ask("/play/api/%d/start" % gid, {})[1]["error"], "started")
        # Sam, asked before it began, can still come in and play
        late = sam.ask("/play/api/%d/join" % gid, {})
        self.assertEqual((late[0], len(late[1]["calls"]), late[1]["card"][12]), (200, 1, 0))
        # with everyone ready and nobody asked there's nothing to start anyway: the hub has begun it by itself
        gid = self.will.ask("/play/api/start", {"kind": "bingo", "invite": [self.maya_id]})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        state = self.will.ask("/play/api/%d/ready" % gid, {"after": self.will.ask("/play/api/%d" % gid)[1]["seq"]})[1]
        self.assertEqual(state["can_start"], True)   # (Maya isn't ready yet)
        self.maya.ask("/play/api/%d/ready" % gid, {"after": self.maya.ask("/play/api/%d" % gid)[1]["seq"]})
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["can_start"], len(state["calls"])), (False, 1))

    def test_cards_balls_and_a_claim(self):
        game = self.will.ask("/play/api/start", {"kind": "bingo"})[1]
        gid = game["id"]
        self.assertEqual(self.hub.games.game(gid)["setup"], {"rules": 1, "deck": {"size": 75}, "draw": "any", "every": 8, "ready": True})
        self.assertEqual(game["status"], "Waiting for others to join…")
        self.maya.ask("/play/api/%d/join" % gid, {})
        state = self.maya.ask("/play/api/%d" % gid)[1]
        # Ready in place of Start calling (the owner, 2026-12-21): Maya first, then Will; the hub calls once both are
        self.assertEqual((state["can_call"], state["can_ready"], state["readying"]), (False, True, True))
        self.assertEqual(state["status"], "Press Ready when you're set. Calling starts when everyone is: a ball every 8 seconds.")
        self.assertEqual((state["ready"], [p["name"] for p in state["waiting"]]), ([], ["will", "Maya"]))
        status, state = self.maya.ask("/play/api/%d/ready" % gid, {"after": state["seq"]})
        self.assertEqual((status, state["calls"], state["can_ready"]), (200, [], False))
        self.assertEqual(state["status"], "You're ready. Calling starts when everyone is: a ball every 8 seconds.")
        self.assertEqual(([p["name"] for p in state["ready"]], [p["name"] for p in state["waiting"]]), (["Maya"], ["will"]))
        again = self.maya.ask("/play/api/%d/ready" % gid, {"after": state["seq"]})
        self.assertEqual((again[0], again[1]["seq"]), (200, state["seq"]))  # (a second Ready: nothing more on the list)
        # (a page from before Ready: its Start calling is a Ready too; still no ball)
        self.assertEqual(self.maya.ask("/play/api/%d/call" % gid, {"after": state["seq"]})[1]["calls"], [])
        status, state = self.will.ask("/play/api/%d/ready" % gid, {"after": state["seq"]})
        self.assertEqual((status, len(state["calls"]), state["can_call"], state["readying"], state["can_ready"]), (200, 1, False, False, False))
        card = self.will.ask("/play/api/%d" % gid)[1]["card"]
        self.assertEqual(card[12], 0)
        # the hub calls on (as if the seconds went by) until Will's top row is all called
        row = [n for n in card[:5]]
        while not all(n in self.hub_calls(gid) for n in row):
            self.hub.games.auto(gid, now=time.time() + 9)
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertTrue(state["status"].startswith("Ball %d of 75: " % len(state["calls"])))
        # a line that isn't called yet isn't a claim; the top row is
        uncalled = next((k for k, line in enumerate(play.Bingo.LINES, 1) if any(card[sq - 1] and card[sq - 1] not in state["calls"] for sq in line)), None)
        if uncalled:
            self.assertEqual(self.will.ask("/play/api/%d/claim" % gid, {"after": state["seq"], "line": uncalled})[1]["error"], "not_a_line")
        status, state = self.will.ask("/play/api/%d/claim" % gid, {"after": state["seq"], "line": 1})
        self.assertEqual(status, 200, state)
        game = self.hub.games.game(gid)
        self.assertEqual((game["state"], game["result"]), ("over", {"winner": self.will_id, "calls": len(state["calls"])}))
        self.assertEqual(state["status"], "BINGO! You won in %d calls." % len(state["calls"]))
        self.assertEqual(self.maya.ask("/play/api/%d" % gid)[1]["status"], "will won, in %d calls." % len(state["calls"]))
        for me in (self.will_id, self.maya_id):
            seen = kindle_sees("bingo", me, game, self.events(gid))
            if seen is None:
                self.skipTest("no luajit")
            mine = self.will.ask("/play/api/%d" % gid)[1]["card"] if me == self.will_id else self.maya.ask("/play/api/%d" % gid)[1]["card"]
            self.assertEqual(seen[0]["card"], ",".join(map(str, mine)))  # (the same card on the Kindle as on the page)
            self.assertEqual((seen[0]["winner"], seen[0]["won_at"]), (str(self.will_id), str(len(state["calls"]))))
            self.assertEqual(seen[0]["ready"], ",".join(map(str, sorted((self.will_id, self.maya_id)))))  # (who pressed Ready on the page)

    def test_the_call_time(self):
        """Whoever made the room sets how often a ball comes (the owner, 2026-12-21: "the host of the game can set the
        call time"), before it starts and while it's on; a Ready on a page that hasn't seen the change still counts."""
        gid = self.will.ask("/play/api/start", {"kind": "bingo"})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        theirs = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((self.will.ask("/play/api/%d" % gid)[1]["every_choices"], theirs["every_choices"]), ([5, 8, 10, 15, 20, 30, 45, 60], []))
        status, said = self.maya.ask("/play/api/%d/every" % gid, {"every": 10})
        self.assertEqual((status, said["why"]), (409, "Only whoever made the game can change that."))
        self.assertEqual(self.will.ask("/play/api/%d/every" % gid, {"every": 7}), (400, {"error": "bad_every", "why": "A ball every 5 to 60 seconds: choose one of those."}))
        status, state = self.will.ask("/play/api/%d/every" % gid, {"every": 15})
        self.assertEqual((status, state["every"], self.hub.games.game(gid)["setup"]["every"]), (200, 15, 15))
        self.assertEqual(state["status"], "Press Ready when you're set. Calling starts when everyone is: a ball every 15 seconds.")
        # Maya's page hadn't seen it: her Ready still counts
        self.assertEqual(self.maya.ask("/play/api/%d/ready" % gid, {"after": theirs["seq"]})[0], 200)
        self.will.ask("/play/api/%d/ready" % gid, {"after": self.will.ask("/play/api/%d" % gid)[1]["seq"]})
        self.assertEqual(len(self.hub_calls(gid)), 1)
        # while it's on
        self.assertEqual(self.will.ask("/play/api/%d/every" % gid, {"every": 5})[1]["every"], 5)
        first = self.hub.games.last_draw(gid)
        self.assertAlmostEqual(self.hub.games.auto(gid, now=first + 1), 4, delta=0.01)
        # over: no call time to change
        self.hub.games.add_event(gid, self.will_id, None, "end", {}, over={"winner": self.will_id})
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["every_choices"], [])
        self.assertEqual(self.will.ask("/play/api/%d/every" % gid, {"every": 8})[1]["error"], "over")

    def hub_calls(self, gid):
        return [n for e in self.hub.games.events(gid, 0) if e["kind"] == "draw" for n in e["body"].get("items", [])]


class Mosaic(PlayCase):
    def test_whole_games_and_the_kindle_follows(self):
        rng = random.Random(11)
        for _n in range(3):
            game = self.will.ask("/play/api/start", {"kind": "mosaic"})[1]
            gid = game["id"]
            self.assertEqual(len(game["trays"]), 5)
            self.maya.ask("/play/api/%d/join" % gid, {})
            players = {self.will_id: self.will, self.maya_id: self.maya}
            moves = 0
            while self.hub.games.game(gid)["state"] != "over":
                turn = self.hub.games.game(gid)["turn"]
                state = players[turn].ask("/play/api/%d" % gid)[1]
                self.assertTrue(state["my_turn"], state["status"])
                options = [(src, kind, row) for src in range(6) for kind in range(1, 6)
                           if (state["middle"][kind - 1] if src == 0 else state["trays"][src - 1].count(kind)) > 0 for row in range(6)]
                rng.shuffle(options)
                for src, kind, row in options:
                    status, after = players[turn].ask("/play/api/%d/move" % gid, {"after": state["seq"], "from": src, "kind": kind, "row": row})
                    if status == 200:
                        break
                    self.assertEqual(after["error"], "bad_move")
                moves += 1
                self.assertLess(moves, 400)
            game = self.hub.games.game(gid)
            will, maya = self.will.ask("/play/api/%d" % gid)[1], self.maya.ask("/play/api/%d" % gid)[1]
            self.assertEqual([p["score"] for p in will["boards"]], [p["score"] for p in reversed(maya["boards"])])
            self.assertEqual(game["result"]["scores"], [p["score"] for p in will["boards"]])
            for me, view in ((self.will_id, will), (self.maya_id, maya)):
                seen = kindle_sees("mosaic", me, game, self.events(gid))
                if seen is None:
                    self.skipTest("no luajit")
                seen = seen[0]
                self.assertEqual(seen["broken"], "false")
                self.assertEqual(seen["scores"], "%d,%d" % (view["boards"][0]["score"], view["boards"][1]["score"]))
                self.assertEqual(seen["walls"], "%s,%s" % (view["boards"][0]["wall"], view["boards"][1]["wall"]))
                self.assertEqual((seen["round"], seen["over"], seen["winner"]), (str(view["round"]), "true", str(view["winner"])))

    def test_the_same_trays_as_the_kindle(self):
        """The trays dealt from the hub's seed: the Kindle's Mosaic.new deals the same ones."""
        if not shutil.which("luajit"):
            self.skipTest("no luajit")
        out = subprocess.run(["luajit", "-e", "package.path = %s .. '/?.lua;' .. package.path; local M = require('gzreader_mosaic'); "
                              "local g = M.new('hub:123456', 1); local t = {}; for i = 1, 5 do t[i] = table.concat(g.trays[i], '') end; "
                              "print(table.concat(t, ','))" % json.dumps(PLUGIN)], capture_output=True, text=True, timeout=60)
        g = play.Mosaic.new("hub:123456")
        self.assertEqual(out.stdout.strip(), ",".join("".join(map(str, t)) for t in g["trays"]), out.stderr)


WORDS = sorted(["at", "cat", "cats", "dog", "dogs", "tea", "eat", "ate", "act", "rat", "tar", "art", "to", "do", "go", "so", "ta"])


class WordTiles(PlayCase):
    def setUp(self):
        super().setUp()
        self.hub.play_words = {"words": frozenset(WORDS), "src": None}
        self.words = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False)
        self.words.write("\n".join(WORDS) + "\n")
        self.words.close()

    def tearDown(self):
        os.unlink(self.words.name)
        super().tearDown()

    def deal(self, gid, order):
        """The bag in a known order (the hub shakes it): the first seven drawn are the first seven here."""
        rest = [l for l in play.WordTiles.setup()["deck"]["items"]]
        for l in order:
            rest.remove(l)
        self.hub.db.run("UPDATE game_secrets SET deck = ? WHERE game_id = ?", (json.dumps(list(order) + rest), gid))

    def test_a_game_to_the_end(self):
        status, game = self.will.ask("/play/api/start", {"kind": "wordtiles", "seats": 2})
        gid = game["id"]
        self.assertEqual(self.hub.games.game(gid)["setup"]["seats"], 2)
        # (the first seven are drawn when the page first looks, as a Kindle draws them when it opens the room)
        self.assertEqual(self.hub.games.game(gid)["seq"], 0)
        self.deal(gid, "CATSDOGTEAROSA")
        self.assertEqual(self.will.ask("/play/api/%d" % gid)[1]["rack"], "CATSDOG")
        self.maya.ask("/play/api/%d/join" % gid, {})
        state = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["rack"], state["my_turn"], state["left"]), ("TEAROSA", False, 86))
        state = self.will.ask("/play/api/%d" % gid)[1]
        self.assertTrue(state["my_turn"])
        # not a word, not on the star, not on the rack
        self.assertEqual(self.will.ask("/play/api/%d/play" % gid, {"after": state["seq"], "tiles": [{"i": 113, "l": "D"}, {"i": 114, "l": "C"}]})[1]["why"], "DC isn't in the word list.")
        self.assertEqual(self.will.ask("/play/api/%d/play" % gid, {"after": state["seq"], "tiles": [{"i": 1, "l": "A"}, {"i": 2, "l": "T"}]})[1]["error"], "tiles_start")
        self.assertEqual(self.will.ask("/play/api/%d/play" % gid, {"after": state["seq"], "tiles": [{"i": 113, "l": "Z"}, {"i": 114, "l": "A"}]})[1]["error"], "not_a_word")
        status, state = self.will.ask("/play/api/%d/play" % gid, {"after": state["seq"], "tiles": [{"i": 113, "l": "C"}, {"i": 114, "l": "A"}, {"i": 115, "l": "T"}]})
        self.assertEqual(status, 200, state)
        self.assertEqual(state["board"][112:115], "CAT")
        self.assertEqual(len(state["rack"]), 7)
        self.assertEqual(state["lines"][-1]["text"], "You played CAT for 6.")
        # Maya plays TEA down from the T
        state = self.maya.ask("/play/api/%d" % gid)[1]
        status, state = self.maya.ask("/play/api/%d/play" % gid, {"after": state["seq"], "tiles": [{"i": 130, "l": "E"}, {"i": 145, "l": "A"}]})
        self.assertEqual(status, 200, state)
        self.assertEqual(state["lines"][-1]["text"], "You played TEA for 5.")  # (the A on a letter square)
        # four passes: nobody scored twice running, so the game is over and counted
        for who in (self.will, self.maya, self.will, self.maya):
            seq = who.ask("/play/api/%d" % gid)[1]["seq"]
            self.assertEqual(who.ask("/play/api/%d/pass" % gid, {"after": seq})[0], 200)
        game = self.hub.games.game(gid)
        self.assertEqual(game["state"], "over")
        will = self.will.ask("/play/api/%d" % gid)[1]
        self.assertTrue(will["status"].startswith("The game is over: You "), will["status"])
        for me in (self.will_id, self.maya_id):
            seen = kindle_sees("wordtiles", me, game, self.hub.games.events(gid, 0, me), self.words.name)
            if seen is None:
                self.skipTest("no luajit")
            view = self.will.ask("/play/api/%d" % gid)[1] if me == self.will_id else self.maya.ask("/play/api/%d" % gid)[1]
            seen = seen[0]
            self.assertEqual((seen["broken"], seen["board"]), ("false", view["board"]))
            self.assertEqual(seen["final"], ",".join(str(s["score"]) for s in view["scores"]))
            self.assertEqual(seen["rack"], view["rack"])

    def test_swap_and_the_word_list(self):
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles"})[1]["id"]
        self.maya.ask("/play/api/%d/join" % gid, {})
        state = self.will.ask("/play/api/%d" % gid)[1]
        rack = state["rack"]
        status, state = self.will.ask("/play/api/%d/swap" % gid, {"after": state["seq"], "letters": list(rack[:3])})
        self.assertEqual(status, 200, state)
        self.assertEqual((len(state["rack"]), state["lines"][-1]["text"]), (7, "You swapped 3 tiles."))
        self.assertNotIn('"spent"', json.dumps(self.hub.games.events(gid, 0, self.maya_id)))  # (a swap's tiles are secret)
        # without the word list, a play can't be checked
        self.hub.play_words = {"words": None, "src": None}
        state = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertEqual(self.maya.ask("/play/api/%d/play" % gid, {"after": state["seq"], "tiles": [{"i": 113, "l": "A"}, {"i": 114, "l": "T"}]})[1]["error"], "tiles_nolist")


def puzzles_side(cases):
    """The Kindle's own puzzle code (puzzles_side.lua, luajit) on these cases: its answers. None without luajit."""
    if not shutil.which("luajit"):
        return None
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(cases, f)
        name = f.name
    try:
        out = subprocess.run(["luajit", os.path.join(HERE, "puzzles_side.lua"), PLUGIN, os.path.join(HERE, "..", "..", "tools", "gzreader", "tests", "lib"), name],
                             capture_output=True, text=True, timeout=120)
    finally:
        os.unlink(name)
    if out.returncode != 0:
        raise AssertionError("puzzles_side.lua: " + out.stderr[-800:])
    return json.loads(out.stdout)


def real_lists():
    """GZreader's own game words, as the hub keeps its download of them (docs/games: what GZreader's site serves)."""
    with open(os.path.join(HERE, "..", "..", "docs", "games", play.WORDS_FILE), "rb") as f:
        return play.words_of(f.read())


class WordTilesSkippedTurns(PlayCase):
    """A late turn skipped in Word Tiles with three or four (a Kindle's More → Skip their turn): it passes to the next
    player still in the game. The hub took the next seat, whoever sat there: with someone who'd given up or left in
    it, the hub waited on them while every Kindle said it was the next player's turn, and refused that player's move."""

    def setUp(self):
        super().setUp()
        self.hub.play_words = {"words": frozenset(WORDS), "src": None}
        self.words = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False)
        self.words.write("\n".join(WORDS) + "\n")
        self.words.close()
        self.addCleanup(os.unlink, self.words.name)
        self.people = [(self.will, self.will_id), (self.maya, self.maya_id)]
        for name in ("sam", "zoe"):
            self.web.post("/people/add", {"csrf": self.web.csrf(), "username": name, "password": name + "'s long password", "password2": name + "'s long password"})
            client = Client(self.port, self.hub.config.prefix)
            client.post("/login", {"username": name, "password": name + "'s long password"})
            self.people.append((self.browser(client), self.hub.db.user_by_name(name)["id"]))

    def table(self, n):
        """Word Tiles for `n`, a turn within a day, everyone in and looking (their tiles drawn), the first turn late."""
        gid = self.will.ask("/play/api/start", {"kind": "wordtiles", "invite": [uid for _w, uid in self.people[1:n]], "pace": 1})[1]["id"]
        for who, _uid in self.people[1:n]:
            self.assertEqual(who.ask("/play/api/%d/join" % gid, {})[0], 200)
        for who, _uid in self.people[:n]:
            who.ask("/play/api/%d" % gid)
        return gid

    def late(self, gid):
        self.hub.db.run("UPDATE games SET updated_at = updated_at - 3 * 86400 WHERE id = ?", (gid,))
        self.assertTrue(self.hub.games.game(gid)["late"])

    def kindle(self, who):
        token = self.enrol(code=self.new_code(who))[1]["token"]
        client = Client(self.port, self.hub.config.prefix)
        return lambda path, data: client.api(path, data, token)

    def sees(self, gid, me):
        seen = kindle_sees("wordtiles", me, self.hub.games.game(gid), self.hub.games.events(gid, 0, me), self.words.name)
        if seen is None:
            self.skipTest("no luajit")
        return seen[0]

    def test_past_someone_who_gave_up(self):
        (will, will_id), (maya, maya_id), (sam, sam_id) = self.people[:3]
        gid = self.table(3)
        # Maya, next after Will, gives up; Will's turn runs late; Sam's Kindle skips it
        self.assertEqual(maya.ask("/play/api/%d/resign" % gid, {"after": self.hub.games.game(gid)["seq"]})[0], 200)
        self.assertEqual(self.hub.games.game(gid)["turn"], will_id)
        self.late(gid)
        status, skipped = self.kindle(sam)("/api/v1/games/%d/skip" % gid, {"skip": True})
        self.assertEqual((status, skipped["game"]["turn"]), (200, sam_id))
        event = self.events(gid)[-1]
        self.assertEqual((event["kind"], event["by"], event["body"]), ("skip", sam_id, {"who": will_id}))
        # the page, the hub and the Kindles' own rooms agree whose turn it is, and the hub takes Sam's move
        state = sam.ask("/play/api/%d" % gid)[1]
        self.assertEqual((state["my_turn"], state["lines"][-1]["text"]), (True, "will's turn took too long: it was skipped."))
        for me in (will_id, sam_id):
            self.assertEqual((self.sees(gid, me)["my_turn"], self.sees(gid, me)["broken"]), ("true" if me == sam_id else "false", "false"))
        self.assertEqual(sam.ask("/play/api/%d/pass" % gid, {"after": state["seq"]})[0], 200)
        self.assertEqual(self.hub.games.game(gid)["turn"], will_id)

    def test_past_two_in_a_row_and_with_nobody_out(self):
        (will, will_id), (maya, maya_id), (sam, sam_id), (zoe, zoe_id) = self.people
        # four at it; the two after Will both give up: his skipped turn is Zoë's
        gid = self.table(4)
        for who in (maya, sam):
            self.assertEqual(who.ask("/play/api/%d/resign" % gid, {"after": self.hub.games.game(gid)["seq"]})[0], 200)
        self.late(gid)
        self.assertEqual(self.kindle(zoe)("/api/v1/games/%d/skip" % gid, {"skip": True})[1]["game"]["turn"], zoe_id)
        self.assertEqual(zoe.ask("/play/api/%d/pass" % gid, {"after": self.hub.games.game(gid)["seq"]})[0], 200)
        # with everyone still in it, a skipped turn goes to the next seat, as ever
        gid = self.table(3)
        self.late(gid)
        self.assertEqual(self.kindle(sam)("/api/v1/games/%d/skip" % gid, {"skip": True})[1]["game"]["turn"], maya_id)
        self.assertEqual(self.sees(gid, maya_id)["my_turn"], "true")
        # nobody skips their own late turn, and a turn that isn't late isn't skipped
        self.assertEqual(self.kindle(maya)("/api/v1/games/%d/skip" % gid, {"skip": True}), (409, {"error": "not_late"}))
        self.late(gid)
        self.assertEqual(self.kindle(maya)("/api/v1/games/%d/skip" % gid, {"skip": True})[1]["error"], "your_turn")

    def test_a_turn_that_strayed_onto_someone_who_left_comes_back(self):
        """A game an older hub left waiting on someone who's out: the next skip gives the turn to whose it is."""
        (will, will_id), (maya, maya_id), (sam, sam_id) = self.people[:3]
        gid = self.table(3)
        self.assertEqual(maya.ask("/play/api/%d/leave" % gid, {})[1]["left"], "out")
        self.assertEqual(will.ask("/play/api/%d/pass" % gid, {"after": self.hub.games.game(gid)["seq"]})[0], 200)
        self.assertEqual(self.hub.games.game(gid)["turn"], sam_id)
        self.hub.db.run("UPDATE games SET turn = ? WHERE id = ?", (maya_id, gid))   # (as the older hub's skip left it)
        self.assertEqual(sam.ask("/play/api/%d/pass" % gid, {"after": self.hub.games.game(gid)["seq"]})[1]["error"], "not_your_turn")
        self.late(gid)
        self.assertEqual(self.kindle(will)("/api/v1/games/%d/skip" % gid, {"skip": True})[1]["game"]["turn"], sam_id)
        self.assertEqual((self.sees(gid, sam_id)["my_turn"], sam.ask("/play/api/%d/pass" % gid, {"after": self.hub.games.game(gid)["seq"]})[0]), ("true", 200))
        # the hub's own rule, asked without the game's: the next seat; a `to` that isn't a player, or is the late one, is nothing
        g = self.hub.games
        gid = self.table(3)
        self.late(gid)
        self.assertEqual(g.skip(gid, sam_id, to=99999)[0]["turn"], maya_id)
        self.late(gid)
        self.assertEqual(g.skip(gid, sam_id, to=maya_id)[0]["turn"], sam_id)
        self.late(gid)
        self.assertEqual(g.skip(gid, will_id, to=will_id)[0]["turn"], will_id)
        self.assertEqual((play.skip_to(self.hub, None, will_id), play.skip_to(self.hub, dict(g.game(gid), kind="mancala"), will_id)), (None, None))


class BoardGames(PlayCase):
    """The game board on the Play tab (gzhub/gameboard.py) and the games it adds: the crossword, the word search, the
    scramble, the maze and the sudoku (gzhub/puzzles.py), Mahjong, Pattern Tiles and Triangles (gzhub/tilegames.py)."""

    def board(self):
        status, b = self.will.ask("/play/api/board")
        self.assertEqual(status, 200, b)
        return b, {c["kind"]: c for c in b["games"]}

    def games(self):
        return solo.read(self.hub.db, self.will_id)[0]

    def kindle(self):
        """What a Kindle's own code makes of Will's record, as the hub would send it."""
        out = puzzles_side([{"what": "kindle", "doc": solo.pack(self.games())}])
        return out and out[0]

    def test_the_same_puzzles_as_a_kindle(self):
        ents = puzzles.entries_of(puzzles.theme("space"))
        own = [{"word": w, "clue": puzzles.clues()[w]} for w in puzzles.word_list() if puzzles.clues().get(w)][:40]
        cases = [{"what": "rng", "seed": "set:season:winter:1794985500", "n": 97},
                 {"what": "sudoku", "seed": "x:y:5", "wanted": 26},
                 {"what": "words", "seed": "q", "size": 12, "count": 12, "first": [e["word"] for e in ents], "only": False, "dirs": 8},
                 {"what": "cross", "seed": "s", "entries": own, "size": 13, "count": 13},
                 {"what": "maze", "seed": "m:1:2", "cols": 14, "rows": 18},
                 {"what": "jumble", "word": "PLANET", "seed": "d", "first": True},
                 {"what": "trace", "seed": "m:1:2", "cols": 6, "rows": 6, "at": 1, "cells": [1, 2, 3, 4, 7, 8, 9, 13, 19]},
                 {"what": "mahjong", "seed": "mj", "layout": "towers"},
                 {"what": "pattern", "seed": "pattern:1794985500:3"}]
        for n, (theme, level) in enumerate((("space", None), ("winter", "easy"), ("food", "hard"))):
            t = puzzles.theme(theme)
            cases.append({"what": "set", "src": {"kind": "season" if t.get("season") else "category", "id": theme}, "title": t["title"],
                          "entries": puzzles.entries_of(t), "now": 1794985500 + n, "level": level, "cols": 12, "rows": 15})
        lua_says = puzzles_side(cases)
        if lua_says is None:
            self.skipTest("no luajit")

        def words(ws):
            return [[w["word"], w["x"], w["y"], w["dx"], w["dy"]] for w in ws["words"]]

        def cross(cw):
            return {"cols": cw["cols"], "rows": cw["rows"], "words": [[w["word"], w["x"], w["y"], w["d"], w["n"]] for w in cw["words"]]}
        for c, want in zip(cases, lua_says):
            w = c["what"]
            if w == "rng":
                R = puzzles.Rng(c["seed"])
                got = [R.pick(c["n"]) for _i in range(6)]
            elif w == "sudoku":
                got = puzzles.sudoku(c["seed"], c["wanted"])
            elif w == "words":
                ws = puzzles.word_search(c["seed"], c["size"], c["count"], c["first"], c["only"], c["dirs"])
                got = {"size": ws["size"], "grid": ws["grid"], "words": words(ws)}
            elif w == "cross":
                got = cross(puzzles.crossword(c["seed"], c["entries"], c["size"], c["count"]))
            elif w == "maze":
                got = puzzles.maze(c["seed"], c["cols"], c["rows"])["cells"]
            elif w == "jumble":
                got = puzzles.jumble(c["word"], c["seed"], c["first"])
            elif w == "trace":
                got = puzzles.maze_trace(puzzles.maze(c["seed"], c["cols"], c["rows"]), c["at"], c["cells"])
            elif w == "mahjong":
                R = puzzles.Rng(c["seed"])
                g = tilegames.new_mahjong(c["layout"], R.pick)
                got = {"tiles": [[t["x"], t["y"], t["z"], t["s"], t["n"] if t.get("n") is not None else False] for t in g["tiles"]], "plan": g["plan"],
                       "hint": tilegames.hint(g["tiles"], R.pick, g["plan"])}
            elif w == "pattern":
                got = tilegames.pattern_make(puzzles.Rng(c["seed"]))["cells"]
            else:
                st = puzzles.make_set(c["src"], c["title"], c["entries"], c["now"])
                if c["level"]:
                    st["level"] = c["level"]
                cw, fill = puzzles.set_cross(st)
                ws, _found = puzzles.set_words(st)
                sc = puzzles.set_scramble(st)
                st["maze_size"] = {"cols": 12, "rows": 15}
                got = {"day": st["day"], "entries": [[e["word"], e.get("clue") or False] for e in st["entries"]], "cross": cross(cw), "fill": fill,
                       "words": words(ws), "grid": ws["grid"], "scramble": [[e["w"], e["cur"], e.get("c") or False] for e in sc["words"]],
                       "sudoku": puzzles.set_sudoku(st)["given"], "maze": puzzles.set_maze(st)[0]["cells"]}
            self.assertEqual(got, want, "%s: the hub's isn't the Kindle's" % w)

    def test_a_challenges_puzzle_is_the_kindles(self):
        """A challenge's puzzle made on the hub (gzhub/challenges.py's make) is the one a Kindle makes from the same
        setup (gzreader_challenge.lua's Ch.make): every kind, several seeds each; Spelling Hive and Letter Square
        from GZreader's own word lists (the hub's download and the plugin's files are the same lists)."""
        from gzhub import challenges
        lists = real_lists()
        ents = puzzles.entries_of(puzzles.theme("space"))[:challenges.ENTRIES]
        layouts = [lay["id"] for lay in tilegames.layouts()]
        cases = []
        for n, seed in enumerate(("1794985500:7", "1794985511:123456", "1795000000:999999", "9:1", "1800000000:42", "1800000001:5")):
            for kind in challenges.GAMES:
                spec = {"seed": seed}
                if kind == "maze":
                    spec.update(cols=(12, 9, 40, 2, 12, 12)[n], rows=(16, 11, 50, 3, 16, 16)[n])  # (as sent, and sizes out of bounds: both sides hold them in)
                if kind == "mahjong":
                    spec["layout"] = (layouts + ["a layout nobody has"])[n % (len(layouts) + 1)]
                if kind in challenges.THEMED:
                    spec.update(title="Space", entries=ents if n % 2 == 0 else list(reversed(ents)))
                    if n == 1:
                        spec["own"] = True
                cases.append({"what": "challenge", "id": 40 + n, "setup": challenges.setup_for(kind, spec, 1)})
        # (no seed in the spec: the game's number; a setup from another version, or not a setup)
        cases.append({"what": "challenge", "id": 77, "setup": {"game": "sudoku", "title": "Sudoku", "spec": {}, "v": 2, "seats": 2}})
        cases.append({"what": "challenge", "id": 78, "setup": {"game": "sudoku", "spec": {"seed": "a"}, "v": 1, "seats": 2}})
        cases.append({"what": "challenge", "id": 79, "setup": {"game": "maze", "spec": {"seed": "a"}, "v": 5, "seats": 2}})
        cases.append({"what": "challenge", "id": 80, "setup": {"game": "chess", "spec": {"seed": "a"}, "v": 9, "seats": 2}})
        cases.append({"what": "challenge", "id": 81, "setup": {"game": "cross", "spec": {"seed": "a", "entries": []}, "v": 1, "seats": 2}})
        # (the word lists: a deal that isn't what the spec says it came to, on lists of another version; and no lists at all)
        for kind in challenges.LISTS:
            cases.append({"what": "challenge", "id": 82, "setup": challenges.setup_for(kind, {"seed": "9:1", "sig": "another:deal"}, 1)})
            cases.append({"what": "challenge", "id": 83, "no_lists": True, "setup": challenges.setup_for(kind, {"seed": "9:1"}, 1)})
        lua_says = puzzles_side(cases)
        if lua_says is None:
            self.skipTest("no luajit")
        played, whys = set(), set()
        for c, want in zip(cases, lua_says):
            kind = c["setup"]["game"]
            record, why = challenges.make(c["id"], c["setup"], None if c.get("no_lists") else lists)
            if record is None:
                self.assertEqual(why, want.get("why"), (kind, why, want))
                whys.add(why)
                continue
            played.add(kind)
            if kind in puzzles.GAMES:
                st = puzzles.playing(record, kind)
                got = {"kind": kind, "day": st["day"], "title": st["title"]}
                if kind == "sudoku":
                    got["sudoku"] = puzzles.set_sudoku(st)["given"]
                elif kind == "meowdoku":
                    m = puzzles.set_meowdoku(st)
                    got.update(regions=m["regions"], answer=m["answer"])
                elif kind == "maze":
                    mz = puzzles.set_maze(st)[0]
                    got.update(maze=mz["cells"], size=[st["maze_size"]["cols"], st["maze_size"]["rows"]])
                elif kind == "cross":
                    cw, fill = puzzles.set_cross(st)
                    got.update(cross={"cols": cw["cols"], "rows": cw["rows"], "words": [[w["word"], w["x"], w["y"], w["d"], w["n"]] for w in cw["words"]]}, fill=fill)
                elif kind == "words":
                    ws, _found = puzzles.set_words(st)
                    got.update(words=[[w["word"], w["x"], w["y"], w["dx"], w["dy"]] for w in ws["words"]], grid=ws["grid"])
                else:
                    got["scramble"] = [[e["w"], e["cur"], e.get("c") or False] for e in puzzles.set_scramble(st)["words"]]
            elif kind == "mahjong":
                k = record[kind]["game"]
                got = {"kind": kind, "layout": k["layout"], "tiles": [[t["x"], t["y"], t["z"], t["s"], t.get("n", False)] for t in k["tiles"]]}
            else:
                k = record[kind]["game"]
                got = {"kind": kind, "answer": k.get("answer") or False, "cells": k.get("cells") or False, "pic": k.get("pic") or False, "sig": False}
                if kind == "groups":
                    del got["answer"]
                    got.update(words=k["words"], groups=[[g["title"], g["words"]] for g in k["groups"]])
                elif kind == "hive":
                    got.update(hive=[k["letters"], k["total"], k["words"]], sig=challenges.hive_sig(k))
                elif kind == "square":
                    got.update(sides=k["sides"], sig=challenges.square_sig(k))
                # (a spec made here says what the deal came to as a Kindle's does)
                spec = challenges.spec_for(kind, {}, int(c["setup"]["spec"]["seed"].split(":")[0]), int(c["setup"]["spec"]["seed"].split(":")[1]), lists)[0]
                self.assertEqual(spec.get("sig", False), want["sig"], kind)
            self.assertEqual(got, want, "%s (%s): the hub's challenge isn't the Kindle's" % (kind, c["setup"]["spec"].get("seed")))
        self.assertEqual((played, whys), (set(challenges.GAMES), {"rules_older", "rules_newer", "bad", "lists_differ", "lists"}))
        self.assertEqual(challenges.TITLES, {k: gameboard.NAMES[k] for k in challenges.GAMES})  # (the games' names, as the board has them)
        from gzhub import games as games_
        self.assertEqual(set(challenges.GAMES), set(games_.CHALLENGE_GAMES))
        # a Mahjong challenge is on the layout after the one you last played, as a Kindle's is
        self.assertEqual([challenges.spec_for("mahjong", {"mahjong": {"game": {"layout": last}}}, 5, 6)[0]["layout"] for last in layouts], layouts[1:] + layouts[:1])
        self.assertTrue(challenges.spec_for("mahjong", {}, 5, 6)[0]["layout"] in layouts)
        self.assertEqual(challenges.spec_for("hive", {}, 5, 6, None), (None, "lists"))

    def test_trophies_as_a_kindle_gives_them(self):
        rnd = random.Random(7)
        names = sorted({t for a in solo.data()["trophies"] if a.get("rule") for t in a["rule"]["sum"]})
        now = int(time.mktime((2026, 12, 18, 12, 0, 0, 0, 0, -1)))
        cases = []
        for _i in range(40):
            stats = {"counts": {}, "days": {}}
            for term in names:
                n = rnd.choice([0, 0, 1, 2, 4, 5, 9, 10, 11, 49, 50, 120])
                if term.startswith("counts."):
                    stats["counts"][term[7:]] = n
                elif term.startswith("count:"):
                    stats[term[6:]] = {"k%d" % k: True for k in range(n)}
                elif term != "streak":
                    stats[term] = n
            for back in range(rnd.choice([0, 1, 3, 6, 8, 31])):
                stats["days"][time.strftime("%Y-%m-%d", time.localtime(now - 86400 * back))] = 1
            cases.append({"what": "trophies", "stats": stats, "today": time.strftime("%Y-%m-%d", time.localtime(now))})
        lua_says = puzzles_side(cases)
        if lua_says is None:
            self.skipTest("no luajit")
        for c, want in zip(cases, lua_says):
            got = [a["id"] for a in solo.data()["trophies"] if gameboard.reached(a, c["stats"], now)]
            self.assertEqual(got, want)
        self.assertTrue(all(a.get("rule") for a in solo.data()["trophies"]), "a trophy whose test the hub can't read")

    def test_the_board(self):
        b, cards = self.board()
        self.assertEqual([c["kind"] for c in b["games"]], gameboard.GAMES)
        self.assertEqual(cards["cross"]["modes"], ["sharedcross", "crossrace"])
        self.assertEqual(cards["crossrace"]["parent"], "cross")
        self.assertEqual(cards["words"]["modes"], ["wordcoop", "wordrace"])
        self.assertNotIn("computer_time", cards["words"])
        self.assertNotIn("computer_time", cards["cross"])
        self.assertEqual(cards["wordcoop"]["parent"], "words")
        self.assertEqual(cards["wordrace"]["parent"], "words")
        self.assertEqual([(t["id"], t["count"]) for t in b["tabs"]], [("words", 9), ("puzzles", 7), ("tables", len(hub_games.TABLE_KINDS) - 9), ("cards", 6)])  # (Bingo, Mancala, Battleship, and the tables the hub referees)
        self.assertEqual((cards["cross"]["how"], cards["cross"]["note"], cards["maze"]["note"], cards["mancala"]["note"]), ("none", "Choose a theme", None, None))
        self.assertEqual((b["going"], b["trophies"]["won"], b["trophies"]["of"], b["trophies"]["next"]["title"]), ([], 0, 56, "Ten down"))
        self.assertEqual((len(b["week"]["days"]), b["week"]["run"], b["friends"]), (7, 0, {"waiting": 0, "invites": 0, "open": 0, "names": []}))
        self.assertTrue(all(cards[k]["solo"] for k in ("cross", "words", "scramble", "maze", "sudoku", "meowdoku", "mahjong", "pattern", "triangles", "wordguess", "groups", "hive", "square")))
        self.assertTrue(all(cards[k]["room"] for k in ("bingo", "mosaic", "mancala", "wordtiles", "hangman", "battleship")))
        self.assertEqual(cards["wordtiles"]["seat_choices"], [2, 3, 4])
        # a crossword chosen (a theme), then begun: Keep playing
        state = self.will.ask("/play/api/solo/cross/new", {"theme": "space", "level": "easy"})[1]
        self.assertEqual((state["how"], state["theme"], state["set_level"]), ("chosen", "Space", "easy"))
        _b, cards = self.board()
        self.assertEqual((cards["cross"]["how"], cards["cross"]["note"], cards["cross"]["level"]), ("chosen", "Space", "easy"))
        cell = [c for c in state["game"]["squares"] if state["game"]["fill"][c - 1] == "."][0]
        self.will.ask("/play/api/solo/cross/set", {"cell": cell, "letter": "q"})
        b, cards = self.board()
        self.assertEqual((cards["cross"]["how"], cards["cross"]["note"], b["going"]), ("started", "Space · started", ["cross"]))
        # Maya opens a game of Mancala, and asks Will to Hangman
        self.hub.games.create(self.maya_id, "mancala", None, play.KIND_RULES["mancala"].setup(), self.maya_id, True)
        self.hub.games.create(self.maya_id, "hangman", None, play.KIND_RULES["hangman"].setup(), self.maya_id, False, invite=[self.will_id])
        b, cards = self.board()
        self.assertEqual((cards["mancala"]["badge"], cards["mancala"]["rooms"][0]["can_join"], cards["mancala"]["how"]), ("Open game", True, "none"))
        self.assertEqual((cards["hangman"]["badge"], cards["hangman"]["rooms"][0]["by"]), ("Invite", "Maya"))
        self.assertEqual(b["friends"], {"waiting": 0, "invites": 1, "open": 1, "names": ["Hangman"]})
        # the page: the board is what the script draws (no list of rooms in the page itself)
        _s, text, _h = self.will.get("/play")
        self.assertIn('id="play"', text)
        self.assertNotIn('data-game=', text)

    def test_the_word_games_to_the_end_and_a_kindle_follows(self):
        for kind in ("cross", "words", "scramble"):
            status, state = self.will.ask("/play/api/solo/%s/new" % kind, {"theme": "space"})
            self.assertEqual((status, state["how"], state["theme"]), (200, "chosen", "Space"), state)
        self.assertEqual(self.will.ask("/play/api/solo/cross/new", {"theme": "nowhere"})[1]["error"], "theme")
        s = self.games()["play"]["cross"]
        cw, _fill = puzzles.set_cross(s)
        cells = puzzles.cross_cells(cw)
        # the crossword: a letter where there's no square; every letter; a check after
        empty = [i for i in range(1, cw["cols"] * cw["rows"] + 1) if i not in cells]
        if empty:
            self.assertEqual(self.will.ask("/play/api/solo/cross/set", {"cell": empty[0], "letter": "A"})[1]["error"], "cell")
        self.assertEqual(self.will.ask("/play/api/solo/cross/set", {"cell": min(cells), "letter": "ab"})[1]["error"], "letter")
        for cell in sorted(cells):
            status, state = self.will.ask("/play/api/solo/cross/set", {"cell": cell, "letter": cells[cell]["letter"].lower()})
            self.assertEqual(status, 200, state)
        self.assertEqual((state["game"]["done"], state["result"].get("done"), state["how"]), (True, True, "done"))
        # the word search: a line that isn't a word, then every word
        ws, _found = puzzles.set_words(self.games()["play"]["words"])
        self.assertEqual(self.will.ask("/play/api/solo/words/find", {"x1": 1, "y1": 1, "x2": 1, "y2": 1})[1]["error"], "line")
        for w in ws["words"]:
            end = (w["x"] + w["dx"] * (len(w["word"]) - 1), w["y"] + w["dy"] * (len(w["word"]) - 1))
            state = self.will.ask("/play/api/solo/words/find", {"x1": end[0], "y1": end[1], "x2": w["x"], "y2": w["y"]})[1]  # (backwards: either way)
            self.assertEqual(state["result"]["word"], w["word"])
        self.assertTrue(state["game"]["done"])
        # the scramble: hints until it's done (the hints put it right a letter at a time)
        for _i in range(80):
            state = self.will.ask("/play/api/solo/scramble/hint", {})[1]
            if state["game"]["done"]:
                break
        self.assertTrue(state["game"]["done"], state)
        games = self.games()
        self.assertEqual([h["k"] for h in games["history"][:3]], ["scramble", "words", "cross"])
        self.assertEqual((games["stats"]["total"], games["stats"]["categories"], games["stats"]["unaided"]), (3, {"space": True}, 1))
        self.assertEqual(games["history"][0].get("h"), True)  # (the scramble was helped: its hints)
        # a Kindle takes the record: the same puzzles, done, and its trophies won from the totals
        seen_ = self.kindle()
        if seen_ is None:
            self.skipTest("no luajit")
        self.assertEqual({k: seen_["progress"][k] for k in ("cross", "words", "scramble")}, {"cross": "done", "words": "done", "scramble": "done"})
        self.assertEqual((seen_["total"], seen_["words_found"], seen_["scramble_done"]), (3, len(ws["words"]), True))
        self.assertEqual([h[0] for h in seen_["history"]], ["scramble", "words", "cross"])
        self.assertIn("first", seen_["unlocked"])
        self.assertEqual(self.board()[0]["trophies"]["won"], len(seen_["unlocked"]))  # (the board counts the ones the Kindle gives)
        # New game, the same theme: other words in another order
        state = self.will.ask("/play/api/solo/cross/new", {"theme": "again"})[1]
        self.assertEqual((state["how"], state["theme"]), ("chosen", "Space"))
        self.assertNotEqual(self.games()["play"]["cross"]["day"], s["day"])

    def test_meowdoku_boards(self):
        # Independent check by rows, including diagonals, connectivity and uniqueness.
        for level, n in (("normal", 10), ("easy", 6), ("hard", 10)):
            for seed in ("5", "a", "b", "c"):
                m = puzzles.set_meowdoku({"day": seed, "level": level})
                regions = m["regions"]
                self.assertEqual((m["n"], len(regions), len(set(regions)), m["auto"]), (n, n*n, n, level != "hard"))
                for g in set(regions):
                    left = {divmod(i, n) for i, v in enumerate(regions) if v == g}
                    queue = [left.pop()]
                    while queue:
                        r, c = queue.pop()
                        for cell in ((r-1, c), (r+1, c), (r, c-1), (r, c+1)):
                            if cell in left:
                                left.remove(cell)
                                queue.append(cell)
                    self.assertFalse(left)
                answers = []

                def solve(cols, used):
                    if len(cols) == n:
                        answers.append("".join("C" if i % n == cols[i // n] else "." for i in range(n*n)))
                        return
                    for c in range(n):
                        g = regions[len(cols)*n+c]
                        if g not in used and c not in cols and (not cols or abs(c-cols[-1]) > 1):
                            solve(cols + [c], used | {g})
                solve([], set())
                self.assertEqual(answers, [m["answer"]])

    def test_meowdoku(self):
        path = "/play/api/solo/meowdoku/"
        ordinary = self.will.ask("/play/api/solo/sudoku/new", {"level": "hard"})[1]["game"]
        status, start = self.will.ask(path + "new", {"level": "normal"})
        self.assertEqual((status, start["kind"], start["game"]["n"]), (200, "meowdoku", 10))
        self.assertNotIn("answer", start["game"])
        cats = self.games()["play"]["meowdoku"]["meowdoku"]
        spots = [i for i, v in enumerate(cats["answer"], 1) if v == "C"]
        misses = [i for i, v in enumerate(cats["answer"], 1) if v == "."]
        i = spots[0]
        self.assertEqual(self.will.ask(path + "mark", {"i": i})[1]["game"]["fill"][i-1], "x")
        self.assertEqual(self.will.ask(path + "mark", {"i": i})[1]["game"]["fill"][i-1], ".")
        for lives, j in zip((2, 1, 0), misses):
            bad = self.will.ask(path + "cat", {"i": j})[1]["game"]
            self.assertEqual((bad["lives"], bad["fill"][j-1]), (lives, "X"))
        self.assertEqual(self.will.ask(path + "cat", {"i": i})[1]["error"], "cell")
        retry = self.will.ask(path + "clear", {})[1]["game"]
        self.assertEqual((retry["regions"], retry["lives"], retry["fill"]), (cats["regions"], 3, "." * 100))
        move = self.will.ask(path + "cat", {"i": i})[1]["game"]
        self.assertEqual((move["score"], move["fill"][i-1]), (25, "C"))
        for j, v in enumerate(move["fill"], 1):
            if i != j:
                blocked = j <= 10 or j % 10 == i % 10 or cats["regions"][j-1] == cats["regions"][i-1] or j-i in (9, 11) and abs((j-1)%10-(i-1)%10) == 1
                self.assertEqual(v, "X" if blocked else ".")
        device = self.kindle()
        if device:
            self.assertEqual((device["meowdoku_fill"], device["progress"]["meowdoku"]), (move["fill"], "started"))
        hint = self.will.ask(path + "hint", {})[1]["game"]
        self.assertEqual((hint["fill"].count("C"), hint["score"]), (2, 25))
        for j in spots[2:]:
            state = self.will.ask(path + "cat", {"i": j})[1]
        self.assertTrue(state["game"]["done"])
        self.assertEqual(self.will.ask("/play/api/solo/sudoku")[1]["game"], ordinary)
        self.assertEqual(self.games()["history"][0]["k"], "meowdoku")
        self.assertTrue(self.games()["history"][0]["h"])
        device = self.kindle()
        if device:
            self.assertEqual(device["progress"]["meowdoku"], "done")
            self.assertIn("meowdoku", device["unlocked"])
        fresh = self.will.ask(path + "new", {"level": "hard"})[1]["game"]
        self.assertEqual((fresh["stage"], fresh["score"], fresh["auto"]), (2, 225, False))

    def test_maze_and_sudoku(self):
        state = self.will.ask("/play/api/solo/maze/new", {"level": "easy"})[1]
        g = state["game"]
        self.assertEqual((g["cols"], g["rows"], g["at"], state["set_level"]), (10, 13, 1, "easy"))
        self.assertEqual(self.games()["play"]["maze"]["maze_size"], {"cols": 10, "rows": 13})
        mz = {"cols": g["cols"], "rows": g["rows"], "cells": g["cells"]}
        # a wall: no move; a line drawn along the way out
        wall = [side for side in "nesw" if not puzzles.maze_open(mz, 1, side)][0]
        self.assertEqual(self.will.ask("/play/api/solo/maze/walk", {"side": wall})[1]["error"], "side")
        last = g["cols"] * g["rows"]
        prev, todo = {1: 0}, [1]
        while todo:
            at = todo.pop(0)
            for side in "nesw":
                if puzzles.maze_open(mz, at, side):
                    n = at + puzzles.SIDES[side][2] * g["cols"] + puzzles.SIDES[side][1]
                    if n not in prev:
                        prev[n] = at
                        todo.append(n)
        route, at = [], last
        while at:
            route.insert(0, at)
            at = prev[at]
        state = self.will.ask("/play/api/solo/maze/trace", {"cells": route[:len(route) // 2]})[1]
        self.assertEqual(state["game"]["at"], route[len(route) // 2 - 1])
        state = self.will.ask("/play/api/solo/maze/trace", {"cells": route[len(route) // 2 - 1:]})[1]
        self.assertEqual((state["game"]["at"], state["game"]["done"], state["result"].get("done")), (last, True, True))
        # the sudoku: a printed number stays; every number written
        state = self.will.ask("/play/api/solo/sudoku/new", {"level": "hard"})[1]
        su = self.games()["play"]["sudoku"]["sudoku"]
        self.assertEqual(state["set_level"], "hard")
        # (Hard asks for 26 printed. They come off two at a time from 81, so it's 25 unless the middle one went by
        # itself, or more where one answer needs them: of 4000 made, 139 had 25 and 4 had 33 or 34. The check said
        # 26 to 32 and failed about one run in thirty.)
        self.assertTrue(25 <= 81 - su["given"].count("0") <= 36, su["given"])
        printed = su["given"].index("1") + 1 if "1" in su["given"] else [i for i in range(81) if su["given"][i] != "0"][0] + 1
        self.assertEqual(self.will.ask("/play/api/solo/sudoku/set", {"i": printed, "v": 5})[1]["error"], "given")
        blanks = [i + 1 for i in range(81) if su["given"][i] == "0"]
        wrong = str(int(su["answer"][blanks[0] - 1]) % 9 + 1)
        self.will.ask("/play/api/solo/sudoku/set", {"i": blanks[0], "v": int(wrong)})
        self.assertEqual(self.will.ask("/play/api/solo/sudoku/check", {})[1]["result"]["wrong"], [blanks[0]])
        for i in blanks:
            state = self.will.ask("/play/api/solo/sudoku/set", {"i": i, "v": int(su["answer"][i - 1])})[1]
        self.assertTrue(state["game"]["done"])
        games = self.games()
        self.assertEqual(([h["k"] for h in games["history"]], games["history"][0].get("h")), (["sudoku", "maze"], True))
        seen_ = self.kindle()
        if seen_ is None:
            self.skipTest("no luajit")
        self.assertEqual((seen_["progress"]["maze"], seen_["progress"]["sudoku"], seen_["maze_at"], seen_["maze_size"]), ("done", "done", 130, [10, 13]))
        self.assertEqual(seen_["sudoku_fill"], su["answer"])

    def test_a_maze_begun_on_a_kindle_keeps_its_size(self):
        s = puzzles.make_set({"kind": "maze"}, "Maze", [], 1794985500)
        mz = puzzles.maze(s["day"], 9, 11)
        step = [side for side in "es" if puzzles.maze_open(mz, 1, side)][0]
        at = 2 if step == "e" else 10
        s["maze"] = {"cols": 9, "rows": 11, "at": at, "seen": "1,%d" % at}
        s["began"] = {"maze": 1794985500}
        solo.change(self.hub.db, self.will_id, lambda games: (None, games.update(play={"maze": s}) or True))
        state = self.will.ask("/play/api/solo/maze")[1]
        self.assertEqual((state["how"], state["game"]["cols"], state["game"]["rows"], state["game"]["at"]), ("started", 9, 11, at))

    def test_mahjong(self):
        state = self.will.ask("/play/api/solo/mahjong/new", {"layout": "towers"})[1]
        g = state["game"]
        self.assertEqual((g["layout"], g["left"], g["over"], [l["id"] for l in state["layouts"]]), ("towers", len(g["tiles"]), False, ["pyramid", "towers"]))
        kept = self.games()["mahjong"]["game"]
        tiles = kept["tiles"]
        # a tile that isn't free, two that don't match, one twice
        blocked = [i + 1 for i, t in enumerate(g["tiles"]) if not t["free"]][0]
        free = [i + 1 for i, t in enumerate(g["tiles"]) if t["free"]]
        self.assertEqual(self.will.ask("/play/api/solo/mahjong/take", {"a": blocked, "b": free[0]})[1]["error"], "blocked")
        self.assertEqual(self.will.ask("/play/api/solo/mahjong/take", {"a": free[0], "b": free[0]})[1]["error"], "same")
        odd = [(a, b) for a in free for b in free if a < b and not tilegames.match(tiles[a - 1], tiles[b - 1])][0]
        self.assertEqual(self.will.ask("/play/api/solo/mahjong/take", {"a": odd[0], "b": odd[1]})[1]["error"], "different")
        # a pair, taken back; then the deal's own plan to the end
        a, b = kept["plan"][0]
        self.assertEqual(self.will.ask("/play/api/solo/mahjong/take", {"a": a, "b": b})[1]["game"]["left"], len(tiles) - 2)
        self.assertEqual(self.will.ask("/play/api/solo/mahjong/undo", {})[1]["game"]["left"], len(tiles))
        hint = self.will.ask("/play/api/solo/mahjong/hint", {})[1]["result"]["pair"]
        self.assertEqual(hint, [a, b])
        for a, b in kept["plan"]:
            status, state = self.will.ask("/play/api/solo/mahjong/take", {"a": a, "b": b})
            self.assertEqual(status, 200, state)
        self.assertEqual((state["game"]["over"], state["wins"], state["clean"]), (True, 1, 0))  # (not clean: an undo, a hint)
        games = self.games()
        self.assertEqual((games["history"][0]["k"], games["history"][0]["s"], games["stats"]["mahjong_layouts"]), ("mahjong", "Towers", 1))
        self.assertEqual(self.will.ask("/play/api/solo/mahjong/take", {"a": a, "b": b})[1]["error"], "over")
        # the next game: the next layout; a shuffle keeps every tile and the faces in pairs
        state = self.will.ask("/play/api/solo/mahjong/new", {})[1]
        self.assertEqual(state["game"]["layout"], "pyramid")
        before = sorted((t["s"], t.get("n")) for t in self.games()["mahjong"]["game"]["tiles"])
        state = self.will.ask("/play/api/solo/mahjong/shuffle", {})[1]
        self.assertEqual(sorted((t["s"], t.get("n")) for t in self.games()["mahjong"]["game"]["tiles"]), before)
        self.assertEqual(state["game"]["shuffles"], 1)
        seen_ = self.kindle()
        if seen_ is None:
            self.skipTest("no luajit")
        self.assertEqual((seen_["mahjong"]["left"], seen_["mahjong"]["over"], seen_["mahjong"]["wins"]), (len(before), False, 1))
        self.assertGreater(seen_["mahjong"]["pairs"], 0)

    def test_pattern_tiles_and_triangles(self):
        state = self.will.ask("/play/api/solo/pattern/new", {})[1]
        self.assertEqual((len(state["game"]["cells"]), state["game"]["left"]), (30, 90))
        self.assertEqual(self.will.ask("/play/api/solo/pattern/choose", {"i": 99})[1]["error"], "bare")
        for _i in range(400):
            k = self.games()["pattern"]["game"]
            if k.get("over"):
                break
            i = tilegames.pattern_hint(k)
            if not i:
                # (nothing to match from here: a tile that has a partner)
                i = [a + 1 for a, c in enumerate(k["cells"]) for b, d in enumerate(k["cells"])
                     if a != b and a + 1 != k["at"] and tilegames.shared(c, d)][0]
            state = self.will.ask("/play/api/solo/pattern/choose", {"i": i})[1]
        self.assertTrue(state["game"]["over"], state)
        self.assertEqual((state["game"]["left"], state["wins"]), (0, 1))
        self.assertTrue(self.games()["history"][0]["s"] in ("unbroken",) or self.games()["history"][0]["s"].startswith("a run of "))
        # Triangles: a miss, then every line
        state = self.will.ask("/play/api/solo/triangles/new", {})[1]
        g = state["game"]
        pic = tilegames.picture(g["pic"])
        lines = tilegames.build(pic)["lines"]
        joined = {tuple(sorted((l["a"], l["b"]))) for l in lines}
        miss = [(a, b) for a in range(1, len(g["dots"]) + 1) for b in range(a + 1, len(g["dots"]) + 1) if (a, b) not in joined][0]
        self.assertEqual(self.will.ask("/play/api/solo/triangles/join", {"a": miss[0], "b": miss[1]})[1]["result"], {"miss": True})
        self.assertEqual(self.will.ask("/play/api/solo/triangles/join", {"a": 1, "b": 1})[1]["error"], "same")
        for l in lines[:-1]:
            state = self.will.ask("/play/api/solo/triangles/join", {"a": l["b"], "b": l["a"]})[1]
        self.assertEqual(self.will.ask("/play/api/solo/triangles/join", {"a": lines[0]["a"], "b": lines[0]["b"]})[1]["error"], "there")
        state = self.will.ask("/play/api/solo/triangles/hint", {})[1]
        self.assertEqual((state["game"]["over"], state["game"]["title"], state["result"]["title"]), (True, pic["title"], pic["title"]))
        self.assertEqual(len(state["game"]["filled"]), len(pic["tris"]))
        games = self.games()
        self.assertEqual((games["stats"]["triangles_seen"], games["stats"].get("triangles_clean")), ({pic["id"]: True}, None))
        seen_ = self.kindle()
        if seen_ is None:
            self.skipTest("no luajit")
        self.assertEqual((seen_["pattern"]["over"], seen_["triangles"]["over"], seen_["triangles"]["filled"]), (True, True, len(pic["tris"])))
        self.assertEqual([h[0] for h in seen_["history"]], ["triangles", "pattern"])

    def test_five_letters_and_groups_at_a_level(self):
        state = self.will.ask("/play/api/solo/wordguess/new", {"level": "hard"})[1]
        self.assertEqual((state["game"]["tries"], state["levels"]), (4, True))
        state = self.will.ask("/play/api/solo/groups/new", {"level": "easy"})[1]
        self.assertEqual(state["game"]["allowed"], 6)
        self.assertFalse(self.will.ask("/play/api/solo/hive")[1]["levels"])


class GameWords(PlayCase):
    def test_fetched_from_the_site_and_checked(self):
        import hashlib
        import io
        import zipfile
        from gzhub import dictionary
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as z:
            z.writestr("words_en.txt", "at\ncat\n")
        body = buf.getvalue()
        listing = json.dumps({"version": "game-words-1", "size": len(body), "sha256": hashlib.sha256(body).hexdigest(), "file": play.WORDS_FILE}).encode()
        asked = []

        def fetch(url, limit):
            asked.append(url)
            return listing if url.endswith("/index.json") else body
        src = dictionary.Dictionary(self.hub.config.data_dir, "https://example.com/GZreader/games", fetch=fetch, file=play.WORDS_FILE,
                                    folder="game-words", what="game words")
        self.hub.play_words = {"src": src, "words": None}
        self.assertEqual(play.game_words(self.hub), frozenset({"at", "cat"}))
        self.assertEqual(asked, ["https://example.com/GZreader/games/index.json", "https://example.com/GZreader/games/" + play.WORDS_FILE])
        self.assertTrue(os.path.isfile(os.path.join(self.hub.config.data_dir, "game-words", "game-words-1.zip")))
        # a zip that isn't the one listed isn't taken
        bad = dictionary.Dictionary(tempfile.mkdtemp(), "https://example.com/GZreader/games", fetch=lambda url, limit: listing if url.endswith("json") else body + b"x",
                                    file=play.WORDS_FILE, folder="game-words", what="game words")
        self.hub.play_words = {"src": bad, "words": None}
        self.assertIsNone(play.game_words(self.hub))


LIB = os.path.join(HERE, "..", "..", "tools", "gzreader", "tests", "lib")


def solo_side(mode, value):
    """GZreader's own record code (solo_side.lua, luajit) on `value`: its output. None without luajit."""
    if not shutil.which("luajit"):
        return None
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
        f.write("return " + lua(value))
        name = f.name
    try:
        out = subprocess.run(["luajit", os.path.join(HERE, "solo_side.lua"), PLUGIN, LIB, mode, name], capture_output=True, text=True, timeout=60)
    finally:
        os.unlink(name)
    if out.returncode != 0:
        raise AssertionError("solo_side.lua: " + out.stderr[-800:])
    return out.stdout


def seen(text):
    return dict(line.split("=", 1) for line in text.splitlines() if "=" in line)


class Solo(PlayCase):
    """The puzzles on your own: the record a person's Kindles share through the hub, played on the page."""
    BOARD = {"enabled": True, "history": [{"t": 1797000000, "k": "maze", "s": "a maze", "src": "paper"}], "stats": {"total": 4, "counts": {"maze": 4}},
             "unlocked": {}, "play": {"maze": {"title": "Animals", "done": {"maze": True}}},
             "wordguess": {"played": 3, "wins": 2, "run": 1, "best_run": 2, "game": {"answer": "CRANE", "guesses": ["SLATE"]}}}

    def enrolled(self):
        _s, joined = self.enrol()
        return joined["token"]

    def checkin(self, token, **body):
        return Client(self.port, self.hub.config.prefix).api("/api/v1/checkin", body, token)[1]

    def test_the_shape_is_the_kindles(self):
        sent = solo_side("pack", self.BOARD)
        if sent is None:
            self.skipTest("no luajit")
        doc = json.loads(sent)
        self.assertEqual(doc["data"], solo.pack(self.BOARD))  # (packed here exactly as the Kindle packs it)
        self.assertEqual(solo.unpack(doc["data"]), self.BOARD)

    def test_five_letters_from_the_kindle_to_the_page_and_back(self):
        token = self.enrolled()
        sent = solo_side("pack", self.BOARD)
        if sent is None:
            sent = json.dumps({"v": 1, "data": solo.pack(self.BOARD)})
        answer = self.checkin(token, state={"games": {"rev": 0, "value": json.loads(sent)}})
        self.assertEqual(answer["state"]["games"], {"rev": 1})
        # the page has the game the Kindle has going
        status, state = self.will.ask("/play/api/solo/wordguess")
        self.assertEqual(status, 200)
        self.assertEqual([g["word"] for g in state["game"]["guesses"]], ["SLATE"])
        self.assertEqual((state["game"]["guesses"][0]["marks"], state["game"]["answer"], state["played"]), ("..g.g", None, 3))
        rooms = self.will.ask("/play/api/solo")[1]
        self.assertEqual([(p["kind"], p["going"]) for p in rooms["groups"][0]["puzzles"]][0], ("wordguess", True))
        # a guess that isn't five letters; one that wins
        self.assertEqual(self.will.ask("/play/api/solo/wordguess/guess", {"word": "abc"})[1]["error"], "short")
        status, state = self.will.ask("/play/api/solo/wordguess/guess", {"word": "crane"})
        self.assertEqual(status, 200, state)
        self.assertEqual((state["game"]["over"], state["game"]["won"], state["game"]["answer"], state["wins"], state["run"]), (True, True, "CRANE", 3, 2))
        self.assertEqual(self.will.ask("/play/api/solo/wordguess/guess", {"word": "slate"})[1]["error"], "over")
        # the Kindle checks in with nothing changed there: it's given the hub's record, and its own code takes it
        answer = self.checkin(token, state={"games": {"rev": 1}})
        self.assertEqual(answer["state"]["games"]["rev"], 2)
        took = solo_side("take", {"doc": answer["state"]["games"]["value"], "games": self.BOARD})
        if took is None:
            self.skipTest("no luajit")
        took = seen(took)
        self.assertEqual((took["wordguess.over"], took["wordguess.won"], took["wordguess.guesses"], took["wordguess.wins"]), ("true", "true", "SLATE,CRANE", "3"))
        self.assertEqual(took["wordguess.marks"], "ggggg")
        self.assertEqual((took["total"], took["history1"], took["history2"]), ("5", "wordguess|CRANE, in 2|paper", "maze|a maze|paper"))
        self.assertEqual((took["first"], took["enabled"]), ("true", "true"))  # (an achievement won from the totals taken)
        # a new one, dealt from Five Letters' own words
        state = self.will.ask("/play/api/solo/wordguess/new", {})[1]
        self.assertEqual((state["game"]["guesses"], state["game"]["over"], state["played"]), ([], False, 4))
        games, _rev = solo.read(self.hub.db, self.will_id)
        self.assertIn(games["wordguess"]["game"]["answer"], solo.data()["five_letters"])

    def test_a_kindle_that_changed_it_too_puts_the_two_together(self):
        token = self.enrolled()
        self.checkin(token, state={"games": {"rev": 0, "value": {"v": 1, "data": solo.pack(self.BOARD)}}})
        self.will.ask("/play/api/solo/wordguess/guess", {"word": "crane"})
        mine = dict(self.BOARD, stats={"total": 5, "counts": {"maze": 5}})
        answer = self.checkin(token, state={"games": {"rev": 1, "value": {"v": 1, "data": solo.pack(mine)}}})
        self.assertTrue(answer["state"]["games"]["conflict"])  # (the Kindle puts the two together: Sync.mergeGames)

    def test_groups_of_four(self):
        game = {"words": ["A%d" % i for i in range(16)], "groups": [{"title": "T%d" % g, "words": ["A%d" % (g * 4 + i) for i in range(4)]} for g in range(4)],
                "found": [], "mistakes": 0}
        solo.change(self.hub.db, self.will_id, lambda games: (None, games.update(groups={"played": 1, "game": game}) or True))
        state = self.will.ask("/play/api/solo/groups")[1]
        self.assertEqual((len(state["game"]["left"]), state["game"]["allowed"]), (16, 4))
        self.assertEqual(self.will.ask("/play/api/solo/groups/submit", {"words": ["A0", "A1", "A2"]})[1]["error"], "four")
        status, state = self.will.ask("/play/api/solo/groups/submit", {"words": ["A0", "A1", "A2", "A4"]})
        self.assertEqual((status, state["result"], state["game"]["mistakes"]), (200, {"wrong": True, "close": True}, 1))
        self.assertEqual(self.will.ask("/play/api/solo/groups/submit", {"words": ["A4", "A1", "A2", "A0"]})[1]["error"], "again")
        for g in range(4):
            state = self.will.ask("/play/api/solo/groups/submit", {"words": ["A%d" % (g * 4 + i) for i in range(4)]})[1]
        self.assertEqual((state["game"]["over"], state["game"]["won"], state["wins"]), (True, True, 1))
        games, _rev = solo.read(self.hub.db, self.will_id)
        self.assertEqual(games["history"][0]["s"], "1 mistake")
        # a new one: four themes, four words each
        state = self.will.ask("/play/api/solo/groups/new", {})[1]
        self.assertEqual(len(state["game"]["left"]), 16)
        games, _rev = solo.read(self.hub.db, self.will_id)
        titles = {t["title"]: {w for w, _c in t["words"]} for t in solo.data()["themes"]}
        for group in games["groups"]["game"]["groups"]:
            self.assertTrue(set(group["words"]) <= titles[group["title"]])

    def test_spelling_hive_and_letter_square(self):
        self.hub.play_words = {"words": frozenset(["cat", "tea", "ate", "ear", "rat"]), "src": None, "easy": [], "hard": []}
        hive = {"letters": "aeglnrt", "words": ["angle", "large", "triangle", "great", "grant"], "found": [], "score": 0, "total": 48}
        square = {"sides": ["cat", "ore", "nsl", "pid"], "words": [], "answer": ["x", "y"]}
        solo.change(self.hub.db, self.will_id, lambda games: (None, games.update(hive={"played": 1, "game": hive}, square={"played": 1, "game": square}) or True))
        self.assertEqual(self.will.ask("/play/api/solo/hive/word", {"word": "tree"})[1]["error"], "hive_centre")
        self.assertEqual(self.will.ask("/play/api/solo/hive/word", {"word": "angels"})[1]["error"], "hive_letters")
        status, state = self.will.ask("/play/api/solo/hive/word", {"word": "triangle"})
        self.assertEqual(state["error"], "hive_letters")  # (an I: not in this hive)
        status, state = self.will.ask("/play/api/solo/hive/word", {"word": "angle"})
        self.assertEqual((status, state["game"]["score"], state["result"]["points"]), (200, 5, 5))
        self.assertEqual(self.will.ask("/play/api/solo/hive/word", {"word": "angle"})[1]["error"], "hive_found")
        # Letter Square: CAT then TEA isn't allowed (two letters from a side in a row), ...
        self.assertEqual(self.will.ask("/play/api/solo/square/word", {"word": "cat"})[1]["error"], "square_side")
        self.assertEqual(self.will.ask("/play/api/solo/square/word", {"word": "xyz"})[1]["error"], "square_letters")
        status, state = self.will.ask("/play/api/solo/square/new", {})
        self.assertEqual(state["error"], "lists")  # (no everyday words to make one from)

    def test_new_hives_and_squares_from_the_word_lists(self):
        words = ["ankle", "bank", "blanket", "jackpot", "lake", "tank", "thinly"]
        self.hub.play_words = {"words": frozenset(words), "text": "\n".join(words) + "\n", "src": None,
                               "easy": [("BLANKET", "a cover"), ("JACKPOT", "a big win"), ("THINLY", "not thickly")], "hard": [("BLANKET", "a cover")]}
        status, state = self.will.ask("/play/api/solo/hive/new", {})
        self.assertEqual(status, 200, state)
        self.assertEqual(sorted(state["game"]["letters"]), sorted("abeklnt"))
        self.assertEqual(state["game"]["count"], len([w for w in words if set(w) <= set("abeklnt") and len(w) >= 4 and state["game"]["letters"][0] in w]))
        status, state = self.will.ask("/play/api/solo/hive/word", {"word": "blanket"})
        self.assertEqual((state["result"]["pangram"], state["result"]["points"]), (True, 14))
        # (Brilliant: the hive's finished for the board)
        self.assertTrue(state["game"]["over"] or state["game"]["score"] < state["game"]["goal"])
        status, state = self.will.ask("/play/api/solo/square/new", {})
        self.assertEqual(status, 200, state)
        self.assertEqual(sorted("".join(state["game"]["sides"])), sorted(set("jackpotthinly")))
        state = self.will.ask("/play/api/solo/square/word", {"word": "jackpot"})[1]
        self.assertEqual(state["game"]["start"], "t")
        self.assertEqual(self.will.ask("/play/api/solo/square/word", {"word": "lake"})[1]["error"], "square_start")
        state = self.will.ask("/play/api/solo/square/word", {"word": "thinly"})[1]
        self.assertEqual((state["game"]["over"], state["game"]["won"], state["result"]), (True, True, {"left": 0, "won": True}))
        games, _rev = solo.read(self.hub.db, self.will_id)
        self.assertEqual((games["history"][0]["s"], games["stats"]["square_two"]), ("in 2 words", 1))

    def test_the_lists_are_gzreaders(self):
        """play_data.json is what tools/gzreader/make_hub_play_data.py reads from the plugin now."""
        if not shutil.which("luajit"):
            self.skipTest("no luajit")
        sys.path.insert(0, os.path.join(HERE, "..", "..", "tools", "gzreader"))
        import make_hub_play_data
        self.assertEqual(make_hub_play_data.dump(), solo.data(), "run tools/gzreader/make_hub_play_data.py")


if __name__ == "__main__":
    unittest.main(verbosity=1)
