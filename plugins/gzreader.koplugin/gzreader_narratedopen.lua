--[[--
A narrated EPUB (one with its own narration: EPUB 3 media overlays, such as
BookOrbit's read-along books) opened from anywhere asks how:

  * Read: the book, as any other;
  * Read with narration: the book, its narration playing from where you are,
    the sentence being read highlighted (gzreader_narration.lua);
  * Listen as audiobook: the audiobook player, with chapters and the sleep
    timer. When the server's audiobook of the same book is downloaded
    (BookOrbit's "a<id>"), that one; otherwise the narration of the EPUB
    itself, made into an audiobook once (its audio copied out of the book:
    no download, and the narration plays from that copy too).

Where you were carries over: the audiobook made from the book starts at the
sentence the narration was last at, and the book opens at the sentence the
audiobook was last at when you listened after reading.

Settings → Audio → Narrated books → "Ask how to open them" (on by default;
off: they open as books). A Kindle without sound never asks.

On the walkman: every narrated EPUB on the Kindle is an audiobook in
Downloads → Audiobooks too (Open.scan at start, Open.onWalkman after each
download): a cassette with the book's cover, title and author; a tap
listens to it (Open.listen: made into an audiobook the first time).

Also BookOrbit: a book's download asks Narrated book (its size) or Book only,
when the book has narration (Open.chooseDownload), and Home's recently read
list shows a BookOrbit book and its audiobook as one (gzreader_serverrecent).
]]

local Log = require("gzreader_log")

local Open = {
    PREFIX = "narr-", -- the audiobook made from a book: "narr-<md5 of its path>"
}

local function UIManager() return require("ui/uimanager") end
local function _(t) return require("gettext")(t) end
local function T(...) return require("ffi/util").template(...) end

--- A Kindle with sound.
function Open.sound()
    local ok, yes = pcall(function() return require("gzreader_touch").player() end)
    return ok and yes and true or false
end

--- Whether to ask for `path`.
function Open.wants(path, settings)
    settings = settings or G_reader_settings
    if settings:readSetting(require("gzreader_narration").OPEN) == "read" then return false end
    if not Open.sound() then return false end
    return require("gzreader_narration").quickCheck(path) == true
end

---------------------------------------------------------------- the audiobook from the book

--- The id of the audiobook made from the book at `path`.
function Open.idFor(path)
    return Open.PREFIX .. require("ffi/sha2").md5(path)
end

local function plugin()
    if Open.PLUGIN then return Open.PLUGIN end -- (tests)
    local ok, p = pcall(function()
        local RUI = require("apps/reader/readerui").instance
        if RUI and RUI.gzreader then return RUI.gzreader end
        local FM = require("apps/filemanager/filemanager").instance
        return FM and FM.gzreader
    end)
    return ok and p or nil
end
Open.plugin = plugin

--- The layout of the audiobook made from `book` (gzreader_narration's
--- parsed book): the audiobook player's (tracks, chapters, files) and
--- `epub_audio`, the copy of each audio file. Pure.
function Open.layout(book, title, author)
    local order, seen = {}, {}
    for _i, p in ipairs(book.pars) do
        if not seen[p.audio] then
            seen[p.audio] = true
            order[#order + 1] = p.audio
        end
    end
    local tracks, files, starts, map = {}, {}, {}, {}
    local at = 0
    for i, audio in ipairs(order) do
        local ext = (audio:match("%.(%w+)$") or "mp3"):lower()
        local name = string.format("track-%03d.%s", i, ext)
        local dur = book.duration[audio] or 0
        files[i] = name
        tracks[i] = { file = name, index = i - 1, start = at, durationMs = dur, title = nil }
        starts[audio] = at
        map[audio] = name
        at = at + dur
    end
    local chapters, done = {}, {}
    local titles = {}
    for _i, s in ipairs(book.spine or {}) do titles[s.index] = s.title end
    for _i, p in ipairs(book.pars) do
        if not done[p.index] then
            done[p.index] = true
            chapters[#chapters + 1] = { title = titles[p.index] or T(_("Part %1"), #chapters + 1), startTimeMs = starts[p.audio] + p.b }
        end
    end
    return { title = title, author = author, folder = true, durationMs = at, tracks = tracks, files = files,
        chapters = chapters, epub_audio = map, narrated_from = book.path }
end

--- Where sentence `i` is in the audiobook made from `book` (ms from its start).
function Open.msAt(layout, book, i)
    local p = book.pars[i]
    if not p then return 0 end
    for _k, t in ipairs(layout.tracks) do
        if layout.epub_audio[p.audio] == t.file then return t.start + p.b end
    end
    return 0
end

--- The sentence at `ms` of the audiobook made from `book`: its index.
function Open.sentenceAt(layout, book, ms)
    local best = 1
    for i, p in ipairs(book.pars) do
        if Open.msAt(layout, book, i) <= ms then best = i else
            -- (later sentences of another file can come before in the list only if the book jumps back)
            if p.audio == book.pars[best].audio then break end
        end
    end
    return best
end

local function readJson(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local ok, data = pcall(require("gzreader_json").decode, f:read("*a"))
    f:close()
    return ok and type(data) == "table" and data or nil
end

--- Whether an audiobook's track is there: the file, or (a Kindle that can't open MP4 files converts
--- a track once into AAC chunks beside where it was, and the file goes) its chunks.
function Open.trackThere(file)
    local lfs = require("libs/libkoreader-lfs")
    return lfs.attributes(file, "mode") == "file" or lfs.attributes(file .. ".chunks/index.json", "mode") == "file"
end

--- The copy of `audio` (a path in the EPUB at `epub`) made for its audiobook, or nil.
function Open.copiedAudio(epub, audio)
    local p = plugin()
    if not p then return nil end
    local AB = require("gzreader_audiobook")
    local dir = AB.dir(p, Open.idFor(epub))
    local data = readJson(dir .. "/audiobook.json")
    local name = data and type(data.epub_audio) == "table" and data.epub_audio[audio]
    if not name then return nil end
    local file = dir .. "/" .. name
    return Open.trackThere(file) and file or nil
end

local RESERVE = 10 * 1024 * 1024

-- On a fresh download the ZIP directory gives us a cheap estimate before
-- reading the timing files. If any tracks might be reusable, defer to the
-- exact layout below (track numbers depend on the order in the book).
local function spaceBeforeLoad(dir, path, split)
    local free = Open.freeBytes(dir)
    if not free then return true end
    local audio = Open.audioBytes(path)
    if audio == 0 then return true end
    local lfs = require("libs/libkoreader-lfs")
    local need = math.max(audio, split and lfs.attributes(path, "size") or 0) + RESERVE
    if free >= need then return true end
    local ok, entries, state = pcall(lfs.dir, dir)
    if not ok then return true end
    for name in entries, state do
        if name:match("^track%-%d+%.") then return true end
    end
    Log.warn("narration: before preparation, need", math.ceil(need / 1048576), "MB free, have", math.floor(free / 1048576))
    return false, need
end

local function spaceMessage(need)
    return T(_("Allow %1 MB of free space to prepare this narration. The original book is unchanged."), math.ceil(need / 1048576))
end

--- The audiobook made from the EPUB at `path`, made now if it isn't yet (its
--- audio copied out of the book). Returns the player's book, or nil, why.
function Open.make(p, path, title, author)
    local Narration = require("gzreader_narration")
    local AB = require("gzreader_audiobook")
    local id = Open.idFor(path)
    local have = AB.load(p, id)
    if have then return have end
    local lfs = require("libs/libkoreader-lfs")
    local dir = AB.dir(p, id)
    require("util").makePath(dir)
    local room, estimate = spaceBeforeLoad(dir, path, false)
    if not room then return nil, spaceMessage(estimate) end
    local book = Narration.load(path)
    if not book then return nil, "no narration" end
    local layout = Open.layout(book, title, author)
    layout.id = id
    local names = Narration.zipNames(path) or {}
    local _, missing = Open.slimPlan(book, layout, dir, names, Open.trackThere)
    local free = Open.freeBytes(dir)
    if free and free < missing + RESERVE then return nil, spaceMessage(missing + RESERVE) end
    local r = require("ffi/archiver").Reader:new()
    if not r:open(path) then return nil, "the book couldn't be opened" end
    for _e in r:iterate() do end
    for audio, name in pairs(layout.epub_audio) do
        local out = dir .. "/" .. name
        if not Open.trackThere(out) then
            local tmp = out .. ".part"
            local ok = r:extractToPath(audio, tmp)
            if not ok or (names[audio] and lfs.attributes(tmp, "size") ~= names[audio]) or not os.rename(tmp, out) then
                r:close()
                os.remove(tmp)
                return nil, "its audio couldn't be copied out of the book"
            end
        end
    end
    r:close()
    local meta = dir .. "/audiobook.json"
    local f = io.open(meta .. ".part", "wb")
    if not f then return nil, "couldn't write" end
    local wrote = f:write(require("gzreader_json").encode(layout))
    if not f:close() or not wrote or not os.rename(meta .. ".part", meta) then
        os.remove(meta .. ".part")
        return nil, "couldn't write"
    end
    Log.info("narration: the book made into an audiobook,", #layout.files, "audio files,", #layout.chapters, "chapters")
    -- (the narration plays from this copy now: its own copy goes)
    pcall(Narration.forgetCopy, path)
    return AB.load(p, id)
end

--- The server's audiobook of the book at `path`, downloaded: its player book, or nil.
function Open.serverAudiobook(p, path)
    local AB = require("gzreader_audiobook")
    for id, e in pairs(p.store.downloads or {}) do
        if type(e) == "table" and e.path == path and tostring(id):match("^%d+$") then
            local b = AB.load(p, "a" .. tostring(id))
            if b then return b end
        end
    end
    return nil
end

--- The book's title and author, from its file's metadata as KOReader keeps them.
local function about(path)
    local title, author
    pcall(function()
        local DocSettings = require("docsettings")
        local ds = DocSettings:open(path)
        local props = ds:readSetting("doc_props") or {}
        title, author = props.title, props.authors
    end)
    return title or path:match("([^/]+)%.%w+$"), author
end

--- Listen to the book at `path` as an audiobook.
function Open.listen(path)
    local p = plugin()
    if not p then return false end
    local AB = require("gzreader_audiobook")
    local server = Open.serverAudiobook(p, path)
    if server then
        Log.info("narration: listening to the server's audiobook of the book")
        AB.open(p, server)
        return true
    end
    local title, author = about(path)
    local InfoMessage = require("ui/widget/infomessage")
    if Open.listening or (Open.slimming and Open.slimming.path == path) then
        UIManager():show(InfoMessage:new{ text = _("Narration is already being prepared."), timeout = 3 })
        return false
    end
    local wait = require("gzreader_noticebar").progress{
        title = _("Getting the narration ready…"),
        subtitle = _("Hide to keep reading. Open the audiobook later from the shelf."),
    }
    wait.dismiss_callback = function() wait = nil end
    wait:show()
    Open.listening = path
    local kept = p.store.narration_at and p.store.narration_at[path]
    local at = kept and kept.at
    require("gzreader_narrationwork").run(path, function()
        local book, why = Open.make(p, path, title, author)
        if not book then return nil, why end
        local nb = at and require("gzreader_narration").load(path)
        return { id = book.id, position = nb and Open.msAt(book, nb, kept.i or 1) }
    end, function(result, why)
        Open.listening = nil
        local book = result and AB.load(p, result.id)
        if not book then
            if wait then wait.dismiss_callback = nil; UIManager():close(wait) end
            UIManager():show(InfoMessage:new{ text = T(_("The narration couldn't be made into an audiobook: %1."), tostring(why or "book changed")) })
            return
        end
        p.store.audiobooks = p.store.audiobooks or {}
        local e = p.store.audiobooks[book.id] or {}
        if result.position and at > (e.updated or 0) then
            e.pos_ms, e.updated = result.position, at
            p.store.audiobooks[book.id] = e
        end
        if not wait then return end
        wait.dismiss_callback = nil
        UIManager():close(wait)
        UIManager():nextTick(function() AB.open(p, book) end)
    end)
    return true
end

---------------------------------------------------------------- the narration beside the book

-- KOReader's engine reads a whole book file every time it opens it, to name
-- its cache: a 268 MB narrated EPUB took a Kindle 3 a minute and a half, at
-- every open (the Kindle reads about 3 MB a second). So a book with a lot of
-- narration inside is split, once: its audio moved out, as the audiobook made
-- from the book (the "narr-…" one: Open.make's tracks, where the narration
-- already plays from when there is one), and the EPUB written again without
-- it (gzreader_slimepub.lua, its own small process). The book then opens like
-- any other; Read with narration and Listen as audiobook work as before.
--
-- The book keeps its path, its settings beside it, and its place in
-- store.downloads (with the hash BookOrbit knows it by, taken at download: the
-- new file's own isn't asked for). While it's being done: <dir>/slim.json (what
-- for), slim.plan, slim.progress, and <book>.gz-slim (the new EPUB), in the
-- audiobook's folder <dir>.

Open.SLIM_MIN = 20 * 1024 * 1024 -- (less narration than this inside: left as it is)
Open.SLIM_OUT = ".gz-slim"
Open.declined = {} -- [path] = true: asked this run, not now

local AUDIO_EXT = { mp3 = true, m4a = true, m4b = true, mp4 = true, aac = true, ogg = true, opus = true, oga = true, wav = true, flac = true }

--- How much audio the narrated EPUB at `path` has inside it (bytes), from its
--- list of files alone; 0 when it isn't narrated or has none inside.
function Open.audioBytes(path)
    local N = require("gzreader_narration")
    if N.quickCheck(path) ~= true then return 0 end
    local n = 0
    for name, size in pairs(N.zipNames(path) or {}) do
        local ext = name:match("%.(%w+)$")
        if ext and AUDIO_EXT[ext:lower()] then n = n + size end
    end
    return n
end

function Open.freeBytes(dir)
    local ok, du = pcall(function() return require("util").diskUsage(dir) end)
    return ok and type(du) == "table" and tonumber(du.available) or nil
end

local function slimFiles(p, path)
    local dir = require("gzreader_audiobook").dir(p, Open.idFor(path))
    return dir, dir .. "/slim.json", dir .. "/slim.plan", dir .. "/slim.progress"
end

local function progressOf(prog)
    local f = io.open(prog, "rb")
    local text = f and f:read("*l")
    if f then f:close() end
    return text
end

local function bookOpen(path)
    local RUI = package.loaded["apps/reader/readerui"]
    local ui = type(RUI) == "table" and rawget(RUI, "instance") or nil
    return type(ui) == "table" and type(ui.document) == "table" and ui.document.file == path or false
end

--- What the split of `book` (gzreader_narration's) needs: the audiobook's
--- layout, and the plan's lines (each audio file in the EPUB and where it
--- goes; "-" when it's there already). Pure but for `there(file)`.
function Open.slimPlan(book, layout, dir, inside, there)
    local lines, copy_bytes = {}, 0
    local seen = {}
    for _i, par in ipairs(book.pars) do
        local audio = par.audio
        if not seen[audio] and inside[audio] then
            seen[audio] = true
            local dest = dir .. "/" .. layout.epub_audio[audio]
            if there(dest) then dest = "-" else copy_bytes = copy_bytes + inside[audio] end
            lines[#lines + 1] = audio .. "\t" .. dest
        end
    end
    return lines, copy_bytes
end

--- Take the new EPUB into use, once the split has finished: the audiobook's
--- layout written, the book replaced. true; false, "open" while the book is
--- being read (it's done when it closes); false, why otherwise.
function Open.finishSlim(p, path)
    local lfs = require("libs/libkoreader-lfs")
    local Narration = require("gzreader_narration")
    local dir, record, plan, prog = slimFiles(p, path)
    local rec = readJson(record)
    if not rec or rec.path ~= path then return false, "nothing to finish" end
    local out = path .. Open.SLIM_OUT
    local text = progressOf(prog) or ""
    if not text:match("^done") or lfs.attributes(out, "mode") ~= "file" then return false, "not done" end
    if bookOpen(path) then return false, "open" end
    for _audio, name in pairs(rec.layout.epub_audio or {}) do
        if not Open.trackThere(dir .. "/" .. name) then return false, "an audio file is missing" end
    end
    local before = lfs.attributes(path, "size") or 0
    -- (an audiobook made from the book before: its file kept, marked)
    local layout = readJson(dir .. "/audiobook.json") or rec.layout
    layout.beside = true
    local f = io.open(dir .. "/audiobook.json.part", "wb")
    if not f then return false, "couldn't write" end
    local wrote = f:write(require("gzreader_json").encode(layout))
    if not f:close() or not wrote or not os.rename(dir .. "/audiobook.json.part", dir .. "/audiobook.json") then
        os.remove(dir .. "/audiobook.json.part")
        return false, "couldn't save the audio tracks"
    end
    if not os.rename(out, path) then return false, "the book couldn't be replaced" end
    os.remove(record); os.remove(plan); os.remove(prog); os.remove(prog .. ".exit")
    -- (what was known of the file as it was)
    Narration.books[path] = nil
    Narration.checked = nil
    Narration.listed = nil
    if p.store.narration_no then p.store.narration_no[path] = nil end
    pcall(Narration.forgetCopy, path)
    pcall(Open.onWalkman, p, path)
    if p.save then p:save() end
    Log.info("narration: moved beside the book:", math.floor(before / 1048576), "MB book now", math.floor((lfs.attributes(path, "size") or 0) / 1024), "KB")
    return true
end

--- A split left from before (GZreader closed meanwhile, or the book was open
--- when it finished): finished now if it was done; cleared away if it stopped.
function Open.finishPending(p, path)
    local lfs = require("libs/libkoreader-lfs")
    if not (p and p.store and p.libraryDir) then return false end
    local record, plan, prog = select(2, slimFiles(p, path))
    if lfs.attributes(record, "mode") ~= "file" then return false end
    if Open.slimming and Open.slimming.path == path then return false end
    local text = progressOf(prog) or ""
    if text:match("^done") then return Open.finishSlim(p, path) end
    -- (still being written by a process started before GZreader last closed: left to it)
    local touched = lfs.attributes(prog, "modification")
    if touched and os.time() - touched < 120 and not text:match("^failed") and lfs.attributes(prog .. ".exit", "mode") ~= "file" then return false end
    os.remove(path .. Open.SLIM_OUT)
    os.remove(record); os.remove(plan); os.remove(prog); os.remove(prog .. ".exit")
    Log.info("narration: a move beside the book that stopped part-way was cleared away")
    return false
end

-- Build the list of tracks and their sentence timings off the UI thread.
-- Only the small plan summary comes back through the worker pipe.
local function prepareSlim(p, path, title, author)
    local lfs = require("libs/libkoreader-lfs")
    local Narration = require("gzreader_narration")
    local dir, record, plan, prog = slimFiles(p, path)
    local book = Narration.load(path)
    if not book then return false, "no narration" end
    local names = Narration.zipNames(path) or {}
    local inside, inside_bytes = {}, 0
    for _i, par in ipairs(book.pars) do
        if names[par.audio] and not inside[par.audio] then
            inside[par.audio] = names[par.audio]
            inside_bytes = inside_bytes + names[par.audio]
        end
    end
    if inside_bytes <= 0 then return false, "none inside" end
    local layout = Open.layout(book, title, author)
    layout.id = Open.idFor(path)
    local lines, copy_bytes = Open.slimPlan(book, layout, dir, inside, Open.trackThere)
    -- room for the audio's copy and the new book, while the old one is still there
    local size = lfs.attributes(path, "size") or 0
    local need = copy_bytes + math.max(0, size - inside_bytes) + RESERVE
    local free = Open.freeBytes(dir)
    if free and free < need then
        Log.warn("narration: not moved beside the book: needs", math.floor(need / 1048576), "MB free, has", math.floor(free / 1048576))
        return false, "full", need
    end
    local out = path .. Open.SLIM_OUT
    os.remove(out); os.remove(prog); os.remove(prog .. ".exit")
    local f = io.open(record, "wb")
    if not f then return false, "couldn't write" end
    f:write(require("gzreader_json").encode({ path = path, layout = layout, inside = inside_bytes, at = os.time() }))
    f:close()
    f = io.open(plan, "wb")
    if not f then return false, "couldn't write" end
    f:write(path, "\n", out, "\n", prog, "\n", table.concat(lines, "\n"), "\n")
    f:close()
    return { size = size, inside = inside_bytes, copies = copy_bytes, count = #lines }
end

local function launchSlim(p, path, opts, title, prepared)
    local lfs = require("libs/libkoreader-lfs")
    local AB = require("gzreader_audiobook")
    local record, plan, prog = select(2, slimFiles(p, path))
    local out, size = path .. Open.SLIM_OUT, prepared.size
    local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
    local script = (require("gzreader_audioengine").root or "plugins/gzreader.koplugin") .. "/gzreader_slimepub.lua"
    local nice = os.execute("nice -n 19 true >/dev/null 2>&1") == 0 and "nice -n 19 " or ""
    local cmd = string.format("%s%s %s %s", nice, AB.luajit(), q(script), q(plan))
    os.execute(string.format("(%s >/dev/null 2>&1; echo $? > %s) >/dev/null 2>&1 &", cmd, q(prog .. ".exit")))
    local time = require("ui/time")
    local function secs() return time.to_s(time.now()) end
    local state = { path = path, title = title, started = secs(), total = size, done = 0 }
    Open.slimming = state
    Log.info("narration: moving", math.floor(prepared.inside / 1048576), "MB of narration beside the book (", prepared.count, "audio files,",
        math.floor(prepared.copies / 1048576), "MB to copy )")
    local Awake = require("gzreader_awake")
    pcall(Awake.hold, "narration-beside", { what = "a book's narration being moved beside it", still = function() return Open.slimming == state end })
    local dialog
    if opts.dialog then
        dialog = require("gzreader_noticebar").progress{
            title = T(_("Moving the narration of “%1” beside the book…"), title or ""),
            subtitle = _("Done once per book: it opens quickly after this. Press any key to hide; it carries on."),
            progress_max = size > 0 and size or nil, refresh_time_seconds = 2,
        }
        dialog.dismiss_callback = function() dialog = nil; state.hidden = true end
        dialog:show()
    end
    local last_text, last_change = nil, secs()
    local function over(ok, why)
        if dialog then dialog.dismiss_callback = nil; UIManager():close(dialog); dialog = nil end
        Open.slimming = nil
        pcall(Awake.release, "narration-beside")
        if ok then
            Log.info("narration: beside the book after", math.floor(secs() - state.started + 0.5) .. " s")
        else
            Log.warn("narration: couldn't be moved beside the book:", tostring(why))
            os.remove(out); os.remove(record); os.remove(plan); os.remove(prog); os.remove(prog .. ".exit")
        end
        if opts.on_done then opts.on_done(ok, why, state.hidden) end
    end
    local poll
    local function finish()
        local ok, why = Open.finishSlim(p, path)
        if ok then return over(true) end
        if why == "open" then
            -- (being read: swapped in once it's closed)
            if dialog then dialog.dismiss_callback = nil; UIManager():close(dialog); dialog = nil end
            state.waiting = true
            return UIManager():scheduleIn(10, finish)
        end
        over(false, why)
    end
    poll = function()
        if Open.slimming ~= state then return end
        local text = progressOf(prog)
        if text and text ~= last_text then last_text, last_change = text, secs() end
        local d = text and tonumber(text:match("^(%d+) %d+$"))
        if d then
            state.done = d
            if dialog then dialog:reportProgress(math.min(d, size)) end
        end
        if text and text:match("^done") then return finish() end
        local failed = text and text:match("^failed: (.*)$")
        if failed then return over(false, failed) end
        if lfs.attributes(prog .. ".exit", "mode") == "file" then
            -- (its last word may have come with it)
            text = progressOf(prog) or ""
            if text:match("^done") then return finish() end
            return over(false, text:match("^failed: (.*)$") or "it stopped")
        end
        if secs() - last_change > 300 then return over(false, "no progress for 5 minutes") end
        UIManager():scheduleIn(2, poll)
    end
    UIManager():scheduleIn(2, poll)
    return true
end

--- Reserve the split while the worker prepares it, so opening the EPUB
--- meanwhile cannot discard a half-written plan or start a second copy.
function Open.startSlim(p, path, opts)
    opts = opts or {}
    if Open.slimming or Open.listening == path then return false, "busy" end
    local dir = slimFiles(p, path)
    require("util").makePath(dir)
    local room, estimate = spaceBeforeLoad(dir, path, true)
    if not room then return false, "full", estimate end
    local title, author = about(path)
    local state = { path = path, preparing = true }
    Open.slimming = state
    local wait
    if opts.dialog then
        wait = require("gzreader_noticebar").progress{ title = _("Reading narration timings…") }
        wait.dismiss_callback = function() wait = nil; state.hidden = true end
        wait:show()
    end
    local started, reason, need, queued = true
    require("gzreader_narrationwork").run(path, function()
        local plan, why, bytes = prepareSlim(p, path, title, author)
        return plan or { error = why, need = bytes }
    end, function(plan, why)
        if wait then wait.dismiss_callback = nil; UIManager():close(wait) end
        if Open.slimming ~= state then return end
        Open.slimming = nil
        if not plan or plan.error then
            started, reason, need = false, plan and plan.error or why, plan and plan.need
            if queued and opts.on_done then opts.on_done(false, need and spaceMessage(need) or reason, state.hidden) end
            return
        end
        if state.hidden then opts.dialog = false end
        launchSlim(p, path, opts, title, plan)
        Open.slimming.hidden = state.hidden
    end)
    queued = true
    return started, reason, need
end

--- Whether opening `path` should offer the move first: a narrated EPUB with
--- enough audio inside, on a Kindle with sound, not said no to this run.
function Open.shouldOfferSlim(path)
    if Open.declined[path] or Open.slimming or not Open.sound() then return false end
    return Open.audioBytes(path) >= Open.SLIM_MIN
end

--- The offer, before a book with its narration inside opens: go() opens it
--- (now when it's "not now"; after the move otherwise, if its window is
--- still up: hidden, a message says when it's ready).
function Open.offerSlim(p, path, go)
    local ConfirmBox = require("ui/widget/confirmbox")
    local InfoMessage = require("ui/widget/infomessage")
    local title = about(path)
    local size = Open.audioBytes(path)
    UIManager():show(ConfirmBox:new{
        text = T(_("“%1” has its narration inside it (%2 MB), so it takes a long time to open, every time.\n\nGZreader can move the narration beside the book: it then opens in seconds, and the narration plays as before. This takes a few minutes, once."),
            title, math.floor(size / 1048576 + 0.5)),
        ok_text = _("Move it"),
        cancel_text = _("Not now"),
        ok_callback = function()
            local started, why, need = Open.startSlim(p, path, { dialog = true, on_done = function(ok, err, hidden)
                Open.declined[path] = true -- (not asked again this run, whatever came of it)
                if not ok then
                    UIManager():show(InfoMessage:new{ text = T(_("The narration couldn't be moved beside the book (%1). The book is as it was."), tostring(err)) })
                    return
                end
                if hidden then
                    UIManager():show(InfoMessage:new{ text = T(_("“%1” is ready: it opens quickly now."), title), timeout = 4 })
                else
                    go()
                end
            end })
            if not started then
                Open.declined[path] = true
                if why == "full" then
                    UIManager():show(InfoMessage:new{ text = T(_("There isn't room to do that: it needs %1 MB free. The book opens as it is."), math.ceil((need or 0) / 1048576)) })
                end
                go()
            end
        end,
        cancel_callback = function()
            Open.declined[path] = true
            go()
        end,
    })
end

--- After a download (gzreader_download.lua): a book that came with a lot of
--- narration inside has it moved beside it straight away, quietly.
function Open.afterDownload(p, path)
    if not Open.sound() or Open.slimming or Open.audioBytes(path) < Open.SLIM_MIN then return false end
    Open.declined[path] = true
    return Open.startSlim(p, path, {})
end

--- The book whose narration the audiobook `id` is, when that narration is
--- only there (moved beside the book): its path. Deleting such an audiobook
--- would leave the book without its narration.
function Open.narrationOf(p, id)
    if not tostring(id):match("^" .. Open.PREFIX:gsub("%-", "%%-")) then return nil end
    local lfs = require("libs/libkoreader-lfs")
    local data = readJson(require("gzreader_audiobook").dir(p, id) .. "/audiobook.json")
    local path = data and data.beside and data.narrated_from
    if type(path) == "string" and lfs.attributes(path, "mode") == "file" then return path end
    return nil
end

--- A book deleted (gzreader_homemenu.lua): the narration moved beside it goes too.
function Open.bookDeleted(p, path)
    local id = Open.idFor(path)
    local data = readJson(require("gzreader_audiobook").dir(p, id) .. "/audiobook.json")
    if data and data.beside then
        require("gzreader_audiobook").delete(p, id)
        Log.info("narration: the narration beside a deleted book removed too")
        return true
    end
    return false
end

---------------------------------------------------------------- on the walkman

local function unescape(s)
    return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&"))
end

--- From an EPUB's OPF (at `opf_path` in it): { title, author, cover = the
--- cover picture's path in the EPUB }. Pure.
function Open.parseMeta(xml, opf_path)
    xml = xml or ""
    local function dc(name)
        local v = xml:match("<dc:" .. name .. "[^>]*>(.-)</dc:" .. name .. ">")
        v = v and unescape(v:gsub("<[^>]+>", "")):gsub("^%s+", ""):gsub("%s+$", "") or nil
        return v ~= "" and v or nil
    end
    local items, cover = {}, nil
    for tag in xml:gmatch("<[%w:]*item%s[^>]*>") do
        local id, href = tag:match('%sid="([^"]*)"'), tag:match('%shref="([^"]*)"')
        if id and href then
            items[id] = href
            if (tag:match('%sproperties="([^"]*)"') or ""):match("cover%-image") then cover = href end
        end
    end
    if not cover then
        for tag in xml:gmatch("<[%w:]*meta%s[^>]*>") do
            if tag:match('name="cover"') then
                local id = tag:match('content="([^"]*)"')
                cover = id and items[id] or cover
            end
        end
    end
    local N = require("gzreader_narration")
    return { title = dc("title"), author = dc("creator"), cover = cover and N.resolve(opf_path, unescape(cover)) or nil }
end

--- The EPUB at `path`: { title, author, cover = its picture's bytes } (any of them nil).
function Open.aboutFile(path)
    local out = {}
    pcall(function()
        local N = require("gzreader_narration")
        local r = require("ffi/archiver").Reader:new()
        if not r:open(path) then return end
        for _e in r:iterate() do end
        local function read(name) return name and r:extractToMemory(name) or nil end
        local opf = N.parseContainer(read("META-INF/container.xml"))
        local xml = opf and read(opf)
        if xml then
            local m = Open.parseMeta(xml, opf)
            out.title, out.author = m.title, m.author
            if m.cover then out.cover = read(m.cover) end
        end
        r:close()
    end)
    return out
end

--- The narrated EPUB at `path` as an audiobook in Downloads → Audiobooks (the
--- walkman): its cassette with the book's cover, title and author; a tap
--- listens to it (gzreader_abfolder.lua's open). A fresh book's cover can
--- take several passes through a very large archive. Leave it in the worker,
--- send only the title and author back and change the shelf in the parent.
function Open.onWalkman(p, path, ready)
    if not (p and p.store) or require("gzreader_narration").quickCheck(path) ~= true then return false end
    local lfs = require("libs/libkoreader-lfs")
    local AB = require("gzreader_audiobook")
    local Folder = require("gzreader_abfolder")
    local id = Open.idFor(path)
    p.store.audiobooks = p.store.audiobooks or {}
    local e = p.store.audiobooks[id]
    if e and e.narrated == path and e.title then
        local stub = Folder.stubPath(p, id)
        if not stub or lfs.attributes(stub, "mode") ~= "file" then Folder.writeStub(p, id) end
        if ready then ready(true) end
        return true
    end
    local dir = AB.dir(p, id)
    require("gzreader_narrationwork").run(path, function()
        local a = Open.aboutFile(path)
        local cover = dir .. "/cover.jpg"
        if a.cover and a.cover ~= "" and lfs.attributes(cover, "mode") ~= "file" then
            require("util").makePath(dir)
            local f = io.open(cover .. ".part", "wb")
            if f then
                local wrote = f:write(a.cover)
                if not f:close() or not wrote or not os.rename(cover .. ".part", cover) then os.remove(cover .. ".part") end
            end
        end
        return { title = a.title, author = a.author }
    end, function(a)
        if a then
            local entry = p.store.audiobooks[id] or {}
            local title, author = about(path)
            entry.title, entry.author, entry.narrated = a.title or title, a.author or author, path
            p.store.audiobooks[id] = entry
            Folder.writeStub(p, id)
            Log.info("narration: a narrated book on the walkman")
        end
        if ready then ready(a ~= nil) end
    end)
    return true
end

--- Every narrated EPUB on the Kindle as an audiobook on the walkman, and off
--- it again when its book has gone. `done(n)`: how many are on it.
--- A few books a tick, so the Kindle keeps answering; a book seen not to be
--- narrated (its size and time unchanged) isn't looked into again.
function Open.scan(p, done)
    if not (p and p.store and p.libraryDir) or not Open.sound() then return end
    local lfs = require("libs/libkoreader-lfs")
    local Folder = require("gzreader_abfolder")
    local root, skip = p:libraryDir(), Folder.entryDir(p)
    local found = {}
    local function walk(dir, depth)
        if depth > 6 or dir == skip then return end
        local ok, iter, st = pcall(lfs.dir, dir)
        if not ok then return end
        for name in iter, st do
            if name:sub(1, 1) ~= "." and not name:match("%.sdr$") then
                local path = dir .. "/" .. name
                local mode = lfs.attributes(path, "mode")
                if mode == "directory" then walk(path, depth + 1)
                elseif mode == "file" and name:lower():match("%.epub$") then found[#found + 1] = path end
            end
        end
    end
    walk(root, 0)
    p.store.narration_no = p.store.narration_no or {}
    local no, n, i = p.store.narration_no, 0, 1
    local function key(path)
        local a = lfs.attributes(path) or {}
        return tostring(a.size) .. "|" .. tostring(a.modification)
    end
    local function step()
        for _k = 1, 8 do
            local path = found[i]
            if not path then
                -- (a narrated book that's gone, not made into an audiobook: off the walkman)
                for id, e in pairs(p.store.audiobooks or {}) do
                    if type(e) == "table" and e.narrated and lfs.attributes(e.narrated, "mode") ~= "file"
                        and lfs.attributes(require("gzreader_audiobook").dir(p, id) .. "/audiobook.json", "mode") ~= "file" then
                        Folder.removeStub(p, id)
                        p.store.audiobooks[id] = nil
                    end
                end
                if p.save then p:save() end
                if done then done(n) end
                return
            end
            i = i + 1
            -- (its narration's move beside it, left to finish when GZreader last closed)
            pcall(Open.finishPending, p, path)
            if no[path] ~= key(path) then
                local waiting = false
                local narrated = Open.onWalkman(p, path, function(added)
                    if added then n = n + 1; no[path] = nil end
                    if waiting then UIManager():scheduleIn(0.2, step) end
                    waiting = nil
                end)
                if not narrated then
                    no[path] = key(path)
                elseif waiting == false then
                    waiting = true
                    return
                end
            end
        end
        UIManager():scheduleIn(0.2, step)
    end
    step()
end

--- Where the narration is now, kept for the audiobook (narration's place).
function Open.noteSentence(path, i)
    local p = plugin()
    if not (p and path and i) then return end
    p.store.narration_at = p.store.narration_at or {}
    p.store.narration_at[path] = { i = i, at = os.time() }
end

--- After the book opens: at the sentence the audiobook made from it was
--- last at, when that's newer than the book's own place.
function Open.catchUp(ui, ready)
    local p = plugin()
    local path = ui and ui.document and ui.document.file
    if not (p and path) then return end
    local e = p.store.audiobooks and p.store.audiobooks[Open.idFor(path)]
    if type(e) ~= "table" or not e.pos_ms or not e.updated then return end
    local kept = p.store.narration_at and p.store.narration_at[path]
    if type(kept) == "table" and (kept.at or 0) >= e.updated then return end
    local lfs = require("libs/libkoreader-lfs")
    local DocSettings = require("docsettings")
    local sidecar = DocSettings:findSidecarFile(path)
    local read_at = sidecar and lfs.attributes(sidecar, "modification") or 0
    if read_at >= e.updated then return end
    local AB = require("gzreader_audiobook")
    local ab = AB.load(p, Open.idFor(path))
    if not ab then return end
    local Narration = require("gzreader_narration")
    local pos = ui.document.getXPointer and ui.document:getXPointer()
    Narration.withBook(ui, function(nb)
        -- Do not move someone who has already turned the page.
        if nb and (not pos or ui.document:getXPointer() == pos) then
            local par = nb.pars[Open.sentenceAt(ab, nb, e.pos_ms)]
            local link = Narration.linkFor(par.index, par.id)
            local ok = pcall(function()
                if ui.document:isXPointerInDocument(link) then
                    local xp = ui.document:getNormalizedXPointer(link)
                    ui:handleEvent(require("ui/event"):new("GotoXPointer", xp, xp))
                end
            end)
            Log.info("narration: the book opened where the audiobook was", ok and "" or "(not found)")
        end
        if ready then ready() end
    end)
    return true
end

---------------------------------------------------------------- asking

--- The question for `path`: go("read" | "narration" | "listen").
function Open.ask(path, go)
    local ButtonDialog = require("ui/widget/buttondialog")
    local title = about(path)
    local d
    local function pick(how) return function() UIManager():close(d); go(how) end end
    d = ButtonDialog:new{
        title = T(_("“%1” has its own narration."), title),
        buttons = {
            { { text = _("Read"), callback = pick("read") } },
            { { text = _("Read with narration"), callback = pick("narration") } },
            { { text = _("Listen as audiobook"), callback = pick("listen") } },
        },
    }
    UIManager():show(d)
    return d
end

--- Opening books asks first, for narrated EPUBs (wraps ReaderUI.showReader).
function Open.install()
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI._gz_narrated_hook then return end
    ReaderUI._gz_narrated_hook = true
    local orig = ReaderUI.showReader
    function ReaderUI:showReader(file, provider, seamless, forced, after_open, ...)
        local reloading = rawget(self, "reloading")
        if not reloading and not seamless and type(file) == "string" and file:lower():match("%.epub$") then
            -- (the narration moved beside the book: what was left to finish; and the offer to)
            local p = plugin()
            if p then pcall(Open.finishPending, p, file) end
            local okw, offer = pcall(Open.shouldOfferSlim, file)
            if p and okw and offer then
                local rest0, me0 = { ... }, self
                return Open.offerSlim(p, file, function()
                    return ReaderUI.showReader(me0, file, provider, seamless, forced, after_open, unpack(rest0))
                end)
            end
        end
        if reloading or seamless or Open.skip or not Open.wants(file) then
            Open.skip = nil
            if not reloading and not seamless and Open.sound() and require("gzreader_narration").quickCheck(file) then
                -- (opened without asking: still at the audiobook's place when that's newer)
                local cb = after_open
                after_open = function(ui, ...)
                    pcall(Open.catchUp, ui)
                    if cb then return cb(ui, ...) end
                end
            end
            return orig(self, file, provider, seamless, forced, after_open, ...)
        end
        local rest = { ... }
        local me = self
        Open.ask(file, function(how)
            Log.info("narration: a narrated book opened:", how)
            if how == "listen" then return Open.listen(file) end
            local cb = after_open
            local function opened(ui, ...)
                local doc = ui.document
                local function ready()
                    if how ~= "narration" then return end
                    UIManager():scheduleIn(1, function()
                        if not doc or ui.document ~= doc or doc.file ~= file then return end
                        local ok, why, fmt = require("gzreader_narration").play(ui)
                        if not ok and why ~= "converting" then require("gzreader_narration").couldnt(why, fmt) end
                    end)
                end
                local ok, pending = pcall(Open.catchUp, ui, ready)
                if not ok or not pending then ready() end
                if cb then return cb(ui, ...) end
            end
            return orig(me, file, provider, seamless, forced, opened, unpack(rest))
        end)
    end
    return true
end

---------------------------------------------------------------- BookOrbit: downloading

--- A size in MB, for the question.
local function mb(bytes)
    if not tonumber(bytes) then return nil end
    return string.format("%.0f MB", math.max(1, bytes / 1048576))
end

--- The book-only copy's size for a label: "12 MB", "≈ 12 MB" (worked out from the
--- narrated copy less its audio, before BookOrbit has made it), or nil. Pure.
function Open.textSize(info)
    local m = mb(info and info.text)
    if m and info.text_about then return "\u{2248} " .. m end
    return m
end

--- The question for a narrated BookOrbit book being downloaded: `info` =
--- { narrated = bytes, text = bytes or nil }; go("original" | "audioless_epub").
function Open.askDownload(title, info, go)
    if not Open.sound() then return go("audioless_epub") end
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local function pick(v) return function() UIManager():close(d); go(v) end end
    local narrated = mb(info.narrated)
    local text = Open.textSize(info)
    d = ButtonDialog:new{
        title = T(_("“%1” has its own narration. Download:"), title or ""),
        buttons = {
            { { text = narrated and T(_("Narrated book (%1)"), narrated) or _("Narrated book"), callback = pick("original") } },
            { { text = text and T(_("Book only (%1)"), text) or _("Book only (smaller)"), callback = pick("audioless_epub") } },
            { { text = _("Cancel"), callback = function() UIManager():close(d) end } },
        },
    }
    UIManager():show(d)
    return d
end

--- Before a BookOrbit book downloads (asked from a book's page or the
--- Catalog): if it has narration, ask which; then cont(book) with
--- book.gz_variant set ("original" or "audioless_epub"), or not at all
--- (Cancel). Books without narration: cont(book) at once.
function Open.chooseDownload(p, book, cont)
    if not (p and p.api and p.api.readAloudChoices) or book.gz_variant then return cont(book) end
    require("gzreader_async").run(p.api, function(api) return api:readAloudChoices(book.id) end, function(info)
        if type(info) ~= "table" or not info.has then return cont(book) end
        Open.askDownload(book.title, info, function(v)
            local b = {}
            for k, val in pairs(book) do b[k] = val end
            b.gz_variant = v
            if v == "original" and info.narrated then b.fileSizeKb = math.ceil(info.narrated / 1024) end
            if v == "audioless_epub" then b.fileSizeKb = info.text and math.ceil(info.text / 1024) or nil end
            Log.info("narration: downloading a narrated book as", v)
            cont(b)
        end)
    end, "read-aloud choices")
end

--- `book` to download as `variant`, with that copy's size (from `info`, readAloudChoices').
function Open.asVariant(book, info, variant)
    local b = {}
    for k, val in pairs(book) do b[k] = val end
    b.gz_variant = variant
    local bytes = info and (variant == "original" and info.narrated or info.text)
    b.fileSizeKb = bytes and math.ceil(bytes / 1024) or (variant == "original" and book.fileSizeKb or nil)
    return b
end

--- The book page's two choices for a narrated book (gzreader_bookpage.lua):
--- { { variant, label } ×2 }, with the sizes when known. Pure.
function Open.pageChoices(info)
    local narrated, text = mb(info and info.narrated), Open.textSize(info)
    return {
        { variant = "original", label = narrated and T(_("With narration · %1"), narrated) or _("With narration") },
        { variant = "audioless_epub", label = text and T(_("Book only · %1"), text) or _("Book only (smaller)") },
    }
end

---------------------------------------------------------------- a downloaded book: its narration after all

--- The BookOrbit id of the downloaded book at `path`, or nil.
function Open.downloadedId(p, path)
    for id, e in pairs(p and p.store and p.store.downloads or {}) do
        if type(e) == "table" and e.path == path then return id, e end
    end
end

--- Whether a book's hold menu offers Download with narration: a BookOrbit
--- EPUB on the Kindle whose copy has no narration (BookOrbit is asked when tapped).
function Open.canAddNarration(p, path)
    if not Open.sound() then return false end
    if not (p and type(path) == "string" and path:lower():match("%.epub$")) then return false end
    local okb, backend = pcall(function() return p:backend() end)
    if not okb or backend ~= "bookorbit" then return false end
    local id = Open.downloadedId(p, path)
    if not id or tostring(id):sub(1, #require("gzreader_bookorbit").AUDIO_PREFIX) == require("gzreader_bookorbit").AUDIO_PREFIX then return false end
    return require("gzreader_narration").quickCheck(path) ~= true
end

--- The hold menu's Download with narration: asks BookOrbit, then the narrated
--- copy replaces the one at `path` (same file: its place, highlights and
--- notes on the Kindle stay).
function Open.addNarration(p, path)
    local InfoMessage = require("ui/widget/infomessage")
    local id, e = Open.downloadedId(p, path)
    if not id then return end
    local RUI = require("apps/reader/readerui").instance
    if RUI and RUI.document and RUI.document.file == path then
        return UIManager():show(InfoMessage:new{ text = _("Close the book first: its copy can't be replaced while it's open.") })
    end
    local title = e.title or path:match("([^/]+)%.[^.]+$")
    local authors
    if type(e.authors) == "string" then
        authors = {}
        for a in e.authors:gmatch("[^\n]+") do authors[#authors + 1] = a end
    end
    local book = { id = tonumber(id) or id, title = title, authors = authors, primaryFileType = "epub",
        primaryFileId = e.file_id }
    require("gzreader_net").run(function()
        require("gzreader_async").run(p.api, function(api) return api:readAloudChoices(book.id) end, function(info)
            if type(info) ~= "table" or not info.has then
                return UIManager():show(InfoMessage:new{ text = T(_("BookOrbit has no narration for “%1”."), title) })
            end
            local size = mb(info.narrated)
            UIManager():show(require("ui/widget/confirmbox"):new{
                text = T(_("Download “%1” with its narration%2?\n\nIt replaces the copy on this Kindle. Your place, highlights and notes stay."),
                    title, size and (" (" .. size .. ")") or ""),
                ok_text = _("Download"),
                ok_callback = function()
                    Log.info("narration: downloading the narrated copy over the one on the Kindle")
                    p:downloadAndOpen(Open.asVariant(book, info, "original"), nil, { no_open = true, gz_asked = true, gz_path = path })
                end,
            })
        end, "read-aloud choices")
    end, { reason = "a book's narration" })
end

---------------------------------------------------------------- a book and its audiobook, neither on the Kindle

--- The choices for a BookOrbit book that has an audiobook too (Home's recently read, the
--- Catalog's Audiobooks page): { { how, label } … }: "narrated" (with its size) when the
--- EPUB has narration, "ebook" (book only), "audio" (the audiobook only). Pure.
function Open.bothChoices(info, audio_bytes)
    local out = {}
    local narrated = info and info.has
    if narrated then
        local m = mb(info.narrated)
        out[#out + 1] = { how = "narrated", label = m and T(_("Narrated book · %1"), m) or _("Narrated book") }
    end
    local t = narrated and Open.textSize(info) or nil
    out[#out + 1] = { how = "ebook", label = t and T(_("Ebook only · %1"), t) or _("Ebook only") }
    local a = mb(audio_bytes)
    out[#out + 1] = { how = "audio", label = a and T(_("Audiobook only · %1"), a) or _("Audiobook only") }
    return out
end

--- The book's id for an audiobook of BookOrbit's ("a104": 104), or nil.
function Open.bookIdOfAudio(id)
    local b = tostring(id or ""):match("^a(%d+)$")
    return b and tonumber(b) or nil
end

--- The audiobook downloaded and played (as its own Download & listen does).
function Open.downloadAudio(p, audio)
    local AB = require("gzreader_audiobook")
    local b = AB.load(p, audio.id)
    if b then return AB.open(p, b) end
    require("ui/network/manager"):runWhenOnline(function()
        AB.download(p, audio, function(got, err)
            if got then AB.open(p, got) else p:showError(err) end
        end)
    end)
end

--- The hold menu's row for `path` (gzreader_homemenu.lua), or nil.
function Open.manageRow(path)
    local p = plugin()
    if not Open.canAddNarration(p, path) then return nil end
    return { text = _("Download with narration"), callback = function() Open.addNarration(p, path) end }
end

return Open
