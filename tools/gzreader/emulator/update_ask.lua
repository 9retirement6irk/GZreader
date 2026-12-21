-- An update that's there, asked on the bar across the top with Changelog, Update and Cancel (gzreader_update.lua's
-- Update.ask, gzreader_printbanner.lua's keys), in place of the window in the middle of the screen. The check is a
-- stand-in (nothing is asked of GitHub), the download writes a stand-in file bit by bit, and nothing is installed.
--   GZ_EMU_MODEL=scribe|pw3 GZ_EMU_TREE=<tree>/koreader run.sh update_ask.lua <out>
-- Checks in <out>/ua-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function Update() return require("gzreader_update") end
local function Banner() return require("gzreader_printbanner") end
--- The strip called `name` on the screen, if any.
local function strip(name)
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == name and not w.closed then return w end
    end
end
--- A question in a window in the middle of the screen (the old one)?
local function questionWindow()
    for _i, win in ipairs(UIM()._window_stack) do
        if win.widget.ok_callback and win.widget.ok_text == "Update" then return true end
    end
    return false
end
--- Changelog's window, if it's on the screen.
local function notesWindow()
    local win = Update().notes_win
    if not win then return nil end
    for _i, w in ipairs(UIM()._window_stack) do if w.widget == win then return win end end
end
--- A tap on the bar's key called `label`, as a finger's: through the bar's own handling of touches.
local function tapKey(b, label)
    local boxes = Banner().keyBoxes(b.keys, b.dimen.w)
    for i, key in ipairs(b.keys) do
        if key.text == label then
            b:handleEvent({ handler = "onGesture", args = { { ges = "tap",
                pos = { x = boxes[i].x + math.floor(boxes[i].w / 2), y = math.floor(b.dimen.h / 2) } } } })
            return true
        end
    end
    return false
end
local function keyNames(b)
    local out = {}
    for i, key in ipairs(b and b.keys or {}) do out[i] = tostring(key.text) .. (key.strong and "*" or "") end
    return table.concat(out, " | ")
end

local NOTES = table.concat({
    "- Checking for an update asks on the bar across the top, with Changelog, Update and Cancel.",
    "- Changelog shows what came with the new version, whole, under the bar.",
    "- The planner no longer ends GZreader at Done on a colour Kindle.",
    "- Sending a report to the developer shows on the bar, with the part it's sending.",
    "- The Notes tab's scroll bar follows a drag at once.",
    "- A refused part of a report no longer stops the others.",
}, "\n")

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    -- (connected: nothing to turn on)
    local nm = require("ui/network/manager")
    nm.isWifiOn = function() return true end
    nm.isConnected = function() return true end
    nm.isOnline = function() return true end
    require("gzreader_net").routeReady = function() return true end
    local U = Update()
    E.offer = { version = "2026.12.21", notes = "\n" .. NOTES .. "\n", page = "https://example.com/releases/2026.12.21",
        url = "https://example.com/gzreader-update.zip", size = 60 * 102400 }
    U.check = function() return E.offer end
    U.isNewer = function() return true end
    -- (the download runs in a process of its own: what it fetched is counted in a file)
    E.fetched = function()
        local f = io.open(E.out .. "/ua-fetched.txt")
        local n = f and #f:read("*a") or 0
        if f then f:close() end
        return n
    end
    os.remove(E.out .. "/ua-fetched.txt")
    local counted = E.out .. "/ua-fetched.txt"
    U.get = function(_url, path)
        if not path then return 404 end -- (the daily check's own look at the feed, a little after the start: nothing there)
        local mark = io.open(counted, "a")
        if mark then mark:write("x"); mark:close() end
        local f = io.open(path, "wb")
        for _i = 1, 60 do f:write(string.rep("x", 102400)); f:flush(); require("ffi/util").usleep(300000) end
        f:close()
        return 200
    end
    U.apply = function() E.applied = (E.applied or 0) + 1; return true end
    UIM().restartKOReader = function() E.restarts = (E.restarts or 0) + 1 end
    E.say("touch:", tostring(require("gzreader_touch").on()), "installed:", U.currentVersion())
    U.run()
end, after = 3 })
add({ shot = "ua-1-asked" })
add({ fn = function(E)
    local b = strip("update banner")
    E.say("the bar:", tostring(b and b.text), "keys:", keyNames(b))
    check(E, b and b.text == "GZreader 2026.12.21 is available" and keyNames(b) == "Changelog | Update* | Cancel" and not b.done and not questionWindow(),
        "an update's there: asked on the bar with Changelog, Update and Cancel; no window in the middle (" .. tostring(b and b.text) .. ")")
    local boxes, first = Banner().keyBoxes(b.keys, b.dimen.w)
    E.say("keys at:", boxes[1].x, boxes[1].w, boxes[2].x, boxes[2].w, boxes[3].x, boxes[3].w, "of", b.dimen.w, "words end before", first)
    check(E, Banner().fitsBeside(b.text, b.keys) and boxes[3].x + boxes[3].w < b.dimen.w and boxes[1].x > b.dimen.w * 0.3,
        "…the words fit beside the three keys on this screen, uncut")
    tapKey(b, "Changelog")
end, after = 3 })
add({ shot = "ua-2-changelog" })
add({ fn = function(E)
    local b, win = strip("update banner"), notesWindow()
    local d = win and win.frame and win.frame.dimen
    E.say("Changelog's window:", tostring(d and d.y), tostring(d and d.h), "bar:", tostring(b and b.dimen.h), "screen:", require("device").screen:getHeight())
    check(E, b and win and d and d.y >= b.dimen.h and d.y + d.h <= require("device").screen:getHeight(),
        "Changelog: its window opens under the bar (top at " .. tostring(d and d.y) .. ", the bar " .. tostring(b and b.dimen.h) .. " high), all of it on the screen; the bar stays")
    check(E, win and win.text:find("Installed now: " .. Update().currentVersion(), 1, true) == 1 and win.text:find(NOTES, 1, true) ~= nil
        and win.text:find("Your settings, books and reading progress are kept.", 1, true) ~= nil,
        "…the version installed now, the new one's notes whole, and that nothing of yours is lost")
    tapKey(b, "Changelog")
    local count = 0
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.title == "GZreader 2026.12.21" then count = count + 1 end end
    check(E, count == 1, "…Changelog again while it's open: still one window (" .. count .. ")")
    -- its own Close
    win:onClose()
end, after = 2 })
add({ shot = "ua-3-changelog-closed" })
add({ fn = function(E)
    local b = strip("update banner")
    check(E, b and not notesWindow() and Update().notes_win == nil and keyNames(b) == "Changelog | Update* | Cancel",
        "…closed by its own key: the bar is still there with its three keys")
    tapKey(b, "Changelog")
    E.asked = b
end, after = 2 })
add({ fn = function(E)
    check(E, notesWindow() ~= nil, "…and Changelog opens it again")
    tapKey(E.asked, "Update")
end, after = 5 })
add({ shot = "ua-4-updating" })
add({ fn = function(E)
    local b = strip("update banner")
    check(E, E.asked.closed and not notesWindow() and b and b ~= E.asked and not b.keys and b.button == "Stop"
        and b.text:find("Updating to GZreader 2026.12.21", 1, true) == 1 and (b.frac or 0) > 0 and E.fetched() == 1,
        "Update: the Changelog window and the question go, and it downloads on the bar with Stop (" .. tostring(b and b.text) .. ")")
    check(E, require("gzreader_downloadbanner").otherStrip() == true, "…a book's download bar waits while the update downloads, as before")
    -- Stop: nothing installed
    local x, y, w, h = b:cancelBox()
    b:handleEvent({ handler = "onGesture", args = { { ges = "tap", pos = { x = x + math.floor(w / 2), y = y + math.floor(h / 2) } } } })
end, after = 4 })
add({ fn = function(E)
    check(E, not strip("update banner") and (E.applied or 0) == 0 and Update().installing == nil, "…Stop stops it: no bar, nothing installed")
    Update().run()
end, after = 3 })
add({ fn = function(E)
    local b = strip("update banner")
    E.asked = b
    check(E, b and b.keys ~= nil and require("gzreader_downloadbanner").otherStrip() == false,
        "asked again: a book's download bar doesn't wait for a bar that only asks")
    -- a book's "Downloaded" bar comes over the question, and the question is back after it
    E.over = require("gzreader_downloadbanner").ready("Dune", nil, 0)
end, after = 2 })
add({ shot = "ua-5-download-over-question" })
add({ fn = function(E)
    local d = strip("download banner")
    local st = UIM()._window_stack
    local lowered = false
    for _i, win in ipairs(st) do if win.widget == E.asked and ((win.y or 0) ~= 0 or win.gz_print_shift) then lowered = true end end
    check(E, E.over == true and d and st[#st].widget == d and not E.asked.closed and not lowered,
        "a book that's arrived says so on its own bar, over the question (which stays where it is under it, not drawn lower)")
end, after = 10 }) -- (the "Downloaded" bar's 8 seconds, gzreader_downloadbanner.lua's READY_FOR)
add({ shot = "ua-6-question-back" })
add({ fn = function(E)
    local b = strip("update banner")
    local st = UIM()._window_stack
    check(E, not strip("download banner") and b == E.asked and st[#st].widget == b, "…and the question is back once that bar has gone")
    tapKey(b, "Cancel")
    E.after_cancel = b
end, after = 3 })
add({ fn = function(E)
    check(E, E.after_cancel.closed and not strip("update banner") and E.fetched() == 1 and Update().installing == nil,
        "Cancel: the bar goes; nothing's downloaded (" .. E.fetched() .. " download in all, the one that was stopped)")
    -- a test build: its whole name when it fits beside the keys, else its build
    E.offer = { version = "2026.12.21-beta.ad2214c", beta = true, notes = "\u{2022} One change\n\u{2022} Another change", url = "https://example.com/b.zip", size = 1024 }
    Update().run()
end, after = 3 })
add({ shot = "ua-7-test-build" })
add({ fn = function(E)
    local b = strip("update banner")
    local whole = "Test build 2026.12.21-beta.ad2214c is available"
    local fits = Banner().fitsBeside(whole, b.keys)
    E.say("test build on the bar:", tostring(b and b.text), "the whole name fits:", tostring(fits))
    check(E, b and ((fits and b.text == whole) or (not fits and b.text == "Test build ad2214c is available")) and Banner().fitsBeside(b.text, b.keys),
        "a test build: " .. (fits and "its whole name fits beside the keys on this screen" or "its build on the bar (the whole name doesn't fit beside the keys on this screen)")
        .. " (" .. tostring(b and b.text) .. ")")
    tapKey(b, "Changelog")
end, after = 2 })
add({ shot = "ua-8-test-build-changelog" })
add({ fn = function(E)
    local b, win = strip("update banner"), notesWindow()
    check(E, win and win.title == "Test build 2026.12.21-beta.ad2214c" and win.text:find("\u{2022} One change\n\u{2022} Another change", 1, true) ~= nil
        and not win.text:find("Full release notes", 1, true), "…its Changelog: the whole name as the title, its newest changes")
    tapKey(b, "Cancel")
    check(E, not notesWindow() and not strip("update banner"), "…Cancel with Changelog open: both go")
    local f = io.open(E.out .. "/ua-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
