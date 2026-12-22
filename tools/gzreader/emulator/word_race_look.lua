-- Choose the endpoints of a word. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "wordrace", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act, pick) E.sent, E.pick = act, pick end
end, after = 4 })

add({ fn = function(E)
    E.w.room.view = { v = 8, kind = "wordrace", title = "Word Search Race", rules = "…", rev = 2, me = 0,
        my_turn = true, state = "playing", status = "Choose the first and last letter", note = "Bea found APPLE.",
        seats = { { name = "A", me = true, turn = true, text = "0" }, { name = "Bea", turn = true, text = "1" } },
        areas = { { type = "letters", rows = 9, cols = 9, act = "claim", marked = { 18, 19, 20, 21, 22 },
            cells = "ANCHORXKW" .. "QDAUTUMNZ" .. "APPLETOEW" .. "PLANEKMIU" .. "IQBATLASN" .. "FISHERADV" .. "BERRYHEWN" .. "XWYMOONJE" .. "HXFCLWTYT" },
            { type = "text", t = "ANCHOR  ·  ATLAS  ·  AUTUMN  ·  BERRY  ·  FISH  ·  MOON  ·  PLANE" } },
        buttons = {} }
    E.w.room.view_at, E.w.note = os.time(), ""
    E.w:redraw(true)
end, after = 4 })
local function tap(E, i)
    for _, t in ipairs(E.w.targets) do
        if t.key == "letter:" .. i then return t.run() end
    end
    error("missing letter")
end
add({ fn = function(E)
    tap(E, 3)
    tap(E, 3)
    assert(E.sent == nil and E.w.endpoint == nil)
    if E.w.keys then E.w:onTbPress() else tap(E, 0) end
    assert(E.w.endpoint == 0)
end, after = 3 })
add({ shot = "race" })
add({ fn = function(E)
    if E.w.keys then
        for _i = 1, 5 do E.w:onTbMove("e") end
        E.w:onTbPress()
    else tap(E, 5) end
    assert(E.sent == "claim" and E.pick[1] == 0 and E.pick[2] == 5)
    E.say("ok   claimed a word")
    UIM():close(E.w)
end, after = 1 })
return s
