-- Connecting to Wi-Fi and updating GZreader on the bar across the top (gzreader_wifibar.lua, gzreader_update.lua),
-- through KOReader's and ZenOS's own Wi-Fi code. The network is a stand-in (whether it's on and connected is set by
-- the steps; GZ_EMU_WIFID=1 for the scan), the update's download writes a stand-in file bit by bit, and nothing is
-- installed (Update.apply and the restart are replaced).
--   GZ_EMU_WIFID=1 GZ_EMU_BOOK=<epub> GZ_EMU_MODEL=scribe|pw3 GZ_EMU_TREE=<tree>/koreader run.sh wifi_update_bar.lua <out>
-- Checks in <out>/wub-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function NM() return require("ui/network/manager") end
local function Net() return require("gzreader_net") end
local function Update() return require("gzreader_update") end
--- The strip called `name` on the screen, if any.
local function strip(name)
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == name and not w.closed then return w end
    end
end
--- Is a window in the middle of the screen saying `text`?
local function inMiddle(text)
    for _i, win in ipairs(UIM()._window_stack) do
        local w = win.widget
        if w.text == text and not tostring(w.name or ""):match("banner$") then return true end
    end
    return false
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
    local nm = NM()
    E.wifi, E.conn = false, false
    nm.isWifiOn = function() return E.wifi end
    nm.isConnected = function() return E.wifi and E.conn end
    nm.isOnline = function() return E.wifi and E.conn end
    -- (asked for by GZreader: on, the check waits for the connection; from the tile: KOReader's own scan)
    nm.turnOnWifi = function(self, cb, interactive)
        E.wifi = true
        if interactive then return self:reconnectOrShowNetworkMenu(cb, interactive) end
        if cb then cb() end
    end
    nm.turnOffWifi = function(_s, cb) E.wifi, E.conn = false, false; if cb then cb() end end
    nm.ifHasAnAddress = function() return E.conn end
    nm.hasDefaultRoute = function() return E.conn end
    nm.canResolveHostnames = function() return E.conn end
    nm.getCurrentNetwork = function() return E.conn and { ssid = "Home" } or nil end
    nm.obtainIP = function() end
    nm.releaseIP = function() end
    Net().routeReady = function() return true end
    G_reader_settings:saveSetting("gzreader_wifi_mode", "auto")
    Net().adopt() -- (GZreader's wraps again: ZenOS's notices go on the bar)
    E.say("touch:", tostring(require("gzreader_touch").on()), "zenos wifi:", tostring(nm._zen_nonblocking_wifi),
        "notices wrapped:", tostring(nm.showWifiNotice == require("gzreader_wifibar")._notice),
        "check wrapped:", tostring(nm.connectivityCheck == require("gzreader_wifibar")._check))
end, after = 3 })

-- 1. something you asked for: GZreader turns Wi-Fi on (Net.run, KOReader's connect-and-wait)
add({ fn = function(E)
    E.ran = 0
    Net().connecting = nil
    Net().run(function() E.ran = E.ran + 1 end, { reason = "emulator: browsing" })
end, after = 3 })
add({ shot = "wub-1-connecting" })
add({ fn = function(E)
    local b = strip("wifi banner")
    check(E, b and b.text == "Connecting to Wi-Fi…" and not b.done and not inMiddle("Connecting to Wi-Fi…"),
        "something you asked for turns Wi-Fi on: \"Connecting to Wi-Fi…\" on the bar, not in the middle (" .. tostring(b and b.text) .. ")")
    E.conn = true
end, after = 4 })
add({ shot = "wub-2-connected" })
add({ fn = function(E)
    check(E, E.ran == 1 and not strip("wifi banner"), "…connected: the bar goes, and what was asked for runs (" .. E.ran .. ")")
    -- no network this time: KOReader's check gives up after 45 s
    E.wifi, E.conn = false, false
    Net().connecting = nil
    Net().run(function() E.ran = E.ran + 1 end, { reason = "emulator: a download" })
end, after = 50 })
add({ shot = "wub-3-no-connection" })
add({ fn = function(E)
    local b = strip("wifi banner")
    check(E, b and b.done and b.ok == false and b.text == "Error connecting to the network" and not inMiddle("Error connecting to the network") and E.ran == 1,
        "no connection: said on the bar for a few seconds, not in a message (" .. tostring(b and b.text) .. ")")
end, after = 10 })
add({ fn = function(E)
    check(E, not strip("wifi banner"), "…and gone by itself")
    -- 2. the quick panel's Wi-Fi tile (KOReader's toggle: Turning on, its scan, Connecting to network …)
    E.wifi, E.conn = false, false
    Net().connecting = nil
    if E.wifid then E.wifid.current = nil end
    G_reader_settings:saveSetting("gzreader_wifi_mode", "auto")
    -- (what KOReader says on the way, as the bar takes it)
    local WB = require("gzreader_wifibar")
    local catch = WB.catch
    WB.catch = function(w)
        local took = catch(w)
        if type(w) == "table" then E.say("KOReader said:", string.format("%q", tostring(w.text)), "tag", tostring(w.tag), took and "(on the bar)" or "") end
        return took
    end
    Net().setMode("on")
    WB.catch = catch
end, after = 2 })
add({ shot = "wub-4-tile" })
add({ fn = function(E)
    local b = strip("wifi banner")
    local middle = inMiddle("Turning on Wi-Fi…") or inMiddle("Scanning for networks…")
    E.say("windows:", E.top())
    check(E, b and not middle, "the quick panel's Wi-Fi tile: KOReader's messages on the bar (" .. tostring(b and b.text) .. ")")
    E.conn = true
end, after = 5 })
add({ fn = function(E)
    check(E, not strip("wifi banner"), "…gone once Wi-Fi is connected")
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.network_list then UIM():close(w) end -- (KOReader's list of networks, if its scan offered it)
    end
    -- 3. ZenOS's notices (its network list, and what it finds after connecting)
    NM():showWifiStarting()
end, after = 2 })
add({ shot = "wub-5-zenos-turning-on" })
add({ fn = function(E)
    local b = strip("wifi banner")
    check(E, b and b.text == "Turning on Wi-Fi…" and not inMiddle("Turning on Wi-Fi…"), "ZenOS turning Wi-Fi on: on the bar (" .. tostring(b and b.text) .. ")")
    NM():showWifiNotice("Connected to Home", nil, true)
    -- (as it is now: the bar goes by itself in a few seconds)
    b = strip("wifi banner")
    check(E, b and b.done and b.ok and b.text == "Connected to Home" and not inMiddle("Connected to Home"), "…Connected to Home, on the bar for a moment")
end, after = 1 })
add({ shot = "wub-6-zenos-connected" })
add({ fn = function(E)
    E.long = "Wi-Fi connected, but DNS lookup failed. Internet access may be unavailable. Try reconnecting."
    NM():showWifiNotice(E.long, 8)
    E.long_fits = require("gzreader_printbanner").fits(E.long)
    local b = strip("wifi banner")
    if E.long_fits then
        check(E, b and b.done and b.ok == false and b.text == E.long and not inMiddle(E.long), "a long problem that fits this screen's bar: on the bar")
    else
        check(E, inMiddle(E.long) and not b, "a problem too long for the bar: ZenOS's own message in the middle, as before")
    end
end, after = 2 })
add({ shot = "wub-7-zenos-long-problem" })
add({ wait = 9 })
add({ fn = function(E)
    check(E, not strip("wifi banner"), "…gone after its few seconds")
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text == E.long then UIM():close(w) end
    end
end, after = 1 })

-- 4. updating GZreader: checking, downloading, ready while a book is open, Install, installing, restarting
add({ fn = function(E)
    E.wifi, E.conn = true, true
    local U = Update()
    U.check = function()
        E.shot("wub-8-checking") -- (checking keeps the screen from being drawn: the bar is shown first)
        return { version = U.currentVersion(), notes = "" }
    end
    U.run()
end, after = 1 })
add({ shot = "wub-9-up-to-date" })
add({ fn = function(E)
    local b = strip("update banner")
    check(E, b and b.done and b.ok and b.text:match("is up to date%.$") ~= nil, "checking for updates: on the bar, then up to date (" .. tostring(b and b.text) .. ")")
    local U = Update()
    local SIZE = 30 * 102400
    U.get = function(_url, path)
        local f = io.open(path, "wb")
        for _i = 1, 30 do f:write(string.rep("x", 102400)); f:flush(); require("ffi/util").usleep(300000) end
        f:close()
        return 200
    end
    U.apply = function()
        E.applied = (E.applied or 0) + 1
        E.shot("wub-c-installing")
        return true
    end
    E.restarts = 0
    UIM().restartKOReader = function() E.restarts = E.restarts + 1 end
    U.closeBook = function() return false end
    if b then UIM():close(b) end
    U.download({ version = "2026.12.21", url = "https://example.com/gzreader-update.zip", size = SIZE, notes = "" })
end, after = 4 })
add({ shot = "wub-a-downloading" })
add({ fn = function(E)
    local b = strip("update banner")
    check(E, b and not b.done and b.button == "Stop" and b.text:find("Updating to GZreader 2026.12.21", 1, true) and (b.frac or 0) > 0,
        "the update downloads: on the bar with Stop, how far along it (" .. tostring(b and b.text) .. ")")
    -- a book opened meanwhile: it mustn't be installed under it
    os.execute("mkdir -p /mnt/us/GZreader && cp " .. (os.getenv("GZ_EMU_BOOK") or "book.epub") .. " '/mnt/us/GZreader/Update bar.epub'")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/Update bar.epub")
end, after = 14 })
add({ shot = "wub-b-ready-over-book" })
add({ fn = function(E)
    local b = strip("update banner")
    check(E, b and b.button == "Install" and b.text == "GZreader 2026.12.21 is ready \u{00B7} it installs at Home" and (E.applied or 0) == 0
        and require("apps/reader/readerui").instance ~= nil, "downloaded with a book open: not installed under it; the bar says it's ready, with Install (" .. tostring(b and b.text) .. ")")
    tapKey(b)
end, after = 3 })
add({ shot = "wub-d-restarting" })
add({ fn = function(E)
    local b = strip("update banner")
    check(E, E.applied == 1 and b and b.done and b.ok and b.text == "GZreader 2026.12.21 installed. Restarting…", "Install: installed, and it says it's restarting (" .. tostring(b and b.text) .. ")")
end, after = 3 })
add({ fn = function(E)
    check(E, E.restarts == 1, "…and GZreader restarts (" .. tostring(E.restarts) .. ")")
    local f = io.open(E.out .. "/wub-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
