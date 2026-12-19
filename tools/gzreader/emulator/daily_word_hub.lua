-- Today's word and the board games' challenges on a real hub
-- (gzreader_dailyword.lua, gzreader_challenge.lua, gzreader_gameslot.lua).
-- Will (this Kindle) opens Five Letters' menu on the board: Today's word and
-- Challenge friends are there. Today's word opens Five Letters' own screen
-- on the hub's word, the same one Maya's Kindle is sent; Will's own game of
-- Five Letters stays as it was. He finds it in two; his result goes to the
-- hub, and he sees who has played. Opened again, it shows the finished game.
-- Then Maya challenges him at Five Letters: he plays the challenge's word,
-- his time goes to the hub, Maya misses hers, and Will won. Last, Will
-- challenges Maya at Triangles: the picture opens as the challenge's.
--   bingo_hub.sh <tree>/koreader <out> [model] daily_word_hub
-- Checks in <out>/daily-word-hub-checks.txt. No word is written to them.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function Ch() return require("gzreader_challenge") end
local function Daily() return require("gzreader_dailyword") end
local function WG() return require("gzreader_wordguess") end
local function Board() return require("gzreader_gameboard") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function closeNotes()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and not w.dimen_is_page and (w.timeout or w.close_callback ~= nil or w.justified ~= nil) then UIM():close(w) end
    end
end
-- a word that isn't `answer` (a guess that misses)
local function another(answer)
    for _i, w in ipairs(WG().words()) do if w ~= answer then return w end end
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    Board().applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    local ok, err = require("gzreader_hub").connect(p, HUB, CODE_ME)
    local _, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local _, people = maya("GET", "/api/v1/people")
    for _i, q in ipairs(people.people or {}) do if q.id ~= people.me then E.will = q.id end end
    E.maya = people.me
    check(E, ok == true and E.maya ~= nil, "Will and Maya on the hub " .. tostring(err or ""))
    -- Will's own game of Five Letters, one guess in
    local own = select(2, WG().state(p))
    WG().play(p, another(own.answer))
    E.own, E.own_answer = own, own.answer
    E.board = require("gzreader_gameboardscreen").show(p)
end, after = 6 })
add({ fn = function(E)
    require("gzreader_gameboardscreen").cardMenu(plugin(), "wordguess", E.board)
end, after = 5 })
add({ shot = "daily-1-menu" })
add({ fn = function(E)
    local menu = top()
    local labels = {}
    -- (the sheet on a touch screen: its tiles; the list on keys: its rows)
    for _i, part in ipairs(menu.parts or {}) do
        if part.kind == "tile" and part.id == "daily" then labels[#labels + 1] = "Today's word" end
        if part.kind == "tile" and part.id == "challenge" then labels[#labels + 1] = "Challenge friends" end
    end
    for _i, row in ipairs(menu.buttons or {}) do if row[1] and row[1].text then labels[#labels + 1] = row[1].text end end
    local all = table.concat(labels, " | ")
    check(E, all:find("Today's word", 1, true) ~= nil and all:find("Challenge friends", 1, true) ~= nil, "Five Letters' menu on a hub: Today's word and Challenge friends (" .. all .. ")")
    UIM():close(menu)
    Daily().open(plugin())
end, after = 8 })
add({ shot = "daily-2-todays-word" })
add({ fn = function(E)
    local p = plugin()
    local page = require("gzreader_wordguessscreen").instance
    local d = Daily().kept(p)
    local _, hers = maya("GET", Daily().PATH)
    E.d = d
    check(E, page ~= nil and top() == page and d ~= nil and #d.game.guesses == 0 and d.label == "Today's word", "Today's word opens Five Letters' screen on a new game, and its top line says so")
    check(E, d and hers and d.day == hers.day and d.game.answer == hers.word and hers.tries == 6, "the same day and word as Maya's Kindle is sent")
    local k = select(2, WG().state(p))
    check(E, k == d.game and E.own.answer == E.own_answer and #E.own.guesses == 1 and Board().store(p).wordguess.game == E.own, "your own game of Five Letters stays as it was")
    -- Maya plays first: found in four
    maya("POST", Daily().PATH, { day = hers.day, tries = 4, won = true })
    -- a miss, typed as the screen types it
    page.typed = another(d.game.answer)
    page:guess()
end, after = 4 })
add({ fn = function(E)
    local page = require("gzreader_wordguessscreen").instance
    check(E, #E.d.game.guesses == 1 and not E.d.game.over and E.d.pending == nil, "a miss: one guess in, nothing sent")
    page:newGame()
end, after = 3 })
add({ fn = function(E)
    local note = top()
    check(E, #E.d.game.guesses == 1 and tostring(note.text or ""):find("one a day", 1, true) ~= nil, "New game: it's one a day (the game stays)")
    closeNotes()
    local page = require("gzreader_wordguessscreen").instance
    page.typed = E.d.game.answer
    page:guess()
end, after = 8 })
add({ shot = "daily-3-found" })
add({ fn = function(E)
    local viewer = top()
    local text = tostring(viewer.text or "")
    check(E, E.d.game.over and E.d.game.won and E.d.pending == nil, "found in two: sent")
    check(E, text:find("You · 2 of 6", 1, true) ~= nil and text:find("Maya · 4 of 6", 1, true) ~= nil and text:find("You", 1, true) < text:find("Maya", 1, true),
        "who has played so far: You in two, then Maya in four")
    check(E, not text:find(E.d.game.answer, 1, true), "…never the word")
    local _, hers = maya("GET", Daily().PATH)
    local mine
    for _i, r in ipairs(hers.results or {}) do if r.id == E.will then mine = r end end
    check(E, mine and mine.tries == 2 and mine.won == true, "Maya's Kindle sees Will's result")
    UIM():close(viewer)
    UIM():close(require("gzreader_wordguessscreen").instance)
end, after = 4 })
add({ fn = function(E)
    local p = plugin()
    check(E, require("gzreader_gameslot").active == nil and select(2, WG().state(p)) == E.own, "closed: Five Letters is your own game again")
    local hist = Board().store(p).history or {}
    local in_hist = false
    for _i, h in ipairs(hist) do if h.k == "wordguess" then in_hist = true end end
    check(E, in_hist, "it's in your history")
    Daily().open(p)
end, after = 8 })
add({ shot = "daily-4-again" })
add({ fn = function(E)
    local viewer = top()
    local page = require("gzreader_wordguessscreen").instance
    check(E, page ~= nil and viewer ~= page and tostring(viewer.text or ""):find("You · 2 of 6", 1, true) ~= nil and Daily().kept(plugin()) == E.d and #E.d.game.guesses == 2,
        "opened again today: the finished game, and who has played")
    UIM():close(viewer)
    UIM():close(page)
    -- Maya challenges Will at Five Letters, as her Kindle would
    local _, g = maya("POST", "/api/v1/games", { kind = "challenge", invite = { E.will }, setup = Ch().setup("wordguess", { seed = "tour:five" }, 1) })
    E.g1 = g.game and g.game.id
    local HGm = require("gzreader_hubgames")
    HGm.request(plugin(), "POST", "/api/v1/games/" .. E.g1 .. "/join", { join = true }, function()
        HGm.request(plugin(), "GET", "/api/v1/games/" .. E.g1, nil, function(_code, data) Ch().play(plugin(), data.game) end)
    end)
end, after = 10 })
add({ shot = "daily-5-challenge-five-letters" })
add({ fn = function(E)
    local p = plugin()
    local page = require("gzreader_wordguessscreen").instance
    local kept = Ch().store(p)[tostring(E.g1)]
    E.kept = kept
    local hers = Ch().make(E.g1, Ch().setup("wordguess", { seed = "tour:five" }, 1))
    check(E, page ~= nil and kept and kept.m and select(2, WG().state(p)) == kept.m.game and kept.m.game.answer == hers.m.game.answer and #kept.m.game.guesses == 0,
        "a Five Letters challenge: its own word, the one Maya's Kindle deals too")
    page.typed = another(kept.m.game.answer)
    page:guess()
    kept.m.began = os.time() - 75
    page.typed = kept.m.game.answer
    page:guess()
end, after = 8 })
add({ fn = function(E)
    local _, ev = maya("GET", "/api/v1/games/" .. E.g1 .. "/events?after=0")
    local mine
    for _i, e in ipairs(ev.events or {}) do if e.kind == "result" and e.by == E.will then mine = e.body end end
    check(E, mine and mine.done == true and mine.d >= 70 and mine.d < 200 and mine.h == 0 and E.kept.sent, "Will's time is on the hub (" .. tostring(mine and mine.d) .. " s)")
    closeNotes()
    UIM():close(require("gzreader_wordguessscreen").instance)
    -- Maya runs out of guesses: not finished
    local _, r = maya("POST", "/api/v1/games/" .. E.g1 .. "/events", { kind = "result", body = { done = false, d = 40, h = 0 } })
    check(E, r and r.state == "over" and r.result and r.result.winner == E.will, "Maya out of guesses (not finished): over, Will won")
    Ch().showResults(plugin(), E.g1)
end, after = 6 })
add({ shot = "daily-6-challenge-results" })
add({ fn = function(E)
    local viewer = top()
    local text = tostring(viewer.text or "")
    check(E, tostring(viewer.title or ""):find("Five Letters challenge", 1, true) ~= nil and text:find("1.  You", 1, true) and text:find("Maya · didn't finish", 1, true) and text:find("You won!", 1, true),
        "the results: Five Letters challenge, You first, Maya didn't finish, You won!")
    UIM():close(viewer)
    check(E, select(2, WG().state(plugin())) == E.own and #E.own.guesses == 1, "your own Five Letters still as it was")
    -- Will challenges Maya at Triangles
    Ch().create(plugin(), "triangles", Ch().spec(plugin(), "triangles"), { E.maya })
end, after = 10 })
add({ shot = "daily-7-challenge-triangles" })
add({ fn = function(E)
    local p = plugin()
    local page = require("gzreader_trianglesscreen").instance
    local Tr = require("gzreader_triangles")
    local k = select(2, Tr.state(p))
    local _, g = maya("GET", "/api/v1/games")
    local found
    for _i, x in ipairs(g.games or {}) do if x.kind == "challenge" and x.challenge and x.challenge.game == "triangles" then found = x end end
    check(E, page ~= nil and top() == page and found and #found.invited == 1, "Triangles as a challenge: its screen; Maya has the invite")
    local kept = found and Ch().store(p)[tostring(found.id)]
    local _, full = maya("GET", "/api/v1/games/" .. (found and found.id or 0))
    local hers = full and full.game and Ch().make(found.id, full.game.setup)
    check(E, kept and kept.m.game == k and hers and hers.m.game.pic == k.pic, "…the same picture for Maya")
    -- a hint counts as help; New game deals nothing
    Tr.hint(p)
    Tr.deal(p)
end, after = 2 })
add({ fn = function(E)
    local Tr = require("gzreader_triangles")
    local k = select(2, Tr.state(plugin()))
    local said = false
    for _i, w in ipairs(UIM()._window_stack) do
        if type(w.widget.text) == "string" and w.widget.text:find("This is a challenge", 1, true) then said = true end
    end
    check(E, k.hints == 1 and #k.drawn == 1 and said, "a hint is counted; New game says it's a challenge and deals nothing")
    closeNotes()
    UIM():close(require("gzreader_trianglesscreen").instance)
end, after = 4 })
add({ fn = function(E)
    check(E, require("gzreader_gameslot").active == nil, "closed: Triangles is your own again")
    local f = io.open(E.out .. "/daily-word-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
