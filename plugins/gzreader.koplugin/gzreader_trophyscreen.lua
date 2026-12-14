--[[--
The game board's trophy cabinet and score card (the owner, 2026-11-30: "a
better ui for achievements and scorecards"; the mockup: the Design canvas
"Game board: trophies, scores and friends"). One screen, two sides:

- Trophies: how many are won (a bar), the one nearest to being won, a chip
  for each filter (All, Won, Nearly there, Still to do), then a shelf for
  each group (Puzzles, Word games, Board games, From your reading, When you
  play) of trophy tiles: a cup (dark, or gold on colour, when won; an
  outline when not), its name and what it asks, then the day it was won or
  how far you are (a bar).
- Score card: Week, Month or All time; four numbers (finished, days
  running, best run, fastest); the month's days played as squares; each
  game's count and best time; the latest finishes.

Everything is drawn in paintTo (as the board is). Touch: tap a chip, a tab
at the bottom, ‹ › or swipe sideways for the next page of trophies. Keys:
Left/Right the pages, Up/Down the chips, Press the other side, Back closes.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local function Board() return require("gzreader_gameboard") end

local Trophies = {
    FILTERS = { { id = "all", label = _("All") }, { id = "won", label = _("Won") }, { id = "near", label = _("Nearly there") }, { id = "todo", label = _("Still to do") } },
    SPANS = { { id = "week", label = _("Week") }, { id = "month", label = _("Month") }, { id = "all", label = _("All time") } },
    COLUMNS = 4,
}

local function face(file, size, fallback)
    local ok, f = pcall(Font.getFace, Font, file, size)
    if ok and f then return f end
    return Font:getFace(fallback or "smallinfofont", size)
end

--- A text size for this screen: `pt` (sized for a 6" Kindle), a third
--- bigger on a big screen (the Scribe), where held further away. Pure but
--- for the screen's size (`big` given: tests).
function Trophies.size(pt, big)
    if big == nil then
        local ok, b = pcall(function() return require("common/gz_view").bigScreen(require("device")) end)
        big = ok and b == true
    end
    return big and math.floor(pt * 4 / 3 + 0.5) or pt
end

--- "3 Nov": a day, short.
function Trophies.dayText(t) return (os.date("%d %b", t):gsub("^0", "")) end

--- What a tile says under its words: the day it was won, or how far ("4 of 10"), or "Not yet".
function Trophies.footText(item)
    if item.at then return Trophies.dayText(item.at) end
    if item.have and item.need then return T(_("%1 of %2"), item.have, item.need) end
    return _("Not yet")
end

--- The trophies' pages: the shelves laid out `rows_room` tile rows a page
--- (a shelf's title counts as a row's worth `title_rows`). Returns
--- { { { shelf, from, to } … } … }: what each page shows of which shelf.
function Trophies.pages(shelves, cols, rows_room, title_rows)
    local pages, page, used = {}, {}, 0
    title_rows = title_rows or 0.4
    for _i, shelf in ipairs(shelves) do
        local i = 1
        while i <= #shelf.items do
            local left = rows_room - used - title_rows
            if left < 1 and #page > 0 then
                pages[#pages + 1] = page
                page, used = {}, 0
                left = rows_room - title_rows
            end
            local rows = math.max(1, math.floor(left))
            local take = math.min(#shelf.items - i + 1, rows * cols)
            page[#page + 1] = { shelf = shelf, from = i, to = i + take - 1 }
            used = used + title_rows + math.ceil(take / cols)
            i = i + take
        end
    end
    if #page > 0 or #pages == 0 then pages[#pages + 1] = page end
    return pages
end

local Screen

local function screenClass()
    if Screen then return Screen end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local DScreen = Device.screen
    local S = function(n) return DScreen:scaleBySize(n) end
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    local function grey(v) return Blitbuffer.gray(v) end

    Screen = InputContainer:extend{ covers_fullscreen = true, name = "gz_trophies" }

    function Screen:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = DScreen:getWidth(), h = DScreen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.side = self.side or "trophies"
        self.filter = self.filter or "all"
        self.span = self.span or "week"
        self.page = 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                TrClose = { { g.Back } },
                TrPrev = { { "Left" }, event = "TrTurn", args = -1 },
                TrNext = { { "Right" }, event = "TrTurn", args = 1 },
                TrUp = { { "Up" }, event = "TrChip", args = -1 },
                TrDown = { { "Down" }, event = "TrChip", args = 1 },
                TrPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = {
                TrTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
                TrSwipe = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
            }
        end
        self.widgets = {}
        self:build()
    end

    function Screen:free()
        for _i, w in ipairs(self.widgets or {}) do if w.free then w:free() end end
        self.widgets = {}
    end

    function Screen:text(str, f, max_w, fg)
        local w = TextWidget:new{ text = str, face = f, max_width = max_w, fgcolor = fg }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    function Screen:box(str, f, w, lines)
        local probe = self:text("Ag", f)
        local tb = TextBoxWidget:new{ text = str, face = f, width = w, height = probe:getSize().h * (lines or 2) + S(2),
            height_overflow_show_ellipsis = true, alignment = "center" }
        self.widgets[#self.widgets + 1] = tb
        return tb
    end

    --- Lays out what's shown: self.draw (things to paint, in order) and self.hits (what a tap runs).
    function Screen:build()
        self:free()
        local B = Board()
        local W, H = self.dimen.w, self.dimen.h
        local m = S(14)
        self.draw, self.hits = {}, {}
        local function add(d) self.draw[#self.draw + 1] = d; return d end
        local function hit(x, y, w, h, run) self.hits[#self.hits + 1] = { x = x, y = y, w = w, h = h, run = run } end
        local title_face = face("NotoSerif-Bold.ttf", Trophies.size(17), "smallinfofontbold")
        local bold = Font:getFace("smallinfofontbold", Trophies.size(12))
        local small = Font:getFace("smallinfofont", Trophies.size(10))
        local label = face("NotoSerif-Bold.ttf", Trophies.size(11), "smallinfofontbold")
        -- the bar on top
        local bar_h = math.max(S(44), self:text("Ag", title_face):getSize().h + S(16))
        local title = self:text(_("Achievements"), title_face, W - bar_h * 2 - m * 2)
        add({ kind = "bar", h = bar_h, title = title })
        if self.touch then hit(W - bar_h - m, 0, bar_h + m, bar_h, function() return self:onTrClose() end) end
        -- the bottom: the two sides and Close (touch); a hint (keys)
        local foot_h = self.touch and math.max(S(44), self:text("Ag", bold):getSize().h + S(20)) or (self:text("Ag", small):getSize().h + S(10))
        local tabs = {}
        if self.touch then
            local defs = { { "trophies", _("Trophies") }, { "scores", _("Score card") }, { "close", _("Close") } }
            local tw = math.floor(W / #defs)
            for i, d in ipairs(defs) do
                local x = (i - 1) * tw
                tabs[i] = { x = x, w = (i == #defs) and (W - x) or tw, on = d[1] == self.side, label = self:text(d[2], bold, tw - S(8)) }
                hit(x, H - foot_h, tabs[i].w, foot_h, function()
                    if d[1] == "close" then return self:onTrClose() end
                    return self:setSide(d[1])
                end)
            end
        else
            tabs.hint = self:text(_("Left/Right: pages · Up/Down: choose · Press: the other side · Back: close"), small, W - m * 2)
        end
        add({ kind = "foot", h = foot_h, tabs = tabs })
        local y = bar_h + S(10)
        local bottom = H - foot_h - S(8)
        -- the chips
        local defs = self.side == "trophies" and Trophies.FILTERS or Trophies.SPANS
        local chip_h = math.max(S(34), self:text("Ag", bold):getSize().h + S(14))
        if self.side == "trophies" then
            local list, n = B.achievements(self.plugin)
            local big = self:text(tostring(n), Font:getFace("smallinfofontbold", Trophies.size(24)))
            local of = self:text(T(_(" of %1"), #list), Font:getFace("smallinfofont", Trophies.size(13)))
            local nu = B.nextUp(self.plugin)
            local near = self:text(nu and T(_("Closest: %1 (%2 of %3)"), nu.a.title, nu.have, nu.need) or _("Finish puzzles and games to win them."), small,
                W - m * 2 - big:getSize().w - of:getSize().w - S(16))
            add({ kind = "summary", y = y, big = big, of = of, near = near, frac = #list > 0 and n / #list or 0 })
            y = y + big:getSize().h + S(10)
        end
        local cx = m
        for _i, c in ipairs(defs) do
            local lw = self:text(c.label, bold)
            local cw = lw:getSize().w + S(28)
            local on = (self.side == "trophies" and self.filter or self.span) == c.id
            add({ kind = "chip", x = cx, y = y, w = cw, h = chip_h, label = lw, on = on })
            hit(cx, y, cw, chip_h, function() return self:setChip(c.id) end)
            cx = cx + cw + S(8)
        end
        y = y + chip_h + S(12)
        if self.side == "trophies" then
            self:buildTrophies(y, bottom, m, add, hit, label, bold, small)
        else
            self:buildScores(y, bottom, m, add, label, bold, small)
        end
    end

    function Screen:buildTrophies(y, bottom, m, add, hit, label, bold, small)
        local B = Board()
        local W = self.dimen.w
        local cols = Trophies.COLUMNS
        local gap = S(8)
        local tw = math.floor((W - m * 2 - gap * (cols - 1)) / cols)
        local name_face = Font:getFace("smallinfofontbold", Trophies.size(10))
        local probe_h = self:text("Ag", small):getSize().h
        local th = math.floor(tw * 0.42) + self:text("Ag", name_face):getSize().h + probe_h * 3 + S(26)
        local lh = self:text("Ag", label):getSize().h + S(10)
        local pager_h = S(30)
        local room = bottom - y - pager_h
        local shelves = B.cabinet(self.plugin, self.filter)
        local pages = Trophies.pages(shelves, cols, room / (th + gap), lh / (th + gap))
        self.pages_n = #pages
        if self.page > #pages then self.page = #pages end
        if #shelves == 0 then
            add({ kind = "text", x = m, y = y, w = self:text(_("None of those yet."), bold) })
        end
        for _i, part in ipairs(pages[self.page] or {}) do
            local shelf = part.shelf
            add({ kind = "shelf", y = y, title = self:text(shelf.title:upper(), label), right = self:text(T(_("%1 of %2"), shelf.won, shelf.of), small) })
            y = y + lh
            for k = part.from, part.to do
                local it = shelf.items[k]
                local idx = k - part.from
                local col, row = idx % cols, math.floor(idx / cols)
                local x = m + col * (tw + gap)
                local ty = y + row * (th + gap)
                add({ kind = "tile", x = x, y = ty, w = tw, h = th, won = it.at ~= nil,
                    name = self:text(it.a.title, name_face, tw - S(8)),
                    desc = self:box(it.a.text, small, tw - S(10), 2),
                    foot = self:text(Trophies.footText(it), it.at and name_face or small, tw - S(8)),
                    frac = (not it.at and it.have and it.need) and (it.have / it.need) or nil })
            end
            y = y + math.ceil((part.to - part.from + 1) / cols) * (th + gap)
        end
        if #pages > 1 then
            local label_w = self:text(T(_("%1 / %2"), self.page, #pages), bold)
            add({ kind = "pager", y = bottom - pager_h + S(4), h = pager_h - S(4), label = label_w })
            if self.touch then
                hit(0, bottom - pager_h, math.floor(W / 3), pager_h, function() return self:onTrTurn(-1) end)
                hit(W - math.floor(W / 3), bottom - pager_h, math.floor(W / 3), pager_h, function() return self:onTrTurn(1) end)
            end
        end
    end

    function Screen:buildScores(y, bottom, m, add, label, bold, small)
        local B = Board()
        local W = self.dimen.w
        local card = B.scoreCard(self.plugin, self.span)
        local gap = S(8)
        local bw = math.floor((W - m * 2 - gap * 3) / 4)
        local num = Font:getFace("smallinfofontbold", Trophies.size(20))
        local stats = {
            { tostring(card.finished), self.span == "week" and _("finished this week") or self.span == "month" and _("finished this month") or _("finished in all") },
            { tostring(card.run), card.run == 1 and _("day running") or _("days running") },
            { tostring(card.best), _("best run (days)") },
            { card.fastest and B.tookText(card.fastest.d) or "–", card.fastest and T(_("fastest (%1)"), B.kindName(card.fastest.k)) or _("fastest") },
        }
        local sh = 0
        for i, st in ipairs(stats) do
            local d = { kind = "stat", x = m + (i - 1) * (bw + gap), y = y, w = bw, big = self:text(st[1], num, bw - S(12)), small = self:box(st[2], small, bw - S(12), 2) }
            d.h = d.big:getSize().h + d.small:getSize().h + S(14)
            sh = math.max(sh, d.h)
            add(d)
        end
        for _i, d in ipairs(self.draw) do if d.kind == "stat" then d.h = sh end end
        y = y + sh + S(12)
        -- the month
        local played, first, len = B.monthDays(self.plugin)
        local cell = math.floor((W - m * 2 - S(16) - gap * 6) / 7)
        local ch = math.max(S(20), math.floor(cell * 0.42))
        local rows = math.ceil((first - 1 + len) / 7)
        local mh = self:text("Ag", bold):getSize().h * 2 + S(16) + rows * (ch + S(4))
        local month_d = { kind = "month", x = m, y = y, w = W - m * 2, h = mh, cell = cell, ch = ch, first = first, len = len, played = played, gap = gap,
            title = self:text(os.date("%B"), bold), heads = {}, nums = {}, today = tonumber(os.date("%d")) }
        for i, d in ipairs({ _("M"), _("T"), _("W"), _("T"), _("F"), _("S"), _("S") }) do month_d.heads[i] = self:text(d, small) end
        for d = 1, len do month_d.nums[d] = self:text(tostring(d), bold, cell, (played[d] and played[d] >= 1) and white or nil) end
        add(month_d)
        y = y + mh + S(12)
        -- each game
        local row_h = self:text("Ag", bold):getSize().h + S(10)
        local tbl = { kind = "table", x = m, y = y, w = W - m * 2, row_h = row_h, rows = {} }
        local c1, c2 = math.floor(tbl.w * 0.5), math.floor(tbl.w * 0.22)
        tbl.cols = { 0, c1, c1 + c2 }
        tbl.head = { self:text(_("GAME"), small), self:text(_("FINISHED"), small), self:text(_("BEST TIME"), small) }
        local room_rows = math.max(1, math.floor((bottom - y - row_h * 3) / row_h) - 3)
        for i = 1, math.min(#card.games, room_rows) do
            local g = card.games[i]
            tbl.rows[i] = { self:text(B.kindName(g.k), bold, c1 - S(8)), self:text(tostring(g.played), Font:getFace("smallinfofont", Trophies.size(12))),
                self:text(g.best_d and B.tookText(g.best_d) or "–", Font:getFace("smallinfofont", Trophies.size(12))) }
        end
        if #card.games == 0 then tbl.rows[1] = { self:text(_("Nothing finished yet."), Font:getFace("smallinfofont", Trophies.size(12)), tbl.w) } end
        tbl.h = row_h * (#tbl.rows + 1) + S(8)
        add(tbl)
        y = y + tbl.h + S(12)
        -- lately
        local lf = require("gzreader_sticky").hand(Trophies.size(14))
        local line_h = self:text("Ag", lf):getSize().h + S(2)
        if y + line_h * 2 < bottom then
            add({ kind = "shelf", y = y, title = self:text(_("LATELY"), label) })
            y = y + self:text("Ag", label):getSize().h + S(8)
            for _i, h in ipairs(card.lately) do
                if y + line_h > bottom then break end
                local took = B.tookText(h.d)
                add({ kind = "text", x = m, y = y, w = self:text(os.date("%a %H:%M", h.t) .. " · " .. B.kindName(h.k) .. " · " .. (h.s or _("the daily paper"))
                    .. (took and (" · " .. took) or ""), lf, W - m * 2) })
                y = y + line_h
            end
        end
    end

    ---------------------------------------------------------------- drawing

    function Screen:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        local W, H = self.dimen.w, self.dimen.h
        local m = S(14)
        local line = math.max(1, S(1))
        local thick = math.max(2, S(2))
        bb:paintRect(x, y, W, H, white)
        for _i, d in ipairs(self.draw) do
            if d.kind == "bar" then
                bb:paintRect(x, y + d.h - thick, W, thick, black)
                d.title:paintTo(bb, x + m + (self.touch and S(6) or 0), y + math.floor((d.h - d.title:getSize().h) / 2))
                if self.touch then
                    local r = math.floor(math.min(d.h - S(12), S(36)) / 2)
                    local cx, cy = x + W - m - r, y + math.floor(d.h / 2)
                    bb:paintCircle(cx, cy, r, white)
                    bb:paintCircle(cx, cy, r, black, thick)
                    local arm = math.floor(r * 0.45)
                    for k = -arm, arm do
                        bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                        bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
                    end
                end
            elseif d.kind == "foot" then
                local fy = y + H - d.h
                bb:paintRect(x, fy, W, thick, black)
                if d.tabs.hint then
                    d.tabs.hint:paintTo(bb, x + m, fy + S(5))
                else
                    for i, t in ipairs(d.tabs) do
                        if t.on then bb:paintRect(x + t.x, fy + thick, t.w, d.h - thick, grey(0.15)) end
                        if i > 1 then bb:paintRect(x + t.x, fy, line, d.h, black) end
                        t.label:paintTo(bb, x + t.x + math.floor((t.w - t.label:getSize().w) / 2), fy + math.floor((d.h - t.label:getSize().h) / 2))
                        if t.on then bb:paintRect(x + t.x + S(16), fy + d.h - S(6), t.w - S(32), math.max(2, S(3)), black) end
                    end
                end
            elseif d.kind == "summary" then
                d.big:paintTo(bb, x + m, y + d.y)
                d.of:paintTo(bb, x + m + d.big:getSize().w, y + d.y + d.big:getSize().h - d.of:getSize().h - S(2))
                local bx = x + m + d.big:getSize().w + d.of:getSize().w + S(16)
                local bw = W - m - (bx - x)
                local bh = math.max(S(10), 8)
                bb:paintRoundedRect(bx, y + d.y + S(4), bw, bh, white, math.floor(bh / 2))
                if d.frac > 0 then bb:paintRoundedRect(bx, y + d.y + S(4), math.max(bh, math.floor(bw * d.frac)), bh, black, math.floor(bh / 2)) end
                bb:paintBorder(bx, y + d.y + S(4), bw, bh, thick, black, math.floor(bh / 2))
                d.near:paintTo(bb, bx, y + d.y + S(8) + bh)
            elseif d.kind == "chip" then
                local r = math.floor(d.h / 2)
                bb:paintRoundedRect(x + d.x, y + d.y, d.w, d.h, d.on and black or white, r)
                bb:paintBorder(x + d.x, y + d.y, d.w, d.h, thick, black, r)
                if d.on then
                    local inv = TextWidget:new{ text = d.label.text, face = d.label.face, fgcolor = white }
                    inv:paintTo(bb, x + d.x + math.floor((d.w - inv:getSize().w) / 2), y + d.y + math.floor((d.h - inv:getSize().h) / 2))
                    inv:free()
                else
                    d.label:paintTo(bb, x + d.x + math.floor((d.w - d.label:getSize().w) / 2), y + d.y + math.floor((d.h - d.label:getSize().h) / 2))
                end
            elseif d.kind == "shelf" then
                d.title:paintTo(bb, x + m, y + d.y)
                if d.right then d.right:paintTo(bb, x + W - m - d.right:getSize().w, y + d.y + d.title:getSize().h - d.right:getSize().h) end
                bb:paintRect(x + m, y + d.y + d.title:getSize().h + S(2), W - m * 2, thick, black)
            elseif d.kind == "tile" then
                local r = S(8)
                bb:paintRoundedRect(x + d.x, y + d.y, d.w, d.h, d.won and white or grey(0.04), r)
                bb:paintBorder(x + d.x, y + d.y, d.w, d.h, d.won and thick or line, d.won and black or grey(0.5), r)
                local cup = math.floor(d.w * 0.42)
                require("gzreader_gameboardscreen").trophy(bb, x + d.x + math.floor((d.w - cup) / 2), y + d.y + S(6), cup, cup, d.won)
                local ty = y + d.y + S(8) + cup
                d.name:paintTo(bb, x + d.x + math.floor((d.w - d.name:getSize().w) / 2), ty)
                ty = ty + d.name:getSize().h
                d.desc:paintTo(bb, x + d.x + S(5), ty)
                local fy = y + d.y + d.h - d.foot:getSize().h - S(6)
                if d.frac then
                    local bw, bh = d.w - S(16), math.max(S(6), 5)
                    local bx, by = x + d.x + S(8), fy - bh - S(4)
                    bb:paintRect(bx, by, bw, bh, white)
                    -- (a colour screen: how near a trophy is, in its gold)
                    if d.frac > 0 then require("gzreader_tint").box(bb, bx, by, math.max(2, math.floor(bw * d.frac)), bh, require("gzreader_tint").named("gold"), black) end
                    bb:paintBorder(bx, by, bw, bh, line, black)
                end
                d.foot:paintTo(bb, x + d.x + math.floor((d.w - d.foot:getSize().w) / 2), fy)
            elseif d.kind == "pager" then
                local ly = y + d.y + math.floor((d.h - d.label:getSize().h) / 2)
                d.label:paintTo(bb, x + math.floor((W - d.label:getSize().w) / 2), ly)
                local a = math.floor(d.h * 0.3)
                for k = 0, a do
                    -- (‹ on the left, › on the right: their points outwards)
                    bb:paintRect(x + m + S(20) + k, y + d.y + math.floor(d.h / 2) - k, 2, k * 2 + 1, black)
                    bb:paintRect(x + W - m - S(20) - k, y + d.y + math.floor(d.h / 2) - k, 2, k * 2 + 1, black)
                end
            elseif d.kind == "stat" then
                bb:paintRoundedRect(x + d.x, y + d.y, d.w, d.h, white, S(8))
                bb:paintBorder(x + d.x, y + d.y, d.w, d.h, thick, black, S(8))
                d.big:paintTo(bb, x + d.x + S(6), y + d.y + S(6))
                d.small:paintTo(bb, x + d.x + S(6), y + d.y + S(8) + d.big:getSize().h)
            elseif d.kind == "month" then
                bb:paintRoundedRect(x + d.x, y + d.y, d.w, d.h, white, S(8))
                bb:paintBorder(x + d.x, y + d.y, d.w, d.h, thick, black, S(8))
                d.title:paintTo(bb, x + d.x + S(8), y + d.y + S(6))
                local gy = y + d.y + S(10) + d.title:getSize().h
                local gx = x + d.x + S(8)
                for i, h in ipairs(d.heads) do h:paintTo(bb, gx + (i - 1) * (d.cell + d.gap) + math.floor((d.cell - h:getSize().w) / 2), gy) end
                gy = gy + d.heads[1]:getSize().h + S(4)
                for day = 1, d.len do
                    local idx = d.first - 1 + day - 1
                    local col, row = idx % 7, math.floor(idx / 7)
                    local cxp, cyp = gx + col * (d.cell + d.gap), gy + row * (d.ch + S(4))
                    local n = d.played[day]
                    if n and n >= 2 then bb:paintRoundedRect(cxp, cyp, d.cell, d.ch, black, S(3))
                    elseif n then bb:paintRoundedRect(cxp, cyp, d.cell, d.ch, grey(0.55), S(3))
                    else bb:paintBorder(cxp, cyp, d.cell, d.ch, line, grey(0.3), S(3)) end
                    if day == d.today then bb:paintBorder(cxp - S(2), cyp - S(2), d.cell + S(4), d.ch + S(4), thick, black, S(4)) end
                    local t = d.nums[day]
                    t:paintTo(bb, cxp + math.floor((d.cell - t:getSize().w) / 2), cyp + math.floor((d.ch - t:getSize().h) / 2))
                end
            elseif d.kind == "table" then
                bb:paintRoundedRect(x + d.x, y + d.y, d.w, d.h, white, S(8))
                bb:paintBorder(x + d.x, y + d.y, d.w, d.h, thick, black, S(8))
                local ry = y + d.y + S(4)
                for i, h in ipairs(d.head) do h:paintTo(bb, x + d.x + S(8) + d.cols[i], ry + math.floor((d.row_h - h:getSize().h) / 2)) end
                bb:paintRect(x + d.x + S(4), ry + d.row_h - 1, d.w - S(8), thick, black)
                for k, row in ipairs(d.rows) do
                    local yy = ry + k * d.row_h
                    for i, c in ipairs(row) do c:paintTo(bb, x + d.x + S(8) + d.cols[i], yy + math.floor((d.row_h - c:getSize().h) / 2)) end
                    if k < #d.rows then bb:paintRect(x + d.x + S(8), yy + d.row_h - 1, d.w - S(16), line, grey(0.35)) end
                end
            elseif d.kind == "text" then
                d.w:paintTo(bb, x + d.x, y + d.y)
            end
        end
    end

    ---------------------------------------------------------------- doing

    function Screen:rebuild()
        if self.closed then return end
        self:build()
        UIManager:setDirty(self, "ui")
    end

    function Screen:setSide(side)
        if side ~= self.side then self.side, self.page = side, 1; self:rebuild() end
        return true
    end

    function Screen:setChip(id)
        if self.side == "trophies" then self.filter = id else self.span = id end
        self.page = 1
        self:rebuild()
        return true
    end

    function Screen:onTrChip(step)
        local defs = self.side == "trophies" and Trophies.FILTERS or Trophies.SPANS
        local cur = self.side == "trophies" and self.filter or self.span
        local i = 1
        for k, c in ipairs(defs) do if c.id == cur then i = k end end
        i = (i - 1 + step) % #defs + 1
        return self:setChip(defs[i].id)
    end

    function Screen:onTrTurn(step)
        local n = self.pages_n or 1
        if self.side ~= "trophies" or n < 2 then return true end
        local p = math.max(1, math.min(n, self.page + step))
        if p ~= self.page then self.page = p; self:rebuild() end
        return true
    end

    function Screen:onTrPress() return self:setSide(self.side == "trophies" and "scores" or "trophies") end

    function Screen:onTrTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        for _i, h in ipairs(self.hits) do
            if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then return h.run() end
        end
        return true
    end

    function Screen:onTrSwipe(_arg, ges)
        local Paper = require("gzreader_dailyscreen")
        if Paper.pulledDown(ges) then return Paper.openPanel(self.plugin) end
        if ges.direction == "west" then return self:onTrTurn(1) end
        if ges.direction == "east" then return self:onTrTurn(-1) end
        return false
    end

    function Screen:onTrClose()
        UIManager:close(self, "full")
        return true
    end

    function Screen:onCloseWidget()
        self.closed = true
        self:free()
        if self.on_close then self.on_close() end
    end

    return Screen
end

--- Show the cabinet (`side`: "trophies" or "scores").
function Trophies.show(plugin, side, on_close)
    local w = screenClass():new{ plugin = plugin, side = side or "trophies", on_close = on_close }
    UIManager:show(w, "full")
    return w
end

return Trophies
