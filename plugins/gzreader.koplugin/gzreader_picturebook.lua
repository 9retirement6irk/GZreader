--[[--
Picture books: pages that are pictures fill the screen.

Some EPUBs are scans (Diary of a Wimpy Kid: every page is a 385 x 625 JPEG
of the printed page, text included), so the font size does nothing, and
with the book's own margins and padding the pictures came out small, or
cut off at the bottom of a page. GZreader recognizes such books when they
open (nearly every chapter file, or part of the book when it's all in one
or two files, is pictures with next to no text) and, once
per book:
- adds a book-specific style tweak that makes each picture as tall as the
  space between ZenOS's title bar and the footer, keeping its shape, with
  no margins or padding around it: 99.5vh, crengine's vh being the text
  area inside the margins. (1.0.28 had no top margin, so pages ran under
  the clock; 1.0.30's height:100% was ignored on the Kindle, so the pages
  came out at their own, smaller size.) Pictures wider than the page's
  shape (a publisher's logo) are left at their own size, so they aren't
  stretched (found once per book from the pictures' own sizes);
- sets this book's margins: 0, except a top margin as tall as the title bar
  (unless ZenOS already reserves it), so the clock doesn't sit on the page
  (the previous margins are kept and put back when you turn it off);
- turns on smooth image scaling for the book: the pages are small scans
  (about 385 x 625) enlarged to the screen, and smooth scaling makes the
  enlarged handwriting look much less jagged.
Reading menu → "Fit pictures to the screen" turns it on or off for the book.

Fill (the owner, 2026-12-16: "another option to fit pictures that can scale
books to fill the screen"): a page that isn't the screen's shape leaves white
at its sides or under it. With Fill the pages are stretched to the whole
room, both sides given, so nothing is cut off and nothing left white; the
picture loses its shape by as much as the page and the screen differ. Kept
per book (gzreader_pb_fill_screen); a book with no choice of its own follows
the default (Settings → Reader, gzreader_pb_fill_default, off to begin with).

Fixed-layout EPUBs made from a PDF (rendition:layout pre-paginated: each
page one picture plus an invisible text layer, absolutely positioned over
it, and the page's own size on its body, e.g. 1359 x 2008 px) came out as
a picture, then a blank page (crengine ignores position:absolute, so the
invisible layer was laid out after the picture), and fitted, as a picture
cut off on the right (the body kept its 1359 px). Such layers (PB.textLayers)
are hidden while the pictures are fitted and their text doesn't count when
a book is recognized; the body's own size is dropped.
]]

local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")

local PB = {}

local MARK_BEGIN = "/* GZreader picture book: begin */"
local MARK_END = "/* GZreader picture book: end */"
local FILL_MARK = "/* fill */"
PB.VERSION = 10
PB.INLINE_PAGES = 4 -- pages whose own <style> blocks are read for a fixed-layout book's text layer

--- The style tweak, with pictures `vh` tall. In crengine 1vh is 1% of the
--- page's text area (inside the margins), and vh is honoured for pictures
--- on the Kindle (1.0.30's height:100% was ignored there).
--- The blocks around a picture lose their own width and height: a
--- fixed-layout page gives its html, body and page div the page's size in
--- px (1700 x 2200, say). On a screen wider than that the picture was held
--- to the div's width and stretched to the screen's height; on a narrower
--- one it was centred in the wider div, so pushed right and cut off.
--- by = "width": the pictures are wider than the room's shape (PB.fitBy):
--- as wide as the screen, their height following. crengine keeps a
--- picture's shape for one given side only; held by max-width or
--- max-height it's squeezed.
--- by = { base = "height" or "width", others = { file names } }: pages of
--- more than one shape (a magazine whose white borders were trimmed): most
--- by `base`, the others (named) by the other side. One side for all of them
--- stretched the narrower pages wide when the bars were hidden: as wide as
--- the screen, they'd be taller than it, and max-height squeezed them.
local function sized(by, vh)
    return by == "width"
        and string.format("width: 100vw !important; height: auto !important;\n      max-width: none !important; max-height: %.1fvh !important;", vh)
        or string.format("height: %.1fvh !important; width: auto !important;\n      max-height: none !important; max-width: 100vw !important;", vh)
end

--- Both sides given: the picture takes the whole room, its shape with it (Fill).
local function stretched(vh)
    return string.format("width: 100vw !important; height: %.1fvh !important;\n      max-width: none !important; max-height: none !important;", vh)
end

--- fill (PB.fillPlan): true, every page stretched to the whole room; { keep =
--- { file names } }, all but those, which keep their shape (fitted by their
--- own side, as `by` says); nil or false, none.
function PB.css(vh, wide, layers, by, fill)
    local base = type(by) == "table" and by.base or by
    local size = fill and stretched(vh) or sized(base, vh)
    local out = { MARK_BEGIN .. string.format([[ /* v%d */]] .. (fill and " " .. FILL_MARK or "") .. [[

body, p, div, section, h1, h2, h3, h4, h5, h6, figure, blockquote, center { margin: 0 !important; padding: 0 !important; text-indent: 0 !important; }
html, body, div, section, figure, p, center, blockquote { width: auto !important; height: auto !important; max-width: none !important; min-height: 0 !important; }
img { display: block !important; margin: 0 auto !important; padding: 0 !important;
      %s }]], PB.VERSION, size) }
    local other = base == "width" and "height" or "width"
    if fill then
        -- the pages too far from the room's shape to stretch: their own shape, by their own side
        local others = {}
        for _i, name in ipairs(type(by) == "table" and by.others or {}) do others[name] = true end
        for _i, name in ipairs(type(fill) == "table" and fill.keep or {}) do
            out[#out + 1] = string.format('img[src$="%s"] { %s }', (tostring(name):gsub('[\\"]', "")),
                (sized(others[name] and other or base, vh):gsub("\n%s+", " ")))
        end
    elseif type(by) == "table" then
        -- the pages of another shape: by the other side
        for _i, name in ipairs(by.others or {}) do
            out[#out + 1] = string.format('img[src$="%s"] { %s }', (tostring(name):gsub('[\\"]', "")), (sized(other, vh):gsub("\n%s+", " ")))
        end
    end
    -- pictures wider than the page's shape (a publisher's logo): their own
    -- size, never wider than the screen, so they keep their shape
    for _i, name in ipairs(wide or {}) do
        out[#out + 1] = string.format('img[src$="%s"] { height: auto !important; width: auto !important; }',
            name:gsub('[\\"]', ""))
    end
    -- a fixed-layout book's invisible text layers (PB.textLayers): hidden,
    -- or each page is followed by a blank one
    for _i, sel in ipairs(layers or {}) do
        if sel:match("^[%w]*%.[%w_-]+$") then out[#out + 1] = sel .. " { display: none !important; }" end
    end
    out[#out + 1] = MARK_END
    return table.concat(out, "\n")
end

--- A fixed-layout book's invisible text layers (as a PDF converter writes
--- them): the stylesheets' simple selectors (".tx", "div.tx") that are
--- positioned absolutely and whose text is invisible (the selector itself or
--- one inside it: color transparent, opacity 0, visibility hidden). Only for
--- rendition:layout pre-paginated books. read(path) -> a file in the EPUB.
local function fixedOpf(read)
    if type(read) ~= "function" then return nil end
    local container = read("META-INF/container.xml")
    local opf_path = container and container:match("<[%w:]*rootfile[^>]-full%-path%s*=%s*[\"']([^\"']+)[\"']")
    local opf = opf_path and read(opf_path)
    if not opf or not opf:match("rendition:layout[\"']?%s*>%s*pre%-paginated") then return nil end
    return opf, opf_path
end

--- Is it a fixed-layout (rendition:layout pre-paginated) EPUB? Reads only its OPF.
function PB.isFixedLayout(read)
    return fixedOpf(read) ~= nil
end

function PB.textLayers(read)
    local ok_s, Sync = pcall(require, "gzreader_sync")
    if not ok_s then return {} end
    local opf, opf_path = fixedOpf(read)
    if not opf then return {} end
    local base = opf_path:match("^(.*/)") or ""
    local absolute, invisible = {}, {}
    -- the stylesheets: the book's CSS files, and the pages' own <style>
    -- blocks (some converters write the rules into every page instead of a
    -- file: the first few pages' are read, they're all alike)
    local sheets, pages = {}, 0
    for item in opf:gmatch("<[%w:]*item%s[^>]*>") do
        local href = item:match("%shref%s*=%s*[\"']([^\"']+)[\"']")
        if href and item:match("media%-type%s*=%s*[\"']text/css[\"']") then
            sheets[#sheets + 1] = read(Sync.normalizeHref(base .. href)) or ""
        elseif href and pages < PB.INLINE_PAGES and item:match("media%-type%s*=%s*[\"']application/xhtml%+xml[\"']")
            and not item:match("properties%s*=%s*[\"'][^\"']*nav") then
            pages = pages + 1
            local html = read(Sync.normalizeHref(base .. href)) or ""
            for style in html:gmatch("<[%w:]*style[^>]*>(.-)</[%w:]*style>") do sheets[#sheets + 1] = style end
        end
    end
    for _i, sheet in ipairs(sheets) do
        do
            local css = sheet:gsub("/%*.-%*/", "")
            for sels, body in css:gmatch("([^{}]+){([^{}]*)}") do
                body = body:lower():gsub("%s+", "")
                local abs = body:find("position:absolute", 1, true) ~= nil
                local hid = body:find("color:transparent", 1, true) or body:match("opacity:0[;!]") or body:match("opacity:0$")
                    or body:find("visibility:hidden", 1, true)
                for sel in sels:gmatch("[^,]+") do
                    sel = sel:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
                    if abs then absolute[sel] = true end
                    if hid then invisible[#invisible + 1] = sel end
                end
            end
        end
    end
    local out = {}
    for sel in pairs(absolute) do
        local tag = sel:match("^([%w]*)%.[%w_-]+$")
        if tag and not ({ img = true, svg = true, image = true })[tag:lower()] then
            for _i, h in ipairs(invisible) do
                if h == sel or h:sub(1, #sel + 1) == sel .. " " then out[#out + 1] = sel; break end
            end
        end
    end
    table.sort(out)
    return out
end

--- html without the elements of these layers (their invisible text).
function PB.withoutLayers(html, layers)
    for _i, sel in ipairs(layers or {}) do
        local want_tag, class = sel:match("^([%w]*)%.([%w_-]+)$")
        if class then
            local pos = 1
            while true do
                local a, b, tag, attrs = html:find("<([%w:]+)(%s[^>]*)>", pos)
                if not a then break end
                local classes = attrs:match("%sclass%s*=%s*[\"]([^\"]*)[\"]") or attrs:match("%sclass%s*=%s*'([^']*)'")
                local has = false
                for c in (classes or ""):gmatch("%S+") do if c == class then has = true end end
                if has and (want_tag == "" or want_tag:lower() == tag:lower()) and not attrs:match("/%s*$") then
                    -- to its closing tag (the same tag nested inside counts)
                    local depth, at, stop = 1, b + 1, #html
                    while depth > 0 do
                        local c1, c2, close = html:find("<(/?)" .. tag:gsub("%p", "%%%0") .. "[%s>/]", at)
                        if not c1 then break end
                        local e = html:find(">", c1, true) or c2
                        if close == "/" then depth = depth - 1
                        elseif html:sub(e - 1, e - 1) ~= "/" then depth = depth + 1 end
                        at = e + 1
                        if depth == 0 then stop = e end
                    end
                    html = html:sub(1, a - 1) .. html:sub(stop + 1)
                    pos = a
                else
                    pos = b + 1
                end
            end
        end
    end
    return html
end

--- Width and height of a JPEG, PNG or GIF from its first bytes, or nil.
function PB.imageSize(data)
    if type(data) ~= "string" or #data < 24 then return nil end
    local b = function(i) return data:byte(i) or 0 end
    if data:sub(1, 8) == "\137PNG\r\n\26\n" then
        return b(17) * 16777216 + b(18) * 65536 + b(19) * 256 + b(20), b(21) * 16777216 + b(22) * 65536 + b(23) * 256 + b(24)
    end
    if data:sub(1, 3) == "GIF" then return b(7) + b(8) * 256, b(9) + b(10) * 256 end
    if b(1) == 0xFF and b(2) == 0xD8 then
        local i = 3
        while i + 8 < #data do
            if b(i) ~= 0xFF then return nil end
            local m = b(i + 1)
            local len = b(i + 2) * 256 + b(i + 3)
            if (m >= 0xC0 and m <= 0xC3) or (m >= 0xC5 and m <= 0xC7) or (m >= 0xC9 and m <= 0xCB) or (m >= 0xCD and m <= 0xCF) then
                return b(i + 7) * 256 + b(i + 8), b(i + 5) * 256 + b(i + 6)
            end
            i = i + 2 + len
        end
    end
    return nil
end

--- A fixed-layout book's page shape, width / height (0.773 for a letter
--- page), from its pages' viewports (<meta name="viewport" content="width=1700,
--- height=2200">): one number when they're all one shape (within 1%), else
--- { [picture file name] = shape } for each page's picture (a magazine whose
--- white borders were trimmed: every page its own size). Pages without a
--- viewport: the third page's picture. nil when it can't be told.
--- read(path) -> a file in the EPUB.
PB.SHAPES = 2 -- (the version of what's kept as gzreader_pb_shape: 2, a page's own shape)
function PB.pageShape(read)
    local ok_s, Sync = pcall(require, "gzreader_sync")
    if not ok_s or type(read) ~= "function" then return nil end
    local ok, spine = pcall(Sync.parseSpine, read)
    if not ok or not spine or #spine.frag < 1 then return nil end
    local shapes, lo, hi, n = {}, nil, nil, 0
    local third
    for i, href in ipairs(spine.frag) do
        local html = read(href) or ""
        local view = html:match("<meta[^>]-name%s*=%s*[\"']viewport[\"'][^>]*>") or ""
        local w, h = tonumber(view:match("width%s*=%s*([%d.]+)")), tonumber(view:match("height%s*=%s*([%d.]+)"))
        local src = html:match("<[%w:]*img[^>]-src%s*=%s*[\"']([^\"']+)[\"']")
        if i == math.min(3, #spine.frag) then
            -- (not the cover: the third page when there are that many)
            if not (w and h and w > 0 and h > 0) and src then
                local iw, ih = PB.imageSize(read(Sync.normalizeHref((href:match("^(.*/)") or "") .. src)))
                if iw and ih and iw > 0 and ih > 0 then third = iw / ih end
            elseif w and h and w > 0 and h > 0 then
                third = w / h
            end
        end
        local name = src and src:match("([^/]+)$")
        if name and w and h and w > 0 and h > 0 then
            local a = w / h
            if shapes[name] == nil then n = n + 1 end
            shapes[name] = a
            lo, hi = math.min(lo or a, a), math.max(hi or a, a)
        end
    end
    if n > 1 and hi / lo > 1.01 then return shapes end
    return third or lo
end

--- Which side of the room a page of this shape fills: "width" when a
--- picture `vh` percent of the room's height would be wider than the room,
--- else "height" (also when the shape isn't known). Pure.
--- With a page shape per picture (PB.pageShape's table): "width" or "height"
--- when all of them fill the same side, else { base = the side most fill,
--- others = the names of those that fill the other one (sorted) }.
function PB.fitBy(shape, room_w, room_h, vh)
    if not (tonumber(room_w) and tonumber(room_h)) or room_h <= 0 then return "height" end
    if type(shape) == "table" then
        local by_width, by_height = {}, {}
        for name, a in pairs(shape) do
            if type(a) == "number" and a > 0 then
                local list = PB.fitBy(a, room_w, room_h, vh) == "width" and by_width or by_height
                list[#list + 1] = name
            end
        end
        if #by_width == 0 then return "height" end
        if #by_height == 0 then return "width" end
        local base, others = "height", by_width
        if #by_width > #by_height then base, others = "width", by_height end
        table.sort(others)
        return { base = base, others = others }
    end
    if type(shape) ~= "number" or shape <= 0 then return "height" end
    return shape * room_h * (vh or PB.VH) / 100 > room_w and "width" or "height"
end

--- `by` as text, to compare and to log ("height", "width", or "height, 3 by width").
function PB.byText(by)
    if type(by) ~= "table" then return tostring(by or "height") end
    return string.format("%s, %d by %s: %s", tostring(by.base), #(by.others or {}), by.base == "width" and "height" or "width",
        table.concat(by.others or {}, ","))
end

--- Fill: which pages are stretched to the whole room. A page whose shape is
--- further from the room's than PB.FILL_MAX (a magazine's double page on an
--- upright screen) keeps its shape: stretched, it would be unreadable.
--- true: every page (also when the pages' shape isn't known); false: none
--- (every page is too far off); { keep = { names, sorted } }: all but these.
PB.FILL_MAX = 1.25
function PB.fillPlan(shape, room_w, room_h, vh)
    if not (tonumber(room_w) and tonumber(room_h)) or room_h <= 0 or room_w <= 0 then return true end
    local room = room_w / (room_h * (vh or PB.VH) / 100)
    local function far(a)
        local r = a / room
        if r < 1 then r = 1 / r end
        return r > PB.FILL_MAX
    end
    if type(shape) == "number" and shape > 0 then return not far(shape) end
    if type(shape) ~= "table" then return true end
    local keep, pages = {}, 0
    for name, a in pairs(shape) do
        if type(a) == "number" and a > 0 then
            pages = pages + 1
            if far(a) then keep[#keep + 1] = name end
        end
    end
    if #keep == 0 then return true end
    if #keep == pages then return false end
    table.sort(keep)
    return { keep = keep }
end

--- A fill plan as text, to compare and to log ("no", "all", "all but 2: a.jpg,b.jpg").
function PB.fillText(fill)
    if not fill then return "no" end
    if type(fill) ~= "table" then return "all" end
    return string.format("all but %d: %s", #(fill.keep or {}), table.concat(fill.keep or {}, ","))
end

--- Fill for books with no choice of their own (Settings → Reader). Off unless chosen.
function PB.fillDefault()
    return G_reader_settings:readSetting("gzreader_pb_fill_default") == true
end

--- Should this book's pages fill the screen? Its own choice, else the default.
--- ds: the book's settings.
function PB.fillWanted(ds)
    local own = ds and ds:readSetting("gzreader_pb_fill_screen")
    if own == nil then return PB.fillDefault() end
    return own == true
end

--- File names of the book's pictures that are wider than w:h.
--- read(path) -> the file's bytes inside the EPUB.
function PB.widePictures(read, w, h)
    local out = {}
    local ok_s, Sync = pcall(require, "gzreader_sync")
    if not ok_s or type(read) ~= "function" then return out end
    local ok, spine = pcall(Sync.parseSpine, read)
    if not ok or not spine then return out end
    local seen = {}
    for _i, href in ipairs(spine.frag) do
        local html = read(href)
        local base = href:match("^(.*/)") or ""
        for src in (html or ""):gmatch("<[%w:]*img[^>]-src%s*=%s*[\"']([^\"']+)[\"']") do
            local path = Sync.normalizeHref(base .. src)
            local name = src:match("([^/]+)$")
            if name and not seen[path] then
                seen[path] = true
                local iw, ih = PB.imageSize(read(path))
                if iw and ih and ih > 0 and iw / ih > w / h * 1.05 then out[#out + 1] = name end
            end
        end
    end
    table.sort(out)
    return out
end

--- Screen space for a page, between the title bar and the footer:
--- { top = margin (unscaled px) for the title bar, vh = picture height }.
PB.VH = 100
function PB.layout(ui)
    local Screen = require("device").screen
    local H = Screen:getHeight()
    local view = ui.view
    local footer = view and view.footer
    local footer_h = 0
    if footer then
        local ok, h = pcall(footer.getHeight, footer)
        footer_h = ok and tonumber(h) or 0
    end
    local scale = Screen:scaleBySize(1000) / 1000
    -- ZenOS's title bar (clock…): ZenOS adds its height to the top margin
    -- itself when the margins are applied; reserve it here only if it can't
    local header_h = view and view._zen_header_dimen and tonumber(view._zen_header_dimen.h) or 0
    -- (it doesn't when the status bar overlaps the page: then 0 is reserved,
    -- and 1.2.6 put the page under the clock)
    local zen_reserved = ui.document and tonumber(ui.document._zen_top_status_bar_reserved_height) or 0
    -- (the title bar hidden with a tap and its room given to the pictures:
    -- still ZenOS's to reserve when it shows again, PB.fillsHiddenBars)
    if ui.document and ui.document._gz_top_freed then zen_reserved = math.max(zen_reserved, 1) end
    local top = (header_h > 0 and zen_reserved <= 0) and math.ceil(header_h / scale) + 2 or 0
    -- KOReader adds the status bar's height to the bottom margin, but only
    -- its height when the margins are set: it grows when its text appears
    -- ("16 min left in chapter"), and with "overlap status bar" it isn't
    -- added at all. 1.2.5's pages ran under it: the whole status bar is kept
    -- when it overlaps. No spare beside that (it was 4, with the pictures at
    -- 99% of the room: a strip of white under every page, which the owner
    -- found on his Scribe); a picture now takes all of the room.
    local bottom = 0
    if footer and (footer.reclaim_height or (footer.settings and footer.settings.reclaim_height)) then
        bottom = bottom + math.ceil(footer_h / scale)
    end
    -- (the room a page gets: without the title bar's height where ZenOS reserves it)
    local reserved = zen_reserved > 1 and zen_reserved or 0
    -- (a status bar hidden with a tap keeps its height, but its room goes to the pictures)
    local footer_room = footer_h
    if footer and footer.mode_list and footer.mode == footer.mode_list.off and PB.fillOn() then footer_room = 0 end
    return { top = top, bottom = bottom, vh = PB.VH, header = header_h, footer = footer_h, screen = H,
        avail_w = Screen:getWidth(), avail_h = H - math.ceil((top + bottom) * scale) - footer_room - reserved }
end

--- The style tweak for this book on this screen (wide pictures looked up once per book).
--- Opening a book reads every picture's size to find the wide ones: that
--- took about a minute for Diary of a Wimpy Kid (230 pictures) on a Kindle 3,
--- and 1.2.0 did it on the screen's thread. Now in a background process,
--- once per book; until it's done no picture is treated as wide.
--- on_ready(ui) (optional): called with the open reader once the sizes are
--- known (also when they couldn't be read: then no picture counts as wide).
function PB.scanInBackground(ui, lay, on_ready)
    if PB.scanning or not (ui.document and ui.document.file and ui.doc_settings) then return end
    PB.scanning = ui.document.file -- (the book whose pictures are being measured)
    local file, w, h = ui.document.file, lay.avail_w, lay.avail_h
    Log.info("picture book: reading picture sizes in the background")
    require("gzreader_async").background(function()
        local Archiver = require("ffi/archiver")
        local r = Archiver.Reader:new()
        if not r:open(file) then return nil end
        for _e in r:iterate() do end
        local list = PB.widePictures(function(p) return r:extractToMemory(p) end, w, h)
        r:close()
        return list
    end, function(list, err)
        PB.scanning = nil
        if type(list) ~= "table" then
            Log.info("picture book: picture sizes not read:", tostring(err))
            list = {}
        end
        Log.info("picture book: wide pictures", #list)
        -- the book may have been reloaded meanwhile (a new reader): use the open one
        local okr, ReaderUI = pcall(require, "apps/reader/readerui")
        local cur = okr and ReaderUI.instance or nil
        if cur and cur.document and cur.document.file == file and cur.doc_settings then
            PB.saveWide(cur, cur.doc_settings, list)
            if on_ready then on_ready(cur) end
        else
            -- closed meanwhile: into the book's saved settings
            local okd, DocSettings = pcall(require, "docsettings")
            if okd then
                local ds = DocSettings:open(file)
                PB.saveWide(nil, ds, list)
                ds:flush()
            end
        end
        -- a picture book opened meanwhile, waiting for this one: its turn now
        local waiting = PB.waiting
        PB.waiting = nil
        if waiting and cur and cur.document and cur.document.file == waiting.file and cur.doc_settings and not PB.isOn(cur) then
            PB.set(cur, true, waiting.opts)
        end
    end, "picture sizes", { timeout = 900 })
end


--- read(path) for the open book's files, or nil.
function PB.reader(doc)
    if not doc or type(doc.getDocumentFileContent) ~= "function" then return nil end
    return function(p) return doc:getDocumentFileContent(p) end
end

--- The open book's invisible text layers (PB.textLayers), {} when none.
function PB.layersOf(doc)
    local read = PB.reader(doc)
    if not read then return {} end
    local ok, list = pcall(PB.textLayers, read)
    return ok and type(list) == "table" and list or {}
end

--- Is this a picture book? (EPUB whose chapter files are pictures, not text.)
function PB.detect(doc)
    if not doc or doc.info.has_pages or type(doc.getDocumentFileContent) ~= "function" then return false end
    return PB.detectWith(function(p) return doc:getDocumentFileContent(p) end)
end

--- The same from the EPUB's files: read(path) -> a file inside the EPUB.
function PB.detectWith(read)
    local ok_s, Sync = pcall(require, "gzreader_sync")
    if not ok_s then return false end
    local ok, spine = pcall(Sync.parseSpine, read)
    if not ok or not spine or #spine.frag < 1 then return false end
    local sampled, pictures, text_total, img_total = 0, 0, 0, 0
    local function sample(body)
        sampled = sampled + 1
        local imgs = select(2, body:gsub("<[%w:]*img[%s>/]", "")) + select(2, body:gsub("<[%w:]*image[%s>/]", ""))
        local text = body:gsub("<[^>]*>", " "):gsub("&[#%w]+;", " "):gsub("%s+", "")
        img_total = img_total + imgs
        text_total = text_total + #text
        if imgs > 0 and #text < 100 * imgs then pictures = pictures + 1 end
    end
    local layers = PB.textLayers(read)
    local function bodyOf(html)
        local body = html:match("<[%w:]*body[^>]*>(.*)</[%w:]*body>") or html
        return #layers > 0 and PB.withoutLayers(body, layers) or body
    end
    local n = #spine.frag
    local unit = "files,"
    if n >= PB.FEW_FILES then
        -- skip the first and last few (cover, title, copyright pages)
        local first, last = 3, n - 1
        local step = math.max(1, math.floor((last - first) / 10))
        for i = first, last, step do
            local html = read(spine.frag[i])
            if html then sample(bodyOf(html)) end
            if sampled >= 12 then break end
        end
    else
        -- the whole book in a few big files (one file of 450 pictures, a
        -- cover page and a contents page): skipping the first and last few
        -- left nothing to look at (1.26.4 said "0 files … no"). Look at
        -- parts of the book instead: all of it cut into 12, without the
        -- first and last part.
        local all = {}
        for i = 1, n do
            local html = read(spine.frag[i])
            if html then all[#all + 1] = bodyOf(html) end
        end
        local book = table.concat(all, "\n")
        local len, parts = #book, 12
        local cuts = { 1 }
        for k = 1, parts - 1 do
            -- cut before a tag, so no tag is counted in two parts or none
            local at = book:find("<", math.floor(k * len / parts) + 1, true) or (len + 1)
            cuts[#cuts + 1] = math.max(at, cuts[#cuts])
        end
        cuts[#cuts + 1] = len + 1
        for k = 2, parts - 1 do
            sample(book:sub(cuts[k], cuts[k + 1] - 1))
        end
        unit = "parts of " .. n .. " files,"
    end
    local yes = sampled >= 2 and pictures >= sampled * 0.7 and img_total >= sampled
    if #layers > 0 then unit = unit .. " invisible text layers " .. table.concat(layers, " ") .. "," end
    Log.info("picture book check:", sampled, unit, pictures, "pictures-only,", img_total, "images,", text_total, "chars ->", yes and "yes" or "no")
    return yes
end
PB.FEW_FILES = 6
--- The check's version, kept with each book checked (2: fixed-layout books'
--- invisible text layers left out).
PB.CHECK = 3

local function stripOurs(css)
    if not css then return nil end
    local a = css:find(MARK_BEGIN, 1, true)
    local b = css:find(MARK_END, 1, true)
    if a and b then css = css:sub(1, a - 1) .. css:sub(b + #MARK_END) end
    css = css:gsub("^%s+", ""):gsub("%s+$", "")
    return css ~= "" and css or nil
end

function PB.isOn(ui)
    local st = ui.styletweak
    return st ~= nil and st.book_style_tweak_enabled == true and type(st.book_style_tweak) == "string"
        and st.book_style_tweak:find(MARK_BEGIN, 1, true) ~= nil
end




--- Is the open book fitted with Fill (its pages stretched to the whole room)?
function PB.isFilled(ui)
    return PB.isOn(ui) and ui.styletweak.book_style_tweak:find(FILL_MARK, 1, true) ~= nil
end

--- Fit pictures for the open book as reader controls shows it: 1 Off, 2 On
--- (each page its own shape), 3 Fill, 4 Crop & Fill. A book
--- that asked for Fill but whose pages are all too far from the screen's shape
--- (PB.fillPlan) still says Fill: it's what was chosen.
function PB.choice(ui)
    if not PB.isOn(ui) then return 1 end
    if ui.doc_settings and ui.doc_settings:readSetting("gzreader_pb_crop") == true then return 4 end
    if PB.isFilled(ui) or (ui.doc_settings and ui.doc_settings:readSetting("gzreader_pb_filled") == true) then return 3 end
    return 2
end

--- Choose one of them for the open book (kept with the book; the book
--- reopens). True when something changed.
function PB.choose(ui, n)
    if n == PB.choice(ui) then return false end
    if n == 1 then return PB.set(ui, false) end
    local ok = PB.set(ui, true, { fill = n == 3 or n == 4, crop = n == 4 })
    if ok and not PB.isOn(ui) then
        -- (the pictures are measured first, in the background: say so,
        -- or the tap seems to do nothing for a minute)
        UIManager:show(Notification:new{ text = _("Picture book: the pages will be fitted to the screen in a moment…") })
    end
    return ok
end

--- Changing the layout of an open book made crengine lay the whole book out
--- again for each change (two margin changes and the style: three layouts,
--- several seconds each on a Kindle 3), then KOReader re-laid it out once
--- more in the background and reloaded it (the "random refreshes"), and
--- because pictures become blocks (display: block, a change to how the DOM
--- is built) it asked "Styles have changed in such a way…", a box only Press
--- or Back answer. Now the new layout is saved with the book, its layout
--- cache dropped, and the book reopened once: crengine builds it with the
--- picture-book style from the start. No relayouts, no prompt.
function PB.reopen(ui)
    PB.reopening = true
    UIManager:nextTick(function()
        PB.reopening = nil
        local d = ui.document
        if not d or ui.tearing_down then return end
        if d.invalidateCacheFile then pcall(d.invalidateCacheFile, d) end
        Log.info("picture book: reopening the book with its new layout")
        ui:reloadDocument(nil, true)
    end)
end

--- Turn it on or off for the open book (saved, then the book reopens).
--- opts.reopen = false: only save it (applies the next time the book opens).
function PB.set(ui, on, opts)
    opts = opts or {}
    local st = ui.styletweak
    local cfg = ui.document and ui.document.configurable
    if not st or not cfg then return false end
    local rest = stripOurs(st.book_style_tweak)
    if on then
        -- Fill chosen for this book (opts.fill): kept now, so it holds while the
        -- pictures are measured first; what's handed on doesn't say it again
        -- (a later choice mustn't be undone when the measuring ends)
        if opts.fill ~= nil then
            ui.doc_settings:saveSetting("gzreader_pb_crop", opts.crop == true)
            ui.doc_settings:saveSetting("gzreader_pb_fill_screen", opts.fill and true or false)
            opts = { reopen = opts.reopen }
        end
        local lay = PB.layout(ui)
        local wide = ui.doc_settings:readSetting("gzreader_pb_wide")
        if type(wide) ~= "table" and PB.isFixedLayout(PB.reader(ui.document)) then
            -- a fixed-layout book: every picture is a page, none to keep at its
            -- own size. (The BOOK's 410 pictures, 264 MB, were read for 13 min
            -- in the background on a Paperwhite 3, slowing it, then the job failed.)
            wide = {}
            ui.doc_settings:saveSetting("gzreader_pb_wide", wide)
        end
        if type(wide) ~= "table" then
            -- the picture sizes first (wide ones such as a logo or a blank
            -- spacer would otherwise fill a page), then this again
            if PB.scanning == ui.document.file then return true end -- (fitted when that's done)
            if PB.scanning then
                -- another book's pictures (opened just before): this one's
                -- next. (It used to return here and never fit this book: a
                -- second picture book opened, or Fit pictures to the screen
                -- tapped, while the first one's were measured did nothing.)
                PB.waiting = { file = ui.document.file, opts = opts }
                return true
            end
            local ok = pcall(PB.scanInBackground, ui, lay, function(cur) PB.set(cur, true, opts) end)
            if ok and PB.scanning then return true end
            wide = {}
        end
        local layers = PB.layersOf(ui.document)
        ui.doc_settings:saveSetting("gzreader_pb_layers", layers)
        -- a fixed-layout book's pages are all one shape: which side of the room they fill
        local shape = ui.doc_settings:readSetting("gzreader_pb_shape")
        -- (an older GZreader kept one shape for every page: looked at again, page by page)
        if shape == nil or (shape and ui.doc_settings:readSetting("gzreader_pb_shapes") ~= PB.SHAPES) then
            local read = PB.reader(ui.document)
            local oks, a = pcall(function() return PB.isFixedLayout(read) and PB.pageShape(read) or false end)
            shape = oks and a or false
            ui.doc_settings:saveSetting("gzreader_pb_shape", shape)
            ui.doc_settings:saveSetting("gzreader_pb_shapes", PB.SHAPES)
        end
        local by = PB.fitBy(shape, lay.avail_w, lay.avail_h, lay.vh)
        ui.doc_settings:saveSetting("gzreader_pb_by", by)
        -- Fill: this book's choice, else the default (what was wanted is kept:
        -- PB.onOpen fits the book again when it's no longer what's wanted)
        local want = PB.fillWanted(ui.doc_settings)
        local fill = want and PB.fillPlan(shape, lay.avail_w, lay.avail_h, lay.vh) or false
        ui.doc_settings:saveSetting("gzreader_pb_filled", want)
        ui.doc_settings:saveSetting("gzreader_pb_fill_plan", fill)
        st.book_style_tweak = (rest and (rest .. "\n") or "") .. PB.css(lay.vh, wide, layers, by, fill)
        st.book_style_tweak_enabled = true
        ui.doc_settings:saveSetting("gzreader_pb_vh", lay.vh)
        if not ui.doc_settings:readSetting("gzreader_pb_margins") then
            local h = cfg.h_page_margins or { 15, 15 }
            ui.doc_settings:saveSetting("gzreader_pb_margins",
                { h[1], cfg.t_page_margin, h[2], cfg.b_page_margin, cfg.sync_t_b_page_margins })
        end
        cfg.h_page_margins = { 0, 0 }
        cfg.t_page_margin = lay.top
        cfg.b_page_margin = lay.bottom
        cfg.sync_t_b_page_margins = 0
        if ui.doc_settings:readSetting("gzreader_pb_smooth") == nil then
            ui.doc_settings:saveSetting("gzreader_pb_smooth", cfg.smooth_scaling == 1)
        end
        cfg.smooth_scaling = 1
        -- (this Kindle's layout: books recognized before they're opened get it: PB.prefit)
        G_reader_settings:saveSetting("gzreader_pb_layout", { top = lay.top, bottom = lay.bottom, vh = lay.vh,
            avail_w = lay.avail_w, avail_h = lay.avail_h })
        ui.doc_settings:saveSetting("gzreader_pb_fit", { top = lay.top, bottom = lay.bottom })
        Log.info("picture book layout: screen", lay.screen, "title bar", lay.header, "footer", lay.footer,
            "margins top", lay.top, "bottom", lay.bottom, "pictures", lay.vh .. "vh", "wide ones kept as they are", #wide,
            "room", lay.avail_w .. "x" .. lay.avail_h, "page shape", type(shape) == "number" and string.format("%.3f", shape)
                or type(shape) == "table" and "one per page" or "?", "fitted by", PB.byText(by), "fill", PB.fillText(fill))
    else
        st.book_style_tweak = rest
        if not rest then st.book_style_tweak_enabled = nil end
        local old = ui.doc_settings:readSetting("gzreader_pb_margins")
        if type(old) == "table" then
            cfg.h_page_margins = { old[1] or 15, old[3] or 15 }
            cfg.t_page_margin, cfg.b_page_margin = old[2] or 15, old[4] or 15
            if old[5] ~= nil then cfg.sync_t_b_page_margins = old[5] end
        end
        ui.doc_settings:delSetting("gzreader_pb_margins")
        local smooth = ui.doc_settings:readSetting("gzreader_pb_smooth")
        if smooth ~= nil then cfg.smooth_scaling = smooth and 1 or 0 end
        ui.doc_settings:delSetting("gzreader_pb_smooth")
    end
    ui.doc_settings:saveSetting("gzreader_picture_book", on and true or false)
    ui.doc_settings:saveSetting("gzreader_pb_check", PB.CHECK)
    Log.info("picture book", on and "on" or "off")
    if opts.reopen ~= false then PB.reopen(ui) end
    return true
end

--- The wide pictures found in the background: added to the saved style, so
--- they keep their own size from the next time the book opens (not now: that
--- would mean another reopen).
function PB.saveWide(ui, ds, list)
    ds:saveSetting("gzreader_pb_wide", list)
    if #list == 0 then return end
    local vh = tonumber(ds:readSetting("gzreader_pb_vh")) or PB.VH
    local layers = ds:readSetting("gzreader_pb_layers")
    if type(layers) ~= "table" then layers = nil end
    -- (as it was fitted: the side the pages fill, and Fill)
    local by, fill = ds:readSetting("gzreader_pb_by"), ds:readSetting("gzreader_pb_fill_plan")
    if ui and ui.styletweak then
        local st = ui.styletweak
        if PB.isOn(ui) then st.book_style_tweak = (stripOurs(st.book_style_tweak) and (stripOurs(st.book_style_tweak) .. "\n") or "") .. PB.css(vh, list, layers, by, fill) end
    else
        local css = ds:readSetting("book_style_tweak")
        if type(css) == "string" and css:find(MARK_BEGIN, 1, true) then
            local rest = stripOurs(css)
            ds:saveSetting("book_style_tweak", (rest and (rest .. "\n") or "") .. PB.css(vh, list, layers, by, fill))
        end
    end
end

--- On opening a book: recognize picture books once and fit them.
function PB.onOpen(ui)
    if not ui.doc_settings then return end
    if ui.document then
        ui.document._gz_crop_page = PB.choice(ui) == 4 and require("gzreader_pagecrop").draw or nil
    end
    local known = ui.doc_settings:readSetting("gzreader_picture_book")
    if known == true and PB.isOn(ui) and not ui.styletweak.book_style_tweak:find("/* v" .. PB.VERSION .. " */", 1, true) then
        -- fitted by an older version (page under the status bar, the
        -- "Styles have changed" box): fit it again, once
        UIManager:nextTick(function() if ui.document then PB.set(ui, true) end end)
        return
    end
    if known == true and PB.isOn(ui) and PB.fillWanted(ui.doc_settings) ~= (ui.doc_settings:readSetting("gzreader_pb_filled") == true) then
        -- fitted while Fill's default was the other way (the book has no
        -- choice of its own), or before it was opened: as it's wanted now, once
        UIManager:nextTick(function() if ui.document then PB.set(ui, true) end end)
        return
    end
    local fit = ui.doc_settings:readSetting("gzreader_pb_fit")
    if known == true and PB.isOn(ui) and type(fit) == "table" then
        -- fitted before it was first opened (PB.prefit): for this Kindle's
        -- layout as it was then; if the title bar or footer changed since, again
        local lay = PB.layout(ui)
        if lay.top ~= fit.top or lay.bottom ~= fit.bottom then
            UIManager:nextTick(function() if ui.document then PB.set(ui, true) end end)
        end
        return
    end
    if known == true and not PB.isOn(ui) then
        -- recognized, but closed before it was fitted: finish now
        UIManager:nextTick(function() if ui.document then PB.set(ui, true) end end)
        return
    end
    if known == false and (tonumber(ui.doc_settings:readSetting("gzreader_pb_check")) or 1) < PB.CHECK
            and ui.doc_settings:readSetting("gzreader_pb_vh") == nil and PB.isFixedLayout(PB.reader(ui.document)) then
        -- a fixed-layout book found "no" before its invisible text layers
        -- were left out of the check: once more (not one fitted and then
        -- turned off: that one has gzreader_pb_vh)
        known = nil
    end
    if known ~= nil then return end
    if G_reader_settings:isFalse("gzreader_picture_book_auto") then return end
    local yes = PB.detect(ui.document)
    ui.doc_settings:saveSetting("gzreader_picture_book", yes)
    ui.doc_settings:saveSetting("gzreader_pb_check", PB.CHECK)
    if yes then
        UIManager:nextTick(function()
            if ui.document and PB.set(ui, true) then
                UIManager:show(Notification:new{ text = _("Picture book: the pages will be fitted to the screen in a moment…") })
            end
        end)
    end
end

--- Books just downloaded or brought by the computer: recognized and fitted
--- before they're first opened, in the background. Otherwise the first
--- opening read every picture (in the background, 22 s for Diary of a Wimpy
--- Kid on a Kindle DX) and then opened the book a second time with the new
--- layout. Fitted needs this Kindle's layout (title bar, footer): known once
--- a picture book has been fitted here; until then it's only recognized and
--- its pictures measured, and the first opening fits it (one reopen).
PB.queue = {}
function PB.prepare(file)
    -- (the tests turn it off where it isn't what they check)
    if rawget(_G, "GZ_NO_PB_PREPARE") or type(file) ~= "string" or not file:lower():match("%.epub$") then return end
    if G_reader_settings:readSetting("gzreader_picture_book_auto") == false then return end
    for _i, f in ipairs(PB.queue) do if f == file then return end end
    PB.queue[#PB.queue + 1] = file
    if #PB.queue == 1 then UIManager:scheduleIn(PB.PREPARE_DELAY or 10, PB.safeNext) end
end

function PB.safeNext()
    local ok, err = pcall(PB.prepareNext)
    if not ok then
        Log.warn("picture book: preparing:", tostring(err))
        PB.queue = {}
    end
end

local function openNow(file)
    local okr, ReaderUI = pcall(require, "apps/reader/readerui")
    local cur = okr and ReaderUI.instance or nil
    return cur and cur.document and cur.document.file == file
end

function PB.prepareNext()
    local file = PB.queue[1]
    if not file then return end
    -- a book being laid out in the background (gzreader_layout.lua): after it
    -- (two book processes at once ran a Kindle 3 out of memory: the check failed)
    local L = package.loaded["gzreader_layout"]
    if type(L) == "table" and L.running then return UIManager:scheduleIn(30, PB.safeNext) end
    local okd, DocSettings = pcall(require, "docsettings")
    if not okd or openNow(file) or DocSettings:open(file):readSetting("gzreader_picture_book") ~= nil then
        table.remove(PB.queue, 1)
        if #PB.queue > 0 then UIManager:scheduleIn(1, PB.safeNext) end
        return
    end
    local lay = G_reader_settings:readSetting("gzreader_pb_layout")
    local Screen = require("device").screen
    local w = type(lay) == "table" and tonumber(lay.avail_w) or Screen:getWidth()
    local h = type(lay) == "table" and tonumber(lay.avail_h) or math.floor(Screen:getHeight() * 0.95)
    require("gzreader_async").background(function()
        local Archiver = require("ffi/archiver")
        local r = Archiver.Reader:new()
        if not r:open(file) then return nil end
        for _e in r:iterate() do end
        local read = function(p) return r:extractToMemory(p) end
        local yes = PB.detectWith(read)
        local fixed = yes and PB.isFixedLayout(read)
        local wide = yes and not fixed and PB.widePictures(read, w, h) or {}
        local layers = yes and PB.textLayers(read) or {}
        local shape = fixed and PB.pageShape(read) or false
        r:close()
        return { yes = yes, wide = wide, layers = layers, shape = shape }
    end, function(res, err)
        if err == "busy" then return UIManager:scheduleIn(30, PB.safeNext) end -- (another job: later)
        table.remove(PB.queue, 1)
        if type(res) == "table" then
            local shape = (type(res.shape) == "table" or type(res.shape) == "number") and res.shape or false
            local ok, e = pcall(PB.prefit, file, res.yes == true, type(res.wide) == "table" and res.wide or {},
                type(res.layers) == "table" and res.layers or {}, shape)
            if not ok then Log.warn("picture book: couldn't prepare", tostring(e)) end
        else
            Log.info("picture book: not checked before opening:", tostring(err))
        end
        if #PB.queue > 0 then UIManager:scheduleIn(2, PB.safeNext) end
    end, "picture book check", { timeout = 900 })
end

--- Save what was found with the book (not when it was opened meanwhile).
function PB.prefit(file, yes, wide, layers, shape)
    if openNow(file) then return false end
    local DocSettings = require("docsettings")
    local ds = DocSettings:open(file)
    if ds:readSetting("gzreader_picture_book") ~= nil then return false end
    ds:saveSetting("gzreader_picture_book", yes)
    ds:saveSetting("gzreader_pb_check", PB.CHECK)
    local fitted = false
    if yes then
        ds:saveSetting("gzreader_pb_wide", wide)
        ds:saveSetting("gzreader_pb_layers", layers or {})
        local lay = G_reader_settings:readSetting("gzreader_pb_layout")
        if type(lay) == "table" and tonumber(lay.top) and tonumber(lay.bottom) then
            local function def(k, d)
                local v = G_reader_settings:readSetting("copt_" .. k)
                if v == nil then return d end
                return v
            end
            local hm = def("h_page_margins", { 15, 15 })
            local vh = tonumber(lay.vh) or PB.VH
            -- what PB.set keeps to put back when it's turned off
            ds:saveSetting("gzreader_pb_margins", { hm[1], def("t_page_margin", 15), hm[2], def("b_page_margin", 15),
                def("sync_t_b_page_margins", nil) })
            ds:saveSetting("gzreader_pb_smooth", def("smooth_scaling", 0) == 1)
            ds:saveSetting("gzreader_pb_vh", vh)
            ds:saveSetting("copt_h_page_margins", { 0, 0 })
            ds:saveSetting("copt_t_page_margin", lay.top)
            ds:saveSetting("copt_b_page_margin", lay.bottom)
            ds:saveSetting("copt_sync_t_b_page_margins", 0)
            ds:saveSetting("copt_smooth_scaling", 1)
            local by = PB.fitBy(shape, lay.avail_w, lay.avail_h, vh)
            if shape ~= nil then
                ds:saveSetting("gzreader_pb_shape", shape)
                ds:saveSetting("gzreader_pb_shapes", PB.SHAPES)
            end
            ds:saveSetting("gzreader_pb_by", by)
            -- (a new book has no choice of its own: Fill as the default says)
            local want = PB.fillDefault()
            local fill = want and PB.fillPlan(shape, lay.avail_w, lay.avail_h, vh) or false
            ds:saveSetting("gzreader_pb_filled", want)
            ds:saveSetting("gzreader_pb_fill_plan", fill)
            ds:saveSetting("book_style_tweak", PB.css(vh, wide, layers, by, fill))
            ds:saveSetting("book_style_tweak_enabled", true)
            ds:saveSetting("gzreader_pb_fit", { top = lay.top, bottom = lay.bottom })
            fitted = true
        end
    end
    ds:flush()
    Log.info("picture book check before opening:", (file:match("[^/]+$")), yes and (fitted and "yes, fitted" or "yes") or "no",
        yes and ("(wide pictures " .. #wide .. ")") or "")
    return true
end

--- Options (Settings: the whole Kindle)
--- Pictures bigger when the bars are hidden: a tap that hides the title bar
--- and the status bar gives their room to the pictures (the book is laid out
--- again: KOReader keeps the status bar's room in an EPUB while it's hidden,
--- ZenOS the title bar's). On unless turned off.
function PB.fillOn()
    return G_reader_settings:readSetting("gzreader_pb_fill_hidden") ~= false
end

--- Does this open book's pictures take the room of hidden bars?
function PB.fillsHiddenBars(ui)
    if not ui or not PB.fillOn() then return false end
    if ui.styletweak and PB.isOn(ui) then return true end
    -- (while the book is still being set up: its saved style)
    local ds = ui.doc_settings
    local css = ds and ds:readSetting("book_style_tweak")
    return ds ~= nil and ds:readSetting("book_style_tweak_enabled") == true and type(css) == "string"
        and css:find(MARK_BEGIN, 1, true) ~= nil
end

--- Hide the bars while a picture book is fitted (the owner, 2026-12-03: "auto
--- hide the footer and status bar when fit pictures is on"). Off unless
--- chosen (Fit pictures' options). When a fitted book opens, the bars are
--- hidden as a tap on them would (ZenOS's Hide on tap: both, the status bar,
--- or the title bar), so the pages take their room ("Bigger when the bars are
--- hidden"); when it closes they're shown again, unless you showed them
--- yourself meanwhile. A tap shows them while reading, as always.
function PB.hideBarsOn()
    return G_reader_settings:isTrue("gzreader_pb_hide_bars")
end

--- What a tap on the bars hides ("both", "bottom", "top"), or false when it doesn't (the status bar locked).
function PB.tapTarget(ui)
    local footer = ui and ui.view and ui.view.footer
    local ok, RSB = pcall(require, "common/reader_status_bar")
    if not ok or type(RSB.getTapHide) ~= "function" then return "both" end
    return RSB.getTapHide(rawget(_G, "__ZEN_UI_PLUGIN"), footer)
end

--- Are the bars a tap hides hidden now?
function PB.barsHidden(ui)
    local target = PB.tapTarget(ui)
    if target == "top" then return G_reader_settings:isTrue("zen_top_bar_tap_hidden") end
    local footer = ui and ui.view and ui.view.footer
    return footer ~= nil and footer.mode_list ~= nil and footer.mode == footer.mode_list.off
end

--- Hide (`hide`) or show the bars as a tap would, unless they're that way already. True when they changed.
function PB.tapBars(ui, hide)
    local footer = ui and ui.view and ui.view.footer
    if not (footer and type(footer.TapFooter) == "function") or not PB.tapTarget(ui) then return false end
    if PB.barsHidden(ui) == (hide and true or false) then return false end
    local ok = pcall(footer.TapFooter, footer)
    return ok and PB.barsHidden(ui) == (hide and true or false)
end

--- A fitted book has opened: its bars hidden, when that's chosen. True when they were.
function PB.autoHideBars(ui)
    if not (ui and ui.document and PB.hideBarsOn() and PB.isOn(ui)) or ui._gz_pb_hid then return false end
    if not PB.tapBars(ui, true) then return false end
    ui._gz_pb_hid = true
    Log.info("picture book: the bars hidden while it's open")
    return true
end

--- The book closes (or the option's turned off): the bars it hid shown again. True when they were.
function PB.restoreBars(ui)
    if not (ui and ui._gz_pb_hid) then return false end
    ui._gz_pb_hid = nil
    local shown = PB.tapBars(ui, false)
    if shown then Log.info("picture book: the bars shown again") end
    return shown
end

--- Which of the open book's bars are hidden with a tap: "status bar title bar",
--- as "1 0" (the status bar hidden, the title bar shown).
function PB.barsState(ui)
    local footer = ui and ui.view and ui.view.footer
    local bottom = footer and footer.mode_list and footer.mode == footer.mode_list.off
    local top = G_reader_settings:isTrue("zen_top_bar_tap_hidden")
    return (bottom and "1" or "0") .. " " .. (top and "1" or "0")
end

--[[ The bars were hidden or shown: the book's margins set again, so the
pictures grow into their room or make room for them.

KOReader says "the status bar's visibility changed" several times while a
book opens (five on the owner's Scribe, in one second), and each one laid
the whole book out again: six layouts of a 264 MB book in a minute. So the
calls are gathered for PB.BARS_SETTLE seconds, and the book is laid out
only when the bars aren't as they were at this reader's last layout (once
after it opens, whatever they are). ]]
PB.BARS_SETTLE = 0.2
function PB.onBarsChanged(ui)
    if not (ui and ui.document and ui.document.configurable and ui.handleEvent) then return end
    if not PB.fillsHiddenBars(ui) then return end
    if PB.barsLater then pcall(function() UIManager:unschedule(PB.barsLater) end) end
    PB.barsLater = function()
        PB.barsLater = nil
        pcall(PB.applyBars, ui)
    end
    if (PB.BARS_SETTLE or 0) <= 0 then return PB.barsLater() end
    UIManager:scheduleIn(PB.BARS_SETTLE, PB.barsLater)
end

--- The bars as they are now, against the last layout's: the margins set
--- again when they differ. True when the book was laid out again.
function PB.applyBars(ui)
    if not (ui and ui.document and ui.document.configurable and ui.handleEvent) or ui.tearing_down then return false end
    if not PB.fillsHiddenBars(ui) then return false end
    local state = PB.barsState(ui)
    -- (a reader just made, also when the book was reloaded: how its margins
    -- were set isn't known, so the first time always lays it out)
    if state == ui._gz_bars_laid then return false end
    ui._gz_bars_laid = state
    local Event = require("ui/event")
    Log.info("picture book: bars hidden or shown (" .. state .. "), pictures laid out again")
    ui:handleEvent(Event:new("SetPageBottomMargin", ui.document.configurable.b_page_margin))
    -- the room's shape changed with the bars: a page that filled its height
    -- may now fill its width (a letter page on a 3:4 screen), or back. Looked
    -- at once the bars have settled (here they still say how they were).
    pcall(function()
        if PB.checkFitLater then UIManager:unschedule(PB.checkFitLater) end
        PB.checkFitLater = function() pcall(PB.checkFit, ui) end
        UIManager:scheduleIn(0.3, PB.checkFitLater)
    end)
    return true
end

--- The open, fitted book's pages fitted by the side that fills the room as
--- it is now (PB.fitBy); the style changed and applied when it isn't. True
--- when it changed.
function PB.checkFit(ui)
    if not (ui and ui.document and not ui.tearing_down) then return false end
    local ds, st = ui.doc_settings, ui.styletweak
    local shape = ds and ds:readSetting("gzreader_pb_shape")
    if (type(shape) ~= "number" and type(shape) ~= "table") or not st or not PB.isOn(ui) then return false end
    local lay = PB.layout(ui)
    local by = PB.fitBy(shape, lay.avail_w, lay.avail_h, lay.vh)
    -- (Fill: the pages too far from the room's shape to stretch change with the room too)
    local fill = ds:readSetting("gzreader_pb_filled") == true and PB.fillPlan(shape, lay.avail_w, lay.avail_h, lay.vh) or false
    if PB.byText(by) == PB.byText(ds:readSetting("gzreader_pb_by"))
        and PB.fillText(fill) == PB.fillText(ds:readSetting("gzreader_pb_fill_plan")) then return false end
    local wide, layers = ds:readSetting("gzreader_pb_wide"), ds:readSetting("gzreader_pb_layers")
    local rest = stripOurs(st.book_style_tweak)
    st.book_style_tweak = (rest and (rest .. "\n") or "")
        .. PB.css(lay.vh, type(wide) == "table" and wide or {}, type(layers) == "table" and layers or {}, by, fill)
    ds:saveSetting("gzreader_pb_by", by)
    ds:saveSetting("gzreader_pb_fill_plan", fill)
    Log.info("picture book: pages now fitted by", PB.byText(by), "fill", PB.fillText(fill), "(room", lay.avail_w .. "x" .. lay.avail_h .. ")")
    if type(st.updateCssText) == "function" then pcall(st.updateCssText, st, true) end
    return true
end

--- The options, shown by Fit pictures while a book's pictures are fitted.
function PB.showOptions(ui)
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local function tick(on, text) return (on and "☑ " or "☐ ") .. text end
    local function again() UIManager:close(d); PB.showOptions(ui) end
    d = ButtonDialog:new{
        title = _("Fit pictures to the screen"),
        buttons = {
            { { text = tick(PB.fillOn(), _("Bigger when the bars are hidden")), callback = function()
                G_reader_settings:saveSetting("gzreader_pb_fill_hidden", not PB.fillOn())
                Log.info("picture book: bigger when the bars are hidden", PB.fillOn() and "on" or "off")
                -- (the bars may be hidden now: lay the book out for the new choice)
                local Event = require("ui/event")
                if ui.document and ui.document.configurable and ui.handleEvent then
                    ui:handleEvent(Event:new("SetPageBottomMargin", ui.document.configurable.b_page_margin))
                    UIManager:scheduleIn(0.3, function() pcall(PB.checkFit, ui) end) -- (the room changed: which side the pages fill)
                end
                again()
            end } },
            { { text = tick(PB.hideBarsOn(), _("Hide the bars in picture books")), callback = function()
                G_reader_settings:saveSetting("gzreader_pb_hide_bars", not PB.hideBarsOn())
                Log.info("picture book: hide the bars", PB.hideBarsOn() and "on" or "off")
                if PB.hideBarsOn() then PB.autoHideBars(ui) else PB.restoreBars(ui) end
                again()
            end } },
            { { text = tick(not G_reader_settings:isFalse("gzreader_picture_book_auto"), _("Fit picture books when they're opened")),
                callback = function()
                    G_reader_settings:saveSetting("gzreader_picture_book_auto",
                        G_reader_settings:isFalse("gzreader_picture_book_auto"))
                    again()
                end } },
            { { text = tick(PB.choice(ui) == 3, _("Fill the screen in this book (pages stretched)")), callback = function()
                UIManager:close(d)
                PB.choose(ui, PB.choice(ui) == 3 and 2 or 3)
            end } },
            { { text = tick(PB.fillDefault(), _("Fill the screen in picture books by default")), callback = function()
                G_reader_settings:saveSetting("gzreader_pb_fill_default", not PB.fillDefault())
                Log.info("picture book: fill the screen by default", PB.fillDefault() and "on" or "off")
                -- (this book follows when it has no choice of its own: it reopens)
                if PB.fillWanted(ui.doc_settings) ~= (ui.doc_settings:readSetting("gzreader_pb_filled") == true) then
                    UIManager:close(d)
                    return PB.set(ui, true)
                end
                again()
            end } },
            { { text = _("Turn off for this book"), callback = function()
                UIManager:close(d)
                PB.set(ui, false)
            end } },
            { { text = _("Close"), id = "close", callback = function() UIManager:close(d) end } },
        },
    }
    UIManager:show(d)
    return d
end

--- Settings → Reader → Appearance: Fill for books with no choice of their own.
--- A fitted book that's open follows at once when it has none (it reopens).
function PB.settingsItem()
    return {
        text = _("Picture books fill the screen"),
        help_text = _("Picture books are fitted to the screen with each page in its own shape, so a page that isn't the screen's shape has white at its sides or under it. On: the pages are stretched to fill the whole screen instead. This is for books you haven't chosen for yourself: in a book, reader controls → Layout → Fit pictures → Off, On or Fill sets it for that book."),
        checked_func = function() return PB.fillDefault() end,
        callback = function()
            G_reader_settings:saveSetting("gzreader_pb_fill_default", not PB.fillDefault())
            Log.info("picture book: fill the screen by default", PB.fillDefault() and "on" or "off")
            PB.followDefault()
        end,
    }
end

--- The default changed: the open book, fitted and with no choice of its own,
--- fitted again as it's wanted now. True when it was.
function PB.followDefault()
    local okr, ReaderUI = pcall(require, "apps/reader/readerui")
    local ui = okr and ReaderUI.instance or nil
    if not (ui and ui.document and ui.doc_settings and ui.styletweak and PB.isOn(ui)) then return false end
    if PB.fillWanted(ui.doc_settings) == (ui.doc_settings:readSetting("gzreader_pb_filled") == true) then return false end
    return PB.set(ui, true) == true
end

function PB.menuItem(ui)
    return {
        text_func = function()
            return PB.isOn(ui) and _("Fit pictures to the screen: on") or _("Fit pictures to the screen (picture books)")
        end,
        callback = function()
            -- on: its options (and turning it off); off: on
            if PB.isOn(ui) then return PB.showOptions(ui) end
            local on = not PB.isOn(ui)
            if PB.set(ui, on) and on and not PB.isOn(ui) then
                -- (the pictures are measured first, in the background: say so,
                -- or the tap seems to do nothing for a minute)
                UIManager:show(Notification:new{ text = _("Picture book: the pages will be fitted to the screen in a moment…") })
            end
        end,
    }
end

return PB
