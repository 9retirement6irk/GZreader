--[[
Your Immich photos on the Calendar tab, on the days they were taken (Settings
→ Accounts and services → Calendar → Photos on their days; off unless you
turn it on; needs GZreader's own Immich connection).

A calendar of its own ("Photos"): a day with photos has one all-day line,
"12 photos". Its card opens the day's photos in the photo window (the notes'
picker), where a tap chooses photos and View shows them.

How many photos each day has is asked of Immich a month at a time (its
search, by the time taken), in the background, the first time a month is
shown; then kept in settings/gzreader-calendar-photos.json. The month you're
in is asked again after a day, a month gone by after thirty. Only counts and
days are kept: no file names, no places. Nothing of it is written to the log
but how many days had photos.
]]
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {
    PAGE = 250,        -- photos asked for at a time
    MAX_PAGES = 12,    -- at most this many pages a month (3000 photos): past that the month's counts stop there
    FRESH_NOW = 86400,          -- the month you're in: asked again after a day
    FRESH_PAST = 30 * 86400,    -- a month gone by: after thirty
    asked = {},        -- months asked for since the tab opened (not twice)
}

function M.conf(plugin)
    plugin.store.calendar_photos = type(plugin.store.calendar_photos) == "table" and plugin.store.calendar_photos or {}
    return plugin.store.calendar_photos
end

--- GZreader's own Immich connection (the search by day needs it), or nil.
function M.immich(plugin)
    local im = plugin and plugin.store and plugin.store.immich
    if type(im) == "table" and type(im.key) == "string" and im.key ~= "" and type(im.server) == "string" and im.server ~= "" then return im end
    return nil
end

function M.enabled(plugin) return plugin ~= nil and M.conf(plugin).enabled == true and M.immich(plugin) ~= nil end

function M.set(plugin, on)
    M.conf(plugin).enabled = on == true
    M.asked = {}
    plugin:save()
    return M.conf(plugin).enabled
end

function M.name() return _("Photos") end

function M.cachePath() return require("datastorage"):getSettingsDir() .. "/gzreader-calendar-photos.json" end

--- What's kept: { months = { ["2026-11"] = { at, days = { ["2026-11-26"] = 12 }, more } } }.
function M.load()
    if M.cache then return M.cache end
    local data
    local f = io.open(M.cachePath(), "rb")
    if f then
        local ok, d = pcall(require("gzreader_json").decode, f:read("*a"))
        f:close()
        data = ok and d or nil
    end
    M.cache = type(data) == "table" and type(data.months) == "table" and data or { months = {} }
    return M.cache
end

function M.save()
    local f = io.open(M.cachePath() .. ".part", "wb")
    if not f then return false end
    f:write(require("gzreader_json").encode(M.load()))
    f:close()
    return os.rename(M.cachePath() .. ".part", M.cachePath()) ~= nil
end

--- Forgotten (disconnected from Immich, turned off): the file too.
function M.forget()
    M.cache, M.asked = nil, {}
    os.remove(M.cachePath())
end

--- "2026-11" for time `t`; "2026-11-26" for a day.
function M.monthKey(t) return os.date("%Y-%m", t) end
function M.dayKey(t) return os.date("%Y-%m-%d", t) end

--- The search's bounds for month `key` ("2026-11"): the moments (UTC, as Immich wants
--- them) a day before its first day and a day after its last here, so no photo of the
--- month is missed whatever the time zones; the photo's own day decides (M.tally). Pure.
function M.bounds(key)
    local y, mo = tostring(key):match("^(%d%d%d%d)%-(%d%d)$")
    if not y then return nil end
    local from = os.time{ year = tonumber(y), month = tonumber(mo), day = 0, hour = 12 }
    local to = os.time{ year = tonumber(y), month = tonumber(mo) + 1, day = 2, hour = 12 }
    return os.date("!%Y-%m-%dT%H:%M:%S.000Z", from), os.date("!%Y-%m-%dT%H:%M:%S.000Z", to)
end

--- `photos` ({ { taken = "2026-11-26T15:02:11.000Z" (the time where it was taken) } })
--- counted into `days` by their day, those of month `key` only. → how many were counted. Pure.
function M.tally(days, photos, key)
    local n = 0
    for _i, p in ipairs(photos or {}) do
        local day = type(p) == "table" and type(p.taken) == "string" and p.taken:match("^(%d%d%d%d%-%d%d%-%d%d)") or nil
        if day and day:sub(1, 7) == key then
            days[day] = (days[day] or 0) + 1
            n = n + 1
        end
    end
    return n
end

--- A month's photos counted by day, asked of Immich a page at a time. `photos(next)`:
--- a page ({ photos, next }), as gzreader_immichpick's sources give. → { days, more }
--- (more: it stopped at MAX_PAGES), or nil, err. Blocking: run in the background.
function M.countMonth(key, photos)
    local days, next_page, pages = {}, nil, 0
    repeat
        local page, err = photos(next_page)
        if not page then return nil, err end
        M.tally(days, page.photos, key)
        next_page = page.next
        pages = pages + 1
    until not next_page or pages >= M.MAX_PAGES
    return { days = days, more = next_page ~= nil or nil }
end

--- Is month `key`'s count still good at `now`? (The month now is asked again sooner.)
function M.fresh(month, key, now)
    if type(month) ~= "table" or not tonumber(month.at) then return false end
    local limit = key == M.monthKey(now) and M.FRESH_NOW or M.FRESH_PAST
    return now - month.at < limit and month.at <= now
end

--- The Immich search for a month, or (`day`: "2026-11-26") for one day: a source as the
--- photo window wants (gzreader_immichpick), its photos within those bounds.
function M.source(im, key, day)
    local Pick = require("gzreader_immichpick")
    local after, before = M.bounds(key)
    local src = Pick.immichSource(im, { takenAfter = after, takenBefore = before })
    if not day then return src end
    -- (a day: the month's pages, only that day's photos kept; pages without any are passed over)
    local all = src.photos
    function src.photos(album, next)
        for _try = 1, M.MAX_PAGES do
            local page, err = all(album, next)
            if not page then return nil, err end
            local out = { photos = {}, next = page.next }
            for _i, p in ipairs(page.photos) do
                if type(p.taken) == "string" and p.taken:sub(1, 10) == day then out.photos[#out.photos + 1] = p end
            end
            if #out.photos > 0 or not page.next then return out end
            next = page.next
        end
        return { photos = {} }
    end
    return src
end

--- The month of `t` asked for in the background when its count isn't fresh (once a
--- month while the tab is open; only with Wi-Fi on). `on_done()`: it's here.
function M.want(plugin, t, on_done)
    local im = M.immich(plugin)
    if not im or not M.enabled(plugin) then return false end
    local now = os.time()
    if t > now + 86400 then return false end -- (no photos from days to come)
    local key = M.monthKey(t)
    if M.asked[key] or M.fresh(M.load().months[key], key, now) then return false end
    M.asked[key] = true
    local Net = require("gzreader_net")
    if Net.usb then return false end
    Net.run(function()
        require("gzreader_async").background(function()
            local src = M.source(im, key)
            return M.countMonth(key, function(next) return src.photos(nil, next) end)
        end, function(res, err)
            if type(res) ~= "table" or type(res.days) ~= "table" then
                Log.warn("calendar photos: the month wasn't counted:", tostring(err))
                M.asked[key] = nil
                return
            end
            local n = 0
            for _d in pairs(res.days) do n = n + 1 end
            Log.info("calendar photos: a month counted,", n, "days with photos", res.more and "(more than it reads)" or "")
            M.load().months[key] = { at = os.time(), days = res.days, more = res.more }
            M.save()
            M.index = nil
            if on_done then on_done() end
        end, "calendar photos", { timeout = 120 })
    end, { quiet = true, reason = "calendar photos" })
    return true
end

--- The photos of `day` (its start) as the calendar's event: one all-day line in calendar
--- number `cal` ("12 photos"; `photos`: how many, `photos_day`: "2026-11-26"), or none.
function M.eventsOn(day, cal)
    local key = M.dayKey(day)
    local month = M.load().months[key:sub(1, 7)]
    local n = month and type(month.days) == "table" and tonumber(month.days[key]) or 0
    if n <= 0 then return {} end
    local t = os.date("*t", day)
    return { { title = n == 1 and _("1 photo") or T(_("%1 photos"), n), start = day,
        finish = os.time{ year = t.year, month = t.month, day = t.day + 1, hour = 0 }, all_day = true, cal = cal,
        photos = n, photos_day = key } }
end

--- A day's photos in the photo window: tap to choose, View shows them one after another.
function M.show(plugin, ev)
    local im = M.immich(plugin)
    if not im or not ev or not ev.photos_day then return false end
    local Pick = require("gzreader_immichpick")
    local title = os.date("%a %b %d", ev.start):gsub(" 0(%d)$", " %1")
    Log.info("calendar photos: a day's photos opened,", ev.photos)
    require("gzreader_net").run(function()
        Pick.grid_show(M.source(im, ev.photos_day:sub(1, 7), ev.photos_day), nil, title, { add_text = _("View"), on_pick = function(files)
            M.view(files, 1)
        end })
    end, { reason = "calendar photos" })
    return true
end

--- The chosen photos shown one after another (closing one shows the next).
function M.view(files, i)
    local file = files and files[i]
    if not file then return end
    local UIManager = require("ui/uimanager")
    local viewer = require("ui/widget/imageviewer"):new{ file = file, fullscreen = true, with_title_bar = false }
    local close = viewer.onClose
    function viewer.onClose(self, ...)
        local r = close and close(self, ...)
        os.remove(file)
        UIManager:nextTick(function() M.view(files, i + 1) end)
        return r
    end
    UIManager:show(viewer)
end

return M
