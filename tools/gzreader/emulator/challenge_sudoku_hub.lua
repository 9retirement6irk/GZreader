-- A sudoku as a challenge on a real hub (gzreader_challenge.lua): this Kindle
-- is Will; Maya plays from outside (her own device token). Will challenges
-- Maya to a sudoku from the board (it opens on the puzzles' page, and Maya
-- sees the invite). Maya challenges Will to one: he opens it as Your
-- challenges does, solves it, and his time goes to the hub; Maya's slower
-- time ends it and Will sees he won.
--   bingo_hub.sh <tree>/koreader <out> [model] challenge_sudoku_hub
-- Checks in <out>/challenge-sudoku-hub-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local HUB, CODE_ME, CODE_MAYA = os.getenv("GZ_HUB"), os.getenv("GZ_HUB_CODE_ME"), os.getenv("GZ_HUB_CODE_MAYA")
local function GF() return require("gzreader_gamefriends") end
local function Ch() return require("gzreader_challenge") end
local function maya(method, path, body) return require("gzreader_hubgames").raw(HUB, _G.GZ_MAYA_TOKEN, method, path, body) end
local function closeSaid()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Your time", 1, true) then UIM():close(w) end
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
    local _, data = require("gzreader_hubgames").raw(HUB, "none", "POST", "/api/v1/enrol", { code = CODE_MAYA, name = "Maya's Kindle" })
    _G.GZ_MAYA_TOKEN = type(data) == "table" and data.token
    local _, people = maya("GET", "/api/v1/people")
    for _i, q in ipairs(people.people or {}) do if q.id ~= people.me then E.will = q.id end end
    E.maya = people.me
    check(E, ok == true and E.will ~= nil, "Will on the hub, and Maya " .. tostring(err))
    -- Will challenges Maya to a sudoku: it opens on the puzzles' page
    Ch().create(p, "sudoku", Ch().spec(p, "sudoku"), { E.maya })
end, after = 12 })
add({ shot = "challenge-sudoku-1-mine" })
add({ fn = function(E)
    local page = require("gzreader_puzzlescreen").instance
    check(E, page ~= nil and page.set and page.set.challenge ~= nil and page.kind == "sudoku" and page.set.level == nil, "Will's sudoku challenge opens on the puzzles' page, Normal")
    local _, g = maya("GET", "/api/v1/games")
    local found
    for _i, x in ipairs(g.games or {}) do if x.kind == "challenge" and x.challenge and x.challenge.game == "sudoku" then found = x end end
    check(E, found and #found.invited == 1, "Maya sees the sudoku challenge as an invite")
    local _, whole = maya("GET", "/api/v1/games/" .. (found and found.id or 0))
    check(E, type(whole) == "table" and whole.game and whole.game.setup.v == 2 and whole.game.setup.game == "sudoku", "its setup carries v 2: a GZreader from before it says to update")
    if page then UIM():close(page) end
    -- Maya challenges Will to one
    local _, made = maya("POST", "/api/v1/games", { kind = "challenge", invite = { E.will }, setup = Ch().setup("sudoku", { seed = "tour:3" }, 1) })
    E.g3 = made.game and made.game.id
    -- (Play on its invite, as Your challenges does)
    GF().open(plugin(), { kind = "challenge", id = E.g3 }, true, function() end)
end, after = 14 })
add({ shot = "challenge-sudoku-2-theirs" })
add({ fn = function(E)
    local page = require("gzreader_puzzlescreen").instance
    check(E, page ~= nil and page.set and page.set.challenge == E.g3 and page.kind == "sudoku", "Maya's sudoku challenge opens on the puzzles' page")
    if not page then return end
    local P = require("gzreader_puzzles")
    local sd = P.daySudoku(page.pz)
    P.began(page.pz, "sudoku")
    page.pz.gz_set.began.sudoku = os.time() - 200
    for i = 1, 81 do
        if sd.given:sub(i, i) == "0" then P.sudokuSet(page.pz, i, tonumber(sd.answer:sub(i, i))) end
    end
    page:changed()
end, after = 8 })
add({ shot = "challenge-sudoku-3-done" })
add({ fn = function(E)
    local _, ev = maya("GET", "/api/v1/games/" .. E.g3 .. "/events?after=0")
    local mine
    for _i, e in ipairs(ev.events or {}) do if e.kind == "result" and e.by == E.will then mine = e.body end end
    check(E, mine and mine.done and mine.d >= 195 and mine.d < 300 and mine.h == 0, "the sudoku solved: Will's time is on the hub (" .. tostring(mine and mine.d) .. " s)")
    local page = require("gzreader_puzzlescreen").instance
    if page then UIM():close(page) end
    closeSaid()
    local _, r = maya("POST", "/api/v1/games/" .. E.g3 .. "/events", { kind = "result", body = { done = true, d = 420, h = 1 } })
    check(E, r and r.state == "over" and r.result and r.result.winner == E.will, "Maya's time in: over, Will won")
    Ch().showResults(plugin(), E.g3)
end, after = 6 })
add({ shot = "challenge-sudoku-4-results" })
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    local text = tostring(top.text or "")
    check(E, text:find("1.  You", 1, true) and text:find("2.  Maya · 7:00 · 1 help", 1, true) and text:find("You won!", 1, true), "the results: Will first, Maya 7:00 with a help, You won!")
    local f = io.open(E.out .. "/challenge-sudoku-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
