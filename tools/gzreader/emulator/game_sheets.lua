-- The game menu's sheet and the questions asked on it (gzreader_gamemenu.lua): a word game's menu with the
-- Challenge friends tile (its stopwatch), Theme… as a sheet of answers, A category… as two columns, and
-- Difficulty… with a line under each level and a tick on the one that holds.
--   GZ_EMU_MODEL=pw3|kt GZ_EMU_TREE=<tree>/koreader ./run.sh game_sheets.lua <out>
-- GZ_EMU_COLOUR=1: colour is switched on and each shot is also painted in colour (<name>-colour.png).
-- Checks in <out>/gs-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local checks = {}
local function check(E, ok, msg) checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg; E.say(checks[#checks]) end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local COLOUR = os.getenv("GZ_EMU_COLOUR") == "1"
local function top() return UIM()._window_stack[#UIM()._window_stack].widget end
local function shot(name)
    add({ shot = name })
    if COLOUR then
        add({ fn = function(E)
            local Blitbuffer = require("ffi/blitbuffer")
            local Screen = require("device").screen
            local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
            bb:fill(Blitbuffer.COLOR_WHITE)
            for _i, w in ipairs(UIM()._window_stack) do
                if w.widget.name == "game board" or w.widget.name == "game menu" then w.widget:paintTo(bb, 0, 0) end
            end
            bb:writePNG(E.out .. "/" .. name .. "-colour.png")
            bb:free()
        end, after = 1 })
    end
end
local function tapRow(sheet, text)
    for _i, p in ipairs(sheet.parts) do
        if p.kind == "choices" then
            for _j, r in ipairs(p.rows) do
                if r.text == text then
                    return sheet:onGmTap(nil, { pos = { x = sheet.dimen.x + sheet.sheet.x + r.x + 20, y = sheet.dimen.y + sheet.sheet.y + p.y + r.row * p.rh + 10 } })
                end
            end
        end
    end
end
local function choices(sheet)
    for _i, p in ipairs(sheet.parts or {}) do if p.kind == "choices" then return p end end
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
    -- (as on a Kindle joined to a hub: the Challenge friends tile; no hub is asked)
    require("gzreader_hubgames").available = function() return true end
    local p = plugin()
    local B = require("gzreader_gameboard")
    B.applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    local sp = B.categorySet("space", os.time())
    B.start(p, "cross", sp)
    sp.began = { cross = os.time() }
    local GS = require("gzreader_gameboardscreen")
    E.board = GS.show(p)
    E.menu = GS.cardMenu(p, "cross", E.board)
end, after = 5 })
shot("gs-1-menu")
add({ fn = function(E)
    local m = top()
    local tiles, theme, level = {}, nil, nil
    for _i, p in ipairs(m.parts or {}) do if p.kind == "tile" then tiles[#tiles + 1] = p.id end end
    for _i, r in ipairs(m.buttons or {}) do
        local t = tostring(r[1].text)
        if t:find("^Theme") then theme = r[1] end
        if t:find("^Difficulty") then level = r[1] end
    end
    E.level = level
    check(E, m.name == "game menu" and table.concat(tiles, " "):find("challenge", 1, true) ~= nil and theme and level,
        "a crossword's menu as a sheet: tiles " .. table.concat(tiles, ", ") .. "; Theme… and Difficulty… as small keys")
    theme.callback()
end, after = 4 })
shot("gs-2-theme")
add({ fn = function(E)
    local t = top()
    local c = choices(t)
    local names = {}
    for _i, r in ipairs(c and c.rows or {}) do names[#names + 1] = r.text end
    local off_note = false
    for _i, r in ipairs(c and c.rows or {}) do if r.off and r.note then off_note = true end end
    check(E, t.name == "game menu" and t.title == "Crossword" and c and c.cols == 1 and #c.rows >= 8 and names[1]:find("Again", 1, true)
        and t.sheet.y >= 0 and t.sheet.y + t.sheet.h <= t.dimen.h and off_note,
        "Theme…: the same sheet, \"" .. tostring(t.standing) .. "\", " .. #names .. " answers in one column; one that can't be chosen says why under its name")
    tapRow(t, "A category\u{2026}")
end, after = 4 })
shot("gs-3-categories")
add({ fn = function(E)
    local t = top()
    local c = choices(t)
    check(E, t.name == "game menu" and t.title == "A category" and c and #c.rows >= 8 and t.sheet.y + t.sheet.h <= t.dimen.h and (c.cols == 2 or c.rh * #c.rows <= t.dimen.h),
        "A category…: " .. (c and #c.rows or 0) .. " answers in " .. (c and c.cols or 0) .. " column(s), inside the screen")
    -- ✕ puts it away; a theme's question has nothing to go back to
    t:onGmTap(nil, { pos = { x = t.dimen.x + t.sheet.x + t.close_at.x + 10, y = t.dimen.y + t.sheet.y + t.close_at.y + 10 } })
    check(E, top() == E.board, "✕ puts the question away")
    E.level.callback()
end, after = 4 })
shot("gs-4-difficulty")
add({ fn = function(E)
    local t = top()
    local c = choices(t)
    local ticked, noted = nil, true
    for _i, r in ipairs(c and c.rows or {}) do
        if r.item.checked then ticked = r.text end
        if not r.note then noted = false end
    end
    check(E, t.name == "game menu" and t.title == "Crossword: how hard?" and c and #c.rows == 3 and ticked == "Normal" and noted and c.cols == 1,
        "Difficulty…: Easy, Normal and Hard, each with a line on what it means, a tick on " .. tostring(ticked))
    tapRow(t, "Hard")
end, after = 4 })
shot("gs-5-after-hard")
add({ fn = function(E)
    local t = top()
    local said
    for _i, r in ipairs(t.buttons or {}) do if tostring(r[1].text):find("^Difficulty") then said = r[1].text end end
    check(E, t.name == "game menu" and said == "Difficulty: Hard\u{2026}" and require("gzreader_gamelevel").of(plugin(), "cross") == "hard",
        "Hard chosen: back on the game's menu, which says " .. tostring(said))
    local f = io.open(E.out .. "/gs-checks.txt", "w"); f:write(table.concat(checks, "\n") .. "\n"); f:close()
end, after = 1 })
return s
