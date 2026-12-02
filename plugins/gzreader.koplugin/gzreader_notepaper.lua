--[[--
Notepaper for drawings: a page's background, as Memos keeps one. In Memos'
drawing editor a background picture is an image element at (0, 0), at the
picture's stored size, below everything and locked (drawing over it never
moves it); its pixels are in the scene's `files` as a data URL.

The papers here (`notepaper/*.png`) are letter pages at Memos' stored size
(1113 × 1440: it keeps pictures at most 1440 px on their longest side).
Your own: PNG files in `settings/gzreader-notepaper/` (at most 1440 px on
their longest side and 600 KB), listed after these by their file names.
More papers come in packs, downloaded from the window's "+ Packs" tab
(gzreader_paperpacks.lua).
]]

local Drawing = require("gzreader_drawing")
local _ = require("gettext")

local Notepaper = {}

-- (the downloaded packs' papers; without them, should that module not load, the papers that come with GZreader still work)
local NO_PACKS = { TAB = "packs", groups = function() return {} end, tabs = function() return {} end, papers = function() return {} end, get = function() end }
local function PaperPacks()
    local ok, PP = pcall(require, "gzreader_paperpacks")
    return ok and type(PP) == "table" and PP or NO_PACKS
end

Notepaper.DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/notepaper"
Notepaper.W, Notepaper.H = 1113, 1440

--- The papers, in the order the chooser lists them: the Kindle Scribe's
--- thirty notebook templates, in its order (the owner, 2026-11-16 and
--- 2026-11-24). Made by tools/gzreader/make_notepaper.py (college, graph,
--- dots, checklist and Cornell: earlier). In colour: a colour screen shows
--- them so (the legal pad's yellow, the planners' bands), the others grey.
Notepaper.LIST = {
    { id = "blank", label = _("Blank") },
    { id = "ruled-narrow", label = _("Narrow ruled"), file = "ruled-narrow.png" },
    { id = "ruled-medium", label = _("Medium ruled"), file = "ruled-medium.png" },
    { id = "ruled-wide", label = _("Wide ruled"), file = "ruled-wide.png" },
    { id = "ruled-narrow-margin", label = _("Narrow ruled with margin"), file = "ruled-narrow-margin.png" },
    { id = "legal", label = _("Legal pad"), file = "legal.png" },
    { id = "ruled-medium-margin", label = _("Medium ruled with margin"), file = "ruled-medium-margin.png" },
    { id = "college", label = _("College rule"), file = "college.png" },
    { id = "ruled-wide-margin", label = _("Wide ruled with margin"), file = "ruled-wide-margin.png" },
    { id = "ruled-medium-top", label = _("Medium ruled top"), file = "ruled-medium-top.png" },
    { id = "ruled-medium-bottom", label = _("Medium ruled bottom"), file = "ruled-medium-bottom.png" },
    { id = "vertical-margin", label = _("Vertical ruled with margin"), file = "vertical-margin.png" },
    { id = "vertical", label = _("Vertical ruled"), file = "vertical.png" },
    { id = "graph", label = _("Graph"), file = "graph.png" },
    { id = "graph-large", label = _("Graph large"), file = "graph-large.png" },
    { id = "dots", label = _("Dotted"), file = "dots.png" },
    { id = "dots-top", label = _("Dotted top"), file = "dots-top.png" },
    { id = "dots-bottom", label = _("Dotted bottom"), file = "dots-bottom.png" },
    { id = "checklist-small", label = _("Checklist small"), file = "checklist-small.png" },
    { id = "checklist", label = _("Checklist"), file = "checklist.png" },
    { id = "two-column", label = _("2 Column"), file = "two-column.png" },
    { id = "daily", label = _("Daily planner"), file = "daily.png" },
    { id = "weekly", label = _("Weekly boxes"), file = "weekly.png" },
    { id = "weekly-2", label = _("Weekly columns"), file = "weekly-2.png" },
    { id = "monthly", label = _("Monthly planner"), file = "monthly.png" },
    { id = "meeting", label = _("Meeting notes"), file = "meeting.png" },
    { id = "cornell", label = _("Cornell note"), file = "cornell.png" },
    { id = "habit", label = _("Habit tracker"), file = "habit.png" },
    { id = "storyboard", label = _("Storyboard"), file = "storyboard.png" },
    { id = "music", label = _("Music"), file = "music.png" },
}

--- The paper window's tabs (gzreader_drawpages PaperList), each in groups
--- (a chip each, after All), by what the page is for: every paper of LIST is
--- in one of them. `own`: your own papers' tab, only when you have some.
--- Other modules add items to a tab with Notepaper.addToTab (the planner
--- books, gzreader_planner.lua). Colours: a colour screen's tint and edge.
Notepaper.TABS = {
    { id = "paper", label = _("Paper"), groups = {
        -- (each ruling, then the same with a margin beside it)
        { label = _("Lines"), ids = { "blank", "ruled-narrow", "ruled-narrow-margin", "ruled-medium", "ruled-medium-margin",
            "ruled-medium-top", "ruled-medium-bottom", "ruled-wide", "ruled-wide-margin", "college", "legal",
            "vertical", "vertical-margin", "two-column", "cornell" } },
        { label = _("Grids and dots"), ids = { "graph", "graph-large", "dots", "dots-top", "dots-bottom", "isometric-grid", "isometric-dots",
            "maths-squares" } },
        { label = _("Layouts"), ids = { "meeting", "storyboard", "music" } }, -- (Music: in the Music pack once that's downloaded, the owner 2026-12-01),
        -- (the planning pages, in groups: gzreader_plannerpages.lua fills them; Layouts gets its notes pages,
        -- Lists its list pages after the checklists)
        { label = _("Goals") },
        { label = _("Reviews") },
        { label = _("Lists"), ids = { "checklist", "checklist-small" } },
    } },
    { id = "plan", label = _("Planners"), tint = { 0xE6, 0xEE, 0xFB }, edge = { 0x2E, 0x6B, 0xD6 }, groups = {
        { label = _("Day"), ids = { "daily" } },
        { label = _("Week"), ids = { "weekly", "weekly-2" } },
        { label = _("Month"), ids = { "monthly" } },
    } },
    -- (trackers and the health pages, in groups: gzreader_plannerpages.lua fills them)
    { id = "health", label = _("Health"), tint = { 0xFC, 0xE8, 0xEF }, edge = { 0xD6, 0x3E, 0x7A }, groups = {
        { label = _("Habits"), ids = { "habit" } },
        { label = _("Body") },
        { label = _("Fitness") },
        { label = _("Food") },
        { label = _("Wellbeing") },
    } },
    -- (the money pages, in groups: gzreader_plannerpages.lua fills them)
    { id = "money", label = _("Money"), tint = { 0xE2, 0xF4, 0xF1 }, edge = { 0x14, 0x94, 0x8C }, groups = {
        { label = _("Budget") },
        { label = _("Saving") },
        { label = _("Debt") },
    } },
    { id = "own", label = _("Yours"), own = true, tint = { 0xFD, 0xF0, 0xD9 }, edge = { 0xE8, 0x9A, 0x1C } },
}

--- More tabs than this (GZreader's own, each pack downloaded, + Packs): a few at a time, a › tab to the next few.
Notepaper.MAX_TABS = 7
Notepaper.NEXT = "\0next"

--- The tabs drawn, of `all`: all of them while they fit (`max`); else the page of them tab `current` is on (`page`
--- when it's the last one: + Packs), a › tab to the next page, and the last. Returns them and the page.
function Notepaper.shownTabs(all, current, page, max)
    if #all <= max then return all, 1 end
    local per = max - 2
    local rest = {}
    for i = 1, #all - 1 do rest[#rest + 1] = all[i] end
    local pages = math.ceil(#rest / per)
    for i, t in ipairs(rest) do if t.id == current then page = math.ceil(i / per) end end
    page = math.max(1, math.min(pages, page or 1))
    local out = {}
    for i = (page - 1) * per + 1, math.min(#rest, page * per) do out[#out + 1] = rest[i] end
    out[#out + 1] = { id = Notepaper.NEXT, label = "\u{203A}" }
    out[#out + 1] = all[#all]
    return out, page
end

--- Papers made on the Kindle (the single planner pages: gzreader_planner,
--- gzreader_plannerpages): id ("tpl:<page>") → { id, label, make() → the
--- PNG's path (drawn the first time), paint (its tile), w, h }.
Notepaper.made = {}

--- A made paper `item` put in group `group` of tab `tab_id`, and known by its id.
function Notepaper.addMade(tab_id, group, item)
    Notepaper.made[item.id] = item
    Notepaper.addToTab(tab_id, group, item)
end

--- `item` ({ id, label, tile (a picture's path), … }) added to group `group` of tab `tab_id`
--- (the group made when it isn't there); for things that aren't papers, such as planner books.
function Notepaper.addToTab(tab_id, group, item)
    for _i, t in ipairs(Notepaper.TABS) do
        if t.id == tab_id then
            t.groups = t.groups or {}
            for _j, g in ipairs(t.groups) do
                if g.label == group then g.items = g.items or {}; g.items[#g.items + 1] = item; return end
            end
            t.groups[#t.groups + 1] = { label = group, items = { item } }
            return
        end
    end
end

--- The papers chosen last, newest first (at most Notepaper.RECENT): the
--- Paper tab's Recent group. Kept in `gzreader_paper_recent`.
Notepaper.RECENT = 6
function Notepaper.recent()
    local ids = G_reader_settings and G_reader_settings:readSetting("gzreader_paper_recent")
    return type(ids) == "table" and ids or {}
end

--- Paper `id` was chosen: first in Recent (once; the oldest drops off).
function Notepaper.used(id)
    if type(id) ~= "string" or not G_reader_settings then return end
    local out = { id }
    for _i, old in ipairs(Notepaper.recent()) do
        if old ~= id and #out < Notepaper.RECENT then out[#out + 1] = old end
    end
    G_reader_settings:saveSetting("gzreader_paper_recent", out)
end

--- The tabs as the window shows them: { id, label, tint, edge, groups = { { label, items } } },
--- items being papers (Notepaper.get) and added items; your own tab only when you have papers.
--- opts.create: a new drawing's window (items marked create_only, the planner books, too).
function Notepaper.tabs(opts)
    opts = opts or {}
    -- (the planners: the single pages as papers for any page; the books, only for a new drawing: gzreader_planner)
    local ok, Planner = pcall(require, "gzreader_planner")
    if ok and type(Planner) == "table" and Planner.register then Planner.register() end
    local out = {}
    local PP = PaperPacks()
    local pack_tabs = PP.tabs()
    local replaced = {} -- (GZreader's tab id → the hub's pack of it, downloaded: Paper, Planners, Health, Money as the hub arranged them)
    local moved = {} -- (GZreader's own pages in a downloaded pack of another tab: there, not here too, e.g. Music in the Music pack)
    for _i, pt in ipairs(pack_tabs) do
        if pt.replaces and #pt.groups > 0 then replaced[pt.replaces] = pt end
    end
    for _i, pt in ipairs(pack_tabs) do
        if #pt.groups > 0 and not (pt.replaces and replaced[pt.replaces] == pt) then
            for _j, g in ipairs(pt.groups) do
                for _k, it in ipairs(g.items) do if it.builtin then moved[it.id] = true end end
            end
        end
    end
    for _i, t in ipairs(Notepaper.TABS) do
        local groups = {}
        local hub = replaced[t.id]
        if hub then
            local has_books = false
            for _j, g in ipairs(hub.groups) do
                local items = {}
                for _k, it in ipairs(g.items) do
                    if it.create_only then has_books = true end
                    if opts.create or not it.create_only then items[#items + 1] = it end
                end
                if #items > 0 then groups[#groups + 1] = { label = g.label, items = items } end
            end
            -- (a hub's pack from before it had the planner books: GZreader's own, for a new drawing)
            if not has_books then
                for _j, g in ipairs(t.groups or {}) do
                    local items = {}
                    for _k, it in ipairs(g.items or {}) do
                        if it.create_only and opts.create then items[#items + 1] = it end
                    end
                    if #items > 0 then groups[#groups + 1] = { label = g.label, items = items } end
                end
            end
        elseif t.own then
            local own = Notepaper.own()
            if #own > 0 then groups[1] = { label = _("Your papers"), items = own } end
        else
            for _j, g in ipairs(t.groups or {}) do
                local items = {}
                for _k, id in ipairs(g.ids or {}) do
                    local p = not moved[id] and Notepaper.get(id)
                    if p then items[#items + 1] = p end
                end
                for _k, it in ipairs(g.items or {}) do
                    if (opts.create or not it.create_only) and not moved[it.id] then items[#items + 1] = it end
                end
                if #items > 0 then groups[#groups + 1] = { label = g.label, items = items } end
            end
        end
        if t.id == "paper" then
            -- first: the papers chosen last (each still in its own group too)
            local items = {}
            for _k, id in ipairs(Notepaper.recent()) do
                local p = Notepaper.get(id)
                if p and (opts.create or not p.create_only) then items[#items + 1] = p end
            end
            if #items > 0 then table.insert(groups, 1, { label = _("Recent"), items = items, recent = true }) end
        end
        if #groups > 0 then out[#out + 1] = { id = t.id, label = hub and hub.label or t.label, tint = t.tint, edge = t.edge, groups = groups } end
    end
    -- then the packs downloaded to this Kindle, a tab each (their sub-packs its chips); last, the packs there are to download
    for _i, t in ipairs(pack_tabs) do
        if #t.groups > 0 and not (t.replaces and replaced[t.replaces] == t) then
            -- (a planner book moved to a pack of its own: there too only for a new drawing)
            local groups = {}
            for _j, g in ipairs(t.groups) do
                local items = {}
                for _k, it in ipairs(g.items) do if opts.create or not it.create_only then items[#items + 1] = it end end
                if #items > 0 then groups[#groups + 1] = { label = g.label, items = items } end
            end
            if #groups > 0 then
                local shown = {}
                for k, v in pairs(t) do shown[k] = v end
                shown.groups = groups
                out[#out + 1] = shown
            end
        end
    end
    out[#out + 1] = { id = PP.TAB, label = _("+ Packs"), packs = true, tint = { 0xEC, 0xE6, 0xFB }, edge = { 0x7A, 0x4B, 0xD6 }, groups = {} }
    return out
end

--- The papers GZreader offered before these: no longer in the chooser, but
--- a page drawn on one is still known as it (and stays on it).
--- More of GZreader's own papers, beside the Scribe's thirty (LIST): from the Grids and guides pack, which is gone
--- (the owner, 2026-12-01: in Paper's Grids and dots now). The pack's own files, so a page drawn on one is still known.
Notepaper.MORE = {
    { id = "isometric-grid", label = _("Isometric grid"), file = "isometric-grid.png" },
    { id = "isometric-dots", label = _("Isometric dots"), file = "isometric-dots.png" },
    { id = "maths-squares", label = _("Maths squares"), file = "maths-squares.png" },
}

Notepaper.EARLIER = {
    { id = "wide", label = _("Wide ruled (punched)"), file = "wide.png" },
    { id = "gregg", label = _("Gregg ruled"), file = "gregg.png" },
    -- (the margin papers before they had their punched holes)
    { id = "ruled-medium-margin-plain", label = _("Medium ruled with margin (no holes)"), file = "ruled-medium-margin-plain.png" },
    { id = "ruled-wide-margin-plain", label = _("Wide ruled with margin (no holes)"), file = "ruled-wide-margin-plain.png" },
    { id = "ruled-narrow-margin-plain", label = _("Narrow ruled with margin (no holes)"), file = "ruled-narrow-margin-plain.png" },
}

Notepaper.MAX_SIDE, Notepaper.MAX_BYTES = 1440, 600 * 1024

--- Where your own papers go (nil when there's no settings folder: tests).
function Notepaper.ownDir()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok or not DataStorage then return nil end
    return DataStorage:getSettingsDir() .. "/gzreader-notepaper"
end

--- A PNG's width and height from its header (nil when it isn't one).
function Notepaper.pngSize(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(24)
    local size = f:seek("end")
    f:close()
    if not head or #head < 24 or head:sub(1, 8) ~= "\137PNG\r\n\26\n" then return nil end
    local function be(i) local a, b, c, d = head:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
    return be(17), be(21), size
end

--- Your own papers: { id = "own:<file>", label, path, w, h }, by name.
function Notepaper.own()
    local dir = Notepaper.ownDir()
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not (dir and ok and lfs and lfs.attributes(dir, "mode") == "directory") then return {} end
    local out = {}
    for name in lfs.dir(dir) do
        if name:lower():match("%.png$") then
            local w, h, size = Notepaper.pngSize(dir .. "/" .. name)
            if w and w > 0 and h > 0 and math.max(w, h) <= Notepaper.MAX_SIDE and size <= Notepaper.MAX_BYTES then
                out[#out + 1] = { id = "own:" .. name, label = (name:gsub("%.[Pp][Nn][Gg]$", "")), path = dir .. "/" .. name,
                    w = w, h = h, own = true }
            end
        end
    end
    table.sort(out, function(a, b) return a.label:lower() < b.label:lower() end)
    return out
end

--- Every paper: Blank, the ones that come with GZreader, your own, then the downloaded packs'.
function Notepaper.all()
    local out = {}
    for _i, p in ipairs(Notepaper.LIST) do out[#out + 1] = p end
    for _i, p in ipairs(Notepaper.own()) do out[#out + 1] = p end
    for _i, p in ipairs(PaperPacks().papers()) do out[#out + 1] = p end
    return out
end

--- The quick note's papers: a sticky note's own, square and small (the
--- owner, 2026-12-01: "templates sized just for quick note drawing: sticky
--- note, lined sticky, etc."). Only the quick note's drawing offers them
--- (the drawing screen's Paper there); tools/gzreader/make_notepaper.py.
Notepaper.STICKY_SIDE = 720
Notepaper.STICKY = {
    { id = "sticky-plain", label = _("Sticky note"), file = "sticky-plain.png" },
    { id = "sticky-lined", label = _("Lined sticky"), file = "sticky-lined.png" },
    { id = "sticky-grid", label = _("Grid sticky"), file = "sticky-grid.png" },
    { id = "sticky-dots", label = _("Dotted sticky"), file = "sticky-dots.png" },
    { id = "sticky-list", label = _("Checklist sticky"), file = "sticky-list.png" },
}
for _i, p in ipairs(Notepaper.STICKY) do p.w, p.h = Notepaper.STICKY_SIDE, Notepaper.STICKY_SIDE end

--- The sticky paper the quick note's drawing starts on: the one chosen there
--- last (its own setting: never the paper of a full-page drawing).
function Notepaper.stickyLast()
    local id = G_reader_settings and G_reader_settings:readSetting("gzreader_quicknote_paper")
    for _i, p in ipairs(Notepaper.STICKY) do if p.id == id then return id end end
    return Notepaper.STICKY[1].id
end
function Notepaper.setStickyLast(id)
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_quicknote_paper", id) end
end

--- The ruled papers' lines, in the page's own units (a paper's pixel is one):
--- `top` the first line's y, `step` between lines, `bottom` the last line's
--- reach, `left` where writing starts (past a margin line). For text put on
--- the lines (the pen pal's replies: gzreader_drawask.lua). From
--- tools/gzreader/make_notepaper.py's ruled(): TOP 150, BOTTOM 1370, MARGIN_X 190.
Notepaper.RULES = {
    ["ruled-narrow"] = { top = 150, step = 29, bottom = 1370, left = 70 },
    ["ruled-narrow-margin"] = { top = 150, step = 29, bottom = 1370, left = 204 },
    ["ruled-medium"] = { top = 150, step = 37, bottom = 1370, left = 70 },
    ["ruled-medium-margin"] = { top = 150, step = 37, bottom = 1370, left = 204 },
    ["ruled-wide"] = { top = 150, step = 46, bottom = 1370, left = 70 },
    ["ruled-wide-margin"] = { top = 150, step = 46, bottom = 1370, left = 204 },
}
function Notepaper.rule(id) return Notepaper.RULES[id] end

function Notepaper.get(id)
    for _i, p in ipairs(Notepaper.LIST) do if p.id == id then return p end end
    for _i, p in ipairs(Notepaper.STICKY) do if p.id == id then return p end end
    for _i, p in ipairs(Notepaper.EARLIER) do if p.id == id then return p end end
    if type(id) == "string" and id:sub(1, 4) == "own:" then
        for _i, p in ipairs(Notepaper.own()) do if p.id == id then return p end end
    end
    if type(id) == "string" and id:sub(1, 5) == "pack:" then return PaperPacks().get(id) end
    -- (GZreader's own beside the Scribe's thirty: once in a pack, Grids and guides)
    for _i, p in ipairs(Notepaper.MORE) do if p.id == id then return p end end
    if type(id) == "string" and id:sub(1, 4) == "tpl:" then
        -- (a planner page: known once the planners are registered)
        if not Notepaper.made[id] then pcall(function() require("gzreader_planner").register() end) end
        return Notepaper.made[id]
    end
end

--- A planner book by its id ("planner:<id>"): not a paper (get() knows none), a note of many linked pages,
--- offered for a new drawing. A hub can arrange them in its packs (gzreader_paperpacks).
function Notepaper.book(id)
    if type(id) ~= "string" or id:sub(1, 8) ~= "planner:" then return nil end
    pcall(function() require("gzreader_planner").register() end)
    for _i, t in ipairs(Notepaper.TABS) do
        for _j, g in ipairs(t.groups or {}) do
            for _k, it in ipairs(g.items or {}) do if it.id == id and it.create_only then return it end end
        end
    end
end

--- Paper `p`'s picture file (nil for blank).
function Notepaper.path(p)
    if not p then return nil end
    if p.make then return p.make() end -- (a planner page: drawn the first time it's used)
    return p.path or (p.file and (Notepaper.DIR .. "/" .. p.file)) or nil
end

--- The small square picture the chooser shows for paper `p` (a corner of
--- the page, its lines darkened): nil for blank and for your own papers.
function Notepaper.tile(p)
    if not (p and p.file) then return nil end
    return Notepaper.DIR .. "/tiles/" .. p.file
end

local cache = {}
--- Paper `id`'s picture as a data URL (nil for blank, or a paper that's missing).
function Notepaper.dataURL(id)
    local p = Notepaper.get(id)
    local path = Notepaper.path(p)
    if not path then return nil end
    if cache[id] then return cache[id] end
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    cache[id] = "data:image/png;base64," .. require("gzreader_b64").encode(data)
    return cache[id]
end

--- Paper `id` as Memos keeps a background: the image element and its file
--- (nil for blank). `now`: milliseconds (the file's `created`).
function Notepaper.element(id, now)
    local url = Notepaper.dataURL(id)
    if not url then return nil end
    local file_id = Drawing.randomId()
    local p = Notepaper.get(id)
    local el = {
        id = Drawing.randomId(), type = "image", x = 0, y = 0, width = p.w or Notepaper.W, height = p.h or Notepaper.H,
        angle = 0, strokeColor = "#1e1e1e", backgroundColor = "transparent", strokeWidth = 2, opacity = 100,
        isDeleted = false, groupIds = Drawing.list(), boundElements = Drawing.list(),
        seed = Drawing.randomSeed(), locked = true, fileId = file_id, scale = Drawing.list({ 1, 1 }),
    }
    local file = { mimeType = "image/png", dataURL = url, created = now or (os.time() * 1000) }
    return el, file_id, file
end

--- A new page's scene on paper `id` (a plain new scene for blank).
function Notepaper.scene(id)
    local scene = Drawing.newScene()
    local el, file_id, file = Notepaper.element(id)
    if el then
        scene.elements[1] = el
        scene.files[file_id] = file
    end
    return scene
end

--- True for a scene's background: a locked picture under everything (as
--- Memos makes one), or one of these papers.
function Notepaper.isBackground(scene, el)
    if type(el) ~= "table" or el.type ~= "image" or el.isDeleted then return false end
    if el.locked == true then
        for _i, x in ipairs(scene and scene.elements or {}) do
            if not x.isDeleted then return x == el end
        end
    end
    return Notepaper.idOf(scene, el) ~= nil
end

--- Which of these papers picture `el` is (its pixels), or nil.
function Notepaper.idOf(scene, el)
    local f = type(scene) == "table" and type(scene.files) == "table" and el and scene.files[el.fileId]
    local url = type(f) == "table" and f.dataURL
    if type(url) ~= "string" then return nil end
    for _i, p in ipairs(Notepaper.LIST) do
        if p.file and Notepaper.dataURL(p.id) == url then return p.id end
    end
    for _i, p in ipairs(Notepaper.MORE) do
        if Notepaper.dataURL(p.id) == url then return p.id end
    end
    for _i, p in ipairs(Notepaper.EARLIER) do
        if Notepaper.dataURL(p.id) == url then return p.id end
    end
    for _i, p in ipairs(Notepaper.STICKY) do
        if Notepaper.dataURL(p.id) == url then return p.id end
    end
    for _i, p in ipairs(Notepaper.own()) do
        if Notepaper.dataURL(p.id) == url then return p.id end
    end
    for id, p in pairs(Notepaper.made) do
        if p.made_path and Notepaper.dataURL(id) == url then return id end
    end
    for _i, p in ipairs(PaperPacks().papers()) do
        if Notepaper.dataURL(p.id) == url then return p.id end
    end
end

--- The scene's background element, or nil.
function Notepaper.background(scene)
    for _i, el in ipairs(scene and scene.elements or {}) do
        if Notepaper.isBackground(scene, el) then return el end
    end
end

return Notepaper
