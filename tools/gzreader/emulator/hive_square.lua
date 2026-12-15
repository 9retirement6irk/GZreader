-- Spelling Hive and Letter Square on the game board (gzreader_hive.lua, gzreader_lettersquare.lua and their
-- screens), and the board's pages: the first page (twelve cards in three rows of four), the second (the newer
-- games); Spelling Hive: words played, one with all seven letters, Brilliant reached; Letter Square: a word,
-- one refused, solved in two.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh hive_square.lua <out>
-- Checks in <out>/hs-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function closeAwards()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and tostring(w.text):find("Achievement", 1, true) then UIM():close(w) end
    end
end
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    require("gzreader_gameboard").applySetup(plugin(), { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    require("gzreader_gameboardscreen").page_no = 1
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
add({ shot = "hs-1-board-page-1" })
add({ fn = function(E)
    local b = E.board
    local GS = require("gzreader_gameboardscreen")
    local inside, named = true, true
    for _i, c in ipairs(b.cards) do
        if c.x < 0 or c.x + c.w > b.dimen.w or c.h < 60 then inside = false end
        if c.name:getSize().w > c.w then named = false end
    end
    check(E, #b.cards == 12 and inside and named and b.cards[1].kind == "cross" and b.cards[12].y > b.cards[5].y and b.pager and b.pager.pages == 2,
        "the board's first page: twelve cards in three rows of four, every name fits (a card " .. b.cards[1].h .. " high), arrows for two pages")
    -- the next page: a tap on the arrow (touch) or the page key's event (keys)
    if b.touch then b:onGbTap(nil, { pos = { x = b.dimen.x + b.pager.next.x + 4, y = b.dimen.y + b.pager.y + 4 } }) else b:onGbTurn(1) end
    check(E, GS.page_no == 2 and #b.cards == 4 and b.cards[1].kind == "wordguess" and b.cards[3].kind == "hive" and b.cards[4].kind == "square",
        "the second page: Five Letters, Groups of Four, Spelling Hive, Letter Square")
end, after = 4 })
add({ shot = "hs-2-board-page-2" })
add({ fn = function(E)
    local b = E.board
    local GS = require("gzreader_gameboardscreen")
    b:turn(1)
    local stayed = GS.page_no == 2
    b:turn(-1)
    local back = GS.page_no == 1 and #b.cards == 12
    b:turn(-1)
    check(E, stayed and back and GS.page_no == 1, "the pages stop at each end")
    b:turn(1)
    E.page = require("gzreader_hivescreen").show(plugin(), {})
end, after = 4 })
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_hive")
    local k = select(2, G.state(plugin()))
    local function type_(word)
        for ch in word:gmatch(".") do
            if h.keys and require("device"):hasKeyboard() then h:onHvKey(ch) else
                local at = k.letters:find(ch, 1, true)
                local c = h.L.cells[at]
                if h.touch then h:onHvTap(nil, { pos = { x = h.dimen.x + c.cx, y = h.dimen.y + c.cy } })
                else h.focus = at; h:onHvPress() end
            end
        end
    end
    E.type_ = type_
    -- three short words, the one with all seven letters, then a word half typed
    local short, pangram = {}, nil
    for _i, w in ipairs(k.words) do
        if G.isPangram(w, k.letters) then pangram = pangram or w elseif #short < 3 then short[#short + 1] = w end
    end
    for _i, w in ipairs(short) do type_(w); h:action("enter") end
    type_(pangram); h:action("enter")
    local said = h.note
    type_(k.words[#k.words]:sub(1, 3))
    check(E, h.L.fits and #k.found == 4 and said:find("All seven letters", 1, true) ~= nil and #h.typed == 3,
        "Spelling Hive: it fits; three words and the one with all seven letters (" .. pangram .. "): " .. said)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "hs-3-hive" })
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_hive")
    local k = select(2, G.state(plugin()))
    h:action("del"); h:action("del"); h:action("del")
    local before = k.letters
    h:action("shuffle")
    local shuffled = k.letters:sub(1, 1) == before:sub(1, 1) and #k.letters == 7
    h.typed = "zz"
    E.type_(k.letters:sub(2, 3))
    h.typed = k.letters:sub(2, 2):rep(4)
    h:action("enter")
    local refused = h.note
    for _i, w in ipairs(k.words) do
        if not k.over then E.type_(w); h:action("enter") end
    end
    check(E, shuffled and refused == "It needs the middle letter." and k.over and h.note:find("Brilliant", 1, true) ~= nil,
        "Shuffle keeps the middle letter; a word without it is refused; then Brilliant: " .. h.note)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "hs-4-hive-brilliant" })
add({ fn = function(E)
    E.page:button("words")
end, after = 3 })
add({ shot = "hs-5-hive-words" })
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.title and tostring(w.title):find("your words", 1, true) then UIM():close(w) end
    end
    E.page:onHvClose()
end, after = 3 })
add({ fn = function(E)
    E.page = require("gzreader_lettersquarescreen").show(plugin(), {})
end, after = 3 })
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_lettersquare")
    local k = select(2, G.state(plugin()))
    local function type_(word)
        for ch in word:gmatch(".") do
            if h.keys and require("device"):hasKeyboard() then h:onLsKey(ch) else
                local at = h:spotOf(k, ch)
                local sp = h.L.spots[at]
                if h.touch then h:onLsTap(nil, { pos = { x = h.dimen.x + sp.cx, y = h.dimen.y + sp.cy } })
                else h.focus = at; h:onLsPress() end
            end
        end
    end
    E.type_ = type_
    -- two letters of one side in a row: refused
    local side = k.sides[1]
    type_(side:sub(1, 1))
    type_(side:sub(2, 2))
    local refused = h.note
    h:action("del")
    type_(k.answer[1])
    h:action("enter")
    local after_first = h.typed
    type_(k.answer[2]:sub(2, 4))
    check(E, h.L.fits and refused == "Two letters in a row can't be from the same side." and #k.words == 1 and after_first == k.answer[1]:sub(-1) and #h.typed == 4,
        "Letter Square: it fits; two from one side refused; " .. k.answer[1] .. " played, the next word starts with its last letter")
    h.note = ""
end, after = 3 })
add({ shot = "hs-6-square" })
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_lettersquare")
    local k = select(2, G.state(plugin()))
    -- Delete past the start of the word brings the first word back; then both again
    for _i = 1, 4 do h:action("del") end
    local came_back = #k.words == 0 and h.typed == k.answer[1]
    h:action("enter")
    E.type_(k.answer[2]:sub(2))
    h:action("enter")
    check(E, came_back and k.over and k.won and #k.words == 2 and h.note == "Solved in 2 words!", "Delete at a word's start brings the word before back; then solved: " .. h.note)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "hs-7-square-solved" })
add({ fn = function(E)
    E.page:onLsClose()
end, after = 3 })
add({ fn = function(E)
    local b = E.board
    b:rebuild() -- (opened from its card, the game's on_close does this)
    local done = 0
    for _i, c in ipairs(b.cards) do if (c.kind == "hive" or c.kind == "square") and c.done then done = done + 1 end end
    check(E, require("gzreader_gameboardscreen").page_no == 2 and done == 2, "back on the board's second page: both cards say finished")
end, after = 2 })
add({ shot = "hs-8-board-after" })
add({ fn = function(E)
    local f = io.open(E.out .. "/hs-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
