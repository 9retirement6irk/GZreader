--[[--
Challenges on the device hub: the same puzzle for you and the friends you
ask (the owner, 2026-12-03: "make crossword, word search, scramble, maze,
and mahjong multiplayer with online through the hub").

Each plays it on their own Kindle, in their own time. When you finish,
your time and how much help you took go to the hub (a `result` event:
{ done, d (seconds from your first move), h (help taken) }). Once everyone
asked has finished, or said no, or a week has gone, the hub ranks them
(hub/gzhub/games.py, `settle`): finished first, then the fastest, each
help counting as 30 seconds more.

The puzzle is made from what the challenge's setup carries
(`setup.spec`), so every Kindle makes the same one:
- a crossword, a word search or a scramble: the theme's words and clues as
  you had them (Board.playing), and a seed;
- a maze: a seed, and its size (MAZE, the same on every screen);
- Mahjong: a seed and the table (each Kindle deals it with the seed);
- a sudoku or a Pattern Tiles tray: a seed (the sudoku is Normal);
- Triangles: which picture (its dots are the same on every Kindle).
(The last three: the owner, 2026-12-21, "build all of those", of Sudoku,
Pattern Tiles and Triangles as challenges.)
A challenge started by a GZreader that makes them differently (setup.v
not the game's own: Ch.vOf) can't be played: it says to update. The three
added later carry v 2, so a GZreader from before them says to update too.

Kept on this Kindle: HG.roomStore(plugin).challenges = { [id] = { kind,
set (a word game's, a maze's or a sudoku's set, as the puzzles' page keeps
it) or mj (the Mahjong game), pt (the Pattern Tiles tray) or tr (the
Triangles picture), sent (the result has gone to the hub), result } }, the
newest KEEP of them.

It's a game module as gzreader_gamefriends.lua opens them: KIND, new,
keep, kept, open (Room) and show (the screen): Your online games lists
challenges with the others, and an invite to one is answered the same way.
A challenge's line says which puzzle it is and who's finished.

Only numbers and the puzzle's kind go in the log: never names or words.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

local Ch = {
    KIND = "challenge",
    V = 1,                -- how a challenge's puzzle is made from its spec; another V: update
    V_OF = { sudoku = 2, pattern = 2, triangles = 2 }, -- (the games added later: a GZreader from before them reads "newer")
    GAMES = { cross = true, words = true, scramble = true, maze = true, mahjong = true, sudoku = true, pattern = true, triangles = true },
    ORDER = { "cross", "words", "scramble", "maze", "mahjong", "sudoku", "pattern", "triangles" },
    MAX = 7,              -- friends asked
    ENTRIES = 24,         -- a word game's words sent
    CLUE = 110,           -- bytes of a clue sent
    MAZE = { cols = 12, rows = 16 },
    KEEP = 30,            -- challenges kept on this Kindle
    HELP = 30,            -- seconds a help counts for (the hub's CHALLENGE_HELP)
}

local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 5 }) end

--- "4:07", "1:02:15".
function Ch.timeText(d)
    d = math.max(0, math.floor(tonumber(d) or 0))
    if d >= 3600 then return string.format("%d:%02d:%02d", math.floor(d / 3600), math.floor(d / 60) % 60, d % 60) end
    return string.format("%d:%02d", math.floor(d / 60), d % 60)
end

--- A puzzle's name: "Crossword", "Mahjong".
function Ch.gameName(kind) return require("gzreader_gameboardscreen").gameName(kind) end

--- How a challenge of `kind` is made (its setup's v).
function Ch.vOf(kind) return Ch.V_OF[kind] or Ch.V end

---------------------------------------------------------------- the puzzle

--- What makes a challenge of `kind` the same everywhere (setup.spec), from
--- what you're playing now. Returns spec, or nil and why ("no_theme": a
--- word game with no theme chosen yet).
function Ch.spec(plugin, kind, now, salt)
    now = now or os.time()
    local seed = tostring(now) .. ":" .. tostring(salt or math.random(1, 999999))
    if kind == "maze" then return { seed = seed, cols = Ch.MAZE.cols, rows = Ch.MAZE.rows } end
    if kind == "sudoku" or kind == "pattern" then return { seed = seed } end
    if kind == "triangles" then
        -- (a picture: its name is told only when it's finished, so the challenge isn't titled with it)
        local Tr = require("gzreader_triangles")
        return { seed = seed, pic = Tr.PICTURES[Pz().rng("challenge:" .. seed).pick(#Tr.PICTURES)].id }
    end
    if kind == "mahjong" then
        local Mj = require("gzreader_mahjong")
        local m = Board().store(plugin).mahjong
        local last = type(m) == "table" and type(m.game) == "table" and m.game.layout or nil
        local layout = Mj.LAYOUTS[math.random(1, #Mj.LAYOUTS)].id
        if last then
            for i, l in ipairs(Mj.LAYOUTS) do if l.id == last then layout = Mj.LAYOUTS[i % #Mj.LAYOUTS + 1].id end end
        end
        return { seed = seed, layout = layout, title = Mj.layoutName(layout) }
    end
    local set = Board().playing(plugin, kind)
    if not set then return nil, "no_theme" end
    local entries = {}
    for _i, e in ipairs(set.entries or {}) do
        if #entries >= Ch.ENTRIES then break end
        if type(e) == "table" and type(e.word) == "string" then
            local clue = type(e.clue) == "string" and e.clue or nil
            if clue and #clue > Ch.CLUE then
                clue = clue:sub(1, Ch.CLUE):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…"
            end
            entries[#entries + 1] = { word = e.word, clue = clue }
        end
    end
    return { seed = seed, title = set.title, entries = entries, own = set.own }
end

--- The hub's setup for a challenge of `kind` with `n` friends asked.
function Ch.setup(kind, spec, n)
    return { game = kind, title = spec.title or Ch.gameName(kind), spec = spec, v = Ch.vOf(kind), seats = math.max(2, (n or 1) + 1) }
end

--- The puzzle a challenge's setup makes, for this Kindle to keep: { kind,
--- set } (a word game, the maze or a sudoku: a set as the puzzles' page plays it),
--- { kind, mj } (Mahjong), { kind, pt } (Pattern Tiles) or { kind, tr } (Triangles).
--- nil and why ("rules_newer", "rules_older", "bad").
function Ch.make(id, setup)
    if type(setup) ~= "table" or type(setup.spec) ~= "table" then return nil, "bad" end
    local v = tonumber(setup.v) or 0
    if not Ch.GAMES[setup.game] then return nil, v > Ch.V and "rules_newer" or "bad" end -- (a puzzle a newer GZreader has)
    if v > Ch.vOf(setup.game) then return nil, "rules_newer" end
    if v < Ch.vOf(setup.game) then return nil, "rules_older" end
    local kind, spec = setup.game, setup.spec
    local seed = tostring(spec.seed or id)
    if kind == "pattern" then
        return { kind = kind, pt = require("gzreader_patterntiles").make(Pz().rng("pattern:challenge:" .. seed)), title = setup.title }
    end
    if kind == "triangles" then
        -- (a picture this GZreader hasn't got: a newer one's)
        if type(spec.pic) ~= "string" or not require("gzreader_triangles").picture(spec.pic) then return nil, "rules_newer" end
        return { kind = kind, tr = { pic = spec.pic, drawn = {}, misses = 0, hints = 0 }, title = setup.title }
    end
    if kind == "mahjong" then
        local R = Pz().rng("mahjong:" .. seed)
        local mj = require("gzreader_mahjong").new(spec.layout, R.pick)
        return { kind = kind, mj = mj, title = setup.title }
    end
    local entries = {}
    for _i, e in ipairs(type(spec.entries) == "table" and spec.entries or {}) do
        if type(e) == "table" and type(e.word) == "string" then entries[#entries + 1] = { word = e.word, clue = type(e.clue) == "string" and e.clue or nil } end
    end
    if kind ~= "maze" and kind ~= "sudoku" and #entries == 0 then return nil, "bad" end
    local set = { fixed = true, day = "challenge:" .. seed, kinds = { kind }, title = tostring(setup.title or Ch.gameName(kind)),
        src = { kind = "challenge" }, entries = entries, own = spec.own or nil, challenge = id }
    if kind == "maze" then
        local cols, rows = tonumber(spec.cols) or Ch.MAZE.cols, tonumber(spec.rows) or Ch.MAZE.rows
        set.maze_size = { cols = math.max(4, math.min(30, cols)), rows = math.max(4, math.min(40, rows)) }
    end
    return { kind = kind, set = set, title = setup.title }
end

---------------------------------------------------------------- kept here

function Ch.store(plugin)
    local st = HG().roomStore(plugin)
    st.challenges = type(st.challenges) == "table" and st.challenges or {}
    return st.challenges
end

--- This Kindle's copy of challenge `id` (made from `game.setup` the first time): kept, or nil and why.
function Ch.mine(plugin, game)
    local id = tonumber(game.id)
    local all = Ch.store(plugin)
    local key = tostring(id)
    if type(all[key]) == "table" then return all[key] end
    local made, why = Ch.make(id, game.setup)
    if not made then return nil, why end
    all[key] = made
    -- (the newest KEEP)
    local ids = {}
    for k in pairs(all) do if tonumber(k) then ids[#ids + 1] = tonumber(k) end end
    table.sort(ids)
    for i = 1, #ids - Ch.KEEP do all[tostring(ids[i])] = nil end
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return made
end

---------------------------------------------------------------- results

--- The ranking to show: the hub's when it's over, else the results so far
--- (from the game's events). { { who, done, d, h, place } }, plus who's
--- still to finish (players without one), for `game` and its `events`.
function Ch.standings(game, events)
    local result = type(game.result) == "table" and game.result or nil
    if result and type(result.ranking) == "table" then
        local out = {}
        for _i, r in ipairs(result.ranking) do
            if type(r) == "table" then out[#out + 1] = { who = tonumber(r.who), done = r.done == true, d = tonumber(r.d), h = tonumber(r.h) or 0, place = tonumber(r.place) } end
        end
        return out, {}
    end
    local got, out = {}, {}
    for _i, e in ipairs(type(events) == "table" and events or {}) do
        local who = tonumber(e.by)
        if e.kind == "result" and who and not got[who] and type(e.body) == "table" then
            got[who] = true
            out[#out + 1] = { who = who, done = e.body.done == true, d = tonumber(e.body.d), h = tonumber(e.body.h) or 0 }
        end
    end
    local function score(r) return r.done and ((r.d or 1e7) + Ch.HELP * r.h) or 1e9 end
    table.sort(out, function(a, b) if score(a) ~= score(b) then return score(a) < score(b) end return a.who < b.who end)
    local last, place
    for i, r in ipairs(out) do
        if score(r) ~= last then place, last = i, score(r) end
        r.place = place
    end
    local waiting = {}
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do
        if not got[tonumber(p)] then waiting[#waiting + 1] = tonumber(p) end
    end
    for _i, p in ipairs(type(game.invited) == "table" and game.invited or {}) do waiting[#waiting + 1] = tonumber(p) end
    return out, waiting
end

--- A standing in words: "1. You · 4:07 · 1 help", "3. Sam · didn't finish".
function Ch.rowText(r, me)
    local name = r.who == me and _("You") or HG().name(r.who)
    local parts = { (r.place and (r.place .. ".  ") or "") .. name }
    if r.done then
        parts[#parts + 1] = r.d and Ch.timeText(r.d) or _("finished")
        if (r.h or 0) > 0 then parts[#parts + 1] = r.h == 1 and _("1 help") or T(_("%1 helps"), r.h) end
    else
        parts[#parts + 1] = _("didn't finish")
    end
    return table.concat(parts, " · ")
end

--- What the results say: the title, then each standing, then who's still playing.
function Ch.resultsText(game, events, me)
    local rows, waiting = Ch.standings(game, events)
    local lines = {}
    for _i, r in ipairs(rows) do lines[#lines + 1] = Ch.rowText(r, me) end
    if #rows == 0 then lines[1] = _("Nobody has finished yet.") end
    if #waiting > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = T(_("Still to finish: %1"), HG().namesOf(waiting))
    end
    if game.state == "over" then
        local w = type(game.result) == "table" and tonumber(game.result.winner)
        lines[#lines + 1] = ""
        if w == me then lines[#lines + 1] = _("You won!")
        elseif w and w > 0 then lines[#lines + 1] = T(_("%1 won."), HG().name(w))
        elseif #rows > 1 and rows[1].place == rows[2].place and rows[1].done then lines[#lines + 1] = _("A tie for first place.") end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = T(_("Finished first, then the fastest: each help counts as %1 seconds more."), Ch.HELP)
    return table.concat(lines, "\n")
end

--- Show a challenge's results (fetched now): then after().
function Ch.showResults(plugin, id, after)
    HG().request(plugin, "GET", "/api/v1/games/" .. id .. "/events?after=0", nil, function(code, data)
        HG().request(plugin, "GET", "/api/v1/games/" .. id, nil, function(gcode, gdata)
            if code ~= 200 or gcode ~= 200 or type(gdata.game) ~= "table" then return say(HG().whyText(nil)) end
            local game = gdata.game
            local me = tonumber(gdata.me)
            local title = T(_("%1 challenge: %2"), Ch.gameName(game.setup and game.setup.game), tostring(game.setup and game.setup.title or ""))
            local viewer = require("ui/widget/textviewer"):new{ title = title, text = Ch.resultsText(game, data.events, me), justified = false }
            if after then viewer.close_callback = after end
            UIManager:show(viewer)
        end)
    end)
end

--- Send this Kindle's result for challenge `id` (kept: Ch.mine's), unless it's gone already. cb(ok, data).
function Ch.send(plugin, id, cb)
    local kept = Ch.store(plugin)[tostring(id)]
    if type(kept) ~= "table" or type(kept.result) ~= "table" or kept.sent then return cb and cb(false) end
    HG().request(plugin, "POST", "/api/v1/games/" .. id .. "/events", { kind = "result", body = kept.result }, function(code, data)
        if code == 200 or (code == 409 and type(data) == "table" and (data.error == "done_already" or data.error == "over")) then
            kept.sent = true
            if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
            Log.info("challenge: a result sent", type(data) == "table" and data.state == "over" and "(it's over)" or "")
            return cb and cb(true, type(data) == "table" and data or {})
        end
        Log.info("challenge: the result couldn't be sent yet, code", tostring(code))
        if cb then cb(false) end
    end)
end

--- Results finished while the hub couldn't be reached: sent now.
function Ch.flush(plugin)
    for key, kept in pairs(Ch.store(plugin)) do
        if type(kept) == "table" and type(kept.result) == "table" and not kept.sent and tonumber(key) then Ch.send(plugin, tonumber(key)) end
    end
end

--- A challenge's puzzle finished on this Kindle: keep the result and send it.
--- `d`: seconds from the first move; `h`: help taken.
function Ch.finish(plugin, id, d, h)
    local kept = Ch.store(plugin)[tostring(id)]
    if type(kept) ~= "table" or kept.result then return end
    kept.result = { done = true, d = math.max(0, math.floor(tonumber(d) or 0)), h = math.max(0, math.floor(tonumber(h) or 0)) }
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    Ch.send(plugin, id, function(ok, data)
        if not ok then
            return say(T(_("Your time: %1. It goes to your hub when the Kindle can reach it."), Ch.timeText(kept.result.d)))
        end
        if data and data.state == "over" then return Ch.showResults(plugin, id) end
        say(T(_("Your time: %1. You'll see who won once everyone has finished."), Ch.timeText(kept.result.d)))
    end)
end

--- The puzzles' page finished a challenge's puzzle (`set`, the kept set; `kind`).
function Ch.solved(plugin, set, kind)
    local id = tonumber(set.challenge)
    if not id then return end
    local began = type(set.began) == "table" and tonumber(set.began[kind]) or nil
    local helped = type(set.helped) == "table" and set.helped[kind] and 1 or 0
    Ch.finish(plugin, id, began and (os.time() - began) or 0, helped)
end

--- A Mahjong challenge's table cleared (`g`, the kept game).
function Ch.mahjongDone(plugin, id, g)
    local h = (tonumber(g.hints) or 0) + (tonumber(g.shuffles) or 0) + (tonumber(g.undos) or 0)
    Board().record(plugin, { kind = "mahjong", set = { title = g.title or require("gzreader_mahjong").layoutName(g.layout), src = { kind = "challenge" } },
        began = g.began, helped = h > 0 or nil })
    Ch.finish(plugin, id, g.began and (os.time() - g.began) or 0, h)
end

--- A Pattern Tiles challenge's tray cleared (`k`, the kept tray): the hints taken are its help.
function Ch.patternDone(plugin, id, k)
    local h = tonumber(k.hints) or 0
    Board().record(plugin, { kind = "pattern", set = { title = require("gzreader_patterntiles").result(k), src = { kind = "challenge" } },
        began = k.began, helped = h > 0 or nil })
    Ch.finish(plugin, id, k.began and (os.time() - k.began) or 0, h)
end

--- A Triangles challenge's picture finished (`k`, the kept picture): the lines drawn for you are its help.
function Ch.trianglesDone(plugin, id, k)
    local h = tonumber(k.hints) or 0
    Board().record(plugin, { kind = "triangles", set = { title = require("gzreader_triangles").picture(k.pic).title, src = { kind = "challenge" } },
        began = k.began, helped = h > 0 or nil })
    Ch.finish(plugin, id, k.began and (os.time() - k.began) or 0, h)
end

---------------------------------------------------------------- playing

--- Play challenge `game` (as the hub sent it; `me`): its puzzle, or its results when you've finished.
function Ch.play(plugin, game, on_close)
    local id = tonumber(game.id)
    local kept, why = Ch.mine(plugin, game)
    if not kept then return say(HG().whyText(why)) end
    if kept.result or game.state == "over" then return Ch.showResults(plugin, id, on_close) end
    Log.info("challenge:", kept.kind, "opened")
    if kept.kind == "mahjong" then
        return require("gzreader_mahjongscreen").show(plugin, { challenge = { id = id, game = kept.mj, title = kept.title }, on_close = on_close })
    end
    if kept.kind == "pattern" then
        return require("gzreader_patterntilesscreen").show(plugin, { challenge = { id = id, game = kept.pt }, on_close = on_close })
    end
    if kept.kind == "triangles" then
        return require("gzreader_trianglesscreen").show(plugin, { challenge = { id = id, game = kept.tr }, on_close = on_close })
    end
    local page = require("gzreader_puzzlescreen").show(plugin, kept.kind, { set = kept.set, kinds = { kept.kind } })
    if page and on_close then
        local was = page.onCloseWidget
        page.onCloseWidget = function(self_) was(self_); pcall(on_close) end
    end
    return page
end

-- (as gzreader_gamefriends.lua opens a game: Room.open, then the screen's show)
function Ch.new(game, me)
    if type(game) ~= "table" then return nil, "not_found" end
    local setup = game.setup
    if type(setup) == "table" and (tonumber(setup.v) or 0) > Ch.vOf(setup.game) then return nil, "rules_newer" end
    return { id = tonumber(game.id), game = game, me = me }
end
function Ch.keep() end
function Ch.kept() return nil end
function Ch.open(plugin, id, join, on_open) return HG().open(plugin, Ch, id, join, on_open) end
function Ch.show(plugin, opts)
    local room = opts and opts.room
    if not room then return end
    return Ch.play(plugin, room.game, opts.on_close)
end

---------------------------------------------------------------- starting one

--- Ask friends to a challenge of `kind`: who (up to MAX), then the hub makes
--- it with them asked, and you play it first.
function Ch.ask(plugin, kind, on_close)
    local spec, why = Ch.spec(plugin, kind)
    if not spec then
        if why == "no_theme" then return say(_("Choose a theme first (Theme… in the game's menu): your friends get the same words.")) end
        return
    end
    HG().request(plugin, "GET", "/api/v1/people", nil, function(code, data)
        if code ~= 200 then return say(HG().whyText(nil)) end
        local me = tonumber(data.me)
        local list = {}
        for _i, p in ipairs(type(data.people) == "table" and data.people or {}) do
            if type(p) == "table" and tonumber(p.id) and tonumber(p.id) ~= me then list[#list + 1] = { id = tonumber(p.id), name = tostring(p.name or "?") } end
        end
        if #list == 0 then return say(_("Nobody else is on your hub yet. Add people on the hub's Users page.")) end
        local ButtonDialog = require("ui/widget/buttondialog")
        local chosen, d = {}, nil
        local function show()
            if d then UIManager:close(d) end
            local n, ids = 0, {}
            for _i, p in ipairs(list) do if chosen[p.id] then n = n + 1; ids[#ids + 1] = p.id end end
            local rows = {}
            for _i, p in ipairs(list) do
                local on = chosen[p.id] == true
                rows[#rows + 1] = { { text = (on and "\u{2611} " or "\u{2610} ") .. p.name, enabled = on or n < Ch.MAX, callback = function()
                    chosen[p.id] = not on or nil
                    show()
                end } }
            end
            rows[#rows + 1] = {
                { text = _("Cancel"), callback = function() UIManager:close(d) end },
                { text = n > 0 and T(_("Challenge %1"), HG().namesOf(ids)) or _("Choose who to challenge"), enabled = n > 0, callback = function()
                    UIManager:close(d)
                    Ch.create(plugin, kind, spec, ids, on_close)
                end },
            }
            d = ButtonDialog:new{ title = T(_("%1 challenge: %2\nThe same puzzle for each of you. Fastest wins."), Ch.gameName(kind), spec.title or Ch.gameName(kind)),
                title_align = "center", buttons = rows }
            UIManager:show(d)
            Ch.dialog = d
        end
        show()
    end)
end

--- Make the challenge on the hub with `ids` asked, then play it.
function Ch.create(plugin, kind, spec, ids, on_close)
    HG().request(plugin, "POST", "/api/v1/games", { kind = Ch.KIND, invite = ids, setup = Ch.setup(kind, spec, #ids) }, function(code, data)
        if code ~= 200 or type(data) ~= "table" or type(data.game) ~= "table" then
            return say(HG().whyText(type(data) == "table" and data.error or nil))
        end
        Log.info("challenge: made,", kind, #ids, "asked")
        pcall(function() require("gzreader_gamefriends").note(plugin, { invites_sent = 1 }) end)
        Ch.play(plugin, data.game, on_close)
    end)
end

return Ch
