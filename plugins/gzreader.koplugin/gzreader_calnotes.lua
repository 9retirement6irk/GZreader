--[[
Your notes on the Calendar tab, each on the day it was written (Settings →
Accounts and services → Calendar → Notes on their days; off unless you turn
it on).

A calendar of its own, as the holidays are: worked out on the Kindle from
the notes already kept for the Notes tab (gzreader_memos.lua's cache), so it
needs no Wi-Fi. A note is an all-day line on its day; its card shows when it
was written and how it begins, and opens the note.

Archived notes and comments on other notes aren't shown. Nothing of a note
is written to the log.
]]
local _ = require("gettext")

local M = {
    KEPT = 60,       -- seconds the notes read from the file are used before it's read again
    EXCERPT = 600,   -- bytes of a note shown on its card
}

function M.conf(plugin)
    plugin.store.calendar_notes = type(plugin.store.calendar_notes) == "table" and plugin.store.calendar_notes or {}
    return plugin.store.calendar_notes
end

function M.enabled(plugin)
    local lock = package.loaded.gzreader_lock
    return not (lock and lock.private()) and plugin ~= nil and M.conf(plugin).enabled == true
end

function M.set(plugin, on)
    M.conf(plugin).enabled = on == true
    M.reset()
    plugin:save()
    return M.conf(plugin).enabled
end

--- The calendar's name.
function M.name() return _("Notes") end

--- Memos' time ("2026-11-29T14:03:22Z", UTC) as seconds here, or nil. Pure.
function M.time(iso)
    local y, mo, d, h, mi, se = tostring(iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
    if not y then return nil end
    local t = os.time{ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = tonumber(se) }
    -- (os.time reads it as local time: back from UTC, as the clocks stood then)
    local utc = os.date("!*t", t)
    utc.isdst = nil -- (left to the clock: summer time or not, as it was then)
    return t + os.difftime(t, os.time(utc))
end

--- The start of the day `t` is in (local time).
local function dayOf(t)
    local d = os.date("*t", t)
    return os.time{ year = d.year, month = d.month, day = d.day, hour = 0 }
end
M.dayOf = dayOf

--- A note's line on the calendar: how it begins (NoteBar.nameOf), or what it is.
function M.title(m)
    local name = require("gzreader_notebar").nameOf(m.content)
    if name then return name end
    for _i, a in ipairs(type(m.attachments) == "table" and m.attachments or {}) do
        local f = tostring(a.filename or "")
        if f:match("%.excalidraw%.png$") or f:match("%.canvas%.png$") then return _("Drawing") end
        if tostring(a.type or ""):match("^image/") then return _("Photo") end
    end
    return _("Note")
end

--- The notes by the day they were written: { [day's start] = { { note, at }, … } }, each
--- day's oldest first. Archived notes, comments and notes without a time are left out. Pure.
function M.byDay(notes)
    local out = {}
    for _i, m in ipairs(notes or {}) do
        local at = type(m) == "table" and not m.archived and not m.parent and M.time(m.created)
        if at then
            local day = dayOf(at)
            out[day] = out[day] or {}
            out[day][#out[day] + 1] = { note = m, at = at }
        end
    end
    for _day, list in pairs(out) do table.sort(list, function(a, b) return a.at < b.at end) end
    return out
end

--- The notes kept for the Notes tab: its own list when it has been opened, else the file's
--- (read again at most every KEPT seconds).
function M.notes(now)
    local Notes = package.loaded["gzreader_notes"]
    if Notes and type(Notes.notes) == "table" and Notes.cached_at then return Notes.notes end
    now = now or os.time()
    if M.file and now - M.file.at < M.KEPT then return M.file.notes end
    local ok, cache = pcall(function() return require("gzreader_memos").loadCache() end)
    M.file = { at = now, notes = ok and type(cache) == "table" and type(cache.notes) == "table" and cache.notes or {} }
    return M.file.notes
end

--- What's been worked out forgotten (the setting changed, the tab opened again).
function M.reset() M.file, M.index = nil, nil end

--- The notes written on `day` (its start), as the calendar's events: all-day lines in
--- calendar number `cal`, each with its note (`note`), when it was written (`note_at`) and
--- how it begins (`notes`, the card's text). `notes`: the list to read (M.notes() when nil).
function M.eventsOn(day, cal, notes)
    notes = notes or M.notes()
    -- (worked out once for a list: a month asks for 42 days)
    if not M.index or M.index.of ~= notes or M.index.n ~= #notes then
        M.index = { of = notes, n = #notes, days = M.byDay(notes) }
    end
    local out = {}
    local t = os.date("*t", day)
    local finish = os.time{ year = t.year, month = t.month, day = t.day + 1, hour = 0 }
    for _i, e in ipairs(M.index.days[day] or {}) do
        local text = tostring(e.note.content or "")
        if #text > M.EXCERPT then text = text:sub(1, M.EXCERPT):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…" end -- (cut between characters)
        out[#out + 1] = { title = M.title(e.note), start = day, finish = finish, all_day = true, cal = cal,
            note = e.note, note_at = e.at, notes = text }
    end
    return out
end

return M
