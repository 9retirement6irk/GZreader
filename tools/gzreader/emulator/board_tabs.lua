-- The game board's layout (gzreader_gameboardscreen.lua): Keep playing over four tabs (Words, Puzzles, Tables, Cards),
-- a tab's games three across, and a footer of Trophies, This week and (on a hub) Friends.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh board_tabs.lua <out>
-- GZ_EMU_COLOUR=1: colour is switched on and each shot is also painted in colour (<name>-colour.png).
-- GZ_EMU_FRIENDS=1: the board is drawn as on a device joined to a hub (the Friends tile; no hub is asked).
-- Checks in <out>/bt-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_EMU_COLOUR") == "1"
local FRIENDS = os.getenv("GZ_EMU_FRIENDS") == "1"
local function shot(name)
    add({ shot = name })
    if COLOUR then
        add({ fn = function(E)
            local Blitbuffer = require("ffi/blitbuffer")
            local Screen = require("device").screen
            local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
            bb:fill(Blitbuffer.COLOR_WHITE)
            UIM()._window_stack[#UIM()._window_stack].widget:paintTo(bb, 0, 0)
            bb:writePNG(E.out .. "/" .. name .. "-colour.png")
            bb:free()
        end, after = 1 })
    end
end
local function apart(items)
    for i = 1, #items do
        for j = i + 1, #items do
            local a, b = items[i], items[j]
            -- (the leaderboard's key lies inside the Friends tile on purpose)
            local nested = (a.foot == "leaderboard" and b.foot == "friends") or (a.foot == "friends" and b.foot == "leaderboard")
            if not nested and a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h then return false, i, j end
        end
    end
    return true
end
add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    if COLOUR then
        local Screen = require("device").screen
        Screen.isColorEnabled = function() return true end
        Screen.isColorScreen = function() return true end
        require("device").hasColorScreen = function() return true end
        require("gzreader_colour").enabled = function() return true end
    end
    if FRIENDS then
        require("gzreader_hubgames").available = function() return true end
        require("gzreader_gamefriends").counts = function() return { waiting = 0, invites = 0 } end
        require("gzreader_net").connected = function() return true end
        require("gzreader_hubgames").request = function(_p, _method, _path, _body, cb)
            E.reply = cb
        end
    end
    local p = plugin()
    local B = require("gzreader_gameboard")
    B.applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    require("gzreader_gameboardscreen").tab_at = 1
    E.board = require("gzreader_gameboardscreen").show(p)
end, after = 5 })
shot("bt-1-words")
add({ fn = function(E)
    local b = E.board
    local GS = require("gzreader_gameboardscreen")
    local inside, named = true, true
    for _i, c in ipairs(b.cards) do
        if c.x < 0 or c.x + c.w > b.dimen.w or c.h < 60 then inside = false end
        if c.name:getSize().w > c.w then named = false end
    end
    local ok_apart = apart(b.items)
    check(E, #b.keep == 0 and #b.tabs == 4 and b.tabs[1].on and #b.cards == #GS.inTab(1) and b.cards[1].kind == "cross" and b.cards[4].y > b.cards[1].y and b.cards[4].x == b.cards[1].x
        and inside and named and ok_apart, "nothing going: no Keep playing; the Words tab's games three across, every name fits (a card " .. b.cards[1].w .. " × " .. b.cards[1].h .. "), nothing over another")
    local f = b.foot
    check(E, f.tro and f.streak and (f.friends ~= nil) == FRIENDS and f.tro.y + f.tro.h <= b.dimen.h and f.tro.y >= b.cards[#b.cards].y + b.cards[#b.cards].h
        and f.streak.x >= f.tro.x + f.tro.w, "the footer under the cards: Trophies, This week" .. (FRIENDS and ", Friends with the Leaderboard key" or " (no hub: no Friends)"))
    -- a tap on the Puzzles tab (touch) or the page key's event (keys)
    if b.touch then b:onGbTap(nil, { pos = { x = b.dimen.x + b.tabs[2].x + 10, y = b.dimen.y + b.tabs[2].y + 10 } }) else b:onGbTurn(1) end
    check(E, GS.tab_at == 2 and b.tabs[2].on and #b.cards == #GS.inTab(2) and b.cards[1].kind == "maze" and b.cards[1].h == f.tro.y * 0 + b.cards[1].h and b.items[b.focus].kind == "maze",
        "the Puzzles tab: all games, the mark on the first")
    E.card_h = b.cards[1].h
end, after = 4 })
shot("bt-2-puzzles")
add({ fn = function(E)
    local b = E.board
    local GS = require("gzreader_gameboardscreen")
    b:turn(1)
    check(E, GS.tab_at == 3 and #b.cards == #GS.inTab(3) and b.cards[1].kind == "bingo" and b.cards[1].h == E.card_h
        and b.cards[#b.cards].y + b.cards[#b.cards].h <= b.foot.tro.y, "the Tables games fit above the footer")
end, after = 3 })
shot("bt-3-tables")
add({ fn = function(E)
    local b = E.board
    local GS = require("gzreader_gameboardscreen")
    b:turn(1)
    b:turn(1)
    local stayed = GS.tab_at == 4 and #b.cards == 5 and b.cards[1].kind == "crazyeights"
    b:turn(-1); b:turn(-1); b:turn(-1)
    check(E, stayed and GS.tab_at == 1 and #b.cards == #GS.inTab(1), "the Cards tab: all five games; the tabs stop at each end")
    -- the 5-way: from the first game, right along the row, then off its end to the next tab
    local moved = {}
    b:onGbMove("e"); moved[1] = b.items[b.focus].kind
    b:onGbMove("e"); moved[2] = b.items[b.focus].kind
    b:onGbMove("s"); moved[3] = b.items[b.focus].kind
    b:onGbMove("n"); b:onGbMove("n"); moved[4] = b.items[b.focus].tab
    b:onGbMove("s"); b:onGbMove("e")
    check(E, moved[1] == "words" and moved[2] == "scramble" and moved[3] == "wordguess" and moved[4] ~= nil and GS.tab_at == 2,
        "the 5-way: along a row, down a row, up onto the tabs, and off the end of a row to the next tab")
    b:show(1)
    -- two games going: a crossword on a theme and a Five Letters guess; a third (the maze) only counted
    if FRIENDS then
        E.reply(200, { me = 1, games = {
            { kind = "wordtiles", invited = { 1 } },
            { kind = "wordtiles", players = { 1, 2 }, turn = 1 },
            { kind = "hangman", players = { 1, 2 }, turn = 1 },
            { kind = "challenge", invited = { 1 }, challenge = { game = "cross" } },
        } })
        check(E, b.invites and #b.keep == 0 and b.invites.y < b.tabs[1].y and b:cardOf("wordtiles").badge.text == "Invite + turn"
            and b:cardOf("hangman").badge.text == "Your turn" and b:cardOf("cross").badge.text == "Invite",
            "hub reply: invites with nothing started, both badges and a challenge")
    end
    local p = plugin()
    local B = require("gzreader_gameboard")
    local sp = B.categorySet("space", os.time())
    B.start(p, "cross", sp)
    sp.began = { cross = os.time() }
    local W5 = require("gzreader_wordguess")
    W5.state(p)
    W5.play(p, W5.words()[1])
    local mz = B.mazeSet(os.time())
    mz.began = { maze = os.time() }
    B.start(p, "maze", mz)
    -- and a finish, for the footer: a trophy won and a day played
    B.record(p, { kind = "mahjong", set = { title = "a test" } }, os.time())
    b:rebuild()
end, after = 4 })
shot("bt-3-keep-playing")
add({ fn = function(E)
    local b = E.board
    local ok_apart = apart(b.items)
    local kinds = {}
    for _i, k in ipairs(b.keep) do kinds[#kinds + 1] = k.kind end
    local label = b.labels[1]
    check(E, #b.keep == 2 and kinds[1] == "cross" and kinds[2] == "maze" and label and label.right.text:find("3 going", 1, true) and label.right.text:find("1 more", 1, true)
        and b.keep[1].y + b.keep[1].h <= b.tabs[1].y and ok_apart and #b.cards == #require("gzreader_gameboardscreen").inTab(1) and b.cards[#b.cards].y + b.cards[#b.cards].h <= b.foot.tro.y,
        "three games going: Keep playing shows two (" .. table.concat(kinds, ", ") .. ") and says 1 more; the cards still clear the footer")
    check(E, b.foot.tro.big.text == "1" or tonumber(b.foot.tro.big.text) >= 1, "Trophies counts the one just won: " .. b.foot.tro.big.text .. " · " .. b.foot.tro.latest.text)
    if FRIENDS then
        local inv = b.invites
        local gf = require("gzreader_gamefriends")
        local opened, show = false, gf.show
        gf.show = function() opened = true end
        if b.touch then
            b:onGbTap(nil, { pos = { x = b.dimen.x + inv.x + 10, y = b.dimen.y + inv.y + 10 } })
        else
            b:onGbMove("n"); b:onGbMove("n"); b:onGbPress()
        end
        gf.show = show
        b.focus = 1
        b:onGbMove("s")
        local down = b.items[b.focus] == inv
        b:onGbMove("s")
        check(E, down and b.items[b.focus].tab == 1, "down from Keep playing crosses invites to the selected tab")
        check(E, opened and inv.y >= b.keep[1].y + b.keep[1].h and inv.y + inv.h <= b.tabs[1].y, "invites between Keep playing and tabs open Friends")
        b:setNotices({ invites = {}, yours = {} })
        E.reply(200, { me = 1, games = { { kind = "wordtiles", invited = { 1 } } } })
        check(E, not b.invites and not b:cardOf("wordtiles").badge, "answered invites clear, old reply ignored")
    end
    -- the Keep playing card opens the game's menu, as its own card does
    local k = b.keep[1]
    if b.touch then b:onGbTap(nil, { pos = { x = b.dimen.x + k.x + 10, y = b.dimen.y + k.y + 10 } }) else k.run() end
end, after = 4 })
shot("bt-4-keep-playing-menu")
add({ fn = function(E)
    local b = E.board
    check(E, b.asking ~= nil, "a tap on a Keep playing card: the game's menu")
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w ~= b and (w.buttons or w.button_table or w.name == "game menu") then UIM():close(w) end
    end
    b.foot.tro.run()
end, after = 4 })
shot("bt-5-trophies-opened")
add({ fn = function(E)
    local top = UIM()._window_stack[#UIM()._window_stack].widget
    check(E, top ~= E.board, "a tap on the Trophies tile: the trophies' page")
    local f = io.open(E.out .. "/bt-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
