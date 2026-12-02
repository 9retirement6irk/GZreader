--[[--
Book spines in their cover's colour on colour screens (the Colorsoft and
Scribe Colorsoft): Home's shelf, Downloads in the Bookshelf view, the
Bookshelf theme's preview. ZenOS's shelf (modules/filebrowser/patches/home/
widgets/shelf.lua) asks `__GZ_SPINE_COLOUR(book)` for each book's spine and
paints it in that colour; nil keeps the grey spine (grey screens, a cover
in greys, a cover not read yet).

The colour comes from the cover KOReader keeps for the book (coverbrowser's
BookInfoManager; the decoded cover stays in ZenOS's cache, it isn't freed
here): its most common strong hue (gzreader_colour.lua `fromCover`). It's
worked out once per book file and kept in settings/gzreader_spines.lua
(path → "#rrggbb", or "" for a cover in greys), so a shelf is drawn without
reading covers again; a book whose cover hasn't been read yet is asked
again next time.
]]

local Colour = require("gzreader_colour")

local Spines = {
    seen = {},       -- path → { r, g, b } or false, this session
    store = nil,     -- the kept answers (LuaSettings), read when first needed
}

local function kept()
    if Spines.store == nil then
        local ok, s = pcall(function()
            local DataStorage = require("datastorage")
            return require("luasettings"):open(DataStorage:getSettingsDir() .. "/gzreader_spines.lua")
        end)
        Spines.store = ok and s or false
    end
    return Spines.store or nil
end

local function key(path)
    local ok, size = pcall(function() return require("libs/libkoreader-lfs").attributes(path, "size") end)
    return path .. "|" .. tostring(ok and size or "")
end

local function hex(c) return string.format("#%02x%02x%02x", c.r, c.g, c.b) end
local function unhex(s)
    local r, g, b = tostring(s):match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return { r = tonumber(r, 16), g = tonumber(g, 16), b = tonumber(b, 16) }
end

--- The colour of the cover of the book at `path` ({ r, g, b }), or nil.
--- `cover(path)`: a test's stand-in for reading the cover (bb, has_cover, fetched).
function Spines.of(path, cover)
    if type(path) ~= "string" or path == "" then return nil end
    local have = Spines.seen[path]
    if have ~= nil then return have or nil end
    local k = key(path)
    local store = kept()
    local saved = store and store:readSetting(k)
    if saved ~= nil then
        local c = unhex(saved)
        Spines.seen[path] = c or false
        return c
    end
    local bb, has_cover, fetched
    if cover then
        bb, has_cover, fetched = cover(path)
    else
        local ok, info = pcall(function() return require("bookinfomanager"):getBookInfo(path, true) end)
        if ok and info then bb, has_cover, fetched = info.cover_bb, info.has_cover and not info.ignore_cover, info.cover_fetched end
    end
    if not fetched then return nil end -- (not read yet: asked again next time)
    local c
    if bb and has_cover then
        local ok, got = pcall(Colour.fromCover, function(x, y)
            local p = bb:getPixel(x, y):getColorRGB32()
            return p.r, p.g, p.b
        end, bb:getWidth(), bb:getHeight())
        c = ok and got or nil
    end
    Spines.seen[path] = c or false
    if store then
        store:saveSetting(k, c and hex(c) or "")
        pcall(function() store:flush() end)
    end
    return c
end

--- The hook ZenOS's shelf asks: a book's spine colour (Blitbuffer.ColorRGB32),
--- only on a colour screen.
function Spines.forBook(book)
    if type(book) ~= "table" or book.is_group == true or not Colour.enabled() then return nil end
    local c = Spines.of(book.path)
    if not c then return nil end
    return c
end

function Spines.install()
    rawset(_G, "__GZ_SPINE_COLOUR", Spines.forBook)
end

return Spines
