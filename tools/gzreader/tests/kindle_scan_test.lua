-- Both the blocking network manager and the scheduled Networks menu use wifid.
package.path = arg[1] .. "/frontend/?.lua;" .. arg[1] .. "/plugins/zenos.koplugin/?.lua;" .. package.path
local Scan = require("device/kindle/gzwifiscan")
local next_poll, failures, passed = nil, 0, 0
local function check(ok, why)
    if ok then passed = passed + 1 else failures = failures + 1; print("FAIL " .. why) end
end
local function noop() end
package.loaded["ffi/util"] = {}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_, delay, fn) assert(delay == 0.25 and not next_poll); next_poll = fn end,
    unschedule = function() next_poll = nil end,
}
package.loaded["common/zen_logger"] = { new = function() return { dbg = noop, warn = noop } end }
local Adapter = require("modules/menu/network_adapters/kindle")
local h, reads, sleeps, closed, states, request
local function setup(start, ...)
    request, states, reads, sleeps, closed = start, {...}, 0, 0, 0
    h = {}
    function h:set_string_property(service, key, value)
        assert(service == "com.lab126.wifid" and key == "scan" and value == "")
        if request == "throw" then error("refused") end
        if request == "error" then return nil, "service error", 258 end
        if request == "self" then return self end
        if request == "void" then return end
        return request
    end
    function h:get_string_property(service, key)
        assert(service == "com.lab126.wifid" and key == "scanState")
        reads = reads + 1
        local value = states[reads] or "scanning"
        if value == "throw" then error("unavailable") end
        if value == "error" then return nil, "service error", 258 end
        return value
    end
    function h:close() closed = closed + 1 end
end
local function sleep(us) assert(us == 250000); sleeps = sleeps + 1 end
for _, mode in ipairs({"throw", "error", false}) do
    setup(mode)
    local ok, reason = Scan.wait(h, sleep)
    check(not ok and reason == "unavailable" and reads == 0 and sleeps == 0, "failed request never polls")
end
for _, mode in ipairs({"throw", "error"}) do
    setup(0, "scanning", mode)
    local ok, reason = Scan.wait(h, sleep)
    check(not ok and reason == "unavailable" and reads == 2 and sleeps == 1, "failed read ends polling")
end
setup(0, "scanning", "idle")
local ok, elapsed = Scan.wait(h, sleep)
check(ok and elapsed == 0.25 and sleeps == 1, "native zero is success")
setup("void", "idle")
check(Scan.wait(h, sleep) and sleeps == 0, "setter without a return value")
setup(true)
local done, why = Scan.wait(h, sleep)
check(not done and why == "timeout" and sleeps == 80, "real scanning still gets twenty seconds")

local function menu(open, expected, count)
    local binding = function() return h end
    package.loaded.liblipclua = open and {} or { init = binding }
    package.loaded.libopenlipclua = { open_no_name = binding }
    local adapter, calls, success, reason = Adapter.new({}), 0
    adapter.scan(function(result, err) calls, success, reason = calls + 1, result, err end)
    while next_poll and reads <= 80 do
        local fn = next_poll
        next_poll = nil
        fn()
    end
    adapter.close()
    check(success == expected and calls == 1 and closed == 1 and reads == count and not next_poll
        and (expected or reason == "scan unavailable"), "menu callback and cleanup, " .. tostring(request) .. ", " .. count .. " polls")
end
setup("error")
menu(false, false, 0)
setup(0, "scanning", "error")
menu(false, false, 2)
setup("void", "throw")
menu(true, false, 1)
setup("void", "idle", "idle", "idle", "idle")
menu(true, true, 4)
setup("self", "scanning", "idle")
menu(true, true, 2)
setup(0, "scanning", "idle")
menu(false, true, 2)
print(string.format("Kindle Wi-Fi scan: %d passed, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
