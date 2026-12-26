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
- a sudoku: a seed (always Normal: the owner, 2026-12-21, "build all of
  those", of the games offered as challenges; Pattern Tiles and Triangles
  were challenges already);
- the board's own games (the owner, 2026-12-16: "enable challenges for the
  new games"): Five Letters, Groups of Four, Spelling Hive, Letter Square,
  Pattern Tiles, Triangles: a seed, which each Kindle deals the game from
  (DEALT, below). Spelling Hive and Letter Square are made from Word Tiles'
  word list, so the challenge carries what the asker's came to (`sig`): a
  Kindle whose list makes another says so and doesn't play a different one.
  These are played on the game's own screen with the challenge's copy lent
  to it (gzreader_gameslot.lua); your own game of that kind stays as it was.
  A game that can be lost (Five Letters out of guesses, Groups of Four out
  of mistakes, a Letter Square given up) counts as not finished.
A challenge started by a GZreader that makes them differently (setup.v
not the game's own: Ch.vOf) can't be played: it says to update. The
sudoku's carries v 2, so a GZreader from before it says to update too.

Kept on this Kindle: HG.roomStore(plugin).challenges = { [id] = { kind,
set (a word game's or a maze's set, as the puzzles' page keeps it) or mj
(the Mahjong game) or m (a board game's { played, wins, game }, with began
and h, the hints taken), sent (the result has gone to the hub), result } },
the newest KEEP of them.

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
    V_OF = { sudoku = 2, meowdoku = 2 }, -- (a game added later: a GZreader from before it reads "newer" and says to update)
    GAMES = { cross = true, words = true, scramble = true, maze = true, mahjong = true, sudoku = true, meowdoku = true,
        wordguess = true, groups = true, hive = true, square = true, pattern = true, triangles = true },
    ORDER = { "cross", "words", "scramble", "maze", "sudoku", "meowdoku", "mahjong", "wordguess", "groups", "hive", "square", "pattern", "triangles" },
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

---------------------------------------------------------------- the board's own games

-- A board game dealt from a challenge's seed, the same on every Kindle: deal(seed) → its game (nil: the word lists
-- aren't on this Kindle), sig(game) → what the deal came to where that depends on a downloaded list, over(game) →
-- finished, won.
Ch.DEALT = {
    wordguess = {
        deal = function(seed)
            local words = require("gzreader_wordguess").words()
            return { answer = words[Pz().rng("challenge five letters:" .. seed).pick(#words)], guesses = {} }
        end,
        over = function(k) return k.over == true, k.won == true end,
    },
    groups = {
        deal = function(seed) return require("gzreader_groups").make(Pz().rng("challenge groups:" .. seed)) end,
        over = function(k) return k.over == true, k.won == true end,
    },
    hive = {
        lists = true,
        deal = function(seed) return require("gzreader_hive").fresh("challenge:" .. seed) end,
        sig = function(k) return tostring(k.letters) .. ":" .. tostring(k.total) end,
        over = function(k) return k.over == true, k.over == true end,
    },
    square = {
        lists = true,
        deal = function(seed) return require("gzreader_lettersquare").fresh("challenge:" .. seed) end,
        sig = function(k)
            local parts = {}
            for _i, side in ipairs(type(k.sides) == "table" and k.sides or {}) do parts[#parts + 1] = type(side) == "table" and table.concat(side) or tostring(side) end
            return table.concat(parts, ":")
        end,
        over = function(k) return k.over == true, k.won == true end,
    },
    pattern = {
        deal = function(seed) return require("gzreader_patterntiles").make(Pz().rng("challenge pattern:" .. seed)) end,
        over = function(k) return k.over == true, k.over == true end,
    },
    triangles = {
        deal = function(seed)
            local Tr = require("gzreader_triangles")
            return { pic = Tr.PICTURES[Pz().rng("challenge triangles:" .. seed).pick(#Tr.PICTURES)].id, drawn = {}, misses = 0, hints = 0 }
        end,
        over = function(k) return k.over == true, k.over == true end,
    },
}

--- The help a board game's challenge took: the hints its game counts, and the ones counted here (kept.m.h).
function Ch.helpOf(m)
    return (tonumber(m.h) or 0) + (type(m.game) == "table" and tonumber(m.game.hints) or 0)
end

---------------------------------------------------------------- the puzzle

--- What makes a challenge of `kind` the same everywhere (setup.spec), from
--- what you're playing now. Returns spec, or nil and why ("no_theme": a
--- word game with no theme chosen yet; "lists": Spelling Hive or Letter Square before its word list is here).
function Ch.spec(plugin, kind, now, salt)
    now = now or os.time()
    local seed = tostring(now) .. ":" .. tostring(salt or math.random(1, 999999))
    local dealt = Ch.DEALT[kind]
    if dealt then
        local sig
        if dealt.sig then
            local k = dealt.deal(seed)
            if not k then return nil, "lists" end
            sig = dealt.sig(k)
        end
        return { seed = seed, sig = sig }
    end
    if kind == "maze" then return { seed = seed, cols = Ch.MAZE.cols, rows = Ch.MAZE.rows } end
    if kind == "sudoku" or kind == "meowdoku" then return { seed = seed } end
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
--- set } (a word game or the maze: a set as the puzzles' page plays it) or
--- { kind, mj } (Mahjong) or { kind, m } (a board game dealt from the seed). nil and why ("rules_newer",
--- "rules_older", "bad"; "lists": its word list isn't on this Kindle; "lists_differ": this Kindle's list deals another).
function Ch.make(id, setup)
    if type(setup) ~= "table" or type(setup.spec) ~= "table" then return nil, "bad" end
    local v = tonumber(setup.v) or 0
    if not Ch.GAMES[setup.game] then return nil, v > Ch.V and "rules_newer" or "bad" end -- (a puzzle only a newer GZreader has)
    if v > Ch.vOf(setup.game) then return nil, "rules_newer" end
    if v < Ch.vOf(setup.game) then return nil, "rules_older" end
    local kind, spec = setup.game, setup.spec
    local seed = tostring(spec.seed or id)
    local dealt = Ch.DEALT[kind]
    if dealt then
        local k = dealt.deal(seed)
        if not k then return nil, "lists" end
        if dealt.sig and type(spec.sig) == "string" and dealt.sig(k) ~= spec.sig then return nil, "lists_differ" end
        return { kind = kind, m = { played = 1, wins = 0, game = k }, title = setup.title }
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
    if kind ~= "maze" and kind ~= "sudoku" and kind ~= "meowdoku" and #entries == 0 then return nil, "bad" end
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

-- Local time trials have one negative id per puzzle and are never sent or pruned with Hub rooms.
Ch.PACE = { cross=240, words=120, scramble=90, maze=90, sudoku=600, meowdoku=600, mahjong=420,
    wordguess=120, groups=180, hive=480, square=120, pattern=240, triangles=240 }

local function positions(plugin, id)
    if id >= 0 then return Ch.store(plugin) end
    plugin.store.time_trials = plugin.store.time_trials or {}
    return plugin.store.time_trials
end

function Ch.trial(plugin, kind, after)
    local id
    for i,k in ipairs(Ch.ORDER) do if k==kind then id=-i end end
    if not id then return end
    local all = positions(plugin,id)
    local kept = all[tostring(id)]
    if kept and not kept.result then return Ch.play(plugin,{id=id},after) end
    local spec, why = Ch.spec(plugin,kind)
    if not spec then
        return say(why=="lists" and _("Download this puzzle’s word list first.") or _("Start a solo game to choose a theme first."))
    end
    all[tostring(id)] = nil
    return Ch.play(plugin,{id=id,setup=Ch.setup(kind,spec,1)},after)
end

--- This Kindle's copy of challenge `id` (made from `game.setup` the first time): kept, or nil and why.
function Ch.mine(plugin, game)
    local id = tonumber(game.id)
    local all = positions(plugin,id)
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
    -- (closed, from the hub's Games page or someone's Your challenges: it's over as it stood, and nobody won)
    local closed = game.state == "over" and type(game.result) == "table" and game.result.closed == true
    if #waiting > 0 and not closed then
        lines[#lines + 1] = ""
        lines[#lines + 1] = T(_("Still to finish: %1"), HG().namesOf(waiting))
    end
    if closed then
        lines[#lines + 1] = ""
        lines[#lines + 1] = _("This challenge was closed on the hub. Nobody wins.")
    elseif game.state == "over" then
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
    -- (everyone's names first, when this Kindle hasn't looked at the hub's people since it started)
    if next(HG().names or {}) == nil and HG().people and not Ch.asked_names then
        Ch.asked_names = true
        return HG().people(plugin, function() Ch.showResults(plugin, id, after) end)
    end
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
--- `d`: seconds from the first move; `h`: help taken; `lost` (a game that can be lost): it counts as not finished.
function Ch.finish(plugin, id, d, h, lost)
    local kept = positions(plugin,id)[tostring(id)]
    if type(kept) ~= "table" or kept.result then return end
    kept.result = { done = not lost, d = math.max(0, math.floor(tonumber(d) or 0)), h = math.max(0, math.floor(tonumber(h) or 0)) }
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    if id < 0 then
        local finish = kept.result.d + Ch.HELP * kept.result.h
        local pace = Ch.PACE[kept.kind]
        local outcome = lost and _("Not finished") or finish == pace and _("Draw") or finish < pace and _("You win!") or _("Computer wins")
        return say(T(_("%1 · You %2 · Computer %3"), outcome, Ch.timeText(finish), Ch.timeText(pace)))
    end
    Ch.send(plugin, id, function(ok, data)
        if not ok then
            if lost then return say(_("That counts as not finished. It goes to your hub when the Kindle can reach it.")) end
            return say(T(_("Your time: %1. It goes to your hub when the Kindle can reach it."), Ch.timeText(kept.result.d)))
        end
        if data and data.state == "over" then return Ch.showResults(plugin, id) end
        if lost then return say(_("That counts as not finished. You'll see who won once everyone has finished.")) end
        say(T(_("Your time: %1. You'll see who won once everyone has finished."), Ch.timeText(kept.result.d)))
    end)
end

--- A board game's challenge after a move (or when its screen closes): the clock starts at the first move, a hint the
--- game doesn't count itself is counted, and a game that's over is finished.
function Ch.moved(plugin, id, kept, move, out, now)
    local m = kept.m
    if type(m) ~= "table" or type(m.game) ~= "table" or kept.result then return end
    now = now or os.time()
    if move then m.began = tonumber(m.began) or now end
    if move == "hint" and out and m.game.hints == nil then m.h = (tonumber(m.h) or 0) + 1 end
    local over, won = Ch.DEALT[kept.kind].over(m.game)
    if not over then return end
    Ch.finish(plugin, id, m.began and (now - m.began) or 0, Ch.helpOf(m), not won)
    return true
end

--- The puzzles' page finished a challenge's puzzle (`set`, the kept set; `kind`).
function Ch.solved(plugin, set, kind)
    local id = tonumber(set.challenge)
    if not id then return end
    local began = type(set.began) == "table" and tonumber(set.began[kind]) or nil
    local helped = type(set.helped) == "table" and set.helped[kind] and 1 or 0
    if kind == "meowdoku" and set.meowdoku then helped = set.meowdoku.hints end
    Ch.finish(plugin, id, began and (os.time() - began) or 0, helped)
end

--- A Mahjong challenge's table cleared (`g`, the kept game).
function Ch.mahjongDone(plugin, id, g)
    local h = (tonumber(g.hints) or 0) + (tonumber(g.shuffles) or 0) + (tonumber(g.undos) or 0)
    Board().record(plugin, { kind = "mahjong", set = { title = g.title or require("gzreader_mahjong").layoutName(g.layout), src = { kind = "challenge" } },
        began = g.began, helped = h > 0 or nil })
    Ch.finish(plugin, id, g.began and (os.time() - g.began) or 0, h)
end

---------------------------------------------------------------- playing

--- Play challenge `game` (as the hub sent it; `me`): its puzzle, or its results when you've finished.
function Ch.play(plugin, game, on_close)
    local id = tonumber(game.id)
    local kept, why = Ch.mine(plugin, game)
    if not kept then
        if why == "lists" then
            return say(T(_("%1 needs its word list on this Kindle first: open %1 from the game board once, then come back to the challenge."), Ch.gameName(game.setup.game)))
        end
        if why == "lists_differ" then
            return say(_("This Kindle's word list isn't the one the challenge was made with, so it would deal a different game. Update GZreader on both Kindles, then try again."))
        end
        return say(HG().whyText(why))
    end
    if kept.result or game.state == "over" then return Ch.showResults(plugin, id, on_close) end
    Log.info("challenge:", kept.kind, "opened")
    if kept.m then
        -- (a board game: its own screen, with the challenge's copy lent to it)
        local page = require("gzreader_gameslot").open(plugin, kept.kind, kept.m, {
            label = _("Challenge"),
            deal_text = _("This is a challenge: everyone asked plays this same game. Your own is where you left it, on the game board."),
            on_move = function(_k, out, move) Ch.moved(plugin, id, kept, move, out) end,
            on_close = function()
                Ch.moved(plugin, id, kept)
                if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
                if on_close then pcall(on_close) end
            end,
        })
        if not page then say(_("Close the game that's open first.")) end
        return page
    end
    if kept.kind == "mahjong" then
        return require("gzreader_mahjongscreen").show(plugin, { challenge = { id = id, game = kept.mj, title = kept.title }, on_close = on_close })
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
        if why == "lists" then return say(T(_("%1 needs its word list on this Kindle first: start a game of it once, then challenge."), Ch.gameName(kind))) end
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
