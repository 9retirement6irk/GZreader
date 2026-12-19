--[[
The voice note's bubble: a small pill at the top right of the screen that says a
recording is going on (its clock and level), then that Memos is transcribing
it. The note under it stays in use: write, type or draw on. A tap on the
bubble stops and keeps a recording. A hold offers more choices (gzreader_voicenote.lua's Voice.tapped).

It is the top window, which would get every touch and key; it keeps taps on
itself and hands everything else down as the screen itself would (the window
under it first, then the ones that always listen: an editor under its
keyboard). It is `invisible` to "which window is on top?", so a page that
asks that before reading the pen itself (the drawing screen) goes on doing
so; that screen leaves the bubble's place alone and passes it its taps
(Sketch.extra_hole, DrawScreen:tapAt).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local function S(n) return Device.screen:scaleBySize(n) end

local Bubble = InputContainer:extend{ name = "voice bubble", text = "", on_tap = nil, modal = true, invisible = true }

Bubble.KEPT = { tap = true, hold = true, double_tap = true, hold_release = true }

--- Where the bubble is on a screen `sw` wide (pure): a pill `w` × `h` at the right, `margin` from
--- the edge, `top` down (under a note's top bar, clear of the editor's hint and the drawing
--- screen's tools at the left).
function Bubble.place(sw, w, h, top, margin)
    margin = margin or 8
    w = math.min(w, sw - 2 * margin)
    return { x = sw - w - margin, y = top, w = w, h = h }
end

--- Is the point in the rectangle (pure)?
function Bubble.inside(r, x, y)
    return type(r) == "table" and type(x) == "number" and type(y) == "number" and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

--- Is `ges` the bubble's own (pure): a tap or a hold on it?
function Bubble.owns(ges, r)
    if type(ges) ~= "table" or not Bubble.KEPT[ges.ges] or type(ges.pos) ~= "table" then return false end
    return Bubble.inside(r, ges.pos.x, ges.pos.y)
end

--- Hands `event` to the windows of `stack` under `self` as the screen would to its top window (pure
--- over the stack): passing messages (toasts) see it and don't stop it; the first other window gets
--- it; not taken, the windows below that always listen do.
function Bubble.handDown(stack, self, event)
    local at
    for i = #stack, 1, -1 do
        if stack[i].widget == self then at = i; break end
    end
    local top, top_at
    for i = (at or #stack + 1) - 1, 1, -1 do
        local w = stack[i].widget
        if w.toast then
            if w.handleEvent then w:handleEvent(event) end
        else
            top, top_at = w, i
            break
        end
    end
    if not top then return false end
    if top.handleEvent and top:handleEvent(event) then return true end
    for _i, aw in ipairs(top.active_widgets or {}) do
        if aw:handleEvent(event) then return true end
    end
    for i = top_at - 1, 1, -1 do
        local w = stack[i] and stack[i].widget
        if w then
            for _j, aw in ipairs(w.active_widgets or {}) do
                if aw:handleEvent(event) then return true end
            end
            if w.is_always_active and w.handleEvent and w:handleEvent(event) then return true end
        end
    end
    return false
end

function Bubble:init()
    local sw = Device.screen:getWidth()
    local r = Bubble.place(sw, S(Bubble.WIDTH), S(Bubble.HEIGHT), S(Bubble.TOP), S(12))
    self.dimen = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h }
end
Bubble.WIDTH, Bubble.HEIGHT, Bubble.TOP = 230, 34, 58

local INPUT = { onGesture = true, onKeyPress = true, onKeyRepeat = true, onKeyRelease = true }

function Bubble:handleEvent(event)
    if type(event) == "table" and INPUT[event.handler] then
        if event.handler == "onGesture" and type(event.args) == "table" and Bubble.owns(event.args[1], self.dimen) then
            local ges = event.args[1].ges
            if ges == "tap" or ges == "hold" then self:tapped(ges == "hold") end
            return true
        end
        Bubble.handDown(UIManager._window_stack, self, event)
        return true
    end
    return InputContainer.handleEvent(self, event)
end

function Bubble:tapped(held)
    if self.on_tap then self.on_tap(held) end
    return true
end

--- What the bubble says now.
function Bubble:set(text)
    if text == self.text then return end
    self.text = text
    -- Even a fast ordinary refresh exits Scribe pen mode and makes the
    -- following stroke wait. While inking, send just the changed text as
    -- small pen updates. Never paint directly over a dialog or lock screen.
    local pen = package.loaded.gzreader_penmode
    local stack, lock = UIManager._window_stack, UIManager._gz_lock
    if pen and pen.on and not pen.queued and not pen.failed and not (lock and lock.prompt)
            and stack[#stack] and stack[#stack].widget == self and self.words_box then
        self:paintTo(Device.screen.bb)
        if pen.ink(Device.screen, { self.changed_box }) then return end
    end
    self:repaint()
end

function Bubble:repaint()
    -- Invisible to getTopmostVisibleWidget so the drawing keeps the pen.
    -- setDirty skips such widgets but still queues a hardware refresh. Mark
    -- only this overlay for painting first, never the drawing underneath.
    UIManager._dirty[self] = true
    UIManager:setDirty(nil, "ui", self.dimen)
end

function Bubble:onShow()
    Bubble.shown = self
    self:repaint()
    -- (the drawing screen: no ink starts under the bubble, and a tap there is the bubble's)
    local ok, Sketch = pcall(require, "gzreader_sketch")
    if ok and type(Sketch) == "table" then Sketch.extra_hole = self.dimen end
end

function Bubble:paintTo(bb)
    local d = self.dimen
    -- (always at its own place on the screen, wherever the window stack says)
    local x, y = d.x, d.y
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    local r = math.floor(d.h / 2)
    bb:paintRoundedRect(x + 3, y + 3, d.w, d.h, Blitbuffer.gray(0.5), r)
    bb:paintRoundedRect(x, y, d.w, d.h, white, r)
    bb:paintBorder(x, y, d.w, d.h, math.max(2, S(2)), black, r)
    local words = TextWidget:new{ text = tostring(self.text or ""), face = Font:getFace("smallinfofontbold", 13), fgcolor = black, max_width = d.w - S(24) }
    local ws = words:getSize()
    -- The centered text can shrink when the digits or the level change.
    local old = self.words_box or ws
    local w, h = math.max(old.w, ws.w), math.max(old.h, ws.h)
    self.changed_box = { x = x + math.floor((d.w - w) / 2), y = y + math.floor((d.h - h) / 2), w = w, h = h }
    self.words_box = { w = ws.w, h = ws.h }
    words:paintTo(bb, x + math.floor((d.w - ws.w) / 2), y + math.floor((d.h - ws.h) / 2))
    words:free()
end

function Bubble:onCloseWidget()
    if Bubble.shown == self then Bubble.shown = nil end
    local Sketch = package.loaded["gzreader_sketch"]
    if type(Sketch) == "table" and Sketch.extra_hole == self.dimen then Sketch.extra_hole = nil end
    UIManager:setDirty("all", "ui", self.dimen)
end

return Bubble
