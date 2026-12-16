--[[--
Colour for GZreader's own screens on a colour screen (the Kindle Colorsoft and
Scribe Colorsoft): one accent for "the thing that's on" (a key that's down, the
tab chosen, how far along, a tile that's on, the letter chosen), and a few
named colours for things with a colour of their own (a gold cup, a star, the
sun, "on this Kindle").

Everything here gives nil on a grey screen (or with KOReader's colour rendering
off), and the painters then draw the grey they are given: a grey Kindle shows
exactly what it showed before.

The accent is ZenOS's accent colour when one was chosen there (its config's
accent_color; black, its default, counts as none), else Tint.DEFAULT. Colour
e-ink is pale, so the named colours are strong ones.

Never compare what these return with nil using == or ~= (LuaJIT then calls the
colour's own comparison with nil and stops): `if col then`.
]]

local Tint = {
    DEFAULT = "#1864ab", -- a deep blue: white letters read on it
    PAL = {
        gold = "#d99a00", silver = "#8a94a0", bronze = "#b0652a",
        star = "#e8a400",
        here = "#2b8a3e", -- on this Kindle, done, read
        warn = "#d9480f",
        red = "#c92a2a",
        cool = "#74c0fc", warm = "#f08c00", -- the light's warmth, from one to the other
        sun = "#f2a900", sky = "#1c7ed6", cloud = "#7c8a99", snow = "#4dabf7", storm = "#5f3dc4",
        tape = "#c2255c", disc = "#1098ad", stand = "#5c940d", wood = "#8d5a2b",
        tag = "#e7f0fb", tag_ink = "#1864ab",
    },
}

local function colour() return require("gzreader_colour") end

--- Is the screen showing colour?
function Tint.on()
    local ok, on = pcall(function() return colour().enabled() end)
    return ok and on == true
end

--- "#rrggbb" for the accent (pure but for `config`: ZenOS's, read when not given).
function Tint.accentHex(config)
    if config == nil then
        local ok, cfg = pcall(function()
            local zen = rawget(_G, "__ZEN_UI_PLUGIN")
            return zen and zen.config or nil
        end)
        config = ok and cfg or nil
    end
    local hex = type(config) == "table" and config.accent_color or nil
    if type(hex) == "string" and hex:match("^#%x%x%x%x%x%x$") and hex:upper() ~= "#000000" and hex:upper() ~= "#FFFFFF" then return hex end
    return Tint.DEFAULT
end

--- The accent to paint with, or nil on a grey screen.
function Tint.accent()
    if not Tint.on() then return nil end
    return colour().of(Tint.accentHex())
end

--- A named colour (Tint.PAL) to paint with, or nil on a grey screen or for a name it doesn't have.
function Tint.named(name)
    local hex = Tint.PAL[name]
    if not hex or not Tint.on() then return nil end
    return colour().of(hex)
end

--- "#rrggbb" for a pale wash of the accent (a tile that's on), mostly white (pure but for `config`).
function Tint.soft(config)
    return Tint.mix(Tint.accentHex(config), "#ffffff", 0.75)
end

--- A colour between two "#rrggbb" (t from 0 to 1), as "#rrggbb" (pure).
function Tint.mix(a, b, t)
    t = math.max(0, math.min(1, tonumber(t) or 0))
    local function parts(hex)
        local r, g, bl = tostring(hex):match("^#(%x%x)(%x%x)(%x%x)$")
        return tonumber(r or "0", 16), tonumber(g or "0", 16), tonumber(bl or "0", 16)
    end
    local r1, g1, b1 = parts(a)
    local r2, g2, b2 = parts(b)
    local function at(x, y) return math.floor(x + (y - x) * t + 0.5) end
    return string.format("#%02x%02x%02x", at(r1, r2), at(g1, g2), at(b1, b2))
end

--- A filled box: in `col` where there is one (a colour screen), else in the grey `grey`
--- (nil: nothing drawn). `r`: rounded corners.
function Tint.box(bb, x, y, w, h, col, grey, r)
    if w <= 0 or h <= 0 then return end
    r = r or 0
    if col and r > 0 and bb.paintRoundedRectRGB32 then return bb:paintRoundedRectRGB32(x, y, w, h, col, r) end
    if col and bb.paintRectRGB32 then return bb:paintRectRGB32(x, y, w, h, col) end
    if not grey then return end -- (not an equality test: a colour compared with nothing stops LuaJIT)
    if r > 0 then return bb:paintRoundedRect(x, y, w, h, grey, r) end
    return bb:paintRect(x, y, w, h, grey)
end

--- A line of text in `col` on a colour screen (the letters as a mask), else as the widget is.
function Tint.text(bb, tw, x, y, col)
    if col then
        local ok = pcall(function() colour().paintText(bb, tw, x, y, col) end)
        if ok then return end
    end
    return tw:paintTo(bb, x, y)
end

--- An SVG's text with its black ink (#000, #000000, currentColor) replaced by `hex` (pure).
function Tint.recolour(svg, hex)
    svg = svg:gsub('"#000000"', '"' .. hex .. '"'):gsub('"#000"', '"' .. hex .. '"'):gsub('"currentColor"', '"' .. hex .. '"')
    return svg
end

--- A one-ink SVG icon drawn in `hex` on a colour screen: a copy in the cache with the colour filled
--- in (made once per icon and colour). The path itself on a grey screen, without a colour, or when
--- the copy can't be made.
function Tint.icon(path, hex)
    if type(path) ~= "string" or not path:match("%.svg$") or not Tint.on() or not tostring(hex):match("^#%x%x%x%x%x%x$") then return path end
    local ok, out = pcall(function()
        local dir = require("datastorage"):getDataDir() .. "/cache/gzreader-tint-icons"
        local name = path:match("([^/]+)/([^/]+)%.svg$") and (path:match("([^/]+)/[^/]+%.svg$") .. "-" .. path:match("([^/]+)%.svg$")) or "icon"
        local copy = dir .. "/" .. name .. "-" .. hex:sub(2):lower() .. ".svg"
        local f = io.open(copy, "rb")
        if f then f:close(); return copy end
        local src = io.open(path, "rb")
        if not src then return nil end
        local svg = src:read("*a")
        src:close()
        local lfs = require("libs/libkoreader-lfs")
        if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
        local o = io.open(copy, "wb")
        if not o then return nil end
        o:write(Tint.recolour(svg, hex))
        o:close()
        return copy
    end)
    return ok and out or path
end

--- A TextWidget (or anything with getSize / paintTo) that is painted in `col` on a colour screen:
--- to put in a group or a frame where a plain one would go. With no colour it is returned as it is.
function Tint.inked(tw, col)
    if not col then return tw end
    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local w = WidgetContainer:new{ tw }
    function w:getSize() return self[1]:getSize() end
    function w:paintTo(bb, x, y)
        local size = self[1]:getSize()
        self.dimen = require("ui/geometry"):new{ x = x, y = y, w = size.w, h = size.h }
        Tint.text(bb, self[1], x, y, col)
    end
    return w
end

return Tint
