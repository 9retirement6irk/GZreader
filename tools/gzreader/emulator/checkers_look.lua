-- Checkers' board as gzreader_tablescreen.lua draws it, without a hub: tables made up here (the start, a piece
-- picked up, kings, a jump that must be made, the marks of the last move, the end), to look at how it reads on a
-- screen. Pictures only.
--   GZ_EMU_MODEL=kt GZ_EMU_TREE=<tree>/koreader bash tools/gzreader/emulator/run.sh tools/gzreader/emulator/checkers_look.lua <out>
-- With GZ_CHECKERS_COLOUR=1 each is also painted as a colour Kindle shows it (<out>/look-…-colour.png).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_CHECKERS_COLOUR") == "1"

-- A table from eight lines of eight: "." empty, "d" a dark piece, "D" a dark king, "l" a light piece, "L" a light
-- king (this player's are the dark ones, at the foot). `moves`: { ["<row>,<col>"] = { { row, col, takes }, … } }
-- (from 0, as the hub counts) for the pieces that can move; `marks`: { ["<row>,<col>"] = "last" | "from" | "gone" }.
local function table_of(lines, moves, marks, status, note, over)
    local cells, left = {}, { 0, 0 }
    for r = 0, 7 do
        cells[r + 1] = {}
        for c = 0, 7 do
            local ch = lines[r + 1]:sub(c + 1, c + 1)
            local cell = {}
            if ch ~= "." then
                cell.p = ch:lower() == "d" and 0 or 1
                if ch == ch:upper() then cell.k = true end
                left[cell.p + 1] = left[cell.p + 1] + 1
            end
            local key = r .. "," .. c
            if marks and marks[key] then cell.m = marks[key] end
            if moves and moves[key] then
                cell.to = {}
                for _i, to in ipairs(moves[key]) do
                    cell.to[#cell.to + 1] = { r = to[1], c = to[2], act = "m:" .. r .. c .. ":" .. to[1] .. to[2], x = to[3] or nil }
                end
            end
            cells[r + 1][c + 1] = cell
        end
    end
    local mine = moves ~= nil and next(moves) ~= nil
    return { v = 5, kind = "checkers", title = "Checkers", rules = "…", rev = 30, me = 0, my_turn = mine, state = over and "over" or "playing", status = status, note = note,
        winner = over and 1 or nil,
        seats = { { name = "will", me = true, turn = mine, text = tostring(left[1]), out = false, tone = 0 },
            { name = "Maya", me = false, turn = not mine and not over, text = tostring(left[2]), out = false, tone = 1 } },
        areas = { { type = "board", id = "board", cols = 8, rows = 8, shade = 1, cells = cells, mine = 0 } }, buttons = {} }
end

local START = {
    ".l.l.l.l",
    "l.l.l.l.",
    ".l.l.l.l",
    "........",
    "........",
    "d.d.d.d.",
    ".d.d.d.d",
    "d.d.d.d.",
}
local START_MOVES = { ["5,0"] = { { 4, 1 } }, ["5,2"] = { { 4, 1 }, { 4, 3 } }, ["5,4"] = { { 4, 3 }, { 4, 5 } }, ["5,6"] = { { 4, 5 }, { 4, 7 } } }
-- (the middle of a game, with kings on both sides. Maya's king has just jumped one of this player's pieces: from
-- (3, 6) over (4, 5) to (5, 4). Three of this player's pieces can jump now, so one of them must)
local MIDDLE = {
    ".....l..",
    "..D.....",
    ".l...l..",
    "..d.....",
    ".......L",
    "..d.L...",
    ".d.d....",
    "..d...d.",
}
local MIDDLE_MARKS = { ["3,6"] = "from", ["4,5"] = "gone", ["5,4"] = "last" }
local MIDDLE_MOVES = { ["6,3"] = { { 4, 5, true } }, ["1,2"] = { { 3, 0, true } }, ["3,2"] = { { 1, 0, true } } }
-- (this player's piece has jumped from (5, 4) over (4, 3) to (3, 2), and can jump again, over (2, 1) to (1, 0))
local AGAIN = {
    ".....l..",
    "..D.....",
    ".l...l..",
    "..d.....",
    ".......L",
    "..d.....",
    ".d.d....",
    "..d...d.",
}
-- (this player's piece has just reached the far row, from (1, 2) to (0, 3), and is a king)
local CROWNED = {
    "...D.l..",
    "........",
    ".l...l..",
    "..d.....",
    ".......L",
    "..d.L...",
    ".d.d....",
    "..d...d.",
}
-- (the end: this player's last piece has a piece in front of it and another behind that one, so it can't move)
local SHUT_IN = {
    "...L....",
    "........",
    "........",
    "..l.....",
    ".L......",
    "d.......",
    "........",
    "........",
}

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
-- (`press`: a piece's square to press before the picture, "pc:<row>:<col>" from 1)
local function show(name, view, press)
    add({ fn = function(E)
        local w = E.w
        w.room.view, w.room.view_at = view, os.time()
        w.note = ""
        w:redraw(true)
    end, after = 3 })
    if press then
        add({ fn = function(E)
            for _i, t in ipairs(E.w.targets or {}) do if t.key == press then t.run() end end
        end, after = 2 })
    end
    add({ shot = name })
    add({ fn = function(E)
        local pieces, squares = 0, 0
        for _i, t in ipairs(E.w.targets or {}) do
            if t.key:match("^pc:") then pieces = pieces + 1 end
            if t.key:match("^to:") then squares = squares + 1 end
        end
        E.say("ok   " .. name .. ": " .. pieces .. " pieces and " .. squares .. " squares to press")
        colour(E, E.w, name)
    end, after = 1 })
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local TS = require("gzreader_tablescreen")
    local room = { id = 1, kind = "checkers", me = 1, by = 1, players = { 1, 2 }, seq = 0, state = "playing" }
    E.w = TS.show(plugin(), { room = room, on_close = function() end })
    -- (no hub here: the table stays as this tour puts it)
    E.w.fetch = function() end
    E.w.clock = function() end
end, after = 4 })
show("look-1-start", table_of(START, START_MOVES, nil, "Your turn: choose a piece, then the square it goes to.", ""))
show("look-2-picked", (function() local v = table_of(START, START_MOVES, nil, "Your turn: choose a piece, then the square it goes to.", ""); v.rev = 31; return v end)(), "pc:6:3")
-- (three pieces can jump, so none is picked up: the player chooses)
show("look-3-must-jump", (function()
    local v = table_of(MIDDLE, MIDDLE_MOVES, MIDDLE_MARKS, "Your turn: you must jump. Choose the piece, then where it lands.", "Maya took a piece.")
    v.rev = 32
    return v
end)())
-- (one piece that can jump, and must: it's picked up from the start, and where it lands is ringed)
show("look-4-jump-again", (function()
    local v = table_of(AGAIN, { ["3,2"] = { { 1, 0, true } } }, { ["5,4"] = "from", ["4,3"] = "gone", ["3,2"] = "last" },
        "Your turn again: jump again with the same piece.", "You took a piece, with another jump to come.")
    v.rev = 33
    return v
end)())
show("look-5-their-turn", (function()
    local v = table_of(CROWNED, nil, { ["1,2"] = "from", ["0,3"] = "last" }, "Maya's turn.", "You moved a piece and crowned a king.")
    v.rev = 34
    return v
end)())
show("look-6-over", (function()
    local v = table_of(SHUT_IN, nil, { ["2,3"] = "from", ["3,2"] = "last" }, "Maya won.", "Maya moved a piece and left the other side no move.", true)
    v.rev = 35
    return v
end)())
add({ fn = function(E) if E.w then UIM():close(E.w) end end, after = 1 })
return s
