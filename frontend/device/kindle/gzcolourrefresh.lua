--[[--
GZreader: colour pages on colour Kindles (Colorsoft, Scribe Colorsoft).

KOReader refreshes a book's page with the REAGL waveform ("partial": GLR16), and
every few pages with GC16 ("full"). On these Kindles both are grey waveforms: a
picture book's page came up in greys (and banded), and only showed its colours
while a menu was open over it, because menus refresh with the driver's own choice
("ui": AUTO), which is the one that drives the colour layer. Closing the menu
refreshed the page with REAGL again: grey again. (The owner's Scribe Colorsoft,
2026-12-13.)

So: when colour is on and the refresh is of picture content (KOReader's `dither`
hint: a page a good part of which is pictures, a colour highlight, a cover view),
the grey waveforms are swapped for AUTO. Text pages keep REAGL (crisper, no
flash), and so does everything with colour rendering turned off.
]]

local Refresh = {}

--- The waveform to use (pure): `wf` as KOReader chose it; `dither`: its picture-content hint;
--- `colour`: colour rendering is on; `modes`: { grey = { [waveform] = true }, auto = waveform }.
function Refresh.waveform(wf, dither, colour, modes)
    if dither and colour and modes.grey[wf] then return modes.auto end
    return wf
end

--- Wrap the screen's refresh (once). `C`: the Kindle's waveform constants (ffi.C; a table in tests).
function Refresh.install(screen, C)
    if not (screen and type(screen.mech_refresh) == "function") or screen._gz_colour_refresh then return false end
    C = C or require("ffi").C
    local modes = { auto = C.WAVEFORM_MODE_AUTO, grey = {
        [C.MTK_WAVEFORM_MODE_GLR16] = true, [C.MTK_WAVEFORM_MODE_GLD16] = true, [C.MTK_WAVEFORM_MODE_GC16] = true,
    } }
    local mech = screen.mech_refresh
    screen._gz_colour_refresh = true
    Refresh.seen, Refresh.said = {}, 0
    -- Each kind of refresh is said once in crash.log (at most 16 lines a start): the waveform asked
    -- for, the one used, whether it was flagged as pictures, whether colour is on, and whether it
    -- was most of the screen. That is what tells, from a log, why a page did or didn't get its colours.
    local function note(asked, used, dither, colour, flashing, big)
        local key = table.concat({ tostring(asked), tostring(used), tostring(dither), tostring(colour), tostring(flashing), tostring(big) }, "|")
        if Refresh.seen[key] or Refresh.said >= 16 then return end
        Refresh.seen[key] = true
        Refresh.said = Refresh.said + 1
        pcall(function()
            require("logger").info("GZreader: colour refresh: waveform", asked, "->", used, "pictures", tostring(dither), "colour", tostring(colour),
                "flash", tostring(flashing), big and "page" or "part")
        end)
    end
    screen.mech_refresh = function(fb, is_flashing, waveform_mode, x, y, w, h, dither)
        local colour = false
        if fb.isColorEnabled then
            local ok, on = pcall(fb.isColorEnabled, fb)
            colour = ok and on == true
        end
        local used = Refresh.waveform(waveform_mode, dither, colour, modes)
        local big = false
        pcall(function() big = (w or 0) * (h or 0) >= 0.5 * fb:getWidth() * fb:getHeight() end)
        note(waveform_mode, used, dither, colour, is_flashing, big)
        return mech(fb, is_flashing, used, x, y, w, h, dither)
    end
    pcall(function() require("logger").info("GZreader: colour refresh: on (grey page waveforms become AUTO for picture pages)") end)
    return true
end

return Refresh
