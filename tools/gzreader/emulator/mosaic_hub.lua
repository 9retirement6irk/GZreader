-- Mosaic with someone on the device hub (gzreader_mosaicroom.lua, the table
-- in gzreader_mosaicscreen.lua): this Kindle joins a real hub as Will; Maya
-- plays from outside (her own device token, through the hub's API), choosing
-- as the computer would. The game's menu offers the hub; Will starts a game;
-- Maya joins (the open table hears it); they take turns to the end, which
-- the table and the hub both have.
--   bingo_hub.sh <tree>/koreader <out> [model] mosaic_hub
-- Checks in <out>/mosaic-hub-checks.txt.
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
local function table_() return require("gzreader_mosaicscreen").instance end
local function OR() return require("gzreader_mosaicroom") end
local function Mo() return require("gzreader_mosaic") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end

-- Maya's move, as the computer would choose it, on top of the newest event
local function mayaMoves(room)
    local g = room.g
    local c = Mo().choose(g)
    local after = require("gzreader_mosaicroom") and (function()
        local function copy(v) if type(v) ~= "table" then return v end local o = {} for k, x in pairs(v) do o[k] = copy(x) end return o end
        return copy(g)
    end)()
    Mo().take(after, c.from, c.kind, c.row)
    local body = { kind = "move", after = room.seq, body = { from = c.from, kind = c.kind, row = c.row }, turn = room.players[after.turn] }
    if after.over then body.over = { winner = after.winner == 0 and 0 or room.players[after.winner], scores = { after.players[1].score, after.players[2].score } } end
    return maya("POST", "/api/v1/games/" .. room.id .. "/events", body)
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
add({ fn = function(E) E.board:play("mosaic") end, after = 3 })
add({ shot = "mosaic-hub-1-ask" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    check(E, table.concat(texts, " | "):find("Open game (anyone on your hub can join)", 1, true) ~= nil and table.concat(texts, " | "):find("New game vs computer", 1, true) ~= nil,
        "Mosaic on a Kindle joined to a hub: the computer, or someone on the hub? (" .. table.concat(texts, " | ") .. ")")
    UIM():close(d)
    OR().start(plugin(), function(room)
        require("gzreader_mosaicscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "mosaic-hub-2-waiting" })
add({ fn = function(E)
    local t = table_()
    E.room = t and t.room
    check(E, E.room ~= nil and #E.room.players == 1 and t.lines[1]:find("Waiting for someone", 1, true) ~= nil, "a game of Will's: waiting for someone to join")
    local list = select(2, maya("GET", "/api/v1/games"))
    local game
    for _i, g in ipairs(type(list) == "table" and list.games or {}) do if g.kind == "mosaic" then game = g end end
    check(E, game and game.seats == 2, "Maya's device sees Will's Mosaic game on the hub, a game for two")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
end, after = 8 })
add({ shot = "mosaic-hub-3-joined" })
add({ fn = function(E)
    local t = table_()
    check(E, #E.room.players == 2 and t.lines[#t.lines] == "Maya joined. Your turn.", "the open table hears it from the hub: Maya joined, Will's turn (" .. tostring(t.lines[#t.lines]) .. ")")
    local c = Mo().choose(E.room.g)
    t.sel = { from = c.from, kind = c.kind }
    t:lay(c.row)
end, after = 6 })
add({ shot = "mosaic-hub-4-first" })
for _i = 1, 140 do
    add({ fn = function(E)
        local t = table_()
        local r = E.room
        if not t or OR().view(r).over or r.sending then return end
        if OR().myTurn(r) then
            local c = Mo().choose(r.g)
            t.sel = { from = c.from, kind = c.kind }
            t:lay(c.row)
        elseif #r.players == 2 and r.g.turn == 2 then
            mayaMoves(r)
            t:fetch()
        end
        if _i == 6 then E.mid = true end
    end, after = 2 })
    if _i == 8 then add({ shot = "mosaic-hub-5-playing" }) end
end
add({ wait = 6 })
add({ shot = "mosaic-hub-6-over" })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local g = type(got) == "table" and got.game or {}
    local v = OR().view(E.room)
    check(E, v.over and g.state == "over" and type(g.result) == "table" and g.result.winner == E.room.winner and g.result.scores[1] == E.room.g.players[1].score,
        "played to the end: the table and the hub agree (" .. tostring(v.players[1].score) .. " to " .. tostring(v.players[2].score) .. ")")
    local f = io.open(E.out .. "/mosaic-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
