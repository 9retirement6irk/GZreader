-- Checkers on a real hub (gzreader_tablegames.lua, gzreader_tablescreen.lua's
-- "board"; the hub's gzhub/tables_checkers.py): a board of eight by eight,
-- twelve pieces a side on the dark squares; a piece is pressed, then the
-- square it goes to.
-- This Kindle joins the hub as Will; Maya plays from outside (her own device
-- token, through the hub's API). The board's Tables tab has the game's card.
-- Will starts a table; Maya joins and the hub says who goes first, with the
-- dark pieces (if it's Maya, she moves a piece at the far side first). Will
-- sees his own pieces at the foot of the board whichever he has, so the tour
-- names squares as this Kindle shows them. Will picks a piece up and puts it
-- down again, then moves it; Maya's move shows here by itself, with where
-- her piece came from marked. After a few moves each Maya leaves a piece to
-- be taken: two of Will's can jump, so he must, and chooses which. That
-- piece can jump again, so it's picked up already and must. Then the rest
-- of the game is played through the hub by both, by chance, and this Kindle
-- follows it to the end: who won, and Play again.
--   bingo_hub.sh <tree>/koreader <out> [model] checkers_hub
-- Checks in <out>/checkers-hub-checks.txt. With GZ_CHECKERS_COLOUR=1 it also paints the board as a colour Kindle
-- shows it (<out>/checkers-colour.png, <out>/checkers-over-colour.png: the emulator's own screen is grey).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local COLOUR = os.getenv("GZ_CHECKERS_COLOUR") == "1"
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function HG() return require("gzreader_hubgames") end
local function Tables() return require("gzreader_tablegames") end
local function maya(method, path, body) return HG().raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function will(method, path, body) return HG().raw(HUB, plugin().store.hub.token, method, path, body) end
local function desk() return find("tablegame") end
local function target(w, key)
    for _i, t in ipairs(w and w.targets or {}) do if t.key == key then return t end end
end
-- (pressed as its player would: a tap in the middle of it; with keys, the 5-way put on it and Press)
local function press(w, key)
    local t = target(w, key)
    if not t then return false end
    if w.touch then
        w:onTbTap(nil, { pos = { x = w.dimen.x + t.x + math.floor(t.w / 2), y = w.dimen.y + t.y + math.floor(t.h / 2) } })
    else
        w.focus_key = key
        w:onTbPress()
    end
    return true
end
-- (what can be pressed on the board: the pieces that can move, and the squares the one picked up can go to, in order)
local function pressable(w, kind)
    local out = {}
    for _i, t in ipairs(w and w.targets or {}) do if t.key:match("^" .. kind .. ":%d+:%d+$") then out[#out + 1] = t.key end end
    table.sort(out)
    return table.concat(out, " ")
end
local function board(view)
    for _i, a in ipairs(type(view) == "table" and view.areas or {}) do if a.type == "board" then return a end end
end
-- (a square of the board as this Kindle shows it, rows and columns from 0)
local function at(a, r, c) return a and a.cells and a.cells[r + 1] and a.cells[r + 1][c + 1] or {} end
local function count(a, tone)
    local n, kings = 0, 0
    for r = 0, 7 do
        for c = 0, 7 do
            local cell = at(a, r, c)
            if cell.p == tone then n = n + 1; if cell.k == true then kings = kings + 1 end end
        end
    end
    return n, kings
end
-- (Maya's move, named by the squares this Kindle shows it on: the hub's own squares are the other way up when Will
-- has the light pieces)
local function mayaMoves(E, r1, c1, r2, c2)
    local function hub(r, c) if E.will_dark then return r .. c end return (7 - r) .. (7 - c) end
    return (maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "m:" .. hub(r1, c1) .. ":" .. hub(r2, c2) }))
end
-- (Will's move on this Kindle: the piece pressed, unless it's picked up already, then the square; the screen is drawn
-- in between, as it would be between two presses)
local function willMoves(w, piece, square)
    if not target(w, square) then
        if not press(w, piece) then return false end
        UIM():forceRePaint()
    end
    return press(w, square)
end
-- (the table as a colour screen shows it: painted onto a colour canvas with colour switched on, then off again)
local function colour(E, w, name)
    if not COLOUR then return end
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen, Colour = require("device").screen, require("gzreader_colour")
    local was = { Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled }
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Colour.enabled = function() return true end
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function() w:paintTo(bb, 0, 0) end)
    if ok then bb:writePNG(E.out .. "/" .. name .. ".png") end
    bb:free()
    Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled = was[1], was[2], was[3]
    check(E, ok, "the board paints in colour too (" .. name .. ") " .. tostring(err or ""))
    w:redraw()
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    local ok, err = require("gzreader_hub").connect(p, HUB, CODE_ME)
    local code, data = HG().raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local who = select(2, HG().raw(HUB, _G.GZ_MAYA_TOKEN or "none", "GET", "/api/v1/people"))
    E.maya = type(who) == "table" and tonumber(who.me)
    check(E, ok == true and code == 201 and E.maya ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    local GS = require("gzreader_gameboardscreen")
    GS.tab_at = GS.tabOf("checkers")
    E.board = GS.show(p)
end, after = 8 })
add({ shot = "checkers-1-board" })
add({ fn = function(E)
    local GS = require("gzreader_gameboardscreen")
    local has = false
    for _i, kind in ipairs(GS.inTab(GS.tab_at)) do if kind == "checkers" then has = true end end
    check(E, has and GS.gameName("checkers") == "Checkers", "the board's Tables tab has a card for Checkers")
    Tables().room("checkers").start(plugin(), function(room)
        require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    end, 2)
end, after = 8 })
add({ shot = "checkers-2-lobby" })
add({ fn = function(E)
    local w = desk()
    local v = w and w:view() or {}
    E.id = w and w.room.id
    check(E, w ~= nil and v.state == "lobby" and tostring(v.status):find("Waiting for 1 more to join", 1, true) ~= nil and pressable(w, "pc") == ""
        and target(w, "leave") ~= nil and target(w, "rules") ~= nil, "Will's table: its lobby waits for one more, with Rules and Close (" .. tostring(v.status) .. ")")
    -- Maya joins from her own device: the hub deals and says who goes first, with the dark pieces. If it's Maya, she
    -- moves a piece at the far side
    local code = maya("POST", "/api/v1/games/" .. E.id .. "/join", { join = true })
    local seen = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    E.will_dark = not (type(seen) == "table" and seen.table.my_turn == true)
    E.mine, E.hers = E.will_dark and 0 or 1, E.will_dark and 1 or 0
    check(E, code == 200 and type(seen) == "table" and seen.table.state == "playing" and seen.table.v == 5, "Maya joins: the table begins (" .. (E.will_dark and "Will" or "Maya") .. " goes first)")
    if not E.will_dark then check(E, mayaMoves(E, 2, 7, 3, 6) == 200, "Maya, first, moves a piece at the far side") end
end, after = 14 })
add({ shot = "checkers-3-your-turn" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.state == "playing" and v.my_turn == true and v.status == "Your turn: choose a piece, then the square it goes to." and a and a.cols == 8 and a.rows == 8
        and a.mine == E.mine and v.seats[1].text == "12" and v.seats[2].text == "12" and v.seats[1].tone == E.mine and v.seats[2].tone == E.hers,
        "this Kindle heard it by itself: Will's turn, with the " .. (E.will_dark and "dark" or "light") .. " pieces, twelve a side")
    check(E, count(a, E.mine) == 12 and at(a, 7, 0).p == E.mine and at(a, 5, 6).p == E.mine and at(a, 0, 1).p == E.hers and at(a, 4, 1).p == nil
        and (E.will_dark or (at(a, 3, 6).m == "last" and at(a, 2, 7).m == "from")),
        "his own pieces are at the foot of the board, whichever he has" .. (E.will_dark and "" or "; Maya's first move is marked"))
    check(E, pressable(w, "pc") == "pc:6:1 pc:6:3 pc:6:5 pc:6:7" and pressable(w, "to") == "", "the four pieces in front can be pressed; nothing is picked up yet")
    local sq = target(w, "pc:6:7")
    check(E, sq and sq.w == sq.h and sq.w >= 60, "a piece is pressed anywhere in its square (" .. tostring(sq and sq.w) .. " across)")
    if not w.touch then
        -- (keys: no button of the table's to start on, so the 5-way starts on the piece nearest the middle, and goes
        -- through the pieces as they're read)
        local was = w.focus_key
        w:onTbMove("e")
        local east = w.focus_key
        w:onTbMove("w"); w:onTbMove("w")
        local west = w.focus_key
        w:onTbMove("s")
        local south = w.focus_key
        w:onTbMove("n")
        check(E, was == "pc:6:5" and east == "pc:6:7" and west == "pc:6:3" and (south == "rules" or south == "leave") and tostring(w.focus_key):match("^pc:6:") ~= nil,
            "keys: the 5-way starts on the piece nearest the middle, goes along the pieces, down to the buttons and back (" .. tostring(was) .. " " .. tostring(east) .. " "
            .. tostring(west) .. " " .. tostring(south) .. " " .. tostring(w.focus_key) .. ")")
    end
    -- a piece pressed is picked up: the two squares it can go to can be pressed
    press(w, "pc:6:7")
end, after = 3 })
add({ shot = "checkers-4-picked" })
add({ fn = function(E)
    local w = desk()
    check(E, pressable(w, "to") == "to:5:6 to:5:8" and pressable(w, "pc") == "pc:6:1 pc:6:3 pc:6:5 pc:6:7" and (w.touch or w.focus_key == "to:5:6"),
        "a piece pressed is picked up: its two squares can be pressed" .. (w.touch and "" or ", and the 5-way is on the first of them") .. " (" .. pressable(w, "to") .. ")")
    -- pressed again it's put down
    press(w, "pc:6:7")
    UIM():forceRePaint()
    check(E, pressable(w, "to") == "" and (w.touch or w.focus_key == "pc:6:7") and w:view().my_turn == true, "pressed again, it's put down: nothing has moved")
    -- the move: the piece, then the square at its right
    check(E, willMoves(w, "pc:6:7", "to:5:8"), "Will moves it: the piece, then the square")
end, after = 8 })
add({ shot = "checkers-5-moved" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == false and v.status == "Maya's turn." and v.note == "You moved a piece." and w.note == "" and at(a, 4, 7).p == E.mine and at(a, 4, 7).m == "last"
        and at(a, 5, 6).m == "from" and at(a, 5, 6).p == nil and pressable(w, "pc") == "", "his piece has moved: where it is and where it came from are marked; Maya's turn, nothing to press")
    check(E, mayaMoves(E, 2, 1, 3, 0) == 200, "Maya moves a piece")
end, after = 12 })
add({ shot = "checkers-6-her-move" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == true and v.note == "Maya moved a piece." and at(a, 3, 0).p == E.hers and at(a, 3, 0).m == "last" and at(a, 2, 1).m == "from" and at(a, 4, 7).m == nil,
        "Maya's move shows here by itself, with where her piece came from; Will's turn again")
    check(E, willMoves(w, "pc:7:8", "to:6:7"), "Will's second move")
end, after = 8 })
add({ fn = function(E) check(E, mayaMoves(E, 1, 0, 2, 1) == 200, "Maya's second") end, after = 12 })
add({ fn = function(E) check(E, desk():view().my_turn == true and willMoves(desk(), "pc:8:7", "to:7:8"), "Will's third") end, after = 8 })
add({ fn = function(E) check(E, mayaMoves(E, 2, 3, 3, 4) == 200, "Maya's third") end, after = 12 })
add({ fn = function(E) check(E, desk():view().my_turn == true and willMoves(desk(), "pc:6:1", "to:5:2"), "Will's fourth") end, after = 8 })
add({ fn = function(E)
    -- Maya puts a piece where it can be taken
    check(E, mayaMoves(E, 3, 4, 4, 3) == 200, "Maya's fourth: a piece left to be taken")
end, after = 12 })
add({ shot = "checkers-7-must-jump" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == true and v.status == "Your turn: you must jump. Choose the piece, then where it lands." and pressable(w, "pc") == "pc:6:3 pc:6:5"
        and pressable(w, "to") == "" and at(a, 4, 3).p == E.hers and at(a, 4, 3).m == "last",
        "a jump must be made: only the two pieces that can jump can be pressed, and Will chooses which (" .. pressable(w, "pc") .. ")")
    colour(E, w, "checkers-colour")
    -- the piece at the right jumps: it lands two squares on, and can jump again from there
    check(E, willMoves(w, "pc:6:5", "to:4:3"), "Will jumps with the piece at the right")
end, after = 8 })
add({ shot = "checkers-8-jump-again" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == true and v.status == "Your turn again: jump again with the same piece." and v.note == "You took a piece, with another jump to come."
        and at(a, 3, 2).p == E.mine and at(a, 3, 2).m == "last" and at(a, 4, 3).m == "gone" and at(a, 4, 3).p == nil and at(a, 5, 4).m == "from" and v.seats[2].text == "11",
        "the piece he jumped is off the board, a cross where it stood; his piece can jump again, so it's still his turn (" .. tostring(v.status) .. ")")
    check(E, pressable(w, "pc") == "pc:4:3" and pressable(w, "to") == "to:2:1" and (w.touch or w.focus_key == "to:2:1"),
        "the piece that must jump again is picked up already: only where it lands is left to press")
    check(E, press(w, "to:2:1"), "Will jumps again")
end, after = 8 })
add({ shot = "checkers-9-two-taken" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == false and v.status == "Maya's turn." and v.note == "You took a piece." and at(a, 1, 0).p == E.mine and at(a, 1, 0).m == "last"
        and at(a, 5, 4).m == "from" and at(a, 3, 2).m == "from" and at(a, 4, 3).m == "gone" and at(a, 2, 1).m == "gone" and v.seats[1].text == "12" and v.seats[2].text == "10"
        and count(a, E.hers) == 10, "two taken in one turn: his piece's whole way is marked, both crosses, and Maya has ten")
    -- the rest of the game through the hub, by chance: whoever's turn it is makes one of the moves the hub offers
    math.randomseed(11)
    local moves = 0
    while moves < 300 do
        local mine = select(2, will("GET", "/api/v1/games/" .. E.id .. "/table"))
        local hers = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
        if type(mine) ~= "table" or type(hers) ~= "table" or mine.table.state == "over" then break end
        local ask, tbl = will, mine.table
        if hers.table.my_turn then ask, tbl = maya, hers.table end
        local acts = {}
        for _r, row in ipairs(board(tbl).cells) do
            for _c, cell in ipairs(row) do
                for _i, to in ipairs(type(cell.to) == "table" and cell.to or {}) do acts[#acts + 1] = to.act end
            end
        end
        if #acts == 0 then break end
        table.sort(acts)
        ask("POST", "/api/v1/games/" .. E.id .. "/table", { act = acts[math.random(#acts)] })
        moves = moves + 1
    end
    -- (a game that long hasn't ended: Maya gives up)
    local now = select(2, will("GET", "/api/v1/games/" .. E.id .. "/table"))
    if type(now) == "table" and now.table.state ~= "over" then maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "resign" }) end
    E.moves = moves
end, after = 16 })
add({ shot = "checkers-10-over" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    local mine, my_kings = count(a, E.mine)
    local hers, her_kings = count(a, E.hers)
    local got = select(2, will("GET", "/api/v1/games/" .. E.id))
    local me = select(2, will("GET", "/api/v1/people")).me
    local winner = type(got) == "table" and tonumber(got.game.result.winner) or -1
    local said = winner == me and "You won!" or winner == E.maya and "Maya won." or "A draw"
    check(E, v.state == "over" and tonumber(v.seats[1].text) == mine and tonumber(v.seats[2].text) == hers and pressable(w, "pc") == "" and pressable(w, "to") == ""
        and type(got) == "table" and got.game.state == "over" and tostring(v.status):find(said, 1, true) == 1,
        "the game played out through the hub (" .. tostring(E.moves) .. " more moves) and this Kindle followed it to the end: " .. tostring(v.status) .. " Will " .. mine
        .. " (" .. my_kings .. " kings), Maya " .. hers .. " (" .. her_kings .. " kings); " .. tostring(v.note))
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d ~= w and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d ~= w and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local asked = table.concat(texts, " | ")
    check(E, d ~= w and asked:find("Play again", 1, true) ~= nil, "at the end it asks to play again (" .. asked:sub(1, 90) .. ")")
    if d and d ~= w then UIM():close(d) end
end, after = 3 })
add({ shot = "checkers-11-end" })
add({ fn = function(E)
    local w = desk()
    colour(E, w, "checkers-over-colour")
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    local game = "tables: game " .. E.id .. " "
    check(E, logged:find("checkers table opened (game " .. E.id .. ")", 1, true) ~= nil and not logged:find("Maya", 1, true)
        and logged:find(game .. "(checkers) is playing at", 1, true) ~= nil and logged:find(game .. "(checkers) is over at", 1, true) ~= nil
        and logged:find(game .. "did m:", 1, true) ~= nil, "the log has the table by its game's number and what was pressed, and no one's name")
    if desk() then UIM():close(desk()) end
    local out = io.open(E.out .. "/checkers-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
