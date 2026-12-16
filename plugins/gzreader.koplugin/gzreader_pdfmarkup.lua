--[[--
Write on a PDF (the Notes tab): a note's PDF attachment, as the Memos fork
does it (its "Write on it"). Every page of the PDF is a page of the drawing
screen with the PDF's page under the pen, the way a notepaper is (a locked
picture under everything, as Memos keeps a background); a page is made when
you first turn to it. What you write goes over it, and Done saves each page
written on as a drawing of the same note, named for the PDF and the page
(`plan.pdf.p4.canvas.png`), over that page's earlier writing, right after
the PDF in the note. Opening the PDF again brings that writing back. The
PDF itself isn't changed; Memos shows each page with the writing over it
(stock Memos: the written pages as pictures).

- Pages are rendered with MuPDF (`ffi/mupdf`) at Memos' picture size (at
  most 1440 px on the longest side) as PNGs, then kept in the drawing: in
  colour when the page has any (the Kindle's screen shows it grey, Memos in
  its colours), grey when it hasn't (a smaller picture).
- A page left blank isn't kept (as an empty drawing page isn't); a page
  whose writing is all rubbed out is taken off the note.
- The PDF's links work there, as the fork's (its lib/pdfLinks.ts): one to
  another page turns to it, one to a note of your Memos opens it, one to a
  web or mail address shows it (a QR code); any other kind is dropped.
]]

local Drawing = require("gzreader_drawing")
local _ = require("gettext")

local PdfMarkup = {}

PdfMarkup.MAX_SIDE = 1440 -- Memos keeps pictures at most this long
PdfMarkup.MAX_BYTES = 1536 * 1024 -- a page's picture: rendered smaller when bigger
PdfMarkup.MAX_BYTES_COLOR = 3072 * 1024 -- (in colour: three times the data, so more room before it's made smaller)
PdfMarkup.COLOR_MIN = 12 -- how far a pixel's red, green and blue must differ to count as colour (not a scan's faint tint)

--- A PDF attachment (by its type, else its file name).
function PdfMarkup.isPdf(att)
    if type(att) ~= "table" then return false end
    if tostring(att.type or ""):lower() == "application/pdf" then return true end
    return tostring(att.filename or ""):lower():match("%.pdf$") ~= nil
end

--- The name of the drawing of `page` of the PDF `pdf_filename` (the fork's
--- `markupFilename`): the PDF's name, then the page.
function PdfMarkup.filename(pdf_filename, page)
    return tostring(pdf_filename) .. ".p" .. tostring(page) .. ".canvas.png"
end

--- The page (from 1) a drawing named `filename` writes on, when it's the
--- PDF `pdf_filename`'s; nil otherwise (the fork's `markupPage`).
function PdfMarkup.pageOf(pdf_filename, filename)
    if type(pdf_filename) ~= "string" or type(filename) ~= "string" then return nil end
    local stem, n = filename:match("^(.*)%.[pP](%d+)%.[cC][aA][nN][vV][aA][sS]%.[pP][nN][gG]$")
    if not stem or stem ~= pdf_filename or #n > 5 or n:sub(1, 1) == "0" then return nil end
    return tonumber(n)
end

--- The drawings written on `pdf` among `atts` (a note's attachments), by
--- page: { [page] = att } (the first of a page's, as the fork takes it).
function PdfMarkup.written(pdf, atts)
    local out = {}
    for _i, a in ipairs(atts or {}) do
        if type(a) == "table" and not a.link and a.name ~= pdf.name then
            local n = PdfMarkup.pageOf(pdf.filename, a.filename)
            if n and not out[n] then out[n] = a end
        end
    end
    return out
end

--- Whether `att` is writing on one of the PDFs among `atts` (the same note's).
function PdfMarkup.isWriting(att, atts)
    if type(att) ~= "table" or att.link then return false end
    for _i, a in ipairs(atts or {}) do
        if a ~= att and a.name ~= att.name and PdfMarkup.isPdf(a) and not a.link
            and PdfMarkup.pageOf(a.filename, att.filename) then return true end
    end
    return false
end

--- A note's attachment names (`atts`, as Memos lists them) with the drawings
--- named in `files` (a PDF's writing, in page order) moved to right after the
--- PDF named `pdf_name`, in that order; any other order kept (the fork's
--- `placeMarkups`). Names, or nil when they're in that order already.
function PdfMarkup.order(atts, pdf_name, files)
    local moving, by_file = {}, {}
    for _i, a in ipairs(atts or {}) do
        for _j, f in ipairs(files or {}) do
            if a.filename == f and not by_file[f] and a.name ~= pdf_name then by_file[f] = a.name; moving[a.name] = true end
        end
    end
    local rest = {}
    for _i, a in ipairs(atts or {}) do if not moving[a.name] then rest[#rest + 1] = a.name end end
    local ordered = {}
    for _i, f in ipairs(files or {}) do if by_file[f] then ordered[#ordered + 1] = by_file[f] end end
    local out, put = {}, false
    for _i, n in ipairs(rest) do
        out[#out + 1] = n
        if n == pdf_name then
            for _j, m in ipairs(ordered) do out[#out + 1] = m end
            put = true
        end
    end
    if not put then for _j, m in ipairs(ordered) do out[#out + 1] = m end end
    local same = #out == #(atts or {})
    for k, a in ipairs(atts or {}) do if out[k] ~= a.name then same = false end end
    if same then return nil end
    return out
end

--- Where a link's address goes (the fork's `urlTarget`): a note of your
--- Memos (`server`'s `/memos/<uid>`, or a bare `/memos/<uid>`) is
--- { kind = "memo", uid }; another web or mail address { kind = "url", url };
--- anything else (javascript:, file:, …) nil.
function PdfMarkup.target(uri, server)
    if type(uri) ~= "string" then return nil end
    local u = uri:gsub("^%s+", ""):gsub("%s+$", "")
    if u == "" then return nil end
    local scheme = u:match("^(%a[%w+.%-]*):")
    if not scheme then
        local uid = u:match("^/memos/([%w_%-]+)/?$")
        return uid and { kind = "memo", uid = uid } or nil
    end
    scheme = scheme:lower()
    if scheme ~= "http" and scheme ~= "https" and scheme ~= "mailto" then return nil end
    u = scheme .. u:sub(#scheme + 1) -- (HTTPS:// as https://)
    if scheme ~= "mailto" and type(server) == "string" then
        local origin = server:match("^(https?://[^/?#]+)")
        local u_origin, path = u:match("^(https?://[^/?#]+)([^?#]*)")
        if origin and u_origin and u_origin:lower() == origin:lower() then
            local uid = path:match("^/memos/([%w_%-]+)/?$")
            if uid then return { kind = "memo", uid = uid } end
        end
    end
    return { kind = "url", url = u }
end

--- A page's links as MuPDF gives them (`raw`: { x0, y0, x1, y1, page (from
--- 0) | uri }, in the page's points; the page `pw` × `ph` points, the PDF
--- `count` pages): { box = { left, top, width, height } (fractions of the
--- page, from its top left), target = { kind = "page", page (from 1) } |
--- PdfMarkup.target's }. A link past the PDF's end or to an address that
--- isn't the web or mail is left out (as the fork's `readPageLinks`).
function PdfMarkup.links(raw, pw, ph, count, server)
    local out = {}
    pw, ph = tonumber(pw) or 0, tonumber(ph) or 0
    if pw <= 0 or ph <= 0 then return out end
    for _i, l in ipairs(raw or {}) do
        local target
        if type(l.page) == "number" then
            local n = l.page + 1
            if n >= 1 and n <= (count or n) then target = { kind = "page", page = n } end
        elseif l.uri then
            target = PdfMarkup.target(l.uri, server)
        end
        local x0, y0, x1, y1 = tonumber(l.x0), tonumber(l.y0), tonumber(l.x1), tonumber(l.y1)
        if target and x0 and y0 and x1 and y1 then
            local left, top = math.max(0, math.min(x0, x1) / pw), math.max(0, math.min(y0, y1) / ph)
            local width = math.min(1, math.max(x0, x1) / pw) - left
            local height = math.min(1, math.max(y0, y1) / ph) - top
            if width > 0 and height > 0 then
                out[#out + 1] = { box = { left = left, top = top, width = width, height = height }, target = target }
            end
        end
    end
    return out
end

--- The link at `fx`, `fy` (fractions of the page) among `links`, with
--- `slop` (a fraction) to spare round each; the smallest that holds it.
function PdfMarkup.linkAt(links, fx, fy, slop_x, slop_y)
    local best, best_area
    slop_x, slop_y = slop_x or 0, slop_y or slop_x or 0
    for _i, l in ipairs(links or {}) do
        local b = l.box
        if fx >= b.left - slop_x and fx <= b.left + b.width + slop_x and fy >= b.top - slop_y and fy <= b.top + b.height + slop_y then
            local area = b.width * b.height
            if not best or area < best_area then best, best_area = l, area end
        end
    end
    return best
end

--- The zoom that fits a `w` × `h` page (points) into `max_side` on its
--- longest side, and the picture's size at it.
function PdfMarkup.fit(w, h, max_side)
    max_side = max_side or PdfMarkup.MAX_SIDE
    w, h = math.max(1, tonumber(w) or 1), math.max(1, tonumber(h) or 1)
    local zoom = max_side / math.max(w, h)
    return zoom, math.max(1, math.floor(w * zoom + 0.5)), math.max(1, math.floor(h * zoom + 0.5))
end

--- The zoom that fits a `w` × `h` page into `max_w` × `max_h`.
function PdfMarkup.fitInto(w, h, max_w, max_h)
    w, h = math.max(1, tonumber(w) or 1), math.max(1, tonumber(h) or 1)
    return math.min(math.max(1, max_w) / w, math.max(1, max_h) / h)
end

--- A PNG's width, height and size in bytes (nil when it isn't one).
function PdfMarkup.pngInfo(path)
    return require("gzreader_notepaper").pngSize(path)
end

--- A drawing scene with the PNG at `path` (w × h) as its background: a
--- locked picture at (0, 0) under everything, as Memos keeps one.
function PdfMarkup.scene(path, w, h, now)
    local f = io.open(path, "rb")
    if not f then return nil, "no-file" end
    local data = f:read("*a")
    f:close()
    local scene = Drawing.newScene()
    local file_id = Drawing.randomId()
    scene.elements[1] = {
        id = Drawing.randomId(), type = "image", x = 0, y = 0, width = w, height = h,
        angle = 0, strokeColor = "#1e1e1e", backgroundColor = "transparent", strokeWidth = 2, opacity = 100,
        isDeleted = false, groupIds = Drawing.list(), boundElements = Drawing.list(),
        seed = Drawing.randomSeed(), locked = true, fileId = file_id, scale = Drawing.list({ 1, 1 }),
    }
    scene.files[file_id] = { mimeType = "image/png", created = now or (os.time() * 1000),
        dataURL = "data:image/png;base64," .. require("gzreader_b64").encode(data) }
    return scene
end

--- Writes the page's picture `bb` (as MuPDF drew it) to `png_path`. Drawn in
--- colour (RGB32), it's kept in colour when the page has any, and written as
--- a grey picture when it hasn't. Returns true when it's in colour.
--- (Pages were always drawn grey; a colour PDF marked up was grey in Memos.
--- The owner, 2026-11-17.)
function PdfMarkup.writePage(bb, png_path, bgr)
    local ok, colour = pcall(function()
        local Blitbuffer = require("ffi/blitbuffer")
        if bb:getType() ~= Blitbuffer.TYPE_BBRGB32 then return nil end
        local ffi = require("ffi")
        local w, h, stride = bb:getWidth(), bb:getHeight(), bb.stride
        local src = ffi.cast("uint8_t*", bb.data)
        local min = PdfMarkup.COLOR_MIN
        local coloured = false
        for y = 0, h - 1 do
            local row = src + y * stride
            for x = 0, w - 1 do
                local r, g, b = row[x * 4], row[x * 4 + 1], row[x * 4 + 2]
                if r - g > min or g - r > min or g - b > min or b - g > min or r - b > min or b - r > min then coloured = true; break end
            end
            if coloured then break end
        end
        local n = coloured and 3 or 1
        local mem = ffi.new("uint8_t[?]", w * h * n)
        local ri, bi = bgr and 2 or 0, bgr and 0 or 2
        local i = 0
        for y = 0, h - 1 do
            local row = src + y * stride
            for x = 0, w - 1 do
                local r, g, b = row[x * 4 + ri], row[x * 4 + 1], row[x * 4 + bi]
                if coloured then
                    mem[i], mem[i + 1], mem[i + 2] = r, g, b
                    i = i + 3
                else
                    mem[i] = (r * 77 + g * 151 + b * 28) / 256
                    i = i + 1
                end
            end
        end
        if require("ffi/png").encodeToFile(png_path, mem, w, h, n) == false then return nil end
        return coloured
    end)
    if ok and colour ~= nil then return colour end
    bb:writePNG(png_path) -- (a grey buffer, or the above couldn't: as it's always been written)
    return false
end

--- Opens the PDF at `path`: { count, render(n, png_path, max_side) → w, h, colour | nil, err;
--- draw(n, max_w, max_h) → a picture of the page as big as fits | nil, err; links(n, server); close() },
--- or nil and why ("open", "password", "empty"). `opts.grey`: drawn in greys (a grey Kindle's view).
function PdfMarkup.open(path, opts)
    local ok, mupdf = pcall(require, "ffi/mupdf")
    if not ok or not mupdf then return nil, "open" end
    local okd, doc = pcall(mupdf.openDocument, path)
    if not okd or not doc then return nil, "open" end
    local okp, needs = pcall(function() return doc:needsPassword() end)
    if okp and needs then pcall(doc.close, doc); return nil, "password" end
    local okc, count = pcall(function() return doc:getPages() end)
    if not okc or not count or count < 1 then pcall(doc.close, doc); return nil, "empty" end
    -- (in colour: MuPDF draws grey unless asked; see writePage)
    if not (opts and opts.grey) then
        pcall(function() if doc.setColorRendering then doc:setColorRendering(true) else doc.color = true end end)
    end
    local DrawContext = require("ffi/drawcontext")
    local h = { count = count }
    -- (closed: nothing more is asked of MuPDF. A closed document's pointers are gone, and a
    -- call with them stops KOReader outright, where pcall can't help)
    local closed = false
    function h.render(n, png_path, max_side)
        if closed then return nil, "closed" end
        local okr, w, ht, colour = pcall(function()
            local page = doc:openPage(n)
            local pw, ph = page:getSize(DrawContext.new())
            local zoom, w, ht = PdfMarkup.fit(pw, ph, max_side)
            local dc = DrawContext.new()
            dc:setZoom(zoom)
            local bb = page:draw_new(dc, w, ht, 0, 0)
            page:close()
            local colour = PdfMarkup.writePage(bb, png_path, mupdf.bgr)
            bb:free()
            return w, ht, colour
        end)
        if not okr then return nil, tostring(w) end
        return w, ht, colour
    end
    --- page `n` drawn as big as fits `max_w` × `max_h` (a Blitbuffer, the caller frees it)
    function h.draw(n, max_w, max_h)
        if closed then return nil, "closed" end
        local okd2, bb = pcall(function()
            local page = doc:openPage(n)
            local pw, ph = page:getSize(DrawContext.new())
            local zoom = PdfMarkup.fitInto(pw, ph, max_w, max_h)
            local dc = DrawContext.new()
            dc:setZoom(zoom)
            local w, ht = math.max(1, math.floor(pw * zoom)), math.max(1, math.floor(ph * zoom))
            local drawn = page:draw_new(dc, w, ht, 0, 0)
            page:close()
            return drawn
        end)
        if not okd2 then return nil, tostring(bb) end
        return bb
    end
    --- page `n`'s links (PdfMarkup.links; `server`: your Memos, for links to its notes); {} when it has none.
    function h.links(n, server)
        if closed then return {} end
        local okl, list = pcall(function()
            local page = doc:openPage(n)
            local pw, ph = page:getSize(DrawContext.new())
            local raw = page.getPageLinks and page:getPageLinks() or {}
            page:close()
            return PdfMarkup.links(raw, pw, ph, count, server)
        end)
        return okl and list or {}
    end
    function h.close()
        if closed then return end
        closed = true
        pcall(doc.close, doc)
    end
    return h
end

--- Page `n` of the open PDF `doc` (PdfMarkup.open) as a drawing scene with
--- the page as its background. `dir`: where its picture is made (removed
--- after). Returns the scene and the picture's size in bytes and whether
--- it's in colour, or nil and why.
function PdfMarkup.page(doc, n, dir)
    local png = dir .. "/pdf-page-" .. n .. ".png"
    local side, w, h, why, size, colour = PdfMarkup.MAX_SIDE, nil, nil, nil, nil, nil
    -- (a busy page, a scan: smaller until it's a size Memos and the Kindle handle well)
    for _try = 1, 3 do
        w, h, colour = doc.render(n, png, side)
        if not w then why = h; break end
        size = select(3, PdfMarkup.pngInfo(png)) or 0
        if size <= (colour and PdfMarkup.MAX_BYTES_COLOR or PdfMarkup.MAX_BYTES) then break end
        side = math.floor(side * 0.7)
    end
    if not w then
        os.remove(png)
        return nil, "render", why
    end
    local scene = PdfMarkup.scene(png, w, h)
    os.remove(png)
    if not scene then return nil, "render" end
    return scene, size, colour == true
end

--- The drawing screen's pages for writing on the PDF at `path` (an
--- attachment `pdf` of a note whose attachments are `atts`): one per page of
--- the PDF, in order. A page with writing already is that drawing (`att`);
--- any other is made from the PDF when it's first shown (`load`). Each
--- carries `pdf_page`, `save_as` (the name its drawing is saved under) and
--- `links()` (its links, read when first asked; `server`: your Memos).
--- `dir`: where the pictures are made. Returns the pages and a close() for
--- the PDF, or nil and why.
function PdfMarkup.sheet(path, pdf, atts, dir, server)
    local doc, err = PdfMarkup.open(path)
    if not doc then return nil, err end
    local written = PdfMarkup.written(pdf, atts)
    local pages = {}
    for n = 1, doc.count do
        local att = written[n]
        local p = { pdf_page = n, save_as = PdfMarkup.filename(pdf.filename, n),
            links = function() return doc.links(n, server) end }
        if att then
            p.att, p.filename = att, att.filename
        else
            p.load = function()
                local scene, why, detail = PdfMarkup.page(doc, n, dir)
                if not scene then return nil, tostring(why) .. (detail and (" " .. tostring(detail)) or "") end
                return scene
            end
        end
        pages[n] = p
    end
    return pages, doc.close, doc.count
end

--- What to tell the user when the pages couldn't be made.
function PdfMarkup.message(err)
    if err == "password" then return _("This PDF has a password, so its pages can't be marked up here.") end
    if err == "empty" then return _("This PDF has no pages.") end
    if err == "open" then return _("Couldn't open this PDF.") end
    return _("Couldn't prepare the PDF's pages.")
end

return PdfMarkup
