--[[--
The Calendar tab: your CalDAV calendars (Nextcloud, iCloud, Fastmail,
Radicale, Baïkal, Google…) in four layouts; new events can be added to the
CalDAV account's calendars (M → New event, or + New on touch Kindles).

- Agenda: the coming days' events in a list. Day: a timeline of one day.
  Week: seven columns. Month: a grid.
- Keys: letters (shown in squares) open an event, or a day in Week; Press
  opens what the 5-way is on (a day in Week and Month opens it in Day). The
  page keys (or ‹ ›) go to the next / previous day, week or month (Agenda:
  the next days). N today. M more: new event, layouts, refresh, settings. Z, X, C, V,
  B switch the bottom tabs, as everywhere.
- Offline: the synced range of events is kept on the Kindle
  (gzreader-calendar.json); Wi-Fi is only used to sync: when the tab opens
  (at most every 15 minutes) and with M → Refresh.
- Settings → Accounts and services → Calendar: connection, which calendars,
  default layout, week start, sync range, storage.

The tab is a KOReader Menu (so ZenOS puts its tab bar under it) whose page
is drawn here; ZenOS's status row is its title.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local CalDAV = require("gzreader_caldav")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Menu = require("ui/widget/menu")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Log = require("gzreader_log")
local Touch = require("gzreader_touch")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local S = function(px) return Screen:scaleBySize(px) end

local Calendar = {
    TAB_ID = "ct_calendar",
    SYNC_EVERY = 900, -- s: opening the tab syncs at most this often
    LAYOUTS = { "agenda", "day", "week", "month" },
    events = nil,      -- the synced events (cache, then fresh)
    cursor = nil,      -- the day (or week / month) shown
    history = {},      -- Agenda: where previous pages started
}

local LAYOUT_NAMES = { agenda = _("Agenda"), day = _("Day"), week = _("Week"), month = _("Month") }
Calendar.LAYOUT_NAMES = LAYOUT_NAMES
local KEYS = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "A", "S", "D", "F", "G", "H", "J", "K", "L" }
local MONTHS = { _("January"), _("February"), _("March"), _("April"), _("May"), _("June"), _("July"),
    _("August"), _("September"), _("October"), _("November"), _("December") }
local MON = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local WDAY = { _("Sun"), _("Mon"), _("Tue"), _("Wed"), _("Thu"), _("Fri"), _("Sat") }
local WEEKDAY = { _("Sunday"), _("Monday"), _("Tuesday"), _("Wednesday"), _("Thursday"), _("Friday"), _("Saturday") }

local function info(text, timeout) UIManager:show(InfoMessage:new{ text = text, timeout = timeout }) end

---------------------------------------------------------------- settings and data

function Calendar.client(plugin)
    plugin.store.caldav = plugin.store.caldav or {}
    return CalDAV:new(plugin.store.caldav)
end

--- Settings → Accounts and services → Calendar (kept when you disconnect).
function Calendar.prefs(plugin)
    plugin.store.calendar_prefs = plugin.store.calendar_prefs or {}
    local p = plugin.store.calendar_prefs
    p.layout = LAYOUT_NAMES[p.layout] and p.layout or "agenda"
    p.week_start = (p.week_start == 2) and 2 or 1 -- 1 Sunday, 2 Monday
    p.days_ahead = tonumber(p.days_ahead) or 90
    p.days_back = tonumber(p.days_back) or 14
    return p
end

---------------------------------------------------------------- dates

local function dayStart(t)
    local d = os.date("*t", t or os.time())
    return os.time{ year = d.year, month = d.month, day = d.day, hour = 0 }
end
Calendar.dayStart = dayStart

local function addDays(t, n)
    local d = os.date("*t", t)
    return os.time{ year = d.year, month = d.month, day = d.day + n, hour = 0 }
end
Calendar.addDays = addDays

local function addMonths(t, n)
    local d = os.date("*t", t)
    return os.time{ year = d.year, month = d.month + n, day = 1, hour = 0 }
end

local function weekStart(t, first)
    local wd = os.date("*t", t).wday
    return addDays(dayStart(t), -((wd - first) % 7))
end
Calendar.weekStart = weekStart

local function clock(t)
    local d = os.date("*t", t)
    local h = d.hour % 12 == 0 and 12 or d.hour % 12
    return string.format("%d:%02d %s", h, d.min, d.hour < 12 and "AM" or "PM")
end

local function shortClock(t) -- "9a", "2:30p"
    local d = os.date("*t", t)
    local h = d.hour % 12 == 0 and 12 or d.hour % 12
    return (d.min == 0 and tostring(h) or string.format("%d:%02d", h, d.min)) .. (d.hour < 12 and "a" or "p")
end

local function dayLabel(t, today)
    local d = os.date("*t", t)
    local base = WDAY[d.wday] .. " " .. MON[d.month] .. " " .. d.day
    if t == today then return _("Today") .. " \u{00B7} " .. base end
    if t == addDays(today, 1) then return _("Tomorrow") .. " \u{00B7} " .. base end
    return base
end

local function Holidays() return require("gzreader_holidays") end
local function CalNotes() return require("gzreader_calnotes") end
local function CalPhotos() return require("gzreader_calphotos") end

--- Events on a day (an event spanning days shows on each), the holidays
--- first when they're on (gzreader_holidays.lua: worked out, not synced).
function Calendar.eventsOn(day)
    local nextday = addDays(day, 1)
    local out = {}
    local plugin = Calendar.plugin
    if plugin and Holidays().enabled(plugin) then
        out = Holidays().eventsOn(plugin, day, #Calendar.calendars(plugin))
    end
    for _i, ev in ipairs(Calendar.events or {}) do
        local finish = math.max(ev.finish or ev.start, ev.start + 1)
        if ev.start < nextday and finish > day then out[#out + 1] = ev end
    end
    -- (your notes, on the day they were written, when that's on: gzreader_calnotes.lua)
    if plugin and CalNotes().enabled(plugin) then
        local cal = 0
        for i, c in ipairs(Calendar.calendars(plugin)) do if c.kind == "notes" then cal = i end end
        for _i, ev in ipairs(CalNotes().eventsOn(day, cal)) do out[#out + 1] = ev end
    end
    -- (your Immich photos, on the day they were taken, when that's on: gzreader_calphotos.lua;
    -- a month not counted yet is asked for in the background, and the page drawn again)
    if plugin and CalPhotos().enabled(plugin) then
        local cal = 0
        for i, c in ipairs(Calendar.calendars(plugin)) do if c.kind == "photos" then cal = i end end
        for _i, ev in ipairs(CalPhotos().eventsOn(day, cal)) do out[#out + 1] = ev end
        CalPhotos().want(plugin, day, function()
            if Calendar.board and not Calendar.board._gz_closed then Calendar.redraw() end
        end)
    end
    return out
end

--- When an event happens, said simply.
function Calendar.when(ev)
    local d0 = dayStart(ev.start)
    -- (a note: when it was written)
    if ev.note_at then return dayLabel(d0, dayStart()) .. " \u{00B7} " .. clock(ev.note_at) end
    if ev.all_day then
        local last = addDays(dayStart(math.max(ev.finish - 1, ev.start)), 0)
        if last <= d0 then return dayLabel(d0, dayStart()) .. " \u{00B7} " .. _("all day") end
        return dayLabel(d0, dayStart()) .. " \u{2013} " .. dayLabel(last, dayStart())
    end
    local same = dayStart(ev.finish) == d0
    return dayLabel(d0, dayStart()) .. " \u{00B7} " .. clock(ev.start) .. " \u{2013} "
        .. (same and clock(ev.finish) or (dayLabel(dayStart(ev.finish), dayStart()) .. " " .. clock(ev.finish)))
end

--- Calendar links (webcal / ICS): { {url, name, own_name, enabled} }.
function Calendar.feeds(plugin)
    plugin.store.calendar_feeds = plugin.store.calendar_feeds or {}
    return plugin.store.calendar_feeds
end

function Calendar.feedName(feed)
    if feed.name and feed.name ~= "" then return feed.name end
    if feed.own_name and feed.own_name ~= "" then return feed.own_name end
    return (feed.url or ""):match("^https?://([^/?#]+)") or _("Calendar link")
end

--- Calendars to sync: a CalDAV account or calendar links.
function Calendar.hasNetSources(plugin)
    return Calendar.client(plugin):isConnected() or #Calendar.feeds(plugin) > 0
end

--- Anything to show: those, or the holidays.
function Calendar.hasSources(plugin)
    return Calendar.hasNetSources(plugin) or Holidays().enabled(plugin) or CalNotes().enabled(plugin) or CalPhotos().enabled(plugin)
end

--- All calendars, as events number them: the CalDAV account's, then the links.
--- { {name, enabled, kind = "caldav" | "link", ref = the stored entry} }
function Calendar.calendars(plugin)
    local out = {}
    for _i, c in ipairs((plugin.store.caldav or {}).calendars or {}) do
        out[#out + 1] = { name = c.name, kind = "caldav", ref = c }
    end
    for _i, f in ipairs(Calendar.feeds(plugin)) do
        out[#out + 1] = { name = Calendar.feedName(f), kind = "link", ref = f }
    end
    -- (the holidays stay last: their events are numbered by how many calendars there are)
    if CalNotes().enabled(plugin) then
        out[#out + 1] = { name = CalNotes().name(), kind = "notes", ref = CalNotes().conf(plugin) }
    end
    if CalPhotos().enabled(plugin) then
        out[#out + 1] = { name = CalPhotos().name(), kind = "photos", ref = CalPhotos().conf(plugin) }
    end
    if Holidays().enabled(plugin) then
        out[#out + 1] = { name = Holidays().name(plugin), kind = "holidays", ref = Holidays().conf(plugin) }
    end
    return out
end

function Calendar.calName(plugin, ev)
    local cal = Calendar.calendars(plugin)[ev.cal or 0]
    return cal and cal.name or ""
end

-- Calendars told apart by shade (e-ink): black, dark gray, gray, light.
local SHADES = { 1.0, 0.7, 0.45, 0.25 }
-- On a colour screen, by colour: each calendar's own (CalDAV's calendar-color, a link's
-- X-APPLE-CALENDAR-COLOR), else these in turn; holidays in red.
Calendar.COLORS = { "#1971c2", "#2f9e44", "#f08c00", "#7048e8", "#0c8599", "#d6336c" }
Calendar.HOLIDAY_COLOR = "#e03131"
--- Your notes: a sticky note's yellow, darkened to read as a line.
Calendar.NOTE_COLOR = "#b08900"
--- Your photos: a teal.
Calendar.PHOTO_COLOR = "#0c8599"
--- The colour ("#rrggbb") of the calendar an event is in.
function Calendar.colorOf(plugin, ev)
    local cal = plugin and Calendar.calendars(plugin)[ev.cal or 0]
    if cal and cal.kind == "holidays" then return Calendar.HOLIDAY_COLOR end
    if cal and cal.kind == "notes" then return Calendar.NOTE_COLOR end
    if cal and cal.kind == "photos" then return Calendar.PHOTO_COLOR end
    local own = cal and type(cal.ref) == "table" and CalDAV.color(cal.ref.color)
    return own or Calendar.COLORS[((ev.cal or 1) - 1) % #Calendar.COLORS + 1]
end
--- On a colour screen: today in red, Saturdays and Sundays on a warm paper, and
--- each event on a light wash of its calendar's colour (Calendar.wash).
Calendar.TODAY_COLOR = "#b3261e"
Calendar.TODAY_TINT = "#f8dcd8"
Calendar.WEEKEND_TINT = "#f6f1e4"
Calendar.WASH = 0.84 -- how much of the way to white an event's wash is

--- "#rrggbb" made light: `Calendar.WASH` of the way to white. Pure.
function Calendar.lightened(hex)
    local r, g, b = tostring(hex or ""):match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    local function up(v) return math.floor(tonumber(v, 16) + (255 - tonumber(v, 16)) * Calendar.WASH + 0.5) end
    return string.format("#%02x%02x%02x", up(r), up(g), up(b))
end

--- The wash behind an event's line (a colour to paint with), or nil on a grey screen.
function Calendar.wash(ev)
    return require("gzreader_colour").of(Calendar.lightened(Calendar.colorOf(Calendar.plugin, ev)))
end

--- Is `day` (its start) a Saturday or a Sunday?
function Calendar.isWeekend(day)
    local wd = os.date("*t", day).wday
    return wd == 1 or wd == 7
end

local function tint(hex) return require("gzreader_colour").of(hex) end

local function shade(ev)
    if require("gzreader_colour").enabled() then
        local hex = Calendar.colorOf(Calendar.plugin, ev)
        local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)$")
        return Blitbuffer.ColorRGB32(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), 0xFF)
    end
    return Blitbuffer.gray(SHADES[((ev.cal or 1) - 1) % #SHADES + 1])
end

---------------------------------------------------------------- sync

function Calendar.loadCache()
    local cache = CalDAV.loadCache()
    Calendar.events = cache and cache.events or {}
    Calendar.range = cache and { from = cache.from, to = cache.to } or nil
    Calendar.cached_at = cache and cache.at
end

--- Fetch the chosen calendars' events for the sync range. on_done(ok, err).
function Calendar.refresh(plugin, on_done)
    -- (syncing through a computer: the calendars come with the next sync)
    if require("gzreader_net").usb then return on_done and on_done(false, "usb") end
    if not Calendar.hasNetSources(plugin) then return on_done and on_done(false, "not_connected") end
    if Calendar.refreshing then return end
    Calendar.refreshing = true
    local prefs = Calendar.prefs(plugin)
    local today = dayStart()
    local from, to = addDays(today, -prefs.days_back), addDays(today, prefs.days_ahead + 1)
    local caldav_store = plugin.store.caldav or {}
    local feeds = Calendar.feeds(plugin)
    require("gzreader_async").run({}, function()
        return CalDAV.syncAll(caldav_store, feeds, from, to)
    end, function(res, err)
        Calendar.refreshing = false
        if type(res) ~= "table" then
            Log.warn("calendar: sync failed:", tostring(err))
            Calendar.last_error = err
            return on_done and on_done(false, err)
        end
        Calendar.last_error = nil
        local renamed = false
        for _i, n in ipairs(res.names or {}) do
            local f = feeds[tonumber(n.index) or 0]
            if f and n.name and f.own_name ~= n.name then f.own_name = n.name; renamed = true end
            if f and n.color and f.color ~= n.color then f.color = n.color; renamed = true end
        end
        if renamed then plugin:save() end
        Calendar.events = res.events or {}
        Calendar.range = { from = from, to = to }
        Calendar.cached_at = os.time()
        Calendar.failed = res.failed
        CalDAV.saveCache({ at = Calendar.cached_at, from = from, to = to, events = Calendar.events })
        Log.info("calendar: synced", #Calendar.events, "events")
        if on_done then on_done(true) end
    end, "calendar: sync", { timeout = 180 })
end

local function describe(err)
    if err == "unauthorized" then return _("The calendar server didn't accept the user name or password. Connect again (M → Settings).") end
    if err == "unreachable" then return _("Couldn't reach the calendar server. Check Wi-Fi and the address.") end
    if err == "redirected_away" then return _("The calendar server sent the sign-in on to another site; GZreader didn't follow it.") end
    if err == "timeout" then return _("The calendar server took too long to answer.") end
    if err == "not_connected" then return _("Not connected to a calendar.") end
    if err == "usb" then return _("Calendars come through your computer: they're brought with each sync (Menu → Sync with computer).") end
    if err == "gone" then return _("A calendar link no longer works (the calendar was unshared or the link changed).") end
    if err == "not a calendar" then return _("That link doesn't lead to a calendar (.ics).") end
    return T(_("The calendar server answered: %1"), tostring(err))
end
Calendar.describe = describe

--- Sync when the tab opens (quietly; Wi-Fi only when needed turns it on and
--- off again), unless it synced in the last 15 minutes.
function Calendar.syncOnOpen(plugin)
    -- (only the holidays: nothing to fetch, no Wi-Fi)
    if not Calendar.hasNetSources(plugin) then return end
    if Calendar.cached_at and os.time() - Calendar.cached_at < Calendar.SYNC_EVERY then return end
    require("gzreader_net").run(function()
        Calendar.refresh(plugin, function(_ok, err)
            Calendar.redraw()
            if err == "unauthorized" then info(describe(err)) end
        end)
    end, { quiet = true, reason = "calendar" })
end

---------------------------------------------------------------- drawing helpers

local function Paper() return require("gzreader_paper") end
local function hand(size) return require("gzreader_sticky").hand(size) end

--- Widgets at fixed places (the desk, a sheet's contents, the grids).
local Canvas = WidgetContainer:extend{ width = 0, height = 0, bg = nil }

function Canvas:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.pos = {}
end

function Canvas:place(widget, x, y)
    self[#self + 1] = widget
    self.pos[#self] = { x = x, y = y }
    return widget
end

function Canvas:getSize() return self.dimen end

function Canvas:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if type(self.bg) ~= "boolean" then bb:paintRect(x, y, self.dimen.w, self.dimen.h, self.bg or Blitbuffer.COLOR_WHITE) end
    for i, w in ipairs(self) do
        local p = self.pos[i]
        w:paintTo(bb, x + p.x, y + p.y)
    end
end

--- A line (horizontal or vertical) of a shade.
local Line = WidgetContainer:extend{ w = 1, h = 1, color = nil }
function Line:getSize() return Geom:new{ w = self.w, h = self.h } end
function Line:paintTo(bb, x, y)
    local c = self.color or Blitbuffer.COLOR_DARK_GRAY
    -- (a calendar's colour, on a colour screen)
    if self.rgb then bb:paintRectRGB32(x, y, self.w, self.h, c) else bb:paintRect(x, y, self.w, self.h, c) end
end

--- `self[1]` with a thick frame when the 5-way is on it.
local Outline = WidgetContainer:extend{ w = 0, h = 0, on = false }
function Outline:getSize() return Geom:new{ w = self.w, h = self.h } end
function Outline:paintTo(bb, x, y)
    self[1]:paintTo(bb, x, y)
    if self.on then bb:paintBorder(x, y, self.w, self.h, Size.border.thick + 1, Blitbuffer.COLOR_BLACK) end
end

--- Something the 5-way can stop on and Press / a letter opens.
local CalItem = InputContainer:extend{ w = 0, h = 0, build = nil, callback = nil, shortcut = nil, focused = false }

function CalItem:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.w, h = self.h }
    self.ges_events = { TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self[1] = self.build(false)
end

function CalItem:getSize() return Geom:new{ w = self.w, h = self.h } end

function CalItem:redraw(focused)
    if self.focused == focused then return true end
    self.focused = focused
    if self[1] and self[1].free then self[1]:free() end
    self[1] = self.build(focused)
    return true
end

function CalItem:onFocus() return self:redraw(true) end
function CalItem:onUnfocus() return self:redraw(false) end

function CalItem:onTapSelect()
    if self.callback then self.callback() end
    return true
end

local function badge(letter, side)
    if Calendar.no_badges then return nil end -- (the sleep screen: nothing to press)
    if not letter or not Touch.keys() then return nil end -- (touch: no letter keys, a tap opens it)
    return Menu.getItemShortCutIcon(nil, Geom:new{ w = side, h = side }, letter, "square")
end

--- The shade marker of an event's calendar (black, greys), `h` tall.
--- (A Line, whose size is its own: a FrameContainer's height only paints, so a
--- row centring it centred a 1-pixel widget and the bar hung below the title.)
local function marker(ev, h)
    return Line:new{ w = S(3), h = h, color = shade(ev), rgb = require("gzreader_colour").enabled() or nil }
end
Calendar.marker = marker

local function allDayOn(ev, day)
    return ev.all_day or (ev.start <= day and ev.finish >= addDays(day, 1))
end

---------------------------------------------------------------- an event: an index card

local EventCard = InputContainer:extend{ name = "calendar event", modal = true, covers_fullscreen = true }

--- The card (title, when, where, calendar, notes) as a widget, w x h; and
--- whether the notes were cut short.
local function cardWidget(plugin, ev, w, h, foot)
    local pad = S(22)
    local top = S(40) -- (room for the paper clip)
    local tw = w - 2 * pad
    local g = VerticalGroup:new{ align = "left" }
    g[#g + 1] = TextBoxWidget:new{ text = ev.title or _("(no title)"), face = hand(30), width = tw }
    g[#g + 1] = VerticalSpan:new{ width = S(6) }
    g[#g + 1] = Line:new{ w = tw, h = math.max(2, S(2)), color = Blitbuffer.COLOR_BLACK }
    g[#g + 1] = VerticalSpan:new{ width = S(8) }
    local Sticky = require("gzreader_sticky")
    local function row(icon, text)
        local hg = HorizontalGroup:new{ align = "center" }
        hg[#hg + 1] = icon and TextWidget:new{ text = icon, face = Sticky.iconFace(16) } or HorizontalSpan:new{ width = S(18) }
        hg[#hg + 1] = HorizontalSpan:new{ width = S(10) }
        hg[#hg + 1] = TextBoxWidget:new{ text = text, face = hand(20), width = tw - S(28) }
        g[#g + 1] = hg
        g[#g + 1] = VerticalSpan:new{ width = S(4) }
    end
    row(Sticky.ICONS.date, Calendar.when(ev))
    if ev.location and ev.location ~= "" then row(Sticky.ICONS.place, ev.location) end
    local cal = Calendar.calName(plugin, ev)
    if cal ~= "" then row(nil, T(_("Calendar: %1"), cal)) end
    if ev.repeats then row(nil, _("Repeats")) end
    local cut = false
    if ev.notes and ev.notes ~= "" then
        g[#g + 1] = VerticalSpan:new{ width = S(6) }
        local used = g:getSize().h
        local room = h - used - top - pad - S(28)
        if room > S(30) then
            local full = TextBoxWidget:new{ text = ev.notes, face = hand(19), width = tw }
            cut = full:getSize().h > room
            full:free()
            g[#g + 1] = TextBoxWidget:new{ text = ev.notes, face = hand(19), width = tw, height = room,
                height_adjust = false, height_overflow_show_ellipsis = true }
        else
            cut = true
        end
    end
    local canvas = Canvas:new{ width = w, height = h }
    canvas:place(require("gzreader_paper").Ruled:new{ w = w, h = h - pad - S(24), pitch = S(32),
        first = top + g:getSize().h + S(30) }, 0, 0)
    canvas:place(g, pad, top)
    canvas:place(TextWidget:new{ text = foot, face = Font:getFace("cfont", 13), fgcolor = Blitbuffer.COLOR_DARK_GRAY,
        max_width = tw }, pad, h - pad - S(4))
    canvas:place(Line:new{ w = 1, h = h, color = Paper().EDGE }, 0, 0)
    canvas:place(Line:new{ w = 1, h = h, color = Paper().EDGE }, w - 1, 0)
    canvas:place(Line:new{ w = w, h = 1, color = Paper().EDGE }, 0, 0)
    canvas:place(Line:new{ w = w, h = 1, color = Paper().EDGE }, 0, h - 1)
    return canvas, cut
end

function EventCard:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    if Device:hasKeys() then
        local I = Device.input.group
        self.key_events = {
            Close = { { I.Back } },
            Next = { { I.PgFwd } }, Prev = { { I.PgBack } },
            NextR = { { "Right" } }, PrevL = { { "Left" } },
            Full = { { "Press" } },
        }
    end
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self:build()
end

function EventCard:build()
    if self.img then self.img:free(); self.img = nil end
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local ev = self.list[self.at]
    local w, h = math.floor(sw * 0.82), math.floor(sh * 0.56)
    local keys = Touch.keys() or Touch.dpad()
    local foot = WDAY[os.date("*t", self.day).wday] .. " " .. os.date("*t", self.day).day
        .. (#self.list > 1 and (" \u{00B7} " .. T(_("%1 of %2"), self.at, #self.list)) or "")
    local card, cut = cardWidget(self.plugin, ev, w, h, foot)
    self.cut = cut
    self.img = require("gzreader_sticky").image(card, w, h, { angle = -1.3, shade = 0 }, false)
    card:free()
    local hints = {}
    if #self.list > 1 then hints[#hints + 1] = keys and _("\u{25C0} \u{25B6} the other events that day") or _("Swipe: the other events that day") end
    if ev.photos_day then hints[#hints + 1] = keys and _("Press: see the photos") or _("Hold: see the photos")
    elseif ev.note then hints[#hints + 1] = keys and _("Press: open the note") or _("Hold: open the note")
    elseif cut then hints[#hints + 1] = keys and _("Press: all the notes") or _("Hold: all the notes") end
    hints[#hints + 1] = keys and _("Back closes") or _("Tap to close")
    self.hint = table.concat(hints, "  \u{00B7}  ")
end

function EventCard:paintTo(bb, x, y)
    local sw, sh = self.dimen.w, self.dimen.h
    bb:paintRect(x, y, sw, sh, Blitbuffer.COLOR_WHITE)
    local iw, ih = self.img:getWidth(), self.img:getHeight()
    local cx, cy = x + math.floor((sw - iw) / 2), y + math.floor((sh - ih) / 2) - S(20)
    bb:blitFrom(self.img, cx, cy, 0, 0, iw, ih)
    local clip = Paper().Clip:new{}
    clip:paintTo(bb, cx + S(40), cy - S(30))
    local hint = TextBoxWidget:new{ text = self.hint, face = Font:getFace("cfont", 15), width = sw - S(60), alignment = "center" }
    hint:paintTo(bb, x + S(30), cy + ih + S(18))
    hint:free()
end

function EventCard:step(dir)
    if #self.list < 2 then return true end
    self.at = (self.at - 1 + dir) % #self.list + 1
    self:build()
    UIManager:setDirty(self, "ui")
    return true
end

function EventCard:full()
    local ev = self.list[self.at]
    if ev.photos_day then
        -- (a day's photos: the photo window)
        local plugin = self.plugin
        UIManager:close(self)
        CalPhotos().show(plugin, ev)
        return true
    end
    if ev.note then
        -- (one of your notes: opened as the Notes tab opens it)
        local plugin = self.plugin
        UIManager:close(self)
        Log.info("calendar: a note opened from its day")
        require("gzreader_notes").showNote(plugin, ev.note)
        return true
    end
    local TextViewer = require("ui/widget/textviewer")
    UIManager:show(TextViewer:new{ title = ev.title or _("(no title)"),
        text = Calendar.when(ev) .. ((ev.notes and ev.notes ~= "") and ("\n\n" .. ev.notes) or ""), justified = false })
    return true
end

function EventCard:onClose() UIManager:close(self); return true end
function EventCard:onNext() return self:step(1) end
function EventCard:onPrev() return self:step(-1) end
function EventCard:onNextR() return self:step(1) end
function EventCard:onPrevL() return self:step(-1) end
function EventCard:onFull() if self.cut or self.list[self.at].note or self.list[self.at].photos_day then return self:full() end return true end
function EventCard:onTap() return self:onClose() end
function EventCard:onHold() return self:full() end
function EventCard:onSwipe(_arg, ges)
    local d = ges and ges.direction
    if d == "west" then return self:step(1) elseif d == "east" then return self:step(-1) end
    if d == "south" or d == "north" then return self:onClose() end
    return true
end
function EventCard:onShow() UIManager:setDirty(self, "full"); return true end
function EventCard:onCloseWidget()
    if self.img then self.img:free(); self.img = nil end
    UIManager:setDirty(nil, "full")
end

--- An event on an index card. `day`: the day it was opened from (◀ ▶ go
--- through that day's events).
function Calendar.showEvent(plugin, ev, day)
    day = day or dayStart(ev.start)
    local list = Calendar.eventsOn(day)
    local at = 1
    for i, e in ipairs(list) do if e == ev then at = i end end
    if #list == 0 then list = { ev } end
    local card = EventCard:new{ plugin = plugin, list = list, at = at, day = day }
    UIManager:show(card)
    return card
end

---------------------------------------------------------------- layouts

--- One line of an event on the paper: [letter] time · marker · title / place.
local function eventRow(plugin, ev, day, w, h, key)
    local time_w = S(78)
    local build = function(focused)
        local timeText, endText
        if allDayOn(ev, day) then timeText = _("All day")
        else
            timeText = ev.start < day and ("\u{2192} " .. clock(ev.finish)) or clock(ev.start)
            endText = (ev.start >= day and dayStart(ev.finish) == day and ev.finish > ev.start) and clock(ev.finish) or nil
        end
        local bsize = S(22)
        local b = badge(key, bsize)
        local text_w = w - bsize - S(8) - time_w - S(22)
        local title = VerticalGroup:new{ align = "left",
            TextWidget:new{ text = ev.title or _("(no title)"), face = hand(19), max_width = text_w } }
        if ev.location and ev.location ~= "" and h >= S(40) then
            title[#title + 1] = TextWidget:new{ text = ev.location, face = hand(14),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = text_w }
        end
        local times = VerticalGroup:new{ align = "left",
            TextWidget:new{ text = timeText, face = hand(15), max_width = time_w } }
        if endText then
            times[#times + 1] = TextWidget:new{ text = endText, face = hand(12),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = time_w }
        end
        local c = Canvas:new{ width = w, height = h, bg = false }
        c:place(LeftContainer:new{ dimen = Geom:new{ w = w, h = h },
            HorizontalGroup:new{ align = "center",
                HorizontalSpan:new{ width = S(4) },
                b or HorizontalSpan:new{ width = bsize },
                HorizontalSpan:new{ width = S(8) },
                LeftContainer:new{ dimen = Geom:new{ w = time_w, h = h - S(4) }, times },
                marker(ev, h - S(14)),
                HorizontalSpan:new{ width = S(7) }, -- (the marker now takes its own 3 px)
                title,
            } }, 0, 0)
        return Outline:new{ w = w, h = h, on = focused, c }
    end
    return CalItem:new{ w = w, h = h, build = build, shortcut = key,
        callback = function() Calendar.showEvent(plugin, ev, day) end }
end

local function message(canvas, x, y, w, text)
    canvas:place(CenterContainer:new{ dimen = Geom:new{ w = w, h = S(160) },
        TextBoxWidget:new{ text = text, face = hand(20), width = w - S(60), alignment = "center" } }, x, y)
end

local function inRange(day)
    -- (only the holidays: every day has them)
    if Calendar.plugin and not Calendar.hasNetSources(Calendar.plugin) then return true end
    local r = Calendar.range
    -- (your notes are on every day gone by, however far back the calendars are synced)
    if r and day < r.to and Calendar.plugin and (CalNotes().enabled(Calendar.plugin) or CalPhotos().enabled(Calendar.plugin)) then return true end
    return r and day >= dayStart(r.from) and day < r.to
end

local function outOfRangeText()
    return _("Not synced this far.\n\nSettings → Accounts and services → Calendar → Sync range sets how far ahead and back events are kept.")
end

--- The desk, and a planner sheet bound on the left: the desk canvas and the
--- sheet's writing area (x, y, w, h on the desk).
local function plannerSheet(w, h)
    local P = Paper()
    local desk = Canvas:new{ width = w, height = h, bg = P.DESK }
    local sx, sy = S(30), S(6)
    local sw, sh = w - sx - S(14), h - sy - S(10)
    desk:place(P.Sheet:new{ w = sw, h = sh, shadow = 0, bg = Blitbuffer.gray(0.03) }, sx + S(4), sy + S(4))
    desk:place(P.Sheet:new{ w = sw, h = sh, shadow = S(5) }, sx, sy)
    desk:place(P.Coil:new{ side = "left", h = sh - S(12) }, sx - S(22), sy + S(6))
    return desk, sx + S(30), sy + S(8), sw - S(30) - S(12), sh - S(14)
end

--- A planner header: big handwritten label, a small one on the right, a rule.
local function plannerHead(desk, x, y, w, big, small)
    desk:place(TextWidget:new{ text = big, face = hand(32), max_width = w - S(110) }, x, y)
    if small then
        local t = TextWidget:new{ text = small, face = hand(18), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
        desk:place(t, x + w - t:getSize().w, y + S(12))
    end
    desk:place(Line:new{ w = w, h = math.max(2, S(2)), color = Blitbuffer.COLOR_BLACK }, x, y + S(42))
    return y + S(46)
end

--- Agenda: a tear-off day pad. The day on top in big, its events beside it;
--- then the next days with events, as many as fit.
local function renderAgenda(plugin, w, h)
    local P = Paper()
    local desk = Canvas:new{ width = w, height = h, bg = P.DESK }
    local layout, items = {}, {}
    local today = dayStart()
    local px, py = S(20), S(18)
    local pw, ph = w - 2 * px, h - py - S(18)
    desk:place(P.Sheet:new{ w = pw - S(8), h = ph, shadow = 0, bg = Blitbuffer.gray(0.03) }, px + S(4), py + S(8))
    desk:place(P.Sheet:new{ w = pw - S(4), h = ph, shadow = 0 }, px + S(2), py + S(4))
    desk:place(P.Sheet:new{ w = pw, h = ph, shadow = S(3) }, px, py)
    desk:place(P.Binding:new{ w = w - 2 * S(14), h = S(28) }, S(14), S(4))
    desk:place(P.Torn:new{ w = pw - 2, h = S(10) }, px + 1, S(32))
    local ix, iw = px + S(14), pw - 2 * S(14)
    local y = S(52)
    local bottom = py + ph - S(6)
    local row_h = S(46)
    local k = 0
    local day = Calendar.cursor
    local stop = Calendar.range and Calendar.range.to or addDays(day, 60)
    local function addRow(ev, d, x, rw)
        k = k + 1
        local item = eventRow(plugin, ev, d, rw, row_h, KEYS[k])
        desk:place(P.Ruled:new{ w = rw, h = row_h + 1, pitch = row_h, first = row_h }, x, y)
        desk:place(item, x, y)
        layout[#layout + 1] = { item }
        items[#items + 1] = item
        y = y + row_h
    end
    -- the page on top: this day
    local d = os.date("*t", day)
    local evs = inRange(day) and Calendar.eventsOn(day) or {}
    local block_w = S(136)
    local block = VerticalGroup:new{ align = "center",
        TextWidget:new{ text = WEEKDAY[d.wday]:upper(), face = Font:getFace("smalltfont", 14), bold = true },
        TextWidget:new{ text = tostring(d.day), face = hand(96) },
        TextWidget:new{ text = MONTHS[d.month], face = hand(21) },
    }
    if day == today then
        block[#block + 1] = VerticalSpan:new{ width = S(4) }
        local red = tint(Calendar.TODAY_COLOR) -- (a colour screen: a red pill, white words)
        block[#block + 1] = FrameContainer:new{ bordersize = red and 0 or 1, radius = S(10), padding = red and 1 or 0, padding_left = S(8), padding_right = S(8),
            background = red,
            TextWidget:new{ text = _("Today"), face = Font:getFace("cfont", 12), bold = red and true or nil,
                fgcolor = red and Blitbuffer.COLOR_WHITE or nil } }
    end
    local block_h = math.max(block:getSize().h + S(8), S(4) + #evs * row_h)
    desk:place(CenterContainer:new{ dimen = Geom:new{ w = block_w, h = block:getSize().h }, block }, ix, y)
    desk:place(Line:new{ w = 1, h = block_h, color = P.EDGE }, ix + block_w + S(4), y)
    local ey = y
    local rx, rw = ix + block_w + S(12), iw - block_w - S(12)
    if not inRange(day) then
        message(desk, rx, y, rw, outOfRangeText())
    elseif #evs == 0 then
        desk:place(TextWidget:new{ text = _("Nothing planned"), face = hand(20), fgcolor = Blitbuffer.COLOR_DARK_GRAY }, rx + S(10), y + S(40))
    end
    local shown = 0
    for _i, ev in ipairs(evs) do
        if y + row_h > bottom then break end
        addRow(ev, day, rx, rw)
        shown = shown + 1
    end
    y = math.max(ey + block_h, y) + S(10)
    desk:place(P.Dashed:new{ w = iw, h = 1 }, ix, y)
    y = y + S(8)
    -- the next days
    local last = day
    local nd = addDays(day, 1)
    while nd < stop and y + S(34) + row_h <= bottom do
        local devs = Calendar.eventsOn(nd)
        if #devs > 0 then
            desk:place(TextWidget:new{ text = dayLabel(nd, today), face = hand(21), max_width = iw }, ix, y)
            desk:place(Line:new{ w = iw, h = 1, color = P.EDGE }, ix, y + S(28))
            y = y + S(30)
            for _i, ev in ipairs(devs) do
                if y + row_h > bottom then break end
                addRow(ev, nd, ix, iw)
                shown = shown + 1
            end
            y = y + S(6)
        end
        last = nd
        nd = addDays(nd, 1)
    end
    Calendar.agenda_next = addDays(last, 1)
    if shown == 0 and inRange(day) and #evs == 0 and nd >= stop then
        message(desk, ix, y, iw, _("No events in the days ahead.\n\nM → Refresh to sync again."))
    end
    return desk, layout, items
end

--- Columns for overlapping events (greedy).
local function columns(evs)
    local cols, ends = {}, {}
    local groups, gmax, gend = {}, 0, -1
    local group = {}
    for _i, ev in ipairs(evs) do
        if ev.start >= gend and #group > 0 then
            for _j, e in ipairs(group) do groups[e] = gmax end
            group, gmax, ends = {}, 0, {}
        end
        local c = 1
        while ends[c] and ends[c] > ev.start do c = c + 1 end
        ends[c] = ev.finish
        cols[ev] = c
        gmax = math.max(gmax, c)
        gend = math.max(gend, ev.finish)
        group[#group + 1] = ev
    end
    for _j, e in ipairs(group) do groups[e] = gmax end
    return cols, groups
end

--- Day: a planner page: all-day events on top, then the hours.
local function renderDay(plugin, w, h)
    local desk, ax, ay, aw, ah = plannerSheet(w, h)
    local layout, items = {}, {}
    local day = Calendar.cursor
    local d = os.date("*t", day)
    local y0 = plannerHead(desk, ax, ay, aw, WEEKDAY[d.wday] .. ", " .. MONTHS[d.month] .. " " .. d.day,
        day == dayStart() and _("today") or nil)
    if not inRange(day) then message(desk, ax, y0 + S(20), aw, outOfRangeText()); return desk, layout, items end
    local canvas = Canvas:new{ width = aw, height = ay + ah - y0, bg = false }
    desk:place(canvas, ax, y0)
    h = ay + ah - y0
    w = aw
    local evs = Calendar.eventsOn(day)
    local allday, timed = {}, {}
    for _i, ev in ipairs(evs) do
        if allDayOn(ev, day) then allday[#allday + 1] = ev else timed[#timed + 1] = ev end
    end
    local k, y = 0, S(4)
    for _i, ev in ipairs(allday) do
        k = k + 1
        local item = eventRow(plugin, ev, day, w, S(36), KEYS[k])
        canvas:place(item, 0, y)
        layout[#layout + 1] = { item }
        items[#items + 1] = item
        y = y + S(38)
    end
    -- the hours shown: 7 AM to 9 PM, wider if events need it
    local h0, h1 = 7, 21
    for _i, ev in ipairs(timed) do
        local s = os.date("*t", math.max(ev.start, day))
        local e = os.date("*t", math.min(ev.finish, addDays(day, 1) - 1))
        h0 = math.min(h0, s.hour)
        h1 = math.max(h1, e.hour + (e.min > 0 and 1 or 0))
    end
    local top = y + S(6)
    local label_w = S(50)
    local px = (h - top - S(6)) / math.max(1, h1 - h0)
    for hr = h0, h1 do
        local ly = top + math.floor((hr - h0) * px)
        canvas:place(Line:new{ w = w - label_w, h = 1, color = Paper().RULE }, label_w, ly)
        if hr < h1 then
            local lab = (hr % 12 == 0 and 12 or hr % 12) .. (hr < 12 and " AM" or " PM")
            canvas:place(TextWidget:new{ text = lab, face = hand(14), fgcolor = Blitbuffer.COLOR_DARK_GRAY },
                0, ly + S(1))
        end
    end
    -- now
    local now = os.time()
    if day == dayStart(now) then
        local nd = os.date("*t", now)
        local hours = nd.hour + nd.min / 60
        if hours >= h0 and hours <= h1 then
            canvas:place(Line:new{ w = w - label_w, h = S(2), color = Blitbuffer.COLOR_BLACK }, label_w, top + math.floor((hours - h0) * px))
        end
    end
    table.sort(timed, function(a, b) return a.start < b.start end)
    local cols, groups = columns(timed)
    local area_w = w - label_w - S(4)
    for _i, ev in ipairs(timed) do
        local s = math.max(ev.start, day)
        local e = math.min(ev.finish, addDays(day, 1))
        local sd, ed = os.date("*t", s), os.date("*t", e)
        local sh = (s >= addDays(day, 1)) and h1 or (sd.hour + sd.min / 60)
        local eh = (e >= addDays(day, 1)) and 24 or (ed.hour + ed.min / 60)
        local by = top + math.floor((sh - h0) * px) + 1
        local bh = math.max(S(30), math.floor((math.min(eh, h1) - sh) * px) - 2)
        local n = groups[ev] or 1
        local bw = math.floor(area_w / n) - S(3)
        local bx = label_w + S(2) + (cols[ev] - 1) * (bw + S(3))
        k = k + 1
        local key = KEYS[k]
        local build = function(focused)
            local bsize = math.min(S(22), bh - S(6))
            local b = bsize >= S(14) and badge(key, bsize) or nil
            local inner_w = bw - S(15) - (b and (bsize + S(4)) or 0) -- (the marker's 3 px included)
            local label = shortClock(ev.start) .. "  " .. (ev.title or "")
            return FrameContainer:new{
                width = bw, height = bh, padding = S(3), margin = 0,
                bordersize = focused and Size.border.thick or Size.border.thin,
                background = Blitbuffer.COLOR_WHITE,
                HorizontalGroup:new{ align = "top",
                    marker(ev, bh - S(8) - 2 * Size.border.thick),
                    HorizontalSpan:new{ width = S(4) },
                    b or HorizontalSpan:new{ width = 0 },
                    HorizontalSpan:new{ width = b and S(4) or 0 },
                    TextBoxWidget:new{ text = label, face = hand(16), width = math.max(S(20), inner_w),
                        height = math.max(S(16), bh - S(10)), height_adjust = false, height_overflow_show_ellipsis = true },
                },
            }
        end
        local item = CalItem:new{ w = bw, h = bh, build = build, shortcut = key,
            callback = function() Calendar.showEvent(plugin, ev, day) end }
        canvas:place(item, bx, by)
        layout[#layout + 1] = { item }
        items[#items + 1] = item
    end
    if #evs == 0 then
        canvas:place(CenterContainer:new{ dimen = Geom:new{ w = w - label_w, h = S(40) },
            TextWidget:new{ text = _("Nothing planned"), face = hand(20), fgcolor = Blitbuffer.COLOR_DARK_GRAY } },
            label_w, top + math.floor((12 - h0) * px) - S(20))
    end
    return desk, layout, items
end

--- Week: a planner page, a ruled row per day (a letter opens the day).
local function weekRow(plugin, day, w, h, key)
    local today = dayStart()
    local build = function(focused)
        local P = Paper()
        local c = Canvas:new{ width = w, height = h }
        local d = os.date("*t", day)
        local lab_w = S(86)
        -- (a colour screen: today's label on a red tint with its number in red; a weekend's on warm paper)
        local red = day == today and tint(Calendar.TODAY_COLOR) or nil
        local label_bg = day == today and tint(Calendar.TODAY_TINT) or (Calendar.isWeekend(day) and tint(Calendar.WEEKEND_TINT)) or nil
        if label_bg then
            c:place(Line:new{ w = lab_w - S(2), h = h - S(14), color = label_bg, rgb = true }, 0, S(7))
        elseif day == today then
            c:place(Line:new{ w = lab_w - S(2), h = h - S(14), color = P.HIGHLIGHT }, 0, S(7))
        end
        local b = badge(key, S(22))
        local bx = S(2)
        if b then c:place(b, bx, S(7)); bx = bx + S(28) end
        c:place(TextWidget:new{ text = WDAY[d.wday], face = hand(16), fgcolor = red or Blitbuffer.COLOR_DARK_GRAY }, bx, S(4))
        c:place(TextWidget:new{ text = tostring(d.day), face = hand(30), fgcolor = red }, bx, S(22))
        c:place(Line:new{ w = 1, h = h, color = P.EDGE }, lab_w, 0)
        local lx, lw = lab_w + S(10), w - lab_w - S(12)
        local pitch = S(22)
        c:place(P.Ruled:new{ w = w - lab_w - 1, h = h, pitch = pitch, first = pitch + S(3) }, lab_w + 1, 0)
        local evs = Calendar.eventsOn(day)
        local room = math.max(1, math.floor((h - S(4)) / pitch))
        for i, ev in ipairs(evs) do
            local ly = S(2) + (i - 1) * pitch
            if i > room or (i == room and #evs > room) then
                c:place(TextWidget:new{ text = T(_("+%1 more"), #evs - i + 1), face = hand(15), fgcolor = Blitbuffer.COLOR_DARK_GRAY }, lx, ly)
                break
            end
            local t = allDayOn(ev, day) and _("all day") or (ev.start < day and "\u{2192}" or shortClock(ev.start))
            local wash = Calendar.wash(ev)
            if wash then c:place(Line:new{ w = lw, h = pitch - S(6), color = wash, rgb = true }, lx, ly + S(3)) end
            c:place(marker(ev, pitch - S(8)), lx, ly + S(4))
            c:place(TextWidget:new{ text = t, face = hand(14), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = S(56) }, lx + S(7), ly + S(2))
            c:place(TextWidget:new{ text = ev.title or "", face = hand(17), max_width = lw - S(70) }, lx + S(66), ly)
        end
        c:place(Line:new{ w = w, h = 1, color = P.EDGE }, 0, h - 1)
        return Outline:new{ w = w, h = h, on = focused, c }
    end
    return CalItem:new{ w = w, h = h, build = build, shortcut = key, callback = function()
        Calendar.cursor = day
        Calendar.setLayout(plugin, "day", true)
    end }
end

local function weekNumber(t)
    local ok, n = pcall(os.date, "%V", t)
    return ok and tonumber(n) or nil
end

local function renderWeek(plugin, w, h)
    local desk, ax, ay, aw, ah = plannerSheet(w, h)
    local layout, items = {}, {}
    local first = weekStart(Calendar.cursor, Calendar.prefs(plugin).week_start)
    local wn = weekNumber(addDays(first, 3))
    local y = plannerHead(desk, ax, ay, aw, Calendar.periodLabel(plugin), wn and T(_("week %1"), wn) or nil)
    if not inRange(first) and not inRange(addDays(first, 6)) then message(desk, ax, y + S(20), aw, outOfRangeText()); return desk, {}, items end
    local rh = math.floor((ay + ah - y) / 7)
    for i = 0, 6 do
        local row = weekRow(plugin, addDays(first, i), aw, rh, KEYS[i + 1])
        desk:place(row, ax, y + i * rh)
        layout[#layout + 1] = { row }
        items[#items + 1] = row
    end
    return desk, layout, items
end

--- Month: a wall calendar on its hook.
local function monthCell(plugin, day, w, h, dim)
    local today = dayStart()
    local build = function(focused)
        local c = Canvas:new{ width = w, height = h, bg = false }
        local d = os.date("*t", day)
        -- (a colour screen: a weekend's cell on warm paper; today's number white on a red disc)
        local red = day == today and tint(Calendar.TODAY_COLOR) or nil
        local weekend = not dim and Calendar.isWeekend(day) and tint(Calendar.WEEKEND_TINT) or nil
        if weekend then c:place(Line:new{ w = w - 1, h = h - 1, color = weekend, rgb = true }, 0, 0) end
        local num = TextWidget:new{ text = tostring(d.day), face = hand(19),
            fgcolor = red and Blitbuffer.COLOR_WHITE or (dim and Blitbuffer.gray(0.45) or Blitbuffer.COLOR_BLACK) }
        if day == today then
            c:place(FrameContainer:new{ bordersize = red and 0 or math.max(2, S(2)), radius = S(12), padding = red and math.max(2, S(2)) or 0,
                padding_left = S(4) + (red and math.max(2, S(2)) or 0), padding_right = S(4) + (red and math.max(2, S(2)) or 0), background = red, num }, S(1), S(1))
        else
            c:place(num, S(4), S(2))
        end
        local evs = dim and {} or Calendar.eventsOn(day)
        local line_h = S(16)
        local top = S(26)
        local room = math.max(0, math.floor((h - top - S(2)) / line_h))
        for i, ev in ipairs(evs) do
            local ly = top + (i - 1) * line_h
            if i > room or (i == room and #evs > room) then
                c:place(TextWidget:new{ text = T(_("+%1 more"), #evs - i + 1), face = hand(13), fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                    max_width = w - S(6) }, S(4), ly)
                break
            end
            local t = (allDayOn(ev, day) or ev.start < day) and "" or (shortClock(ev.start) .. " ")
            local wash = Calendar.wash(ev)
            if wash then c:place(Line:new{ w = w - S(5), h = line_h - S(2), color = wash, rgb = true }, S(2), ly + S(1)) end
            c:place(marker(ev, line_h - S(4)), S(2), ly + S(2))
            c:place(TextWidget:new{ text = t .. (ev.title or ""), face = hand(14), max_width = w - S(9) }, S(7), ly - S(1))
        end
        return Outline:new{ w = w, h = h, on = focused, c }
    end
    return CalItem:new{ w = w, h = h, build = build, callback = function()
        Calendar.cursor = day
        Calendar.setLayout(plugin, "day", true)
    end }
end

local function renderMonth(plugin, w, h)
    local P = Paper()
    local desk = Canvas:new{ width = w, height = h, bg = P.DESK }
    local layout, items = {}, {}
    local first_day = addMonths(Calendar.cursor, 0)
    local start = weekStart(first_day, Calendar.prefs(plugin).week_start)
    local fd = os.date("*t", first_day)
    local weeks = math.ceil((((fd.wday - Calendar.prefs(plugin).week_start) % 7)
        + os.date("*t", addDays(addMonths(first_day, 1), -1)).day) / 7)
    local sx, sy = S(16), S(30)
    local sw, sh = w - 2 * sx - S(4), h - sy - S(12)
    local hook = P.Hook:new{}
    desk:place(hook, math.floor((w - hook.w) / 2) - S(2), S(6))
    desk:place(P.Sheet:new{ w = sw, h = sh, shadow = S(5) }, sx, sy)
    desk:place(P.Coil:new{ side = "top", w = sw - S(24), gap = S(46) }, sx + S(12), sy - S(16))
    local ix, iw = sx + S(12), sw - S(24)
    local y = sy + S(26)
    desk:place(TextWidget:new{ text = MONTHS[fd.month], face = hand(42) }, ix + S(4), y)
    local yr = TextWidget:new{ text = tostring(fd.year), face = hand(24), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
    desk:place(yr, ix + iw - yr:getSize().w - S(4), y + S(14))
    y = y + S(50)
    local cw = math.floor(iw / 7)
    for i = 0, 6 do
        local wd = (Calendar.prefs(plugin).week_start - 1 + i) % 7 + 1
        desk:place(TextWidget:new{ text = WDAY[wd]:upper(), face = Font:getFace("cfont", 12), bold = true,
            fgcolor = Blitbuffer.COLOR_DARK_GRAY }, ix + i * cw + S(4), y)
    end
    y = y + S(20)
    desk:place(Line:new{ w = cw * 7, h = math.max(2, S(2)), color = Blitbuffer.COLOR_BLACK }, ix, y)
    y = y + S(2)
    local ch = math.floor((sy + sh - S(8) - y) / weeks)
    for r = 0, weeks - 1 do
        local row = {}
        for c = 0, 6 do
            local day = addDays(start, r * 7 + c)
            local cell = monthCell(plugin, day, cw, ch, os.date("*t", day).month ~= fd.month)
            desk:place(cell, ix + c * cw, y + r * ch)
            row[#row + 1] = cell
            items[#items + 1] = cell
        end
        layout[#layout + 1] = row
        desk:place(Line:new{ w = cw * 7, h = 1, color = P.EDGE }, ix, y + (r + 1) * ch - 1)
    end
    for c = 1, 6 do desk:place(Line:new{ w = 1, h = ch * weeks, color = P.EDGE }, ix + c * cw, y) end
    if not inRange(first_day) and not inRange(addDays(addMonths(first_day, 1), -1)) then
        desk:place(FrameContainer:new{ padding = S(10), bordersize = Size.border.thin, background = Blitbuffer.COLOR_WHITE,
            TextBoxWidget:new{ text = outOfRangeText(), face = hand(18), width = w - S(100) } }, S(40), S(160))
    end
    return desk, layout, items
end

local RENDER = { agenda = renderAgenda, day = renderDay, week = renderWeek, month = renderMonth }

--- What the page shows, for the bar at the bottom.
function Calendar.periodLabel(plugin)
    local layout = Calendar.layout or Calendar.prefs(plugin).layout
    local c = Calendar.cursor
    local d = os.date("*t", c)
    if layout == "day" then return WEEKDAY[d.wday] .. ", " .. MONTHS[d.month] .. " " .. d.day end
    if layout == "month" then return MONTHS[d.month] .. " " .. d.year end
    if layout == "week" then
        local first = weekStart(c, Calendar.prefs(plugin).week_start)
        local last = addDays(first, 6)
        local a, b = os.date("*t", first), os.date("*t", last)
        if a.month == b.month then return MON[a.month] .. " " .. a.day .. " \u{2013} " .. b.day end
        return MON[a.month] .. " " .. a.day .. " \u{2013} " .. MON[b.month] .. " " .. b.day
    end
    return T(_("Agenda from %1"), dayLabel(c, dayStart()))
end

---------------------------------------------------------------- the tab

local function drawBoard(m)
    local old_dimen = m.dimen and m.dimen:copy()
    m.item_group:clear()
    m.page_info:resetLayout()
    m.return_button:resetLayout()
    m.content_group:resetLayout()
    m.items_per_page = 1
    m:_recalculateDimen(false)
    local w, h = m.item_dimen.w, m.available_height
    local layout = Calendar.layout or Calendar.prefs(m.plugin).layout
    -- the paper draws what's shown (the month's name, the week, the day);
    -- ZenOS hides KOReader's page bar on single-page tab views
    local canvas, focus, items = RENDER[layout](m.plugin, w, h)
    m.item_group[1] = canvas
    m.layout = focus
    m.cal_items = items
    m.page, m.page_num = 1, 1
    if #focus > 0 then
        pcall(m.updatePageInfo, m, 1)
    end
    -- the bar at the bottom: what's shown, ‹ › go back and forth
    pcall(function()
        m.page_info_text:setText(Calendar.periodLabel(m.plugin))
        m.page_info_text:enable()
        m.page_info_left_chev:show(); m.page_info_left_chev:enable()
        m.page_info_right_chev:show(); m.page_info_right_chev:enable()
        if m.page_info_first_chev then m.page_info_first_chev:hide() end
        if m.page_info_last_chev then m.page_info_last_chev:hide() end
        m.page_info:resetLayout()
    end)
    m:mergeTitleBarIntoLayout()
    UIManager:setDirty(m.show_parent, function()
        return "ui", old_dimen and old_dimen:combine(m.dimen) or m.dimen
    end)
end

Calendar.Board = Menu:extend{}

function Calendar.Board:updateItems() return drawBoard(self) end

function Calendar.Board:onNextPage() Calendar.move(self.plugin, 1); return true end
function Calendar.Board:onPrevPage() Calendar.move(self.plugin, -1); return true end
function Calendar.Board:onGotoPage() return true end
function Calendar.Board:onFirstPage() return true end
function Calendar.Board:onLastPage() return true end

function Calendar.Board:onSelectByShortCut(_arg, keyevent)
    local k = keyevent and keyevent.key
    if k == "N" then Calendar.today(self.plugin); return true end
    if k == "M" then Calendar.showOptions(self.plugin); return true end
    for _i, item in ipairs(self.cal_items or {}) do
        if item.shortcut == k then item:onTapSelect(); return true end
    end
    return true
end

function Calendar.Board:onMenuSelect() return true end

function Calendar.redraw()
    local b = Calendar.board
    if b and not b._gz_closed then b:updateItems() end
end

--- ◀ ▶: the next / previous day, week or month (Agenda: the next days).
function Calendar.move(plugin, dir)
    local layout = Calendar.layout or Calendar.prefs(plugin).layout
    local c = Calendar.cursor
    if layout == "day" then Calendar.cursor = addDays(c, dir)
    elseif layout == "week" then Calendar.cursor = addDays(c, 7 * dir)
    elseif layout == "month" then Calendar.cursor = addMonths(c, dir)
    else
        if dir > 0 then
            table.insert(Calendar.history, c)
            Calendar.cursor = Calendar.agenda_next or addDays(c, 7)
        else
            Calendar.cursor = table.remove(Calendar.history) or addDays(c, -7)
        end
    end
    Calendar.redraw()
end

function Calendar.today(plugin)
    local layout = Calendar.layout or Calendar.prefs(plugin).layout
    Calendar.cursor = layout == "month" and addMonths(dayStart(), 0) or dayStart()
    Calendar.history = {}
    Calendar.redraw()
end

--- Switch layouts (keep the day you're on; a month shows its first day's month).
function Calendar.setLayout(plugin, layout, keep_day)
    Calendar.layout = layout
    Calendar.history = {}
    if layout == "month" then Calendar.cursor = addMonths(Calendar.cursor or dayStart(), 0)
    elseif not keep_day and (Calendar.cursor or 0) < dayStart() and layout ~= "day" then Calendar.cursor = dayStart() end
    Calendar.redraw()
end

function Calendar.keyedDialog(title, rows)
    local dialog = ButtonDialog:new{ title = title, buttons = rows }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

function Calendar.showOptions(plugin)
    local dialog
    local function run(fn) return function() UIManager:close(dialog); fn() end end
    local cur = Calendar.layout or Calendar.prefs(plugin).layout
    local rows = {}
    for _i, id in ipairs(Calendar.LAYOUTS) do
        rows[#rows + 1] = { { text = LAYOUT_NAMES[id] .. (cur == id and "  \u{2713}" or ""), align = "left",
            callback = run(function() Calendar.setLayout(plugin, id) end) } }
    end
    if #Calendar.writable(plugin) > 0 then
        rows[#rows + 1] = { { text = _("New event"), align = "left", callback = run(function() Calendar.newEvent(plugin) end) } }
    end
    rows[#rows + 1] = { { text = _("Today"), align = "left", callback = run(function() Calendar.today(plugin) end) } }
    rows[#rows + 1] = { { text = _("Refresh"), align = "left", callback = run(function()
        require("gzreader_net").run(function()
            Calendar.refresh(plugin, function(ok, err)
                Calendar.redraw()
                if not ok then info(describe(err)) end
            end)
        end, { reason = "calendar" })
    end) } }
    rows[#rows + 1] = { { text = _("Calendar settings"), align = "left", callback = run(function() Calendar.showSettings(plugin) end) } }
    local synced = Calendar.cached_at and T(_("Synced %1"), os.date("%b %d, ", Calendar.cached_at) .. clock(Calendar.cached_at)) or _("Not synced yet")
    dialog = Calendar.keyedDialog(_("Calendar") .. "\n" .. synced, rows)
end

--- Settings → Accounts and services → Calendar, from the tab (M → Calendar
--- settings): ZenOS's own Settings page opened there (the same rows,
--- Calendar.settingsItems), like every other settings page. The calendar is
--- drawn again when Settings closes (layout, week start, calendars shown…).
Calendar.SETTINGS_PATH = { _("Accounts and services"), _("Calendar") }

function Calendar.showSettings(plugin)
    local ok, page = pcall(function()
        local zen = require("gzreader_tabs").zen()
        if not zen then return nil end
        local path = {}
        for i, text in ipairs(Calendar.SETTINGS_PATH) do path[i] = { key = "text", value = text } end
        return require("modules/settings/zen_settings_page").show(zen, { path = path })
    end)
    if ok and type(page) == "table" then
        if not page._gz_calendar_redraw then
            page._gz_calendar_redraw = true
            local orig = page.onCloseWidget
            page.onCloseWidget = function(p, ...)
                UIManager:nextTick(function() Calendar.redraw() end)
                if orig then return orig(p, ...) end
            end
        end
        return page
    end
    if not ok then require("gzreader_log").warn("calendar: settings page:", tostring(page)) end
    return Calendar.showSettingsMenu(plugin)
end

--- Without ZenOS's Settings (it didn't load): the same rows as KOReader's
--- menu, one tab (it needs an icon) in a centered container.
function Calendar.showSettingsMenu(plugin)
    local TouchMenu = require("ui/widget/touchmenu")
    local container = CenterContainer:new{ ignore = "height", dimen = Screen:getSize() }
    local items = Calendar.settingsItems(plugin)
    items.icon = "appbar.settings"
    local menu = TouchMenu:new{
        width = Screen:getWidth(),
        last_index = 1,
        tab_item_table = { items },
        show_parent = container,
    }
    container[1] = menu
    menu.close_callback = function()
        UIManager:close(container)
        Calendar.redraw()
    end
    UIManager:show(container)
end

--- The Calendar tab (the tab bar's Calendar button).
function Calendar.show(plugin)
    require("gzreader_tabs").closeOthers(Calendar.TAB_ID)
    if Calendar.board and not Calendar.board._gz_closed then
        Calendar.redraw()
        return Calendar.board
    end
    Calendar.plugin = plugin
    CalNotes().reset() -- (your notes read afresh)
    CalPhotos().asked = {} -- (a month that couldn't be counted is asked for again)
    if not Calendar.hasSources(plugin) then return Calendar.showConnect(plugin) end
    if not Calendar.events then Calendar.loadCache() end
    Calendar.layout = Calendar.layout or Calendar.prefs(plugin).layout
    if not Calendar.cursor then
        Calendar.cursor = Calendar.layout == "month" and addMonths(dayStart(), 0) or dayStart()
    end
    local over_name, nav_id = require("gzreader_tabs").frame(Calendar.TAB_ID)
    local menu = Calendar.Board:new{
        title = _("Calendar"),
        subtitle = Touch.text(_("N today  \u{00B7}  M more  \u{00B7}  \u{25C0} \u{25B6} page keys"), _("N today  \u{00B7}  M more  \u{00B7}  \u{25C0} \u{25B6} page keys"),
            _("Menu: new event, today, layouts, refresh  \u{00B7}  \u{25C0} \u{25B6} page keys")),
        item_table = { { text = "" } },
        covers_fullscreen = true, is_borderless = true, is_popout = false, title_bar_fm_style = true,
        -- (over a book: full screen, no tab bar: gzreader_tabs.lua's Tabs.frame)
        name = over_name, _gz_navbar_tab_id = nav_id,
        plugin = plugin,
    }
    menu._gz_navbar_tab_id = Calendar.TAB_ID
    menu.key_events.LeftButtonTap = nil
    if Touch.dpad() then
        -- Kindle 4: no letter keys; Menu opens the options (today, layouts…)
        menu.key_events.GzOptions = { { "Menu" } }
        menu.onGzOptions = function() Calendar.showOptions(plugin); return true end
    end
    local orig_close = menu.onCloseWidget
    menu.onCloseWidget = function(m, ...)
        m._gz_closed = true
        if Calendar.board == m then Calendar.board = nil end
        if orig_close then return orig_close(m, ...) end
    end
    Calendar.board = menu
    menu:updateItems()
    pcall(require("gzreader_tabs").decorate, menu, _("Calendar"))
    local chips = {
        { "\u{25C0}", function() Calendar.move(plugin, -1) end },
        { _("Today"), function() Calendar.today(plugin) end },
        { "\u{25B6}", function() Calendar.move(plugin, 1) end },
    }
    if #Calendar.writable(plugin) > 0 then chips[#chips + 1] = { _("+ New"), function() Calendar.newEvent(plugin) end } end
    chips[#chips + 1] = { _("More"), function() Calendar.showOptions(plugin) end }
    Touch.actionRow(menu, chips)
    UIManager:show(menu)
    Calendar.syncOnOpen(plugin)
    return menu
end

---------------------------------------------------------------- new events

--- The CalDAV calendars a new event can go in: the ones shown, not refused
--- as read-only. { {index = its number in events' `cal`, cal = the stored entry} }.
--- None while syncing through a computer (no Wi-Fi to send it with).
function Calendar.writable(plugin)
    local out = {}
    if require("gzreader_net").usb then return out end
    if not Calendar.client(plugin):isConnected() then return out end
    for i, c in ipairs(plugin.store.caldav.calendars or {}) do
        if c.enabled ~= false and not c.read_only then out[#out + 1] = { index = i, cal = c } end
    end
    return out
end

local MONTH_NO = { jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12 }
local WDAY_NO = { sun = 1, mon = 2, tue = 3, wed = 4, thu = 5, fri = 6, sat = 7 }

local function trim(v) return (tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

--- A day as the form shows it: "Dec 20, 2026".
function Calendar.dateText(day)
    local d = os.date("*t", day)
    return MON[d.month] .. " " .. d.day .. ", " .. d.year
end

--- A typed date: "2026-12-20", "12/20", "12/20/26", "Dec 20", "20 December 2026",
--- "Fri Dec 20", "today", "tomorrow", "Friday" (the next one, today included).
--- Without a year: this year, or next year if that's over a month ago. The
--- day's start, or nil (`today` is today's start).
function Calendar.parseDate(s, today)
    s = trim(s):lower():gsub(",", " "):gsub("%s+", " ")
    if s == "" then return nil end
    if s == "today" then return today end
    if s == "tomorrow" then return addDays(today, 1) end
    local now = os.date("*t", today)
    local y, m, d = s:match("^(%d%d%d%d)[-/.](%d%d?)[-/.](%d%d?)$")
    if not y then
        local a, b, c = s:match("^(%d%d?)/(%d%d?)/?(%d*)$")
        m, d, y = a, b, c
    end
    if not m then
        local mn, dd, yy = s:match("^(%a+)%.? (%d%d?)%a* ?(%d*)$")
        if not mn then
            local dd2, mn2, yy2 = s:match("^(%d%d?)%a* (%a+)%.? ?(%d*)$")
            dd, mn, yy = dd2, mn2, yy2
        end
        m = mn and #mn >= 3 and MONTH_NO[mn:sub(1, 3)]
        d, y = dd, yy
    end
    if not m then
        -- a weekday: alone, the next one; before a date ("Fri Dec 20"), skipped
        local first, rest = s:match("^(%a+) (.+)$")
        if first and #first >= 3 and WDAY_NO[first:sub(1, 3)] then return Calendar.parseDate(rest, today) end
        if #s >= 3 and WDAY_NO[s:sub(1, 3)] and s:match("^%a+$") then
            return addDays(today, (WDAY_NO[s:sub(1, 3)] - now.wday) % 7)
        end
        return nil
    end
    m, d = tonumber(m), tonumber(d)
    y = tonumber(y ~= "" and y or nil)
    if y and y < 100 then y = 2000 + y end
    local guessed = not y
    y = y or now.year
    if not (m and d) or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    local t = os.time{ year = y, month = m, day = d, hour = 0 }
    local back = os.date("*t", t)
    if back.day ~= d or back.month ~= m then return nil end -- (Feb 30)
    if guessed and t < addDays(today, -31) then t = os.time{ year = y + 1, month = m, day = d, hour = 0 } end
    return t
end

-- one clock time: "9", "9:30", "930", "14:00", "9am", "9:30 p.m.", "noon", "midnight" → h, m, "a" | "p" | nil
local function clockOf(tok)
    tok = tok:lower():gsub("[%s%.]", "")
    if tok == "noon" then return 12, 0, nil end
    if tok == "midnight" then return 0, 0, nil end
    local h, m, ap = tok:match("^(%d%d?):?(%d%d)([ap]?)m?$")
    if not h then
        h, ap = tok:match("^(%d%d?)([ap]?)m?$")
        m = "0"
    end
    h, m = tonumber(h), tonumber(m)
    if not h or m > 59 then return nil end
    if ap == "" then ap = nil end
    if (ap and (h < 1 or h > 12)) or h > 23 then return nil end
    return h, m, ap
end

local function hour24(h, ap)
    if ap == "a" then return h == 12 and 0 or h end
    if ap == "p" then return h < 12 and h + 12 or h end
    return h
end

--- A typed time or range: "2pm", "9:30-10:15", "7pm to 9pm", "2-3pm", "11-1pm".
--- Without am/pm, 24-hour; one am/pm counts for both ends where it can.
--- Returns start minutes, end minutes or nil (from midnight; an end before the
--- start is the next day's), or nil if it isn't a time.
function Calendar.parseTime(s)
    s = trim(s):lower():gsub("\u{2013}", "-"):gsub("\u{2014}", "-"):gsub("%s+to%s+", "-")
    if s == "" then return nil end
    local a, b = s:match("^(.-)%s*%-%s*(.+)$")
    if not a then a = s end
    local h1, m1, ap1 = clockOf(a)
    if not h1 then return nil end
    if not b then return hour24(h1, ap1) * 60 + m1 end
    local h2, m2, ap2 = clockOf(b)
    if not h2 then return nil end
    if ap2 and not ap1 and h1 <= 12 then
        -- "2-3pm": the start in the afternoon too; "11-1pm": the morning
        ap1 = ap2
        if hour24(h1, ap1) * 60 + m1 > hour24(h2, ap2) * 60 + m2 then ap1 = ap2 == "p" and "a" or "p" end
    elseif ap1 and not ap2 and h2 <= 12 then
        ap2 = ap1
        if hour24(h2, ap2) * 60 + m2 <= hour24(h1, ap1) * 60 + m1 then ap2 = ap1 == "a" and "p" or "a" end
    end
    return hour24(h1, ap1) * 60 + m1, hour24(h2, ap2) * 60 + m2
end

--- The form's fields { title, date, time, where } as an event
--- { title, start, finish, all_day, location }, or nil, what to fix.
--- An empty date is `default_day`; an empty time, all day; no end, an hour.
function Calendar.parseNew(fields, today, default_day)
    local title = trim(fields[1])
    if title == "" then return nil, _("Give the event a name.") end
    local day = Calendar.parseDate(fields[2], today)
    if not day then
        if trim(fields[2]) ~= "" then return nil, _("That date isn't one GZreader reads: try 12/20, Dec 20, Friday or tomorrow.") end
        day = default_day or today
    end
    local ev = { title = title, location = trim(fields[4]) ~= "" and trim(fields[4]) or nil }
    if trim(fields[3]) == "" then
        ev.all_day, ev.start, ev.finish = true, day, addDays(day, 1)
        return ev
    end
    local from, to = Calendar.parseTime(fields[3])
    if not from then return nil, _("That time isn't one GZreader reads: try 2pm, 9:30-10:15 or 7pm to 9pm. Leave it empty for all day.") end
    local d = os.date("*t", day)
    ev.start = os.time{ year = d.year, month = d.month, day = d.day, hour = math.floor(from / 60), min = from % 60 }
    if not to then
        ev.finish = ev.start + 3600
    elseif to == from then
        return nil, _("The event ends when it starts: give an end time after the start, or just the start.")
    else
        ev.finish = os.time{ year = d.year, month = d.month, day = d.day + (to < from and 1 or 0), hour = math.floor(to / 60), min = to % 60 }
    end
    return ev
end

--- The day a new event starts on when no date is typed: the day shown in Day;
--- otherwise today when it's on the page, else the page's first day.
function Calendar.defaultNewDay(plugin)
    local today = dayStart()
    local c = Calendar.cursor or today
    local layout = Calendar.layout or Calendar.prefs(plugin).layout
    if layout == "day" then return c end
    local from, to = c, addDays(c, 7)
    if layout == "week" then from = weekStart(c, Calendar.prefs(plugin).week_start); to = addDays(from, 7)
    elseif layout == "month" then to = addMonths(c, 1) end
    if today >= from and today < to then return today end
    if layout == "agenda" and c < today then return today end
    return from
end

local function byTime(a, b)
    if a.start ~= b.start then return a.start < b.start end
    if (a.all_day and 1 or 0) ~= (b.all_day and 1 or 0) then return a.all_day == true end
    return (a.title or "") < (b.title or "")
end

--- A new event shown at once (and kept with the synced ones until the next sync brings it).
function Calendar.addLocal(ev, cal_index)
    Calendar.events = Calendar.events or {}
    local e = { uid = ev.uid, title = ev.title, location = ev.location, notes = ev.notes,
        all_day = ev.all_day or nil, start = ev.start, finish = ev.finish, cal = cal_index }
    local list, at = Calendar.events, #Calendar.events + 1
    for i, other in ipairs(list) do
        if byTime(e, other) then at = i; break end
    end
    table.insert(list, at, e)
    if Calendar.range then
        CalDAV.saveCache({ at = Calendar.cached_at or os.time(), from = Calendar.range.from, to = Calendar.range.to, events = list })
    end
    return e
end

function Calendar.describeAdd(err)
    if err == "read_only" then return _("That calendar doesn't take new events from this account (it's read-only, or shared with you to look at).") end
    if err == "redirected_away" then return _("The calendar server sent the event somewhere else; GZreader didn't follow it.") end
    return describe(err)
end

--- Send a new event to its calendar (Wi-Fi on if needed), then show it.
--- `typed` is the form's text, kept if it couldn't be sent.
function Calendar.saveNew(plugin, choice, ev, typed)
    ev.uid = ev.uid or CalDAV.newUid()
    local store, href = plugin.store.caldav, choice.cal.href
    local function keep() Calendar.draft = { fields = typed, href = href } end
    require("gzreader_net").run(function()
        require("gzreader_async").run({}, function()
            return CalDAV:new(store):createEvent(href, ev)
        end, function(res, err)
            if type(res) ~= "table" then
                if err == "read_only" then choice.cal.read_only = true; plugin:save() else keep() end
                info(Calendar.describeAdd(err) .. (err ~= "read_only" and ("\n\n" .. _("What you typed is kept: New event opens with it.")) or ""))
                return
            end
            Calendar.draft = nil
            Calendar.prefs(plugin).new_event_cal = href
            plugin:save()
            Calendar.addLocal(res, choice.index)
            Calendar.redraw()
            info(T(_("Added to %1:\n%2\n%3"), choice.cal.name or "", res.title or "", Calendar.when(res)), 4)
        end, "calendar: new event", { timeout = 60 })
    end, { reason = "adding an event" })
end

--- The form: what, date, time (empty: all day), where.
function Calendar.eventForm(plugin, choice, fields)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    fields = fields or {}
    local d
    d = MultiInputDialog:new{
        title = T(_("New event in %1"), choice.cal.name or _("Calendar")),
        fields = {
            { description = _("What"), text = fields[1] or "", hint = _("Dentist") },
            { description = _("Date"), text = fields[2] or Calendar.dateText(Calendar.defaultNewDay(plugin)),
                hint = _("12/20, Dec 20, Friday, tomorrow") },
            { description = _("Time (empty: all day)"), text = fields[3] or "", hint = _("2pm, 9:30-10:15, 7pm to 9pm") },
            { description = _("Where"), text = fields[4] or "" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local typed = d:getFields()
                local today = dayStart()
                local ev, err = Calendar.parseNew(typed, today, Calendar.defaultNewDay(plugin))
                if not ev then return info(err) end -- (the form stays open to fix it)
                UIManager:close(d)
                Calendar.saveNew(plugin, choice, ev, typed)
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

--- New event: which calendar (when there's more than one), then the form.
function Calendar.newEvent(plugin)
    local cals = Calendar.writable(plugin)
    if #cals == 0 then
        if require("gzreader_net").usb then return info(_("New events are sent over Wi-Fi: add them on your computer or phone, and they come with the next sync.")) end
        return info(_("New events go in a calendar of a CalDAV account: connect one in Settings → Accounts and services → Calendar."))
    end
    local draft = Calendar.draft
    if draft then
        for _i, c in ipairs(cals) do
            if c.cal.href == draft.href then return Calendar.eventForm(plugin, c, draft.fields) end
        end
    end
    if #cals == 1 then return Calendar.eventForm(plugin, cals[1]) end
    local last = Calendar.prefs(plugin).new_event_cal
    local dialog
    local rows = {}
    for _i, c in ipairs(cals) do
        rows[#rows + 1] = { { text = (c.cal.name or "?") .. (c.cal.href == last and "  \u{2713}" or ""), align = "left",
            callback = function() UIManager:close(dialog); Calendar.eventForm(plugin, c) end } }
    end
    dialog = Calendar.keyedDialog(_("New event in which calendar?"), rows)
    return dialog
end

---------------------------------------------------------------- connecting

--- Check an address, user name and password, find the calendars, keep them.
--- Returns ok, err (to show).
function Calendar.connect(plugin, server_input, username, password)
    local server = CalDAV.normalizeServer(server_input)
    username = (username or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if not server then return false, _("That address doesn't look right.") end
    if username == "" or not password or password == "" then return false, _("Enter your user name and password (an app password if your server has them).") end
    local found, err = CalDAV:new{ server = server, username = username, password = password }:discover()
    local Lan = require("gzreader_lan")
    if not found and err == "unreachable" and Lan.plainRetry(server_input) then
        local plain = server:gsub("^https://", "http://")
        local t2 = CalDAV:new{ server = plain, username = username, password = password }
        local f2, e2 = t2:discover()
        if f2 or e2 ~= "unreachable" then found, err, server = f2, e2, plain end
    end
    Log.info("calendar: connecting to", server, found and (#found.calendars .. " calendars") or ("failed: " .. tostring(err)))
    if not found then
        if err == "unauthorized" then return false, _("The server didn't accept that user name and password.") end
        if err == "unreachable" and not server_input:match("^%s*https?://") and not Lan.isPrivate(server) then return false, Lan.noHttpsText() end
        if err == "unreachable" then return false, _("Couldn't reach a server at that address.") end
        if err == "redirected_away" then return false, _("That server sends calendar sign-ins on to another site, so GZreader didn't follow it (your password would go there). Use the address of the CalDAV server itself.") end
        return false, T(_("No calendars found there (%1)."), tostring(err))
    end
    if #found.calendars == 0 then return false, _("Signed in, but there are no calendars with events in this account.") end
    local old = plugin.store.caldav or {}
    local enabled = {}
    for _i, c in ipairs(old.calendars or {}) do enabled[c.href] = c.enabled end
    for _i, c in ipairs(found.calendars) do
        if old.server == server and enabled[c.href] ~= nil then c.enabled = enabled[c.href] else c.enabled = true end
    end
    plugin.store.caldav = { server = server, username = username, password = password, home = found.home,
        calendars = found.calendars }
    plugin:save()
    if old.server ~= server or old.username ~= username then
        os.remove(CalDAV.cachePath())
        Calendar.events, Calendar.cached_at, Calendar.range = nil, nil, nil
    end
    return true
end

local function connected(plugin)
    if Calendar.connect_menu then UIManager:close(Calendar.connect_menu); Calendar.connect_menu = nil end
    if Calendar.board then UIManager:close(Calendar.board) end
    local n = #((plugin.store.caldav or {}).calendars or {})
    info(T(_("Connected: %1 calendars."), n), 3)
    Calendar.cached_at = nil
    Calendar.show(plugin)
end

---------------------------------------------------------------- calendar links

--- "Name | link" or "link" lines (blank lines and # comments skipped): { {url, name} }.
function Calendar.parseLinkLines(text)
    local out = {}
    for line in ((text or "") .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" and not line:match("^#") then
            local name, url = line:match("^(.-)%s*|%s*(%S+)$")
            if not url then url = line end
            out[#out + 1] = { url = url, name = (name and name ~= "") and name or nil }
        end
    end
    return out
end

--- Fetch a calendar link to check it. Returns url (normalized; http when a
--- webcal:// server has no HTTPS), { name, count } or nil, err (to show).
function Calendar.checkFeed(raw)
    local url = CalDAV.normalizeFeed(raw)
    if not url then return nil, _("not a link") end
    local today = dayStart()
    local res, err = CalDAV.fetchFeed(url, today, addDays(today, 31))
    if not res and err == "unreachable" and tostring(raw):match("^%s*[Ww][Ee][Bb][Cc][Aa][Ll]://")
            and require("gzreader_lan").isPrivate(url) then
        -- webcal:// is plain HTTP on some (older) servers: only tried on the home
        -- network (a calendar link is secret; anywhere else, type http://)
        local plain = url:gsub("^https://", "http://")
        local r2, e2 = CalDAV.fetchFeed(plain, today, addDays(today, 31))
        if r2 or e2 ~= "unreachable" then res, err, url = r2, e2, plain end
    end
    if not res then
        Log.warn("calendar: link not usable:", CalDAV.feedLabel(url), tostring(err))
        return nil, describe(err), url
    end
    return url, res
end

--- A short id for a calendar link (the phone page edits links by it).
function Calendar.feedId(f)
    if not f.id then
        f.id = require("gzreader_pairserver").randomToken(4)
    end
    return f.id
end

--- The events are numbered by calendar: after a change in the list, all are fetched again.
function Calendar.calendarsChanged()
    os.remove(CalDAV.cachePath())
    Calendar.events, Calendar.cached_at, Calendar.range = nil, nil, nil
end

--- Add calendar links, checking each by fetching it (on the screen's
--- thread: from the phone page, typing or calendars.txt).
--- Returns results { {label, ok, name, count, err} }.
function Calendar.addFeeds(plugin, entries)
    local feeds = Calendar.feeds(plugin)
    local results = {}
    for _i, e in ipairs(entries) do
        local url = CalDAV.normalizeFeed(e.url)
        if not url then
            results[#results + 1] = { label = e.name or _("(not a link)"), ok = false, err = _("not a link") }
        else
            local dup
            for _j, f in ipairs(feeds) do if f.url == url then dup = f end end
            if dup then
                results[#results + 1] = { label = Calendar.feedName(dup), ok = true, note = _("already added") }
            else
                local got, res, failed_url = Calendar.checkFeed(e.url)
                if got then
                    local f = { url = got, name = e.name, own_name = res.name, enabled = true }
                    feeds[#feeds + 1] = f
                    results[#results + 1] = { label = Calendar.feedName(f), ok = true, count = res.count }
                    Log.info("calendar: added", CalDAV.feedLabel(got), res.count, "events")
                else
                    local where = failed_url or url
                    results[#results + 1] = { label = e.name or (where:match("^https?://([^/?#]+)") or "?"), ok = false,
                        err = res }
                end
            end
        end
    end
    plugin:save()
    Calendar.cached_at = nil
    return results
end

function Calendar.resultsText(results)
    local lines = {}
    for _i, r in ipairs(results) do
        if r.ok then
            lines[#lines + 1] = "\u{2713} " .. r.label .. (r.note and (" (" .. r.note .. ")")
                or (r.count and (" (" .. T(_("%1 events"), r.count) .. ")") or ""))
        else
            lines[#lines + 1] = "\u{2717} " .. r.label .. ": " .. tostring(r.err)
        end
    end
    return table.concat(lines, "\n")
end

local function added(plugin, results)
    local any = false
    for _i, r in ipairs(results) do if r.ok then any = true end end
    UIManager:show(InfoMessage:new{ text = Calendar.resultsText(results), timeout = any and 5 or nil })
    if not any then return end
    if Calendar.connect_menu then UIManager:close(Calendar.connect_menu); Calendar.connect_menu = nil end
    if Calendar.board then UIManager:close(Calendar.board) end
    Calendar.events, Calendar.cached_at = nil, nil
    os.remove(CalDAV.cachePath())
    Calendar.show(plugin)
end
Calendar.afterAdd = added

--- Where calendars.txt is looked for: the GZreader folder, then the USB drive's top.
function Calendar.linkFiles(plugin)
    local out = {}
    local ok, dir = pcall(plugin.libraryDir, plugin)
    if ok and dir then
        out[#out + 1] = dir .. "/calendars.txt"
        out[#out + 1] = (dir:gsub("/[^/]+/?$", "")) .. "/calendars.txt"
    end
    out[#out + 1] = "/mnt/us/calendars.txt"
    return out
end

--- Add the links in calendars.txt (one per line, "Name | link" for a name).
function Calendar.importFile(plugin)
    for _i, path in ipairs(Calendar.linkFiles(plugin)) do
        local f = io.open(path, "rb")
        if f then
            local text = f:read("*a")
            f:close()
            local entries = Calendar.parseLinkLines(text)
            if #entries == 0 then return nil, T(_("%1 has no links in it."), path) end
            return Calendar.addFeeds(plugin, entries), path
        end
    end
    return nil, _("No calendars.txt found. Put one in the GZreader folder or at the top of the Kindle's USB drive: one calendar link per line (\"Name | link\" to give it a name).")
end

local function checking(n)
    local m = require("gzreader_noticebar").message(InfoMessage, { text = n > 1 and T(_("Checking %1 calendar links…"), n) or _("Checking the calendar link…"), held = true })
    UIManager:show(m)
    UIManager:forceRePaint()
    return m
end

function Calendar.importFileUI(plugin)
    require("gzreader_net").run(function()
        local m = checking(1)
        local results, where = Calendar.importFile(plugin)
        UIManager:close(m)
        if not results then return info(where) end
        added(plugin, results)
    end, { reason = "calendar links" })
end

function Calendar.typeAddLink(plugin)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local d
    d = MultiInputDialog:new{
        title = _("Add a calendar link"),
        fields = {
            { description = _("Link (webcal:// or https://…ics)"), text = "", hint = "webcal://calendar.example.com/…" },
            { description = _("Name (optional)"), text = "" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                require("gzreader_net").run(function()
                    local m = checking(1)
                    local results = Calendar.addFeeds(plugin, { { url = f[1], name = f[2] ~= "" and f[2] or nil } })
                    UIManager:close(m)
                    added(plugin, results)
                end, { reason = "calendar links" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- The phone page (gzreader_phone.lua), at Calendar: links, the CalDAV
--- account, editing the calendars there are. Back in the Calendar tab
--- afterwards when it was opened there.
local function phonePage(plugin)
    require("gzreader_phone").open(plugin, { section = "calendar", on_close = function(changes)
        if not changes.calendar then return end
        Calendar.calendarsChanged()
        if not (Calendar.connect_menu or Calendar.board) then return end
        if Calendar.connect_menu then UIManager:close(Calendar.connect_menu); Calendar.connect_menu = nil end
        if Calendar.board then UIManager:close(Calendar.board) end
        if Calendar.hasSources(plugin) then Calendar.show(plugin) end
    end })
end
Calendar.qrAddLinks = phonePage

--- Remove a calendar link (its events go at the next sync).
function Calendar.removeFeed(plugin, index)
    local feeds = Calendar.feeds(plugin)
    local f = table.remove(feeds, index)
    plugin:save()
    if f then Log.info("calendar: removed", CalDAV.feedLabel(f.url)) end
    -- events are numbered by calendar: the kept ones are fetched again
    os.remove(CalDAV.cachePath())
    Calendar.events, Calendar.cached_at, Calendar.range = {}, nil, nil
end

--- The Calendar tab before any calendar is added: the ways to add some
--- (ZenOS rows: short labels, the explanation behind About).
function Calendar.connectItems(plugin)
    local Rows = require("gzreader_rows")
    if require("gzreader_net").usb then
        -- no Wi-Fi: the sync page brings the calendars (gzreader_usbsync.lua)
        return Rows.mark({
            { text = _("Sync with computer"), gz_icon = Rows.FILE.usb, callback = function() require("gzreader_usbsync").show(plugin) end },
            Rows.about(_("About calendars"), _("Calendars come through your computer: add calendar links, a CalDAV account or .ics files on the sync page, then sync.")),
        })
    end
    return Rows.mark({
        { text = _("Add with QR code"), gz_icon = "send", callback = function()
            require("gzreader_net").run(function() Calendar.qrAddLinks(plugin) end, { reason = "calendar links" })
        end },
        { text = _("Type a calendar link"), gz_icon = "connect", callback = function() Calendar.typeAddLink(plugin) end },
        { text = _("Add from calendars.txt"), gz_icon = Rows.FILE.usb, callback = function() Calendar.importFileUI(plugin) end },
        { text = _("Type a CalDAV account"), gz_icon = "keyboard", callback = function() Calendar.typeConnect(plugin) end },
        { text = _("Copy from another GZreader"), gz_icon = "copy", callback = function() Calendar.copyConnect(plugin) end },
        { text = T(_("Show holidays (%1)"), Holidays().country(Holidays().conf(plugin).country).name), gz_icon = "calendar",
            callback = function() Calendar.setHolidays(plugin, { enabled = true }) end },
        Rows.about(_("About calendar links"), _("Add with QR code: open the page on your phone to add calendar links (webcal / ICS, e.g. Proton) or a CalDAV account.\n\nCalendar links are the subscription links calendars share (Proton Calendar: Settings → Calendars → Share → Share with anyone). A CalDAV account (Nextcloud, iCloud, Fastmail…) needs its address, user name and an app password.\n\ncalendars.txt: one link per line (\"Name | link\" to give it a name), in the GZreader folder or at the top of the Kindle's USB drive.")),
    })
end

--- Your notes on the days they were written, on or off (Settings).
function Calendar.setNotes(plugin, on)
    local now = CalNotes().set(plugin, on)
    Log.info("calendar: notes on their days", now and "on" or "off")
    Calendar.plugin = plugin
    if not Calendar.hasSources(plugin) and Calendar.board and not Calendar.board._gz_closed then
        UIManager:close(Calendar.board)
    else
        Calendar.redraw()
    end
    return now
end

--- Your Immich photos on the days they were taken, on or off (Settings).
function Calendar.setPhotos(plugin, on)
    local now = CalPhotos().set(plugin, on)
    Log.info("calendar: photos on their days", now and "on" or "off")
    Calendar.plugin = plugin
    if not Calendar.hasSources(plugin) and Calendar.board and not Calendar.board._gz_closed then
        UIManager:close(Calendar.board)
    else
        Calendar.redraw()
    end
    return now
end

--- Holidays on or off, or another country (Settings, the first screen, the
--- phone page): the tab shows them at once (the first screen gives way to it).
function Calendar.setHolidays(plugin, v)
    local c = Holidays().set(plugin, v)
    Log.info("calendar: holidays", c.enabled and ("on, " .. c.country) or "off")
    Calendar.plugin = plugin
    if c.enabled and Calendar.connect_menu then
        UIManager:close(Calendar.connect_menu)
        Calendar.connect_menu = nil
        Calendar.show(plugin)
    elseif not Calendar.hasSources(plugin) and Calendar.board and not Calendar.board._gz_closed then
        UIManager:close(Calendar.board)
    else
        Calendar.redraw()
    end
    return c
end

function Calendar.showConnect(plugin)
    local items = Calendar.connectItems(plugin)
    local over_name, nav_id = require("gzreader_tabs").frame(Calendar.TAB_ID)
    local menu
    menu = Menu:new{
        title = _("Calendar: add calendars"), item_table = items, covers_fullscreen = true, is_borderless = true,
        is_popout = false, title_bar_fm_style = true, name = over_name, _gz_navbar_tab_id = nav_id,
        onMenuSelect = function(_m, item) if item.callback then item.callback() end return true end,
    }
    menu._gz_navbar_tab_id = Calendar.TAB_ID
    menu.key_events.LeftButtonTap = nil
    pcall(require("gzreader_tabs").decorate, menu, _("Calendar"))
    require("gzreader_rows").apply(menu)
    Calendar.connect_menu = menu
    UIManager:show(menu)
    return menu
end

--- Copy the CalDAV account and calendar links from another GZreader on the
--- Wi-Fi (gzreader_copy.lua); then the Calendar tab shows them.
function Calendar.copyConnect(plugin)
    require("gzreader_copy").receive(plugin, { only = "calendar", on_done = function(res)
        if not res.calendar then return end
        if Calendar.connect_menu then UIManager:close(Calendar.connect_menu); Calendar.connect_menu = nil end
        if Calendar.board then UIManager:close(Calendar.board) end
        Calendar.events, Calendar.cached_at = nil, nil
        Calendar.show(plugin)
    end })
end

function Calendar.typeConnect(plugin)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local s = plugin.store.caldav or {}
    local d
    d = MultiInputDialog:new{
        title = _("Connect a calendar (CalDAV)"),
        fields = {
            { description = _("Server address"), text = s.server or "", hint = "https://cloud.example.com/remote.php/dav" },
            { description = _("User name"), text = s.username or "" },
            { description = _("Password (an app password)"), text = "", text_type = "password" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                require("gzreader_net").run(function()
                    local ok, err = Calendar.connect(plugin, f[1], f[2], f[3])
                    if ok then connected(plugin) else info(err) end
                end, { reason = "connecting a calendar" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

Calendar.qrConnect = phonePage

function Calendar.disconnect(plugin)
    plugin.store.caldav = {}
    plugin:save()
    os.remove(CalDAV.cachePath())
    Calendar.events, Calendar.cached_at, Calendar.range = nil, nil, nil
    if Calendar.board then UIManager:close(Calendar.board) end
    Log.info("calendar: disconnected")
end

---------------------------------------------------------------- settings

local function size(bytes)
    bytes = bytes or 0
    if bytes >= 1048576 then return string.format("%.1f MB", bytes / 1048576) end
    return string.format("%d KB", math.floor(bytes / 1024 + 0.5))
end

--- Settings → Accounts and services → Calendar.
--- Settings → General → Storage → Calendar: the events kept, the last sync,
--- and Free up space (until 1.32.0 on the Calendar settings page).
function Calendar.storageItems(_plugin)
    local lfs = require("libs/libkoreader-lfs")
    local bytes = lfs.attributes(CalDAV.cachePath(), "size") or 0
    if not Calendar.events then Calendar.loadCache() end
    local function confirm(text, ok_text, fn)
        UIManager:show(require("ui/widget/confirmbox"):new{ text = text, ok_text = ok_text, ok_callback = fn })
    end
    return {
        { text = T(_("Events kept: %1 (%2)"), #(Calendar.events or {}), size(bytes)), enabled = false },
        { text = Calendar.cached_at and T(_("Last synced: %1"), os.date("%b %d, ", Calendar.cached_at) .. clock(Calendar.cached_at))
            or _("Not synced yet"), enabled = false, separator = true },
        { text = _("Free up space: remove kept events"), enabled = bytes > 0, callback = function(tm)
            confirm(_("Remove the events kept on this Kindle?\n\nThey stay on the server and are fetched again the next time you open the Calendar tab with Wi-Fi."),
                _("Remove"), function()
                    os.remove(CalDAV.cachePath())
                    Calendar.events, Calendar.cached_at, Calendar.range = {}, nil, nil
                    if tm and tm.backToUpperMenu then pcall(tm.backToUpperMenu, tm) end
                end)
        end },
    }
end

function Calendar.settingsItems(plugin)
    local okI, IconItem = pcall(require, "common/ui/icon_menu_item")
    local okc, icons = pcall(require, "common/inline_icon_map")
    local function icon(name, item)
        if okI and okc and icons[name] then return IconItem.decorate(item, icons[name]) end
        return item
    end
    local prefs = Calendar.prefs(plugin)
    local function store() return plugin.store.caldav or {} end
    local function connected_() return Calendar.client(plugin):isConnected() end
    local function confirm(text, ok_text, fn)
        UIManager:show(require("ui/widget/confirmbox"):new{ text = text, ok_text = ok_text, ok_callback = fn })
    end
    local function choice(list, get, set, label)
        local items = {}
        for _i, c in ipairs(list) do
            items[#items + 1] = { text = label(c), radio = true,
                checked_func = function() return get() == c end,
                callback = function() set(c); plugin:save(); Calendar.redraw() end }
        end
        return items
    end
    local function resync()
        Calendar.cached_at = nil
        if Calendar.board and not Calendar.board._gz_closed then Calendar.syncOnOpen(plugin) end
    end
    return {
        icon("connect", {
            text_func = function()
                if not connected_() then return _("CalDAV account: none") end
                local s = store()
                return T(_("CalDAV account: %1 · %2"), s.username or "?", ((s.server or ""):gsub("^https?://", ""):gsub("/.*$", "")))
            end,
            sub_item_table_func = function()
                local s = store()
                local items = {}
                if connected_() then
                    items[#items + 1] = { text = T(_("Signed in as %1"), s.username or "?"), enabled = false }
                    items[#items + 1] = { text = s.server or "", enabled = false, separator = true }
                end
                items[#items + 1] = { text = connected_() and _("Connect again with QR code") or _("Connect with QR code"),
                    callback = function(tm)
                        if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end
                        require("gzreader_net").run(function() Calendar.qrConnect(plugin) end, { reason = "connecting a calendar" })
                    end }
                items[#items + 1] = { text = connected_() and _("Connect again by typing") or _("Connect by typing"),
                    callback = function(tm)
                        if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end
                        Calendar.typeConnect(plugin)
                    end }
                if connected_() then
                    items[#items].separator = true
                    items[#items + 1] = { text = _("Disconnect"), callback = function(tm)
                        confirm(_("Disconnect the CalDAV account?\n\nIts saved password and the events kept on this Kindle are removed (calendar links stay). Your calendars on the server stay as they are."),
                            _("Disconnect"), function()
                                Calendar.disconnect(plugin)
                                if tm and tm.backToUpperMenu then pcall(tm.backToUpperMenu, tm) end
                            end)
                    end }
                end
                return items
            end,
        }),
        icon("download", {
            text_func = function() return T(_("Calendar links: %1"), #Calendar.feeds(plugin)) end,
            help_text = _("Subscription links calendars share (webcal:// or https://…ics), e.g. Proton Calendar: Settings → Calendars → Share → Share with anyone. Several can be added; each is fetched when the Calendar tab syncs. Links are secret: they're kept in GZreader's settings and never written to the log."),
            sub_item_table_func = function()
                local items = {}
                for i, f in ipairs(Calendar.feeds(plugin)) do
                    items[#items + 1] = {
                        text_func = function() return Calendar.feedName(f) .. (f.enabled == false and ("  " .. _("(hidden)")) or "") end,
                        sub_item_table_func = function()
                            return {
                                { text = ((f.url or ""):match("^https?://([^/?#]+)") or "?") .. "/\u{2026}", enabled = false, separator = true },
                                { text = _("Show its events"), checked_func = function() return f.enabled ~= false end,
                                    callback = function() f.enabled = f.enabled == false; plugin:save(); resync() end },
                                { text = _("Rename"), keep_menu_open = true, callback = function()
                                    local InputDialog = require("ui/widget/inputdialog")
                                    local d
                                    d = InputDialog:new{ title = _("Calendar name"), input = Calendar.feedName(f),
                                        buttons = { { { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
                                            { text = _("Save"), is_enter_default = true, callback = function()
                                                local v = d:getInputText():gsub("^%s+", ""):gsub("%s+$", "")
                                                UIManager:close(d)
                                                f.name = v ~= "" and v or nil
                                                plugin:save()
                                                Calendar.redraw()
                                            end } } } }
                                    UIManager:show(d)
                                    d:onShowKeyboard()
                                end },
                                { text = _("Remove"), callback = function(tm)
                                    confirm(T(_("Remove the calendar link “%1”?\n\nIts events are removed from the Kindle. The calendar itself stays as it is."),
                                        Calendar.feedName(f)), _("Remove"), function()
                                            for j, x in ipairs(Calendar.feeds(plugin)) do if x == f then Calendar.removeFeed(plugin, j) end end
                                            if tm and tm.backToUpperMenu then pcall(tm.backToUpperMenu, tm) end
                                            Calendar.redraw()
                                        end)
                                end },
                            }
                        end,
                    }
                    if i == #Calendar.feeds(plugin) then items[#items].separator = true end
                end
                items[#items + 1] = { text = _("Add or edit links with QR code"), callback = function(tm)
                    if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end
                    require("gzreader_net").run(function() Calendar.qrAddLinks(plugin) end, { reason = "calendar links" })
                end }
                items[#items + 1] = { text = _("Add a link by typing"), callback = function(tm)
                    if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end
                    Calendar.typeAddLink(plugin)
                end }
                items[#items + 1] = { text = _("Add links from calendars.txt (USB drive)"), callback = function(tm)
                    if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end
                    Calendar.importFileUI(plugin)
                end }
                return items
            end,
        }),
        icon("calendar", {
            text_func = function()
                local on, all = 0, 0
                for _i, c in ipairs(Calendar.calendars(plugin)) do all = all + 1; if c.ref.enabled ~= false then on = on + 1 end end
                return T(_("Calendars shown: %1 of %2"), on, all)
            end,
            enabled_func = function() return Calendar.hasSources(plugin) end,
            sub_item_table_func = function()
                local items = {}
                for _i, c in ipairs(Calendar.calendars(plugin)) do
                    items[#items + 1] = { text = c.name .. (c.kind == "link" and ("  \u{00B7} " .. _("link")) or ""),
                        checked_func = function() return c.ref.enabled ~= false end,
                        callback = function()
                            c.ref.enabled = c.ref.enabled == false
                            plugin:save()
                            resync()
                        end }
                end
                if connected_() then
                    if #items > 0 then items[#items].separator = true end
                    items[#items + 1] = { text = _("Look for CalDAV calendars again"), keep_menu_open = true, callback = function()
                        local s = store()
                        require("gzreader_net").run(function()
                            local ok, err = Calendar.connect(plugin, s.server, s.username, s.password)
                            info(ok and T(_("%1 calendars."), #(store().calendars or {})) or err, 3)
                        end, { reason = "calendar" })
                    end }
                end
                return items
            end,
        }),
        icon("calendar", {
            text_func = function()
                local c = Holidays().conf(plugin)
                return c.enabled and T(_("Holidays: %1"), Holidays().country(c.country).name) or _("Holidays: off")
            end,
            help_text = _("The holidays as a calendar of their own: worked out on the Kindle, so they need no link, account or Wi-Fi."),
            sub_item_table_func = function()
                local items = { { text = _("Show holidays"), checked_func = function() return Holidays().enabled(plugin) end,
                    keep_menu_open = true,
                    callback = function() Calendar.setHolidays(plugin, { enabled = not Holidays().enabled(plugin) }) end,
                    separator = true } }
                for _i, c in ipairs(Holidays().COUNTRIES) do
                    items[#items + 1] = { text = c.name, radio = true, keep_menu_open = true,
                        checked_func = function() return Holidays().conf(plugin).country == c.id end,
                        callback = function() Calendar.setHolidays(plugin, { country = c.id }) end }
                end
                return items
            end,
        }),
        icon("details", {
            text = _("Notes on their days"),
            checked_func = function() return CalNotes().enabled(plugin) end,
            help_text = _("Shows each of your notes (the Notes tab's, from Memos) on the day it was written, as a calendar of its own. Its card opens the note. Read from the notes already kept on the Kindle: no Wi-Fi. Archived notes aren't shown."),
            callback = function() Calendar.setNotes(plugin, not CalNotes().enabled(plugin)) end,
        }),
        icon("details", {
            text = _("Photos on their days"),
            enabled_func = function() return CalPhotos().immich(plugin) ~= nil end,
            checked_func = function() return CalPhotos().enabled(plugin) end,
            help_text = _("Shows how many photos you took each day, from Immich, as a calendar of its own; a day's card opens its photos. Needs GZreader's own Immich connection (Settings → Accounts and services → Immich). Each month is counted over Wi-Fi the first time it's shown, then kept on the Kindle."),
            callback = function() Calendar.setPhotos(plugin, not CalPhotos().enabled(plugin)) end,
        }),
        icon("view_list", {
            text_func = function() return T(_("Opens in: %1"), LAYOUT_NAMES[prefs.layout]) end,
            sub_item_table = choice(Calendar.LAYOUTS, function() return prefs.layout end,
                function(v) prefs.layout = v; Calendar.layout = v end, function(v) return LAYOUT_NAMES[v] end),
        }),
        icon("calendar", {
            text_func = function() return T(_("Week starts on: %1"), WEEKDAY[prefs.week_start]) end,
            sub_item_table = choice({ 1, 2 }, function() return prefs.week_start end,
                function(v) prefs.week_start = v end, function(v) return WEEKDAY[v] end),
        }),
        icon("sync", {
            text_func = function() return T(_("Sync range: %1 days back, %2 ahead"), prefs.days_back, prefs.days_ahead) end,
            help_text = _("Events in this range are fetched and kept on the Kindle for offline use. A longer range takes longer to sync."),
            separator = true,
            sub_item_table = {
                { text = _("Days ahead"), sub_item_table = choice({ 30, 90, 180, 365 }, function() return prefs.days_ahead end,
                    function(v) prefs.days_ahead = v; resync() end, function(v) return T(_("%1 days"), v) end) },
                { text = _("Days back"), sub_item_table = choice({ 7, 14, 30, 90 }, function() return prefs.days_back end,
                    function(v) prefs.days_back = v; resync() end, function(v) return T(_("%1 days"), v) end) },
            },
        }),
        -- (last, as on every service's page: a tap opens Settings → General →
        -- Storage → Calendar, with the rows that were here: Calendar.storageItems)
        icon("disk", {
            text_func = function()
                local lfs = require("libs/libkoreader-lfs")
                return T(_("Storage used: %1"), size(lfs.attributes(CalDAV.cachePath(), "size") or 0))
            end,
            help_text = _("What the events kept for offline use take on this Kindle. Tap for Settings → General → Storage → Calendar, where you can free it."),
            keep_menu_open = true,
            callback = function() require("gzreader_storage").open("calendar") end,
        }),
    }
end

---------------------------------------------------------------- the sleep screen

--- When the events were last synced, said simply ("Synced 9:42 AM",
--- "Synced Tue Nov 24"), or nil (never: only the holidays, or not yet).
function Calendar.syncedText(at, now)
    if not at then return nil end
    now = now or os.time()
    if dayStart(at) == dayStart(now) then return T(_("Synced %1"), clock(at)) end
    local d = os.date("*t", at)
    return T(_("Synced %1"), WDAY[d.wday] .. " " .. MON[d.month] .. " " .. d.day)
end

--- The calendar as a sleep screen, w x h: "agenda" (today, then the next
--- days with events) or "week", from the events kept on the Kindle (no Wi-Fi
--- here: the Kindle is going to sleep). No letters to press. nil when it
--- can't be drawn (the sleep screen then shows a picture instead).
function Calendar.sleepPage(plugin, layout, w, h)
    if not plugin or not RENDER[layout] then return nil end
    Calendar.plugin = plugin
    if not Calendar.events then pcall(Calendar.loadCache) end
    local cursor, shown = Calendar.cursor, Calendar.layout
    Calendar.cursor, Calendar.layout, Calendar.no_badges = dayStart(), layout, true
    local ok, desk = pcall(RENDER[layout], plugin, w, h)
    Calendar.cursor, Calendar.layout, Calendar.no_badges = cursor, shown, nil
    if not ok or not desk then
        Log.warn("calendar: the sleep screen couldn't be drawn:", tostring(desk))
        return nil
    end
    local note = Calendar.hasNetSources(plugin) and Calendar.syncedText(Calendar.cached_at)
    if note then
        local t = TextWidget:new{ text = note, face = Font:getFace("cfont", 11), fgcolor = Blitbuffer.COLOR_DARK_GRAY }
        local tw = t:getSize().w
        if layout == "week" then
            -- (in the heading, left of the week's number: the days fill the sheet)
            desk:place(t, w - tw - S(150), S(30))
        else
            desk:place(t, w - tw - S(40), h - S(44)) -- (on the pad, at its foot)
        end
    end
    return desk
end

---------------------------------------------------------------- a card over the wallpaper

Calendar.CARD_EVENTS = 5 -- at most this many events on the card
Calendar.CARD_DAYS = 7   -- from today and the next days

--- The events still to come (not over at `now`), soonest first, starting in
--- the next `days` days: at most `n`. Pure.
function Calendar.upcoming(events, now, n, days)
    local until_t = addDays(dayStart(now), days or Calendar.CARD_DAYS)
    local out = {}
    for _i, ev in ipairs(events or {}) do
        local finish = ev.finish or ev.start
        if ev.start and finish and finish > now and ev.start < until_t then out[#out + 1] = ev end
    end
    table.sort(out, function(a, b)
        if a.start ~= b.start then return a.start < b.start end
        return (a.title or "") < (b.title or "")
    end)
    while #out > (n or Calendar.CARD_EVENTS) do out[#out] = nil end
    return out
end

--- When an event is, said for the card: "9:30 AM", "All day", "Tomorrow 7:00 PM",
--- "Sat 5:30 PM", "Sat" (all day). Pure.
function Calendar.cardWhen(ev, now)
    local today = dayStart(now)
    local day = dayStart(math.max(ev.start, today))
    local all = ev.all_day or (ev.start <= day and (ev.finish or ev.start) >= addDays(day, 1))
    local prefix
    if day == today then prefix = nil
    elseif day == addDays(today, 1) then prefix = _("Tomorrow")
    else prefix = WDAY[os.date("*t", day).wday] end
    if all then return prefix or _("All day") end
    local t = clock(ev.start)
    return prefix and (prefix .. " " .. t) or t
end

--- A card for the sleep screen, `w` wide at most: today's date over the next
--- events (from the events kept on the Kindle). nil with no calendar.
function Calendar.sleepCard(plugin, w)
    if not plugin or not Calendar.hasSources(plugin) then return nil end
    Calendar.plugin = plugin
    if not Calendar.events then pcall(Calendar.loadCache) end
    local now = os.time()
    local d = os.date("*t", now)
    local width = math.min(w, math.max(S(300), math.floor(w * 0.62)))
    local pad = S(18)
    local inner = width - 2 * pad - 2 * Size.border.thin
    local ink, grey = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_DARK_GRAY
    local group = VerticalGroup:new{ align = "left" }
    group[#group + 1] = TextWidget:new{ text = WEEKDAY[d.wday], face = Font:getFace("cfont", 26), bold = true,
        fgcolor = ink, max_width = inner }
    group[#group + 1] = TextWidget:new{ text = MONTHS[d.month] .. " " .. d.day, face = Font:getFace("cfont", 18),
        fgcolor = grey, max_width = inner }
    group[#group + 1] = VerticalSpan:new{ width = S(10) }
    local list = Calendar.upcoming(Calendar.events or {}, now)
    if #list == 0 then
        group[#group + 1] = TextWidget:new{ text = _("Nothing on the calendar this week."), face = Font:getFace("cfont", 17),
            fgcolor = grey, max_width = inner }
    end
    local when_w = math.floor(inner * 0.36)
    for _i, ev in ipairs(list) do
        local when = TextWidget:new{ text = Calendar.cardWhen(ev, now), face = Font:getFace("cfont", 16), fgcolor = grey,
            max_width = when_w - S(8) }
        local what = TextWidget:new{ text = ev.title or "", face = Font:getFace("cfont", 18), fgcolor = ink,
            max_width = inner - when_w }
        group[#group + 1] = HorizontalGroup:new{ align = "center",
            LeftContainer:new{ dimen = Geom:new{ w = when_w, h = what:getSize().h }, when }, what }
        group[#group + 1] = VerticalSpan:new{ width = S(4) }
    end
    local synced = Calendar.hasNetSources(plugin) and Calendar.syncedText(Calendar.cached_at)
    if synced then
        group[#group + 1] = VerticalSpan:new{ width = S(6) }
        group[#group + 1] = TextWidget:new{ text = synced, face = Font:getFace("cfont", 12), fgcolor = grey, max_width = inner }
    end
    return FrameContainer:new{
        width = width, padding = pad, margin = 0, bordersize = Size.border.thin, radius = S(12),
        background = Blitbuffer.COLOR_WHITE, color = Blitbuffer.COLOR_DARK_GRAY,
        group,
    }
end

return Calendar
