--[[--
Grimmory for KOReader.

* Pair with a Grimmory server by scanning a QR code shown on the Kindle (the
  phone does the typing), or by typing on the Kindle's own keyboard.
* Browse the library and download books (text-only lists, no thumbnails).
* Native progress sync through Grimmory's own reading-progress API (the one
  its web reader uses), plus reading sessions for Grimmory's statistics.
  No KOReader sync account, permission or file-hash matching involved.

@module koplugin.gzreader
]]

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local ConfirmBox = require("ui/widget/confirmbox")
local NetworkMgr = require("ui/network/manager")
local Net = require("gzreader_net")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template
-- (a Kobo: GZreader's messages say "Kobo", not "Kindle")
require("gzreader_kobo").install()

local Api = require("gzreader_api")
local Sync = require("gzreader_sync")
-- Loaded on first use (pairing, browsing, downloading, read aloud), not at start.
local LAZY = { Browser = "gzreader_browser", PairPage = "gzreader_pairpage", PairScreen = "gzreader_pairscreen",
    PairServer = "gzreader_pairserver", Download = "gzreader_download", TTS = "gzreader_tts", Touch = "gzreader_touch",
    Annotations = "gzreader_annotations" }
local Mod = setmetatable({}, { __index = function(t, k)
    local v = require(LAZY[k])
    rawset(t, k, v)
    return v
end })
local Log = require("gzreader_log")
-- (every request from here on says GZreader/<version>, also those made before anything else loads socketutil)
require("socketutil")
local Index = require("gzreader_index")
local JSON = require("gzreader_json")

local PAIR_TIMEOUT_S = 10 * 60
local MAX_QUEUED_SESSIONS = 200

-- Night mode makes legacy Kindles unusably slow (software inversion): keep it off.
pcall(function() require("gzreader_nightguard").install() end)
-- Kindles without REAGL: flash when most of the screen changes (less ghosting).
pcall(function() require("gzreader_eink").install() end)
-- (the quick panel from every full-screen page: gzreader_panelgate.lua)
pcall(function() require("gzreader_panelgate").install() end)
-- The DX uses KOReader's Kindle2 profile. Keep touch and pen code out of
-- startup and the first book on these low-memory keyboard models.
local keyboard_kindle = Device.model == "Kindle2" or Device.model == "KindleDXG" or Device.model == "Kindle3"
if not keyboard_kindle then
    pcall(function() require("gzreader_emojikeyboard").install() end)
    pcall(function() require("gzreader_peninput").install(require("device").input) end)
end
-- The display stopping to finish its updates: logged, and started again (gzreader_einkwatch.lua).
pcall(function() require("gzreader_einkwatch").install() end)

local Grimmory = WidgetContainer:extend{
    name = "gzreader",
    is_doc_only = false,
}

--- Kindles with 128 MB or less (Kindle 2, DX; MemTotal at most
--- LOW_MEM_KB): LuaJIT's garbage collector starts a cycle when the heap has
--- grown to GC_PAUSE % of what was live after the last one (Lua's default
--- 200: twice). There it's 120, so the Lua heap's peak stays lower, for a
--- little more collecting. total_kb: MemTotal (read from /proc/meminfo when
--- nil). Returns the pause set, or nil (other Kindles: unchanged).
Grimmory.GC_PAUSE_LOW = 120
Grimmory.LOW_MEM_KB = 160 * 1024 -- a Kindle 3 has 256 MB, a DX 128 MB
function Grimmory.tuneGC(total_kb)
    if total_kb == nil then
        local f = io.open("/proc/meminfo", "r")
        local s = f and f:read("*a") or ""
        if f then f:close() end
        total_kb = tonumber(s:match("MemTotal:%s*(%d+)"))
    end
    if not total_kb or total_kb > Grimmory.LOW_MEM_KB then return nil end
    collectgarbage("setpause", Grimmory.GC_PAUSE_LOW)
    return Grimmory.GC_PAUSE_LOW
end

function Grimmory:init()
    require("gzreader_lock").start()
    -- One settings object for the whole run, shared by every instance: KOReader
    -- creates a new plugin instance for each FileManager/ReaderUI, and a
    -- background download or queued sync data must not be written to a stale copy.
    if not Grimmory.shared_settings then
        -- a safety net under every timer: a round of them never holds the screen and the pen
        -- for long, and one of GZreader's that fails stops alone (gzreader_tasksafe.lua)
        pcall(function() require("gzreader_tasksafe").install() end)
        -- how long this start takes (a log line once Home is on screen: gzreader_opentiming.lua)
        pcall(function() require("gzreader_opentiming").bootBegin() end)
        Grimmory.shared_settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/gzreader.lua")
        Log.init(DataStorage:getDataDir())
        pcall(function() require("gzreader_remote").keepPreviousLog() end)
        Log.info("---- plugin loaded", "koreader", tostring(require("version"):getCurrentRevision()),
            "device", tostring(Device.model))
        pcall(function() require("gzreader_timezone").apply() end)
        -- Home and books keep the screen's rotation (once; gzreader_rotation.lua)
        pcall(function() require("gzreader_rotation").setup() end)
        -- (auto brightness, when it was on: the light follows the room from the start)
        pcall(function() require("gzreader_autolight").start() end)
        local pause = Grimmory.tuneGC()
        if pause then Log.info("memory: 128 MB Kindle, garbage collector pause", pause) end
    end
    pcall(Net.start)
    if not Grimmory.layout_scheduled then
        -- new books laid out in the background while charging (gzreader_layout.lua)
        Grimmory.layout_scheduled = true
        pcall(function() require("gzreader_layout").schedule(self) end)
    end
    self.settings = Grimmory.shared_settings
    -- a book opening (this instance is its reader's): the library copy let go
    -- before the book is laid out (gzreader_offlineapi.lua)
    if self.ui and self.ui.document and package.loaded["gzreader_offlineapi"] then
        local OA = package.loaded["gzreader_offlineapi"]
        if OA.held() then
            OA.forget()
            Log.info("library copy: let go while a book opens")
        end
    end
    require("gzreader_audioengine").root = self.path
    if Device.gz_menu_perpage and not Grimmory.dx_lists then
        -- (the DX: more to a list's page, the text as big as 14 to a page on a 6" Kindle)
        Grimmory.dx_lists = true
        local Menu = require("ui/widget/menu")
        Menu.items_per_page_default = Device.gz_menu_perpage
        local item_font = Menu.getItemFontSize
        Menu.getItemFontSize = function(perpage)
            return item_font(math.max(6, math.floor(perpage * 14 / Device.gz_menu_perpage + 0.5)))
        end
        local mandatory = Menu.getItemMandatoryFontSize
        Menu.getItemMandatoryFontSize = function(perpage)
            return mandatory(math.max(6, math.floor(perpage * 14 / Device.gz_menu_perpage + 0.5)))
        end
    end
    if Device.lcd and not Grimmory.nook_screen then
        -- Nook 1st Edition: GZreader's panels on the colour touchscreen
        Grimmory.nook_screen = true
        UIManager:nextTick(function() pcall(function() require("gzreader_nook").install() end) end)
    end
    if not Grimmory.audio_checked then
        Grimmory.audio_checked = true
        pcall(function() require("gzreader_audioengine").stopStrayAtStart() end)
        -- the Kindle's screensaver block an earlier run left on (closed or
        -- crashed mid-download): lifted, nothing of ours holds it yet
        pcall(function() require("gzreader_awake").reset() end)
        -- the volume rocker, and stopping the audio when GZreader closes
        pcall(function() require("gzreader_audioctl").install() end)
        -- a log line per book opened: where the time went
        pcall(function() require("gzreader_opentiming").install() end)
        -- background processes wait while a book opens (released in onReaderReady)
        pcall(function()
            local ReaderUI = require("apps/reader/readerui")
            local orig_show = ReaderUI.showReader
            ReaderUI.showReader = function(rui, ...)
                pcall(require("gzreader_async").pause, "a book opens")
                return orig_show(rui, ...)
            end
        end)
    end
    -- a book: highlights too light to see on a greyscale screen (yellow, from
    -- Grimmory's web reader) are drawn like the grey one (gzreader_hlcolor.lua)
    if self.ui and self.ui.view then pcall(function() require("gzreader_hlcolor").install() end) end
    -- a word looked up with no dictionary at all: GZreader's offers its own (gzreader_dictionary.lua, loaded
    -- only then: opening a book loads nothing more)
    if self.ui and self.ui.dictionary then
        local RD = package.loaded["apps/reader/modules/readerdictionary"]
        if type(RD) == "table" and RD.showDict and not RD.gz_offer_hooked then
            RD.gz_offer_hooked = true
            local orig = RD.showDict
            function RD:showDict(word, results, ...)
                if type(results) == "table" and type(results[1]) == "table" and results[1].no_dictionary and not self.is_wiki then
                    local ok, Dict = pcall(require, "gzreader_dictionary")
                    if ok then return Dict.offerFor(self, word, results, ...) end
                end
                return orig(self, word, results, ...)
            end
        end
    end
    self.store = self.settings:readSetting("state", {})
    if not Grimmory.recent_applied then
        Grimmory.recent_applied = true
        local ok_r, applied = pcall(Grimmory.applyRecent, self.store)
        -- (written to gzreader.lua at the first save, so a stale recent part can't come back)
        if ok_r and applied then Grimmory.full_due, Grimmory.recent_written = true, true end
    end
    if not Grimmory.secrets_loaded then
        -- (a Kindle: sign-ins kept off the USB drive, gzreader_secrets.lua; still in
        -- the settings, from before: moved at the first save, a few seconds in)
        Grimmory.secrets_loaded = true
        local ok_s, moving = pcall(function() return require("gzreader_secrets").load(self.store) end)
        if ok_s and moving then
            Grimmory.full_due, Grimmory.secrets_moving = true, true
            Log.info("secrets: sign-ins in the settings on the USB drive: moved off it at the next save")
            UIManager:scheduleIn(10, function() pcall(self.save, self) end)
        end
    end
    Grimmory.last_instance = self -- (every instance shares the store: the exit's last save)
    pcall(function() require("gzreader_sleepcalendar").install(Grimmory) end) -- (the calendar as the sleep screen)
    self.store.downloads = self.store.downloads or {}
    self.store.pending = self.store.pending or { progress = {}, sessions = {} }
    self.store.pending.ratings = self.store.pending.ratings or {}
    Log.enabled = self.store.logging_disabled ~= true
    self.api = Api:new(self.store, function() self:save() end)
    if not keyboard_kindle then
        pcall(function() require("gzreader_hwkeyboard").install() end) -- (the keyboard's ✍ key: a writing pad)
    end
    if self.store.backend == "bookorbit" then self:useBackend("bookorbit") end
    -- no Wi-Fi (Kindle 2, DX): Grimmory through a computer, the library
    -- from the copy the sync page left (gzreader_usbsync.lua)
    self:startUsbSync()
    -- a login a background process got but GZreader never saved (it was
    -- closed or restarted meanwhile): take it (gzreader_api.lua)
    if Api.recoverPending(self.store) then
        Log.info("Grimmory login: kept the one a background request got before GZreader closed")
        self:save()
    end
    -- the Access key / Cloudflare token on requests to your own servers
    pcall(function() require("gzreader_access").install(self) end)
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    -- remote debugging (off until a feed address is set)
    pcall(function() require("gzreader_remote").start(self) end)
    if not self.ui.document and not self.store.home_is_library then
        -- Grimmory build: the home folder is the GZreader folder (no setup question)
        pcall(self.useLibraryAsHome, self)
    elseif not self.ui.document then
        -- and it stays so (an older build's "Set home folder" may have changed it)
        pcall(function()
            local dir = self:libraryDir()
            if G_reader_settings:readSetting("home_dir") ~= dir then
                G_reader_settings:saveSetting("home_dir", dir)
                Log.info("home folder set back to", dir)
            end
        end)
    end
    if not self.ui.document then
        -- download status in ZenOS's title bar (after every plugin has loaded)
        UIManager:nextTick(function() pcall(function() require("gzreader_tasks").installStatusBar() end) end)
        -- (the Games, Paper and Podcasts tabs are there to add in the tab bar's settings, also on a tab bar set up
        -- before they existed: gzreader_tabs.lua)
        UIManager:nextTick(function() pcall(function() require("gzreader_tabs").offer() end) end)
        -- touch Kindles: GZreader's menu, the phone page and Send books in ZenOS's launcher
        UIManager:nextTick(function() pcall(self.addLauncherEntries, self) end)
        -- Pre-size downloaded books' covers in the background (fast Home/library)
        pcall(function()
            local Warm = require("gzreader_coverwarm")
            Warm.schedule(self, Warm.START_DELAY)
            require("common/cover_disk_cache").on_new_size = function() Warm.schedule(self, 30) end
        end)
        -- (once a run: KOReader starts the plugin again each time a book closes)
        if not Grimmory.manifest_checked then
            Grimmory.manifest_checked = true
            pcall(self.restoreFromManifest, self)
        end
        -- audiobooks: stored in a hidden folder; Downloads → Audiobooks lists them
        if Mod.Touch.player() then
            pcall(function() require("gzreader_abfolder").start(self) end)
            -- downloaded music: Downloads → Music (on the bookshelf, a CD player)
            pcall(function() require("gzreader_musicfolder").start(self) end)
        end
        -- narrated books ask how to open: read, with narration, or listen (gzreader_narratedopen.lua;
        -- only with sound, which can come later: Bluetooth)
        pcall(function() require("gzreader_narratedopen").install() end)
        -- Home's "Daily paper" widget (ZenOS registers Home's widgets when it
        -- starts, after GZreader: a tick later)
        UIManager:nextTick(function() pcall(self.installDailyPaper, self) end)
        -- Home's "Grimmory reading stats" (every device's reading, from Grimmory)
        local plugin_ref = self
        rawset(_G, "__GZ_GRIMMORY_STATS", function() return require("gzreader_grimstats").values(plugin_ref) end)
        -- (which server they're from, for the widget's choices; and the page a tap on it opens)
        rawset(_G, "__GZ_BOOK_SERVER", function() return plugin_ref:backend() end)
        rawset(_G, "__GZ_SERVER_STATS_PAGE", function() return require("gzreader_statspage").show(plugin_ref) end)
        -- ZenOS's Reading Wrapped counted from the book server: every device's year (gzreader_wrapsrv.lua)
        local wrapped_hooks
        rawset(_G, "__GZ_WRAPPED", function()
            wrapped_hooks = wrapped_hooks or require("gzreader_wrapsrv").hooks(plugin_ref)
            return wrapped_hooks
        end)
        -- Home's recently read with the server's books in progress (an option of the Recent strip)
        rawset(_G, "__GZ_SERVER_RECENT", require("gzreader_serverrecent").hook(plugin_ref))
        -- book spines in their cover's colour on colour screens (shelf.lua asks)
        pcall(function() require("gzreader_spinecolour").install() end)
        -- Downloads and the other book folders as bookshelves (the View)
        -- (after every plugin has patched the file browser)
        UIManager:nextTick(function() pcall(function()
            local SV = require("gzreader_shelfview")
            SV.plugin = plugin_ref -- (the authors Grimmory has, for spines whose files have none)
            rawset(_G, "__GZ_GRIMMORY_AUTHORS", SV.grimmoryAuthors) -- (Home's shelf too: shelf.lua)
            -- (magazine issues stand on their side, taller than the books: Home's shelf too)
            rawset(_G, "__GZ_IS_MAGAZINE", function(path) return require("gzreader_magazines").isDownloaded(plugin_ref, path) end)
            SV.install()
            -- square covers in the Bookshelf view (also when it was chosen earlier)
            local GV = require("common/gz_view")
            if GV.applyCorners() then
                local FM = require("apps/filemanager/filemanager").instance
                if FM and FM.file_chooser then FM.file_chooser:updateItems() end
                GV.redrawHome()
            end
        end) end)
        if self.store.hub then require("gzreader_gameinvites").start(self) end
        -- downloads from before 1.22.4 don't know their Grimmory authors yet
        UIManager:scheduleIn(15, function() pcall(self.backfillAuthors, self) end)
        -- books on bookshelves (Home and Downloads), once (1.19.0); the quick
        -- panel's View changes it
        if G_reader_settings:readSetting("gzreader_view") == nil then
            G_reader_settings:makeTrue("gzreader_downloads_list_v1")
            UIManager:nextTick(function()
                pcall(function() require("common/gz_view").set("bookshelf") end)
            end)
        end
        -- downloads / audiobook preparing cut short last time: ask what to do
        pcall(function() require("gzreader_recovery").schedule(self) end)
        -- a Kobo's own library keeps out of GZreader's folders (gzreader_places.lua)
        pcall(function() require("gzreader_places").keepKoboOut() end)
        -- a drawing never saved (GZreader stopped while it was open): ask what to do
        pcall(function() require("gzreader_drawdraft").schedule(self) end)
        -- GZreader's own parts still its own (ZenPM could replace ZenOS), ZenPM's tile: gzreader_addons.lua
        pcall(function() require("gzreader_addons").keepIcon() end) -- (question boxes keep GZreader's icon with ZenPM installed)
        UIManager:scheduleIn(6, function() pcall(function() require("gzreader_addons").check(self) end) end)
        -- (Wi-Fi on already at the start: the colour emoji now, on a colour screen without them)
        UIManager:scheduleIn(12, function() pcall(require("gzreader_assets").colourEmojiSoon) end)
        -- the device hub: a check-in at start when the last is old, and every 30 min while awake (gzreader_hub.lua)
        UIManager:scheduleIn(15, function() pcall(require("gzreader_hub").onWake, self) end)
        if self.api:isPaired() then
            UIManager:scheduleIn(8, function()
                if not NetworkMgr:isConnected() then return end
                pcall(require("gzreader_shelfsync").run, self)
                local idx = Index.load(self.store)
                if idx then self:libraryUpkeep(idx) end
                if Index.isStale(idx) then
                    Index.build(self, false, function(built)
                        if built then self:libraryUpkeep(built, true) end
                    end)
                end
            end)
        end
    end
    if not self.ui.document and self.ui.menu then
        -- Every Kindle (and the Nook): the Menu key, a tap at the top or a
        -- swipe down (anything that opens "the menu") opens GZreader's quick
        -- panel (gzreader_panel.lua: square tiles, letter keys or the 5-way
        -- or a tap) instead of ZenOS's / KOReader's menu.
        -- ZenOS's Home page, its lists and OPDS call onShowMenu() directly,
        -- so that is the one replaced (HomeMenu.fullMenu() sets _gz_full to
        -- reach the original).
        local fm_menu = self.ui.menu
        local orig_show = fm_menu.onShowMenu
        local orig_key = fm_menu.onKeyPressShowMenu
        local plugin = self
        fm_menu.onShowMenu = function(m, ...)
            if not m._gz_full then return require("gzreader_panel").show(plugin) end
            return orig_show and orig_show(m, ...)
        end
        fm_menu.onKeyPressShowMenu = function(m, a, k)
            if not m._gz_full then return require("gzreader_panel").show(plugin) end
            return orig_key and orig_key(m, a, k) or (orig_show and orig_show(m))
        end
        -- a long press on a book on Home: Manage it (Open and Delete, then
        -- ZenOS's own book menu), as the panel's Manage tile does
        rawset(_G, "__GZ_MANAGE_BOOK", function(path, context)
            require("gzreader_homemenu").manageBook(plugin, { path = path, context = context })
            return true
        end)
        -- …and in the Downloads tab (the file list is laid out after this)
        require("gzreader_homemenu").hookHold()
    end
    if not self.ui.document and type(self.ui.active_widgets) == "table" then
        -- Dispatcher actions (e.g. ZenOS's Grimmory tab) are sent to the top
        -- window only; ZenOS's Home page sits above the file manager. Being an
        -- active widget lets our events still reach us. File manager only, so
        -- reader events are never delivered twice.
        table.insert(self.ui.active_widgets, self)
    end
    if not Grimmory.boot_timed then
        Grimmory.boot_timed = true
        pcall(function() require("gzreader_opentiming").bootReady() end)
    end
end

--[[ Saving GZreader's state.
settings/gzreader.lua holds all of it (`state`). Most saves only change small
things (a queued position, what was sent), but writing that file dumps the
whole state, sorted and indented, the download list and audiobooks included:
about 0.15–0.3 s of a Kindle 3's CPU per save with 500 books, plus a 250 KB
synced write. So:
- a save whose big parts (BIG_KEYS) and sign-in (FULL_KEYS) are as last
  written writes only the rest to settings/gzreader_recent.lua (`state`,
  `seq`), a few KB;
- otherwise, and on sleep, on exit and at least every FULL_EVERY seconds, the
  whole of gzreader.lua is written, and gzreader_recent.lua is removed.
At start, gzreader_recent.lua is laid over gzreader.lua when its `seq` is newer.
"As last written" is a fingerprint of those parts in rapidjson (fast); where
rapidjson isn't there, every save writes gzreader.lua, as before. gzreader.lua
stays complete, so an older GZreader (after switching test builds off) reads
it as it always did: at most what changed since the last sleep is older there.
]]
Grimmory.BIG_KEYS = { "downloads", "audiobooks", "music_stubs", "shelves_cache", "shelf_cache", "usb_idmap" }
Grimmory.FULL_KEYS = { "server", "username", "refresh_token", "client_id", "device_id" }
Grimmory.FULL_EVERY = 3600
local BIG = {}
for _i, k in ipairs(Grimmory.BIG_KEYS) do BIG[k] = true end

function Grimmory.recentPath() return DataStorage:getSettingsDir() .. "/gzreader_recent.lua" end

--- A fingerprint of the parts that make a save a full one, or nil (no fast
--- JSON: every save is full).
function Grimmory.fingerprint(store)
    local Json = require("gzreader_json")
    if not Json.rapidjson then return nil end
    local part = {}
    for _i, k in ipairs(Grimmory.BIG_KEYS) do part[k] = store[k] end
    for _i, k in ipairs(Grimmory.FULL_KEYS) do part[k] = store[k] end
    local ok, s = pcall(Json.rapidjson.encode, part)
    return ok and type(s) == "string" and s or nil
end

--- At start: what gzreader_recent.lua has, if it was written after gzreader.lua.
function Grimmory.applyRecent(store)
    local ok, rs = pcall(LuaSettings.open, LuaSettings, Grimmory.recentPath())
    if not ok or not rs then return false end
    local seq, small = rs:readSetting("seq"), rs:readSetting("state")
    if type(seq) ~= "number" or type(small) ~= "table" or seq <= (tonumber(store.save_seq) or 0) then return false end
    for k in pairs(store) do
        if not BIG[k] and small[k] == nil then store[k] = nil end
    end
    for k, v in pairs(small) do
        if not BIG[k] then store[k] = v end
    end
    store.save_seq = seq
    Log.info("state: the recent part laid over gzreader.lua (save", seq, ")")
    return true
end

--- Sync through a computer (Kindles without Wi-Fi, or chosen in Settings):
--- note the mode for everyone (Net.usb), the library from the copy the sync
--- page left, take in the inbox. gzreader_usbsync.lua loads only when it's
--- on: the Kindles that sync over Wi-Fi don't load it at start.
function Grimmory:startUsbSync()
    Net.usb = Net.usbSyncChosen()
    if not Net.usb then return end
    local Usb = require("gzreader_usbsync")
    local okd, dir = pcall(Usb.dir, self)
    if okd and dir then self.api = require("gzreader_offlineapi"):new(self.store, function() self:save() end, dir) end
    pcall(Usb.start, self)
end

--- Home's "Daily paper" widget and the newspaper on Home's shelf (ZenOS
--- registers Home's widgets when it starts, after GZreader: called a tick
--- later). gzreader_dailyscreen.lua loads only when Home draws one of them:
--- the paper is off unless chosen. Returns whether Home took the widget.
function Grimmory:installDailyPaper()
    local plugin = self
    local function paperOn()
        local st = plugin.store and plugin.store.daily
        return type(st) == "table" and st.enabled == true -- (gzreader_daily.lua Daily.enabled)
    end
    rawset(_G, "__GZ_SHELF_PAPER", function(ctx, area_h, cover_w)
        if not paperOn() then return nil end
        return require("gzreader_dailyscreen").shelfItem(plugin, ctx, area_h, cover_w)
    end)
    -- (the game board beside it: gzreader_gameboardscreen.lua loads only when it's on)
    rawset(_G, "__GZ_SHELF_GAMES", function(ctx, area_h, cover_w)
        if not require("gzreader_gameboard").enabled(plugin) then return nil end
        return require("gzreader_gameboardscreen").shelfItem(plugin, ctx, area_h, cover_w)
    end)
    if not Grimmory.lazy_logged then
        Grimmory.lazy_logged = true
        Log.info("start: loaded only when used: daily paper", package.loaded["gzreader_dailyscreen"] and "loaded" or "not loaded",
            "| sync through a computer", package.loaded["gzreader_usbsync"] and "loaded" or "not loaded",
            "| audiobooks", package.loaded["gzreader_audiobook"] and "loaded" or "not loaded")
    end
    local register = rawget(_G, "__ZENOS_REGISTER_HOME_ITEM")
    if type(register) ~= "function" then return false end
    -- ("daily_paper": gzreader_daily.lua Daily.ROW_ID)
    return register("daily_paper", function(ctx) return require("gzreader_dailyscreen").homeWidget(plugin, ctx) end,
        { label = _("Daily paper"), size = "m" }) == true
end

function Grimmory:save()
    if Grimmory.save_soon then UIManager:unschedule(Grimmory.save_soon); Grimmory.save_soon = nil end
    local usb = Net.usb and require("gzreader_usbsync") or nil
    if usb then pcall(usb.number, self) end -- (queued positions numbered before they're saved)
    local store = self.store
    store.save_seq = (tonumber(store.save_seq) or 0) + 1
    local fp = Grimmory.fingerprint(store)
    local now = os.time()
    -- (sign-ins out of what's written to the drive and back after: gzreader_secrets.lua)
    local Secrets = require("gzreader_secrets")
    local held = Secrets.strip(store)
    local ok_w, err_w = pcall(function()
        if Grimmory.full_due or not fp or fp ~= Grimmory.full_fp or now - (Grimmory.full_at or 0) >= Grimmory.FULL_EVERY then
            self.settings:saveSetting("state", store)
            self.settings:flush()
            Grimmory.full_fp, Grimmory.full_at, Grimmory.full_due = fp, now, false
            if Grimmory.recent_written then
                Grimmory.recent_written = false
                os.remove(Grimmory.recentPath())
                os.remove(Grimmory.recentPath() .. ".old")
            end
            Grimmory.saves_full = (Grimmory.saves_full or 0) + 1
        else
            local small = {}
            for k, v in pairs(store) do
                if not BIG[k] then small[k] = v end
            end
            Grimmory.recent = Grimmory.recent or LuaSettings:open(Grimmory.recentPath())
            Grimmory.recent:saveSetting("seq", store.save_seq)
            Grimmory.recent:saveSetting("state", small)
            Grimmory.recent:flush()
            Grimmory.recent_written = true
            Grimmory.saves_small = (Grimmory.saves_small or 0) + 1
        end
    end)
    Secrets.restore(store, held)
    if not ok_w then error(err_w, 0) end
    if held and Grimmory.secrets_moving and not Grimmory.recent_written then
        Grimmory.secrets_moving = false
        Secrets.cleanBackups(DataStorage:getSettingsDir() .. "/gzreader.lua", Grimmory.recentPath())
        Log.info("secrets: sign-ins moved off the USB drive")
    end
    -- syncing through a computer: what it should send and bring, next to the books
    if usb then usb.writeOutbox(self) end
end

--- Sleep and exit: the whole file, so that gzreader.lua alone is up to date.
function Grimmory:saveFull()
    Grimmory.full_due = true
    self:save()
end

--- Save within a few seconds (once, however many changes come meanwhile):
--- for what changes while you read (the position queued every 10 pages,
--- what was sent). Writing the whole settings file each time stalled page
--- turns on a Kindle 3 as it grew. Written at once on sleep, when a book or
--- GZreader closes (FlushSettings), and by any plain save().
Grimmory.SAVE_SOON_SECONDS = 15
function Grimmory:saveSoon()
    if Grimmory.save_soon then return end
    Grimmory.save_soon = function()
        Grimmory.save_soon = nil
        self:save()
    end
    UIManager:scheduleIn(Grimmory.SAVE_SOON_SECONDS, Grimmory.save_soon)
end

function Grimmory:onFlushSettings()
    if Grimmory.save_soon then self:save() end
    Log.flush()
end

-- leaving GZreader (exit, restart, update): a save still waiting is written first
do
    local orig_quit = UIManager.quit
    UIManager.quit = function(um, ...)
        local pending = Grimmory.save_soon
        local usb = Net.usb and package.loaded["gzreader_usbsync"]
        if usb and usb.plugin then
            -- syncing through a computer: the open book's exact place, and the outbox, now
            pcall(usb.finishCfis, usb.plugin)
            pcall(usb.plugin.save, usb.plugin)
        elseif pending then pcall(pending) end
        -- the log: what's waiting now, and every line after this at once
        Log.flush()
        Log.buffered = false
        return orig_quit(um, ...)
    end
end

function Grimmory:syncEnabled()
    return self.store.sync_disabled ~= true and self.api:isPaired() and self:serverCan("progress")
end

-- exit: the next save is a whole one, and there is one if only the recent part
-- was written (wraps the "leaving GZreader" save above, which then saves whole)
do
    local orig_quit = UIManager.quit
    UIManager.quit = function(um, ...)
        if Grimmory.recent_written or Grimmory.save_soon then
            Grimmory.full_due = true
            if not Grimmory.save_soon and Grimmory.last_instance then pcall(Grimmory.last_instance.save, Grimmory.last_instance) end
        end
        return orig_quit(um, ...)
    end
end

function Grimmory:onDispatcherRegisterActions()
    -- NB: in KOReader's Dispatcher, `reader = true` means "reader only" (the
    -- action is disabled in the file manager). These work everywhere: general.
    Dispatcher:registerAction("grimmory_library", {
        category = "none", event = "ShowGrimmoryLibrary", title = _("Catalog (Grimmory and Plex)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_notes", {
        category = "none", event = "ShowGzNotes", title = _("Notes (Memos)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_calendar", {
        category = "none", event = "ShowGzCalendar", title = _("Calendar (CalDAV)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_music", {
        category = "none", event = "ShowGzMusic", title = _("Music (Plex)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_audiobooks", {
        category = "none", event = "ShowGzAudiobooks", title = _("Audiobooks (the Catalog's page)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_house", {
        category = "none", event = "ShowGzHouse", title = _("House (Home Assistant)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_recipes", {
        category = "none", event = "ShowGzRecipes", title = _("Recipes (Mealie)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_podcasts", {
        category = "none", event = "ShowGzPodcasts", title = _("Podcasts (PinePods)"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_games", {
        category = "none", event = "ShowGzGameBoard", title = _("Game board"),
        general = true,
    })
    Dispatcher:registerAction("gzreader_paper", {
        category = "none", event = "ShowGzPaperTab", title = _("Daily paper"),
        general = true,
    })
    Dispatcher:registerAction("grimmory_pair", {
        category = "none", event = "GrimmoryPair", title = _("Grimmory: connect with QR code"),
        general = true,
    })
    Dispatcher:registerAction("grimmory_sync_now", {
        category = "none", event = "GrimmorySyncNow", title = _("Grimmory: sync progress now"),
        reader = true,
    })
end

---------------------------------------------------------------- menu

function Grimmory:addToMainMenu(menu_items)
    menu_items.gzreader = {
        text = _("Grimmory"),
        sub_item_table_func = function() return self:menuItems() end,
    }
end

local function closeTouchMenu(touchmenu)
    if touchmenu and touchmenu.closeMenu then touchmenu:closeMenu() end
end

--- Settings → Accounts and services → Books → Rebuild library: the library index
--- from Grimmory again (as Refresh list from Grimmory does) and the saved
--- lists forgotten, so books removed there go here too.
function Grimmory:rebuildLibrary()
    Net.run(function()
        Log.info("library: rebuild asked for")
        pcall(function() require("gzreader_listcache").clear() end)
        Index.build(self, true, function(data, err)
            if data then
                UIManager:show(InfoMessage:new{ text = T(_("Library rebuilt: %1 books."), tostring(data.total or "?")), timeout = 4 })
            else
                self:showError(err)
            end
        end)
    end, { reason = "rebuilding the library", usb = true })
end

--- Settings → General → Add-ons (ZenPM): gzreader_addons.lua.
function Grimmory:addonItems() return require("gzreader_addons").items(self) end

--- Settings → General → Printing (gzreader_print.lua).
function Grimmory:printItems() return require("gzreader_print").settingsItems(self) end

function Grimmory:menuItems()
    -- (who is signed in, and the ways to connect: the account row's own page, accountItems)
    -- (the help texts name the server signed in to: Grimmory or BookOrbit)
    local fix = require("gzreader_servername").fix
    local items = {
        -- (the account: who's signed in, and on its own page the ways to connect
        -- again, the key, signing out; as Notes' Memos row)
        {
            text_func = function()
                if self.api:isPaired() then
                    if self:backend() == "bookorbit" then return T(_("Connected to BookOrbit as %1"), self.store.username or "?") end
                    return T(_("Connected to Grimmory as %1"), self.store.username or "?")
                end
                return _("Not connected")
            end,
            sub_item_table_func = function() return self:accountItems() end,
            separator = true,
        },
    }
    if self.sync then
        table.insert(items, {
            text = _("Sync progress now"),
            enabled_func = function() return self.api:isPaired() end,
            callback = function(touchmenu)
                if touchmenu and touchmenu.closeMenu then touchmenu:closeMenu() end
                self:onGrimmorySyncNow()
            end,
        })
    end
    local more = {
        {
            text = _("Sync reading progress"),
            help_text = fix(_("Send your position to Grimmory as you read, and pick up where you left off on other devices or in Grimmory's web reader.")),
            checked_func = function() return self.store.sync_disabled ~= true end,
            callback = function()
                self.store.sync_disabled = (self.store.sync_disabled ~= true) or nil
                self:save()
            end,
            separator = true,
        },
        require("gzreader_shelfsync").menuItems(self),
        {
            text = _("Sync bookmarks"),
            help_text = fix(_("Keep page bookmarks the same here and in Grimmory (its web reader and other devices).")),
            checked_func = function() return self.store.bookmark_sync_disabled ~= true end,
            callback = function()
                self.store.bookmark_sync_disabled = (self.store.bookmark_sync_disabled ~= true) or nil
                self:save()
            end,
        },
        {
            text = _("Sync highlights and notes"),
            help_text = fix(_("Keep highlights and notes in EPUBs the same here and in Grimmory (its web reader and other devices). A highlight changed in both places since the last sync is left as it is in each.")),
            checked_func = function() return self.store.annotation_sync_disabled ~= true end,
            callback = function()
                self.store.annotation_sync_disabled = (self.store.annotation_sync_disabled ~= true) or nil
                self:save()
                if self.annotations and not self.store.annotation_sync_disabled then self.annotations:run() end
            end,
        },
        -- (Request a book: the Catalog's Requests page; Reading stats: Home's widget)
        {
            -- (a library as the Catalog's Magazines page, left out of Books: gzreader_magazines.lua)
            text_func = function()
                local Mag = require("gzreader_magazines")
                local m = Mag.get(self)
                if Mag.automatic(self.store) and self.api.hasApiKey and self.api:hasApiKey() then
                    return T(_("Magazines: %1"), m and m.name or _("Automatic"))
                end
                return T(_("Magazines: %1"), m and m.name or _("off"))
            end,
            help_text = fix(_("Choose a library or let BookOrbit find it during a library refresh with an API key. The Catalog then has a Magazines page with only that library's books, drawn as a magazine stand, and the Books page leaves them out.")),
            enabled_func = function() return self.api:isPaired() end,
            keep_menu_open = true,
            callback = function(touchmenu)
                require("gzreader_magazines").choose(self, function()
                    if touchmenu and touchmenu.updateItems then pcall(touchmenu.updateItems, touchmenu) end
                end)
            end,
        },
        {
            text = _("Rebuild library"),
            -- (how much of the library the Kindle has: gzreader_libcopy.lua)
            mandatory_func = function()
                local ok, kept = pcall(function() return require("gzreader_libcopy").summary(self) end)
                return ok and kept or nil
            end,
            help_text = require("gzreader_servername").fix(_("Loads the list of your books from Grimmory again (what Authors, Series and searching use, and the copy of your library on this Kindle that the Library browses with Wi-Fi off) and forgets the saved lists, so books removed from Grimmory disappear here and new ones show. The same as Refresh list from Grimmory in Authors or Series; it's also done by itself every 6 hours while Wi-Fi is on.")),
            enabled_func = function() return self.api:isPaired() end,
            keep_menu_open = true,
            callback = function() self:rebuildLibrary() end,
            separator = true,
        },
    }
    for i = 1, table.maxn(more) do if more[i] then table.insert(items, more[i]) end end
    -- (the hub looks after the sign-in: said at the top; the account's own page greys what would change it)
    return require("gzreader_hub").markManaged(self, "books", items)
end

--- Settings → Accounts and services → Books → the account row: connecting
--- again (QR code, typing, single sign-on), BookOrbit's API key, Disconnect
--- and About.
function Grimmory:accountItems()
    local paired = self.api:isPaired()
    local fix = require("gzreader_servername").fix
    local orbit = (paired and self:backend() == "bookorbit")
        or (not paired and type(self.store.book_source) == "string" and self.store.book_source == "bookorbit")
    local more = {
        {
            text = paired and _("Reconnect from your browser (QR code)") or _("Connect from your browser (QR code)"),
            help_text = fix(_("Shows a QR code and this Kindle's address: the page they open in a browser (phone or computer) connects Grimmory, Notes and calendars, and sends books to this Kindle.")),
            callback = function(touchmenu) self:onGrimmoryPair(touchmenu) end,
        },
        -- (each server's own row, named, the one in use first)
        not orbit and {
            text = _("Connect to Grimmory by typing"),
            callback = function() self:keyboardLogin(nil, "grimmory") end,
        } or nil,
        orbit and {
            text_func = function()
                return self.api.hasApiKey and self.api:hasApiKey() and _("BookOrbit API key: set") or _("BookOrbit API key")
            end,
            enabled_func = function() return self:backend() == "bookorbit" and self.api:isPaired() end,
            help_text = _("BookOrbit's audiobooks (listing, downloading, and where you stopped listening), changing collections and requesting books need an API key as well as the sign-in. Make one in BookOrbit: Settings → You → API keys. Access: Read and write. Extra permissions: “KOReader sync” (to sign in with the key) and “Request books” (to request books); nothing else, and not Administrator access. Leave the box empty to remove the key."),
            keep_menu_open = true,
            callback = function(touchmenu) self:askBookOrbitApiKey(touchmenu) end,
        } or nil,
        orbit and {
            text = _("Upload books to BookOrbit…"),
            enabled_func = function() return require("gzreader_bo_upload").can(self) end,
            help_text = _("The books on this Kindle that BookOrbit doesn't have (copied over USB, sent from a browser, or from another server) can be uploaded to BookOrbit's Library Dock, where they wait to be filed into a library. Needs the BookOrbit API key with Read and write access, and the “Library Dock” permission on your BookOrbit account. A book's Manage menu has Upload to BookOrbit… too."),
            sub_item_table_func = function() return require("gzreader_bo_upload").menuItems(self) end,
        } or nil,
        {
            text = _("Connect to BookOrbit by typing"),
            help_text_func = function()
                return T(_("BookOrbit instead of Grimmory as this Kindle's book server. It asks for BookOrbit's address and the %1 sync user name and password (BookOrbit: Settings → Devices → %1)."), "KOReader")
                    .. " " .. require("gzreader_bookorbit").note()
            end,
            callback = function() self:keyboardLogin(nil, "bookorbit") end,
            separator = not orbit,
        },
        orbit and {
            text = _("Connect to Grimmory by typing"),
            help_text = _("Grimmory instead of BookOrbit as this Kindle's book server."),
            callback = function() self:keyboardLogin(nil, "grimmory") end,
            separator = true,
        } or nil,
        -- (Grimmory's: BookOrbit's KOReader sign-in has no single sign-on)
        not orbit and {
            text = _("Single sign-on (SSO)"),
            sub_item_table_func = function() return self:ssoMenu() end,
            separator = true,
        } or nil,
        -- (what's on the Kindle: Settings → General → Storage, not here as well)
        {
            text = _("Disconnect"),
            enabled_func = function() return self.api:isPaired() end,
            callback = function() self:confirmDisconnect() end,
        },
        -- (was on the Catalog's server card too)
        {
            text_func = function() return (require("gzreader_browser").aboutServer(self)) end,
            keep_menu_open = true,
            callback = function()
                local body = select(2, require("gzreader_browser").aboutServer(self))
                UIManager:show(InfoMessage:new{ text = body })
            end,
        },
    }
    local items = {}
    for i = 1, table.maxn(more) do if more[i] then items[#items + 1] = more[i] end end
    return require("gzreader_hub").markManaged(self, "books", items)
end

-- A list without the items left out (nil): t has n places.
local function packed(n, t)
    local out = {}
    for i = 1, n do if t[i] ~= nil then out[#out + 1] = t[i] end end
    return out
end

--- GZreader's settings that live in ZenOS's other Settings sections
--- (zenos modules/settings/zen_settings.lua puts them there):
---   "general"     { wifi = item (Wi-Fi: On, Off, Auto), diagnostics = { items } }
---   "reader"      { items } (audio: Settings → Audio)
---   "interface"   { items } (the Nooks' screens: Settings → Display and light)
---   "performance" { items } (Settings → Privacy and diagnostics → Advanced → Performance)
function Grimmory:sectionItems(section)
    local okI, IconItem = pcall(require, "common/ui/icon_menu_item")
    local okc, icons = pcall(require, "common/inline_icon_map")
    local function icon(name, item)
        if okI and okc and icons[name] then return IconItem.decorate(item, icons[name]) end
        return item
    end
    if section == "general" then
        return {
            wifi = not Net.usb and icon("wifi_on", Net.menuItem()) or nil, -- (no Wi-Fi: nothing to turn on)
            lock = require("gzreader_lock").item(),
            diagnostics = packed(5, {
                icon("settings_bug", {
                    text = _("Diagnostic logging"),
                    help_text = _("Keep a log of Grimmory activity in koreader/gzreader.log (passwords and tokens are never written)."),
                    checked_func = function() return self.store.logging_disabled ~= true end,
                    callback = function()
                        self.store.logging_disabled = (self.store.logging_disabled ~= true) or nil
                        Log.enabled = self.store.logging_disabled ~= true
                        self:save()
                    end,
                }),
                (function() -- (nil on a Kindle without Wi-Fi)
                    local item = require("gzreader_remote").menuItem()
                    return item and icon("settings_bug", item)
                end)(),
                -- (About's Report a bug did the same: one row, here)
                icon("send", {
                    text = Net.usb and _("Report a problem (sent at the next sync)") or _("Report a problem"),
                    help_text = _("Asks what happened, then sends it with the diagnostic log to GZreader's developer. The log can name books and files; passwords and tokens are never in it."),
                    callback = function(touchmenu)
                        closeTouchMenu(touchmenu)
                        self:sendLogToDeveloper()
                    end,
                }) or nil,
                not Net.usb and icon("send", {
                    text = _("Send diagnostic log to a browser (QR code)"),
                    callback = function(touchmenu)
                        closeTouchMenu(touchmenu)
                        self:shareLog()
                    end,
                }) or nil,
                icon("save", {
                    text = _("Save diagnostic log (USB)"),
                    callback = function() self:exportLog() end,
                }),
            }),
        }
    elseif section == "reader" then
        -- (no speaker: no audiobooks; read aloud only with Amazon's Bluetooth voice)
        if not Mod.Touch.player() and not Mod.Touch.tts() then return {} end
        local items = {}
        -- (read aloud: Shift + Sym, the Kindles with a keyboard)
        if Mod.Touch.tts() then
            items[#items + 1] = icon("vocabulary", {
                text = _("Read aloud"),
                help_text = Mod.Touch.text(_("Volume, speed and the Kindle voice for reading aloud (Shift + Sym while reading)."),
                    _("Volume, speed and the Kindle voice for reading aloud (in a book: Read aloud in the quick panel).")),
                keep_menu_open = true,
                callback = function() self:showTtsSettings() end,
            })
        end
        if not Mod.Touch.player() then return items end
        items[#items + 1] = icon("check", {
            text = _("Test audiobook playback"),
            help_text = Mod.Touch.audio() and _("Plays two short tunes (MP3, and AAC as in M4B audiobooks) with each way this Kindle can play audio and asks which you heard.")
                or _("Plays two short tunes (MP3, and AAC as in M4B audiobooks) through your Bluetooth headphones or speaker and asks whether you heard them."),
            keep_menu_open = true, -- the test's messages show over Settings
            callback = function() require("gzreader_audioengine").test() end,
        })
        -- (narrated books: their own narration or the Kindle's voice, and how they open)
        items[#items + 1] = icon("vocabulary", require("gzreader_narration").settingsItem())
        if not Mod.Touch.audio() then return items end -- (Bluetooth Kindles: no headphone jack)
        items[#items + 1] = icon("check", {
            text = _("Pause when headphones are unplugged"),
            help_text = _("Music, audiobooks and read aloud pause instead of carrying on out of the speaker. Needs to know where this Kindle says the headphones are plugged in: Find the headphone jack."),
            checked_func = function() return G_reader_settings:readSetting("gzreader_jack_pause") ~= false end,
            callback = function()
                G_reader_settings:saveSetting("gzreader_jack_pause", G_reader_settings:readSetting("gzreader_jack_pause") == false)
            end,
        })
        items[#items + 1] = icon("check", {
            text = _("Find the headphone jack"),
            help_text = _("Asks you to plug in and unplug headphones, and keeps where this Kindle shows it."),
            keep_menu_open = true,
            callback = function() require("gzreader_jack").test() end,
        })
        return items
    elseif section == "interface" then
        local items = {}
        if Device.model == "NookTouch" then
            -- (Nook Simple Touch: in case its touch is the wrong way round)
            local function flip(key, label)
                return {
                    text = label,
                    help_text = _("For a Nook whose touch lands on the wrong side. Takes effect after Restart GZreader."),
                    checked_func = function() return G_reader_settings:isTrue(key) end,
                    callback = function() G_reader_settings:flipNilOrFalse(key) end,
                }
            end
            table.insert(items, 1, icon("settings_background", {
                text = _("Touch orientation"),
                sub_item_table = {
                    flip("gzreader_nst_flip_x", _("Mirror left and right")),
                    flip("gzreader_nst_flip_y", _("Mirror top and bottom")),
                },
            }))
        end
        if Device.lcd then
            -- (Nook 1st Edition)
            table.insert(items, 1, icon("settings_background", {
                text = _("Colour screen"),
                help_text = _("What the Nook's colour touchscreen shows while reading, elsewhere and when typing, how long it stays lit, and its brightness."),
                sub_item_table_func = function() return require("gzreader_nook").menuItems() end,
            }))
        end
        return items
    elseif section == "performance" then
        -- (work done ahead of time or kept ready: until 1.32.0 these were in
        -- Interface, Reader and Connections → Grimmory)
        local items = {
            icon("settings_covers", {
                text = _("Pre-size covers"),
                help_text = _("In the background, makes each downloaded book's cover at the exact sizes Home and the library show it, and keeps them, so covers appear without the Kindle scaling them every time."),
                checked_func = function() return not G_reader_settings:isFalse("gzreader_presize_covers") end,
                callback = function()
                    G_reader_settings:flipNilOrTrue("gzreader_presize_covers")
                    local Disk = require("common/cover_disk_cache")
                    Disk.enabled = not G_reader_settings:isFalse("gzreader_presize_covers")
                    if Disk.enabled then require("gzreader_coverwarm").schedule(self, 5) else Disk.clear() end
                end,
            }),
        }
        if require("gzreader_layout").possible() then
            items[#items + 1] = icon("check", {
                text = _("Lay out new books while charging"),
                help_text = _("While the Kindle charges and Home is on screen, books you haven't opened yet are laid out in the background, so the first time you open one it opens as quickly as a book you've read before. Stops as soon as you unplug or open a book."),
                checked_func = function() return require("gzreader_layout").enabled() end,
                callback = function()
                    local L = require("gzreader_layout")
                    G_reader_settings:saveSetting(L.SETTING, not L.enabled())
                end,
            })
        end
        if not Net.usb then -- (no Wi-Fi: no servers to keep connections to)
            items[#items + 1] = icon("connect", {
                text = _("Keep connections open (experimental)"),
                help_text = _("While Wi-Fi is on, a small helper keeps the connections to your servers open between requests, so browsing Grimmory and syncing skip setting up a secure connection each time (seconds on a Kindle 3). It uses a few MB of memory while Wi-Fi is on. Off by default."),
                checked_func = function() return require("gzreader_reqhelper").enabled() end,
                callback = function()
                    local Helper = require("gzreader_reqhelper")
                    local on = not Helper.setting()
                    Helper.setSetting(on)
                    if on and Net.connected() then Helper.start(self.path)
                    elseif not Helper.enabled() and Helper.endpoint() then Helper.stop() end
                end,
            })
        end
        return items
    end
    -- (the daily paper is in Accounts and services, with the other things fetched from the
    -- web: Grimmory:dailySettingsItems; the owner, 2026-11-18. The game board, made on the
    -- Kindle, is Home's own: gzreader_gameboardscreen.lua)
    if section == "home" then
        return { icon("widgets", {
            text = _("Game board"),
            help_text = _("A box of puzzles on Home's bookshelf, beside the daily paper."),
            sub_item_table_func = function() return require("gzreader_gameboardscreen").settingsItems(self) end,
        }) }
    end
    return {}
end

--- Settings → Home and tabs → Daily paper (gzreader_daily.lua: feeds fetched once a day, read on Home).
function Grimmory:dailySettingsItems()
    return require("gzreader_dailyscreen").settingsItems(self)
end

--- Settings → Accounts and services → AI (gzreader_ai.lua).
function Grimmory:aiSettingsItems()
    return require("gzreader_hub").markManaged(self, "ai", require("gzreader_ai").settingsItems(self))
end

---------------------------------------------------------------- errors

local ERRORS = {
    not_paired = _("This Kindle isn't connected to Grimmory yet."),
    expired = _("Your Grimmory login has expired. Connect again with the QR code."),
    unreachable = _("Couldn't reach the Grimmory server. Check Wi-Fi and the server address."),
    bad_credentials = _("Wrong username or password."),
    rate_limited = _("Too many attempts. Wait a minute and try again."),
    usb = _("This Kindle syncs with Grimmory through a computer: Menu → Sync with computer."),
    -- (the name goes in as an argument: gettext.lua turns "KOReader" in a message into "GZreader")
    bookorbit_credentials = T(_("Wrong user name or password. BookOrbit wants the %1 sync user name and password (BookOrbit: Settings → Devices → %1), not the ones you sign in to its website with. Also check that the address is BookOrbit's."), "KOReader"),
    bookorbit_blocked = _("Something in front of BookOrbit refused this (HTTP 403): not BookOrbit itself, but a firewall or proxy, such as a web application firewall that takes the book's place in the request for code. Let BookOrbit's KOReader sync addresses (/api/v1/koreader/…) through it."),
    bookorbit_sync_off = T(_("BookOrbit has sync switched off for this %1 user. Switch “Progress sync” on in BookOrbit: Settings → Devices → %1."), "KOReader"),
    bookorbit_refused = T(_("BookOrbit didn't accept this Kindle's sign-in. If you changed the %1 sync password in BookOrbit, connect again."), "KOReader"),
    bookorbit_not_found = _("That address answered, but not as BookOrbit (or its BookOrbit is too old for e-readers). Check the address."),
    bookorbit_no_file = _("BookOrbit has no file for this book that this Kindle can open."),
    bookorbit_no_api_key = _("BookOrbit's audiobooks need an API key: make one in BookOrbit (Settings → You → API keys, with Read and write access), then enter it in Settings → Accounts and services → Books → Connected to BookOrbit as … → BookOrbit API key."),
    bookorbit_api_key_refused = _("BookOrbit didn't accept the API key. It may have expired or been deleted: make a new one in BookOrbit (Settings → You → API keys) and enter it again."),
    bookorbit_api_key_read_only = _("This BookOrbit API key is read-only, so nothing can be saved to BookOrbit with it (where you stopped listening, collections, book requests). Make one with read and write access."),
    bookorbit_key_no_kosync = T(_("BookOrbit didn't let this API key see the %1 sync sign-in. Make a key with “%1 sync” ticked under Extra permissions (BookOrbit: Settings → You → API keys), or sign in with the %1 sync user name and password instead."), "KOReader"),
    bookorbit_key_cannot_create = T(_("Your BookOrbit account has no %1 sync sign-in yet, and this API key is read-only, so one can't be made with it. Make the sign-in in BookOrbit (Settings → Devices → %1) or use a key with read and write access."), "KOReader"),
    bookorbit_key_old_signin = T(_("BookOrbit can't hand over this account's %1 sync sign-in until its password has been saved once more: in BookOrbit, Settings → Devices → %1, set the sync password again (the same one is fine), then try again. Or sign in here with the %1 sync user name and password."), "KOReader"),
    bookorbit_key_no_signin = T(_("BookOrbit accepted the API key but didn't hand over the %1 sync sign-in. Sign in with the %1 sync user name and password instead (BookOrbit: Settings → Devices → %1)."), "KOReader"),
    bookorbit_delivery_original = T(_("BookOrbit is set to send this sign-in's read-aloud EPUBs with their narration. This Kindle has no sound to play it, and the files are much bigger. In BookOrbit: Settings → Devices → %1 → Read-aloud EPUB delivery → Automatic."), "KOReader"),
    bookorbit_requests_refused = _("BookOrbit didn't allow that. The API key needs “Request books” ticked when you make it, and your BookOrbit account has to be allowed to request books."),
    bookorbit_dock_refused = _("BookOrbit didn't allow the upload. Your BookOrbit account needs the “Library Dock” permission (an admin gives it: Settings → Users), and the API key has to include it."),
    bookorbit_upload_too_large = _("the file is bigger than BookOrbit accepts (its upload size limit)."),
    bookorbit_upload_format = _("BookOrbit, or that library, doesn't take this kind of file."),
    bookorbit_upload_unreadable = _("BookOrbit couldn't read the file as a book."),
    bookorbit_upload_duplicate = _("BookOrbit has it already."),
    bookorbit_upload_server_full = _("BookOrbit's server is out of storage."),
    bookorbit_upload_no_dock = _("that library has no Library Dock turned on in BookOrbit (or it's read-only)."),
    bookorbit_friends_no_permission = _("BookOrbit didn't let this account see other people's reading. It needs “View user activity”: an admin gives it to your account in BookOrbit (Settings → Users), and your API key must have it ticked too (make a new key if it doesn't)."),
    bookorbit_friend_private = _("They keep their reading private now."),
    bookorbit_friend_summary_only = _("They share a summary only now."),
    bookorbit_friend_look_expired = _("That look at their reading ran out. Open it again."),
    bookorbit_friend_gone = _("BookOrbit no longer has that account."),
    unsupported = _("That isn't available with BookOrbit yet."),
    no_https = require("gzreader_lan").noHttpsText(),
}

function Grimmory:describeError(err)
    if type(err) == "string" and ERRORS[err] then return ERRORS[err] end
    if type(err) == "string" and err:match("^stalled") then
        return T(_("The download stalled (%1). Check the Kindle's Wi-Fi signal and try again."), err:gsub("^stalled:%s*", ""))
    end
    if type(err) == "string" and err:match("^http_") then
        return T(_("%1 returned an error (%2)."), self:serverName(), err:sub(6))
    end
    return T(_("Something went wrong: %1"), tostring(err))
end

--- Which book server this Kindle is signed in to: "grimmory" (the default) or "bookorbit".
function Grimmory:backend()
    return self.store.backend == "bookorbit" and "bookorbit" or "grimmory"
end

function Grimmory:serverName()
    return self:backend() == "bookorbit" and "BookOrbit" or "Grimmory"
end

--- Make plugin.api the client for that server. The same table keeps being the
--- client (every part of GZreader that holds it follows): only its class changes.
function Grimmory:useBackend(name)
    name = name == "bookorbit" and "bookorbit" or "grimmory"
    self.store.backend = name == "bookorbit" and "bookorbit" or nil
    if self.api.offline then return end -- (syncing through a computer: Grimmory's copy)
    setmetatable(self.api, name == "bookorbit" and require("gzreader_bookorbit") or Api)
    pcall(function() require("gzreader_covers").useSpace(name == "bookorbit" and "bookorbit" or nil) end)
end

--- A book server that isn't Grimmory: the Grimmory-only parts (its statistics,
--- shelf editing, copying the sign-in) are left alone (gzreader_bookorbit.lua).
function Grimmory:booksOnly()
    return self.api.books_only == true
end

--- Is this synced with the book server signed in to? Grimmory: everything.
--- BookOrbit: what its client lists in `supports` ("progress", "annotations",
--- "bookmarks", "sessions", "ratings"…).
function Grimmory:serverCan(feature)
    local supports = self.api.supports
    return supports == nil or supports[feature] == true
end

function Grimmory:exportLog()
    local lib = self:libraryDir()
    local dest_dir = lib:match("^(.+)/[^/]+$") or lib -- next to the library, not in it
    -- On a Kindle, include a read-only audio / text-to-speech survey.
    Log.probe_device = Device:isKindle()
    local busy = require("gzreader_noticebar").message(InfoMessage, { text = _("Saving diagnostic log…"), timeout = 0 })
    UIManager:show(busy)
    UIManager:forceRePaint()
    local dest, err = Log.exportTo(dest_dir, DataStorage:getDataDir() .. "/crash.log")
    UIManager:close(busy)
    if dest then
        Log.info("log exported to", dest)
        -- (only the newest few stay: each is ~700 KB)
        local pruned = Log.pruneExports(dest_dir, nil, dest)
        if pruned > 0 then Log.info("older saved logs deleted:", pruned) end
        UIManager:show(InfoMessage:new{
            text = T(_("Diagnostic log saved:\n%1\n\nConnect the Kindle over USB to copy it."), dest),
        })
    else
        UIManager:show(InfoMessage:new{ text = T(_("Couldn't save the log: %1"), tostring(err)) })
    end
end

--- "Diagnostics" (the quick panel): send the log to the developer or a phone, or save
--- it on the Kindle for USB.
function Grimmory:showDiagnostics()
    local ButtonDialog = require("ui/widget/buttondialog")
    local okc, icons = pcall(require, "common/inline_icon_map")
    local function label(icon, text) return (okc and icons[icon]) and (icons[icon] .. "  " .. text) or text end
    local dialog
    local buttons = {}
    -- (no Wi-Fi, Kindle 2 and DX: no phone to send it to; saved for the USB drive)
    if not Net.usb then
        buttons[#buttons + 1] = { { text = label("send", _("Send to a browser (QR code)")), align = "left", callback = function()
            UIManager:close(dialog)
            UIManager:nextTick(function() self:shareLog() end)
        end } }
    end
    -- (no Wi-Fi: saved for the sync page, which sends it at the next sync: gzreader_usbreport.lua)
    buttons[#buttons + 1] = { { text = label("send", Net.usb and _("Send to the developer (at the next sync)") or _("Send to the developer")),
        align = "left", callback = function()
        UIManager:close(dialog)
        UIManager:nextTick(function() self:sendLogToDeveloper() end)
    end } }
    buttons[#buttons + 1] = { { text = label("save", _("Save to the Kindle (copy over USB)")), align = "left", callback = function()
        UIManager:close(dialog)
        UIManager:nextTick(function() self:exportLog() end)
    end } }
    buttons[#buttons + 1] = { { text = label("remove", _("Cancel")), align = "left", callback = function() UIManager:close(dialog) end } }
    dialog = ButtonDialog:new{
        title = _("Diagnostics\nThe log helps find problems. Passwords and tokens are never in it."),
        buttons = buttons,
    }
    -- ZenOS's look: icon column, and Q, W, E keys on a Kindle Keyboard
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

--- Diagnostics → Send to the developer: asks what happened (what you were
--- doing, what failed), then sends it with the diagnostic log to the
--- developer's report feed (gzreader_remote.lua R.sendLogs). `comment`: what
--- was typed (nil: ask first).
function Grimmory:sendLogToDeveloper(comment)
    if comment == nil then return self:askReportComment() end
    if Net.usb then return self:saveReportForSync(comment) end -- (no Wi-Fi: the sync page sends it)
    if not Net.connected() then
        return Net.run(function() self:sendLogToDeveloper(comment) end, { reason = "sending the log" })
    end
    -- (the Kindle's random ID made and kept here: made in the background process, every report had a new one)
    pcall(function() require("gzreader_remote").keepId() end)
    local tmp = DataStorage:getDataDir() .. "/cache"
    require("libs/libkoreader-lfs").mkdir(tmp)
    Log.probe_device = Device:isKindle()
    -- Built and sent in a background process: on a Paperwhite 3 building the
    -- log took 12 s and sending it 44 s, with the screen frozen. (Another
    -- background job running: here, as before.) `progress(k, n)`: part k of n is about to go.
    local function build(progress)
        local dest, err = Log.exportTo(tmp, DataStorage:getDataDir() .. "/crash.log")
        if not dest then return nil, err end
        local parts, total
        parts, err, total = require("gzreader_remote").sendLogs(dest, comment, nil, progress)
        os.remove(dest)
        return parts, err, total
    end
    -- Touch screens: said on the bar across the top, with the part it's at, as a download is
    -- (gzreader_reportbar.lua); Kindles with keys keep the messages.
    local Bar = require("gzreader_reportbar")
    local bar = Bar.start()
    local Async = require("gzreader_async")
    if not Async.sync and Async.local_jobs == 0 then
        Log.flush() -- (the background process writes its own lines straight to the log)
        Net.hold("debug log")
        local returned, not_started = false, false
        -- (the background process notes each part for the bar)
        Async.background(function() return build(bar and Bar.note or nil) end, function(parts, err, total)
            Net.release("debug log")
            if not returned and err == "busy" then not_started = true; return end -- (couldn't start it: here)
            self:reportSent(parts, err, total)
        end, "sending the debug log", { timeout = 300 })
        returned = true
        if not not_started then
            if not bar then
                UIManager:show(InfoMessage:new{
                    text = _("Sending the diagnostic log to the developer… You can carry on; GZreader says when it's sent."), timeout = 4 })
            end
            return
        end
    end
    local busy
    if not bar then
        busy = InfoMessage:new{ text = _("Sending the diagnostic log to the developer…"), timeout = 0 }
        UIManager:show(busy)
    end
    UIManager:forceRePaint()
    Net.hold("debug log")
    local parts, err, total = build(bar and Bar.now or nil)
    Net.release("debug log")
    if busy then UIManager:close(busy) end
    self:reportSent(parts, err, total)
end

--- What Send to the developer says when it's done: `parts` arrived (nil:
--- none) of `total`; `err`, why the others didn't. Wi-Fi is blamed only when
--- the feed couldn't be reached: a refusal is an answer, so Wi-Fi worked.
function Grimmory:reportSent(parts, err, total)
    local text, sent
    if parts and not err then
        text, sent = _("Diagnostic log sent to the developer. Thank you!"), true
    elseif parts and err == "unreachable" then
        Log.warn("debug log: sent", parts, "of", total, "part(s), then the connection was lost")
        text = T(_("Sent %1 of the %2 parts of the diagnostic log to the developer, then the connection was lost. Check Wi-Fi and send it again, or save it to the Kindle."),
            parts, total or "?")
    elseif parts then
        Log.warn("debug log: sent", parts, "of", total, "part(s); the others refused:", err)
        text = T(_("Sent %1 of the %2 parts of the diagnostic log to the developer; the report server refused the others (%3). Thank you!"),
            parts, total or "?", tostring(err))
    elseif tostring(err):match("^http_") then
        Log.warn("debug log not sent:", err)
        text = T(_("The report server refused the diagnostic log (%1). Wi-Fi is working: try again later, or save it to the Kindle."),
            tostring(err))
    else
        Log.warn("debug log not sent:", err)
        text = T(_("Couldn't send the log (%1). Check Wi-Fi and try again, or save it to the Kindle."),
            tostring(err))
    end
    -- (touch screens: on the bar across the top; one too long for the bar, in the middle as before)
    if require("gzreader_reportbar").finish(text, sent) then return end
    UIManager:show(InfoMessage:new{ text = text, timeout = sent and 4 or nil })
end

--- Kindle 2/DX (no Wi-Fi): the report waits on the Kindle for the sync page
--- (gzreader_usbreport.lua), which sends it at the next sync.
function Grimmory:saveReportForSync(comment)
    Log.probe_device = Device:isKindle()
    local busy = InfoMessage:new{ text = _("Saving the diagnostic log for the developer…"), timeout = 0 }
    UIManager:show(busy)
    UIManager:forceRePaint()
    local stamp, err = require("gzreader_usbreport").save(self, comment)
    UIManager:close(busy)
    if stamp then
        UIManager:show(InfoMessage:new{ text = _("Saved for the developer, with what you typed. It's sent from the computer at your next sync (the sync page)."), timeout = 6 })
    else
        Log.warn("debug report not saved:", err)
        UIManager:show(InfoMessage:new{ text = T(_("Couldn't save the log (%1)."), tostring(err)) })
    end
    return stamp
end

--- What happened, typed before Send to the developer (it goes with the log).
function Grimmory:askReportComment()
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = _("Send to the developer"),
        description = Net.usb
            and _("What were you doing, and what went wrong? It's sent with the diagnostic log from the computer at your next sync (passwords and tokens are never in it).")
            or _("What were you doing, and what went wrong? It's sent with the diagnostic log (passwords and tokens are never in it)."),
        input_hint = _("e.g. the book froze when I turned the page"),
        allow_newline = true,
        text_height = Device.screen:scaleBySize(110), -- (about four lines)
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Send"), is_enter_default = true, callback = function()
                local text = dialog:getInputText() or ""
                UIManager:close(dialog)
                UIManager:nextTick(function() self:sendLogToDeveloper(text) end)
            end },
        }},
    }
    self.report_dialog = dialog
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

--- Send the diagnostic log to a phone over Wi-Fi: the Kindle serves it on a
--- one-off address shown as a QR code (same mini web server as QR sign-in).
--- The phone saves the file, which can then be attached anywhere.
function Grimmory:shareLog()
    if self.pairing then return end
    if Net.usb then return self:exportLog() end -- (no Wi-Fi: saved for the USB drive)
    if not Net.connected() then
        return Net.run(function() self:shareLog() end, { reason = "sending the log" })
    end
    local lib = self:libraryDir()
    local dest_dir = lib:match("^(.+)/[^/]+$") or lib
    Log.probe_device = Device:isKindle()
    local busy = require("gzreader_noticebar").message(InfoMessage, { text = _("Preparing the diagnostic log…"), timeout = 0 })
    UIManager:show(busy)
    UIManager:forceRePaint()
    -- built in the cache and deleted there: the browser gets the copy in memory
    local tmp = DataStorage:getDataDir() .. "/cache"
    require("libs/libkoreader-lfs").mkdir(tmp)
    local content, filename = Log.exportText(tmp, DataStorage:getDataDir() .. "/crash.log")
    UIManager:close(busy)
    if not content then
        return UIManager:show(InfoMessage:new{ text = T(_("Couldn't save the log: %1"), tostring(filename)) })
    end
    -- (logs earlier versions left next to the GZreader folder: only the newest few stay)
    Log.pruneExports(dest_dir)
    local token = Mod.PairServer.randomToken(16)
    local base = "/log/" .. token
    -- typed into a browser: just the IP (port 80 where it can be used) and
    -- the PIN on the screen, like setup's page (gzreader_phone.lua)
    local pin, pin_tries = require("gzreader_spake").pin(), 0
    local PairPage = require("gzreader_pairpage")
    local Phone = require("gzreader_phone")
    local server, server80, screen, timeout_task, done
    local function finish()
        if done then return end
        done = true
        if timeout_task then UIManager:unschedule(timeout_task) end
        if server then UIManager:removeZMQ(server); server:stop() end
        if server80 then UIManager:removeZMQ(server80); server80:stop() end
        if screen then UIManager:close(screen) end
        self.pairing = nil
    end
    local function pinPage(method, body)
        local st = { log = true, tries_left = Phone.PIN_TRIES - pin_tries, off = pin_tries >= Phone.PIN_TRIES }
        if method == "GET" or st.off then return 200, "text/html", PairPage.pin(st) end
        if method ~= "POST" then return 405, "text/plain", "Method not allowed" end
        local typed = tostring(Mod.PairServer.parseForm(body).pin or ""):gsub("%D", "")
        if Phone.samePin(typed, pin) then
            Log.info("log page: PIN accepted")
            return 303, "text/plain", base
        end
        pin_tries = pin_tries + 1
        Log.info("log page: wrong PIN", pin_tries, "of", Phone.PIN_TRIES)
        st.tries_left, st.off, st.wrong = Phone.PIN_TRIES - pin_tries, pin_tries >= Phone.PIN_TRIES, true
        if st.off and screen and screen.setPin then screen:setPin(nil, _("PIN off: 5 wrong tries")) end
        return 200, "text/html", PairPage.pin(st)
    end
    local page = string.format([[<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<title>GZreader diagnostic log</title><style>body{font-family:system-ui,sans-serif;max-width:32em;margin:2em auto;padding:0 1em;line-height:1.5}
a.b{display:inline-block;padding:.8em 1.4em;background:#000;color:#fff;border-radius:.5em;text-decoration:none;font-weight:600}</style></head>
<body><h1>GZreader diagnostic log</h1><p>%s (%d KB). Passwords and tokens are never in it.</p>
<p><a class="b" href="%s/%s" download="%s">Download the log</a></p>
<p>Then attach the downloaded file wherever you need it, for example in your chat with Claude.</p></body></html>]],
        filename, math.ceil(#content / 1024), base, filename, filename)
    local reached
    server = Mod.PairServer:new{
        handler = function(method, path, _headers, body)
            -- (so a log says whether the phone got through at all)
            if not reached then reached = true; Log.info("log page: a phone reached it") end
            if path == "/" or path == "/pin" then return pinPage(method, body) end
            if method ~= "GET" then return 405, "text/plain", "Method not allowed" end
            if path == base then return 200, "text/html", page end
            if path == base .. "/" .. filename then
                Log.info("log sent to phone", filename, #content, "bytes")
                return 200, "text/plain", content,
                    { ["Content-Disposition"] = 'attachment; filename="' .. filename .. '"' }
            end
            return 404, "text/plain", "Not found"
        end,
    }
    local ok, serr = server:start()
    if not ok then
        return UIManager:show(InfoMessage:new{ text = T(_("Couldn't start sharing: %1"), tostring(serr)) })
    end
    local hint_host = self.store.server and self.store.server:match("^https?://([^/:]+)")
    local iface = NetworkMgr.getNetworkInterfaceName and NetworkMgr:getNetworkInterfaceName() or nil
    local ip, why = Mod.PairServer.localIp(hint_host, iface)
    if not ip then
        server:stop()
        return UIManager:show(InfoMessage:new{
            text = _("Couldn't find this Kindle's Wi-Fi address. Make sure Wi-Fi is connected.") .. "\n\n" .. tostring(why) })
    end
    self.pairing = true
    UIManager:insertZMQ(server)
    local url = T("http://%1:%2%3", ip, server.port, base)
    Log.info("sharing log on", T("http://%1:%2", ip, server.port))
    local origin = T("http://%1:%2", ip, server.port)
    local address = T("%1:%2", ip, server.port)
    if Phone.PORT80 then
        server80 = Mod.PairServer:new{ port = Phone.PORT80, exact_port = true, keep_wifi = false, handler = function()
            return 302, "text/plain", origin .. "/"
        end }
        if server80:start() then
            UIManager:insertZMQ(server80)
            address = Phone.PORT80 == 80 and ip or T("%1:%2", ip, Phone.PORT80)
        else
            server80 = nil
        end
    end
    screen = Mod.PairScreen:new{
        url = url,
        address = address,
        pin = pin,
        title = _("Send the diagnostic log"),
        instructions = _("Scan this code with your phone and tap \"Download the log\". (It isn't kept on the Kindle: use Save to the Kindle for a copy here.)")
            .. "\n\n" .. Grimmory.CANT_REACH,
        footer = _("Press Back when you're done."),
        button_text = _("Done"),
        on_cancel = function() screen = nil; finish() end,
    }
    UIManager:show(screen)
    timeout_task = function() finish() end
    UIManager:scheduleIn(PAIR_TIMEOUT_S, timeout_task)
end

--- Said on the log's sharing screen: what to check when the phone can't open the page.
Grimmory.CANT_REACH = _("Page won't open? The phone must be on the same Wi-Fi as this Kindle. On an iPhone, also let the browser use the local network: Settings → the browser → Local Network.")

function Grimmory:showError(err)
    Log.warn("shown to user:", tostring(err), "|", self:describeError(err))
    UIManager:show(InfoMessage:new{ text = self:describeError(err), icon = "notice-warning" })
end

---------------------------------------------------------------- pairing

--- Log in. Returns ok, err.
function Grimmory:connect(server_input, username, password, backend)
    backend = backend == "bookorbit" and "bookorbit" or "grimmory"
    local server = Api.normalizeServer(server_input)
    if not server then return false, _("That server address doesn't look right.") end
    username = (username or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if username == "" or not password or password == "" then
        return false, _("Enter your username and password.")
    end
    local previous = self:signedInAs()
    local client = self:clientFor(backend)
    client.explicit_https = server_input:match("^%s*https://") ~= nil
    local ok, err = client:login(server, username, password)
    Log.info(backend == "bookorbit" and "BookOrbit sign-in to" or "password login to", ok and self.store.server or server,
        ok and "ok" or ("failed: " .. tostring(err)))
    if not ok then return false, self:describeError(err) end
    self:afterLogin(previous, backend)
    return true
end

--- Sign in to BookOrbit with only its API key (gzreader_bookorbit.lua's loginWithApiKey:
--- the key fetches, or makes, the account's e-reader sign-in). Returns true, or false, message.
function Grimmory:connectWithApiKey(server_input, api_key)
    local server = Api.normalizeServer(server_input)
    if not server then return false, _("That server address doesn't look right.") end
    api_key = type(api_key) == "string" and api_key:gsub("%s+", "") or ""
    if api_key == "" then return false, _("Enter the API key.") end
    local previous = self:signedInAs()
    local client = self:clientFor("bookorbit")
    client.explicit_https = server_input:match("^%s*https://") ~= nil
    local ok, err = client:loginWithApiKey(server, api_key)
    Log.info("BookOrbit sign-in with an API key to", ok and self.store.server or server, ok and "ok" or ("failed: " .. tostring(err)))
    if not ok then return false, self:describeError(err) end
    self:afterLogin(previous, "bookorbit")
    return true
end

--- What this Kindle is signed in to, to compare after a sign-in (afterLogin).
function Grimmory:signedInAs()
    return { self.store.server, self.store.username, self:backend() }
end

--- The client to sign in to that book server with: plugin.api if it is that server's,
--- or one of its own (a sign-in that fails then leaves this Kindle as it was).
function Grimmory:clientFor(backend)
    backend = backend == "bookorbit" and "bookorbit" or "grimmory"
    if backend == self:backend() or self.api.offline then return self.api end
    return (backend == "bookorbit" and require("gzreader_bookorbit") or Api):new(self.store, self.api.on_change)
end

--- Bookkeeping after any successful login. `previous` = signedInAs() from before
--- the login; `backend`: the book server it was (nil: the one in use).
function Grimmory:afterLogin(previous, backend)
    backend = backend or self:backend()
    if backend ~= self:backend() then
        if self.sync then pcall(self.sync.onLeave, self.sync) end
        if backend ~= "bookorbit" then self.store.bookorbit = nil end
        self:useBackend(backend)
    end
    if type(previous) ~= "table" or previous[1] ~= self.store.server or previous[2] ~= self.store.username
        or (previous[3] or "grimmory") ~= self:backend() then
        -- Different server/account: queued data belongs to the old one, and so do
        -- the saved lists and the library index (book ids mean other books there).
        self.store.pending = { progress = {}, sessions = {}, ratings = {} }
        self.store.bookorbit_unmatched = nil
        self.store.bookorbit_stats = nil
        local was = type(previous) == "table" and previous[3] or "grimmory"
        if was ~= self:backend() then
            -- The other server's books: its ids mean other books here, so the list of
            -- its downloads is put aside (the files stay in the books folder) and comes
            -- back if this Kindle signs in to it again; the saved lists go.
            local other = self.store.downloads_other or {}
            other[was] = self.store.downloads
            self.store.downloads = other[self:backend()] or {}
            other[self:backend()] = nil
            self.store.downloads_other = other
            pcall(self.writeManifest, self)
            pcall(function() require("gzreader_listcache").clear() end)
            Log.info("book server changed:", was, "->", self:backend())
        end
        self:save()
    end
    self:flushPending()
    -- BookOrbit: the books already on this Kindle (downloaded from Grimmory, or copied over)
    -- are matched to BookOrbit's by their files now, not only when the library list is next built
    if self:backend() == "bookorbit" then UIManager:scheduleIn(2, function() pcall(self.matchLibraryFiles, self) end) end
    -- (the Catalog, if it's open saying to sign in: its page again)
    local B = package.loaded["gzreader_browser"]
    if B and B.signInChanged then UIManager:nextTick(B.signInChanged) end
    -- (books and audiobooks copied over from another GZreader: downloaded now: gzreader_copymore.lua)
    if self.store.copy_pending then UIManager:scheduleIn(4, function() pcall(require("gzreader_copymore").resume, self) end) end
end

function Grimmory:onGrimmoryPair(touchmenu)
    closeTouchMenu(touchmenu)
    if Net.usb then require("gzreader_usbsync").show(self); return true end
    Net.run(function() self:startQrPairing() end, { reason = "connecting to Grimmory" })
    return true
end

--- The setup page with BookOrbit picked as the book server (the setup guide).
function Grimmory:onBookOrbitPair()
    if self.pairing then return true end
    if Net.usb then require("gzreader_usbsync").show(self); return true end
    Net.run(function()
        require("gzreader_phone").open(self, { section = "grimmory", grimmory_form = { backend = "bookorbit" } })
    end, { reason = "connecting to BookOrbit" })
    return true
end

--- The setup page at Send books (the setup guide: GZreader on its own, no book server).
function Grimmory:onGzSendBooksPage()
    self:openPhonePage("books")
    return true
end

--- Keep (or, empty, remove) the BookOrbit API key, checked against the server.
--- Returns true, or false and a message.
function Grimmory:setBookOrbitApiKey(key)
    if self:backend() ~= "bookorbit" or type(self.api.setApiKey) ~= "function" then return false, self:describeError("not_paired") end
    local ok, err = self.api:setApiKey(key)
    Log.info("BookOrbit API key", (type(key) == "string" and key:gsub("%s+", "") ~= "") and (ok and "set" or ("not accepted: " .. tostring(err))) or "removed")
    if not ok then return false, self:describeError(err) end
    self:save()
    pcall(function() require("gzreader_listcache").clear() end) -- (the audiobook lists were empty without it)
    return true
end

--- What to tell the user after the key was saved: that it was accepted, and what it can
--- and can't be used for (asked of BookOrbit), so a box left unticked shows at once.
function Grimmory:bookOrbitKeyReport()
    if not (type(self.api.hasApiKey) == "function" and self.api:hasApiKey()) then return _("The BookOrbit API key was removed.") end
    local can = self.api:keyAbilities()
    local lines = { _("BookOrbit accepted the API key. Audiobooks and collections can use it.") }
    if can.requests == true then
        lines[#lines + 1] = _("Requesting books: yes.")
    elseif can.requests == false then
        lines[#lines + 1] = _("Requesting books: no (the key was made without “Request books”, or your account can't request books).")
    end
    if can.signin == true then
        lines[#lines + 1] = _("Signing in with just the key: yes.")
    elseif can.signin == false then
        lines[#lines + 1] = T(_("Signing in with just the key: no (the key was made without “%1 sync”). You're signed in already, so this only matters next time."), "KOReader")
    end
    return table.concat(lines, " ")
end

function Grimmory:askBookOrbitApiKey(touchmenu)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = _("BookOrbit API key"),
        input = "",
        input_hint = "bok_…",
        text_type = "password",
        description = _("From BookOrbit: Settings → You → API keys. Empty removes the key kept here."),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local key = dialog:getInputText()
                UIManager:close(dialog)
                Net.run(function()
                    local ok, err = self:setBookOrbitApiKey(key)
                    UIManager:show(InfoMessage:new{ text = ok and ((key:gsub("%s+", "") == "") and _("The BookOrbit API key was removed.")
                        or _("BookOrbit accepted the API key. Its audiobooks are in the Catalog's Audiobooks page.")) or err, timeout = ok and 4 or nil })
                    if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
                end, { reason = "checking the BookOrbit API key" })
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Grimmory:onBookOrbitKeyboardLogin()
    self:keyboardLogin(nil, "bookorbit")
    return true
end

function Grimmory:onGrimmoryKeyboardLogin()
    self:keyboardLogin()
    return true
end

--- The setup guide's "Set up on this device": the services ticked there, each
--- to connect by typing (gzreader_setupdevice.lua).
function Grimmory:onGzSetupOnDevice()
    require("gzreader_setupdevice").show(self)
    return true
end

--- Copy connections from / send them to another GZreader (setup guide, Settings).
function Grimmory:onGzCopyReceive()
    require("gzreader_copy").receive(self)
    return true
end

function Grimmory:onGzCopySend()
    require("gzreader_copy").send(self)
    return true
end

--- Settings → Accounts and services → Music, on the Kindles with audio.
function Grimmory:plexSettingsItems()
    return require("gzreader_hub").markManaged(self, "music", require("gzreader_musictab").settingsItems(self))
end

--- Settings → Accounts and services → House: Music Assistant's speakers, for what this Kindle plays over Bluetooth
--- (gzreader_musicassistant.lua). Under House, not Music: it doesn't bring music, it sends this Kindle's sound to a speaker.
function Grimmory:speakersItem()
    local MA = require("gzreader_musicassistant")
    return { text = _("Speakers (Music Assistant)"),
        help_text = _("Music Assistant isn't a music library here: with it, what this Kindle plays over Bluetooth (music, an audiobook, read aloud) can go to one of Music Assistant's speakers, from the quick panel's Output tile. It needs ToothSpin, with this Kindle's Bluetooth connected to it."),
        mandatory_func = function() return MA.client(self):isConnected() and _("Connected") or _("Not connected") end,
        sub_item_table_func = function() return MA.settingsItems(self) end }
end

--- Settings → General → Transfer or reset → Copy to or from another GZreader.
function Grimmory:copyItems()
    return {
        {
            text = _("Copy from another GZreader"),
            help_text = _("Connections (Grimmory, Notes, calendars) from another GZreader on this Wi-Fi. On that one choose Send connections: it shows a PIN to enter here."),
            callback = function(touchmenu) closeTouchMenu(touchmenu); self:onGzCopyReceive() end,
        },
        {
            text = _("Send connections to another GZreader"),
            help_text = _("Shows a PIN for the other GZreader, which finds this one on the Wi-Fi and copies what you pick there."),
            callback = function(touchmenu) closeTouchMenu(touchmenu); self:onGzCopySend() end,
        },
    }
end

--- Connect with QR code: the phone page (gzreader_phone.lua), at Grimmory.
function Grimmory:startQrPairing()
    if self.pairing then return end
    require("gzreader_phone").open(self, { section = "grimmory" })
end

--- The phone page at "books" (Home menu → Send books from your phone).
--- Touch Kindles have no Menu key for GZreader's menu (Kindle Keyboard): it,
--- the phone page and Send books go in ZenOS's launcher (swipe down from the
--- top, the launcher icon), once; they can be moved or removed there.
--- Touch Kindles: GZreader's entries in ZenOS's launcher (swipe down, the
--- launcher tab). "GZreader" opens the GZreader menu at Home and the Reading
--- menu in a book; the others show only where they make sense: at Home /
--- in the library, or in a book (ZenOS's app_launcher: gz_context).
local LAUNCHER = {
    { _("GZreader"), "app_menu", "onGzLauncherMenu" },
    { _("Continue"), "tab_continue", "onGzLauncherContinue", "library" },
    { _("Catalog"), "library", "onGzLauncherGrimmory", "library" },
    { _("Search"), "quick_search", "onGzLauncherSearch", "library" },
    { _("History"), "tab_history", "onGzLauncherHistory", "library" },
    { _("Phone"), "quick_connections", "onGzLauncherPhone", "library" },
    { _("Send books"), "quick_localsend", "onGzLauncherBooks", "library" },
    { _("Updates"), "zen_ui_update", "onGzLauncherUpdates", "library" },
    { _("Contents"), "toc", "onGzLauncherToc", "reader" },
    { _("Bookmark"), "bookmark", "onGzLauncherBookmark", "reader" },
    { _("Bookmarks"), "book_open", "onGzLauncherBookmarks", "reader" },
    { _("Go to page"), "skip_right", "onGzLauncherGoto", "reader" },
    { _("Search book"), "lookup_search", "onGzLauncherSearchBook", "reader" },
    { _("Sync"), "quick_sync", "onGzLauncherSync", "reader" },
    { _("Fit pictures"), "coverflow", "onGzLauncherPictures", "reader" },
    -- (Kindles with audio: the Kindle Touch)
    { _("Music"), "tab_music", "onGzLauncherMusic", nil, "audio" },
    { _("Play / pause"), "quick_read_aloud", "onGzLauncherMusicToggle", nil, "audio" },
}
Grimmory.LAUNCHER = LAUNCHER

function Grimmory:addLauncherEntries()
    -- (v3, 1.14.0: Music and Play / pause, on the Kindles with audio)
    if not Mod.Touch.on() or G_reader_settings:isTrue("gzreader_launcher_v3") then return end
    local ok, Model = pcall(require, "modules/menu/app_launcher/model")
    if not ok then return end
    local cfg = Model.ensure()
    local function find(entries, method)
        for _i, e in ipairs(entries or {}) do
            if e.type == "plugin" and type(e.plugin) == "table" and e.plugin.key == "gzreader" and e.plugin.method == method then return e end
            if e.type == "folder" then
                local f = find(e.children, method)
                if f then return f end
            end
        end
    end
    for _i, def in ipairs(LAUNCHER) do
        local e = find(cfg.entries, def[3])
        local skip = def[5] == "audio" and not Mod.Touch.player() -- (no sound at all: not added)
        if e then
            e.gz_context = def[4] -- (1.12.2: Phone and Send books are Home's)
        elseif not skip then
            cfg.entries[#cfg.entries + 1] = { id = Model.next_id(cfg), type = "plugin", label = def[1], icon = def[2],
                plugin = { key = "gzreader", method = def[3] }, gz_context = def[4] }
        end
    end
    Model.save(cfg)
    G_reader_settings:makeTrue("gzreader_launcher_v2")
    G_reader_settings:makeTrue("gzreader_launcher_v3")
    Log.info("launcher: GZreader entries added or updated")
end

--- The GZreader instance of the screen that's open (the launcher may call
--- these on the plugin's class): the book's while one is open.
local function liveInstance(self)
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local r = ok and ReaderUI.instance
    if r and r.document and r.gzreader then return r.gzreader end
    if self.ui then return self end
    local FileManager = require("apps/filemanager/filemanager")
    return FileManager.instance and FileManager.instance.gzreader or nil
end

--- The open book's ReaderUI, if any.
local function reader()
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local r = ok and ReaderUI.instance
    if r and r.document then return r end
end

local function dispatch(action)
    if Dispatcher.execute then Dispatcher:execute({ [action] = true }) end
end

--- In a book: an event to the reader.
local function readerEvent(name)
    local r = reader()
    if r then r:handleEvent(Event:new(name)) end
end

function Grimmory:onGzLauncherMenu()
    local p = liveInstance(self)
    if not p then return end
    require("gzreader_panel").show(p)
end

function Grimmory:onGzLauncherPhone()
    local p = liveInstance(self)
    if p then p:openPhonePage(nil) end
end

function Grimmory:onGzLauncherBooks()
    local p = liveInstance(self)
    if p then p:openPhonePage("books") end
end

function Grimmory:onGzLauncherMusic()
    local p = liveInstance(self)
    if p then require("gzreader_musictab").open(p) end
end
function Grimmory:onGzLauncherMusicToggle()
    local p = liveInstance(self)
    local Music = require("gzreader_music")
    if Music.current then Music.current:toggle()
    elseif p then require("gzreader_musictab").open(p) end
end

--- The Music tab (ZenOS's tab bar: Settings → Home and tabs → Tab bar → Tabs → Music).
function Grimmory:onShowGzMusic()
    if self.ui and self.ui.document then return end -- (file manager's instance)
    require("gzreader_musictab").show(self)
    return true
end

--- The House tab: Home Assistant (ZenOS's tab bar; gzreader_house.lua).
function Grimmory:onShowGzHouse()
    if self.ui and self.ui.document then return end -- (file manager's instance)
    require("gzreader_house").show(self)
    return true
end

--- The Recipes tab: Mealie (ZenOS's tab bar; gzreader_recipes.lua).
function Grimmory:onShowGzRecipes()
    if self.ui and self.ui.document then return end -- (file manager's instance)
    require("gzreader_recipes").show(self)
    return true
end

--- The Podcasts tab: PinePods (ZenOS's tab bar; gzreader_podcasts.lua).
function Grimmory:onShowGzPodcasts()
    if self.ui and self.ui.document then return end -- (file manager's instance)
    require("gzreader_podcasts").show(self)
    return true
end

--- Settings → Accounts and services → Podcasts (the Podcasts tab).
function Grimmory:podcastsSettingsItems()
    return require("gzreader_podcasts").settingsItems(self)
end

--- The daily paper (Home's widget opens it; gzreader_dailyscreen.lua).
function Grimmory:onShowGzDailyPaper()
    require("gzreader_dailyscreen").show(self)
    return true
end

--- The Paper tab (ZenOS's tab bar): the daily paper; turned off, it asks whether to turn it on.
function Grimmory:onShowGzPaperTab()
    require("gzreader_dailyscreen").showFromTab(self)
    return true
end

--- The Games tab (ZenOS's tab bar): the game board.
function Grimmory:onShowGzGameBoard()
    require("gzreader_gameboardscreen").showTab(self)
    return true
end

--- Settings → Accounts and services → House (the House tab).
function Grimmory:houseSettingsItems()
    local items = require("gzreader_hub").markManaged(self, "house", require("gzreader_house").settingsItems(self))
    -- (and Music Assistant's speakers, on the Kindles whose sound goes out over Bluetooth)
    if require("gzreader_touch").btAudio() then
        if items[#items] then items[#items].separator = true end
        items[#items + 1] = self:speakersItem()
    end
    return items
end

--- Settings → Accounts and services → Recipes (the Recipes tab).
function Grimmory:recipesSettingsItems()
    return require("gzreader_hub").markManaged(self, "recipes", require("gzreader_recipes").settingsItems(self))
end

--- Settings → Accounts and services → Device hub.
function Grimmory:hubSettingsItems()
    return require("gzreader_hub").settingsItems(self)
end

function Grimmory:onGzLauncherContinue() dispatch("open_previous_document") end
function Grimmory:onGzLauncherSearch() dispatch("file_search") end
function Grimmory:onGzLauncherHistory() dispatch("history") end
function Grimmory:onGzLauncherUpdates() require("gzreader_update").run() end
function Grimmory:onGzLauncherGrimmory()
    local p = liveInstance(self)
    if p then p:onShowGrimmoryLibrary() end
end

function Grimmory:onGzLauncherToc()
    local r = reader()
    if r and not r:handleEvent(Event:new("ShowZenUIToc")) then r:handleEvent(Event:new("ShowToc")) end
end
function Grimmory:onGzLauncherBookmark() readerEvent("ToggleBookmark") end
function Grimmory:onGzLauncherBookmarks() readerEvent("ShowBookmark") end
function Grimmory:onGzLauncherGoto() readerEvent("ShowGotoDialog") end
function Grimmory:onGzLauncherSearchBook() readerEvent("ShowFulltextSearchInput") end
function Grimmory:onGzLauncherSync()
    local p = liveInstance(self)
    if p then p:onGrimmorySyncNow() end
end
function Grimmory:onGzLauncherPictures()
    local r = reader()
    if not r then return end
    local PB = require("gzreader_picturebook")
    PB.set(r, not PB.isOn(r))
end

function Grimmory:openPhonePage(section)
    if self.pairing then return end
    if Net.usb then return require("gzreader_usbsync").show(self) end
    Net.run(function() require("gzreader_phone").open(self, { section = section }) end, { reason = "the setup page" })
end

--- Settings → Accounts and services → Books → Single sign-on (SSO): where the
--- identity provider sends the phone back (see gzreader_phone.ssoRedirect).
function Grimmory:ssoMenu()
    local Phone = require("gzreader_phone")
    local function current()
        local _, relay = Phone.ssoRedirect(self, "http://kindle")
        local v = G_reader_settings:readSetting("gzreader_sso_redirect")
        if not relay then return "kindle" end
        if type(v) == "string" and v ~= "relay" and v ~= "kindle" and v:match("^https://") then return "own" end
        return "relay"
    end
    local function set(v)
        G_reader_settings:saveSetting("gzreader_sso_redirect", v)
    end
    return {
        {
            text = _("How to set it up"),
            keep_menu_open = true,
            callback = function() self:showSsoSetup() end,
            separator = true,
        },
        {
            text = _("Redirect: GZreader's sign-in page"),
            help_text = _("One redirect address for every Kindle, on any network. Recommended."),
            radio = true,
            checked_func = function() return current() == "relay" end,
            callback = function() set("relay") end,
        },
        {
            text = _("Redirect: your own copy of the page"),
            help_text = _("The same page (oauth2-callback.html from GZreader's docs folder), hosted on your own HTTPS address, e.g. next to Grimmory behind Cloudflare."),
            radio = true,
            checked_func = function() return current() == "own" end,
            callback = function(touchmenu) self:askSsoRedirect(touchmenu) end,
        },
        {
            text = _("Redirect: this Kindle's own address"),
            help_text = _("The Kindle's address on your Wi-Fi (http://<its IP>:8642/oauth2-callback): each Kindle needs its own entry at the identity provider, and its IP must not change."),
            radio = true,
            checked_func = function() return current() == "kindle" end,
            callback = function() set("kindle") end,
        },
    }
end

function Grimmory:askSsoRedirect(touchmenu)
    local InputDialog = require("ui/widget/inputdialog")
    local v = G_reader_settings:readSetting("gzreader_sso_redirect")
    local dialog
    dialog = InputDialog:new{
        title = _("Your sign-in page"),
        input = (type(v) == "string" and v:match("^https://")) and v or "https://",
        input_hint = "https://books.example.com/gzreader/oauth2-callback",
        description = _("The HTTPS address of your copy of GZreader's oauth2-callback page. It must end in /oauth2-callback."),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local u = (dialog:getInputText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
                if not u:match("^https://[^/]+/.*oauth2%-callback$") then
                    UIManager:show(InfoMessage:new{ text = _("The address must start with https:// and end in /oauth2-callback.") })
                    return
                end
                UIManager:close(dialog)
                G_reader_settings:saveSetting("gzreader_sso_redirect", u)
                if touchmenu then touchmenu:updateItems() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Grimmory:showSsoSetup()
    local Phone = require("gzreader_phone")
    local iface = NetworkMgr.getNetworkInterfaceName and NetworkMgr:getNetworkInterfaceName() or nil
    local hint_host = self.store.server and self.store.server:match("^https?://([^/:]+)")
    local ip = Mod.PairServer.localIp(hint_host, iface)
    local origin = ip and T("http://%1:%2", ip, Mod.PairServer.port)
    local uri, relay = Phone.ssoRedirect(self, origin or ("http://<" .. _("this Kindle's IP") .. ">:8642"))
    local text
    if relay then
        text = _("To sign in with SSO from the QR code page, add this redirect URI to Grimmory's client in your identity provider (Authentik, Pocket ID, Authelia, Keycloak…), next to the existing …/oauth2-callback one:")
            .. "\n\n" .. uri .. "\n\n"
            .. _("It's the same for every Kindle, wherever it is. If your Grimmory admin restricted ALLOWED_ORIGINS, add the start of it there too:")
            .. "\n" .. Phone.originOf(uri) .. "\n\n"
            .. _("The Kindle must reach Grimmory and the identity provider (e.g. through Cloudflare), and the phone must be on the Kindle's Wi-Fi (or the Kindle on the phone's hotspot) while signing in.")
    else
        text = _("To sign in with SSO from the QR code page, add this redirect URI to Grimmory's client in your identity provider (Authentik, Pocket ID, Authelia, Keycloak…), next to the existing …/oauth2-callback one:")
            .. "\n\n" .. (origin and uri or _("(connect to Wi-Fi to see it)")) .. "\n\n"
            .. _("Reserve this Kindle's IP address in your router so the address doesn't change. If your Grimmory admin restricted ALLOWED_ORIGINS, add the same address without /oauth2-callback there too.")
    end
    UIManager:show(InfoMessage:new{ text = text })
end

function Grimmory:announceConnected()
    UIManager:show(InfoMessage:new{
        text = T(_("Connected to %1 as %2."), self:serverName(), self.store.username or "") .. "\n\n"
            .. (self:booksOnly() and require("gzreader_bookorbit").note()
                or require("gzreader_servername").fix(_("Reading progress syncs automatically for books you download from Grimmory."))),
    })
end

--- prefill = { server, username } (copied from another GZreader), or the saved ones.
function Grimmory:keyboardLogin(prefill, backend)
    prefill = type(prefill) == "table" and prefill or {}
    backend = backend == "bookorbit" and "bookorbit" or "grimmory"
    local same = backend == self:backend() -- (the saved address and name are that server's)
    local dialog
    dialog = MultiInputDialog:new{
        title = backend == "bookorbit" and _("Connect to BookOrbit") or _("Connect to Grimmory"),
        fields = {
            { text = prefill.server or (same and self.store.server) or "", hint = _("Server, e.g. https://books.example.com") },
            { text = prefill.username or (same and self.store.username) or "",
              hint = backend == "bookorbit" and T(_("%1 sync user name (BookOrbit: Settings → Devices → %1)"), "KOReader") or _("Username") },
            { text = "", hint = backend == "bookorbit" and T(_("%1 sync password"), "KOReader") or _("Password"), text_type = "password" },
        },
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = dialog:getFields()
                UIManager:close(dialog)
                Net.run(function()
                    local msg = InfoMessage:new{ text = _("Connecting…"), timeout = 0 }
                    UIManager:show(msg)
                    UIManager:forceRePaint()
                    local ok, err = self:connect(f[1], f[2], f[3], backend)
                    UIManager:close(msg)
                    if ok then
                        self:announceConnected()
                    else
                        UIManager:show(InfoMessage:new{ text = err, icon = "notice-warning" })
                    end
                end)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Grimmory:confirmDisconnect()
    UIManager:show(ConfirmBox:new{
        text = T(_("Disconnect this Kindle from %1? Downloaded books stay on the Kindle. Progress sync will stop until you connect again."), self:serverName()),
        ok_text = _("Disconnect"),
        ok_callback = function()
            if self.sync then self.sync:onLeave() end
            NetworkMgr:runWhenConnected(function() self.api:logout() end)
            self.api:clearTokens()
            UIManager:show(InfoMessage:new{ text = T(_("Disconnected from %1."), self:serverName()), timeout = 3 })
        end,
    })
end

---------------------------------------------------------------- offline queue

--- Remember a progress update (latest per book) or a reading session to send later.
Grimmory.gone_books = {} -- book ids Grimmory answered "not found" for (this run)

function Grimmory:queue(kind, book_id, body)
    local pending = self.store.pending
    -- (what the book server doesn't take isn't kept to send)
    if not self:serverCan(kind == "progress" and "progress" or "sessions") then return end
    if kind == "progress" and Grimmory.gone_books[tostring(book_id)] then return end
    if kind == "progress" then
        pending.progress[tostring(book_id)] = body
        if Net.usb then pcall(require("gzreader_usbsync").cfiSoon, self, book_id, body) end
    else
        table.insert(pending.sessions, body)
        while #pending.sessions > MAX_QUEUED_SESSIONS do table.remove(pending.sessions, 1) end
    end
    self:saveSoon()
end

function Grimmory:clearQueued(kind, book_id)
    if kind == "progress" then self.store.pending.progress[tostring(book_id)] = nil end
end

--- Send progress and reading sessions queued while offline. In the
--- background (gzreader_async): sending a backlog can take many seconds.
function Grimmory:flushPending()
    if self.flushing or not self.api:isPaired() or not self:serverCan("progress") or not NetworkMgr:isConnected() then return end
    local pending = self.store.pending
    pending.ratings = pending.ratings or {}
    if next(pending.progress) == nil and #pending.sessions == 0 and next(pending.ratings) == nil then return end
    self.flushing = true
    local progress, sessions, ratings = {}, {}, {}
    for book_id, body in pairs(pending.progress) do progress[book_id] = body end
    for book_id, stars in pairs(pending.ratings) do ratings[book_id] = stars end
    for i, body in ipairs(pending.sessions) do
        sessions[i] = body
        -- remembered before sending: if this attempt's reply is lost, the
        -- next one first looks in Grimmory's history instead of re-posting
        body.gz_tries = (body.gz_tries or 0) + 1
    end
    if #sessions > 0 then self:save() end
    require("gzreader_async").run(self.api, function(api)
        local sent, dropped, n_sessions, cfis = {}, {}, 0, {}
        local refused -- (BookOrbit: sync switched off for the KOReader user; everything waits)
        for book_id, body in pairs(progress) do
            -- the exact place (CFI) for the web reader, made here, off the screen's thread
            local fp = body.fileProgress
            if body.gz_xp and body.gz_file and type(fp) == "table" and not fp.positionData then
                local cfi = require("gzreader_sync").cfiInFile(body.gz_file, body.gz_xp)
                if cfi then fp.positionData = cfi; cfis[book_id] = cfi end
            end
            local ok, perr, code = api:putProgress(book_id, body)
            if ok then sent[#sent + 1] = book_id
            elseif perr == "bookorbit_sync_off" or perr == "bookorbit_blocked" then refused = perr; break -- (not the book: kept to send later)
            elseif code == 404 or code == 400 or code == 403 then dropped[#dropped + 1] = book_id -- the book is gone
            else break end -- still offline; try again later
        end
        for _i, body in ipairs(sessions) do
            if refused then break end
            local ok, code
            if (body.gz_tries or 0) > 1 and api:hasSession(body) then
                ok = true -- already saved by an earlier attempt whose reply was lost
                require("gzreader_log").info("reading session already in Grimmory, not sent again", body.bookId, body.startTime)
            else
                local res = { api:postSession(body) }
                ok, code = res[1], res[3]
            end
            if ok or code == 400 or code == 404 then n_sessions = n_sessions + 1 else break end
        end
        local rated = {}
        local Ratings = require("gzreader_ratings")
        for book_id, stars in pairs(ratings) do
            local ok, _, code = api:putRating(book_id, Ratings.toGrimmory(stars))
            if ok or code == 400 or code == 403 or code == 404 then rated[book_id] = ok and "ok" or "dropped" else break end
        end
        return { sent = sent, dropped = dropped, sessions = n_sessions, cfis = cfis, rated = rated, refused = refused }
    end, function(res)
        self.flushing = nil
        if type(res) ~= "table" then return end
        if res.refused then
            -- (said once a run: the positions wait on the Kindle until it's switched back on)
            Log.warn("sync: the positions weren't taken (" .. tostring(res.refused) .. "); kept to send later")
            if not Grimmory.told_refused then
                Grimmory.told_refused = true
                UIManager:show(InfoMessage:new{ icon = "notice-warning", timeout = 8,
                    text = self:describeError(res.refused) .. "\n\n" .. _("Your reading positions wait on this Kindle and are sent once they get through.") })
            end
        end
        for _i, book_id in ipairs(res.sent or {}) do
            local body = progress[book_id]
            -- only clear it if nothing newer was queued meanwhile
            if pending.progress[book_id] == body then pending.progress[book_id] = nil end
            local entry = self.store.downloads[book_id]
            local fp = body and body.fileProgress
            if entry and fp then
                entry.last_pushed_pct = fp.progressPercent
                entry.last_pushed_cfi = (res.cfis or {})[book_id] or fp.positionData
            end
            Log.info("sync push book", book_id, fp and (tostring(fp.progressPercent) .. "%") or "",
                fp and fp.positionHref or "", "ok")
        end
        for _i, book_id in ipairs(res.dropped or {}) do
            if pending.progress[book_id] == progress[book_id] then pending.progress[book_id] = nil end
            -- not in Grimmory (any more): not sent again this run (an audiobook
            -- playing kept sending it, every minute)
            if not Grimmory.gone_books[book_id] then
                Log.info("sync: book", book_id, "isn't in Grimmory; its position stays on the Kindle")
            end
            Grimmory.gone_books[book_id] = true
        end
        for _i = 1, tonumber(res.sessions) or 0 do
            if pending.sessions[1] == sessions[_i] then table.remove(pending.sessions, 1) end
        end
        if (tonumber(res.sessions) or 0) > 0 then
            require("gzreader_grimstats").stale(self)
            require("gzreader_serverrecent").stale(self) -- (Home's recently read on every device)
        end
        for book_id, how in pairs(res.rated or {}) do
            -- only cleared if not changed again meanwhile
            if pending.ratings[book_id] == ratings[book_id] then pending.ratings[book_id] = nil end
            local entry = self.store.downloads[book_id]
            if entry and how == "ok" then entry.rating_synced = ratings[book_id] end
            Log.info("rating sent to Grimmory", book_id, ratings[book_id], "stars", how)
        end
        self:saveSoon()
        -- queued while this was being sent: send that too
        local more = false
        for book_id, body in pairs(pending.progress) do if progress[book_id] ~= body then more = true end end
        if #pending.sessions > (#sessions - (tonumber(res.sessions) or 0)) then more = true end
        for book_id, stars in pairs(pending.ratings) do if ratings[book_id] ~= stars then more = true end end
        if more and #(res.sent or {}) > 0 then UIManager:nextTick(function() self:flushPending() end) end
    end, "flush")
end

function Grimmory:onNetworkConnected()
    -- the request helper (opt-in: a file named gz-request-helper; gzreader_reqhelper.lua)
    pcall(function() require("gzreader_reqhelper").start(self.path) end)
    UIManager:scheduleIn(2, function()
        -- books rated in the file browser (not opened) since GZreader started
        if self.api:isPaired() and self:syncEnabled() and self:serverCan("ratings") and not self._ratings_swept then
            local ok, _, done = pcall(require("gzreader_ratings").sweep, self, 60)
            if ok and done then self._ratings_swept = true end
        end
        self:flushPending()
    end)
    -- auto-download shelf (at most every 30 min)
    UIManager:scheduleIn(6, function() pcall(require("gzreader_shelfsync").run, self) end)
    -- the library index and the library copy on the Kindle, when over 6 hours old (gzreader_libcopy.lua)
    UIManager:scheduleIn(20, function()
        pcall(function()
            if not (self.api:isPaired() and not self.api.offline and NetworkMgr:isConnected()) then return end
            local idx = Index.load(self.store)
            if Index.isStale(idx) and not Index.building then
                Index.build(self, false, function(built) if built then self:libraryUpkeep(built, true) end end)
            elseif idx then
                require("gzreader_libcopy").fetchCovers(self)
            end
        end)
    end)
    -- your shelves: changes made here sent, the shelves kept again (at most every 30 min)
    UIManager:scheduleIn(8, function() pcall(require("gzreader_shelves").sync, self) end)
    -- the device hub, when joined: a check-in (at most every 30 min)
    UIManager:scheduleIn(9, function() pcall(require("gzreader_hub").onNetworkConnected, self) end)
    -- the Immich album's pictures (sleep screen, wallpaper), when used (at most every 6 h)
    UIManager:scheduleIn(12, function() pcall(require("gzreader_immich").onNetworkConnected, self) end)
    -- the calendar, when it's the sleep screen (if its events are over an hour old)
    UIManager:scheduleIn(14, function() pcall(require("gzreader_sleepcalendar").onNetworkConnected, self) end)
    -- BookOrbit: books in the folder that aren't tied to one of its books yet (it does nothing
    -- when every file is tied, or was asked about before and hasn't changed)
    UIManager:scheduleIn(10, function() pcall(self.matchLibraryFiles, self) end)
    -- downloads copied over from another GZreader, still waiting (gzreader_copymore.lua)
    if self.store.copy_pending then UIManager:scheduleIn(16, function() pcall(require("gzreader_copymore").resume, self) end) end
    -- a colour screen: the colour emoji, when not downloaded yet (they aren't in GZreader's packages)
    UIManager:scheduleIn(18, function() pcall(require("gzreader_assets").colourEmojiSoon) end)
end

---------------------------------------------------------------- reader integration

--- Grimmory book id + download entry for an open file, if it came from Grimmory.
function Grimmory:entryForPath(path)
    if not path then return end
    for id, entry in pairs(self.store.downloads) do
        if type(entry) == "table" and entry.path == path then return id, entry end
    end
end

--- The book menu's Add to shelf / Remove from shelf (ZenOS's
--- context_menu_file_dialog.lua, in place of Add to collection; gzreader_shelves.lua).
function Grimmory:shelfButtons(path, on_change)
    local ok, buttons = pcall(function() return require("gzreader_shelves").buttons(self, path, on_change) end)
    if not ok then Log.warn("shelves: book menu:", tostring(buttons)) end
    return ok and buttons or nil
end

--- Add to shelf for several selected books (ZenOS's context_menu.lua).
function Grimmory:shelfAddMany(paths, on_change)
    require("gzreader_shelves").showAdd(self, paths, on_change)
end

function Grimmory:setupReader()
    -- the pen's eraser removes highlights (a Kindle or Kobo with a pen: gzreader_peneraser.lua)
    if not keyboard_kindle then
        pcall(function() require("gzreader_peneraser").install(self.ui) end)
    end
    -- Read aloud (any reflowable book) and the keyboard Reading menu.
    if Mod.Touch.tts() then self.tts = Mod.TTS.Reader:new(self.ui) end
    -- (Flashcards (AI) in the selection menu: gzreader_flashcards.lua)
    pcall(function() require("gzreader_flashcards").register(self, self.ui) end)
    local menu = self.ui.menu
    -- every Kindle: the quick panel (gzreader_panel.lua; More there is the
    -- old Reading menu list)
    if menu then
        local plugin = self
        local orig_show = menu.onShowMenu
        menu.onKeyPressShowMenu = function()
            require("gzreader_panel").show(plugin)
            return true
        end
        menu.onShowMenu = function(m, ...)
            if m._gz_full then return orig_show and orig_show(m, ...) end
            require("gzreader_panel").show(plugin)
            return true
        end
    end
    -- darker text while reading (Kindles, when chosen: gzreader_darktext.lua)
    pcall(function() require("gzreader_darktext").onReading() end)
end

function Grimmory:onKeyPress(key)
    if not (self.ui.document and self.tts and type(key) == "table") then return end
    if key.key == "ShiftSym" then
        self.tts:toggle()
        return true
    end
    -- (the volume rocker: gzreader_audioctl, everywhere)
end

function Grimmory:onAnnotationsModified(items)
    if self.bookmarks then self.bookmarks:onAnnotationsModified(items) end
    if self.annotations then self.annotations:onAnnotationsModified(items) end
end

function Grimmory:showTtsSettings()
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    -- Changes update the label in place: reopening the dialog would put the
    -- 5-way focus back on the first button (Quieter / Slower) every time.
    local function relabel(id, text)
        local btn = dialog and dialog.buttontable and dialog.buttontable:getButtonById(id)
        if not btn then return end
        btn:setText(text, btn.width)
        UIManager:setDirty(dialog, "ui", btn.dimen)
    end
    local function speedText() return T(_("Speed %1"), Mod.TTS.speed()) end
    local function volumeText() return T(_("Volume %1 / %2"), Mod.TTS.volume(), Mod.TTS.volumeMax()) end
    local function setSpeed(v)
        Mod.TTS.setSpeed(math.max(50, math.min(200, v)))
        relabel("speed", speedText())
    end
    local function setVolume(v)
        Mod.TTS.setVolume(v)
        relabel("volume", volumeText())
        Mod.TTS.say("Volume " .. Mod.TTS.volume() .. ".")
    end
    -- Amazon's Bluetooth voice (Scribe and other Bluetooth Kindles): the
    -- volume is the Kindle's Bluetooth volume (1-8, as Amazon's slider), and
    -- there is nothing to find
    local bt = Mod.TTS.hasIvona()
    local buttons = {}
    buttons[#buttons + 1] = {
        { text = _("Quieter"), callback = function() setVolume(Mod.TTS.volume() - 1) end },
        { id = "volume", text = volumeText(), enabled = false },
        { text = _("Louder"), callback = function() setVolume(Mod.TTS.volume() + 1) end },
    }
    buttons[#buttons + 1] = {
        { text = _("Slower"), callback = function() setSpeed(Mod.TTS.speed() - 10) end },
        { id = "speed", text = speedText(), enabled = false },
        { text = _("Faster"), callback = function() setSpeed(Mod.TTS.speed() + 10) end },
    }
    buttons[#buttons + 1] = { { text = bt and _("Test the Kindle voice") or _("Find the Kindle voice (test)"), callback = function()
        UIManager:close(dialog); Mod.TTS.findVoice()
    end } }
    buttons[#buttons + 1] = { { text = _("Close"), callback = function() UIManager:close(dialog) end } }
    dialog = ButtonDialog:new{
        title = bt and _("Read aloud\nThrough Bluetooth headphones or a speaker. In a book, Read aloud in the quick panel starts and stops it. The sentence being read is highlighted and pages turn by themselves.")
            or _("Read aloud\nShift + Sym starts and stops reading. The sentence being read is highlighted and pages turn by themselves."),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

local function nookChange()
    if Device.lcd then pcall(function() require("gzreader_nook").onReaderChange() end) end
end

function Grimmory:onReaderReady()
    -- the first page is drawn next: then the paused background work carries on
    UIManager:scheduleIn(1, function() require("gzreader_async").resume("the book is open", "a book opens") end)
    if not self.ui.document then return end
    nookChange()
    pcall(self.setupReader, self)
    pcall(function() require("gzreader_picturebook").onOpen(self.ui) end)
    -- (a fitted picture book's bars hidden, when that's chosen: once the status bar is set up)
    local ui = self.ui
    UIManager:scheduleIn(0.5, function() pcall(function() require("gzreader_picturebook").autoHideBars(ui) end) end)
    pcall(function() require("gzreader_explain").register(self, self.ui) end) -- (the selection menu's question mark)
    local book_id, entry = self:entryForPath(self.ui.document.file)
    if not book_id then return end
    if not entry.file_id and self.api:isPaired() and NetworkMgr:isConnected() then
        -- the file id wasn't in the list the book was downloaded from: look it up once
        require("gzreader_async").call(self.api, "getBook", { book_id }, function(book)
            local pf = type(book) == "table" and type(book.primaryFile) == "table" and tonumber(book.primaryFile.id)
            if pf then entry.file_id = pf; self:save(); self:writeManifest() end
        end)
    end
    -- (BookOrbit knows a book by its file's fingerprint: worked out once, kept with the download)
    if self.api.koreader_positions and not entry.hash then
        entry.hash = self.api.hashFile(self.ui.document.file)
        if entry.hash then self:save() end
    end
    Log.info("opened Grimmory book", book_id, "file_id", tostring(entry.file_id), "format", tostring(entry.format))
    -- (BookOrbit's story guide for it, when it has one: the quick panel's Story guide)
    pcall(function() require("gzreader_storyguide").check(self, self.ui) end)
    -- (Grimmory's copy replaced since this one was downloaded: offered again, once)
    pcall(function() require("gzreader_newcopy").check(self, self.ui, book_id, entry) end)
    pcall(function() require("gzreader_layout").opened(self.ui.document, entry, book_id) end)
    self.sync = Sync:new(self, self.ui, entry, book_id)
    self.sync:onReady() -- (then openSync, below: a moment after the first page)
    -- (each server's own modules, loaded only for the server signed in to)
    self.bookmarks = require(self.api.koreader_positions and "gzreader_bo_bookmarks" or "gzreader_bookmarks"):new(self.sync)
    -- (BookOrbit's highlights go by its own exchange: gzreader_bo_annotations.lua)
    self.annotations = (self.api.koreader_positions and require("gzreader_bo_annotations") or Mod.Annotations):new(self.sync)
    if self:syncEnabled() and self.api:isPaired() and not Net.connected() then
        -- Wi-Fi only when needed: bring it up quietly to sync this book
        Net.run(function() self:syncOpenBook() end, { quiet = true, reason = "sync on open" })
    end
end

--- A book's sync when it opens (Sync:onReady, a moment after the first
--- page): its place, then queued updates, bookmarks and highlights, all in
--- one background process (Async.together) instead of four at 1, 2, 4 and
--- 6 s, each a fork of GZreader and a secure connection (seconds of a
--- Kindle 3's CPU each, while you turn the first pages).
function Grimmory:openSync(sync, saved)
    if self.sync ~= sync or not self.ui.document then return end
    require("gzreader_async").together(function()
        if self:syncEnabled() then sync:pull(false, saved) end
        self:flushPending()
        if self.bookmarks then pcall(self.bookmarks.reconcile, self.bookmarks) end
        if self.annotations then pcall(self.annotations.run, self.annotations) end
    end)
end

--- Pull position, send queued updates and bookmarks for the open book.
function Grimmory:syncOpenBook()
    if not (self.sync and self.ui.document) then return end
    require("gzreader_async").together(function()
        self:flushPending()
        self.sync:pull(false)
        if self.bookmarks then pcall(self.bookmarks.reconcile, self.bookmarks) end
        if self.annotations then pcall(self.annotations.run, self.annotations) end
    end)
end

function Grimmory:hasPending()
    local p = self.store.pending
    return p and (next(p.progress or {}) ~= nil or #(p.sessions or {}) > 0)
end

function Grimmory:onPageUpdate()
    nookChange()
    if self.sync then self.sync:onPageTurned() end
    if self.tts then self.tts:onManualPageTurn() end
end

function Grimmory:onPosUpdate()
    nookChange()
    if self.sync and self.ui.view and self.ui.view.view_mode ~= "page" then
        -- scroll mode fires this continuously; count roughly a screen per call
        self.sync:onPageTurned()
    end
end

function Grimmory:onGrimmorySyncNow()
    if Net.usb then require("gzreader_usbsync").show(self); return true end
    if not self.sync then
        UIManager:show(InfoMessage:new{ text = require("gzreader_servername").fix(_("This book wasn't downloaded from Grimmory, so it can't be synced.")), timeout = 3 })
        return true
    end
    Net.run(function()
        if not self.sync then return end
        require("gzreader_async").together(function()
            self.sync:push(true)
            self.sync:pull(true)
            if self.bookmarks then pcall(self.bookmarks.reconcile, self.bookmarks) end
            if self.annotations then pcall(self.annotations.run, self.annotations) end
        end)
    end, { reason = "sync now" })
    return true
end

function Grimmory:onNetworkDisconnected()
    pcall(function()
        local Helper = package.loaded["gzreader_reqhelper"]
        if Helper and Helper.endpoint() then Helper.stop() end
    end)
end

function Grimmory:onSuspend()
    pcall(function() require("gzreader_autolight").onSuspend() end) -- (no looks at the sensor while asleep)
    pcall(function() require("gzreader_darktext").onSuspend() end) -- (the screen's own temperature while asleep)
    -- (a voice note being recorded: stopped and kept; the microphone isn't left open asleep)
    local Voice = package.loaded["gzreader_voicenote"]
    if Voice then pcall(Voice.onSuspend) end
    if Grimmory.save_soon or Grimmory.recent_written then pcall(self.saveFull, self) end
    local Music = package.loaded["gzreader_music"]
    if Music then pcall(Music.pauseAll) end
    -- (not loaded: no audiobook was opened this run, nothing to pause)
    local Audiobook = package.loaded["gzreader_audiobook"]
    if type(Audiobook) == "table" and Audiobook.current then
        -- (also one about to start, still asking Grimmory where it was)
        Audiobook.current.pull_gen = (Audiobook.current.pull_gen or 0) + 1
        if Audiobook.current.playing then Audiobook.current:pause() end
    end
    if self.tts then self.tts:stop() end
    if self.sync then self.sync:onLeave() end
    self.suspended_at = os.time()
    pcall(function() require("gzreader_remote").onSuspend() end)
    Net.onSuspend()
    Log.flush()
end

Grimmory.WAKE_SYNC_AFTER = 15 * 60 -- Wi-Fi only when needed: sync on wake after a long sleep

function Grimmory:onResume()
    pcall(function() require("gzreader_autolight").onResume() end) -- (the light set for the room at once)
    pcall(function() require("gzreader_darktext").onResume() end) -- (darker text again, in a book)
    pcall(function() require("gzreader_readsleep").check() end) -- (read aloud's sleep timer, slept through)
    pcall(function() require("gzreader_remote").onResume() end)
    Net.onResume()
    UIManager:scheduleIn(5, function() self:flushPending() end)
    -- the device hub: a check-in on waking when the last is old (gzreader_hub.lua; after Net.adopt at 20 s)
    UIManager:scheduleIn(25, function() pcall(require("gzreader_hub").onWake, self) end)
    if self.sync then
        self.sync:startSession()
        if self:syncEnabled() then
            UIManager:scheduleIn(3, function() if self.sync then self.sync:pull(false) end end)
            local slept = self.suspended_at and os.time() - self.suspended_at or 0
            if slept >= Grimmory.WAKE_SYNC_AFTER and self.api:isPaired() and not Net.connected() then
                -- maybe read elsewhere meanwhile
                UIManager:scheduleIn(4, function()
                    Net.run(function() self:syncOpenBook() end, { quiet = true, reason = "sync on wake" })
                end)
            end
        end
    end
end

function Grimmory:onEndOfBook()
    if self.sync and self:syncEnabled() then
        -- (on the last page the position goes as 100%: Grimmory marks the book Read)
        Log.info("end of book", tostring(self.sync.book_id), self.sync:atEnd() and "sent as 100%" or "not on the last page")
        self.sync:push(true)
    end
end

--- The status bar hidden or shown with a tap: a book with fitted pictures
--- may give them its room (Fit pictures → Bigger when the bars are hidden).
function Grimmory:onReaderFooterVisibilityChange()
    pcall(function() require("gzreader_picturebook").onBarsChanged(self.ui) end)
end

function Grimmory:onCloseDocument()
    -- memory as the book closes, and again once Home is back (gzreader_opentiming.lua)
    pcall(function() require("gzreader_opentiming").closed() end)
    -- (the bars a picture book hid shown again, for the next book)
    pcall(function() require("gzreader_picturebook").restoreBars(self.ui) end)
    nookChange()
    if not keyboard_kindle then
        pcall(function() require("gzreader_peneraser").uninstall() end)
    end
    if self.tts then self.tts:stop(); self.tts = nil end
    self.bookmarks = nil
    pcall(function() require("gzreader_darktext").onClosed() end) -- (the screen's own temperature again)
    -- (the game board's words from the pages just read, when it's on)
    if type(self.store) == "table" and type(self.store.games) == "table" and self.store.games.enabled then
        pcall(function() require("gzreader_gameboard").harvest(self, self.ui) end)
    end
    if self.annotations then
        pcall(self.annotations.onClose, self.annotations)
        self.annotations = nil
    end
    -- (BookOrbit: the pages just read, from KOReader's statistics, a moment after they're saved)
    if self.api.koreader_positions then pcall(function() require("gzreader_bo_stats").later(self) end) end
    -- (a book's narration stops with it: gzreader_narration.lua)
    local Narration = package.loaded["gzreader_narration"]
    if Narration then pcall(Narration.stop, "the book closed") end
    if self.sync then
        self.sync:onLeave(true)
        pcall(self.sync.releaseCfi, self.sync)
        self.sync = nil
    end
    if self.api:isPaired() and self:hasPending() and not Net.connected() then
        -- Wi-Fi only when needed: send where you stopped reading
        UIManager:scheduleIn(1, function()
            Net.run(function() self:flushPending() end, { quiet = true, reason = "sync on close" })
        end)
    end
end

---------------------------------------------------------------- library

--- The Audiobooks tab: the Catalog, open on its Audiobooks page.
function Grimmory:onShowGzAudiobooks(touchmenu)
    if not require("gzreader_touch").player() then
        -- (a Kindle without a speaker, headphone jack or Bluetooth: no Audiobooks page at all)
        closeTouchMenu(touchmenu)
        UIManager:show(InfoMessage:new{ text = require("gzreader_kobo").noAudio() or _("This Kindle has no speaker, headphone jack or Bluetooth, so it can't play audiobooks. The Kindle 2, Keyboard, DX and Touch can, and Kindles with Bluetooth (Scribe, Paperwhite 5 and newer…).") })
        return true
    end
    return self:onShowGrimmoryLibrary(touchmenu, { section = "audiobooks", tab_id = "ct_audiobooks", only = true })
end

function Grimmory:onShowGrimmoryLibrary(touchmenu, opts)
    closeTouchMenu(touchmenu)
    if not self.api:isPaired() and Net.usb then
        -- no copy of the library yet: the first sync brings it
        require("gzreader_usbsync").show(self)
        return true
    end
    -- open at once: lists come from their saved copies while Wi-Fi connects.
    -- Not signed in to Grimmory: it opens all the same (Music and Plex
    -- audiobooks don't need it); the Books and Audiobooks pages say to sign in.
    Mod.Browser:new(self):show(type(opts) == "table" and opts or nil)
    if not Net.connected() then Net.run(function() end, { quiet = true, reason = "Grimmory library" }) end
    return true
end

--- Settings → General → Transfer or reset → Sync through a computer.
function Grimmory:usbSyncItems()
    local Usb = require("gzreader_usbsync")
    return {
        {
            text = _("Sync with computer…"),
            enabled_func = function() return Usb.active() end,
            keep_menu_open = true,
            callback = function() Usb.show(self) end,
        },
        {
            text = _("Sync through a computer"),
            help_text = _("For Kindles without Wi-Fi (Kindle 2, DX), on by itself there: books, audiobooks, music, notes and calendars come from a web page on a computer the Kindle is plugged into, and your reading goes back to Grimmory the same way. GZreader restarts to switch."),
            checked_func = function() return Usb.active() end,
            callback = function()
                Usb.setActive(not Usb.active())
                -- (touch screens: asked on the bar across the top)
                if require("gzreader_noticebar").ask(_("GZreader needs to restart for this"), {
                        { text = _("Restart"), strong = true, callback = function() dispatch("restart") end }, { text = _("Later") } }) then
                    return
                end
                UIManager:show(ConfirmBox:new{
                    text = _("GZreader needs to restart for this. Restart now?"),
                    ok_text = _("Restart"),
                    ok_callback = function() dispatch("restart") end,
                })
            end,
        },
        {
            text = _("Sync queue"),
            enabled_func = function() return #(self.store.usb_queue or {}) > 0 end,
            keep_menu_open = true,
            callback = function() Usb.showQueue(self) end,
        },
    }
end

--- The Calendar tab (ZenOS's tab bar): CalDAV calendars.
function Grimmory:onShowGzCalendar(touchmenu)
    closeTouchMenu(touchmenu)
    require("gzreader_calendar").show(self)
    return true
end

--- Settings → Accounts and services → Calendar.
function Grimmory:calendarSettingsItems()
    return require("gzreader_hub").markManaged(self, "calendar", require("gzreader_calendar").settingsItems(self))
end

--- Settings → Accounts and services → Photos: the album for the sleep screen and the wallpaper.
function Grimmory:immichSettingsItems()
    return require("gzreader_hub").markManaged(self, "photos", require("gzreader_immichsettings").items(self))
end

--- Settings → Notes (ZenOS settings): connection, storage, synced tags, limits.
function Grimmory:notesSettingsItems()
    return require("gzreader_hub").markManaged(self, "notes", require("gzreader_notesettings").items(self))
end

--- The Notes tab (ZenOS's tab bar): Memos notes as sticky notes.
function Grimmory:onShowGzNotes(touchmenu)
    closeTouchMenu(touchmenu)
    require("gzreader_notes").show(self)
    return true
end

--- The GZreader folder: downloads go straight in, and it's KOReader's home
--- folder (the "Downloaded" tab). Created on first use and remembered.
Grimmory.FOLDER = "GZreader"

function Grimmory:libraryDir()
    -- GZreader in its own folder (GZreader/app): the books are GZreader/books (gzreader_places)
    local books = require("gzreader_places").books(nil)
    if books then
        if self.store.library_dir ~= books then self.store.library_dir = books end
        return books
    end
    local dir = self.store.library_dir
    if not dir then
        local home = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
        local previous = home .. "/" .. Grimmory.FOLDER -- kept after an update wiped the settings
        if lfs.attributes(previous, "mode") == "directory" then
            dir = previous
        else
            dir = (Device.home_dir or home) .. "/" .. Grimmory.FOLDER
        end
        self.store.library_dir = dir
        self:save()
        Log.info("library folder:", dir)
    end
    if lfs.attributes(dir, "mode") ~= "directory" then util.makePath(dir) end
    return dir
end
Grimmory.downloadDir = Grimmory.libraryDir


--- Make the GZreader folder KOReader's home folder (no prompt).
function Grimmory:useLibraryAsHome()
    local dir = self:libraryDir()
    if G_reader_settings:readSetting("home_dir") ~= dir then
        G_reader_settings:saveSetting("home_dir", dir)
        Log.info("home folder set to", dir)
    end
    if G_reader_settings:readSetting("collate") == nil then
        -- same sort default ZenOS's folder page applied: most recently opened first
        G_reader_settings:saveSetting("collate", "access")
        G_reader_settings:saveSetting("collate_mixed", true)
    end
    self.store.home_is_library = true
    self:save()
    -- show it now; looked up later because during startup the file manager
    -- isn't registered yet
    UIManager:nextTick(function()
        local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fm = ok and FileManager.instance
        if fm and fm.file_chooser and fm.file_chooser.goHome then
            pcall(fm.file_chooser.goHome, fm.file_chooser)
        end
    end)
    return dir
end

---------------------------------------------------------------- downloads list backup

-- The list of downloaded Grimmory books also lives in the books folder
-- (hidden file), so replacing the koreader folder (and its settings) on an
-- update doesn't forget which local files are Grimmory books.
local MANIFEST = ".gzreader-library.json"

function Grimmory:writeManifest()
    local dir = self.store.library_dir
    if not dir then return end
    local list = {}
    for id, e in pairs(self.store.downloads) do
        if type(e) == "table" and e.path then
            list[#list + 1] = { id = id, file = e.path:match("[^/]+$"), title = e.title,
                format = e.format, file_id = e.file_id, last_pushed_pct = e.last_pushed_pct }
        end
    end
    local f = io.open(dir .. "/" .. MANIFEST, "wb")
    if f then f:write(JSON.encode({ version = 1, backend = self:backend(), books = list })); f:close() end
end

--- Merge the backup list into the settings (after an update wiped them).
function Grimmory:restoreFromManifest()
    local dir = self.store.library_dir
    local f = dir and io.open(dir .. "/" .. MANIFEST, "rb")
    if not f then return 0 end
    local ok, data = pcall(JSON.decode, f:read("*a"))
    f:close()
    local restored = 0
    -- (a list from the other book server isn't this one's: its ids are other books here)
    if ok and type(data) == "table" and type(data.books) == "table"
        and (type(data.backend) == "string" and data.backend or "grimmory") == self:backend() then
        for _, b in ipairs(data.books) do
            local id = b.id and tostring(b.id)
            local path = type(b.file) == "string" and (dir .. "/" .. b.file)
            if id and path and not self.store.downloads[id] and lfs.attributes(path, "mode") == "file" then
                self.store.downloads[id] = { path = path, title = b.title, format = b.format,
                    file_id = tonumber(b.file_id), last_pushed_pct = tonumber(b.last_pushed_pct) }
                restored = restored + 1
            end
        end
    end
    if restored > 0 then
        Log.info("restored", restored, "downloaded books from", MANIFEST)
        self:save()
    end
    return restored
end

--- Link books in the GZreader folder to Grimmory's and give them their
--- subtitles: when the index or the folder changed since it was last done
--- (it ran 8 s after every book closed: KOReader starts the plugin again
--- then; on a big library that was seconds of work each time).
function Grimmory:libraryUpkeep(index, force)
    local dir = self.store.library_dir
    local sig = tostring(index and index.built_at) .. "|" .. tostring(dir and lfs.attributes(dir, "modification"))
    if not force and Grimmory.upkeep_sig == sig then return end
    Grimmory.upkeep_sig = sig
    pcall(self.relinkLibrary, self, index)
    pcall(self.matchLibraryFiles, self, index)
    pcall(require("gzreader_titles").backfill, self)
end

--- BookOrbit: books in the GZreader folder that aren't tied to one of its books yet
--- (downloaded from Grimmory before the switch, or copied over USB) are matched by
--- their file's fingerprint: BookOrbit says which of them it has (matchCheck), and
--- those become its downloads (the Catalog's mark, progress sync). In the background.
function Grimmory:matchLibraryFiles(index)
    local dir = self.store.library_dir
    if not dir or type(self.api.matchCheck) ~= "function" or not self.api:isPaired() or self.matching then return end
    if not NetworkMgr:isConnected() then return end
    local linked = {}
    for _id, e in pairs(self.store.downloads) do if type(e) == "table" and e.path then linked[e.path] = true end end
    local tried = self.store.bookorbit_unmatched or {}
    local oks, sent = pcall(function() return require("gzreader_bo_upload").sent(self) end)
    if not oks or type(sent) ~= "table" then sent = {} end
    local paths = {}
    for name in lfs.dir(dir) do
        local path = dir .. "/" .. name
        local ext = name:match("%.([%w]+)$")
        if ext and self.api.READABLE_EXT and self.api.READABLE_EXT[ext:lower()] and not linked[path] and name:sub(1, 1) ~= "."
            and lfs.attributes(path, "mode") == "file" then
            -- (asked before and not BookOrbit's: again only when the file changed)
            local stamp = tostring(lfs.attributes(path, "size")) .. ":" .. tostring(lfs.attributes(path, "modification"))
            -- (uploaded to BookOrbit's Library Dock: asked again until it's filed there, gzreader_bo_upload.lua)
            if tried[name] ~= stamp or sent[name] then paths[#paths + 1] = { path = path, name = name, stamp = stamp } end
        end
        if #paths >= 400 then break end
    end
    if #paths == 0 then return end
    self.matching = true
    local titles = {}
    for _name, info in pairs(type(index) == "table" and type(index.files) == "table" and index.files or {}) do
        titles[tostring(info[1])] = info[4]
    end
    require("gzreader_async").run(self.api, function(api)
        local hashes, by_hash = {}, {}
        for _i, f in ipairs(paths) do
            f.hash = api.hashFile(f.path)
            if f.hash and not by_hash[f.hash] then hashes[#hashes + 1] = f.hash; by_hash[f.hash] = true end
        end
        if #hashes == 0 then return { files = paths, matches = {} } end
        local matches, err = api:matchCheck(hashes)
        if not matches then return nil, err end
        return { files = paths, matches = matches }
    end, function(res, err)
        self.matching = nil
        if type(res) ~= "table" then
            Log.info("BookOrbit: matching the books on this Kindle failed:", tostring(err))
            return
        end
        local n_linked = 0
        self.store.bookorbit_unmatched = self.store.bookorbit_unmatched or {}
        for _i, f in ipairs(res.files) do
            local m = f.hash and res.matches[f.hash]
            local id = type(m) == "table" and m.book_id and tostring(m.book_id)
            if id and not self.store.downloads[id] and lfs.attributes(f.path, "mode") == "file" then
                self.store.downloads[id] = { path = f.path, title = titles[id] or f.name:gsub("%.[%w]+$", ""),
                    format = (f.name:match("%.([%w]+)$") or ""):upper(), file_id = tonumber(m.file_id), hash = f.hash }
                self.store.bookorbit_unmatched[f.name] = nil
                if type(self.store.bookorbit_sent) == "table" then self.store.bookorbit_sent[f.name] = nil end
                n_linked = n_linked + 1
            elseif not id then
                self.store.bookorbit_unmatched[f.name] = f.stamp
            end
        end
        Log.info("BookOrbit: matched", n_linked, "of", #res.files, "books on this Kindle by their files (the rest aren't in BookOrbit as the same file)")
        self:save()
        if n_linked > 0 then
            self:writeManifest()
            pcall(self.refreshDownloadsTab, self)
        end
    end, "match books")
end

--- Match books in the folder that aren't linked yet to Grimmory books by
--- file name, using the library index. Returns the number linked.
function Grimmory:relinkLibrary(index)
    local dir = self.store.library_dir
    if not dir or not index or type(index.files) ~= "table" then return 0 end
    local linked_paths = {}
    for _, e in pairs(self.store.downloads) do if type(e) == "table" and e.path then linked_paths[e.path] = true end end
    local by_safe_name = {}
    -- (the folder's file system, read once: getSafeFilename read /proc/mounts
    -- again for every book in the library)
    local orig_fstype = util.getFilesystemType
    if orig_fstype then
        local fstype = orig_fstype(dir)
        util.getFilesystemType = function(p) if p == dir then return fstype end return orig_fstype(p) end
    end
    local ok_names, err_names = pcall(function()
        for name, info in pairs(index.files) do
            by_safe_name[util.getSafeFilename(name, dir)] = info
            by_safe_name[name] = info
        end
    end)
    util.getFilesystemType = orig_fstype
    if not ok_names then Log.warn("relink: file names:", tostring(err_names)) end
    local linked = 0
    for name in lfs.dir(dir) do
        local path = dir .. "/" .. name
        local info = by_safe_name[name]
        if info and not linked_paths[path] and lfs.attributes(path, "mode") == "file" then
            local id = tostring(info[1])
            if not self.store.downloads[id] then
                self.store.downloads[id] = { path = path, title = info[4], format = info[3], file_id = tonumber(info[2]) }
                linked = linked + 1
            end
        end
    end
    if linked > 0 then
        Log.info("relinked", linked, "books already on the Kindle")
        self:save()
        self:writeManifest()
    end
    return linked
end

function Grimmory:localPathFor(book_id)
    local entry = book_id and self.store.downloads[tostring(book_id)]
    if type(entry) == "table" and entry.path and lfs.attributes(entry.path, "mode") == "file" then
        return entry.path
    end
end

--- opts.no_open: download only (the book page's Download): in the
--- background, a note when it's done.
function Grimmory:downloadAndOpen(book, menu, opts)
    opts = opts or {}
    if Net.usb then
        -- no Wi-Fi: into the sync queue; the next sync with the computer brings it
        return require("gzreader_usbsync").queuedMessage(self, book)
    end
    if not opts.gz_net and not Net.connected() then
        -- (the book's page opens from what's saved on the Kindle, so Wi-Fi may
        -- be off: the download failed at once with "temporary failure in name
        -- resolution" until 1.27.0)
        local again = {}
        for k, v in pairs(opts) do again[k] = v end
        again.gz_net = true
        return Net.run(function() self:downloadAndOpen(book, menu, again) end, { reason = "downloading a book" })
    end
    -- BookOrbit: a narrated book asks with or without its narration (and the sizes) first
    if self:backend() == "bookorbit" and not opts.gz_asked and not book.gz_variant and (menu or opts.no_open) then
        local again = {}
        for k, v in pairs(opts) do again[k] = v end
        again.gz_asked = true
        return require("gzreader_narratedopen").chooseDownload(self, book, function(b) self:downloadAndOpen(b, menu, again) end)
    end
    if opts.no_open then
        local quiet = {}
        for k, v in pairs(book) do quiet[k] = v end
        quiet.gz_quiet = true
        book = quiet
    end
    local dir = self:downloadDir()
    local name = type(book.primaryFileName) == "string" and book.primaryFileName:match("[^/\\]+$") or nil
    if not name or name == "" then
        local ext = (type(book.primaryFileType) == "string" and book.primaryFileType:lower() or "epub")
        if ext == "cbx" then ext = "cbz" end
        name = (book.title or ("book-" .. tostring(book.id))) .. "." .. ext
    end
    name = util.getSafeFilename(name, dir)
    local path = dir .. "/" .. name
    -- (a copy replacing the one on the Kindle, at its own place: gzreader_narratedopen.lua's Download with narration)
    if type(opts.gz_path) == "string" then path = opts.gz_path end
    local title = type(book.title) == "string" and book.title or name
    -- (a touch screen says so in the bar across the top: gzreader_downloadbanner.lua)
    local okbar, bar_on = pcall(function() return require("gzreader_downloadbanner").on() end)
    if book.gz_quiet and not Mod.Download.active and not (okbar and bar_on) then
        UIManager:show(InfoMessage:new{ text = T(_("Downloading “%1”…"), title), timeout = 2 })
    end
    Mod.Download.start(self, book, path, function(ok, err, watching, info)
        info = info or {}
        if not ok then
            if err ~= "cancelled" then
                if info.queued then
                    UIManager:show(InfoMessage:new{ text = T(_("“%1” couldn't be downloaded: %2"), title, tostring(err)), timeout = 5 })
                else
                    self:showError(err)
                end
            end
            return
        end
        local entry = {
            path = path,
            title = title,
            -- (the spine shows them when the file has none: gzreader_shelfview.lua)
            authors = type(book.authors) == "table" and #book.authors > 0 and table.concat(book.authors, "\n") or nil,
            subtitle = info.subtitle,
            format = type(book.primaryFileType) == "string" and book.primaryFileType or nil,
            file_id = tonumber(book.primaryFileId),
            -- (an issue of the magazine library: on its side on the shelves)
            magazine = require("gzreader_magazines").mark(self, book),
        }
        -- Grimmory's progress, for the book's first opening without Wi-Fi
        -- (gzreader_sync.lua: Sync:onReady)
        entry.grimmory_progress = Sync.progressOf(book)
        if self.api.koreader_positions then entry.hash = self.api.hashFile(path) end
        self.store.downloads[tostring(book.id)] = entry
        self:save()
        self:writeManifest()
        -- the Downloads tab, if it's what's on screen: the new book in it
        pcall(self.refreshDownloadsTab, self)
        if book.gz_quiet then
            -- (downloaded for later: a picture book is fitted before it's first opened)
            pcall(function() require("gzreader_picturebook").prepare(path) end)
        end
        if book.gz_quiet and Net.connected() then
            -- (downloaded for later: Grimmory's latest, while Wi-Fi is on)
            local key = tostring(book.id)
            require("gzreader_async").run(self.api, function(api) return api:getBook(book.id) end, function(full)
                local p = Sync.progressOf(full)
                if p and self.store.downloads[key] == entry and not (self.sync and self.sync.book_id == key) then
                    entry.grimmory_progress = p
                    self:save()
                end
                -- (and which of your shelves it's on: gzreader_shelves.lua)
                if self.store.downloads[key] == entry then
                    pcall(function() require("gzreader_shelves").remember(self, key, full) end)
                end
            end, "download progress", { nice = true })
        end
        pcall(function() require("gzreader_coverwarm").schedule(self, 15) end)
        local Titles = require("gzreader_titles")
        local sub = info.subtitle or Titles.subtitle(self, book.id)
        if sub then
            entry.subtitle = sub
            local okA, did = pcall(Titles.apply, path, title, sub, type(book.authors) == "table" and table.concat(book.authors, "\n") or nil)
            if okA and did then
                UIManager:broadcastEvent(Event:new("BookMetadataChanged"))
            end
        end
        local shown = Titles.full(title, sub)
        -- (asked for by the caller: what to do with it now it's here, gzreader_narratedopen.lua)
        if type(opts.gz_after) == "function" then return opts.gz_after(path) end
        -- (a touch screen: the bar across the top says it's here, with Open, in place of a window)
        if info.bar then
            local okr, said = pcall(function()
                return require("gzreader_downloadbanner").ready(shown, function() self:openBook(path, menu) end, info.left)
            end)
            if okr and said then return end
        end
        if book.gz_quiet and not watching then
            UIManager:show(InfoMessage:new{ text = (info.left or 0) > 0
                and T(_("Downloaded “%1”. %2 more in the queue."), shown, info.left)
                or T(_("Downloaded “%1”."), shown), timeout = 3 })
        elseif watching then
            self:openBook(path, menu)
        elseif info.queued or (info.left or 0) > 0 then
            UIManager:show(InfoMessage:new{
                text = (info.left or 0) > 0 and T(_("Downloaded “%1”. %2 more in the queue."), shown, info.left)
                    or T(_("Downloaded “%1”. The download queue is done."), shown),
                timeout = 4 })
        else
            UIManager:show(ConfirmBox:new{
                text = T(_("“%1” has finished downloading. Open it now?"), shown),
                ok_text = _("Open"),
                cancel_text = _("Later"),
                ok_callback = function() self:openBook(path, menu) end,
            })
        end
    end)
end

--- Is the Downloads tab (the file manager in the GZreader folder) what's on
--- screen? Not under Home, the Grimmory tab, a book or another full-screen
--- page; a message box over it doesn't count.
function Grimmory:downloadsTabShowing()
    local FM = require("apps/filemanager/filemanager")
    local fm = FM.instance
    local fc = fm and fm.file_chooser
    if not (fc and fc.path and not fm.invisible and not fm.tearing_down) then return false end
    local dir = self.store.library_dir
    if not dir or fc.path:gsub("/+$", "") ~= dir:gsub("/+$", "") then return false end
    local stack = UIManager._window_stack or {}
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w == fm then return true end
        if w and (w.covers_fullscreen or w._gz_navbar_tab_id) then return false end
    end
    return false
end

--- A book was downloaded: if the Downloads tab is on screen, show it again
--- with the book in it (before, it showed up only after leaving the tab).
function Grimmory:refreshDownloadsTab()
    if not self:downloadsTabShowing() then return false end
    local fc = require("apps/filemanager/filemanager").instance.file_chooser
    fc:refreshPath()
    Log.info("Downloads tab refreshed: a new book")
    return true
end

--- Downloads from before 1.22.4: ask Grimmory for their authors (in the
--- background, while Wi-Fi is on anyway; 40 at a time; each book once).
function Grimmory:backfillAuthors()
    if self.backfilling or not self.api:isPaired() or self:booksOnly() or not Net.connected() then return end
    local ids = {}
    for id, e in pairs(self.store.downloads or {}) do
        if type(e) == "table" and e.authors == nil and not e.authors_asked and tonumber(id) then
            ids[#ids + 1] = id
            if #ids >= 40 then break end
        end
    end
    if #ids == 0 then return end
    self.backfilling = true
    local api = self.api
    require("gzreader_async").run(api, function()
        local got = {}
        for _i, id in ipairs(ids) do
            local d = api:getBookDetail(id)
            if type(d) == "table" and type(d.authors) == "table" then got[id] = table.concat(d.authors, "\n") end
        end
        return got
    end, function(got)
        self.backfilling = nil
        if type(got) ~= "table" then return end
        for _i, id in ipairs(ids) do
            local e = self.store.downloads[id]
            if type(e) == "table" then
                e.authors_asked = true
                if got[id] and got[id] ~= "" then e.authors = got[id] end
            end
        end
        self:save()
        Log.info("authors for", #ids, "downloaded books asked from Grimmory")
        pcall(function()
            local FM = require("apps/filemanager/filemanager")
            local fc = FM.instance and FM.instance.file_chooser
            if fc then fc:refreshPath() end
        end)
    end, "authors")
end

function Grimmory:openBook(path, menu)
    if menu then UIManager:close(menu) end
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI.instance then
        ReaderUI.instance:switchDocument(path)
    else
        ReaderUI:showReader(path)
    end
end

return Grimmory
