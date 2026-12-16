--[[--
A recipe in the cookbook binder (the Recipes tab's binder look,
gzreader_recipebinder.lua): a page of the binder, full screen.

- across the top: ‹ Contents (back to the tab), the recipe's category and
  which page, and Cook along (gzreader_cookalong.lua: one step at a time,
  with a kitchen timer);
- the page: the binder's rings and holes, its margin line, the category's
  divider standing out of the right edge (the others beside it: a tap goes
  back to the contents at that category);
- the recipe's name in handwriting; what it makes and how long it takes as
  rubber stamps; Mealie's note on a taped sticky note when it's short (a
  longer one goes under Notes at the end);
- Ingredients with tick boxes, in two columns when every one fits on a
  line (a tap, or Press on it, ticks it off and crosses it out, for the
  time GZreader runs; shared with the index card);
- Method, the steps numbered in circles, from 1 again in each section;
- what doesn't fit goes on the next page: the page's corners turn it (a
  tap, a swipe, the page keys).

On a colour screen the cover is green cloth, the paper cream with blue
lines, the stamps red, the sticky note yellow; greys everywhere else.

Page.rows turns the recipe into lines, Page.layout says where things go,
Page.stampRows lays out the stamps: all pure and tested in run_tests.lua.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Log = require("gzreader_log")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local function Shop() return require("gzreader_bookshop") end
local function Box() return require("gzreader_recipebox") end
local function Binder() return require("gzreader_recipebinder") end
local function Card() return require("gzreader_recipecard") end

local Recipe = {
    ROW_H = 34,
    STICKY_LINES = 6,      -- a note longer than this (at the sticky's width) goes under Notes
    STAMP = { 0.75, { 163, 48, 42 } },
    STICKY = { 0.10, { 251, 229, 138 } },
    TAPE = { 0.06, { 240, 232, 205 } },
}

---------------------------------------------------------------- the lines

--- What the stamps say: what it makes, then the times (prep and cook, or
--- the total when it has neither), at most three.
function Recipe.stampTexts(r)
    local facts = type(r) == "table" and type(r.facts) == "table" and r.facts or {}
    local function starts(f, tpl)
        local p = T(tpl, "")
        return f:sub(1, #p) == p
    end
    local made, total, times = nil, nil, {}
    for _i, f in ipairs(facts) do
        if starts(f, _("Total %1")) then total = f
        elseif starts(f, _("Prep %1")) or starts(f, _("Cook %1")) then times[#times + 1] = f
        elseif not made then made = f end
    end
    local out = {}
    if made then out[1] = made end
    for _i, f in ipairs(times) do out[#out + 1] = f end
    if #times == 0 and total then out[#out + 1] = total end
    while #out > 3 do out[#out] = nil end
    return out
end

--- Stamps in rows that fit `room` px: { { indexes } … }. `width_of(text)`.
function Recipe.stampRows(texts, width_of, room, gap)
    local rows, cur, used = {}, {}, 0
    for i, t in ipairs(texts) do
        local w = width_of(t)
        if #cur > 0 and used + gap + w > room then
            rows[#rows + 1] = cur
            cur, used = {}, 0
        end
        cur[#cur + 1] = i
        used = used + (used > 0 and gap or 0) + w
    end
    if #cur > 0 then rows[#rows + 1] = cur end
    return rows
end

--- Whether the recipe's note goes on the sticky: one note, short enough
--- at the sticky's width (`sticky_lines`: its lines there).
function Recipe.sticky(r, sticky_lines)
    local notes = type(r) == "table" and r.notes or {}
    return #notes == 1 and sticky_lines >= 1 and sticky_lines <= Recipe.STICKY_LINES
end

--- The recipe as the page's lines, in order. `wrap(text, kind)` → its lines
--- (kind "mark": behind a tick box or a number; "col": in a column of two;
--- nil: the full width). `on_sticky`: the note is on the sticky, not here.
--- Each line: { kind = "head" | "section" | "ing" | "ing2" | "step" |
--- "note" | "text" | "blank", text, first, ing (its number, for ticking
--- off), ings = { n, n }, texts = { a, b } (ing2), n (a step's number),
--- keep (never the last line on a page) }.
function Recipe.rows(r, wrap, on_sticky)
    local out = {}
    local function add(row) out[#out + 1] = row end
    local function blank() if #out > 0 and out[#out].kind ~= "blank" then add({ kind = "blank" }) end end
    local function para(kind, text, more)
        for i, line in ipairs(wrap(text, (kind == "ing" or kind == "step") and "mark" or nil)) do
            local row = { kind = kind, text = line, first = i == 1 }
            for k, v in pairs(more or {}) do row[k] = v end
            add(row)
        end
    end
    if r.desc then
        para("text", r.desc)
        blank()
    end
    local ings = r.ingredients or {}
    if #ings > 0 then
        add({ kind = "head", text = _("Ingredients"), keep = true })
        -- two columns when every ingredient is one line there
        local two = true
        for _i, ing in ipairs(ings) do
            if ing.text and #wrap(ing.text, "col") > 1 then two = false end
        end
        local n, pend = 0, nil
        local function flush()
            if pend then add({ kind = "ing2", ings = { pend.n }, texts = { pend.text } }) end
            pend = nil
        end
        for _i, ing in ipairs(ings) do
            if ing.title then
                flush()
                add({ kind = "section", text = ing.title, keep = true })
            else
                n = n + 1
                if two then
                    if pend then
                        add({ kind = "ing2", ings = { pend.n, n }, texts = { pend.text, ing.text } })
                        pend = nil
                    else
                        pend = { n = n, text = ing.text }
                    end
                else
                    para("ing", ing.text, { ing = n })
                end
            end
        end
        flush()
        blank()
    end
    if #(r.steps or {}) > 0 then
        add({ kind = "head", text = _("Method"), keep = true })
        local n = 0
        for _i, st in ipairs(r.steps) do
            if st.title then
                add({ kind = "section", text = st.title, keep = true })
                n = 0
            else
                n = n + 1
                para("step", st.text, { n = n })
            end
        end
        blank()
    end
    if #(r.notes or {}) > 0 and not on_sticky then
        add({ kind = "head", text = _("Notes"), keep = true })
        for _i, nt in ipairs(r.notes) do
            if nt.title then add({ kind = "section", text = nt.title, keep = true }) end
            para("note", nt.text)
        end
    end
    while #out > 0 and out[#out].kind == "blank" do out[#out] = nil end
    if #out == 0 then add({ kind = "text", text = _("This recipe has no ingredients or steps yet."), first = true }) end
    return out
end

---------------------------------------------------------------- where things go

--- The page's parts on a w x h screen (px; s = the screen's scale
--- function). Pure. `sticky`: the note goes on a sticky (the name and the
--- stamps keep clear of it); `stamp_rows`: how many rows of stamps.
--- { fits, row_h, bar, cover, page, holes, hole_x, margin_x, text = { x, w },
--- title = { y, h, w }, stamps = { y, h, w }, sticky, first = { y, rows },
--- next = { y, rows }, foot = { y, h }, tab = { x, y, w, h, gap, out } }.
function Recipe.layout(w, h, s, sticky, stamp_rows)
    s = s or S
    stamp_rows = stamp_rows or 1
    local row_h = s(Recipe.ROW_H)
    local L = { w = w, h = h, row_h = row_h }
    L.bar = { y = 0, h = s(56) }
    local pad, tabs_w = s(14), s(44)
    L.cover = { x = pad, y = L.bar.h + s(14), w = w - 2 * pad - tabs_w }
    L.cover.h = h - L.cover.y - s(14)
    L.page = { x = L.cover.x + s(34), y = L.cover.y + s(10), w = L.cover.w - s(34), h = L.cover.h - s(20) }
    local P = L.page
    L.holes = { P.y + math.floor(P.h * 0.17), P.y + math.floor(P.h * 0.5), P.y + math.floor(P.h * 0.83) }
    L.hole_x = P.x + s(15)
    L.margin_x = P.x + s(32)
    L.text = { x = P.x + s(44), w = P.w - s(44) - s(18) }
    local sticky_w = s(140)
    if sticky then
        L.sticky = { x = P.x + P.w - s(14) - sticky_w, y = P.y + s(14), w = sticky_w }
    end
    local clear = sticky and (L.sticky.x - s(12) - L.text.x) or L.text.w
    L.title = { y = P.y + s(14), h = s(52), w = clear }
    L.stamps = { y = L.title.y + L.title.h + s(4), h = stamp_rows * s(38), w = clear }
    L.foot = { y = P.y + P.h - s(10) - s(44), h = s(44) }
    local bottom = L.foot.y - s(6)
    L.first = { y = L.stamps.y + L.stamps.h + s(10) }
    -- (the sticky's foot: the lines start under it when the stamps end higher)
    if sticky then
        L.sticky.h = s(150)
        L.first.y = math.max(L.first.y, L.sticky.y + L.sticky.h + s(8))
    end
    L.next = { y = P.y + s(14) + s(40) }
    L.first.rows = math.floor((bottom - L.first.y) / row_h)
    L.next.rows = math.floor((bottom - L.next.y) / row_h)
    local gap = s(6)
    L.tab = { x = P.x + P.w, y = P.y + s(24), w = s(36), out = tabs_w, h = s(78), gap = gap }
    L.tabs = math.max(1, math.min(Binder().MAX_TABS, math.floor((P.y + P.h - s(12) - L.tab.y + gap) / (L.tab.h + gap))))
    L.fits = L.first.rows >= 3 and L.text.w >= s(240)
    return L
end

---------------------------------------------------------------- the page

local Page = InputContainer:extend{ covers_fullscreen = true, recipe = nil, page = 1 }

local function face() return Font:getFace("cfont", 16) end

--- The screen's wrap: by what the font measures.
local function measure(f, text)
    local RenderText = require("ui/rendertext")
    return RenderText:sizeUtf8Text(0, Screen:getWidth() * 4, f, text, true, false).x
end

local function wrapper(f, max)
    return function(text)
        local lines = {}
        for para in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
            local cur = ""
            for word in para:gmatch("%S+") do
                local try = cur == "" and word or (cur .. " " .. word)
                if cur == "" or measure(f, try) <= max then cur = try
                else lines[#lines + 1] = cur; cur = word end
            end
            if cur ~= "" then lines[#lines + 1] = cur end
        end
        return lines
    end
end

local MARK_W = 32

function Page:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.colour = require("gzreader_colour").enabled()
    local r = self.recipe
    local D = Shop().draw
    -- the sticky note: one short note
    local probe = Recipe.layout(self.dimen.w, self.dimen.h, nil, true)
    local note_lines = 0
    if #(r.notes or {}) == 1 then
        note_lines = #wrapper(D.hand(19), probe.sticky.w - S(20))(r.notes[1].text)
    end
    local on_sticky = Recipe.sticky(r, note_lines)
    -- the stamps, in rows that fit
    self.stamps = Recipe.stampTexts(r)
    local sface = Font:getFace("cfont", 13)
    local function stampW(t) return measure(sface, t:upper()) + S(24) end
    local room = (on_sticky and probe or Recipe.layout(self.dimen.w, self.dimen.h)).stamps.w
    self.stamp_rows = Recipe.stampRows(self.stamps, stampW, room, S(10))
    self.L = Recipe.layout(self.dimen.w, self.dimen.h, nil, on_sticky, math.max(1, #self.stamp_rows))
    self.on_sticky = on_sticky
    local L = self.L
    local f = face()
    local wraps = {
        mark = wrapper(f, L.text.w - S(MARK_W)),
        col = wrapper(f, math.floor((L.text.w - S(16)) / 2) - S(MARK_W)),
        full = wrapper(f, L.text.w),
    }
    self.rows = Recipe.rows(r, function(text, kind) return wraps[kind or "full"](text) end, on_sticky)
    self.pages = Card().paginate(self.rows, L.first.rows, L.next.rows)
    Card().crossed[r.slug] = Card().crossed[r.slug] or {}
    self.done = Card().crossed[r.slug]
    self.zones = {}
    self.keys = Device:hasDPad() and not Device:isTouchDevice()
    if Device:hasKeys() then
        local g = Device.input.group
        self.key_events = {
            GzClose = { { g.Back } },
            GzNextPage = { { g.PgFwd } },
            GzPrevPage = { { g.PgBack } },
            GzRight = { { "Right" } },
            GzLeft = { { "Left" } },
            GzDown = { { "Down" } },
            GzUp = { { "Up" } },
            GzPress = { { "Press" } },
        }
        if Device:hasKeyboard() then self.key_events.GzCook = { { "C" } } end
    end
    if Device:isTouchDevice() then
        local range = function() return self.dimen end
        self.ges_events = {
            GzTap = { GestureRange:new{ ges = "tap", range = range } },
            GzSwipe = { GestureRange:new{ ges = "swipe", range = range } },
        }
    end
end

function Page:getSize() return self.dimen end

function Page:redraw() UIManager:setDirty(self, function() return "ui", self.dimen end) end

--- What the 5-way moves over on this page: Cook along, then the ingredients.
function Page:focusable()
    local out = { "cook" }
    local c = self.pages[self.page]
    for i = c.first, c.last do
        local row = self.rows[i]
        if row.kind == "ing" and row.first then out[#out + 1] = row.ing
        elseif row.kind == "ing2" then for _k, n in ipairs(row.ings) do out[#out + 1] = n end end
    end
    return out
end

function Page:turn(by)
    local to = math.max(1, math.min(#self.pages, self.page + by))
    if to == self.page then return true end
    self.page = to
    self.focus = nil
    self:redraw()
    return true
end

function Page:tick(ing)
    if not ing then return true end
    self.done[ing] = not self.done[ing] or nil
    self:redraw()
    return true
end

function Page:cook()
    local ok, err = pcall(function() require("gzreader_cookalong").show(self.recipe) end)
    if not ok then Log.warn("cook along:", tostring(err)) end
    return true
end

--- Back to the contents at another category (a divider's tab).
function Page:toCategory(div)
    UIManager:close(self)
    local tab = require("gzreader_recipes").instance
    if not tab or tab.closed then return true end
    if div.all then tab:setFilter({ category = false })
    elseif div.more then tab:askCategory()
    else tab:setFilter({ category = { id = div.id, name = div.name } }) end
    return true
end

function Page:onGzClose() UIManager:close(self); return true end
function Page:onGzNextPage() return self:turn(1) end
function Page:onGzPrevPage() return self:turn(-1) end
function Page:onGzRight() return self:turn(1) end
function Page:onGzLeft() return self:turn(-1) end
function Page:onGzCook() return self:cook() end

function Page:moveFocus(by)
    local here = self:focusable()
    local at = 0
    for k, v in ipairs(here) do if v == self.focus then at = k end end
    at = math.max(1, math.min(#here, at + by))
    self.focus = here[at]
    self:redraw()
    return true
end
function Page:onGzDown() return self:moveFocus(1) end
function Page:onGzUp() return self:moveFocus(-1) end
function Page:onGzPress()
    if self.focus == "cook" then return self:cook() end
    return self:tick(self.focus)
end

local function inside(r, pos) return r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h end

function Page:onGzTap(_arg, ges)
    local pos = ges.pos
    local z = self.zones
    if inside(z.close, pos) then return self:onGzClose() end
    if inside(z.cook, pos) then return self:cook() end
    if inside(z.next, pos) then return self:turn(1) end
    if inside(z.prev, pos) then return self:turn(-1) end
    for _i, t in ipairs(z.tabs or {}) do
        if inside(t, pos) then return self:toCategory(t.div) end
    end
    for _i, i in ipairs(z.ings or {}) do
        if inside(i, pos) then return self:tick(i.ing) end
    end
    return true
end

function Page:onGzSwipe(_arg, ges)
    if ges.direction == "west" then return self:turn(1) end
    if ges.direction == "east" then return self:turn(-1) end
    return true
end

---------------------------------------------------------------- painting

local function fill(...) return Box().fillWith(...) end

--- A pill-shaped key on the top bar. Returns its place.
function Page:pill(bb, label, x, y, h, right, bold)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = label, face = Font:getFace("cfont", 15), bold = bold }
    local sz = t:getSize()
    local w = sz.w + S(28)
    if right then x = x - w end
    local r = math.floor(h / 2)
    bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_WHITE, r)
    bb:paintBorder(x, y, w, h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK, r)
    t:paintTo(bb, x + S(14), y + math.floor((h - sz.h) / 2))
    t:free()
    return { x = x, y = y, w = w, h = h }
end

--- A turned-down corner at the page's foot. Returns its place.
function Page:corner(bb, label, x, y, w, h, left)
    local PAL = Binder().PAL
    for k = 0, h - 1 do
        local from = math.floor(w * (h - k) / h)
        if left then fill(bb, self.colour, PAL.corner, x, y + k, w - from, 1)
        else fill(bb, self.colour, PAL.corner, x + from, y + k, w - from, 1) end
    end
    bb:paintBorder(x, y, w, h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    Shop().draw.text(bb, label, Font:getFace("cfont", 14), x + math.floor(w / 2), y + math.floor(h / 2),
        { center = true, middle = true, bold = true, max_width = w - S(8) })
    return { x = x, y = y, w = w, h = h }
end

function Page:paintTo(bb, x, y)
    local D = Shop().draw
    local PAL = Binder().PAL
    local L, r = self.L, self.recipe
    local bw = math.max(2, S(2))
    local W = self.dimen.w
    self.zones = { ings = {}, tabs = {} }
    -- the top bar
    bb:paintRect(x, y, W, L.bar.h, Blitbuffer.COLOR_WHITE)
    bb:paintRect(x, y + L.bar.h - bw, W, bw, Blitbuffer.COLOR_BLACK)
    local bar_mid = y + math.floor(L.bar.h / 2)
    local back = D.text(bb, "‹ " .. _("Contents"), Font:getFace("cfont", 16), x + S(16), bar_mid, { middle = true, bold = true })
    self.zones.close = { x = x, y = y, w = back.w + S(32), h = L.bar.h }
    self.zones.cook = self:pill(bb, _("Cook along"), x + W - S(12), y + S(8), L.bar.h - S(16), true, true)
    if self.keys and self.focus == "cook" then D.focusRing(bb, self.zones.cook) end
    local cat = r.cats and r.cats[1]
    local mid_text = #self.pages > 1 and T(_("Page %1 of %2"), self.page, #self.pages) or ""
    if cat then mid_text = mid_text ~= "" and (cat .. " · " .. mid_text) or cat end
    local left_end, right_start = self.zones.close.x + self.zones.close.w, self.zones.cook.x - S(8)
    if mid_text ~= "" and right_start - left_end > S(60) then
        D.text(bb, mid_text, Font:getFace("cfont", 14), left_end + math.floor((right_start - left_end) / 2), bar_mid,
            { center = true, middle = true, max_width = right_start - left_end })
    end
    -- the counter
    fill(bb, self.colour, PAL.counter, x, y + L.bar.h, W, self.dimen.h - L.bar.h)
    -- the dividers: the recipe's category chosen, if the tab knows it
    local tab = package.loaded["gzreader_recipes"] and package.loaded["gzreader_recipes"].instance
    local chosen
    for _i, c in ipairs(tab and tab.cats or {}) do if cat and c.name == cat then chosen = c end end
    if not chosen and cat then chosen = { id = "gz-cat", name = cat } end
    local divs = Box().dividers(tab and tab.cats or (chosen and { chosen }) or {}, chosen, L.tabs)
    for d, div in ipairs(divs) do
        local on = divs.chosen == d and chosen ~= nil
        local tw = on and L.tab.out or L.tab.w
        local tx, ty = x + L.tab.x, y + L.tab.y + (d - 1) * (L.tab.h + L.tab.gap)
        local paint = on and { 1, { 20, 20, 20 } } or PAL.tabs[(d - 1) % #PAL.tabs + 1]
        local rr = S(9)
        fill(bb, self.colour, paint, tx - rr, ty, tw + rr, L.tab.h, rr)
        bb:paintBorder(tx - rr, ty, tw + rr, L.tab.h, bw, Blitbuffer.COLOR_BLACK, rr)
        local label = div.all and _("All") or div.more and _("More…") or div.name
        Binder().textDown(bb, self.colour, label, Font:getFace("cfont", 12), paint, on and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
            tx + math.floor(tw / 2), ty + math.floor(L.tab.h / 2), L.tab.h - S(10), on)
        table.insert(self.zones.tabs, { x = tx, y = ty, w = tw, h = L.tab.h, div = div })
    end
    -- the cover and the page
    local c, P = L.cover, L.page
    fill(bb, self.colour, PAL.cover, x + c.x, y + c.y, c.w, c.h, S(8))
    bb:paintBorder(x + c.x, y + c.y, c.w, c.h, bw, Blitbuffer.COLOR_BLACK, S(8))
    fill(bb, self.colour, PAL.paper, x + P.x, y + P.y, P.w, P.h)
    bb:paintBorder(x + P.x, y + P.y, P.w, P.h, bw, Blitbuffer.COLOR_BLACK)
    fill(bb, self.colour, PAL.margin, x + L.margin_x, y + P.y + bw, math.max(2, S(2)), P.h - 2 * bw)
    for _i, hy in ipairs(L.holes) do
        local hr = S(8)
        fill(bb, self.colour, PAL.hole, x + L.hole_x - hr, y + hy - hr, 2 * hr, 2 * hr, hr)
        bb:paintBorder(x + L.hole_x - hr, y + hy - hr, 2 * hr, 2 * hr, bw, Blitbuffer.COLOR_BLACK, hr)
        local rx, rw, rh = x + c.x + S(10), L.hole_x - c.x - S(4), S(14)
        fill(bb, self.colour, PAL.metal, rx, y + hy - math.floor(rh / 2), rw, rh, math.floor(rh / 2))
        bb:paintBorder(rx, y + hy - math.floor(rh / 2), rw, rh, bw, Blitbuffer.COLOR_BLACK, math.floor(rh / 2))
    end
    local first = self.page == 1
    local top = first and L.first or L.next
    if first then
        D.text(bb, r.name or "", D.hand(40), x + L.text.x, y + L.title.y + math.floor(L.title.h / 2), { middle = true, max_width = L.title.w })
        -- the stamps
        local sface = Font:getFace("cfont", 13)
        local sy = y + L.stamps.y
        for _row, idxs in ipairs(self.stamp_rows) do
            local sx = x + L.text.x
            for _k, i in ipairs(idxs) do
                local label = self.stamps[i]:upper()
                local tw = measure(sface, label) + S(24)
                local sh = S(30)
                -- a rubber stamp: a double frame in the stamp's ink
                local one = math.max(1, S(1))
                for _e, e in ipairs({ { 0, bw }, { S(4), one } }) do
                    local o, t = e[1], e[2]
                    fill(bb, self.colour, Recipe.STAMP, sx + o, sy + o, tw - 2 * o, t)
                    fill(bb, self.colour, Recipe.STAMP, sx + o, sy + sh - o - t, tw - 2 * o, t)
                    fill(bb, self.colour, Recipe.STAMP, sx + o, sy + o, t, sh - 2 * o)
                    fill(bb, self.colour, Recipe.STAMP, sx + tw - o - t, sy + o, t, sh - 2 * o)
                end
                D.text(bb, label, sface, sx + math.floor(tw / 2), sy + math.floor(sh / 2), { center = true, middle = true, bold = true })
                sx = sx + tw + S(10)
            end
            sy = sy + S(38)
        end
        -- the sticky note
        if self.on_sticky and L.sticky then
            local st = L.sticky
            local sx, sy2 = x + st.x, y + st.y
            fill(bb, self.colour, { 0.35, { 0, 0, 0 } }, sx + S(3), sy2 + S(4), st.w, st.h)
            fill(bb, self.colour, Recipe.STICKY, sx, sy2, st.w, st.h)
            bb:paintBorder(sx, sy2, st.w, st.h, 1, Blitbuffer.COLOR_BLACK)
            fill(bb, self.colour, Recipe.TAPE, sx + math.floor(st.w / 2) - S(30), sy2 - S(8), S(60), S(18))
            bb:paintBorder(sx + math.floor(st.w / 2) - S(30), sy2 - S(8), S(60), S(18), 1, D.gray(0.5))
            local lines = wrapper(D.hand(19), st.w - S(20))(r.notes[1].text)
            local ly = sy2 + S(18)
            if r.notes[1].title then
                D.text(bb, r.notes[1].title, Font:getFace("cfont", 12), sx + S(10), ly, { bold = true, max_width = st.w - S(20) })
                ly = ly + S(18)
            end
            for _i, line in ipairs(lines) do
                if ly + S(20) > sy2 + st.h then break end
                D.text(bb, line, D.hand(19), sx + S(10), ly, { max_width = st.w - S(20) })
                ly = ly + S(21)
            end
        end
    else
        D.text(bb, r.name or "", D.hand(26), x + L.text.x, y + P.y + S(14) + S(18), { middle = true, max_width = L.text.w })
    end
    -- the ruled lines, and what's written on them
    local rows_y = y + top.y
    for k = 1, top.rows do
        fill(bb, self.colour, PAL.rule, x + P.x + bw, rows_y + k * L.row_h - math.max(1, S(1)), P.w - 2 * bw, math.max(1, S(1)))
    end
    local page = self.pages[self.page]
    local f = face()
    local tx = x + L.text.x
    local col_w = math.floor((L.text.w - S(16)) / 2)
    local function box(bx, mid, n)
        local side = S(18)
        local done = self.done[n]
        bb:paintBorder(bx, mid - math.floor(side / 2), side, side, bw, Blitbuffer.COLOR_BLACK)
        if done then
            -- a tick, in two strokes
            for k = 0, S(5) do bb:paintRect(bx + S(3) + k, mid - S(1) + k, bw, bw, Blitbuffer.COLOR_BLACK) end
            for k = 0, S(10) do bb:paintRect(bx + S(8) + k, mid + S(4) - k, bw, bw, Blitbuffer.COLOR_BLACK) end
        end
        if self.keys and self.focus == n then D.focusRing(bb, { x = bx - S(2), y = mid - math.floor(L.row_h / 2) + S(3), w = col_w, h = L.row_h - S(6) }) end
        return done
    end
    local function ingText(text, ax, mid, max, done)
        local sz = D.text(bb, text, f, ax, mid, { middle = true, max_width = max, color = done and D.gray(0.6) or nil })
        if done then bb:paintRect(ax, mid, sz.w, math.max(1, S(1)), D.gray(0.7)) end
    end
    for i = page.first, page.last do
        local row = self.rows[i]
        local ry = rows_y + (i - page.first) * L.row_h
        local mid = ry + math.floor(L.row_h / 2)
        if row.kind == "head" then
            D.text(bb, row.text, D.hand(26), tx, mid, { middle = true })
        elseif row.kind == "section" then
            D.text(bb, row.text, f, tx, mid, { middle = true, bold = true, max_width = L.text.w })
        elseif row.kind == "ing2" then
            for k, n in ipairs(row.ings) do
                local cx = tx + (k - 1) * (col_w + S(16))
                local done = box(cx, mid, n)
                ingText(row.texts[k], cx + S(MARK_W), mid, col_w - S(MARK_W), done)
                table.insert(self.zones.ings, { x = cx - S(4), y = ry, w = col_w + S(8), h = L.row_h, ing = n })
            end
        elseif row.kind == "ing" then
            local done = self.done[row.ing]
            if row.first then done = box(tx, mid, row.ing) end
            ingText(row.text, tx + S(MARK_W), mid, L.text.w - S(MARK_W), done)
            table.insert(self.zones.ings, { x = tx - S(4), y = ry, w = L.text.w, h = L.row_h, ing = row.ing })
        elseif row.kind == "step" then
            if row.first then
                local rad = S(12)
                bb:paintCircle(tx + rad, mid, rad, Blitbuffer.COLOR_BLACK, bw)
                D.text(bb, tostring(row.n), D.hand(20), tx + rad, mid, { center = true, middle = true })
            end
            D.text(bb, row.text, f, tx + S(MARK_W), mid, { middle = true, max_width = L.text.w - S(MARK_W) })
        elseif row.kind ~= "blank" then
            D.text(bb, row.text, f, tx, mid, { middle = true, max_width = L.text.w })
        end
    end
    -- the page's corners
    local fy = y + L.foot.y
    local cw = S(96)
    if self.page > 1 then self.zones.prev = self:corner(bb, "‹ " .. _("Back"), x + L.text.x, fy, cw, L.foot.h, true) end
    if self.page < #self.pages then self.zones.next = self:corner(bb, _("Next") .. " ›", x + P.x + P.w - S(16) - cw, fy, cw, L.foot.h) end
end

Recipe.Page = Page

--- Whether a recipe opens as a binder page: the Bookshelf view with the
--- binder look, on a screen the page fits.
function Recipe.applies()
    return Shop().bookshelf() and Binder().look() == "binder" and Recipe.layout(Screen:getWidth(), Screen:getHeight()).fits
end

--- Show `r` (Mealie.recipe) as a page of the binder. Returns the widget.
function Recipe.show(r)
    local page = Page:new{ recipe = r }
    UIManager:show(page, "full")
    return page
end

return Recipe
