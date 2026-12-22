-- Friends and several games at once on a real hub (gzreader_gamefriends.lua):
-- this Kindle joins as Will; Maya, from outside (her own device token),
-- invites Will to Word Tiles and to Mancala. The board's Friends card says
-- so; Friends lists the invites and Maya; Will plays the Word Tiles one and
-- says no to Mancala; he invites Maya to a second Word Tiles game; Your
-- games lists both, and his invite can be taken back.
--   bingo_hub.sh <tree>/koreader <out> [model] friends_hub
-- Checks in <out>/friends-hub-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function GF() return require("gzreader_gamefriends") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
-- what the cards say (gzreader_gamefriendsscreen.lua)
local function texts(w)
    local t = {}
    for _i, d in ipairs(w and w.draw or {}) do
        for _j, k in ipairs({ "label", "name", "line", "score", "pill", "lines" }) do
            if type(d[k]) == "table" and d[k].text then t[#t + 1] = d[k].text end
        end
    end
    return t
end
local function cardOf(w, pred)
    for _i, c in ipairs(w and w.cards or {}) do if pred(c.d) then return c end end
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
    local _, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local _, people = maya("GET", "/api/v1/people")
    for _i, q in ipairs(people.people or {}) do if q.id ~= people.me then E.will = q.id end end
    E.maya = people.me
    -- Maya asks Will to Word Tiles and to Mancala
    local Wt, Ma = require("gzreader_wordtilesroom"), require("gzreader_mancalaroom")
    local _, g1 = maya("POST", "/api/v1/games", { kind = "wordtiles", invite = { E.will }, setup = Wt.setup(2), turn = E.maya })
    local _, g2 = maya("POST", "/api/v1/games", { kind = "mancala", invite = { E.will }, setup = Ma.setup(), turn = E.maya })
    E.g1, E.g2 = g1.game and g1.game.id, g2.game and g2.game.id
    check(E, ok == true and E.g1 and E.g2, "Will on the hub; Maya invites him to Word Tiles and Mancala " .. tostring(err))
    require("gzreader_hub").checkin(p, { force = true })
end, after = 1 })
add({ wait_for = function() return GF().counts(plugin()).invites == 2 end, timeout = 15 })
add({ shot = "friends-0-alert", after = 0.5 })
add({ fn = function(E)
    local c = GF().counts(plugin())
    check(E, c.invites == 2, "the check-in brings the invites (" .. c.invites .. ")")
    E.board = require("gzreader_gameboardscreen").showTab(plugin())
    -- Tap before waiting for the whole Scribe screen to repaint under the timed bar.
    local card = E.board.foot.friends
    check(E, card and card.invites == 2, "the board's Friends card")
    if require("gzreader_downloadbanner").on() then
        local b = find("game invite banner")
        check(E, b and b.done and b.text == "2 new game invites" and b.button == "Open", "new invites on the top bar with Open")
        if b then
            local x, y = b:cancelBox()
            b:tapped({ ges = "tap", pos = { x = x + 1, y = y + 1 } })
            return
        end
    end
    card.run()
end, after = 0.1 })
add({ shot = "friends-1-board", after = 6 })
add({ shot = "friends-2-list" })
add({ fn = function(E)
    local m = find("gz_friends")
    local t = texts(m)
    local all = table.concat(t, " | ")
    check(E, all:find("Maya invites you to Word Tiles", 1, true) and all:find("Maya invites you to Mancala", 1, true) and all:find("Maya", 1, true),
        "Friends: the two invites, then Maya (" .. all .. ")")
    -- say no to Mancala (its card's Not now)
    for _i, row in ipairs(m.sorted.invites) do if row.kind == "mancala" then m:act("no", row) end end
end, after = 6 })
add({ fn = function(E)
    local _, g = maya("GET", "/api/v1/games/" .. E.g2)
    check(E, g.game and #g.game.invited == 0 and #g.game.players == 1, "Not now: Will's invite to Mancala is gone")
    -- A new invite while Friends stays open. No manual check-in or reopening.
    local _, more = maya("POST", "/api/v1/games", { kind = "mancala", invite = { E.will },
        setup = require("gzreader_mancalaroom").setup(), turn = E.maya })
    E.more = more.game.id
end, after = 1 })
add({ wait_for = function(E)
    local m = find("gz_friends")
    for _i, row in ipairs(m.sorted.invites) do if row.id == E.more then return true end end
end, timeout = 24 })
add({ fn = function(E)
    local m = find("gz_friends")
    check(E, #m.sorted.invites == 2 and E.board.foot.friends.invites == 2, "Friends and the board pick up a new invite while open")
    maya("POST", "/api/v1/games/" .. E.more .. "/uninvite", { who = E.will })
    -- Play on the Word Tiles card
    for _i, row in ipairs(m and m.sorted.invites or {}) do if row.kind == "wordtiles" then m:act("play", row) end end
end, after = 10 })
add({ shot = "friends-3-joined" })
add({ fn = function(E)
    local _, g = maya("GET", "/api/v1/games/" .. E.g1)
    local t = require("gzreader_wordtilesscreen").instance
    check(E, g.game and #g.game.players == 2 and #g.game.invited == 0 and t ~= nil, "Play: Will joins Maya's Word Tiles game; its table opens")
    if t then UIM():close(t) end
end, after = 4 })
add({ fn = function(E)
    -- a second game of Word Tiles: Will asks Maya, a turn within a day
    GF().invite(plugin(), "wordtiles", { E.maya }, function(room)
        E.room2 = room
        require("gzreader_wordtilesscreen").show(plugin(), { room = room })
    end, 1)
end, after = 10 })
add({ shot = "friends-4-invited" })
add({ fn = function(E)
    check(E, E.room2 and E.room2.id ~= E.g1 and E.room2.pace == 1, "Will starts a second Word Tiles game, with Maya asked, a turn within a day")
    local t = require("gzreader_wordtilesscreen").instance
    if t then UIM():close(t) end
    local m = find("gz_friends")
    if m then UIM():close(m) end
    -- (Maya's device tells the hub what the first game looks like: its glance, a few words laid)
    local cells = {}
    for i = 1, 225 do cells[i] = "0" end
    for _i, i in ipairs({ 98, 99, 100, 101, 102, 113, 128, 143, 85, 70, 55 }) do cells[i] = "1" end
    maya("POST", "/api/v1/games/" .. E.g1 .. "/glance", { glance = { scores = { [tostring(E.maya)] = 48, [tostring(E.will)] = 0 }, board = table.concat(cells) } })
    GF().showGames(plugin(), "wordtiles")
end, after = 8 })
add({ shot = "friends-5-your-games" })
add({ fn = function(E)
    local m = find("gz_friends")
    check(E, m and m.tab == "yours" and table.concat(texts(m), " | "):find("Nothing waiting on you", 1, true),
        "Your games, Your turn: nothing waiting on Will (" .. table.concat(texts(m), " | ") .. ")")
    m.tab = "theirs"; m:rebuild()
    local card = cardOf(m, function(d) return d.kind == "game" and d.board ~= nil end)
    check(E, card ~= nil and table.concat(texts(m), " | "):find("Maya 48", 1, true), "Their turn: the first game's card with its mini board and the scores from its glance")
end, after = 3 })
add({ shot = "friends-6-their-turn" })
add({ fn = function(E)
    local m = find("gz_friends")
    local all = table.concat(texts(m), " | ")
    check(E, all:find("waiting for Maya to say yes", 1, true) and all:find("INVITED", 1, true),
        "Your games, Their turn: the new game, waiting for Maya (" .. all .. ")")
    -- take the invite back
    E.found = nil
    require("gzreader_hubgames").request(plugin(), "GET", "/api/v1/games/" .. E.room2.id, nil, function(_code, data)
        GF().cancelInvites(plugin(), { id = E.room2.id, invited = data.game.invited }, function() E.found = true end)
    end)
end, after = 6 })
add({ fn = function(E)
    local _, g = maya("GET", "/api/v1/games")
    local still = false
    for _i, x in ipairs(g.games or {}) do if x.id == E.room2.id then still = true end end
    check(E, E.found and not still, "Cancel the invite: Maya isn't asked any more")
    local f = io.open(E.out .. "/friends-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
