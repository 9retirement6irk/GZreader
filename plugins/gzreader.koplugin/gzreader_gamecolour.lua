--[[--
Colour for the game board's games, on a screen that shows colour (the Kindle
Colorsoft, and any other device KOReader draws colour on; see
gzreader_colour.lua). Everywhere else every call draws the grey it's given,
so a game looks as it always did on a 16-grey screen.

A colour never carries a meaning alone: what it marks is also a shape, a
pattern or a word, so nothing is lost without it.
]]

local Blitbuffer = require("ffi/blitbuffer")

local GC = {
    -- (the board and its games' own palette)
    RED = "#c92a2a", GREEN = "#2b8a3e", GOLD = "#e8a100", YELLOW = "#ffe066", BLUE = "#1c7ed6",
    PURPLE = "#7048e8", ROSE = "#d6336c", BROWN = "#9c6644", ORANGE = "#f08c00", PALE = "#fff3bf",
    -- Mosaic's five tiles: green, purple, rose, brown, gold
    TILES = { "#2b8a3e", "#7048e8", "#d6336c", "#9c6644", "#e8a100" },
    -- Bingo's columns B I N G O
    BALLS = { "#1c7ed6", "#c92a2a", "#868e96", "#2b8a3e", "#f08c00" },
}

--- Is colour being drawn now?
function GC.on()
    return require("gzreader_colour").enabled() and Blitbuffer.ColorRGB32 ~= nil
end

--- "#rrggbb" as a colour to draw with, or nil (no colour here).
function GC.ink(hex)
    if type(hex) ~= "string" or not GC.on() then return nil end
    local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return Blitbuffer.ColorRGB32(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), 0xFF)
end

--- A filled rectangle: `hex` in colour, `grey` (a Blitbuffer colour; nil: nothing) otherwise.
function GC.rect(bb, x, y, w, h, hex, grey)
    local ink = GC.ink(hex)
    if ink and bb.paintRectRGB32 then bb:paintRectRGB32(x, y, w, h, ink)
    elseif grey then bb:paintRect(x, y, w, h, grey) end
end

function GC.rounded(bb, x, y, w, h, hex, grey, r)
    local ink = GC.ink(hex)
    if ink and bb.paintRoundedRectRGB32 then bb:paintRoundedRectRGB32(x, y, w, h, ink, r)
    elseif grey then bb:paintRoundedRect(x, y, w, h, grey, r) end
end

function GC.border(bb, x, y, w, h, bw, hex, grey, r)
    local ink = hex and GC.ink(hex)
    if ink and bb.paintBorderRGB32 then bb:paintBorderRGB32(x, y, w, h, bw, ink, r)
    elseif grey then bb:paintBorder(x, y, w, h, bw, grey, r) end
end

--- The half-widths of a disc of radius r, row by row: spans[dy + 1] for dy = 0..r (kept: a game draws the same
--- few sizes again and again).
local spans_of = setmetatable({}, { __mode = "v" })
local function spans(r)
    local t = spans_of[r]
    if t then return t end
    t = {}
    for dy = 0, r do t[dy + 1] = math.floor(math.sqrt(r * r - dy * dy) + 0.5) end
    spans_of[r] = t
    return t
end

--- A disc of radius r (or a ring `width` thick), in a Blitbuffer colour: a filled rectangle a row, not
--- Blitbuffer's paintCircle, which sets every pixel on its own (on a Scribe a big disc took a second).
function GC.disc(bb, cx, cy, r, colour, width)
    r = math.floor(r or 0)
    if r <= 0 or not colour then return end
    local ok, rgb = pcall(function() return require("ffi").istype("ColorRGB32", colour) end)
    local fill = (ok and rgb and bb.paintRectRGB32) and bb.paintRectRGB32 or bb.paintRect
    local outer = spans(r)
    local ri = (width and width < r) and (r - math.floor(width)) or nil
    local inner = ri and ri > 0 and spans(ri) or nil
    for dy = -r, r do
        local a = outer[math.abs(dy) + 1]
        local b = inner and math.abs(dy) <= ri and inner[math.abs(dy) + 1] or nil
        if b then
            fill(bb, cx - a, cy + dy, a - b, 1, colour)
            fill(bb, cx + b + 1, cy + dy, a - b, 1, colour)
        else
            fill(bb, cx - a, cy + dy, a * 2 + 1, 1, colour)
        end
    end
end

--- A disc (or a ring `width` thick).
function GC.circle(bb, cx, cy, r, hex, grey, width)
    local ink = GC.ink(hex) or grey
    if ink then GC.disc(bb, cx, cy, r, ink, width) end
end

return GC
