--[[--
Keyboard-friendly Grimmory library browser built on KOReader's Menu widget
(covers in book lists: gzreader_covermenu.lua).

Big libraries: a book list keeps at most MAX_PAGES pages of Grimmory's
results in memory ("Load more" drops the earliest, "Earlier books" brings
them back), and keeps only the fields GZreader uses of each book.
]]

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local PAGE_SIZE = 25
local Index = require("gzreader_index")

local Browser = {
    MAX_PAGES = 8, -- pages of a book list kept (8 x 25 = 200 books)
}
Browser.__index = Browser

-- what GZreader uses of a book (Grimmory sends ~40 fields: ratings, tags…)
local BOOK_FIELDS = { "id", "title", "authors", "primaryFileType", "primaryFileName", "primaryFileId", "formats", "gz_narrated",
    "fileSizeKb", "readProgress", "seriesName", "seriesNumber", "coverUpdatedOn", "libraryId", "isPhysical", "personalRating",
    "lastReadTime", "readStatus" } -- (the last two: the Library says "Read" and when under a cover)
local function slim(book)
    local out = {}
    for _i, k in ipairs(BOOK_FIELDS) do out[k] = book[k] end
    return out
end

function Browser:new(plugin)
    -- (the library copy on the Kindle answers what it can: gzreader_libcopy.lua)
    local ok, api = pcall(function() return require("gzreader_libcopy").browsing(plugin) end)
    return setmetatable({ plugin = plugin, api = ok and api or plugin.api }, self)
end

local function busy(text)
    local msg = InfoMessage:new{ text = text, timeout = 0 }
    UIManager:show(msg)
    UIManager:forceRePaint()
    return msg
end

local function isReadable(book)
    local t = type(book.primaryFileType) == "string" and book.primaryFileType:upper() or ""
    return book.isPhysical ~= true and t ~= "" and t ~= "AUDIOBOOK"
end

local function seriesNumber(n)
    n = tonumber(n)
    if not n then return nil end
    return n == math.floor(n) and tostring(math.floor(n)) or tostring(n)
end

function Browser:bookItem(book, with_series_number)
    book = slim(book)
    local authors = type(book.authors) == "table" and table.concat(book.authors, ", ") or ""
    local title = require("gzreader_titles").forBook(self.plugin, book) or _("Untitled")
    local num = with_series_number and seriesNumber(book.seriesNumber)
    if num then title = "#" .. num .. "  " .. title end
    local local_path = self.plugin:localPathFor(book.id)
    local fmt = type(book.primaryFileType) == "string" and book.primaryFileType or ""
    -- (every format the book comes in, an EPUB with its own narration named as such: gzreader_library.lua)
    local okf, all = pcall(function()
        local Lib = require("gzreader_library")
        return Lib.formatsText(book, Lib.narratedKnown(self.plugin, book))
    end)
    if okf and all and all ~= "" then fmt = all end
    local progress = tonumber(book.readProgress)
    local tag = fmt
    if progress and progress > 0 then
        tag = T("%1 · %2%", tag, math.floor(progress + 0.5))
    end
    if local_path then
        tag = tag .. " · " .. _("on Kindle")
    elseif require("gzreader_download").isQueued(book.id) then
        tag = tag .. " · " .. _("queued")
    end
    return {
        text = authors ~= "" and (title .. " — " .. authors) or title,
        gz_title = title, -- the cover views show title and authors on their own lines
        mandatory = tag,
        book = book,
        callback = function() self:onBook(book) end,
    }
end

--- The Catalog tab (gzreader_catalog.lua): its pages are Books, Audiobooks
--- and Music; `opts.section` opens on another than Books, `opts.tab_id`
--- underlines another tab (the Audiobooks tab: ct_audiobooks).
function Browser:show(opts)
    local tab_id = opts and opts.tab_id or Browser.TAB_ID
    -- the Notes or Calendar tab, if it's open underneath (ZenOS opens action tabs on top)
    pcall(function() require("gzreader_tabs").closeOthers(tab_id) end)
    Browser.current = self
    local Catalog = require("gzreader_catalog")
    -- (over a book: full screen, no tab bar: gzreader_tabs.lua's Tabs.frame)
    local over_name, nav_id = require("gzreader_tabs").frame(tab_id)
    local section = opts and opts.section
    self.section = (section and Catalog.step(self:sections(), section, 0)) or "books"
    -- (the Audiobooks tab: that page alone, nothing to turn to)
    self.only = opts and opts.only and self.section or nil
    -- Home as a widget board: this tab is the Library (gzreader_library.lua). Its list is the tab's
    -- first one: the Catalog's page (a bookshop in the Bookshelf view) is never under it
    local okl, Lib = pcall(require, "gzreader_library")
    self.library_root = okl and self.section == "books" and not (opts and (opts.section or opts.only)) and Lib.enabled() or nil
    local first_items
    if self.library_root then
        first_items = { { text = _("Loading…"), select_enabled = false }, gz_library = true, gz_waiting = true }
        -- (a list asked for as the tab opens: shown over the Library's books when they come)
        if Browser.gz_open_after then self.gz_open_after, Browser.gz_open_after = Browser.gz_open_after, nil end
    end
    -- (one page alone, or the Library: no strip, so no empty line under the title)
    local subtitle = Catalog.titleSubtitle(self:sections())
    if self.library_root then subtitle = false end
    self.menu = Menu:new{
        title = self.library_root and _("Library") or Catalog.title(self.section),
        subtitle = subtitle,
        item_table = first_items or self:rootItems(),
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        -- ZenOS: show its tab bar with the Catalog (or Audiobooks) tab underlined
        name = over_name, _gz_navbar_tab_id = nav_id,
    }
    self.menu._gz_navbar_tab_id = tab_id
    self.menu._gz_library_mode = self.library_root
    -- ZenOS's status bar (clock, battery, Wi-Fi) in the title, like other tabs
    pcall(self.decorate, self, self.library_root and _("Library") or Catalog.title(self.section))
    -- the pages: the strip under the title, turning at a page's ends
    pcall(Catalog.apply, self)
    -- book lists with covers (Menu → Display, as in Downloads)
    pcall(function() require("gzreader_covermenu").apply(self.menu, self.plugin) end)
    -- the first page as a bookshop in the Bookshelf view (gzreader_bookshop.lua)
    pcall(function() require("gzreader_bookshop").apply(self) end)
    -- menu lists (Plex's sign-in on the Music page): ZenOS rows (gzreader_rows.lua)
    pcall(function() require("gzreader_rows").apply(self.menu) end)
    -- the selection stays where it is when the page is drawn again (keys)
    pcall(function() require("gzreader_focus").apply(self.menu, require("device"):hasDPad()) end)
    local orig_switch = self.menu.switchItemTable
    self.menu.switchItemTable = function(m, title, items, ...)
        -- (back to the page after something that changes it, e.g. the Plex
        -- card's list: the page made again)
        if self._refresh_root and type(items) == "table" and items.gz_catalog and #(m.item_table_stack or {}) == 0 then
            self._refresh_root = nil
            local ok, fresh = pcall(self.rootItems, self)
            if ok and type(fresh) == "table" then items = fresh end
        end
        -- The Library tab (Home as a widget board): what opens over the Library (Browse's lists, a
        -- search, an author's books) is shown in the Library's own look, as covers or a list under
        -- its row of keys (gzreader_covermenu.lua draws a gz_library list that way)
        -- (the Library tab: the list's name for its Browse key, known before the row is drawn)
        if self.library_root and title then m._gz_status_title = title end
        if Browser.librarySub(self, m, items) then
            items.gz_library, items.gz_library_sub = true, true
            items.gz_list_title = title or items.gz_list_title
            -- (in the order the row's keys say, with what's shown as they say: All books, a format)
            local okl2, Lib2 = pcall(require, "gzreader_library")
            if okl2 then
                local oka, arranged = pcall(Lib2.arrange, self, items)
                if oka and type(arranged) == "table" then items = arranged end
            end
        end
        local r = orig_switch(m, title, items, ...)
        if title then pcall(self.decorate, self, title) end
        return r
    end
    -- the Music page: a download's progress line kept current (as in the Music tab)
    self.menu.onGzMusicDownload = function(m, st)
        if self.section ~= "music" then return end
        local ok, Tab = pcall(require, "gzreader_musictab")
        if ok and Tab.updateProgress(m.item_table, st) then m:updateItems(m.selected and m.selected.y or nil, true) end
    end
    -- Wi-Fi only when needed: keep it up while the browser is open
    local Net = require("gzreader_net")
    local net_key = "browser-" .. tostring(self)
    Net.hold(net_key)
    local orig_close = self.menu.onCloseWidget
    self.menu.onCloseWidget = function(m, ...)
        self.closed = true
        Net.release(net_key)
        if self.music_tab then self.music_tab.closed = true end
        if self.music_key then
            local Music = package.loaded["gzreader_music"]
            if Music and Music.listeners then Music.listeners[self.music_key] = nil end
        end
        pcall(function() require("common/clock_timer").unbind(m) end)
        if orig_close then return orig_close(m, ...) end
    end
    -- GZreader: Alt + Q, W, E, R, T… (the Kindle Keyboard's 1-9) switch the
    -- bottom tabs, also from here. Plain letters stay the menu's item
    -- shortcuts (Q, W, E, R, T, Y, U, I, …).
    local digits = { "1", "2", "3", "4", "5", "6", "7", "8", "9" }
    local row = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O" }
    self.menu.key_events = self.menu.key_events or {}
    self.menu.key_events.GzTabKey = { { digits }, { "Alt", digits }, { "Alt", row } }

    self.menu.onGzTabKey = function(menu, _args, key)
        UIManager:close(menu)
        UIManager:nextTick(function()
            local FileManager = require("apps/filemanager/filemanager")
            local fc = FileManager.instance and FileManager.instance.file_chooser
            if fc and fc.onKeyPress then fc:onKeyPress(key) end
        end)
        return true
    end
    UIManager:show(self.menu)
    if self.library_root then
        local okd, err = pcall(Lib.open, self)
        if not okd then require("gzreader_log").warn("library:", tostring(err)) end
    end
end

Browser.TAB_ID = "ct_grimmory"

--- Put ZenOS's status row (clock, battery, Wi-Fi, downloads) in the title
--- bar with `title` as its label, and a back arrow inside a sub-list.
function Browser:decorate(title)
    local menu = self.menu
    -- ZenOS: __ZEN_UI_PLUGIN is only set while ZenOS sets itself up, so
    -- after that the file manager's reference is the one to use (1.5.2: the
    -- status row never showed and the title kept KOReader's close button).
    local FileManager = require("apps/filemanager/filemanager")
    local zen = (FileManager.instance and FileManager.instance.zenos) or rawget(_G, "__ZEN_UI_PLUGIN")
    if not (menu and menu.title_bar and zen) then return end
    local SharedState = require("common/shared_state")
    local createStatusRow = SharedState.get(zen, "createStatusRow")
    if type(createStatusRow) ~= "function" then return end -- status bar off
    local StandalonePage = require("modules/filebrowser/patches/standalone_page")
    local nested = #(menu.item_table_stack or {}) > 0
    -- (the Library tab: what Browse opens stays in the Library, under its own name and row of
    -- keys, with no ‹: the Browse key says which list it is and goes back)
    local label = title
    if self.library_root then label, nested = _("Library"), false end
    StandalonePage.apply_status_row(menu, {
        createStatusRow = createStatusRow,
        createStatusRowCustomBack = SharedState.get(zen, "createStatusRowCustomBack"),
        repaintTitleBar = SharedState.get(zen, "repaintTitleBar"),
        label = label,
        -- (Menu:onClose goes back one list; KOReader's Menu has no onReturn:
        -- 1.12.2 and older crashed here on touch Kindles)
        back_callback = nested and function() menu:onClose() end or nil,
    })
    menu._gz_status_title = title
end

--- The page showing (Books, Audiobooks or Music): its first list.
function Browser:rootItems()
    local section = self.section or "books"
    local items
    -- (Browser.x(self): tests call this on a plain table)
    if section == "audiobooks" then items = Browser.audiobookItems(self)
    elseif section == "music" then items = Browser.musicItems(self)
    elseif section == "magazines" then items = Browser.magazineItems(self)
    elseif section == "requests" then items = Browser.requestItems(self)
    else items = Browser.bookItems(self) end
    items.gz_catalog = section
    return items
end

--- The pages this Catalog turns through (one when opened on a page alone).
function Browser:sections()
    if self.only then return { self.only } end
    return require("gzreader_catalog").sections(nil, require("gzreader_magazines").get(self.plugin) ~= nil,
        Browser.hasRequests(self))
end

--- Turn to the page `dir` (+1, -1) from this one: false at an end.
function Browser:turnSection(dir)
    local Catalog = require("gzreader_catalog")
    local to = Catalog.step(self:sections(), self.section or "books", dir)
    if not to or not self.menu then return false end
    self:openSection(to)
    return true
end

--- Show page `id`'s first list (the title says which).
function Browser:openSection(id)
    self.section = id
    local m = self.menu
    m._gz_shop_last = nil
    m.item_table_stack = {}
    m:switchItemTable(require("gzreader_catalog").title(id), self:rootItems())
end

--- Signed in to Grimmory? (Browser.x(self): tests call these on a plain table.)
function Browser:signedIn()
    local api = self.api or (self.plugin and self.plugin.api)
    return type(api) == "table" and type(api.isPaired) == "function" and api:isPaired() == true
end

--- The server's name for a card: its host.
local function hostOf(server)
    return type(server) == "string" and (server:gsub("^https?://", ""):gsub("/+$", "")) or "?"
end

--- The book server's name, as shown: "Grimmory", or "BookOrbit" when signed in to that.
function Browser.serverName(self)
    local p = type(self) == "table" and self.plugin
    return type(p) == "table" and type(p.serverName) == "function" and p:serverName() or "Grimmory"
end

--- The Grimmory card (last in the Books and Audiobooks pages' bookcase, as
--- Plex's is on the Music page): who you are, or that you aren't signed in.
--- Was a book server ever set up here (an address and a user kept, now signed out)?
function Browser.knownServer(self)
    local store = type(self) == "table" and self.plugin and self.plugin.store or {}
    return store.server ~= nil and store.username ~= nil
end

function Browser:grimmoryItem(gz_id)
    local store = self.plugin and self.plugin.store or {}
    local name = Browser.serverName(self)
    local sub
    if Browser.signedIn(self) then
        sub = T(_("%1 · %2"), store.username or "?", hostOf(store.server))
    elseif Browser.knownServer(self) then
        sub = _("signed out")
    else
        -- (none set up yet: which server isn't known, so not named)
        name, sub = _("Connect your book server"), _("BookOrbit or Grimmory")
    end
    return { gz_id = gz_id, gz_kind = "section", gz_contents = "none", text = name, mandatory = sub,
        callback = function() self:openGrimmory() end }
end

--- A page (Books, or Grimmory's Audiobooks) while not signed in to Grimmory:
--- its shelves empty, the search slip saying to sign in, and the Grimmory card.
function Browser:signedOutItems(section)
    local audio = section == "audiobooks"
    return {
        gz_root = true, gz_signed_out = true,
        { gz_id = audio and "ab_search" or "search", gz_action = "search",
            text = Browser.knownServer(self) and T(_("Sign in to %1 to browse the catalog"), Browser.serverName(self))
                or _("Connect your book server to browse the catalog"),
            callback = function() self:openGrimmory() end },
        Browser.grimmoryItem(self, audio and "ab_account" or "grimmory"),
        (not audio and require("gzreader_touch").player()) and { gz_id = "audiobooks", text = _("Audiobooks"), callback = function() self:openSection("audiobooks") end } or nil,
    }
end

--- The server's About: its label and text ("About BookOrbit" or "About Grimmory"),
--- for the server card's list and Settings → Accounts and services → Books.
function Browser.aboutServer(plugin)
    local usb = require("gzreader_net").usb
    if type(plugin.backend) == "function" and plugin:backend() == "bookorbit" then
        return _("About BookOrbit"), T(_("BookOrbit is your book server: the Catalog's books come from it.") .. " " .. require("gzreader_bookorbit").note() .. _("\n\nSign in with the %1 sync user name and password you made in BookOrbit (Settings → %1), not your website sign-in.\n\nRebuild library: BookOrbit's list of books fetched again, when the Catalog is missing books or shows old ones.\n\nBookOrbit is its own project (github.com/bookorbit/bookorbit), under the GNU AGPL version 3 with additional terms. GZreader isn't part of it or endorsed by it: it only talks to your BookOrbit server, and has none of BookOrbit's code in it."), "KOReader")
    end
    return _("About Grimmory"), usb
        and _("Grimmory is your book server. This Kindle has no Wi-Fi: sign in on the sync page on a computer, then sync. Books, progress and shelves come and go with each sync.")
        or _("Grimmory is your book server: the Catalog's books (and audiobooks) come from it, and your reading progress, highlights and shelves go back to it.\n\nConnect with QR code: open the page on your phone and sign in there (also with single sign-on). Connect by typing: the server's address, your user name and password.\n\nRebuild library: Grimmory's list of books fetched again, when the Catalog is missing books or shows old ones.")
end

--- The Grimmory card's list: the account and what to do with it; signed
--- out, the ways to sign in (as Settings → Accounts and services → Books).
--- The Grimmory card's list, as ZenOS rows (gzreader_rows.lua): who you're
--- signed in as (the account and server on the right), then what to do,
--- each with its icon and arrow, and About Grimmory. `self`: the browser
--- (only `plugin` is used).
function Browser.grimmoryItems(self)
    local plugin = self.plugin
    local store = plugin.store or {}
    local Rows = require("gzreader_rows")
    local usb = require("gzreader_net").usb
    local function account() return T(_("%1 · %2"), store.username or "?", hostOf(store.server)) end
    local items = {}
    local function add(text, icon, fn) items[#items + 1] = { text = text, gz_icon = icon, callback = fn } end
    local orbit = type(plugin.backend) == "function" and plugin:backend() == "bookorbit"
    if Browser.signedIn(self) then
        items[1] = { text = _("Signed in"), mandatory = account(), gz_icon = "name:settings_account_outline", select_enabled = false }
        add(_("Rebuild library"), "refresh", function() plugin:rebuildLibrary() end)
        -- (how much of the library the Kindle has: the copy browsed with Wi-Fi off, gzreader_libcopy.lua)
        local okc, kept = pcall(function() return require("gzreader_libcopy").summary(plugin) end)
        if okc and kept then items[#items].mandatory = kept end
        if not usb then
            add(_("Reconnect with QR code"), "send", function() plugin:onGrimmoryPair() end)
            add(_("Connect by typing"), "keyboard", function() plugin:keyboardLogin(nil, orbit and "bookorbit" or nil) end)
        end
    elseif usb then
        -- (a Kindle without Wi-Fi signs in through the sync page)
        items[1] = { text = _("Not signed in"), gz_icon = "name:settings_account_outline", select_enabled = false }
        add(_("Sync with computer"), Rows.FILE.usb, function() require("gzreader_usbsync").show(plugin) end)
    else
        items[1] = { text = (store.server and store.username) and _("Signed out") or _("Not signed in"),
            mandatory = (store.server and store.username) and account() or nil,
            gz_icon = "name:settings_account_outline", select_enabled = false }
        add(_("Connect with QR code"), "send", function() plugin:onGrimmoryPair() end)
        add(_("Connect by typing"), "keyboard", function() plugin:keyboardLogin(nil, orbit and "bookorbit" or nil) end)
        add(_("Copy from another GZreader"), "copy", function() require("gzreader_copy").receive(plugin, { only = "grimmory" }) end)
        if orbit then
            add(_("Connect to Grimmory by typing"), "keyboard", function() plugin:keyboardLogin(nil, "grimmory") end)
        elseif type(plugin.backend) == "function" then
            add(_("Connect to BookOrbit by typing"), "keyboard", function() plugin:keyboardLogin(nil, "bookorbit") end)
        end
    end
    items[#items + 1] = Rows.about(Browser.aboutServer(plugin))
    return Rows.mark(items)
end

function Browser:openGrimmory()
    self:push(Browser.serverName(self), Browser.grimmoryItems(self))
end

--- Signed in (or out) while the Catalog is open: its page again, from the top.
function Browser.signInChanged()
    local b = Browser.current
    if not (b and not b.closed and b.menu) then return end
    b._shop, b._shop_audio = nil, nil
    b:openSection(b.section or "books")
end

--- The Books page. gz_id: what the bookshop (gzreader_bookshop.lua) draws
--- for each; gz_root marks the page. Not signed in: signedOutItems.
function Browser:bookItems()
    if not Browser.signedIn(self) then return Browser.signedOutItems(self, "books") end
    return {
        gz_root = true,
        { gz_id = "search", gz_action = "search", text = T(_("Search %1…"), Browser.serverName(self)), callback = function() self:promptSearch() end },
        { gz_id = "continue", text = _("Continue reading"), callback = function() self:openSimple("continue-reading", _("Continue reading")) end },
        { gz_id = "recent", text = _("Recently added"), callback = function() self:openSimple("recently-added", _("Recently added")) end },
        { gz_id = "all", text = _("All books"), callback = function() self:openPaged(_("All books"), { sort = "title", dir = "asc" }) end },
        { gz_id = "libraries", text = _("Libraries"), callback = function() self:openLibraries() end },
        { gz_id = "shelves", text = require("gzreader_servername").shelves(), callback = function() self:openShelves() end },
        { gz_id = "authors", text = _("Authors"), callback = function() self:openAuthors() end },
        { gz_id = "series", text = _("Series"), callback = function() self:openSeries() end },
        -- (the server card's place: its account and Reading stats are in Settings → Accounts and services → Books)
        { gz_id = "genres", text = _("Genres"), callback = function() self:openGenres() end },
        -- (the next page, from the list: its letter on keyboard Kindles; the
        -- bookshop doesn't draw it. Magazines when a magazine library is chosen,
        -- else Audiobooks on Kindles that play audio.)
        require("gzreader_magazines").get(self.plugin) and { gz_id = "magazines", text = _("Magazines"), callback = function() self:openSection("magazines") end }
            or require("gzreader_touch").player() and { gz_id = "audiobooks", text = _("Audiobooks"), callback = function() self:openSection("audiobooks") end } or nil,
    }
end

--- The Magazines page (a magazine library chosen in Settings → Accounts and
--- services → Books: gzreader_magazines.lua): its issues only, drawn as a
--- magazine stand in the Bookshelf view (gzreader_magstand.lua).
function Browser:magazineItems()
    if not Browser.signedIn(self) then return Browser.signedOutItems(self, "books") end
    local Mag = require("gzreader_magazines")
    local m = Mag.get(self.plugin)
    if not m then return { gz_root = true, { text = _("No magazine library chosen (Settings → Accounts and services → Books)"), select_enabled = false } } end
    local scope = { title = m.name, params = { libraryId = m.id } }
    return {
        gz_root = true,
        { gz_id = "mag_search", gz_action = "search", text = _("Search magazines…"), callback = function() self:promptSearch(scope) end },
        { gz_id = "mag_latest", text = _("Latest issues"), callback = function()
            self:openPaged(_("Latest issues"), { libraryId = m.id, sort = "addedOn", dir = "desc" }, false, { keep_order = true })
        end },
        { gz_id = "mag_titles", text = _("Magazines A–Z"), callback = function() self:openMagazineTitles() end },
        { gz_id = "mag_all", text = _("All issues"), callback = function()
            self:openPaged(_("All issues"), { libraryId = m.id, sort = "title", dir = "asc" })
        end },
        -- (the next page, as on the Books page: its letter on keyboard Kindles)
        require("gzreader_touch").player() and { gz_id = "audiobooks", text = _("Audiobooks"), callback = function() self:openSection("audiobooks") end } or nil,
    }
end

--- The magazines (an issue's series, or its title before " - "), A–Z, each
--- opening to its issues, newest first: from the newest 200 issues.
function Browser:openMagazineTitles()
    local Mag = require("gzreader_magazines")
    local m = Mag.get(self.plugin)
    if not m then return end
    self:openCached{
        key = "magazines:" .. tostring(m.id),
        title = _("Magazines A–Z"),
        fetch = function() return Mag.fetch(self.api, m.id) end,
        build = function(issues)
            Mag.noteIssues(issues)
            local items = {}
            for _i, g in ipairs(Mag.groups(issues)) do
                items[#items + 1] = {
                    text = g.name, sort_key = g.name:lower(), gz_kind = "series", gz_name = g.name, gz_count = #g.issues,
                    gz_picture = { id = type(g.issues[1]) == "table" and g.issues[1].id or nil }, -- (its newest issue's cover)
                    mandatory = #g.issues == 1 and _("1 issue") or T(_("%1 issues"), #g.issues),
                    callback = function() self:openMagazine(g) end,
                }
            end
            table.sort(items, function(x, y) return x.sort_key < y.sort_key end)
            return items
        end,
    }
end

--- One magazine's issues, newest first (a group from Mag.groups).
function Browser:openMagazine(group)
    local items = {}
    for _i, b in ipairs(group.issues or {}) do
        if isReadable(b) then items[#items + 1] = self:bookItem(b) end
    end
    if #items == 0 then items[1] = { text = _("Nothing here yet."), select_enabled = false } end
    self:push(group.name, items)
end

--- The Music page's lists (gzreader_musictab.lua's, on this tab's Menu).
function Browser:musicTab()
    local MusicTab = require("gzreader_musictab")
    local tab = self.music_tab
    if not tab then
        tab = MusicTab.new(self.plugin)
        self.music_tab = tab
        -- (its lists go on this tab's Menu; Now playing / downloads change
        -- the Music page while it shows)
        tab.refreshRoot = function()
            if self.closed or self.section ~= "music" or not self.menu then return end
            if require("gzreader_catalog").atRoot(self.menu) then self:openSection("music") end
        end
        -- (signed out of Plex from its card: the page showing, made again)
        tab.after_sign_out = function()
            if not self.closed and self.menu then self:openSection(self.section or "music") end
        end
        self.music_key = "catalog-" .. tostring(self)
        local okm, Music = pcall(require, "gzreader_music")
        if okm and Music.listeners then Music.listeners[self.music_key] = function() tab:refreshRoot() end end
    end
    tab.menu = self.menu
    tab.closed = false
    return tab
end

--- The Music page: Plex (gzreader_musictab.lua's lists, here in the tab).
function Browser:musicItems()
    return Browser.musicTab(self):catalogItems(function() self:openSection("music") end)
end

--- The Catalog has a Requests page: signed in to BookOrbit, over Wi-Fi.
function Browser.hasRequests(self)
    local p = type(self) == "table" and self.plugin
    return type(p) == "table" and type(p.backend) == "function" and p:backend() == "bookorbit"
        and Browser.signedIn(self) and not require("gzreader_net").usb
end

--- The Requests page (BookOrbit): Request a book, then what you asked for,
--- newest first (gzreader_bo_requests.lua). The list is BookOrbit's: fetched
--- when the page opens (again after a minute), the page drawn again when it's here.
function Browser:requestItems()
    local Requests = require("gzreader_bo_requests")
    local Rows = require("gzreader_rows")
    local plugin = self.plugin
    if not Requests.can(plugin) then
        return Rows.mark({ { text = _("Requesting books needs BookOrbit's API key, with “Request books” ticked (Settings → Accounts and services → Books → Connected to BookOrbit as … → BookOrbit API key)."),
            select_enabled = false } })
    end
    local st = self._requests or {}
    self._requests = st
    local function reopen()
        st.at = nil
        if self.section == "requests" and self.menu and #(self.menu.item_table_stack or {}) == 0 then self:openSection("requests") end
    end
    local now = os.time()
    if not st.loading and (not st.at or now - st.at > 60) then
        st.loading = true
        local api = plugin.api
        require("gzreader_net").run(function()
            require("gzreader_async").run(api, function() return api:listRequests() end, function(list, err)
                st.loading, st.at = false, os.time()
                if type(list) == "table" then st.list, st.err = list, nil else st.err = err end
                -- (still on the page: drawn again with them)
                if not self.closed and self.section == "requests" and self.menu and #(self.menu.item_table_stack or {}) == 0 then
                    self:openSection("requests")
                end
            end, "book requests")
        end, { quiet = true, reason = "book requests" })
    end
    local items = Requests.rows(plugin, st.list, reopen)
    if not st.list then
        items[#items + 1] = { text = st.err and plugin:describeError(st.err) or _("Fetching your requests…"), select_enabled = false }
    end
    items.gz_root = true -- (the Bookshelf view: the order desk, gzreader_orderdesk.lua)
    return Rows.mark(items)
end

--- Grimmory's audiobooks (M4B / MP3), to download and listen to.
function Browser:openAudiobooks()
    self:openList{
        title = _("All audiobooks"),
        key = "audiobooks",
        header = { {
            gz_action = "search", text = _("Search audiobooks…"),
            callback = function() self:promptSearch(Browser.audioScope()) end,
        } },
        fetch = function(page)
            local sort, dir = Browser.sortParams()
            return self.api:listBooks{ page = page, size = PAGE_SIZE, sort = sort, dir = dir, fileType = Browser.AUDIO_TYPES }
        end,
        reopen = function() self:openAudiobooks() end,
        to_item = function(book) return self:audiobookItem(book) end,
    }
end

Browser.AUDIO_TYPES = { "AUDIOBOOK" }

local function isAudiobook(book)
    return type(book) == "table" and type(book.primaryFileType) == "string" and book.primaryFileType:upper() == "AUDIOBOOK"
end
Browser.isAudiobook = isAudiobook

--- A search through the audiobooks (Search audiobooks…, Search in <author>…).
function Browser.audioScope(title, params)
    return { title = title or _("Audiobooks"), params = params or {}, audio = true }
end

--- An audiobook's line (a cassette on the tape rack in the Bookshelf view), or
--- nil for anything else.
function Browser:audiobookItem(book)
    if not isAudiobook(book) then return nil end
    local Audiobook = require("gzreader_audiobook")
    local authors = type(book.authors) == "table" and table.concat(book.authors, ", ") or ""
    local here = Audiobook.load(self.plugin, book.id) ~= nil
    -- (a Plex audiobook's cover comes from Plex: gzreader_plexaudio.lua)
    if type(book.plex) == "table" then require("gzreader_covers").notePlex(book.id, book.plex.thumb) end
    return {
        text = authors ~= "" and ((book.title or "?") .. " — " .. authors) or (book.title or "?"),
        book = book, cover_kind = "audiobook", -- the square audiobook cover in the cover views
        mandatory = here and _("on Kindle")
            or (require("gzreader_usbsync").isQueued(self.plugin, book.id) and _("queued")) or nil,
        callback = function() Audiobook.choose(self.plugin, book) end,
    }
end

---------------------------------------------------------------- the Audiobooks page

local function byName(list)
    table.sort(list, function(x, y) return x.sort_key < y.sort_key end)
    return list
end

Browser.AUDIO_ALL_PAGES = 40 -- (50 a page: 2,000 audiobooks at most for Authors and Series)

--- Every audiobook the server has (its few fields: authors, series, genres), for the
--- Authors, Series and Genres lists. Runs in the background process.
function Browser:fetchAllAudiobooks()
    local all, page, pages = {}, 0, 1
    while page < pages and page < Browser.AUDIO_ALL_PAGES do
        local data, err = self.api:listBooks{ page = page, size = 50, sort = "title", dir = "asc", fileType = Browser.AUDIO_TYPES }
        if not data then return nil, err end
        -- (BookOrbit without its API key can't list them: not kept as "none")
        if data.gz_needs_key then return nil, "bookorbit_needs_key" end
        pages = tonumber(data.totalPages) or 1
        for _i, b in ipairs(type(data.content) == "table" and data.content or {}) do
            if isAudiobook(b) then
                all[#all + 1] = { id = b.id, authors = type(b.authors) == "table" and b.authors or nil,
                    seriesName = type(b.seriesName) == "string" and b.seriesName or nil,
                    categories = type(b.categories) == "table" and b.categories or nil }
            end
        end
        page = page + 1
    end
    return { content = all, total = #all }
end

--- Authors and series of `list` (fetchAllAudiobooks' content):
--- { authors = { name = count }, series = { name = { count, authors = { names } } } }. Pure.
function Browser.groupAudiobooks(list)
    local authors, series, genres = {}, {}, {}
    for _i, b in ipairs(type(list) == "table" and list or {}) do
        for _j, g in ipairs(type(b.categories) == "table" and b.categories or {}) do
            if type(g) == "string" and g ~= "" then genres[g] = (genres[g] or 0) + 1 end
        end
        for _j, a in ipairs(type(b.authors) == "table" and b.authors or {}) do
            if type(a) == "string" and a ~= "" then authors[a] = (authors[a] or 0) + 1 end
        end
        local sn = b.seriesName
        if type(sn) == "string" and sn ~= "" then
            local sr = series[sn] or { count = 0, authors = {} }
            series[sn] = sr
            sr.count = sr.count + 1
            for _j, a in ipairs(type(b.authors) == "table" and b.authors or {}) do
                local seen = false
                for _k, x in ipairs(sr.authors) do if x == a then seen = true end end
                if not seen and type(a) == "string" then sr.authors[#sr.authors + 1] = a end
            end
        end
    end
    return { authors = authors, series = series, genres = genres }
end

--- How many audiobooks the server has: the count the Audiobooks page last had
--- from it (`counted`), else the most the saved lists know (`all`: every
--- audiobook's authors and series; `listed`: All audiobooks' first page). A
--- saved list can be empty from before an API key was set. Pure.
function Browser.audioTotal(counted, all, listed)
    local c = type(counted) == "table" and tonumber(counted.total) or nil
    if c and c > 0 then return c end
    local a = type(all) == "table" and tonumber(all.total) or nil
    local l = type(listed) == "table" and tonumber(listed.totalElements) or nil
    if a and l then return math.max(a, l) end
    return a or l
end

local function audioCount(n)
    n = tonumber(n)
    if not n then return nil end
    return n == 1 and _("1 audiobook") or T(_("%1 audiobooks"), n)
end
Browser.audioCount = audioCount

function Browser:savedKey(what)
    local store = self.plugin and self.plugin.store or {}
    return tostring(store.server) .. "|" .. tostring(store.username) .. "|" .. what
end

--- The Audiobooks page: search, then a compartment each (gz_kind "section";
--- gz_contents: what stands in it in the Bookshelf view).
function Browser:audiobookItems()
    -- (audiobooks from a Plex library instead: Settings → Accounts and services → Audiobooks)
    local PA = require("gzreader_plexaudio")
    local plex_sec = PA.section(self.plugin)
    if plex_sec then return PA.items(self, plex_sec) end
    if not Browser.signedIn(self) then return Browser.signedOutItems(self, "audiobooks") end
    local Cache = require("gzreader_listcache")
    local all = self.plugin and Cache.get(Browser.savedKey(self, "audio-all"))
    local listed = self.plugin and Cache.get(Browser.savedKey(self, "audiobooks"))
    local counted = self.plugin and Cache.get(Browser.savedKey(self, "audio-count"))
    local n = Browser.audioTotal(counted, all, listed)
    local groups = type(all) == "table" and Browser.groupAudiobooks(all.content) or nil
    local function count(map)
        if not map then return nil end
        local c = 0
        for _k in pairs(map) do c = c + 1 end
        return c
    end
    local na, ns, ng = count(groups and groups.authors), count(groups and groups.series), count(groups and groups.genres)
    return {
        gz_root = true, -- (the Bookshelf view: a shop, gzreader_bookshop.lua)
        { gz_id = "ab_search", gz_action = "search", text = _("Search audiobooks…"),
            callback = function() self:promptSearch(Browser.audioScope()) end },
        { gz_id = "ab_continue", text = _("Continue listening"), callback = function() self:openAudioContinue() end },
        { gz_id = "ab_recent", text = _("Recently added"), callback = function()
            self:openPaged(_("Recently added"), { sort = "addedOn", dir = "desc" }, false, { audio = true, keep_order = true })
        end },
        { gz_id = "ab_all", gz_kind = "section", gz_contents = "tapes", text = _("All audiobooks"),
            mandatory = audioCount(n) or _("M4B and MP3"), callback = function() self:openAudiobooks() end },
        { gz_id = "ab_authors", gz_kind = "section", gz_contents = "dividers", text = _("Authors"),
            mandatory = na and na > 0 and T(_("%1 · A–Z"), na) or _("A–Z"), callback = function() self:openAudioAuthors() end },
        { gz_id = "ab_shelves", gz_kind = "section", gz_contents = "faceout", text = require("gzreader_servername").shelves(),
            mandatory = _("yours and magic"), callback = function() self:openAudioShelves() end },
        { gz_id = "ab_series", gz_kind = "section", gz_contents = "piles", text = _("Series"),
            mandatory = ns and ns > 0 and (ns == 1 and _("1 series") or T(_("%1 series"), ns)) or _("in order"),
            callback = function() self:openAudioSeries() end },
        { gz_id = "ab_genres", gz_kind = "section", gz_contents = "bookends", text = _("Genres"),
            mandatory = ng and ng > 0 and (ng == 1 and _("1 genre") or T(_("%1 genres"), ng)) or _("by genre"),
            callback = function() self:openAudioGenres() end },
    }
end

--- Continue listening: what you've listened to on the Kindle, then what
--- Grimmory has in progress (the Audiobooks page's ledge, as a list).
function Browser:openAudioContinue()
    local st = require("gzreader_bookshop").audioLists(self)
    local items = {}
    for _i, b in ipairs(st.ab_continue or {}) do items[#items + 1] = self:audiobookItem(b) end
    self:push(_("Continue listening"), items)
end

--- Audiobooks by author: the authors of every audiobook (fetched once in
--- the background, kept like the other saved lists).
function Browser:openAudioAuthors()
    self:openCached{
        key = "audio-all",
        title = _("Authors"),
        fetch = function() return self:fetchAllAudiobooks() end,
        build = function(data)
            local items = {}
            for name, c in pairs(Browser.groupAudiobooks(data and data.content).authors) do
                items[#items + 1] = {
                    text = name, sort_key = name:lower(),
                    gz_kind = "author", gz_contents = "tapes", gz_audio = true, gz_count = c,
                    mandatory = audioCount(c),
                    callback = function() self:openPaged(name, { authors = name, sort = "title", dir = "asc" }, false, { audio = true }) end,
                }
            end
            return byName(items)
        end,
    }
end

--- Audiobook series, in series order when opened.
function Browser:openAudioSeries()
    self:openCached{
        key = "audio-all",
        title = _("Series"),
        fetch = function() return self:fetchAllAudiobooks() end,
        build = function(data)
            local items = {}
            for name, sr in pairs(Browser.groupAudiobooks(data and data.content).series) do
                local authors = table.concat(sr.authors, ", ")
                items[#items + 1] = {
                    text = authors ~= "" and (name .. " — " .. authors) or name, sort_key = name:lower(),
                    gz_kind = "collection", gz_contents = "tapes", gz_audio = true, gz_count = sr.count,
                    mandatory = audioCount(sr.count),
                    callback = function()
                        self:openPaged(name, { series = name, sort = "seriesNumber", dir = "asc" }, true, { audio = true })
                    end,
                }
            end
            return byName(items)
        end,
    }
end

--- Audiobooks by genre (Grimmory's categories, BookOrbit's genres), from every
--- audiobook (the list Authors and Series use).
function Browser:openAudioGenres()
    self:openCached{
        key = "audio-all",
        title = _("Genres"),
        fetch = function() return self:fetchAllAudiobooks() end,
        build = function(data)
            local items = {}
            for name, c in pairs(Browser.groupAudiobooks(data and data.content).genres) do
                items[#items + 1] = {
                    text = name, sort_key = name:lower(),
                    gz_kind = "collection", gz_contents = "tapes", gz_audio = true, gz_count = c,
                    mandatory = audioCount(c),
                    callback = function() self:openPaged(name, { category = name, sort = "title", dir = "asc" }, false, { audio = true }) end,
                }
            end
            if #items == 0 then
                items[1] = { text = _("No genres on your audiobooks yet"), select_enabled = false }
                return items
            end
            return byName(items)
        end,
    }
end

--- Your shelves (and magic ones), each opening to the audiobooks on it.
--- With your shelves kept on the Kindle and every audiobook known, the
--- regular shelves with no audiobook on them are left out.
function Browser:openAudioShelves()
    local Cache = require("gzreader_listcache")
    local all = Cache.get(Browser.savedKey(self, "audio-all"))
    local ids
    if type(all) == "table" and type(all.content) == "table" then
        ids = {}
        for _i, b in ipairs(all.content) do if b.id then ids[tostring(b.id)] = true end end
    end
    local kept = {}
    local sc = self.plugin.store and self.plugin.store.shelf_cache
    for _i, sh in ipairs(type(sc) == "table" and sc.full and type(sc.shelves) == "table" and sc.shelves or {}) do
        if type(sh) == "table" and sh.id then kept[tostring(sh.id)] = sh end
    end
    self:openCached{
        key = "shelves",
        title = require("gzreader_servername").shelves(),
        fetch = function() return self.api:listShelves() end,
        build = function(shelves)
            local items = {}
            for _i, sh in ipairs(type(shelves) == "table" and shelves or {}) do
                local mine = type(sh) == "table" and sh.id and kept[tostring(sh.id)]
                local n
                if mine and ids and not sh.magic then
                    n = 0
                    for _j, bid in ipairs(type(mine.books) == "table" and mine.books or {}) do
                        if ids[tostring(bid)] then n = n + 1 end
                    end
                end
                if type(sh) == "table" and sh.id and n ~= 0 then
                    local name = type(sh.name) == "string" and sh.name or T(_("Shelf %1"), sh.id)
                    items[#items + 1] = {
                        text = name,
                        sort_key = (sh.magic and "1" or "0") .. name:lower(),
                        gz_kind = "shelf", gz_contents = "tapes", gz_audio = true, gz_magic = sh.magic and true or nil, gz_count = n,
                        mandatory = sh.magic and _("smart shelf") or audioCount(n),
                        callback = function()
                            local params = { sort = "title", dir = "asc" }
                            if sh.magic then params.magicShelfId = sh.id else params.shelfId = sh.id end
                            self:openPaged(name, params, false, { audio = true })
                        end,
                    }
                end
            end
            return byName(items)
        end,
    }
end

function Browser:push(title, items)
    if #items == 0 then
        items = { { text = _("Nothing here yet."), select_enabled = false } }
    end
    if Browser.libraryFirst(self, items) then
        local m = self.menu
        local showing = type(m.item_table) == "table" and m.item_table.gz_library_sub and #(m.item_table_stack or {}) > 0
        if showing then
            -- (the Library's books came, or came again, while a list of Browse's is showing: they go
            -- under it, and the list stays; a fresh copy of the books took you back to the Library)
            items.title = title
            m.item_table_stack[1] = items
            return
        end
        -- (the Library tab's own list: nothing under it, so no ‹ to go back with)
        m.item_table_stack = {}
        m:switchItemTable(title, items)
        -- (a list asked for before the tab was open: Discover's books from the widget board)
        local want = self.gz_open_after
        self.gz_open_after = nil
        if want then
            local okw, list = pcall(want.make, self)
            if okw and type(list) == "table" then Browser.push(self, want.title, list) end
        end
        return
    end
    local over = self.gz_browse_over
    self.gz_browse_over = nil
    if self.library_root and over ~= nil and over == self.menu.item_table and #self.menu.item_table_stack > 0 then
        -- (picked from Browse while a list of Browse's was showing: in its place, over the Library)
        self.menu.item_table_stack = { self.menu.item_table_stack[1] }
        return self.menu:switchItemTable(title, items)
    end
    self.menu.item_table.title = self.menu.title
    table.insert(self.menu.item_table_stack, self.menu.item_table)
    self.menu:switchItemTable(title, items)
end

--- Shows a list in the Library tab (Unified, or Home as the widget board), over the Library's own
--- books and with its row of keys: `make(browser)` gives its items once the tab is open. Where the
--- Library isn't the tab, the Catalog's Books page with the list over it, as before.
function Browser.openInLibrary(plugin, title, make)
    local okl, Lib = pcall(require, "gzreader_library")
    if okl and Lib.enabled() then
        local cur = Browser.current
        if cur and not cur.closed and cur.library_root and cur.menu and Browser.onTop() == cur then
            -- (the Library is showing: the list over it, in place of a list of Browse's)
            cur.gz_browse_over = cur.menu.item_table.gz_library_sub and cur.menu.item_table or nil
            return Browser.push(cur, title, make(cur))
        end
        local want = { title = title, make = make }
        Browser.gz_open_after = want
        local open = rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")
        local opened = open and pcall(open, Browser.TAB_ID)
        if Browser.gz_open_after == nil then return end -- (the tab opened: it shows the list when its books are in)
        Browser.gz_open_after = nil
        local now = Browser.current
        if opened and now and not now.closed and now.library_root and now.menu then
            -- (the tab was open already, under something: the list over its books, or once they're in)
            if type(now.menu.item_table) == "table" and now.menu.item_table.gz_waiting then now.gz_open_after = want; return end
            now.gz_browse_over = now.menu.item_table.gz_library_sub and now.menu.item_table or nil
            return Browser.push(now, title, make(now))
        end
        Browser.gz_open_after = want
        return Browser:new(plugin):show()
    end
    local br = Browser:new(plugin)
    br:show({ section = "books" })
    br:push(title, make(br))
end

--- A list opening over the Library's own, in a tab that is the Library?
function Browser.librarySub(self, m, items)
    return self.library_root == true and type(items) == "table" and #(m.item_table_stack or {}) > 0
        and not items.gz_plain and (items.gz_library ~= true or items.gz_library_sub == true)
end

--- Is `items` the Library's list in a tab that is the Library (Home as a widget board)? It takes the
--- place of the tab's first list; anything else opens over it.
function Browser.libraryFirst(self, items)
    return self.library_root == true and type(items) == "table" and items.gz_library == true and not items.gz_library_sub
end

function Browser:replace(title, items)
    self.menu:switchItemTable(title, items)
end

function Browser:openSimple(endpoint, title)
    self:openCached{
        key = "simple:" .. endpoint,
        title = title,
        fetch = function()
            if endpoint == "continue-reading" then return self.api:continueReading(30) end
            -- (with a magazine library: Recently added without the new issues)
            local Mag = require("gzreader_magazines")
            local hide = endpoint == "recently-added" and Mag.hider(self.plugin)
            if hide then return Mag.recent(self.api, hide, 30) end
            return self.api:simpleList(endpoint, 30)
        end,
        build = function(list)
            local items = {}
            local hide = require("gzreader_magazines").hider(self.plugin) -- (the Magazines page has them)
            for _, book in ipairs(type(list) == "table" and list or {}) do
                if type(book) == "table" and isReadable(book) and not (hide and hide(book)) then items[#items + 1] = self:bookItem(book) end
            end
            return items
        end,
    }
end

--- Show a list from the saved copy at once (if there is one), and fetch a
--- fresh one from Grimmory in the background to swap in.
--- opts = { key, title, fetch = function() -> data, err end, build = function(data) -> items }
--- Without a key nothing is saved (searches).
function Browser:openCached(opts)
    local Cache = require("gzreader_listcache")
    local Net = require("gzreader_net")
    local Async = require("gzreader_async")
    if opts.key then -- per server and account
        local store = self.plugin.store or {}
        opts.key = tostring(store.server) .. "|" .. tostring(store.username) .. "|" .. opts.key
    end
    local cached = opts.key and Cache.get(opts.key)
    local shown -- the item table on screen for this list
    if cached ~= nil then
        local ok, items = pcall(opts.build, cached)
        if ok and items then
            if #items == 0 then items = { { text = _("Nothing here yet."), select_enabled = false } } end
            items.gz_key = opts.key
            self:push(opts.title .. " · " .. _("saved"), items)
            shown = items
        end
    end
    local function apply(data, err)
        if data == nil then
            local m = self.menu
            if not shown and not self.closed and m and type(m.item_table) == "table" and m.item_table.gz_waiting then
                -- (the Library tab with nothing to show yet: say so in the list, where "Loading…" was)
                m:switchItemTable(nil, { { text = _("Couldn't load your books. Is Wi-Fi on?"), select_enabled = false }, gz_library = true })
            end
            if not shown then return self.plugin:showError(err) end
            return -- keep the saved list
        end
        if opts.key then Cache.put(opts.key, data) end
        local items = opts.build(data)
        if not shown then return self:push(opts.title, items) end
        -- still looking at the saved copy? swap in the fresh one, same page
        local menu = self.menu
        if self.closed or not menu or menu.item_table ~= shown then return end
        if #items == 0 then items = { { text = _("Nothing here yet."), select_enabled = false } } end
        local per_page = menu.perpage or PAGE_SIZE
        local first = ((menu.page or 1) - 1) * per_page + 1
        -- (what's selected stays selected, if it's still in the list: gzreader_focus.lua)
        local okf, at = pcall(function() return require("gzreader_focus").carry(menu, items) end)
        menu:switchItemTable(opts.title, items, math.min(okf and at or first, #items))
    end
    local function fetch()
        local msg = not shown and busy(_("Loading…")) or nil
        require("gzreader_libcopy").warm(self.api)
        Async.run(self.api, function() return opts.fetch() end, function(data, err)
            if msg then UIManager:close(msg) end
            apply(data, err)
        end, opts.key or "list")
    end
    if Net.connected() then return fetch() end
    -- Wi-Fi off, with the library copy: from it, now (Wi-Fi isn't turned on for it)
    if rawget(self.api, "gz_copy") then return fetch() end
    -- Wi-Fi off or still connecting: the saved copy now, fresh one once online
    Net.run(fetch, { quiet = shown ~= nil, reason = "Grimmory library", usb = true })
end

---------------------------------------------------------------- paged lists

--- One page of Grimmory's results as menu items (to_item(entry) -> item or nil).
local function pageItems(spec, data)
    local list = {}
    for _, entry in ipairs(type(data.content) == "table" and data.content or {}) do
        local item = type(entry) == "table" and spec.to_item(entry) or nil
        if item then list[#list + 1] = item end
    end
    return list
end

--- A paged list as it's shown: its header, "Earlier books" when its first
--- pages were let go, the loaded pages' books, "Load more" while Grimmory has
--- more. st = { spec, pages = { [n] = items }, first, last, next_of, total }
function Browser:pagedItems(st)
    local spec, items = st.spec, {}
    for _, h in ipairs(spec.header or {}) do items[#items + 1] = h end
    local n_header = #items
    if st.first > 0 then
        items[#items + 1] = {
            text = T(_("Earlier books (page %1 of %2)…"), st.first, st.total or "?"), gz_action = "earlier",
            callback = function() self:loadPage(st, st.first - 1) end,
        }
    end
    for p = st.first, st.last do
        for _, it in ipairs(st.pages[p] or {}) do items[#items + 1] = it end
    end
    if st.next_of[st.last] then
        items[#items + 1] = {
            text = T(_("Load more (page %1 of %2)…"), st.last + 2, st.total or "?"), gz_action = "more",
            callback = function() self:loadPage(st, st.last + 1) end,
        }
    end
    if #items == n_header and n_header > 0 then
        -- (a search that found nothing: gz_kind "nothing_found", empty
        -- ledges with cobwebs in the Bookshelf view: gzreader_shopviews.lua)
        items[#items + 1] = { text = spec.empty_text or _("Nothing here yet."), select_enabled = false, gz_kind = spec.empty_kind }
    end
    items.gz_reopen = spec.reopen -- (a new sort order: opened again with it)
    items.gz_library = spec.library
    items.gz_paged = st -- (the Library's A–Z strip goes to another page of it: gzreader_library.lua)
    return items
end

--- A new list state from Grimmory's first page.
function Browser:pagedState(spec, data)
    return { spec = spec, pages = { [0] = pageItems(spec, data) }, first = 0, last = 0,
        next_of = { [0] = data.hasNext == true }, total = tonumber(data.totalPages) }
end

--- spec = { title, fetch = function(page) -> data, err end, to_item, header, key, empty_text, empty_kind }
--- With a key, the first page is saved and shown at once next time.
function Browser:openList(spec)
    self:openCached{
        key = spec.key,
        title = spec.title,
        fetch = function() return spec.fetch(0) end,
        build = function(data) return self:pagedItems(self:pagedState(spec, data)) end,
    }
end

--- Load page `page` of a paged list (the one after the last, or before the
--- first) in the background, and show it. At most MAX_PAGES are kept: the
--- farthest one is let go (a Kindle's memory; 1.12.2 kept every page).
function Browser:loadPage(st, page)
    local msg = busy(_("Loading…"))
    require("gzreader_libcopy").warm(self.api)
    require("gzreader_async").run(self.api, function() return st.spec.fetch(page) end, function(data, err)
        UIManager:close(msg)
        if self.closed or not self.menu then return end
        if not data then return self.plugin:showError(err) end
        local list = pageItems(st.spec, data)
        st.pages[page] = list
        st.next_of[page] = data.hasNext == true
        st.total = tonumber(data.totalPages) or st.total
        if page > st.last then
            st.last = page
            if st.last - st.first + 1 > Browser.MAX_PAGES then
                st.pages[st.first] = nil
                st.first = st.first + 1
            end
        else
            st.first = page
            if st.last - st.first + 1 > Browser.MAX_PAGES then
                st.pages[st.last] = nil
                st.last = st.last - 1
            end
        end
        local items = self:pagedItems(st)
        local at = #items
        for i, it in ipairs(items) do
            if it == list[1] then at = i; break end
        end
        self:replace(st.spec.title, items)
        -- go to the menu page holding the first book of the page just loaded
        local per_page = self.menu.perpage or PAGE_SIZE
        self.menu:onGotoPage(math.floor((at - 1) / per_page) + 1)
    end, "list")
end

--- Does Grimmory's answer look like a search for q: do most of the books
--- have it in their title, series or an author? (Not all: Grimmory also
--- lowercases letters like É, which Lua doesn't.)
local function matchesSearch(data, q)
    local list = type(data) == "table" and type(data.content) == "table" and data.content or {}
    if #list == 0 then return true end
    q = q:lower()
    local n = 0
    for _i, b in ipairs(list) do
        local hit = false
        if type(b) == "table" then
            hit = tostring(b.title or ""):lower():find(q, 1, true) or tostring(b.seriesName or ""):lower():find(q, 1, true)
            for _j, a in ipairs(type(b.authors) == "table" and b.authors or {}) do
                hit = hit or tostring(a):lower():find(q, 1, true)
            end
        end
        if hit then n = n + 1 end
    end
    return n * 2 >= #list
end
Browser.matchesSearch = matchesSearch

--- Books matching app-list filters (readable formats only).
--- opts = { search = q, header = items, empty_text }: a search's results.
---------------------------------------------------------------- sorting

--- How the Grimmory tab's book lists are sorted (Sort, in its menu): what
--- Grimmory itself can sort by (its app API). A series stays in its order.
Browser.SORTS = {
    { "title", _("Title"), "title", "asc" },
    { "added", _("Date added"), "addedOn", "desc" },
    { "lastread", _("Last read"), "lastReadTime", "desc" },
    { "series", _("Series"), "seriesName", "asc" },
    { "rating", _("Your rating"), "personalRating", "desc" },
    { "goodreads", _("Goodreads rating"), "goodreadsRating", "desc" },
    { "published", _("Publication date"), "publishedDate", "desc" },
    { "pages", _("Page count"), "pageCount", "asc" },
}

--- The chosen sort: Grimmory's sort field and direction.
function Browser.sortParams()
    local id = G_reader_settings:readSetting("gzreader_grimmory_sort") or "title"
    local def = Browser.SORTS[1]
    for _i, d in ipairs(Browser.SORTS) do if d[1] == id then def = d end end
    local dir = def[4]
    if G_reader_settings:isTrue("gzreader_grimmory_sort_reverse") then dir = dir == "asc" and "desc" or "asc" end
    return def[3], dir, def[1]
end

--- The open Grimmory tab, if it's on top (the Sort menu sorts it).
function Browser.onTop()
    local b = Browser.current
    if not (b and not b.closed and b.menu) then return nil end
    -- (under a dialog or the quick panel too: the full-screen one on top)
    local stack = UIManager._window_stack or {}
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w == b.menu then return b end
        if w and w.covers_fullscreen then return nil end
    end
    return nil
end

function Browser:showSort()
    local ButtonDialog = require("ui/widget/buttondialog")
    local cur = select(3, Browser.sortParams())
    local reverse = G_reader_settings:isTrue("gzreader_grimmory_sort_reverse")
    local dialog
    local function apply(id, rev)
        UIManager:close(dialog)
        G_reader_settings:saveSetting("gzreader_grimmory_sort", id)
        if rev ~= nil then G_reader_settings:saveSetting("gzreader_grimmory_sort_reverse", rev or nil) end
        self:resort()
    end
    local buttons = {}
    for _i, d in ipairs(Browser.SORTS) do
        buttons[#buttons + 1] = {{ text = (d[1] == cur and "✓ " or "") .. d[2], callback = function() apply(d[1]) end }}
    end
    buttons[#buttons + 1] = {{ text = (reverse and "✓ " or "") .. _("Reverse order"), callback = function() apply(cur, not reverse) end }}
    dialog = ButtonDialog:new{ title = _("Sort Grimmory's books by"), buttons = buttons }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
end

--- The list on screen again, in the new order (book lists; others as they are).
function Browser:resort()
    local m = self.menu
    local reopen = m and type(m.item_table) == "table" and m.item_table.gz_reopen
    if not reopen or #m.item_table_stack == 0 then return end
    -- back to the list it came from (not drawn), then the list opened again
    local prev = table.remove(m.item_table_stack)
    m.item_table = prev
    m.title = prev.title or m.title
    reopen()
end

function Browser:openPaged(title, params, with_series_number, opts)
    opts = opts or {}
    -- in the chosen order (a series in its own)
    local base_params = params
    if not with_series_number and not opts.keep_order then
        params = {}
        for k, v in pairs(base_params) do params[k] = v end
        params.sort, params.dir = Browser.sortParams()
    end
    local header = opts.header
    local hide -- (the magazines to leave out: worked out at the first book)
    if not header and not with_series_number then
        -- search this list (a library, a shelf, an author's books…) or everything
        local scoped = params.libraryId or params.shelfId or params.magicShelfId or params.authors or params.category
        local scope = scoped and { title = title, params = params, audio = opts.audio }
            or (opts.audio and Browser.audioScope()) or nil
        header = { {
            gz_action = "search",
            text = scoped and T(_("Search in %1…"), title) or (opts.audio and _("Search audiobooks…") or T(_("Search %1…"), Browser.serverName(self))),
            callback = function() self:promptSearch(scope) end,
        } }
    end
    self:openList{
        title = title,
        key = not opts.search and require("gzreader_listcache").key(opts.audio and "paged-audio" or "paged", params) or nil,
        header = header,
        empty_text = opts.empty_text,
        empty_kind = opts.search and "nothing_found" or nil,
        library = opts.library, -- (the Library's list: gzreader_library.lua)
        reopen = opts.reopen or function() self:openPaged(title, base_params, with_series_number, opts) end,
        fetch = function(page)
            local p = { page = page, size = PAGE_SIZE, fileType = opts.audio and Browser.AUDIO_TYPES or self.api.READABLE_TYPES }
            for k, v in pairs(params) do p[k] = v end
            local data, err = self.api:listBooks(p)
            if data and opts.after_fetch then data = opts.after_fetch(data) or data end
            if data and opts.search and not matchesSearch(data, opts.search) then
                -- an older Grimmory that ignores search= in its book list:
                -- its own search instead (the whole library, newest first)
                return self.api:searchBooks(opts.search, page, PAGE_SIZE)
            end
            return data, err
        end,
        to_item = function(book)
            if opts.audio then return self:audiobookItem(book) end
            -- (a book list, a search: not the magazines, unless it's the magazine library's own)
            if hide == nil then hide = require("gzreader_magazines").hider(self.plugin, params) or false end
            if hide and hide(book) then return nil end
            if opts.keep and not opts.keep(book) then return nil end -- (the Library showing only what is, or isn't, on the Kindle)
            if opts.mixed and Browser.isAudiobook(book) then return self:audiobookItem(book) end -- (the Library's All formats)
            if isReadable(book) then return self:bookItem(book, with_series_number) end
        end,
    }
end

local function countText(n)
    n = tonumber(n)
    if not n then return nil end
    return n == 1 and _("1 book") or T(_("%1 books"), n)
end

local function sortedByName(list)
    table.sort(list, function(x, y) return x.sort_key < y.sort_key end)
    return list
end

local function refreshItem(self, reopen)
    return {
        gz_action = "refresh",
        text = require("gzreader_servername").fix(_("Refresh list from Grimmory")),
        callback = function()
            -- (a list opened from the saved index needs no Wi-Fi, so it may be
            -- off by now: "Wi-Fi only when needed" turns it off when idle)
            require("gzreader_net").run(function()
                Index.build(self.plugin, true, function(data, err)
                    if data then
                        -- replace, don't stack (in the Library: in the place of the list it was asked
                        -- from, which is the one showing; the Library's own list stays under it)
                        local m = self.menu
                        if self.library_root and type(m.item_table) == "table" and m.item_table.gz_library_sub then
                            self.gz_browse_over = m.item_table
                        else
                            table.remove(m.item_table_stack)
                        end
                        reopen()
                    else
                        self.plugin:showError(err)
                    end
                end)
            end, { reason = "refreshing the Grimmory list", usb = true })
        end,
    }
end

function Browser:openLibraries()
    self:openCached{
        key = "libraries",
        title = _("Libraries"),
        fetch = function() return self.api:listLibraries() end,
        build = function(libs)
            -- book counts from the saved library index (no network here)
            local index = Index.load(self.plugin.store)
            local counts = index and index.libraries or {}
            local items = {}
            local mag = require("gzreader_magazines").get(self.plugin) -- (on its own page)
            for _, lib in ipairs(type(libs) == "table" and libs or {}) do
                if type(lib) == "table" and lib.id and not (mag and tostring(mag.id) == tostring(lib.id)) then
                    local n = counts[tostring(lib.id)]
                    if not index or (n and n > 0) then -- hide audiobook-only libraries
                        local name = type(lib.name) == "string" and lib.name or T(_("Library %1"), lib.id)
                        items[#items + 1] = {
                            text = name,
                            sort_key = name:lower(),
                            gz_kind = "library", gz_count = n, -- (the bookshelf view: gzreader_shopviews.lua)
                            mandatory = countText(n),
                            callback = function()
                                self:openPaged(name, { libraryId = lib.id, sort = "title", dir = "asc" })
                            end,
                        }
                    end
                end
            end
            return sortedByName(items)
        end,
    }
end

--- Shelves and magic shelves from Grimmory.
function Browser:openShelves()
    self:openCached{
        key = "shelves",
        title = require("gzreader_servername").shelves(),
        fetch = function() return self.api:listShelves() end,
        build = function(shelves)
            local items = {}
            for _i, sh in ipairs(type(shelves) == "table" and shelves or {}) do
                if type(sh) == "table" and sh.id then
                    local name = type(sh.name) == "string" and sh.name or T(_("Shelf %1"), sh.id)
                    items[#items + 1] = {
                        text = name,
                        sort_key = (sh.magic and "1" or "0") .. name:lower(),
                        gz_kind = "shelf", gz_magic = sh.magic and true or nil, gz_count = tonumber(sh.bookCount),
                        mandatory = sh.magic and require("gzreader_servername").smart() or countText(sh.bookCount),
                        callback = function()
                            local params = { sort = "title", dir = "asc" }
                            if sh.magic then params.magicShelfId = sh.id else params.shelfId = sh.id end
                            self:openPaged(name, params)
                        end,
                    }
                end
            end
            return sortedByName(items)
        end,
    }
end

--- Genres (Grimmory's categories; BookOrbit's genres, with its API key): from the
--- library index, each opening to its books.
function Browser:openGenres()
    Index.get(self.plugin, function(index)
        local items = {}
        for name, n in pairs(index.genres or {}) do
            items[#items + 1] = {
                text = name, sort_key = name:lower(), gz_kind = "shelf", gz_count = n, mandatory = countText(n),
                callback = function() self:openPaged(name, { category = name, sort = "title", dir = "asc" }) end,
            }
        end
        sortedByName(items)
        if #items == 0 then
            local orbit = type(self.plugin.backend) == "function" and self.plugin:backend() == "bookorbit"
            local keyless = orbit and not (self.plugin.api.hasApiKey and self.plugin.api:hasApiKey())
            items[1] = { text = keyless and _("BookOrbit's genres need its API key (Settings → Accounts and services → Books)")
                or _("No genres on your books yet"), select_enabled = false }
        end
        table.insert(items, 1, refreshItem(self, function() self:openGenres() end))
        self:push(_("Genres"), items)
    end)
end

function Browser:openAuthors(search, replace)
    Index.get(self.plugin, function(index)
        local items = {}
        local needle = search and search:lower()
        for name, n in pairs(index.authors or {}) do
            if not needle or name:lower():find(needle, 1, true) then
                items[#items + 1] = {
                    text = name,
                    sort_key = name:lower(),
                    gz_kind = "author", gz_count = n, gz_name = name,
                    -- (the author's photo, where the server has one: gzreader_covermenu.lua draws it)
                    gz_picture = { id = type(index.photos) == "table" and index.photos[name] or nil, kind = "author" },
                    mandatory = countText(n),
                    callback = function()
                        self:openPaged(name, { authors = name, sort = "title", dir = "asc" })
                    end,
                }
            end
        end
        sortedByName(items)
        if not search then
            table.insert(items, 1, { gz_action = "search", text = _("Search authors…"), callback = function() self:promptAuthorSearch() end })
            table.insert(items, 2, refreshItem(self, function() self:openAuthors() end))
        end
        local title = search and T(_("Authors: %1"), search) or _("Authors")
        if replace then self:replace(title, items) else self:push(title, items) end
    end)
end

function Browser:promptAuthorSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search authors"),
        input_hint = _("Author name"),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = dialog:getInputText()
                UIManager:close(dialog)
                if q and q:match("%S") then self:openAuthors(q) end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Browser:openSeries(search)
    Index.get(self.plugin, function(index)
        local items = {}
        local needle = search and search:lower()
        for name, s in pairs(index.series or {}) do
            local authors = type(s.authors) == "table" and table.concat(s.authors, ", ") or ""
            -- (a series of one book isn't shown: it's just that book; 1.22.2)
            if (tonumber(s.count) or 0) >= 2
                    and (not needle or name:lower():find(needle, 1, true) or authors:lower():find(needle, 1, true)) then
                items[#items + 1] = {
                    text = authors ~= "" and (name .. " — " .. authors) or name,
                    sort_key = name:lower(),
                    gz_kind = "series", gz_name = name, gz_authors = authors, gz_count = s.count,
                    gz_picture = { id = s.cover }, -- (the cover of its first book)
                    mandatory = countText(s.count),
                    callback = function()
                        -- filter rather than /series/{name}/books: names can contain "/"
                        self:openPaged(name, { series = name, sort = "seriesNumber", dir = "asc" }, true)
                    end,
                }
            end
        end
        sortedByName(items)
        if search then
            self:push(T(_("Series: %1"), search), items)
        else
            table.insert(items, 1, { gz_action = "search", text = _("Search series…"), callback = function() self:promptSeriesSearch() end })
            table.insert(items, 2, refreshItem(self, function() self:openSeries() end))
            self:push(_("Series"), items)
        end
    end)
end

function Browser:promptSeriesSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search series"),
        input_hint = _("Series or author name"),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = dialog:getInputText()
                UIManager:close(dialog)
                if q and q:match("%S") then self:openSeries(util.trim(q)) end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- Ask what to search for: in the whole library, or in `scope` = { title,
--- params } (a library, shelf or author's books). `text`: start with it.
function Browser:promptSearch(scope, text)
    local dialog
    dialog = InputDialog:new{
        title = scope and T(_("Search in %1"), scope.title) or T(_("Search %1"), Browser.serverName(self)),
        input = text,
        input_hint = _("Title, author or series"),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = dialog:getInputText()
                UIManager:close(dialog)
                if q and q:match("%S") then self:search(util.trim(q), scope) end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- Grimmory's books whose title, series or an author contains q (readable
--- formats, A–Z, paged like All books), in the whole library or in `scope`.
function Browser:search(q, scope)
    if scope and scope.plex then return require("gzreader_plexaudio").search(self, q, scope) end
    local params = { search = q, sort = "title", dir = "asc" }
    for k, v in pairs(scope and scope.params or {}) do
        if k ~= "sort" and k ~= "dir" then params[k] = v end
    end
    local title = scope and T(_("%1: “%2”"), scope.title, q) or T(_("Search: %1"), q)
    self:openPaged(title, params, false, {
        search = q,
        audio = scope and scope.audio or nil,
        header = { { gz_action = "search", text = _("Search again…"), callback = function() self:promptSearch(scope, q) end } },
        empty_text = (scope and scope.audio) and T(_("No audiobooks found containing “%1”"), q)
            or T(_("No books found containing “%1”"), q),
    })
end

function Browser:onBook(book)
    local path = self.plugin:localPathFor(book.id)
    if path then
        return self.plugin:openBook(path, self.menu)
    end
    local size_kb = tonumber(book.fileSizeKb)
    local size = size_kb and (size_kb >= 1024 and T("%1 MB", string.format("%.1f", size_kb / 1024)) or T("%1 KB", size_kb)) or ""
    local Download = require("gzreader_download")
    local name = require("gzreader_titles").forBook(self.plugin, book) or ""
    local Usb = require("gzreader_usbsync")
    if Usb.isQueued(self.plugin, book.id) then
        -- (syncing through a computer)
        UIManager:show(ConfirmBox:new{
            text = T(_("“%1” is in the sync queue: it comes with the next sync with your computer."), name),
            ok_text = _("Take it off"), cancel_text = _("Keep"),
            ok_callback = function()
                Usb.dequeue(self.plugin, book.id)
                local menu = self.menu
                for _i, item in ipairs(menu and menu.item_table or {}) do
                    if item.book and tostring(item.book.id) == tostring(book.id) then item.mandatory = self:bookItem(item.book).mandatory end
                end
                if menu and menu.updateItems then menu:updateItems() end
            end,
        })
        return
    end
    if Download.isQueued(book.id) then
        UIManager:show(InfoMessage:new{ text = T(_("“%1” is already downloading or in the queue."), name), timeout = 3 })
        return
    end
    -- its page: cover, what it is, its description; Download, Download & open
    -- (gzreader_bookpage.lua); the old box if that fails
    local okp, page = pcall(function() return require("gzreader_bookpage").show(self, book) end)
    if okp and page then return end
    require("gzreader_log").warn("book page:", tostring(page))
    local dl_busy = Download.active ~= nil
    local authors = type(book.authors) == "table" and table.concat(book.authors, ", ") or ""
    local box = ConfirmBox:new{
        text = T(_("Download “%1” to this Kindle?"), name) .. (authors ~= "" and ("\n" .. authors) or "")
            .. (size ~= "" and ("\n" .. size) or "")
            .. (dl_busy and ("\n\n" .. T(_("Another download is running; this one is queued (%1 waiting)."), #Download.queue)) or ""),
        ok_text = dl_busy and _("Add to queue") or _("Download & open"),
        ok_callback = function()
            self.plugin:downloadAndOpen(book, self.menu)
            if dl_busy then self:markQueued(book) end
        end,
    }
    self:showWithCover(box, book)
end

--- Grimmory's cover, cached on the Kindle (cache/gzreader-thumbs).
function Browser.thumbPath(book)
    local DataStorage = require("datastorage")
    local dir = DataStorage:getDataDir() .. "/cache/gzreader-thumbs"
    if lfs.attributes(dir, "mode") ~= "directory" then
        lfs.mkdir(DataStorage:getDataDir() .. "/cache")
        lfs.mkdir(dir)
    end
    local stamp = tostring(book.coverUpdatedOn or ""):gsub("[^%w]", "")
    return string.format("%s/%s-%s.jpg", dir, tostring(book.id), stamp ~= "" and stamp or "0")
end

--- Show the box now; add the book's cover to it as soon as it's here
--- (from the cache at once, otherwise fetched in the background).
function Browser:showWithCover(box, book)
    local path = Browser.thumbPath(book)
    local closed = false
    local orig_close = box.onCloseWidget
    box.onCloseWidget = function(b, ...)
        closed = true
        if orig_close then return orig_close(b, ...) end
    end
    local function addCover()
        return pcall(function()
            local ImageWidget = require("ui/widget/imagewidget")
            local Screen = require("device").screen
            local want = Screen:scaleBySize(180)
            if type(want) ~= "number" then want = 180 end
            local w = math.min(box:getAddedWidgetAvailableWidth(), want)
            box:addWidget(ImageWidget:new{
                file = path, width = w, height = math.floor(w * 1.4), scale_factor = 0, file_do_cache = false,
            })
        end)
    end
    if lfs.attributes(path, "size") and addCover() then
        return UIManager:show(box)
    end
    UIManager:show(box)
    if not book.id then return end
    require("gzreader_async").call(self.api, "downloadThumbnail", { book.id, path }, function(ok)
        if not ok or closed then return end
        if addCover() then UIManager:setDirty("all", "ui") end
    end)
end

--- Show "queued" next to a book in the open list.
function Browser:markQueued(book)
    local menu = self.menu
    if not menu or type(menu.item_table) ~= "table" then return end
    for _i, item in ipairs(menu.item_table) do
        if item.book and tostring(item.book.id) == tostring(book.id) and not tostring(item.mandatory or ""):find(_("queued"), 1, true) then
            item.mandatory = (item.mandatory and item.mandatory ~= "" and (item.mandatory .. " · ") or "") .. _("queued")
            if menu.updateItems then menu:updateItems() end
        end
    end
end

Browser.isReadable = isReadable
Browser.util = util
return Browser
