--[[--
Music's player: four pages, their names along the foot, the same in every
view. Flat keys in a black line, big serif names, the album's cover as a
disc: drawn for e-ink (nothing slides or spins, so everything you'd swipe
or turn also has a key).

- Collection: the albums on this Kindle as a stack of covers, one at the
  front with its name; how many artists, albums and songs; Of the day,
  Shuffle, Sort and Browse (the Music tab's lists, gzreader_musictab.lua:
  Recently played, Playlists, Albums, Artists, Search, the Plex account,
  where albums are found and downloaded); ‹ › go through the stack, Play
  plays the one at the front, a tap on it opens its songs.
- Radio: stations made from what's on this Kindle (gzreader_mixtape.lua),
  each at its place on a dial. ‹ › tune, Tune in plays what's on air.
- Mixtapes: yours, Favourites and the Plex playlists here, each on a
  cassette's card in a handwriting face. Play, the card's other sides,
  Order (move a song up or down, or take it off) and More.
- Playing: the cover as a disc running off the screen's edge, the song in
  big letters, a wheel at the left edge (its top half 10 s back, its bottom
  half 10 s on), Shuffle · Repeat · + Mixtape · the heart, the progress
  strip (tap it to jump), previous · play / pause · next and the volume.
  Up next shows the queue in the disc's place.

What plays shows on a strip above the pages' names on the other pages.

Keys (Kindle 2, Keyboard, DX), each on its button: Q previous, W play /
pause, E next; Z X C V the pages; H the heart, M + Mixtape, U Up next. On
Playing: A shuffle, S repeat, D stop, ◀ ▶ 10 s back / ahead. On Collection:
A shuffle all, S sort, D of the day, F browse, ◀ ▶ through the stack, Press
plays. Radio: ◀ ▶ tune, Press tunes in. Mixtapes: ◀ ▶ the tapes, ▲ ▼ a
song, Press plays it. The lists: ▲ ▼ choose, Press opens, ◀ ▶ pages. Back
goes back up, then closes (the music keeps playing); Home: Home.
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Log = require("gzreader_log")
local Touch = require("gzreader_touch")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local CDScreen = InputContainer:extend{ name = "gzreader cd player", plugin = nil, covers_fullscreen = true, library = false,
    gz_player = true } -- (gz_player: no flashes inside it on a Kindle 3, gzreader_eink)

local function Music() return require("gzreader_music") end
local function Mix() return require("gzreader_mixtape") end
local function Engine() return require("gzreader_audioengine") end
local function fmtTime(ms)
    local s = math.floor((tonumber(ms) or 0) / 1000)
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end
local function face(size, bold) return Font:getFace(bold and "smalltfont" or "cfont", size) end
local function S(px) return Device.screen:scaleBySize(px) end

local function other(file, size, bold)
    local ok, f = pcall(Font.getFace, Font, file, size)
    if ok and f then return f end
    return face(size, bold)
end
local function serif(size) return other("NotoSerif-Regular.ttf", size) end
local function mono(size) return other("droid/DroidSansMono.ttf", size) end
--- The handwriting face (Caveat, as the pen pal's answers: gzreader_drawask.lua).
local function hand(size)
    local ok, f = pcall(function() return require("gzreader_drawask").face({ fontFamily = "Caveat" }, size) end)
    return ok and f or face(size)
end

local BLACK, WHITE, GREY = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_DARK_GRAY

--- Sizes at 600 × 800 (a Kindle Touch), scaled to the screen. Everything
--- you tap is 56 or more (about 8.5 mm there); the progress strip is 48
--- high, the whole of it a target.
CDScreen.SIZE = { tabs = 56, key = 56, transport = 64, row = 56, pager = 56, mini = 60, seek = 48, margin = 24 }
CDScreen.SEEK_MS = 10000   -- ◀ ▶ on Playing, and the wheel's halves
CDScreen.SEEK_GATHER = 0.8 -- presses close together: the player started once, where they end
CDScreen.VOLUME_MAX = 15

--- The pages: what each shows, its key, its name.
CDScreen.TABS = {
    { mode = "library", key = "C", label = _("Collection") },
    { mode = "radio", key = "X", label = _("Radio") },
    { mode = "tapes", key = "V", label = _("Mixtapes") },
    { mode = "now", key = "Z", label = _("Playing") },
}

--- How many covers across and down fit a wall `w` x `h` (pure): 3 across on a narrow screen, 4 on a
--- wider one (`wide_from`), or one more across when that shows more covers (smaller ones, another row);
--- as many rows as fit (one at least); → cols, rows, the cover's side.
function CDScreen.wallFor(w, h, gap, caption, wide_from)
    local function fit(cols)
        local side = math.floor((w - (cols - 1) * gap) / cols)
        return math.max(1, math.floor((h + gap) / (side + caption + gap))), side
    end
    local cols = w >= wide_from and 4 or 3
    local rows, side = fit(cols)
    local rows2, side2 = fit(cols + 1)
    if (cols + 1) * rows2 > cols * rows then return cols + 1, rows2, side2 end
    return cols, rows, side
end

--- How many rows of `row` (+ a gap of `gap`) fit in `h` (at least `least`, 3 unless said).
function CDScreen.rowsFor(h, row, gap, least)
    return math.max(least or 3, math.floor((h - 2 * gap) / (row + gap)))
end

--- The page holding line `at` of `n`, `rows` a page: its first line, the
--- page's number and how many there are.
function CDScreen.pageOf(at, rows, n)
    local pages = math.max(1, math.ceil(n / rows))
    local page = math.max(1, math.min(pages, math.floor((math.max(1, at) - 1) / rows) + 1))
    return (page - 1) * rows + 1, page, pages
end

--- A place in a ring of `n`: `at` moved by `dir`, going round (pure). 1 with none.
function CDScreen.around(at, dir, n)
    if not n or n < 1 then return 1 end
    return ((at or 1) - 1 + dir) % n + 1
end

--- The stack's side: as big as the room left allows, between a small cover and most of the width (pure).
function CDScreen.stackSide(inner, room, least, strips)
    return math.max(least, math.min(math.floor(inner * 0.66), room - strips))
end

--- Where frequency `f` is on a dial `w` wide showing `span` MHz with `mid` at its middle (pure).
function CDScreen.dialX(f, mid, w, span)
    return math.floor(w / 2 + (f - mid) * w / span + 0.5)
end

--- The keys (Kindles with a keyboard): event → key.
function CDScreen.keyEvents()
    return {
        Prev = { { "Q" } }, Toggle = { { "W" } }, Next = { { "E" } },
        Shuffle = { { "A" } }, Repeat = { { "S" } }, Stop = { { "D" } },
        TabNow = { { "Z" } }, TabRadio = { { "X" } }, TabLibrary = { { "C" } }, TabTapes = { { "V" } },
        Library = { { "F" } }, Heart = { { "H" } }, AddToTape = { { "M" } }, UpNext = { { "U" } },
        PrevKey = { { "Left" } }, NextKey = { { "Right" } },
        Up = { { "Up" } }, Down = { { "Down" } }, Play = { { "Press" } },
        Home = { { "Home" } },
        Close = { { Device.input and Device.input.group and Device.input.group.Back or "Back" } },
        Panel = { { "Menu" } },
    }
end

---------------------------------------------------------------- the corner (this player's and the audiobook player's)

--[[ As the daily paper and the game board have it: on touch Kindles a ✕ in the top right corner
closes the player (what plays keeps playing), and a pull down from the top edge opens the quick
panel; with keys, Menu opens the quick panel (Back closes). ]]

CDScreen.PULL_ZONE = 0.12 -- (of the screen's height: a swipe down that begins there is a pull down)
CDScreen.CLOSE = 38       -- the ✕'s size, before scaling

--- The room over a page: with the ✕ on touch Kindles, a thin margin with keys alone. Pure but for `touch`.
function CDScreen.topRoom(touch, scale)
    return math.floor(((touch and (CDScreen.CLOSE + 12) or 14)) * (scale or 1))
end

--- Was `ges` a pull down from the top edge of a screen `h` high? Pure.
function CDScreen.pulledDown(ges, h)
    if not (type(ges) == "table" and ges.direction == "south" and type(ges.pos) == "table" and ges.pos.y) then return false end
    return ges.pos.y < (h or Device.screen:getHeight()) * CDScreen.PULL_ZONE
end

--- The quick panel over a player (`how`: "Menu" or "pulled down", for the log).
function CDScreen.openPanel(plugin, how)
    local ok, Panel = pcall(require, "gzreader_panel")
    if not ok then return false end
    Log.info("player: the quick panel opened (" .. tostring(how or "pulled down") .. ")")
    Panel.show(plugin)
    return true
end

--- `frame` (a player's whole screen, `sw` wide) with the ✕ over its top right corner on a touch
--- Kindle; a tap on it: `close()`. Kindles with keys alone: `frame` as it is.
function CDScreen.withCorner(frame, sw, margin, close)
    if not Device:isTouchDevice() then return frame end
    local d = S(CDScreen.CLOSE)
    local x = CDScreen.Paint:new{ w = d, h = d,
        paint = function(bb, px, py)
            local r = math.floor(d / 2)
            local cx, cy = px + r, py + r
            bb:paintCircle(cx, cy, r, WHITE)
            bb:paintCircle(cx, cy, r, BLACK, math.max(2, S(2)))
            local arm, t = math.floor(r * 0.42), math.max(2, S(2))
            for i = -arm, arm do
                bb:paintRect(cx + i - math.floor(t / 2), cy + i - math.floor(t / 2), t, t, BLACK)
                bb:paintRect(cx + i - math.floor(t / 2), cy - i - math.floor(t / 2), t, t, BLACK)
            end
        end,
        tap = function() close() return true end }
    local OverlapGroup = require("ui/widget/overlapgroup")
    return OverlapGroup:new{ dimen = Geom:new{ w = sw, h = frame:getSize().h }, allow_mirroring = false,
        frame,
        VerticalGroup:new{ align = "left", VerticalSpan:new{ width = S(6) },
            HorizontalGroup:new{ HorizontalSpan:new{ width = sw - margin - d }, x } },
    }
end

--- A player's gestures on a touch Kindle: a swipe (a pull down from the top edge is the quick panel).
function CDScreen.cornerGestures(screen)
    if not Device:isTouchDevice() then return nil end
    return { PlayerSwipe = { GestureRange:new{ ges = "swipe", range = function() return screen.dimen end } } }
end

function CDScreen:init()
    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.key_events = CDScreen.keyEvents()
    self.ges_events = CDScreen.cornerGestures(self)
    self.picked = nil
    self.covers, self.n_covers = {}, 0
    self.mode = (self.library or not Music().current) and "library" or "now"
    self.listener_key = "cdscreen-" .. tostring(self)
    Music().listeners[self.listener_key] = function()
        self.picked = nil
        self:refresh()
    end
    CDScreen.instance = self
    self:build()
end

---------------------------------------------------------------- the lists (Browse)

--- The Music tab's lists: a stand-in for its Menu (what
--- gzreader_musictab.lua uses of it).
local Nav = {}
Nav.__index = Nav

function Nav:switchItemTable(title, items)
    local depth = #self.item_table_stack
    if depth > self.depth then
        table.insert(self.sels, self.screen.sel or 1) -- a list opened: where we were, for Back
        self.screen.sel = 1
    end
    self.depth = depth
    if title then self.title = title end
    if items then self.item_table = items end
    self.screen.sel = math.max(1, math.min(self.screen.sel or 1, #self.item_table))
    self.screen:refresh()
end

function Nav:onClose()
    local prev = table.remove(self.item_table_stack)
    if prev then
        self.item_table = prev
        self.title = prev.title or self.title
        self.screen.sel = table.remove(self.sels) or 1
    end
    self.depth = #self.item_table_stack
    -- (an album opened from the stack: back to the stack, not to the lists it wasn't opened from)
    if self.depth == 0 and self.screen.from_stack then
        self.screen.from_stack, self.screen.browse = nil, false
        self.screen.coll = nil
    end
    self.screen:refresh()
end

function CDScreen:ensureLibrary()
    if self.nav then return end
    local Tab = require("gzreader_musictab")
    self.tab = Tab.new(self.plugin)
    self.nav = setmetatable({ screen = self, item_table_stack = {}, sels = {}, depth = 0, title = _("Music") }, Nav)
    self.tab.menu = self.nav
    self.nav.item_table = self.tab:playerRootItems(not Touch.on())
    self.sel = 1
end

--- What plays (the collection when nothing does).
function CDScreen:showNow()
    self.mode = Music().current and "now" or "library"
    self.picked = nil
    self:refresh()
end

--- Show page `mode` ("library", "radio", "tapes", "now").
function CDScreen:setMode(mode)
    local known = false
    for _i, t in ipairs(CDScreen.TABS) do if t.mode == mode then known = true end end
    self.mode = known and mode or "now"
    self.picked, self.coll, self.tape_edit, self.tape_pick = nil, nil, nil, nil
    if self.mode == "library" then self:ensureLibrary() end
    self:refresh()
    return true
end

function CDScreen:selectLine(i)
    local it = self.nav and self.nav.item_table[i]
    if not it or it.select_enabled == false then return end
    self.sel = i
    if it.callback then it.callback() else self:refresh() end
end

function CDScreen:player() return Music().current end

---------------------------------------------------------------- what's on the Kindle

--- The albums on the Kindle in the order chosen, kept until the page changes or a download ends.
function CDScreen:collection()
    if not self.coll then
        local sort = self.plugin.store.music_sort
        local ok, list = pcall(function() return Mix().sorted(Mix().albums(self.plugin), sort) end)
        self.coll = ok and list or {}
    end
    return self.coll
end

--- A cover `side` square from an album's folder (kept while the player is open; false when it has none).
function CDScreen:coverAt(dir, side)
    if not dir or dir == "" then return nil end
    local key = dir .. "|" .. side
    local got = self.covers[key]
    if got ~= nil then return got or nil end
    if self.n_covers >= 14 then self:freeCovers() end
    local bb = false
    local path = dir .. "/cover.jpg"
    -- (a podcast episode's picture is drawn only once it's been made small: as its feed sent it,
    -- one took 22 s to draw, each time: gzreader_podart.lua)
    local there = lfs.attributes(path, "mode") == "file"
    if there and lfs.attributes(dir .. "/episode.json", "mode") == "file" then
        local oka, ready = pcall(function() return require("gzreader_podart").ready(path) end)
        there = oka and ready or false
    end
    if there then
        local RenderImage = require("ui/renderimage")
        local ok, img = pcall(RenderImage.renderImageFile, RenderImage, path, false, side, side)
        if ok and img then bb = img end
    end
    self.covers[key] = bb
    self.n_covers = self.n_covers + 1
    return bb or nil
end

function CDScreen:freeCovers()
    for _k, bb in pairs(self.covers or {}) do if bb and bb.free then bb:free() end end
    self.covers, self.n_covers = {}, 0
end

--- The folder the cover of what plays is in: the song's own album's (a mixtape's or a station's songs
--- come from many), else the collection's.
function CDScreen.coverDir(p)
    local t = p and p:track()
    if t and t.src and p.c and p.c.dir then return p.c.dir .. "/" .. t.src end
    return p and p.c and p.c.dir or nil
end

---------------------------------------------------------------- pieces

--- Something you tap: `callback`; what it shows is its [1].
local Tap = InputContainer:extend{ w = 0, h = 0, callback = nil }
CDScreen.Tap = Tap
function Tap:init()
    self.dimen = Geom:new{ w = self.w, h = self.h }
    local range = function() return self.dimen end
    self.ges_events = { TapIt = { GestureRange:new{ ges = "tap", range = range } } }
end
function Tap:onTapIt()
    if self.callback then self.callback() end
    return true
end

--- Something drawn by hand: paint(bb, x, y, w, h); tap(x, y) with where in it the tap was (false: not taken).
local Paint = InputContainer:extend{ w = 0, h = 0, paint = nil, tap = nil }
CDScreen.Paint = Paint
function Paint:init()
    self.dimen = Geom:new{ w = self.w, h = self.h }
    local range = function() return self.dimen end
    self.ges_events = { TapPaint = { GestureRange:new{ ges = "tap", range = range } } }
end
function Paint:getSize() return Geom:new{ w = self.w, h = self.h } end
function Paint:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    if self.paint then self.paint(bb, x, y, self.w, self.h) end
end
function Paint:onTapPaint(_arg, ges)
    if not (self.tap and ges and ges.pos and self.dimen and self.dimen.x) then return false end
    return self.tap(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y) ~= false
end

--- The progress strip: the whole of it a target; a tap jumps to that time.
local SeekBar = InputContainer:extend{ w = 0, h = 0, frac = 0, screen = nil }
CDScreen.SeekBar = SeekBar
function SeekBar:init()
    self.dimen = Geom:new{ w = self.w, h = self.h }
    local range = function() return self.dimen end
    self.ges_events = { TapSeek = { GestureRange:new{ ges = "tap", range = range } } }
end
function SeekBar:getSize() return Geom:new{ w = self.w, h = self.h } end
function SeekBar:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local w = self.w
    local b = math.max(1, S(2))
    local th = S(12)
    local ty = y + math.floor((self.h - th) / 2)
    bb:paintRect(x, ty, w, th, BLACK)
    bb:paintRect(x + b, ty + b, w - 2 * b, th - 2 * b, WHITE)
    local frac = math.max(0, math.min(1, self.frac or 0))
    local fw = math.floor((w - 2 * b) * frac)
    -- (how far along, and its knob: the accent on a colour screen)
    local Tint = require("gzreader_tint")
    local accent = Tint.accent()
    if fw > 0 then Tint.box(bb, x + b, ty + b, fw, th - 2 * b, accent, BLACK) end
    local r = S(11)
    local cx = x + math.max(r, math.min(w - r, math.floor(w * frac)))
    local cy = y + math.floor(self.h / 2)
    bb:paintCircle(cx, cy, r, accent or BLACK)
    bb:paintCircle(cx, cy, r - S(3), WHITE)
end
--- Where the tap was, as a fraction of the strip.
function SeekBar:fracAt(ges)
    if not (ges and ges.pos and self.dimen and self.dimen.x) then return nil end
    return math.max(0, math.min(1, (ges.pos.x - self.dimen.x) / math.max(1, self.dimen.w)))
end
function SeekBar:onTapSeek(_arg, ges)
    local f = self:fracAt(ges)
    if f and self.screen then self.screen:seekToFrac(f) end
    return true
end

--- What it holds, and where it was last drawn (its dimen): the time is
--- drawn again there alone as the music plays.
local Spot = WidgetContainer:extend{}
function Spot:getSize() return self[1]:getSize() end
function Spot:paintTo(bb, x, y)
    local s = self[1]:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    self[1]:paintTo(bb, x, y)
end

--- What moves on the screen as `p` plays: the time's text (Playing's, or
--- the strip's on the other pages), where it is, and `key`: the rest, for
--- which the whole screen is drawn again when it changes.
function CDScreen:liveView(p)
    local t = p:track() or {}
    local pos = self.seek_target or p:position()
    local str
    if self.mode == "now" then
        str = p.waiting and "--:--" or fmtTime(pos)
    else
        str = (p.waiting and _("downloading…") or (fmtTime(pos) .. " / " .. fmtTime(t.duration)))
            .. "  ·  " .. (t.artist or p.c.artist or p.c.title or "")
    end
    return { text = str, pos = pos, key = table.concat({ self.mode, tostring(p), tostring(p.at), tostring(p.playing),
        tostring(p.waiting), tostring(t.title), tostring(t.duration) }, "|") }
end

--- A key: a white pill in a black line (gzreader_skeuo.lua's flat shape; `dark`: black, what the page is
--- for, or a switch that's on); its letter on it on Kindles with a keyboard.
function CDScreen:key(o)
    local Skeuo = require("gzreader_skeuo")
    return Skeuo.Key:new{ shape = "flat", w = o.w, h = o.h or S(CDScreen.SIZE.key), label = o.label or "", icon = o.icon,
        letter = Touch.keys() and o.letter or nil, callback = o.callback, down = (o.dark or o.down) and true or false,
        font_size = o.font_size or 15 }
end

local function text(str, size, bold, max_width, color, f)
    return TextWidget:new{ text = str, face = f or face(size, bold), bold = bold, max_width = max_width, fgcolor = color }
end

--- Text drawn at x, y: its width and height.
local function draw(bb, str, f, x, y, max_width, color, bold)
    local t = TextWidget:new{ text = str, face = f, bold = bold, max_width = max_width, fgcolor = color }
    local s = t:getSize()
    t:paintTo(bb, x, y)
    t:free()
    return s.w, s.h
end

--- The keys' hints under a page (Kindles with a keyboard: what has no
--- button). Nothing on touch Kindles.
local function hint(str, inner)
    if not Touch.keys() then return nil end
    return text(str, 13, false, inner, GREY)
end

--- `n` keys in a row `inner` wide, the same size: specs → the row.
function CDScreen:keyRow(inner, specs, h)
    local gap = S(10)
    local w = math.floor((inner - (#specs - 1) * gap) / #specs)
    local row = HorizontalGroup:new{ align = "center" }
    for i, o in ipairs(specs) do
        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = gap } end
        o.w, o.h = o.w or w, h or o.h
        row[#row + 1] = self:key(o)
    end
    return row
end

--- The pages' names along the foot: a line over them, the page that's showing under a heavy bar.
function CDScreen:tabBar(sw)
    local h = S(CDScreen.SIZE.tabs)
    local n = #CDScreen.TABS
    local cw = math.floor(sw / n)
    local keys = Touch.keys()
    return Paint:new{ w = sw, h = h,
        paint = function(bb, x, y)
            bb:paintRect(x, y, sw, h, WHITE)
            bb:paintRect(x, y, sw, math.max(2, S(2)), BLACK)
            for i, t in ipairs(CDScreen.TABS) do
                local on = t.mode == self.mode
                local cx = x + (i - 1) * cw
                if on then bb:paintRect(cx + S(10), y, cw - S(20), S(6), BLACK) end
                local label = keys and (t.key .. "  " .. t.label) or t.label
                local tw = TextWidget:new{ text = label, face = face(15, on), bold = on, max_width = cw - S(8) }
                local ts = tw:getSize()
                tw:paintTo(bb, cx + math.floor((cw - ts.w) / 2), y + math.floor((h - ts.h) / 2) + S(2))
                tw:free()
            end
        end,
        tap = function(x)
            local t = CDScreen.TABS[math.max(1, math.min(n, math.floor(x / cw) + 1))]
            self:setMode(t.mode)
        end }
end

--- What plays, on a strip over the pages' names: a small disc, the song and its time (a tap: Playing),
--- its pause key.
function CDScreen:miniBar(inner, p)
    local h = S(CDScreen.SIZE.mini)
    local t = p:track() or {}
    local key_w = S(Touch.keys() and 96 or 64)
    local pad, side = S(10), S(40)
    local disc = Paint:new{ w = side, h = side, paint = function(bb, x, y)
        local r = math.floor(side / 2)
        bb:paintCircle(x + r, y + r, r, BLACK)
        bb:paintCircle(x + r, y + r, r - S(3), Blitbuffer.gray(0.6), 1)
        bb:paintCircle(x + r, y + r, math.max(2, S(5)), WHITE)
    end }
    local text_w = inner - 2 * S(2) - pad - side - pad - key_w - S(6) - S(6)
    local info = VerticalGroup:new{ align = "left",
        text(t.title or "?", 16, true, text_w),
        text(self:liveView(p).text, 13, false, text_w, GREY),
    }
    local area = Tap:new{ w = side + pad + text_w, h = h - 2 * S(2), callback = function() self:setMode("now") end }
    area[1] = HorizontalGroup:new{ align = "center", disc, HorizontalSpan:new{ width = pad },
        LeftContainer:new{ dimen = Geom:new{ w = text_w, h = h - 2 * S(2) }, info } }
    return FrameContainer:new{ width = inner, height = h, padding = 0, padding_left = pad, bordersize = S(2), radius = math.floor(h / 2),
        background = WHITE,
        HorizontalGroup:new{ align = "center",
            area,
            HorizontalSpan:new{ width = S(6) },
            self:key{ w = key_w, h = h - S(12), icon = p.playing and "pause" or "play", letter = "W", dark = p.playing,
                callback = function() self:onToggle() end },
        } }
end

--- What one line of a list shows (`l` as in case()), `list_w` wide: a rule under it; the one playing
--- black, the one the 5-way is on in a heavy line.
function CDScreen:caseLine(l, list_w)
    local rh = S(CDScreen.SIZE.row)
    local ink = l.current and WHITE or (l.dim and GREY or nil)
    local right = l.right and text(tostring(l.right), 14, false, math.floor(list_w * 0.4), l.current and WHITE or GREY) or nil
    local press = l.selected and l.press and FrameContainer:new{ padding = 0, padding_left = S(4), padding_right = S(4),
        bordersize = S(2), radius = S(3), background = WHITE, text(l.press, 12, true) } or nil
    local rw = (right and right:getSize().w or 0) + (press and (press:getSize().w + S(8)) or 0)
    local left = text(l.text or "", l.hand and 19 or 17, l.bold or l.current, list_w - S(24) - rw - S(10), ink, l.hand and hand(l.hand) or nil)
    local content = HorizontalGroup:new{ align = "center", left }
    content[#content + 1] = HorizontalSpan:new{ width = math.max(S(6), list_w - S(24) - left:getSize().w - rw) }
    if press then content[#content + 1] = press; content[#content + 1] = HorizontalSpan:new{ width = S(8) } end
    if right then content[#content + 1] = right end
    local b = l.selected and S(3) or 0
    local rule = math.max(1, S(1))
    return VerticalGroup:new{ align = "left",
        FrameContainer:new{ width = list_w, height = rh - rule, padding = 0, padding_left = S(10) - b,
            bordersize = b, color = BLACK, radius = (l.current or l.selected) and S(8) or 0,
            background = l.current and BLACK or WHITE,
            LeftContainer:new{ dimen = Geom:new{ w = list_w - S(10), h = rh - rule - 2 * b }, content } },
        require("ui/widget/linewidget"):new{ dimen = Geom:new{ w = list_w, h = rule }, background = Blitbuffer.gray(0.4) },
    }
end

--- Lines one under another. `lines`: { text, right, bold, current (black), selected (ringed), dim, hand,
--- callback, index (its place in the list) }.
function CDScreen:case(inner, lines)
    local rh = S(CDScreen.SIZE.row)
    local list = VerticalGroup:new{ align = "left" }
    for _i, l in ipairs(lines) do
        local line = Tap:new{ w = inner, h = rh, callback = l.callback }
        line[1] = self:caseLine(l, inner)
        list[#list + 1] = line
        -- (▲ ▼ on the same page: only the lines whose outline comes or goes are drawn again)
        if l.index and self.case_taps then self.case_taps[l.index] = { tap = line, l = l, w = inner } end
    end
    return list
end

--- ‹ and › round `what` (the page), with the keys' names on a Kindle with keys.
function CDScreen:pager(inner, what, on_prev, on_next)
    local keys = Touch.keys()
    local w, h = S(keys and 110 or 72), S(CDScreen.SIZE.pager)
    return HorizontalGroup:new{ align = "center",
        self:key{ w = w, h = h, icon = "left", label = keys and _("Page") or nil, callback = on_prev or function() self:pageBy(-1) end },
        CenterContainer:new{ dimen = Geom:new{ w = inner - 2 * w, h = h }, text(what, 15, false, inner - 2 * w - S(8), GREY) },
        self:key{ w = w, h = h, icon = "play", label = keys and _("Page") or nil, callback = on_next or function() self:pageBy(1) end },
    }
end

--- A page's name in big serif letters, something at its right.
function CDScreen:heading(inner, name, right)
    local title = text(name, 34, false, inner - (right and (right:getSize().w + S(12)) or 0), nil, serif(34))
    local h = math.max(title:getSize().h, right and right:getSize().h or 0)
    local row = HorizontalGroup:new{ align = "bottom", title }
    if right then
        row[#row + 1] = HorizontalSpan:new{ width = math.max(S(12), inner - title:getSize().w - right:getSize().w) }
        row[#row + 1] = right
    end
    return LeftContainer:new{ dimen = Geom:new{ w = inner, h = h }, row }
end

---------------------------------------------------------------- Collection

--- The stack: the covers after the one at the front as strips behind it, then the front cover (its name
--- on grey until it has a picture). A tap opens the album.
function CDScreen:stack(inner, side, list, at)
    local strip, n_strips = S(18), math.min(3, math.max(0, #list - 1))
    local b = math.max(2, S(2))
    local h = n_strips * strip + side
    local c = list[at]
    return Paint:new{ w = inner, h = h,
        paint = function(bb, x, y)
            for i = n_strips, 1, -1 do
                local sw = side - i * S(26)
                local sx = x + math.floor((inner - sw) / 2)
                local sy = y + (n_strips - i) * strip
                local behind = list[CDScreen.around(at, i, #list)]
                bb:paintRect(sx, sy, sw, strip + b, BLACK)
                local img = behind and self:coverAt(behind.dir, side)
                if img then
                    bb:blitFrom(img, sx + b, sy + b, math.floor((side - sw) / 2) + b, 0, sw - 2 * b, strip)
                else
                    bb:paintRect(sx + b, sy + b, sw - 2 * b, strip, Blitbuffer.gray(0.2 + 0.18 * i))
                end
            end
            local fx, fy = x + math.floor((inner - side) / 2), y + n_strips * strip
            bb:paintRect(fx, fy, side, side, BLACK)
            local img = c and self:coverAt(c.dir, side)
            if img then
                bb:blitFrom(img, fx + b, fy + b, b, b, side - 2 * b, side - 2 * b)
            else
                bb:paintRect(fx + b, fy + b, side - 2 * b, side - 2 * b, Blitbuffer.gray(0.25))
                local tb = require("ui/widget/textboxwidget"):new{ text = c and (c.title or "?") or "", face = serif(22), width = side - S(40),
                    alignment = "center", bgcolor = Blitbuffer.gray(0.25) }
                local ts = tb:getSize()
                tb:paintTo(bb, fx + S(20), fy + math.floor((side - ts.h) / 2))
                tb:free()
            end
        end,
        tap = function() if c then self:openAlbum(c) end end }
end

--- An album's songs (the Music tab's list of it: Play, Shuffle, Delete, each song), opened from the stack.
function CDScreen:openAlbum(c)
    self:ensureLibrary()
    self.browse, self.from_stack = true, true
    self.tab:showCollection(c)
end

function CDScreen:collectionBody(inner, avail, p)
    local SZ = CDScreen.SIZE
    local plugin = self.plugin
    local list = self:collection()
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    -- the name, and how much is here
    local counts = Mix().counts(list)
    local function count(n, label)
        return VerticalGroup:new{ align = "center", text(tostring(n), 18, false, S(80), nil, serif(18)), text(label, 11, false, S(80), GREY) }
    end
    add(self:heading(inner, _("Collection"), HorizontalGroup:new{ align = "bottom",
        count(counts.artists, _("artists")), HorizontalSpan:new{ width = S(14) },
        count(counts.albums, _("albums")), HorizontalSpan:new{ width = S(14) },
        count(counts.songs, _("songs")) }))
    gap(8)
    local sort = plugin.store.music_sort or "added"
    add(self:keyRow(inner, {
        { label = _("Of the day"), letter = "D", font_size = 14, callback = function() self:onStop() end },
        { label = _("Shuffle"), letter = "A", font_size = 14, callback = function() self:onShuffle() end },
        { label = Mix().sortName(sort), letter = "S", font_size = 13, callback = function() self:onRepeat() end },
        { label = _("Browse"), letter = "F", font_size = 14, callback = function() self:onLibrary() end },
    }))
    gap(10)
    local mini = p and Spot:new{ self:miniBar(inner, p) } or nil
    if mini then self:liveMini(mini, inner, p) end
    local h = hint(_("◀ ▶ through the stack  ·  Press plays  ·  Back: close (the music keeps playing)"), inner)
    local foot = (mini and (mini:getSize().h + S(8)) or 0) + (h and (h:getSize().h + S(6)) or 0)
    if #list == 0 then
        gap(30)
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(40) }, text(_("No music on this Kindle yet."), 20, false, inner, nil, serif(20)) })
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(30) },
            text(_("Browse finds albums and playlists in Plex and downloads them."), 14, false, inner, GREY) })
    else
        self.at = math.max(1, math.min(#list, self.at or 1))
        local c = list[self.at]
        local cap_h, strips = S(50), math.min(3, #list - 1) * S(18)
        local room = avail - body:getSize().h - foot - cap_h - S(SZ.pager) - S(8) - S(10) - S(8)
        body:resetLayout()
        local side = CDScreen.stackSide(inner, room, S(120), strips)
        add(self:stack(inner, side, list, self.at))
        gap(8)
        local sub = {}
        sub[#sub + 1] = c.artist
        sub[#sub + 1] = c.year and tostring(c.year) or nil
        sub[#sub + 1] = #c.tracks == 1 and _("1 song") or T(_("%1 songs"), #c.tracks)
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = cap_h }, VerticalGroup:new{ align = "center",
            text(c.title or "?", 18, true, inner), text(table.concat(sub, " · "), 14, false, inner, GREY) } })
        gap(8)
        local kw = S(72)
        local mid = inner - 2 * kw - S(84) - 3 * S(10)
        add(HorizontalGroup:new{ align = "center",
            self:key{ w = kw, icon = "left", callback = function() self:stepStack(-1) end },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = mid, icon = "play", label = c.kind == "playlist" and _("Play playlist") or _("Play album"), dark = true,
                callback = function() self:playFront() end },
            HorizontalSpan:new{ width = S(10) },
            CenterContainer:new{ dimen = Geom:new{ w = S(84), h = S(SZ.key) }, text(T(_("%1 of %2"), self.at, #list), 14, false, S(84), GREY) },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = kw, icon = "play", callback = function() self:stepStack(1) end },
        })
    end
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if h then add(h); gap(6) end
    if mini then add(mini); gap(8) end
    return body
end

--- ‹ ›: the album before or after at the front of the stack (it goes round).
function CDScreen:stepStack(dir)
    self.at = CDScreen.around(self.at or 1, dir, #self:collection())
    self:refresh()
    return true
end

--- Play the album at the front, from its first song.
function CDScreen:playFront()
    local c = self:collection()[self.at or 1]
    if not c then return true end
    if Music().play(self.plugin, c, 1, false) then self.mode = "now" end
    self:refresh()
    return true
end

---------------------------------------------------------------- Radio

--- The dial: a curved scale with the station's place under a needle in the middle, the numbers over it,
--- a dot at each other station.
function CDScreen:dial(inner, h, station, stations)
    local span = 11
    return Paint:new{ w = inner, h = h, paint = function(bb, x, y)
        local R = math.floor(inner * 1.3)
        local top = y + S(34)
        local function arcY(px) -- (the scale's line at px from the dial's left)
            local dx = px - inner / 2
            return top + math.floor(R - math.sqrt(math.max(0, R * R - dx * dx)) + 0.5)
        end
        for px = 0, inner - 1 do bb:paintRect(x + px, arcY(px), 1, math.max(2, S(2)), BLACK) end
        local f = math.floor((station.freq - span / 2) * 2) / 2
        while f <= station.freq + span / 2 do
            local px = CDScreen.dialX(f, station.freq, inner, span)
            if px >= S(8) and px <= inner - S(8) and f >= 87 and f <= 109 then
                local whole = math.abs(f - math.floor(f + 0.5)) < 0.01
                local ay = arcY(px)
                bb:paintRect(x + px, ay, math.max(1, S(whole and 2 or 1)), S(whole and 20 or 10), whole and BLACK or Blitbuffer.gray(0.6))
                if whole and math.abs(px - inner / 2) > S(18) then
                    local tw = TextWidget:new{ text = tostring(math.floor(f + 0.5)), face = face(13, true), bold = true }
                    local ts = tw:getSize()
                    tw:paintTo(bb, x + px - math.floor(ts.w / 2), ay - ts.h - S(3))
                    tw:free()
                end
            end
            f = f + 0.5
        end
        for _i, s in ipairs(stations) do
            local px = CDScreen.dialX(s.freq, station.freq, inner, span)
            if s.id ~= station.id and px >= S(8) and px <= inner - S(8) then
                bb:paintCircle(x + px, arcY(px) + S(30), math.max(3, S(4)), BLACK)
            end
        end
        local nx = x + math.floor(inner / 2)
        bb:paintRect(nx - math.floor(S(4) / 2), y + S(6), S(4), top - y + S(34), BLACK)
        bb:paintCircle(nx, y + S(6), math.max(4, S(5)), BLACK)
    end }
end

--- The stations (kept until the page changes), and the one the dial is on.
function CDScreen:stations()
    if not self.sts then
        local ok, list = pcall(function() return Mix().stations(self.plugin, self:collection()) end)
        self.sts = ok and list or {}
    end
    if not self.station_at then
        local tuned = Mix().tuned()
        self.station_at = 1
        for i, s in ipairs(self.sts) do if tuned and s.id == tuned.id then self.station_at = i end end
    end
    self.station_at = math.max(1, math.min(math.max(1, #self.sts), self.station_at))
    return self.sts, self.sts[self.station_at]
end

--- What's on air on `station` now: the song the player has when it's tuned there, else the day's programme by the clock.
function CDScreen:onAir(station)
    local tuned = Mix().tuned()
    local p = self:player()
    if tuned and tuned.id == station.id and p then return p:track(), true end
    local ok, song = pcall(function()
        local prog = Mix().programme(station, self:collection())
        local d = {}
        for i, t in ipairs(prog) do d[i] = t.duration end
        return prog[(Mix().onAir(d))]
    end)
    return ok and song or nil, false
end

function CDScreen:radioBody(inner, avail, p)
    local SZ = CDScreen.SIZE
    local stations, st = self:stations()
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local function mid(w, h) return CenterContainer:new{ dimen = Geom:new{ w = inner, h = h or w:getSize().h }, w } end
    local tuned = Mix().tuned()
    local live = st and tuned and tuned.id == st.id and p and p.playing
    add(self:heading(inner, _("Radio"), HorizontalGroup:new{ align = "center",
        text(live and _("● ON AIR") or _("○ OFF"), 12, live, S(90), nil, mono(12)), HorizontalSpan:new{ width = S(10) },
        self:key{ w = S(120), label = _("Stations"), callback = function() self:chooseStation() end } }))
    local mini = (p and not (tuned and st and tuned.id == st.id)) and Spot:new{ self:miniBar(inner, p) } or nil
    if mini then self:liveMini(mini, inner, p) end
    local h = hint(_("◀ ▶ tune  ·  Press tunes in or pauses  ·  H the heart  ·  Back: close (the radio keeps playing)"), inner)
    local foot = (mini and (mini:getSize().h + S(8)) or 0) + (h and (h:getSize().h + S(6)) or 0)
    if not st then
        gap(30)
        add(mid(text(_("No stations yet."), 20, false, inner, nil, serif(20)), S(40)))
        add(mid(text(_("Stations are made from the music on this Kindle. Download an album first (Collection → Browse)."), 14, false, inner, GREY), S(30)))
    else
        gap(12)
        add(mid(text((st.name or "?"):upper():gsub("(.)", "%1 "):gsub(" $", ""), 22, true, inner, nil, mono(22))))
        add(mid(text(T(_("%1 · never ends"), st.about or ""), 12, false, inner, GREY, mono(12))))
        gap(8)
        local before, after = stations[CDScreen.around(self.station_at, -1, #stations)], stations[CDScreen.around(self.station_at, 1, #stations)]
        if #stations > 1 then
            local half = math.floor(inner / 2) - S(6)
            local l = text("‹ " .. Mix().freqText(before.freq) .. " " .. before.name, 12, false, half, GREY, mono(12))
            local r = text(Mix().freqText(after.freq) .. " " .. after.name .. " ›", 12, false, half, GREY, mono(12))
            add(HorizontalGroup:new{ align = "center", l, HorizontalSpan:new{ width = math.max(S(8), inner - l:getSize().w - r:getSize().w) }, r })
        end
        local col = S(104)
        local n_songs = #st.refs
        add(HorizontalGroup:new{ align = "center",
            LeftContainer:new{ dimen = Geom:new{ w = col, h = S(60) }, VerticalGroup:new{ align = "left",
                text(_("● Stereo"), 12, false, col, nil, mono(12)), text(n_songs == 1 and _("1 song") or T(_("%1 songs"), n_songs), 12, false, col, GREY, mono(12)) } },
            CenterContainer:new{ dimen = Geom:new{ w = inner - 2 * col, h = S(88) }, text(Mix().freqText(st.freq), 60, false, inner - 2 * col) },
            LeftContainer:new{ dimen = Geom:new{ w = col, h = S(60) }, VerticalGroup:new{ align = "left",
                text("FM", 12, false, col, nil, mono(12)), text(_("on this Kindle"), 12, false, col, GREY, mono(12)) } },
        })
        local song, on = self:onAir(st)
        if song then
            add(mid(text(song.title or "?", 17, true, inner)))
            add(mid(text((song.artist or "") .. (on and ("  ·  " .. _("on air now")) or ("  ·  " .. _("on air if you tune in"))), 13, false, inner, GREY)))
        end
        gap(6)
        local keys_h = S(SZ.key) + S(10)
        local dial_h = math.max(S(90), math.min(math.max(S(190), math.floor(avail * 0.3)), avail - body:getSize().h - foot - keys_h - S(8)))
        body:resetLayout()
        add(self:dial(inner, dial_h, st, stations))
        gap(10)
        local kw = S(72)
        local fav = song and Mix().isFav(self.plugin, Mix().ref(nil, song))
        add(HorizontalGroup:new{ align = "center",
            self:key{ w = kw, icon = "left", callback = function() self:tuneBy(-1) end },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = inner - 3 * kw - 3 * S(10), icon = live and "pause" or "play", label = live and _("Pause") or _("Tune in"), letter = "W", dark = true,
                callback = function() self:radioToggle() end },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = kw, icon = fav and "heart_on" or "heart", letter = "H", callback = function() self:onHeart() end },
            HorizontalSpan:new{ width = S(10) },
            self:key{ w = kw, icon = "play", callback = function() self:tuneBy(1) end },
        })
    end
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if h then add(h); gap(6) end
    if mini then add(mini); gap(8) end
    return body
end

--- ‹ ›: the station before or after on the dial (round); when the radio plays, it's tuned there at once.
function CDScreen:tuneBy(dir)
    local stations = self:stations()
    if #stations == 0 then return true end
    self.station_at = CDScreen.around(self.station_at or 1, dir, #stations)
    local p = self:player()
    if Mix().tuned() and p and p.playing then
        Mix().tune(self.plugin, stations[self.station_at], self:collection())
        Log.info("music radio: tuned along the dial")
    end
    self:refresh()
    return true
end

--- Tune in to the station on the dial, or pause it when it's the one playing.
function CDScreen:radioToggle()
    local st = select(2, self:stations())
    if not st then return true end
    local tuned, p = Mix().tuned(), self:player()
    if tuned and tuned.id == st.id and p and p.playing then
        p:toggle()
    else
        -- (tuned in again: wherever the station has got to meanwhile)
        local ok = Mix().tune(self.plugin, st, self:collection())
        Log.info("music radio: tuned in,", ok and "playing" or "nothing to play")
    end
    self:refresh()
    return true
end

--- The stations as a list, to go straight to one.
function CDScreen:chooseStation()
    local stations = self:stations()
    if #stations == 0 then return true end
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local buttons = {}
    for i, s in ipairs(stations) do
        buttons[#buttons + 1] = { { text = Mix().freqText(s.freq) .. "  " .. s.name .. "  ·  " .. s.about, align = "left", callback = function()
            UIManager:close(d)
            self.station_at = i
            if Mix().tuned() then Mix().tune(self.plugin, s, self:collection()) end
            self:refresh()
        end } }
    end
    d = ButtonDialog:new{ title = _("Stations"), buttons = buttons }
    UIManager:show(d)
    return true
end

---------------------------------------------------------------- Mixtapes

--- The mixtapes (kept until the page changes), and the one showing with its songs.
function CDScreen:tapes()
    if not self.tps then
        local ok, list = pcall(function() return Mix().tapes(self.plugin, self:collection()) end)
        self.tps = ok and list or {}
        self.tape_songs = nil
    end
    self.tape_at = math.max(1, math.min(math.max(1, #self.tps), self.tape_at or 1))
    local tape = self.tps[self.tape_at]
    if tape and not self.tape_songs then
        local ok, songs = pcall(function() return Mix().tapeSongs(self.plugin, tape, self:collection()) end)
        self.tape_songs = ok and songs or {}
    end
    return self.tps, tape, self.tape_songs or {}
end

--- Forget what's kept of the mixtapes and stations (something changed).
function CDScreen:forget()
    self.tps, self.tape_songs, self.sts = nil, nil, nil
end

--- A side's letter: 1 → A.
function CDScreen.sideName(n)
    return string.char(64 + math.max(1, math.min(26, n)))
end

function CDScreen:tapesBody(inner, avail, p)
    local SZ = CDScreen.SIZE
    local tapes, tape, songs = self:tapes()
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local kw = S(72)
    add(self:heading(inner, _("Mixtapes"), #tapes > 0 and HorizontalGroup:new{ align = "center",
        self:key{ w = kw, icon = "left", callback = function() self:stepTape(-1) end },
        CenterContainer:new{ dimen = Geom:new{ w = S(84), h = S(SZ.key) }, text(T(_("%1 of %2"), self.tape_at, #tapes), 14, false, S(84), GREY) },
        self:key{ w = kw, icon = "play", callback = function() self:stepTape(1) end } } or nil))
    gap(10)
    local mini = p and Spot:new{ self:miniBar(inner, p) } or nil
    if mini then self:liveMini(mini, inner, p) end
    local h = hint(_("◀ ▶ the mixtapes  ·  ▲ ▼ a song  ·  Press plays it  ·  M: put the song playing on a mixtape"), inner)
    local foot = (mini and (mini:getSize().h + S(8)) or 0) + (h and (h:getSize().h + S(6)) or 0)
    if not tape then
        gap(30)
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(40) }, text(_("No mixtapes yet."), 20, false, inner, nil, serif(20)) })
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(50) }, require("ui/widget/textboxwidget"):new{
            text = _("Make one here, then put songs on it with + Mixtape on the Playing page. Songs you heart become Favourites; a Plex playlist you download is a mixtape too."),
            face = face(14), width = inner - S(40), alignment = "center", fgcolor = GREY } })
        gap(12)
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(SZ.key) },
            self:key{ w = S(220), label = _("New mixtape"), dark = true, callback = function() self:newTape() end } })
    else
        -- the card: a dark band with what it is, then its songs in a handwriting face
        local rh = S(SZ.row)
        local pad = S(8)
        local band_h = S(84)
        local keys_h = S(SZ.key) + S(10)
        local list_w = inner - 2 * pad - 2 * S(2)
        local room = avail - body:getSize().h - foot - keys_h - band_h - 2 * pad - 2 * S(2) - S(6)
        body:resetLayout()
        local rows = math.max(2, math.floor(room / rh))
        self.rows = rows
        local sel = self.tape_edit and self.tape_pick or self.tape_sel
        local first, side, sides = CDScreen.pageOf(sel or ((self.tape_page or 1) - 1) * rows + 1, rows, #songs)
        self.tape_page, self.case_first = side, first
        local what = ({ own = _("made on this Kindle"), favs = _("the songs you hearted"), plex = _("a Plex playlist, in your order here") })[tape.kind] or ""
        local band = Paint:new{ w = list_w + 2 * pad, h = band_h, paint = function(bb, x, y, w)
            bb:paintRect(x, y, w, band_h, Blitbuffer.gray(0.85))
            bb:paintRect(x + S(12), y + S(12), S(5), band_h - S(24), WHITE)
            local tx, tw = x + S(28), w - S(40)
            local nh = select(2, draw(bb, (tape.name or "?"):upper(), face(19, true), tx, y + S(8), tw, WHITE, true))
            local lh = select(2, draw(bb, Mix().lengthText(songs) .. (sides > 1 and ("  ·  " .. T(_("side %1"), CDScreen.sideName(side))) or ""), mono(12),
                tx, y + S(8) + nh + S(2), tw, WHITE))
            draw(bb, what, serif(13), tx, y + S(8) + nh + S(2) + lh + S(1), tw, WHITE)
        end }
        local lines = {}
        local cur_p = self:player()
        local cur = cur_p and cur_p.c and cur_p.c.kind == "mixtape" and cur_p.c.key == tape.id and cur_p:track() or nil
        for n = first, math.min(#songs, first + rows - 1) do
            local t = songs[n]
            local is_cur = cur ~= nil and cur.src == t.src and cur.ref_key == t.ref_key
            lines[#lines + 1] = { text = n .. ".  " .. (t.title or "?") .. (t.artist and ("  –  " .. t.artist) or ""), hand = 20,
                right = fmtTime(t.duration), current = is_cur and not self.tape_edit,
                selected = (self.tape_edit and self.tape_pick == n) or (not self.tape_edit and self:isPicked(n)),
                press = self.tape_edit and _("picked") or _("Press plays"), index = n,
                callback = function()
                    if self.tape_edit then self.tape_pick = n else self:playTape(n) end
                    self:refresh()
                end }
        end
        if #songs == 0 then
            lines[1] = { text = tape.kind == "own" and _("Empty. Put songs on it with + Mixtape on the Playing page.") or _("None of its songs are on this Kindle."), dim = true }
        end
        add(FrameContainer:new{ padding = 0, bordersize = S(2), background = WHITE,
            VerticalGroup:new{ align = "left", band,
                FrameContainer:new{ padding = 0, padding_left = pad, padding_right = pad, bordersize = 0, self:case(list_w, lines) } } })
        gap(10)
        if self.tape_edit then
            -- (Favourites keep the order they were hearted in: only Take off)
            local keys = {}
            if tape.kind ~= "favs" then
                keys[#keys + 1] = { label = _("▲ Up"), callback = function() self:moveSong(-1) end }
                keys[#keys + 1] = { label = _("Down ▼"), callback = function() self:moveSong(1) end }
            end
            keys[#keys + 1] = { label = _("Take off"), callback = function() self:moveSong(nil) end }
            keys[#keys + 1] = { label = _("Done"), dark = true, callback = function() self.tape_edit, self.tape_pick = nil, nil; self:refresh() end }
            add(self:keyRow(inner, keys))
        else
            add(self:keyRow(inner, {
                { label = _("Play"), icon = "play", dark = true, callback = function() self:playTape(first) end },
                { label = sides > 1 and T(_("Side %1"), CDScreen.sideName(side % sides + 1)) or _("One side"),
                    callback = function() self:flipTape() end },
                { label = _("Order"), callback = function()
                    if #songs > 0 then self.tape_edit, self.tape_pick = true, first end
                    self:refresh()
                end },
                { label = _("More"), callback = function() self:tapeMore() end },
            }))
        end
    end
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if h then add(h); gap(6) end
    if mini then add(mini); gap(8) end
    return body
end

function CDScreen:stepTape(dir)
    local tapes = self:tapes()
    self.tape_at = CDScreen.around(self.tape_at or 1, dir, #tapes)
    self.tape_songs, self.tape_page, self.tape_sel, self.tape_edit, self.tape_pick = nil, 1, nil, nil, nil
    self:refresh()
    return true
end

--- The card's next side (round).
function CDScreen:flipTape()
    local songs = select(3, self:tapes())
    local rows = self.rows or 6
    local sides = math.max(1, math.ceil(#songs / rows))
    self.tape_page = (self.tape_page or 1) % sides + 1
    self.tape_sel = nil
    self:refresh()
    return true
end

--- Play the mixtape showing from its song `n`.
function CDScreen:playTape(n)
    local tape = select(2, self:tapes())
    if not tape then return true end
    if tape.kind == "plex" then
        -- (a Plex playlist plays as itself, so Recently played and its own page know it)
        Music().play(self.plugin, tape.c, n or 1, false)
    else
        Mix().play(self.plugin, tape, n or 1, self:collection())
    end
    self.tape_sel = nil
    self:refresh()
    return true
end

--- Order: the song picked up or down one place, or off the mixtape (dir nil).
function CDScreen:moveSong(dir)
    local tape, songs = select(2, self:tapes())
    local from = self.tape_pick
    if not (tape and from and songs[from]) then return true end
    local to = dir and (from + dir) or nil
    if dir and not songs[to] then return true end
    if Mix().move(self.plugin, tape, from, to, self:collection()) then
        self.tape_songs = nil
        if tape.kind == "plex" then self.coll = nil; self.tps = nil end
        if tape.kind == "favs" then self.tps = nil end
        self.sts = nil
        self.tape_pick = to or math.max(1, math.min(#songs - 1, from))
        Log.info("music mixtape: a song", dir and "moved" or "taken off")
    end
    self:refresh()
    return true
end

--- Ask for a name and make a mixtape; `then_add`: a song to put on it.
function CDScreen:newTape(then_add)
    local InputDialog = require("ui/widget/inputdialog")
    local d
    d = InputDialog:new{ title = _("New mixtape"), input_hint = _("Its name"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Make it"), is_enter_default = true, callback = function()
                local name = d:getInputText()
                UIManager:close(d)
                local id = Mix().create(self.plugin, name)
                if then_add then Mix().add(self.plugin, id, then_add) end
                self:forget()
                local tapes = self:tapes()
                for i, m in ipairs(tapes) do if m.id == id then self.tape_at = i end end
                self.tape_songs = nil
                Log.info("music mixtape: one made")
                self:refresh()
            end },
        } } }
    UIManager:show(d)
    d:onShowKeyboard()
    return true
end

--- More: a station of it, a new mixtape, its name, deleting it.
function CDScreen:tapeMore()
    local tape = select(2, self:tapes())
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local function close() UIManager:close(d) end
    local buttons = {}
    if tape and tape.kind ~= "favs" then
        buttons[#buttons + 1] = { { text = _("Make it a station"), callback = function()
            close()
            self.sts, self.station_at = nil, nil
            local stations = self:stations()
            for i, s in ipairs(stations) do if s.id == "tape:" .. tape.id then self.station_at = i end end
            self:setMode("radio")
        end } }
    end
    buttons[#buttons + 1] = { { text = _("New mixtape"), callback = function() close(); self:newTape() end } }
    if tape and tape.kind == "own" then
        buttons[#buttons + 1] = { { text = _("Rename"), callback = function()
            close()
            local InputDialog = require("ui/widget/inputdialog")
            local r
            r = InputDialog:new{ title = _("Rename the mixtape"), input = tape.name,
                buttons = { {
                    { text = _("Cancel"), id = "close", callback = function() UIManager:close(r) end },
                    { text = _("Rename"), is_enter_default = true, callback = function()
                        local name = r:getInputText()
                        UIManager:close(r)
                        Mix().rename(self.plugin, tape.id, name)
                        self:forget()
                        self:refresh()
                    end },
                } } }
            UIManager:show(r)
            r:onShowKeyboard()
        end } }
        buttons[#buttons + 1] = { { text = _("Delete this mixtape"), callback = function()
            close()
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = T(_("Delete the mixtape “%1”? Its songs stay on the Kindle."), tape.name or ""),
                ok_text = _("Delete"),
                ok_callback = function()
                    Mix().delete(self.plugin, tape.id)
                    self:forget()
                    self.tape_at = 1
                    self:refresh()
                end })
        end } }
    end
    buttons[#buttons + 1] = { { text = _("Close"), id = "close", callback = close } }
    d = ButtonDialog:new{ title = tape and tape.name or _("Mixtapes"), buttons = buttons }
    UIManager:show(d)
    return true
end

--- + Mixtape: put the song playing on one of your mixtapes (or a new one).
function CDScreen:onAddToTape()
    local p = self:player()
    local ref = p and Mix().ref(p.c, p:track())
    if not ref then return true end
    local ButtonDialog = require("ui/widget/buttondialog")
    local InfoMessage = require("ui/widget/infomessage")
    local d
    local buttons = {}
    for _i, m in ipairs(Mix().tapes(self.plugin, self:collection())) do
        if m.kind == "own" then
            buttons[#buttons + 1] = { { text = m.name, callback = function()
                UIManager:close(d)
                local added = Mix().add(self.plugin, m.id, ref)
                self:forget()
                UIManager:show(InfoMessage:new{ text = added and T(_("On “%1”."), m.name) or T(_("It's already on “%1”."), m.name), timeout = 2 })
            end } }
        end
    end
    buttons[#buttons + 1] = { { text = _("New mixtape…"), callback = function() UIManager:close(d); self:newTape(ref) end } }
    buttons[#buttons + 1] = { { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end } }
    d = ButtonDialog:new{ title = T(_("Put “%1” on a mixtape"), (p:track() or {}).title or "?"), buttons = buttons }
    UIManager:show(d)
    return true
end

--- The heart: the song playing (or on air on the Radio page) a favourite, or not any more.
function CDScreen:onHeart()
    local p = self:player()
    local song, c = p and p:track(), p and p.c
    if self.mode == "radio" then
        local st = select(2, self:stations())
        if st then song, c = (self:onAir(st)), nil end
    end
    local ref = song and Mix().ref(c, song)
    if not ref then return true end
    Mix().toggleFav(self.plugin, ref)
    self:forget()
    self:refresh()
    return true
end

---------------------------------------------------------------- Playing

--- The art: the song in big letters at the left; the cover as a disc running off the right edge (a tap:
--- play / pause); a wheel at the left edge (its top half 10 s back, its bottom half 10 s on).
function CDScreen:art(inner, h, p, margin)
    local t = p:track() or {}
    local full = inner + 2 * margin
    local R = math.max(S(60), math.min(math.floor((h - S(8)) / 2), math.floor(full * 0.42)))
    local dcx, dcy = full - math.floor(R * 0.62), h - R - S(4)
    local wr = S(64)
    local wheel = h >= S(250) and not p.waiting
    local wy = h - wr - S(16)
    local text_w = math.max(S(120), dcx - R - margin + math.floor(R * 0.3))
    local side = 2 * R
    return Paint:new{ w = inner, h = h,
        paint = function(bb, x0, y)
            local x = x0 - margin
            -- the disc
            local cx, cy = x + dcx, y + dcy
            local img = self:coverAt(CDScreen.coverDir(p), side)
            bb:paintCircle(cx, cy, R, Blitbuffer.gray(0.85))
            if img then
                local limit = x + full
                for row = -R, R - 1 do
                    local half = math.floor(math.sqrt(math.max(0, R * R - (row + 0.5) ^ 2)))
                    local vis = math.min(2 * half, limit - (cx - half))
                    if half > 0 and vis > 0 then bb:blitFrom(img, cx - half, cy + row, R - half, row + R, vis, 1) end
                end
            else
                for r = R - S(8), math.floor(R * 0.45), -S(7) do bb:paintCircle(cx, cy, r, Blitbuffer.gray(0.6), 1) end
                bb:paintCircle(cx, cy, math.floor(R * 0.4), Blitbuffer.gray(0.35))
            end
            bb:paintCircle(cx, cy, R, BLACK, math.max(2, S(3)))
            bb:paintCircle(cx, cy, S(15), WHITE)
            bb:paintCircle(cx, cy, S(15), BLACK, math.max(2, S(2)))
            -- the song
            local tb = require("ui/widget/textboxwidget"):new{ text = t.title or "?", face = serif(24), width = text_w, height_adjust = true,
                height = S(104), height_overflow_show_ellipsis = true }
            tb:paintTo(bb, x + margin, y)
            local ty = y + tb:getSize().h + S(4)
            tb:free()
            local by = t.artist or p.c.artist
            if by and by ~= "" then ty = ty + select(2, draw(bb, by, face(16, true), x + margin, ty, text_w, nil, true)) end
            local album = t.album or (p.c.kind ~= "radio" and p.c.title) or nil
            if album and album ~= "" then ty = ty + select(2, draw(bb, album, face(14), x + margin, ty, text_w, GREY)) end
            local ext = tostring(t.file or ""):match("%.(%w+)$")
            if ext then
                local label = ({ mp3 = "MP3", m4a = "AAC", aac = "AAC" })[ext:lower()] or ext:upper()
                local lw, lh = draw(bb, label, mono(11), x + margin + S(6), ty + S(8), text_w, nil)
                bb:paintBorder(x + margin, ty + S(5), lw + S(12), lh + S(6), math.max(1, S(1)), GREY, S(4))
            end
            -- the wheel
            if wheel then
                local wx, wcy = x, y + wy
                bb:paintCircle(wx, wcy, wr, BLACK, math.max(2, S(2)))
                for a = -75, 75, 15 do
                    local rad = math.rad(a)
                    bb:paintCircle(wx + math.floor(math.cos(rad) * (wr + S(12))), wcy + math.floor(math.sin(rad) * (wr + S(12))), math.max(2, S(3)), Blitbuffer.gray(0.6))
                end
                bb:paintRect(wx, wcy, wr - S(4), math.max(1, S(1)), Blitbuffer.gray(0.6))
                draw(bb, _("−10 s"), face(12, true), wx + S(8), wcy - S(26), wr - S(12), nil, true)
                draw(bb, _("+10 s"), face(12, true), wx + S(8), wcy + S(8), wr - S(12), nil, true)
            end
        end,
        tap = function(tx, ty)
            local ax = tx + margin -- (from the screen's left edge)
            if wheel and ax <= wr + S(20) and math.abs(ty - wy) <= wr + S(8) then
                self:queueSeek(ty < wy and -CDScreen.SEEK_MS or CDScreen.SEEK_MS)
                return true
            end
            if (ax - dcx) ^ 2 + (ty - dcy) ^ 2 <= R * R then self:onToggle() return true end
            return false
        end }
end

--- Playing: the art (or the queue in its place), the keys, the strip, the transport.
function CDScreen:nowBody(inner, avail, p, margin)
    local SZ = CDScreen.SIZE
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    if not p then
        add(self:heading(inner, _("Playing")))
        gap(40)
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(40) }, text(_("Nothing playing."), 20, false, inner, nil, serif(20)) })
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(30) }, text(_("Play an album from the Collection, a mixtape, or tune the radio."), 14, false, inner, GREY) })
        gap(16)
        add(CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(SZ.key) },
            self:key{ w = S(220), label = _("Collection"), letter = "C", dark = true, callback = function() self:setMode("library") end } })
        return body
    end
    local t = p:track() or {}
    local dur = tonumber(t.duration) or 0
    local live = self:liveView(p)
    local st = p.c.kind == "radio" and p.c.station or nil
    local where = st and T(_("Radio %1 · %2"), Mix().freqText(st.freq), st.name or "")
        or T(_("Song %1 of %2 · volume %3"), p.at, #p.order, Engine().volume())
    local up_w = S(Touch.keys() and 150 or 124)
    add(HorizontalGroup:new{ align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = inner - up_w, h = S(SZ.key) }, text(where, 14, false, inner - up_w - S(8), GREY) },
        self:key{ w = up_w, label = self.queue_open and _("The disc") or _("Up next"), letter = "U", down = self.queue_open,
            callback = function() self:onUpNext() end } })
    gap(8)
    -- what's under the art: the keys, the strip, the transport
    local rep_mode = p["repeat"] or "off"
    local fav = Mix().isFav(self.plugin, Mix().ref(p.c, t))
    local modes = self:keyRow(inner, {
        { label = p.shuffle and _("Shuffle on") or _("Shuffle"), letter = "A", down = p.shuffle, font_size = 13, callback = function() self:onShuffle() end },
        { label = ({ off = _("Repeat"), all = _("Repeat all"), one = _("Repeat one") })[rep_mode] or _("Repeat"), letter = "S",
            down = rep_mode ~= "off", font_size = 13, callback = function() self:onRepeat() end },
        { label = _("+ Mixtape"), letter = "M", font_size = 13, callback = function() self:onAddToTape() end },
        { icon = fav and "heart_on" or "heart", letter = "H", callback = function() self:onHeart() end },
    })
    local tw = S(52)
    local function seekRow(v)
        return HorizontalGroup:new{ align = "center",
            CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(SZ.seek) }, text(v.text, 13, false, tw, nil, mono(13)) },
            HorizontalSpan:new{ width = S(8) },
            SeekBar:new{ w = inner - 2 * tw - 2 * S(8), h = S(SZ.seek), frac = dur > 0 and v.pos / dur or 0, screen = self },
            HorizontalSpan:new{ width = S(8) },
            CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(SZ.seek) }, text(fmtTime(dur), 13, false, tw, nil, mono(13)) },
        }
    end
    local spot = Spot:new{ seekRow(live) }
    self.live = { key = live.key, text = live.text, spot = spot, make = seekRow }
    local th, kg = S(SZ.transport), S(10)
    local vol_w = Touch.keys() and 0 or S(56)
    local side_w = math.floor((inner - 2 * vol_w - (vol_w > 0 and 4 or 2) * kg) * 0.29)
    local mid_w = inner - 2 * vol_w - (vol_w > 0 and 4 or 2) * kg - 2 * side_w
    local transport = HorizontalGroup:new{ align = "center" }
    if vol_w > 0 then
        transport[#transport + 1] = self:key{ w = vol_w, h = th, label = "\u{2212}", font_size = 22, callback = function() self:stepVolume(-1) end }
        transport[#transport + 1] = HorizontalSpan:new{ width = kg }
    end
    transport[#transport + 1] = self:key{ w = side_w, h = th, icon = "prev", letter = "Q", callback = function() self:onPrev() end }
    transport[#transport + 1] = HorizontalSpan:new{ width = kg }
    transport[#transport + 1] = self:key{ w = mid_w, h = th, icon = p.playing and "pause" or "play", label = p.playing and _("Pause") or _("Play"),
        letter = "W", dark = true, font_size = 18, callback = function() self:onToggle() end }
    transport[#transport + 1] = HorizontalSpan:new{ width = kg }
    transport[#transport + 1] = self:key{ w = side_w, h = th, icon = "next", letter = "E", callback = function() self:onNext() end }
    if vol_w > 0 then
        transport[#transport + 1] = HorizontalSpan:new{ width = kg }
        transport[#transport + 1] = self:key{ w = vol_w, h = th, label = "+", font_size = 22, callback = function() self:stepVolume(1) end }
    end
    local h = hint(self.queue_open and _("▲ ▼ choose a song  ·  Press plays it  ·  ◀ ▶ pages  ·  D stop  ·  Back: close (the music keeps playing)")
        or _("◀ ▶ 10 s back / ahead  ·  Press: play / pause  ·  D stop  ·  volume: the volume keys  ·  Back: close (the music keeps playing)"), inner)
    local under = S(8) + modes:getSize().h + S(4) + spot:getSize().h + S(4) + th + (h and (S(6) + h:getSize().h) or 0) + S(10)
    local room = avail - body:getSize().h - under
    body:resetLayout()
    if self.queue_open then
        -- the queue in the disc's place: tap a song to play it
        local rows = CDScreen.rowsFor(room - S(SZ.pager) - S(8), S(SZ.row), 0, 2)
        self.rows = rows
        local first = CDScreen.pageOf(self.picked or p.at, rows, #p.order)
        self.case_first = first
        local lines = {}
        for n = first, math.min(#p.order, first + rows - 1) do
            local tr = p.c.tracks[p.order[n]] or {}
            local cur = n == p.at
            lines[#lines + 1] = { text = string.format("%02d  ", n) .. (tr.title or "?"),
                right = fmtTime(tr.duration), current = cur, selected = self:isPicked(n), press = _("Press plays"), index = n,
                callback = function()
                    local pl = self:player()
                    if pl then pl:jump(n) end
                    self.picked = nil
                    self:refresh()
                end }
        end
        local list = self:case(inner, lines)
        add(list)
        local used = list:getSize().h
        gap(8)
        add(self:pager(inner, T(_("songs %1–%2 of %3"), first, math.min(#p.order, first + rows - 1), #p.order)))
        local spare = room - used - S(8) - S(SZ.pager)
        if spare > 0 then add(VerticalSpan:new{ width = spare }) end
    else
        add(self:art(inner, math.max(S(140), room), p, margin))
    end
    gap(8)
    add(modes)
    gap(4)
    add(spot)
    gap(4)
    add(transport)
    if h then gap(6); add(h) end
    return body
end

--- Up next: the queue in the disc's place, or the disc back.
function CDScreen:onUpNext()
    if self.mode ~= "now" then self.mode = "now" end
    self.queue_open = not self.queue_open or nil
    self.picked = nil
    self:refresh()
    return true
end

---------------------------------------------------------------- Browse: the Music tab's lists

--- Is this list a wall of covers? (Albums and playlists: most of its lines are.)
function CDScreen.isWall(items)
    local n, music = 0, 0
    for _i, it in ipairs(items or {}) do
        n = n + 1
        local m = it.gz_music
        if type(m) == "table" and (m.type == "album" or m.type == "playlist") then music = music + 1 end
    end
    return music > 0 and music * 2 >= n
end

--- One cover of the wall: the album's or playlist's picture (its name on grey until it's here), its
--- name and who by under it; the one the 5-way is on in a heavy line.
function CDScreen:wallCell(it, side, caption, selected, callback)
    local m = type(it.gz_music) == "table" and it.gz_music or nil
    local img = m and require("gzreader_musiccovers").image(self.plugin, m, side - S(4), side - S(4))
    local face_w
    if img then
        local ImageWidget = require("ui/widget/imagewidget")
        face_w = CenterContainer:new{ dimen = Geom:new{ w = side - S(4), h = side - S(4) }, ImageWidget:new{ image = img, image_disposable = false } }
    else
        face_w = CenterContainer:new{ dimen = Geom:new{ w = side - S(4), h = side - S(4) },
            require("ui/widget/textboxwidget"):new{ text = m and (m.title or "?") or (it.text or ""), face = face(13, true), bold = true,
                width = side - S(20), alignment = "center", bgcolor = Blitbuffer.gray(m and 0.2 or 0.05) } }
    end
    local b = selected and S(4) or S(2)
    local frame = FrameContainer:new{ width = side, height = side, padding = S(2) - (b - S(2)), bordersize = b, margin = 0,
        background = Blitbuffer.gray((m and not img) and 0.2 or 0.05), face_w }
    local cell = Tap:new{ w = side, h = side + caption, callback = callback }
    cell[1] = VerticalGroup:new{ align = "left",
        frame,
        VerticalSpan:new{ width = S(4) },
        text(m and (m.title or "?") or "", 14, true, side),
        text(m and (m.artist or (m.count and T(_("%1 tracks"), m.count)) or "") or "", 12, false, side, GREY),
    }
    return cell
end

--- Browse: Back and where you are, then the list (albums and playlists as a wall of covers); at the
--- first list on a touch Kindle, Search above it and the Plex account below.
function CDScreen:libraryBody(inner, avail, p)
    local SZ = CDScreen.SIZE
    local nav = self.nav
    local items = nav.item_table
    local depth = #nav.item_table_stack
    local touch = Touch.on()
    local body = VerticalGroup:new{ align = "left" }
    local parts = {}
    local function part(w) parts[#parts + 1] = w end
    local mini = p and Spot:new{ self:miniBar(inner, p) } or nil
    if mini then self:liveMini(mini, inner, p) end
    local prev = nav.item_table_stack[#nav.item_table_stack]
    local where = depth == 0 and _("Browse") or (depth == 1 and (nav.title or "")
        or T("… › %1 › %2", prev and prev.title or "", nav.title or ""))
    local bw = S(Touch.keys() and 110 or 84)
    part(HorizontalGroup:new{ align = "center",
        self:key{ w = bw, icon = "left", label = Touch.keys() and _("Back") or nil, callback = function() self:onClose() end },
        HorizontalSpan:new{ width = S(12) },
        LeftContainer:new{ dimen = Geom:new{ w = inner - bw - S(12), h = S(SZ.key) }, text(where, 24, false, inner - bw - S(12), nil, serif(24)) },
    })
    if depth == 0 and touch and items.gz_search then
        -- the search field: a tap asks for the words
        local f = Tap:new{ w = inner, h = S(SZ.key), callback = items.gz_search }
        f[1] = FrameContainer:new{ width = inner, height = S(SZ.key), padding = 0, padding_left = S(18), bordersize = S(2), radius = math.floor(S(SZ.key) / 2),
            background = WHITE,
            LeftContainer:new{ dimen = Geom:new{ w = inner - S(22), h = S(SZ.key) - S(4) },
                text(_("Search artists, albums, tracks…"), 16, false, inner - S(40), GREY) } }
        part(f)
    end
    local after = {}
    if depth == 0 and touch and items.gz_account then
        after[#after + 1] = self:key{ w = inner, label = items.gz_account.text, font_size = 14, callback = items.gz_account.callback }
    end
    local h = hint(_("▲ ▼ choose  ·  Press opens  ·  ◀ ▶ pages  ·  Back: up a level"), inner)
    local fixed = mini and (mini:getSize().h + S(8) + S(10)) or 0
    for _i, w in ipairs(parts) do fixed = fixed + w:getSize().h + S(10) end
    for _i, w in ipairs(after) do fixed = fixed + w:getSize().h + S(10) end
    if h then fixed = fixed + S(6) + h:getSize().h end
    local used = 0
    local function put(w) body[#body + 1] = w; used = used + w:getSize().h end
    local function space(px) body[#body + 1] = VerticalSpan:new{ width = px }; used = used + px end
    for _i, w in ipairs(parts) do put(w); space(S(10)) end
    if CDScreen.isWall(items) then
        -- albums and playlists as a wall of covers
        local wgap, caption = S(14), S(44)
        local cols, wrows, side = CDScreen.wallFor(inner, avail - fixed - S(SZ.pager) - S(10), wgap, caption, S(700))
        local per = cols * wrows
        self.rows = per
        self.case_taps = {} -- (the 5-way's outline moves: the wall is drawn again)
        local sel = math.max(1, math.min(self.sel or 1, #items))
        local first, page, pages = CDScreen.pageOf(sel, per, #items)
        self.case_first = first
        local wall = VerticalGroup:new{ align = "left" }
        local shown = {}
        local row
        for i = first, math.min(#items, first + per - 1) do
            if (i - first) % cols == 0 then
                if row then wall[#wall + 1] = VerticalSpan:new{ width = wgap } end
                row = HorizontalGroup:new{ align = "top" }
                wall[#wall + 1] = row
            else
                row[#row + 1] = HorizontalSpan:new{ width = wgap }
            end
            row[#row + 1] = self:wallCell(items[i], side, caption, self:isPicked(i), function() self:selectLine(i) end)
            if type(items[i].gz_music) == "table" then shown[#shown + 1] = items[i].gz_music end
        end
        local wall_h = wrows * (side + caption) + (wrows - 1) * wgap
        put(LeftContainer:new{ dimen = Geom:new{ w = inner, h = wall:getSize().h }, wall })
        space(math.max(0, wall_h - wall:getSize().h) + S(10))
        put(self:pager(inner, pages > 1 and T(_("%1 of %2"), page, pages) or T(_("%1 in all"), #items)))
        -- the covers not here yet: fetched, then the wall drawn again
        local items_then = items
        pcall(function()
            require("gzreader_musiccovers").fetch(self.plugin, shown, function(got)
                if got > 0 and not self.closed and self.mode == "library" and self.nav and self.nav.item_table == items_then then self:refresh() end
            end)
        end)
    else
        -- the pages: when they're needed, or inside a list (where you'd look for them)
        local rows = CDScreen.rowsFor(avail - fixed, S(SZ.row), 0)
        local needs_pager = depth > 0 or #items > rows
        if needs_pager then rows = CDScreen.rowsFor(avail - fixed - S(SZ.pager) - S(10), S(SZ.row), 0) end
        self.rows = rows
        local sel = math.max(1, math.min(self.sel or 1, #items))
        local first, page, pages = CDScreen.pageOf(sel, rows, #items)
        self.case_first = first
        local lines = {}
        for i = first, math.min(#items, first + rows - 1) do
            local it = items[i]
            lines[#lines + 1] = { text = it.text or (it.text_func and it.text_func()) or "", right = it.mandatory, bold = it.bold,
                dim = it.select_enabled == false, selected = self:isPicked(i), press = it.callback and _("Press opens") or nil, index = i,
                callback = function() self:selectLine(i) end }
        end
        put(self:case(inner, lines))
        if needs_pager then
            space(S(10))
            put(self:pager(inner, pages > 1 and T(_("%1–%2 of %3 · page %4 of %5"), first, math.min(#items, first + rows - 1), #items, page, pages)
                or T(_("%1 in all"), #items)))
        end
    end
    for _i, w in ipairs(after) do space(S(10)); put(w) end
    local foot = (mini and (mini:getSize().h + S(8)) or 0) + (h and (h:getSize().h + S(6)) or 0)
    local left = avail - used - foot
    if left > 0 then body[#body + 1] = VerticalSpan:new{ width = left } end
    if h then body[#body + 1] = h; body[#body + 1] = VerticalSpan:new{ width = S(6) } end
    if mini then body[#body + 1] = mini; body[#body + 1] = VerticalSpan:new{ width = S(8) } end
    return body
end

function CDScreen:build()
    local sw, sh = self.dimen.w, self.dimen.h
    local margin = S(CDScreen.SIZE.margin)
    local inner = sw - 2 * margin
    local p = self:player()
    if self.mode == "library" then self:ensureLibrary() end
    -- (what can be drawn again on its own: the time, the lines of a list)
    self.live, self.case_taps, self.case_first, self.case_mode = nil, {}, nil, self.mode
    local top = CDScreen.topRoom(Device:isTouchDevice(), S(1000) / 1000)
    local tabs = self:tabBar(sw)
    local avail = sh - top - tabs:getSize().h
    local body
    if self.mode == "library" and self.browse then body = self:libraryBody(inner, avail, p)
    elseif self.mode == "library" then body = self:collectionBody(inner, avail, p)
    elseif self.mode == "radio" then body = self:radioBody(inner, avail, p)
    elseif self.mode == "tapes" then body = self:tapesBody(inner, avail, p)
    else body = self:nowBody(inner, avail, p, margin) end
    -- (the pages' names stay at the foot whatever the page holds)
    local spare = math.max(0, avail - body:getSize().h)
    -- (✕ in the corner on touch Kindles: close, the music plays on)
    self[1] = CDScreen.withCorner(FrameContainer:new{ background = WHITE, bordersize = 0, padding = 0, width = sw, height = sh,
        VerticalGroup:new{ align = "left",
            VerticalSpan:new{ width = top },
            FrameContainer:new{ bordersize = 0, padding = 0, padding_left = margin, background = WHITE, body },
            VerticalSpan:new{ width = spare },
            tabs,
        } }, sw, margin, function() self:onClose(true) end)
    self:schedule()
end

---------------------------------------------------------------- doing

--- The time on the display: every 30 s (each redraw costs battery).
function CDScreen:schedule()
    if self.tick then UIManager:unschedule(self.tick) end
    self.tick = function()
        self.tick = nil
        local p = self:player()
        if p and p.playing and not self.closed then self:refreshTime() end
    end
    UIManager:scheduleIn(30, self.tick)
end

--- The strip on the other pages (in `spot`): its time drawn again on its own.
function CDScreen:liveMini(spot, inner, p)
    local v = self:liveView(p)
    self.live = { key = v.key, text = v.text, spot = spot, make = function() return self:miniBar(inner, p) end }
end

--- Every 30 s while it plays: only the time (Playing's with its strip, or
--- the strip on the other pages) is drawn again, where it is; it built and
--- refreshed the whole screen. The whole screen still when more than the
--- time changed.
function CDScreen:refreshTime()
    local p = self:player()
    local live = p and self.live
    local v = live and self:liveView(p)
    local region = live and live.spot.dimen
    if not (v and region and region.x and v.key == live.key) then
        self:build(); UIManager:setDirty(self, require("gzreader_touch").liveRefresh()) -- (build schedules the next one)
        return
    end
    if v.text ~= live.text then
        local row = live.make(v)
        local was, now_size = live.spot[1]:getSize(), row:getSize()
        if was.w ~= now_size.w or was.h ~= now_size.h then
            self:build(); UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
            return
        end
        live.spot[1] = row
        live.text = v.text
        UIManager:setDirty(self, require("gzreader_touch").liveRefresh(), region)
        if not live.logged then
            live.logged = true
            Log.info("music player: the time redrawn on its own,", region.w, "x", region.h, "px (not the whole screen)")
        end
    end
    self:schedule()
end

--- Which list the 5-way's outline is in: "browse" (the Music tab's lists), "queue" (Up next), "tape"
--- (a mixtape's songs), or nil (a page without a list).
function CDScreen:listKind()
    if self.mode == "library" then return self.browse and "browse" or nil end
    if self.mode == "tapes" then return "tape" end
    if self.mode == "now" and self.queue_open then return "queue" end
    return nil
end

--- Whether line `i` of the list shown has the 5-way's outline (a Kindle
--- with keys): the list's line chosen, the queue's song picked (not the
--- one playing, which is black), the mixtape's song picked.
function CDScreen:isPicked(i)
    if not Device:hasDPad() then return false end
    local kind = self:listKind()
    if kind == "browse" then
        return i == math.max(1, math.min(self.sel or 1, #self.nav.item_table))
    end
    if kind == "tape" then return self.tape_sel == i end
    local p = self:player()
    return kind == "queue" and p ~= nil and self.picked == i and i ~= p.at
end

--- The first line of the page holding the line chosen.
function CDScreen:pageFirst()
    local rows = self.rows
    if not rows then return nil end
    local kind = self:listKind()
    if kind == "browse" and self.nav then
        local n = #self.nav.item_table
        return (CDScreen.pageOf(math.max(1, math.min(self.sel or 1, n)), rows, n))
    end
    if kind == "tape" then
        return (CDScreen.pageOf(self.tape_sel or ((self.tape_page or 1) - 1) * rows + 1, rows, #(self.tape_songs or {})))
    end
    local p = self:player()
    return p and (CDScreen.pageOf(self.picked or p.at, rows, #p.order)) or nil
end

--- ▲ ▼ moved the outline: on the same page only the lines whose outline
--- came or went are drawn again (it rebuilt and redrew the whole screen at
--- each press); onto another page, the whole screen.
function CDScreen:moveSelection()
    local taps = self.case_taps
    if not (taps and next(taps) and self.case_mode == self.mode and self.case_first and self:pageFirst() == self.case_first) then
        return self:refresh()
    end
    local redrawn = 0
    for i, c in pairs(taps) do
        local sel = self:isPicked(i)
        if sel ~= (c.l.selected and true or false) then
            local d = c.tap.dimen
            if not (d and d.x) then return self:refresh() end
            c.l.selected = sel
            c.tap[1] = self:caseLine(c.l, c.w)
            UIManager:setDirty(self, "ui", d)
            redrawn = redrawn + 1
        end
    end
    if not self.logged_move then
        self.logged_move = true
        Log.info("music player: the 5-way's outline moved,", redrawn, "lines redrawn (not the whole screen)")
    end
end

function CDScreen:refresh()
    if self.closed then return end
    self:build()
    UIManager:setDirty(self, "ui")
end

local function act(self, fn)
    local p = self:player()
    if p then fn(p) end
    self:refresh()
    return true
end
function CDScreen:onPrev() return act(self, function(p) p:step(-1) end) end
function CDScreen:onNext() return act(self, function(p) p:step(1) end) end
function CDScreen:onToggle() return act(self, function(p) p:toggle() end) end
--- A: shuffle what plays; on the Collection, everything on the Kindle shuffled.
function CDScreen:onShuffle()
    if self.mode == "library" and not self.browse then
        if Music().shuffleAll(self.plugin) then self.mode = "now" end
        self:refresh()
        return true
    end
    return act(self, function(p) p:setShuffle(not p.shuffle) end)
end
--- S: repeat; on the Collection, the next way of sorting it.
function CDScreen:onRepeat()
    if self.mode == "library" and not self.browse then
        local store = self.plugin.store
        local front = self:collection()[self.at or 1]
        store.music_sort = Mix().nextSort(store.music_sort or "added")
        pcall(self.plugin.save, self.plugin)
        self.coll = nil
        -- (the album at the front stays at the front)
        for i, c in ipairs(self:collection()) do if front and c.dir == front.dir then self.at = i end end
        self:refresh()
        return true
    end
    return act(self, function(p)
        if p.c and p.c.kind == "radio" then return end -- (a station never ends)
        p:cycleRepeat()
    end)
end
--- D: stop; on the Collection, the album of the day to the front.
function CDScreen:onStop()
    if self.mode == "library" and not self.browse then
        local n = #self:collection()
        if n > 0 then self.at = Mix().ofTheDay(n) end
        self:refresh()
        return true
    end
    return act(self, function(p) p:stop() end)
end
function CDScreen:onTabNow() return self:setMode("now") end
function CDScreen:onTabRadio() return self:setMode("radio") end
function CDScreen:onTabTapes() return self:setMode("tapes") end
function CDScreen:onTabLibrary()
    self.browse, self.from_stack = false, nil
    return self:setMode("library")
end
--- F: Browse (the Music tab's lists) from the Collection and back; from another page, the Collection.
function CDScreen:onLibrary()
    if self.mode ~= "library" then return self:onTabLibrary() end
    self:ensureLibrary()
    self.browse = not self.browse
    self.from_stack = nil
    if self.browse then
        -- (from its first list each time)
        while #self.nav.item_table_stack > 0 do
            self.nav.item_table = table.remove(self.nav.item_table_stack)
        end
        self.nav.depth, self.nav.sels, self.nav.title, self.sel = 0, {}, _("Music"), 1
        self.nav.item_table = self.tab:playerRootItems(not Touch.on())
    else
        self.coll = nil
    end
    self:refresh()
    return true
end

--- A tap on the progress strip: that point of the track.
function CDScreen:seekToFrac(frac)
    local p = self:player()
    local t = p and p:track()
    local dur = t and tonumber(t.duration) or 0
    if not p or p.waiting or dur <= 0 then return end
    p:seekTo(math.floor(math.max(0, math.min(1, frac)) * dur))
    self:refresh()
end

--- ◀ ▶ on Playing (and the wheel's halves): 10 s back or ahead. Presses
--- close together are added up and the player started once, where they end
--- (each start costs a Kindle 3 a second or two).
function CDScreen:queueSeek(delta)
    local p = self:player()
    if not p or p.waiting then return true end
    self.seek_target = math.max(0, (self.seek_target or p:position()) + delta)
    if self.seek_apply then UIManager:unschedule(self.seek_apply) end
    self.seek_apply = function()
        self.seek_apply = nil
        local target = self.seek_target
        self.seek_target = nil
        if target and Music().current == p then p:seekTo(target) end
        self:refresh()
    end
    UIManager:scheduleIn(CDScreen.SEEK_GATHER, self.seek_apply)
    -- (the time shown moves at once)
    if not self.closed then
        self:build()
        UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
    end
    return true
end

function CDScreen:onPrevKey()
    if self.mode == "now" and not self.queue_open then return self:queueSeek(-CDScreen.SEEK_MS) end
    if self.mode == "library" and not self.browse then return self:stepStack(-1) end
    if self.mode == "radio" then return self:tuneBy(-1) end
    if self.mode == "tapes" then return self:stepTape(-1) end
    return self:pageBy(-1)
end
function CDScreen:onNextKey()
    if self.mode == "now" and not self.queue_open then return self:queueSeek(CDScreen.SEEK_MS) end
    if self.mode == "library" and not self.browse then return self:stepStack(1) end
    if self.mode == "radio" then return self:tuneBy(1) end
    if self.mode == "tapes" then return self:stepTape(1) end
    return self:pageBy(1)
end

--- A page up or down the queue or the list shown.
function CDScreen:pageBy(dir)
    local rows = self.rows or 6
    local kind = self:listKind()
    if kind == "queue" then
        local p = self:player()
        if not p then return true end
        local first = CDScreen.pageOf(self.picked or p.at, rows, #p.order)
        self.picked = math.max(1, math.min(#p.order, first + dir * rows))
    elseif kind == "browse" and self.nav then
        local n = #self.nav.item_table
        local first = CDScreen.pageOf(self.sel or 1, rows, n)
        self.sel = math.max(1, math.min(n, first + dir * rows))
    elseif kind == "tape" then
        return self:flipTape()
    end
    self:refresh()
    return true
end

--- The volume, − or + (touch Kindles; the others have their volume keys).
function CDScreen:stepVolume(dir)
    local E = Engine()
    E.setVolume(E.volume() + dir)
    self:refreshVolume()
    return true
end
--- After a volume change (here or the volume keys, gzreader_audioctl): a
--- quick redraw, no flash.
function CDScreen:refreshVolume()
    if self.closed then return end
    self:build()
    UIManager:setDirty(self, require("gzreader_touch").liveRefresh())
end

function CDScreen:onHome()
    return require("gzreader_tabs").goHome(self)
end

--- ▲ ▼: the line before or after in the list shown (`dir` -1 or 1); on a page without a list, as ◀ ▶.
function CDScreen:moveBy(dir)
    local kind = self:listKind()
    if kind == "browse" then
        self.sel = math.max(1, math.min(#self.nav.item_table, (self.sel or 1) + dir))
    elseif kind == "queue" then
        local p = self:player()
        if not p then return true end
        self.picked = math.max(1, math.min(#p.order, (self.picked or p.at) + dir))
    elseif kind == "tape" then
        local n = #(self.tape_songs or {})
        if n == 0 then return true end
        local rows = self.rows or 6
        local at = self.tape_sel or (dir > 0 and ((self.tape_page or 1) - 1) * rows or ((self.tape_page or 1) - 1) * rows + 2)
        self.tape_sel = math.max(1, math.min(n, at + dir))
        if self.tape_edit then self.tape_pick = self.tape_sel end
    else
        if dir < 0 then return self:onPrevKey() end
        return self:onNextKey()
    end
    self:moveSelection()
    return true
end
function CDScreen:onUp() return self:moveBy(-1) end
function CDScreen:onDown() return self:moveBy(1) end

function CDScreen:onPlay()
    local kind = self:listKind()
    if kind == "browse" then
        self:selectLine(self.sel or 1)
        return true
    end
    if kind == "tape" then
        if self.tape_sel and not self.tape_edit then return self:playTape(self.tape_sel) end
        if not self.tape_edit then return self:playTape(((self.tape_page or 1) - 1) * (self.rows or 6) + 1) end
        return true
    end
    if self.mode == "library" then return self:playFront() end
    if self.mode == "radio" then return self:radioToggle() end
    local p = self:player()
    if p and kind == "queue" and self.picked and self.picked ~= p.at then p:jump(self.picked) elseif p then p:toggle() end
    self.picked = nil
    self:refresh()
    return true
end

function CDScreen:onClose(really)
    if not really then
        -- Browse: back up a list first, then back to the stack; Up next: back to the disc; Order: done
        if self.mode == "library" and self.browse then
            if self.nav and #self.nav.item_table_stack > 0 then
                self.nav:onClose()
            else
                self.browse, self.from_stack, self.coll = false, nil, nil
                self:refresh()
            end
            return true
        end
        if self.mode == "now" and self.queue_open then return self:onUpNext() end
        if self.mode == "tapes" and self.tape_edit then
            self.tape_edit, self.tape_pick = nil, nil
            self:refresh()
            return true
        end
    end
    UIManager:close(self, "full")
    return true
end
--- Menu: the quick panel (it was another way to close).
function CDScreen:onPanel() return CDScreen.openPanel(self.plugin, "Menu") end
--- A pull down from the top edge: the quick panel.
function CDScreen:onPlayerSwipe(_arg, ges)
    if CDScreen.pulledDown(ges, self.dimen.h) then return CDScreen.openPanel(self.plugin, "pulled down") end
    return false
end

function CDScreen:onShow() UIManager:setDirty(self, "full") end

--- A music download's progress: its line in the list, kept current; when it's over, what's on the Kindle
--- is counted again.
function CDScreen:onGzMusicDownload(st)
    self.coll = nil
    self:forget()
    if self.mode == "library" and self.browse and self.nav and require("gzreader_musictab").updateProgress(self.nav.item_table, st) then
        self:refresh()
    end
end

function CDScreen:onCloseWidget()
    self.closed = true
    Music().listeners[self.listener_key] = nil
    if self.tab then self.tab.closed = true end
    if CDScreen.instance == self then CDScreen.instance = nil end
    if self.tick then UIManager:unschedule(self.tick); self.tick = nil end
    self:freeCovers()
end

--- The player: what plays (or the collection when nothing does, or with
--- opts.library).
function CDScreen.show(plugin, opts)
    local open = CDScreen.instance
    if open then
        if opts and opts.library then open:onTabLibrary() else open:showNow() end
        return open
    end
    local w = CDScreen:new{ plugin = plugin, library = opts and opts.library or false }
    UIManager:show(w)
    return w
end

return CDScreen
