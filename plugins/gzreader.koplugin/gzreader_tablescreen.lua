--[[--
A table the device hub referees, drawn: Five Dice and the games after it
(gzreader_tablegames.lua; the hub's gzhub/tables.py).

One screen for all of them. The hub says what is on the table for this
player (the view: a status line, what just happened, and `areas`: dice, a
score sheet, text…) and what they may do (an area's `act`s, the
`buttons`). This screen draws that and sends back what was pressed, with
the table's number as it was seen (`rev`), so a second press on a table
that has moved on does nothing. What the player picks for a button that
asks (the dice kept for Roll again) is kept here until the table moves on.

From the top: the game's name, who's at the table (whose turn it is is
underlined), the status and what just happened, the areas, and along the
bottom the table's buttons, Rules and Leave.

- Touch: tap a die to keep it, a box on the sheet to fill it, a button.
  The X closes.
- Keys: the 5-way goes to the nearest thing that can be pressed in that
  direction; Press does it. Back closes.

The others' moves come from the hub while the table is open (the game's
watcher: gzreader_hubgames.lua), and the table is fetched again when
there's news. Leave keeps the game for later, or gives up.

On a colour screen the dice kept, your column and what you can press are
coloured (gzreader_gamecolour.lua); on a grey one they are shaded and
outlined, as they always were.

An area is drawn by AREAS[its type]: { want(page, a, w) → the height it
would like and the least it can do with, draw(page, bb, a, x, y, w, h) }.
A new kind of area is a new entry there (and in the hub's page).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function Tables() return require("gzreader_tablegames") end
local function HG() return require("gzreader_hubgames") end
local function GC() return require("gzreader_gamecolour") end

local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
-- (a grey: 0 is white, 1 is black)
local function shade(v) return Blitbuffer.gray(v) end

--- The colours of the two sides' pieces on a colour screen (the dark ones, the light ones), and of a frame.
Screen_.TONES = { "#e03131", "#fcc419" }
Screen_.FRAME = "#1c7ed6"

--- A piece of a side (`tone` 0: the dark ones; 1: the light ones; nil: an empty place) at (cx, cy), `rad` across
--- its half. On a grey screen the dark are black and the light white in a heavy ring with a second ring inside, so
--- neither is taken for an empty place (white in a thin ring). `mark`: "last" (the last one played: a dot in its
--- middle), "win" (one of a winning line: a ring inside it and a big dot), "drop" (an empty place a piece of
--- `mine` would come to: a small one of that side in it).
function Screen_.piece(bb, cx, cy, rad, tone, mark, mine)
    local ring = math.max(2, math.floor(rad * 0.16))
    local thin = math.max(1, math.floor(rad * 0.07))
    if tone ~= 0 and tone ~= 1 then
        GC().disc(bb, cx, cy, rad, white)
        GC().disc(bb, cx, cy, rad, shade(0.75), thin)
        if mark == "drop" and (mine == 0 or mine == 1) then Screen_.piece(bb, cx, cy, math.max(3, math.floor(rad * 0.42)), mine) end
        return
    end
    local colour = GC().ink(Screen_.TONES[tone + 1])
    GC().disc(bb, cx, cy, rad, colour or (tone == 0 and black or white))
    GC().disc(bb, cx, cy, rad, black, ring)
    -- (what's drawn on a piece is white on a black one, black on any other)
    local ink = (tone == 0 and not colour) and white or black
    if mark == "win" then
        -- (a winning piece: a ring inside it and a big dot in its middle)
        GC().disc(bb, cx, cy, math.floor(rad * 0.7), ink, math.max(2, math.floor(rad * 0.13)))
        GC().disc(bb, cx, cy, math.max(2, math.floor(rad * 0.3)), ink)
        return
    end
    if tone == 1 and not colour and rad >= 8 then GC().disc(bb, cx, cy, math.floor(rad * 0.62), black, thin) end
    if mark == "last" then GC().disc(bb, cx, cy, math.max(2, math.floor(rad * 0.2)), ink) end
end

--- Where a die's pips are, on a grid of three by three (1 the top left, 9 the bottom right).
Screen_.PIPS = { { 5 }, { 1, 9 }, { 1, 5, 9 }, { 1, 3, 7, 9 }, { 1, 3, 5, 7, 9 }, { 1, 3, 4, 6, 7, 9 } }

--- What the table says to its player, as lines to show: the status, and what just happened.
function Screen_.lines(view)
    local out = {}
    if type(view.status) == "string" and view.status ~= "" then out[#out + 1] = view.status end
    if view.state ~= "lobby" and type(view.note) == "string" and view.note ~= "" then out[#out + 1] = view.note end
    return out
end

--- The seats in a line: "You 63 · Maya 48", and which one's turn it is (its place in the list, or nil).
function Screen_.seatsText(view)
    local parts, turn = {}, nil
    for i, s in ipairs(type(view.seats) == "table" and view.seats or {}) do
        local name = s.me and _("You") or tostring(s.name or "?")
        if type(s.text) == "string" and s.text ~= "" then name = name .. " " .. s.text end
        if s.out then name = T(_("%1 (gave up)"), name) end
        parts[#parts + 1] = name
        if s.turn then turn = turn or i end
    end
    return parts, turn
end

--- The nearest of `targets` ({ x, y, w, h }) to target `from` in a direction ("n", "s", "w", "e"): its place in
--- the list, or nil when nothing lies that way. Straight on counts for more than sideways.
function Screen_.nearest(targets, from, side)
    local f = targets[from]
    if not f then return targets[1] and 1 or nil end
    local fx, fy = f.x + f.w / 2, f.y + f.h / 2
    local best, best_d
    for i, t in ipairs(targets) do
        if i ~= from then
            local dx, dy = t.x + t.w / 2 - fx, t.y + t.h / 2 - fy
            local along, across
            if side == "e" then along, across = dx, dy
            elseif side == "w" then along, across = -dx, dy
            elseif side == "s" then along, across = dy, dx
            else along, across = -dy, dx end
            if along > 1 and math.abs(across) <= along * 3 + math.max(f.w, f.h) then
                local d = along + math.abs(across) * 2.5
                if not best_d or d < best_d then best, best_d = i, d end
            end
        end
    end
    return best
end

--- The heights of areas that want { want, min } each, in `room` to share: each its want when they all fit, shrunk
--- towards its min in proportion when they don't (and its min when even those don't).
function Screen_.share(wants, room, gap)
    local n = #wants
    if n == 0 then return {} end
    room = room - gap * (n - 1)
    local want, least = 0, 0
    for _i, a in ipairs(wants) do want, least = want + a.want, least + a.min end
    local out = {}
    for i, a in ipairs(wants) do
        if want <= room then out[i] = a.want
        elseif least >= room or want == least then out[i] = a.min
        else out[i] = math.floor(a.min + (a.want - a.min) * (room - least) / (want - least)) end
    end
    return out
end

local Page

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end
    local function sizeFor(px) return math.max(5, math.floor(px * 160 / Screen:getDPI() + 0.5)) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "tablegame" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                TbClose = { { g.Back } },
                TbHome = { { "Home" } },
                TbUp = { { "Up" }, event = "TbMove", args = "n" },
                TbDown = { { "Down" }, event = "TbMove", args = "s" },
                TbLeft = { { "Left" }, event = "TbMove", args = "w" },
                TbRight = { { "Right" }, event = "TbMove", args = "e" },
                TbPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { TbTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets, self.targets, self.picks, self.note = {}, {}, {}, ""
    end

    function Page:freeWidgets()
        for _i, w in ipairs(self.widgets) do if w.free then w:free() end end
        self.widgets = {}
    end

    function Page:text(str, f, max_w, colour)
        local w = TextWidget:new{ text = str, face = f, max_width = max_w, fgcolor = colour }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    function Page:box(str, f, width, height)
        local w = TextBoxWidget:new{ text = str, face = f, width = width, height = height, height_adjust = true, height_overflow_show_ellipsis = height ~= nil,
            alignment = "left" }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    --- The table as the hub last said it (before the first answer: nothing on it yet).
    function Page:view()
        local v = self.room.view
        if type(v) == "table" then
            -- (a table laid out in a way this GZreader doesn't know yet: nothing of it is drawn wrongly)
            if (tonumber(v.v) or 1) > Tables().VIEW then
                return { title = v.title, state = "newer", status = _("This game needs a newer GZreader than this Kindle has. Update GZreader, then open it again."),
                    seats = {}, areas = {}, buttons = {} }
            end
            return v
        end
        return { title = Tables().title(self.room.kind), state = "loading", status = _("Fetching the table…"), seats = {}, areas = {}, buttons = {} }
    end

    --- Something that can be pressed: where it is, a name for it that lasts from one drawing to the next, what it does.
    function Page:target(key, x, y, w, h, run)
        -- (kept from the screen's own corner, as taps come)
        self.targets[#self.targets + 1] = { key = key, x = x - self.dimen.x, y = y - self.dimen.y, w = w, h = h, run = run }
    end

    --- What the player has picked in area `a` (a set of places, from 0 as the hub counts them), kept while the table
    --- hasn't moved on; it starts as the hub has it (the dice kept at the last roll).
    function Page:picked(a)
        local view = self:view()
        local id = tostring(a.id or a.type)
        local p = self.picks[id]
        if not p or p.rev ~= view.rev then
            p = { rev = view.rev, set = {} }
            for i, d in ipairs(type(a.dice) == "table" and a.dice or {}) do if d.held then p.set[i - 1] = true end end
            self.picks[id] = p
        end
        return p.set
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    ---------------------------------------------------------------- the areas

    local AREAS = {}

    -- Dice in a row. `pick`: each can be tapped to keep it (it sits lower, shaded, with KEPT under it).
    AREAS.dice = {
        want = function(_page, a, w)
            local n = math.max(1, #(type(a.dice) == "table" and a.dice or {}))
            local d = math.min(S(92), math.floor((w - S(10) * (n - 1)) / n))
            local label = S(20)
            return { want = d + label + S(6), min = math.max(S(34), math.floor(d * 0.55)) + label }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local dice = type(a.dice) == "table" and a.dice or {}
            local n = math.max(1, #dice)
            local label = S(20)
            local gap = math.max(S(6), math.floor(w * 0.02))
            local d = math.max(S(20), math.min(h - label, math.floor((w - gap * (n - 1)) / n)))
            local x0 = x + math.floor((w - (d * n + gap * (n - 1))) / 2)
            local kept = a.pick and page:picked(a) or nil
            local face = Font:getFace("smallinfofontbold", sizeFor(label * 0.62))
            local thick = math.max(2, S(3))
            for i, die in ipairs(dice) do
                local dx = x0 + (i - 1) * (d + gap)
                local v = tonumber(die.v) or 0
                local held = (kept and kept[i - 1]) or (not kept and die.held == true)
                local r = math.floor(d * 0.16)
                if v == 0 then
                    -- (not rolled yet: an empty place)
                    bb:paintRoundedRect(dx, y, d, d, shade(0.08), r)
                    bb:paintBorder(dx, y, d, d, math.max(1, S(1)), shade(0.45), r)
                else
                    bb:paintRoundedRect(dx + S(3), y + S(3), d, d, shade(0.55), r)
                    bb:paintRoundedRect(dx, y, d, d, held and shade(0.22) or white, r)
                    if held then GC().rounded(bb, dx, y, d, d, GC().YELLOW, nil, r) end
                    bb:paintBorder(dx, y, d, d, held and thick + math.max(1, S(1)) or thick, black, r)
                    local step = d / 4
                    local pr = math.max(2, math.floor(d * 0.085))
                    for _k, at in ipairs(Screen_.PIPS[v] or {}) do
                        local col, row = (at - 1) % 3, math.floor((at - 1) / 3)
                        GC().disc(bb, dx + math.floor(step * (col + 1)), y + math.floor(step * (row + 1)), pr, black)
                    end
                    if held then
                        local l = page:text(_("KEPT"), face, d + gap)
                        l:paintTo(bb, dx + math.floor((d - l:getSize().w) / 2), y + d + S(2))
                    end
                end
                if a.pick and v > 0 then
                    page:target("die:" .. i, dx, y, d, d + label, function()
                        kept[i - 1] = not kept[i - 1] or nil
                        page.note = ""
                        return page:redraw()
                    end)
                end
            end
        end,
    }

    -- A score sheet: a column a player, a row a box. A box the player can fill shows what it would score, outlined.
    AREAS.sheet = {
        want = function(_page, a, _w)
            local rows = #(type(a.rows) == "table" and a.rows or {}) + 1
            return { want = rows * S(40), min = rows * S(21) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols = type(a.cols) == "table" and a.cols or {}
            local rows = type(a.rows) == "table" and a.rows or {}
            local n = math.max(1, #cols)
            local row_h = math.floor(h / (#rows + 1))
            local label_w = math.max(S(120), math.floor(w * (n <= 2 and 0.44 or n <= 4 and 0.36 or 0.3)))
            local cell_w = math.min(S(150), math.floor((w - label_w) / n))
            local tw = label_w + cell_w * n
            local x0 = x + math.floor((w - tw) / 2)
            local size = sizeFor(math.min(row_h * 0.56, S(22)))
            local face, bold = Font:getFace("smallinfofont", size), Font:getFace("smallinfofontbold", size)
            local thin, thick = math.max(1, S(1)), math.max(2, S(2))
            local pad = S(6)
            -- your own column, shaded all the way down
            for i, c in ipairs(cols) do
                if c.me then
                    local cx = x0 + label_w + (i - 1) * cell_w
                    bb:paintRect(cx, y, cell_w, row_h * (#rows + 1), shade(0.08))
                    GC().rect(bb, cx, y, cell_w, row_h * (#rows + 1), GC().PALE, nil)
                end
            end
            -- the names along the top: whose turn it is is underlined
            for i, c in ipairs(cols) do
                local cx = x0 + label_w + (i - 1) * cell_w
                local name = page:text(c.me and _("You") or tostring(c.t or ""), bold, cell_w - S(4))
                local nx = cx + math.floor((cell_w - name:getSize().w) / 2)
                name:paintTo(bb, nx, y + math.floor((row_h - name:getSize().h) / 2))
                if c.turn then bb:paintRect(nx, y + row_h - thick - S(2), name:getSize().w, thick + thin, black) end
            end
            bb:paintRect(x0, y + row_h - thin, tw, thick, black)
            for r, row in ipairs(rows) do
                local ry = y + r * row_h
                if row.rule then bb:paintRect(x0, ry - thin, tw, thick, black) else bb:paintRect(x0, ry, tw, thin, shade(0.3)) end
                local f = row.bold and bold or face
                local l = page:text(tostring(row.t or ""), f, label_w - pad)
                l:paintTo(bb, x0 + pad, ry + math.floor((row_h - l:getSize().h) / 2))
                for i, cell in ipairs(type(row.cells) == "table" and row.cells or {}) do
                    local cx = x0 + label_w + (i - 1) * cell_w
                    local str = tostring(cell.t or "")
                    if type(cell.act) == "string" then
                        -- (a box you can fill now: what it would score, in an outline to press)
                        local bw, bh = math.min(cell_w - S(8), S(96)), row_h - math.max(2, S(4))
                        local bx, by = cx + math.floor((cell_w - bw) / 2), ry + math.floor((row_h - bh) / 2) + thin
                        bb:paintRoundedRect(bx, by, bw, bh, white, S(6))
                        bb:paintBorder(bx, by, bw, bh, thick, shade(0.7), S(6))
                        GC().border(bb, bx, by, bw, bh, thick, GC().BLUE, nil, S(6))
                        local t = page:text(str, bold, bw - S(4))
                        t:paintTo(bb, bx + math.floor((bw - t:getSize().w) / 2), by + math.floor((bh - t:getSize().h) / 2))
                        local act = cell.act
                        page:target("act:" .. act, bx, by, bw, bh, function() return page:act(act) end)
                    elseif str ~= "" then
                        local t = page:text(str, f, cell_w - S(4))
                        t:paintTo(bb, cx + math.floor((cell_w - t:getSize().w) / 2), ry + math.floor((row_h - t:getSize().h) / 2))
                    end
                end
            end
            bb:paintRect(x0, y + row_h * (#rows + 1) - thin, tw, thin, shade(0.5))
        end,
    }

    -- A board of places in rows. "holes": a frame the discs drop into. A column with something to do is pressed
    -- anywhere in it (col_acts); a place with something to do of its own is pressed itself.
    AREAS.grid = {
        want = function(_page, a, w)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local cell = math.min(S(104), math.floor((w - S(16)) / cols))
            return { want = cell * rows + S(22), min = math.max(S(20), math.floor(cell * 0.4)) * rows + S(22) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local cells = type(a.cells) == "table" and a.cells or {}
            local pad = S(8)
            local cell = math.max(S(10), math.min(math.floor((w - pad * 2) / cols), math.floor((h - pad * 2 - S(6)) / rows)))
            local gw, gh = cell * cols + pad * 2, cell * rows + pad * 2
            local gx, gy = x + math.floor((w - gw) / 2), y + math.floor((h - gh) / 2)
            local r = S(12)
            -- the frame: grey, blue on a colour screen
            bb:paintRoundedRect(gx + S(3), gy + S(4), gw, gh, shade(0.6), r)
            bb:paintRoundedRect(gx, gy, gw, gh, shade(0.28), r)
            GC().rounded(bb, gx, gy, gw, gh, Screen_.FRAME, nil, r)
            bb:paintBorder(gx, gy, gw, gh, math.max(2, S(2)), black, r)
            local rad = math.max(3, math.floor(cell * 0.41))
            local mine = tonumber(a.mine)
            for row = 1, rows do
                local line = type(cells[row]) == "table" and cells[row] or {}
                for col = 1, cols do
                    local c = type(line[col]) == "table" and line[col] or {}
                    local cx, cy = gx + pad + (col - 1) * cell + math.floor(cell / 2), gy + pad + (row - 1) * cell + math.floor(cell / 2)
                    Screen_.piece(bb, cx, cy, rad, tonumber(c.p), c.m, mine)
                    if type(c.act) == "string" and not (type(a.col_acts) == "table" and a.col_acts[col]) then
                        local act = c.act
                        page:target("at:" .. row .. "," .. col, cx - math.floor(cell / 2), cy - math.floor(cell / 2), cell, cell, function() return page:act(act) end)
                    end
                end
            end
            -- a column to press: all of it. The 5-way starts on the one nearest the middle
            local best, best_d
            for col = 1, cols do
                local act = type(a.col_acts) == "table" and a.col_acts[col]
                if type(act) == "string" then
                    page:target("col:" .. col, gx + pad + (col - 1) * cell, gy + pad, cell, cell * rows, function() return page:act(act) end)
                    local d = math.abs(col - (cols + 1) / 2)
                    if not best_d or d < best_d then best, best_d = "col:" .. col, d end
                end
            end
            if best then page.prefer_key = page.prefer_key or best end
        end,
    }

    -- A line or two of words.
    AREAS.text = {
        want = function(page, a, w)
            local b = page:box(tostring(a.t or ""), Font:getFace("smallinfofont", 14), w)
            a._box = b
            local h = b:getSize().h
            return { want = h, min = math.min(h, S(40)) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local b = a._box
            if not b or b:getSize().h > h then b = page:box(tostring(a.t or ""), Font:getFace("smallinfofont", 14), w, h) end
            b:paintTo(bb, x, y)
        end,
    }
    Screen_.AREAS = AREAS

    ---------------------------------------------------------------- drawing

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        self.targets = {}
        self.prefer_key = nil
        local view = self:view()
        local W, H = self.dimen.w, self.dimen.h
        local margin, gap = S(12), S(8)
        local thin = math.max(1, S(1))
        bb:paintRect(x, y, W, H, white)
        -- the banner: the game, and the X
        local banner_h = S(40)
        bb:paintRect(x, y, W, banner_h, black)
        local title = self:text(tostring(view.title or Tables().title(self.room.kind) or ""):upper(), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + margin, y + math.floor((banner_h - title:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            local cx, cy, r = x + W - margin - math.floor(d / 2), y + math.floor(banner_h / 2), math.floor(d / 2)
            GC().disc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
            self.close = { x = W - margin - d - S(8), y = 0, w = d + S(16), h = banner_h }
        end
        local top = banner_h + gap
        -- who's at the table (unless a sheet on it says so already): whose turn it is is underlined
        local has_sheet = false
        for _i, a in ipairs(type(view.areas) == "table" and view.areas or {}) do if type(a) == "table" and a.type == "sheet" then has_sheet = true end end
        local seats, turn = Screen_.seatsText(view)
        if #seats > 0 and not has_sheet then
            local face = Font:getFace("smallinfofontbold", 13)
            local sx = x + margin
            for i, name in ipairs(seats) do
                local t = self:text(name, face, W - margin * 2)
                -- (a game with pieces: one of this seat's side before its name)
                local tone = tonumber(view.seats[i] and view.seats[i].tone)
                local disc = tone and math.floor(t:getSize().h * 0.36) or 0
                if sx + disc * 2 + t:getSize().w > x + W - margin and sx > x + margin then break end
                if tone then
                    Screen_.piece(bb, sx + disc, y + top + math.floor(t:getSize().h / 2), disc, tone)
                    sx = sx + disc * 2 + S(5)
                end
                t:paintTo(bb, sx, y + top)
                if i == turn then bb:paintRect(sx, y + top + t:getSize().h, t:getSize().w, math.max(2, S(2)), black) end
                sx = sx + t:getSize().w + S(8)
                if i < #seats then
                    local dot = self:text("·", face)
                    dot:paintTo(bb, sx, y + top)
                    sx = sx + dot:getSize().w + S(8)
                end
            end
            top = top + S(26)
        end
        -- the status, and under it what just happened (or what this Kindle has to say: a move refused)
        local lines = Screen_.lines(view)
        local status = lines[1] or ""
        if status ~= "" then
            local b = self:box(status, Font:getFace("smallinfofontbold", 15), W - margin * 2, S(64))
            b:paintTo(bb, x + margin, y + top)
            top = top + b:getSize().h + S(2)
        end
        local note = self.note ~= "" and self.note or lines[2] or ""
        if note ~= "" then
            local b = self:box(note, Font:getFace("smallinfofont", 13), W - margin * 2, S(44))
            b:paintTo(bb, x + margin, y + top)
            top = top + b:getSize().h
        end
        top = top + gap
        -- along the bottom: the table's buttons, Rules, Leave
        local hint_h = self.keys and S(18) or 0
        local button_h = S(44)
        local buttons = {}
        for _i, b in ipairs(type(view.buttons) == "table" and view.buttons or {}) do
            if type(b) == "table" and type(b.id) == "string" then
                buttons[#buttons + 1] = { key = "btn:" .. b.id, label = tostring(b.label or b.id), main = b.main == true, run = function() return self:press(b) end }
            end
        end
        if type(view.rules) == "string" and view.rules ~= "" then
            buttons[#buttons + 1] = { key = "rules", label = _("Rules"), run = function() return self:rules() end }
        end
        buttons[#buttons + 1] = { key = "leave", label = self:mayGiveUp() and _("Leave") or _("Close"), run = function() return self:leave() end }
        local by = H - margin - hint_h - button_h
        local wide = math.floor((W - margin * 2 - gap * (#buttons - 1)) / #buttons)
        for i, b in ipairs(buttons) do
            local bx = margin + (i - 1) * (wide + gap)
            if b.main then
                bb:paintRoundedRect(x + bx + S(2), y + by + S(2), wide, button_h, shade(0.5), S(8))
                bb:paintRoundedRect(x + bx, y + by, wide, button_h, black, S(8))
            else
                bb:paintRoundedRect(x + bx, y + by, wide, button_h, white, S(8))
                bb:paintBorder(x + bx, y + by, wide, button_h, math.max(2, S(2)), black, S(8))
            end
            local l = self:text(b.label, Font:getFace("smallinfofontbold", 14), wide - S(12), b.main and white or black)
            l:paintTo(bb, x + bx + math.floor((wide - l:getSize().w) / 2), y + by + math.floor((button_h - l:getSize().h) / 2))
            self:target(b.key, x + bx, y + by, wide, button_h, b.run)
        end
        if self.keys then
            local hint = self:text(_("The 5-way: choose · Press: do it · Back: close"), Font:getFace("smallinfofont", 12), W - margin * 2)
            hint:paintTo(bb, x + margin, y + H - margin - hint_h + S(2))
        end
        -- the areas, in what's left between
        local room = by - gap - top
        local wants, drawn = {}, {}
        for _i, a in ipairs(type(view.areas) == "table" and view.areas or {}) do
            local kind = type(a) == "table" and AREAS[a.type]
            if kind then
                wants[#wants + 1] = kind.want(self, a, W - margin * 2)
                drawn[#drawn + 1] = a
            end
        end
        local heights = Screen_.share(wants, room, gap)
        local ay = top
        -- (a board with room to spare sits a little down the page, not hard under the words)
        local used, board = gap * math.max(0, #drawn - 1), false
        for i, a in ipairs(drawn) do
            used = used + heights[i]
            if a.type == "grid" then board = true end
        end
        if board and used < room then ay = top + math.floor((room - used) / 3) end
        for i, a in ipairs(drawn) do
            AREAS[a.type].draw(self, bb, a, x + margin, y + ay, W - margin * 2, heights[i])
            ay = ay + heights[i] + gap
        end
        -- keys: the thing the 5-way is on (the one it was on, while that's still there; else the table's main button, or the first)
        if self.keys and #self.targets > 0 then
            -- (a button of the table's that wasn't there a moment ago, your turn come round: the 5-way goes to it)
            -- (a table with no button to press says where its board would have the 5-way start: prefer_key)
            local main
            for _i, t in ipairs(self.targets) do if t.key:sub(1, 4) == "btn:" then main = main or t.key end end
            main = main or self.prefer_key
            if main and main ~= self.main_was then self.focus_key = main end
            self.main_was = main
            local at
            for i, t in ipairs(self.targets) do if t.key == self.focus_key then at = i end end
            if not at then
                for i, t in ipairs(self.targets) do if t.key:sub(1, 4) == "btn:" or t.key == self.prefer_key then at = at or i end end
                at = at or 1
                self.focus_key = self.targets[at].key
            end
            local t = self.targets[at]
            local ring = math.max(3, S(3))
            bb:paintBorder(x + t.x - ring - thin, y + t.y - ring - thin, t.w + (ring + thin) * 2, t.h + (ring + thin) * 2, ring, black, S(8))
        end
    end

    ---------------------------------------------------------------- playing

    --- Is this Kindle's player in a game that's on (so Leave can give up)?
    function Page:mayGiveUp()
        local view = self:view()
        if view.state ~= "playing" or view.me == nil or type(view.me) ~= "number" then return false end
        for _i, s in ipairs(type(view.seats) == "table" and view.seats or {}) do if s.me and s.out then return false end end
        return true
    end

    --- Fetch the table again from the hub and draw it.
    function Page:fetch(flash)
        if self.fetching then self.again_ = true; return end
        self.fetching = true
        Tables().fetch(self.plugin, self.room, function(view, code)
            self.fetching = false
            if self.closed then return end
            if not view then
                if code == 404 then self.note = _("This game has closed.") elseif not self.room.view then self.note = _("Couldn't reach your hub. Close this and try again.") end
            end
            self:took(flash)
            if self.again_ then self.again_ = nil; self:fetch() end
        end)
    end

    --- A new table from the hub is in the room: what follows from it, and draw.
    function Page:took(flash)
        local view = self:view()
        local over = view.state == "over"
        if over and not self.was_over then
            self.was_over = true
            flash = true
            self.room.state = "over"
            pcall(function() Tables().room(self.room.kind).keep(self.plugin, self.room) end)
            -- (your win, in the board's history)
            if tonumber(view.me) ~= nil and tonumber(view.winner) == tonumber(view.me) then
                local ok, new = pcall(Tables().record, self.plugin, self.room)
                if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
            end
        end
        self:redraw(flash)
    end

    --- Something the table offers, pressed: to the hub, and the table it answers with drawn.
    function Page:act(act, pick)
        if self.room.sending then return true end
        self.note = _("One moment…")
        self:redraw()
        Tables().act(self.plugin, self.room, act, pick, function(note, failed)
            if self.closed or note == nil then return end
            self.note = note
            if failed then return self:fetch() end
            self:took()
        end)
        return true
    end

    --- One of the table's buttons: with what's picked in the area it names, when it names one.
    function Page:press(b)
        local pick
        if type(b.pick) == "string" then
            pick = {}
            for _i, a in ipairs(type(self:view().areas) == "table" and self:view().areas or {}) do
                if type(a) == "table" and tostring(a.id or a.type) == b.pick and a.pick then
                    for at in pairs(self:picked(a)) do pick[#pick + 1] = at end
                end
            end
            table.sort(pick)
            if #pick == 0 then pick = require("gzreader_json").list({}) end
        end
        return self:act(b.id, pick)
    end

    function Page:rules()
        local view = self:view()
        UIManager:show(require("ui/widget/textviewer"):new{ title = T(_("%1: the rules"), tostring(view.title or "")), text = tostring(view.rules or ""), justified = false })
        return true
    end

    --- Leave: keep the game for later, or give up (once it's begun and you're still in it); else just close.
    function Page:leave()
        if self.again then return require("gzreader_gameagain").ask(self) end
        if not self:mayGiveUp() then return self:onTbClose() end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onTbClose() end } },
            { { text = _("Give up"), callback = function() UIManager:close(dialog); self:act("resign") end } },
            { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
        } }
        UIManager:show(dialog)
        return true
    end

    --- News of the game from the hub (its watcher): the table is fetched again when anything has happened.
    function Page:news(data)
        if self.closed then return end
        if data.gone then
            self.note = _("This game has closed.")
            return self:redraw()
        end
        local seq = tonumber(data.seq) or 0
        -- (who's at the table now, as the hub says with its news: Play again asks the same people)
        if type(data.players) == "table" and #data.players > 0 then
            local players = {}
            for _i, p in ipairs(data.players) do players[#players + 1] = tonumber(p) end
            self.room.players = players
        end
        if data.state == "over" and type(data.result) == "table" then self.room.result = data.result end
        local moved = seq > (self.room.seq or 0) or data.state ~= self.room.state or not self.room.view
        self.room.seq = math.max(self.room.seq or 0, seq)
        if data.state then self.room.state = data.state end
        if moved then self:fetch() end
        require("gzreader_gameagain").ended(self, self.room.kind, data.state == "over", data)
    end

    function Page:onTbTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x and px < c.x + c.w and py >= c.y and py < c.y + c.h then return self:onTbClose() end
        local hit
        for _i, t in ipairs(self.targets) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h and (not hit or t.w * t.h < hit.w * hit.h) then hit = t end
        end
        if hit then return hit.run() end
        return true
    end

    function Page:onTbMove(side)
        if #self.targets == 0 then return true end
        local at
        for i, t in ipairs(self.targets) do if t.key == self.focus_key then at = i end end
        local to = Screen_.nearest(self.targets, at, side)
        if to and self.targets[to].key ~= self.focus_key then
            self.focus_key = self.targets[to].key
            self:redraw()
        end
        return true
    end

    function Page:onTbPress()
        for _i, t in ipairs(self.targets) do if t.key == self.focus_key then return t.run() end end
        return true
    end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onTbHome() return require("gzreader_tabs").goHome(self) end

    function Page:onTbClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        if self.watcher then self.watcher:stop() end
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        pcall(function() self.plugin:save() end)
        if self.on_close then pcall(self.on_close) end
    end

    return Page
end

--- Open a table. opts.room: the game's room (gzreader_tablegames.lua's); opts.on_close: called when it closes.
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local room = opts and opts.room
    if not room then return nil end
    local self = pageClass():new{ plugin = plugin, on_close = opts.on_close, room = room }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    self:fetch()
    self.watcher = HG().watch(plugin, room.id, room.seq or 0, function(data) self:news(data) end)
    if require("gzreader_async").sync then self.watcher:tick(0) end
    require("gzreader_log").info("game board:", room.kind, "table opened (game " .. room.id .. ")")
    return self
end

--- A game's little picture for its card on the board, in a square of side d at x, y.
function Screen_.picture(bb, x, y, d, kind)
    local thin = math.max(1, math.floor(d / 60))
    if kind == "fivedice" then
        -- three dice, one of them kept
        local s = math.floor(d * 0.4)
        local r = math.floor(s * 0.18)
        for _i, die in ipairs({ { 0.06, 0.12, 5, false }, { 0.52, 0.04, 6, true }, { 0.3, 0.54, 3, false } }) do
            local dx, dy = x + math.floor(d * die[1]), y + math.floor(d * die[2])
            bb:paintRoundedRect(dx + thin * 2, dy + thin * 2, s, s, shade(0.55), r)
            bb:paintRoundedRect(dx, dy, s, s, die[4] and shade(0.22) or white, r)
            if die[4] then GC().rounded(bb, dx, dy, s, s, GC().YELLOW, nil, r) end
            bb:paintBorder(dx, dy, s, s, math.max(2, thin * 2), black, r)
            for _k, at in ipairs(Screen_.PIPS[die[3]]) do
                local col, row = (at - 1) % 3, math.floor((at - 1) / 3)
                GC().disc(bb, dx + math.floor(s / 4 * (col + 1)), dy + math.floor(s / 4 * (row + 1)), math.max(2, math.floor(s * 0.085)), black)
            end
        end
    elseif kind == "fourinarow" then
        -- a frame five across and four high, as a game just won: four of the dark discs on a slant
        local cols, rows = 5, 4
        local cell = math.floor(d / cols)
        local pad = math.max(1, math.floor(cell * 0.12))
        local gw, gh = cell * cols + pad * 2, cell * rows + pad * 2
        local gx, gy = x + math.floor((d - gw) / 2), y + math.floor((d - gh) / 2)
        local r = math.floor(cell * 0.3)
        bb:paintRoundedRect(gx, gy, gw, gh, shade(0.28), r)
        GC().rounded(bb, gx, gy, gw, gh, Screen_.FRAME, nil, r)
        bb:paintBorder(gx, gy, gw, gh, math.max(1, thin), black, r)
        local discs = { ["4,1"] = 1, ["4,2"] = 0, ["4,3"] = 1, ["3,3"] = 0, ["4,4"] = 0, ["3,4"] = 1, ["2,4"] = 0, ["4,5"] = 1, ["3,5"] = 0, ["2,5"] = 1, ["1,5"] = 0 }
        for row = 1, rows do
            for col = 1, cols do
                Screen_.piece(bb, gx + pad + (col - 1) * cell + math.floor(cell / 2), gy + pad + (row - 1) * cell + math.floor(cell / 2),
                    math.max(2, math.floor(cell * 0.38)), discs[row .. "," .. col])
            end
        end
    end
end

return Screen_
