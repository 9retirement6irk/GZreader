-- Closing a game from Your online games (gzreader_gamefriends.lua,
-- gzreader_gamefriendsscreen.lua): this Kindle joins a real hub as Will, who
-- manages it; Maya plays from outside (her own device token, through the
-- hub's API). Will has a Mancala game he started and one Maya started, each
-- with the other in it: both are his to close (his own, and hers because he
-- manages the hub). A game with someone else in it has Leave game on its
-- card, and Close is under it: Leave game says what leaving does and asks
-- which, Leave the game or Close it for everyone. Close asks again; Cancel
-- closes nothing; Close the game ends it at the hub for both, with nobody
-- winning, and it moves to Finished as Closed. On a Kindle with keys, Press
-- on the card asks: Open, Leave the game, or Close the game.
-- (Leaving a game: leave_games_hub.lua.)
--   bingo_hub.sh <tree>/koreader <out> [model] close_games_hub
-- Checks in <out>/close-games-hub-checks.txt.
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
local function GF() return require("gzreader_gamefriends") end
local function HG() return require("gzreader_hubgames") end
local function maya(method, path, body) return HG().raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function will(method, path, body) return HG().raw(HUB, plugin().store.hub.token, method, path, body) end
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
-- (A game's card pressed: a tap on its key where the screen is touched (Leave game, or Close game); with keys, Press.
-- Either way a list of what to do comes up, unless the key was Close game: that asks straight away)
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
-- (…and Close chosen from that list: Close it for everyone… under Leave game; with keys, Close the game…)
local function chooseClose(E, w)
    local d = top()
    E.rows, E.title = rowsOf(d), d and d.title
    return pick(d, w.touch and "Close it for everyone…" or "Close the game…")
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
    local me = select(2, will("GET", "/api/v1/people"))
    E.will = type(me) == "table" and tonumber(me.me)
    check(E, ok == true and code == 201 and E.maya ~= nil and E.will ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    -- a Mancala game Will started (his turn) and one Maya started (hers), each with the other in it
    local setup = require("gzreader_mancalaroom").setup()
    local mine = select(2, will("POST", "/api/v1/games", { kind = "mancala", open = true, setup = setup, turn = E.will }))
    local hers = select(2, maya("POST", "/api/v1/games", { kind = "mancala", open = true, setup = setup, turn = E.maya }))
    E.mine, E.hers = mine.game.id, hers.game.id
    local c1 = maya("POST", "/api/v1/games/" .. E.mine .. "/join", { join = true })
    local c2 = will("POST", "/api/v1/games/" .. E.hers .. "/join", { join = true })
    check(E, c1 == 200 and c2 == 200, "two Mancala games on the hub: one Will started, one Maya started")
    GF().showGames(p, "mancala")
end, after = 8 })
add({ shot = "close-1-your-games" })
add({ fn = function(E)
    local m = find("gz_friends")
    local said = cardTexts(m)
    local c = cardOf(m, E.mine)
    local g = m and m.sorted.yours[1]
    check(E, m ~= nil and m.tab == "yours" and c ~= nil and said:find("YOUR TURN", 1, true) ~= nil and g.may_close == true and g.leave ~= nil and g.leave.how == "forfeit"
        and ((m.touch and c.d.close ~= nil and c.d.close.label.text == "Leave game") or (not m.touch and c.d.close == nil)),
        "Your online games, Your turn: Will's own game with Maya in it: his to leave, and to close (a Leave game key on its card where the screen is touched): " .. said)
    -- what the hub says decides the key: nothing to leave or close, none; yours to close and no leaving it (a hub
    -- from before Leave game, or a challenge), Close game
    local leave = g.leave
    g.may_close, g.leave = false, nil
    m:rebuild()
    local plain = m.cards[1]
    g.may_close = true
    m:rebuild()
    local older = m.cards[1]
    check(E, plain ~= nil and plain.d.close == nil and older ~= nil and (not m.touch or (older.d.close ~= nil and older.d.close.label.text == "Close game")),
        "a game the hub doesn't call yours to leave or close: no key on its card; one that's only yours to close: Close game")
    g.leave = leave
    m:rebuild()
    E.pressed = pressCard(E, m, E.mine)
end, after = 3 })
add({ shot = "close-2-leave-or-close" })
add({ fn = function(E)
    local m = find("gz_friends")
    E.chose = chooseClose(E, m)
    check(E, E.pressed and E.chose and ((m.touch and E.key == "Leave game" and E.rows == "Leave the game | Close it for everyone… | Cancel"
            and tostring(E.title) == "Leave Mancala with Maya?\n\nYou forfeit the game, and Maya wins.")
        or (not m.touch and E.rows == "Open | Leave the game… | Close the game… | Cancel")),
        "the card's key asks what to do: " .. tostring(E.rows) .. (m.touch and (" (" .. tostring(E.title):gsub("\n", " / ") .. ")") or ""))
end, after = 3 })
add({ shot = "close-3-ask" })
add({ fn = function(E)
    local m = find("gz_friends")
    local c = top()
    local text = tostring(c and c.text)
    check(E, c ~= m and text:find("Close Mancala with Maya?", 1, true) ~= nil and text:find("It ends for everyone, and nobody wins.", 1, true) ~= nil,
        "Close asks first, saying what it does (" .. text:gsub("\n", " / ") .. ")")
    -- Cancel: nothing is closed
    if c and c ~= m then UIM():close(c) end
    local got = select(2, maya("GET", "/api/v1/games/" .. E.mine))
    check(E, type(got) == "table" and got.game.state == "playing", "Cancel: the game goes on")
    pressCard(E, m, E.mine)
    chooseClose(E, m)
    local again = top()
    if again and again ~= m and again.ok_callback then UIM():close(again); again.ok_callback() end
end, after = 8 })
add({ shot = "close-4-closed" })
add({ fn = function(E)
    local m = find("gz_friends")
    local got = select(2, maya("GET", "/api/v1/games/" .. E.mine))
    local g = type(got) == "table" and got.game or {}
    local events = select(2, maya("GET", "/api/v1/games/" .. E.mine .. "/events?after=0"))
    local closed_seen = false
    for _i, e in ipairs(type(events) == "table" and events.events or {}) do if e.kind == "closed" then closed_seen = true end end
    check(E, g.state == "over" and type(g.result) == "table" and g.result.closed == true and tonumber(g.result.by) == E.will and tonumber(g.result.winner) == nil and closed_seen,
        "Close the game: over at the hub for both, nobody winning; Maya's device is told it was closed")
    check(E, m ~= nil and #m.sorted.yours == 0 and #m.sorted.done == 1 and GF().outcome(m.sorted.done[1], E.will) == "closed" and cardTexts(m):find("Nothing waiting on you", 1, true) ~= nil,
        "the list is fetched again: nothing under Your turn now (" .. cardTexts(m) .. ")")
    m.tab = "done"; m:rebuild()
end, after = 3 })
add({ shot = "close-5-finished" })
add({ fn = function(E)
    local m = find("gz_friends")
    local said = cardTexts(m)
    check(E, said:find("CLOSED", 1, true) ~= nil and m.cards[1] ~= nil and m.cards[1].d.close == nil, "Finished: the game, as Closed, with nothing more to close (" .. said .. ")")
    -- the game Maya started: Will's to close too, because he manages the hub
    m.tab = "theirs"; m:rebuild()
    local c = cardOf(m, E.hers)
    check(E, c ~= nil and m.sorted.theirs[1].may_close == true and (not m.touch or c.d.close ~= nil), "Their turn: the game Maya started, a manager's to close as well")
    pressCard(E, m, E.hers)
    chooseClose(E, m)
    local box = top()
    if box and box ~= m and box.ok_callback then UIM():close(box); box.ok_callback() end
end, after = 8 })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.hers))
    local g = type(got) == "table" and got.game or {}
    check(E, g.state == "over" and type(g.result) == "table" and g.result.closed == true and tonumber(g.result.by) == E.will, "a manager closes a game someone else started")
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    check(E, logged:find("friends: closing game " .. E.mine .. " -> 200", 1, true) ~= nil and not logged:find("Maya", 1, true),
        "the log says which game was closed, by its number, and no one's name")
    local m = find("gz_friends")
    if m then UIM():close(m) end
    local out = io.open(E.out .. "/close-games-hub-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
