--[[--
Battleship for the game board (gzreader_gameboard.lua): the rules, the
computer's play, and the game kept. Drawn by gzreader_battleshipscreen.lua;
with someone on the device hub: gzreader_battleshiproom.lua.

The sea is ten squares by ten, numbered 1 to 100 along the rows (square =
(row - 1) * 10 + column; "D4" is column D, row 4). A fleet is five ships:
a Carrier (5 squares), a Battleship (4), a Cruiser (3), a Submarine (3)
and a Destroyer (2), each in a straight line, none over another (they may
touch). The two sides fire one shot a turn, in turns; a shot is a hit or a
miss, and a ship whose every square is hit is sunk (and named). Whoever
sinks the other's whole fleet first wins.

A fleet is { { id, cells = { … } }, … }. A "sea" is what one side knows of
the other's water: { s = a hundred characters, one a square ("." not fired
at, "o" a miss, "1" to "5" a hit, on that ship), count (shots fired), down
(ships sunk) }. (A string, and lists: what's kept is also sent as JSON, to
the person's other devices, and JSON has no table with gaps.)

Kept: store.games.battleship = { played, wins, best (fewest shots to win),
game = { mine (your fleet), theirs (the computer's), out (your shots at its
sea), back (its shots at yours), over, winner, seed } }. You fire, then the
computer does: it's always your turn when the board waits.
]]

local B = {
    N = 10,
    YOU = 1,
    COMPUTER = 2,
    SHIPS = {
        { id = 1, size = 5 },
        { id = 2, size = 4 },
        { id = 3, size = 3 },
        { id = 4, size = 3 },
        { id = 5, size = 2 },
    },
    TOTAL = 17, -- (squares in a fleet)
}

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

--- A ship's name.
function B.shipName(id)
    local _ = require("gettext")
    if id == 1 then return _("Carrier") end
    if id == 2 then return _("Battleship") end
    if id == 3 then return _("Cruiser") end
    if id == 4 then return _("Submarine") end
    if id == 5 then return _("Destroyer") end
    return _("ship")
end

function B.sizeOf(id)
    local s = B.SHIPS[tonumber(id) or 0]
    return s and s.size or nil
end

--- A square's name: "D4" (column letter, row number); nil when it isn't one.
function B.name(cell)
    if type(cell) ~= "number" or cell < 1 or cell > 100 or cell % 1 ~= 0 then return nil end
    local col, row = (cell - 1) % 10 + 1, math.floor((cell - 1) / 10) + 1
    return string.char(64 + col) .. row
end

function B.rowCol(cell) return math.floor((cell - 1) / 10) + 1, (cell - 1) % 10 + 1 end

--- The squares of a ship `size` long from (row, col), across or down; nil when it leaves the sea.
function B.span(row, col, size, down)
    local cells = {}
    for k = 0, size - 1 do
        local r, c = row + (down and k or 0), col + (down and 0 or k)
        if r < 1 or r > 10 or c < 1 or c > 10 then return nil end
        cells[#cells + 1] = (r - 1) * 10 + c
    end
    return cells
end

--- A fleet placed by chance (`R`: gzreader_puzzles.lua's rng).
function B.random(R)
    local taken, fleet = {}, {}
    for _i, ship in ipairs(B.SHIPS) do
        local cells
        local guard = 0
        repeat
            guard = guard + 1
            local down = R.pick(2) == 1
            local row = R.pick(down and (11 - ship.size) or 10)
            local col = R.pick(down and 10 or (11 - ship.size))
            cells = B.span(row, col, ship.size, down)
            for _j, c in ipairs(cells or {}) do if taken[c] then cells = nil; break end end
        until cells or guard > 500
        if not cells then return B.random(R) end -- (never, in practice: five ships in a hundred squares)
        for _j, c in ipairs(cells) do taken[c] = true end
        fleet[#fleet + 1] = { id = ship.id, cells = cells }
    end
    return fleet
end

--- Is it a whole fleet: each ship once, its right length, in a line, in the sea, none over another?
function B.valid(fleet)
    if type(fleet) ~= "table" or #fleet ~= #B.SHIPS then return false end
    local seen, taken = {}, {}
    for _i, ship in ipairs(fleet) do
        if type(ship) ~= "table" or type(ship.cells) ~= "table" then return false end
        local size = B.sizeOf(ship.id)
        if not size or seen[ship.id] or #ship.cells ~= size then return false end
        seen[ship.id] = true
        local cells = {}
        for k, c in ipairs(ship.cells) do
            if not B.name(c) or taken[c] then return false end
            taken[c] = true
            cells[k] = c
        end
        table.sort(cells)
        local step = cells[2] - cells[1]
        if step ~= 1 and step ~= 10 then return false end
        for k = 2, #cells do
            if cells[k] - cells[k - 1] ~= step then return false end
            -- (across: all in one row)
            if step == 1 and math.floor((cells[k] - 1) / 10) ~= math.floor((cells[1] - 1) / 10) then return false end
        end
    end
    return true
end

--- { [square] = ship id } of a fleet.
function B.lookup(fleet)
    local at = {}
    for _i, ship in ipairs(fleet or {}) do
        for _j, c in ipairs(ship.cells) do at[c] = ship.id end
    end
    return at
end

--- A fleet as the hub keeps it for its player (gzhub/games.py's `keep`): { ["34"] = ship id }.
function B.keep(fleet)
    local out = {}
    for c, id in pairs(B.lookup(fleet)) do out[tostring(c)] = id end
    return out
end

--- …and back: a fleet from what the hub kept (nil when it isn't one).
function B.fromKeep(kept)
    if type(kept) ~= "table" then return nil end
    local by = {}
    for key, id in pairs(kept) do
        local c = tonumber(key)
        id = tonumber(id)
        if not c or not id or not B.sizeOf(id) then return nil end
        by[id] = by[id] or {}
        by[id][#by[id] + 1] = c
    end
    local fleet = {}
    for _i, ship in ipairs(B.SHIPS) do
        if not by[ship.id] then return nil end
        table.sort(by[ship.id])
        fleet[#fleet + 1] = { id = ship.id, cells = by[ship.id] }
    end
    return B.valid(fleet) and fleet or nil
end

function B.sea()
    return { s = string.rep(".", 100), count = 0, down = 0 }
end

--- What a sea shows at a square: "hit", "miss" or nil (not fired at); and a hit's ship.
function B.shot(sea, cell)
    local ch = sea.s:sub(cell, cell)
    if ch == "o" then return "miss" end
    if ch ~= "." and ch ~= "" then return "hit", tonumber(ch) end
    return nil
end

--- How many of ship `id`'s squares a sea has hit; and whether that's all of them.
function B.hits(sea, id)
    local n = select(2, sea.s:gsub(tostring(id), ""))
    return n, n >= (B.sizeOf(id) or 99)
end

function B.isSunk(sea, id) return select(2, B.hits(sea, id)) end

--- A shot at `cell` that found ship `id` (nil: water), marked on the sea. Returns
--- { cell, hit, ship (once it's sunk: which), sunk, won }, or nil and why ("off", "again").
function B.mark(sea, cell, id)
    if not B.name(cell) then return nil, "off" end
    if B.shot(sea, cell) then return nil, "again" end
    id = tonumber(id)
    local hit = id ~= nil and B.sizeOf(id) ~= nil and not B.isSunk(sea, id)
    sea.count = sea.count + 1
    sea.s = sea.s:sub(1, cell - 1) .. (hit and tostring(id) or "o") .. sea.s:sub(cell + 1)
    if not hit then return { cell = cell, hit = false } end
    local out = { cell = cell, hit = true }
    if B.isSunk(sea, id) then
        sea.down = sea.down + 1
        out.sunk, out.ship = true, id
        out.won = sea.down >= #B.SHIPS
    end
    return out
end

--- How many squares of the other's fleet a sea has hit.
function B.hitCount(sea)
    return select(2, sea.s:gsub("%d", ""))
end

---------------------------------------------------------------- the computer

--- The computer's next shot at a sea: beside a hit on a ship still afloat (along the line of two
--- hits first), else a square of the chequer nobody's fired at (every ship covers one).
function B.choose(sea, R)
    local function free(c) return c and B.name(c) and not B.shot(sea, c) end
    local function afloat(c)
        local what, id = B.shot(sea, c)
        return what == "hit" and not B.isSunk(sea, id)
    end
    local function beside(c, dr, dc)
        local r, col = B.rowCol(c)
        r, col = r + dr, col + dc
        if r < 1 or r > 10 or col < 1 or col > 10 then return nil end
        return (r - 1) * 10 + col
    end
    local open = {}
    for c = 1, 100 do
        if afloat(c) then open[#open + 1] = c end
    end
    if #open > 0 then
        local lined, any = {}, {}
        for _i, c in ipairs(open) do
            for _j, d in ipairs({ { 0, 1 }, { 1, 0 } }) do
                local a, b = beside(c, -d[1], -d[2]), beside(c, d[1], d[2])
                local a_hit = a and afloat(a)
                local b_hit = b and afloat(b)
                if a_hit and free(b) then lined[#lined + 1] = b end
                if b_hit and free(a) then lined[#lined + 1] = a end
                if free(a) then any[#any + 1] = a end
                if free(b) then any[#any + 1] = b end
            end
        end
        local from = #lined > 0 and lined or any
        if #from > 0 then return from[R.pick(#from)] end
    end
    local even, rest = {}, {}
    for c = 1, 100 do
        if not B.shot(sea, c) then
            local r, col = B.rowCol(c)
            if (r + col) % 2 == 0 then even[#even + 1] = c else rest[#rest + 1] = c end
        end
    end
    local from = #even > 0 and even or rest
    if #from == 0 then return nil end
    return from[R.pick(#from)]
end

---------------------------------------------------------------- the game kept

local function validGame(g)
    return type(g) == "table" and B.valid(g.mine) and B.valid(g.theirs) and type(g.out) == "table" and type(g.back) == "table"
        and type(g.out.s) == "string" and #g.out.s == 100 and type(g.back.s) == "string" and #g.back.s == 100
end

--- The game being played (a new one when there's none): the kept table, its game.
function B.state(plugin)
    local games = Board().store(plugin)
    local m = games.battleship
    if not (type(m) == "table" and validGame(m.game)) then
        m = { played = type(m) == "table" and tonumber(m.played) or 0, wins = type(m) == "table" and tonumber(m.wins) or 0,
            best = type(m) == "table" and tonumber(m.best) or nil }
        games.battleship = m
        B.deal(plugin)
    end
    return games.battleship, games.battleship.game
end

--- A new game: both fleets placed by chance; you fire first.
function B.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.battleship) == "table" and games.battleship or {}
    games.battleship = m
    m.played = (tonumber(m.played) or 0) + 1
    local seed = tostring(now or os.time()) .. ":" .. m.played
    local R = Pz().rng("battleship:" .. seed)
    m.game = { mine = B.random(R), theirs = B.random(R), out = B.sea(), back = B.sea(), seed = seed }
    m.recorded = nil
    plugin:save()
    return m, m.game
end

--- Your fleet somewhere else, before the first shot. Returns true when it moved.
function B.shuffle(plugin, now)
    local m, g = B.state(plugin)
    if B.begun(g) or g.over then return false end
    m.shuffles = (tonumber(m.shuffles) or 0) + 1
    g.mine = B.random(Pz().rng("battleship fleet:" .. tostring(now or os.time()) .. ":" .. m.shuffles))
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return true
end

--- Have you fired in this game yet?
function B.begun(g)
    return (g.out.count or 0) > 0
end

--- "in 41 shots" (the history's line for a game won).
function B.result(shots)
    local _ = require("gettext")
    local T = require("ffi/util").template
    return T(_("in %1 shots"), shots)
end

--- Your shot, then the computer's. Returns { yours, theirs (nil when your shot won),
--- unlocked (achievements, when you've won) }, or nil and why ("over", "off", "again").
function B.play(plugin, cell, now)
    local m, g = B.state(plugin)
    if g.over then return nil, "over" end
    local out = {}
    local why
    out.yours, why = B.mark(g.out, cell, B.lookup(g.theirs)[cell])
    if not out.yours then return nil, why end
    if out.yours.won then
        g.over, g.winner = true, B.YOU
    else
        local R = Pz().rng("battleship shot:" .. tostring(g.seed) .. ":" .. g.back.count)
        local at = B.choose(g.back, R)
        out.theirs = at and B.mark(g.back, at, B.lookup(g.mine)[at]) or nil
        if out.theirs and out.theirs.won then g.over, g.winner = true, B.COMPUTER end
    end
    if g.over and not m.recorded then
        m.recorded = true
        if g.winner == B.YOU then
            m.wins = (tonumber(m.wins) or 0) + 1
            if not m.best or g.out.count < m.best then m.best = g.out.count end
            local stats = Board().store(plugin).stats
            if g.back.down == 0 then stats.battleship_clean = (stats.battleship_clean or 0) + 1 end
            out.unlocked = Board().record(plugin, { kind = "battleship", set = { title = B.result(g.out.count) } }, now)
        end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return B
