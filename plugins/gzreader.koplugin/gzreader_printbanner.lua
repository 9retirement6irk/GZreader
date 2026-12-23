--[[
Printing's banner: a strip across the top of the screen that says where a
print is (and has Cancel), in place of the window that had to be waited out.

A print is made and sent by a background process, so the Kindle is free
meanwhile: the book can be read on, a note written. The banner is the top
widget on the screen, which would get every touch and key; it keeps only
taps on itself and hands everything else to what's under it (the book, a
tab, a note), so those go on working. A page turned under it paints it again.

A page that fills the screen stays where it is under the banner: the banner
lies over its top row (the time, the page's name, the battery), so its
toolbars, the bottom ones too, stay where they are and in reach (the owner,
2026-12-16: moving the whole page down cut off the toolbars at its foot).
A smaller window at the top (KOReader's menu, a drop-down) is drawn lower by
the banner's height while it's up, so the row at its top stays in reach: it
has the room below it. A book being read and the drawing screen are never moved.

When the print is done the banner says so for a few seconds and goes; when
it didn't print, it stays until it's tapped.

Downloads use the same strip (gzreader_downloadbanner.lua): `button` names
its key ("Stop", "Hide", "Open"), `on_tap` is a tap anywhere else on it,
`cancel_text` what it says once its key is tapped, and a finished banner's
key runs `on_button` (Open) before it goes. So do Wi-Fi connecting
(gzreader_wifibar.lua) and GZreader updating (gzreader_update.lua): `no_key`
draws no key (installing can't be stopped), and a problem given `after` goes
by itself after that many seconds (a Wi-Fi problem, as ZenOS's own notice did).
And a diagnostic log being sent to the developer (gzreader_reportbar.lua).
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

-- (`modal`: a page opened while it prints goes under the banner, not over it)
local Banner = InputContainer:extend{ name = "print banner", text = "", frac = nil, on_cancel = nil, done = false, modal = true,
    button = nil, on_tap = nil, on_button = nil, cancel_text = nil, no_key = false }

Banner.HEIGHT = 38 -- (thin: about the height of a page's top row of time, name and battery, which it lies over)
-- (a strip is never drawn lower by another: the newer lies over the older, which is back when it goes. Drawn lower, its
-- keys didn't answer where they were seen: a tap there went to the page under it.)
Banner.gz_strip = true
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

--- Pages that stay where they are under the banner: a book being read, the drawing screen.
Banner.STAYS = { ReaderUI = true, gz_drawscreen = true }

Banner.SMALL = 0.7 -- (a window up to this much of the screen's height is drawn lower under the banner; a bigger one stays)

--- How tall a window is (its dimen, else its size; nil when it can't be told).
function Banner.heightOf(w)
    local d = type(w) == "table" and rawget(w, "dimen") or nil
    if type(d) == "table" and tonumber(d.h) then return tonumber(d.h) end
    if type(w) == "table" and type(w.getSize) == "function" then
        local ok, sz = pcall(w.getSize, w)
        if ok and type(sz) == "table" and tonumber(sz.h) then return tonumber(sz.h) end
    end
end

--- The windows to draw lower (pure): those of `stack` ({ widget, x, y } each, bottom first) under
--- `banner` that aren't passing messages, aren't a book being read, aren't lowered already, aren't
--- a page (covers_fullscreen, or more than Banner.SMALL of the screen) and still fit on a screen
--- `screen_h` high once lowered by `h`: a page stays, the banner lies over its top row, and its foot
--- (its toolbars) isn't cut off.
function Banner.toShift(stack, banner, screen_h, h)
    local at
    for i = #stack, 1, -1 do
        if stack[i].widget == banner then at = i; break end
    end
    local out = {}
    for i = 1, (at or 1) - 1 do
        local w = stack[i].widget
        -- (not the drawing screen either, by its name or `gz_no_panel`: it reads the pen and fingers itself, by where things are
        -- on the screen; drawn lower, its toolbar was missed and fingers landed on the page as a pinch)
        if type(w) == "table" and not w.toast and not Banner.STAYS[w.name or ""] and not w.gz_no_panel and not stack[i].gz_print_shift
                and not w.covers_fullscreen and not w.gz_strip then
            -- (only a window that takes up to Banner.SMALL of the screen: a menu or a drop-down, with room under it)
            local wh = Banner.heightOf(w)
            if wh and screen_h and h and wh <= screen_h * Banner.SMALL and (stack[i].y or 0) + wh + h <= screen_h then out[#out + 1] = stack[i] end
        end
    end
    return out
end

--- Draw what's under the banner lower by its height. True when anything moved.
function Banner:shift()
    -- (`no_shift`: a passing notice, or a wait while the Kindle is held: nothing under it is moved for those moments)
    if self.no_shift then return false end
    local list = Banner.toShift(UIManager._window_stack, self, Device.screen:getHeight(), self.dimen.h)
    for _i, win in ipairs(list) do
        win.gz_print_shift = self.dimen.h
        win.y = (win.y or 0) + self.dimen.h
    end
    return #list > 0
end

--- Put everything back where it was.
function Banner.unshift(stack)
    local n = 0
    for _i, win in ipairs(stack) do
        if win.gz_print_shift then
            win.y = (win.y or 0) - win.gz_print_shift
            win.gz_print_shift = nil
            n = n + 1
        end
    end
    return n
end

function Banner:onShow()
    if self:shift() then UIManager:setDirty("all", "ui") end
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

--- Does `text` fit on a finished banner beside its key on this screen, without being cut short?
function Banner.fits(text)
    local room = Device.screen:getWidth() - S(92) - S(10) - S(14) - S(14)
    local tw = TextWidget:new{ text = tostring(text or ""), face = Font:getFace("smallinfofontbold", 13) }
    local w = tw:getSize().w
    tw:free()
    return w <= room
end

function Banner:cancelBox()
    local w = self.dimen.w
    local bw = S(92)
    return w - bw - S(10), S(5), bw, self.dimen.h - S(10) - S(3)
end

--[[ More than one key (`keys`): a bar that asks, as an update that's there does (gzreader_update.lua):

  GZreader 2026.12.21 is available               [ Changelog ] [ Update ] [ Cancel ]

`keys` is a list, left to right, of { text = its label, callback = function(banner) (what a tap on it does: the bar
stays up unless that closes it), strong = true (the answer most give: drawn filled) }. Each key is as wide as its
label needs, and they end at the bar's right edge, where the one key is. A tap beside them is `on_tap`. A bar that's
finished (`finish`) has its one OK again. ]]
Banner.KEY_PAD = 11  -- (beside a key's label, each side)
Banner.KEY_GAP = 7   -- (between two keys)
Banner.KEY_MIN = 58  -- (a key's least width: still easy to tap)
Banner.KEY_EDGE = 10 -- (from the last key to the bar's right edge, as the one key)

--- Where a bar's keys are (pure): `widths` their labels' widths, `bar_w` the bar's, `m` = { pad, gap, min, edge }, all
--- in pixels. Returns { { x = , w = }, … } left to right, and where the first starts.
function Banner.layKeys(widths, bar_w, m)
    local out, total = {}, 0
    for i, lw in ipairs(widths) do
        out[i] = { w = math.max(m.min, lw + 2 * m.pad) }
        total = total + out[i].w + (i > 1 and m.gap or 0)
    end
    local first = bar_w - m.edge - total
    local x = first
    for _i, k in ipairs(out) do
        k.x = x
        x = x + k.w + m.gap
    end
    return out, first
end

--- Which key a tap at `x` is on (pure): its own width and half the gap each side (`slack` more at the two ends); nil beside them.
function Banner.keyAt(boxes, x, gap, slack)
    for i, k in ipairs(boxes) do
        local from = k.x - (i == 1 and slack or gap / 2)
        local to = k.x + k.w + (i == #boxes and slack or gap / 2)
        if x >= from and x < to then return i end
    end
end

--- Where these `keys` are on a bar `bar_w` wide on this screen (Banner.layKeys, their labels measured).
function Banner.keyBoxes(keys, bar_w)
    local widths = {}
    for i, key in ipairs(keys) do
        local tw = TextWidget:new{ text = tostring(key.text or ""), face = Font:getFace("smallinfofontbold", 12) }
        widths[i] = tw:getSize().w
        tw:free()
    end
    return Banner.layKeys(widths, bar_w, { pad = S(Banner.KEY_PAD), gap = S(Banner.KEY_GAP), min = S(Banner.KEY_MIN), edge = S(Banner.KEY_EDGE) })
end

--- Does `text` fit on a bar beside these `keys` on this screen, without being cut short?
function Banner.fitsBeside(text, keys)
    local first = select(2, Banner.keyBoxes(keys, Device.screen:getWidth()))
    local tw = TextWidget:new{ text = tostring(text or ""), face = Font:getFace("smallinfofontbold", 13) }
    local w = tw:getSize().w
    tw:free()
    return w <= first - S(14) - S(14)
end

function Banner:tapped(ges)
    if ges.ges ~= "tap" then return true end
    if self.keys and not self.done then
        local at = Banner.keyAt(Banner.keyBoxes(self.keys, self.dimen.w), ges.pos.x, S(Banner.KEY_GAP), S(10))
        local key = at and self.keys[at]
        if key then
            if type(key.callback) == "function" then key.callback(self) end
        elseif self.on_tap then
            self.on_tap()
        end
        return true
    end
    local x, y, w, h = self:cancelBox()
    local on_key = not self.no_key and ges.pos.x >= x - S(10) and ges.pos.x < x + w + S(10) and ges.pos.y >= y - S(8) and ges.pos.y < y + h + S(8)
    if self.done then
        local run = on_key and self.on_button or nil
        UIManager:close(self)
        if run then run() end
        return true
    end
    if on_key and self.on_cancel and not self.cancelling then
        self.cancelling = true
        self.on_cancel()
        if not self.closed then self:set(self.cancel_text or _("Cancelling…"), self.frac) end
    elseif not on_key and self.on_tap then
        self.on_tap()
    end
    return true
end

--- What the banner says now (and how far: 0 to 1, or nil).
function Banner:set(text, frac)
    if self.closed or (text == self.text and frac == self.frac) then return end
    self.text, self.frac = text, frac
    UIManager:setDirty(self, "ui", self.dimen)
end

--- The print ended: `text` says how; `ok`: gone by itself in a few seconds, else when tapped
--- (or after `after` seconds, when given).
function Banner:finish(text, ok, after)
    self.done, self.ok = true, ok
    self.text, self.frac = text, nil
    UIManager:setDirty(self, "ui", self.dimen)
    if ok or after then
        UIManager:scheduleIn(after or Banner.GONE_AFTER, function()
            if not self.closed then UIManager:close(self) end
        end)
    end
end
Banner.GONE_AFTER = 5

function Banner:paintTo(bb, x, y)
    local Tint = require("gzreader_tint")
    local d = self.dimen
    d.x, d.y = x, y
    -- (a page opened under the banner since: lowered too, drawn again in a moment)
    if not self.closed and self:shift() then
        UIManager:nextTick(function() UIManager:setDirty("all", "ui") end)
    end
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    -- (a problem is the warning colour on a colour screen)
    local col = self.done and not self.ok and Tint.named("warn") or nil
    Tint.box(bb, x, y, d.w, d.h, col, black)
    local bx, by, bw, bh = self:cancelBox()
    -- (a bar that asks: its keys, each as wide as its label, in place of the one)
    local keys = not self.done and type(self.keys) == "table" and #self.keys > 0 and self.keys or nil
    local boxes, first
    if keys then boxes, first = Banner.keyBoxes(keys, d.w) end
    local keyed = not keys and not (self.no_key and not self.done) -- (a finished banner has its OK)
    local label = keyed and TextWidget:new{ text = self.button or (self.done and _("OK") or _("Cancel")), face = Font:getFace("smallinfofontbold", 12), fgcolor = white }
    local words = TextWidget:new{ text = tostring(self.text or ""), face = Font:getFace("smallinfofontbold", 13), fgcolor = white,
        max_width = math.max(S(40), (first or (d.w - (keyed and bw + S(10) or 0))) - S(14) - S(14)) }
    -- (how far it is: a line along the banner's foot, the whole width)
    local th = math.max(3, S(3))
    words:paintTo(bb, x + S(14), y + math.floor((d.h - th - words:getSize().h) / 2))
    if not self.done and self.frac ~= nil then
        bb:paintRect(x, y + d.h - th, d.w, th, Blitbuffer.gray(0.65))
        bb:paintRect(x, y + d.h - th, math.floor(d.w * math.max(0, math.min(1, self.frac))), th, white)
    end
    if label then
        bb:paintBorder(x + bx, y + by, bw, bh, math.max(1, S(1.5)), white, math.floor(bh / 2))
        label:paintTo(bb, x + bx + math.floor((bw - label:getSize().w) / 2), y + by + math.floor((bh - label:getSize().h) / 2))
        label:free()
    end
    for i, box in ipairs(boxes or {}) do
        local key, kx = keys[i], x + box.x
        if key.strong then
            bb:paintRoundedRect(kx, y + by, box.w, bh, white, math.floor(bh / 2))
        else
            bb:paintBorder(kx, y + by, box.w, bh, math.max(1, S(1.5)), white, math.floor(bh / 2))
        end
        local kl = TextWidget:new{ text = tostring(key.text or ""), face = Font:getFace("smallinfofontbold", 12), fgcolor = key.strong and black or white }
        kl:paintTo(bb, kx + math.floor((box.w - kl:getSize().w) / 2), y + by + math.floor((bh - kl:getSize().h) / 2))
        kl:free()
    end
    words:free()
end

function Banner:onCloseWidget()
    self.closed = true
    if self.no_shift then return UIManager:setDirty(nil, "ui", self.dimen) end -- (it moved nothing: nothing to put back)
    if Banner.unshift(UIManager._window_stack) > 0 then
        UIManager:setDirty("all", "ui")
    else
        UIManager:setDirty(nil, "ui", self.dimen)
    end
end

return Banner
