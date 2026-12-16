--[[--
What to read next at the end of a book, from the book server too (BookOrbit or Grimmory): the
rest of the series and more by the author, whether they're on the Kindle or not.

The end-of-book page (ZenOS's modules/reader/end_book_data.lua, the widget board's
gzreader_endboard.lua) works out its recommendations from the books on the Kindle. While it's
open this asks the server, once a book, for the books that go with it (gzreader_related.lua:
BookOrbit's book page, or Grimmory's book list and Similar), and mixes them in:

- Next in series: the series in its order, from the book after this one; the books on the Kindle
  as they are, the others in their place;
- More by the author: likewise;
- Similar (the board's What's next only): the server's recommendations.

A book that isn't on the Kindle is a "gznext:<id>" path in those lists. Home's book records
(home_page.lua's get_book) ask `Next.homeBook` for those, so the page's strips show its name and
cover like any other; a tap (end_book.lua's openBook) opens its page with Download
(`Next.open`, gzreader_bookpage.lua). Its cover comes from the Catalog's cache, fetched then.

Nothing is asked without a server, on a Kindle that syncs through a computer, or in the
settings' preview; the page doesn't wait for it (it's drawn again when the answer comes).
]]
local Log = require("gzreader_log")

local Next = {
    PREFIX = "gznext:",
    books = {},  -- [pseudo path] = the server's book
    asked = {},  -- [file] = { lists = …, at } once answered; { pending = true } while asking
    MAX = 8,
}

function Next.isServer(path) return type(path) == "string" and path:sub(1, #Next.PREFIX) == Next.PREFIX end
function Next.pathOf(id) return Next.PREFIX .. tostring(id) end

--- The GZreader plugin of the screen that's open (the book's, else the file manager's).
function Next.plugin()
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local r = ok and ReaderUI.instance
    if r and r.gzreader then return r.gzreader end
    local okf, FM = pcall(require, "apps/filemanager/filemanager")
    return okf and FM.instance and FM.instance.gzreader or nil
end

local function first_author(authors)
    if type(authors) == "table" then return authors[1] end
    return type(authors) == "string" and (authors:match("^%s*([^\n]-)%s*\n") or authors:match("^%s*(.-)%s*$")) or nil
end

--- The recommendations with the server's books mixed in (pure: run_tests.lua). `recs`: the page's
--- own ({ next_series = { paths }, author = { paths }, … }); `lists`: the server's ({ series, author,
--- similar = { books } }); `about`: { id (the server's id of this book, or nil), series_index };
--- `here(id)` → the book's path on the Kindle, or nil. → a new table (`recs` isn't changed), and
--- the server's books that aren't on the Kindle by their pseudo path.
function Next.merge(recs, lists, about, here)
    recs = type(recs) == "table" and recs or {}
    lists = type(lists) == "table" and lists or {}
    about = about or {}
    here = here or function() return nil end
    local out, books = {}, {}
    for k, v in pairs(recs) do out[k] = v end
    local function mixed(server, own, order)
        local list, seen = {}, {}
        local function add(path)
            if path and not seen[path] then seen[path] = true; list[#list + 1] = path end
        end
        local picked = {}
        for _i, b in ipairs(type(server) == "table" and server or {}) do
            if type(b) == "table" and b.id ~= nil and tostring(b.id) ~= tostring(about.id) then picked[#picked + 1] = b end
        end
        if order then picked = order(picked) end
        for _i, b in ipairs(picked) do
            if #list >= Next.MAX then break end
            local path = here(b.id)
            if not path then
                path = Next.pathOf(b.id)
                books[path] = b
            end
            add(path)
        end
        -- (the page's own after: books on the Kindle the server doesn't have, such as copied ones)
        for _i, path in ipairs(type(own) == "table" and own or {}) do add(path) end
        return list
    end
    -- the series: from the book after this one, in order; the ones before it after those
    local at = tonumber(about.series_index)
    local function series_order(picked)
        for i, b in ipairs(picked) do b.gz_at = i end
        table.sort(picked, function(a, b)
            local na, nb = tonumber(a.seriesNumber), tonumber(b.seriesNumber)
            local la, lb = (at and na and na <= at) and true or false, (at and nb and nb <= at) and true or false
            if la ~= lb then return not la end
            if na and nb and na ~= nb then return na < nb end
            if (na ~= nil) ~= (nb ~= nil) then return na ~= nil end
            return a.gz_at < b.gz_at
        end)
        for _i, b in ipairs(picked) do b.gz_at = nil end
        return picked
    end
    if type(lists.series) == "table" and #lists.series > 0 then
        out.next_series = mixed(lists.series, recs.next_series, series_order)
    end
    if type(lists.author) == "table" and #lists.author > 0 then
        -- (a book of the series is under Next in series, not again here)
        local in_series = {}
        for _i, p in ipairs(out.next_series or {}) do in_series[p] = true end
        local others = {}
        for _i, b in ipairs(lists.author) do
            local p = type(b) == "table" and b.id ~= nil and (here(b.id) or Next.pathOf(b.id))
            if p and not in_series[p] then others[#others + 1] = b end
        end
        local own = {}
        for _i, p in ipairs(recs.author or {}) do if not in_series[p] then own[#own + 1] = p end end
        out.author = mixed(others, own)
    end
    if type(lists.similar) == "table" and #lists.similar > 0 then
        out.similar = mixed(lists.similar, nil)
    end
    return out, books
end

--- Asks the server (once a book, in the background) and calls `on_ready` when the answer changes
--- what's shown. → what it has so far (the lists), or nil.
function Next.ask(file, book, on_ready)
    if not file then return nil end
    local have = Next.asked[file]
    if have then return have.lists end
    local plugin = Next.plugin()
    local ok_ready, ready = pcall(function()
        return plugin and plugin.api and plugin.api:isPaired() and not require("gzreader_net").usb
    end)
    if not (ok_ready and ready) then return nil end
    Next.asked[file] = { pending = true }
    local id = plugin.entryForPath and plugin:entryForPath(file) or nil
    local about = { id = id and (tonumber(id) or id) or nil, seriesName = book and book.series,
        authors = { first_author(book and book.authors) } }
    local Related = require("gzreader_related")
    -- the library copy on the Kindle first: at once, and with Wi-Fi off (gzreader_libcopy.lua)
    local from_copy = Next.fromCopy(plugin, about)
    if from_copy then
        Next.asked[file] = { lists = from_copy, id = about.id, from_copy = true }
        Log.info("end of book: what's next from the library copy")
        local okc, connected = pcall(function() return require("gzreader_libcopy").connected() end)
        if not (okc and connected) then return from_copy end
    end
    if not about.id and not (about.seriesName and about.seriesName ~= "") and not about.authors[1] then return from_copy end
    Log.info("end of book: asking the server what's next", about.id and "(its book)" or "(by series and author)")
    require("gzreader_async").run(plugin.api, function(api)
        -- (the server's own series and authors for its book: a file's own often has none)
        if about.id ~= nil and type(api.getBookDetail) == "function" then
            local okd, d, derr = pcall(api.getBookDetail, api, about.id)
            if not (okd and type(d) == "table") then Log.info("end of book: the server's record of the book:", tostring(okd and derr or d)) end
            if okd and type(d) == "table" then
                if type(d.seriesName) == "string" and d.seriesName ~= "" then about.seriesName = d.seriesName end
                if type(d.authors) == "table" and type(d.authors[1]) == "string" then about.authors = { d.authors[1] } end
                about.seriesNumber = tonumber(d.seriesNumber)
            end
        end
        local lists = Related.gather(api, about)
        Log.info("end of book: asked by", about.seriesName and "series and author" or "author", "for", about.id and "its book" or "a book not on the server")
        if type(lists) == "table" then lists.gz_series_index = about.seriesNumber end
        return lists
    end, function(lists)
        if type(lists) ~= "table" then
            Next.asked[file] = from_copy and Next.asked[file] or { lists = {} }
            Log.info("end of book: the server had nothing to add")
            return
        end
        Next.asked[file] = { lists = lists, id = about.id }
        local wanted, count = {}, 0
        for _k, list in pairs(lists) do
            for _i, b in ipairs(type(list) == "table" and list or {}) do
                count = count + 1
                if type(b) == "table" and b.id ~= nil and not plugin:localPathFor(b.id) then wanted[#wanted + 1] = { id = b.id } end
            end
        end
        Log.info("end of book: the server's books,", count, "of them,", #wanted, "not on the Kindle")
        if on_ready then pcall(on_ready) end
        if #wanted > 0 then
            pcall(function()
                require("gzreader_covers").fetch(plugin, wanted, function(got)
                    if (tonumber(got) or 0) > 0 and on_ready then pcall(on_ready) end
                end)
            end)
        end
    end, "end of book: what's next")
    return from_copy
end

--- What's next from the library copy (gzreader_libcopy.lua), at once: the book's own series and
--- author as the copy has them, then its series' and author's books. `about` gets the series and
--- author the copy knows. → the lists (as Related.gather's), or nil without a copy.
function Next.fromCopy(plugin, about)
    local ok, lists = pcall(function()
        local reader = require("gzreader_libcopy").reader(plugin)
        local snap = reader and reader:snapshot()
        if not snap then return nil end
        local own = about.id ~= nil and snap.by_id[tostring(about.id)] or nil
        if own then
            if type(own.seriesName) == "string" and own.seriesName ~= "" then about.seriesName = own.seriesName end
            if type(own.authors) == "table" and type(own.authors[1]) == "string" then about.authors = { own.authors[1] } end
            about.seriesNumber = tonumber(own.seriesNumber)
        end
        if not (about.seriesName and about.seriesName ~= "") and not about.authors[1] then return nil end
        local q = { seriesName = about.seriesName, authors = about.authors } -- (no id: the copy's lists, not Similar)
        local got = require("gzreader_related").gather(reader, q)
        if type(got) == "table" then got.gz_series_index = about.seriesNumber end
        return got
    end)
    if not ok then Log.warn("end of book: the library copy:", tostring(lists)) end
    return ok and lists or nil
end

--- The page's recommendations with the server's books in (end_book_data.lua's getRecommendations).
--- `book`: the page's ({ series, series_index, authors }); `on_ready`: draws the page again.
function Next.withServer(recs, file, book, on_ready, preview)
    if preview or not file or Next.isServer(file) then return recs end
    local ok, out = pcall(function()
        local lists = Next.ask(file, book, on_ready)
        if not lists then return recs end
        local plugin = Next.plugin()
        local merged, books = Next.merge(recs, lists, { id = Next.asked[file] and Next.asked[file].id,
                series_index = lists.gz_series_index or (book and book.series_index) },
            function(id) return plugin and plugin:localPathFor(id) or nil end)
        for path, b in pairs(books) do Next.books[path] = b end
        return merged
    end)
    if not ok then Log.warn("end of book: what's next from the server:", tostring(out)) end
    return ok and out or recs
end

--- Home's record of a server book (home_page.lua's get_book asks for a "gznext:" path): its name,
--- who wrote it, its series, marked `gz_server`; its cover (the Catalog's, with the small arrow of a
--- book that isn't on the Kindle) drawn as Home draws a server book's (common/gz_server_recent.lua's
--- warm: `gz_cover_key`), or at once unless `metadata_only` (a copy: the caller's).
function Next.homeBook(path, metadata_only, cover_dims)
    local b = Next.books[path]
    if not b then return nil end
    local authors = type(b.authors) == "table" and table.concat(b.authors, "\n") or b.authors or ""
    local book = { path = path, file = path, title = b.title or "?", authors = authors, series = b.seriesName,
        series_index = b.seriesNumber, gz_server = true, gz_cover_key = path,
        _zen_cover_loaded = not metadata_only, _zen_full_status = not metadata_only }
    book.bookinfo = { title = book.title, authors = authors }
    local ok_have, have = pcall(function() return require("gzreader_covers").state(b.id) == "have" end)
    book.has_real_cover = ok_have and have == true
    if book.has_real_cover then
        if metadata_only then
            book.is_cover_pending = true
        else
            local plugin = Next.plugin()
            local w = cover_dims and tonumber(cover_dims.w or cover_dims[1]) or nil
            local h = cover_dims and tonumber(cover_dims.h or cover_dims[2]) or nil
            local okc, bb = pcall(require("gzreader_serverrecent").cover, plugin, path, w, h)
            book.cover_bb = okc and bb or nil
            book.has_real_cover = book.cover_bb ~= nil
        end
    end
    return book
end

--- A server book tapped on the end-of-book page: its page, with Download (on the Kindle by now:
--- the book).
function Next.open(path)
    local plugin = Next.plugin()
    local b = Next.books[path]
    if not (plugin and b) then return false end
    Log.info("end of book: a server book opened")
    local ok, err = pcall(function() require("gzreader_browser"):new(plugin):onBook(b) end)
    if not ok then Log.warn("end of book: a server book's page:", tostring(err)) end
    -- (the whole screen once it's shown: the end page under it mustn't show through what it doesn't redraw)
    local UIManager = require("ui/uimanager")
    UIManager:nextTick(function()
        local st = UIManager._window_stack
        local w = st[#st] and st[#st].widget
        if w and w.name == "gzreader book page" then UIManager:setDirty(w, "ui") end
    end)
    return true
end

return Next
