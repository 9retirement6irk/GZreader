-- Leave game from Your online games (gzreader_gamefriends.lua,
-- gzreader_gamefriendsscreen.lua; the hub's gzhub/play.py leave): this Kindle
-- joins a real hub as Maya, who manages nothing; Will plays from outside (his
-- own device token, through the hub's API). Maya is in a Mancala game Will
-- started, one she started herself, and a Bingo room of Will's.
-- Every card of a game she's in has Leave game. On Will's game it asks first
-- and says she forfeits and Will wins; Cancel leaves nothing; Leave the game
-- ends it at the hub with Will the winner, and it moves to Finished as Lost.
-- Her own game is hers to close too: Leave game says what leaving does and
-- asks which, Leave the game or Close it for everyone. The Bingo room hasn't
-- begun: there's nothing to forfeit, and she's just out of it.
-- On a Kindle with keys, Press on a card asks: Open, Leave the game (and Close
-- the game, when it's hers to close).
--   bingo_hub.sh <tree>/koreader <out> [model] leave_games_hub
-- Checks in <out>/leave-games-hub-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_WILL, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function GF() return require("gzreader_gamefriends") end
local function HG() return require("gzreader_hubgames") end
-- Will, from outside: his device's token and the hub's API; and this Kindle's own (Maya's)
local function will(method, path, body) return HG().raw(HUB, _G.GZ_WILL_TOKEN, method, path, body) end
local function maya(method, path, body) return HG().raw(HUB, plugin().store.hub.token, method, path, body) end
local function hubGame(id) local got = select(2, will("GET", "/api/v1/games/" .. id)); return type(got) == "table" and got.game or {} end
-- (what the cards say: gzreader_gamefriendsscreen.lua)
local function cardTexts(w)
    local t = {}
    for _i, d in ipairs(w and w.draw or {}) do
        for _j, k in ipairs({ "label", "name", "line", "score", "pill", "lines" }) do
            if type(d[k]) == "table" and d[k].text then t[#t + 1] = d[k].text end
        end
    end
    return table.concat(t, " | ")
end
local function cardOf(w, id)
    for i, c in ipairs(w and w.cards or {}) do if c.d.kind == "game" and c.d.game == id then return c, i end end
end
local function rowsOf(d)
    local rows = {}
    for _j, row in ipairs(d and d.buttons or {}) do rows[#rows + 1] = row[1].text end
    return table.concat(rows, " | ")
end
local function pick(d, text)
    for _j, row in ipairs(d and d.buttons or {}) do if row[1].text == text then row[1].callback(); return true end end
    return false
end
-- (A game's card pressed: a tap on its key where the screen is touched; with keys, Press, which asks what to do)
local function pressCard(E, w, id)
    local c, i = cardOf(w, id)
    if not c then return false end
    if w.touch then
        local k = c.d.close
        if not k then return false end
        E.key = k.label.text
        w:onFcTap(nil, { pos = { x = w.dimen.x + k.x + math.floor(k.w / 2), y = w.dimen.y + k.y + math.floor(k.h / 2) } })
        return true
    end
    w.focus = i
    w:onFcPress()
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
    local ok, err = require("gzreader_hub").connect(p, HUB, CODE_MAYA)
    local code, data = HG().raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_WILL, name = "Will's Kindle" })
    _G.GZ_WILL_TOKEN = type(data) == "table" and data.token
    local who = select(2, will("GET", "/api/v1/people"))
    E.will = type(who) == "table" and tonumber(who.me)
    local me = select(2, maya("GET", "/api/v1/people"))
    E.maya = type(me) == "table" and tonumber(me.me)
    check(E, ok == true and code == 201 and E.maya ~= nil and E.will ~= nil and E.maya ~= E.will, "this Kindle joins the hub as Maya; Will's device joins too " .. tostring(err))
    -- a Mancala game Will started (his turn) and one Maya started (hers), each with the other in it; and a Bingo room of Will's
    local setup = require("gzreader_mancalaroom").setup()
    local his = select(2, will("POST", "/api/v1/games", { kind = "mancala", open = true, setup = setup, turn = E.will }))
    local hers = select(2, maya("POST", "/api/v1/games", { kind = "mancala", open = true, setup = setup, turn = E.maya }))
    local Bingo = require("gzreader_bingoroom")
    local hall = select(2, will("POST", "/api/v1/games", { kind = "bingo", open = true, setup = Bingo.setup() }))
    E.his, E.hers, E.hall = his.game.id, hers.game.id, hall.game.id
    local c1 = maya("POST", "/api/v1/games/" .. E.his .. "/join", { join = true })
    local c2 = will("POST", "/api/v1/games/" .. E.hers .. "/join", { join = true })
    local c3 = maya("POST", "/api/v1/games/" .. E.hall .. "/join", { join = true })
    check(E, c1 == 200 and c2 == 200 and c3 == 200, "two Mancala games on the hub, one Will started and one Maya started; and a Bingo room of Will's with Maya in it")
    GF().showGames(p, "mancala")
end, after = 8 })
add({ shot = "leave-1-your-games" })
add({ fn = function(E)
    local m = find("gz_friends")
    local said = cardTexts(m)
    local c = cardOf(m, E.hers)
    local g = m and m.sorted.yours[1]
    check(E, m ~= nil and m.tab == "yours" and c ~= nil and g and g.id == E.hers and g.may_close == true and g.leave ~= nil and g.leave.how == "forfeit" and g.leave.to == E.will
        and ((m.touch and c.d.close ~= nil and c.d.close.label.text == "Leave game") or (not m.touch and c.d.close == nil)),
        "Your online games, Your turn: the game Maya started, with Will in it: Leave game on its card where the screen is touched (" .. said .. ")")
    E.pressed = pressCard(E, m, E.hers)
end, after = 3 })
add({ shot = "leave-2-yours-to-close-too" })
add({ fn = function(E)
    local m = find("gz_friends")
    local d = top()
    local rows, title = rowsOf(d), tostring(d and d.title)
    check(E, E.pressed and d ~= m and ((m.touch and rows == "Leave the game | Close it for everyone… | Cancel" and title == "Leave Mancala with will?\n\nYou forfeit the game, and will wins.")
        or (not m.touch and rows == "Open | Leave the game… | Close the game… | Cancel")),
        "a game that's hers to close too: asked which (" .. rows .. ")" .. (m.touch and (": " .. title:gsub("\n", " / ")) or ""))
    pick(d, "Cancel")
    check(E, hubGame(E.hers).state == "playing", "Cancel: nothing left, nothing closed")
    -- the game Will started: under Their turn
    m.tab = "theirs"; m:rebuild()
    local c = cardOf(m, E.his)
    local g = m.sorted.theirs[1]
    check(E, c ~= nil and g and g.id == E.his and g.may_close == false and g.leave ~= nil and g.leave.how == "forfeit"
        and ((m.touch and c.d.close ~= nil and c.d.close.label.text == "Leave game") or (not m.touch and c.d.close == nil)),
        "Their turn: the game Will started: not hers to close, and hers to leave (" .. cardTexts(m) .. ")")
    pressCard(E, m, E.his)
    if not m.touch then
        E.key_rows = rowsOf(top())
        pick(top(), "Leave the game…")
    end
end, after = 3 })
add({ shot = "leave-3-ask" })
add({ fn = function(E)
    local m = find("gz_friends")
    local box = top()
    local text = tostring(box and box.text)
    check(E, box ~= m and text == "Leave Mancala with will?\n\nYou forfeit the game, and will wins." and box.ok_text == "Leave the game" and box.cancel_text == "Cancel"
        and (m.touch or E.key_rows == "Open | Leave the game… | Cancel"),
        "Leave game asks first, and says it's a forfeit and who wins (" .. text:gsub("\n", " / ") .. ")" .. (m.touch and "" or "; with keys, Press on the card asked: " .. tostring(E.key_rows)))
    -- Cancel: nothing is left
    if box and box ~= m then UIM():close(box) end
    check(E, hubGame(E.his).state == "playing", "Cancel: the game goes on")
    pressCard(E, m, E.his)
    if not m.touch then pick(top(), "Leave the game…") end
    local again = top()
    if again and again ~= m and again.ok_callback then UIM():close(again); again.ok_callback() end
end, after = 8 })
add({ shot = "leave-4-left" })
add({ fn = function(E)
    local m = find("gz_friends")
    local g = hubGame(E.his)
    local events = select(2, will("GET", "/api/v1/games/" .. E.his .. "/events?after=0"))
    local resigned = false
    for _i, e in ipairs(type(events) == "table" and events.events or {}) do if e.kind == "resign" and tonumber(e.by) == E.maya then resigned = true end end
    check(E, g.state == "over" and type(g.result) == "table" and tonumber(g.result.winner) == E.will and tonumber(g.result.resigned) == E.maya and g.result.closed == nil and resigned,
        "Leave the game: over at the hub, Will's win; his device hears it as her giving up")
    check(E, m ~= nil and #m.sorted.theirs == 0 and #m.sorted.done == 1 and GF().outcome(m.sorted.done[1], E.maya) == "lost" and m.sorted.done[1].leave == nil,
        "the list is fetched again: nothing under Their turn now, and the game is among the finished ones")
    m.tab = "done"; m:rebuild()
end, after = 3 })
add({ shot = "leave-5-finished" })
add({ fn = function(E)
    local m = find("gz_friends")
    local said = cardTexts(m)
    check(E, said:find("LOST", 1, true) ~= nil and m.cards[1] ~= nil and m.cards[1].d.close == nil, "Finished: the game, as Lost, with nothing more to leave (" .. said .. ")")
    -- her own game: Leave the game, from under what leaving does
    m.tab = "yours"; m:rebuild()
    pressCard(E, m, E.hers)
    local d = top()
    if m.touch then
        pick(d, "Leave the game")
    else
        pick(d, "Leave the game…")
        local box = top()
        if box and box ~= m and box.ok_callback then UIM():close(box); box.ok_callback() end
    end
end, after = 8 })
add({ fn = function(E)
    local g = hubGame(E.hers)
    check(E, g.state == "over" and type(g.result) == "table" and tonumber(g.result.winner) == E.will and tonumber(g.result.resigned) == E.maya and g.result.closed == nil,
        "her own game left: a forfeit, Will's win; it isn't a closed game")
    local m = find("gz_friends")
    if m then UIM():close(m) end
    -- the Bingo room: not begun, so there's nothing to forfeit
    GF().showGames(plugin(), "bingo")
end, after = 8 })
add({ fn = function(E)
    local m = find("gz_friends")
    local g
    for _k, name in ipairs({ "yours", "theirs" }) do
        for _i, x in ipairs(m and m.sorted[name] or {}) do if x.id == E.hall then g = x; m.tab = name end end
    end
    if m then m:rebuild() end
    check(E, g ~= nil and g.leave ~= nil and g.leave.how == "room" and g.leave.heir == nil and g.may_close == false, "the Bingo room in Your online games: hers to leave")
    pressCard(E, m, E.hall)
    if m and not m.touch then pick(top(), "Leave the game…") end
end, after = 3 })
add({ shot = "leave-6-bingo-ask" })
add({ fn = function(E)
    local m = find("gz_friends")
    local box = top()
    local text = tostring(box and box.text)
    check(E, box ~= m and text == "Leave Bingo with will?\n\nIt hasn't begun, so there's nothing to forfeit: you just leave it.",
        "a room that hasn't begun: nothing to forfeit (" .. text:gsub("\n", " / ") .. ")")
    if box and box ~= m and box.ok_callback then UIM():close(box); box.ok_callback() end
end, after = 8 })
add({ fn = function(E)
    local g = hubGame(E.hall)
    local events = select(2, will("GET", "/api/v1/games/" .. E.hall .. "/events?after=0"))
    local left = false
    for _i, e in ipairs(type(events) == "table" and events.events or {}) do if e.kind == "left" and tonumber(e.by) == E.maya then left = true end end
    check(E, g.state == "playing" and #g.players == 1 and tonumber(g.players[1]) == E.will and tonumber(g.by) == E.will and left,
        "Maya's out of the room: it goes on at the hub as Will's, and his device is told she left")
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    check(E, logged:find("friends: leaving game " .. E.his .. " -> 200 forfeit", 1, true) ~= nil and logged:find("friends: leaving game " .. E.hall .. " -> 200 room", 1, true) ~= nil
        and not logged:find("will wins", 1, true), "the log says which games were left, by their numbers, and how; no one's name")
    local m = find("gz_friends")
    if m then UIM():close(m) end
    local out = io.open(E.out .. "/leave-games-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
