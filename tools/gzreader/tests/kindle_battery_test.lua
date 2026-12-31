-- Use the Kindle implementation and the normal one-minute capacity cache.
package.path = arg[1] .. "/frontend/?.lua;" .. package.path
local now = 0
package.loaded["ui/time"] = { s = function(n) return n end, now = function() return now end }
for _, name in ipairs({ "ui/event", "optmath", "logger", "device/wakeupmgr", "ffi/util" }) do
    package.loaded[name] = {}
end
local P = require("device/kindle/powerd")
P.device = { total_standby_time = 0, total_suspend_time = 0 }
P.batt_capacity_file, P.is_charging_file = "capacity", "charging"
local files, reads = { capacity = 61, charging = 1 }, 0
function P:unchecked_read_int_file(file)
    reads = reads + 1
    return files[file]
end
local props = { battLevel = 0, isCharging = 0 }
P.lipc_handle = { get_int_property = function(_, service, name)
    assert(service == "com.lab126.powerd")
    if props[name] == "error" then error("service unavailable") end
    return props[name]
end }
local function check(ok, reason)
    assert(ok, "FAIL " .. reason)
end
check(P:getCapacity() == 0 and not P:isCharging() and reads == 0, "valid zeroes take priority")
props.battLevel, props.isCharging = "error", nil
now = 60
check(P:getCapacity() == 61 and P:isCharging() and reads == 2, "individual failed properties use the configured files")
props.battLevel, props.isCharging = 101, 2
files.capacity, files.charging = 45, 0
now = 120
check(P:getCapacity() == 45 and not P:isCharging(), "out-of-range replies use the gauge")
files.capacity, files.charging = -1, nil
props.battLevel, props.isCharging = nil, "error"
now = 180
check(P:getCapacity() == 45 and P.batt_capacity_unavailable and not P:isCharging(), "both sources down, keep last display value")
props.battLevel, props.isCharging = 100, 1
now = 190
check(P:getCapacity() == 45 and P.batt_capacity_unavailable, "cached percentage remains marked stale")
now = 240
check(P:getCapacity() == 100 and not P.batt_capacity_unavailable and P:isCharging(), "service recovered on next poll")
P.lipc_handle = nil
files.capacity, files.charging = 0, 1
now = 300
check(P:getCapacity() == 0 and not P.batt_capacity_unavailable and P:isCharging(), "gauge alone, including zero")
P.is_charging_file = nil
check(not P:isCharging(), "no charging file or service")
-- Exercise the actual Kindle timer, including an overdue timer on release.
local resets, probes, scheduled = 0, 0, {}
local charging = false
function P:isCharging() probes = probes + 1; return charging end
function P:isCharged() return false end
function P:resetT1Timeout() resets = resets + 1 end
package.loaded.device = { canSuspend = function() return true end, isKindle = function() return true end,
    getPowerDevice = function() return P end }
package.loaded["ui/uimanager"] = {
    getElapsedTimeSinceBoot = function() return now end,
    scheduleIn = function(_, delay, cb)
        check(delay > 0 and cb ~= nil, "only a future timer may be scheduled")
        scheduled[#scheduled + 1] = delay
    end,
}
package.loaded["ui/time"].to_number = function(n) return n end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, t) return t end }
package.loaded.logger.dbg = function() end
for _, name in ipairs({ "ui/network/manager", "pluginshare", "gettext", "datetime" }) do package.loaded[name] = {} end
local auto = dofile(arg[1] .. "/plugins/autosuspend.koplugin/main.lua")
auto.kindle_task = function() auto:_schedule_kindle() end
auto.last_t1_reset_time, auto.last_action_time = 0, now
local awake = { count = 2, TICK = 50 }
package.loaded.gzreader_awake = awake
auto.kindle_task()
awake.count = 1
auto.kindle_task()
check(#scheduled == 2 and scheduled[2] == 50 and probes == 0 and resets == 0, "no powerd calls while any hold remains")
awake.count = 0
auto.kindle_task()
check(resets == 1 and probes == 1 and scheduled[3] == 240, "resume normal timer after last release")
now = now + 1200
auto.kindle_task()
check(resets == 1 and scheduled[4] == 240, "no reset or immediate retry when both timeouts have elapsed")
charging = true
auto.kindle_task()
check(resets == 1 and #scheduled == 4, "charging still suppresses resets")
print("Kindle battery tests passed")
