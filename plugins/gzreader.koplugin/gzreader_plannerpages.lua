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

They sit in the Paper window when you make a new drawing: Planning and
Health and self-care in Planners, Money in its own tab, Notes and paper's in
Paper (Templates). Most are made at once (today's date in the name); a
month's or a year's tracker asks which first. In colour, as the books are.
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

-- ---- Planning

page{ id = "bucket-list", label = _("Bucket list"), tab = "plan", group = PLAN, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Bucket list"), c, true)
    local bottom = table_(doc, p, c, { { "#", 0.35 }, { _("Something I want to do"), 4 }, { _("Theme"), 1.2 }, { _("By when"), 1.1 }, { _("Done"), 0.6, check = true } },
        TOP, H - M - 128, 22)
    stack(doc, p, c, { { { _("Notes and ideas"), "lines" }, { _("Done: the memories"), "lines", fill = true } } }, bottom + GAP)
end }

page{ id = "dream-life", label = _("Dream life"), tab = "plan", group = PLAN, colour = C.pink, draw = function(doc, _a, c)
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

page{ id = "goal-planner", label = _("Goal planner"), tab = "plan", group = PLAN, colour = C.blue, draw = function(doc, _a, c)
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

page{ id = "monthly-reflection", label = _("Monthly reflection"), tab = "plan", group = PLAN, colour = C.teal, choices = months,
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

page{ id = "priority-matrix", label = _("Priority matrix"), tab = "plan", group = PLAN, colour = C.coral, draw = function(doc, _a, c)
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

page{ id = "quarterly-goals", label = _("Quarterly goals"), tab = "plan", group = PLAN, colour = C.green,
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

page{ id = "time-blocking", label = _("Time blocking"), tab = "plan", group = PLAN, colour = C.blue, draw = function(doc, _a, c)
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

page{ id = "to-do", label = _("To-do list"), tab = "plan", group = PLAN, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("To do"), c)
    stack(doc, p, c, {
        { weight = 0.7, { _("Top priorities"), "numbered", fill = true } },
        { weight = 2.4, { _("Tasks"), "checks" }, { _("Tasks"), "checks" } },
        { weight = 1, { _("Waiting on, follow up"), "checks" }, { _("Notes and ideas"), "lines" } },
        { weight = 0.6, { _("Done, or moved to"), "lines", dash = 3 } },
    })
end }

page{ id = "vision-board", label = _("Vision board"), tab = "plan", group = PLAN, colour = C.purple, choices = years,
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

page{ id = "weekly-review", label = _("Weekly review"), tab = "plan", group = PLAN, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, PLAN, _("Weekly review"), c)
    stack(doc, p, c, {
        { weight = 1, { _("Wins this week"), "lines", fill = true }, { _("What didn't go well"), "lines" } },
        { weight = 1, { _("Unfinished: move, hand on, or drop"), "checks" }, { _("Lessons"), "lines" } },
        { weight = 1, { _("Priorities for next week"), "numbered", fill = true }, { _("Calendar check: the week ahead"), "lines" } },
    })
end }

page{ id = "word-of-the-year", label = _("Word of the year"), tab = "plan", group = PLAN, colour = C.amber, choices = years,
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

page{ id = "year-in-review", label = _("Year in review"), tab = "plan", group = PLAN, colour = C.teal, choices = function(now)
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

-- ---- Notes and paper (made as a note: in the Paper tab's Templates)

page{ id = "brainstorm", label = _("Brainstorm"), tab = "paper", group = _("Templates"), colour = C.amber, draw = function(doc, _a, c)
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

page{ id = "bullet-journal", label = _("Bullet journal"), tab = "paper", group = _("Templates"), colour = C.teal, choices = months,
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

page{ id = "handwriting", label = _("Handwriting practice"), tab = "paper", group = _("Templates"), colour = C.blue, draw = function(doc, _a, c)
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

page{ id = "mind-map", label = _("Mind map"), tab = "paper", group = _("Templates"), colour = C.green, draw = function(doc, _a, c)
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

page{ id = "sketch-notes", label = _("Sketch and notes"), tab = "paper", group = _("Templates"), colour = C.coral, draw = function(doc, _a, c)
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

page{ id = "debt-overview", label = _("Debt overview"), tab = "money", group = MONEY, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Debt overview"), c)
    local y = table_(doc, p, c, { { _("Owed to"), 2.2 }, { _("Balance"), 1.2 }, { _("Rate"), 0.8 }, { _("Minimum"), 1.1 }, { _("Due"), 0.8 },
        { _("Paid off by"), 1.2 } }, TOP, H - M - 120, 26, { shade = true })
    stack(doc, p, c, { { { _("Total owed"), "blank", fill = true }, { _("Payoff plan"), "lines", span = 2 } } }, y + GAP)
end }

page{ id = "debt-payoff", label = _("Debt payoff"), tab = "money", group = MONEY, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Debt payoff"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Debt and lender"), _("Starting balance"), _("Rate"), _("Minimum") })
    y = fields(doc, p, c, y + 4, { _("Pay off in order"), _("Target date") })
    y = progress(doc, p, c, y + 8, 10, _("Paid off"))
    table_(doc, p, c, { { _("Date"), 1 }, { _("Payment"), 1.2 }, { _("Extra"), 1 }, { _("Interest"), 1 }, { _("Balance left"), 1.4 } },
        y + 6, H - M, 22, { shade = true })
end }

page{ id = "expense-log", label = _("Expense log"), tab = "money", group = MONEY, colour = C.teal, choices = months,
    draw = function(doc, a, c)
        local p = doc:page()
        head(doc, p, MONEY, T(_("Expenses, %1"), monthTitle(a)), c, true)
        table_(doc, p, c, { { _("Date"), 0.7 }, { _("What, where"), 2.4 }, { _("Category"), 1.2 }, { _("Amount"), 1 }, { _("Paid with"), 1 },
            { _("Running total"), 1.2 } }, TOP, H - M, 21, { shade = true })
    end }

page{ id = "financial-goals", label = _("Financial goals"), tab = "money", group = MONEY, colour = C.green, draw = function(doc, _a, c)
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

page{ id = "net-worth", label = _("Net worth"), tab = "money", group = MONEY, colour = C.blue, draw = function(doc, _a, c)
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

page{ id = "no-spend", label = _("No-spend challenge"), tab = "money", group = MONEY, colour = C.amber, choices = months,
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

page{ id = "paycheck-budget", label = _("Paycheck budget"), tab = "money", group = MONEY, colour = C.teal, draw = function(doc, _a, c)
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

page{ id = "savings-tracker", label = _("Savings tracker"), tab = "money", group = MONEY, colour = C.green, draw = function(doc, _a, c)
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

page{ id = "sinking-funds", label = _("Sinking funds"), tab = "money", group = MONEY, colour = C.purple, draw = function(doc, _a, c)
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

page{ id = "subscriptions", label = _("Subscriptions"), tab = "money", group = MONEY, colour = C.pink, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, MONEY, _("Subscriptions"), c)
    local y = table_(doc, p, c, { { _("Service"), 1.8 }, { _("Cost"), 0.9 }, { _("Every"), 0.9 }, { _("Renews"), 0.9 }, { _("Paid with"), 1 },
        { _("Kind"), 1 }, { _("Keep"), 0.55, check = true }, { _("Cancel"), 0.65, check = true } }, TOP, H - M - 70, 24, { shade = true })
    stack(doc, p, c, { { { _("A month in all"), "blank", fill = true }, { _("A year in all"), "blank", fill = true }, { _("To cancel by"), "lines", dash = 3 } } }, y + GAP)
end }

-- ---- Health and self-care (in Planners)

page{ id = "30-day", label = _("30-day challenge"), tab = "plan", group = HEALTH, colour = C.coral, draw = function(doc, _a, c)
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

page{ id = "body-measurements", label = _("Body measurements"), tab = "plan", group = HEALTH, colour = C.teal, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Body measurements"), c, true)
    local y = table_(doc, p, c, { { _("Date"), 1 }, { _("Week"), 0.6 }, { _("Weight"), 0.9 }, { _("Waist"), 0.8 }, { _("Hips"), 0.8 },
        { _("Chest"), 0.8 }, { _("Arms"), 0.8 }, { _("Thighs"), 0.8 }, { _("Other"), 0.9 } }, TOP, H - M - 110, 24, { shade = true })
    stack(doc, p, c, { { { _("Goals"), "lines", fill = true }, { _("Notes"), "lines" } } }, y + GAP)
end }

page{ id = "cardio-log", label = _("Cardio log"), tab = "plan", group = HEALTH, colour = C.blue, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Cardio log"), c, true)
    local y = table_(doc, p, c, { { _("Date"), 0.8 }, { _("Run, ride, swim…"), 1.6 }, { _("Time"), 0.8 }, { _("Distance"), 0.9 },
        { _("Heart rate / effort"), 1.2 }, { _("Warm-up, cool-down"), 1.6 }, { _("Felt 1–5"), 0.7 } }, TOP, H - M - 60, 24, { shade = true })
    fields(doc, p, c, y + 14, { _("This week: time"), _("Distance"), _("Sessions") })
end }

page{ id = "daily-wellness", label = _("Daily wellness"), tab = "plan", group = HEALTH, colour = C.green, draw = function(doc, _a, c)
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

page{ id = "fitness-goals", label = _("Fitness goals"), tab = "plan", group = HEALTH, colour = C.coral, draw = function(doc, _a, c)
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

page{ id = "food-diary", label = _("Food diary"), tab = "plan", group = HEALTH, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Food diary"), c)
    local meals = { _("Breakfast"), _("Snack"), _("Lunch"), _("Snack"), _("Dinner"), _("Evening") }
    local y = table_(doc, p, c, { { _("Meal"), 1.1, label_rows = meals }, { _("Time"), 0.6 }, { _("What I ate and drank"), 3 }, { _("Hungry / full"), 1 },
        { _("Felt"), 0.9 } }, TOP, TOP + 18 + 6 * 54, 54, { shade = true })
    doc:text(p, M, y + 16, _("WATER"), { size = 6.3, bold = true, color = c })
    for k = 0, 7 do doc:circle(p, M + 60 + k * 26, y + 12, 9, { stroke = C.blue, width = 0.8 }) end
    stack(doc, p, c, { { { _("Notes"), "lines", dash = 3 } } }, y + 32)
end }

page{ id = "grocery-list", label = _("Grocery list"), tab = "plan", group = HEALTH, colour = C.green, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Grocery list"), c)
    stack(doc, p, c, {
        { weight = 1, { _("Fruit and vegetables"), "checks", fill = true }, { _("Meat and fish"), "checks" } },
        { weight = 1, { _("Dairy and eggs"), "checks" }, { _("Bread and grains"), "checks" } },
        { weight = 1, { _("Cupboard"), "checks" }, { _("Frozen"), "checks" } },
        { weight = 0.8, { _("Household"), "checks" }, { _("Other"), "checks", dash = 3 } },
    })
end }

page{ id = "meal-plan", label = _("Meal plan"), tab = "plan", group = HEALTH, colour = C.amber, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Meal plan"), c)
    local days = {}
    for i, d in ipairs(Planner.DAYS) do days[i] = d end
    local y = table_(doc, p, c, { { _("Day"), 1, label_rows = days }, { _("Breakfast"), 1.4 }, { _("Lunch"), 1.4 }, { _("Dinner"), 1.6 }, { _("Snacks"), 1 } },
        TOP, TOP + 18 + 7 * 48, 48, { shade = true })
    stack(doc, p, c, { { { _("To buy"), "checks" }, { _("Prep ahead"), "checks", dash = 3 } } }, y + GAP)
end }

page{ id = "mood-tracker", label = _("Mood tracker"), tab = "plan", group = HEALTH, colour = C.purple, choices = months,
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

page{ id = "recipe", label = _("Recipe"), tab = "plan", group = HEALTH, colour = C.coral, draw = function(doc, _a, c)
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

page{ id = "self-care-menu", label = _("Self-care menu"), tab = "plan", group = HEALTH, colour = C.pink, draw = function(doc, _a, c)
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

page{ id = "sleep-tracker", label = _("Sleep tracker"), tab = "plan", group = HEALTH, colour = C.blue, choices = months,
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

page{ id = "workout-plan", label = _("Weekly workout plan"), tab = "plan", group = HEALTH, colour = C.coral, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Weekly workout plan"), c)
    local days = {}
    for i, d in ipairs(Planner.DAYS) do days[i] = d end
    local y = table_(doc, p, c, { { _("Day"), 1, label_rows = days }, { _("Workout"), 2.2 }, { _("Focus"), 1 }, { _("Time"), 0.7 }, { _("Done"), 0.5, check = true } },
        TOP, TOP + 18 + 7 * 50, 50, { shade = true })
    stack(doc, p, c, { { { _("This week's goal"), "lines", fill = true }, { _("Notes"), "lines", dash = 3 } } }, y + GAP)
end }

page{ id = "weight-tracker", label = _("Weight tracker"), tab = "plan", group = HEALTH, colour = C.teal, draw = function(doc, _a, c)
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

page{ id = "workout-log", label = _("Workout log"), tab = "plan", group = HEALTH, colour = C.purple, draw = function(doc, _a, c)
    local p = doc:page()
    head(doc, p, HEALTH, _("Workout log"), c)
    local y = fields(doc, p, c, TOP + 4, { _("Workout"), _("Time"), _("Felt 1–5") })
    y = table_(doc, p, c, { { _("Exercise"), 2.4 }, { _("Set 1"), 1 }, { _("Set 2"), 1 }, { _("Set 3"), 1 }, { _("Set 4"), 1 }, { _("Notes"), 1.6 } },
        y, H - M - 80, 26, { shade = true })
    stack(doc, p, c, { { { _("Warm-up, cool-down"), "lines" }, { _("Next time"), "lines", dash = 3 } } }, y + GAP)
end }

page{ id = "year-in-pixels", label = _("Year in pixels"), tab = "plan", group = HEALTH, colour = C.purple, choices = years,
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

--- The templates as planner books (Planner.addBook): each one's tab and group in the Paper window.
function Pages.register()
    for _i, t in ipairs(Pages.LIST) do Planner.addBook(t) end
end

return Pages
