--[[
Send to the developer's bar: the diagnostic log being sent says so on the same
strip across the top of the screen that printing and downloads have
(gzreader_printbanner.lua), in place of messages in the middle of the screen.
The owner, 2026-12-21: "make sending debug reports show up in a bar at the top
like downloads do".

  Sending the diagnostic log to the developer…                    [ Hide ]
  Sending the diagnostic log · part 3 of 8                        [ Hide ]
  Diagnostic log sent to the developer. Thank you!        (gone after 5 s)
  Sent 6 of the 8 parts…                           [ OK ]  (until it's tapped)

- The log is put together and sent by a background process (main.lua's
  Grimmory:sendLogToDeveloper), so the Kindle is free meanwhile. That process
  notes which part it's sending in a small file (RB.note: two numbers), and
  the bar looks at it every second: "part 3 of 8", and a line along its foot.
  Sent in GZreader's own process instead (another background job is running):
  RB.now says each part on the bar as it goes.
- Hide puts the bar away; the sending goes on, and what came of it is still
  said on the bar.
- What came of it: sent, for a few seconds; a problem (parts refused, the
  connection lost, nothing sent), until it's tapped. One too long for the bar
  (its reason would be cut off) is said in the middle of the screen, as before.
- While it's up, the download bar waits (one strip at a time).

Touch screens only, as the download bar: its key is tapped. Kindles with keys
keep the messages.
]]

local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local RB = {
    banner = nil,
    state = nil, -- "sending" from RB.start until RB.finish (the bar may be hidden meanwhile)
    POLL = 1,    -- (s) how often the bar looks at which part is going
    MAX = 330,   -- (s) a sending bar goes after this at most (the background process is stopped after 300)
}

--- Is the bar used here? A touch screen (its key is tapped).
function RB.on()
    local ok, touch = pcall(function() return require("gzreader_touch").on() end)
    return ok and touch == true
end

--- Where the background process notes the part it's sending.
function RB.path()
    return require("datastorage"):getDataDir() .. "/cache/report-part"
end

--- (in the background process) Part `k` of `n` is about to go: noted for the bar.
function RB.note(k, n)
    k, n = tonumber(k), tonumber(n)
    if not k or not n then return end
    local f = io.open(RB.path(), "w")
    if not f then return end
    f:write(string.format("%d %d\n", k, n))
    f:close()
end

--- The part noted last: k, n; nil when there's none (the log is still being put together) or it can't be read.
function RB.read()
    local f = io.open(RB.path(), "r")
    if not f then return nil end
    local s = f:read(40)
    f:close()
    local k, n = tostring(s or ""):match("^(%d+) (%d+)\n")
    k, n = tonumber(k), tonumber(n)
    if not k or not n or k < 1 or k > n then return nil end
    return k, n
end

--- What the bar says while it's being sent (pure): the text, and how far (0 to 1; nil before the first part).
function RB.words(k, n)
    if not k or not n or n < 1 then return _("Sending the diagnostic log to the developer…"), nil end
    return T(_("Sending the diagnostic log \u{00B7} part %1 of %2"), k, n), math.max(0, math.min(1, (k - 1) / n))
end

local function close()
    local b = RB.banner
    RB.banner = nil
    if b and not b.closed then UIManager:close(b) end
end

--- Put the bar away, and forget a send that never said how it ended.
function RB.close()
    RB.state = nil
    close()
end

--- Hide: the bar goes, the sending goes on (what came of it is still said).
function RB.hide()
    close()
end

--- A strip of the report's, saying `text`. However it goes (its key, a tap, its few seconds over, another one in
--- its place), a download waiting for its bar gets it then.
local function strip(text, opts)
    opts = opts or {}
    opts.name, opts.text = "report banner", text
    local b = require("gzreader_printbanner"):new(opts)
    local closing = b.onCloseWidget
    b.onCloseWidget = function(self, ...)
        if RB.banner == self then RB.banner = nil end
        UIManager:nextTick(function() pcall(function() require("gzreader_downloadbanner").update() end) end)
        if closing then return closing(self, ...) end
    end
    RB.banner = b
    UIManager:show(b)
    return b
end

--- The sending starts: the bar says so, then follows the parts as the background process notes them. False when
--- the bar isn't used here (the caller shows its message).
function RB.start()
    if not RB.on() then return false end
    os.remove(RB.path()) -- (the last send's)
    close()
    local text, frac = RB.words()
    local b = strip(text, { frac = frac, button = _("Hide"), on_cancel = RB.hide })
    RB.state = "sending"
    local waited = 0
    local function tick()
        if RB.banner ~= b or b.closed or RB.state ~= "sending" then return end
        waited = waited + RB.POLL
        if waited >= RB.MAX then return RB.close() end
        local k, n = RB.read()
        if k then b:set(RB.words(k, n)) end
        UIManager:scheduleIn(RB.POLL, tick)
    end
    UIManager:scheduleIn(RB.POLL, tick)
    return true
end

--- Part `k` of `n` is about to go, sent in GZreader's own process (nothing else draws meanwhile): on the bar at once.
function RB.now(k, n)
    local b = RB.banner
    if not b or b.closed or RB.state ~= "sending" then return end
    b:set(RB.words(tonumber(k), tonumber(n)))
    UIManager:forceRePaint()
end

--- Would `text` fit on the bar?
function RB.fits(text)
    local ok, B = pcall(require, "gzreader_printbanner")
    if not ok or type(B) ~= "table" or type(B.fits) ~= "function" then return true end
    local okf, fits = pcall(B.fits, text)
    return not okf or fits == true
end

--- What came of it (`text`), on the bar: for a few seconds when it's `ok`, else until it's tapped. False when the
--- bar isn't used here, or `text` is too long for it: the caller says it in a message, as before.
function RB.finish(text, ok)
    os.remove(RB.path())
    RB.state = nil
    close() -- (the bar that said it was being sent)
    if not RB.on() or not RB.fits(text) then return false end
    strip(text):finish(text, ok == true)
    return true
end

return RB
