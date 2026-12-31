-- Planner books (gzreader_planner.lua) and the PDF writer under them
-- (gzreader_pdfwriter.lua): the PDF's structure (pages, fonts, its index of
-- objects at the right places, links to pages and addresses), text in
-- WinAnsi with Helvetica's widths, each book's pages and where its links go,
-- the dates, the Paper window's Planner books, and making one: which one,
-- the PDF, a new note in Memos with it, and Write on it.
--   luajit planner_test.lua <gzreader.koplugin> <koreader base> <work dir>
local PLUGIN, KOROOT, WORK = arg[1], arg[2], arg[3]
package.path = PLUGIN .. "/?.lua;" .. KOROOT .. "/?.lua;" .. package.path
os.execute("mkdir -p '" .. WORK .. "'")

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

package.preload["gettext"] = function() return function(t) return t end end
package.preload["ffi/util"] = package.preload["ffi/util"] or function()
    return { template = function(s, ...)
        local a = { ... }
        return (s:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end))
    end }
end

local PdfWriter = require("gzreader_pdfwriter")
local Planner = require("gzreader_planner")

--- The PDF's objects by number (their text), and whether every xref offset points at its object.
local function parse(data)
    local objs = {}
    for n, body in data:gmatch("(%d+) 0 obj\n(.-)\nendobj") do objs[tonumber(n)] = body end
    local xref_at = tonumber(data:match("startxref\n(%d+)"))
    local ok = xref_at ~= nil and data:sub(xref_at + 1, xref_at + 4) == "xref"
    local count = tonumber(data:match("xref\n0 (%d+)"))
    local i = 0
    for off in data:sub(xref_at or 1):gmatch("(%d%d%d%d%d%d%d%d%d%d) 00000 n") do
        i = i + 1
        if data:sub(tonumber(off) + 1, tonumber(off) + #tostring(i) + 6) ~= i .. " 0 obj" then ok = false end
    end
    return objs, ok and i == (count or 0) - 1
end

--- Page object numbers in order, and each page's link targets (page numbers from 1, or addresses).
local function pagesAndLinks(objs)
    local kids = {}
    for ref in objs[2]:match("/Kids %[(.-)%]"):gmatch("(%d+) 0 R") do kids[#kids + 1] = tonumber(ref) end
    local index = {}
    for i, k in ipairs(kids) do index[k] = i end
    local links = {}
    for i, k in ipairs(kids) do
        links[i] = {}
        local annots = objs[k]:match("/Annots %[(.-)%]")
        for a in (annots or ""):gmatch("(%d+) 0 R") do
            local o = objs[tonumber(a)]
            local dest = tonumber(o:match("/Dest %[(%d+) 0 R"))
            links[i][#links[i] + 1] = dest and index[dest] or o:match("/URI %((.-)%)")
        end
    end
    return kids, links
end

print("== the PDF writer")
;(function()
    check(PdfWriter.winAnsi("Caf\u{00E9} \u{2013} \u{2039}x\u{203A} \u{4E00}") == "Caf\233 \150 \139x\155 ?",
        "text as WinAnsi: Latin-1 as it is, dashes and angle quotes mapped, the rest ?")
    check(math.abs(PdfWriter.width("AV", 10) - (6.67 + 6.67)) < 0.01 and math.abs(PdfWriter.width("i", 10, true) - 2.78) < 0.01,
        "widths from Helvetica's own tables (so text can be centred and cut)")
    local cut = PdfWriter.fit("A rather long title here", 10, false, 60)
    check(PdfWriter.width(cut, 10) <= 60 and cut:sub(-3) == "\u{2026}", "text too long for its box: cut, with …")
    local W = PdfWriter.new(200, 300)
    local p1, p2 = W:page(), W:page()
    W:rect(p1, 10, 10, 50, 20, { fill = { 1, 0, 0 } })
    W:text(p1, 10, 50, "Go (to) page 2", { size = 12, bold = true })
    W:text(p2, 20, 200, "Up", { up = true })
    W:link(p1, 10, 10, 50, 20, 2)
    W:link(p2, 0, 0, 20, 20, "https://example.com/a")
    local data = W:build()
    local objs, xref_ok = parse(data)
    local kids, links = pagesAndLinks(objs)
    check(data:sub(1, 8) == "%PDF-1.4" and data:find("%%%%EOF\n$") and xref_ok, "a PDF 1.4 file whose index finds every object")
    check(#kids == 2 and objs[2]:find("/Count 2", 1, true) and objs[3]:find("/BaseFont /Helvetica ", 1, true)
        and objs[4]:find("/BaseFont /Helvetica-Bold", 1, true), "two pages, Helvetica and Helvetica-Bold (no font embedded)")
    check(links[1][1] == 2 and links[2][1] == "https://example.com/a", "a link to page 2, a link to an address")
    local stream1 = objs[kids[1]] and objs[tonumber(objs[kids[1]]:match("/Contents (%d+) 0 R"))]
    check(stream1 and stream1:find("1 0 0 rg 10 270 50 20 re f", 1, true) and stream1:find("(Go \\(to\\) page 2) Tj", 1, true),
        "from the top left: a rectangle 10 down is at 270 in the PDF; brackets in text escaped")
    check(objs[tonumber(objs[kids[2]]:match("/Contents (%d+) 0 R"))]:find("0 1 -1 0 20 100 Tm", 1, true) ~= nil, "text up a page's side: turned a quarter")
    local G = PdfWriter.new(100, 100, true)
    local gp = G:page()
    G:rect(gp, 0, 0, 10, 10, { fill = { 1, 0, 0 } })
    check(G:build():find("0.3 0.3 0.3 rg", 1, true) ~= nil, "for a grey screen: each colour as its grey")
end)()

print("== dates")
;(function()
    check(Planner.daysIn(2028, 2) == 29 and Planner.daysIn(2027, 2) == 28 and Planner.daysIn(2026, 12) == 31, "days in a month (leap years)")
    check(Planner.weekday(2026, 12, 1) == 2 and Planner.weekday(2027, 1, 4) == 1 and Planner.weekday(2027, 1, 3) == 7,
        "weekdays from Monday (1) to Sunday (7)")
    local weeks = Planner.weeksOf(2027)
    local d1, dl = os.date("*t", weeks[1]), os.date("*t", weeks[#weeks])
    check(#weeks == 53 and d1.year == 2026 and d1.month == 12 and d1.day == 28 and dl.month == 12 and dl.day == 27,
        "2027's weeks: from Monday 28 Dec 2026 to Monday 27 Dec 2027 (53)")
    local ch = Planner.monthChoices({ year = 2026, month = 11 })
    check(#ch == 3 and ch[1].label == "November 2026" and ch[3].arg.year == 2027 and ch[3].arg.month == 1,
        "month planners: this month and the next two (over the new year)")
end)()

print("== the books: their pages and where their links go")
;(function()
    local want = { year = { 2027, 66 }, daily = { { year = 2026, month = 12 }, 32 }, focus = { { year = 2026, month = 12 }, 45 },
        goals = { { year = 2026, month = 12 }, 6 }, budget = { 2027, 14 } }
    local books = {}
    for _i, b in ipairs(Planner.BOOKS) do if want[b.id] then books[#books + 1] = b end end
    for _i, b in ipairs(books) do
        local arg, pages = want[b.id][1], want[b.id][2]
        local doc, title, n = Planner.make(b.id, arg, false)
        local data = doc:build()
        local objs, xref_ok = parse(data)
        local kids, links = pagesAndLinks(objs)
        local bad, count = 0, 0
        for _p, l in ipairs(links) do
            for _k, t in ipairs(l) do count = count + 1; if type(t) ~= "number" or t < 1 or t > n then bad = bad + 1 end end
        end
        check(n == pages and #kids == pages and xref_ok and bad == 0 and count > n,
            string.format("%s: %d pages (%s), %d links, each to one of its pages", b.id, n, title, count))
        b._links = links
    end
    local function has(list, ...)
        local set = {}
        for _k, t in ipairs(list) do set[t] = true end
        for _k, t in ipairs({ ... }) do if not set[t] then return false end end
        return true
    end
    local y = Planner.BOOKS.year._links
    check(has(y[1], 2, 7, 13) and has(y[2], 1, 13, 14, 18) and has(y[15], 14, 16, 2),
        "year: the year links each month; a month links the year, the other months and its weeks; a week its neighbours and its month")
    local d = Planner.BOOKS.daily._links
    check(has(d[1], 2, 32) and has(d[3], 2, 4, 1), "daily: the month links each day; a day the day before and after, and the month")
    local f = Planner.BOOKS.focus._links
    check(has(f[2], 1, 33, 39, 41, 3) and has(f[33], 2, 7) and not has(f[33], 8) and has(f[40], 2, 32),
        "focus: a day page's tabs go to Today, Plan, Track, Ideas; a week's days and the mood calendar link to their days")
    local g = Planner.BOOKS.goals._links
    check(has(g[1], 1, 2, 3, 4, 5, 6) and has(g[6], 1, 6), "goals: every page links all six")
    local bu = Planner.BOOKS.budget._links
    check(has(bu[1], 2, 13, 14) and has(bu[14], 1, 2, 13), "budget: the year links each month and the bills; the bills page every tab")
    local d1 = Planner.make("year", 2027)
    check(d1:build():find("0.18 0.42 0.84 rg", 1, true) ~= nil, "a planner is made in colour (a grey Kindle shows it in greys; Memos in colour)")
end)()

print("== in the Paper window: Planner books, for a new drawing only")
;(function()
    local added = {}
    local made = 0
    package.loaded["gzreader_notepaper"] = { addToTab = function(tab, group, item) added[#added + 1] = { tab = tab, group = group, item = item } end,
        addMade = function() made = made + 1 end }
    Planner.registered = nil
    Planner.register()
    Planner.register()
    check(#added + made == #Planner.BOOKS and added[1].tab == "plan" and added[1].group == "Books" and added[1].item.id == "planner:year"
        and added[1].item.create_only and type(added[1].item.paint) == "function", "each book once, in Planners → Books, only for a new drawing, with its own little picture")
    local npsrc = io.open(PLUGIN .. "/gzreader_notepaper.lua"):read("*a")
    check(npsrc:find("if opts.create or not it.create_only then items[#items + 1] = it end", 1, true) ~= nil
        and npsrc:find("if ok and type(Planner) == \"table\" and Planner.register then Planner.register() end", 1, true) ~= nil,
        "…the window asks for them only when it's a new drawing's (a page's paper can't be a planner)")
    local dsrc = io.open(PLUGIN .. "/gzreader_drawscreen.lua"):read("*a")
    check(dsrc:find('return require("gzreader_planner").choose(opts.plugin, id, opts.on_cancel, tags)', 1, true) ~= nil,
        "Create on a planner book: the planner is made (the new drawing given up)")
    package.loaded["gzreader_notepaper"] = nil
end)()

print("== making one: which, the PDF, a note in Memos with it, Write on it")
;(function()
    local shown, closed = {}, 0
    package.loaded["ui/uimanager"] = { show = function(_s, w) shown[#shown + 1] = w end, close = function() closed = closed + 1 end,
        forceRePaint = function() end }
    package.loaded["ui/widget/buttondialog"] = { new = function(_s, o) return o end }
    package.loaded["ui/widget/infomessage"] = { new = function(_s, o) return o end }
    package.loaded["gzreader_log"] = { info = function() end, warn = function() end }
    package.loaded["gzreader_colour"] = { enabled = function() return false end } -- (a grey Kindle)
    package.loaded["gzreader_places"] = { notes = function() return WORK end }
    package.loaded["datastorage"] = { getSettingsDir = function() return WORK end }
    os.execute("rm -rf '" .. WORK .. "/gzreader-notepaper-made'") -- (a run before this one's pictures)
    package.loaded["libs/libkoreader-lfs"] = { mkdir = function() end, attributes = function(path)
        local f = assert(io.open(path, "rb"))
        local size = f:seek("end")
        f:close()
        return size
    end }
    package.loaded["gzreader_net"] = { run = function(fn) fn() end }
    local made, uploaded, opened
    local client = {
        create = function(_c, content, vis, space) made = { content = content, vis = vis, space = space }; return { name = "memos/new", content = content } end,
        uploadAttachment = function(_c, path, filename, memo, mime)
            uploaded = { path = path, filename = filename, memo = memo, mime = mime }
            return { name = "attachments/pdf1", filename = filename, type = mime }
        end,
    }
    package.loaded["gzreader_async"] = { run = function(c, fn, cb) local a, b = fn(c); cb(a, b) end }
    local filed = WORK .. "/memos-file.pdf"
    package.loaded["gzreader_memos"] = { filePath = function() return filed end }
    package.loaded["gzreader_notes"] = {
        client = function() return client end, newNoteSpace = function() return "spaces/home" end, notes = {},
        writeOnPdf = function(_p, memo, att, page) opened = { memo = memo, att = att, page = page } end,
    }
    local gave_up = false
    local dlg = Planner.choose({}, "planner:goals", function() gave_up = true end)
    check(gave_up and dlg and dlg.title == "Monthly goals: which one?" and #dlg.buttons == 4 and dlg.buttons[4][1].text == "Cancel",
        "a planner book chosen: the new drawing given up, then which month (three, and Cancel)")
    local label = dlg.buttons[1][1].text
    dlg.buttons[1][1].callback()
    local title = "Monthly goals " .. label
    check(made and made.content == "# " .. title .. "\n\n#planner" and made.vis == "PRIVATE" and made.space == "spaces/home",
        "…a new note named for it, tagged #planner, private, in the space new notes go to")
    local f = io.open(WORK .. "/" .. title .. ".pdf", "rb")
    local data = f and f:read("*a")
    if f then f:close() end
    check(uploaded and uploaded.filename == title .. ".pdf" and uploaded.mime == "application/pdf" and uploaded.memo == "memos/new"
        and data and data:sub(1, 5) == "%PDF-", "…the PDF made in GZreader/notes/planners and sent with it")
    local coloured = false
    for r, g, b in (data or ""):gmatch("([%d.]+) ([%d.]+) ([%d.]+) rg") do if r ~= g or g ~= b then coloured = true; break end end
    check(coloured,
        "…in colour on a grey Kindle too (the Kindle shows greys; Memos shows the colours)")
    local kept = io.open(filed, "rb")
    check(kept ~= nil and opened and opened.memo.name == "memos/new" and opened.att.name == "attachments/pdf1" and opened.page == 1
        and package.loaded["gzreader_notes"].notes[1] == opened.memo,
        "…kept as the note's file (no download), the note on the board, and open to write on from page 1")
    if kept then kept:close() end
    Planner.choose({}, "planner:goals", nil, { "goals", "work" }).buttons[1][1].callback()
    check(made.content == "# " .. title .. "\n\n#goals #work" and table.concat(opened.memo.tags, ",") == "goals,work",
        "the book's own tags survive the choice of month and appear immediately on the board")
    -- A downloaded template: create two independent notes without regenerating or overwriting the file.
    local source = uploaded.path
    local copies = 0
    client.create = function(_c, content, vis, space, attachments)
        copies = copies + 1
        check(content == "# Color/Week\n\n#planner" and vis == "PRIVATE" and space == "spaces/home" and attachments[1] == "attachments/pdf1",
            "a downloaded PDF is attached when its private note is created")
        return { name = "memos/copy" .. copies, content = content }
    end
    for i = 1, 2 do
        Planner.send({}, source, "Color/Week")
        local copy = assert(io.open(filed, "rb"))
        check(uploaded.path == source and uploaded.filename == "Color-Week.pdf" and not uploaded.memo and opened.page == 1
            and opened.memo.name == "memos/copy" .. i and copy:read("*a") == data, "copy " .. i .. " opens on page one with the original PDF intact")
        copy:close()
    end
    local upload = client.uploadAttachment
    client.uploadAttachment = function() return nil, "http_413" end
    Planner.send({}, source, "Large book")
    check(copies == 2 and shown[#shown].text:find("attachment size limit", 1, true), "a refused book leaves no empty note")
    client.uploadAttachment = upload
    client.create = function(_c, text) return { name = "memos/art", content = text, tags = {} } end
    Planner.send({}, source, "Flowers", nil, { "coloring", "art/flowers" })
    check(opened.memo.content == "# Flowers\n\n#coloring #art/flowers" and table.concat(opened.memo.tags, ",") == "coloring,art/flowers",
        "an uploaded coloring book uses the selected tags instead of planner, including when Memos returns an empty list")
    Planner.send({}, source, "Flowers", nil, {})
    check(opened.memo.content == "# Flowers" and #opened.memo.tags == 0, "an explicit opt-out suppresses #planner")
    -- not reached: said so, the PDF kept
    client.create = function() return nil, "unreachable" end
    opened = nil
    shown = {}
    Planner.create({}, "goals", { year = 2027, month = 1 })
    local last = shown[#shown]
    check(opened == nil and last and tostring(last.text):find("couldn't go to Memos", 1, true) ~= nil,
        "Memos not reached: said so (the PDF kept in GZreader/notes/planners)")
end)()

print("== single pages (gzreader_plannerpages.lua): the Tidy Stack kinds GZreader had no counterpart for")
;(function()
    local Pages = require("gzreader_plannerpages")
    Planner.loadPages()
    local want = { "bucket-list", "dream-life", "goal-planner", "monthly-reflection", "priority-matrix", "quarterly-goals", "time-blocking",
        "to-do", "vision-board", "weekly-review", "word-of-the-year", "year-in-review", "brainstorm", "bullet-journal", "handwriting",
        "mind-map", "sketch-notes", "debt-overview", "debt-payoff", "expense-log", "financial-goals", "net-worth", "no-spend",
        "paycheck-budget", "savings-tracker", "sinking-funds", "subscriptions", "30-day", "body-measurements", "cardio-log",
        "daily-wellness", "fitness-goals", "food-diary", "grocery-list", "meal-plan", "mood-tracker", "recipe", "self-care-menu",
        "sleep-tracker", "workout-plan", "weight-tracker", "workout-log", "year-in-pixels",
        "sunny-day", "cosy-day", "garden-day", "weather-week", "bookshelf-week", "moon-month", "sticker-month",
        "garden-month", "habit-garden", "reading-shelf", "water-glasses", "mood-garden" }
    local missing = {}
    for _i, id in ipairs(want) do if not Planner.BOOKS[id] then missing[#missing + 1] = id end end
    check(#Pages.LIST == #want and #missing == 0, string.format("%d pages, each a planner (%s missing)", #Pages.LIST, #missing > 0 and table.concat(missing, ", ") or "none"))
    -- none of them repeats what GZreader has (papers and books)
    for _i, had in ipairs({ "daily", "weekly", "monthly", "habit", "goals", "year", "budget", "blank", "cornell", "two-column", "graph", "dots" }) do
        for _j, t in ipairs(Pages.LIST) do if t.id == had then missing[#missing + 1] = had end end
    end
    check(#missing == 0, "none repeats a paper or book GZreader already has")
    local now = { year = 2026, month = 12, day = 1 }
    local bad, coloured_all = {}, true
    for _i, t in ipairs(Pages.LIST) do
        local arg_ = t.choices and t.choices(now)[1].arg or nil
        local doc, title, n = Planner.make(t.id, arg_)
        local data = doc and doc:build()
        local objs, xref_ok = parse(data or "")
        if not (doc and title and n == (t.id == "bullet-journal" and 6 or 1) and xref_ok) then bad[#bad + 1] = t.id end
        local coloured = false
        for r, g, b in (data or ""):gmatch("([%d.]+) ([%d.]+) ([%d.]+) rg") do if r ~= g or g ~= b then coloured = true; break end end
        coloured_all = coloured_all and coloured
    end
    check(#bad == 0, "each makes a whole PDF: one page, the bullet journal six (" .. (#bad > 0 and table.concat(bad, ", ") or "all") .. ")")
    check(coloured_all, "…each in colour")
    -- the bullet journal's index and tabs go to its pages
    local doc = Planner.make("bullet-journal", { year = 2026, month = 12 })
    local _pages, links = pagesAndLinks((parse(doc:build())))
    local to = {}
    for _k, l in ipairs(links[1] or {}) do to[l] = true end
    check(to[2] and to[3] and to[4] and to[5] and to[6], "the bullet journal's index links to each of its pages")
    -- titles: a page with nothing to choose is named for today; a month's for its month
    check(Planner.BOOKS["mood-tracker"].title({ year = 2026, month = 12 }) == "Mood tracker, December 2026"
        and Planner.BOOKS["vision-board"].title(2027) == "Vision board 2027"
        and Planner.BOOKS["priority-matrix"].title(nil):match("^Priority matrix, %d+ %a%a%a %d%d%d%d$") ~= nil,
        "named for its month or year, or for today")
    -- in the Paper window: Planning and Health in Planners, Money its own tab, Notes and paper's in Paper
    local Notepaper = require("gzreader_notepaper")
    Notepaper.own = function() return {} end -- (no papers of your own here)
    Planner.registered = nil
    local tabs = Notepaper.tabs({ create = true })
    local where = {}
    for _i, t in ipairs(tabs) do for _j, g in ipairs(t.groups) do for _k, it in ipairs(g.items) do where[it.id] = t.id .. "/" .. g.label end end end
    check(where["tpl:priority-matrix"] == "paper/Lists" and where["tpl:goal-planner"] == "paper/Goals" and where["tpl:weekly-review"] == "paper/Reviews"
        and where["tpl:mind-map"] == "paper/Layouts" and where["storyboard"] == "paper/Layouts",
        "Paper: the planning pages as Goals, Reviews and Lists; the notes pages in Layouts beside Storyboard")
    check(where["cornell"] == "paper/Lines" and where["two-column"] == "paper/Lines"
        and where["checklist"] == "paper/Lists" and where["checklist-small"] == "paper/Lists",
        "Cornell and Two columns are in Lines; the checklists lead Lists")
    ;(function()
        local list
        for _i, t in ipairs(tabs) do for _j, g in ipairs(t.groups) do if t.id == "paper" and g.label == "Lists" then list = g.items end end end
        check(list and list[1].id == "checklist" and list[2].id == "checklist-small" and #list > 2,
            "Lists: the two checklists first, then the list pages")
    end)()
    check(where["tpl:sunny-day"] == "plan/Day" and where["tpl:weather-week"] == "plan/Week" and where["tpl:washi-week"] == nil and where["tpl:moon-month"] == "plan/Month"
        and where["planner:year"] == "plan/Books" and where["planner:bullet-journal"] == "plan/Books",
        "Planners: the playful pages beside the papers in Day, Week and Month (no Washi week); the books and the bullet journal in Books")
    check(where["habit"] == "health/Habits" and where["tpl:habit-garden"] == "health/Habits" and where["tpl:reading-shelf"] == "health/Habits"
        and where["tpl:weight-tracker"] == "health/Body" and where["tpl:water-glasses"] == "health/Body" and where["tpl:30-day"] == "health/Fitness"
        and where["tpl:meal-plan"] == "health/Food" and where["tpl:mood-tracker"] == "health/Wellbeing" and where["tpl:year-in-pixels"] == "health/Wellbeing",
        "Health: Habits, Body, Fitness, Food and Wellbeing (the mood pages with wellbeing)")
    check(where["tpl:paycheck-budget"] == "money/Budget" and where["tpl:net-worth"] == "money/Saving" and where["tpl:debt-payoff"] == "money/Debt",
        "Money: Budget, Saving and Debt")
    local order, groups_of = {}, {}
    for _i, t in ipairs(tabs) do
        order[#order + 1] = t.id
        local gl = {}
        for _j, g in ipairs(t.groups) do gl[#gl + 1] = g.label end
        groups_of[t.id] = table.concat(gl, ",")
    end
    check(table.concat(order, ",") == "paper,plan,health,money,packs"
        and groups_of.paper == "Lines,Grids and dots,Layouts,Goals,Reviews,Lists" and groups_of.plan == "Day,Week,Month,Books"
        and groups_of.health == "Habits,Body,Fitness,Food,Wellbeing" and groups_of.money == "Budget,Saving,Debt",
        "the tabs and their groups, in order (" .. groups_of.paper .. " | " .. groups_of.health .. ")")
    local lines_ = {}
    for _i, t in ipairs(tabs) do for _j, g in ipairs(t.groups) do if g.label == "Lines" then
        for _k, it in ipairs(g.items) do lines_[#lines_ + 1] = it.id end
    end end end
    check(table.concat(lines_, ",") == "blank,ruled-narrow,ruled-narrow-margin,ruled-medium,ruled-medium-margin,ruled-medium-top,"
        .. "ruled-medium-bottom,ruled-wide,ruled-wide-margin,college,legal,vertical,vertical-margin,two-column,cornell",
        "Lines: each ruling with its margin version right after it, then two columns and Cornell")
    local most = 0
    for _i, t in ipairs(tabs) do for _j, g in ipairs(t.groups) do if t.id ~= "paper" or g.label ~= "Lines" then most = math.max(most, #g.items) end end end
    check(most <= 11, "no group past 11 but the plain lines (" .. most .. ")")
    -- names that said nothing, or the same as another
    check(Notepaper.get("weekly").label == "Weekly boxes" and Notepaper.get("weekly-2").label == "Weekly columns"
        and Planner.BOOKS.daily.label == "Daily planner book" and Notepaper.get("daily").label == "Daily planner",
        "the two weekly papers named for their layouts; the daily book not named as the daily paper")
    -- the moon's phases (the moon month): full and new moons on their days
    check(Pages.moonPhase(2026, 12, 24) > 0.45 and Pages.moonPhase(2026, 12, 24) < 0.55
        and (Pages.moonPhase(2026, 12, 9) < 0.05 or Pages.moonPhase(2026, 12, 9) > 0.95),
        "the moon month's moons: full on 24 Dec 2026, new on 9 Dec")
    -- a single page is a paper for any page (Memos keeps it as the drawing's background); the bullet journal a PDF note
    local page_where = {}
    for _i, t in ipairs(Notepaper.tabs({})) do for _j, g in ipairs(t.groups) do for _k, it in ipairs(g.items) do page_where[it.id] = t.id end end end
    check(page_where["tpl:net-worth"] == "money" and page_where["tpl:sunny-day"] == "plan" and page_where["planner:bullet-journal"] == nil
        and where["planner:bullet-journal"] == "plan/Books" and page_where["planner:year"] == nil,
        "a single page is a paper, for any page of a drawing too; the bullet journal (linked pages) a PDF note, for a new drawing")
    -- chosen as paper: drawn once as a PNG (this month's, for a dated one), then the same file
    local renders = 0
    local PM = require("gzreader_pdfmarkup")
    local real_open = PM.open
    PM.open = function() return { render = function(_n, png) renders = renders + 1; local f = io.open(png, "wb"); f:write("\137PNG\r\n\26\n" .. string.rep("\0", 16)); f:close(); return 10, 10 end, close = function() end } end
    package.loaded["datastorage"] = { getSettingsDir = function() return WORK end }
    package.loaded["libs/libkoreader-lfs"] = { mkdir = function(d) os.execute("mkdir -p '" .. d .. "'") end,
        attributes = function(pth) local f = io.open(pth, "rb"); if f then f:close(); return "file" end end }
    package.loaded["gzreader_log"] = { info = function() end, warn = function() end }
    local mood = Notepaper.get("tpl:mood-tracker")
    local p1 = mood and Notepaper.path(mood)
    local p2 = mood and Notepaper.path(mood)
    local now = os.date("*t")
    check(p1 and p1 == p2 and renders == 1 and p1:find("mood-tracker-" .. now.year .. "-" .. now.month, 1, true) ~= nil,
        "chosen as a page's paper: drawn once as a picture (a month's for this month), then kept")
    check(Notepaper.get("tpl:no-such-page") == nil and Notepaper.get("planner:year") == nil
        and Notepaper.book("planner:year") and Notepaper.book("planner:year").create_only and Notepaper.book("tpl:mood-tracker") == nil
        and Notepaper.book("planner:no-such-book") == nil,
        "only the single pages are papers; a book is found as a book (for a hub's packs)")
    PM.open = real_open
    -- Recent: the last six papers chosen, first in the Paper tab (each still in its own group)
    local kept_settings = G_reader_settings
    local saved = {}
    G_reader_settings = { readSetting = function(_s, k) return saved[k] end, saveSetting = function(_s, k, v) saved[k] = v end }
    for _i, id in ipairs({ "graph", "tpl:net-worth", "dots", "graph", "tpl:sunny-day", "cornell", "blank", "tpl:moon-month" }) do Notepaper.used(id) end
    check(table.concat(Notepaper.recent(), ",") == "tpl:moon-month,blank,cornell,tpl:sunny-day,graph,dots",
        "Recent: the papers chosen last, newest first, each once, six at most")
    local rt = Notepaper.tabs({})
    check(rt[1].id == "paper" and rt[1].groups[1].label == "Recent" and #rt[1].groups[1].items == 6
        and rt[1].groups[1].items[1].id == "tpl:moon-month" and rt[1].groups[2].label == "Lines",
        "…first in the Paper tab, before Lines; each still in its own group too")
    saved.gzreader_paper_recent = { "planner:year", "no-such-paper", "tpl:washi-week", "dots" }
    local rt2 = Notepaper.tabs({})
    check(rt2[1].groups[1].label == "Recent" and #rt2[1].groups[1].items == 1 and rt2[1].groups[1].items[1].id == "dots",
        "…only papers that still exist (no planner books, not the removed Washi week)")
    saved.gzreader_paper_recent = nil
    check(Notepaper.tabs({})[1].groups[1].label == "Lines", "…and no Recent before a paper has been chosen")
    G_reader_settings = kept_settings
    -- the playful pages: marked with a sparkle on their tiles (the plain ones beside them not)
    local playful, plain_marked = {}, {}
    for _i, t in ipairs(tabs) do for _j, g in ipairs(t.groups) do for _k, it in ipairs(g.items) do
        if it.playful then playful[#playful + 1] = it.id elseif it.id:sub(1, 4) ~= "tpl:" and it.playful ~= nil then plain_marked[#plain_marked + 1] = it.id end
    end end end
    table.sort(playful)
    check(table.concat(playful, ",") == "tpl:bookshelf-week,tpl:cosy-day,tpl:garden-day,tpl:garden-month,tpl:habit-garden,tpl:mood-garden,"
        .. "tpl:moon-month,tpl:reading-shelf,tpl:sticker-month,tpl:sunny-day,tpl:water-glasses,tpl:weather-week" and #plain_marked == 0,
        "the twelve playful pages are marked (the daily, weekly and monthly papers beside them aren't)")
    local dpsrc = io.open(PLUGIN .. "/gzreader_drawpages.lua"):read("*a")
    check(dpsrc:find("if item.playful then Pages.sparkle(canvas, m + side - S(6), m + S(6), S(13), colour) end", 1, true) ~= nil
        and dpsrc:find("local fill = colour and Blitbuffer.ColorRGB32(0xE8, 0x9A, 0x1C, 0xFF) or Blitbuffer.COLOR_BLACK", 1, true) ~= nil,
        "…as a sparkle on the tile's corner: amber on a colour screen, black on a grey one")
    local dsrc = io.open(PLUGIN .. "/gzreader_drawscreen.lua"):read("*a")
    check(dsrc:find('require("gzreader_notepaper").used(id) -- (the Paper window\'s Recent)', 1, true) ~= nil,
        "…recorded wherever the paper a page starts on is (a new drawing's, a page's)")
    local psrc = io.open(PLUGIN .. "/gzreader_planner.lua"):read("*a")
    check(psrc:find("local pic = Planner.tile(b, pw, h, colour)", 1, true) ~= nil
        and psrc:find('local png = dir .. "/" .. key .. ".png"', 1, true) ~= nil,
        "a single page's little picture is its own first page, made once and kept in the cache")
end)()

print(string.format("planner books: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
