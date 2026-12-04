-- Challenges and the leaderboard on a real hub (gzreader_challenge.lua,
-- gzreader_leaderboard.lua): Maya, from outside (her own device token),
-- challenges this Kindle (Will) to a word search on Animals. Will's board
-- says there's an invite; he plays it from Your games, finds every word,
-- and his time goes to the hub. Maya's comes in slower: the hub ranks them
-- and Will sees he won. Will then challenges Maya at Mahjong (its table
-- opens as a challenge), and the leaderboard shows this week.
--   bingo_hub.sh <tree>/koreader <out> [model] challenge_hub
-- Checks in <out>/challenge-hub-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function GF() return require("gzreader_gamefriends") end
local function Ch() return require("gzreader_challenge") end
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
    local _, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local _, people = maya("GET", "/api/v1/people")
    for _i, q in ipairs(people.people or {}) do if q.id ~= people.me then E.will = q.id end end
    E.maya = people.me
    -- Maya's Kindle makes the challenge as Ch.create would: her theme's words, a seed
    local spec = { seed = "tour:1", title = "Animals", entries = {
        { word = "OTTER", clue = "River swimmer" }, { word = "BADGER", clue = "Digs a sett" }, { word = "HERON", clue = "Stands in the shallows" },
        { word = "STOAT" }, { word = "WEASEL" }, { word = "MOLE" }, { word = "HARE" }, { word = "TOAD" }, { word = "VOLE" }, { word = "OWL" } } }
    local _, g = maya("POST", "/api/v1/games", { kind = "challenge", invite = { E.will }, setup = Ch().setup("words", spec, 1) })
    E.g1 = g.game and g.game.id
    check(E, ok == true and E.g1 ~= nil, "Will on the hub; Maya challenges him to a word search " .. tostring(err))
    require("gzreader_hub").checkin(p, { force = true })
end, after = 6 })
add({ fn = function(E)
    local c = GF().counts(plugin())
    check(E, c.invites == 1, "the check-in brings the challenge as an invite (" .. c.invites .. ")")
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
add({ shot = "challenge-1-board" })
add({ fn = function(E)
    check(E, E.board.friends ~= nil and E.board.leader ~= nil and E.board.friends.invites == 1, "the board: Friends (1 invite) and Leaderboard at the end of the strip")
    GF().showGames(plugin(), "challenge")
end, after = 6 })
add({ shot = "challenge-2-your-challenges" })
add({ fn = function(E)
    local m = find("gz_friends")
    local row = m and m.sorted and m.sorted.invites and m.sorted.invites[1]
    check(E, row ~= nil and row.challenge and row.challenge.game == "words", "Your challenges: Maya's, as an invite")
    -- Play: joined, and the word search opens
    GF().open(plugin(), row, true, function() end)
end, after = 10 })
add({ shot = "challenge-3-puzzle" })
add({ fn = function(E)
    local page = require("gzreader_puzzlescreen").instance
    check(E, page ~= nil and page.set and page.set.challenge == E.g1 and page.kind == "words", "the challenge's word search opens")
    local P = require("gzreader_puzzles")
    local ws = P.dayWords(page.pz)
    P.began(page.pz, "words")
    page.pz.gz_set.began.words = os.time() - 95
    for n = 1, #ws.words do P.wordFound(page.pz, n) end
    page:changed()
end, after = 8 })
add({ shot = "challenge-4-done" })
add({ fn = function(E)
    local _, ev = maya("GET", "/api/v1/games/" .. E.g1 .. "/events?after=0")
    local mine
    for _i, e in ipairs(ev.events or {}) do if e.kind == "result" and e.by == E.will then mine = e.body end end
    check(E, mine and mine.done and mine.d >= 90 and mine.d < 200, "Will's time is on the hub (" .. tostring(mine and mine.d) .. " s)")
    local page = require("gzreader_puzzlescreen").instance
    if page then UIM():close(page) end
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Your time", 1, true) then UIM():close(w) end
    end
    -- Maya's, slower, ends it
    local _, r = maya("POST", "/api/v1/games/" .. E.g1 .. "/events", { kind = "result", body = { done = true, d = 240, h = 1 } })
    check(E, r and r.state == "over" and r.result and r.result.winner == E.will, "Maya's time in: over, Will won")
    Ch().showResults(plugin(), E.g1)
end, after = 6 })
add({ shot = "challenge-5-results" })
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    local text = tostring(top.text or "")
    check(E, text:find("1.  You", 1, true) and text:find("2.  Maya · 4:00 · 1 help", 1, true) and text:find("You won!", 1, true), "the results: Will first, Maya 4:00 with a help, You won!")
    UIM():close(top)
    local m = find("gz_friends")
    if m then UIM():close(m) end
    -- Will challenges Maya at Mahjong: its table opens as the challenge's
    Ch().create(plugin(), "mahjong", Ch().spec(plugin(), "mahjong"), { E.maya })
end, after = 10 })
add({ shot = "challenge-6-mahjong" })
add({ fn = function(E)
    local w = require("gzreader_mahjongscreen").instance
    check(E, w ~= nil and w.challenge ~= nil and #w.challenge.game.tiles > 0, "Mahjong as a challenge: the table, the same deal for Maya")
    local _, g = maya("GET", "/api/v1/games")
    local found
    for _i, x in ipairs(g.games or {}) do if x.kind == "challenge" and x.challenge and x.challenge.game == "mahjong" then found = x end end
    check(E, found and #found.invited == 1, "Maya sees the Mahjong challenge as an invite")
    if w then UIM():close(w) end
    -- the leaderboard: this week (Will's numbers from his check-in, Maya's from hers)
    maya("POST", "/api/v1/checkin", { game_stats = { words = { played = 4, week = require("gzreader_hubsync").weekOf(os.time()), wk = 2 },
        all = { played = 4, week = require("gzreader_hubsync").weekOf(os.time()), wk = 2, run = 3 } } })
    require("gzreader_hub").checkin(plugin(), { force = true })
end, after = 6 })
add({ fn = function(E)
    require("gzreader_leaderboard").show(plugin())
end, after = 6 })
add({ shot = "challenge-7-leaderboard" })
add({ fn = function(E)
    local lb = require("gzreader_leaderboard").instance
    local b = lb and lb.board
    local secs = b and require("gzreader_leaderboard").sections(b, nil, lb.me)
    check(E, secs and #secs[1].rows >= 2 and #secs[2].rows == 1 and secs[2].rows[1].me, "the leaderboard: both finished this week; Will's challenge won")
    lb.game = "words"
    UIM():setDirty(lb, "ui")
end, after = 3 })
add({ shot = "challenge-8-leaderboard-words" })
add({ fn = function(E)
    local f = io.open(E.out .. "/challenge-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
