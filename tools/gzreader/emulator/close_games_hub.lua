-- Closing a game from Your online games (gzreader_gamefriends.lua,
-- gzreader_gamefriendsscreen.lua): this Kindle joins a real hub as Will, who
-- manages it; Maya plays from outside (her own device token, through the
-- hub's API). Will has a Mancala game he started and one Maya started. Your
-- online games shows Close on both (his own, and hers because he manages the
-- hub). Close asks first; Cancel closes nothing; Close the game ends it at
-- the hub for both, with nobody winning, and it moves to Finished as Closed.
-- Where the screen is touched the card has a Close key; on a Kindle with
-- keys, Press on the card asks: Open, or Close the game.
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
-- (Close on a game's card: a tap on its key where the screen is touched; with keys, Press, then Close the game…)
local function pressClose(E, w, id)
    local c, i = cardOf(w, id)
    if not c then return false end
    if w.touch then
        local k = c.d.close
        if not k then return false end
        w:onFcTap(nil, { pos = { x = w.dimen.x + k.x + math.floor(k.w / 2), y = w.dimen.y + k.y + math.floor(k.h / 2) } })
        return true
    end
    w.focus = i
    w:onFcPress()
    local d = top()
    local rows = {}
    for _j, row in ipairs(d and d.buttons or {}) do rows[#rows + 1] = row[1].text end
    E.press_rows = table.concat(rows, " | ")
    for _j, row in ipairs(d and d.buttons or {}) do if row[1].text == "Close the game…" then row[1].callback(); return true end end
    return false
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
    check(E, m ~= nil and m.tab == "yours" and c ~= nil and said:find("YOUR TURN", 1, true) ~= nil and m.sorted.yours[1].may_close == true
        and ((m.touch and c.d.close ~= nil and c.d.close.label.text == "Close game") or (not m.touch and c.d.close == nil)),
        "Your online games, Your turn: Will's own game, his to close (a Close game key on its card where the screen is touched): " .. said)
    -- a game that isn't yours to close has no key (as the hub would say of one someone else started, to someone who manages nothing)
    m.sorted.yours[1].may_close = false
    m:rebuild()
    local plain = m.cards[1]
    check(E, plain ~= nil and plain.d.close == nil, "a game the hub doesn't call yours to close: no Close on its card")
    m.sorted.yours[1].may_close = true
    m:rebuild()
    E.asked = pressClose(E, m, E.mine)
end, after = 3 })
add({ shot = "close-2-ask" })
add({ fn = function(E)
    local m = find("gz_friends")
    local c = top()
    local text = tostring(c and c.text)
    check(E, E.asked and c ~= m and text:find("Close Mancala with Maya?", 1, true) ~= nil and text:find("It ends for everyone, and nobody wins.", 1, true) ~= nil
        and (m.touch or E.press_rows == "Open | Close the game… | Cancel"),
        "Close asks first, saying what it does (" .. text:gsub("\n", " / ") .. ")" .. (m.touch and "" or "; with keys, Press on the card asked: " .. tostring(E.press_rows)))
    -- Cancel: nothing is closed
    if c and c ~= m then UIM():close(c) end
    local got = select(2, maya("GET", "/api/v1/games/" .. E.mine))
    check(E, type(got) == "table" and got.game.state == "playing", "Cancel: the game goes on")
    pressClose(E, m, E.mine)
    local again = top()
    if again and again ~= m and again.ok_callback then UIM():close(again); again.ok_callback() end
end, after = 8 })
add({ shot = "close-3-closed" })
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
add({ shot = "close-4-finished" })
add({ fn = function(E)
    local m = find("gz_friends")
    local said = cardTexts(m)
    check(E, said:find("CLOSED", 1, true) ~= nil and m.cards[1] ~= nil and m.cards[1].d.close == nil, "Finished: the game, as Closed, with nothing more to close (" .. said .. ")")
    -- the game Maya started: Will's to close too, because he manages the hub
    m.tab = "theirs"; m:rebuild()
    local c = cardOf(m, E.hers)
    check(E, c ~= nil and m.sorted.theirs[1].may_close == true and (not m.touch or c.d.close ~= nil), "Their turn: the game Maya started, a manager's to close as well")
    pressClose(E, m, E.hers)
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
