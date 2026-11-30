-- Mancala on the game board (gzreader_mancala.lua, gzreader_mancalascreen.lua):
-- its card (the seventh game, in the second row), the board (two rows of
-- six pits, two stores), a pit sown (touch: a tap at its place; keys: the
-- 5-way) and the computer's answer in words, an empty pit refused, the
-- rules, the board's menu (Continue, New game vs computer), a game played to its
-- end, New game.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh mancala.lua <out>
-- Checks in <out>/mancala-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function pickRow(text)
    local st = UIM()._window_stack
    local d = st[#st] and st[#st].widget
    for _r, row in ipairs(d and d.buttons or {}) do
        for _c, b in ipairs(row) do if tostring(b.text):find(text, 1, true) == 1 then b.callback(); return true end end
    end
    return false
end
local function top() return UIM()._window_stack[#UIM()._window_stack].widget end
local function game() return select(2, require("gzreader_mancala").state(plugin())) end
local function button(dialog, text)
    for _i, row in ipairs(dialog and dialog.buttons or {}) do
        for _j, b in ipairs(row) do
            if tostring(b.text):find(text, 1, true) then return b end
        end
    end
end
local function cardOf(board, kind)
    for _i, c in ipairs(board.cards) do if c.kind == kind then return c end end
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
add({ shot = "mancala-1-board" })
add({ fn = function(E)
    local b = E.board
    local card, bingo, cross = cardOf(b, "mancala"), cardOf(b, "bingo"), cardOf(b, "cross")
    local inside = true
    for _i, c in ipairs(b.cards) do if c.x < 0 or c.x + c.w > b.dimen.w then inside = false end end
    check(E, card ~= nil and card.y == bingo.y and card.x > bingo.x and bingo.y > cross.y and card.w == cross.w and inside and #b.cards == 8,
        "the board: eight game cards in two rows, Mancala the seventh")
    card.run()
    check(E, pickRow("New game vs computer"), "its card pressed: the menu, with New game vs computer")
end, after = 4 })
add({ shot = "mancala-2-table" })
add({ fn = function(E)
    local h = require("gzreader_mancalascreen").instance
    E.table = h
    local g = game()
    check(E, h ~= nil and h.L.fits and g.turn == 1 and g.pits[1] == 4 and g.pits[7] == 0, "New game vs computer: it fits the screen, four stones a pit, your turn")
    if h.keys then
        -- (the third of your pits, Press)
        h:onMaMove("e"); h:onMaMove("e")
        h:onMaPress()
    else
        local at = h.L.pits[3]
        h:onMaTap(nil, { pos = { x = h.dimen.x + at.x + math.floor(at.d / 2), y = h.dimen.y + at.y + math.floor(at.d / 2) } })
    end
    check(E, g.pits[3] == 0 and g.pits[7] == 1 and g.turn == 1 and (h.lines[1] or ""):find("You go again", 1, true) ~= nil,
        (h.keys and "Press" or "a tap") .. " on your pit 3: sown, the last stone in your store: " .. tostring(h.lines[1]))
end, after = 3 })
add({ shot = "mancala-3-again" })
add({ fn = function(E)
    local h = E.table
    local g = game()
    h:sow(3)
    check(E, h.note == "That pit is empty." and g.turn == 1, "the empty pit again: refused, and said")
    h:sow(6)
    local said = table.concat(h.lines, " ")
    check(E, g.pits[6] == 0 and g.turn == 1 and said:find("The computer sowed", 1, true) ~= nil, "pit 6 sown: the computer has answered (" .. tostring(h.lines[1]) .. ")")
end, after = 3 })
add({ shot = "mancala-4-answered" })
add({ fn = function(E)
    E.table:rules()
end, after = 4 })
add({ shot = "mancala-5-rules" })
add({ fn = function(E)
    local v = top()
    check(E, v ~= E.table and tostring(v.title or ""):find("rules", 1, true) ~= nil, "Rules: the rules, in a viewer")
    UIM():close(v)
    E.table:onMaClose()
end, after = 4 })
add({ fn = function(E)
    local c = cardOf(E.board, "mancala")
    check(E, require("gzreader_mancalascreen").instance == nil and c.how == "started" and c.note and c.note.text == "Started", "closed: the board's card says Started")
    c.run()
end, after = 3 })
add({ shot = "mancala-6-continue" })
add({ fn = function(E)
    local d = top()
    check(E, d ~= E.board and button(d, "Continue") ~= nil and button(d, "New game vs computer") ~= nil, "its card pressed with a game going: Continue, or New game vs computer")
    button(d, "Continue").callback()
end, after = 4 })
add({ fn = function(E)
    local Ma = require("gzreader_mancala")
    local h = require("gzreader_mancalascreen").instance
    E.table = h
    local g = game()
    check(E, h ~= nil and g.pits[3] == 0 and Ma.begun(g), "Continue: the same game")
    local guard = 0
    while not g.over and guard < 200 do
        guard = guard + 1
        h:sow(Ma.choose(g))
    end
    E.over = g
    check(E, g.over and table.concat(h.lines, " "):find("The game is over", 1, true) ~= nil and g.pits[7] + g.pits[14] == 48,
        "played to the end: " .. tostring(h.lines[#h.lines]))
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
end, after = 5 })
add({ shot = "mancala-7-over" })
add({ fn = function(E)
    local p = plugin()
    local h = E.table
    local m = p.store.games.mancala
    local hist = p.store.games.history[1]
    local won = E.over.winner == 1
    check(E, m.best == E.over.pits[7] and (won and hist and hist.k == "mancala" and m.wins == 1 or not won and (not hist or hist.k ~= "mancala")),
        won and ("won: in the board's history (Mancala · " .. tostring(hist and hist.s) .. ")") or "not won: not in the history; your best kept")
    h:sow(1)
    check(E, (h.note or ""):find("New game", 1, true) ~= nil, "over: nothing more to sow, and said")
    h:newGame()
    local g = game()
    check(E, m.played == 2 and not g.over and g.turn == 1, "New game: " .. tostring(h.lines[1]))
    h:onMaClose()
    local f = io.open(E.out .. "/mancala-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 3 })
add({ shot = "mancala-8-board-after" })
return s
