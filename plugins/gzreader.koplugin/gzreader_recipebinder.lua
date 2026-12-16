--[[--
The Recipes tab in the Bookshelf view, as a family cookbook: a ring binder
lying on the kitchen counter, open at its contents page. It's one of the
tab's two looks there (Settings → Accounts and services → Recipes → Look);
the other is the recipe box (gzreader_recipebox.lua). The other views keep
the list (gzreader_recipes.lua).

- the binder's cloth cover, three metal rings through the page's punched
  holes, a red margin line;
- Mealie's categories as divider tabs standing out of the page's right
  edge, top to bottom: All first, the chosen one black and sticking out
  further; More… when they don't all fit (the list's Category window);
- across the top a strip of label-maker tape: Search (it shows the words
  searched for);
- "Contents" in handwriting, with the category and how many recipes; under
  it the recipes on ruled lines, each name in handwriting, dotted leaders,
  how long it takes;
- at the foot: the order and New recipe as paper tags, More recipes while
  Mealie has more, and the page's dog-eared corner: which page, and a tap
  turns it (from the last page back to the first);
- Refresh as a paper tag beside the tape; when the list was fetched beside
  "Contents".

The binder fills the tab from under the status bar to the tab bar: the
list's own foot (‹ 1/2 ›, ZenOS's pager) isn't drawn, and its room is the
binder's (gzreader_covermenu.lua's CoverMenu.footer, as the Library).

On a colour screen the cover is green cloth, the paper cream with blue
lines and a pink margin, the tape blue and the dividers in five colours;
greys everywhere else.

As in the box, the page draws the tab's own rows (Recipes:rootItems), so a
tap, Press or a letter does what the row did; only the dividers and the
page corner are this view's. A recipe opens as a page of the binder
(gzreader_recipepage.lua).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local function Shop() return require("gzreader_bookshop") end
local function Box() return require("gzreader_recipebox") end

local Binder = {
    LOOK_KEY = "gzreader_recipes_look", -- "binder" (the default) or "box"
    ROW_H = 40,
    TAB_H = 78,
    MAX_TABS = 7,
    -- { grey (0 white … 1 black), { r, g, b } on a colour screen }
    PAL = {
        counter = { 0.10, { 235, 228, 211 } },
        cover = { 0.62, { 47, 93, 80 } },
        hole = { 0.80, { 29, 61, 52 } },
        paper = { 0, { 253, 249, 238 } },
        rule = { 0.18, { 184, 212, 227 } },
        margin = { 0.30, { 231, 163, 163 } },
        tape = { 0.92, { 31, 78, 140 } },
        metal = { 0.16, { 217, 212, 196 } },
        corner = { 0.14, { 184, 212, 227 } },
        stain = { 0.04, { 226, 204, 176 } },
        tabs = { { 0.10, { 241, 200, 118 } }, { 0.22, { 156, 199, 165 } }, { 0.03, { 234, 165, 149 } },
                 { 0.14, { 169, 196, 232 } }, { 0.20, { 214, 184, 224 } } },
    },
}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

---------------------------------------------------------------- which look

--- The Recipes tab's look in the Bookshelf view: "binder" (the cookbook,
--- the default) or "box" (the recipe box and its index cards).
function Binder.look()
    local v = G_reader_settings and G_reader_settings:readSetting(Binder.LOOK_KEY)
    return v == "box" and "box" or "binder"
end

function Binder.setLook(v)
    if v == "box" then G_reader_settings:saveSetting(Binder.LOOK_KEY, "box")
    else G_reader_settings:delSetting(Binder.LOOK_KEY) end
end

--- The binder instead of the list: the Bookshelf view with the binder
--- look, and the connected tab's rows (it has a Search row).
function Binder.applies(m, tab)
    if Binder.look() ~= "binder" then return false end
    if type(m) ~= "table" or type(m.item_table) ~= "table" or not tab then return false end
    if not Shop().bookshelf() then return false end
    for _i, it in ipairs(m.item_table) do
        if type(it) == "table" and it.gz_recipes == "search" then return true end
    end
    return false
end

---------------------------------------------------------------- where things go

--- Where everything goes in a w x h page (px; s = the screen's scale
--- function). `kinds`: the box's kinds (gzreader_recipebox.lua View.kinds).
--- Pure: tested in run_tests.lua. { fits, per_page, row_h, cover, page,
--- holes = { y… }, margin_x, text = { x, w }, search, refresh, head, list,
--- foot = { y, h }, corner, tabs (how many fit), tab = { x, y, w, h, gap,
--- out }, pages = { { first, last } }, flow }.
function Binder.layout(kinds, w, h, s)
    s = s or S
    local L = { w = w, h = h, fits = true, pages = {}, flow = {}, row_h = s(Binder.ROW_H) }
    local pad = s(14)
    local tabs_w = s(46)
    local top = s(8)
    L.cover = { x = pad, y = top, w = w - 2 * pad - tabs_w, h = h - top - s(8) }
    L.page = { x = L.cover.x + s(34), y = L.cover.y + s(10), w = L.cover.w - s(34), h = L.cover.h - s(20) }
    local P = L.page
    L.holes = { P.y + math.floor(P.h * 0.17), P.y + math.floor(P.h * 0.5), P.y + math.floor(P.h * 0.83) }
    L.hole_x = P.x + s(15)
    L.margin_x = P.x + s(32)
    L.text = { x = P.x + s(44), w = P.w - s(44) - s(16) }
    local refresh_w = s(112)
    L.search = { x = L.text.x, y = P.y + s(14), w = math.min(L.text.w - refresh_w - s(12), s(340)), h = s(42) }
    L.refresh = { x = L.text.x + L.text.w - refresh_w, y = L.search.y, w = refresh_w, h = L.search.h }
    L.head = { y = L.search.y + L.search.h + s(10), h = s(46) }
    L.foot = { y = P.y + P.h - s(12) - s(44), h = s(44) }
    L.corner = { x = P.x + P.w - s(84), y = L.foot.y, w = s(84), h = s(44) }
    L.list = { y = L.head.y + L.head.h + s(4) }
    L.list.h = L.foot.y - s(10) - L.list.y
    L.per_page = math.floor(L.list.h / L.row_h)
    -- the dividers, down the page's right edge
    local gap = s(6)
    local first_y = P.y + s(24)
    local room = P.y + P.h - s(12) - first_y
    L.tabs = clamp(math.floor((room + gap) / (s(Binder.TAB_H) + gap)), 2, Binder.MAX_TABS)
    L.tab = { x = P.x + P.w, y = first_y, w = s(38), out = tabs_w, h = s(Binder.TAB_H), gap = gap }
    if L.per_page < 3 or L.text.w < s(240) or room < 2 * s(Binder.TAB_H) then
        L.fits = false
        return L
    end
    for i, k in ipairs(kinds or {}) do
        if k == "card" or k == "note" then L.flow[#L.flow + 1] = i end
    end
    local n = #L.flow
    for first = 1, math.max(n, 1), L.per_page do
        L.pages[#L.pages + 1] = { first = first, last = math.min(n, first + L.per_page - 1) }
    end
    return L
end

---------------------------------------------------------------- what's on a page

--- A paper tag's width for its label (measured; a guess where it can't be).
local function tagWidth(label, has_letter)
    local w = S(30) + #label * S(8)
    pcall(function()
        local TextWidget = require("ui/widget/textwidget")
        local t = TextWidget:new{ text = label, face = Font:getFace("cfont", 13), bold = true }
        w = S(30) + t:getSize().w
        t:free()
    end)
    return w + (has_letter and S(24) or 0)
end

--- What's on page `n` of `m` (the tab's Menu: its page count for the
--- corner): each place with its row of the list, or an entry of its own
--- (a divider, the corner); its letter (those that do something, in
--- order). `tab`: the Recipes tab (cats, filter, list, setFilter,
--- askCategory). `width_of(label)`: a tag's width (tests).
function Binder.fill(L, n, items, kinds, tab, shortcuts, m, width_of)
    width_of = width_of or tagWidth
    local out = {}
    local k = 0
    local function letter()
        k = k + 1
        return shortcuts and shortcuts[k] or nil
    end
    local function rowOf(kind)
        for i, kk in ipairs(kinds) do if kk == kind then return items[i], i end end
    end
    local function acts(e) return type(e) == "table" and type(e.callback) == "function" and e.select_enabled ~= false end
    -- Search, the tape; Refresh, a tag beside it
    local e, i = rowOf("search")
    if e then
        out[#out + 1] = { kind = "search", x = L.search.x, y = L.search.y, w = L.search.w, h = L.search.h, entry = e, i = i, acts = acts(e), letter = acts(e) and letter() or nil }
    end
    e, i = rowOf("refresh")
    if e then
        out[#out + 1] = { kind = "refresh", label = _("Refresh"), x = L.refresh.x, y = L.refresh.y, w = L.refresh.w, h = L.refresh.h, entry = e, i = i,
            acts = acts(e), letter = acts(e) and letter() or nil }
    end
    -- the contents
    local page = L.pages[n] or { first = 1, last = 0 }
    for kk = page.first, page.last do
        local idx = L.flow[kk]
        local row = items[idx]
        local a = kinds[idx] == "card" and acts(row)
        out[#out + 1] = { kind = kinds[idx] == "card" and "line" or "note", x = L.text.x, y = L.list.y + (kk - page.first) * L.row_h,
            w = L.text.w, h = L.row_h, entry = row, i = idx, acts = a, letter = a and letter() or nil }
    end
    -- the foot: the order, New recipe, More recipes; the corner
    local tags = {}
    local oe, oi = rowOf("order")
    if oe then tags[#tags + 1] = { kind = "order", entry = oe, i = oi, label = tostring(oe.mandatory or oe.text or "") } end
    local ne, ni = rowOf("new")
    if ne then tags[#tags + 1] = { kind = "new", entry = ne, i = ni, label = "+ " .. _("New recipe"), short = "+ " .. _("New") } end
    local me, mi = rowOf("more")
    if me then
        local label = _("More recipes")
        if me.mandatory and me.mandatory ~= "" then label = label .. " · " .. me.mandatory end
        tags[#tags + 1] = { kind = "more", entry = me, i = mi, label = label, short = _("More") .. " ›" }
    end
    local pages = m and m.page_num or #L.pages
    local here = m and m.page or n
    local corner
    if pages > 1 then
        corner = { kind = "corner", label = T("%1/%2 ›", here, pages), acts = true, x = L.corner.x, y = L.corner.y, w = L.corner.w, h = L.corner.h,
            entry = { text = _("Turn the page"), gz_binder = "corner", callback = function()
                if not m then return end
                m.page = here < pages and here + 1 or 1
                m:updateItems(1)
            end } }
    end
    local tgap = S(10)
    local right = (corner and corner.x - tgap or L.text.x + L.text.w)
    local room = right - L.text.x
    local x = L.text.x
    -- (the tags' long labels when they all fit, the short ones otherwise)
    local wanted = tgap * math.max(0, #tags - 1)
    for _t, t in ipairs(tags) do
        t.acts = acts(t.entry)
        t.letter = t.acts and letter() or nil
        wanted = wanted + width_of(t.label, t.letter ~= nil and shortcuts ~= nil)
    end
    for _t, t in ipairs(tags) do
        if wanted > room and t.short then t.label = t.short end
        t.w = math.min(width_of(t.label, t.letter ~= nil and shortcuts ~= nil), math.floor((room - tgap * (#tags - 1)) / math.max(1, #tags)))
        t.x, t.y, t.h = x, L.foot.y, L.foot.h
        x = x + t.w + tgap
        out[#out + 1] = t
    end
    if corner then
        corner.letter = letter()
        out[#out + 1] = corner
    end
    -- the dividers
    local chosen = tab and tab.filter and tab.filter.category or nil
    local divs = Box().dividers(tab and tab.cats, chosen, L.tabs)
    for d, div in ipairs(divs) do
        local entry
        if div.all then
            entry = { text = _("All"), gz_divider = "all", callback = function() tab:setFilter({ category = false }) end }
        elseif div.more then
            entry = { text = _("More…"), gz_divider = "more", callback = function() tab:askCategory() end }
        else
            entry = { text = div.name, gz_divider = div.id, callback = function() tab:setFilter({ category = { id = div.id, name = div.name } }) end }
        end
        local on = divs.chosen == d
        out[#out + 1] = { kind = "tab", n = d, chosen = on, label = entry.text, entry = entry, acts = true, letter = letter(),
            x = L.tab.x, y = L.tab.y + (d - 1) * (L.tab.h + L.tab.gap), w = on and L.tab.out or L.tab.w, h = L.tab.h }
    end
    return out
end

--- What the heading says beside "Contents": the category, how many, and
--- when the list was fetched (`fetched`: Refresh's row's "18 recipes · just
--- now": its part after the dot).
function Binder.section(tab, fetched)
    local f = tab and tab.filter or {}
    local name = f.category and f.category.name or (f.search and T(_("“%1”"), f.search)) or _("Everything")
    local list = tab and tab.list
    if list then name = name .. " · " .. tostring(list.total or #(list.items or {})) end
    local when = type(fetched) == "string" and fetched:match("·%s*(.-)%s*$")
    if when and when ~= "" then name = name .. " · " .. when end
    return name
end

---------------------------------------------------------------- painting bits

local fill = function(...) return Box().fillWith(...) end

--- Text turned to read down (a divider's tab): drawn on a small buffer of
--- the screen's kind and turned a quarter turn clockwise. Falls back to the
--- text across when the buffer can't be made.
local function textDown(bb, colour, str, face, bg, fg, cx, cy, max_h, bold)
    local TextWidget = require("ui/widget/textwidget")
    local ok = pcall(function()
        local t = TextWidget:new{ text = str, face = face, bold = bold, fgcolor = fg, max_width = max_h }
        local sz = t:getSize()
        local tmp = Blitbuffer.new(sz.w, sz.h, bb:getType())
        fill(tmp, colour, bg, 0, 0, sz.w, sz.h)
        t:paintTo(tmp, 0, 0)
        t:free()
        local rot = tmp:rotatedCopy(270)
        tmp:free()
        local rw, rh = rot:getWidth(), rot:getHeight()
        bb:blitFrom(rot, cx - math.floor(rw / 2), cy - math.floor(rh / 2), 0, 0, rw, rh)
        rot:free()
    end)
    if not ok then
        Shop().draw.text(bb, str:sub(1, 3), face, cx, cy, { center = true, middle = true, bold = bold, color = fg })
    end
end
Binder.textDown = textDown

local BLACK = { 1, { 20, 20, 20 } }

local Page = WidgetContainer:extend{ w = 0, h = 0 }
function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

local function ring(bb, pl, r, inset)
    if not pl.hot then return end
    pl.hot.dimen = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h }
    if pl.hot.focused then
        local o = inset or 0
        Shop().draw.focusRing(bb, { x = r.x + o, y = r.y + o, w = r.w - 2 * o, h = r.h - 2 * o })
    end
end

--- The label-maker tape: Search.
function Page:paintSearch(bb, x, y, pl)
    local D = Shop().draw
    local sx, sy = x + pl.x, y + pl.y
    local bw = math.max(2, S(2))
    fill(bb, self.colour, Binder.PAL.tape, sx, sy, pl.w, pl.h, S(4))
    bb:paintBorder(sx, sy, pl.w, pl.h, bw, Blitbuffer.COLOR_BLACK, S(4))
    -- the tape's raised edge
    bb:paintRect(sx + bw, sy + bw + S(1), pl.w - 2 * bw, math.max(1, S(1)), Blitbuffer.gray(0.55))
    local left = sx + S(14)
    local side = pl.letter and self.menu.is_enable_shortcut and S(20) or 0
    if side > 0 then left = left + D.badge(bb, self.menu, pl.letter, left, sy + math.floor((pl.h - side) / 2), side) + S(8) end
    -- the magnifier, white on the tape
    local mx, my, mr = left + S(8), sy + math.floor(pl.h / 2) - S(2), S(7)
    bb:paintCircle(mx, my, mr, Blitbuffer.COLOR_WHITE, math.max(2, S(2)))
    for k = 0, S(6) do bb:paintRect(mx + mr - S(2) + k, my + mr - S(2) + k, math.max(2, S(3)), math.max(2, S(3)), Blitbuffer.COLOR_WHITE) end
    left = left + S(26)
    local words = pl.entry.mandatory
    local has = type(words) == "string" and words ~= ""
    local label = has and ("“" .. words .. "”") or _("SEARCH THE BOOK")
    D.text(bb, label, Font:getFace("cfont", 15), left, sy + math.floor(pl.h / 2),
        { middle = true, bold = true, color = Blitbuffer.COLOR_WHITE, max_width = sx + pl.w - S(12) - left })
    ring(bb, pl, { x = sx, y = sy, w = pl.w, h = pl.h })
end

--- A line of the contents: name, dotted leader, time.
function Page:paintLine(bb, x, y, pl)
    local D = Shop().draw
    local lx, ly = x + pl.x, y + pl.y
    local base = ly + pl.h - S(9)
    if pl.kind == "note" then
        D.text(bb, pl.entry.text or "", Font:getFace("cfont", 13), lx, ly + math.floor(pl.h / 2),
            { middle = true, color = D.gray(0.8), max_width = pl.w })
        return
    end
    local left = lx
    local side = pl.letter and self.menu.is_enable_shortcut and S(20) or 0
    if side > 0 then left = left + D.badge(bb, self.menu, pl.letter, left, ly + math.floor((pl.h - side) / 2), side) + S(8) end
    local right = lx + pl.w
    local time = pl.entry.mandatory
    if time and time ~= "" then
        local TextWidget = require("ui/widget/textwidget")
        local t = TextWidget:new{ text = time, face = Font:getFace("cfont", 13), max_width = math.floor(pl.w * 0.35) }
        local sz = t:getSize()
        t:paintTo(bb, right - sz.w, base - sz.h + S(4))
        t:free()
        right = right - sz.w - S(8)
    end
    local name_w = D.text(bb, pl.entry.text or "", D.hand(24), left, ly + math.floor(pl.h / 2), { middle = true, max_width = right - left }).w
    -- the dotted leader, from the name to the time
    local dot = math.max(2, S(2))
    for dx = left + name_w + S(8), right - dot, S(7) do bb:paintRect(dx, base, dot, dot, Blitbuffer.COLOR_BLACK) end
    ring(bb, pl, { x = lx - S(4), y = ly + S(2), w = pl.w + S(8), h = pl.h - S(4) })
end

--- A paper tag at the page's foot.
function Page:paintTag(bb, x, y, pl)
    local D = Shop().draw
    local bw = math.max(2, S(2))
    local tx, ty = x + pl.x, y + pl.y
    local r = math.floor(pl.h / 2)
    local paint = pl.kind == "new" and Binder.PAL.tabs[1] or Binder.PAL.paper
    fill(bb, self.colour, paint, tx, ty, pl.w, pl.h, r)
    bb:paintBorder(tx, ty, pl.w, pl.h, bw, Blitbuffer.COLOR_BLACK, r)
    local side = pl.letter and self.menu.is_enable_shortcut and S(18) or 0
    local left = tx + S(12)
    if side > 0 then left = left + D.badge(bb, self.menu, pl.letter, left, ty + math.floor((pl.h - side) / 2), side) + S(6) end
    D.text(bb, pl.label, Font:getFace("cfont", 13), left, ty + math.floor(pl.h / 2), { middle = true, bold = true, max_width = tx + pl.w - S(12) - left })
    ring(bb, pl, { x = tx, y = ty, w = pl.w, h = pl.h })
end

--- The page's dog-eared corner: which page; a tap turns it.
function Page:paintCorner(bb, x, y, pl)
    local D = Shop().draw
    local bw = math.max(2, S(2))
    local cx, cy = x + pl.x, y + pl.y
    -- the fold: the corner's lower right half in the paper's shadow colour
    for k = 0, pl.h - 1 do
        local from = math.floor(pl.w * (pl.h - k) / pl.h)
        fill(bb, self.colour, Binder.PAL.corner, cx + from, cy + k, pl.w - from, 1)
    end
    bb:paintBorder(cx, cy, pl.w, pl.h, bw, Blitbuffer.COLOR_BLACK)
    local side = pl.letter and self.menu.is_enable_shortcut and S(18) or 0
    local left = cx + S(6)
    if side > 0 then left = left + D.badge(bb, self.menu, pl.letter, left, cy + math.floor((pl.h - side) / 2), side) + S(4) end
    -- (the label in the corner's upper left, clear of the fold)
    D.text(bb, pl.label, Font:getFace("cfont", 14), left, cy + math.floor(pl.h / 2),
        { middle = true, bold = true, max_width = cx + pl.w - S(4) - left })
    ring(bb, pl, { x = cx, y = cy, w = pl.w, h = pl.h })
end

--- A divider's tab, standing out of the page's right edge.
function Page:paintTab(bb, x, y, pl)
    local D = Shop().draw
    local bw, r = math.max(2, S(2)), S(9)
    local tx, ty = x + pl.x, y + pl.y
    local paint = pl.chosen and BLACK or Binder.PAL.tabs[(pl.n - 1) % #Binder.PAL.tabs + 1]
    -- (drawn from under the page's edge, so only its right corners round)
    fill(bb, self.colour, paint, tx - r, ty, pl.w + r, pl.h, r)
    bb:paintBorder(tx - r, ty, pl.w + r, pl.h, bw, Blitbuffer.COLOR_BLACK, r)
    local side = pl.letter and self.menu.is_enable_shortcut and S(16) or 0
    local top = ty + S(4)
    if side > 0 then
        D.badge(bb, self.menu, pl.letter, tx + math.floor((pl.w - side) / 2), top, side)
        top = top + side + S(2)
    end
    local fg = pl.chosen and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    textDown(bb, self.colour, pl.label, Font:getFace("cfont", 12), paint, fg, tx + math.floor(pl.w / 2),
        top + math.floor((ty + pl.h - S(4) - top) / 2), ty + pl.h - S(6) - top, pl.chosen)
    ring(bb, pl, { x = tx, y = ty, w = pl.w, h = pl.h }, S(3))
end

function Page:paintTo(bb, x, y)
    local L = self.L
    local D = Shop().draw
    local PAL = Binder.PAL
    local bw = math.max(2, S(2))
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    fill(bb, self.colour, PAL.counter, x, y, self.w, self.h)
    local by = {}
    for _i, pl in ipairs(self.places) do
        by[pl.kind] = by[pl.kind] or {}
        table.insert(by[pl.kind], pl)
    end
    local function each(kind, fn) for _i, pl in ipairs(by[kind] or {}) do fn(self, bb, x, y, pl) end end
    -- the dividers first: the page lies over their roots
    each("tab", self.paintTab)
    -- the cover and the page
    local c, P = L.cover, L.page
    fill(bb, self.colour, PAL.cover, x + c.x, y + c.y, c.w, c.h, S(8))
    bb:paintBorder(x + c.x, y + c.y, c.w, c.h, bw, Blitbuffer.COLOR_BLACK, S(8))
    fill(bb, self.colour, PAL.paper, x + P.x, y + P.y, P.w, P.h)
    bb:paintBorder(x + P.x, y + P.y, P.w, P.h, bw, Blitbuffer.COLOR_BLACK)
    -- a coffee ring, on colour screens only (on grey it would read as dirt)
    if self.colour then
        local sx, sy, sr = x + P.x + P.w - S(90), y + P.y + P.h - S(140), S(48)
        local ok, col = pcall(Blitbuffer.ColorRGB32, PAL.stain[2][1], PAL.stain[2][2], PAL.stain[2][3], 0xFF)
        if ok and col then bb:paintCircle(sx, sy, sr, col, S(6)) end
    end
    -- the ruled lines under the contents, the margin line
    for k = 1, L.per_page do
        fill(bb, self.colour, PAL.rule, x + P.x + bw, y + L.list.y + k * L.row_h - math.max(1, S(1)), P.w - 2 * bw, math.max(1, S(1)))
    end
    fill(bb, self.colour, PAL.margin, x + L.margin_x, y + P.y + bw, math.max(2, S(2)), P.h - 2 * bw)
    -- the punched holes and the rings through them
    for _i, hy in ipairs(L.holes) do
        local hr = S(8)
        fill(bb, self.colour, PAL.hole, x + L.hole_x - hr, y + hy - hr, 2 * hr, 2 * hr, hr)
        bb:paintBorder(x + L.hole_x - hr, y + hy - hr, 2 * hr, 2 * hr, bw, Blitbuffer.COLOR_BLACK, hr)
        local rx, rw, rh = x + c.x + S(10), L.hole_x - c.x - S(4), S(14)
        fill(bb, self.colour, PAL.metal, rx, y + hy - math.floor(rh / 2), rw, rh, math.floor(rh / 2))
        bb:paintBorder(rx, y + hy - math.floor(rh / 2), rw, rh, bw, Blitbuffer.COLOR_BLACK, math.floor(rh / 2))
        bb:paintRect(rx + S(6), y + hy - math.floor(rh / 2) + S(3), rw - S(12), math.max(1, S(2)), Blitbuffer.COLOR_WHITE)
    end
    -- the heading
    local hy = y + L.head.y + math.floor(L.head.h / 2)
    local hw = D.text(bb, _("Contents"), D.hand(36), x + L.text.x, hy, { middle = true }).w
    do
        local TextWidget = require("ui/widget/textwidget")
        local fetched
        for _i, pl in ipairs(self.places) do if pl.kind == "refresh" then fetched = pl.entry.mandatory end end
        local t = TextWidget:new{ text = Binder.section(self.tab, fetched), face = Font:getFace("cfont", 13), max_width = L.text.w - hw - S(16) }
        local sz = t:getSize()
        t:paintTo(bb, x + L.text.x + L.text.w - sz.w, hy - math.floor(sz.h / 2))
        t:free()
    end
    each("search", self.paintSearch)
    each("refresh", self.paintTag)
    each("line", self.paintLine)
    each("note", self.paintLine)
    each("order", self.paintTag)
    each("new", self.paintTag)
    each("more", self.paintTag)
    each("corner", self.paintCorner)
end

Binder.Page = Page

---------------------------------------------------------------- building it

--- The Library's way of hiding a list's foot (gzreader_covermenu.lua), or
--- nil where it can't be loaded (the foot then stays).
function Binder.footer()
    local ok, CM = pcall(require, "gzreader_covermenu")
    if ok and type(CM) == "table" and CM.footer and CM.hideFooter then return CM end
end

--- Draw the page of `m` (the Recipes tab's list) as the binder. False: it
--- doesn't fit (the box's or the list's turn).
function Binder.build(m, tab, select_number, no_recalculate_dimen)
    local old_dimen = m.dimen and m.dimen:copy()
    local wanted = m.page or 1
    m:_recalculateDimen(no_recalculate_dimen)
    -- (no ‹ 1/2 › under the binder: its room is the binder's; the corner turns the page)
    local foot = Binder.footer()
    if foot then foot.footer(m, false) end
    local W, H = m.item_dimen.w, m.available_height
    local kinds = Box().kinds(m.item_table)
    local L = Binder.layout(kinds, W, H)
    if not L.fits then return false end
    m.page_num = #L.pages
    m.page = clamp(wanted, 1, m.page_num)
    m.layout = {}
    m.item_group:clear()
    m.page_info:resetLayout()
    m.return_button:resetLayout()
    m.content_group:resetLayout()
    local Hot = Shop().Hot
    local page = Page:new{ w = W, h = H, L = L, menu = m, tab = tab, colour = require("gzreader_colour").enabled() }
    page.places = Binder.fill(L, m.page, m.item_table, kinds, tab, m.is_enable_shortcut and m.item_shortcuts or nil, m)
    -- the 5-way: Refresh, Search, each line, the foot, then the dividers as one column
    local rows, row_y, tabs = {}, nil, {}
    page.by_letter = {}
    for _i, pl in ipairs(page.places) do
        if pl.acts then
            if pl.i then pl.entry.idx = pl.i end
            pl.hot = Hot:new{ menu = m, entry = pl.entry, shop = page }
            page[#page + 1] = pl.hot
            if pl.kind == "tab" then
                tabs[#tabs + 1] = pl.hot
            else
                if pl.y ~= row_y then
                    rows[#rows + 1] = {}
                    row_y = pl.y
                end
                table.insert(rows[#rows], pl.hot)
            end
            if pl.letter then page.by_letter[pl.letter] = pl.entry end
        end
    end
    -- (the dividers at the end of each row's reach: Right from anything goes to them)
    for k, r in ipairs(rows) do
        local t = tabs[math.min(#tabs, k)]
        if t then r[#r + 1] = t end
    end
    for _i, r in ipairs(rows) do m.layout[#m.layout + 1] = r end
    table.insert(m.item_group, page)
    m._gz_binder = page
    m._gz_box = nil -- (the box's page, from before the look was changed)
    local fx, fy = 1, 1
    local back = m._gz_binder_last
    for yy, r in ipairs(m.layout) do
        for xx, h in ipairs(r) do
            local e = h.entry
            if back then
                if e == back or (e.gz_recipe and e.gz_recipe == back.gz_recipe) or (e.gz_divider and e.gz_divider == back.gz_divider)
                        or (e.gz_recipes and e.gz_recipes == back.gz_recipes) or (e.gz_more and back.gz_more)
                        or (e.gz_binder and e.gz_binder == back.gz_binder) then
                    fx, fy = xx, yy
                end
            elseif e.gz_recipe and fy == 1 then
                fx, fy = xx, yy
            end
        end
    end
    m:updatePageInfo(select_number or 1)
    if foot then foot.hideFooter(m) end
    if (fx > 1 or fy > 1) and Device:hasDPad() and m.layout[fy] then
        local FocusManager = require("ui/widget/focusmanager")
        m:moveFocusTo(fx, fy, FocusManager.FOCUS_ONLY_ON_NT)
    end
    m:mergeTitleBarIntoLayout()
    UIManager:setDirty(m.show_parent, function()
        return "ui", old_dimen and old_dimen:combine(m.dimen) or m.dimen
    end)
    return true
end

--- Take over the Recipes tab's list in the Bookshelf view with the binder
--- look. Called after the box's apply: whichever look is chosen when the
--- list is drawn is drawn (so changing the look in Settings shows at once).
function Binder.apply(tab)
    local m = tab and tab.menu
    if not m or m._gz_binder_applied or type(m.updateItems) ~= "function" then return end
    m._gz_binder_applied = true
    local prev_update = m.updateItems
    m.updateItems = function(menu, select_number, no_recalculate_dimen)
        if not menu._gz_binder_failed and Binder.applies(menu, tab) then
            local ok, res = pcall(Binder.build, menu, tab, select_number, no_recalculate_dimen)
            if ok and res ~= false then return end
            if not ok then
                require("gzreader_log").warn("recipe binder:", tostring(res))
                menu._gz_binder_failed = true
            end
        end
        menu._gz_binder = nil
        -- (the box or the list: the foot is back)
        if menu._gz_no_footer then
            local foot = Binder.footer()
            if foot then foot.footer(menu, true) end
            menu._gz_footer_room = nil
        end
        return prev_update(menu, select_number, no_recalculate_dimen)
    end
    local prev_key = m.onSelectByShortCut
    m.onSelectByShortCut = function(menu, arg, keyevent)
        local page = menu._gz_binder
        if not page then return prev_key and prev_key(menu, arg, keyevent) end
        local entry = keyevent and page.by_letter[keyevent.key]
        if entry then menu:onMenuSelect(entry) end
        return true
    end
    local prev_select = m.onMenuSelect
    m.onMenuSelect = function(menu, item, ...)
        if menu._gz_binder then menu._gz_binder_last = item end
        if item and item.gz_binder == "corner" then
            if item.callback then item.callback() end
            return true
        end
        return prev_select(menu, item, ...)
    end
    if Binder.applies(m, tab) then pcall(m.updateItems, m) end
end

return Binder
