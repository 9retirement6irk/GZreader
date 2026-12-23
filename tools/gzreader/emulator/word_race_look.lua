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
        my_turn = true, state = "playing", status = "Draw along a word or tap its ends", note = "Bea found APPLE.",
        seats = { { name = "A", me = true, turn = true, text = "0" }, { name = "Bea", turn = true, text = "1" } },
        areas = { { type = "letters", rows = 9, cols = 9, act = "claim", marked = { 18, 19, 20, 21, 22 },
            words = { { word = "ANCHOR" }, { word = "APPLE", x=1, y=3, dx=1, dy=0 }, { word = "ATLAS" },
                { word = "AUTUMN" }, { word = "BERRY" }, { word = "FISH" }, { word = "MOON" }, { word = "PLANE" } },
            cells = "ANCHORXKW" .. "QDAUTUMNZ" .. "APPLETOEW" .. "PLANEKMIU" .. "IQBATLASN" .. "FISHERADV" .. "BERRYHEWN" .. "XWYMOONJE" .. "HXFCLWTYT" },
            { type = "text", id = "remaining", t = "ANCHOR  ·  ATLAS  ·  AUTUMN  ·  BERRY  ·  FISH  ·  MOON  ·  PLANE" } },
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
    if E.w.touch then
        local b = E.w.race.board
        local function pt(x,y) return {x=b.x+b.cell*x,y=b.y+b.cell*y} end
        E.w:onTbSwipe(nil,{pos=pt(5.5,0.5),end_pos=pt(0.5,0.5)})
        assert(E.pick[1]==5 and E.pick[2]==0)
        E.w:onTbHoldPan(nil,{start_pos=pt(0.5,5.5),pos=pt(2.5,5.5)})
        E.w:onTbHoldRelease(nil,{pos=pt(3.5,5.5)})
        assert(E.pick[1]==45 and E.pick[2]==48)
        for _,p in ipairs({pt(3,6),pt(5,6),pt(5,7),pt(3,7),pt(0,7)}) do
            E.w:onTbPan(nil,{start_pos=pt(0,6),pos=p})
        end
        E.w:onTbPanRelease(nil,{pos=pt(0,6)})
        assert(E.pick[1]==54 and E.pick[2]==58)
        E.say("ok   reverse swipe, held stroke and loop")
    end
    E.say("ok   claimed a word")
    UIM():close(E.w)
end, after = 1 })
return s
