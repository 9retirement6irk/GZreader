-- Hangman and Battleship on the game board (gzreader_hangman.lua,
-- gzreader_battleship.lua and their screens): the board with eleven cards
-- in three rows of four; Hangman: a letter in the word, one that isn't (a
-- part of the figure), the word finished; Battleship: both seas, Move my
-- fleet, a shot and the computer's answer, a ship sunk, the game won.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh hangman_battleship.lua <out>
-- Checks in <out>/hangman-battleship-checks.txt.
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
local function cardOf(board, kind)
    for _i, c in ipairs(board.cards) do if c.kind == kind then return c end end
end
local function H() return require("gzreader_hangman") end
local function B() return require("gzreader_battleship") end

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
add({ shot = "hb-1-board" })
add({ fn = function(E)
    local b = E.board
    local hang, ship, cross, bingo, mahjong = cardOf(b, "hangman"), cardOf(b, "battleship"), cardOf(b, "cross"), cardOf(b, "bingo"), cardOf(b, "mahjong")
    local inside, named = true, true
    for _i, c in ipairs(b.cards) do
        if c.x < 0 or c.x + c.w > b.dimen.w or c.h < 40 then inside = false end
        if c.name:getSize().w > c.w then named = false end
    end
    check(E, #b.cards == 12 and hang and ship and hang.y == mahjong.y and ship.y == mahjong.y and ship.x > hang.x and bingo.y > cross.y and mahjong.y > bingo.y and inside and named,
        "the board's first page: twelve game cards in rows of four, Hangman and Battleship in the third; every name fits its card")
    hang.run()
    check(E, pickRow("New game on my own"), "Hangman's card pressed: the menu, with New game on my own")
end, after = 4 })
add({ shot = "hb-2-hangman" })
add({ fn = function(E)
    local h = require("gzreader_hangmanscreen").instance
    E.hang = h
    local k = select(2, H().state(plugin()))
    check(E, h ~= nil and h.L.fits and k.g.misses == 0 and #k.g.tried == 0 and k.hint ~= nil, "Hangman: it fits the screen; a word of " .. #k.word .. " letters from the theme " .. tostring(k.hint))
    -- a letter in the word, and one that isn't
    local inw = k.word:sub(1, 1)
    local out
    for i = 1, 26 do local l = string.char(64 + i); if not k.word:find(l, 1, true) then out = l; break end end
    local function press(letter)
        local i = letter:byte() - 64
        if h.keys then
            h.cur, h.zone = i, "letters"
            h:onHmPress()
        else
            local kb = h.L.keys
            h:onHmTap(nil, { pos = { x = h.dimen.x + kb.x + ((i - 1) % 7) * kb.c + math.floor(kb.c / 2), y = h.dimen.y + kb.y + math.floor((i - 1) / 7) * kb.c + math.floor(kb.c / 2) } })
        end
    end
    E.press = press
    press(inw)
    press(out)
    check(E, k.g.show:sub(1, 1) == inw and k.g.misses == 1 and H().wrong(k.g) == out and (h.lines[1] or ""):find("not in the word", 1, true),
        (h.keys and "Press" or "a tap") .. " on " .. inw .. ": shown; on " .. out .. ": a part of the figure (" .. tostring(h.lines[1]) .. ")")
end, after = 3 })
add({ shot = "hb-3-hangman-guessed" })
add({ fn = function(E)
    local h = E.hang
    local k = select(2, H().state(plugin()))
    if h.keys then
        -- (a Kindle with a keyboard: the letter's own key)
        h:onHmLetter(k.word:sub(2, 2))
        check(E, k.g.show:sub(2, 2) == k.word:sub(2, 2), "a letter's own key guesses it")
    end
    local seen = {}
    for ch in k.word:gmatch(".") do if not seen[ch] and not H().wasTried(k.g, ch) then seen[ch] = true; E.press(ch) end end
    check(E, k.g.over and k.g.won and (h.lines[1] or ""):find("You got it", 1, true) ~= nil and plugin().store.games.history[1].k == "hangman",
        "every letter: won, and in the board's history (" .. tostring(h.lines[1]) .. ")")
end, after = 3 })
add({ shot = "hb-4-hangman-won" })
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
    E.hang:onHmClose()
end, after = 3 })
add({ fn = function(E)
    cardOf(E.board, "battleship").run()
    check(E, pickRow("New game vs computer"), "Battleship's card pressed: the menu, with New game vs computer")
end, after = 4 })
add({ shot = "hb-5-battleship" })
add({ fn = function(E)
    local h = require("gzreader_battleshipscreen").instance
    E.ship = h
    local g = select(2, B().state(plugin()))
    local before = B().keep(g.mine)
    h:run({ button = "shuffle" })
    g = select(2, B().state(plugin()))
    local same = true
    for key, id in pairs(B().keep(g.mine)) do if before[key] ~= id then same = false end end
    check(E, h ~= nil and h.L.fits and #h.ids == 3 and not same, "Battleship: it fits the screen; Move my fleet puts your ships somewhere else")
    local function fire(cell)
        if h.keys then
            h.cur, h.zone = cell, "sea"
            h:onBsPress()
        else
            local sea = h.L.sea
            h:onBsTap(nil, { pos = { x = h.dimen.x + sea.x + ((cell - 1) % 10) * sea.c + math.floor(sea.c / 2), y = h.dimen.y + sea.y + math.floor((cell - 1) / 10) * sea.c + math.floor(sea.c / 2) } })
        end
    end
    E.fire = fire
    local theirs = B().lookup(g.theirs)
    local water
    for c = 1, 100 do if not theirs[c] then water = c; break end end
    fire(water)
    -- a whole ship: its Destroyer
    for _i, ship in ipairs(g.theirs) do if ship.id == 5 then for _j, c in ipairs(ship.cells) do fire(c) end end end
    check(E, B().shot(g.out, water) == "miss" and B().isSunk(g.out, 5) and g.back.count == 3 and #h.ids == 2 and (h.lines[1] or ""):find("You sank its Destroyer", 1, true),
        (h.keys and "Press" or "a tap") .. " on a square: a miss; its Destroyer's two squares: sunk; the computer fired back each time (" .. tostring(h.lines[1]) .. ")")
end, after = 3 })
add({ shot = "hb-6-battleship-sunk" })
add({ fn = function(E)
    local h = E.ship
    local g = select(2, B().state(plugin()))
    for c, _id in pairs(B().lookup(g.theirs)) do if not g.over and not B().shot(g.out, c) then E.fire(c) end end
    check(E, g.over and (g.winner == B().YOU and plugin().store.games.history[1].k == "battleship" or g.winner == B().COMPUTER) and #h.lines > 0,
        "to the end: " .. tostring(h.lines[#h.lines]))
end, after = 3 })
add({ shot = "hb-7-battleship-over" })
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
    E.ship:onBsClose()
end, after = 3 })
add({ shot = "hb-8-board-after" })
add({ fn = function(E)
    local out = io.open(E.out .. "/hangman-battleship-checks.txt", "w")
    out:write(table.concat(checks, "\n") .. "\n")
    out:close()
end })
return s
