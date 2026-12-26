-- The Kindle's own puzzle makers, for test_play.py: gzreader_puzzles.lua, gzreader_gameboard.lua's makeSet,
-- gzreader_mahjong.lua and gzreader_patterntiles.lua, run with luajit on the cases a JSON file lists, so the hub's
-- ports (gzhub/puzzles.py, gzhub/tilegames.py) can be checked to make the very same puzzles; and ("kindle") a
-- record played on the hub, taken by a Kindle's own code (gzreader_hubsync.lua), to see what the Kindle makes of it.
--   luajit puzzles_side.lua <plugin dir> <tests lib dir> <cases.json>   prints the results, as JSON, one per case
local dir, lib, file = arg[1], arg[2], arg[3]
package.path = dir .. "/?.lua;" .. lib .. "/?.lua;" .. package.path
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
package.loaded["gzreader_log"] = setmetatable({}, { __index = function() return function() end end })
local dk = require("dkjson")
local function list(t) return setmetatable(t, { __jsontype = "array" }) end
package.loaded["gzreader_json"] = { list = list, encode = dk.encode, decode = dk.decode }
package.loaded["gzreader_update"] = { idlePlace = function() return true end }
package.loaded["ui/uimanager"] = {} -- (gzreader_challenge.lua asks for it; making a puzzle shows nothing)

local Pz = require("gzreader_puzzles")
local Board = require("gzreader_gameboard")
local Mahjong = require("gzreader_mahjong")
local Pattern = require("gzreader_patterntiles")
local Tri = require("gzreader_triangles")
local Sync = require("gzreader_hubsync")

local f = assert(io.open(file))
local cases = dk.decode(f:read("*a"))
f:close()

local function words(ws)
    local out = list({})
    for _i, w in ipairs(ws.words) do out[#out + 1] = list({ w.word, w.x, w.y, w.dx, w.dy }) end
    return out
end
local function crossOut(cw)
    local out = list({})
    for _i, w in ipairs(cw.words) do out[#out + 1] = list({ w.word, w.x, w.y, w.d, w.n }) end
    return { cols = cw.cols, rows = cw.rows, words = out }
end
-- (a set's puzzles played through the Kindle's own functions: a plugin that keeps the set)
local function onSet(set)
    local plugin = { store = { games = {} }, save = function() end }
    return Pz.forSet(plugin, set)
end

local results = list({})
for _i, c in ipairs(cases) do
    local r
    if c.what == "rng" then
        local R = Pz.rng(c.seed)
        r = list({})
        for k = 1, 6 do r[k] = R.pick(c.n) end
    elseif c.what == "sudoku" then
        r = Pz.sudoku(c.seed, c.wanted)
    elseif c.what == "words" then
        local ws = Pz.wordSearch(c.seed, c.size, c.count, c.first, c.only, c.dirs)
        r = { size = ws.size, grid = ws.grid, words = words(ws) }
    elseif c.what == "cross" then
        r = crossOut(Pz.crossword(c.seed, c.entries, c.size, c.count))
    elseif c.what == "maze" then
        r = list(Pz.maze(c.seed, c.cols, c.rows).cells)
    elseif c.what == "jumble" then
        r = Pz.jumble(c.word, c.seed, c.first)
    elseif c.what == "trace" then
        r = list(Pz.mazeTrace(Pz.maze(c.seed, c.cols, c.rows), c.at, c.cells))
    elseif c.what == "set" then
        -- a set made as Board.makeSet makes it, then each of its puzzles as a Kindle makes them
        local set = Board.makeSet(c.src, c.title, c.entries, c.now)
        set.level = c.level
        if c.own then set.own = true end
        local pz = onSet(set)
        local entries = list({})
        for _j, e in ipairs(set.entries) do entries[#entries + 1] = list({ e.word, e.clue or false }) end
        local cw, fill = Pz.dayCross(pz)
        local ws = Pz.dayWords(pz)
        local sc = Pz.dayScramble(pz)
        local scr = list({})
        for _j, e in ipairs(sc.words) do scr[#scr + 1] = list({ e.w, e.cur, e.c or false }) end
        local su = Pz.daySudoku(pz)
        local mz = Pz.dayMaze(pz, c.cols or 12, c.rows or 15)
        r = { day = set.day, entries = entries, cross = crossOut(cw), fill = fill, words = words(ws), grid = ws.grid, scramble = scr,
            sudoku = su.given, maze = list(mz.cells) }
    elseif c.what == "mahjong" then
        local R = Pz.rng(c.seed)
        local g = Mahjong.new(c.layout, R.pick)
        local tiles = list({})
        for _j, t in ipairs(g.tiles) do tiles[#tiles + 1] = list({ t.x, t.y, t.z, t.s, t.n or false }) end
        local plan = list({})
        for _j, p in ipairs(g.plan) do plan[#plan + 1] = list({ p[1], p[2] }) end
        local ha, hb = Mahjong.hint(g.tiles, R.pick, g.plan)
        r = { tiles = tiles, plan = plan, hint = list({ ha, hb }) }
    elseif c.what == "challenge" then
        -- a challenge's puzzle as a Kindle makes it from the hub's setup (gzreader_challenge.lua's Ch.make): what
        -- the puzzle is, said so the hub's port (gzhub/challenges.py) can be held against it
        local Ch = require("gzreader_challenge")
        -- (GZreader's word lists, as the plugin carries them: Spelling Hive and Letter Square are made from them; with
        -- c.no_lists, a Kindle that hasn't got them)
        local W, WT = require("gzreader_gamewords"), require("gzreader_wordtiles")
        local lists = c.no_lists and "/nonexistent" or (dir .. "/data/games")
        if W.dir ~= lists then
            W.dir, WT.words_path = lists, lists .. "/words_en.txt"
            WT.forgetWords()
        end
        local made, why = Ch.make(c.id, c.setup)
        if not made then
            r = { why = why }
        elseif made.mj then
            local tiles = list({})
            for _j, t in ipairs(made.mj.tiles) do tiles[#tiles + 1] = list({ t.x, t.y, t.z, t.s, t.n or false }) end
            r = { kind = made.kind, layout = made.mj.layout, tiles = tiles }
        elseif made.m then
            local k = made.m.game
            r = { kind = made.kind, answer = k.answer or false, cells = k.cells and list(k.cells) or false, pic = k.pic or false }
            if made.kind == "groups" then
                r.answer, r.words, r.groups = nil, list(k.words), list({})
                for _j, g in ipairs(k.groups) do r.groups[#r.groups + 1] = list({ g.title, list(g.words) }) end
            elseif made.kind == "hive" then
                r.hive = list({ k.letters, k.total, list(k.words) })
            elseif made.kind == "square" then
                r.answer, r.sides = list(k.answer), list(k.sides)
            end
            -- (what a Kindle writes in a new challenge's spec of what the deal came to)
            local sig = Ch.DEALT[made.kind].sig
            r.sig = sig and sig(k) or false
        elseif made.set then
            local pz = onSet(made.set)
            r = { kind = made.kind, day = made.set.day, title = made.set.title }
            if made.kind == "sudoku" then r.sudoku = Pz.daySudoku(pz).given
            elseif made.kind == "meowdoku" then
                local m = require("gzreader_meowdoku").game(made.set)
                r.regions, r.answer = m.regions, m.answer
            elseif made.kind == "maze" then
                local size = made.set.maze_size
                r.maze, r.size = list(Pz.dayMaze(pz, size.cols, size.rows).cells), list({ size.cols, size.rows })
            elseif made.kind == "cross" then
                local cw, fill = Pz.dayCross(pz)
                r.cross, r.fill = crossOut(cw), fill
            elseif made.kind == "words" then
                local ws = Pz.dayWords(pz)
                r.words, r.grid = words(ws), ws.grid
            elseif made.kind == "scramble" then
                r.scramble = list({})
                for _j, e in ipairs(Pz.dayScramble(pz).words) do r.scramble[#r.scramble + 1] = list({ e.w, e.cur, e.c or false }) end
            end
        end
    elseif c.what == "pattern" then
        r = list(Pattern.make(Pz.rng(c.seed)).cells)
    elseif c.what == "trophies" then
        -- the trophies a Kindle's tests give for these totals
        local stats = c.stats
        stats.counts = stats.counts or {}
        r = list({})
        for _j, a in ipairs(Board.ACHIEVEMENTS) do
            if a.test(stats, c.today) then r[#r + 1] = a.id end
        end
    elseif c.what == "kindle" then
        -- the record as the hub sends it, taken by a Kindle (Sync.SECTIONS.games.apply): what its own code makes of it
        local plugin = { store = { games = {} }, save = function() end }
        assert(Sync.SECTIONS.games.apply(plugin, Sync.unpack(c.doc)), "not taken")
        local st = plugin.store.games
        r = { total = st.stats.total or 0, unlocked = list({}), history = list({}), progress = {} }
        for id in pairs(st.unlocked) do r.unlocked[#r.unlocked + 1] = id end
        table.sort(r.unlocked)
        for _j, h in ipairs(st.history) do r.history[#r.history + 1] = list({ h.k, h.s or false, h.src or false }) end
        for _j, kind in ipairs({ "cross", "words", "scramble", "maze", "sudoku", "meowdoku" }) do
            local how, set = Board.progress(plugin, kind)
            r.progress[kind] = how
            if set then
                local pz = Pz.forSet(plugin, set)
                if kind == "cross" then r.cross_fill = select(2, Pz.dayCross(pz)) end
                if kind == "words" then
                    local found = select(2, Pz.dayWords(pz))
                    local n = 0
                    for _k in pairs(found) do n = n + 1 end
                    r.words_found = n
                end
                if kind == "scramble" then
                    local sc = Pz.dayScramble(pz)
                    r.scramble_done, r.scramble_at = Pz.scrambleDone(sc), sc.at
                end
                if kind == "sudoku" then r.sudoku_fill = Pz.daySudoku(pz).fill end
                if kind == "meowdoku" then r.meowdoku_fill = require("gzreader_meowdoku").game(set).fill end
                if kind == "maze" then
                    local fixed = set.maze_size or {}
                    local at = select(2, Pz.dayMaze(pz, fixed.cols or 12, fixed.rows or 15))
                    r.maze_at, r.maze_size = at, list({ fixed.cols or false, fixed.rows or false })
                end
            end
        end
        if type(st.mahjong) == "table" and type(st.mahjong.game) == "table" then
            local g = select(2, Mahjong.state(plugin))
            r.mahjong = { left = Mahjong.left(g.tiles), over = g.over == true, begun = Mahjong.begun(g), wins = st.mahjong.wins or 0, pairs = #Mahjong.pairsNow(g.tiles) }
        end
        if type(st.pattern) == "table" and type(st.pattern.game) == "table" then
            local k = select(2, Pattern.state(plugin))
            r.pattern = { left = Pattern.left(k), over = k.over == true, best = k.best, at = k.at }
        end
        if type(st.triangles) == "table" and type(st.triangles.game) == "table" then
            local k = select(2, Tri.state(plugin))
            local filled = 0
            for _k in pairs(Tri.filled(k)) do filled = filled + 1 end
            r.triangles = { pic = k.pic, drawn = #k.drawn, filled = filled, over = k.over == true }
        end
    end
    results[#results + 1] = r
end
io.write(dk.encode(results))
