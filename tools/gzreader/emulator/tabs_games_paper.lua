-- The Games and Paper tabs (gzreader_tabs.lua offered / offer): on a tab bar
-- saved before they existed the tabs are listed (off); turned on, they're in
-- Home's tab bar; a tap on Games shows the game board in a tab view (ZenOS's
-- status row above, the tab bar under it, no close button), taps land where
-- it's drawn, a game opens over it and comes back; the Paper tab with the
-- paper off asks whether to turn it on, and Turn on shows the paper the same
-- way; the full-screen paper (Home's shelf) keeps its close button.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh tabs_games_paper.lua <out>
-- Checks in <out>/tabs-games-paper-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local TOUCH = os.getenv("GZ_EMU_MODEL") ~= "k3" and os.getenv("GZ_EMU_MODEL") ~= "kt" and os.getenv("GZ_EMU_MODEL") ~= nil
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function zen() return require("gzreader_tabs").zen() end
local function order()
    local nb, t = zen().config.navbar, {}
    for _i, id in ipairs(nb.tab_order) do t[#t + 1] = id .. (nb.show_tabs[id] == true and "+" or "-") end
    return table.concat(t, " ")
end
local function without(list, drop, key)
    for i = #list, 1, -1 do
        local v = key and type(list[i]) == "table" and list[i][key] or list[i]
        if drop[v] then table.remove(list, i) end
    end
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    local Tabs = require("gzreader_tabs")
    local nb = zen().config.navbar
    E.say("tabs at start: " .. order())
    check(E, nb.show_tabs.ct_games == false and nb.show_tabs.ct_paper == false, "a new setup lists Games and Paper, off")
    -- a tab bar saved before the tabs existed
    local drop = { ct_games = true, ct_paper = true, ct_podcasts = true }
    without(nb.tab_order, drop); without(nb.custom_tabs, drop, "id")
    nb.show_tabs.ct_games, nb.show_tabs.ct_paper, nb.show_tabs.ct_podcasts = nil, nil, nil
    local before = order()
    local added = Tabs.offer()
    local want = #Tabs.offered()
    check(E, added == want and nb.show_tabs.ct_games == false and nb.show_tabs.ct_paper == false and order():find(before, 1, true) == 1,
        "an older tab bar: the tabs are listed, off, after what was there (" .. added .. " added: " .. order() .. ")")
    check(E, Tabs.offer() == 0, "… and not added twice")
    -- on, as Settings' switches turn them on (room made in the bar first: it holds seven)
    local on = 0
    for _id, v in pairs(nb.show_tabs) do if v == true then on = on + 1 end end
    if on > Tabs.MAX_SHOWN - 2 then
        for _i, id in ipairs({ "ct_calendar", "ct_notes", "continue", "favorites" }) do
            if on > Tabs.MAX_SHOWN - 2 and nb.show_tabs[id] == true then nb.show_tabs[id] = false; on = on - 1 end
        end
    end
    local offered = Tabs.offered()
    local g, p = Tabs.setShown(Tabs.GAMES_ID, true, offered[1]), Tabs.setShown(Tabs.PAPER_ID, true, offered[2])
    check(E, g and p and Tabs.shown("ct_games") and Tabs.shown("ct_paper"), "Games and Paper turned on (" .. order() .. ")")
    -- the paper off, to see the tab ask
    require("gzreader_daily").store(plugin()).enabled = false
end, after = 6 })
add({ shot = "tabs-1-home-bar" })
add({ fn = function(E)
    -- the tab's tap, as the tab bar runs an action tab
    local tab
    for _i, t in ipairs(zen().config.navbar.custom_tabs) do if t.id == "ct_games" then tab = t end end
    require("dispatcher"):execute(tab.action)
end, after = 6 })
add({ fn = function(E)
    local Board = require("gzreader_gameboardscreen")
    local b, m = Board.instance, top()
    E.board, E.host = b, m
    local sh = require("device").screen:getHeight()
    check(E, b ~= nil and not b.closed and m and m._gz_host and m._gz_navbar_tab_id == "ct_games" and b.host == m,
        "the Games tab: the game board is in a tab view")
    check(E, b and b.close == nil and b.dimen.h < sh and b.dimen.y > 0 and b.dimen.y + b.dimen.h < sh,
        "… no close button; under the status row, over the tab bar (" .. (b and (b.dimen.y .. "+" .. b.dimen.h .. " of " .. sh) or "?") .. ")")
    check(E, m and m._zen_standalone_navbar_injected == true, "… the tab bar is on it")
end, after = 1 })
add({ shot = "tabs-2-games-tab" })
if TOUCH then
    add({ fn = function(E)
        -- a tap on the board's second tab (Puzzles), where it's drawn
        local b = E.board
        for _i, t in ipairs(b.items) do
            if t.tab == 2 then E.tap({ b.dimen.x + t.x + t.w / 2, b.dimen.y + t.y + t.h / 2 }) end
        end
    end, after = 4 })
    add({ fn = function(E)
        check(E, require("gzreader_gameboardscreen").tab_at == 2 and top() == E.host, "a tap inside lands where it's drawn: the board's Puzzles tab")
    end, after = 1 })
    add({ shot = "tabs-3-games-puzzles" })
    add({ fn = function(E)
        -- a game's menu opens over it, and closing it comes back to the tab
        E.board:play("maze")
    end, after = 6 })
    add({ fn = function(E)
        local g = top()
        check(E, g ~= E.host and g ~= nil, "a game's menu opens over the tab")
        if g and g ~= E.host then if g.onClose then g:onClose() else UIM():close(g) end end
    end, after = 5 })
    add({ fn = function(E)
        while top() ~= E.host and #UIM()._window_stack > 2 do UIM():close(top()) end
        check(E, top() == E.host and not E.board.closed, "… and closing it comes back to the Games tab")
    end, after = 2 })
end
if not TOUCH then
    -- keys: the 5-way moves the board's mark inside the tab view
    add({ fn = function(E) E.was_focus = E.board.focus end, after = 1 })
    add({ key = "Right", after = 3 })
    add({ key = "Down", after = 3 })
    add({ fn = function(E)
        check(E, E.board.focus ~= E.was_focus and top() == E.host and not E.board.closed, "keys: the 5-way moves the board's mark in the tab (" .. tostring(E.was_focus) .. " → " .. tostring(E.board.focus) .. ")")
    end, after = 1 })
    add({ shot = "tabs-3-games-keys" })
end
add({ fn = function(E)
    -- the Paper tab's tap, from the Games tab (the paper is off)
    local tab
    for _i, t in ipairs(zen().config.navbar.custom_tabs) do if t.id == "ct_paper" then tab = t end end
    require("dispatcher"):execute(tab.action)
end, after = 5 })
add({ fn = function(E)
    local w = top()
    E.ask = w
    check(E, w and type(w.ok_callback) == "function" and tostring(w.text):find("Turn it on?", 1, true) ~= nil,
        "the Paper tab, paper off: asks whether to turn it on")
end, after = 1 })
add({ shot = "tabs-4-paper-asks" })
add({ fn = function(E)
    local w = E.ask
    if w and w.ok_callback then UIM():close(w); w.ok_callback() end
end, after = 8 })
add({ fn = function(E)
    local Paper = require("gzreader_dailyscreen")
    local p, m = Paper.instance, top()
    local sh = require("device").screen:getHeight()
    check(E, require("gzreader_daily").enabled(plugin()) and p ~= nil and not p.closed and m and m._gz_host and m._gz_navbar_tab_id == "ct_paper" and p.host == m,
        "Turn on: the paper is on, in its tab view")
    check(E, p and p.close == nil and p.dimen.y > 0 and p.dimen.y + p.dimen.h < sh, "… no close button; under the status row, over the tab bar")
    check(E, E.board.closed == true and require("gzreader_gameboardscreen").instance == nil, "… and the Games tab closed under it (one tab view at a time)")
    local n = 0
    for _i, w in ipairs(UIM()._window_stack) do if w.widget._gz_host then n = n + 1 end end
    check(E, n == 1, "… one tab view on the screen (" .. n .. ")")
end, after = 1 })
add({ shot = "tabs-5-paper-tab" })
add({ fn = function(E)
    -- the quick panel's tile and Home's shelf still open the full-screen paper, with its close button
    UIM():close(top())
end, after = 4 })
add({ fn = function(E)
    local Paper = require("gzreader_dailyscreen")
    check(E, Paper.instance == nil, "the tab view closed: the paper with it")
    local p = Paper.show(plugin())
    E.full = p
end, after = 5 })
add({ fn = function(E)
    local p = E.full
    check(E, p and top() == p and not p.host and p.dimen.y == 0 and (not TOUCH or p.close ~= nil), "from Home's shelf: the full-screen paper, with its close button")
end, after = 1 })
add({ shot = "tabs-6-paper-full" })
add({ fn = function(E)
    local f = io.open(E.out .. "/tabs-games-paper-checks.txt", "w")
    f:write(table.concat(checks, "\n"), "\n")
    f:close()
end, after = 1 })
return s
