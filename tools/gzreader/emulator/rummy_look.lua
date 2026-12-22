-- Drawing and discarding in closed Rummy. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "rummy", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act) E.sent = act end
end, after = 4 })

local function show(drawn)
    add({ fn = function(E)
        local cards = {}
        local suits = { C = "Clubs", D = "Diamonds", H = "Hearts", S = "Spades" }
        for i, c in ipairs({ "7C", "9C", "TC", "AD", "6D", "TD", "QH", "2S", "8S", "9S" }) do
            cards[i] = { t = c:sub(1, 1) == "T" and "10" or c:sub(1, 1), suit = suits[c:sub(2)], act = drawn and "drop:" .. c or nil }
        end
        if drawn then table.insert(cards, 9, { t = "5", suit = "Spades" }) end
        E.w.room.view = { v = 7, kind = "rummy", title = "Rummy", rules = "…", rev = 1, me = 0,
            my_turn = true, state = "playing", status = drawn and "Drew 5 of Spades. Discard one." or "Draw one card",
            seats = { { name = "A", me = true, turn = true, text = #cards .. " cards" }, { name = "B", text = "10 cards" } },
            areas = { { type = "text", t = drawn and "Discard • empty   Deck • 31" or "Discard • 5 of Spades   Deck • 31" },
                { type = "hand", cards = cards }, { type = "text", t = "Unmatched points • " .. (drawn and 77 or 72) } },
            buttons = drawn and {} or { { id = "deck", label = "Deck", main = true }, { id = "pile", label = "Discard pile" } } }
        E.w.room.view_at, E.w.note = os.time(), ""
        E.w:redraw(true)
    end, after = 3 })
    add({ shot = drawn and "discard" or "draw" })
    add({ fn = function(E)
        local n = 0
        if E.w.keys then
            assert(E.w.focus_key == (drawn and "act:drop:7C" or "btn:deck"))
            E.w:onTbMove("e")
            E.w:onTbPress()
            assert(E.sent == (drawn and "drop:9C" or "pile"))
        end
        for _, t in ipairs(E.w.targets) do
            if t.key:match("^act:") or t.key:match("^btn:") then
                n = n + 1
                t.run()
                assert(t.key:sub(5) == E.sent)
            end
        end
        assert(n == (drawn and 10 or 2))
        E.say("ok   " .. n .. " legal choices")
    end, after = 1 })
end
show(false)
show(true)
add({ fn = function(E) UIM():close(E.w) end, after = 1 })
return s
