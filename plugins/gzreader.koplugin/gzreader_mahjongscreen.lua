--[[--
The mahjong table: the game board's Mahjong (gzreader_mahjong.lua), drawn.

The layout's tiles stacked as a little 3D heap: each layer a step up and
to the left of the one under it, every tile with a dark edge below and
to its right. Tiles that can't be taken yet are a shade darker than free
ones. Under the heap: what just happened, then five buttons: Hint, Undo,
Shuffle, New game, Rules.

- Touch: tap a free tile, then the tile that matches it. Tap it again to
  let it go. The X closes.
- Keys: the 5-way goes from free tile to free tile (and Down past the
  lowest, to the buttons), Press picks. Back closes.

Faces: dots and bamboo drawn as dots and sticks; characters, winds and
dragons in their Chinese characters with a small number or letter in the
corner (E S W N for the winds); flowers and seasons drawn, numbered 1-4.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function M() return require("gzreader_mahjong") end
local function fillDisc(...) return require("gzreader_gamecolour").disc(...) end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

function Screen_.rules()
    return table.concat({
        _("Mahjong here is the one-player game: clear the table by taking the tiles off in matching pairs."),
        _("A FREE TILE. You can only take a tile that's free: nothing lies on top of it, and its left side or its right side is open (no tile beside it on that side, at its own height). Tiles that aren't free yet are a little darker."),
        _("A PAIR. Tap one free tile, then another that matches it: both come off. Every tile matches the others with the same face. Any flower matches any other flower, and any season any other season."),
        _("STUCK? Hint shows a pair you can take. Undo puts the last pair back. Shuffle mixes up the tiles that are left, so that they can all still be cleared."),
        _("Every new game can be cleared. Pyramid and Towers take turns."),
    }, "\n\n")
end

---------------------------------------------------------------- a tile's face

-- This small subset travels with plugin-only updates as well as full installs.
local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
-- Font:getFace resolves relative paths from ./fonts.
Screen_.TILE_FONT = (here:match("^/") and here or "../" .. here) .. "/fonts/Mahjong.otf"
local NUMERALS = { "一", "二", "三", "四", "五", "六", "七", "八", "九" }
local WINDS = { { "東", "E" }, { "南", "S" }, { "西", "W" }, { "北", "N" } }
local DRAGONS = { "中", "發" }

--- Where the dots go for 1-9, in a 3 × 3 grid (col, row: 0-2; a half for between).
local DOTS = {
    { { 1, 1 } },
    { { 1, 0 }, { 1, 2 } },
    { { 0, 0 }, { 1, 1 }, { 2, 2 } },
    { { 0, 0 }, { 2, 0 }, { 0, 2 }, { 2, 2 } },
    { { 0, 0 }, { 2, 0 }, { 1, 1 }, { 0, 2 }, { 2, 2 } },
    { { 0, 0 }, { 2, 0 }, { 0, 1 }, { 2, 1 }, { 0, 2 }, { 2, 2 } },
    { { 0, 0 }, { 1, 0.5 }, { 2, 1 }, { 0, 1.6 }, { 2, 1.6 }, { 0, 2.3 }, { 2, 2.3 } },
    { { 0, 0 }, { 2, 0 }, { 0, 0.75 }, { 2, 0.75 }, { 0, 1.5 }, { 2, 1.5 }, { 0, 2.25 }, { 2, 2.25 } },
    { { 0, 0 }, { 1, 0 }, { 2, 0 }, { 0, 1 }, { 1, 1 }, { 2, 1 }, { 0, 2 }, { 1, 2 }, { 2, 2 } },
}
Screen_.DOTS = DOTS

--- A tile's face in the box w × h (its border and colour aside). `text(str,
--- size_px, bold)` makes a text widget to paint.
function Screen_.drawFace(bb, x, y, w, h, t, text)
    local GC = require("gzreader_gamecolour")
    local pad = math.max(2, math.floor(w * 0.12))
    local iw, ih = w - pad * 2, h - pad * 2
    local function centred(wd, cx, cy)
        local sz = wd:getSize()
        wd:paintTo(bb, cx - math.floor(sz.w / 2), cy - math.floor(sz.h / 2))
    end
    local function corner(str)
        if w < 26 then return end
        local wd = text(str, math.max(7, math.floor(h * 0.17)), true)
        wd:paintTo(bb, x + math.max(2, math.floor(pad / 2)), y + math.max(1, math.floor(pad / 3)))
    end
    if t.s == "dots" then
        local spots = DOTS[t.n] or DOTS[1]
        local r = math.max(2, math.floor(math.min(iw, ih) * (t.n == 1 and 0.32 or (t.n >= 7 and 0.11 or 0.14))))
        local colours = { GC.BLUE, GC.GREEN, GC.RED }
        for k, p in ipairs(spots) do
            local cx = x + pad + math.floor(iw * (p[1] + 0.5) / 3)
            local cy = y + pad + math.floor(ih * (p[2] + 0.5) / 3)
            if t.n >= 7 then cy = y + pad + math.floor(ih * (p[2] + 0.4) / 3) end
            GC.circle(bb, cx, cy, r, colours[(k + t.n) % 3 + 1], black)
            fillDisc(bb, cx, cy, math.max(1, math.floor(r * 0.45)), white)
            if r >= 4 then fillDisc(bb, cx, cy, math.max(1, math.floor(r * 0.2)), black) end
        end
    elseif t.s == "bamboo" then
        -- sticks: up to 3 a row, in as many rows as it takes
        local per = t.n <= 4 and 2 or 3
        if t.n == 1 then per = 1 end
        local rows = math.ceil(t.n / per)
        local sw = math.max(2, math.floor(iw / (per * 2.2)))
        local sh = math.floor(ih / rows) - math.max(2, math.floor(ih * 0.06))
        for k = 0, t.n - 1 do
            local row, col = math.floor(k / per), k % per
            local in_row = math.min(per, t.n - row * per)
            local cx = x + pad + math.floor(iw * (col + 0.5 + (per - in_row) / 2) / per)
            local sy = y + pad + row * math.floor(ih / rows)
            local hue = (t.n == 1 or (k % 2 == 0)) and GC.GREEN or GC.RED
            if t.n == 1 then sw, sh = math.max(3, math.floor(iw * 0.22)), ih end
            GC.rect(bb, cx - math.floor(sw / 2), sy, sw, sh, hue, shade(0.55))
            bb:paintBorder(cx - math.floor(sw / 2), sy, sw, sh, 1, black)
            -- (the stick's knots)
            bb:paintRect(cx - math.floor(sw / 2), sy + math.floor(sh / 2), sw, math.max(1, math.floor(sh / 10)), black)
        end
    elseif t.s == "chars" then
        corner(tostring(t.n))
        local size = math.floor(math.min(iw, ih / 2) * 0.95)
        centred(text(NUMERALS[t.n] or "", size), x + math.floor(w / 2), y + pad + math.floor(ih * 0.27))
        centred(text("萬", size), x + math.floor(w / 2), y + pad + math.floor(ih * 0.74))
    elseif t.s == "wind" then
        local wind = WINDS[t.n] or WINDS[1]
        corner(wind[2])
        centred(text(wind[1], math.floor(math.min(iw, ih) * 0.85)), x + math.floor(w / 2), y + math.floor(h / 2) + math.floor(pad / 2))
    elseif t.s == "dragon" then
        if t.n == 3 then
            -- the white dragon: an empty frame
            bb:paintBorder(x + pad, y + pad, iw, ih, math.max(2, math.floor(w * 0.07)), shade(0.6), math.floor(w * 0.08))
        else
            corner(t.n == 1 and "R" or "G")
            centred(text(DRAGONS[t.n], math.floor(math.min(iw, ih) * 0.85)), x + math.floor(w / 2), y + math.floor(h / 2) + math.floor(pad / 2))
        end
    elseif t.s == "flower" then
        corner(tostring(t.n or 1))
        local cx, cy = x + math.floor(w / 2), y + math.floor(h * 0.55)
        local r = math.max(2, math.floor(math.min(iw, ih) * 0.17))
        for k = 0, 4 do
            local a = k * 2 * math.pi / 5 - math.pi / 2
            local px, py = cx + math.floor(math.cos(a) * r * 1.4), cy + math.floor(math.sin(a) * r * 1.4)
            GC.circle(bb, px, py, r, GC.ROSE, black)
            fillDisc(bb, px, py, math.max(1, r - math.max(1, math.floor(r / 4))), white)
            GC.circle(bb, px, py, math.max(1, r - math.max(2, math.floor(r / 3))), GC.ROSE, nil)
        end
        GC.circle(bb, cx, cy, math.max(2, math.floor(r * 0.8)), GC.GOLD, black)
    elseif t.s == "season" then
        corner(tostring(t.n or 1))
        local cx, cy = x + math.floor(w / 2), y + math.floor(h * 0.55)
        local r = math.max(3, math.floor(math.min(iw, ih) * 0.22))
        for k = 0, 7 do
            local a = k * math.pi / 4
            for d = r + math.max(2, math.floor(r * 0.25)), math.floor(r * 1.7) do
                bb:paintRect(cx + math.floor(math.cos(a) * d), cy + math.floor(math.sin(a) * d), 2, 2, black)
            end
        end
        GC.circle(bb, cx, cy, r, GC.ORANGE, black)
        fillDisc(bb, cx, cy, math.max(1, r - math.max(2, math.floor(r / 4))), white)
        GC.circle(bb, cx, cy, math.max(1, r - math.max(3, math.floor(r / 3))), GC.ORANGE, shade(0.3))
    end
end

---------------------------------------------------------------- where everything is

--- The heap's tile size and where its layers sit, for a w × h screen:
--- { tw, th, depth, ox, oy (the board's top left: layer 0's tile 0,0), area,
--- notes, buttons = { id = { x, y, w, h } }, order (the buttons' ids) }.
function Screen_.layout(w, h, px, keys, layout)
    local Mj = M()
    local cols, rows, layers = Mj.size(layout)
    local margin, gap = px(12), px(8)
    local banner_h = px(40)
    local button_h = px(42)
    local hint_h = keys and px(18) or 0
    local notes_h = px(44)
    local top = banner_h + gap
    local bottom = h - margin - hint_h - button_h - gap - notes_h - gap
    local aw, ah = w - margin * 2, bottom - top
    -- a tile 3 wide by 4 high, with its step up a layer about a tenth of its width
    local tw = math.floor(aw / (cols + layers * 0.12 + 0.12))
    local th = math.floor(tw * 4 / 3)
    if th * (rows + layers * 0.09 + 0.09) > ah then
        th = math.floor(ah / (rows + layers * 0.09 + 0.09))
        tw = math.floor(th * 3 / 4)
    end
    local depth = math.max(2, math.floor(tw * 0.12))
    local bw = tw * cols + depth * (layers + 1)
    local bh = th * rows + depth * (layers + 1)
    local L = { margin = margin, gap = gap, banner_h = banner_h, tw = tw, th = th, depth = depth }
    L.area = { x = math.floor((w - bw) / 2), y = top + math.floor((ah - bh) / 2), w = bw, h = bh }
    -- (layer z is drawn z steps up and to the left of layer 0)
    L.ox = L.area.x + depth * layers
    L.oy = L.area.y + depth * layers
    L.notes = { x = margin, y = bottom + gap, w = w - margin * 2, h = notes_h }
    L.order = { "hint", "undo", "shuffle", "new", "rules" }
    L.buttons = {}
    local by = h - margin - hint_h - button_h
    local n = #L.order
    local bwid = math.floor((w - margin * 2 - gap * (n - 1)) / n)
    for i, id in ipairs(L.order) do
        L.buttons[id] = { x = margin + (i - 1) * (bwid + gap), y = by, w = bwid, h = button_h }
    end
    L.hint_y = h - margin - hint_h + px(2)
    return L
end

--- Where tile t is drawn: x, y (its face's top left).
function Screen_.tileAt(L, t)
    return L.ox + t.x * L.tw - t.z * L.depth, L.oy + t.y * L.th - t.z * L.depth
end

--- The tile at a point (the one on top): its index, or nil.
function Screen_.tileUnder(L, tiles, px, py)
    local best, best_z
    for i, t in ipairs(tiles) do
        if not t.gone then
            local tx, ty = Screen_.tileAt(L, t)
            if px >= tx and px < tx + L.tw and py >= ty and py < ty + L.th and (not best_z or t.z > best_z) then
                best, best_z = i, t.z
            end
        end
    end
    return best
end

--- From tile `from` in direction side ("n" "s" "e" "w"), the nearest of `free`: an index, or nil.
function Screen_.nearest(tiles, free, from, side)
    local a = tiles[from]
    if not a then return free[1] end
    local ax, ay = a.x - a.z * 0.12, a.y - a.z * 0.12
    local best, best_d
    for _i, i in ipairs(free) do
        if i ~= from then
            local b = tiles[i]
            local dx, dy = (b.x - b.z * 0.12) - ax, (b.y - b.z * 0.12) - ay
            local ok
            if side == "e" then ok = dx > 0.3 elseif side == "w" then ok = dx < -0.3
            elseif side == "s" then ok = dy > 0.3 else ok = dy < -0.3 end
            if ok then
                local along = (side == "e" or side == "w") and math.abs(dx) or math.abs(dy)
                local across = (side == "e" or side == "w") and math.abs(dy) or math.abs(dx)
                local d = along + across * 2.5
                if not best_d or d < best_d then best, best_d = i, d end
            end
        end
    end
    return best
end

---------------------------------------------------------------- the page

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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "mahjong" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                MjClose = { { g.Back } },
                MjHome = { { "Home" } },
                MjUp = { { "Up" }, event = "MjMove", args = "n" },
                MjDown = { { "Down" }, event = "MjMove", args = "s" },
                MjLeft = { { "Left" }, event = "MjMove", args = "w" },
                MjRight = { { "Right" }, event = "MjMove", args = "e" },
                MjPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { MjTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self:relayout()
        local g = select(2, self:state())
        self.note = M().begun(g) and "" or (self.touch and _("Tap a free tile, then the one that matches it.")
            or _("Choose a free tile and press, then the one that matches it."))
    end

    --- The kept game and its game: the board's own, or a challenge's (self.challenge: gzreader_challenge.lua).
    function Page:state()
        if self.challenge then return self.challenge, self.challenge.game end
        return M().state(self.plugin)
    end

    --- Take a pair: the board's game (Mahjong.play) or a challenge's (its time to the hub once it's clear).
    function Page:take(a, b)
        if not self.challenge then return M().play(self.plugin, a, b) end
        local g = self.challenge.game
        g.began = g.began or os.time()
        local ok, why = M().take(g, a, b)
        if not ok then return nil, why end
        if self.plugin.saveSoon then self.plugin:saveSoon() else self.plugin:save() end
        if g.over then pcall(function() require("gzreader_challenge").mahjongDone(self.plugin, self.challenge.id, g) end) end
        return { over = g.over }
    end

    function Page:relayout()
        local g = select(2, self:state())
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys, M().layout(g.layout))
        self.selected, self.hinted = nil, nil
        self.focus = nil
    end

    function Page:freeWidgets()
        for _i, w in ipairs(self.widgets) do if w.free then w:free() end end
        self.widgets = {}
        self.glyphs = {}
    end

    function Page:text(str, f, max_w, colour)
        local w = TextWidget:new{ text = str, face = f, max_width = max_w, fgcolor = colour }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    --- A glyph for a face, `px` tall (kept while the page is drawn).
    function Page:glyph(str, px, bold)
        self.glyphs = self.glyphs or {}
        local k = str .. ":" .. px .. (bold and "b" or "")
        if not self.glyphs[k] then
            local ok, f = pcall(Font.getFace, Font, bold and "smallinfofontbold" or Screen_.TILE_FONT, sizeFor(px))
            if not ok or not f then f = Font:getFace("cfont", sizeFor(px)) end
            self.glyphs[k] = self:text(str, f)
        end
        return self.glyphs[k]
    end

    --- The keys' places: the free tiles, then the buttons.
    function Page:focused()
        local f = self.focus
        if f and f.tile then
            local g = select(2, self:state())
            if not M().free(g.tiles, f.tile) then f = nil end
        end
        if not f then
            local g = select(2, self:state())
            local free = M().freeTiles(g.tiles)
            f = free[1] and { tile = free[1] } or { button = "new" }
            self.focus = f
        end
        return f
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local Mj = M()
        local m, g = self:state()
        local L = self.L
        local W = self.dimen.w
        bb:paintRect(x, y, W, self.dimen.h, white)
        -- the banner and the X
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("MAHJONG"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local left = Mj.left(g.tiles)
        local said = self.challenge and T(_("Challenge · %1 · %2 tiles left"), Mj.layoutName(g.layout), left)
            or T(_("%1 · %2 tiles left · cleared %3"), Mj.layoutName(g.layout), left, m.wins or 0)
        local sub = self:text(said,
            Font:getFace("smallinfofont", 12), W - S(120) - title:getSize().w, white)
        sub:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - sub:getSize().h) / 2))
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
        -- the heap: layer by layer, each from the back row to the front, left to right (a tile's edge goes under its neighbours, showing only at the heap's sides)
        local list = {}
        for i, t in ipairs(g.tiles) do if not t.gone then list[#list + 1] = i end end
        table.sort(list, function(a, b)
            local ta, tb = g.tiles[a], g.tiles[b]
            if ta.z ~= tb.z then return ta.z < tb.z end
            if ta.y ~= tb.y then return ta.y < tb.y end
            return ta.x < tb.x
        end)
        local free = {}
        for _i, i in ipairs(Mj.freeTiles(g.tiles)) do free[i] = true end
        local focus = self.keys and self:focused() or nil
        local tw, th, dp = L.tw, L.th, L.depth
        local r = math.max(2, math.floor(tw / 8))
        local thin = math.max(1, S(1))
        local function textFn(str, px_, bold) return self:glyph(str, px_, bold) end
        for _i, i in ipairs(list) do
            local t = g.tiles[i]
            local tx, ty = Screen_.tileAt(L, t)
            tx, ty = x + tx, y + ty
            -- its edge (the tile's thickness), then its face
            bb:paintRoundedRect(tx + dp, ty + dp, tw, th, shade(0.6), r)
            bb:paintRoundedRect(tx + math.floor(dp / 2), ty + math.floor(dp / 2), tw, th, shade(0.35), r)
            local marked = (self.selected == i) or (self.hinted and (self.hinted[1] == i or self.hinted[2] == i))
            bb:paintRoundedRect(tx, ty, tw, th, marked and shade(0.25) or (free[i] and white or shade(0.13)), r)
            bb:paintBorder(tx, ty, tw, th, thin, black, r)
            Screen_.drawFace(bb, tx, ty, tw, th, t, textFn)
            if marked then
                bb:paintBorder(tx, ty, tw, th, math.max(3, math.floor(tw / 12)), black, r)
            end
            if focus and focus.tile == i then
                bb:paintBorder(tx - S(3), ty - S(3), tw + S(6), th + S(6), math.max(2, S(2)), black, r)
                bb:paintBorder(tx + S(2), ty + S(2), tw - S(4), th - S(4), thin, black, r)
            end
        end
        -- what just happened
        if self.note and self.note ~= "" then
            local box = TextBoxWidget:new{ text = self.note, face = Font:getFace("smallinfofont", 13), width = L.notes.w, height = L.notes.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.notes.x, y + L.notes.y)
        end
        -- the buttons
        local labels = { hint = _("Hint"), undo = _("Undo"), shuffle = _("Shuffle"), new = _("New game"), rules = _("Rules") }
        for _i, id in ipairs(L.order) do
            local b = L.buttons[id]
            bb:paintRoundedRect(x + b.x + S(2), y + b.y + S(2), b.w, b.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + b.x, y + b.y, b.w, b.h, black, S(8))
            if focus and focus.button == id then bb:paintBorder(x + b.x + S(4), y + b.y + S(4), b.w - S(8), b.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(labels[id], Font:getFace("smallinfofontbold", 14), b.w - S(10), white)
            l:paintTo(bb, x + b.x + math.floor((b.w - l:getSize().w) / 2), y + b.y + math.floor((b.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(_("5-way: a free tile · Press: pick it · Down: the buttons · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    --- A tile picked (tapped, or Press on it).
    function Page:pick(i)
        local Mj = M()
        local g = select(2, self:state())
        if g.over then
            self.note = _("The table is clear. New game deals another.")
            return self:redraw()
        end
        self.hinted = nil
        if not Mj.free(g.tiles, i) then
            self.note = _("That tile isn't free yet: a tile is on it, or there are tiles on both its sides.")
            return self:redraw()
        end
        if not self.selected then
            self.selected = i
            self.note = ""
            return self:redraw()
        end
        if self.selected == i then
            self.selected = nil
            self.note = ""
            return self:redraw()
        end
        local a = self.selected
        local out, why = self:take(a, i)
        if not out then
            if why == "different" then
                -- (the new one picked instead)
                self.selected = i
                self.note = _("Those two don't match.")
            else
                self.selected = nil
                self.note = ""
            end
            return self:redraw()
        end
        self.selected = nil
        if out.over then
            self.note = self.challenge and _("The table is clear! Your time goes to the hub.") or _("The table is clear. Well done!")
        elseif Mj.stuck(g) then
            self.note = Mj.clearable(g.tiles) and _("No pairs to take. Shuffle mixes up the tiles left.")
                or _("No pairs to take, and the tiles left can't all come off now. Undo, or New game.")
        else
            self.note = ""
        end
        self:redraw(out.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    function Page:hint()
        local a, b
        if self.challenge then
            local g = self.challenge.game
            a, b = M().hint(g.tiles, nil, g.plan)
            if a then g.hints = (g.hints or 0) + 1 end
        else
            a, b = M().giveHint(self.plugin)
        end
        self.selected = nil
        if not a then
            local g = select(2, self:state())
            self.note = g.over and _("The table is clear.") or _("No pairs to take. Shuffle mixes up the tiles left.")
        else
            self.hinted = { a, b }
            self.note = _("These two match.")
            if self.keys then self.focus = { tile = a } end
        end
        return self:redraw()
    end

    function Page:undo()
        local g = select(2, self:state())
        self.selected, self.hinted = nil, nil
        if M().undo(g) then
            -- (a board cleared stays counted once: m.recorded isn't undone)
            self.note = _("The last pair is back.")
            self.plugin:save()
        else
            self.note = _("Nothing to undo.")
        end
        return self:redraw()
    end

    function Page:shuffle()
        local g = select(2, self:state())
        self.selected, self.hinted = nil, nil
        if g.over then self.note = _("The table is clear.")
        elseif M().shuffle(g) then
            self.note = _("The tiles left are mixed up. They can all still come off.")
            self.plugin:save()
        else
            self.note = _("The tiles left can't all come off from here. Undo, or New game.")
        end
        return self:redraw(true)
    end

    function Page:newGame(asked)
        if self.challenge then
            self.note = _("This is a challenge: everyone plays this same table. Close it to stop; Undo and Shuffle help.")
            return self:redraw()
        end
        if not asked then
            local g = select(2, self:state())
            if M().begun(g) and not g.over then
                local ButtonDialog = require("ui/widget/buttondialog")
                local dialog
                dialog = ButtonDialog:new{ title = _("Deal a new game? This one is lost."), title_align = "center", buttons = {
                    { { text = _("New game"), callback = function() UIManager:close(dialog); self:newGame(true) end } },
                    { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
                } }
                UIManager:show(dialog)
                return true
            end
        end
        M().deal(self.plugin)
        self:relayout()
        local g = select(2, self:state())
        self.note = T(_("A new game: %1."), M().layoutName(g.layout))
        return self:redraw(true)
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Mahjong: the rules"), text = Screen_.rules(), justified = false })
        return true
    end

    function Page:button(id)
        if id == "hint" then return self:hint() end
        if id == "undo" then return self:undo() end
        if id == "shuffle" then return self:shuffle() end
        if id == "new" then return self:newGame() end
        if id == "rules" then return self:rules() end
        return true
    end

    function Page:onMjTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onMjClose() end
        for id, b in pairs(self.L.buttons) do
            if px >= b.x and px < b.x + b.w and py >= b.y and py < b.y + b.h then return self:button(id) end
        end
        local g = select(2, self:state())
        local i = Screen_.tileUnder(self.L, g.tiles, px, py)
        if i then return self:pick(i) end
        return true
    end

    function Page:onMjMove(side)
        local f = self:focused()
        local g = select(2, self:state())
        local order = self.L.order
        if f.button then
            local k = 1
            for i, id in ipairs(order) do if id == f.button then k = i end end
            if side == "e" then self.focus = { button = order[k % #order + 1] }
            elseif side == "w" then self.focus = { button = order[(k - 2) % #order + 1] }
            elseif side == "n" then
                local free = M().freeTiles(g.tiles)
                local low
                for _i, i in ipairs(free) do if not low or g.tiles[i].y > g.tiles[low].y then low = i end end
                if low then self.focus = { tile = low } end
            end
        else
            local nxt = Screen_.nearest(g.tiles, M().freeTiles(g.tiles), f.tile, side)
            if nxt then self.focus = { tile = nxt }
            elseif side == "s" then self.focus = { button = "hint" } end
        end
        return self:redraw()
    end

    function Page:onMjPress()
        local f = self:focused()
        if f.tile then return self:pick(f.tile) end
        return self:button(f.button)
    end

    function Page:onMjHome() return require("gzreader_tabs").goHome(self) end

    function Page:onMjClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        pcall(function() self.plugin:save() end)
        if self.on_close then pcall(self.on_close) end
    end

    return Page
end

--- Open the mahjong table. opts.on_close: called when it closes (the game board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, challenge = opts and opts.challenge }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: mahjong opened")
    return self
end

return Screen_
