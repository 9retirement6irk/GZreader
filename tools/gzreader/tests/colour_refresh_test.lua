-- Colour pages on colour Kindles (frontend/device/kindle/gzcolourrefresh.lua): a picture page is
-- refreshed with the driver's AUTO waveform, not the grey REAGL / GC16 ones (the owner's Scribe
-- Colorsoft showed picture books in greys until a menu was opened, 2026-12-13).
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
local modes = { auto = 257, grey = { [4] = true, [5] = true, [2] = true } }
check(R.waveform(4, true, true, modes) == 257, "a picture page turned (REAGL), colour on: AUTO")
check(R.waveform(2, true, true, modes) == 257, "…its full refresh (GC16): AUTO")
check(R.waveform(4, nil, true, modes) == 4 and R.waveform(4, false, true, modes) == 4, "a page of text: REAGL as before")
check(R.waveform(4, true, false, modes) == 4, "colour rendering off: as before")
check(R.waveform(1, true, true, modes) == 1 and R.waveform(6, true, true, modes) == 6 and R.waveform(9, true, true, modes) == 9 and R.waveform(257, true, true, modes) == 257,
    "the fast ones, night mode's and AUTO itself: left alone")

-- how widely: the setting
check(R.waveform(4, nil, true, modes, "all") == 257 and R.waveform(2, nil, true, modes, "all") == 257 and R.waveform(4, nil, false, modes, "all") == 4
    and R.waveform(1, nil, true, modes, "all") == 1, "Everything: text pages, Home and the sleep screen too (the fast waveforms left alone; nothing with colour off)")
check(R.waveform(4, nil, true, modes, "pictures") == 4 and R.waveform(4, true, true, modes, "pictures") == 257, "Pictures only: as above")
check(R.waveform(4, true, true, modes, "off") == 4 and R.waveform(2, true, true, modes, "off") == 2, "Off: KOReader's own")
check(R.waveform(4, nil, true, modes, "plain") == 257, "Everything, without dithering: the same waveforms")
local kept = {}
_G.G_reader_settings = { readSetting = function(_s, k) return kept[k] end, saveSetting = function(_s, k, v) kept[k] = v end }
check(R.mode() == "all", "Everything to begin with")
kept[R.SETTING] = "nonsense"; check(R.mode() == "all", "a setting it doesn't know: Everything")
kept[R.SETTING] = "pictures" -- (the checks below are of Pictures only)

local calls = {}
local colour_on = true
local screen = { mech_refresh = function(_fb, flashing, wf, x, y, w, h, dither) calls[#calls + 1] = { flashing, wf, x, y, w, h, dither }; return "done" end,
    isColorEnabled = function() return colour_on end }
check(R.install(screen, C) == true and R.install(screen, C) == false, "put in once")
local ret = screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 1, 2, 3, 4, true)
local c = calls[#calls]
check(ret == "done" and c[1] == false and c[2] == 257 and c[3] == 1 and c[4] == 2 and c[5] == 3 and c[6] == 4 and c[7] == true,
    "the screen's refresh: the same call with the waveform swapped (the region, the flash and the dither hint untouched)")
screen:mech_refresh(true, C.MTK_WAVEFORM_MODE_GC16, 0, 0, 10, 10, true)
check(calls[#calls][1] == true and calls[#calls][2] == 257, "a flashing refresh stays flashing")
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil)
check(calls[#calls][2] == 4, "no picture hint: REAGL")
colour_on = false
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, true)
check(calls[#calls][2] == 4, "colour switched off in KOReader's settings: REAGL")
screen.isColorEnabled = function() error("no") end
check(pcall(screen.mech_refresh, screen, false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 1, 1, true) and calls[#calls][2] == 4, "a screen that can't say: as before, no error")
-- what a log shows afterwards
local all = table.concat(said, "\n")
check(said[1]:find("colour refresh: on, mode pictures", 1, true) ~= nil, "crash.log says it's on and how, at start")
check(all:find("pictures waveform 4 -> 257 pictures true colour true flash false part", 1, true) ~= nil
    and all:find("waveform 4 -> 4 pictures nil colour true", 1, true) ~= nil and all:find("waveform 4 -> 4 pictures true colour false", 1, true) ~= nil,
    "…and each kind of refresh once: the waveform asked for and used, pictures or not, colour or not")
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil)
local before = #said
for _i = 1, 5 do screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil) end
check(#said == before, "the same kind again: not said again")
for i = 1, 40 do screen:mech_refresh(false, 1000 + i, 0, 0, 10, 10, nil) end
check(#said <= 17, "at most 16 kinds a start")
screen.isColorEnabled = function() return true end
kept[R.SETTING] = "all"
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, nil)
check(calls[#calls][2] == 257 and calls[#calls][7] == nil, "set to Everything: a text page's refresh shows colour")
kept[R.SETTING] = "plain"
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, true)
check(calls[#calls][2] == 257 and calls[#calls][7] == nil, "…without dithering: the driver isn't asked to dither")
kept[R.SETTING] = "off"
screen:mech_refresh(false, C.MTK_WAVEFORM_MODE_GLR16, 0, 0, 10, 10, true)
check(calls[#calls][2] == 4 and calls[#calls][7] == true, "Off: as KOReader asked")
local sec = assert(io.open(REPO .. "/plugins/zenos.koplugin/modules/settings/sections/gz_screen_refresh.lua")):read("*a")
check(sec:find('text = _("Colour refresh")', 1, true) and sec:find('choice("all", _("Everything")', 1, true) and sec:find('choice("pictures", _("Pictures only")', 1, true)
    and sec:find('choice("plain", _("Everything, without dithering")', 1, true) and sec:find('choice("off", _("Off")', 1, true)
    and sec:find("Device.screen._gz_colour_refresh == true", 1, true), "Settings offers the four, on colour Kindles only")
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
