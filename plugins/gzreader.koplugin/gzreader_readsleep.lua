--[[--
A sleep timer for reading aloud: a narrated book's own narration
(gzreader_narration.lua) and the Kindle's voice (gzreader_tts.lua).

In a book, the quick panel has Sleep timer beside Read aloud: 15, 30, 45 or 60
minutes, or Off. When the time is up, whichever is reading stops and a note says
so. The timer runs from when it's set; its tile shows the minutes left.

- Stopping Read aloud yourself turns the timer off (the next time you start it,
  it isn't cut short by an old timer).
- A narrated book stopping by itself to prepare its next chapter keeps it.
- One timer for both: there is one voice at a time.
(The audiobook player has its own: gzreader_audiobook.lua.)
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local RS = {
    CHOICES = { 15, 30, 45, 60 },
    at = nil,     -- when it's up (os.time), or nil
    stop = nil,   -- what stops the reading: set with the timer
    task = nil,
}

local function UIManager() return require("ui/uimanager") end

--- Minutes left (rounded up), or nil with no timer. `now`: os.time() (tests).
function RS.left(now)
    if not RS.at then return nil end
    local s = RS.at - (now or os.time())
    if s <= 0 then return 0 end
    return math.ceil(s / 60)
end

--- The tile's words: "Sleep timer", or "Sleep: 12 min".
function RS.label(now)
    local left = RS.left(now)
    if not left then return _("Sleep timer") end
    return T(_("Sleep: %1 min"), math.max(1, left))
end

function RS.cancel(why)
    if RS.task then UIManager():unschedule(RS.task) end
    if RS.at then Log.info("read aloud: sleep timer off", why and ("(" .. why .. ")") or "") end
    RS.at, RS.stop, RS.task = nil, nil, nil
end

--- Is it up? (Also when the Kindle slept through it.) → true when it stopped the reading.
function RS.check(now)
    if not RS.at then return false end
    now = now or os.time()
    if now < RS.at then
        -- (woken early: wait for the rest)
        if RS.task then
            UIManager():unschedule(RS.task)
            UIManager():scheduleIn(RS.at - now, RS.task)
        end
        return false
    end
    local stop = RS.stop
    if RS.task then UIManager():unschedule(RS.task) end -- (looked at when the Kindle woke: its task isn't left waiting)
    RS.at, RS.stop, RS.task = nil, nil, nil
    local ok, was_reading = pcall(function() return stop and stop() end)
    if not ok then Log.warn("read aloud: sleep timer:", tostring(was_reading)) end
    if ok and was_reading then
        Log.info("read aloud: stopped by the sleep timer")
        UIManager():show(require("ui/widget/infomessage"):new{ text = _("Sleep timer: reading aloud stopped."), timeout = 4 })
        return true
    end
    return false
end

--- Stop reading in `minutes`. `stop()`: stops whichever is reading; → true when something was.
function RS.set(minutes, stop, now)
    RS.cancel()
    minutes = tonumber(minutes)
    if not minutes or minutes <= 0 then return false end
    RS.at = (now or os.time()) + math.floor(minutes * 60)
    RS.stop = stop
    RS.task = function() RS.check() end
    UIManager():scheduleIn(minutes * 60, RS.task)
    Log.info("read aloud: sleep timer set,", minutes, "min")
    return true
end

--- Read aloud stopped by the reader: the timer goes with it.
function RS.stoppedByYou()
    if RS.at then RS.cancel("reading stopped") end
end

--- What stops the reading in the book open in `ui` (the narration, or the plugin's voice reader).
function RS.stopper(plugin, ui)
    return function()
        local was = false
        local okn, N = pcall(require, "gzreader_narration")
        local reader = okn and ((N.current and N.current.playing and N.current) or (N.pending and N.pending.autoplay and N.pending))
        if reader and (not ui or reader.ui == ui) then
            N.stop("the sleep timer")
            was = true
        end
        local tts = plugin and plugin.tts
        if tts and tts.active then
            tts:stop()
            was = true
        end
        return was
    end
end

--- The tile's box: 15, 30, 45, 60 minutes, Off. `after()`: when one is chosen.
function RS.choose(plugin, ui, after)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function pick(v)
        return function()
            UIManager():close(dialog)
            if v then RS.set(v, RS.stopper(plugin, ui)) else RS.cancel("turned off") end
            if after then after() end
        end
    end
    local left = RS.left()
    local rows = {}
    for _i, m in ipairs(RS.CHOICES) do
        rows[#rows + 1] = { { text = T(_("%1 minutes"), m), align = "left", callback = pick(m) } }
    end
    rows[#rows + 1] = { { text = left and T(_("Off (%1 min left)"), math.max(1, left)) or _("Off"), align = "left", callback = pick(nil) } }
    dialog = ButtonDialog:new{ title = _("Stop reading aloud in"), buttons = rows }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager():show(dialog)
    return dialog
end

--- The quick panel's tile, beside Read aloud.
function RS.tile(plugin, ui)
    return { id = "readsleep", icon = "sleep", label = RS.label(), on = RS.at ~= nil, run = function() RS.choose(plugin, ui) end }
end

return RS
