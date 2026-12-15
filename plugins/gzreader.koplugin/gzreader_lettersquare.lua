--[[--
Letter Square for the game board (gzreader_gameboard.lua): twelve letters
round a square, three a side. Join them into words until every letter has
been used. Drawn by gzreader_lettersquarescreen.lua.

A word has three letters or more and must be in Word Tiles' word list
(gzreader_wordtiles.lua; downloaded with the games' word lists). Letters
that follow each other can't be on the same side. Each word after the first
starts with the last letter of the one before. A letter can be used again.
Every letter used: solved. The fewer words the better; every square can be
done in two (the two it was made from, shown by "Solution", which ends the
game unsolved).

A square is made on the device from two everyday words (the board's easy
dictionary list, gzreader_gamewords.lua) that chain and have twelve
different letters between them, the letters then put on the sides so that
both words can be traced.

Kept: store.games.square = { played, wins, game = { sides = { "abc", "def",
"ghi", "jkl" } (small; top, right, bottom, left), words = { yours, in
order }, answer = { the two it was made from }, over, won, shown (the
solution was asked for) } }: strings, numbers and lists (it's also sent as
JSON to the person's other devices).
]]

local LS = { MIN = 3, PAR = 5 }

local _ = require("gettext")

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end
local function WT() return require("gzreader_wordtiles") end

local function distinct(...)
    local has, n = {}, 0
    for _i, word in ipairs({ ... }) do
        for ch in word:gmatch("%l") do
            if not has[ch] then has[ch] = true; n = n + 1 end
        end
    end
    return n, has
end

--- Can a word be traced at all: no letter twice in a row.
function LS.traceable(word)
    for i = 2, #word do
        if word:byte(i) == word:byte(i - 1) then return false end
    end
    return true
end

--- Put the twelve letters of two words on four sides of three so that no two letters that follow each other share a
--- side: { "abc", … } or nil when it can't be done.
function LS.lay(first, second, R)
    local has = select(2, distinct(first, second))
    local letters = {}
    for ch in pairs(has) do letters[#letters + 1] = ch end
    table.sort(letters)
    if #letters ~= 12 then return nil end
    local apart = {}
    for _i, word in ipairs({ first, second }) do
        for i = 2, #word do
            local a, b = word:sub(i - 1, i - 1), word:sub(i, i)
            apart[a .. b], apart[b .. a] = true, true
        end
    end
    if R then R.shuffle(letters) end
    local sides = { {}, {}, {}, {} }
    local order = { 1, 2, 3, 4 }
    local function place(i)
        if i > 12 then return true end
        local ch = letters[i]
        if R then R.shuffle(order) end
        local try = { order[1], order[2], order[3], order[4] }
        for _j, s in ipairs(try) do
            local side = sides[s]
            if #side < 3 then
                local ok = true
                for _k, other in ipairs(side) do
                    if apart[ch .. other] then ok = false; break end
                end
                if ok then
                    side[#side + 1] = ch
                    if place(i + 1) then return true end
                    side[#side] = nil
                end
            end
        end
        return false
    end
    if not place(1) then return nil end
    local out = {}
    for s = 1, 4 do out[s] = table.concat(sides[s]) end
    return out
end

--- A new square from `seeds` (everyday words, small letters, each a word of the list): nil when no two fit.
function LS.make(R, seeds)
    local by = {}
    local pool = {}
    for _i, w in ipairs(seeds) do
        if #w >= 4 and #w <= 10 and LS.traceable(w) then
            pool[#pool + 1] = w
            local first = w:sub(1, 1)
            by[first] = by[first] or {}
            by[first][#by[first] + 1] = w
        end
    end
    R.shuffle(pool)
    for _i, first in ipairs(pool) do
        local nexts = by[first:sub(-1)]
        if nexts then
            local start = R.pick(#nexts)
            for j = 0, #nexts - 1 do
                local second = nexts[(start + j - 1) % #nexts + 1]
                if second ~= first and distinct(first, second) == 12 then
                    local sides = LS.lay(first, second, R)
                    if sides then return { sides = sides, words = {}, answer = { first, second } } end
                end
            end
        end
    end
    return nil
end

--- Every word of the easy dictionary list that's in the word list (small letters); nil when the lists aren't on the device.
function LS.seeds()
    local path = require("gzreader_gamewords").dictionaryPath("easy")
    local f = path and io.open(path, "rb")
    if not f then return nil end
    local out = {}
    for line in f:lines() do
        local word = line:match("^([A-Z]+)\t")
        if word then
            word = word:lower()
            if WT().isWord(word) then out[#out + 1] = word end
        end
    end
    f:close()
    return #out > 0 and out or nil
end

local function valid(k)
    if type(k) ~= "table" or type(k.sides) ~= "table" or #k.sides ~= 4 or type(k.words) ~= "table" or type(k.answer) ~= "table" then return false end
    for _i, s in ipairs(k.sides) do if type(s) ~= "string" or #s ~= 3 then return false end end
    return true
end

---------------------------------------------------------------- playing

--- The side (1–4) a letter is on, or nil.
function LS.sideOf(k, ch)
    for s, side in ipairs(k.sides) do
        if side:find(ch, 1, true) then return s end
    end
end

--- The letters used so far by the words played (and `more`, a word being typed): a set, and how many.
function LS.used(k, more)
    local has, n = {}, 0
    local function take(word)
        for ch in word:gmatch("%l") do
            if not has[ch] and LS.sideOf(k, ch) then has[ch] = true; n = n + 1 end
        end
    end
    for _i, w in ipairs(k.words) do take(w) end
    if more then take(more:lower()) end
    return has, n
end

--- The letter the next word must start with (nil: any).
function LS.mustStart(k)
    local last = k.words[#k.words]
    return last and last:sub(-1) or nil
end

--- Can `ch` follow what's typed (`typed`, small letters)? true, or nil and why: "letters", "side", "start".
function LS.canAdd(k, typed, ch)
    local side = LS.sideOf(k, ch)
    if not side then return nil, "letters" end
    if typed == "" then
        local must = LS.mustStart(k)
        if must and ch ~= must then return nil, "start" end
        return true
    end
    if LS.sideOf(k, typed:sub(-1)) == side then return nil, "side" end
    return true
end

--- Can `word` (small letters) be played? true, or nil and why: "over", "short", "letters" (one that isn't on the
--- square), "side" (two in a row from one side), "start" (it must start with the last word's last letter),
--- "again" (already played), "word" (not in the list; "lists" when the list can't be read).
function LS.check(k, word)
    if k.over then return nil, "over" end
    if #word < LS.MIN then return nil, "short" end
    local typed = ""
    for i = 1, #word do
        local ok, why = LS.canAdd(k, typed, word:sub(i, i))
        if not ok then return nil, why end
        typed = typed .. word:sub(i, i)
    end
    for _i, w in ipairs(k.words) do if w == word then return nil, "again" end end
    local is = WT().isWord(word)
    if is == nil then return nil, "lists" end
    if not is then return nil, "word" end
    return true
end

--- Play a word on a game: { left (letters still unused), won }, or nil and why.
function LS.submit(k, word)
    word = tostring(word or ""):lower()
    local ok, why = LS.check(k, word)
    if not ok then return nil, why end
    k.words[#k.words + 1] = word
    local n = select(2, LS.used(k))
    if n == 12 then k.over, k.won = true, true end
    return { left = 12 - n, won = k.won or false }
end

--- Take the last word back (not once the game is over). True when one was.
function LS.undo(k)
    if k.over or #k.words == 0 then return false end
    k.words[#k.words] = nil
    return true
end

--- Show the two words it was made from: the game ends unsolved.
function LS.giveUp(k)
    if k.over then return false end
    k.over, k.won, k.shown = true, false, true
    return true
end

---------------------------------------------------------------- the game kept

function LS.fresh(seed)
    if not WT().wordText() then return nil end
    local seeds = LS.seeds()
    if not seeds then return nil end
    return LS.make(Pz().rng("square:" .. tostring(seed)), seeds)
end

--- The game being played (a new one when there's none): the kept table and its game (nil while the word lists aren't
--- on the device: the screen fetches them first).
function LS.state(plugin)
    local games = Board().store(plugin)
    local m = type(games.square) == "table" and games.square or {}
    games.square = m
    m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
    if not valid(m.game) then
        m.game = nil
        local k = LS.fresh(tostring(os.time()) .. ":" .. m.played)
        if k then
            m.played = m.played + 1
            m.game, m.recorded = k, nil
            plugin:save()
        end
    end
    return m, m.game
end

function LS.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.square) == "table" and games.square or {}
    games.square = m
    m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
    local k = LS.fresh(tostring(now or os.time()) .. ":" .. m.played)
    m.game, m.recorded = k, nil
    if k then m.played = m.played + 1 end
    plugin:save()
    return m, k
end

function LS.begun(k) return #k.words > 0 end

--- "in 3 words" (the history's line for a square solved).
function LS.result(count)
    return count == 1 and _("in 1 word") or require("ffi/util").template(_("in %1 words"), count)
end

--- Your word. Returns LS.submit's result with `unlocked` (achievements, when it's solved), or nil and why.
function LS.play(plugin, word, now)
    local m, k = LS.state(plugin)
    if not k then return nil, "lists" end
    local out, why = LS.submit(k, word)
    if not out then return nil, why end
    if k.won and not m.recorded then
        m.recorded = true
        m.wins = m.wins + 1
        local stats = Board().store(plugin).stats
        if #k.words <= 2 then stats.square_two = (stats.square_two or 0) + 1 end
        out.unlocked = Board().record(plugin, { kind = "square", set = { title = LS.result(#k.words) } }, now)
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return LS
