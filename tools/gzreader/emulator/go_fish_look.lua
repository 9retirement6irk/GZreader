-- Player selection and asking for ranks. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "gofish", me = 1, by = 1, players = { 1, 2, 3 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act) E.sent = act end
end, after = 4 })

local function show(asking)
    add({ fn = function(E)
        local areas = { { type = "text", t = "3 books · 22 left to draw" } }
        if not asking then
            areas[#areas + 1] = { type = "hand", cards = {
                { t = "Ash", suit = "", act = "who:1" }, { t = "Bea", suit = "", act = "who:2" },
            } }
        end
        local cards = {}
        for i, rank in ipairs({ "A", "3", "6", "9", "J", "Q" }) do
            cards[i] = { t = rank, suit = i == 3 and "× 2" or "× 1", act = asking and "ask:" .. rank or nil }
        end
        areas[#areas + 1] = { type = "hand", cards = cards }
        E.w.room.view = { v = 7, kind = "gofish", title = "Go Fish", rules = "…", rev = 1, me = 0,
            my_turn = true, state = "playing", status = asking and "Ask Bea for a rank" or "Who will you ask?",
            seats = { { name = "A", me = true, turn = true, text = "2 books" }, { name = "Ash", text = "1 book" },
                { name = "Bea", text = "0 books" } },
            areas = areas, buttons = asking and { { id = "change", label = "Change" } } or {} }
        E.w.room.view_at, E.w.note = os.time(), ""
        E.w:redraw(true)
    end, after = 3 })
    add({ shot = asking and "ranks" or "people" })
    add({ fn = function(E)
        local n = 0
        if E.w.keys then
            assert(E.w.focus_key == (asking and "act:ask:A" or "act:who:1"))
            E.w:onTbMove("e")
            E.w:onTbPress()
            assert(E.sent == (asking and "ask:3" or "who:2"))
        end
        for _, t in ipairs(E.w.targets) do
            if t.key:match("^act:") then
                n = n + 1
                t.run()
                assert(t.key == "act:" .. E.sent)
            end
        end
        assert(n == (asking and 6 or 2))
        E.say("ok   " .. n .. " legal choices")
    end, after = 1 })
end
show(false)
show(true)
add({ fn = function(E) UIM():close(E.w) end, after = 1 })
return s
