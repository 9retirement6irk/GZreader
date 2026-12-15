--[[--
Spelling Hive for the game board (gzreader_gameboard.lua): seven letters in
a honeycomb, one of them in the middle. Make words from them. Drawn by
gzreader_hivescreen.lua.

A word has four letters or more, uses only the hive's letters (a letter as
often as you like) and always the middle one, and must be in Word Tiles'
word list (gzreader_wordtiles.lua; downloaded with the games' word lists).
Four letters score 1; a longer word a point a letter; a word with all seven
(there is always at least one) 7 more. Your points are a share of all the
points in the hive, and the share has a name (H.RANKS); reaching
"Brilliant" (H.GOAL of the points) finishes the game for the board, and you
can go on to a full hive.

A hive is made on the device: an everyday word with seven different letters
(from the board's dictionary lists, gzreader_gamewords.lua) gives the
letters, the word list is looked through once for every word they make,
and the middle letter is the one that leaves a fair number (H.FEW..H.MANY).

Kept: store.games.hive = { played, wins, game = { letters = "eabcdfg"
(small; the middle one first, the rest as they lie), words = { every answer,
in order }, found = { yours, in the order found }, score, total, over (at
Brilliant), full } }: strings, numbers and lists (it's also sent as JSON to
the person's other devices).
]]

local H = { MIN = 4, GOAL = 0.7, FEW = 18, MANY = 60, WANT = 34, TRIES = 5, PANGRAM = 7 }

local _ = require("gettext")

-- (the share of the points each name starts at)
H.RANKS = {
    { at = 0, name = _("Beginner") }, { at = 0.04, name = _("Good start") }, { at = 0.1, name = _("Moving up") },
    { at = 0.2, name = _("Good") }, { at = 0.32, name = _("Solid") }, { at = 0.45, name = _("Great") },
    { at = 0.58, name = _("Amazing") }, { at = 0.7, name = _("Brilliant") }, { at = 1, name = _("Full hive") },
}

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end
local function WT() return require("gzreader_wordtiles") end

--- The different letters of a word, in order ("banana" → "abn").
function H.lettersOf(word)
    local has, out = {}, {}
    for ch in word:gmatch("%l") do
        if not has[ch] then has[ch] = true; out[#out + 1] = ch end
    end
    table.sort(out)
    return table.concat(out)
end

--- Does a word use every one of the hive's letters?
function H.isPangram(word, letters)
    for i = 1, #letters do
        if not word:find(letters:sub(i, i), 1, true) then return false end
    end
    return true
end

function H.points(word, letters)
    local p = #word == H.MIN and 1 or #word
    if H.isPangram(word, letters) then p = p + H.PANGRAM end
    return p
end

--- Every word of `text` (a word a line, small letters) of H.MIN letters or more made only of `letters`.
function H.scan(text, letters)
    local out = {}
    -- (a run of the hive's letters that starts a line and ends one: found by the matcher itself, not line by line in Lua)
    for w in text:gmatch("%f[%l][" .. letters .. "]+%f[%L]") do
        if #w >= H.MIN then out[#out + 1] = w end
    end
    return out
end

--- A hive from seven letters with `centre` in the middle, out of the words `all` they make (H.scan): nil when none has every letter.
function H.build(letters, centre, all, R)
    local words, total, pangram = {}, 0, false
    for _i, w in ipairs(all) do
        if w:find(centre, 1, true) then
            words[#words + 1] = w
            total = total + H.points(w, letters)
            pangram = pangram or H.isPangram(w, letters)
        end
    end
    if not pangram then return nil end
    local rest = {}
    for ch in letters:gmatch("%l") do if ch ~= centre then rest[#rest + 1] = ch end end
    if R then R.shuffle(rest) end
    return { letters = centre .. table.concat(rest), words = words, found = {}, score = 0, total = total }
end

--- A new hive. `text`: the word list; `seeds`: everyday words (small letters) to take the seven letters from.
--- nil when no seed has seven different letters.
function H.make(R, text, seeds)
    local best, best_off
    local tried = 0
    for _i, seed in ipairs(seeds) do
        local letters = H.lettersOf(seed)
        -- (no S: every plural would be a word)
        if #letters == 7 and not letters:find("s", 1, true) then
            tried = tried + 1
            local all = H.scan(text, letters)
            local order = {}
            for ch in letters:gmatch("%l") do order[#order + 1] = ch end
            R.shuffle(order)
            for _j, centre in ipairs(order) do
                local count = 0
                for _k, w in ipairs(all) do if w:find(centre, 1, true) then count = count + 1 end end
                local off = (count < H.FEW and H.FEW - count + 100) or (count > H.MANY and count - H.MANY + 100) or math.abs(count - H.WANT)
                if not best_off or off < best_off then
                    local k = H.build(letters, centre, all, R)
                    if k then best, best_off = k, off end
                end
            end
            if (best_off and best_off < 12) or tried >= H.TRIES then break end
        end
    end
    return best
end

--- Everyday words to make a hive from (small letters), chosen by `R`; nil when the lists aren't on the device.
function H.seeds(R)
    local W = require("gzreader_gamewords")
    local out = {}
    for _i, level in ipairs({ "easy", "easy", "hard" }) do
        local got = W.dictionary(level, 60, R.pick)
        for _j, e in ipairs(got or {}) do out[#out + 1] = e.word:lower() end
    end
    return #out > 0 and out or nil
end

local function valid(k)
    return type(k) == "table" and type(k.letters) == "string" and #k.letters == 7 and type(k.words) == "table" and #k.words > 0
        and type(k.found) == "table" and type(k.total) == "number" and k.total > 0
end

---------------------------------------------------------------- playing

--- The name of a share of the points, its place in H.RANKS, and the points the next name starts at (nil at the top).
function H.rank(score, total)
    local at = 1
    for i, r in ipairs(H.RANKS) do
        if score >= math.ceil(r.at * total) then at = i end
    end
    local nxt = H.RANKS[at + 1]
    return H.RANKS[at].name, at, nxt and math.ceil(nxt.at * total) or nil
end

--- The points that finish the game for the board.
function H.goal(k) return math.ceil(H.GOAL * k.total) end

--- Can `word` (small letters) be played? true, or nil and why: "short", "letters" (one that isn't in the hive),
--- "centre" (the middle letter is missing), "found" (already yours), "word" (not in the list).
function H.check(k, word)
    if #word < H.MIN then return nil, "short" end
    if word:find("[^" .. k.letters .. "]") then return nil, "letters" end
    if not word:find(k.letters:sub(1, 1), 1, true) then return nil, "centre" end
    for _i, w in ipairs(k.found) do if w == word then return nil, "found" end end
    for _i, w in ipairs(k.words) do if w == word then return true end end
    return nil, "word"
end

--- Play a word on a game: { points, pangram, rank, up (the name just reached), goal (Brilliant just reached), full }, or nil and why.
function H.submit(k, word)
    word = tostring(word or ""):lower()
    local ok, why = H.check(k, word)
    if not ok then return nil, why end
    local before = select(2, H.rank(k.score, k.total))
    local p = H.points(word, k.letters)
    k.found[#k.found + 1] = word
    k.score = k.score + p
    local name, at = H.rank(k.score, k.total)
    local out = { points = p, pangram = H.isPangram(word, k.letters), rank = name, up = at > before and name or nil }
    if not k.over and k.score >= H.goal(k) then k.over = true; out.goal = true end
    if #k.found == #k.words and not k.full then k.full = true; out.full = true end
    return out
end

--- The hive's outer letters in a new order (the middle one stays).
function H.shuffle(k, R)
    local rest = {}
    for i = 2, 7 do rest[#rest + 1] = k.letters:sub(i, i) end
    R.shuffle(rest)
    k.letters = k.letters:sub(1, 1) .. table.concat(rest)
end

---------------------------------------------------------------- the game kept

--- A new hive on the device's lists; nil when they can't be read.
function H.fresh(seed)
    local text = WT().wordText()
    if not text then return nil end
    local R = Pz().rng("hive:" .. tostring(seed))
    local seeds = H.seeds(R)
    if not seeds then return nil end
    return H.make(R, text, seeds)
end

--- The game being played (a new one when there's none): the kept table and its game (nil while the word lists aren't
--- on the device: the screen fetches them first).
function H.state(plugin)
    local games = Board().store(plugin)
    local m = type(games.hive) == "table" and games.hive or {}
    games.hive = m
    m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
    if not valid(m.game) then
        m.game = nil
        local k = H.fresh(tostring(os.time()) .. ":" .. m.played)
        if k then
            m.played = m.played + 1
            m.game, m.recorded = k, nil
            plugin:save()
        end
    end
    return m, m.game
end

function H.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.hive) == "table" and games.hive or {}
    games.hive = m
    m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
    local k = H.fresh(tostring(now or os.time()) .. ":" .. m.played)
    m.game, m.recorded = k, nil
    if k then m.played = m.played + 1 end
    plugin:save()
    return m, k
end

function H.begun(k) return #k.found > 0 end

--- "Brilliant · 41 points" (the history's line).
function H.result(k)
    return require("ffi/util").template(_("%1 points"), k.score)
end

--- Your word. Returns H.submit's result with `unlocked` (achievements, at Brilliant), or nil and why.
function H.play(plugin, word, now)
    local m, k = H.state(plugin)
    if not k then return nil, "lists" end
    local out, why = H.submit(k, word)
    if not out then return nil, why end
    local stats = Board().store(plugin).stats
    if out.pangram then stats.hive_pangrams = (stats.hive_pangrams or 0) + 1 end
    if out.full then stats.hive_full = (stats.hive_full or 0) + 1 end
    if k.over and not m.recorded then
        m.recorded = true
        m.wins = m.wins + 1
        out.unlocked = Board().record(plugin, { kind = "hive", set = { title = H.result(k) } }, now)
        plugin:save()
    elseif out.pangram or out.full then
        -- (a trophy for a word with every letter, or a full hive, can come without the game's finish)
        local ok, list = pcall(function() return Board().unlock and Board().unlock(plugin, now) end)
        if ok and type(list) == "table" then out.unlocked = list end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return H
