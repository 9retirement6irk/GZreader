-- Five Dice on a real hub (gzreader_tablegames.lua, gzreader_tablescreen.lua;
-- the hub's gzhub/tables.py): the first of the table games the hub referees.
-- This Kindle joins the hub as Will; Maya plays from outside (her own device
-- token, through the hub's API). The board's Tables tab has the game's card;
-- its menu offers games with people only. Will starts a table for two: its
-- lobby waits. Maya joins and the table begins. Will rolls (the hub's dice),
-- keeps two dice, rolls again, and fills Chance. Maya's turn comes to this
-- Kindle as news; her roll and her box show here by themselves. The rest is
-- played through the hub's API, the last box on this Kindle: the table says
-- who won, and asks to play again.
--   bingo_hub.sh <tree>/koreader <out> [model] five_dice_hub
-- Checks in <out>/five-dice-hub-checks.txt. With GZ_DICE_COLOUR=1 it also paints the table with two dice kept as a
-- colour Kindle shows it (<out>/dice-colour.png: the emulator's own screen is grey), and checks it painted.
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
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function HG() return require("gzreader_hubgames") end
local function Tables() return require("gzreader_tablegames") end
local function maya(method, path, body) return HG().raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function will(method, path, body) return HG().raw(HUB, plugin().store.hub.token, method, path, body) end
local function desk() return find("tablegame") end
-- (something the table's screen can press, by its name: "btn:roll", "die:2", "act:score:chance", "leave")
local function target(w, key)
    for _i, t in ipairs(w and w.targets or {}) do if t.key == key then return t end end
end
-- (pressed as its player would: a tap in its middle where the screen is touched; with keys, the 5-way put on it and Press)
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
local function keys(w)
    local out = {}
    for _i, t in ipairs(w and w.targets or {}) do out[#out + 1] = t.key end
    return table.concat(out, " ")
end
local function dice(view)
    local out = {}
    for _i, a in ipairs(type(view) == "table" and view.areas or {}) do
        if a.type == "dice" then for i, d in ipairs(a.dice) do out[i] = d.v end end
    end
    return out
end
-- (the first box the table offers its player)
local function first_box(view)
    for _i, a in ipairs(view.areas) do
        if a.type == "sheet" then
            for _j, row in ipairs(a.rows) do for _k, c in ipairs(row.cells) do if type(c.act) == "string" then return c.act end end end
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
    local ok, err = require("gzreader_hub").connect(p, HUB, CODE_ME)
    local code, data = HG().raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local who = select(2, HG().raw(HUB, _G.GZ_MAYA_TOKEN or "none", "GET", "/api/v1/people"))
    E.maya = type(who) == "table" and tonumber(who.me)
    check(E, ok == true and code == 201 and E.maya ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    local GS = require("gzreader_gameboardscreen")
    GS.tab_at = GS.tabOf("fivedice")
    E.board = GS.show(p)
end, after = 8 })
add({ shot = "dice-1-board" })
add({ fn = function(E)
    local GS = require("gzreader_gameboardscreen")
    local shown = GS.inTab(GS.tab_at)
    local has = false
    for _i, kind in ipairs(shown) do if kind == "fivedice" then has = true end end
    check(E, has and GS.gameName("fivedice") == "Five Dice", "the board's Tables tab has a card for Five Dice")
    E.board:play("fivedice")
end, after = 3 })
add({ shot = "dice-2-menu" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local said = table.concat(texts, " | ")
    check(E, said:find("with friends", 1, true) ~= nil and said:find("Open game", 1, true) ~= nil and said:find("online games", 1, true) ~= nil
        and said:find("computer", 1, true) == nil and said:find("on my own", 1, true) == nil,
        "its menu: with friends, an open game, your online games; no game on your own (" .. said .. ")")
    if d and d ~= E.board then UIM():close(d) end
    -- a table for two, open to anyone on the hub
    Tables().room("fivedice").start(plugin(), function(room)
        require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    end, 2)
end, after = 8 })
add({ shot = "dice-3-lobby" })
add({ fn = function(E)
    local w = desk()
    local v = w and w:view() or {}
    E.id = w and w.room.id
    check(E, w ~= nil and v.state == "lobby" and tostring(v.status):find("Waiting for 1 more to join", 1, true) ~= nil and target(w, "btn:roll") == nil
        and target(w, "leave") ~= nil and target(w, "rules") ~= nil, "Will's table for two: its lobby waits for one more, with Rules and Close (" .. tostring(v.status) .. ")")
    -- Maya joins from her own device: the table begins, and this Kindle hears of it by itself
    local code = maya("POST", "/api/v1/games/" .. E.id .. "/join", { join = true })
    local seen = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    check(E, code == 200 and type(seen) == "table" and seen.table.state == "playing" and seen.table.status == "will's turn.", "Maya joins: the table begins, Will to roll")
end, after = 14 })
add({ shot = "dice-4-your-turn" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    check(E, v.state == "playing" and v.my_turn == true and v.status == "Your turn: roll the dice." and target(w, "btn:roll") ~= nil and target(w, "die:1") == nil,
        "this Kindle heard it by itself: Will's turn, Roll to press, no dice to keep yet (" .. keys(w) .. ")")
    if not w.touch then
        -- (keys: the 5-way is on the table's main button to begin with, and goes to the nearest thing that way)
        local was = w.focus_key
        w:onTbMove("e")
        local right = w.focus_key
        w:onTbMove("w")
        check(E, was == "btn:roll" and right == "rules" and w.focus_key == "btn:roll", "keys: the 5-way starts on Roll, goes right to Rules and back")
    end
    press(w, "btn:roll")
end, after = 8 })
add({ shot = "dice-5-rolled" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    E.first = dice(v)
    local ok = #E.first == 5
    for _i, n in ipairs(E.first) do if n < 1 or n > 6 then ok = false end end
    check(E, ok and target(w, "die:1") ~= nil and target(w, "die:5") ~= nil and target(w, "act:score:chance") ~= nil and target(w, "act:score:ones") ~= nil
        and tostring(v.status):find("2 left", 1, true) ~= nil and w.note == "",
        "rolled: five of the hub's dice to keep, and a score offered in each box (" .. table.concat(E.first, " ") .. ")")
    press(w, "die:1")
    press(w, "die:3")
end, after = 3 })
add({ shot = "dice-6-kept" })
add({ fn = function(E)
    local w = desk()
    local a
    for _i, area in ipairs(w:view().areas) do if area.type == "dice" then a = area end end
    local kept = w:picked(a)
    check(E, kept[0] == true and kept[2] == true and kept[1] == nil, "two dice kept (the first and the third), on this Kindle until the roll")
    if os.getenv("GZ_DICE_COLOUR") == "1" then
        -- the same table as a colour screen shows it: painted onto a colour canvas with colour switched on, then off again
        local Blitbuffer = require("ffi/blitbuffer")
        local Screen, Colour = require("device").screen, require("gzreader_colour")
        local was = { Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled }
        Screen.isColorEnabled = function() return true end
        Screen.isColorScreen = function() return true end
        Colour.enabled = function() return true end
        local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
        bb:fill(Blitbuffer.COLOR_WHITE)
        local ok, err = pcall(function() w:paintTo(bb, 0, 0) end)
        if ok then bb:writePNG(E.out .. "/dice-colour.png") end
        bb:free()
        Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled = was[1], was[2], was[3]
        check(E, ok, "the table paints in colour too " .. tostring(err or ""))
        w:redraw()
    end
    press(w, "btn:roll")
end, after = 8 })
add({ shot = "dice-7-rolled-again" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local now = dice(v)
    E.sum = 0
    for _i, n in ipairs(now) do E.sum = E.sum + n end
    local chance
    for _i, a in ipairs(v.areas) do
        if a.type == "sheet" then for _j, row in ipairs(a.rows) do if row.t == "Chance" then chance = row.cells[1].t end end end
    end
    check(E, now[1] == E.first[1] and now[3] == E.first[3] and tostring(v.status):find("1 left", 1, true) ~= nil and chance == tostring(E.sum),
        "the kept dice stayed and the rest were rolled again; Chance offers their total, " .. tostring(E.sum))
    press(w, "act:score:chance")
end, after = 8 })
add({ shot = "dice-8-scored" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    check(E, v.my_turn == false and v.status == "Maya's turn." and v.note == "You scored " .. E.sum .. " in Chance." and target(w, "btn:roll") == nil
        and target(w, "act:score:ones") == nil, "Chance filled: Maya's turn, nothing more for Will to press (" .. keys(w) .. ")")
    -- Maya rolls on her own device: this Kindle shows her dice by itself
    local code, data = maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "roll" })
    E.hers = code == 200 and dice(data.table) or {}
end, after = 12 })
add({ shot = "dice-9-her-roll" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local seen = dice(v)
    check(E, #E.hers == 5 and table.concat(seen, " ") == table.concat(E.hers, " ") and v.note == "Maya rolled " .. table.concat(E.hers, " ") .. "."
        and tostring(v.status):find("Maya's turn: 2 rolls left", 1, true) ~= nil, "Maya's roll shows here by itself: " .. tostring(v.note))
    -- the rest through the hub, a roll and the first box each turn, until Will has one box left to fill
    local mine = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table")).table
    maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = first_box(mine) })
    for _turn = 1, 40 do
        local t = select(2, will("GET", "/api/v1/games/" .. E.id .. "/table")).table
        local left = 0
        for _i, a in ipairs(t.areas) do
            if a.type == "sheet" then for _j, row in ipairs(a.rows) do if row.cells[1].t == "" and row.t ~= "Bonus" then left = left + 1 end end end
        end
        if t.my_turn and left == 1 then break end
        local ask = t.my_turn and will or maya
        local rolled = select(2, ask("POST", "/api/v1/games/" .. E.id .. "/table", { act = "roll" })).table
        ask("POST", "/api/v1/games/" .. E.id .. "/table", { act = first_box(rolled) })
    end
end, after = 14 })
add({ fn = function(E)
    local w = desk()
    check(E, w:view().my_turn == true and target(w, "btn:roll") ~= nil, "twelve turns on: Will's last turn, come to this Kindle as news")
    press(w, "btn:roll")
end, after = 8 })
add({ shot = "dice-10-last-box" })
add({ fn = function(E)
    local w = desk()
    local n = 0
    for _i, t in ipairs(w.targets) do if t.key:sub(1, 4) == "act:" then n = n + 1; E.last = t.key end end
    check(E, n == 1, "one box left to fill")
    press(w, E.last)
end, after = 8 })
add({ fn = function(E)
    -- Maya's last turn, on her device: the game is over, and this Kindle hears it
    local rolled = select(2, maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "roll" })).table
    maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = first_box(rolled) })
end, after = 14 })
add({ shot = "dice-11-over" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local got = select(2, will("GET", "/api/v1/games/" .. E.id))
    local winner = type(got) == "table" and tonumber(got.game.result and got.game.result.winner)
    local me = select(2, will("GET", "/api/v1/people")).me
    local said = tostring(v.status)
    check(E, v.state == "over" and got.game.state == "over" and target(w, "btn:roll") == nil
        and ((winner == me and said:find("^You won!") ~= nil) or (winner == E.maya and said:find("^Maya won%.") ~= nil) or (winner == 0 and said:find("tie", 1, true) ~= nil)),
        "thirteen boxes each: the table says who won (" .. said .. ")")
    local history = plugin().store.games.history or {}
    local kept = history[1] ~= nil and history[1].k == "fivedice" and history[1].s == "against Maya"
    check(E, kept == (winner == me), "Will's board's history has the game if he won it, and not otherwise (" .. tostring(kept) .. ")")
    -- and it asks to play again (gzreader_gameagain.lua), Five Dice first
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d ~= w and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d ~= w and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local asked = table.concat(texts, " | ")
    check(E, d ~= w and asked:find("Play again", 1, true) ~= nil, "at the end it asks to play again (" .. asked .. ")")
    if d and d ~= w then UIM():close(d) end
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    local game = "tables: game " .. E.id .. " "
    check(E, logged:find("fivedice table opened (game " .. E.id .. ")", 1, true) ~= nil and not logged:find("Maya", 1, true)
        and logged:find(game .. "(fivedice) is playing at", 1, true) ~= nil and logged:find(game .. "(fivedice) is over at", 1, true) ~= nil
        and logged:find(game .. "did roll now at", 1, true) ~= nil and logged:find(game .. "did score:chance now at", 1, true) ~= nil,
        "the log has the table by its game's number, what was pressed and when it began and ended, and no one's name")
    if desk() then UIM():close(desk()) end
    local out = io.open(E.out .. "/five-dice-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
