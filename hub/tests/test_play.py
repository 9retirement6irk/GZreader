#!/usr/bin/env python3
"""The Play tab (gzhub/play.py): the games played on the hub's own pages, in the rooms the Kindles play in.

A real hub on a free port; two people signed in as browsers, a Kindle on the device API. Each game is played to
its end here, and GZreader's own room code (gzreader_<game>room.lua, with luajit when it's there) plays the same
events again and must see the same board: what's played in a browser is what the Kindle shows.

    python3 hub/tests/test_play.py
"""
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from test_hub import Client, HubCase  # noqa: E402
from gzhub import play, solo  # noqa: E402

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


def kindle_sees(kind, me, game, events, words_path=None):
    """What GZreader's room code shows `me` after these events: {name: value}, and the lines. None without luajit."""
    if not shutil.which("luajit"):
        return None
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
        f.write("return " + lua({"kind": kind, "me": me, "game": game, "events": events, "words_path": words_path}))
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
        self.assertNotIn("subtab", self.will.get("/play/12")[1])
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


class Bingo(PlayCase):
    def test_cards_balls_and_a_claim(self):
        game = self.will.ask("/play/api/start", {"kind": "bingo"})[1]
        gid = game["id"]
        self.assertEqual(self.hub.games.game(gid)["setup"], {"rules": 1, "deck": {"size": 75}, "draw": "any", "every": 8})
        self.assertEqual(game["status"], "Waiting for others to join…")
        self.maya.ask("/play/api/%d/join" % gid, {})
        state = self.maya.ask("/play/api/%d" % gid)[1]
        self.assertTrue(state["can_call"])
        self.assertEqual(state["status"], "Start calling when everyone's here: then a ball every 8 seconds.")
        status, state = self.maya.ask("/play/api/%d/call" % gid, {"after": state["seq"]})
        self.assertEqual((status, len(state["calls"]), state["can_call"]), (200, 1, False))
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
