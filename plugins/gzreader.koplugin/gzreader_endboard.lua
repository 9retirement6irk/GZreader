--[[
The end of a book drawn as the widget board, while Home is the board (Home's View → Widget board).
With Home in any other view the end of a book is ZenOS's page, as before.

ZenOS's end-of-book page (modules/reader/end_book.lua) asks this module first when it is drawn
(`EB.active()`); it stays that page (its keys, Back, the quick panel, closing, marking the book
read and everything its actions do), only what's under its status bar is this board:

- "The end" and the day, where the board has its greeting;
- the book you finished on the black card (its cover, how far, your stars; a tap shows the cover);
- small tiles beside it: the book's own numbers (days, time, a day, as Settings → Reader → End of
  book chooses them) and the year's goal from the book server;
- a highlight of the book on the grey card (the next one at "›", the page itself at a tap), and
  Also reading (the books you're reading);
- What's next: more by the author, the next in the series, other series, covers to open;
- the page's keys (Library, Series, To Be Read, Home…) as a row of small tiles at the foot.

Each part follows the end-of-book page's own settings: a row switched off there isn't here, and the
rest close up. A hold on a card opens its row's settings, as on the page.

Colour screens get the board's colours (each card's own, as on the board); grey ones black and greys.

- EB.tiles / EB.sources / EB.layout: what's on it and where (pure: run_tests.lua).
- EB.rebuild(page, o): ZenOS's page asks it to draw itself as the board.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local EB = {
    NEXT = 8,     -- covers on What's next (as many as fit)
    READING = 3,  -- books on Also reading (as many as fit)
    -- the small tiles, in their order: the book's numbers, then the year's goal
    SMALL = { "book_days", "book_duration", "book_daily_minutes", "book_page_minutes", "goal" },
    BESIDE = 4,   -- small tiles beside the book (any more: none; there are at most four)
    -- each card's colour on a colour screen (the board's, by the picture it shares with the board)
    TINTS = { library = "#2A66B0", series = "#7B4FB3", to_be_read = "#B07A12", home = "#12808A", archive = "#5B6770",
        next_file = "#2A66B0", restart = "#2E8B57", delete = "#C62828", star = "#E0A100", next = "#12808A" },
}

local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
local function grey(v) return Blitbuffer.gray(v) end

local function HB() return require("gzreader_homeboard") end

--- Whether the end of a book is the board: Home is the widget board.
function EB.active()
    local ok, on = pcall(function() return HB().enabled() end)
    return ok and on == true
end

--- A colour to paint `id` in on a colour screen, or nil (a grey screen).
function EB.tint(id)
    local hex = EB.TINTS[id]
    if not hex then return HB().tint(id) end
    local ok, c = pcall(function() return require("gzreader_colour").of(hex) end)
    return ok and c or nil
end

---------------------------------------------------------------- what's on it (pure)

EB.STATS = {
    book_days = { icon = "calendar", label = _("Read in"), under = function(v) return tonumber(v) == 1 and _("day") or _("days") end },
    book_duration = { icon = "week", label = _("Time") },
    book_daily_minutes = { icon = "streak", label = _("A day") },
    book_page_minutes = { icon = "week", label = _("A page") },
}

--- The small tiles: `stats` the book's numbers (end_book_data.lua's M.stats), `order` the ones the
--- end-of-book settings chose (its middle_stats_triplet), `goal` { done, of, year } or nil.
--- → { { id, label, figure, under, icon, share } }, none without a figure.
function EB.tiles(stats, order, goal)
    local out = {}
    stats = type(stats) == "table" and stats or {}
    for _i, id in ipairs(type(order) == "table" and order or {}) do
        local def = EB.STATS[id]
        local v = stats[id]
        if def and v ~= nil and tostring(v) ~= "" and #out < EB.BESIDE then
            out[#out + 1] = { id = id, label = def.label, figure = tostring(v), under = def.under and def.under(v) or nil, icon = def.icon }
        end
    end
    if type(goal) == "table" and tonumber(goal.of) and tonumber(goal.of) > 0 and #out < EB.BESIDE then
        local done, of = tonumber(goal.done) or 0, tonumber(goal.of)
        out[#out + 1] = { id = "goal", label = goal.year and T(_("%1 goal"), goal.year) or _("Goal"), figure = tostring(done),
            under = T(_("of %1"), of), icon = "goal", share = math.min(1, done / of) }
    end
    return out
end

--- What's next's choices: from the book's recommendations (end_book_data.lua's M.recommendations),
--- as the end-of-book settings show them (`show` = its strip's show_buttons). The books read on are
--- Also reading's, not here. → { { id, label, paths } }, none empty.
function EB.sources(recs, show, authors)
    recs, show = type(recs) == "table" and recs or {}, type(show) == "table" and show or {}
    local out = {}
    local name = tostring(authors or ""):match("^%s*([^\n]-)%s*\n") or tostring(authors or ""):match("^%s*(.-)%s*$")
    local function add(id, label, paths)
        if show[id] ~= false and type(paths) == "table" and #paths > 0 then out[#out + 1] = { id = id, label = label, paths = paths } end
    end
    add("next_series", _("Next in series"), recs.next_series)
    add("author", name ~= "" and T(_("More by %1"), name) or _("Same author"), recs.author)
    local others = {}
    for _i, s in ipairs(type(recs.other_series) == "table" and recs.other_series or {}) do
        if type(s) == "table" and type(s.files) == "table" and s.files[1] then others[#others + 1] = s.files[1] end
    end
    -- (other series: off unless chosen, as on the page)
    if show.other_series == true then add("other_series", _("Other series"), others) end
    -- (what the book server recommends: gzreader_endnext.lua)
    add("similar", _("Similar"), recs.similar)
    return out
end

--- Where each part goes on a page w x h (`s`: one scaled pixel; 1 in tests), from the parts there
--- (`ids`: "book", the small tiles' ids, "quote", "reading", "next", "nav"; any order).
--- → { [id] = { x, y, w, h, row, col }, greet = the heading's place }. A part that isn't there
--- leaves no hole.
function EB.layout(ids, w, h, s)
    s = s or 1
    local has = {}
    for _i, id in ipairs(ids or {}) do has[id] = true end
    local out = {}
    local m, gap = math.floor(12 * s), math.floor(10 * s)
    local greet = math.floor(52 * s)
    out.greet = { x = m, y = math.floor(m / 2), w = w - 2 * m, h = greet }
    if next(has) == nil then return out end
    local small = {}
    for _i, id in ipairs(EB.SMALL) do if has[id] and #small < EB.BESIDE then small[#small + 1] = id end end
    local mid = {}
    for _i, id in ipairs({ "quote", "reading" }) do if has[id] then mid[#mid + 1] = id end end
    local tiles_alone = not has.book and #small > 0
    -- the bands, top to foot, each by its weight, none taller than its share of the page
    local bands = {}
    if has.book then bands[#bands + 1] = { id = "top", weight = 1.6, cap = 0.36 } end
    if tiles_alone then bands[#bands + 1] = { id = "tiles", weight = 0.6, cap = 0.16 } end
    if #mid > 0 then bands[#bands + 1] = { id = "mid", weight = 1, cap = 0.26 } end
    if has.next then bands[#bands + 1] = { id = "next", weight = 1.1, cap = 0.28 } end
    if has.nav then bands[#bands + 1] = { id = "nav", weight = 0.42, cap = 0.085 } end
    local total = 0
    for _i, b in ipairs(bands) do total = total + b.weight end
    local room = h - out.greet.y - greet - m - #bands * gap
    local y = out.greet.y + greet + gap
    local half = math.floor((w - 2 * m - gap) / 2)
    local full = w - 2 * m
    local row = 0
    local function across(list, bh)
        row = row + 1
        local n = #list
        local cw = math.floor((full - (n - 1) * gap) / n)
        for i, id in ipairs(list) do
            local x = m + (i - 1) * (cw + gap)
            out[id] = { x = x, y = y, w = i == n and (w - m - x) or cw, h = bh, row = row, col = i }
        end
    end
    -- (each its share; what the caps leave over goes to the cards with most to show, up to a bigger cap,
    -- so a page with a few parts isn't empty at its foot)
    local used = 0
    for _i, b in ipairs(bands) do
        b.h = math.max(1, math.min(math.floor(h * b.cap), math.floor(room * b.weight / total)))
        used = used + b.h
    end
    local MORE = { mid = 0.34, next = 0.34, top = 0.42, tiles = 0.2 }
    for _i, want in ipairs({ "mid", "next", "top", "tiles" }) do
        for _j, b in ipairs(bands) do
            if b.id == want and room - used > 0 then
                local add = math.max(0, math.min(room - used, math.floor(h * MORE[want]) - b.h))
                b.h, used = b.h + add, used + add
            end
        end
    end
    for _i, b in ipairs(bands) do
        local bh = b.h
        if b.id == "top" then
            row = row + 1
            local beside = #small
            out.book = { x = m, y = y, w = beside > 0 and half or full, h = bh, row = row, col = 1 }
            if beside > 0 then
                local tx, tw = m + half + gap, w - m - (m + half + gap)
                local cols = beside > 2 and 2 or 1
                local rows = beside > 1 and 2 or 1
                local cw, ch = math.floor((tw - (cols - 1) * gap) / cols), math.floor((bh - (rows - 1) * gap) / rows)
                for i = 1, beside do
                    local r, c = cols == 1 and i or math.ceil(i / 2), cols == 1 and 1 or (i - 1) % 2 + 1
                    local alone = beside == 3 and i == 3 -- (three: the third across both columns)
                    local x = tx + (c - 1) * (cw + gap)
                    out[small[i]] = { x = x, y = y + (r - 1) * (ch + gap), w = (alone and tw) or (c == cols and (tx + tw - x)) or cw,
                        h = r == rows and (bh - (r - 1) * (ch + gap)) or ch, row = row + r - 1, col = c + 1 }
                end
                row = row + rows - 1
            end
        elseif b.id == "tiles" then
            across(small, bh)
        elseif b.id == "mid" then
            across(mid, bh)
        elseif b.id == "next" then
            across({ "next" }, bh)
        elseif b.id == "nav" then
            across({ "nav" }, bh)
        end
        y = y + bh + gap
    end
    return out
end

--- How many covers fit What's next's row, each `cw` x `ch` (pure): n, cw.
function EB.coverFit(inner_w, ch, count, s)
    s = s or 1
    local gap = math.floor(10 * s)
    local cw = math.max(math.floor(40 * s), math.floor(ch * 0.66))
    local n = math.max(0, math.min(count or 0, EB.NEXT, math.floor((inner_w + gap) / (cw + gap))))
    return n, cw, gap
end

---------------------------------------------------------------- the drawing

local Widget = require("ui/widget/widget")
local Page = Widget:extend{ w = 0, h = 0, things = nil, places = nil }

function Page:getSize() return Geom:new{ w = self.w, h = self.h } end

--- A picture made small for its place; kept (and freed) by the page.
function Page:scaled(key, src, max_w, max_h)
    self.pics = self.pics or {}
    local k = key .. ":" .. max_w .. "x" .. max_h
    if self.pics[k] ~= nil then return self.pics[k] or nil end
    local ok, small = pcall(function()
        local cw, ch = src:getWidth(), src:getHeight()
        local f = math.min(max_w / cw, max_h / ch)
        return require("ui/renderimage"):scaleBlitBuffer(src, math.max(1, math.floor(cw * f)), math.max(1, math.floor(ch * f)))
    end)
    self.pics[k] = ok and small or false
    return ok and small or nil
end

function Page:free()
    for _k, bb in pairs(self.pics or {}) do if bb then pcall(bb.free, bb) end end
    self.pics = nil
    for _i, bb in ipairs(self.owned or {}) do pcall(bb.free, bb) end
    self.owned = nil
end
Page.onCloseWidget = Page.free

--- "The end", and the day under it.
function Page:paintGreeting(bb, x, y, w, h)
    local D = HB().draw
    local gh = D.words(bb, self.heading, D.face(21), x, y, w, { bold = true })
    if h - gh > S(12) then D.words(bb, self.subheading, D.face(13), x, y + gh - S(2), w, { color = D.SOFT }) end
end

local STAR_FULL, STAR_EMPTY
local function star_files()
    if STAR_FULL == nil then
        local ok = pcall(function()
            local dir = require("common/plugin_root") .. "/icons/"
            local utils = require("common/utils")
            STAR_FULL, STAR_EMPTY = utils.resolveIcon(dir, "star.full"), utils.resolveIcon(dir, "star.empty")
        end)
        if not ok then STAR_FULL, STAR_EMPTY = false, false end
    end
    return STAR_FULL or nil, STAR_EMPTY or nil
end

--- The book: the black card. Its cover, "Finished", its name and who wrote it, your stars, how far; a round ✓.
function Page:paintBook(bb, x, y, w, h, t)
    local D = HB().draw
    D.card(bb, x, y, w, h, BLACK)
    local p = S(13)
    local tx, tw = x + p, w - 2 * p
    local cover = t.cover and self:scaled("book", t.cover, math.floor(w * 0.36), h - 2 * p)
    if cover then
        bb:blitFrom(cover, x + p, y + math.floor((h - cover:getHeight()) / 2), 0, 0, cover:getWidth(), cover:getHeight())
        tx = x + p + cover:getWidth() + S(11)
        tw = x + w - p - tx
    end
    -- the round key: a tick (the book read)
    local r = math.max(S(14), math.min(S(24), math.floor(h * 0.15), math.floor(tw * 0.14)))
    local kx, ky = x + w - p - r, y + math.floor(h / 2) - S(4)
    bb:paintCircle(kx, ky, r, WHITE)
    local g = math.max(3, math.floor(r * 0.45))
    local lw = math.max(2, math.floor(r / 5))
    local function stroke(x1, y1, x2, y2) -- (a thick line, a square at a time)
        local n = math.max(1, math.abs(x2 - x1), math.abs(y2 - y1))
        for i = 0, n do
            bb:paintRect(math.floor(x1 + (x2 - x1) * i / n - lw / 2), math.floor(y1 + (y2 - y1) * i / n - lw / 2), lw, lw, BLACK)
        end
    end
    stroke(kx - g, ky, kx - math.floor(g / 3), ky + math.floor(g * 0.65))
    stroke(kx - math.floor(g / 3), ky + math.floor(g * 0.65), kx + g, ky - math.floor(g * 0.6))
    local ttw = kx - r - S(10) - tx
    local ty = y + p - S(2)
    ty = ty + D.words(bb, t.state, D.face(12), tx, ty, ttw, { bold = true, color = grey(0.3) }) + S(2)
    local below = S(30) + (t.stars and S(30) or 0)
    local th = D.para(bb, t.title, D.face(16), tx, ty, ttw, math.min(y + h - p - below - ty, S(70)), { bold = true, color = WHITE, bg = BLACK })
    ty = ty + th
    if t.by and y + h - p - below - ty >= S(18) then D.words(bb, t.by, D.face(13), tx, ty, ttw, { color = grey(0.3) }) end
    -- your stars (a tap on one: that many)
    if t.stars then
        local full, empty = star_files()
        local side = S(22)
        local sy = y + h - p - S(30) - side - S(4)
        local gold = EB.tint("star")
        for i = 1, 5 do
            local sx = tx + (i - 1) * (side + S(6))
            if sx + side > x + w - p then break end
            local on = i <= (t.stars.rating or 0)
            local file = on and full or empty
            if not (file and D.icon(bb, file, sx, sy, side, not (on and gold), nil, on and gold or nil)) then
                bb:paintCircle(sx + math.floor(side / 2), sy + math.floor(side / 2), math.floor(side / 3), on and WHITE or grey(0.5))
            end
            if t.stars.set then
                local n = i
                D.hit(t, sx - S(3), sy - S(6), side + S(6), side + S(12), function() t.stars.set(n) end)
            end
        end
    end
    -- how far: a track along the foot, the percentage at its end
    local _h, pw = D.words(bb, t.percent or "", D.face(12), tx, y + h - p - S(17), tw, { bold = true, color = WHITE, right = true }) -- luacheck: ignore
    D.bar(bb, tx, y + h - p - S(10), tw - (pw or 0) - S(8), D.share_of(t.percent), WHITE, grey(0.7))
end

--- A small tile: the book's days, time, a day; the year's goal with its track.
function Page:paintTile(bb, x, y, w, h, t)
    local D = HB().draw
    D.tile(bb, x, y, w, h, t.label, t.figure, t.under, t.share and function(bx, by, bw, bh)
        D.bar(bb, bx, by + bh - S(6), bw, t.share, nil, nil, HB().tint("goal"))
    end or nil, t.icon)
end

--- A highlight: the grey card, in the book's own letters; "›" the next one.
function Page:paintQuote(bb, x, y, w, h, t)
    local D = HB().draw
    D.card(bb, x, y, w, h, D.FAINT)
    local p = D.pad()
    local more = t.count and t.count > 1 and (T(_("%1 kept"), t.count) .. "  \u{203A}") or nil
    local ty = y + D.heading(bb, x, y, w, t.label, more, nil, "quote")
    if more and t.next then D.hit(t, x + math.floor(w / 2), y, w - math.floor(w / 2), ty - y, t.next) end
    -- (where it is in the book, at the foot)
    local foot = t.where and t.where ~= "" and S(22) or 0
    if foot > 0 then D.words(bb, t.where, D.face(12), x + p, y + h - p - S(17), w - 2 * p, { color = D.SOFT }) end
    D.para(bb, t.text, D.face(15, true), x + p, ty + S(2), w - 2 * p, y + h - p - foot - ty - S(2), { bold = true, bg = D.FAINT })
end

--- Also reading: the books you're reading, each with how far.
function Page:paintReading(bb, x, y, w, h, t)
    local D = HB().draw
    D.card(bb, x, y, w, h)
    local p = D.pad()
    local ty = y + D.heading(bb, x, y, w, t.label, t.all and (_("All") .. " \u{203A}") or nil, nil, "books")
    local row_h = S(36)
    local n = math.min(#t.books, math.max(1, math.floor((y + h - S(6) - ty) / row_h)))
    for i = 1, n do
        local b = t.books[i]
        local ry = ty + (i - 1) * row_h
        D.words(bb, b.title, D.face(13), x + p, ry, w - 2 * p, { bold = true })
        local pct_w = 0
        if b.percent then
            local _h, used = D.words(bb, b.percent, D.face(11), x + p, ry + S(18), w - 2 * p, { right = true, color = D.SOFT }) -- luacheck: ignore
            pct_w = (used or 0) + S(8)
        end
        D.bar(bb, x + p, ry + S(23), w - 2 * p - pct_w, D.share_of(b.percent), nil, nil, HB().tint("books"))
        D.hit(t, x, ry, w, row_h, b.open)
    end
end

--- What's next: its choices as keys at the top right (the one shown dark), then the books' covers.
function Page:paintNext(bb, x, y, w, h, t)
    local D = HB().draw
    D.card(bb, x, y, w, h)
    local p = D.pad()
    -- the choices, from the right
    local cx = x + w - p
    local key_h = S(26)
    local tint = EB.tint("next")
    for i = #t.sources, 1, -1 do
        local src = t.sources[i]
        local on = src.id == t.active
        local TextWidget = require("ui/widget/textwidget")
        local tw = TextWidget:new{ text = src.label, face = D.face(12), bold = true, max_width = math.floor(w * 0.4) }
        local kw = tw:getSize().w + S(20)
        tw:free()
        if cx - kw < x + p + S(150) then break end
        cx = cx - kw
        if on then
            D.box(bb, cx, y + p - S(4), kw, key_h, BLACK, math.floor(key_h / 2), tint)
        else
            bb:paintRoundedRect(cx, y + p - S(4), kw, key_h, WHITE, math.floor(key_h / 2))
            bb:paintBorder(cx, y + p - S(4), kw, key_h, D.line_w(), D.EDGE, math.floor(key_h / 2))
        end
        D.words(bb, src.label, D.face(12), cx, y + p - S(4) + math.floor((key_h - S(17)) / 2), kw, { bold = true, centre = true, color = on and WHITE or BLACK })
        D.hit(t, cx, y, kw, p + key_h, src.pick)
        cx = cx - S(6)
    end
    local ty = y + D.heading(bb, x, y, w, t.label, nil, nil, "discover") + S(4)
    t.label_rect = { x = x, y = y, w = math.max(S(60), cx - x), h = ty - y }
    if t.cycle and #t.sources > 1 then D.hit(t, x, y, math.max(S(60), cx - x), ty - y, t.cycle) end
    -- the covers, their names under them
    local name_h = S(20)
    local ch = y + h - p - ty - name_h
    t.slots = {}
    if ch < S(40) then return end
    local n, cw, gap = EB.coverFit(w - 2 * p, ch, #t.books, S(1))
    for i = 1, n do
        local b = t.books[i]
        local bx = x + p + (i - 1) * (cw + gap)
        local img = b.cover and self:scaled("next:" .. tostring(b.path), b.cover, cw, ch)
        if img then
            local iw, ih = img:getWidth(), img:getHeight()
            local ix, iy = bx + math.floor((cw - iw) / 2), ty + (ch - ih)
            bb:blitFrom(img, ix, iy, 0, 0, iw, ih)
            bb:paintBorder(ix, iy, iw, ih, math.max(1, S(1)), D.EDGE)
        else
            -- (no cover: its name on a plain book)
            local fill = i % 2 == 0 and WHITE or D.FAINT
            bb:paintRect(bx, ty, cw, ch, fill)
            bb:paintBorder(bx, ty, cw, ch, math.max(1, S(1)), D.EDGE)
            bb:paintRect(bx + S(4), ty, math.max(1, S(1)), ch, D.EDGE)
            D.para(bb, b.title, D.face(12, true), bx + S(9), ty + S(5), cw - S(13), ch - S(10), { bold = true, bg = fill })
        end
        D.words(bb, b.title, D.face(11), bx, ty + ch + S(3), cw, { centre = true })
        t.slots[i] = { x = bx, y = ty, w = cw, h = ch + name_h }
        D.hit(t, bx - math.floor(gap / 2), ty, cw + gap, ch + name_h, b.open)
    end
    if n == 0 then D.words(bb, _("No books to show."), D.face(13), x + p, ty, w - 2 * p, { color = D.SOFT }) end
end

--- The page's keys: small tiles in a row, each its picture, its name, "›".
function Page:paintNav(bb, x, y, w, h, t)
    local D = HB().draw
    local n = #t.actions
    if n == 0 then return end
    local gap = S(10)
    local cw = math.floor((w - (n - 1) * gap) / n)
    t.slots = {}
    for i, a in ipairs(t.actions) do
        local ax = x + (i - 1) * (cw + gap)
        local aw = i == n and (x + w - ax) or cw
        D.card(bb, ax, y, aw, h)
        local p = D.pad()
        local side = math.min(S(22), h - 2 * S(6))
        local lead = 0
        if a.icon and aw > S(110) and D.icon(bb, a.icon, ax + p, y + math.floor((h - side) / 2), side, false, nil, a.enabled and EB.tint(a.id) or nil) then
            lead = side + S(8)
        end
        local colour = a.enabled and BLACK or grey(0.45)
        local _h, gw = D.words(bb, "\u{203A}", D.face(15), ax + p, y + math.floor((h - S(22)) / 2), aw - 2 * p, { bold = true, right = true, color = colour }) -- luacheck: ignore
        D.words(bb, a.label, D.face(13), ax + p + lead, y + math.floor((h - S(18)) / 2), aw - 2 * p - lead - (gw or 0) - S(4), { bold = true, color = colour })
        t.slots[i] = { x = ax, y = y, w = aw, h = h }
        if a.enabled then D.hit(t, ax, y, aw, h, a.run) end
    end
end

Page.PAINT = { book = "paintBook", quote = "paintQuote", reading = "paintReading", next = "paintNext", nav = "paintNav" }

function Page:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    bb:paintRect(x, y, self.w, self.h, WHITE)
    local g = self.places.greet
    if g then self:paintGreeting(bb, x + g.x, y + g.y, g.w, g.h) end
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl then
            t.hits = nil
            local ok, err = pcall(function()
                self[Page.PAINT[t.id] or "paintTile"](self, bb, x + pl.x, y + pl.y, pl.w, pl.h, t)
            end)
            if not ok and not self.warned then
                self.warned = true
                Log.warn("end of book board: drawing", t.id, tostring(err))
            end
        end
    end
    -- the 5-way's stops where they were drawn, and a heavy line round the one it's on
    for _i, it in ipairs(self.stops or {}) do
        local r = it.rect()
        if r then
            it.dimen.x, it.dimen.y, it.dimen.w, it.dimen.h = r.x, r.y, r.w, r.h
            if self.focus == it then
                local fw = math.max(3, S(3))
                bb:paintBorder(r.x - fw, r.y - fw, r.w + 2 * fw, r.h + 2 * fw, fw, BLACK, HB().draw.radius() + fw)
            end
        end
    end
end

--- A tap: what's under it (a card's own part first: a book, a star, a choice).
function Page:tap(pos)
    if not (pos and self.dimen and self.dimen:contains(pos)) then return false end
    for _i, t in ipairs(self.things) do
        local pl = self.places[t.id]
        if pl and pos.x >= self.dimen.x + pl.x and pos.x < self.dimen.x + pl.x + pl.w
                and pos.y >= self.dimen.y + pl.y and pos.y < self.dimen.y + pl.y + pl.h then
            for _j, hh in ipairs(t.hits or {}) do
                if pos.x >= hh.x and pos.x < hh.x + hh.w and pos.y >= hh.y and pos.y < hh.y + hh.h then
                    Log.info("end of book board: tapped", t.id)
                    pcall(hh.open)
                    return true
                end
            end
            if t.open then
                Log.info("end of book board: opened", t.id)
                pcall(t.open)
            end
            return true
        end
    end
    return false
end

---------------------------------------------------------------- the page's parts, from its data

local function freeable(bb) return bb and type(bb) ~= "boolean" and bb.free and bb or nil end

--- The book server's goal for the year, or nil (none set, not paired).
local function goal_of(plugin)
    local ok, goal = pcall(function()
        if not (plugin and plugin.api and plugin.api:isPaired()) then return nil end
        local all = require("gzreader_grimstats").all(plugin) or {}
        local d = all.detail or {}
        return type(d.goal) == "table" and tonumber(d.goal.books) and { done = d.goal.done, of = d.goal.books, year = d.goal.year } or nil
    end)
    return ok and goal or nil
end

local function gz_plugin()
    local ok, FM = pcall(require, "apps/filemanager/filemanager")
    return ok and FM.instance and FM.instance.gzreader or nil
end

--- The book's record (its name, cover…) as Home keeps it; its cover is ours to free.
local function book_of(page, path, owned)
    local ok, b = pcall(function() return page.data:getBook(path) end)
    if not (ok and type(b) == "table") then return { path = path, title = tostring(path):match("([^/]+)%.[^./]*$") or path } end
    local cover = freeable(b.cover_bb)
    local Next = require("gzreader_endnext")
    if not cover and Next.isServer(path) then
        -- (a book on the server: the Catalog's cover, with the arrow of a book not on the Kindle)
        local okc, bb = pcall(require("gzreader_serverrecent").cover, Next.plugin(), path)
        cover = okc and freeable(bb) or nil
    elseif not cover then
        -- (Home's record without its picture: the library's own, as its lists keep it)
        local okc, info = pcall(function() return require("bookinfomanager"):getBookInfo(path, true) end)
        cover = okc and type(info) == "table" and info.has_cover and freeable(info.cover_bb) or nil
    end
    if cover then owned[#owned + 1] = cover end
    return { path = path, title = tostring(b.title or (tostring(path):match("([^/]+)%.[^./]*$")) or path), by = b.authors,
        percent = HB().percent(b.percent_finished or b.percent), cover = cover }
end

--- ZenOS's end-of-book page `page` drawn as the board. `o`: { width, height, margin, gap, header_h, config }
--- (config: the page's settings, as it builds them).
function EB.rebuild(page, o)
    local UIManager = require("ui/uimanager")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local Data = require("modules/reader/end_book_data")
    local config = o.config
    local rows = config.rows or {}
    local enabled = rows.enabled or {}
    local data = page.data
    local owned = {}
    local things = {}
    local function add(t) things[#things + 1] = t end
    local plugin = gz_plugin()

    -- the book
    local book = {}
    pcall(function() book = data:getFeaturedBook() or {} end)
    if freeable(book.cover_bb) then owned[#owned + 1] = book.cover_bb end
    local finished = book.status == "complete"
    if enabled.featured ~= false then
        local stars
        if enabled.rating then
            local settings = page.ui and page.ui.doc_settings
                or data.file and pcall(require, "docsettings") and require("docsettings"):open(data.file) or nil
            local rating = settings and (settings:readSetting("summary") or {}).rating or 0
            local readonly = page.preview or not page.ui
            stars = { rating = tonumber(rating) or 0, set = not readonly and function(n)
                local summary = settings:readSetting("summary") or {}
                summary.rating = (summary.rating == n) and 0 or n -- (the same star again: none)
                settings:saveSetting("summary", summary)
                settings:flush()
                page:rebuild()
            end or nil }
        end
        add({ id = "book", title = book.title or "", by = book.authors and tostring(book.authors):gsub("\n", ", ") or nil,
            cover = freeable(book.cover_bb), stars = stars,
            state = finished and _("Finished") or _("The end"),
            percent = finished and "100%" or HB().percent(book.percent) or "100%",
            open = function() page:showCover() end })
    end

    -- the small tiles: the book's numbers, the year's goal
    if enabled.stats_triplet ~= false then
        for _i, tl in ipairs(EB.tiles(data.stats, config.middle_stats_triplet or { "book_days", "book_duration", "book_daily_minutes" },
                goal_of(plugin))) do
            if tl.id == "goal" then
                tl.open = plugin and function() require("gzreader_statspage").show(plugin) end or nil
            end
            add(tl)
        end
    end

    -- a highlight
    if enabled.quotes ~= false then
        local q = data:getCurrentQuote()
        if q and not q.is_empty then
            local count = 0
            pcall(function() count = page.ui and #Data.quotes(page.ui) or 0 end)
            add({ id = "quote", label = _("Highlight"), text = q.text, count = count,
                where = q.page_label and q.page_label ~= "" and T(_("Page %1"), q.page_label) or nil,
                next = function() data:nextQuote() end, open = function() data:openQuote(q) end })
        end
    end

    -- Also reading and What's next (the page's book strip)
    if enabled.strip ~= false then
        local recs = {}
        pcall(function() recs = data:getRecommendations() or {} end)
        local controls = config.modules and config.modules.strip and config.modules.strip.controls or {}
        local show = controls.show_buttons or {}
        if show.continue ~= false and type(recs.continue) == "table" and #recs.continue > 0 then
            local books = {}
            for i = 1, math.min(#recs.continue, EB.READING) do
                local b = book_of(page, recs.continue[i], owned)
                local path = b.path
                b.open = function() page:openBook(path) end
                books[#books + 1] = b
            end
            add({ id = "reading", label = _("Also reading"), books = books, all = true,
                open = function() page:leave({ target_tab = "books" }) end })
        end
        local sources = EB.sources(recs, show, data.authors or book.authors)
        if #sources > 0 then
            local active = sources[1].id
            for _i, src in ipairs(sources) do if src.id == page.gz_next_source then active = src.id end end
            page.gz_next_source = active
            local t = { id = "next", label = _("What's next"), sources = sources, active = active, books = {} }
            for i, src in ipairs(sources) do
                local id = src.id
                src.pick = function() page.gz_next_source = id; page:rebuild() end
                if id == active then
                    for j = 1, math.min(#src.paths, EB.NEXT) do
                        local b = book_of(page, src.paths[j], owned)
                        local path = b.path
                        b.open = function() page:openBook(path) end
                        t.books[#t.books + 1] = b
                    end
                    -- (the label, or the 5-way on it: the next choice)
                    local after = sources[i % #sources + 1].id
                    t.cycle = function() page.gz_next_source = after; page:rebuild() end
                end
            end
            add(t)
        end
    end

    -- the page's keys
    if enabled.featured ~= false then
        local actions = {}
        local utils = require("common/utils")
        local dir = require("common/plugin_root") .. "/icons/"
        local featured = config.modules and config.modules.featured or {}
        for _i, entry in ipairs(Data.featuredActions(featured)) do
            local name = featured.navigation_icons and featured.navigation_icons[entry.id] or entry.icon
            local ok_icon, file = pcall(function() return type(name) == "string" and name:sub(1, 1) == "/" and name or utils.resolveIcon(dir, name) end)
            actions[#actions + 1] = { id = entry.id, label = entry.label, icon = ok_icon and file or nil,
                enabled = page:isActionAvailable(entry) == true, run = function() page:onFeaturedAction(entry) end }
        end
        if #actions > 0 then add({ id = "nav", actions = actions }) end
    end

    -- where they go
    local top = o.margin + o.header_h + o.gap
    local w, h = o.width, math.max(1, o.height - top)
    local ids = {}
    for i, t in ipairs(things) do ids[i] = t.id end
    local board = Page:new{ w = w, h = h, things = things, places = EB.layout(ids, w, h, S(1)), owned = owned }
    board.heading = finished and _("The end") or _("End of the book")
    local now = os.time()
    local day = os.date("%A, ", now) .. tostring(tonumber(os.date("%d", now))) .. os.date(" %B", now)
    board.subheading = finished and T(_("Finished %1"), day) or day

    -- a hold on a card: its row's settings (as on the page)
    local ROW = { book = "featured", nav = "featured", quote = "quotes", reading = "strip", next = "strip" }
    page.widget_rows = {}
    for _i, t in ipairs(things) do
        local pl = board.places[t.id]
        if pl then
            page.widget_rows[#page.widget_rows + 1] = { id = ROW[t.id] or "stats_triplet",
                dimen = Geom:new{ x = pl.x, y = top + pl.y, w = pl.w, h = pl.h } }
        end
    end

    -- the 5-way: a stop for each card (each cover and key of its own), in rows as they lie
    board.stops = {}
    local rows_at = {}
    local function stop(order, rect)
        local it = { dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 }, rect = rect }
        function it.handleEvent(self_it, ev)
            if ev.handler == "onFocus" then board.focus = self_it; return true end
            if ev.handler == "onUnfocus" then if board.focus == self_it then board.focus = nil end; return true end
            return false
        end
        board.stops[#board.stops + 1] = it
        rows_at[order] = rows_at[order] or {}
        table.insert(rows_at[order], it)
    end
    for _i, t in ipairs(things) do
        local pl = board.places[t.id]
        if pl then
            local order = pl.row * 2
            if t.id == "next" or t.id == "nav" then
                if t.id == "next" and #t.sources > 1 then stop(order - 1, function() return t.label_rect end) end
                for k = 1, (t.id == "nav" and #t.actions or math.min(#t.books, EB.NEXT)) do
                    stop(order, function() return t.slots and t.slots[k] end)
                end
            else
                stop(order, function()
                    return board.dimen and { x = board.dimen.x + pl.x, y = board.dimen.y + pl.y, w = pl.w, h = pl.h } or nil
                end)
            end
        end
    end
    local orders = {}
    for k in pairs(rows_at) do orders[#orders + 1] = k end
    table.sort(orders)
    for _i, k in ipairs(orders) do page.layout[#page.layout + 1] = rows_at[k] end

    -- taps
    page.ges_events.TapEndBoard = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = top, w = w, h = h } } }
    function page.onTapEndBoard(_self, _arg, ges) return board:tap(ges and ges.pos) end

    page.gz_board = board
    page.body_widget = board
    page[1] = FrameContainer:new{
        width = o.width, height = o.height, padding = 0, bordersize = 0, background = WHITE,
        VerticalGroup:new{
            align = "left",
            VerticalSpan:new{ width = o.margin }, page.header_widget, VerticalSpan:new{ width = o.gap }, board,
        },
    }
    page.selected = { x = 1, y = 1 }
    Log.info("end of book board: built with", #things, "parts,", w, "x", h)
    UIManager:setDirty(page, "ui")
    return true
end

EB.Page = Page

return EB
