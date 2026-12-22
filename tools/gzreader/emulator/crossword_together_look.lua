-- Two simultaneous players, one crossword. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "sharedcross", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act, pick) E.sent, E.pick = act, pick end
end, after = 4 })

add({ fn = function(E)
    E.w.room.view = { v = 9, kind = "sharedcross", title = "Crossword Together", rules = "…", rev = 2, me = 0,
        my_turn = true, state = "playing", status = "27 squares left", note = "Bea solved 1 Across.",
        seats = { { name = "A", me = true, turn = true }, { name = "Bea", turn = true } },
        areas = { { type = "crossgrid", cols = 8, rows = 10, act = "square",
            cells = "#BEACON####.###.......#.###.###.###.###.##......##.####.##.#####.....#####.#####",
            marked = { 16, 17, 18, 19, 20, 21 } },
            { type = "text", t = "4 Across • Glass container with a neck (6)" },
            { type = "form", id = "answer", key = "clue-1", local_only = true,
                rows = { { t = "Answer", v = "", act = "draft", max = 6 } } } },
        buttons = { { id = "solve:1", label = "Check", main = true, pick = "answer" }, { id = "next", label = "Next clue" } } }
    E.w.room.view_at, E.w.note = os.time(), ""
    E.w:put(E.w:form(), 1, "bottle")
end, after = 4 })
add({ shot = "crossword" })
add({ fn = function(E)
    assert(E.sent == nil)
    for _, t in ipairs(E.w.targets) do
        assert(t.key ~= "letter:0")
        if t.key == "letter:16" then t.run() end
    end
    assert(E.sent == "square" and E.pick == 16)
    E.w:press(E.w.room.view.buttons[1])
    assert(E.sent == "solve:1" and E.pick[1] == "bottle")
    E.say("ok   selected and submitted a clue")
    UIM():close(E.w)
end, after = 1 })
return s
