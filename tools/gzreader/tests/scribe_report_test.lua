-- Exercise late network replies and stale UI state without a device.
local dir = arg[1]
package.path = dir .. "/?.lua;" .. package.path
local function noop() end
local timers, callbacks = {}, {}
local loaded = package.loaded
loaded.gettext = function(s) return s end
loaded.gzreader_log = { info = noop, warn = noop }
loaded["ui/widget/infomessage"] = { new = noop }
loaded["ui/uimanager"] = { show = noop, scheduleIn = function(_, delay, f) timers[delay] = f end }
loaded["ui/network/manager"] = {
    isWifiOn = function() return true end,
    enableWifi = function(_, f) table.insert(callbacks, f) end,
}
assert(not dofile(dir .. "/_meta.lua").name and not dofile(dir .. "/../zenos.koplugin/_meta.lua").name)
local Net = require("gzreader_net")
local online, ran = false, 0
Net.connected = function() return online end
Net.mode = function() return "auto" end
Net.routeReady = function() return true end
Net.onKindle = function() return true end
Net.run(function() error("expired") end, { quiet = true })
timers[90]()
Net.run(function() ran = ran + 1 end, { quiet = true })
callbacks[1]()
assert(ran == 0 and Net.connecting)
local savedJoin = Net.joinSaved
local attempts = 0
Net.joinSaved = function() attempts = attempts + 1 end
for _ = 1, 5 do timers[5]() end
assert(attempts == 1)
online = true
timers[5]()
callbacks[2]()
assert(ran == 1 and not Net.connecting)

-- Retrying a saved profile uses the last scan. Never start a blocking scan
-- in the middle of a retry, even if the last list cannot be read.
do
    local old_device = loaded.device
    loaded.device = { isKindle = function() return true end }
    local nm = loaded["ui/network/manager"]
    local scans, cached, closed, asked = 0, 0, 0, nil
    local profiles = { { essid = "Example A" }, { essid = "Example B" } }
    local unavailable, refused
    nm.getNetworkList = function() scans = scans + 1 end
    Net._lipc = { open_no_name = function()
        return {
            new_hasharray = function() return { destroy = noop } end,
            access_hash_property = function(_, _, prop)
                if prop == "scanList" then
                    cached = cached + 1
                    if unavailable then error("service unavailable") end
                end
                local data = prop == "profileData" and profiles or { { essid = "Example B" } }
                return { to_table = function() return data end, destroy = noop }
            end,
            set_string_property = function(_, _, prop, value)
                assert(prop == "ensureConnection")
                asked = value
                if refused then return nil, "unavailable", 1 end
            end,
            close = function() closed = closed + 1 end,
        }
    end }
    assert(savedJoin() and asked == "wifi:Example B" and cached == 1)
    unavailable = true
    assert(savedJoin() and asked == "wifi:Example A" and cached == 2)
    profiles[2] = nil
    assert(savedJoin() and cached == 2)
    refused = true
    assert(not savedJoin() and cached == 2)
    profiles = {}
    assert(not savedJoin() and scans == 0 and cached == 2 and closed == 5)
    nm.getNetworkList, Net._lipc, loaded.device = nil, nil, old_device
end

do
    local nm = loaded["ui/network/manager"]
    local ui = loaded["ui/uimanager"]
    local now, stopped, restored = 1000, 0, 0
    local saved_clock = Net.clock
    ui.unschedule = noop
    loaded.gzreader_ticks = { untilNext = function() return 30 end }
    loaded.gzreader_wifips = { restoreIdle = function() restored = restored + 1 end }
    nm.disableWifi = function() stopped = stopped + 1 end
    Net.clock = function() return now end
    online = false
    Net.adopt()
    Net.run(noop, { quiet = true })
    now = now + 120
    Net._check()
    assert(Net.ours and Net.connecting and stopped == 0)
    callbacks[3]()
    now = now + 61
    Net._check()
    assert(not Net.ours and stopped == 1)
    Net.run(function() ran = ran + 1 end, { quiet = true })
    Net.adopt()
    Net.onSuspend()
    callbacks[4]()
    assert(restored == 1 and not Net.connecting and ran == 1 and stopped == 2)
    Net.ours = true
    local enable = nm.enableWifi
    nm.enableWifi = function() return false end
    Net.run(noop, { quiet = true })
    assert(not Net.connecting and Net.ours and timers[30])
    now = now + 61
    timers[30]()
    assert(stopped == 3 and not Net.ours)
    online = true
    nm.enableWifi = enable
    Net.clock, Net.joinSaved = saved_clock, savedJoin
    loaded.gzreader_wifips, loaded.gzreader_ticks = nil, nil
end

loaded.gzreader_hub = { connected = function() return true end }
loaded.gzreader_async = { run = function(_, fn, cb) cb(fn()) end }
local HG = require("gzreader_hubgames")
local plugin, requests, replies = { store = { hub = {} } }, 0, 0
HG.raw = function()
    requests = requests + 1
    return 409, { error = "over" }
end
for i = 1, 2 do
    HG.request(plugin, "POST", "/api/v1/games/42/events", {}, function(code, data)
        assert(code == 409 and data.error == "over")
        replies = replies + 1
    end)
end
assert(requests == 1 and replies == 2)
local refreshed = false
HG.raw = function() return 404, {} end
HG.open(plugin, { choose = function() refreshed = true end }, 43, true, noop)
assert(refreshed)

loaded.datastorage, loaded.gzreader_json, loaded["libs/libkoreader-lfs"] = {}, {}, { attributes = noop }
local Memos = require("gzreader_memos")
local m = Memos:new({ server = "https://example.com", token = "test", prefix = "/api" })
local calls = 0
loaded.gzreader_api = { rawRequest = function(_, url)
    calls = calls + 1
    assert(url == "https://example.com/api/memos/absent")
    return 404
end }
assert(m:request("GET", "/memos/absent") == 404 and calls == 1)
local file = "drawing-42.canvas.png"
local list = { { name = "attachments/real", filename = file } }
m.get = function() return { attachments = list } end
m.deleteAttachment = function(_, name) assert(name == "attachments/real"); return true end
local q = { id = "q3", op = "undraw", name = "memos/1", attachment = "attachments/local-q2", original = file }
assert(m:flush({ q }).done[1] == "q3")
list[2] = { name = "attachments/other", filename = file }
assert(#m:flush({ q }).done == 0)
list = {}
assert(#m:flush({ q }).done == 0)
-- The new note and an edit made offline travel in one batch.
m.create = function() return { name = "memos/7" } end
m.uploadAttachment = function() return { name = "attachments/7" } end
m.replaceAttachment = function(_, id, _, _, memo)
    assert(id == "attachments/7" and memo == "memos/7")
    return true
end
local result = m:flush({
    { id = "q2", op = "create", drawing = { filename = file } },
    { id = "q3", op = "redraw", attachment = "attachments/local-q2", original = file },
})
assert(#result.done == 2)
local late = { attachment = "attachments/local-q2", original = file }
Memos.resolveUpload(late, result.uploaded)
assert(late.name == "memos/7" and late.attachment == "attachments/7")
print("Scribe report checks passed")
