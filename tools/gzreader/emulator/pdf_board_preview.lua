-- A planner (a note with only a PDF) on the Notes board: its first page as
-- its picture, as a drawing's is, made on the Kindle from the PDF.
--   python3 -I demo/mock_memos.py 18090 --sample &
--   GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader run.sh pdf_board_preview.lua <out>
-- GZ_EMU_PDF=<a PDF> uses that one (e.g. a planner book).
-- Checks go to <out>/pdf-board-preview-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function plugin() local fm = require("apps/filemanager/filemanager").instance; return fm and fm.gzreader end
local memo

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

add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local p = plugin()
    p.store.memos = { server = "http://127.0.0.1:18090", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    local Memos = require("gzreader_memos")
    local c = Memos:new(p.store.memos)
    local path = E.out .. "/planner.pdf"
    local own = os.getenv("GZ_EMU_PDF")
    if own then os.execute("cp '" .. own .. "' '" .. path .. "'") else writePdf(path) end
    memo = c:create("# Daily planner December 2026\n\n#planner", "PRIVATE")
    local att = memo and c:uploadAttachment(path, "Daily planner December 2026.pdf", memo.name, "application/pdf")
    check(memo and att, "a planner note in Memos (only a PDF)")
    local Notes = require("gzreader_notes")
    Notes.setView(p, "columns", "two")
    Notes.setView(p, "display", "compact")
    Notes.show(p)
end, after = 8 })
add({ fn = function(E)
    local Notes = require("gzreader_notes")
    local Memos = require("gzreader_memos")
    local lfs = require("libs/libkoreader-lfs")
    local m
    for _i, n in ipairs(Notes.notes or {}) do if n.name == memo.name then m = n end end
    local pv = m and Notes.pictureAttachments(m)[1]
    check(pv and pv.preview_of ~= nil, "the planner's picture on the board: its PDF's first page")
    check(pv and lfs.attributes(Memos.filePath(pv), "mode") == "file", "…made on the Kindle (" .. tostring(pv and Memos.filePath(pv)) .. ")")
end, after = 1 })
add({ shot = "board-planner-preview", after = 1 })
add({ fn = function(E)
    local f = io.open(E.out .. "/pdf-board-preview-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
    for _k, l in ipairs(lines) do E.say("check", l) end
end, after = 0.5 })
return s
