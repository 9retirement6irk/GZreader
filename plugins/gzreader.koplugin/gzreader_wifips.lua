--[[--
Wi-Fi power saving off while a book or an update downloads.

With power saving on, the Wi-Fi chip naps between the access point's beacons
and takes in a few packets per wake: the owner's Paperwhite 3 downloaded at
~30 KB/s and his Kindle Scribe installed an update at ~5 KB/s (2026-11-15/16),
where the same Kindles reach ~1 MB/s. The Nook's start script turns it off
for good (1.26.7); on a Kindle it's turned off only while `Net.hold` has a
transfer key (download, update) and put back as it was when the last one ends,
so reading with Wi-Fi on still saves the battery. The same for audiobook and
music downloads, notes with drawings going to Memos, and while the phone page
is open (uploads from the phone).

Since the owner's Scribe took 3 to 17 s for each cover in the Catalog
(2026-11-22), the background requests count too ("async": covers, lists, each
book's sync, and "debug log": sending the diagnostic log). Those come in
bursts, so power saving isn't put back the moment the last one ends but
PS.LINGER seconds later, unless something else started meanwhile: the chip
isn't switched back and forth between two covers.

Through the wireless extensions ioctl (`device/nook/wifi_power.lua`,
SIOCGIWPOWER/SIOCSIWPOWER): it reads and writes only power saving's state,
never the network's name. Where that ioctl isn't there (no Wi-Fi, a driver
without it), nothing happens and the reason is logged once per transfer.
The Paperwhite 3's driver is one without it ("Operation not supported", so
the Kindle whose 30 KB/s started all this never had it turned off): there the
same module asks nl80211 through the `iw` that is on the Kindle, which has no
numbers to give back (PS.how is nil, "on" is plain).

Not on the Kindle 3: its driver accepted "off" but still read "on", and the
update it was downloading crawled at 1–8 KB/s with waits of up to 29 s and
broke off (2026-11-17; it downloaded at ~250 KB/s before). Anywhere else a
driver that accepts "off" but doesn't take it gets power saving put back at
once, and isn't asked again until GZreader restarts.

Putting it back is read afterwards, and done the way the driver itself
described "on". The owner's Scribe accepted a plain "on" and stayed off: six
transfers in its logs (2026-11-17 to 12-14) began 8 s to 10 min after a
"power saving back on" line, on the same connection, with it reading off and
nothing having turned it off; it read on again only after a new Wi-Fi
connection (the Colorsoft the same, 2026-12-17). So what the driver answered
while it was on (PS.how: its value and flags) is kept and given back, then the
plain "on" if that isn't taken, and "back on" is logged only once it reads on.
Where neither takes, power saving isn't turned off again until GZreader
restarts: never turn off what can't be turned back on.

Why it came back on with every new connection, and why "off" has to be
looked at again during a transfer: the Kindle's own Wi-Fi service works the
same switch. Read out of the Scribe's and the Colorsoft's firmware (5.20.3;
agents/device-facts.md has the detail): the service turns power saving off
when the Kindle has joined a network and on again each time its network
thread reports back with one of its events, and the driver keeps one
request for the two of us, so whoever asked last wins. The Colorsoft's log
shows it: off for a transfer 2 s before "connected", and back on three times
in the next 17 s (2026-12-21). Auto Wi-Fi connects for a transfer, so most
transfers start inside those seconds. While something is held it's looked at
every PS.WATCH seconds therefore, and turned off again where it reads on.
The same firmware says what "on" is there: the driver reads the request's
value (0 off, 1 the deepest saving, 2 the lighter one the Kindle uses) even
when it isn't marked disabled, so a plain "on" (value 0) asked for off.

It's put back before GZreader closes or restarts as well (PS.leaving, from
UIManager.quit). An update's install restarts GZreader a few seconds after
its download, sooner than PS.LINGER, so the put-back that was waiting never
ran and the new run didn't know one was owed (the Colorsoft, 2026-12-13: off
at 13:13:19, installed at 13:13:23, still off at 13:19:33). For a crash, or a
closing where Wi-Fi was already gone, a mark in /tmp (PS.MARK: the
interface's name and three numbers) tells the next run, which puts it back at
its first use of the network.
]]

local Log = require("gzreader_log")
local bit = require("bit")
local io_open = io.open -- (io() below is the ioctl module)

local PS = {
    -- big transfers: Net.hold's keys for books, updates, audiobooks
    -- ("audiobook-download-<id>") and music ("music-<folder>"), and the keys
    -- Memos uploads and the phone page pass to PS.hold themselves
    KEYS = { download = true, update = true, ["memos-upload"] = true, phone = true, async = true, ["debug log"] = true },
    LINGER = 30,      -- seconds power saving stays off after the last holder (0: put back at once)
    waiting = nil,    -- a put-back is scheduled (its token)
    schedule = nil,   -- tests: fn(seconds, callback)
    PREFIXES = { "audiobook-download-", "music-" },
    holding = {},     -- keys of PS.KEYS now held
    restore = false,  -- we turned it off: put it back on at the end
    io = nil,         -- tests: { get = fn(ifname), set = fn(ifname, on) }
    -- models it's never touched on (see above)
    SKIP_MODELS = { Kindle2 = true, KindleDX = true, KindleDXG = true, Kindle3 = true },
    ignored = false,  -- "off" didn't take on this Kindle, or "on" didn't after it: not asked again
    model = nil,      -- tests: the device's model
    how = nil,        -- the driver's own description of "on", read before we turned it off
    -- "we turned it off and it isn't back yet", for the next run: GZreader
    -- restarts for every update while the update still has it off. In /tmp, so
    -- it's gone when the Kindle restarts and the driver starts afresh.
    MARK = "/tmp/gzreader-wifips",
    adopted = false,  -- the last run's mark was looked at
    hooked = false,   -- closing GZreader puts it back (UIManager.quit)
    -- the Kindle's own Wi-Fi service turns it back on after connecting (see
    -- above): looked at again this often while something transfers (0: never)
    WATCH = 5,
    watching = nil,       -- the look that is scheduled (its token)
    watchSchedule = nil,  -- tests: fn(seconds, callback)
    again = 0,            -- times it was found back on since the first transfer began
}

local function model()
    if PS.model then return PS.model end
    local ok, Device = pcall(require, "device")
    return ok and type(Device) == "table" and Device.model or nil
end

--- The Wi-Fi interface's name (wlan0 on every Kindle; eth0 on the Nook).
function PS.ifname()
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and type(NetworkMgr) == "table" and NetworkMgr.getNetworkInterfaceName then
        local okn, name = pcall(NetworkMgr.getNetworkInterfaceName, NetworkMgr)
        if okn and type(name) == "string" and name ~= "" then return name end
    end
    return "wlan0"
end

local function io()
    if PS.io then return PS.io end
    local ok, WP = pcall(require, "device/nook/wifi_power")
    if not ok then return { get = function() return nil, tostring(WP) end, set = function() return nil, tostring(WP) end } end
    return WP
end

--- "on", "off", or nil, why; then how the driver describes it (see wifi_power.lua).
function PS.get()
    local ok, state, err, how = pcall(io().get, PS.ifname())
    if not ok then return nil, tostring(state) end
    return state, err, how
end

local function set(on, how)
    local ok, res, err = pcall(io().set, PS.ifname(), on, how)
    if not ok then return nil, tostring(res) end
    return res, err
end

-- The mark: numbers only (the interface's name, then the driver's value, flags and fixed).
local function mark(how)
    local f = io_open(PS.MARK, "w")
    if not f then return end
    how = type(how) == "table" and how or {}
    f:write(string.format("%s %d %d %d\n", PS.ifname(), tonumber(how.value) or 0, tonumber(how.flags) or 0, tonumber(how.fixed) or 0))
    f:close()
end

local function unmark() os.remove(PS.MARK) end

local function readMark()
    local f = io_open(PS.MARK, "r")
    if not f then return nil end
    local line = f:read("*l") or ""
    f:close()
    local value, flags, fixed = line:match("^%S+ (%-?%d+) (%d+) (%d+)$")
    if not value then return nil end
    return { value = tonumber(value), flags = tonumber(flags), fixed = tonumber(fixed) }
end

local function plain(how)
    return type(how) ~= "table" or ((tonumber(how.value) or 0) == 0 and (tonumber(how.flags) or 0) == 0)
end

--- Power saving back on, and looked at afterwards: a driver can accept "on"
--- and stay off. True once it reads on (or can't be read: Wi-Fi went off,
--- and starts as the Kindle sets it). Otherwise it stays owed.
local function putBack(why)
    local ok, err = set(true, PS.how)
    if not ok then
        Log.info("wifi: couldn't turn power saving back on:", tostring(err))
        return false
    end
    local state = PS.get()
    if state == "off" and not plain(PS.how) then
        -- the driver's own description wasn't taken: the plain "on" then
        set(true)
        state = PS.get()
    end
    if state == "off" then
        -- never turned off again where it can't be put back; the next Wi-Fi
        -- connection starts it as the Kindle sets it
        if not PS.ignored then
            PS.ignored = true
            Log.warn("wifi: power saving still reads off after turning it back on (driver); not turned off again until GZreader restarts")
        end
        return false
    end
    PS.restore, PS.how = false, nil
    unmark()
    Log.info("wifi: power saving back on" .. (why and (" (" .. why .. ")") or ""))
    return true
end

--- Whether `key` is a big transfer.
function PS.transfer(key)
    if type(key) ~= "string" then return false end
    if PS.KEYS[key] then return true end
    for _i, p in ipairs(PS.PREFIXES) do
        if key:sub(1, #p) == p then return true end
    end
    return false
end

--- Closing or restarting GZreader puts it back (set up once something is owed).
local function hookQuit()
    if PS.hooked then return end
    local ok, UIManager = pcall(require, "ui/uimanager")
    if not ok or type(UIManager) ~= "table" or type(UIManager.quit) ~= "function" then return end
    PS.hooked = true
    local quit = UIManager.quit
    UIManager.quit = function(um, ...)
        pcall(PS.leaving)
        return quit(um, ...)
    end
end

local function later(fn)
    local schedule = PS.schedule
    if not schedule and PS.LINGER > 0 then
        local ok, UIManager = pcall(require, "ui/uimanager")
        if ok and type(UIManager) == "table" and UIManager.scheduleIn then
            schedule = function(secs, cb) UIManager:scheduleIn(secs, cb) end
        end
    end
    if PS.LINGER <= 0 or not schedule then return fn() end
    local token = {}
    PS.waiting = token
    schedule(PS.LINGER, function()
        if PS.waiting ~= token then return end -- (something started meanwhile, or a later wait took over)
        fn()
    end)
end

-- What the last run left: it turned power saving off and stopped before
-- putting it back (an update's restart, a crash). This run owes it then.
-- `starting`: a transfer is about to start, which settles it when it ends.
local function adopt(starting)
    if PS.adopted then return end
    PS.adopted = true
    local how = readMark()
    if not how or PS.restore then return end
    PS.restore, PS.how = true, how
    hookQuit()
    Log.info("wifi: power saving was left off when GZreader last stopped: put back by this run")
    if not starting then later(PS.restoreIdle) end
end

-- Off, if it reads on. `key`: who transfers (for the log). `again`: found on
-- in the middle of a transfer, after it was off or couldn't be read.
local function turnOff(key, again)
    local state, why, how = PS.get()
    if state ~= "on" then
        -- off already: ours and still owed, the Kindle's own doing, or the user's choice
        if not state and not again and not PS.restore then
            Log.info("wifi: power saving unknown, left as it is (" .. tostring(why) .. ")")
        end
        return
    end
    -- (it reads on: what we owed is settled, by a new connection or the Kindle's service)
    if PS.restore then
        PS.restore, PS.how = false, nil
        unmark()
    end
    local ok, err = set(false)
    if ok and PS.get() ~= "off" then
        -- accepted but not taken: back as it was, and left alone from now on
        set(true, how)
        PS.ignored = true
        unmark()
        Log.info("wifi: power saving didn't turn off (driver); left on")
    elseif ok then
        PS.restore, PS.how = true, how
        mark(how)
        hookQuit()
        if again then
            -- (a Kindle that keeps doing it would fill the log: the 1st, 2nd, 4th, 8th… time)
            PS.again = PS.again + 1
            if bit.band(PS.again, PS.again - 1) == 0 then
                Log.info(string.format("wifi: power saving was back on during a transfer (the Kindle's Wi-Fi service): off again · time %d", PS.again))
            end
        else
            -- (the driver's numbers for "on", where it has any: what a put-back has to give back)
            Log.info("wifi: power saving off while transferring (" .. tostring(key) .. ")"
                .. (plain(how) and "" or string.format(" · it was on as value %d, flags %d", tonumber(how.value) or 0, tonumber(how.flags) or 0)))
        end
    elseif not again then
        Log.warn("wifi: couldn't turn power saving off:", tostring(err))
    end
end

-- While something transfers: a look every PS.WATCH seconds, and off again
-- where the Kindle's own Wi-Fi service turned it on meanwhile. Also the first
-- "off" of a transfer that began before Wi-Fi was up (nothing to read yet).
local function watch()
    if PS.WATCH <= 0 or PS.watching then return end
    local schedule = PS.watchSchedule
    if not schedule then
        local ok, UIManager = pcall(require, "ui/uimanager")
        if ok and type(UIManager) == "table" and UIManager.scheduleIn then
            schedule = function(secs, cb) UIManager:scheduleIn(secs, cb) end
        end
    end
    if not schedule then return end
    local token = {}
    PS.watching = token
    schedule(PS.WATCH, function()
        if PS.watching ~= token then return end -- (the transfers ended, or a later watch took over)
        PS.watching = nil
        if next(PS.holding) == nil or PS.ignored then return end
        turnOff(nil, true)
        watch()
    end)
end

--- Net.hold(key): the first transfer turns power saving off (if it was on).
function PS.hold(key)
    local transfer = PS.transfer(key)
    adopt(transfer)
    if not transfer or PS.holding[key] then return end
    local first = next(PS.holding) == nil
    PS.holding[key] = true
    PS.waiting = nil -- (a put-back that was waiting is called off)
    if not first then return end
    if PS.SKIP_MODELS[model() or ""] or PS.ignored then return end
    PS.again = 0
    turnOff(key)
    if not PS.ignored then watch() end
end

--- Flush a pending restore before sleep. Leave active transfers and a radio
--- that was already in full-power mode alone. A failed restore remains owed.
function PS.restoreIdle()
    if next(PS.holding) ~= nil or not PS.restore then return end
    PS.waiting = nil
    putBack()
end

--- GZreader is closing or restarting (after an update, most often while the
--- update still counts as transferring): back on now, whatever is running.
--- What can't be put back stays marked for the next run.
function PS.leaving()
    adopt(true)
    if not PS.restore then return end
    PS.waiting, PS.watching = nil, nil
    PS.holding = {}
    putBack("GZreader is closing")
end

--- Net.release(key): after the last transfer, power saving back on if we turned it off.
function PS.release(key)
    adopt()
    if not PS.holding[key] then return end
    PS.holding[key] = nil
    if next(PS.holding) ~= nil then return end
    PS.watching = nil -- (nothing transfers any more: the watch ends)
    if not PS.restore then return end
    later(PS.restoreIdle)
end

return PS
