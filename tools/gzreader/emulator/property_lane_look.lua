-- Property Lane's board as gzreader_tablescreen.lua draws it, without a hub: tables made up here (the start, the
-- middle of a game with houses, a hotel and a mortgage, a place of your own pressed, owing, in jail with five buttons
-- under the board, the end), to look at how it reads on a screen. Pictures only.
--   GZ_EMU_MODEL=kt GZ_EMU_TREE=<tree>/koreader bash tools/gzreader/emulator/run.sh tools/gzreader/emulator/property_lane_look.lua <out>
-- With GZ_LANE_COLOUR=1 each is also painted as a colour Kindle shows it (<out>/look-…-colour.png).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_LANE_COLOUR") == "1"
local PEOPLE = { "will", "Maya", "Mo", "Grandad" }

-- the board as the hub lays it out: a street's set and price by its space
local STREETS = { [1] = { 0, 60 }, [3] = { 0, 60 }, [6] = { 1, 100 }, [8] = { 1, 100 }, [9] = { 1, 120 }, [11] = { 2, 140 }, [13] = { 2, 140 }, [14] = { 2, 160 },
    [16] = { 3, 180 }, [18] = { 3, 180 }, [19] = { 3, 200 }, [21] = { 4, 220 }, [23] = { 4, 220 }, [24] = { 4, 240 }, [26] = { 5, 260 }, [27] = { 5, 260 },
    [29] = { 5, 280 }, [31] = { 6, 300 }, [32] = { 6, 300 }, [34] = { 6, 320 }, [37] = { 7, 350 }, [39] = { 7, 400 } }
local KINDS = { [0] = "start", [10] = "jail", [20] = "rest", [30] = "gotojail", [2] = "fund", [17] = "fund", [33] = "fund", [7] = "luck", [22] = "luck", [36] = "luck",
    [4] = "tax", [38] = "tax", [5] = "station", [15] = "station", [25] = "station", [35] = "station", [12] = "works", [28] = "works" }
local NAMES = { [0] = "Start", "Mill Lane", "Town Fund", "Ferry Lane", "Harbour dues", "Ferry Terminal", "Quay Street", "Luck", "Anchor Row", "Lantern Walk", "Jail",
    "Baker's Row", "Tidal Mill", "Cooper's Yard", "Tanner's Gate", "Tram Depot", "Orchard Road", "Town Fund", "Meadow Rise", "Chestnut Avenue", "The Bandstand",
    "Market Square", "Luck", "Fountain Court", "Clocktower Place", "Coach Station", "Harbour Parade", "Lighthouse Hill", "Lamp Company", "Regatta Row", "Go to jail",
    "Garden Crescent", "Lime Tree Walk", "Town Fund", "Belvedere Road", "Railway Station", "Luck", "Castle Terrace", "Mooring fee", "Crown Esplanade" }

-- A table: `put` = { owner = { [space] = seat }, houses = { [space] = n }, mort = { [space] = true }, at = { a space
-- a seat }, acts = { [space] = { { id, label }, … } }, cash = { a sum a seat }, held (who is in the jail, from 1),
-- names = { [space] = another name for it (a theme's) }, … }.
local function table_of(put)
    local spaces = {}
    for at = 0, 39 do
        local street = STREETS[at]
        local sp = { k = street and "street" or KINDS[at], t = put.names and put.names[at] or NAMES[at] }
        if street then
            sp.g, sp.p = street[1], street[2]
            sp.lines = { "Price $" .. street[2], "Rent $" .. street[2] / 10 .. ", or $" .. street[2] / 5 .. " with the whole set", "With 1 house $50, 2 houses $150",
                "3 houses $450, 4 houses $625", "With a hotel $750", "A house costs $100. Mortgage $" .. street[2] / 2, "A set with Baker's Row and Tanner's Gate" }
        elseif sp.k == "station" then
            sp.p = 200
            sp.lines = { "Price $200", "Rent $25 with one station, $50 with two", "$100 with three, $200 with all four", "Mortgage $100" }
        elseif sp.k == "works" then
            sp.p = 150
            sp.lines = { "Price $150", "Rent: 4 times the dice", "With both works: 10 times the dice", "Mortgage $75" }
        elseif sp.k == "tax" then
            sp.pay = at == 4 and 200 or 100
            sp.lines = { "Pay the bank $" .. sp.pay .. "." }
        else
            sp.lines = { sp.k == "start" and "Collect $200 each time you pass." or sp.k == "jail" and "Just visiting, unless you were sent here."
                or sp.k == "gotojail" and "Go straight to jail." or sp.k == "rest" and "Nothing happens here." or "Turn over the top card and do what it says." }
        end
        local owner = put.owner and put.owner[at]
        if sp.p then
            sp.st = "Nobody owns it."
            if owner then
                local built = put.houses and put.houses[at] or 0
                sp.o = owner
                sp.h = built > 0 and built or nil
                sp.m = put.mort and put.mort[at] or nil
                sp.st = (owner == 0 and "Yours" or PEOPLE[owner + 1] .. "'s") .. (sp.m and ", mortgaged" or built == 5 and ", with a hotel" or built == 1 and ", with 1 house" or built > 0 and ", with " .. built .. " houses" or "") .. "."
            end
        end
        sp.acts = put.acts and put.acts[at] or nil
        for seat, where in ipairs(put.at) do
            if where == at then sp.w = sp.w or {}; sp.w[#sp.w + 1] = seat - 1 end
        end
        spaces[at + 1] = sp
    end
    local players, seats = {}, {}
    for seat, where in ipairs(put.at) do
        players[seat] = { cash = put.cash[seat], at = where, jail = put.held == seat or nil }
        seats[seat] = { name = PEOPLE[seat], me = seat == 1, turn = seat - 1 == put.turn, text = "$" .. put.cash[seat], out = false }
    end
    return { v = 6, kind = "propertylane", title = "Property Lane", rules = "…", rev = put.rev, me = 0, my_turn = put.turn == 0, state = put.over and "over" or "playing",
        status = put.status, note = put.note, seats = seats, winner = put.over and 1 or nil,
        areas = { { type = "track", id = "board", spaces = spaces, players = players, marks = { "W", "Ma", "Mo", "G" }, mine = 0, money = "$", turn = put.turn, dice = put.dice,
            focus = put.focus, card = put.card }, { type = "text", t = "Round " .. (put.round or 1) .. ". Until one player is left." } },
        buttons = put.buttons or {} }
end

local OWNED = { [1] = 0, [3] = 0, [5] = 0, [6] = 1, [8] = 1, [9] = 1, [11] = 0, [13] = 0, [14] = 0, [15] = 2, [16] = 2, [18] = 3, [19] = 1, [21] = 3, [24] = 2, [25] = 0,
    [26] = 3, [28] = 1, [29] = 3, [31] = 2, [35] = 2, [37] = 1, [39] = 1 }
local BUILT = { [6] = 2, [8] = 2, [9] = 1, [11] = 5, [13] = 4, [14] = 4, [37] = 1, [39] = 1 }
local MORT = { [5] = true, [21] = true, [31] = true }

local function colour(E, w, name)
    if not COLOUR then return end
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
    E.say((ok and "ok   " or "FAIL ") .. name .. " paints in colour " .. tostring(err or ""))
    w:redraw()
end
-- (`press`: something to press before the picture, by its name: "sp:<space>")
local function show(name, view, press)
    add({ fn = function(E)
        local w = E.w
        w.room.view, w.room.view_at = view, os.time()
        w.note = ""
        w:redraw(true)
    end, after = 3 })
    if press then
        add({ fn = function(E)
            for _i, t in ipairs(E.w.targets or {}) do if t.key == press then t.run() end end
        end, after = 2 })
    end
    add({ shot = name })
    add({ fn = function(E)
        local spaces, acts = 0, 0
        for _i, t in ipairs(E.w.targets or {}) do
            if t.key:match("^sp:") then spaces = spaces + 1 end
            if t.key:match("^act:") then acts = acts + 1 end
        end
        E.say((spaces == 40 and "ok   " or "FAIL ") .. name .. ": " .. spaces .. " spaces and " .. acts .. " buttons in the middle to press")
        colour(E, E.w, name)
    end, after = 1 })
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local TS = require("gzreader_tablescreen")
    local room = { id = 1, kind = "propertylane", me = 1, by = 1, players = { 1, 2, 3, 4 }, seq = 0, state = "playing" }
    E.w = TS.show(plugin(), { room = room, on_close = function() end })
    -- (no hub here: the table stays as this tour puts it)
    E.w.fetch = function() end
    E.w.clock = function() end
end, after = 4 })
show("look-1-start", table_of({ rev = 2, at = { 0, 0, 0, 0 }, cash = { 1500, 1500, 1500, 1500 }, turn = 0, status = "Your turn: roll the dice.", note = "Maya started the game.",
    buttons = { { id = "roll", label = "Roll", main = true } } }))
show("look-2-for-sale", table_of({ rev = 3, at = { 16, 0, 0, 0 }, cash = { 1500, 1500, 1500, 1500 }, turn = 0, dice = { 6, 4 }, focus = 16,
    status = "Orchard Road is for sale at $180. You have $1500.", note = "You rolled 6 and 4, landed on Orchard Road.",
    buttons = { { id = "buy", label = "Buy ($180)", main = true }, { id = "pass", label = "Don't buy" } } }))
show("look-3-middle", table_of({ rev = 40, owner = OWNED, houses = BUILT, mort = MORT, at = { 22, 9, 22, 10 }, held = 4, cash = { 412, 1730, 95, 1204 }, turn = 2, dice = { 5, 3 }, focus = 22,
    round = 14, card = { t = "Luck", x = "Your stall does well at the market. Collect $50." }, status = "Mo's turn.",
    note = "Mo rolled 5 and 3, drew a Luck card, collected $50." }))
show("look-4-your-place", table_of({ rev = 41, owner = OWNED, houses = BUILT, mort = MORT, at = { 22, 9, 22, 10 }, held = 4, cash = { 412, 1730, 95, 1204 }, turn = 0, dice = { 5, 3 }, focus = 22,
    round = 14, status = "Press a place of yours to build or mortgage. Then end your turn.", note = "You rolled 2 and 1, landed on Luck.",
    acts = { [13] = { { id = "build:13", label = "Build a hotel ($100)" }, { id = "sell:13", label = "Sell a house (+$50)" } }, [5] = { { id = "redeem:5", label = "Pay off the mortgage ($110)" } },
        [1] = { { id = "build:1", label = "Build a house ($50)" }, { id = "mortgage:1", label = "Mortgage (+$30)" } } },
    buttons = { { id = "end", label = "End turn", main = true } } }), "sp:13")
show("look-5-owing", table_of({ rev = 42, owner = OWNED, houses = BUILT, mort = MORT, at = { 39, 9, 22, 10 }, held = 4, cash = { 412, 1730, 95, 1204 }, turn = 0, dice = { 6, 6 }, focus = 39,
    round = 15, status = "You owe Maya $200 and have $412. Press your places to sell houses or mortgage, until you have it.",
    note = "You rolled 6 and 6, landed on Crown Esplanade, couldn't pay Maya $600 rent.",
    acts = { [13] = { { id = "sell:13", label = "Sell a house (+$50)" } }, [1] = { { id = "mortgage:1", label = "Mortgage (+$30)" } } },
    buttons = { { id = "bust", label = "Go bankrupt" } } }))
show("look-7-jail", table_of({ rev = 44, owner = OWNED, houses = BUILT, mort = MORT, at = { 10, 9, 22, 10 }, held = 1, cash = { 412, 1730, 95, 1204 }, turn = 0, dice = { 3, 3 }, focus = 10,
    round = 16, status = "You're in jail (turn 1 of 3): roll a double, pay $50, or use a card.", note = "Grandad ended the turn.",
    buttons = { { id = "roll", label = "Roll", main = true }, { id = "pay", label = "Pay $50" }, { id = "card", label = "Use card" } } }))
-- (two other themes' corners, with long names and people standing on them)
show("look-8-storybook", table_of({ rev = 45, owner = OWNED, houses = BUILT, mort = MORT, at = { 0, 0, 0, 20 }, cash = { 412, 1730, 95, 1204 }, turn = 1, dice = { 4, 2 }, focus = 26,
    round = 16, names = { [0] = "Once Upon a Time", [10] = "The tower", [20] = "Picnic Glade", [30] = "Go to the tower", [26] = "Glass Slipper Street" },
    status = "Maya's turn.", note = "Maya rolled 4 and 2, landed on Glass Slipper Street." }))
show("look-9-winter", table_of({ rev = 46, owner = OWNED, houses = BUILT, mort = MORT, at = { 20, 20, 10, 30 }, held = 3, cash = { 412, 1730, 95, 1204 }, turn = 1, dice = { 4, 2 },
    focus = 24, round = 16, names = { [10] = "The snowdrift", [20] = "Hot Chocolate Hut", [30] = "Get snowed in", [24] = "Carol Singers' Corner" },
    status = "Maya's turn.", note = "Maya rolled 4 and 2, landed on Carol Singers' Corner." }))
show("look-6-over", table_of({ rev = 43, owner = OWNED, houses = BUILT, mort = MORT, at = { 39, 9, 22, 10 }, held = 4, cash = { 0, 2342, 95, 1204 }, turn = -1, dice = { 6, 6 }, focus = 39,
    round = 15, over = true, status = "Maya won. Worth: Maya $5210, Mo $1930, Grandad $2460", note = "You went bankrupt, owing Maya $600." }))
add({ fn = function(E) if E.w then UIM():close(E.w) end end, after = 1 })
return s
