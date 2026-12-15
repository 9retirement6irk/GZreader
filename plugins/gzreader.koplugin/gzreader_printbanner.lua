--[[
Printing's banner: a strip across the top of the screen that says where a
print is (and has Cancel), in place of the window that had to be waited out.

A print is made and sent by a background process, so the Kindle is free
meanwhile: the book can be read on, a note written. The banner is the top
widget on the screen, which would get every touch and key; it keeps only
taps on itself and hands everything else to what's under it (the book, a
tab, a note), so those go on working. A page turned under it paints it again.

When the print is done the banner says so for a few seconds and goes; when
it didn't print, it stays until it's tapped.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local function S(n) return Device.screen:scaleBySize(n) end

local Banner = InputContainer:extend{ name = "print banner", text = "", frac = nil, on_cancel = nil, done = false }

Banner.HEIGHT = 60
Banner.KEPT = { tap = true, hold = true, double_tap = true, hold_release = true } -- (a swipe from the top still opens the quick panel)

--- Is `ges` the banner's own (pure): a tap or hold on a strip `h` high at the top?
function Banner.owns(ges, h)
    if type(ges) ~= "table" or not Banner.KEPT[ges.ges] then return false end
    local y = type(ges.pos) == "table" and tonumber(ges.pos.y)
    return type(y) == "number" and y < h
end

--- How far a print is, 0 to 1, from the background process's word (pure): `raw` ("page 3",
--- "sending 2 4", "sending", "waiting"), `total` pages when known; nil when it can't be said.
function Banner.fraction(raw, total)
    raw = tostring(raw or "")
    local page = tonumber(raw:match("^page (%d+)"))
    if page and total and total > 0 then return math.min(0.6, 0.6 * (page - 1) / total + 0.05) end
    local i, n = raw:match("^sending (%d+) (%d+)")
    if i then return 0.6 + 0.35 * (tonumber(i) - 1) / math.max(1, tonumber(n)) end
    if raw == "sending" then return 0.7 end
    if raw == "waiting" then return 0.95 end
    return nil
end

function Banner:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Device.screen:getWidth(), h = S(Banner.HEIGHT) }
end

--- What's under the banner on the screen (the first widget below it that isn't a passing message).
function Banner:under()
    local stack = UIManager._window_stack
    local at
    for i = #stack, 1, -1 do
        if stack[i].widget == self then at = i; break end
    end
    for i = (at or #stack + 1) - 1, 1, -1 do
        if not stack[i].widget.toast then return stack[i].widget end
    end
end

function Banner:handleEvent(event)
    if type(event) == "table" and event.handler == "onGesture" and type(event.args) == "table" and Banner.owns(event.args[1], self.dimen.h) then
        return self:tapped(event.args[1])
    end
    -- (a message to every widget on the screen — close, flush, suspend — comes here through the screen's own
    -- rounds as well; only what's meant for the top widget is handed down)
    if type(event) == "table" and (event.handler == "onGesture" or event.handler == "onKeyPress" or event.handler == "onKeyRepeat" or event.handler == "onKeyRelease") then
        local w = self:under()
        if w and w.handleEvent then return w:handleEvent(event) end
        return false
    end
    return InputContainer.handleEvent(self, event)
end

function Banner:cancelBox()
    local w = self.dimen.w
    local bw = S(108)
    return w - bw - S(12), S(8), bw, self.dimen.h - S(16)
end

function Banner:tapped(ges)
    if ges.ges ~= "tap" then return true end
    if self.done then UIManager:close(self); return true end
    local x, y, w, h = self:cancelBox()
    if ges.pos.x >= x - S(10) and ges.pos.x < x + w + S(10) and ges.pos.y >= y - S(8) and ges.pos.y < y + h + S(8) and self.on_cancel and not self.cancelling then
        self.cancelling = true
        self.on_cancel()
        self:set(_("Cancelling…"), self.frac)
    end
    return true
end

--- What the banner says now (and how far: 0 to 1, or nil).
function Banner:set(text, frac)
    if text == self.text and frac == self.frac then return end
    self.text, self.frac = text, frac
    UIManager:setDirty(self, "ui", self.dimen)
end

--- The print ended: `text` says how; `ok`: gone by itself in a few seconds, else when tapped.
function Banner:finish(text, ok)
    self.done, self.ok = true, ok
    self.text, self.frac = text, nil
    UIManager:setDirty(self, "ui", self.dimen)
    if ok then
        UIManager:scheduleIn(Banner.GONE_AFTER, function()
            if not self.closed then UIManager:close(self) end
        end)
    end
end
Banner.GONE_AFTER = 5

function Banner:paintTo(bb, x, y)
    local Tint = require("gzreader_tint")
    local d = self.dimen
    d.x, d.y = x, y
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    -- (a problem is the warning colour on a colour screen)
    local col = self.done and not self.ok and Tint.named("warn") or nil
    Tint.box(bb, x, y, d.w, d.h, col, black)
    local bx, by, bw, bh = self:cancelBox()
    local label = TextWidget:new{ text = self.done and _("OK") or _("Cancel"), face = Font:getFace("smallinfofontbold", 14), fgcolor = white }
    local words = TextWidget:new{ text = tostring(self.text or ""), face = Font:getFace("smallinfofontbold", 15), fgcolor = white,
        max_width = d.w - bw - S(12) - S(16) - S(16) }
    local has_bar = not self.done and self.frac ~= nil
    local wy = y + math.floor((d.h - words:getSize().h - (has_bar and S(10) or 0)) / 2)
    words:paintTo(bb, x + S(16), wy)
    if has_bar then
        local tw, th = d.w - bw - S(12) - S(32), math.max(3, S(5))
        local ty = wy + words:getSize().h + S(5)
        bb:paintRect(x + S(16), ty, tw, th, Blitbuffer.gray(0.65))
        bb:paintRect(x + S(16), ty, math.floor(tw * math.max(0, math.min(1, self.frac))), th, white)
    end
    bb:paintBorder(x + bx, y + by, bw, bh, math.max(2, S(2)), white, math.floor(bh / 2))
    label:paintTo(bb, x + bx + math.floor((bw - label:getSize().w) / 2), y + by + math.floor((bh - label:getSize().h) / 2))
    label:free(); words:free()
end

function Banner:onCloseWidget()
    self.closed = true
    UIManager:setDirty(nil, "ui", self.dimen)
end

return Banner
