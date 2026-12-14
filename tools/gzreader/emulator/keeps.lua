-- What makes GZreader GZreader, checked on the running app (any
-- GZ_EMU_MODEL), so an update of KOReader or ZenOS can't quietly undo it:
-- the setup guide, the tabs, the GZreader menu and its names, the Menu key
-- (never ZenOS's touch quick panel without touch), Settings with Connections,
-- a book (pages turn, Home closes it), the Reading menu, picture books
-- (GZ_EMU_PICTURES) filling the screen, the touch launcher's entries, the
-- Kindle Touch's Listen button, the Nook's colour screen and its "Nook"
-- wording, and menu text of a similar real size on every screen.
-- Writes <out>/keeps.txt: one "ok …" or "FAIL …" line per check.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end

local function UIM() return require("ui/uimanager") end
local TOUCH_MODEL = { kt = true, pw3 = true, nst = true, scribe = true }
-- Kindles without Wi-Fi (they sync through a computer): the setup guide and the quick panel say so
local NO_WIFI = { k2 = true, dx = true, dxg = true }
local function topName()
    local st = UIM()._window_stack
    local w = st[#st] and st[#st].widget
    return w and tostring(w.name or w.title or "?") or ""
end
--- All the text shown in the open windows (top `n` windows; all by default).
local function shownText(n)
    local st, out, seen = UIM()._window_stack, {}, {}
    local SKIP = { parent = true, show_parent = true, ui = true, document = true, dialog = true, plugin = true, view = true, menu = true }
    local function walk(w, d)
        if type(w) ~= "table" or seen[w] or d > 60 then return end
        seen[w] = true
        local t = rawget(w, "text")
        if type(t) == "string" and type(w.paintTo) == "function" then out[#out + 1] = t end
        local tt = rawget(w, "title")
        if type(tt) == "string" then out[#out + 1] = tt end
        for k, v in pairs(w) do if type(v) == "table" and not SKIP[k] then walk(v, d + 1) end end
    end
    for i = #st, math.max(1, #st - (n or #st) + 1), -1 do walk(st[i].widget, 0) end
    return table.concat(out, "\n")
end
local function has(text, n) return shownText(n):find(text, 1, true) ~= nil end
--- The quick panel's tiles (their labels), or "" when it isn't on top.
local function tiles()
    local st = UIM()._window_stack
    local w = st[#st] and st[#st].widget
    local out = {}
    for _i, p in ipairs(w and w.placed or {}) do out[#out + 1] = tostring(p.tile.label) end
    return table.concat(out, "\n")
end
local function hasTile(text) return tiles():find(text, 1, true) ~= nil end
local function openPanel(E)
    if TOUCH_MODEL[E.model] then
        local W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
        E.swipe(W / 2, 3, W / 2, H / 2) -- (a swipe down from the top)
    else
        E.key("Menu")
    end
end
local function closeTop() local st = UIM()._window_stack; if st[#st] then UIM():close(st[#st].widget) end end

local TOUCH = TOUCH_MODEL
local KINDLE_WORD -- "Kindle", or "Nook" on a Nook

-- 1. the setup guide, then Home and its tabs
add({ fn = function(E)
    KINDLE_WORD = (E.model == "nook" or E.model == "nst") and "Nook" or "Kindle"
    local first = NO_WIFI[E.model] and "Sync with a computer" or "Set up GZreader"
    check(has(first), "setup guide opens on \"" .. first .. "\"")
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function()
    local t = shownText()
    local tabs = {}
    for _i, name in ipairs({ "Home", "Downloads", "Catalog", "Notes", "Calendar" }) do
        if not t:find(name, 1, true) then tabs[#tabs + 1] = name end
    end
    check(#tabs == 0, "Home's tabs: Home, Downloads, Catalog, Notes, Calendar" .. (#tabs > 0 and (" (missing: " .. table.concat(tabs, ", ") .. ")") or ""))
    -- ZenOS's keyboard patch, past the ✍ key's wrapper round addKeys (it had failed: "VirtualKey class not found")
    if require("device"):isTouchDevice() then
        check(require("ui/widget/virtualkeyboard")._gz_multiline ~= nil, "touch: ZenOS's keyboard patch applied (GZreader's keys wrap addKeys)")
    end
end, after = 1 })
-- a new book laid out in the background (gzreader_layout.lua: while charging; here at once)
local layout = {}
add({ fn = function()
    local big = os.getenv("GZ_EMU_BIG")
    if not big then layout.skip = true; return end
    local DataStorage = require("datastorage")
    local path = DataStorage:getDataDir() .. "/layout-check.epub"
    os.execute("cp '" .. big .. "' '" .. path .. "'")
    local function count()
        local n = 0
        pcall(function() for f in require("libs/libkoreader-lfs").dir(DataStorage:getDataDir() .. "/cache/cr3cache") do if f:match("%.cr3$") then n = n + 1 end end end)
        return n
    end
    layout.count, layout.before = count, count()
    local plugin = require("apps/filemanager/filemanager").instance.gzreader
    layout.entry = { path = path }
    layout.started = require("gzreader_layout").start(plugin, "check", layout.entry, function(ok, line) layout.done = { ok = ok, line = line } end, true)
end, after = 1 })
add({ wait_for = function() return layout.skip or layout.done ~= nil end, timeout = 120 })
add({ fn = function()
    if layout.skip then return end
    check(layout.started and layout.done and layout.done.ok and layout.entry.laid_out and layout.count() > layout.before,
        "a new book laid out in the background: its layout cache written (" .. tostring(layout.done and layout.done.line) .. ", "
        .. tostring(layout.before) .. " → " .. tostring(layout.count()) .. " cache files)")
    local okh, hist = pcall(function() return require("readhistory").hist end)
    local in_hist = false
    for _i, h in ipairs(okh and hist or {}) do if h.file and h.file:find("layout-check.epub", 1, true) then in_hist = true end end
    check(not in_hist and not require("docsettings"):hasSidecarFile(layout.entry.path), "…without it showing as opened (no history, no book settings)")
end, after = 1 })
add({ fn = function()
    -- the Music tab: in Settings → Navbar → Tabs' list, off until turned on
    local cfg = require("apps/filemanager/filemanager").instance.zenos.config.navbar
    local listed = false
    for _i, id in ipairs(cfg.tab_order) do if id == "ct_music" then listed = true end end
    check(listed and cfg.show_tabs.ct_music ~= true and not shownText():find("Music", 1, true),
        "the Music tab: listed in Settings, off by default")
end, after = 1 })
add({ fn = function()
    -- the root filesystem guard (gzrootguard.lua) with the device's own LuaJIT and C library:
    -- a system file can't be written, removed or reached through a link; the program's own folder can
    local Guard = require("gzrootguard")
    Guard.uninstall()
    check(Guard.install({ force = true }) == true, "root guard: put in")
    local f = io.open("/etc/gz-keeps-guard", "w")
    if f then f:close() end
    local made = Guard.orig.io_open("/etc/gz-keeps-guard", "r")
    if made then made:close(); Guard.orig.os_remove("/etc/gz-keeps-guard") end
    check(f == nil and made == nil, "root guard: a file in /etc can't be made")
    os.execute("ln -sfn /etc ./gz-keeps-link")
    local g = io.open("./gz-keeps-link/gz-keeps-guard", "w")
    if g then g:close(); Guard.orig.os_remove("/etc/gz-keeps-guard") end
    Guard.orig.os_remove("./gz-keeps-link")
    check(g == nil, "root guard: nor through a link from GZreader's folder")
    check(os.execute("mntroot rw") ~= 0 and Guard.commandProblem("mkdir -p /usr/local/bin") ~= nil, "root guard: a remount and a system mkdir are refused")
    local h = io.open("./gz-keeps-guard.txt", "w")
    if h then h:write("x"); h:close(); os.remove("./gz-keeps-guard.txt") end
    check(h ~= nil and Guard.denied >= 3, "root guard: GZreader's own folder is written as ever")
    Guard.uninstall()
end, after = 1 })
add({ fn = function()
    -- JSON through KOReader's rapidjson (gzreader_json.lua), with LuaJSON's results
    local Json = require("gzreader_json")
    local okd, d = pcall(Json.decode, '{"a":null,"b":[1,null,3],"c":{"d":null,"e":"x"},"id":12,"f":0.42}')
    check(Json.fast and okd and d.a == nil and d.c.d == nil and d.c.e == "x" and d.b[1] == 1 and d.b[2] == nil
        and d.b[3] == 3 and d.id == 12 and d.f == 0.42, "JSON: rapidjson in use, null decoded as nil")
    check(Json.encode({ x = Json.list() }) == '{"x":[]}' and Json.encode({}) == "{}" and Json.encode({ id = 12 }) == '{"id":12}'
        and not pcall(Json.decode, "not json"), "JSON: [] for marked lists, {} otherwise, whole numbers, bad text raises")
    -- saving: the fingerprint that lets a small change skip rewriting gzreader.lua (main.lua)
    local plugin = require("apps/filemanager/filemanager").instance.gzreader
    local fp = plugin.fingerprint -- (Grimmory.fingerprint)
    local fp1 = fp(plugin.store)
    plugin.store.pending.progress["gz-keeps"] = { x = 1 }
    local fp2 = fp(plugin.store)
    plugin.store.pending.progress["gz-keeps"] = nil
    plugin.store.downloads["gz-keeps"] = { path = "/x.epub" }
    local fp3 = fp(plugin.store)
    plugin.store.downloads["gz-keeps"] = nil
    check(type(fp1) == "string" and fp1 == fp2 and fp3 ~= fp1, "saving: rapidjson fingerprints the big parts (a queued position: small save; a download: full)")
end, after = 1 })
add({ shot = "keeps-home" })

-- 2. the quick panel (the Menu key, or a swipe down from the top)
add({ fn = function(E) openPanel(E) end, after = 5 })
add({ fn = function(E)
    check(topName() == "gzreader quick panel" and hasTile(NO_WIFI[E.model] and "Sync" or "Connect") and hasTile("Restart") and hasTile("Settings"),
        (TOUCH[E.model] and "a swipe down at Home: the quick panel" or "Menu key at Home: the quick panel") .. " (top: " .. topName() .. ")")
    check(hasTile("Exit to " .. KINDLE_WORD), "names: \"Exit to " .. KINDLE_WORD .. "\"")
    check(not hasTile("Contents"), "…with Home's tiles, not a book's")
    local px = require("ui/font"):getFace("cfont", 15).size
    local mm = px / (({ dx = 150, dxg = 150, pw3 = 300, scribe = 300 })[E.model] or 167) * 25.4
    check(mm >= 2.2 and mm <= 3.8, string.format("tile text a readable size: %.1f mm", mm))
end, after = 1 })
add({ shot = "keeps-menu" })
add({ fn = function() closeTop() end, after = 3 })

-- 3. Settings: ZenOS's page arranged by GZreader (Wi-Fi at the top, Accounts and services)
add({ fn = function() require("gzreader_homemenu").settings() end, after = 6 })
add({ fn = function() check(has("Accounts and services", 1) and has("General", 1), "Settings page has General and Accounts and services (Books, Notes, …)") end, after = 1 })
add({ fn = function() closeTop() end, after = 3 })

-- 5. the Nook's colour screen
add({ fn = function(E)
    if E.model ~= "nook" then return end
    local NS = require("gzreader_nook")
    local labels = {}
    for _i, b in ipairs(NS.buttons or {}) do labels[b.label] = true end
    check(require("device").lcd ~= nil and labels.OK and labels.Menu and labels.Back, "Nook: colour screen with OK, Menu, Back")
end, after = 1 })

-- 6. a book: pages turn, the Reading menu, Home closes it
add({ fn = function()
    local dir = (require("device").home_dir or "/mnt/us") .. "/GZreader"
    os.execute("mkdir -p '" .. dir .. "' && cp '" .. os.getenv("GZ_EMU_BOOK") .. "' '" .. dir .. "/keeps.epub'")
    require("apps/reader/readerui"):showReader(dir .. "/keeps.epub")
end, after = 25 })
add({ fn = function(E)
    local ui = require("apps/reader/readerui").instance
    E.page1 = ui and ui.document and ui.document:getCurrentPage()
    check(E.page1 ~= nil, "a book opens")
end, after = 1 })
add({ fn = function(E)
    -- the page button; a tap on the right where there's none (Kindle Touch, Paperwhite)
    if not pcall(E.key, "RPgFwd") then
        local Screen = require("device").screen
        E.tap({ Screen:getWidth() * 0.9, Screen:getHeight() / 2 })
    end
end, after = 5 })
add({ fn = function(E)
    local ui = require("apps/reader/readerui").instance
    local p = ui and ui.document and ui.document:getCurrentPage()
    check(p and E.page1 and p > E.page1, "the page turns")
    openPanel(E)
end, after = 5 })
add({ fn = function(E)
    check(topName() == "gzreader quick panel" and hasTile("Reader tools") and hasTile("Bookmark") and not hasTile("Search book"),
        "in a book, the quick panel: the book's tiles (top: " .. topName() .. ")")
    check(not hasTile("Connect") and not hasTile("Continue"), "…and not Home's (Continue, Connect)")
    check(not hasTile("Font") and not hasTile("Layout") and not hasTile("Contents") and not hasTile("More"),
        "…Reader tools in place of Contents, Bookmarks, Go to page, Search book, Font, Layout and Fit pictures; no More")
    if E.model == "kt" then check(hasTile("Read aloud"), "Kindle Touch: Read aloud in the quick panel") end
    E.shot("keeps-panel-book")
    if topName() ~= "ReaderUI" then closeTop() end
end, after = 3 })
add({ shot = "keeps-book" })
add({ fn = function(E)
    -- the Home button, or the Home event where there's none (Paperwhite)
    if not pcall(E.key, "Home") then UIM():sendEvent(require("ui/event"):new("Home")) end
end, after = 10 })
add({ fn = function() check(require("apps/reader/readerui").instance == nil, "Home closes the book") end, after = 1 })

-- 7. a picture book fills the screen
add({ fn = function()
    local dir = (require("device").home_dir or "/mnt/us") .. "/GZreader"
    os.execute("cp '" .. os.getenv("GZ_EMU_PICTURES") .. "' '" .. dir .. "/pictures.epub'")
    require("apps/reader/readerui"):showReader(dir .. "/pictures.epub")
end, after = 30 })
add({ wait_for = function()
    local ui = require("apps/reader/readerui").instance
    return ui and require("gzreader_picturebook").isOn(ui)
end, timeout = 60, after = 4 })
add({ fn = function()
    local ui = require("apps/reader/readerui").instance
    check(ui and require("gzreader_picturebook").isOn(ui), "picture book: recognised, pictures fill the screen")
end, after = 1 })
add({ shot = "keeps-picture-book" })
add({ fn = function(E)
    -- the Home button, or the Home event where there's none (Paperwhite)
    if not pcall(E.key, "Home") then UIM():sendEvent(require("ui/event"):new("Home")) end
end, after = 10 })

add({ fn = function(E)
    local f = io.open(E.out .. "/keeps.txt", "w")
    f:write(table.concat(lines, "\n"), "\n")
    f:close()
end, after = 1 })
return s
