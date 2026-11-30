--[[--
A small PDF writer, for the planner books (gzreader_planner.lua): pages of
rectangles, lines and text in the PDF's own Helvetica (no font is embedded:
every PDF reader has it), with links to other pages of the same PDF or to an
address. Positions are in points from the page's top left (the PDF's own are
from its bottom left: turned here). Colours are { r, g, b } from 0 to 1.

    local W = PdfWriter.new(446.4, 595.2)     -- (a Kindle Scribe's screen, 3:4)
    local p = W:page()
    W:rect(p, 20, 20, 100, 40, { fill = { 0.9, 0.9, 1 }, stroke = { 0, 0, 0 }, width = 1 })
    W:text(p, 30, 45, "January", { size = 18, bold = true })
    W:link(p, 20, 20, 100, 40, 3)              -- (a tap there: page 3)
    local data = W:build()                     -- the file's bytes
]]

local PdfWriter = {}
PdfWriter.__index = PdfWriter

-- Helvetica's and Helvetica-Bold's widths (1/1000 of the size), characters 32 to 126 (their AFM files).
local HELV = { 278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278,
    556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556,
    1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778,
    667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556,
    333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556,
    556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584 }
local HELV_BOLD = { 278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, 278,
    556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 333, 333, 584, 584, 584, 611,
    975, 722, 722, 722, 722, 667, 611, 778, 722, 278, 556, 722, 611, 833, 722, 778,
    667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 333, 278, 333, 584, 556,
    333, 556, 611, 556, 611, 556, 333, 611, 611, 278, 278, 556, 278, 889, 611, 611,
    611, 611, 389, 556, 333, 611, 556, 778, 556, 556, 500, 389, 280, 389, 584 }

-- Characters outside ASCII that WinAnsi has (as UTF-8 → their byte there).
local WIN = { ["\u{2013}"] = 0x96, ["\u{2014}"] = 0x97, ["\u{2018}"] = 0x91, ["\u{2019}"] = 0x92,
    ["\u{201C}"] = 0x93, ["\u{201D}"] = 0x94, ["\u{2022}"] = 0x95, ["\u{2026}"] = 0x85, ["\u{20AC}"] = 0x80,
    ["\u{2039}"] = 0x8B, ["\u{203A}"] = 0x9B }

--- `s` (UTF-8) as WinAnsi bytes: Latin-1 as it is, a few others mapped, the rest "?".
function PdfWriter.winAnsi(s)
    s = tostring(s or "")
    local out = {}
    local i = 1
    while i <= #s do
        local c = s:byte(i)
        local n = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
        local ch = s:sub(i, i + n - 1)
        if n == 1 then out[#out + 1] = ch
        elseif WIN[ch] then out[#out + 1] = string.char(WIN[ch])
        elseif n == 2 then
            local code = (c - 0xC0) * 64 + (s:byte(i + 1) - 0x80)
            out[#out + 1] = (code >= 0xA0 and code <= 0xFF) and string.char(code) or "?"
        else out[#out + 1] = "?" end
        i = i + n
    end
    return table.concat(out)
end

--- The width of `s` (UTF-8) in points at `size`, in Helvetica (`bold`: Helvetica-Bold).
function PdfWriter.width(s, size, bold)
    local t = bold and HELV_BOLD or HELV
    local w = 0
    local b = PdfWriter.winAnsi(s)
    for i = 1, #b do w = w + (t[b:byte(i) - 31] or 556) end
    return w * size / 1000
end

--- `s` cut to fit `max` points at `size` (with "…" when cut).
function PdfWriter.fit(s, size, bold, max)
    s = tostring(s or "")
    if not max or PdfWriter.width(s, size, bold) <= max then return s end
    while #s > 0 and PdfWriter.width(s .. "\u{2026}", size, bold) > max do
        s = s:sub(1, -2):gsub("[\128-\191]+$", ""):gsub("[\192-\255]$", "")
    end
    return s .. "\u{2026}"
end

local function esc(s) return (s:gsub("\\", "\\\\"):gsub("%(", "\\("):gsub("%)", "\\)")) end
local function num(n) return (string.format("%.2f", n):gsub("%.?0+$", "")) end

--- A new PDF of pages `w` × `h` points (`grey`: every colour as its grey, for a grey screen).
function PdfWriter.new(w, h, grey)
    return setmetatable({ w = w, h = h, pages = {}, grey = grey or nil }, PdfWriter)
end

--- A new page at the end; its number (from 1).
function PdfWriter:page()
    self.pages[#self.pages + 1] = { ops = {}, links = {} }
    return #self.pages
end

function PdfWriter:op(p, s) local ops = self.pages[p].ops; ops[#ops + 1] = s end

local function rgb(c, stroke, grey)
    if grey then
        local g = 0.3 * c[1] + 0.59 * c[2] + 0.11 * c[3]
        return string.format("%s %s %s %s", num(g), num(g), num(g), stroke and "RG" or "rg")
    end
    return string.format("%s %s %s %s", num(c[1]), num(c[2]), num(c[3]), stroke and "RG" or "rg")
end

--- A rectangle at (x, y) (its top left), w × h: o.fill and/or o.stroke ({ r, g, b }), o.width (the line's).
function PdfWriter:rect(p, x, y, w, h, o)
    o = o or {}
    local cmd = (o.fill and o.stroke) and "B" or o.fill and "f" or "S"
    local s = {}
    if o.fill then s[#s + 1] = rgb(o.fill, false, self.grey) end
    if o.stroke or not o.fill then s[#s + 1] = rgb(o.stroke or { 0, 0, 0 }, true, self.grey) .. " " .. num(o.width or 0.6) .. " w" end
    if o.dash then s[#s + 1] = "[" .. num(o.dash) .. " " .. num(o.dash) .. "] 0 d" end
    s[#s + 1] = string.format("%s %s %s %s re %s", num(x), num(self.h - y - h), num(w), num(h), cmd)
    if o.dash then s[#s + 1] = "[] 0 d" end
    self:op(p, table.concat(s, " "))
end

--- A line from (x1, y1) to (x2, y2): `c` its colour, `w` its width, `dash` (points) for a dashed one.
function PdfWriter:line(p, x1, y1, x2, y2, c, w, dash)
    self:op(p, string.format("%s %s w %s%s %s m %s %s l S%s", rgb(c or { 0, 0, 0 }, true, self.grey), num(w or 0.6),
        dash and ("[" .. num(dash) .. " " .. num(dash) .. "] 0 d ") or "", num(x1), num(self.h - y1), num(x2), num(self.h - y2),
        dash and " [] 0 d" or ""))
end

--- A circle at (cx, cy) of radius r: o.fill / o.stroke / o.width as for rect.
function PdfWriter:circle(p, cx, cy, r, o)
    o = o or {}
    local k = 0.5523 * r
    local y = self.h - cy
    local path = string.format("%s %s m %s %s %s %s %s %s c %s %s %s %s %s %s c %s %s %s %s %s %s c %s %s %s %s %s %s c",
        num(cx + r), num(y),
        num(cx + r), num(y + k), num(cx + k), num(y + r), num(cx), num(y + r),
        num(cx - k), num(y + r), num(cx - r), num(y + k), num(cx - r), num(y),
        num(cx - r), num(y - k), num(cx - k), num(y - r), num(cx), num(y - r),
        num(cx + k), num(y - r), num(cx + r), num(y - k), num(cx + r), num(y))
    local s = {}
    if o.fill then s[#s + 1] = rgb(o.fill, false, self.grey) end
    if o.stroke or not o.fill then s[#s + 1] = rgb(o.stroke or { 0, 0, 0 }, true, self.grey) .. " " .. num(o.width or 0.6) .. " w" end
    s[#s + 1] = path .. " " .. ((o.fill and o.stroke) and "B" or o.fill and "f" or "S")
    self:op(p, table.concat(s, " "))
end

--- A path through `pts` ({ x1, y1, x2, y2, … }, from the top left): o.close
--- closes it; o.fill / o.stroke / o.width / o.dash as for rect; round ends
--- and corners (a drawn line).
function PdfWriter:path(p, pts, o)
    o = o or {}
    if #pts < 4 then return end
    local s = {}
    if o.fill then s[#s + 1] = rgb(o.fill, false, self.grey) end
    if o.stroke or not o.fill then s[#s + 1] = rgb(o.stroke or { 0, 0, 0 }, true, self.grey) .. " " .. num(o.width or 0.6) .. " w 1 J 1 j" end
    if o.dash then s[#s + 1] = "[" .. num(o.dash) .. " " .. num(o.dash) .. "] 0 d" end
    local d = { num(pts[1]) .. " " .. num(self.h - pts[2]) .. " m" }
    for i = 3, #pts - 1, 2 do d[#d + 1] = num(pts[i]) .. " " .. num(self.h - pts[i + 1]) .. " l" end
    s[#s + 1] = table.concat(d, " ") .. (o.close and " h" or "")
    s[#s + 1] = (o.fill and o.stroke) and "B" or o.fill and "f" or "S"
    if o.dash then s[#s + 1] = "[] 0 d" end
    self:op(p, table.concat(s, " "))
end

--- Text with its baseline at y, starting at x: o.size (10), o.bold, o.color,
--- o.align ("left", "center" or "right" of a box `o.width` wide from x), cut to o.width.
--- o.up: turned to read upwards (a tab down a page's side), x the baseline, y where it starts (its bottom).
function PdfWriter:text(p, x, y, s, o)
    o = o or {}
    local size = o.size or 10
    s = PdfWriter.fit(s, size, o.bold, o.width)
    local w = PdfWriter.width(s, size, o.bold)
    local colour = rgb(o.color or { 0, 0, 0 }, false, self.grey)
    local font = o.bold and "F2" or "F1"
    if o.up then
        if o.align == "center" and o.width then y = y - (o.width - w) / 2 end
        self:op(p, string.format("%s BT /%s %s Tf 0 1 -1 0 %s %s Tm (%s) Tj ET", colour, font, num(size), num(x), num(self.h - y),
            esc(PdfWriter.winAnsi(s))))
        return
    end
    if o.align == "center" and o.width then x = x + (o.width - w) / 2
    elseif o.align == "right" and o.width then x = x + o.width - w end
    self:op(p, string.format("%s BT /%s %s Tf %s %s Td (%s) Tj ET", colour, font, num(size), num(x), num(self.h - y),
        esc(PdfWriter.winAnsi(s))))
end

--- A link over (x, y) w × h: `to` a page number (from 1) of this PDF, or an address (a string).
function PdfWriter:link(p, x, y, w, h, to)
    local links = self.pages[p].links
    links[#links + 1] = { x = x, y = y, w = w, h = h, to = to }
end

--- The PDF file's bytes.
function PdfWriter:build()
    local n = #self.pages
    -- objects: 1 catalog, 2 pages, 3 Helvetica, 4 Helvetica-Bold, then per page: page, contents, links
    local objs = {}
    local function add(s) objs[#objs + 1] = s; return #objs end
    add("<< /Type /Catalog /Pages 2 0 R >>")
    add("") -- (the page tree, filled in once the pages have numbers)
    add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
    add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>")
    local page_obj = {}
    local base = #objs
    -- page objects get the numbers base + 1 … base + n, so a link can name any page
    for i = 1, n do page_obj[i] = base + i end
    for _i = 1, n do add("") end
    for i, pg in ipairs(self.pages) do
        local stream = table.concat(pg.ops, "\n")
        local contents = add(string.format("<< /Length %d >>\nstream\n%s\nendstream", #stream, stream))
        local annots = {}
        for _j, l in ipairs(pg.links) do
            local rect = string.format("[%s %s %s %s]", num(l.x), num(self.h - l.y - l.h), num(l.x + l.w), num(self.h - l.y))
            local target
            if type(l.to) == "number" and page_obj[l.to] then
                target = string.format("/Dest [%d 0 R /Fit]", page_obj[l.to])
            elseif type(l.to) == "string" then
                target = string.format("/A << /S /URI /URI (%s) >>", esc(l.to))
            end
            if target then annots[#annots + 1] = add(string.format("<< /Type /Annot /Subtype /Link /Rect %s /Border [0 0 0] %s >>", rect, target)) end
        end
        local refs = {}
        for k, a in ipairs(annots) do refs[k] = a .. " 0 R" end
        objs[page_obj[i]] = string.format("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %s %s] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents %d 0 R%s >>",
            num(self.w), num(self.h), contents, #refs > 0 and (" /Annots [" .. table.concat(refs, " ") .. "]") or "")
    end
    local kids = {}
    for i = 1, n do kids[i] = page_obj[i] .. " 0 R" end
    objs[2] = string.format("<< /Type /Pages /Kids [%s] /Count %d >>", table.concat(kids, " "), n)
    local out = { "%PDF-1.4\n%\226\227\207\211\n" }
    local pos = #out[1]
    local offsets = {}
    for i, o in ipairs(objs) do
        local s = string.format("%d 0 obj\n%s\nendobj\n", i, o)
        offsets[i] = pos
        out[#out + 1] = s
        pos = pos + #s
    end
    local xref = { string.format("xref\n0 %d\n0000000000 65535 f \n", #objs + 1) }
    for i = 1, #objs do xref[#xref + 1] = string.format("%010d 00000 n \n", offsets[i]) end
    out[#out + 1] = table.concat(xref)
    out[#out + 1] = string.format("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n", #objs + 1, pos)
    return table.concat(out)
end

--- Writes the PDF to `path` (through a .part file). true, or nil and why.
function PdfWriter:write(path)
    local data = self:build()
    local f, err = io.open(path .. ".part", "wb")
    if not f then return nil, err end
    f:write(data)
    f:close()
    local ok, rerr = os.rename(path .. ".part", path)
    if not ok then return nil, rerr end
    return true, #data
end

return PdfWriter
