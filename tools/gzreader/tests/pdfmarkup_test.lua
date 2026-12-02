-- Write on a PDF (gzreader_pdfmarkup.lua), as the Memos fork does: every
-- page of it, each PDF page as a drawing page's background (a locked
-- picture, as Memos keeps one), made when it's first shown, smaller when
-- its picture is too big; the writing named for the PDF and the page and
-- put right after the PDF; the drawing screen taking such pages and
-- letting go of the ones it isn't showing.
--   luajit pdfmarkup_test.lua <gzreader.koplugin> <tests lib> <koreader base> <work dir>
local PLUGIN, LIB, KOROOT, WORK = arg[1], arg[2], arg[3], arg[4]
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. KOROOT .. "/?.lua;" .. package.path
os.execute("mkdir -p '" .. WORK .. "'")

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

local dkjson = require("dkjson")
package.preload["json"] = function()
    return { decode = function(s) local v, _, err = dkjson.decode(s); if err then error(err) end; return v end,
        encode = function(v) return dkjson.encode(v) end }
end
package.preload["gettext"] = package.preload["gettext"] or function() return function(t) return t end end
package.preload["libs/libkoreader-lfs"] = package.preload["libs/libkoreader-lfs"] or function()
    return { attributes = function() return nil end, dir = function() return function() end end }
end

local PdfMarkup = require("gzreader_pdfmarkup")
local Notepaper = require("gzreader_notepaper")
local Sketch = require("gzreader_sketch")
local Drawing = require("gzreader_drawing")

local function readAll(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function exists(p) local f = io.open(p, "rb"); if f then f:close() end; return f ~= nil end

print("== which attachments are PDFs")
;(function()
    check(PdfMarkup.isPdf({ type = "application/pdf", filename = "x" }) and PdfMarkup.isPdf({ filename = "Report.PDF" })
        and not PdfMarkup.isPdf({ type = "image/png", filename = "a.png" }) and not PdfMarkup.isPdf(nil),
        "a PDF by its type or its file name; a picture isn't one")
end)()

print("== the writing's names, as the Memos fork's (lib/pdfMarkup.ts)")
;(function()
    check(PdfMarkup.filename("plan.pdf", 4) == "plan.pdf.p4.canvas.png", "page 4 of plan.pdf: plan.pdf.p4.canvas.png")
    check(PdfMarkup.pageOf("plan.pdf", "plan.pdf.p4.canvas.png") == 4 and PdfMarkup.pageOf("plan.pdf", "plan.pdf.p12.CANVAS.PNG") == 12
        and PdfMarkup.pageOf("My plan.pdf", "My plan.pdf.P3.canvas.png") == 3, "its page read back (any case of .canvas.png, a space in the name)")
    check(PdfMarkup.pageOf("plan.pdf", "other.pdf.p4.canvas.png") == nil and PdfMarkup.pageOf("plan.pdf", "plan.pdf.p0.canvas.png") == nil
        and PdfMarkup.pageOf("plan.pdf", "plan.pdf.p04.canvas.png") == nil and PdfMarkup.pageOf("plan.pdf", "plan.pdf.p123456.canvas.png") == nil
        and PdfMarkup.pageOf("plan.pdf", "drawing-20261129-101010.canvas.png") == nil and PdfMarkup.pageOf("plan.pdf", nil) == nil,
        "not another PDF's, not page 0, no leading zero, at most five digits, not an ordinary drawing")
    local pdf = { name = "attachments/pdf", filename = "plan.pdf", type = "application/pdf" }
    local atts = { pdf,
        { name = "attachments/w4", filename = "plan.pdf.p4.canvas.png" },
        { name = "attachments/w4b", filename = "plan.pdf.p4.canvas.png" },
        { name = "attachments/w1", filename = "plan.pdf.p1.canvas.png" },
        { name = "attachments/link", filename = "plan.pdf.p2.canvas.png", link = "https://example.com/x.png" },
        { name = "attachments/own", filename = "drawing-20261129-101010.canvas.png" } }
    local w = PdfMarkup.written(pdf, atts)
    check(w[4] and w[4].name == "attachments/w4" and w[1].name == "attachments/w1" and w[2] == nil and w[3] == nil,
        "the writing by page: the first of a page's, not a link")
    check(PdfMarkup.isWriting(atts[2], atts) and PdfMarkup.isWriting(atts[4], atts) and not PdfMarkup.isWriting(atts[6], atts)
        and not PdfMarkup.isWriting(atts[5], atts) and not PdfMarkup.isWriting(pdf, atts)
        and not PdfMarkup.isWriting(atts[2], { atts[2] }), "writing on one of the note's PDFs (not without the PDF, not an ordinary drawing)")
end)()

print("== the writing right after its PDF, in page order (the fork's placeMarkups)")
;(function()
    local function a(name, filename) return { name = name, filename = filename } end
    local atts = { a("own", "drawing.canvas.png"), a("w3", "p.pdf.p3.canvas.png"), a("pdf", "p.pdf"), a("photo", "a.jpg"), a("w1", "p.pdf.p1.canvas.png") }
    local got = PdfMarkup.order(atts, "pdf", { "p.pdf.p1.canvas.png", "p.pdf.p3.canvas.png" })
    check(got and table.concat(got, ",") == "own,pdf,w1,w3,photo", "the PDF's writing moves right after it, in page order; the rest stay as they were")
    check(PdfMarkup.order({ atts[1], atts[3], atts[5], atts[2], atts[4] }, "pdf", { "p.pdf.p1.canvas.png", "p.pdf.p3.canvas.png" }) == nil,
        "already in that order: nothing to change")
    local gone = PdfMarkup.order({ a("x", "x.png"), a("w1", "p.pdf.p1.canvas.png"), a("y", "y.png") }, "pdf", { "p.pdf.p1.canvas.png" })
    check(gone and table.concat(gone, ",") == "x,y,w1", "the PDF not on the note: the writing at the end")
end)()

print("== the page's picture size")
;(function()
    local z, w, h = PdfMarkup.fit(612, 792)
    check(math.abs(z - 1440 / 792) < 1e-9 and h == 1440 and w == 1113, "a letter page: 1113 x 1440, as the notepapers")
    local lw, lh = select(2, PdfMarkup.fit(842, 595, 1000))
    check(lw == 1000 and lh == 707, "a landscape page fits its long side")
end)()

-- a stand-in for MuPDF: pages of 612 x 792 points; writePNG copies a real PNG
local FIXTURE = LIB .. "/../media/memos-drawing.canvas.png" -- (a PNG that isn't a notepaper)
local BIG = WORK .. "/big.png"
do -- a "PNG" over the size limit (a real header, padding after it)
    local f = io.open(BIG, "wb")
    f:write(readAll(FIXTURE)); f:write(string.rep("\0", PdfMarkup.MAX_BYTES + 10)); f:close()
end
local log = { sides = {}, closed = 0, pages_closed = 0 }
local function fakeMupdf(opts)
    opts = opts or {}
    package.loaded["ffi/mupdf"] = {
        openDocument = function(path)
            if opts.fail_open then error("cannot open") end
            log.opened = path
            return {
                setColorRendering = function(_d, on) log.colour_asked = on end,
                needsPassword = function() return opts.password == true end,
                getPages = function() return opts.count or 3 end,
                openPage = function(_d, n)
                    if opts.bad_page == n then error("cannot open page") end
                    return {
                        getSize = function(_p, dc) return 612 * dc.zoom, 792 * dc.zoom end,
                        draw_new = function(_p, dc, w, h)
                            log.sides[#log.sides + 1] = math.max(w, h)
                            log.zoom = dc.zoom
                            return { writePNG = function(_b, out_path)
                                local src = (opts.big_until and #log.sides <= opts.big_until) and BIG or FIXTURE
                                local f = io.open(out_path, "wb"); f:write(readAll(src)); f:close()
                            end, free = function() end }
                        end,
                        close = function() log.pages_closed = log.pages_closed + 1 end,
                    }
                end,
                close = function() log.closed = log.closed + 1 end,
            }
        end,
    }
    package.loaded["ffi/drawcontext"] = { new = function()
        return { zoom = 1, setZoom = function(self, z) self.zoom = z end }
    end }
end

print("== every page of the PDF, each made when it's first shown")
;(function()
    fakeMupdf()
    local doc = PdfMarkup.open("/x/a.pdf")
    check(doc and doc.count == 3 and log.opened == "/x/a.pdf", "opened: its page count")
    doc.close()
    log.sides, log.closed = {}, 0
    local pdf = { name = "attachments/pdf", filename = "a.pdf", type = "application/pdf" }
    local w2 = { name = "attachments/w2", filename = "a.pdf.p2.canvas.png" }
    local pages, close, count = PdfMarkup.sheet("/x/a.pdf", pdf, { pdf, w2 }, WORK)
    check(pages and #pages == 3 and count == 3 and #log.sides == 0 and log.closed == 0,
        "a page for each page of the PDF, none rendered yet, the PDF kept open")
    check(pages[2].att == w2 and pages[2].filename == w2.filename and pages[2].load == nil and pages[2].pdf_page == 2,
        "a page with writing already: that drawing (brought back)")
    check(pages[1].load and pages[3].load and pages[1].pdf_page == 1 and pages[1].save_as == "a.pdf.p1.canvas.png"
        and pages[3].save_as == "a.pdf.p3.canvas.png" and pages[2].save_as == "a.pdf.p2.canvas.png",
        "the others made when shown; each saved under the PDF's name and its page")
    local scene = pages[3].load()
    check(scene and #log.sides == 1 and log.sides[1] == 1440 and math.abs(log.zoom - 1440 / 792) < 1e-9 and log.closed == 0,
        "shown: that page rendered at Memos' picture size (1440 on the long side), the PDF still open")
    check(not exists(WORK .. "/pdf-page-3.png"), "the picture made on the way is gone")
    close()
    check(log.closed == 1, "closed when the drawing screen closes")
    local bg = scene.elements[1]
    check(#scene.elements == 1 and bg.type == "image" and bg.locked == true and bg.x == 0 and bg.y == 0
        and bg.width == 1113 and bg.height == 1440, "the page: a locked picture at (0, 0) at its size (a background, as Memos keeps one)")
    local file = scene.files[bg.fileId]
    check(file and file.mimeType == "image/png" and file.dataURL == "data:image/png;base64,"
        .. require("ffi/sha2").bin_to_base64(readAll(FIXTURE)), "its pixels in the drawing's files, as a data URL")
    check(Notepaper.isBackground(scene, bg) and Notepaper.background(scene) == bg, "…read as the page's background")
    local canvas = { x = 0, y = 52, w = 1072, h = 1396 }
    local sk = Sketch.fromScene(scene, { canvas = canvas, per_unit = 1 })
    local r = sk:pageRect()
    check(sk:isEmpty() and r and r.w <= canvas.w and r.h <= canvas.h and r.h > canvas.h * 0.9,
        "on the drawing screen: the page fills the screen, nothing drawn yet (left blank: not kept)")
    check(sk:paper() == "other", "…and it's not one of the notepapers")
    -- a stroke over it: kept, with the PDF's page still under it
    local t = 0
    for _i, f in ipairs({ { slot = 0, id = 10, x = 200, y = 300, tool = 0 }, { slot = 0, id = 10, x = 260, y = 340, tool = 0 },
        { slot = 0, id = 10, x = 320, y = 400, tool = 0 }, { slot = 0, id = -1, x = 0, y = 0, tool = 0 } }) do
        sk:frame({ f }, t); t = t + 0.02
    end
    check(not sk:isEmpty(), "drawn on: kept")
    local out = sk:scene()
    local kinds = {}
    for _i, el in ipairs(out.elements) do kinds[#kinds + 1] = el.type end
    check(table.concat(kinds, ",") == "image,freedraw" and out.files[bg.fileId] ~= nil
        and Drawing.decode(Drawing.encode(out)).files[bg.fileId].dataURL == file.dataURL,
        "the drawing saved: the PDF's page under the ink, its pixels kept")
end)()

print("== a colour PDF stays in colour")
;(function()
    fakeMupdf()
    log.colour_asked = nil
    local doc = PdfMarkup.open("/x/a.pdf")
    local scene, _size, colour = PdfMarkup.page(doc, 1, WORK)
    doc.close()
    check(scene and log.colour_asked == true and colour == false,
        "MuPDF is asked to draw in colour (it drew grey: a colour PDF marked up was grey in Memos); a buffer that isn't colour is written as before")
    local okb, Blitbuffer = pcall(require, "ffi/blitbuffer")
    if okb and Blitbuffer and Blitbuffer.TYPE_BBRGB32 then
        local function page(paint)
            local bb = Blitbuffer.new(40, 30, Blitbuffer.TYPE_BBRGB32)
            bb:fill(Blitbuffer.ColorRGB32(255, 255, 255, 255))
            paint(bb)
            return bb
        end
        -- (the PNG writer stood in for: what it's given is what's checked)
        local got
        local real_png = package.loaded["ffi/png"]
        package.loaded["ffi/png"] = { encodeToFile = function(path, mem, w, h, n)
            got = { path = path, w = w, h = h, n = n, at = function(x, y, k) return mem[(y * w + x) * n + k] end }
            return true
        end }
        local red = page(function(bb) bb:paintRectRGB32(5, 5, 10, 10, Blitbuffer.ColorRGB32(220, 30, 30, 255)) end)
        local c1 = PdfMarkup.writePage(red, WORK .. "/red.png")
        check(c1 == true and got and got.n == 3 and got.w == 40 and got.h == 30 and got.path == WORK .. "/red.png",
            "a page with colour on it: a colour picture, the page's size")
        check(got and got.at(7, 7, 0) == 220 and got.at(7, 7, 1) == 30 and got.at(7, 7, 2) == 30 and got.at(0, 0, 0) == 255 and got.at(0, 0, 2) == 255,
            "…its colours as the PDF's (red stays red, the paper white)")
        got = nil
        local swapped = PdfMarkup.writePage(red, WORK .. "/bgr.png", true)
        check(swapped == true and got and got.at(7, 7, 0) == 30 and got.at(7, 7, 2) == 220, "drawn blue first (a screen that wants it so): turned back")
        red:free()
        got = nil
        local grey = page(function(bb) bb:paintRectRGB32(5, 5, 10, 10, Blitbuffer.ColorRGB32(90, 90, 90, 255)) end)
        local c2 = PdfMarkup.writePage(grey, WORK .. "/grey.png")
        check(c2 == false and got and got.n == 1 and got.at(7, 7, 0) == 90 and got.at(0, 0, 0) == 255,
            "a page of black, white and greys: a grey picture (a third the data), as before")
        grey:free()
        got = nil
        local tint = page(function(bb) bb:paintRectRGB32(5, 5, 10, 10, Blitbuffer.ColorRGB32(250, 246, 240, 255)) end)
        check(PdfMarkup.writePage(tint, WORK .. "/tint.png") == false and got and got.n == 1, "a faint tint (a scan's paper) isn't colour")
        tint:free()
        package.loaded["ffi/png"] = real_png
    else
        print("  (no ffi/blitbuffer here: the picture's own checks skipped)")
    end
    check(PdfMarkup.MAX_BYTES_COLOR > PdfMarkup.MAX_BYTES, "a colour picture may be bigger before it's rendered smaller")
end)()

print("== a page too big, a PDF that can't be used")
;(function()
    local pdf = { name = "attachments/pdf", filename = "a.pdf" }
    fakeMupdf({ big_until = 2 })
    log.sides = {}
    local doc = PdfMarkup.open("/x/scan.pdf")
    local scene, size = PdfMarkup.page(doc, 1, WORK)
    doc.close()
    check(scene and #log.sides == 3 and log.sides[2] < log.sides[1] and log.sides[3] < log.sides[2]
        and size <= PdfMarkup.MAX_BYTES, "a picture over the limit: rendered smaller until it fits")
    fakeMupdf({ password = true })
    local p, why = PdfMarkup.sheet("/x/locked.pdf", pdf, {}, WORK)
    check(p == nil and why == "password" and PdfMarkup.message(why):find("password") ~= nil, "a PDF with a password: said so")
    fakeMupdf({ fail_open = true })
    p, why = PdfMarkup.sheet("/x/broken.pdf", pdf, {}, WORK)
    check(p == nil and why == "open", "a file MuPDF can't open: said so")
    fakeMupdf({ bad_page = 2 })
    local pages, close = PdfMarkup.sheet("/x/a.pdf", pdf, {}, WORK)
    local s2, err = pages[2].load()
    check(s2 == nil and tostring(err):match("^render") and not exists(WORK .. "/pdf-page-2.png") and pages[1].load() ~= nil,
        "a page that can't be drawn: nothing made for it, said why (the drawing screen shows it blank), the others still made")
    close()
    fakeMupdf({ count = 0 })
    p, why = PdfMarkup.open("/x/empty.pdf")
    check(p == nil and why == "empty", "a PDF without pages: said so")
end)()

print("== the drawing screen: a PDF's pages made when shown, written down and let go when left")
;(function()
    local dsrc = readAll(PLUGIN .. "/gzreader_drawscreen.lua")
    check(dsrc:find("if p.load and not (p.path or p.att) then", 1, true) ~= nil
        and dsrc:find("load = p.load, pdf_page = p.pdf_page, save_as = p.save_as, links = p.links }", 1, true) ~= nil
        and dsrc:find("if p.save_as then filename = p.save_as end", 1, true) ~= nil,
        "a page made from the PDF when it's first shown; saved under the PDF's name and its page")
    check(dsrc:find("if self.sheet and self.page and self.page ~= p and not self._closed and not self._saving then self:leaveSheetPage(self.page) end", 1, true) ~= nil
        and dsrc:find("if self.sheet then after = #self.pages end", 1, true) ~= nil
        and dsrc:find("if self.sheet and self.sheet.close then pcall(self.sheet.close)", 1, true) ~= nil,
        "turning the page leaves the last one (not while Done saves); a page of your own after the PDF's; the PDF closed at the end")
    -- leaveSheetPage and release, cut out of the source and run on stand-ins
    local function cut(name)
        local from = dsrc:find("function DrawScreen:" .. name .. "(", 1, true)
        local to = dsrc:find("\nend\n", from, true)
        return dsrc:sub(from, to + 4)
    end
    local DS = { SHEET_HELD = 2 }
    local env = setmetatable({ DrawScreen = DS, Log = { warn = function() end } }, { __index = _G })
    env.PicCache = require("gzreader_piccache")
    assert(load(cut("freePictures") .. cut("release") .. cut("leaveSheetPage"), "leave", "t", env))()
    local freed = 0
    local function sketch(empty) return { isEmpty = function() return empty end } end
    local function bb() return { free = function() freed = freed + 1 end } end
    local saved = {}
    local screen = setmetatable({ save = function(self) saved[#saved + 1] = self.page.save_as; return { path = "/d/" .. self.page.save_as .. ".x", filename = self.page.save_as } end },
        { __index = DS })
    local pages = {}
    for n = 1, 5 do pages[n] = { pdf_page = n, save_as = "a.pdf.p" .. n .. ".canvas.png", load = function() end } end
    screen.pages = pages
    -- page 1 written on, then left
    pages[1].sketch, pages[1].modified, pages[1].pictures = sketch(false), true, { bg = bb() }
    screen.page = pages[1]
    screen:leaveSheetPage(pages[1])
    check(saved[1] == "a.pdf.p1.canvas.png" and pages[1].path == "/d/a.pdf.p1.canvas.png.x" and pages[1].filename == "a.pdf.p1.canvas.png"
        and pages[1].changed == true and not pages[1].modified and pages[1].sketch == nil and freed == 1,
        "a page written on, left: written down under its name (sent at Done), its picture let go")
    -- pages 2, 3, 4 only looked at
    for n = 2, 4 do
        pages[n].sketch = sketch(true)
        screen.page = pages[n]
        screen:leaveSheetPage(pages[n])
    end
    check(pages[2].sketch == nil and pages[3].sketch ~= nil and pages[4].sketch ~= nil and #saved == 1,
        "pages only looked at: the last " .. DS.SHEET_HELD .. " kept, older ones let go (made again when shown), nothing saved")
    -- a page whose writing was rubbed out: stays as it is (Done takes it off the note)
    pages[5].sketch, pages[5].modified = sketch(true), true
    screen.page = pages[5]
    screen:leaveSheetPage(pages[5])
    check(pages[5].sketch ~= nil and pages[5].modified and #saved == 1, "a page rubbed out to nothing: kept for Done (taken off the note there)")
    local gsrc = readAll(PLUGIN .. "/gzreader_drawpages.lua")
    check(gsrc:find("if ds.sheet then", 1, true) ~= nil and gsrc:find("Add a page at the end", 1, true) ~= nil,
        "the pages view of a PDF: Open, or a page of your own at the end (its pages stay as the PDF has them)")
    local esrc = readAll(PLUGIN .. "/gzreader_noteeditor.lua")
    check(esrc:find("extra_pages", 1, true) == nil, "the note editor no longer puts a PDF's pages among the note's drawings")
end)()

print("== the drawing screen: a notebook's paper read once for its pages")
;(function()
    local PC = require("gzreader_piccache")
    local c = PC.new(2)
    local a, b, d = { n = "a" }, { n = "b" }, { n = "d" }
    check(PC.get(c, "paper-1", "10x20") == nil and #PC.put(c, "paper-1", "10x20", a) == 0 and PC.get(c, "paper-1", "10x20") == a
        and PC.get(c, "paper-1", "20x40") == nil and PC.get(c, "paper-2", "10x20") == nil and PC.has(c, a) and not PC.has(c, b),
        "kept pictures: found again by what they are and their size")
    PC.put(c, "paper-2", "10x20", b)
    PC.get(c, "paper-1", "10x20") -- (used again: now the newest)
    local out = PC.put(c, "paper-3", "10x20", d)
    check(#out == 1 and out[1] == b and PC.has(c, a) and PC.has(c, d) and not PC.has(c, b),
        "kept pictures: at most " .. c.max .. "; the one not used for longest falls out, handed back to be freed")
    local again = PC.put(c, "paper-3", "10x20", { n = "d2" })
    check(#again == 1 and again[1] == d and #c.list == 2, "kept pictures: one put again replaces the old, which is handed back")
    local all = PC.clear(c)
    check(#all == 2 and #c.list == 0, "kept pictures: cleared at the end, all handed back")

    -- DrawScreen:picture, cut out of the source and run on stand-ins
    local dsrc = readAll(PLUGIN .. "/gzreader_drawscreen.lua")
    local function cut(name)
        local from = dsrc:find("function DrawScreen:" .. name .. "(", 1, true)
        local to = dsrc:find("\nend\n", from, true)
        return dsrc:sub(from, to + 4)
    end
    local reads, freed = 0, 0
    local DS = { DIAG_REDRAWS = 0, clock = function() return 0 end }
    local env = setmetatable({ DrawScreen = DS, PicCache = PC, Log = { warn = function() end, info = function() end },
        require = function(name)
            if name == "gzreader_b64" then return { decode = function(x) return x end } end
            if name == "ui/renderimage" then
                return { renderImageData = function(_s, _data, _n, _a, w, h)
                    reads = reads + 1
                    return { getWidth = function() return w end, getHeight = function() return h end, free = function() freed = freed + 1 end }
                end }
            end
            return require(name)
        end }, { __index = _G })
    assert(load(cut("freePictures") .. cut("isPaper") .. cut("picture"), "picture", "t", env))()
    local ids = 0
    local function page(paper, extra)
        ids = ids + 1
        local el = { type = "image", locked = true, fileId = "f" .. ids }
        local files = { [el.fileId] = { dataURL = "data:image/png;base64," .. paper } }
        local locked = { el }
        local ex
        if extra then
            ex = { type = "image", locked = true, fileId = "x" .. ids }
            files[ex.fileId] = { dataURL = "data:image/png;base64," .. extra }
            locked[2] = ex
        end
        return { el = el, ex = ex, sketch = { locked = locked, base = { files = files } } }
    end
    local screen = setmetatable({ pages = {} }, { __index = DS })
    local function show(p) screen.page, screen.sketch = p, p.sketch end
    local p1, p2, p3 = page("LINED"), page("LINED"), page("GRID", "PHOTO")
    screen.pages = { p1, p2, p3 }
    show(p1)
    local bb1 = screen:picture(p1.el, 100, 140)
    check(bb1 and reads == 1 and screen:picture(p1.el, 100, 140) == bb1 and reads == 1, "a page's paper: read once for the page")
    show(p2)
    check(screen:picture(p2.el, 100, 140) == bb1 and reads == 1, "the next page on the same paper (its own file of it): not read again")
    show(p3)
    local bb3 = screen:picture(p3.el, 100, 140)
    local photo = screen:picture(p3.ex, 50, 50)
    check(bb3 ~= bb1 and reads == 3 and not PC.has(screen.papers, photo) and PC.has(screen.papers, bb3) and PC.has(screen.papers, bb1),
        "another paper is read and kept too; a picture that isn't the paper is the page's own")
    screen:freePictures(p3)
    check(freed == 1 and p3.pictures == nil and PC.has(screen.papers, bb3), "a page let go: its own pictures freed, the kept papers left")
    -- a third paper: the oldest kept one falls out, forgotten by the pages that showed it
    local p4 = page("DOTS")
    screen.pages[4] = p4
    show(p3); screen:picture(p3.el, 100, 140)
    show(p1); screen:picture(p1.el, 100, 140) -- (LINED used again: GRID is now the oldest)
    show(p4)
    screen:picture(p4.el, 100, 140)
    check(freed == 2 and next(p3.pictures) == nil and not PC.has(screen.papers, bb3) and PC.has(screen.papers, bb1),
        "a third paper: the one not shown for longest is freed, and the page that showed it reads it again next time")
    -- writing on a PDF: every page its own picture, none kept for the drawing
    local s2 = setmetatable({ pages = {}, sheet = {} }, { __index = DS })
    local q = page("PDFPAGE")
    s2.pages, s2.page, s2.sketch = { q }, q, q.sketch
    s2:picture(q.el, 100, 140)
    check(s2.papers == nil, "a PDF's pages aren't kept for the drawing (each is its own)")
    check(dsrc:find("for _i, bb in ipairs(PicCache.clear(self.papers)) do bb:free() end", 1, true) ~= nil, "the kept papers freed when the drawing closes")
    check(dsrc:find('read_s and string.format(", read in %.0f ms, drawn in %.0f ms"', 1, true) ~= nil,
        "the log (diagnostics on) says how long a page took to read and to draw")
end)()

print("== a PDF's links, as the fork reads them (lib/pdfLinks.ts)")
;(function()
    local server = "https://notes.example.com"
    local function same(a, b)
        if type(a) ~= type(b) then return false end
        if type(a) ~= "table" then return a == b end
        for k, v in pairs(a) do if not same(v, b[k]) then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
        return true
    end
    check(same(PdfMarkup.target("https://notes.example.com/memos/AbC_9-x", server), { kind = "memo", uid = "AbC_9-x" })
        and same(PdfMarkup.target("/memos/abc", server), { kind = "memo", uid = "abc" })
        and same(PdfMarkup.target("HTTPS://Notes.Example.com/memos/abc/", server), { kind = "memo", uid = "abc" }),
        "a note of your Memos (its address, or /memos/<uid>): opens in Notes")
    check(same(PdfMarkup.target("https://other.example.com/memos/abc", server), { kind = "url", url = "https://other.example.com/memos/abc" })
        and same(PdfMarkup.target("mailto:someone@example.com", server), { kind = "url", url = "mailto:someone@example.com" })
        and same(PdfMarkup.target("https://notes.example.com/explore", server), { kind = "url", url = "https://notes.example.com/explore" })
        and same(PdfMarkup.target("https://example.com/x", nil), { kind = "url", url = "https://example.com/x" }),
        "another site, a mail address, another page of your Memos: an address")
    check(PdfMarkup.target("javascript:alert(1)", server) == nil and PdfMarkup.target("file:///etc/hosts", server) == nil
        and PdfMarkup.target("", server) == nil and PdfMarkup.target(nil, server) == nil and PdfMarkup.target("notes.txt", server) == nil,
        "anything else (javascript:, file:, nothing): dropped")
    local raw = {
        { x0 = 61.2, y0 = 79.2, x1 = 244.8, y1 = 118.8, page = 2 }, -- (to page 3)
        { x0 = 300, y0 = 700, x1 = 400, y1 = 720, uri = "https://example.com/page" },
        { x0 = 300, y0 = 740, x1 = 400, y1 = 760, uri = "/memos/abc123" },
        { x0 = 10, y0 = 10, x1 = 20, y1 = 20, uri = "javascript:alert(1)" },
        { x0 = 10, y0 = 10, x1 = 20, y1 = 20, page = 9 }, -- (past the end)
        { x0 = 5, y0 = 5, x1 = 5, y1 = 30, page = 0 }, -- (no width)
    }
    local links = PdfMarkup.links(raw, 612, 792, 3, server)
    check(#links == 3 and links[1].target.kind == "page" and links[1].target.page == 3 and links[2].target.kind == "url"
        and links[3].target.kind == "memo" and links[3].target.uid == "abc123",
        "a page's links: to page 3, an address, a note; a javascript: link, one past the end and one with no area left out")
    local b = links[1].box
    check(math.abs(b.left - 0.1) < 1e-9 and math.abs(b.top - 0.1) < 1e-9 and math.abs(b.width - 0.3) < 1e-9 and math.abs(b.height - 0.05) < 1e-9,
        "its area as fractions of the page, from the top left (as the fork lays its links over the page)")
    check(PdfMarkup.linkAt(links, 0.25, 0.12) == links[1] and PdfMarkup.linkAt(links, 0.41, 0.12) == nil
        and PdfMarkup.linkAt(links, 0.41, 0.12, 0.02) == links[1] and PdfMarkup.linkAt(links, 0.9, 0.9) == nil,
        "a tap on a link finds it, a little beside it with room to spare, nowhere else nothing")
    local inner = { box = { left = 0.15, top = 0.11, width = 0.05, height = 0.02 }, target = { kind = "page", page = 2 } }
    check(PdfMarkup.linkAt({ links[1], inner }, 0.16, 0.115) == inner, "links inside one another: the smaller (a tab on an index)")
    -- through MuPDF: the page's links and its size
    fakeMupdf()
    local real_open = package.loaded["ffi/mupdf"].openDocument
    package.loaded["ffi/mupdf"].openDocument = function(path)
        local d = real_open(path)
        local open_page = d.openPage
        d.openPage = function(dd, n)
            local pg = open_page(dd, n)
            pg.getPageLinks = function() return n == 1 and raw or {} end
            return pg
        end
        return d
    end
    local pdf = { name = "attachments/pdf", filename = "a.pdf" }
    local pages, close = PdfMarkup.sheet("/x/a.pdf", pdf, {}, WORK, server)
    local l1, l2 = pages[1].links(), pages[2].links()
    check(#l1 == 3 and l1[1].target.page == 3 and l1[3].target.kind == "memo" and #l2 == 0,
        "each sheet page reads its own links from the PDF (your Memos' address passed on)")
    close()
end)()

print("== a finger's tap on a PDF page (a pen Kindle: fingers don't draw)")
;(function()
    local canvas = { x = 0, y = 52, w = 1072, h = 1396 }
    local scene = Drawing.newScene()
    local sk = Sketch.fromScene(scene, { canvas = canvas, per_unit = 1, pen_only = true, tap_slop = 12 })
    local function finger(points, t)
        local outs = {}
        for i, pt in ipairs(points) do outs[#outs + 1] = sk:frame({ { slot = 1, id = 20, x = pt[1], y = pt[2], tool = 0 } }, t + i * 0.02) end
        outs[#outs + 1] = sk:frame({ { slot = 1, id = -1, x = 0, y = 0, tool = 0 } }, t + 1)
        local taps = {}
        for _i, o in ipairs(outs) do for _j, tp in ipairs(o.taps or {}) do taps[#taps + 1] = tp end end
        return taps
    end
    check(#finger({ { 300, 400 }, { 302, 401 } }, 0) == 0, "not writing on a PDF: a finger on the page does nothing")
    sk.finger_taps = true
    local taps = finger({ { 300, 400 }, { 302, 401 } }, 10)
    check(#taps == 1 and taps[1].x == 300 and taps[1].y == 400 and taps[1].link, "writing on a PDF: a finger's tap is a tap (its links)")
    check(#finger({ { 300, 400 }, { 360, 470 } }, 20) == 0 and #sk:live() == 0, "…a finger that moves isn't, and draws nothing either")
end)()

print("== the drawing screen follows a PDF's links")
;(function()
    local dsrc = readAll(PLUGIN .. "/gzreader_drawscreen.lua")
    local function cut(name)
        local from = dsrc:find("function DrawScreen:" .. name .. "(", 1, true)
        local to = dsrc:find("\nend\n", from, true)
        return dsrc:sub(from, to + 4)
    end
    local DS = { LINK_SPARE = 6 }
    local logged = {}
    local env = setmetatable({ DrawScreen = DS, S = function(px) return px end,
        Log = { enabled = true, info = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end } }, { __index = _G })
    assert(load(cut("pageLinks") .. cut("linkAt") .. cut("followLink"), "links", "t", env))()
    local opened, shown = nil, nil
    local reads = 0
    local link3 = { box = { left = 0.1, top = 0.1, width = 0.3, height = 0.05 }, target = { kind = "page", page = 3 } }
    local note = { box = { left = 0.5, top = 0.9, width = 0.2, height = 0.03 }, target = { kind = "memo", uid = "abc" } }
    local screen = setmetatable({
        canvas = { x = 0, y = 50 },
        pages = { { pdf_page = 1, links = function() reads = reads + 1; return { link3, note } end }, { pdf_page = 2 }, { pdf_page = 3 } },
        index = 1,
        sketch = { pageRect = function() return { x = 36, y = 0, w = 1000, h = 1294 } end },
        showPage = function(self, i) shown = i; self.index = i end,
        sheet = { open_link = function(t) opened = t; return true end },
    }, { __index = DS })
    screen.page = screen.pages[1]
    -- (the screen: the page starts 36 px in and 50 px down; link 1 at 10%–40% across, 10%–15% down)
    local hit = screen:linkAt(36 + 250, 50 + 160)
    check(hit == link3 and reads == 1, "a tap on the page finds the link under it (the page's links read once)")
    check(screen:linkAt(36 + 250, 50 + 600) == nil and reads == 1, "…nothing elsewhere")
    check(screen:linkAt(36 + 403, 50 + 160) == link3, "…a little beside it still counts (a finger's width)")
    screen:followLink(hit)
    check(shown == 3, "a link to page 3: turns to page 3")
    screen:followLink(note)
    check(opened and opened.kind == "memo" and opened.uid == "abc", "a link to a note: handed to Notes (opened once the writing is saved)")
    check(dsrc:find("if link then return self:followLink(link) end", 1, true) ~= nil
        and dsrc:find("sk.finger_taps = self.sheet and true or nil", 1, true) ~= nil
        and dsrc:find('if self.sheet and #self:pageLinks() > 0 then rows[#rows + 1] = { id = "links", row = true, label = _("Links on this page…") } end', 1, true) ~= nil,
        "the drawing screen's taps follow links on a PDF's pages; ⋮ lists them (where a finger draws, a tap would be ink)")
end)()

print("== a PDF in a note: a page at a time with ‹ › (gzreader_pdfview.lua, as the fork's PdfAttachment)")
;(function()
    table.pack = table.pack or function(...) return { n = select("#", ...), ... } end -- (ffi/util's template: as KOReader's LuaJIT has it)
    local PdfView = require("gzreader_pdfview")
    local pdf = { name = "attachments/p", filename = "Daily planner.pdf", type = "application/pdf" }
    local list = PdfView.pdfs({ { name = "attachments/a", filename = "a.png", type = "image/png" }, pdf,
        { name = "attachments/l", filename = "web.pdf", type = "application/pdf", link = "https://example.com/web.pdf" },
        { name = "attachments/w", filename = "Daily planner.pdf.p2.canvas.png", type = "image/png" } })
    check(#list == 1 and list[1] == pdf, "the note's PDFs are shown as pages (not pictures, not a linked PDF)")
    check(PdfView.turn(1, -1, 32) == 1 and PdfView.turn(1, 1, 32) == 2 and PdfView.turn(32, 1, 32) == 32
        and PdfView.turn(40, 0, 32) == 32 and PdfView.turn(nil, 0, 5) == 1, "‹ › turn a page, never before the first or past the last")
    check(PdfView.caption(3, 32) == "Page 3 of 32", "under it: Page 3 of 32")
    local link = { box = { left = 0.1, top = 0.1, width = 0.2, height = 0.05 }, target = { kind = "page", page = 7 } }
    check(PdfView.tapAt({ link }, 0.15, 0.12).link == link and PdfView.tapAt({ link }, 0.15, 0.5).write == true
        and PdfView.tapAt({ link }, 0.31, 0.12, 0.02, 0.02).link == link,
        "a tap on a link follows it (a finger's width round it); anywhere else writes on the page")

    -- a viewer: the PDF opened once, the page on show drawn once, let go when the note closes
    local opens, draws, closed, freed, grey_asked = 0, 0, 0, 0, nil
    local real_open = PdfMarkup.open
    PdfMarkup.open = function(path, opts)
        opens = opens + 1
        grey_asked = opts and opts.grey
        if path == "locked.pdf" then return nil, "password" end
        return { count = 3,
            draw = function(n, w, h) draws = draws + 1; return { n = n, w = w, h = h, free = function() freed = freed + 1 end } end,
            links = function(n) return n == 1 and { link } or {} end,
            close = function() closed = closed + 1 end }
    end
    local v = PdfView.new{ grey = true }
    local d = v:doc("plan.pdf")
    check(d and d.count == 3 and v:doc("plan.pdf") == d and opens == 1 and grey_asked == true,
        "the PDF is opened once while the note is open (in greys on a grey Kindle)")
    check(v:doc("locked.pdf") == nil and select(2, v:doc("locked.pdf")) == "password" and opens == 2,
        "a PDF that can't be opened says why, and isn't tried again (the file row shows it)")
    check(v:page("k", 3) == 1, "it starts on page 1")
    local b1 = v:picture("k", "p:1:100x140", function() return d.draw(1, 100, 140) end)
    local b1b = v:picture("k", "p:1:100x140", function() return d.draw(1, 100, 140) end)
    check(b1 == b1b and draws == 1, "the page on show is drawn once, not at every redraw of the note")
    check(v:turn("k", 1, 3) == true and v:page("k", 3) == 2 and v:turn("k", 5, 3) == true and v:page("k", 3) == 3
        and v:turn("k", 1, 3) == false, "› turns to the next page; at the last it does nothing")
    local b3 = v:picture("k", "p:3:100x140", function() return d.draw(3, 100, 140) end)
    check(b3.n == 3 and draws == 2 and freed == 1, "the new page drawn, the one before let go")
    check(v:goTo("k", 1, 3) == true and v:page("k", 3) == 1, "a link to page 1 turns to it")
    check(#v:links("plan.pdf", 1) == 1 and #v:links("plan.pdf", 2) == 0, "each page's own links")
    v:free()
    check(closed == 1 and freed == 2, "the note closed: its PDF closed and its page let go")
    PdfMarkup.open = real_open

    -- the note's page (gzreader_notes.lua)
    local f = io.open(arg[1] .. "/gzreader_notes.lua", "rb")
    local src = f:read("*a")
    f:close()
    local has = function(s) return src:find(s, 1, true) ~= nil end
    check(has('for _i, a in ipairs(require("gzreader_pdfview").pdfs(Notes.attachmentsBelow(m))) do')
        and has("if on_pdf and on_view[on_pdf] then shown[a] = true else sheets[#sheets + 1] = a end"),
        "a note shows each PDF as a page at a time, and the pages written on are on it, not in a list of pictures")
    check(has("if wpath then return Sticky.picture(wpath, pw, ph, Notes.DRAWING_GROW) end")
        and has("return doc.draw(n, pw, ph)"), "a page with writing shows the writing's picture (the page with the writing on it)")
    check(has("self.pdfview = self.pdfview or PdfView.new{ grey = not require(\"gzreader_colour\").enabled() }"),
        "in colour on a colour Kindle, in greys on a grey one")
    check(has("Notes.writeOnPdf(self.plugin, self.memo, pick.pdf, pick.page, function()")
        and has("if self.pdfview then self.pdfview:free(); self.pdfview = nil end"),
        "a tap on the page writes on that page (the note shown again after); closing the note lets the PDF go")
end)()

print(string.format("pdf writing: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
