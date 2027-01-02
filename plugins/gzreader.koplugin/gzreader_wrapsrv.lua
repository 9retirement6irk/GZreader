--[[--
Reading Wrapped from the book server: the year's slides (ZenOS's
common/reading_wrapped.lua) counted from what BookOrbit or Grimmory has from
every device (a phone, the web reader, other Kindles), not only from this
Kindle's statistics.

What each server gives (only this user's own numbers, with the sign-in
GZreader already has):

  BookOrbit  koreader/plugin/catalog/dashboard (the e-reader sign-in):
               minutes read on each day of the past year, the books finished
               this year (with authors and series)
             user-statistics/session-timeline, one week a call, with its API key
             (Settings → Book server → API key; without one, the slides that
             need it come from this Kindle):
               every reading session (book, start, length): the year's time per
               book and per hour of the day
  Grimmory   user-stats/reading/... (its "access user stats" permission):
               book-timeline (time per book), heatmap (sessions per day),
               peak-hours (time per hour), completion-timeline is not needed
  both       the details of the dozen books read most (authors, genres, series),
             and their covers (gzreader_covers.lua, as the Grimmory tab has them)

Kept in store.wrapped_server = { server, user, year, at, ... } and asked for
again after an hour, when Wrapped opens and Wi-Fi is on (never turning it on).
W.merge puts it into the numbers Wrapped reads from this Kindle (StatsDB.
queryWrapped's): what the server has replaces them, the rest stays (pages
turned and the most highlighted book are only ever this Kindle's).

Written from the servers' routes and field names; none of their code is here.
]]

local Log = require("gzreader_log")

local W = { TTL = 3600, DETAILS = 12, FINISHED = 12 }

---------------------------------------------------------------- dates

local function ymd(t) return os.date("%Y-%m-%d", t) end

local function dayTime(key, add)
    local y, m, d = tostring(key or ""):match("^(%d+)%-(%d+)%-(%d+)")
    if not y then return nil end
    return os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d) + (add or 0), hour = 12 }
end

local function epoch(iso)
    local ok, Recent = pcall(require, "gzreader_serverrecent")
    return ok and Recent.epoch(iso) or nil
end

--- How many ISO weeks ISO year `y` has (52 or 53).
function W.isoWeeks(y)
    local jan1 = os.date("*t", os.time{ year = y, month = 1, day = 1, hour = 12 }).wday -- Sunday 1
    local leap = (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
    return (jan1 == 5 or (leap and jan1 == 4)) and 53 or 52
end

---------------------------------------------------------------- the records

--- From days ({ { date, duration } } ascending, only days read): the biggest day, the best
--- month (most time), the longest run of days and where it starts and ends.
function W.records(days)
    local out = { reading_days = 0, longest_streak = 0 }
    local months, run, run_start, prev = {}, 0, nil, nil
    for _i, d in ipairs(days) do
        out.reading_days = out.reading_days + 1
        if (d.duration or 0) > 0 and (not out.best_day or d.duration > out.best_day.duration) then out.best_day = d end
        local key = d.date:sub(1, 7)
        local m = months[key]
        if not m then
            m = { month = key, duration = 0, days = 0 }
            months[key] = m
        end
        m.duration, m.days = m.duration + (d.duration or 0), m.days + 1
        local t = dayTime(d.date)
        run = (t and prev and math.floor((t - prev) / 86400 + 0.5) == 1) and run + 1 or 1
        if run == 1 then run_start = d.date end
        if run > out.longest_streak then out.longest_streak, out.streak_start, out.streak_end = run, run_start, d.date end
        prev = t
    end
    for _k, m in pairs(months) do
        local best = out.best_month
        local better = not best or m.duration > best.duration or (m.duration == best.duration and m.days > best.days)
            or (m.duration == best.duration and m.days == best.days and m.month < best.month)
        if better then out.best_month = m end
    end
    return out
end

--- BookOrbit's minutes per day (oldest first, the last one today) as the days of `year` read.
function W.daysFromMinutes(start, minutes, year)
    local days = {}
    local first = dayTime(start)
    if not first or type(minutes) ~= "table" then return days end
    for i, m in ipairs(minutes) do
        m = math.floor(tonumber(m) or 0)
        if m > 0 then
            local t = os.time{ year = tonumber(os.date("%Y", first)), month = tonumber(os.date("%m", first)),
                day = tonumber(os.date("%d", first)) + i - 1, hour = 12 }
            if tonumber(os.date("%Y", t)) == year then days[#days + 1] = { date = ymd(t), duration = m * 60 } end
        end
    end
    return days
end

---------------------------------------------------------------- a book's details

local function str(v) return type(v) == "string" and v ~= "" and v or nil end

local function names(list)
    local out = {}
    for _i, v in ipairs(type(list) == "table" and list or {}) do
        local name = type(v) == "table" and str(v.name) or str(v)
        if name then out[#out + 1] = name end
    end
    return out
end

--- authors, genres and series of a book from the server's own record of it.
function W.details(server, rec)
    if type(rec) ~= "table" then return {} end
    if server == "bookorbit" then
        return { authors = names(rec.authors), genres = names(rec.genres), series = str(rec.seriesName),
            series_index = tonumber(rec.seriesIndex) or (type(rec.seriesIndex) == "table" and tonumber(rec.seriesIndex.value)) or nil }
    end
    local m = type(rec.metadata) == "table" and rec.metadata or rec
    return { authors = names(m.authors), genres = names(m.categories), series = str(m.seriesName),
        series_index = tonumber(m.seriesNumber) }
end

---------------------------------------------------------------- asking (in the background process)

local function sorted(books)
    local list = {}
    for _id, b in pairs(books) do list[#list + 1] = b end
    table.sort(list, function(a, b)
        if a.duration ~= b.duration then return a.duration > b.duration end
        return tostring(a.title) < tostring(b.title)
    end)
    return list
end

local function addDetails(out, get)
    for i, b in ipairs(out.books or {}) do
        if i > W.DETAILS then break end
        local d = get(b.id)
        if d then
            b.authors, b.genres, b.series, b.series_index = d.authors, d.genres, d.series, d.series_index
        end
    end
end

--- BookOrbit's sessions of the weeks of `year` ({ items } per week) as books and hours.
function W.fromSessions(weeks, year)
    local books, hours, seen = {}, {}, {}
    for h = 1, 24 do hours[h] = 0 end
    for _w, week in ipairs(weeks) do
        for _i, s in ipairs(type(week) == "table" and type(week.items) == "table" and week.items or {}) do
            local t = type(s) == "table" and epoch(s.startedAt)
            local secs = math.max(0, math.floor(tonumber(s.durationSeconds) or 0))
            local key = tostring(s.sessionId or "") .. "@" .. tostring(s.startedAt)
            if t and secs > 0 and not seen[key] and tonumber(os.date("%Y", t)) == year and tonumber(s.bookId) then
                seen[key] = true
                local id = tostring(s.bookId)
                local b = books[id]
                if not b then
                    b = { id = id, title = str(s.bookTitle) or "?", duration = 0 }
                    books[id] = b
                end
                b.duration = b.duration + secs
                local h = tonumber(os.date("%H", t)) + 1
                hours[h] = hours[h] + secs
            end
        end
    end
    return sorted(books), hours
end

function W.fetchBookOrbit(api, year, now)
    now = now or os.time()
    local out = { server = "bookorbit", year = year }
    local dash = api:readingDashboard()
    if type(dash) == "table" then
        local ry = type(dash.readingYear) == "table" and dash.readingYear or nil
        if ry then
            out.days = W.daysFromMinutes(ry.startDate, ry.minutes, year)
            local total = 0
            for _i, d in ipairs(out.days) do total = total + d.duration end
            out.duration = total
        end
        -- (this local year's: only when that's the year Wrapped is for)
        if type(dash.finishedThisYear) == "table" and tonumber(os.date("%Y", now)) == year then
            local done = {}
            for i, b in ipairs(dash.finishedThisYear) do
                if i > W.FINISHED then break end
                if type(b) == "table" and tonumber(b.id) then
                    done[#done + 1] = { id = tostring(b.id), title = str(b.title) or "?", authors = names(b.authors),
                        series = str(b.seriesName) }
                end
            end
            out.finished, out.finished_count = done, #dash.finishedThisYear
        end
    end
    -- every session of the year, a week at a time (the API key's; without it, none)
    if type(api.hasApiKey) == "function" and api:hasApiKey() then
        local isoWeek = require("gzreader_grimstats").isoWeekOfYear
        local last_week, last_year
        local today = os.date("*t", now)
        if today.year == year and not (today.month == 12 and today.day >= 29) then
            last_week, last_year = isoWeek(now), year
        else
            last_week, last_year = 1, year + 1 -- (the 29th to the 31st of December can be in next year's first week)
        end
        local weeks, refused = {}, nil
        local y, w = year, 1
        -- When January starts before ISO week 1, BookOrbit files those days
        -- in the previous year's final week. fromSessions filters out December.
        if isoWeek(os.time{ year = year, month = 1, day = 1, hour = 12 }) == 0 then
            y, w = year - 1, W.isoWeeks(year - 1)
        end
        while y < last_year or (y == last_year and w <= last_week) do
            local code, data, err = api:keyCall("GET", string.format("/api/v1/user-statistics/session-timeline?year=%d&week=%d", y, w),
                { timeouts = { 8, 20 } })
            if code == 200 and type(data) == "table" then
                weeks[#weeks + 1] = data
            else
                refused = err or ("http_" .. tostring(code))
                break
            end
            w = w + 1
            if w > W.isoWeeks(y) then y, w = y + 1, 1 end
        end
        if refused then
            out.sessions_error = refused
        else
            out.books, out.hours = W.fromSessions(weeks, year)
            out.books_count = #out.books
        end
    end
    addDetails(out, function(id)
        local code, rec = api:call("GET", "/api/v1/koreader/plugin/catalog/books/" .. tostring(id), { timeouts = { 8, 15 } })
        return code == 200 and W.details("bookorbit", rec) or nil
    end)
    return out
end

function W.fetchGrimmory(api, year)
    local out = { server = "grimmory", year = year }
    local function get(path)
        local code, data = api:call("GET", "/api/v1/user-stats/reading/" .. path, { timeouts = { 8, 20 } })
        if code == 200 then return data end
        return nil, code
    end
    local timeline, code = get("book-timeline?year=" .. year)
    if type(timeline) ~= "table" then
        return { error = code == 403 and "permission" or ("http_" .. tostring(code)) }
    end
    local books, finished, total = {}, {}, 0
    for _i, r in ipairs(timeline) do
        local secs = type(r) == "table" and math.floor(tonumber(r.totalDurationSeconds) or 0) or 0
        if secs > 0 and tonumber(r.bookId) then
            local id = tostring(r.bookId)
            books[id] = { id = id, title = str(r.title) or "?", duration = secs }
            total = total + secs
            if r.readStatus == "READ" and tostring(r.lastSessionDate or ""):sub(1, 4) == tostring(year) then
                finished[#finished + 1] = { id = id, title = str(r.title) or "?", on = tostring(r.lastSessionDate) }
            end
        end
    end
    out.books = sorted(books)
    out.books_count, out.duration = #out.books, total
    table.sort(finished, function(a, b) return a.on > b.on end)
    out.finished_count = #finished
    for i = #finished, W.FINISHED + 1, -1 do finished[i] = nil end
    out.finished = finished
    -- the days read (Grimmory counts sessions a day, not their time)
    local heat = get("heatmap?year=" .. year)
    if type(heat) == "table" then
        local days = {}
        for _i, r in ipairs(heat) do
            if type(r) == "table" and type(r.date) == "string" and (tonumber(r.count) or 0) > 0 and r.date:sub(1, 4) == tostring(year) then
                days[#days + 1] = { date = r.date:sub(1, 10), sessions = tonumber(r.count) }
            end
        end
        table.sort(days, function(a, b) return a.date < b.date end)
        out.day_list = days
    end
    local peak = get("peak-hours?year=" .. year)
    if type(peak) == "table" then
        local hours = {}
        for h = 1, 24 do hours[h] = 0 end
        for _i, r in ipairs(peak) do
            local h = type(r) == "table" and tonumber(r.hourOfDay)
            if h and h >= 0 and h <= 23 then hours[h + 1] = hours[h + 1] + math.max(0, math.floor(tonumber(r.totalDurationSeconds) or 0)) end
        end
        out.hours = hours
    end
    addDetails(out, function(id)
        local rec = api:getBook(id)
        return rec and W.details("grimmory", rec) or nil
    end)
    for _i, f in ipairs(out.finished) do -- (the authors of the finished ones that are among those)
        for _j, b in ipairs(out.books) do
            if b.id == f.id and b.authors then f.authors, f.series = b.authors, b.series end
        end
    end
    return out
end

function W.fetchFor(api, server, year, now)
    if server == "bookorbit" then return W.fetchBookOrbit(api, year, now) end
    return W.fetchGrimmory(api, year)
end

---------------------------------------------------------------- kept, and asked for

local function server(plugin)
    return type(plugin.backend) == "function" and plugin:backend() == "bookorbit" and "bookorbit" or "grimmory"
end

local function serverName(name) return name == "bookorbit" and "BookOrbit" or "Grimmory" end

--- The year kept for this server, this user and `year`, or nil.
function W.kept(plugin, year)
    local k = type(plugin) == "table" and type(plugin.store) == "table" and plugin.store.wrapped_server
    if type(k) ~= "table" or k.error or k.server ~= server(plugin) or k.year ~= year
            or k.user ~= tostring(plugin.store.username or "") then
        return nil
    end
    return k
end

local function coverIds(k)
    local wanted, seen = {}, {}
    local function add(id)
        if id and not seen[id] then
            seen[id] = true
            wanted[#wanted + 1] = { id = id }
        end
    end
    for i, b in ipairs(k.books or {}) do if i <= W.DETAILS then add(b.id) end end
    for _i, b in ipairs(k.finished or {}) do add(b.id) end
    return wanted
end

--- Ask the server for `year` when what's kept is over an hour old, and Wi-Fi is on and
--- someone is signed in; then fetch the covers of its books. on_done() always comes, once
--- (straight away when there's nothing to ask).
function W.refresh(plugin, year, on_done)
    local done = false
    local function finish()
        if done then return end
        done = true
        on_done()
    end
    if not (plugin and plugin.api and plugin.api:isPaired()) or plugin.api.offline then return finish() end
    local kept = W.kept(plugin, year)
    if kept and os.time() - (tonumber(kept.at) or 0) < W.TTL then return finish() end
    local ok_net, Net = pcall(require, "gzreader_net")
    if not (ok_net and Net.connected()) then return finish() end
    local name = server(plugin)
    local now = os.time()
    require("gzreader_async").run(plugin.api, function(api) return W.fetchFor(api, name, year, now) end, function(res)
        if type(res) ~= "table" then
            Log.info("Reading Wrapped:", serverName(name), "not reached")
            return finish()
        end
        if res.error then
            Log.warn("Reading Wrapped:", serverName(name), res.error == "permission"
                and "this user may not see reading statistics (Grimmory: user settings → permissions)" or res.error)
            return finish()
        end
        res.at, res.user = os.time(), tostring(plugin.store.username or "")
        plugin.store.wrapped_server = res
        plugin:save()
        Log.info("Reading Wrapped:", serverName(name), year, ":", res.books_count or "no", "books,",
            math.floor((res.duration or 0) / 60), "min", res.sessions_error and ("(sessions: " .. tostring(res.sessions_error) .. ")") or "")
        local ok_c, Covers = pcall(require, "gzreader_covers")
        if not ok_c then return finish() end
        local started = Covers.fetch(plugin, coverIds(res), function() finish() end)
        if not started then return finish() end
        -- (covers that take long: the slides go on without them)
        require("ui/uimanager"):scheduleIn(20, finish)
    end, "reading wrapped", { nice = true })
end

---------------------------------------------------------------- into Wrapped's numbers

local function coverFile(id)
    local ok, Covers = pcall(require, "gzreader_covers")
    if ok and Covers.state(id) == "have" then return Covers.path(id) end
end

local function wrappedBook(plugin, b)
    local path = type(plugin.localPathFor) == "function" and plugin:localPathFor(b.id) or nil
    return {
        id = "server:" .. tostring(b.id), title = b.title or "?", authors = table.concat(b.authors or {}, "\n"),
        series = b.series and (b.series .. (b.series_index and (" #" .. tostring(b.series_index)) or "")) or "",
        keywords = table.concat(b.genres or {}, "\n"), duration = b.duration or 0, pages = 0, annotations = 0,
        path = path, cover_file = not path and coverFile(b.id) or nil, server_title = b.title,
    }
end

--- Put the kept year into `data` (StatsDB.queryWrapped's numbers for `data.year`). `groups`:
--- StatsDB's way of adding up authors, series and genres from books. Returns whether
--- anything from the server went in; data.server then names it.
function W.merge(plugin, data, groups)
    local k = W.kept(plugin, data.year)
    if not k then return false end
    local used = false
    data.kindle = { pages = data.pages, top_books = data.top_books, duration = data.duration }
    if type(k.days) == "table" and #k.days > 0 then
        data.days = {}
        for i, d in ipairs(k.days) do data.days[i] = { date = d.date, duration = d.duration, pages = 0, books = {} } end
        local r = W.records(data.days)
        data.reading_days, data.longest_streak, data.streak_start, data.streak_end = r.reading_days, r.longest_streak, r.streak_start, r.streak_end
        data.best_day = r.best_day and { date = r.best_day.date, duration = r.best_day.duration, books = {} } or nil
        data.best_month = r.best_month and { month = r.best_month.month, duration = r.best_month.duration, days = r.best_month.days } or nil
        data.days_from_server = true
        used = true
    elseif type(k.day_list) == "table" and #k.day_list > 0 then
        -- (Grimmory: which days, not how long: the streak and the month read most often)
        local days = {}
        for i, d in ipairs(k.day_list) do days[i] = { date = d.date, duration = 0 } end
        local r = W.records(days)
        data.reading_days, data.longest_streak, data.streak_start, data.streak_end = r.reading_days, r.longest_streak, r.streak_start, r.streak_end
        data.best_month = r.best_month and { month = r.best_month.month, duration = 0, days = r.best_month.days } or nil
        used = true
    end
    if (tonumber(k.duration) or 0) > 0 then
        data.duration = k.duration
        used = true
    end
    if type(k.books) == "table" and #k.books > 0 then
        local books = {}
        for i, b in ipairs(k.books) do books[i] = wrappedBook(plugin, b) end
        data.top_books, data.books = books, tonumber(k.books_count) or #books
        if groups then
            -- (from the dozen read most: the ones whose authors and genres were asked for)
            local known = {}
            for i = 1, math.min(#books, W.DETAILS) do known[i] = books[i] end
            data.authors, data.series, data.genres = groups(known)
        end
        data.lists_from_server = true
        used = true
    else
        -- (the books are this Kindle's: their shares are of this Kindle's time)
        data.share_of = data.kindle.duration
    end
    if type(k.hours) == "table" then
        local hours, any = {}, false
        for h = 1, 24 do
            local s = tonumber(k.hours[h]) or 0
            if s > 0 then hours[h - 1], any = s, true end
        end
        if any then
            data.hours, data.hour_books = hours, nil
            used = true
        end
    end
    if type(k.finished) == "table" and #k.finished > 0 then
        local done = {}
        for i, b in ipairs(k.finished) do
            local path = type(plugin.localPathFor) == "function" and plugin:localPathFor(b.id) or nil
            done[i] = { file = path, title = b.title, authors = table.concat(b.authors or {}, "\n"),
                cover_file = not path and coverFile(b.id) or nil }
        end
        data.finished = done
        used = true
    end
    if used then data.server = serverName(k.server) end
    return used
end

--- For Wrapped (main.lua hands these to ZenOS): before the slides, ask the server; then the merge.
function W.hooks(plugin)
    return {
        prepare = function(year, on_done)
            local ok = pcall(W.refresh, plugin, year, on_done)
            if not ok then on_done() end
        end,
        merge = function(data, groups) return W.merge(plugin, data, groups) end,
        name = function() return serverName(server(plugin)) end,
        signed_in = function() return plugin.api and plugin.api:isPaired() and not plugin.api.offline or false end,
    }
end

return W
