--[[--
Colour screens (the Kindle Colorsoft and Scribe Colorsoft, and any other
device KOReader shows colour on): which picture to draw.

A picture that has a colour version keeps it in a `colour` folder next to it,
under the same name: icons/shelf/ornament-photo-jug-01.png (greys, for the
16-grey screens) and icons/shelf/colour/ornament-photo-jug-01.png;
icons/shelf/walkman.svg and icons/shelf/colour/walkman.svg. `variant(path)`
gives the colour one on a colour screen, the path itself everywhere else.
]]

local Colour = {}

--- Is this screen showing colour now (a colour screen, and KOReader's
--- "Color rendering" not switched off)?
function Colour.enabled()
    local ok, on = pcall(function()
        local Screen = require("device").screen
        return Screen.isColorEnabled and Screen:isColorEnabled() or false
    end)
    return ok and on == true
end

--- "#rrggbb" as a colour to paint with on a colour screen (Blitbuffer.ColorRGB32);
--- nil on a grey one, or for something that isn't a colour.
function Colour.of(hex)
    if not Colour.enabled() then return nil end
    local r, g, b = tostring(hex or ""):match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return require("ffi/blitbuffer").ColorRGB32(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), 0xFF)
end

local known = {}

--- `path`, or its colour version on a colour screen when there is one.
function Colour.variant(path)
    if type(path) ~= "string" or not Colour.enabled() then return path end
    local have = known[path]
    if have == nil then
        local dir, name = path:match("^(.*)/([^/]+)$")
        local try = dir and (dir .. "/colour/" .. name)
        local f = try and io.open(try, "rb")
        if f then f:close() end
        have = f and try or false
        known[path] = have
    end
    return have or path
end

--- Paint a TextWidget `tw` onto the colour canvas `dst` at (x, y) in the colour
--- `col` (Blitbuffer.ColorRGB32): KOReader's text keeps only greys, so its
--- letters are drawn as a mask and blitted in the colour.
function Colour.paintText(dst, tw, x, y, col)
    local Blitbuffer = require("ffi/blitbuffer")
    local size = tw:getSize()
    local w, h = size.w, size.h
    if not col or w <= 0 or h <= 0 or not dst.colorblitFromRGB32 then return tw:paintTo(dst, x, y) end
    -- (the letters white on black: how much of the colour goes where)
    local was = tw.fgcolor
    tw.fgcolor = Blitbuffer.COLOR_WHITE
    local mask = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    mask:fill(Blitbuffer.COLOR_BLACK)
    tw:paintTo(mask, 0, 0)
    tw.fgcolor = was
    dst:colorblitFromRGB32(mask, x, y, 0, 0, w, h, col)
    mask:free()
end

--- A book cover's own colour, for its spine: { r, g, b } (0–255), or nil for a
--- cover that's black, white and greys (its spine stays grey). `get(x, y)`
--- gives a pixel's r, g, b; the cover is `w` × `h`. The colour is the most
--- common strong hue among the cover's pixels (light and dark ones left out),
--- as dark or light as those pixels are, a little stronger (colour e-ink is pale).
function Colour.fromCover(get, w, h)
    if not (w and h and w > 4 and h > 4) then return nil end
    local bins, total, coloured = {}, 0, 0
    local step_x, step_y = math.max(1, math.floor(w / 28)), math.max(1, math.floor(h / 40))
    for y = math.floor(step_y / 2), h - 1, step_y do
        for x = math.floor(step_x / 2), w - 1, step_x do
            local r, g, b = get(x, y)
            total = total + 1
            local hi, lo = math.max(r, g, b), math.min(r, g, b)
            local sat = hi > 0 and (hi - lo) / hi or 0
            if sat >= 0.16 and hi >= 45 and lo < 230 then
                coloured = coloured + 1
                -- (hue in 12 slices)
                local hue
                if hi == r then hue = ((g - b) / (hi - lo)) % 6
                elseif hi == g then hue = (b - r) / (hi - lo) + 2
                else hue = (r - g) / (hi - lo) + 4 end
                local k = math.floor(hue * 2) % 12
                local bin = bins[k] or { n = 0, r = 0, g = 0, b = 0 }
                bin.n, bin.r, bin.g, bin.b = bin.n + 1, bin.r + r, bin.g + g, bin.b + b
                bins[k] = bin
            end
        end
    end
    if total == 0 or coloured / total < 0.12 then return nil end
    local best
    for _k, bin in pairs(bins) do if not best or bin.n > best.n then best = bin end end
    local r, g, b = best.r / best.n, best.g / best.n, best.b / best.n
    -- a little stronger: away from its own grey
    local grey = (r + g + b) / 3
    local function push(c) return math.max(0, math.min(255, math.floor(grey + (c - grey) * 1.25 + 0.5))) end
    return { r = push(r), g = push(g), b = push(b) }
end

--- How light a colour is (0 dark … 1 light), as the eye sees it.
function Colour.lightness(c)
    return (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) / 255
end

return Colour
