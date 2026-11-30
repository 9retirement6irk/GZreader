--[[--
Planner pages: single templates (a page or a few), made as a PDF in a new
note as the planner books are (gzreader_planner.lua), for the kinds of page
Tidy Stack Studio's free templates have and GZreader had no counterpart for.
Each page is GZreader's own drawing of the sections such a page has (from
the template's "What's on the page" list), not anyone's PDF or picture.

Counterparts GZreader already has, so not here: Daily planner, Weekly
planner, Monthly calendar, Habit tracker (papers, and the Daily planner
book), Monthly goals, Year at a glance / Year overview (the Year planner),
Monthly budget and Bill tracker (the Budget book), Blank, Lined, Writing
paper, College ruled, Grid, Dot grid, Cornell notes, Two columns (papers).

A single page is a paper like the others (any page of a drawing can be on
it; Memos keeps it as that page's background, as ordinary drawings do): drawn
on the Kindle the first time it's used, a dated one for this month or year.
Only the bullet journal, several pages linked together, is made as a PDF in
a note of its own, as the planner books are (in Planners → Books).

Where they sit in the Paper window (Notepaper.TABS orders the groups):
- Paper: Goals, Reviews and Lists; the notes pages (brainstorm, mind map,
  sketch and notes, handwriting practice) in Layouts.
- Planners: the playful day, week and month pages (doodles: suns, moons,
  washi tape, flowers, books) beside the papers in Day, Week and Month.
  Each playful page (playful = true) has a sparkle on its tile.
- Health: Habits, Body, Fitness, Food and Wellbeing.
- Money: Budget, Saving and Debt.
A dated one is for this month or year. In colour, as the books are.
]]

local Planner = require("gzreader_planner")
local T = require("ffi/util").template
local _ = require("gettext")

local Pages = {}

local P, C, tint = Planner.P, Planner.COLOURS, Planner.tint
local W, H = Planner.W, Planner.H
local M = 24
local RR = W - M         -- a page without tabs: the content's right edge
local TOP = 82           -- under the header
local GAP = 8

-- ------------------------------------------------------------ drawing helpers

--- The header of a template: a small line over it (`kicker`), the title, a
--- coloured rule under it; "Date ____" at the right unless `nodate`.
local function head(doc, p, kicker, title, c, nodate)
    doc:text(p, M, 34, kicker:upper(), { size = 7.5, bold = true, color = c })
    doc:text(p, M, 58, title, { size = 22, bold = true, color = c, width = RR - M - (nodate and 0 or 120) })
    if not nodate then
        doc:text(p, RR - 116, 58, _("Date"), { size = 8, bold = true, color = C.grey })
        doc:line(p, RR - 92, 58, RR, 58, C.line, 0.6)
    end
    doc:rect(p, M, 66, RR - M, 2.2, { fill = c })
end
Pages.head = head

--- What goes in a box below its label: "lines" (ruled), "checks" (a box per
--- line), "numbered", "dots" (a dot grid), "scale" (1–5 per line, o.rows
--- labels), "blank".
local function fill(doc, p, x, y, w, h, kind, c, o)
    o = o or {}
    local gap = o.gap or 20
    if kind == "lines" then
        P.lines(doc, p, x, y, w, h, gap)
    elseif kind == "checks" or kind == "numbered" then
        local n = 0
        local yy = y + 20
        while yy + gap - 6 < y + h do
            n = n + 1
            if kind == "checks" then
                P.check(doc, p, x + 8, yy + gap - 15, 8, c)
            else
                doc:text(p, x + 6, yy + gap - 7, tostring(n), { size = 8, bold = true, color = c, width = 14, align = "right" })
            end
            doc:line(p, x + 24, yy + gap - 6, x + w - 8, yy + gap - 6, C.line, 0.4)
            yy = yy + gap
        end
    elseif kind == "dots" then
        local s = o.step or 14
        for yy = y + 22, y + h - 6, s do
            for xx = x + 10, x + w - 6, s do doc:rect(p, xx - 0.6, yy - 0.6, 1.2, 1.2, { fill = C.grey }) end
        end
    elseif kind == "scale" then
        local rows = o.rows or {}
        for i, label in ipairs(rows) do
            local yy = y + 18 + (i - 1) * 22
            if label == "" then doc:line(p, x + 8, yy + 15, x + w - 130, yy + 15, C.line, 0.4) -- (one to name)
            else doc:text(p, x + 8, yy + 13, label, { size = 8.5, color = C.ink, width = w - 130 }) end
            for k = 1, 5 do doc:circle(p, x + w - 112 + k * 20, yy + 10, 6, { stroke = tint(c, 0.6), width = 0.8 }) end
        end
    end
end
Pages.fill = fill

--- Rows of boxes down the page from `top` to the bottom margin: `rows` =
--- { { weight, { label, kind, fill = true, dash, o = {…}, span = n } , … } }:
--- each row's height by its weight, its boxes across it (by span, 1 each).
local function stack(doc, p, c, rows, top, right)
    top, right = top or TOP, right or RR
    local total = 0
    for _i, r in ipairs(rows) do total = total + (r.weight or 1) end
    local room = H - M - top - GAP * (#rows - 1)
    local y = top
    for _i, r in ipairs(rows) do
        local h = room * (r.weight or 1) / total
        local spans = 0
        for _k, b in ipairs(r) do spans = spans + (b.span or 1) end
        local x = M
        local unit = (right - M - GAP * (#r - 1)) / spans
        for _k, b in ipairs(r) do
            local w = unit * (b.span or 1)
            P.box(doc, p, x, y, w, h, b[1], c, { fill = b.fill, dash = b.dash })
            fill(doc, p, x, y, w, h, b[2] or "lines", c, b.o)
            x = x + w + GAP
        end
        y = y + h + GAP
    end
end
Pages.stack = stack

--- A table from `top` to the bottom: `cols` { { label, share } } (shares of
--- the width); `rows` rows at least (as many as fit, `row_h` each); a column
--- with check = true has a box in each row.
local function table_(doc, p, c, cols, top, bottom, row_h, opts)
    opts = opts or {}
    top, bottom, row_h = top or TOP, bottom or (H - M), row_h or 22
    local shares = 0
    for _i, col in ipairs(cols) do shares = shares + (col[2] or 1) end
    local x = M
    local xs = {}
    doc:rect(p, M, top, RR - M, 18, { fill = tint(c, 0.12) })
    for i, col in ipairs(cols) do
        local w = (RR - M) * (col[2] or 1) / shares
        xs[i] = { x = x, w = w }
        doc:text(p, x + 4, top + 12, col[1]:upper(), { size = 6.3, bold = true, color = c, width = w - 6 })
        x = x + w
    end
    local y = top + 18
    local n = 0
    while y + row_h <= bottom + 0.5 do
        n = n + 1
        if opts.shade and n % 2 == 0 then doc:rect(p, M, y, RR - M, row_h, { fill = tint(c, 0.05) }) end
        for i, col in ipairs(cols) do
            if col.check then P.check(doc, p, xs[i].x + (xs[i].w - 9) / 2, y + (row_h - 9) / 2, 9, c) end
            if col.label_rows and col.label_rows[n] then
                doc:text(p, xs[i].x + 4, y + row_h / 2 + 3, col.label_rows[n], { size = 8.5, bold = true, color = C.ink, width = xs[i].w - 6 })
            end
        end
        doc:line(p, M, y + row_h, RR, y + row_h, C.line, 0.5)
        y = y + row_h
    end
    for i = 2, #xs do doc:line(p, xs[i].x, top, xs[i].x, y, tint(c, 0.3), 0.4) end
    doc:rect(p, M, top, RR - M, y - top, { stroke = tint(c, 0.55), width = 0.8 })
    return y, n
end
Pages.table = table_

--- A grid of `rows` labelled rows × `cols` numbered columns (a tracker), from `top`, `h` tall.
local function tracker(doc, p, c, labels, cols, top, h, label_w, o)
    o = o or {}
    label_w = label_w or 90
    local rows = #labels
    local rh = math.min(o.max_row or 30, (h - 16) / rows)
    local cw = ((o.right or RR) - M - label_w) / cols
    for k = 1, cols do
        doc:text(p, M + label_w + (k - 1) * cw, top + 10, o.col_label and o.col_label(k) or tostring(k),
            { size = cols > 20 and 5.5 or 7, bold = true, color = c, align = "center", width = cw })
    end
    for r = 1, rows do
        local y = top + 16 + (r - 1) * rh
        doc:text(p, M, y + rh / 2 + 3, labels[r], { size = 7.5, bold = true, color = C.ink, width = label_w - 6 })
        for k = 1, cols do
            doc:rect(p, M + label_w + (k - 1) * cw + 0.5, y + 0.5, cw - 1, rh - 1, { stroke = tint(c, 0.4), width = 0.4,
                fill = (o.weekend and o.weekend(k)) and tint(c, 0.08) or nil })
        end
    end
    return top + 16 + rows * rh
end
Pages.tracker = tracker

--- A row of labelled fields ("Target ______") across, at `y`.
local function fields(doc, p, c, y, labels, x0, x1)
    x0, x1 = x0 or M, x1 or RR
    local w = (x1 - x0) / #labels
    for i, l in ipairs(labels) do
        local x = x0 + (i - 1) * w
        doc:text(p, x, y, l:upper(), { size = 6.3, bold = true, color = c, width = w - 8 })
        doc:line(p, x, y + 16, x + w - 10, y + 16, C.line, 0.6)
    end
    return y + 24
end
Pages.fields = fields

--- A progress bar of `n` boxes (milestones) across, at `y`, labelled.
local function progress(doc, p, c, y, n, label)
    doc:text(p, M, y, label:upper(), { size = 6.3, bold = true, color = c })
    local w = (RR - M) / n
    for k = 0, n - 1 do
        doc:rect(p, M + k * w + 1, y + 6, w - 2, 16, { stroke = c, width = 0.6, fill = k == 0 and tint(c, 0.15) or nil })
        doc:text(p, M + k * w, y + 18, tostring(math.floor((k + 1) * 100 / n)) .. "%", { size = 5.5, color = C.grey, align = "center", width = w })
    end
    return y + 30
end
Pages.progress = progress

-- ------------------------------------------------------------ the pages

Pages.LIST = {}
--- A template: { id, label, tab ("plan", "money", "paper"), group, colour,
--- choices (optional, as a book's), draw(doc, arg, c) }.
local function page(t)
    t.template = true
    t.title = t.title or function(arg)
        if type(arg) == "table" and arg.month then return T("%1, %2 %3", t.label, Planner.MONTHS[arg.month], arg.year) end
        if type(arg) == "number" then return T("%1 %2", t.label, arg) end
        local d = os.date("*t")
        return T("%1, %2 %3 %4", t.label, d.day, Planner.MONTHS[d.month]:sub(1, 3), d.year)
    end
    t.build = function(doc, arg) return t.draw(doc, arg, t.colour) end
    Pages.LIST[#Pages.LIST + 1] = t
end

local function months(now) return Planner.monthChoices(now) end
local function years(now) return { { label = tostring(now.year), arg = now.year }, { label = tostring(now.year + 1), arg = now.year + 1 } } end
local function monthTitle(arg) return T("%1 %2", Planner.MONTHS[arg.month], arg.year) end

local PLAN, NOTES, MONEY, HEALTH = _("Planning"), _("Notes and paper"), _("Money"), _("Health and self-care")
-- (the Health tab's groups: as Notepaper.TABS orders them)
local HABITS, BODY, FITNESS, FOOD, WELLBEING = _("Habits"), _("Body"), _("Fitness"), _("Food"), _("Wellbeing")
-- (the Paper tab's, Money's and Planners' groups the pages go in: as Notepaper.TABS orders them)
local GOALS, REVIEWS, LISTS, LAYOUTS = _("Goals"), _("Reviews"), _("Lists"), _("Layouts")
local BUDGET, SAVING, DEBT, BOOKS = _("Budget"), _("Saving"), _("Debt"), _("Books")

-- ---- Planning

page{ id = "bucket-list", label = _("Bucket list"), tab = "paper", group = GOALS, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Bucket list"), c, true)
    local bottom = table_(doc, p, c, { { "#", 0.35 }, { _("Something I want to do"), 4 }, { _("Theme"), 1.2 }, { _("By when"), 1.1 }, { _("Done"), 0.6, check = true } },
        TOP, H - M - 128, 22)
    stack(doc, p, c, { { { _("Notes and ideas"), "lines" }, { _("Done: the memories"), "lines", fill = true } } }, bottom + GAP)
end }

page{ id = "dream-life", label = _("Dream life"), tab = "paper", group = GOALS, colour = C.pink, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Dream life"), c, true)
    stack(doc, p, c, {
        { weight = 0.8, { _("The life I want, in a few lines"), "lines", fill = true } },
        { weight = 1.3, { _("Home"), "lines" }, { _("Work"), "lines" } },
        { weight = 1.3, { _("Health"), "lines" }, { _("Relationships"), "lines" } },
        { weight = 1.2, { _("A perfect ordinary day"), "lines", span = 2 }, { _("Things I want to do or have"), "checks" } },
        { weight = 1, { _("Values and feelings"), "lines" }, { _("First small steps"), "checks", dash = 3 } },
    })
end }

page{ id = "goal-planner", label = _("Goal planner"), tab = "paper", group = GOALS, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Goal planner"), c)
    local y = fields(doc, p, c, TOP + 6, { _("Start"), _("Deadline"), _("Check in every") })
    stack(doc, p, c, {
        { weight = 0.7, { _("The goal"), "lines", fill = true } },
        { weight = 0.7, { _("Why it matters"), "lines" } },
        { weight = 1.2, { _("Milestones"), "numbered" }, { _("Action steps"), "checks" } },
        { weight = 1, { _("Progress notes"), "lines" }, { _("Obstacles, and what I'll do"), "lines", dash = 3 } },
    }, y + 4)
end }

page{ id = "monthly-reflection", label = _("Monthly reflection"), tab = "paper", group = REVIEWS, colour = C.teal, choices = months,
    title = function(a) return T(_("Monthly reflection, %1"), monthTitle(a)) end, draw = function(doc, a, c)
    local p = doc:page()
    head(doc, p, PLAN, T(_("Reflection: %1"), Planner.MONTHS[a.month]), c, true)
    doc:text(p, RR - 160, 58, T("1–%1 %2 %3", Planner.daysIn(a.year, a.month), Planner.MONTHS[a.month]:sub(1, 3), a.year),
        { size = 9, color = C.grey, align = "right", width = 160 })
    stack(doc, p, c, {
        { weight = 1.1, { _("Wins and highlights"), "lines", fill = true }, { _("Challenges and lessons"), "lines" } },
        { weight = 1.2, { _("Habits and routines"), "scale", o = { rows = { "", "", "", "", "" } } } },
        { weight = 1, { _("Goals: how far"), "lines" } },
        { weight = 0.9, { _("Focus for next month"), "checks", dash = 3 } },
    })
end }

page{ id = "priority-matrix", label = _("Priority matrix"), tab = "paper", group = LISTS, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Priority matrix"), c)
    local x0, y0 = M + 16, TOP + 16
    local cw, ch = (RR - x0 - GAP) / 2, 190
    doc:text(p, x0, y0 - 4, _("URGENT"), { size = 7, bold = true, color = c, align = "center", width = cw })
    doc:text(p, x0 + cw + GAP, y0 - 4, _("NOT URGENT"), { size = 7, bold = true, color = c, align = "center", width = cw })
    doc:text(p, M + 10, y0 + ch - 20, _("IMPORTANT"), { size = 7, bold = true, color = c, up = true, align = "center", width = ch - 40 })
    doc:text(p, M + 10, y0 + 2 * ch + GAP - 20, _("NOT IMPORTANT"), { size = 7, bold = true, color = c, up = true, align = "center", width = ch - 40 })
    local q = { { _("Do now"), C.coral }, { _("Schedule"), C.blue }, { _("Delegate"), C.amber }, { _("Drop"), C.grey } }
    for i, item in ipairs(q) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local x, y = x0 + col * (cw + GAP), y0 + row * (ch + GAP)
        doc:rect(p, x, y, cw, ch, { fill = tint(item[2], 0.1), stroke = tint(item[2], 0.6), width = 0.8 })
        doc:text(p, x + 6, y + 12, item[1]:upper(), { size = 7, bold = true, color = item[2] })
        fill(doc, p, x, y, cw, ch, "checks", item[2])
    end
    local y = y0 + 2 * ch + 2 * GAP
    P.box(doc, p, M, y, RR - M, H - M - y, _("Notes and next steps"), c, { dash = 3 })
    P.lines(doc, p, M, y, RR - M, H - M - y, 20)
end }

page{ id = "quarterly-goals", label = _("Quarterly goals"), tab = "paper", group = GOALS, colour = C.green,
    choices = function(now)
        local out = {}
        local q = math.floor((now.month - 1) / 3) + 1
        for k = 0, 1 do
            local qq, y = q + k, now.year
            if qq > 4 then qq, y = qq - 4, y + 1 end
            out[#out + 1] = { label = T("Q%1 %2", qq, y), arg = { quarter = qq, year = y } }
        end
        return out
    end,
    title = function(a) return T(_("Quarterly goals, Q%1 %2"), a.quarter, a.year) end,
    draw = function(doc, a, c)
        local p = doc:page()
        head(doc, p, PLAN, T(_("Q%1 %2 goals"), a.quarter, a.year), c, true)
        local m1 = (a.quarter - 1) * 3 + 1
        stack(doc, p, c, {
            { weight = 0.6, { _("Theme or focus"), "lines", fill = true } },
            { weight = 1.3, { _("Goal 1"), "lines" }, { _("Goal 2"), "lines" }, { _("Goal 3"), "lines" } },
            { weight = 0.8, { _("Why they matter"), "lines" } },
            { weight = 1.1, { Planner.MONTHS[m1], "checks" }, { Planner.MONTHS[m1 + 1], "checks" }, { Planner.MONTHS[m1 + 2], "checks" } },
            { weight = 1, { _("Each week"), "checks" }, { _("Review and reflection"), "lines", dash = 3 } },
        })
    end }

page{ id = "time-blocking", label = _("Time blocking"), tab = "paper", group = LISTS, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Time blocking"), c)
    local gx, gw = M, (RR - M) * 0.58
    local hours = 16
    local hh = (H - M - TOP) / hours
    for k = 0, hours - 1 do
        local y = TOP + k * hh
        local h24 = 6 + k
        local label = h24 == 12 and "12p" or (h24 > 12 and (h24 - 12) .. "p" or h24 .. "a")
        doc:text(p, gx, y + 10, label, { size = 7.5, bold = true, color = c, width = 22 })
        doc:rect(p, gx + 24, y, gw - 24, hh, { stroke = tint(c, 0.4), width = 0.5, fill = k % 2 == 1 and tint(c, 0.05) or nil })
        doc:line(p, gx + 24, y + hh / 2, gx + gw, y + hh / 2, C.faint, 0.4, 2)
    end
    local x = gx + gw + GAP
    local w = RR - x
    local y = TOP
    local parts = { { _("Top priorities"), "numbered", 0.9, true }, { _("Brain dump"), "checks", 1.6 }, { _("Breaks and buffers"), "lines", 0.7 },
        { _("End of the day"), "lines", 0.9 } }
    local room = H - M - TOP - GAP * 3
    for _i, part in ipairs(parts) do
        local h = room * part[3] / 4.1
        P.box(doc, p, x, y, w, h, part[1], c, { fill = part[4], dash = part[1] == _("Breaks and buffers") and 3 or nil })
        fill(doc, p, x, y, w, h, part[2], c)
        y = y + h + GAP
    end
end }

page{ id = "to-do", label = _("To-do list"), tab = "paper", group = LISTS, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("To do"), c)
    stack(doc, p, c, {
        { weight = 0.7, { _("Top priorities"), "numbered", fill = true } },
        { weight = 2.4, { _("Tasks"), "checks" }, { _("Tasks"), "checks" } },
        { weight = 1, { _("Waiting on, follow up"), "checks" }, { _("Notes and ideas"), "lines" } },
        { weight = 0.6, { _("Done, or moved to"), "lines", dash = 3 } },
    })
end }

page{ id = "vision-board", label = _("Vision board"), tab = "paper", group = GOALS, colour = C.purple, choices = years,
    draw = function(doc, y, c)
        local p = doc:page()
        head(doc, p, PLAN, T(_("Vision %1"), y), c, true)
        local x, top = M, TOP
        local w = RR - M
        -- the main picture, and words round it
        doc:rect(p, x, top, w * 0.62, 190, { stroke = c, width = 1, fill = tint(c, 0.06), dash = 4 })
        doc:text(p, x, top + 100, _("Draw or stick your picture here"), { size = 8, color = C.grey, align = "center", width = w * 0.62 })
        P.box(doc, p, x + w * 0.62 + GAP, top, w * 0.38 - GAP, 190, _("Words for the year"), c, { fill = true })
        P.lines(doc, p, x + w * 0.62 + GAP, top, w * 0.38 - GAP, 190, 24)
        local areas = { { _("Health"), C.green }, { _("Work"), C.blue }, { _("Home"), C.amber }, { _("Money"), C.teal }, { _("Fun"), C.pink } }
        local aw = (w - GAP * 4) / 5
        for i, a in ipairs(areas) do
            local ax = x + (i - 1) * (aw + GAP)
            P.box(doc, p, ax, top + 198, aw, 150, a[1], a[2], { fill = true })
            doc:circle(p, ax + aw / 2, top + 198 + 80, aw / 2 - 8, { stroke = tint(a[2], 0.5), width = 0.6 })
        end
        stack(doc, p, c, { { { _("Next small steps"), "checks" }, { _("Notes and reflections"), "lines", dash = 3 } } }, top + 356)
    end }

page{ id = "weekly-review", label = _("Weekly review"), tab = "paper", group = REVIEWS, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Weekly review"), c)
    stack(doc, p, c, {
        { weight = 1, { _("Wins this week"), "lines", fill = true }, { _("What didn't go well"), "lines" } },
        { weight = 1, { _("Unfinished: move, hand on, or drop"), "checks" }, { _("Lessons"), "lines" } },
        { weight = 1, { _("Priorities for next week"), "numbered", fill = true }, { _("Calendar check: the week ahead"), "lines" } },
    })
end }

page{ id = "word-of-the-year", label = _("Word of the year"), tab = "paper", group = GOALS, colour = C.amber, choices = years,
    draw = function(doc, y, c)
        local p = doc:page()
        head(doc, p, PLAN, T(_("My word for %1"), y), c, true)
        doc:rect(p, M, TOP, RR - M, 90, { fill = tint(c, 0.12), stroke = c, width = 1 })
        doc:line(p, M + 60, TOP + 62, RR - 60, TOP + 62, c, 1)
        stack(doc, p, c, {
            { weight = 1, { _("Why I chose it"), "lines" }, { _("What it looks like day to day"), "lines" } },
            { weight = 1, { _("Goals and actions that fit it"), "checks" } },
            { weight = 0.9, { _("Check in: spring"), "lines" }, { _("Summer"), "lines" }, { _("Autumn"), "lines" } },
            { weight = 0.8, { _("At the end of the year"), "lines", dash = 3 } },
        }, TOP + 98)
    end }

page{ id = "year-in-review", label = _("Year in review"), tab = "paper", group = REVIEWS, colour = C.teal, choices = function(now)
        return { { label = tostring(now.year), arg = now.year }, { label = tostring(now.year - 1), arg = now.year - 1 } }
    end, draw = function(doc, y, c)
        local p = doc:page()
        head(doc, p, PLAN, T(_("%1 in review"), y), c, true)
        local cw, ch = (RR - M - GAP * 3) / 4, 58
        for m = 1, 12 do
            local col, row = (m - 1) % 4, math.floor((m - 1) / 4)
            local x, yy = M + col * (cw + GAP), TOP + row * (ch + 6)
            doc:rect(p, x, yy, cw, ch, { stroke = tint(c, 0.5), width = 0.6 })
            doc:text(p, x + 5, yy + 10, Planner.MONTHS[m]:upper(), { size = 6.3, bold = true, color = c })
        end
        stack(doc, p, c, {
            { weight = 1, { _("Highlights"), "lines", fill = true }, { _("Proud of"), "lines" } },
            { weight = 1, { _("Challenges and lessons"), "lines" }, { _("Habits and goals: how they went"), "lines" } },
            { weight = 0.7, { _("Looking ahead"), "lines", dash = 3 } },
        }, TOP + 3 * (ch + 6) + 4)
    end }

-- ---- Notes and paper (in the Paper tab's Layouts; the bullet journal in Planners → Books)

page{ id = "brainstorm", label = _("Brainstorm"), tab = "paper", group = LAYOUTS, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, NOTES, _("Brainstorm"), c)
    P.box(doc, p, M, TOP, RR - M, 40, _("Topic or question"), c, { fill = true })
    local cx, cy = W / 2, TOP + 160
    doc:circle(p, cx, cy, 34, { stroke = c, width = 1.4, fill = tint(c, 0.1) })
    for k = 0, 5 do
        local a = k * math.pi / 3 + math.pi / 6
        doc:line(p, cx + 36 * math.cos(a), cy + 36 * math.sin(a), cx + 120 * math.cos(a), cy + 72 * math.sin(a), tint(c, 0.6), 0.8)
        doc:circle(p, cx + 140 * math.cos(a), cy + 82 * math.sin(a), 18, { stroke = tint(c, 0.6), width = 0.7 })
    end
    stack(doc, p, c, {
        { weight = 1, { _("Free space"), "dots" } },
        { weight = 0.9, { _("Themes"), "lines" }, { _("Best ideas"), "numbered", fill = true }, { _("Next steps"), "checks" } },
    }, TOP + 260)
end }

page{ id = "bullet-journal", label = _("Bullet journal"), tab = "plan", group = BOOKS, colour = C.teal, choices = months, many = true,
    title = function(a) return T(_("Bullet journal, %1"), monthTitle(a)) end,
    draw = function(doc, a, c)
        local PAGES = { _("Index"), _("Future log"), _("Month"), _("Daily log"), _("Habits"), _("Collections") }
        local TABS = { _("Index"), _("Future"), _("Month"), _("Daily"), _("Habits"), _("Lists") }
        local tabs = {}
        local cs = { C.teal, C.blue, C.purple, C.coral, C.green, C.amber }
        for i, l in ipairs(TABS) do tabs[i] = { label = l, page = i, colour = cs[i] } end
        local R = W - 30 - 14
        local function top(i, title)
            local p = doc:page()
            P.header(doc, p, T(_("Bullet journal · %1"), monthTitle(a)), title, cs[i])
            P.tabs(doc, p, tabs, i)
            return p
        end
        -- index: each page a link
        local p = top(1, _("Index"))
        for i = 2, #PAGES do
            local y = TOP + (i - 2) * 30
            doc:text(p, M, y + 18, PAGES[i], { size = 12, bold = true, color = cs[i] })
            doc:text(p, R - 40, y + 18, tostring(i), { size = 10, color = C.grey, align = "right", width = 40 })
            doc:line(p, M, y + 26, R, y + 26, C.line, 0.4, 2)
            doc:link(p, M, y, R - M, 28, i)
        end
        P.box(doc, p, M, TOP + 160, R - M, 120, _("Key"), c, { fill = true })
        local keys = { "\u{2022}  " .. _("task"), "x  " .. _("done"), ">  " .. _("moved"), "\u{2013}  " .. _("note"), "o  " .. _("event"), "*  " .. _("important") }
        for k, s in ipairs(keys) do
            doc:text(p, M + 10 + ((k - 1) % 2) * 160, TOP + 190 + math.floor((k - 1) / 2) * 26, s, { size = 10, color = C.ink })
        end
        P.box(doc, p, M, TOP + 290, R - M, H - M - TOP - 290, _("More pages"), c)
        P.lines(doc, p, M, TOP + 290, R - M, H - M - TOP - 290, 20)
        -- future log: the next six months
        p = top(2, _("Future log"))
        local bh = (H - M - TOP - GAP * 2) / 3
        local bw = (R - M - GAP) / 2
        for k = 0, 5 do
            local m = (a.month - 1 + k) % 12 + 1
            local x, y = M + (k % 2) * (bw + GAP), TOP + math.floor(k / 2) * (bh + GAP)
            P.box(doc, p, x, y, bw, bh, Planner.MONTHS[m], cs[2], { fill = k == 0 })
            P.lines(doc, p, x, y, bw, bh, 18)
        end
        -- the month: a line a day, its tasks
        p = top(3, Planner.MONTHS[a.month])
        local n = Planner.daysIn(a.year, a.month)
        local rh = (H - M - TOP) / n
        for d = 1, n do
            local y = TOP + (d - 1) * rh
            local wd = Planner.weekday(a.year, a.month, d)
            doc:text(p, M, y + rh - 3, tostring(d), { size = 7, bold = true, color = wd >= 6 and cs[3] or C.ink, width = 14, align = "right" })
            doc:text(p, M + 16, y + rh - 3, Planner.DAYS[wd]:sub(1, 1), { size = 7, color = C.grey })
            doc:line(p, M + 26, y + rh, M + 200, y + rh, C.line, 0.3)
        end
        P.box(doc, p, M + 208, TOP, R - M - 208, H - M - TOP, _("Tasks this month"), cs[3])
        fill(doc, p, M + 208, TOP, R - M - 208, H - M - TOP, "checks", cs[3])
        -- daily log: dots
        p = top(4, _("Daily log"))
        P.box(doc, p, M, TOP, R - M, H - M - TOP, nil, cs[4])
        fill(doc, p, M, TOP - 12, R - M, H - M - TOP + 12, "dots", cs[4], { step = 13 })
        -- habits: the month's days
        p = top(5, _("Habits"))
        local labels = {}
        for k = 1, 12 do labels[k] = "" end
        tracker(doc, p, cs[5], labels, n, TOP, 320, 80, { right = R, weekend = function(d) return Planner.weekday(a.year, a.month, d) >= 6 end })
        P.box(doc, p, M, TOP + 340, R - M, H - M - TOP - 340, _("Notes"), cs[5])
        P.lines(doc, p, M, TOP + 340, R - M, H - M - TOP - 340, 20)
        -- collections
        p = top(6, _("Collections"))
        local ch = (H - M - TOP - GAP) / 2
        for k = 0, 3 do
            local x, y = M + (k % 2) * (bw + GAP), TOP + math.floor(k / 2) * (ch + GAP)
            P.box(doc, p, x, y, bw, ch, _("Collection"), cs[6], { fill = k == 0 })
            fill(doc, p, x, y, bw, ch, "checks", cs[6])
        end
    end }

page{ id = "handwriting", label = _("Handwriting practice"), tab = "paper", group = LAYOUTS, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, NOTES, _("Handwriting practice"), c)
    fields(doc, p, c, TOP + 4, { _("Name"), _("Letters or words") })
    local y = TOP + 40
    local row = 46
    local n = 0
    while y + row < H - M - 70 do
        n = n + 1
        -- top line, dashed midline, baseline (the descender line light)
        doc:line(p, M, y, RR, y, tint(c, 0.6), 0.7)
        doc:line(p, M, y + row * 0.42, RR, y + row * 0.42, tint(c, 0.5), 0.5, 3)
        doc:line(p, M, y + row * 0.75, RR, y + row * 0.75, c, 0.9)
        doc:line(p, M, y + row - 4, RR, y + row - 4, C.faint, 0.4)
        if n <= 2 then doc:text(p, M + 6, y + row * 0.72, n == 1 and _("Model:") or _("Trace:"), { size = 7, bold = true, color = c }) end
        y = y + row + 6
    end
    P.box(doc, p, M, y, RR - M, H - M - y, _("How did it go?"), c, { dash = 3 })
end }

page{ id = "mind-map", label = _("Mind map"), tab = "paper", group = LAYOUTS, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, NOTES, _("Mind map"), c)
    local right = RR - 70
    local cx, cy = (M + right) / 2, TOP + (H - M - TOP) / 2 - 10
    doc:circle(p, cx, cy, 44, { stroke = c, width = 1.6, fill = tint(c, 0.12) })
    local cols = { C.blue, C.coral, C.amber, C.purple, C.teal, C.pink }
    for k = 0, 5 do
        local a = k * math.pi / 3 + math.pi / 6
        local ex, ey = cx + 120 * math.cos(a), cy + 150 * math.sin(a)
        doc:line(p, cx + 46 * math.cos(a), cy + 46 * math.sin(a), ex, ey, cols[k + 1], 1.4)
        doc:circle(p, ex, ey, 24, { stroke = cols[k + 1], width = 0.9, fill = tint(cols[k + 1], 0.1) })
        for s = -1, 1, 2 do
            local b = a + s * 0.35
            doc:line(p, ex + 24 * math.cos(b), ey + 24 * math.sin(b), ex + 64 * math.cos(b), ey + 64 * math.sin(b), tint(cols[k + 1], 0.5), 0.6)
        end
    end
    -- the key and the notes margin
    local x = right + 8
    doc:text(p, x, TOP + 10, _("KEY"), { size = 6.5, bold = true, color = c })
    for k = 1, 6 do
        doc:rect(p, x, TOP + 14 + k * 18, 9, 9, { fill = cols[k] })
        doc:line(p, x + 13, TOP + 23 + k * 18, RR, TOP + 23 + k * 18, C.line, 0.4)
    end
    P.box(doc, p, x, TOP + 140, RR - x, H - M - TOP - 140, _("Notes"), c)
    P.lines(doc, p, x, TOP + 140, RR - x, H - M - TOP - 140, 20)
end }

page{ id = "sketch-notes", label = _("Sketch and notes"), tab = "paper", group = LAYOUTS, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, NOTES, _("Sketch and notes"), c)
    doc:rect(p, M, TOP, RR - M, 230, { stroke = c, width = 1 })
    doc:text(p, M + 6, TOP + 11, _("SKETCH"), { size = 6.5, bold = true, color = c })
    stack(doc, p, c, {
        { weight = 1.6, { _("Notes"), "lines", span = 2 }, { "", "dots" } },
        { weight = 0.6, { _("Key takeaways"), "numbered", fill = true } },
    }, TOP + 238)
end }

-- ---- Money (its own tab)

page{ id = "debt-overview", label = _("Debt overview"), tab = "money", group = DEBT, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Debt overview"), c)
    local y = table_(doc, p, c, { { _("Owed to"), 2.2 }, { _("Balance"), 1.2 }, { _("Rate"), 0.8 }, { _("Minimum"), 1.1 }, { _("Due"), 0.8 },
        { _("Paid off by"), 1.2 } }, TOP, H - M - 120, 26, { shade = true })
    stack(doc, p, c, { { { _("Total owed"), "blank", fill = true }, { _("Payoff plan"), "lines", span = 2 } } }, y + GAP)
end }

page{ id = "debt-payoff", label = _("Debt payoff"), tab = "money", group = DEBT, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Debt payoff"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Debt and lender"), _("Starting balance"), _("Rate"), _("Minimum") })
    y = fields(doc, p, c, y + 4, { _("Pay off in order"), _("Target date") })
    y = progress(doc, p, c, y + 8, 10, _("Paid off"))
    table_(doc, p, c, { { _("Date"), 1 }, { _("Payment"), 1.2 }, { _("Extra"), 1 }, { _("Interest"), 1 }, { _("Balance left"), 1.4 } },
        y + 6, H - M, 22, { shade = true })
end }

page{ id = "expense-log", label = _("Expense log"), tab = "money", group = BUDGET, colour = C.teal, choices = months,
    draw = function(doc, a, c)
        local p = doc:page()
        head(doc, p, MONEY, T(_("Expenses, %1"), monthTitle(a)), c, true)
        table_(doc, p, c, { { _("Date"), 0.7 }, { _("What, where"), 2.4 }, { _("Category"), 1.2 }, { _("Amount"), 1 }, { _("Paid with"), 1 },
            { _("Running total"), 1.2 } }, TOP, H - M, 21, { shade = true })
    end }

page{ id = "financial-goals", label = _("Financial goals"), tab = "money", group = SAVING, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Financial goals"), c)
    local gh = (H - M - TOP - GAP * 2) / 3
    for k = 0, 2 do
        local y = TOP + k * (gh + GAP)
        P.box(doc, p, M, y, RR - M, gh, T(_("Goal %1"), k + 1), c, { fill = k == 0 })
        local yy = fields(doc, p, c, y + 24, { _("For"), _("Target"), _("By"), _("A month") }, M + 6, RR - 6)
        doc:text(p, M + 6, yy + 6, _("PROGRESS"), { size = 6.3, bold = true, color = c })
        local bw = (RR - M - 70) / 10
        for s = 0, 9 do doc:rect(p, M + 60 + s * bw, yy, bw - 2, 10, { stroke = c, width = 0.5 }) end
        doc:text(p, M + 6, yy + 28, _("NEXT STEPS"), { size = 6.3, bold = true, color = c })
        for r = 0, 1 do
            P.check(doc, p, M + 8, yy + 34 + r * 18, 8, c)
            doc:line(p, M + 22, yy + 42 + r * 18, RR - 8, yy + 42 + r * 18, C.line, 0.4)
        end
    end
end }

page{ id = "net-worth", label = _("Net worth"), tab = "money", group = SAVING, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Net worth"), c)
    local half = (RR - M - GAP) / 2
    local function side(x, title, rows, col)
        P.box(doc, p, x, TOP, half, 300, title, col, { fill = true })
        for i, r in ipairs(rows) do
            local y = TOP + 22 + (i - 1) * 26
            doc:text(p, x + 8, y + 14, r, { size = 8.5, color = C.ink, width = half - 80 })
            doc:line(p, x + half - 70, y + 18, x + half - 8, y + 18, C.line, 0.5)
        end
        doc:text(p, x + 8, TOP + 290, _("TOTAL"), { size = 7, bold = true, color = col })
        doc:line(p, x + half - 70, TOP + 292, x + half - 8, TOP + 292, col, 1)
    end
    side(M, _("What I own"), { _("Cash"), _("Checking"), _("Savings"), _("Investments"), _("Retirement"), _("Home"), _("Car"), _("Other"), "", "" }, C.green)
    side(M + half + GAP, _("What I owe"), { _("Credit cards"), _("Car loan"), _("Student loans"), _("Mortgage"), _("Personal loans"), _("Other"), "", "", "", "" }, C.coral)
    local y = TOP + 308
    doc:rect(p, M, y, RR - M, 46, { fill = tint(c, 0.12), stroke = c, width = 1 })
    doc:text(p, M + 10, y + 28, _("Net worth = own - owe"), { size = 13, bold = true, color = c })
    doc:line(p, RR - 130, y + 32, RR - 10, y + 32, c, 1)
    stack(doc, p, c, { { { _("Change since last time"), "lines" }, { _("Notes"), "lines", dash = 3 } } }, y + 54)
end }

page{ id = "no-spend", label = _("No-spend challenge"), tab = "money", group = BUDGET, colour = C.amber, choices = months,
    draw = function(doc, a, c)
        local p = doc:page()
        head(doc, p, MONEY, T(_("No-spend %1"), Planner.MONTHS[a.month]), c, true)
        local y = fields(doc, p, c, TOP + 4, { _("Why"), _("From"), _("To") })
        local half = (RR - M - GAP) / 2
        P.box(doc, p, M, y + 2, half, 92, _("Fine to buy"), C.green, { fill = true })
        P.lines(doc, p, M, y + 2, half, 92, 18)
        P.box(doc, p, M + half + GAP, y + 2, half, 92, _("Not this month"), C.coral, { fill = true })
        P.lines(doc, p, M + half + GAP, y + 2, half, 92, 18)
        -- a circle a day
        local n = Planner.daysIn(a.year, a.month)
        local top = y + 104
        local cw = (RR - M) / 7
        for d = 1, n do
            local col, row = (d - 1) % 7, math.floor((d - 1) / 7)
            local cx, cy = M + col * cw + cw / 2, top + row * 40 + 18
            doc:circle(p, cx, cy, 15, { stroke = c, width = 0.8 })
            doc:text(p, cx - 15, cy + 3, tostring(d), { size = 8, color = C.grey, align = "center", width = 30 })
        end
        local bottom = top + math.ceil(n / 7) * 40 + 6
        stack(doc, p, c, { { { _("Urges and slips"), "lines" }, { _("Saved"), "blank", fill = true }, { _("How it went"), "lines", dash = 3 } } }, bottom)
    end }

page{ id = "paycheck-budget", label = _("Paycheck budget"), tab = "money", group = BUDGET, colour = C.teal, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Paycheck budget"), c, true)
    local y = fields(doc, p, c, TOP + 4, { _("Pay date"), _("Amount"), _("Next pay") })
    local sections = { { _("Bills before next pay"), 6 }, { _("Savings and debt"), 4 }, { _("Food, fuel, fun"), 6 } }
    for k, sec in ipairs(sections) do
        local h = 24 + sec[2] * 18
        P.box(doc, p, M, y, RR - M, h, sec[1], c, { fill = k == 1 })
        doc:text(p, RR - 130, y + 11, _("PLANNED"), { size = 6.3, bold = true, color = C.grey, align = "right", width = 56 })
        doc:text(p, RR - 66, y + 11, _("ACTUAL"), { size = 6.3, bold = true, color = C.grey, align = "right", width = 56 })
        for r = 1, sec[2] do doc:line(p, M + 6, y + 18 + r * 18, RR - 6, y + 18 + r * 18, C.line, 0.4) end
        y = y + h + GAP
    end
    doc:rect(p, M, y, RR - M, H - M - y, { fill = tint(c, 0.12), stroke = c, width = 1 })
    doc:text(p, M + 10, y + 26, _("Left over, carried forward"), { size = 12, bold = true, color = c })
    doc:line(p, RR - 130, y + 30, RR - 10, y + 30, c, 1)
end }

page{ id = "savings-tracker", label = _("Savings tracker"), tab = "money", group = SAVING, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Savings tracker"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Saving for"), _("Target"), _("By"), _("Starting with") })
    -- a jar of 50 boxes to colour in
    local cols, rows = 10, 5
    local bw, bh = (RR - M) / cols, 22
    doc:text(p, M, y + 8, _("COLOUR ONE IN FOR EACH STEP"), { size = 6.3, bold = true, color = c })
    for r = 0, rows - 1 do
        for k = 0, cols - 1 do doc:rect(p, M + k * bw + 1, y + 14 + r * bh, bw - 2, bh - 2, { stroke = tint(c, 0.6), width = 0.6 }) end
    end
    y = y + 14 + rows * bh + 8
    table_(doc, p, c, { { _("Date"), 1 }, { _("Deposit"), 1.2 }, { _("Total"), 1.2 }, { _("Note"), 2.4 } }, y, H - M, 21, { shade = true })
end }

page{ id = "sinking-funds", label = _("Sinking funds"), tab = "money", group = SAVING, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Sinking funds"), c)
    local bw, bh = (RR - M - GAP) / 2, (H - M - TOP - GAP * 2) / 3
    for k = 0, 5 do
        local x, y = M + (k % 2) * (bw + GAP), TOP + math.floor(k / 2) * (bh + GAP)
        P.box(doc, p, x, y, bw, bh, _("Fund"), c, { fill = k % 3 == 0 })
        local yy = fields(doc, p, c, y + 24, { _("Target"), _("Needed by") }, x + 6, x + bw - 6)
        yy = fields(doc, p, c, yy, { _("A month"), _("Saved") }, x + 6, x + bw - 6)
        local sw = (bw - 16) / 12
        for s = 0, 11 do doc:rect(p, x + 8 + s * sw, yy + 2, sw - 2, 12, { stroke = tint(c, 0.5), width = 0.5 }) end
        doc:text(p, x + 8, yy + 26, _("NOTES"), { size = 6.3, bold = true, color = c })
        doc:line(p, x + 8, yy + 40, x + bw - 8, yy + 40, C.line, 0.4)
    end
end }

page{ id = "subscriptions", label = _("Subscriptions"), tab = "money", group = BUDGET, colour = C.pink, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Subscriptions"), c)
    local y = table_(doc, p, c, { { _("Service"), 1.8 }, { _("Cost"), 0.9 }, { _("Every"), 0.9 }, { _("Renews"), 0.9 }, { _("Paid with"), 1 },
        { _("Kind"), 1 }, { _("Keep"), 0.55, check = true }, { _("Cancel"), 0.65, check = true } }, TOP, H - M - 70, 24, { shade = true })
    stack(doc, p, c, { { { _("A month in all"), "blank", fill = true }, { _("A year in all"), "blank", fill = true }, { _("To cancel by"), "lines", dash = 3 } } }, y + GAP)
end }

-- ---- Health and self-care (in Planners)

page{ id = "30-day", label = _("30-day challenge"), tab = "health", group = FITNESS, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("30-day challenge"), c, true)
    local y = fields(doc, p, c, TOP + 4, { _("The challenge"), _("Start"), _("End") })
    P.box(doc, p, M, y, RR - M, 60, _("Why I'm doing this"), c, { fill = true })
    P.lines(doc, p, M, y, RR - M, 60, 18)
    local top = y + 68
    local cw, ch = (RR - M) / 6, 62
    for d = 1, 30 do
        local col, row = (d - 1) % 6, math.floor((d - 1) / 6)
        local x, yy = M + col * cw, top + row * ch
        doc:rect(p, x + 2, yy + 2, cw - 4, ch - 4, { stroke = tint(c, 0.5), width = 0.6 })
        doc:text(p, x + 7, yy + 14, tostring(d), { size = 9, bold = true, color = c })
        for s = 1, 5 do doc:circle(p, x + 2 + (cw - 4) * s / 6, yy + ch - 12, 3, { stroke = tint(c, 0.5), width = 0.5 }) end
    end
    stack(doc, p, c, { { { _("At the end"), "lines", dash = 3 } } }, top + 5 * ch + 4)
end }

page{ id = "body-measurements", label = _("Body measurements"), tab = "health", group = BODY, colour = C.teal, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Body measurements"), c, true)
    local y = table_(doc, p, c, { { _("Date"), 1 }, { _("Week"), 0.6 }, { _("Weight"), 0.9 }, { _("Waist"), 0.8 }, { _("Hips"), 0.8 },
        { _("Chest"), 0.8 }, { _("Arms"), 0.8 }, { _("Thighs"), 0.8 }, { _("Other"), 0.9 } }, TOP, H - M - 110, 24, { shade = true })
    stack(doc, p, c, { { { _("Goals"), "lines", fill = true }, { _("Notes"), "lines" } } }, y + GAP)
end }

page{ id = "cardio-log", label = _("Cardio log"), tab = "health", group = FITNESS, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Cardio log"), c, true)
    local y = table_(doc, p, c, { { _("Date"), 0.8 }, { _("Run, ride, swim…"), 1.6 }, { _("Time"), 0.8 }, { _("Distance"), 0.9 },
        { _("Heart rate / effort"), 1.2 }, { _("Warm-up, cool-down"), 1.6 }, { _("Felt 1–5"), 0.7 } }, TOP, H - M - 60, 24, { shade = true })
    fields(doc, p, c, y + 14, { _("This week: time"), _("Distance"), _("Sessions") })
end }

page{ id = "daily-wellness", label = _("Daily wellness"), tab = "health", group = WELLBEING, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Daily wellness"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Bedtime"), _("Woke up"), _("Hours"), _("Slept well? 1–5") })
    doc:text(p, M, y + 10, _("WATER"), { size = 6.3, bold = true, color = c })
    for k = 0, 7 do doc:circle(p, M + 60 + k * 26, y + 6, 9, { stroke = C.blue, width = 0.8 }) end
    y = y + 26
    stack(doc, p, c, {
        { weight = 0.9, { _("Movement"), "lines" }, { _("Mood and energy"), "scale", o = { rows = { _("Mood"), _("Energy"), _("Calm") } } } },
        { weight = 1.4, { _("Breakfast"), "lines" }, { _("Lunch"), "lines" }, { _("Dinner"), "lines" }, { _("Snacks"), "lines" } },
        { weight = 0.8, { _("Grateful for"), "numbered", fill = true } },
    }, y)
end }

page{ id = "fitness-goals", label = _("Fitness goals"), tab = "health", group = FITNESS, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Fitness goals"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Start"), _("Target date"), _("Check in every") })
    stack(doc, p, c, {
        { weight = 0.8, { _("The goal"), "lines", fill = true }, { _("Why"), "lines" } },
        { weight = 1, { _("Where I start"), "lines" }, { _("Where I want to be"), "lines" } },
        { weight = 1.2, { _("Each week I'll"), "checks" }, { _("Milestones"), "numbered" } },
        { weight = 0.7, { _("Rewards"), "lines", dash = 3 } },
    }, y + 4)
end }

page{ id = "food-diary", label = _("Food diary"), tab = "health", group = FOOD, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Food diary"), c)
    local meals = { _("Breakfast"), _("Snack"), _("Lunch"), _("Snack"), _("Dinner"), _("Evening") }
    local y = table_(doc, p, c, { { _("Meal"), 1.1, label_rows = meals }, { _("Time"), 0.6 }, { _("What I ate and drank"), 3 }, { _("Hungry / full"), 1 },
        { _("Felt"), 0.9 } }, TOP, TOP + 18 + 6 * 54, 54, { shade = true })
    doc:text(p, M, y + 16, _("WATER"), { size = 6.3, bold = true, color = c })
    for k = 0, 7 do doc:circle(p, M + 60 + k * 26, y + 12, 9, { stroke = C.blue, width = 0.8 }) end
    stack(doc, p, c, { { { _("Notes"), "lines", dash = 3 } } }, y + 32)
end }

page{ id = "grocery-list", label = _("Grocery list"), tab = "health", group = FOOD, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Grocery list"), c)
    stack(doc, p, c, {
        { weight = 1, { _("Fruit and vegetables"), "checks", fill = true }, { _("Meat and fish"), "checks" } },
        { weight = 1, { _("Dairy and eggs"), "checks" }, { _("Bread and grains"), "checks" } },
        { weight = 1, { _("Cupboard"), "checks" }, { _("Frozen"), "checks" } },
        { weight = 0.8, { _("Household"), "checks" }, { _("Other"), "checks", dash = 3 } },
    })
end }

page{ id = "meal-plan", label = _("Meal plan"), tab = "health", group = FOOD, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Meal plan"), c)
    local days = {}
    for i, d in ipairs(Planner.DAYS) do days[i] = d end
    local y = table_(doc, p, c, { { _("Day"), 1, label_rows = days }, { _("Breakfast"), 1.4 }, { _("Lunch"), 1.4 }, { _("Dinner"), 1.6 }, { _("Snacks"), 1 } },
        TOP, TOP + 18 + 7 * 48, 48, { shade = true })
    stack(doc, p, c, { { { _("To buy"), "checks" }, { _("Prep ahead"), "checks", dash = 3 } } }, y + GAP)
end }

page{ id = "mood-tracker", label = _("Mood tracker"), tab = "health", group = WELLBEING, colour = C.purple, choices = months,
    draw = function(doc, a, c)
        local p = doc:page()
        head(doc, p, HEALTH, T(_("Mood, %1"), Planner.MONTHS[a.month]), c, true)
        local moods = { { _("Great"), C.green }, { _("Good"), C.teal }, { _("Okay"), C.amber }, { _("Low"), C.blue }, { _("Hard"), C.coral } }
        for i, m in ipairs(moods) do
            doc:rect(p, M + (i - 1) * 76, TOP, 12, 12, { fill = m[2] })
            doc:text(p, M + (i - 1) * 76 + 16, TOP + 10, m[1], { size = 8.5, color = C.ink })
        end
        local n = Planner.daysIn(a.year, a.month)
        local rh = (H - M - TOP - 30) / n
        for d = 1, n do
            local y = TOP + 22 + (d - 1) * rh
            local wd = Planner.weekday(a.year, a.month, d)
            doc:text(p, M, y + rh - 3, T("%1 %2", d, Planner.DAYS[wd]:sub(1, 2)), { size = 7, bold = wd >= 6, color = C.ink })
            doc:rect(p, M + 40, y + 1, rh - 2, rh - 2, { stroke = tint(c, 0.5), width = 0.5 })
            doc:line(p, M + 40 + rh + 4, y + rh - 1, RR, y + rh - 1, C.line, 0.3)
        end
    end }

page{ id = "recipe", label = _("Recipe"), tab = "health", group = FOOD, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Recipe"), c, true)
    local y = fields(doc, p, c, TOP + 4, { _("Name"), _("Serves"), _("Prep"), _("Cook") })
    local w = (RR - M - GAP) * 0.4
    P.box(doc, p, M, y, w, H - M - y - 90, _("Ingredients"), c, { fill = true })
    fill(doc, p, M, y, w, H - M - y - 90, "checks", c)
    P.box(doc, p, M + w + GAP, y, RR - M - w - GAP, H - M - y - 90, _("Method"), c)
    fill(doc, p, M + w + GAP, y, RR - M - w - GAP, H - M - y - 90, "numbered", c)
    stack(doc, p, c, { { { _("Notes, changes"), "lines" }, { _("Rating"), "scale", o = { rows = { _("How good") } } } } }, H - M - 82)
end }

page{ id = "self-care-menu", label = _("Self-care menu"), tab = "health", group = WELLBEING, colour = C.pink, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Self-care menu"), c, true)
    local courses = { { _("Five minutes"), C.teal }, { _("Half an hour"), C.blue }, { _("An afternoon"), C.purple },
        { _("With people"), C.amber }, { _("Alone"), C.green }, { _("When it's hard"), C.coral } }
    local bw, bh = (RR - M - GAP) / 2, (H - M - TOP - GAP * 2) / 3
    for i, co in ipairs(courses) do
        local x, y = M + ((i - 1) % 2) * (bw + GAP), TOP + math.floor((i - 1) / 2) * (bh + GAP)
        P.box(doc, p, x, y, bw, bh, co[1], co[2], { fill = true })
        fill(doc, p, x, y, bw, bh, "checks", co[2])
    end
end }

page{ id = "sleep-tracker", label = _("Sleep tracker"), tab = "health", group = BODY, colour = C.blue, choices = months,
    draw = function(doc, a, c)
        local p = doc:page()
        head(doc, p, HEALTH, T(_("Sleep, %1"), Planner.MONTHS[a.month]), c, true)
        local n = Planner.daysIn(a.year, a.month)
        local hours = { "9p", "10", "11", "12a", "1", "2", "3", "4", "5", "6", "7", "8", "9a" }
        local lw = 30
        local cw = (RR - M - lw - 60) / #hours
        for k, h in ipairs(hours) do
            doc:text(p, M + lw + (k - 1) * cw, TOP + 8, h, { size = 6, bold = true, color = c, align = "center", width = cw })
        end
        doc:text(p, RR - 56, TOP + 8, _("HRS  1–5"), { size = 6, bold = true, color = c, width = 56 })
        local rh = (H - M - TOP - 16) / n
        for d = 1, n do
            local y = TOP + 14 + (d - 1) * rh
            doc:text(p, M, y + rh - 3, tostring(d), { size = 7, bold = Planner.weekday(a.year, a.month, d) >= 6, color = C.ink, width = 20, align = "right" })
            for k = 1, #hours do doc:rect(p, M + lw + (k - 1) * cw, y, cw, rh, { stroke = tint(c, 0.3), width = 0.3, fill = d % 2 == 0 and tint(c, 0.04) or nil }) end
            doc:line(p, RR - 56, y + rh - 1, RR - 30, y + rh - 1, C.line, 0.4)
            doc:line(p, RR - 26, y + rh - 1, RR, y + rh - 1, C.line, 0.4)
        end
    end }

page{ id = "workout-plan", label = _("Weekly workout plan"), tab = "health", group = FITNESS, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Weekly workout plan"), c)
    local days = {}
    for i, d in ipairs(Planner.DAYS) do days[i] = d end
    local y = table_(doc, p, c, { { _("Day"), 1, label_rows = days }, { _("Workout"), 2.2 }, { _("Focus"), 1 }, { _("Time"), 0.7 }, { _("Done"), 0.5, check = true } },
        TOP, TOP + 18 + 7 * 50, 50, { shade = true })
    stack(doc, p, c, { { { _("This week's goal"), "lines", fill = true }, { _("Notes"), "lines", dash = 3 } } }, y + GAP)
end }

page{ id = "weight-tracker", label = _("Weight tracker"), tab = "health", group = BODY, colour = C.teal, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Weight tracker"), c, true)
    local y = fields(doc, p, c, TOP + 4, { _("Start"), _("Goal"), _("By") })
    -- a chart to plot on: 12 weeks across
    local ch = 190
    doc:rect(p, M + 24, y, RR - M - 24, ch, { stroke = tint(c, 0.6), width = 0.8 })
    for r = 1, 9 do doc:line(p, M + 24, y + r * ch / 10, RR, y + r * ch / 10, C.faint, 0.4) end
    for k = 1, 12 do
        local x = M + 24 + (k - 0.5) * (RR - M - 24) / 12
        doc:line(p, x, y, x, y + ch, C.faint, 0.3)
        doc:text(p, x - 10, y + ch + 10, T("W%1", k), { size = 6, color = C.grey, align = "center", width = 20 })
    end
    table_(doc, p, c, { { _("Week"), 0.6 }, { _("Date"), 1 }, { _("Weight"), 1 }, { _("Change"), 1 }, { _("Notes"), 3 } }, y + ch + 18, H - M, 21, { shade = true })
end }

page{ id = "workout-log", label = _("Workout log"), tab = "health", group = FITNESS, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Workout log"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Workout"), _("Time"), _("Felt 1–5") })
    y = table_(doc, p, c, { { _("Exercise"), 2.4 }, { _("Set 1"), 1 }, { _("Set 2"), 1 }, { _("Set 3"), 1 }, { _("Set 4"), 1 }, { _("Notes"), 1.6 } },
        y, H - M - 80, 26, { shade = true })
    stack(doc, p, c, { { { _("Warm-up, cool-down"), "lines" }, { _("Next time"), "lines", dash = 3 } } }, y + GAP)
end }

page{ id = "year-in-pixels", label = _("Year in pixels"), tab = "health", group = WELLBEING, colour = C.purple, choices = years,
    draw = function(doc, y, c)
        local p = doc:page()
        head(doc, p, HEALTH, T(_("%1 in pixels"), y), c, true)
        local moods = { { _("Great"), C.green }, { _("Good"), C.teal }, { _("Okay"), C.amber }, { _("Low"), C.blue }, { _("Hard"), C.coral } }
        for i, m in ipairs(moods) do
            doc:rect(p, M + (i - 1) * 76, TOP, 12, 12, { fill = m[2] })
            doc:text(p, M + (i - 1) * 76 + 16, TOP + 10, m[1], { size = 8.5, color = C.ink })
        end
        local top = TOP + 22
        local lw = 16
        local cw = (RR - M - lw) / 12
        local rh = (H - M - top - 60) / 31
        for m = 1, 12 do
            doc:text(p, M + lw + (m - 1) * cw, top + 8, Planner.MONTHS[m]:sub(1, 1), { size = 7, bold = true, color = c, align = "center", width = cw })
        end
        for d = 1, 31 do
            local yy = top + 12 + (d - 1) * rh
            doc:text(p, M, yy + rh - 2, tostring(d), { size = 5.5, color = C.grey, width = lw - 2, align = "right" })
            for m = 1, 12 do
                if d <= Planner.daysIn(y, m) then
                    doc:rect(p, M + lw + (m - 1) * cw + 1, yy + 0.5, cw - 2, rh - 1, { stroke = tint(c, 0.35), width = 0.4 })
                end
            end
        end
        stack(doc, p, c, { { { _("Notes"), "lines", dash = 3 } } }, top + 12 + 31 * rh + 6)
    end }

-- ------------------------------------------------------------ whimsy: doodles

-- Little drawings for the playful pages below (each made of the PDF's lines,
-- circles and paths, so they stay sharp and colour or grey as the page is).
local D = {}
Pages.D = D

local function ring(cx, cy, r, n, f)
    local pts = {}
    for k = 0, n - 1 do
        local a = 2 * math.pi * k / n - math.pi / 2
        local rr = f and f(k) or r
        pts[#pts + 1] = cx + rr * math.cos(a)
        pts[#pts + 1] = cy + rr * math.sin(a)
    end
    return pts
end

--- A five-pointed star.
function D.star(doc, p, cx, cy, r, c, o)
    o = o or {}
    doc:path(p, ring(cx, cy, r, 10, function(k) return k % 2 == 0 and r or r * 0.45 end),
        { close = true, fill = o.fill and tint(c, o.fill) or nil, stroke = c, width = o.width or 0.8 })
end

--- A four-pointed sparkle.
function D.sparkle(doc, p, cx, cy, r, c)
    doc:path(p, ring(cx, cy, r, 8, function(k) return k % 2 == 0 and r or r * 0.25 end), { close = true, fill = c })
end

--- A sun: a disc and its rays.
function D.sun(doc, p, cx, cy, r, c)
    doc:circle(p, cx, cy, r, { fill = tint(c, 0.35), stroke = c, width = 1 })
    for k = 0, 11 do
        local a = k * math.pi / 6
        doc:line(p, cx + (r + 3) * math.cos(a), cy + (r + 3) * math.sin(a), cx + (r + (k % 2 == 0 and 9 or 6)) * math.cos(a),
            cy + (r + (k % 2 == 0 and 9 or 6)) * math.sin(a), c, 1.1)
    end
end

--- A cloud about `w` wide, its base at `y`.
function D.cloud(doc, p, x, y, w, c, t)
    local f = tint(c, t or 0.18)
    local u = w / 6
    doc:circle(p, x + 1.6 * u, y - 1.0 * u, 1.1 * u, { fill = f })
    doc:circle(p, x + 3.0 * u, y - 1.6 * u, 1.5 * u, { fill = f })
    doc:circle(p, x + 4.5 * u, y - 1.0 * u, 1.1 * u, { fill = f })
    doc:rect(p, x + 0.6 * u, y - 1.0 * u, 4.9 * u, 1.0 * u, { fill = f })
end

--- The moon at `phase` (0 new, 0.5 full, 1 new again): its lit part filled.
function D.moon(doc, p, cx, cy, r, phase, c)
    doc:circle(p, cx, cy, r, { stroke = tint(c, 0.5), width = 0.6 })
    local k = math.cos(2 * math.pi * phase)
    local side = phase < 0.5 and 1 or -1
    local pts = {}
    for i = 0, 16 do
        local a = -math.pi / 2 + math.pi * i / 16
        pts[#pts + 1] = cx + side * r * math.cos(a); pts[#pts + 1] = cy + r * math.sin(a)
    end
    for i = 16, 0, -1 do
        local a = -math.pi / 2 + math.pi * i / 16
        pts[#pts + 1] = cx + side * r * math.cos(a) * k; pts[#pts + 1] = cy + r * math.sin(a)
    end
    if math.abs(phase - 0) > 0.02 and math.abs(phase - 1) > 0.02 then doc:path(p, pts, { close = true, fill = tint(c, 0.7) }) end
end

--- How far round the moon is on day y-m-d (0 new … 0.5 full … 1), from a new moon of 6 Jan 2000.
function Pages.moonPhase(y, m, d)
    local t = os.time{ year = y, month = m, day = d, hour = 12 }
    local t0 = os.time{ year = 2000, month = 1, day = 6, hour = 18, min = 14 }
    local days = (t - t0) / 86400
    local ph = (days / 29.530588853) % 1
    return ph
end

--- A heart.
function D.heart(doc, p, cx, cy, s, c, filled)
    local pts = {}
    for i = 0, 40 do
        local t = 2 * math.pi * i / 40
        local x = 16 * math.sin(t) ^ 3
        local y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        pts[#pts + 1] = cx + x * s / 16; pts[#pts + 1] = cy - y * s / 16
    end
    doc:path(p, pts, { close = true, fill = filled and tint(c, 0.6) or nil, stroke = c, width = 0.8 })
end

--- A flower of `n` petals.
function D.flower(doc, p, cx, cy, r, n, c, o)
    o = o or {}
    for k = 0, n - 1 do
        local a = 2 * math.pi * k / n
        doc:circle(p, cx + r * 0.62 * math.cos(a), cy + r * 0.62 * math.sin(a), r * 0.42,
            { fill = o.empty and nil or tint(c, 0.3), stroke = c, width = 0.6 })
    end
    doc:circle(p, cx, cy, r * 0.3, { fill = o.empty and C.white or tint(C.amber, 0.7), stroke = o.empty and c or C.amber, width = 0.6 })
end

--- A leaf from (x, y), `len` long, pointing at `angle` (radians).
function D.leaf(doc, p, x, y, len, angle, c, filled)
    local pts = {}
    for i = 0, 12 do
        local t = i / 12
        local w = math.sin(math.pi * t) * len * 0.28
        pts[#pts + 1] = t * len; pts[#pts + 1] = w
    end
    for i = 12, 0, -1 do
        local t = i / 12
        pts[#pts + 1] = t * len; pts[#pts + 1] = -math.sin(math.pi * t) * len * 0.28
    end
    for i = 1, #pts, 2 do
        local px, py = pts[i], pts[i + 1]
        pts[i] = x + px * math.cos(angle) - py * math.sin(angle)
        pts[i + 1] = y + px * math.sin(angle) + py * math.cos(angle)
    end
    doc:path(p, pts, { close = true, fill = filled and tint(c, 0.35) or nil, stroke = c, width = 0.6 })
end

--- A wavy line from x1 to x2 at y.
function D.wave(doc, p, x1, x2, y, amp, c, width, step)
    local pts = {}
    step = step or 10
    for x = x1, x2, 2 do pts[#pts + 1] = x; pts[#pts + 1] = y + amp * math.sin((x - x1) * math.pi / step) end
    doc:path(p, pts, { stroke = c, width = width or 0.8 })
end

--- A strip of washi tape, `w` × `h`, turned by `angle`, its ends torn.
function D.tape(doc, p, cx, cy, w, h, angle, c)
    local pts = {}
    local hw, hh = w / 2, h / 2
    local function add(x, y)
        pts[#pts + 1] = cx + x * math.cos(angle) - y * math.sin(angle)
        pts[#pts + 1] = cy + x * math.sin(angle) + y * math.cos(angle)
    end
    add(-hw, -hh); add(hw, -hh)
    for k = 1, 5 do add(hw + (k % 2 == 1 and -3 or 0), -hh + h * k / 6) end
    add(hw, hh); add(-hw, hh)
    for k = 5, 1, -1 do add(-hw + (k % 2 == 1 and 3 or 0), -hh + h * k / 6) end
    doc:path(p, pts, { close = true, fill = tint(c, 0.32) })
    -- (its pattern: little dots along it)
    for k = -2, 2 do
        local x, y = k * w / 6, 0
        doc:circle(p, cx + x * math.cos(angle) - y * math.sin(angle), cy + x * math.sin(angle) + y * math.cos(angle), 1.2, { fill = tint(c, 0.7) })
    end
end

--- A mug with steam over it.
function D.mug(doc, p, x, y, s, c)
    doc:path(p, { x, y, x + s, y, x + s * 0.9, y + s * 1.1, x + s * 0.1, y + s * 1.1 }, { close = true, fill = tint(c, 0.25), stroke = c, width = 0.9 })
    doc:circle(p, x + s * 1.05, y + s * 0.45, s * 0.22, { stroke = c, width = 0.9 })
    for k = 0, 2 do
        local sx = x + s * (0.25 + k * 0.25)
        local pts = {}
        for i = 0, 8 do pts[#pts + 1] = sx + 2 * math.sin(i * 0.8); pts[#pts + 1] = y - 4 - i * 1.6 end
        doc:path(p, pts, { stroke = tint(c, 0.6), width = 0.7 })
    end
end

--- A book's spine standing at (x, y), w × h.
function D.spine(doc, p, x, y, w, h, c, o)
    o = o or {}
    doc:rect(p, x, y, w, h, { fill = o.empty and nil or tint(c, 0.25), stroke = c, width = 0.7 })
    doc:line(p, x + 1, y + h * 0.12, x + w - 1, y + h * 0.12, c, 0.5)
    doc:line(p, x + 1, y + h * 0.88, x + w - 1, y + h * 0.88, c, 0.5)
end

--- A water drop.
function D.drop(doc, p, cx, cy, r, c, filled)
    local pts = { cx, cy - r * 1.8 }
    for i = 0, 12 do
        local a = -math.pi * 0.15 + math.pi * 1.3 * i / 12
        pts[#pts + 1] = cx + r * math.cos(a); pts[#pts + 1] = cy + r * math.sin(a)
    end
    doc:path(p, pts, { close = true, fill = filled and tint(c, 0.4) or nil, stroke = c, width = 0.7 })
end

--- A face: `mood` 1 (sad) to 5 (happy).
function D.face(doc, p, cx, cy, r, mood, c)
    doc:circle(p, cx, cy, r, { stroke = c, width = 0.7 })
    doc:circle(p, cx - r * 0.35, cy - r * 0.2, r * 0.08, { fill = c })
    doc:circle(p, cx + r * 0.35, cy - r * 0.2, r * 0.08, { fill = c })
    local bend = (mood - 3) * 0.12
    local pts = {}
    for i = 0, 8 do
        local t = -1 + i / 4
        pts[#pts + 1] = cx + t * r * 0.45; pts[#pts + 1] = cy + r * 0.35 + bend * r * (1 - t * t)
    end
    doc:path(p, pts, { stroke = c, width = 0.7 })
end

--- A flowerpot, its rim at y.
function D.pot(doc, p, cx, y, w, c)
    doc:path(p, { cx - w / 2, y, cx + w / 2, y, cx + w * 0.38, y + w * 0.8, cx - w * 0.38, y + w * 0.8 }, { close = true, fill = tint(c, 0.4), stroke = c, width = 0.8 })
    doc:rect(p, cx - w * 0.55, y - 4, w * 1.1, 5, { fill = tint(c, 0.6) })
end

--- Little stars sprinkled in a box (the same each time: a page's own pattern).
function D.sprinkle(doc, p, x, y, w, h, n, c, seed)
    local r = seed or 7
    local function rnd() r = (r * 1103515245 + 12345) % 2147483648; return r / 2147483648 end
    for _k = 1, n do
        local sx, sy = x + rnd() * w, y + rnd() * h
        if rnd() < 0.5 then D.sparkle(doc, p, sx, sy, 2.5 + rnd() * 2, tint(c, 0.6)) else doc:circle(p, sx, sy, 0.9, { fill = tint(c, 0.6) }) end
    end
end

--- A whimsical page's header: the title in the middle with a doodle each side, a wavy rule under it.
local function playHead(doc, p, kicker, title, c, left, right, nodate)
    doc:text(p, M, 30, kicker:upper(), { size = 7, bold = true, color = c })
    if not nodate then
        doc:text(p, RR - 116, 30, _("Date"), { size = 7.5, bold = true, color = C.grey })
        doc:line(p, RR - 92, 30, RR, 30, C.line, 0.6)
    end
    doc:text(p, M, 58, title, { size = 22, bold = true, color = c, align = "center", width = RR - M })
    local tw = require("gzreader_pdfwriter").width(title, 22, true)
    if left then left(W / 2 - tw / 2 - 22, 50) end
    if right then right(W / 2 + tw / 2 + 22, 50) end
    D.wave(doc, p, M, RR, 70, 1.6, c, 1.2, 9)
end
Pages.playHead = playHead

-- ------------------------------------------------------------ whimsy: days

local DAY, WEEK, MONTH = _("Day"), _("Week"), _("Month")

page{ id = "sunny-day", playful = true, label = _("Sunny day"), tab = "plan", group = DAY, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    playHead(doc, p, _("Day"), _("Sunny day"), c, function(x, y) D.sun(doc, p, x, y - 6, 8, c) end,
        function(x, y) D.cloud(doc, p, x - 10, y, 28, C.blue, 0.3) end)
    -- three stars for the three things that matter
    doc:text(p, M, TOP + 6, _("THREE THINGS THAT MATTER"), { size = 6.5, bold = true, color = c })
    for k = 0, 2 do
        local y = TOP + 22 + k * 24
        D.star(doc, p, M + 8, y, 7, c, { fill = 0.35 })
        doc:line(p, M + 22, y + 6, RR, y + 6, C.line, 0.5)
    end
    -- the day in three parts, each with its sky
    local top = TOP + 96
    local parts = { { _("Morning"), function(x, y) D.sun(doc, p, x, y, 6, C.amber) end, C.amber },
        { _("Afternoon"), function(x, y) D.sun(doc, p, x - 3, y - 2, 5, C.amber); D.cloud(doc, p, x - 6, y + 6, 20, C.blue, 0.35) end, C.coral },
        { _("Evening"), function(x, y) D.moon(doc, p, x, y, 7, 0.3, C.purple); D.sparkle(doc, p, x + 12, y - 6, 3, C.purple) end, C.purple } }
    local ph = 118
    for k, part in ipairs(parts) do
        local y = top + (k - 1) * (ph + GAP)
        doc:rect(p, M, y, RR - M, ph, { fill = tint(part[3], 0.06), stroke = tint(part[3], 0.5), width = 0.8 })
        doc:text(p, M + 38, y + 17, part[1]:upper(), { size = 7, bold = true, color = part[3] })
        part[2](M + 16, y + 15)
        for r = 1, 5 do doc:line(p, M + 8, y + 18 + r * 19, RR - 8, y + 18 + r * 19, C.line, 0.4) end
    end
    local y = top + 3 * (ph + GAP)
    doc:text(p, M, y + 10, _("WATER"), { size = 6.5, bold = true, color = C.blue })
    for k = 0, 7 do D.drop(doc, p, M + 50 + k * 20, y + 8, 5, C.blue) end
    D.heart(doc, p, RR - 160, y + 6, 7, C.pink)
    doc:text(p, RR - 148, y + 10, _("GRATEFUL FOR"), { size = 6.5, bold = true, color = C.pink })
    doc:line(p, RR - 90, y + 11, RR, y + 11, C.line, 0.5)
end }

page{ id = "cosy-day", playful = true, label = _("Cosy day"), tab = "plan", group = DAY, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    playHead(doc, p, _("Day"), _("Cosy day"), c, function(x, y) D.mug(doc, p, x - 10, y - 12, 14, c) end,
        function(x, y) D.heart(doc, p, x, y - 6, 8, C.pink, true) end)
    -- how I feel: five faces to circle
    doc:text(p, M, TOP + 8, _("HOW I FEEL"), { size = 6.5, bold = true, color = c })
    for k = 1, 5 do D.face(doc, p, M + 70 + (k - 1) * 28, TOP + 5, 9, k, c) end
    doc:text(p, RR - 120, TOP + 8, _("ENERGY"), { size = 6.5, bold = true, color = c })
    for k = 0, 4 do doc:rect(p, RR - 80 + k * 16, TOP - 1, 12, 12, { stroke = c, width = 0.6, fill = tint(c, 0.06 + k * 0.08) }) end
    -- three sticky notes, a little tilted
    local nw = (RR - M - 2 * 12) / 3
    for k = 0, 2 do
        local x, y = M + k * (nw + 12), TOP + 30
        local cs = { C.amber, C.pink, C.teal }
        local a = ({ -0.04, 0.03, -0.02 })[k + 1]
        local function pt(dx, dy) return x + dx * math.cos(a) - dy * math.sin(a), y + dx * math.sin(a) + dy * math.cos(a) end
        local x1, y1 = pt(0, 0); local x2, y2 = pt(nw, 0); local x3, y3 = pt(nw, 100); local x4, y4 = pt(0, 100)
        doc:path(p, { x1, y1, x2, y2, x3, y3, x4, y4 }, { close = true, fill = tint(cs[k + 1], 0.22), stroke = tint(cs[k + 1], 0.6), width = 0.6 })
        doc:text(p, x + 6, y + 14, T(_("TODAY'S %1"), ({ _("ONE"), _("TWO"), _("THREE") })[k + 1]), { size = 6.3, bold = true, color = cs[k + 1] })
        D.tape(doc, p, x + nw / 2, y, 34, 9, a * 3, cs[(k + 1) % 3 + 1])
    end
    -- a cloud to empty your head into
    local top = TOP + 146
    local cw_ = 300
    D.cloud(doc, p, W / 2 - cw_ / 2, top + 168, cw_, C.blue, 0.12)
    doc:text(p, M, top + 60, _("BRAIN DUMP"), { size = 6.5, bold = true, color = C.blue, align = "center", width = RR - M })
    for r = 1, 4 do doc:line(p, W / 2 - 110, top + 64 + r * 22, W / 2 + 110, top + 64 + r * 22, tint(C.blue, 0.4), 0.4) end
    stack(doc, p, c, { { { _("Little joys"), "lines", fill = true }, { _("Tomorrow"), "checks", dash = 3 } } }, top + 178)
end }

page{ id = "garden-day", playful = true, label = _("Garden day"), tab = "plan", group = DAY, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    playHead(doc, p, _("Day"), _("Garden day"), c, function(x, y) D.flower(doc, p, x, y - 6, 9, 6, C.pink) end,
        function(x, y) D.leaf(doc, p, x - 6, y - 4, 18, -0.6, c, true) end)
    -- a vine of tasks: each a leaf to fill in when done
    local x0 = M + 20
    local top, bottom = TOP + 6, H - M - 120
    local vine = {}
    for y = top, bottom, 3 do vine[#vine + 1] = x0 + 6 * math.sin((y - top) / 28); vine[#vine + 1] = y end
    doc:path(p, vine, { stroke = c, width = 1.4 })
    local n = 0
    for y = top + 14, bottom - 10, 26 do
        n = n + 1
        local vx = x0 + 6 * math.sin((y - top) / 28)
        D.leaf(doc, p, vx, y, 18, n % 2 == 0 and math.pi * 0.85 or -0.2, c)
        doc:line(p, x0 + 30, y + 4, M + (RR - M) * 0.6, y + 4, C.line, 0.5)
    end
    doc:text(p, x0 + 30, top + 2, _("TO DO: FILL A LEAF WHEN IT'S DONE"), { size = 6.3, bold = true, color = c })
    -- the right side: a pot with what's growing
    local rx = M + (RR - M) * 0.64
    P.box(doc, p, rx, top, RR - rx, 150, _("Growing today"), c, { fill = true })
    P.lines(doc, p, rx, top, RR - rx, 150, 20)
    P.box(doc, p, rx, top + 158, RR - rx, bottom - top - 158, _("Notes"), c)
    P.lines(doc, p, rx, top + 158, RR - rx, bottom - top - 158, 20)
    -- along the bottom: a row of pots, one for each glass of water
    local y = H - M - 70
    doc:text(p, M, y - 18, _("WATER THE GARDEN (A POT A GLASS)"), { size = 6.3, bold = true, color = C.blue })
    for k = 0, 7 do
        local cx = M + 22 + k * ((RR - M - 30) / 8)
        D.pot(doc, p, cx, y + 30, 22, C.coral)
        doc:line(p, cx, y + 26, cx, y + 6, c, 0.8)
        D.leaf(doc, p, cx, y + 14, 10, -0.7, c)
    end
end }

-- ------------------------------------------------------------ whimsy: weeks

page{ id = "washi-week", playful = true, label = _("Washi week"), tab = "plan", group = WEEK, colour = C.pink, draw = function(doc, _a, c)
    local p = doc:page()
    playHead(doc, p, _("Week"), _("Washi week"), c, function(x, y) D.sparkle(doc, p, x, y - 6, 6, C.amber) end,
        function(x, y) D.sparkle(doc, p, x, y - 6, 6, C.teal) end)
    local cs = { C.coral, C.amber, C.green, C.teal, C.blue, C.purple, C.pink }
    local bw = (RR - M - GAP) / 2
    local bh = (H - M - TOP - 3 * GAP) / 4
    for i = 1, 8 do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local x, y = M + col * (bw + GAP), TOP + 6 + row * (bh + GAP)
        local cc = cs[i] or c
        doc:rect(p, x, y, bw, bh - 6, { stroke = tint(cc, 0.5), width = 0.7 })
        D.tape(doc, p, x + 40, y, 64, 12, (i % 2 == 0) and 0.05 or -0.06, cc)
        doc:text(p, x + 10, y + 4, i <= 7 and Planner.DAYS[i]:upper() or _("THIS WEEK'S SPARKLE"), { size = 6.8, bold = true, color = C.ink })
        for r = 1, 4 do doc:line(p, x + 8, y + 12 + r * 19, x + bw - 8, y + 12 + r * 19, C.line, 0.4) end
        if i == 8 then D.sprinkle(doc, p, x + bw - 50, y + 10, 40, bh - 30, 8, C.amber, 3) end
    end
end }

page{ id = "weather-week", playful = true, label = _("Weather week"), tab = "plan", group = WEEK, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    playHead(doc, p, _("Week"), _("Weather week"), c, function(x, y) D.cloud(doc, p, x - 14, y, 28, c, 0.35) end,
        function(x, y) D.sun(doc, p, x, y - 6, 7, C.amber) end)
    doc:text(p, M, TOP + 6, _("CIRCLE THE SKY THAT FITS YOUR DAY"), { size = 6.3, bold = true, color = c })
    local rh = (H - M - TOP - 16) / 7
    for i = 1, 7 do
        local y = TOP + 14 + (i - 1) * rh
        doc:rect(p, M, y, RR - M, rh - 4, { fill = i % 2 == 0 and tint(c, 0.05) or nil, stroke = tint(c, 0.4), width = 0.6 })
        doc:text(p, M + 8, y + 16, Planner.DAYS[i], { size = 10, bold = true, color = c })
        -- four skies: sun, sun and cloud, rain, storm
        local sx = M + 14
        local sy = y + rh / 2 + 6
        D.sun(doc, p, sx + 6, sy, 5, C.amber)
        D.sun(doc, p, sx + 36, sy - 2, 4, C.amber); D.cloud(doc, p, sx + 30, sy + 6, 18, c, 0.4)
        D.cloud(doc, p, sx + 54, sy + 2, 18, C.grey, 0.4)
        for k = 0, 2 do doc:line(p, sx + 58 + k * 5, sy + 4, sx + 56 + k * 5, sy + 9, c, 0.7) end
        D.cloud(doc, p, sx + 78, sy + 2, 18, C.grey, 0.6)
        doc:path(p, { sx + 88, sy + 2, sx + 85, sy + 7, sx + 89, sy + 7, sx + 86, sy + 12 }, { stroke = C.amber, width = 0.9 })
        local lx = M + 120
        for r = 1, 3 do doc:line(p, lx, y + 4 + r * (rh - 8) / 3.3, RR - 8, y + 4 + r * (rh - 8) / 3.3, C.line, 0.4) end
    end
end }

page{ id = "bookshelf-week", playful = true, label = _("Bookshelf week"), tab = "plan", group = WEEK, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    playHead(doc, p, _("Week"), _("Bookshelf week"), c, function(x, y) D.spine(doc, p, x - 6, y - 16, 9, 20, C.teal) end,
        function(x, y) D.spine(doc, p, x - 4, y - 18, 9, 22, C.coral) end)
    -- seven books on a shelf: each a day, its tasks written along it
    local cs = { C.coral, C.amber, C.green, C.teal, C.blue, C.purple, C.pink }
    local top, sh = TOP + 6, 300
    local bw = (RR - M - 6 * 6) / 7
    for i = 1, 7 do
        local x = M + (i - 1) * (bw + 6)
        local h = sh - (i % 3) * 10
        D.spine(doc, p, x, top + sh - h, bw, h, cs[i], { empty = true })
        doc:rect(p, x, top + sh - h, bw, h * 0.12, { fill = tint(cs[i], 0.35) })
        doc:text(p, x, top + sh - h + 10, Planner.DAYS[i]:sub(1, 3):upper(), { size = 7, bold = true, color = C.ink, align = "center", width = bw })
        for r = 1, 9 do doc:line(p, x + 4, top + sh - h + 14 + r * ((h * 0.76) / 10), x + bw - 4, top + sh - h + 14 + r * ((h * 0.76) / 10), C.line, 0.4) end
    end
    doc:rect(p, M - 6, top + sh, RR - M + 12, 7, { fill = tint(C.amber, 0.55) })
    local y = top + sh + 20
    stack(doc, p, c, { { { _("Reading this week"), "lines", fill = true }, { _("Pages or minutes"), "lines" } },
        { { _("Words or lines I liked"), "lines", dash = 3 } } }, y)
end }

-- ------------------------------------------------------------ whimsy: months

page{ id = "moon-month", playful = true, label = _("Moon month"), tab = "plan", group = MONTH, colour = C.purple, choices = months,
    title = function(a) return T(_("Moon month, %1"), monthTitle(a)) end, draw = function(doc, a, c)
        local p = doc:page()
        playHead(doc, p, T("%1", a.year), Planner.MONTHS[a.month], c, function(x, y) D.moon(doc, p, x, y - 6, 8, 0.25, c) end,
            function(x, y) D.moon(doc, p, x, y - 6, 8, 0.75, c) end, true)
        local top = TOP + 4
        local cw = (RR - M) / 7
        local n = Planner.daysIn(a.year, a.month)
        local first = Planner.weekday(a.year, a.month, 1)
        local rows = math.ceil((first - 1 + n) / 7)
        local rh = math.min(66, (H - M - top - 110) / rows)
        for i, d in ipairs(Planner.DAYS) do doc:text(p, M + (i - 1) * cw, top + 8, d:sub(1, 3):upper(), { size = 7, bold = true, color = c, align = "center", width = cw }) end
        for d = 1, n do
            local k = first - 1 + d - 1
            local x, y = M + (k % 7) * cw, top + 14 + math.floor(k / 7) * rh
            doc:rect(p, x, y, cw, rh, { stroke = tint(c, 0.4), width = 0.5, fill = (k % 7) >= 5 and tint(c, 0.05) or nil })
            doc:text(p, x + 4, y + 11, tostring(d), { size = 9, bold = true, color = C.ink })
            D.moon(doc, p, x + cw - 10, y + 9, 5, Pages.moonPhase(a.year, a.month, d), c)
        end
        local y = top + 14 + rows * rh + 10
        D.sprinkle(doc, p, M, y - 4, RR - M, 10, 14, c, a.month)
        stack(doc, p, c, { { { _("Under the full moon: let go of"), "lines", fill = true }, { _("New moon: begin"), "lines" } } }, y + 10)
    end }

page{ id = "sticker-month", playful = true, label = _("Sticker month"), tab = "plan", group = MONTH, colour = C.teal, choices = months,
    title = function(a) return T(_("Sticker month, %1"), monthTitle(a)) end, draw = function(doc, a, c)
        local p = doc:page()
        playHead(doc, p, T("%1", a.year), Planner.MONTHS[a.month], c, function(x, y) D.star(doc, p, x, y - 6, 8, C.amber, { fill = 0.5 }) end,
            function(x, y) D.heart(doc, p, x, y - 6, 8, C.pink, true) end, true)
        D.tape(doc, p, M + 30, TOP - 6, 70, 12, -0.12, C.amber)
        D.tape(doc, p, RR - 30, TOP - 6, 70, 12, 0.1, C.pink)
        P.month(doc, p, M, TOP + 10, RR - M, 300, a.year, a.month, c)
        -- stickers to colour in: a star for a good day
        local y = TOP + 322
        doc:text(p, M, y, _("A STAR FOR EVERY GOOD DAY"), { size = 6.3, bold = true, color = C.amber })
        local n = Planner.daysIn(a.year, a.month)
        local sw = (RR - M) / 16
        for d = 1, n do
            local col, row = (d - 1) % 16, math.floor((d - 1) / 16)
            D.star(doc, p, M + col * sw + sw / 2, y + 14 + row * 22, 7, C.amber)
            doc:text(p, M + col * sw, y + 26 + row * 22, tostring(d), { size = 5, color = C.grey, align = "center", width = sw })
        end
        stack(doc, p, c, { { { _("Highlights"), "lines", fill = true }, { _("Next month"), "checks", dash = 3 } } }, y + 66)
    end }

page{ id = "garden-month", playful = true, label = _("Garden month"), tab = "plan", group = MONTH, colour = C.green, choices = months,
    title = function(a) return T(_("Garden month, %1"), monthTitle(a)) end, draw = function(doc, a, c)
        local p = doc:page()
        playHead(doc, p, T("%1", a.year), Planner.MONTHS[a.month], c, function(x, y) D.flower(doc, p, x, y - 6, 8, 5, C.pink) end,
            function(x, y) D.flower(doc, p, x, y - 6, 8, 6, C.amber) end, true)
        -- goals as seeds, a flower to colour when one blooms
        local gw = (RR - M - 2 * GAP) / 3
        for k = 0, 2 do
            local x = M + k * (gw + GAP)
            doc:rect(p, x, TOP, gw, 120, { fill = tint(c, 0.05), stroke = tint(c, 0.5), width = 0.7 })
            D.flower(doc, p, x + gw / 2, TOP + 30, 16, 6, ({ C.pink, C.amber, C.purple })[k + 1], { empty = true })
            doc:line(p, x + gw / 2, TOP + 46, x + gw / 2, TOP + 66, c, 1)
            D.leaf(doc, p, x + gw / 2, TOP + 58, 12, -0.5, c, true)
            doc:text(p, x + 6, TOP + 82, T(_("GOAL %1"), k + 1), { size = 6.3, bold = true, color = c })
            for r = 0, 1 do doc:line(p, x + 6, TOP + 98 + r * 14, x + gw - 6, TOP + 98 + r * 14, C.line, 0.4) end
        end
        P.month(doc, p, M, TOP + 132, RR - M, 250, a.year, a.month, c)
        stack(doc, p, c, { { { _("What grew"), "lines", fill = true }, { _("Weeds to pull"), "lines", dash = 3 } } }, TOP + 392)
    end }

-- ------------------------------------------------------------ whimsy: trackers

page{ id = "habit-garden", playful = true, label = _("Habit garden"), tab = "health", group = HABITS, colour = C.green, choices = months,
    title = function(a) return T(_("Habit garden, %1"), monthTitle(a)) end, draw = function(doc, a, c)
        local p = doc:page()
        playHead(doc, p, Planner.MONTHS[a.month] .. " " .. a.year, _("Habit garden"), c,
            function(x, y) D.leaf(doc, p, x - 8, y - 2, 16, -0.6, c, true) end, function(x, y) D.flower(doc, p, x, y - 6, 8, 5, C.pink) end, true)
        doc:text(p, M, TOP + 6, _("EACH HABIT A VINE: FILL A LEAF FOR EACH DAY YOU DO IT"), { size = 6.3, bold = true, color = c })
        local n = Planner.daysIn(a.year, a.month)
        local vines = 6
        local vh = (H - M - TOP - 20) / vines
        local cs = { C.green, C.teal, C.blue, C.purple, C.coral, C.amber }
        for v = 0, vines - 1 do
            local y = TOP + 22 + v * vh + vh * 0.55
            local x0, x1 = M + 70, RR - 18
            doc:line(p, M, y - vh * 0.35, M + 62, y - vh * 0.35, C.line, 0.5)
            D.wave(doc, p, x0, x1, y, 2, cs[v + 1], 1, 14)
            local step = (x1 - x0) / n
            for d = 1, n do
                local x = x0 + (d - 0.5) * step
                local up = d % 2 == 0
                D.leaf(doc, p, x, y + 2 * math.sin((x - x0) * math.pi / 14), math.min(13, step * 1.6), up and -1.1 or 1.1, cs[v + 1])
                if d == 1 or d % 5 == 0 then doc:text(p, x - 6, y + (up and 18 or -14), tostring(d), { size = 4.8, color = C.grey, align = "center", width = 12 }) end
            end
            D.flower(doc, p, x1 + 8, y, 7, 5, cs[v + 1], { empty = true })
        end
    end }

page{ id = "reading-shelf", playful = true, label = _("Reading shelf"), tab = "health", group = HABITS, colour = C.purple, choices = years,
    title = function(y) return T(_("Reading shelf %1"), y) end, draw = function(doc, y, c)
        local p = doc:page()
        playHead(doc, p, tostring(y), _("Reading shelf"), c, function(x, yy) D.spine(doc, p, x - 6, yy - 16, 9, 20, C.teal) end,
            function(x, yy) D.mug(doc, p, x - 8, yy - 12, 12, C.coral) end, true)
        doc:text(p, M, TOP + 6, _("A SPINE FOR EACH BOOK: ITS TITLE ALONG IT, COLOURED AS YOU LIKE"), { size = 6.3, bold = true, color = c })
        local shelves = 4
        local sh = 98
        local cs = { C.coral, C.amber, C.green, C.teal, C.blue, C.purple, C.pink }
        local n = 0
        for s = 0, shelves - 1 do
            local base = TOP + 20 + (s + 1) * sh
            local x = M
            local k = 0
            while x < RR - 14 do
                k = k + 1
                n = n + 1
                local w = 12 + ((n * 7) % 9)
                local h = sh - 14 - ((n * 13) % 22)
                if x + w > RR then break end
                D.spine(doc, p, x, base - h, w, h, cs[(n % #cs) + 1], { empty = true })
                x = x + w + 2
            end
            doc:rect(p, M - 6, base, RR - M + 12, 6, { fill = tint(C.amber, 0.55) })
        end
        local yy = TOP + 20 + shelves * sh + 14
        fields(doc, p, c, yy, { _("Books read"), _("Pages"), _("Favourite") })
    end }

page{ id = "water-glasses", playful = true, label = _("Water glasses"), tab = "health", group = BODY, colour = C.blue, choices = months,
    title = function(a) return T(_("Water, %1"), monthTitle(a)) end, draw = function(doc, a, c)
        local p = doc:page()
        playHead(doc, p, Planner.MONTHS[a.month] .. " " .. a.year, _("Drink up"), c, function(x, y) D.drop(doc, p, x, y - 4, 6, c, true) end,
            function(x, y) D.drop(doc, p, x, y - 4, 6, c) end, true)
        doc:text(p, M, TOP + 6, _("FILL A DROP FOR EACH GLASS"), { size = 6.3, bold = true, color = c })
        local n = Planner.daysIn(a.year, a.month)
        local half = math.ceil(n / 2)
        local cw = (RR - M - GAP) / 2
        local rh = (H - M - TOP - 24) / half
        for d = 1, n do
            local col, row = d <= half and 0 or 1, (d - 1) % half
            local x, y = M + col * (cw + GAP), TOP + 18 + row * rh
            doc:text(p, x, y + rh / 2 + 3, T("%1 %2", d, Planner.DAYS[Planner.weekday(a.year, a.month, d)]:sub(1, 2)), { size = 7, color = C.ink })
            for k = 0, 7 do D.drop(doc, p, x + 36 + k * ((cw - 44) / 8) + 6, y + rh / 2 + 2, math.min(4.2, rh / 4.4), c) end
        end
    end }

page{ id = "mood-garden", playful = true, label = _("Mood garden"), tab = "health", group = WELLBEING, colour = C.pink, choices = months,
    title = function(a) return T(_("Mood garden, %1"), monthTitle(a)) end, draw = function(doc, a, c)
        local p = doc:page()
        playHead(doc, p, Planner.MONTHS[a.month] .. " " .. a.year, _("Mood garden"), c, function(x, y) D.face(doc, p, x, y - 6, 8, 5, c) end,
            function(x, y) D.flower(doc, p, x, y - 6, 8, 6, C.amber) end, true)
        -- the key: a colour for each mood
        local moods = { { _("Joyful"), C.amber }, { _("Calm"), C.teal }, { _("Okay"), C.green }, { _("Tired"), C.blue }, { _("Sad"), C.purple }, { _("Cross"), C.coral } }
        local kw = (RR - M) / #moods
        for i, m in ipairs(moods) do
            D.flower(doc, p, M + (i - 1) * kw + 8, TOP + 4, 6, 5, m[2])
            doc:text(p, M + (i - 1) * kw + 18, TOP + 7, m[1], { size = 7.5, color = C.ink })
        end
        -- a flower a day, in rows like a garden bed
        local n = Planner.daysIn(a.year, a.month)
        local cols = 7
        local cw = (RR - M) / cols
        local rows = math.ceil(n / cols)
        local rh = math.min(78, (H - M - TOP - 90) / rows)
        for d = 1, n do
            local col, row = (d - 1) % cols, math.floor((d - 1) / cols)
            local cx, cy = M + col * cw + cw / 2, TOP + 34 + row * rh + rh * 0.35
            doc:line(p, cx, cy + 10, cx, cy + rh * 0.5, C.green, 0.8)
            D.leaf(doc, p, cx, cy + rh * 0.38, 9, (d % 2 == 0) and -0.5 or math.pi + 0.5, C.green)
            D.flower(doc, p, cx, cy, 12, 6, c, { empty = true })
            doc:text(p, cx - 8, cy + 3, tostring(d), { size = 6, bold = true, color = C.grey, align = "center", width = 16 })
        end
        local y = TOP + 34 + rows * rh
        doc:rect(p, M - 6, y - 2, RR - M + 12, 5, { fill = tint(C.amber, 0.5) })
        stack(doc, p, c, { { { _("What made me smile"), "lines", fill = true }, { _("What I needed"), "lines", dash = 3 } } }, y + 10)
    end }

--- The templates as planner books (Planner.addBook): each one's tab and group in the Paper window.
function Pages.register()
    for _i, t in ipairs(Pages.LIST) do Planner.addBook(t) end
end

return Pages
