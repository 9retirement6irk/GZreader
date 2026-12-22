-- Play again at the end of a game with people (gzreader_gameagain.lua), on the game menu's sheet: a Battleship game
-- won against Maya (Play again, and the other seven games as tiles with their pictures), Maya asking first for
-- Mancala (Play, No thanks, Not now), a three-player Word Tiles game (the games for three: Hangman, Bingo, Five
-- Dice), and a Mancala game drawn (the other seven, Battleship's ship among them).
-- No hub is asked: the people's names are set here, and nothing is tapped.
--   GZ_EMU_MODEL=scribe|pw3 GZ_EMU_TREE=<tree>/koreader ./run.sh play_again.lua <out>
-- GZ_EMU_COLOUR=1: colour is switched on and each shot is also painted in colour (<name>-colour.png).
-- Checks in <out>/pa-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_EMU_COLOUR") == "1"
local function top() return UIM()._window_stack[#UIM()._window_stack].widget end
local function shot(name)
    add({ shot = name })
    if COLOUR then
        add({ fn = function(E)
            local Blitbuffer = require("ffi/blitbuffer")
            local Screen = require("device").screen
            local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
            bb:fill(Blitbuffer.COLOR_WHITE)
            for _i, w in ipairs(UIM()._window_stack) do
                if w.widget.name == "battleship" or w.widget.name == "game menu" then w.widget:paintTo(bb, 0, 0) end
            end
            bb:writePNG(E.out .. "/" .. name .. "-colour.png")
            bb:free()
        end, after = 1 })
    end
end
local function tiles(sheet)
    local out, label = {}, nil
    for _i, p in ipairs(sheet.parts or {}) do
        if p.kind == "tile" then out[#out + 1] = tostring(p.id) end
        if p.kind == "label" and not label then label = p.label.text end
    end
    return out, label
end
local function inside(t) return t.sheet.y >= 0 and t.sheet.y + t.sheet.h <= t.dimen.h and t.sheet.x >= 0 and t.sheet.x + t.sheet.w <= t.dimen.w end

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
    local HG = require("gzreader_hubgames")
    HG.available = function() return true end
    HG.names = { [1] = "Will", [2] = "Maya", [3] = "Sam" }
    -- (the room's own glance, as a game played to the end gives it)
    require("gzreader_battleshiproom").glance = function() return { scores = { ["1"] = 17, ["2"] = 11 }, winner = 1 } end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    E.table = require("gzreader_battleshipscreen").show(p)
    E.page = { plugin = p, room = { id = 42, me = 1, players = { 1, 2 }, winner = 1, seq = 60 }, again = { kind = "battleship" } }
    require("gzreader_gameagain").ask(E.page)
end, after = 5 })
shot("pa-1-ask")
add({ fn = function(E)
    local t = top()
    local ids, label = tiles(t)
    local main
    for _i, p in ipairs(t.parts or {}) do if p.kind == "main" then main = p.label.text end end
    check(E, t.name == "game menu" and t.title == "You won!" and t.standing == "Battleship with Maya · You 17 · Maya 11" and main == "Play again"
        and table.concat(ids, " ") == "game:mancala game:bingo game:fivedice game:fourinarow game:categoryrush game:dotsandboxes game:checkers game:propertylane" and label == "OR ANOTHER GAME WITH MAYA" and inside(t),
        "Battleship won: \"" .. tostring(t.title) .. "\", Play again, and " .. #ids .. " other games as tiles under \"" .. tostring(label) .. "\"")
    for _, r in ipairs(t.buttons) do if r[1].label == "Cards" then r[1].callback() end end
end, after = 3 })
shot("pa-1-cards")
add({ fn = function(E)
    local t = top()
    check(E, table.concat(tiles(t), " ") == "game:crazyeights game:gofish game:rummy game:lastcard game:propertysets" and inside(t),
        "all five cards fit on the same sheet")
    require("gzreader_gameagain").offer(E.page, { id = 43, kind = "mancala", by = 2, players = { 2 }, invited = { 1 }, state = "playing" })
end, after = 4 })
shot("pa-2-offer")
add({ fn = function(E)
    local t = top()
    local extras = {}
    for _i, p in ipairs(t.parts or {}) do if p.kind == "extra" then extras[#extras + 1] = p.label.text end end
    local stack = 0
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == "game menu" then stack = stack + 1 end end
    check(E, t.name == "game menu" and t.title == "Maya asks you to play Mancala" and t.standing == "Mancala with Maya" and table.concat(extras, "|") == "No thanks|Not now"
        and stack == 1 and inside(t), "Maya asked first: her invite in place of the question (" .. stack .. " sheet), Play, " .. table.concat(extras, ", "))
    E.page.again = { kind = "wordtiles" }
    E.page.room = { id = 44, me = 1, players = { 1, 2, 3 }, winner = 3, seq = 90 }
    require("gzreader_gameagain").ask(E.page)
end, after = 4 })
shot("pa-3-three")
add({ fn = function(E)
    local t = top()
    local ids, label = tiles(t)
    check(E, t.name == "game menu" and t.title == "Sam won" and table.concat(ids, " ") == "game:hangman game:sharedhive game:wordrace game:sharedcross" and label == "OR ANOTHER GAME WITH MAYA AND SAM" and inside(t),
        "three played Word Tiles: \"" .. tostring(t.title) .. "\"; the games for three: " .. table.concat(ids, ", "))
    E.page.again = { kind = "mancala" }
    E.page.room = { id = 45, me = 1, players = { 2, 1 }, winner = 0, seq = 30 }
    require("gzreader_gameagain").ask(E.page)
end, after = 4 })
shot("pa-4-draw")
add({ fn = function(E)
    local t = top()
    local ids = tiles(t)
    check(E, t.name == "game menu" and t.title == "A draw" and table.concat(ids, " ") == "game:battleship game:bingo game:fivedice game:fourinarow game:categoryrush game:dotsandboxes game:checkers game:propertylane" and inside(t),
        "Mancala a draw: \"" .. tostring(t.title) .. "\"; the other games: " .. table.concat(ids, ", "))
    local f = io.open(E.out .. "/pa-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
