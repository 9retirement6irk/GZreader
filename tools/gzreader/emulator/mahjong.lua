-- The game board's Mahjong (gzreader_mahjong.lua, gzreader_mahjongscreen.lua):
-- the board with its ninth card and the Achievements panel, the table, a
-- pair picked from a hint and taken, a tile that isn't free, the rules,
-- Shuffle, then a table cleared.
--   GZ_EMU_MODEL=pw3|scribe|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh mahjong.lua <out>
-- Checks in <out>/mahjong-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say(lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local TOUCH = require("device"):isTouchDevice()
add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end end
    local B = require("gzreader_gameboard")
    local st = B.store(plugin())
    st.enabled = true
    -- some play: a few finishes over the week
    local now = os.time()
    local kinds = { "scramble", "cross", "words", "mancala", "maze" }
    local sets = { "Animals", "Space", "The ocean", "26 to 22", "Maze" }
    for d = 0, 9 do
        if d % 3 ~= 2 then
            local t = now - d * 86400 - 1800
            local i = d % #kinds + 1
            B.record(plugin(), { kind = kinds[i], set = { title = sets[i], src = { kind = "category", id = "c" .. (d % 6) } } }, t)
        end
    end
    require("gzreader_gameboardscreen").show(plugin())
end, after = 8 })
add({ shot = "mahjong-1-board" })
add({ fn = function(E)
    local b = find("game board")
    local last = b and b.cards[10]
    check(E, last and last.kind == "mahjong" and #b.cards == 12, "the board's first page: twelve cards, Mahjong the tenth")
    check(E, b.ach and b.ach.tro and #b.ach.tro.won >= 1 and #b.ach.streak.lines >= 1, "one Achievements panel: trophies won on its shelf, the latest finishes")
    local a = b.ach
    check(E, a.y + a.h <= b.dimen.h - b.frame and a.h >= b.dimen.h * 0.12, "the panel fits under the cards (" .. a.h .. " px tall)")
    b:continue("mahjong")
end, after = 6 })
add({ shot = "mahjong-2-table" })
add({ fn = function(E)
    local w = find("mahjong")
    local Mj = require("gzreader_mahjong")
    local g = select(2, Mj.state(plugin()))
    check(E, w ~= nil and #g.tiles == 96 and g.layout == "pyramid", "the table: the Pyramid, 96 tiles")
    local L = w.L
    check(E, L.area.x >= 0 and L.area.x + L.area.w <= w.dimen.w and L.notes.y + L.notes.h <= L.buttons.hint.y, "the heap, the notes and the buttons fit (" .. L.tw .. " × " .. L.th .. " a tile)")
    -- a tile that isn't free: one under the top pair
    local under
    for i, t in ipairs(g.tiles) do if t.z == 0 and t.x == 3 and t.y == 3 then under = i end end
    w:pick(under)
    check(E, w.note:find("isn't free", 1, true) ~= nil, "a tile under others: it isn't free")
    w:hint()
    check(E, w.hinted ~= nil and g.hints == 1, "Hint marks a pair")
end, after = 4 })
add({ shot = "mahjong-3-hint" })
add({ fn = function(E)
    local w = find("mahjong")
    local a, b = w.hinted[1], w.hinted[2]
    if TOUCH then
        local L = w.L
        local Mj = require("gzreader_mahjong")
        local g = select(2, Mj.state(plugin()))
        local MS = require("gzreader_mahjongscreen")
        for _i, i in ipairs({ a, b }) do
            local tx, ty = MS.tileAt(L, g.tiles[i])
            w:onMjTap(nil, { pos = { x = tx + math.floor(L.tw / 2), y = ty + math.floor(L.th / 2) } })
        end
    else
        w:pick(a); w:pick(b)
    end
    local g = select(2, require("gzreader_mahjong").state(plugin()))
    check(E, g.tiles[a].gone and g.tiles[b].gone and #g.moves == 1, "the two picked: they come off")
    -- a few more, then one picked and left selected
    for _k = 1, 8 do local x, y = require("gzreader_mahjong").hint(g.tiles, nil, g.plan); w:pick(x); w:pick(y) end
    local fx = require("gzreader_mahjong").freeTiles(g.tiles)[1]
    w:pick(fx)
    check(E, w.selected == fx and require("gzreader_mahjong").left(g.tiles) == 78, "nine pairs off, one tile picked")
end, after = 4 })
add({ shot = "mahjong-4-played" })
add({ fn = function(E)
    local w = find("mahjong")
    w:shuffle()
    check(E, w.note:find("mixed up", 1, true) ~= nil, "Shuffle: the tiles left mixed up")
end, after = 4 })
add({ shot = "mahjong-5-shuffled" })
add({ fn = function(E)
    local w = find("mahjong")
    w:rules()
end, after = 3 })
add({ shot = "mahjong-6-rules" })
add({ fn = function(E)
    UIM():close(UIM()._window_stack[#UIM()._window_stack].widget)
    local w = find("mahjong")
    local Mj = require("gzreader_mahjong")
    local g = select(2, Mj.state(plugin()))
    local guard = 0
    while not g.over and guard < 100 do
        guard = guard + 1
        local a, b = Mj.hint(g.tiles, nil, g.plan)
        if not a then Mj.shuffle(g) else w:pick(a); w:pick(b) end
    end
    check(E, g.over and w.note:find("clear", 1, true) ~= nil, "the table cleared")
end, after = 6 })
add({ shot = "mahjong-7-cleared" })
add({ fn = function(E)
    local w = find("mahjong")
    w:onMjClose()
end, after = 6 })
add({ shot = "mahjong-8-board-after" })
add({ fn = function(E)
    local b = find("game board")
    local last = b and b.cards[10]
    local st = require("gzreader_gameboard").store(plugin())
    check(E, last and last.done and st.history[1].k == "mahjong" and st.unlocked.mahjong ~= nil, "back on the board: Mahjong stamped done, in the latest, its trophy won")
    local f = io.open(E.out .. "/mahjong-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
