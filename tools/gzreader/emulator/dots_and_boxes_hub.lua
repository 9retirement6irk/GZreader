-- Dots and Boxes on a real hub (gzreader_tablegames.lua, gzreader_tablescreen.lua's
-- "dots"; the hub's gzhub/tables_dotsandboxes.py): a square of dots, a line a
-- turn, and a box to whoever draws its fourth side.
-- This Kindle joins the hub as Will; Maya plays from outside (her own device
-- token, through the hub's API). The board's Tables tab has the game's card.
-- Will starts a table for two; Maya joins and the hub says who goes first (if
-- it's Maya, she draws a line at the far corner first). Will's turn: every
-- line not drawn can be pressed (with keys the 5-way starts near the middle).
-- He draws the top of the first box; Maya draws its left side, and her line
-- shows here by itself, marked as the last one drawn. Will draws its bottom,
-- Maya draws somewhere else, and Will draws the fourth side: the box is his,
-- with his letter in it, and he goes again. The rest of the game is played
-- through the hub by both (a line each time it's their turn), and this Kindle
-- follows it to the end: every box taken, who won, and Play again.
--   bingo_hub.sh <tree>/koreader <out> [model] dots_and_boxes_hub
-- Checks in <out>/dots-and-boxes-hub-checks.txt. With GZ_DOTS_COLOUR=1 it also paints the board as a colour Kindle
-- shows it (<out>/dots-colour.png, <out>/dots-over-colour.png: the emulator's own screen is grey), and checks it painted.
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
local COLOUR = os.getenv("GZ_DOTS_COLOUR") == "1"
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
local function lines(w)
    local n = 0
    for _i, t in ipairs(w and w.targets or {}) do if t.key:match("^[hv]:%d+:%d+$") then n = n + 1 end end
    return n
end
local function board(view)
    for _i, a in ipairs(type(view) == "table" and view.areas or {}) do if a.type == "dots" then return a end end
end
-- (a line of the board as the hub sent it: `way` "h" or "v", row and column from 0)
local function at(a, way, r, c) return a and a[way] and a[way][r + 1] and a[way][r + 1][c + 1] or {} end
local function mayaDraws(E, act)
    return (maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = act }))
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
    GS.tab_at = GS.tabOf("dotsandboxes")
    E.board = GS.show(p)
end, after = 8 })
add({ shot = "dots-1-board" })
add({ fn = function(E)
    local GS = require("gzreader_gameboardscreen")
    local has = false
    for _i, kind in ipairs(GS.inTab(GS.tab_at)) do if kind == "dotsandboxes" then has = true end end
    check(E, has and GS.gameName("dotsandboxes") == "Dots and Boxes", "the board's Tables tab has a card for Dots and Boxes")
    Tables().room("dotsandboxes").start(plugin(), function(room)
        require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    end, 2)
end, after = 8 })
add({ shot = "dots-2-lobby" })
add({ fn = function(E)
    local w = desk()
    local v = w and w:view() or {}
    E.id = w and w.room.id
    check(E, w ~= nil and v.state == "lobby" and tostring(v.status):find("Waiting for 1 more to join", 1, true) ~= nil and lines(w) == 0
        and target(w, "leave") ~= nil and target(w, "rules") ~= nil, "Will's table: its lobby waits for one more, with Rules and Close (" .. tostring(v.status) .. ")")
    -- Maya joins from her own device: the hub deals and says who goes first. If it's Maya, she draws at the far corner
    local code = maya("POST", "/api/v1/games/" .. E.id .. "/join", { join = true })
    local seen = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    E.maya_first = type(seen) == "table" and seen.table.my_turn == true
    check(E, code == 200 and type(seen) == "table" and seen.table.state == "playing" and seen.table.v == 4, "Maya joins: the table begins (" .. (E.maya_first and "Maya" or "Will") .. " goes first)")
    if E.maya_first then mayaDraws(E, "h:5:4") end
end, after = 14 })
add({ shot = "dots-3-your-turn" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    local undrawn = E.maya_first and 59 or 60
    check(E, v.state == "playing" and v.my_turn == true and v.status == "Your turn: draw a line between two dots." and lines(w) == undrawn and a and a.cols == 5 and a.rows == 5
        and a.marks[1] == "W" and a.marks[2] == "M" and a.mine == 0 and (not E.maya_first or at(a, "h", 5, 4).m == "last"),
        "this Kindle heard it by itself: Will's turn, every line not drawn to press (" .. lines(w) .. ")")
    local h, vv = target(w, "h:0:0"), target(w, "v:0:0")
    check(E, h and vv and h.w > h.h and vv.h > vv.w and (h.x + h.w <= vv.x or vv.x + vv.w <= h.x or h.y + h.h <= vv.y or vv.y + vv.h <= h.y),
        "a line is pressed round its middle, and the two lines from a dot don't share a place")
    if not w.touch then
        -- (keys: no button of the table's to start on, so the 5-way starts on a line near the middle, and moves from line to line)
        local was = w.focus_key
        w:onTbMove("e")
        local east = w.focus_key
        w:onTbMove("s")
        local south = w.focus_key
        w:onTbMove("s")
        local south2 = w.focus_key
        check(E, was == "h:2:2" and east == "h:2:3" and south == "v:2:3" and south2 == "h:3:3",
            "keys: the 5-way starts on a line near the middle; right goes along the row of lines, down from a line across to a line down and on (" .. tostring(was) .. " "
            .. tostring(east) .. " " .. tostring(south) .. " " .. tostring(south2) .. ")")
        for _n = 1, 12 do w:onTbMove("s") end
        check(E, w.focus_key == "rules" or w.focus_key == "leave", "and off the foot of the board to the buttons (" .. tostring(w.focus_key) .. ")")
    end
    press(w, "h:0:0")
end, after = 8 })
add({ shot = "dots-4-a-line" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == false and v.status == "Maya's turn." and at(a, "h", 0, 0).on == true and at(a, "h", 0, 0).m == "last" and lines(w) == 0
        and v.note == "You drew a line." and w.note == "", "his line is drawn, the last one; Maya's turn, nothing to press")
    mayaDraws(E, "v:0:0")
end, after = 12 })
add({ shot = "dots-5-her-line" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    check(E, v.my_turn == true and at(a, "v", 0, 0).m == "last" and at(a, "h", 0, 0).on == true and at(a, "h", 0, 0).m == nil and v.note == "Maya drew a line."
        and target(w, "v:0:0") == nil and target(w, "h:1:0") ~= nil, "Maya's line shows here by itself, the last one drawn; Will's turn again")
    press(w, "h:1:0")
end, after = 8 })
add({ fn = function(E)
    -- (three sides of the first box are drawn: Maya draws somewhere else)
    mayaDraws(E, "h:5:0")
end, after = 12 })
add({ fn = function(E)
    local w = desk()
    check(E, w:view().my_turn == true and target(w, "v:0:1") ~= nil, "three sides of the first box are drawn, and it's Will's turn")
    colour(E, w, "dots-colour")
    press(w, "v:0:1")
end, after = 8 })
add({ shot = "dots-6-a-box" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    local box = a and a.boxes[1][1] or {}
    check(E, v.my_turn == true and v.status == "Your turn again: you took a box. Draw another line." and box.s == 0 and box.m == "new" and v.seats[1].text == "1"
        and v.seats[2].text == "0" and v.note == "You drew a line and took a box." and lines(w) > 50, "the fourth side: the box is Will's, with his letter in it, and he goes again (" .. tostring(v.status) .. ")")
    -- the rest of the game through the hub: whoever's turn it is draws the first line still free
    local moves = 0
    while moves < 80 do
        local mine = select(2, will("GET", "/api/v1/games/" .. E.id .. "/table"))
        local hers = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
        if type(mine) ~= "table" or type(hers) ~= "table" or mine.table.state == "over" then break end
        local ask, tbl = will, mine.table
        if hers.table.my_turn then ask, tbl = maya, hers.table end
        local a2, act = board(tbl), nil
        for _i, way in ipairs({ "h", "v" }) do
            for _r, row in ipairs(a2[way]) do for _c, cell in ipairs(row) do if not act and type(cell.act) == "string" then act = cell.act end end end
        end
        if not act then break end
        ask("POST", "/api/v1/games/" .. E.id .. "/table", { act = act })
        moves = moves + 1
    end
    E.moves = moves
end, after = 16 })
add({ shot = "dots-7-over" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = board(v)
    local taken, mine = 0, 0
    for r = 1, 5 do
        for c = 1, 5 do
            local owner = a and a.boxes[r][c].s
            if owner ~= nil then taken = taken + 1 end
            if owner == 0 then mine = mine + 1 end
        end
    end
    local got = select(2, will("GET", "/api/v1/games/" .. E.id))
    local me = select(2, will("GET", "/api/v1/people")).me
    local won = mine > 25 - mine
    check(E, v.state == "over" and taken == 25 and tonumber(v.seats[1].text) == mine and lines(w) == 0 and type(got) == "table" and got.game.state == "over"
        and (tonumber(got.game.result.winner) == me) == won and tostring(v.status):find(won and "You won!" or "Maya won.", 1, true) == 1,
        "the game played out through the hub (" .. tostring(E.moves) .. " more lines) and this Kindle followed it to the end: every box taken, " .. tostring(v.status))
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d ~= w and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d ~= w and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local asked = table.concat(texts, " | ")
    check(E, d ~= w and asked:find("Play again", 1, true) ~= nil, "at the end it asks to play again (" .. asked:sub(1, 90) .. ")")
    if d and d ~= w then UIM():close(d) end
end, after = 3 })
add({ shot = "dots-8-end" })
add({ fn = function(E)
    local w = desk()
    colour(E, w, "dots-over-colour")
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    local game = "tables: game " .. E.id .. " "
    check(E, logged:find("dotsandboxes table opened (game " .. E.id .. ")", 1, true) ~= nil and not logged:find("Maya", 1, true)
        and logged:find(game .. "(dotsandboxes) is playing at", 1, true) ~= nil and logged:find(game .. "(dotsandboxes) is over at", 1, true) ~= nil
        and logged:find(game .. "did h:0:0 now at", 1, true) ~= nil, "the log has the table by its game's number and what was pressed, and no one's name")
    if desk() then UIM():close(desk()) end
    local out = io.open(E.out .. "/dots-and-boxes-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
