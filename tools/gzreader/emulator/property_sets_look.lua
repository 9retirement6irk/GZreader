-- Choosing a property from the market. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "propertysets", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act, pick) E.sent, E.pick = act, pick end
end, after = 4 })

add({ fn = function(E)
    local rows = {}
    for i, label in ipairs({ "Reef", "Wave", "Shell", "Sail", "Points" }) do
        rows[i] = { t = label, bold = i == 5, cells = { { t = ({ "HS", "P", "–", "–", "4" })[i] },
            { t = ({ "–", "H", "H", "S", "3" })[i] } } }
    end
    E.w.room.view = { v = 7, kind = "propertysets", title = "Property Sets", rules = "…", rev = 8, me = 0,
        my_turn = true, state = "playing", status = "Choose property 4 of 8", note = "Bea took the Shop in Sail.",
        seats = { { name = "A", me = true, turn = true, text = "4" }, { name = "Bea", text = "3" } },
        areas = { { type = "hand", cards = { { t = "Park", suit = "Reef", act = "buy:0" },
            { t = "Shop", suit = "Wave", act = "buy:1" }, { t = "Home", suit = "Sail", act = "buy:2" },
            { t = "Home", suit = "Shell", act = "buy:3" } } },
            { type = "text", t = "H • Home     S • Shop     P • Park" },
            { type = "sheet", cols = { { t = "A", me = true, turn = true }, { t = "Bea" } }, rows = rows } },
        buttons = {} }
    E.w.room.view_at, E.w.note = os.time(), ""
    E.w:redraw(true)
end, after = 4 })
add({ shot = "sets" })
add({ fn = function(E)
    if E.w.keys then E.w:onTbPress()
    else
        for _, t in ipairs(E.w.targets) do if t.key == "act:buy:0" then t.run() end end
    end
    assert(E.sent == "buy:0")
    E.say("ok   chose the park")
    UIM():close(E.w)
end, after = 1 })
return s
