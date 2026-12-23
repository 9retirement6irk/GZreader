-- Dots and Boxes' board as gzreader_tablescreen.lua draws it, without a hub: a table made up here, with four
-- players' boxes on it, to look at how it reads on a screen. Pictures only.
--   GZ_EMU_MODEL=kt GZ_EMU_TREE=<tree>/koreader bash tools/gzreader/emulator/run.sh tools/gzreader/emulator/dots_and_boxes_look.lua <out>
-- With GZ_DOTS_COLOUR=1 each is also painted as a colour Kindle shows it (<out>/look-…-colour.png).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_DOTS_COLOUR") == "1"
local NAMES = { "will", "Maya", "Mo", "Grandad" }

-- (a board with the boxes of `owners` taken: owners[row][col] a seat or false; `mine_turn`: the lines left can be drawn)
local function table_of(owners, mine_turn, status, last)
    local h, v, boxes = {}, {}, {}
    local function on(way, r, c) return { on = true, m = last and last[1] == way and last[2] == r and last[3] == c and "last" or nil } end
    for r = 0, 5 do
        h[r + 1] = {}
        for c = 0, 4 do
            local above, below = owners[r] and owners[r][c + 1], owners[r + 1] and owners[r + 1][c + 1]
            h[r + 1][c + 1] = (above or below or (r + c) % 4 == 0) and on("h", r, c) or (mine_turn and { act = "h:" .. r .. ":" .. c } or {})
        end
    end
    for r = 0, 4 do
        v[r + 1], boxes[r + 1] = {}, {}
        for c = 0, 5 do
            local left, right = owners[r + 1][c], owners[r + 1][c + 1]
            v[r + 1][c + 1] = (left or right or (r * 2 + c) % 5 == 0) and on("v", r, c) or (mine_turn and { act = "v:" .. r .. ":" .. c } or {})
        end
        for c = 1, 5 do
            local owner = owners[r + 1][c]
            boxes[r + 1][c] = owner and { s = owner, m = last and last[4] == r and last[5] == c - 1 and "new" or nil } or {}
        end
    end
    local seats, counts = {}, { 0, 0, 0, 0 }
    for r = 1, 5 do for c = 1, 5 do if owners[r][c] then counts[owners[r][c] + 1] = counts[owners[r][c] + 1] + 1 end end end
    for i = 1, 4 do seats[i] = { name = NAMES[i], me = i == 1, turn = mine_turn and i == 1 or (not mine_turn and i == 3), text = tostring(counts[i]), out = i == 4 and not mine_turn } end
    return { v = 4, kind = "dotsandboxes", title = "Dots and Boxes", rules = "…", rev = 30, me = 0, my_turn = mine_turn, state = "playing", status = status,
        note = "Mo drew a line and took a box.", seats = seats,
        areas = { { type = "dots", id = "board", cols = 5, rows = 5, h = h, v = v, boxes = boxes, marks = { "W", "Ma", "Mo", "G" }, mine = 0 }, { type = "text", t = "14 boxes left" } },
        buttons = {} }
end
local F = false
local OWNERS = {
    { 0, 0, F, 1, 1 },
    { 0, F, F, F, 1 },
    { F, 2, 2, F, F },
    { 3, F, F, F, 2 },
    { 3, F, F, F, F },
}
OWNERS[0], OWNERS[6] = {}, {}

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
local function show(name, view)
    add({ fn = function(E)
        local w = E.w
        w.room.view, w.room.view_at = view, os.time()
        w.note = ""
        w:redraw(true)
    end, after = 3 })
    add({ shot = name })
    add({ fn = function(E)
        local n = 0
        for _i, t in ipairs(E.w.targets or {}) do if t.key:match("^[hv]:") then n = n + 1 end end
        E.say("ok   " .. name .. ": " .. n .. " lines to press")
        colour(E, E.w, name)
    end, after = 1 })
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local TS = require("gzreader_tablescreen")
    local room = { id = 1, kind = "dotsandboxes", me = 1, by = 1, players = { 1, 2, 3, 4 }, seq = 0, state = "playing" }
    E.w = TS.show(plugin(), { room = room, on_close = function() end })
    -- (no hub here: the table stays as this tour puts it)
    E.w.fetch = function() end
    E.w.clock = function() end
end, after = 4 })
show("look-1-four-your-turn", table_of(OWNERS, true, "Your turn: draw a line between two dots.", { "v", 2, 3, 2, 2 }))
show("look-2-four-their-turn", table_of(OWNERS, false, "Mo's turn.", { "h", 3, 4, 3, 4 }))
add({ fn = function(E) if E.w then UIM():close(E.w) end end, after = 1 })
return s
