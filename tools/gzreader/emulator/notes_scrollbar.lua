-- A tap on the Notes board's scroll bar (the dates down its right edge): how
-- long it takes and where the time goes. The owner's Scribe Colorsoft logged
-- "a gesture took 4 s (3.7 s CPU): slowest handler gzreader_datebar.lua" for
-- taps there (2026-12-18 and 2026-12-20). With demo/mock_memos.py --sample
-- --many 150 on 127.0.0.1:18090, on a touch model (the notes in columns):
-- GZ_EMU_MODEL=scribe. GZ_EMU_COLOUR=1 draws the notes in colour, as on a
-- Colorsoft (this panel is grey). Writes <out>/notes-scrollbar.txt: each
-- tap's CPU time (the tap itself, then the repaint after it), and in it the
-- notes laid out to be measured (Notes.paperHeight), the notes' pictures
-- (Sticky.image) and their tilt (Sticky.rotate, part of the pictures).
local COLOUR = os.getenv("GZ_EMU_COLOUR") == "1"
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function note(what) lines[#lines + 1] = what end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function Notes() return require("gzreader_notes") end
local T = {}
local function wrap(mod, name, key)
    local orig = mod[name]
    mod[name] = function(...)
        local t0 = os.clock()
        local r = { orig(...) }
        T[key] = (T[key] or 0) + os.clock() - t0
        T[key .. "_n"] = (T[key .. "_n"] or 0) + 1
        return unpack(r)
    end
end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function(E)
    if COLOUR then require("gzreader_colour").enabled = function() return true end end
    local Sticky = require("gzreader_sticky")
    wrap(Sticky, "rotate", "rotate")
    wrap(Sticky, "image", "image")
    wrap(Notes(), "paperHeight", "measure")
    E.say("connect ->", tostring(Notes().connect(plugin(), "127.0.0.1:18090", "memos-test-token")))
    if Notes().connect_menu then UIM():close(Notes().connect_menu, "full"); Notes().connect_menu = nil end
    Notes().show(plugin())
end, after = 60 })
add({ fn = function()
    local b = Notes().board
    local sc = b and b._gz_scroll
    note(string.format("board: %s notes, columns %s, the scroll bar %s; %s", tostring(sc and sc.total), tostring(sc and sc.cols),
        sc and sc.bar and "there" or "missing", COLOUR and "notes in colour" or "notes in grey"))
end, after = 1 })

-- a tap `frac` of the way down the bar, after the board was still `wait` seconds (as a hand would);
-- `cold`: every note's height forgotten first, and measuring ahead stopped (a tap before it was done)
local function tap(label, frac, wait, cold)
    add({ fn = function()
        local b = Notes().board
        local sc = b and b._gz_scroll
        local bar = sc and sc.bar
        if not (bar and bar.dimen and bar.dimen.y) then note(label .. ": no scroll bar on screen"); return end
        if cold then
            Notes().heights = {}
            Notes().ahead_run = Notes().ahead_run + 1
        end
        for k in pairs(T) do T[k] = 0 end
        local x = bar.dimen.x + math.floor(bar.dimen.w / 2)
        local y = bar.dimen.y + math.floor(bar.dimen.h * frac)
        local c0 = os.clock()
        bar:onTapBar(nil, { pos = { x = x, y = y } })
        local c1 = os.clock()
        UIM():forceRePaint()
        local c2 = os.clock()
        note(string.format("%s: the tap %.0f ms CPU, the repaint %.0f ms | %d notes measured %.0f ms | %d pictures %.0f ms, their tilt %.0f ms | at note %s of %s",
            label, (c1 - c0) * 1000, (c2 - c1) * 1000, T.measure_n or 0, (T.measure or 0) * 1000, T.image_n or 0, (T.image or 0) * 1000,
            (T.rotate or 0) * 1000, tostring(b._gz_first), tostring(sc.total)))
    end, after = wait or 15 })
end
-- (each tap's `after` is how long the board is then left still: the next tap comes after it)
tap("far down (90%), nothing measured yet", 0.9, 15, true)
tap("back to the top (0%)", 0.0, 1)
-- the top drawn again with every height forgotten: then still for 30 s (drawing and measuring ahead)
add({ fn = function()
    Notes().heights = {}
    local b = Notes().board
    b:updateItems()
    UIM():forceRePaint()
end, after = 30 })
tap("far down (90%), after the board was still", 0.9)
tap("near the top (10%)", 0.1)
tap("the middle (50%)", 0.5)
tap("three quarters (75%)", 0.75)
add({ shot = "notes-scrollbar" })
add({ fn = function(E)
    local f = io.open(E.out .. "/notes-scrollbar.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
    for _i, l in ipairs(lines) do E.say("scrollbar", l) end
end, after = 0.5 })
return s
