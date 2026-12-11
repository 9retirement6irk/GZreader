-- A book's page with the books that go with it at its foot (More in series, By author, Similar):
-- the page is shown with made-up related books, so no server is needed. Any model.
--   GZ_EMU_MODEL=pw3 [GZ_RELATED_COVERS=<dir of *.jpg>] run.sh book_related.lua <out>
-- <out>/book-related.txt has ok / FAIL lines.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local function UIM() return require("ui/uimanager") end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local detail = { description = "<p>The fifth year at school, and nobody believes what happened at the end of the fourth. A long book about being fifteen, being right and not being listened to.</p><p>Made up for the emulator.</p>",
    categories = { "Fantasy", "Fiction", "Magic", "Young Adult" }, goodreadsRating = 4.5, goodreadsReviewCount = 3456789,
    publishedDate = "2015-12-08", language = "en", pageCount = 646, publisher = "Example House", seriesName = "The School Years", seriesNumber = 5 }
local function books(first, n, series)
    local t = {}
    local names = { "The Stone", "The Chamber", "The Prisoner", "The Goblet", "The Order", "The Prince", "The Hallows", "A Short Tale", "Another Story" }
    for i = 1, n do
        t[i] = { id = first + i, title = names[(first + i - 1) % #names + 1], authors = { "J. Example" }, seriesNumber = series and i or nil,
            primaryFileType = "EPUB", fileSizeKb = 900 }
    end
    return t
end

add({ fn = function(E)
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    -- covers for some of them (the rest show their title on grey)
    local Covers = require("gzreader_covers")
    local dir = os.getenv("GZ_RELATED_COVERS")
    if dir then
        local n = 0
        for f in require("libs/libkoreader-lfs").dir(dir) do
            if f:match("%.jpg$") and n < 12 then
                n = n + 1
                os.execute("cp '" .. dir .. "/" .. f .. "' '" .. Covers.path(9500 + n + (n > 6 and 14 or 0)) .. "'")
            end
        end
    end
    local BP = require("gzreader_bookpage")
    local Related = require("gzreader_related")
    local opened = {}
    E.opened = opened
    local browser = { plugin = { localPathFor = function(_p, id) return id == 9502 and "/x.epub" or nil end },
        onBook = function(_b, book) opened[#opened + 1] = book.id end }
    E.page = BP:new{ browser = browser, book = { id = 9505, title = "The Order of the Example", authors = { "J. Example" }, seriesName = "The School Years",
        seriesNumber = 5, primaryFileType = "EPUB", fileSizeKb = 3300 }, detail = detail }
    E.page.related = Related.sections({ series = books(9500, 7, true), author = books(9520, 8), similar = books(9540, 3) }, E.page.book)
    E.page:refresh()
    UIM():show(E.page)
end, after = 6 })
add({ shot = "1-more-in-series" })
add({ fn = function(E)
    local p = E.page
    check(#p.related == 3 and p.rel_tab == "series", "three sections, More in series first")
    local rows = p.layout
    local tabs, covers = rows[#rows - 1], rows[#rows]
    check(#tabs == 3 and #covers >= 2, "the 5-way has the names' row (" .. #tabs .. ") and the covers' row (" .. #covers .. ")")
    local c = covers[1]
    check(c.dimen and c.dimen.w > 0 and c.dimen.y + c.dimen.h <= require("device").screen:getHeight(), "the covers are on the screen")
    tabs[2].callback()
end, after = 5 })
add({ shot = "2-by-author" })
add({ fn = function(E)
    local p = E.page
    check(p.rel_tab == "author", "By author tapped")
    local covers = p.layout[#p.layout]
    local before = p.rel_page
    if #covers < 8 then covers[#covers].callback() end -- (›, where 8 books don't fit across)
    check(p.rel_page ~= before or #covers >= 8, "›: the next ones (or all 8 fit)")
end, after = 5 })
add({ shot = "3-by-author-next" })
add({ fn = function(E)
    local p = E.page
    p.layout[#p.layout - 1][3].callback()
end, after = 5 })
add({ shot = "4-similar" })
add({ fn = function(E)
    local p = E.page
    check(p.rel_tab == "similar" and #p.layout[#p.layout] == 3, "Similar: its three books")
    p.layout[#p.layout][1].callback()
    check(E.opened[1] == 9541, "a cover tapped: that book is opened")
    p.related = nil
    p:refresh()
end, after = 5 })
add({ shot = "5-none" })
add({ fn = function(E)
    check(#E.page.layout <= 3, "nothing from the server: no strip")
    local f = io.open(E.out .. "/book-related.txt", "wb")
    f:write(table.concat(lines, "\n") .. "\n"); f:close()
    for _i, l in ipairs(lines) do E.log[#E.log + 1] = l end
end, after = 2 })
return s
