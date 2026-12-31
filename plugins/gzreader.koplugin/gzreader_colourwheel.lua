-- A modal on the drawing screen. While it is on top, DrawScreen's input
-- hook hands contacts back to KOReader, so choosing a colour never draws.
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local Ink = require("gzreader_inkcolour")
local _ = require("gettext")

local Screen = Device.screen
local floor, min, max = math.floor, math.min, math.max
local black, white = BB.COLOR_BLACK, BB.COLOR_WHITE
local Wheel = InputContainer:extend{
    name = "gz_colourwheel", modal = true, stop_events_propagation = true,
    _gz_private_note = true,
}

local function point(h, s, v)
    local r, g, b = Ink.rgb(h, s, v)
    return BB.ColorRGB32(r, g, b, 255)
end

-- The wheel always shows the full-brightness hues. Only the slider and
-- sample change with the choice. Generate the disc once per open dialog.
local function disc(radius)
    local size = radius * 2 + 1
    local bb = BB.new(size, size, BB.TYPE_BBRGB32)
    bb:fill(white)
    for dy = -radius, radius do
        local edge = floor(math.sqrt(radius * radius - dy * dy))
        for dx = -edge, edge do
            local h, s = Ink.polar(dx, dy, radius)
            bb:setPixel(radius + dx, radius + dy, point(h, s, 1))
        end
    end
    return bb
end

function Wheel:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    -- Keep the buttons reachable in landscape too. All hit boxes use
    -- these same physical coordinates, even when launched beside a book.
    local k = min(Screen:scaleBySize(360) / 360, sw / 384, sh / 552)
    self.px = function(n) return floor(k * n + 0.5) end
    local p = self.px
    local w, h = p(360), p(528)
    local x, y = floor((sw - w) / 2), floor((sh - h) / 2)
    -- Keep the tool palette in view on a Scribe, on either side of the page.
    local a, gap = self.anchor, p(14)
    if a and (sw - a.x - a.w >= w + 2 * gap or a.x >= w + 2 * gap) then
        x = sw - a.x - a.w >= w + 2 * gap and a.x + a.w + gap or a.x - gap - w
        y = min(sh - h - gap, max(gap, a.y + floor((a.h - h) / 2)))
    end
    self.dimen = Geom:new{ x = x, y = y, w = w, h = h }
    self.cx, self.cy, self.radius = x + p(180), y + p(220), p(146)
    self.start, self.span, self.track = x + p(26), p(308), y + p(425)
    self.h, self.s, self.v = Ink.hsv(self.initial)
    -- Black is the usual starting ink. A first tap on the spectrum
    -- should pick its visible hue, not another near-black.
    self.lift_black = self.s == 0 and self.v <= 0.11
    self.key_events.CloseWheel = { { Device.input.group.Back or "Back" } }
    local full = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.ges_events.Pick = {}
    for _, kind in ipairs({ "touch", "tap", "pan", "pan_release", "swipe", "hold_pan", "hold_release" }) do
        table.insert(self.ges_events.Pick, GestureRange:new{ ges = kind, range = full })
    end
end

local function text(bb, x, y, w, h, label, size, bold, align, color)
    local tw = TextWidget:new{ text = label, face = Font:getFace("cfont", size), bold = bold, fgcolor = color or black, max_width = w }
    local dim = tw:getSize()
    local dx = align == "left" and 0 or align == "right" and w - dim.w or floor((w - dim.w) / 2)
    tw:paintTo(bb, x + dx, y + floor((h - dim.h) / 2))
    tw:free()
end

function Wheel:paintTo(bb)
    local d, p = self.dimen, self.px
    local x, y, w = d.x, d.y, d.w
    local thin = max(1, p(1))
    bb:paintRoundedRect(x, y, w, d.h, white, p(16))
    bb:paintBorder(x, y, w, d.h, p(2), black, p(16))
    text(bb, x + p(20), y + p(6), p(168), p(48), self.title, 19, true, "left")
    -- The hex value doubles as a button for choosing an exact colour.
    local bx, by = x + p(196), y + p(10)
    bb:paintBorder(bx, by, p(146), p(40), thin, black, p(8))
    bb:paintRectRGB32(bx + p(7), by + p(7), p(26), p(26), point(self.h, self.s, self.v))
    bb:paintBorder(bx + p(7), by + p(7), p(26), p(26), thin, black)
    text(bb, bx + p(38), by, p(100), p(40), Ink.hex(self.h, self.s, self.v):upper(), 16, true)
    bb:paintRect(x + p(18), y + p(58), w - p(36), thin, BB.COLOR_GRAY_C)

    self.wheel = self.wheel or disc(self.radius)
    local r = self.radius
    bb:blitFrom(self.wheel, self.cx - r, self.cy - r, 0, 0, 2 * r + 1, 2 * r + 1)
    local function ring(mx, my)
        bb:paintCircle(mx, my, p(10), black, p(3))
        bb:paintCircle(mx, my, p(7), white, p(3))
    end
    local angle = self.h * math.pi / 3
    ring(self.cx + floor(r * self.s * math.cos(angle) + 0.5), self.cy + floor(r * self.s * math.sin(angle) + 0.5))

    text(bb, self.start, y + p(376), p(214), p(30), _("Brightness"), 16, true, "left")
    text(bb, self.start + self.span - p(86), y + p(376), p(86), p(30), floor(self.v * 100 + 0.5) .. "%", 15, false, "right")
    local sy = self.track - p(13)
    for i = 0, self.span do
        bb:paintRectRGB32(self.start + i, sy, 1, p(26), point(self.h, self.s, i / self.span))
    end
    bb:paintBorder(self.start, sy, self.span + 1, p(26), thin, black)
    ring(self.start + floor(self.span * self.v + 0.5), self.track)
    local ay = y + p(462)
    bb:paintBorder(x + p(18), ay, p(156), p(48), thin, black, p(10))
    text(bb, x + p(24), ay, p(144), p(48), _("Cancel"), 17, false)
    bb:paintRoundedRect(x + p(186), ay, p(156), p(48), black, p(10))
    text(bb, x + p(192), ay, p(144), p(48), _("Use colour"), 17, true, nil, white)
end

function Wheel:editHex()
    local dialog
    dialog = require("ui/widget/inputdialog"):new{
        title = _("Hex colour"), modal = true,
        input = Ink.hex(self.h, self.s, self.v):upper(), input_hint = "#RRGGBB",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Set"), is_enter_default = true, callback = function()
                local hex = Ink.parse(dialog:getInputText() or "")
                if not hex then
                    UIManager:show(require("ui/widget/infomessage"):new{
                        text = _("Enter six hex digits, for example #1267AB."), timeout = 3 })
                    return
                end
                self.h, self.s, self.v = Ink.hsv(hex)
                self.lift_black = false
                UIManager:close(dialog)
                UIManager:setDirty(self, "ui", self.dimen)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Wheel:control(x, y)
    if math.abs(y - self.track) <= self.px(22) and x >= self.start - self.px(10)
            and x <= self.start + self.span + self.px(10) then return "value" end
    if (x - self.cx)^2 + (y - self.cy)^2 <= (self.radius + self.px(9))^2 then return "disc" end
end

function Wheel:pick(control, x, y)
    local h, s, v = self.h, self.s, self.v
    if control == "value" then
        self.v = min(1, max(0, (x - self.start) / self.span))
    elseif control == "disc" then
        self.h, self.s = Ink.polar(x - self.cx, y - self.cy, self.radius)
        if self.lift_black then self.v = 1 end
    else
        return
    end
    self.lift_black = false
    if h ~= self.h or s ~= self.s or v ~= self.v then
        UIManager:setDirty(self, "ui", self.dimen)
    end
end

function Wheel:onPick(_arg, ges)
    local pos = ges.end_pos or ges.pos
    local x, y = pos.x, pos.y
    if ges.ges == "touch" then
        self.drag = self:control(x, y)
        self.last_pan = nil
    elseif ges.ges == "tap" then
        self.drag = nil
        local dx, dy, p = x - self.dimen.x, y - self.dimen.y, self.px
        if dx < 0 or dy < 0 or dx >= self.dimen.w or dy >= self.dimen.h then
            return self:onCloseWheel()
        elseif dy <= p(57) and dx >= p(192) then
            self:editHex()
        elseif dy >= p(456) and dy <= p(516) and dx >= p(12) and dx <= p(348) then
            if dx < p(180) then return self:onCloseWheel() end
            self:onCloseWheel()
            self.apply(Ink.hex(self.h, self.s, self.v))
        else
            self:pick(self:control(x, y), x, y)
        end
    elseif self.drag then
        -- Coalesce moves on e-ink, but always take the final position.
        local moving = ges.ges == "pan" or ges.ges == "hold_pan"
        local now = time.now()
        if not moving or not self.last_pan or now - self.last_pan >= time.ms(140) then
            self:pick(self.drag, x, y)
            self.last_pan = now
        end
        if not moving then self.drag = nil end
    end
    return true
end

function Wheel:onCloseWheel()
    UIManager:close(self, "ui", self.dimen)
    return true
end

function Wheel:onCloseWidget()
    if self.wheel then self.wheel:free(); self.wheel = nil end
end

function Wheel.show(title, initial, apply, anchor)
    local widget = Wheel:new{ title = title, initial = initial, apply = apply, anchor = anchor }
    UIManager:show(widget, "ui", widget.dimen)
end

return Wheel
