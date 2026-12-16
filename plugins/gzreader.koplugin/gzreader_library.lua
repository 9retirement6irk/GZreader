--[[--
The Library: Downloads and the Catalog as one page, while Home is the widget board
(gzreader_homeboard.lua). The Catalog tab is named Library there and opens on every
book of the server as covers (or a list), with what's on this Kindle marked; the
Downloads tab isn't among the pages.

Over the books, a row of drop-downs and keys (gzreader_covermenu.lua draws it and the books):
- the order (the Catalog's own, Browser.SORTS, and Reverse order);
- what's shown: All books, On this Kindle (also books that didn't come from the server),
  Not on this Kindle;
- Browse: Search, and the Catalog's lists (Libraries, Authors, Series, Genres…);
- a search key; Covers or List.
Covers are four across (three on a narrow screen), three rows; under each its name, how far
you are or "Read" and when you last read it, and a small device when it's on this Kindle.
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
    UNIFIED = "gzreader_library_unified", -- the Unified view (the quick panel's View): Downloads and the Catalog as the Library tab
    FILTERS = {
        { "all", _("All books") },
        { "device", _("On this Kindle") },
        { "server", _("Not on this Kindle") },
    },
    -- (the list first: what the Library opens as until Covers is chosen)
    VIEWS = { { "list_image_meta", _("List") }, { "mosaic_image", _("Covers") } },
    FORMAT = "gzreader_library_format",
    -- (a list of authors, series, genres, libraries…, opened from Browse: by name or by how many books)
    GROUP_SORT = "gzreader_library_group_sort",
    GROUP_REVERSE = "gzreader_library_group_reverse",
    GROUP_SORTS = { { "name", _("Name") }, { "count", _("Most books") } },
    -- (which kind of book: every format, e-books as EPUB, EPUBs with their own narration, audiobooks)
    FORMATS = { { "all", _("All formats") }, { "epub", _("EPUB") }, { "narrated", _("Narrated EPUB") }, { "audio", _("Audiobooks (M4B)") } },
    LETTERS = { "#", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z" },
    STRIP = 30, -- the A–Z strip's width (before scaling)
    EXT = { epub = true, pdf = true, mobi = true, azw3 = true, azw = true, fb2 = true, cbz = true, cbr = true, txt = true, djvu = true, kepub = true },
    MAX_FILES = 2000, -- other files looked at in the books folder
    ROWS = 3,
    BAR = 46, -- the row of drop-downs' height (before scaling)
}

local function gs() return rawget(_G, "G_reader_settings") end

--- Is the Library in the Catalog's place? (While Home is the widget board.)
--- Downloads and the Catalog as one Library tab: while Home is the widget board, or with the
--- Unified view chosen (the quick panel's View).
function Lib.enabled()
    if Lib.unified() then return true end
    local ok, HB = pcall(require, "gzreader_homeboard")
    return ok and type(HB) == "table" and HB.enabled() == true
end

--- The Unified view: chosen?
function Lib.unified()
    local s = gs()
    return s ~= nil and s:isTrue(Lib.UNIFIED)
end

--- Which tab is on screen, as far as the Library cares: "library" (the Catalog's tab, as itself or as
--- the Library), "downloads" (the file manager's own list), or nil (Home, another tab, a book).
function Lib.tabShowing()
    local ok, where = pcall(function()
        local Browser = require("gzreader_browser")
        local stack = UIManager._window_stack or {}
        local top = stack[#stack] and stack[#stack].widget
        local b = Browser.current
        if b and not b.closed and b.menu and top == b.menu and (b.section or "books") == "books" then return "library" end
        local FileManager = require("apps/filemanager/filemanager")
        if FileManager.instance and top == FileManager.instance then
            local okh, HB = pcall(require, "gzreader_homeboard")
            if okh and HB.atHome() then return nil end
            return "downloads"
        end
        return nil
    end)
    return ok and where or nil
end

--- Choose (or leave) the Unified view. The tab bar is made again (Downloads leaves it, the Catalog's
--- tab is named Library; or the other way round), and from Downloads or the Catalog's tab the
--- Library (or the Catalog) is opened in its place. True when it changed.
function Lib.setUnified(on)
    local s = gs()
    if not s then return false end
    on = on and true or false
    if Lib.unified() == on then return false end
    local was_enabled = Lib.enabled()
    local where = Lib.tabShowing()
    if on then s:makeTrue(Lib.UNIFIED) else s:makeFalse(Lib.UNIFIED) end
    require("gzreader_log").info("library: the Unified view", on and "on" or "off")
    if Lib.enabled() == was_enabled then return true end -- (Home is the widget board: the Library is there either way)
    local ok, err = pcall(function()
        local reinject, open = rawget(_G, "__ZEN_UI_REINJECT_FM_NAVBAR"), rawget(_G, "__ZEN_UI_NAVBAR_OPEN_TAB")
        if type(reinject) == "function" then reinject() end
        if where and type(open) == "function" then
            local b = require("gzreader_browser").current
            -- (the tab's page is made for one or the other when it opens: closed, and opened again)
            if where == "library" and b and not b.closed and b.menu then UIManager:close(b.menu) end
            open("ct_grimmory")
        end
    end)
    if not ok then require("gzreader_log").warn("library: the tabs not made again:", tostring(err)) end
    return true
end

local function one_of(list, id)
    for _i, d in ipairs(list) do if d[1] == id then return d end end
    return list[1]
end

function Lib.filter() return one_of(Lib.FILTERS, gs() and gs():readSetting(Lib.FILTER))[1] end
function Lib.filterLabel(id) return one_of(Lib.FILTERS, id or Lib.filter())[2] end
function Lib.view() return one_of(Lib.VIEWS, gs() and gs():readSetting(Lib.VIEW))[1] end
function Lib.viewLabel(id) return one_of(Lib.VIEWS, id or Lib.view())[2] end

function Lib.format() return one_of(Lib.FORMATS, gs() and gs():readSetting(Lib.FORMAT))[1] end
function Lib.formatLabel(id) return one_of(Lib.FORMATS, id or Lib.format())[2] end

--- The formats a book comes in, for its line in the list (pure): every one the server names
--- ("EPUB · M4B"), an EPUB known to carry its own narration as "Narrated EPUB"; an audiobook's
--- files as they are (M4B, MP3…), "Audiobook" when the server doesn't say.
function Lib.formatsText(book, narrated)
    if type(book) ~= "table" then return "" end
    local out, seen = {}, {}
    local function add(f)
        f = tostring(f or ""):upper()
        if f == "" or seen[f] then return end
        seen[f] = true
        if f == "EPUB" and narrated then f = _("Narrated EPUB")
        elseif f == "AUDIOBOOK" then f = _("Audiobook") end
        out[#out + 1] = f
    end
    add(book.primaryFileType)
    for _i, f in ipairs(type(book.formats) == "table" and book.formats or {}) do add(f) end
    -- (an audiobook whose files are named: those, not the word)
    if #out > 1 and seen.AUDIOBOOK then
        for i, f in ipairs(out) do if f == _("Audiobook") then table.remove(out, i); break end end
    end
    return table.concat(out, " \u{00B7} ")
end

--- Is a book of this format? (pure) `narrated`: true, false, or nil when it isn't known.
function Lib.keepFormat(format, book, narrated)
    local t = type(book) == "table" and tostring(book.primaryFileType or ""):upper() or ""
    if format == "epub" then return t == "EPUB" end
    if format == "narrated" then return t == "EPUB" and narrated == true end
    if format == "audio" then return t == "AUDIOBOOK" end
    return true
end

--- What the Kindle knows of narration: store.narrated_known[id] = true / false (asked of BookOrbit
--- once a book), and the narrated EPUBs that are on the Kindle.
function Lib.narratedKnown(plugin, book)
    local store = plugin and plugin.store or {}
    local id = type(book) == "table" and book.id
    if type(book) == "table" and book.gz_narrated ~= nil then return book.gz_narrated == true end
    local known = type(store.narrated_known) == "table" and store.narrated_known[tostring(id)]
    if known ~= nil then return known end
    local path = type(book) == "table" and book.gz_path or (plugin and id and plugin.localPathFor and plugin:localPathFor(id))
    if path then
        for _k, e in pairs(type(store.audiobooks) == "table" and store.audiobooks or {}) do
            if type(e) == "table" and e.narrated == path then return true end
        end
    end
    return nil
end

--- Is a book shown under `filter`? `here`: it's on this Kindle. Pure.
function Lib.keep(filter, here)
    if filter == "device" then return here == true end
    if filter == "server" then return here ~= true end
    return true
end

---------------------------------------------------------------- the lists Browse opens

--- Is `items` a list of groups (authors, series, genres, libraries, collections, magazines) rather
--- than of books? Pure.
function Lib.isGroupList(items)
    local groups = false
    for _i, e in ipairs(type(items) == "table" and items or {}) do
        if type(e) == "table" then
            if type(e.book) == "table" then return false end
            if e.gz_kind ~= nil then groups = true end
        end
    end
    return groups
end

function Lib.groupSort() return one_of(Lib.GROUP_SORTS, gs() and gs():readSetting(Lib.GROUP_SORT))[1] end
function Lib.groupSortLabel(id) return one_of(Lib.GROUP_SORTS, id or Lib.groupSort())[2] end

local function nameKey(e)
    return tostring(e.sort_key or e.gz_name or e.text or ""):lower()
end

--- A list of groups in order (pure): its rows that aren't groups (Search…, Refresh…) first as they
--- were, then the groups by name, or by how many books ("count": the most first, then by name);
--- `reverse` turns the groups round. A new table; the list's own fields are kept.
function Lib.sortGroups(items, by, reverse)
    local top, groups = {}, {}
    for _i, e in ipairs(items or {}) do
        if type(e) == "table" and e.gz_kind ~= nil then groups[#groups + 1] = e else top[#top + 1] = e end
    end
    local pos = {}
    for i, e in ipairs(groups) do pos[e] = i end
    table.sort(groups, function(a, b)
        if by == "count" then
            local x, y = tonumber(a.gz_count) or 0, tonumber(b.gz_count) or 0
            if x ~= y then return x > y end
        end
        local x, y = nameKey(a), nameKey(b)
        if x ~= y then return x < y end
        return pos[a] < pos[b]
    end)
    if reverse then
        local n = #groups
        for i = 1, math.floor(n / 2) do groups[i], groups[n + 1 - i] = groups[n + 1 - i], groups[i] end
    end
    local out = {}
    for k, v in pairs(items or {}) do if type(k) ~= "number" then out[k] = v end end
    for _i, e in ipairs(top) do out[#out + 1] = e end
    for _i, e in ipairs(groups) do out[#out + 1] = e end
    return out
end

--- The value a book is put in order by, for Browser.SORTS' ids (pure): text, or a number; nil when
--- the book doesn't say (it goes after the others).
function Lib.sortValue(book, id)
    if type(book) ~= "table" then return nil end
    if id == "title" then return tostring(book.title or ""):lower() end
    if id == "added" then return Lib.timeOf(book.addedOn) end
    if id == "lastread" then return Lib.timeOf(book.lastReadTime) end
    if id == "series" then return book.seriesName and (tostring(book.seriesName):lower() .. string.format("\0%09.3f", tonumber(book.seriesNumber) or 0)) or nil end
    if id == "rating" then return tonumber(book.personalRating) end
    if id == "goodreads" then return tonumber(book.goodreadsRating) end
    if id == "published" then return Lib.timeOf(book.publishedDate) end
    if id == "pages" then return tonumber(book.pageCount) end
    return nil
end

--- A list of books, as it was fetched, put in order here (pure: for the lists the server can't be
--- asked to sort, Continue reading, Recently added, a magazine's issues): `id` one of Browser.SORTS'
--- ids, `dir` "asc" or "desc" (its own direction, or turned round). Rows that aren't books stay first.
--- A new table; the list's own fields are kept.
function Lib.sortBooks(items, id, dir)
    local top, books = {}, {}
    for _i, e in ipairs(items or {}) do
        if type(e) == "table" and type(e.book) == "table" then books[#books + 1] = e else top[#top + 1] = e end
    end
    local pos, val = {}, {}
    for i, e in ipairs(books) do pos[e], val[e] = i, Lib.sortValue(e.book, id) end
    table.sort(books, function(a, b)
        local x, y = val[a], val[b]
        if x ~= nil and y ~= nil and type(x) == type(y) and x ~= y then
            if dir == "desc" then return x > y end
            return x < y
        end
        if (x ~= nil) ~= (y ~= nil) then return x ~= nil end -- (what doesn't say: after)
        return pos[a] < pos[b]
    end)
    local out = {}
    for k, v in pairs(items or {}) do if type(k) ~= "number" then out[k] = v end end
    for _i, e in ipairs(top) do out[#out + 1] = e end
    for _i, e in ipairs(books) do out[#out + 1] = e end
    return out
end

--- A list of books with only those `keep(book)` says yes to (pure); rows that aren't books stay.
--- When every book is left out: `none` (a line saying so) in their place. A new table.
function Lib.keepBooks(items, keep, none)
    local out, had, kept = {}, false, false
    for k, v in pairs(items or {}) do if type(k) ~= "number" then out[k] = v end end
    for _i, e in ipairs(items or {}) do
        if type(e) == "table" and type(e.book) == "table" then
            had = true
            if keep(e.book) then out[#out + 1] = e; kept = true end
        else
            out[#out + 1] = e
        end
    end
    if had and not kept and none then out[#out + 1] = { text = none, select_enabled = false } end
    return out
end

--- What a list Browse opened shows, as the row of keys says: the order (a list of groups: by name
--- or how many books; a list of books the server can't sort: put in order here) and what's shown
--- (All books, On this Kindle, Not on this Kindle; the format). The list as it came is kept with it
--- (`gz_unfiltered`), so another choice starts again from all of it.
function Lib.arrange(browser, items)
    local src = type(items) == "table" and items.gz_unfiltered or items
    if type(src) ~= "table" then return items end
    local out
    if Lib.isGroupList(src) then
        out = Lib.sortGroups(src, Lib.groupSort(), gs() and gs():isTrue(Lib.GROUP_REVERSE))
    else
        local Browser = require("gzreader_browser")
        out = src
        if not src.gz_reopen then
            -- (the server sorts what it can: the lists it can't, here)
            local dir, id = select(2, Browser.sortParams())
            out = Lib.sortBooks(src, id, dir)
        end
        local filter = Browser.signedIn(browser) and Lib.filter() or "all"
        local format = Lib.format()
        if filter ~= "all" or format ~= "all" then
            local plugin = browser and browser.plugin
            out = Lib.keepBooks(out, function(b)
                local here = b.gz_path ~= nil or (b.id ~= nil and plugin and plugin.localPathFor and plugin:localPathFor(b.id) ~= nil) or false
                return Lib.keep(filter, here) and Lib.keepFormat(format, b, plugin and Lib.narratedKnown(plugin, b))
            end, filter == "device" and _("None of these on this Kindle.") or _("None of these here."))
        end
    end
    if out == src then
        out = {}
        for k, v in pairs(src) do out[k] = v end
    end
    -- (the list's own Search… and Refresh… go to the Browse key: the list holds what it lists)
    local acts, kept = {}, {}
    for _i, e in ipairs(out) do
        if type(e) == "table" and e.book == nil and Lib.ACTIONS[e.gz_action] and e.callback then acts[#acts + 1] = e else kept[#kept + 1] = e end
    end
    if #acts > 0 then
        for i = #out, 1, -1 do out[i] = nil end
        for i, e in ipairs(kept) do out[i] = e end
    end
    out.gz_actions = acts
    out.gz_unfiltered = src
    return out
end
Lib.ACTIONS = { search = true, refresh = true }

--- A list's name as shown (pure): without " · saved" (a saved copy shown until the fresh one comes).
function Lib.listName(title)
    if type(title) ~= "string" then return title end
    local tail = " \u{00B7} " .. _("saved")
    if #title > #tail and title:sub(-#tail) == tail then return title:sub(1, -#tail - 1) end
    return title
end

--- An author's initials for the place of a photo the server hasn't got (pure): "AM", "T", "#".
function Lib.initials(name)
    local out = {}
    for word in tostring(name or ""):gmatch("[^%s%.%-]+") do
        local c = word:match("^[%z\1-\127\194-\244][\128-\191]*")
        if c and c:match("^[%a\128-\255]") and #out < 2 then out[#out + 1] = c:upper() end
    end
    if #out == 0 then return "#" end
    -- (the first and the last word's: "Ursula K Le Guin" → "UG")
    if #out == 2 then
        local last
        for word in tostring(name):gmatch("[^%s%.%-]+") do last = word end
        local c = last and last:match("^[%z\1-\127\194-\244][\128-\191]*")
        if c and c:match("^[%a\128-\255]") then out[2] = c:upper() end
    end
    return table.concat(out)
end

--- The name of the list Browse opened that's showing (what the Browse key says), or nil in the Library itself.
function Lib.subName(m)
    if not (m and type(m.item_table) == "table" and m.item_table.gz_library_sub) then return nil end
    return Lib.listName(m.item_table.gz_list_title or m._gz_status_title or m.title)
end

--- What the page's one line of settings says: "Title · All books". Pure.
function Lib.summary(sort_label, filter)
    return tostring(sort_label or "") .. " \u{00B7} " .. Lib.filterLabel(filter)
end

--- Covers across (pure): four, three on a screen too narrow for four.
function Lib.cols(width, scale)
    return (tonumber(width) or 0) >= 560 * (scale or 1) and 4 or 3
end

--- A time as the servers send it ("2026-10-25T14:03:00Z", or seconds) → seconds, or nil. Pure.
function Lib.timeOf(v)
    if type(v) == "number" then return v > 0 and v or nil end
    local y, mo, d = tostring(v or ""):match("^(%d%d%d%d)-(%d%d)-(%d%d)")
    if not y then return nil end
    return os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = 12 })
end

--- When a book was last read, short (pure): "Oct 25" this year, "Oct 2025" before.
function Lib.dateText(at, now)
    at = Lib.timeOf(at)
    if not at then return nil end
    if os.date("%Y", at) == os.date("%Y", now or os.time()) then
        return os.date("%b ", at) .. tostring(tonumber(os.date("%d", at)))
    end
    return os.date("%b %Y", at)
end

--- What's under a cover (pure): `bold` ("4%", "<1%", "Read", or nil for a book not begun), `rest`
--- (when it was last read; a book not begun: who wrote it), `share` (0-1 for its track, nil when
--- there's none to draw). `st` = { percent = 0-100, read = true/false, last = time }.
function Lib.caption(book, st, now)
    st = st or {}
    local pct = tonumber(st.percent) or 0
    local when = Lib.dateText(st.last, now)
    if st.read or pct >= 99.5 then return { bold = _("Read"), rest = when } end
    if pct > 0 then
        return { bold = pct < 1 and "<1%" or (math.floor(pct + 0.5) .. "%"), rest = when, share = pct / 100 }
    end
    local authors = type(book) == "table" and type(book.authors) == "table" and book.authors[1] or nil
    return { rest = when or authors }
end

--- How far a book is (for Lib.caption): the server's numbers, or this Kindle's own when the book
--- is here and has been opened (`here` = { percent, read, last } from Lib.localState, or nil).
function Lib.stateOf(book, here)
    local st = { percent = tonumber(book.readProgress), read = book.readStatus == "READ", last = Lib.timeOf(book.lastReadTime) }
    if type(here) == "table" then
        if here.percent and here.percent > (st.percent or 0) then st.percent = here.percent end
        if here.read then st.read = true end
        if here.last and here.last > (st.last or 0) then st.last = here.last end
    end
    return st
end

--- The books on this Kindle in the order chosen (pure): "title" as they came (Lib.localBooks'),
--- "added" the newest file first, "lastread" the last opened first (never opened: after, by title);
--- any other order: by title. `info(book)` → { added = time, last = time }. `reverse` turns it round.
function Lib.sortLocal(books, sort_id, reverse, info)
    local out = {}
    for i, b in ipairs(books or {}) do out[i] = b end
    if sort_id == "added" or sort_id == "lastread" then
        local key, at = sort_id == "added" and "added" or "last", {}
        for i, b in ipairs(out) do
            local inf = info and info(b) or {}
            at[b] = { tonumber(inf[key]) or 0, i }
        end
        table.sort(out, function(a, b)
            if at[a][1] ~= at[b][1] then return at[a][1] > at[b][1] end
            return at[a][2] < at[b][2]
        end)
    end
    if reverse then
        local n = #out
        for i = 1, math.floor(n / 2) do out[i], out[n + 1 - i] = out[n + 1 - i], out[i] end
    end
    return out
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
function Lib.files(dir, skip)
    local out = {}
    local function walk(d, depth)
        if skip and d == skip then return end -- (the audiobooks' stand-in files: not books)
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

---------------------------------------------------------------- the list that scrolls, and A–Z

--- The letter a name is filed under (pure): its first letter or digit, "#" for anything but A–Z.
function Lib.letterOf(name)
    name = tostring(name or "")
    -- (spaces, punctuation and curly quotes before it don't count)
    local before
    repeat
        before = #name
        name = name:gsub("^[%s%p]+", ""):gsub("^\226\128[\128-\191]", "")
    until #name == before
    local c = name:sub(1, 1):upper()
    return c:match("^[A-Z]$") and c or "#"
end

local function rank(letter)
    if letter == "#" then return 0 end
    return letter:byte() - 64
end

--- Where to go for a letter in a list in name order (pure): the index of the first book filed at
--- or after it (`reverse`: at or before it, the list running Z to A); with none, the last book.
--- nil for a list with no books. `items`: the menu's rows (a book's has `book`).
--- The name an entry is filed under: a book's title; a group's name (an author, a series, a magazine:
--- lists Browse opens); nil for a line that is neither (Search…, Load more…, a message).
function Lib.nameOf(it, by_series)
    if type(it) ~= "table" then return nil end
    if type(it.book) == "table" then
        -- (in Series order a book is filed under its series, as the list runs; one in no series under its title)
        if by_series and type(it.book.seriesName) == "string" and it.book.seriesName ~= "" then return it.book.seriesName end
        return it.gz_title or it.book.title or it.text
    end
    if it.callback and it.gz_action == nil and it.select_enabled ~= false and type(it.text) == "string" then return it.text end
    return nil
end

function Lib.letterIndex(items, letter, reverse)
    local want, last = rank(letter), nil
    for i, it in ipairs(items or {}) do
        local name = Lib.nameOf(it)
        if name then
            local r = rank(Lib.letterOf(name))
            if (not reverse and r >= want) or (reverse and r <= want) then return i end
            last = i
        end
    end
    return last
end

--- The first book to show after moving `by` books on (back when negative), kept inside a list of
--- `n` of which `per` fit (pure). `across` (covers): how many are in a row; the first shown is
--- then always a row's first, and the last row of covers can come up to the top row's place only
--- as far as the screen stays full.
function Lib.scrollTop(top, by, n, per, across)
    across = across or 1
    local rows_all, rows_fit = math.ceil(n / across), math.max(1, math.floor(per / across))
    local last_top = math.max(0, rows_all - rows_fit) * across + 1
    local want = math.max(1, math.min(last_top, (top or 1) + by))
    return math.floor((want - 1) / across) * across + 1
end

--- A swipe down that starts at the top of the screen opens the quick panel (ZenOS's
--- menu_top_swipe: the top 14%): the Library's list leaves it alone.
function Lib.fromTop(ges, screen_h)
    return type(ges) == "table" and ges.direction == "south" and type(ges.pos) == "table"
        and type(ges.pos.y) == "number" and ges.pos.y < (screen_h or 0) * 0.14
end

--- How many rows a swipe of `distance` pixels moves a list of rows `row_h` high (pure): at least one.
function Lib.rowsOf(distance, row_h)
    return math.max(1, math.floor((tonumber(distance) or 0) / math.max(1, row_h) + 0.5))
end

--- The first and last letters of a server page's books (pure): of the names in `content`.
function Lib.pageLetters(content)
    local first, last
    for _i, b in ipairs(type(content) == "table" and content or {}) do
        if type(b) == "table" and b.title then
            local l = Lib.letterOf(b.title)
            first = first or l
            last = l
        end
    end
    return first, last
end

--- The server's page that holds the first book filed at or after `letter`, found by halving:
--- ask(page, function(first, last) end) answers a page's first and last letters (nil, nil when it
--- can't be read); done(page or nil, how many pages were asked). The list is in name order
--- (`reverse`: Z to A). At most a handful of pages are asked for (log2 of the library's).
function Lib.findLetterPage(ask, pages, letter, reverse, done)
    local want = rank(letter)
    local lo, hi, asked = 0, math.max(0, (tonumber(pages) or 1) - 1), 0
    local function before(l) -- is everything up to a page's last book still short of the letter?
        local r = rank(l)
        if reverse then return r > want end
        return r < want
    end
    local function step()
        if lo >= hi then return done(lo, asked) end
        local mid = math.floor((lo + hi) / 2)
        asked = asked + 1
        ask(mid, function(_first, last)
            if not last then return done(nil, asked) end
            if before(last) then lo = mid + 1 else hi = mid end
            step()
        end)
    end
    step()
end

--- Is the A–Z strip shown? In name order (the only order letters mean anything in), over the list
--- and over the covers alike.
--- The A–Z strip: beside every list of the Library, whatever its order.
function Lib.hasLetters() return true end

--- The order chosen: its id ("title", "series", "added"…).
function Lib.order()
    local ok, id = pcall(function() return select(3, require("gzreader_browser").sortParams()) end)
    return ok and id or "title"
end

--- What runs down the right of a list (pure): "letters" (A–Z) where the list runs by name, in Title
--- or Series order, or a list of names (authors, series, magazines); "bar" (a scroll bar) in any
--- other order (by date, rating, pages…), where a letter would lead nowhere in particular.
function Lib.stripKind(order, has_books)
    if not has_books or order == "title" or order == "series" then return "letters" end
    return "bar"
end

--- Does a list have books in it (not only names to open)?
function Lib.hasBooks(items)
    for _i, it in ipairs(type(items) == "table" and items or {}) do
        if type(it) == "table" and type(it.book) == "table" then return true end
    end
    return false
end

--- The scroll bar's thumb (pure): where it starts and how long it is, in a track `h` px tall, with
--- entries `top`…`top + shown - 1` of `n` on screen. At least `least` px long.
function Lib.barThumb(top, shown, n, h, least, across)
    n = math.max(1, n or 1)
    shown = math.max(1, math.min(n, shown or 1))
    local len = math.max(math.min(h, least or 0), math.floor(h * shown / n + 0.5))
    -- (the last place the list can start at: its last screenful, of whole rows)
    local last = Lib.scrollTop(n, 0, n, shown, across or 1)
    if n <= shown or last <= 1 then return 0, h end
    local at = math.floor((h - len) * ((top or 1) - 1) / (last - 1) + 0.5)
    return math.max(0, math.min(h - len, at)), len
end

--- The entry to put first for a touch `y` px down the bar (pure): the thumb's middle goes under the
--- finger; a whole row of `across`, and never past the last screenful.
function Lib.barTop(y, h, n, shown, across, least)
    n = math.max(1, n or 1)
    shown = math.max(1, math.min(n, shown or 1))
    if n <= shown then return 1 end
    local len = select(2, Lib.barThumb(1, shown, n, h, least, across))
    local f = math.max(0, math.min(1, (y - len / 2) / math.max(1, h - len)))
    local last = Lib.scrollTop(n, 0, n, shown, across or 1)
    return Lib.scrollTop(math.floor(f * (last - 1) + 0.5) + 1, 0, n, shown, across or 1)
end

--- The bar touched: the list goes there.
function Lib.scrollTo(browser, top)
    local m = browser and browser.menu
    if not m or type(m.item_table) ~= "table" or not m.item_table.gz_library then return end
    if m._gz_top == top then return end
    m._gz_top = top
    m.page = math.floor((top - 1) / (m.perpage or 6)) + 1
    m._gz_letter, m._gz_letter_top = nil, nil
    m:updateItems(1, true)
end

--- Is the order by title (a list of books then runs A to Z, and a server's can be searched by halves)?
function Lib.titleOrder()
    local ok, id = pcall(function() return select(3, require("gzreader_browser").sortParams()) end)
    return ok and id == "title"
end

--- The first entry filed under exactly `letter`, in a list in any order (pure); nil when there is none.
function Lib.letterFind(items, letter, by_series)
    local want = rank(letter)
    for i, it in ipairs(items or {}) do
        local name = Lib.nameOf(it, by_series)
        if name and rank(Lib.letterOf(name)) == want then return i end
    end
    return nil
end

--- Where a letter leads in the list as loaded (pure): the first entry under it; in a list that runs
--- A to Z (`sorted`), with none under it, the next one along.
function Lib.letterPlace(items, letter, sorted, reverse, by_series)
    return Lib.letterFind(items, letter, by_series) or (sorted and not by_series and Lib.letterIndex(items, letter, reverse)) or nil
end

--- A letter of the strip chosen: the list goes to the first book filed there. What's on this Kindle
--- is all in the list; the server's list is looked through by halves (a few requests), then shown
--- from the page that holds it.
function Lib.jump(browser, letter)
    local m = browser.menu
    local items = m and m.item_table
    if type(items) ~= "table" or not items.gz_library then return end
    local reverse = gs():isTrue("gzreader_grimmory_sort_reverse")
    local st = items.gz_paged
    -- (a list of names, authors or series, runs A to Z; a list of books does in Title order)
    local books = false
    for _i, it in ipairs(items) do if type(it) == "table" and type(it.book) == "table" then books = true break end end
    local sorted = Lib.titleOrder() or not books
    local function show(list)
        local at = Lib.letterPlace(list, letter, sorted, reverse, books and Lib.order() == "series")
        if not at then
            return UIManager:show(require("ui/widget/infomessage"):new{ timeout = 3, text = (books and not sorted and type(st) == "table" and (tonumber(st.total) or 1) > 1)
                and T(_("Nothing loaded here starts with %1. In Title order the letters look through the whole list."), letter)
                or T(_("Nothing here starts with %1."), letter) })
        end
        -- (the list starts at that book; the covers show the page that holds it)
        -- (the list starts at that book; the covers at the row that holds it, the strip marking the letter asked for)
        m._gz_top = at
        m.page = math.floor((at - 1) / (m.perpage or 6)) + 1
        m._gz_letter = Lib.view() ~= "list_image_meta" and letter or nil
        m._gz_letter_top = nil
        m:updateItems(1, true)
    end
    if type(st) ~= "table" or (tonumber(st.total) or 1) <= 1 or not Lib.titleOrder() then return show(items) end
    local Log = require("gzreader_log")
    local InfoMessage = require("ui/widget/infomessage")
    local msg = InfoMessage:new{ text = T(_("Looking for %1…"), letter) }
    UIManager:show(msg)
    local Async = require("gzreader_async")
    local kept = {} -- (a page asked for is kept: the one it ends on is shown without asking again)
    Lib.findLetterPage(function(page, answer)
        Async.run(browser.api, function() return st.spec.fetch(page) end, function(data)
            if type(data) ~= "table" then return answer(nil, nil) end
            kept[page] = data
            answer(Lib.pageLetters(data.content))
        end, "library letter")
    end, st.total, letter, reverse, function(page, asked)
        local function finish(data)
            UIManager:close(msg)
            if browser.closed or browser.menu ~= m or m.item_table ~= items then return end
            if type(data) ~= "table" then return browser.plugin:showError(_("Couldn't look that letter up. Is Wi-Fi on?")) end
            local list = {}
            for _i, entry in ipairs(type(data.content) == "table" and data.content or {}) do
                local item = type(entry) == "table" and st.spec.to_item(entry) or nil
                if item then list[#list + 1] = item end
            end
            st.pages, st.first, st.last = { [page] = list }, page, page
            st.next_of = { [page] = data.hasNext == true }
            st.total = tonumber(data.totalPages) or st.total
            local fresh = browser:pagedItems(st)
            Log.info("library: jumped to a letter, server page", page + 1, "of", st.total, "after asking for", asked)
            m._gz_top = nil
            browser:replace(st.spec.title, fresh)
            items = fresh
            show(fresh)
        end
        if not page then return finish(nil) end
        if kept[page] then return finish(kept[page]) end
        Async.run(browser.api, function() return st.spec.fetch(page) end, finish, "library letter")
    end)
end

---------------------------------------------------------------- the page

local function sort_label()
    local Browser = require("gzreader_browser")
    local id = select(3, Browser.sortParams())
    for _i, d in ipairs(Browser.SORTS) do if d[1] == id then return d[2] end end
    return ""
end

--- The list on screen let go and the Library opened again (another order, filter or view).
function Lib.again(browser, what)
    local m = browser.menu
    if not m then return end
    local items = m.item_table
    if type(items) == "table" and items.gz_library_sub then
        -- a list Browse opened: fetched again in the new order where it's a server's book list, else drawn again
        if what ~= "view" and items.gz_reopen and #(m.item_table_stack or {}) > 0 then return browser:resort() end
        m._gz_top = nil
        return m:switchItemTable(m._gz_status_title or m.title, items)
    end
    if type(m.item_table) == "table" and m.item_table.gz_library and #(m.item_table_stack or {}) > 0 then
        local prev = table.remove(m.item_table_stack)
        m.item_table = prev
        m.title = prev.title or m.title
    end
    Lib.open(browser)
end

--- A book file's own record on this Kindle: { percent = 0-100, read, last = when last opened },
--- kept while the Library is open (a page of covers asks for its books only).
local states, history
function Lib.localState(path)
    if type(path) ~= "string" then return nil end
    if states == nil then states = {} end
    if states[path] ~= nil then return states[path] or nil end
    local st = false
    pcall(function()
        local DocSettings = require("docsettings")
        if not DocSettings:hasSidecarFile(path) then return end
        local ds = DocSettings:open(path)
        local pct = tonumber(ds:readSetting("percent_finished"))
        local summary = ds:readSetting("summary")
        st = { percent = pct and pct * 100 or nil, read = type(summary) == "table" and summary.status == "complete" }
    end)
    if history == nil then
        history = {}
        pcall(function()
            for _i, h in ipairs(require("readhistory").hist or {}) do
                if h.file and h.time then history[h.file] = h.time end
            end
        end)
    end
    if history[path] then
        st = st or {}
        st.last = history[path]
    end
    states[path] = st
    return st or nil
end
--- (a book read since: asked again the next time the Library is drawn from the start)
function Lib.forget() states, history = nil, nil end

--- One of the drop-downs: `rows` = { { text, on, callback } … } in a box that drops from `anchor`
--- (the key's place on screen).
function Lib.drop(browser, anchor, rows)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    for _i, r in ipairs(rows) do
        if r == "-" then
            buttons[#buttons + 1] = {}
        else
            buttons[#buttons + 1] = { { text = (r.on and "\u{2713} " or "") .. r.text, align = "left", font_bold = r.on == true,
                callback = function()
                    UIManager:close(dialog)
                    r.callback()
                end } }
        end
    end
    local Screen = require("device").screen
    dialog = ButtonDialog:new{ buttons = buttons, width = math.min(math.floor(Screen:getWidth() * 0.62), Screen:scaleBySize(330)),
        anchor = anchor and function() return anchor, true end or nil }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

local function set(browser, key, value)
    gs():saveSetting(key, value)
    Lib.again(browser, key == Lib.VIEW and "view" or nil)
end

--- The order's choices (the Catalog's own, then Reverse order; a list of authors, series… by
--- name or how many books).
function Lib.sortRows(browser)
    local m = browser and browser.menu
    if m and type(m.item_table) == "table" and m.item_table.gz_library_sub and Lib.isGroupList(m.item_table) then
        local rows, cur = {}, Lib.groupSort()
        for _i, d in ipairs(Lib.GROUP_SORTS) do
            rows[#rows + 1] = { text = d[2], on = d[1] == cur, callback = function() set(browser, Lib.GROUP_SORT, d[1]) end }
        end
        local rev = gs():isTrue(Lib.GROUP_REVERSE)
        rows[#rows + 1] = "-"
        rows[#rows + 1] = { text = _("Reverse order"), on = rev, callback = function() set(browser, Lib.GROUP_REVERSE, not rev or nil) end }
        return rows
    end
    local Browser = require("gzreader_browser")
    local cur = select(3, Browser.sortParams())
    local rows = {}
    for _i, d in ipairs(Browser.SORTS) do
        rows[#rows + 1] = { text = d[2], on = d[1] == cur, callback = function() set(browser, "gzreader_grimmory_sort", d[1]) end }
    end
    local reverse = gs():isTrue("gzreader_grimmory_sort_reverse")
    rows[#rows + 1] = "-"
    rows[#rows + 1] = { text = _("Reverse order"), on = reverse, callback = function() set(browser, "gzreader_grimmory_sort_reverse", not reverse or nil) end }
    return rows
end

--- What's shown: all, what's here, what isn't.
function Lib.filterRows(browser)
    local rows = {}
    for _i, d in ipairs(Lib.FILTERS) do
        rows[#rows + 1] = { text = d[2], on = d[1] == Lib.filter(), callback = function() set(browser, Lib.FILTER, d[1]) end }
    end
    -- …and which format (Narrated EPUB where the server can say: BookOrbit)
    rows[#rows + 1] = "-"
    local can_narrated = browser and browser.api and type(browser.api.readAloudChoices) == "function"
    for _i, d in ipairs(Lib.FORMATS) do
        if d[1] ~= "narrated" or can_narrated or Lib.format() == "narrated" then
            rows[#rows + 1] = { text = d[2], on = d[1] == Lib.format(), callback = function() set(browser, Lib.FORMAT, d[1]) end }
        end
    end
    return rows
end

--- Browse: Search, then the Catalog's own lists (what ‹ shows), each opened over the Library.
--- Can a book be asked for from here? BookOrbit, signed in, over Wi-Fi (its Requests page;
--- gzreader_bo_requests.lua says what the API key must allow when it comes to sending one).
function Lib.canRequest(browser)
    local ok, yes = pcall(function() return require("gzreader_browser").hasRequests(browser) end)
    return ok and yes == true
end

--- Is the list showing the one of your requests?
function Lib.onRequests(browser)
    local items = browser and browser.menu and browser.menu.item_table
    return type(items) == "table" and type(items[1]) == "table" and items[1].gz_action == "request"
end

--- "Book requests": what you asked BookOrbit for, as a list in the Library (over it; in its own
--- place when it is already showing).
function Lib.openRequests(browser)
    if not browser or browser.closed then return end
    require("gzreader_bo_requests").open(browser, Lib.onRequests(browser))
end

--- The Library's request key: the form (title, author, Book or Audiobook); once sent, your requests.
function Lib.request(browser)
    if not browser then return end
    require("gzreader_bo_requests").ask(browser.plugin, function(sent) if sent ~= false then Lib.openRequests(browser) end end)
end

function Lib.browseRows(browser)
    local Browser = require("gzreader_browser")
    local rows = {}
    if Browser.signedIn(browser) then
        rows[#rows + 1] = { text = T(_("Search %1…"), Browser.serverName(browser)), callback = function() browser:promptSearch() end }
        rows[#rows + 1] = "-"
    end
    -- (back at the whole Library from a list Browse opened; one step back from a list opened in it:
    -- an author's books → Authors)
    local m = browser.menu
    if m and type(m.item_table) == "table" and m.item_table.gz_library_sub then
        local stack = m.item_table_stack or {}
        local prev = #stack >= 2 and stack[#stack]
        if prev then
            rows[#rows + 1] = { text = "\u{2039} " .. tostring(Lib.listName(prev.gz_list_title or prev.title) or _("Back")), callback = function() Lib.back(browser) end }
        end
        rows[#rows + 1] = { text = _("Library"), callback = function() Lib.home(browser) end }
        rows[#rows + 1] = "-"
        -- (its own Search authors…, Refresh…: first)
        local acts = m.item_table.gz_actions or {}
        if #acts > 0 then
            local own = {}
            for _i, e in ipairs(acts) do own[#own + 1] = { text = e.text, callback = e.callback } end
            own[#own + 1] = "-"
            for i = #own, 1, -1 do table.insert(rows, 1, own[i]) end
        end
    end
    local ok, root = pcall(browser.rootItems, browser)
    local listed = 0 -- (the Catalog's lists: ten at most, whatever is above them)
    for _i, it in ipairs(ok and type(root) == "table" and root or {}) do
        if type(it) == "table" and it.callback and it.text and it.gz_action ~= "search" and it.select_enabled ~= false and listed < 10 then
            listed = listed + 1
            local callback = it.callback
            -- (the Catalog's other pages are whole pages of their own, bookshops in the Bookshelf view:
            -- here the magazines open as a list in the Library, and audiobooks are a format to show)
            if it.gz_id == "magazines" then callback = function() browser:openMagazineTitles() end end
            if it.gz_id ~= "audiobooks" then
                rows[#rows + 1] = { text = it.text, callback = function()
                    -- (it takes the place of a list Browse opened before: one step back is the Library)
                    browser.gz_browse_over = browser.menu and browser.menu.item_table or nil
                    callback()
                end }
            end
        end
    end
    if Lib.canRequest(browser) then
        rows[#rows + 1] = "-"
        rows[#rows + 1] = { text = _("Book requests"), callback = function()
            browser.gz_browse_over = browser.menu and browser.menu.item_table or nil
            Lib.openRequests(browser)
        end }
    end
    return rows
end

--- One step back from a list opened in a list Browse opened (an author's books → Authors).
function Lib.back(browser)
    local m = browser and browser.menu
    if not m or #(m.item_table_stack or {}) < 2 then return Lib.home(browser) end
    local prev = table.remove(m.item_table_stack)
    m._gz_top = nil
    m:switchItemTable(prev.gz_list_title or prev.title, prev)
end

--- Back at the Library's own list from a list Browse opened.
function Lib.home(browser)
    local m = browser.menu
    if not m or #(m.item_table_stack or {}) == 0 then return end
    local first = m.item_table_stack[1]
    m.item_table_stack = {}
    m:switchItemTable(first.title or _("Library"), first)
end

--- Covers or List.
function Lib.setView(browser, view)
    if Lib.view() == view then return end
    set(browser, Lib.VIEW, view)
end

--- What the row over the books shows (pure but for the settings): the three drop-downs' names.
--- `m`: the menu; in a list Browse opened, Browse says which (Authors, Ada Marsh…), and a list of
--- authors, series… is in its own order (Name, Most books).
function Lib.barLabels(m)
    -- ("All books", or with a format chosen "All books · EPUB")
    local filter = Lib.filterLabel()
    if Lib.format() ~= "all" then filter = filter .. " \u{00B7} " .. Lib.formatLabel() end
    local sub = Lib.subName(m)
    local sort = sort_label()
    if sub and Lib.isGroupList(m.item_table) then sort = Lib.groupSortLabel() end
    return { sort = sort, filter = filter, browse = sub or _("Browse") }
end

--- The lines over the books: none now (the row of drop-downs has Search and the rest).
function Lib.header()
    return {}
end

--- A hold on a book of the Library: download it, or every book of this page that isn't here yet.
--- The path of a list's book on this Kindle, or nil.
function Lib.pathOf(plugin, book)
    if type(book) ~= "table" then return nil end
    if type(book.gz_path) == "string" then return book.gz_path end
    local ok, path = pcall(function() return book.id ~= nil and plugin:localPathFor(book.id) or nil end)
    return ok and type(path) == "string" and path or nil
end

--- A hold on a book. One that's on this Kindle: the book's menu, as a hold in Downloads gives (Open,
--- Delete from this Kindle, shelves, read or unread…; gzreader_homemenu.lua's Manage). One that
--- isn't: Download, it or every book of the page that isn't here.
function Lib.hold(browser, entry)
    local book = entry and entry.book
    if type(book) ~= "table" then return end
    local plugin, m = browser.plugin, browser.menu
    local path = Lib.pathOf(plugin, book)
    if path and lfs.attributes(path, "mode") == "file" then
        local HomeMenu = require("gzreader_homemenu")
        local okf, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fc = okf and FileManager.instance and FileManager.instance.file_chooser
        -- (deleted: the Library's list made again, a list of Browse's drawn again)
        local function again() if not browser.closed and browser.menu == m then pcall(Lib.again, browser, "view") end end
        local b = { path = path, context = fc and type(fc.showFileDialog) == "function" and function() fc:showFileDialog({ path = path, is_file = true }) end or nil }
        local ok = pcall(function()
            if b.context then
                return HomeMenu.manage(b, function() plugin:openBook(path, nil) end, function() HomeMenu.deleteBook(plugin, path, again) end)
            end
            return HomeMenu.manageBook(plugin, b)
        end)
        if ok then return end
    end
    if book.gz_path then return end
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
    Lib.forget()
    if filter == "device" then
        -- (a narrated book is on the walkman too, as a stand-in file in the Audiobooks folder: here it is
        -- one book, and opening it asks Read / Read with narration / Listen, gzreader_narratedopen.lua)
        local oka, stand_ins = pcall(function() return require("gzreader_abfolder").entryDir(plugin) end)
        local books = Lib.localBooks(plugin.store and plugin.store.downloads, Lib.files(plugin:libraryDir(), oka and stand_ins or nil),
            function(p) return lfs.attributes(p, "mode") == "file" end)
        -- (in the order chosen, where a Kindle can tell: by name, the newest file, the last opened)
        books = Lib.sortLocal(books, select(3, Browser.sortParams()), gs():isTrue("gzreader_grimmory_sort_reverse"), function(b)
            local st = Lib.localState(b.gz_path)
            return { added = lfs.attributes(b.gz_path, "modification"), last = st and st.last }
        end)
        local items = {}
        for _i, h in ipairs(header) do items[#items + 1] = h end
        local format = Lib.format()
        local shown = {}
        for _i, b in ipairs(books) do
            if not b.primaryFileType and b.gz_path then b.primaryFileType = (b.gz_path:match("%.(%w+)$") or ""):upper() end
            if Lib.keepFormat(format, b, Lib.narratedKnown(plugin, b)) then shown[#shown + 1] = b end
        end
        if format == "audio" then
            -- (the audiobooks on this Kindle: the player's own list; a tap listens)
            local okd, kept = pcall(function() return require("gzreader_audiobook").downloaded(plugin) end)
            for _i, e in ipairs(okd and kept or {}) do
                local ab = e.book
                items[#items + 1] = { text = ab.title or "?", gz_title = ab.title, mandatory = _("Audiobook") .. " \u{00B7} " .. _("on Kindle"),
                    book = { title = ab.title, authors = { ab.author }, primaryFileType = "AUDIOBOOK" },
                    callback = function() require("gzreader_audiobook").open(plugin, ab) end }
            end
        end
        books = shown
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
        if #items == #header then items[#items + 1] = { text = format == "all" and _("No books on this Kindle yet.") or _("None of these on this Kindle."), select_enabled = false } end
        items.gz_library = true
        browser:push(_("Library"), items)
        return
    end
    local format = Lib.format()
    local params = {}
    if format == "epub" or format == "narrated" then params.fileType = { "EPUB" } end
    if format == "all" then
        -- (books and audiobooks in one list, where the server lists them together)
        params.fileType = {}
        for _i, t in ipairs(browser.api.READABLE_TYPES or {}) do params.fileType[#params.fileType + 1] = t end
        params.fileType[#params.fileType + 1] = "AUDIOBOOK"
    end
    local known = type(plugin.store.narrated_known) == "table" and plugin.store.narrated_known or {}
    browser:openPaged(_("Library"), params, nil, {
        header = header, library = true, audio = format == "audio", mixed = format == "all",
        keep = function(book)
            if book.gz_narrated ~= nil then
                -- (what BookOrbit said of this book's narration is kept: it isn't asked again)
                plugin.store.narrated_known = plugin.store.narrated_known or {}
                plugin.store.narrated_known[tostring(book.id)] = book.gz_narrated == true
            end
            return Lib.keep(filter, plugin:localPathFor(book.id) ~= nil) and Lib.keepFormat(format, book, Lib.narratedKnown(plugin, book))
        end,
        -- Narrated EPUB: the list doesn't say which EPUBs carry narration, so each EPUB of a page not
        -- asked about before is asked (in the background process that fetched the page)
        after_fetch = format == "narrated" and type(browser.api.readAloudChoices) == "function" and function(data)
            for _i, b in ipairs(type(data) == "table" and type(data.content) == "table" and data.content or {}) do
                if type(b) == "table" and b.id and known[tostring(b.id)] == nil and tostring(b.primaryFileType or ""):upper() == "EPUB" then
                    local ok, info = pcall(browser.api.readAloudChoices, browser.api, b.id)
                    if ok then b.gz_narrated = type(info) == "table" and info.has == true end
                elseif type(b) == "table" and b.id and known[tostring(b.id)] ~= nil then
                    b.gz_narrated = known[tostring(b.id)]
                end
            end
            return data
        end or nil,
        reopen = function() Lib.open(browser) end,
        empty_text = (filter == "server" and format == "all") and _("Every book of this page is on this Kindle.") or (format ~= "all" and _("None of these on this page.") or nil),
    })
end

return Lib
