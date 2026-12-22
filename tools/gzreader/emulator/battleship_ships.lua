-- Battleship's ships drawn as ships (gzreader_battleshipscreen.lua's drawShip; the owner, 2026-12-21: "can you make
-- battleship show actual ships"). A game against the computer is set up by hand so the picture is the same every time:
-- your fleet with each kind of ship, some across the sea and some down it, two hits on your Carrier, one on your
-- Battleship, your Destroyer sunk; in the computer's sea some misses, a hit not yet placed, and its Destroyer and
-- Submarine sunk (drawn where they lay). Then the game lost: the rest of its fleet is shown, as ships too.
--   GZ_EMU_MODEL=pw3|k3|scribe GZ_EMU_TREE=<tree>/koreader ./run.sh battleship_ships.lua <out>
-- Each screen is also painted as a colour Kindle shows it (<name>-colour.png: the emulator's own screen is grey).
-- Checks in <out>/battleship-ships-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function B() return require("gzreader_battleship") end
local function BS() return require("gzreader_battleshipscreen") end
local function colour(E, w, name)
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen, Colour = require("device").screen, require("gzreader_colour")
    local was = { Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled }
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Colour.enabled = function() return true end
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function() w:paintTo(bb, 0, 0) end)
    if ok then bb:writePNG(E.out .. "/" .. name .. "-colour.png") end
    bb:free()
    Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled = was[1], was[2], was[3]
    check(E, ok, "it paints in colour too (" .. name .. ") " .. tostring(err or ""))
    w:redraw()
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    local m, g = B().state(p)
    g.mine = {
        { id = 1, cells = { 12, 13, 14, 15, 16 } }, -- your Carrier, across
        { id = 2, cells = { 38, 48, 58, 68 } },     -- your Battleship, down
        { id = 3, cells = { 51, 52, 53 } },         -- your Cruiser, across
        { id = 4, cells = { 75, 85, 95 } },         -- your Submarine, down
        { id = 5, cells = { 99, 100 } },            -- your Destroyer, across
    }
    g.theirs = {
        { id = 1, cells = { 3, 13, 23, 33, 43 } },  -- its Carrier, down
        { id = 2, cells = { 65, 66, 67, 68 } },     -- its Battleship, across
        { id = 3, cells = { 20, 30, 40 } },         -- its Cruiser, down
        { id = 4, cells = { 81, 82, 83 } },         -- its Submarine, across
        { id = 5, cells = { 46, 56 } },             -- its Destroyer, down
    }
    g.out, g.back, g.over, g.winner = B().sea(), B().sea(), nil, nil
    for _i, shot in ipairs({ { 46, 5 }, { 56, 5 }, { 81, 4 }, { 82, 4 }, { 83, 4 }, { 23, 1 }, { 1 }, { 28 }, { 59 }, { 77 }, { 90 } }) do B().mark(g.out, shot[1], shot[2]) end
    for _i, shot in ipairs({ { 99, 5 }, { 100, 5 }, { 13, 1 }, { 14, 1 }, { 48, 2 }, { 5 }, { 44 }, { 61 }, { 88 } }) do B().mark(g.back, shot[1], shot[2]) end
    m.recorded = nil
    p:save()
    E.g = g
    check(E, B().valid(g.mine) and B().valid(g.theirs) and g.out.down == 2 and g.back.down == 1, "a game set up by hand: two of its ships sunk, one of yours")
    E.w = BS().show(p, {})
end, after = 6 })
add({ shot = "ships-1-playing" })
add({ fn = function(E)
    local w, g = E.w, E.g
    local theirs, mine = BS().shipsToShow(g.out, nil), BS().shipsToShow(g.back, g.mine)
    local sunk = 0
    for _i, ship in ipairs(mine) do if ship.sunk then sunk = sunk + 1 end end
    check(E, w ~= nil and w.L.fits and #theirs == 2 and theirs[1].id == 4 and theirs[2].id == 5 and #mine == 5 and sunk == 1,
        "your fleet is five ships, one of them sunk; of its sea only the two you've sunk are drawn, where they lay")
    local v = w:view()
    check(E, v.revealed == nil and v.my_turn == true and B().shot(g.out, 23) == "hit" and not B().isSunk(g.out, 1),
        "a hit on a ship still afloat in its sea stays a cross on its square: the ship isn't shown till it's sunk")
    colour(E, w, "ships-1-playing")
    -- the game lost: what was left of its fleet is shown
    g.over, g.winner = true, B().COMPUTER
    w.lines = { BS().overText(g) }
    w:build()
    w:redraw(true)
end, after = 5 })
add({ shot = "ships-2-over" })
add({ fn = function(E)
    local w, g = E.w, E.g
    local v = w:view()
    local shown = BS().shipsToShow(g.out, v.revealed)
    local afloat = 0
    for _i, ship in ipairs(shown) do if not ship.sunk then afloat = afloat + 1 end end
    check(E, v.over == true and #shown == 5 and afloat == 3, "over: its whole fleet is drawn, the three ships that were left afloat among the two sunk")
    colour(E, w, "ships-2-over")
    if w then UIM():close(w) end
    local out = io.open(E.out .. "/battleship-ships-checks.txt", "w")
    if out then out:write(table.concat(checks, "\n") .. "\n"); out:close() end
end, after = 2 })
return s
