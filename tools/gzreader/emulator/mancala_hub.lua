-- Mancala with someone on the device hub (gzreader_mancalaroom.lua, the board
-- in gzreader_mancalascreen.lua): this Kindle joins a real hub as Will; Maya
-- plays from outside (her own device token, through the hub's API), choosing
-- as the computer would. The board asks how to play; Will starts a game;
-- Maya joins (the open board hears it from the hub); Will sows and goes
-- again; they take turns to the end, which the hub and the board's history
-- both have.
--   bingo_hub.sh <tree>/koreader <out> [model] mancala_hub
-- Checks in <out>/mancala-hub-checks.txt.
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
local function board() return require("gzreader_mancalascreen").instance end
local function MR() return require("gzreader_mancalaroom") end
local function Ma() return require("gzreader_mancala") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end

-- Maya's move, as the computer would choose it, on top of the newest event
local function mayaMoves(room)
    local g = { pits = {}, turn = room.g.turn, moves = room.g.moves }
    for i = 1, 14 do g.pits[i] = room.g.pits[i] end
    local pit = Ma().choose(g, 3)
    Ma().sow(g, pit)
    local body = { kind = "move", after = room.seq, body = { pit = pit }, turn = room.players[g.turn] }
    if g.over then body.over = { winner = g.winner == 0 and 0 or room.players[g.winner], stores = { g.pits[7], g.pits[14] } } end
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
add({ fn = function(E) E.board:play("mancala") end, after = 3 })
add({ shot = "mancala-hub-1-ask" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    check(E, table.concat(texts, " | ") == "Your online games | New game with friends… | Open game (anyone on your hub can join) | Hand this Kindle to a friend… | New game vs computer | Cancel", "Mancala on a Kindle joined to a hub: the computer, or someone on the hub? (" .. table.concat(texts, " | ") .. ")")
    UIM():close(d)
    MR().start(plugin(), function(room)
        require("gzreader_mancalascreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "mancala-hub-2-waiting" })
add({ fn = function(E)
    local b = board()
    E.room = b and b.room
    check(E, E.room ~= nil and #E.room.players == 1 and MR().labels(E.room).top == "WAITING FOR SOMEONE TO JOIN", "a game of Will's: waiting for someone to join")
    b:sow(3)
    check(E, b.note == "Wait for someone to join." and E.room.g.moves == 0, "no sowing until someone has joined")
    local list = select(2, maya("GET", "/api/v1/games"))
    local game = type(list) == "table" and list.games and list.games[1]
    check(E, game and game.kind == "mancala" and game.seats == 2, "Maya's device sees Will's game on the hub, a game for two")
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
end, after = 8 })
add({ shot = "mancala-hub-3-joined" })
add({ fn = function(E)
    local b = board()
    check(E, #E.room.players == 2 and b.lines[#b.lines] == "Maya joined. Your turn." and MR().labels(E.room).bottom:find("your turn", 1, true) ~= nil,
        "the open board hears it from the hub: Maya joined, Will's turn (" .. tostring(b.lines[#b.lines]) .. ")")
    b:sow(3)
end, after = 6 })
add({ shot = "mancala-hub-4-again" })
add({ fn = function(E)
    check(E, E.room.g.pits[7] == 1 and board().lines[1] == "You sowed 4 stones from pit 3. You go again.", "Will sows pit 3 and goes again (" .. tostring(board().lines[1]) .. ")")
end, after = 1 })
-- they take turns: Will on the board, Maya from outside
for _i = 1, 90 do
    add({ fn = function(E)
        local b = board()
        local r = E.room
        if not b or MR().view(r).over or r.sending then return end
        if MR().myTurn(r) then
            b:sow(MR().turned(r, Ma().choose(r.g, 2)))
        elseif r.g.turn == 2 and #r.players == 2 then
            mayaMoves(r)
            b:fetch()
        end
    end, after = 2 })
end
add({ wait = 6 })
add({ shot = "mancala-hub-5-over" })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local g = type(got) == "table" and got.game or {}
    local v = MR().view(E.room)
    check(E, v.over and g.state == "over" and type(g.result) == "table" and g.result.winner == E.room.winner and g.result.stores[1] == v.pits[7],
        "played to the end: the board and the hub agree (" .. tostring(v.pits[7]) .. " to " .. tostring(v.pits[14]) .. ")")
    local entry = require("gzreader_gameboard").store(plugin()).history[1]
    if E.room.winner == E.room.me then
        check(E, entry and entry.k == "mancala" and tostring(entry.s):find("against Maya", 1, true), "Will won: in the board's history: " .. tostring(entry and entry.s))
    else
        check(E, require("gzreader_gameboard").store(plugin()).mancala_room == nil, "Will didn't win; the game is no longer kept")
    end
    local f = io.open(E.out .. "/mancala-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
