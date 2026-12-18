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
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from test_hub import Client, HubCase  # noqa: E402
from gzhub import play  # noqa: E402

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


def kindle_sees(kind, me, game, events):
    """What GZreader's room code shows `me` after these events: {name: value}, and the lines. None without luajit."""
    if not shutil.which("luajit"):
        return None
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
        f.write("return " + lua({"kind": kind, "me": me, "game": game, "events": events}))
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
        self.assertIn('class="tab on" href="/play"', text)
        self.assertIn('href="/play"', self.will.get("/games")[1])  # (the tab is on every page)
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


if __name__ == "__main__":
    unittest.main(verbosity=1)
