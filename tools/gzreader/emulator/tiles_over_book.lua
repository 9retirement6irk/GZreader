-- Your tiles while reading (gzreader_panelcustom.lua): House, Recipes, Calendar,
-- Catalog and Notes open full screen over the book, without the tab bar
-- (gzreader_tabs.lua's Tabs.frame), and closing one goes back to the page.
--   GZ_EMU_BOOK=<epub> GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh tiles_over_book.lua <out>
-- Checks go to <out>/tiles-over-book-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say(lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function rui() return require("apps/reader/readerui").instance end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local PAGES = { "house", "recipes", "calendar", "catalog", "notes" }

add({ fn = function()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    os.execute("mkdir -p /mnt/us/GZreader && cp " .. (os.getenv("GZ_EMU_BOOK") or "book.epub") .. " /mnt/us/GZreader/tiles.epub")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/tiles.epub")
end, after = 8 })
add({ fn = function(E)
    local p = rui().gzreader
    p.store.memos = { server = "https://memos.example.com", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    local N = require("gzreader_notes")
    N.syncOnOpen = function() end
    N.notes = { { name = "memos/1", content = "# Chapter 3 questions\nWhy does the captain turn back?", attachments = {},
        createTime = "2026-11-29T10:00:00Z", updateTime = "2026-11-29T10:00:00Z" } }
    N.from_cache = true
    local Custom = require("gzreader_panelcustom")
    G_reader_settings:delSetting("gzreader_panel_own")
    for _i, id in ipairs(PAGES) do
        for _j, c in ipairs(Custom.pageChoices()) do if c.page == id then Custom.add(c) end end
    end
    local labels = {}
    for _i, t in ipairs(Custom.tiles()) do labels[#labels + 1] = t.label end
    check(E, table.concat(labels, "|") == "House|Recipes|Calendar|Catalog|Notes", "while reading, every one of Your tiles is there (" .. table.concat(labels, "|") .. ")")
    E.tiles = Custom.tiles()
    E.i = 0
end, after = 2 })
for i = 1, #PAGES do
    add({ fn = function(E) E.i = i; E.tiles[i].run() end, after = 6 })
    add({ shot = "tile-" .. PAGES[i] })
    add({ fn = function(E)
        local w = top()
        local Screen = require("device").screen
        local full = w and w.dimen and w.dimen.h >= Screen:getHeight() - 2
        check(E, w ~= rui() and w._gz_navbar_tab_id ~= nil and w.name ~= nil and not w._zen_standalone_navbar_injected and full,
            E.tiles[i].label .. ": full screen over the book, no tab bar (" .. tostring(w and w.name) .. ", " .. tostring(w and w.dimen and w.dimen.h) .. ")")
        UIM():close(w)
    end, after = 3 })
    add({ fn = function(E) check(E, top() == rui(), E.tiles[i].label .. " closed: back to the book") end, after = 1 })
end
add({ fn = function(E)
    local f = io.open(E.out .. "/tiles-over-book-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
