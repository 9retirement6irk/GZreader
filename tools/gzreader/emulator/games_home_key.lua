-- The Home key leaves the game board (gzreader_gameboardscreen.lua) for Home, from the
-- board and from a game opened from it (a crossword, Bingo, Mosaic, Mancala): the game
-- and the board both close. Kindles with a Home key: k3 (keyboard), kt (Kindle Touch's
-- Home button).
--   GZ_EMU_MODEL=k3|kt GZ_EMU_TREE=<tree>/koreader ./run.sh games_home_key.lua <out>
-- Checks in <out>/games_home_key-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local GAMES = { "gzreader_gameboardscreen", "gzreader_puzzlescreen", "gzreader_bingoscreen", "gzreader_mosaicscreen", "gzreader_mancalascreen", "gzreader_wordtilesscreen" }
--- Which of the board's pages are still windows.
local function up()
    local out = {}
    for _i, w in ipairs(UIM()._window_stack) do
        for _j, m in ipairs(GAMES) do
            local mod = package.loaded[m]
            if mod and mod.instance and w.widget == mod.instance then out[#out + 1] = m:gsub("gzreader_", "") end
        end
    end
    return out
end
local function atHome() return require("gzreader_opentiming").windowIs(UIM()._window_stack) == "Home" end
local function board()
    local B = require("gzreader_gameboard")
    B.applySetup(plugin(), { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    return require("gzreader_gameboardscreen").show(plugin())
end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 4 })
add({ fn = function(E) E.board = board() end, after = 5 })
add({ shot = "games-home-1-board" })
add({ fn = function(E) check(E, #up() == 1, "the game board is open") end, after = 1 })
add({ key = "Home", after = 6 })
add({ shot = "games-home-2-home" })
add({ fn = function(E)
    check(E, #up() == 0 and atHome(), "Home key on the board: back on Home")
    E.board = board()
    local B = require("gzreader_gameboard")
    B.start(plugin(), "cross", B.categorySet("animals"))
    E.board:open("cross")
end, after = 6 })
add({ fn = function(E) check(E, #up() == 2, "a crossword opened from the board (" .. table.concat(up(), ", ") .. ")") end, after = 1 })
add({ key = "Home", after = 6 })
for _i, g in ipairs({ { "bingo", "Bingo" }, { "mosaic", "Mosaic" }, { "mancala", "Mancala" }, { "wordtiles", "Word Tiles" } }) do
    add({ fn = function(E)
        check(E, #up() == 0 and atHome(), "Home key on the last game: the game and the board closed, Home")
        E.board = board()
        for _j, c in ipairs(E.board.cards) do if c.kind == g[1] then c.run() end end
    end, after = 6 })
    add({ fn = function(E)
        local d = UIM()._window_stack[#UIM()._window_stack].widget
        -- (its menu: Continue when one's going, else a new game on your own)
        local go
        for _r, row in ipairs(d.buttons or {}) do
            for _c, b in ipairs(row) do
                local t = tostring(b.text)
                if t == "Continue" or (not go and t:find("^New game") and not t:find("online")) then go = b end
            end
        end
        if go then go.callback() end
    end, after = 4 })
    add({ fn = function(E) check(E, #up() == 2, g[2] .. " opened from the board (" .. table.concat(up(), ", ") .. ")") end, after = 1 })
    add({ key = "Home", after = 6 })
end
add({ shot = "games-home-3-home" })
add({ fn = function(E)
    check(E, #up() == 0 and atHome(), "Home key on Word Tiles: the game and the board closed, Home")
    local f = io.open(E.out .. "/games_home_key-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
