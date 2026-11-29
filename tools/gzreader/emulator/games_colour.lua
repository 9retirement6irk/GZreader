-- The games in colour on a colour screen (gzreader_gamecolour.lua): the
-- board, Mosaic's tiles, Bingo's ball and counters, the crossword's word,
-- the scramble's word put right, the maze. Each page is drawn twice into a
-- colour buffer: as a colour screen (it must have colour in it) and as a
-- grey one (it must have none).
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader ./run.sh games_colour.lua <out>
-- Checks in <out>/games_colour-checks.txt; pictures <out>/colour-*.png.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

--- A page drawn into a colour buffer: how many of its pixels aren't grey.
local function coloured(E, page, name, colour)
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen = require("device").screen
    local was = Screen.isColorEnabled
    Screen.isColorEnabled = function() return colour end
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function() page:paintTo(bb, 0, 0) end)
    Screen.isColorEnabled = was
    local n = 0
    for y = 0, bb:getHeight() - 1, 2 do
        for x = 0, bb:getWidth() - 1, 2 do
            local c = bb:getPixel(x, y):getColorRGB32()
            if math.abs(c.r - c.g) > 40 or math.abs(c.g - c.b) > 40 then n = n + 1 end
        end
    end
    if colour and name then bb:writePNG(E.out .. "/colour-" .. name .. ".png") end
    bb:free()
    if not ok then E.say("paint failed: " .. tostring(err)) end
    return ok and n or -1
end
local function both(E, page, name, what, least)
    local c, g = coloured(E, page, name, true), coloured(E, page, name, false)
    check(E, c >= least and g == 0, what .. ": colour on a colour screen (" .. c .. " coloured points), none on a grey one (" .. g .. ")")
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    local B = require("gzreader_gameboard")
    B.applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    -- something finished, so the board has a stamp and a cup
    B.record(p, { kind = "maze", set = B.mazeSet() })
    -- Mosaic: a few turns each
    local Mo = require("gzreader_mosaic")
    local g = select(2, Mo.state(p))
    for _i = 1, 3 do
        local m = Mo.choose(g)
        Mo.play(p, m.from, m.kind, m.row)
    end
    E.mosaic = require("gzreader_mosaicscreen").show(p)
end, after = 4 })
add({ fn = function(E)
    both(E, E.mosaic, "mosaic", "Mosaic's tiles", 2000)
    UIM():close(E.mosaic)
    -- Bingo: ten balls, everything daubed
    local p = plugin()
    local Bingo = require("gzreader_bingo")
    local b = Bingo.state(p)
    for _i = 1, 10 do
        Bingo.call(p)
        for _j, sq in ipairs(Bingo.waiting(b)) do Bingo.daub(p, sq) end
    end
    E.bingo = require("gzreader_bingoscreen").show(p)
end, after = 4 })
add({ fn = function(E)
    both(E, E.bingo, "bingo", "Bingo's ball and counters", 500)
    UIM():close(E.bingo)
    local p = plugin()
    local B = require("gzreader_gameboard")
    B.start(p, "cross", B.categorySet("animals"))
    E.page = require("gzreader_puzzlescreen").show(p, "cross", { set = B.playing(p, "cross"), kinds = { "cross" } })
end, after = 5 })
add({ fn = function(E)
    both(E, E.page, "crossword", "the crossword's word", 300)
    UIM():close(E.page)
    local p = plugin()
    local B = require("gzreader_gameboard")
    B.start(p, "maze", B.mazeSet())
    E.page = require("gzreader_puzzlescreen").show(p, "maze", { set = B.playing(p, "maze"), kinds = { "maze" } })
end, after = 5 })
add({ fn = function(E)
    both(E, E.page, "maze", "the maze (you, the way out)", 20)
    UIM():close(E.page)
    local p = plugin()
    local B = require("gzreader_gameboard")
    B.start(p, "scramble", B.categorySet("space"))
    E.page = require("gzreader_puzzlescreen").show(p, "scramble", { set = B.playing(p, "scramble"), kinds = { "scramble" } })
end, after = 5 })
add({ fn = function(E)
    both(E, E.page, "scramble", "the scramble's word in the list", 100)
    UIM():close(E.page)
    E.mancala = require("gzreader_mancalascreen").show(plugin())
end, after = 5 })
add({ fn = function(E)
    both(E, E.mancala, "mancala", "Mancala's stones and board", 2000)
    UIM():close(E.mancala)
    E.tiles = require("gzreader_wordtilesscreen").show(plugin())
end, after = 5 })
add({ fn = function(E)
    both(E, E.tiles, "wordtiles", "Word Tiles' bonus squares and tiles", 2000)
    UIM():close(E.tiles)
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
add({ fn = function(E)
    both(E, E.board, "board", "the board (Mosaic's and Bingo's cards, a cup won)", 300)
    local f = io.open(E.out .. "/games_colour-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
