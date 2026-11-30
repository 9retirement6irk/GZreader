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
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function GF() return require("gzreader_gamefriends") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function texts(menu)
    local t = {}
    for _i, it in ipairs(menu and menu.item_table or {}) do t[#t + 1] = it.text .. (it.mandatory and (" [" .. it.mandatory .. "]") or "") end
    return t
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
end, after = 6 })
add({ fn = function(E)
    local c = GF().counts(plugin())
    check(E, c.invites == 2, "the check-in brings the invites (" .. c.invites .. ")")
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
add({ shot = "friends-1-board" })
add({ fn = function(E)
    check(E, E.board.friends ~= nil and E.board.friends.invites == 2, "the board's Friends card")
    E.board.friends.run()
end, after = 6 })
add({ shot = "friends-2-list" })
add({ fn = function(E)
    local m = find("gz_friends")
    local t = texts(m)
    local all = table.concat(t, " | ")
    check(E, all:find("Maya invites you to Word Tiles", 1, true) and all:find("Maya invites you to Mancala", 1, true) and all:find("Maya", 1, true),
        "Friends: the two invites, then Maya (" .. all .. ")")
    -- say no to Mancala
    for _i, it in ipairs(m.item_table) do if it.text:find("Mancala", 1, true) then it.callback() end end
end, after = 3 })
add({ fn = function(E)
    local d = top()
    for _i, row in ipairs(d.buttons or {}) do if row[1].text:find("Not now", 1, true) then row[1].callback() end end
end, after = 6 })
add({ fn = function(E)
    local _, g = maya("GET", "/api/v1/games/" .. E.g2)
    check(E, g.game and #g.game.invited == 0 and #g.game.players == 1, "Not now: Will's invite to Mancala is gone")
    local m = find("gz_friends")
    for _i, it in ipairs(m and m.item_table or {}) do if it.text:find("Word Tiles", 1, true) and it.callback then it.callback() end end
end, after = 3 })
add({ fn = function(E)
    local d = top()
    for _i, row in ipairs(d.buttons or {}) do if row[1].text == "Play" then row[1].callback() end end
end, after = 10 })
add({ shot = "friends-3-joined" })
add({ fn = function(E)
    local _, g = maya("GET", "/api/v1/games/" .. E.g1)
    local t = require("gzreader_wordtilesscreen").instance
    check(E, g.game and #g.game.players == 2 and #g.game.invited == 0 and t ~= nil, "Play: Will joins Maya's Word Tiles game; its table opens")
    if t then UIM():close(t) end
end, after = 4 })
add({ fn = function(E)
    -- a second game of Word Tiles: Will asks Maya
    GF().invite(plugin(), "wordtiles", { E.maya }, function(room)
        E.room2 = room
        require("gzreader_wordtilesscreen").show(plugin(), { room = room })
    end)
end, after = 10 })
add({ shot = "friends-4-invited" })
add({ fn = function(E)
    check(E, E.room2 and E.room2.id ~= E.g1, "Will starts a second Word Tiles game, with Maya asked")
    local t = require("gzreader_wordtilesscreen").instance
    if t then UIM():close(t) end
    local m = find("gz_friends")
    if m then UIM():close(m) end
    GF().showGames(plugin(), "wordtiles")
end, after = 8 })
add({ shot = "friends-5-your-games" })
add({ fn = function(E)
    local m = find("gz_friends")
    local all = table.concat(texts(m), " | ")
    check(E, all:find("New game with friends", 1, true) and all:find("waiting for Maya to say yes", 1, true) and all:find("Word Tiles with Maya", 1, true),
        "Your games: both Word Tiles games, one waiting for Maya (" .. all .. ")")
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
