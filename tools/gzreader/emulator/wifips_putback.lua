-- Wi-Fi power saving put back (gzreader_wifips.lua) with the real UIManager: by the next run after a
-- run that stopped without closing, 30 s after a transfer, and by closing GZreader. The driver is a
-- stand-in kept in <out>/driver (the emulator has no Wi-Fi): like the Scribe's, "on" is a mode
-- (value 2) and a plain "on" is accepted and leaves it off.
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader ./run.sh wifips_putback.lua <out>
-- Two runs: the first turns it off for an update and stops dead (exit 85, which run.sh starts again
-- from); the second finds the mark. Checks in <out>/wifips-checks.txt, and after the run in
-- <tree>/gzreader.log: "wifi: power saving back on (GZreader is closing)", and <out>/driver says "on".
local s = { start = 8 }
local function add(t) s[#s + 1] = t end
local checks = {}
local OUT
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
    local f = io.open(OUT .. "/wifips-checks.txt", "a"); f:write(checks[#checks] .. "\n"); f:close()
end
local function driver(v)
    if v then local f = io.open(OUT .. "/driver", "w"); f:write(v); f:close(); return v end
    local f = io.open(OUT .. "/driver"); if not f then return driver("on") end
    local t = f:read("*a"); f:close(); return t
end
local function exists(p) local f = io.open(p); if f then f:close() end; return f ~= nil end
local PS
add({ fn = function(E)
    OUT = E.out
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
    PS = require("gzreader_wifips")
    PS.MARK = OUT .. "/mark"
    PS.io = {
        get = function() return driver(), nil, driver() == "on" and { value = 2, flags = 4100, fixed = 0 } or { value = 0, flags = 0, fixed = 0 } end,
        set = function(_ifname, on, how)
            if not on then driver("off") elseif type(how) == "table" and how.value == 2 then driver("on") end
            return true
        end,
    }
end, after = 2 })
add({ fn = function(E)
    if not exists(OUT .. "/second-run") then
        -- the first run: an update downloads, and GZreader stops without closing
        PS.hold("update")
        check(E, driver() == "off" and exists(PS.MARK), "first run: off for the update, and marked")
        local f = io.open(OUT .. "/second-run", "w"); f:write("1"); f:close()
        os.exit(85)
    end
    check(E, driver() == "off" and exists(PS.MARK), "second run: still off, the mark is there")
    PS.LINGER = 3
    PS.hold("house") -- (any use of the network)
    check(E, PS.restore == true and driver() == "off", "the first use of the network finds what's owed")
end, after = 6 })
add({ fn = function(E)
    check(E, driver() == "on" and not exists(PS.MARK) and PS.restore == false, "3 s later it's back on as the driver described it, the mark gone")
    PS.hold("download"); PS.release("download")
    check(E, driver() == "off", "a download: off, and the put-back waits")
end, after = 6 })
add({ fn = function(E)
    check(E, driver() == "on", "3 s after the download: back on (the real UIManager's timer)")
    PS.LINGER = 30
    PS.hold("update"); PS.release("update")
    check(E, driver() == "off" and exists(PS.MARK), "an update is downloaded; GZreader closes before the 30 s are over…")
end, after = 2 })
return s
