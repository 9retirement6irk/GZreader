--[[--
A PDF shown in a note, a page at a time, as the Memos fork shows one
(its PdfAttachment, memos#66): the page as wide as the note, with the
writing on it when there is some (gzreader_pdfmarkup: the page's
drawing, `<pdf>.p<n>.canvas.png`), and under it the PDF's name,
"Page 3 of 32" and ‹ › to turn pages. A tap on the page follows a link
there (another page of the PDF turns to it, a note of your Memos opens,
a web or mail address shows as a QR code); anywhere else it opens the
page to write on (or the PDF in the reader where the Kindle can't draw).

One viewer per note's page (NoteView): it keeps each PDF open and the
page on show drawn, and lets them go when the note closes (free()).
On a grey Kindle the page is drawn in greys; on a colour one in colour.
--]]--

local PdfMarkup = require("gzreader_pdfmarkup")
local _ = require("gettext")
local T = require("ffi/util").template

local PdfView = {}
PdfView.HEIGHT = 0.8 -- the page at most this much of the note's room, so ‹ › show under it

--- The PDFs among attachments `atts` that are shown as pages (not links), in order.
function PdfView.pdfs(atts)
    local out = {}
    for _i, a in ipairs(atts or {}) do
        if PdfMarkup.isPdf(a) and not a.link then out[#out + 1] = a end
    end
    return out
end

--- Page `at` turned by `step`, kept within 1…`count`.
function PdfView.turn(at, step, count)
    return math.max(1, math.min(math.max(1, count or 1), (at or 1) + (step or 0)))
end

--- "Page 3 of 32".
function PdfView.caption(n, count) return T(_("Page %1 of %2"), n, count) end

--- What a tap at `fx`, `fy` (fractions of the page) does on a page with
--- `links`: { link = l } or { write = true }. (`slop`: a fraction to spare
--- round each link, as a finger is wider than the line it taps.)
function PdfView.tapAt(links, fx, fy, slop_x, slop_y)
    local l = PdfMarkup.linkAt(links, fx, fy, slop_x, slop_y)
    if l then return { link = l } end
    return { write = true }
end

local Viewer = {}
Viewer.__index = Viewer

--- A viewer for one note's page. `opts.grey`: pages drawn in greys (a grey Kindle).
function PdfView.new(opts)
    opts = opts or {}
    return setmetatable({ grey = opts.grey, docs = {}, shown = {}, at = {}, link_cache = {} }, Viewer)
end

--- The PDF at `path`, open (kept): its handle, or nil and why.
function Viewer:doc(path)
    local d = self.docs[path]
    if d == nil then
        local h, err = PdfMarkup.open(path, { grey = self.grey })
        d = h or { failed = err or "open" }
        self.docs[path] = d
    end
    if d.failed then return nil, d.failed end
    return d
end

--- The page on show of the PDF kept under `key` (from 1).
function Viewer:page(key, count)
    local n = PdfView.turn(self.at[key] or 1, 0, count)
    self.at[key] = n
    return n
end

--- Turns the PDF kept under `key` by `step` pages; true when the page changed.
function Viewer:turn(key, step, count)
    local was = self:page(key, count)
    local n = PdfView.turn(was, step, count)
    self.at[key] = n
    return n ~= was
end

function Viewer:goTo(key, n, count)
    local was = self:page(key, count)
    self.at[key] = PdfView.turn(n, 0, count)
    return self.at[key] ~= was
end

--- The picture on show for `key`, made by `make()` when `sig` changed
--- (the one before is let go). The viewer owns it: free() lets it go.
function Viewer:picture(key, sig, make)
    local s = self.shown[key]
    if s and s.sig == sig then return s.bb end
    if s and s.bb then s.bb:free() end
    local bb = make()
    self.shown[key] = bb and { sig = sig, bb = bb } or nil
    return bb
end

--- Page `n`'s links (kept once read; `server`: your Memos).
function Viewer:links(path, n, server)
    local k = path .. "#" .. n
    local l = self.link_cache[k]
    if not l then
        local d = self:doc(path)
        l = d and d.links(n, server) or {}
        self.link_cache[k] = l
    end
    return l
end

--- Lets every PDF and picture go (the note closed).
function Viewer:free()
    for _k, s in pairs(self.shown) do if s.bb then pcall(s.bb.free, s.bb) end end
    for _k, d in pairs(self.docs) do if d.close then d.close() end end
    self.shown, self.docs, self.link_cache = {}, {}, {}
end

PdfView.Viewer = Viewer
return PdfView
