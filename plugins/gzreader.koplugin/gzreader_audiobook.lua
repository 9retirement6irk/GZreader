--[[--
Grimmory audiobooks on the Kindle: download, listen, chapters, sleep timer,
progress synced with Grimmory's own audiobook progress (the web player's).
Or Plex's (Settings → Accounts and services → Audiobooks): an album of a Plex
library is a book (id "plex-<album key>", book.plex = { key, thumb }), its
tracks the book's files (gzreader_plex.lua Plex:audiobookInfo), and the
listening position goes to the track's place in Plex (Plex:setProgress),
read back from the track listened to last (Plex:audiobookPosition).

Storage: <GZreader folder>/.audiobooks/<book id>/ with the audio file(s) and
audiobook.json (Grimmory's info: duration, chapters, tracks). Hidden: a long
book is thousands of 15-second chunk files, which file lists, folder covers
and file search would otherwise walk through. The visible
<GZreader folder>/Audiobooks folder holds a small stand-in book file per
audiobook, shown as a tile and in Recent (gzreader_abfolder.lua).

Grimmory progress for audiobooks (PUT /api/v1/app/books/{id}/progress):
  fileProgress = { bookFileId, positionData = "<ms>", positionHref = "<track>",
                   progressPercent }
  positionData is the position inside the current track for folder-based
  books (one file per track), else inside the single file; positionHref is
  the track index (folder-based books only). The same as Grimmory's web player.

Keys on the player screen (Kindle Keyboard):
  5-way press or Space   play / pause
  Left / Right           back / forward 30 seconds
  Up / Down              previous / next chapter
  Menu                   the quick panel (touch: pull down from the top edge; ✕ in the corner closes)
  Back                   Listening again, then close the screen (playback continues)
(the whole list is over Screen, below)
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local JSON = require("gzreader_json")
local NetworkMgr = require("ui/network/manager")
local Awake = require("gzreader_awake")
local ProgressbarDialog = require("gzreader_progress")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local Engine = require("gzreader_audioengine")
local Log = require("gzreader_log")
local Touch = require("gzreader_touch")
local _ = require("gettext")
local T = ffiutil.template

local Audiobook = {
    SAVE_EVERY = 60,       -- seconds between saving the position on the Kindle while playing
    PUSH_EVERY = 300,      -- …and sending it to Grimmory (each send is an HTTPS request in
                           -- a helper process: seconds of a Kindle 3's CPU; pause, stop and
                           -- closing the player send it too)
    SKIP_MS = 30000,
    TICK_SECONDS = 2,      -- player housekeeping (track end, sleep timer); each wake-up costs battery
    current = nil,         -- the Player that is playing or paused
}

---------------------------------------------------------------- helpers

--- "10 h 28 min" (a running time)
function Audiobook.runtime(ms)
    local mins = math.floor((ms or 0) / 60000 + 0.5)
    local h, m = math.floor(mins / 60), mins % 60
    if h > 0 then return T(_("%1 h %2 min"), h, m) end
    return T(_("%1 min"), m)
end

--- A time typed in: "1:23:45", "23:45", "90" (minutes) or "50%" (of `total`).
--- Milliseconds, or nil (pure: run_tests.lua).
function Audiobook.parseTime(text, total)
    text = tostring(text or ""):gsub("%s", "")
    local pct = text:match("^(%d+%.?%d*)%%$")
    if pct then
        return total and total > 0 and math.floor(math.min(100, tonumber(pct)) * total / 100) or nil
    end
    local a, b, c = text:match("^(%d+):(%d%d?):(%d%d?)$")
    if a then return ((tonumber(a) * 60 + tonumber(b)) * 60 + tonumber(c)) * 1000 end
    a, b = text:match("^(%d+):(%d%d?)$")
    if a then return (tonumber(a) * 60 + tonumber(b)) * 1000 end
    -- digits alone, read like a clock from the right (no colons needed):
    -- 5000 is 50:00, 13000 1:30:00, 45 0:45. (Until 1.23.8 they were minutes.)
    local digits = text:match("^(%d+)$")
    if digits and #digits <= 7 then
        local secs = tonumber(digits:sub(-2))
        local mins = #digits > 2 and tonumber(digits:sub(-4, -3)) or 0
        local hours = #digits > 4 and tonumber(digits:sub(1, -5)) or 0
        return ((hours * 60 + mins) * 60 + secs) * 1000
    end
    return nil
end

function Audiobook.fmt(ms)
    local s = math.max(0, math.floor((ms or 0) / 1000))
    local h, m = math.floor(s / 3600), math.floor(s / 60) % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s % 60) end
    return string.format("%d:%02d", m, s % 60)
end

-- (a path from the folder KOReader runs in, "./cache/…", is made there: KOReader's own data
-- folder on a Kindle is ".", and made from "/" the narration's converted audio had nowhere to go)
local function mkdirp(path)
    local acc = path:sub(1, 1) == "/" and "" or nil
    for part in path:gmatch("[^/]+") do
        acc = acc and (acc .. "/" .. part) or part
        if lfs.attributes(acc, "mode") == nil then lfs.mkdir(acc) end
    end
end
Audiobook.mkdirp = mkdirp

local Folder = require("gzreader_abfolder")
Audiobook.STORE = Folder.STORE -- hidden; see the note at the top

function Audiobook.dir(plugin, book_id)
    -- (GZreader/audiobooks; before 1.35, the hidden .audiobooks in the GZreader folder: gzreader_places)
    return require("gzreader_places").audiobooks(plugin:libraryDir() .. "/" .. Audiobook.STORE) .. "/" .. tostring(book_id)
end

local function extOf(name, fallback)
    local e = type(name) == "string" and name:match("%.([%w]+)$")
    return (e and e:lower()) or fallback
end

--- The local layout: { info = Grimmory info, files = { path... }, starts = { ms... } }
function Audiobook.load(plugin, book_id)
    local dir = Audiobook.dir(plugin, book_id)
    local f = io.open(dir .. "/audiobook.json", "rb")
    if not f then return nil end
    local ok, data = pcall(JSON.decode, f:read("*a"))
    f:close()
    if not ok or type(data) ~= "table" or type(data.files) ~= "table" then return nil end
    for _i, p in ipairs(data.files) do
        -- (a track the narration converted for this Kindle is its chunks now, the file gone: it's
        -- there all the same. Taken as missing, a narrated book whose audio is beside it couldn't
        -- be listened to at all: its audio was looked for in the book again, where it no longer is)
        if lfs.attributes(dir .. "/" .. p, "mode") ~= "file"
            and lfs.attributes(dir .. "/" .. p .. ".chunks/index.json", "mode") ~= "file" then return nil end
    end
    data.dir = dir
    return data
end

--- Global position (ms from the start of the book) -> track index (1-based), ms in track.
function Audiobook.locate(book, global_ms)
    local tracks = book.tracks
    for i = #tracks, 1, -1 do
        if global_ms >= tracks[i].start then return i, global_ms - tracks[i].start end
    end
    return 1, global_ms
end

function Audiobook.total(book)
    local last = book.tracks[#book.tracks]
    return book.durationMs or (last and (last.start + (last.durationMs or 0))) or 0
end

function Audiobook.chapterAt(book, global_ms)
    local idx = 1
    for i, c in ipairs(book.chapters or {}) do
        if (c.startTimeMs or 0) <= global_ms then idx = i end
    end
    return idx, book.chapters and book.chapters[idx]
end

---------------------------------------------------------------- download

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", mdash = "\u{2014}",
    ndash = "\u{2013}", hellip = "\u{2026}", rsquo = "\u{2019}", lsquo = "\u{2018}", rdquo = "\u{201D}", ldquo = "\u{201C}" }

local function utf8char(n)
    n = tonumber(n)
    if not n or n < 32 or n > 0x10FFFF then return "" end
    if n < 0x80 then return string.char(n) end
    if n < 0x800 then return string.char(0xC0 + math.floor(n / 64), 0x80 + n % 64) end
    if n < 0x10000 then
        return string.char(0xE0 + math.floor(n / 4096), 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
    end
    return string.char(0xF0 + math.floor(n / 262144), 0x80 + math.floor(n / 4096) % 64, 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
end

--- Grimmory's description (HTML) as plain text, or nil when there is none.
function Audiobook.plainText(html)
    if type(html) ~= "string" or html:match("^%s*$") then return nil end
    local text = html:gsub("\r", "")
    if text:find("<%a") or text:find("</%a") then
        text = text:gsub("%s*\n%s*", " ")
            :gsub("<[Bb][Rr]%s*/?>", "\n")
            :gsub("</[Pp]>", "\n\n"):gsub("</[Dd][Ii][Vv]>", "\n")
            :gsub("<[Ll][Ii][^>]*>", "\n\u{2022} ")
            :gsub("<[^>]*>", "")
    end
    text = text:gsub("&#[xX](%x+);", function(h) return utf8char(tonumber(h, 16)) end)
        :gsub("&#(%d+);", utf8char)
        :gsub("&(%a+);", function(name) return ENTITIES[name] end)
    text = text:gsub("[ \t]+\n", "\n"):gsub("\n[ \t]+", "\n"):gsub("\n\n\n+", "\n\n"):gsub("^%s+", ""):gsub("%s+$", "")
    return text ~= "" and text or nil
end

--- Turn Grimmory's info into our local book description.
function Audiobook.describe(book_id, info, primary_name)
    local tracks, files = {}, {}
    if info.folderBased and type(info.tracks) == "table" and #info.tracks > 0 then
        for i, t in ipairs(info.tracks) do
            local name = string.format("track-%03d.%s", i, extOf(t.fileName, "mp3"))
            files[i] = name
            tracks[i] = { file = name, index = t.index or (i - 1), durationMs = tonumber(t.durationMs) or 0,
                start = tonumber(t.cumulativeStartMs) or 0, size = tonumber(t.fileSizeBytes), title = t.title,
                plex_key = t.plexKey and tostring(t.plexKey) or nil }
        end
    else
        local name = "audiobook." .. extOf(primary_name, (info.codec or ""):lower():find("mp3") and "mp3" or "m4b")
        files[1] = name
        tracks[1] = { file = name, index = nil, durationMs = tonumber(info.durationMs) or 0, start = 0,
            size = tonumber(info.totalSizeBytes) }
    end
    local chapters = {}
    for _i, c in ipairs(type(info.chapters) == "table" and info.chapters or {}) do
        chapters[#chapters + 1] = { title = c.title, startTimeMs = tonumber(c.startTimeMs) or 0, durationMs = tonumber(c.durationMs) }
    end
    if #chapters == 0 and #tracks > 1 then
        for i, t in ipairs(tracks) do chapters[i] = { title = t.title or T(_("Track %1"), i), startTimeMs = t.start } end
    end
    return { id = tostring(book_id), title = info.title, author = info.author, narrator = info.narrator,
        plex = info.plexKey and { key = tostring(info.plexKey), thumb = info.plexThumb } or nil,
        description = Audiobook.plainText(info.gz_description),
        file_id = tonumber(info.bookFileId), folder = info.folderBased == true, durationMs = tonumber(info.durationMs),
        tracks = tracks, chapters = chapters, files = files }
end

local function needsConversion(t) return Engine.format(t.file) == "m4a" end

--- M4B/M4A tracks are converted once into ADTS AAC chunks (the Kindle 3
--- can decode AAC but can't open MP4 files): <file>.chunks/c0.aac, c1.aac…
--- plus index.json with each chunk's start time.
---
--- The conversion runs as its own small LuaJIT process at the lowest
--- priority (gzreader_mp4.lua as a script), not in a fork of KOReader: a
--- fork's copy of KOReader's memory gets duplicated page by page as its
--- garbage collector runs, and on a Kindle 3 that ran out of memory and
--- restarted the Kindle's software (1.0.21).
local function readChunks(dir, t)
    local f = io.open(dir .. "/" .. t.file .. ".chunks/index.json", "rb")
    if not f then return nil end
    local ok, data = pcall(JSON.decode, f:read("*a"))
    f:close()
    if not (ok and type(data) == "table" and data.starts) then return nil end
    data.dir = data.dir or (t.file .. ".chunks")
    return data
end
Audiobook.readChunks = readChunks

Audiobook.START_SECONDS = 30 -- a conversion that has written nothing by then isn't running

local function shellQuote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

function Audiobook.luajit()
    if Audiobook.LUAJIT then return Audiobook.LUAJIT end
    return lfs.attributes("./luajit", "mode") == "file" and "./luajit" or "luajit"
end

local nice_prefix
local function nice()
    if nice_prefix == nil then
        nice_prefix = os.execute("nice -n 19 true >/dev/null 2>&1") == 0 and "nice -n 19 " or ""
    end
    return nice_prefix
end

--- Start converting one track in the background. Returns the progress file.
function Audiobook.startConversion(dir, t)
    local src = dir .. "/" .. t.file
    local cdir = src .. ".chunks"
    mkdirp(cdir)
    os.remove(cdir .. "/index.json")
    local prog = cdir .. "/progress"
    os.remove(prog)
    local root = Engine.root or "plugins/gzreader.koplugin"
    local script = root .. "/gzreader_mp4.lua"
    local cmd = string.format("%s%s %s %s %s %s", nice(), Audiobook.luajit(), shellQuote(script),
        shellQuote(src), shellQuote(cdir), shellQuote(prog))
    os.execute(string.format("(%s >/dev/null 2>&1; echo $? > %s) >/dev/null 2>&1 &", cmd, shellQuote(prog .. ".exit")))
    return prog
end

--- Convert the tracks that need it, one after another, with a progress bar.
--- on_done(true) or on_done(false, err).
function Audiobook.prepare(dir, tracks, title, on_done)
    local todo, total = {}, 0
    for _i, t in ipairs(tracks) do
        if needsConversion(t) and not readChunks(dir, t) and lfs.attributes(dir .. "/" .. t.file, "mode") == "file" then
            todo[#todo + 1] = t
            total = total + (lfs.attributes(dir .. "/" .. t.file, "size") or 0)
        end
    end
    if #todo == 0 then return on_done(true) end
    local awake_key = "audiobook-prepare-" .. dir
    local dialog
    local state = { kind = "prepare", title = title, total = total, done = 0 }
    Awake.hold(awake_key, { what = "audiobook preparing", still = function() return Audiobook.active_prepare == state end })
    state.open_dialog = function()
        if dialog then return end
        dialog = ProgressbarDialog:new{
            title = T(_("Preparing “%1” for the Kindle…"), title or ""),
            subtitle = _("Done once per audiobook. Press any key to hide; it carries on."),
            progress_max = total > 0 and total or nil, refresh_time_seconds = 2,
        }
        dialog.dismiss_callback = function() dialog = nil end
        dialog:show()
        dialog:reportProgress(state.done)
    end
    Audiobook.active_prepare = state
    pcall(function() require("gzreader_tasks").changed() end)
    -- (a touch screen: the bar across the top says how far it is, gzreader_downloadbanner.lua; the window is on the Downloads screen)
    if not select(2, pcall(function() return require("gzreader_downloadbanner").on() end)) then state.open_dialog() end
    Log.info("audiobook: preparing", #todo, "file(s) for the Kindle,", total, "bytes")
    -- (durations on a clock that only goes forward: a clock set by the first
    -- HTTPS answer, gzreader_clock.lua, made it "no progress for 5 minutes")
    local time = require("ui/time")
    local function secs() return time.to_s(time.now()) end
    local started = secs()
    local i, before, prog, last_change, last_text = 0, 0, nil, secs(), nil
    local function finish(ok, err)
        Awake.release(awake_key)
        Audiobook.active_prepare = nil
        pcall(function() require("gzreader_tasks").changed() end)
        if dialog then dialog.dismiss_callback = nil; UIManager:close(dialog); dialog = nil end
        if ok then Log.info("audiobook: prepared in", math.floor(secs() - started + 0.5) .. "s")
        else Log.warn("audiobook: preparing failed:", tostring(err)) end
        on_done(ok, err)
    end
    local poll
    local function nextTrack()
        i = i + 1
        local t = todo[i]
        if not t then return finish(true) end
        prog = Audiobook.startConversion(dir, t)
        last_change = secs()
        UIManager:scheduleIn(1, poll)
    end
    poll = function()
        local t = todo[i]
        local f = io.open(prog, "rb")
        local text = f and f:read("*l")
        if f then f:close() end
        if text and text ~= last_text then last_text, last_change = text, secs() end
        local d = text and tonumber(text:match("^(%d+) %d+$"))
        if d then state.done = math.min(total, before + d) end
        if d and dialog then dialog:reportProgress(state.done) end
        local err = text and text:match("^error (.*)$")
        if err then return finish(false, err) end
        if text and text:match("^done") then
            local c = readChunks(dir, t)
            if not c then return finish(false, "no index") end
            before = before + (t.size or lfs.attributes(dir .. "/" .. t.file, "size") or 0)
            os.remove(dir .. "/" .. t.file) -- the M4B itself isn't needed any more
            os.remove(prog); os.remove(prog .. ".exit")
            return nextTrack()
        end
        local ef = io.open(prog .. ".exit", "rb")
        if ef then
            local code = ef:read("*l"); ef:close()
            return finish(false, "the conversion stopped (exit " .. tostring(code) .. ")")
        end
        -- (nothing written at all: the conversion never started, or has nowhere to write)
        if not text and secs() - last_change > Audiobook.START_SECONDS then return finish(false, "the conversion didn't start") end
        if secs() - last_change > 300 then return finish(false, "no progress for 5 minutes") end
        UIManager:scheduleIn(1, poll)
    end
    nextTrack()
end

--- Download an audiobook (all tracks) in a background process, resuming
--- interrupted transfers, then prepare M4B audio for the Kindle.
--- on_done(book|nil, err).
function Audiobook.download(plugin, summary, on_done, attempt, info)
    attempt = attempt or 1
    local api = plugin.api
    local plex = type(summary.plex) == "table" and summary.plex.key and require("gzreader_music").plex(plugin) or nil
    if not info and plex then
        -- a Plex audiobook: its tracks and details from Plex, in the background
        return require("gzreader_async").run(nil, function() return plex:audiobookInfo(summary.plex.key) end, function(got, err)
            if not got then return on_done(nil, err) end
            Audiobook.download(plugin, summary, on_done, attempt, got)
        end, "plex audiobook")
    end
    if not info then
        -- the audiobook's details (and a fresh login) in the background
        return require("gzreader_async").call(api, "audiobookInfo", { summary.id }, function(got, err)
            if not got then return on_done(nil, err) end
            Audiobook.download(plugin, summary, on_done, attempt, got)
        end)
    end
    local book = Audiobook.describe(summary.id, info, summary.primaryFileName)
    book.title = book.title or summary.title
    local dir = Audiobook.dir(plugin, summary.id)
    mkdirp(dir)
    local total = 0
    for _i, t in ipairs(book.tracks) do total = total + (t.size or 0) end
    Log.info("audiobook download start", summary.id, #book.tracks, "files", total, "bytes", "attempt", attempt)
    pcall(require("gzreader_recovery").audioStarted, plugin, summary, "download") -- picked up after a restart
    local bitrate = plex and require("gzreader_plex").quality(plugin.store).bitrate
    local pid, fd = ffiutil.runInSubProcess(function(_p, wfd)
        require("gzreader_async").lowerPriority(require("gzreader_async").NICE) -- (page turns first, as for books)
        api.no_refresh = true
        for i, t in ipairs(book.tracks) do
            local final = dir .. "/" .. t.file
            if plex and lfs.attributes(final, "mode") ~= "file" and not readChunks(dir, t) then
                local err = Audiobook.fetchPlexTrack(plex, info.tracks[i].plexTrack, final, bitrate)
                if err then
                    ffiutil.writeToFD(wfd, "err " .. err, true)
                    return
                end
            elseif lfs.attributes(final, "mode") ~= "file" and not readChunks(dir, t) then
                local part = final .. ".part"
                local tries, last_size = 0, -1
                while true do
                    local dok, derr, retry = api:downloadAudio(summary.id, book.folder and t.index or nil, part)
                    if dok then break end
                    local size = lfs.attributes(part, "size") or 0
                    if size > last_size then tries = 0 else tries = tries + 1 end -- count only tries with no progress
                    last_size = size
                    if not retry or derr == "http_401" or tries >= 5 then
                        ffiutil.writeToFD(wfd, "err " .. tostring(derr) .. (retry and " (resumable)" or ""), true)
                        return
                    end
                    ffiutil.sleep(math.min(30, 3 * (tries + 1)))
                end
                os.rename(part, final)
            end
        end
        if plex and book.plex and book.plex.thumb and lfs.attributes(dir .. "/cover.jpg", "mode") ~= "file" then
            pcall(plex.downloadThumb, plex, book.plex.thumb, dir .. "/cover.jpg", 600)
        end
        ffiutil.writeToFD(wfd, "ok", true)
    end, true)
    if not pid then return on_done(nil, "could not start the download") end
    local awake_key = "audiobook-download-" .. tostring(summary.id)
    local dialog
    local state = { kind = "audiobook", title = book.title or summary.title, total = total, done = 0 }
    Awake.hold(awake_key, { what = "audiobook download", still = function() return Audiobook.active_download == state end })
    require("gzreader_net").hold(awake_key)
    state.open_dialog = function()
        if dialog then return end
        dialog = ProgressbarDialog:new{
            title = T(_("Downloading “%1”…"), book.title or ""),
            subtitle = _("Press any key to hide; the download continues and the Kindle stays awake."),
            progress_max = total > 0 and total or nil, refresh_time_seconds = 2,
        }
        dialog.dismiss_callback = function() dialog = nil end
        dialog:show()
        dialog:reportProgress(state.done)
    end
    Audiobook.active_download = state
    pcall(function() require("gzreader_tasks").changed() end)
    -- (a touch screen: the bar across the top says how far it is, gzreader_downloadbanner.lua; the window is on the Downloads screen)
    if not select(2, pcall(function() return require("gzreader_downloadbanner").on() end)) then state.open_dialog() end
    local function poll()
        local have = 0
        for _i, t in ipairs(book.tracks) do
            local p = dir .. "/" .. t.file
            have = have + (lfs.attributes(p, "size") or lfs.attributes(p .. ".part", "size")
                or (readChunks(dir, t) and (t.size or 0)) or 0)
        end
        state.done = total > 0 and math.min(have, total) or have
        if dialog then dialog:reportProgress(state.done) end
        if not ffiutil.isSubProcessDone(pid) then return UIManager:scheduleIn(1, poll) end
        Awake.release(awake_key)
        require("gzreader_net").release(awake_key)
        Audiobook.active_download = nil
        pcall(function() require("gzreader_tasks").changed() end)
        if dialog then dialog.dismiss_callback = nil; UIManager:close(dialog); dialog = nil end
        local res = ffiutil.readAllFromFD(fd)
        if res ~= "ok" then
            Log.warn("audiobook download failed", summary.id, res)
            if res:find("(resumable)", 1, true) and attempt < 4 then
                -- e.g. the login expired during a long download: refresh it and carry on
                return UIManager:scheduleIn(2, function() Audiobook.download(plugin, summary, on_done, attempt + 1) end) -- info again: refreshes the login
            end
            return on_done(nil, (res:match("^err (.*)$") or res):gsub(" %(resumable%)", ""))
        end
        Log.info("audiobook downloaded", summary.id)
        if plex then Audiobook.plexFiles(dir, book) end
        pcall(require("gzreader_recovery").audioStarted, plugin, summary, "prepare")
        Audiobook.prepare(dir, book.tracks, book.title, function(pok, perr)
            if not pok then return on_done(nil, T(_("Couldn't prepare the audio for the Kindle: %1"), tostring(perr))) end
            Audiobook.finishLayout(dir, book)
            local f = io.open(dir .. "/audiobook.json", "wb")
            if f then f:write(JSON.encode(book)); f:close() end
            plugin.store.audiobooks = plugin.store.audiobooks or {}
            plugin.store.audiobooks[book.id] = { title = book.title, author = book.author, plex_thumb = book.plex and book.plex.thumb or nil }
            plugin:save()
            -- its tile in Downloads → Audiobooks, then Grimmory's cover for it
            pcall(Folder.writeStub, plugin, book.id)
            pcall(Folder.fetchCover, plugin, book.id)
            pcall(require("gzreader_recovery").audioDone, plugin, summary.id)
            on_done(Audiobook.load(plugin, summary.id))
        end)
    end
    UIManager:scheduleIn(1, poll)
end

--- A Plex track into `final` (its name says the format Plex.how chose):
--- nil when it's there, or the error (" (resumable)" when trying again
--- later can help). Runs in the download's process.
function Audiobook.fetchPlexTrack(plex, track, final, bitrate)
    if type(track) ~= "table" then return "no track" end
    local base = final:gsub("%.[^./]*$", "")
    local tries, err = 0, nil
    while tries < 3 do
        local got, e = plex:downloadTrack(track, base, bitrate)
        if got then return nil end
        err = tostring(e)
        if err == "unauthorized" or err:find("transcode", 1, true) then return err end
        tries = tries + 1
        ffiutil.sleep(3 * tries)
    end
    return err .. " (resumable)"
end

--- After a Plex download: a track Plex's transcoder sent as AAC (its own
--- profile) has a .aac name instead of the .mp3 asked for.
function Audiobook.plexFiles(dir, book)
    for i, t in ipairs(book.tracks) do
        if lfs.attributes(dir .. "/" .. t.file, "mode") ~= "file" and not readChunks(dir, t) then
            local base = t.file:gsub("%.[^./]*$", "")
            for _j, ext in ipairs({ "aac", "mp3", "m4a" }) do
                if lfs.attributes(dir .. "/" .. base .. "." .. ext, "mode") == "file" then
                    t.file = base .. "." .. ext
                    book.files[i] = t.file
                    break
                end
            end
        end
    end
end

--- Record converted tracks in the book description (files list -> chunk files).
function Audiobook.finishLayout(dir, book)
    for i, t in ipairs(book.tracks) do
        local c = readChunks(dir, t)
        if c then
            t.chunks = { dir = c.dir, starts = c.starts }
            if (t.durationMs or 0) == 0 then t.durationMs = c.durationMs end
            book.files[i] = c.dir .. "/c0.aac"
        end
    end
end

---------------------------------------------------------------- player

local Player = {}
Player.__index = Player
Audiobook.Player = Player

function Player:new(plugin, book)
    plugin.store.audiobooks = plugin.store.audiobooks or {}
    local saved = plugin.store.audiobooks[book.id] or {}
    return setmetatable({ plugin = plugin, book = book, pos = tonumber(saved.pos_ms) or 0,
        playing = false, last_push = 0 }, self)
end

function Player:globalPos()
    if self.playing then
        local t = self.book.tracks[self.track or 1]
        return (t and t.start or 0) + Engine.position()
    end
    return self.pos
end

function Player:save()
    local entry = self.plugin.store.audiobooks[self.book.id] or {}
    entry.pos_ms = math.floor(self:globalPos())
    entry.updated = os.time()
    self.plugin.store.audiobooks[self.book.id] = entry
    self.plugin:save()
    pcall(Folder.saveProgress, self.plugin, self.book.id, entry.pos_ms, Audiobook.total(self.book))
end

--- Grimmory progress body (same fields as Grimmory's web player).
function Player:progressBody()
    local g = self:globalPos()
    local track, in_track = Audiobook.locate(self.book, g)
    local total = Audiobook.total(self.book)
    local fp = {
        bookFileId = self.book.file_id,
        positionData = tostring(math.floor(self.book.folder and in_track or g)),
        progressPercent = total > 0 and math.floor(g / total * 1000 + 0.5) / 10 or 0,
    }
    if self.book.folder then fp.positionHref = tostring(self.book.tracks[track].index or (track - 1)) end
    return { fileProgress = fp }
end

function Player:push()
    if self.book.plex then return self:pushPlex() end
    if not self.book.file_id or self.plugin.store.sync_disabled or not self.plugin.api:isPaired() then return end
    local body = self:progressBody()
    self.last_push = os.time()
    -- sent in the background (never on the screen's thread)
    self.plugin:queue("progress", self.book.id, body)
    -- (GZreader closing: sent at the next start)
    if NetworkMgr:isConnected() and not Audiobook.quitting then self.plugin:flushPending() end
end

--- A Plex audiobook: where it is goes to the track's place in Plex (in the
--- background; without Wi-Fi, the next push sends it).
function Player:pushPlex()
    if not NetworkMgr:isConnected() or Audiobook.quitting then return end
    local plex = require("gzreader_music").plex(self.plugin)
    if not plex:isConnected() then return end
    local track, in_track = Audiobook.locate(self.book, self:globalPos())
    local t = self.book.tracks[track]
    if not (t and t.plex_key) then return end
    self.last_push = os.time()
    require("gzreader_async").run(nil, function() return plex:setProgress(t.plex_key, in_track) end, function(ok, err)
        if not ok then Log.warn("audiobook: Plex position not sent:", tostring(err)) end
    end, "plex audiobook position")
end

--- Plex's place for book (Plex:audiobookPosition's answer) as ms from the
--- book's start, or nil. Pure.
function Audiobook.plexMs(book, pos)
    if type(pos) ~= "table" or not pos.track then return nil end
    for _i, t in ipairs(book.tracks or {}) do
        if t.plex_key == tostring(pos.track) then
            if pos.finished then return t.start + (t.durationMs or 0) end
            return t.start + (tonumber(pos.offset) or 0)
        end
    end
    return nil
end

--- A Plex audiobook: offer Plex's place (any Plex player's).
function Player:pullPlex(on_done)
    local plex = require("gzreader_music").plex(self.plugin)
    if not (NetworkMgr:isConnected() and plex:isConnected()) then return on_done() end
    require("gzreader_async").run(nil, function() return plex:audiobookPosition(self.book.plex.key) end, function(pos)
        local ms = Audiobook.plexMs(self.book, pos)
        if not ms then return on_done() end
        self:offerRemote(math.min(ms, math.max(0, Audiobook.total(self.book) - 1000)), true, on_done)
    end, "plex audiobook position")
end

--- Offer Grimmory's position when it differs from ours by more than a minute.
function Player:pull(on_done)
    if self.book.plex then return self:pullPlex(on_done) end
    -- (an audiobook made from a narrated book on the Kindle: no server has it)
    if tostring(self.book.id):match("^narr%-") then return on_done() end
    -- Grimmory's progress kept when it was downloaded (syncing through a
    -- computer, no Wi-Fi now): the first opening only
    local kept = self.plugin.store.audiobooks and self.plugin.store.audiobooks[self.book.id]
    if self._pulled == nil and type(kept) == "table" and kept.grimmory_progress then
        local saved = kept.grimmory_progress
        kept.grimmory_progress = nil
        self.plugin:save()
        if not (self.plugin.api:isPaired() and NetworkMgr:isConnected()) then self._pulled = saved end
    end
    -- (asked once: 1.21.0 and older asked again and again when Grimmory
    -- didn't have the book any more, about once a second)
    if self._pulled == nil and not (self.plugin.api:isPaired() and NetworkMgr:isConnected()) then return on_done() end
    if self._pulled == nil then
        return require("gzreader_async").call(self.plugin.api, "getBook", { self.book.id }, function(remote)
            self._pulled = remote or false
            self:pull(on_done)
        end)
    end
    local remote = self._pulled or nil
    self._pulled = nil
    if remote then self:noteDetails(remote) end
    local ap = remote and remote.audiobookProgress
    local ms = ap and tonumber(ap.positionMs)
    if not ms then return on_done() end
    if self.book.folder then
        local ti = tonumber(ap.trackIndex) or 0
        for _i, t in ipairs(self.book.tracks) do
            if (t.index or 0) == ti then ms = t.start + ms; break end
        end
    end
    self:offerRemote(ms, false, on_done)
end

--- The place Grimmory (or Plex) has, ms: taken when nothing was listened to
--- here yet, offered when it's more than a minute away from ours.
function Player:offerRemote(ms, plex, on_done)
    if math.abs(ms - self.pos) < 60000 then return on_done() end
    if self.pos < 1000 then
        -- nothing listened to here yet (just downloaded): Grimmory's place, no question
        Log.info("audiobook", self.book.id, plex and "starts at Plex's place" or "starts at Grimmory's place", ms)
        self.pos = ms
        UIManager:show(require("gzreader_noticebar").message(InfoMessage, { text = plex and T(_("Continuing from %1 (Plex)."), Audiobook.fmt(ms))
            or T(_("Continuing from %1 (Grimmory)."), Audiobook.fmt(ms)), timeout = 2 }))
        return on_done()
    end
    UIManager:show(ConfirmBox:new{
        text = plex and T(_("Plex has this audiobook at %1 (here: %2). Continue from there?"), Audiobook.fmt(ms), Audiobook.fmt(self.pos))
            or T(_("Grimmory has this audiobook at %1 (here: %2). Continue from there?"), Audiobook.fmt(ms), Audiobook.fmt(self.pos)),
        ok_text = plex and _("Use Plex's") or _("Use Grimmory's"), cancel_text = _("Keep this"),
        ok_callback = function() self.pos = ms; on_done() end,
        cancel_callback = function() on_done() end,
    })
end

--- Keep Grimmory's description of the book (audiobooks downloaded before
--- GZreader 1.6.2 don't have it; it can also change on the server).
function Player:noteDetails(remote)
    local m = type(remote) == "table" and remote.metadata
    local desc = type(m) == "table" and Audiobook.plainText(m.description)
    if not desc or desc == self.book.description then return end
    self.book.description = desc
    pcall(self.saveLayout, self)
    pcall(Folder.writeStub, self.plugin, self.book.id) -- Home shows it
    if self.screen then self.screen:refresh() end
end

--- Record converted tracks in audiobook.json.
function Player:saveLayout()
    local dir = self.book.dir
    Audiobook.finishLayout(dir, self.book)
    local f = io.open(dir .. "/audiobook.json", "wb")
    if f then
        local copy = {}
        for k, v in pairs(self.book) do if k ~= "dir" then copy[k] = v end end
        f:write(JSON.encode(copy)); f:close()
    end
end

--- What the engine plays for track `t`, and its format family (nil while
--- the track is still being prepared).
function Player:source(t, in_track)
    local dir = self.book.dir
    if not t.chunks and needsConversion(t) then
        -- downloaded before GZreader 1.0.13 (or preparing was interrupted)
        if not readChunks(dir, t) then
            if self.preparing then return nil end
            self.preparing = true
            Audiobook.prepare(dir, self.book.tracks, self.book.title, function(ok, err)
                self.preparing = nil
                if not ok then
                    UIManager:show(InfoMessage:new{ text = T(_("Couldn't prepare the audio for the Kindle: %1"), tostring(err)) })
                    return
                end
                self:saveLayout()
                self:play()
                if self.screen then self.screen:refresh() end
            end)
            return nil
        end
        self:saveLayout()
    end
    if t.chunks then
        return { kind = "chunks", dir = dir .. "/" .. t.chunks.dir, starts = t.chunks.starts, offset_ms = in_track }, "aac"
    end
    local path = dir .. "/" .. t.file
    return { kind = "file", path = path, offset_ms = in_track, size = t.size or lfs.attributes(path, "size"),
        duration_ms = t.durationMs }, Engine.format(path)
end

function Player:play()
    local g = self.pos
    local track, in_track = Audiobook.locate(self.book, g)
    local t = self.book.tracks[track]
    local src, fmt = self:source(t, in_track)
    if not src then return false end
    local p = Engine.chosen(fmt)
    if not p then
        UIManager:show(ConfirmBox:new{
            text = T(_("No player has been found yet for %1 audio on this Kindle. Run the audio test now?"), (fmt or "?"):upper()),
            ok_text = _("Test audio"),
            ok_callback = function() Engine.test(function() if Engine.chosen(fmt) then self:play() end end) end,
        })
        return false
    end
    -- (one thing at a time: music pauses)
    local Music = package.loaded["gzreader_music"]
    if Music then pcall(Music.pauseAll) end
    local started = select(2, Engine.play(p, src, "audiobook"))
    self.pos = t.start + (started or 0)
    self.track = track
    self.playing = true
    self.paused = nil
    Audiobook.current = self
    -- headphones unplugged: pause rather than play out loud
    pcall(function() require("gzreader_jack").watch("audiobook", function()
        self:pause()
        UIManager:show(require("gzreader_noticebar").message(InfoMessage, { text = _("Headphones unplugged: audiobook paused."), timeout = 3 }))
        if self.screen then self.screen:refresh() end
    end) end)
    self:keepAwake(true)
    self:schedule()
    return true
end

--- Pause: the player is stopped (its place kept) rather than suspended. The
--- Kindle 3's sound pipeline doesn't come back from a suspended player, and a
--- stopped one frees the sound device (read aloud can speak).
function Player:pause()
    self.pull_gen = (self.pull_gen or 0) + 1 -- (a start still on its way: not any more)
    if not self.playing then return end
    pcall(function() require("gzreader_jack").unwatch("audiobook") end)
    self.pos = self:globalPos()
    Engine.stop()
    self.playing = false
    self.paused = true
    if self.ticker then UIManager:unschedule(self.ticker); self.ticker = nil end
    self:keepAwake(false)
    Log.info("audiobook: paused at", Audiobook.fmt(self.pos))
    self:save()
    self:push()
end

--- Play again from where it was paused.
function Player:resume()
    if self.playing then return end
    self:play()
end

function Player:toggle()
    if self.playing then self:pause() else self:resume() end
end

function Player:stop()
    pcall(function() require("gzreader_jack").unwatch("audiobook") end)
    -- (only its own player: a paused audiobook mustn't stop music playing)
    if self.playing then
        self.pos = self:globalPos()
        Engine.stop()
    end
    self.playing = false
    self.paused = nil
    self:keepAwake(false)
    self:cancelSleep()
    if self.ticker then UIManager:unschedule(self.ticker); self.ticker = nil end
    self:save()
    self:push()
    if Audiobook.current == self then Audiobook.current = nil end
end

function Player:seekTo(g)
    local total = Audiobook.total(self.book)
    g = math.max(0, math.min(total > 0 and total - 1000 or g, g))
    local was_playing = self.playing
    Engine.stop()
    self.playing = false
    self.pos = g
    -- Sleep at the end of the chapter: the chapter you moved to (a chapter
    -- skipped to, or 30 s back over a chapter's start, paused at once before)
    if self.sleep_end_of_chapter then self.sleep_end_of_chapter = Audiobook.chapterAt(self.book, g) end
    if was_playing and not self:play() then self:keepAwake(false) end
    self:save()
end

function Player:skip(delta_ms) self:seekTo(self:globalPos() + delta_ms) end

function Player:chapterStep(dir)
    local chapters = self.book.chapters or {}
    if #chapters == 0 then return self:skip(dir * 5 * 60000) end
    local g = self:globalPos()
    local idx = Audiobook.chapterAt(self.book, g)
    if dir < 0 and g - (chapters[idx].startTimeMs or 0) > 3000 then
        return self:seekTo(chapters[idx].startTimeMs or 0) -- restart this chapter
    end
    local target = chapters[math.max(1, math.min(#chapters, idx + dir))]
    self:seekTo(target.startTimeMs or 0)
end

--- Stop the Kindle from sleeping while audio plays (KOReader's autosuspend
--- and the Kindle's own screensaver).
function Player:keepAwake(on)
    -- (still: playing. Until 1.23.8 a skip whose playing didn't start again
    -- kept the Kindle awake for good)
    if on then Awake.hold(self, { what = "audiobook", still = function() return self.playing == true end })
    else Awake.release(self) end
end

function Player:schedule()
    if self.ticker then return end
    self.ticker = function()
        self.ticker = nil
        self:tick()
    end
    UIManager:scheduleIn(Audiobook.TICK_SECONDS, self.ticker)
end

function Player:tick()
    if not self.playing then return end
    local t = self.book.tracks[self.track]
    local in_track = Engine.position()
    local stopped = not Engine.running()
    local ended = stopped
        or (t.durationMs and t.durationMs > 0 and in_track >= t.durationMs + 5000)
    -- The player quit on its own: straight away (it couldn't play), or well
    -- before the end of the track. Not the end of the book: keep the position.
    local played = Engine.played()
    local early = stopped and (played < 4000
        or (t.durationMs and t.durationMs > 0 and in_track < t.durationMs - 30000))
    if early then
        local out = Engine.log()
        Log.warn("audiobook: the player stopped after", math.floor(played), "ms at", math.floor(in_track),
            "of", tostring(t.durationMs), "ms:", out:sub(1, 400):gsub("\n", " / "))
        self.pos = t.start + in_track
        Engine.stop()
        self.playing = false
        self:keepAwake(false)
        if self.ticker then UIManager:unschedule(self.ticker); self.ticker = nil end
        self:save()
        UIManager:show(InfoMessage:new{ text = played < 4000
            and _("The audio didn't play. Run Test audiobook playback (Settings → Audio), then send the log (Menu → Diagnostics) if it still fails.")
            or _("The audio stopped unexpectedly. Your place is kept. If it keeps happening, send the log (Menu → Diagnostics).") })
        if self.screen then self.screen:refresh() end
        return
    end
    if ended then
        if self.track < #self.book.tracks then
            self.pos = self.book.tracks[self.track + 1].start
            Engine.stop()
            self.playing = false
            self:play()
        else
            self.pos = 0
            self:stop()
            Log.info("audiobook finished", self.book.id)
            UIManager:show(require("gzreader_noticebar").message(InfoMessage, { text = _("The end of the audiobook."), timeout = 4 }))
            if self.screen then self.screen:refresh() end
            return
        end
    end
    if self.sleep_at and os.time() >= self.sleep_at then
        self.sleep_at = nil
        self:pause()
        UIManager:show(require("gzreader_noticebar").message(InfoMessage, { text = _("Sleep timer: paused."), timeout = 4 }))
    elseif self.sleep_end_of_chapter then
        -- (past it: an MP3 started at a chapter can begin a 4 KB block before it)
        local idx = Audiobook.chapterAt(self.book, self:globalPos())
        if idx > self.sleep_end_of_chapter then
            self.sleep_end_of_chapter = nil
            self:pause()
            UIManager:show(require("gzreader_noticebar").message(InfoMessage, { text = _("Sleep timer: paused at the end of the chapter."), timeout = 4 }))
        end
    end
    if os.time() - (self.last_save or 0) >= Audiobook.SAVE_EVERY then
        self.last_save = os.time()
        self:save()
    end
    if os.time() - self.last_push >= Audiobook.PUSH_EVERY then self:push() end
    -- KOReader's autosuspend counts input; playing audio counts as activity
    if os.time() - (self.last_activity or 0) >= 50 then
        self.last_activity = os.time()
        UIManager:broadcastEvent(Event:new("InputEvent"))
    end
    if self.screen then self.screen:refreshTime() end
    if self.playing then self:schedule() end
end

function Player:setSleep(minutes)
    self.sleep_at, self.sleep_end_of_chapter = nil, nil
    if minutes == "chapter" then
        self.sleep_end_of_chapter = Audiobook.chapterAt(self.book, self:globalPos())
    elseif minutes and minutes > 0 then
        self.sleep_at = os.time() + minutes * 60
    end
end

function Player:cancelSleep() self.sleep_at, self.sleep_end_of_chapter = nil, nil end

---------------------------------------------------------------- screen

-- widgets only the screen needs: loaded when it is drawn
local HorizontalGroup, HorizontalSpan, TextWidget, LeftContainer, CD
local function screenWidgets()
    HorizontalGroup = HorizontalGroup or require("ui/widget/horizontalgroup")
    HorizontalSpan = HorizontalSpan or require("ui/widget/horizontalspan")
    TextWidget = TextWidget or require("ui/widget/textwidget")
    LeftContainer = LeftContainer or require("ui/widget/container/leftcontainer")
    -- (the music player's pieces: something tapped, something drawn by hand, the strip to seek on)
    CD = CD or require("gzreader_cdscreen")
end

local Screen = InputContainer:extend{ player = nil, covers_fullscreen = true,
    gz_player = true } -- (no flashes inside it on a Kindle 3, gzreader_eink)
Audiobook.Screen = Screen

--[[ The player, in the music player's look (gzreader_cdscreen.lua): flat
keys in a black line, serif names, four pages named along the foot.

- Listening: the book's cover on a cassette running off the screen's edge
  (a tap: play / pause; its reels show how far through the book you are),
  the book, who wrote and reads it and the chapter in big letters, how much
  is left; a wheel at the left edge (its top half 30 s back, its bottom
  half 30 s on); Chapters · Sleep · Go to · Stop; the chapter's strip (tap
  it to jump) over a thin one for the whole book; quieter · previous
  chapter · play / pause · next chapter · louder.
- Chapters: the list, the one playing black, the ones heard grey; a tap
  plays from there.
- Timer: the sleep timer on a dial, off to 60 minutes; End of this chapter;
  Turn it off.
- Shelf: the audiobooks on this Kindle as a stack of covers, how far
  through the front one you are; ‹ › through them, Resume, the order, and
  Browse (the Catalog's Audiobooks page).

Keys (Kindles with a keyboard), each on its button: Z C B previous chapter,
play / pause, next chapter; X V 30 s back / on; A S quieter / louder; Q
Chapters, W Timer, F Shelf, G Listening; R go to, E stop, D about this
book. On Listening the 5-way goes from key to key and Press uses it (Kindle
2, 3, 4, DX); on the other pages ▲ ▼ ◀ ▶ choose and Press plays or sets (Timer: ◀ ▶ minutes,
▲ ▼ the end of this chapter; Shelf: ◀ ▶ books, ▲ the order, ▼ Browse).
Back: Listening again, then close (it keeps playing).
]]

--- The 5-way moves between the keys (Kindle 2, 3, 4, DX: no touch screen).
local function fiveWay() return Device:hasDPad() and not Device:isTouchDevice() end
Screen.ROWS = { 5, 4 }   -- quieter · previous · play / pause · next · louder; chapters / sleep / go to / stop

--- The pages: what each shows, its key, its name.
Screen.TABS = {
    { mode = "shelf", key = "F", label = _("Shelf") },
    { mode = "chapters", key = "Q", label = _("Chapters") },
    { mode = "timer", key = "W", label = _("Timer") },
    { mode = "now", key = "G", label = _("Listening") },
}
Screen.TIMER_MAX = 60
Screen.TIMER_STEP = 5

--- The focus after an arrow (pure: run_tests.lua): rows of different
--- lengths keep it where it was across the screen.
function Screen.move(focus, dir, rows)
    rows = rows or Screen.ROWS
    local r, c = focus[1], focus[2]
    if dir == "Left" then c = math.max(1, c - 1)
    elseif dir == "Right" then c = math.min(rows[r], c + 1)
    elseif dir == "Up" or dir == "Down" then
        local nr = math.max(1, math.min(#rows, r + (dir == "Up" and -1 or 1)))
        if nr ~= r then
            c = math.min(rows[nr], math.floor((c - 0.5) * rows[nr] / rows[r]) + 1)
            r = nr
        end
    end
    return { r, c }
end

--- The sleep timer after a step of `d` minutes from `cur` minutes left (pure): on the dial's marks
--- (every 5), between off (0) and an hour.
function Screen.timerNext(cur, d)
    cur = math.max(0, tonumber(cur) or 0)
    local step = Screen.TIMER_STEP
    local on_mark = d > 0 and math.floor(cur / step) * step or math.ceil(cur / step) * step
    return math.max(0, math.min(Screen.TIMER_MAX, on_mark + d))
end

--- What's on the shelf (pure): how many books, how many started and not finished, the hours still to
--- hear. `list`: { { total, pos } }.
function Screen.shelfCounts(list)
    local started, left = 0, 0
    for _i, e in ipairs(list or {}) do
        local total, pos = tonumber(e.total) or 0, tonumber(e.pos) or 0
        if pos > 0 and pos < total - 60000 then started = started + 1 end
        left = left + math.max(0, total - pos)
    end
    return { books = #(list or {}), started = started, hours = math.floor(left / 3600000 + 0.5) }
end

function Screen:init()
    screenWidgets()
    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.mode = self.mode or "now"
    self.covers = {}
    self.key_events = {
        Toggle = { { " " } },
        FocusMove = { { { "Left", "Right", "Up", "Down" } } },
        FocusPress = { { "Press" } },
        Chapters = { { "Q" } },
        Sleep = { { "W" } },
        TabShelf = { { "F" } },
        TabNow = { { "G" } },
        PrevChapterKey = { { "Z" } },
        Back30Key = { { "X" } },
        ToggleKey = { { "C" } },
        Fwd30Key = { { "V" } },
        NextChapterKey = { { "B" } },
        GoTo = { { "R" } },
        StopClose = { { "E" } },
        VolDown = { { "A" } },
        VolUp = { { "S" } },
        Panel = { { "Menu" } },
        Home = { { "Home" } },
        Description = { { "D" } },
        Close = { { Device.input and Device.input.group and Device.input.group.Back or "Back" } },
    }
    -- (Kindles with a 5-way and no touch screen: on Listening it goes from key to key, play / pause to start)
    if fiveWay() then self.focus = self.focus or { 1, 3 } end
    -- (touch: a pull down from the top edge is the quick panel, as on the music player)
    self.ges_events = CD.cornerGestures(self)
    self.player.screen = self
    -- its cover: fetched when it isn't here yet (with Wi-Fi up), then drawn
    local book = self.player.book
    if book.dir and lfs.attributes(book.dir .. "/cover.jpg", "mode") ~= "file" then
        pcall(Folder.fetchCover, self.player.plugin, book.id, function()
            if self.player.screen == self then self:freeCovers(); self:refresh() end
        end)
    end
    self:build()
end

--- A cover filling `w` x `h` (cut to fit, kept while the player is open; nil when the book has none).
function Screen:coverAt(dir, w, h)
    if not dir or dir == "" then return nil end
    local key = dir .. "|" .. w .. "x" .. h
    local got = self.covers[key]
    if got ~= nil then return got or nil end
    local out = false
    local path = dir .. "/cover.jpg"
    if lfs.attributes(path, "mode") == "file" then
        local RenderImage = require("ui/renderimage")
        local ok, bb = pcall(RenderImage.renderImageFile, RenderImage, path, false)
        if ok and bb then
            local scale = math.max(w / bb:getWidth(), h / bb:getHeight())
            local ok2, scaled = pcall(RenderImage.scaleBlitBuffer, RenderImage, bb, math.max(w, math.floor(bb:getWidth() * scale + 0.5)),
                math.max(h, math.floor(bb:getHeight() * scale + 0.5)), true)
            if ok2 and scaled then
                out = { bb = scaled, x = math.floor((scaled:getWidth() - w) / 2), y = math.floor((scaled:getHeight() - h) / 2) }
            end
        end
    end
    self.covers[key] = out
    return out or nil
end

function Screen:freeCovers()
    for _k, c in pairs(self.covers or {}) do if c and c.bb and c.bb.free then c.bb:free() end end
    self.covers = {}
end

local function face(size, bold) return Font:getFace(bold and "smalltfont" or "cfont", size) end
local function other(file, size, bold)
    local ok, f = pcall(Font.getFace, Font, file, size)
    if ok and f then return f end
    return face(size, bold)
end
local function serif(size) return other("NotoSerif-Regular.ttf", size) end
local function mono(size) return other("droid/DroidSansMono.ttf", size) end
local function S(px) return Device.screen:scaleBySize(px) end
local BLACK, WHITE, GREY = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_DARK_GRAY
Screen.SIZE = { tabs = 56, key = 56, transport = 64, row = 56, mini = 60, seek = 48, margin = 24 }

local function text(str, size, bold, max_width, color, f)
    return TextWidget:new{ text = str, face = f or face(size, bold), bold = bold, max_width = max_width, fgcolor = color }
end

--- Text drawn at x, y: its width and height.
local function draw(bb, str, f, x, y, max_width, color, bold)
    local t = TextWidget:new{ text = str, face = f, bold = bold, max_width = max_width, fgcolor = color }
    local s = t:getSize()
    t:paintTo(bb, x, y)
    t:free()
    return s.w, s.h
end

--- What it holds, and where it was last drawn (its dimen): the times are
--- drawn again there alone as the book plays.
local Spot = WidgetContainer:extend{}
Screen.Spot = Spot
function Spot:getSize() return self[1]:getSize() end
function Spot:paintTo(bb, x, y)
    local s = self[1]:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    self[1]:paintTo(bb, x, y)
end

--- What the screen shows that moves as the book plays: the two times and
--- where the strips are; `key` is the rest that moves with it (the page,
--- the chapter, the sleep timer's minutes, play / pause, the cassette's
--- reels), for which the whole screen is drawn again.
function Screen:liveView()
    local p, book = self.player, self.player.book
    local sw = self.dimen.w
    local inner = sw - 2 * S(Screen.SIZE.margin)
    local g = self.skip_target or p:globalPos()   -- (skips still being gathered: where they'll land)
    local total = Audiobook.total(book)
    local ch_idx, ch = Audiobook.chapterAt(book, g)
    local chapters = book.chapters or {}
    local ch_start = ch and (ch.startTimeMs or 0) or 0
    local nxt = chapters[ch_idx + 1]
    local ch_end = nxt and nxt.startTimeMs or total
    local ch_len = math.max(1, ch_end - ch_start)
    local sleep_label = p.sleep_end_of_chapter and _("Sleep: chapter")
        or (p.sleep_at and T(_("Sleep: %1 min"), math.max(1, math.ceil((p.sleep_at - os.time()) / 60))))
        or _("Sleep: off")
    return {
        g = g, total = total, ch_idx = ch_idx, ch = ch, chapters = chapters, inner = inner,
        ch_start = ch_start, ch_len = ch_len, ch_pos = math.max(0, g - ch_start),
        sleep_label = sleep_label,
        left = T(_("%1 of %2"), Audiobook.fmt(g - ch_start), Audiobook.fmt(ch_len)),
        right = T("%1 / %2 · %3%", Audiobook.fmt(g), Audiobook.fmt(total), total > 0 and math.floor(g / total * 100) or 0),
        key = table.concat({ tostring(self.mode), ch_idx, #chapters, sleep_label, tostring(p.playing),
            total > 0 and math.floor(g / total * 24) or 0 }, "|"),
    }
end

--- The chapter's strip between its two times (a tap jumps there), and the whole book's thin one under it (`v`: liveView's).
function Screen:liveStrip(v)
    local inner = v.inner
    local tw = S(64)
    local frac = v.ch_len > 0 and math.min(1, v.ch_pos / v.ch_len) or 0
    local book_w = inner - 2 * tw - 2 * S(8)
    local book_frac = v.total > 0 and math.min(1, v.g / v.total) or 0
    local bar = CD.Paint:new{ w = book_w, h = S(14), paint = function(bb, x, y, w, h)
        local by = y + math.floor((h - S(4)) / 2)
        bb:paintRect(x, by, w, S(4), Blitbuffer.gray(0.25))
        bb:paintRect(x, by, math.floor(w * book_frac), S(4), BLACK)
    end }
    return VerticalGroup:new{ align = "left",
        HorizontalGroup:new{ align = "center",
            CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(Screen.SIZE.seek) }, text(Audiobook.fmt(v.ch_pos), 13, false, tw, nil, mono(13)) },
            HorizontalSpan:new{ width = S(8) },
            CD.SeekBar:new{ w = book_w, h = S(Screen.SIZE.seek), frac = frac, screen = self },
            HorizontalSpan:new{ width = S(8) },
            CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(Screen.SIZE.seek) }, text(Audiobook.fmt(v.ch_len), 13, false, tw, nil, mono(13)) },
        },
        HorizontalGroup:new{ align = "center",
            CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(14) }, text(_("book"), 11, false, tw, GREY, mono(11)) },
            HorizontalSpan:new{ width = S(8) },
            bar,
            HorizontalSpan:new{ width = S(8) },
            CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(14) }, text(Audiobook.fmt(v.total), 11, false, tw, GREY, mono(11)) },
        },
    }
end

--- A tap on the chapter's strip: that point of the chapter.
function Screen:seekToFrac(frac)
    local v = self:liveView()
    self.player:seekTo(v.ch_start + math.floor(math.max(0, math.min(1, frac)) * v.ch_len))
    self:refresh()
end

--- A key: a white pill in a black line (`dark`: black); its letter on it on Kindles with a keyboard;
--- `at` = { row, column }: one the 5-way goes to on Listening.
function Screen:key(o)
    local Skeuo = require("gzreader_skeuo")
    local at = o.at
    local key = Skeuo.Key:new{ shape = "flat", w = o.w, h = o.h or S(Screen.SIZE.key), label = o.label or "", icon = o.icon,
        letter = Touch.keys() and o.letter or nil, callback = o.callback, down = (o.dark or o.down) and true or false,
        font_size = o.font_size or 15,
        focused = at ~= nil and self.mode == "now" and self.focus ~= nil and self.focus[1] == at[1] and self.focus[2] == at[2] }
    if at then
        self.actions[at[1]] = self.actions[at[1]] or {}; self.actions[at[1]][at[2]] = o.callback
        self.key_widgets[at[1]] = self.key_widgets[at[1]] or {}; self.key_widgets[at[1]][at[2]] = key
    end
    return key
end

--- `n` keys in a row `inner` wide, the same size.
function Screen:keyRow(inner, specs, h)
    local gap = S(10)
    local w = math.floor((inner - (#specs - 1) * gap) / #specs)
    local row = HorizontalGroup:new{ align = "center" }
    for i, o in ipairs(specs) do
        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = gap } end
        o.w, o.h = o.w or w, h or o.h
        row[#row + 1] = self:key(o)
    end
    return row
end

--- A page's name in big serif letters, something at its right.
function Screen:heading(inner, name, right)
    local title = text(name, 34, false, inner - (right and (right:getSize().w + S(12)) or 0), nil, serif(34))
    local h = math.max(title:getSize().h, right and right:getSize().h or 0)
    local row = HorizontalGroup:new{ align = "bottom", title }
    if right then
        row[#row + 1] = HorizontalSpan:new{ width = math.max(S(12), inner - title:getSize().w - right:getSize().w) }
        row[#row + 1] = right
    end
    return LeftContainer:new{ dimen = Geom:new{ w = inner, h = h }, row }
end

--- The pages' names along the foot: a line over them, the page that's showing under a heavy bar.
function Screen:tabBar(sw)
    local h = S(Screen.SIZE.tabs)
    local n = #Screen.TABS
    local cw = math.floor(sw / n)
    local keys = Touch.keys()
    return CD.Paint:new{ w = sw, h = h,
        paint = function(bb, x, y)
            bb:paintRect(x, y, sw, h, WHITE)
            bb:paintRect(x, y, sw, math.max(2, S(2)), BLACK)
            for i, t in ipairs(Screen.TABS) do
                local on = t.mode == self.mode
                local cx = x + (i - 1) * cw
                if on then bb:paintRect(cx + S(10), y, cw - S(20), S(6), BLACK) end
                local label = keys and (t.key .. "  " .. t.label) or t.label
                local probe = TextWidget:new{ text = label, face = face(15, on), bold = on, max_width = cw - S(8) }
                local tw, th = probe:getSize().w, probe:getSize().h
                probe:paintTo(bb, cx + math.floor((cw - tw) / 2), y + math.floor((h - th) / 2) + S(2))
                probe:free()
            end
        end,
        tap = function(x)
            local t = Screen.TABS[math.max(1, math.min(n, math.floor(x / cw) + 1))]
            self:setMode(t.mode)
        end }
end

--- Show page `mode` ("shelf", "chapters", "timer", "now").
function Screen:setMode(mode)
    local known = false
    for _i, t in ipairs(Screen.TABS) do if t.mode == mode then known = true end end
    -- (Shelf pressed on the Shelf's Browse: the Shelf itself; from another page: Browse where it was left)
    if mode == "shelf" and self.mode == "shelf" then self.browse = false end
    self.mode = known and mode or "now"
    self.ch_sel, self.shelf = nil, nil
    self:refresh()
    return true
end

--- What plays, on a strip over the pages' names (`v`: liveView's): a cassette, the chapter and its
--- time (a tap: Listening), its pause key.
function Screen:miniBar(inner, v)
    local p = self.player
    local h = S(Screen.SIZE.mini)
    local key_w = S(Touch.keys() and 96 or 64)
    local pad, iw, ih = S(10), S(44), S(30)
    local icon = CD.Paint:new{ w = iw, h = ih, paint = function(bb, x, y)
        bb:paintRect(x, y, iw, ih, BLACK)
        bb:paintRect(x + S(2), y + S(2), iw - S(4), ih - S(4), Blitbuffer.gray(0.85))
        bb:paintCircle(x + math.floor(iw * 0.3), y + math.floor(ih / 2), math.max(3, S(5)), WHITE)
        bb:paintCircle(x + math.floor(iw * 0.7), y + math.floor(ih / 2), math.max(3, S(5)), WHITE)
    end }
    local text_w = inner - 2 * S(2) - pad - iw - pad - key_w - S(6) - S(6)
    local title = v.ch and v.ch.title and v.ch.title ~= "" and v.ch.title or (p.book.title or "?")
    local info = VerticalGroup:new{ align = "left",
        text(title, 16, true, text_w),
        text(v.left .. "  ·  " .. (p.book.title or ""), 13, false, text_w, GREY),
    }
    local area = CD.Tap:new{ w = iw + pad + text_w, h = h - 2 * S(2), callback = function() self:setMode("now") end }
    area[1] = HorizontalGroup:new{ align = "center", icon, HorizontalSpan:new{ width = pad },
        LeftContainer:new{ dimen = Geom:new{ w = text_w, h = h - 2 * S(2) }, info } }
    return FrameContainer:new{ width = inner, height = h, padding = 0, padding_left = pad, bordersize = S(2), radius = math.floor(h / 2),
        background = WHITE,
        HorizontalGroup:new{ align = "center",
            area,
            HorizontalSpan:new{ width = S(6) },
            self:key{ w = key_w, h = h - S(12), icon = p.playing and "pause" or "play", letter = "C", dark = p.playing,
                callback = function() self:onToggle() end },
        } }
end

--- The keys' hints under a page (Kindles with a keyboard). Nothing on touch Kindles.
local function hint(str, inner)
    if not Touch.keys() then return nil end
    return text(str, 13, false, inner, GREY)
end

---------------------------------------------------------------- Listening

--- The art: the book in big letters at the left; its cover on a cassette running off the right edge
--- (a tap: play / pause; the reels show how far through the book); a wheel at the left edge (its top
--- half 30 s back, its bottom half 30 s on).
function Screen:art(inner, h, v, margin)
    local book = self.player.book
    local full = inner + 2 * margin
    local cw = math.floor(full * 0.55)
    local ch = math.max(S(110), math.min(h - S(8), math.floor(cw * 0.97)))
    local cx0, cy0 = full - cw + math.floor(cw * 0.18), math.max(0, math.floor((h - ch) / 2))
    local wr = S(60)
    local wheel = h >= S(250)
    local wy = h - wr - S(14)
    local text_w = math.max(S(120), cx0 - margin - S(14))
    local lx, ly, lh = S(16), S(14), math.floor(ch * 0.56)
    local lw = cw - lx
    local rr = math.max(S(14), math.floor(ch * 0.13))
    local ry = math.floor(ch * 0.79)
    local prog = v.total > 0 and math.min(1, v.g / v.total) or 0
    local keys = Touch.keys()
    return CD.Paint:new{ w = inner, h = h,
        paint = function(bb, x0, y)
            local x = x0 - margin
            local limit = x + full
            -- the cassette
            local kx, ky = x + cx0, y + cy0
            bb:paintRoundedRect(kx, ky, cw, ch, BLACK, S(14))
            bb:paintRoundedRect(kx + S(3), ky + S(3), cw - S(6), ch - S(6), Blitbuffer.gray(0.85), S(12))
            bb:paintRect(kx + lx, ky + ly, lw, lh, BLACK)
            local vis = math.min(lw - S(4), limit - (kx + lx + S(2)))
            local img = self:coverAt(book.dir, lw - S(4), lh - S(4))
            if img and vis > 0 then
                bb:blitFrom(img.bb, kx + lx + S(2), ky + ly + S(2), img.x, img.y, vis, lh - S(4))
            elseif vis > 0 then
                bb:paintRect(kx + lx + S(2), ky + ly + S(2), vis, lh - S(4), Blitbuffer.gray(0.3))
                local tb = TextBoxWidget:new{ text = book.title or "", face = serif(18), width = math.max(S(60), limit - (kx + lx) - S(24)),
                    bgcolor = Blitbuffer.gray(0.3) }
                tb:paintTo(bb, kx + lx + S(12), ky + ly + S(10))
                tb:free()
            end
            -- the reels: the tape goes from the left one to the right one through the book
            local extra = math.floor(rr * 0.55)
            local function reel(rx, tape)
                bb:paintCircle(rx, ky + ry, rr + tape, Blitbuffer.gray(0.45))
                bb:paintCircle(rx, ky + ry, rr, WHITE)
                bb:paintCircle(rx, ky + ry, rr, BLACK, math.max(2, S(2)))
                bb:paintCircle(rx, ky + ry, math.max(3, math.floor(rr * 0.3)), BLACK, math.max(2, S(3)))
            end
            local r1x, r2x = kx + math.floor(cw * 0.26), kx + math.floor(cw * 0.72)
            bb:paintRect(r1x, ky + ry - S(4), r2x - r1x, S(8), Blitbuffer.gray(0.45))
            reel(r1x, math.floor(extra * (1 - prog)))
            reel(r2x, math.floor(extra * prog))
            -- the book
            local tb = TextBoxWidget:new{ text = book.title or "?", face = serif(24), width = text_w, height_adjust = true,
                height = S(100), height_overflow_show_ellipsis = true }
            tb:paintTo(bb, x + margin, y)
            local ty = y + tb:getSize().h + S(4)
            tb:free()
            if book.author and book.author ~= "" then ty = ty + select(2, draw(bb, book.author, face(16, true), x + margin, ty, text_w, nil, true)) end
            if book.narrator and book.narrator ~= "" then
                ty = ty + select(2, draw(bb, T(_("read by %1"), book.narrator), face(13), x + margin, ty, text_w, GREY))
            end
            if v.ch then
                local name = v.ch.title and v.ch.title ~= "" and v.ch.title or T(_("Chapter %1"), v.ch_idx)
                local cb = TextBoxWidget:new{ text = name, face = serif(17), width = text_w, height_adjust = true, height = S(52),
                    height_overflow_show_ellipsis = true }
                cb:paintTo(bb, x + margin, ty + S(6))
                ty = ty + S(6) + cb:getSize().h
                cb:free()
            end
            if v.total > 0 then
                local left = T(_("%1 left · %2%"), Audiobook.runtime(math.max(0, v.total - v.g)), math.floor(prog * 100))
                local lw2, lh2 = draw(bb, left, mono(11), x + margin + S(6), ty + S(9), text_w - S(12), nil)
                bb:paintBorder(x + margin, ty + S(6), lw2 + S(12), lh2 + S(6), math.max(1, S(1)), GREY, S(4))
            end
            -- the wheel
            if wheel then
                local wx, wcy = x, y + wy
                bb:paintCircle(wx, wcy, wr, BLACK, math.max(2, S(2)))
                for a = -75, 75, 15 do
                    local rad = math.rad(a)
                    bb:paintCircle(wx + math.floor(math.cos(rad) * (wr + S(12))), wcy + math.floor(math.sin(rad) * (wr + S(12))), math.max(2, S(3)), Blitbuffer.gray(0.6))
                end
                bb:paintRect(wx, wcy, wr - S(4), math.max(1, S(1)), Blitbuffer.gray(0.6))
                draw(bb, keys and _("X −30") or _("−30 s"), face(12, true), wx + S(6), wcy - S(26), wr - S(8), nil, true)
                draw(bb, keys and _("V +30") or _("+30 s"), face(12, true), wx + S(6), wcy + S(8), wr - S(8), nil, true)
            end
        end,
        tap = function(tx, ty)
            local ax = tx + margin -- (from the screen's left edge)
            if wheel and ax <= wr + S(20) and math.abs(ty - wy) <= wr + S(8) then
                self:queueSkip(ty < wy and -Audiobook.SKIP_MS or Audiobook.SKIP_MS)
                return true
            end
            if ax >= cx0 and ty >= cy0 and ty <= cy0 + ch then self:onToggle() return true end
            return false
        end }
end

function Screen:nowBody(inner, avail, v, margin)
    local SZ = Screen.SIZE
    local p = self.player
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local about_w = S(Touch.keys() and 190 or 170)
    local where = (#v.chapters > 1 and T(_("Chapter %1 of %2"), v.ch_idx, #v.chapters) .. "  ·  " or "") .. T(_("volume %1"), Engine.volume())
    add(HorizontalGroup:new{ align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = inner - about_w, h = S(SZ.key) }, text(where, 14, false, inner - about_w - S(8), GREY) },
        self:key{ w = about_w, label = _("About this book"), letter = "D", font_size = 14, callback = function() self:onDescription() end } })
    gap(8)
    -- under the art: the keys, the strips, the transport
    local modes = self:keyRow(inner, {
        { label = _("Chapters"), letter = "Q", font_size = 14, at = { 2, 1 }, callback = function() self:onChapters() end },
        { label = v.sleep_label, letter = "W", font_size = 13, at = { 2, 2 }, down = p.sleep_at ~= nil or p.sleep_end_of_chapter ~= nil,
            callback = function() self:onSleep() end },
        { label = _("Go to"), letter = "R", font_size = 14, at = { 2, 3 }, callback = function() self:onGoTo() end },
        { label = _("Stop"), letter = "E", font_size = 14, icon = "stop", at = { 2, 4 }, callback = function() self:onStopClose() end },
    })
    local spot = Spot:new{ self:liveStrip(v) }
    self.live = { key = v.key, left = v.left, right = v.right, spot = spot, make = function(nv) return self:liveStrip(nv) end }
    local th, kg = S(SZ.transport), S(10)
    local vol_w = S(Touch.keys() and 72 or 56)
    local side_w = math.floor((inner - 2 * vol_w - 4 * kg) * 0.29)
    local mid_w = inner - 2 * vol_w - 4 * kg - 2 * side_w
    local transport = HorizontalGroup:new{ align = "center",
        self:key{ w = vol_w, h = th, label = "\u{2212}", letter = "A", font_size = 22, at = { 1, 1 }, callback = function() self:onVolDown() end },
        HorizontalSpan:new{ width = kg },
        self:key{ w = side_w, h = th, icon = "prev", letter = "Z", at = { 1, 2 }, callback = function() self:onPrevChapter() end },
        HorizontalSpan:new{ width = kg },
        self:key{ w = mid_w, h = th, icon = p.playing and "pause" or "play", label = p.playing and _("Pause") or _("Play"), letter = "C",
            dark = true, font_size = 18, at = { 1, 3 }, callback = function() self:onToggle() end },
        HorizontalSpan:new{ width = kg },
        self:key{ w = side_w, h = th, icon = "next", letter = "B", at = { 1, 4 }, callback = function() self:onNextChapter() end },
        HorizontalSpan:new{ width = kg },
        self:key{ w = vol_w, h = th, label = "+", letter = "S", font_size = 22, at = { 1, 5 }, callback = function() self:onVolUp() end },
    }
    local h = hint(fiveWay() and _("5-way: choose a key  ·  Press: use it  ·  X V 30 s  ·  Back: close (keeps playing)")
        or _("◀ ▶ 30 s  ·  ▲ ▼ chapter  ·  Press: play / pause  ·  Back: close (keeps playing)"), inner)
    local under = S(8) + modes:getSize().h + S(4) + spot:getSize().h + S(6) + th + (h and (S(6) + h:getSize().h) or 0) + S(10)
    local room = avail - body:getSize().h - under
    body:resetLayout()
    add(self:art(inner, math.max(S(140), room), v, margin))
    gap(8)
    add(modes)
    gap(4)
    add(spot)
    gap(6)
    add(transport)
    if h then gap(6); add(h) end
    return body
end

---------------------------------------------------------------- Chapters

--- How long chapter `i` is.
function Screen:chapterLen(i, v)
    local c, nxt = v.chapters[i], v.chapters[i + 1]
    return math.max(0, (nxt and nxt.startTimeMs or v.total) - (c and c.startTimeMs or 0))
end

function Screen:chaptersBody(inner, avail, v)
    local SZ = Screen.SIZE
    local p = self.player
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local n = #v.chapters
    add(self:heading(inner, _("Chapters"), VerticalGroup:new{ align = "right",
        text(n > 0 and T(_("%1 of %2"), v.ch_idx, n) or "", 16, false, S(200), nil, serif(16)),
        text(p.book.title or "", 12, false, math.floor(inner * 0.5), GREY) }))
    gap(8)
    local mini = Spot:new{ self:miniBar(inner, v) }
    self.live = { key = v.key, left = v.left, right = v.right, spot = mini, make = function(nv) return self:miniBar(inner, nv) end }
    local h = hint(_("▲ ▼ choose  ·  Press plays from there  ·  ◀ ▶ pages  ·  Back: Listening"), inner)
    local foot = mini:getSize().h + S(8) + (h and (h:getSize().h + S(6)) or 0)
    local rh = S(SZ.row)
    local rows = math.max(2, math.floor((avail - body:getSize().h - foot - S(SZ.key) - S(10) - S(8)) / rh))
    body:resetLayout()
    self.rows = rows
    local first, page, pages = CD.pageOf(self.ch_sel or v.ch_idx, rows, n)
    local rule = math.max(1, S(1))
    local list = VerticalGroup:new{ align = "left" }
    for i = first, math.min(n, first + rows - 1) do
        local c = v.chapters[i]
        local cur = i == v.ch_idx
        local sel = fiveWay() and self.ch_sel == i and not cur
        local heard = i < v.ch_idx
        local right = cur and (Audiobook.fmt(v.ch_pos) .. " / " .. Audiobook.fmt(v.ch_len)) or (heard and _("heard") or Audiobook.fmt(self:chapterLen(i, v)))
        local rt = text(right, 13, false, math.floor(inner * 0.4), cur and WHITE or GREY, mono(13))
        local num = text(i .. ".", 15, false, S(40), cur and WHITE or GREY, serif(15))
        local b = sel and S(3) or 0
        local name = text(c.title and c.title ~= "" and c.title or T(_("Chapter %1"), i), 16, cur,
            inner - S(20) - S(44) - rt:getSize().w - S(12) - 2 * b, cur and WHITE or (heard and GREY or nil))
        local line = CD.Tap:new{ w = inner, h = rh, callback = function() self:playChapter(i) end }
        line[1] = VerticalGroup:new{ align = "left",
            FrameContainer:new{ width = inner, height = rh - rule, padding = 0, padding_left = S(10) - b, bordersize = b, color = BLACK,
                radius = (cur or sel) and S(8) or 0, background = cur and BLACK or WHITE,
                LeftContainer:new{ dimen = Geom:new{ w = inner - S(10), h = rh - rule - 2 * b },
                    HorizontalGroup:new{ align = "center",
                        LeftContainer:new{ dimen = Geom:new{ w = S(44), h = rh - rule - 2 * b }, num },
                        name,
                        HorizontalSpan:new{ width = math.max(S(6), inner - S(20) - S(44) - name:getSize().w - rt:getSize().w - 2 * b) },
                        rt } } },
            require("ui/widget/linewidget"):new{ dimen = Geom:new{ w = inner, h = rule }, background = Blitbuffer.gray(0.4) },
        }
        list[#list + 1] = line
    end
    if n == 0 then
        list[1] = CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(80) }, text(_("This audiobook has no chapters."), 18, false, inner, nil, serif(18)) }
    end
    add(list)
    gap(10)
    if n > 0 then
        local kw = S(72)
        add(HorizontalGroup:new{ align = "center",
            self:key{ w = kw, icon = "left", callback = function() self:chapterPage(-1) end },
            CenterContainer:new{ dimen = Geom:new{ w = inner - 2 * kw, h = S(SZ.key) },
                text(pages > 1 and T(_("chapters %1–%2 of %3 · page %4 of %5"), first, math.min(n, first + rows - 1), n, page, pages) or T(_("%1 in all"), n),
                    14, false, inner - 2 * kw - S(8), GREY) },
            self:key{ w = kw, icon = "play", callback = function() self:chapterPage(1) end },
        })
    end
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if h then add(h); gap(6) end
    add(mini); gap(8)
    return body
end

--- Play from the start of chapter `i` (the one playing: play / pause).
function Screen:playChapter(i)
    local p = self.player
    local c = (p.book.chapters or {})[i]
    if not c then return true end
    if i == Audiobook.chapterAt(p.book, p:globalPos()) then
        p:toggle()
    else
        p:seekTo(c.startTimeMs or 0)
        if not p.playing then p:play() end
    end
    self.ch_sel = nil
    self:refresh()
    return true
end

--- A page of chapters back or on.
function Screen:chapterPage(dir)
    screenWidgets()
    local n = #(self.player.book.chapters or {})
    local rows = self.rows or 6
    local cur = Audiobook.chapterAt(self.player.book, self.player:globalPos())
    local first = CD.pageOf(self.ch_sel or cur, rows, n)
    self.ch_sel = math.max(1, math.min(n, first + dir * rows))
    self:refresh()
    return true
end

---------------------------------------------------------------- Timer

--- The minutes the sleep timer has left (0: off or at the chapter's end).
function Screen:timerMinutes()
    local p = self.player
    return p.sleep_at and math.max(1, math.ceil((p.sleep_at - os.time()) / 60)) or 0
end

--- The timer's dial: off to an hour, a mark every 5 minutes, the minutes left under the needle.
function Screen:timerDial(inner, h, minutes)
    local span = 44 -- (minutes across the dial)
    return CD.Paint:new{ w = inner, h = h, paint = function(bb, x, y)
        local R = math.floor(inner * 1.3)
        local top = y + S(34)
        local function arcY(px)
            local dx = px - inner / 2
            return top + math.floor(R - math.sqrt(math.max(0, R * R - dx * dx)) + 0.5)
        end
        for px = 0, inner - 1 do bb:paintRect(x + px, arcY(px), 1, math.max(2, S(2)), BLACK) end
        for m = 0, Screen.TIMER_MAX, Screen.TIMER_STEP do
            local px = CD.dialX(m, minutes, inner, span)
            if px >= S(8) and px <= inner - S(8) then
                local big = m % 15 == 0
                local ay = arcY(px)
                bb:paintRect(x + px, ay, math.max(1, S(big and 2 or 1)), S(big and 20 or 10), big and BLACK or Blitbuffer.gray(0.6))
                if big and math.abs(px - inner / 2) > S(18) then
                    local tw = TextWidget:new{ text = m == 0 and _("off") or tostring(m), face = face(13, true), bold = true }
                    local ts = tw:getSize()
                    tw:paintTo(bb, x + px - math.floor(ts.w / 2), ay - ts.h - S(3))
                    tw:free()
                end
            end
        end
        local nx = x + math.floor(inner / 2)
        bb:paintRect(nx - math.floor(S(4) / 2), y + S(6), S(4), top - y + S(34), BLACK)
        bb:paintCircle(nx, y + S(6), math.max(4, S(5)), BLACK)
    end }
end

function Screen:timerBody(inner, avail, v)
    local SZ = Screen.SIZE
    local p = self.player
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local function mid(w, h) return CenterContainer:new{ dimen = Geom:new{ w = inner, h = h or w:getSize().h }, w } end
    local minutes = self:timerMinutes()
    local chapter = p.sleep_end_of_chapter ~= nil
    local set = minutes > 0 or chapter
    add(self:heading(inner, _("Sleep timer"), text(set and _("● SET") or _("○ OFF"), 12, set, S(90), nil, mono(12))))
    gap(14)
    local head, big, sub
    if chapter then
        head, big = _("S T O P S   A T   T H E   E N D   O F"), T(_("ch. %1"), v.ch_idx)
        sub = T(_("this chapter · in %1"), Audiobook.runtime(math.max(60000, v.ch_len - v.ch_pos)))
    elseif minutes > 0 then
        head, big = _("S T O P S   I N"), tostring(minutes)
        sub = T(minutes == 1 and _("minute · at %1") or _("minutes · at %1"), os.date("%H:%M", p.sleep_at))
    else
        head, big, sub = _("O F F"), "\u{2013}", _("the book plays until you stop it")
    end
    add(mid(text(head, 18, true, inner, nil, mono(18))))
    add(mid(text(big, 64, false, inner), S(96)))
    add(mid(text(sub, 12, false, inner, GREY, mono(12))))
    gap(6)
    local mini = Spot:new{ self:miniBar(inner, v) }
    self.live = { key = v.key, left = v.left, right = v.right, spot = mini, make = function(nv) return self:miniBar(inner, nv) end }
    local h = hint(_("◀ ▶ 5 minutes less or more  ·  ▲ ▼ end of this chapter  ·  Press: off, or 30 minutes"), inner)
    local foot = mini:getSize().h + S(8) + (h and (h:getSize().h + S(6)) or 0)
    local note = text(_("The book pauses when the time is up, and your place is kept."), 13, false, inner, GREY)
    local keys_h = S(SZ.key) + S(10) + note:getSize().h + S(8)
    local dial_h = math.max(S(90), math.min(math.max(S(190), math.floor(avail * 0.3)), avail - body:getSize().h - foot - keys_h - S(8)))
    body:resetLayout()
    add(self:timerDial(inner, dial_h, minutes))
    gap(10)
    local kw = S(72)
    local half = math.floor((inner - 2 * kw - 3 * S(10)) / 2)
    add(HorizontalGroup:new{ align = "center",
        self:key{ w = kw, icon = "left", callback = function() self:timerStep(-Screen.TIMER_STEP) end },
        HorizontalSpan:new{ width = S(10) },
        self:key{ w = half, label = _("End of this chapter"), font_size = 13, down = chapter, callback = function() self:timerChapter() end },
        HorizontalSpan:new{ width = S(10) },
        self:key{ w = inner - 2 * kw - 3 * S(10) - half, label = _("Turn it off"), font_size = 14, dark = set, callback = function() self:timerOff() end },
        HorizontalSpan:new{ width = S(10) },
        self:key{ w = kw, icon = "play", callback = function() self:timerStep(Screen.TIMER_STEP) end },
    })
    gap(8)
    add(mid(note))
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if h then add(h); gap(6) end
    add(mini); gap(8)
    return body
end

--- ‹ ›: 5 minutes less or more on the timer (down to off, up to an hour).
function Screen:timerStep(d)
    local p = self.player
    local m = Screen.timerNext(self:timerMinutes(), d)
    if m <= 0 then p:cancelSleep() else p:setSleep(m) end
    Log.info("audiobook: sleep timer", m > 0 and ("set, " .. m .. " min") or "off")
    self:refresh()
    return true
end
function Screen:timerChapter()
    self.player:setSleep("chapter")
    self:refresh()
    return true
end
function Screen:timerOff()
    self.player:cancelSleep()
    self:refresh()
    return true
end

---------------------------------------------------------------- Shelf

--- The audiobooks on this Kindle in the order chosen ("recent": the last listened to first; "title"),
--- kept until the page changes: { book, pos, total, updated }.
function Screen:shelfList()
    if not self.shelf then
        local plugin = self.player.plugin
        local list = Audiobook.downloaded(plugin)
        for _i, e in ipairs(list) do
            e.total = Audiobook.total(e.book)
            e.pos = tonumber(e.pos) or 0
        end
        -- (narrated books not listened to yet, after the audiobooks: Listen makes one an audiobook)
        for _i, e in ipairs(Audiobook.narratedOnly(plugin)) do list[#list + 1] = e end
        -- (the one playing: where it is now)
        for _i, e in ipairs(list) do
            if tostring(e.book.id) == tostring(self.player.book.id) then e.pos = self.player:globalPos() end
        end
        if plugin.store.audiobook_sort == "title" then
            table.sort(list, function(a, b) return tostring(a.book.title or ""):lower() < tostring(b.book.title or ""):lower() end)
        end
        self.shelf = list
        if not self.shelf_at then
            self.shelf_at = 1
            for i, e in ipairs(list) do if tostring(e.book.id) == tostring(self.player.book.id) then self.shelf_at = i end end
        end
    end
    self.shelf_at = math.max(1, math.min(math.max(1, #self.shelf), self.shelf_at or 1))
    return self.shelf
end

--- The stack: the covers after the one at the front as strips behind it, then the front cover with
--- how far through it you are along its foot. A tap opens it.
function Screen:stack(inner, side, list, at)
    local strip, n_strips = S(18), math.min(3, math.max(0, #list - 1))
    local b = math.max(2, S(2))
    local e = list[at]
    return CD.Paint:new{ w = inner, h = n_strips * strip + side,
        paint = function(bb, x, y)
            for i = n_strips, 1, -1 do
                local sw = side - i * S(26)
                local sx = x + math.floor((inner - sw) / 2)
                local sy = y + (n_strips - i) * strip
                local behind = list[CD.around(at, i, #list)]
                bb:paintRect(sx, sy, sw, strip + b, BLACK)
                local img = behind and self:coverAt(behind.book.dir, side - 2 * b, side - 2 * b)
                if img then
                    bb:blitFrom(img.bb, sx + b, sy + b, img.x + math.floor((side - sw) / 2), img.y, sw - 2 * b, strip)
                else
                    bb:paintRect(sx + b, sy + b, sw - 2 * b, strip, Blitbuffer.gray(0.2 + 0.18 * i))
                end
            end
            local fx, fy = x + math.floor((inner - side) / 2), y + n_strips * strip
            bb:paintRect(fx, fy, side, side, BLACK)
            local img = e and self:coverAt(e.book.dir, side - 2 * b, side - 2 * b)
            if img then
                bb:blitFrom(img.bb, fx + b, fy + b, img.x, img.y, side - 2 * b, side - 2 * b)
            else
                bb:paintRect(fx + b, fy + b, side - 2 * b, side - 2 * b, Blitbuffer.gray(0.25))
                local tb = TextBoxWidget:new{ text = e and (e.book.title or "?") or "", face = serif(22), width = side - S(40),
                    alignment = "center", bgcolor = Blitbuffer.gray(0.25) }
                tb:paintTo(bb, fx + S(20), fy + math.floor((side - tb:getSize().h) / 2))
                tb:free()
            end
            -- how far through it
            local frac = e and e.total > 0 and math.min(1, e.pos / e.total) or 0
            local ph = S(10)
            bb:paintRect(fx, fy + side - ph - b, side, ph + b, BLACK)
            bb:paintRect(fx + b, fy + side - ph, side - 2 * b, ph - b, WHITE)
            bb:paintRect(fx + b, fy + side - ph, math.floor((side - 2 * b) * frac), ph - b, BLACK)
        end,
        tap = function() self:openShelf() end }
end

function Screen:shelfBody(inner, avail, v)
    if self.browse then return require("gzreader_abbrowse").body(self, inner, avail, v) end
    local SZ = Screen.SIZE
    local plugin = self.player.plugin
    local list = self:shelfList()
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local counts = Screen.shelfCounts(list)
    local function count(n, label)
        return VerticalGroup:new{ align = "center", text(tostring(n), 18, false, S(80), nil, serif(18)), text(label, 11, false, S(80), GREY) }
    end
    add(self:heading(inner, _("Shelf"), HorizontalGroup:new{ align = "bottom",
        count(counts.books, _("books")), HorizontalSpan:new{ width = S(14) },
        count(counts.started, _("started")), HorizontalSpan:new{ width = S(14) },
        count(T(_("%1 h"), counts.hours), _("to hear")) }))
    gap(8)
    local by_title = plugin.store.audiobook_sort == "title"
    add(self:keyRow(inner, {
        { label = _("Continue"), font_size = 14, callback = function() self:shelfContinue() end },
        { label = by_title and _("By title") or _("Recent first"), font_size = 14, callback = function() self:shelfSort() end },
        { label = _("Browse"), font_size = 14, callback = function() self:shelfBrowse() end },
    }))
    gap(10)
    local mini = Spot:new{ self:miniBar(inner, v) }
    self.live = { key = v.key, left = v.left, right = v.right, spot = mini, make = function(nv) return self:miniBar(inner, nv) end }
    local h = hint(_("◀ ▶ through the shelf  ·  Press: listen  ·  ▲ the order  ·  ▼ Browse"), inner)
    local foot = mini:getSize().h + S(8) + (h and (h:getSize().h + S(6)) or 0)
    local e = list[self.shelf_at]
    if e then
        local cap_h, strips = S(50), math.min(3, #list - 1) * S(18)
        local room = avail - body:getSize().h - foot - cap_h - S(SZ.key) - S(8) - S(10) - S(8)
        body:resetLayout()
        local side = CD.stackSide(inner, room, S(120), strips)
        add(self:stack(inner, side, list, self.shelf_at))
        gap(8)
        local sub = {}
        sub[#sub + 1] = e.book.author
        local chs = e.book.chapters or {}
        if #chs > 1 then sub[#sub + 1] = T(_("chapter %1 of %2"), (Audiobook.chapterAt(e.book, e.pos)), #chs) end
        if e.total > 0 then sub[#sub + 1] = T(_("%1 left"), Audiobook.runtime(math.max(0, e.total - e.pos))) end
        if e.narrated then sub[#sub + 1] = _("narrated book: Listen makes it an audiobook") end
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = cap_h }, VerticalGroup:new{ align = "center",
            text(e.book.title or "?", 18, true, inner), text(table.concat(sub, " · "), 14, false, inner, GREY) } })
        gap(8)
        local kw = S(72)
        local mid = inner - 2 * kw - S(84) - 3 * S(10)
        local is_cur = tostring(e.book.id) == tostring(self.player.book.id)
        add(HorizontalGroup:new{ align = "center",
            self:key{ w = kw, icon = "left", callback = function() self:stepShelf(-1) end },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = mid, icon = "play", dark = true,
                label = is_cur and _("Listening") or (e.pos > 0 and T(_("Resume at %1"), Audiobook.fmt(e.pos)) or _("Listen")),
                callback = function() self:openShelf() end },
            HorizontalSpan:new{ width = S(10) },
            CenterContainer:new{ dimen = Geom:new{ w = S(84), h = S(SZ.key) }, text(T(_("%1 of %2"), self.shelf_at, #list), 14, false, S(84), GREY) },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = kw, icon = "play", callback = function() self:stepShelf(1) end },
        })
    end
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if h then add(h); gap(6) end
    add(mini); gap(8)
    return body
end

function Screen:stepShelf(dir)
    screenWidgets()
    self.shelf_at = CD.around(self.shelf_at or 1, dir, #self:shelfList())
    self:refresh()
    return true
end

--- Continue: the book last listened to, to the front.
function Screen:shelfContinue()
    local list = self:shelfList()
    local best
    for i, e in ipairs(list) do if not best or (e.updated or 0) > (list[best].updated or 0) then best = i end end
    self.shelf_at = best or 1
    self:refresh()
    return true
end

--- The order: the last listened to first, or by title (the book at the front stays there).
function Screen:shelfSort()
    local store = self.player.plugin.store
    local front = self:shelfList()[self.shelf_at]
    store.audiobook_sort = store.audiobook_sort ~= "title" and "title" or nil
    pcall(self.player.plugin.save, self.player.plugin)
    self.shelf = nil
    for i, e in ipairs(self:shelfList()) do if front and tostring(e.book.id) == tostring(front.book.id) then self.shelf_at = i end end
    self:refresh()
    return true
end

--- Listen to the book at the front: this one (Listening, playing), or another (this player closes, that one opens).
function Screen:openShelf()
    local e = self:shelfList()[self.shelf_at or 1]
    if not e then return true end
    local p = self.player
    if tostring(e.book.id) == tostring(p.book.id) then
        if not p.playing then p:toggle() end
        return self:setMode("now")
    end
    local plugin = p.plugin
    pcall(p.save, p)
    pcall(p.push, p)
    UIManager:close(self)
    if e.narrated then
        Log.info("audiobook: a narrated book chosen from the shelf")
        pcall(function() require("gzreader_narratedopen").listen(e.narrated) end)
        return true
    end
    Log.info("audiobook: another book chosen from the shelf")
    Audiobook.open(plugin, e.book)
    return true
end

--- Browse: the server's audiobooks, in the player (gzreader_abbrowse.lua), as the music player's
--- Browse has Plex's music. (It closed the player and opened the Catalog's Audiobooks page.)
function Screen:shelfBrowse()
    self.browse = true
    require("gzreader_abbrowse").ensure(self)
    self:refresh()
    return true
end

---------------------------------------------------------------- the whole screen

function Screen:build()
    local sw, sh = self.dimen.w, self.dimen.h
    local margin = S(Screen.SIZE.margin)
    local v = self:liveView()
    local inner = v.inner
    self.actions = {}
    self.key_widgets = {} -- (the 5-way's ring moves from one to another: onFocusMove)
    self.live = nil
    local top = CD.topRoom(Device:isTouchDevice(), S(1000) / 1000)
    local tabs = self:tabBar(sw)
    local avail = sh - top - tabs:getSize().h
    local body
    if self.mode == "chapters" then body = self:chaptersBody(inner, avail, v)
    elseif self.mode == "timer" then body = self:timerBody(inner, avail, v)
    elseif self.mode == "shelf" then body = self:shelfBody(inner, avail, v)
    else body = self:nowBody(inner, avail, v, margin) end
    self.content = body
    -- (the pages' names stay at the foot whatever the page holds)
    local spare = math.max(0, avail - body:getSize().h)
    -- (✕ in the corner on touch Kindles: close from any page, the book plays on)
    self[1] = CD.withCorner(FrameContainer:new{
        background = WHITE, bordersize = 0, padding = 0, width = sw, height = sh,
        VerticalGroup:new{ align = "left",
            VerticalSpan:new{ width = top },
            FrameContainer:new{ bordersize = 0, padding = 0, padding_left = margin, background = WHITE, body },
            VerticalSpan:new{ width = spare },
            tabs,
        },
    }, sw, margin, function() self:closeKeep() end)
end

function Screen:refresh()
    self:build()
    UIManager:setDirty(self, "ui")
end

function Screen:refreshTime()
    -- e-ink: redraw the time every 30 s only (each redraw costs battery)
    local now = os.time()
    if now - (self.last_time_redraw or 0) < 30 then return end
    self.last_time_redraw = now
    local live, v = self.live, self:liveView()
    local spot = live and live.spot
    local region = spot and spot.dimen
    if not (region and region.x and live.key == v.key) then
        -- (the chapter, the sleep timer's minutes, the reels…: the whole screen, as before)
        self:build(); UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
        return
    end
    if v.left == live.left and v.right == live.right then return end -- (nothing shown moved)
    -- only the times and the strips (or the strip of what plays, on the other
    -- pages), drawn again where they are
    local strip = live.make and live.make(v) or self:liveStrip(v)
    local was, now_size = spot[1]:getSize(), strip:getSize()
    if was.w ~= now_size.w or was.h ~= now_size.h then
        self:build(); UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
        return
    end
    spot[1] = strip
    live.left, live.right = v.left, v.right
    UIManager:setDirty(self, require("gzreader_touch").liveRefresh(), region)
    if not live.logged then
        live.logged = true
        Log.info("audiobook: the time redrawn on its own,", region.w, "x", region.h, "px (not the whole screen)")
    end
end

function Screen:onToggle() self.player:toggle(); self:refresh(); return true end

--- An arrow on a page other than Listening: the chapter, the timer's minutes, the book on the shelf.
function Screen:arrow(dir)
    local back = dir == "Left" or dir == "Up"
    if self.mode == "chapters" then
        if dir == "Left" or dir == "Right" then return self:chapterPage(back and -1 or 1) end
        local n = #(self.player.book.chapters or {})
        local cur = Audiobook.chapterAt(self.player.book, self.player:globalPos())
        self.ch_sel = math.max(1, math.min(n, (self.ch_sel or cur) + (back and -1 or 1)))
        self:refresh()
    elseif self.mode == "timer" then
        -- (▲ ▼: at the end of this chapter, or not)
        if dir == "Up" or dir == "Down" then
            if self.player.sleep_end_of_chapter then return self:timerOff() end
            return self:timerChapter()
        end
        return self:timerStep(back and -Screen.TIMER_STEP or Screen.TIMER_STEP)
    elseif self.mode == "shelf" and self.browse then
        local Browse = require("gzreader_abbrowse")
        if dir == "Up" or dir == "Down" then return Browse.step(self, back and -1 or 1) end
        return Browse.turn(self, back and -1 or 1)
    elseif self.mode == "shelf" then
        if dir == "Up" then return self:shelfSort() end
        if dir == "Down" then return self:shelfBrowse() end
        return self:stepShelf(back and -1 or 1)
    end
    return true
end

--- An arrow: on Listening the 5-way goes to the next key that way (a quick redraw), or without a
--- 5-way of keys ◀ ▶ are 30 s and ▲ ▼ the chapters; on the other pages it chooses.
function Screen:onFocusMove(_arg, key)
    local dir = type(key) == "table" and key.key or nil
    if not dir then return true end
    if self.mode and self.mode ~= "now" then return self:arrow(dir) end
    if not self.focus then
        if dir == "Left" then return self:onBack30() end
        if dir == "Right" then return self:onFwd30() end
        if dir == "Up" then return self:onPrevChapter() end
        return self:onNextChapter()
    end
    local nf = Screen.move(self.focus, dir)
    if nf[1] ~= self.focus[1] or nf[2] ~= self.focus[2] then
        local was = self.focus
        self.focus = nf
        -- only the two keys: the ring off one, onto the other (it built and
        -- redrew the whole screen at each press)
        if not (self:ringOn(was, false) and self:ringOn(nf, true)) then
            self:build()
            UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
        end
    end
    return true
end

--- The 5-way's ring on (or off) the key at `f` ({ row, column }), drawn
--- again there alone. False when that key hasn't been drawn.
function Screen:ringOn(f, on)
    local row = self.key_widgets and self.key_widgets[f[1]]
    local w = row and row[f[2]]
    local d = w and w.dimen
    if not (d and d.x) then return false end
    w.focused = on
    -- (a key's ring is drawn just outside it)
    local o = Device.screen:scaleBySize(4)
    UIManager:setDirty(self, require("gzreader_touch").liveRefresh(), Geom:new{ x = d.x - o, y = d.y - o, w = d.w + 2 * o, h = d.h + 2 * o })
    return true
end

--- Press: on Listening the key the 5-way is on (play / pause without one); on Chapters the chapter
--- chosen; on Timer off, or 30 minutes; on the Shelf the book at the front.
function Screen:onFocusPress()
    if self.mode == "chapters" then
        return self:playChapter(self.ch_sel or Audiobook.chapterAt(self.player.book, self.player:globalPos()))
    elseif self.mode == "timer" then
        local p = self.player
        if p.sleep_at or p.sleep_end_of_chapter then return self:timerOff() end
        p:setSleep(30)
        self:refresh()
        return true
    elseif self.mode == "shelf" and self.browse then
        return require("gzreader_abbrowse").choose(self)
    elseif self.mode == "shelf" then
        return self:openShelf()
    end
    local row = self.focus and self.actions and self.actions[self.focus[1]]
    local act = row and row[self.focus[2]]
    if act then act() else self:onToggle() end
    return true
end
--- 30 s back or on: presses close together are added up and the player is
--- started once, where they end (each start of the player costs the Kindle 3
--- a second or two; several presses started it several times).
Screen.SKIP_GATHER = 0.8
function Screen:queueSkip(delta)
    local p = self.player
    self.skip_target = math.max(0, (self.skip_target or p:globalPos()) + delta)
    if self.skip_apply then UIManager:unschedule(self.skip_apply) end
    self.skip_apply = function()
        self.skip_apply = nil
        local target = self.skip_target
        self.skip_target = nil
        if target then p:seekTo(target) end
        if not self.closed then self:refresh() end
    end
    UIManager:scheduleIn(Screen.SKIP_GATHER, self.skip_apply)
    -- (the time shown moves at once)
    self:build()
    UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
    return true
end
function Screen:onBack30() return self:queueSkip(-Audiobook.SKIP_MS) end
function Screen:onFwd30() return self:queueSkip(Audiobook.SKIP_MS) end
function Screen:onPrevChapterKey() return self:onPrevChapter() end
function Screen:onNextChapterKey() return self:onNextChapter() end
function Screen:onBack30Key() return self:onBack30() end
function Screen:onFwd30Key() return self:onFwd30() end
function Screen:onToggleKey() return self:onToggle() end
function Screen:onTabShelf() return self:setMode("shelf") end
function Screen:onTabNow() return self:setMode("now") end

--- Go to a time: "1:23:45", "23:45", the same digits without colons
--- ("12345", "2345"), or a percentage.
function Screen:onGoTo()
    local InputDialog = require("ui/widget/inputdialog")
    local p = self.player
    local total = Audiobook.total(p.book)
    local dialog
    local function go()
        local ms = Audiobook.parseTime(dialog:getInputText(), total)
        if not ms then
            UIManager:show(InfoMessage:new{ text = _("Type a time with or without colons (5000 or 50:00, 13000 or 1:30:00), or a percentage (50%)."), timeout = 4 })
            return
        end
        UIManager:close(dialog)
        p:seekTo(ms)
        self:refresh()
    end
    dialog = InputDialog:new{
        title = _("Go to"),
        description = T(_("Now at %1 of %2. Type a time, colons optional (5000 = 50:00, 13000 = 1:30:00), or a percentage (50%)."),
            Audiobook.fmt(p:globalPos()), Audiobook.fmt(total)),
        input = "", input_hint = Audiobook.fmt(p:globalPos()),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Go"), is_enter_default = true, callback = go },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return true
end
function Screen:onPrevChapter() self.player:chapterStep(-1); self:refresh(); return true end
function Screen:onNextChapter() self.player:chapterStep(1); self:refresh(); return true end
-- (the volume rocker: gzreader_audioctl, everywhere)
function Screen:onVolUp() Engine.setVolume(Engine.volume() + 1); self:refreshVolume(); return true end
function Screen:onVolDown() Engine.setVolume(Engine.volume() - 1); self:refreshVolume(); return true end

--- After a volume change: a quick redraw (no flash).
function Screen:refreshVolume()
    self:build()
    UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
end

--- Close: back to where the player was opened from (Home…), fully redrawn.
local function closeScreen(self)
    UIManager:close(self, "full")
    pcall(Folder.refreshHome, Folder.stubPath(self.player.plugin, self.player.book.id))
    return true
end

--- Back: Listening again from another page, then close.
function Screen:onClose()
    -- (browsing the catalog: up a list, then the Shelf)
    if self.mode == "shelf" and self.browse then return require("gzreader_abbrowse").back(self) end
    if self.mode and self.mode ~= "now" then return self:setMode("now") end
    return self:closeKeep()
end

--- Close the player; the book keeps playing.
function Screen:closeKeep()
    pcall(self.player.save, self.player) -- Home shows where you are
    pcall(self.player.push, self.player) -- and so does Grimmory
    return closeScreen(self)
end

--- The Home key: Home (the audio keeps playing).
function Screen:onHome()
    pcall(self.player.save, self.player)
    pcall(self.player.push, self.player)
    return require("gzreader_tabs").goHome(self)
end

function Screen:onStopClose()
    self.player:stop() -- saves and sends the position
    return closeScreen(self)
end

function Screen:onCloseWidget()
    -- skips still being gathered: done now
    if self.skip_apply then
        local f = self.skip_apply
        UIManager:unschedule(f)
        self.closed = true
        pcall(f)
    end
    self.closed = true
    if self.player.screen == self then self.player.screen = nil end
    if Audiobook.shown == self then Audiobook.shown = nil end
    require("gzreader_abbrowse").close(self)
    self:freeCovers()
end

--- The sleep timer: its page (W).
function Screen:onSleep() return self:setMode("timer") end

--- What the book is about (Grimmory's description), its narrator and length.
function Screen:onDescription()
    local book = self.player.book
    local facts = {}
    if book.author then facts[#facts + 1] = book.author end
    if book.narrator and book.narrator ~= "" then facts[#facts + 1] = T(_("Read by %1"), book.narrator) end
    local total = Audiobook.total(book)
    if total > 0 then facts[#facts + 1] = T(_("Length %1"), Audiobook.fmt(total)) end
    local n = #(book.chapters or {})
    if n > 1 then facts[#facts + 1] = T(_("%1 chapters"), n) end
    local about = table.concat(facts, "\n")
    about = about .. (about ~= "" and "\n\n" or "") .. (book.description
        or _("Grimmory has no description of this book (or it hasn't been fetched yet: it is, the next time the player opens with Wi-Fi on)."))
    UIManager:show(require("ui/widget/textviewer"):new{ title = book.title or _("Audiobook"), text = about })
    return true
end

--- Menu: the quick panel (the list it opened is all on the pages now).
function Screen:onPanel() return CD.openPanel(self.player.plugin, "Menu") end
--- A pull down from the top edge: the quick panel.
function Screen:onPlayerSwipe(_arg, ges)
    if CD.pulledDown(ges, self.dimen.h) then return CD.openPanel(self.player.plugin, "pulled down") end
    return false
end

--- The chapters: their page (Q).
function Screen:onChapters() return self:setMode("chapters") end

--- Open (or bring back) the player for a downloaded audiobook.
--- The narrated books on the Kindle that haven't been made into audiobooks yet (a first listen
--- does that: gzreader_narratedopen.lua), as the Shelf's entries: { book = { id, title, author },
--- narrated = the book's path, pos = 0, total = 0, updated }.
function Audiobook.narratedOnly(plugin)
    local out = {}
    for id, e in pairs(plugin.store and plugin.store.audiobooks or {}) do
        if type(e) == "table" and type(e.narrated) == "string" and lfs.attributes(e.narrated, "mode") == "file"
            and not Audiobook.load(plugin, id) then
            out[#out + 1] = { book = { id = id, title = e.title or "?", author = e.author, dir = Audiobook.dir(plugin, id), chapters = {} },
                narrated = e.narrated, pos = 0, total = 0, updated = tonumber(e.updated) or 0 }
        end
    end
    table.sort(out, function(a, b) return tostring(a.book.title):lower() < tostring(b.book.title):lower() end)
    return out
end

--- The walkman on the shelf (gzreader_shelforder.lua): the audiobook player. The book that plays:
--- its player; else the last one listened to, on its Shelf page (nothing starts by itself); with
--- no audiobook on the Kindle, the Catalog's Audiobooks page.
function Audiobook.openShelf(plugin)
    local p = Audiobook.current
    if p then return Audiobook.open(plugin, p.book) end
    local list = Audiobook.downloaded(plugin)
    if #list == 0 then
        -- (only narrated books not listened to yet: their cassettes in the Audiobooks folder, as before)
        if #Audiobook.narratedOnly(plugin) > 0 then return false end
        Log.info("audiobook: none on the Kindle, the Catalog's Audiobooks page instead")
        pcall(function() plugin:onShowGzAudiobooks() end)
        return nil
    end
    return Audiobook.open(plugin, list[1].book, { mode = "shelf", quiet = true })
end

--- `opts.mode`: the page to open on ("shelf"…); `opts.quiet`: don't start playing.
function Audiobook.open(plugin, book, opts)
    opts = opts or {}
    local p = Audiobook.current
    if not (p and p.book.id == book.id) then
        if p then p:stop() end
        p = Player:new(plugin, book)
    end
    -- into Recent / history like a book, with its progress on the tile
    if not opts.quiet then pcall(Folder.recordPlay, plugin, book.id, p.pos, Audiobook.total(book)) end
    -- (chosen in the player's own Browse: that player's page goes, this book's takes its place)
    local shown = Audiobook.shown
    if shown and not shown.closed then UIManager:close(shown) end
    local screen = Screen:new{ player = p, mode = opts.mode }
    Audiobook.shown = screen
    UIManager:show(screen)
    if not p.playing and not p.paused and not opts.quiet then
        -- (only if nothing happened meanwhile: the Kindle went to sleep, the
        -- player was closed, Play was pressed; 1.21.0 started an audiobook
        -- on a Kindle 3 while it slept)
        local gen = (p.pull_gen or 0) + 1
        p.pull_gen = gen
        p:pull(function()
            if p.pull_gen ~= gen or p.playing or Audiobook.current ~= p then return end
            if UIManager.isWidgetShown and not UIManager:isWidgetShown(screen) then return end
            p:play(); screen:refresh()
        end)
    end
    return screen
end

--- From the Grimmory browser: open if downloaded, else offer to download.
function Audiobook.choose(plugin, summary)
    local book = Audiobook.load(plugin, summary.id)
    if book then return Audiobook.open(plugin, book) end
    local size_kb = tonumber(summary.fileSizeKb)
    if summary.plex and require("gzreader_net").usb then
        return UIManager:show(InfoMessage:new{ text = _("This Kindle syncs through your computer: choose Plex audiobooks on the sync page (Content → Audiobooks), and they come with the next sync.") })
    end
    if require("gzreader_net").usb then
        -- no Wi-Fi: the next sync with the computer brings it (gzreader_usbsync.lua)
        local Usb = require("gzreader_usbsync")
        if Usb.isQueued(plugin, summary.id) then
            return UIManager:show(ConfirmBox:new{
                text = T(_("“%1” is in the sync queue: it comes with the next sync with your computer."), summary.title or ""),
                ok_text = _("Take it off"), cancel_text = _("Keep"),
                ok_callback = function() Usb.dequeue(plugin, summary.id) end,
            })
        end
        return UIManager:show(ConfirmBox:new{
            text = T(_("Add the audiobook “%1” to the sync queue?"), summary.title or "")
                .. (size_kb and ("\n" .. string.format("%.0f MB", size_kb / 1024)) or ""),
            ok_text = _("Add to sync queue"),
            ok_callback = function() Usb.queuedMessage(plugin, summary) end,
        })
    end
    -- its page, as a book's: the cover, who wrote it and reads it, rating, genres, how long,
    -- the description; with BookOrbit its ebook too (narrated or not), each with its size
    -- (gzreader_bookpage.lua). Plex's: the box below.
    if not summary.plex then
        local okn, Open = pcall(require, "gzreader_narratedopen")
        local book_id = okn and Open.bookIdOfAudio(summary.id)
        local its = summary
        if book_id and plugin.backend and plugin:backend() == "bookorbit" then
            its = { id = book_id, title = summary.title, authors = summary.authors, primaryFileType = "epub" }
        end
        local okp, page = pcall(function()
            return require("gzreader_bookpage").show(require("gzreader_browser"):new(plugin), its, { audio = summary, start = "audio" })
        end)
        if okp and page then return page end
        Log.warn("audiobook page:", tostring(page))
    end
    UIManager:show(ConfirmBox:new{
        text = T(_("Download the audiobook “%1” to this Kindle?"), summary.title or "")
            .. (size_kb and ("\n" .. string.format("%.0f MB", size_kb / 1024)) or ""),
        ok_text = _("Download & listen"),
        ok_callback = function()
            NetworkMgr:runWhenOnline(function()
                Audiobook.download(plugin, summary, function(b, err)
                    if b then Audiobook.open(plugin, b) else plugin:showError(err) end
                end)
            end)
        end,
    })
end

--- Downloaded audiobooks, for the Grimmory menu.
function Audiobook.downloaded(plugin)
    local list = {}
    for id, e in pairs(plugin.store.audiobooks or {}) do
        local b = Audiobook.load(plugin, id)
        if b then list[#list + 1] = { book = b, pos = e.pos_ms, updated = e.updated or 0 } end
    end
    table.sort(list, function(a, b) return a.updated > b.updated end)
    return list
end

--- Delete a downloaded audiobook from the Kindle (Grimmory keeps it and
--- the listening position).
function Audiobook.delete(plugin, book_id)
    local cur = Audiobook.current
    if cur and tostring(cur.book.id) == tostring(book_id) then cur:stop() end
    local dir = Audiobook.dir(plugin, book_id)
    pcall(Folder.removeStub, plugin, book_id)
    pcall(function() require("gzreader_recovery").stopConversions(dir) end)
    if lfs.attributes(dir, "mode") == "directory" then
        ffiutil.purgeDir(dir)
    end
    if plugin.store.audiobooks then
        plugin.store.audiobooks[book_id] = nil
        plugin.store.audiobooks[tonumber(book_id) or book_id] = nil
        plugin.store.audiobooks[tostring(book_id)] = nil
    end
    plugin:save()
    Log.info("audiobook deleted", book_id)
end

return Audiobook
