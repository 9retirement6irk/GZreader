--[[--
Groups of Four for the game board (gzreader_gameboard.lua): sixteen words
that belong to four groups of four; find the groups. Drawn by
gzreader_groupsscreen.lua.

Choose four words you think go together and submit them. Right: the group
is set aside with its name. Wrong: a mistake (and you're told when three of
the four were right). Four mistakes and the game is lost, with the groups
shown; all four groups found and it's won.

The groups are four of the game board's own themes (gzreader_gamewords.lua:
the seasons and the categories), four words from each, no word that's in
two of them.

Kept: store.games.groups = { played, wins, clean (won without a mistake),
game = { words = { the sixteen, as they lie }, groups = { { title, words = {
four } } × 4 }, found = { group numbers, in the order found }, mistakes,
over, won } }: strings, numbers and lists (it's also sent as JSON to the
person's other devices).
]]

local G = { MISTAKES = 4, MAX_LETTERS = 9 }

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

--- Sixteen words in four groups, from the board's themes (`R`: gzreader_puzzles.lua's rng).
function G.make(R)
    local themes = {}
    for _i, t in ipairs(require("gzreader_gamewords").THEMES) do themes[#themes + 1] = t end
    R.shuffle(themes)
    local groups, used = {}, {}
    for _i, theme in ipairs(themes) do
        if #groups == 4 then break end
        local pool = {}
        for _j, pair in ipairs(theme.words) do
            if #pair[1] <= G.MAX_LETTERS and not used[pair[1]] then pool[#pool + 1] = pair[1] end
        end
        if #pool >= 4 then
            R.shuffle(pool)
            local four = { pool[1], pool[2], pool[3], pool[4] }
            -- (every word of the theme is taken out of play, not only the four: a word of this theme can't sit in another group)
            for _j, pair in ipairs(theme.words) do used[pair[1]] = true end
            groups[#groups + 1] = { title = theme.title, words = four }
        end
    end
    local words = {}
    for _i, g in ipairs(groups) do for _j, w in ipairs(g.words) do words[#words + 1] = w end end
    R.shuffle(words)
    return { words = words, groups = groups, found = {}, mistakes = 0 }
end

local function valid(k)
    if type(k) ~= "table" or type(k.words) ~= "table" or #k.words ~= 16 or type(k.groups) ~= "table" or #k.groups ~= 4 then return false end
    for _i, g in ipairs(k.groups) do if type(g) ~= "table" or type(g.words) ~= "table" or #g.words ~= 4 then return false end end
    return type(k.found) == "table" and type(k.mistakes) == "number"
end

--- Mistakes before a game is over: its own (`k.max`, from its level when it was dealt:
--- gzreader_gamelevel.lua) or the usual four.
function G.allowed(k)
    local max = type(k) == "table" and tonumber(k.max)
    if max and max >= 1 and max <= 12 and max % 1 == 0 then return max end
    return G.MISTAKES
end

--- Which group a word belongs to (1–4).
function G.groupOf(k, word)
    for i, g in ipairs(k.groups) do
        for _j, w in ipairs(g.words) do if w == word then return i end end
    end
end

function G.isFound(k, group)
    for _i, f in ipairs(k.found) do if f == group then return true end end
    return false
end

--- The words still in play, as they lie.
function G.left(k)
    local out = {}
    for _i, w in ipairs(k.words) do if not G.isFound(k, G.groupOf(k, w)) then out[#out + 1] = w end end
    return out
end

--- Four words submitted (on a bare game). Returns { right = group number } or { wrong = true, close = three of a group },
--- with won / lost; or nil and why ("over", "four": not four different words in play, "again": this guess was made already).
function G.submit(k, four)
    if k.over then return nil, "over" end
    if type(four) ~= "table" or #four ~= 4 then return nil, "four" end
    local seen, count = {}, {}
    for _i, w in ipairs(four) do
        local g = G.groupOf(k, w)
        if not g or seen[w] or G.isFound(k, g) then return nil, "four" end
        seen[w] = true
        count[g] = (count[g] or 0) + 1
    end
    local sorted = { four[1], four[2], four[3], four[4] }
    table.sort(sorted)
    local key = table.concat(sorted, " ")
    k.tried = type(k.tried) == "table" and k.tried or {}
    for _i, t in ipairs(k.tried) do if t == key then return nil, "again" end end
    for g, n in pairs(count) do
        if n == 4 then
            k.found[#k.found + 1] = g
            local out = { right = g }
            if #k.found == 4 then k.over, k.won, out.won = true, true, true end
            return out
        end
    end
    k.tried[#k.tried + 1] = key
    k.mistakes = k.mistakes + 1
    local out = { wrong = true }
    for _g, n in pairs(count) do if n == 3 then out.close = true end end
    if k.mistakes >= G.allowed(k) then k.over, k.won, out.lost = true, false, true end
    return out
end

--- The words still in play, in another order.
function G.shuffle(k, R)
    local found, rest = {}, {}
    for _i, w in ipairs(k.words) do
        if G.isFound(k, G.groupOf(k, w)) then found[#found + 1] = w else rest[#rest + 1] = w end
    end
    R.shuffle(rest)
    for _i, w in ipairs(rest) do found[#found + 1] = w end
    k.words = found
end

---------------------------------------------------------------- the game kept

--- The game being played (a new one when there's none): the kept table, its game.
function G.state(plugin)
    local games = Board().store(plugin)
    local m = games.groups
    if not (type(m) == "table" and valid(m.game)) then
        m = type(m) == "table" and m or {}
        m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
        games.groups = m
        G.deal(plugin)
    end
    return games.groups, games.groups.game
end

function G.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.groups) == "table" and games.groups or {}
    games.groups = m
    m.played = (tonumber(m.played) or 0) + 1
    m.game = G.make(Pz().rng("groups:" .. tostring(now or os.time()) .. ":" .. m.played))
    -- (how hard: the mistakes allowed)
    local Level = require("gzreader_gamelevel")
    local level = Level.of(plugin, "groups")
    if level ~= Level.DEFAULT then m.game.level, m.game.max = level, Level.spec("groups", level).mistakes end
    m.recorded = nil
    plugin:save()
    return m, m.game
end

function G.begun(k) return #k.found > 0 or k.mistakes > 0 end

--- "no mistakes" / "2 mistakes" (the history's line for a game won).
function G.result(mistakes)
    local _ = require("gettext")
    if mistakes == 0 then return _("no mistakes") end
    return mistakes == 1 and _("1 mistake") or require("ffi/util").template(_("%1 mistakes"), mistakes)
end

--- Your four. Returns G.submit's result with `unlocked` (achievements, when you've won), or nil and why.
function G.play(plugin, four, now)
    local m, k = G.state(plugin)
    local out, why = G.submit(k, four)
    if not out then return nil, why end
    if k.over and not m.recorded then
        m.recorded = true
        if k.won then
            m.wins = (tonumber(m.wins) or 0) + 1
            local stats = Board().store(plugin).stats
            if k.mistakes == 0 then stats.groups_clean = (stats.groups_clean or 0) + 1 end
            out.unlocked = Board().record(plugin, { kind = "groups", set = { title = G.result(k.mistakes) } }, now)
        end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return G
