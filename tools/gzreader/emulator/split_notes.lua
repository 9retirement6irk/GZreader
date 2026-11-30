-- The Notes tab beside the book (gzreader_splitview.lua's Split.notes,
-- gzreader_notespane.lua): Notes, one of Your tiles, while reading on a big
-- screen. The book keeps its half; the Notes tab (the board) is in the other;
-- a note opens there, its editor too, and a new drawing; a swipe on the book
-- turns its page; closing the board gives the book the whole screen.
--   GZ_EMU_BOOK=<epub> GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader run.sh split_notes.lua <out>
-- Checks go to <out>/split-notes-checks.txt.
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(E, ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what; E.say(lines[#lines]) end
local function UIM() return require("ui/uimanager") end
local function plugin() local r = require("apps/reader/readerui").instance; return r and r.gzreader end
local function rui() return require("apps/reader/readerui").instance end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function NP() return require("gzreader_notespane") end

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
    -- (notes as the Notes tab keeps them; no Memos to reach here)
    local N = require("gzreader_notes")
    N.syncOnOpen = function() end
    N.notes = {
        { name = "memos/1", content = "# Chapter 3 questions\nWhy does the captain turn back?\n- [ ] look up the old map\n- [x] the brother's letter", attachments = {}, createTime = "2026-11-29T10:00:00Z", updateTime = "2026-11-29T10:00:00Z" },
        { name = "memos/2", content = "Characters\nMara, the cartographer\nTobin, her brother", attachments = {}, createTime = "2026-11-28T10:00:00Z", updateTime = "2026-11-28T10:00:00Z" },
        { name = "memos/3", content = "# Words to look up\nfathom, bight, leeward", attachments = {}, createTime = "2026-11-27T10:00:00Z", updateTime = "2026-11-27T10:00:00Z" },
    }
    N.from_cache = true
end, after = 3 })
add({ fn = function(E)
    local Panel = require("gzreader_panel")
    local book = {}
    for _i, t in ipairs(Panel.bookTiles(plugin(), rui())) do book[#book + 1] = t.label end
    local labels = table.concat(book, "|")
    check(E, not labels:find("New note", 1, true) and not labels:find("Notes", 1, true) and not labels:find("Quick note", 1, true),
        "the book's group: no New note, Notes or Quick note there (" .. labels .. ")")
    local Custom = require("gzreader_panelcustom")
    Custom.seed(plugin())
    local own, notes_tile = {}, nil
    for _i, t in ipairs(Custom.tiles()) do own[#own + 1] = t.label; if t.label == "Notes" then notes_tile = t end end
    check(E, table.concat(own, "|") == "Notes|Quick note", "Your tiles while reading: Notes and Quick note, side by side (" .. table.concat(own, "|") .. ")")
    E.page_before = rui().view.state.page
    notes_tile.run()
end, after = 6 })
add({ shot = "split-notes-1-board" })
add({ fn = function(E)
    local N = require("gzreader_notes")
    local board = N.board
    local split = require("gzreader_splitview").active
    check(E, board ~= nil and split ~= nil and split.notes and NP().active() and board.dimen.w == split.pane.w and board.dimen.y >= split.pane.y - 1,
        "Notes while reading: the Notes tab in the notes' part, the book in the other (" .. tostring(board and board.dimen.w) .. "x" .. tostring(board and board.dimen.h) .. " at " .. tostring(board and board.dimen.y) .. ")")
    local b = split.book
    local ges = { ges = "swipe", direction = "west", pos = { x = b.x + math.floor(b.w * 0.7), y = b.y + math.floor(b.h / 2) }, distance = 300, time = 0 }
    board:handleEvent(require("ui/event"):new("Gesture", ges))
end, after = 3 })
add({ fn = function(E)
    check(E, rui().view.state.page ~= E.page_before and require("gzreader_notes").board ~= nil,
        "a swipe on the book turns its page; the Notes tab stays (page " .. tostring(E.page_before) .. " → " .. tostring(rui().view.state.page) .. ")")
    require("gzreader_notes").showNote(plugin(), require("gzreader_notes").notes[1])
end, after = 4 })
add({ shot = "split-notes-2-note" })
add({ fn = function(E)
    local v = top()
    local split = require("gzreader_splitview").active
    check(E, v and v.memo and v.dimen.w == split.pane.w and v.dimen.h == split.pane.h and v.dimen.y >= split.pane.y - 1,
        "a note opens in the notes' part, the book still beside it")
    UIM():close(v)
    require("gzreader_notes").edit(plugin(), nil, nil)
end, after = 4 })
add({ shot = "split-notes-3-new" })
add({ fn = function(E)
    local e = top()
    local split = require("gzreader_splitview").active
    check(E, e and e.dimen and e.dimen.w == split.pane.w and e.dimen.y >= split.pane.y - 1, "a new note's editor in the notes' part too")
    UIM():close(e)
    require("gzreader_notes").edit(plugin(), nil, { draw = true })
end, after = 5 })
add({ shot = "split-notes-4-drawing" })
add({ fn = function(E)
    local d
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == "gz_drawscreen" then d = w.widget end end
    local split = require("gzreader_splitview").active
    check(E, d and d.pane and d.pane.y == split.pane.y, "Draw: the drawing opens in the notes' part")
    if d then UIM():close(d) end
end, after = 4 })
add({ fn = function(E)
    -- (the drawing's editor, left without a drawing, closes itself)
    check(E, require("gzreader_splitview").active ~= nil and require("gzreader_notes").board ~= nil, "the drawing closed: the Notes tab still beside the book")
    UIM():close(require("gzreader_notes").board)
end, after = 4 })
add({ shot = "split-notes-5-closed" })
add({ fn = function(E)
    check(E, require("gzreader_splitview").active == nil and not NP().active(), "the Notes tab closed: the book has the whole screen again")
    local f = io.open(E.out .. "/split-notes-checks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
