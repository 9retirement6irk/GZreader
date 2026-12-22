-- Taking a matching pair. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "mahjongturns", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act, pick) E.sent, E.pick = act, pick end
end, after = 4 })

add({ fn = function(E)
    local tiles = {}
    for y = 0, 6 do
        for x = 0, 7 do
            local suit = ({ "dots", "bamboo", "chars", "wind", "dragon", "flower", "season" })[y + 1]
            local n = 1 + math.min(x, 7 - x) % (suit == "dragon" and 3 or 4)
            local covered = y > 1 and y < 5 and x > 1 and x < 6
            tiles[#tiles + 1] = { x = x, y = y, z = 0, id = #tiles + 1, free = x == 0 or x == 7, s = not covered and suit or nil, n = n }
        end
    end
    for y = 2, 4 do
        for x = 2, 5 do
            tiles[#tiles + 1] = { x = x, y = y, z = 1, id = #tiles + 1, free = x == 2 or x == 5,
                s = y == 3 and "bamboo" or "dots", n = y + math.min(x, 7 - x) }
        end
    end
    E.w.room.view = { v = 10, kind = "mahjongturns", title = "Mahjong Turns", rules = "…", rev = 2, me = 0,
        my_turn = true, state = "playing", status = "Choose a matching pair",
        seats = { { name = "A", me = true, turn = true, text = "3" }, { name = "Bea", text = "3" } },
        areas = { { type = "tiles", cols = 8, rows = 7, tiles = tiles, act = "pair" }, { type = "text", t = "34 pairs left" } },
        buttons = {} }
    E.w.room.view_at, E.w.note = os.time(), ""
    E.w:redraw(true)
end, after = 4 })
local function tap(E, id)
    for _, t in ipairs(E.w.targets) do
        assert(t.key ~= "tile:2")
        if t.key == "tile:" .. id then return t.run() end
    end
    error("missing tile")
end
add({ fn = function(E)
    if E.w.keys then E.w:onTbPress() else tap(E, 1) end
    assert(E.w.tile_pick == 1)
end, after = 3 })
add({ shot = "mahjong" })
add({ fn = function(E)
    tap(E, 8)
    assert(E.sent == "pair" and E.pick[1] == 1 and E.pick[2] == 8)
    E.say("ok   selected and submitted a pair")
    UIM():close(E.w)
end, after = 1 })
return s
