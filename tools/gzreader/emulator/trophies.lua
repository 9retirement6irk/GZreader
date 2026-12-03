-- The game board's trophy cabinet and score card (gzreader_trophyscreen.lua):
-- the board's two cards, then the cabinet (its filters, its pages) and the
-- score card (Week, Month), on a game board with some puzzles finished.
--   GZ_EMU_MODEL=pw3|scribe|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh trophies.lua <out>
-- Checks in <out>/trophies-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say(lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end end
    local B = require("gzreader_gameboard")
    local st = B.store(plugin())
    st.enabled = true
    -- a month of play: finished puzzles and games, some days running
    local now = os.time()
    local kinds = { "scramble", "cross", "words", "wordtiles", "mancala", "maze" }
    local sets = { "Animals", "Space", "The ocean", "412 to 388, against Mara", "26 to 22, against Tobin", "Maze" }
    for d = 0, 26 do
        if d % 4 ~= 3 then
            for k = 1, (d % 3) + 1 do
                local t = now - d * 86400 - k * 1800
                local i = (d + k) % #kinds + 1
                B.record(plugin(), { kind = kinds[i], set = { title = sets[i], src = { kind = "category", id = "c" .. (d % 6) } }, began = t - 60 * ((d * 7 + k * 13) % 9 + 1) }, t)
            end
        end
    end
    require("gzreader_gameboardscreen").show(plugin())
end, after = 8 })
add({ shot = "trophies-1-board" })
add({ fn = function(E)
    local b = find("game board")
    check(E, b and b.ach and b.ach.tro and b.ach.streak, "the board: one Achievements panel (the trophies, this week and the latest)")
    b.ach.tro.run()
end, after = 6 })
add({ shot = "trophies-2-cabinet" })
add({ fn = function(E)
    local w = find("gz_trophies")
    check(E, w and w.side == "trophies" and (w.pages_n or 0) >= 1, "the cabinet opens (" .. tostring(w and w.pages_n) .. " pages)")
    w:onTrTurn(1)
end, after = 4 })
add({ shot = "trophies-3-cabinet-page2" })
add({ fn = function(E)
    local w = find("gz_trophies")
    check(E, w.page == math.min(2, w.pages_n), "the next page")
    w:setChip("near")
end, after = 4 })
add({ shot = "trophies-4-nearly" })
add({ fn = function(E)
    local w = find("gz_trophies")
    w:setSide("scores")
end, after = 4 })
add({ shot = "trophies-5-scores-week" })
add({ fn = function(E)
    local w = find("gz_trophies")
    check(E, w.side == "scores", "the score card")
    w:setChip("month")
end, after = 4 })
add({ shot = "trophies-6-scores-month" })
add({ fn = function(E)
    local w = find("gz_trophies")
    w:onTrClose()
end, after = 3 })
add({ fn = function(E)
    check(E, find("gz_trophies") == nil and find("game board") ~= nil, "closed: the board again")
    local f = io.open(E.out .. "/trophies-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
