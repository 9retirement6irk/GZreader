--[[--
A copy of your book server's library on the Kindle (BookOrbit or Grimmory), so the Library, the
Catalog, a book's page and the end of a book answer at once, and with Wi-Fi off.

The copy: <data>/cache/gzreader-library/library.json, in the format the no-Wi-Fi Kindles' copy
has (gzreader_offlineapi.lua answers from it): every book's summary, the libraries, your shelves
and which books are on them, Continue reading and Recently added. It's written by the library
index (gzreader_index.lua), which pages through every book anyway, in the same background
process: at the start and when Wi-Fi comes on, when it's older than the index's age (6 hours),
and at Rebuild library. The covers are the Catalog's (cache/gzreader-covers), fetched a few at a
time while Wi-Fi is on (`Copy.fetchCovers`).

`Copy.browsing(plugin)` is the API the Library and the Catalog use (gzreader_browser.lua): the
server's own, with these answered from the copy:
- at once, from the copy: the book lists (all books, a library, a shelf the copy has, an author's,
  a series'), searches, the libraries, Recently added;
- from the server while it can be reached, else the copy: Continue reading, the shelves, a book's
  own page, BookOrbit's related books (the copy: the series' and the author's), a magic shelf,
  a genre, audiobooks, a list of books by reading state.
Everything else (downloads, positions, shelves changed, requests…) is the server's, as before.

Not on a Kindle that syncs through a computer (it has the sync page's copy, gzreader_usbsync.lua),
and only for the server and account the copy was made from.
]]
local DataStorage = require("datastorage")
local JSON = require("gzreader_json")
local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")

local Copy = {
    FORMAT = 1,
    SHELVES = 40,       -- your shelves whose books are kept (the rest: from the server)
    SHELF_BOOKS = 1000, -- books kept a shelf
    LISTS = 40,         -- books kept in Continue reading, Recently added
    COVERS_AT_ONCE = 24,
}

local dir_made
function Copy.dir()
    local d = DataStorage:getDataDir() .. "/cache/gzreader-library"
    if not dir_made then
        lfs.mkdir(DataStorage:getDataDir() .. "/cache")
        lfs.mkdir(d)
        dir_made = true
    end
    return d
end
function Copy.path() return Copy.dir() .. "/library.json" end

local function owner(store) return tostring(store and store.server) .. "|" .. tostring(store and store.username) end

--- What the copy is (read from its small info file, not the copy): { at, count, owner }, or nil.
function Copy.info()
    local f = io.open(Copy.dir() .. "/info.json", "rb")
    if not f then return nil end
    local ok, t = pcall(JSON.decode, f:read("*a"))
    f:close()
    return ok and type(t) == "table" and t or nil
end

--- The copy for this account, as an API that answers from it (gzreader_offlineapi.lua), or nil.
function Copy.reader(plugin)
    if not (plugin and plugin.store and plugin.api) or plugin.api.offline then return nil end
    local info = Copy.info()
    if not (info and info.owner == owner(plugin.store) and lfs.attributes(Copy.path(), "mode") == "file") then return nil end
    local OfflineApi = require("gzreader_offlineapi")
    local r = OfflineApi:new(plugin.store, nil, Copy.dir())
    -- (only what's read: writes and anything it doesn't have go to the server)
    r.READABLE_TYPES = plugin.api.READABLE_TYPES
    return r
end

--- A few words on the copy for the account's list ("1,204 books here · 3 h ago"), or nil.
function Copy.summary(plugin, now)
    if not Copy.reader(plugin) then return nil end
    local info = Copy.info() or {}
    local T = require("ffi/util").template
    local _ = require("gettext")
    local age = math.max(0, (now or os.time()) - (tonumber(info.at) or 0))
    local when = age < 3600 and T(_("%1 min ago"), math.max(1, math.floor(age / 60)))
        or age < 2 * 86400 and T(_("%1 h ago"), math.floor(age / 3600)) or T(_("%1 days ago"), math.floor(age / 86400))
    return T(_("%1 books here · %2"), tostring(tonumber(info.count) or 0), when)
end

---------------------------------------------------------------- writing it (the index's process)

local function ids(list)
    local out = {}
    for _i, b in ipairs(type(list) == "table" and list or {}) do
        if type(b) == "table" and b.id ~= nil then out[#out + 1] = b.id end
    end
    return require("gzreader_json").list(out)
end

--- Everything but the book list, from the server (`api`), for the copy: the libraries, your
--- shelves and their books, Continue reading, Recently added. Each part that fails is left out.
function Copy.extras(api, page_size)
    page_size = page_size or 50
    local out = { lists = { shelf = {}, continue = nil, recent = nil } }
    local ok_l, libs = pcall(api.listLibraries, api)
    out.libraries = ok_l and type(libs) == "table" and libs or nil
    local ok_s, shelves = pcall(api.listShelves, api)
    if ok_s and type(shelves) == "table" then
        out.shelves = shelves
        local kept = 0
        for _i, sh in ipairs(shelves) do
            if type(sh) == "table" and sh.id ~= nil and not sh.magic and kept < Copy.SHELVES then
                kept = kept + 1
                local got, page, pages = {}, 0, 1
                while page < pages and #got < Copy.SHELF_BOOKS do
                    local ok_b, data = pcall(api.listBooks, api, { shelfId = sh.id, page = page, size = page_size, sort = "title", dir = "asc" })
                    if not (ok_b and type(data) == "table") then got = nil; break end
                    pages = tonumber(data.totalPages) or 1
                    for _j, b in ipairs(type(data.content) == "table" and data.content or {}) do got[#got + 1] = b end
                    page = page + 1
                end
                if got then out.lists.shelf[tostring(sh.id)] = ids(got) end
            end
        end
    end
    local ok_c, cont = pcall(api.continueReading, api, Copy.LISTS)
    if ok_c and type(cont) == "table" then out.lists.continue = ids(cont) end
    local ok_r, recent = pcall(api.simpleList, api, "recently-added", Copy.LISTS)
    if ok_r and type(recent) == "table" then out.lists.recent = ids(recent) end
    return out
end

--- Writes the copy (in the index's background process): `books` every book's summary as the
--- server listed it, `extras` from Copy.extras. → true, or nil and why.
function Copy.write(store, books, extras)
    extras = extras or {}
    local copy = { format = Copy.FORMAT, written_at = os.time(), server = store.server, user = store.username,
        books = require("gzreader_json").list(books or {}), libraries = extras.libraries, shelves = extras.shelves,
        lists = extras.lists or {} }
    local okj, text = pcall(JSON.encode, copy)
    if not okj or type(text) ~= "string" then return nil, "encode" end
    local tmp = Copy.path() .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return nil, "open" end
    local okw = f:write(text)
    f:close()
    if not okw then os.remove(tmp); return nil, "write" end
    os.remove(Copy.path())
    if not os.rename(tmp, Copy.path()) then return nil, "rename" end
    local info = io.open(Copy.dir() .. "/info.json", "wb")
    if info then
        info:write(JSON.encode({ at = copy.written_at, count = #(books or {}), owner = owner(store), bytes = #text }))
        info:close()
    end
    pcall(function() require("gzreader_offlineapi").forget() end)
    return true
end

---------------------------------------------------------------- reading it (the Library, the Catalog)

local function connected()
    local ok, Net = pcall(require, "gzreader_net")
    return ok and Net.connected() == true
end
Copy.connected = connected

local function wants_audio(file_type)
    for _i, t in ipairs(type(file_type) == "table" and file_type or { file_type }) do
        if tostring(t):upper() == "AUDIOBOOK" then return true end
    end
    return false
end

--- Which list asks may the copy answer at once (pure: run_tests.lua)? Not a magic shelf, a genre,
--- audiobooks, a reading state, or a shelf the copy doesn't keep.
function Copy.answers(params, snap)
    params = params or {}
    if params.magicShelfId or params.category or params.status or wants_audio(params.fileType) then return false end
    -- (BookOrbit's book lists don't say a book's library: those come from the server)
    if params.libraryId then
        if not snap then return false end
        if snap.gz_has_libraries == nil then
            snap.gz_has_libraries = false
            for _i, b in ipairs(type(snap.books) == "table" and snap.books or {}) do
                if type(b) == "table" and b.libraryId ~= nil then snap.gz_has_libraries = true; break end
            end
        end
        if not snap.gz_has_libraries then return false end
    end
    if params.shelfId then
        local lists = snap and type(snap.lists) == "table" and snap.lists or {}
        return type(lists.shelf) == "table" and lists.shelf[tostring(params.shelfId)] ~= nil
    end
    return true
end

--- The API the Library and the Catalog use: the server's, with the copy's answers (see the top).
function Copy.browsing(plugin)
    local live = plugin and plugin.api
    local reader = Copy.reader(plugin)
    if not (live and reader) then return live end
    local w = { gz_copy = reader, gz_live = live }
    -- (anything not below: the server's, called as the server's)
    setmetatable(w, { __index = function(t, k)
        if k == "offline" then return not connected() end -- (Wi-Fi off: no background process for a file)
        local v = live[k]
        if type(v) ~= "function" then return v end
        local f = function(_self, ...) return v(live, ...) end
        rawset(t, k, f)
        return f
    end })
    local function snap() return reader:snapshot() end
    --- the server while it can be reached, else the copy
    local function first_live(name, ...)
        if connected() and type(live[name]) == "function" then
            local a, b, c = live[name](live, ...)
            if a ~= nil then return a, b, c end
            Log.info("library copy:", name, "from the copy (the server:", tostring(b), ")")
        end
        if type(reader[name]) == "function" then return reader[name](reader, ...) end
        return nil, "offline"
    end
    function w.listBooks(_self, params)
        if snap() and Copy.answers(params, snap()) then
            local data = reader:listBooks(params)
            if data then return data end
        end
        return first_live("listBooks", params)
    end
    function w.searchBooks(_self, q, p, size)
        if snap() then
            local data = reader:searchBooks(q, p, size)
            if data then return data end
        end
        return first_live("searchBooks", q, p, size)
    end
    function w.listLibraries()
        local s = snap()
        if s and type(s.libraries) == "table" and #s.libraries > 0 then return s.libraries end
        return first_live("listLibraries")
    end
    function w.simpleList(_self, endpoint, limit)
        local s = snap()
        if endpoint == "recently-added" and s and type(s.lists) == "table" and s.lists.recent then return reader:simpleList(endpoint, limit) end
        return first_live("simpleList", endpoint, limit)
    end
    function w.continueReading(_self, limit) return first_live("continueReading", limit) end
    function w.listShelves() return first_live("listShelves") end
    function w.getBookDetail(_self, id) return first_live("getBookDetail", id) end
    if type(live.related) == "function" then
        function w.related(_self, book)
            if connected() then
                local r = live:related(book)
                if r then return r end
            end
            -- (the copy: the series' and the author's books; no Similar without the server)
            local about = {}
            for k, v in pairs(book or {}) do about[k] = v end
            about.id = nil
            return require("gzreader_related").gather(reader, about)
        end
    end
    if type(live.recommendations) == "function" then
        -- (Grimmory's Similar: only the server has it; Wi-Fi off, not waited for)
        function w.recommendations(_self, id, limit)
            if not connected() then return nil, "offline" end
            return live:recommendations(id, limit)
        end
    end
    function w.isPaired() return live:isPaired() or reader:isPaired() end
    return w
end

--- The copy read now, in this process (a moment, once): the background processes the Library
--- starts then have it without reading it again.
function Copy.warm(api)
    if type(api) == "table" and rawget(api, "gz_copy") then pcall(function() api.gz_copy:snapshot() end) end
end

---------------------------------------------------------------- the covers

--- The covers of the copy's books that the Kindle doesn't have yet, fetched a few at a time while
--- Wi-Fi is on, after the Catalog's own (gzreader_covers.lua). Once a copy is written.
function Copy.fetchCovers(plugin)
    if Copy.fetching then return end
    local reader = Copy.reader(plugin)
    local s = reader and reader:snapshot()
    if not s then return end
    local Covers = require("gzreader_covers")
    local todo = {}
    for _i, b in ipairs(s.books) do
        if type(b) == "table" and b.id ~= nil and Covers.state(b.id) == "missing" then todo[#todo + 1] = { id = b.id } end
    end
    if #todo == 0 then return end
    Log.info("library copy: fetching", #todo, "covers")
    Copy.fetching = true
    local UIManager = require("ui/uimanager")
    local at = 1
    local function step()
        if at > #todo or not connected() then
            Copy.fetching = nil
            Log.info("library copy: covers", at > #todo and "done" or "paused (Wi-Fi off)")
            return
        end
        if Covers.running then return UIManager:scheduleIn(5, step) end -- (the Catalog's own first)
        local batch = {}
        for i = at, math.min(#todo, at + Copy.COVERS_AT_ONCE - 1) do batch[#batch + 1] = todo[i] end
        at = at + #batch
        if not Covers.fetch(plugin, batch, function() UIManager:scheduleIn(2, step) end) then
            UIManager:scheduleIn(2, step)
        end
    end
    UIManager:scheduleIn(20, step)
end

return Copy
