--[[--
Printing to a network printer (IPP: gzreader_ipp.lua): pages of the book
being read, and notes.

Whatever is printed is first made into pictures of pages on the Kindle, so
the printer needs no driver and no computer in between:

- a book's pages are drawn the way KOReader draws them for its page browser
  (your font and margins for an EPUB, the page itself for a PDF, highlights
  included);
- a note's text is laid out for the paper (MuPDF's HTML), and each of its
  drawings and pictures gets a page of its own.

Each page is fitted on the paper with a margin and saved as a JPEG. A
printer that takes PDF gets them as one PDF, one job; one that only takes
JPEG gets a job per page. The work runs in a background process (the reader
is moved from page to page there, not in the one you're reading in).

Settings: `store.print` = { address, name, model, paper ("letter"/"a4"),
grey (black and white on a colour Kindle) }. Nothing about the printer's
address or name is written to the log.

The idea of printing from KOReader over IPP is koreader-print's
(github.com/myviscariaalc-droid/koreader-print); none of its code is here.
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local Ipp = require("gzreader_ipp")
local _ = require("gettext")
local T = require("ffi/util").template

local Print = {}

Print.MAX_PAGES = 50
Print.ASK_ABOVE = 10 -- pages: asked before that much paper
Print.MARGIN = 28.8 -- points (0.4 in) on every side
Print.MIN_DPI, Print.MAX_DPI = 96, 250 -- (250: a Kindle Scribe's page fits Letter as it is drawn)
Print.PDF_PAGE_DPI = 200 -- a PDF book's page is drawn again for the paper
Print.QUALITY = 88
Print.POLL_EVERY, Print.POLL_FOR = 2, 16
Print.PAPERS = {
    letter = { id = "letter", w = 612, h = 792, media = "na_letter_8.5x11in" },
    a4 = { id = "a4", w = 595, h = 842, media = "iso_a4_210x297mm" },
    legal = { id = "legal", w = 612, h = 1008, media = "na_legal_8.5x14in" },
    a5 = { id = "a5", w = 420, h = 595, media = "iso_a5_148x210mm" },
}
Print.PAPER_ORDER = { "letter", "a4", "legal", "a5" }

local function info(text, timeout)
    local InfoMessage = require("ui/widget/infomessage")
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

-- ------------------------------------------------------------------ settings

function Print.store(plugin)
    plugin.store.print = type(plugin.store.print) == "table" and plugin.store.print or {}
    return plugin.store.print
end

function Print.paperName(id)
    if id == "a4" then return _("A4") end
    if id == "legal" then return _("Legal") end
    if id == "a5" then return _("A5") end
    return _("Letter")
end

--- Both sides of the paper: chosen, and the printer can (pure but for the store).
function Print.twoSided(plugin)
    local s = Print.store(plugin)
    return s.sides == "two" and s.printer_duplex == true
end

--- How many copies the next print makes (1 to COPIES_MAX).
Print.COPIES_MAX = 9
function Print.copies(plugin)
    return math.max(1, math.min(Print.COPIES_MAX, math.floor(tonumber(Print.store(plugin).copies) or 1)))
end

--- The paper printed on: what was chosen, else the printer's own default
--- when it's A4, else Letter.
function Print.paper(plugin)
    local s = Print.store(plugin)
    return Print.PAPERS[s.paper or ""] or Print.PAPERS[s.printer_paper or ""] or Print.PAPERS.letter
end

function Print.hasPrinter(plugin) return Ipp.address(Print.store(plugin).address) ~= nil end

--- Wi-Fi printing: not on a Kindle that syncs through a computer.
function Print.available(plugin)
    local ok, Net = pcall(require, "gzreader_net")
    if ok and Net.usb then return false end
    return plugin ~= nil
end

-- ------------------------------------------------------------------ page ranges

--- "3-5, 9" as pages { 3, 4, 5, 9 } (in order, each once, within 1..max);
--- nil for anything else. "-4": from the first; "7-": to the last.
function Print.ranges(text, max)
    text = tostring(text or ""):gsub("%s+", ""):gsub("\226\128[\147\148]", "-") -- (a typed dash of any length)
    if text == "" or not max or max < 1 then return nil end
    local seen, out = {}, {}
    for part in (text .. ","):gmatch("([^,]*),") do
        if part == "" then return nil end
        local a, b = part:match("^(%d*)%-(%d*)$")
        if not a then
            a = part:match("^(%d+)$")
            b = a
        end
        if not a or (a == "" and b == "") then return nil end
        a, b = tonumber(a) or 1, tonumber(b) or max
        if a < 1 or b > max or a > b then return nil end
        for p = a, b do
            if not seen[p] then seen[p] = true; out[#out + 1] = p end
        end
    end
    table.sort(out)
    return #out > 0 and out or nil
end

-- ------------------------------------------------------------------ fitting a page on the paper

--- Where a picture of `w` × `h` pixels goes on the paper: the sheet as
--- pixels { w, h }, the picture's place on it { x, y, w, h }, the sheet in
--- points { pw, ph } and its dots per inch. A picture wider than tall gets
--- the sheet on its side. The picture is kept as it is where it can be
--- (between MIN_DPI and MAX_DPI; one within 2% of fitting isn't resampled,
--- which can take a sliver off the margin).
function Print.place(w, h, paper, span)
    local pw, ph = paper.w, paper.h
    -- (`span`: the pixels that fill the sheet's width, for a picture that is a piece of a page —
    -- a drawing saved as just its ink — so it prints at the size it was drawn, not blown up to fill the sheet)
    local full = (span and span > w) and span or w
    if w > h and full == w then pw, ph = ph, pw end
    local inner_w, inner_h = (pw - 2 * Print.MARGIN) / 72, (ph - 2 * Print.MARGIN) / 72 -- inches
    local dpi = math.max(full / inner_w, h / inner_h)
    dpi = math.min(Print.MAX_DPI, math.max(Print.MIN_DPI, dpi))
    local sheet_w, sheet_h = math.floor(pw / 72 * dpi + 0.5), math.floor(ph / 72 * dpi + 0.5)
    local scale = math.min(inner_w * dpi / full, inner_h * dpi / h)
    if scale > 0.98 and scale < 1.02 then scale = 1 end -- (as drawn: no resampling for a pixel or two)
    local iw, ih = math.max(1, math.floor(w * scale + 0.5)), math.max(1, math.floor(h * scale + 0.5))
    iw, ih = math.min(iw, sheet_w), math.min(ih, sheet_h)
    return { w = sheet_w, h = sheet_h, x = math.floor((sheet_w - iw) / 2), y = math.floor((sheet_h - ih) / 2),
        iw = iw, ih = ih, pw = pw, ph = ph, dpi = dpi, scale = scale }
end

--- A page's picture (a Blitbuffer) put on its sheet and saved as a JPEG:
--- { path, w, h, pw, ph, grey }, or nil, why. Tests replace this (no real
--- pictures there).
function Print.writePage(bb, path, paper, grey, span)
    local BB = require("ffi/blitbuffer")
    local ffi = require("ffi")
    local at = Print.place(bb:getWidth(), bb:getHeight(), paper, span)
    if bb:getType() == BB.TYPE_BB8 or bb:getType() == BB.TYPE_BB4 or bb:getType() == BB.TYPE_BB8A then grey = true end
    local sheet = BB.new(at.w, at.h, BB.TYPE_BBRGB24)
    sheet:fill(BB.COLOR_WHITE)
    local img = bb
    if at.iw ~= bb:getWidth() or at.ih ~= bb:getHeight() then
        img = require("ui/renderimage"):scaleBlitBuffer(bb, at.iw, at.ih, false)
    end
    sheet:blitFrom(img, at.x, at.y, 0, 0, at.iw, at.ih)
    if img ~= bb then img:free() end
    -- (the grey sampling makes a one-channel JPEG: a third of the size, and a black and white job)
    local ok, err = require("ffi/jpeg").encodeToFile(path, ffi.cast("unsigned char*", sheet.data), at.w, at.h, 3,
        Print.QUALITY, sheet.stride, grey and 3 or nil)
    sheet:free()
    if not ok then return nil, tostring(err) end
    return { path = path, w = at.w, h = at.h, pw = at.pw, ph = at.ph, grey = grey == true }
end

local function fileSize(path)
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local n = fh:seek("end")
    fh:close()
    return n
end

--- The pages' JPEGs as one PDF, each filling its sheet: written straight to
--- `out` (a page at a time: never all in memory). True, or nil, why.
function Print.pdf(pages, out)
    local fh = io.open(out, "wb")
    if not fh then return nil, "can't write" end
    local offsets, pos = {}, 0
    local function put(s) fh:write(s); pos = pos + #s end
    local function obj(n, body)
        offsets[n] = pos
        put(n .. " 0 obj\n" .. body .. "\nendobj\n")
    end
    put("%PDF-1.4\n%\226\227\207\211\n")
    local kids = {}
    for i = 1, #pages do kids[i] = (3 * i) .. " 0 R" end
    obj(1, "<< /Type /Catalog /Pages 2 0 R >>")
    obj(2, "<< /Type /Pages /Count " .. #pages .. " /Kids [ " .. table.concat(kids, " ") .. " ] >>")
    for i, p in ipairs(pages) do
        local page, content, image = 3 * i, 3 * i + 1, 3 * i + 2
        local size = fileSize(p.path)
        local src = size and io.open(p.path, "rb")
        if not src then fh:close(); os.remove(out); return nil, "missing page" end
        obj(page, string.format("<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 %d %d ] /Resources << /XObject << /Im0 %d 0 R >> >> /Contents %d 0 R >>",
            p.pw, p.ph, image, content))
        local draw = string.format("q %d 0 0 %d 0 0 cm /Im0 Do Q", p.pw, p.ph)
        obj(content, "<< /Length " .. #draw .. " >>\nstream\n" .. draw .. "\nendstream")
        offsets[image] = pos
        put(string.format("%d 0 obj\n<< /Type /XObject /Subtype /Image /Width %d /Height %d /ColorSpace /%s /BitsPerComponent 8 /Filter /DCTDecode /Length %d >>\nstream\n",
            image, p.w, p.h, p.grey and "DeviceGray" or "DeviceRGB", size))
        while true do
            local chunk = src:read(65536)
            if not chunk then break end
            put(chunk)
        end
        src:close()
        put("\nendstream\nendobj\n")
    end
    local count = 3 * #pages + 2
    local xref = pos
    put("xref\n0 " .. (count + 1) .. "\n0000000000 65535 f \n")
    for n = 1, count do put(string.format("%010d 00000 n \n", offsets[n])) end
    put("trailer\n<< /Size " .. (count + 1) .. " /Root 1 0 R >>\nstartxref\n" .. xref .. "\n%%EOF\n")
    fh:close()
    return true
end

-- ------------------------------------------------------------------ a note as pages

local function esc(s) return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end

Print.NOTE_CSS = [[
@page { margin: 0; }
body { margin: 0; font-family: serif; font-size: 11pt; line-height: 1.35; color: #000; }
p { margin: 0 0 7pt 0; }
h1, h2, h3, h4, h5, h6 { margin: 10pt 0 6pt 0; line-height: 1.2; }
h1 { font-size: 18pt; } h2 { font-size: 15pt; } h3 { font-size: 13pt; } h4, h5, h6 { font-size: 11pt; }
p.item { margin-bottom: 3pt; }
p.when { font-size: 9pt; color: #555; margin-bottom: 10pt; }
pre { font-family: monospace; font-size: 9pt; white-space: pre-wrap; margin: 0 0 7pt 0; }
code { font-family: monospace; font-size: 10pt; }
hr { border: none; border-top: 0.6pt solid #000; margin: 8pt 0; }
]]

--- A note's Markdown as HTML for the paper: headings, paragraphs, list
--- items (a bullet, a number, a box for a task), dividers; code, quotes and
--- tables as their own text. Pictures in the text aren't drawn here (the
--- note's pictures get pages of their own). `when`: a line over it (its date).
function Print.noteHtml(content, when)
    local Blocks = require("gzreader_blocks")
    local out = { "<html><head><style>", Print.NOTE_CSS, "</style></head><body>" }
    if when and when ~= "" then out[#out + 1] = '<p class="when">' .. esc(when) .. "</p>" end
    local doc = Blocks.parse(tostring(content or ""))
    local words = false
    for _i, b in ipairs(doc.blocks or doc) do
        local indent = math.floor(#tostring(b.indent or ""):gsub("\t", "  ") / 2) * 14 -- (a list item's leading spaces)
        local text = b.chars and Blocks.html(b) or ""
        if b.kind == "heading" then
            local level = math.min(6, math.max(1, b.level or 1))
            out[#out + 1] = "<h" .. level .. ">" .. text .. "</h" .. level .. ">"
            words = true
        elseif b.kind == "bullet" or b.kind == "ordered" or b.kind == "task" then
            local mark = b.kind == "bullet" and "\226\128\162" or b.kind == "ordered" and ((b.num or 1) .. ".")
                or (b.done and "[x]" or "[\194\160\194\160]")
            out[#out + 1] = '<p class="item" style="margin-left:' .. (indent + 14) .. 'pt; text-indent:-14pt;">' .. mark .. "\194\160" .. text .. "</p>"
            words = true
        elseif b.kind == "raw" then
            local src = tostring(b.src or (b.chars and table.concat(b.chars)) or "")
            if src:match("^%s*[-*_][-*_ ]+%s*$") and not src:match("%w") then
                out[#out + 1] = "<hr/>"
            elseif not src:match("^%s*</?details") and not src:match("^%s*<summary") and src:match("%S") then
                src = src:gsub("^%s*```[^\n]*\n", ""):gsub("\n%s*```%s*$", "")
                out[#out + 1] = "<pre>" .. esc(src) .. "</pre>"
                words = true
            end
        elseif b.kind ~= "image" and not Blocks.isEmptyParagraph(b) then -- (a picture has its own page)
            out[#out + 1] = "<p>" .. text .. "</p>"
            words = true
        end
    end
    out[#out + 1] = "</body></html>"
    return table.concat(out, "\n"), words
end

--- HTML laid out for the paper and drawn: on_page(bb) for each page (the
--- text area's size, at 150 dots per inch). Returns how many, or nil, why.
function Print.htmlPages(html, paper, color, on_page)
    local Mupdf = require("ffi/mupdf")
    local DrawContext = require("ffi/drawcontext")
    local w, h = paper.w - 2 * Print.MARGIN, paper.h - 2 * Print.MARGIN
    local ok, doc = pcall(Mupdf.openDocumentFromText, html, "html")
    if not ok or not doc then return nil, "layout" end
    doc:setColorRendering(color == true)
    doc:layoutDocument(w, h, 11)
    local zoom = 150 / 72
    local n = doc:getPages()
    for i = 1, n do
        local page = doc:openPage(i)
        local dc = DrawContext.new()
        dc:setZoom(zoom)
        local bb = page:draw_new(dc, math.floor(w * zoom), math.floor(h * zoom), 0, 0)
        page:close()
        local keep = on_page(bb)
        bb:free()
        if keep == false then break end
    end
    doc:close()
    return n
end

local IMAGE_TYPES = { png = true, jpg = true, jpeg = true, gif = true, webp = true, bmp = true }

--- A note's attachments that are pictures (its drawings, its photos), in order.
function Print.notePictures(memo)
    local out = {}
    for _i, a in ipairs(type(memo.attachments) == "table" and memo.attachments or {}) do
        local ext = tostring(a.filename or ""):match("%.(%w+)$")
        local is_image = tostring(a.type or ""):match("^image/") or (ext and IMAGE_TYPES[ext:lower()])
        if is_image and not a.link then out[#out + 1] = a end
    end
    return out
end

-- ------------------------------------------------------------------ a book's pages

--- A page of the open book as a picture, drawn the way KOReader draws a
--- page for its page browser. Moves the reader about: only ever called in
--- the background process. A PDF's page is drawn for the paper, not for the
--- screen.
function Print.bookPage(ui, page, paper)
    local thumb = ui and ui.thumbnail
    if not (thumb and thumb._getPageImage) then return nil, "no_pages" end
    if ui.paging then
        local Screen = Device.screen
        local w = math.floor((paper.w - 2 * Print.MARGIN) / 72 * Print.PDF_PAGE_DPI)
        local h = math.floor((paper.h - 2 * Print.MARGIN) / 72 * Print.PDF_PAGE_DPI)
        local dimen = ui.document:getNativePageDimensions(page)
        if dimen and dimen.w > dimen.h then w, h = h, w end
        Screen.getWidth = function() return w end
        Screen.getHeight = function() return h end
    end
    if not thumb.bb_type then
        local BB = require("ffi/blitbuffer")
        thumb.bb_type = ui.document.render_color and ui.document.color_bb_type or BB.TYPE_BB8
    end
    local ok, bb = pcall(thumb._getPageImage, thumb, page)
    if not ok or not bb then
        Log.warn("print: a page couldn't be drawn:", tostring(bb))
        return nil, "draw"
    end
    return bb
end

-- ------------------------------------------------------------------ the job (a background process)

local function progress(job, text)
    if not job.dir then return end
    local fh = io.open(job.dir .. "/progress", "w")
    if fh then fh:write(text); fh:close() end
end

local function cancelled(job)
    if not job.dir then return false end
    local fh = io.open(job.dir .. "/cancel", "r")
    if fh then fh:close(); return true end
    return false
end

--- PDF where the printer takes it (one job, pages kept together), else JPEG.
function Print.format(caps)
    local f = caps and caps.formats or {}
    if f["application/pdf"] then return "pdf" end
    if f["image/jpeg"] then return "jpeg" end
    return nil
end

local function sleep(s) require("socket").sleep(s) end

--- Print: ask the printer what it takes, make the pages, send them, and
--- wait a little for the printer to say how it went.
--- `job`: address, paper, grey, copies, title, dir (work files, removed
--- after), produce(add): calls add(bb) for each page's picture (add
--- returns false to stop; add(bb, span): a piece of a page, see Print.place).
--- Returns { ok, pages, format, jobs, state ("completed"…), err, reasons }.
function Print.run(job)
    local addr = Ipp.address(job.address)
    if not addr then return { ok = false, err = "no_printer" } end
    progress(job, "asking")
    local caps, err = Ipp.printer(addr)
    if not caps and err == "needs_tls" and not addr.secure then
        addr = Ipp.address("ipps://" .. addr.host .. ":" .. addr.port .. addr.path)
        caps, err = Ipp.printer(addr)
    end
    if not caps then return { ok = false, err = err } end
    if not caps.accepting or caps.state == 5 then return { ok = false, err = "not_accepting", reasons = caps.reasons } end
    local format = Print.format(caps)
    if not format then
        local list = {}
        for f in pairs(caps.formats) do list[#list + 1] = f end
        table.sort(list)
        Log.warn("print: the printer takes neither PDF nor JPEG:", table.concat(list, " "))
        return { ok = false, err = "no_format" }
    end
    local grey = job.grey or not caps.color
    local pages, failed = {}, nil
    local ok_p, perr = pcall(job.produce, function(bb, span)
        if cancelled(job) then return false end
        if #pages >= Print.MAX_PAGES then return false end
        local n = #pages + 1
        progress(job, "page " .. n)
        local page, werr = Print.writePage(bb, string.format("%s/page-%03d.jpg", job.dir, n), job.paper, grey, span)
        if not page then failed = werr; return false end
        pages[n] = page
        return true
    end)
    if not ok_p then
        Log.warn("print: making the pages failed:", tostring(perr))
        return { ok = false, err = "draw" }
    end
    if cancelled(job) then return { ok = false, err = "cancelled" } end
    if failed or #pages == 0 then return { ok = false, err = failed and "draw" or "nothing" } end

    -- (both sides: turned on the long edge, as a book's pages are; asked for only where the printer lists it)
    local base = { user = "GZreader", copies = job.copies, media = job.paper.media, scaling = "fit",
        sides = job.two_sided and "two-sided-long-edge" or "one-sided" }
    if caps.color then base.color = not grey end
    local docs = {}
    if format == "pdf" then
        local out = job.dir .. "/print.pdf"
        local okp, why = Print.pdf(pages, out)
        if not okp then
            Log.warn("print: the PDF couldn't be written:", tostring(why))
            return { ok = false, err = "draw" }
        end
        docs[1] = { file = out, format = "application/pdf", name = job.title }
    else
        for i, p in ipairs(pages) do
            docs[i] = { file = p.path, format = "image/jpeg", name = #pages > 1 and (job.title .. " (" .. i .. "/" .. #pages .. ")") or job.title }
        end
    end
    local last, sent = nil, 0
    for i, d in ipairs(docs) do
        if cancelled(job) then return { ok = false, err = "cancelled", pages = #pages, sent = sent, format = format } end
        progress(job, #docs > 1 and ("sending " .. i .. " " .. #docs) or "sending")
        local o = {}
        for k, v in pairs(base) do o[k] = v end
        o.file, o.format, o.name = d.file, d.format, d.name
        local res, serr
        for _try = 1, 6 do
            res, serr = Ipp.print(addr, o, caps)
            if res or (serr ~= "busy" and serr ~= "temporary") then break end
            sleep(job.retry_wait or 3) -- (still taking the page before)
        end
        if not res then
            Log.warn("print: the printer refused the document:", tostring(serr), "after", sent, "of", #docs)
            return { ok = false, err = serr, pages = #pages, sent = sent, format = format }
        end
        sent = sent + 1
        last = res
    end
    Log.info("print: sent", #pages, "page(s) as", format, "in", sent, "job(s)")
    -- how it went: the printer's word on the (last) job, for a short while
    local state, reasons = last.state, last.reasons
    if last.id then
        progress(job, "waiting")
        local waited = 0
        while not Ipp.jobDone(state) and waited < (job.poll_for or Print.POLL_FOR) do
            sleep(job.poll_every or Print.POLL_EVERY)
            waited = waited + (job.poll_every or Print.POLL_EVERY)
            local j = Ipp.job(addr, last.id)
            if not j then break end
            state, reasons = j.state, j.reasons
        end
    end
    local word = Ipp.JOB_STATE[state or 0] or "sent"
    Log.info("print: the printer says the job is", word)
    return { ok = word ~= "aborted" and word ~= "canceled", err = (word == "aborted" or word == "canceled") and word or nil,
        pages = #pages, format = format, jobs = sent, state = word, reasons = reasons }
end

--- What went wrong, in words.
function Print.why(err, res)
    if err == "unreachable" then return _("The printer couldn't be reached. Check that it is on and on the same Wi-Fi, and its address in Settings → General → Printing.") end
    if err == "no_printer" then return _("No printer is set up yet.") end
    if err == "no_format" then return _("This printer takes neither PDF nor JPEG, so GZreader can't print to it yet.") end
    if err == "not_accepting" then
        local why = res and type(res.reasons) == "table" and #res.reasons > 0 and table.concat(res.reasons, ", ") or nil
        return why and T(_("The printer isn't taking jobs right now (%1)."), why) or _("The printer isn't taking jobs right now.")
    end
    if err == "busy" or err == "temporary" then return _("The printer is busy. Try again in a moment.") end
    if err == "format" or err == "document_error" then return _("The printer couldn't print what was sent.") end
    if err == "not_authorized" or err == "not_authenticated" or err == "forbidden" then return _("The printer asks for a sign-in, which GZreader doesn't do.") end
    if err == "not_ipp" or err == "not_found" or (err or ""):match("^http_") then return _("Something answered at that address, but not as a printer. Check the address (most printers: ipp://address/ipp/print).") end
    if err == "needs_tls" then return _("This printer only takes encrypted printing: give its address as ipps://…") end
    if err == "cancelled" then return _("Printing cancelled.") end
    if err == "aborted" then return _("The printer gave up on the job. Look at its screen for why.") end
    if err == "canceled" then return _("The job was cancelled at the printer.") end
    if err == "nothing" then return _("There was nothing to print.") end
    if err == "draw" or err == "no_pages" then return _("The pages couldn't be made ready to print.") end
    if err == "busy_here" then return _("GZreader is busy with other work in the background. Try again in a moment.") end
    return T(_("Printing didn't work (%1)."), tostring(err or "?"))
end

--- What a finished job says.
function Print.resultText(res)
    if not res or not res.ok then
        local text = Print.why(res and res.err, res)
        if res and (res.sent or 0) > 0 and res.format == "jpeg" then
            text = text .. "\n" .. T(_("%1 of %2 pages were sent before that."), res.sent, res.pages)
        end
        return text
    end
    local n = res.pages or 0
    local pages = n == 1 and _("1 page") or T(_("%1 pages"), n)
    if res.state == "completed" then return T(_("Printed: %1."), pages) end
    if res.state == "stopped" or res.state == "held" then return T(_("Sent %1, but the printer is holding the job. Look at its screen."), pages) end
    return T(_("Sent %1 to the printer."), pages)
end

-- ------------------------------------------------------------------ running a job, with its window

local function workDir()
    local dir = require("datastorage"):getDataDir() .. "/cache/gz-print"
    os.execute("rm -rf '" .. dir .. "' && mkdir -p '" .. dir .. "'")
    return dir
end

local function progressText(raw, total)
    raw = tostring(raw or "")
    local page = raw:match("^page (%d+)")
    if page then return total and T(_("Making page %1 of %2 ready…"), page, total) or T(_("Making page %1 ready…"), page) end
    local i, n = raw:match("^sending (%d+) (%d+)")
    if i then return T(_("Sending page %1 of %2 to the printer…"), i, n) end
    if raw == "sending" then return _("Sending to the printer…") end
    if raw == "waiting" then return _("Sent. Waiting for the printer…") end
    return _("Asking the printer…")
end
Print.progressText = progressText

--- The Kindle's firewall: printing's port let out while a job runs (as the
--- phone page and mDNS do for theirs), and closed again.
local function firewall(action, addr)
    if not (Device.isKindle and Device:isKindle()) or not addr then return end
    os.execute(string.format("iptables %s OUTPUT -p tcp --dport %d -j ACCEPT 2>/dev/null", action, addr.port))
end

--- The banner a print shows (tests put a stand-in here).
function Print.banner(o) return require("gzreader_printbanner"):new(o) end

--- Print, with a banner across the top of the screen that says where it is and can cancel
--- (gzreader_printbanner.lua): the Kindle is free meanwhile. One print at a time.
--- `spec`: title, total (pages, when known), produce(add), copies, on_done(res).
function Print.start(plugin, spec)
    if not Print.hasPrinter(plugin) then
        return Print.setup(plugin, function() Print.start(plugin, spec) end)
    end
    if Print.running then return info(_("A print is already under way. Wait for it, or cancel it from its banner."), 4) end
    local Net = require("gzreader_net")
    local Async = require("gzreader_async")
    Net.run(function()
        local s = Print.store(plugin)
        local addr = Ipp.address(s.address)
        local dir = workDir()
        local job = { address = s.address, paper = Print.paper(plugin), grey = s.grey == true or not Print.colour(),
            copies = spec.copies or Print.copies(plugin), two_sided = Print.twoSided(plugin),
            title = tostring(spec.title or "GZreader"):sub(1, 80), dir = dir, produce = spec.produce }
        s.copies = nil -- (the next print is one copy again)
        local Banner = require("gzreader_printbanner")
        local banner, finished
        local function cancel()
            local fh = io.open(dir .. "/cancel", "w")
            if fh then fh:write("1"); fh:close() end
        end
        local function tick()
            if finished then return end
            local fh = io.open(dir .. "/progress", "r")
            local raw = fh and fh:read("*a")
            if fh then fh:close() end
            if banner and not banner.cancelling then banner:set(progressText(raw, spec.total), Banner.fraction(raw, spec.total)) end
            UIManager:scheduleIn(1, tick)
        end
        banner = Print.banner({ text = progressText(nil, spec.total), on_cancel = cancel })
        Print.running = { banner = banner, cancel = cancel }
        UIManager:show(banner)
        firewall("-A", addr)
        Log.info("print: started,", tostring(spec.total or "?"), "page(s),", job.paper.id, job.grey and "grey" or "colour",
            job.two_sided and "both sides" or "one side", job.copies, "copies")
        Async.background(function() return Print.run(job) end, function(res, err)
            finished = true
            Print.running = nil
            UIManager:unschedule(tick)
            firewall("-D", addr)
            os.execute("rm -rf '" .. dir .. "'")
            if type(res) ~= "table" then res = { ok = false, err = err == "busy" and "busy_here" or tostring(err or "failed") } end
            if not res.ok then Log.warn("print: didn't print:", tostring(res.err)) end
            -- (printed, or cancelled: said for a few seconds; a problem stays until it's tapped)
            banner:finish(Print.resultText(res), res.ok or res.err == "cancelled")
            if spec.on_done then spec.on_done(res) end
        end, "print", { timeout = 1800 })
        UIManager:scheduleIn(1, tick)
    end, { reason = "printing" })
end

--- Colour is printed where the Kindle shows colour.
function Print.colour()
    local ok, Colour = pcall(require, "gzreader_colour")
    return ok and Colour.enabled() == true
end

-- ------------------------------------------------------------------ what can be printed

--- Pages of the open book. `pages`: a list of page numbers.
function Print.book(plugin, ui, pages)
    if not (ui and ui.document) or #pages == 0 then return end
    local props = type(ui.doc_props) == "table" and ui.doc_props or {}
    local title = props.display_title or props.title
    if type(title) ~= "string" or title == "" then title = tostring(ui.document.file or ""):match("([^/]+)%.[^./]*$") or "Book" end
    local paper = Print.paper(plugin)
    local function go()
        Print.start(plugin, { title = title, total = #pages, produce = function(add)
            for _i, p in ipairs(pages) do
                local bb, err = Print.bookPage(ui, p, paper)
                if not bb then error(err) end
                if add(bb) == false then return end
                bb:free()
            end
        end })
    end
    if #pages > Print.ASK_ABOVE then
        local ConfirmBox = require("ui/widget/confirmbox")
        return UIManager:show(ConfirmBox:new{ text = T(_("Print %1 pages?"), #pages), ok_text = _("Print"), ok_callback = go })
    end
    go()
end

--- How many pages the open book has (as it is laid out now), and the one showing.
function Print.bookPages(ui)
    local doc = ui and ui.document
    if not doc then return 0, 0 end
    local ok, n = pcall(function() return doc:getPageCount() end)
    local okc, cur = pcall(function() return ui:getCurrentPage() end)
    return ok and tonumber(n) or 0, okc and tonumber(cur) or 1
end

--- A note: its text laid out for the paper, then each of its pictures.
function Print.note(plugin, memo)
    if type(memo) ~= "table" then return end
    local when = tostring(memo.displayTime or memo.createTime or ""):match("^(%d%d%d%d%-%d%d%-%d%d)")
    local html, words = Print.noteHtml(memo.content, when)
    local pictures = Print.notePictures(memo)
    if not words and #pictures == 0 then return info(_("There is nothing in this note to print."), 3) end
    local paper = Print.paper(plugin)
    local colour = Print.colour() and Print.store(plugin).grey ~= true
    local Memos = require("gzreader_memos")
    local Notes = require("gzreader_notes")
    local span = Device.screen:getWidth()
    local first = tostring(memo.content or ""):match("([^\n]+)") or ""
    first = first:gsub("^[#%s>*-]+", ""):sub(1, 50)
    Print.start(plugin, { title = first ~= "" and first or "Note", produce = function(add)
        if words then
            local n, err = Print.htmlPages(html, paper, colour, function(bb) return add(bb) end)
            if not n then error(err) end
        end
        local client
        for _i, a in ipairs(pictures) do
            local path = Memos.filePath(a)
            if not fileSize(path) and plugin.store.memos then
                client = client or Memos:new(plugin.store.memos)
                pcall(client.download, client, a, path) -- (a picture not on the Kindle yet)
            end
            if fileSize(path) then
                local okr, bb = pcall(function() return require("ui/renderimage"):renderImageFile(path, false) end)
                if okr and bb then
                    -- (a drawing is saved as just its ink: on paper at the size it was drawn on the screen)
                    local more = add(bb, Notes.isDrawing(a) and span or nil)
                    bb:free()
                    if more == false then return end
                else
                    Log.warn("print: a note's picture couldn't be read")
                end
            end
        end
    end })
end

--- A test page: says the printer and the Kindle talk.
function Print.testPage(plugin)
    local paper = Print.paper(plugin)
    local html = "<html><head><style>" .. Print.NOTE_CSS .. "</style></head><body><h1>GZreader</h1><p>"
        .. esc(_("This page came from your Kindle. Printing works.")) .. "</p><p>" .. esc(Print.paperName(paper.id)) .. " · "
        .. esc(os.date("%Y-%m-%d %H:%M")) .. "</p><hr/><p>ABCDEFGHIJKLMNOPQRSTUVWXYZ<br/>abcdefghijklmnopqrstuvwxyz<br/>0123456789</p></body></html>"
    Print.start(plugin, { title = "GZreader test page", total = 1, produce = function(add)
        local n, err = Print.htmlPages(html, paper, false, function(bb) return add(bb) end)
        if not n then error(err) end
    end })
end

-- ------------------------------------------------------------------ setting the printer up

--- A printer checked and kept: asks it who it is (in the background), then after(ok).
function Print.connect(plugin, typed, after)
    local addr = Ipp.address(typed)
    if not addr then
        info(_("That doesn't look like a printer's address. Try its IP address, or ipp://address/ipp/print."), 5)
        return after and after(false)
    end
    local Net = require("gzreader_net")
    local Async = require("gzreader_async")
    Net.run(function()
        local InfoMessage = require("ui/widget/infomessage")
        local busy = InfoMessage:new{ text = _("Asking the printer…"), timeout = 0 }
        UIManager:show(busy)
        firewall("-A", addr)
        Async.background(function()
            local caps, err = Ipp.printer(addr)
            local used = addr
            if not caps and err == "needs_tls" and not addr.secure then
                used = Ipp.address("ipps://" .. addr.host .. ":" .. addr.port .. addr.path)
                caps, err = Ipp.printer(used)
            end
            if not caps then return nil, err end
            return { name = caps.name, model = caps.model, format = Print.format(caps), color = caps.color,
                duplex = type(caps.sides) == "table" and caps.sides["two-sided-long-edge"] == true,
                a4 = tostring(caps.media_default or ""):match("^iso_a4_") ~= nil, uri = used.uri }
        end, function(found, err)
            firewall("-D", addr)
            UIManager:close(busy)
            if type(found) ~= "table" then
                Log.warn("print: the printer didn't answer as one:", tostring(err))
                info(Print.why(err == "busy" and "busy_here" or err))
                return after and after(false)
            end
            local s = Print.store(plugin)
            s.address, s.name, s.model = found.uri, found.name or found.model or addr.host, found.model
            s.printer_paper = found.a4 and "a4" or "letter"
            s.printer_color = found.color == true
            s.printer_duplex = found.duplex == true
            plugin:saveSoon()
            Log.info("print: a printer was set up; it takes", tostring(found.format or "neither PDF nor JPEG"), found.color and "(colour)" or "(black and white)")
            if not found.format then
                info(T(_("%1 answered, but it takes neither PDF nor JPEG, so GZreader can't print to it yet."), s.name))
            else
                info(T(_("%1 is set up."), s.name), 3)
            end
            if after then after(found.format ~= nil) end
        end, "ask the printer", { timeout = 60 })
    end, { reason = "setting up a printer" })
end

function Print.typeAddress(plugin, after)
    local InputDialog = require("ui/widget/inputdialog")
    local d
    d = InputDialog:new{
        title = _("Printer's address"),
        description = _("The printer's IP address or name on your network. Most printers need nothing more; some need the whole address, such as ipp://192.168.1.20/ipp/print."),
        input = Print.store(plugin).address or "",
        input_hint = "192.168.1.20",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Set up"), is_enter_default = true, callback = function()
                local typed = d:getInputText()
                UIManager:close(d)
                Print.connect(plugin, typed, after)
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- What a printer's announcement gives as its address.
function Print.foundAddress(dev, secure)
    if not (dev and dev.ip and dev.port) then return nil end
    local rp = tostring(type(dev.txt) == "table" and dev.txt.rp or "ipp/print"):gsub("^/+", "")
    return (secure and "ipps" or "ipp") .. "://" .. dev.ip .. ":" .. dev.port .. "/" .. rp
end

--- Printers found, from both announcements (plain and encrypted): each once, plain where it has both.
function Print.foundList(plain, secure)
    local out, seen = {}, {}
    for _i, d in ipairs(plain or {}) do
        local addr = Print.foundAddress(d, false)
        if addr and not seen[d.name or addr] then
            seen[d.name or addr] = true
            out[#out + 1] = { name = d.name or addr, model = type(d.txt) == "table" and d.txt.ty or nil, address = addr }
        end
    end
    for _i, d in ipairs(secure or {}) do
        local addr = Print.foundAddress(d, true)
        if addr and not seen[d.name or addr] then
            seen[d.name or addr] = true
            out[#out + 1] = { name = d.name or addr, model = type(d.txt) == "table" and d.txt.ty or nil, address = addr }
        end
    end
    table.sort(out, function(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end)
    return out
end

--- Look for printers on the Wi-Fi for a few seconds; pick one, or type an address.
function Print.find(plugin, after)
    local Net = require("gzreader_net")
    Net.run(function()
        local Mdns = require("gzreader_mdns")
        local b1 = Mdns.browse({ service = "_ipp._tcp.local", collect = Mdns.collectService("_ipp._tcp.local"), duration = 4 })
        local b2 = Mdns.browse({ service = "_ipps._tcp.local", collect = Mdns.collectService("_ipps._tcp.local"), duration = 4 })
        if not b1 then
            if b2 then b2:close() end
            return Print.typeAddress(plugin, after)
        end
        local InfoMessage = require("ui/widget/infomessage")
        -- (said until they're found: with a timeout of 0 it was put away the moment it was shown)
        local msg = require("gzreader_noticebar").message(InfoMessage, { text = _("Looking for printers on this Wi-Fi…") })
        UIManager:show(msg)
        local function poll()
            b1:poll()
            if b2 then b2:poll() end
            if not b1:done() then return UIManager:scheduleIn(0.5, poll) end
            local found = Print.foundList(b1:devices(), b2 and b2:devices())
            b1:close()
            if b2 then b2:close() end
            UIManager:close(msg)
            Log.info("print: found", #found, "printer(s) on the Wi-Fi")
            local ButtonDialog = require("ui/widget/buttondialog")
            local d
            local buttons = {}
            for _i, p in ipairs(found) do
                buttons[#buttons + 1] = { { text = p.model and p.model ~= p.name and (p.name .. " · " .. p.model) or p.name, align = "left", callback = function()
                    UIManager:close(d)
                    Print.connect(plugin, p.address, after)
                end } }
            end
            buttons[#buttons + 1] = { { text = _("Type its address…"), align = "left", callback = function()
                UIManager:close(d)
                Print.typeAddress(plugin, after)
            end } }
            buttons[#buttons + 1] = { { text = _("Cancel"), align = "left", callback = function() UIManager:close(d) end } }
            d = ButtonDialog:new{ title = #found > 0 and _("Which printer?") or _("No printer answered on this Wi-Fi. It may be asleep, or on another network."), buttons = buttons }
            UIManager:show(d)
        end
        UIManager:scheduleIn(0.5, poll)
    end, { reason = "looking for printers" })
end

--- No printer yet: find one, then go on with after().
function Print.setup(plugin, after)
    Print.find(plugin, function(ok) if ok and after then after() end end)
end

-- ------------------------------------------------------------------ the book's window and tile

--- The rows of choices every print window has (pure but for the store): paper size, sides, colour
--- (a colour Kindle), copies. `redo()` shows the window again after a choice.
function Print.optionRows(plugin, redo)
    local s = Print.store(plugin)
    local function pick(fn) return function() fn(); plugin:saveSoon(); redo() end end
    local function mark(on, text) return on and ("\u{2713} " .. text) or text end
    local rows = {}
    local paper = Print.paper(plugin).id
    local sizes = {}
    for _i, id in ipairs(Print.PAPER_ORDER) do
        sizes[#sizes + 1] = { text = mark(paper == id, Print.paperName(id)), callback = pick(function() s.paper = id end) }
    end
    rows[#rows + 1] = sizes
    local two = Print.twoSided(plugin)
    rows[#rows + 1] = {
        { text = mark(not two, _("One side")), callback = pick(function() s.sides = nil end) },
        -- (a printer that can't turn the paper over: said, not offered)
        { text = s.printer_duplex and mark(two, _("Both sides")) or _("Both sides (this printer can't)"), enabled = s.printer_duplex == true,
            callback = pick(function() s.sides = "two" end) },
    }
    if Print.colour() then
        local can = s.printer_color ~= false
        local grey = s.grey == true or not can
        rows[#rows + 1] = {
            { text = can and mark(not grey, _("Colour")) or _("Colour (this printer can't)"), enabled = can, callback = pick(function() s.grey = nil end) },
            { text = mark(grey, _("Black and white")), callback = pick(function() s.grey = true end) },
        }
    end
    local n = Print.copies(plugin)
    rows[#rows + 1] = {
        { text = "\u{2212}", enabled = n > 1, callback = pick(function() s.copies = n - 1 end) },
        { text = n == 1 and _("1 copy") or T(_("%1 copies"), n), enabled = false },
        { text = "+", enabled = n < Print.COPIES_MAX, callback = pick(function() s.copies = n + 1 end) },
    }
    return rows
end

--- The print window: what's printed (`o.what`: rows of its own, or nil), the choices, the printer, Print.
--- `o.title` (what it is), `o.count` (pages, when known), `o.print()` starts it, `o.again()` shows this window again.
function Print.window(plugin, o)
    if not Print.hasPrinter(plugin) then return Print.setup(plugin, o.again) end
    local ButtonDialog = require("ui/widget/buttondialog")
    local s = Print.store(plugin)
    local d
    local function run(fn) return function() UIManager:close(d); fn() end end
    local rows = {}
    for _i, r in ipairs(o.what or {}) do
        local row = {}
        for k, b in ipairs(r) do row[k] = { text = b.text, callback = run(b.callback) } end
        rows[#rows + 1] = row
    end
    for _i, r in ipairs(Print.optionRows(plugin, function() UIManager:close(d); o.again() end)) do rows[#rows + 1] = r end
    rows[#rows + 1] = { { text = T(_("Printer: %1"), tostring(s.name or "?")), callback = run(function() Print.find(plugin, o.again) end) } }
    local go = o.count and (o.count == 1 and _("Print 1 page") or T(_("Print %1 pages"), o.count)) or _("Print")
    rows[#rows + 1] = {
        { text = _("Cancel"), callback = run(function() end) },
        { text = go, callback = run(o.print) },
    }
    d = ButtonDialog:new{ title = T(_("Print: %1"), tostring(o.title or "")), title_align = "center", buttons = rows }
    UIManager:show(d)
    return d
end

--- Print something that isn't a book's pages (a note, a drawing, the test page): the window, then `go()`.
function Print.ask(plugin, title, count, go)
    local function again() return Print.ask(plugin, title, count, go) end
    return Print.window(plugin, { title = title, count = count, again = again, print = go })
end

--- "3-5, 9" for a list of pages (pure).
function Print.rangeText(pages)
    local parts, i = {}, 1
    while i <= #pages do
        local j = i
        while pages[j + 1] == pages[j] + 1 do j = j + 1 end
        parts[#parts + 1] = j > i and (pages[i] .. "-" .. pages[j]) or tostring(pages[i])
        i = j + 1
    end
    return table.concat(parts, ", ")
end

--- Print, from a book: this page or pages chosen, the paper, sides, colour and copies, the printer.
--- `pages`: what's chosen (this page to begin with).
function Print.bookDialog(plugin, ui, pages)
    local total, cur = Print.bookPages(ui)
    if total < 1 then return info(_("This book has no pages to print."), 3) end
    local function again() return Print.bookDialog(plugin, ui, pages) end
    local this = not pages or (#pages == 1 and pages[1] == cur)
    local chosen = this and { cur } or pages
    local props = type(ui.doc_props) == "table" and ui.doc_props or {}
    local title = props.display_title or props.title
    if type(title) ~= "string" or title == "" then title = tostring(ui.document.file or ""):match("([^/]+)%.[^./]*$") or "Book" end
    return Print.window(plugin, {
        title = title, count = #chosen, again = again,
        what = { {
            { text = (this and "\u{2713} " or "") .. T(_("This page (%1)"), cur), callback = function() Print.bookDialog(plugin, ui, nil) end },
            { text = this and _("Pages…") or ("\u{2713} " .. T(_("Pages %1…"), Print.rangeText(chosen))),
                callback = function() Print.askPages(plugin, ui, total, cur, function(list) Print.bookDialog(plugin, ui, list or pages) end) end },
        } },
        print = function() Print.book(plugin, ui, chosen) end,
    })
end

function Print.askPages(plugin, ui, total, cur, chosen)
    local InputDialog = require("ui/widget/inputdialog")
    local d
    d = InputDialog:new{
        title = _("Pages to print"),
        description = T(_("Pages 1 to %1, as the book is laid out now. For example: %2-%3, or 3, 7-9. Up to %4 pages at a time."), total, cur, math.min(total, cur + 2), Print.MAX_PAGES),
        input = tostring(cur),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d); if chosen then chosen(nil) end end },
            { text = chosen and _("Choose") or _("Print"), is_enter_default = true, callback = function()
                local pages = Print.ranges(d:getInputText(), total)
                if not pages then return info(T(_("Give pages between 1 and %1, such as 3-5 or 2, 9."), total), 4) end
                if #pages > Print.MAX_PAGES then return info(T(_("That is %1 pages. Print up to %2 at a time."), #pages, Print.MAX_PAGES), 4) end
                UIManager:close(d)
                if chosen then return chosen(pages) end
                Print.book(plugin, ui, pages)
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- The quick panel's tile (a book open; Kindles on Wi-Fi).
function Print.tile(plugin, ui)
    if not (ui and ui.document) or not Print.available(plugin) then return nil end
    return { id = "print", icon = "print", label = _("Print"), full = true, run = function() Print.bookDialog(plugin, ui) end }
end

-- ------------------------------------------------------------------ Settings → General → Printing

function Print.settingsItems(plugin)
    local s = Print.store(plugin)
    local items = {
        {
            text_func = function() return Print.hasPrinter(plugin) and T(_("Printer: %1"), tostring(s.name or "?")) or _("Set up a printer") end,
            help_text = _("A printer on your Wi-Fi that prints over the network (IPP: AirPrint and IPP Everywhere printers do). GZreader looks for printers, or takes an address you type. Then print from a book (the quick panel's Print) or a note (its options)."),
            keep_menu_open = true,
            callback = function(menu)
                Print.find(plugin, function() if menu and menu.updateItems then menu:updateItems() end end)
            end,
        },
        {
            text_func = function() return T(_("Paper: %1"), Print.paperName(Print.paper(plugin).id)) end,
            sub_item_table = (function()
                local list = {}
                for _i, id in ipairs(Print.PAPER_ORDER) do
                    list[#list + 1] = { text = Print.paperName(id), checked_func = function() return Print.paper(plugin).id == id end, radio = true,
                        callback = function() s.paper = id; plugin:saveSoon() end }
                end
                return list
            end)(),
        },
    }
    if Print.colour() then
        items[#items + 1] = {
            text = _("Print in black and white"),
            help_text = _("Off: colour pages are printed in colour on a printer that prints colour."),
            checked_func = function() return s.grey == true end,
            callback = function() s.grey = s.grey ~= true; plugin:saveSoon() end,
        }
    end
    items[#items + 1] = {
        text = _("Print a test page"),
        enabled_func = function() return Print.hasPrinter(plugin) end,
        keep_menu_open = true,
        callback = function() Print.testPage(plugin) end,
    }
    items[#items + 1] = {
        text = _("Forget this printer"),
        enabled_func = function() return Print.hasPrinter(plugin) end,
        keep_menu_open = true,
        callback = function(menu)
            s.address, s.name, s.model, s.printer_paper, s.printer_color = nil, nil, nil, nil, nil
            plugin:saveSoon()
            Log.info("print: the printer was forgotten")
            if menu and menu.updateItems then menu:updateItems() end
        end,
    }
    return items
end

return Print
