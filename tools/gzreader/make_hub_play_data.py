#!/usr/bin/env python3
"""The game data the hub's Play tab needs from GZreader itself (hub/gzhub/play_data.json): Five Letters' hidden words
(gzreader_wordguess.lua), the game board's themes (gzreader_gamewords.lua), the puzzles' own words and clues
(gzreader_puzzles.lua), the levels (gzreader_gamelevel.lua), the trophies (gzreader_gameboard.lua), Triangles'
pictures (gzreader_triangles.lua) and Mahjong's layouts (gzreader_mahjong.lua), read with luajit from the plugin so
the hub deals from the same lists as the Kindles. Run it again when either changes; hub/tests/test_play.py checks
the file still matches.

    python3 tools/gzreader/make_hub_play_data.py            (writes hub/gzhub/play_data.json)
    python3 tools/gzreader/make_hub_play_data.py --print    (prints it)
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
PLUGIN = os.path.join(ROOT, "plugins", "gzreader.koplugin")
OUT = os.path.join(ROOT, "hub", "gzhub", "play_data.json")
LIB = os.path.join(ROOT, "tools", "gzreader", "tests", "lib")

DUMP = r"""
package.path = arg[1] .. "/?.lua;" .. arg[2] .. "/?.lua;" .. package.path
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
package.loaded["gzreader_log"] = setmetatable({}, { __index = function() return function() end end })
local dk = require("dkjson")
local function list(t) return setmetatable(t, { __jsontype = "array" }) end
local out = {}
-- Five Letters' hidden words (gzreader_wordguess.lua)
out.five_letters = list(require("gzreader_wordguess").words())
-- the board's themes (gzreader_gamewords.lua)
out.themes = list({})
for _i, t in ipairs(require("gzreader_gamewords").THEMES) do
    local ws = list({})
    for _j, pair in ipairs(t.words) do ws[#ws + 1] = list({ pair[1], pair[2] }) end
    out.themes[#out.themes + 1] = { id = t.id, title = t.title, season = t.season == true, words = ws, months = t.months and list(t.months) or nil }
end
-- the puzzles' own words and clues (gzreader_puzzles.lua), for a set with too few of its own
local Pz = require("gzreader_puzzles")
out.puzzle_words = list({})
for _i, w in ipairs(Pz.WORD_LIST) do out.puzzle_words[#out.puzzle_words + 1] = w end
out.clues = Pz.CLUES
-- how hard each level is (gzreader_gamelevel.lua)
out.levels = require("gzreader_gamelevel").SPEC
out.cats = list(require("gzreader_cats").faces)
out.cat_palette = list(require("gzreader_cats").palette)
-- the trophies (gzreader_gameboard.lua's ACHIEVEMENTS, without their tests)
out.trophies = list({})
local lines = {}
for line in io.lines(arg[1] .. "/gzreader_gameboard.lua") do lines[#lines + 1] = line end
for _i, a in ipairs(require("gzreader_gameboard").ACHIEVEMENTS) do
    -- (its test's line of source: the Python side reads the rule from it)
    local at = debug.getinfo(a.test, "S").linedefined
    out.trophies[#out.trophies + 1] = { id = a.id, group = a.group, title = a.title, text = a.text, need = a.need, have = a.have, test = lines[at] }
end
-- Triangles' pictures and colours (gzreader_triangles.lua)
local Tr = require("gzreader_triangles")
out.triangles = list({})
for _i, p in ipairs(Tr.PICTURES) do
    local tris = list({})
    for _j, t in ipairs(p.tris) do tris[#tris + 1] = list({ t[1], t[2], t[3], t[4], t[5], t[6], t[7] }) end
    out.triangles[#out.triangles + 1] = { id = p.id, title = p.title, tris = tris }
end
out.triangle_colours = {}
for name, c in pairs(Tr.COLOURS) do out.triangle_colours[name] = list({ c[1], c[2] }) end
-- Mahjong's layouts (gzreader_mahjong.lua)
out.mahjong_layouts = list({})
for _i, l in ipairs(require("gzreader_mahjong").LAYOUTS) do
    local layers = list({})
    for _j, rows in ipairs(l.layers) do local r = list({}); for _k, row in ipairs(rows) do r[#r + 1] = row end; layers[#layers + 1] = r end
    out.mahjong_layouts[#out.mahjong_layouts + 1] = { id = l.id, layers = layers }
end
io.write(dk.encode(out))
"""


TERM = re.compile(r"\(s\.(counts\.)?([a-z_0-9]+) or 0\)|count\(s\.([a-z_0-9]+)\)|Board\.streak\(s\.days, today\)")


def rule(test):
    """A trophy's test (its line of Lua) as a rule the hub can apply to the same totals: {"sum": [terms], "at": n}, a
    term "total", "counts.<game>", "<stat>", "count:<table>" or "streak"; None for a test of another shape (the hub
    then shows it only once a Kindle has given it)."""
    found = re.search(r"test = function\(s(?:, today)?\) return (.+?) >= (\d+) end", test or "")
    if not found:
        return None
    terms = []
    for part in found.group(1).split(" + "):
        m = TERM.fullmatch(part.strip())
        if not m:
            return None
        terms.append(("counts." + m.group(2) if m.group(1) else m.group(2)) if m.group(2) else ("count:" + m.group(3)) if m.group(3) else "streak")
    return {"sum": terms, "at": int(found.group(2))}


def dump():
    out = subprocess.run(["luajit", "-", PLUGIN, LIB], input=DUMP, capture_output=True, text=True, timeout=60)
    if out.returncode != 0:
        raise SystemExit("luajit: " + out.stderr)
    data = json.loads(out.stdout)
    for a in data["trophies"]:
        a["rule"] = rule(a.pop("test", None))
    return data


def main():
    data = dump()
    text = json.dumps(data, indent=1, ensure_ascii=False) + "\n"
    if "--print" in sys.argv:
        sys.stdout.write(text)
        return 0
    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write(text)
    print("%s: %d hidden words, %d themes, %d puzzle words, %d trophies, %d pictures" % (
        os.path.relpath(OUT, ROOT), len(data["five_letters"]), len(data["themes"]), len(data["puzzle_words"]), len(data["trophies"]), len(data["triangles"])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
