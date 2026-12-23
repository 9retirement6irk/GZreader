--[[--
Drawing for the Notes tab: Patrick Hand, sticky notes (paper, shadow, tape,
a small tilt), Memos Markdown made readable, and pictures.

KOReader only turns images by 90°, so a note is painted into an 8-bit image
and turned by a degree or two here (bilinear, a few hundred thousand pixels
per page; the Notes tab keeps the results and draws a note again only when
it changes).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local bit = require("bit")
local ffi = require("ffi")

local Screen = Device.screen
local S = function(px) return Screen:scaleBySize(px) end

local Sticky = {}

local root = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
root = root:gsub("^%./", "")
Sticky.FONT = root .. "/fonts/PatrickHand-Regular.ttf" -- SIL Open Font License, PatrickHand-OFL.txt

-- KOReader opens a font name as <its fonts folder>/<name>, so a plugin's font
-- is named relative to that folder ("../plugins/…" from ./fonts).
local hand_name
function Sticky.fontName()
    if hand_name ~= nil then return hand_name or nil end
    hand_name = false
    local ok, FontList = pcall(require, "fontlist")
    local fontdir = (ok and type(FontList) == "table" and FontList.fontdir) or "./fonts"
    local name
    if Sticky.FONT:match("^/") or fontdir:match("^/") then
        name = Sticky.FONT:match("^/") and Sticky.FONT or nil
    else
        local depth = select(2, fontdir:gsub("^%./", ""):gsub("[^/]+", ""))
        name = string.rep("../", depth) .. Sticky.FONT
    end
    local f = name and io.open(fontdir .. "/" .. name, "rb")
    if f then f:close(); hand_name = name end
    return hand_name or nil
end

--- Patrick Hand at `size` (one weight: callers use TextWidget's bold for tags).
function Sticky.hand(size)
    local name = Sticky.fontName()
    local face = name and Font:getFace(name, size)
    return face or Font:getFace("cfont", size)
end

-- ZenOS's icon font (Symbols Nerd Font subset): tag, location arrow, file,
-- image, calendar, star (pinned). KOReader's own nerdfonts/symbols.ttf lacks
-- the pin, file, image and tag.
Sticky.ICON_FONT = "plugins/zenos.koplugin/fonts/SymbolsNerdFont-Regular.ttf" -- (from KOReader's folder)
Sticky.ICONS = { pin = "\u{F04CE}", place = "\u{F124}", attach = "\u{F0224}", pdf = "\u{F0224}",
    image = "\u{F02F5}", tag = "\u{F12F7}", date = "\u{F073}" }

--- The icon font's path as Font:getFace wants it: getFace reads
--- `<fonts folder>/<name>`, so a path from KOReader's folder ("./plugins/…")
--- became ./fonts/./plugins/… and failed (logged at every size; the icons
--- fell back to the UI font, which has no pin, file, image or tag).
function Sticky.iconFontName(fontdir, cwd)
    fontdir = fontdir or "./fonts"
    if fontdir:sub(1, 1) ~= "/" then
        -- a fonts folder inside KOReader's (./fonts): out of it, then down
        local depth = 0
        for part in fontdir:gmatch("[^/]+") do
            if part == ".." then depth = depth - 1 elseif part ~= "." then depth = depth + 1 end
        end
        if depth >= 0 then return string.rep("../", depth) .. Sticky.ICON_FONT end
    end
    -- elsewhere: up to / from the fonts folder, then KOReader's folder
    cwd = cwd or require("libs/libkoreader-lfs").currentdir()
    local levels = select(2, fontdir:gsub("[^/]+", ""))
    return string.rep("../", levels) .. (cwd:gsub("^/+", "")) .. "/" .. Sticky.ICON_FONT
end

function Sticky.iconFace(size)
    if not Sticky.icon_font_name then
        local ok, FontList = pcall(require, "fontlist")
        Sticky.icon_font_name = Sticky.iconFontName(ok and type(FontList) == "table" and type(FontList.fontdir) == "string"
            and FontList.fontdir or nil)
    end
    local ok, face = pcall(Font.getFace, Font, Sticky.icon_font_name, size)
    return ok and face or Font:getFace("cfont", size)
end

---------------------------------------------------------------- pictures

local rshift, band = bit.rshift, bit.band

--- `src` (8-bit gray, or RGB32 on a colour screen) turned by `deg` degrees
--- on white, smoothed (bilinear).
--- In whole numbers: the place in `src` in 1/65536ths of a pixel, stepped
--- along each row, the blend in 1/256ths, and only over the part of the row
--- that lands on `src` (the rest filled white at once): 4.4× faster than in
--- fractions on a Kindle's LuaJIT, the same picture within 2 levels of 255.
--- In colour each of a pixel's 4 bytes is blended the same way.
--- Where the four pixels around a point are the same (a note's paper, its
--- margin and shadow: most of it) that one is copied: the blend gives exactly
--- it. An emulated Scribe's note in colour: 34 ms of tilt before, 25 now.
function Sticky.rotate(src, deg)
    local a = math.rad(deg)
    local ca, sa = math.cos(a), math.sin(a)
    local sw, sh = src:getWidth(), src:getHeight()
    local dw = math.ceil(math.abs(sw * ca) + math.abs(sh * sa))
    local dh = math.ceil(math.abs(sw * sa) + math.abs(sh * ca))
    local rgb = Blitbuffer.TYPE_BBRGB32 ~= nil and src.getType ~= nil and src:getType() == Blitbuffer.TYPE_BBRGB32
    local bpp = rgb and 4 or 1
    local dst = Blitbuffer.new(dw, dh, rgb and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    local sp, ss = ffi.cast("uint8_t*", src.data), tonumber(src.stride)
    local dp, ds = ffi.cast("uint8_t*", dst.data), tonumber(dst.stride)
    -- (colour: a pixel as one 32-bit number, to compare and copy it whole; rows a whole number of them)
    local q32 = rgb and ss % 4 == 0 and ds % 4 == 0
    local sp32 = q32 and ffi.cast("uint32_t*", src.data)
    local dp32 = q32 and ffi.cast("uint32_t*", dst.data)
    local scx, scy, dcx, dcy = sw / 2, sh / 2, dw / 2, dh / 2
    local ONE = 65536
    local dfx, dfy = math.floor(ca * ONE + 0.5), math.floor(-sa * ONE + 0.5)
    local max_x, max_y = (sw - 1) * ONE, (sh - 1) * ONE
    local lo, hi
    -- the x where 0 <= f + x * d < max (f moves by d per pixel)
    local function inside(f, d, max)
        if d == 0 then
            if f < 0 or f >= max then lo, hi = 1, 0 end
            return
        end
        local x1, x2 = -f / d, (max - 1 - f) / d
        if x1 > x2 then x1, x2 = x2, x1 end
        lo, hi = math.max(lo, math.ceil(x1)), math.min(hi, math.floor(x2))
    end
    for y = 0, dh - 1 do
        local ry = y - dcy
        local row = y * ds
        local fx = math.floor((sa * ry - ca * dcx + scx) * ONE + 0.5)
        local fy = math.floor((ca * ry + sa * dcx + scy) * ONE + 0.5)
        lo, hi = 0, dw - 1
        inside(fx, dfx, max_x)
        inside(fy, dfy, max_y)
        if hi < lo then
            ffi.fill(dp + row, dw * bpp, 255)
        else
            if lo > 0 then ffi.fill(dp + row, lo * bpp, 255) end
            if hi < dw - 1 then ffi.fill(dp + row + (hi + 1) * bpp, (dw - 1 - hi) * bpp, 255) end
            fx, fy = fx + lo * dfx, fy + lo * dfy
            if bpp == 1 then
                for x = lo, hi do
                    local i = rshift(fy, 16) * ss + rshift(fx, 16)
                    local p00, p10, p01, p11 = sp[i], sp[i + ss], sp[i + 1], sp[i + ss + 1]
                    if p00 == p01 and p00 == p10 and p00 == p11 then
                        dp[row + x] = p00
                    else
                        local tx, ty = rshift(band(fx, 0xffff), 8), rshift(band(fy, 0xffff), 8)
                        local top = p00 * 256 + (p01 - p00) * tx
                        local bot = p10 * 256 + (p11 - p10) * tx
                        dp[row + x] = rshift(top * 256 + (bot - top) * ty + 32768, 16)
                    end
                    fx, fy = fx + dfx, fy + dfy
                end
            else
                for x = lo, hi do
                    local i = rshift(fy, 16) * ss + rshift(fx, 16) * 4
                    local q = q32 and sp32[rshift(i, 2)]
                    if q and q == sp32[rshift(i, 2) + 1] and q == sp32[rshift(i + ss, 2)] and q == sp32[rshift(i + ss, 2) + 1] then
                        dp32[rshift(row, 2) + x] = q
                    else
                        local tx, ty = rshift(band(fx, 0xffff), 8), rshift(band(fy, 0xffff), 8)
                        local o = row + x * 4
                        for c = 0, 3 do
                            local j = i + c
                            local p00, p10 = sp[j], sp[j + ss]
                            local top = p00 * 256 + (sp[j + 4] - p00) * tx
                            local bot = p10 * 256 + (sp[j + ss + 4] - p10) * tx
                            dp[o + c] = rshift(top * 256 + (bot - top) * ty + 32768, 16)
                        end
                    end
                    fx, fy = fx + dfx, fy + dfy
                end
            end
        end
    end
    return dst
end

-- Each note's look, by its place on the page (the same every time). `paper` and
-- `tape_colour`: on a colour screen, a pad of sticky notes' colours (yellow, blue,
-- pink, lilac, green), light enough for black handwriting; greys everywhere else.
Sticky.LOOK = {
    { angle = -2.4, shade = 0.10, tape = true, tape_shift = -20, paper = "#fbf0b8", tape_colour = "#e3cf6e" },
    { angle = 1.9, shade = 0.00, paper = "#d5e2f3", tape_colour = "#a9c2e3" },
    { angle = 1.2, shade = 0.04, paper = "#f6d3cb", tape_colour = "#e6a898" },
    { angle = -1.7, shade = 0.16, tape = true, tape_shift = 25, paper = "#e3d6ee", tape_colour = "#c3a9da" },
    { angle = 2.6, shade = 0.12, tape = true, tape_shift = 5, paper = "#cfe3d4", tape_colour = "#a3caad" },
    { angle = -1.1, shade = 0.02, paper = "#fbf0b8", tape_colour = "#e3cf6e" },
}

function Sticky.look(i) return Sticky.LOOK[(i - 1) % #Sticky.LOOK + 1] end

--- A note's paper: its look's grey; on a colour screen its look's colour.
function Sticky.paper(look)
    local colour = look.paper and require("gzreader_colour").of(look.paper)
    if colour then return colour end
    return look.shade > 0 and Blitbuffer.gray(look.shade) or Blitbuffer.COLOR_WHITE
end

-- A note's tilt grows it by its length × sin(angle): a long note (a list's
-- full width, a whole note in the Full view) is tilted less, so it never
-- grows more than a note this long (scaled) at the full angle.
Sticky.TILT_REF = 300

--- The angle a w x h note is turned by (degrees), for `angle` (its look's).
function Sticky.tilt(angle, w, h, ref)
    ref = ref or S(Sticky.TILT_REF)
    local long = math.max(w or 0, h or 0)
    if long <= ref then return angle end
    return angle * ref / long
end

--- Room a w x h note takes on the board: its image's width and height
--- (the margin for the shadow and tape, then the tilt).
function Sticky.footprint(w, h, look)
    local m = S(10)
    local cw, ch = w + 2 * m, h + 2 * m
    local a = math.rad(math.abs(Sticky.tilt(look and look.angle or 0, w, h)))
    return math.ceil(cw * math.cos(a) + ch * math.sin(a)), math.ceil(cw * math.sin(a) + ch * math.cos(a))
end

--- `widget` (w x h) as a sticky note: shadow, paper, tape, tilt. A new image.
function Sticky.image(widget, w, h, look, focused)
    local m = S(10)
    -- (a colour screen: the note keeps its paper's colour)
    local tape_colour = look.tape_colour and require("gzreader_colour").of(look.tape_colour)
    local colour = require("gzreader_colour").enabled()
    local canvas = Blitbuffer.new(w + 2 * m, h + 2 * m, colour and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    canvas:paintRect(m + S(4), m + S(5), w, h, Blitbuffer.gray(0.30)) -- shadow
    widget:paintTo(canvas, m, m)
    if focused then -- the 5-way's place: a thick frame
        local t = S(3)
        canvas:paintRect(m, m, w, t, Blitbuffer.COLOR_BLACK)
        canvas:paintRect(m, m + h - t, w, t, Blitbuffer.COLOR_BLACK)
        canvas:paintRect(m, m, t, h, Blitbuffer.COLOR_BLACK)
        canvas:paintRect(m + w - t, m, t, h, Blitbuffer.COLOR_BLACK)
    end
    if look.tape then
        local tw, th = S(70), S(18)
        local tx = m + math.floor((w - tw) / 2) + S(look.tape_shift or 0)
        if tape_colour then
            canvas:paintRectRGB32(tx, m - math.floor(th / 2), tw, th, tape_colour)
        else
            canvas:paintRect(tx, m - math.floor(th / 2), tw, th, Blitbuffer.gray(0.22))
        end
    end
    local img = Sticky.rotate(canvas, Sticky.tilt(look.angle or 0, w, h))
    canvas:free()
    return img
end

local function be16(s, i) return s:byte(i) * 256 + s:byte(i + 1) end
local function le16(s, i) return s:byte(i) + s:byte(i + 1) * 256 end

--- A picture's width and height from the start of its file (PNG, JPEG, GIF,
--- WebP), without decoding it; nil if it can't be told.
function Sticky.imageSize(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(64 * 1024) or ""
    f:close()
    if head:sub(1, 8) == "\137PNG\r\n\26\n" and #head >= 24 then
        return be16(head, 17) * 65536 + be16(head, 19), be16(head, 21) * 65536 + be16(head, 23)
    end
    if head:sub(1, 6) == "GIF87a" or head:sub(1, 6) == "GIF89a" then
        if #head >= 10 then return le16(head, 7), le16(head, 9) end
        return nil
    end
    if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" and #head >= 30 then
        local kind = head:sub(13, 16)
        if kind == "VP8 " then return le16(head, 27) % 16384, le16(head, 29) % 16384 end
        if kind == "VP8L" then
            local b1, b2, b3, b4 = head:byte(22, 25)
            return 1 + b1 + (b2 % 64) * 256, 1 + math.floor(b2 / 64) + b3 * 4 + (b4 % 16) * 1024
        end
        if kind == "VP8X" then
            return 1 + head:byte(25) + head:byte(26) * 256 + head:byte(27) * 65536,
                1 + head:byte(28) + head:byte(29) * 256 + head:byte(30) * 65536
        end
        return nil
    end
    if head:sub(1, 2) == "\255\216" then -- JPEG: the frame header (SOF0–SOF15, not DHT/JPG/DAC)
        local i = 3
        while i + 8 <= #head do
            if head:byte(i) ~= 0xFF then return nil end
            local marker = head:byte(i + 1)
            if marker == 0xFF then
                i = i + 1 -- (padding)
            elseif marker == 0xD8 or (marker >= 0xD0 and marker <= 0xD7) or marker == 0x01 then
                i = i + 2 -- (no length)
            else
                local len = be16(head, i + 2)
                if marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
                    return be16(head, i + 7), be16(head, i + 5)
                end
                if len < 2 then return nil end
                i = i + 2 + len
            end
        end
        return nil
    end
    return nil
end

--- The size Sticky.picture shrinks a w x h picture to, for max_w x max_h.
--- `grow`: also enlarge a smaller picture to fit, at most `grow` times (a
--- drawing, which reads better big; photos are never enlarged).
function Sticky.fitSize(w, h, max_w, max_h, grow)
    local sc = math.min(max_w / w, max_h / h, (grow and grow > 1) and grow or 1)
    if sc == 1 then return w, h end
    return math.max(1, math.floor(w * sc)), math.max(1, math.floor(h * sc))
end

-- Small copies. A photo from a phone is 12 megapixels: to show it a few
-- hundred pixels wide on a sticky note the whole file was decoded (the whole
-- picture in memory; 0.4 s on an emulated Paperwhite 3) and shrunk, each
-- time its note was drawn again. A picture shown much smaller
-- than its file is now shrunk once: the small picture is kept as a PNG
-- (exactly what was shown) under the file's place, size and date and the
-- size asked for, and read back in a few milliseconds.
Sticky.small_dir = nil               -- where they're kept: a folder, or a function giving it (the Notes tab's); nil: none kept
Sticky.SMALL_MIN = 4                 -- kept when the file has at least this many times the pixels shown
Sticky.SMALL_FILES = 240             -- at most this many, and
Sticky.SMALL_BYTES = 12 * 1024 * 1024 -- this much: the oldest go first
Sticky.small_written = 0

local function lfs() return require("libs/libkoreader-lfs") end

local function smallDir()
    local dir = Sticky.small_dir
    if type(dir) == "function" then dir = dir() end
    return type(dir) == "string" and dir or nil
end

--- Where the small copy of picture file `path` for max_w x max_h (and
--- `grow`) is kept, or nil: no folder set, no such file, or no size to fit
--- (Notes.picSize asks for the whole picture).
function Sticky.smallPath(path, max_w, max_h, grow)
    local dir = smallDir()
    if not dir or type(max_w) ~= "number" or type(max_h) ~= "number" then return nil end
    if not (max_w >= 1 and max_w < 1e5 and max_h >= 1 and max_h < 1e5) then return nil end
    local a = lfs().attributes(path)
    if type(a) ~= "table" or a.mode ~= "file" then return nil end
    local h = 5381
    for i = 1, #path do h = (h * 33 + path:byte(i)) % 4294967296 end
    return string.format("%s/%08x-%d-%d-%dx%d%s.png", dir, h, a.size or 0, a.modification or 0, math.floor(max_w),
        math.floor(max_h), (grow and grow > 1) and ("-g" .. tostring(grow)) or "")
end

--- Keeps image `bb` as the small copy `small`; every so often the oldest
--- are let go (Sticky.pruneSmall). True when it's written.
function Sticky.keepSmall(bb, small)
    local dir = small:match("^(.*)/[^/]+$")
    local tmp = small .. ".tmp"
    local ok = pcall(function() bb:writePNG(tmp) end)
    if not (ok and (lfs().attributes(tmp, "size") or 0) > 0 and os.rename(tmp, small)) then
        os.remove(tmp)
        return false
    end
    Sticky.small_written = Sticky.small_written + 1
    if Sticky.small_written % 16 == 1 then Sticky.pruneSmall(dir) end
    return true
end

--- The small copies in `dir` kept under SMALL_FILES and SMALL_BYTES (the
--- oldest removed first). Returns how many were removed.
function Sticky.pruneSmall(dir, max_files, max_bytes)
    dir = dir or smallDir()
    if not dir or lfs().attributes(dir, "mode") ~= "directory" then return 0 end
    max_files, max_bytes = max_files or Sticky.SMALL_FILES, max_bytes or Sticky.SMALL_BYTES
    local list, total = {}, 0
    for name in lfs().dir(dir) do
        local a = name:sub(1, 1) ~= "." and lfs().attributes(dir .. "/" .. name)
        if type(a) == "table" and a.mode == "file" then
            list[#list + 1] = { path = dir .. "/" .. name, size = a.size or 0, t = a.modification or 0 }
            total = total + (a.size or 0)
        end
    end
    table.sort(list, function(x, y) return x.t < y.t end)
    local removed = 0
    for i, f in ipairs(list) do
        if #list - i + 1 <= max_files and total <= max_bytes then break end
        if os.remove(f.path) then removed = removed + 1 end
        total = total - f.size
    end
    return removed
end

--- Every small copy removed (Settings → Notes → Free up space). Returns how many.
function Sticky.dropSmall()
    return Sticky.pruneSmall(nil, 0, 0)
end

local function decodeFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    local RenderImage = require("ui/renderimage")
    local ok, bb = pcall(RenderImage.renderImageData, RenderImage, data, #data, false)
    return ok and bb or nil
end

--- A picture file shrunk to fit max_w x max_h (a new image), or nil.
--- `grow`: enlarged to fit too, at most that many times (Sticky.fitSize).
--- A picture much bigger than that is shrunk once: its small copy is kept
--- and read the next time (Sticky.smallPath).
function Sticky.picture(path, max_w, max_h, grow)
    local small = Sticky.smallPath(path, max_w, max_h, grow)
    local bb = small and decodeFile(small)
    if bb then return bb end
    bb = decodeFile(path)
    if not bb then return nil end
    local bw, bh = bb:getWidth(), bb:getHeight()
    local w, h = Sticky.fitSize(bw, bh, max_w, max_h, grow)
    if w ~= bw or h ~= bh then
        bb = require("ui/renderimage"):scaleBlitBuffer(bb, w, h, true)
        if small and bb and w * h * Sticky.SMALL_MIN <= bw * bh then Sticky.keepSmall(bb, small) end
    end
    return bb
end

---------------------------------------------------------------- Markdown

-- Memos notes are Markdown. The Kindle shows them as plain text that reads
-- well: checklists as boxes, bullets as •, headings on their own, ** and _
-- markers dropped, links as their text, images as pictures.

-- Memos 26.11's rich editor (@usememos/editor) writes an empty paragraph
-- as a line of "&nbsp;", characters that would read as Markdown as entities
-- ("&#124;", "&#10;") or backslash escapes ("\*", "\#"): Memos shows them as
-- the characters, so does the Kindle (Sticky.plain, Sticky.blankLine).

--- A line that's only non-breaking spaces (an empty paragraph from Memos'
--- rich editor): a blank line.
function Sticky.blankLine(line)
    local rest = line:gsub("&nbsp;", ""):gsub("&#160;", ""):gsub("&#[xX]0*[aA]0;", ""):gsub("\194\160", "")
    return rest:match("^%s*$") ~= nil
end

--- A picture's size and place, as Memos' editor (@usememos/editor, the
--- owner's fork's web UI) writes them at the end of its alt text:
--- `![alt|320](…)`, `![alt|320x200](…)`, `![alt|center](…)`,
--- `![alt|right|320](…)` (CSS pixels; left, center or right).
--- Returns { alt, width, height, align } (width etc. nil when not given).
function Sticky.altSize(alt)
    alt = alt or ""
    local function num(v)
        v = v and tonumber(v)
        if v and v >= 1 and v <= 99999 then return math.floor(v) end
    end
    local function escaped(before) return (before:match("\\+$") or ""):len() % 2 == 1 end
    -- (Lua patterns have no alternation: try each place)
    for _i, place in ipairs({ "left", "center", "right" }) do
        local pre, w, h = alt:match("^(.-)|" .. place .. "|([1-9]%d?%d?%d?%d?)x([1-9]%d?%d?%d?%d?)$")
        if not pre then pre, w = alt:match("^(.-)|" .. place .. "|([1-9]%d?%d?%d?%d?)$") end
        if not pre then pre = alt:match("^(.-)|" .. place .. "$") end
        if pre and not escaped(pre) then
            return { alt = pre, align = place, width = num(w), height = w and num(h) or nil }
        end
    end
    local pre, w, h = alt:match("^(.-)|([1-9]%d?%d?%d?%d?)x([1-9]%d?%d?%d?%d?)$")
    if not pre then pre, w = alt:match("^(.-)|([1-9]%d?%d?%d?%d?)$") end
    if pre and not escaped(pre) then return { alt = pre, width = num(w), height = num(h) } end
    return { alt = alt }
end

--- Memos' web UI shows a note's words in a column this many CSS pixels wide
--- (max-w-2xl less its padding): a picture sized there takes the same share
--- of the Kindle's page.
Sticky.WEB_COLUMN = 640

--- How wide (Kindle pixels) a picture `width` CSS pixels wide shows on a
--- page `inner` wide: its share of Memos' column, never wider than the page.
function Sticky.pictureWidth(width, inner)
    width = width and tonumber(width)
    if not width then return nil end
    return math.max(1, math.min(inner, math.floor(width * inner / Sticky.WEB_COLUMN + 0.5)))
end

--- The end of a picture's alt text for `size` ({ width, height, align }):
--- "|center|320", "|320", "" (as the web editor writes it).
function Sticky.imageSuffix(size)
    size = size or {}
    local w = tonumber(size.width)
    local tail = w and ("|" .. math.floor(w) .. (tonumber(size.height) and ("x" .. math.floor(size.height)) or "")) or ""
    return (size.align and ("|" .. size.align) or "") .. tail
end

-- (a line that's only a picture: its start, alt text, and the rest; as Sticky.lines reads it)
local IMAGE_LINE = "^(%s*!%[)([^%]]*)(%]%([^%)%s]+[^%)]*%)%s*)$"

--- The note's lines: { kind = "text"|"check"|"heading"|"image", text, done, level, src }
--- (a picture also: n, its number among the note's pictures; alt; width,
--- height, align: Sticky.altSize).
function Sticky.lines(content)
    local out = {}
    local pictures = 0
    for line in ((content or "") .. "\n"):gmatch("(.-)\r?\n") do
        if line ~= "" and Sticky.blankLine(line) then line = "" end
        local mark, rest = line:match("^%s*[%-%*] %[([ xX])%]%s*(.*)$")
        local hashes, head = line:match("^(#+)%s+(.*)$")
        local alt, src = line:match("^%s*!%[([^%]]*)%]%(([^%)%s]+)[^%)]*%)%s*$")
        if mark then
            out[#out + 1] = { kind = "check", done = mark ~= " ", text = rest }
        elseif src then
            pictures = pictures + 1
            local size = Sticky.altSize(alt)
            out[#out + 1] = { kind = "image", src = src, n = pictures, alt = size.alt,
                width = size.width, height = size.height, align = size.align }
        elseif hashes and #hashes <= 6 then
            out[#out + 1] = { kind = "heading", level = #hashes, text = head }
        else
            out[#out + 1] = { kind = "text", text = line }
        end
    end
    while #out > 0 and out[#out].kind == "text" and out[#out].text == "" do table.remove(out) end
    return out
end

local function utf8char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40) end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

-- HTML entities a note may hold (named ones Memos' editor or a writer would use)
Sticky.ENTITIES = { nbsp = " ", amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", ensp = " ", emsp = " ",
    thinsp = " ", ndash = "\u{2013}", mdash = "\u{2014}", hellip = "\u{2026}", lsquo = "\u{2018}", rsquo = "\u{2019}",
    ldquo = "\u{201C}", rdquo = "\u{201D}", laquo = "\u{00AB}", raquo = "\u{00BB}", middot = "\u{00B7}", bull = "\u{2022}",
    copy = "\u{00A9}", reg = "\u{00AE}", trade = "\u{2122}", deg = "\u{00B0}", times = "\u{00D7}", euro = "\u{20AC}",
    pound = "\u{00A3}", larr = "\u{2190}", rarr = "\u{2192}" }

-- An ASCII punctuation character that came from an escape or an entity is
-- held as a private-use character while the Markdown markers are taken out
-- (an escaped "\*" is a star, not italics), then put back.
local function hold(ch)
    if #ch == 1 and ch:match("%p") then return utf8char(0xE000 + ch:byte()) end
    return ch
end
local function unhold(s)
    return (s:gsub("\238\128([\161-\191])", function(c) return string.char(c:byte() - 128) end)
        :gsub("\238\129([\128-\190])", function(c) return string.char(c:byte() - 64) end))
end

--- Entities ("&nbsp;", "&amp;", "&#124;", "&#x2014;") and backslash escapes
--- ("\*") as their characters, held from Markdown (Sticky.plain puts them back).
local function decode(s)
    -- (in `code` nothing is an escape or an entity: its punctuation is held as it is)
    s = s:gsub("`([^`]*)`", function(code) return "`" .. code:gsub("%p", hold) .. "`" end)
    s = s:gsub("\\(%p)", hold)
    s = s:gsub("&(#?%w+);", function(name)
        local cp
        if name:match("^#[xX]%x+$") then cp = tonumber(name:sub(3), 16)
        elseif name:match("^#%d+$") then cp = tonumber(name:sub(2)) end
        if cp then
            if cp == 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then return "\u{FFFD}" end
            if cp == 0xA0 then return " " end
            return hold(utf8char(cp))
        end
        local v = Sticky.ENTITIES[name]
        return v and hold(v) or nil -- (an unknown name: left as written)
    end)
    return s
end
Sticky.decode = function(s) return unhold(decode(s)) end

--- Inline Markdown made plain: **bold**, *it*, `code`, [text](url), bullets;
--- entities and escapes as their characters.
function Sticky.plain(s)
    s = decode(s)
    s = s:gsub("!%[([^%]]*)%]%([^%)]*%)", "%1")
    s = s:gsub("%[([^%]]+)%]%([^%)]*%)", "%1")
    s = s:gsub("%*%*(.-)%*%*", "%1"):gsub("__(.-)__", "%1")
    s = s:gsub("%f[%w%*]%*([^%*\n]+)%*", "%1"):gsub("%f[%w_]_([^_\n]+)_", "%1")
    s = s:gsub("~~(.-)~~", "%1"):gsub("`([^`]*)`", "%1")
    s = s:gsub("^(%s*)[%-%*%+] ", "%1\u{2022} ")
    s = s:gsub("^>%s?", "\u{201C}")
    return unhold(s)
end

--- A small keep of what's worked out from a note's text, under that text:
--- `get(key)`, `set(key, value)`, `clear()`. At most 2 x `limit` values: when
--- `limit` new ones are in, the ones not asked for since are let go.
function Sticky.keep(limit)
    local now, before, n = {}, {}, 0
    local K = {}
    function K.set(key, value)
        if now[key] == nil then
            if n >= limit then before, now, n = now, {}, 0 end
            n = n + 1
        end
        now[key] = value
    end
    function K.get(key)
        local value = now[key]
        if value == nil then
            value = before[key]
            if value ~= nil then K.set(key, value) end
        end
        return value
    end
    function K.clear() now, before, n = {}, {}, 0 end
    return K
end

local NO_LINES = {}
local image_lines = Sticky.keep(600)

--- The note's picture lines (Sticky.lines' "image" ones), in order. The
--- board asks this of every note each time it's drawn (which pictures a
--- note has decides what it shows), so a note without "![" isn't read at
--- all, and the others' answers are kept. Not to be changed by the caller.
function Sticky.imageLines(content)
    if type(content) ~= "string" or not content:find("![", 1, true) then return NO_LINES end
    local out = image_lines.get(content)
    if not out then
        out = {}
        for _i, l in ipairs(Sticky.lines(content)) do
            if l.kind == "image" then out[#out + 1] = l end
        end
        image_lines.set(content, out)
    end
    return out
end

--- A line with nothing but #tags (shown on their own row instead).
function Sticky.tagsOnly(text)
    local n = 0
    for word in text:gmatch("%S+") do
        if not word:match("^#[%w_%-/]+$") then return false end
        n = n + 1
    end
    return n > 0
end

--- The whole note as plain text (sticky notes): boxes for checklists, no
--- blank lines (a sticky note is small), tag-only lines left out.
function Sticky.preview(content)
    local t = {}
    for _i, l in ipairs(Sticky.lines(content)) do
        if l.kind == "check" then t[#t + 1] = (l.done and "\u{2611} " or "\u{2610} ") .. Sticky.plain(l.text)
        elseif l.kind == "heading" then t[#t + 1] = Sticky.plain(l.text)
        elseif l.kind == "text" and l.text:match("%S") and not Sticky.tagsOnly(l.text) then t[#t + 1] = Sticky.plain(l.text) end
    end
    return (table.concat(t, "\n"):gsub("^%s+", ""))
end

--- The first picture in a note (its src: an attachment path or a link).
function Sticky.firstImage(content)
    for _i, l in ipairs(Sticky.lines(content)) do
        if l.kind == "image" then return l.src end
    end
end

--- A picture's line in a note, as Memos' editor writes it, for attachment
--- `att` ({ name = "attachments/<uid>", filename }): ![name](/file/attachments/<uid>/<file>).
function Sticky.pictureLine(att)
    local uid = tostring(att.name):match("attachments/(.+)$") or ""
    local fname = tostring(att.filename or "photo")
    local alt = fname:gsub("%.[%w]+$", ""):gsub("[%[%]]", "")
    return "![" .. alt .. "](/file/attachments/" .. uid .. "/" .. fname:gsub(" ", "%%20") .. ")"
end

--- Set the n-th picture's size and place ({ width, align }; nil width: as
--- it comes; nil align: on the left), as the web editor writes them (a new
--- width drops a height, as it does). Returns the new content.
function Sticky.setImageSize(content, n, size)
    local k = 0
    local out = {}
    for line in ((content or "") .. "\n"):gmatch("(.-)\n") do
        local cr = line:match("\r$") and "\r" or ""
        local body = cr ~= "" and line:sub(1, -2) or line
        local open, alt, close = body:match(IMAGE_LINE)
        if open then
            k = k + 1
            if k == n then
                local old = Sticky.altSize(alt)
                local height = (tonumber(size.width) == old.width) and old.height or nil
                line = open .. old.alt .. Sticky.imageSuffix{ width = size.width, height = height, align = size.align } .. close .. cr
            end
        end
        out[#out + 1] = line
    end
    if out[#out] == "" then table.remove(out) end
    return table.concat(out, "\n")
end

--- Tick or untick the n-th checklist item. Returns the new content.
function Sticky.toggle(content, n)
    local k = 0
    local out = {}
    for line in ((content or "") .. "\n"):gmatch("(.-)\n") do
        local pre, mark, post = line:match("^(%s*[%-%*] %[)([ xX])(%].*)$")
        if pre then
            k = k + 1
            if k == n then line = pre .. (mark == " " and "x" or " ") .. post end
        end
        out[#out + 1] = line
    end
    if out[#out] == "" then table.remove(out) end
    return table.concat(out, "\n")
end

--- os.time for UTC fields (summer time included).
function Sticky.timegm(f)
    local t = os.time(f) -- read as local time
    local lt, ut = os.date("*t", t), os.date("!*t", t)
    ut.isdst = lt.isdst
    return t + (os.time(lt) - os.time(ut))
end

--- "Today 9:12 PM", "Yesterday", "Oct 25", "Oct 25, 2025" from an RFC 3339 time.
function Sticky.when(iso, now)
    if type(iso) ~= "string" then return "" end
    local y, mo, d, h, mi = iso:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+)")
    if not y then return "" end
    -- RFC 3339 is UTC here (Memos sends Z); shown in GZreader's time zone
    local t = Sticky.timegm{ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi) }
    now = now or os.time()
    local months = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
    local dt, dn = os.date("*t", t), os.date("*t", now)
    local clock = string.format("%d:%02d %s", (dt.hour % 12 == 0) and 12 or dt.hour % 12, dt.min, dt.hour < 12 and "AM" or "PM")
    if dt.year == dn.year and dt.yday == dn.yday then return "Today " .. clock end
    if dt.year == dn.year and dt.yday == dn.yday - 1 then return "Yesterday" end
    if dt.year == dn.year then return months[dt.month] .. " " .. dt.day end
    return months[dt.month] .. " " .. dt.day .. ", " .. dt.year
end

--- A note laid out for its page, as Memos' web app shows it: Sticky.lines,
--- with three more kinds of item:
---   { kind = "details", summary, open, items }: a `<details>` section
---     (`<summary>` its title, `open` when written open), folded on the web
---     until tapped; `items` what's inside it, laid out alike.
---   { kind = "code", text, lang, checks }: a fenced code block (the text as
---     written; `checks` how many lines in it look like a checklist item, so
---     the page still counts the note's checklist items as Sticky.toggle does).
---   { kind = "tags", tags }: a line of only #tags (shown as chips there).
--- A `<details>` without its `</details>` runs to the note's end.
function Sticky.page(content)
    local raw = {}
    for line in ((content or "") .. "\n"):gmatch("(.-)\r?\n") do raw[#raw + 1] = line end
    local items = Sticky.lines(content) -- (one item per line, in order)
    local top = {}
    local cur, stack = top, {}
    local fence -- the open code block: { mark, item }
    for i, l in ipairs(items) do
        local r = raw[i] or ""
        if fence then
            if r:match("^%s*" .. fence.mark:gsub("%p", "%%%0") .. "%s*$") then
                fence = nil
            else
                local f = fence.item
                f.text = f.text and (f.text .. "\n" .. r) or r
                if l.kind == "check" then f.checks = f.checks + 1 end
            end
        else
            local mark, lang = r:match("^%s*(```+)%s*([^`]*)$")
            if not mark then mark, lang = r:match("^%s*(~~~+)%s*(.*)$") end
            local open_attr, after = r:match("^%s*<details(%s*[^>]*)>%s*(.*)$")
            local summary = r:match("^%s*<summary>(.-)</summary>%s*$")
            if mark then
                local item = { kind = "code", lang = lang:match("^(%S*)"), checks = 0 }
                cur[#cur + 1] = item
                fence = { mark = mark, item = item }
            elseif open_attr then
                local d = { kind = "details", summary = after:match("^<summary>(.-)</summary>"), items = {},
                    open = open_attr:match("%f[%w]open%f[^%w]") ~= nil }
                cur[#cur + 1] = d
                stack[#stack + 1] = cur
                cur = d.items
            elseif summary and #stack > 0 and #cur == 0 then
                -- (the title, on the line after <details>)
                local d = stack[#stack][#stack[#stack]]
                if d.summary == nil then d.summary = summary else cur[#cur + 1] = l end
            elseif r:match("^%s*</details>%s*$") and #stack > 0 then
                while #cur > 0 and cur[#cur].kind == "text" and cur[#cur].text == "" do table.remove(cur) end
                cur = table.remove(stack)
            elseif l.kind == "text" and Sticky.tagsOnly(l.text) then
                local tags = {}
                for t in l.text:gmatch("#([%w_%-/]+)") do tags[#tags + 1] = t end
                cur[#cur + 1] = { kind = "tags", tags = tags }
            elseif not (l.kind == "text" and l.text == "" and #cur == 0 and #stack > 0) then
                cur[#cur + 1] = l
            end
        end
    end
    local function titles(list)
        for _i, d in ipairs(list) do
            if d.kind == "details" then
                if d.summary then d.summary = Sticky.plain(d.summary) end
                titles(d.items)
            end
        end
    end
    titles(top)
    while #top > 0 and top[#top].kind == "text" and top[#top].text == "" do table.remove(top) end
    return top
end

--- How many checklist items Sticky.toggle counts in page items (Sticky.page),
--- inside folded sections and code blocks too.
function Sticky.pageChecks(items)
    local n = 0
    for _i, l in ipairs(items or {}) do
        if l.kind == "check" then n = n + 1
        elseif l.kind == "code" then n = n + (l.checks or 0)
        elseif l.kind == "details" then n = n + Sticky.pageChecks(l.items) end
    end
    return n
end

return Sticky
