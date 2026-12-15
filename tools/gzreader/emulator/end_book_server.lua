-- The end of a book with what's next from the book server (gzreader_endnext.lua): the test
-- suite's mock Grimmory on 127.0.0.1:18080 (`python3 ../tests/mock_grimmory.py 18080`), the
-- finished book (GZ_EB_LIB's persuasion.epub) taken as its book 6, the first of the series
-- "Saga / Part One" (5 and 7 follow, not on the Kindle). Shots: <out>/srv-current.png (ZenOS's
-- page), srv-board.png (the board's), srv-board-colour.png, srv-page.png (a server book tapped:
-- its page with Download); checks in <out>/end_book_server.txt.
--   GZ_EB_LIB=<dir> GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader EMU_TIMEOUT=500 run.sh end_book_server.lua <out>
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local LIB = os.getenv("GZ_EB_LIB") or "/tmp/eb/lib"
local function home() return G_reader_settings:readSetting("home_dir") or "/mnt/us/GZreader" end
local function reader() return require("apps/reader/readerui").instance end
local function closeNamed(name)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == name then UIM():close(w) end
    end
end

add({ fn = function()
    closeNamed("setup guide")
    closeNamed("QR code screen")
    os.execute("mkdir -p '" .. home() .. "' && cp " .. LIB .. "/*.epub '" .. home() .. "/'")
    -- (each book's record, as the library's lists make it: covers, authors)
    pcall(function()
        local BIM = require("bookinfomanager")
        for f in io.popen("ls '" .. home() .. "'/*.epub"):lines() do
            local ok, err = pcall(BIM.extractBookInfo, BIM, f, { max_cover_w = 400, max_cover_h = 600 })
            if not ok then lines[#lines + 1] = "info " .. f .. ": " .. tostring(err) end
        end
        require("common/db_bookinfo").invalidate()
    end)
end, after = 8 })
add({ fn = function()
    local p = require("apps/filemanager/filemanager").instance.gzreader
    lines[#lines + 1] = "info sign-in: " .. tostring(p.api:login("http://127.0.0.1:18080", "will", "hunter22"))
    p.store.downloads["6"] = { path = home() .. "/persuasion.epub", title = "Book 06" }
    p:save()
end, after = 3 })
-- two books read a little (Also reading)
for _i, name in ipairs({ "alice", "moby" }) do
    add({ fn = function() require("apps/reader/readerui"):showReader(home() .. "/" .. name .. ".epub") end, after = 14 })
    add({ fn = function() UIM():broadcastEvent(require("ui/event"):new("GotoPage", 4)) end, after = 3 })
    add({ fn = function() reader():onHome() end, after = 8 })
end
-- the book finished, with a highlight
add({ fn = function() require("apps/reader/readerui"):showReader(home() .. "/persuasion.epub") end, after = 14 })
add({ fn = function()
    local ui = reader()
    UIM():broadcastEvent(require("ui/event"):new("GotoPage", 3))
    pcall(function()
        local xp = ui.document:getXPointer()
        table.insert(ui.annotation.annotations, { drawer = "lighten", text = "You pierce my soul. I am half agony, half hope.",
            page = xp, pos0 = xp, pos1 = xp, datetime = os.date("%Y-%m-%d %H:%M:%S"), chapter = "Chapter 1" })
    end)
    UIM():broadcastEvent(require("ui/event"):new("GotoPage", ui.document:getPageCount()))
    ui.status:markBook(true)
end, after = 4 })
-- (the mock's book 6 isn't the demo file: GZreader offers to download it again; not asked here)
local function clearAbove()
    local st = UIM()._window_stack
    for i = #st, 1, -1 do
        local w = st[i].widget
        if w.name == "zen_end_book" then break end
        if w.ok_text or w.cancel_text then UIM():close(w) end
    end
end
local function show(board)
    add({ fn = clearAbove, after = 1 })
    add({ fn = function()
        closeNamed("zen_end_book")
        if board then G_reader_settings:makeTrue("gzreader_home_board") else G_reader_settings:makeFalse("gzreader_home_board") end
        local fm = require("apps/filemanager/filemanager").instance
        require("modules/reader/end_book").show(reader(), reader().zenos or (fm and fm.zenos))
    end, after = 6 })
end
show(false)
add({ fn = function()
    local w = top()
    check(w and w.name == "zen_end_book" and not w.gz_board, "Home in another view: ZenOS's end-of-book page as it was")
end, after = 1 })
add({ fn = function() end, after = 10 }) -- (the server's answer and its covers)
add({ fn = clearAbove, after = 2 })
add({ fn = function()
    local w = top()
    local okr, r = pcall(function() return w.data:getRecommendations() end)
    local series = okr and r.next_series or {}
    for file, a in pairs(require("gzreader_endnext").asked) do
        local parts = {}
        for k, l in pairs(a.lists or {}) do
            local ids = {}
            for _i, b in ipairs(type(l) == "table" and l or {}) do ids[#ids + 1] = tostring(b.id) end
            parts[#parts + 1] = k .. "=" .. (type(l) == "table" and table.concat(ids, ",") or tostring(l))
        end
        lines[#lines + 1] = "info asked " .. tostring(file):match("[^/]*$") .. " id " .. tostring(a.id) .. ": " .. table.concat(parts, " ")
    end
    check(series[1] == "gznext:5" and series[2] == "gznext:7", "the series from the server, from the book after this one: " .. table.concat(series, " "))
end, after = 1 })
add({ shot = "srv-current" })
add({ fn = function()
    local w = top()
    w.source = "next_series"
    w:rebuild()
end, after = 4 })
add({ shot = "srv-current-series" })
show(true)
add({ fn = function()
    local w = top()
    check(w and w.name == "zen_end_book" and w.gz_board ~= nil, "Home as the board: the end of the book drawn as the board")
    local ids = {}
    for _i, t in ipairs(w and w.gz_board and w.gz_board.things or {}) do ids[#ids + 1] = t.id end
    check(#ids >= 3, "its parts: " .. table.concat(ids, " "))
end, after = 1 })
add({ fn = clearAbove, after = 4 })
add({ shot = "srv-board" })
-- colour, as a colour Kindle has it
add({ fn = function(E)
    local Screen = require("device").screen
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    require("gzreader_colour").enabled = function() return true end
    require("device").hasColorScreen = function() return true end
    pcall(function() require("ffi/mupdf").color = true end)
    pcall(function() require("ffi/pic").color = true end)
    pcall(function() require("document/canvascontext"):setColorRenderingEnabled(true) end)
    -- (the library's covers made again, in colour now)
    pcall(function()
        local BIM = require("bookinfomanager")
        for f in io.popen("ls '" .. home() .. "'/*.epub"):lines() do
            pcall(BIM.deleteBookInfo, BIM, f)
            pcall(BIM.extractBookInfo, BIM, f, { max_cover_w = 400, max_cover_h = 600 })
        end
        require("common/db_bookinfo").invalidate()
    end)
end, after = 1 })
show(true)
add({ fn = function(E)
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen = require("device").screen
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function()
        for _i, w in ipairs(UIM()._window_stack) do w.widget:paintTo(bb, w.x or 0, w.y or 0) end
    end)
    check(ok, "drawn on a colour canvas" .. (ok and "" or (": " .. tostring(err))))
    bb:writePNG(E.out .. "/srv-board-colour.png")
    bb:free()
end, after = 2 })
add({ fn = function()
    clearAbove()
    top():openBook("gznext:5") -- (the page's own: a server book's page)
end, after = 6 })
add({ fn = function()
    local w = top()
    check(w and w.book and tostring(w.book.id) == "5", "a server book tapped: its page (Download)")
end, after = 6 })
add({ shot = "srv-page" })
add({ fn = function(E)
    local f = io.open(E.out .. "/end_book_server.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end, after = 1 })
return s
