-- Wi-Fi power saving off while a book or update downloads (gzreader_wifips.lua),
-- back as it was after the last one.
--   luajit wifips_test.lua <repo>
local REPO = arg[1] or "../../.."
package.path = REPO .. "/plugins/gzreader.koplugin/?.lua;" .. REPO .. "/frontend/?.lua;" .. package.path
local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local lines = {}
local function rec(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    lines[#lines + 1] = table.concat(t, " ")
end
package.loaded["gzreader_log"] = { enabled = true, info = rec, warn = rec }
package.loaded["ui/network/manager"] = { getNetworkInterfaceName = function() return "wlan0" end }
local PS = require("gzreader_wifips")

local state, sets, fail_get, fail_set = "on", {}, nil, nil
local stub = {
    get = function(ifname)
        if fail_get then return nil, fail_get end
        check(ifname == "wlan0", "the Kindle's interface")
        return state
    end,
    set = function(_ifname, on)
        if fail_set then return nil, fail_set end
        sets[#sets + 1] = on
        state = on and "on" or "off"
        return true
    end,
}
PS.io = stub
PS.LINGER = 0 -- (the first part: put back at once; the waiting is tested by itself below)
local function reset(s) state, sets, lines, fail_get, fail_set = s, {}, {}, nil, nil; PS.holding, PS.restore = {}, false end

print("== Wi-Fi power saving while downloading")

reset("on")
PS.hold("download")
check(sets[1] == false and state == "off", "a download turns power saving off")
check((lines[1] or ""):find("power saving off while transferring (download)", 1, true) ~= nil, "and says so in the log")
PS.release("download")
check(sets[2] == true and state == "on", "after it, power saving is back on")

reset("on")
PS.hold("download"); PS.hold("update")
check(#sets == 1, "a second transfer doesn't switch it again")
PS.release("download")
check(#sets == 1 and state == "off", "still off while the update runs")
PS.release("update")
check(#sets == 2 and state == "on", "back on after the last one")

reset("off")
PS.hold("update"); PS.release("update")
check(#sets == 0, "already off (the Nook, or the user's choice): left alone, not turned on after")

reset("on")
PS.hold("pairserver"); PS.hold("house"); PS.release("pairserver"); PS.release("house")
check(#sets == 0, "other Wi-Fi holders (the QR page waiting, Home Assistant) don't change it")
reset("on")
PS.hold("async"); PS.release("async")
check(sets[1] == false and sets[2] == true, "background requests (covers, lists, sync): off while they run")
reset("on")
PS.hold("debug log"); PS.release("debug log")
check(sets[1] == false and sets[2] == true, "sending the diagnostic log: off while it goes")

reset("on")
PS.release("download")
check(#sets == 0, "a release without a hold changes nothing")

reset("on")
fail_get = "no such device"
PS.hold("download"); PS.release("download")
check(#sets == 0 and (lines[1] or ""):find("power saving unknown", 1, true) ~= nil, "can't read it (no Wi-Fi, old driver): left alone, reason logged")

reset("on")
fail_set = "Operation not supported"
PS.hold("download")
check((lines[1] or ""):find("couldn't turn power saving off", 1, true) ~= nil and not PS.restore, "can't set it: logged, nothing to put back")
fail_set = nil
PS.release("download")
check(#sets == 0, "and not turned on afterwards")

;(function()
    PS.io = { get = function() error("boom") end, set = function() error("boom") end }
    reset("on")
    PS.io = { get = function() error("boom") end, set = function() error("boom") end }
    local ok = pcall(function() PS.hold("download"); PS.release("download") end)
    check(ok, "an error in the ioctl never reaches the download")
    PS.io = nil
    local okr, st, why = pcall(PS.get)
    check(okr and (st ~= nil or why ~= nil), "the real ioctl answers or says why (" .. tostring(st or why) .. ")")
end)()

PS.io = stub
reset("on")
PS.hold("audiobook-download-42")
check(sets[1] == false, "an audiobook download turns it off")
PS.hold("music-/mnt/us/music/Album")
PS.release("audiobook-download-42")
check(#sets == 1, "still off while an album downloads")
PS.release("music-/mnt/us/music/Album")
check(sets[2] == true, "back on after the album")
for _i, k in ipairs({ "memos-upload", "phone" }) do
    reset("on")
    PS.hold(k); PS.release(k)
    check(sets[1] == false and sets[2] == true, k .. ": off while it runs, back on after")
end
check(not PS.transfer("audiobook-prepare-x") and not PS.transfer("house") and not PS.transfer("index"),
    "preparing an audiobook (no network), Home Assistant, the library index: not transfers")

;(function()
    local function src(p) local f = assert(io.open(REPO .. "/" .. p)); local s = f:read("*a"); f:close(); return s end
    local net = src("plugins/gzreader.koplugin/gzreader_net.lua")
    check(net:find('require("gzreader_wifips").hold(key)', 1, true) ~= nil, "Net.hold asks it")
    check(net:find('require("gzreader_wifips").release(key)', 1, true) ~= nil, "Net.release asks it")
    check(src("plugins/gzreader.koplugin/gzreader_audiobook.lua"):find('local awake_key = "audiobook-download-" ..', 1, true) ~= nil
        and src("plugins/gzreader.koplugin/gzreader_audiobook.lua"):find('require("gzreader_net").hold(awake_key)', 1, true) ~= nil,
        "audiobook downloads hold Wi-Fi under the key it knows")
    check(src("plugins/gzreader.koplugin/gzreader_music.lua"):find('local key = "music-" .. dir', 1, true) ~= nil
        and src("plugins/gzreader.koplugin/gzreader_music.lua"):find('require("gzreader_net").hold(key)', 1, true) ~= nil,
        "music downloads hold Wi-Fi under the key it knows")
    local notes = src("plugins/gzreader.koplugin/gzreader_notes.lua")
    check(notes:find('require("gzreader_wifips").hold("memos-upload")', 1, true) ~= nil
        and notes:find('require("gzreader_wifips").release("memos-upload")', 1, true) ~= nil,
        "notes with drawings to send: off, then back after the queue's answer")
    local phone = src("plugins/gzreader.koplugin/gzreader_phone.lua")
    check(phone:find('require("gzreader_wifips").hold("phone")', 1, true) ~= nil
        and phone:find('require("gzreader_wifips").release("phone")', 1, true) ~= nil,
        "the phone page: off while open, back when it closes")
    local mod = src("plugins/gzreader.koplugin/gzreader_wifips.lua")
    check(not mod:find("ESSID", 1, true) and not mod:find("popen", 1, true) and not mod:find("wpa", 1, true),
        "no network name read, no shell commands")
end)()


print("== the Kindle 3, and drivers where \"off\" doesn't take")
reset("on")
PS.model = "Kindle3"
PS.hold("update")
PS.release("update")
check(#sets == 0 and #lines == 0, "Kindle 3: power saving never touched (its update download crawled and broke off)")
PS.model = "KindlePaperWhite3"
reset("on")
stub.set = function(_ifname, on) sets[#sets + 1] = on; return true end -- (accepted, still "on")
PS.hold("download")
check(#sets == 2 and sets[1] == false and sets[2] == true and not PS.restore and PS.ignored
    and lines[1] == "wifi: power saving didn't turn off (driver); left on",
    "\"off\" accepted but still on: put back at once, logged")
PS.release("download")
sets = {}
PS.hold("download")
PS.release("download")
check(#sets == 0, "…and not asked again")
PS.ignored, PS.model = false, nil

print("== put back a while after the last request, not between two covers")
do
    local due = {}
    stub.set = function(_ifname, on) sets[#sets + 1] = on; state = on and "on" or "off"; return true end -- (a driver that takes it, again)
    PS.schedule = function(secs, fn) due[#due + 1] = { secs = secs, fn = fn } end
    PS.LINGER = 30
    reset("on"); PS.waiting = nil
    PS.hold("async"); PS.release("async")
    check(#sets == 1 and sets[1] == false and #due == 1 and due[1].secs == 30, "after a request: still off, a put-back in 30 s")
    PS.hold("async")
    check(#sets == 1, "the next request within that time: nothing switched")
    due[1].fn()
    check(#sets == 1 and state == "off", "the old put-back comes due while a request runs: nothing happens")
    PS.release("async")
    check(#due == 2 and #sets == 1, "…and a new wait starts after it")
    PS.hold("download"); PS.release("download")
    due[2].fn()
    check(#sets == 1, "a wait that was overtaken by a later one does nothing")
    due[3].fn()
    check(#sets == 2 and sets[2] == true and state == "on" and lines[#lines] == "wifi: power saving back on", "30 s after the last one: back on, once")
    due[3].fn()
    check(#sets == 2, "…and not twice")
    -- Wi-Fi went off and on during the wait: it starts "on" again
    reset("on"); PS.waiting = nil; due = {}
    PS.hold("async"); PS.release("async")
    state = "on"
    PS.hold("async")
    check(#sets == 2 and sets[2] == false, "Wi-Fi restarted during the wait: found on, turned off again")
    PS.release("async"); due[#due].fn()
    check(state == "on", "…and put back at the end")
    reset("on")
    PS.hold("async")
    PS.restoreIdle()
    check(state == "off" and #sets == 1, "going to sleep leaves a running transfer alone")
    PS.release("async")
    local stale = due[#due].fn
    PS.restoreIdle()
    stale()
    check(state == "on" and #sets == 2 and not PS.waiting, "before sleep restore once and retire the old timer")
    reset("on")
    PS.hold("download")
    PS.release("download")
    local change = stub.set
    stub.set = function() return nil, "temporarily unavailable" end
    due[#due].fn()
    check(PS.restore, "a failed restore is remembered")
    stub.set = change
    PS.restoreIdle()
    check(state == "on" and not PS.restore, "the next idle restore can recover")
    PS.schedule, PS.LINGER, PS.waiting = nil, 0, nil
end

print(string.format("Wi-Fi power saving: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
