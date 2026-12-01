--[[--
The bookshelves' theme and ornaments (Home's shelf, Downloads in the
Bookshelf view, the Catalog's ledges): after AndyHazz's Bookshelf plugin
(https://github.com/AndyHazz/bookshelf.koplugin, AGPL-3.0), whose oak plank
is icons/shelf/plank-oak.png (its top and front, in greys). The ornaments
are all photorealistic pictures (icons/shelf/ornament-photo-*.png, in greys
with transparency): Poly Haven's renders of its CC0 objects (plants, a stone
cat, a bust, clocks, vases, a lantern, a model ship…), a tabby cat, and two
seasonal ones, a Christmas tree in winter and a pumpkin in autumn.

- A theme is the plank the books stand on: Plain (drawn in flat greys, as
  before), Oak (the wood's grain) or Walnut (the same wood, darker).
- Ornaments stand on a shelf's free end, like a plant on a half-empty
  shelf: where there's room (nothing moves for them), on every page (the
  shelves that get one keep room for it), or not at all. Where and how
  many: on Home, in Downloads, in the Catalog (each can be off); one, two or
  three on a page at most, or one on every shelf; at the right end of the
  shelf, the left, or scattered (right, then left, then right). Which one stands where
  is the same every time a page is shown. Your own: PNG or SVG files in
  koreader/settings/gzreader/ornaments (the picture's bottom edge stands on
  the plank).
- Hold an ornament (touch Kindles) for these settings on a page of their
  own, as holding a Home widget opens its settings.

shelf.lua (the spines and boards), gzreader_shelfview.lua (Downloads) and
gzreader_bookshop.lua (the Catalog) ask this module; without it they draw as
before.
]]

local _ = require("gettext")

local Theme = {
    SETTING = "gzreader_shelf_theme",
    ORNAMENTS = "gzreader_shelf_ornaments",
    DEFAULT = "oak",
    ORNAMENTS_DEFAULT = "room",
    ORDER = { "plain", "oak", "walnut" },
    THEMES = {
        plain = { plank = nil },
        oak = { plank = "plank-oak.png", darken = 0 },
        walnut = { plank = "plank-oak.png", darken = 0.45 },
    },
    HEIGHT = 0.8,       -- an ornament's height, of the books' room on the shelf
    MIN_W = 24,         -- the narrowest one worth standing (px at 160 dpi)
    MARGIN = 10,        -- between it and the books, and the shelf's end
    SURFACE_ROWS = 24,  -- plank-oak.png: its top's rows, then its front's
    FRONT_ROWS = 8,
    CHOSEN = "gzreader_shelf_ornament_set", -- { [file name] = true / false }: ticked or unticked by hand
    FAVOUR = 2,         -- in its season, a seasonal ornament takes 2 places of 3
}

--- The ornaments that come with GZreader: Bookshelf's two, then GZreader's
--- own. tall: its height, of the books' room (HEIGHT when not given).
--- season: { from month, day, to month, day }: it stands only then, unless
--- ticked by hand (Settings).
Theme.BUILT_IN = {
    -- photorealistic: Poly Haven's renders of its scanned and modelled
    -- objects (CC0; icons/shelf/CREDITS.md)
    { file = "ornament-photo-potted-plant-01.png", label = _("Potted plant"), photo = true },
    { file = "ornament-photo-potted-plant-02.png", label = _("Leafy plant in a clay pot"), tall = 0.85, photo = true },
    { file = "ornament-photo-potted-plant-04.png", label = _("Succulent"), tall = 0.62, photo = true },
    { file = "ornament-photo-concrete-cat-statue.png", label = _("Stone cat"), tall = 0.7, photo = true },
    { file = "ornament-photo-marble-bust-01.png", label = _("Marble bust"), tall = 0.78, photo = true },
    { file = "ornament-photo-horse-statue-01.png", label = _("Porcelain horse"), tall = 0.82, photo = true },
    { file = "ornament-photo-lantern-01.png", label = _("Storm lantern"), tall = 0.9, photo = true },
    { file = "ornament-photo-alarm-clock-01.png", label = _("Alarm clock"), tall = 0.55, photo = true },
    { file = "ornament-photo-mantel-clock-01.png", label = _("Mantel clock"), tall = 0.5, photo = true },
    { file = "ornament-photo-antique-ceramic-vase-01.png", label = _("Blue and white vase"), tall = 0.72, photo = true },
    { file = "ornament-photo-brass-vase-01.png", label = _("Brass vase"), tall = 0.78, photo = true },
    { file = "ornament-photo-wooden-candlestick.png", label = _("Candlestick"), tall = 0.72, photo = true },
    { file = "ornament-photo-dutch-ship-medium.png", label = _("Model ship"), tall = 0.9, photo = true },
    { file = "ornament-photo-vintage-binocular.png", label = _("Binoculars"), tall = 0.45, photo = true },
    { file = "ornament-photo-lambis-shell.png", label = _("Seashell"), tall = 0.36, photo = true },
    { file = "ornament-photo-jug-01.png", label = _("Flowered jug"), tall = 0.55, photo = true },
    -- (the owner's pictures: this one, and the Christmas tree and pumpkin below)
    { file = "ornament-photo-tabby-cat.png", label = _("Tabby cat"), tall = 0.7, photo = true },
    -- seasonal
    { file = "ornament-photo-pumpkin.png", label = _("Pumpkin"), tall = 0.42, season = { 9, 15, 11, 30 }, when = _("mid-September to November"), photo = true },
    { file = "ornament-photo-christmas-tree.png", label = _("Christmas tree"), tall = 0.95, season = { 11, 20, 1, 6 }, when = _("20 November to 6 January"), photo = true },
}

local root = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"

local function S(px) return require("device").screen:scaleBySize(px) end

---------------------------------------------------------------- settings

function Theme.labels()
    return { plain = _("Plain"), oak = _("Oak"), walnut = _("Walnut") }
end

--- The theme chosen ("plain", "oak" or "walnut").
function Theme.get()
    local v = G_reader_settings and G_reader_settings:readSetting(Theme.SETTING)
    if type(v) == "string" and Theme.THEMES[v] then return v end
    return Theme.DEFAULT
end

--- Ornaments: "off", "room" (where there's room) or "always" (every page).
function Theme.ornaments()
    local v = G_reader_settings and G_reader_settings:readSetting(Theme.ORNAMENTS)
    if v == "off" or v == "room" or v == "always" then return v end
    return Theme.ORNAMENTS_DEFAULT
end

--- Where ornaments stand: { home, downloads, catalog } (all, to begin with).
Theme.PLACES = "gzreader_shelf_ornament_places"
Theme.PLACE_ORDER = { "home", "downloads", "catalog" }
function Theme.placeOn(place)
    local t = G_reader_settings and G_reader_settings:readSetting(Theme.PLACES)
    if type(t) ~= "table" or t[place] == nil then return true end
    return t[place] == true
end
function Theme.setPlace(place, on)
    local t = {}
    local old = G_reader_settings:readSetting(Theme.PLACES)
    for k, v in pairs(type(old) == "table" and old or {}) do t[k] = v end
    t[place] = on and true or false
    G_reader_settings:saveSetting(Theme.PLACES, t)
    Theme.changed()
end

--- How many on a page at most: 1 (to begin with), 2, 3, or "all" (every shelf).
Theme.COUNT = "gzreader_shelf_ornament_count"
function Theme.count()
    local v = G_reader_settings and G_reader_settings:readSetting(Theme.COUNT)
    if v == "all" then return math.huge end
    v = tonumber(v)
    if v and v >= 1 and v <= 3 then return math.floor(v) end
    return 1
end
function Theme.setCount(v)
    if v ~= "all" and not (tonumber(v) and tonumber(v) >= 1 and tonumber(v) <= 3) then return false end
    G_reader_settings:saveSetting(Theme.COUNT, v)
    Theme.changed()
    return true
end

--- Which end of a shelf: "right" (to begin with), "left", or "scattered"
--- (the first on a page on the right, the next on the left, then right…).
Theme.SIDE = "gzreader_shelf_ornament_side"
function Theme.side()
    local v = G_reader_settings and G_reader_settings:readSetting(Theme.SIDE)
    if v == "left" or v == "scattered" then return v end
    return "right"
end
function Theme.setSide(v)
    if v ~= "right" and v ~= "left" and v ~= "scattered" then return false end
    G_reader_settings:saveSetting(Theme.SIDE, v)
    Theme.changed()
    return true
end

--- Which of a page's shelves get an ornament, and at which end:
--- { [row] = "right" | "left" }, and { [row] = which of the page's
--- ornaments it is: 1, 2… }. `occupied`: the rows with books on them,
--- top down. The lowest ones are taken, as many as the count allows (the
--- free room is on a page's last shelves); the sides are dealt top down.
function Theme.rowsFor(place, occupied)
    local out, nth = {}, {}
    if Theme.ornaments() == "off" or not Theme.placeOn(place) then return out, nth end
    local n = math.min(Theme.count(), #occupied)
    local side = Theme.side()
    for k = 1, n do
        local row = occupied[#occupied - n + k]
        out[row] = side == "scattered" and (k % 2 == 1 and "right" or "left") or side
        nth[row] = k
    end
    return out, nth
end

--- Does shelf `row` of `rows` keep room for an ornament ("on every page")?
function Theme.keeps(place, row, rows)
    if Theme.ornaments() ~= "always" or not Theme.placeOn(place) then return false end
    return row > rows - math.min(Theme.count(), rows)
end

--- While the Bookshelf theme screen is open (gzreader_shelfpreview.lua) a
--- change is only noted; the shelves under it are drawn again once, when it
--- closes (Theme.defer(false)).
function Theme.defer(on)
    if on then
        Theme.deferred = Theme.deferred or "held"
        return
    end
    local pending = Theme.deferred == "pending"
    Theme.deferred = nil
    if pending then Theme.changed() end
end

--- What's drawn is drawn again: the planks and spines kept, the shelves on screen.
function Theme.changed()
    if Theme.deferred then
        Theme.deferred = "pending"
        Theme.found = nil -- (Which ornaments: the list as it is now)
        return
    end
    for _k, v in pairs(Theme.images or {}) do if v and v.bb then v.bb:free() end end
    for _k, v in pairs(Theme.planks or {}) do if v then v:free() end end
    Theme.planks, Theme.images, Theme.found = {}, {}, nil
    pcall(function()
        package.loaded["gzreader_shelfview"]._per_page = nil -- (a page's count depends on the room kept)
    end)
    pcall(function()
        local UIManager = require("ui/uimanager")
        local FileManager = require("apps/filemanager/filemanager")
        local fm = FileManager.instance
        if fm and fm.file_chooser then fm.file_chooser:updateItems() end
        local zen = fm and fm.zenos
        local home = zen and require("common/shared_state").get(zen, "home")
        if home and home.rebuildActive then home.rebuildActive() end
        UIManager:setDirty("all", "ui")
    end)
end

function Theme.set(id)
    if not Theme.THEMES[id] then return false end
    G_reader_settings:saveSetting(Theme.SETTING, id)
    Theme.changed()
    return true
end

function Theme.setOrnaments(v)
    if v ~= "off" and v ~= "room" and v ~= "always" then return false end
    G_reader_settings:saveSetting(Theme.ORNAMENTS, v)
    Theme.changed()
    return true
end

---------------------------------------------------------------- the plank

Theme.planks = {}

--- The plank's picture for a board w wide, its top top_h tall and its front
--- front_h (one buffer, the top above the front), or nil in the Plain theme
--- (or when the picture can't be made: the board is drawn in greys then).
--- The wood's colours on a colour screen: { dark = {r, g, b}, light = {r, g, b} }
--- (its grain's darkest and lightest), or nil on a grey screen. Plain is a
--- painted honey-coloured board; oak a light oak; walnut a dark brown.
Theme.WOOD = {
    plain = { dark = { 120, 78, 40 }, light = { 222, 178, 122 } },
    oak = { dark = { 96, 60, 30 }, light = { 226, 182, 122 } },
    walnut = { dark = { 52, 32, 20 }, light = { 168, 116, 72 } },
}
function Theme.wood(id)
    local ok, on = pcall(function() return require("gzreader_colour").enabled() end)
    if not (ok and on) then return nil end
    id = id or (Theme.THEMES[Theme.preview_theme or ""] and Theme.preview_theme or Theme.get())
    return Theme.WOOD[id] or Theme.WOOD.plain
end

--- A grey level (0 black … 255 white) as the wood's colour: r, g, b.
function Theme.woodAt(wood, grey)
    local t = grey / 255
    local d, l = wood.dark, wood.light
    return math.floor(d[1] + (l[1] - d[1]) * t + 0.5), math.floor(d[2] + (l[2] - d[2]) * t + 0.5), math.floor(d[3] + (l[3] - d[3]) * t + 0.5)
end

function Theme.plank(w, top_h, front_h)
    -- (the theme screen's tiles draw each theme: Theme.preview_theme)
    local id = Theme.THEMES[Theme.preview_theme or ""] and Theme.preview_theme or Theme.get()
    local th = Theme.THEMES[id]
    if not (th and th.plank) or w < 8 or top_h < 1 or front_h < 1 then return nil end
    local wood = Theme.wood(id)
    local key = table.concat({ id, w, top_h, front_h, wood and "colour" or "grey" }, ":")
    local have = Theme.planks[key]
    if have ~= nil then return have or nil end
    local ok, bb = pcall(function()
        local Blitbuffer = require("ffi/blitbuffer")
        local RenderImage = require("ui/renderimage")
        local src = RenderImage:renderImageFile(root .. "/icons/shelf/" .. th.plank, false)
        if not src then error("no picture") end
        local sw = src:getWidth()
        local function part(y0, rows, to_h)
            local piece = Blitbuffer.new(sw, rows, src:getType())
            piece:blitFrom(src, 0, 0, 0, y0, sw, rows)
            local scaled = RenderImage:scaleBlitBuffer(piece, w, to_h, true)
            return scaled
        end
        local out = Blitbuffer.new(w, top_h + front_h, Blitbuffer.TYPE_BB8)
        local top = part(0, Theme.SURFACE_ROWS, top_h)
        out:blitFrom(top, 0, 0, 0, 0, w, top_h)
        top:free()
        local front = part(Theme.SURFACE_ROWS, Theme.FRONT_ROWS, front_h)
        out:blitFrom(front, 0, top_h, 0, 0, w, front_h)
        front:free()
        src:free()
        if wood then
            -- (a colour screen: the grain in the wood's colours; walnut's darkness is in its colours)
            local tinted = Blitbuffer.new(w, top_h + front_h, Blitbuffer.TYPE_BBRGB32)
            local lut = {}
            for y = 0, top_h + front_h - 1 do
                for x = 0, w - 1 do
                    local g = out:getPixel(x, y):getColor8().a
                    local c = lut[g]
                    if not c then
                        local r, gg, b = Theme.woodAt(wood, g)
                        c = Blitbuffer.ColorRGB32(r, gg, b, 0xFF)
                        lut[g] = c
                    end
                    tinted:setPixel(x, y, c)
                end
            end
            out:free()
            return tinted
        end
        if (th.darken or 0) > 0 then out:darkenRect(0, 0, w, top_h + front_h, th.darken) end
        return out
    end)
    -- (a few boards' widths at most: Home's, Downloads', the Catalog's ledges)
    local n = 0
    for _k in pairs(Theme.planks) do n = n + 1 end
    if n > 8 then
        for k, v in pairs(Theme.planks) do if v then v:free() end; Theme.planks[k] = nil end
    end
    Theme.planks[key] = ok and bb or false
    return ok and bb or nil
end

---------------------------------------------------------------- ornaments

--- A picture's width / height from its file: an SVG's viewBox, a PNG's header.
function Theme.aspectOf(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(4096) or ""
    f:close()
    if head:sub(1, 8) == "\137PNG\r\n\26\n" and #head >= 24 then
        local function u32(i)
            local a, b, c, d = head:byte(i, i + 3)
            return ((a * 256 + b) * 256 + c) * 256 + d
        end
        local w, h = u32(17), u32(21)
        if w > 0 and h > 0 then return w / h end
        return nil
    end
    local x, y, w, h = head:match('viewBox%s*=%s*["\']%s*([%-%d%.]+)[%s,]+([%-%d%.]+)[%s,]+([%d%.]+)[%s,]+([%d%.]+)')
    w, h = tonumber(w), tonumber(h)
    if x and y and w and h and w > 0 and h > 0 then return w / h end
    return nil
end

--- The reader's own ornaments' folder (made when asked with `make`).
function Theme.userDir(make)
    local ok, dir = pcall(function() return require("datastorage"):getSettingsDir() .. "/gzreader/ornaments" end)
    if not ok then return nil end
    if make then
        local lfs = require("libs/libkoreader-lfs")
        lfs.mkdir(dir:match("^(.*)/[^/]+$"))
        lfs.mkdir(dir)
    end
    return dir
end

--- Every ornament there is: { { path, aspect, name, label, tall, season, when } },
--- GZreader's first, then the reader's own files by name. Looked up once
--- (Theme.changed forgets).
function Theme.list()
    if Theme.found then return Theme.found end
    local out = {}
    for _i, def in ipairs(Theme.BUILT_IN) do
        local path = root .. "/icons/shelf/" .. def.file
        local aspect = Theme.aspectOf(path)
        if aspect then
            out[#out + 1] = { path = path, aspect = aspect, name = def.file, label = def.label, tall = def.tall, season = def.season,
                when = def.when, photo = def.photo }
        end
    end
    local dir = Theme.userDir(false)
    local okl, lfs = pcall(require, "libs/libkoreader-lfs")
    if dir and okl and lfs.attributes(dir, "mode") == "directory" then
        local names = {}
        for name in lfs.dir(dir) do
            local lower = name:lower()
            if name:sub(1, 1) ~= "." and (lower:match("%.svg$") or lower:match("%.png$")) then names[#names + 1] = name end
        end
        table.sort(names)
        for i = 1, math.min(#names, 40) do
            local path = dir .. "/" .. names[i]
            local aspect = Theme.aspectOf(path)
            if aspect then out[#out + 1] = { path = path, aspect = aspect, name = names[i], label = (names[i]:gsub("%.[^%.]+$", "")), own = true } end
        end
    end
    Theme.found = out
    return out
end

--- Today as month, day (Theme.today can stand in: tests).
function Theme.date()
    if Theme.today then return Theme.today[1], Theme.today[2] end
    local t = os.date("*t")
    return t.month, t.day
end

--- Is month, day within season { m1, d1, m2, d2 } (it may run over New Year)?
function Theme.inSeason(season, month, day)
    if not season then return true end
    local now, from, to = month * 100 + day, season[1] * 100 + season[2], season[3] * 100 + season[4]
    if from <= to then return now >= from and now <= to end
    return now >= from or now <= to
end

local function chosen()
    local t = G_reader_settings and G_reader_settings:readSetting(Theme.CHOSEN)
    return type(t) == "table" and t or {}
end

--- Ticked (true) or unticked (false) by hand, or nil (as its season says).
function Theme.byHand(entry) return chosen()[entry.name] end

--- Does `entry` stand on the shelves now? Ticked or unticked by hand: that;
--- else a seasonal one in its season, the others always.
function Theme.isOn(entry)
    local by_hand = chosen()[entry.name]
    if by_hand ~= nil then return by_hand == true end
    local month, day = Theme.date()
    return Theme.inSeason(entry.season, month, day)
end

function Theme.setOn(entry, on)
    local t = {}
    for k, v in pairs(chosen()) do t[k] = v end
    t[entry.name] = on and true or false
    G_reader_settings:saveSetting(Theme.CHOSEN, t)
    Theme.changed()
end

--- The seasonal ones back to their seasons, the others back on.
function Theme.resetChosen()
    G_reader_settings:saveSetting(Theme.CHOSEN, {})
    Theme.changed()
end

--- The ornaments standing now, and those of them in their season (not
--- ticked by hand: those stand all year, like the others).
function Theme.standing()
    local on, seasonal = {}, {}
    local by_hand = chosen()
    for _i, e in ipairs(Theme.list()) do
        if Theme.isOn(e) then
            on[#on + 1] = e
            if e.season and by_hand[e.name] == nil then seasonal[#seasonal + 1] = e end
        end
    end
    return on, seasonal
end

local function hash(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    return h
end

--- The ornament for a page (`seed`: the same page, the same ornaments) and
--- its place among the page's ornaments (`nth`: 1, 2, 3…), or nil. A page's
--- ornaments differ from each other while there are enough; in their
--- season the seasonal ones take FAVOUR places of FAVOUR + 1.
function Theme.pick(seed, nth)
    nth = nth or 1
    local on, seasonal = Theme.standing()
    if #on == 0 then return nil end
    -- (the hash's low digits follow the seed's last letter: taken from higher up)
    local h = math.floor(hash(seed) / 131)
    if #seasonal == 0 or #seasonal == #on then return on[(h + nth) % #on + 1] end
    local regular = {}
    for _i, e in ipairs(on) do
        local s = false
        for _j, x in ipairs(seasonal) do if x == e then s = true end end
        if not s then regular[#regular + 1] = e end
    end
    local function festive(j) return (j + h) % (Theme.FAVOUR + 1) ~= 0 end
    -- how many seasonal ones the page has had by this place (no more than there are)
    local had = 0
    for j = 1, nth - 1 do if festive(j) and had < #seasonal then had = had + 1 end end
    if festive(nth) and had < #seasonal then return seasonal[(h + had) % #seasonal + 1] end
    return regular[(h + nth - 1 - had) % #regular + 1]
end

--- The size `entry` stands at beside books `stand_h` tall, in `free_w` of
--- room: w, h; nil when it doesn't fit (it's never squeezed under 2/3).
--- `small`: the theme screen's little pictures, where narrow ones are fine.
function Theme.size(entry, stand_h, free_w, small)
    local h = math.floor(stand_h * (entry.tall or Theme.HEIGHT))
    local w = math.floor(h * entry.aspect)
    local most = free_w - 2 * S(Theme.MARGIN)
    if w > most then
        local scale = most / w
        if scale < 2 / 3 then return nil end
        w, h = math.floor(w * scale), math.floor(h * scale)
    end
    local least = small and 4 or S(Theme.MIN_W)
    if w < least or h < least then return nil end
    return w, h
end

--- The room a shelf keeps for an ornament when it keeps any (Theme.keeps),
--- for books `stand_h` tall: the widest one standing now.
function Theme.reserve(stand_h)
    if Theme.ornaments() == "off" then return 0 end
    local list = Theme.standing()
    if #list == 0 then return 0 end
    local widest = 0
    for _i, e in ipairs(list) do widest = math.max(widest, math.min((e.tall or Theme.HEIGHT) * e.aspect, Theme.HEIGHT)) end
    return math.floor(stand_h * widest) + 2 * S(Theme.MARGIN)
end

Theme.images = {}

--- How many rows at the foot of a picture are empty (transparent): an
--- ornament stands on its lowest drawn row, not on its picture's edge
--- (Bookshelf's two leave a margin there).
function Theme.emptyFoot(bb)
    local w, h = bb:getWidth(), bb:getHeight()
    local step = math.max(1, math.floor(w / 48))
    for y = h - 1, math.max(0, h - math.floor(h / 3)), -1 do
        for x = 0, w - 1, step do
            local c = bb:getPixel(x, y)
            local alpha = c and c.alpha
            if alpha == nil or alpha > 40 then return h - 1 - y end
        end
    end
    return 0
end

--- An e-ink screen has 16 greys: a shaded picture drawn straight onto it
--- comes out in bands. Its greys are dithered here to those 16 (an 8 x 8
--- ordered pattern, fine enough to read as a smooth tone), once, at the size
--- it's shown at. Transparency is left as it is. Returns true when done.
local BAYER = {
     0, 32,  8, 40,  2, 34, 10, 42,
    48, 16, 56, 24, 50, 18, 58, 26,
    12, 44,  4, 36, 14, 46,  6, 38,
    60, 28, 52, 20, 62, 30, 54, 22,
     3, 35, 11, 43,  1, 33,  9, 41,
    51, 19, 59, 27, 49, 17, 57, 25,
    15, 47,  7, 39, 13, 45,  5, 37,
    63, 31, 55, 23, 61, 29, 53, 21,
}
function Theme.dither(bb, colour)
    local Blitbuffer = require("ffi/blitbuffer")
    local ffi = require("ffi")
    local t = bb:getType()
    local px = (t == Blitbuffer.TYPE_BB8A and 2) or (t == Blitbuffer.TYPE_BBRGB32 and 4) or (t == Blitbuffer.TYPE_BB8 and 1)
    if not px then return false end
    local w, h, stride = bb:getWidth(), bb:getHeight(), tonumber(bb.stride)
    local data = ffi.cast("uint8_t*", bb.data)
    local floor = math.floor
    -- (a colour screen: each of red, green and blue to its 16 levels, the
    -- colour kept; a grey one: the picture's grey)
    local each = colour and px == 4
    for y = 0, h - 1 do
        local row = data + y * stride
        local brow = (y % 8) * 8
        for x = 0, w - 1 do
            local p = row + x * px
            -- (only what's solid: a soft edge's values are already multiplied by
            -- its transparency, and lifting one past it drew a speck of colour)
            if px == 1 or p[px - 1] == 255 then
                local lift = (BAYER[brow + x % 8 + 1] + 0.5) / 64
                if each then
                    for c = 0, 2 do
                        local q = floor(p[c] / 17 + lift)
                        if q > 15 then q = 15 end
                        p[c] = q * 17
                    end
                else
                    local v = p[0]
                    if px == 4 then v = floor((p[0] * 77 + p[1] * 151 + p[2] * 28) / 256) end
                    local q = floor(v / 17 + lift)
                    if q > 15 then q = 15 end
                    q = q * 17
                    p[0] = q
                    if px == 4 then p[1] = q; p[2] = q end
                end
            end
        end
    end
    return true
end

--- On a colour screen an ornament keeps its colour: the built-in ones have
--- a colour picture (icons/shelf/colour), your own are shown as they are.
function Theme.colour()
    local ok, Colour = pcall(require, "gzreader_colour")
    return ok and Colour.enabled() or false
end

local function image(entry, w, h)
    local colour = Theme.colour()
    local path = entry.path
    if colour then path = require("gzreader_colour").variant(path) end
    local key = path .. "@" .. w .. "x" .. h .. (colour and "c" or "")
    local have = Theme.images[key]
    if have ~= nil then return have or nil end
    local svg = path:lower():match("%.svg$") ~= nil
    local ok, bb = pcall(function()
        local RenderImage = require("ui/renderimage")
        if svg then return RenderImage:renderSVGImageFile(path, w, h) end
        return RenderImage:renderImageFile(path, false, w, h)
    end)
    local n = 0
    for _k in pairs(Theme.images) do n = n + 1 end
    if n > 12 then
        for k, v in pairs(Theme.images) do if v then v.bb:free() end; Theme.images[k] = nil end
    end
    local got = false
    if ok and bb then
        pcall(Theme.dither, bb, colour)
        local okf, foot = pcall(Theme.emptyFoot, bb)
        -- (a PNG comes from MuPDF with its colours already multiplied by its
        -- transparency; an SVG doesn't)
        got = { bb = bb, foot = okf and foot or 0, pmul = not svg }
    end
    Theme.images[key] = got
    return got or nil
end

--- The ornament for a place (`seed`) if it fits in `free_w` beside books
--- `stand_h` tall: { entry, img, w, h, foot, room (the width it takes with
--- its margins) }, or nil.
function Theme.plan(seed, free_w, stand_h, nth)
    if Theme.ornaments() == "off" then return nil end
    local entry = Theme.pick(seed, nth)
    if not entry then return nil end
    return Theme.planFor(entry, free_w, stand_h)
end

--- The same for a given ornament (the theme screen's previews), whatever
--- the settings say.
function Theme.planFor(entry, free_w, stand_h, small)
    local w, h = Theme.size(entry, stand_h, free_w, small)
    if not w then return nil end
    local got = image(entry, w, h)
    if not got then return nil end
    local iw, ih = got.bb:getWidth(), got.bb:getHeight()
    return { entry = entry, img = got.bb, pmul = got.pmul, w = iw, h = ih - got.foot, foot = got.foot, room = iw + 2 * S(Theme.MARGIN) }
end

--- Where the ornaments were last drawn, by the shelf that drew them (its
--- widget): a hold on one opens the ornament settings (Theme.hold).
Theme.spots = setmetatable({}, { __mode = "k" })

--- A shelf drawn again: forget where its ornaments were.
function Theme.forget(owner) if owner then Theme.spots[owner] = nil end end

--- Paint a planned ornament with its left edge at x, standing on the board
--- at board_y (its lowest drawn row where the books' feet are). `owner`, the
--- shelf's widget, remembers where it stands (Theme.hold).
function Theme.paintPlanned(bb, plan, x, board_y, owner)
    local img = plan.img
    local y = board_y - plan.h
    local Blitbuffer = require("ffi/blitbuffer")
    local t = img:getType()
    if (t == Blitbuffer.TYPE_BBRGB32 or t == Blitbuffer.TYPE_BB8A) and plan.pmul and bb.pmulalphablitFrom then
        -- (drawn as plain transparency its soft edge came out darker: a rim)
        bb:pmulalphablitFrom(img, x, y, 0, 0, plan.w, plan.h)
    elseif t == Blitbuffer.TYPE_BBRGB32 or t == Blitbuffer.TYPE_BB8A then
        bb:alphablitFrom(img, x, y, 0, 0, plan.w, plan.h)
    else
        bb:blitFrom(img, x, y, 0, 0, plan.w, plan.h)
    end
    -- where it touches the board
    bb:darkenRect(x + math.floor(plan.w * 0.12), board_y, math.floor(plan.w * 0.76), S(2), 0.30)
    local spot = { x = x, y = y, w = plan.w, h = plan.h }
    if owner then
        local list = Theme.spots[owner] or {}
        list[#list + 1] = spot
        Theme.spots[owner] = list
    end
    return spot
end

--- Stand an ornament at the right end of the free room from `left` to
--- `right`, for books `stand_h` tall. Returns its place or nil.
function Theme.paintOrnament(bb, seed, left, right, board_y, stand_h, nth, owner)
    local plan = Theme.plan(seed, right - left, stand_h, nth)
    if not plan then return nil end
    return Theme.paintPlanned(bb, plan, right - S(Theme.MARGIN) - plan.w, board_y, owner)
end

--- The ornament `owner` drew at `pos` (a hold's place on the screen), or nil.
function Theme.at(owner, pos)
    if not (owner and pos and pos.x and pos.y) then return nil end
    for _i, r in ipairs(Theme.spots[owner] or {}) do
        if pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h then return r end
    end
    return nil
end

--- Your own ornaments: where to put them (the folder is made).
function Theme.showOwnFolder()
    local dir = Theme.userDir(true)
    Theme.found = nil
    pcall(function()
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = require("ffi/util").template(_("Put PNG or SVG pictures in this folder (with the Kindle connected to a computer) and they stand on the shelves with the others:\n\n%1\n\nA picture's bottom edge stands on the plank; leave its background transparent."), tostring(dir)),
        })
    end)
end

--- A hold on a shelf: on one of its ornaments, the ornament settings (as a
--- hold on a Home widget opens its settings). True if it was on one.
function Theme.hold(owner, pos)
    if not Theme.at(owner, pos) then return false end
    pcall(function() require("gzreader_log").info("shelf theme: hold on an ornament, its settings") end)
    Theme.openSettings()
    return true
end

--- The Bookshelf theme screen (gzreader_shelfpreview.lua), over the
--- shelves: Back returns to them, redrawn. `on_done` after it closes.
function Theme.openSettings(on_done)
    return require("gzreader_shelfpreview").show(on_done)
end

---------------------------------------------------------------- Settings

--- Settings → Home and tabs → Downloads tab → Appearance → Bookshelf theme.
function Theme.settingsItem()
    -- (the theme screen, gzreader_shelfpreview.lua: each choice a tile with a
    -- picture of it, a preview of the shelf at the top)
    return {
        text = _("Bookshelf theme"),
        help_text = _("The plank the books stand on, and the ornaments on the shelves' free ends: Home, Downloads and the Catalog in the Bookshelf view. Each choice is a small picture of it, with a preview of your shelf."),
        keep_menu_open = true,
        callback = function(touchmenu)
            Theme.openSettings(function()
                if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
            end)
        end,
    }
end

return Theme
