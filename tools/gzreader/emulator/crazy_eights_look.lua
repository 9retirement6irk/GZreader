-- A private hand and the suit picker. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "crazyeights", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act) E.sent = act end
end, after = 4 })

local function show(choose)
    add({ fn = function(E)
        local cards = {
            { t = "A", suit = "Clubs" }, { t = "10", suit = "Clubs" }, { t = "4", suit = "Diamonds" },
            { t = "3", suit = "Hearts" }, { t = "J", suit = "Hearts" }, { t = "Q", suit = "Spades" },
        }
        local areas = { { type = "text", t = choose and "On top • 8 of Spades" or "On top • 4 of Hearts" } }
        if choose then
            local suits = {}
            for _, suit in ipairs({ "Clubs", "Diamonds", "Hearts", "Spades" }) do
                suits[#suits + 1] = { t = suit, suit = "", act = "suit:" .. suit:sub(1, 1) }
            end
            areas[#areas + 1] = { type = "hand", cards = suits }
        else
            cards[3].act, cards[4].act, cards[5].act = "play:4D", "play:3H", "play:JH"
            cards[7] = { t = "8", suit = "Spades", act = "play:8S" }
        end
        areas[#areas + 1] = { type = "hand", cards = cards }
        E.w.room.view = { v = 7, kind = "crazyeights", title = "Crazy Eights", rules = "…", rev = 1, me = 0,
            my_turn = true, state = "playing", status = choose and "Choose a suit" or "Play an outlined card",
            seats = { { name = "A", me = true, turn = true, text = tostring(#cards) }, { name = "B", text = "5" } },
            areas = areas, buttons = {} }
        E.w.room.view_at, E.w.note = os.time(), ""
        E.w:redraw(true)
    end, after = 3 })
    add({ shot = choose and "suits" or "hand" })
    add({ fn = function(E)
        local n = 0
        if E.w.keys then
            assert(E.w.focus_key == (choose and "act:suit:C" or "act:play:4D"))
            E.w:onTbMove("e")
            E.w:onTbPress()
            assert(E.sent == (choose and "suit:D" or "play:3H"))
        end
        for _, t in ipairs(E.w.targets) do
            if t.key:match("^act:") then
                n = n + 1
                t.run()
                assert(t.key == "act:" .. E.sent)
            end
        end
        assert(n == 4)
        E.say("ok   four legal choices")
    end, after = 1 })
end
show(false)
show(true)
add({ fn = function(E) UIM():close(E.w) end, after = 1 })
return s
