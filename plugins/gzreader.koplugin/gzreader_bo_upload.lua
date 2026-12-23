--[[--
Upload to BookOrbit: the books on this Kindle that BookOrbit doesn't have (copied over USB,
sent from a browser, downloaded from Grimmory before the switch), sent to BookOrbit's
Library Dock, where uploads wait to be checked and filed into a library.

- Where: a book's Manage menu (**Upload to BookOrbit…**), and Settings → Accounts and
  services → Books → the account row → **Upload books to BookOrbit…** (the books it doesn't
  have, one or all of them).
- Needs BookOrbit's API key (Read and write) and the account's "Library Dock" permission.
- Asked first: which library's dock (the ones BookOrbit lists, GET /book-dock/docks), or
  Unsorted (the library chosen in BookOrbit). A BookOrbit without library docks: Unsorted.
- Each book in its own background process, one after another, in 1 MB pieces
  (BookOrbit:uploadToDock): the fingerprint asked first (a book BookOrbit has already isn't
  sent), an upload that stopped carries on where it was.
- Kept: store.bookorbit_sent = { [file name] = { at, to } }, so a book isn't offered twice
  while it waits in the dock; once BookOrbit has filed it, it's matched by its file like any
  other (main's matchLibraryFiles) and becomes one of BookOrbit's downloads.
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Upload = {
    PROGRESS = "/tmp/gzreader-bo-upload.progress",
    SENT_DAYS = 30, -- (how long a sent book is asked about again, and kept off the list)
    MAX_DEPTH = 4,
    running = nil,
}

local function lfs() return require("libs/libkoreader-lfs") end
local function UIManager() return require("ui/uimanager") end

local function show(text, timeout)
    UIManager():show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout })
end

local function size(bytes) return require("gzreader_progress").size(bytes) end

--- Can this Kindle upload (BookOrbit, signed in)? `key`: and its API key saved.
function Upload.can(plugin, key)
    local api = type(plugin) == "table" and plugin.api
    if not (type(api) == "table" and type(plugin.backend) == "function" and plugin:backend() == "bookorbit"
        and type(api.uploadToDock) == "function" and api:isPaired()) then return false end
    return not key or api:canUpload() == true
end

local function needKey()
    show(_("Uploading to BookOrbit needs its API key, with Read and write access (Settings → Accounts and services → Books → Connected to BookOrbit as … → BookOrbit API key), and your BookOrbit account needs the “Library Dock” permission."))
end

--- The books sent and still waiting: { [file name] = { at, to } } (old ones dropped).
function Upload.sent(plugin)
    local store = plugin.store
    if type(store.bookorbit_sent) ~= "table" then store.bookorbit_sent = {} end
    local now = os.time()
    for name, rec in pairs(store.bookorbit_sent) do
        if type(rec) ~= "table" or type(rec.at) ~= "number" or now - rec.at > Upload.SENT_DAYS * 86400 then store.bookorbit_sent[name] = nil end
    end
    return store.bookorbit_sent
end

local function fileName(path) return path:match("([^/]+)$") or path end

--- A book file BookOrbit can take that isn't one of its downloads? false, why
--- ("format", "bookorbit": it's BookOrbit's already, "missing").
function Upload.eligible(plugin, path)
    if type(path) ~= "string" or lfs().attributes(path, "mode") ~= "file" then return false, "missing" end
    local ext = path:match("%.([%w]+)$")
    local Api = require("gzreader_bookorbit")
    if not ext or not Api.UPLOAD_EXT[ext:lower()] then return false, "format" end
    if plugin:entryForPath(path) then return false, "bookorbit" end
    return true
end

--- The books in the GZreader folder that aren't BookOrbit's: { { path, name, title, bytes,
--- sent = when it was uploaded, or nil } }, by title.
function Upload.candidates(plugin)
    local out, sent = {}, Upload.sent(plugin)
    local skip = { Audiobooks = true, Music = true }
    local function walk(dir, depth)
        local ok, iter, obj = pcall(lfs().dir, dir)
        if not ok then return end
        for name in iter, obj do
            if name:sub(1, 1) ~= "." and not (depth == 1 and skip[name]) then
                local p = dir .. "/" .. name
                local mode = lfs().attributes(p, "mode")
                if mode == "directory" then
                    if not name:match("%.sdr$") and depth < Upload.MAX_DEPTH then walk(p, depth + 1) end
                elseif mode == "file" and Upload.eligible(plugin, p) then
                    out[#out + 1] = { path = p, name = name, title = name:gsub("%.[%w]+$", ""), bytes = lfs().attributes(p, "size") or 0,
                        sent = sent[name] and sent[name].at or nil }
                end
            end
        end
    end
    local dir = plugin.store.library_dir
    if type(dir) == "string" then walk(dir, 1) end
    table.sort(out, function(a, b) return a.title:lower() < b.title:lower() end)
    return out
end

---------------------------------------------------------------- sending

--- These errors stop the rest of a batch too (the next book would fail the same way).
local STOPS = { bookorbit_dock_refused = true, bookorbit_no_api_key = true, bookorbit_api_key_refused = true,
    bookorbit_api_key_read_only = true, unreachable = true, bookorbit_upload_server_full = true }

--- What one book's upload does, in its background process: { have = BookOrbit's book } when
--- BookOrbit has that file already, or uploadToDock's result; nil, err.
function Upload.job(api, path, library_id, progress_file, again)
    local hash = api.hashFile(path)
    if hash and not again then
        local matches = api:matchCheck({ hash })
        if type(matches) == "table" and matches[hash] then return { have = matches[hash].book_id or true } end
    end
    local last = 0
    return api:uploadToDock(path, library_id, function(done, total)
        if progress_file and (done == total or os.time() ~= last) then
            last = os.time()
            local f = io.open(progress_file, "w")
            if f then f:write(done, " ", total, "\n"); f:close() end
        end
    end, again)
end

--- The message after a batch.
function Upload.summary(plugin, res, dock_name)
    local lines = {}
    if #res.sent == 1 then
        lines[#lines + 1] = T(_("“%1” was sent to BookOrbit's Library Dock (%2)."), res.sent[1], dock_name)
    elseif #res.sent > 1 then
        lines[#lines + 1] = T(_("%1 books were sent to BookOrbit's Library Dock (%2)."), #res.sent, dock_name)
    end
    if #res.sent > 0 then
        lines[#lines + 1] = _("They wait there until they're filed into the library: BookOrbit may do that by itself, or you do it on BookOrbit's Library Dock page.")
    end
    if #res.have == 1 then
        lines[#lines + 1] = T(_("BookOrbit has “%1” already, so it wasn't sent."), res.have[1])
    elseif #res.have > 1 then
        lines[#lines + 1] = T(_("BookOrbit has %1 of them already, so they weren't sent."), #res.have)
    end
    for i, f in ipairs(res.failed) do
        if i > 3 then
            lines[#lines + 1] = T(_("…and %1 more not sent."), #res.failed - 3)
            break
        end
        lines[#lines + 1] = T(_("“%1” wasn't sent: %2"), f.title, plugin:describeError(f.err))
    end
    if res.stopped and res.left > 0 then lines[#lines + 1] = T(_("%1 not tried."), res.left) end
    return table.concat(lines, "\n\n")
end

--- Send `books` ({ path, title, bytes }) to `dock` ({ library_id or nil, name }), one after
--- another. on_done(res): { sent, have, failed = { { title, err } }, stopped, left }.
function Upload.send(plugin, books, dock, on_done)
    if Upload.running then
        show(_("Books are being uploaded to BookOrbit already."), 3)
        return false
    end
    local Async = require("gzreader_async")
    local Awake = require("gzreader_awake")
    local res = { sent = {}, have = {}, failed = {}, left = 0 }
    local state = { books = books, i = 0 }
    Upload.running = state
    pcall(Awake.hold, "bookorbit-upload", { what = "books being uploaded to BookOrbit", still = function() return Upload.running == state end })
    local dialog
    local function closeDialog()
        if dialog then dialog.dismiss_callback = nil; UIManager():close(dialog); dialog = nil end
    end
    local function over()
        closeDialog()
        Upload.running = nil
        pcall(Awake.release, "bookorbit-upload")
        os.remove(Upload.PROGRESS)
        plugin:save()
        Log.info("BookOrbit upload:", #res.sent, "sent,", #res.have, "it had already,", #res.failed, "failed", res.stopped and "(stopped)" or "")
        show(Upload.summary(plugin, res, dock.name))
        if on_done then on_done(res) end
    end
    local function poll()
        if Upload.running ~= state or not dialog then return end
        local f = io.open(Upload.PROGRESS, "r")
        local done = f and tonumber((f:read("*l") or ""):match("^(%d+)"))
        if f then f:close() end
        if done then pcall(dialog.reportProgress, dialog, done) end
        UIManager():scheduleIn(2, poll)
    end
    local function nextBook()
        state.i = state.i + 1
        local book = books[state.i]
        if not book then return over() end
        os.remove(Upload.PROGRESS)
        closeDialog()
        if not state.hidden then
            dialog = require("gzreader_noticebar").progress{
                title = #books > 1 and T(_("Uploading “%1” to BookOrbit (%2 of %3)…"), book.title, state.i, #books)
                    or T(_("Uploading “%1” to BookOrbit…"), book.title),
                subtitle = _("Press any key to hide; it carries on."),
                progress_max = book.bytes > 0 and book.bytes or nil, refresh_time_seconds = 2,
            }
            dialog.dismiss_callback = function() dialog = nil; state.hidden = true end
            dialog:show()
            UIManager():scheduleIn(2, poll)
        end
        local path, library_id, progress_file = book.path, dock.library_id, Upload.PROGRESS
        -- (sent before, and asked for again: sent once more, whatever BookOrbit remembers of it)
        local again = Upload.sent(plugin)[fileName(path)] ~= nil
        Async.run(plugin.api, function(api)
            return require("gzreader_bo_upload").job(api, path, library_id, progress_file, again)
        end, function(out, err)
            local name = fileName(book.path)
            if type(out) == "table" and out.have then
                res.have[#res.have + 1] = book.title
                -- (asked again at the next upkeep, and tied to BookOrbit's book: main's matchLibraryFiles)
                if type(plugin.store.bookorbit_unmatched) == "table" then plugin.store.bookorbit_unmatched[name] = nil end
            elseif type(out) == "table" then
                res.sent[#res.sent + 1] = book.title
                Upload.sent(plugin)[name] = { at = os.time(), to = dock.name }
                Log.info("BookOrbit upload: a book of", book.bytes, "bytes sent to the Library Dock", out.resumed and out.resumed > 0 and "(carried on from " .. tostring(out.resumed) .. ")" or "")
            else
                err = err or "unknown"
                res.failed[#res.failed + 1] = { title = book.title, err = err }
                Log.warn("BookOrbit upload: a book of", book.bytes, "bytes not sent:", tostring(err))
                if STOPS[err] then
                    res.stopped, res.left = true, #books - state.i
                    return over()
                end
            end
            nextBook()
        end, "upload to BookOrbit", { aside = true, timeout = 600 + math.floor(book.bytes / 10000) })
    end
    nextBook()
    return true
end

---------------------------------------------------------------- asking

--- Which dock: cb({ library_id = nil for Unsorted, name }). BookOrbit is asked for its
--- library docks; with none (or an older BookOrbit) it's Unsorted without asking.
function Upload.chooseDock(plugin, title, cb)
    local docks, err = plugin.api:docks()
    if not docks then return show(plugin:describeError(err)) end
    local unsorted = { name = _("Unsorted") }
    if #docks == 0 then return cb(unsorted) end
    local d
    local buttons = {}
    for _i, dock in ipairs(docks) do
        buttons[#buttons + 1] = { { text = dock.name, callback = function()
            UIManager():close(d)
            cb({ library_id = dock.library_id, name = dock.name })
        end } }
    end
    buttons[#buttons + 1] = { { text = _("Unsorted (choose the library in BookOrbit)"), callback = function() UIManager():close(d); cb(unsorted) end } }
    buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager():close(d) end } }
    d = require("ui/widget/buttondialog"):new{ title = title, buttons = buttons }
    UIManager():show(d)
    return d
end

--- Upload these books ({ path, title, bytes }): the dock asked, then sent.
function Upload.offer(plugin, books, on_done)
    if not Upload.can(plugin) then return end
    if not Upload.can(plugin, true) then return needKey() end
    if Upload.running then return show(_("Books are being uploaded to BookOrbit already."), 3) end
    if #books == 0 then return end
    local total = 0
    for _i, b in ipairs(books) do total = total + (b.bytes or 0) end
    local title = #books == 1 and T(_("Upload “%1” (%2) to BookOrbit's Library Dock. Which library is it for?"), books[1].title, size(total))
        or T(_("Upload %1 books (%2) to BookOrbit's Library Dock. Which library are they for?"), #books, size(total))
    require("gzreader_net").run(function()
        Upload.chooseDock(plugin, title, function(dock) Upload.send(plugin, books, dock, on_done) end)
    end, { reason = "uploading to BookOrbit" })
end

local function bookOf(path, title)
    local name = fileName(path)
    return { path = path, title = title or name:gsub("%.[%w]+$", ""), bytes = lfs().attributes(path, "size") or 0 }
end

--- A book's Manage menu: { text, callback } for a book BookOrbit doesn't have; nil otherwise.
function Upload.manageRow(plugin, path, title)
    if not Upload.can(plugin) or not Upload.eligible(plugin, path) then return nil end
    local was = Upload.sent(plugin)[fileName(path)]
    return {
        text = was and _("Upload to BookOrbit again…") or _("Upload to BookOrbit…"),
        callback = function() Upload.offer(plugin, { bookOf(path, title) }) end,
    }
end

--- Settings → … → Upload books to BookOrbit…: all of them, then each one.
function Upload.menuItems(plugin)
    local list = Upload.candidates(plugin)
    local fresh, bytes = {}, 0
    for _i, b in ipairs(list) do
        if not b.sent then fresh[#fresh + 1] = b; bytes = bytes + b.bytes end
    end
    local items = {}
    if #list == 0 then
        return { { text = _("Every book on this Kindle is in BookOrbit already."), enabled_func = function() return false end } }
    end
    if #fresh > 1 then
        items[#items + 1] = {
            text = T(_("Upload all %1 (%2)…"), #fresh, size(bytes)), separator = true,
            callback = function() Upload.offer(plugin, fresh) end,
        }
    end
    for _i, b in ipairs(list) do
        items[#items + 1] = {
            text = b.sent and T(_("%1 (sent %2)"), b.title, os.date("%d %b", b.sent)) or T(_("%1 (%2)"), b.title, size(b.bytes)),
            callback = function() Upload.offer(plugin, { b }) end,
        }
    end
    return items
end

return Upload
