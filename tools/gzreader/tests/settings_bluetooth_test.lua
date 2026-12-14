-- Settings → Audio → Bluetooth (or the first page, with no Audio) on Kindles with Bluetooth: ZenOS's
-- Bluetooth module, its Kindle adapter and its device list, brought back
-- with GZreader's gate (common/gz_bluetooth.lua: only Kindles whose Amazon
-- Bluetooth service answers; one question, no lipc-get-prop process).
--   luajit settings_bluetooth_test.lua <zenos plugin dir>
local ZEN = arg[1]
package.path = ZEN .. "/?.lua;" .. package.path
local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

-- KOReader stand-ins
local scheduled = {}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, s, fn) scheduled[#scheduled + 1] = { s = s, fn = fn } end,
    unschedule = function() end,
    broadcastEvent = function() end,
    forceRePaint = function() end,
}
package.loaded["ui/event"] = { new = function(_self, name) return { name = name } end }
package.loaded["gettext"] = package.loaded["gettext"] or function(t) return t end
-- (ZenOS 4.4's Kindle adapter loads its HID setup, which looks at files: none here)
package.loaded["libs/libkoreader-lfs"] = package.loaded["libs/libkoreader-lfs"] or { attributes = function() return nil end, dir = function() return function() end end }
local logged = {}
package.loaded["common/zen_logger"] = { new = function()
    local function log(...) logged[#logged + 1] = table.concat({ ... }, " ") end
    return { info = log, warn = log, dbg = log }
end }

local function reload(name)
    package.loaded[name] = nil
    return require(name)
end

print("== does this device have Bluetooth? (common/gz_bluetooth)")
;(function()
    local G = reload("common/gz_bluetooth")
    local kindle = { isKindle = function() return true end }
    local nook = { isKindle = function() return false end }
    local closed, asked = 0, 0
    local function lipcWith(get)
        return { init = function()
            return { get_int_property = function(_h, svc, prop) asked = asked + 1; return get(svc, prop) end,
                     close = function() closed = closed + 1 end }
        end }
    end
    G.device, G.lipc = nook, lipcWith(function() return 2 end)
    check(G.present() == false and asked == 0, "a Nook: no, nothing asked")
    G.device = kindle
    G.lipc = lipcWith(function(svc, prop) if svc == "com.lab126.btfd" and prop == "BTstate" then return 0 end end)
    check(G.present() == true and closed == 1, "a Kindle whose btfd answers (Bluetooth off): yes; the handle closed")
    G.lipc = lipcWith(function() return 2 end)
    check(G.present() == true, "…and with Bluetooth on")
    G.lipc = lipcWith(function() error("no such service com.lab126.btfd") end)
    check(G.present() == false, "a Paperwhite 3 (no btfd service): no, no error")
    G.lipc = { init = function() return nil end }
    check(G.present() == false, "lipc can't be opened: no")
    G.lipc = { init = function() error("boom") end }
    check(G.present() == false, "lipc init fails: no")
    G.lipc = nil
    package.loaded["liblipclua"] = nil
    package.preload["liblipclua"] = function() error("module 'liblipclua' not found") end
    check(G.present() == false, "a Kindle 3 (firmware 3.x, no liblipclua): no")
    package.preload["liblipclua"] = nil
    local src = assert(io.open(ZEN .. "/common/gz_bluetooth.lua")):read("*a")
    check(not src:find("io.popen", 1, true) and not src:find("os.execute", 1, true),
        "never starts a lipc-get-prop process")
end)()

print("== ZenOS's Bluetooth module behind the gate")
;(function()
    local present = false
    package.loaded["common/gz_bluetooth"] = { present = function() present = present; return present end }
    local adapter_loaded = 0
    package.preload["modules/menu/bluetooth_adapters/kindle"] = function()
        adapter_loaded = adapter_loaded + 1
        return {
            state = 2,
            readState = function() return package.loaded["modules/menu/bluetooth_adapters/kindle"].state, "LIPC" end,
            setPower = function(enabled, req)
                package.loaded["modules/menu/bluetooth_adapters/kindle"].state = enabled and 2 or 0
                req.verify({ 0 })
                return true
            end,
        }
    end
    local BT = reload("modules/menu/bluetooth/bluetooth")
    check(BT.isAvailable() == false and BT.getState() == nil and BT.isEnabled() == false,
        "no Bluetooth: not available, no state")
    check(BT.setEnabled(true) == false and BT.toggle() == false, "no Bluetooth: can't be turned on")
    check(adapter_loaded == 0, "no Bluetooth: the Kindle adapter isn't even loaded")
    -- the answer is kept: no second question
    local asked = 0
    package.loaded["common/gz_bluetooth"] = { present = function() asked = asked + 1; return true end }
    BT.isAvailable(); BT.getState()
    check(asked == 0, "the answer is kept for the session (no second question)")

    BT = reload("modules/menu/bluetooth/bluetooth")
    check(BT.isAvailable() == true and BT.getState() == true and asked == 1, "a Kindle with Bluetooth: available, on (asked once)")
    local result
    BT.toggle(function(ok) result = ok end)
    check(result == true and BT.getState() == false and BT.getCachedState() == false, "toggle turns it off")
    BT.toggle(function(ok) result = ok end)
    check(result == true and BT.isEnabled() == true, "…and on again")
    package.preload["modules/menu/bluetooth_adapters/kindle"] = nil
    package.loaded["modules/menu/bluetooth_adapters/kindle"] = nil
end)()

print("== the Kindle adapter: devices, pair, connect")
;(function()
    -- Amazon's lists as libopenlipclua hands them over
    local lists = {
        ListDiscovered = { { address = "aa:bb:cc:00:00:01", name = "Desk Speaker", rssi = -40 },
                           { address = "aa:bb:cc:00:00:02", name = "Car Radio" } },
        ListPaired = { { address = "aa:bb:cc:00:00:02", name = "Car Radio" } },
        ListConnected = {},
    }
    local set = {}
    package.loaded["libopenlipclua"] = { open_no_name = function()
        return {
            new_hasharray = function() return { destroy = function() end } end,
            access_hash_property = function(_h, _svc, prop)
                return { to_table = function() return lists[prop] end, destroy = function() end }
            end,
            set_string_property = function(_h, svc, prop, v)
                set[#set + 1] = svc .. " " .. prop .. " " .. v
                if prop == "Bond" then table.insert(lists.ListPaired, { address = v }) end
                if prop == "Connect" then table.insert(lists.ListConnected, { address = v }) end
            end,
            close = function() end,
        }
    end }
    local Kindle = reload("modules/menu/bluetooth_adapters/kindle")
    local a = Kindle.new()
    local devices = a.getDeviceList()
    check(devices and #devices == 2, "two devices found")
    check(devices[1].name == "Desk Speaker" and not devices[1].paired and devices[1].rssi == -40, "a new one: not paired")
    check(devices[2].name == "Car Radio" and devices[2].paired and not devices[2].connected, "a paired one, not connected")
    local ok
    a.pair(devices[1], function(r) ok = r end)
    check(ok == true and set[1] == "com.lab126.btfd Bond AA:BB:CC:00:00:01", "Pair: Bond with its address (upper case since ZenOS 4.4), then it's paired")
    a.connect(devices[2], function(r) ok = r end)
    check(ok == true and set[2] == "com.lab126.btfd Connect AA:BB:CC:00:00:02", "Connect: Connect with its address")
    a.connect({ address = "not an address" }, function(r) ok = r end)
    check(ok == false and #set == 2, "a bad address isn't sent")
    for _i, line in ipairs(logged) do
        if line:find("Desk Speaker", 1, true) or line:lower():find("aa:bb:cc", 1, true) then
            check(false, "a device's name or address in the log: " .. line)
        end
    end
    check(true, "no device names or addresses in the log")
end)()

print("== the Kindle's root filesystem is never changed")
;(function()
    -- ZenOS 4.4's remotes and controllers setup remounts the root filesystem to add a udev rule and
    -- a script, and edits dmcc.sh. Newer Kindles check the root filesystem (dm-verity): GZreader
    -- never changes it (the owner, 2026-12-12). The real module, on a Kindle where ZenOS would do it:
    local path = ZEN .. "/modules/menu/bluetooth_adapters/kindle_hid.lua"
    local ran, written, removed = {}, {}, {}
    local env = setmetatable({
        require = function(name)
            if name == "libs/libkoreader-lfs" then
                -- every file "is there": the stock Bluetooth tool, /dev/uhid, Kindle HID Passthrough and its uninstallers
                return { attributes = function() return "file" end }
            end
            return require(name)
        end,
        os = setmetatable({
            execute = function(cmd) ran[#ran + 1] = cmd; return 0 end,
            remove = function(p) removed[#removed + 1] = p; return true end,
        }, { __index = os }),
        io = setmetatable({
            open = function(p, mode)
                if mode and mode:find("[wa+]") then written[#written + 1] = p end
                return nil
            end,
            popen = function(cmd) ran[#ran + 1] = cmd; return nil end,
        }, { __index = io }),
    }, { __index = _G })
    local chunk = assert(loadfile(path))
    setfenv(chunk, env)
    local Hid = chunk()
    check(Hid.GZ_ROOT_READ_ONLY == true, "the remotes setup is marked: root stays as it is")
    check(Hid.isSupported() == false, "…so it isn't offered (no pairing prompt, no undo row, no start-up question)")
    if Hid.passthroughInstalled then -- (ZenOS 4.4.1)
        check(Hid.passthrough() == false and Hid.passthroughInstalled() == true,
            "Kindle HID Passthrough installed: seen, but GZreader raises no conflict over it")
    end
    local set_up = Hid.setup()
    local undone = Hid.teardown()
    local uninstalled = Hid.removePassthrough and Hid.removePassthrough() or false
    check(set_up == false and uninstalled == false, "setup and the uninstall say no")
    check(undone ~= nil, "the undo runs without remounting (checked below)")
    local touched
    for _i, cmd in ipairs(ran) do
        if cmd:find("mntroot", 1, true) or cmd:find("mount", 1, true) or cmd:find("sed ", 1, true) or cmd:find("mkdir", 1, true)
            or cmd:find("chmod", 1, true) or cmd:find("kpm", 1, true) or cmd:find("install.sh", 1, true) or cmd:find("udevadm", 1, true) then
            touched = cmd
        end
    end
    check(touched == nil, "no command that remounts, edits system files or runs another program's uninstaller" .. (touched and (": " .. touched) or ""))
    local bad
    for _i, p in ipairs(written) do if p:sub(1, 8) ~= "/mnt/us/" and p:sub(1, 5) ~= "/tmp/" then bad = p end end
    for _i, p in ipairs(removed) do if p:sub(1, 8) ~= "/mnt/us/" and p:sub(1, 5) ~= "/tmp/" then bad = p end end
    check(bad == nil, "nothing written or removed outside the user drive and /tmp" .. (bad and (": " .. bad) or ""))
    -- and nowhere else in what runs on a Kindle: no remount of the root filesystem at all
    local repo = ZEN .. "/../.."
    local out = io.popen("grep -rnI -E 'mntroot|mount +-o +[a-z,]*remount|mount +-o +rw' '" .. repo .. "/plugins' '" .. repo .. "/frontend' '"
        .. repo .. "/platform/kindle' --include='*.lua' --include='*.sh' --include='*.json' 2>/dev/null")
    local others = {}
    for line in out:lines() do
        -- (not the guard that names these commands in order to refuse them, frontend/gzrootguard.lua,
        -- nor the changelog's sentence about it)
        if not line:find("bluetooth_adapters/kindle_hid.lua", 1, true) and not line:find("frontend/gzrootguard.lua", 1, true)
            and not line:find("gzreader_changelog.lua", 1, true) then others[#others + 1] = line end
    end
    out:close()
    check(#others == 0, "no other file that runs on a Kindle remounts the root filesystem" .. (others[1] and (": " .. others[1]) or ""))
end)()

print("== the device list screen and the Settings row")
;(function()
    local sw = assert(io.open(ZEN .. "/modules/menu/bluetooth_switcher.lua")):read("*a")
    check(not sw:find("bluetooth_adapters/kobo", 1, true) and not sw:find("bluetooth_adapters/pocketbook", 1, true),
        "the switcher loads only the Kindle adapter (GZreader has no Kobo/PocketBook ones)")
    check(sw:find("Bluetooth.isAvailable() and Kindle", 1, true) ~= nil, "…and only on a Kindle with Bluetooth")
    -- the undo of ZenOS 4.4's remotes and controllers setup: here, not in Advanced (the owner, 2026-12-05)
    local a1 = sw:find("local function hid_undo_rows()", 1, true)
    local a2 = sw:find("local function status_items(message)", 1, true)
    local rows_fn = a1 and a2 and sw:sub(a1, a2 - 1) or ""
    local env = { package = { loaded = {} }, require = function() end, ipairs = ipairs, _ = function(t) return t end }
    local applied = false
    env.package.loaded["modules/menu/bluetooth_adapters/kindle_hid"] = { isSupported = function() return true end,
        isApplied = function() return applied end }
    local shown = {}
    env.UIManager = { show = function(_s, w) shown[#shown + 1] = w end }
    env.ConfirmBox = { new = function(_c, o) return o end }
    env.InfoMessage = { new = function(_c, o) return o end }
    local chunk = load(rows_fn .. "\nreturn hid_undo_rows", "rows", "t", env)
    local hid_undo_rows = chunk and chunk()
    local before = hid_undo_rows and #hid_undo_rows()
    applied = true
    local after = hid_undo_rows and hid_undo_rows()
    if after and after[1] then after[1].callback() end
    check(before == 0 and after and #after == 1 and after[1].text == "Undo remote and controller setup"
        and shown[1] and shown[1].ok_text == "Undo and restart",
        "Bluetooth devices: \"Undo remote and controller setup\" at the foot only while its system changes are there; it asks first")
    check(select(2, sw:gsub("for _i, row in ipairs%(hid_undo_rows%(%)%) do rows%[#rows %+ 1%] = row end", "")) == 2,
        "…under the device list and under a status (searching, none found, off)")
    local gen = assert(io.open(ZEN .. "/modules/settings/sections/general_settings.lua")):read("*a")
    check(gen:find("if Bluetooth.isAvailable() then", 1, true) and gen:find('require("modules/menu/bluetooth_switcher").open', 1, true),
        "Settings → General has the Bluetooth row (tick: on/off; tap: the devices) where Bluetooth is available")
    local f = io.open(ZEN .. "/modules/menu/bluetooth_adapters/kobo.lua")
    check(f == nil, "no Kobo adapter shipped")
    if f then f:close() end
end)()

print("== ZenOS 4.4.1: the light slider, and Kindle HID Passthrough")
;(function()
    local function src(rel) local f = assert(io.open(ZEN .. "/" .. rel)); local s = f:read("*a"); f:close(); return s end
    local g = src("modules/global/global.lua")
    check(g:find('frontlight_bar         = "modules/global/patches/frontlight_bar"', 1, true) and g:find('load_patch("frontlight_bar")', 1, true),
        "the light and warmth slider (frontlight_bar) is loaded")
    check(not g:find('load_patch("opds")', 1, true) and not g:find('load_patch("cloud_storage_home")', 1, true),
        "…and still no OPDS or cloud storage patches (GZreader ships neither)")
    local f = io.open(ZEN .. "/modules/global/patches/frontlight_bar.lua")
    check(f ~= nil, "frontlight_bar.lua is there")
    if f then f:close() end
    check(src("modules/menu/bluetooth_adapters/kindle.lua"):find("Settings > Audio > Bluetooth", 1, true) ~= nil
        and not src("modules/menu/bluetooth_adapters/kindle.lua"):find("Zen Settings", 1, true),
        "after the passthrough is uninstalled: GZreader's own Settings path")
    local inc = src("modules/filebrowser/patches/incompatible_plugins_check.lua")
    check(inc:find('ok_text = _("GZreader\'s Bluetooth")', 1, true) and not inc:find('_("Zen Bluetooth', 1, true),
        "the choice at start names GZreader's Bluetooth")

    -- the real kindle_hid: installed or not by the files on the Kindle
    local files = {}
    local saved_lfs = package.loaded["libs/libkoreader-lfs"]
    package.loaded["libs/libkoreader-lfs"] = { attributes = function(p) return files[p] and "file" or nil end }
    local Hid = reload("modules/menu/bluetooth_adapters/kindle_hid")
    check(Hid.passthroughInstalled() == false and Hid.passthrough() == false, "no trace of Kindle HID Passthrough: not installed")
    files["/etc/upstart/hid-passthrough.conf"] = true
    check(Hid.passthroughInstalled() == true and Hid.passthrough() == false,
        "a trace of it on a Kindle without ZenOS's remote support: installed, but nothing to choose (no question at start)")
    files["/usr/bin/ace_bt_cli"], files["/dev/uhid"] = true, true
    check(Hid.passthrough() == false, "…on a Kindle that has it too: still no question (GZreader never uninstalls it: that changes system files)")

    -- hid_keys leaves the buttons to the passthrough
    local saved = {}
    for _i, n in ipairs({ "device", "common/hid_pads", "common/hid_keys" }) do saved[n] = package.loaded[n] end
    package.loaded["device"] = { isKindle = function() return true end, input = { registerEventAdjustHook = function() end } }
    package.loaded["common/hid_pads"] = {}
    local ok, Keys = pcall(reload, "common/hid_keys")
    check(ok and Keys.supported() == false, "with it installed, GZreader maps no remote buttons itself: " .. tostring(ok and "" or Keys))
    files = {}
    ok, Keys = pcall(reload, "common/hid_keys")
    check(ok and Keys.supported() == true, "without it: as before")
    for n, v in pairs(saved) do package.loaded[n] = v end
    package.loaded["common/hid_pads"] = saved["common/hid_pads"]
    package.loaded["device"] = saved["device"]
    package.loaded["common/hid_keys"] = saved["common/hid_keys"]
    package.loaded["libs/libkoreader-lfs"] = saved_lfs
    package.loaded["modules/menu/bluetooth_adapters/kindle_hid"] = nil
end)()

print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
