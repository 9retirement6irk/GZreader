--[[--
The House tab, in every view (it was the Bookshelf view's alone until the owner
asked for it everywhere, 2026-12-16; gzreader_house.lua's list is only what's
left if the board can't be drawn): Tactile Bento — clean Widget Board cards
fitted with skeuomorphic Home Assistant controls.

Board ("Home Assistant"):
- Header: "Home Assistant", live summary (indoor temp, lights on, entry
  security), plus "Edit" and "Refresh" buttons (holding the board also opens
  Edit: Board cards + Rooms and devices).
- Hero band:
  - Black Climate hero card (primary thermostat dial with white − / + buttons
    and mode indicator);
  - 2×2 mini skeuomorphic cards: Front door (deadbolt), Garage (4-panel
    door), Porch (wall toggle), Scenes (4 circular quick-run buttons).
- Middle band:
  - Featured room card (warm tinted when lit on colour screens, inline dimmer
    bar, secondary light toggle, and inline speaker play/pause strip);
  - Rooms card (faint grey card listing remaining rooms with quick all-lights
    toggle pills; tapping a room opens its Room Bento view).
- Bottom band:
  - Scents card (bottle drawing, active scent, low-stock note; opens
    gzreader_scentview.lua).

Room view (tapping any room):
- Header: "‹ Home Assistant" back pill, room name, "All on / All off" (when
  ≥ 2 lights), "Edit", and "Refresh".
- 2-column Bento grid of skeuomorphic entity cards (dimmers with brightness
  bars and colour swatches, toggles, black media player deck with volume bar,
  covers, climate dial, faint-grey sensors & contacts).

Also retains View.Draw, View.fitting, View.artFile, View.artImage and
View.free used by gzreader_housepanel.lua, gzreader_housemusic.lua and
gzreader_scentview.lua.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
-- Leave enough width for a featured room and two columns of switches
-- on a Scribe. Never shrink below the device's normal UI scale.
local function boardScale()
    local w, h = Screen:getWidth(), Screen:getHeight()
    if type(w) ~= "number" or type(h) ~= "number" then return 1 end
    return math.max(1, math.min(w / Screen:scaleBySize(650), h / Screen:scaleBySize(850), 1.6))
end
local function S(px) return Screen:scaleBySize(px * boardScale()) end
local function face(size)
    return Font:getFace("cfont", math.floor(size * boardScale() + 0.5))
end

local View = {
    ART = "v1",
    VB_W = 228,
    VB_H = 260,
    INK = "#1a1a1a",
    SHADE = "#b5b5b5",
    RED = "#c8322b",
    SAFE = "#2f9e44",
    ALERT = "#e03131",
    BUSY = "#f08c00",
    LIT_PLATE = "#fdf1c7",
    HEAT_ACCENT = "#f08c00",
    COOL_ACCENT = "#2b6cb0",
    COOL_DARK = "#74c0fc",
    WARM_BULB = "#f59f00",
    CARD_BORDER = "#8c8c8c",
    FAINT_HEX = "#ebebeb",
}

local function Shop() return require("gzreader_bookshop") end
local function HA() return require("gzreader_homeassistant") end
local function HouseMod() return require("gzreader_house") end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

--- How wide a line of text is at `size` (bold or not), up to `max` (nil: no limit).
function View.textWidth(str, size, bold, max)
    local ok, w = pcall(function()
        local TextWidget = require("ui/widget/textwidget")
        local tw = TextWidget:new{ text = tostring(str or ""), face = face(size), bold = bold, max_width = max }
        local width = tw:getSize().w
        tw:free()
        return width
    end)
    w = ok and tonumber(w) or 0
    return max and math.min(w, max) or w
end

--- A room's name as it's compared (pure): lower case, anything but letters and digits one "_"
--- ("Living Room", "living_room" and "living-room" are the same room).
function View.roomKey(v)
    local k = tostring(v or ""):lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return k
end

--- The room a word names (pure): the id of the group in `groups` (View.groups' list) whose id or
--- name is `word` (a room sensor's state, a kept room id), or nil. Not Scenes or the other "_" groups.
function View.roomFor(groups, word)
    local key = View.roomKey(word)
    if key == "" then return nil end
    for _i, g in ipairs(groups or {}) do
        if type(g.id) == "string" and g.id:sub(1, 1) ~= "_" and (View.roomKey(g.id) == key or View.roomKey(g.header and g.header.text) == key) then return g.id end
    end
    return nil
end

--- A scene's circle on the Scenes card: bigger on a bigger card (a third of its height), never
--- wider than the card shares out between them.
function View.sceneSize(n, pw, ph, gap, s)
    s = s or S
    local want = math.min(s(32), math.floor(ph * 0.36))
    return math.min(want, math.floor((pw - s(18) - math.max(0, n - 1) * gap) / math.max(1, n)))
end

--- The featured room card's rows for its other devices: { { y, h, other } } from `iy` (under the
--- lights and the speaker) to the card's foot (`foot`), as many as fit.
function View.featuredRows(d, iy, foot, s)
    s = s or S
    local rows, rh = {}, s(34)
    for _i, o in ipairs(d.others or {}) do
        if iy + rh > foot then break end
        rows[#rows + 1] = { y = iy, h = rh, other = o }
        iy = iy + rh + s(4)
    end
    return rows
end

--- The width of a light's pill on the featured room card: its name and room around it, at least
--- s(56), at most 40% of the room (`room`: the inner width), so "Floor lamp" isn't cut short.
function View.pillWidth(label, room, s)
    s = s or S
    local w = View.textWidth(label, 12, true) + s(18)
    return clamp(w, s(56), math.max(s(56), math.floor(room * 0.4)))
end
local function real(id) return type(id) == "string" and id:sub(1, 1) ~= "_" end
local function colourOf(hex)
    local ok, C = pcall(require, "gzreader_colour")
    return ok and C.of and C.of(hex) or nil
end

---------------------------------------------------------------- grouping & summaries

--- When the board takes over the House tab: with a loaded house (devices, Scents, or the
--- all-hidden empty notice), in every view (the owner, 2026-12-16: "It should replace the view on
--- every view mode and get rid of the current one"; it used to be the Bookshelf view's alone, the
--- other views showing a list). The list is only what's left if the board can't be drawn.
function View.applies(m, tab)
    if type(m) ~= "table" or type(m.item_table) ~= "table" or not (tab and tab.house) then return false end
    for _i, it in ipairs(m.item_table) do
        if type(it) == "table" and (it.gz_house_id or it.gz_scents or it.gz_house_empty) then return true end
    end
    return false
end

--- What each row of the raw House list is: "refresh", "room", "fitting", "key", "note".
function View.kinds(items, house)
    local out = {}
    for i, it in ipairs(items or {}) do
        local k = "note"
        if type(it) == "table" then
            if it.gz_house_refresh then k = "refresh"
            elseif it.gz_scents then k = "scents"
            elseif it.gz_house_room then k = "room"
            elseif it.gz_house_id then
                local e = HA().find(house, it.gz_house_id)
                k = (e and (e.domain == "scene" or e.domain == "script")) and "key" or "fitting"
            end
        end
        out[i] = k
    end
    return out
end

--- The list's rows by room: { refresh, scents, groups = { { id, header, rows } }, notes }.
function View.groups(items)
    local out = { groups = {}, notes = {} }
    local cur
    for _i, it in ipairs(items or {}) do
        if type(it) == "table" then
            if it.gz_house_refresh then out.refresh = it
            elseif it.gz_house_room then
                cur = { id = it.gz_house_room, header = it, rows = {} }
                out.groups[#out.groups + 1] = cur
            elseif it.gz_house_id and cur then cur.rows[#cur.rows + 1] = it
            elseif it.gz_scents then out.scents = it
            else out.notes[#out.notes + 1] = it end
        end
    end
    return out
end

--- Whether a house has two or more real areas (rooms).
function View.hallway(items, house)
    if type(house) ~= "table" or house.by_kind then return false end
    local n = 0
    for _i, it in ipairs(items or {}) do
        if type(it) == "table" and real(it.gz_house_room) then n = n + 1 end
    end
    return n >= 2
end

--- What belongs to the whole home: thermostats, locks, and guarded covers.
function View.homeLevel(e)
    if type(e) ~= "table" then return false end
    if e.domain == "climate" or e.domain == "lock" then return true end
    return e.domain == "cover" and HA().GUARDED_COVERS[e.dc or ""] == true
end

--- A room at a glance: { lights, on, temp, humidity, playing, count }.
function View.summary(rows, house)
    local Ha = HA()
    local sum = { lights = 0, on = 0, count = #rows }
    for _i, r in ipairs(rows) do
        local e = Ha.find(house, r.gz_house_id)
        if e then
            if e.domain == "light" then
                sum.lights = sum.lights + 1
                if e.state == "on" then sum.on = sum.on + 1 end
            elseif e.domain == "sensor" and e.dc == "temperature" and not sum.temp then sum.temp = Ha.stateText(e)
            elseif e.domain == "sensor" and e.dc == "humidity" and not sum.humidity then sum.humidity = Ha.stateText(e)
            elseif e.domain == "media_player" and e.state == "playing" and not sum.playing then sum.playing = e.title or r.text
            end
        end
    end
    return sum
end

--- A room's summary lines.
function View.plateLines(sum)
    local lines = {}
    if sum.lights > 0 then
        lines[#lines + 1] = sum.on == 0 and _("Lights off") or T(_("%1 of %2 lights on"), sum.on, sum.lights)
    elseif sum.count > 0 then
        lines[#lines + 1] = T(_("%1 here"), sum.count)
    end
    if sum.temp or sum.humidity then
        lines[#lines + 1] = (sum.temp and sum.humidity) and (sum.temp .. " · " .. sum.humidity) or sum.temp or sum.humidity
    end
    if sum.playing then lines[#lines + 1] = T(_("Playing · %1"), sum.playing) end
    return lines
end

---------------------------------------------------------------- SVG drawings (used by Bento, Panels, Music, Scents)

local function el(tag, attrs, body)
    return "<" .. tag .. " " .. attrs .. (body and (">" .. body .. "</" .. tag .. ">") or "/>")
end
local function f(fmt, ...) return string.format(fmt, ...) end

local function rect(x, y, w, h, rx, fill, stroke, sw, extra)
    return el("rect", f('x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s"%s%s', x, y, w, h, rx or 0, fill or "none",
        stroke and f(' stroke="%s" stroke-width="%s"', stroke, sw or 3) or "", extra and (" " .. extra) or ""))
end
local function circle(cx, cy, r, fill, stroke, sw)
    return el("circle", f('cx="%s" cy="%s" r="%s" fill="%s"%s', cx, cy, r, fill or "none",
        stroke and f(' stroke="%s" stroke-width="%s"', stroke, sw or 3) or ""))
end
local function line(x1, y1, x2, y2, stroke, sw, round)
    return el("line", f('x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="%s"%s', x1, y1, x2, y2, stroke, sw or 2,
        round and ' stroke-linecap="round"' or ""))
end
local function polygon(points, fill, stroke, sw)
    return el("polygon", f('points="%s" fill="%s"%s', points, fill,
        stroke and f(' stroke="%s" stroke-width="%s" stroke-linejoin="round"', stroke, sw or 3) or ""))
end

local function wrap(body)
    return f('<?xml version="1.0" encoding="utf-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" width="%dpx" height="%dpx" viewBox="0 0 %d %d">%s</svg>\n',
        View.VB_W, View.VB_H, View.VB_W, View.VB_H, body)
end

local function darker(hex, k)
    local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
    if not (r and g and b) then return View.INK end
    return f("#%02x%02x%02x", math.floor(r * k), math.floor(g * k), math.floor(b * k))
end

local function screw(x, y)
    return circle(x, y, 8, "#d6d6d6", View.INK, 2) .. line(x - 5, y + 3, x + 5, y - 3, View.INK, 2)
end

local function plate()
    return rect(22, 14, 200, 244, 16, View.SHADE)
        .. rect(12, 4, 200, 244, 16, "#f3f3f3", View.INK, 3)
        .. rect(19, 11, 186, 230, 10, "none", "#c9c9c9", 2)
        .. screw(112, 26) .. screw(112, 226)
end

local Draw = {}

function Draw.toggle(on, lit)
    local INK = View.INK
    local s = plate()
    if on then
        local ray = lit == INK and INK or darker(lit, 0.65)
        s = s .. line(96, 54, 90, 54, ray, 2.5, true) .. line(128, 54, 134, 54, ray, 2.5, true)
            .. line(100, 43, 96, 39, ray, 2.5, true) .. line(124, 43, 128, 39, ray, 2.5, true)
            .. circle(112, 54, 7, lit, INK, 2)
    else
        s = s .. circle(112, 54, 7, "#f3f3f3", INK, 2)
    end
    s = s .. rect(86, 76, 52, 104, 6, "#dedede", INK, 2.5) .. rect(97, 90, 30, 76, 3, INK)
    if on then
        s = s .. polygon("99,130 125,130 122,72 102,72", "#fbfbfb", INK, 3) .. line(103, 81, 121, 81, "#9a9a9a", 2)
    else
        s = s .. polygon("99,126 125,126 122,184 102,184", "#cfcfcf", INK, 3) .. line(103, 175, 121, 175, "#8a8a8a", 2)
    end
    return wrap(s)
end

function Draw.dimmer(level, lit)
    local INK = View.INK
    local s = plate()
    for i = 0, 9 do
        s = s .. rect(52, 182 - i * 13, 18, 8, 2, i < level and lit or "#f3f3f3", INK, 2)
    end
    s = s .. rect(90, 62, 88, 130, 8, "#fbfbfb", INK, 3)
        .. rect(95, level > 0 and 67 or 130, 78, 57, 5, "#dcdcdc")
        .. line(90, 127, 178, 127, INK, 2)
        .. line(134, 86, 134, 106, INK, 3, true) .. circle(134, 160, 10, "none", INK, 3)
    return wrap(s)
end

local function polar(a, r)
    local t = math.rad(a)
    return 114 + r * math.sin(t), 126 - r * math.cos(t)
end

function Draw.thermostat(at, arc)
    local INK = View.INK
    local s = circle(122, 134, 98, View.SHADE) .. circle(114, 126, 98, "#ededed", INK, 3)
    if arc then
        local x1, y1 = polar(-135, 84)
        local x2, y2 = polar(135, 84)
        s = s .. el("path", f('d="M%.1f %.1f A84 84 0 1 1 %.1f %.1f" fill="none" stroke="%s" stroke-width="14"', x1, y1, x2, y2, arc))
    end
    for i = 0, 36 do
        local a = -135 + i * 7.5
        local x1, y1 = polar(a, 78)
        local x2, y2 = polar(a, i % 6 == 0 and 92 or 89)
        s = s .. line(x1, y1, x2, y2, INK, i % 6 == 0 and 3.5 or 2.5)
    end
    s = s .. circle(114, 126, 66, "#fcfcfc", INK, 3)
    if at then
        local a = -135 + clamp(at, 0, 1) * 270
        local tx, ty = polar(a, 70)
        local lx, ly = polar(a - 7, 97)
        local rx, ry = polar(a + 7, 97)
        s = s .. polygon(f("%.1f,%.1f %.1f,%.1f %.1f,%.1f", tx, ty, lx, ly, rx, ry), INK)
    end
    return wrap(s)
end

function Draw.thermometer(level, column)
    local INK = View.INK
    local top = 190 - math.floor(clamp(level, 0, 1) * 140)
    local s = rect(82, 18, 80, 236, 10, View.SHADE) .. rect(74, 10, 80, 236, 10, "#f3f3f3", INK, 3)
        .. circle(114, 24, 4, "#ffffff", INK, 2)
        .. rect(96, 40, 12, 160, 6, "#ffffff", INK, 2.5)
        .. rect(99, top, 6, 202 - top, 0, column)
        .. circle(102, 212, 15, column, INK, 2.5)
    for i = 0, 10 do
        s = s .. line(116, 54 + i * 13, i % 2 == 0 and 138 or 128, 54 + i * 13, INK, 2)
    end
    return wrap(s)
end

function Draw.gauge(level)
    local INK = View.INK
    local s = circle(122, 134, 86, View.SHADE) .. circle(114, 126, 86, "#f3f3f3", INK, 3) .. circle(114, 126, 74, "#fcfcfc", "#7a7a7a", 2)
    for i = 0, 10 do
        local a = -120 + i * 24
        local x1, y1 = polar(a, i % 5 == 0 and 56 or 61)
        local x2, y2 = polar(a, 69)
        s = s .. line(x1, y1, x2, y2, INK, i % 5 == 0 and 3.5 or 2.5)
    end
    local nx, ny = polar(-120 + clamp(level, 0, 1) * 240, 52)
    s = s .. line(114, 126, nx, ny, INK, 4, true) .. circle(114, 126, 8, "#d0d0d0", INK, 2)
        .. el("path", f('d="M114 150 C106 162 104 168 114 174 C124 168 122 162 114 150 Z" fill="none" stroke="%s" stroke-width="2.5" stroke-linejoin="round"', INK))
    return wrap(s)
end

function Draw.deadbolt(how, mark)
    local INK = View.INK
    local turn = how == "locked" and 0 or how == "unlocked" and 90 or 45
    local s = circle(122, 134, 86, View.SHADE) .. circle(114, 126, 86, "#e9e9e9", INK, 3)
        .. (mark and circle(114, 126, 66, "#f8f8f8", mark, 7) or circle(114, 126, 64, "#f8f8f8", "#7a7a7a", 2))
        .. circle(39, 126, 5, "#d6d6d6", INK, 2) .. circle(189, 126, 5, "#d6d6d6", INK, 2)
        .. rect(66, 118, 104, 32, 16, "#a9a9a9", nil, nil, f('transform="rotate(%d 118 134)"', turn))
        .. rect(62, 110, 104, 32, 16, "#fcfcfc", INK, 3, f('transform="rotate(%d 114 126)"', turn))
        .. circle(114, 126, 9, mark or "#d0d0d0", INK, 2)
    return wrap(s)
end

function Draw.garage(panels, lamp)
    local INK = View.INK
    local s = rect(14, 28, 200, 204, 0, "#d9d9d9", INK, 3) .. rect(28, 44, 172, 188, 0, "#3a3a3a", INK, 3)
    if lamp then s = s .. circle(114, 14, 10, lamp, INK, 2.5) end
    if panels > 0 then
        local dh = panels * 47
        s = s .. rect(28, 44, 172, dh, 0, "#f6f6f6", INK, 3) .. rect(30, 46, 168, 7, 0, "#9a9a9a")
        for r = 0, panels - 1 do
            local y0 = 44 + r * 47
            if r > 0 then s = s .. line(28, y0, 200, y0, INK, 2.5) end
            for c = 0, 3 do s = s .. rect(37 + c * 41, y0 + 12, 31, 25, 0, "#e4e4e4", "#6a6a6a", 2) end
        end
        s = s .. rect(103, 44 + dh - 10, 22, 6, 2, INK)
    end
    s = s .. line(0, 234, 228, 234, INK, 4)
    return wrap(s)
end

function Draw.blinds(slats)
    local INK = View.INK
    local s = rect(34, 30, 176, 208, 0, View.SHADE) .. rect(26, 22, 176, 208, 0, "#f3f3f3", INK, 3)
        .. rect(40, 36, 148, 180, 0, "#ffffff", INK, 2.5)
        .. line(114, 36, 114, 216, INK, 2.5) .. line(40, 126, 188, 126, INK, 2.5)
        .. rect(36, 30, 156, 12, 2, "#d0d0d0", INK, 2.5)
    for i = 0, slats - 1 do
        s = s .. rect(40, 44 + i * 19, 148, 15, 2, "#e4e4e4", INK, 2)
    end
    s = s .. line(180, 42, 180, 44 + math.max(slats, 2) * 19 + 8, "#7a7a7a", 2) .. circle(180, 44 + math.max(slats, 2) * 19 + 12, 4, "#d0d0d0", INK, 2)
    return wrap(s)
end

function Draw.contact(open, lamp)
    local INK = View.INK
    local dx = open and 34 or 0
    local s = line(127, 16, 127, 244, "#7a7a7a", 2)
        .. rect(76, 58, 52, 150, 8, View.SHADE) .. rect(68, 50, 52, 150, 8, "#f3f3f3", INK, 3)
        .. (lamp and circle(94, 74, 9, lamp, INK, 2) or circle(94, 72, 4, open and INK or "#ffffff", INK, 2))
        .. rect(142 + dx, 78, 30, 110, 6, View.SHADE) .. rect(134 + dx, 70, 30, 110, 6, "#f3f3f3", INK, 3)
    return wrap(s)
end

function Draw.speaker(how)
    local INK = View.INK
    local on = how ~= "off"
    local cone = on and "#c4c4c4" or "#e2e2e2"
    local s = rect(62, 28, 120, 220, 10, View.SHADE) .. rect(54, 20, 120, 220, 10, "#f3f3f3", INK, 3)
        .. circle(114, 72, 20, cone, INK, 2.5) .. circle(114, 72, 7, on and INK or "#9a9a9a")
        .. circle(114, 158, 44, cone, INK, 3) .. circle(114, 158, 28, on and "#8a8a8a" or "#cfcfcf", INK, 2) .. circle(114, 158, 9, on and INK or "#9a9a9a")
        .. circle(114, 222, 5, on and INK or "#f3f3f3", INK, 2)
    if how == "playing" then
        for _i, a in ipairs({ { 12, 22 }, { 22, 36 } }) do
            s = s .. el("path", f('d="M%d %d A%d %d 0 0 1 %d %d" fill="none" stroke="%s" stroke-width="4" stroke-linecap="round"',
                    178 + a[1], 130 - a[2], a[2] + 14, a[2] + 14, 178 + a[1], 130 + a[2], INK))
                .. el("path", f('d="M%d %d A%d %d 0 0 0 %d %d" fill="none" stroke="%s" stroke-width="4" stroke-linecap="round"',
                    50 - a[1], 130 - a[2], a[2] + 14, a[2] + 14, 50 - a[1], 130 + a[2], INK))
        end
    end
    return wrap(s)
end

function Draw.tv(how)
    local INK = View.INK
    local s = rect(26, 52, 192, 132, 8, View.SHADE) .. rect(18, 44, 192, 132, 8, "#f3f3f3", INK, 3)
        .. rect(28, 54, 172, 112, 4, how == "off" and "#3a3a3a" or "#ffffff", INK, 2.5)
        .. line(114, 176, 114, 204, INK, 6) .. rect(70, 204, 88, 10, 3, "#d0d0d0", INK, 2.5)
    if how == "playing" then
        s = s .. polygon("100,88 100,132 136,110", INK)
    elseif how == "on" then
        s = s .. line(44, 150, 184, 150, "#9a9a9a", 3, true) .. circle(52, 150, 5, INK)
    end
    return wrap(s)
end

function Draw.lever(on)
    local INK = View.INK
    local s = rect(4, 4, 72, 132, 10, "#dedede", INK, 3) .. rect(24, 24, 32, 92, 4, INK)
        .. (on and polygon("27,74 53,74 49,12 31,12", "#fbfbfb", INK, 3) or polygon("27,66 53,66 49,128 31,128", "#cfcfcf", INK, 3))
    return '<?xml version="1.0" encoding="utf-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" width="80px" height="140px" viewBox="0 0 80 140">' .. s .. "</svg>\n"
end

View.Draw = Draw

function View.fitting(e, colour)
    local Ha = HA()
    local INK = View.INK
    e = e or {}
    local d, st = e.domain, e.state
    local function hexkey(hex) return hex:sub(2):lower() end
    if d == "light" or d == "switch" or d == "fan" or d == "input_boolean" then
        local on = st == "on"
        local lit = (colour and d == "light" and on and (e.rgb or Ha.WARM)) or INK
        if d == "light" and e.dim then
            local level = on and clamp(math.ceil((e.bri or 100) / 10), 1, 10) or 0
            return { key = "dimmer-" .. level .. "-" .. hexkey(lit), svg = function() return Draw.dimmer(level, lit) end }
        end
        return { key = "toggle-" .. (on and "on" or "off") .. "-" .. hexkey(lit), svg = function() return Draw.toggle(on, lit) end }
    end
    if d == "climate" then
        local lo, hi = e.min or 7, e.max or 35
        local at = (e.target and hi > lo) and clamp((e.target - lo) / (hi - lo), 0, 1) or nil
        at = at and math.floor(at * 36 + 0.5) / 36
        local arc = colour and Ha.iconColor(e) or nil
        local text = st == "off" and "–" or (e.target and (Ha.fmt(e.target) .. "°")) or (e.cur and (Ha.fmt(e.cur) .. "°")) or nil
        return { key = "thermostat-" .. (at and math.floor(at * 36 + 0.5) or "x") .. "-" .. (arc and hexkey(arc) or "none"),
            svg = function() return Draw.thermostat(at, arc) end, text = text }
    end
    if d == "media_player" then
        local how = (st == "playing" or st == "buffering") and "playing" or ((st == "off" or st == "standby" or st == "unavailable" or st == "unknown") and "off" or "on")
        if e.dc == "tv" or e.dc == "receiver" then return { key = "tv-" .. how, svg = function() return Draw.tv(how) end } end
        return { key = "speaker-" .. how, svg = function() return Draw.speaker(how) end }
    end
    if d == "lock" or (d == "binary_sensor" and e.dc == "lock") then
        local how
        if d == "lock" then how = (st == "locked" or st == "unlocked") and st or "other"
        else how = st == "on" and "unlocked" or "locked" end
        local mark = colour and (how == "locked" and View.SAFE or how == "unlocked" and View.ALERT or View.BUSY) or nil
        return { key = "deadbolt-" .. how .. (mark and "-c" or ""), svg = function() return Draw.deadbolt(how, mark) end }
    end
    if d == "cover" then
        local open = st == "open" or st == "opening"
        local frac = (open and e.pos and e.pos > 0 and e.pos < 100) and (e.pos / 100) or (open and 1 or 0)
        if Ha.GUARDED_COVERS[e.dc or ""] then
            local panels = clamp(math.floor((1 - frac) * 4 + 0.5), 0, 4)
            if open then panels = math.min(panels, 3) end
            local lamp = colour and (panels == 4 and View.SAFE or View.ALERT) or nil
            return { key = "garage-" .. panels .. (lamp and "-c" or ""), svg = function() return Draw.garage(panels, lamp) end }
        end
        local slats = clamp(math.floor((1 - frac) * 9 + 0.5), 1, 9)
        if open then slats = math.min(slats, 8) end
        return { key = "blinds-" .. slats, svg = function() return Draw.blinds(slats) end }
    end
    if d == "binary_sensor" then
        local open = st == "on"
        local lamp = colour and (open and View.ALERT or View.SAFE) or nil
        return { key = "contact-" .. (open and "open" or "closed") .. (lamp and "-c" or ""), svg = function() return Draw.contact(open, lamp) end }
    end
    if d == "sensor" then
        local v = tonumber(st)
        if e.dc == "humidity" then
            local level = v and clamp(math.floor(v / 5 + 0.5), 0, 20) or 0
            return { key = "gauge-" .. level, svg = function() return Draw.gauge(level / 20) end }
        end
        local c = v and ((e.unit == "°F") and ((v - 32) / 1.8) or v) or nil
        local level = c and clamp(math.floor((c + 10) / 50 * 20 + 0.5), 0, 20) or 0
        local column = colour and View.RED or INK
        return { key = "thermometer-" .. level .. "-" .. hexkey(column), svg = function() return Draw.thermometer(level / 20, column) end }
    end
    return { key = "toggle-off-" .. hexkey(INK), svg = function() return Draw.toggle(false, INK) end }
end

function View.artFile(fit)
    if not (fit and fit.key and fit.svg) then return nil end
    local ok_ds, DS = pcall(require, "datastorage")
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not (ok_ds and ok_lfs) then return nil end
    local dir = DS:getDataDir() .. "/cache/gzreader-house-wall"
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local path = dir .. "/" .. View.ART .. "-" .. fit.key .. ".svg"
    if lfs.attributes(path, "mode") == "file" then return path end
    local fh = io.open(path, "wb")
    if not fh then return nil end
    fh:write(fit.svg())
    fh:close()
    return path
end

local rendered = {}

function View.free()
    for k, bb in pairs(rendered) do
        pcall(bb.free, bb)
        rendered[k] = nil
    end
end

local function art(fit, w, h)
    local key = fit.key .. "@" .. w .. "x" .. h
    if rendered[key] ~= nil then return rendered[key] or nil end
    local ok, bb = pcall(function()
        local file = View.artFile(fit)
        return file and require("ui/renderimage"):renderSVGImageFile(file, w, h) or nil
    end)
    rendered[key] = ok and bb or false
    return rendered[key] or nil
end

View.artImage = art

---------------------------------------------------------------- Tactile Bento model

local function findEntry(rows, house, pred)
    local Ha = HA()
    for _i, r in ipairs(rows) do
        local e = Ha.find(house, r.gz_house_id)
        if e and pred(e, r) then return r, e end
    end
end

local function outsideRoom(name)
    local low = tostring(name or ""):lower()
    return low:find("outside", 1, true) or low:find("porch", 1, true) or low:find("outdoor", 1, true) or low:find("garden", 1, true)
end

local function makeSubtitle(groups, house, refresh)
    local Ha = HA()
    local temp, lights, on, secured = nil, 0, 0, true
    for _i, g in ipairs(groups) do
        for _j, r in ipairs(g.rows) do
            local e = Ha.find(house, r.gz_house_id)
            if e then
                if e.domain == "sensor" and e.dc == "temperature" and not temp then temp = Ha.stateText(e)
                elseif e.domain == "climate" and e.cur and not temp then temp = Ha.fmt(e.cur) .. "°"
                elseif e.domain == "light" then
                    lights = lights + 1
                    if e.state == "on" then on = on + 1 end
                elseif e.domain == "lock" and e.state ~= "locked" then secured = false
                elseif e.domain == "binary_sensor" and e.dc == "lock" and e.state == "on" then secured = false
                elseif e.domain == "cover" and Ha.GUARDED_COVERS[e.dc or ""] and e.state ~= "closed" then secured = false end
            end
        end
    end
    local parts = {}
    if temp then parts[#parts + 1] = T(_("%1 inside"), temp) end
    if lights > 0 then
        parts[#parts + 1] = on == 0 and _("Lights off") or T(_("%1 lights on"), on)
    end
    parts[#parts + 1] = secured and _("Secured") or _("Check entry")
    if refresh and refresh.mandatory and refresh.mandatory ~= "" then
        parts[#parts + 1] = refresh.mandatory
    end
    return table.concat(parts, " · ")
end

local function buildRoomModel(G, house, group, opts)
    local Ha = HA()
    local act = opts.act or {}
    local sum = View.summary(group.rows, house)
    local cards = {}
    for _i, r in ipairs(group.rows) do
        local e = Ha.find(house, r.gz_house_id)
        if e then
            local ctype = "device"
            if e.domain == "media_player" then ctype = "media"
            elseif e.domain == "climate" then ctype = "climate"
            elseif e.domain == "light" and e.dim then ctype = "dimmer"
            elseif e.domain == "sensor" or e.domain == "binary_sensor" then ctype = "sensor"
            elseif e.domain == "scene" or e.domain == "script" then ctype = "scene" end
            cards[#cards + 1] = { kind = ctype, row = r, device = e }
        end
    end
    local all_entry
    if sum.lights >= 2 and real(group.id) then
        local on = sum.on > 0
        all_entry = {
            text = on and _("All off") or _("All on"),
            mandatory = on and T(_("%1 of %2 on"), sum.on, sum.lights) or _("Off"),
            gz_bento_all = { on = on, room = group.id },
            callback = function() if act.all then act.all(group.id, not on) end end,
        }
    end
    return {
        mode = "room",
        room_id = group.id,
        title = group.header.text or _("Room"),
        subtitle = table.concat(View.plateLines(sum), " · "),
        back_entry = { text = _("Home Assistant"), gz_bento_back = true, callback = function() if act.home then act.home() end end },
        all_entry = all_entry,
        edit_entry = opts.edit_entry,
        refresh_entry = G.refresh,
        cards = cards,
        notes = G.notes,
    }
end

--- Build the pure Tactile Bento model for the House tab (board or room).
function View.bentoModel(items, house, opts)
    opts = opts or {}
    local G = View.groups(items)
    local act = opts.act or {}
    local bh = opts.board_hidden or {}
    local Ha = HA()

    if opts.room then
        for _i, g in ipairs(G.groups) do
            if g.id == opts.room then return buildRoomModel(G, house, g, opts) end
        end
    end

    -- Collect rows across rooms (excluding _scenes)
    local all_rows, real_groups, scenes_group = {}, {}, nil
    local humidity_text
    for _i, g in ipairs(G.groups) do
        if g.id == "_scenes" then
            scenes_group = g
        else
            real_groups[#real_groups + 1] = g
            for _j, r in ipairs(g.rows) do
                all_rows[#all_rows + 1] = { row = r, group = g }
                local e = Ha.find(house, r.gz_house_id)
                if e and e.domain == "sensor" and e.dc == "humidity" and not humidity_text then
                    humidity_text = Ha.stateText(e)
                end
            end
        end
    end

    -- Hero: primary thermostat
    local climate_hero
    if not bh.climate then
        for _i, item in ipairs(all_rows) do
            local e = Ha.find(house, item.row.gz_house_id)
            if e and e.domain == "climate" then
                climate_hero = { kind = "climate_hero", row = item.row, device = e, humidity = humidity_text }
                break
            end
        end
    end

    -- Hero: 2x2 mini bento cards (front door, garage, porch, scenes)
    local mini = {}
    if not bh.front_door then
        local r, e = findEntry(
            (function() local t = {} for _i, x in ipairs(all_rows) do t[#t + 1] = x.row end return t end)(),
            house,
            function(dev) return dev.domain == "lock" or (dev.domain == "binary_sensor" and dev.dc == "lock") end
        )
        if r and e then mini[#mini + 1] = { kind = "mini_lock", id = "front_door", row = r, device = e } end
    end
    if not bh.garage then
        for _i, x in ipairs(all_rows) do
            local e = Ha.find(house, x.row.gz_house_id)
            if e and e.domain == "cover" and Ha.GUARDED_COVERS[e.dc or ""] then
                mini[#mini + 1] = { kind = "mini_garage", id = "garage", row = x.row, device = e }
                break
            end
        end
    end
    if not bh.porch then
        local porch_row, porch_dev
        for _i, x in ipairs(all_rows) do
            if outsideRoom(x.group.header.text) then
                local e = Ha.find(house, x.row.gz_house_id)
                if e and (e.domain == "light" or e.domain == "switch" or e.domain == "input_boolean") then
                    porch_row, porch_dev = x.row, e
                    break
                end
            end
        end
        if not porch_row then
            for _i, x in ipairs(all_rows) do
                local e = Ha.find(house, x.row.gz_house_id)
                if e and (e.domain == "switch" or e.domain == "input_boolean") then
                    porch_row, porch_dev = x.row, e
                    break
                end
            end
        end
        if porch_row and porch_dev then
            mini[#mini + 1] = { kind = "mini_porch", id = "porch", row = porch_row, device = porch_dev }
        end
    end
    if not bh.scenes and scenes_group and #scenes_group.rows > 0 then
        local sc = {}
        for i = 1, math.min(4, #scenes_group.rows) do
            sc[i] = scenes_group.rows[i]
        end
        local all_scenes
        if #scenes_group.rows > 4 then
            all_scenes = { text = _("All scenes"), callback = function() if act.open then act.open("_scenes") end end }
        end
        mini[#mini + 1] = { kind = "mini_scenes", id = "scenes", scenes = sc, all_entry = all_scenes }
    end

    -- Featured room card: the room asked for (opts.featured: the room you're in, or the one you
    -- chose), else the first room with a dimmable light or media player, else the first room
    local featured, featured_idx
    if not bh.featured_room and #real_groups > 0 then
        local asked = opts.featured and View.roomFor(real_groups, opts.featured)
        for i, g in ipairs(real_groups) do
            if asked and g.id == asked then featured_idx = i end
        end
        local here = featured_idx ~= nil and opts.here == true
        for i, g in ipairs(featured_idx and {} or real_groups) do
            for _j, r in ipairs(g.rows) do
                local e = Ha.find(house, r.gz_house_id)
                if e and ((e.domain == "light" and e.dim) or e.domain == "media_player") then
                    featured_idx = i
                    break
                end
            end
            if featured_idx then break end
        end
        featured_idx = featured_idx or 1
        local fg = real_groups[featured_idx]
        local sum = View.summary(fg.rows, house)
        local l1_row, l1, l2_row, l2, mp_row, mp
        local others = {}
        for _j, r in ipairs(fg.rows) do
            local e = Ha.find(house, r.gz_house_id)
            if e then
                if e.domain == "light" and not l1 then l1_row, l1 = r, e
                elseif e.domain == "light" and not l2 then l2_row, l2 = r, e
                elseif e.domain == "media_player" and not mp then mp_row, mp = r, e
                else others[#others + 1] = { row = r, device = e } end
            end
        end
        featured = {
            kind = "featured_room",
            group = fg,
            sum = sum,
            room_entry = { text = fg.header.text, gz_bento_room = fg.id, callback = function() if act.open then act.open(fg.id) end end },
            l1_row = l1_row, l1 = l1,
            l2_row = l2_row, l2 = l2,
            mp_row = mp_row, mp = mp,
            others = others, -- (the room's other devices: listed under them where the card has room)
            here = here, -- (the room sensor says you're in it: "You're here" on the card)
        }
    end

    -- Remaining rooms card (all visible rooms except featured_idx)
    local other_rooms = {}
    if not bh.rooms then
        for i, g in ipairs(real_groups) do
            if i ~= featured_idx then
                local sum = View.summary(g.rows, house)
                local all_entry
                if sum.lights > 0 and real(g.id) then
                    local on = sum.on > 0
                    all_entry = {
                        text = on and _("Off") or _("On"),
                        gz_bento_room_toggle = g.id,
                        callback = function() if act.all then act.all(g.id, not on) end end,
                    }
                end
                other_rooms[#other_rooms + 1] = {
                    group = g,
                    sum = sum,
                    room_entry = { text = g.header.text, gz_bento_room = g.id, callback = function() if act.open then act.open(g.id) end end },
                    all_entry = all_entry,
                }
            end
        end
    end

    -- Scents card (bottom card: Scents ONLY)
    local scents_card
    if not bh.scents and G.scents then
        scents_card = {
            kind = "scents",
            entry = G.scents,
            lines = G.scents.gz_scents and G.scents.gz_scents.lines or {},
        }
    end

    -- Filter out the plain "Nothing to show" note when we draw our own empty state with Edit
    local notes = {}
    for _i, n in ipairs(G.notes) do
        if not n.gz_house_empty then notes[#notes + 1] = n end
    end

    return {
        mode = "board",
        title = _("Home Assistant"),
        subtitle = makeSubtitle(real_groups, house, G.refresh),
        edit_entry = opts.edit_entry,
        refresh_entry = G.refresh,
        climate_hero = climate_hero,
        mini = mini,
        featured = featured,
        other_rooms = other_rooms,
        scents = scents_card,
        notes = notes,
    }
end

---------------------------------------------------------------- pure Bento layout

-- Room tiles use the same rectangles for drawing and touch. A dense
-- grid keeps the name and switch, dropping the second line of status.
local function roomCells(c, s)
    local cols = c.cols or 1
    local gap, pad = s(6), s(10)
    local w = math.floor((c.w - 2 * pad + gap) / cols) - gap
    local rows = math.ceil(#c.rooms / cols)
    local h = math.min(s(52), math.floor((c.h - s(30) - s(4) + gap) / rows) - gap)
    local cells = {}
    for i, room in ipairs(c.rooms) do
        cells[i] = {
            x = c.x + pad + (i - 1) % cols * (w + gap),
            y = c.y + s(30) + math.floor((i - 1) / cols) * (h + gap),
            w = w, h = h, room = room, switch = room.all_entry and s(54) or 0,
        }
    end
    return cells
end

--- Touch screens use one continuous surface. Only key-operated devices
--- still need page turns to reach controls below the screen.
function View.bentoLayout(model, w, h, s, paged)
    s = s or S
    if not model or w < s(240) or h < s(180) then return { fits = false, pages = {} } end
    local pad, gap = s(14), s(10)
    local inner_w = w - 2 * pad
    local top, bottom = s(8), h - s(8)
    local L = { w = w, h = h, mode = model.mode, pages = {}, fits = true }
    local page, y

    local function newPage()
        page = { cards = {} }
        L.pages[#L.pages + 1] = page
        y = top
    end
    local function put(card)
        page.cards[#page.cards + 1] = card
        if not paged then L.h = math.max(L.h, card.y + card.h + top) end
        return card
    end
    local function need(hh)
        if paged and y + hh > bottom and #page.cards > 1 then
            newPage()
            put({ kind = "header", x = pad, y = y, w = inner_w, h = s(50), model = model })
            y = y + s(50) + gap
        end
    end

    newPage()
    if model.mode == "edit" then
        put({ kind = "editor_header", x = pad, y = y, w = inner_w, h = s(52), model = model })
        y = y + s(54)
        local spacing = s(7)
        for _, group in ipairs(model.sections) do
            if #group.rows > 0 and group.title then
                put({ kind = "section", x = pad, y = y, w = inner_w, h = s(32), title = group.title })
                y = y + s(32)
            end
            local cols = w < s(426) and 1 or group.cols
            local cw = math.floor((inner_w + spacing) / cols) - spacing
            for index = 1, #group.rows, cols do
                local rh = s(41)
                for j = index, math.min(index + cols - 1, #group.rows) do
                    if group.rows[j].detail then rh = s(54) end
                end
                for j = index, math.min(index + cols - 1, #group.rows) do
                    put({ kind = "editor_row", x = pad + (j - index) * (cw + spacing), y = y, w = cw, h = rh, data = group.rows[j] })
                end
                y = y + rh + spacing
            end
        end
        return L
    end
    local hdr_h = s(50)
    put({ kind = "header", x = pad, y = y, w = inner_w, h = hdr_h, model = model })
    y = y + hdr_h + gap

    if model.mode == "room" then
        local cols = w >= s(630) and 3 or 2
        local cw = math.floor((inner_w - (cols - 1) * gap) / cols)
        local row_cards = {}
        local function flushRow(rh)
            if #row_cards == 0 then return end
            need(rh)
            for idx, rc in ipairs(row_cards) do
                rc.x = pad + (idx - 1) * (cw + gap)
                rc.y = y
                rc.w = cw
                rc.h = rh
                put(rc)
            end
            y = y + rh + gap
            row_cards = {}
        end
        local function cardH(c)
            if c.kind == "dimmer" and c.device.col then return s(128) end
            if c.kind == "dimmer" or c.kind == "climate" or c.kind == "device" then return s(106) end
            if c.kind == "sensor" then return s(80) end
            return s(96)
        end
        local max_h = 0
        for _i, c in ipairs(model.cards or {}) do
            if c.kind == "media" then
                flushRow(max_h); max_h = 0
                local mh = s(108)
                need(mh)
                put({ kind = "media", x = pad, y = y, w = inner_w, h = mh, row = c.row, device = c.device })
                y = y + mh + gap
            else
                local ch = cardH(c)
                if ch > max_h then max_h = ch end
                row_cards[#row_cards + 1] = { kind = c.kind, row = c.row, device = c.device }
                if #row_cards == cols then
                    flushRow(max_h); max_h = 0
                end
            end
        end
        flushRow(max_h)
        for _i, n in ipairs(model.notes or {}) do
            local nh = s(28)
            need(nh)
            put({ kind = "note", x = pad, y = y, w = inner_w, h = nh, entry = n })
            y = y + nh + s(4)
        end
        return L
    end

    -- Board mode
    local half = math.floor((inner_w - gap) / 2)
    local has_hero = model.climate_hero or #(model.mini or {}) > 0
    local has_rooms = model.featured or #(model.other_rooms or {}) > 0
    local has_scents = model.scents ~= nil
    -- (what goes under the two bands: the Scents card and the notes; the bands share the rest of the
    -- screen, so a tall screen (a Scribe) is filled rather than left empty under them)
    local band_gap = h >= s(510) and s(24) or gap
    local scent_h = h >= s(510) and s(64) or s(56)
    local scents_reserve = has_scents and (scent_h + band_gap) or 0
    local notes_reserve = #(model.notes or {}) * (s(28) + s(4))
    -- (and the gap under the last band, when something comes after it)
    local after_gap = notes_reserve > 0 and gap or 0
    local free_h = bottom - y - scents_reserve - notes_reserve - after_gap

    local rooms = model.other_rooms or {}
    local feature_w, cols, row_h = half, 1, s(36)
    local available = free_h - (has_hero and has_rooms and band_gap or 0)
    local room_budget = available - (has_hero and s(160) or 0)
    local function gridHeight(n)
        return s(30) + s(4) + math.ceil(n / cols) * (row_h + s(6)) - s(6)
    end
    if not paged and #rooms > 0 then
        -- Keep the spacious, single list for a few rooms. Borrow width
        -- from the featured card only when it earns another column.
        local min_feature = model.featured and (s(234) + gap) or 0
        local max_cols = math.max(1, math.floor((inner_w - min_feature - s(14)) / s(166)))
        while cols < max_cols and gridHeight(#rooms) > room_budget * 0.86 do
            cols = cols + 1
        end
        if cols > 1 then
            feature_w = math.min(half, inner_w - gap - s(14) - cols * s(166))
        end
        if gridHeight(#rooms) > room_budget then row_h = s(28) end
    end
    local room_min = paged and s(124) or math.max(model.featured and s(134) or 0, gridHeight(#rooms))

    -- 1. Let the dial give space to the room grid before adding height.
    if has_hero then
        local hero_h = has_rooms and math.max(s(160), math.min(math.floor(available * 0.56), available - math.max(s(164), room_min)))
            or clamp(free_h, s(160), s(420))
        need(hero_h)
        if model.climate_hero and #(model.mini or {}) > 0 then
            put({ kind = "climate_hero", x = pad, y = y, w = half, h = hero_h, data = model.climate_hero })
            local rx = pad + half + gap
            local rw = inner_w - half - gap
            local across = #model.mini == 1 and 1 or 2
            local mw = math.floor((rw + gap) / across) - gap
            local mh = #model.mini <= 2 and hero_h or math.floor((hero_h - gap) / 2)
            for idx, mc in ipairs(model.mini) do
                local col = (idx - 1) % across
                local r = math.floor((idx - 1) / across)
                local width = (#model.mini == 3 and idx == 3) and rw or mw
                put({ kind = mc.kind, x = rx + col * (mw + gap), y = y + r * (mh + gap), w = width, h = mh, data = mc })
            end
        elseif model.climate_hero then
            put({ kind = "climate_hero", x = pad, y = y, w = inner_w, h = hero_h, data = model.climate_hero })
        else
            local n = #model.mini
            local across = (w >= s(800) and n > 2) and n or math.min(2, n)
            local rows = math.ceil(n / across)
            local band_h = rows == 1 and math.floor(hero_h * 0.56) or hero_h
            local mw = math.floor((inner_w - (across - 1) * gap) / across)
            local mh = math.floor((band_h - (rows - 1) * gap) / rows)
            for idx, mc in ipairs(model.mini) do
                local col = (idx - 1) % across
                local r = math.floor((idx - 1) / across)
                local width = (across == 2 and n == 3 and idx == 3) and inner_w or mw
                put({ kind = mc.kind, x = pad + col * (mw + gap), y = y + r * (mh + gap), w = width, h = mh, data = mc })
            end
            hero_h = band_h
        end
        y = y + hero_h + ((has_rooms or has_scents) and band_gap or gap)
    end

    -- 2. Middle band: Featured room + Other rooms
    if has_rooms then
        -- (all that's left above the Scents card and the notes)
        local mid_h = math.max(room_min, bottom - y - scents_reserve - notes_reserve - after_gap)
        need(mid_h)
        local x = pad
        if model.featured then
            local fw = #rooms > 0 and feature_w or inner_w
            put({ kind = "featured_room", x = pad, y = y, w = fw, h = mid_h, data = model.featured })
            x = pad + fw + gap
        end
        local pos = 1
        while pos <= #rooms do
            local count = #rooms
            if paged then
                count = math.max(1, math.floor((mid_h - s(30) - s(4) + s(6)) / (row_h + s(6))))
            end
            local chunk = {}
            for j = pos, math.min(#rooms, pos + count - 1) do chunk[#chunk + 1] = rooms[j] end
            put({ kind = "rooms_card", x = x, y = y, w = w - pad - x, h = mid_h, rooms = chunk, cols = cols })
            pos = pos + count
            if pos <= #rooms then
                y = y + mid_h + gap
                x = pad
                mid_h = math.min(bottom - top - hdr_h - gap, gridHeight(#rooms - pos + 1))
                need(mid_h)
            end
        end
        y = y + mid_h + (has_scents and band_gap or gap)
    end

    -- 3. Bottom band: Scents ONLY
    if has_scents then
        local sh = scent_h
        need(sh)
        put({ kind = "scents", x = pad, y = y, w = inner_w, h = sh, data = model.scents })
        y = y + sh + gap
    end

    -- 4. Empty state when everything is hidden
    if not has_hero and not has_rooms and not has_scents then
        local eh = s(96)
        need(eh)
        put({ kind = "empty", x = pad, y = y, w = inner_w, h = eh, edit_entry = model.edit_entry })
        y = y + eh + gap
    end

    -- 5. Notes
    for _i, n in ipairs(model.notes or {}) do
        local nh = s(28)
        need(nh)
        put({ kind = "note", x = pad, y = y, w = inner_w, h = nh, entry = n })
        y = y + nh + s(4)
    end

    return L
end

local function devLabel(tab, house, e)
    if tab and type(tab.label) == "function" then return tab:label(e) end
    local Ha = HA()
    local r = select(2, Ha.find(house, e.id))
    if not r or (house and house.by_kind) then return e.name end
    return Ha.shortName(e.name, r.name)
end

local function tabUnit(tab)
    if tab and type(tab.unit) == "function" then return tab:unit() end
    return nil
end

---------------------------------------------------------------- painting helpers

local function buildHeaderZones(c, s, addZone, take)
    local model = c.model
    local px, py, pw, ph = c.x, c.y, c.w, c.h
    local btn_h = s(28)
    local btn_y = py + math.floor((ph - btn_h) / 2)
    if model.mode == "room" and model.back_entry then
        local bw = s(132)
        addZone(model.back_entry, px, btn_y, bw, btn_h, take(), "back")
    end
    -- (placed from the right edge, lettered left to right as they're read: All, Edit, Refresh)
    local rx, keys = px + pw, {}
    for _i, k in ipairs({ { model.refresh_entry, 68, "refresh" }, { model.edit_entry, 50, "edit" }, { model.all_entry, 64, "all" } }) do
        if k[1] then
            local w = s(k[2])
            rx = rx - w
            table.insert(keys, 1, { k[1], rx, w, k[3] })
            rx = rx - s(6)
        end
    end
    for _i, k in ipairs(keys) do addZone(k[1], k[2], btn_y, k[3], btn_h, take(), k[4]) end
end

-- The dial and the two keys share their geometry with their touch targets.
local function climateLayout(x, y, w, h, s)
    local pad = s(11)
    local wide = w >= s(280)
    local button = clamp(math.floor(h * 0.22), s(28), s(wide and 52 or 40))
    local dial = math.min(s(wide and 156 or 96), h - s(64), w - pad * 2 - button - s(12))
    local inset = math.max(pad, math.floor((w - button - dial) / 3))
    return button, x + w - inset - button, dial, x + inset, y + math.floor((h - dial) / 2)
end

-- Keep every colour choice reachable in a three-column device grid.
local function swatchRadius(width, count, s)
    local space = (width + s(6)) / count - s(6)
    return math.min(s(9), math.floor(space / 2))
end

--- Pure interactive hit zones for a page's cards (in page-local coords).
--- Used by View.build (5-way layout, shortcuts, Hot widgets) and Page:paintTo.
function View.zones(cards, tab, house, s, shortcuts)
    s = s or S
    local Ha = HA()
    local zones, by_letter, by_card = {}, {}, {}
    local ki = 1
    local function take()
        if not shortcuts then return nil end
        local k = shortcuts[ki]; ki = ki + 1; return k
    end
    local function addZone(entry, x, y, w, h, letter, tag, card)
        if not entry then return end
        local z = { entry = entry, x = x, y = y, w = w, h = h, letter = letter, tag = tag }
        zones[#zones + 1] = z
        if letter then by_letter[letter] = entry end
        if card then
            by_card[card] = by_card[card] or {}
            by_card[card][tag or (#by_card[card] + 1)] = z
        end
        return z
    end

    for _i, c in ipairs(cards or {}) do
        local px, py, pw, ph = c.x, c.y, c.w, c.h
        if c.kind == "editor_header" then
            addZone(c.model.back, px, py + s(6), s(70), s(38), nil, "back", c)
            addZone(c.model.done, px + pw - s(76), py + s(6), s(76), s(38), nil, "done", c)
        elseif c.kind == "editor_row" then
            local d = c.data
            local split = d.open and d.toggle and s(70) or 0
            addZone(d.open or d.pick or d.toggle, px, py, pw - split, ph, nil, "row", c)
            if split > 0 then addZone(d.toggle, px + pw - split, py, split, ph, nil, "toggle", c) end
        elseif c.kind == "header" then
            buildHeaderZones(c, s, function(e, x, y, w, h, ltr, tag) addZone(e, x, y, w, h, ltr, tag, c) end, take)
        elseif c.kind == "climate_hero" then
            local d = c.data
            local e = d.device
            local btn_d, bx, dial_d, dx, dy = climateLayout(px, py, pw, ph, s)
            addZone(d.row, dx, dy, dial_d, dial_d, take(), "dial", c)
            local unit = tabUnit(tab)
            local mid_y = py + math.floor(ph / 2)
            for _j, step in ipairs({ { 1, mid_y - btn_d - s(4), "+", "plus" }, { -1, mid_y + s(4), "−", "minus" } }) do
                local t = Ha.nextTarget(e, step[1], unit)
                if e.target ~= nil and t ~= e.target then
                    addZone({ text = step[3], callback = function() if tab and tab.level then tab:level(e, "target", t) end end },
                        bx, step[2], btn_d, btn_d, nil, step[4], c)
                end
            end
        elseif c.kind == "mini_scenes" then
            local d = c.data
            local scenes = d.scenes or {}
            local n = #scenes
            local gap = s(4)
            local cd = View.sceneSize(n, pw, ph, gap, s)
            local sx = px + math.floor((pw - (n * cd + math.max(0, n - 1) * gap)) / 2)
            local sy = py + math.floor((ph - cd) / 2) + s(2)
            for i, sr in ipairs(scenes) do
                addZone(sr, sx + (i - 1) * (cd + gap), sy, cd, cd, i == 1 and take() or nil, "scene" .. i, c)
            end
            if d.all_entry then addZone(d.all_entry, px, py, pw, s(22), nil, "all_scenes", c) end
        elseif c.kind == "mini_lock" or c.kind == "mini_garage" or c.kind == "mini_porch" then
            addZone(c.data.row, px, py, pw, ph, take(), "card", c)
        elseif c.kind == "featured_room" then
            local d = c.data
            local pad = s(10)
            addZone(d.room_entry, px, py, pw, s(30), take(), "header", c)
            local iy = py + s(32)
            if d.l1 then
                local l1 = d.l1
                local bh = s(56)
                local l2_w = d.l2 and View.pillWidth(devLabel(tab, house, d.l2), pw - 2 * pad, s) or 0
                addZone({
                    text = devLabel(tab, house, l1),
                    callback = function() if tab and tab.run then tab:run(l1, l1.state == "on" and "off" or "on") end end,
                }, px + pad, iy, pw - 2 * pad - l2_w - s(6), s(26), nil, "l1", c)
                if d.l2 then
                    local lx = px + pw - pad - l2_w - s(6)
                    addZone(d.l2_row, lx, iy + s(4), l2_w, s(20), nil, "l2", c)
                end
                if l1.dim then
                    local bar_y = iy + bh - s(18)
                    local sw = math.floor((pw - 2 * pad - s(16) - 4 * s(4)) / 5)
                    for i = 1, 5 do
                        local pct = i * 20
                        local sx = px + pad + s(8) + (i - 1) * (sw + s(4))
                        addZone({ text = pct .. "%", callback = function() if tab and tab.level then tab:level(l1, "brightness", pct) end end },
                            sx, bar_y - s(3), sw, s(17), nil, "bri" .. i, c)
                    end
                end
                iy = iy + bh + s(6)
            end
            if d.mp then
                local mp = d.mp
                local bw = s(52)
                addZone(d.mp_row, px + pad, iy, pw - 2 * pad - bw - s(6), s(24), nil, "mp", c)
                addZone({ text = mp.state == "playing" and _("Pause") or _("Play"),
                    callback = function() if tab and tab.run then tab:run(mp, "play_pause") end end },
                    px + pw - pad - bw, iy, bw, s(22), nil, "mp_btn", c)
                iy = iy + s(30)
            end
            for i, fr in ipairs(View.featuredRows(d, iy, py + ph - s(8), s)) do
                local row = fr.other.row
                addZone(row.callback and row or d.room_entry, px + pad, fr.y, pw - 2 * pad, fr.h, nil, "other" .. i, c)
            end
        elseif c.kind == "rooms_card" then
            for idx, cell in ipairs(roomCells(c, s)) do
                addZone(cell.room.room_entry, cell.x, cell.y, cell.w - cell.switch, cell.h, idx == 1 and take() or nil, "room" .. idx, c)
                if cell.room.all_entry then
                    addZone(cell.room.all_entry, cell.x + cell.w - cell.switch, cell.y, cell.switch, cell.h, nil, "toggle" .. idx, c)
                end
            end
        elseif c.kind == "scents" then
            addZone(c.data.entry, px, py, pw, ph, take(), "card", c)
        elseif c.kind == "empty" and c.edit_entry then
            addZone(c.edit_entry, px, py, pw, ph, take(), "empty", c)
        elseif c.kind == "media" then
            local e = c.device
            local pad = s(10)
            local p_d = s(36)
            addZone({ text = e.state == "playing" and _("Pause") or _("Play"),
                callback = function() if tab and tab.run then tab:run(e, "play_pause") end end },
                px + pw - pad - p_d, py + pad, p_d, p_d, nil, "play", c)
            local vy = py + ph - pad - s(22)
            local ctrl_w = s(82)
            addZone(c.row, px + pw - pad - ctrl_w, vy, ctrl_w, s(22), take(), "controls", c)
            if e.vol and Ha.can(e, "volume_set") then
                local bw = s(26)
                addZone({ text = "−", callback = function() if tab and tab.level then tab:level(e, "volume", Ha.nextVolume(e, -1)) end end },
                    px + pad, vy, bw, s(22), nil, "vdown", c)
                local bar_w = pw - 2 * pad - 2 * bw - ctrl_w - s(18)
                local plus_x = px + pad + bw + s(6) + bar_w + s(4)
                addZone({ text = "+", callback = function() if tab and tab.level then tab:level(e, "volume", Ha.nextVolume(e, 1)) end end },
                    plus_x, vy, bw, s(22), nil, "vup", c)
            end
        elseif c.kind == "dimmer" then
            local e = c.device
            local pad = s(10)
            local on = e.state == "on"
            addZone({ text = devLabel(tab, house, e), callback = function() if tab and tab.run then tab:run(e, on and "off" or "on") end end },
                px, py, pw, pad + s(42), take(), "toggle", c)
            local bar_y = py + pad + s(44)
            local sw = math.floor((pw - 2 * pad - 4 * s(4)) / 5)
            for i = 1, 5 do
                local pct = i * 20
                local sx = px + pad + (i - 1) * (sw + s(4))
                addZone({ text = pct .. "%", callback = function() if tab and tab.level then tab:level(e, "brightness", pct) end end },
                    sx, bar_y - s(3), sw, s(19), nil, "bri" .. i, c)
            end
            if e.col then
                local cy = py + ph - pad - s(11)
                local cr = swatchRadius(pw - 2 * pad, #Ha.BULB_COLORS, s)
                for i, col_def in ipairs(Ha.BULB_COLORS) do
                    local cx = px + pad + (i - 1) * (cr * 2 + s(6)) + cr
                    if cx + cr <= px + pw - pad then
                        addZone({ text = col_def[2], callback = function() if tab and tab.run then tab:run(e, "color", col_def[1]) end end },
                            cx - cr, cy - cr, cr * 2, cr * 2, nil, "col" .. i, c)
                    end
                end
            end
        elseif c.kind == "device" or c.kind == "climate" or c.kind == "scene" or c.kind == "sensor" then
            if c.row and c.row.callback then
                addZone(c.row, px, py, pw, ph, take(), "card", c)
            end
        end
    end
    return { zones = zones, by_letter = by_letter, by_card = by_card }
end

local Page = WidgetContainer:extend{ w = 0, h = 0 }
function Page:init()
    self.ges_events = {
        HoldBoard = { GestureRange:new{ ges = "hold", range = function() return self.dimen end } },
    }
end
function Page:getSize() return Geom:new{ w = self.w, h = self.h } end
function Page:onHoldBoard()
    if self.tab and self.tab.editMenu then self.tab:editMenu() end
    return true
end

local function paintBox(bb, x, y, w, h, fill, r, rgb)
    if rgb and bb.paintRoundedRectRGB32 then
        bb:paintRoundedRectRGB32(x, y, w, h, rgb, r or 0)
    else
        bb:paintRoundedRect(x, y, w, h, fill, r or 0)
    end
end

local function paintCard(bb, x, y, w, h, fill, border_col, r)
    r = r or S(12)
    paintBox(bb, x, y, w, h, fill or Blitbuffer.COLOR_WHITE, r, nil)
    if border_col then
        bb:paintBorder(x, y, w, h, math.max(1, S(1.5)), border_col, r)
    end
end

-- Flat cards and switches stay legible without colour on monochrome devices.
local function deskCard(bb, x, y, w, h, fill, r, rgb)
    r = r or S(14)
    paintBox(bb, x, y, w, h, fill, r, rgb)
    bb:paintBorder(x, y, w, h, math.max(1, S(1)), Shop().draw.gray(0.48), r)
end

local function paintKey(bb, x, y, w, h, opts)
    local r = math.floor(math.min(w, h) / 2)
    paintCard(bb, x, y, w, h, opts.off and Shop().draw.gray(0.35) or Blitbuffer.COLOR_WHITE,
        not opts.dark and Blitbuffer.COLOR_BLACK or nil, r)
    return x + math.floor(w / 2), y + math.floor(h / 2)
end

local function paintSwitch(bb, x, y, w, h, on, rgb)
    local r = math.floor(h / 2)
    local ink = Blitbuffer.COLOR_BLACK
    paintBox(bb, x, y, w, h, on and ink or Shop().draw.gray(0.12), r, rgb)
    bb:paintBorder(x, y, w, h, math.max(1, S(1.5)), ink, r)
    local cx = on and x + w - r or x + r
    bb:paintCircle(cx, y + r, r - S(2), ink)
    bb:paintCircle(cx, y + r, r - S(3), Blitbuffer.COLOR_WHITE)
end

function View.brightnessSteps(percent)
    return clamp(math.floor((percent or 0) / 20), 0, 5)
end

local function paintSteps(bb, x, y, sw, h, percent, rgb)
    local filled = View.brightnessSteps(percent)
    for i = 1, 5 do
        local sx = x + (i - 1) * (sw + S(4))
        paintBox(bb, sx, y, sw, h, i <= filled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            S(2), i <= filled and rgb or nil)
        bb:paintBorder(sx, y, sw, h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK, S(2))
    end
end

local function paintText(bb, str, size, x, y, opts)
    local D = Shop().draw
    return D.text(bb, tostring(str or ""), face(size), x, y, opts)
end

local function paintPill(bb, menu, x, y, w, h, label, bg, fg, border, letter)
    local r = math.floor(h / 2)
    paintBox(bb, x, y, w, h, bg or Blitbuffer.COLOR_WHITE, r, nil)
    if border then bb:paintBorder(x, y, w, h, math.max(1, S(1.5)), border, r) end
    paintText(bb, label, 12, x + math.floor(w / 2), y + math.floor(h / 2), {
        center = true, middle = true, bold = true, color = fg or Blitbuffer.COLOR_BLACK, max_width = w - S(8),
    })
    if letter then Shop().draw.badge(bb, menu, letter, x - S(3), y - S(3), S(16)) end
end

function Page:paintEditor(bb, ox, oy, c)
    local x, y, w, h = ox + c.x, oy + c.y, c.w, c.h
    local black, white, gray = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Shop().draw.gray
    local cy = y + math.floor(h / 2)
    if c.kind == "editor_header" then
        local model = c.model
        local zones = self.by_card[c]
        local done, back = zones.done, zones.back
        if back then
            paintPill(bb, self.menu, ox + back.x, oy + back.y, back.w, back.h, "‹ " .. model.back.text, white, black, black)
            x = x + back.w + S(10)
        end
        local available = ox + done.x - x - S(10)
        paintText(bb, model.title, 19, x, y, { bold = true, max_width = available })
        paintText(bb, model.subtitle, 12, x, y + S(27), { color = gray(0.7), max_width = available })
        paintPill(bb, self.menu, ox + done.x, oy + done.y, done.w, done.h, model.done.text, black, white, black)
    elseif c.kind == "section" then
        paintText(bb, c.title, 15, x, cy, { middle = true, bold = true, max_width = w })
    else
        local d = c.data
        local selected = d.on or d.selected
        local accent = self.colour and selected and colourOf(View.COOL_ACCENT) or nil
        paintCard(bb, x, y, w, h, selected and white or gray(0.06), selected and gray(0.6) or gray(0.32), S(9))
        local right = x + w - S(12)
        if d.toggle then
            paintSwitch(bb, right - S(44), cy - S(12), S(44), S(24), d.on, accent)
            right = x + w - S(70)
            if d.open then bb:paintRect(right, y + S(8), math.max(1, S(1)), h - S(16), gray(0.32)) end
        elseif d.pick then
            bb:paintCircle(right - S(12), cy, S(11), black)
            bb:paintCircle(right - S(12), cy, S(9), white)
            if d.selected then bb:paintCircle(right - S(12), cy, S(6), accent or black) end
            right = right - S(30)
        end
        if d.open then
            paintText(bb, "›", 21, right - S(16), cy, { middle = true, bold = true })
            right = right - S(23)
        end
        local text_w = right - x - S(12)
        paintText(bb, d.title, 14, x + S(12), cy - (d.detail and S(9) or 0), { middle = true, bold = true, max_width = text_w })
        if d.detail then
            paintText(bb, d.detail, 12, x + S(12), cy + S(10), { middle = true, color = gray(0.7), max_width = text_w })
        end
    end
end

function Page:paintHeader(bb, ox, oy, c)
    local D = Shop().draw
    local model = c.model
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    local left_x = px
    local btn_h = S(28)
    local btn_y = py + math.floor((ph - btn_h) / 2)
    local cz = self.by_card and self.by_card[c] or {}

    if model.mode == "room" and model.back_entry then
        local bw = S(132)
        paintPill(bb, self.menu, left_x, btn_y, bw, btn_h, "‹ " .. model.back_entry.text,
            Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, cz.back and cz.back.letter)
        left_x = left_x + bw + S(8)
    end

    local rx = px + pw
    if model.refresh_entry then
        local rw = S(68)
        rx = rx - rw
        paintPill(bb, self.menu, rx, btn_y, rw, btn_h, model.refresh_entry.text or _("Refresh"),
            Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, D.gray(0.55), cz.refresh and cz.refresh.letter)
        rx = rx - S(6)
    end
    if model.edit_entry then
        local ew = S(50)
        rx = rx - ew
        paintPill(bb, self.menu, rx, btn_y, ew, btn_h, model.edit_entry.text or _("Edit"),
            Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_BLACK, cz.edit and cz.edit.letter)
        rx = rx - S(6)
    end
    if model.all_entry then
        local aw = S(64)
        rx = rx - aw
        local on = model.all_entry.gz_bento_all and model.all_entry.gz_bento_all.on
        local warm = self.colour and on and colourOf(View.LIT_PLATE) or nil
        if warm and bb.paintRoundedRectRGB32 then
            bb:paintRoundedRectRGB32(rx, btn_y, aw, btn_h, warm, math.floor(btn_h / 2))
            bb:paintBorder(rx, btn_y, aw, btn_h, math.max(1, S(1.5)), Blitbuffer.COLOR_BLACK, math.floor(btn_h / 2))
            paintText(bb, model.all_entry.text, 12, rx + math.floor(aw / 2), btn_y + math.floor(btn_h / 2),
                { center = true, middle = true, bold = true, max_width = aw - S(8) })
            if cz.all and cz.all.letter then D.badge(bb, self.menu, cz.all.letter, rx - S(3), btn_y - S(3), S(16)) end
        else
            paintPill(bb, self.menu, rx, btn_y, aw, btn_h, model.all_entry.text,
                Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_BLACK, cz.all and cz.all.letter)
        end
        rx = rx - S(6)
    end

    local max_tw = math.max(S(60), rx - left_x - S(4))
    local sz = paintText(bb, model.title, model.mode == "room" and 16 or 19, left_x, py + S(2), { bold = true, max_width = max_tw })
    if model.subtitle and model.subtitle ~= "" then
        paintText(bb, model.subtitle, 12, left_x, py + sz.h + S(4), { color = D.gray(0.65), max_width = max_tw })
    end
end

function Page:paintClimateHero(bb, ox, oy, c)
    local Ha = HA()
    local d = c.data
    local e = d.device
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    local r = S(12)
    deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_BLACK, r)

    local pad = S(11)
    local mode_str = tostring(e.action and e.action ~= "idle" and e.action ~= "off" and e.action or e.state or ""):upper()
    local accent_hex = (e.action == "heating" or e.state == "heat") and View.HEAT_ACCENT
        or ((e.action == "cooling" or e.state == "cool") and View.COOL_DARK or nil)
    local accent = self.colour and accent_hex and colourOf(accent_hex) or nil
    local cz = self.by_card and self.by_card[c] or {}

    -- (the mode at the right, as wide as it needs up to half the card; the name gets the rest)
    local mode_w = View.textWidth(mode_str, 12, true, math.floor(pw / 2))
    bb:paintBorder(px + pw - pad - mode_w - S(7), py + pad, mode_w + S(10), S(20),
        math.max(1, S(1)), Shop().draw.gray(0.65), S(4))
    paintText(bb, mode_str, 12, px + pw - pad - mode_w - S(2), py + pad + S(2), { bold = true, color = accent or Blitbuffer.COLOR_WHITE, max_width = math.floor(pw / 2) })
    paintText(bb, devLabel(self.tab, self.house, e), 12, px + pad, py + pad, { color = Shop().draw.gray(0.25), max_width = math.max(S(20), pw - 2 * pad - mode_w - S(12)) })

    local btn_d, bx, dial_d, dx, dy = climateLayout(px, py, pw, ph, S)
    local fit = View.fitting(e, self.colour)
    local cx, cy = dx + math.floor(dial_d / 2), dy + math.floor(dial_d / 2)
    local radius = math.floor(dial_d / 2)
    bb:paintCircle(cx, cy, radius, Shop().draw.gray(0.86))
    bb:paintCircle(cx, cy, radius - S(2), Blitbuffer.COLOR_BLACK)
    local ticks = self.colour and accent_hex or "#ffffff"
    local img = art({ key = "bento-ring-" .. ticks:sub(2), svg = function()
        local marks = {}
        for i = 0, 23 do
            local angle = math.pi * i / 12
            local x, y = math.cos(angle), math.sin(angle)
            marks[#marks + 1] = line(114 + x * 87, 114 + y * 87, 114 + x * 104, 114 + y * 104, ticks, 10)
        end
        return '<svg xmlns="http://www.w3.org/2000/svg" width="228" height="228" viewBox="0 0 228 228">' .. table.concat(marks) .. '</svg>'
    end }, dial_d, dial_d)
    if img then bb:alphablitFrom(img, dx, dy, 0, 0, img:getWidth(), img:getHeight()) end
    if fit.text then
        paintText(bb, fit.text, dial_d >= S(128) and 26 or 19, cx, cy, { center = true, middle = true, bold = true,
            color = Blitbuffer.COLOR_WHITE, max_width = math.floor(dial_d * 0.67) })
    end
    if cz.dial and cz.dial.letter then Shop().draw.badge(bb, self.menu, cz.dial.letter, dx, dy, S(16)) end

    local unit = tabUnit(self.tab)
    local function stepBtn(dir, by, label)
        local t = Ha.nextTarget(e, dir, unit)
        local can = e.target ~= nil and t ~= e.target
        -- (a round key; greyed when it can go no further)
        local kx, ky = paintKey(bb, bx, by, btn_d, btn_d, { dark = true, off = not can })
        paintText(bb, label, 17, kx, ky, { center = true, middle = true, bold = true, color = Blitbuffer.COLOR_BLACK })
    end
    local mid_y = py + math.floor(ph / 2)
    stepBtn(1, mid_y - btn_d - S(4), "+")
    stepBtn(-1, mid_y + S(4), "−")

    local fy = py + ph - pad - S(15)
    local cur_txt = e.cur and T(_("%1° now"), Ha.fmt(e.cur)) or ""
    paintText(bb, cur_txt, 12, px + pad, fy, { color = Shop().draw.gray(0.25), max_width = math.floor(pw * 0.6) })
    if d.humidity then
        paintText(bb, T(_("%1 RH"), d.humidity), 12, px + pw - pad - S(52), fy, { color = Shop().draw.gray(0.25), max_width = S(52) })
    end
end

-- Match a few common scene names. Keep an initial for custom scenes
-- rather than giving an unknown action a misleading symbol.
local sceneIcons = {
    morning = '<circle cx="12" cy="12" r="4"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M5 19l2-2M17 7l2-2"/>',
    reading = '<path d="M4 20Q4 17 7 17H20M7 2H20V22H7Q4 22 4 19V5Q4 2 7 2Z"/>',
    dinner = '<path d="M6 2v8a3 3 0 0 0 6 0V2M9 2v20M18 2v20M15 2v7h3"/>',
    goodnight = '<path d="M21 13A9 9 0 1 1 11 3A7 7 0 0 0 21 13Z"/>',
    movie = '<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M10 9l5 3-5 3Z"/>',
    leaving = '<path d="M11 4H4V20H11M9 12H22M16 6l6 6-6 6"/>',
}

local function sceneIcon(label, size)
    local key = label:lower():gsub("%s", "")
    if key == "night" or key == "bedtime" then key = "goodnight" end
    if not sceneIcons[key] then return end
    return art({ key = "bento-scene-" .. key, svg = function()
        return '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#111111" stroke-width="2">'
            .. sceneIcons[key] .. '</svg>'
    end }, size, size)
end

function Page:paintMiniCard(bb, ox, oy, c)
    local D = Shop().draw
    local d = c.data
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    local cz = self.by_card and self.by_card[c] or {}
    if c.kind == "mini_scenes" then
        deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE)
        paintText(bb, _("Scenes"), 12, px + S(9), py + S(7), { bold = true, max_width = pw - S(18) })
        local scenes = d.scenes or {}
        local n = #scenes
        local gap = S(4)
        local cd = View.sceneSize(n, pw, ph, gap, S)
        local sx = px + math.floor((pw - (n * cd + math.max(0, n - 1) * gap)) / 2)
        local sy = py + math.floor((ph - cd) / 2) + S(2)
        for i, sr in ipairs(scenes) do
            local cx = sx + (i - 1) * (cd + gap)
            local kx, ky = paintKey(bb, cx, sy, cd, cd, {})
            local label = tostring(sr.text or "")
            local icon = sceneIcon(label, math.floor(cd * 0.58))
            if icon then
                bb:alphablitFrom(icon, kx - math.floor(icon:getWidth() / 2), ky - math.floor(icon:getHeight() / 2),
                    0, 0, icon:getWidth(), icon:getHeight())
            else
                local ch = label:match("^.[\128-\191]*") or ""
                paintText(bb, ch:upper(), 12, kx, ky, { center = true, middle = true, bold = true })
            end
        end
        if scenes[1] then
            paintText(bb, scenes[1].text or "", 11, px + S(9), py + ph - S(18), { color = D.gray(0.65), max_width = pw - S(18) })
        end
        return
    end

    local e = d.device
    local warm = (c.kind == "mini_porch" and e.state == "on" and self.colour) and colourOf(View.LIT_PLATE) or nil
    if warm and bb.paintRoundedRectRGB32 then
        deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE, S(12), warm)
    else
        deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE)
    end

    paintText(bb, devLabel(self.tab, self.house, e), 12, px + S(9), py + S(7), { bold = true, max_width = pw - S(26) })
    local dot_hex
    if self.colour then
        if c.kind == "mini_lock" then dot_hex = e.state == "locked" and View.SAFE or (e.state == "unlocked" and View.ALERT or View.BUSY)
        elseif c.kind == "mini_garage" then dot_hex = e.state == "closed" and View.SAFE or View.ALERT
        elseif c.kind == "mini_porch" and e.state == "on" then dot_hex = View.WARM_BULB end
    end
    local dot = dot_hex and colourOf(dot_hex) or nil
    if dot then bb:paintCircle(px + pw - S(12), py + S(13), S(4), dot) end

    -- (the drawing grows with the card: a Scribe's tall cards aren't left empty)
    local art_s = math.max(S(16), math.min(ph - S(34), math.floor(pw * 0.36), S(44)))
    local fit = View.fitting(e, self.colour)
    local img = art(fit, art_s, art_s)
    if img then bb:alphablitFrom(img, px + S(8), py + math.floor((ph - art_s + S(18)) / 2), 0, 0, img:getWidth(), img:getHeight()) end
    local st = HA().stateText(e) or ""
    paintText(bb, st, 12, px + S(12) + art_s, py + math.floor(ph / 2) + S(9), { middle = true, bold = true, max_width = pw - art_s - S(18) })
    if cz.card and cz.card.letter then D.badge(bb, self.menu, cz.card.letter, px - S(3), py - S(3), S(16)) end
end

function Page:paintFeaturedRoom(bb, ox, oy, c)
    local D = Shop().draw
    local Ha = HA()
    local d = c.data
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    local lit = d.sum.on > 0
    local warm = self.colour and lit and colourOf(View.LIT_PLATE) or nil
    if warm and bb.paintRoundedRectRGB32 then
        deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE, S(12), warm)
    else
        deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE)
    end
    local cz = self.by_card and self.by_card[c] or {}

    local pad = S(10)
    local dot = self.colour and lit and colourOf(View.WARM_BULB) or nil
    bb:paintCircle(px + pad + S(4), py + pad + S(7), S(4), dot or (lit and Blitbuffer.COLOR_BLACK or D.gray(0.3)))
    local name_room = math.max(S(20), pw - 2 * pad - S(13) - View.textWidth((d.sum.temp and (d.sum.temp .. " · ") or "") .. _("All ›"), 12, false, math.floor(pw / 2)) - S(8))
    local name_sz = paintText(bb, d.group.header.text, 13, px + pad + S(13), py + pad - S(1), { bold = true, max_width = name_room })
    if d.here then
        -- (the room sensor says you're in this room: the card followed you here)
        local hx = px + pad + S(13) + name_sz.w + S(8)
        local left = name_room - name_sz.w - S(8)
        if left >= S(40) then paintText(bb, _("You're here"), 11, hx, py + pad + S(1), { color = D.gray(0.7), max_width = left }) end
    end
    local meta = (d.sum.temp and (d.sum.temp .. " · ") or "") .. _("All ›")
    local meta_w = View.textWidth(meta, 12, false, math.floor(pw / 2))
    paintText(bb, meta, 12, px + pw - pad - meta_w, py + pad, { color = D.gray(0.7), max_width = math.floor(pw / 2) })
    if cz.header and cz.header.letter then D.badge(bb, self.menu, cz.header.letter, px - S(3), py - S(3), S(16)) end

    local iy = py + S(32)
    if d.l1 then
        local bh = S(56)
        paintCard(bb, px + pad, iy, pw - 2 * pad, bh, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, S(8))
        local l1 = d.l1
        local l1_on = l1.state == "on"
        local status = l1_on and l1.dim and l1.bri and (l1.bri .. "%") or Ha.stateText(l1)
        local l1_txt = devLabel(self.tab, self.house, l1) .. " · " .. (status or "")
        local l2_w = d.l2 and View.pillWidth(devLabel(self.tab, self.house, d.l2), pw - 2 * pad, S) or 0
        paintText(bb, l1_txt, 12, px + pad + S(8), iy + S(6), { bold = true, max_width = pw - 2 * pad - l2_w - S(16) })

        if d.l2 then
            local l2 = d.l2
            local l2_on = l2.state == "on"
            local lx = px + pw - pad - l2_w - S(6)
            paintPill(bb, self.menu, lx, iy + S(4), l2_w, S(20), devLabel(self.tab, self.house, l2),
                l2_on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                l2_on and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_BLACK)
        end

        if l1.dim then
            local bar_y = iy + bh - S(18)
            -- (five segments aligned with the tap targets: 20% to 100%)
            local sw = math.floor((pw - 2 * pad - S(16) - 4 * S(4)) / 5)
            local cur_bri = l1_on and (l1.bri or 100) or 0
            local seg_col = self.colour and colourOf(l1.rgb or View.WARM_BULB) or nil
            paintSteps(bb, px + pad + S(8), bar_y - S(2), sw, S(13), cur_bri, seg_col)
        end
        iy = iy + bh + S(6)
    end

    if d.mp then
        local mp = d.mp
        local playing = mp.state == "playing"
        local bw = S(52)
        paintText(bb, "♪ " .. (mp.title or devLabel(self.tab, self.house, mp)), 12, px + pad, iy + S(3), { bold = playing, max_width = pw - 2 * pad - bw - S(6) })
        local kx, ky = paintKey(bb, px + pw - pad - bw, iy, bw, S(24), {})
        paintText(bb, playing and _("Pause") or _("Play"), 12, kx, ky, { center = true, middle = true, bold = true, max_width = bw - S(6) })
        iy = iy + S(30)
    end
    -- the room's other devices, a line each, as many as there's room for
    for _i, fr in ipairs(View.featuredRows(d, iy, py + ph - S(8), S)) do
        local e = fr.other.device
        bb:paintRect(px + pad, fr.y, pw - 2 * pad, math.max(1, S(1)), D.gray(0.8))
        local st = Ha.stateText(e) or ""
        local st_w = View.textWidth(st, 12, false, math.floor((pw - 2 * pad) / 2))
        paintText(bb, st, 12, px + pw - pad - st_w, fr.y + S(9), { color = D.gray(0.6), max_width = math.floor((pw - 2 * pad) / 2) })
        paintText(bb, devLabel(self.tab, self.house, e), 13, px + pad, fr.y + S(8), { bold = true, max_width = math.max(S(20), pw - 2 * pad - st_w - S(10)) })
    end
end

function Page:paintRoomsCard(bb, ox, oy, c)
    local D = Shop().draw
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    paintCard(bb, px, py, pw, ph, D.gray(0.08), nil, S(14))
    local pad = S(10)
    paintText(bb, _("Rooms"), 13, px + pad, py + S(8), { bold = true, max_width = pw - 2 * pad })

    local hint = _("Tap name or switch")
    local hint_w = View.textWidth(hint, 11)
    if hint_w + View.textWidth(_("Rooms"), 13, true) + S(30) <= pw then
        paintText(bb, hint, 11, px + pw - pad - hint_w, py + S(9), { color = D.gray(0.65) })
    end
    for _i, cell in ipairs(roomCells(c, S)) do
        local rm = cell.room
        local x, y = ox + cell.x, oy + cell.y
        paintCard(bb, x, y, cell.w, cell.h, Blitbuffer.COLOR_WHITE, D.gray(0.35), S(8))
        local label_w = cell.w - cell.switch - S(12)
        local compact = cell.h < S(36)
        local cy = y + math.floor(cell.h / 2)
        paintText(bb, rm.group.header.text .. " ›", 12, x + S(8), compact and cy or cy - S(15),
            { bold = true, middle = compact, max_width = label_w })
        if not compact then
            local sub = (rm.sum.temp and (rm.sum.temp .. " · ") or "") .. (rm.sum.lights > 0 and (rm.sum.on > 0 and _("Lit") or _("Off")) or T(_("%1 here"), rm.sum.count))
            paintText(bb, sub, 11, x + S(8), cy + S(1), { color = D.gray(0.65), max_width = label_w })
        end
        if rm.all_entry then
            local on = rm.sum.on > 0
            local col = self.colour and on and colourOf(View.WARM_BULB) or nil
            paintSwitch(bb, x + cell.w - S(50), y + math.floor((cell.h - S(22)) / 2), S(44), S(22), on, col)
        end
    end
end

function Page:paintScentsCard(bb, ox, oy, c)
    local D = Shop().draw
    local d = c.data
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    local cz = self.by_card and self.by_card[c] or {}
    deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE)
    local bh = ph - S(14)
    local bw = math.floor(bh * 0.65)
    local SV = require("gzreader_scentview")
    local img = art({ key = "scent-bento-bottle", svg = function() return SV.bottleSvg(3, "#8a8a8a", 0.7) end }, bw, bh)
    if img then bb:alphablitFrom(img, px + S(12), py + S(7), 0, 0, img:getWidth(), img:getHeight()) end
    local tx = px + S(18) + bw
    paintText(bb, _("Scents"), 13, tx, py + S(8), { bold = true, max_width = pw - bw - S(78) })
    local summary = table.concat(d.lines or {}, " · ")
    paintText(bb, summary, 12, tx, py + S(27), { color = D.gray(0.7), max_width = pw - bw - S(78) })
    paintText(bb, _("Open ›"), 12, px + pw - S(56), py + math.floor(ph / 2) - S(8), { bold = true, color = D.gray(0.75) })
    if cz.card and cz.card.letter then D.badge(bb, self.menu, cz.card.letter, px - S(3), py - S(3), S(16)) end
end

function Page:paintRoomEntity(bb, ox, oy, c)
    local D = Shop().draw
    local Ha = HA()
    local e = c.device
    local px, py, pw, ph = ox + c.x, oy + c.y, c.w, c.h
    local pad = S(10)
    local cz = self.by_card and self.by_card[c] or {}

    if c.kind == "media" then
        deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_BLACK)
        local playing = e.state == "playing"
        paintText(bb, devLabel(self.tab, self.house, e) .. " · " .. (Ha.stateText(e) or ""), 12, px + pad, py + pad, { color = D.gray(0.25), max_width = pw - S(90) })
        paintText(bb, e.title or (playing and _("Playing") or _("Paused")), 15, px + pad, py + pad + S(18), { bold = true, color = Blitbuffer.COLOR_WHITE, max_width = pw - S(90) })
        local p_d = S(36)
        local px_btn = px + pw - pad - p_d
        local pkx, pky = paintKey(bb, px_btn, py + pad, p_d, p_d, { dark = true })
        paintText(bb, playing and "❚❚" or "▶", 13, pkx, pky, { center = true, middle = true, bold = true })

        local vy = py + ph - pad - S(22)
        local ctrl_w = S(82)
        paintPill(bb, self.menu, px + pw - pad - ctrl_w, vy, ctrl_w, S(22), _("Controls ›"),
            Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, D.gray(0.4), cz.controls and cz.controls.letter)

        if e.vol and Ha.can(e, "volume_set") then
            local bw = S(26)
            local mx, my = paintKey(bb, px + pad, vy, bw, S(22), { dark = true })
            paintText(bb, "−", 13, mx, my, { center = true, middle = true, bold = true })
            local bar_x = px + pad + bw + S(6)
            local bar_w = pw - 2 * pad - 2 * bw - ctrl_w - S(18)
            local sw = math.floor((bar_w - 4 * S(3)) / 5)
            local acc = self.colour and colourOf(View.COOL_ACCENT) or nil
            for i = 1, 5 do
                local sx = bar_x + (i - 1) * (sw + S(3))
                local filled = e.vol >= i * 20
                paintBox(bb, sx, vy + S(5), sw, S(12), filled and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK, S(2), filled and acc or nil)
                bb:paintBorder(sx, vy + S(5), sw, S(12), 1, D.gray(0.4), S(2))
            end
            local plus_x = bar_x + bar_w + S(4)
            local qx, qy = paintKey(bb, plus_x, vy, bw, S(22), { dark = true })
            paintText(bb, "+", 13, qx, qy, { center = true, middle = true, bold = true })
        end
        return
    end

    if c.kind == "sensor" then
        deskCard(bb, px, py, pw, ph, D.gray(0.08))
    else
        local warm = self.colour and e.domain == "light" and e.state == "on" and colourOf(View.LIT_PLATE) or nil
        if warm and bb.paintRoundedRectRGB32 then
            deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE, S(12), warm)
        else
            deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE)
        end
    end

    local art_s = math.min(S(50), ph - S(26))
    if c.kind == "dimmer" then
        -- Keep the switch above the five brightness targets.
        local on = e.state == "on"
        local x, y = px + pw - pad - S(36), py + pad
        paintCard(bb, x, y, S(36), S(38), Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, S(7))
        local dot = self.colour and on and colourOf(e.rgb or View.WARM_BULB) or nil
        bb:paintCircle(x + S(18), y + S(9), S(5), Blitbuffer.COLOR_BLACK)
        bb:paintCircle(x + S(18), y + S(9), S(4), dot or (on and Blitbuffer.COLOR_BLACK or D.gray(0.12)))
        paintCard(bb, x + S(10), y + S(17), S(16), S(16), on and Blitbuffer.COLOR_BLACK or D.gray(0.16), Blitbuffer.COLOR_BLACK, S(2))
    else
        local fit = View.fitting(e, self.colour)
        local img = art(fit, art_s, art_s)
        if img then bb:alphablitFrom(img, px + pw - pad - art_s, py + pad, 0, 0, img:getWidth(), img:getHeight()) end
        if fit.text then
            paintText(bb, fit.text, 12, px + pw - pad - math.floor(art_s / 2), py + pad + math.floor(art_s / 2), { center = true, middle = true, bold = true })
        end
    end

    paintText(bb, devLabel(self.tab, self.house, e), 13, px + pad, py + pad, { bold = true, max_width = pw - art_s - S(26) })
    paintText(bb, Ha.stateText(e) or "", 12, px + pad, py + pad + S(20), { color = D.gray(0.75), max_width = pw - art_s - S(26) })

    if c.kind == "dimmer" then
        local on = e.state == "on"
        local cur_bri = on and (e.bri or 100) or 0
        local seg_col = self.colour and colourOf(e.rgb or View.WARM_BULB) or nil
        local bar_y = py + pad + S(44)
        -- (five segments aligned with the tap targets: 20% to 100%)
        local sw = math.floor((pw - 2 * pad - 4 * S(4)) / 5)
        paintSteps(bb, px + pad, bar_y - S(1), sw, S(14), cur_bri, seg_col)
        if e.col then
            local cy = py + ph - pad - S(11)
            local cr = swatchRadius(pw - 2 * pad, #Ha.BULB_COLORS, S)
            for i, col_def in ipairs(Ha.BULB_COLORS) do
                local cx = px + pad + (i - 1) * (cr * 2 + S(6)) + cr
                if cx + cr <= px + pw - pad then
                    local swatch = self.colour and colourOf(col_def[1]) or nil
                    bb:paintCircle(cx, cy, cr, swatch or D.gray(0.35))
                    bb:paintCircle(cx, cy, cr, (on and e.rgb == col_def[1]) and Blitbuffer.COLOR_BLACK or D.gray(0.4), (on and e.rgb == col_def[1]) and 2 or 1)
                end
            end
        end
        if cz.toggle and cz.toggle.letter then D.badge(bb, self.menu, cz.toggle.letter, px - S(3), py - S(3), S(16)) end
    elseif cz.card and cz.card.letter then
        D.badge(bb, self.menu, cz.card.letter, px - S(3), py - S(3), S(16))
    end
end

function Page:paintTo(bb, x, y)
    local D = Shop().draw
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    for _i, h in ipairs(self.hots or {}) do
        h.dimen = Geom:new{ x = x + h._rel.x, y = y + h._rel.y, w = h._rel.w, h = h._rel.h }
    end
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    for _i, c in ipairs(self.cards or {}) do
        if c.kind == "editor_row" or c.kind == "editor_header" or c.kind == "section" then self:paintEditor(bb, x, y, c)
        elseif c.kind == "header" then self:paintHeader(bb, x, y, c)
        elseif c.kind == "climate_hero" then self:paintClimateHero(bb, x, y, c)
        elseif c.kind == "mini_lock" or c.kind == "mini_garage" or c.kind == "mini_porch" or c.kind == "mini_scenes" then
            self:paintMiniCard(bb, x, y, c)
        elseif c.kind == "featured_room" then self:paintFeaturedRoom(bb, x, y, c)
        elseif c.kind == "rooms_card" then self:paintRoomsCard(bb, x, y, c)
        elseif c.kind == "scents" then self:paintScentsCard(bb, x, y, c)
        elseif c.kind == "empty" then
            local px, py, pw, ph = x + c.x, y + c.y, c.w, c.h
            deskCard(bb, px, py, pw, ph, Blitbuffer.COLOR_WHITE)
            paintText(bb, _("Nothing shown on the House board"), 14, px + math.floor(pw / 2), py + S(26), { center = true, bold = true })
            paintPill(bb, self.menu, px + math.floor((pw - S(160)) / 2), py + S(52), S(160), S(28), _("Edit visible entities"),
                Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK)
        elseif c.kind == "note" and c.entry then
            paintText(bb, c.entry.text or "", 12, x + c.x, y + c.y + S(4), { color = D.gray(0.65), max_width = c.w })
        else
            self:paintRoomEntity(bb, x, y, c)
        end
    end
    for _i, h in ipairs(self.hots or {}) do
        if h.focused then D.focusRing(bb, h.dimen) end
    end
end

View.Page = Page

---------------------------------------------------------------- wiring to Menu

function View.acts(m, tab)
    return {
        open = function(id)
            tab.wall_home_page, tab.wall_room, m.page = m.page, id, 1
            m:updateItems()
        end,
        home = function()
            m._gz_wall_last = { gz_wall_room = tab.wall_room }
            tab.wall_room, m.page = nil, tab.wall_home_page or 1
            m:updateItems()
        end,
        all = function(id, on) tab:allLights(id, on) end,
    }
end

local function boardModel(m, tab)
    local bh = HouseMod().boardHidden(tab.plugin)
    local edit_entry = { text = _("Edit"), gz_bento_edit = true, callback = function() tab:editMenu() end }
    -- (the featured room: the one the room sensor says you're in, or the one chosen; nil: the first with a light)
    local featured, here
    if type(tab.featuredRoom) == "function" then
        local groups = View.groups(m.item_table).groups
        featured, here = tab:featuredRoom(function(word) return View.roomFor(groups, word) end)
    end
    local model = View.bentoModel(m.item_table, tab.house, {
        board_hidden = bh,
        room = tab.wall_room,
        act = View.acts(m, tab),
        edit_entry = edit_entry,
        featured = featured, here = here,
    })
    if tab.wall_room and model.mode ~= "room" then
        tab.wall_room = nil
        model = View.bentoModel(m.item_table, tab.house, {
            board_hidden = bh, act = View.acts(m, tab), edit_entry = edit_entry, featured = featured, here = here,
        })
    end
    return model
end

function View.build(m, tab, select_number, no_recalculate_dimen)
    local old_dimen = m.dimen and m.dimen:copy()
    local wanted = m.page or 1
    m:_recalculateDimen(no_recalculate_dimen)
    local W, H = m.item_dimen.w, m.available_height
    local touch = Device:isTouchDevice() == true
    if touch and m.inner_dimen then
        -- Like Tabs.host, use the space down to the tab bar. No pager.
        local top = m.title_bar and math.max(m.title_bar:getHeight(), m.title_bar:getSize().h) or 0
        H = math.max(H, m.inner_dimen.h - top)
    end
    local model = tab.editing and tab:editorModel() or boardModel(m, tab)
    local L = View.bentoLayout(model, W, H, S, not touch)
    local Scroller
    if touch and L.h and L.h > H then
        Scroller = require("ui/widget/container/scrollablecontainer")
        L = View.bentoLayout(model, W - Scroller:getScrollbarWidth(), H)
    end
    if not L.fits then return false end
    local key = model.mode .. "/" .. (tab.editing or tab.wall_room or "")
    local offset
    if m._gz_wall_scroll then
        if m._gz_wall and m._gz_wall.scroll_key == key then offset = m._gz_wall_scroll:getScrolledOffset() end
        m._gz_wall_scroll:onCloseWidget()
        m._gz_wall_scroll = nil
    end

    m.page_num = #L.pages
    m.page = clamp(wanted, 1, m.page_num)
    m.layout = {}
    m.item_group:clear()
    m.page_info:resetLayout()
    m.return_button:resetLayout()
    m.content_group:resetLayout()

    local cards = L.pages[m.page] and L.pages[m.page].cards or {}
    local Z = View.zones(cards, tab, tab.house, S, m.is_enable_shortcut and m.item_shortcuts or nil)
    local page = Page:new{
        w = L.w, h = L.h, L = L, menu = m, tab = tab, house = tab.house, scroll_key = key,
        cards = cards, by_card = Z.by_card, by_letter = Z.by_letter, hots = {},
        colour = require("gzreader_colour").enabled(),
    }
    local Hot = Shop().Hot
    local sorted = {}
    for _i, z in ipairs(Z.zones) do sorted[#sorted + 1] = z end
    table.sort(sorted, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        return a.x < b.x
    end)
    local frows, last_y = {}, nil
    for _i, z in ipairs(sorted) do
        local h = Hot:new{ menu = m, entry = z.entry, shop = page }
        h._rel = { x = z.x, y = z.y, w = z.w, h = z.h }
        h.dimen = Geom:new(h._rel)
        page[#page + 1] = h
        page.hots[#page.hots + 1] = h
        if not last_y or math.abs(z.y - last_y) > S(14) then
            frows[#frows + 1] = {}
            last_y = z.y
        end
        table.insert(frows[#frows], h)
    end
    for _i, r in ipairs(frows) do m.layout[#m.layout + 1] = r end
    if Scroller then
        m._gz_wall_scroll = Scroller:new{ dimen = Geom:new{ w = W, h = H }, show_parent = m.show_parent or m, page }
        if offset then
            offset.y = clamp(offset.y, 0, L.h - H)
            m._gz_wall_scroll:setScrolledOffset(offset)
        end
    end
    table.insert(m.item_group, m._gz_wall_scroll or page)
    m._gz_wall = page
    local fx, fy = 1, 1
    local back = m._gz_wall_last
    if back then
        for yy, r in ipairs(m.layout) do
            for xx, h in ipairs(r) do
                if h.entry == back or (h.entry.gz_house_id and h.entry.gz_house_id == back.gz_house_id)
                    or (h.entry.gz_bento_room and h.entry.gz_bento_room == back.gz_bento_room)
                    or (h.entry.gz_bento_all and back.gz_bento_all) then fx, fy = xx, yy end
            end
        end
    end
    m:updatePageInfo(select_number or 1)
    if (fx > 1 or fy > 1) and m.layout[fy] then
        pcall(function()
            if Device:hasDPad() then m:moveFocusTo(fx, fy, require("ui/widget/focusmanager").FOCUS_ONLY_ON_NT) end
        end)
    end
    m:mergeTitleBarIntoLayout()
    UIManager:setDirty(m.show_parent, function()
        return "ui", old_dimen and old_dimen:combine(m.dimen) or m.dimen
    end)
    return true
end

function View.apply(tab)
    local m = tab and tab.menu
    if not m or m._gz_wall_applied or type(m.updateItems) ~= "function" then return end
    m._gz_wall_applied = true
    local orig_update = m.updateItems
    m.updateItems = function(menu, select_number, no_recalculate_dimen)
        if not menu._gz_wall_failed and View.applies(menu, tab) then
            local ok, res = pcall(View.build, menu, tab, select_number, no_recalculate_dimen)
            if ok and res ~= false then return end
            if not ok then
                require("gzreader_log").warn("house board:", tostring(res))
                menu._gz_wall_failed = true
            end
        end
        menu._gz_wall = nil
        return orig_update(menu, select_number, no_recalculate_dimen)
    end
    local orig_key = m.onSelectByShortCut
    m.onSelectByShortCut = function(menu, arg, keyevent)
        local page = menu._gz_wall
        if not page then return orig_key and orig_key(menu, arg, keyevent) end
        local entry = keyevent and page.by_letter and page.by_letter[keyevent.key]
        if entry then menu:onMenuSelect(entry) end
        return true
    end
    local orig_select = m.onMenuSelect
    m.onMenuSelect = function(menu, item, ...)
        if menu._gz_wall then menu._gz_wall_last = item end
        return orig_select(menu, item, ...)
    end
    local orig_hold = m.onMenuHold
    m.onMenuHold = function(menu, item, ...)
        if menu._gz_wall and tab.editMenu then
            tab:editMenu()
            return true
        end
        if orig_hold then return orig_hold(menu, item, ...) end
    end
    local orig_back = m.onClose
    m.onClose = function(menu, ...)
        if menu._gz_wall and tab.editing then
            tab:editBack()
            return true
        end
        if menu._gz_wall and tab.wall_room then
            View.acts(menu, tab).home()
            return true
        end
        if orig_back then return orig_back(menu, ...) end
    end
    local orig_close = m.onCloseWidget
    m.onCloseWidget = function(menu, ...)
        View.free()
        if orig_close then return orig_close(menu, ...) end
    end
    if View.applies(m, tab) then pcall(m.updateItems, m) end
end

return View
