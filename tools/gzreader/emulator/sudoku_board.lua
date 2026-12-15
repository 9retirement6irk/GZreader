-- Sudoku on the game board (gzreader_gameboard.lua's sudokuSet; the puzzles' page, gzreader_puzzlescreen.lua):
-- the board's first page; the Sudoku card's New game opens a new sudoku with no theme asked; numbers
-- written; the last one finishes it into the board's history.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh sudoku_board.lua <out>
-- Checks in <out>/sudoku-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function Pz() return require("gzreader_puzzles") end
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    require("gzreader_gameboard").applySetup(plugin(), { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
add({ shot = "sudoku-1-board" })
add({ fn = function(E)
    local b = E.board
    local card
    for _i, c in ipairs(b.cards) do if c.kind == "sudoku" then card = c end end
    check(E, #b.cards == 12 and card ~= nil and b.cards[5].kind == "sudoku" and card.name:getSize().w <= card.w, "the board's first page: twelve cards, Sudoku the fifth (after the Maze)")
    b:newGame("sudoku")
end, after = 5 })
add({ shot = "sudoku-2-new" })
add({ fn = function(E)
    local page = require("gzreader_puzzlescreen").instance
    E.page = page
    local set = require("gzreader_gameboard").playing(plugin(), "sudoku")
    local sd = page and Pz().daySudoku(page.pz)
    check(E, page ~= nil and page.kind == "sudoku" and #page.kinds == 1 and set ~= nil and set.src.kind == "sudoku" and sd and #sd.given == 81,
        "New game on Sudoku: a new sudoku straight away, on a page with no other tabs")
    -- write the first three empty squares' right numbers, and a wrong one after them
    local n = 0
    for i = 1, 81 do
        if sd.given:sub(i, i) == "0" and n < 4 then
            n = n + 1
            page.cur = i
            local right = tonumber(sd.answer:sub(i, i))
            page:write(n < 4 and right or (right % 9 + 1))
            E.wrong_at = i
        end
    end
    local written = 0
    for i = 1, 81 do if sd.fill:sub(i, i) ~= sd.given:sub(i, i) then written = written + 1 end end
    check(E, written == 4 and require("gzreader_gameboard").progress(plugin(), "sudoku") == "started", "four numbers written: the game is begun")
end, after = 3 })
add({ shot = "sudoku-3-written" })
add({ fn = function(E)
    local page = E.page
    local sd = Pz().daySudoku(page.pz)
    local hist = #require("gzreader_gameboard").store(plugin()).history
    for i = 1, 81 do
        if sd.fill:sub(i, i) ~= sd.answer:sub(i, i) then
            page.cur = i
            page:write(tonumber(sd.answer:sub(i, i)))
        end
    end
    local store = require("gzreader_gameboard").store(plugin())
    check(E, Pz().sudokuDone(sd) and #store.history == hist + 1 and store.history[1].k == "sudoku" and store.unlocked.sudoku ~= nil,
        "every square right: finished, in the board's history, the Nine by nine trophy")
end, after = 4 })
add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
end, after = 2 })
add({ shot = "sudoku-4-done" })
add({ fn = function(E)
    E.page:onPzClose()
end, after = 4 })
add({ shot = "sudoku-5-board-after" })
add({ fn = function(E)
    local f = io.open(E.out .. "/sudoku-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
