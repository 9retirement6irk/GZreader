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
online = true
timers[5]()
callbacks[2]()
assert(ran == 1 and not Net.connecting)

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

loaded.datastorage, loaded.gzreader_json, loaded["libs/libkoreader-lfs"] = {}, {}, {}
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
print("Scribe report checks passed")
