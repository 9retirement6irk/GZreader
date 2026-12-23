-- Five Letters with someone on the device hub, head to head
-- (gzreader_wordguessroom.lua, gzreader_wordguessscreen.lua): this Kindle joins
-- a real hub as Will; Maya plays from outside (her own device token, through
-- the hub's API). Will starts a game from the card and types a word for Maya;
-- Maya joins and gives the hub hers; Will guesses on the board, the hub
-- marking each guess, while Maya's guesses at his word show small beside his
-- own; he gets it in three, she in four, and the hub shows both words.
--   bingo_hub.sh <tree>/koreader <out> [model] five_letters_hub
-- Checks in <out>/five-letters-hub-checks.txt.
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
local function WR() return require("gzreader_wordguessroom") end
local function desk() return require("gzreader_wordguessscreen").instance end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function GF() return require("gzreader_gamefriends") end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
-- (what Your online games' cards say: gzreader_gamefriendsscreen.lua)
local function cardTexts(w)
    local t = {}
    for _i, d in ipairs(w and w.draw or {}) do
        for _j, k in ipairs({ "label", "name", "line", "score", "pill", "lines" }) do
            if type(d[k]) == "table" and d[k].text then t[#t + 1] = d[k].text end
        end
    end
    return table.concat(t, " | ")
end
local function closeAwards()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
end
-- (a key of the board's keyboard: a tap on it where the screen is touched, the Kindle's own key where it has keys)
local function press(ch)
    local b = desk()
    if b.touch then
        local t = b.L.keys[ch]
        b:onWgTap(nil, { pos = { x = b.dimen.x + t.x + math.floor(t.w / 2), y = b.dimen.y + t.y + math.floor(t.h / 2) } })
    else
        b:onWgKey(ch)
    end
end
local function typeWord(word)
    for l in word:gmatch(".") do press(l) end
    press(">")
end
-- (a guess of Maya's at Will's word, on top of the hub's newest event)
local function mayaGuesses(E, word)
    local now = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    return maya("POST", "/api/v1/games/" .. E.room.id .. "/events",
        { kind = "move", after = now.game.seq, body = { g = word }, probe = { of = E.room.me, key = "w", match = word } })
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
add({ fn = function(E) E.board:play("wordguess") end, after = 3 })
add({ shot = "five-hub-1-ask" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    -- (a touch screen's sheet keeps its rows in `rows`: gzreader_gamemenu.lua)
    for _i, row in ipairs(d and d.rows or {}) do texts[#texts + 1] = tostring(row.label or row.text) end
    local said = table.concat(texts, " | ")
    E.say("the card's menu: " .. said)
    check(E, said:find("with friends", 1, true) ~= nil and said:find("Open game", 1, true) ~= nil and (said:find("on my own", 1, true) or said:find("On my own", 1, true)) ~= nil,
        "Five Letters on a Kindle joined to a hub: on your own, or with someone on the hub? (" .. said .. ")")
    UIM():close(d)
    WR().start(plugin(), function(room)
        require("gzreader_wordguessscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ shot = "five-hub-2-choose" })
add({ fn = function(E)
    local b = desk()
    E.room = b and b.room
    local v = b and b:view() or {}
    check(E, E.room ~= nil and #E.room.players == 1 and v.typing == "choose" and v.status == "Choose a five-letter word for whoever joins to guess." and b.L.fits and b.L.them ~= nil,
        "a game of Will's: he's to choose a word (" .. tostring(v.status) .. ")")
    for l in ("CRAN"):gmatch(".") do press(l) end
    press(">")
end, after = 3 })
add({ fn = function(E)
    local b = desk()
    check(E, b.note == "Five letters make a word." and #E.room.chosen == 0, "four letters aren't a word: " .. tostring(b.note))
    press("E")
    press(">")
end, after = 6 })
add({ shot = "five-hub-3-chosen" })
add({ fn = function(E)
    local b = desk()
    local v = b:view()
    check(E, #E.room.chosen == 1 and WR().wordOf(E.room, E.room.me) == "CRANE" and b.typed == "" and v.typing == nil and v.status == "Waiting for someone to join."
        and v.sub:find("your word: CRANE", 1, true) ~= nil,
        "CRANE: with the hub; the board waits for someone to join (" .. tostring(v.status) .. " / " .. tostring(v.sub) .. ")")
    -- Maya joins and gives the hub her word, from outside
    maya("POST", "/api/v1/games/" .. E.room.id .. "/join", { join = true })
    local code = maya("POST", "/api/v1/games/" .. E.room.id .. "/events", { kind = "word", body = { len = 5 }, keep = { w = { match = "TOOTH" } } })
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id .. "/events?after=0"))
    local game = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local Json = require("gzreader_json")
    local leaked = (Json.encode(got) .. Json.encode(game)):find("CRANE", 1, true) ~= nil
    check(E, code == 200 and not leaked and got.kept == nil, "Maya joins and gives the hub her word; nothing the hub gives her device has Will's")
    b:fetch()
end, after = 6 })
add({ shot = "five-hub-4-guess" })
add({ fn = function(E)
    local b = desk()
    local v = b:view()
    check(E, v.typing == "guess" and v.status == "Guess Maya's word: 6 guesses left." and v.sub == "with Maya · your word: CRANE" and WR().wordOf(E.room, _G.GZ_MAYA_ID) == nil,
        "both words chosen: Will guesses (" .. tostring(v.status) .. "; " .. tostring(v.sub) .. "); Maya's word isn't on this Kindle")
    typeWord("OTHER")
end, after = 6 })
add({ fn = function(E)
    local rows = E.room.rows[E.room.me] or {}
    check(E, #rows == 1 and rows[1].word == "OTHER" and rows[1].marks == "yyy..", "OTHER: the hub marks it (" .. tostring(rows[1] and rows[1].marks) .. ")")
    typeWord("TOUCH")
end, after = 6 })
add({ fn = function(E)
    local b = desk()
    local rows = E.room.rows[E.room.me] or {}
    local v = b:view()
    check(E, #rows == 2 and rows[2].marks == "gg..g" and v.known.T == "g" and v.known.E == "." and v.known.H == "g" and v.status == "Guess Maya's word: 4 guesses left.",
        "TOUCH: three in place; the keyboard takes each letter's best mark (" .. tostring(rows[2] and rows[2].marks) .. ")")
    -- Maya guesses twice at Will's word, from outside: there are no turns
    local c1 = mayaGuesses(E, "CROWN")
    local c2 = mayaGuesses(E, "PLATE")
    check(E, c1 == 200 and c2 == 200, "Maya guesses twice running at Will's word")
    b:fetch()
end, after = 6 })
add({ shot = "five-hub-5-both" })
add({ fn = function(E)
    local b = desk()
    local v = b:view()
    check(E, #v.their_rows == 2 and v.their_rows[1].marks == "gg..y" and v.their_rows[2].marks == "..g.g" and (b.lines[#b.lines] or ""):find("Maya guessed PLATE: 2 in place", 1, true) ~= nil,
        "Maya's guesses at Will's word show beside his own as the hub marks them (" .. tostring(b.lines[#b.lines]) .. ")")
    -- Your online games, over the board: the game is Will's to play (he has guesses left), though it has no turns
    GF().showGames(plugin(), "wordguess")
end, after = 6 })
add({ shot = "five-hub-5b-your-games" })
add({ fn = function(E)
    local m = find("gz_friends")
    local said = cardTexts(m)
    check(E, m ~= nil and m.tab == "yours" and said:find("YOUR TURN", 1, true) ~= nil and said:find("Maya", 1, true) ~= nil,
        "Your online games, Your turn: the game with Maya, yours while you have guesses left (" .. said .. ")")
    if m then UIM():close(m) end
    typeWord("TOOTH")
end, after = 6 })
add({ shot = "five-hub-6-got-it" })
add({ fn = function(E)
    local b = desk()
    local v = b:view()
    local listed = select(2, maya("GET", "/api/v1/games"))
    local glance
    for _i, g in ipairs(type(listed) == "table" and listed.games or {}) do if g.id == E.room.id then glance = g.glance end end
    check(E, E.room.done[E.room.me] == "won" and v.typing == nil and v.status == "You got it in 3 guesses. Maya is still guessing your word." and not WR().over(E.room)
        and type(glance) == "table" and #glance.wait == 1 and glance.wait[1] == _G.GZ_MAYA_ID,
        "TOOTH in three: Will waits; the hub's lists say the game waits on Maya (" .. tostring(v.status) .. ")")
    GF().showGames(plugin(), "wordguess")
end, after = 6 })
add({ fn = function(E)
    local m = find("gz_friends")
    if m then m.tab = "theirs"; m:rebuild() end
    local said = cardTexts(m)
    check(E, m ~= nil and said:find("WAITING FOR MAYA", 1, true) ~= nil, "…and once Will has finished it's under Their turn, waiting for Maya (" .. said .. ")")
    if m then UIM():close(m) end
    mayaGuesses(E, "GRADE")
    mayaGuesses(E, "CRANE")
    desk():fetch()
end, after = 8 })
add({ wait = 4 })
add({ shot = "five-hub-7-again" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    local said = table.concat(texts, " | ")
    check(E, d ~= desk() and tostring(d and d.title):find("You won!", 1, true) ~= nil and said:find("Play again with Maya", 1, true) ~= nil,
        "the end asks: play again with Maya, or another game (" .. tostring(d and d.title):gsub("\n", " / ") .. ": " .. said .. ")")
    if d ~= desk() then UIM():close(d) end
    closeAwards()
end, after = 3 })
add({ shot = "five-hub-8-over" })
add({ fn = function(E)
    local b = desk()
    local got = select(2, maya("GET", "/api/v1/games/" .. E.room.id))
    local g = type(got) == "table" and got.game or {}
    local entry = require("gzreader_gameboard").store(plugin()).history[1]
    local v = b:view()
    check(E, WR().over(E.room) and WR().winner(E.room) == E.room.me and g.state == "over" and type(g.result) == "table" and g.result.winner == E.room.me
        and g.result.tries[1] == 3 and g.result.tries[2] == 4 and type(g.kept) == "table" and WR().wordOf(E.room, _G.GZ_MAYA_ID) == "TOOTH"
        and v.status == "You win! You: 3 guesses. Maya: 4 guesses. Maya's word was TOOTH." and v.second == "New game",
        "Maya gets CRANE in four: Will took fewer and wins, on the board and at the hub, which shows both words now (" .. tostring(v.status) .. ")")
    check(E, entry and entry.k == "wordguess" and tostring(entry.s) == "TOOTH, in 3, against Maya" and WR().kept(plugin()) == nil,
        "in the board's history (" .. tostring(entry and entry.s) .. "); the Kindle keeps no finished game")
    -- the log: the game's number, never a word
    require("gzreader_log").flush()
    local f = io.open(require("gzreader_places").app() .. "/gzreader.log", "rb")
    local logged = f and f:read("*a") or ""
    if f then f:close() end
    check(E, logged:find("five letters with people: a guess in game " .. E.room.id, 1, true) ~= nil and not logged:find("CRANE", 1, true) and not logged:find("TOOTH", 1, true)
        and not logged:find("OTHER", 1, true), "the log names the game by its number, and no word chosen or guessed")
    b:onWgClose()
end, after = 3 })
-- …and a game of Maya's, joined from Your games: Will chooses, guesses, and gives up
add({ fn = function(E)
    local made = select(2, maya("POST", "/api/v1/games", { kind = "wordguess", open = true, setup = WR().setup() }))
    E.gid = made.game.id
    maya("POST", "/api/v1/games/" .. E.gid .. "/events", { kind = "word", body = { len = 5 }, keep = { w = { match = "PLANT" } } })
    WR().open(plugin(), E.gid, true, function(room)
        require("gzreader_wordguessscreen").show(plugin(), { room = room, on_close = function() end })
    end)
end, after = 8 })
add({ fn = function(E)
    local b = desk()
    E.room2 = b and b.room
    local v = b and b:view() or {}
    check(E, E.room2 ~= nil and v.typing == "choose" and v.status == "Choose a five-letter word for Maya to guess.", "a game of Maya's, joined: Will chooses his word first (" .. tostring(v.status) .. ")")
    typeWord("BRICK")
end, after = 6 })
add({ fn = function() typeWord("PLATE") end, after = 6 })
add({ shot = "five-hub-9-joined" })
add({ fn = function(E)
    local b = desk()
    local rows = E.room2.rows[E.room2.me] or {}
    check(E, #rows == 1 and rows[1].marks == "gggy.", "PLATE against Maya's word, marked by the hub: " .. tostring(rows[1] and rows[1].marks))
    b:newGame()
end, after = 3 })
add({ shot = "five-hub-10-leave" })
add({ fn = function(E)
    local d = top()
    local texts = {}
    for _i, row in ipairs(d and d.buttons or {}) do texts[#texts + 1] = row[1].text end
    local said = table.concat(texts, " | ")
    check(E, said == "Keep it for later | Give up | Cancel", "Leave: keep it for later, or give up (" .. said .. ")")
    for _i, row in ipairs(d and d.buttons or {}) do if row[1].text == "Give up" then row[1].callback() end end
end, after = 6 })
add({ wait = 3 })
add({ fn = function(E)
    local d = top()
    if d ~= desk() then UIM():close(d) end
    closeAwards()
    local got = select(2, maya("GET", "/api/v1/games/" .. E.gid))
    local g = type(got) == "table" and got.game or {}
    local v = desk():view()
    check(E, WR().over(E.room2) and g.state == "over" and type(g.result) == "table" and g.result.winner == _G.GZ_MAYA_ID and v.status:find("^You gave up%.") ~= nil,
        "Will gives up: over, Maya's game at the hub (" .. tostring(v.status) .. ")")
    local f = io.open(E.out .. "/five-letters-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
