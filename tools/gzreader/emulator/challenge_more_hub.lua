-- Sudoku, Pattern Tiles and Triangles as challenges on a real hub
-- (gzreader_challenge.lua): this Kindle is Will; Maya plays from outside (her
-- own device token). Will challenges Maya at Pattern Tiles (the tray opens as
-- the challenge's; a hint is counted). Maya challenges Will at Triangles: he
-- opens it from Your challenges, draws every line, and his time goes to the
-- hub. Maya challenges Will to a sudoku: it opens on the puzzles' page.
--   bingo_hub.sh <tree>/koreader <out> [model] challenge_more_hub
-- Checks in <out>/challenge-more-hub-checks.txt.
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
    -- Will challenges Maya at Pattern Tiles: its tray opens as the challenge's
    Ch().create(p, "pattern", Ch().spec(p, "pattern"), { E.maya })
end, after = 10 })
add({ fn = function(E)
    local w = require("gzreader_patterntilesscreen").instance
    check(E, w ~= nil and w.challenge ~= nil and #w.challenge.game.cells == 30, "Pattern Tiles as a challenge: the tray opens")
    if not w then return end
    w:choose(1)
    w:button("hint")
    local k = w.challenge.game
    check(E, k.at == 1 and k.began ~= nil and (k.hints or 0) == (w.hinted and 1 or 0), "a tile chosen: the time runs; a hint is counted as help (" .. tostring(k.hints) .. ")")
    w:button("new")
end, after = 3 })
add({ shot = "challenge-more-1-pattern" })
add({ fn = function(E)
    local w = require("gzreader_patterntilesscreen").instance
    check(E, w and tostring(w.note):find("This is a challenge", 1, true) ~= nil, "New tray in a challenge: it says everyone plays this one")
    local _, g = maya("GET", "/api/v1/games")
    local found
    for _i, x in ipairs(g.games or {}) do if x.kind == "challenge" and x.challenge and x.challenge.game == "pattern" then found = x end end
    check(E, found and #found.invited == 1, "Maya sees the Pattern Tiles challenge as an invite")
    if w then UIM():close(w) end
    -- Maya challenges Will at Triangles (her Kindle's spec: the sailboat)
    local _, made = maya("POST", "/api/v1/games", { kind = "challenge", invite = { E.will }, setup = Ch().setup("triangles", { seed = "tour:2", pic = "boat" }, 1) })
    E.g2 = made.game and made.game.id
    -- (Play on its invite, as Your challenges does)
    GF().open(plugin(), { kind = "challenge", id = E.g2 }, true, function() end)
end, after = 10 })
add({ shot = "challenge-more-2-triangles" })
add({ fn = function(E)
    local w = require("gzreader_trianglesscreen").instance
    check(E, w ~= nil and w.challenge ~= nil and w.challenge.id == E.g2 and w.challenge.game.pic == "boat", "Maya's Triangles challenge opens: her picture")
    if not w then return end
    local Tr = require("gzreader_triangles")
    for _i, l in ipairs(Tr.build(Tr.picture("boat")).lines) do
        w.from = nil
        w:dot(l.a)
        w:dot(l.b)
    end
    w.challenge.game.began = os.time() - 70
end, after = 8 })
add({ shot = "challenge-more-3-triangles-done" })
add({ fn = function(E)
    local _, ev = maya("GET", "/api/v1/games/" .. E.g2 .. "/events?after=0")
    local mine
    for _i, e in ipairs(ev.events or {}) do if e.kind == "result" and e.by == E.will then mine = e.body end end
    check(E, mine and mine.done and mine.h == 0, "the picture finished: Will's time is on the hub (" .. tostring(mine and mine.d) .. " s)")
    local w = require("gzreader_trianglesscreen").instance
    check(E, w and tostring(w.note):find("Your time goes to the hub.", 1, true) ~= nil, "…and the page says so")
    if w then UIM():close(w) end
    closeSaid()
    -- Maya challenges Will to a sudoku
    local _, made = maya("POST", "/api/v1/games", { kind = "challenge", invite = { E.will }, setup = Ch().setup("sudoku", { seed = "tour:3" }, 1) })
    E.g3 = made.game and made.game.id
    -- (Play on its invite, as Your challenges does)
    GF().open(plugin(), { kind = "challenge", id = E.g3 }, true, function() end)
end, after = 14 })
add({ shot = "challenge-more-4-sudoku" })
add({ fn = function(E)
    local page = require("gzreader_puzzlescreen").instance
    check(E, page ~= nil and page.set and page.set.challenge == E.g3 and page.kind == "sudoku", "Maya's sudoku challenge opens on the puzzles' page")
    if not page then return end
    local P = require("gzreader_puzzles")
    local sd = P.daySudoku(page.pz)
    P.began(page.pz, "sudoku")
    for i = 1, 81 do
        if sd.given:sub(i, i) == "0" then P.sudokuSet(page.pz, i, tonumber(sd.answer:sub(i, i))) end
    end
    page:changed()
end, after = 8 })
add({ shot = "challenge-more-5-sudoku-done" })
add({ fn = function(E)
    local _, ev = maya("GET", "/api/v1/games/" .. E.g3 .. "/events?after=0")
    local mine
    for _i, e in ipairs(ev.events or {}) do if e.kind == "result" and e.by == E.will then mine = e.body end end
    check(E, mine and mine.done, "the sudoku finished: Will's time is on the hub")
    local f = io.open(E.out .. "/challenge-more-hub-checks.txt", "w")
    if f then f:write(table.concat(checks, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
