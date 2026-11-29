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

--- A disc (or a ring `width` thick).
function GC.circle(bb, cx, cy, r, hex, grey, width)
    local ink = GC.ink(hex) or grey
    if ink then bb:paintCircle(cx, cy, r, ink, width) end
end

return GC
