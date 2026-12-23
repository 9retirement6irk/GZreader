--[[--
The quick panel's Calculator (one of your tiles: Settings → Home and tabs →
Quick panel → Your tiles → Add a GZreader page → Calculator). A window over
whatever is on the screen, as Quick note's is: the book or Home stays around
it; a tap outside it, ✕ or Back closes it; a swipe down from above it opens
the quick panel. The sums are gzreader_calculator.lua's.

  C   ⌫   %   ÷
  7   8   9   ×
  4   5   6   −
  1   2   3   +
  ±   0   .   =

- Touch Kindles tap the keys.
- Kindles with a keyboard type: the top row Q to P is 1 to 0 (as Alt + the
  top row is on the Kindle Keyboard; the Kindle 2 and DX's number row too), A
  is +, S −, X ×, D ÷ (and / where there is one), H %, N ±, C clears, Del
  takes back, "." is the point, Enter or Space works it out. Each key shows
  its letter in a corner.
- Without a touch screen the 5-way moves around the keys, and Press presses
  the one ringed. It starts on =, so Enter (the same key to KOReader) works
  the sum out until the ring is moved.
- What it shows stays while GZreader runs: closed and opened again, it's as
  it was left.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FocusManager = require("ui/widget/focusmanager")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local util = require("util")
local Calc = require("gzreader_calculator")
local Log = require("gzreader_log")
local Touch = require("gzreader_touch")
local _ = require("gettext")

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local CalcWindow = {
    MAX_W = 400,       -- the window's widest (scaled), about a Kindle 3's page less its margins
    PAPER = 0.07,      -- the window's paper, Quick note's (gzreader_noteeditor's STICKY_PAPER)
    SHADOW = 0.30,     -- …and its shadow
    FN_GREY = 0.10,    -- C ⌫ % ±
    OP_GREY = 0.22,    -- ÷ × − +
    state = nil,       -- the calculator (Calc.new), kept while GZreader runs
    open = nil,        -- the window on the screen, if one is
}

local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
local function iconFile(name) return here .. "/icons/calc/" .. name .. ".svg" end

-- The digits' letters: the Kindle Keyboard's top row (Alt + it types 1 to 0 there).
local DIGIT_LETTER = { ["1"] = "Q", ["2"] = "W", ["3"] = "E", ["4"] = "R", ["5"] = "T",
    ["6"] = "Y", ["7"] = "U", ["8"] = "I", ["9"] = "O", ["0"] = "P" }

local function digitKey(d)
    local letter = DIGIT_LETTER[d]
    -- (the number row: the Kindle 2 and DX; Alt + the top row: the Kindle 3's kernel sends the digit with Alt held,
    -- or the letter with it)
    return { key = d, label = d, kind = "digit", badge = letter, keys = { { d }, { "Alt", d }, { letter }, { "Alt", letter } } }
end

--- The keys, row by row: { key (Calc.press's), label or icon, kind ("digit", "fn",
--- "op", "eq"), badge (its letter, shown on a Kindle with a keyboard), keys (the
--- keys that press it there) }.
CalcWindow.KEYS = {
    { { key = "C", label = "C", kind = "fn", keys = { { "C" } } },
      { key = "back", icon = "backspace", kind = "fn", keys = { { "Del" } } },
      { key = "%", label = "%", kind = "fn", badge = "H", keys = { { "H" } } },
      { key = "/", icon = "divide", kind = "op", badge = "D", keys = { { "D" }, { "/" } } } },
    { digitKey("7"), digitKey("8"), digitKey("9"),
      { key = "*", icon = "times", kind = "op", badge = "X", keys = { { "X" } } } },
    { digitKey("4"), digitKey("5"), digitKey("6"),
      { key = "-", icon = "minus", kind = "op", badge = "S", keys = { { "S" } } } },
    { digitKey("1"), digitKey("2"), digitKey("3"),
      { key = "+", icon = "plus", kind = "op", badge = "A", keys = { { "A" } } } },
    { { key = "neg", label = "\u{00B1}", kind = "fn", badge = "N", keys = { { "N" } } },
      digitKey("0"),
      { key = ".", label = ".", kind = "digit", keys = { { "." } } },
      -- (Enter is KOReader's Press: it presses the key ringed, = until the 5-way moves the ring)
      { key = "=", label = "=", kind = "eq", keys = { { " " } } } },
}

--- The window: as wide as fits (a margin each side, no wider than MAX_W), its
--- keys as tall as fit the screen, in the middle of it. `hint`: room for the
--- line of key hints under the keys (a keyboard). `s`: Screen:scaleBySize.
--- Returns { x, y, w, h, pad, gap, kw, kh, title_h, disp_h, hint_h } (pure).
function CalcWindow.box(sw, sh, s, hint)
    local margin = s(16)
    local w = math.min(sw - 2 * margin, s(CalcWindow.MAX_W))
    local pad, gap = s(12), s(8)
    local title_h, disp_h, hint_h = s(44), s(84), hint and s(26) or 0
    local kw = math.floor((w - 2 * pad - 3 * gap) / 4)
    local fixed = title_h + disp_h + s(10) + 4 * gap + pad + hint_h
    local kh = math.floor(kw * 0.7)
    kh = math.max(s(34), math.min(kh, math.floor((sh - 2 * margin - fixed) / 5)))
    local h = fixed + 5 * kh
    return { x = math.floor((sw - w) / 2), y = math.max(0, math.floor((sh - h) / 2)), w = w, h = h, pad = pad, gap = gap,
        kw = kw, kh = kh, title_h = title_h, disp_h = disp_h, hint_h = hint_h }
end

--- The error's words (Calc.view's err).
function CalcWindow.errorText(err)
    if err == "zero" then return _("Can't divide by 0") end
    return _("Too large")
end

---------------------------------------------------------------- a key

local Key = InputContainer:extend{ w = 0, h = 0, spec = nil, window = nil, badge = nil, focused = false }

function Key:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.w, h = self.h }
    -- (a tap; without a touch screen, the 5-way's Press sends one to the key ringed)
    self.ges_events = { TapKey = { GestureRange:new{ ges = "tap", range = self.dimen } } }
end

function Key:getSize() return Geom:new{ w = self.w, h = self.h } end

function Key:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.gz_painted = true
    local w, h, r = self.w, self.h, S(8)
    local kind = self.spec.kind or "digit"
    local Tint = require("gzreader_tint")
    -- its ground: = dark (the accent on a colour screen), the operators grey (a wash of the
    -- accent), C ⌫ % ± lighter grey, the digits white
    local ink = Blitbuffer.COLOR_BLACK
    if kind == "eq" then
        local accent = Tint.accent()
        if accent then Tint.box(bb, x, y, w, h, accent, nil, r) else bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_BLACK, r) end
        ink = Blitbuffer.COLOR_WHITE
    elseif kind == "op" then
        local wash = Tint.on() and require("gzreader_colour").of(Tint.soft()) or nil
        Tint.box(bb, x, y, w, h, wash, Blitbuffer.gray(CalcWindow.OP_GREY), r)
    elseif kind == "fn" then
        bb:paintRoundedRect(x, y, w, h, Blitbuffer.gray(CalcWindow.FN_GREY), r)
    else
        bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_WHITE, r)
    end
    if self.spec.icon then
        local isz = math.floor(math.min(w, h) * 0.46)
        local icon = IconWidget:new{ file = iconFile(self.spec.icon), width = isz, height = isz, alpha = true }
        icon:paintTo(bb, x + math.floor((w - isz) / 2), y + math.floor((h - isz) / 2))
        icon:free()
    else
        local tw = TextWidget:new{ text = self.spec.label, face = Font:getFace("cfont", (kind == "digit" and 26) or (kind == "eq" and 30) or 24),
            bold = kind ~= "digit", fgcolor = ink }
        local size = tw:getSize()
        tw:paintTo(bb, x + math.floor((w - size.w) / 2), y + math.floor((h - size.h) / 2))
        tw:free()
    end
    if self.badge then
        -- (its letter in a corner, as the quick panel's tiles have theirs)
        local side = math.min(S(18), math.floor(h * 0.4))
        local ok, badge = pcall(function()
            return require("ui/widget/menu").getItemShortCutIcon(nil, Geom:new{ w = side, h = side }, self.badge, "square")
        end)
        if ok and badge then
            badge:paintTo(bb, x + S(4), y + S(4))
            if badge.free then badge:free() end
        end
    end
    if kind ~= "eq" then bb:paintBorder(x, y, w, h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK, r) end
    if self.focused then
        -- the 5-way's place: a thick ring just outside
        bb:paintBorder(x - S(4), y - S(4), w + 2 * S(4), h + 2 * S(4), math.max(3, S(3)), Blitbuffer.COLOR_BLACK, r + S(4))
    end
end

function Key:onFocus() self.focused = true; return true end
function Key:onUnfocus() self.focused = false; return true end

function Key:onTapKey()
    if self.window then self.window:press(self.spec.key) end
    return true
end

---------------------------------------------------------------- the window

local Window = FocusManager:extend{
    name = "gzreader calculator",
    covers_fullscreen = false, -- (a window: what's under it stays on the screen around it)
    gz_no_flash = true,        -- (pressing keys: no flash at every one on a Kindle 3, gzreader_eink)
    plugin = nil,
}

function Window:init()
    CalcWindow.state = CalcWindow.state or Calc.new()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.touch = Touch.on()
    self.letters = Touch.keys()
    local b = CalcWindow.box(sw, sh, S, self.letters)
    self.b = b
    -- (what's redrawn of it: the window, with its shadow)
    self.dimen = Geom:new{ x = b.x, y = b.y, w = b.w + S(6), h = b.h + S(7) }
    self.display = Geom:new{ x = b.x + b.pad, y = b.y + b.title_h, w = b.w - 2 * b.pad, h = b.disp_h }
    for i = #self, 1, -1 do self[i] = nil end
    self.layout, self.placed = {}, {}
    local top = b.y + b.title_h + b.disp_h + S(10)
    for r, row in ipairs(CalcWindow.KEYS) do
        local lrow = {}
        for c, spec in ipairs(row) do
            local key = Key:new{ w = b.kw, h = b.kh, spec = spec, window = self, badge = self.letters and spec.badge or nil }
            lrow[c] = key
            self[#self + 1] = key
            self.placed[#self.placed + 1] = { key = key, x = b.x + b.pad + (c - 1) * (b.kw + b.gap), y = top + (r - 1) * (b.kh + b.gap) }
        end
        self.layout[r] = lrow
    end
    -- (the 5-way's ring starts on =)
    self.selected = { x = 4, y = #CalcWindow.KEYS }
    -- keys: Back closes; Menu opens the quick panel over it; a keyboard's letters press the keys
    self.key_events = self.key_events or {}
    self.key_events.Close = { { Device.input and Device.input.group and Device.input.group.Back or "Back" } }
    self.key_events.QuickPanel = { { "Menu" } }
    if self.letters then
        for r, row in ipairs(CalcWindow.KEYS) do
            for c, spec in ipairs(row) do
                local name = "CalcKey" .. r .. "_" .. c
                self.key_events[name] = spec.keys
                self["on" .. name] = function() self:press(spec.key); return true end
            end
        end
    end
    -- touch: a tap outside the window (or on ✕) closes it; a swipe down from above it opens the quick panel
    if self.touch then
        self.close_tap = Geom:new{ x = b.x, y = b.y, w = S(48), h = b.title_h }
        self.ges_events = {
            TapOutside = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } } },
            PullPanel = { GestureRange:new{ ges = "swipe", range = function() return self:pullZone() end } },
        }
    end
end

--- The window's title row: ✕ (touch), then "Calculator" in the board's
--- handwriting, as Quick note's title is.
function Window:paintTitle(bb, bx, by)
    local b = self.b
    local x = bx + b.pad
    if self.touch then
        local cross = TextWidget:new{ text = "\u{2715}", face = Font:getFace("cfont", 22) }
        local cs = cross:getSize()
        cross:paintTo(bb, bx + S(12), by + math.floor((b.title_h - cs.h) / 2))
        cross:free()
        x = bx + S(12) + cs.w + S(12)
    end
    local ok, face = pcall(require("gzreader_sticky").hand, 24)
    local title = TextWidget:new{ text = _("Calculator"), face = ok and face or Font:getFace("smalltfont", 21), bold = not ok,
        max_width = b.w - (x - bx) - b.pad }
    title:paintTo(bb, x, by + math.floor((b.title_h - title:getSize().h) / 2))
    title:free()
end

--- `text` in the largest of `sizes` that fits `width` (the last one, cut, if none does).
local function fitted(text, width, sizes, bold)
    for i, size in ipairs(sizes) do
        local tw = TextWidget:new{ text = text, face = Font:getFace("cfont", size), bold = bold }
        if tw:getSize().w <= width or i == #sizes then
            if tw:getSize().w > width then
                tw:free()
                return TextWidget:new{ text = text, face = Font:getFace("cfont", size), bold = bold, max_width = width }
            end
            return tw
        end
        tw:free()
    end
end

--- The sum above the number, its start cut ("… 3 × 4 =") when it's too long.
local function lineWidget(text, width)
    local face = Font:getFace("cfont", 16)
    local ink = Blitbuffer.COLOR_GRAY_4
    local tw = TextWidget:new{ text = text, face = face, fgcolor = ink }
    local full = tw:getSize().w
    if full <= width then return tw end
    -- (as many of its last characters as fit: a guess from its width, then one less at a time)
    local chars = util.splitToChars(text)
    local keep = math.max(1, math.floor(#chars * width / full))
    repeat
        tw:free()
        tw = TextWidget:new{ text = "\u{2026}" .. table.concat(chars, "", #chars - keep + 1), face = face, fgcolor = ink }
        keep = keep - 1
    until tw:getSize().w <= width or keep < 1
    return tw
end

--- The display: the sum so far on a line, the number under it, to the right.
function Window:paintDisplay(bb, d)
    bb:paintRoundedRect(d.x, d.y, d.w, d.h, Blitbuffer.COLOR_WHITE, S(6))
    bb:paintBorder(d.x, d.y, d.w, d.h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK, S(6))
    local v = Calc.view(CalcWindow.state)
    local inner = d.w - 2 * S(12)
    if v.line and v.line ~= "" then
        local line = lineWidget(v.line, inner)
        line:paintTo(bb, d.x + d.w - S(12) - line:getSize().w, d.y + S(6))
        line:free()
    end
    local big = v.err and fitted(CalcWindow.errorText(v.err), inner, { 22, 18, 15 }, true)
        or fitted(v.shown or "0", inner, { 36, 32, 28, 24, 20, 17 }, false)
    local size = big:getSize()
    big:paintTo(bb, d.x + d.w - S(12) - size.w, d.y + d.h - size.h - S(6))
    big:free()
end

function Window:paintTo(bb, x, y)
    local b = self.b
    local bx, by = x + b.x, y + b.y
    -- its shadow, then the window: pale paper, square corners (Quick note's)
    bb:paintRect(bx + S(5), by + S(6), b.w, b.h, Blitbuffer.gray(CalcWindow.SHADOW))
    bb:paintRect(bx, by, b.w, b.h, Blitbuffer.gray(CalcWindow.PAPER))
    bb:paintBorder(bx, by, b.w, b.h, Size.border.window, Blitbuffer.COLOR_BLACK)
    self:paintTitle(bb, bx, by)
    self:paintDisplay(bb, Geom:new{ x = x + self.display.x, y = y + self.display.y, w = self.display.w, h = self.display.h })
    for _i, p in ipairs(self.placed) do p.key:paintTo(bb, x + p.x, y + p.y) end
    if b.hint_h > 0 then
        local hint = TextWidget:new{ text = _("Enter or Space: =   Del: take back   Back: close"), face = Font:getFace("cfont", 13),
            fgcolor = Blitbuffer.COLOR_GRAY_4, max_width = b.w - 2 * b.pad }
        hint:paintTo(bb, bx + math.floor((b.w - hint:getSize().w) / 2), by + b.h - b.pad - b.hint_h + S(6))
        hint:free()
    end
end

--- A key pressed: the sum changed, the display drawn again.
function Window:press(key)
    Calc.press(CalcWindow.state, key)
    local d = self.display
    UIManager:setDirty(self, function() return "ui", d end)
end

--- Where a swipe down opens the quick panel: above the window.
function Window:pullZone()
    return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = math.max(S(60), self.b.y) }
end

function Window:onPullPanel(_arg, ges)
    if not (ges and ges.direction == "south") then return false end
    return self:onQuickPanel()
end

--- Menu, or a swipe down from above: the quick panel over the calculator.
function Window:onQuickPanel()
    if not self.plugin then return true end
    Log.info("calculator: the quick panel opened over it")
    require("gzreader_panel").show(self.plugin)
    return true
end

--- A tap that no key took: on ✕ or outside the window it closes (the window's
--- own margins do nothing).
function Window:onTapOutside(_arg, ges)
    local pos = ges and ges.pos
    if not pos then return false end
    local b = self.b
    if self.close_tap and pos:intersectWith(self.close_tap) then return self:onClose() end
    if pos:intersectWith(Geom:new{ x = b.x, y = b.y, w = b.w, h = b.h }) then return true end
    return self:onClose()
end

function Window:onClose()
    local area = self.dimen
    UIManager:close(self, "flashui", area)
    return true
end

--- The 5-way moves the ring: only the key it leaves and the one it reaches are
--- drawn again (FocusManager's own refresh would be the window's).
function Window:onFocusMove(args)
    local function ringed()
        local row = self.layout and self.selected and self.layout[self.selected.y]
        return row and row[self.selected.x]
    end
    local before = ringed()
    local real = UIManager.setDirty
    local moved = false
    UIManager.setDirty = function(um, widget, how, ...)
        if widget == self and how == "fast" then moved = true; return end
        return real(um, widget, how, ...)
    end
    local ok, r = pcall(FocusManager.onFocusMove, self, args)
    UIManager.setDirty = real
    if not ok then error(r, 0) end
    if not moved then return r end
    for _i, key in ipairs({ before, ringed() }) do
        local d = key and key.gz_painted and key.dimen
        if d then
            local m = S(5)
            local area = Geom:new{ x = d.x - m, y = d.y - m, w = d.w + 2 * m, h = d.h + 2 * m }
            UIManager:setDirty(self, function() return "ui", area end)
        else
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end
    end
    return r
end

function Window:onShow()
    if Device:hasDPad() and not self.touch then self:moveFocusTo(self.selected.x, self.selected.y, FocusManager.FORCED_FOCUS) end
    local area = self.dimen
    UIManager:setDirty(self, function() return "ui", area end)
    return true
end

function Window:onCloseWidget()
    if CalcWindow.open == self then CalcWindow.open = nil end
    Log.info("calculator: closed")
end

--- The screen turned (gzreader_rotation.lua): the window laid out again at the
--- new size, the sum as it was.
function Window:gzRelayout()
    self:init()
    if Device:hasDPad() and not self.touch then self:moveFocusTo(self.selected.x, self.selected.y, FocusManager.FORCED_FOCUS) end
end
require("gzreader_rotation").follow(Window, Window.gzRelayout)

CalcWindow.Window = Window -- (for the tests and the emulator)

--- Opens the calculator over the screen (the quick panel's tile). One at a
--- time: opened again, the one there is closed first; the sum is kept.
function CalcWindow.show(plugin)
    if CalcWindow.open then UIManager:close(CalcWindow.open, "ui", CalcWindow.open.dimen) end
    CalcWindow.state = CalcWindow.state or Calc.new()
    local w = Window:new{ plugin = plugin }
    CalcWindow.open = w
    Log.info("calculator: opened (" .. (w.touch and "touch" or w.letters and "keyboard" or "5-way") .. ")")
    UIManager:show(w, function() return "ui", w.dimen end)
    return w
end

return CalcWindow
