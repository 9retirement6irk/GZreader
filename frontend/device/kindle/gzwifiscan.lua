-- GZreader: Amazon's liblipclua returns nil, message, code on a failed
-- property call. KOReader's libopenlipclua throws or returns the handle on
-- success. Keep accepting setters without a return value too.
-- Keep the service's diagnostic text out of the UI and logs.
local Scan = {}
local service = "com.lab126.wifid"

function Scan.request(h)
    local ok, value, err = pcall(h.set_string_property, h, service, "scan", "")
    return ok and value ~= false and not (value == nil and err ~= nil)
end

function Scan.state(h)
    local ok, state = pcall(h.get_string_property, h, service, "scanState")
    if ok and type(state) == "string" then return state end
end

-- KOReader's synchronous scan. The Networks menu schedules its own polls.
function Scan.wait(h, usleep)
    if not Scan.request(h) then return nil, "unavailable" end
    for poll = 1, 80 do
        local state = Scan.state(h)
        if not state then return nil, "unavailable" end
        if state == "idle" then return true, (poll - 1) * 0.25 end
        usleep(250000)
    end
    return nil, "timeout"
end

return Scan
