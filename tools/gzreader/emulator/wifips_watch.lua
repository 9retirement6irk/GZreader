-- Wi-Fi power saving kept off for a whole transfer (gzreader_wifips.lua) with the real UIManager:
-- the Kindle's own Wi-Fi service turns it back on a few seconds after connecting, and the look
-- every PS.WATCH seconds turns it off again. The driver is a stand-in kept in <out>/driver (the
-- emulator has no Wi-Fi): like the Scribe's, "on" is a mode (value 2). The service is this
-- scenario writing "on" into it.
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader ./run.sh wifips_watch.lua <out>
-- Checks in <out>/wifips-watch-checks.txt, and in <tree>/gzreader.log:
-- "wifi: power saving was back on during a transfer (the Kindle's Wi-Fi service): off again · time 1".
local s = { start = 8 }
local function add(t) s[#s + 1] = t end
local OUT
local function check(E, ok, msg)
    local line = (ok and "ok   " or "FAIL ") .. msg
    E.say(line)
    local f = io.open(OUT .. "/wifips-watch-checks.txt", "a"); f:write(line .. "\n"); f:close()
end
local function driver(v)
    if v then local f = io.open(OUT .. "/driver", "w"); f:write(v); f:close(); return v end
    local f = io.open(OUT .. "/driver"); if not f then return driver("on") end
    local t = f:read("*a"); f:close(); return t
end
local PS
add({ fn = function(E)
    OUT = E.out
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
    PS = require("gzreader_wifips")
    PS.MARK = OUT .. "/mark"
    PS.WATCH, PS.LINGER = 2, 2
    PS.io = {
        get = function() return driver(), nil, driver() == "on" and { value = 2, flags = 4100, fixed = 0 } or { value = 0, flags = 0, fixed = 0 } end,
        set = function(_ifname, on, how)
            if not on then driver("off") elseif type(how) == "table" and how.value == 2 then driver("on") end
            return true
        end,
    }
    driver("on")
    PS.hold("download")
    check(E, driver() == "off", "a download: off")
    driver("on") -- (the Kindle's Wi-Fi service: the connection is set up)
end, after = 5 })
add({ fn = function(E)
    check(E, driver() == "off" and PS.again == 1, "turned on under the download: off again within 2 s (the real UIManager's timer)")
    driver("on")
end, after = 5 })
add({ fn = function(E)
    check(E, driver() == "off" and PS.again == 2, "and again the second time")
    PS.release("download")
    check(E, driver() == "off" and PS.watching == nil, "the download ended: the watch ends, the put-back waits")
end, after = 5 })
add({ fn = function(E)
    check(E, driver() == "on" and PS.restore == false, "2 s later it's back on as the driver described it")
    driver("off") -- (as if someone else turned it off now: nothing of ours)
end, after = 4 })
add({ fn = function(E)
    check(E, driver() == "off", "nothing transfers: it isn't looked at any more")
end, after = 1 })
return s
