--[[
Listening back to a voice note on the Kindle: a recording still on the note
being written (the editor's ♪ chip) or one attached to a saved note (the
note's attachments).

What it plays: WAV files of plain 16-bit sound, which is what GZreader's
recorder writes (gzreader_recorder.lua). The sound is handed to the Kindle
as it is, with no decoder, the way the Bluetooth Kindles play everything
else (gzreader_audioengine.lua): past the file's header, into GStreamer's
rawaudioparse and Amazon's mixersink, out over Bluetooth. So it needs a
Kindle with Bluetooth audio and a speaker or headphones connected; the
Kindles with a microphone are among those. Other sound files (a phone's
recording attached in Memos' web app) aren't played here.

One at a time, and not over music or an audiobook: those are stopped by
you first. Nothing of the sound is logged: only that it played, and how long.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Play = { PID_FILE = "/tmp/gzreader-voiceplay.pid" }

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function u16(s, i) return s:byte(i) + s:byte(i + 1) * 256 end
local function u32(s, i) return u16(s, i) + u16(s, i + 2) * 65536 end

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

--- The same, of the file at `path`.
function Play.info(path)
    local f = io.open(path, "rb")
    if not f then return nil, "missing" end
    local head = f:read(4096) or ""
    local size = f:seek("end")
    f:close()
    return Play.wavInfo(head, size)
end

--- The command that plays it on a Bluetooth Kindle (pure): the sound after the header into the
--- mixer. The player writes its own process number to `pid_file` as it starts (the shell that
--- becomes it), so stopping it is one signal to one process; the reader before it ends with it.
function Play.command(path, info, pid_file)
    local player = string.format("gst-launch-1.0 -q fdsrc fd=0 ! rawaudioparse use-sink-caps=false format=pcm pcm-format=s16le"
        .. " sample-rate=%d num-channels=%d ! audioconvert ! audioresample ! mixersink", info.rate, info.channels)
    return string.format("tail -c +%d %s | sh -c %s", info.offset + 1, quote(path), quote("echo $$ > " .. quote(pid_file) .. "; exec " .. player))
end

--- The player's process number, once it has written it.
function Play.pid()
    local f = io.open(Play.PID_FILE, "rb")
    local pid = f and tonumber((f:read("*a") or ""):match("%d+"))
    if f then f:close() end
    return pid
end

--- Why it can't be played now, said; nil when it can. (`info`, `why`: Play.info's answer.)
function Play.refusal(info, why)
    if not info then
        if why == "missing" then return _("The recording isn't on this Kindle.") end
        return _("This sound file can't be played on the Kindle: only voice notes recorded on a Kindle can. Memos plays it in a browser.")
    end
    local Engine = require("gzreader_audioengine")
    if not Engine.bluetooth() then return _("This Kindle has no way to play a voice note. Memos plays it in a browser.") end
    if Engine.active() then return _("Something is playing. Stop the music or the audiobook first, then play the voice note.") end
    local ok, TTS = pcall(require, "gzreader_tts")
    if ok and TTS.bluetoothAudio() == false then return _("Connect Bluetooth headphones or a speaker first: the Kindle has no speaker of its own.") end
    return nil
end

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

--- Stops what's playing (if anything).
function Play.stop()
    local cur = Play.current
    if not cur then return end
    Play.current = nil
    UIManager:unschedule(cur.tick)
    local pid = Play.pid()
    if pid and pid > 1 then run(string.format("kill -TERM %d >/dev/null 2>&1", pid)) end
    os.remove(Play.PID_FILE)
    if cur.dialog then UIManager:close(cur.dialog) end
    Log.info("voice: playback stopped after", string.format("%.0f s", Play.clock() - cur.began))
    if cur.on_end then cur.on_end() end
end

function Play.clock() return require("ui/time").to_s(require("ui/time").now()) end

--- Plays the recording at `path`, with a small window: its clock, and Stop. Says why when it can't.
--- opts: title (what it's called), on_end.
function Play.play(path, opts)
    opts = opts or {}
    local InfoMessage = require("ui/widget/infomessage")
    local info, why = Play.info(path)
    local no = Play.refusal(info, why)
    if no then
        UIManager:show(InfoMessage:new{ text = no, timeout = 6 })
        return false
    end
    Play.stop()
    local Voice = require("gzreader_voicenote")
    pcall(require("gzreader_audioengine").applyVolume)
    os.remove(Play.PID_FILE)
    run(string.format("(%s >/dev/null 2>&1 &) >/dev/null 2>&1", Play.command(path, info, Play.PID_FILE)))
    local cur = { began = Play.clock(), seconds = info.seconds, on_end = opts.on_end }
    Play.current = cur
    local function title()
        local at = math.min(info.seconds, Play.clock() - cur.began)
        return T(_("\u{266A} %1\n%2 of %3"), opts.title or _("Voice note"), Voice.clock(at), Voice.clock(info.seconds))
    end
    local ButtonDialog = require("ui/widget/buttondialog")
    cur.dialog = ButtonDialog:new{ title = title(), title_align = "center", dismissable = false, modal = true,
        buttons = { { { text = _("Stop"), callback = function() Play.stop() end } } } }
    UIManager:show(cur.dialog)
    cur.tick = function()
        if Play.current ~= cur then return end
        -- (over: the player has gone, or its time is well up)
        local gone = Play.clock() - cur.began
        local pid = Play.pid()
        if gone >= info.seconds + 3 or (gone >= 2 and (not pid or not alive(pid))) then return Play.stop() end
        if cur.dialog.setTitle then cur.dialog:setTitle(title()) end
        UIManager:scheduleIn(1, cur.tick)
    end
    UIManager:scheduleIn(1, cur.tick)
    Log.info("voice: playing a recording,", string.format("%.0f s, %d Hz", info.seconds, info.rate))
    return true
end

return Play
