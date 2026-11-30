-- Word Tiles on the game board (gzreader_wordtiles.lua, gzreader_wordtilesscreen.lua):
-- its card (the eighth game), the table (the board with its bonus squares,
-- the scores, your rack), a word laid tile by tile (touch: taps on the rack
-- and the board; keys: the 5-way and Press) with what it would score, a tile
-- taken back, a word not in the list refused, the word played and the
-- computer's answer, a swap, the rules.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh wordtiles.lua <out>
-- Checks in <out>/wordtiles-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function WT() return require("gzreader_wordtiles") end
local function game() return select(2, WT().state(plugin())) end
local function tbl() return require("gzreader_wordtilesscreen").instance end
local function cardOf(board, kind)
    for _i, c in ipairs(board.cards) do if c.kind == kind then return c end end
end
-- (the rack tile with letter l, not yet laid)
local function rackIndex(h, l)
    local used = h:usedTray()
    for k, have in ipairs(h.tray) do if have == l and not used[k] then return k end end
end
-- (tap a rack tile, then a square: as a finger would)
local function tapAt(h, x, y) h:onWtTap(nil, { pos = { x = h.dimen.x + x, y = h.dimen.y + y } }) end
local function lay(h, l, r, c)
    local k = rackIndex(h, l)
    if not k then return false end
    if h.touch then
        local t = h.L.rack[k]
        tapAt(h, t.x + math.floor(t.w / 2), t.y + math.floor(t.h / 2))
        local B = h.L.board
        tapAt(h, B.x + (c - 1) * h.L.cell + math.floor(h.L.cell / 2), B.y + (r - 1) * h.L.cell + math.floor(h.L.cell / 2))
    else
        -- (keys: down to the rack, along to the tile, Press; up to the square, Press)
        local f = h.focus
        f.zone, f.k = "rack", k
        h:onWtPress()
        f.zone, f.r, f.c = "board", r, c
        h:onWtPress()
    end
    return true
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
add({ shot = "wordtiles-1-board" })
add({ fn = function(E)
    local b = E.board
    local card, mancala = cardOf(b, "wordtiles"), cardOf(b, "mancala")
    check(E, card ~= nil and #b.cards == 8 and card.y == mancala.y and card.x > mancala.x, "the board: Word Tiles the eighth card, after Mancala")
    -- (a known rack for the tour: WORDS and two more)
    card.run()
    -- (New game vs computer, then a known rack for the tour: WORDS and two more)
    local st = UIM()._window_stack
    for _r, row in ipairs(st[#st].widget.buttons or {}) do for _c, bt in ipairs(row) do if bt.text == "New game vs computer" then bt.callback() end end end
    local h = tbl()
    local g = game()
    g.racks[1], g.turn = "WORDSEQ", 1
    if h then h.tray, h.rack_seen = {}, nil; h:sync(); h:redraw(true) end
end, after = 5 })
add({ shot = "wordtiles-2-table" })
add({ fn = function(E)
    local h = tbl()
    check(E, h ~= nil and h.L.fits and #h.tray == 7 and game().board == WT().EMPTY, "New game vs computer: it fits the screen, seven tiles on your rack, an empty board")
    -- W O R D S across the star
    local ok = lay(h, "W", 8, 6) and lay(h, "O", 8, 7) and lay(h, "R", 8, 8) and lay(h, "D", 8, 9) and lay(h, "S", 8, 10)
    check(E, ok and #h:laid() == 5 and h:preview() ~= nil and h:buttonLabel("play") == "Play · " .. h:preview(),
        (h.touch and "taps" or "Press") .. ": WORDS laid across the star; Play says what it scores (" .. h:buttonLabel("play") .. ")")
end, after = 3 })
add({ shot = "wordtiles-3-laid" })
add({ fn = function(E)
    local h = tbl()
    -- one taken back and laid again
    h:square(WT().at(8, 10))
    local back = #h:laid() == 4
    lay(h, "S", 8, 10)
    check(E, back and #h:laid() == 5, "a laid tile pressed again goes back to the rack")
    h:play()
    local g = game()
    local said = table.concat(h.lines, " ")
    check(E, g.board:sub(WT().at(8, 6), WT().at(8, 10)) == "WORDS" and g.scores[1] > 0 and said:find("You played WORDS for", 1, true) ~= nil and #g.racks[1] == 7,
        "Play: WORDS on the board, scored, the rack filled again (" .. said .. ")")
end, after = 2 })
add({ wait = 8 })
add({ shot = "wordtiles-4-answered" })
add({ fn = function(E)
    local h = tbl()
    local g = game()
    local said = table.concat(h.lines, " ")
    check(E, g.turn == 1 and (said:find("The computer played", 1, true) or said:find("The computer swapped", 1, true) or said:find("The computer passed", 1, true)) ~= nil and not h.thinking,
        "the computer has answered: " .. said)
    -- a word that isn't in the list
    g.racks[1] = "QXZJVKE"
    h.rack_seen = nil
    h:sync()
    local free
    for c = 1, 15 do if g.board:sub(WT().at(7, c), WT().at(7, c)) == "." and g.board:sub(WT().at(8, c), WT().at(8, c)) ~= "." then free = c; break end end
    lay(h, "Q", 7, free or 8)
    lay(h, "X", 7, (free or 8) + 1)
    h:play()
    check(E, h.note:find("isn't in the word list", 1, true) or h.note:find("Join your tiles", 1, true) or h.note:find("no gaps", 1, true) or h.note:find("square has", 1, true),
        "tiles that make no word: refused, and said (" .. tostring(h.note) .. ")")
    h:clear()
end, after = 3 })
add({ shot = "wordtiles-5-refused" })
add({ fn = function(E)
    local h = tbl()
    h:startSwap()
    h:rackTile(1); h:rackTile(2)
    check(E, h.swapping and h:buttonLabel("swapgo") == "Swap 2", "Swap: two tiles chosen to swap")
end, after = 2 })
add({ shot = "wordtiles-6-swap" })
add({ fn = function(E)
    local h = tbl()
    h:swapGo()
    local said = table.concat(h.lines, " ")
    check(E, said:find("You swapped 2 tiles.", 1, true) ~= nil and #game().racks[1] == 7, "swapped: two new tiles, the computer's turn (" .. said .. ")")
end, after = 8 })
add({ fn = function(E) tbl():rules() end, after = 2 })
add({ shot = "wordtiles-7-rules" })
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    check(E, tostring(top.title):find("Word Tiles", 1, true) ~= nil, "the rules")
    UIM():close(top)
    local f = io.open(E.out .. "/wordtiles-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
