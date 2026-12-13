--[[--
GZreader: colour on colour Kindles (Colorsoft, Scribe Colorsoft).

What was wrong (the owner's Scribe Colorsoft, 2026-12-13: picture books, and later the
sleep screen, in greys; colour only while a menu was open over the page):

- KOReader flags picture content with a `dither` hint and, on Kindles, turns that into
  the driver's 16-grey dithering (MTK_EPDC_FLAG_USE_DITHERING_Y4). On the Scribe
  Colorsoft that request sends the picture round the driver's colour engine: the panel
  only gets brightness, so everything is grey whatever the waveform. So the very
  refreshes that carry pictures were the ones that lost their colour; a menu's refresh
  carries no hint, which is why colour showed under it. (GZreader's first try swapped
  the waveform for AUTO and kept the hint: still grey, as the log showed.)
- The driver has waveforms made for colour content, GCC16 (flashing) and GLRC16 (the
  REAGL one), and never picks them by itself.

Both are what KOReader itself does since October 2026 (koreader-base #2557, "Improve
support of Kindle color panels"); GZreader's KOReader (v2026.07.1) is older, and `ffi/`
comes with KOReader's package, so it is done here, round the screen's refresh.

With colour rendering on, the driver is never asked to dither, and (the setting
`gzreader_colour_refresh`; Settings → Display and light → Screen → E-ink settings →
Colour refresh):

- "colour" (the default): refreshes flagged as pictures (a page a good part of which is
  pictures, a colour highlight, covers, the sleep screen) use the colour waveforms;
- "every": every page refresh does, pages of text too;
- "nodither": KOReader's own waveforms, only without the dithering;
- "off": untouched.

Nothing changes with colour rendering turned off.
]]

local Refresh = {
    SETTING = "gzreader_colour_refresh",
    MODES = { colour = true, every = true, nodither = true, off = true },
    -- (the Kindle driver's numbers for its colour waveforms; KOReader's header of this version doesn't have them)
    GCC16 = 14, GLRC16 = 15,
    -- (a flashing refresh of a menu-like screen counts as a page from this share of the screen)
    BIG = 0.25,
}

--- The setting: "colour" unless one of the others was chosen.
function Refresh.mode()
    local gs = rawget(_G, "G_reader_settings")
    local m = gs and gs:readSetting(Refresh.SETTING)
    return Refresh.MODES[m] and m or "colour"
end

--- What to ask the driver for (pure). `wf`: the waveform KOReader chose; `dither`: its
--- picture hint; `colour`: colour rendering is on; `flashing`; `big`: at least BIG of the
--- screen; `modes`: { full, reagl = { [waveform] = true }, flashui, colour, colour_reagl };
--- `mode`: the setting. Returns the waveform, the hint to pass on, and whether the
--- waveform is the colour REAGL one (which must be sent as a whole update).
function Refresh.plan(wf, dither, colour, flashing, big, modes, mode)
    if mode == "off" or not colour then return wf, dither, false end
    if mode == "nodither" then return wf, nil, false end
    if mode == "every" or dither then
        if wf == modes.full then return modes.colour, nil, false end
        if modes.reagl[wf] then
            if flashing then return modes.colour, nil, false end
            return modes.colour_reagl, nil, true
        end
        -- (a flashing refresh of pictures that isn't a book's page: a screen of covers, a wallpaper)
        if dither and flashing and big and wf == modes.flashui then return modes.colour, nil, false end
    end
    return wf, nil, false
end

--- Wrap the screen's refresh (once). `C`: the Kindle's waveform constants (ffi.C; a table in tests).
function Refresh.install(screen, C)
    if not (screen and type(screen.mech_refresh) == "function") or screen._gz_colour_refresh then return false end
    C = C or require("ffi").C
    local modes = {
        full = C.MTK_WAVEFORM_MODE_GC16, flashui = C.WAVEFORM_MODE_AUTO,
        reagl = { [C.MTK_WAVEFORM_MODE_GLR16] = true, [C.MTK_WAVEFORM_MODE_GLD16] = true },
        colour = Refresh.GCC16, colour_reagl = Refresh.GLRC16,
    }
    local mech = screen.mech_refresh
    screen._gz_colour_refresh = true
    Refresh.seen, Refresh.said = {}, 0
    -- Each kind of refresh is said once in crash.log (at most 16 lines a start): the waveform asked
    -- for and the one used, whether it was flagged as pictures and whether the driver is asked to
    -- dither, whether colour is on, and its size. That tells, from a log, why a page did or didn't
    -- get its colours.
    local function note(asked, used, dither, hint, colour, flashing, big)
        local key = table.concat({ tostring(asked), tostring(used), tostring(dither), tostring(hint), tostring(colour), tostring(flashing), tostring(big) }, "|")
        if Refresh.seen[key] or Refresh.said >= 16 then return end
        Refresh.seen[key] = true
        Refresh.said = Refresh.said + 1
        pcall(function()
            require("logger").info("GZreader: colour refresh:", Refresh.mode(), "waveform", asked, "->", used, "pictures", tostring(dither), "dither", tostring(hint),
                "colour", tostring(colour), "flash", tostring(flashing), big and "page" or "part")
        end)
    end
    screen.mech_refresh = function(fb, is_flashing, waveform_mode, x, y, w, h, dither)
        local colour = false
        if fb.isColorEnabled then
            local ok, on = pcall(fb.isColorEnabled, fb)
            colour = ok and on == true
        end
        local big = false
        pcall(function() big = (w or 0) * (h or 0) >= Refresh.BIG * fb:getWidth() * fb:getHeight() end)
        local used, hint, whole = Refresh.plan(waveform_mode, dither, colour, is_flashing, big, modes, Refresh.mode())
        note(waveform_mode, used, dither, hint, colour, is_flashing, big)
        if not whole then return mech(fb, is_flashing, used, x, y, w, h, hint) end
        -- The colour REAGL waveform, like the grey one, must go as a whole ("full") update that waits
        -- for the one before it. KOReader's refresh does both for its REAGL waveform by number
        -- (fb.waveform_reagl), so for this one call that number is the colour one.
        local was = fb.waveform_reagl
        fb.waveform_reagl = used
        local ok, r = pcall(mech, fb, is_flashing, used, x, y, w, h, hint)
        fb.waveform_reagl = was
        if not ok then error(r, 0) end
        return r
    end
    pcall(function() require("logger").info("GZreader: colour refresh: on, mode " .. Refresh.mode()) end)
    return true
end

return Refresh
