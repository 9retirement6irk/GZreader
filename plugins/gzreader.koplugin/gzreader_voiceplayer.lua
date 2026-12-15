--[[
The window a recording plays in (gzreader_voiceplay.lua plays it): what it's
called, a bar showing where it is (tap or drag along it to move), the time
gone and the whole, and keys under it: back ten seconds, pause or play, on
ten seconds, close.

Kindles with keys: Left and Right move ten seconds, the middle of the
five-way pauses and plays, Back closes.

The places of its parts are worked out by a function of the screen's size
alone (Player.layout), and what a touch on the bar means by another
(Player.fraction), so both are tested without a screen.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local function S(n) return Device.screen:scaleBySize(n) end

local Player = InputContainer:extend{ name = "gz_voiceplayer", title = "", play = nil, modal = true, sliding = false }

--- Seconds as a clock: 0:07, 12:40, 1:02:03 (pure).
function Player.clock(s)
    s = math.max(0, math.floor((tonumber(s) or 0) + 0.5))
    local h, m, sec = math.floor(s / 3600), math.floor(s / 60) % 60, s % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, sec) end
    return string.format("%d:%02d", m, sec)
end

--- Where everything goes (pure): on a screen sw by sh, with `u` pixels to a unit. Rectangles
--- { x, y, w, h }: box, title, bar (the line itself), touch (the bar's wider place for a finger),
--- times, and keys { back, toggle, on, close }.
function Player.layout(sw, sh, u)
    u = u or 1
    local function n(v) return math.floor(v * u + 0.5) end
    local w = math.min(sw - n(24), n(460))
    local pad = n(18)
    local h = pad + n(30) + n(14) + n(44) + n(24) + n(14) + n(48) + pad
    local x, y = math.floor((sw - w) / 2), math.floor((sh - h) / 2)
    local L = { box = { x = x, y = y, w = w, h = h } }
    local cy = y + pad
    L.title = { x = x + pad, y = cy, w = w - 2 * pad, h = n(30) }
    cy = cy + n(30) + n(14)
    L.touch = { x = x + pad, y = cy, w = w - 2 * pad, h = n(44) }
    L.bar = { x = x + pad + n(8), y = cy + n(17), w = w - 2 * pad - n(16), h = n(10) }
    cy = cy + n(44)
    L.times = { x = x + pad, y = cy, w = w - 2 * pad, h = n(24) }
    cy = cy + n(24) + n(14)
    local gap = n(8)
    local kw = math.floor((w - 2 * pad - 3 * gap) / 4)
    L.keys = {}
    for i, name in ipairs({ "back", "toggle", "on", "close" }) do
        L.keys[name] = { x = x + pad + (i - 1) * (kw + gap), y = cy, w = kw, h = n(48) }
    end
    return L
end

--- How far along the bar a touch at x is, 0 to 1 (pure).
function Player.fraction(bar, x)
    if type(bar) ~= "table" or type(x) ~= "number" or bar.w <= 0 then return 0 end
    return math.max(0, math.min(1, (x - bar.x) / bar.w))
end

local function inside(r, p)
    return type(p) == "table" and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h
end

--- What a tap at p is on (pure): "bar", "back", "toggle", "on", "close", "box" (the window,
--- nothing in it) or nil (outside).
function Player.hit(L, p)
    if inside(L.touch, p) then return "bar" end
    for name, r in pairs(L.keys) do if inside(r, p) then return name end end
    if inside(L.box, p) then return "box" end
    return nil
end

function Player:init()
    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.L = Player.layout(sw, sh, S(100) / 100)
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    local whole = GestureRange
    local function range(ges) return { whole:new{ ges = ges, range = self.dimen } } end
    if Device:isTouchDevice() then
        self.ges_events = {
            PlayerTap = range("tap"),
            PlayerPan = range("pan"),
            PlayerPanRelease = range("pan_release"),
            PlayerSwipe = range("swipe"),
            PlayerHold = range("hold"),
        }
    end
    if Device:hasKeys() then
        self.key_events = {
            PlayerClose = { { Device.input.group.Back } },
            PlayerBack = { { "Left" } },
            PlayerOn = { { "Right" } },
            PlayerToggle = { { "Press" } },
        }
    end
end

function Player:boxArea()
    local b = self.L.box
    return Geom:new{ x = b.x - S(4), y = b.y - S(4), w = b.w + S(12), h = b.h + S(12) }
end

--- Painted again (the bar and the times change each second; the pause key when it's pressed).
function Player:update(all)
    local L = self.L
    local area = all and self:boxArea()
        or Geom:new{ x = L.touch.x, y = L.touch.y, w = L.touch.w, h = L.times.y + L.times.h - L.touch.y }
    UIManager:setDirty(self, all and "ui" or "fast", area)
end

function Player:act(what, pos)
    local P = self.play
    if what == "bar" then
        self.sliding = false
        P.seek(Player.fraction(self.L.bar, pos.x) * (P.current and P.current.seconds or 0))
    elseif what == "back" then P.step(-P.STEP)
    elseif what == "on" then P.step(P.STEP)
    elseif what == "toggle" then P.toggle()
    elseif what == "close" then return P.stop()
    else return end
    self:update(true)
end

function Player:onPlayerTap(_arg, ges)
    self:act(Player.hit(self.L, ges.pos), ges.pos)
    return true
end
function Player:onPlayerHold() return true end

-- (a finger along the bar: the knob follows it; the sound moves when it's let go)
function Player:onPlayerPan(_arg, ges)
    local from = ges.relative and { x = ges.pos.x - ges.relative.x, y = ges.pos.y - ges.relative.y } or ges.pos
    if self.sliding or inside(self.L.touch, from) then
        self.sliding = Player.fraction(self.L.bar, ges.pos.x)
        self:update()
    end
    return true
end
function Player:onPlayerPanRelease(_arg, ges)
    if self.sliding then self:act("bar", ges.pos) end
    return true
end
function Player:onPlayerSwipe(_arg, ges)
    -- (a quick stroke along the bar comes as a swipe, with where it began and how far it went)
    if self.sliding or inside(self.L.touch, ges.pos) then
        local dx = (ges.direction == "east" and 1 or ges.direction == "west" and -1 or 0) * (ges.distance or 0)
        self:act("bar", { x = ges.pos.x + dx, y = ges.pos.y })
    end
    return true
end

function Player:onPlayerClose() self:act("close"); return true end
function Player:onPlayerBack() self:act("back"); return true end
function Player:onPlayerOn() self:act("on"); return true end
function Player:onPlayerToggle() self:act("toggle"); return true end

function Player:onShow()
    UIManager:setDirty(self, "ui", self:boxArea())
end

function Player:onCloseWidget()
    UIManager:setDirty("all", "ui", self:boxArea())
end

local function words(bb, text, face, r, align, bold)
    local tw = TextWidget:new{ text = text, face = face, bold = bold, fgcolor = Blitbuffer.COLOR_BLACK, max_width = r.w }
    local ts = tw:getSize()
    local x = r.x
    if align == "center" then x = r.x + math.floor((r.w - ts.w) / 2) elseif align == "right" then x = r.x + r.w - ts.w end
    tw:paintTo(bb, x, r.y + math.floor((r.h - ts.h) / 2))
    tw:free()
end

function Player:paintTo(bb)
    local L, P = self.L, self.play
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    local b = L.box
    local line = math.max(2, S(2))
    bb:paintRoundedRect(b.x + S(4), b.y + S(4), b.w, b.h, Blitbuffer.gray(0.5), S(10))
    bb:paintRoundedRect(b.x, b.y, b.w, b.h, white, S(10))
    bb:paintBorder(b.x, b.y, b.w, b.h, line, black, S(10))
    words(bb, "♪ " .. tostring(self.title or ""), Font:getFace("smallinfofontbold", 16), L.title, "left")

    local whole = P.current and P.current.seconds or 0
    local at = P.position()
    local frac = self.sliding or (whole > 0 and at / whole or 0)
    frac = math.max(0, math.min(1, frac))
    local bar = L.bar
    bb:paintRect(bar.x, bar.y, bar.w, bar.h, white)
    bb:paintBorder(bar.x, bar.y, bar.w, bar.h, line, black)
    local done = math.floor(bar.w * frac)
    if done > 0 then bb:paintRect(bar.x, bar.y, done, bar.h, black) end
    -- the knob
    local kw, kh = S(12), bar.h + S(16)
    local kx = math.max(bar.x, math.min(bar.x + bar.w - kw, bar.x + done - math.floor(kw / 2)))
    local ky = bar.y - S(8)
    bb:paintRoundedRect(kx, ky, kw, kh, black, S(4))
    bb:paintRoundedRect(kx + line, ky + line, kw - 2 * line, kh - 2 * line, white, S(3))

    local small = Font:getFace("smallinfofont", 14)
    words(bb, Player.clock(self.sliding and self.sliding * whole or at), small, L.times, "left")
    if whole > 0 then words(bb, Player.clock(whole), small, L.times, "right") end
    if P.paused() and not self.sliding then words(bb, _("Paused"), small, L.times, "center") end

    local labels = {
        back = "« 10", on = "10 »", close = _("Close"),
        toggle = P.paused() and _("Play") or _("Pause"),
    }
    local face = Font:getFace("smallinfofontbold", 14)
    for name, r in pairs(L.keys) do
        bb:paintRoundedRect(r.x, r.y, r.w, r.h, name == "toggle" and Blitbuffer.gray(0.12) or white, S(8))
        bb:paintBorder(r.x, r.y, r.w, r.h, line, black, S(8))
        words(bb, labels[name], face, r, "center")
    end
end

return Player
