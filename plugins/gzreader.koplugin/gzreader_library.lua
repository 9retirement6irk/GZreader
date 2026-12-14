--[[--
The Library: Downloads and the Catalog as one page, while Home is the widget board
(gzreader_homeboard.lua). The Catalog tab is named Library there and opens on every
book of the server as covers (or a list), with what's on this Kindle marked; the
Downloads tab isn't among the pages.

- Show: All books, On this Kindle (also books that didn't come from the server),
  Not on this Kindle.
- Sort: the Catalog's own orders (Browser.SORTS).
- View: Covers or List.
- A tap: a book on the Kindle opens; another opens its page (gzreader_bookpage.lua).
- A hold on a book: download it, or every book of the page that isn't here yet.
- ‹ (back): the Catalog's list (Search, Libraries, Authors, Series, Genres…).

It is the Catalog's browser (gzreader_browser.lua) showing one more list; nothing new
is fetched for it (the book list's pages, as "All books" fetched them).
]]

local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Lib = {
    FILTER = "gzreader_library_filter",
    VIEW = "gzreader_library_view",
    FILTERS = {
        { "all", _("All books") },
        { "device", _("On this Kindle") },
        { "server", _("Not on this Kindle") },
    },
    VIEWS = { { "mosaic_image", _("Covers") }, { "list_image_meta", _("List") } },
    EXT = { epub = true, pdf = true, mobi = true, azw3 = true, azw = true, fb2 = true, cbz = true, cbr = true, txt = true, djvu = true, kepub = true },
    MAX_FILES = 2000, -- other files looked at in the books folder
}

local function gs() return rawget(_G, "G_reader_settings") end

--- Is the Library in the Catalog's place? (While Home is the widget board.)
function Lib.enabled()
    local ok, HB = pcall(require, "gzreader_homeboard")
    return ok and type(HB) == "table" and HB.enabled() == true
end

local function one_of(list, id)
    for _i, d in ipairs(list) do if d[1] == id then return d end end
    return list[1]
end

function Lib.filter() return one_of(Lib.FILTERS, gs() and gs():readSetting(Lib.FILTER))[1] end
function Lib.filterLabel(id) return one_of(Lib.FILTERS, id or Lib.filter())[2] end
function Lib.view() return one_of(Lib.VIEWS, gs() and gs():readSetting(Lib.VIEW))[1] end
function Lib.viewLabel(id) return one_of(Lib.VIEWS, id or Lib.view())[2] end

--- Is a book shown under `filter`? `here`: it's on this Kindle. Pure.
function Lib.keep(filter, here)
    if filter == "device" then return here == true end
    if filter == "server" then return here ~= true end
    return true
end

--- What the page's one line of settings says: "Title · All books". Pure.
function Lib.summary(sort_label, filter)
    return tostring(sort_label or "") .. " \u{00B7} " .. Lib.filterLabel(filter)
end

--- The books on this Kindle as the lists' books ({ id, title, primaryFileType, gz_path }), by title:
--- `downloads` (the plugin's record of what came from the server: { [id] = { path, title, format } })
--- whose file is still there (`exists(path)`), then `files` ({ { path, name } }: what else is in the
--- books folder) that no download has. Pure.
function Lib.localBooks(downloads, files, exists)
    local out, have = {}, {}
    for id, e in pairs(type(downloads) == "table" and downloads or {}) do
        if type(e) == "table" and type(e.path) == "string" and exists(e.path) then
            have[e.path] = true
            out[#out + 1] = { id = tonumber(id) or id, title = e.title or e.path:match("([^/]+)%.[%w]+$") or e.path,
                primaryFileType = type(e.format) == "string" and e.format:upper() or nil, gz_path = e.path }
        end
    end
    for _i, f in ipairs(files or {}) do
        if type(f) == "table" and f.path and not have[f.path] then
            have[f.path] = true
            local name = tostring(f.name or f.path:match("[^/]+$") or f.path)
            out[#out + 1] = { title = (name:gsub("%.[%w]+$", "")), primaryFileType = (name:match("%.([%w]+)$") or ""):upper(), gz_path = f.path, gz_only_here = true }
        end
    end
    table.sort(out, function(a, b)
        local x, y = tostring(a.title):lower(), tostring(b.title):lower()
        if x ~= y then return x < y end
        return tostring(a.gz_path) < tostring(b.gz_path)
    end)
    return out
end

--- The book files under `dir` (two folders deep), { { path, name } }, Lib.MAX_FILES at most.
function Lib.files(dir)
    local out = {}
    local function walk(d, depth)
        local ok, iter, state = pcall(lfs.dir, d)
        if not ok then return end
        for name in iter, state do
            if #out >= Lib.MAX_FILES then return end
            if name:sub(1, 1) ~= "." then
                local p = d .. "/" .. name
                local mode = lfs.attributes(p, "mode")
                if mode == "file" then
                    local ext = name:match("%.([%w]+)$")
                    if ext and Lib.EXT[ext:lower()] and not name:match("%.sdr$") then out[#out + 1] = { path = p, name = name } end
                elseif mode == "directory" and depth < 2 and not name:match("%.sdr$") then
                    walk(p, depth + 1)
                end
            end
        end
    end
    if type(dir) == "string" then walk(dir, 0) end
    return out
end

--- The books of the page on screen that aren't on the Kindle (nor queued): a hold offers them all. Pure but for `here`.
function Lib.pageToGet(items, page, per, here)
    local out = {}
    for i = (page - 1) * per + 1, math.min(#items, page * per) do
        local b = items[i] and items[i].book
        if type(b) == "table" and b.id and not b.gz_path and not here(b) then out[#out + 1] = b end
    end
    return out
end

---------------------------------------------------------------- the page

local function sort_label()
    local Browser = require("gzreader_browser")
    local id = select(3, Browser.sortParams())
    for _i, d in ipairs(Browser.SORTS) do if d[1] == id then return d[2] end end
    return ""
end

--- The list on screen let go and the Library opened again (another order, filter or view).
function Lib.again(browser)
    local m = browser.menu
    if not m then return end
    if type(m.item_table) == "table" and m.item_table.gz_library and #(m.item_table_stack or {}) > 0 then
        local prev = table.remove(m.item_table_stack)
        m.item_table = prev
        m.title = prev.title or m.title
    end
    Lib.open(browser)
end

--- Sort, Show and View, in one box.
function Lib.choose(browser)
    local ButtonDialog = require("ui/widget/buttondialog")
    local Browser = require("gzreader_browser")
    local dialog
    local function set(key, value)
        UIManager:close(dialog)
        gs():saveSetting(key, value)
        Lib.again(browser)
    end
    local function mark(on, text) return (on and "\u{2713} " or "") .. text end
    local buttons = {}
    local row = {}
    for _i, d in ipairs(Lib.FILTERS) do
        row[#row + 1] = { text = mark(d[1] == Lib.filter(), d[2]), callback = function() set(Lib.FILTER, d[1]) end }
    end
    buttons[#buttons + 1] = row
    row = {}
    for _i, d in ipairs(Lib.VIEWS) do
        row[#row + 1] = { text = mark(d[1] == Lib.view(), d[2]), callback = function() set(Lib.VIEW, d[1]) end }
    end
    buttons[#buttons + 1] = row
    local cur = select(3, Browser.sortParams())
    row = {}
    for _i, d in ipairs(Browser.SORTS) do
        row[#row + 1] = { text = mark(d[1] == cur, d[2]), callback = function() set("gzreader_grimmory_sort", d[1]) end }
        if #row == 2 then buttons[#buttons + 1] = row; row = {} end
    end
    if #row > 0 then buttons[#buttons + 1] = row end
    local reverse = gs():isTrue("gzreader_grimmory_sort_reverse")
    buttons[#buttons + 1] = { { text = mark(reverse, _("Reverse order")), callback = function() set("gzreader_grimmory_sort_reverse", not reverse or nil) end } }
    dialog = ButtonDialog:new{ title = _("Library: show, view and sort"), buttons = buttons }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
end

--- The lines over the books: Search, and the one that says how they're sorted and shown (a tap changes it).
function Lib.header(browser, filter)
    local Browser = require("gzreader_browser")
    local header = {}
    if Browser.signedIn(browser) then
        header[#header + 1] = { gz_action = "search", text = T(_("Search %1…"), Browser.serverName(browser)), callback = function() browser:promptSearch() end }
    end
    header[#header + 1] = { gz_action = "library_options", text = Lib.summary(sort_label(), filter), callback = function() Lib.choose(browser) end }
    return header
end

--- A hold on a book of the Library: download it, or every book of this page that isn't here yet.
function Lib.hold(browser, entry)
    local book = entry and entry.book
    if type(book) ~= "table" or book.gz_path then return end
    local plugin, m = browser.plugin, browser.menu
    local Download = require("gzreader_download")
    local function here(b) return plugin:localPathFor(b.id) ~= nil or Download.isQueued(b.id) end
    local rest = Lib.pageToGet(m.item_table, m.page or 1, m.perpage or 9, here)
    local this_one = not here(book)
    if not this_one and #rest == 0 then return end
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function get(list)
        UIManager:close(dialog)
        require("gzreader_net").run(function()
            for _i, b in ipairs(list) do
                plugin:downloadAndOpen(b, m, { no_open = true, gz_net = true })
                if Download.isQueued(b.id) then browser:markQueued(b) end
            end
        end, { reason = "downloading books" })
    end
    local buttons = {}
    if this_one then buttons[#buttons + 1] = { { text = T(_("Download “%1”"), book.title or "?"), callback = function() get({ book }) end } } end
    if #rest > (this_one and 1 or 0) then
        buttons[#buttons + 1] = { { text = T(_("Download the %1 books on this page that aren't here"), #rest), callback = function() get(rest) end } }
    end
    if #buttons == 0 then return end
    dialog = ButtonDialog:new{ buttons = buttons }
    UIManager:show(dialog)
end

--- The Library's list, in the Catalog's browser.
function Lib.open(browser)
    local Browser = require("gzreader_browser")
    local plugin = browser.plugin
    local signed_in = Browser.signedIn(browser)
    local filter = signed_in and Lib.filter() or "device" -- (no server: what's here)
    local m = browser.menu
    if m and not m._gz_library_hold then
        m._gz_library_hold = true
        local orig = m.onMenuHold
        m.onMenuHold = function(menu, entry)
            if type(menu.item_table) == "table" and menu.item_table.gz_library and entry and entry.book then
                Lib.hold(browser, entry)
                return true
            end
            if orig then return orig(menu, entry) end
            return true
        end
    end
    local header = Lib.header(browser, filter)
    if filter == "device" then
        local books = Lib.localBooks(plugin.store and plugin.store.downloads, Lib.files(plugin:libraryDir()),
            function(p) return lfs.attributes(p, "mode") == "file" end)
        local items = {}
        for _i, h in ipairs(header) do items[#items + 1] = h end
        for _i, b in ipairs(books) do
            local item
            if b.gz_only_here then
                -- (a book that didn't come from the server: no cover of the server's; a tap opens it)
                item = { text = b.title, gz_title = b.title, mandatory = b.primaryFileType, book = b, callback = function() plugin:openBook(b.gz_path, browser.menu) end }
            else
                item = browser:bookItem(b)
            end
            items[#items + 1] = item
        end
        if #books == 0 then items[#items + 1] = { text = _("No books on this Kindle yet."), select_enabled = false } end
        items.gz_library = true
        browser:push(_("Library"), items)
        return
    end
    browser:openPaged(_("Library"), {}, nil, {
        header = header, library = true,
        keep = function(book) return Lib.keep(filter, plugin:localPathFor(book.id) ~= nil) end,
        reopen = function() Lib.open(browser) end,
        empty_text = filter == "server" and _("Every book of this page is on this Kindle.") or nil,
    })
end

return Lib
