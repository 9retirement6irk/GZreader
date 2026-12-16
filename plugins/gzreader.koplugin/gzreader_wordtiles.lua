--[[--
Word Tiles on the game board: a crossword game with letter tiles, for you
and the computer (or people on the hub: gzreader_wordtilesroom.lua).

A board of 15 × 15 squares, a bag of 100 tiles (98 letters, each with its
points, and 2 blank tiles worth nothing that can be any letter), and a rack
of 7 for each player. A turn: lay tiles from your rack in one row or one
column, joined to the tiles on the board (the first word covers the star in
the middle), so that every line of two or more tiles they make is a word.
Score the words made: the letters' points, a letter square counting its
letter 2 or 3 times and a word square the whole word 2 or 3 times (only
when a tile is laid on it). Using all seven tiles adds 40. Then draw back
up to seven. Instead of laying tiles you may swap some (while the bag has
seven) or pass.

The game ends when the bag is empty and someone lays their last tile (the
others' tiles left are taken off their scores and added to theirs), or
when every player has scored nothing twice running (each loses what they
hold). The highest score wins.

The board, the bonus squares and the tiles' points are GZreader's own.

The board is a string of 225 characters, row by row: "." empty, a capital
letter a tile, a small letter a blank tile laid as that letter. A rack is a
string of capitals and "?" (a blank).

Words are checked against data/games/words_en.txt (ENABLE, public domain:
see data/games/NOTICE.md), searched in place: the file is read once into
one string with a list of where each line starts, never into a table of
words. The computer plays only everyday words (also in SCOWL's list,
data/handwriting/hwr_words_en.txt).

Kept in store.games.wordtiles = { game = { board, bag, racks = { yours,
the computer's }, scores, turn (1 you, 2 the computer), moves, mine (your
turns played), scoreless, last = { tiles, words, score, player, kind },
over, winner (0 a draw), left = { what each held at the end } }, played,
wins, best (your best score in a game), top (your best turn) }.
]]

local WT = {
    SIZE = 15,
    RACK = 7,
    ALL = 40,       -- (all seven tiles in one turn)
    CENTRE = 113,   -- (row 8, column 8)
    YOU = 1, COMPUTER = 2,
    THINK = 4,      -- (seconds the computer may look for its best word)
    BIG = 300,      -- (a game of this many points: an achievement)
}

local function Board() return require("gzreader_gameboard") end

-- letter = { how many in the bag, points }
WT.TILES = {
    A = { 9, 1 }, B = { 2, 4 }, C = { 2, 4 }, D = { 4, 2 }, E = { 11, 1 }, F = { 2, 4 }, G = { 3, 3 },
    H = { 3, 3 }, I = { 8, 1 }, J = { 1, 9 }, K = { 1, 5 }, L = { 4, 2 }, M = { 2, 3 }, N = { 6, 1 },
    O = { 8, 1 }, P = { 2, 3 }, Q = { 1, 10 }, R = { 6, 1 }, S = { 5, 1 }, T = { 6, 1 }, U = { 4, 2 },
    V = { 2, 5 }, W = { 2, 4 }, X = { 1, 8 }, Y = { 2, 4 }, Z = { 1, 10 }, ["?"] = { 2, 0 },
}

--- A tile's points: a capital its letter's, a blank (or a small letter: a blank laid) none.
function WT.value(ch)
    local t = WT.TILES[ch]
    return t and t[2] or 0
end

--- Every tile, in letter order (the bag before it's shaken).
function WT.fullBag()
    local out = {}
    for _i, l in ipairs({ "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "?" }) do
        for _j = 1, WT.TILES[l][1] do out[#out + 1] = l end
    end
    return out
end

---------------------------------------------------------------- the board

-- (the bonus squares of one corner, rows and columns 1-8; the rest is it turned over both ways)
local CORNER = {
    TW = { { 1, 6 }, { 6, 1 } },
    DW = { { 3, 3 }, { 4, 7 }, { 7, 4 } },
    TL = { { 2, 5 }, { 5, 2 }, { 6, 6 } },
    DL = { { 1, 1 }, { 4, 4 }, { 3, 8 }, { 8, 3 }, { 7, 7 } },
}
WT.BONUS = {}
for kind, list in pairs(CORNER) do
    for _i, rc in ipairs(list) do
        for _j, r in ipairs({ rc[1], 16 - rc[1] }) do
            for _k, c in ipairs({ rc[2], 16 - rc[2] }) do WT.BONUS[(r - 1) * 15 + c] = kind end
        end
    end
end

function WT.rc(i) return math.floor((i - 1) / 15) + 1, (i - 1) % 15 + 1 end
function WT.at(r, c) return (r - 1) * 15 + c end

WT.EMPTY = string.rep(".", 225)

--- The board with `tiles` ({ { i, l, blank } }) laid on it.
function WT.lay(board, tiles)
    local cells = {}
    for i = 1, 225 do cells[i] = board:sub(i, i) end
    for _i, t in ipairs(tiles) do cells[t.i] = t.blank and t.l:lower() or t.l:upper() end
    return table.concat(cells)
end

---------------------------------------------------------------- the words

local Dict = {}

local function pluginDir()
    local src = debug.getinfo(1, "S").source or ""
    return (src:gsub("^@", ""):match("^(.*)/[^/]*$")) or "."
end

--- (not in GZreader's packages: downloaded from its site before the first game, gzreader_assets.lua)
function WT.wordsPath() return WT.words_path or require("gzreader_assets").path("game-words", "words_en.txt") end

--- (the word list, read once: the text, and where each line starts)
local function words()
    if Dict.text then return Dict end
    local f = io.open(WT.wordsPath(), "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local starts, n, at = {}, 0, 1
    while at <= #text do
        n = n + 1
        starts[n] = at
        local nl = text:find("\n", at, true)
        if not nl then break end
        at = nl + 1
    end
    Dict.text, Dict.starts, Dict.n = text, starts, n
    Dict.cache = {}
    return Dict
end

--- The whole list as one text (small letters, a word a line, in order) and its number of words; nil when it can't be
--- read. For games that look through all of it (gzreader_hive.lua).
function WT.wordText()
    local d = words()
    if not d then return nil end
    return d.text, d.n
end

--- Is `w` (small letters) a word? nil when the list can't be read.
function WT.isWord(w)
    local d = words()
    if not d then return nil end
    local known = d.cache[w]
    if known ~= nil then return known end
    local text, starts = d.text, d.starts
    local lo, hi = 1, d.n
    local found = false
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local s = starts[mid]
        local e = starts[mid + 1] and starts[mid + 1] - 2 or (text:sub(-1) == "\n" and #text - 1 or #text)
        local line = text:sub(s, e)
        if line == w then found = true; break end
        if line < w then lo = mid + 1 else hi = mid - 1 end
    end
    d.cache[w] = found
    return found
end

--- (for tests: read the list again. Nothing on main calls it, but the tests of Five Letters and the
--- word games after it do: #687.)
function WT.forgetWords() Dict = {} end

---------------------------------------------------------------- a turn checked

--- Lay `tiles` ({ { i, l (a capital), blank } }) on `board`: is it a turn
--- the rules allow, and what does it score? Returns { words = { { word,
--- score } }, score, all (all seven) } or nil, why ("none", "taken",
--- "line", "gap", "start", "short", "alone", "word" with the word, "nolist").
function WT.check(board, tiles, isWord)
    isWord = isWord or WT.isWord
    local n = #tiles
    if n == 0 then return nil, "none" end
    if n > WT.RACK then return nil, "line" end
    local placed = {}
    for _i, t in ipairs(tiles) do
        if type(t.i) ~= "number" or t.i < 1 or t.i > 225 or board:sub(t.i, t.i) ~= "." or placed[t.i] then return nil, "taken" end
        if type(t.l) ~= "string" or not t.l:upper():match("^[A-Z]$") then return nil, "taken" end
        placed[t.i] = t.blank and t.l:lower() or t.l:upper()
    end
    local function at(r, c)
        if r < 1 or r > 15 or c < 1 or c > 15 then return nil end
        local i = (r - 1) * 15 + c
        local ch = placed[i] or board:sub(i, i)
        return ch ~= "." and ch or nil
    end
    local r1, c1 = WT.rc(tiles[1].i)
    local across, down = true, true
    for _i, t in ipairs(tiles) do
        local r, c = WT.rc(t.i)
        if r ~= r1 then across = false end
        if c ~= c1 then down = false end
    end
    if not across and not down then return nil, "line" end
    if n == 1 then
        across = at(r1, c1 - 1) ~= nil or at(r1, c1 + 1) ~= nil
    end
    local dr, dc = across and 0 or 1, across and 1 or 0
    -- the line from the first tile laid to the last, with no gap
    local lo, hi
    for _i, t in ipairs(tiles) do
        local r, c = WT.rc(t.i)
        local k = across and c or r
        if not lo or k < lo then lo = k end
        if not hi or k > hi then hi = k end
    end
    for k = lo, hi do
        if not (across and at(r1, k) or (not across and at(k, c1))) then return nil, "gap" end
    end
    local function word(r, c, wr, wc)
        while at(r - wr, c - wc) do r, c = r - wr, c - wc end
        local letters, sum, mult = {}, 0, 1
        while at(r, c) do
            local i = (r - 1) * 15 + c
            local ch = at(r, c)
            local v = WT.value(ch)
            if placed[i] then
                local b = WT.BONUS[i]
                if b == "DL" then v = v * 2 elseif b == "TL" then v = v * 3
                elseif b == "DW" then mult = mult * 2 elseif b == "TW" then mult = mult * 3 end
            end
            sum = sum + v
            letters[#letters + 1] = ch:upper()
            r, c = r + wr, c + wc
        end
        return table.concat(letters), sum * mult
    end
    local found = {}
    local touches = false
    local sr, sc = across and r1 or lo, across and lo or c1
    local main, main_score = word(sr, sc, dr, dc)
    if #main >= 2 then
        found[#found + 1] = { word = main, score = main_score }
        if #main > n then touches = true end
    end
    for _i, t in ipairs(tiles) do
        local r, c = WT.rc(t.i)
        local w, s = word(r, c, dc, dr)
        if #w >= 2 then
            found[#found + 1] = { word = w, score = s }
            touches = true
        end
    end
    if board == WT.EMPTY then
        if not placed[WT.CENTRE] then return nil, "start" end
    elseif not touches then
        return nil, "alone"
    end
    if #found == 0 then return nil, "short" end
    local total = 0
    for _i, f in ipairs(found) do
        local ok = isWord(f.word:lower())
        if ok == nil then return nil, "nolist" end
        if not ok then return nil, "word", f.word end
        total = total + f.score
    end
    if n == WT.RACK then total = total + WT.ALL end
    return { words = found, score = total, all = n == WT.RACK }
end

---------------------------------------------------------------- racks

--- A rack's letters taken out of `rack` (a string): the rack left, or nil if it doesn't hold them.
--- `letters`: a list of capitals and "?".
function WT.without(rack, letters)
    local left = {}
    for i = 1, #rack do left[#left + 1] = rack:sub(i, i) end
    for _i, l in ipairs(letters) do
        local found
        for k, have in ipairs(left) do if have == l then found = k; break end end
        if not found then return nil end
        table.remove(left, found)
    end
    return table.concat(left)
end

--- The tiles a turn spends from a rack: a blank laid is a "?".
function WT.spent(tiles)
    local out = {}
    for _i, t in ipairs(tiles) do out[#out + 1] = t.blank and "?" or t.l:upper() end
    return out
end

--- A rack's points (what it costs at the end).
function WT.rackValue(rack)
    local n = 0
    for i = 1, #rack do n = n + WT.value(rack:sub(i, i)) end
    return n
end

--- The scores at the end. `racks`: what each player holds; `out`: the
--- player who laid their last tile (nil: the game stuck). Returns the
--- final scores and the winner (0 a draw), and what each lost.
function WT.final(scores, racks, out)
    local final, lost = {}, {}
    local gained = 0
    for p = 1, #scores do
        lost[p] = WT.rackValue(racks[p] or "")
        final[p] = scores[p] - lost[p]
        gained = gained + lost[p]
    end
    if out then final[out] = scores[out] + gained; lost[out] = -gained end
    local best, winner = -math.huge, 0
    for p = 1, #final do
        if final[p] > best then best, winner = final[p], p
        elseif final[p] == best then winner = 0 end
    end
    return final, winner, lost
end

---------------------------------------------------------------- the computer

local Common = {}

--- The computer's words: SCOWL's everyday words of 2 to 15 small letters.
local function commonWords()
    if Common.list then return Common.list end
    local list = {}
    local f = io.open(pluginDir() .. "/data/handwriting/hwr_words_en.txt", "rb")
    if f then
        for line in f:lines() do
            if #line >= 2 and #line <= 15 and line:match("^[a-z]+$") then list[#list + 1] = line end
        end
        f:close()
    end
    Common.list = list
    return list
end

--- The computer's best turn with `rack` on `board`: { tiles, score, words },
--- or nil (nothing to lay). `budget`: seconds it may look (THINK).
function WT.best(board, rack, budget, isWord)
    isWord = isWord or WT.isWord
    local started = os.clock()
    budget = budget or WT.THINK
    local have, blanks = {}, 0
    for i = 1, #rack do
        local l = rack:sub(i, i)
        if l == "?" then blanks = blanks + 1 else have[l:byte()] = (have[l:byte()] or 0) + 1 end
    end
    local empty = board == WT.EMPTY
    -- where each letter is on the board (a word is tried through them)
    local on, onboard = {}, {}
    for i = 1, 225 do
        local ch = board:sub(i, i)
        if ch ~= "." then
            local b = ch:upper():byte() + 32
            on[b] = on[b] or {}
            on[b][#on[b] + 1] = i
            onboard[b] = true
        end
    end
    local best
    local count = {}
    for b = 97, 122 do count[b] = 0 end
    local function try(w, r, c, wr, wc)
        local er, ec = r + wr * (#w - 1), c + wc * (#w - 1)
        if r < 1 or c < 1 or er > 15 or ec > 15 then return end
        local tiles, uses = {}, false
        local left = {}
        for b, k in pairs(have) do left[b] = k end
        local blanks_left = blanks
        for k = 1, #w do
            local rr, cc = r + wr * (k - 1), c + wc * (k - 1)
            local i = (rr - 1) * 15 + cc
            local ch = board:sub(i, i)
            local want = w:sub(k, k):upper()
            if ch ~= "." then
                if ch:upper() ~= want then return end
                uses = true
            else
                local b = want:byte()
                if (left[b] or 0) > 0 then
                    left[b] = left[b] - 1
                    tiles[#tiles + 1] = { i = i, l = want }
                elseif blanks_left > 0 then
                    blanks_left = blanks_left - 1
                    tiles[#tiles + 1] = { i = i, l = want, blank = true }
                else
                    return
                end
            end
        end
        if #tiles == 0 or (not empty and not uses) then return end
        local got = WT.check(board, tiles, isWord)
        if got and (not best or got.score > best.score) then best = { tiles = tiles, score = got.score, words = got.words } end
    end
    for _i, w in ipairs(commonWords()) do
        if os.clock() - started > budget then break end
        -- can the rack (and letters on the board) make it?
        local short, missing = 0, 0
        for k = 1, #w do
            local b = w:byte(k)
            count[b] = count[b] + 1
            if count[b] > (have[b - 32] or 0) then
                short = short + 1
                if empty or not onboard[b] then missing = missing + 1 end
            end
        end
        for k = 1, #w do count[w:byte(k)] = 0 end
        -- (on the board, a word of the computer's goes through at most three of the letters there)
        local fits
        if empty then fits = short <= blanks and #w <= WT.RACK
        else fits = missing <= blanks and short - blanks <= 3 and short < #w end
        if fits then
            if empty then
                if #w <= WT.RACK then
                    for c = math.max(1, 8 - #w + 1), 8 do try(w, 8, c, 0, 1) end
                end
            else
                -- through each letter of it that's on the board
                local seen = {}
                for k = 1, #w do
                    local b = w:byte(k)
                    if on[b] and not seen[b .. ":" .. k] then
                        seen[b .. ":" .. k] = true
                        for _j, i in ipairs(on[b]) do
                            local r, c = WT.rc(i)
                            try(w, r, c - (k - 1), 0, 1)
                            try(w, r - (k - 1), c, 1, 0)
                        end
                    end
                end
            end
        end
    end
    return best
end

--- What the computer swaps when it can't lay anything: its least useful tiles.
function WT.toSwap(rack)
    local out = {}
    for i = 1, #rack do
        local l = rack:sub(i, i)
        if l ~= "?" and l ~= "S" and (WT.value(l) >= 4 or not ("AEIOU"):find(l, 1, true) and #out < 3) then out[#out + 1] = l end
    end
    if #out == 0 then out[1] = rack:sub(1, 1) end
    return out
end

---------------------------------------------------------------- the game on your own

local function shuffled(list, random)
    random = random or math.random
    for i = #list, 2, -1 do
        local j = random(i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

local function drawUp(g, p)
    local need = WT.RACK - #g.racks[p]
    if need <= 0 or #g.bag == 0 then return "" end
    local got = g.bag:sub(1, need)
    g.bag = g.bag:sub(need + 1)
    g.racks[p] = g.racks[p] .. got
    return got
end

function WT.new(first, random)
    local g = { board = WT.EMPTY, bag = table.concat(shuffled(WT.fullBag(), random)), racks = { "", "" }, scores = { 0, 0 },
        turn = first == WT.COMPUTER and WT.COMPUTER or WT.YOU, moves = 0, mine = 0, scoreless = 0 }
    drawUp(g, 1)
    drawUp(g, 2)
    return g
end

local function valid(g)
    return type(g) == "table" and type(g.board) == "string" and #g.board == 225 and type(g.bag) == "string"
        and type(g.racks) == "table" and type(g.racks[1]) == "string" and type(g.racks[2]) == "string"
        and type(g.scores) == "table" and (g.turn == 1 or g.turn == 2)
end

--- The game being played (a new one when there's none): the kept table, its game.
function WT.state(plugin)
    local games = Board().store(plugin)
    local m = games.wordtiles
    if not (type(m) == "table" and valid(m.game)) then
        m = { played = type(m) == "table" and tonumber(m.played) or 0, wins = type(m) == "table" and tonumber(m.wins) or 0,
            best = type(m) == "table" and tonumber(m.best) or nil, top = type(m) == "table" and tonumber(m.top) or nil }
        games.wordtiles = m
        WT.deal(plugin)
    end
    return games.wordtiles, games.wordtiles.game
end

function WT.begun(g) return (tonumber(g.mine) or 0) > 0 end

--- The end, if the turn just played ended it: sets over, winner, scores, left.
local function ending(g, p, kind)
    local out = kind == "play" and #g.racks[p] == 0 and #g.bag == 0
    if not out and g.scoreless < 4 then return false end
    g.left = { g.racks[1], g.racks[2] }
    g.raw = { g.scores[1], g.scores[2] }
    g.scores, g.winner = WT.final(g.scores, g.racks, out and p or nil)
    g.over = true
    return true
end

--- Player p's turn: `kind` "play" (tiles), "swap" (letters) or "pass".
--- Returns what happened ({ kind, player, tiles, words, score, n }) or nil, why.
function WT.turn(g, p, kind, arg)
    if g.over then return nil, "over" end
    if g.turn ~= p then return nil, "not your turn" end
    local what = { kind = kind, player = p, score = 0 }
    if kind == "play" then
        local got, why, bad = WT.check(g.board, arg)
        if not got then return nil, why, bad end
        local left = WT.without(g.racks[p], WT.spent(arg))
        if not left then return nil, "not held" end
        g.racks[p] = left
        g.board = WT.lay(g.board, arg)
        g.scores[p] = g.scores[p] + got.score
        what.tiles, what.words, what.score, what.all = arg, got.words, got.score, got.all
        g.scoreless = 0
        drawUp(g, p)
    elseif kind == "swap" then
        if #g.bag < WT.RACK then return nil, "bag" end
        local left = WT.without(g.racks[p], arg)
        if not left or #arg == 0 then return nil, "not held" end
        g.racks[p] = left
        drawUp(g, p)
        g.bag = table.concat(shuffled((function() local t = {} for i = 1, #g.bag do t[i] = g.bag:sub(i, i) end for _i, l in ipairs(arg) do t[#t + 1] = l end return t end)()))
        what.n = #arg
        g.scoreless = g.scoreless + 1
    else
        what.kind = "pass"
        g.scoreless = g.scoreless + 1
    end
    g.moves = (g.moves or 0) + 1
    g.last = { kind = what.kind, player = p, score = what.score, tiles = what.tiles, words = what.words, n = what.n }
    if not ending(g, p, what.kind) then g.turn = 3 - p end
    return what
end

--- The computer's turn(s) while it's its turn: a list of what it did.
function WT.computer(g, budget)
    local out = {}
    if g.over or g.turn ~= WT.COMPUTER then return out end
    local move = WT.best(g.board, g.racks[2], budget)
    local what
    if move then what = WT.turn(g, 2, "play", move.tiles)
    elseif #g.bag >= WT.RACK then what = WT.turn(g, 2, "swap", WT.toSwap(g.racks[2]))
    else what = WT.turn(g, 2, "pass") end
    if what then out[#out + 1] = what end
    return out
end

--- A new game. Returns the kept table and the game. Whoever lost the last begins.
function WT.deal(plugin)
    local games = Board().store(plugin)
    local m = type(games.wordtiles) == "table" and games.wordtiles or {}
    games.wordtiles = m
    local first = WT.YOU
    if type(m.game) == "table" and m.game.over and m.game.winner == WT.YOU then first = WT.COMPUTER end
    m.played = (tonumber(m.played) or 0) + 1
    m.game = WT.new(first)
    m.recorded = nil
    plugin:save()
    return m, m.game
end

--- Your turn, kept. Returns { yours, unlocked } or nil, why[, word].
function WT.play(plugin, kind, arg, now)
    local m, g = WT.state(plugin)
    local yours, why, bad = WT.turn(g, WT.YOU, kind, arg)
    if not yours then return nil, why, bad end
    g.mine = (tonumber(g.mine) or 0) + 1
    if yours.score > (tonumber(m.top) or 0) then m.top = yours.score end
    local stats = Board().store(plugin).stats
    if yours.all then stats.wordtiles_all = (stats.wordtiles_all or 0) + 1 end
    local out = { yours = yours }
    if g.over then out.unlocked = WT.record(plugin, now) end
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

--- The computer's turn, kept (after yours). Returns what it did, and achievements if the game ended.
function WT.answer(plugin, budget, now)
    local g = select(2, WT.state(plugin))
    local did = WT.computer(g, budget)
    local unlocked
    if g.over then unlocked = WT.record(plugin, now) end
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return did, unlocked
end

--- A game over: your best, a win in the history.
function WT.record(plugin, now)
    local m, g = WT.state(plugin)
    if m.recorded or not g.over then return {} end
    m.recorded = true
    local mine, its = g.scores[1], g.scores[2]
    if not m.best or mine > m.best then m.best = mine end
    local stats = Board().store(plugin).stats
    if mine >= WT.BIG then stats.wordtiles_big = (stats.wordtiles_big or 0) + 1 end
    if g.winner == WT.YOU then
        m.wins = (tonumber(m.wins) or 0) + 1
        return Board().record(plugin, { kind = "wordtiles", set = { title = WT.result(mine, its) } }, now)
    end
    return {}
end

function WT.result(mine, its)
    local _ = require("gettext")
    local T = require("ffi/util").template
    return T(_("%1 to %2"), mine, its)
end

return WT
