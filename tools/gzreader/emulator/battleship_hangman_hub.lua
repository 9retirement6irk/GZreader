-- Battleship and Hangman with someone on the device hub (gzreader_battleshiproom.lua,
-- gzreader_hangmanroom.lua and their screens): this Kindle joins a real hub as
-- Will; Maya plays from outside (her own device token, through the hub's API).
-- Battleship: Will starts a game, Maya joins and places her fleet, Will places
-- his; a shot of his is answered by the hub at once; they fire in turns to the
-- end, when the hub shows what was left. Hangman: Will starts a game and is
-- asked for the word; Maya guesses it from outside; then Maya chooses a word
-- and Will guesses it on the board.
--   bingo_hub.sh <tree>/koreader <out> [model] battleship_hangman_hub
-- Checks in <out>/battleship-hangman-hub-checks.txt.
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
local function BR() return require("gzreader_battleshiproom") end
local function B() return require("gzreader_battleship") end
local function HR() return require("gzreader_hangmanroom") end
local function H() return require("gzreader_hangman") end
local function sea() return require("gzreader_battleshipscreen").instance end
local function gallows() return require("gzreader_hangmanscreen").instance end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function closeAwards()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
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
    local who = select(2, require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN or "none", "GET", "/api/v1/people"))
    _G.GZ_MAYA_ID = type(who) == "table" and tonumber(who.me)
    check(E, ok == true and code == 201 and _G.GZ_MAYA_TOKEN ~= nil, "this Kindle joins the hub as Will; Maya's device joins too " .. tostring(err))
    E.board = require("gzreader_gameboardscreen").show(p)
end, after = 8 })
add({ fn = function(E) E.board:play("battleship") end, after = 3 })
add({ shot = "bh-hub-1-ask" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    local said = table.concat(texts, " | ")
    check(E, said:find("New game with friends…", 1, true) and said:find("Open game (anyone on your hub can join)", 1, true) and said:find("New game vs computer", 1, true),
        "Battleship on a Kindle joined to a hub: the computer, or someone on the hub? (" .. said .. ")")
    UIM():close(d)
    BR().start(plugin(), function(room)
        require("gzreader_battleshipscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "bh-hub-2-waiting" })
add({ fn = function(E)
    local b = sea()
    E.room = b and b.room
    check(E, E.room ~= nil and #E.room.players == 1 and BR().labels(E.room).top == "WAITING FOR SOMEONE TO JOIN" and #b.ids == 4 and b.L.fits,
        "a game of Will's: waiting for someone to join; Rules, Move my fleet, Place fleet, Leave")
    -- Maya joins and places her fleet, from outside
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
    E.maya_fleet = B().random(require("gzreader_puzzles").rng("maya's fleet"))
    local code = maya("POST", "/api/v1/games/" .. E.room.id .. "/events", { kind = "fleet", body = { ships = 5 }, keep = B().keep(E.maya_fleet) })
    check(E, code == 200, "Maya joins and hands the hub her fleet")
    b:run({ button = "shuffle" })
    b:run({ button = "place" })
end, after = 8 })
add({ shot = "bh-hub-3-placed" })
add({ fn = function(E)
    local b = sea()
    local v = BR().view(E.room)
    check(E, v.placed and v.their_ready and v.my_turn and #b.ids == 2 and BR().labels(E.room).top:find("your turn: fire", 1, true) ~= nil,
        "both fleets with the hub: Will fires first (" .. BR().labels(E.room).top .. ")")
    E.targets = {}
    for c in pairs(B().lookup(E.maya_fleet)) do E.targets[#E.targets + 1] = c end
    table.sort(E.targets)
    local cell = table.remove(E.targets, 1)
    E.first = cell
    if b.keys then
        b.cur, b.zone = cell, "sea"
        b:onBsPress()
    else
        local L = b.L.sea
        b:onBsTap(nil, { pos = { x = b.dimen.x + L.x + ((cell - 1) % 10) * L.c + math.floor(L.c / 2), y = b.dimen.y + L.y + math.floor((cell - 1) / 10) * L.c + math.floor(L.c / 2) } })
    end
end, after = 6 })
add({ shot = "bh-hub-4-hit" })
add({ fn = function(E)
    local b = sea()
    check(E, B().shot(BR().view(E.room).out, E.first) == "hit" and (b.lines[1] or ""):find(": a hit", 1, true) ~= nil and not BR().myTurn(E.room),
        "Will's shot at " .. B().name(E.first) .. ": the hub says it's a hit, at once (" .. tostring(b.lines[1]) .. "); Maya's turn")
    local mine = B().lookup(E.room.fleet)
    E.waters = {}
    for c = 1, 100 do if not mine[c] then E.waters[#E.waters + 1] = c end end
end, after = 1 })
-- they fire in turns: Will on the board, Maya (at water) from outside
for _i = 1, 60 do
    add({ fn = function(E)
        local b = sea()
        local r = E.room
        if not b or BR().view(r).over or r.sending then return end
        if BR().myTurn(r) then
            b:fire(table.remove(E.targets, 1))
        elseif r.turn ~= r.me then
            local cell = table.remove(E.waters, 1)
            maya("POST", "/api/v1/games/" .. r.id .. "/events", { kind = "move", after = r.seq, body = { at = cell }, probe = { of = r.me, key = tostring(cell) }, turn = r.me })
            b:fetch()
        end
    end, after = 2 })
end
add({ wait = 6 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "bh-hub-5-over" })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local g = type(got) == "table" and got.game or {}
    local v = BR().view(E.room)
    local entry = require("gzreader_gameboard").store(plugin()).history[1]
    check(E, v.over and v.winner == 1 and g.state == "over" and type(g.result) == "table" and g.result.winner == E.room.me and v.out.down == 5
        and entry and entry.k == "battleship" and tostring(entry.s):find("against Maya", 1, true) ~= nil,
        "fired to the end: Will sank Maya's fleet; the board, the hub and the history agree (" .. tostring(entry and entry.s) .. ")")
    sea():onBsClose()
end, after = 3 })
-- Hangman: Will starts a game and chooses the word; Maya guesses it from outside
add({ fn = function()
    HR().start(plugin(), function(room)
        require("gzreader_hangmanscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "bh-hub-6-word" })
add({ fn = function(E)
    local b = gallows()
    E.hroom = b and b.room
    local d
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.title == "Choose the word" then d = w.widget end end
    check(E, E.hroom ~= nil and HR().chooser(E.hroom) and d ~= nil, "a game of Will's: he's asked for the word")
    d:setInputText("Reading lamp")
    for _i, row in ipairs(d.buttons) do for _j, bt in ipairs(row) do if bt.text == "Use it" then bt.callback() end end end
end, after = 6 })
add({ fn = function(E)
    local b = gallows()
    check(E, E.hroom.g and E.hroom.g.show == "_______ ____" and HR().word(E.hroom) == "READING LAMP" and top() == b and not b.buttons.word,
        "Reading lamp: with the hub; Will's board shows the dashes and, being his, the word in grey")
    maya("POST", "/api/v1/games/" .. E.hroom.id .. "/join", { join = true })
    -- (a guess of Maya's, on top of the hub's newest event: Will's Kindle may have just given her the first turn)
    function E.mayaGuesses(l)
        local now = select(2, maya("GET", "/api/v1/games/" .. E.hroom.id))
        return maya("POST", "/api/v1/games/" .. E.hroom.id .. "/events",
            { kind = "move", after = now.game.seq, body = { l = l }, probe = { of = E.hroom.me, key = l }, turn = _G.GZ_MAYA_ID })
    end
    local got = select(2, maya("GET", "/api/v1/games/" .. E.hroom.id .. "/events?after=0"))
    local leaked = require("gzreader_json").encode(got):find("READ", 1, true) ~= nil
    check(E, not leaked and got.kept == nil, "Maya's device is given the dashes, nothing of the word")
    for _i, l in ipairs({ "E", "A", "Z", "R" }) do E.mayaGuesses(l) end
    b:fetch()
end, after = 6 })
add({ shot = "bh-hub-7-watching" })
add({ fn = function(E)
    local b = gallows()
    check(E, E.hroom.g.show == "REA____ _A__" and E.hroom.g.misses == 1 and HR().labels(E.hroom).status == "Your word. Maya guesses.",
        "Maya's guesses show on Will's board as the hub answers them (" .. E.hroom.g.show .. ", " .. tostring(b.lines[1]) .. ")")
    for _i, l in ipairs({ "D", "I", "N", "G", "L", "M", "P" }) do E.mayaGuesses(l) end
    b:fetch()
end, after = 8 })
add({ shot = "bh-hub-8-guessed" })
add({ fn = function(E)
    local got = select(2, maya("GET", "/api/v1/games/" .. E.hroom.id))
    local g = type(got) == "table" and got.game or {}
    check(E, HR().over(E.hroom) and g.state == "over" and g.result and g.result.winner == _G.GZ_MAYA_ID and type(g.kept) == "table"
        and HR().labels(E.hroom).status:find("Maya finished the word and wins", 1, true) ~= nil,
        "Maya finishes the word: over on the board and at the hub, which shows the word now (" .. HR().labels(E.hroom).status .. ")")
    gallows():onHmClose()
end, after = 3 })
-- …and the other way round: Maya chooses, Will guesses on the board
add({ fn = function(E)
    local made = select(2, maya("POST", "/api/v1/games", { kind = "hangman", open = true, setup = HR().setup() }))
    E.gid = made.game.id
    maya("POST", "/api/v1/games/" .. E.gid .. "/events", { kind = "word", body = { len = 8, gaps = require("gzreader_json").list({}) }, keep = H().keep("BOOKMARK") })
    HR().open(plugin(), E.gid, true, function(room)
        require("gzreader_hangmanscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ fn = function(E)
    local b = gallows()
    E.hroom2 = b and b.room
    check(E, E.hroom2 ~= nil and not HR().chooser(E.hroom2) and E.hroom2.g and E.hroom2.g.show == "________" and HR().word(E.hroom2) == nil and HR().myTurn(E.hroom2),
        "a game of Maya's, joined: eight dashes, Will's turn to guess, nothing of the word on this Kindle")
    local function press(letter)
        local i = letter:byte() - 64
        if b.keys then
            b.cur, b.zone = i, "letters"
            b:onHmPress()
        else
            local kb = b.L.keys
            b:onHmTap(nil, { pos = { x = b.dimen.x + kb.x + ((i - 1) % 7) * kb.c + math.floor(kb.c / 2), y = b.dimen.y + kb.y + math.floor((i - 1) / 7) * kb.c + math.floor(kb.c / 2) } })
        end
    end
    E.press = press
    press("O")
end, after = 5 })
for _i, l in ipairs({ "X", "K", "B", "M", "A", "R" }) do
    add({ fn = function(E) if not HR().over(E.hroom2) then E.press(l) end end, after = 4 })
    if l == "X" then add({ shot = "bh-hub-9-guessing" }) end
end
add({ wait = 5 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "bh-hub-10-won" })
add({ fn = function(E)
    local r = E.hroom2
    local entry = require("gzreader_gameboard").store(plugin()).history[1]
    check(E, HR().over(r) and r.winner == r.me and r.g.show == "BOOKMARK" and r.g.misses == 1 and entry and entry.k == "hangman" and tostring(entry.s) == "BOOKMARK, chosen by Maya",
        "Will guesses it with one wrong letter: he wins; in the board's history (" .. tostring(entry and entry.s) .. ")")
    local f = io.open(E.out .. "/battleship-hangman-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
