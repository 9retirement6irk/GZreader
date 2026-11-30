-- Word Tiles with people on the device hub (gzreader_wordtilesroom.lua, the
-- table in gzreader_wordtilesscreen.lua): this Kindle joins a real hub as
-- Will; Maya plays from outside (her own device token, through the hub's
-- API, choosing as the computer would). The board asks how to play; Will
-- starts a game for two; Maya joins and draws her seven; Will lays his word
-- on the table; Maya answers; a few turns each; Maya gives up, and Will has
-- the win, at the hub and in the board's history.
--   bingo_hub.sh <tree>/koreader <out> [model] wordtiles_hub
-- Checks in <out>/wordtiles-hub-checks.txt.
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
local function tbl() return require("gzreader_wordtilesscreen").instance end
local function WR() return require("gzreader_wordtilesroom") end
local function WT() return require("gzreader_wordtiles") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end

-- Maya's turn, from outside: her rack kept here, the board read from Will's table
local function mayaTurn(room)
    local best = WT().best(room.board, _G.GZ_MAYA_RACK, 3)
    local req = { kind = "move", after = room.seq, turn = room.me }
    if best then
        local tiles = {}
        for _i, t in ipairs(best.tiles) do tiles[#tiles + 1] = { i = t.i, l = t.l, b = t.blank or nil } end
        req.body, req.spend = { type = "play", tiles = tiles }, WT().spent(best.tiles)
        req.draw = math.min(#best.tiles, room.left)
        if req.draw == 0 then req.draw = nil end
    else
        req.body = { type = "pass" }
    end
    local code, data = maya("POST", "/api/v1/games/" .. room.id .. "/events", req)
    if code == 200 and best then
        _G.GZ_MAYA_RACK = WT().without(_G.GZ_MAYA_RACK, req.spend) .. table.concat(type(data.items) == "table" and data.items or {})
    end
    return code, best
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
    local code, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    check(E, ok == true and code == 201 and _G.GZ_MAYA_TOKEN ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    E.board = require("gzreader_gameboardscreen").show(p)
end, after = 8 })
add({ fn = function(E) E.board:play("wordtiles") end, after = 3 })
add({ shot = "wordtiles-hub-1-ask" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    check(E, table.concat(texts, " | ") == "Your online games | New game with friends… | Open game (anyone on your hub can join) | Hand this Kindle to a friend… | New game vs computer | Cancel", "Word Tiles on a Kindle joined to a hub: the computer, or people on the hub? (" .. table.concat(texts, " | ") .. ")")
    UIM():close(d)
    WR().start(plugin(), function(room)
        require("gzreader_wordtilesscreen").show(plugin(), { room = room, on_close = function() end })
    end, 2)
end, after = 10 })
add({ shot = "wordtiles-hub-2-waiting" })
add({ fn = function(E)
    local h = tbl()
    E.room = h and h.room
    check(E, E.room ~= nil and #E.room.rack == 7 and #E.room.players == 1 and WR().banner(E.room) == "waiting for 1 more player",
        "a game of Will's for two: his seven drawn, waiting for 1 more player")
    local list = select(2, maya("GET", "/api/v1/games"))
    local game = type(list) == "table" and list.games and list.games[1]
    check(E, game and game.kind == "wordtiles" and game.seats == 2, "Maya's device sees Will's game on the hub, a game for two")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
    local drew = select(2, maya("POST", "/api/v1/games/" .. E.room.id .. "/draw", { count = 7, private = true }))
    _G.GZ_MAYA_RACK = table.concat(type(drew) == "table" and drew.items or {})
end, after = 10 })
add({ shot = "wordtiles-hub-3-joined" })
add({ fn = function(E)
    local h = tbl()
    check(E, #E.room.players == 2 and E.room.held[E.room.players[2]] == 7 and WR().myTurn(E.room) and #_G.GZ_MAYA_RACK == 7,
        "the open table hears it from the hub: Maya joined and drew seven; Will's turn (" .. table.concat(h.lines, " ") .. ")")
    -- Will lays the computer's choice, tile by tile, on the table
    local best = WT().best(E.room.board, E.room.rack, 3)
    E.word = best
    for _i, t in ipairs(best and best.tiles or {}) do
        local used = h:usedTray()
        for k, l in ipairs(h.tray) do
            if not used[k] and l == (t.blank and "?" or t.l) then
                h:rackTile(k)
                if t.blank then h.blankAs[k] = t.l end
                h.placed[t.i] = k
                h.sel = nil
                break
            end
        end
    end
    check(E, best and h:preview() == best.score, "Will's word laid on the table: Play · " .. tostring(h:preview()))
end, after = 2 })
add({ shot = "wordtiles-hub-4-laid" })
add({ fn = function(E) tbl():play() end, after = 8 })
add({ fn = function(E)
    local said = table.concat(tbl().lines, " ")
    check(E, E.room.scores[E.room.me] == (E.word and E.word.score) and said:find("You played", 1, true) ~= nil and #E.room.rack == 7 and not WR().myTurn(E.room),
        "played, through the hub: scored, his rack filled again, Maya's turn (" .. said .. ")")
end, after = 1 })
-- a few turns each: Maya from outside, Will the computer's choice on his table
for _i = 1, 4 do
    add({ fn = function(E)
        if E.room.over or E.room.turn == E.room.me then return end
        local code = mayaTurn(E.room)
        E.maya_ok = (E.maya_ok or 0) + (code == 200 and 1 or 0)
        tbl():fetch()
    end, after = 6 })
    add({ fn = function(E)
        local h = tbl()
        if E.room.over or not WR().myTurn(E.room) then return end
        local best = WT().best(E.room.board, E.room.rack, 3)
        if best then h:turn("play", best.tiles) else h:turn("pass") end
    end, after = 6 })
end
add({ shot = "wordtiles-hub-5-turns" })
add({ fn = function(E)
    local h = tbl()
    local board_tiles = select(2, E.room.board:gsub("[^.]", ""))
    check(E, (E.maya_ok or 0) >= 3 and board_tiles >= 10 and not E.room.broken and E.room.scores[E.room.players[2]] ~= nil,
        "turns taken in turn, each checked on Will's table: " .. board_tiles .. " tiles on the board, " .. table.concat(h.lines, " "))
    maya("POST", "/api/v1/games/" .. E.room.id .. "/events", { kind = "resign", body = { by = E.room.players[2] }, over = { reason = "resign", by = E.room.players[2], winner = E.room.me } })
    h:fetch()
end, after = 8 })
add({ shot = "wordtiles-hub-6-over" })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local g = type(got) == "table" and got.game or {}
    local entry = require("gzreader_gameboard").store(plugin()).history[1]
    check(E, E.room.over and E.room.winner == E.room.me and g.state == "over" and table.concat(tbl().lines, " "):find("Maya gave up", 1, true) ~= nil,
        "Maya gives up: Will wins (" .. table.concat(tbl().lines, " ") .. ")")
    check(E, entry and entry.k == "wordtiles" and tostring(entry.s):find("against Maya, who gave up", 1, true), "in the board's history: " .. tostring(entry and entry.s))
    local f = io.open(E.out .. "/wordtiles-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
