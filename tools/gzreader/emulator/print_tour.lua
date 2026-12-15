-- Printing (gzreader_print.lua) with the real KOReader: a book's pages drawn
-- and sent, a PDF's page drawn for the paper, a note laid out, the test page.
-- Needs tools/gzreader/emulator/demo/mock_printer.py on GZ_EMU_PRINTER (default
-- 127.0.0.1:18631), GZ_EMU_BOOK (an EPUB) and GZ_EMU_PDF (a PDF). What the
-- printer got is checked from outside: GET /__jobs. Writes <out>/print_tour.txt.
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function reader() return require("apps/reader/readerui").instance end
local function plugin()
    local r = reader()
    if r and r.gzreader then return r.gzreader end
    local fm = require("apps/filemanager/filemanager").instance
    return fm and fm.gzreader
end
local PRINTER = os.getenv("GZ_EMU_PRINTER") or "127.0.0.1:18631"
local results = {}
local function printed(name) return function(res) results[name] = res end end
-- (run fn(Print) with the job's result kept under `name`; Print.start put back whatever happens)
local function printing(name, fn)
    local Print = require("gzreader_print")
    local start = Print.start
    Print.start = function(pl, spec) spec.on_done = printed(name); return start(pl, spec) end
    local ok, err = pcall(fn, Print)
    Print.start = start
    if not ok then results[name] = { ok = false, err = "tour: " .. tostring(err) } end
end
local function closeMessages()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.text and not w.buttons and w.timeout ~= 0 and w.dismiss_callback == nil and w.icon then UIM():close(w) end
    end
end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
end, after = 6 })
add({ fn = function()
    local Print = require("gzreader_print")
    local p = plugin()
    Print.store(p).address = PRINTER
    Print.store(p).name = "Mock Printer"
    check(Print.hasPrinter(p), "a printer's address is kept")
    local items = Print.settingsItems(p)
    check(#items >= 4 and items[1].text_func() == "Printer: Mock Printer" and items[2].text_func() == "Paper: Letter",
        "Settings → General → Printing: the printer, the paper (" .. tostring(items[1].text_func()) .. ", " .. tostring(items[2].text_func()) .. ")")
end, after = 1 })
-- the test page (MuPDF's HTML, the JPEG, the PDF, the printer)
add({ fn = function()
    printing("test", function(Print) Print.testPage(plugin()) end)
end, after = 3 })
add({ shot = "print-1-working" })
add({ wait_for = function() return results.test ~= nil end, timeout = 90 })
add({ shot = "print-2-test-page" })
add({ fn = function()
    local r = results.test or {}
    check(r.ok == true and r.pages == 1 and r.format == "pdf" and r.state == "completed",
        "the test page: one page, sent as a PDF, the printer says completed (" .. tostring(r.err or r.state) .. ")")
    closeMessages()
end, after = 1 })
-- a note: text over two pages
add({ fn = function()
    local para = string.rep("The quick brown fox jumps over the lazy dog, and the dog doesn't mind at all. ", 9)
    local body = { "# Packing list", "", "- [x] Tent", "- [ ] Stove **and gas**", "- Map", "", "1. First", "2. Second", "", "```", "code line", "```", "" }
    for i = 1, 14 do body[#body + 1] = para .. i; body[#body + 1] = "" end
    body[#body + 1] = "#camping"
    printing("note", function(Print) Print.note(plugin(), { content = table.concat(body, "\n"), displayTime = "2026-12-14T10:00:00Z", attachments = {} }) end)
end, after = 2 })
add({ wait_for = function() return results.note ~= nil end, timeout = 120 })
add({ fn = function()
    local r = results.note or {}
    check(r.ok == true and (r.pages or 0) >= 2 and r.jobs == 1, "a long note: " .. tostring(r.pages) .. " pages in one job (" .. tostring(r.err or r.state) .. ")")
    closeMessages()
end, after = 1 })
-- a book (EPUB): two pages as the reader lays them out
add({ fn = function()
    os.execute("mkdir -p /mnt/us/GZreader && cp " .. (os.getenv("GZ_EMU_BOOK") or "book.epub") .. " /mnt/us/GZreader/print.epub")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/print.epub")
end, after = 14 })
add({ fn = function()
    local Print = require("gzreader_print")
    local ui = reader()
    local total, cur = Print.bookPages(ui)
    check(total >= 2 and cur >= 1, "the open book: " .. tostring(total) .. " pages, on " .. tostring(cur))
    local tile = Print.tile(plugin(), ui)
    check(tile and tile.id == "print" and tile.label == "Print", "the quick panel has a Print tile in a book")
    local d = Print.bookDialog(plugin(), ui)
    check(d and d.buttons and d.buttons[1][1].text == "\u{2713} This page (" .. cur .. ")" and d.buttons[1][2].text == "Pages…"
        and d.buttons[2][1].text:find("Letter", 1, true) and d.buttons[#d.buttons][2].text == "Print 1 page",
        "Print: this page or pages, the paper size, sides, copies, the printer, Print")
end, after = 2 })
add({ shot = "print-3-book-dialog" })
add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.buttons and tostring(w.title or ""):find("Print: ", 1, true) then UIM():close(w) end
    end
    printing("epub", function(Print) Print.book(plugin(), reader(), { 1, 2 }) end)
end, after = 2 })
add({ wait_for = function() return results.epub ~= nil end, timeout = 150 })
add({ fn = function()
    local r = results.epub or {}
    local ui = reader()
    check(r.ok == true and r.pages == 2 and r.jobs == 1, "two pages of the book: sent in one job (" .. tostring(r.err or r.state) .. ")")
    check(ui and ui:getCurrentPage() == 1, "the book is still on the page it was (printing moved a copy, not the reader)")
    closeMessages()
end, after = 1 })
-- the same to a printer that only takes JPEG: a job a page
add({ fn = function()
    os.execute("curl -s -X POST 'http://" .. PRINTER .. "/__set?formats=image/jpeg' >/dev/null")
    printing("jpeg", function(Print) Print.book(plugin(), reader(), { 1, 2 }) end)
end, after = 2 })
add({ wait_for = function() return results.jpeg ~= nil end, timeout = 150 })
add({ fn = function()
    local r = results.jpeg or {}
    check(r.ok == true and r.pages == 2 and r.jobs == 2 and r.format == "jpeg", "a printer that only takes JPEG: a job for each page (" .. tostring(r.err or r.state) .. ")")
    os.execute("curl -s -X POST 'http://" .. PRINTER .. "/__set?formats=application/pdf,image/jpeg' >/dev/null")
    closeMessages()
end, after = 1 })
-- a PDF book: its page drawn again for the paper
add({ fn = function() reader():onHome() end, after = 8 })
add({ fn = function()
    if not os.getenv("GZ_EMU_PDF") then return end
    os.execute("cp " .. os.getenv("GZ_EMU_PDF") .. " /mnt/us/GZreader/print.pdf")
    require("apps/reader/readerui"):showReader("/mnt/us/GZreader/print.pdf")
end, after = 12 })
add({ fn = function()
    if not os.getenv("GZ_EMU_PDF") then results.pdf = { skipped = true }; return end
    printing("pdf", function(Print) Print.book(plugin(), reader(), { 1 }) end)
end, after = 2 })
add({ wait_for = function() return results.pdf ~= nil end, timeout = 150 })
add({ fn = function(E)
    local r = results.pdf or {}
    if not r.skipped then
        check(r.ok == true and r.pages == 1, "a PDF book's page: printed (" .. tostring(r.err or r.state) .. ")")
        local Screen = require("device").screen
        check(Screen:getWidth() < 1300, "the screen's size is what it was (the bigger drawing was the background's)")
    end
    local log = io.open("gzreader.log") or io.open("/mnt/us/GZreader/app/gzreader.log")
    local text = log and log:read("*a") or ""
    if log then log:close() end
    check(text:find("print: sent", 1, true) ~= nil and not text:find("127.0.0.1:18631", 1, true) and not text:find("Mock Printer", 1, true),
        "the log says pages were sent; not the printer's address or name")
    local f = io.open(E.out .. "/print_tour.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
    for _i, l in ipairs(lines) do print("[emu] " .. l) end
end, after = 1 })
return s
