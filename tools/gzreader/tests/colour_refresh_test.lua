-- Colour on colour Kindles (frontend/device/kindle/gzcolourrefresh.lua): with colour on the driver is
-- never asked to dither (that request is what removed the colour), and picture content is refreshed
-- with the driver's colour waveforms (the owner's Scribe Colorsoft showed picture books and the sleep
-- screen in greys, 2026-12-13).
--   luajit colour_refresh_test.lua <repo>
local REPO = arg[1]
local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local said = {}
package.loaded["logger"] = { info = function(...) local t = {} for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end said[#said + 1] = table.concat(t, " ") end }
local R = dofile(REPO .. "/frontend/device/kindle/gzcolourrefresh.lua")
-- the Kindle's numbers (ffi/mxcfb_kindle_h.lua)
local C = { WAVEFORM_MODE_AUTO = 257, MTK_WAVEFORM_MODE_DU = 1, MTK_WAVEFORM_MODE_GC16 = 2, MTK_WAVEFORM_MODE_GLR16 = 4, MTK_WAVEFORM_MODE_GLD16 = 5,
    MTK_WAVEFORM_MODE_A2 = 6, MTK_WAVEFORM_MODE_GLKW16 = 9 }
local modes = { full = 2, flashui = 257, reagl = { [4] = true, [5] = true }, colour = 14, colour_reagl = 15 }
local function plan(...) local wf, hint, whole = R.plan(...); return table.concat({ tostring(wf), tostring(hint), tostring(whole) }, " ") end
-- (wf, dither, colour, flashing, big, modes, mode)
check(plan(4, true, true, false, true, modes, "colour") == "15 nil true", "a picture page turned (REAGL), colour on: the colour REAGL waveform, as a whole update, the driver not asked to dither")
check(plan(2, true, true, true, true, modes, "colour") == "14 nil false", "…its flashing refresh, and the sleep screen (GC16): the colour waveform, no dithering")
check(plan(4, true, true, true, true, modes, "colour") == "14 nil false", "a picture page flashed with the REAGL waveform: the flashing colour one")
check(plan(257, true, true, true, true, modes, "colour") == "14 nil false" and plan(257, true, true, true, false, modes, "colour") == "257 nil false"
    and plan(257, true, true, false, true, modes, "colour") == "257 nil false", "a flashing screen of pictures (covers, a wallpaper) a quarter of the screen or more: the colour waveform; a small or unflashed one keeps its own")
check(plan(4, nil, true, false, true, modes, "colour") == "4 nil false" and plan(4, false, true, false, true, modes, "colour") == "4 nil false", "a page of text: REAGL as before")
check(plan(1, true, true, false, false, modes, "colour") == "1 nil false" and plan(6, true, true, false, false, modes, "colour") == "6 nil false"
    and plan(9, true, true, false, true, modes, "colour") == "9 nil false", "the fast waveforms and night mode's: their own, never dithered by the driver (that is what took the colour away)")
check(plan(4, true, false, false, true, modes, "colour") == "4 true false" and plan(2, true, false, true, true, modes, "every") == "2 true false", "colour rendering off: exactly as before, dithering too")
check(plan(4, nil, true, false, true, modes, "every") == "15 nil true" and plan(2, nil, true, true, true, modes, "every") == "14 nil false"
    and plan(257, nil, true, true, true, modes, "every") == "257 nil false" and plan(1, nil, true, false, false, modes, "every") == "1 nil false",
    "Every page: pages of text too; menus and the fast waveforms keep theirs")
check(plan(4, true, true, false, true, modes, "nodither") == "4 nil false" and plan(2, true, true, true, true, modes, "nodither") == "2 nil false", "Usual refreshes, colour kept: KOReader's waveforms, only never dithered")
check(plan(4, true, true, false, true, modes, "off") == "4 true false" and plan(2, true, true, true, true, modes, "off") == "2 true false", "Off: KOReader's own")
local kept = {}
_G.G_reader_settings = { readSetting = function(_s, k) return kept[k] end, saveSetting = function(_s, k, v) kept[k] = v end }
check(R.mode() == "colour", "Pictures and highlights to begin with")
kept[R.SETTING] = "all"; check(R.mode() == "colour", "a setting it doesn't know (an earlier test build's): the same")
kept[R.SETTING] = nil
check(R.GCC16 == 14 and R.GLRC16 == 15, "the driver's colour waveforms by number")

local calls = {}
local colour_on = true
local screen = { waveform_reagl = 4, getWidth = function() return 100 end, getHeight = function() return 100 end, isColorEnabled = function() return colour_on end }
screen.mech_refresh = function(fb, flashing, wf, x, y, w, h, dither) calls[#calls + 1] = { flashing, wf, x, y, w, h, dither, fb.waveform_reagl }; return "done" end
check(R.install(screen, C) == true and R.install(screen, C) == false, "put in once")
local ret = screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 1, 2, 3, 4, true)
local c = calls[#calls]
check(ret == "done" and c[1] == false and c[2] == 15 and c[3] == 1 and c[4] == 2 and c[5] == 3 and c[6] == 4 and c[7] == nil,
    "the screen's refresh: the same call (region, flash) with the colour REAGL waveform and no dither hint")
check(c[8] == 15 and screen.waveform_reagl == 4, "…sent as KOReader sends its REAGL waveform (a whole update, after the one before), for that call only")
screen:mech_refresh(true, C.MTK_WAVEFORM_MODE_GC16, 0, 0, 100, 100, true)
check(calls[#calls][1] == true and calls[#calls][2] == 14 and calls[#calls][7] == nil and calls[#calls][8] == 4, "the sleep screen (a flashing picture): the colour waveform, still flashing, not dithered")
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil)
check(calls[#calls][2] == 4, "no picture hint: REAGL")
local failing = screen.mech_refresh
local okf = pcall(function()
    local s2 = { waveform_reagl = 4, isColorEnabled = function() return true end, mech_refresh = function() error("boom") end }
    R.install(s2, C)
    local okr = pcall(s2.mech_refresh, s2, false, 4, 0, 0, 1, 1, true)
    assert(not okr and s2.waveform_reagl == 4)
end)
local mark = #said -- (that second screen began the count of lines again)
check(okf and failing == screen.mech_refresh, "a refresh that fails still leaves KOReader's REAGL number as it was")
colour_on = false
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, true)
check(calls[#calls][2] == 4 and calls[#calls][7] == true, "colour switched off in KOReader's settings: REAGL, dithered as before")
screen.isColorEnabled = function() error("no") end
check(pcall(screen.mech_refresh, screen, false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 1, 1, true) and calls[#calls][2] == 4, "a screen that can't say: as before, no error")
-- what a log shows afterwards
local all = table.concat(said, "\n")
check(said[1]:find("colour refresh: on, mode colour", 1, true) ~= nil, "crash.log says it's on and how, at start")
check(all:find("colour waveform 4 -> 15 pictures true dither nil colour true flash false part", 1, true) ~= nil
    and all:find("waveform 2 -> 14 pictures true dither nil colour true flash true page", 1, true) ~= nil
    and all:find("waveform 4 -> 4 pictures true dither true colour false", 1, true) ~= nil,
    "…and each kind of refresh once: the waveform asked for and used, pictures or not, dithered or not, colour or not")
colour_on = true
screen.isColorEnabled = function() return colour_on end
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil)
local before = #said
for _i = 1, 5 do screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil) end
check(#said == before, "the same kind again: not said again")
for i = 1, 40 do screen:mech_refresh(false, 1000 + i, 0, 0, 10, 10, nil) end
check(#said - mark <= 16, "at most 16 kinds a start")
kept[R.SETTING] = "every"
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil)
check(calls[#calls][2] == 15 and calls[#calls][7] == nil, "set to Every page: a text page's refresh is the colour one")
kept[R.SETTING] = "nodither"
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, true)
check(calls[#calls][2] == 4 and calls[#calls][7] == nil, "Usual refreshes, colour kept: the driver isn't asked to dither")
kept[R.SETTING] = "off"
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, true)
check(calls[#calls][2] == 4 and calls[#calls][7] == true, "Off: as KOReader asked")
-- Reading the page is opt-in. Fake a rotated or padded buffer via logical coordinates.
local reads, count, delta = 0, 4, 8
local bb = {
    getBoundedRect = function(_, x, y, w, h) return x, y, math.min(100, w), math.min(100, h) end,
    getPixel = function(_, x, y)
        assert(x >= 2 and x < 102 and y >= 3 and y < 103)
        reads = reads + 1
        local blue = y == 3 and x < 2 + count and delta or 0
        return { getColorRGB32 = function() return { r = 100, g = 100, b = 100 + blue } end }
    end,
}
screen.bb = bb
local function page(wf)
    reads = 0
    screen:mech_refresh(false, wf, 2, 3, 120, 105, false)
    return calls[#calls][2]
end
kept[R.SETTING] = "colour"
check(page(4) == 4 and reads == 0, "default skips pixel checks")
kept[R.SETTING] = "detect"
check(page(4) == 4 and reads == 10000, "four coloured pixels in 100 by 100 stay below the threshold")
count = 5
check(page(4) == 15 and reads == 5 and calls[#calls][7] == nil and screen.waveform_reagl == 4,
    "five qualifying pixels select colour REAGL early without asking for dithering")
check(page(2) == 14, "colour in a full update uses GCC16")
delta = 7
check(page(4) == 4, "channel differences below eight count as grey")
for _, wf in ipairs({ 1, 6, 257, 9 }) do
    check(page(wf) == wf and reads == 0, "skip non-page waveform " .. wf)
end
screen.night_mode = true
check(page(4) == 4 and reads == 0, "night mode keeps its own waveform")
screen.night_mode = false
colour_on = false
check(page(4) == 4 and reads == 0, "colour rendering off skips detection")
colour_on = true
screen.bb = {}
check(page(4) == 4, "unavailable pixels leave the original waveform alone")
kept[R.SETTING] = nil
local sec = assert(io.open(REPO .. "/plugins/zenos.koplugin/modules/settings/sections/gz_screen_refresh.lua")):read("*a")
check(sec:find('text = _("Colour refresh")', 1, true) and sec:find('choice("colour", _("Pictures and highlights")', 1, true) and sec:find('choice("detect", _("Detect colour on pages")', 1, true) and sec:find('choice("every", _("Every page")', 1, true)
    and sec:find('choice("nodither", _("Usual refreshes, colour kept")', 1, true) and sec:find('choice("off", _("Off")', 1, true)
    and sec:find("Device.screen._gz_colour_refresh == true", 1, true), "Settings offers the five, on colour Kindles only")
check(R.install(nil, C) == false and R.install({}, C) == false, "no screen, or one without this kind of refresh: nothing done")

local dev = assert(io.open(REPO .. "/frontend/device/kindle/device.lua")):read("*a")
local n = select(2, dev:gsub('require%("device/kindle/gzcolourrefresh"%)%.install%(self%.screen%)', ""))
local a1 = dev:find("function KindleScribeColorSoft:init()", 1, true)
local a2 = dev:find("function KindleColorSoft:init()", 1, true)
local i1 = dev:find('gzcolourrefresh").install', a1, true)
local i2 = dev:find('gzcolourrefresh").install', a2, true)
check(n == 2 and i1 and i1 - a1 < 1600 and i2 and i2 - a2 < 1600, "the two colour Kindles put it in at start (and no other Kindle)")
local hdr = io.open((arg[2] or "") .. "/ffi/mxcfb_kindle_h.lua")
if hdr then
    local h = hdr:read("*a"); hdr:close()
    check(h:find("WAVEFORM_MODE_AUTO = 257;", 1, true) and h:find("MTK_WAVEFORM_MODE_GLR16 = 4;", 1, true) and h:find("MTK_WAVEFORM_MODE_GLD16 = 5;", 1, true)
        and h:find("MTK_WAVEFORM_MODE_GC16 = 2;", 1, true), "KOReader's Kindle header has the waveforms by these names")
end
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
