-- GZreader's pages as quick panel tiles (gzreader_panelcustom.lua, kind "page"):
-- Settings → Quick panel → Your tiles → Add a GZreader page offers them; Notes,
-- Calendar, House and the daily paper added; the panel at Home shows them under
-- Your tiles with the tab bar's icons; a tap on Notes opens the Notes page, a tap
-- on the daily paper opens the paper. Then in a book: only the daily paper.
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader GZ_EMU_BOOK=<an epub> ./run.sh panel_pages.lua <out>
-- Checks in <out>/panel_pages-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function ownTiles()
    local p = require("gzreader_panel").open
    local out = {}
    for _i, pl in ipairs(p and p.placed or {}) do
        local t = pl.tile.gz_tile
        if t and type(t.id) == "string" and t.id:match("^own") then out[#out + 1] = pl.tile end
    end
    return out
end
local function tap(tile) tile.callback() end

add({ fn = function()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function(E)
    local Custom = require("gzreader_panelcustom")
    local offered = {}
    for _i, c in ipairs(Custom.pageChoices()) do offered[#offered + 1] = c.label end
    E.offered = table.concat(offered, ", ")
    for _i, id in ipairs({ "notes", "calendar", "house", "paper" }) do
        for _j, c in ipairs(Custom.pageChoices()) do if c.page == id then Custom.add(c) end end
    end
    require("gzreader_panel").show(plugin())
end, after = 4 })
add({ shot = "panel-pages-1-home" })
add({ fn = function(E)
    local Custom = require("gzreader_panelcustom")
    local labels, icons = {}, true
    for _i, t in ipairs(ownTiles()) do
        labels[#labels + 1] = t.label
        local f = io.open(tostring(t.icon), "r")
        if f then f:close() else icons = false end
    end
    check(E, E.offered:find("Catalog", 1, true) and E.offered:find("Recipes", 1, true) and E.offered:find("Daily paper", 1, true),
        "Add a GZreader page offers: " .. E.offered)
    check(E, table.concat(labels, ",") == "Notes,Calendar,House,Daily paper" and icons and #Custom.own() == 4,
        "the panel at Home: Notes, Calendar, House, Daily paper under Your tiles, each with its tab's icon (" .. table.concat(labels, ",") .. ")")
    tap(ownTiles()[1])
end, after = 6 })
add({ shot = "panel-pages-2-notes" })
add({ fn = function(E)
    local w = top()
    check(E, w and w._gz_navbar_tab_id == "ct_notes", "a tap on Notes: the Notes page (" .. tostring(w and (w._gz_navbar_tab_id or w.name)) .. ")")
    require("gzreader_tabs").goHome()
end, after = 6 })
add({ fn = function()
    local Daily = require("gzreader_daily")
    Daily.fetch = function() return nil, "offline" end
    -- (the paper on: off, its tile says where to turn it on)
    Daily.store(plugin()).enabled = true
    require("gzreader_panel").show(plugin())
end, after = 4 })
add({ fn = function(E)
    local tiles = ownTiles()
    tap(tiles[#tiles])
end, after = 6 })
add({ shot = "panel-pages-3-paper" })
add({ fn = function(E)
    local Paper = require("gzreader_dailyscreen")
    check(E, Paper.instance ~= nil and top() == Paper.instance, "a tap on Daily paper: the paper")
    require("gzreader_tabs").goHome()
    local book = os.getenv("GZ_EMU_BOOK")
    if book and book ~= "" then
        require("apps/reader/readerui"):showReader(book)
    end
end, after = 10 })
add({ fn = function(E)
    local book = os.getenv("GZ_EMU_BOOK")
    if book and book ~= "" then
        local rd = require("apps/reader/readerui").instance
        require("gzreader_panel").show(rd and rd.gzreader or plugin())
    end
end, after = 4 })
add({ shot = "panel-pages-4-book" })
add({ fn = function(E)
    local book = os.getenv("GZ_EMU_BOOK")
    if book and book ~= "" then
        local labels = {}
        for _i, t in ipairs(ownTiles()) do labels[#labels + 1] = t.label end
        check(E, table.concat(labels, ",") == "Daily paper", "in a book: only the daily paper of them (" .. table.concat(labels, ",") .. ")")
    end
    local f = io.open(E.out .. "/panel_pages-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
