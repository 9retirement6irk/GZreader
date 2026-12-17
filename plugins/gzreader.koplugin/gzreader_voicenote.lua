--[[--
Voice notes: record with the Kindle's microphone while writing or drawing a
note, as the Memos fork's Record audio does in its editor. The recording goes
with the note as an attachment ("voice-note-<date>-<time>.mp3"; the fork names
its own that way, as a .wav), and Memos' AI transcription (POST /api/ai:transcribe: the
transcription provider its administrator set up) turns it into text that is
added to the note, as the fork's Transcribe does (lib/transcript.ts: at the
note's end, before a last line of tags).

Only Kindles with a microphone GZreader found a way to record from
(gzreader_recorder.lua: the 2025 Kindle Scribes and Scribe Colorsoft have
one) are offered it.

    Voice.available(plugin)                     whether to offer the button
    Voice.record(plugin, { on_done = function(file) end })
        starts recording, with a bubble at the top of the screen (a clock, a level) that the
        note stays in use under; tap to stop and keep, hold for options (gzreader_voicebubble.lua);
        file = { path, filename, type = "audio/mpeg" (or "audio/wav" where the MP3 couldn't be made), seconds, voice = true }
    Voice.transcribe(plugin, file, on_text)     asks Memos; on_text(text) with what it heard, or (nil, why)
    Voice.appendTranscript(content, text)       the note's text with the transcript added

The recording is sent to your own Memos only (as its attachment, and to its
transcription). Memos passes it to the transcription provider set up there.
Nothing of what was said is logged.
]]

local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local Log = require("gzreader_log")
local Recorder = require("gzreader_recorder")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template
local _ = require("gettext")

local Voice = {
    LEVEL_STEPS = 12,          -- the level's bar, in blocks
    TRANSCRIBE_TIMEOUT = 330,  -- seconds: the upload and Memos' wait for its provider
}

local function prefs(plugin) return require("gzreader_notes").prefs(plugin) end

--- Settings → Notes → Voice notes: whether a recording is transcribed by itself (on unless turned off).
function Voice.transcribes(plugin) return prefs(plugin).voice_transcribe ~= false end

--- Whether the recording stays with the note once it was transcribed (on unless turned off).
function Voice.keepsRecording(plugin) return prefs(plugin).voice_keep ~= false end

--- Whether to offer the voice note button: a Kindle that may have a
--- microphone (or has one that was found). Not over USB sync (no Memos to send it to).
function Voice.available(plugin)
    if plugin == nil or require("gzreader_net").usb then return false end
    return Recorder.maybe() and true or false
end

--- "0:07", "12:40".
function Voice.clock(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

--- The level as a bar of blocks: `peak` (0 to 32767) on a scale that shows quiet speech too
--- (`steps` blocks: 12, or fewer for the bubble; the whole scale is 48 dB either way).
function Voice.bar(peak, steps)
    steps = steps or Voice.LEVEL_STEPS
    local full = 0
    if peak and peak > 0 then
        -- (by loudness as it's heard: with 12 blocks each is about 4 dB, the top one is full scale)
        local db = 20 * math.log(peak / 32767) / math.log(10)
        full = math.max(0, math.min(steps, math.floor(steps + db / (48 / steps) + 0.5)))
    end
    return string.rep("\u{25AE}", full) .. string.rep("\u{25AF}", steps - full)
end

---------------------------------------------------------------- the bubble

Voice.BUBBLE_STEPS = 6

--- The bubble's widget (tests put a stand-in here).
function Voice.makeBubble(o) return require("gzreader_voicebubble"):new(o) end

--- What the bubble says now: a recording's clock and level; else that Memos is transcribing; nil: nothing going on.
function Voice.bubbleText()
    local r = Voice.recording
    if r then return T(_("\u{25CF} %1  %2"), Voice.clock(r.elapsed()), Voice.bar(Recorder.level(r.rec.raw, 0.3), Voice.BUBBLE_STEPS)) end
    local n = #Voice.transcribing
    if n > 0 then return n == 1 and T(_("Transcribing (%1)…"), Voice.clock(Voice.transcribing[1].seconds)) or T(_("Transcribing %1 recordings…"), n) end
    return nil
end

--- The bubble shown, changed or put away, as things stand.
function Voice.showBubble()
    local text = Voice.bubbleText()
    if not text then
        if Voice.bubble then UIManager:close(Voice.bubble); Voice.bubble = nil end
        return nil
    end
    if not Voice.bubble then
        Voice.bubble = Voice.makeBubble({ text = text, on_tap = Voice.tapped })
        UIManager:show(Voice.bubble)
    else
        Voice.bubble:set(text)
    end
    return Voice.bubble
end

--- A tap stops immediately. Hold the bubble for the discard option.
function Voice.tapped(held)
    if Voice.recording and not held then return Voice.recording.stop(true) end
    local dialog
    local function row(text, fn) return { { text = text, callback = function() UIManager:close(dialog); if fn then fn() end end } } end
    local r = Voice.recording
    local buttons, title
    if r then
        title = Voice.recordingTitle(r.elapsed())
        buttons = { row(_("Stop and keep"), function() r.stop(true) end), row(_("Cancel the recording"), function() r.stop(false) end), row(_("Keep recording")) }
    elseif #Voice.transcribing > 0 then
        title = _("Memos is turning the recording into text. You can go on with the note meanwhile.")
        buttons = { row(_("Skip (keep the recording only)"), function()
            local jobs = Voice.transcribing
            Voice.transcribing = {}
            for _i, job in ipairs(jobs) do job.skip() end
            Voice.showBubble()
        end), row(_("Keep waiting")) }
    else
        return nil
    end
    -- (`modal`: over the bubble and the keyboard, which are; an ordinary window would open under them)
    dialog = ButtonDialog:new{ title = title, title_align = "center", buttons = buttons, modal = true }
    -- (a recording's window: its time goes on each second with the bubble's, Voice.second)
    if r then
        Voice.dialog = dialog
        local close = dialog.onCloseWidget
        dialog.onCloseWidget = function(d, ...)
            if Voice.dialog == d then Voice.dialog = nil end
            if close then return close(d, ...) end
        end
    end
    UIManager:show(dialog)
    return dialog
end

--- The recording window's title at `seconds`.
function Voice.recordingTitle(seconds) return T(_("Recording  %1"), Voice.clock(seconds)) end

--- How long until a recording `elapsed` seconds long shows its next second (so the clock
--- steps on the second, whatever a tick took: a tick a little late doesn't push the rest back).
function Voice.untilNextSecond(elapsed)
    elapsed = math.max(0, tonumber(elapsed) or 0)
    local wait = math.floor(elapsed) + 1 - elapsed
    return math.max(0.01, wait)
end

--- A second of the recording gone by: the bubble's time, and the recording window's when it's open.
function Voice.second()
    Voice.showBubble()
    local r, d = Voice.recording, Voice.dialog
    if r and d and type(d.setTitle) == "function" then
        local title = Voice.recordingTitle(r.elapsed())
        if d.title ~= title then pcall(d.setTitle, d, title) end
    end
end

--- The recordings Memos is transcribing now: { { seconds, skip } }.
Voice.transcribing = {}

--- A new recording's name, as the Memos fork names its own: voice-note-20261213-105432.wav.
function Voice.filename(now) return os.date("voice-note-%Y%m%d-%H%M%S.wav", now) end

--- Where recordings wait until their note is sent.
function Voice.dir()
    local dir = require("gzreader_places").notes("voice", require("datastorage"):getSettingsDir() .. "/gzreader-voice")
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    return dir
end

local TAG_LINE = "^#%S+$"
local function isTagLine(line)
    line = line:gsub("^%s+", ""):gsub("%s+$", "")
    if line == "" then return false end
    for word in line:gmatch("%S+") do if not word:match(TAG_LINE) then return false end end
    return true
end

--- A note's text with a recording's transcript added at its end, after a
--- blank line. When the note ends with a line of tags (as a journal entry
--- does), the transcript goes before it, so the tags stay the last line.
--- (The same as the Memos fork's appendTranscript, web/src/lib/transcript.ts.)
function Voice.appendTranscript(content, transcript)
    content = content or ""
    local text = tostring(transcript or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local kept = content:gsub("%s+$", "")
    if text == "" then return content end
    if kept == "" then return text .. "\n" end
    local lines = {}
    for line in (kept .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    local last = lines[#lines]
    if isTagLine(last) and (#lines == 1 or lines[#lines - 1]:match("^%s*$")) then
        local before = table.concat(lines, "\n", 1, #lines - 1):gsub("%s+$", "")
        last = last:gsub("^%s+", ""):gsub("%s+$", "")
        return (before ~= "" and (before .. "\n\n") or "") .. text .. "\n\n" .. last .. "\n"
    end
    return kept .. "\n\n" .. text .. "\n"
end

local function info(text, timeout) UIManager:show(InfoMessage:new{ text = text, timeout = timeout or 5 }) end

--- Why a transcription didn't come, in words.
function Voice.why(err)
    if err == "not_configured" then return _("Your Memos has no transcription set up (its administrator sets it under AI in Memos' settings), so the recording wasn't turned into text. It's attached to the note.") end
    if err == "too_big" then return _("The recording is too long for Memos to transcribe. It's attached to the note.") end
    if err == "busy" then return _("Memos is transcribing too much right now. The recording is attached to the note: Memos can transcribe it from there later.") end
    if err == "no_speech" then return _("No speech was heard in the recording. It's attached to the note.") end
    if err == "unauthorized" then return _("Memos didn't accept this Kindle's sign-in, so the recording wasn't transcribed. It's attached to the note.") end
    if err == "no_such" then return _("Your Memos has no transcription (it comes with the Memos fork). The recording is attached to the note.") end
    return _("Memos couldn't be reached to transcribe the recording. It's attached to the note: Memos can transcribe it from there later.")
end

--- Starts a recording, with its bubble (the note under it stays in use). opts.on_done(file) when a recording was kept;
--- opts.on_cancel() otherwise. The microphone is looked for first when it
--- hasn't been (a few seconds, once).
function Voice.record(plugin, opts)
    opts = opts or {}
    local function cancelled() if opts.on_cancel then opts.on_cancel() end end
    -- (one at a time: a second press while the microphone is looked for does nothing.
    -- Two searches once ran into each other: the second found the microphone busy with the first's
    -- recording and kept a line with nothing on it instead.)
    -- A second microphone press stops and keeps the current recording.
    if Voice.recording then Voice.tapped(); return cancelled() end
    if Recorder.finding or Recorder.current then return cancelled() end
    local route = Recorder.kept()
    if route == nil then
        local busy = InfoMessage:new{ text = _("Looking for the microphone… (up to half a minute, once)"), timeout = 0 }
        UIManager:show(busy)
        return Recorder.find(function(found)
            UIManager:close(busy)
            if not found then
                info(_("GZreader found no way to record on this Kindle, so voice notes are off. If it has a microphone (the 2025 Kindle Scribes do), send a debug report from Settings → Privacy and diagnostics: it lists what the Kindle has to record with."), 12)
                return cancelled()
            end
            return Voice.record(plugin, opts)
        end)
    end
    if not route then return cancelled() end

    local path = Voice.dir() .. "/" .. Voice.filename()
    local rec = Recorder.start(path, route)
    if not rec then
        info(_("The recording couldn't be started."))
        return cancelled()
    end
    local time = require("ui/time")
    local began = time.now()
    local tick, done
    local function elapsed() return time.to_s(time.now() - began) end
    local function leave()
        done = true
        UIManager:unschedule(tick)
        Voice.recording = nil
        if Voice.dialog then UIManager:close(Voice.dialog); Voice.dialog = nil end
        Voice.showBubble()
    end
    local function stop(keep)
        if done then return end
        leave()
        if not keep then
            Recorder.cancel(rec)
            Log.info("voice: a recording cancelled")
            return cancelled()
        end
        local wav, seconds, peak, gain = Recorder.stop(rec)
        if not wav then
            Log.warn("voice: nothing was recorded (" .. route.name .. ")")
            info(_("Nothing was recorded. If this keeps happening, send a debug report from Settings → Privacy and diagnostics."), 8)
            return cancelled()
        end
        Log.info("voice: recorded", string.format("%.0f s, loudest %d of 32767%s", seconds, peak,
            gain and gain ~= 1 and string.format(", made %.1f times louder", gain) or ""))
        if peak == 0 then
            -- (all zeros: this way has nothing on it; another is looked for next time)
            os.remove(wav)
            Recorder.dead(route)
            info(_("Nothing at all came from the microphone that way, so the recording wasn't kept. Record again: GZreader will look for another way to the microphone. If it finds none, send a debug report from Settings → Privacy and diagnostics."), 12)
            return cancelled()
        end
        if peak < Recorder.SILENCE_PEAK then
            os.remove(wav)
            info(_("No sound was picked up, so the recording wasn't kept. Speak towards the Kindle, a hand's length away. If it's always silent, send a debug report from Settings → Privacy and diagnostics."), 10)
            return cancelled()
        end
        -- (an MP3 from here on, where GZreader's encoder runs: an eighth the size to send and keep)
        local kept, mime = wav, "audio/wav"
        local mp3 = Recorder.toMp3(wav)
        if mp3 then
            kept, mime = mp3, "audio/mpeg"
            Log.info("voice: kept as an MP3,", math.floor((lfs.attributes(mp3, "size") or 0) / 1024), "KB")
        end
        if opts.on_done then
            opts.on_done({ path = kept, filename = kept:match("([^/]+)$"), type = mime, seconds = seconds, voice = true })
        end
    end
    -- (each second on the second: the next tick is timed from the recording's own clock, not
    -- from when this one ran. Ticks that come late are counted for the log, as numbers only)
    local shown, late = 0, 0
    tick = function()
        if done then return end
        local now = elapsed()
        if now >= Recorder.MAX_SECONDS then return stop(true) end
        if math.floor(now) - shown > 1 then
            late = late + 1
            if late == 1 or late == 10 then Log.info("voice: the recording's clock skipped", math.floor(now) - shown - 1, "s (the Kindle was busy);", late, "time(s) so far") end
        end
        shown = math.floor(now)
        Voice.second()
        UIManager:scheduleIn(Voice.untilNextSecond(elapsed()), tick)
    end
    -- (asleep, or the note closed or saved under it: the microphone isn't left open. `owner`: the note it's for)
    Voice.recording = { stop = stop, rec = rec, elapsed = elapsed, owner = opts.owner }
    Voice.showBubble()
    UIManager:scheduleIn(Voice.untilNextSecond(elapsed()), tick)
    Log.info("voice: recording started (" .. route.name .. ")")
    return Voice.bubble
end

--- Stops a recording that's going on (the Kindle going to sleep): kept.
function Voice.onSuspend()
    if Voice.recording then Voice.recording.stop(true) end
end

--- The note `owner` is being saved (keep: its recording is stopped and goes with it) or was closed
--- without saving (the recording is dropped). Another note's recording is left alone.
function Voice.noteLeaving(owner, keep)
    local r = Voice.recording
    if r and owner ~= nil and r.owner == owner then r.stop(keep and true or false) end
end

--- Asks Memos to transcribe `file` (a recording), in the background; the bubble
--- says so meanwhile (a tap on it: Skip). on_text(text) with what it heard; or
--- on_text(nil, why) (said on the screen here unless opts.quiet).
function Voice.transcribe(plugin, file, on_text, opts)
    opts = opts or {}
    local Notes = require("gzreader_notes")
    local client = Notes.client(plugin)
    local function fail(err)
        if not opts.quiet then info(Voice.why(err), 8) end
        return on_text(nil, err)
    end
    if not client:isConnected() then return fail("unreachable") end
    require("gzreader_net").run(function()
        -- (in the bubble, the note in use meanwhile; a tap on it: Skip)
        local skipped
        local job = { seconds = file.seconds }
        job.skip = function()
            skipped = true
            Log.info("voice: transcription skipped")
            on_text(nil, "skipped")
        end
        Voice.transcribing[#Voice.transcribing + 1] = job
        Voice.showBubble()
        local function over()
            for i, j in ipairs(Voice.transcribing) do if j == job then table.remove(Voice.transcribing, i); break end end
            Voice.showBubble()
        end
        local path, filename, mime = file.path, file.filename, file.type
        require("gzreader_async").run(client, function(c) return c:transcribe(path, filename, mime) end, function(text, err)
            if skipped then return end
            over()
            if type(text) ~= "string" then
                Log.warn("voice: not transcribed:", tostring(err or "unreachable"))
                return fail(err or "unreachable")
            end
            text = text:gsub("^%s+", ""):gsub("%s+$", "")
            if text == "" then return fail("no_speech") end
            Log.info("voice: transcribed,", #text, "characters")
            return on_text(text)
        end, "transcribe a voice note", { aside = true, timeout = Voice.TRANSCRIBE_TIMEOUT })
    end, { reason = "voice note", quiet = opts.quiet })
end

return Voice
