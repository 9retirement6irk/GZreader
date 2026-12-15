-- Word Tiles (gzreader_wordtilesscreen.lua): whose turn it is on the banner (YOUR TURN on a plate, the
-- computer's in an outline), and a tile of a word on the board pressed: which word, then the dictionary.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh wordtiles_turn_lookup.lua <out>
-- Checks in <out>/wt-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function WT() return require("gzreader_wordtiles") end
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    local g = select(2, WT().state(p))
    local cells = {}
    for i = 1, 225 do cells[i] = g.board:sub(i, i) end
    local function put(word, r, c, down) for k = 1, #word do cells[down and WT().at(r + k - 1, c) or WT().at(r, c + k - 1)] = word:sub(k, k) end end
    put("READER", 8, 5)
    put("DESK", 8, 8, true)
    g.board, g.turn, g.scores = table.concat(cells), 1, { 14, 9 }
    E.page = require("gzreader_wordtilesscreen").show(p, {})
end, after = 6 })
add({ shot = "wt-1-your-turn" })
add({ fn = function(E)
    local h = E.page
    check(E, h.turn_plate and h.turn_plate.text == "YOUR TURN" and h.turn_plate.mine and h.turn_plate.x + h.turn_plate.w <= h.dimen.w and h.turn_plate.x > h.L.margin,
        "the banner says YOUR TURN, on a plate at its right")
    local i = WT().at(8, 8)
    local r, c = WT().rc(i)
    local B = h.L.board
    if h.keys then h.focus = { zone = "board", r = r, c = c, k = 1, b = 1 }; h:onWtPress()
    else h:onWtTap(nil, { pos = { x = h.dimen.x + B.x + (c - 1) * h.L.cell + 3, y = h.dimen.y + B.y + (r - 1) * h.L.cell + 3 } }) end
end, after = 3 })
add({ shot = "wt-2-which" })
add({ fn = function(E)
    local d = UIM()._window_stack[#UIM()._window_stack].widget
    check(E, d.buttons and d.buttons[1][1].text == "READER (across)" and d.buttons[2][1].text == "DESK (down)", "a tile where two words cross: which one to look up?")
    d.buttons[2][1].callback()
end, after = 5 })
add({ shot = "wt-3-lookup" })
add({ fn = function(E)
    local topw = UIM()._window_stack[#UIM()._window_stack].widget
    check(E, topw ~= E.page, "DESK: the dictionary's window (or, with none on the device, the offer to download it) opens over the game")
    local g = select(2, WT().state(plugin()))
    g.turn = 2
    for i = #UIM()._window_stack, 1, -1 do local w = UIM()._window_stack[i].widget; if w ~= E.page and w.covers_fullscreen ~= true then UIM():close(w) end end
    E.page.thinking = true
    UIM():setDirty(E.page, "ui")
end, after = 4 })
add({ shot = "wt-4-their-turn" })
add({ fn = function(E)
    local h = E.page
    check(E, h.turn_plate and h.turn_plate.text == "COMPUTER'S TURN" and not h.turn_plate.mine, "the computer's turn: said in an outline, not on the plate")
    local f = io.open(E.out .. "/wt-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
