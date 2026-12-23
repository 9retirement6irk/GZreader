-- Two simultaneous players, one list. Use as the scenario for emulator/run.sh.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local room = { id = 1, kind = "sharedhive", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = require("gzreader_tablescreen").show(plugin(), { room = room, on_close = function() end })
    E.w.fetch = function() end
    E.w.clock = function() end
    E.w.act = function(_self, act, pick) E.sent, E.pick = act, pick end
end, after = 4 })

add({ fn = function(E)
    E.w.room.view = { v = 3, kind = "sharedhive", title = "Hive Together", rules = "…", rev = 3, me = 0,
        my_turn = true, state = "playing", status = "6 / 84 points · 2 words", note = "Bea added ANKLE (+5).",
        seats = { { name = "A", me = true, turn = true }, { name = "Bea", turn = true } },
        areas = { { type = "text", t = "Centre • A     B  L  N  K  E  T" },
            { type = "form", id = "word", key = "word-1", local_only = true, head = "A",
                rows = { { t = "Your word", v = "", act = "draft", max = 15 } } },
            { type = "text", t = "ANKLE  ·  LAKE" } },
        buttons = { { id = "add", label = "Add word", main = true, pick = "word" } } }
    E.w.room.view_at, E.w.note = os.time(), ""
    E.w:put(E.w:form(), 1, "blanket")
end, after = 4 })
add({ shot = "hive" })
add({ fn = function(E)
    assert(E.sent == nil)
    E.w:press(E.w.room.view.buttons[1])
    assert(E.sent == "add" and E.pick[1] == "blanket")
    E.say("ok   added a word, draft stays local")
    UIM():close(E.w)
end, after = 1 })
return s
