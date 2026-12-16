--[[--
Local index of the readable books in Grimmory: authors, series and per-library
counts, built from the book list filtered to formats the Kindle can open.

Why: Grimmory's author/series endpoints include audiobook-only authors and
series (which then open to nothing), and each list request takes seconds on
a Kindle 3. The index is built in a forked subprocess (UI stays responsive),
saved to settings/gzreader_index.json, and refreshed when older than a day.
]]

local DataStorage = require("datastorage")
local JSON = require("gzreader_json")
local ProgressbarDialog = require("ui/widget/progressbardialog")
local UIManager = require("ui/uimanager")
local ffiutil = require("ffi/util")
local Log = require("gzreader_log")
local _ = require("gettext")

local MAX_AGE = 6 * 3600 -- (and the library copy with it: gzreader_libcopy.lua)
local PAGE = 50 -- (Grimmory's most: AppBookService.MAX_PAGE_SIZE)

local Index = {
    data = nil,      -- { built_at, server, user, magazine_library, magazines = { library, ids }, authors = {name=count}, series = {name={count, authors, cover}}, genres = {name=count}, libraries = {id=count}, photos = {name=author id}, total, v }
    building = nil,
    -- (2: each series' first book, for its cover, and the authors with a photo. An index of an
    -- older version is built again in the background, the old one used meanwhile)
    VERSION = 2,
}

local function path() return DataStorage:getSettingsDir() .. "/gzreader_index.json" end
local function progressPath() return DataStorage:getSettingsDir() .. "/gzreader_index.progress" end

function Index.load(store, on_built)
    if Index.data and Index.data.server == store.server and Index.data.user == store.username
            and (Index.data.magazine_library or "") == require("gzreader_magazines").key(store) then
        return Index.data
    end
    local f = io.open(path(), "rb")
    if not f then return nil end
    local ok, data = pcall(JSON.decode, f:read("*a"))
    f:close()
    if on_built and ok and type(data) == "table" and data.server == store.server and data.user == store.username then
        on_built(data.detected_magazine)
    end
    -- (built for another magazine library, or before one was chosen: built again, its counts would be off)
    if ok and type(data) == "table" and data.server == store.server and data.user == store.username
            and (data.magazine_library or "") == require("gzreader_magazines").key(store) then
        Index.data = data
        return data
    end
end

function Index.isStale(data)
    return not data or type(data.built_at) ~= "number" or os.time() - data.built_at > MAX_AGE
        or data.v ~= Index.VERSION
        or data.built_at > os.time() + 3600 -- clock went backwards a lot
end

--- Child process: page through readable books and aggregate.
--- `magazines`: the magazine library's id, or nil: its books aren't counted
--- (the Books page leaves them out), their ids are kept (BookOrbit's lists
--- don't say a book's library: gzreader_magazines.lua).
local function collect(api, report, magazines)
    local authors, series, libraries, files, total = {}, {}, {}, {}, 0
    local every = {} -- (every book as listed: the library copy, gzreader_libcopy.lua)
    local genres = {} -- (Grimmory's categories)
    local mag_ids, is_mag = nil, {}
    if magazines ~= nil then
        mag_ids = require("gzreader_magazines").allIds(api, magazines) or {}
        for _i, id in ipairs(mag_ids) do is_mag[tostring(id)] = true end
    end
    local page, pages = 0, 1
    while page < pages do
        local data, err = api:listBooks{ page = page, size = PAGE, sort = "title", dir = "asc",
            fileType = api.READABLE_TYPES }
        if not data then return nil, err end
        pages = tonumber(data.totalPages) or 1
        for _, b in ipairs(type(data.content) == "table" and data.content or {}) do
            if type(b) == "table" then every[#every + 1] = b end
            local ftype = type(b.primaryFileType) == "string" and b.primaryFileType:upper() or ""
            local magazine = type(b) == "table" and (is_mag[tostring(b.id)]
                or (magazines ~= nil and b.libraryId ~= nil and tostring(b.libraryId) == tostring(magazines)))
            if magazine and type(b.primaryFileName) == "string" and b.primaryFileName ~= "" then
                -- (still relinked when it's on the Kindle)
                files[b.primaryFileName:match("[^/\\]+$")] = { b.id, b.primaryFileId, ftype, b.title, tonumber(b.fileSizeKb) }
            end
            if type(b) == "table" and not magazine and b.isPhysical ~= true and ftype ~= "" and ftype ~= "AUDIOBOOK" then
                total = total + 1
                local book_authors = type(b.authors) == "table" and b.authors or {}
                for _, a in ipairs(book_authors) do
                    if type(a) == "string" and a ~= "" then authors[a] = (authors[a] or 0) + 1 end
                end
                for _, g in ipairs(type(b.categories) == "table" and b.categories or {}) do
                    if type(g) == "string" and g ~= "" then genres[g] = (genres[g] or 0) + 1 end
                end
                if type(b.seriesName) == "string" and b.seriesName ~= "" then
                    local s = series[b.seriesName] or { count = 0, authors = {} }
                    s.count = s.count + 1
                    -- (its first book, the lowest number: the series' picture is its cover)
                    local nth = tonumber(b.seriesNumber or b.seriesIndex)
                    if b.id ~= nil and (s.cover == nil or (nth and (not s.cover_n or nth < s.cover_n))) then s.cover, s.cover_n = b.id, nth end
                    for _, a in ipairs(book_authors) do
                        if type(a) == "string" and #s.authors < 3 then
                            local seen = false
                            for _, x in ipairs(s.authors) do if x == a then seen = true end end
                            if not seen then s.authors[#s.authors + 1] = a end
                        end
                    end
                    series[b.seriesName] = s
                end
                if type(b.primaryFileName) == "string" and b.primaryFileName ~= "" then
                    -- for relinking books already on the Kindle (file name -> book)
                    -- (its size: a copy on the Kindle that differs is offered again, gzreader_newcopy.lua)
                    files[b.primaryFileName:match("[^/\\]+$")] = { b.id, b.primaryFileId, ftype, b.title, tonumber(b.fileSizeKb) }
                end
                if b.libraryId then
                    local k = tostring(b.libraryId)
                    libraries[k] = (libraries[k] or 0) + 1
                end
            end
        end
        page = page + 1
        report(page, pages)
    end
    Index.collected = every -- (every book as listed, for the library copy; this process only)
    -- (a server whose book lists don't say each book's library, BookOrbit, counts them itself)
    if next(libraries) == nil and type(api.libraryCounts) == "function" then
        libraries = api:libraryCounts() or libraries
    end
    -- (…and its genres, BookOrbit with its API key: its e-reader lists have none)
    if next(genres) == nil and type(api.genreCounts) == "function" then
        genres = api:genreCounts() or genres
    end
    -- The authors with a photo on the server (the Library's Authors show it): optional
    local photos = {}
    if type(api.authorPhotoIds) == "function" then
        local ok, got = pcall(api.authorPhotoIds, api)
        if ok and type(got) == "table" then photos = got end
    end
    -- Subtitles: only Grimmory's web book list has them. Optional (older
    -- servers may not have /books/page); failures just leave them out.
    local subtitles = {}
    local wpage, wpages = 0, 1
    while wpage < wpages and wpage < 500 do
        local data = api:listWebBooks(wpage, 100)
        if not data or type(data.content) ~= "table" then break end
        local meta = type(data.page) == "table" and data.page or data
        wpages = tonumber(meta.totalPages) or 1
        for _, b in ipairs(data.content) do
            local m = type(b) == "table" and b.metadata
            local sub = type(m) == "table" and m.subtitle
            if type(sub) == "string" and sub ~= "" and b.id then subtitles[tostring(b.id)] = sub end
        end
        wpage = wpage + 1
    end
    if magazines ~= nil then libraries[tostring(magazines)] = nil end -- (not on the Books page's Libraries)
    for _name, sr in pairs(series) do sr.cover_n = nil end
    return { authors = authors, series = series, genres = genres, libraries = libraries, files = files, total = total, subtitles = subtitles,
        photos = photos, v = Index.VERSION,
        magazines = mag_ids and { library = magazines, ids = mag_ids } or nil }
end

--- Build (or rebuild) the index. `show` = show a progress dialog.
--- on_done(data_or_nil, err) runs on the UI thread.
function Index.build(plugin, show, on_done)
    if Index.building then
        if on_done then table.insert(Index.building.waiters, on_done) end
        return
    end
    local api = plugin.api
    if not Index.token_ready then
        -- a valid login first, refreshed in the background (never on the screen's thread)
        Index.building = { waiters = {} }
        return require("gzreader_async").ensureToken(api, function(ok, err)
            local waiting = Index.building and Index.building.waiters or {}
            Index.building = nil
            if not ok then
                if on_done then on_done(nil, err) end
                for _i, w in ipairs(waiting) do pcall(w, nil, err) end
                return
            end
            Index.token_ready = true
            Index.build(plugin, show, on_done)
            Index.token_ready = nil
            for _i, w in ipairs(waiting) do
                if Index.building then table.insert(Index.building.waiters, w) else pcall(w, nil, "busy") end
            end
        end)
    end
    local store = plugin.store
    local Mag = require("gzreader_magazines")
    local choice = store.magazines
    local out, prog = path() .. ".tmp", progressPath()
    os.remove(out); os.remove(prog)
    local started = os.time()
    Log.info("index build start")

    local pid, read_fd = ffiutil.runInSubProcess(function(_pid, write_fd)
        require("gzreader_async").lowerPriority(require("gzreader_async").NICE) -- (page turns first)
        api.no_refresh = true
        -- (Grimmory's pages are 50 books at most: one kept connection for all of them)
        local Api = require("gzreader_api")
        Api.poolBegin()
        local mag, detected = Mag.fromStore(store), nil
        if Mag.automatic(store) and api.magazineLibrary then
            local ok, found = pcall(api.magazineLibrary, api)
            if ok and found ~= nil then
                detected = found
                mag = found or nil
            end
        end
        local data, cerr = collect(api, function(page, pages)
            local f = io.open(prog, "wb")
            if f then f:write(page, " ", pages); f:close() end
        end, mag and mag.id)
        Api.poolEnd()
        if data then
            -- the library copy on the Kindle: these books, with the libraries, shelves and lists
            if Index.collected then
                local okc, cerr2 = pcall(function()
                    local Copy = require("gzreader_libcopy")
                    local wrote, why = Copy.write(store, Index.collected, Copy.extras(api, PAGE))
                    if not wrote then error(why) end
                end)
                if not okc then Log.warn("library copy: not written:", tostring(cerr2)) end
                Index.collected = nil -- (not in the index: it stays small)
            end
            data.built_at = os.time()
            data.server, data.user = store.server, store.username
            data.detected_magazine = detected
            data.magazine_library = mag and tostring(mag.id) or ""
            local f = io.open(out, "wb")
            if f then f:write(JSON.encode(data)); f:close() end
        end
        ffiutil.writeToFD(write_fd, data and "ok" or ("err " .. tostring(cerr)), true)
    end, true)
    if not pid then
        if on_done then on_done(nil, tostring(read_fd)) end
        return
    end

    local job = { waiters = { on_done } }
    Index.building = job
    require("gzreader_net").hold("index")
    local dialog
    if show then
        dialog = ProgressbarDialog:new{
            title = _("Indexing your Grimmory library…"),
            subtitle = require("gzreader_touch").text(_("Only needed once a day. Press any key to hide."),
                _("Only needed once a day. Tap to hide.")),
            progress_max = 100,
            refresh_time_seconds = 2,
        }
        dialog.dismiss_callback = function() dialog = nil end
        dialog:show()
    end

    local function finish(data, ferr)
        Index.building = nil
        require("gzreader_net").release("index")
        if dialog then dialog.dismiss_callback = nil; UIManager:close(dialog); dialog = nil end
        os.remove(prog)
        Log.info("index build", data and "done" or ("failed: " .. tostring(ferr)),
            data and (tostring(data.total) .. " books") or "", (os.time() - started) .. "s")
        for _, cb in ipairs(job.waiters) do if cb then cb(data, ferr) end end
    end

    local function poll()
        local f = io.open(prog, "rb")
        if f and dialog then
            local page, pages = (f:read("*a") or ""):match("(%d+) (%d+)")
            if page then dialog:reportProgress(math.floor(tonumber(page) / math.max(tonumber(pages), 1) * 100)) end
        end
        if f then f:close() end
        if ffiutil.isSubProcessDone(pid) then
            local result = ffiutil.readAllFromFD(read_fd)
            if result == "ok" then
                os.remove(path())
                os.rename(out, path())
                Index.data = nil
                -- Commit the worker's choice only after a successful build.
                -- A manual choice or account change during the scan wins.
                finish(Index.load(store, function(found)
                    if found == nil or plugin.store ~= store or store.magazines ~= choice or not Mag.automatic(store) then return end
                    local mag = Mag.fromStore(store)
                    if found and (not mag or mag.id ~= found.id or mag.name ~= found.name) or not found and mag then
                        Mag.set(plugin, found, true)
                    end
                end))
                -- (the copy's covers, a few at a time while Wi-Fi is on)
                pcall(function() require("gzreader_libcopy").fetchCovers(plugin) end)
            else
                os.remove(out)
                finish(nil, result:match("^err (.*)$") or "index process ended unexpectedly")
            end
            return
        end
        UIManager:scheduleIn(1, poll)
    end
    UIManager:scheduleIn(1, poll)
end

--- Get an index, building it if missing; refresh in the background if stale.
function Index.get(plugin, on_ready)
    local data = Index.load(plugin.store)
    if data then
        if Index.isStale(data) and not Index.building then
            Index.build(plugin, false, nil) -- quietly refresh for next time
        end
        return on_ready(data)
    end
    Index.build(plugin, true, function(built, err)
        if built then on_ready(built) else plugin:showError(err) end
    end)
end

return Index
