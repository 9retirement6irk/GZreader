--[[--
Voice notes: record with the Kindle's microphone while writing or drawing a
note, as the Memos fork's Record audio does in its editor. The recording goes
with the note as an attachment ("voice-note-<date>-<time>.wav", as the fork
names its own), and Memos' AI transcription (POST /api/ai:transcribe: the
transcription provider its administrator set up) turns it into text that is
added to the note, as the fork's Transcribe does (lib/transcript.ts: at the
note's end, before a last line of tags).

Only Kindles with a microphone GZreader found a way to record from
(gzreader_recorder.lua: the 2025 Kindle Scribes and Scribe Colorsoft have
one) are offered it.

    Voice.available(plugin)                     whether to offer the button
    Voice.record(plugin, { on_done = function(file) end })
        the recording window (a clock, a level, Stop and Cancel);
        file = { path, filename, type = "audio/wav", seconds, voice = true }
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

--- The level as a bar of blocks: `peak` (0 to 32767) on a scale that shows quiet speech too.
function Voice.bar(peak)
    local full = 0
    if peak and peak > 0 then
        -- (by loudness as it's heard: each block is about 4 dB, the top one is full scale)
        local db = 20 * math.log(peak / 32767) / math.log(10)
        full = math.max(0, math.min(Voice.LEVEL_STEPS, math.floor(Voice.LEVEL_STEPS + db / 4 + 0.5)))
    end
    return string.rep("\u{25AE}", full) .. string.rep("\u{25AF}", Voice.LEVEL_STEPS - full)
end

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

--- The recording window. opts.on_done(file) when a recording was kept;
--- opts.on_cancel() otherwise. The microphone is looked for first when it
--- hasn't been (a few seconds, once).
function Voice.record(plugin, opts)
    opts = opts or {}
    local function cancelled() if opts.on_cancel then opts.on_cancel() end end
    -- (one at a time: a second press while the microphone is looked for, or while it records, does nothing.
    -- Two searches once ran into each other: the second found the microphone busy with the first's
    -- recording and kept a line with nothing on it instead.)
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
    local dialog, tick, done
    local function elapsed() return time.to_s(time.now() - began) end
    local function title()
        return T(_("Recording  %1\n%2"), Voice.clock(elapsed()), Voice.bar(Recorder.level(rec.raw, 0.3)))
    end
    local function leave()
        done = true
        UIManager:unschedule(tick)
        Voice.recording = nil
        if dialog then UIManager:close(dialog) end
    end
    local function stop(keep)
        if done then return end
        leave()
        if not keep then
            Recorder.cancel(rec)
            Log.info("voice: a recording cancelled")
            return cancelled()
        end
        local wav, seconds, peak = Recorder.stop(rec)
        if not wav then
            Log.warn("voice: nothing was recorded (" .. route.name .. ")")
            info(_("Nothing was recorded. If this keeps happening, send a debug report from Settings → Privacy and diagnostics."), 8)
            return cancelled()
        end
        Log.info("voice: recorded", string.format("%.0f s, loudest %d of 32767", seconds, peak))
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
        if opts.on_done then
            opts.on_done({ path = wav, filename = wav:match("([^/]+)$"), type = "audio/wav", seconds = seconds, voice = true })
        end
    end
    tick = function()
        if done then return end
        if elapsed() >= Recorder.MAX_SECONDS then return stop(true) end
        dialog:setTitle(title())
        UIManager:scheduleIn(1, tick)
    end
    dialog = ButtonDialog:new{
        title = title(),
        title_align = "center",
        dismissable = false, -- (a tap outside doesn't leave it recording unseen)
        buttons = { {
            { text = _("Cancel"), callback = function() stop(false) end },
            { text = _("Stop and keep"), is_enter_default = true, callback = function() stop(true) end },
        } },
    }
    -- (asleep, or the note closed under it: the microphone isn't left open)
    Voice.recording = { stop = stop, dialog = dialog, rec = rec }
    UIManager:show(dialog)
    UIManager:scheduleIn(1, tick)
    Log.info("voice: recording started (" .. route.name .. ")")
    return dialog
end

--- Stops a recording that's going on (the Kindle going to sleep): kept.
function Voice.onSuspend()
    if Voice.recording then Voice.recording.stop(true) end
end

--- Asks Memos to transcribe `file` (a recording), in the background, with a
--- window that says so and a Skip. on_text(text) with what it heard; or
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
        local skipped, dialog
        dialog = ButtonDialog:new{
            title = T(_("Transcribing the recording (%1)…"), Voice.clock(file.seconds)),
            title_align = "center",
            dismissable = false,
            buttons = { { { text = _("Skip (keep the recording only)"), callback = function()
                skipped = true
                UIManager:close(dialog)
                Log.info("voice: transcription skipped")
                on_text(nil, "skipped")
            end } } },
        }
        UIManager:show(dialog)
        UIManager:forceRePaint()
        local path, filename = file.path, file.filename
        require("gzreader_async").run(client, function(c) return c:transcribe(path, filename) end, function(text, err)
            if skipped then return end
            UIManager:close(dialog)
            if type(text) ~= "string" then
                Log.warn("voice: not transcribed:", tostring(err or "unreachable"))
                return fail(err or "unreachable")
            end
            text = text:gsub("^%s+", ""):gsub("%s+$", "")
            if text == "" then return fail("no_speech") end
            Log.info("voice: transcribed,", #text, "characters")
            return on_text(text)
        end, "transcribe a voice note", { aside = true, timeout = Voice.TRANSCRIBE_TIMEOUT })
    end, { reason = "voice note" })
end

return Voice
