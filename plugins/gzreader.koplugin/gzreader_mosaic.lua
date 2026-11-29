--[[--
Mosaic on the game board: a tile-laying game for you and the computer.

A hundred tiles of five kinds (twenty of each) in a bag. Each round five
trays are filled with four tiles each from the bag. In turn, a player takes
every tile of one kind from one tray (the tray's others slide to the
middle of the table) or every tile of one kind from the middle (the first
to take from the middle also takes the "first" marker: they begin the next
round, and it costs a point). The tiles taken go on one of the player's
five rows (row 1 holds one tile, row 5 five): a row holds one kind at a
time, and not a kind its wall already has in that row. Tiles that don't
fit go to the floor, and cost points.

When the trays and the middle are empty the round ends: every full row
sends one tile to the wall beside it (each kind has its place in each
row), which scores 1, or the length of the lines of tiles it joins across
and down. The rest of that row's tiles go into the box; rows not full
stay. The floor costs 1, 1, 2, 2, 2, 3, 3 (a score never goes under 0).
The game ends after the round in which someone fills a whole row of their
wall: then 2 more for every full row across, 7 for every full column and
10 for every kind laid five times. The higher score wins.

Everything is drawn from the game's seed, and the whole game is kept, so
a game half played goes on after a restart.

Kept in store.games.mosaic = { game = (the game: see Mosaic.new), played
(games started), wins, best (your highest score) }.
]]

local Mosaic = {
    KINDS = 5,
    EACH = 20,
    TRAYS = 5,
    TRAY = 4,
    FLOOR = { 1, 1, 2, 2, 2, 3, 3 }, -- (what each place on the floor costs)
    MARKER = 0,                      -- (the "first" marker, on a floor)
    HIGH = 70,                       -- (a score for the Master tiler achievement)
    YOU = 1, COMPUTER = 2,
}

local function Board() return require("gzreader_gameboard") end

--- The wall's column for a kind in a row (both 1..5).
function Mosaic.column(kind, row) return ((kind - 1 + row - 1) % 5) + 1 end

--- The kind whose place is (row, col).
function Mosaic.kindAt(row, col) return ((col - row) % 5) + 1 end

local function walled(pl, row, col) return pl.wall:sub((row - 1) * 5 + col, (row - 1) * 5 + col) == "1" end
Mosaic.walled = walled

local function nextRandom(g, n)
    g.rnd = (g.rnd * 16807) % 2147483647
    return (g.rnd % n) + 1
end

local function sum(t) local c = 0 for i = 1, #t do c = c + t[i] end return c end

--- One tile out of the bag (the box's tiles go back in when it's empty). nil: none left anywhere.
local function draw(g)
    if sum(g.bag) == 0 then
        g.bag, g.box = g.box, { 0, 0, 0, 0, 0 }
        if sum(g.bag) == 0 then return nil end
    end
    local at = nextRandom(g, sum(g.bag))
    for k = 1, Mosaic.KINDS do
        at = at - g.bag[k]
        if at <= 0 then g.bag[k] = g.bag[k] - 1; return k end
    end
end

--- Fill the trays for a round; the marker goes back to the middle.
function Mosaic.fill(g)
    g.trays = {}
    for t = 1, Mosaic.TRAYS do
        g.trays[t] = {}
        for _i = 1, Mosaic.TRAY do
            local k = draw(g)
            if k then g.trays[t][#g.trays[t] + 1] = k end
        end
    end
    g.middle = { 0, 0, 0, 0, 0 }
    g.marker = true
end

local function newPlayer()
    local rows = {}
    for r = 1, 5 do rows[r] = { kind = 0, count = 0 } end
    return { rows = rows, wall = string.rep("0", 25), floor = {}, score = 0 }
end

--- A new game: { seed, rnd, bag, box, trays = { { kinds } × 5 }, middle =
--- { count of each kind }, marker (still in the middle), players = { you,
--- the computer }: { rows = { { kind, count } × 5 }, wall ("0"/"1" × 25),
--- floor = { kinds, 0 the marker }, score }, turn (1 you, 2 the computer),
--- round, over, summary (the last round's scoring), log (what just happened) }.
function Mosaic.new(seed, first)
    local g = { seed = tostring(seed), rnd = 7, bag = {}, box = { 0, 0, 0, 0, 0 }, players = { newPlayer(), newPlayer() },
        turn = first == Mosaic.COMPUTER and Mosaic.COMPUTER or Mosaic.YOU, round = 1, log = {} }
    for i = 1, #g.seed do g.rnd = (g.rnd * 31 + g.seed:byte(i)) % 2147483647 end
    if g.rnd == 0 then g.rnd = 1 end
    for _i = 1, 5 do nextRandom(g, 2) end
    for k = 1, Mosaic.KINDS do g.bag[k] = Mosaic.EACH end
    Mosaic.fill(g)
    return g
end

--- How many of `kind` a source holds (`from` = a tray 1..5, or 0 the middle).
function Mosaic.count(g, from, kind)
    if from == 0 then return g.middle[kind] or 0 end
    local c = 0
    for _i, k in ipairs(g.trays[from] or {}) do if k == kind then c = c + 1 end end
    return c
end

--- May `kind` go on a player's row (1..5)? The floor (0) always takes it.
function Mosaic.fits(pl, kind, row)
    if row == 0 then return true end
    local r = pl.rows[row]
    if not r or r.count >= row then return false end
    if r.count > 0 and r.kind ~= kind then return false end
    return not walled(pl, row, Mosaic.column(kind, row))
end

--- Every move the player to play has: { { from, kind, row, count } }.
function Mosaic.moves(g)
    local out = {}
    if g.over then return out end
    local pl = g.players[g.turn]
    for from = 0, Mosaic.TRAYS do
        for kind = 1, Mosaic.KINDS do
            local c = Mosaic.count(g, from, kind)
            if c > 0 then
                for row = 0, 5 do
                    if Mosaic.fits(pl, kind, row) then out[#out + 1] = { from = from, kind = kind, row = row, count = c } end
                end
            end
        end
    end
    return out
end

--- Is anything left to take this round?
function Mosaic.empty(g)
    if sum(g.middle) > 0 then return false end
    for _i, t in ipairs(g.trays) do if #t > 0 then return false end end
    return true
end

local function toFloor(g, pl, kind)
    if #pl.floor < #Mosaic.FLOOR then
        pl.floor[#pl.floor + 1] = kind
    elseif kind ~= Mosaic.MARKER then
        g.box[kind] = g.box[kind] + 1
    end
end

--- What a tile laid at (row, col) scores on a wall that already has it.
function Mosaic.points(pl, row, col)
    local function run(dr, dc)
        local c, r, k = 0, row + dr, col + dc
        while r >= 1 and r <= 5 and k >= 1 and k <= 5 and walled(pl, r, k) do c = c + 1; r = r + dr; k = k + dc end
        return c
    end
    local across = run(0, -1) + run(0, 1)
    local down = run(-1, 0) + run(1, 0)
    if across == 0 and down == 0 then return 1 end
    return (across > 0 and across + 1 or 0) + (down > 0 and down + 1 or 0)
end

--- What a floor costs.
function Mosaic.floorCost(count)
    local c = 0
    for i = 1, math.min(count, #Mosaic.FLOOR) do c = c + Mosaic.FLOOR[i] end
    return c
end

--- The wall's full rows, columns and kinds: rows, cols, kinds.
function Mosaic.complete(pl)
    local rows, cols, kinds = 0, 0, 0
    for i = 1, 5 do
        local row, col, kind = true, true, true
        for j = 1, 5 do
            if not walled(pl, i, j) then row = false end
            if not walled(pl, j, i) then col = false end
            if not walled(pl, j, Mosaic.column(i, j)) then kind = false end
        end
        rows, cols, kinds = rows + (row and 1 or 0), cols + (col and 1 or 0), kinds + (kind and 1 or 0)
    end
    return rows, cols, kinds
end

--- The round's end: full rows to the wall, the floor paid, the game ended
--- or the trays filled again. g.summary = { { gained, floor } × 2, bonus = { … } }.
function Mosaic.endRound(g)
    local summary = {}
    local ended = false
    local starts = g.turn
    for p, pl in ipairs(g.players) do
        local gained = 0
        for row = 1, 5 do
            local r = pl.rows[row]
            if r.count == row then
                local col = Mosaic.column(r.kind, row)
                local at = (row - 1) * 5 + col
                pl.wall = pl.wall:sub(1, at - 1) .. "1" .. pl.wall:sub(at + 1)
                gained = gained + Mosaic.points(pl, row, col)
                g.box[r.kind] = g.box[r.kind] + row - 1
                r.kind, r.count = 0, 0
            end
        end
        local cost = Mosaic.floorCost(#pl.floor)
        for _i, k in ipairs(pl.floor) do
            if k == Mosaic.MARKER then starts = p else g.box[k] = g.box[k] + 1 end
        end
        pl.floor = {}
        pl.score = math.max(0, pl.score + gained - cost)
        summary[p] = { gained = gained, floor = cost }
        if Mosaic.complete(pl) > 0 then ended = true end
    end
    g.summary = summary
    g.summary.round = g.round
    if ended then
        g.over = true
        summary.bonus = {}
        for p, pl in ipairs(g.players) do
            local rows, cols, kinds = Mosaic.complete(pl)
            summary.bonus[p] = rows * 2 + cols * 7 + kinds * 10
            pl.score = pl.score + summary.bonus[p]
        end
        local a, b = g.players[1], g.players[2]
        if a.score ~= b.score then g.winner = a.score > b.score and 1 or 2
        else
            local ra, rb = Mosaic.complete(a), Mosaic.complete(b)
            g.winner = ra > rb and 1 or (rb > ra and 2 or 0)
        end
        return
    end
    g.round = g.round + 1
    g.turn = starts
    Mosaic.fill(g)
    -- (a bag and box both empty: nothing to play for; can't happen in a game of two, kept for safety)
    if Mosaic.empty(g) then g.over = true; g.winner = g.players[1].score > g.players[2].score and 1 or (g.players[2].score > g.players[1].score and 2 or 0) end
end

--- The player to play takes every `kind` from `from` (a tray, or 0 the
--- middle) for `row` (1..5, or 0 the floor). Returns the move as it went
--- ({ player, from, kind, row, count, floor (how many fell), marker }), or
--- nil and why ("over", "none there", "doesn't fit").
function Mosaic.take(g, from, kind, row)
    if g.over then return nil, "over" end
    local c = Mosaic.count(g, from, kind)
    if c == 0 then return nil, "none there" end
    local pl = g.players[g.turn]
    if not Mosaic.fits(pl, kind, row) then return nil, "doesn't fit" end
    local move = { player = g.turn, from = from, kind = kind, row = row, count = c, floor = 0 }
    if from == 0 then
        g.middle[kind] = 0
        if g.marker then
            g.marker = false
            move.marker = true
            toFloor(g, pl, Mosaic.MARKER)
        end
    else
        for _i, k in ipairs(g.trays[from]) do
            if k ~= kind then g.middle[k] = g.middle[k] + 1 end
        end
        g.trays[from] = {}
    end
    local room = 0
    if row > 0 then
        local r = pl.rows[row]
        room = math.min(c, row - r.count)
        r.kind, r.count = kind, r.count + room
    end
    for _i = 1, c - room do toFloor(g, pl, kind) end
    move.floor = c - room
    g.turn = g.turn == 1 and 2 or 1
    g.summary = nil
    if Mosaic.empty(g) then Mosaic.endRound(g) end
    return move
end

---------------------------------------------------------------- the computer

--- How good a move looks to the player to play (higher: better).
function Mosaic.value(g, m)
    local pl = g.players[g.turn]
    local v = 0
    local floor_before = #pl.floor
    local fell = m.count
    if m.row > 0 then
        local r = pl.rows[m.row]
        local room = math.min(m.count, m.row - r.count)
        fell = m.count - room
        local col = Mosaic.column(m.kind, m.row)
        if r.count + room == m.row then
            -- a full row: what its tile scores, and what it builds toward
            v = v + Mosaic.points(pl, m.row, col) + 1.5
            local in_col, of_kind = 0, 0
            for i = 1, 5 do
                if walled(pl, i, col) then in_col = in_col + 1 end
                if walled(pl, i, Mosaic.column(m.kind, i)) then of_kind = of_kind + 1 end
            end
            v = v + in_col * 0.5 + of_kind * 0.4
        else
            -- part of a row: worth more the nearer it is to full, less when the table can't finish it
            local need = m.row - r.count - room
            local left = -m.count
            for from = 0, Mosaic.TRAYS do left = left + Mosaic.count(g, from, m.kind) end
            v = v + (r.count + room) / m.row * 1.6 - need * 0.25
            if left < need then v = v - 0.6 end
        end
    end
    local marker = (m.from == 0 and g.marker) and 1 or 0
    v = v - (Mosaic.floorCost(floor_before + fell + marker) - Mosaic.floorCost(floor_before))
    if marker == 1 then v = v + 0.6 end -- (beginning the next round is worth something)
    if m.row == 0 then v = v - 0.3 end
    return v
end

--- The computer's choice among the moves of the player to play (nil: none).
function Mosaic.choose(g)
    local best, best_v
    for _i, m in ipairs(Mosaic.moves(g)) do
        local v = Mosaic.value(g, m)
        if not best or v > best_v + 1e-9 then best, best_v = m, v end
    end
    return best
end

---------------------------------------------------------------- the game kept

--- The game being played (a new one when there's none): the kept table, its game.
function Mosaic.state(plugin, now)
    local games = Board().store(plugin)
    local m = games.mosaic
    local ok = type(m) == "table" and type(m.game) == "table" and type(m.game.players) == "table" and #m.game.players == 2
        and type(m.game.trays) == "table" and type(m.game.middle) == "table" and type(m.game.bag) == "table"
    if not ok then
        m = { played = type(m) == "table" and tonumber(m.played) or 0, wins = type(m) == "table" and tonumber(m.wins) or 0,
            best = type(m) == "table" and tonumber(m.best) or nil }
        games.mosaic = m
        Mosaic.deal(plugin, now)
    end
    return games.mosaic, games.mosaic.game
end

--- A new game. You begin the first; after that whoever lost the last begins.
function Mosaic.deal(plugin, now)
    now = now or os.time()
    local games = Board().store(plugin)
    local m = type(games.mosaic) == "table" and games.mosaic or {}
    games.mosaic = m
    local first = Mosaic.YOU
    if type(m.game) == "table" and m.game.over and m.game.winner == Mosaic.YOU then first = Mosaic.COMPUTER end
    m.played = (tonumber(m.played) or 0) + 1
    m.game = Mosaic.new(os.date("%Y-%m-%d", now) .. ":" .. m.played, first)
    m.recorded = nil
    local opening = Mosaic.computer(m.game)
    plugin:save()
    return m, m.game, opening
end

--- The computer plays while it's its turn. Returns its moves.
function Mosaic.computer(g)
    local moves = {}
    local guard = 0
    while not g.over and g.turn == Mosaic.COMPUTER and guard < 40 do
        guard = guard + 1
        local m = Mosaic.choose(g)
        if not m then break end
        local done = Mosaic.take(g, m.from, m.kind, m.row)
        if not done then break end
        moves[#moves + 1] = done
    end
    return moves
end

--- Your move, then the computer's. Returns { yours, events = { { move = (one
--- of the computer's) } | { summary = (a round's scoring) }, … in the order
--- they happened }, scored (a round ended), unlocked (achievements, when
--- the game ended and you won) }, or nil and why.
function Mosaic.play(plugin, from, kind, row, now)
    local m, g = Mosaic.state(plugin, now)
    if g.over then return nil, "over" end
    if g.turn ~= Mosaic.YOU then return nil, "not your turn" end
    local out = { events = {} }
    local why
    out.yours, why = Mosaic.take(g, from, kind, row)
    if not out.yours then return nil, why end
    if g.summary then out.events[#out.events + 1] = { summary = g.summary }; out.scored = true end
    while not g.over and g.turn == Mosaic.COMPUTER do
        local c = Mosaic.choose(g)
        if not c then break end
        local done = Mosaic.take(g, c.from, c.kind, c.row)
        if not done then break end
        out.events[#out.events + 1] = { move = done }
        if g.summary then out.events[#out.events + 1] = { summary = g.summary }; out.scored = true end
    end
    if g.over and not m.recorded then
        m.recorded = true
        local mine, theirs = g.players[1].score, g.players[2].score
        if not m.best or mine > m.best then m.best = mine end
        if g.winner == Mosaic.YOU then
            m.wins = (tonumber(m.wins) or 0) + 1
            local stats = Board().store(plugin).stats
            if mine >= Mosaic.HIGH then stats.mosaic_high = (stats.mosaic_high or 0) + 1 end
            out.unlocked = Board().record(plugin, { kind = "mosaic", set = { title = Mosaic.result(mine, theirs) } }, now)
        end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

--- "52 to 41" (the history's line for a game won).
function Mosaic.result(mine, theirs)
    local _ = require("gettext")
    local T = require("ffi/util").template
    return T(_("%1 to %2"), mine, theirs)
end

return Mosaic
