--[[--
What a person's devices keep the same between them, through their hub
(gzreader_hub.lua's check-in; "state" in hub/README.md): the game board
(the games going on, the history, the totals, the achievements), the
daily paper's settings (how it looks and what it's made with), and the
wallpaper and sleep screen (gzreader_wallsync.lua; the hub's Sleep and
wallpaper page sets them too).

Each is one document. A check-in carries a document when it changed here
since the last one (or this device never had the hub's), with the number of
the hub's version it was changed on top of. The hub takes it only on top of
that version: when another device got there first, the hub's comes back
marked as a conflict, the two are put together here (`merge`) and the
result goes with the next check-in. So nothing a device did is overwritten
unseen. With nothing changed here, the hub's newer document is simply taken.

A document travels in a shape that keeps Lua tables exactly (a game's
tables have number keys with gaps, which JSON alone would turn into text):
every table is { "#": [ [key, value], … ] }, keys in a fixed order, so the
same contents always give the same text. The hub never looks inside.

store.hub.sync = { [key] = { rev (the hub's version this device has), seen
(what the document here looked like then: a digest) } }
]]

local Log = require("gzreader_log")

local Sync = {
    ORDER = { "paper_settings", "games", "wallpaper" },
    SECTIONS = {},
    DEPTH = 40,
}

---------------------------------------------------------------- the travelling shape

local function Json() return require("gzreader_json") end

local function keyOrder(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta == "number" end
    return a < b
end

--- `v` as plain values that JSON keeps exactly; nil for what can't travel
--- (a function, a number that isn't one, a table too deep).
function Sync.pack(v, depth)
    depth = depth or 0
    local t = type(v)
    if t == "string" or t == "boolean" then return v end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return nil end
        return v
    end
    if t ~= "table" or depth > Sync.DEPTH then return nil end
    local keys = {}
    for k in pairs(v) do
        if type(k) == "string" or (type(k) == "number" and k == k) then keys[#keys + 1] = k end
    end
    table.sort(keys, keyOrder)
    local pairs_out = {}
    for _i, k in ipairs(keys) do
        local pv = Sync.pack(v[k], depth + 1)
        if pv ~= nil then pairs_out[#pairs_out + 1] = Json().list({ k, pv }) end
    end
    return { ["#"] = Json().list(pairs_out) }
end

--- The other way; nil for anything that isn't the shape.
function Sync.unpack(v, depth)
    depth = depth or 0
    local t = type(v)
    if t == "string" or t == "boolean" or t == "number" then return v end
    if t ~= "table" or depth > Sync.DEPTH or type(v["#"]) ~= "table" then return nil end
    local out = {}
    for _i, pair in ipairs(v["#"]) do
        if type(pair) == "table" and (type(pair[1]) == "string" or type(pair[1]) == "number") then
            out[pair[1]] = Sync.unpack(pair[2], depth + 1)
        end
    end
    return out
end

--- A short stand-in for a document, to tell whether it changed.
function Sync.digest(value)
    return require("gzreader_hub").digest(Json().encode(Sync.pack(value) or {}))
end

local function copy(v, depth)
    if type(v) ~= "table" then return v end
    if (depth or 0) > Sync.DEPTH then return nil end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x, (depth or 0) + 1) end
    return out
end
Sync.copy = copy

---------------------------------------------------------------- the daily paper's settings

-- (whether it's on and its feeds travel apart: gzreader_hub.lua's `paper`)
local PAPER_KEYS = { "shelf", "pictures", "full", "calendar", "ai", "ai_order", "front", "font", "order" }
local WEATHER_KEYS = { "off", "unit", "place", "style", "ai" }

Sync.SECTIONS.paper_settings = {
    name = "the daily paper's settings",
    get = function(plugin)
        local Daily = require("gzreader_daily")
        if Daily.noWifi() then return nil end
        local st = Daily.store(plugin)
        local out = { weather = {} }
        for _i, k in ipairs(PAPER_KEYS) do out[k] = copy(st[k]) end
        local w = require("gzreader_weather").store(plugin)
        for _i, k in ipairs(WEATHER_KEYS) do out.weather[k] = copy(w[k]) end
        return out
    end,
    apply = function(plugin, value)
        local Daily = require("gzreader_daily")
        local st = Daily.store(plugin)
        for _i, k in ipairs(PAPER_KEYS) do st[k] = copy(value[k]) end
        local w = require("gzreader_weather").store(plugin)
        local theirs = type(value.weather) == "table" and value.weather or {}
        for _i, k in ipairs(WEATHER_KEYS) do w[k] = copy(theirs[k]) end
        Daily.feedsChanged()
        return true
    end,
    -- a device new to the hub takes the hub's; after that, a change made here stands
    merge = function(_plugin, mine, theirs, never)
        if never then return theirs, true end
        return mine, false
    end,
}

---------------------------------------------------------------- the game board

local GAME_KEYS = { "enabled", "play", "bingo", "mosaic", "mancala", "wordtiles", "mahjong", "hangman", "battleship", "wordguess", "groups", "hive", "square", "pattern", "triangles", "history", "stats", "unlocked" }

local function board()
    local ok, Board = pcall(require, "gzreader_gameboard")
    return ok and Board or nil
end

-- (totals put together: the higher number of each, since both devices counted the puzzles they share)
local function higher(a, b, depth)
    if type(a) == "number" and type(b) == "number" then return math.max(a, b) end
    if type(a) == "table" and type(b) == "table" and (depth or 0) < Sync.DEPTH then
        local out = {}
        for k, v in pairs(a) do out[k] = higher(v, b[k], (depth or 0) + 1) end
        for k, v in pairs(b) do if out[k] == nil then out[k] = copy(v) end end
        return out
    end
    if a == nil then return copy(b) end
    return copy(a)
end

--- Two devices' boards put together: every finished puzzle of both in the
--- history, the higher totals, every achievement; of a game going on on
--- both, `first`'s.
function Sync.mergeGames(first, second, history_max)
    local out = {}
    out.enabled = first.enabled
    if out.enabled == nil then out.enabled = second.enabled end
    for _i, k in ipairs({ "bingo", "mosaic", "mancala", "wordtiles", "mahjong", "hangman", "battleship", "wordguess", "groups", "hive", "square", "pattern", "triangles" }) do out[k] = copy(first[k] ~= nil and first[k] or second[k]) end
    out.play = {}
    for kind, set in pairs(type(second.play) == "table" and second.play or {}) do out.play[kind] = copy(set) end
    for kind, set in pairs(type(first.play) == "table" and first.play or {}) do out.play[kind] = copy(set) end
    if next(out.play) == nil and first.play == nil and second.play == nil then out.play = nil end
    local seen, history = {}, {}
    for _i, list in ipairs({ first.history, second.history }) do
        for _j, e in ipairs(type(list) == "table" and list or {}) do
            local id = type(e) == "table" and (tostring(e.t) .. ":" .. tostring(e.k)) or nil
            if id and not seen[id] then seen[id] = true; history[#history + 1] = copy(e) end
        end
    end
    table.sort(history, function(a, b)
        local ta, tb = tonumber(a.t) or 0, tonumber(b.t) or 0
        if ta ~= tb then return ta > tb end -- (newest first, as the board keeps it)
        return tostring(a.k) < tostring(b.k)
    end)
    for i = #history, (history_max or 200) + 1, -1 do history[i] = nil end
    out.history = history
    out.stats = higher(type(first.stats) == "table" and first.stats or {}, type(second.stats) == "table" and second.stats or {})
    out.unlocked = {}
    for _i, list in ipairs({ first.unlocked, second.unlocked }) do
        for id, at in pairs(type(list) == "table" and list or {}) do
            local have = out.unlocked[id]
            if have == nil or (type(at) == "number" and type(have) == "number" and at < have) then out.unlocked[id] = at end
        end
    end
    return out
end

Sync.SECTIONS.games = {
    name = "the game board",
    get = function(plugin)
        if not board() or type(plugin.store.games) ~= "table" then return nil end
        local st, out = plugin.store.games, {}
        for _i, k in ipairs(GAME_KEYS) do out[k] = st[k] end
        return out
    end,
    apply = function(plugin, value)
        -- never under a game that's open: only from Home (or the Downloads tab) with nothing over it
        local ok, idle = pcall(function() return require("gzreader_update").idlePlace() end)
        if not ok or not idle then return false end
        local st = board().store(plugin)
        for _i, k in ipairs(GAME_KEYS) do st[k] = copy(value[k]) end
        board().store(plugin) -- (the tables it expects are there again)
        -- (a puzzle finished on the hub's Play tab comes with its totals but not its achievements: they're won here)
        local ok_u, new = pcall(board().unlock, plugin)
        if ok_u and type(new) == "table" and #new > 0 then Log.info("hub: game board:", #new, "achievement(s) from the totals taken") end
        return true
    end,
    merge = function(_plugin, mine, theirs, never)
        -- a device new to the hub picks up the games going on there; after that, the ones played here stand
        local B = board()
        if never then return Sync.mergeGames(theirs, mine, B and B.HISTORY_MAX), false end
        return Sync.mergeGames(mine, theirs, B and B.HISTORY_MAX), false
    end,
}

---------------------------------------------------------------- the wallpaper and sleep screen

Sync.SECTIONS.wallpaper = {
    name = "the wallpaper and sleep screen",
    get = function(plugin) return require("gzreader_wallsync").get(plugin) end,
    apply = function(plugin, value) return require("gzreader_wallsync").apply(plugin, value) end,
    -- a device new to the hub takes the hub's (chosen on another of the person's Kindles, or on the hub's page); after
    -- that, a change made here stands
    merge = function(_plugin, mine, theirs, never)
        if never then return theirs, true end
        return mine, false
    end,
    -- (each check-in: a picture of the hub's waited for, the sleep screen's pictures)
    tick = function(plugin) require("gzreader_wallsync").tick(plugin) end,
}

---------------------------------------------------------------- the check-in's part

--- What a check-in says: { [key] = { rev, value? } }, or nil when there's
--- nothing to keep the same.
function Sync.report(plugin, st)
    st.sync = type(st.sync) == "table" and st.sync or {}
    local body, sent = {}, {}
    for _i, key in ipairs(Sync.ORDER) do
        local ok, value = pcall(Sync.SECTIONS[key].get, plugin)
        if ok and type(value) == "table" then
            local rec = type(st.sync[key]) == "table" and st.sync[key] or {}
            local sum = Sync.digest(value)
            sent[key] = sum
            if rec.rev == nil or sum ~= rec.seen then
                body[key] = { rev = rec.rev or 0, value = { v = 1, data = Sync.pack(value) } }
            else
                body[key] = { rev = rec.rev }
            end
        end
    end
    Sync.sent = sent
    return next(body) and body or nil
end

--- The hub's answer, applied. Returns the keys that were changed here.
function Sync.apply(plugin, st, answer)
    local changed = {}
    local sent = Sync.sent or {}
    st.sync = type(st.sync) == "table" and st.sync or {}
    for _i, key in ipairs(Sync.ORDER) do
        local sec, a, was = Sync.SECTIONS[key], type(answer) == "table" and answer[key] or nil, sent[key]
        local rev = type(a) == "table" and tonumber(a.rev) or nil
        if rev and was then
            local rec = type(st.sync[key]) == "table" and st.sync[key] or {}
            st.sync[key] = rec
            local ok, mine = pcall(sec.get, plugin)
            if a.refused then
                if not rec.refused then Log.warn("hub: " .. sec.name .. " wasn't taken by the hub (too big)") end
                rec.refused = true
            elseif not ok or type(mine) ~= "table" or Sync.digest(mine) ~= was then
                -- (changed here while the check-in was on its way: it goes with the next one)
                rec.refused = nil
            elseif type(a.value) ~= "table" then
                if rev > 0 then rec.rev, rec.seen, rec.refused = rev, was, nil end
            else
                local theirs = type(a.value.data) == "table" and Sync.unpack(a.value.data) or nil
                if type(theirs) == "table" then
                    local target, level = theirs, true
                    if a.conflict then target, level = sec.merge(plugin, mine, theirs, rec.rev == nil) end
                    local done_ok, done = pcall(sec.apply, plugin, target)
                    if done_ok and done ~= false then
                        local got_ok, now = pcall(sec.get, plugin)
                        rec.rev, rec.refused = rev, nil
                        -- (put together from two: what's here now is newer than the hub's, and goes with the next check-in)
                        rec.seen = level and got_ok and Sync.digest(now) or "merged"
                        changed[#changed + 1] = key
                        Log.info("hub: " .. sec.name .. (a.conflict and " put together with the hub's" or " taken from the hub"))
                    end
                end
            end
        end
    end
    for _i, key in ipairs(Sync.ORDER) do
        if Sync.SECTIONS[key].tick and sent[key] then pcall(Sync.SECTIONS[key].tick, plugin) end
    end
    return changed
end

--- The board's totals for the hub's Games page: { [game] = { played = n } }.
--- The Monday of time t's week, YYYY-MM-DD (the weeks the hub's leaderboard counts by).
function Sync.weekOf(t)
    local d = os.date("*t", t)
    local back = (d.wday + 5) % 7
    return os.date("%Y-%m-%d", os.time({ year = d.year, month = d.month, day = d.day - back, hour = 12 }))
end

--- The game totals a check-in sends, for the hub's leaderboard: for each game,
--- { played (all told), week (its Monday) and wk (finished that week), month
--- and mo, best (the fastest, in seconds) }; and "all": the same for every
--- game, with run (days running), best_run, trophies, and hide = 1 when
--- you'd rather not be on the leaderboard (Settings → Game board). Numbers
--- only, from the board's history and counts. nil before any game.
function Sync.gameStats(plugin, now)
    local games = type(plugin.store.games) == "table" and plugin.store.games or nil
    local stats = games and type(games.stats) == "table" and games.stats or nil
    local counts = stats and stats.counts
    if type(counts) ~= "table" then return nil end
    now = now or os.time()
    local week, month = Sync.weekOf(now), os.date("%Y-%m", now)
    local out = {}
    local function good(kind) return type(kind) == "string" and kind:match("^[a-z0-9_-]+$") and #kind <= 24 and kind ~= "all" end
    for kind, n in pairs(counts) do
        if good(kind) and type(n) == "number" then out[kind] = { played = n, week = week, wk = 0, month = month, mo = 0 } end
    end
    local all = { played = tonumber(stats.total) or 0, week = week, wk = 0, month = month, mo = 0 }
    for _i, h in ipairs(type(games.history) == "table" and games.history or {}) do
        local t, k = tonumber(h.t), h.k
        local row = good(k) and out[k]
        if t and row then
            if Sync.weekOf(t) == week then row.wk = row.wk + 1; all.wk = all.wk + 1 end
            if os.date("%Y-%m", t) == month then row.mo = row.mo + 1; all.mo = all.mo + 1 end
            local d = tonumber(h.d)
            if d and d > 0 and (not row.best or d < row.best) then row.best = math.floor(d) end
        end
    end
    local ok, Board = pcall(require, "gzreader_gameboard")
    if ok then
        local days = type(stats.days) == "table" and stats.days or {}
        all.run = Board.streak(days, os.date("%Y-%m-%d", now))
        all.best_run = Board.bestRun(days)
        local n = 0
        for _id in pairs(type(games.unlocked) == "table" and games.unlocked or {}) do n = n + 1 end
        all.trophies = n
    end
    if games.leaderboard_off then all.hide = 1 end
    out.all = all
    return out
end

return Sync
