-- A PDF in a note, a page at a time (gzreader_pdfview.lua), on a touch Kindle:
-- a note with a PDF of three pages (a link on page 1 to page 3, a red box) and
-- writing on page 2; the note's page shows page 1 with "Page 1 of 3" and ‹ ›
-- under it, › turns to page 2 (its writing on it), the link turns to page 3,
-- the writing isn't listed again as a picture, and closing lets the PDF go.
-- Then the same note on a colour screen (a colour canvas: pdf-note-colour.png).
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader run.sh pdf_in_note.lua <out>
-- GZ_EMU_PDF=<a PDF> shows that one instead (e.g. a planner book).
-- Checks go to <out>/pdf-in-note-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function fm() return require("apps/filemanager/filemanager").instance end
local function plugin() return fm() and fm().gzreader end
local function view()
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.memo and w.widget.pdfWidget then return w.widget end end
end

-- three pages: a link from page 1 to page 3, a red box on page 1
local function writePdf(path)
    local c1 = "BT /F1 40 Tf 72 700 Td (Page one) Tj ET 0.85 0.1 0.1 rg 72 420 220 140 re f BT /F1 24 Tf 72 300 Td (Go to page 3) Tj ET"
    local c2 = "BT /F1 40 Tf 72 700 Td (Page two) Tj ET 72 200 468 400 re S"
    local c3 = "BT /F1 40 Tf 72 700 Td (Page three) Tj ET"
    local objs = {
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R 5 0 R 7 0 R] /Count 3 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 9 0 R >> >> /Annots [10 0 R] >>",
        "<< /Length " .. #c1 .. " >>\nstream\n" .. c1 .. "\nendstream",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 6 0 R /Resources << /Font << /F1 9 0 R >> >> >>",
        "<< /Length " .. #c2 .. " >>\nstream\n" .. c2 .. "\nendstream",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 8 0 R /Resources << /Font << /F1 9 0 R >> >> >>",
        "<< /Length " .. #c3 .. " >>\nstream\n" .. c3 .. "\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        "<< /Type /Annot /Subtype /Link /Rect [72 290 300 330] /Border [0 0 0] /Dest [7 0 R /Fit] >>",
    }
    local out, offs = { "%PDF-1.4\n" }, {}
    local len = #out[1]
    for i, o in ipairs(objs) do
        offs[i] = len
        local chunk = i .. " 0 obj\n" .. o .. "\nendobj\n"
        out[#out + 1] = chunk
        len = len + #chunk
    end
    local xref = { "xref\n0 " .. (#objs + 1) .. "\n0000000000 65535 f \n" }
    for _i, o in ipairs(offs) do xref[#xref + 1] = string.format("%010d 00000 n \n", o) end
    out[#out + 1] = table.concat(xref)
    out[#out + 1] = "trailer\n<< /Size " .. (#objs + 1) .. " /Root 1 0 R >>\nstartxref\n" .. len .. "\n%%EOF\n"
    local f = io.open(path, "wb")
    f:write(table.concat(out))
    f:close()
end

local memo, pdf
local function pickOf(v, want)
    for i, p in ipairs(v.picks) do if p.pdf and want(p) then return i, p end end
end
local function shoot(E, name, colour)
    local Screen = require("device").screen
    local Blitbuffer = require("ffi/blitbuffer")
    local v = view()
    local out = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), colour and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    out:fill(Blitbuffer.COLOR_WHITE)
    v:paintTo(out, 0, 0)
    out:writePNG(E.out .. "/" .. name .. ".png")
    out:free()
end

add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local p = plugin()
    p.store.memos = { server = "https://notes.example.com", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    local Memos = require("gzreader_memos")
    local Notes = require("gzreader_notes")
    local PdfMarkup = require("gzreader_pdfmarkup")
    local own = os.getenv("GZ_EMU_PDF")
    local title = own and (own:match("([^/]+)%.pdf$") or "Planner") or "Chapter 3"
    pdf = { name = "attachments/pdf-in-note", filename = title .. ".pdf", type = "application/pdf" }
    local path = Memos.filePath(pdf)
    os.execute("mkdir -p '" .. path:match("^(.*)/[^/]*$") .. "'")
    if own then os.execute("cp '" .. own .. "' '" .. path .. "'") else writePdf(path) end
    -- writing on page 2: the page's picture with a stroke over it (as a drawing of it is saved)
    local writing = { name = "attachments/pdf-in-note-w2", filename = PdfMarkup.filename(pdf.filename, 2), type = "image/png" }
    local doc = PdfMarkup.open(path)
    local wpath = Memos.filePath(writing)
    doc.render(2, wpath, 1440)
    doc.close()
    local RenderImage = require("ui/renderimage")
    local bb = RenderImage:renderImageFile(wpath, false)
    if bb then
        local Blitbuffer = require("ffi/blitbuffer")
        for i = 0, 40 do
            bb:paintRect(150 + i * 18, math.floor(bb:getHeight() * 0.45 + 40 * math.sin(i / 3)), 22, 10, Blitbuffer.COLOR_BLACK)
        end
        bb:writePNG(wpath)
        bb:free()
    end
    memo = { name = "memos/pdf-in-note", content = "# " .. title .. "\n\n#planner", created = os.time(),
        attachments = { pdf, writing } }
    Notes.showNote(p, memo)
end, after = 2 })
add({ shot = "pdf-note-1", after = 0.5 })
add({ fn = function(E)
    local v = view()
    check(v ~= nil, "the note opened on its page")
    if not v then return end
    local page_i = pickOf(v, function(p) return p.page == 1 end)
    local next_i = pickOf(v, function(p) return p.step == 1 end)
    local prev_i = pickOf(v, function(p) return p.step == -1 end)
    local att_rows = 0
    for _i, p in ipairs(v.picks) do if p.att then att_rows = att_rows + 1 end end
    check(page_i and next_i and prev_i, "the PDF's page 1, with ‹ and › under it")
    check(att_rows == 0, "the page written on isn't listed as a picture, nor the PDF as a file (" .. att_rows .. " rows)")
    check(v.pdfview and v.pdfview.docs and next(v.pdfview.docs) ~= nil, "the PDF opened by the Kindle's MuPDF")
    v:pickIndex(next_i)
end, after = 1.5 })
add({ shot = "pdf-note-2-writing", after = 0.5 })
add({ fn = function(E)
    local v = view()
    local p = select(2, pickOf(v, function(q) return q.page ~= nil end))
    check(p and p.page == 2, "› turned to page 2")
    local key = pdf.name
    local shown = v.pdfview.shown[key]
    check(shown and shown.sig:match("^w:") ~= nil, "page 2 shows its writing (the page with the writing on it)")
    -- the link on page 1 (if this PDF has one): turns to its page
    v.pdfview:goTo(key, 1, 3)
    v:refresh()
    local links = v.pdfview:links(require("gzreader_memos").filePath(pdf), 1, nil)
    if not os.getenv("GZ_EMU_PDF") then
        check(#links == 1 and links[1].target.kind == "page" and links[1].target.page == 3, "page 1's link (to page 3) read")
        local PdfView = require("gzreader_pdfview")
        local b = links[1] and links[1].box
        local what = b and PdfView.tapAt(links, b.left + b.width / 2, b.top + b.height / 2)
        if what and what.link then v:followPdfLink(pdf, what.link.target, 3) end
    elseif links[1] then
        v:followPdfLink(pdf, links[1].target, 99)
    end
end, after = 1.5 })
add({ shot = "pdf-note-3-link", after = 0.5 })
add({ fn = function(E)
    local v = view()
    local p = select(2, pickOf(v, function(q) return q.page ~= nil end))
    if not os.getenv("GZ_EMU_PDF") then check(p and p.page == 3, "the link turned to page 3") end
    -- in colour (a colour Kindle): the same note drawn on a colour canvas
    local Colour = require("gzreader_colour")
    local real = Colour.enabled
    Colour.enabled = function() return true end
    v:onClose()
    check(v.pdfview == nil, "closing the note let its PDF go")
    v = require("gzreader_notes").showNote(plugin(), memo)
    shoot(E, "pdf-note-colour", true)
    local bb = v.pdfview and v.pdfview.shown[pdf.name] and v.pdfview.shown[pdf.name].bb
    local Blitbuffer = require("ffi/blitbuffer")
    check(bb and bb:getType() == Blitbuffer.TYPE_BBRGB32, "on a colour Kindle the page is drawn in colour")
    v:onClose()
    Colour.enabled = real
    local f = io.open(E.out .. "/pdf-in-note-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
    for _k, l in ipairs(lines) do E.say("check", l) end
end, after = 1 })
return s
