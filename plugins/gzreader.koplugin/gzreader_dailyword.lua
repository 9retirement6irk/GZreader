--[[--
Today's word: Five Letters with the word your hub sets for the day, the
same for everyone on it (the owner, 2026-12-16: "a new mode for five words
to have a word set from the hub daily for all users to play").

The hub chooses a word a day (hub/gzhub/daily.py) and says which day it is
(its own: a new word at the hub's midnight). This Kindle asks for it
(GET /api/v1/daily/wordguess → { day, word, tries, results, me }), plays it
on Five Letters' own screen with today's game lent to it
(gzreader_gameslot.lua: your own game of Five Letters stays as it was), and
when it's over says how it went (POST { day, tries, won }): the guesses it
took, or that the word wasn't found. Everyone sees who has played and in
how many guesses; nobody's guesses leave their Kindle.

Always six guesses, whatever Difficulty says: the same game for everyone.
A game finished while the hub can't be reached is sent the next time
today's word is opened (the hub takes yesterday's too).

Kept: store.games.wordguess.daily = { day, played, wins, run, best_run,
game = { answer, guesses, over, won }, pending = { day, tries, won } (a
result still to send) }. With the hub out of reach, a game of the Kindle's
own today is carried on.

The log has the day's state in numbers only: never the word or a guess.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end
local function G() return require("gzreader_wordguess") end

local Daily = { PATH = "/api/v1/daily/wordguess", TRIES = 6 }

local function say(text, timeout) UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout or 5 }) end
local function save(plugin) if plugin.saveSoon then plugin:saveSoon() else plugin:save() end end

--- This Kindle's own day, written as the hub writes one.
function Daily.today() return os.date("%Y-%m-%d") end

--- A day as the hub writes it.
function Daily.isDay(day) return type(day) == "string" and day:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil end

--- A word as the hub sends it, as the game keeps one ("CRANE"); nil when it isn't five letters.
function Daily.cleanWord(word)
    if type(word) ~= "string" then return nil end
    word = word:upper()
    if #word ~= G().LENGTH or not word:match("^[A-Z]+$") then return nil end
    return word
end

--- What's kept of today's word (may be an older day's, or nothing: nil).
function Daily.kept(plugin)
    local m = Board().store(plugin).wordguess
    local d = type(m) == "table" and m.daily or nil
    if type(d) ~= "table" or not Daily.isDay(d.day) or type(d.game) ~= "table" or not Daily.cleanWord(d.game.answer)
        or type(d.game.guesses) ~= "table" then return nil end
    return d
end

--- Today's game for `day` and `word` (from the hub): the kept one when it's that day's and that word's, else a new
--- one in its place (a result still to send is carried over). Returns the kept table, and true when it's new.
function Daily.take(plugin, day, word)
    local games = Board().store(plugin)
    games.wordguess = type(games.wordguess) == "table" and games.wordguess or {}
    local m = games.wordguess
    local d = Daily.kept(plugin)
    if d and d.day == day and d.game.answer == word then return d, false end
    local fresh = { day = day, played = (d and tonumber(d.played) or 0) + 1, wins = d and tonumber(d.wins) or 0,
        run = d and tonumber(d.run) or nil, best_run = d and tonumber(d.best_run) or nil,
        game = { answer = word, guesses = {} }, pending = d and d.pending or nil }
    m.daily = fresh
    save(plugin)
    return fresh, true
end

--- A game that's over, as the hub is told: { day, tries, won }.
function Daily.resultOf(d)
    local k = d.game
    if not k.over then return nil end
    return { day = d.day, tries = math.max(1, math.min(Daily.TRIES, #k.guesses)), won = k.won == true }
end

--- "4 of 6", "not found".
function Daily.scoreText(r, tries)
    if r.won then return T(_("%1 of %2"), r.tries, tries or Daily.TRIES) end
    return _("not found")
end

--- Who has played today, in words: a line each (you as "You"), or that nobody has.
function Daily.resultsText(results, me, tries)
    local lines = {}
    for _i, r in ipairs(type(results) == "table" and results or {}) do
        if type(r) == "table" and tonumber(r.tries) then
            local name = tonumber(r.id) == tonumber(me) and _("You") or tostring(r.name or _("Someone"))
            lines[#lines + 1] = name .. " · " .. Daily.scoreText({ won = r.won == true, tries = tonumber(r.tries) }, tries)
        end
    end
    if #lines == 0 then return _("Nobody has played today's word yet.") end
    return table.concat(lines, "\n")
end

--- Show who has played today (`data`: the hub's answer with results and me).
function Daily.showResults(data, title)
    UIManager:show(require("ui/widget/textviewer"):new{
        title = title or _("Today's word"),
        text = Daily.resultsText(data.results, data.me, data.tries) .. "\n\n" .. _("One word a day, the same for everyone on your hub. A new one at the hub's midnight."),
        justified = false,
    })
end

--- Send a result that's waiting (kept.pending). cb(ok, data).
function Daily.send(plugin, d, cb)
    local p = d.pending
    if type(p) ~= "table" or not Daily.isDay(p.day) then return cb and cb(false) end
    HG().request(plugin, "POST", Daily.PATH, { day = p.day, tries = p.tries, won = p.won == true }, function(code, data)
        -- (taken, or a day the hub no longer takes: either way it's not sent again)
        if code == 200 or code == 409 or code == 400 then
            if d.pending == p then d.pending = nil end
            save(plugin)
            Log.info("today's word: a result sent, code", tostring(code))
            return cb and cb(code == 200, type(data) == "table" and data or {})
        end
        Log.info("today's word: the result couldn't be sent yet, code", tostring(code))
        if cb then cb(false) end
    end)
end

--- Today's game moved: when it's over, its result goes to the hub and who's played is shown.
function Daily.moved(plugin, d)
    if d.told or not d.game.over then return end
    d.told = true
    d.pending = Daily.resultOf(d)
    save(plugin)
    Daily.send(plugin, d, function(ok, data)
        if ok and type(data.results) == "table" then
            return Daily.showResults({ results = data.results, me = data.me, tries = Daily.TRIES }, _("Today's word: everyone so far"))
        end
        say(_("Your result goes to your hub when the Kindle can reach it."))
    end)
    return true
end

--- Play `d` on Five Letters' screen.
function Daily.play(plugin, d, on_close)
    d.told = d.game.over == true or nil
    local page = require("gzreader_gameslot").open(plugin, "wordguess", d, {
        label = _("Today's word"),
        deal_text = _("Today's word is one a day, the same for everyone on your hub. A new one comes at the hub's midnight. New game from the game board plays your own."),
        on_move = function() Daily.moved(plugin, d) end,
        on_close = function()
            d.told = nil
            save(plugin)
            if on_close then pcall(on_close) end
        end,
    })
    if not page then
        d.told = nil
        return say(_("Close the game that's open first."))
    end
    if not d.game.over and #d.game.guesses == 0 then
        page.note = _("Today's word: the same for everyone on your hub.")
    end
    return page
end

--- Open today's word: ask the hub for it, then play it (or, played already, see it and who else has played).
function Daily.open(plugin, on_close)
    HG().request(plugin, "GET", Daily.PATH, nil, function(code, data)
        local word = code == 200 and type(data) == "table" and Daily.cleanWord(data.word) or nil
        if word and Daily.isDay(data.day) then
            local d, fresh = Daily.take(plugin, data.day, word)
            Log.info("today's word: opened,", fresh and "new" or "kept", "guesses", #d.game.guesses, "played by", type(data.results) == "table" and #data.results or 0)
            if d.pending then Daily.send(plugin, d) end
            local page = Daily.play(plugin, d, on_close)
            if page and d.game.over then Daily.showResults(data) end
            return page
        end
        -- the hub out of reach: the Kindle's own today carries on
        local d = Daily.kept(plugin)
        if d and d.day == Daily.today() then
            Log.info("today's word: the hub can't be reached, the kept game, code", tostring(code))
            return Daily.play(plugin, d, on_close)
        end
        if code == 404 then return say(_("Your hub needs updating for Today's word.")) end
        say(_("Today's word comes from your hub, which can't be reached right now."))
    end)
end

return Daily
