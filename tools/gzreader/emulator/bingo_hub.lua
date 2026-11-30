-- Bingo with people on the device hub (gzreader_bingoroom.lua, gzreader_hubgames.lua,
-- the hall in gzreader_bingoscreen.lua): this Kindle joins a real hub as Will;
-- Maya plays from outside (her own device token, through the hub's API).
-- The board asks how to play; Will starts a room; Maya joins (the hall hears
-- it from the hub while open); Maya calls a ball (the hub draws it); a claim
-- of Maya's that isn't a line; Will calls and daubs to a line; the room ends
-- with him the winner, in the hub and in the board's history.
--   bingo_hub.sh <tree>/koreader <out> [model]   (starts the hub and makes the codes)
-- Checks in <out>/bingo-hub-checks.txt.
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
local function hall() return require("gzreader_bingoscreen").instance end
-- Maya, from outside: her device's token and the hub's API
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end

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
add({ fn = function(E) E.board:play("bingo") end, after = 3 })
add({ shot = "bingo-hub-1-ask" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    check(E, table.concat(texts, " | ") == "Your online games | New game with friends… | Open game (anyone on your hub can join) | Hand this Kindle to a friend… | New game on my own | Cancel", "Bingo on a Kindle joined to a hub: on my own, or with people on the hub? (" .. table.concat(texts, " | ") .. ")")
    UIM():close(d)
    -- (Start a room, as "New online game" → "Start a room" does)
    require("gzreader_bingoroom").start(plugin(), function(room)
        require("gzreader_bingoscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "bingo-hub-2-room" })
add({ fn = function(E)
    local h = hall()
    E.room = h and h.room
    check(E, E.room ~= nil and #E.room.players == 1 and #E.room.calls == 0, "a room of Will's own: waiting for others to join")
    local list = select(2, maya("GET", "/api/v1/games"))
    local game = type(list) == "table" and list.games and list.games[1]
    check(E, game and game.kind == "bingo" and game.open == true, "Maya's device sees Will's room on the hub")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
end, after = 8 })
add({ shot = "bingo-hub-3-joined" })
add({ fn = function(E)
    check(E, #E.room.players == 2 and hall().note == "Maya joined.", "the open hall hears it from the hub: Maya joined (" .. tostring(hall().note) .. ")")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/draw", { count = 1 })
end, after = 8 })
add({ fn = function(E)
    check(E, #E.room.calls == 1, "Maya calls: the hub draws the ball, and Will's hall shows it")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/events", { kind = "claim", body = { line = 1 } })
end, after = 8 })
add({ shot = "bingo-hub-4-false-claim" })
add({ fn = function(E)
    check(E, not E.room.winner and hall().note == "Maya called BINGO, but it wasn't a line. Play on.", "Maya's claim isn't a line: the hall says so, and play goes on")
end, after = 1 })
-- Will calls and daubs until he has a line (Maya doesn't daub)
for _i = 1, 75 do
    add({ fn = function(E)
        local h = hall()
        if not h or E.room.winner then return end
        for sq = 1, 25 do
            if E.room.marks:sub(sq, sq) == "0" and require("gzreader_bingoroom").isCalled(E.room, E.room.card[sq]) then
                h:daub(sq)
                if E.room.winner or h.note == "BINGO! Telling the room…" then return end
            end
        end
        h:call()
    end, after = 2 })
end
add({ wait = 6 })
add({ shot = "bingo-hub-5-won" })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local g = type(got) == "table" and got.game or {}
    local me = E.room.me
    check(E, E.room.winner == me and g.state == "over" and type(g.result) == "table" and g.result.winner == me,
        "Will's line: checked, and the room ended at the hub with him the winner in " .. tostring(E.room.won_at) .. " calls")
    local entry = require("gzreader_gameboard").store(plugin()).history[1]
    check(E, entry and entry.k == "bingo" and tostring(entry.s):find("against 1 other", 1, true), "in the board's history: " .. tostring(entry and entry.s))
    local f = io.open(E.out .. "/bingo-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
