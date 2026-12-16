--[[--
Hangman for the game board (gzreader_gameboard.lua): the rules and the game
kept. Drawn by gzreader_hangmanscreen.lua; with people on the device hub:
gzreader_hangmanroom.lua.

A word (or a few words) of A–Z letters is hidden, a dash for each letter.
Guess a letter: every place it stands is shown; a letter that isn't in it
adds a part to the figure on the gallows. Six wrong letters (head, body,
two arms, two legs) and the game is lost; every letter shown and it's won.

A game is { len (how long the word is, gaps counted), show (the word as it
shows: "_PP_E", a gap a space), tried (the letters guessed, in order:
"EAP"), misses, over, won }: strings and numbers, since what's kept is also
sent as JSON to the person's other devices. It never holds the word: on your own the word is kept beside
it; with people on the hub the hub keeps it, and says where a guessed
letter stands (gzreader_hangmanroom.lua).

Kept: store.games.hangman = { played, wins, game = { word, hint, g } }. On
your own the words are the game board's own themes (gzreader_gamewords.lua:
the seasons and categories), and the theme's name is the hint.
]]

local H = {
    MISSES = 6,
    MIN = 3,   -- letters at least
    MAX = 24,  -- characters at most, spaces counted
}

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

--- A word as it's played: capitals, single spaces. Returns the word, or nil and why
--- ("letters": something that isn't A–Z or a space; "short"; "long").
function H.clean(text)
    if type(text) ~= "string" then return nil, "short" end
    local word = text:upper():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    if word:find("[^A-Z ]") then return nil, "letters" end
    if #word > H.MAX then return nil, "long" end
    if #(word:gsub(" ", "")) < H.MIN then return nil, "short" end
    return word
end

--- The places of a word's gaps: { 4, 9 }.
function H.gaps(word)
    local out = {}
    for i = 1, #word do if word:sub(i, i) == " " then out[#out + 1] = i end end
    return out
end

--- Where a letter stands in a word: { 2, 3 } (empty: nowhere).
function H.places(word, letter)
    local out = {}
    for i = 1, #word do if word:sub(i, i) == letter then out[#out + 1] = i end end
    return out
end

--- A word as the hub keeps it for whoever chose it (gzhub/games.py's `keep`): { P = { 2, 3 }, … }.
function H.keep(word)
    local out = {}
    for i = 1, #word do
        local l = word:sub(i, i)
        if l ~= " " then
            out[l] = out[l] or {}
            out[l][#out[l] + 1] = i
        end
    end
    return out
end

--- …and back: the word from what the hub kept and how long it is (nil when it doesn't make one).
function H.fromKeep(kept, n)
    if type(kept) ~= "table" or type(n) ~= "number" then return nil end
    local at = {}
    for letter, places in pairs(kept) do
        if type(letter) ~= "string" or not letter:match("^[A-Z]$") or type(places) ~= "table" then return nil end
        for _i, p in ipairs(places) do
            p = tonumber(p)
            if not p or p < 1 or p > n or at[p] then return nil end
            at[p] = letter
        end
    end
    local out = {}
    for i = 1, n do out[i] = at[i] or " " end
    return table.concat(out)
end

--- A game on a word `n` long with its gaps at `gaps` (a list of places).
function H.new(n, gaps)
    local show = {}
    for i = 1, n do show[i] = "_" end
    for _i, p in ipairs(gaps or {}) do
        p = tonumber(p)
        if p and p >= 1 and p <= n and p % 1 == 0 then show[p] = " " end
    end
    return { len = n, show = table.concat(show), tried = "", misses = 0 }
end

--- How many letters are still hidden.
function H.left(g)
    return select(2, g.show:gsub("_", ""))
end

--- Wrong letters before a game is over: its own (`g.max`, from its level when it was dealt:
--- gzreader_gamelevel.lua) or the usual six.
function H.allowed(g)
    local max = type(g) == "table" and tonumber(g.max)
    if max and max >= 2 and max <= 12 and max % 1 == 0 then return max end
    return H.MISSES
end

--- How much of the figure is drawn (0 to 6, the whole of it at the last wrong letter).
function H.stage(g)
    local misses, max = tonumber(g and g.misses) or 0, H.allowed(g)
    if misses <= 0 then return 0 end
    return math.min(H.MISSES, math.ceil(misses * H.MISSES / max))
end

function H.wasTried(g, letter) return g.tried:find(letter, 1, true) ~= nil end

--- A guess of `letter` that stands at `places` (empty: it isn't in the word), put on the game.
--- Returns { letter, hit, places, won, lost }, or nil and why ("over", "letter", "again").
function H.apply(g, letter, places)
    if g.over then return nil, "over" end
    if type(letter) ~= "string" or not letter:match("^[A-Z]$") then return nil, "letter" end
    if H.wasTried(g, letter) then return nil, "again" end
    local good = {}
    for _i, p in ipairs(type(places) == "table" and places or {}) do
        p = tonumber(p)
        if p and p >= 1 and p <= g.len and p % 1 == 0 and g.show:sub(p, p) == "_" then good[#good + 1] = p end
    end
    g.tried = g.tried .. letter
    local out = { letter = letter, hit = #good > 0, places = good }
    if out.hit then
        for _i, p in ipairs(good) do g.show = g.show:sub(1, p - 1) .. letter .. g.show:sub(p + 1) end
        if H.left(g) == 0 then g.over, g.won, out.won = true, true, true end
    else
        g.misses = g.misses + 1
        if g.misses >= H.allowed(g) then g.over, g.won, out.lost = true, false, true end
    end
    return out
end

--- The letters guessed that weren't in the word, in order: "QZ".
function H.wrong(g)
    return (g.tried:gsub(".", function(l) return g.show:find(l, 1, true) and "" or l end))
end

---------------------------------------------------------------- the game kept

local function validGame(k)
    if type(k) ~= "table" or type(k.word) ~= "string" or H.clean(k.word) ~= k.word then return false end
    local g = k.g
    return type(g) == "table" and g.len == #k.word and type(g.show) == "string" and #g.show == g.len
        and type(g.tried) == "string" and type(g.misses) == "number"
end

--- A word from the board's own themes, and its theme's name (`R`: gzreader_puzzles.lua's rng).
function H.pick(R)
    local themes = require("gzreader_gamewords").THEMES
    local theme = themes[R.pick(#themes)]
    return theme.words[R.pick(#theme.words)][1], theme.title
end

--- The game being played (a new one when there's none): the kept table, its game ({ word, hint, g }).
function H.state(plugin)
    local games = Board().store(plugin)
    local m = games.hangman
    if not (type(m) == "table" and validGame(m.game)) then
        m = { played = type(m) == "table" and tonumber(m.played) or 0, wins = type(m) == "table" and tonumber(m.wins) or 0 }
        games.hangman = m
        H.deal(plugin)
    end
    return games.hangman, games.hangman.game
end

--- A new game on a new word.
function H.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.hangman) == "table" and games.hangman or {}
    games.hangman = m
    m.played = (tonumber(m.played) or 0) + 1
    local word, hint = H.pick(Pz().rng("hangman:" .. tostring(now or os.time()) .. ":" .. m.played))
    m.game = { word = word, hint = hint, g = H.new(#word, H.gaps(word)) }
    -- (how hard, on your own: the wrong letters allowed)
    local Level = require("gzreader_gamelevel")
    local level = Level.of(plugin, "hangman")
    if level ~= Level.DEFAULT then m.game.level, m.game.g.max = level, Level.spec("hangman", level).misses end
    m.recorded = nil
    plugin:save()
    return m, m.game
end

--- Has a letter been guessed in this game yet?
function H.begun(k)
    return #k.g.tried > 0
end

--- "SNOWMAN, no wrong letters" / "SNOWMAN, 2 wrong letters" (the history's line for a game won).
function H.result(word, misses)
    local _ = require("gettext")
    local T = require("ffi/util").template
    if misses == 0 then return T(_("%1, no wrong letters"), word) end
    return misses == 1 and T(_("%1, 1 wrong letter"), word) or T(_("%1, %2 wrong letters"), word, misses)
end

--- Your guess. Returns H.apply's result with `unlocked` (achievements, when you've won), or nil and why.
function H.play(plugin, letter, now)
    local m, k = H.state(plugin)
    local out, why = H.apply(k.g, letter, H.places(k.word, letter))
    if not out then return nil, why end
    if k.g.over and not m.recorded then
        m.recorded = true
        if k.g.won then
            m.wins = (tonumber(m.wins) or 0) + 1
            local stats = Board().store(plugin).stats
            if k.g.misses == 0 then stats.hangman_clean = (stats.hangman_clean or 0) + 1 end
            out.unlocked = Board().record(plugin, { kind = "hangman", set = { title = H.result(k.word, k.g.misses) } }, now)
        end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return H
