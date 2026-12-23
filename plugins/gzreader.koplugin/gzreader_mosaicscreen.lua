--[[--
The mosaic table: the game board's Mosaic (gzreader_mosaic.lua), drawn.

From the top: the five trays (four tiles each), the middle of the table
(the tiles left behind, and the "first" marker until someone takes from
there), the computer's board (small), your board (your five rows, your
wall beside them, your floor under them), what just happened, and two
buttons: Rules, New game.

The five kinds of tile are told apart by their pattern: black, ring, grey,
cross and striped. On a colour screen each also has a colour of its own
(gzreader_gamecolour.lua's TILES: green, purple, rose, brown, gold) and is
named by it. A wall's empty place shows a small picture of the kind that
goes there.

- Touch: tap a tile on a tray or in the middle (every tile of its kind
  there is taken), then tap one of your rows, or your floor. Tap the tile
  again to put it back. The X closes.
- Keys: Left and Right go over the tiles you can take (Up and Down from
  the trays to the middle to the buttons), Press takes; then Up and Down
  go over the rows that can hold them, Press lays them, Back puts them
  back. Back closes.

The computer plays as soon as you have; the lines under your board say
what it took and what each round scored.

With someone on the device hub (opts.room: gzreader_mosaicroom.lua) the
table is the same, the other's board is theirs (named), your move goes to
the hub and theirs comes back from it; New game becomes Leave (keep it for
later, or give up).
]]

local Blitbuffer = require("ffi/blitbuffer")
-- (a disc a row at a time: gzreader_gamecolour.lua)
local function fillDisc(...) return require("gzreader_gamecolour").disc(...) end
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function M() return require("gzreader_mosaic") end
local function Room() return require("gzreader_mosaicroom") end
local function HG() return require("gzreader_hubgames") end

--- A kind's name: "black", "ring", "grey", "cross", "striped"; on a colour
--- screen, where each has a colour, "green", "purple", "rose", "brown", "gold".
function Screen_.kindName(kind)
    local names = { _("black"), _("ring"), _("grey"), _("cross"), _("striped") }
    if require("gzreader_gamecolour").on() then names = { _("green"), _("purple"), _("rose"), _("brown"), _("gold") } end
    return names[kind] or "?"
end

function Screen_.rules()
    return table.concat({
        _("Mosaic is a game for you and the computer. Fill the rows on the left of your board to lay tiles on your wall; the higher score wins."),
        _("YOUR TURN. Take every tile of one kind from one tray: the tray's other tiles slide to the middle of the table. Or take every tile of one kind from the middle. The first to take from the middle also takes the \"1\" marker: it goes on their floor (it costs a point), and they begin the next round."),
        _("Put the tiles you took on one of your five rows. Row 1 holds one tile, row 5 holds five. A row holds one kind of tile at a time, and can't take a kind its wall already has in that row. Tiles that don't fit fall to your floor. You may also send them all to the floor."),
        _("THE ROUND ENDS when the trays and the middle are empty. Each of your full rows lays one tile on the wall beside it, on that kind's place, and is emptied. Rows not yet full stay as they are."),
        _("A TILE SCORES 1 on its own. Beside others it scores the length of the line it makes across, and the length of the line it makes down (both, when it makes both)."),
        _("THE FLOOR costs 1, 1, 2, 2, 2, 3 and 3 points for its seven places. A score never goes under 0."),
        _("THE GAME ENDS after the round in which someone fills a whole row across their wall. Then every full row across is worth 2 more, every full column 7, and every kind of tile laid five times 10."),
        require("gzreader_gamecolour").on()
            and _("The five kinds are green, purple (a ring), rose, brown (a cross) and gold (stripes). A small picture on the wall shows where each goes.")
            or _("The five kinds are black, ring, grey, cross and striped. A small picture on the wall shows where each goes."),
    }, "\n\n")
end

local function where(m)
    if m.from == 0 then return m.marker and _("the middle (and the 1 marker)") or _("the middle") end
    return T(_("tray %1"), m.from)
end

--- The computer's move in words.
function Screen_.moveText(m)
    local what = T(m.count == 1 and _("%1 %2 tile") or _("%1 %2 tiles"), m.count, Screen_.kindName(m.kind))
    local line
    if m.row == 0 then
        line = T(_("The computer took %1 from %2, to its floor."), what, where(m))
    else
        line = T(_("The computer took %1 from %2 for its row %3."), what, where(m), m.row)
        if m.floor > 0 then line = line .. " " .. T(_("%1 fell to its floor."), m.floor) end
    end
    return line
end

local function part(s)
    local text = "+" .. s.gained
    if s.floor > 0 then text = text .. T(_(", floor −%1"), s.floor) end
    return text
end

--- A round's scoring in words.
function Screen_.roundText(s)
    return T(_("Round %1: you %2; the computer %3."), s.round or "?", part(s[1]), part(s[2]))
end

--- How the game ended, in words.
function Screen_.overText(g)
    local a, b = g.players[1].score, g.players[2].score
    local bonus = g.summary and g.summary.bonus
    local line = T(_("The game is over: you %1, the computer %2"), a, b)
    if bonus then line = line .. T(_(" (with %1 and %2 for full rows, columns and kinds)"), bonus[1], bonus[2]) end
    line = line .. ". "
    if g.winner == 1 then return line .. _("You win!") end
    if g.winner == 2 then return line .. _("The computer wins.") end
    return line .. _("A draw.")
end

--- What to say after a move (Mosaic.play's result): a list of lines, the newest last.
function Screen_.describe(out, g)
    local lines = {}
    for _i, e in ipairs(out.events or {}) do
        lines[#lines + 1] = e.move and Screen_.moveText(e.move) or Screen_.roundText(e.summary)
    end
    if g.over then lines[#lines + 1] = Screen_.overText(g) end
    return lines
end

--- Where everything is on a screen of w × h (px: 160-dpi pixels to the screen's).
function Screen_.layout(w, h, px, keys)
    local margin, gap, pad = px(12), px(8), px(5)
    local banner_h = px(40)
    local c = math.floor(math.min((w - margin * 2 - gap) / 10, h * 0.058))
    local o = math.floor(c * 0.5)
    local t = math.floor(c * 0.8)
    local L = { margin = margin, gap = gap, pad = pad, banner_h = banner_h, cell = c, small = o, tile = t, trays = {} }
    local y = banner_h + gap
    local tray = t * 2 + pad * 3
    local between = math.min(px(16), math.floor((w - margin * 2 - tray * 5) / 4))
    local tx = math.floor((w - tray * 5 - between * 4) / 2)
    for i = 1, 5 do L.trays[i] = { x = tx + (i - 1) * (tray + between), y = y, w = tray, h = tray } end
    y = y + tray + gap
    L.middle = { x = margin, y = y, w = w - margin * 2, h = t + pad * 2 }
    y = y + L.middle.h + gap
    local label_h = px(20)
    L.label_h = label_h
    -- the computer's board: rows, wall, and its floor beside them
    local their_w = o * 10 + gap + px(12) + o * 7
    L.theirs = { label = { x = margin, y = y }, x = math.floor((w - their_w) / 2), y = y + label_h, cell = o }
    L.theirs.wall_x = L.theirs.x + o * 5 + gap
    L.theirs.floor = { x = L.theirs.wall_x + o * 5 + px(12), y = L.theirs.y + o * 4, cell = o }
    y = L.theirs.y + o * 5 + gap
    -- yours
    local mine_w = c * 10 + gap
    L.mine = { label = { x = margin, y = y }, x = math.floor((w - mine_w) / 2), y = y + label_h, cell = c }
    L.mine.wall_x = L.mine.x + c * 5 + gap
    y = L.mine.y + c * 5 + px(6)
    L.mine.floor = { x = L.mine.x, y = y, cell = t }
    L.mine.floor_w = mine_w
    y = y + t + gap
    local hint_h = keys and px(18) or 0
    local button_h = px(42)
    L.buttons = {
        rules = { x = margin, y = h - margin - hint_h - button_h, w = math.floor((w - margin * 2 - gap) / 2), h = button_h },
    }
    L.buttons.new = { x = L.buttons.rules.x + L.buttons.rules.w + gap, y = L.buttons.rules.y, w = L.buttons.rules.w, h = button_h }
    L.hint_y = h - margin - hint_h + px(2)
    L.notes = { x = margin, y = y, w = w - margin * 2, h = L.buttons.rules.y - gap - y }
    L.fits = L.notes.h >= px(54) and c >= px(30)
    return L
end

--- A tile of `kind` (0: the "first" marker) in the square s at x, y.
--- `ghost`: the small picture of an empty place on a wall.
local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

local function drawTile(bb, x, y, s, kind, ghost)
    if ghost then
        local g = math.max(6, math.floor(s * 0.46))
        x, y, s = x + math.floor((s - g) / 2), y + math.floor((s - g) / 2), g
    else
        x, y, s = x + 1, y + 1, s - 2
    end
    local line = math.max(1, math.floor(s / 14))
    if kind == 0 then
        local r = math.floor(s / 2)
        fillDisc(bb, x + r, y + r, r, black)
        fillDisc(bb, x + r, y + r, r - math.max(2, line * 2), white)
        local bar = math.max(2, math.floor(s / 9))
        bb:paintRect(x + r - math.floor(bar / 2), y + math.floor(s * 0.28), bar, math.floor(s * 0.46), black)
        return
    end
    -- on a colour screen each kind also has a colour of its own (its pattern stays)
    local GC = require("gzreader_gamecolour")
    local hue = GC.ink(GC.TILES[kind])
    local ink = hue or (ghost and shade(0.45) or black)
    local function fill(fx, fy, fw, fh, grey)
        if hue and bb.paintRectRGB32 then bb:paintRectRGB32(fx, fy, fw, fh, hue) else bb:paintRect(fx, fy, fw, fh, grey or ink) end
    end
    local function edge()
        if hue and bb.paintBorderRGB32 then bb:paintBorderRGB32(x, y, s, s, line, hue) else bb:paintBorder(x, y, s, s, line, ink) end
    end
    if kind == 1 then
        fill(x, y, s, s)
        return
    end
    if kind == 3 then
        fill(x, y, s, s, ghost and shade(0.2) or shade(0.5))
        if not hue then edge() end
        return
    end
    bb:paintRect(x, y, s, s, white)
    edge()
    if kind == 2 then
        local r = math.floor(s * 0.32)
        local cx, cy = x + math.floor(s / 2), y + math.floor(s / 2)
        fillDisc(bb, cx, cy, r, ink)
        fillDisc(bb, cx, cy, math.max(1, r - math.max(2, math.floor(s / 8))), white)
    elseif kind == 4 then
        local arm = math.floor(s * 0.3)
        local dot = math.max(2, math.floor(s / 8))
        local cx, cy = x + math.floor(s / 2), y + math.floor(s / 2)
        for k = -arm, arm do
            fill(cx + k - math.floor(dot / 2), cy + k - math.floor(dot / 2), dot, dot)
            fill(cx + k - math.floor(dot / 2), cy - k - math.floor(dot / 2), dot, dot)
        end
    else
        local bar = math.max(1, math.floor(s / 7))
        for k = 1, 3 do
            fill(x + line, y + math.floor(s * k / 4) - math.floor(bar / 2), s - line * 2, bar)
        end
    end
end
Screen_.drawTile = drawTile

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
    Page = InputContainer:extend{ covers_fullscreen = true, name = "mosaic" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.focus = 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                MoClose = { { g.Back } },
                MoHome = { { "Home" } },
                MoUp = { { "Up" }, event = "MoMove", args = "n" },
                MoDown = { { "Down" }, event = "MoMove", args = "s" },
                MoLeft = { { "Left" }, event = "MoMove", args = "w" },
                MoRight = { { "Right" }, event = "MoMove", args = "e" },
                MoPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { MoTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        local g = self:game()
        self.lines = {}
        if self.room then
            self.lines = { #self.room.players < 2 and _("Waiting for someone to join. You begin once they have.") or "" }
        elseif g.over then self.lines = { Screen_.overText(g) }
        elseif g.round == 1 and #g.players[1].floor == 0 and g.players[1].rows[1].count == 0 then
            self.lines = { _("Take every tile of one kind from a tray or from the middle, then choose one of your rows for them.") }
        end
        self:build()
    end

    --- The game drawn: on your own, the kept one; in a room, the hub's, with you first.
    function Page:game()
        if self.room then return Room().view(self.room), nil end
        local m, g = M().state(self.plugin)
        return g, m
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

    --- What can be pressed, from the game as it stands: self.items = { { x,
    --- y, w, h, group, src = { from, kind } | row = 0..5 | button = "rules"
    --- | "new" } }; self.order = the ones the keys go over just now.
    function Page:build()
        local Mo = M()
        local g = self:game()
        local L = self.L
        local items = {}
        local mine_turn = not g.over and g.turn == Mo.YOU and (not self.room or Room().myTurn(self.room))
        -- the trays' tiles: one item per tile; a kind's first is the one the keys stop at
        for i, tray in ipairs(L.trays) do
            local seen = {}
            for k, kind in ipairs(g.trays[i] or {}) do
                items[#items + 1] = { x = tray.x + L.pad + ((k - 1) % 2) * (L.tile + L.pad), y = tray.y + L.pad + math.floor((k - 1) / 2) * (L.tile + L.pad),
                    w = L.tile, h = L.tile, group = 1, src = { from = i, kind = kind }, first = not seen[kind], tile = kind }
                seen[kind] = true
            end
        end
        -- the middle: the marker, then a pile of each kind
        local mx = L.middle.x + L.pad
        self.marker_at = nil
        if g.marker then
            self.marker_at = { x = mx, y = L.middle.y + L.pad }
            mx = mx + L.tile + S(14)
        end
        for kind = 1, Mo.KINDS do
            if g.middle[kind] > 0 then
                items[#items + 1] = { x = mx, y = L.middle.y + L.pad, w = L.tile + S(34), h = L.tile, group = 2,
                    src = { from = 0, kind = kind }, first = true, tile = kind, pile = g.middle[kind] }
                mx = mx + L.tile + S(40)
            end
        end
        -- your rows and your floor
        local pl = g.players[1]
        for row = 1, 5 do
            items[#items + 1] = { x = L.mine.x, y = L.mine.y + (row - 1) * L.cell, w = L.cell * 5, h = L.cell, group = 3, row = row }
        end
        items[#items + 1] = { x = L.mine.floor.x, y = L.mine.floor.y, w = L.mine.floor_w, h = L.tile, group = 3, row = 0 }
        items[#items + 1] = { x = L.buttons.rules.x, y = L.buttons.rules.y, w = L.buttons.rules.w, h = L.buttons.rules.h, group = 4, button = "rules" }
        items[#items + 1] = { x = L.buttons.new.x, y = L.buttons.new.y, w = L.buttons.new.w, h = L.buttons.new.h, group = 4, button = "new" }
        self.items = items
        if self.sel and (not mine_turn or Mo.count(g, self.sel.from, self.sel.kind) == 0) then self.sel = nil end
        local order = {}
        for i, it in ipairs(items) do
            if self.sel then
                if it.row and Mo.fits(pl, self.sel.kind, it.row) then order[#order + 1] = i end
            elseif (it.src and it.first and mine_turn) or it.button then
                order[#order + 1] = i
            end
        end
        self.order = order
        if self.focus > #order then self.focus = #order end
        if self.focus < 1 then self.focus = 1 end
    end

    function Page:focused()
        return self.items[self.order[self.focus] or 0]
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local Mo = M()
        local g, m = self:game()
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        local thin = math.max(1, S(1))
        bb:paintRect(x, y, W, H, white)
        -- the banner and the X
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("MOSAIC"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local banner = m and T(_("Round %1 · game %2 · won %3"), g.round or 1, m.played or 1, m.wins or 0)
            or T(_("Round %1 · with %2"), g.round or 1, HG().name(Room().other(self.room)))
        local games = self:text(banner, Font:getFace("smallinfofont", 12), W - S(170), white)
        games:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - games:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            self.close = { x = W - L.margin - d, y = math.floor((L.banner_h - d) / 2), d = d }
            local cx, cy, r = x + self.close.x + math.floor(d / 2), y + self.close.y + math.floor(d / 2), math.floor(d / 2)
            fillDisc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
        end
        -- the trays and the middle
        for _i, tray in ipairs(L.trays) do
            bb:paintRoundedRect(x + tray.x + S(2), y + tray.y + S(2), tray.w, tray.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + tray.x, y + tray.y, tray.w, tray.h, shade(0.12), S(8))
            bb:paintBorder(x + tray.x, y + tray.y, tray.w, tray.h, thin, black, S(8))
        end
        bb:paintRoundedRect(x + L.middle.x, y + L.middle.y, L.middle.w, L.middle.h, shade(0.06), S(8))
        bb:paintBorder(x + L.middle.x, y + L.middle.y, L.middle.w, L.middle.h, thin, shade(0.6), S(8))
        local small_face = Font:getFace("smallinfofont", 12)
        local count_face = Font:getFace("smallinfofontbold", 14)
        if self.marker_at then drawTile(bb, x + self.marker_at.x, y + self.marker_at.y, L.tile, 0) end
        local any_middle = g.marker
        local focus = self.keys and self:focused() or nil
        for _i, it in ipairs(self.items) do
            if it.src then
                drawTile(bb, x + it.x, y + it.y, L.tile, it.tile)
                if it.pile then
                    any_middle = true
                    local n = self:text("×" .. it.pile, count_face)
                    n:paintTo(bb, x + it.x + L.tile + S(4), y + it.y + math.floor((L.tile - n:getSize().h) / 2))
                end
                local chosen = self.sel and self.sel.from == it.src.from and self.sel.kind == it.src.kind
                local under = focus and focus.src and focus.src.from == it.src.from and focus.src.kind == it.src.kind
                if chosen or under then
                    local b = math.max(3, S(3))
                    bb:paintBorder(x + it.x - b, y + it.y - b, L.tile + b * 2, L.tile + b * 2, b, chosen and black or shade(0.65))
                end
            end
        end
        if not any_middle then
            local e = self:text(_("The middle of the table: tiles left behind on a tray come here."), small_face, L.middle.w - S(20), shade(0.6))
            e:paintTo(bb, x + L.middle.x + S(10), y + L.middle.y + math.floor((L.middle.h - e:getSize().h) / 2))
        end
        -- a board: its rows (filled from the wall's side), its wall, its floor
        local function board(pl, at, c, floor, mine)
            for row = 1, 5 do
                local r = pl.rows[row]
                for k = 1, row do
                    local cx, cy = x + at.x + (5 - k) * c, y + at.y + (row - 1) * c
                    if k <= r.count then
                        drawTile(bb, cx, cy, c, r.kind)
                    else
                        bb:paintBorder(cx + 1, cy + 1, c - 2, c - 2, thin, shade(0.45))
                    end
                end
                for col = 1, 5 do
                    local cx, cy = x + at.wall_x + (col - 1) * c, y + at.y + (row - 1) * c
                    bb:paintRect(cx, cy, c, c, shade(0.08))
                    bb:paintBorder(cx, cy, c + thin, c + thin, thin, shade(0.5))
                    drawTile(bb, cx, cy, c, Mo.kindAt(row, col), not Mo.walled(pl, row, col))
                end
            end
            bb:paintBorder(x + at.wall_x, y + at.y, c * 5 + thin, c * 5 + thin, math.max(2, S(2)), black)
            local fc = floor.cell
            local cost_face = Font:getFace("smallinfofont", sizeFor(fc * 0.34))
            for i = 1, #Mo.FLOOR do
                local fx, fy = x + floor.x + (i - 1) * (fc + (mine and S(4) or 1)), y + floor.y
                if pl.floor[i] then
                    drawTile(bb, fx, fy, fc, pl.floor[i])
                else
                    bb:paintBorder(fx + 1, fy + 1, fc - 2, fc - 2, thin, shade(0.45))
                    if mine or fc >= S(18) then
                        local cost = self:text("−" .. Mo.FLOOR[i], cost_face, nil, shade(0.6))
                        cost:paintTo(bb, fx + math.floor((fc - cost:getSize().w) / 2), fy + math.floor((fc - cost:getSize().h) / 2))
                    end
                end
            end
        end
        local label_face = Font:getFace("smallinfofontbold", 13)
        local their = g.players[2]
        local their_name = self.room and HG().name(Room().other(self.room)):upper() or _("THE COMPUTER")
        local tl = self:text(T(_("%1 · %2 points"), their_name, their.score) .. (self.room and not g.over and g.turn == 2 and #self.room.players > 1 and (" · " .. _("their turn")) or ""), label_face, W - L.margin * 2)
        tl:paintTo(bb, x + L.theirs.label.x, y + L.theirs.label.y)
        local fl = self:text(self.room and _("their floor") or _("its floor"), small_face, nil, shade(0.6))
        fl:paintTo(bb, x + L.theirs.floor.x, y + L.theirs.floor.y - fl:getSize().h - S(2))
        board(their, L.theirs, L.small, L.theirs.floor, false)
        local mine = g.players[1]
        local turn = (g.over or g.turn ~= Mo.YOU or (self.room and #self.room.players < 2)) and "" or (" · " .. _("your turn"))
        local ml = self:text(T(_("YOU · %1 points"), mine.score) .. turn, label_face, W - L.margin * 2)
        ml:paintTo(bb, x + L.mine.label.x, y + L.mine.label.y)
        board(mine, L.mine, L.cell, L.mine.floor, true)
        local floor_label = self:text(_("your floor"), small_face, nil, shade(0.6))
        floor_label:paintTo(bb, x + L.mine.floor.x + 7 * (L.tile + S(4)) + S(6), y + L.mine.floor.y + math.floor((L.tile - floor_label:getSize().h) / 2))
        -- the rows that can take the tiles chosen: a mark at their left; the keys' row: a frame
        if self.sel then
            for _i, it in ipairs(self.items) do
                if it.row and Mo.fits(mine, self.sel.kind, it.row) then
                    local r = math.max(3, math.floor(L.cell / 9))
                    fillDisc(bb, x + it.x - r - S(3), y + it.y + math.floor(it.h / 2), r, black)
                    if focus == it then
                        bb:paintBorder(x + it.x - S(2), y + it.y - S(1), it.w + S(4), it.h + S(2), math.max(3, S(3)), black)
                    end
                end
            end
        end
        -- what just happened
        local note = table.concat(self.lines, "\n")
        if self.note and self.note ~= "" then note = self.note .. (note ~= "" and "\n" or "") .. note end
        if note ~= "" then
            local box = TextBoxWidget:new{ text = note, face = Font:getFace("smallinfofont", 13), width = L.notes.w, height = L.notes.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.notes.x, y + L.notes.y)
        end
        -- the buttons
        local function button(t, label, focused)
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if focused then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(label, Font:getFace("smallinfofontbold", 14), t.w - S(16), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        button(L.buttons.rules, _("Rules"), focus ~= nil and focus.button == "rules")
        button(L.buttons.new, self.room and _("Leave") or _("New game"), focus ~= nil and focus.button == "new")
        if self.keys then
            local hint = self:text(self.sel and _("Up, Down: a row · Press: lay them · Back: put them back") or _("5-way: move · Press: take · Back: close"),
                Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    --- Choose the tiles to take (again: put them back).
    function Page:choose(src)
        local Mo = M()
        local g = self:game()
        if g.over then
            self.note = self.room and _("The game is over.") or _("The game is over. New game starts another.")
            return self:redraw()
        end
        if self.sel and self.sel.from == src.from and self.sel.kind == src.kind then
            self.sel = nil
        else
            self.sel = { from = src.from, kind = src.kind }
        end
        self.note = self.sel and T(_("%1 %2: now one of your rows, or your floor."), Mo.count(g, src.from, src.kind), Screen_.kindName(src.kind)) or ""
        self.focus = 1
        self:build()
        return self:redraw()
    end

    --- Lay the chosen tiles on a row (0: the floor); the computer answers.
    function Page:lay(row)
        local Mo = M()
        local g = self:game()
        if self.room and self.sel then
            local sel = self.sel
            local r = g.players[1].rows[row]
            if row > 0 and not Mo.fits(g.players[1], sel.kind, row) then
                if r and r.count >= row then self.note = _("That row is full.")
                elseif r and r.count > 0 and r.kind ~= sel.kind then self.note = _("That row holds another kind.")
                else self.note = _("Your wall already has that kind in that row.") end
                return self:redraw()
            end
            self.sel = nil
            self.note = _("Laying…")
            self:build()
            self:redraw()
            Room().lay(self.plugin, self.room, sel.from, sel.kind, row, function(note)
                if self.closed then return end
                if note then self.note = note end
                self:fetch()
                self:build()
                self:redraw()
            end)
            return true
        end
        if not self.sel then
            self.note = g.over and _("The game is over. New game starts another.") or _("First take tiles from a tray or from the middle.")
            return self:redraw()
        end
        local out, why = Mo.play(self.plugin, self.sel.from, self.sel.kind, row)
        if not out then
            if why == "doesn't fit" then
                local r = g.players[1].rows[row]
                if r and r.count >= row then self.note = _("That row is full.")
                elseif r and r.count > 0 and r.kind ~= self.sel.kind then self.note = _("That row holds another kind.")
                else self.note = _("Your wall already has that kind in that row.") end
            else
                self.note = ""
            end
            return self:redraw()
        end
        self.sel = nil
        self.note = ""
        self.lines = Screen_.describe(out, g)
        self.focus = 1
        self:build()
        self:redraw(out.scored)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    -- (the game's news straight away, not waiting for the watcher's next answer)
    function Page:fetch()
        if not self.room then return end
        Room().fetch(self.plugin, self.room, function(data) if data then self:news(data) end end)
    end

    --- The hub's news for the game: the other's moves (and yours, back), who joined, a round scored, the end.
    function Page:news(data)
        if not self.room or self.closed then return end
        local lines, loud = Room().take(self.plugin, self.room, data)
        if #lines > 0 then
            if self.note == _("Laying…") then self.note = "" end
            local from = math.max(1, #lines - 3)
            self.lines = {}
            for i = from, #lines do self.lines[#self.lines + 1] = lines[i] end
        end
        self:build()
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (the end: Play again, or another game with the same people: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "mosaic", Room().view(self.room).over, data)
    end

    --- Leave a game with someone: keep it for later, or give up.
    function Page:leave()
        if Room().view(self.room).over or #self.room.players < 2 then return self:onMoClose(true) end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onMoClose(true) end } },
            { { text = _("Give up"), callback = function()
                UIManager:close(dialog)
                Room().resign(self.plugin, self.room, function(note)
                    if self.closed then return end
                    if note and note ~= "" then self.note = note; return self:redraw() end
                    self:fetch()
                end)
            end } },
            { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
        } }
        UIManager:show(dialog)
        return true
    end

    function Page:newGame(asked)
        if self.room then
            -- (a finished game with people: Play again, or another game with them)
            if self.again then return require("gzreader_gameagain").ask(self) end
            return self:leave()
        end
        if not asked then
            -- (on a device joined to a hub: on your own again, or with someone on the hub?)
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "mosaic", self, function() self:newGame(true) end)
            return true
        end
        local opening = select(3, M().deal(self.plugin))
        self.sel, self.note, self.focus = nil, "", 1
        self.lines = { #opening == 0 and _("A new game. You begin.") or _("A new game. The computer began.") }
        for _i, mv in ipairs(opening) do self.lines[#self.lines + 1] = Screen_.moveText(mv) end
        self:build()
        return self:redraw(true)
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Mosaic: the rules"), text = Screen_.rules(), justified = false })
        return true
    end

    function Page:run(it)
        if not it then return true end
        if it.src then return self:choose(it.src) end
        if it.row then return self:lay(it.row) end
        if it.button == "rules" then return self:rules() end
        if it.button == "new" then return self:newGame() end
        return true
    end

    function Page:at_(px, py)
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        local slack = S(4)
        for _i, it in ipairs(self.items) do
            if px >= it.x - slack and px < it.x + it.w + slack and py >= it.y - (it.row and 0 or slack) and py < it.y + it.h + (it.row and 0 or slack) then return it end
        end
    end

    function Page:onMoTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onMoClose() end
        return self:run(what)
    end

    function Page:onMoMove(side)
        local n = #self.order
        if n == 0 then return true end
        local f = self.focus
        if self.sel then
            if side == "n" then f = f > 1 and f - 1 or n elseif side == "s" then f = f < n and f + 1 or 1
            elseif side == "w" then return self:choose(self.sel) end
        elseif side == "e" then f = f < n and f + 1 or 1
        elseif side == "w" then f = f > 1 and f - 1 or n
        else
            -- to the first of the next group up or down (trays, the middle, the buttons)
            local cur = self.items[self.order[f]].group
            local step = side == "s" and 1 or -1
            local k = f
            for _i = 1, n do
                k = k + step
                if k < 1 then k = n elseif k > n then k = 1 end
                if self.items[self.order[k]].group ~= cur then break end
            end
            local group = self.items[self.order[k]].group
            while k > 1 and self.items[self.order[k - 1]].group == group do k = k - 1 end
            f = k
        end
        if f ~= self.focus then
            self.focus = f
            self:redraw()
        end
        return true
    end

    function Page:onMoPress() return self:run(self:focused()) end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onMoHome() return require("gzreader_tabs").goHome(self) end

    function Page:onMoClose(really)
        if self.sel and self.keys and really ~= true then return self:choose(self.sel) end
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

--- Open the mosaic table. opts.on_close: called when it closes (the board draws itself again); opts.room: a game
--- with someone on the hub (gzreader_mosaicroom.lua).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local room = opts and opts.room
    if room then Room().reset(room) end -- (the game played again from its first event)
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, room = room }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    if room then
        self.watcher = HG().watch(plugin, room.id, 0, function(data) self:news(data) end)
        if require("gzreader_async").sync then self.watcher:tick(0) end
    end
    require("gzreader_log").info("game board: mosaic opened", room and ("(game " .. room.id .. ")") or "")
    return self
end

return Screen_
