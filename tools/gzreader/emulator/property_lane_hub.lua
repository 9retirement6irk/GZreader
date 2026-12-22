-- Property Lane on a real hub (gzreader_tablegames.lua, gzreader_tablescreen.lua's
-- "track"; the hub's gzhub/tables_propertylane.py): forty spaces round a
-- board, places to buy, rent, houses, two decks of cards.
-- This Kindle joins the hub as Will; Maya plays from outside (her own device
-- token, through the hub's API). The board's Tables tab has the game's card.
-- Will starts a table; Maya joins, and Will sets the game up: he presses the
-- Theme line and the line for how the game ends, then Start. The hub rolls
-- the dice and says who goes first, so the tour goes by what the hub offers:
-- whoever's turn it is rolls, buys what they land on, and ends the turn
-- (Will with this Kindle's buttons, Maya through the API). Once Will has
-- bought a place he presses it: its card is in the board's middle, with what
-- he may do with it. He mortgages it and pays the mortgage off. The game
-- goes on for some turns; then Maya gives up, and this Kindle says who won
-- and asks to play again.
--   bingo_hub.sh <tree>/koreader <out> [model] property_lane_hub
-- Checks in <out>/property-lane-hub-checks.txt. With GZ_LANE_COLOUR=1 it also paints the board as a colour Kindle
-- shows it (<out>/lane-colour.png, <out>/lane-over-colour.png: the emulator's own screen is grey).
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
local COLOUR = os.getenv("GZ_LANE_COLOUR") == "1"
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
local function count(w, prefix)
    local n = 0
    for _i, t in ipairs(w and w.targets or {}) do if t.key:sub(1, #prefix) == prefix then n = n + 1 end end
    return n
end
local function area(view, kind)
    for _i, a in ipairs(type(view) == "table" and type(view.areas) == "table" and view.areas or {}) do if a.type == kind then return a end end
end
local function track(view) return area(view, "track") end
-- (what a seat has, from the line of seats: "$1440")
local function cash(view, seat)
    local text = type(view.seats) == "table" and view.seats[seat + 1] and tostring(view.seats[seat + 1].text) or ""
    return tonumber((text:gsub("%D", "")))
end
local function on(space, seat)
    for _i, who in ipairs(type(space) == "table" and type(space.w) == "table" and space.w or {}) do if who == seat then return true end end
    return false
end
local function hers(E)
    local t = select(2, maya("GET", "/api/v1/games/" .. E.id .. "/table"))
    return type(t) == "table" and t.table or {}
end
-- (Maya's whole turn through the hub's API, by what it offers her: she rolls, buys what she lands on, ends her turn;
-- owing more than she has, she mortgages or sells, or goes bankrupt)
local function mayaPlays(E)
    local did = 0
    for _n = 1, 16 do
        local t = hers(E)
        if t.state ~= "playing" or t.my_turn ~= true then break end
        local ids = {}
        for _i, b in ipairs(type(t.buttons) == "table" and t.buttons or {}) do ids[b.id] = true end
        local act = ids.buy and "buy" or ids.roll and "roll" or ids.pass and "pass" or ids["end"] and "end" or nil
        if not act then
            for _i, sp in ipairs(track(t) and track(t).spaces or {}) do
                for _k, a in ipairs(type(sp.acts) == "table" and sp.acts or {}) do
                    if tostring(a.id):match("^sell") or tostring(a.id):match("^mortgage") then act = act or a.id end
                end
            end
            act = act or (ids.bust and "bust") or nil
        end
        if not act then break end
        maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = act })
        did = did + 1
    end
    return did
end
-- (the game goes on by one press: Will's on this Kindle, as its buttons offer (buy, else roll, else end the turn);
-- on Maya's turn, her whole turn through the hub, and this Kindle looks again. `until_bought`: nothing more once
-- Will has bought a place.)
local function playOn(E, until_bought)
    local w = desk()
    local v = w and w:view() or {}
    if v.state ~= "playing" or (until_bought and E.bought) or w.room.sending then return end
    -- (the last press's answer isn't here yet: wait for it, a step or two)
    if E.last_rev and v.rev == E.last_rev and (E.waited or 0) < 3 then
        E.waited = (E.waited or 0) + 1
        return
    end
    E.waited, E.last_rev = 0, v.rev
    E.presses = (E.presses or 0) + 1
    if v.my_turn == true then
        local a = track(v)
        if target(w, "btn:buy") then
            local at = a and tonumber(a.players[E.mine + 1].at)
            E.bought, E.had = E.bought or at, E.bought and E.had or cash(v, E.mine)
            E.price = E.price or tonumber(a.spaces[at + 1].p)
            press(w, "btn:buy")
        elseif target(w, "btn:roll") then press(w, "btn:roll")
        elseif target(w, "btn:end") then press(w, "btn:end")
        else
            -- (he owes more than he has, which a few turns hardly ever bring: through the API, whatever raises money)
            local act
            for _i, sp in ipairs(a and a.spaces or {}) do
                for _k, x in ipairs(type(sp.acts) == "table" and sp.acts or {}) do act = act or x.id end
            end
            will("POST", "/api/v1/games/" .. E.id .. "/table", { act = act or "bust" })
            w:fetch()
        end
    else
        E.her_moves = (E.her_moves or 0) + mayaPlays(E)
        w:fetch()
    end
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
    GS.tab_at = GS.tabOf("propertylane")
    E.board = GS.show(p)
end, after = 8 })
add({ shot = "lane-1-board" })
add({ fn = function(E)
    local GS = require("gzreader_gameboardscreen")
    local has = false
    for _i, kind in ipairs(GS.inTab(GS.tab_at)) do if kind == "propertylane" then has = true end end
    check(E, has and GS.gameName("propertylane") == "Property Lane", "the board's Tables tab has a card for Property Lane")
    Tables().room("propertylane").start(plugin(), function(room)
        require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    end, 2)
end, after = 8 })
add({ fn = function(E)
    local w = desk()
    local v = w and w:view() or {}
    E.id = w and w.room.id
    E.mine, E.her = 0, 1
    check(E, w ~= nil and v.state == "lobby" and tostring(v.status):find("Waiting for 1 more to join", 1, true) ~= nil and count(w, "sp:") == 0
        and target(w, "leave") ~= nil and target(w, "rules") ~= nil, "Will's table: its lobby waits for one more, with Rules and Close (" .. tostring(v.status) .. ")")
    local code = maya("POST", "/api/v1/games/" .. E.id .. "/join", { join = true })
    local seen = hers(E)
    check(E, code == 200 and seen.state == "playing" and seen.status == "will sets the game up." and #seen.buttons == 0 and area(seen, "form") ~= nil
        and area(seen, "form").rows[1].act == nil, "Maya joins: the game is Will's to set up, and she's shown what he chooses (" .. tostring(seen.status) .. ")")
end, after = 14 })
add({ shot = "lane-2-setup" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local form = area(v, "form") or { rows = {} }
    check(E, v.state == "playing" and v.my_turn == true and v.status == "Yours to set up: press a line to change it. Then press Start." and #form.rows == 2
        and form.rows[1].t == "Theme" and form.rows[1].v == "Harbour Town" and form.rows[2].v == "Until one player is left" and target(w, "row:1") ~= nil
        and target(w, "row:2") ~= nil and target(w, "btn:go") ~= nil and (w.touch or w.focus_key == "btn:go"),
        "this Kindle heard it by itself: the game is Will's to set up, a line for the theme and one for how it ends, and Start")
    press(w, "row:1")
end, after = 5 })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local form = area(v, "form") or { rows = { {}, {} } }
    check(E, form.rows[1].v == "Outer Space" and v.note == "You chose the theme Outer Space." and (area(v, "text") or {}).t == "Outer Space: from Dust Crater to Milky Way.",
        "a press on the Theme line goes to the next theme (" .. tostring(form.rows[1].v) .. ")")
    press(w, "row:2")
end, after = 5 })
add({ shot = "lane-3-set-up" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local form = area(v, "form") or { rows = { {}, {} } }
    local seen = hers(E)
    check(E, form.rows[2].v == "Until the first player is out" and (area(seen, "form") or { rows = { {}, {} } }).rows[2].v == "Until the first player is out"
        and seen.note == "will set the game's end: until the first player is out.", "and on the other line, how the game ends; Maya is shown it (" .. tostring(seen.note) .. ")")
    press(w, "btn:go")
end, after = 6 })
add({ shot = "lane-4-start" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v) or { spaces = {}, players = {} }
    E.first = v.my_turn == true and "Will" or "Maya"
    check(E, v.state == "playing" and v.v == 6 and #a.spaces == 40 and count(w, "sp:") == 40 and a.mine == 0 and #a.players == 2 and a.players[1].cash == 1500
        and a.players[2].cash == 1500 and on(a.spaces[1], 0) and on(a.spaces[1], 1) and a.spaces[1].t == "Launch Pad" and cash(v, 0) == 1500 and cash(v, 1) == 1500
        and v.status == (v.my_turn and "Your turn: roll the dice." or "Maya's turn.") and (target(w, "btn:roll") ~= nil) == (v.my_turn == true),
        "started: forty spaces to press, both on Launch Pad with $1500 (" .. E.first .. " goes first)")
    local sq, corner = target(w, "sp:5"), target(w, "sp:0")
    check(E, sq and corner and corner.w == corner.h and corner.w > sq.w and sq.h == corner.h and sq.w >= 40, "a space is pressed anywhere in it (" .. tostring(sq and sq.w) .. " by "
        .. tostring(sq and sq.h) .. "; a corner " .. tostring(corner and corner.w) .. ")")
    if E.first == "Maya" then E.her_moves = mayaPlays(E) end
end, after = 14 })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    if E.first == "Maya" then
        local at = tonumber(a.players[2].at) or -1
        check(E, v.my_turn == true and tostring(v.note):find("^Maya ") ~= nil and on(a.spaces[at + 1], 1) and type(a.dice) == "table",
            "Maya's turn shows here by itself: where she is now, and what she did (" .. tostring(v.note) .. ")")
    end
    if not w.touch then
        -- (keys: the 5-way starts on Roll; up from it is the board's foot, and along the foot the spaces in turn)
        local was = w.focus_key
        w:onTbMove("n")
        local up = w.focus_key
        local at = tonumber(tostring(up):match("^sp:(%d+)$")) or -1
        w.focus_key = "sp:5"
        w:onTbMove("w")
        local west = w.focus_key
        w:onTbMove("e"); w:onTbMove("e")
        local east = w.focus_key
        w.focus_key = "sp:10"
        w:onTbMove("n")
        local north = w.focus_key
        w.focus_key = "sp:5"
        w:onTbMove("s")
        local south = w.focus_key
        w.focus_key = "sp:25"
        w:onTbMove("n")
        local over_top = w.focus_key
        w:onTbMove("s")
        check(E, was == "btn:roll" and at >= 0 and at <= 10 and west == "sp:6" and east == "sp:4" and north == "sp:11" and south:sub(1, 3) ~= "sp:",
            "keys: the 5-way starts on Roll, goes up to the board's foot, along it space by space, round the corner, and back down to the buttons (" .. tostring(was) .. " "
            .. tostring(up) .. " " .. tostring(west) .. " " .. tostring(east) .. " " .. tostring(north) .. " " .. tostring(south) .. ")")
        check(E, over_top == "said" and tostring(w.focus_key):match("^sp:2%d$") ~= nil, "keys: up from the board's top is the line of what happened, and down from it the board again ("
            .. tostring(over_top) .. " " .. tostring(w.focus_key) .. ")")
        w.focus_key = "btn:roll"
    end
    E.before = tonumber(a.players[1].at)
    check(E, v.my_turn == true and press(w, "btn:roll"), "Will rolls")
end, after = 6 })
add({ shot = "lane-5-rolled" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    local dice = type(a.dice) == "table" and a.dice or {}
    local at = tonumber(a.players[1].at) or -1
    local pick = w:trackPick(a)
    check(E, tonumber(dice[1]) and tonumber(dice[2]) and tostring(v.note):find("You rolled " .. tostring(dice[1]) .. " and " .. tostring(dice[2]), 1, true) == 1
        and on(a.spaces[at + 1], 0) and at ~= E.before and pick.at == nil and tonumber(a.focus) ~= nil,
        "the dice are on the board, his token has moved, and the board's middle shows where the roll ended (" .. tostring(v.note) .. ")")
end, after = 1 })
-- the game goes on until Will has bought a place
for _n = 1, 30 do add({ fn = function(E) playOn(E, true) end, after = 3 }) end
add({ shot = "lane-6-bought" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    local at = E.bought or -1
    local sp = a.spaces[at + 1] or {}
    check(E, E.bought ~= nil and sp.o == 0 and sp.st == "Yours." and cash(v, 0) == (E.had or 0) - (E.price or 0) and tostring(v.note):find("You bought " .. tostring(sp.t), 1, true) == 1
        and tonumber(a.focus) == at and target(w, "act:mortgage:" .. at) ~= nil and count(w, "act:") == 1,
        "Will bought " .. tostring(sp.t) .. " for $" .. tostring(E.price) .. " (after " .. tostring(E.presses) .. " presses): it's his, and its card in the board's middle has a button to mortgage it")
    -- the line of what just happened is a way into the list of it, the newest first
    local had_line = target(w, "said") ~= nil
    press(w, "said")
    local list = top()
    local newest = type(v.said) == "table" and v.said[#v.said] or "?"
    check(E, had_line and v.log == true and list ~= w and list.title == "What happened" and tostring(list.text):find(newest, 1, true) == 1 and select(2, tostring(list.text):gsub("\n", "\n")) >= 3,
        "the line under the status opens What happened: everything lately, the newest first (" .. tostring(newest) .. ")")
    if list ~= w then UIM():close(list) end
    UIM():forceRePaint()
    -- another space pressed: its card is shown instead, with nothing to do; pressed again, it's let go
    press(w, "sp:20")
    UIM():forceRePaint()
    local pick = w:trackPick(a)
    local shown, acts = pick.at, count(w, "act:")
    press(w, "sp:20")
    UIM():forceRePaint()
    check(E, shown == 20 and acts == 0 and pick.at == nil and count(w, "act:") == 1, "a space pressed shows its card in the middle; pressed again, the middle goes back to where the roll ended")
    if not w.touch then
        -- (keys: from his place, towards the board's middle, the 5-way is on the button there)
        local inward = ({ "n", "e", "s", "w" })[math.floor(at / 10) + 1]
        w.focus_key = "sp:" .. at
        w:onTbMove(inward)
        check(E, w.focus_key == "act:mortgage:" .. at, "keys: from his place towards the middle, the 5-way is on the button there (" .. tostring(w.focus_key) .. ")")
    end
    check(E, press(w, "act:mortgage:" .. at), "Will mortgages it")
end, after = 5 })
add({ shot = "lane-7-mortgaged" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    local at = E.bought or -1
    local sp = a.spaces[at + 1] or {}
    local half = math.floor((E.price or 0) / 2)
    check(E, sp.m == true and sp.st == "Yours, mortgaged." and cash(v, 0) == (E.had or 0) - (E.price or 0) + half and v.note == "You mortgaged " .. tostring(sp.t) .. "."
        and target(w, "act:redeem:" .. at) ~= nil and target(w, "act:mortgage:" .. at) == nil and (w.touch or w.focus_key == "act:redeem:" .. at),
        "mortgaged: half its price is his, and the button is now to pay the mortgage off" .. (w.touch and "" or " (the 5-way stays in the middle, on it)"))
    colour(E, w, "lane-colour")
    check(E, press(w, "act:redeem:" .. at), "Will pays the mortgage off")
end, after = 5 })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    local at = E.bought or -1
    local sp = a.spaces[at + 1] or {}
    local half = math.floor((E.price or 0) / 2)
    check(E, sp.m ~= true and sp.st == "Yours." and cash(v, 0) == (E.had or 0) - (E.price or 0) - math.floor(half / 10 + 0.5) and target(w, "act:mortgage:" .. at) ~= nil,
        "paid off, for a tenth more than it gave (" .. tostring(v.note) .. ")")
    E.presses = 0
end, after = 1 })
-- some more turns each
for _n = 1, 30 do add({ fn = function(E) playOn(E, false) end, after = 3 }) end
add({ shot = "lane-8-later" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    local owned, standing = 0, true
    for _i, sp in ipairs(a.spaces) do if sp.o == 0 or sp.o == 1 then owned = owned + 1 end end
    for seat = 0, 1 do standing = standing and on(a.spaces[(tonumber(a.players[seat + 1].at) or 0) + 1], seat) end
    local seen = hers(E)
    check(E, v.state == "playing" and owned >= 1 and standing and cash(v, 0) == a.players[1].cash and cash(seen, 1) == a.players[2].cash and cash(v, 1) == cash(seen, 1),
        "the game went on, " .. tostring(E.presses) .. " presses on this Kindle and " .. tostring(E.her_moves or 0) .. " moves of Maya's: " .. owned .. " places owned, Will $"
        .. tostring(cash(v, 0)) .. ", Maya $" .. tostring(cash(v, 1)) .. "; both tables agree")
    -- Maya gives up
    check(E, maya("POST", "/api/v1/games/" .. E.id .. "/table", { act = "resign" }) == 200, "Maya gives up")
end, after = 14 })
add({ shot = "lane-9-over" })
add({ fn = function(E)
    local w = desk()
    local v = w:view()
    local a = track(v)
    local got = select(2, will("GET", "/api/v1/games/" .. E.id))
    local me = select(2, will("GET", "/api/v1/people")).me
    check(E, v.state == "over" and v.status == "You won!" and v.note == "Maya gave up." and count(w, "act:") == 0 and count(w, "btn:") == 0 and count(w, "sp:") == 40
        and type(got) == "table" and got.game.state == "over" and tonumber(got.game.result.winner) == me and a.players[2].gone == "gave up",
        "this Kindle heard it by itself: " .. tostring(v.note) .. " " .. tostring(v.status) .. " The board can still be looked at, with nothing to do on it")
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d ~= w and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    for _i, row in ipairs(d and d ~= w and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local asked = table.concat(texts, " | ")
    check(E, d ~= w and asked:find("Play again", 1, true) ~= nil, "at the end it asks to play again (" .. asked:sub(1, 90) .. ")")
    if d and d ~= w then UIM():close(d) end
end, after = 3 })
add({ shot = "lane-10-end" })
add({ fn = function(E)
    local w = desk()
    colour(E, w, "lane-over-colour")
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    local game = "tables: game " .. E.id .. " "
    check(E, logged:find("propertylane table opened (game " .. E.id .. ")", 1, true) ~= nil and not logged:find("Maya", 1, true)
        and logged:find(game .. "(propertylane) is playing at", 1, true) ~= nil and logged:find(game .. "(propertylane) is over at", 1, true) ~= nil
        and logged:find(game .. "did roll", 1, true) ~= nil and logged:find(game .. "did mortgage:", 1, true) ~= nil,
        "the log has the table by its game's number and what was pressed, and no one's name")
    if desk() then UIM():close(desk()) end
    local out = io.open(E.out .. "/property-lane-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
