--[[--
Mancala on the game board: the two-row sowing game (the rules known as
Kalah), for you and the computer.

Six pits a side and a store each, four stones in every pit to begin. The
board is one list of fourteen: 1-6 your pits from your left to your right,
7 your store, 8-13 the computer's pits (on round the board: 8 faces your
6, 13 faces your 1), 14 its store. Pit i faces pit 14 - i.

A turn: pick up every stone in one of your pits and sow them one by one
into the pits after it, round the board, into your own store on the way
but never the other's. If the last stone lands in your store, you go
again. If it lands in an empty pit of yours and the pit facing it has
stones, you capture those and your last stone into your store. When one
side's pits are all empty the game ends: the stones still in the other
side's pits go to that side's store. More stones in the store wins.

Kept in store.games.mancala = { game = { pits = { 14 counts }, turn (1
you, 2 the computer), over, winner (0: a draw), moves (played so far),
mine (yours among them) },
played, wins, best (the most stones you've ended a game with) }.
]]

local Mancala = {
    STONES = 4,
    YOU = 1, COMPUTER = 2,
    DEPTH = 5,  -- (moves the computer looks ahead)
    BIG = 30,   -- (stones in your store for the Full store achievement)
}

local function Board() return require("gzreader_gameboard") end

local STORE = { 7, 14 }
Mancala.STORE = STORE

--- A side's pits: first, last.
function Mancala.side(player)
    if player == 1 then return 1, 6 end
    return 8, 13
end

function Mancala.new(first)
    local pits = {}
    for i = 1, 14 do pits[i] = (i == 7 or i == 14) and 0 or Mancala.STONES end
    return { pits = pits, turn = first == Mancala.COMPUTER and Mancala.COMPUTER or Mancala.YOU, moves = 0 }
end

--- The pits the player to play may sow from.
function Mancala.moves(g)
    local out = {}
    if g.over then return out end
    local a, b = Mancala.side(g.turn)
    for i = a, b do if g.pits[i] > 0 then out[#out + 1] = i end end
    return out
end

local function sideEmpty(pits, player)
    local a, b = Mancala.side(player)
    for i = a, b do if pits[i] > 0 then return false end end
    return true
end

--- Sow from `pit` on a bare board (pits, whose turn). Returns whose turn is
--- next, what happened ({ pit, count, again, captured, swept }), and whether
--- the game is over. Changes `pits`.
local function sow(pits, turn, pit)
    local count = pits[pit]
    local what = { player = turn, pit = pit, count = count }
    pits[pit] = 0
    local other_store = STORE[turn == 1 and 2 or 1]
    local at = pit
    for _i = 1, count do
        at = at % 14 + 1
        if at == other_store then at = at % 14 + 1 end
        pits[at] = pits[at] + 1
    end
    local a, b = Mancala.side(turn)
    local next_turn = turn == 1 and 2 or 1
    if at == STORE[turn] then
        what.again = true
        next_turn = turn
    elseif at >= a and at <= b and pits[at] == 1 and pits[14 - at] > 0 then
        what.captured = pits[14 - at] + 1
        pits[STORE[turn]] = pits[STORE[turn]] + what.captured
        pits[at], pits[14 - at] = 0, 0
    end
    local over = false
    if sideEmpty(pits, 1) or sideEmpty(pits, 2) then
        over = true
        for p = 1, 2 do
            local s, e = Mancala.side(p)
            local left = 0
            for i = s, e do left = left + pits[i]; pits[i] = 0 end
            pits[STORE[p]] = pits[STORE[p]] + left
            if left > 0 then what.swept = { player = p, count = left } end
        end
    end
    return next_turn, what, over
end

--- The player to play sows from `pit`. Returns what happened, or nil and
--- why ("over", "not yours", "empty").
function Mancala.sow(g, pit)
    if g.over then return nil, "over" end
    local a, b = Mancala.side(g.turn)
    if type(pit) ~= "number" or pit < a or pit > b then return nil, "not yours" end
    if g.pits[pit] == 0 then return nil, "empty" end
    local next_turn, what, over = sow(g.pits, g.turn, pit)
    g.turn = next_turn
    g.moves = (g.moves or 0) + 1
    if over then
        g.over = true
        local mine, its = g.pits[7], g.pits[14]
        g.winner = mine > its and 1 or (its > mine and 2 or 0)
    end
    return what
end

---------------------------------------------------------------- the computer

--- How good the board is for `player`, looking `depth` moves on.
local function search(pits, turn, player, depth, alpha, beta)
    local over = sideEmpty(pits, 1) or sideEmpty(pits, 2)
    if depth == 0 or over then
        local mine, theirs = pits[STORE[player]], pits[STORE[player == 1 and 2 or 1]]
        if over then
            -- (what's left on a side is its owner's)
            for p = 1, 2 do
                local s, e = Mancala.side(p)
                for i = s, e do
                    if p == player then mine = mine + pits[i] else theirs = theirs + pits[i] end
                end
            end
            return (mine - theirs) * 10
        end
        return mine - theirs
    end
    local a, b = Mancala.side(turn)
    local best = turn == player and -math.huge or math.huge
    for i = a, b do
        if pits[i] > 0 then
            local copy = {}
            for k = 1, 14 do copy[k] = pits[k] end
            local next_turn = sow(copy, turn, i)
            -- (a turn that goes again doesn't use up the looking ahead)
            local v = search(copy, next_turn, player, next_turn == turn and depth or depth - 1, alpha, beta)
            if turn == player then
                if v > best then best = v end
                if best > alpha then alpha = best end
            else
                if v < best then best = v end
                if best < beta then beta = best end
            end
            if beta <= alpha then break end
        end
    end
    return best
end

--- The computer's choice for the player to play (nil: nothing to sow).
function Mancala.choose(g, depth)
    local best, best_v
    local a, b = Mancala.side(g.turn)
    for i = b, a, -1 do
        if g.pits[i] > 0 then
            local copy = {}
            for k = 1, 14 do copy[k] = g.pits[k] end
            local next_turn = sow(copy, g.turn, i)
            local d = depth or Mancala.DEPTH
            local v = search(copy, next_turn, g.turn, next_turn == g.turn and d or d - 1, -math.huge, math.huge)
            if not best or v > best_v then best, best_v = i, v end
        end
    end
    return best
end

---------------------------------------------------------------- the game kept

local function valid(g)
    if type(g) ~= "table" or type(g.pits) ~= "table" or #g.pits ~= 14 then return false end
    local total = 0
    for i = 1, 14 do
        if type(g.pits[i]) ~= "number" or g.pits[i] < 0 then return false end
        total = total + g.pits[i]
    end
    return total == Mancala.STONES * 12 and (g.turn == 1 or g.turn == 2)
end

--- The game being played (a new one when there's none): the kept table, its game.
function Mancala.state(plugin)
    local games = Board().store(plugin)
    local m = games.mancala
    if not (type(m) == "table" and valid(m.game)) then
        m = { played = type(m) == "table" and tonumber(m.played) or 0, wins = type(m) == "table" and tonumber(m.wins) or 0,
            best = type(m) == "table" and tonumber(m.best) or nil }
        games.mancala = m
        Mancala.deal(plugin)
    end
    return games.mancala, games.mancala.game
end

--- The computer sows while it's its turn. Returns what it did, move by move.
function Mancala.computer(g)
    local out = {}
    local guard = 0
    while not g.over and g.turn == Mancala.COMPUTER and guard < 30 do
        guard = guard + 1
        local pit = Mancala.choose(g)
        if not pit then break end
        local what = Mancala.sow(g, pit)
        if not what then break end
        out[#out + 1] = what
    end
    return out
end

--- A new game. You begin the first; after that whoever lost the last begins.
--- Returns the kept table, the game, and the computer's opening moves.
function Mancala.deal(plugin)
    local games = Board().store(plugin)
    local m = type(games.mancala) == "table" and games.mancala or {}
    games.mancala = m
    local first = Mancala.YOU
    if type(m.game) == "table" and m.game.over and m.game.winner == Mancala.YOU then first = Mancala.COMPUTER end
    m.played = (tonumber(m.played) or 0) + 1
    m.game = Mancala.new(first)
    m.recorded = nil
    local opening = Mancala.computer(m.game)
    plugin:save()
    return m, m.game, opening
end

--- Your move, then the computer's. Returns { yours, theirs = { … },
--- unlocked (achievements, when you've won) }, or nil and why.
function Mancala.play(plugin, pit, now)
    local m, g = Mancala.state(plugin)
    if g.over then return nil, "over" end
    if g.turn ~= Mancala.YOU then return nil, "not your turn" end
    local out = {}
    local why
    out.yours, why = Mancala.sow(g, pit)
    if not out.yours then return nil, why end
    g.mine = (tonumber(g.mine) or 0) + 1
    out.theirs = Mancala.computer(g)
    if g.over and not m.recorded then
        m.recorded = true
        local mine, its = g.pits[7], g.pits[14]
        if not m.best or mine > m.best then m.best = mine end
        if g.winner == Mancala.YOU then
            m.wins = (tonumber(m.wins) or 0) + 1
            local stats = Board().store(plugin).stats
            if mine >= Mancala.BIG then stats.mancala_big = (stats.mancala_big or 0) + 1 end
            out.unlocked = Board().record(plugin, { kind = "mancala", set = { title = Mancala.result(mine, its) } }, now)
        end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

--- "28 to 20" (the history's line for a game won).
function Mancala.result(mine, its)
    local _ = require("gettext")
    local T = require("ffi/util").template
    return T(_("%1 to %2"), mine, its)
end

--- Have you sown in this game yet?
function Mancala.begun(g)
    return (tonumber(g.mine) or 0) > 0
end

return Mancala
