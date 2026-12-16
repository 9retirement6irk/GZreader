--[[--
Pattern Tiles for the game board (gzreader_gameboard.lua): a tray of tiles,
each with three things on it: a ground (a pattern over the whole tile), a
frame (an outline in the middle) and a heart (a small solid shape). Match
tiles that share one. Drawn by gzreader_patterntilesscreen.lua.

Choose a tile, then another that has the same ground, frame or heart:
everything the two share comes off both, and the second tile is the one you
go on from. A tile that shares nothing breaks the run (and becomes the tile
you go on from). When the tile you're on is bare, any tile may come next and
the run goes on. Clear every tile to finish; the longest run is your score,
and a tray cleared in one run is "unbroken".

Every ground, frame and heart is on an even number of tiles, so a tray can
always be cleared.

Kept: store.games.pattern = { played, wins, game = { cols, rows, cells = {
"abc", … } (a tile's ground, frame and heart, each a letter from "a", or "-"
once it's gone), at (the tile you're on; 0: none), run, best, breaks, moves,
over } }: strings, numbers and lists (it's also sent as JSON to the person's
other devices).
]]

local P = { COLS = 5, ROWS = 6, LAYERS = 3, KINDS = { 6, 5, 5 } } -- (how many grounds, frames and hearts there are)

local _ = require("gettext")

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

--- A new tray (`R`: gzreader_puzzles.lua's rng).
function P.make(R, cols, rows)
    cols, rows = cols or P.COLS, rows or P.ROWS
    local count = cols * rows
    local layers = {}
    for layer = 1, P.LAYERS do
        -- (each kind twice at a time: an even number of every one)
        local list = {}
        for _i = 1, count / 2 do
            local ch = string.char(96 + R.pick(P.KINDS[layer]))
            list[#list + 1] = ch
            list[#list + 1] = ch
        end
        layers[layer] = R.shuffle(list)
    end
    local cells = {}
    for i = 1, count do cells[i] = layers[1][i] .. layers[2][i] .. layers[3][i] end
    return { cols = cols, rows = rows, cells = cells, at = 0, run = 0, best = 0, breaks = 0, moves = 0 }
end

local function valid(k)
    if type(k) ~= "table" or type(k.cells) ~= "table" or type(k.cols) ~= "number" or type(k.rows) ~= "number" or #k.cells ~= k.cols * k.rows then return false end
    for _i, c in ipairs(k.cells) do if type(c) ~= "string" or #c ~= P.LAYERS then return false end end
    return type(k.run) == "number" and type(k.best) == "number"
end

--- Is a tile bare?
function P.bare(cell) return cell == ("-"):rep(P.LAYERS) end

--- The layers two tiles share (a list of 1–3), or an empty list.
function P.shared(a, b)
    local out = {}
    for layer = 1, P.LAYERS do
        local ch = a:sub(layer, layer)
        if ch ~= "-" and ch == b:sub(layer, layer) then out[#out + 1] = layer end
    end
    return out
end

--- How many grounds, frames and hearts are still on the tray.
function P.left(k)
    local n = 0
    for _i, c in ipairs(k.cells) do
        for layer = 1, P.LAYERS do if c:sub(layer, layer) ~= "-" then n = n + 1 end end
    end
    return n
end

local function strip(cell, layers)
    for _i, layer in ipairs(layers) do cell = cell:sub(1, layer - 1) .. "-" .. cell:sub(layer + 1) end
    return cell
end

--- Choose tile `i`. Returns { chose (it's now the tile you're on), matched (how many things came off each), broke
--- (the run ended), free (the tile you were on was bare: any tile could come next), won }, or nil and why: "over",
--- "bare" (nothing on that tile), "same" (it's the tile you're on).
function P.choose(k, i)
    if k.over then return nil, "over" end
    local cell = k.cells[i]
    if not cell then return nil, "bare" end
    if P.bare(cell) then return nil, "bare" end
    if k.at == i then return nil, "same" end
    local from = k.at > 0 and k.cells[k.at] or nil
    if not from or P.bare(from) then
        -- (the first tile, or one after a bare one: nothing to match yet, and the run isn't touched)
        k.at = i
        return { chose = true, free = from ~= nil }
    end
    local shared = P.shared(from, cell)
    k.moves = k.moves + 1
    if #shared == 0 then
        k.run = 0
        k.breaks = k.breaks + 1
        k.at = i
        return { chose = true, broke = true }
    end
    k.cells[k.at] = strip(from, shared)
    k.cells[i] = strip(cell, shared)
    k.run = k.run + 1
    if k.run > k.best then k.best = k.run end
    k.at = i
    local out = { chose = true, matched = #shared }
    if P.left(k) == 0 then
        k.over, k.at = true, 0
        out.won = true
    end
    return out
end

--- A tile that shares something with the one you're on (for a hint), or nil.
function P.hint(k)
    local from = k.at > 0 and k.cells[k.at] or nil
    if not from or P.bare(from) then return nil end
    for i, c in ipairs(k.cells) do
        if i ~= k.at and #P.shared(from, c) > 0 then return i end
    end
end

---------------------------------------------------------------- the game kept

function P.state(plugin)
    local games = Board().store(plugin)
    local m = games.pattern
    if not (type(m) == "table" and valid(m.game)) then
        m = type(m) == "table" and m or {}
        m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
        games.pattern = m
        P.deal(plugin)
    end
    return games.pattern, games.pattern.game
end

function P.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.pattern) == "table" and games.pattern or {}
    games.pattern = m
    m.played = (tonumber(m.played) or 0) + 1
    m.wins = tonumber(m.wins) or 0
    m.game = P.make(Pz().rng("pattern:" .. tostring(now or os.time()) .. ":" .. m.played))
    m.recorded = nil
    plugin:save()
    return m, m.game
end

function P.begun(k) return k.moves > 0 end

--- "a run of 12" / "unbroken" (the history's line).
function P.result(k)
    if k.breaks == 0 then return _("unbroken") end
    return require("ffi/util").template(_("a run of %1"), k.best)
end

--- Choose a tile. Returns P.choose's result with `unlocked` (achievements, when the tray is cleared), or nil and why.
function P.play(plugin, i, now)
    local m, k = P.state(plugin)
    local out, why = P.choose(k, i)
    if not out then return nil, why end
    if k.over and not m.recorded then
        m.recorded = true
        m.wins = (tonumber(m.wins) or 0) + 1
        local stats = Board().store(plugin).stats
        if k.breaks == 0 then stats.pattern_unbroken = (stats.pattern_unbroken or 0) + 1 end
        out.unlocked = Board().record(plugin, { kind = "pattern", set = { title = P.result(k) } }, now)
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return P
