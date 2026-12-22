-- A suit and a number, both piles change places. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "lastcard", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act, pick) E.sent, E.pick = act, pick end
end, after = 4 })

add({ fn = function(E)
    E.w.room.view = { v = 7, kind = "lastcard", title = "Last Card", rules = "…", rev = 2, me = 0,
        my_turn = true, state = "playing", status = "Match Reef or 3", note = "Bea played Wave 3.",
        seats = { { name = "A", me = true, turn = true, text = "5" }, { name = "Bea", text = "3" } },
        areas = { { type = "text", t = "Left • suit      Right • number" },
            { type = "hand", cards = { { t = "2", suit = "Reef" }, { t = "3", suit = "Wave" } } },
            { type = "text", t = "Your hand" },
            { type = "hand", cards = { { t = "6", suit = "Sail" }, { t = "6", suit = "Reef", act = "48" },
                { t = "3", suit = "Reef", act = "8" }, { t = "5", suit = "Reef", act = "16" }, { t = "2", suit = "Sail" } } } },
        buttons = {} }
    E.w.room.view_at, E.w.note = os.time(), ""
    E.w:redraw(true)
end, after = 4 })
add({ shot = "last-card" })
add({ fn = function(E)
    if E.w.keys then E.w:onTbPress()
    else
        for _, t in ipairs(E.w.targets) do if t.key == "act:48" then t.run() end end
    end
    assert(E.sent == "48")
    E.say("ok   played on the suit pile")
    UIM():close(E.w)
end, after = 1 })
return s
