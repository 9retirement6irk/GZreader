-- Reading Wrapped from the book server (gzreader_wrapsrv.lua) and ZenOS's slides with it
-- (common/reading_wrapped.lua): the year's numbers from BookOrbit or Grimmory, merged with
-- this Kindle's, and the slides that come out.
--   luajit wrapped_server_test.lua <zenos.koplugin> <gzreader.koplugin>
local ZEN = arg[1] or "../../../plugins/zenos.koplugin"
local GZ = arg[2] or "../../../plugins/gzreader.koplugin"
package.path = GZ .. "/?.lua;" .. ZEN .. "/?.lua;" .. package.path

local pass, fail = 0, 0
local function check(ok, what)
    if ok then pass = pass + 1; print("  ok   " .. what) else fail = fail + 1; print("  FAIL " .. what) end
end

-- what the two modules need, and nothing more
local logged = {}
local function stub(name, value) package.loaded[name] = value end
stub("gettext", function(s) return s end)
stub("ffi/util", { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end })
stub("datetime", {
    secondsToClockDuration = function(_f, secs) return string.format("%dh%02dm", math.floor(secs / 3600), math.floor(secs % 3600 / 60)) end,
    longMonthTranslation = {}, shortMonthTranslation = {},
})
stub("common/plugin_root", "/zen")
stub("common/utils", { resolveIcon = function(_dir, name) return name end })
stub("logger", { warn = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end, info = function() end })
stub("gzreader_log", { info = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end,
    warn = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end })
stub("gzreader_serverrecent", { epoch = function(iso)
    local y, mo, d, h, mi = tostring(iso):match("^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+)")
    if not y then return nil end
    -- (as UTC, then to this machine's time: the test reads hours back with os.date)
    local t = os.time{ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi) }
    local utc_offset = os.time() - os.time(os.date("!*t"))
    return t + utc_offset
end })
local covers_have = {}
stub("gzreader_covers", {
    state = function(id) return covers_have[tostring(id)] and "have" or "missing" end,
    path = function(id) return "/covers/" .. tostring(id) .. ".jpg" end,
})
local scheduled = {}
local shown = {}
stub("ui/uimanager", {
    scheduleIn = function(_s, secs, fn) scheduled[#scheduled + 1] = { secs = secs, fn = fn } end,
    show = function(_s, w) shown[#shown + 1] = w end,
    close = function(_s, w) shown[#shown + 1] = { closed = w } end,
    nextTick = function(_s, fn) fn() end,
})
stub("ui/widget/infomessage", { new = function(_s, o) o.info = true; return o end })
stub("common/ui/wrapped_screen", { new = function(_s, o) o.screen = true; return o end })
stub("device", { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } })
local rendered = {}
stub("ui/renderimage", {
    renderImageFile = function(_s, file)
        rendered[#rendered + 1] = file
        return { getWidth = function() return 250 end, getHeight = function() return 350 end, free = function() end, file = file }
    end,
    scaleBlitBuffer = function(_s, bb, w, h) return { getWidth = function() return w end, getHeight = function() return h end, scaled_from = bb } end,
})
stub("config/manager", { get = function() return {} end })

local W = dofile(GZ .. "/gzreader_wrapsrv.lua")
local Wrapped = dofile(ZEN .. "/common/reading_wrapped.lua")

print("the records from a list of days")
do
    local r = W.records{
        { date = "2026-01-30", duration = 600 }, { date = "2026-01-31", duration = 3000 }, { date = "2026-02-01", duration = 60 },
        { date = "2026-02-02", duration = 60 }, { date = "2026-03-10", duration = 7200 },
    }
    check(r.reading_days == 5 and r.longest_streak == 4 and r.streak_start == "2026-01-30" and r.streak_end == "2026-02-02",
        "the longest run of days crosses a month's end (30 January to 2 February)")
    check(r.best_day.date == "2026-03-10" and r.best_month.month == "2026-03" and r.best_month.duration == 7200,
        "the biggest day and the month read longest")
    local g = W.records{ { date = "2026-04-01", duration = 0 }, { date = "2026-04-02", duration = 0 }, { date = "2026-05-09", duration = 0 } }
    check(g.best_day == nil and g.best_month.month == "2026-04" and g.best_month.days == 2 and g.longest_streak == 2,
        "days without times (Grimmory's): no biggest day, the month read most often")
    check(W.records({}).reading_days == 0 and W.records({}).best_month == nil, "no days: nothing")
end

print("BookOrbit's minutes per day, the ISO weeks, a book's details")
do
    -- 2025-12-30 … 2026-01-02: only 2026's days, only days read
    local days = W.daysFromMinutes("2025-12-30", { 10, 20, 0, 30 }, 2026)
    check(#days == 1 and days[1].date == "2026-01-02" and days[1].duration == 1800, "only the year's days, and only those read")
    days = W.daysFromMinutes("2026-02-27", { 1, 2, 3 }, 2026)
    check(#days == 3 and days[3].date == "2026-03-01", "the days counted on across a month's end")
    check(#W.daysFromMinutes(nil, { 1 }, 2026) == 0 and #W.daysFromMinutes("2026-01-01", "x", 2026) == 0, "nothing usable: no days")
    check(W.isoWeeks(2026) == 53 and W.isoWeeks(2025) == 52 and W.isoWeeks(2020) == 53 and W.isoWeeks(2027) == 52,
        "52 or 53 ISO weeks (2026 and 2020 have 53)")
    local bo = W.details("bookorbit", { authors = { "Mara Quill", "" }, genres = { "Fantasy" }, seriesName = "Tides", seriesIndex = 2 })
    check(bo.authors[1] == "Mara Quill" and #bo.authors == 1 and bo.genres[1] == "Fantasy" and bo.series == "Tides" and bo.series_index == 2,
        "BookOrbit's record: authors, genres, series")
    local gr = W.details("grimmory", { metadata = { authors = { "A" }, categories = { "Mystery", "Crime" }, seriesName = "S", seriesNumber = 3 } })
    check(gr.authors[1] == "A" and gr.genres[2] == "Crime" and gr.series == "S" and gr.series_index == 3, "Grimmory's record: authors, categories, series")
    check(next(W.details("grimmory", nil)) == nil, "no record: nothing")
end

print("BookOrbit: the dashboard, the sessions a week at a time, the details")
local function bookorbit_api(opts)
    opts = opts or {}
    local api = { calls = {} }
    function api.readingDashboard()
        return { readingYear = { startDate = "2026-01-01", minutes = { 30, 0, 45, 60, 0, 0, 120 } },
            finishedThisYear = { { id = 7, title = "Low Tide", authors = { "Mara Quill" }, seriesName = "Tides" }, { id = 8, title = "Glass", authors = {} } } }
    end
    function api.hasApiKey() return opts.key ~= false end
    function api.keyCall(_s, method, path)
        api.calls[#api.calls + 1] = path
        if opts.refuse then return 403, { errorCode = "API_KEY_ROUTE_FORBIDDEN" }, "forbidden" end
        local y, w = path:match("year=(%d+)&week=(%d+)")
        y, w = tonumber(y), tonumber(w)
        local items = {}
        if y == 2026 and w == 53 then
            items = { { sessionId = 5, bookId = 7, bookTitle = "Low Tide", startedAt = "2026-12-30T12:00:00Z", durationSeconds = 600 },
                { sessionId = 6, bookId = 7, bookTitle = "Low Tide", startedAt = "2027-01-02T12:00:00Z", durationSeconds = 900 } }
        elseif y == 2026 and w == 2 then
            items = { { sessionId = 1, bookId = 7, bookTitle = "Low Tide", startedAt = "2026-01-06T21:00:00Z", durationSeconds = 3600 },
                { sessionId = 2, bookId = 9, bookTitle = "Atlas", startedAt = "2026-01-08T07:30:00Z", durationSeconds = 600 } }
        elseif y == 2026 and w == 1 then -- (the first week starts in December 2025: that day isn't this year's)
            items = { { sessionId = 3, bookId = 9, bookTitle = "Atlas", startedAt = "2025-12-29T12:00:00Z", durationSeconds = 9999 },
                { sessionId = 4, bookId = 7, bookTitle = "Low Tide", startedAt = "2026-01-02T21:10:00Z", durationSeconds = 1200 } }
        elseif y == 2026 and w == 3 then -- (the same session twice: counted once)
            items = { { sessionId = 4, bookId = 7, bookTitle = "Low Tide", startedAt = "2026-01-02T21:10:00Z", durationSeconds = 1200 } }
        end
        return 200, { year = y, week = w, items = items }
    end
    function api.call(_s, method, path)
        api.calls[#api.calls + 1] = path
        local id = path:match("/catalog/books/(%d+)$")
        if id == "7" then return 200, { authors = { "Mara Quill" }, genres = { "Fantasy", "Sea" }, seriesName = "Tides", seriesIndex = 1 } end
        if id == "9" then return 200, { authors = { "Ivo Brand" }, genres = { "Travel" } } end
        return 404
    end
    return api
end
do
    local now = os.time{ year = 2026, month = 2, day = 3, hour = 12 }
    local api = bookorbit_api()
    local res = W.fetchBookOrbit(api, 2026, now)
    check(#res.days == 4 and res.duration == (30 + 45 + 60 + 120) * 60, "the days read and their time, from the dashboard")
    check(res.finished_count == 2 and res.finished[1].id == "7" and res.finished[1].authors[1] == "Mara Quill", "the books finished this year")
    local weeks = 0
    for _i, p in ipairs(api.calls) do if p:find("session-timeline", 1, true) then weeks = weeks + 1 end end
    check(weeks == 6 and api.calls[1]:find("year=2026&week=1", 1, true), "every week of the year so far asked for, one call each (" .. weeks .. ")")
    check(res.books_count == 2 and res.books[1].id == "7" and res.books[1].duration == 4800 and res.books[2].duration == 600,
        "time per book: last year's day left out, a session seen twice counted once")
    local h21 = tonumber(os.date("%H", require("gzreader_serverrecent").epoch("2026-01-06T21:00:00Z"))) + 1
    check(res.hours[h21] >= 3600, "time per hour of the day, in this Kindle's time")
    check(res.books[1].authors[1] == "Mara Quill" and res.books[1].genres[2] == "Sea" and res.books[1].series == "Tides"
        and res.books[2].authors[1] == "Ivo Brand", "the details of the books read most")
    local refused = W.fetchBookOrbit(bookorbit_api{ refuse = true }, 2026, now)
    check(refused.books == nil and refused.sessions_error and #refused.days == 4, "the sessions refused: no books, the days still there")
    local nokey_api = bookorbit_api{ key = false }
    local nokey = W.fetchBookOrbit(nokey_api, 2026, now)
    check(nokey.books == nil and #nokey_api.calls == 0 and nokey.duration > 0, "no API key: the dashboard only, nothing else asked")
    local late = bookorbit_api()
    W.fetchBookOrbit(late, 2026, os.time{ year = 2026, month = 12, day = 30, hour = 12 })
    local n_late = 0
    for _i, p in ipairs(late.calls) do if p:find("session-timeline", 1, true) then n_late = n_late + 1 end end
    check(n_late == 54 and late.calls[n_late]:find("year=2027&week=1", 1, true),
        "at the year's end: all 53 weeks, and next year's first (it can hold 29 to 31 December)")
    for _, day in ipairs({ 3, 4 }) do
        local early = bookorbit_api()
        local jan = W.fetchBookOrbit(early, 2027, os.time{ year = 2027, month = 1, day = day, hour = 12 })
        local weeks_seen = {}
        for _, path in ipairs(early.calls) do
            local week = path:match("session%-timeline%?(.+)")
            if week then weeks_seen[#weeks_seen + 1] = week end
        end
        local want = "year=2026&week=53" .. (day == 4 and ",year=2027&week=1" or "")
        check(table.concat(weeks_seen, ",") == want and jan.books_count == 1 and jan.books[1].duration == 900,
            "January " .. day .. ": ask for the overlapping week once and count only this year's session")
    end
    local last = W.fetchBookOrbit(bookorbit_api(), 2025, now)
    check(last.finished == nil and #last.days == 0, "last year's Wrapped: this year's finished books and days aren't last year's")
end

print("Grimmory: time per book, the days read, time per hour, the details")
local function grimmory_api(perm)
    local api = { calls = {} }
    function api.call(_s, method, path)
        api.calls[#api.calls + 1] = path
        if perm == false then return 403 end
        local what = path:match("/reading/([%w%-]+)")
        if what == "book-timeline" then
            return 200, { { bookId = 2, title = "Book 02", totalDurationSeconds = 7200, readStatus = "READ", lastSessionDate = "2026-11-02" },
                { bookId = 3, title = "Book 03", totalDurationSeconds = 1800, readStatus = "READING", lastSessionDate = "2026-11-03" },
                { bookId = 5, title = "Book 05", totalDurationSeconds = 0 } }
        elseif what == "heatmap" then
            return 200, { { date = "2026-11-01", count = 2 }, { date = "2026-11-02", count = 1 }, { date = "2026-11-03", count = 0 } }
        elseif what == "peak-hours" then
            return 200, { { hourOfDay = 22, sessionCount = 3, totalDurationSeconds = 5400 }, { hourOfDay = 7, totalDurationSeconds = 600 } }
        end
        return 404
    end
    function api.getBook(_s, id)
        if tostring(id) == "2" then return { metadata = { authors = { "Author 2" }, categories = { "Mystery" }, seriesName = "Saga", seriesNumber = 1 } } end
        return { metadata = { authors = { "Author 3" }, categories = { "Fantasy" } } }
    end
    return api
end
do
    local res = W.fetchGrimmory(grimmory_api(), 2026)
    check(res.books_count == 2 and res.duration == 9000 and res.books[1].id == "2" and res.books[1].authors[1] == "Author 2",
        "time per book (none without time), with the authors")
    check(res.finished_count == 1 and res.finished[1].id == "2" and res.finished[1].authors[1] == "Author 2", "the books finished this year")
    check(#res.day_list == 2 and res.day_list[2].date == "2026-11-02" and res.hours[23] == 5400 and res.hours[8] == 600,
        "the days read and the time per hour")
    local denied = W.fetchGrimmory(grimmory_api(false), 2026)
    check(denied.error == "permission", "no permission to see statistics: said so")
end

print("into this Kindle's numbers")
local function kindle_data()
    return {
        year = 2026, pages = 900, duration = 3600, books = 1,
        top_books = { { id = 1, title = "Pocket Book", authors = "Local Author", series = "", keywords = "", duration = 3600, pages = 900,
            annotations = 4, path = "/books/pocket.epub" } },
        authors = { { name = "Local Author", duration = 3600, books = 1 } }, series = {}, genres = {},
        days = { { date = "2026-01-02", duration = 3600, pages = 900, books = { [1] = 3600 } } },
        hours = { [9] = 3600 }, hour_books = { [9] = { [1] = 3600 } },
        longest_streak = 1, reading_days = 1, best_day = { date = "2026-01-02", duration = 3600, pages = 900, books = { [1] = 3600 } },
        best_month = { month = "2026-01", pages = 900, duration = 3600 },
        most_annotated = { id = 1, title = "Pocket Book", authors = "Local Author", annotations = 4, path = "/books/pocket.epub" },
    }
end
local function groups(books)
    local by, list = {}, {}
    for _i, b in ipairs(books) do
        for name in (b.authors or ""):gmatch("[^\n]+") do
            if not by[name] then by[name] = { name = name, duration = 0, books = 0 }; list[#list + 1] = by[name] end
            by[name].duration, by[name].books = by[name].duration + b.duration, by[name].books + 1
        end
    end
    table.sort(list, function(a, b) return a.duration > b.duration end)
    return list, {}, {}
end
local plugin = { store = { username = "will" }, backend = function() return "bookorbit" end,
    localPathFor = function(_s, id) return tostring(id) == "7" and "/books/low-tide.epub" or nil end }
do
    local now = os.time{ year = 2026, month = 2, day = 3, hour = 12 }
    local srv = W.fetchBookOrbit(bookorbit_api(), 2026, now)
    srv.at, srv.user = os.time(), "will"
    plugin.store.wrapped_server = srv
    covers_have["9"] = true
    check(W.kept(plugin, 2026) == srv and W.kept(plugin, 2025) == nil, "kept for the year it's for")
    plugin.store.username = "someone"
    check(W.kept(plugin, 2026) == nil, "…and for the user it's for")
    plugin.store.username = "will"
    plugin.backend = function() return "grimmory" end
    check(W.kept(plugin, 2026) == nil, "…and the server")
    plugin.backend = function() return "bookorbit" end

    local data = kindle_data()
    check(W.merge(plugin, data, groups) == true and data.server == "BookOrbit", "merged, and says from where")
    check(data.duration == srv.duration and data.books == 2 and data.top_books[1].title == "Low Tide" and data.top_books[1].path == "/books/low-tide.epub"
        and data.top_books[2].path == nil and data.top_books[2].cover_file == "/covers/9.jpg",
        "the server's time and books; a book on this Kindle by its file, one that isn't by the cover the server sent")
    check(data.top_books[1].authors == "Mara Quill" and data.top_books[1].series == "Tides #1" and data.top_books[1].keywords == "Fantasy\nSea",
        "a book's authors, series and genres as Wrapped reads them")
    check(data.authors[1].name == "Mara Quill" and data.pages == 900 and data.kindle.top_books[1].title == "Pocket Book"
        and data.most_annotated.title == "Pocket Book", "the authors from the server's books; pages and highlights stay this Kindle's")
    check(data.days_from_server and #data.days == 4 and data.best_day.date == "2026-01-07" and data.best_day.pages == nil
        and data.best_month.month == "2026-01" and data.longest_streak == 2, "the days, the biggest day and the streak from the server")
    check(data.hour_books == nil and next(data.hours) ~= nil and data.finished[1].file == "/books/low-tide.epub" and data.finished[2].title == "Glass",
        "the hours and the finished books from the server")

    -- without the API key: the books are this Kindle's, and so are their shares
    local nokey = W.fetchBookOrbit(bookorbit_api{ key = false }, 2026, now)
    nokey.at, nokey.user = os.time(), "will"
    plugin.store.wrapped_server = nokey
    local d2 = kindle_data()
    W.merge(plugin, d2, groups)
    check(d2.duration == nokey.duration and d2.top_books[1].title == "Pocket Book" and d2.share_of == 3600,
        "no API key: every device's time, this Kindle's books (their shares of this Kindle's time)")

    -- Grimmory: no times a day
    local g = W.fetchGrimmory(grimmory_api(), 2026)
    g.at, g.user = os.time(), "will"
    plugin.store.wrapped_server = g
    plugin.backend = function() return "grimmory" end
    local d3 = kindle_data()
    W.merge(plugin, d3, groups)
    check(d3.server == "Grimmory" and d3.duration == 9000 and d3.reading_days == 2 and d3.best_month.days == 2 and d3.best_month.duration == 0
        and d3.best_day.pages == 900 and not d3.days_from_server, "Grimmory: the days read and the month read most often; the biggest day stays this Kindle's")
    plugin.store.wrapped_server = nil
    local d4 = kindle_data()
    check(W.merge(plugin, d4, groups) == false and d4.server == nil and d4.duration == 3600, "nothing kept: this Kindle's numbers as they were")
    plugin.backend = function() return "bookorbit" end
    plugin.store.wrapped_server = srv
end

print("the slides")
local function texts(pages)
    local out = {}
    for _i, p in ipairs(pages) do
        out[#out + 1] = table.concat({ p.title or "", p.stat or "", p.stat_label or "", p.name or "", p.description or "" }, " / ")
    end
    return out
end
local function find(list, text)
    for _i, t in ipairs(list) do if t:find(text, 1, true) then return t end end
end
do
    math.randomseed(1)
    local data = kindle_data()
    W.merge(plugin, data, groups)
    local pages = Wrapped.buildPages(data, data.finished)
    local t = texts(pages)
    check(find(t, "Every device's reading, from BookOrbit.") ~= nil, "the title slide says the numbers are every device's, from BookOrbit")
    local top_t = find(t, "Top book")
    check(find(t, "2 books read") ~= nil and top_t and top_t:find("Low Tide", 1, true) and top_t:find("1h20m of reading time", 1, true),
        "books read and the top book from the server")
    check(find(t, "900 pages turned / On this Kindle · Top: Pocket Book") ~= nil, "pages turned: this Kindle's, and it says so")
    check(find(t, "Most highlighted") and find(t, "4 highlights and notes · On this Kindle") ~= nil, "the most highlighted: this Kindle's, and it says so")
    local biggest = find(t, "Biggest day")
    check(biggest and biggest:find("2h00m", 1, true) and not biggest:find("pages", 1, true), "the biggest day: its time, no pages (the server has none)")
    check(find(t, "Best month / January") and find(t, "4h15m") ~= nil, "the best month by time")
    check(find(t, "Recently finished") and find(t, "Low Tide") ~= nil, "recently finished: the server's books")
    check(find(t, "Favorite author / Mara Quill") ~= nil, "the favourite author from the server's books")
    -- covers: a book on this Kindle from its file; one that isn't from the server's cover
    local finished
    for _i, p in ipairs(pages) do if p.title == "Recently finished" then finished = p end end
    package.loaded["bookinfomanager"] = { getBookInfo = function() return nil end }
    package.loaded["apps/reader/readerui"] = {}
    package.loaded["apps/filemanager/filemanagerbookinfo"] = { getCoverImage = function() return nil end }
    rendered = {}
    finished.load()
    check(#rendered == 0 and finished.name == "Low Tide", "a finished book on this Kindle: its cover from its file, never a picture")
    rendered = {}
    -- (straight to the loader: the rhythm slide with the year's top books)
    local rhythm
    for _i, pg in ipairs(pages) do if pg.title == "Reading rhythm" then rhythm = pg end end
    check(rhythm ~= nil, "the reading rhythm from the server's hours")
    rhythm.load()
    check(#rendered >= 1 and rendered[1] == "/covers/9.jpg" and rhythm.covers and rhythm.covers[1].w <= 300 and rhythm.covers[1].h <= 400,
        "covers from the server's pictures, at most half the screen")
    -- a year read only on other devices: no "0 pages turned"
    local none = kindle_data()
    none.pages, none.duration, none.top_books, none.most_annotated = 0, 0, {}, nil
    W.merge(plugin, none, groups)
    local t0 = texts(Wrapped.buildPages(none, none.finished))
    check(find(t0, "pages turned") == nil and find(t0, "2 books read") ~= nil, "nothing read on this Kindle: no pages-turned slide, the server's year still there")
end

print("opening: the server first, then the slides")
do
    stub("common/db_stats", { readingYear = function() return 2026 end, queryWrapped = kindle_data, wrappedGroups = groups })
    stub("common/db_library", { finishedIn = function() return {} end })
    local prepared, merged = {}, 0
    local hooks = {
        prepare = function(year, on_done) prepared[#prepared + 1] = { year = year, on_done = on_done } end,
        merge = function(data, g) merged = merged + 1; return W.merge(plugin, data, g) end,
        name = function() return "BookOrbit" end,
        signed_in = function() return true end,
    }
    rawset(_G, "__GZ_WRAPPED", function() return hooks end)
    shown, scheduled = {}, {}
    Wrapped.show()
    check(#prepared == 1 and prepared[1].year == 2026 and #shown == 0, "signed in: the server is asked before anything opens")
    scheduled[1].fn() -- (it takes a moment: a message says what's happening)
    check(#shown == 1 and shown[1].info and shown[1].text == "Getting your year from BookOrbit…", "a message while the server answers")
    prepared[1].on_done()
    check(#shown == 3 and shown[2].closed == shown[1] and shown[3].screen and shown[3].pages[1].description == "Every device's reading, from BookOrbit.",
        "then the message goes and the slides open, saying where the numbers are from")
    local deck = shown[3].fill()
    check(merged == 1 and texts(deck)[2]:find("2 books read", 1, true) ~= nil, "the slides read the server's year")
    -- quick: no message at all
    shown, scheduled, prepared = {}, {}, {}
    Wrapped.show()
    prepared[1].on_done()
    scheduled[1].fn()
    check(#shown == 1 and shown[1].screen, "an answer at once: no message, straight to the slides")
    -- signed out: as ZenOS has it
    hooks.signed_in = function() return false end
    shown, prepared = {}, {}
    Wrapped.show()
    check(#prepared == 0 and #shown == 1 and shown[1].screen and shown[1].pages[1].description == nil, "signed out: this Kindle's year, at once")
    rawset(_G, "__GZ_WRAPPED", nil)
    shown = {}
    Wrapped.show()
    local plain = shown[1].fill()
    check(texts(plain)[1]:find("Every device", 1, true) == nil and texts(plain)[2]:find("1 book read", 1, true) ~= nil,
        "without GZreader's hooks: ZenOS's Wrapped as it was")
end

print("asking: once an hour, only with Wi-Fi on and someone signed in")
do
    local ran = 0
    stub("gzreader_async", { run = function(api, fn, cb) ran = ran + 1; cb(fn(api)) end })
    local net = true
    stub("gzreader_net", { connected = function() return net end })
    local fetched = {}
    stub("gzreader_covers", {
        state = function() return "missing" end, path = function(id) return "/covers/" .. id .. ".jpg" end,
        fetch = function(_p, wanted, on_done) fetched = wanted; on_done(1); return true end,
    })
    local saved = 0
    local p = { store = { username = "will" }, backend = function() return "bookorbit" end, save = function() saved = saved + 1 end }
    p.api = bookorbit_api()
    p.api.isPaired = function() return true end
    local done = 0
    W.refresh(p, 2026, function() done = done + 1 end)
    check(ran == 1 and done == 1 and saved == 1 and W.kept(p, 2026) and W.kept(p, 2026).user == "will", "asked, kept, then on")
    check(#fetched >= 2 and fetched[1].id == "7", "the covers of its books fetched")
    for _i, s in ipairs(scheduled) do s.fn() end
    check(done == 1, "on comes only once (the covers' time limit after they came changes nothing)")
    W.refresh(p, 2026, function() done = done + 1 end)
    check(ran == 1 and done == 2, "within the hour: not asked again")
    p.store.wrapped_server.at = os.time() - 4000
    net = false
    W.refresh(p, 2026, function() done = done + 1 end)
    check(ran == 1 and done == 3, "Wi-Fi off: not asked (never turned on), the slides go on")
    net = true
    p.api.isPaired = function() return false end
    W.refresh(p, 2026, function() done = done + 1 end)
    check(ran == 1 and done == 4, "signed out: not asked")
    p.api.isPaired = function() return true end
    p.backend = function() return "grimmory" end
    p.api = grimmory_api(false)
    p.api.isPaired = function() return true end
    W.refresh(p, 2026, function() done = done + 1 end)
    check(ran == 2 and done == 5 and W.kept(p, 2026) == nil, "Grimmory says no: nothing kept, the slides go on")
    local log = table.concat(logged, "\n")
    check(log:find("may not see reading statistics", 1, true) ~= nil and not log:find("will", 1, true), "the log says why (and names nobody)")
end

print(("wrapped server: %d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
