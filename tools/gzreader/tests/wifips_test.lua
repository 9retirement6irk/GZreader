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
local quits = {}
local UIManager = { quit = function(_um, code) quits[#quits + 1] = code or true end }
package.loaded["ui/uimanager"] = UIManager
local PS = require("gzreader_wifips")
PS.MARK = os.tmpname() -- (the real one is in /tmp on the Kindle)
os.remove(PS.MARK)

local state, sets, fail_get, fail_set = "on", {}, nil, nil
local on_how, hows = { value = 0, flags = 0, fixed = 0 }, {} -- how this driver describes "on"; what each set came with
local stub = {
    get = function(ifname)
        if fail_get then return nil, fail_get end
        check(ifname == "wlan0", "the Kindle's interface")
        return state, nil, state == "on" and { value = on_how.value, flags = on_how.flags, fixed = on_how.fixed } or { value = 0, flags = 0, fixed = 0 }
    end,
    set = function(_ifname, on, how)
        if fail_set then return nil, fail_set end
        sets[#sets + 1] = on
        hows[#sets] = how or false
        state = on and "on" or "off"
        return true
    end,
}
PS.io = stub
PS.LINGER = 0 -- (the first part: put back at once; the waiting is tested by itself below)
local function reset(s)
    state, sets, hows, lines, fail_get, fail_set = s, {}, {}, {}, nil, nil
    PS.holding, PS.restore, PS.how, PS.adopted = {}, false, nil, true
    os.remove(PS.MARK)
end
local function readAll(path) local f = io.open(path); if not f then return nil end; local t = f:read("*a"); f:close(); return t end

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


print("== put back the way the driver itself described it, and looked at afterwards")
;(function()
    -- the Scribe's kind of driver: "on" is a mode (its value), and a plain "on" leaves it off
    local take = stub.set
    on_how = { value = 2, flags = 4100, fixed = 0 }
    stub.set = function(_ifname, on, how)
        sets[#sets + 1] = on
        hows[#sets] = how or false
        if not on then state = "off" elseif type(how) == "table" and how.value == 2 then state = "on" end
        return true
    end
    reset("on")
    PS.hold("update")
    check(state == "off" and hows[1] == false, "turned off with nothing but \"off\"")
    PS.release("update")
    check(state == "on" and #sets == 2 and type(hows[2]) == "table" and hows[2].value == 2 and hows[2].flags == 4100,
        "put back with the driver's own description of \"on\" (its value and flags), and it reads on")
    check(lines[#lines] == "wifi: power saving back on" and not PS.restore and PS.how == nil, "…said only once it reads on; nothing owed")
    PS.hold("async"); PS.release("async")
    check(#sets == 4 and state == "on", "the next request on the same connection switches it off and on again")

    -- a driver that wants the plain "on" and not what it answered
    on_how = { value = 7, flags = 0, fixed = 0 }
    stub.set = function(_ifname, on, how)
        sets[#sets + 1] = on
        hows[#sets] = how or false
        if not on then state = "off" elseif how == nil then state = "on" end
        return true
    end
    reset("on")
    PS.hold("download"); PS.release("download")
    check(state == "on" and #sets == 3 and hows[2] ~= false and hows[3] == false, "its own description not taken: the plain \"on\" is tried, and takes")

    -- a driver where nothing puts it back
    on_how = { value = 2, flags = 4100, fixed = 0 }
    stub.set = function(_ifname, on, how)
        sets[#sets + 1] = on
        hows[#sets] = how or false
        if not on then state = "off" end
        return true
    end
    reset("on")
    PS.hold("download"); PS.release("download")
    check(state == "off" and PS.restore and PS.ignored
        and (lines[#lines] or ""):find("still reads off after turning it back on", 1, true) ~= nil,
        "\"on\" accepted and still off: said so (not \"back on\"), and still owed")
    check(readAll(PS.MARK) ~= nil, "…and still marked for the next run")
    local n = #sets
    state = "on" -- (the next connection starts it on again)
    PS.hold("download")
    check(#sets == n and state == "on", "never turned off again on this Kindle until GZreader restarts")
    PS.release("download")
    check(not PS.restore and readAll(PS.MARK) == nil and lines[#lines] == "wifi: power saving back on",
        "once it reads on, nothing is owed and the mark is gone")
    n = #sets
    PS.hold("async"); PS.release("async")
    check(#sets == n and state == "on", "…and still not turned off after that")
    PS.ignored = false
    on_how = { value = 0, flags = 0, fixed = 0 }
    stub.set = take
end)()

print("== looked at again while something transfers: the Kindle's own Wi-Fi service turns it back on")
;(function()
    -- (what the Scribe's and the Colorsoft's firmware does: off when the Kindle has joined a
    -- network, on again when the connection is set up, through the same switch in the driver)
    local due = {}
    PS.watchSchedule = function(secs, fn) due[#due + 1] = { secs = secs, fn = fn } end
    local function said(text)
        local c = 0
        for _i, l in ipairs(lines) do if l:find(text, 1, true) then c = c + 1 end end
        return c
    end
    local function look() local d = table.remove(due, 1); if d then d.fn() end; return d end
    local function start(s) reset(s); due, PS.watching, PS.again = {}, nil, 0 end
    on_how = { value = 2, flags = 4100, fixed = 0 }

    start("on")
    PS.hold("download")
    check(sets[1] == false and #due == 1 and due[1].secs == PS.WATCH and PS.WATCH == 5,
        "a transfer turns it off, and it's looked at again 5 s later")
    look()
    check(#sets == 1 and #due == 1, "still off: nothing done, and the next look is set")
    state = "on" -- (the Kindle's Wi-Fi service: the connection is set up)
    look()
    check(#sets == 2 and sets[2] == false and state == "off", "back on in the middle of the transfer: off again")
    check(said("power saving was back on during a transfer (the Kindle's Wi-Fi service): off again · time 1") == 1, "and the log says so")
    state = "on"; look()
    state = "on"; look()
    state = "on"; look()
    check(#sets == 5 and state == "off", "as often as it comes back")
    check(said("off again · time 2") == 1 and said("off again · time 3") == 0 and said("off again · time 4") == 1,
        "the log has the 1st, 2nd and 4th time, not every one")
    PS.release("download")
    check(sets[6] == true and state == "on" and type(hows[6]) == "table" and hows[6].value == 2 and hows[6].flags == 4100,
        "after the transfer it's put back as the driver described it")
    local left = #due
    state = "on"
    look()
    check(left == 1 and #sets == 6 and #due == 0, "the look that was still set does nothing after the last transfer, and sets no other")

    -- joined a moment ago: the Kindle's service has it off itself, and turns it on a few seconds into the transfer
    start("off")
    PS.hold("update")
    check(#sets == 0 and not PS.restore and #due == 1, "off already when the transfer starts: left alone, but looked at again")
    state = "on"
    look()
    check(#sets == 1 and sets[1] == false and PS.restore == true and PS.how.value == 2, "turned on under the transfer: off, and now ours to put back")
    PS.release("update")
    check(sets[2] == true and hows[2].value == 2 and state == "on", "which the end of the transfer does")

    -- a transfer that starts before Wi-Fi is up
    start("on")
    fail_get = "No such device"
    PS.hold("download")
    check(#sets == 0 and said("power saving unknown") == 1 and #due == 1, "nothing to read yet: said once, looked at again")
    look()
    check(#sets == 0 and said("power saving unknown") == 1, "still nothing: not said again")
    fail_get = nil
    look()
    check(sets[1] == false and state == "off" and said("off again · time 1") == 1, "Wi-Fi is up and it reads on: off for the rest of the transfer")
    PS.release("download")
    check(sets[2] == true, "and back on after it")

    -- two transfers: one watch, which lasts until the last of them ends
    start("on")
    PS.hold("download"); PS.hold("async")
    check(#due == 1, "a second transfer doesn't start a second watch")
    PS.release("download")
    state = "on"
    look()
    check(sets[#sets] == false and #due == 1, "the first one ended, the other still runs: still watched")
    PS.release("async")

    -- a put-back that can't be done is never asked for
    start("on")
    PS.hold("download")
    fail_set = "Operation not permitted"
    state = "on"
    look()
    check(said("couldn't turn power saving off") == 0 and #due == 1, "can't turn it off again: no line every 5 s, the watch goes on")
    fail_set = nil
    PS.release("download")

    -- closing GZreader ends the watch
    start("on")
    PS.hold("update")
    PS.leaving()
    state = "on"
    look()
    check(sets[#sets] == true and state == "on" and #due == 0, "GZreader closing: put back, and the watch doesn't turn it off again")

    -- where it's never touched, it isn't watched
    start("on")
    PS.model = "Kindle3"
    PS.hold("download")
    check(#due == 0 and #sets == 0, "Kindle 3: no watch")
    PS.release("download")
    PS.model = nil
    start("on")
    PS.WATCH = 0
    PS.hold("download")
    check(#due == 0 and sets[1] == false, "PS.WATCH = 0: turned off once, not watched")
    PS.release("download")
    PS.WATCH = 5

    -- the real scheduler
    start("on")
    PS.watchSchedule = nil
    local asked
    UIManager.scheduleIn = function(_um, secs, fn) asked = { secs = secs, fn = fn } end
    PS.hold("download")
    check(asked and asked.secs == 5, "on the device the look is UIManager's (scheduleIn)")
    state = "on"
    asked.fn()
    check(sets[#sets] == false and state == "off", "and does the same")
    PS.release("download")
    UIManager.scheduleIn = nil

    on_how = { value = 0, flags = 0, fixed = 0 }
    PS.watchSchedule, PS.watching, PS.again = nil, nil, 0
end)()

print("== a driver asked through iw (the Paperwhite 3): on and off, nothing to give back")
;(function()
    local real_get, real_set = stub.get, stub.set
    stub.get = function() if fail_get then return nil, fail_get end; return state end -- (no `how`: iw has none)
    reset("on")
    PS.hold("download")
    check(sets[1] == false and state == "off" and PS.restore == true and PS.how == nil, "a download turns it off")
    check((lines[1] or "") == "wifi: power saving off while transferring (download)", "the log has no driver's numbers then")
    PS.release("download")
    check(sets[2] == true and hows[2] == false and state == "on" and PS.restore == false, "and back on after it, with a plain \"on\"")
    check((lines[2] or "") == "wifi: power saving back on", "which the log says once it reads on")
    stub.get, stub.set = real_get, real_set
end)()

print("== left off by the last run (an update's restart, a crash): the next run puts it back")
;(function()
    local due = {}
    PS.schedule = function(secs, fn) due[#due + 1] = { secs = secs, fn = fn } end
    PS.LINGER = 30
    on_how = { value = 2, flags = 4100, fixed = 0 }
    reset("on"); PS.waiting = nil
    PS.hold("update")
    check(readAll(PS.MARK) == "wlan0 2 4100 0\n", "turning it off leaves a mark: the interface and three numbers, nothing else")
    PS.release("update")
    check(#due == 1 and state == "off", "the update is downloaded: the put-back waits 30 s")
    -- GZreader restarts before the 30 s are over (the update installs)
    check(PS.hooked and #quits == 0, "closing GZreader is watched once something is owed")
    UIManager:quit(85)
    check(state == "on" and #sets == 2 and hows[2] and hows[2].value == 2 and quits[1] == 85,
        "the restart puts it back first (as the driver described it), then restarts")
    check(lines[#lines] == "wifi: power saving back on (GZreader is closing)" and readAll(PS.MARK) == nil, "…logged, and the mark is gone")
    due[1].fn()
    check(#sets == 2, "the wait that was overtaken does nothing")
    UIManager:quit()
    check(#sets == 2 and #quits == 2, "closing with nothing owed changes nothing")

    -- a transfer still running when GZreader closes
    reset("on"); PS.waiting = nil
    PS.hold("download")
    PS.leaving()
    check(state == "on" and next(PS.holding) == nil, "closing mid-download: back on as well")

    -- it couldn't be put back while closing (Wi-Fi already off): the next run knows
    reset("on"); PS.waiting = nil; due = {}
    PS.hold("update")
    fail_set = "No such device"
    PS.leaving()
    check(PS.restore and readAll(PS.MARK) == "wlan0 2 4100 0\n", "not put back while closing: still marked")
    -- …the next run: nothing in memory, the mark on disk, the driver still off
    fail_set = nil
    PS.holding, PS.restore, PS.how, PS.adopted, PS.waiting = {}, false, nil, false, nil
    sets, hows, lines = {}, {}, {}
    PS.hold("house")
    check(PS.restore and PS.how and PS.how.value == 2 and #due == 1 and due[1].secs == 30 and #sets == 0,
        "the next run's first use of the network finds the mark: owed, and due in 30 s")
    check((lines[1] or ""):find("left off when GZreader last stopped", 1, true) ~= nil, "…and says so")
    due[1].fn()
    check(state == "on" and hows[1] and hows[1].value == 2 and readAll(PS.MARK) == nil and not PS.restore,
        "put back as the last run found it; the mark is gone")

    -- the next run starts with a transfer: nothing is switched until that ends
    reset("on"); PS.waiting = nil; due = {}
    PS.hold("update"); PS.holding, PS.restore, PS.how, PS.adopted = {}, false, nil, false
    sets, hows = {}, {}
    PS.hold("async")
    check(#sets == 0 and #due == 0 and PS.restore, "a transfer first: it stays off for it, nothing switched")
    PS.release("async"); due[#due].fn()
    check(state == "on" and #sets == 1 and readAll(PS.MARK) == nil, "…and back on when that ends")

    -- Wi-Fi was off and on between the runs: the driver started on again
    reset("on"); PS.waiting = nil; due = {}
    PS.hold("update"); PS.holding, PS.restore, PS.how, PS.adopted = {}, false, nil, false
    state, sets, hows = "on", {}, {}
    PS.hold("download")
    check(sets[1] == false and #sets == 1 and readAll(PS.MARK) == "wlan0 2 4100 0\n", "a new connection since: off for this transfer as usual, marked again")
    PS.release("download"); due[#due].fn()
    check(state == "on" and readAll(PS.MARK) == nil, "…and back on after it")

    -- a mark that isn't one
    reset("off"); PS.adopted = false
    local f = io.open(PS.MARK, "w"); f:write("wlan0; rm -rf /\n"); f:close()
    PS.hold("async"); PS.release("async")
    check(#sets == 0 and not PS.restore, "a mark that isn't three numbers is not believed")
    os.remove(PS.MARK)
    local mod = readAll(REPO .. "/plugins/gzreader.koplugin/gzreader_wifips.lua")
    check(mod:find('MARK = "/tmp/gzreader-wifips"', 1, true) ~= nil, "the mark is in /tmp: gone when the Kindle restarts")
    PS.schedule, PS.LINGER, PS.waiting = nil, 0, nil
    on_how = { value = 0, flags = 0, fixed = 0 }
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
