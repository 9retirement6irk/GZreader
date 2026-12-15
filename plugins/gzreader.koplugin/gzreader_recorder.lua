--[[--
Recording from a Kindle's microphone (the 2025 Kindle Scribes and the Scribe
Colorsoft have one; no Kindle before them does), for voice notes
(gzreader_voicenote.lua).

Nothing about how those Kindles expose their microphone is documented, so
this doesn't assume one way. It looks at what the Kindle has and makes a list
of ways to try (Recorder.candidates):

  * arecord, on each ALSA capture device (/proc/asound/pcm) and on "default";
  * GStreamer 1.0's alsasrc on the same devices;
  * any other audio source GStreamer has that isn't one of its standard ones
    (Amazon's own sink is "mixersink": a source of theirs would be found here).

Recorder.find tries them one after the other for a little over a second each
and keeps the first that gives sound (kept with the firmware's version, so
it's looked for once). A way that gives data which is all zeros is a line
with nothing on it, not a microphone (the Scribe Colorsoft has several such
capture devices; the owner's log, 2026-12-15): it's passed over while another
is left to try, and kept only when no way gives anything better. A recording
that comes out all zeros marks its way dead (Recorder.dead) and the next
recording looks again without it. A Kindle where none works has no microphone
as far as GZreader can tell, and the voice note button isn't offered.

A recording is 16 kHz, one channel, 16 bits: written raw by the recording
program, then given its WAV header here (a program stopped with a signal
doesn't always finish its own). The program is started when the user presses
Record and stopped at Stop, Cancel, sleep, or MAX_SECONDS: the microphone is
never open otherwise. Nothing is recorded anywhere but the file asked for,
and nothing about what was said is logged.

GZreader changes nothing on the Kindle to record: no mixer switches, no
system files (see the guide: never the root filesystem).
]]

local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")

local Recorder = {
    RATE = 16000,
    MAX_SECONDS = 600,     -- ten minutes (19 MB): Memos reads recordings up to 25 MiB
    TRIAL_SECONDS = 1.3,   -- how long each way is tried
    TRIAL_BYTES = 8000,    -- a quarter second of sound data: the way works
    SILENCE_PEAK = 120,    -- (of 32767) nothing louder than this in a whole recording: nothing was heard
    -- a quiet recording is made louder when it's kept (the Scribe Colorsoft's microphone records speech
    -- low; the owner, 2026-12-15): its loudest sample brought up to LOUD_TARGET, at most LOUD_MAX times
    LOUD_TARGET = 26000,
    LOUD_ENOUGH = 16000,   -- already this loud: left as it is
    LOUD_MAX = 24,
    -- GStreamer's own sources, which aren't a Kindle's microphone
    STANDARD_SOURCES = { alsasrc = true, audiotestsrc = true, filesrc = true, fdsrc = true, appsrc = true, fakesrc = true,
        multifilesrc = true, giosrc = true, giostreamsrc = true, souphttpsrc = true, udpsrc = true, tcpclientsrc = true,
        tcpserversrc = true, videotestsrc = true, interaudiosrc = true, intervideosrc = true, intersubsrc = true,
        dataurisrc = true, pushfilesrc = true,
        rtspsrc = true, rtpsrc = true, shmsrc = true, ximagesrc = true, v4l2src = true, dvbsrc = true, curlhttpsrc = true },
}

local function run(cmd)
    local p = io.popen(cmd .. " 2>/dev/null")
    if not p then return "" end
    local out = p:read("*a") or ""
    p:close()
    return out
end
Recorder.run = run

local function has(program) return run("which " .. program):match("%S") ~= nil end

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

--- The ALSA devices that record, from /proc/asound/pcm's text
--- ("00-01: … : capture 1" → { card = 0, device = 1 }).
function Recorder.captureDevices(text)
    local out = {}
    for line in tostring(text or ""):gmatch("[^\n]+") do
        local card, device = line:match("^(%d+)%-(%d+):")
        if card and line:find("capture", 1, true) then out[#out + 1] = { card = tonumber(card), device = tonumber(device) } end
    end
    return out
end

--- The audio sources GStreamer has that aren't its standard ones, from
--- `gst-inspect-1.0`'s list ("plugin:  element: description").
function Recorder.otherSources(text)
    local out, seen = {}, {}
    for line in tostring(text or ""):gmatch("[^\n]+") do
        local element, about = line:match("^[%w_%-]+:%s+([%w_%-]+):%s*(.*)$")
        if element and element:match("src$") and Recorder.STANDARD_SOURCES[element] == nil and not seen[element] then
            local words = (element .. " " .. about):lower()
            if words:find("audio", 1, true) or words:find("mic", 1, true) or words:find("mixer", 1, true) or words:find("record", 1, true)
                or words:find("capture", 1, true) or words:find("voice", 1, true) or words:find("pulse", 1, true) or words:find("oss", 1, true) then
                seen[element] = true
                out[#out + 1] = element
            end
        end
    end
    return out
end

--- The ways to try on this Kindle, best first: { { name, cmd } }, where `cmd`
--- is a shell command with %s where the file goes (raw 16 kHz mono S16LE).
--- `facts` (for tests): { arecord, gst (booleans), pcm, elements (texts) }.
function Recorder.candidates(facts)
    facts = facts or {
        arecord = has("arecord"),
        gst = has("gst-launch-1.0"),
        pcm = run("cat /proc/asound/pcm"),
    }
    if facts.gst and facts.elements == nil then facts.elements = run("gst-inspect-1.0") end
    local out = {}
    local devices = Recorder.captureDevices(facts.pcm)
    local caps = "audioconvert ! audioresample ! audio/x-raw,format=S16LE,rate=" .. Recorder.RATE .. ",channels=1 ! filesink location=%s"
    if facts.arecord then
        for _i, d in ipairs(devices) do
            out[#out + 1] = { name = string.format("arecord plughw:%d,%d", d.card, d.device),
                cmd = string.format("arecord -q -D plughw:%d,%d -t raw -f S16_LE -r %d -c 1 %%s", d.card, d.device, Recorder.RATE) }
        end
        if #devices > 0 then
            out[#out + 1] = { name = "arecord default", cmd = string.format("arecord -q -t raw -f S16_LE -r %d -c 1 %%s", Recorder.RATE) }
        end
    end
    if facts.gst then
        local elements = tostring(facts.elements or "")
        if elements:find("alsasrc", 1, true) then
            for _i, d in ipairs(devices) do
                out[#out + 1] = { name = string.format("gst alsasrc plughw:%d,%d", d.card, d.device),
                    cmd = string.format("gst-launch-1.0 -q alsasrc device=plughw:%d,%d ! ", d.card, d.device) .. caps }
            end
        end
        for _i, element in ipairs(Recorder.otherSources(elements)) do
            out[#out + 1] = { name = "gst " .. element, cmd = "gst-launch-1.0 -q " .. element .. " ! " .. caps }
        end
    end
    return out
end

---------------------------------------------------------------- the way that works, kept

--- What the kept answer depends on: the firmware.
function Recorder.key()
    local f = io.open("/etc/prettyversion.txt", "r")
    local v = f and f:read("*l") or ""
    if f then f:close() end
    return v
end

--- The way found before on this firmware: { name, cmd }; false: looked, none
--- works; nil: not looked yet.
--- (the kept answer's own version: one kept by an earlier way of looking is looked for again.
--- 2: a way that gives only zeros is no longer taken for the microphone.)
Recorder.KEPT_V = 2

function Recorder.kept()
    local k = G_reader_settings and G_reader_settings:readSetting("gzreader_mic")
    if type(k) ~= "table" or k.key ~= Recorder.key() or k.v ~= Recorder.KEPT_V then return nil end
    if k.none then return false end
    if type(k.cmd) == "string" and k.cmd:find("%s", 1, true) then return { name = tostring(k.name), cmd = k.cmd } end
    return nil
end

function Recorder.keep(route)
    if not G_reader_settings then return end
    local dead = Recorder.deadNames()
    local k = route and { key = Recorder.key(), name = route.name, cmd = route.cmd } or { key = Recorder.key(), none = true }
    k.v, k.dead = Recorder.KEPT_V, next(dead) and dead or nil
    G_reader_settings:saveSetting("gzreader_mic", k)
end

--- The ways that gave a recording of nothing but zeros on this firmware: { [name] = true }.
function Recorder.deadNames()
    local k = G_reader_settings and G_reader_settings:readSetting("gzreader_mic")
    if type(k) ~= "table" or k.key ~= Recorder.key() or k.v ~= Recorder.KEPT_V or type(k.dead) ~= "table" then return {} end
    local out = {}
    for name, on in pairs(k.dead) do if on then out[name] = true end end
    return out
end

--- A recording made with `route` was all zeros: that way isn't the microphone. It's not tried
--- again on this firmware, and the microphone is looked for again at the next recording.
function Recorder.dead(route)
    if not G_reader_settings or not route then return end
    local dead = Recorder.deadNames()
    dead[tostring(route.name)] = true
    G_reader_settings:saveSetting("gzreader_mic", { key = Recorder.key(), v = Recorder.KEPT_V, dead = dead, again = true })
    Recorder._maybe = nil
    Log.info("voice: microphone: nothing but zeros from", tostring(route.name), "; another way is looked for at the next recording")
end

--- Forget what was found (Settings: Look for the microphone again).
function Recorder.forget()
    if G_reader_settings then G_reader_settings:delSetting("gzreader_mic") end
end

--- Whether this device could have a microphone GZreader can try: a Kindle
--- with a pen or touch screen and something to record with. (Cheap: asked
--- when a note's bar is drawn. False once it was looked for and not found.)
function Recorder.maybe()
    if Recorder.forced ~= nil then return Recorder.forced end
    local kept = Recorder.kept()
    if kept then return true end
    if kept == false then return false end
    if Recorder._maybe == nil then
        local ok, Device = pcall(require, "device")
        Recorder._maybe = ok and Device:isKindle() and Device:isTouchDevice() and #Recorder.candidates() > 0 or false
    end
    return Recorder._maybe
end

---------------------------------------------------------------- the recording program

local function size(path) return lfs.attributes(path, "size") or 0 end

--- Starts `route` writing to `raw`. Returns the program's process id, or nil.
function Recorder.spawn(route, raw)
    os.remove(raw)
    local pidfile = raw .. ".pid"
    os.remove(pidfile)
    -- (in its own shell, its output thrown away: it keeps running when this returns)
    os.execute(string.format("(exec %s >/dev/null 2>&1 & echo $! > %s) >/dev/null 2>&1", string.format(route.cmd, quote(raw)), quote(pidfile)))
    local f = io.open(pidfile, "r")
    local pid = f and tonumber(f:read("*l") or "")
    if f then f:close() end
    os.remove(pidfile)
    return pid
end

--- Stops the recording program: asked to end, then made to.
function Recorder.kill(pid)
    if not pid then return end
    -- (TERM, not INT: a program started in the background has INT ignored)
    os.execute(string.format("kill -TERM %d >/dev/null 2>&1; i=0; while kill -0 %d 2>/dev/null && [ $i -lt 10 ]; do sleep 0.1; i=$((i+1)); done; kill -KILL %d >/dev/null 2>&1",
        pid, pid, pid))
end

--- The loudest sample (0 to 32767) in raw 16-bit sound `data`.
function Recorder.peak(data)
    local peak = 0
    for i = 1, #data - 1, 2 do
        local lo, hi = data:byte(i, i + 1)
        local v = lo + hi * 256
        if v >= 32768 then v = 65536 - v end
        if v > peak then peak = v end
    end
    return peak
end

--- The loudest sample in the last `seconds` of the raw file at `path` (the level shown while recording).
function Recorder.level(path, seconds)
    local f = io.open(path, "rb")
    if not f then return 0 end
    local want = math.floor((seconds or 0.25) * Recorder.RATE) * 2
    local total = f:seek("end") or 0
    local from = math.max(0, total - want)
    f:seek("set", from - from % 2)
    local data = f:read(want) or ""
    f:close()
    return Recorder.peak(data)
end

--- A WAV file's 44-byte header for `bytes` of 16 kHz mono 16-bit sound.
function Recorder.wavHeader(bytes)
    local function u32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256) end
    local function u16(n) return string.char(n % 256, math.floor(n / 256) % 256) end
    local rate = Recorder.RATE
    return "RIFF" .. u32(36 + bytes) .. "WAVE" .. "fmt " .. u32(16) .. u16(1) .. u16(1) .. u32(rate) .. u32(rate * 2) .. u16(2) .. u16(16)
        .. "data" .. u32(bytes)
end

--- How much louder a recording is made (pure): its loudest sample `peak` (of 32767) brought up to
--- Recorder.LOUD_TARGET, at most Recorder.LOUD_MAX times (a whisper's hiss isn't made a roar), and not
--- at all when it's loud enough already, or silent. 1: left as it is.
function Recorder.gain(peak)
    if not peak or peak < Recorder.SILENCE_PEAK or peak >= Recorder.LOUD_ENOUGH then return 1 end
    return math.min(Recorder.LOUD_MAX, Recorder.LOUD_TARGET / peak)
end

--- A piece of raw 16-bit sound made `gain` times louder (never past full scale).
function Recorder.louder(data, gain)
    local ffi = require("ffi")
    local n = math.floor(#data / 2)
    if n == 0 or gain == 1 then return data end
    local src = ffi.cast("const int16_t *", data)
    local out = ffi.new("int16_t[?]", n)
    for i = 0, n - 1 do
        local v = math.floor(src[i] * gain + 0.5)
        if v > 32767 then v = 32767 elseif v < -32767 then v = -32767 end
        out[i] = v
    end
    return ffi.string(out, n * 2) .. data:sub(n * 2 + 1)
end

--- The loudest sample of the whole raw file at `path` (every sample: a Scribe's microphone is quiet,
--- and how much louder to make it goes by this).
function Recorder.filePeak(path)
    local ffi = require("ffi")
    local f = io.open(path, "rb")
    if not f then return 0 end
    local peak = 0
    while true do
        local chunk = f:read(65536)
        if not chunk or #chunk < 2 then break end
        local p = ffi.cast("const int16_t *", chunk)
        for i = 0, math.floor(#chunk / 2) - 1 do
            local v = p[i]
            if v < 0 then v = -v end
            if v > peak then peak = v end
        end
    end
    f:close()
    return peak
end

--- The raw recording at `raw` made a WAV file at `wav` (the raw one removed), a quiet one made
--- louder on the way (Recorder.gain). Returns its seconds, its loudest sample as it was recorded,
--- and how many times louder it was made; or nil when there's nothing in it.
function Recorder.finish(raw, wav)
    local bytes = size(raw)
    bytes = bytes - bytes % 2
    if bytes < 2 then os.remove(raw); return nil end
    local peak = Recorder.filePeak(raw)
    local gain = Recorder.gain(peak)
    local src, dst = io.open(raw, "rb"), io.open(wav, "wb")
    if not src or not dst then
        if src then src:close() end
        if dst then dst:close() end
        os.remove(raw)
        return nil
    end
    dst:write(Recorder.wavHeader(bytes))
    local left = bytes
    while left > 0 do
        local chunk = src:read(math.min(65536, left))
        if not chunk or #chunk == 0 then break end
        dst:write(gain ~= 1 and Recorder.louder(chunk, gain) or chunk)
        left = left - #chunk
    end
    src:close()
    dst:close()
    os.remove(raw)
    return bytes / 2 / Recorder.RATE, peak, gain
end

---------------------------------------------------------------- as an MP3

-- A recording goes to Memos as an MP3: an eighth the size of the WAV (ten minutes: 2.4 MB, not
-- 19), so it uploads and transcribes sooner, and plays anywhere. GZreader's own encoder makes it
-- (bin/gzencode-armhf; source in tools/gzreader/gzencode): the Kindle has none. Where the encoder
-- isn't there or doesn't run, the recording stays a WAV.
Recorder.ENCODER = "bin/gzencode-armhf"
Recorder.MP3_KBPS = 32 -- (kbit/s: speech at 16 kHz, one channel)

local encoder_ready
--- The encoder's path (made runnable once); nil when it isn't in this copy of GZreader.
function Recorder.encoder()
    local path = Recorder.encoder_path
    if not path then
        local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]*$") or "."
        if not here:find("^/") then here = (lfs.currentdir() or ".") .. "/" .. here end
        path = here .. "/" .. Recorder.ENCODER
    end
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    if encoder_ready ~= path then
        encoder_ready = path
        os.execute("chmod 755 " .. quote(path) .. " >/dev/null 2>&1")
    end
    return path
end

--- The command making the WAV at `wav` (one of GZreader's: 44 bytes, then the sound) the MP3 at `mp3` (pure).
function Recorder.mp3Command(encoder, wav, mp3)
    return string.format("tail -c +45 %s | %s %d 1 %d > %s 2>/dev/null", quote(wav), quote(encoder), Recorder.RATE, Recorder.MP3_KBPS, quote(mp3))
end

--- Does `data` begin as an MP3 does (a frame: eleven set bits, layer 3)?
function Recorder.isMp3(data)
    local b1, b2 = (data or ""):byte(1, 2)
    return b1 == 0xFF and b2 ~= nil and b2 >= 0xE0 and math.floor(b2 / 2) % 4 == 1
end

--- The recording at `wav` made an MP3 beside it (the WAV removed). Returns the MP3's path; or nil,
--- the WAV left as it is, when there's no encoder here, it didn't run, or what it made isn't an
--- MP3 of about the right size.
function Recorder.toMp3(wav)
    local encoder = Recorder.encoder()
    if not encoder then return nil end
    local mp3 = wav:gsub("%.wav$", "") .. ".mp3"
    local cmd = Recorder.mp3Command(encoder, wav, mp3)
    if Recorder.exec then Recorder.exec(cmd) else os.execute(cmd) end
    local f = io.open(mp3, "rb")
    local head = f and f:read(4)
    if f then f:close() end
    local sound = size(wav) - 44
    local expected = sound / 2 / Recorder.RATE * Recorder.MP3_KBPS * 125
    local got = size(mp3)
    if not Recorder.isMp3(head) or sound <= 0 or got < expected * 0.8 or got > expected * 1.2 + 2000 then
        Log.warn("voice: the recording couldn't be made an MP3 (" .. got .. " bytes for " .. sound .. "); kept as a WAV")
        os.remove(mp3)
        return nil
    end
    os.remove(wav)
    return mp3
end

---------------------------------------------------------------- finding the way that works

--- Tries each way in turn (a little over a second each, on the screen's
--- thread between timers) and calls on_done(route or nil). The first that
--- gives sound is kept. A way that gives data which is all zeros (a capture
--- line with nothing on it) is passed over while there are others, and kept
--- when nothing better turns up. None at all: that's kept too, so it isn't
--- tried again on this firmware. Ways marked dead aren't tried. One search at
--- a time: a second call while one runs does nothing (its on_done isn't called).
function Recorder.find(on_done, opts)
    opts = opts or {}
    if Recorder.finding then return false end
    Recorder.finding = true
    local UIManager = require("ui/uimanager")
    local dead = Recorder.deadNames()
    local list = {}
    for _i, r in ipairs(opts.candidates or Recorder.candidates()) do if not dead[r.name] then list[#list + 1] = r end end
    local tmp = (opts.dir or "/tmp") .. "/gz-mic-trial.raw"
    local tried = {}
    local flat -- (the first way that gave only zeros)
    local function finish(route)
        os.remove(tmp)
        Recorder.finding = nil
        Recorder.keep(route)
        Recorder._maybe = nil
        -- (which ways were there and what each gave: no sound itself is kept or logged)
        Log.info("voice: microphone:", route and ("found, " .. route.name .. (route == flat and " (only zeros: nothing better)" or "")) or "no way to record found",
            "; tried:", table.concat(tried, " | "))
        if on_done then on_done(route) end
    end
    local function try(i)
        local route = list[i]
        if not route then return finish(flat) end
        local pid = Recorder.spawn(route, tmp)
        UIManager:scheduleIn(opts.trial or Recorder.TRIAL_SECONDS, function()
            Recorder.kill(pid)
            local got = size(tmp)
            if got < Recorder.TRIAL_BYTES then
                tried[#tried + 1] = route.name .. " " .. got .. " bytes"
                return try(i + 1)
            end
            local f = io.open(tmp, "rb")
            local peak = Recorder.peak(f and f:read("*a") or "")
            if f then f:close() end
            tried[#tried + 1] = route.name .. (peak > 0 and (" ok, loudest " .. peak) or " only zeros")
            if peak > 0 then return finish(route) end
            flat = flat or route
            return try(i + 1)
        end)
    end
    return try(1)
end

---------------------------------------------------------------- one recording

--- Starts recording to `wav` (made when it's stopped) with `route` (the kept
--- one by default). Returns the recording ({ raw, wav, pid, route }), or nil.
function Recorder.start(wav, route)
    route = route or Recorder.kept()
    if not route or Recorder.current then return nil end -- (one recording at a time: the microphone is one)
    local raw = wav .. ".raw"
    local pid = Recorder.spawn(route, raw)
    if not pid then return nil end
    Recorder.current = { raw = raw, wav = wav, pid = pid, route = route }
    return Recorder.current
end

--- Stops recording `rec`. Returns the WAV file's path, its seconds and its
--- loudest sample; or nil when nothing was recorded.
function Recorder.stop(rec)
    if not rec then return nil end
    if Recorder.current == rec then Recorder.current = nil end
    Recorder.kill(rec.pid)
    local seconds, peak, gain = Recorder.finish(rec.raw, rec.wav)
    if not seconds then return nil end
    return rec.wav, seconds, peak, gain
end

--- Stops recording `rec` and throws it away.
function Recorder.cancel(rec)
    if not rec then return end
    if Recorder.current == rec then Recorder.current = nil end
    Recorder.kill(rec.pid)
    os.remove(rec.raw)
    os.remove(rec.wav)
end

return Recorder
