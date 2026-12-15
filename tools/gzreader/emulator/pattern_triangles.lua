-- Pattern Tiles and Triangles on the game board (gzreader_patterntiles.lua, gzreader_triangles.lua and their
-- screens): the board's second page with six cards; Pattern Tiles: a match, a run broken, a hint, a tray
-- cleared; Triangles: lines drawn, a triangle filled, a miss, a hint, the picture finished.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh pattern_triangles.lua <out>
-- GZ_EMU_COLOUR=1: colour is switched on and each shot is also painted in colour (<name>-colour.png).
-- Checks in <out>/pt-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_EMU_COLOUR") == "1"
local function closeAwards()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
end
-- (a shot; in colour too when asked: the page painted on a colour canvas, as emulator/colour_shots.lua does)
local function shot(name)
    add({ shot = name })
    if COLOUR then
        add({ fn = function(E)
            local Blitbuffer = require("ffi/blitbuffer")
            local Screen = require("device").screen
            local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
            bb:fill(Blitbuffer.COLOR_WHITE)
            local top = UIM()._window_stack[#UIM()._window_stack].widget
            top:paintTo(bb, 0, 0)
            bb:writePNG(E.out .. "/" .. name .. "-colour.png")
            bb:free()
        end, after = 1 })
    end
end
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    if COLOUR then
        local Screen = require("device").screen
        Screen.isColorEnabled = function() return true end
        Screen.isColorScreen = function() return true end
        require("device").hasColorScreen = function() return true end
        require("gzreader_colour").enabled = function() return true end
    end
    require("gzreader_gameboard").applySetup(plugin(), { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    require("gzreader_gameboardscreen").tab_at = 2
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
shot("pt-1-board-puzzles")
add({ fn = function(E)
    local b = E.board
    local inside, named = true, true
    for _i, c in ipairs(b.cards) do
        if c.x < 0 or c.x + c.w > b.dimen.w or c.h < 60 then inside = false end
        if c.name:getSize().w > c.w then named = false end
    end
    check(E, #b.cards == 6 and inside and named and b.cards[5].kind == "pattern" and b.cards[6].kind == "triangles" and b.cards[5].y > b.cards[1].y,
        "the board's Puzzles tab: six cards, Pattern Tiles and Triangles in its second row, every name fits")
    E.page = require("gzreader_patterntilesscreen").show(plugin(), {})
end, after = 4 })
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_patterntiles")
    local k = select(2, G.state(plugin()))
    local function choose(i)
        if h.touch then
            local t = h.items[i]
            h:onPtTap(nil, { pos = { x = h.dimen.x + t.x + math.floor(t.w / 2), y = h.dimen.y + t.y + math.floor(t.h / 2) } })
        else h.focus = i; h:onPtPress() end
    end
    E.choose = choose
    -- three matches in a row, then a tile that shares nothing (when there is one), then a hint
    choose(1)
    local made = 0
    for _n = 1, 3 do
        local nxt = G.hint(k)
        -- (a tile left bare by a match: go on from any tile; the run isn't touched)
        if not nxt then
            for i, c in ipairs(k.cells) do if i ~= k.at and not G.bare(c) then nxt = i; break end end
            choose(nxt)
            nxt = G.hint(k)
        end
        if nxt then choose(nxt); made = made + 1 end
    end
    local run = k.run
    local stranger
    for i, c in ipairs(k.cells) do
        if i ~= k.at and not G.bare(c) and #G.shared(k.cells[k.at], c) == 0 then stranger = i; break end
    end
    if stranger then choose(stranger) end
    h:button("hint")
    check(E, h.L.fits and made >= 2 and run == made and (not stranger or (k.run == 0 and k.breaks == 1)) and (h.hinted == nil or #G.shared(k.cells[k.at], k.cells[h.hinted]) > 0),
        "Pattern Tiles: it fits; " .. made .. " matches (a run of " .. run .. "), then a tile that shares nothing ends the run; Hint marks a tile that matches")
end, after = 3 })
shot("pt-2-pattern")
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_patterntiles")
    local k = select(2, G.state(plugin()))
    local guard = 0
    while not k.over and guard < 400 do
        guard = guard + 1
        local from = k.at > 0 and k.cells[k.at] or nil
        local nxt = (from and not G.bare(from)) and G.hint(k) or nil
        if not nxt then
            for i, c in ipairs(k.cells) do if not G.bare(c) and i ~= k.at then nxt = i; break end end
        end
        if not nxt then break end
        -- (straight to the rules for most of them: a tap each would take minutes on the emulator)
        if G.left(k) > 12 then G.play(plugin(), nxt) else E.choose(nxt) end
    end
    check(E, k.over and G.left(k) == 0 and h.note:find("Cleared", 1, true) ~= nil, "the tray cleared: " .. h.note)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
shot("pt-3-pattern-cleared")
add({ fn = function(E)
    E.page:button("new")
end, after = 3 })
shot("pt-4-pattern-new")
add({ fn = function(E)
    E.page:onPtClose()
end, after = 3 })
add({ fn = function(E)
    -- the fox: the picture with the most triangles
    local T = require("gzreader_triangles")
    local m = T.state(plugin())
    m.game = { pic = "fox", drawn = {}, misses = 0, hints = 0 }
    E.page = require("gzreader_trianglesscreen").show(plugin(), {})
end, after = 3 })
shot("pt-5-triangles-start")
add({ fn = function(E)
    local h = E.page
    local T = require("gzreader_triangles")
    local k = select(2, T.state(plugin()))
    local B = T.build(T.picture(k.pic))
    local function dot(i)
        if h.touch then
            local t = h.items[i]
            h:onTrTap(nil, { pos = { x = h.dimen.x + t.cx, y = h.dimen.y + t.cy } })
        else h.focus = i; h:onTrPress() end
    end
    E.dot = dot
    local function join(a, b)
        if h.from ~= a then
            if h.from then dot(h.from) end
            dot(a)
        end
        dot(b)
    end
    E.join = join
    -- half the lines, in order
    for i = 1, math.floor(#B.lines / 2) do join(B.lines[i].a, B.lines[i].b) end
    local filled = 0
    for _i in pairs(T.filled(k)) do filled = filled + 1 end
    -- two dots no line joins
    local a, b
    local counts = T.counts(k)
    for i = 1, #B.dots do
        for j = i + 1, #B.dots do if not a and counts[i] > 0 and counts[j] > 0 and not B.line[T.lineKey(i, j)] then a, b = i, j end end
    end
    if h.from then dot(h.from) end
    dot(a); dot(b)
    local missed = h.note
    if h.from then dot(h.from) end
    h:button("hint")
    check(E, h.L.fits and filled >= 1 and k.misses == 1 and missed == "No line joins those two." and k.hints == 1 and #k.drawn == math.floor(#B.lines / 2) + 1,
        "Triangles: it fits; " .. math.floor(#B.lines / 2) .. " lines drawn, " .. filled .. " triangles filled, a miss counted, a hint's line drawn")
end, after = 3 })
shot("pt-6-triangles-half")
add({ fn = function(E)
    local h = E.page
    local T = require("gzreader_triangles")
    local k = select(2, T.state(plugin()))
    local B = T.build(T.picture(k.pic))
    local set = T.drawnSet(k)
    for _i, l in ipairs(B.lines) do
        if not set[l.key] then E.join(l.a, l.b) end
    end
    check(E, k.over and h.note == "Fox! Finished.", "every line: " .. h.note)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
shot("pt-7-triangles-fox")
add({ fn = function(E)
    E.page:onTrClose()
end, after = 3 })
add({ fn = function(E)
    local b = E.board
    b:rebuild() -- (opened from its card, the game's on_close does this)
    local tri
    for _i, c in ipairs(b.cards) do if c.kind == "triangles" then tri = c end end
    check(E, tri and tri.done, "back on the board: Triangles says finished")
    local f = io.open(E.out .. "/pt-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 2 })
return s
