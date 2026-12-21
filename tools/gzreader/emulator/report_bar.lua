-- Send to the developer on the bar across the top (gzreader_reportbar.lua): the real send, in its background process,
-- to two stand-in feeds that answer slowly (so the parts show), the second refusing part 2:
--   python3 feed.py 18091 <log> 1.5        python3 feed.py 18092 <log> 1 2
--   GZ_REMOTE_FEED=http://127.0.0.1:18091/open/feed/test GZ_EMU_MODEL=scribe|pw3 GZ_EMU_TREE=<tree>/koreader run.sh report_bar.lua <out>
-- Wi-Fi is said to be connected (the steps don't turn it on). Checks in <out>/rb-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local SENT = "Diagnostic log sent to the developer. Thank you!"
--- The report's strip on the screen, if any.
local function strip()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == "report banner" and not w.closed then return w end
    end
end
--- Is a window in the middle of the screen saying something that starts with `text`?
local function inMiddle(text)
    for _i, win in ipairs(UIM()._window_stack) do
        local w = win.widget
        if type(w.text) == "string" and w.text:sub(1, #text) == text and not tostring(w.name or ""):match("banner$") then return w end
    end
end
local function tapKey(b)
    local x, y, w, h = b:cancelBox()
    b:handleEvent({ handler = "onGesture", args = { { ges = "tap", pos = { x = x + math.floor(w / 2), y = y + math.floor(h / 2) } } } })
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local nm = require("ui/network/manager")
    nm.isWifiOn = function() return true end
    nm.isConnected = function() return true end
    nm.isOnline = function() return true end
    -- (several parts from the emulator's short log; no wait before a refused part goes again)
    local R = require("gzreader_remote")
    R.PART, R.MAX_PARTS = 1200, 5
    -- (what came of each send, as it's said, and a picture of it a moment later: a sent bar is gone in a few seconds)
    local RB = require("gzreader_reportbar")
    -- (the parts the bar says, and a picture at the first: how fast they go depends on the machine)
    local words = RB.words
    E.parts_said = {}
    RB.words = function(k, n)
        if k and n then
            local said = k .. "/" .. n
            if #E.parts_said == 0 then UIM():scheduleIn(0.3, function() E.shot("rb-2-part") end) end
            if E.parts_said[#E.parts_said] ~= said then E.parts_said[#E.parts_said + 1] = said end
            E.parts = n
        end
        return words(k, n)
    end
    local finish = RB.finish
    E.finished = {}
    RB.finish = function(text, ok)
        local on_bar = finish(text, ok)
        local n = #E.finished + 1
        E.finished[n] = { text = text, ok = ok, on_bar = on_bar }
        UIM():scheduleIn(1, function() E.shot("rb-end-" .. n) end)
        return on_bar
    end
    E.say("touch:", tostring(require("gzreader_touch").on()), "feed:", tostring(os.getenv("GZ_REMOTE_FEED") ~= nil))
    plugin():sendLogToDeveloper("The bar across the top, tried in the emulator.")
end, after = 1 })
add({ shot = "rb-1-sending" })
add({ fn = function(E)
    local b = strip()
    check(E, b and not b.done and b.button == "Hide" and b.text:find("^Sending the diagnostic log") and not inMiddle("Sending the diagnostic log"),
        "Send to the developer: the bar says it's being sent, with Hide; nothing in the middle (" .. tostring(b and b.text) .. ")")
end, after = 1 })
add({ wait = 18 })
add({ fn = function(E)
    check(E, (E.parts or 0) > 1 and #E.parts_said > 0, "…then the part it's at, as each goes (" .. table.concat(E.parts_said, " ") .. ")")
    E.parts_said = {}
    local f = E.finished[1]
    check(E, f and f.ok == true and f.text == SENT and f.on_bar == true and not inMiddle("Diagnostic log sent"),
        "sent: said on the bar, not in the middle (" .. tostring(f and f.text) .. ")")
    check(E, not strip(), "…and gone by itself after its few seconds")
    -- Hide: the sending goes on; what came of it is still said
    plugin():sendLogToDeveloper("Hidden while it's sent.")
end, after = 3 })
add({ fn = function(E)
    local b = strip()
    check(E, b and not b.done, "a second send: its bar (" .. tostring(b and b.text) .. ")")
    if b then tapKey(b) end
end, after = 1 })
add({ shot = "rb-4-hidden" })
add({ fn = function(E)
    check(E, not strip() and require("gzreader_reportbar").state == "sending", "Hide puts the bar away; the sending goes on")
end, after = 1 })
add({ wait = 12 })
add({ fn = function(E)
    local f = E.finished[2]
    check(E, f and f.ok == true and f.text == SENT and f.on_bar == true, "…and sent is still said on the bar (" .. tostring(f and f.text) .. ")")
    local b = strip()
    if b then UIM():close(b) end
    -- a part refused (the second feed): how much got there
    local R = require("gzreader_remote")
    R.RETRY_WAIT = 0
    R.reportUrl = function() return "http://127.0.0.1:18092/open/feed/test" end
    plugin():sendLogToDeveloper("One part refused.")
end, after = 1 })
add({ wait = 14 })
add({ fn = function(E)
    local n = E.parts or 0
    local text = string.format("Sent %d of the %d parts of the diagnostic log to the developer; the report server refused the others (http_403). Thank you!", n - 1, n)
    local f = E.finished[3]
    local b, mid = strip(), inMiddle("Sent ")
    if require("gzreader_printbanner").fits(text) then
        check(E, f and f.on_bar == true and b and b.done and b.ok == false and b.text == text and not mid,
            "a part refused: how much got there, on the bar until it's tapped (" .. tostring(f and f.text) .. ")")
    else
        check(E, f and f.on_bar == false and not b and mid and mid.text == text,
            "a part refused: too long for this screen's bar, so said whole in the middle (" .. tostring(f and f.text) .. ")")
    end
    local out = io.open(E.out .. "/rb-checks.txt", "w"); out:write(table.concat(checks, "\n") .. "\n"); out:close()
end, after = 1 })
return s
