--[[--
Settings → General → Storage: what GZreader keeps on the Kindle, and what's biggest.

Books (the GZreader folder: book files and their KOReader settings),
audiobooks (.audiobooks), music (.music), notes (the offline copy and the
attachments kept), the calendar (its offline copy), and covers and saved
lists (caches: rebuilt when needed). Books, audiobooks, music and notes open
on their largest ones; a book, an audiobook or an album tapped there is
deleted from the Kindle (asked first). The free space is the Kindle's own.

Measured in a background process (walking the folders takes a while on a
Kindle 3): the page shows "Measuring…" until it's done.
]]

local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Storage = { TOP = 15 }

local BOOK_EXT = {
    epub = true, pdf = true, mobi = true, azw = true, azw3 = true, kfx = true, fb2 = true, cbz = true, cbr = true,
    cb7 = true, djvu = true, txt = true, rtf = true, doc = true, docx = true, htm = true, html = true, xps = true,
    zip = true, part = true,
}

--- Bytes as "12.3 MB" (KB below 1 MB, GB from 1 GB).
function Storage.size(n)
    n = tonumber(n) or 0
    if n >= 1024 ^ 3 then return string.format("%.2f GB", n / 1024 ^ 3) end
    if n >= 1024 ^ 2 then return string.format("%.1f MB", n / 1024 ^ 2) end
    if n >= 1024 then return string.format("%d KB", math.floor(n / 1024 + 0.5)) end
    return string.format("%d B", n)
end

local function fileSize(p) return tonumber((lfs.attributes(p, "size"))) or 0 end

--- A folder's size (everything in it), and how many files.
function Storage.dirSize(path)
    local total, files = 0, 0
    local ok, iter, obj = pcall(lfs.dir, path)
    if not ok then return 0, 0 end
    for name in iter, obj do
        if name ~= "." and name ~= ".." then
            local p = path .. "/" .. name
            local a = lfs.symlinkattributes and lfs.symlinkattributes(p) or lfs.attributes(p)
            if a and a.mode == "directory" then
                local t, f = Storage.dirSize(p)
                total, files = total + t, files + f
            elseif a and a.mode == "file" then
                total, files = total + (tonumber(a.size) or 0), files + 1
            end
        end
    end
    return total, files
end

local function largest(items, n)
    table.sort(items, function(a, b) return a.bytes > b.bytes end)
    local out = {}
    for i = 1, math.min(n or Storage.TOP, #items) do out[i] = items[i] end
    return out
end

local function sum(items)
    local t = 0
    for _i, it in ipairs(items) do t = t + it.bytes end
    return t
end

--- Books: the book files in the GZreader folder (not the hidden audio and
--- music folders, nor the audiobooks' and albums' stand-ins), each with its
--- KOReader settings (<name>.sdr).
function Storage.books(plugin, lib)
    local skip = { Audiobooks = true, Music = true }
    local titles = {}
    for _id, e in pairs(plugin.store.downloads or {}) do
        if type(e) == "table" and e.path then titles[e.path] = e.title end
    end
    local items, by_stem, sdrs = {}, {}, {}
    local function walk(dir, top)
        local ok, iter, obj = pcall(lfs.dir, dir)
        if not ok then return end
        for name in iter, obj do
            if name:sub(1, 1) ~= "." and not (top and skip[name]) then
                local p = dir .. "/" .. name
                local mode = lfs.attributes(p, "mode")
                if mode == "directory" then
                    if name:match("%.sdr$") then
                        sdrs[#sdrs + 1] = { stem = dir .. "/" .. name:gsub("%.sdr$", ""), bytes = (Storage.dirSize(p)) }
                    else
                        walk(p, false)
                    end
                elseif mode == "file" then
                    local ext = name:match("%.([%w]+)$")
                    if ext and BOOK_EXT[ext:lower()] then
                        local partial = ext:lower() == "part"
                        local shown = titles[p] or name:gsub("%.part$", ""):gsub("%.[%w]+$", "")
                        local it = { name = partial and T(_("%1 (unfinished download)"), shown) or shown, bytes = fileSize(p), path = p }
                        items[#items + 1] = it
                        by_stem[(p:gsub("%.part$", ""):gsub("%.[%w]+$", ""))] = it
                    end
                end
            end
        end
    end
    walk(lib, true)
    local extra = 0
    for _i, s in ipairs(sdrs) do
        local it = by_stem[s.stem]
        if it then it.bytes = it.bytes + s.bytes else extra = extra + s.bytes end
    end
    return { bytes = sum(items) + extra, count = #items, items = largest(items) }
end

--- Audiobooks: each one's folder in .audiobooks (the audio, and what was
--- made from it for the Kindle), plus the stand-ins on the shelves.
function Storage.audiobooks(plugin, lib)
    local known = plugin.store.audiobooks or {}
    local items = {}
    local root = require("gzreader_places").audiobooks(lib .. "/.audiobooks")
    local ok, iter, obj = pcall(lfs.dir, root)
    if ok then
        for name in iter, obj do
            local p = root .. "/" .. name
            if name ~= "." and name ~= ".." and lfs.attributes(p, "mode") == "directory" then
                local e = known[name] or known[tonumber(name) or name] or {}
                items[#items + 1] = { name = type(e.title) == "string" and e.title or T(_("Audiobook %1"), name),
                    bytes = (Storage.dirSize(p)), id = name }
            end
        end
    end
    local stubs = Storage.dirSize(lib .. "/Audiobooks")
    return { bytes = sum(items) + stubs, count = #items, items = largest(items) }
end

--- Music: each album or playlist in .music, plus the stand-ins.
function Storage.music(plugin, lib)
    local items = {}
    local root = require("gzreader_places").music(lib .. "/.music")
    local Music
    pcall(function() Music = require("gzreader_music") end)
    local ok, iter, obj = pcall(lfs.dir, root)
    if ok then
        for name in iter, obj do
            local p = root .. "/" .. name
            if name ~= "." and name ~= ".." and lfs.attributes(p, "mode") == "directory" then
                local label = name
                local okc, c = pcall(function() return Music and Music.load(p, { any = true }) end)
                if okc and type(c) == "table" and type(c.title) == "string" then
                    label = c.title .. ((type(c.artist) == "string" and c.artist ~= "") and (" · " .. c.artist) or "")
                end
                items[#items + 1] = { name = label, bytes = (Storage.dirSize(p)), dir = p }
            end
        end
    end
    local stubs = Storage.dirSize(lib .. "/Music")
    return { bytes = sum(items) + stubs, count = #items, items = largest(items) }
end

--- A note's name: its first line, short.
function Storage.noteName(content)
    local line = tostring(content or ""):gsub("^%s+", ""):match("^[^\n]*") or ""
    line = line:gsub("^#+%s*", ""):gsub("%s+$", "")
    if line == "" then return _("(empty note)") end
    if #line > 48 then line = line:sub(1, 45):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…" end
    return line
end

--- Notes: the offline copy, and the attachments kept on the Kindle. Each
--- note: its text and its attachments.
function Storage.notes(data_dir, settings_dir)
    local Memos
    pcall(function() Memos = require("gzreader_memos") end)
    local Places = require("gzreader_places")
    local cache_file = Places.notes("notes.json", settings_dir .. "/gzreader-notes.json")
    local items = {}
    local cache = Memos and Memos.loadCache and Memos.loadCache() or nil
    for _i, m in ipairs(cache and cache.notes or {}) do
        local bytes = #tostring(m.content or "")
        for _j, att in ipairs(m.attachments or {}) do
            local okp, p = pcall(Memos.filePath, att)
            if okp and p then bytes = bytes + fileSize(p) end
        end
        items[#items + 1] = { name = Storage.noteName(m.content), bytes = bytes }
    end
    local files = Storage.dirSize(Places.notes("files", data_dir .. "/cache/gzreader-notes"))
        + Storage.dirSize(data_dir .. "/cache/gzreader-notes-small") -- (big pictures' small copies: gzreader_sticky.lua)
    return { bytes = fileSize(cache_file) + files, count = #items, items = largest(items) }
end

--- Everything, as plain values (it comes back from a background process).
function Storage.measure(plugin)
    local DataStorage = require("datastorage")
    local data_dir, settings_dir = DataStorage:getDataDir(), DataStorage:getSettingsDir()
    local lib = plugin:libraryDir()
    local out = {}
    out.books = Storage.books(plugin, lib)
    out.audiobooks = Storage.audiobooks(plugin, lib)
    out.music = Storage.music(plugin, lib)
    out.notes = Storage.notes(data_dir, settings_dir)
    out.calendar = { bytes = fileSize(settings_dir .. "/gzreader-calendar.json") }
    local caches = fileSize(settings_dir .. "/gzreader_index.json") + fileSize(settings_dir .. "/bookinfo_cache.sqlite3")
    for _i, d in ipairs({ "gzreader-thumbs", "gzreader-lists", "gzreader-covers", "gzreader-covers-bookorbit", "gz-covers", "gzreader-update" }) do
        caches = caches + (Storage.dirSize(data_dir .. "/cache/" .. d))
    end
    out.caches = { bytes = caches }
    local okd, du = pcall(function() return require("util").diskUsage(lib) end)
    if okd and type(du) == "table" and du.total then out.disk = { total = du.total, available = du.available } end
    return out
end

-- Settings rows' icons, per part: a glyph of ZenOS's common/inline_icon_map.lua,
-- one of ZenOS's icons (`name`, its icons/ folder) or one of GZreader's (`file`)
local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
Storage.ICONS = { free = { glyph = "settings_storage" }, books = { glyph = "reading" },
    audiobooks = { file = here .. "/icons/panel/readaloud.svg" }, music = { name = "tab_music" },
    notes = { name = "notes" }, calendar = { glyph = "calendar" }, caches = { glyph = "settings_covers" } }

-- `row` with part `key`'s icon
local function iconed(key, row)
    local icon = Storage.ICONS[key] or {}
    if icon.glyph then
        local ok, map = pcall(require, "common/inline_icon_map")
        row.icon_glyph = ok and type(map) == "table" and map[icon.glyph] or nil
    end
    row.icon_name, row.icon_file = icon.name, icon.file
    return row
end

--- The page's lines (pure: run_tests.lua). Each has an icon (`icon_glyph`)
--- and a part with things in it a submenu, for Settings → General → Storage.
--- `extra` (optional): { [part] = rows } put at the end of that part's
--- submenu after a line — the services' own lines about what they keep and
--- their Free up space rows (Storage.serviceRows), so one page frees it all.
function Storage.items(r, extra)
    extra = type(extra) == "table" and extra or {}
    local items = {}
    if r.disk then
        items[#items + 1] = iconed("free", { text = _("Free on this Kindle"), keep_menu_open = true,
            mandatory = T(_("%1 of %2"), Storage.size(r.disk.available), Storage.size(r.disk.total)), select_enabled = false })
    end
    local function group(key, label, counted, none)
        local g = r[key]
        if not g then return end
        local entry = iconed(key, { text = label, mandatory = Storage.size(g.bytes) })
        if counted and g.count then entry.mandatory = T(counted(g.count), g.count) .. " · " .. entry.mandatory end
        if g.items then
            local sub = {}
            for _i, it in ipairs(g.items) do
                local row = iconed(key, { text = it.name, mandatory = Storage.size(it.bytes), select_enabled = false,
                    keep_menu_open = true })
                if Storage.deletable(key, it) then
                    -- (a tap: delete it, asked first)
                    row.select_enabled = nil
                    row.callback = function() Storage.confirmDelete(key, it) end
                end
                sub[#sub + 1] = row
            end
            if #sub == 0 then sub[1] = iconed(key, { text = none, select_enabled = false, keep_menu_open = true }) end
            entry.sub_item_table = sub
        end
        local more = extra[key]
        if type(more) == "table" and #more > 0 then
            local sub = entry.sub_item_table or {}
            if sub[#sub] then sub[#sub].separator = true end
            for _i, row in ipairs(more) do sub[#sub + 1] = row end
            entry.sub_item_table = sub
        end
        if not entry.sub_item_table then
            entry.select_enabled = false
            entry.keep_menu_open = true
        end
        items[#items + 1] = entry
    end
    local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
    group("books", _("Books"), function(n) return N_("1 book", "%1 books", n) end, _("No books on this Kindle."))
    group("audiobooks", _("Audiobooks"), function(n) return N_("1 audiobook", "%1 audiobooks", n) end, _("No audiobooks on this Kindle."))
    -- (albums and playlists together; "12 albums and playlists · 1.2 GB" didn't fit on the row)
    group("music", _("Music"), function(n) return N_("1 downloaded", "%1 downloaded", n) end, _("No music on this Kindle."))
    group("notes", _("Notes"), function(n) return N_("1 note", "%1 notes", n) end, _("No notes on this Kindle."))
    group("calendar", _("Calendar"))
    group("caches", _("Covers and saved lists"))
    return items
end

--- Can a part's item be deleted from the page? Books (a file), audiobooks
--- (their folder's id) and music (an album's or playlist's folder).
function Storage.deletable(key, it)
    if key == "books" then return type(it.path) == "string" end
    if key == "audiobooks" then return it.id ~= nil end
    if key == "music" then return type(it.dir) == "string" end
    return false
end

--- After `it` of part `key` was deleted: it's taken out of the last
--- measurement (its size off the part, onto the free space), at once.
function Storage.dropItem(r, key, it)
    local g = r and r[key]
    if not g then return end
    for i = #(g.items or {}), 1, -1 do
        if g.items[i] == it then table.remove(g.items, i) end
    end
    g.bytes = math.max(0, (g.bytes or 0) - (it.bytes or 0))
    if g.count then g.count = math.max(0, g.count - 1) end
    if r.disk and r.disk.available then r.disk.available = r.disk.available + (it.bytes or 0) end
end

--- Deletes `it` of part `key` (asked first), then the page shows it gone
--- and measures again. Books: as from Home (its settings, history and
--- downloads list too); audiobooks and music: their folder and stand-in.
function Storage.confirmDelete(key, it)
    local plugin = Storage.plugin
    if not plugin then return end
    local UIManager = require("ui/uimanager")
    local function done()
        Storage.dropItem(Storage.last, key, it)
        require("gzreader_log").info("storage: deleted", key, Storage.size(it.bytes))
        if Storage.refresh then Storage.refresh() end
    end
    if key == "books" then
        return require("gzreader_homemenu").deleteBook(plugin, it.path, done)
    end
    local text
    if key == "audiobooks" then
        local ok_n, of = pcall(function() return require("gzreader_narratedopen").narrationOf(plugin, it.id) end)
        if ok_n and of then
            return UIManager:show(require("ui/widget/infomessage"):new{ text = T(_("This is the narration of the book “%1”, kept beside it so the book opens quickly. Delete the book to remove both."), it.name) })
        end
        text = T(_("Delete the audiobook “%1” from this Kindle? (%2)\n\nGrimmory keeps it and your listening position."), it.name, Storage.size(it.bytes))
    else
        text = T(_("Delete “%1” from this Kindle? (%2)\n\nIt stays on your server, to download again."), it.name, Storage.size(it.bytes))
    end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = text,
        ok_text = _("Delete"),
        ok_callback = function()
            if key == "audiobooks" then
                require("gzreader_audiobook").delete(plugin, it.id)
            else
                local Music = require("gzreader_music")
                local c = Music.load(it.dir, { any = true }) or { dir = it.dir }
                Music.delete(plugin, c)
            end
            pcall(function() require("gzreader_homemenu").refreshViews(it.dir or "") end)
            done()
            UIManager:show(require("ui/widget/infomessage"):new{ text = T(_("Deleted “%1”."), it.name), timeout = 2 })
        end,
    })
end

--- The services' own storage rows, for their parts of the page: Notes (what's
--- kept, changes waiting, Free up space), Calendar (events kept, last sync,
--- Free up space), Music (Remove all downloaded music). Until 1.32.0 each
--- was on its own page in Connections; those pages now link here
--- (Storage.linkItem). A service whose module fails is left out.
function Storage.serviceRows(plugin)
    local out = {}
    local function add(key, fn)
        local ok, rows = pcall(fn)
        if ok and type(rows) == "table" and #rows > 0 then out[key] = rows end
    end
    add("notes", function() return require("gzreader_notesettings").storageItems(plugin) end)
    add("calendar", function() return require("gzreader_calendar").storageItems(plugin) end)
    add("music", function() return require("gzreader_musictab").storageItems(plugin) end)
    return out
end

--- The parts' names on the page (Storage.items' labels), by part.
Storage.LABELS = { books = "Books", audiobooks = "Audiobooks", music = "Music", notes = "Notes", calendar = "Calendar" }

--- Opens Settings → General → Storage, and the part `key` in it when it's
--- measured already (the page measures again when it opens).
function Storage.open(key)
    local path = { { key = "_zen_settings_root", value = "general" }, { key = "text", value = _("Storage") } }
    if key and Storage.LABELS[key] then path[3] = { key = "text", value = _(Storage.LABELS[key]) } end
    local ok, zen = pcall(function() return require("gzreader_tabs").zen() end)
    if not (ok and zen) then return nil end
    local okp, page = pcall(function() return require("modules/settings/zen_settings_page").show(zen, { path = path }) end)
    return okp and page or nil
end

--- The row a service's settings page has for what it keeps on the Kindle
--- (Accounts and services → Books, Music, Notes, Calendar): its size from the
--- last measurement, and a tap opens its part of Settings → General → Storage.
function Storage.linkItem(key)
    return iconed(key, {
        text = _("Storage on this Kindle"),
        help_text = _("How much room this takes on the Kindle, and freeing it: Settings → General → Storage."),
        mandatory_func = function()
            local g = Storage.last and Storage.last[key]
            return g and g.bytes and Storage.size(g.bytes) or nil
        end,
        keep_menu_open = true,
        callback = function() Storage.open(key) end,
    })
end

--- The last measurement (shown at once the next time, then measured again).
Storage.last = nil
--- How the measuring runs (a test replaces it): fn in the background, then done(result, err).
function Storage._background(fn, done)
    require("gzreader_async").background(fn, done, "storage")
end

--- Settings → General → Storage: the parts as Settings rows (icons, sizes,
--- arrows into the biggest of each). `page` is the Settings page that shows
--- them: the rows are filled in there when measured (the last measurement,
--- or "Measuring…", until then).
function Storage.settingsItems(plugin, page)
    Storage.plugin = plugin
    local list = {}
    local function fill(items)
        for i = #list, 1, -1 do list[i] = nil end
        for i, it in ipairs(items) do list[i] = it end
        if page and not page._closed and page.item_table == list and page.updateItems then page:updateItems() end
    end
    fill(Storage.last and Storage.items(Storage.last, Storage.serviceRows(plugin))
        or { iconed("free", { text = _("Measuring…"), select_enabled = false, keep_menu_open = true }) })
    local tries = 0
    local function run()
        Storage._background(function() return Storage.measure(plugin) end, function(r, err)
            if type(r) ~= "table" then
                if err == "busy" and tries < 10 then
                    tries = tries + 1
                    return require("ui/uimanager"):scheduleIn(2, run)
                end
                require("gzreader_log").warn("storage: couldn't measure:", tostring(err))
                if not Storage.last then
                    fill({ { text = _("Couldn't measure the storage. Try again."), select_enabled = false, keep_menu_open = true } })
                end
                return
            end
            Storage.last = r
            fill(Storage.items(r, Storage.serviceRows(plugin)))
        end)
    end
    -- (something deleted from the page: shown gone at once, then measured again)
    Storage.refresh = function()
        if Storage.last then fill(Storage.items(Storage.last, Storage.serviceRows(plugin))) end
        tries = 0
        run()
    end
    run()
    return list
end

return Storage
