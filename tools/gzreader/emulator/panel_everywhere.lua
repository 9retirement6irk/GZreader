-- The quick panel from every full-screen page (gzreader_panelgate.lua): opens GZreader's pages
-- one after another on a touch model, pulls down from the top of the screen with a real swipe,
-- and writes whether the quick panel opened to <out>/panel-everywhere.txt.
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh panel_everywhere.lua <out>
-- GZ_GATE_OFF=1: the same with the gate switched off (which pages open it by themselves).
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function UIM() return require("ui/uimanager") end
local function plugin() local fm = require("apps/filemanager/filemanager").instance; return fm and fm.gzreader end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function Panel() return require("gzreader_panel") end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    require("gzreader_touch").player = function() return true end
    if os.getenv("GZ_GATE_OFF") == "1" then require("gzreader_panelgate").off = true end
end, after = 5 })

local function board() return require("gzreader_gameboardscreen").show(plugin()) end
local function game(kind) return function() local b = board(); if b.continue then b:continue(kind) end end end
local PAGES = {
    { "Game board", board },
    { "Mahjong", game("mahjong") },
    { "Mancala", game("mancala") },
    { "Mosaic", game("mosaic") },
    { "Bingo", game("bingo") },
    { "Word Tiles", game("wordtiles") },
    { "Crossword", function() local B = require("gzreader_gameboard"); B.start(plugin(), "cross", B.categorySet("animals"))
        require("gzreader_puzzlescreen").show(plugin(), "cross", { set = B.playing(plugin(), "cross"), kinds = { "cross" } }) end },
    { "Trophies", function() require("gzreader_trophyscreen").show(plugin()) end },
    { "Leaderboard", function() require("gzreader_leaderboard").show(plugin()) end },
    { "Friends' cards", function() require("gzreader_gamefriendsscreen").show(plugin(), "friends") end },
    { "Daily paper", function() require("gzreader_dailyscreen").show(plugin()) end },
    { "Recipes", function() require("gzreader_recipes").show(plugin()) end },
    { "House", function() require("gzreader_house").show(plugin()) end },
    { "Tasks", function() require("gzreader_tasks").show() end },
    { "Music player", function() require("gzreader_musictab").player(plugin()) end },
    { "Podcasts", function() require("gzreader_podcasts").show(plugin()) end },
    { "Audiobook shelf", function() require("gzreader_audiobook").openShelf(plugin()) end },
    { "Sleep screen preview", function() require("gzreader_sleeppreview").show(function() end) end },
    { "Bookshelf preview", function() require("gzreader_shelfpreview").show(function() end) end },
    { "Easter egg", function() require("gzreader_easteregg").show() end },
    { "Journal", function() require("gzreader_journalscreen").show({ plugin = plugin() }) end },
    { "Note editor", function() require("gzreader_noteeditor").show({ memo = { content = "", visibility = "PRIVATE" }, on_save = function() end }) end },
    { "Drawing", function() require("gzreader_drawscreen").show({ plugin = plugin() }) end },
    { "Notes", function() require("gzreader_notes").show(plugin()) end },
    { "Calendar", function() require("gzreader_calendar").show(plugin()) end },
}

for _i, page in ipairs(PAGES) do
    add({ fn = function(E)
        E.base = #UIM()._window_stack
        local ok, err = pcall(page[2])
        E.open_err = not ok and tostring(err) or nil
    end, after = 4 })
    add({ fn = function(E)
        local w = top()
        E.page = #UIM()._window_stack > E.base and w or nil
        if not E.page then return end
        local W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
        E.finger({ { W * 0.5, 6 }, { W * 0.5, H * 0.2 }, { W * 0.5, H * 0.4 } }, 0.15)
    end, after = 3 })
    add({ fn = function(E)
        local what
        if not E.page then
            what = "skip  " .. page[1] .. ": didn't open here" .. (E.open_err and (" (" .. E.open_err:sub(1, 90) .. ")") or "")
        else
            local opened = Panel().open ~= nil
            what = (opened and "ok    " or "FAIL  ") .. page[1] .. " (" .. tostring(E.page.name or E.page.kind or "?")
                .. (E.page.covers_fullscreen and ", full screen" or ", not full screen") .. (rawget(E.page, "_gz_gate") and ", gate" or "") .. ")"
        end
        lines[#lines + 1] = what
        if Panel().open then UIM():close(Panel().open) end
        -- everything the page put up goes
        for i = #UIM()._window_stack, E.base + 1, -1 do
            local e = UIM()._window_stack[i]
            if e then pcall(function() UIM():close(e.widget) end) end
        end
        local f = io.open(E.out .. "/panel-everywhere.txt", "w"); f:write(table.concat(lines, "\n") .. "\n"); f:close()
    end, after = 2 })
end
return s
