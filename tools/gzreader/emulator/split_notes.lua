-- Notes beside the book (gzreader_splitnotes.lua, the quick panel's Notes tile in a book):
-- on a big screen the book keeps its half and your notes are listed in the
-- other; a note with words opens there to read, ‹ Notes goes back; a swipe
-- on the book turns its page with the list open; ✕ gives the book the whole
-- screen again. The quick panel in a book: New note and Notes; Quick note
-- among your tiles.
--   GZ_EMU_BOOK=<epub> GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader run.sh split_notes.lua <out>
-- Checks go to <out>/split-notes-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say(lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function plugin() local r = require("apps/reader/readerui").instance; return r and r.gzreader end
local function rui() return require("apps/reader/readerui").instance end
local function SN() return require("gzreader_splitnotes") end

add({ fn = function()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    os.execute("mkdir -p /mnt/us/GZreader && cp " .. (os.getenv("GZ_EMU_BOOK") or "book.epub") .. " /mnt/us/GZreader/split.epub")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/split.epub")
end, after = 8 })
add({ fn = function()
    local p = plugin()
    p.store.memos = { server = "https://memos.example.com", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    rui():handleEvent(require("ui/event"):new("GotoViewRel", 2))
    -- (notes as the Notes tab keeps them)
    require("gzreader_notes").notes = {
        { name = "memos/1", content = "# Chapter 3 questions\nWhy does the captain turn back?\n- [ ] look up the old map\n- [x] the brother's letter", attachments = {} },
        { name = "memos/2", content = "Characters\nMara, the cartographer\nTobin, her brother", attachments = {} },
        { name = "memos/3", content = "# Words to look up\nfathom, bight, leeward", attachments = {} },
    }
end, after = 3 })
add({ fn = function(E)
    local Panel = require("gzreader_panel")
    local book = {}
    for _i, t in ipairs(Panel.bookTiles(plugin(), rui())) do book[#book + 1] = t.label end
    local labels = table.concat(book, "|")
    check(E, labels:find("New note|Notes", 1, true) ~= nil and not labels:find("Quick note", 1, true),
        "the panel in a book: New note and Notes, side by side; Quick note isn't in the book's group (" .. labels .. ")")
    local Custom = require("gzreader_panelcustom")
    Custom.seed(plugin())
    local own = {}
    for _i, t in ipairs(Custom.tiles()) do own[#own + 1] = t.label end
    check(E, table.concat(own, "|"):find("Quick note", 1, true) ~= nil, "…Quick note among your tiles, in a book too (" .. table.concat(own, "|") .. ")")
    E.page_before = rui().view.state.page
    require("gzreader_splitview").notes(plugin())
end, after = 5 })
add({ shot = "split-notes-1-list" })
add({ fn = function(E)
    local pane = SN().current
    local menu = pane and pane[1]
    local split = require("gzreader_splitview").active
    check(E, pane ~= nil and split ~= nil and menu and #menu.item_table == 3 and menu.item_table[1].text == "Chapter 3 questions",
        "Notes: the book in its half, your notes listed in the other (" .. tostring(menu and #menu.item_table) .. ")")
    -- a swipe on the book's half: its page turns, the list stays
    local b = split.book
    local ges = { ges = "swipe", direction = "west", pos = { x = b.x + math.floor(b.w * 0.7), y = b.y + math.floor(b.h / 2) }, distance = 300, time = 0 }
    pane:handleEvent(require("ui/event"):new("Gesture", ges))
end, after = 3 })
add({ fn = function(E)
    check(E, rui().view.state.page ~= E.page_before and SN().current ~= nil, "a swipe on the book turns its page; the list stays (page " .. tostring(E.page_before) .. " → " .. tostring(rui().view.state.page) .. ")")
    SN().current[1].item_table[1].callback()
end, after = 3 })
add({ shot = "split-notes-2-note" })
add({ fn = function(E)
    local pane = SN().current
    check(E, pane ~= nil and pane[1] and pane[1][1] and pane[1][1][1] and pane[1][1][1].title == "Chapter 3 questions",
        "a note with words: opened there to read, the book still beside it")
    -- ‹ Notes
    local bt = pane[1][1][3]
    local back = bt and bt.buttons_layout and bt.buttons_layout[1] and bt.buttons_layout[1][1]
    if back then back.callback() end
end, after = 3 })
add({ fn = function(E)
    local pane = SN().current
    check(E, pane and pane[1] and pane[1].item_table and #pane[1].item_table == 3, "‹ Notes: the list again")
    pane[1].close_callback()
end, after = 3 })
add({ shot = "split-notes-3-closed" })
add({ fn = function(E)
    check(E, require("gzreader_splitview").active == nil and SN().current == nil, "✕: the list closed, the book has the whole screen again")
    local f = io.open(E.out .. "/split-notes-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
