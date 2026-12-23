--[[
Wi-Fi's bar: connecting says so on the same strip across the top of the
screen that printing and downloads have (gzreader_printbanner.lua), in place
of messages in the middle of the screen. The owner, 2026-12-21: "make
connecting to WiFi and updating GZreader show as a bar at the top like
printing and downloading does".

  Connecting to Wi-Fi…                                          [ Hide ]
  Connected to Example Net                           (gone after 3 s)
  Error connecting to the network                    (gone after 8 s)

Where it comes from:
- GZreader turning Wi-Fi on for something you asked for (Net.run: browsing,
  a download, an update): KOReader's "Connecting to Wi-Fi…" goes on the bar,
  which goes once Wi-Fi is connected (what you asked for carries on), or
  says it couldn't connect (KOReader's "Error connecting to the network").
- The quick panel's Wi-Fi tile and Settings → Wi-Fi → On (Net.setMode):
  KOReader's "Turning on Wi-Fi…", "Scanning for networks…", "Connecting to
  network …" go on the bar; it goes once Wi-Fi is connected.
- ZenOS's notices (its network list, a problem found after connecting):
  "Turning on Wi-Fi…", "Connected to …", a problem. ZenOS still decides what
  to say and when: only where it's said changes.
"Hide connection alerts" (ZenOS) still hides the everyday ones: no bar for
them, problems still said. A problem too long for the bar (its reason would
be cut off) is said in the middle of the screen, as before. Background
connections (syncing) stay quiet, as before.

Touch screens only, as the download bar: its key is tapped. A connecting bar
watches the connection, so it goes by itself however the attempt ends. While
it's up, the download bar waits.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local WB = {
    banner = nil,
    state = nil,      -- "connecting" while it's trying, "said" for a result
    source = nil,     -- who said it's connecting: "koreader" (says nothing more once connected), "zenos" (says so), "gz"
    catching = false, -- KOReader's Wi-Fi messages said on the bar (while Net.run's connection is made)
    mode = nil,       -- what's being caught now: "on" (turning Wi-Fi on: routine messages and problems), "check" (its check)
    quiet = false,    -- the everyday messages being caught aren't shown at all ("Hide connection alerts")
    POLL = 1,         -- (s) how often a connecting bar looks at the connection
    SETTLE = 2,       -- (s) connected this long: a bar KOReader started goes (nothing more is said)
    ZEN_SETTLE = 25,  -- (s) …one ZenOS started, if ZenOS hasn't said "Connected to …" by then (its checks come first)
    IDLE = 5,         -- (s) neither connected nor trying this long: the attempt ended without a word
    MAX = 100,        -- (s) a connecting bar goes after this at most (Net.run gives up after 90)
    SAID_FOR = 3,     -- (s) "Connected to …"
    PROBLEM_FOR = 8,  -- (s) a problem (as ZenOS's notice)
    PROBLEM_MIN = 5,  -- (s) …at least
}

--- Is the bar used here? A touch screen (its key is tapped).
function WB.on()
    local ok, touch = pcall(function() return require("gzreader_touch").on() end)
    return ok and touch == true
end

local function NM() return require("ui/network/manager") end

--- "Hide connection alerts" (ZenOS): the everyday Wi-Fi messages aren't shown.
function WB.alertsHidden()
    local ok, hidden = pcall(function() return require("modules/global/patches/connection_alerts").hidden() end)
    return ok and hidden == true
end

--- Would `text` fit on the bar (else it's said where it was, in the middle of the screen)?
function WB.fits(text)
    local ok, B = pcall(require, "gzreader_printbanner")
    if not ok or type(B) ~= "table" or type(B.fits) ~= "function" then return true end
    local okf, fits = pcall(B.fits, text)
    return not okf or fits == true
end

-- The strips across the top: never taken for a message.
local STRIPS = { ["print banner"] = true, ["download banner"] = true, ["wifi banner"] = true, ["update banner"] = true,
    ["report banner"] = true }

--- A message (KOReader's InfoMessage, ZenOS's toast): words and nothing to choose.
function WB.isMessage(w)
    return type(w) == "table" and type(w.text) == "string" and not w.buttons and not w.ok_callback
        and not STRIPS[w.name or ""] and not w.gz_strip -- (any strip, whatever it's called: gzreader_noticebar.lua's too)
end

local function after_close()
    -- (a download waiting for its bar: now)
    pcall(function() require("gzreader_downloadbanner").update() end)
end

--- Put the bar away.
function WB.close()
    local b = WB.banner
    WB.banner, WB.state, WB.source, WB.catching = nil, nil, nil, false
    if b and not b.closed then UIManager:close(b) end
    after_close()
end

local function strip(text, opts)
    local B = require("gzreader_printbanner")
    opts = opts or {}
    opts.name, opts.text = "wifi banner", text
    local b = B:new(opts)
    WB.banner = b
    UIManager:show(b)
    return b
end

local function connectedNow()
    local nm = NM()
    local ok, on = pcall(nm.isConnected, nm)
    return ok and on == true
end

local function tryingNow()
    local nm = NM()
    local Net = package.loaded["gzreader_net"]
    if type(Net) == "table" and Net.connecting ~= nil then return true end
    if type(nm.isWifiChanging) == "function" then
        local ok, changing = pcall(nm.isWifiChanging, nm)
        if ok then return changing == true end
    end
    return nm.pending_connection == true
end

--- While a bar says it's connecting: gone once Wi-Fi is connected (at once when KOReader started it; when ZenOS did,
--- or GZreader's own connection still waits, if nothing has been said by then), once it's neither connected nor
--- trying, and after WB.MAX at most.
local function watch(b)
    local waited, connected_for, idle_for = 0, 0, 0
    local function tick()
        if WB.banner ~= b or b.closed or WB.state ~= "connecting" then return end
        waited = waited + WB.POLL
        local on, trying = connectedNow(), tryingNow()
        connected_for = on and connected_for + WB.POLL or 0
        idle_for = (not on and not trying) and idle_for + WB.POLL or 0
        -- (GZreader's own: Net.run says when it's connected, once there's a route out; a connection KOReader dropped its
        -- word for, a previous attempt still going, doesn't keep the bar up for the 90 s Net.run waits)
        local settle = (WB.source == "zenos" or (WB.source == "gz" and trying)) and WB.ZEN_SETTLE or WB.SETTLE
        if connected_for >= settle or idle_for >= WB.IDLE or waited >= WB.MAX then
            return WB.close()
        end
        UIManager:scheduleIn(WB.POLL, tick)
    end
    UIManager:scheduleIn(WB.POLL, tick)
end

--- Wi-Fi is being turned on: the bar says `text` (shown, or the one up changed). `source`: who says so (WB.source).
function WB.connecting(text, source)
    text = text or _("Connecting to Wi-Fi…")
    local b = WB.banner
    if b and (b.closed or b.done) then
        if not b.closed then UIManager:close(b) end
        b = nil
    end
    WB.state, WB.source = "connecting", source or WB.source or "gz"
    if b then
        b:set(text, nil)
        return b
    end
    b = strip(text, { button = _("Hide"), on_cancel = function() WB.close() end })
    watch(b)
    return b
end

local function finish(text, ok, after)
    local b = WB.banner
    -- (one said already: a bar of its own, with its own few seconds)
    if b and b.done and not b.closed then UIManager:close(b) end
    if not b or b.closed or b.done then b = strip(text) end
    WB.state, WB.source, WB.catching = "said", nil, false
    b.button, b.on_cancel = nil, nil -- (finished: OK)
    b:finish(text, ok, after)
    -- (gone by itself after `after`: the download bar then)
    UIManager:scheduleIn((after or 0) + 0.5, function()
        if WB.banner == b and b.closed then WB.banner, WB.state = nil, nil; after_close() end
    end)
    return b
end

--- Connected: said for a moment (`text`, "Connected to …").
function WB.connected(text)
    return finish(text, true, WB.SAID_FOR)
end

--- GZreader's own connection is made (Net.run): its bar goes, and what was asked for carries on. A bar ZenOS or
--- KOReader started ends its own way (ZenOS says "Connected to …"; KOReader's goes once connected, by the watch).
function WB.done()
    if WB.state == "connecting" and WB.source == "gz" then WB.close() end
end

--- It couldn't connect, or something's wrong with the connection: said for a few seconds (in the warning colour).
function WB.failed(text, after)
    return finish(text or _("Error connecting to the network"), false, math.max(tonumber(after) or WB.PROBLEM_FOR, WB.PROBLEM_MIN))
end

--- Net.run gave up waiting: said on its bar, unless something was said already (or Wi-Fi is connected after all:
--- the bar just goes).
function WB.gaveUp()
    if WB.state ~= "connecting" or WB.source ~= "gz" then return end
    if connectedNow() then return WB.close() end
    WB.failed()
end

-- KOReader's everyday messages while Wi-Fi is turned on (the one naming the network: tagged "NetworkMgr").
local function everyday(w)
    return w.text == _("Connecting to Wi-Fi…") or w.text == _("Turning on Wi-Fi…") or w.text == _("Scanning for networks…")
        or w.tag == "NetworkMgr"
end

--- A message KOReader shows while the bar is catching them: said on the bar and kept off the screen (true), or left to
--- be shown (false).
function WB.catch(w)
    if not WB.catching or not WB.isMessage(w) then return false end
    if everyday(w) then
        w.invisible = true -- (KOReader closes it later: nothing to refresh)
        if WB.quiet then return true end
        -- (the one naming the network: "Connecting to network …" on a Kindle, still connecting; "Connected to network …"
        -- elsewhere)
        if w.tag == "NetworkMgr" and not (Device.isKindle and Device:isKindle()) then
            WB.connected(w.text)
        else
            WB.connecting(w.text, WB.source == "gz" and "gz" or "koreader")
        end
        return true
    end
    if WB.mode == "check" then
        -- (the connectivity check says only this)
        if w.text ~= _("Error connecting to the network") then return false end
        w.invisible = true
        WB.failed(w.text)
        return true
    end
    -- anything else said while Wi-Fi is turned on is a problem ("Connection failed", a scan's error)
    if not WB.fits(w.text) then
        WB.close() -- (said where it was: its reason would be cut off on the bar)
        return false
    end
    w.invisible = true
    WB.failed(w.text:match("%S") and w.text or nil, w.timeout) -- (no words: the usual ones)
    return true
end

--- fn(...) with KOReader's Wi-Fi messages caught (WB.catch) as `mode` ("on", "check"); what it returns.
function WB.quietly(mode, fn, ...)
    local show, was = UIManager.show, WB.mode
    WB.mode = mode
    UIManager.show = function(um, w, ...)
        if WB.catch(w) then return end
        return show(um, w, ...)
    end
    local res = { pcall(fn, ...) }
    UIManager.show, WB.mode = show, was
    if not res[1] then error(res[2], 0) end
    return unpack(res, 2, table.maxn(res))
end

--- KOReader's connectivity check (every 0.25 s while connecting) says when it gives up: caught while the bar catches.
--- (Not while a check is waiting to run: it's taken off the timer by the function's name, and its next round would
--- be missed.)
function WB.wrapCheck()
    local nm = NM()
    if type(nm.connectivityCheck) ~= "function" or nm.connectivityCheck == WB._check or nm.pending_connectivity_check then return end
    local orig = nm.connectivityCheck
    WB._check = function(...)
        if not WB.catching then return orig(...) end
        return WB.quietly("check", orig, ...)
    end
    nm.connectivityCheck = WB._check
end

--- Net.run turning Wi-Fi on for something you asked for (`turn_on()`: KOReader's connect-and-wait), its messages on the
--- bar. What turn_on returns.
function WB.turnOn(turn_on)
    WB.quiet = false -- (asked for: said whatever "Hide connection alerts" says, as KOReader's message was)
    WB.connecting(_("Connecting to Wi-Fi…"), "gz")
    WB.catching = true
    pcall(WB.wrapCheck)
    return WB.quietly("on", turn_on)
end

--- The quick panel's tile or Settings → Wi-Fi turning Wi-Fi on (`switch()`: KOReader's toggle), its messages on the
--- bar; nothing on it for the everyday ones with "Hide connection alerts". What switch returns.
function WB.switchOn(switch)
    WB.quiet = WB.alertsHidden()
    WB.catching = true
    local res = { pcall(WB.quietly, "on", switch) }
    -- (connecting goes on after the toggle: its check says nothing more; the bar goes once connected)
    if WB.state ~= "connecting" then WB.catching = false end
    WB.quiet = false
    if not res[1] then error(res[2], 0) end
    return unpack(res, 2, table.maxn(res))
end

--- What ZenOS says (NetworkMgr:showWifiNotice), on the bar: Turning on (`starting`), connected (`routine`), a problem.
function WB.notice(text, timeout, routine, starting)
    if starting then return WB.connecting(text, "zenos") end
    if routine then return finish(text, true, math.max(tonumber(timeout) or 0, WB.SAID_FOR)) end
    return WB.failed(text, timeout)
end

--- ZenOS's notices on the bar (touch screens). ZenOS's own showWifiNotice still runs (what it's about to say, "Hide
--- connection alerts"): its message is kept off the screen and said on the bar. A problem too long for the bar is
--- left to ZenOS. Done again when ZenOS has put its own back (Net's wrapToggles calls this).
function WB.wrapNotices()
    local nm = NM()
    if type(nm.showWifiNotice) == "function" and nm.showWifiNotice ~= WB._notice then
        local orig = nm.showWifiNotice
        WB._notice = function(self, text, timeout, routine)
            local starting = WB.starting
            if not WB.on() or type(text) ~= "string" or not (starting or routine or WB.fits(text)) then
                if not starting and not routine and WB.on() then WB.close() end -- (said in the middle: no bar beside it)
                return orig(self, text, timeout, routine)
            end
            local said = false
            local show = UIManager.show
            UIManager.show = function(um, w, ...)
                if not said and WB.isMessage(w) and w.text == text then
                    said = true
                    w.invisible = true -- (ZenOS closes it later: nothing to refresh)
                    return
                end
                return show(um, w, ...)
            end
            local ok, err = pcall(orig, self, text, timeout, routine)
            UIManager.show = show
            if not ok then error(err, 0) end
            if said then WB.notice(text, timeout, routine, starting) end
        end
        nm.showWifiNotice = WB._notice
    end
    if type(nm.showWifiStarting) == "function" and nm.showWifiStarting ~= WB._starting then
        local orig = nm.showWifiStarting
        WB._starting = function(...)
            WB.starting = true
            local ok, err = pcall(orig, ...)
            WB.starting = false
            if not ok then error(err, 0) end
        end
        nm.showWifiStarting = WB._starting
    end
end

return WB
