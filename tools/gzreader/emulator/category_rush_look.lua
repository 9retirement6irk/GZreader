-- Category Rush's table as gzreader_tablescreen.lua draws it, without a hub: tables made up here, at their fullest
-- (twelve categories; eight players' answers, in pages), to look at how they fit a screen. Pictures only.
--   GZ_EMU_MODEL=kt GZ_EMU_TREE=<tree>/koreader bash tools/gzreader/emulator/run.sh tools/gzreader/emulator/category_rush_look.lua <out>
-- With GZ_RUSH_COLOUR=1 each is also painted as a colour Kindle shows it (<out>/look-…-colour.png).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_RUSH_COLOUR") == "1"
local CATS = { "A boy's name", "Something in a shed or garage", "A food eaten with fingers", "Something that makes you laugh", "A river, lake or sea", "A job",
    "Someone in a story or a film", "Something you take camping", "A word of three syllables", "A present for a grandparent", "Something done at the weekend", "A tool" }
local NAMES = { "will", "Maya", "Grandad", "Auntie Josephine", "Sam", "Bo", "Christopher", "Li" }
local SAID = { "Tangerine", "The Thames", "Toast", "Tap dancing", "Tambourine", "Tom", "Tarzan of the jungle and all his friends", "Tent" }

local function seats(n, waits)
    local out = {}
    for i = 1, n do out[i] = { name = NAMES[i], me = i == 1, turn = waits[i] == true, text = tostring((i * 7) % 11), out = false } end
    return out
end
local function writing(count, filled)
    local rows = {}
    for i = 1, count do rows[i] = { t = CATS[i], v = i <= filled and SAID[(i - 1) % #SAID + 1] or "", act = "answer:" .. (i - 1), max = 40 } end
    return { v = 3, kind = "categoryrush", title = "Category Rush", rules = "…", rev = 4, me = 0, my_turn = true, state = "playing",
        status = "Round 2 of 3. Write something beginning with T for each of the " .. count .. ".", note = "Maya finished writing.",
        seats = seats(4, { true, false, true, true }),
        areas = { { type = "form", id = "answers", key = "r2", head = "T", left = 205, rows = rows }, { type = "text", t = "Done: Maya · Not yet: you, Grandad, Auntie Josephine" } },
        buttons = { { id = "done", label = "Done", main = true, pick = "answers" } } }
end
local function answers(count, players)
    local rows = {}
    for c = 1, count do
        local cells = {}
        for p = 1, players do
            local kind = (c * 3 + p * 5) % 7
            local cell = { name = NAMES[p], me = p == 1, t = SAID[(c + p) % #SAID + 1], pts = 1 }
            if kind == 0 then cell.t, cell.pts = "", 0
            elseif kind == 1 then cell.why, cell.pts = "same", 0
            elseif kind == 2 then cell.why, cell.pts, cell.t = "letter", 0, "Zebra"
            elseif kind == 3 then cell.why, cell.pts, cell.n = "struck", 0, players - 1
            elseif kind == 4 then cell.n = 1 end
            if p ~= 1 and cell.t ~= "" and cell.why ~= "letter" and cell.why ~= "same" then
                cell.act = "object:" .. (c - 1) .. ":" .. (p - 1)
                cell.on = kind == 3 or (kind == 4 and p % 2 == 0)
            end
            cells[p] = cell
        end
        rows[c] = { t = CATS[c], cells = cells }
    end
    local waits = {}
    for p = 1, players do waits[p] = p % 2 == 1 end
    return { v = 3, kind = "categoryrush", title = "Category Rush", rules = "…", rev = 9, me = 0, my_turn = true, state = "playing",
        status = "Round 2, the letter T. Press an answer you don't accept. Then press Ready for round 3.", note = "Time's up.",
        seats = seats(players, waits), areas = { { type = "answers", head = "T", rows = rows }, { type = "text", t = "Ready: Maya, Auntie Josephine · Not yet: you, Grandad" } },
        buttons = { { id = "ready", label = "Ready", main = true }, { id = "go", label = "Start anyway", main = false } } }
end
local function setup()
    return { v = 3, kind = "categoryrush", title = "Category Rush", rules = "…", rev = 1, me = 0, my_turn = true, state = "playing",
        status = "Yours to set up: press a line to change it. Then press Ready.", note = "", seats = seats(3, { true, true, true }),
        areas = { { type = "form", id = "setup", rows = { { t = "Time for a round", v = "5 minutes", act = "opt:minutes", press = true },
            { t = "Categories a round", v = "6", act = "opt:count", press = true }, { t = "Rounds", v = "3", act = "opt:rounds", press = true } } },
            { type = "text", t = "Not yet: you, Maya, Grandad" } },
        buttons = { { id = "ready", label = "Ready", main = true }, { id = "go", label = "Start anyway", main = false } } }
end

local function colour(E, w, name)
    if not COLOUR then return end
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen, Colour = require("device").screen, require("gzreader_colour")
    local was = { Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled }
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Colour.enabled = function() return true end
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function() w:paintTo(bb, 0, 0) end)
    if ok then bb:writePNG(E.out .. "/" .. name .. "-colour.png") end
    bb:free()
    Screen.isColorEnabled, Screen.isColorScreen, Colour.enabled = was[1], was[2], was[3]
    E.say((ok and "ok   " or "FAIL ") .. name .. " paints in colour " .. tostring(err or ""))
    w:redraw()
end
local function show(name, view, after_fn)
    add({ fn = function(E)
        local w = E.w
        w.room.view, w.room.view_at = view, os.time()
        w.note, w.draft, w.answers_at, w.answers_key = "", nil, nil, nil
        if after_fn then after_fn(w) end
        w:redraw(true)
    end, after = 3 })
    add({ shot = name })
    add({ fn = function(E)
        local w = E.w
        local out = {}
        for _i, t in ipairs(w.targets or {}) do out[#out + 1] = t.key end
        E.say("ok   " .. name .. ": " .. #out .. " things to press (" .. table.concat(out, " "):sub(1, 160) .. ")")
        colour(E, w, name)
    end, after = 1 })
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local TS = require("gzreader_tablescreen")
    local room = { id = 1, kind = "categoryrush", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = TS.show(plugin(), { room = room, on_close = function() end })
    -- (no hub here: the table stays as this tour puts it)
    E.w.fetch = function() end
    E.w.clock = function() end
end, after = 4 })
show("look-1-setup", setup())
show("look-2-six", writing(6, 2))
show("look-3-twelve", writing(12, 7))
show("look-4-answers-two", answers(6, 2))
show("look-5-answers-four", answers(8, 4))
show("look-6-answers-eight", answers(12, 8))
show("look-7-answers-eight-page-2", answers(12, 8), function(w)
    w.answers_key, w.answers_at = "T:12:8", 2
end)
add({ fn = function(E) if E.w then UIM():close(E.w) end end, after = 1 })
return s
