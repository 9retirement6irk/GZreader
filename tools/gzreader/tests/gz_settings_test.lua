-- Settings as GZreader arranges and trims it: the first page (Wi-Fi at the
-- top, General, Display and light, …, Privacy and diagnostics, About:
-- common/gz_settings_tree.lua), Privacy and diagnostics → Advanced (no Debug
-- logging / Clear all gestures / Plugin management), About (GZreader's
-- version first), Report a problem → Send to the developer,
-- the KOReader section without the items that clash, no Manga / News /
-- Calibre Search tabs. ZenOS's settings modules are real; the rest are stubs.
--   luajit gz_settings_test.lua <plugins/zenos.koplugin>
local ZEN = arg[1]
package.path = ZEN .. "/?.lua;" .. ZEN .. "/../../frontend/?.lua;" .. package.path
-- (the tree as gz_settings_tree.lua builds it: what Settings makes of it afterwards,
-- common/gz_settings_tidy.lua, is gz_settings_tidy_test.lua's)
package.loaded["common/gz_settings_tidy"] = { apply = function(root) return root end }
local function magic()
    local m
    m = setmetatable({}, { __index = function() return m end, __call = function() return m end,
        __concat = function() return "" end, __tostring = function() return "" end })
    return m
end
local real = {
    ["modules/settings/zen_settings"] = true,
    ["modules/settings/sections/extras_settings"] = true,
    ["modules/settings/sections/global_settings"] = true,
    ["modules/settings/sections/general_settings"] = true,
    ["modules/settings/sections/advanced_settings"] = true,
    ["modules/settings/sections/gz_screen_refresh"] = true,
    ["modules/settings/sections/about_settings"] = true,
    ["modules/settings/sections/interface_settings"] = true,
    ["modules/settings/zen_settings_utils"] = true,
    ["modules/settings/koreader_settings"] = true,
    ["common/gz_settings"] = true,
    ["common/gz_settings_tree"] = true,
    ["common/gz_settings_icons"] = true,
    ["common/inline_icon_map"] = true,
    ["common/gz_wifi_icon"] = true,
    gzreader_sleeppreview = true,
    gzreader_catalog = true, -- (Home and tabs → Catalog pages)
    gzsleepmode = true, -- (frontend/: which sleep screen, where its pictures come from)
}
local PLUGIN = arg[2] -- plugins/gzreader.koplugin (the Wallpaper tiles)
if PLUGIN then package.path = PLUGIN .. "/?.lua;" .. package.path end
-- GZreader's plugin as Settings sees it
local sent = 0
local storage_shown
local no_diagnostics = false -- (GZreader's diagnostics rows missing: About's Report a bug is used)
local gz = {
    sendLogToDeveloper = function() sent = sent + 1 end,
    immichSettingsItems = function() return { { text = "Connect with QR code" }, { text = "Connect by typing" } } end,
    sectionItems = function(_self, section)
        if section ~= "general" then return {} end
        return {
            lock = { text = "Lock screen" },
            -- (gzreader_net.lua Net.menuItem)
            wifi = { text = "Wi-Fi", mandatory_func = function() return "Auto" end, sub_item_table = {
                { text = "On", radio = true }, { text = "Off", radio = true },
                { text = "Auto (only when needed)", radio = true, separator = true } } },
            diagnostics = not no_diagnostics and {
                { text = "Diagnostic logging" },
                { text = "Send debug reports automatically" },
                { text = "Report a problem" },
                { text = "Send diagnostic log to a browser (QR code)" },
                { text = "Save diagnostic log (USB)" },
            } or nil,
        }
    end,
}
local vivid_supported, vivid = false, false
local stubs = {
    ["common/color_style"] = {
        isSupported = function() return vivid_supported end,
        isVivid = function() return vivid end,
        setVivid = function(_cfg, on) vivid = on; return true end,
    },
    -- branded as frontend/gettext.lua does: "KOReader"/"ZenOS" inside a UI string → "GZreader"
    gettext = function(s)
        if s == "KOReader" or s == "KOReader menu" or s == "KOReader settings" then return s end
        return (s:gsub("KOReader", "GZreader"):gsub("ZenOS", "GZreader"))
    end,
    ["ffi/util"] = { template = function(f, ...) local a = { ... }
        return (f:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end)) end },
    ["common/ui/icon_menu_item"] = { installMenuPatch = function() end, decorate = function(item) return item end },
    ["common/plugin_root"] = "",
    -- ZenOS's Home section (its rows; the Downloads tab's come after them in Settings)
    ["modules/settings/sections/library_settings/home_settings"] = { build = function()
        return { text = "Home", sub_item_table = { { text = "Widgets ▸" }, { text = "Edit mode" }, { text = "Presets" }, { text = "Show top status bar" } } }
    end },
    ["modules/settings/zenpm_installer"] = { build_item = function() return nil end },
    ["modules/filebrowser/patches/rakuyomi"] = { is_available = function() return false end },
    ["apps/reader/readerui"] = {},
    ["apps/filemanager/filemanager"] = { instance = { gzreader = gz } },
    ["gzreader_update"] = { currentVersion = function() return "1.26.10" end },
    version = "v2026.07.1",
    ["gzreader_timezone"] = { label = function() return "UTC−5" end, menuItems = function() return {} end },
    ["gzreader_storage"] = { settingsItems = function(g, page)
        storage_shown = { g = g, page = page }
        return { { text = "Free on this Kindle" }, { text = "Books", sub_item_table = {} } }
    end },
    ["ui/language"] = { getLangMenuTable = function() return { text = "Language", sub_item_table = { { text = "English" } } } end },
    -- KOReader's Screen menu, as Settings → KOReader copies it (Settings → Display and light → Screen)
    ["modules/menu/app_launcher/native_menu"] = {
        settingsItems = function(_scope, id)
            if id ~= "screen" then return {} end
            local eink = { { text = "Full refresh rate", separator = true, sub_item_table = {} },
                { text = "Use smaller panning rate" }, { text = "Avoid mandatory black flashes in UI" } }
            eink._zen_refresh = function() return { { text = "Full refresh rate", separator = true }, { text = "Flash keyboard" } } end
            return { { id = "screen", text = "Screen", sub_item_table = {
                { id = "screensaver", text = "Sleep screen" }, { id = "autodim", text = "Automatic dimmer" },
                { id = "screen_rotation", text = "Rotation" }, { id = "screen_dpi", text = "Screen DPI" },
                { id = "screen_eink_opt", text = "E-ink settings", sub_item_table = eink },
                { id = "screen_timeout", text = "Screen timeout" }, { id = "fullscreen", text = "Fullscreen" },
            } } }
        end,
    },
    -- KOReader's NetworkMgr: its HTTP proxy and Network info rows (General → Wi-Fi)
    ["ui/network/manager"] = {
        getProxyMenuTable = function() return { text_func = function() return "HTTP proxy " end,
            checked_func = function() return false end, callback = function() end, hold_input = { title = "Enter proxy address" } } end,
        getInfoMenuTable = function() return { text = "Network info", keep_menu_open = true, callback = function() end } end,
    },
    ["ui/elements/common_settings_menu_table"] = { time = { text = "Time and date",
        sub_item_table = { { text = "12-hour clock" }, { text = "Set time" } } } },
}
table.insert(package.loaders, 2, function(name)
    if stubs[name] ~= nil then local v = stubs[name]; return function() return v end end
    if real[name] then return nil end
    return function() return magic() end
end)
G_reader_settings = setmetatable({}, { __index = function() return function() end end })

local ok_count, fail = 0, 0
local function check(c, n) if c then ok_count = ok_count + 1 print("  ok   " .. n) else fail = fail + 1 print("  FAIL " .. n) end end

local function text(it)
    local s = rawget(it, "text")
    if s == nil and type(rawget(it, "text_func")) == "function" then
        local okf, v = pcall(it.text_func); s = okf and v or nil
    end
    return type(s) == "string" and s or "?"
end
local function texts(list)
    local t = {}
    for _i, it in ipairs(type(list) == "table" and list or {}) do t[#t + 1] = text(it) end
    return "|" .. table.concat(t, "|") .. "|"
end
local function find(list, name)
    for _i, it in ipairs(list or {}) do if text(it) == name then return it end end
end
local function read(path)
    local f = assert(io.open(ZEN .. "/" .. path, "rb")); local s = f:read("*a"); f:close(); return s
end

local config = { features = {}, lockdown = {}, custom_icons = { active_pack = "" }, navbar = { show_tabs = {} }, _meta = {} }
local plugin = { config = config, saveConfig = function() end, version = "4.3.0" }
-- (ZenOS 4.4's Kindle HID setup: supported here, its system changes not made; its undo row shows only once they are)
local hid_applied = false
package.loaded["modules/menu/bluetooth_adapters/kindle_hid"] = { isSupported = function() return true end,
    isApplied = function() return hid_applied end, teardown = function() return true end, reboot = function() end }
do
    local author = assert(loadfile(ZEN .. "/common/author_sort.lua"))()
    check(author.key("Ada North", "authors_last") == "North" and author.key("North, Ada", "authors") == "Ada",
        "author sort handles first and last names")
    check(author.countLess(5, 3) and not author.countLess(2, 3) and author.countLess(3, 3, function() return true end),
        "more books first, ties use names")
    local adapter = read("modules/menu/bluetooth_adapters/kindle.lua")
    check(not adapter:find("stop audiomgrd", 1, true) and not adapter:find("/var/log/messages", 1, true),
        "Kindle Bluetooth leaves audio running and does not collect system logs")
    check(not read("main.lua"):find("zen_updater.build_skipped_changelog_text", 1, true),
        "the GZreader updater has its own skipped version notes")
end
-- Exercise the upstream colour backend against temporary files only.
do
    local function backend(kind)
        local device = { isKindle = function() return kind == "kindle" end, isKobo = function() return kind == "kobo" end,
            hasColorScreen = function() return true end, exit = function() return "exit" end }
        local redraws = 0
        local modules = { device = device, ["ui/uimanager"] = { setDirty = function(_, scope, mode)
            if scope == "all" and mode == "full" then redraws = redraws + 1 end
        end }, ["libs/libkoreader-lfs"] = { attributes = function(path) local f = io.open(path, "r"); if f then f:close(); return "file" end end } }
        local chunk = assert(loadfile(ZEN .. "/common/color_style.lua"))
        setfenv(chunk, setmetatable({ require = function(name) return modules[name] end }, { __index = _G }))
        local color = chunk()
        local param, stash, original, vivid_file = os.tmpname(), os.tmpname(), os.tmpname(), os.tmpname()
        color.stash = stash
        color.kindle.param, color.kindle.vivid, color.kobo.param = param, vivid_file, param
        local function current()
            local file = assert(io.open(param, "r"))
            local value = file:read("*l")
            file:close()
            return value
        end
        local file = assert(io.open(param, "w"))
        file:write(original, "\n")
        file:close()
        local cfg = {}
        color.init(cfg)
        check(current() == original and not color.isVivid(cfg), kind .. ": stock colours on startup")
        if kind == "grey" then
            check(not color.isSupported() and not color.setVivid(cfg, true) and redraws == 0, "no colour control: no write or redraw")
        else
            check(color.setVivid(cfg, true) and current() == color[kind].vivid and color.isVivid(cfg) and redraws == 1,
                kind .. ": vivid selected and screen refreshed")
            check(color.setVivid(cfg, false) and current() == original and redraws == 2, kind .. ": original colours restored")
            color.setVivid(cfg, true)
            check(device:exit() == "exit" and current() == original, kind .. ": exit restores original colours")
        end
        for _, path in ipairs({ param, stash, original, vivid_file }) do os.remove(path) end
    end
    backend("grey")
    backend("kindle")
    backend("kobo")
end
local okb, root = pcall(require("modules/settings/zen_settings").build, plugin)
check(okb and type(root) == "table", "Settings build " .. tostring(not okb and root or ""))
if okb then
    local items = root.sub_item_table
    print("    Settings: " .. texts(items))
    -- (Reader's section is a stub here, so no Reader: settings_reader_test.lua; no Audio: settings_audio_test.lua)
    check(texts(items) == "|Wi-Fi|Bluetooth|General|Display and light|Sleep and wallpaper|Home and tabs|Accounts and services|Privacy and diagnostics|",
        "Settings: Wi-Fi and Bluetooth (no Audio here to hold it), General, Display and light, Sleep and wallpaper, Home and tabs, Accounts and services, Privacy and diagnostics " .. texts(items))
    check(#items <= 9, "the first page fits on one screen (nine rows)")
    local lines = {}
    for i, it in ipairs(items) do if it.separator then lines[#lines + 1] = i end end
    do -- Home and tabs: GZreader's Catalog pages row (the pages' order), before the Downloads tab
        local ht
        for _i, it in ipairs(items) do if it.text == "Home and tabs" then ht = it.sub_item_table end end
        local names = {}
        for _i, it in ipairs(ht or {}) do names[#names + 1] = tostring(it.text) end
        local joined = "|" .. table.concat(names, "|") .. "|"
        check(joined:find("|Catalog pages|", 1, true) and (not joined:find("Downloads tab", 1, true) or joined:find("|Catalog pages|Downloads tab|", 1, true)),
            "Home and tabs: Catalog pages (their order) " .. joined)
    end
    check(table.concat(lines, ",") == "2,5,6,7", "lines after Bluetooth, Sleep and wallpaper, Home and tabs, Accounts and services " .. table.concat(lines, ","))
    local general = find(items, "General").sub_item_table
    local sleep = find(items, "Sleep and wallpaper")
    local rows = sleep.sub_item_table or sleep.sub_item_table_func()
    check(find(rows, "Lock screen") and not find(general, "Lock screen"), "Lock screen under Sleep and wallpaper")
    local gen = texts(general)
    print("    General: " .. gen)
    check(gen == "|About|Software update|Storage|Battery|Time and date|Language|Transfer|Add-ons|Printing|Setup Guide|",
        "General: About (as on iOS), Software update, Storage, Battery, Time and date, Language, then Transfer, Add-ons (ZenPM), Printing and Setup Guide " .. gen)
    check(type(find(general, "Add-ons").sub_item_table_func) == "function", "General → Add-ons: GZreader's page (gzreader_addons.lua)")
    check(find(general, "Language").separator == true, "a line under Language")
    local transfer = find(general, "Transfer")
    check(texts(transfer and transfer.sub_item_table) == "|Copy to or from another GZreader|Sync through a computer|",
        "General → Transfer: Copy to or from another GZreader, Sync through a computer " .. texts(transfer and transfer.sub_item_table))
    local privacy = find(items, "Privacy and diagnostics").sub_item_table
    local pr = texts(privacy)
    print("    Privacy and diagnostics: " .. pr)
    check(pr == "|Diagnostic logging|Send debug reports automatically|Report a problem|Send diagnostic log to a browser (QR code)|Save diagnostic log (USB)|Advanced|",
        "Privacy and diagnostics: the diagnostic log's rows, Report a problem among them, then Advanced " .. pr)
    check(privacy[5].separator == true, "a line above Advanced")
    local advanced = find(privacy, "Advanced")
    local adv = texts(advanced and advanced.sub_item_table)
    print("    Advanced: " .. adv)
    check(adv == "|Hide connection alerts|KOReader settings|Reset GZreader|",
        "Privacy and diagnostics → Advanced: Hide connection alerts (ZenOS 4.4), KOReader settings, then Reset GZreader " .. adv)
    do
        hid_applied = true
        local adv2 = texts(require("modules/settings/sections/advanced_settings").build({ config = {}, plugin = plugin }))
        hid_applied = false
        check(adv2 == "|Hide connection alerts|",
            "…not the undo of the remotes and controllers setup, even once it's done: that's on Bluetooth's own page " .. adv2)
    end
    -- Reset GZreader: last, under a line, asks GZreader's reset (gzreader_reset.lua)
    local reset = advanced.sub_item_table[#advanced.sub_item_table]
    local asked_reset, menu_closed
    package.loaded["gzreader_reset"] = { confirm = function(g) asked_reset = g end }
    pcall(reset.callback, { closeMenu = function() menu_closed = true end })
    package.loaded["gzreader_reset"] = nil
    check(advanced.sub_item_table[#advanced.sub_item_table - 1].separator == true and reset.icon_glyph ~= nil and asked_reset == gz and menu_closed,
        "Reset GZreader: last, under a line, with an icon; it closes Settings and asks first (gzreader_reset.confirm)")
    check(find(items, "About") == nil, "no About on the first page (General → About)")
    local about_rows = find(general, "About").sub_item_table
    check(not texts(about_rows):find("Advanced", 1, true) and not texts(about_rows):find("Report a bug", 1, true)
            and not texts(about_rows):find("Setup Guide", 1, true) and not texts(about_rows):find("Send debug", 1, true),
        "About: only what it says (no Advanced, Report a bug, Setup Guide or debug reports) " .. texts(about_rows))
    local accounts = find(items, "Accounts and services")
    local cl = texts(accounts and accounts.sub_item_table)
    local im = accounts and find(accounts.sub_item_table, "Photos")
    local okim, imitems = pcall(function() return im.sub_item_table_func() end)
    -- (gzreader_usbsync is a stub here: a Kindle without Wi-Fi, so no House; zen_settings_test.lua has it)
    check(cl == "|Books|Notes|Calendar|Photos|Daily paper|" and im.mandatory == "Immich" and okim
            and texts(imitems) == "|Connect with QR code|Connect by typing|",
        "Accounts and services: Books, Notes, Calendar, Photos (Immich, GZreader's rows in it), Daily paper " .. cl)
    check(find(accounts.sub_item_table, "Daily paper").mandatory == "Feeds", "…the daily paper: its feeds")
    local books = find(accounts.sub_item_table, "Books")
    gz.serverName = function() return "Grimmory" end
    check(books.mandatory_func() == "Grimmory" and find(accounts.sub_item_table, "Notes").mandatory == "Memos"
            and find(accounts.sub_item_table, "Calendar").mandatory == "CalDAV",
        "each row says the service it uses on the right")
    gz.serverName = function() return "BookOrbit" end
    check(books.mandatory_func() == "BookOrbit", "Books: BookOrbit when this Kindle is signed in to BookOrbit")
    gz.serverName = nil
    check(books.mandatory_func() == "Grimmory", "…Grimmory when GZreader can't say")
    -- a service whose sign-in the device hub looks after says so instead
    local was_hub = package.loaded["gzreader_hub"]
    package.loaded["gzreader_hub"] = { managed = function() return { books = true, notes = true } end }
    check(books.mandatory_func() == "Managed by hub" and find(accounts.sub_item_table, "Notes").mandatory_func() == "Managed by hub"
            and find(accounts.sub_item_table, "Calendar").mandatory_func() == "CalDAV" and im.mandatory_func() == "Immich",
        "a service the device hub manages says Managed by hub on the right; the others their service")
    package.loaded["gzreader_hub"] = was_hub
    -- KOReader settings: KOReader's whole menu, nothing left out
    local ko = find(advanced.sub_item_table, "KOReader settings")
    local asked
    package.loaded["modules/menu/app_launcher/native_menu"] = { settingsItems = function(scope, id, opts)
        asked = { scope = scope, id = id, unfiltered = type(opts) == "table" and opts.unfiltered }
        return { { text = "Plugin management" }, { text = "Network" } }
    end }
    local ko_rows = ko and ko.sub_item_table_func and ko.sub_item_table_func()
    package.loaded["modules/menu/app_launcher/native_menu"] = nil
    check(ko and ko._zen_settings_root == "koreader" and texts(ko_rows) == "|Plugin management|Network|"
            and asked and asked.scope == "active" and asked.id == nil and asked.unfiltered == true,
        "KOReader settings: KOReader's own menu of what's open, unfiltered " .. texts(ko_rows))
    for _i, gone in ipairs({ "Diagnostic logging", "Report a problem", "Save diagnostic log (USB)", "Advanced", "Wi-Fi", "Sleep", "Screen" }) do
        check(not gen:find("|" .. gone .. "|", 1, true), "not in General: " .. gone)
    end
    for _i, gone in ipairs({ "Debug logging", "Clear all gestures", "Plugin management", "Patch management" }) do
        check(not adv:find("|" .. gone .. "|", 1, true), "not in Advanced: " .. gone)
    end
    for _i, gone in ipairs({ "Show hidden files", "Extract metadata" }) do
        check(not adv:find("|" .. gone .. "|", 1, true), "not in Advanced (hidden on GZreader): " .. gone)
    end
    check(not adv:find("|Allow dragging reader modals|", 1, true), "no Allow dragging reader modals (hidden on GZreader)")
    -- Display and light → Screen: KOReader's Screen menu, GZreader's flash rows in its E-ink settings
    for _i, moved in ipairs({ "Partial pages refresh", "Flash when the screen changes" }) do
        check(not adv:find("|" .. moved .. "|", 1, true), "not in Advanced any more: " .. moved)
    end
    local display = find(items, "Display and light").sub_item_table
    print("    Display and light: " .. texts(display))
    check(texts(display):find("^|Screen|Brightness and warmth|Dark mode|") ~= nil and display[3].separator == true,
        "Display and light: Screen, Brightness and warmth, Dark mode, then a line " .. texts(display))
    check(not find(display, "Color"), "no vivid toggle on screens without a colour control")
    vivid_supported = true
    local color_root = require("modules/settings/zen_settings").build(plugin).sub_item_table
    local color = find(find(color_root, "Display and light").sub_item_table, "Color")
    local toggle = color and find(color.sub_item_table, "Vivid colors")
    check(toggle and not toggle.checked_func() and not find(find(color_root, "General").sub_item_table, "Color"),
        "vivid colours in Display and light only, initially off")
    if toggle then
        toggle.callback()
        check(toggle.checked_func(), "vivid colours turn on")
        toggle.callback()
        check(not toggle.checked_func(), "vivid colours turn off")
    end
    vivid_supported = false
    local screen = find(display, "Screen")
    local srows = screen and screen.sub_item_table_func and screen.sub_item_table_func()
    print("    Screen: " .. texts(srows))
    check(texts(srows) == "|Automatic dimmer|Screen DPI|E-ink settings|Screen timeout|Fullscreen|",
        "Screen: KOReader's Screen menu without Sleep screen and Rotation (GZreader has them elsewhere) " .. texts(srows))
    local einkrows = find(srows or {}, "E-ink settings")
    local rt = texts(einkrows and einkrows.sub_item_table)
    print("    E-ink settings: " .. rt)
    check(rt == "|Full refresh rate|Flash on every page turn|Flash when the screen changes|Partial pages refresh|Use smaller panning rate|Avoid mandatory black flashes in UI|",
        "E-ink settings: Full refresh rate, then GZreader's page turns, screen changes, partial pages (a Kindle 3), then KOReader's others " .. rt)
    check(einkrows.sub_item_table[4].separator == true and not einkrows.sub_item_table[1].separator,
        "a line under GZreader's rows, none between them and Full refresh rate")
    check(texts(einkrows.sub_item_table._zen_refresh()) == "|Full refresh rate|Flash on every page turn|Flash when the screen changes|Partial pages refresh|Flash keyboard|",
        "…and still there after the page refreshes")
    check(not texts(srows):find("CBZ", 1, true) and not rt:find("CBZ", 1, true), "no Flash on every CBZ page turn")
    -- the Settings page builds Screen's rows again from KOReader's on a refresh: GZreader's rows come back too
    do -- KOReader settings leaves a trace in the log before each part is gathered (a freeze there said nothing)
        local GS = require("common/gz_settings")
        local saved_log = package.loaded["gzreader_log"]
        local lines = {}
        package.loaded["gzreader_log"] = { infoNow = function(sync, ...) local t = { ... } for i = 1, #t do t[i] = tostring(t[i]) end
            lines[#lines + 1] = (sync and "sync " or "") .. table.concat(t, " ") end }
        local gathered = 0
        local native = { settingsItems = function(scope, id, opts)
            return { { text = "Tools", sub_item_table_func = function() gathered = gathered + 1; return { { text = "row" } } end }, { text = "Plain" } }
        end }
        local item = GS.koreaderMenuItem(nil, native)
        local roots = item.sub_item_table_func()
        check(#roots == 2 and lines[1] == "sync settings: KOReader settings: gathering KOReader's menu" and lines[2] == "sync settings: KOReader settings: 2 sections",
            "KOReader settings: the log says it's gathering KOReader's menu, written to the storage at once, then how many sections")
        local rows = roots[1].sub_item_table_func()
        check(#rows == 1 and gathered == 1 and lines[3] == "sync settings: KOReader settings: opening Tools" and #lines == 3,
            "…and each section says it's opening before its rows are gathered (a quick one says nothing more)")
        GS.traced(roots)
        roots[1].sub_item_table_func()
        check(lines[4] == "sync settings: KOReader settings: opening Tools" and #lines == 4, "…wrapped once however often it's asked for")
        native.settingsItems = function() error("boom") end
        local none = GS.koreaderMenuItem(nil, native).sub_item_table_func()
        check(#none == 0 and lines[6]:find("could not be gathered", 1, true), "…a failure is said too, and the list is empty")
        package.loaded["gzreader_log"] = saved_log
    end
    local again = require("common/gz_settings").withFlashRows(setmetatable({ { id = "screen_eink_opt", text = "E-ink settings", sub_item_table = { { text = "Full refresh rate" } } },
        _zen_refresh = function() return { { id = "screen_eink_opt", text = "E-ink settings", sub_item_table = { { text = "Full refresh rate" }, { text = "Flash keyboard" } } } } end }, nil),
        { { text = "A" } })
    local fresh = again._zen_refresh()
    check(texts(fresh[1].sub_item_table) == "|Full refresh rate|A|Flash keyboard|", "after Screen's own refresh too " .. texts(fresh[1].sub_item_table))
    local GzS = require("common/gz_settings")
    check(GzS.KOREADER_DUPLICATES.screen == true and not GzS.KOREADER_HIDDEN.screen, "Settings → KOReader: no Screen menu (Display and light has it)")
    check(texts(GzS.screenItems({ settingsItems = function() error("no menu") end }, { { text = "A" } })) == "|A|",
        "no KOReader menu to copy: GZreader's rows alone")
    check(texts(GzS.withFlashRows({ { id = "screen_dpi", text = "Screen DPI" } }, { { text = "A" } })) == "|Screen DPI|A|",
        "no E-ink settings: GZreader's rows at the end")
    local rsrc = read("modules/settings/sections/reader_settings.lua")
    check(not rsrc:find('_("Flash on every', 1, true), "Reader → Appearance: no flash settings left")
    local asrc = read("modules/settings/sections/advanced_settings.lua")
    check(not asrc:find('_("Partial pages refresh")', 1, true) and not asrc:find('_("Flash when the screen changes")', 1, true),
        "Advanced: no flash settings left")
    -- what each Kindle sees (gzreader_eink: page turns on every Kindle, screen changes without REAGL)
    local function refreshTexts(eink)
        local keep = package.loaded["gzreader_eink"]
        package.loaded["gzreader_eink"] = eink or nil
        -- (none: requiring it fails, as without GZreader's plugin)
        package.preload["gzreader_eink"] = not eink and function() error("no gzreader_eink") end or nil
        local list = require("modules/settings/sections/gz_screen_refresh").build({ config = config, plugin = plugin })
        package.loaded["gzreader_eink"], package.preload["gzreader_eink"] = keep, nil
        return texts(list)
    end
    local function eink(reagl)
        return { flashPageTurns = function() return not reagl end, pageTurnsTicked = function() return not reagl end,
            setFlashPageTurns = function() end, applies = function() return not reagl end,
            enabled = function() return true end, setEnabled = function() end }
    end
    check(refreshTexts(eink(true)) == "|Flash on every page turn|Partial pages refresh|",
        "a Paperwhite (REAGL): no Flash when the screen changes")
    check(refreshTexts(eink(false)) == "|Flash on every page turn|Flash when the screen changes|Partial pages refresh|",
        "a Kindle 3: all three")
    check(refreshTexts(false) == "|Partial pages refresh|", "without GZreader's e-ink module: ZenOS's one")
    -- ticking it changes what it did before
    local partial
    for _i, it in ipairs(require("modules/settings/sections/gz_screen_refresh").build({ config = config, plugin = plugin })) do
        if text(it) == "Partial pages refresh" then partial = it end
    end
    config.features.partial_page_repaint = nil
    partial.callback()
    check(config.features.partial_page_repaint == true and partial.checked_func(), "Partial pages refresh still sets ZenOS's own setting")
    partial.callback()
    check(not partial.checked_func(), "…and unticks it")
    -- comics: KOReader's "Always flash on pages with images" instead of ZenOS's CBZ setting
    local cbz_src = read("modules/reader/patches/reader_flash_cbz.lua")
    check(cbz_src:find('G_reader_settings:nilOrTrue("refresh_on_pages_with_images")', 1, true) ~= nil
            and not cbz_src:find("reader_flash_cbz == true", 1, true),
        "a CBZ page turn flashes when \"Always flash on pages with images\" is ticked (on unless unticked), not by ZenOS's own setting")

    local about = about_rows
    print("    About: " .. texts(about))
    check(text(about[1]) == "GZreader 1.26.10", "About: GZreader's version first (" .. text(about[1]) .. ")")
    check(text(about[2]) == "Built on ZenOS 4.3.0 and KOReader v2026.07.1", "then what it's built on (" .. text(about[2]) .. ")")
    check(not texts(about):find("|ZenOS: ", 1, true), "no \"ZenOS: …\" line")
    local device = find(about, "Device")
    check(device and not texts(device.sub_item_table):find("|KOReader: ", 1, true), "Device: no KOReader line (it's on the second line)")
    check(find(about, "Report a Bug") == nil, "no ZenOS bug reporter")
    -- Wi-Fi: on the first page; GZreader's On / Off / Auto menu in place of ZenOS's switch, its network list after them
    local wifi = find(items, "Wi-Fi")
    local wifi_rows = texts(wifi and wifi.sub_item_table)
    check(select(2, texts(items):gsub("|Wi%-Fi", "")) == 1 and wifi._zen_settings_root == "wifi",
        "one Wi-Fi row, on the first page (no separate \"Wi-Fi only when needed\") " .. texts(items))
    check(wifi_rows == "|On|Off|Auto (only when needed)|Networks|HTTP proxy |Network info|" and wifi.mandatory_func() == "Auto",
        "Wi-Fi: On, Off, Auto, then Networks, HTTP proxy and Network info; the row shows the mode " .. wifi_rows)
    local proxy = wifi and wifi.sub_item_table[5]
    check(proxy and proxy.hold_input and type(proxy.callback) == "function" and proxy.keep_menu_open,
        "HTTP proxy is KOReader's own row: a tap turns it on or off, a hold asks for the address")
    local nets = wifi and wifi.sub_item_table[4]
    check(nets and type(nets.callback) == "function" and nets._zen_settings_submenu,
        "Networks opens ZenOS's network list (what its Wi-Fi row opened)")
    check(GzS.wifiItem(nil, { text = "Wi-Fi" }).text == "Wi-Fi", "no GZreader item (a Kindle without Wi-Fi): ZenOS's Wi-Fi row stays")
    check(texts(GzS.wifiItem({ text = "Wi-Fi", sub_item_table = { { text = "On" } } }, nil, {}).sub_item_table) == "|On|",
        "no ZenOS row to take the network list from, no NetworkMgr rows: the modes alone")
    check(texts(GzS.wifiItem({ text = "Wi-Fi", sub_item_table = { { text = "On" } } }, nil,
            { getInfoMenuTable = function() return { text = "Network info" } end,
              getProxyMenuTable = function() error("old KOReader") end }).sub_item_table) == "|On|Network info|",
        "a NetworkMgr row that fails is left out, the others stay")
    check(find(items, "Storage") == nil, "no Storage section at the top")
    local dev = texts(device and device.sub_item_table)
    check(not dev:find("|Storage|", 1, true) and not dev:find("|Language|", 1, true) and not dev:find("|Time and date|", 1, true),
        "About → Device: no Storage, Language or Time and date " .. dev)
    local storage = find(general, "Storage")
    check(storage and type(storage.sub_item_table_func) == "function" and storage.callback == nil,
        "General → Storage is a submenu (rows and arrows), not a screen of its own")
    if storage and storage.sub_item_table_func then
        local page = { item_table = nil }
        local rows = storage.sub_item_table_func(page)
        check(storage_shown and storage_shown.g == gz and storage_shown.page == page and texts(rows) == "|Free on this Kindle|Books|",
            "its rows come from gzreader_storage.settingsItems, for this Settings page")
    end
    check(read("modules/settings/sections/general_settings.lua"):find("GzSettings.storageItem(), icons.settings_storage", 1, true) ~= nil,
        "Storage has its icon")
    local td = find(general, "Time and date")
    check(td and texts(td.sub_item_table) == "|Time zone: UTC−5|12-hour clock|Set time|",
        "General → Time and date: Time zone first " .. texts(td and td.sub_item_table))
    check(find(items, "Downloads") == nil and find(items, "Interface") == nil and find(items, "Connections") == nil,
        "no Downloads, Interface or Connections section any more")
    local shared = require("ui/elements/common_settings_menu_table").time
    check(#shared.sub_item_table == 2, "KOReader's own Time and date menu left as it was")
    -- GZreader's diagnostics rows missing (its plugin not loaded): About's Report a bug is Report a problem
    no_diagnostics = true
    local okr, r2 = pcall(require("modules/settings/zen_settings").build, plugin)
    no_diagnostics = false
    local p2 = okr and find(r2.sub_item_table, "Privacy and diagnostics")
    local bug = p2 and find(p2.sub_item_table, "Report a problem")
    check(bug and type(bug.callback) == "function" and texts(p2.sub_item_table) == "|Report a problem|Advanced|",
        "without GZreader's diagnostics rows: About's Report a bug, as Report a problem " .. texts(p2 and p2.sub_item_table))
    if bug then
        local closed = false
        bug.callback({ closeMenu = function() closed = true end })
        check(sent == 1 and closed, "Report a problem → GZreader's Send to the developer (menu closed)")
    end
end
check(not read("modules/settings/sections/about_settings.lua"):find("require(\"modules/settings/zen_bugreporter\")", 1, true),
    "About doesn't load ZenOS's bug reporter")

-- the KOReader section
local KS = require("modules/settings/koreader_settings")
local src = {
    { id = "network_wifi", text = "Wi-Fi connection" },
    { id = "plugin_management", text = "Plugin management" },
    { id = "more_tools", text = "More tools", sub_item_table = {
        { id = "patch_management", text = "Patches" },
        { id = "advanced_settings", text = "Advanced settings" },
        { id = "developer_options", text = "Developer options" },
    } },
    { id = "start_with", text = "Start with" },
    { id = "filemanager_display_mode", text = "Display mode" },
    { id = "network_restore", text = "Restore Wi-Fi" },
    { id = "network_before_wifi_action", text = "Action when Wi-Fi is off" },
    { id = "network_after_wifi_action", text = "Action when done with Wi-Fi" },
    { id = "network_proxy", text = "HTTP proxy" },
    { id = "network_powersave", text = "Disable Wi-Fi connection when inactive" },
    { id = "gzreader", text = "Grimmory" },
    { id = "statistics", text = "Reading statistics" },
    { id = "filemanager_settings", text = "File browser" },
    { id = "help", text = "Help", sub_item_table = {
        { id = "quickstart_guide", text = "Quickstart guide" },
        { id = "report_bug", text = "Report a bug" },
        { id = "plugins_disable_external", text = "Disable external plugins and user-patches" },
        { id = "version", text = "Version" },
    } },
    { text = "no id" },
}
local copied = KS.copyItems(src, {}, true)
check(texts(copied[4] and copied[4].sub_item_table) == "|Quickstart guide|Version|",
    "Help: no KOReader bug report, no Disable external plugins " .. texts(copied[4] and copied[4].sub_item_table))
check(texts(copied) == "|Wi-Fi connection|More tools|HTTP proxy|Help|no id|",
    "KOReader section: clashing items left out " .. texts(copied))
check(require("common/gz_settings").KOREADER_HIDDEN.network_powersave == true,
    "KOReader section: no \"Disable Wi-Fi connection when inactive\" (it turned Wi-Fi off on On; Auto does its job)")
check(texts(copied[2].sub_item_table) == "|Advanced settings|", "and inside submenus " .. texts(copied[2].sub_item_table))
local all = KS.copyItems(src, {}, true, nil, function() return true end)
check(texts(all):find("|Plugin management|", 1, true) and texts(all[3].sub_item_table) == "|Patches|Advanced settings|Developer options|"
        and texts(all._zen_refresh()):find("|Plugin management|", 1, true),
    "unfiltered (About → Advanced → KOReader settings): nothing left out, inside submenus and after a refresh too " .. texts(all))
local n_keep = select(2, read("modules/menu/app_launcher/native_menu.lua"):gsub("keepKOReaderItem", ""))
check(n_keep == 2, "the KOReader section's top menus (File browser) are filtered too")
check(read("modules/menu/app_launcher/native_menu.lua"):find("keepKOReaderItem", 1, true) ~= nil,
    "the KOReader menu picker (bottom swipe → KOReader menu) leaves them out too")

-- the KOReader section without what GZreader has elsewhere (KOREADER_DUPLICATES)
;(function()
    local GzS = require("common/gz_settings")
    for _i, id in ipairs({ "language", "time", "screensaver", "autosuspend", "network_wifi", "network_proxy", "network_info", "history", "favorites",
            "collections", "document_end_action", "night_mode", "screen_rotation", "exit_menu", "version", "about",
            "quickstart_guide", "cloud_storage" }) do
        check(GzS.KOREADER_DUPLICATES[id] == true and not GzS.KOREADER_HIDDEN[id], "KOReader section: " .. id .. " left out there only")
    end
    local refreshed = 0
    local section = {
        { id = "night_mode", text = "Night mode" },
        { id = "network", text = "Network", sub_item_table = {
            { id = "network_wifi", text = "Wi-Fi connection" }, { id = "network_proxy", text = "HTTP proxy" },
            { id = "network_dismiss_scan", text = "Dismiss Wi-Fi scan popup after connection" },
            { id = "network_info", text = "Network info" } } },
        { id = "device", text = "Device", sub_item_table_func = function() return {
            { id = "time", text = "Time and date" }, { id = "keyboard_layout", text = "Keyboard" },
            { id = "autosuspend", text = "Autosuspend timeout" } } end },
        { id = "main", text = "Main menu", sub_item_table = {
            { id = "history", text = "History" }, { id = "bookmark_browser", text = "Bookmark browser" },
            { id = "help", text = "Help", sub_item_table = { { id = "quickstart_guide", text = "Quickstart guide" },
                { id = "search_menu", text = "Menu search" }, { id = "version", text = "Version" }, { id = "about", text = "About" } } },
            { id = "exit_menu", text = "Exit", sub_item_table = { { id = "restart_koreader", text = "Restart" } } } } },
        { text = "no id" },
    }
    section._zen_refresh = function() refreshed = refreshed + 1; return { { id = "language", text = "Language" }, { id = "units", text = "Units" } } end
    local out = GzS.dropKOReaderDuplicates(section)
    check(texts(out) == "|Network|Device|Main menu|no id|", "KOReader section: Night mode left out " .. texts(out))
    check(texts(out[1].sub_item_table) == "|Dismiss Wi-Fi scan popup after connection|",
        "…and Wi-Fi connection, HTTP proxy, Network info inside Network (General → Wi-Fi has them) " .. texts(out[1].sub_item_table))
    check(texts(out[2].sub_item_table_func()) == "|Keyboard|", "…and Time and date, Autosuspend inside a built-later submenu")
    check(texts(out[3].sub_item_table) == "|Bookmark browser|Help|", "…History and Exit (Restart, Sleep, Exit) from Main menu")
    check(texts(out[3].sub_item_table[2].sub_item_table) == "|Menu search|", "…Quickstart guide, Version, About from Help")
    check(texts(out._zen_refresh()) == "|Units|" and refreshed == 1, "…and again after the page refreshes")
    check(GzS.dropKOReaderDuplicates(nil) == nil, "nil: nil")
    local nm = read("modules/menu/app_launcher/native_menu.lua")
    check(nm:find('local copied = Settings.copyItems(children, menu, setting, nil, keep_all)\n                    if gz_all then return copied end\n                    return require("common/gz_settings").dropKOReaderDuplicates(copied)', 1, true) ~= nil
        and select(2, nm:gsub("dropKOReaderDuplicates", "")) == 1,
        "only the KOReader menu's top level drops them, and not when unfiltered (not settingsItems(scope, id): End of book's End of document action)")
    check(read("modules/settings/sections/end_book_settings.lua"):find('settingsItems("active", "document_end_action")', 1, true) ~= nil,
        "End of book still takes End of document action by its id")
end)()

-- navbar tabs
local GS = require("common/gz_settings")
local kept = GS.dropHiddenTabs({ { id = "books" }, { id = "manga" }, "news", { id = "calibre_search" }, "home", { id = "folder" } })
check(#kept == 3 and kept[1].id == "books" and kept[2] == "home" and kept[3].id == "folder", "Manga, News, Calibre Search tabs dropped")
local nav_settings = read("modules/settings/sections/library_settings/navbar_settings.lua")
local n_drop = select(2, nav_settings:gsub("dropHiddenTabs", ""))
check(n_drop == 2, "Settings → Navbar: not in Tabs nor Default tab")
check(read("modules/filebrowser/patches/navbar.lua"):find("gz_settings\").HIDDEN_TABS[tab_id]", 1, true) ~= nil,
    "the bar leaves them out even when saved as on")
do
    local nav = read("modules/filebrowser/patches/navbar.lua")
    local fn = nav:match("local function showCurrentDirMenu%(fc%)(.-)\n        end\n")
    check(fn and fn:find("_is_current_dir = true", 1, true) ~= nil,
        "keyboard Kindles: holding Press on the tab bar opens the menu with Filter (KOReader's File browser is hidden)")
end

-- every Settings row has an icon (its own, or gz_settings_icons')
local Icons = require("common/gz_settings_icons")
local map = require("common/inline_icon_map")
local missing = {}
for _i, r in ipairs(Icons.RULES) do if not map[r[2]] then missing[#missing + 1] = r[2] end end
for _k, v in pairs(Icons.KIND) do if not map[v] then missing[#missing + 1] = v end end
check(#missing == 0, "every icon the rules name exists " .. table.concat(missing, ","))
check(Icons.keyFor({ text = "RAM usage" }) == "settings_ram" and Icons.keyFor({ text = "Program", callback = print }) == "go",
    "words match at their start (RAM, not pRogRAM)")
check(Icons.keyFor({ text = "Wi-Fi only when needed" }) == "wifi_on" and Icons.keyFor({ text = "Keyword" }) == "keywords",
    "Wi-Fi, keywords")
check(Icons.keyFor({ text = "Zzz", sub_item_table = {} }) == "settings" and Icons.keyFor({ text = "Zzz", radio = true }) == "select"
    and Icons.keyFor({ text = "Zzz", checked_func = print }) == "check" and Icons.keyFor({ text = "Zzz" }) == "details",
    "otherwise by kind: submenu, choice, switch, information")
check(Icons.glyphFor({ text = "Font", icon_glyph = "x" }) == nil, "a row's own icon is kept")
if okb then
    local rows, without = 0, {}
    local function walk(list, depth, seen)
        if depth > 4 or type(list) ~= "table" or seen[list] then return end
        seen[list] = true
        for _i, it in ipairs(list) do
            if type(it) == "table" and getmetatable(it) == nil then
                rows = rows + 1
                if not (rawget(it, "icon_glyph") or rawget(it, "icon_file") or rawget(it, "icon_name") or Icons.glyphFor(it)) then
                    without[#without + 1] = text(it)
                end
                -- (built submenus only: some _func ones loop on the stubs; the
                -- emulator's settings_cleanup.lua checks the rest on a device)
                walk(rawget(it, "sub_item_table"), depth + 1, seen)
            end
        end
    end
    walk(root.sub_item_table, 0, {})
    check(rows > 50 and #without == 0, "all " .. rows .. " Settings rows built here have an icon " .. table.concat(without, ","))
end
check(read("common/ui/icon_menu_item.lua"):find("gz_settings_icons\").glyphFor(item)", 1, true) ~= nil,
    "Settings rows draw it")

-- Sleep: no Presets; Wallpaper is tiles; no Custom images
check(read("modules/settings/sections/global_settings.lua"):find("sub_item_table_func = _build_preset_items", 1, true) == nil,
    "General → Sleep: no Presets")
local ss = io.open(ZEN .. "/../../frontend/ui/elements/screensaver_menu.lua"):read("*a")
check(not ss:find('_("Custom images")', 1, true), "Wallpaper options: no Custom images")
check(ss:find('require, "gzreader_sleeppreview"', 1, true) and ss:find('_("Wallpaper options")', 1, true),
    "Wallpaper opens the tiles; the rest is in Wallpaper options")
check(not ss:find('"document_cover", nil, nil', 1, true), "no custom image choice")

if PLUGIN then
    local store = {}
    G_reader_settings = {
        readSetting = function(_s, k) return store[k] end,
        saveSetting = function(_s, k, v) store[k] = v end,
        nilOrTrue = function(_s, k) return store[k] == nil or store[k] == true end,
        makeTrue = function(_s, k) store[k] = true end,
        makeFalse = function(_s, k) store[k] = false end,
        delSetting = function(_s, k) store[k] = nil end,
    }
    stubs["libs/libkoreader-lfs"] = { attributes = function() return nil end, dir = function() return function() end end }
    stubs.device = { screen = { scaleBySize = function(_s, n) return n end, getWidth = function() return 600 end,
        getHeight = function() return 800 end }, hasKeyboard = function() return true end,
        isKindle = function() return true end, hasDPad = function() return true end }
    package.loaded.device = nil
    -- GZreader's plugin as the tiles see it; a calendar set up or not (gzreader_sleepcalendar.lua)
    local gzp = { has_calendar = false }
    stubs["apps/reader/readerui"] = { instance = nil }
    stubs["apps/filemanager/filemanager"] = { instance = { gzreader = gzp } }
    stubs.gzreader_sleepcalendar = { available = function(p) return p.has_calendar end,
        chosen = function() return nil end, page = function() return nil end }
    for _i, m in ipairs({ "apps/reader/readerui", "apps/filemanager/filemanager", "gzreader_sleepcalendar" }) do package.loaded[m] = nil end
    local okp, P = pcall(require, "gzreader_sleeppreview")
    check(okp and type(P) == "table", "the Wallpaper tiles load " .. tostring(not okp and P or ""))
    if okp then
        local ids = {}
        for _i, c in ipairs(P.choices()) do ids[#ids + 1] = c.id end
        check(table.concat(ids, ",") == "auto,cover,random_image,readingprogress,bookstatus,disable",
            "six tiles: GZreader's, cover, picture, progress, status, as it is " .. table.concat(ids, ","))
        check(P.current() == "auto", "GZreader's own is in use at first")
        P.choose("cover")
        check(P.current() == "cover" and store.screensaver_type == "cover" and store.gzreader_sleep_auto == false,
            "choosing Book cover saves it and turns GZreader's own off")
        P.choose("auto")
        check(P.current() == "auto" and store.gzreader_sleep_auto == true, "choosing GZreader's own again")
        -- an Immich album chosen (Settings → Accounts and services → Photos): two more tiles
        store.gzreader_immich_album = "Kindle"
        ids = {}
        for _i, c in ipairs(P.choices()) do ids[#ids + 1] = c.id end
        check(table.concat(ids, ",") == "auto,cover,random_image,immich_auto,immich,readingprogress,bookstatus,disable",
            "with an Immich album: cover while reading + Immich, and Immich always, after the folder's " .. table.concat(ids, ","))
        P.choose("immich_auto")
        check(P.current() == "immich_auto" and store.gzreader_sleep_auto == true and store.gzreader_sleep_source == "immich",
            "choosing the cover and Immich: GZreader's own, its pictures from Immich")
        P.choose("immich")
        check(P.current() == "immich" and store.gzreader_sleep_auto == false and store.screensaver_type == "random_image"
            and store.gzreader_sleep_source == "immich", "choosing Immich always: a picture, from Immich")
        P.choose("random_image")
        check(P.current() == "random_image" and store.gzreader_sleep_source == nil, "a picture from the folder again: not Immich's")
        P.choose("auto")
        check(P.current() == "auto" and store.gzreader_sleep_source == nil, "GZreader's own again, from the folder")
        store.gzreader_immich_album = nil
        -- a wallpaper pack of the device hub's chosen for the sleep screen (its Sleep and wallpaper page): two more tiles
        store.gzreader_sleep_source = "hub"
        ids = {}
        for _i, c in ipairs(P.choices()) do ids[#ids + 1] = c.id end
        check(table.concat(ids, ",") == "auto,cover,random_image,hub_auto,hub,readingprogress,bookstatus,disable",
            "with a pack of the hub's: cover while reading + the hub's, and the hub's always " .. table.concat(ids, ","))
        P.choose("hub")
        check(P.current() == "hub" and store.gzreader_sleep_auto == false and store.screensaver_type == "random_image" and store.gzreader_sleep_source == "hub",
            "choosing the hub's always: a picture, from the hub's pack")
        P.choose("hub_auto")
        check(P.current() == "hub_auto" and store.gzreader_sleep_auto == true and store.gzreader_sleep_source == "hub", "choosing the cover and the hub's")
        P.choose("auto")
        ids = {}
        for _i, c in ipairs(P.choices()) do ids[#ids + 1] = c.id end
        check(P.current() == "auto" and store.gzreader_sleep_source == nil and not table.concat(ids, ","):find("hub", 1, true),
            "GZreader's own again: from the folder, and no hub tiles without the hub's pictures")
        -- a calendar set up (Settings → Accounts and services → Calendar): two more tiles
        gzp.has_calendar = true
        ids = {}
        for _i, c in ipairs(P.choices()) do ids[#ids + 1] = c.id end
        check(table.concat(ids, ",") == "auto,cover,random_image,readingprogress,bookstatus,gz_calendar,gz_calendar_week,disable"
            and #P.choices() <= #P.KEYS, "with a calendar: Today's and This week's calendar, before As it is " .. table.concat(ids, ","))
        local pv = P.preview("gz_calendar", 120, 160)
        check(type(pv) == "table" and pv[1] and pv[1].widget ~= nil, "the calendar's tile has a picture (its calendar icon when it can't be drawn)")
        P.choose("gz_calendar")
        check(P.current() == "gz_calendar" and store.screensaver_type == "gz_calendar" and store.gzreader_sleep_auto == false,
            "choosing Today's calendar saves it as the sleep screen")
        P.choose("auto")
        gzp.has_calendar = false
        local L8 = P.layoutFor(600, 800, 8)
        check(L8.rows == 3 and L8.top + 3 * L8.th + 2 * L8.gap <= 800 - 30, "eight tiles fit a 600 × 800 screen")
        for _i, size in ipairs({ { 600, 800 }, { 824, 1200 }, { 1072, 1448 }, { 758, 1024 } }) do
            local L = P.layoutFor(size[1], size[2], 6)
            local bottom = L.top + L.rows * L.th + (L.rows - 1) * L.gap
            check(L.tw > 0 and L.ph > L.tw and bottom <= size[2] - 30 and L.cols * L.tw + (L.cols - 1) * L.gap <= size[1],
                ("tiles fit a %d × %d screen (%d × %d pictures)"):format(size[1], size[2], L.tw, L.ph))
        end
    end
end

print("Wi-Fi in the status bars: the auto mark")
do
    local WI = require("common/gz_wifi_icon")
    local net = { mode = function() return "auto" end }
    package.loaded["gzreader_net"] = net
    check(WI.mark() == "A", "Auto: \"A\" after the Wi-Fi icon")
    net.mode = function() return "on" end
    check(WI.mark() == nil, "On: the icon alone")
    net.mode = function() return "off" end
    check(WI.mark() == nil, "Off: the icon alone")
    net.mode, net.usb = function() return "auto" end, true
    check(WI.mark() == nil, "a Kindle without Wi-Fi: no mark")
    net.usb, net.mode = nil, function() error("broken") end
    check(WI.mark() == nil, "GZreader's mode can't be read: no mark, no error")
    package.loaded["gzreader_net"] = nil
    for _i, f in ipairs({ "modules/filebrowser/patches/status_bar.lua", "modules/reader/patches/reader_top_status_bar.lua" }) do
        local src = read(f)
        local body = src:match("local function getWifi%a+%(%)(.-)\n    end\n")
        local _n, marks = (body or ""):gsub("inline_icons%.wifi_o[nf]f?, gz_mark,", "")
        check(body and body:find('local gz_mark = require("common/gz_wifi_icon").mark()', 1, true) and marks == 3,
            f .. ": the Wi-Fi item carries the auto mark (searching, on, off)")
    end
end

-- Wallpaper options → Scale cover to fill screen (frontend/gzsleepfit.lua)
do
    local FRONT = ZEN .. "/../../frontend"
    package.path = FRONT .. "/?.lua;" .. package.path
    real.gzsleepfit = true
    package.loaded.gzsleepfit, package.loaded.device = nil, nil
    stubs.device = setmetatable({ isTouchDevice = function() return true end }, { __index = function() return function() end end })
    local Fit = require("gzsleepfit")
    local function covers(iw, ih, w, h, angle)
        local f = Fit.factor(iw, ih, w, h, angle)
        if angle and angle % 180 ~= 0 then iw, ih = ih, iw end
        local sw, sh = math.floor(iw * f), math.floor(ih * f)
        -- covers the screen, and overflows on one side only (no stretching)
        return sw >= w and sh >= h and (sw <= w + 1 or sh <= h + 1), f
    end
    local okc, f = covers(600, 900, 600, 800)
    check(okc and math.abs(f - 1) < 1e-3, "fill: a tall cover keeps its width, top and bottom cut off")
    okc, f = covers(1200, 600, 600, 800)
    check(okc and math.abs(f - 800 / 600) < 1e-3, "fill: a wide picture is scaled to the height, sides cut off")
    okc, f = covers(300, 400, 824, 1200)
    check(okc and f > 2.9, "fill: a small cover is scaled up")
    check((covers(1200, 600, 600, 800, 90)) and math.abs(Fit.factor(1200, 600, 600, 800, 90) - 1) < 1e-3
        and math.abs(Fit.factor(1200, 600, 600, 800, -90) - 1) < 1e-3, "fill: a turned picture uses its turned size")
    check(Fit.factor(nil, 600, 600, 800) == 0 and Fit.factor(0, 600, 600, 800) == 0,
        "fill: an unknown size falls back to best fit")
    local all = true
    for iw = 97, 1500, 37 do for ih = 113, 1600, 41 do
        for _i, s in ipairs({ { 600, 800 }, { 824, 1200 }, { 1072, 1448 }, { 758, 1024 }, { 1200, 824 } }) do
            if not covers(iw, ih, s[1], s[2]) then all = false end
        end
    end end
    check(all, "fill: never a bar left at the edge, at any cover size on any Kindle screen")

    local store = { screensaver_stretch_images = true }
    G_reader_settings = {
        readSetting = function(_s, k) return store[k] end,
        isTrue = function(_s, k) return store[k] == true end,
        nilOrTrue = function(_s, k) return store[k] == nil or store[k] == true end,
        makeFalse = function(_s, k) store[k] = false end,
        makeTrue = function(_s, k) store[k] = true end,
        flipNilOrFalse = function(_s, k) if store[k] then store[k] = nil else store[k] = true end end,
        saveSetting = function(_s, k, v) store[k] = v end,
    }
    local okm, menu = pcall(dofile, FRONT .. "/ui/elements/screensaver_menu.lua")
    check(okm and type(menu) == "table", "the Sleep menu loads " .. tostring(not okm and menu or ""))
    local opts = okm and find(menu, "Wallpaper options")
    local border = opts and find(opts.sub_item_table, "Border fill, rotation, and fit")
    local fill = border and find(border.sub_item_table, "Scale cover to fill screen")
    check(fill and true or false, "Border fill, rotation, and fit has Scale cover to fill screen "
        .. texts(border and border.sub_item_table))
    check(opts and not find(opts.sub_item_table, "Scale cover to fill screen"),
        "Scale cover to fill screen isn't also in Wallpaper options itself")
    if fill then
        local stretch, at = nil, {}
        for i, it in ipairs(border.sub_item_table) do
            if rawget(it, "text_func") and text(it):find("Stretch") then stretch, at.stretch = it, i end
            if it == fill then at.fill = i end
            if rawget(it, "text") == "Rotate cover for best fit" then at.rotate = i end
        end
        check(at.stretch and at.fill and at.rotate and at.stretch < at.fill and at.fill < at.rotate,
            "between Stretch cover to fit screen and Rotate cover for best fit")
        check(border.enabled_func() and not fill.checked_func() and stretch and stretch.enabled_func(),
            "off at first; offered with GZreader's sleep screen; Stretch still offered")
        fill.callback()
        check(store[Fit.SETTING] == true and fill.checked_func() and store.screensaver_stretch_images == false
            and not stretch.enabled_func(), "ticking it turns Stretch off and greys it out")
        fill.callback()
        check(store[Fit.SETTING] == nil and not fill.checked_func() and stretch.enabled_func(), "unticking it")
        store.gzreader_sleep_auto, store.screensaver_type = false, "bookstatus"
        check(not border.enabled_func(), "greyed out (with its submenu) when the sleep screen shows no picture")
    end
    local ss_src = io.open(FRONT .. "/ui/screensaver.lua"):read("*a")
    check(ss_src:find('isTrue("screensaver_rotate_auto_for_best_fit") or gz_fill then', 1, true)
        and ss_src:find('require("gzsleepfit").factor(widget_settings.image:getWidth()', 1, true)
        and ss_src:find("screen_w, screen_h, widget_settings.rotation_angle)", 1, true),
        "the sleep screen loads the picture to know its size and scales it to fill")
end

-- Wallpaper → "Book cover while reading, a picture elsewhere" whatever was
-- chosen before it (frontend/gzsleepmode.lua). A saved screensaver_type used
-- to override it: a picture while reading, or the cover at Home after
-- Book cover was chosen once and GZreader's own again.
do
    local FRONT = ZEN .. "/../../frontend"
    real.gzsleepmode = true
    package.loaded.gzsleepmode = nil
    local Mode = require("gzsleepmode")
    local store = {}
    G_reader_settings = {
        readSetting = function(_s, k) return store[k] end,
        saveSetting = function(_s, k, v) store[k] = v end,
        has = function(_s, k) return store[k] ~= nil end,
        nilOrTrue = function(_s, k) return store[k] == nil or store[k] == true end,
        makeTrue = function(_s, k) store[k] = true end,
        makeFalse = function(_s, k) store[k] = false end,
        delSetting = function(_s, k) store[k] = nil end,
    }
    local S = G_reader_settings
    store.screensaver_type = "disable" -- (screensaver.lua's first-start default)
    check(Mode.type(S, "", true) == "cover" and Mode.type(S, "", false) == "random_image",
        "GZreader's own at first: the cover while reading, a picture at Home")
    store.screensaver_type = "random_image"
    check(Mode.type(S, "", true) == "cover", "a saved picture choice doesn't show while reading")
    store.screensaver_type = "cover"
    check(Mode.type(S, "", false) == "random_image", "a saved Book cover choice doesn't show at Home")
    store.gzreader_sleep_auto = false
    check(Mode.type(S, "", false) == "cover" and Mode.type(S, "", true) == "cover", "Book cover chosen: the cover everywhere")
    store.screensaver_type = "random_image"
    check(Mode.type(S, "", true) == "random_image", "a picture chosen: a picture while reading too")
    store.gzreader_sleep_auto, store.poweroff_screensaver_type = nil, "message"
    check(Mode.type(S, "poweroff_", false) == "message" and Mode.type(S, "reboot_", false) == "random_image",
        "KOReader's own power-off type still comes first; reboot without one: GZreader's")
    store.poweroff_screensaver_type = nil
    if PLUGIN then
        local okp, P = pcall(require, "gzreader_sleeppreview")
        if okp then
            store.gzreader_sleep_auto, store.screensaver_type = nil, "random_image"
            P.choose("cover"); P.choose("auto")
            check(P.current() == "auto" and Mode.type(S, "", false) == "random_image" and Mode.type(S, "", true) == "cover",
                "tiles: Book cover, then GZreader's own again: a picture at Home, the cover while reading")
            P.choose("random_image"); P.choose("auto")
            check(Mode.type(S, "", true) == "cover" and Mode.type(S, "", false) == "random_image",
                "tiles: a picture, then GZreader's own again: the cover while reading")
        end
    end
    local src = io.open(FRONT .. "/ui/screensaver.lua"):read("*a")
    local setup = src:match("function Screensaver:setup%(.-\nend\n") or ""
    local at = setup:find('require("gzsleepmode").type(G_reader_settings, self.prefix, self.ui.document ~= nil)', 1, true)
    local prefix_at = setup:find('self.prefix = event and event .. "_" or ""', 1, true)
    check(at and prefix_at and prefix_at < at and not setup:find("self.screensaver_type = G_reader_settings:readSetting", 1, true),
        "the sleep screen asks gzsleepmode once the prefix is known, and nothing reads the saved type over it")
    -- where a picture comes from: Immich's first when chosen (gzreader_sleep_source)
    Mode.IMMICH_DIR = "/x/gzreader-immich"
    store.screensaver_dir, store.poweroff_screensaver_dir = "/mnt/us/pics", "/mnt/us/off"
    check(table.concat(Mode.pictureDirs(S, "", true), ",") == "/mnt/us/pics,/mnt/us/screensavers,/opt/amazon/screen_saver/600x800",
        "pictures: the folder set, then the drive's screensavers folder, then the Kindle's own")
    store.gzreader_sleep_source = "immich"
    check(table.concat(Mode.pictureDirs(S, "", false), ",") == "/x/gzreader-immich,/mnt/us/pics"
        and Mode.pictureDirs(S, "poweroff_", false)[2] == "/mnt/us/off",
        "pictures with Immich chosen: its pictures first, then the folder (the power-off one for power-off)")
    store.gzreader_sleep_source, store.screensaver_dir, store.poweroff_screensaver_dir = nil, nil, nil
    check(setup:find('require("gzsleepmode").pictureDirs(G_reader_settings, self.prefix, Device:isKindle())', 1, true)
        and not setup:find('"/opt/amazon/screen_saver/600x800"', 1, true),
        "the sleep screen takes its picture from gzsleepmode's folders, in order")
    local isrc = read("modules/settings/sections/interface_settings.lua")
    check(isrc:find('require("common/gz_immich_wallpaper").menuItem()', 1, true) and select(2, isrc:gsub("chosenByHand%(ensure_lib_bg%(%)%)", "")) == 2,
        "Interface → Wallpaper: Picture from Immich; an image chosen by hand (or cleared) isn't Immich's any more")
end

print(ok_count .. " passed, " .. fail .. " failed")
os.exit(fail == 0 and 0 or 1)
