--[[
Messages on the bar across the top (touch screens). The owner, 2026-12-21: "can you move these to the top bar", of the
messages that came up in the middle of the screen while something else was being done: where a book is from the
server, an AI being asked, an audiobook's sleep timer, a planner being made, photos being fetched, a dictionary being
downloaded, a printer being looked for.

Each of these stands in for the window the call showed before, and is shown and closed the same way (UIManager:show,
UIManager:close), so a call changes in one place:

  NB.message(InfoMessage, { text =, timeout = })     for InfoMessage:new{ … }
      no timeout: a wait, until what showed it closes it. Its key is Hide.   Asking Claude to explain…    [ Hide ]
      timeout = 0, or held = true: a wait while the Kindle is held (drawn by forceRePaint, then the work). No key.
      timeout = seconds: a notice, gone after them or at a tap.              Jumped to 62% from Grimmory    [ OK ]
      notice = true, no timeout: a notice that stays until it's tapped away (a notification from the device hub).
      bar = "…": the words for the bar when they aren't the message's own (a title and its words on one line).
  NB.progress{ title =, progress_max = }             for require("gzreader_progress"):new{ … }: how far, and Hide
  NB.ask(text, keys)                                 a question with keys (gzreader_printbanner.lua's `keys`); nil when
                                                     the bar can't ask it, and the caller asks in a window

On a Kindle with keys, and when the words don't fit on one line of the bar, NB.message and NB.progress give the window
they stand in for: the caller's own InfoMessage, made from the same table. A message of several lines is one line on
the bar: its lines joined, or its first line alone when that's what fits ("Downloading the dictionary (12 MB)…",
without "This takes a minute or two.").

The bar is gzreader_printbanner.lua's strip, named "notice banner". Two can be up at once (a question, and a notice
over it): the newer lies over the older.
]]

local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local NB = {
    NAME = "notice banner",
    MAX = 300,   -- (s) a wait nothing closed goes by itself after this (what was asked for never came back)
    HELD = 2,    -- (s) a wait shown while the Kindle is held goes this long after it was shown, once the screen is free again
}

--- Is the bar used here? A touch screen (its keys are tapped), as the download bar.
function NB.on()
    local ok, touch = pcall(function() return require("gzreader_touch").on() end)
    return ok and touch == true
end

--- The strip's widget, or nil if it can't be loaded (then everything here is the window it was before).
local function Banner()
    local ok, B = pcall(require, "gzreader_printbanner")
    if ok and type(B) == "table" then return B end
    -- (Lua keeps a mark on a module that failed to load, and would refuse it from then on)
    if type(package.loaded["gzreader_printbanner"]) ~= "table" then package.loaded["gzreader_printbanner"] = nil end
    return nil
end

--- A message's lines as one (pure).
function NB.line(text)
    return (tostring(text or ""):gsub("%s*\n+%s*", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Do these words fit on one line of the bar on this screen: beside `keys` (a list; an empty one for a bar without a
--- key), else beside the one key?
function NB.fits(text, keys)
    local B = Banner()
    if not B then return false end
    local ok, fits
    if keys then
        if type(B.fitsBeside) ~= "function" then return false end
        ok, fits = pcall(B.fitsBeside, text, keys)
    else
        if type(B.fits) ~= "function" then return false end
        ok, fits = pcall(B.fits, text)
    end
    return ok and fits == true
end

--- What the bar says for a message's `text`: its lines as one when that fits, else its first line when that fits, else
--- nil (it's shown in the middle of the screen, whole). `keys` as NB.fits.
function NB.words(text, keys)
    local whole = NB.line(text)
    if whole == "" then return nil end
    if NB.fits(whole, keys) then return whole end
    local first = tostring(text or ""):match("^%s*([^\n]-)%s*\n")
    if first and first ~= "" and NB.fits(first, keys) then return first end
    return nil
end

--- The window a message was before: the caller's InfoMessage (KOReader's when none is given), from the same table
--- (without what's only for the bar).
local function window(Window, opts)
    local o = {}
    for k, v in pairs(opts) do if k ~= "held" and k ~= "notice" and k ~= "bar" then o[k] = v end end
    return (Window or require("ui/widget/infomessage")):new(o)
end

--- A strip that's closed twice (by its Hide or its time, then by what showed it: KOReader tells a widget it's closing
--- even when it's no longer on the screen) is put away once: the second time would put back what other strips moved.
local function closesOnce(b)
    local closed = b.onCloseWidget
    b.onCloseWidget = function(self, ...)
        if self.closed then return end
        if closed then return closed(self, ...) end
    end
    return b
end

--- The strip `b` closes itself `secs` seconds after it's shown, if it's still up then (the wait is put away when it's
--- closed before that).
local function closeAfter(b, secs)
    local shown, closed = b.onShow, b.onCloseWidget
    local timer
    b.onShow = function(self, ...)
        timer = function()
            timer = nil
            if not self.closed then UIManager:close(self) end
        end
        UIManager:scheduleIn(secs, timer)
        if shown then return shown(self, ...) end
    end
    b.onCloseWidget = function(self, ...)
        if timer then UIManager:unschedule(timer); timer = nil end
        if closed then return closed(self, ...) end
    end
end

--- For Window:new(opts) (`Window`: the caller's InfoMessage): the bar when it's used here and the words fit, else that
--- message. Not shown yet: the caller shows it, and closes it, as it did the message.
function NB.message(Window, opts)
    opts = type(opts) == "table" and opts or { text = opts }
    if not NB.on() then return window(Window, opts) end
    local timeout = tonumber(opts.timeout)
    local held = timeout == 0 or opts.held == true
    local timed = not held and timeout ~= nil and timeout > 0
    local notice = timed or (not held and opts.notice == true)
    -- (a wait while the Kindle is held has no key: the whole line is its words)
    local text
    if type(opts.bar) == "string" then
        -- (its own words for the bar: all of them, or it's the message in the middle)
        text = NB.line(opts.bar)
        if text == "" or not NB.fits(text, held and {} or nil) then text = nil end
    else
        text = NB.words(opts.text, held and {} or nil)
    end
    local B = text and Banner()
    if not B then return window(Window, opts) end
    local b
    if notice then
        -- (said, as a bar that's finished: its OK, gone after its seconds or at a tap; a passing notice moves nothing under it)
        if timed then
            b = B:new{ name = NB.NAME, text = text, done = true, ok = true, no_shift = true }
            closeAfter(b, timeout)
        else
            -- (one that stays until it's tapped away: nothing's going on under it, so a download's bar comes over it)
            b = B:new{ name = NB.NAME, text = text, done = true, ok = true, gz_asks = true }
        end
        return closesOnce(b)
    end
    if held then
        b = B:new{ name = NB.NAME, text = text, no_key = true, no_shift = true }
    elseif opts.dismissable == false then
        b = B:new{ name = NB.NAME, text = text, no_key = true }
    else
        b = B:new{ name = NB.NAME, text = text, button = _("Hide") }
        b.on_cancel = function()
            UIManager:close(b)
            if type(opts.dismiss_callback) == "function" then opts.dismiss_callback() end
        end
    end
    -- (what shows it closes it; this is for when that never happens: the work stopped with an error, Wi-Fi never came)
    closeAfter(b, held and NB.HELD or NB.MAX)
    return closesOnce(b)
end

--- For require("gzreader_progress"):new(opts): the bar saying `opts.title` and how far it is, with Hide, where the bar
--- is used; else the window. It has the window's show(), reportProgress(done) and dismiss_callback (Hide runs it), and
--- is closed as the window is. A long title is cut short on the bar; the line along its foot still says how far.
function NB.progress(opts)
    local B = NB.on() and Banner()
    if not B then return require("gzreader_progress"):new(opts) end
    local size = require("gzreader_progress").size
    local title = NB.line(opts.title):gsub("\u{2026}$", "")
    local total = tonumber(opts.progress_max)
    if total and total <= 0 then total = nil end
    local b
    b = B:new{ name = NB.NAME, text = title, frac = total and 0 or nil, button = _("Hide") }
    b.on_cancel = function()
        local hidden = b.dismiss_callback
        UIManager:close(b)
        if type(hidden) == "function" then hidden() end
    end
    b.show = function(self) UIManager:show(self) end
    b.reportProgress = function(self, done)
        done = tonumber(done) or 0
        if total then
            local frac = math.max(0, math.min(1, done / total))
            self:set(title .. " \u{00B7} " .. T(_("%1% of %2"), math.floor(frac * 100), size(total)), frac)
        elseif done > 0 then
            self:set(title .. " \u{00B7} " .. T(_("%1 so far"), size(done)), nil)
        end
    end
    return closesOnce(b)
end

--- A question on the bar: `text` and its `keys`, { { text =, callback =, strong = }, … } left to right. A tap on a key
--- puts the bar away, then does what the key is for. Shown at once. Returns the bar; nil where the bar isn't used or
--- the words don't fit beside the keys (the caller asks in a window, as before).
function NB.ask(text, keys)
    if not NB.on() or type(keys) ~= "table" or #keys == 0 then return nil end
    text = NB.line(text)
    if text == "" or not NB.fits(text, keys) then return nil end
    local B = Banner()
    if not B then return nil end
    local b
    local list = {}
    for i, key in ipairs(keys) do
        list[i] = { text = key.text, strong = key.strong, callback = function()
            UIManager:close(b)
            if type(key.callback) == "function" then key.callback() end
        end }
    end
    -- (`gz_asks`: nothing's going on under it, so a download's bar doesn't wait for it)
    b = closesOnce(B:new{ name = NB.NAME, text = text, keys = list, gz_asks = true })
    UIManager:show(b)
    return b
end

return NB
