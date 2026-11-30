-- The game board's dictionary themes (gzreader_gamewords.lua's W.dictionary,
-- Board.dictionarySet, Board.mixSet): the crossword's Choose a theme has
-- "A bit of everything" and "The dictionary…"; the dictionary's two lists;
-- everyday words chosen: the crossword opens, its clues definitions.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh game_dictionary.lua <out>
-- Checks in <out>/game_dictionary-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function top() return UIM()._window_stack[#UIM()._window_stack].widget end
local function button(dialog, text)
    for _i, row in ipairs(dialog and dialog.buttons or {}) do
        for _j, b in ipairs(row) do
            if tostring(b.text):find(text, 1, true) then return b end
        end
    end
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    E.board = require("gzreader_gameboardscreen").show(p)
end, after = 5 })
add({ fn = function(E)
    for _i, c in ipairs(E.board.cards) do if c.kind == "cross" then c.run() end end
end, after = 3 })
add({ fn = function(E)
    local b = button(top(), "Theme…")
    check(E, b ~= nil, "the crossword pressed: its menu, with Theme…")
    if b then b.callback() end
end, after = 4 })
add({ shot = "dictionary-1-themes" })
add({ fn = function(E)
    local d = top()
    local row = button(d, "The dictionary")
    check(E, row ~= nil and button(d, "A bit of everything") ~= nil, "Theme…: Choose a theme has A bit of everything, The dictionary…")
    if row then row.callback() end
end, after = 4 })
add({ shot = "dictionary-2-levels" })
add({ fn = function(E)
    local d = top()
    local easy, hard = button(d, "Everyday words"), button(d, "Harder words")
    check(E, easy ~= nil and hard ~= nil, "The dictionary…: Everyday words, Harder words")
    if easy then easy.callback() end
end, after = 5 })
add({ shot = "dictionary-3-board" })
add({ fn = function(E)
    local B = require("gzreader_gameboard")
    local set = B.playing(plugin(), "cross")
    local pg = require("gzreader_puzzlescreen").instance
    check(E, set and set.src.kind == "dictionary" and set.src.id == "easy" and #set.entries == B.DICTIONARY_WORDS and pg and pg.kind == "cross" and pg.set == set,
        "everyday words chosen: the crossword opens on them (" .. tostring(set and set.title) .. ", " .. #(set and set.entries or {}) .. " words)")
end, after = 5 })
add({ shot = "dictionary-4-crossword" })
add({ fn = function(E)
    local Pz = require("gzreader_puzzles")
    local B = require("gzreader_gameboard")
    local set = B.playing(plugin(), "cross")
    local cw = Pz.dayCross(Pz.forSet(plugin(), set))
    local theirs = {}
    for _i, e in ipairs(set.entries) do theirs[e.word] = e.clue end
    local ok = cw and #cw.words >= 4
    for _i, w in ipairs(cw and cw.words or {}) do if theirs[w.word] ~= w.clue then ok = false end end
    check(E, ok, "its crossword: the dictionary's words, their definitions the clues (" .. (cw and #cw.words or 0) .. ")")
    local f = io.open(E.out .. "/game_dictionary-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
