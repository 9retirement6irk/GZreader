--[[--
Friends' reading, from BookOrbit's shared reading insights (gzreader_bookorbit.lua's
readers / openLook / readerInsights / mySharing / setMySharing): what the Friends tab
of the reading stats page shows (gzreader_friendsscreen.lua draws it).

Each BookOrbit account chooses whether its reading is private, shared as a summary or
detailed. Seeing anyone's needs BookOrbit's "View user activity" permission, and every
look is recorded by BookOrbit and shown to the person looked at. So:

- the list of friends is read from the accounts list, which records no look;
- a friend's numbers are fetched only when you open that friend, never in the
  background, and the same look is used again (for another period, the second page)
  until it runs out (15 minutes), so moving around one friend's page is one look;
- nothing about friends is kept on the Kindle: the looks and numbers live in memory
  until the page closes (Friends.forget).
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Friends = {
    PERIODS = { 7, 30, 90, 365 },
    DEFAULT_PERIOD = 30,
    looks = {},   -- friend id -> { session, level, expires } (memory only)
}

--- Is there a Friends tab: signed in to BookOrbit, with its API key?
function Friends.available(plugin)
    local api = plugin and plugin.api
    if not (api and type(plugin.backend) == "function" and plugin:backend() == "bookorbit") then return false end
    local ok, yes = pcall(function() return api:isPaired() and api.hasApiKey and api:hasApiKey() end)
    return ok and yes == true
end

--- Forget every look (the page closed).
function Friends.forget()
    Friends.looks = {}
end

--- A friend's shared reading for the last `days`: summary (and, `detailed`, the detail).
--- Opens a look only when there's none still open for them (one more if BookOrbit says it
--- ran out). Returns summary, detail (nil unless asked for and shared), or nil, err.
function Friends.fetch(plugin, id, days, detailed, now)
    local api = plugin.api
    local function look(fresh)
        local l = Friends.looks[id]
        if fresh or not l or (l.expires or 0) <= (now or os.time()) + 20 then
            local why
            l, why = api:openLook(id)
            if not l then return nil, why end
            Friends.looks[id] = l
            require("gzreader_log").info("friends: opened a look at account", tostring(id), "(" .. tostring(l.level) .. ")")
        end
        return l
    end
    local function get(what)
        local l, why = look(false)
        if not l then return nil, why end
        local data
        data, why = api:readerInsights(id, l, days, what)
        if not data and why == "bookorbit_friend_look_expired" then
            l, why = look(true)
            if not l then return nil, why end
            data, why = api:readerInsights(id, l, days, what)
        end
        return data, why
    end
    local summary, why = get("summary")
    if not summary then return nil, why end
    local detail
    if detailed and summary.sharingLevel == "detailed" then
        detail, why = get("detailed")
        if not detail and why ~= "bookorbit_friend_summary_only" then return nil, why end
    end
    return summary, detail
end

---------------------------------------------------------------- words

local GENRES = {
    science_fiction = _("Science fiction"), fantasy = _("Fantasy"), mystery_thriller = _("Mystery and thriller"),
    romance = _("Romance"), horror = _("Horror"), history_biography = _("History and biography"),
    science_technology = _("Science and technology"), business_economics = _("Business"),
    self_development = _("Self-help"), society_culture = _("Society and culture"),
    children_young_adult = _("Children and young adult"), comics_graphic_novels = _("Comics"), poetry = _("Poetry"), other = _("Other"),
}
local SOURCES = {
    web = _("Web reader"), ios = _("iPhone app"), watchos = _("Apple Watch"), android = _("Android app"),
    koreader = _("Kindle (GZreader)"), manual = _("Added by hand"), kobo = _("Kobo"), unknown = _("Other"),
}
local FORMATS = { M4B = _("Audiobook"), MP3 = _("Audiobook"), M4A = _("Audiobook"), UNKNOWN = _("Other") }

function Friends.genreName(id) return GENRES[id] or (type(id) == "string" and id ~= "" and id) or _("Other") end
function Friends.sourceName(id) return SOURCES[id] or _("Other") end
function Friends.formatName(id) return FORMATS[id] or (type(id) == "string" and id ~= "" and id) or _("Other") end

--- A length of time, short: "14 h 20", "45 min", "0 min".
function Friends.time(seconds)
    local mins = math.floor((tonumber(seconds) or 0) / 60 + 0.5)
    if mins < 60 then return T(_("%1 min"), mins) end
    return T(_("%1 h %2"), math.floor(mins / 60), string.format("%02d", mins % 60))
end

--- A period's name: "Last 7 days", "Last year".
function Friends.periodName(days)
    if days == 365 then return _("Last year") end
    return T(_("Last %1 days"), days)
end

function Friends.periodChip(days)
    if days == 365 then return _("Year") end
    return T(_("%1 d"), days)
end

---------------------------------------------------------------- what the page shows

local function dayKey(t) return os.date("%Y-%m-%d", t) end
local function noon(t) local d = os.date("*t", t); d.hour, d.min, d.sec = 12, 0, 0; return os.time(d) end
local WEEKDAYS = { _("Su"), _("Mo"), _("Tu"), _("We"), _("Th"), _("Fr"), _("Sa") }
local MONTHS = { _("J"), _("F"), _("M"), _("A"), _("M"), _("J"), _("J"), _("A"), _("S"), _("O"), _("N"), _("D") }

--- Shares of a distribution as rows { name, pct, seconds }, the biggest first: the first
--- `max` and the rest as "Other".
function Friends.shares(list, name_of, max)
    max = max or 4
    local rows, total = {}, 0
    for _i, it in ipairs(type(list) == "table" and list or {}) do
        local secs = tonumber(type(it) == "table" and it.readingSeconds) or 0
        if secs > 0 then
            local key = it.name or it.source
            rows[#rows + 1] = { name = name_of(key), seconds = secs }
            total = total + secs
        end
    end
    -- (two of one name, e.g. M4B and MP3 both "Audiobook": one row)
    local merged, at = {}, {}
    for _i, r in ipairs(rows) do
        if at[r.name] then at[r.name].seconds = at[r.name].seconds + r.seconds
        else at[r.name] = r; merged[#merged + 1] = r end
    end
    table.sort(merged, function(a, b) return a.seconds > b.seconds end)
    local out, rest = {}, 0
    for i, r in ipairs(merged) do
        if i < max or #merged == max then out[#out + 1] = r else rest = rest + r.seconds end
    end
    if rest > 0 then out[#out + 1] = { name = _("Other"), seconds = rest } end
    for _i, r in ipairs(out) do r.pct = total > 0 and math.floor(r.seconds * 100 / total + 0.5) or 0 end
    return out
end

--- The bars for a period, oldest first: { { value (seconds), label, today } }, and their
--- title. Up to 31 days: a bar a day; 90 days: a bar a week; a year: a bar a month.
function Friends.bars(trend, days, now)
    local by = {}
    for _i, t in ipairs(type(trend) == "table" and trend or {}) do
        if type(t) == "table" and type(t.day) == "string" then by[t.day:sub(1, 10)] = (by[t.day:sub(1, 10)] or 0) + (tonumber(t.readingSeconds) or 0) end
    end
    local today = noon(now or os.time())
    local out = {}
    if days <= 31 then
        for back = days - 1, 0, -1 do
            local t = today - back * 86400
            local label = ""
            if days <= 7 then label = WEEKDAYS[os.date("*t", t).wday]
            elseif back == days - 1 or back == 0 or back == math.floor((days - 1) / 2) then label = back == 0 and _("Today") or os.date("%d %b", t):gsub("^0", "") end
            out[#out + 1] = { value = by[dayKey(t)] or 0, label = label, today = back == 0 or nil }
        end
        return out, _("Every day")
    end
    if days <= 120 then
        local weeks = math.ceil(days / 7)
        for w = weeks - 1, 0, -1 do
            local sum = 0
            for d = 0, 6 do
                local back = w * 7 + d
                if back < days then sum = sum + (by[dayKey(today - back * 86400)] or 0) end
            end
            local label = ""
            if w == weeks - 1 then label = os.date("%d %b", today - (w * 7 + 6) * 86400):gsub("^0", "")
            elseif w == 0 then label = _("This week") end
            out[#out + 1] = { value = sum, label = label, today = w == 0 or nil }
        end
        return out, _("Every week")
    end
    local d = os.date("*t", today)
    for m = 11, 0, -1 do
        local year, month = d.year, d.month - m
        while month < 1 do month = month + 12; year = year - 1 end
        local sum = 0
        for key, secs in pairs(by) do
            local y, mo = key:match("^(%d+)%-(%d+)")
            if tonumber(y) == year and tonumber(mo) == month then sum = sum + secs end
        end
        out[#out + 1] = { value = sum, label = MONTHS[month], today = m == 0 or nil }
    end
    return out, _("Every month")
end

--- Everything the friend's first page shows, from BookOrbit's summary.
function Friends.view(summary, days, now)
    summary = type(summary) == "table" and summary or {}
    days = tonumber(summary.periodDays) or days or Friends.DEFAULT_PERIOD
    local bars, bars_title = Friends.bars(summary.trend, days, now)
    local busiest
    for _i, t in ipairs(type(summary.trend) == "table" and summary.trend or {}) do
        if type(t) == "table" and (not busiest or (tonumber(t.readingSeconds) or 0) > (tonumber(busiest.readingSeconds) or 0)) then busiest = t end
    end
    return {
        days = days,
        detailed = summary.sharingLevel == "detailed",
        time = Friends.time(summary.readingSeconds),
        active = tonumber(summary.activeDays) or 0,
        sessions = tonumber(summary.sessionsCount) or 0,
        started = tonumber(summary.booksStarted) or 0,
        finished = tonumber(summary.booksCompleted) or 0,
        bars = bars, bars_title = bars_title,
        busiest = busiest and (tonumber(busiest.readingSeconds) or 0) > 0 and {
            time = Friends.time(busiest.readingSeconds),
            day = (function()
                local y, m, d = tostring(busiest.day):match("^(%d+)%-(%d+)%-(%d+)")
                return y and (os.date("%A %d %b", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }):gsub(" 0", " ")) or nil
            end)(),
        } or nil,
        formats = Friends.shares(summary.formatDistribution, Friends.formatName),
        genres = Friends.shares(summary.genreDistribution, Friends.genreName),
        sources = Friends.shares(summary.sourceCoverage, Friends.sourceName),
    }
end

--- A book's status in words.
local STATUS = { reading = _("Reading"), read = _("Read"), finished = _("Read"), unread = _("Not started"), abandoned = _("Put down"),
    want_to_read = _("Wants to read"), paused = _("Paused"), dnf = _("Put down") }

--- The second page (a friend who shares detailed): sections { title, rows = { { text, right, note } } }.
function Friends.books(detail, now)
    detail = type(detail) == "table" and detail or {}
    local out = {}
    local function when(iso)
        local y, m, d = tostring(iso or ""):match("^(%d+)%-(%d+)%-(%d+)")
        if not y then return nil end
        local t = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }
        local days = math.floor((noon(now or os.time()) - t) / 86400 + 0.5)
        if days <= 0 then return _("today") end
        if days == 1 then return _("yesterday") end
        return (os.date("%d %b", t):gsub("^0", ""))
    end
    local function books(title, list, max)
        local rows = {}
        for _i, b in ipairs(type(list) == "table" and list or {}) do
            if type(b) == "table" and #rows < max then
                local st = type(b.status) == "string" and (STATUS[b.status:lower()] or b.status) or nil
                local last = when(b.lastReadAt)
                rows[#rows + 1] = { text = type(b.title) == "string" and b.title ~= "" and b.title or _("A book without a title"),
                    right = Friends.time(b.readingSeconds), note = st and last and T(_("%1 · last read %2"), st, last) or (last and T(_("Last read %1"), last)) or st }
            end
        end
        if #rows > 0 then out[#out + 1] = { title = title, rows = rows, books = true } end
    end
    local function ranked(title, list, name_of, max)
        local rows = {}
        for _i, r in ipairs(type(list) == "table" and list or {}) do
            if type(r) == "table" and type(r.name) == "string" and r.name ~= "" and #rows < max then
                rows[#rows + 1] = { text = name_of and name_of(r.name) or r.name, right = Friends.time(r.readingSeconds) }
            end
        end
        if #rows > 0 then out[#out + 1] = { title = title, rows = rows } end
    end
    books(_("Recently read"), detail.recentBooks, 4)
    books(_("Most read"), detail.topBooks, 3)
    ranked(_("Authors"), detail.topAuthors, nil, 3)
    ranked(_("Series"), detail.topSeries, nil, 3)
    ranked(_("Genres"), detail.topGenres, nil, 3)
    ranked(_("Narrators"), detail.topNarrators, nil, 3)
    return out
end

--- What each sharing level means, for your own setting.
Friends.LEVELS = {
    { id = "private", name = _("Private"), text = _("Nobody sees your reading. You can still see friends who share theirs.") },
    { id = "summary", name = _("Summary"), text = _("Your reading time, days read, sessions, books started and finished, a chart, formats, genres and the apps you read with. No book titles.") },
    { id = "detailed", name = _("Detailed"), text = _("The summary, and the books you read lately and most, your top authors, series, genres and narrators.") },
}

function Friends.levelName(id)
    for _i, l in ipairs(Friends.LEVELS) do if l.id == id then return l.name end end
    return "?"
end

return Friends
