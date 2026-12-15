--[[
Listening to a note's sound on the Kindle: a recording still on the note
being written (the editor's ♪ chip) or one attached to a saved note (the
note's attachments). A small player: its name, a bar you can tap or drag
along, back and on ten seconds, pause (gzreader_voiceplayer.lua draws it).

What plays, and how:
- WAV (plain 16-bit sound, what GZreader recorded before it made MP3s): the
  sound past the file's header, as it is, into the Kindle's sound output.
- MP3 (GZreader's recordings now; any MP3 attached in Memos): through the
  player the Kindle plays music with (gzreader_audioengine.lua: GZreader's
  decoder and Amazon's mixer on the Bluetooth Kindles, the Kindle's own
  decoder on the ones with a speaker).
- M4A (a phone's voice memo): made into AAC pieces (gzreader_mp4.lua, as
  audiobooks are) in one folder that holds the last M4A played, then the same
  player.
Other kinds (a browser's WebM/Opus recording) have no decoder on a Kindle.

Where: any Kindle that makes sound. The Bluetooth ones (Scribe, Paperwhite 5
and newer) need headphones or a speaker connected; the ones with a speaker or
a headphone socket (Kindle 2, DX, Keyboard, Touch) play MP3 and M4A once
Settings → Audio's test has found their player, and WAV without it.

Where it is in the sound is kept by the clock: started at a place, so many
seconds ago. Pausing stops the player's process (as the audiobook player
does); moving starts it again from the new place (a byte offset for WAV and
MP3, a piece and a frame for M4A).

One at a time, and not over music or an audiobook. Nothing of the sound is
logged: only that it played, what kind, and how long.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")

local Play = { PID_FILE = "/tmp/gzreader-voiceplay.pid", LOG_FILE = "/tmp/gzreader-voiceplay.log", STEP = 10 }

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function u16(s, i) return s:byte(i) + s:byte(i + 1) * 256 end
local function u32(s, i) return u16(s, i) + u16(s, i + 2) * 65536 end
local function Engine() return require("gzreader_audioengine") end

---------------------------------------------------------------- what kind of file

--- What a WAV file's first bytes say (pure): { rate, channels, offset (where the sound starts),
--- bytes (of sound), seconds } for plain 16-bit sound; nil and why for anything else.
function Play.wavInfo(head, file_size)
    if type(head) ~= "string" or #head < 44 or head:sub(1, 4) ~= "RIFF" or head:sub(9, 12) ~= "WAVE" then return nil, "not_wav" end
    local at, fmt = 13, nil
    while at + 7 <= #head do
        local id, size = head:sub(at, at + 3), u32(head, at + 4)
        if id == "fmt " and at + 8 + 16 <= #head + 1 then
            fmt = { format = u16(head, at + 8), channels = u16(head, at + 10), rate = u32(head, at + 12), bits = u16(head, at + 22) }
        elseif id == "data" then
            if not fmt then return nil, "not_wav" end
            if fmt.format ~= 1 or fmt.bits ~= 16 or fmt.channels < 1 or fmt.channels > 2 or fmt.rate < 8000 or fmt.rate > 48000 then return nil, "not_plain" end
            local offset = at + 8 - 1
            local bytes = size
            if file_size and (bytes == 0 or bytes > file_size - offset) then bytes = file_size - offset end
            return { rate = fmt.rate, channels = fmt.channels, offset = offset, bytes = bytes, seconds = bytes / (fmt.rate * fmt.channels * 2) }
        end
        at = at + 8 + size + size % 2
    end
    return nil, "not_wav"
end

local MP3_KBPS = {
    [1] = { 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320 }, -- MPEG-1 layer 3
    [2] = { 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160 },     -- MPEG-2 and 2.5 layer 3
}

--- What an MP3's first bytes say (pure): { kbps, offset (past an ID3 tag), seconds } from its first
--- frame, taking the whole file to be at that bit rate (true of GZreader's own; near enough for a
--- bar on others). nil when no frame is found.
function Play.mp3Info(head, file_size)
    if type(head) ~= "string" or #head < 10 then return nil end
    local at = 1
    if head:sub(1, 3) == "ID3" then
        local b = { head:byte(7, 10) }
        at = 11 + b[1] * 2097152 + b[2] * 16384 + b[3] * 128 + b[4]
    end
    local offset = at - 1
    for i = at, math.min(#head - 3, at + 2048) do
        local b1, b2, b3 = head:byte(i, i + 2)
        -- (a frame: eleven set bits, layer 3, a bit rate and a sample rate that exist)
        if b1 == 0xFF and b2 >= 0xE0 and math.floor(b2 / 2) % 4 == 1 then
            local version = math.floor(b2 / 8) % 4 -- 3: MPEG-1, 2: MPEG-2, 0: MPEG-2.5
            local kbps = MP3_KBPS[version == 3 and 1 or 2][math.floor(b3 / 16)]
            if version ~= 1 and kbps and math.floor(b3 / 4) % 4 ~= 3 then
                local bytes = math.max(0, (file_size or #head) - (i - 1))
                return { kbps = kbps, offset = i - 1, seconds = bytes * 8 / (kbps * 1000) }
            end
        end
    end
    -- (a tag longer than what was read: the frames weren't seen; nothing to go by)
    if offset >= #head then return nil, "tag" end
    return nil
end

--- What kind of sound file this is, by how it begins (pure): "wav", "mp3", "m4a"; nil for another.
function Play.kindOf(head, name)
    head = type(head) == "string" and head or ""
    if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WAVE" then return "wav" end
    if head:sub(5, 8) == "ftyp" then return "m4a" end
    if head:sub(1, 3) == "ID3" then return "mp3" end
    local b1, b2 = head:byte(1, 2)
    if b1 == 0xFF and b2 and b2 >= 0xE0 and math.floor(b2 / 2) % 4 == 1 then return "mp3" end
    local ext = tostring(name or ""):lower():match("%.(%w+)$")
    if ext == "mp3" then return "mp3" end
    if ext == "m4a" or ext == "mp4" or ext == "m4b" then return "m4a" end
    return nil
end

---------------------------------------------------------------- the command that plays it

--- Raw sound from `offset` bytes into the file, into this Kindle's sound output (pure but for
--- which Kindle it is): Amazon's mixer on the Bluetooth ones, ALSA through GStreamer 0.10 on the others.
function Play.rawCommand(path, offset, rate, channels, bluetooth)
    local feed = string.format("tail -c +%d %s", offset + 1, quote(path))
    if bluetooth then
        return string.format("%s | gst-launch-1.0 -q fdsrc fd=0 ! rawaudioparse use-sink-caps=false format=pcm pcm-format=s16le"
            .. " sample-rate=%d num-channels=%d ! audioconvert ! audioresample ! mixersink", feed, rate, channels)
    end
    return string.format("%s | gst-launch-0.10 fdsrc ! audio/x-raw-int,rate=%d,channels=%d,width=16,depth=16,signed=true,endianness=1234"
        .. " ! audioconvert ! audioresample ! alsasink", feed, rate, channels)
end

--- The folder the last M4A played is kept in as AAC pieces (one sound's worth at a time: the
--- next M4A replaces it, so it never grows).
function Play.piecesDir()
    return Play.pieces_dir or (require("datastorage"):getDataDir() .. "/cache/gzreader_voiceplay")
end

--- The M4A at `path` as AAC pieces (made now unless they are this file's already): the folder,
--- { starts, durationMs }; or nil and why.
function Play.pieces(path)
    local lfs = require("libs/libkoreader-lfs")
    local dir = Play.piecesDir()
    local a = lfs.attributes(path) or {}
    local of = string.format("%s|%s|%s", path, tostring(a.size), tostring(a.modification))
    local f = io.open(dir .. "/of.txt", "rb")
    local was = f and f:read("*a")
    if f then f:close() end
    if was == of then
        f = io.open(dir .. "/index.json", "rb")
        if f then
            local ok, idx = pcall(require("gzreader_json").decode, f:read("*a"))
            f:close()
            if ok and type(idx) == "table" and type(idx.starts) == "table" and tonumber(idx.durationMs) then return dir, idx end
        end
    end
    lfs.mkdir(dir:match("^(.*)/[^/]+$") or ".")
    lfs.mkdir(dir)
    for name in lfs.dir(dir) do
        if name == "of.txt" or name == "index.json" or name:match("^c%d+%.aac$") then os.remove(dir .. "/" .. name) end
    end
    local Mp4 = require("gzreader_mp4")
    local res, err = Mp4.convert(path, dir)
    if not res then
        Log.warn("voice: an M4A couldn't be made ready:", tostring(err))
        return nil, "not_aac"
    end
    local out = io.open(dir .. "/index.json", "wb")
    if out then out:write(Mp4.indexJson(res)); out:close() end
    out = io.open(dir .. "/of.txt", "wb")
    if out then out:write(of); out:close() end
    return dir, res
end

--- Everything needed to play the file at `path`: { kind, seconds, command = function(at_seconds)
--- -> shell command, the place it really starts at } or nil and why ("missing", "unknown",
--- "not_plain", "no_player", "not_aac").
function Play.source(path, name)
    local f = io.open(path, "rb")
    if not f then return nil, "missing" end
    local head = f:read(8192) or ""
    local size = f:seek("end")
    f:close()
    local kind = Play.kindOf(head, name or path)
    local E = Engine()
    if kind == "wav" then
        local info, why = Play.wavInfo(head, size)
        if not info then return nil, why == "not_plain" and "not_plain" or "unknown" end
        local frame = 2 * info.channels
        return { kind = kind, seconds = info.seconds, command = function(at)
            local frames = math.max(0, math.floor((at or 0) * info.rate))
            if frames * frame >= info.bytes then frames = 0 end
            return Play.rawCommand(path, info.offset + frames * frame, info.rate, info.channels, E.bluetooth()), frames / info.rate
        end }
    elseif kind == "mp3" then
        local info = Play.mp3Info(head, size)
        local p = E.chosen("mp3")
        if not p then return nil, "no_player" end
        local seconds = info and info.seconds or 0
        return { kind = kind, seconds = seconds, command = function(at)
            local cmd, started_ms = E.command(p, { kind = "file", path = path, offset_ms = math.floor((at or 0) * 1000), size = size, duration_ms = math.floor(seconds * 1000) })
            return cmd, (started_ms or 0) / 1000
        end }
    elseif kind == "m4a" then
        local p = E.chosen("aac")
        if not p then return nil, "no_player" end
        local dir, idx = Play.pieces(path)
        if not dir then return nil, idx end
        return { kind = kind, seconds = (tonumber(idx.durationMs) or 0) / 1000, command = function(at)
            local cmd, started_ms = E.command(p, { kind = "chunks", dir = dir, starts = idx.starts, offset_ms = math.floor((at or 0) * 1000) })
            return cmd, (started_ms or 0) / 1000
        end }
    end
    return nil, "unknown"
end

--- Why it can't be played now, said; nil when it can. (`src`, `why`: Play.source's answer.)
function Play.refusal(src, why)
    local E = Engine()
    local Touch = require("gzreader_touch")
    if not (E.bluetooth() or Touch.audio()) then return _("This Kindle makes no sound, so it can't play a recording. Memos plays it in a browser.") end
    if not src then
        if why == "missing" then return _("The recording isn't on this Kindle.") end
        if why == "no_player" then
            return _("This Kindle hasn't found its music player yet. Run Settings → Audio → Test audiobook playback once, then play the recording.")
        end
        return _("This kind of sound file can't be played on the Kindle (it plays WAV, MP3 and M4A). Memos plays it in a browser.")
    end
    if E.active() then return _("Something is playing. Stop the music or the audiobook first, then play the recording.") end
    if E.bluetooth() then
        local ok, TTS = pcall(require, "gzreader_tts")
        if ok and TTS.bluetoothAudio() == false then return _("Connect Bluetooth headphones or a speaker first: this Kindle has no speaker of its own.") end
    end
    return nil
end

---------------------------------------------------------------- playing

local function run(cmd)
    if Play.exec then return Play.exec(cmd) end
    return os.execute(cmd)
end

local function alive(pid)
    if Play.alive then return Play.alive(pid) end
    local f = pid and io.open("/proc/" .. pid .. "/stat", "rb")
    if not f then return false end
    local st = f:read("*l") or ""
    f:close()
    return not st:match("^%d+ %b() Z")
end

function Play.clock() return require("ui/time").to_s(require("ui/time").now()) end

--- The player's process number (the last program of the pipe: the one that makes the sound).
function Play.pid()
    local f = io.open(Play.PID_FILE, "rb")
    local pid = f and tonumber((f:read("*a") or ""):match("%d+"))
    if f then f:close() end
    return pid
end

local function signal(sig)
    local pid = Play.pid()
    if pid and pid > 1 then run(string.format("kill -%s %d >/dev/null 2>&1", sig, pid)) end
end

local function launch(cur, at)
    signal("CONT"); signal("TERM")
    os.remove(Play.PID_FILE)
    local cmd, started = cur.src.command(at)
    pcall(Engine().applyVolume)
    run(string.format("(%s > %s 2>&1 & echo $! > %s) >/dev/null 2>&1", cmd, quote(Play.LOG_FILE), quote(Play.PID_FILE)))
    cur.at0, cur.began, cur.paused = started or at or 0, Play.clock(), nil
end

--- Where it is in the sound, in seconds.
function Play.position()
    local cur = Play.current
    if not cur then return 0 end
    if cur.paused then return cur.paused end
    return math.max(0, math.min(cur.seconds, cur.at0 + Play.clock() - cur.began))
end

function Play.paused() return Play.current ~= nil and Play.current.paused ~= nil end

--- Pause, or go on from where it stopped.
function Play.toggle()
    local cur = Play.current
    if not cur then return end
    if cur.paused then
        -- (at the end: from the start again)
        if cur.paused >= cur.seconds - 0.3 then return Play.seek(0) end
        cur.at0, cur.began, cur.paused = cur.paused, Play.clock(), nil
        signal("CONT")
    else
        cur.paused = Play.position()
        signal("STOP")
    end
end

--- To `to` seconds into the sound (playing from there; kept within it).
function Play.seek(to)
    local cur = Play.current
    if not cur then return end
    to = math.max(0, math.min(tonumber(to) or 0, math.max(0, cur.seconds - 0.5)))
    launch(cur, to)
end

--- Back or on by `by` seconds.
function Play.step(by) return Play.seek(Play.position() + by) end

--- Is the sound over (its time is up, or its player has gone)?
function Play.over()
    local cur = Play.current
    if not cur or cur.paused then return false end
    local gone = Play.clock() - cur.began
    if cur.seconds > 0 and cur.at0 + gone >= cur.seconds + 1.5 then return true end
    local pid = Play.pid()
    return gone >= 2 and (not pid or not alive(pid))
end

--- Stops and puts the player away.
function Play.stop()
    local cur = Play.current
    if not cur then return end
    Play.current = nil
    if cur.tick then UIManager:unschedule(cur.tick) end
    signal("CONT"); signal("TERM")
    os.remove(Play.PID_FILE)
    if cur.window then UIManager:close(cur.window) end
    Log.info("voice: playback ended at", string.format("%.0f of %.0f s", cur.paused or math.min(cur.seconds, cur.at0 + Play.clock() - cur.began), cur.seconds))
    if cur.on_end then cur.on_end() end
end

--- The player's window (tests put a stand-in here).
function Play.makeWindow(o) return require("gzreader_voiceplayer"):new(o) end

--- Plays the sound file at `path`, with its player. Says why when it can't.
--- opts: title (what it's called), name (the file's name, for its kind), on_end.
function Play.play(path, opts)
    opts = opts or {}
    local InfoMessage = require("ui/widget/infomessage")
    local src, why = Play.source(path, opts.name or opts.title)
    local no = Play.refusal(src, why)
    if no then
        UIManager:show(InfoMessage:new{ text = no, timeout = 7 })
        return false
    end
    Play.stop()
    local cur = { src = src, seconds = src.seconds, on_end = opts.on_end, title = opts.title or _("Voice note") }
    Play.current = cur
    launch(cur, 0)
    cur.window = Play.makeWindow({ title = cur.title, play = Play })
    UIManager:show(cur.window)
    cur.tick = function()
        if Play.current ~= cur then return end
        if Play.over() then
            -- (the end: it stays, paused at its end, to hear again or close)
            signal("TERM")
            cur.paused = cur.seconds
        end
        if cur.window.update then cur.window:update() end
        UIManager:scheduleIn(1, cur.tick)
    end
    UIManager:scheduleIn(1, cur.tick)
    Log.info("voice: playing a recording:", src.kind, string.format("%.0f s", src.seconds))
    return true
end

return Play
