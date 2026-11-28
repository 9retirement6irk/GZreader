-- Mosaic on the game board (gzreader_mosaic.lua, gzreader_mosaicscreen.lua):
-- its card on the board (the last of the games, after the maze and bingo;
-- the paper's section has only its two word puzzles), the table (five
-- trays, the middle, the computer's board and yours), tiles taken and laid
-- (by touch: taps at their places; by keys: the 5-way), the computer's
-- answer in words, a row refused, the rules, a game played to its end,
-- New game.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh mosaic.lua <out>
-- Checks in <out>/mosaic-checks.txt.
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
local function game() return select(2, require("gzreader_mosaic").state(plugin())) end
local function tap(h, it)
    return h:onMoTap(nil, { pos = { x = h.dimen.x + it.x + math.floor(it.w / 2), y = h.dimen.y + it.y + math.floor(it.h / 2) } })
end
local function rowItem(h, row)
    for _i, it in ipairs(h.items) do if it.row == row then return it end end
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
add({ shot = "mosaic-1-board" })
add({ fn = function(E)
    local b = E.board
    local card, bingo
    for _i, c in ipairs(b and b.cards or {}) do
        if c.kind == "mosaic" then card = c end
        if c.kind == "bingo" then bingo = c end
    end
    check(E, card ~= nil and bingo ~= nil and #b.cards == 9 and card.y == bingo.y and card.x > bingo.x and card.w == bingo.w
        and card.x + card.w <= b.dimen.w, "the board: a Mosaic card, the last of the top row, after Bingo")
    local paper, games, maze, cross
    for _i, l in ipairs(b.labels) do
        if l.widget.text == "TODAY'S PAPER" then paper = l end
        if l.widget.text == "GAMES" then games = l end
    end
    for _i, c in ipairs(b.cards) do
        if c.kind == "maze" and c.row == 1 then maze = c end
        if c.kind == "cross" and c.row == 1 then cross = c end
    end
    check(E, paper and games and paper.y == games.y and maze and cross and paper.x + paper.w <= cross.x + cross.w + 1 and games.x == maze.x
        and games.x + games.w >= card.x + card.w - 1 and paper.right.text:find("of 2", 1, true) ~= nil,
        "two sections in the row: Today's paper over the word search and crossword, Games over the maze, Bingo and Mosaic")
    if card then card.run() end
end, after = 4 })
add({ shot = "mosaic-2-table" })
add({ fn = function(E)
    local h = require("gzreader_mosaicscreen").instance
    E.table = h
    local g = game()
    local tiles = 0
    for _i, it in ipairs(h and h.items or {}) do if it.src and it.src.from > 0 then tiles = tiles + 1 end end
    check(E, h ~= nil and h.L.fits and tiles == 20 and g.turn == 1 and g.round == 1, "the table opens: it fits the screen, five trays of four, your turn")
    -- take the first tray's first kind
    local first
    for _i, it in ipairs(h.items) do if it.src and it.src.from == 1 and not first then first = it end end
    E.kind = first.src.kind
    E.count = require("gzreader_mosaic").count(g, 1, E.kind)
    if h.keys then
        h:onMoPress()
    else
        tap(h, first)
    end
    check(E, h.sel and h.sel.from == 1 and h.sel.kind == E.kind and #h.order == 6 and (h.note or ""):find("now one of your rows", 1, true),
        (h.keys and "Press" or "a tap") .. " on a tray's tile: every tile of its kind there is chosen; all six places can take them")
end, after = 3 })
add({ shot = "mosaic-3-chosen" })
add({ fn = function(E)
    local h = E.table
    local g = game()
    if h.keys then
        -- (down to row 3, Press)
        h:onMoMove("s"); h:onMoMove("s")
        h:onMoPress()
    else
        tap(h, rowItem(h, 3))
    end
    local r = g.players[1].rows[3]
    local said = table.concat(h.lines, " ")
    check(E, h.sel == nil and r.kind == E.kind and r.count == math.min(3, E.count) and #g.trays[1] == 0 and g.turn == 1
        and said:find("The computer took", 1, true), "laid on row 3: the tray is empty, the computer has answered (" .. tostring(h.lines[1]) .. ")")
end, after = 3 })
add({ shot = "mosaic-4-answered" })
add({ fn = function(E)
    local h = E.table
    local g = game()
    local Mo = require("gzreader_mosaic")
    -- another kind for row 3: refused
    local other
    for _i, it in ipairs(h.items) do
        if it.src and it.first and it.src.kind ~= E.kind and not other then other = it end
    end
    local before = g.players[1].rows[3].count
    if g.players[1].rows[3].count >= 3 then
        check(E, true, "(row 3 is full already: the refusal is checked on a full row)")
    end
    h:choose(other.src)
    local can = Mo.fits(g.players[1], other.src.kind, 3)
    h:lay(3)
    check(E, not can and g.players[1].rows[3].count == before and h.sel ~= nil and (h.note == "That row holds another kind." or h.note == "That row is full."),
        "another kind for row 3: refused, and said (" .. tostring(h.note) .. "); the tiles are still chosen")
    h:choose(other.src)
    check(E, h.sel == nil, "the chosen tile again: put back")
    h:rules()
end, after = 4 })
add({ shot = "mosaic-5-rules" })
add({ fn = function(E)
    local v = top()
    check(E, v ~= E.table and tostring(v.title or ""):find("rules", 1, true) ~= nil, "Rules: the rules, in a viewer")
    UIM():close(v)
    -- play on: the computer's own choice for you, by the page
    local Mo = require("gzreader_mosaic")
    local h = E.table
    local g = game()
    local guard = 0
    while not g.over and g.round == 1 and guard < 300 do
        guard = guard + 1
        local m = Mo.choose(g)
        h:choose({ from = m.from, kind = m.kind })
        h:lay(m.row)
    end
    E.round_line = table.concat(h.lines, " ")
    check(E, g.round == 2 and E.round_line:find("Round 1: you +", 1, true) ~= nil, "the first round ended: its scoring is said (" .. E.round_line:sub(1, 90) .. ")")
end, after = 4 })
add({ shot = "mosaic-6-round-two" })
add({ fn = function(E)
    local Mo = require("gzreader_mosaic")
    local h = E.table
    local g = game()
    local guard = 0
    while not g.over and guard < 300 do
        guard = guard + 1
        local m = Mo.choose(g)
        h:choose({ from = m.from, kind = m.kind })
        h:lay(m.row)
    end
    E.over = g
    local said = table.concat(h.lines, " ")
    check(E, g.over and said:find("The game is over", 1, true) ~= nil and g.players[1].score > 0 and g.players[2].score > 0,
        "played to the end: " .. tostring(h.lines[#h.lines]))
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
end, after = 5 })
add({ shot = "mosaic-7-over" })
add({ fn = function(E)
    local p = plugin()
    local h = E.table
    local m = p.store.games.mosaic
    local hist = p.store.games.history[1]
    local won = E.over.winner == 1
    check(E, m.best == E.over.players[1].score and (won and hist and hist.k == "mosaic" and m.wins == 1 or not won and (not hist or hist.k ~= "mosaic") and (m.wins or 0) == 0),
        won and ("won: in the board's history (Mosaic · " .. tostring(hist and hist.s) .. ")") or "lost: not in the history; your best score kept")
    h:choose({ from = 1, kind = 1 })
    check(E, h.sel == nil and (h.note or ""):find("New game", 1, true) ~= nil, "over: nothing more to take, and said")
    h:newGame()
    local g = game()
    check(E, m.played == 2 and not g.over and g.round == 1 and g.turn == 1 and #h.lines >= 1, "New game: " .. tostring(h.lines[1]))
    h.sel = nil
    h:onMoClose()
end, after = 4 })
add({ shot = "mosaic-8-board-after" })
add({ fn = function(E)
    check(E, require("gzreader_mosaicscreen").instance == nil and E.board and not E.board.closed, "closed: back on the board, drawn again")
    local f = io.open(E.out .. "/mosaic-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
