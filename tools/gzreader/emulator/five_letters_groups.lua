-- Five Letters and Groups of Four on the game board (gzreader_wordguess.lua, gzreader_groups.lua and their
-- screens): the board's second page with their cards; Five Letters: two guesses marked, the word
-- typed and won; Groups of Four: a group found, "one away", all four.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh five_letters_groups.lua <out>
-- Checks in <out>/ng-checks.txt.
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
    require("gzreader_gameboardscreen").tab_at = 1
    E.board = require("gzreader_gameboardscreen").show(plugin())
end, after = 5 })
add({ shot = "ng-1-board" })
add({ fn = function(E)
    local b = E.board
    local inside, named = true, true
    for _i, c in ipairs(b.cards) do
        if c.x < 0 or c.x + c.w > b.dimen.w or c.h < 60 then inside = false end
        if c.name:getSize().w > c.w then named = false end
    end
    check(E, #b.cards == #require("gzreader_gameboardscreen").inTab(1) and inside and named and b.cards[6].kind == "wordguess" and b.cards[7].kind == "groups", "the board's Words tab: Five Letters and Groups of Four among its games, every name fits (a card " .. b.cards[1].h .. " high)")
    E.page = require("gzreader_wordguessscreen").show(plugin(), {})
end, after = 4 })
add({ fn = function(E)
    local h = E.page
    local G = require("gzreader_wordguess")
    local k = select(2, G.state(plugin()))
    local function type_(word)
        for ch in word:gmatch(".") do
            if h.keys then h:onWgKey(ch) else
                local t = h.L.keys[ch]
                h:onWgTap(nil, { pos = { x = h.dimen.x + t.x + 4, y = h.dimen.y + t.y + 4 } })
            end
        end
    end
    E.type_ = type_
    local list = G.words()
    local tries = {}
    for _i, w in ipairs(list) do
        local m = G.marks(k.answer, w)
        if w ~= k.answer and m:find("g", 1, true) and m:find("y", 1, true) and m:find(".", 1, true) and #tries < 2 then tries[#tries + 1] = w end
    end
    for _i, w in ipairs(tries) do type_(w .. ">") end
    type_(k.answer:sub(1, 3))
    check(E, h.L.fits and #k.guesses == #tries and h.typed == k.answer:sub(1, 3), "Five Letters: it fits; " .. #tries .. " guesses marked, three letters typed")
end, after = 3 })
add({ shot = "ng-2-five" })
add({ fn = function(E)
    local G = require("gzreader_wordguess")
    local k = select(2, G.state(plugin()))
    E.type_(k.answer:sub(4, 5) .. ">")
    check(E, k.over and k.won and E.page.note:find("You win", 1, true) ~= nil, "the word: " .. E.page.note)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "ng-3-five-won" })
add({ fn = function(E)
    E.page:onWgClose()
end, after = 3 })
add({ fn = function(E)
    E.page = require("gzreader_groupsscreen").show(plugin(), {})
end, after = 3 })
add({ fn = function(E)
    local h = E.page
    local Q = require("gzreader_groups")
    local k = select(2, Q.state(plugin()))
    local function pick(word)
        for i, w in ipairs(h.words) do
            if w == word then
                if h.keys then h.focus = { zone = "words", i = i, b = 1 }; h:onGrPress()
                else local t = h.L.cells[i]; h:onGrTap(nil, { pos = { x = h.dimen.x + t.x + 4, y = h.dimen.y + t.y + 4 } }) end
            end
        end
    end
    E.pick = pick
    for _i, w in ipairs(k.groups[1].words) do pick(w) end
    h:button("submit")
    local g2, g3 = k.groups[2].words, k.groups[3].words
    pick(g2[1]); pick(g2[2]); pick(g2[3]); pick(g3[1])
    h:button("submit")
    check(E, h.L.fits and #k.found == 1 and k.mistakes == 1 and h.note:find("one away", 1, true) ~= nil and #h.words == 12, "Groups of Four: a group found, then three and one: " .. h.note)
end, after = 3 })
add({ shot = "ng-4-groups" })
add({ fn = function(E)
    local h = E.page
    local Q = require("gzreader_groups")
    local k = select(2, Q.state(plugin()))
    h:button("clear")
    for gi = 2, 4 do for _i, w in ipairs(k.groups[gi].words) do E.pick(w) end; h:button("submit") end
    check(E, k.over and k.won and h.note:find("You win", 1, true) ~= nil, "all four: " .. h.note)
end, after = 3 })
add({ fn = function() closeAwards() end, after = 2 })
add({ shot = "ng-5-groups-won" })
add({ fn = function(E)
    local f = io.open(E.out .. "/ng-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
