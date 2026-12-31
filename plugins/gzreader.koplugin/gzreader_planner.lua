--[[--
Planner books: a planner of several to dozens of pages, linked as the Kindle
Scribe planners (Tidy Stack Studio's and others) are, that GZreader makes
itself as a PDF and writes on with the pen (gzreader_pdfmarkup: Write on
it, and its links). Chosen from the Paper window's Planners tab (Planner
books) when you make a new drawing: Create asks which year or month, makes
the PDF (gzreader_pdfwriter), puts it in a new note in Memos (tagged
#planner unless the hub sets other tags), and opens it to write on. Memos (the fork) shows it with its links
and your writing, as any PDF.

The books (each page drawn by GZreader; the sections are what such planners
have, not anyone's pictures):
- Year planner: the year at a glance (each month a link), a page a month
  (its weeks and days linked to their week), a page a week; tabs down the
  side for the year and each month.
- Daily planner: a month on a page (each day a link), then a page a day
  (priorities, schedule, to-do, notes, water); tabs for the month and its weeks.
- Focus planner (in the spirit of an ADHD planner): sections Today (the month
  and a calm page a day: just three things), Plan (a page a week, a priority
  matrix), Track (habits, mood), Ideas (brain dumps); a tab for each section.
- Monthly goals: theme, top 3 goals, action steps, key dates, habits, review;
  each page linked from a row at the top of every page.
- Budget: the year's overview (each month a link), a page a month (income,
  fixed bills, variable spending, savings and debt; planned and actual), a
  bill tracker.

Every planner is made in colour (each month or section its own): a colour
Kindle shows the colours, a grey Kindle shows them as greys, and Memos (where
the note goes) shows them in colour, whichever Kindle made it.
]]

local PdfWriter = require("gzreader_pdfwriter")
local T = require("ffi/util").template
local _ = require("gettext")

local Planner = {}

-- A Kindle Scribe's screen, 1860 × 2480 at 300 per inch, as points (the PDF's page).
Planner.W, Planner.H = 446.4, 595.2
local M = 24          -- the page's margin
local TAB_W = 30      -- the tabs down the right side
local R = Planner.W - TAB_W - 14 -- the content's right edge

Planner.MONTHS = { _("January"), _("February"), _("March"), _("April"), _("May"), _("June"), _("July"),
    _("August"), _("September"), _("October"), _("November"), _("December") }
Planner.DAYS = { _("Monday"), _("Tuesday"), _("Wednesday"), _("Thursday"), _("Friday"), _("Saturday"), _("Sunday") }

local C = {
    ink = { 0.12, 0.12, 0.12 }, grey = { 0.45, 0.45, 0.45 }, line = { 0.78, 0.78, 0.78 }, faint = { 0.9, 0.9, 0.9 },
    blue = { 0.18, 0.42, 0.84 }, green = { 0.18, 0.62, 0.34 }, coral = { 0.88, 0.34, 0.18 }, amber = { 0.91, 0.60, 0.11 },
    purple = { 0.54, 0.33, 0.80 }, teal = { 0.08, 0.58, 0.55 }, pink = { 0.85, 0.27, 0.48 }, white = { 1, 1, 1 },
}
Planner.COLOURS = C
-- each month its colour (as the Colorsoft planners have them)
local MONTH_C = { C.blue, C.purple, C.green, C.teal, C.amber, C.coral, C.pink, C.blue, C.amber, C.coral, C.purple, C.teal }

--- `c` made lighter: `t` of the colour, the rest white.
local function tint(c, t) return { 1 - (1 - c[1]) * t, 1 - (1 - c[2]) * t, 1 - (1 - c[3]) * t } end
Planner.tint = tint

-- ------------------------------------------------------------ dates

local function noon(y, m, d) return os.time{ year = y, month = m, day = d, hour = 12 } end
--- Days in month `m` of year `y`.
function Planner.daysIn(y, m) return os.date("*t", os.time{ year = y, month = m + 1, day = 0, hour = 12 }).day end
--- 1 (Monday) to 7 (Sunday) for that date.
function Planner.weekday(y, m, d) return (os.date("*t", noon(y, m, d)).wday + 5) % 7 + 1 end
local function ymd(t) local d = os.date("*t", t); return d.year, d.month, d.day end
local function short(y, m, d) return T("%1 %2", d, Planner.MONTHS[m]:sub(1, 3)) end
--- The Mondays (times at noon) of the weeks that have a day in year `y`.
function Planner.weeksOf(y)
    local first = noon(y, 1, 1)
    local t = first - (Planner.weekday(y, 1, 1) - 1) * 86400
    local out = {}
    while true do
        local yy = ymd(t)
        if yy > y then break end
        out[#out + 1] = t
        t = noon(ymd(t + 7 * 86400 + 3600))
    end
    return out
end

-- ------------------------------------------------------------ drawing a page

local P = {} -- (the drawing helpers: P.header(doc, p, …))

--- The page's top: a small line over it (`kicker`), the title, a coloured rule under it; `right`: text at the right.
function P.header(doc, p, kicker, title, c, right)
    if kicker then doc:text(p, M, 34, kicker:upper(), { size = 7.5, bold = true, color = c }) end
    doc:text(p, M, 58, title, { size = 22, bold = true, color = c, width = R - M - 90 })
    if right then doc:text(p, R - 150, 58, right, { size = 10, color = C.grey, align = "right", width = 150 }) end
    doc:rect(p, M, 66, R - M, 2.2, { fill = c })
end

--- Tabs down the right side: `tabs` { label, page, colour }, the `on`th shown as open.
function P.tabs(doc, p, tabs, on)
    local top, bottom = M, Planner.H - M
    local h = math.min(46, (bottom - top) / #tabs)
    for i, t in ipairs(tabs) do
        local y = top + (i - 1) * h
        local here = i == on
        local c = t.colour or C.blue
        doc:rect(p, Planner.W - TAB_W, y + 1, TAB_W, h - 2, { fill = here and c or tint(c, 0.28) })
        local label = t.label
        if #label <= 3 then
            doc:text(p, Planner.W - TAB_W, y + h / 2 + 3, label, { size = 8, bold = true, align = "center", width = TAB_W,
                color = here and C.white or C.ink })
        else
            doc:text(p, Planner.W - TAB_W / 2 + 3, y + h - 4, label, { size = 8, bold = true, up = true, align = "center", width = h - 8,
                color = here and C.white or C.ink })
        end
        if t.page then doc:link(p, Planner.W - TAB_W, y, TAB_W, h, t.page) end
    end
end

--- A box with its name in small capitals at its top left.
function P.box(doc, p, x, y, w, h, label, c, o)
    o = o or {}
    doc:rect(p, x, y, w, h, { stroke = tint(c, 0.55), width = 0.8, fill = o.fill and tint(c, 0.08) or nil, dash = o.dash })
    if label then doc:text(p, x + 6, y + 11, label:upper(), { size = 6.5, bold = true, color = c, width = w - 12 }) end
end

--- Ruled lines across (x, y) w × h, `gap` apart, below a box's label.
function P.lines(doc, p, x, y, w, h, gap, from)
    local yy = y + (from or 18)
    while yy < y + h - 4 do
        doc:line(p, x + 6, yy, x + w - 6, yy, C.line, 0.4)
        yy = yy + gap
    end
end

--- A checkbox, `s` points, at (x, y).
function P.check(doc, p, x, y, s, c) doc:rect(p, x, y, s, s, { stroke = c, width = 0.9 }) end

--- A month as a grid at (x, y) w × h: its day numbers; `day_page(d)` (optional) links each day;
--- `week_page(d)` (optional) links each row (its Monday's date). `small`: a little one, on an index.
function P.month(doc, p, x, y, w, h, yy, mm, c, o)
    o = o or {}
    local head = o.small and 10 or 16
    local cols = 7
    local cw = w / cols
    local n = Planner.daysIn(yy, mm)
    local first = Planner.weekday(yy, mm, 1)
    local rows = math.ceil((first - 1 + n) / 7)
    local rh = (h - head) / (o.small and 6 or rows)
    for i, d in ipairs(Planner.DAYS) do
        doc:text(p, x + (i - 1) * cw, y + head - (o.small and 3 or 5), o.small and d:sub(1, 1) or d:sub(1, 3):upper(),
            { size = o.small and 5.5 or 7, bold = true, color = c, align = "center", width = cw })
    end
    for d = 1, n do
        local k = first - 1 + d - 1
        local r, col = math.floor(k / 7), k % 7
        local cx, cy = x + col * cw, y + head + r * rh
        if o.small then
            doc:text(p, cx, cy + rh - 2, tostring(d), { size = 6, color = C.ink, align = "center", width = cw })
        else
            doc:rect(p, cx, cy, cw, rh, { stroke = tint(c, 0.45), width = 0.5 })
            doc:text(p, cx + 4, cy + 11, tostring(d), { size = 9, bold = true, color = C.ink })
            if o.day_page then doc:link(p, cx, cy, cw, rh, o.day_page(d)) end
        end
    end
    if o.week_page and not o.small then
        for r = 0, rows - 1 do
            local d = math.max(1, r * 7 - (first - 1) + 1)
            local target = o.week_page(d)
            if target then
                doc:text(p, x - 20, y + head + r * rh + 12, "W", { size = 7, bold = true, color = c, align = "center", width = 18 })
                doc:link(p, x - 20, y + head + r * rh, 18, rh, target)
            end
        end
    end
end

--- Arrows to the page before and after (when there are), at the top right.
function P.turns(doc, p, prev, nxt, c)
    if prev then
        doc:text(p, R - 96, 34, "\u{2039} " .. _("Back"), { size = 8.5, bold = true, color = c, align = "right", width = 44 })
        doc:link(p, R - 100, 22, 50, 18, prev)
    end
    if nxt then
        doc:text(p, R - 44, 34, _("Next") .. " \u{203A}", { size = 8.5, bold = true, color = c, align = "right", width = 44 })
        doc:link(p, R - 46, 22, 48, 18, nxt)
    end
end

-- ------------------------------------------------------------ the books

Planner.BOOKS = {}
local function book(b) Planner.BOOKS[#Planner.BOOKS + 1] = b; Planner.BOOKS[b.id] = b end
Planner.P = P -- (the drawing helpers, for the single pages: gzreader_plannerpages.lua)
--- Adds a planner (a book, or a single page: gzreader_plannerpages.lua) once.
function Planner.addBook(b) if not Planner.BOOKS[b.id] then book(b) end end
--- The single pages added to the books (once).
function Planner.loadPages()
    if Planner.pages_loaded then return end
    Planner.pages_loaded = true
    local ok, Pages = pcall(require, "gzreader_plannerpages")
    if ok and type(Pages) == "table" and Pages.register then Pages.register() end
end

-- Year planner: the year, a page a month, a page a week
book{ id = "year", label = _("Year planner"), group = "year", colour = C.blue,
    choices = function(now)
        local y = now.year
        return { { label = tostring(y), arg = y }, { label = tostring(y + 1), arg = y + 1 } }
    end,
    title = function(y) return T(_("Year planner %1"), y) end,
    build = function(doc, y)
        local weeks = Planner.weeksOf(y)
        local INDEX, MONTH1, WEEK1 = 1, 2, 14
        local function weekPage(t) -- the week holding time t
            for i, w in ipairs(weeks) do if t >= w - 43200 and t < w + 7 * 86400 - 43200 then return WEEK1 + i - 1 end end
        end
        local tabs = { { label = _("Year"), page = INDEX, colour = C.ink } }
        for m = 1, 12 do tabs[#tabs + 1] = { label = Planner.MONTHS[m]:sub(1, 3), page = MONTH1 + m - 1, colour = MONTH_C[m] } end
        -- the year at a glance
        local p = doc:page()
        P.header(doc, p, _("Year at a glance"), tostring(y), C.ink)
        P.tabs(doc, p, tabs, 1)
        local gw, gh = (R - M - 20) / 3, (Planner.H - 100 - M) / 4
        for m = 1, 12 do
            local col, row = (m - 1) % 3, math.floor((m - 1) / 3)
            local x, yy = M + col * (gw + 10), 86 + row * gh
            doc:text(p, x, yy + 10, Planner.MONTHS[m], { size = 10, bold = true, color = MONTH_C[m] })
            P.month(doc, p, x, yy + 14, gw, gh - 22, y, m, MONTH_C[m], { small = true })
            doc:link(p, x, yy, gw, gh - 6, MONTH1 + m - 1)
        end
        -- the months
        for m = 1, 12 do
            p = doc:page()
            local c = MONTH_C[m]
            P.header(doc, p, tostring(y), Planner.MONTHS[m], c)
            P.tabs(doc, p, tabs, m + 1)
            P.month(doc, p, M + 20, 80, R - M - 20, 330, y, m, c,
                { day_page = function(d) return weekPage(noon(y, m, d)) end, week_page = function(d) return weekPage(noon(y, m, d)) end })
            P.box(doc, p, M, 422, (R - M) / 2 - 5, Planner.H - 422 - M, _("Goals"), c)
            P.lines(doc, p, M, 422, (R - M) / 2 - 5, Planner.H - 422 - M, 18)
            P.box(doc, p, M + (R - M) / 2 + 5, 422, (R - M) / 2 - 5, Planner.H - 422 - M, _("Notes"), c)
            P.lines(doc, p, M + (R - M) / 2 + 5, 422, (R - M) / 2 - 5, Planner.H - 422 - M, 18)
        end
        -- the weeks
        for i, w in ipairs(weeks) do
            p = doc:page()
            local thursday = w + 3 * 86400
            local tm = select(2, ymd(thursday))
            local c = MONTH_C[tm]
            local y1, m1, d1 = ymd(w)
            local y2, m2, d2 = ymd(w + 6 * 86400)
            P.header(doc, p, T(_("Week %1"), os.date("%V", thursday):gsub("^0", "")), T("%1 \u{2013} %2", short(y1, m1, d1), short(y2, m2, d2)), c)
            P.turns(doc, p, i > 1 and WEEK1 + i - 2 or nil, i < #weeks and WEEK1 + i or nil, c)
            P.tabs(doc, p, tabs, tm + 1)
            local bw, bh = (R - M - 10) / 2, (Planner.H - 80 - M - 30) / 4
            for k = 0, 7 do
                local col, row = k % 2, math.floor(k / 2)
                local x, yy = M + col * (bw + 10), 80 + row * (bh + 10)
                if k < 7 then
                    local dm, dd = select(2, ymd(w + k * 86400))
                    P.box(doc, p, x, yy, bw, bh, T("%1 %2", Planner.DAYS[k + 1], dd), dm == tm and c or C.grey)
                    if dm ~= tm then doc:link(p, x + bw - 40, yy, 40, 14, MONTH1 + dm - 1) end
                else
                    P.box(doc, p, x, yy, bw, bh, _("This week"), c, { fill = true })
                end
                P.lines(doc, p, x, yy, bw, bh, 17)
            end
        end
    end }

-- Daily planner: a month on a page, then a page a day
book{ id = "daily", label = _("Daily planner book"), group = "day", colour = C.blue,
    choices = function(now) return Planner.monthChoices(now) end,
    title = function(a) return T(_("Daily planner %1 %2"), Planner.MONTHS[a.month], a.year) end,
    build = function(doc, a)
        local y, m = a.year, a.month
        local n = Planner.daysIn(y, m)
        local c = MONTH_C[m]
        local INDEX = 1
        local function dayPage(d) return 1 + d end
        local tabs = { { label = Planner.MONTHS[m]:sub(1, 3), page = INDEX, colour = c } }
        local mondays = {}
        for d = 1, n do
            if Planner.weekday(y, m, d) == 1 or d == 1 then
                mondays[#mondays + 1] = d
                tabs[#tabs + 1] = { label = T("W%1", #mondays), page = dayPage(d), colour = tint(c, 0.7) }
            end
        end
        local function tabOf(d)
            local k = 1
            for i, md in ipairs(mondays) do if d >= md then k = i end end
            return k + 1
        end
        local p = doc:page()
        P.header(doc, p, tostring(y), Planner.MONTHS[m], c)
        P.tabs(doc, p, tabs, 1)
        P.month(doc, p, M, 80, R - M, 360, y, m, c, { day_page = dayPage })
        P.box(doc, p, M, 452, R - M, Planner.H - 452 - M, _("This month"), c)
        P.lines(doc, p, M, 452, R - M, Planner.H - 452 - M, 18)
        for d = 1, n do
            p = doc:page()
            local wd = Planner.weekday(y, m, d)
            P.header(doc, p, Planner.DAYS[wd], T("%1 %2", d, Planner.MONTHS[m]), c)
            P.turns(doc, p, d > 1 and dayPage(d - 1) or nil, d < n and dayPage(d + 1) or nil, c)
            P.tabs(doc, p, tabs, tabOf(d))
            P.box(doc, p, M, 78, R - M, 66, _("Top priorities"), c, { fill = true })
            for k = 1, 3 do
                doc:text(p, M + 8, 78 + 14 + k * 15, tostring(k), { size = 8, bold = true, color = c })
                doc:line(p, M + 20, 78 + 16 + k * 15, R - 8, 78 + 16 + k * 15, C.line, 0.4)
            end
            local sx, sw = M, (R - M) * 0.52
            P.box(doc, p, sx, 154, sw, Planner.H - 154 - M, _("Schedule"), c)
            local hours = 15
            local hh = (Planner.H - 154 - M - 20) / hours
            for k = 0, hours - 1 do
                local yy = 154 + 18 + k * hh
                local hr = 7 + k
                doc:text(p, sx + 6, yy + 9, (hr > 12 and hr - 12 or hr) .. (hr < 12 and "a" or "p"), { size = 7, color = C.grey })
                doc:line(p, sx + 26, yy, sx + sw - 6, yy, C.line, 0.4)
            end
            local rx, rw = sx + sw + 10, R - sx - sw - 10
            P.box(doc, p, rx, 154, rw, 170, _("To-do"), c)
            for k = 0, 7 do
                P.check(doc, p, rx + 8, 154 + 22 + k * 18, 8, c)
                doc:line(p, rx + 22, 154 + 30 + k * 18, rx + rw - 8, 154 + 30 + k * 18, C.line, 0.4)
            end
            P.box(doc, p, rx, 334, rw, Planner.H - 334 - M - 62, _("Notes"), c)
            P.lines(doc, p, rx, 334, rw, Planner.H - 334 - M - 62, 17)
            P.box(doc, p, rx, Planner.H - M - 52, rw, 52, _("Water"), c)
            for k = 0, 7 do doc:circle(p, rx + 14 + k * ((rw - 24) / 7.5), Planner.H - M - 20, 6, { stroke = c, width = 0.9 }) end
        end
    end }

-- Focus planner (as an ADHD planner: few boxes, sections as tabs)
book{ id = "focus", label = _("Focus planner"), group = "month", colour = C.coral,
    choices = function(now) return Planner.monthChoices(now) end,
    title = function(a) return T(_("Focus planner %1 %2"), Planner.MONTHS[a.month], a.year) end,
    build = function(doc, a)
        local y, m = a.year, a.month
        local n = Planner.daysIn(y, m)
        local mondays = {}
        for d = 1, n do if Planner.weekday(y, m, d) == 1 or d == 1 then mondays[#mondays + 1] = d end end
        local TODAY = 1
        local function dayPage(d) return 1 + d end
        local PLAN = 2 + n
        local MATRIX = PLAN + #mondays
        local TRACK = MATRIX + 1
        local MOOD = TRACK + 1
        local IDEAS = MOOD + 1
        local tabs = { { label = _("Today"), page = TODAY, colour = C.coral }, { label = _("Plan"), page = PLAN, colour = C.blue },
            { label = _("Track"), page = TRACK, colour = C.green }, { label = _("Ideas"), page = IDEAS, colour = C.amber } }
        -- Today: the month, then a calm page a day
        local p = doc:page()
        P.header(doc, p, T("%1 %2", Planner.MONTHS[m], y), _("Today"), C.coral)
        P.tabs(doc, p, tabs, 1)
        P.month(doc, p, M, 80, R - M, 380, y, m, C.coral, { day_page = dayPage })
        doc:text(p, M, 486, _("Tap a day to open its page. The tabs go to Plan, Track and Ideas."), { size = 8, color = C.grey })
        for d = 1, n do
            p = doc:page()
            P.header(doc, p, Planner.DAYS[Planner.weekday(y, m, d)], T("%1 %2", d, Planner.MONTHS[m]), C.coral)
            P.turns(doc, p, d > 1 and dayPage(d - 1) or nil, d < n and dayPage(d + 1) or nil, C.coral)
            P.tabs(doc, p, tabs, 1)
            doc:text(p, M, 92, _("JUST THREE THINGS"), { size = 7, bold = true, color = C.coral })
            for k = 0, 2 do
                P.check(doc, p, M + 2, 104 + k * 30, 11, C.coral)
                doc:line(p, M + 22, 116 + k * 30, R, 116 + k * 30, C.line, 0.5)
            end
            local half = (R - M - 10) / 2
            P.box(doc, p, M, 206, half, 190, _("From your calendar"), C.blue)
            P.lines(doc, p, M, 206, half, 190, 18)
            P.box(doc, p, M + half + 10, 206, half, 190, _("Brain dump"), C.amber, { fill = true })
            doc:text(p, M + half + 16, 410, _("ENERGY"), { size = 7, bold = true, color = C.green })
            for k = 0, 4 do doc:circle(p, M + half + 64 + k * 22, 407, 7, { stroke = C.green, width = 1 }) end
            P.box(doc, p, M, 430, R - M, Planner.H - 430 - M, _("One win today"), C.coral, { dash = 3 })
        end
        -- Plan: a page a week, then the priority matrix
        for i, d0 in ipairs(mondays) do
            p = doc:page()
            local d1 = math.min(n, d0 + (8 - Planner.weekday(y, m, d0)) - 1)
            P.header(doc, p, _("Plan"), T(_("Week %1"), i), C.blue, T("%1 \u{2013} %2", short(y, m, d0), short(y, m, d1)))
            P.tabs(doc, p, tabs, 2)
            local rows = d1 - d0 + 1
            local rh = (Planner.H - 80 - M - 120) / 7
            for k = 0, rows - 1 do
                local d = d0 + k
                local yy = 80 + k * rh
                doc:text(p, M, yy + 13, Planner.DAYS[Planner.weekday(y, m, d)]:sub(1, 3) .. " " .. d, { size = 9, bold = true, color = C.blue })
                doc:line(p, M, yy + rh, R, yy + rh, C.line, 0.5)
                doc:link(p, M, yy, 60, rh, dayPage(d))
            end
            P.box(doc, p, M, Planner.H - M - 110, R - M, 110, _("This week, the one thing"), C.blue, { fill = true })
        end
        p = doc:page()
        P.header(doc, p, _("Plan"), _("Priority matrix"), C.blue)
        P.tabs(doc, p, tabs, 2)
        local qw, qh = (R - M - 10) / 2, (Planner.H - 80 - M - 10) / 2
        local Q = { { _("Do now"), C.coral }, { _("Schedule"), C.blue }, { _("Hand off"), C.amber }, { _("Drop"), C.purple } }
        for k = 0, 3 do
            local x, yy = M + (k % 2) * (qw + 10), 80 + math.floor(k / 2) * (qh + 10)
            doc:rect(p, x, yy, qw, qh, { fill = tint(Q[k + 1][2], 0.1), stroke = Q[k + 1][2], width = 1.2 })
            doc:rect(p, x, yy, qw, 18, { fill = Q[k + 1][2] })
            doc:text(p, x + 6, yy + 13, Q[k + 1][1]:upper(), { size = 8, bold = true, color = C.white })
        end
        -- Track: habits for the month, then mood
        p = doc:page()
        P.header(doc, p, _("Track"), _("Habits"), C.green, T("%1 %2", Planner.MONTHS[m], y))
        P.tabs(doc, p, tabs, 3)
        local name_w = 80
        local cw = (R - M - name_w) / n
        for d = 1, n do doc:text(p, M + name_w + (d - 1) * cw, 88, tostring(d), { size = 5, color = C.grey, align = "center", width = cw }) end
        for r = 0, 9 do
            local yy = 92 + r * 26
            doc:line(p, M, yy, R, yy, C.line, 0.5)
            for d = 0, n - 1 do doc:rect(p, M + name_w + d * cw + 0.6, yy + 5, cw - 1.2, 16, { stroke = tint(C.green, 0.4), width = 0.4 }) end
        end
        P.box(doc, p, M, 372, R - M, Planner.H - 372 - M, _("Notes"), C.green)
        P.lines(doc, p, M, 372, R - M, Planner.H - 372 - M, 18)
        p = doc:page()
        P.header(doc, p, _("Track"), _("Mood"), C.green, T("%1 %2", Planner.MONTHS[m], y))
        P.tabs(doc, p, tabs, 3)
        P.month(doc, p, M, 80, R - M, 340, y, m, C.green, { day_page = dayPage })
        local K = { { _("Rough"), C.coral }, { _("Low"), C.amber }, { _("Okay"), C.green }, { _("Good"), C.blue }, { _("Great"), C.purple } }
        for k, it in ipairs(K) do
            local x = M + (k - 1) * ((R - M) / 5)
            doc:rect(p, x, 436, 12, 12, { fill = it[2] })
            doc:text(p, x + 16, 446, it[1], { size = 8, color = C.ink })
        end
        P.box(doc, p, M, 462, R - M, Planner.H - 462 - M, _("What helped"), C.green)
        -- Ideas: brain dumps on dots
        for i = 1, 5 do
            p = doc:page()
            P.header(doc, p, _("Ideas"), T(_("Brain dump %1"), i), C.amber)
            P.turns(doc, p, i > 1 and IDEAS + i - 2 or nil, i < 5 and IDEAS + i or nil, C.amber)
            P.tabs(doc, p, tabs, 4)
            for yy = 86, Planner.H - M, 14 do
                for x = M, R, 14 do doc:rect(p, x, yy, 0.9, 0.9, { fill = C.line }) end
            end
        end
    end }

-- Monthly goals: six pages, each linked from the row at the top
book{ id = "goals", label = _("Monthly goals"), group = "month", colour = C.coral,
    choices = function(now) return Planner.monthChoices(now) end,
    title = function(a) return T(_("Monthly goals %1 %2"), Planner.MONTHS[a.month], a.year) end,
    build = function(doc, a)
        local c = MONTH_C[a.month]
        local pages = { _("Theme"), _("Goals"), _("Steps"), _("Dates"), _("Habits"), _("Review") }
        local function nav(p, on)
            local w = (R - M - 5 * 6) / 6
            for i, label in ipairs(pages) do
                local x = M + (i - 1) * (w + 6)
                doc:rect(p, x, 74, w, 16, { fill = i == on and c or tint(c, 0.15), stroke = c, width = 0.6 })
                doc:text(p, x, 85, label, { size = 7.5, bold = true, align = "center", width = w, color = i == on and C.white or c })
                doc:link(p, x, 74, w, 16, i)
            end
        end
        local title = T("%1 %2", Planner.MONTHS[a.month], a.year)
        local p = doc:page()
        P.header(doc, p, _("Monthly goals"), title, c)
        nav(p, 1)
        P.box(doc, p, M, 102, R - M, 70, _("Theme for the month"), c, { fill = true })
        P.lines(doc, p, M, 102, R - M, 70, 20)
        P.box(doc, p, M, 184, R - M, Planner.H - 184 - M, _("Why it matters"), c)
        P.lines(doc, p, M, 184, R - M, Planner.H - 184 - M, 20)
        p = doc:page()
        P.header(doc, p, _("Monthly goals"), _("Top 3 goals"), c, title)
        nav(p, 2)
        local gh = (Planner.H - 102 - M - 20) / 3
        for k = 0, 2 do
            local yy = 102 + k * (gh + 10)
            P.box(doc, p, M, yy, R - M, gh, T(_("Goal %1"), k + 1), c, { fill = k == 0 })
            P.lines(doc, p, M, yy, R - M, gh, 20)
        end
        p = doc:page()
        P.header(doc, p, _("Monthly goals"), _("Action steps"), c, title)
        nav(p, 3)
        for k = 0, 2 do
            local yy = 102 + k * (gh + 10)
            P.box(doc, p, M, yy, R - M, gh, T(_("For goal %1"), k + 1), c)
            for r = 0, 4 do
                P.check(doc, p, M + 8, yy + 22 + r * 20, 8, c)
                doc:line(p, M + 22, yy + 30 + r * 20, R - 8, yy + 30 + r * 20, C.line, 0.4)
            end
        end
        p = doc:page()
        P.header(doc, p, _("Monthly goals"), _("Key dates"), c, title)
        nav(p, 4)
        P.month(doc, p, M, 102, R - M, 300, a.year, a.month, c)
        P.box(doc, p, M, 414, R - M, Planner.H - 414 - M, _("Deadlines"), c)
        P.lines(doc, p, M, 414, R - M, Planner.H - 414 - M, 20)
        p = doc:page()
        P.header(doc, p, _("Monthly goals"), _("Habits to track"), c, title)
        nav(p, 5)
        local n = Planner.daysIn(a.year, a.month)
        local cw = (R - M - 80) / n
        for r = 0, 7 do
            local yy = 110 + r * 34
            doc:line(p, M, yy, R, yy, C.line, 0.5)
            for d = 0, n - 1 do doc:rect(p, M + 80 + d * cw + 0.6, yy + 8, cw - 1.2, 18, { stroke = tint(c, 0.45), width = 0.4 }) end
        end
        P.box(doc, p, M, 394, R - M, Planner.H - 394 - M, _("Notes"), c)
        P.lines(doc, p, M, 394, R - M, Planner.H - 394 - M, 20)
        p = doc:page()
        P.header(doc, p, _("Monthly goals"), _("End-of-month review"), c, title)
        nav(p, 6)
        local hw = (R - M - 10) / 2
        P.box(doc, p, M, 102, hw, 200, _("What went well"), c, { fill = true })
        P.lines(doc, p, M, 102, hw, 200, 20)
        P.box(doc, p, M + hw + 10, 102, hw, 200, _("What didn't"), c)
        P.lines(doc, p, M + hw + 10, 102, hw, 200, 20)
        P.box(doc, p, M, 312, R - M, Planner.H - 312 - M, _("Next month"), c, { dash = 3 })
        P.lines(doc, p, M, 312, R - M, Planner.H - 312 - M, 20)
    end }

-- Budget: the year, a page a month, the bills
book{ id = "budget", label = _("Budget"), group = "money", colour = C.teal,
    choices = function(now)
        local y = now.year
        return { { label = tostring(y), arg = y }, { label = tostring(y + 1), arg = y + 1 } }
    end,
    title = function(y) return T(_("Budget %1"), y) end,
    build = function(doc, y)
        local YEAR, MONTH1, BILLS = 1, 2, 14
        local tabs = { { label = _("Year"), page = YEAR, colour = C.teal } }
        for m = 1, 12 do tabs[#tabs + 1] = { label = Planner.MONTHS[m]:sub(1, 3), page = MONTH1 + m - 1, colour = MONTH_C[m] } end
        tabs[#tabs + 1] = { label = _("Bills"), page = BILLS, colour = C.teal }
        local function columns(p, yy, x, w, heads)
            for k, h in ipairs(heads) do
                doc:text(p, x + w - (#heads - k + 1) * 56, yy, h:upper(), { size = 6.5, bold = true, color = C.grey, align = "right", width = 52 })
            end
        end
        local p = doc:page()
        P.header(doc, p, _("Budget"), tostring(y), C.teal)
        P.tabs(doc, p, tabs, 1)
        columns(p, 92, M, R - M, { _("Income"), _("Spent"), _("Saved") })
        for m = 1, 12 do
            local yy = 98 + (m - 1) * 30
            doc:text(p, M, yy + 19, Planner.MONTHS[m], { size = 11, bold = true, color = MONTH_C[m] })
            doc:line(p, M, yy + 28, R, yy + 28, C.line, 0.5)
            doc:link(p, M, yy, 120, 28, MONTH1 + m - 1)
        end
        P.box(doc, p, M, 470, R - M, Planner.H - 470 - M, _("This year's goals"), C.teal, { fill = true })
        for m = 1, 12 do
            p = doc:page()
            local c = MONTH_C[m]
            P.header(doc, p, T(_("Budget %1"), y), Planner.MONTHS[m], c)
            P.tabs(doc, p, tabs, m + 1)
            local sections = { { _("Income sources"), 3 }, { _("Fixed bills"), 6 }, { _("Variable spending"), 6 }, { _("Savings and debt"), 3 } }
            local yy = 80
            for _k, sec in ipairs(sections) do
                local h = 24 + sec[2] * 17
                P.box(doc, p, M, yy, R - M, h, sec[1], c, { fill = _k == 1 })
                columns(p, yy + 11, M, R - M - 6, { _("Planned"), _("Actual") })
                for r = 1, sec[2] do doc:line(p, M + 6, yy + 18 + r * 17, R - 6, yy + 18 + r * 17, C.line, 0.4) end
                yy = yy + h + 8
            end
            P.box(doc, p, M, yy, R - M, Planner.H - yy - M, _("Month-end notes"), c, { dash = 3 })
        end
        p = doc:page()
        P.header(doc, p, T(_("Budget %1"), y), _("Bill tracker"), C.teal)
        P.tabs(doc, p, tabs, 14)
        local heads = { { _("Bill"), M }, { _("Due"), M + 130 }, { _("Amount"), M + 175 }, { _("Paid"), M + 235 }, { _("Date paid"), M + 265 }, { _("Note"), M + 320 } }
        for _k, h in ipairs(heads) do doc:text(p, h[2], 90, h[1]:upper(), { size = 6.5, bold = true, color = C.teal }) end
        for r = 0, 20 do
            local yy = 96 + r * 22
            doc:line(p, M, yy + 22, R, yy + 22, C.line, 0.5)
            P.check(doc, p, M + 239, yy + 7, 9, C.teal)
        end
    end }

--- This month and the next two, as choices ({ label, arg = { year, month } }).
function Planner.monthChoices(now)
    local out = {}
    for k = 0, 2 do
        local m, y = now.month + k, now.year
        if m > 12 then m, y = m - 12, y + 1 end
        out[#out + 1] = { label = T("%1 %2", Planner.MONTHS[m], y), arg = { year = y, month = m } }
    end
    return out
end

--- Book `id` (Planner.BOOKS) made for `arg` (a year, or { year, month }), in colour: its PdfWriter, title and page count.
function Planner.make(id, arg)
    Planner.loadPages()
    local b = Planner.BOOKS[id]
    if not b then return nil, "unknown" end
    local doc = PdfWriter.new(Planner.W, Planner.H)
    b.build(doc, arg)
    return doc, b.title(arg), #doc.pages
end

-- ------------------------------------------------------------ in the Paper window

--- A book's little picture in the Paper window (gzreader_drawpages stickyTile's
--- `paint`): a page with its header, lines and its tabs down the side.
function Planner.paintTile(b, bb, x, y, w, h, colour)
    local Blitbuffer = require("ffi/blitbuffer")
    local function col(c)
        if colour and Blitbuffer.ColorRGB32 then return Blitbuffer.ColorRGB32(math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), 0xFF) end
        return Blitbuffer.gray(1 - (0.3 * c[1] + 0.59 * c[2] + 0.11 * c[3]))
    end
    local function rect(rx, ry, rw, rh, c)
        if colour and bb.paintRectRGB32 then bb:paintRectRGB32(rx, ry, rw, rh, col(c)) else bb:paintRect(rx, ry, rw, rh, col(c)) end
    end
    local pw = math.floor(h * 0.75)
    local px = x + math.floor((w - pw) / 2)
    if b.template then
        -- a single page: its own first page, small (made once, kept in the cache)
        local pic = Planner.tile(b, pw, h, colour)
        if pic then
            local ox = x + math.floor((w - pic:getWidth()) / 2)
            bb:blitFrom(pic, ox, y + math.floor((h - pic:getHeight()) / 2), 0, 0, pic:getWidth(), pic:getHeight())
            return
        end
    end
    rect(px, y, pw, h, C.white)
    local tab_w = b.template and 0 or math.max(3, math.floor(pw * 0.08))
    local cs = b.id == "focus" and { C.coral, C.blue, C.green, C.amber } or MONTH_C
    local n = b.template and 0 or (b.id == "focus" and 4 or 8)
    for i = 0, n - 1 do rect(px + pw - tab_w, y + 2 + i * math.floor((h - 4) / n), tab_w, math.floor((h - 4) / n) - 1, tint(cs[i % #cs + 1], i == 0 and 1 or 0.4)) end
    local inner = pw - tab_w - 8
    rect(px + 4, y + 6, math.floor(inner * 0.55), math.max(2, math.floor(h * 0.04)), b.colour)
    rect(px + 4, y + math.floor(h * 0.13), inner, 1, b.colour)
    if b.id == "year" or b.id == "daily" then
        local gw, gh = math.floor(inner / 7), math.floor(h * 0.08)
        for r = 0, 4 do for k = 0, 6 do rect(px + 4 + k * gw, y + math.floor(h * 0.18) + r * gh, gw - 1, gh - 1, tint(b.colour, 0.18)) end end
    else
        for r = 0, 7 do rect(px + 4, y + math.floor(h * 0.2) + r * math.floor(h * 0.09), inner, 1, C.line) end
        rect(px + 4, y + math.floor(h * 0.2), math.floor(inner * 0.45), math.floor(h * 0.25), tint(b.colour, 0.15))
    end
end

--- Single page `b`'s first page as a little picture fitting `w` × `h` (a
--- Blitbuffer kept for the session, and as a PNG in the cache so it's drawn
--- only once); nil when it can't be made (the plain little page is drawn then).
Planner.tiles = {}
function Planner.tile(b, w, h, colour)
    local key = string.format("%s-%dx%d-%s", b.id, w, h, colour and "c" or "g")
    if Planner.tiles[key] ~= nil then return Planner.tiles[key] or nil end
    local ok, pic = pcall(function()
        local dir = require("datastorage"):getDataDir() .. "/cache/gz-planner-tiles"
        local lfs = require("libs/libkoreader-lfs")
        lfs.mkdir(require("datastorage"):getDataDir() .. "/cache")
        lfs.mkdir(dir)
        local png = dir .. "/" .. key .. ".png"
        if lfs.attributes(png, "mode") == "file" then
            local got = require("ui/renderimage"):renderImageFile(png, false)
            if got then return got end
        end
        local doc = Planner.make(b.id, b.choices and b.choices(os.date("*t"))[1].arg or nil)
        local pdf = dir .. "/" .. b.id .. ".pdf"
        if not (doc and doc:write(pdf)) then return nil end
        local h_ = require("gzreader_pdfmarkup").open(pdf)
        if not h_ then return nil end
        -- (the page is taller than wide: as tall as fits, or narrower when the room is)
        local made = h_.render(1, png, math.max(1, math.min(h, math.floor(w * Planner.H / Planner.W))))
        h_.close()
        os.remove(pdf)
        if not made then return nil end
        return require("ui/renderimage"):renderImageFile(png, false)
    end)
    Planner.tiles[key] = (ok and pic) or false
    return ok and pic or nil
end

--- Where single planner pages are made as papers (kept: a page's paper is its picture).
function Planner.paperDir()
    local dir = require("datastorage"):getSettingsDir() .. "/gzreader-notepaper-made"
    require("libs/libkoreader-lfs").mkdir(dir)
    return dir
end

--- Single page `b` as a paper: its PNG (made from its PDF the first time; a
--- dated one for this month or year, made again when that changes), or nil.
function Planner.paperFile(b, now)
    local arg = b.choices and b.choices(now or os.date("*t"))[1].arg or nil
    local key = type(arg) == "table" and ((arg.year or "") .. "-" .. (arg.month or ("q" .. tostring(arg.quarter)))) or tostring(arg or "")
    local dir = Planner.paperDir()
    local png = dir .. "/" .. b.id .. (key ~= "" and ("-" .. key) or "") .. ".png"
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(png, "mode") == "file" then return png end
    local doc = Planner.make(b.id, arg)
    local pdf = dir .. "/" .. b.id .. ".part.pdf"
    if not (doc and doc:write(pdf)) then return nil end
    local h = require("gzreader_pdfmarkup").open(pdf)
    local ok = h and h.render(1, png, require("gzreader_notepaper").H)
    if h then h.close() end
    os.remove(pdf)
    if not ok then
        os.remove(png)
        require("gzreader_log").warn("planner: a page not made as paper:", b.id)
        return nil
    end
    require("gzreader_log").info("planner: page made as paper:", b.id)
    return png
end

--- The books put in the Paper window's Planners tab, under Books (once;
--- only for a new drawing: each makes a note of its own). Notepaper.tabs calls it.
function Planner.register()
    if Planner.registered then return end
    Planner.registered = true
    local Notepaper = require("gzreader_notepaper")
    -- (the single pages too, each in its own tab and group: gzreader_plannerpages.lua)
    Planner.loadPages()
    for _i, b in ipairs(Planner.BOOKS) do
        local paint = function(bb, x, y, w, h, colour) return Planner.paintTile(b, bb, x, y, w, h, colour) end
        if b.template and not b.many then
            -- a single page: a paper like the others, for any page of a drawing (Memos keeps it as the
            -- page's background); only a planner of several pages needs a PDF, for its links
            local item = { id = "tpl:" .. b.id, label = b.label, paint = paint, playful = b.playful }
            item.make = function()
                local path = Planner.paperFile(b)
                if path then
                    item.made_path = path
                    item.w, item.h = Notepaper.pngSize(path)
                end
                return path
            end
            Notepaper.addMade(b.tab, b.group, item)
        else
            Notepaper.addToTab(b.template and b.tab or "plan", b.template and b.group or _("Books"),
                { id = "planner:" .. b.id, label = b.label, create_only = true, paint = paint })
        end
    end
end

-- ------------------------------------------------------------ making one

--- Planner book `id` chosen for a new drawing (the Paper window's Create):
--- which year or month, then made, put in a new note and opened to write on.
--- `on_cancel`: the new drawing given up (its editor closed) first.
function Planner.choose(plugin, id, on_cancel, tags)
    Planner.loadPages()
    local b = Planner.BOOKS[tostring(id):gsub("^planner:", "")]
    if not b then return false end
    if on_cancel then pcall(on_cancel) end
    -- (a single page with nothing to choose: made at once)
    if not b.choices then return Planner.create(plugin, b.id, nil, tags) end
    local UIManager = require("ui/uimanager")
    local dialog
    local rows = {}
    for _i, ch in ipairs(b.choices(os.date("*t"))) do
        rows[#rows + 1] = { { text = ch.label, align = "left", callback = function()
            UIManager:close(dialog)
            Planner.create(plugin, b.id, ch.arg, tags)
        end } }
    end
    rows[#rows + 1] = { { text = _("Cancel"), align = "left", callback = function() UIManager:close(dialog) end } }
    dialog = require("ui/widget/buttondialog"):new{ title = T(_("%1: which one?"), b.label), buttons = rows }
    UIManager:show(dialog)
    Planner.dialog = dialog
    return dialog
end

--- Where planners are made (GZreader/notes/planners).
function Planner.dir()
    local dir = require("gzreader_places").notes("planners", require("datastorage"):getSettingsDir() .. "/gzreader-planners")
    require("libs/libkoreader-lfs").mkdir(dir)
    return dir
end

--- Makes book `id` for `arg` as a PDF, puts it in a new note in Memos and opens it to write on.
function Planner.create(plugin, id, arg, tags)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local Log = require("gzreader_log")
    local busy = require("gzreader_noticebar").message(InfoMessage, { text = _("Making the planner…"), timeout = 0 })
    UIManager:show(busy)
    UIManager:forceRePaint()
    -- (in colour on every Kindle: a grey one shows it in greys, Memos in its colours)
    local doc, title, pages = Planner.make(id, arg)
    local filename = title .. ".pdf"
    local path = Planner.dir() .. "/" .. filename:gsub("[/\\:]", "-")
    local ok, size
    if doc then ok, size = doc:write(path) end
    UIManager:close(busy)
    if not ok then
        Log.warn("planner: couldn't write the PDF:", tostring(size))
        return UIManager:show(InfoMessage:new{ text = _("Couldn't make the planner."), timeout = 3 })
    end
    Log.info("planner: made", id, pages, "pages,", size, "bytes")
    return Planner.send(plugin, path, title, pages, tags)
end

--- A generated planner or a downloaded book. Attach the PDF itself to a fresh note each time.
function Planner.send(plugin, path, title, pages, tags)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local Log = require("gzreader_log")
    local Notes = require("gzreader_notes")
    local filename = title:gsub("[/\\:%*%?\"<>|%c]", "-") .. ".pdf"
    tags = tags or { "planner" }
    local content = "# " .. title
    if #tags > 0 then content = content .. "\n\n#" .. table.concat(tags, " #") end
    local space = Notes.newNoteSpace and Notes.newNoteSpace(plugin) or nil
    require("gzreader_net").run(function()
        -- (said until it's sent: with a timeout of 0 it was put away the moment it was shown)
        local progress = pages and T(_("Sending the planner to Memos (%1 pages)…"), pages) or _("Copying the book to Memos…")
        local sending = require("gzreader_noticebar").message(InfoMessage, { text = progress })
        UIManager:show(sending)
        require("gzreader_async").run(Notes.client(plugin), function(c)
            -- Upload a pack book first so a size refusal won't leave an empty note.
            local att, uerr
            if not pages then
                att, uerr = c:uploadAttachment(path, filename, nil, "application/pdf")
                if not att then return nil, uerr end
            end
            local memo, err = c:create(content, "PRIVATE", space, att and { att.name })
            if not memo then return nil, err end
            if not att then att, uerr = c:uploadAttachment(path, filename, memo.name, "application/pdf") end
            if not att then return nil, uerr end
            memo.attachments = { att }
            return memo
        end, function(memo, err)
            UIManager:close(sending)
            if type(memo) ~= "table" or not memo.name or not memo.attachments then
                Log.warn("planner: not sent to Memos:", tostring(err))
                if not pages then
                    return UIManager:show(InfoMessage:new{ text = _("Couldn't copy the PDF to Memos. Check Wi-Fi and the attachment size limit. The book is still in your paper pack."), timeout = 5 })
                end
                return UIManager:show(InfoMessage:new{ text = _("The planner couldn't go to Memos. It's kept in GZreader/notes/planners; try again on Wi‑Fi."), timeout = 4 })
            end
            Planner.opened(plugin, memo, path, tags)
        end, "notes: a planner")
    end, { reason = "a new planner" })
end

--- The planner's note made: its PDF kept as the note's file (no download), the note on the board, the PDF open to write on.
function Planner.opened(plugin, memo, path, tags)
    local Notes = require("gzreader_notes")
    local Memos = require("gzreader_memos")
    local att = memo.attachments[1]
    att.type = att.type or "application/pdf"
    -- Copy in chunks. If the copy fails, writeOnPdf can download the attachment from Memos.
    require("gzreader_drivefolder").copyFile(path, Memos.filePath(att))
    if not memo.tags or #memo.tags == 0 then memo.tags = tags end
    Notes.notes = Notes.notes or {}
    table.insert(Notes.notes, 1, memo)
    if Notes.board and not Notes.board._gz_closed then pcall(Notes.reloadBoard, true) end
    return Notes.writeOnPdf(plugin, memo, att, 1)
end

return Planner
