-- Exercise the real Kindle status file and property accessors with test I/O.
package.path = arg[1] .. "/frontend/?.lua;" .. package.path
local now = 0
package.loaded["ui/time"] = { now = function() return now end, s = function(n) return n end }
for _, name in ipairs({ "ui/event", "optmath", "logger", "device/wakeupmgr", "ffi/util" }) do
    package.loaded[name] = {}
end
local Power = require("device/kindle/powerd")
local charged, charging, status_reads, service_reads = false, false, 0, 0
local function fixture(kindle)
    local p = setmetatable({
        batt_status_file = "status",
        device = { isKindle = function() return kindle end },
        lipc_handle = { get_int_property = function(_, service, prop)
            assert(service == "com.lab126.powerd" and prop == "isCharging")
            service_reads = service_reads + 1
            return charging and 1 or 0
        end },
        read_str_file = function(_, path)
            assert(path == "status")
            status_reads = status_reads + 1
            return charged and "Full" or "Discharging"
        end,
    }, { __index = Power })
    return p
end
local function check(cond, why) assert(cond, "FAIL " .. why) end
local p = fixture(true)
local function previous(level)
    return p:getBatterySymbol(p:isCharged(), p:isCharging(), level)
end
local reference = previous(75)
for _ = 2, 100 do check(previous(75) == reference, "baseline icon") end
check(service_reads == 100 and status_reads == 100, "baseline counts")
status_reads, service_reads = 0, 0
for i = 0, 99 do
    now = i / 25
    check(p:getBatterySymbolForDisplay(75) == reference, "same displayed icon")
end
check(service_reads == 1 and status_reads == 1, "100 icon requests in four seconds share both reads")
charging = true
check(p:isCharging() and not p:isCharged(), "non-display callers still read hardware immediately")
p:invalidateCapacityCache()
check(p:getBatterySymbolForDisplay(75) == p:getBatterySymbol(false,true,75), "plug in")
check(service_reads == 3 and status_reads == 3, "invalidation at the same timestamp")
charging = false
p:invalidateCapacityCache()
check(p:getBatterySymbolForDisplay(75) == reference, "unplug")
charged = true
now = now + 5
check(p:getBatterySymbolForDisplay(75) == p:getBatterySymbol(true,false,75), "missing event bounded by timeout")
charged = false
check(p:getBatterySymbolForDisplay(0) == p:getBatterySymbol(false,false,0), "capacity changed to zero")
charging = true
now = 0
check(p:getBatterySymbolForDisplay(0) == p:getBatterySymbol(false,true,0), "clock moved back")
charging = false
check(fixture(true):getBatterySymbolForDisplay(0) == p:getBatterySymbol(false,false,0), "another device has its own icon")
p:invalidateCapacityCache()
check(p:getBatterySymbolForDisplay(0) == p:getBatterySymbol(false,false,0), "first redraw after wake")
local other = fixture(false)
other:getBatterySymbolForDisplay(75)
charging = true
check(other:getBatterySymbolForDisplay(75) == p:getBatterySymbol(false,true,75), "other platforms still read on every paint")
print("Kindle battery display passed (100 requests, power service and status file reads each fell from 100 to 1)")
