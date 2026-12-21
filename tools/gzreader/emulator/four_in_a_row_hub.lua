-- Four in a Row on a real hub (gzreader_tablegames.lua, gzreader_tablescreen.lua's
-- "grid"; the hub's gzhub/tables_fourinarow.py): a table with a board.
-- This Kindle joins the hub as Will; Maya plays from outside (her own device
-- token, through the hub's API). The board's Tables tab has the game's card.
-- Will starts a table; Maya joins and the hub says who goes first (if it's
-- Maya, she drops a disc in column 1 first). Will's turn: every column can be
-- pressed (with keys the 5-way starts on the middle one); he drops in column 4
-- and the disc comes to rest at the bottom. Maya answers in column 5 and her
-- disc shows here by itself. Three more each, and Will's fourth in column 4
-- wins: the line is marked, the table says so, and asks to play again.
--   bingo_hub.sh <tree>/koreader <out> [model] four_in_a_row_hub
-- Checks in <out>/four-in-a-row-hub-checks.txt. With GZ_FOUR_COLOUR=1 it also paints the frame as a colour Kindle
-- shows it (<out>/four-colour.png, <out>/four-won-colour.png: the emulator's own screen is grey), and checks it painted.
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
local COLOUR = os.getenv("GZ_FOUR_COLOUR") == "1"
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
-- (pressed as its player would: a tap where the screen is touched, at `fy` of the way down it; with keys, the 5-way put on it and Press)
local function press(w, key, fy)
    local t = target(w, key)
    if not t then return false end
    if w.touch then
        w:onTbTap(nil, { pos = { x = w.dimen.x + t.x + math.floor(t.w / 2), y = w.dimen.y + t.y + math.floor(t.h * (fy or 0.5)) } })
    else
        w.focus_key = key
        w:onTbPress()
    end
    return true
end
local function keys(w)
    local out = {}
    for _i, t in ipairs(w and w.targets or {}) do out[#out + 1] = t.key end
    return table.concat(out, " ")
end
local function grid(view)
    for _i, a in ipairs(type(view) == "table" and view.areas or {}) do if a.type == "grid" then return a end end
end
-- (the frame as a colour screen shows it: painted onto a colour canvas with colour switched on, then off again)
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
    check(E, ok, "the frame paints in colour too (" .. name .. ") " .. tostring(err or ""))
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
    GS.tab_at = GS.tabOf("fourinarow")
    E.board = GS.show(p)
end, after = 8 })
add({ shot = "four-1-board" })
add({ fn = function(E)
    local GS = require("gzreader_gameboardscreen")
    local has = false
    for _i, kind in ipairs(GS.inTab(GS.tab_at)) do if kind == "fourinarow" then has = true end end
    check(E, has and GS.gameName("fourinarow") == "Four in a Row", "the board's Tables tab has a card for Four in a Row")
    Tables().room("fourinarow").start(plugin(), function(room)
        require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "four-2-lobby" })
add({ fn = function(E)
    local w = desk()
    local v = w and w:view() or {}
    E.id = w and w.room.id
    check(E, w ~= nil and v.state == "lobby" and tostring(v.status):find("Waiting for 1 more to join", 1, true) ~= nil and target(w, "col:4") == nil
        and target(w, "leave") ~= nil and target(w, "rules") ~= nil, "Will's table: its lobby waits for one more, with Rules and Close (" .. tostring(v.status) .. ")")
    -- Maya joins from her own device: the hub deals and says who goes first. If it's Maya, she drops in column 1
    local code = maya("POST", "/api/v1/games/" .. E.id .. "/join", { join = true })
    local seen = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    E.maya_first = type(seen) == "table" and seen.table.my_turn == true
    check(E, code == 200 and type(seen) == "table" and seen.table.state == "playing" and seen.table.v == 2, "Maya joins: the table begins (" .. (E.maya_first and "Maya" or "Will") .. " goes first)")
    if E.maya_first then maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "drop:0" }) end
end, after = 14 })
add({ shot = "four-3-your-turn" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local g = grid(v)
    local cols = 0
    for c = 1, 7 do if target(w, "col:" .. c) then cols = cols + 1 end end
    check(E, v.state == "playing" and v.my_turn == true and v.status == "Your turn: choose a column for your disc." and cols == 7 and g and g.mine == (E.maya_first and 1 or 0)
        and g.cells[6][4].m == "drop" and (not E.maya_first or (g.cells[6][1].p == 0 and g.cells[5][1].m == "drop")),
        "this Kindle heard it by itself: Will's turn, every column to press, a place for his disc at the foot of each (" .. keys(w) .. ")")
    local t = target(w, "col:4")
    check(E, t and t.h > t.w * 5 and t.x > 0 and t.x + t.w < w.dimen.w, "a column is pressed anywhere in it: all six places")
    if not w.touch then
        -- (keys: no button of the table's to start on, so the 5-way starts on the middle column, and goes along the frame)
        local was = w.focus_key
        w:onTbMove("w")
        local left = w.focus_key
        w:onTbMove("e")
        w:onTbMove("e")
        local right = w.focus_key
        w:onTbMove("s")
        local down = w.focus_key
        check(E, was == "col:4" and left == "col:3" and right == "col:5" and (down == "rules" or down == "leave"),
            "keys: the 5-way starts on the middle column, goes along the frame, and down to the buttons (" .. tostring(was) .. " " .. tostring(left) .. " " .. tostring(right) .. " " .. tostring(down) .. ")")
    end
    -- (a tap near the top of the column: the disc falls to the bottom all the same)
    press(w, "col:4", 0.1)
end, after = 8 })
add({ shot = "four-4-dropped" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local g = grid(v)
    local tone = E.maya_first and 1 or 0
    check(E, v.my_turn == false and v.status == "Maya's turn." and g.cells[6][4].p == tone and g.cells[6][4].m == "last" and target(w, "col:4") == nil
        and v.note == "You dropped a disc in column 4." and w.note == "", "his disc is at the bottom of column 4, the last one played; Maya's turn, nothing to press (" .. keys(w) .. ")")
    -- Maya answers beside it from her own device: it shows here by itself
    maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "drop:4" })
end, after = 12 })
add({ shot = "four-5-her-disc" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local g = grid(v)
    check(E, v.my_turn == true and g.cells[6][5].p == (E.maya_first and 0 or 1) and g.cells[6][5].m == "last" and g.cells[6][4].m == nil and g.cells[5][4].m == "drop"
        and v.note == "Maya dropped a disc in column 5." and target(w, "col:5") ~= nil, "Maya's disc shows here by itself, the last one played; Will's turn again")
    press(w, "col:4")
end, after = 8 })
add({ fn = function(E)
    maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "drop:4" })
end, after = 10 })
add({ fn = function(E)
    press(desk(), "col:4", 0.9)
end, after = 8 })
add({ fn = function(E)
    maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "drop:4" })
end, after = 10 })
add({ shot = "four-6-three" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local g = grid(v)
    local mine, hers = 0, 0
    for row = 4, 6 do
        if g.cells[row][4].p == g.mine then mine = mine + 1 end
        if g.cells[row][5].p == 1 - g.mine then hers = hers + 1 end
    end
    check(E, v.my_turn == true and mine == 3 and hers == 3 and g.cells[3][4].m == "drop", "three each, side by side: Will's fourth would land on top of his three")
    colour(E, w, "four-colour")
    press(w, "col:4")
end, after = 10 })
add({ shot = "four-7-won" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local g = grid(v)
    local line = 0
    for row = 3, 6 do if g.cells[row][4].m == "win" then line = line + 1 end end
    local got = select(2, will("GET", "/api/v1/games/" .. E.id))
    local me = select(2, will("GET", "/api/v1/people")).me
    check(E, v.state == "over" and v.status == "You won!" and line == 4 and target(w, "col:4") == nil and type(got) == "table" and got.game.state == "over"
        and tonumber(got.game.result.winner) == me, "four up and down: the line is marked, the table says Will won, and so does the hub (" .. tostring(v.status) .. ")")
    local history = plugin().store.games.history or {}
    check(E, history[1] ~= nil and history[1].k == "fourinarow" and history[1].s == "against Maya", "the win is in his board's history")
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d ~= w and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d ~= w and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local asked = table.concat(texts, " | ")
    check(E, d ~= w and asked:find("Play again", 1, true) ~= nil, "at the end it asks to play again (" .. asked .. ")")
    if d and d ~= w then UIM():close(d) end
end, after = 3 })
add({ shot = "four-8-over" })
add({ fn = function(E)
    local w = desk()
    colour(E, w, "four-won-colour")
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    local game = "tables: game " .. E.id .. " "
    check(E, logged:find("fourinarow table opened (game " .. E.id .. ")", 1, true) ~= nil and not logged:find("Maya", 1, true)
        and logged:find(game .. "(fourinarow) is playing at", 1, true) ~= nil and logged:find(game .. "(fourinarow) is over at", 1, true) ~= nil
        and logged:find(game .. "did drop:3 now at", 1, true) ~= nil, "the log has the table by its game's number and what was pressed, and no one's name")
    if desk() then UIM():close(desk()) end
    local out = io.open(E.out .. "/four-in-a-row-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
