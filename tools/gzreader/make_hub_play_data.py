#!/usr/bin/env python3
"""The game data the hub's Play tab needs from GZreader itself (hub/gzhub/play_data.json): Five Letters' hidden words
(gzreader_wordguess.lua) and the game board's themes (gzreader_gamewords.lua), read with luajit from the plugin so
the hub deals from the same lists as the Kindles. Run it again when either changes; hub/tests/test_play.py checks
the file still matches.

    python3 tools/gzreader/make_hub_play_data.py            (writes hub/gzhub/play_data.json)
    python3 tools/gzreader/make_hub_play_data.py --print    (prints it)
"""
import json
import os
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
PLUGIN = os.path.join(ROOT, "plugins", "gzreader.koplugin")
OUT = os.path.join(ROOT, "hub", "gzhub", "play_data.json")

DUMP = r"""
package.path = arg[1] .. "/?.lua;" .. package.path
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
local function q(s) return '"' .. s:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"' end
local G = require("gzreader_wordguess")
local words = G.words()
local out = {}
for _i, w in ipairs(words) do out[#out + 1] = q(w) end
io.write('{"five_letters": [', table.concat(out, ", "), '], "themes": [')
local themes = {}
for _i, t in ipairs(require("gzreader_gamewords").THEMES) do
    local ws = {}
    for _j, pair in ipairs(t.words) do ws[#ws + 1] = "[" .. q(pair[1]) .. ", " .. q(pair[2]) .. "]" end
    themes[#themes + 1] = '{"id": ' .. q(t.id) .. ', "title": ' .. q(t.title) .. ', "season": ' .. tostring(t.season == true) .. ', "words": [' .. table.concat(ws, ", ") .. "]}"
end
io.write(table.concat(themes, ", "), "]}")
"""


def dump():
    out = subprocess.run(["luajit", "-", PLUGIN], input=DUMP, capture_output=True, text=True, timeout=60)
    if out.returncode != 0:
        raise SystemExit("luajit: " + out.stderr)
    return json.loads(out.stdout)


def main():
    data = dump()
    text = json.dumps(data, indent=1, ensure_ascii=False) + "\n"
    if "--print" in sys.argv:
        sys.stdout.write(text)
        return 0
    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write(text)
    print("%s: %d hidden words, %d themes" % (os.path.relpath(OUT, ROOT), len(data["five_letters"]), len(data["themes"])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
