--[[--
What Home's books and views need from GZreader: the highlighted book, a
book's Manage rows (open, delete), the Sort and Show-books-as windows, and
the ways into Settings and KOReader's full menu. (The Home menu this file was
named for is gone: the quick panel, gzreader_panel.lua, replaced it.)
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local HomeMenu = {}

local function fm()
    local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
    return ok and FileManager.instance or nil
end

---------------------------------------------------------------- the highlighted book

--- The book highlighted on Home or in a file list (Downloaded tab) when the
--- Menu key was pressed: { path, context = ZenOS's own book menu } or nil.
function HomeMenu.highlighted()
    local top = UIManager:getTopmostVisibleWidget()
    -- ZenOS Home: its focus targets (GZreader adds the book's path to them)
    local targets = top and top._zen_home_focus_targets
    local idx = top and top._zen_home_focus_index
    if type(targets) == "table" and type(idx) == "number" and not top._zen_home_focus_suspended then
        local t = targets[idx]
        if t and type(t.path) == "string" and lfs.attributes(t.path, "mode") == "file" then
            return { path = t.path, context = t.context }
        end
        return nil
    end
    -- file lists: the focused entry
    local f = fm()
    local fc = f and f.file_chooser
    if fc and (top == f or top == f.show_parent or top == fc) and type(fc.getFocusItem) == "function" then
        local ok, item = pcall(fc.getFocusItem, fc)
        local entry = ok and type(item) == "table" and (item.entry or item.item)
        local path = type(entry) == "table" and (entry.path or entry.file)
        if type(path) == "string" and entry.is_file ~= false and lfs.attributes(path, "mode") == "file" then
            return { path = path, context = function() fc:showFileDialog(entry) end }
        end
    end
end

local function bookTitle(path)
    local ok, BIM = pcall(require, "bookinfomanager")
    local info = ok and BIM:getBookInfo(path, false)
    local title = info and type(info.title) == "string" and info.title ~= "" and info.title
    return title or path:match("([^/]+)%.[^.]+$") or path
end

local function refreshViews(path)
    local f = fm()
    pcall(function() require("common/cover_disk_cache").drop(path) end)
    if f and f.file_chooser then pcall(f.file_chooser.refreshPath, f.file_chooser) end
    local zen = f and f.zenos
    pcall(function()
        local Home = require("common/shared_state").get(zen, "home")
        if Home then
            if Home.invalidateBookCache then Home.invalidateBookCache(path) end
            if Home.invalidateLibraryCache then Home.invalidateLibraryCache() end
            Home.rebuildActive()
        end
    end)
end

HomeMenu.refreshViews = refreshViews

--- Delete a downloaded book from the Kindle (file, its .sdr, history and
--- collections entries; Grimmory's copy and reading progress stay).
--- `after` (optional): called once it's deleted.
function HomeMenu.deleteBook(plugin, path, after)
    local ConfirmBox = require("ui/widget/confirmbox")
    local InfoMessage = require("ui/widget/infomessage")
    -- an audiobook's tile: delete the audiobook itself
    local ok_f, Folder = pcall(require, "gzreader_abfolder")
    local ab_id = ok_f and Folder.idForPath(plugin, path)
    if ab_id then
        local e = plugin.store.audiobooks[ab_id] or {}
        -- (the narration moved beside a book: it goes with the book)
        local ok_n, of = pcall(function() return require("gzreader_narratedopen").narrationOf(plugin, ab_id) end)
        if ok_n and of then
            return UIManager:show(InfoMessage:new{ text = T(_("This is the narration of the book “%1”, kept beside it so the book opens quickly. Delete the book to remove both."), e.title or bookTitle(of)) })
        end
        return UIManager:show(ConfirmBox:new{
            text = T(_("Delete the audiobook “%1” from this Kindle?\n\nGrimmory keeps it and your listening position."), e.title or bookTitle(path)),
            ok_text = _("Delete"),
            ok_callback = function()
                require("gzreader_audiobook").delete(plugin, ab_id)
                refreshViews(path)
                if after then after() end
                UIManager:show(InfoMessage:new{ text = T(_("Deleted “%1”."), e.title or bookTitle(path)), timeout = 2 })
            end,
        })
    end
    local title = bookTitle(path)
    UIManager:show(ConfirmBox:new{
        text = T(_("Delete “%1” from this Kindle?\n\nIts reading position and bookmarks on this Kindle go too. Grimmory keeps the book and your progress, so you can download it again any time."), title),
        ok_text = _("Delete"),
        ok_callback = function()
            local f = fm()
            local ok = f and f.deleteFile and f:deleteFile(path, true)
            if not ok then
                local okfm, FileManager = pcall(require, "apps/filemanager/filemanager")
                if okfm and FileManager.deleteFile then
                    ok = FileManager.deleteFile(FileManager, path, true)
                else -- (no file manager loaded) the file and its .sdr folder
                    ok = os.remove(path) and true or false
                    if ok then pcall(function() require("docsettings").updateLocation(path) end) end
                end
            end
            if not ok then
                return UIManager:show(InfoMessage:new{ text = T(_("Couldn't delete “%1”."), title) })
            end
            local changed = false
            for id, e in pairs(plugin.store.downloads or {}) do
                if type(e) == "table" and e.path == path then plugin.store.downloads[id] = nil; changed = true end
            end
            if changed then plugin:save(); pcall(plugin.writeManifest, plugin) end
            pcall(function() require("gzreader_narratedopen").bookDeleted(plugin, path) end)
            require("gzreader_log").info("deleted from the Kindle:", path)
            refreshViews(path)
            if after then after() end
            UIManager:show(InfoMessage:new{ text = T(_("Deleted “%1”."), title), timeout = 2 })
        end,
    })
end

HomeMenu.SORTS = {
    { "access", _("Last read") },
    { "title", _("Title") },
    { "authors", _("Author") },
    { "series", _("Series") },
    { "date", _("Date downloaded") },
    { "percent_unopened_last", _("Reading progress") },
    { "size", _("File size") },
    { "natural", _("File name") },
}

--- Sort the book lists (the Downloaded tab and folders; on the Grimmory
--- tab, Grimmory's lists: gzreader_browser.lua).
function HomeMenu.showSort()
    local okb, Browser = pcall(require, "gzreader_browser")
    local open = okb and Browser.onTop and Browser.onTop()
    if open then return open:showSort() end
    local ButtonDialog = require("ui/widget/buttondialog")
    local cur = G_reader_settings:readSetting("collate") or "strcoll"
    local reverse = G_reader_settings:isTrue("reverse_collate")
    local dialog
    local function apply(mode, rev)
        UIManager:close(dialog)
        G_reader_settings:saveSetting("collate", mode)
        G_reader_settings:saveSetting("gzreader_shelf_sort", mode) -- (Home's shelf too: common/gz_view.lua)
        if rev ~= nil then
            if rev then G_reader_settings:saveSetting("reverse_collate", true) else G_reader_settings:delSetting("reverse_collate") end
        end
        -- like ZenOS's own "Sort library": drop its cached lists, then re-list
        local f = fm()
        local fc = f and f.file_chooser
        if fc then
            if fc._zen_clear_item_table_cache then pcall(fc._zen_clear_item_table_cache, fc) end
            if fc.clearSortingCache then pcall(fc.clearSortingCache, fc) end
            pcall(fc.refreshPath, fc)
        end
        pcall(function() require("common/gz_view").redrawHome() end)
    end
    local buttons = {}
    for _i, sdef in ipairs(HomeMenu.SORTS) do
        buttons[#buttons + 1] = {{ text = (sdef[1] == cur and "✓ " or "") .. sdef[2], callback = function() apply(sdef[1]) end }}
    end
    buttons[#buttons + 1] = {{ text = (reverse and "✓ " or "") .. _("Reverse order"), callback = function() apply(cur, not reverse) end }}
    dialog = ButtonDialog:new{ title = _("Sort books by"), buttons = buttons }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS") -- Q, W, E… keys
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
end

--- Manage a book (the quick panel's Manage tile, a long press on Home):
--- ZenOS's menu for it with Open and Delete at the top.
function HomeMenu.manageBook(plugin, book)
    local function open()
        local ReaderUI = require("apps/reader/readerui")
        ReaderUI:showReader(book.path)
    end
    local function delete() HomeMenu.deleteBook(plugin, book.path) end
    if book.context then return HomeMenu.manage(book, open, delete, plugin) end
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local buttons = {
        { { text = _("Open"), callback = function() UIManager:close(d); open() end } },
        { { text = _("Delete from this Kindle"), callback = function() UIManager:close(d); delete() end } },
    }
    -- (a BookOrbit book whose copy has no narration: gzreader_narratedopen.lua)
    local okn, narr = pcall(function() return require("gzreader_narratedopen").manageRow(book.path) end)
    if okn and narr then
        buttons[#buttons + 1] = { { text = narr.text, callback = function() UIManager:close(d); narr.callback() end } }
    end
    -- (a book BookOrbit doesn't have: Upload to BookOrbit…, gzreader_bo_upload.lua)
    local oku, up = pcall(function() return require("gzreader_bo_upload").manageRow(plugin, book.path, bookTitle(book.path)) end)
    if oku and up then
        buttons[#buttons + 1] = { { text = up.text, callback = function() UIManager:close(d); up.callback() end } }
    end
    d = ButtonDialog:new{ title = bookTitle(book.path), buttons = buttons }
    UIManager:show(d)
end

--- A hold on a book in the Downloads tab: Manage it, as a hold on Home does.
--- true when it did; otherwise (another folder, a folder, select mode) the
--- caller shows ZenOS's own menu as before.
function HomeMenu.manageHold(plugin, fc, item)
    if type(item) ~= "table" or item.is_file == false or item.is_go_up then return false end
    local path = item.path or item.file
    if type(path) ~= "string" or lfs.attributes(path, "mode") ~= "file" then return false end
    local f = fm()
    if f and f.selected_files then return false end -- select mode: KOReader's own
    if not (plugin and plugin.downloadsTabShowing and plugin:downloadsTabShowing()) then return false end
    HomeMenu.manageBook(plugin, { path = path, context = function() fc:showFileDialog(item) end })
    return true
end

--- Every file list the file manager lays out (again after a rotation): a
--- hold on a book goes through manageHold first. Once per run.
function HomeMenu.hookHold()
    local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
    if not ok or type(FileManager) ~= "table" or FileManager._gz_hold_hooked then return false end
    FileManager._gz_hold_hooked = true
    local orig = FileManager.setupLayout
    FileManager.setupLayout = function(f, ...)
        local r = orig(f, ...)
        local fc = f.file_chooser
        if type(fc) == "table" and not fc._gz_hold then
            fc._gz_hold = true
            local orig_hold = fc.onFileHold
            fc.onFileHold = function(self_fc, item)
                if HomeMenu.manageHold(f.gzreader, self_fc, item) then return true end
                if orig_hold then return orig_hold(self_fc, item) end
            end
        end
        return r
    end
    return true
end

--- Takes out of a book menu's rows those ZenOS marks _gz_manage_hide (its
--- Edit submenu: Manage has Delete from this Kindle already).
function HomeMenu.manageRows(rows)
    for i = #rows, 1, -1 do
        local row = rows[i]
        if type(row) == "table" and type(row[1]) == "table" and row[1]._gz_manage_hide then
            table.remove(rows, i)
        end
    end
    return rows
end

--- ZenOS's menu for the highlighted book, with Open and Delete at the top
--- and without its Edit submenu.
function HomeMenu.manage(book, open, delete, plugin)
    local ok, icons = pcall(require, "common/inline_icon_map")
    local function label(icon, text) return (ok and icon) and (icon .. "  " .. text) or text end
    local rows = {
        { text = label(icons and icons.reading, _("Open")), callback = open },
        { text = label(icons and icons.delete, _("Delete from this Kindle")), callback = delete },
        filter = HomeMenu.manageRows,
    }
    -- (a BookOrbit book whose copy has no narration: Download with narration, gzreader_narratedopen.lua)
    local okn, narr = pcall(function() return book.path and require("gzreader_narratedopen").manageRow(book.path) end)
    if okn and narr then rows[#rows + 1] = { text = label(icons and icons.download, narr.text), callback = narr.callback } end
    local oku, up = pcall(function() return book.path and require("gzreader_bo_upload").manageRow(plugin, book.path, bookTitle(book.path)) end)
    if oku and up then rows[#rows + 1] = { text = label(icons and icons.upload, up.text), callback = up.callback } end
    rawset(_G, "__GZ_CONTEXT_PREPEND", rows)
    local okc, err = pcall(book.context)
    if not okc then Log.warn("book menu:", err) end
    -- not picked up (the menu didn't open): don't leak into the next one
    UIManager:nextTick(function() rawset(_G, "__GZ_CONTEXT_PREPEND", nil) end)
end

---------------------------------------------------------------- display mode

HomeMenu.DISPLAY_MODES = {
    { mode = "bookshelf", label = _("Bookshelf"), icon = "series" },
    { mode = "list_image_meta", label = _("List with details"), icon = "view_list" },
    { mode = "list_image_filename", label = _("Simple list"), icon = "view_basic" },
    { mode = "mosaic_image", label = _("Tiles"), icon = "view_mosaic" },
}

--- How Home, Downloads and the other book folders show books: "bookshelf"
--- or CoverBrowser's mode (common/gz_view.lua).
function HomeMenu.displayMode()
    local okv, View = pcall(require, "common/gz_view")
    if okv then return View.get() or "classic" end
    local ok, BIM = pcall(require, "bookinfomanager")
    return ok and BIM.getSetting and BIM:getSetting("filemanager_display_mode") or "classic"
end

function HomeMenu.displayLabel(mode)
    for _i, d in ipairs(HomeMenu.DISPLAY_MODES) do
        if d.mode == mode then return d.label end
    end
    return _("Plain list")
end

function HomeMenu.setDisplayMode(mode)
    local okv, View = pcall(require, "common/gz_view")
    if okv then
        View.set(mode)
    else
        local ok, BIM = pcall(require, "bookinfomanager")
        if ok and BIM.saveSetting then BIM:saveSetting("filemanager_display_mode", mode) end
    end
    require("gzreader_log").info("display mode", mode)
end

--- Home as a widget board (gzreader_homeboard.lua): a view of the Home tab only, offered after Bookshelf when View is opened there.
HomeMenu.BOARD = { mode = "board", label = _("Widget board"), icon = "widgets" }

--- Unified (gzreader_library.lua): Downloads and the Catalog as one tab, the Library; after Bookshelf.
HomeMenu.UNIFIED = { mode = "unified", label = _("Unified"), icon = "view_list" }

--- The views View offers: Bookshelf, Unified, List with details, Simple list, Tiles; on the Home tab
--- Bookshelf, Widget board and the lists and tiles, no Unified (it's the Library tab's view: Downloads and
--- the Catalog together, nothing on Home). `at_home`: nil asks whether Home is the tab shown. Then whether
--- Home is the board (asked there), and whether the Library is shown as one tab (Unified chosen, or Home
--- the widget board, which brings the Library along: either way Unified is what the Library tab shows).
function HomeMenu.displayChoices(at_home)
    local okb, HB = pcall(require, "gzreader_homeboard")
    local okl, Lib = pcall(require, "gzreader_library")
    if at_home == nil then at_home = okb and HB.atHome() end
    local out = {}
    for _i, d in ipairs(HomeMenu.DISPLAY_MODES) do
        out[#out + 1] = d
        if d.mode == "bookshelf" and at_home and okb then out[#out + 1] = HomeMenu.BOARD end
        if d.mode == "bookshelf" and okl and not at_home then out[#out + 1] = HomeMenu.UNIFIED end
    end
    return out, at_home and okb and HB.enabled() or false, not at_home and okl and Lib.enabled() or false
end

--- View `mode` chosen (one of displayChoices'): the board on Home, or the books shown that way. Chosen on the
--- Home tab (`at_home`) while it is a board, Home has its shelves again; chosen elsewhere, Home stays a board.
function HomeMenu.chooseDisplay(mode, at_home)
    local okb, HB = pcall(require, "gzreader_homeboard")
    if mode == "board" then
        if okb then HB.set(true) end
        return
    end
    local was_board = okb and at_home and HB.enabled()
    local okl, Lib = pcall(require, "gzreader_library")
    if mode == "unified" then
        -- (how the other book lists look, Home's strip and other folders, stays as it was)
        if was_board then HB.set(false) end
        if okl then Lib.setUnified(true) end
        return
    end
    if mode ~= HomeMenu.displayMode() then HomeMenu.setDisplayMode(mode) end
    if was_board then HB.set(false) end
    -- (Bookshelf, a list or tiles chosen off Home: Downloads and the Catalog are two tabs again, shown that
    -- way; chosen on Home it's Home's view only, the Library tab stays as it is)
    if okl and not at_home then Lib.setUnified(false) end
end

--- Tiles or a list, for Downloads, the other book folders and the Grimmory
--- tab; on the Home tab, the widget board too. on_changed() runs after a change (the Grimmory tab redraws).
function HomeMenu.showDisplay(on_changed)
    local ButtonDialog = require("ui/widget/buttondialog")
    local okc, icons = pcall(require, "common/inline_icon_map")
    local okb, HB = pcall(require, "gzreader_homeboard")
    local at_home = okb and HB.atHome() or false
    local choices, board_on, unified = HomeMenu.displayChoices(at_home)
    local cur = board_on and "board" or unified and "unified" or HomeMenu.displayMode()
    local dialog
    local buttons = {}
    for _i, d in ipairs(choices) do
        local glyph = okc and icons[d.icon]
        buttons[#buttons + 1] = { {
            text = (glyph and (glyph .. "  ") or "") .. d.label .. (d.mode == cur and "  \u{2713}" or ""),
            align = "left",
            callback = function()
                UIManager:close(dialog)
                if d.mode ~= cur then
                    UIManager:nextTick(function()
                        HomeMenu.chooseDisplay(d.mode, at_home)
                        -- the Grimmory tab follows the same choice
                        local cm = package.loaded["gzreader_covermenu"]
                        if cm then pcall(cm.refresh) end
                        if on_changed then pcall(on_changed, d.mode) end
                    end)
                end
            end,
        } }
    end
    dialog = ButtonDialog:new{ title = _("Show books as"), buttons = buttons }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

function HomeMenu.settings(opts)
    local f = fm()
    local zen = (f and f.zenos) or rawget(_G, "__ZEN_UI_PLUGIN")
    if not zen then
        local okp, PluginLoader = pcall(require, "pluginloader")
        zen = okp and PluginLoader:getPluginInstance("zenos") or nil
    end
    local ok, Page = pcall(require, "modules/settings/zen_settings_page")
    if ok and zen then return Page.show(zen, opts) end
    HomeMenu.fullMenu()
end

function HomeMenu.fullMenu()
    local f = fm()
    if f and f.menu then
        f.menu._gz_full = true
        f.menu:onShowMenu()
        f.menu._gz_full = nil
    end
end

return HomeMenu
