--[[--
The drawing screen (touch Kindles): a page to draw on, saved as a memos
drawing (`gzreader_drawing.lua`): a PNG named `drawing-…canvas.png` with the
strokes inside, which memos opens as a drawing you can go on editing.

  [✕]  The note's name                                   [Done]
  ┌──┐
  │✎ │  the page, the whole screen under the top bar
  │⌫ │
  │↶ │  the tools down one side (icons): pen (again: its thickness),
  │↷ │  eraser (again: Clear the page), undo, redo, paper, all pages,
  │▤ │  move the toolbar to the other side, hide it
  │▦ │
  └──┘                 ( ◀  2 / 3  ▶  + )

- A pen Kindle (the Scribe) draws with the pen only, and ignores the hand
  while the pen is near (palm rejection); the pen's other end rubs out.
  Its toolbar's pen / finger button switches to drawing with one finger
  (and back), kept for next time. Every other touch Kindle draws with one
  finger. The toolbar's hand moves a zoomed page with the pen (or a finger);
  so do two fingers (on a pen Kindle drawing with the pen, one).
- The screen reads the touch screen's contacts itself while it's on top
  (it stands in for KOReader's gesture detector, which gets them back when
  the screen closes or a dialog covers it): `gzreader_sketch.lua` turns them
  into strokes, and new ink is put straight on the screen with the fastest
  black-and-white refresh (A2). The controls lie over the page: a touch on
  one is a tap, never ink, and ink running under one isn't painted over it.
- Eraser rubs out whole strokes or cuts out the touched parts. Undo takes back the
  last stroke, rub-out or Clear; Redo does it again.
- Paper and All pages open their own screens (`gzreader_drawpages.lua`).
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local Drawing = require("gzreader_drawing")
local Ink = require("gzreader_inkcolour")
local Log = require("gzreader_log")
local Notepaper = require("gzreader_notepaper")
local PicCache = require("gzreader_piccache")
local Sketch = require("gzreader_sketch")
local T = require("ffi/util").template
local _ = require("gettext")

local Screen = Device.screen
local S = function(px) return Screen:scaleBySize(px) end

local DrawScreen = InputContainer:extend{
    -- (the quick panel opens here by the screen's own pull from the top: gzreader_sketch.lua tells it from
    -- a pen or finger stroke that starts near the top; gzreader_panelgate.lua's swipe would open it mid-stroke)
    gz_no_panel = true,
    ox = 0, oy = 0, -- (where its corner is on the screen: not 0, 0 in a pane beside a book)
    name = "gz_drawscreen", _gz_private_note = true,
    covers_fullscreen = true,
    -- the note's drawings: { att (in Memos), path (a copy here, edited or new), filename, changed }
    pages = nil,
    start = 1, -- the page shown first
    on_done = nil, -- function(pages): every page, in order, as the note should have them
    on_cancel = nil,
}

--- Where drawings wait until they're in Memos.
function DrawScreen.dir()
    -- (GZreader/notes/drawings; before 1.35, in the app's settings: gzreader_places)
    local dir = require("gzreader_places").notes("drawings", DataStorage:getSettingsDir() .. "/gzreader-drawings")
    lfs.mkdir(dir)
    return dir
end

--- A new drawing's file: memos' name for it, made unique (two pages in one second).
function DrawScreen.newPath()
    local dir = DrawScreen.dir()
    local name = Drawing.fileName()
    local base = name:sub(1, -#Drawing.SUFFIX - 1)
    local k = 1
    while lfs.attributes(dir .. "/" .. name, "mode") do
        k = k + 1
        name = base .. "-" .. k .. Drawing.SUFFIX
    end
    return dir .. "/" .. name, name
end

--- True when `pages` (a note's drawings) has none to show: a new drawing, which asks for its paper.
function DrawScreen.asksPaper(pages)
    for _i, p in ipairs(pages or {}) do if not p.removed then return false end end
    return true
end

--- The paper this screen's new pages start on: a full-page drawing's, the one
--- chosen last; the quick note's sticky drawing, its own (Notepaper.stickyLast).
function DrawScreen:newPagePaper()
    if self.sticky then return require("gzreader_notepaper").stickyLast() end
    return DrawScreen.lastPaper()
end

--- The quick note's drawing has few tools: these of SIDE_TOOLS, in this order.
DrawScreen.STICKY_TOOL_IDS = { "pen", "highlighter", "eraser", "sep", "undo", "redo" }
function DrawScreen.stickyTools()
    local out = {}
    for _i, id in ipairs(DrawScreen.STICKY_TOOL_IDS) do
        for _j, t in ipairs(DrawScreen.SIDE_TOOLS) do if t.id == id then out[#out + 1] = t end end
    end
    return out
end

--- The paper new pages start on: the last one chosen.
function DrawScreen.lastPaper()
    return G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_paper") or "blank"
end
function DrawScreen.setLastPaper(id)
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_paper", id) end
    require("gzreader_notepaper").used(id) -- (the Paper window's Recent)
end

DrawScreen.ICON_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons/draw/"

-- the strip down the side of the page, as the Kindle Scribe's (icons;
-- `label`: what each does, for logs and tests). Paper and All pages are in
-- the top bar; the side and the pen's shortcut button under More.
DrawScreen.SIDE_TOOLS = {
    { id = "pen", icon = "pen", label = _("Pen") },
    { id = "highlighter", icon = "highlighter", label = _("Highlighter") },
    { id = "shape", icon = "shapes", label = _("Shapes") },
    { id = "text", icon = "text", label = _("Text") },
    -- (Kid Pix's stickers, from the Memos server: gzreader_stickers.lua)
    { id = "sticker", icon = "sticker", label = _("Stickers") },
    { id = "eraser", icon = "eraser", label = _("Eraser") },
    { id = "lasso", icon = "lasso", label = _("Lasso") },
    { id = "hand", icon = "hand", label = _("Move the page") },
    -- (pen Kindles only: draw with the pen, or with a finger; gzreader_draw_with_finger)
    { id = "fingers", icon = "stylus", pen_device = true, label = _("Draw with the pen or a finger") },
    { id = "sep", sep = true, passive = true },
    { id = "undo", icon = "undo", label = _("Undo") },
    { id = "redo", icon = "redo", label = _("Redo") },
    { id = "more", icon = "more", label = _("More") },
}
-- (kept: the tools by id, for callers and tests from before the side strip)
DrawScreen.TOOLS = DrawScreen.SIDE_TOOLS

--- Which side the toolbar is on ("left" or "right"; left-handers want it on the right).
function DrawScreen.side()
    local v = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_toolbar_side")
    return v == "right" and "right" or "left"
end
--- A colour screen (Kindle Colorsoft; KOReader's colour rendering on): the pen has colours.
function DrawScreen.hasColor()
    local ok, on = pcall(function() return Screen.isColorEnabled and Screen:isColorEnabled() end)
    return ok and on == true
end

--- The pen's colour new drawings start with (the last one chosen; memos' ink without a colour screen): nil is the ink.
function DrawScreen.lastColor()
    if not DrawScreen.hasColor() then return nil end
    local v = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_color")
    return Sketch.inkColor(v)
end

--- The highlighter's colour (a colour screen: the last one chosen, else yellow; elsewhere nil: grey).
function DrawScreen.lastHighlight()
    if not DrawScreen.hasColor() then return nil end
    local v = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_hl_color")
    return Ink.valid(v) or Sketch.HIGHLIGHTS[1].value
end

local function recentInks(add)
    return Ink.recent(G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_recent_inks"), add)
end

--- Pen pressure and tilt (a Kindle with a pen): on unless turned off in the pen's choices.
function DrawScreen.pressureOn()
    return not (G_reader_settings and G_reader_settings:isFalse("gzreader_drawing_pressure"))
end

--- What the pen has been seen to report, kept between drawings (Sketch.range).
function DrawScreen.loadPenRange()
    local v = G_reader_settings and G_reader_settings:readSetting("gzreader_pen_range")
    if type(v) == "table" then
        Sketch.range = { p_seen = tonumber(v.p_seen) or 0, t_seen = tonumber(v.t_seen) or 0, n = tonumber(v.n) or 0 }
    end
    return Sketch.range
end

function DrawScreen.savePenRange(before)
    local r = Sketch.range
    if (r.n or 0) == 0 or not G_reader_settings then return end
    if before and before.p_seen == r.p_seen and before.t_seen == r.t_seen and (before.n or 0) >= Sketch.PRESSURE_SAMPLES then return end
    G_reader_settings:saveSetting("gzreader_pen_range", { p_seen = r.p_seen, t_seen = r.t_seen, n = math.min(r.n, 100000) })
    -- (numbers only: what the pen's range is, for a report)
    Log.info("drawing: pen pressure up to", r.p_seen, "of", Sketch.pressureTop(r), "tilt up to", r.t_seen, "of", Sketch.tiltTop(r), "samples", r.n)
    -- (how the pen is held: its usual lean while drawing, in degrees, to tell where "laid over" should start)
    if (r.lean_n or 0) > 0 then
        Log.info("drawing: pen lean while drawing: average", math.floor(r.lean_sum / r.lean_n + 0.5), "degrees, most", math.floor(r.lean_max + 0.5),
            "; counts as laid over from", Sketch.TILT_FROM, "to", Sketch.TILT_DEGREES)
    end
end

--- The writing tool new drawings start with (the last one chosen: Sketch.TOOL_IDS).
function DrawScreen.lastWriting()
    local v = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_writing")
    return Sketch.TOOL_STYLE[v] and v or "pen"
end

--- The pen's shortcut button's tool (Settings → Notes): Sketch.SHORTCUTS, "eraser" by default.
function DrawScreen.shortcut()
    local v = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_shortcut")
    for _i, id in ipairs(Sketch.SHORTCUTS) do if id == v then return v end end
    return "eraser"
end

DrawScreen.WRITING_NAMES = { pen = _("Pen"), pencil = _("Pencil"), fountain = _("Fountain pen"), marker = _("Marker"),
    shader = _("Shader"), highlighter = _("Highlighter") }
--- The colours' names (said for a colour's button).
DrawScreen.COLOR_NAMES = { ink = _("Black"), gray = _("Grey"), red = _("Red"), orange = _("Orange"), yellow = _("Yellow"),
    green = _("Green"), teal = _("Aqua"), blue = _("Blue"), violet = _("Purple"), pink = _("Pink") }

--- A number setting that must be one of `list` (else `default`).
local function oneOf(key, list, default)
    local v = G_reader_settings and tonumber(G_reader_settings:readSetting(key))
    for _i, w in ipairs(list) do if w == v then return v end end
    return default
end

--- The pen's width new drawings start with (the last one chosen).
local function widthKey(kind)
    if not kind or kind == "pen" then return "gzreader_drawing_width" end
    if kind == "highlighter" then return "gzreader_drawing_hl_width" end
    return "gzreader_drawing_width_" .. kind
end

function DrawScreen.lastWidth(kind)
    return oneOf(widthKey(kind), Sketch.WIDTHS, 2)
end

function DrawScreen:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    -- Beside a book (gzreader_splitview), or under a journal entry's prompt
    -- (gzreader_journalscreen, `journal`): the drawing in its part of the screen
    -- (`pane`: { x, y, w, h }), the book or the entry in the rest. Everything here is laid out
    -- and drawn from the pane's own corner; (ox, oy) is where that is on the screen.
    self.ox, self.oy = 0, 0
    if self.pane then
        sw, sh = self.pane.w, self.pane.h
        self.ox, self.oy = self.pane.x, self.pane.y
        self.dimen = Geom:new{ x = self.ox, y = self.oy, w = sw, h = sh }
        self.covers_fullscreen = false -- (the book or the entry is beside it, and is painted)
        self._pane_slots = {}
    end
    -- a pen Kindle (the Scribe): the pen draws and a hand can rest on the screen,
    -- or (the toolbar's pen / finger button) a finger draws, as on the other Kindles
    self.has_pen = Sketch.penDevice(Device)
    self.pen_only = self.has_pen and not (G_reader_settings and G_reader_settings:isTrue("gzreader_draw_with_finger"))
    -- (the Scribe: its display driver's pen mode, for ink that keeps up with the pen; gzreader_penmode)
    self.pen_fast = self.has_pen and require("gzreader_penmode").supported(Device)
    self.top_h = S(52)
    self.bar_h = self.top_h
    self.top_hidden = false -- (folded away by the tab under it)
    self.tool_sz = S(48)
    -- (a pane is half the screen's height when the book is above it: the tools a little smaller, so all of them fit)
    if self.pane then self.tool_sz = DrawScreen.paneToolSize(sh, self.top_h, #DrawScreen.SIDE_TOOLS) end
    -- the page is the whole screen: the top bar lies over it, and folds away (its tab)
    self.canvas = { x = 0, y = 0, w = sw, h = sh }
    -- a new drawing: its name and tags, set from the top bar ({ title, tags, offered })
    if self.meta then
        self.meta.title = self.meta.title or ""
        self.meta.tags = self.meta.tags or {}
    end
    self.pages = self.pages or {}
    if #self.pages == 0 then self.pages[1] = { new = true } end
    self.index = math.max(1, math.min(self.start or 1, #self.pages))
    self.gone = {} -- pages deleted here: { att, removed = true } for those in Memos
    self.toolbar_side = DrawScreen.side()
    self.toolbar_hidden = false
    self.flyout = nil -- "pen" (its widths) or "eraser" (Clear page), open beside the toolbar
    self.tool = "pen"
    self.writing = DrawScreen.lastWriting()
    -- (the highlighter has a button of its own, and its own width)
    if self.writing == "highlighter" then self.tool, self.writing = "highlighter", "pen" end
    self.width = DrawScreen.lastWidth(self.writing)
    self.hl_width = DrawScreen.lastWidth("highlighter")
    self.erase_parts = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_erase_parts") == true
    self.eraser_width = oneOf("gzreader_drawing_eraser_width", Sketch.ERASER_WIDTHS, 4)
    -- the sticker last put down (the Stickers tool stamps it: a tap at its usual size, a drag at the drag's)
    do
        local Stickers = require("gzreader_stickers")
        local last = Stickers.last()
        if last then
            local item = Stickers.find(Stickers.index(), last.slug, last.n)
            if item and Stickers.path(item) then self.sticker = item end
        end
    end
    local shape = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_shape")
    self.shape = Sketch.SHAPE_SET[shape or ""] and shape or "square"
    self.has_color = DrawScreen.hasColor()
    if self.has_color and self.pen_fast and require("gzreader_liveink").supported(Screen) then
        self.live_available = true
        self.live_enabled = not (G_reader_settings and G_reader_settings:isFalse("gzreader_drawing_live_colour"))
        self.gz_no_flash = true
    end
    -- a Kindle with a pen: its pressure and tilt make the line heavier (a choice in the pen's panel)
    self.pressure_on = DrawScreen.pressureOn()
    self.smooth_pen = self.has_pen and G_reader_settings ~= nil and G_reader_settings:isTrue("gzreader_smooth_pen")
    -- draw and hold: a rough shape becomes a clean one (on unless turned off in the Shapes panel)
    self.snap_shapes = not (G_reader_settings and G_reader_settings:isFalse("gzreader_drawing_snap"))
    -- the text tool's Write: what's written with it turns into text (gzreader_handwriting.lua)
    self.write_text = G_reader_settings ~= nil and G_reader_settings:isTrue("gzreader_drawing_write_text")
    local was = DrawScreen.loadPenRange()
    self._pen_range_was = { p_seen = was.p_seen, t_seen = was.t_seen, n = was.n }
    self.color = DrawScreen.lastColor()
    self.hl_color = DrawScreen.lastHighlight()
    local c = self.canvas
    -- what's on the screen (in colour on a colour screen)
    self.canvas_bb = Blitbuffer.new(c.w, c.h, self.has_color and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    self.tint_bb = nil -- the ink's colour at each point (the PNG's ink colours), once a stroke isn't memos' ink
    self.ink_bb = Blitbuffer.new(c.w, c.h, Blitbuffer.TYPE_BB8) -- the ink alone (the PNG's ink)
    if self.has_color then
        -- (the grey tools on a colour screen: their pixels written directly, or through getPixel)
        local ok, scr = pcall(DrawScreen.bytes32, Screen.bb)
        Log.info(string.format("drawing: colour page, grey tools drawn directly: page %s, screen %s, ink colours %s",
            tostring(DrawScreen.bytes32(self.canvas_bb) ~= nil), tostring(ok and scr ~= nil), tostring(DrawScreen.RGB24 ~= nil)))
    end
    self.color_bb = nil -- the pictures under the ink, in colour (the PNG's paper), when there are some
    self.discs = {}
    self.icons = {}
    self:layoutBar()
    -- (numbers only, for a report: how the screen is turned and what the page is drawn on)
    if Log.enabled then
        Log.info("drawing: opened,", #self.pages, "pages,", DrawScreen.screenInfo(Screen, self.canvas_bb, c.w, c.h) .. ",",
            self.pen_fast and "pen mode" or "no pen mode")
    end
    self:showPage(self.index, true)
end

--- A sketch on the canvas: of `scene` (a drawing to go on with), else a new page on `paper`.
function DrawScreen:newSketch(scene, paper)
    local opts = {
        canvas = self.canvas,
        pen_only = self.pen_only,
        pen_slot = Device.input and Device.input.pen_slot,
        per_unit = Sketch.perUnitFor(Screen:getDPI()),
        tap_slop = S(Sketch.TAP_SLOP),
    }
    if scene then return Sketch.fromScene(scene, opts) end
    local sk = Sketch.new(opts)
    if paper and paper ~= "blank" then sk:setPaper(paper) end
    return sk
end

--- Page `p`'s sketch, read from its file the first time (nil, err when it can't be).
function DrawScreen:sketchOf(p)
    if p.sketch then return p.sketch end
    if p.scene then
        -- (a page made ready elsewhere: a book's page to mark up)
        p.sketch = self:newSketch(p.scene)
        p.scene = nil
        return p.sketch
    end
    if p.load and not (p.path or p.att) then
        -- (a PDF's page, made when it's first shown: gzreader_pdfmarkup.sheet)
        local scene, err = p.load()
        if not scene then return nil, err end
        p.sketch = self:newSketch(scene)
        return p.sketch
    end
    if p.new then
        p.sketch = self:newSketch(nil, p.paper or self:newPagePaper())
        return p.sketch
    end
    local file = p.path or (p.att and require("gzreader_memos").filePath(p.att))
    if not file then return nil, "no-file" end
    local scene, err = Drawing.readFile(file)
    if not scene then return nil, err end
    if Log.enabled then
        -- (what came, for the log: its format version and how many of each kind of thing; nothing drawn or written)
        local d = self:diag()
        d.read = (d.read or 0) + 1
        if d.read <= DrawScreen.DIAG_PAGES then Log.info("drawing: a drawing read:", Drawing.describe(scene)) end
    end
    p.sketch = self:newSketch(scene)
    p.opened = true
    return p.sketch
end

-- Writing on a PDF (`self.sheet`: every page of it, gzreader_pdfmarkup.sheet):
-- a page you leave after writing on it is written down (saved as its drawing,
-- to be sent at Done) and let go, and of the pages only looked at, the last
-- SHEET_HELD are kept; the rest are made again from the PDF (or read from
-- their file) when they're shown again. A planner has hundreds of pages.
DrawScreen.SHEET_HELD = 3

--- Page `p` let go: its sketch and pictures freed, read or made again when shown.
function DrawScreen:release(p)
    self:freePictures(p)
    p.sketch, p.seen = nil, nil
end

--- Leaving page `p` of a PDF's sheet (the one shown): written down when it
--- was written on (and isn't empty), and let go; then only SHEET_HELD looked-at pages kept.
function DrawScreen:leaveSheetPage(p)
    if p.modified and not p.broken and p.sketch and not p.sketch:isEmpty() then
        local res, err = self:save()
        if res then
            p.path, p.filename, p.changed, p.modified = res.path, res.filename, true, nil
            self:release(p)
        else
            Log.warn("drawing: a PDF page not written down on the way:", tostring(err))
        end
    end
    self.seen_n = (self.seen_n or 0) + 1
    p.seen = self.seen_n
    local held = {}
    for _i, q in ipairs(self.pages) do
        if q.sketch and not q.modified and q ~= p then held[#held + 1] = q end
    end
    if p.sketch and not p.modified then held[#held + 1] = p end
    table.sort(held, function(a, b) return (a.seen or 0) > (b.seen or 0) end)
    for k = DrawScreen.SHEET_HELD + 1, #held do self:release(held[k]) end
end

--- Shows page `i` (`first`: while opening; nothing asked of the screen).
function DrawScreen:showPage(i, first)
    local p = self.pages[i]
    if self.sheet and self.page and self.page ~= p and not self._closed and not self._saving then self:leaveSheetPage(self.page) end
    local t0 = Log.enabled and DrawScreen.clock() or nil -- (for the log: where a slow page turn's time goes)
    local sk, err = self:sketchOf(p)
    local t1 = t0 and DrawScreen.clock()
    if not sk then
        Log.warn("drawing: page", i, "not opened:", tostring(err))
        if p.att or p.path then
            -- A drawing that's there and couldn't be read (made with a newer Memos than this
            -- GZreader reads; damaged; not on the Kindle yet). It was a blank page to write on, and
            -- what was written there was then saved over the drawing. Now its picture to look at
            -- (pictureSketch), never a page to write on: Done hands it back as it came.
            p.sketch = self:pictureSketch(p) or self:newSketch(nil, "blank")
            p.sketch.read_only = true
            p.broken = type(err) == "string" and err or "unreadable"
        else
            -- (a page that couldn't be made, with no drawing of its own to lose: a blank one)
            p.sketch = self:newSketch(nil, "blank")
        end
        sk = p.sketch
    end
    self.index = i
    self.page = p
    self.sketch = sk
    self:stickerShape() -- (the sticker in hand: its shape, for this page's sketch)
    self.text_sel = nil -- (a text box chosen on another page)
    sk.canvas = self.canvas
    sk.pen_only = self.pen_only
    sk.finger_taps = self.sheet and true or nil -- (writing on a PDF: a finger's tap follows its links)
    sk.holes = self.holes
    sk.pull_zone, sk.pull_distance = self.pull_zone, S(Sketch.PULL_DISTANCE)
    -- (the pen and its width stay as they were from page to page)
    self:syncTool()
    self:fitPane()
    self:repaintCanvas()
    if not first then UIManager:setDirty(self, "ui") end
    if Log.enabled then self:noteMemory(i, first, t0 and (t1 - t0), t1 and (DrawScreen.clock() - t1)) end
    -- (a pen pal's answers still waiting: asked again, with Wi-Fi on)
    UIManager:nextTick(function() if not self._closed and self.sketch == sk then pcall(require("gzreader_drawask").resume, self) end end)
    -- (a drawing that couldn't be read: said once, when its page is the one looked at)
    if p.broken and not p.told then
        UIManager:nextTick(function() if not self._closed and self.page == p and not p.told then self:tellLookOnly(p) end end)
    end
end

--- Page `p`'s own drawing as a picture to look at, when the drawing in it
--- can't be read here: a sketch holding only the picture the drawing was saved
--- as (Drawing.pictureScene). Nil when there's no picture to show either.
function DrawScreen:pictureSketch(p)
    local file = p.path or (p.att and require("gzreader_memos").filePath(p.att))
    local f = file and io.open(file, "rb")
    if not f then return nil end
    local png = f:read("*a")
    f:close()
    local scene = png and Drawing.pictureScene(png, require("gzreader_b64").encode)
    return scene and self:newSketch(scene) or nil
end

--- Why a page is only shown and can't be changed (`reason`: why its drawing couldn't be read, Drawing.readFile's).
function DrawScreen.lookOnlyText(reason)
    if Drawing.unreadable(reason) then
        return _("This drawing was made with a newer Memos than this GZreader can read. It's shown as its picture and can't be changed here. Update GZreader to draw on it.")
    end
    return _("This drawing couldn't be opened, so it can't be changed here. It stays in the note as it is.")
end

function DrawScreen:tellLookOnly(p)
    p.told = true
    Log.info("drawing: a page shown as its picture only:", tostring(p.broken))
    UIManager:show(require("ui/widget/infomessage"):new{ text = DrawScreen.lookOnlyText(p.broken) })
end

--- True for a button that would change the page (`t`: the button) when the
--- page is one that's only shown (a drawing that couldn't be read), and says
--- why it does nothing. The pen and fingers only move such a page
--- (gzreader_sketch.lua: read_only), whatever tool is in hand.
function DrawScreen:lookOnly(t)
    local p = self.page
    if not (p and p.broken) then return false end
    if not (t.sticky_paper or DrawScreen.CHANGES_PAGE[t.id or ""]) then return false end
    self:setFlyout(nil)
    UIManager:show(require("ui/widget/infomessage"):new{ text = DrawScreen.lookOnlyText(p.broken), timeout = 5 })
    return true
end
-- (Clear page, Paper, a picture from Immich, the pen pal, Paste, Tidy)
DrawScreen.CHANGES_PAGE = { clear = true, paper = true, immich = true, ask = true, paste = true, ["sel-tidy"] = true }

-- ---------------------------------------------------------------- numbers for the log
-- (while diagnostic logging is on: how long full redraws take and how much
-- memory Lua holds, so drawing can be tuned on each Kindle; numbers only)

--- At most this many full redraws written one by one while the screen is open (the rest only counted)…
DrawScreen.DIAG_REDRAWS = 5
--- …and this many pages shown.
DrawScreen.DIAG_PAGES = 50
DrawScreen.ROTATIONS = { [0] = "upright", [1] = "clockwise", [2] = "upside down", [3] = "counter-clockwise" }
DrawScreen.BB_TYPES = { "BB4", "BB8", "BB8A", "BBRGB16", "BBRGB24", "BBRGB32" }

--- Seconds, from the monotonic clock (stood in for by the tests).
function DrawScreen.clock()
    local time = require("ui/time")
    return time.to_s(time.now())
end

--- "rotation 0 (upright), canvas BB8 1860x2480": how the screen is turned and
--- what the page is drawn on (a "?" for what `screen` or `bb` can't say).
function DrawScreen.screenInfo(screen, bb, w, h)
    local rot = "?"
    local ok, r = pcall(function() return screen.getRotationMode and screen:getRotationMode() end)
    if ok and type(r) == "number" then rot = r .. (DrawScreen.ROTATIONS[r] and (" (" .. DrawScreen.ROTATIONS[r] .. ")") or "") end
    local kind = "?"
    local okt, t = pcall(function() return bb and bb.getType and bb:getType() end)
    if okt and t ~= nil and t ~= false then
        local n = tonumber(t)
        kind = tostring(n or t)
        for _i, name in ipairs(DrawScreen.BB_TYPES) do
            local okv, v = pcall(function() return Blitbuffer["TYPE_" .. name] end)
            if okv and n and type(v) == "number" and v == n then kind = name; break end
        end
    end
    return string.format("rotation %s, canvas %s %sx%s", rot, kind, tostring(w or "?"), tostring(h or "?"))
end

--- This screen's numbers for the log, made when first needed.
function DrawScreen:diag()
    local d = self._diag
    if not d then
        d = { redraws = 0, redraw_s = 0, redraw_max = 0, pages = 0, mem_max = 0 }
        self._diag = d
    end
    return d
end

--- A full redraw took `seconds` for `strokes` strokes: counted, and the first few written.
function DrawScreen:noteRedraw(seconds, strokes)
    local d = self:diag()
    d.redraws = d.redraws + 1
    d.redraw_s = d.redraw_s + seconds
    if seconds > d.redraw_max then d.redraw_max = seconds end
    if d.redraws > DrawScreen.DIAG_REDRAWS then return end
    local c, sk = self.canvas or {}, self.sketch
    local zoom = ""
    if sk and sk.zoomed and sk.zoom then
        local ok, z = pcall(sk.zoom, sk)
        if ok and type(z) == "number" then zoom = string.format(", zoom %.2fx", z) end
    end
    Log.info(string.format("drawing: full redraw %d: %.0f ms, %d strokes, %s%s%s", d.redraws, seconds * 1000, strokes or 0,
        DrawScreen.screenInfo(Screen, self.canvas_bb, c.w, c.h), zoom,
        d.redraws == DrawScreen.DIAG_REDRAWS and " (the rest only counted)" or ""))
end

--- Page `i` shown: Lua's memory (KB; nothing collected), the session's highest kept, the first few written.
function DrawScreen:noteMemory(i, first, read_s, draw_s)
    local d = self:diag()
    local kb = math.floor(collectgarbage("count") + 0.5)
    if kb > d.mem_max then d.mem_max = kb end
    d.pages = d.pages + 1
    if d.pages > DrawScreen.DIAG_PAGES then return end
    Log.info(string.format("drawing: page %d of %d shown%s, Lua memory %d KB%s%s", i, #(self.pages or {}), first and " (opening)" or "", kb,
        read_s and string.format(", read in %.0f ms, drawn in %.0f ms", read_s * 1000, (draw_s or 0) * 1000) or "",
        d.pages == DrawScreen.DIAG_PAGES and " (no more of these lines this time)" or ""))
end

--- The numbers while the screen was open, in one line (nil when there are none).
function DrawScreen:diagSummary()
    local d = self._diag
    if not d then return nil end
    return string.format("drawing: full redraws: %d, %.0f ms in all, longest %.0f ms; pages shown %d; Lua memory at most %d KB",
        d.redraws, d.redraw_s * 1000, d.redraw_max * 1000, d.pages, d.mem_max)
end

--- This page changed (drawn on, rubbed out, its paper).
function DrawScreen:touched()
    -- (a drawing that couldn't be read, shown as its picture: never changed, so never saved over)
    if self.page.broken then return end
    self.page.modified = true
    self.page.thumb_stale = true
    self.changed = true
    self:keepSoon()
end

-- ----------------------------------------------- kept as it's drawn (gzreader_drawdraft)

--- Something changed: the drawing written down at the next pause (DrawDraft.PAUSE
--- seconds without a change), at most every DrawDraft.EVERY seconds, and anyway
--- after DrawDraft.LONGEST seconds of drawing without a pause. So a drawing never
--- saved (GZreader stopped, the battery ran out) comes back at the next start.
function DrawScreen:keepSoon(now, at_least)
    local Draft = require("gzreader_drawdraft")
    now = now or os.time()
    self._keep_since = self._keep_since or now
    if not self._keep_task then
        self._keep_task = function()
            if self._closed then self._keep_planned = nil; return end
            -- (the pen on the page, or moved a moment ago: about to write. Later.)
            local wait = self:keepWait()
            if wait then
                UIManager:scheduleIn(wait, self._keep_task)
                return
            end
            self._keep_planned = nil
            self:keepNow(nil, true)
        end
    end
    local wait = math.max(Draft.PAUSE, at_least or 0)
    if self._kept_at then wait = math.max(wait, Draft.EVERY - (now - self._kept_at)) end
    -- (drawing on and on: not pushed back past LONGEST from the first change)
    if self._keep_planned and now - self._keep_since >= Draft.LONGEST then return end
    UIManager:unschedule(self._keep_task)
    UIManager:scheduleIn(math.max(0, wait), self._keep_task)
    self._keep_planned = now + wait
end

--- Every page as Memos' scene, for the copy kept as it's drawn.
function DrawScreen:keptPages()
    local out = {}
    for _i, p in ipairs(self.pages or {}) do
        local scene
        if p.broken then -- luacheck: ignore 542
            -- (a drawing that couldn't be read: only its picture is here, and that isn't the drawing)
        elseif p.sketch then
            scene = p.sketch:scene()
        elseif p.scene then
            scene = p.scene
        else
            local file = p.path or (p.att and require("gzreader_memos").filePath(p.att))
            scene = file and Drawing.readFile(file)
        end
        if scene then out[#out + 1] = scene end
    end
    return out
end

--- Not yet (seconds to wait), or nil: the pen (or a finger) is on the page, or
--- moved less than Draft.QUIET seconds ago (hovering counts: about to write).
--- After Draft.LONGEST seconds of drawing on and on, only between strokes.
function DrawScreen:keepWait(now)
    local Draft = require("gzreader_drawdraft")
    local sk = self.sketch
    if sk and next(sk.contacts or {}) ~= nil then return Draft.RETRY end
    local time = require("ui/time")
    now = now or time.now()
    local long = self._keep_since and os.time() - self._keep_since >= Draft.LONGEST
    if self._input_at and not long then
        local since = time.to_s(now - self._input_at)
        if since < Draft.QUIET then return math.max(0.2, Draft.QUIET - since) end
    end
    return nil
end

--- The record kept for this drawing (every page, as Memos' scene; a journal entry's state).
function DrawScreen:keptRecord()
    local Draft = require("gzreader_drawdraft")
    local under = self.journal and self.journal.under
    return { kind = under and "journal" or "note", title = self.meta and self.meta.title or nil,
        pages = self:keptPages(), journal = under and { state = Draft.entryState(under.state) } or nil }
end

--- The drawing written down (see keepSoon). `later`: in a background process,
--- so the pen isn't held up (Draft.writeLater); else now, here (going to sleep,
--- back to the journal entry). true when it was (or is on its way).
function DrawScreen:keepNow(why, later)
    if self._keep_task then UIManager:unschedule(self._keep_task) end
    self._keep_planned, self._keep_since = nil, nil
    if not self.changed then return false end
    local Draft = require("gzreader_drawdraft")
    local under = self.journal and self.journal.under
    -- (its own file: a journal entry's stays the entry's, every time its drawing opens)
    if not self.draft_id then
        self.draft_id = (under and under.draft_id) or Draft.newId()
        if under then under.draft_id = self.draft_id end
    end
    self._kept_at = os.time()
    if later then
        Draft.writeLater(self.draft_id, function() return self:keptRecord() end, function(ok, n, pages, took)
            if ok then
                Log.info(string.format("drawing: a copy kept (%s, in the background), %d page(s), %d bytes, about %d s",
                    why or "a pause", pages or 0, n or 0, took or 0))
            elseif n == "busy" then
                -- (another background job: again shortly, still between strokes)
                if not self._closed then self:keepSoon(nil, Draft.RETRY * 5) end
            elseif n ~= "stale" then
                Log.warn("drawing: couldn't keep a copy:", tostring(n))
            end
        end)
        return true
    end
    local t0 = os.clock()
    local ok, rec = pcall(self.keptRecord, self)
    if not ok then Log.warn("drawing: couldn't keep a copy:", tostring(rec)); return false end
    local wrote, n = Draft.write(self.draft_id, rec)
    if not wrote then Log.warn("drawing: couldn't keep a copy:", tostring(n)); return false end
    Log.info(string.format("drawing: a copy kept (%s), %d page(s), %d bytes, %.2f s", why or "a pause",
        #rec.pages, n or 0, os.clock() - t0))
    return true
end

--- The Kindle going to sleep: what's drawn is written down first.
function DrawScreen:onSuspend()
    if self._keep_planned then self:keepNow("going to sleep") end
end

-- ------------------------------------------------------------- the controls

DrawScreen.WIDTH_NAMES = { _("Fine"), _("Thin"), _("Medium"), _("Thick"), _("Heavy") }
DrawScreen.SHAPE_NAMES = { square = _("Square"), circle = _("Circle"), triangle = _("Triangle"), line = _("Line"), arrow = _("Arrow") }

--- The tool in hand as the sketch needs it: the highlighter is a writing
--- tool with a width of its own; a shape is drawn in the pen's ink.
function DrawScreen:syncTool()
    local sk = self.sketch
    if not sk then return end
    local hl = self.tool == "highlighter"
    -- (the text tool's Write: the pen writes, and it's read as words after a pause)
    local hw = self.tool == "text" and self.write_text == true
    sk.tool = (hl or hw) and "pen" or self.tool
    sk.writing = hl and "highlighter" or hw and "pen" or self.writing
    sk.width = hl and Sketch.nibWidth("highlighter", self.hl_width, sk) or hw and 2
        or self.tool == "shape" and self.width or Sketch.nibWidth(self.writing, self.width, sk)
    sk.hw = hw or nil
    sk.color = self.color
    sk.hl_color = self.hl_color
    sk.shape = self.shape
    sk.eraser_width = self.eraser_width
    sk.erase_parts = self.erase_parts
    sk.pressure_on = self.pressure_on
    sk.smooth_pen = self.smooth_pen
    sk.snap_shapes = self.snap_shapes and not hw
    -- the lasso: how near a corner of the frame counts as its handle; another tool lets go of what's chosen
    sk.lasso_handle, sk.lasso_pad = S(26), S(10)
    if self.tool ~= "lasso" then
        self.paste_at = nil
        if sk:clearSelection() then self:layoutBar(); UIManager:setDirty(self, "ui") end
    end
    -- text boxes: their corner handle, and how tall their lines are
    sk.text_handle = S(44)
    sk.text_height = function(el) return self:textHeight(el) end
end

--- The rows of the panel `which` (a list, as the Kindle Scribe's: a name at
--- the left, a picture at the right; the one in use is dark).
function DrawScreen:flyoutRows(which)
    local rows = {}
    local function customColours()
        local recent, preset = {}, {}
        local highlight = which == "highlighter"
        for _, c in ipairs(highlight and Sketch.HIGHLIGHTS or Sketch.COLORS) do preset[c.value] = true end
        for _, hex in ipairs(recentInks()) do
            if not preset[hex] then recent[#recent + 1] = hex end
        end
        if #recent > 0 then
            rows[#rows + 1] = { id = "recent-inks", cells = "recent", colours = recent, highlight = highlight }
        end
        rows[#rows + 1] = { id = "custom-colour", row = true, icon = "plus", label = _("Custom colour…") }
    end
    if which == "pen" then
        for _i, id in ipairs(Sketch.PEN_IDS) do
            rows[#rows + 1] = { id = "t-" .. id, row = true, writing = id, icon = Sketch.TOOL_STYLE[id].icon, label = DrawScreen.WRITING_NAMES[id] }
        end
        rows[#rows + 1] = { id = "widths", cells = "width" }
        -- (ten colours, in two rows of five as on the Scribe Colorsoft)
        if self.has_color then
            rows[#rows + 1] = { id = "colors", cells = "color", from = 1, to = 5 }
            rows[#rows + 1] = { id = "colors2", cells = "color", from = 6, to = #Sketch.COLORS }
            customColours()
        end
        if self.has_pen then
            if self.live_available then
                rows[#rows + 1] = { id = "live-colour", row = true, switch = self.live_enabled, label = _("Live colour") }
            end
            rows[#rows + 1] = { id = "pressure", row = true, switch = self.pressure_on, label = _("Pressure and tilt") }
            rows[#rows + 1] = { id = "smooth-pen", row = true, switch = self.smooth_pen, label = _("Smooth pen strokes") }
        end
    elseif which == "highlighter" then
        for k, w in ipairs(Sketch.WIDTHS) do
            rows[#rows + 1] = { id = "hw" .. tostring(w), row = true, hl_width = w, bar = k, label = DrawScreen.WIDTH_NAMES[k] }
        end
        if self.has_color then
            rows[#rows + 1] = { id = "hlcolors", cells = "hlcolor" }
            customColours()
        end
    elseif which == "shape" then
        for _i, id in ipairs(Sketch.SHAPES) do
            rows[#rows + 1] = { id = "s-" .. id, row = true, shape = id, icon = id, label = DrawScreen.SHAPE_NAMES[id] }
        end
        -- (or with any pen: draw it roughly and hold the pen still at the end: gzreader_shapesnap.lua)
        rows[#rows + 1] = { id = "snap", row = true, switch = self.snap_shapes, label = _("Draw and hold: clean shapes") }
    elseif which == "text" then
        rows[#rows + 1] = { id = "write-text", row = true, switch = self.write_text == true, label = _("Write by hand: it turns into text") }
        rows[#rows + 1] = { id = "hw-how", row = true, label = T(_("Read: %1"), DrawScreen.hwEngineName(self.plugin)) }
    elseif which == "eraser" then
        rows[#rows + 1] = { id = "erase-parts", row = true, switch = self.erase_parts == true, label = _("Erase parts of strokes") }
        for k, w in ipairs(Sketch.ERASER_WIDTHS) do
            rows[#rows + 1] = { id = "e" .. tostring(w), row = true, eraser_width = w, bar = k, hollow = true, label = DrawScreen.WIDTH_NAMES[k] }
        end
        rows[#rows + 1] = { id = "clear", row = true, label = _("Erase page") }
    elseif which == "more" then
        rows[#rows + 1] = { id = "side", row = true, label = self.toolbar_side == "left" and _("Move to right side") or _("Move to left side") }
        if self.has_pen then
            rows[#rows + 1] = { id = "shortcut", row = true,
                label = T(_("Stylus shortcut: %1"), DrawScreen.SHORTCUT_NAMES[DrawScreen.shortcut()] or DrawScreen.shortcut()) }
            -- (the Scribe's own pen mode, fast ink: always on where the display has it, no switch)
        end
    elseif which == "sticky-paper" then
        -- (the quick note's papers: a sticky note's own; the one in use is dark)
        for _i, p in ipairs(require("gzreader_notepaper").STICKY) do
            rows[#rows + 1] = { id = "sp-" .. p.id, row = true, sticky_paper = p.id, label = p.label }
        end
    elseif which == "options" then
        -- (only what has no button of its own: a new page is the page buttons' +; a picture from
        -- Immich has its icon in the bar, and is here only when that didn't fit)
        local shown = self.top_shown or {}
        if DrawScreen.immich and not (shown["immich"] or shown["note-photos"]) then
            rows[#rows + 1] = { id = "immich", row = true, label = _("Picture from Immich…") }
        end
        if self.sketch and self.sketch.zoomed then rows[#rows + 1] = { id = "whole", row = true, label = _("Whole page") } end
        -- (writing on a PDF: its page's links, listed; where a finger draws, a tap on one would be ink)
        if self.sheet and #self:pageLinks() > 0 then rows[#rows + 1] = { id = "links", row = true, label = _("Links on this page…") } end
        -- (on paper, on a printer on the Wi-Fi: gzreader_print.lua)
        if self:canPrint() then
            rows[#rows + 1] = { id = "print-page", row = true, label = #(self.pages or {}) > 1 and _("Print this page") or _("Print") }
            if #(self.pages or {}) > 1 then rows[#rows + 1] = { id = "print-all", row = true, label = _("Print all pages") } end
        end
        -- (the page: emptied, Undo brings it back; or taken out, when there are others)
        rows[#rows + 1] = { id = "clear", row = true, label = _("Erase page") }
        if #(self.pages or {}) > 1 then rows[#rows + 1] = { id = "delete-page", row = true, label = _("Delete page…") } end
        -- (a planner opened straight on its pages: the note itself, for its tags, archive and delete)
        if self.show_note then rows[#rows + 1] = { id = "show-note", row = true, label = _("Show as a note") } end
        rows[#rows + 1] = { id = "cancel", row = true, label = _("Close without saving") }
        -- (a note that's already there: its archive and delete, as in its own menus)
        if self.note_actions then
            rows[#rows + 1] = { id = "archive-note", row = true, label = _("Archive note") }
            rows[#rows + 1] = { id = "delete-note", row = true, label = _("Delete note…") }
        end
    elseif which == "tags" then
        local seen = {}
        local function tag(name)
            if seen[name] then return end
            seen[name] = true
            rows[#rows + 1] = { id = "tag-" .. name, row = true, tagname = name, label = "#" .. name }
        end
        for _i, name in ipairs(self.meta and self.meta.tags or {}) do tag(name) end
        for _i, t in ipairs(self.meta and self.meta.offered or {}) do
            if #rows < DrawScreen.TAGS_OFFERED then tag(type(t) == "table" and t.tag or t) end
        end
        rows[#rows + 1] = { id = "newtag", row = true, label = "+ " .. _("New tag") }
    end
    return rows
end
DrawScreen.TAGS_OFFERED = 9
--- Beside what the lasso chose (the Kindle Scribe's: copy, cut; and delete).
DrawScreen.SELECTION_TOOLS = {
    { id = "sel-copy", icon = "copy", label = _("Copy") },
    { id = "sel-cut", icon = "cut", label = _("Cut") },
    { id = "sel-delete", icon = "lasso-delete", label = _("Delete") },
    { id = "sel-text", icon = "text", label = _("To text") },
    -- (level lines, even size and spacing: gzreader_tidy.lua; one Undo)
    { id = "sel-tidy", icon = "tidy", label = _("Tidy") },
}
DrawScreen.SHORTCUT_NAMES = { eraser = _("Eraser"), pen = _("Pen"), pencil = _("Pencil"), fountain = _("Fountain pen"),
    marker = _("Marker"), highlighter = _("Highlighter") }

--- Lays out what's over the page, as the Kindle Scribe's notebook: the top
--- bar (Back, the drawing's name, pages, paper, tags, options, Done) with a
--- tab under it that folds it away; the tools down one side under a round
--- button that folds them into one; the page buttons at the bottom; and a
--- panel open beside what was tapped. `self.buttons`: { tool, rect, group }.
--- The top bar's icons, right to left (⋮ first, by Done), as the note editor's
--- (gzreader_notebar.noteIcons): who can see it, its space, a tag, a picture
--- from Immich; then the drawing's own: paper, all pages. Nothing here is
--- also in ⋮ (a picture from Immich only when its icon didn't fit the bar):
--- Close without saving and a note's Archive and Delete are in ⋮ only.
function DrawScreen:topIcons()
    local icons = { { id = "options", icon = "more", label = _("Options") } }
    local note = self.note_icons and self.note_icons(self) or nil
    if note then
        local NoteBar = require("gzreader_notebar")
        local list = NoteBar.noteIcons(note)
        for i = #list, 1, -1 do
            local ic = list[i]
            local labels = { voice = _("Record a voice note"), photos = _("Picture from Immich…"), tag = _("Tags"), space = _("Space"), visibility = _("Who can see it") }
            icons[#icons + 1] = { id = "note-" .. ic[1], icon = ic[2], label = labels[ic[1]], fn = ic[3] }
        end
        -- (a new drawing: its tags in the panel, as before)
        if self.meta then
            for _i, t in ipairs(icons) do if t.id == "note-tag" then t.id, t.fn = "tag", nil end end
        end
    else
        if self.meta then icons[#icons + 1] = { id = "tag", icon = "tag", label = _("Tags") } end
        if DrawScreen.immich and not self.journal then
            icons[#icons + 1] = { id = "immich", icon = "photos", label = _("Picture from Immich…") }
        end
    end
    -- (a pen pal: the AI writes back under what was written; gzreader_drawask.lua)
    if require("gzreader_drawask").available(self.plugin) then icons[#icons + 1] = { id = "ask", icon = "ask", label = _("Write back (AI)") } end
    icons[#icons + 1] = { id = "paper", icon = "paper", label = _("Paper") }
    icons[#icons + 1] = { id = "pages", icon = "pages", label = _("All pages") }
    if self.journal then table.insert(icons, 2, { id = "typing", label = _("Aa") }) end -- (back to typing the entry)
    return icons
end

-- (a book's page marked up: the page is the paper, no Paper icon; gzreader_bookmarkup.lua)
local topIconsAll = DrawScreen.topIcons
function DrawScreen:topIcons()
    -- (the quick note's sticky drawing: its paper, and back to typing; nothing else)
    if self.sticky then
        return { { id = "paper", icon = "paper", label = _("Paper") }, { id = "typing", label = _("Aa") } }
    end
    local icons = topIconsAll(self)
    if self.no_paper then
        for i = #icons, 1, -1 do if icons[i].id == "paper" then table.remove(icons, i) end end
    end
    return icons
end

--- The note's space, who can see it or its tags changed (the editor behind): the bar again.
function DrawScreen:barChanged()
    if self._closed then return end
    self:layoutBar()
    UIManager:setDirty(self, "ui")
end

function DrawScreen:layoutBar()
    local sw, sh = self.dimen.w, self.dimen.h
    local ts, pad, gap = self.tool_sz, S(3), S(8)
    self.buttons, self.holes, self.frames = {}, {}, {}
    local function add(tool, x, y, w, h, group)
        local b = { tool = tool, rect = Geom:new{ x = math.floor(x), y = math.floor(y), w = math.floor(w), h = math.floor(h) }, group = group }
        self.buttons[#self.buttons + 1] = b
        return b
    end
    -- the top bar, and its tab
    local top = self.top_hidden and 0 or self.top_h
    local tab_w, tab_h = S(64), S(22)
    self.frames.tab = Geom:new{ x = math.floor((sw - tab_w) / 2), y = top == 0 and 0 or top - Size.line.medium, w = tab_w, h = tab_h }
    add({ id = "topfold", icon = self.top_hidden and "down" or "up", small = true,
        label = self.top_hidden and _("Show the top bar") or _("Hide the top bar") },
        self.frames.tab.x, self.frames.tab.y, tab_w, tab_h, "tab")
    local anchors = {}
    if not self.top_hidden then
        self.frames.top = Geom:new{ x = 0, y = 0, w = sw, h = self.top_h }
        local bh = self.top_h - S(8)
        -- (a journal entry's drawing: back to the entry, and Save saves the entry)
        -- (✕ closes, asking Save or Discard when something changed; a journal entry's: ← back to it)
        add({ id = "cancel", icon = self.journal and "back" or "close", label = self.journal and _("Back to the entry") or _("Close") },
            S(4), S(4), bh, bh, "top")
        local done_w = S(84)
        local x = sw - done_w - S(6)
        add({ id = "done", label = self.journal and _("Save") or _("Done") }, x, S(6), done_w, self.top_h - S(12), "top")
        local icons = self:topIcons()
        -- (as many as leave the name room, right to left; the rest are in ⋮)
        local room = require("gzreader_notebar").fit(#icons - 1, x, bh, 0)
        self.top_shown = {}
        for i, t in ipairs(icons) do
            if i == 1 or i - 1 <= room then
                x = x - bh - S(2)
                anchors[t.id] = add(t, x, S(4), bh, bh, "top")
                self.top_shown[t.id] = true
            end
        end
        -- the drawing's name (a new drawing's: tap to change it)
        local left = S(4) + bh + S(6)
        add({ id = "title", passive = not self.meta, title = true, label = _("Rename") }, left, 0, x - left - S(6), self.top_h, "top")
    end
    -- the tools, under their round button
    local tx = self.toolbar_side == "left" and gap or (sw - gap - ts - 2 * pad)
    local ty = top + tab_h + S(8)
    self.frames.fold = Geom:new{ x = tx + pad, y = ty, w = ts, h = ts }
    if self.toolbar_hidden then
        add({ id = "show", round = true, dark = true, label = _("Show the toolbar") }, tx + pad, ty, ts, ts, "fold")
    else
        add({ id = "hide", icon = "up", round = true, label = _("Hide the toolbar") }, tx + pad, ty, ts, ts, "fold")
        local tools = self.sticky and DrawScreen.stickyTools() or DrawScreen.SIDE_TOOLS
        local sy = ty + ts + S(8)
        local y = sy + pad
        for _k, t in ipairs(tools) do
          if not t.pen_device or self.has_pen then
            local h = t.sep and S(12) or ts
            anchors[t.id] = add(t, tx + pad, y, ts, h, "toolbar")
            y = y + h
          end
        end
        self.frames.toolbar = Geom:new{ x = tx, y = sy, w = ts + 2 * pad, h = y - sy + pad }
    end
    -- the pages: ◀ 2 / 3 ▶ +
    local lw = S(84)
    local pw = 3 * ts + lw + 2 * pad
    local px, py = math.floor((sw - pw) / 2), sh - ts - 2 * pad - S(10)
    -- (the quick note's sticky drawing is one small page: no page buttons)
    if not self.sticky then
        self.frames.pill = Geom:new{ x = px, y = py, w = pw, h = ts + 2 * pad }
        add({ id = "prev", icon = "left", label = _("Previous page") }, px + pad, py + pad, ts, ts, "pill")
        add({ id = "page", passive = true }, px + pad + ts, py + pad, lw, ts, "pill")
        add({ id = "next", icon = "right", label = _("Next page") }, px + pad + ts + lw, py + pad, ts, ts, "pill")
        add({ id = "newpage", icon = "plus", label = _("New page") }, px + pad + 2 * ts + lw, py + pad, ts, ts, "pill")
    end
    -- (Erase page and Delete page are in ⋮)
    -- a panel: beside the tool tapped, or under the top bar's button
    local anchor = self.flyout and anchors[DrawScreen.FLYOUT_ANCHOR[self.flyout] or self.flyout]
    if anchor then
        local rows = self:flyoutRows(self.flyout)
        local rh = S(44)
        local fw = math.min(sw - 2 * gap, S(280))
        if self.flyout == "pen" then
            fw = math.max(fw, #Sketch.WIDTHS * (ts + S(6)) + S(18), self.has_color and (5 * (ts + S(6)) + S(18)) or 0)
        elseif self.flyout == "highlighter" and self.has_color then
            fw = math.max(fw, #Sketch.HIGHLIGHTS * (ts + S(6)) + S(18))
        end
        local cells = 0
        for _i, r in ipairs(rows) do if r.cells then cells = cells + 1 end end
        local function height() return cells * (ts + S(10)) + (#rows - cells) * rh + 2 * pad end
        -- Leave room for the saved swatches in landscape and short split panes.
        local room = sh - top - 2 * gap
        if self.has_color and cells > 0 and height() > room then
            local shrink = math.ceil((height() - room) / #rows)
            rh, ts = math.max(S(20), rh - shrink), math.max(S(20), ts - shrink)
        end
        local fh = height()
        local fx, fy
        if anchor.group == "top" then
            fx, fy = math.min(sw - gap - fw, math.max(gap, anchor.rect.x + anchor.rect.w - fw)), self.top_h + S(4)
        else
            fx = self.toolbar_side == "left" and (anchor.rect.x + anchor.rect.w + pad + S(2)) or (anchor.rect.x - pad - S(2) - fw)
            fy = math.max(top + S(4), math.min(anchor.rect.y, sh - fh - gap))
        end
        self.frames.flyout = Geom:new{ x = fx, y = fy, w = fw, h = fh }
        local y = fy + pad
        for _i, r in ipairs(rows) do
            if r.cells == "width" then
                for k, w in ipairs(Sketch.WIDTHS) do
                    add({ id = "w" .. tostring(w), width = w, label = DrawScreen.WIDTH_NAMES[k] }, fx + S(9) + (k - 1) * (ts + S(6)), y + S(5), ts, ts, "flyout")
                end
                y = y + ts + S(10)
            elseif r.cells == "color" then
                for k = r.from or 1, r.to or #Sketch.COLORS do
                    local col = Sketch.COLORS[k]
                    add({ id = "c-" .. col.id, color = col.value, label = DrawScreen.COLOR_NAMES[col.id] or col.id },
                        fx + S(9) + (k - (r.from or 1)) * (ts + S(6)), y + S(5), ts, ts, "flyout")
                end
                y = y + ts + S(10)
            elseif r.cells == "hlcolor" then
                for k, col in ipairs(Sketch.HIGHLIGHTS) do
                    add({ id = "hc-" .. col.id, color = col.value, hl_color = col.value, label = DrawScreen.COLOR_NAMES[col.id] or col.id },
                        fx + S(9) + (k - 1) * (ts + S(6)), y + S(5), ts, ts, "flyout")
                end
                y = y + ts + S(10)
            elseif r.cells == "recent" then
                for k, hex in ipairs(r.colours) do
                    add({ id = "recent-" .. k, color = hex, hl_color = r.highlight and hex, label = hex:upper(), custom = true },
                        fx + S(9) + (k - 1) * (ts + S(6)), y + S(5), ts, ts, "flyout")
                end
                y = y + ts + S(10)
            else
                add(r, fx + pad, y, fw - 2 * pad, rh, "flyout")
                y = y + rh
            end
        end
    else
        self.flyout = nil
    end
    -- the lasso: Copy, Cut, Delete, To text beside what's chosen (not while it's being dragged); Paste where an empty place was tapped
    local sk0 = self.sketch
    local box = sk0 and sk0.selection and not sk0.selection.preview and sk0:selectionBox()
    if box then
        local cv = self.canvas
        local bs = S(44)
        local mw, mh = bs + 2 * pad, #DrawScreen.SELECTION_TOOLS * bs + 2 * pad
        local mx = cv.x + box.x0 - mw - S(14)
        local tools = self.frames.toolbar or self.frames.fold
        local blocked = self.toolbar_side == "left" and tools and mx < tools.x + tools.w + S(6)
        if mx < gap or blocked then mx = cv.x + box.x1 + S(14) end
        mx = math.max(gap, math.min(sw - mw - gap, mx))
        local my = math.max(top + tab_h + S(4), math.min(sh - mh - gap, cv.y + box.y0))
        self.frames.selmenu = Geom:new{ x = math.floor(mx), y = math.floor(my), w = mw, h = mh }
        for k, t in ipairs(DrawScreen.SELECTION_TOOLS) do
            add(t, mx + pad, my + pad + (k - 1) * bs, bs, bs, "selection")
        end
    end
    if self.paste_at and not box then
        local qw, qh = S(120), S(52)
        local qx = math.max(gap, math.min(sw - qw - gap, self.paste_at.x - qw / 2))
        local qy = math.max(top + tab_h + S(4), math.min(sh - qh - gap, self.paste_at.y - qh - S(12)))
        self.frames.paste = Geom:new{ x = math.floor(qx), y = math.floor(qy), w = qw, h = qh }
        add({ id = "paste", label = _("Paste") }, qx + pad, qy + pad, qw - 2 * pad, qh - 2 * pad, "selection")
    end
    for _k, r in pairs(self.frames) do self.holes[#self.holes + 1] = r end
    -- a pull down from the top bar (or, folded away, the top edge) opens the quick panel
    self.pull_zone = top > 0 and top or DrawScreen.EDGE()
    if self.sketch then self.sketch.holes, self.sketch.pull_zone = self.holes, self.pull_zone end
end
--- The strip along the top edge a pull down starts in while the top bar is folded away.
DrawScreen.EDGE = function() return S(24) end
--- (a panel opens at the button of the same name; these at another's)
DrawScreen.FLYOUT_ANCHOR = { tags = "tag", ["sticky-paper"] = "paper" }

function DrawScreen:selected(t)
    if t.sticky_paper then return self.sketch ~= nil and self.sketch:paper() == t.sticky_paper end
    if t.writing then return self.tool == "pen" and self.writing == t.writing end
    if t.width then return self.tool ~= "highlighter" and self.width == t.width end
    if t.hl_width then return self.hl_width == t.hl_width end
    if t.shape then return self.tool == "shape" and self.shape == t.shape end
    if t.eraser_width then return self.eraser_width == t.eraser_width end
    if t.hl_color then return t.hl_color == self.hl_color end
    if t.color then return Sketch.inkColor(t.color) == self.color end
    if t.tagname then
        for _i, name in ipairs(self.meta and self.meta.tags or {}) do if name == t.tagname then return true end end
        return false
    end
    if t.id == "pen" or t.id == "highlighter" or t.id == "shape" or t.id == "eraser" or t.id == "text" or t.id == "hand" or t.id == "lasso" or t.id == "sticker" then return self.tool == t.id end
    if t.id == "fingers" then return not self.pen_only end
    if t.id == "more" or t.id == "options" then return self.flyout == t.id end
    if t.id == "tag" then return self.flyout == "tags" end
    return false
end

function DrawScreen:enabled(t)
    if t.id == "undo" then return self.sketch:canUndo() end
    if t.id == "redo" then return self.sketch:canRedo() end
    if t.id == "clear" then return #self.sketch:live() > 0 or #self.sketch:liveTexts() > 0 end
    if t.id == "prev" then return self.index > 1 end
    if t.id == "next" then return self.index < #self.pages end
    return true
end

--- A button's text (the page number).
function DrawScreen:label(t)
    if t.id == "page" then return self.index .. " / " .. #self.pages end
    return t.label
end

--- The drawing's name in the top bar (a new drawing's: yours, once given), and what draws under it.
function DrawScreen:heading()
    if self.meta then return self.meta.title ~= "" and self.meta.title or _("Untitled drawing") end
    return self.title and self.title ~= "" and self.title or _("Drawing")
end
function DrawScreen:hint()
    if self.page and self.page.broken then return _("Shown as its picture: this drawing can't be changed here") end
    local paper = Notepaper.get(self.sketch:paper())
    local on = paper and paper.id ~= "blank" and paper.label or nil
    -- zoomed (pinch): how much, and how back
    if self.sketch.zoomed then
        return string.format("%.1f\u{00D7}", self.sketch:zoom()) .. " \u{00B7} " .. _("pinch in for the whole page")
    end
    if self.meta and #self.meta.tags > 0 then
        local out = {}
        for i, name in ipairs(self.meta.tags) do out[i] = "#" .. name end
        return table.concat(out, " ")
    end
    if self.tool == "lasso" and self.sketch.selection then
        return _("Drag inside the frame to move, a corner to resize; tap elsewhere when it's in place")
    end
    if self.tool == "text" and self.write_text then
        return self.pen_only and _("Write with the pen: each word turns into text when you lift it")
            or _("Write with your finger: each word turns into text when you lift it")
    end
    if self.tool == "text" then
        return self.text_sel and _("Drag the box to move it, its corner to resize it; tap it to change its words")
            or _("Tap where a text box goes; tap a box to choose it")
    end
    local how = self.pen_only and _("Draw with the pen; your hand can rest on the screen") or _("Draw with one finger")
    return on and (how .. " \u{00B7} " .. on) or how
end

--- An icon, drawn once and kept (`dim`: for a button that does nothing now).
function DrawScreen:icon(name, size, dim)
    local key = name .. ":" .. size .. (dim and ":dim" or "")
    if not self.icons[key] then
        local IconWidget = require("ui/widget/iconwidget")
        local file = name == "close" and (DrawScreen.ICON_DIR .. "../panel/close.svg") or (DrawScreen.ICON_DIR .. name .. ".svg")
        self.icons[key] = IconWidget:new{ file = file, width = size, height = size, alpha = true, dim = dim or nil }
    end
    return self.icons[key]
end

local function textAt(bb, x, y, w, h, text, size, bold, color, left)
    local tw = TextWidget:new{ text = text, face = Font:getFace("cfont", size), bold = bold, fgcolor = color or Blitbuffer.COLOR_BLACK,
        max_width = w }
    local sz = tw:getSize()
    tw:paintTo(bb, x + (left and 0 or math.floor((w - sz.w) / 2)), y + math.floor((h - sz.h) / 2))
    tw:free()
    return sz.w
end

--- The picture of the tool in hand (the toolbar's buttons, and the round one when they're folded away).
function DrawScreen:toolIcon(id)
    if id == "pen" then return Sketch.toolStyle(self.writing).icon end
    if id == "fingers" then return self.pen_only and "stylus" or "finger" end
    if id == "shape" then return self.shape or "shapes" end
    return id == "highlighter" and "highlighter" or id == "eraser" and "eraser" or id
end

-- Render all five samples at the same scale for a given tool. A broad
-- shader or a zoomed page would otherwise fill several buttons completely.
local function widthSample(bb, bx, by, rect, kind, size, sk)
    local function radius(w, pressure)
        return Sketch.toolRadius(kind, sk:radius(Sketch.nibWidth(kind, w, sk)), pressure, 0)
    end
    local scale = math.min(1, rect.h * 0.25 / radius(Sketch.WIDTHS[#Sketch.WIDTHS], 0.65))
    local w = math.floor(rect.w * 0.72)
    local x0 = bx + math.floor((rect.w - w) / 2)
    local grey = kind == "shader" and Blitbuffer.COLOR_GRAY_9 or Blitbuffer.COLOR_BLACK
    local grain = Sketch.grainDensity(kind, 0.5)
    for i = 0, w-1 do
        local u = i / (w-1)
        local wave = math.sin(u * math.pi * 2)
        local cy = by + math.floor(rect.h * (0.5 - 0.105 * wave))
        local weight = kind == "fountain" and 0.42 - 0.23 * wave or 0.5
        local r = math.max(1, math.floor(scale * radius(size, weight) + 0.5))
        if grain then
            for dy = -r, r do
                if Sketch.grainHit(i, dy, grain, dy*dy, r) then bb:setPixel(x0+i, cy+dy, grey) end
            end
        else
            bb:paintRect(x0+i, cy-r, 1, 2*r+1, grey)
        end
    end
end

function DrawScreen:paintButton(bb, x, y, b)
    local t, r = b.tool, b.rect
    local sel, on = self:selected(t), self:enabled(t)
    local bx, by = x + r.x, y + r.y
    if t.sep then
        bb:paintRect(bx + S(6), by + math.floor(r.h / 2), r.w - S(12), Size.line.medium, Blitbuffer.COLOR_BLACK)
    elseif t.title then
        -- the name, and under it the hint (or the tags); a pencil after a name that can be changed
        local w = textAt(bb, bx, by + S(4), r.w - (self.meta and S(26) or 0), S(24), self:heading(), 17, true, nil, true)
        if self.meta then self:icon("edit", S(16)):paintTo(bb, bx + w + S(8), by + S(8)) end
        textAt(bb, bx, by + S(27), r.w, S(20), self:hint(), 12, false, Blitbuffer.COLOR_DARK_GRAY, true)
    elseif t.row then
        -- a panel's row: its name, and at the right a picture, a line as thick, or a switch
        textAt(bb, bx + S(12), by, r.w - S(70), r.h, self:label(t), 16, false, on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY, true)
        local rx = bx + r.w - S(12)
        if t.icon then
            local isz = S(22)
            self:icon(t.icon, isz):paintTo(bb, rx - isz, by + math.floor((r.h - isz) / 2))
        elseif t.bar then
            local h = S(2) + t.bar * S(4)
            local w = S(56)
            if t.hollow then
                bb:paintBorder(rx - w, by + math.floor((r.h - h) / 2), w, h, Size.border.thin, Blitbuffer.COLOR_BLACK, math.floor(h / 2))
            else
                bb:paintRoundedRect(rx - w, by + math.floor((r.h - h) / 2), w, h, Blitbuffer.COLOR_GRAY_9, math.floor(h / 2))
            end
        elseif t.switch ~= nil then
            local w, h = S(40), S(22)
            local sx, sy = rx - w, by + math.floor((r.h - h) / 2)
            bb:paintRoundedRect(sx, sy, w, h, t.switch and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE, math.floor(h / 2))
            bb:paintBorder(sx, sy, w, h, Size.border.thin, Blitbuffer.COLOR_BLACK, math.floor(h / 2))
            local d = h - S(6)
            bb:paintRoundedRect(t.switch and (sx + w - d - S(3)) or (sx + S(3)), sy + S(3), d, d,
                t.switch and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK, math.floor(d / 2))
        elseif t.tagname and sel then
            textAt(bb, rx - S(24), by, S(24), r.h, "\u{2713}", 16, true)
        end
        if sel and not t.tagname then bb:invertRect(bx, by, r.w, r.h) end
    elseif t.round then
        -- the toolbar's round button: a ring; the tools folded away: dark, the tool in hand on it
        local rad = math.floor(r.w / 2)
        if t.dark then
            local isz = math.floor(r.h * 0.5)
            bb:paintRoundedRect(bx, by, r.w, r.h, Blitbuffer.COLOR_WHITE, rad)
            self:icon(self:toolIcon(self.tool), isz):paintTo(bb, bx + math.floor((r.w - isz) / 2), by + math.floor((r.h - isz) / 2))
            -- (dark, and round: inverted a row at a time)
            for dy = 0, r.h - 1 do
                local off = dy + 0.5 - rad
                local dx = math.floor(math.sqrt(math.max(0, rad * rad - off * off)))
                if dx > 0 then bb:invertRect(bx + rad - dx, by + dy, 2 * dx, 1) end
            end
        else
            local isz = math.floor(r.h * 0.5)
            self:icon(t.icon, isz):paintTo(bb, bx + math.floor((r.w - isz) / 2), by + math.floor((r.h - isz) / 2))
        end
    elseif t.icon then
        local isz = t.small and math.floor(r.h * 0.9) or math.floor(r.h * 0.56)
        -- (the toolbar's pen shows the writing tool in hand; Shapes, the shape)
        local icon = (t.id == "pen" or t.id == "shape" or t.id == "fingers") and self:toolIcon(t.id) or t.icon
        self:icon(icon, isz, not on):paintTo(bb, bx + math.floor((r.w - isz) / 2), by + math.floor((r.h - isz) / 2))
        if t.id == "pen" then
            -- the pen's width, as a dot in the corner
            local d = math.max(2, math.min(S(9), Sketch.toolRadius(self.writing,
                self.sketch:radius(Sketch.nibWidth(self.writing, self.width, self.sketch)), 0.5)))
            if sel then bb:invertRect(bx + S(2), by + S(2), r.w - S(4), r.h - S(4)) end
            if self.color then
                -- (its colour too: a square, drawn after the button is inverted)
                local q = math.max(d, S(5))
                bb:paintRectRGB32(bx + r.w - S(8) - 2 * q, by + r.h - S(8) - 2 * q, 2 * q, 2 * q, DrawScreen.rgb32(self.color))
            else
                bb:paintRoundedRect(bx + r.w - S(8) - d, by + r.h - S(8) - d, 2 * d, 2 * d,
                    sel and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK, d)
            end
        elseif sel then bb:invertRect(bx + S(2), by + S(2), r.w - S(4), r.h - S(4)) end
        if t.id == "highlighter" and self.hl_color then
            local q = S(10)
            local sx, sy = bx + r.w - S(7) - q, by + r.h - S(7) - q
            bb:paintRectRGB32(sx, sy, q, q, DrawScreen.rgb32(self.hl_color))
            bb:paintBorder(sx, sy, q, q, Size.line.thin, sel and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK)
        end
    elseif t.color then
        -- a colour: a filled square; the one in use has a thick frame around it
        local m = sel and S(7) or S(4)
        bb:paintRectRGB32(bx + m, by + m, r.w - 2 * m, r.h - 2 * m, DrawScreen.rgb32(t.color))
        if t.custom then
            bb:paintBorder(bx + m, by + m, r.w - 2 * m, r.h - 2 * m, Size.line.thin, Blitbuffer.COLOR_DARK_GRAY)
        end
        if sel then bb:paintBorder(bx, by, r.w, r.h, Size.border.thick, Blitbuffer.COLOR_BLACK, S(6)) end
    elseif t.width then
        widthSample(bb, bx, by, r, self.writing, t.width, self.sketch)
        if sel then bb:invertRect(bx, by, r.w, r.h) end
    elseif t.passive then
        textAt(bb, bx, by, r.w, r.h, self:label(t), 16, true)
    else
        local primary = t.id == "done"
        bb:paintBorder(bx, by, r.w, r.h, primary and Size.border.thick or Size.border.thin, Blitbuffer.COLOR_BLACK, S(6))
        textAt(bb, bx + S(4), by, r.w - S(8), r.h, self:label(t), 16, primary, on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY)
    end
end

--- The top bar, the toolbar, the page buttons and an open panel, over the page.
function DrawScreen:paintBar(bb, x, y)
    local sw = self.dimen.w
    if self.frames.top then
        bb:paintRect(x, y, sw, self.top_h, Blitbuffer.COLOR_WHITE)
        bb:paintRect(x, y + self.top_h - Size.line.medium, sw, Size.line.medium, Blitbuffer.COLOR_BLACK)
    end
    local function frame(name)
        local f = self.frames[name]
        if not f then return end
        local radius = (name == "pill" or name == "fold") and math.floor(f.h / 2) or name == "flyout" and 0 or S(8)
        bb:paintRoundedRect(x + f.x, y + f.y, f.w, f.h, Blitbuffer.COLOR_WHITE, radius)
        bb:paintBorder(x + f.x, y + f.y, f.w, f.h, Size.border.thin, Blitbuffer.COLOR_BLACK, radius)
    end
    -- (beside a book: a line between the two)
    if self.pane and not self.sticky then
        local t = Size.line.thick
        if self.pane.y > 0 then bb:paintRect(x, y, sw, t, Blitbuffer.COLOR_BLACK) end
        if self.pane.x > 0 then bb:paintRect(x, y, t, self.dimen.h, Blitbuffer.COLOR_BLACK) end
    end
    for _i, name in ipairs({ "tab", "fold", "toolbar", "pill", "selmenu", "paste" }) do frame(name) end
    for _i, b in ipairs(self.buttons) do if b.group ~= "flyout" then self:paintButton(bb, x, y, b) end end
    -- (an open panel over everything else)
    frame("flyout")
    for _i, b in ipairs(self.buttons) do if b.group == "flyout" then self:paintButton(bb, x, y, b) end end
end

function DrawScreen:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local c = self.canvas
    bb:blitFrom(self.canvas_bb, x + c.x, y + c.y, 0, 0, c.w, c.h)
    self:paintSelection(bb, x + c.x, y + c.y)
    self:paintLasso(bb, x + c.x, y + c.y)
    self:paintShapePreview(bb, x + c.x, y + c.y)
    self:paintBar(bb, x, y)
    if self.sticky then
        -- (the quick note's drawing: a sticky note of its own, framed, over what's around it)
        bb:paintBorder(x, y, self.dimen.w, self.dimen.h, Size.border.thick, Blitbuffer.COLOR_BLACK)
    end
    self._shown = { undo = self.sketch:canUndo(), redo = self.sketch:canRedo() }
end

-- ---------------------------------------------------------------- the ink

function DrawScreen:disc(r)
    if not self.discs[r] then self.discs[r] = Sketch.disc(r) end
    return self.discs[r]
end

--- "#rrggbb" as a colour to paint with.
function DrawScreen.rgb32(hex)
    local r, g, b = DrawScreen.hexRGB(hex)
    return Blitbuffer.ColorRGB32(r, g, b, 0xFF)
end

--- Ink for one segment (screen coordinates; seg[6]: its colour, nil for memos'
--- ink) into the page, and into `screen_bb` too when given. A colour shows
--- on a colour screen (black on the others) and always goes into the PNG.
--- A partial repaint supplies clip in page pixels (right and bottom excluded).
function DrawScreen:ink(seg, screen_bb, clip)
    local c = self.sketch.canvas
    local r = seg[5]
    local rows = self:disc(r)
    local hex = seg[6]
    if hex and not self.tint_bb then
        -- (the first coloured stroke: everything before it is memos' ink)
        self.tint_bb = Blitbuffer.new(c.w, c.h, Blitbuffer.TYPE_BBRGB24)
        self.tint_bb:fill(DrawScreen.rgb32(Drawing.INK))
    end
    local tint = self.tint_bb and DrawScreen.rgb32(hex or Drawing.INK)
    local shown = hex and self.has_color and DrawScreen.rgb32(hex)
    if seg[7] then return self:inkGray(seg, screen_bb, rows, tint, clip) end
    for _i, p in ipairs(Sketch.stamps(seg[1], seg[2], seg[3], seg[4], r)) do
        -- (ink that runs under the toolbar is on the page, not painted over the toolbar)
        local under = screen_bb and self:underControls(p[1], p[2], r)
        local lo, hi = -r, r
        if clip then
            local y = p[2] - c.y
            lo, hi = math.max(lo, clip.y0 - y), math.min(hi, clip.y1 - 1 - y)
        end
        for dy = lo, hi do
            local dx = rows[dy]
            local px, py, pw = p[1] - dx - c.x, p[2] + dy - c.y, 2 * dx + 1
            if clip then
                local left = math.max(px, clip.x0)
                px, pw = left, math.min(px + pw, clip.x1) - left
            end
            if pw > 0 then
                self.ink_bb:paintRect(px, py, pw, 1, Blitbuffer.COLOR_BLACK)
                if tint then self.tint_bb:paintRectRGB32(px, py, pw, 1, tint) end
                if shown then
                    self.canvas_bb:paintRectRGB32(px, py, pw, 1, shown)
                    if screen_bb and not under then screen_bb:paintRectRGB32(px + c.x + self.ox, py + c.y + self.oy, pw, 1, shown) end
                else
                    self.canvas_bb:paintRect(px, py, pw, 1, Blitbuffer.COLOR_BLACK)
                    if screen_bb and not under then screen_bb:paintRect(px + c.x + self.ox, py + c.y + self.oy, pw, 1, Blitbuffer.COLOR_BLACK) end
                end
            end
        end
    end
end

--- A grey tool's ink (the pencil, the highlighter: seg[7], 0 black … 255
--- paper): painted only where it darkens a pixel, so ink already there (and
--- written over a highlighter later) stays as dark as it was.
--- A grey page's bytes, to read and write its pixels directly (one byte
--- each, a row every `stride` bytes): nil for a page in colour or turned,
--- which goes through Blitbuffer's own getPixel and setPixel. A pencil or
--- highlighter line touches every pixel under it several times; through
--- getPixel each of those made two small objects, thousands a second, and
--- the grey tools drew far slower than the pen (the owner, 2026-11-17).
function DrawScreen.bytes(bb)
    if not bb or bb:getType() ~= Blitbuffer.TYPE_BB8 or bb:getRotation() ~= 0 or bb:getInverse() ~= 0 then return nil end
    return ffi.cast("uint8_t *", bb.data), tonumber(bb.stride)
end

--- Where r, g, b (and alpha) are in a colour page's pixel: KOReader's
--- ColorRGB32 (4 bytes, the page on a colour screen, and that screen) and
--- ColorRGB24 (3 bytes, the PNG's ink colours). nil where they can't be read
--- (those pages then go through getPixel and setPixel, as before).
local function layout(ct, size, names)
    local ok, o = pcall(function()
        if ffi.sizeof(ct) ~= size then return nil end
        local t = {}
        for _i, n in ipairs(names) do
            t[n] = ffi.offsetof(ct, n)
            if type(t[n]) ~= "number" then return nil end
        end
        return t
    end)
    return ok and o or nil
end
DrawScreen.RGB32 = layout("ColorRGB32", 4, { "r", "g", "b", "alpha" })
DrawScreen.RGB24 = layout("ColorRGB24", 3, { "r", "g", "b" })

--- A colour page's bytes, as DrawScreen.bytes for a grey one (4 bytes a
--- pixel, a row every `stride` bytes): nil for any other page, a turned one,
--- or where the pixel's layout is unknown. On a colour screen the grey tools
--- went through getPixel and setPixel for each pixel, a few small objects
--- each time, and drew far slower than on a grey screen.
function DrawScreen.bytes32(bb)
    if not DrawScreen.RGB32 or not bb or bb:getType() ~= Blitbuffer.TYPE_BBRGB32 or bb:getRotation() ~= 0 or bb:getInverse() ~= 0 then return nil end
    return ffi.cast("uint8_t *", bb.data), tonumber(bb.stride)
end

--- The same for the PNG's ink colours (3 bytes a pixel).
function DrawScreen.bytes24(bb)
    if not DrawScreen.RGB24 or not bb or bb:getType() ~= Blitbuffer.TYPE_BBRGB24 or bb:getRotation() ~= 0 or bb:getInverse() ~= 0 then return nil end
    return ffi.cast("uint8_t *", bb.data), tonumber(bb.stride)
end

--- A colour tool laid over a colour page's pixel at byte `i` (`o`: DrawScreen.RGB32):
--- what's there multiplied by (cr, cg, cb) / 255, as getPixel and setPixel did it.
function DrawScreen.mul32(p, i, o, cr, cg, cb)
    local ir, ig, ib = i + o.r, i + o.g, i + o.b
    p[ir] = math.floor(p[ir] * cr / 255)
    p[ig] = math.floor(p[ig] * cg / 255)
    p[ib] = math.floor(p[ib] * cb / 255)
    p[i + o.alpha] = 0xFF
end

--- A colour pixel's grey at byte `i`, as getPixel(…):getColor8() reads it: worked out
--- by Blitbuffer once for each colour (a page has few) and kept.
local grey_of, grey_n = {}, 0
function DrawScreen.grey32(p, i, o)
    local r, g, b, a = p[i + o.r], p[i + o.g], p[i + o.b], p[i + o.alpha]
    local key = ((r * 256 + g) * 256 + b) * 256 + a
    local v = grey_of[key]
    if not v then
        v = Blitbuffer.ColorRGB32(r, g, b, a):getColor8().a
        if grey_n >= 4096 then grey_of, grey_n = {}, 0 end
        grey_of[key], grey_n = v, grey_n + 1
    end
    return v
end

function DrawScreen:inkGray(seg, screen_bb, rows, tint, clip)
    local c = self.sketch.canvas
    local r, gray = seg[5], seg[7]
    -- The pencil: graphite on the paper's tooth (Sketch.grain): only some of the
    -- line's pixels are marked, more of them the harder it's pressed and fewer at
    -- its edges, each darker than the tone the line reads as.
    local grain = seg[8]
    if grain then gray = math.floor(gray * 0.55) end
    local g8 = Blitbuffer.Color8(gray)
    local cw, ch = self.ink_bb:getWidth(), self.ink_bb:getHeight()
    local ink, ink_stride = DrawScreen.bytes(self.ink_bb)
    local page, page_stride = DrawScreen.bytes(self.canvas_bb)
    local scr, scr_stride = DrawScreen.bytes(screen_bb)
    -- (a colour screen, and the PNG's ink colours: their bytes too)
    local o32, o24 = DrawScreen.RGB32, DrawScreen.RGB24
    local scr32, scr32_stride, black
    if screen_bb and not scr then
        scr32, scr32_stride = DrawScreen.bytes32(screen_bb)
        if scr32 then black = Blitbuffer.COLOR_BLACK:getColorRGB32() end
    end
    local tint24, tint24_stride, tr, tg, tb
    if tint then
        tint24, tint24_stride = DrawScreen.bytes24(self.tint_bb)
        if tint24 then
            local t32 = tint:getColorRGB32()
            tr, tg, tb = t32.r, t32.g, t32.b
        end
    end
    local grainHit, sideHit = Sketch.grainHit, Sketch.sideHit
    local lean = grain and seg[10] and seg[10] > 0 and seg[11]
    local ux, uy
    if lean then ux, uy = math.cos(lean) / r, math.sin(lean) / r end
    local tooth = grain and seg[9] and seg[9].tooth or 0
    local gx, gy = tooth % 256, math.floor(tooth / 256)
    local sw, sh = screen_bb and screen_bb:getWidth() or 0, screen_bb and screen_bb:getHeight() or 0
    local function darken(bb, x, y, bw, bh)
        if x < 0 or y < 0 or x >= bw or y >= bh then return end
        if bb:getPixel(x, y):getColor8().a > gray then bb:setPixel(x, y, g8) end
    end
    -- The shader: each stroke over the same place makes it a shade deeper (once per
    -- stroke wherever its discs overlap, Sketch.TOOL_STYLE.shader's step and floor).
    local st = Sketch.toolStyle(seg[9] and seg[9].kind)
    -- (the pixels done in this stroke: one byte each for the whole page, kept from stroke to
    -- stroke, a pixel done when it holds this stroke's number; a table of every pixel, made
    -- again for each stroke, was slow and left much for the garbage collector)
    local shade = st.shade and seg[9] or nil
    local seen, gen
    if shade then
        local n = cw * ch
        if self._shade_stroke ~= shade or self._shade_n ~= n then
            self._shade_stroke = shade
            if self._shade_n ~= n then self._shade_mask, self._shade_n, self._shade_gen = ffi.new("uint8_t[?]", n), n, 0 end
            self._shade_gen = self._shade_gen + 1
            if self._shade_gen > 255 then ffi.fill(self._shade_mask, n); self._shade_gen = 1 end
        end
        seen, gen = self._shade_mask, self._shade_gen
    end
    -- On a colour screen the tool's colour (memos' ink when none) is laid over what's
    -- under it, as a highlighter's is on paper: multiplied, at the tool's strength.
    local mul, page32, page32_stride
    if self.has_color then
        local cr, cg, cb = DrawScreen.hexRGB(seg[6] or Drawing.INK)
        local a = st.tint or 0.5
        cr, cg, cb = 255 - a * (255 - cr), 255 - a * (255 - cg), 255 - a * (255 - cb)
        page32, page32_stride = DrawScreen.bytes32(self.canvas_bb)
        local mul32 = DrawScreen.mul32
        if page32 then
            mul = function(x, y) mul32(page32, y * page32_stride + 4 * x, o32, cr, cg, cb) end
        else
            local bb = self.canvas_bb
            mul = function(x, y)
                local px = bb:getPixel(x, y):getColorRGB32()
                bb:setPixel(x, y, Blitbuffer.ColorRGB32(math.floor(px.r * cr / 255), math.floor(px.g * cg / 255), math.floor(px.b * cb / 255), 0xFF))
            end
        end
    end
    -- (the pencil's specks hide the scallops of discs set a little further apart: fewer to paint)
    -- A flat grey tool (the highlighter, the shader) paints the same thing on a pixel however
    -- often its discs pass over it, and its discs overlap almost wholly: a wide line touched
    -- every pixel under it dozens of times (a coloured-in page of 222 strokes took 12 s to open
    -- and 30 to 50 s zoomed in; the owner's log, 2026-12-15). So a disc paints only what the
    -- disc before it in the same stroke left: `self._gray_prev`, that disc, when it was painted
    -- on this page with this radius and tone, and this piece of line goes on from it. The pencil
    -- is left as it was (a speck depends on which disc reaches it).
    local stroke = seg[9]
    local can_skip = stroke ~= nil and not grain and not self.gray_whole_discs
    local prev = can_skip and self._gray_prev or nil
    if prev and not (prev.stroke == stroke and prev.r == r and prev.gray == gray and prev.page == self.canvas_bb and prev.screen == screen_bb
            and prev.cx == c.x and prev.cy == c.y) then
        prev = nil
    end
    local visited = 0
    for n, p in ipairs(Sketch.stamps(seg[1], seg[2], seg[3], seg[4], grain and (lean and 0.85 or 1.4) * r or r)) do
        local under = screen_bb and self:underControls(p[1], p[2], r) or false
        -- (the first disc of this piece: only when the piece starts where the last one ended)
        local q = prev
        if q and ((n == 1 and (q.x ~= p[1] or q.y ~= p[2])) or q.under ~= under) then q = nil end
        local lo, hi = -r, r
        if clip then
            local y = p[2] - c.y
            lo, hi = math.max(lo, clip.y0 - y), math.min(hi, clip.y1 - 1 - y)
        end
        for dy = lo, hi do
            local dx = rows[dy]
            local px, py = p[1] - dx - c.x, p[2] + dy - c.y
            -- (this row of the disc, less what the disc before covered of it: a piece to its left, a piece to its right)
            local a1, b1, a2, b2 = 0, 2 * dx, 1, 0
            if q then
                local qdy = p[2] + dy - q.y
                if qdy >= -r and qdy <= r then
                    local qdx = rows[qdy]
                    local kl, kr = q.x - qdx - (p[1] - dx), q.x + qdx - (p[1] - dx)
                    if kl <= b1 and kr >= a1 then
                        b1, a2, b2 = math.min(b1, kl - 1), math.max(a1, kr + 1), 2 * dx
                    end
                end
            end
            -- Keep the original disc centre for grain and overlapping stamps.
            if clip then
                local left, right = clip.x0 - px, clip.x1 - 1 - px
                a1, b1 = math.max(a1, left), math.min(b1, right)
                a2, b2 = math.max(a2, left), math.min(b2, right)
            end
            visited = visited + math.max(0, b1 - a1 + 1) + math.max(0, b2 - a2 + 1)
            for part = 1, 2 do
            local ka, kb = a1, b1
            if part == 2 then ka, kb = a2, b2 end
            for k = ka, kb do
                -- (the grain goes by the page's pixel: the same wherever the stroke is drawn from)
                local x = px + k
                local hit = true
                if lean then
                    hit = sideHit(x + gx, py + gy, grain, k - dx, dy, seg[10], ux, uy)
                elseif grain then
                    hit = grainHit(x + gx, py + gy, grain, (k - dx) * (k - dx) + dy * dy, r)
                end
                local on_page = hit and x >= 0 and py >= 0 and x < cw and py < ch
                -- what the ink becomes here (nil: as it is): this tool's grey where it's lighter;
                -- the shader, a step deeper once in each stroke
                local new
                if on_page then
                    local cur = ink and ink[py * ink_stride + x] or self.ink_bb:getPixel(x, py):getColor8().a
                    if seen then
                        local key = py * cw + x
                        if seen[key] ~= gen then
                            seen[key] = gen
                            local v = cur > gray and gray or math.max(st.floor, cur - st.step)
                            if v < cur then new = v end
                        end
                    elseif cur > gray then
                        new = gray
                    end
                end
                if new then
                    if ink then ink[py * ink_stride + x] = new else self.ink_bb:setPixel(x, py, Blitbuffer.Color8(new)) end
                    if tint24 then
                        local j = py * tint24_stride + 3 * x
                        tint24[j + o24.r], tint24[j + o24.g], tint24[j + o24.b] = tr, tg, tb
                    elseif tint then
                        self.tint_bb:setPixel(x, py, tint)
                    end
                end
                if mul then
                    if new then mul(x, py) end
                elseif on_page and page then
                    local i = py * page_stride + x
                    local v = seen and (new or 255) or gray
                    if page[i] > v then page[i] = v end
                elseif on_page then
                    if seen then
                        if new and self.canvas_bb:getPixel(x, py):getColor8().a > new then self.canvas_bb:setPixel(x, py, Blitbuffer.Color8(new)) end
                    else
                        darken(self.canvas_bb, x, py, cw, ch)
                    end
                end
                if self._live_preview and screen_bb and not under then
                    -- Use the composited page pixel, including the paper under a highlighter.
                    local sx, sy = p[1] - dx + k + self.ox, p[2] + dy + self.oy
                    if new and sx >= 0 and sy >= 0 and sx < sw and sy < sh then
                        if scr32 and page32 then
                            local i, j = sy * scr32_stride + 4 * sx, py * page32_stride + 4 * x
                            scr32[i], scr32[i+1], scr32[i+2], scr32[i+3] = page32[j], page32[j+1], page32[j+2], page32[j+3]
                        else
                            screen_bb:setPixel(sx, sy, self.canvas_bb:getPixel(x, py))
                        end
                    end
                elseif hit and screen_bb and not under then
                    -- On the screen, while the pen moves: black points an e-ink screen shows at once
                    -- (the pencil: all of them; the highlighter: one in four, so it reads as light).
                    -- A refresh that shows greys takes about half a second each time, which made the
                    -- pencil lag far behind the pen (the owner, 2026-11-16). The real grey is on the
                    -- page (canvas_bb) and shows when the stroke ends.
                    local sx, sy = p[1] - dx + k + self.ox, p[2] + dy + self.oy
                    if sx >= 0 and sy >= 0 and sx < sw and sy < sh and (grain or gray < 0x80 or (sx + 2 * sy) % 4 == 0) then
                        if scr then
                            local i = sy * scr_stride + sx
                            if scr[i] > gray then scr[i] = 0 end
                        elseif scr32 then
                            local i = sy * scr32_stride + 4 * sx
                            if DrawScreen.grey32(scr32, i, o32) > gray then
                                scr32[i + o32.r], scr32[i + o32.g], scr32[i + o32.b], scr32[i + o32.alpha] = black.r, black.g, black.b, black.alpha
                            end
                        elseif screen_bb:getPixel(sx, sy):getColor8().a > gray then
                            screen_bb:setPixel(sx, sy, Blitbuffer.COLOR_BLACK)
                        end
                    end
                end
            end
            end
        end
        if can_skip then
            prev = { stroke = stroke, r = r, gray = gray, page = self.canvas_bb, screen = screen_bb, cx = c.x, cy = c.y, x = p[1], y = p[2], under = under }
        end
    end
    self._gray_prev = can_skip and prev or nil
    -- (how many pixels were gone over: a test counts them)
    self._gray_visited = (self._gray_visited or 0) + visited
end

--- True when a disc of radius `r` at screen (x, y) touches something laid over the page.
function DrawScreen:underControls(x, y, r)
    for _i, h in ipairs(self.holes or {}) do
        if x + r >= h.x and x - r < h.x + h.w and y + r >= h.y and y - r < h.y + h.h then return true end
    end
    local e = Sketch.extra_hole -- (the voice note's bubble)
    if e and x + r >= e.x and x - r < e.x + e.w and y + r >= e.y and y - r < e.y + e.h then return true end
    return false
end

--- Stroke `st`'s segments to ink (screen coordinates), a list; or, with
--- `each`, each given to it in turn in one table used again (the whole page
--- drawn again, at every step of a pinch or a pan, made one for every point).
local function strokeSegments(sk, st, each, first, last)
    local c, r, out = sk.canvas, sk:radius(st.width), not each and {}
    local pts = st.points
    local gray = Sketch.toolStyle(st.kind).gray
    local seg = each and {}
    -- A range names the endpoints. Its first segment still starts at the preceding point.
    for i = first or 1, last or #pts do
        local a, b = pts[math.max(1, i - 1)], pts[i]
        -- (a stroke with a pen's pressure: as wide as it was pressed, as its tool draws it)
        local w = b[3] and (a[3] and (a[3] + b[3]) / 2 or b[3]) or nil
        local t = b[4] and (a[4] and (a[4] + b[4]) / 2 or b[4]) or nil -- (…and as far as it was laid over)
        local pr = Sketch.toolRadius(st.kind, r, w, t)
        if seg then
            seg[1], seg[2], seg[3], seg[4] = a[1] + c.x, a[2] + c.y, b[1] + c.x, b[2] + c.y
            seg[5], seg[6], seg[7], seg[8], seg[9] = pr, st.color, gray, Sketch.grainDensity(st.kind, w, t), st
            seg[10], seg[11] = t, b[5]
            each(seg)
        else
            out[#out + 1] = { a[1] + c.x, a[2] + c.y, b[1] + c.x, b[2] + c.y, pr, st.color, gray, Sketch.grainDensity(st.kind, w, t), st, t, b[5] }
        end
    end
    return out
end
DrawScreen.strokeSegments = strokeSegments

--- Zoomed in, most of the page is off the canvas: true when some of stroke
--- `st`'s ink can be on it (its points' box, Sketch.hitIndex, and as wide as
--- its tool draws at its widest, as Sketch:strokeBox).
function DrawScreen.strokeOnCanvas(sk, st)
    local h = Sketch.hitIndex(st)
    if not h then return false end
    local r = Sketch.toolRadius(st.kind, sk:radius(st.width), 1, 1) + 2
    local c = sk.canvas
    return h.x1 + r >= 0 and h.x0 - r < c.w and h.y1 + r >= 0 and h.y0 - r < c.h
end

--- A picture onto the page: through its transparency when it has one (a
--- sticker, a PNG with a clear ground: the paper and the ink under it show),
--- else copied as it is (quicker).
function DrawScreen.blitPicture(dst, src, dx, dy, sx, sy, w, h)
    local t = src.getType and src:getType()
    if t ~= nil and (t == Blitbuffer.TYPE_BB8A or t == Blitbuffer.TYPE_BBRGB32) then
        if dst.getType and dst:getType() == Blitbuffer.TYPE_BBRGB24 then
            -- (KOReader's blitter can't blend into 24-bit colour, the PNG's page: through a 32-bit copy of that part)
            local tmp = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
            tmp:blitFrom(dst, 0, 0, dx, dy, w, h)
            tmp:alphablitFrom(src, 0, 0, sx, sy, w, h)
            dst:blitFrom(tmp, dx, dy, 0, 0, w, h)
            tmp:free()
            return
        end
        return dst:alphablitFrom(src, dx, dy, sx, sy, w, h)
    end
    return dst:blitFrom(src, dx, dy, sx, sy, w, h)
end

--- Page `p`'s pictures let go: its own freed, the drawing's kept papers (self.papers) left.
function DrawScreen:freePictures(p)
    for _k, bb in pairs(p.pictures or {}) do
        if bb and not (self.papers and PicCache.has(self.papers, bb)) then bb:free() end
    end
    p.pictures = nil
end

--- True when `el` is the page's paper: the first picture of the scene, locked.
--- (Not a PDF's pages: each is its own picture, kept and let go as leaveSheetPage says.)
function DrawScreen:isPaper(el)
    if self.sheet or not (el and el.locked) then return false end
    for _i, o in ipairs(self.sketch and self.sketch.locked or {}) do
        if o.type == "image" then return o == el end
    end
    return false
end

--- Picture `el` of the page's scene, at w x h (cached for the page; the
--- page's paper for the whole drawing, as its pages are mostly on the same
--- one): a BlitBuffer, or nil when it can't be read.
function DrawScreen:picture(el, w, h)
    local p = self.page
    p.pictures = p.pictures or {}
    local key = tostring(el.fileId) .. ":" .. w .. "x" .. h
    if p.pictures[key] ~= nil then
        if p.pictures[key] and self.papers then PicCache.touch(self.papers, p.pictures[key]) end
        return p.pictures[key] or nil
    end
    local base = self.sketch.base
    local f = base and type(base.files) == "table" and base.files[el.fileId]
    local url = type(f) == "table" and f.dataURL
    local paper = type(url) == "string" and self:isPaper(el)
    if paper then
        self.papers = self.papers or PicCache.new()
        local kept = PicCache.get(self.papers, url, w .. "x" .. h)
        if kept then
            p.pictures[key] = kept
            return kept
        end
    end
    local b64 = type(url) == "string" and url:match("^data:image/[%w.+-]+;base64,(.+)$")
    local bb
    if b64 then
        -- (gzreader_b64: KOReader's own decoder took seconds for a photo)
        local t0 = Log.enabled and DrawScreen.clock() or nil
        local data = require("gzreader_b64").decode(b64)
        local t1 = t0 and DrawScreen.clock()
        if data then
            local okr, img = pcall(function()
                -- (0 x 0: as it is, for a zoomed page's part)
                if w == 0 then return require("ui/renderimage"):renderImageData(data, #data, false) end
                return require("ui/renderimage"):renderImageData(data, #data, false, w, h)
            end)
            if okr and img then
                if w > 0 and (img:getWidth() ~= w or img:getHeight() ~= h) then
                    img = require("ui/renderimage"):scaleBlitBuffer(img, w, h, true)
                end
                bb = img
            end
            -- (for the log, the first few: where a slow page's time goes)
            self._pic_reads = (self._pic_reads or 0) + 1
            if t0 and self._pic_reads <= DrawScreen.DIAG_REDRAWS then
                Log.info(string.format("drawing: a picture read for the page: %d KB, unpacked in %.0f ms, drawn at %dx%d in %.0f ms",
                    math.floor(#data / 1024), (t1 - t0) * 1000, w, h, (DrawScreen.clock() - t1) * 1000))
            end
        end
    end
    if not bb then Log.warn("drawing: a picture in the drawing couldn't be shown") end
    p.pictures[key] = bb or false
    if bb and paper then
        -- (what falls out is forgotten by the pages that showed it, then freed)
        for _i, old in ipairs(PicCache.put(self.papers, url, w .. "x" .. h, bb)) do
            for _j, q in ipairs(self.pages or {}) do
                for k, v in pairs(q.pictures or {}) do if v == old then q.pictures[k] = nil end end
            end
            old:free()
        end
    end
    return bb
end

--- A picture of the page (its paper, a picture added in Memos) under the
--- ink: grey on the screen, in colour in the PNG.
function DrawScreen:paintPicture(el)
    local sk = self.sketch
    local c = self.canvas
    local x1, y1 = sk:toCanvas(tonumber(el.x) or 0, tonumber(el.y) or 0)
    local x2, y2 = sk:toCanvas((tonumber(el.x) or 0) + (tonumber(el.width) or 0), (tonumber(el.y) or 0) + (tonumber(el.height) or 0))
    x1, y1, x2, y2 = math.floor(x1 + 0.5), math.floor(y1 + 0.5), math.floor(x2 + 0.5), math.floor(y2 + 0.5)
    local w, h = x2 - x1, y2 - y1
    if w < 2 or h < 2 then return false end
    if sk.zoomed then return self:paintPicturePart(el, x1, y1, w, h) end
    local bb = self:picture(el, w, h)
    if not bb then return false end
    -- (only what's on the canvas)
    local sx, sy = math.max(0, -x1), math.max(0, -y1)
    local dx, dy = math.max(0, x1), math.max(0, y1)
    local bw, bh = math.min(w - sx, c.w - dx), math.min(h - sy, c.h - dy)
    if bw <= 0 or bh <= 0 then return true end
    DrawScreen.blitPicture(self.canvas_bb, bb, dx, dy, sx, sy, bw, bh)
    DrawScreen.blitPicture(self:colourLayer(), bb, dx, dy, sx, sy, bw, bh)
    return true
end

--- Zoomed: only the part of picture `el` (w x h at x1, y1 on the canvas)
--- that's on the canvas, scaled from the picture as it is (not the whole
--- picture at the zoomed size: at 4x a page would be tens of MB).
function DrawScreen:paintPicturePart(el, x1, y1, w, h)
    local c = self.canvas
    local src = self:picture(el, 0, 0)
    if not src then return false end
    local iw, ih = src:getWidth(), src:getHeight()
    local dx0, dy0 = math.max(0, x1), math.max(0, y1)
    local dx1, dy1 = math.min(c.w, x1 + w), math.min(c.h, y1 + h)
    if dx1 - dx0 < 1 or dy1 - dy0 < 1 then return true end
    local sx0, sy0 = math.floor((dx0 - x1) * iw / w), math.floor((dy0 - y1) * ih / h)
    local sx1, sy1 = math.ceil((dx1 - x1) * iw / w), math.ceil((dy1 - y1) * ih / h)
    sx1, sy1 = math.min(iw, math.max(sx0 + 1, sx1)), math.min(ih, math.max(sy0 + 1, sy1))
    local view = src:viewport(sx0, sy0, sx1 - sx0, sy1 - sy0)
    local ok, part = pcall(function()
        return require("ui/renderimage"):scaleBlitBuffer(view, dx1 - dx0, dy1 - dy0, false)
    end)
    if not ok or not part then return false end
    DrawScreen.blitPicture(self.canvas_bb, part, dx0, dy0, 0, 0, dx1 - dx0, dy1 - dy0)
    DrawScreen.blitPicture(self:colourLayer(), part, dx0, dy0, 0, 0, dx1 - dx0, dy1 - dy0)
    part:free()
    return true
end

-- ------------------------------------------------- what Memos' own sheet draws
-- Its highlighter, sticky notes, the words of a shape or on an arrow, curved
-- lines, arrowheads at either end, lined or dotted paper (drawings in its
-- scene format versions 2 and 3). gzreader_drawshapes.lua has where each goes
-- and how it's painted; here they're put on this page's layers.
local Shapes = require("gzreader_drawshapes")

--- The saved picture's paper with its colours (pictures, fills and
--- highlights, under the ink), made when something first needs it: memos'
--- paper all over.
function DrawScreen:colourLayer()
    if not self.color_bb then
        local c = self.canvas or self.sketch.canvas
        self.color_bb = Blitbuffer.new(c.w, c.h, Blitbuffer.TYPE_BBRGB24)
        self.color_bb:paintRectRGB32(0, 0, c.w, c.h, DrawScreen.rgb32(Drawing.PAPER))
    end
    return self.color_bb
end

--- The page, or part of it (x0, y0, w, h: canvas pixels), was made empty to
--- be drawn again. What's painted once each time that happens starts over:
--- Memos' highlighter strokes (DrawScreen.ink below), and the pattern of the
--- drawing's paper, which goes on now, under everything else.
function DrawScreen:pageCleared(x0, y0, w, h)
    self._hl_pass = { clip = x0 and { x0 = x0, y0 = y0, x1 = x0 + w, y1 = y0 + h } or nil, done = {} }
    local sk = self.sketch
    local paper = Shapes.paper(type(sk.base) == "table" and sk.base.appState, Drawing.PAPER)
    if not paper or not Shapes.paperShown(paper, sk.per_unit) then return end
    local c = sk.canvas
    local clip = self._hl_pass.clip or { x0 = 0, y0 = 0, x1 = c.w, y1 = c.h }
    Shapes.paintPaper({ screen = self.canvas_bb, paper = self:colourLayer() }, paper, DrawScreen.viewOf(sk),
        clip.x0, clip.y0, clip.x1, clip.y1)
end

--- One of Memos' own strokes (Sketch.MEMOS_STYLE) on the page: all of it at
--- once, from where it lies (gzreader_drawshapes.lua's band), the first time
--- a bit of it is asked for since the page (or the part being drawn again)
--- was made empty.
---   * Its highlighter isn't ink: the page under its band is multiplied by its
---     colour at half strength, on the screen and in the saved picture's
---     paper, so writing under it stays as dark as it was; and once, wherever
---     it crosses itself, as in Memos.
---   * A stroke it stored as drawn is ink, as wide at each point as the point
---     says, and ends straight across where Memos' eraser cut it.
--- Returns how many pixels it covers (0: none of it is on the part drawn).
function DrawScreen:inkMemos(st)
    local pass = self._hl_pass
    if not pass then pass = { done = {} }; self._hl_pass = pass end
    if pass.done[st] then return 0 end
    pass.done[st] = true
    local sk = self.sketch
    local c = sk.canvas
    local el = st.el or st.source
    local flat = st.kind == "drawn" or (type(el) == "table" and el.asDrawn == true)
    -- (half its full width, in pixels: what Sketch.radiusFor rounds, Sketch.memosStroke's width)
    local half = Drawing.strokeDiameter(st.width) * Drawing.SPEED_WIDTH * sk.per_unit / 2
    local band = Shapes.band(st.points, half, flat, pass.clip or { x0 = 0, y0 = 0, x1 = c.w, y1 = c.h })
    if not band then return 0 end
    if st.kind == "highlight" then
        local cr, cg, cb = DrawScreen.hexRGB(st.color or Drawing.INK)
        local fr, fg, fb = Shapes.highlightFactor(cr, cg, cb, type(el) == "table" and tonumber(el.opacity) or nil)
        Shapes.highlight({ screen = self.canvas_bb, paper = self:colourLayer() }, band, fr, fg, fb, not self.has_color)
    else
        local layers = { screen = self.canvas_bb, ink = self.ink_bb, colour = self.has_color == true }
        local r, g, b
        if st.color or self.tint_bb then
            layers.tint = self:tintLayer()
            r, g, b = DrawScreen.hexRGB(st.color or Drawing.INK)
        end
        layers.colour = layers.colour and st.color ~= nil
        Shapes.inkBand(layers, band, r, g, b)
    end
    return band.n
end

--- The ink's own colours in the saved picture, made when something first
--- has one: memos' ink all over (as DrawScreen.ink makes it for a stroke).
function DrawScreen:tintLayer()
    if not self.tint_bb then
        local c = self.canvas or self.sketch.canvas
        self.tint_bb = Blitbuffer.new(c.w, c.h, Blitbuffer.TYPE_BBRGB24)
        self.tint_bb:fill(DrawScreen.rgb32(Drawing.INK))
    end
    return self.tint_bb
end

-- (every bit of a stroke comes through DrawScreen.ink: Memos' own aren't inked bit by bit, see above)
local inkOf = DrawScreen.ink
function DrawScreen:ink(seg, ...)
    local st = seg[9]
    if st and Sketch.MEMOS_STYLE[st.kind or ""] then return self:inkMemos(st) end
    return inkOf(self, seg, ...)
end

--- The face a label's words are set in on this page, as big as the label says.
function DrawScreen:labelFace(label)
    local px = math.max(6, math.floor(Shapes.fontSize(label) * self.sketch.per_unit))
    local one = Screen:scaleBySize(100) / 100
    return Font:getFace("cfont", math.max(6, math.floor(px / one)))
end

--- A label's lines for the page: wrapped at `wrap` pixels and placed by the
--- label's own alignment, a quarter of the text's size between them (as Memos sets them).
function DrawScreen:labelWidget(label, wrap)
    local align = label.textAlign
    return require("ui/widget/textboxwidget"):new{ text = label.text, face = self:labelFace(label),
        width = math.max(1, math.floor(wrap + 0.5)), alignment = (align == "left" or align == "right") and align or "center",
        alignment_strict = true, line_height = Shapes.LINE_HEIGHT - 1, fgcolor = Blitbuffer.COLOR_BLACK }
end

--- How wide a label is as it was typed, not wrapped: its widest line, in pixels.
function DrawScreen:labelNatural(label)
    local face, widest = self:labelFace(label), 0
    for line in (label.text .. "\n"):gmatch("(.-)\n") do
        local tw = TextWidget:new{ text = line, face = face }
        widest = math.max(widest, tw:getSize().w)
        tw:free()
    end
    return widest
end

--- A label's lines (`tw`: its widget) onto the page as ink, their box's
--- corner at canvas pixel (x, y): in the label's colour where the screen
--- shows colour and in the saved picture, black on a grey screen (white
--- there for light words on a dark fill, `on_dark`: a step marker's number).
--- The paper and what's on it show between the letters (as DrawScreen.inkText).
function DrawScreen:inkLabel(tw, x, y, label, on_dark)
    if not tw._bb then return end
    local mask, w, h = Shapes.lettersMask(tw._bb)
    local hex = Sketch.inkColor(label.color)
    local layers = { screen = self.canvas_bb, ink = self.ink_bb }
    local ink, shown
    if hex then
        ink = { DrawScreen.hexRGB(hex) }
        if self.has_color then shown = ink
        elseif on_dark and not Shapes.isDark(ink[1], ink[2], ink[3]) then shown = { 255, 255, 255 } end
    elseif self.tint_bb then
        ink = { DrawScreen.hexRGB(Drawing.INK) }
    end
    if ink then layers.tint = self:tintLayer() end
    Shapes.inkMask(layers, mask, math.floor(x + 0.5), math.floor(y + 0.5), w, h, ink, shown)
    mask:free()
end

--- A box, an ellipse or a diamond made in Memos: its fill (a sticky note is
--- one with no outline, and has a sheet's shadow and edge), its outline in
--- its own colour (none at a width of 0), and its words inside.
--- `seg(ax, ay, bx, by, r, hex)`: a bit of line as ink, scene units.
function DrawScreen:paintShape(el, seg)
    local sk = self.sketch
    local c = sk.canvas
    local per = sk.per_unit
    local x0, y0, x1, y1 = Shapes.box(el)
    local fr, fg, fb = Shapes.rgb(el.backgroundColor)
    if fr then
        local px0, py0 = sk:toCanvas(x0, y0)
        local px1, py1 = sk:toCanvas(x1, y1)
        local clip = { x0 = 0, y0 = 0, x1 = c.w, y1 = c.h }
        local layers = { screen = self.canvas_bb, paper = self:colourLayer(), ink = self.ink_bb }
        local alpha = math.max(0, math.min(1, (tonumber(el.opacity) or 100) / 100))
        local note = Shapes.isNote(el)
        if note then Shapes.noteEdge(layers, px0, py0, px1, py1, per, false, clip, false, alpha) end
        Shapes.fill(layers, el.type, px0, py0, px1, py1, Shapes.corner(el) * per, fr, fg, fb, alpha, clip)
        if note then Shapes.noteEdge(layers, px0, py0, px1, py1, per, Shapes.isDark(fr, fg, fb), clip, true, alpha) end
    end
    local sw = tonumber(el.strokeWidth) or 2
    if sw > 0 and el.strokeColor ~= "transparent" then
        local r = math.max(1, math.floor(sw * per / 2 + 0.5))
        local hex = Sketch.inkColor(el.strokeColor)
        local pts = Shapes.outline(el)
        for k = 2, #pts do seg(pts[k - 1][1], pts[k - 1][2], pts[k][1], pts[k][2], r, hex) end
    end
    local label = Shapes.label(el)
    if not label then return end
    -- its words: wrapped where Memos wraps them (the widgets made to count lines are kept for the one drawn)
    local made = {}
    local function at(wrap)
        local w = math.max(1, math.floor(wrap * per + 0.5))
        made[w] = made[w] or self:labelWidget(label, w)
        return made[w], w
    end
    local wrap = Shapes.labelWrap(el, label, function(w) return (at(w)):getAllLineCount() end)
    -- (a step marker's number never wraps: as wide as it is, and a little, so its last letter can't fall to a second line)
    if not wrap then wrap = (self:labelNatural(label) + 4) / per end
    local tw, w = at(wrap)
    local ax, ay = Shapes.labelAt(el, w / per, tw:getSize().h / per)
    local cx, cy = sk:toCanvas(ax, ay)
    self:inkLabel(tw, cx, cy, label, fr ~= nil and Shapes.isDark(fr, fg, fb))
    for _w, widget in pairs(made) do widget:free() end
end

--- A line or an arrow made in Memos: straight pieces or one curve, a head at
--- each end that's marked for one, in its own colour; and its words, upright
--- in the middle of its length, with the line left out under them.
function DrawScreen:paintLine(el, seg)
    local path = Shapes.path(el)
    if #path < 2 then return end
    local sk = self.sketch
    local per = sk.per_unit
    local label = Shapes.label(el)
    local tw, lx, ly, gap
    if label then
        local wrap = math.max(1, math.floor(Shapes.lineLabelWrap(label, (self:labelNatural(label) + 4) / per) * per + 0.5))
        tw = self:labelWidget(label, wrap)
        -- (its box is as wide as its widest line, in the middle of the path's length)
        local widest = 0
        for _i, line in ipairs(tw.vertical_string_list or {}) do widest = math.max(widest, tonumber(line.width) or 0) end
        widest = math.min(wrap, widest > 0 and widest or wrap)
        local x, y
        x, y, gap = Shapes.lineLabelAt(path, widest / per, tw:getSize().h / per)
        lx, ly = sk:toCanvas(x, y)
        -- (the widget is as wide as the wrap: put so that its lines are where that box is)
        if label.textAlign == "right" then lx = lx - (wrap - widest)
        elseif label.textAlign ~= "left" then lx = lx - (wrap - widest) / 2 end
    end
    local sw = tonumber(el.strokeWidth) or 2
    if sw > 0 and el.strokeColor ~= "transparent" then
        local r = math.max(1, math.floor(sw * per / 2 + 0.5))
        local hex = Sketch.inkColor(el.strokeColor)
        -- (the line stops short of its words by Memos' gap: measured to the line's edge, which is round here)
        local out = gap and { x0 = gap.x0 - sw / 2, y0 = gap.y0 - sw / 2, x1 = gap.x1 + sw / 2, y1 = gap.y1 + sw / 2 }
        for k = 2, #path do
            for _j, part in ipairs(Shapes.outside(path[k - 1][1], path[k - 1][2], path[k][1], path[k][2], out)) do
                seg(part[1], part[2], part[3], part[4], r, hex)
            end
        end
        for _j, h in ipairs(Shapes.heads(el)) do
            seg(h[3], h[4], h[1], h[2], r, hex)
            seg(h[1], h[2], h[5], h[6], r, hex)
        end
    end
    if tw then
        self:inkLabel(tw, lx, ly, label)
        tw:free()
    end
end

--- An opened drawing's shapes and text (made in memos), drawn as Memos
--- draws them (above): kept as they are, not changed here. Pictures go
--- under them; the strokes are drawn after them all.
function DrawScreen:paintLocked(list)
    local sk = self.sketch
    local c = sk.canvas
    local function seg(ax, ay, bx, by, r, hex)
        local x1, y1 = sk:toCanvas(ax, ay)
        local x2, y2 = sk:toCanvas(bx, by)
        self:ink({ x1 + c.x, y1 + c.y, x2 + c.x, y2 + c.y, r, hex })
    end
    for _i, el in ipairs(list or sk.locked) do
        local x, y = tonumber(el.x) or 0, tonumber(el.y) or 0
        local w, h = tonumber(el.width) or 0, tonumber(el.height) or 0
        if el.type == "image" and self:paintPicture(el) then -- luacheck: ignore 542
            -- (drawn: its pixels)
        elseif el.type == "image" then
            -- (a picture that couldn't be shown: where it is)
            local r = math.max(1, math.floor(Sketch.radiusFor(tonumber(el.strokeWidth) or 2, sk.per_unit) / 2 + 0.5))
            seg(x, y, x + w, y, r); seg(x + w, y, x + w, y + h, r); seg(x + w, y + h, x, y + h, r); seg(x, y + h, x, y, r)
        elseif (tonumber(el.opacity) or 100) <= 0 then -- luacheck: ignore 542
            -- (wholly see-through in Memos: nothing of it shows)
        elseif el.type == "rectangle" or el.type == "ellipse" or el.type == "diamond" then
            self:paintShape(el, seg)
        elseif (el.type == "line" or el.type == "arrow") and type(el.points) == "table" then
            self:paintLine(el, seg)
        elseif el.type == "text" and type(el.text) == "string" and el.text ~= "" then
            local cx, cy = sk:toCanvas(x, y)
            local px = math.max(6, math.floor((tonumber(el.fontSize) or 20) * sk.per_unit))
            local one = Screen:scaleBySize(100) / 100
            local tw = TextWidget:new{ text = el.text:gsub("\n", " "), face = Font:getFace("cfont", math.max(6, math.floor(px / one))),
                fgcolor = Blitbuffer.COLOR_BLACK }
            tw:paintTo(self.canvas_bb, math.floor(cx), math.floor(cy))
            tw:paintTo(self.ink_bb, math.floor(cx), math.floor(cy))
            tw:free()
        end
    end
end

--- The page drawn again from the strokes (after an undo, a rub-out, Clear).
function DrawScreen:repaintCanvas()
    self._shade_stroke = nil -- a cleared page needs a fresh shader pass, even for the same stroke
    local t0 = Log.enabled and DrawScreen.clock() or nil -- (for the log)
    self.canvas_bb:fill(Blitbuffer.COLOR_WHITE)
    self.ink_bb:fill(Blitbuffer.COLOR_WHITE)
    if self.color_bb then self.color_bb:free(); self.color_bb = nil end
    if self.tint_bb then self.tint_bb:free(); self.tint_bb = nil end
    self:pageCleared()
    -- pictures first (the paper at the bottom), then shapes and text, then the strokes
    local pictures, others = {}, {}
    for _i, el in ipairs(self.sketch.locked) do
        if el.type == "image" then pictures[#pictures + 1] = el else others[#others + 1] = el end
    end
    self:paintLocked(pictures)
    self:paintLocked(others)
    -- (zoomed in: what's under the strokes and text boxes kept, so a rubbed-out stroke or an Undo
    -- draws only its place again, repaintArea)
    self:keepZoomPaper()
    for _i, el in ipairs(self.sketch:liveTexts()) do self:paintText(el) end
    local list = self.sketch:live()
    local cur = self.sketch:current()
    if cur then list[#list + 1] = cur end
    -- (highlighters under the rest: drawn first)
    local under, over = {}, {}
    for _i, st in ipairs(list) do
        if st.kind == "highlighter" then under[#under + 1] = st else over[#over + 1] = st end
    end
    for _i, st in ipairs(over) do under[#under + 1] = st end
    list = under
    -- (zoomed in: a stroke wholly off the canvas isn't inked, a pinch or a pan draws the page
    -- again at every step; a coloured one still is if it's the first, as that makes the colour layer)
    local sk = self.sketch
    local cpu, inked = sk.zoomed and os.clock(), 0
    local cw, ch, cx, cy = sk.canvas.w, sk.canvas.h, sk.canvas.x, sk.canvas.y
    local zoomed = sk.zoomed
    local segs_inked = 0
    local function ink(seg)
        -- (zoomed in, a stroke's bits off the canvas aren't inked: most of a long stroke there;
        -- a coloured one is while it's the first, as that makes the colour layer)
        if zoomed and not (seg[6] and not self.tint_bb) then
            local r = (seg[5] or 0) + 2
            if math.max(seg[1], seg[3]) + r < cx or math.min(seg[1], seg[3]) - r > cx + cw
                or math.max(seg[2], seg[4]) + r < cy or math.min(seg[2], seg[4]) - r > cy + ch then return end
        end
        segs_inked = segs_inked + 1
        self:ink(seg)
    end
    for _i, st in ipairs(list) do
        if not sk.zoomed or (st.color and not self.tint_bb) or DrawScreen.strokeOnCanvas(sk, st) then
            local before = segs_inked
            self._gray_prev = nil -- (a stroke drawn again from its start: nothing of it is on the page yet)
            strokeSegments(sk, st, ink)
            if segs_inked > before then inked = inked + 1 end
        end
    end
    if cpu then
        -- (for the log when the drawing closes: how quick a zoomed page is to draw again)
        local v = self._view_paints or { n = 0, cpu = 0, inked = 0, strokes = 0 }
        v.n, v.cpu, v.inked, v.strokes = v.n + 1, v.cpu + os.clock() - cpu, v.inked + inked, v.strokes + #list
        self._view_paints = v
    end
    if t0 then
        local took = DrawScreen.clock() - t0
        self:noteRedraw(took, #list)
        -- (a slow one: which tools its strokes are, to see what the time went on)
        if took >= DrawScreen.SLOW_REDRAW then Log.info("drawing: a slow redraw's strokes: " .. DrawScreen.toolCounts(list)) end
    end
    self._painted_view = DrawScreen.viewOf(sk)
    if self._view_base then self._view_base.bb:free(); self._view_base = nil end
end

DrawScreen.SLOW_REDRAW = 2 -- seconds

--- "highlighter 180, pen 40, shader 2": how many strokes of each tool (the most first).
function DrawScreen.toolCounts(list)
    local n, kinds = {}, {}
    for _i, st in ipairs(list or {}) do
        local k = type(st) == "table" and st.kind or "pen"
        if not n[k] then n[k] = 0; kinds[#kinds + 1] = k end
        n[k] = n[k] + 1
    end
    table.sort(kinds, function(a, b) if n[a] ~= n[b] then return n[a] > n[b] end return a < b end)
    for i, k in ipairs(kinds) do kinds[i] = k .. " " .. n[k] end
    return table.concat(kinds, ", ")
end

--- The view a sketch shows (to tell whether a page drawn for it still is).
function DrawScreen.viewOf(sk)
    return { per_unit = sk.per_unit, ox = sk.ox, oy = sk.oy, w = sk.canvas.w, h = sk.canvas.h }
end

local function sameView(a, b)
    return a ~= nil and b ~= nil and a.per_unit == b.per_unit and a.ox == b.ox and a.oy == b.oy and a.w == b.w and a.h == b.h
end
DrawScreen.sameView = sameView

--- Zoomed in on a grey page: the page as it is before the strokes (paper,
--- pictures, shapes) kept for this view (repaintCanvas calls it there). Not
--- in colour (its layers too would have to be kept), nor fitted (repaintArea
--- draws the paper itself there).
function DrawScreen:keepZoomPaper()
    local zp = self._zoom_paper
    if zp then
        zp.canvas:free(); zp.ink:free()
        self._zoom_paper = nil
    end
    local sk = self.sketch
    if not sk.zoomed or self.color_bb or self.tint_bb or not self.canvas_bb or not self.ink_bb then return end
    local ok, a, b = pcall(function() return self.canvas_bb:copy(), self.ink_bb:copy() end)
    if ok and a and b then
        self._zoom_paper = { canvas = a, ink = b, view = DrawScreen.viewOf(sk), locked_n = #sk.locked, locked_last = sk.locked[#sk.locked] }
    end
end

--- Where a page drawn for view `old` shows in view `new` (both DrawScreen.viewOf's):
--- the part of the old page (sx, sy, sw, sh) and where it goes, scaled (dx, dy,
--- dw, dh); nil when none of it does. Pure.
function DrawScreen.viewMap(old, new)
    local k = old.per_unit / new.per_unit -- (old pixels for one new pixel)
    local x0, y0 = (new.ox - old.ox) * old.per_unit, (new.oy - old.oy) * old.per_unit
    local sx0, sy0 = math.max(0, x0), math.max(0, y0)
    local sx1, sy1 = math.min(old.w, x0 + new.w * k), math.min(old.h, y0 + new.h * k)
    if sx1 - sx0 < 2 or sy1 - sy0 < 2 then return nil end
    local sx, sy = math.floor(sx0), math.floor(sy0)
    local sw, sh = math.floor(sx1) - sx, math.floor(sy1) - sy
    local dx, dy = math.floor((sx - x0) / k + 0.5), math.floor((sy - y0) / k + 0.5)
    local dw, dh = math.max(1, math.floor(sw / k + 0.5)), math.max(1, math.floor(sh / k + 0.5))
    return { sx = sx, sy = sy, sw = sw, sh = sh, dx = dx, dy = dy, dw = math.min(dw, new.w - dx), dh = math.min(dh, new.h - dy) }
end

--- `bb` scaled to `w` × `h`: MuPDF's scaler, or nearest pixels through its bytes.
function DrawScreen.scaled(bb, w, h)
    local okm, Mupdf = pcall(require, "ffi/mupdf")
    if okm and Mupdf and Mupdf.scaleBlitBuffer then
        local ok, out = pcall(Mupdf.scaleBlitBuffer, bb, w, h)
        if ok and out then return out end
    end
    return bb:scale(w, h)
end

--- A pinch or a pan going on: the page as last drawn, scaled and moved to
--- the view now, on the screen at once; drawn properly when the fingers
--- lift (out.view_final). Every step drew the whole zoomed page from its
--- strokes, a second or more each on a full one, and the pinch couldn't be
--- followed (the owner's Scribe, 2026-11-26: "it will freeze and won't let me
--- zoom out"). False when there's nothing to show it from (colour: as before).
function DrawScreen:previewView()
    local pv = self._painted_view
    if not pv or self.color_bb or self.tint_bb or not self.canvas_bb then return false end
    local base = self._view_base
    if not base then
        local ok, copy = pcall(function() return self.canvas_bb:copy() end)
        if not (ok and copy) then return false end
        base = { bb = copy, view = pv }
        self._view_base = base
    end
    local now = DrawScreen.viewOf(self.sketch)
    local m = DrawScreen.viewMap(base.view, now)
    local ok = pcall(function()
        self.canvas_bb:fill(Blitbuffer.COLOR_WHITE)
        if m and m.dw > 0 and m.dh > 0 then
            local part = base.bb:viewport(m.sx, m.sy, m.sw, m.sh)
            local big = DrawScreen.scaled(part, m.dw, m.dh)
            self.canvas_bb:blitFrom(big, m.dx, m.dy, 0, 0, m.dw, m.dh)
            big:free()
        end
    end)
    if not ok then return false end
    self._previews = (self._previews or 0) + 1
    UIManager:setDirty(self, "fast")
    return true
end

function DrawScreen:redrawAll()
    self:repaintCanvas()
    UIManager:setDirty(self, "ui")
end

--- Only `area` of the page ({ x0, y0, x1, y1 }, canvas pixels) drawn again
--- from what's in it, and only that refreshed: a rubbed-out stroke, an Undo.
--- The whole page was drawn again from every stroke for each, and the whole
--- screen refreshed (the owner, 2026-11-17: "it can be very slow"). Returns
--- false when it can't be done just for a part (zoomed in: the paper is
--- scaled for the view; a shape or text box there): the caller draws it all.
--- `quiet`: drawn on the page only, nothing asked of the screen; then also
--- returns the part drawn (x, y, w, h: canvas pixels; none when it's off the page).
function DrawScreen:repaintArea(area, quiet)
    local sk, c = self.sketch, self.canvas
    if not area then return false end
    -- (zoomed in: from the paper kept for this view, keepZoomPaper; without it, the whole page)
    local zp = sk.zoomed and self._zoom_paper
    if sk.zoomed and not (zp and sameView(zp.view, DrawScreen.viewOf(sk)) and not self.color_bb and not self.tint_bb
        and zp.locked_n == #sk.locked and zp.locked_last == sk.locked[#sk.locked]) then return false end
    -- Selected pictures can have fractional canvas bounds. Clear and replay
    -- the same whole pixels. A fractional clip would index between disc rows.
    if area.x1 <= area.x0 or area.y1 <= area.y0 then return true end
    local x0, y0 = math.max(0, math.floor(area.x0)), math.max(0, math.floor(area.y0))
    local x1, y1 = math.min(c.w, math.ceil(area.x1)), math.min(c.h, math.ceil(area.y1))
    local w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0 then return true end
    if w * h > 0.5 * c.w * c.h then return false end -- (most of the page: all of it is as quick)
    local function crosses(ax0, ay0, ax1, ay1) return ax1 > x0 and ax0 < x1 and ay1 > y0 and ay0 < y1 end
    -- (shapes and text made in Memos, text boxes: drawn whole; with one in the area, the whole page)
    local pictures = {}
    for _i, el in ipairs(sk.locked) do
        local ex0, ey0 = sk:toCanvas(tonumber(el.x) or 0, tonumber(el.y) or 0)
        local ex1, ey1 = sk:toCanvas((tonumber(el.x) or 0) + (tonumber(el.width) or 0), (tonumber(el.y) or 0) + (tonumber(el.height) or 0))
        if el.type == "image" then
            pictures[#pictures + 1] = { el = el, x = math.floor(ex0 + 0.5), y = math.floor(ey0 + 0.5),
                w = math.floor(ex1 + 0.5) - math.floor(ex0 + 0.5), h = math.floor(ey1 + 0.5) - math.floor(ey0 + 0.5) }
        else
            -- (and what's drawn of it past its box: an arrow's head, words wider than a short line, a note's shadow)
            local m = S(8) + math.ceil(Shapes.reach(el) * sk.per_unit)
            if crosses(math.min(ex0, ex1) - m, math.min(ey0, ey1) - m, math.max(ex0, ex1) + m, math.max(ey0, ey1) + m) then
                return false
            end
        end
    end
    if #sk:liveTexts() > 0 then
        local DrawText = require("gzreader_drawtext")
        for _i, el in ipairs(sk:liveTexts()) do
            local r = DrawText.rect(el, function(sx, sy) return sk:toCanvas(sx, sy) end)
            if crosses(r.x - S(8), r.y - S(8), r.x + r.w + S(8), r.y + r.h + S(8)) then return false end
        end
    end
    -- the pictures' parts first (their cached pictures at this size; one that can't be had: the whole page)
    local parts = {}
    if zp then pictures = {} end -- (zoomed: the kept paper has them)
    for _i, p in ipairs(pictures) do
        if p.w >= 2 and p.h >= 2 and crosses(p.x, p.y, p.x + p.w, p.y + p.h) then
            local bb = self:picture(p.el, p.w, p.h)
            if not bb then return false end
            parts[#parts + 1] = { bb = bb, p = p }
        end
    end
    -- the area as an empty page (zoomed in: as the kept paper has it)…
    if zp then
        self.canvas_bb:blitFrom(zp.canvas, x0, y0, x0, y0, w, h)
        self.ink_bb:blitFrom(zp.ink, x0, y0, x0, y0, w, h)
    else
        self.canvas_bb:paintRect(x0, y0, w, h, Blitbuffer.COLOR_WHITE)
        self.ink_bb:paintRect(x0, y0, w, h, Blitbuffer.COLOR_WHITE)
    end
    if self.tint_bb then self.tint_bb:paintRectRGB32(x0, y0, w, h, DrawScreen.rgb32(Drawing.INK)) end
    if self.color_bb then self.color_bb:paintRectRGB32(x0, y0, w, h, DrawScreen.rgb32(Drawing.PAPER)) end
    self:pageCleared(x0, y0, w, h)
    -- …its paper…
    for _i, part in ipairs(parts) do
        local p = part.p
        local dx0, dy0 = math.max(x0, p.x), math.max(y0, p.y)
        local dx1, dy1 = math.min(x1, p.x + p.w), math.min(y1, p.y + p.h)
        if dx1 > dx0 and dy1 > dy0 then
            DrawScreen.blitPicture(self.canvas_bb, part.bb, dx0, dy0, dx0 - p.x, dy0 - p.y, dx1 - dx0, dy1 - dy0)
            if self.color_bb then DrawScreen.blitPicture(self.color_bb, part.bb, dx0, dy0, dx0 - p.x, dy0 - p.y, dx1 - dx0, dy1 - dy0) end
        end
    end
    -- Never paint a crossing stroke past the cleared area. It might
    -- shade the outside twice or paint over a different coloured line.
    local clip = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
    local function ink(seg)
        local r = seg[5] + 2
        if crosses(math.min(seg[1], seg[3]) - c.x - r, math.min(seg[2], seg[4]) - c.y - r,
            math.max(seg[1], seg[3]) - c.x + r, math.max(seg[2], seg[4]) - c.y + r) then
            self:ink(seg, nil, clip)
        end
    end
    self._shade_stroke = nil
    local list = sk:live()
    local cur = sk:current()
    if cur then list[#list + 1] = cur end
    for pass = 1, 2 do
        for _i, st in ipairs(list) do
            if (st.kind == "highlighter") == (pass == 1) then
                local b = sk:strokeBox(st)
                if b and crosses(b.x0, b.y0, b.x1, b.y1) then
                    self._gray_prev = nil -- (the area was cleared: nothing of this stroke is on it yet)
                    if #st.points <= Sketch.HIT_CHUNK then
                        strokeSegments(sk, st, ink)
                    else
                        -- The eraser's boxes include the segment joining two runs.
                        -- Allow full pressure and tilt here, then test the actual width in ink().
                        local r = Sketch.toolRadius(st.kind, sk:radius(st.width), 1, 1) + 2
                        for _j, chunk in ipairs(Sketch.hitIndex(st).chunks) do
                            if crosses(chunk[3] - r, chunk[4] - r, chunk[5] + r, chunk[6] + r) then
                                strokeSegments(sk, st, ink, chunk[1], chunk[2])
                            end
                        end
                    end
                end
            end
        end
    end
    self._gray_prev = nil -- the last disc was clipped
    if quiet then return true, x0, y0, w, h end
    local shown = Geom:new{ x = x0 + c.x + self.ox, y = y0 + c.y + self.oy, w = w, h = h }
    UIManager:setDirty(self, function() return "ui", shown end)
    return true
end

function DrawScreen:liveInk()
    if not self.live_enabled or not self.pen_fast or Screen.night_mode or require("gzreader_penmode").colour_failed then return end
    if Screen:isColorEnabled() and require("device/kindle/gzcolourrefresh").mode() ~= "off" then return require("gzreader_liveink") end
end

--- A rubbed-out stroke on the Scribe with Fast ink (pen mode) on: its place
--- drawn again on the page (repaintArea) and put on the screen the way ink
--- is, with small DU updates in pen mode. Each one rubbed out was an
--- ordinary update: pen mode went off for it (waiting up to 0.3 s for the
--- last ink to finish) and the eraser's next one waited for that update, so
--- the eraser fell behind the pen. DU shows black and white only: the
--- place's greys (a paper, a picture, a highlighter, colours) come back at
--- the pause in the writing, as a stroke's do. False when it can't be done
--- this way (no pen mode, the place unknown, too big for a few small
--- updates, under the controls, zoomed in…): the caller does it as before.
--- `screen`: the device's (stood in for by tests).
function DrawScreen:eraseShown(area, screen, live_only)
    if not self.pen_fast or not area then return false end
    screen = screen or Screen
    local c = self.canvas
    local x0, y0 = math.max(0, area.x0), math.max(0, area.y0)
    local x1, y1 = math.min(c.w, area.x1), math.min(c.h, area.y1)
    if x1 <= x0 or y1 <= y0 or (x1 - x0) * (y1 - y0) > DrawScreen.ERASE_FAST_AREA then return false end
    -- (under the toolbar or another control, or a sticky note's frame: the ordinary way, which paints them over it)
    for _i, hole in ipairs(self.holes or {}) do
        if x1 + c.x > hole.x and x0 + c.x < hole.x + hole.w and y1 + c.y > hole.y and y0 + c.y < hole.y + hole.h then return false end
    end
    if self.sticky then return false end
    local PenMode = require("gzreader_penmode")
    if PenMode.queued then return false end -- (an ordinary update on its way: pen mode has to wait for it)
    local ok, px, py, pw, ph = self:repaintArea(area, true)
    if not ok then return false end
    if not px then return true end -- (none of it on the page)
    local wx, wy = px + c.x, py + c.y -- (on the drawing screen; on the screen: + ox, oy)
    screen.bb:blitFrom(self.canvas_bb, wx + self.ox, wy + self.oy, px, py, pw, ph)
    local fast, live = PenMode.ink(screen, { { x = wx + self.ox, y = wy + self.oy, w = pw, h = ph } }, self:liveInk())
    if live then return true end
    -- Undo/Redo have no pen lift to finish a monochrome preview. Let
    -- their caller repaint both the area and the controls normally.
    if live_only then return false end
    if not fast then
        if PenMode.failed then
            self.pen_fast = false
            Log.info("drawing: the Kindle's pen mode can't be used here, ink shown as before:", tostring(PenMode.failed))
        end
        -- (the page is drawn already: only shown, the ordinary way)
        local shown = Geom:new{ x = wx + self.ox, y = wy + self.oy, w = pw, h = ph }
        UIManager:setDirty(self, function() return "ui", shown end)
        return true
    end
    -- its proper refresh (greys and all) with what the strokes left for the pause
    local wait = self._settle or {}
    self._settle = wait
    if wait.x0 then
        wait.x0, wait.y0 = math.min(wait.x0, wx), math.min(wait.y0, wy)
        wait.x1, wait.y1 = math.max(wait.x1, wx + pw), math.max(wait.y1, wy + ph)
    else
        wait.x0, wait.y0, wait.x1, wait.y1 = wx, wy, wx + pw, wy + ph
    end
    wait.grey = wait.grey or false
    wait.erased = true
    return true
end
--- Pixels of page a rubbed-out stroke's place may have to be shown in pen
--- mode: at most 20 of its small updates (gzreader_penmode's MAX_AREA, 6000
--- pixels each), about a line across half the Scribe's page. More: the ordinary way.
DrawScreen.ERASE_FAST_AREA = 120000

-- --------------------------------------------------------------- the input

--- Takes the touch screen's contacts while this screen is on top.
--- Beside a book: is this input frame the drawing's? It is when any of its
--- contacts began in the pane; a frame of contacts that all began on the
--- book goes to KOReader as usual (a tap or a swipe there turns the page).
--- A contact belongs where it first touched, wherever it goes after.
function DrawScreen:paneFrame(det, tevs)
    local p, slots = self.pane, self._pane_slots
    local ours, lifted = false, {}
    local pen_slot = self.sketch and self.sketch.pen_slot
    local function inPane(tev)
        local x, y = tev.x, tev.y
        if det and det.adjustGesCoordinate then -- (the screen turned: where that is on it)
            local ges = { ges = "tap", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }
            pcall(det.adjustGesCoordinate, det, ges)
            x, y = ges.pos.x, ges.pos.y
        end
        return x >= p.x and y >= p.y and x < p.x + p.w and y < p.y + p.h
    end
    for _i, tev in ipairs(tevs) do
        local down = tev.id ~= nil and tev.id ~= -1
        if down and slots[tev.slot] == nil and tev.x and tev.y then
            slots[tev.slot] = inPane(tev)
        end
        if slots[tev.slot] then ours = true end
        if pen_slot ~= nil and tev.slot == pen_slot then
            -- (the pen up, hovering or gone: the drawing's while it was last over the pane,
            -- so it knows the pen has left; else a finger was taken for a resting hand
            -- for seconds after writing)
            if not down and slots[tev.slot] == nil then
                if tev.x and tev.y and (tev.x ~= 0 or tev.y ~= 0) then self._pen_over = inPane(tev) end
                if self._pen_over then ours = true end
            elseif down then
                self._pen_over = slots[tev.slot] == true
            end
        end
        if not down then lifted[#lifted + 1] = tev.slot end
    end
    for _i, slot in ipairs(lifted) do slots[slot] = nil end
    return ours
end

--- Beside a book: what the drawing doesn't take (a tap or swipe on the book,
--- a key) goes on to the book under it; under a journal entry's prompt, to the entry.
function DrawScreen:handleEvent(event)
    local handled = InputContainer.handleEvent(self, event)
    if handled or not self.pane or self._closed then return handled end
    if self.sticky then
        -- the quick note's drawing: a tap outside it is ✕ (asks when something was drawn);
        -- nothing goes on to the book or Home under it
        local ges = event.handler == "onGesture" and event.args and event.args[1]
        if ges and ges.ges == "tap" and ges.pos and not ges.pos:intersectWith(self.dimen)
                and UIManager:getTopmostVisibleWidget() == self then
            self:cancel()
        end
        return true
    end
    if self.journal then
        local under = self.journal.under
        if under and UIManager:getTopmostVisibleWidget() == self then return under:handleEvent(event) end
        return handled
    end
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and ReaderUI and ReaderUI.instance
    if reader and UIManager:getTopmostVisibleWidget() == self then return reader:handleEvent(event) end
    return handled
end

--- The side of a tool's button in a pane `h` tall under a top bar `top`
--- tall, with `count` tools down the side (and the round button above them).
function DrawScreen.paneToolSize(h, top, count)
    local room = h - top - S(22) - S(8) - S(8) - S(12) - S(24)
    return math.max(S(30), math.min(S(48), math.floor(room / (count + 0.4))))
end

--- Beside a book: the paper as wide as the pane (a pane is half the screen:
--- a whole page in it would be a narrow strip), from its top; the rest is
--- reached by moving the page (a finger, or the hand tool).
function DrawScreen:fitPane()
    local sk = self.sketch
    local page = sk and sk:pageRect()
    -- (a journal's drawing is as wide as the screen: the whole page shows, as in the full screen)
    if not (self.pane and page and page.w > 0) or self.journal or self.sticky then return end
    local scale = math.min(Sketch.MAX_ZOOM or 4, self.canvas.w / page.w)
    if scale > 1.02 then sk:zoomBy(scale, page.x, page.y, 0, 0) end
end

function DrawScreen:hook()
    local input = Device.input
    local gd = input and input.gesture_detector
    if not gd or self._gd then return end
    self._gd = gd
    self._own_feed = rawget(gd, "feedEvent")
    local orig = gd.feedEvent
    local screen = self
    rawset(gd, "feedEvent", function(det, tevs)
        if (UIManager._gz_lock and UIManager._gz_lock.prompt) or screen._closed or UIManager:getTopmostVisibleWidget() ~= screen then return orig(det, tevs) end
        -- (beside a book: touches that began on the book are the book's, as KOReader reads them)
        if screen.pane and not screen:paneFrame(det, tevs) then return orig(det, tevs) end
        -- (the pen moved, on the page or hovering: no copy kept for a moment, see keepWait)
        screen._input_at = require("ui/time").now()
        -- (the pen's side button, as KOReader reads it: BTN_STYLUS or BTN_STYLUS2; held, the pen rubs out)
        if screen.sketch then
            local held = input.stylus_eraser_active == true or input.stylus_highlighter_active == true
            if held ~= screen.sketch.side_button then
                Log.info("drawing: the pen's side button", held and ("held (" .. DrawScreen.shortcut() .. ")") or "let go",
                    input.stylus_eraser_active and "BTN_STYLUS" or input.stylus_highlighter_active and "BTN_STYLUS2" or "")
            end
            if held and not screen.sketch.side_button then
                local id = DrawScreen.shortcut()
                screen.sketch.shortcut = id
                screen.sketch.shortcut_width = Sketch.nibWidth(id, DrawScreen.lastWidth(id), screen.sketch)
            end
            screen.sketch.side_button = held
        end
        local ok, err = pcall(screen.onContacts, screen, det, tevs)
        if not ok then Log.warn("drawing: input:", tostring(err)) end
        screen:stillHere()
        return {}
    end)
    -- A Kindle with a pen: its pressure and tilt from the digitizer itself, when
    -- the device KOReader reads the pen from doesn't pass them on (gzreader_penraw).
    if self.has_pen and not self.penraw then
        local PenRaw = require("gzreader_penraw")
        local raw, why = PenRaw.open()
        self.penraw = raw
        if raw then
            Log.info("drawing: pen pressure and tilt also read from", raw.name, raw.event, "abs", PenRaw.absCaps(raw.event))
        else
            Log.info("drawing: the pen's digitizer not read:", tostring(why))
        end
    end
    if self.pen_fast then
        require("gzreader_penmode").hook(Screen, UIManager)
        Log.info("drawing: the Kindle's pen mode will be used for ink")
    end
    -- (a tap still under way, e.g. the one that opened this screen, is forgotten)
    pcall(gd.dropContacts, gd)
    if input.clearTimeouts then pcall(input.clearTimeouts, input) end
end

--- Drawing keeps the Kindle awake. The touches are the drawing's (KOReader
--- never sees them as gestures), so KOReader's "InputEvent" hook didn't run
--- either, and AutoSuspend (which keeps the Kindle's own sleep timer back and
--- puts it to sleep after its idle time) took a page of drawing for an idle
--- Kindle: it fell asleep while you drew. Told at most once every few seconds.
DrawScreen.AWAKE_EVERY = 5
function DrawScreen:stillHere(now)
    now = now or os.time()
    if self._awake_at and now - self._awake_at < DrawScreen.AWAKE_EVERY then return false end
    self._awake_at = now
    local hook = UIManager.event_hook
    if hook and hook.execute then pcall(hook.execute, hook, "InputEvent") end
    return true
end

function DrawScreen:unhook()
    local gd = self._gd
    if not gd then return end
    rawset(gd, "feedEvent", self._own_feed)
    self._gd = nil
    if self._ink_timer then UIManager:unschedule(self._ink_timer); self._ink_timer = nil end
    if self._settle_timer then UIManager:unschedule(self._settle_timer); self._settle_timer = nil end
    do
        local PenMode = require("gzreader_penmode")
        local st = PenMode.unhook()
        -- (numbers only: how long pen mode's waits were, the long ones already written as they happened)
        if st and Log.enabled then Log.info(PenMode.waitSummary(st)) end
        if st then
            if self.live_available then
                Log.info("drawing: live colour updates", st.colour or 0, "fallback", PenMode.colour_failed == true)
                Log.info("drawing: toolbar in pen mode: switches", self._live_switches or 0,
                    "undo/redo", self._live_edits or 0, "at a pause", self._live_bars or 0)
            end
            -- (numbers only, for a report: how the pen mode went)
            Log.info(string.format("drawing: pen mode: on %d times, %d runs of ink in %d updates, %d the ordinary way; waited %.0f ms before and %.0f ms after%s",
                st.entered or 0, st.runs or 0, st.updates or 0, self._ink_ordinary or 0, (st.waited_before or 0) * 1000, (st.waited_after or 0) * 1000,
                PenMode.failed and ("; refused: " .. tostring(PenMode.failed)) or ""))
            -- (numbers only: how often a pause's update waited for the pen to go away)
            Log.info(string.format("drawing: pen mode: %d pauses' updates, put off %d times while the pen was near",
                self._settled or 0, self._settle_put_off or 0))
        end
    end
    -- (numbers only: full redraws and Lua's memory while the screen was open)
    if self._diag and Log.enabled then Log.info(self:diagSummary()) end
    if self.penraw then
        -- (numbers only: where the pen's pressure came from, for a report)
        Log.info("drawing: pen pressure from KOReader's events:", self._pressure_events or 0, "frames; from the digitizer:",
            self._pressure_raw or 0, "frames;", self.penraw.state.n or 0, "values read")
        require("gzreader_penraw").close(self.penraw)
        self.penraw = nil
    end
    pcall(gd.dropContacts, gd)
    local input = Device.input
    if input and input.clearTimeouts then pcall(input.clearTimeouts, input) end
end

--- One input frame from KOReader: contacts in screen coordinates, to the sketch.
function DrawScreen:onContacts(det, tevs)
    local time = require("ui/time")
    local slots, now = {}, nil
    -- (the digitizer's latest pressure and tilt, for the pen's slot when KOReader's event has none)
    local raw = self.penraw and require("gzreader_penraw").read(self.penraw)
    local pen_slot = Device.input and Device.input.pen_slot
    for _i, tev in ipairs(tevs) do
        local x, y = tev.x, tev.y
        if x and y then
            local ges = { ges = "tap", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }
            if det.adjustGesCoordinate then pcall(det.adjustGesCoordinate, det, ges) end
            -- (beside a book: from the pane's own corner)
            x, y = ges.pos.x - self.ox, ges.pos.y - self.oy
        end
        local pressure, tilt_x, tilt_y = tev.gz_pressure, tev.gz_tilt_x, tev.gz_tilt_y
        if pressure ~= nil then
            self._pressure_events = (self._pressure_events or 0) + 1
        elseif raw and raw.pressure ~= nil and pen_slot ~= nil and tev.slot == pen_slot then
            pressure, tilt_x, tilt_y = raw.pressure, tilt_x or raw.tilt_x, tilt_y or raw.tilt_y
            self._pressure_raw = (self._pressure_raw or 0) + 1
        end
        slots[#slots + 1] = { slot = tev.slot, id = tev.id, x = x, y = y, tool = tev.tool,
            pressure = pressure, tilt_x = tilt_x, tilt_y = tilt_y }
        if tev.timev and not now then now = time.to_s(tev.timev) end
    end
    -- How far behind the pen this frame is handled (the pen's samples are stamped by the
    -- kernel on the clock KOReader reads): behind, the ink is shown less often until it has
    -- caught up (DrawScreen.inkInterval).
    local real = time.to_s(time.now())
    self._lag = now and math.max(0, real - now) or 0
    if self._lag > 5 then self._lag = 0 end -- (not the same clock: nothing to go by)
    self._now = real
    now = now or real
    local cpu = os.clock()
    local out = self.sketch:frame(slots, now)
    self:apply(out)
    -- (how long a stroke's frames took to handle, for the long strokes' line in the log)
    local st = self._stroke_stats
    if st then st.cpu = (st.cpu or 0) + os.clock() - cpu end
end

local function intersects(a, x0, y0, x1, y1)
    return x1 >= a.x and x0 < a.x + a.w and y1 >= a.y and y0 < a.y + a.h
end

function DrawScreen:apply(out)
    if out.zoom then
        Log.info(string.format("drawing: zoom %.2fx -> %.2fx", out.zoom.from, out.zoom.to))
    end
    if (out.redraw or #out.segments > 0) and self.flyout then
        -- drawing puts an open panel away
        self.flyout = nil
        self:layoutBar()
        out.redraw = true
        out.area = nil -- (the panel's place too: the whole screen)
    end
    if out.panned then UIManager:setDirty(self, "ui") end
    if out.erased then
        -- (strokes rubbed out: on the Scribe in pen mode, their place shown as ink is; eraseShown)
        local es = self._erase_stats or { strokes = 0, fast = 0, ordinary = 0 }
        self._erase_stats = es
        es.strokes = es.strokes + out.erased
        if out.redraw and not out.view and self:eraseShown(out.area) then
            es.fast = es.fast + 1
            self:touched()
            out.redraw = false
        else
            es.ordinary = es.ordinary + 1
        end
    end
    if out.stroke_done and self._erase_stats then
        -- (numbers only, for a report: how the eraser's places were shown)
        local es = self._erase_stats
        self._erase_stats = nil
        Log.info(string.format("drawing: eraser: %d strokes rubbed out, their places shown %d times in pen mode, %d the ordinary way",
            es.strokes, es.fast, es.ordinary))
        -- (pen mode went off before the eraser lifted: their greys now, not at a pause that may not come)
        local wait = self._settle
        if wait and wait.erased and not (self.pen_fast and require("gzreader_penmode").on) then self:settle() end
    end
    if out.redraw then
        -- (the view moved, by a pinch or a finger: the page itself is as it was)
        if not out.view then self:touched() end
        -- (a pinch or a pan still going: the page as it was shown, scaled and moved, a quick
        -- look; drawn properly once, when the fingers lift; a stroke rubbed out: only where it was)
        if out.view and not out.view_final and self:previewView() then -- luacheck: ignore 542
        elseif out.view or not self:repaintArea(out.area) then self:redrawAll() end
    elseif #out.segments > 0 then
        self:touched()
        local screen_bb = Screen.bb
        local x0, y0, x1, y1
        local grey, coloured = false, false
        self._live_preview = self:liveInk()
        -- (ink again before what was left for a pause was done: it waits for the next pause)
        if self._settle_timer then UIManager:unschedule(self._settle_timer); self._settle_timer = nil end
        local c0 = self.canvas
        for _i, seg in ipairs(out.segments) do
            self:ink(seg, screen_bb)
            if self.pen_fast then
                -- (pen mode: each bit of line as a small update of its own; PenMode.split joins them)
                local r = seg[5]
                local sx0 = math.max(c0.x, math.floor(math.min(seg[1], seg[3]) - r) - 1)
                local sy0 = math.max(c0.y, math.floor(math.min(seg[2], seg[4]) - r) - 1)
                local sx1 = math.min(c0.x + c0.w, math.ceil(math.max(seg[1], seg[3]) + r) + 1)
                local sy1 = math.min(c0.y + c0.h, math.ceil(math.max(seg[2], seg[4]) + r) + 1)
                if sx1 > sx0 and sy1 > sy0 then
                    local list = self._pen_rects or {}
                    self._pen_rects = list
                    list[#list + 1] = { x = sx0 + self.ox, y = sy0 + self.oy, w = sx1 - sx0, h = sy1 - sy0 }
                end
            end
            -- (a grey tool without a grain, the highlighter: its real grey needs a refresh when the
            -- stroke ends. The pencil's specks are on the screen already as it draws, as dark as
            -- they'll be: no refresh after, which flashed the page at every stroke; the owner, 2026-11-17)
            -- (and a colour on a colour screen: its points are drawn black while the pen moves)
            if seg[7] and (not seg[8] or (seg[6] and self.has_color)) then grey = true end
            if seg[6] and self.has_color then coloured = true end
            local r = seg[5]
            x0 = math.min(x0 or math.huge, seg[1] - r, seg[3] - r)
            y0 = math.min(y0 or math.huge, seg[2] - r, seg[4] - r)
            x1 = math.max(x1 or -math.huge, seg[1] + r, seg[3] + r)
            y1 = math.max(y1 or -math.huge, seg[2] + r, seg[4] + r)
        end
        local c = self.canvas
        x0, y0 = math.max(c.x, math.floor(x0) - 1), math.max(c.y, math.floor(y0) - 1)
        x1, y1 = math.min(c.x + c.w, math.ceil(x1) + 1), math.min(c.y + c.h, math.ceil(y1) + 1)
        if x1 > x0 and y1 > y0 then
            -- (the ink is on the screen already: only a refresh, no repaint)
            -- (a grey tool's ink is on the screen as black points for now: the same fast refresh as the pen's)
            self:showInk(x0, y0, x1, y1)
            if grey then self._stroke_grey = true end
            -- (the stroke's area, cleaned up once it's done)
            local d = self._stroke_area
            if d then
                d.x0, d.y0, d.x1, d.y1 = math.min(d.x0, x0), math.min(d.y0, y0), math.max(d.x1, x1), math.max(d.y1, y1)
            else
                self._stroke_area = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
            end
            if coloured then self._stroke_area.colour = true end
        end
    end
    -- the lasso
    if out.loop then
        -- (its loop as it's drawn: dashes on the screen only, gone when the pen lifts)
        local screen_bb = Screen.bb
        local t = math.max(2, S(3))
        local x0, y0, x1, y1
        for _i, seg in ipairs(out.loop) do
            self._loop_phase = DrawScreen.dashed(screen_bb, seg[1] + self.ox, seg[2] + self.oy, seg[3] + self.ox, seg[4] + self.oy, t, self._loop_phase)
            x0, y0 = math.min(x0 or seg[1], seg[1], seg[3]), math.min(y0 or seg[2], seg[2], seg[4])
            x1, y1 = math.max(x1 or seg[1], seg[1], seg[3]), math.max(y1 or seg[2], seg[2], seg[4])
        end
        self:showInk(math.floor(x0) - 1, math.floor(y0) - 1, math.ceil(x1) + t + 1, math.ceil(y1) + t + 1)
    end
    if out.paste_at then
        self.paste_at = out.paste_at
        self:layoutBar()
        UIManager:setDirty(self, "ui")
    end
    if out.sel_preview then UIManager:setDirty(self, "ui") end
    if out.shape_preview then
        -- (a shape's outline following the pen: black on the page, so the quick refresh, and only where it is and was)
        local a = out.shape_preview
        local c = self.canvas
        local x0, y0 = math.max(c.x, c.x + a.x0 - 1), math.max(c.y, c.y + a.y0 - 1)
        local x1, y1 = math.min(c.x + c.w, c.x + a.x1 + 1), math.min(c.y + c.h, c.y + a.y1 + 1)
        if x1 > x0 and y1 > y0 then
            local region = Geom:new{ x = x0 + (self.ox or 0), y = y0 + (self.oy or 0), w = x1 - x0, h = y1 - y0 }
            self.shape_refreshes = (self.shape_refreshes or 0) + 1
            UIManager:setDirty(self, function() return "fast", region end)
        end
    end
    if out.sel_changed then
        -- (chosen, let go of, moved: the loop goes, the frame and its buttons are where they belong)
        self._loop_phase = nil
        self.paste_at = nil
        self:flushInk()
        self:layoutBar()
        UIManager:setDirty(self, "ui")
        local sel = self.sketch.selection
        Log.info("drawing: lasso,", sel and #sel.strokes or 0, "strokes and", sel and #(sel.pictures or {}) or 0, "pictures chosen")
    end
    if out.stroke_done then self:flushInk(true) end
    if out.stroke_done and self.sketch.hw then self:hwSoon() end
    if out.stroke_done then
        local d = self._stroke_area
        -- (over a picture: its greys shown properly again; only where the stroke is, not anywhere on its page)
        local over = d and self:inkRefresh(d) ~= "a2"
        -- Only a preview needs finishing. After successful live submissions
        -- a second refresh would flash the union of all the stroke bounds,
        -- exit pen mode and make the next stroke wait for the panel.
        -- flushInk keeps _stroke_live false if any batch fell back.
        local colour = d and not self._stroke_live and d.colour and self:colourCleanup()
        local clean = d and not self._stroke_live and (self._stroke_grey or over or colour)
        self._stroke_live, self._live_preview = nil, nil
        if d then
            local n = self._ink_counts or { quick = 0, picture = 0 }
            self._ink_counts = n
            if over then n.picture = n.picture + 1 else n.quick = n.quick + 1 end
        end
        -- Undo and Redo wake up or go to sleep
        local shown = self._shown or {}
        local bar = shown.undo ~= self.sketch:canUndo() or shown.redo ~= self.sketch:canRedo()
        if self.pen_fast and require("gzreader_penmode").on then
            -- Pen mode: nothing else may be on its way to the screen while ink is. What a
            -- stroke leaves to do (its area shown properly, a highlighter's grey, Undo waking
            -- up) waits for a pause in the writing (the Kindle's notebook does nothing at
            -- the end of a stroke either), all of it at once.
            local w = self._settle or {}
            self._settle = w
            if colour then w.colour = true end
            if clean then
                if w.x0 then
                    w.x0, w.y0, w.x1, w.y1 = math.min(w.x0, d.x0), math.min(w.y0, d.y0), math.max(w.x1, d.x1), math.max(w.y1, d.y1)
                else
                    w.x0, w.y0, w.x1, w.y1 = d.x0, d.y0, d.x1, d.y1
                end
                w.grey = w.grey or self._stroke_grey or false
            end
            w.bar = w.bar or bar
            if w.x0 or w.bar then
                self._settle_from = require("ui/time").now()
                self:settleSoon(DrawScreen.SETTLE)
            end
        else
            if clean then self:cleanStroke(d, self._stroke_grey) end
            if bar then self:refreshBar() end
        end
        self._stroke_area, self._stroke_grey = nil, nil
    end
    for _i, tap in ipairs(out.taps) do self:tapAt(tap.x, tap.y, tap.held) end
    if out.sticker_tap then self:stampSticker(out.sticker_tap.x, out.sticker_tap.y) end
    if out.sticker_box then self:stampSticker(nil, nil, out.sticker_box) end
    if out.text_tap then self:textTap(out.text_tap) end
    if out.pull then self:pullPanel() end
end

--- Is there a tint under the ink in (x0, y0)-(x1, y1)? A paper's shaded box (a planner page's
--- Ingredients), a photo, a sticker, a highlighter's stripe: somewhere a square of TINT_CELL
--- pixels is at least half neither white nor ink. Ruled lines, dots and squared paper aren't one.
--- `sample(x, y)` gives a pixel's lightest and darkest channel (0-255). Pure.
function DrawScreen.tintUnder(sample, x0, y0, x1, y1)
    local cell, step = DrawScreen.TINT_CELL, DrawScreen.TINT_STEP
    for cy = y0, y1 - 1, cell do
        for cx = x0, x1 - 1, cell do
            local n, tinted = 0, 0
            for y = cy, math.min(cy + cell, y1) - 1, step do
                for x = cx, math.min(cx + cell, x1) - 1, step do
                    local hi, lo = sample(x, y)
                    n = n + 1
                    if lo <= DrawScreen.TINT_LIGHT and hi >= DrawScreen.TINT_DARK then tinted = tinted + 1 end
                end
            end
            -- (a sliver at the area's edge with a few samples says little: only squares with enough of them)
            if n >= 16 and tinted * 2 >= n then return true end
        end
    end
    return false
end
-- (TINT_LIGHT: the palest shade counted: a planner's box is 8% of its colour on white, 245 or so
-- of 255. TINT_DARK: darker is ink, a line or a letter, which the pen's quick update shows fine.)
DrawScreen.TINT_CELL, DrawScreen.TINT_STEP, DrawScreen.TINT_LIGHT, DrawScreen.TINT_DARK = 48, 6, 251, 48

--- tintUnder for `d` (the drawing screen's pixels, as showInk has them) of the page as it's drawn now.
function DrawScreen:tintedUnder(d)
    local bb, c = self.canvas_bb, self.canvas
    if not (bb and c and d and d.x0) then return false end
    local w, h = bb:getWidth(), bb:getHeight()
    local x0, y0 = math.max(0, math.floor(d.x0 - c.x)), math.max(0, math.floor(d.y0 - c.y))
    local x1, y1 = math.min(w, math.ceil(d.x1 - c.x)), math.min(h, math.ceil(d.y1 - c.y))
    if x1 <= x0 or y1 <= y0 then return false end
    local ok, found = pcall(DrawScreen.tintUnder, function(x, y)
        local px = bb:getPixel(x, y):getColorRGB24()
        return math.max(px.r, px.g, px.b), math.min(px.r, px.g, px.b)
    end, x0, y0, x1, y1)
    return ok and found == true
end

-- Only the colour Kindle wrapper interprets the picture hint as a colour request.
-- UIManager drops that hint with hardware dithering disabled.
function DrawScreen:colourCleanup()
    if not self.has_color or Screen._gz_colour_refresh ~= true or Screen.night_mode then return false end
    local mode = require("device/kindle/gzcolourrefresh").mode()
    return mode == "every" or (Screen.hw_dithering and mode ~= "off" and mode ~= "nodither")
end

--- A finished stroke's area shown properly: a grey tool's (the highlighter:
--- the page painted again, so its real grey replaces the black points), or
--- ink on a paper (shown with a refresh that keeps the paper's greys).
---
--- `redrive` (pen mode's pause): where there's a tint under the ink, every pixel of the area is
--- driven again, not only the changed ones. The pen's quick updates (small DU rectangles along
--- the stroke) leave a shade paler inside each rectangle: a shaded box came out as a patchwork of
--- lighter blocks along everything written in it, and they stayed after the ink was rubbed out
--- (the owner's Scribe, a planner's Recipe page, 2026-12-15). An ordinary update doesn't touch
--- them: to the screen's driver those pixels hold the shade they should, so it leaves them be.
--- "flashpartial" is the page-turn update: all of the area, without the black flash.
function DrawScreen:cleanStroke(d, grey, redrive)
    local area = Geom:new{ x = d.x0 + self.ox, y = d.y0 + self.oy, w = d.x1 - d.x0, h = d.y1 - d.y0 }
    local mode = "ui"
    local colour = d.colour and self:colourCleanup()
    if redrive and not colour and self:tintedUnder(d) then
        mode = "flashpartial"
        self._tint_redrawn = (self._tint_redrawn or 0) + 1
    end
    -- The colour REAGL path already drives the whole region. [partial] avoids
    -- counting strokes as page turns and promoting them to flashing updates.
    if colour or (redrive and d.erased and mode == "flashpartial" and self:colourCleanup()) then
        UIManager:setDirty(self, function() return "[partial]", area, true end)
    elseif grey then
        UIManager:setDirty(self, function() return mode, area end)
    else
        UIManager:setDirty(nil, mode, area)
    end
end

--- Pen mode: what the strokes left for a pause in the writing, done now
--- (these are ordinary updates: gzreader_penmode turns pen mode off for them).
function DrawScreen:settle()
    if self._settle and self._settle.bar and not self._settle.x0 and self:liveToolbar() then return end
    if self._settle then require("gzreader_penmode").settled() end -- (when, for the log)
    local w = self._settle
    self._settle = nil
    if not w then return end
    self._settled = (self._settled or 0) + 1
    if w.x0 then self:cleanStroke(w, w.grey, true) end
    if w.bar then self:refreshBar() end
end

--- Pen mode: settle() in `wait` seconds, once the pen is away (settleWait).
function DrawScreen:settleSoon(wait)
    if self._settle_timer then UIManager:unschedule(self._settle_timer) end
    self._settle_timer = function()
        self._settle_timer = nil
        if self._closed then return end
        local again = self:settleWait()
        if again then
            self._settle_put_off = (self._settle_put_off or 0) + 1
            return self:settleSoon(again)
        end
        self:settle()
    end
    UIManager:scheduleIn(wait, self._settle_timer)
end

--- Not yet (seconds to wait), or nil: what the strokes left is done now.
--- It's an ordinary update, so pen mode goes off for it, and the next stroke's
--- first ink waits for it to be on the panel (gzreader_penmode's enter: a few
--- hundred ms) before pen mode comes back on. Done half a second after a
--- stroke, it ran into the next word's first stroke, which then began late.
--- So not while the pen is near the screen (on it, or hovering: about to write)
--- and moved in the last SETTLE_IDLE seconds; once it's lifted away, or held
--- still, it's done. SETTLE_LONGEST bounds the wait for a resting palm
--- or stale hover, but must never interrupt a drawing or erasing contact.
function DrawScreen:settleWait(now)
    local time = require("ui/time")
    now = now or time.now()
    local sk = self.sketch
    if sk and sk.drawing_slot and sk.contacts and sk.contacts[sk.drawing_slot] then return DrawScreen.SETTLE_RETRY end
    if self._settle_from and time.to_s(now - self._settle_from) >= DrawScreen.SETTLE_LONGEST then return nil end
    if sk and next(sk.contacts or {}) ~= nil then return DrawScreen.SETTLE_RETRY end
    local near = sk and sk.pen and sk.pen.near
    if near and self._input_at then
        local idle = time.to_s(now - self._input_at)
        if idle < DrawScreen.SETTLE_IDLE then return math.max(DrawScreen.SETTLE_RETRY, DrawScreen.SETTLE_IDLE - idle) end
    end
    return nil
end
--- Seconds without ink before a stroke's leftovers are done in pen mode (with the pen away).
DrawScreen.SETTLE = 0.5
--- Seconds the pen, still near the screen, hasn't moved before they're done anyway.
DrawScreen.SETTLE_IDLE = 1.5
--- Seconds after the last stroke when they're done whatever the pen does.
DrawScreen.SETTLE_LONGEST = 5
--- Seconds before looking again while the pen is on the page.
DrawScreen.SETTLE_RETRY = 0.25

--- The quick panel over the drawing (a pull down from the top), as at Home
--- and in a book. The drawing stays as it is under it; while the panel is
--- on top it gets the touches (`hook` hands them back to KOReader).
function DrawScreen:pullPanel()
    if not self.plugin then return false end
    if self.flyout then self:setFlyout(nil) end
    Log.info("drawing: the quick panel pulled down")
    require("gzreader_panel").show(self.plugin)
    return true
end

-- ----------------------------------------------------------- text boxes

--- A box's lines as KOReader lays them out: its text at its size, as wide as the box (canvas pixels).
function DrawScreen:textWidget(el)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local sk = self.sketch
    local px = math.max(6, math.floor((tonumber(el.fontSize) or 20) * sk.per_unit))
    local one = Screen:scaleBySize(100) / 100
    local size = math.max(6, math.floor(px / one))
    -- (a pen pal's answer: in a handwriting font, gzreader_drawask.lua)
    local face = require("gzreader_drawask").face(el, size) or Font:getFace("cfont", size)
    return TextBoxWidget:new{ text = el.text ~= "" and el.text or " ", face = face,
        width = math.max(S(20), math.floor((tonumber(el.width) or 100) * sk.per_unit)), fgcolor = Blitbuffer.COLOR_BLACK }
end

--- How tall a box's lines are, in scene units.
function DrawScreen:textHeight(el)
    local tw = self:textWidget(el)
    local h = tw:getSize().h
    tw:free()
    return h / self.sketch.per_unit
end

--- `tw`'s letters onto `dst` at (x, y), the page showing through between
--- them (TextBoxWidget paints a white box: the paper's lines went under it).
function DrawScreen.inkText(dst, tw, x, y)
    local src = tw._bb
    if not src then return tw:paintTo(dst, x, y) end
    local w, h = src:getWidth(), src:getHeight()
    -- (its letters as a mask: dark where the ink is)
    local mask = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    mask:blitFrom(src, 0, 0, 0, 0, w, h)
    mask:invertRect(0, 0, w, h)
    dst:colorblitFrom(mask, x, y, 0, 0, w, h, Blitbuffer.COLOR_BLACK)
    mask:free()
end

--- A box into the page (and the PNG's ink).
function DrawScreen:paintText(el)
    local cx, cy = self.sketch:toCanvas(tonumber(el.x) or 0, tonumber(el.y) or 0)
    local tw = self:textWidget(el)
    DrawScreen.inkText(self.canvas_bb, tw, math.floor(cx), math.floor(cy))
    DrawScreen.inkText(self.ink_bb, tw, math.floor(cx), math.floor(cy))
    tw:free()
end

--- A dashed line from (x0, y0) to (x1, y1) on `bb` (`phase`: where in the dash it starts; returns where it ends).
function DrawScreen.dashed(bb, x0, y0, x1, y1, t, phase)
    local dx, dy = x1 - x0, y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    local on, period = S(7), S(13)
    phase = phase or 0
    local n = math.max(1, math.ceil(len / 2))
    for i = 0, n do
        local d = len * i / n
        if (phase + d) % period < on then
            bb:paintRect(math.floor(x0 + dx * i / n), math.floor(y0 + dy * i / n), t, t, Blitbuffer.COLOR_BLACK)
        end
    end
    return (phase + len) % period
end

--- What the lasso chose: a dashed frame with a handle at each corner (where
--- it's being dragged to, while it is). On the screen only, never in the PNG.
--- A shape being dragged out: its outline as it is now, in the pen's width (on the
--- screen only; the shape itself is drawn on the page when the pen lifts).
function DrawScreen:paintShapePreview(bb, x, y)
    local sk = self.sketch
    local p = sk and sk.shape_preview
    if not p or #p.points < 2 then return end
    local c = self.canvas
    local r = Sketch.toolRadius(nil, sk:radius(p.width), nil)
    local rows = self:disc(r)
    for i = 2, #p.points do
        local a, b = p.points[i - 1], p.points[i]
        for _j, q in ipairs(Sketch.stamps(a[1], a[2], b[1], b[2], r)) do
            for dy = -r, r do
                local dx = rows[dy]
                local px, py = q[1] - dx, q[2] + dy
                -- (kept on the page: not over the bars)
                if py >= 0 and py < c.h then
                    local x0, x1 = math.max(0, px), math.min(c.w, px + 2 * dx + 1)
                    if x1 > x0 then bb:paintRect(x + x0, y + py, x1 - x0, 1, Blitbuffer.COLOR_BLACK) end
                end
            end
        end
    end
end

function DrawScreen:paintLasso(bb, x, y)
    local sk = self.sketch
    local sel = sk and sk.selection
    if not sel then return end
    local box = sel.preview or sk:selectionBox()
    if not box then return end
    local t = math.max(2, S(2))
    local x0, y0, x1, y1 = x + math.floor(box.x0), y + math.floor(box.y0), x + math.ceil(box.x1), y + math.ceil(box.y1)
    DrawScreen.dashed(bb, x0, y0, x1, y0, t)
    DrawScreen.dashed(bb, x1, y0, x1, y1, t)
    DrawScreen.dashed(bb, x0, y1, x1, y1, t)
    DrawScreen.dashed(bb, x0, y0, x0, y1, t)
    local hs = S(16)
    for _i, p in ipairs({ { x0, y0 }, { x1, y0 }, { x0, y1 }, { x1, y1 } }) do
        local hx, hy = p[1] - math.floor(hs / 2), p[2] - math.floor(hs / 2)
        bb:paintRect(hx, hy, hs, hs, Blitbuffer.COLOR_BLACK)
        bb:paintRect(hx + t, hy + t, hs - 2 * t, hs - 2 * t, Blitbuffer.COLOR_WHITE)
    end
end

--- The chosen box: a frame around it and its resize handle (on the screen only, never in the PNG).
function DrawScreen:paintSelection(bb, x, y)
    local el = self.text_sel
    if not el or self.sketch.text_gone[el] then return end
    local DrawText = require("gzreader_drawtext")
    local sk = self.sketch
    local r = DrawText.rect(el, function(sx, sy) return sk:toCanvas(sx, sy) end)
    local pad = S(4)
    bb:paintBorder(x + math.floor(r.x) - pad, y + math.floor(r.y) - pad, math.floor(r.w) + 2 * pad, math.floor(r.h) + 2 * pad,
        Size.border.thin, Blitbuffer.COLOR_BLACK, S(4))
    local hs = S(18)
    local hx, hy = x + math.floor(r.x + r.w) - math.floor(hs / 2), y + math.floor(r.y + r.h) - math.floor(hs / 2)
    bb:paintRect(hx, hy, hs, hs, Blitbuffer.COLOR_BLACK)
    bb:paintRect(hx + S(4), hy + S(4), hs - S(8), hs - S(8), Blitbuffer.COLOR_WHITE)
end

--- A tap with the text tool: on the chosen box, its words to change; on
--- another box, that one chosen; elsewhere, a new box there (or, with one
--- chosen, nothing chosen).
function DrawScreen:textTap(t)
    if t.el then
        if t.el == self.text_sel then return self:editText(t.el) end
        self.text_sel = t.el
        UIManager:setDirty(self, "ui")
        return
    end
    if self.text_sel then
        self.text_sel = nil
        UIManager:setDirty(self, "ui")
        return
    end
    return self:newText(t.x, t.y)
end

--- Asks for the words of a box: `text` to start with; on_done(text) or on_delete().
function DrawScreen:askText(title, text, on_done, on_delete, ok_text)
    local InputDialog = require("ui/widget/inputdialog")
    local d
    local row = { { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end } }
    if on_delete then
        row[#row + 1] = { text = _("Delete"), callback = function() UIManager:close(d); on_delete() end }
    end
    row[#row + 1] = { text = ok_text or (text == "" and _("Add") or _("Save")), is_enter_default = false, callback = function()
        local v = d:getInputText() or ""
        UIManager:close(d)
        on_done(v)
    end }
    d = InputDialog:new{ title = title, input = text, allow_newline = true, gz_multiline = true, gz_hash_key = true, buttons = { row } }
    self.text_dialog = d
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

--- A new box at canvas point (x, y): its words asked for, then on the page, chosen.
function DrawScreen:newText(x, y)
    local sk = self.sketch
    local c = self.canvas
    return self:askText(_("Text box"), "", function(text)
        if text:gsub("%s", "") == "" then return end
        local DrawText = require("gzreader_drawtext")
        local sx, sy = sk:toScene(x, y)
        local w = math.max(S(120), math.min(c.w * 0.5, c.w - x - S(16))) / sk.per_unit
        local el = DrawText.element(sx, sy, w, text, self.color)
        el.height = Drawing.round2(math.max(el.height, self:textHeight(el)))
        sk:addText(el)
        self.text_sel = el
        self:touched()
        self:redrawAll()
        Log.info("drawing: a text box added")
    end)
end

--- The chosen box's words: changed, or the box deleted.
function DrawScreen:editText(el)
    local sk = self.sketch
    return self:askText(_("Text box"), el.text, function(text)
        if text:gsub("%s", "") == "" then
            sk:removeText(el)
            self.text_sel = nil
        else
            local probe = { text = text, width = el.width, fontSize = el.fontSize }
            sk:changeText(el, { text = text, height = Drawing.round2(math.max(el.height, self:textHeight(probe))) })
        end
        self:touched()
        self:redrawAll()
    end, function()
        sk:removeText(el)
        self.text_sel = nil
        self:touched()
        self:redrawAll()
        Log.info("drawing: a text box deleted")
    end)
end

-- ---------------------------------------------------- handwriting to text

--- How writing is read now, for the text tool's panel.
function DrawScreen.hwEngineName(plugin)
    local e = require("gzreader_handwriting").engine(plugin)
    return e == "claude" and _("with Claude") or e == "openai" and _("online (your service)") or _("on the Kindle")
end

function DrawScreen.hwHow(plugin)
    local e = require("gzreader_handwriting").engine(plugin)
    if e == "kindle" then
        return _("Your writing is read on the Kindle: nothing leaves it, and no Wi-Fi is needed. It reads printed writing best: letters apart, English words and digits.\n\nFor joined-up writing, Claude or another online service reads much better: Settings → Accounts and services → Notes → Handwriting to text (on a Kindle with a pen: Settings → General → Pen).")
    end
    return T(_("Your writing is read %1: only the writing being read is sent, as a black-and-white picture, never the page or your other notes. Wi-Fi turns on for it.\n\nSettings → Accounts and services → Notes → Handwriting to text (on a Kindle with a pen: Settings → General → Pen) changes this."),
        DrawScreen.hwEngineName(plugin))
end

--- The text size (scene units) for writing whose lines are `line_h` canvas pixels high.
function DrawScreen:hwSize(line_h)
    local DrawText = require("gzreader_drawtext")
    local size = math.floor(line_h / self.sketch.per_unit * 0.7 + 0.5)
    return math.max(DrawText.SIZE * 0.8, math.min(48, size))
end

--- `strokes` (live, on this page) read as `text`: they go and the words go
--- in a text box: box `into` (the Write box) when given, at its end (a new
--- line when `newline`), else a new box where the writing was. One undo.
function DrawScreen:placeText(strokes, text, into, newline)
    local sk = self.sketch
    local live = {}
    for _i, st in ipairs(strokes) do if not st.gone then live[#live + 1] = st end end
    if #live == 0 or text:gsub("%s", "") == "" then return nil end
    local DrawText = require("gzreader_drawtext")
    local area = sk:strokesArea(live)
    local el, fields
    if into then
        local joined = (into.text or "") .. ((into.text or "") == "" and "" or (newline and "\n" or " ")) .. text
        local probe = { text = joined, width = into.width, fontSize = into.fontSize }
        el, fields = into, { text = joined, height = Drawing.round2(math.max(into.height, self:textHeight(probe))) }
    else
        local lines = 1
        for _l in text:gmatch("\n") do lines = lines + 1 end
        local size = self:hwSize((area.y1 - area.y0) / lines)
        local sx, sy = sk:toScene(area.x0, area.y0)
        local c = self.canvas
        local w = math.max(area.x1 - area.x0, math.min(c.w * 0.6, c.w - area.x0 - S(16))) / sk.per_unit
        el = DrawText.element(sx, sy, w, text, self.color, size)
        el.height = Drawing.round2(math.max(el.height, self:textHeight(el)))
    end
    sk:convertWriting(live, el, fields)
    self:touched()
    self:redrawAll()
    return el
end

--- The text tool's Write: the pen lifted, writing read a moment later
--- (DrawScreen.HW_PAUSE; a new stroke meanwhile puts it off).
function DrawScreen:hwSoon()
    local Hw = require("gzreader_handwriting")
    if not self._hw_task then
        self._hw_task = function()
            if self._closed then return end
            -- (still writing: later)
            if self.sketch.drawing_slot ~= nil then return UIManager:scheduleIn(Hw.PAUSE, self._hw_task) end
            self:hwNow()
        end
    end
    UIManager:unschedule(self._hw_task)
    UIManager:scheduleIn(Hw.PAUSE, self._hw_task)
end

--- What's been written with Write since the last reading: read, and into the box.
function DrawScreen:hwNow()
    local Hw = require("gzreader_handwriting")
    local sk = self.sketch
    local pending = {}
    for _i, st in ipairs(sk:live()) do
        if st.hw and not st.hw_reading then pending[#pending + 1] = st end
    end
    if #pending == 0 then return end
    for _i, st in ipairs(pending) do st.hw_reading = true end
    local area = sk:strokesArea(pending)
    -- into the box being written in, when this follows on from it (the same line, or the next)
    local into, newline = self.hw_box, false
    if into and (sk.text_gone[into] or not self:hwFollows(into, area)) then into = nil end
    if into then newline = self:hwNextLine(into, area) end
    local t0 = os.time()
    Hw.read(self.plugin, Hw.flat(pending), function(text, why)
        if self._closed or sk ~= self.sketch then return end
        for _i, st in ipairs(pending) do st.hw_reading = nil end
        if not text or text:gsub("%s", "") == "" then
            -- (not read: the writing stays as it is, and isn't tried again)
            for _i, st in ipairs(pending) do st.hw = nil end
            Log.info("drawing: writing not read:", tostring(why or "nothing in it"))
            if why then
                UIManager:show(require("ui/widget/infomessage"):new{ timeout = 3,
                    text = T(_("Your writing couldn't be read (%1). It's kept as you wrote it."), why) })
            end
            return
        end
        local el = self:placeText(pending, (text:gsub("\n+", " ")), into, newline)
        if el then
            self.hw_box = el
            Log.info("drawing: writing turned into text,", #pending, "strokes,", #text, "characters,", os.time() - t0, "s")
        end
    end, { radius = sk:radius(2) })
end

--- Does writing in canvas `area` follow on from box `el`: to its right on its
--- last line, or on the line under it, near its left edge?
function DrawScreen:hwFollows(el, area)
    local DrawText = require("gzreader_drawtext")
    local r = DrawText.rect(el, function(x, y) return self.sketch:toCanvas(x, y) end)
    local line = (el.fontSize or DrawText.SIZE) * 1.25 * self.sketch.per_unit
    local cy = (area.y0 + area.y1) / 2
    return cy >= r.y - line * 0.5 and cy <= r.y + r.h + line * 1.6 and area.x0 >= r.x - line * 2
end

function DrawScreen:hwNextLine(el, area)
    local DrawText = require("gzreader_drawtext")
    local r = DrawText.rect(el, function(x, y) return self.sketch:toCanvas(x, y) end)
    local line = (el.fontSize or DrawText.SIZE) * 1.25 * self.sketch.per_unit
    return (area.y0 + area.y1) / 2 > r.y + r.h + line * 0.2
end

--- The lasso's To text: the chosen writing read, shown to check and change,
--- then a text box where it was (Convert), or left as it is (Cancel).
function DrawScreen:selectionToText()
    local Hw = require("gzreader_handwriting")
    local sk = self.sketch
    local sel = sk.selection
    local strokes = {}
    for _i, st in ipairs(sel and sel.strokes or {}) do if not st.gone and #(st.points or {}) >= 2 then strokes[#strokes + 1] = st end end
    if #strokes == 0 then
        return UIManager:show(require("ui/widget/infomessage"):new{ timeout = 3, text = _("Choose some writing with the lasso first.") })
    end
    local busy = require("ui/widget/infomessage"):new{ text = _("Reading your writing…") }
    UIManager:show(busy)
    UIManager:forceRePaint()
    Log.info("drawing: lasso, to text:", #strokes, "strokes")
    Hw.read(self.plugin, Hw.flat(strokes), function(text, why)
        UIManager:close(busy)
        if self._closed then return end
        if not text or text:gsub("%s", "") == "" then
            return UIManager:show(require("ui/widget/infomessage"):new{ timeout = 4,
                text = why and T(_("Your writing couldn't be read (%1)."), why) or _("Nothing in it could be read as words.") })
        end
        self:askText(_("Text from your writing"), text, function(v)
            if self:placeText(strokes, v) then
                self.paste_at = nil
                self:layoutBar()
                UIManager:setDirty(self, "ui")
                Log.info("drawing: lasso, writing turned into text,", #v, "characters")
            end
        end, nil, _("Convert"))
    end, { radius = sk:radius(2) })
end

--- How fresh ink is put on the e-ink screen. A2 (the quickest) only goes
--- cleanly between black and white: from a grey pixel (a notepaper's lines,
--- a PDF page, a picture) its black came out light, so a stroke had gaps
--- wherever it crossed a ruled line (the owner's Scribe, 2026-11-16). With
--- a picture under the ink: DU ("fast"), which goes from any grey to black
--- (DrawScreen.inkRefreshFor).
--- How often the new ink is put on the screen, in seconds, for a pen `lag`
--- seconds ahead of what's handled. A pen reports a few hundred points a
--- second; a screen refresh for each took longer than the points came in,
--- so a long line fell further and further behind the pen (the owner,
--- 2026-11-17). The ink is always painted at once; it's shown at most this
--- often: 60 times a second, and only 8 while the drawing is behind, so
--- the handling catches up instead of falling further back.
function DrawScreen.inkInterval(lag)
    if (lag or 0) > DrawScreen.LAG_LIMIT then return DrawScreen.INK_BEHIND end
    return DrawScreen.INK_STEP
end
DrawScreen.INK_STEP, DrawScreen.INK_BEHIND, DrawScreen.LAG_LIMIT = 1 / 60, 1 / 8, 0.05

--- New ink in the screen rectangle (x0, y0)-(x1, y1): shown now, or with what comes next.
function DrawScreen:showInk(x0, y0, x1, y1)
    local d = self._ink_due
    if d then
        d.x0, d.y0, d.x1, d.y1 = math.min(d.x0, x0), math.min(d.y0, y0), math.max(d.x1, x1), math.max(d.y1, y1)
    else
        self._ink_due = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
    end
    local st = self._stroke_stats or { frames = 0, shown = 0, lag = 0 }
    self._stroke_stats = st
    st.frames, st.lag = st.frames + 1, math.max(st.lag, self._lag or 0)
    local now = self._now or 0
    if now - (self._ink_shown_at or 0) >= DrawScreen.inkInterval(self._lag) then return self:flushInk() end
    -- (the pen held still after this: what's due is shown a moment later all the same)
    if not self._ink_timer then
        self._ink_timer = function()
            self._ink_timer = nil
            if not self._closed then self:flushInk() end
        end
        UIManager:scheduleIn(self._live_preview and DrawScreen.inkInterval(self._lag) or DrawScreen.INK_BEHIND, self._ink_timer)
    end
end

--- Shows the ink that's due. `done`: the stroke ended (a long one's numbers go to the log).
function DrawScreen:flushInk(done)
    local d = self._ink_due
    if d then
        self._ink_due = nil
        self._ink_shown_at = self._now or 0
        if self._stroke_stats then self._stroke_stats.shown = self._stroke_stats.shown + 1 end
        local rects = self._pen_rects
        self._pen_rects = nil
        local fast, live = false, false
        if self.pen_fast and rects and #rects > 0 then
            -- (the Scribe's pen mode: small updates sent to the screen at once, not at the next repaint)
            local PenMode = require("gzreader_penmode")
            fast, live = PenMode.ink(Screen, rects, self._live_preview)
            if PenMode.failed then
                self.pen_fast = false
                Log.info("drawing: the Kindle's pen mode can't be used here, ink shown as before:", tostring(PenMode.failed))
            end
        end
        self._stroke_live = self._stroke_live ~= false and live == true
        if not fast then
            if self.pen_fast then self._ink_ordinary = (self._ink_ordinary or 0) + 1 end
            UIManager:setDirty(nil, self:inkRefresh(d), Geom:new{ x = d.x0 + self.ox, y = d.y0 + self.oy, w = d.x1 - d.x0, h = d.y1 - d.y0 })
        end
    end
    if done then
        local st = self._stroke_stats
        self._stroke_stats = nil
        -- (numbers only, for a report: how a long stroke kept up)
        if st and st.frames >= DrawScreen.LONG_STROKE then
            Log.info(string.format("drawing: a long stroke: %d frames, shown %d times, at most %.0f ms behind the pen, %.2f ms a frame to handle",
                st.frames, st.shown, st.lag * 1000, (st.cpu or 0) * 1000 / st.frames))
        end
    end
end
DrawScreen.LONG_STROKE = 300

--- The refresh for new ink in `area` ({ x0, y0, x1, y1 }, canvas pixels,
--- x1 and y1 just past it) of sketch `sk`'s page: DU ("fast") where a
--- picture of the page (its paper, a photo, a sticker) is under it, else A2.
--- No area: any picture on the page. It was any picture on the page for
--- every stroke: one sticker in a corner and all the ink was slower.
function DrawScreen.inkRefreshFor(locked, sk, area)
    for _i, el in ipairs(locked or {}) do
        if el.type == "image" and (not area or DrawScreen.pictureUnder(sk, el, area)) then return "fast" end
        -- (a sticky note or a filled shape made in Memos: a colour or a grey under the ink, as a picture is)
        if Shapes.filled(el) and (not area or DrawScreen.pictureUnder(sk, el, area)) then return "fast" end
    end
    if sk and DrawScreen.greyUnder(sk, area) then return "fast" end
    return "a2"
end

-- (the strokes of Memos' highlighter on each sketch, found again when its strokes change in number)
local memos_highlights = setmetatable({}, { __mode = "k" })

--- Whether Memos' own paper or highlighter puts a grey under ink in `area`
--- (as DrawScreen.inkRefreshFor's; none: anywhere on the page): its lined or
--- dotted paper, all over the page; a stroke of its highlighter, where it is.
function DrawScreen.greyUnder(sk, area)
    local paper = Shapes.paper(type(sk.base) == "table" and sk.base.appState, Drawing.PAPER)
    if paper and Shapes.paperShown(paper, sk.per_unit) then return true end
    local strokes = sk.strokes or {}
    local found = memos_highlights[sk]
    if not found or found.n ~= #strokes then
        found = { n = #strokes }
        for _i, st in ipairs(strokes) do if st.kind == "highlight" then found[#found + 1] = st end end
        memos_highlights[sk] = found
    end
    for _i, st in ipairs(found) do
        if not st.gone then
            if not area then return true end
            local b = sk:strokeBox(st)
            if b and b.x0 < area.x1 and b.x1 > area.x0 and b.y0 < area.y1 and b.y1 > area.y0 then return true end
        end
    end
    return false
end

--- Whether picture `el` is (partly) in `area` (canvas pixels, x1 and y1 just
--- past it): its box where paintPicture puts it; just beside it isn't in.
function DrawScreen.pictureUnder(sk, el, area)
    local x, y = tonumber(el.x) or 0, tonumber(el.y) or 0
    local ax, ay = sk:toCanvas(x, y)
    local bx, by = sk:toCanvas(x + (tonumber(el.width) or 0), y + (tonumber(el.height) or 0))
    ax, ay, bx, by = math.floor(ax + 0.5), math.floor(ay + 0.5), math.floor(bx + 0.5), math.floor(by + 0.5)
    return math.min(ax, bx) < area.x1 and math.max(ax, bx) > area.x0 and math.min(ay, by) < area.y1 and math.max(ay, by) > area.y0
end

--- The refresh for new ink in `d` ({ x0, y0, x1, y1 }, the drawing screen's
--- pixels, as showInk has them); no `d`: for ink anywhere on the page.
function DrawScreen:inkRefresh(d)
    local c = self.canvas
    local area = d and c and { x0 = d.x0 - c.x, y0 = d.y0 - c.y, x1 = d.x1 - c.x, y1 = d.y1 - c.y }
    return DrawScreen.inkRefreshFor(self.sketch.locked, self.sketch, area)
end

function DrawScreen:tapAt(x, y, held)
    -- (the voice note's bubble is over the page: a tap on it is its own; this screen reads the touches itself)
    local VB = package.loaded["gzreader_voicebubble"]
    if VB and VB.shown and VB.inside(VB.shown.dimen, x, y) then return VB.shown:tapped(held) end
    for i = #self.buttons, 1, -1 do -- (an open panel's buttons are last: first asked)
        local b = self.buttons[i]
        local r = b.rect
        if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
            if b.tool.passive then return end
            return self:use(b.tool)
        end
    end
    -- a tap beside an open panel puts it away
    if self.flyout and not intersects(self.frames.flyout, x, y, x, y) then self:setFlyout(nil); return end
    -- writing on a PDF: a tap on one of the page's links follows it
    if self.sheet then
        local link = self:linkAt(x, y)
        if link then return self:followLink(link) end
    end
end

-- ------------------------------------------------------------ a PDF's links

--- The links of the page shown (writing on a PDF), read from the PDF the first time: PdfMarkup.links.
function DrawScreen:pageLinks()
    local p = self.page
    if not (p and p.links) then return {} end
    if not p.link_list then
        local ok, list = pcall(p.links)
        p.link_list = ok and type(list) == "table" and list or {}
        if Log.enabled then Log.info("drawing: PDF page", p.pdf_page, "has", #p.link_list, "link(s)") end
    end
    return p.link_list
end

--- The link under `x`, `y` (the screen), on the page shown; a finger's width to spare.
function DrawScreen:linkAt(x, y)
    local links = self:pageLinks()
    if #links == 0 or not self.sketch then return nil end
    local r = self.sketch:pageRect()
    if not r or r.w <= 0 or r.h <= 0 then return nil end
    local cx, cy = x - self.canvas.x, y - self.canvas.y
    local spare = S(DrawScreen.LINK_SPARE)
    return require("gzreader_pdfmarkup").linkAt(links, (cx - r.x) / r.w, (cy - r.y) / r.h, spare / r.w, spare / r.h)
end
DrawScreen.LINK_SPARE = 6 -- (px round a link that still count as on it: a finger is wider than a pen)

--- Follows `link` (PdfMarkup.links'): another page of the PDF is turned to;
--- a note or a web address goes to the sheet's `open_link` (gzreader_notes).
function DrawScreen:followLink(link)
    local t = link.target
    if t.kind == "page" then
        for i, p in ipairs(self.pages) do
            if p.pdf_page == t.page then
                Log.info("drawing: a PDF link to page", t.page)
                if i ~= self.index then self:showPage(i) end
                return true
            end
        end
        return false
    end
    Log.info("drawing: a PDF link to", t.kind == "memo" and "a note" or "an address")
    if self.sheet and self.sheet.open_link then return self.sheet.open_link(t, self) end
    return false
end

--- ⋮ → Links on this page: every link of the page, to follow one (a Kindle without a pen, where a finger draws).
function DrawScreen:showLinks()
    local links = self:pageLinks()
    local dialog
    local rows = {}
    for _i, l in ipairs(links) do
        local t = l.target
        local text = t.kind == "page" and T(_("Page %1"), t.page) or t.kind == "memo" and _("A note in Memos")
            or tostring(t.url):gsub("^mailto:", "")
        rows[#rows + 1] = { { text = text, align = "left", callback = function()
            UIManager:close(dialog); self:followLink(l)
        end } }
    end
    rows[#rows + 1] = { { text = _("Close"), align = "left", callback = function() UIManager:close(dialog) end } }
    dialog = ButtonDialog:new{ title = #links == 1 and _("1 link on this page") or T(_("%1 links on this page"), #links), buttons = rows }
    UIManager:show(dialog)
    self.links_dialog = dialog
    return dialog
end

-- Only these tools share the same layout and heading. Opening or closing
-- a panel, changing the hint or clearing a selection needs a normal repaint.
local plain_tools = { pen = true, eraser = true, highlighter = true, shape = true }

--- Keep an active Scribe Colorsoft pen session going. A normal UI refresh
--- would wait out the ink's 300 ms, then the next stroke would wait for UI.
--- Paint only the changed buttons and, for Undo/Redo, the small patch of
--- paper the eraser can already show in full colour. No change to the waits
--- when we actually have to switch modes.
function DrawScreen:liveToolbar(previous, area)
    local live = self:liveInk()
    if not live or self._closed or self.pane or self.sticky or self.flyout or not self._shown
        or not self.frames or not self.frames.toolbar or self.frames.selmenu or self.frames.paste
        or self._ink_due or self._stroke_area or (self._settle and self._settle.x0)
        or not plain_tools[self.tool] or (previous and not plain_tools[previous]) then return false end
    local pm = require("gzreader_penmode")
    local bubble = package.loaded["gzreader_voicebubble"]
    if not pm.on or pm.queued or pm.recovering or pm.failed or (bubble and bubble.shown)
        or next(self.sketch.contacts) or UIManager:getTopmostVisibleWidget() ~= self then return false end

    local undo, redo = self.sketch:canUndo(), self.sketch:canRedo()
    local changed = { undo = self._shown.undo ~= undo, redo = self._shown.redo ~= redo }
    if previous then changed[previous], changed[self.tool] = true, true end
    if area and not self:eraseShown(area, Screen, true) then return false end
    local rects = {}
    for _i, b in ipairs(self.buttons) do
        if b.group == "toolbar" and changed[b.tool.id] then
            -- paintButton inverts the selected icon on a white background.
            -- Leave the rounded frame alone, including at the top corner.
            local r, m = b.rect, S(2)
            local x, y = self.ox + r.x + m, self.oy + r.y + m
            local w, h = r.w - 2 * m, r.h - 2 * m
            Screen.bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
            self:paintButton(Screen.bb, self.ox, self.oy, b)
            rects[#rects + 1] = { x = x, y = y, w = w, h = h }
        end
    end
    if #rects > 0 then
        local _, sent = pm.ink(Screen, rects, live)
        if not sent then return false end
    end
    self._shown = { undo = undo, redo = redo }
    -- A first stroke may already have scheduled the very same buttons.
    if self._settle_timer then UIManager:unschedule(self._settle_timer); self._settle_timer = nil end
    self._settle = nil
    if previous then self._live_switches = (self._live_switches or 0) + 1
    elseif area then self._live_edits = (self._live_edits or 0) + 1
    else self._live_bars = (self._live_bars or 0) + 1 end
    return true
end

--- The toolbar (and the other controls) drawn again.
function DrawScreen:refreshBar()
    -- (Undo or Redo woke up or went to sleep: only the tools change, so only they are
    -- refreshed; it was the whole screen, after the first stroke of every drawing)
    local f = self.frames and self.frames.toolbar
    if f and f.w and f.w > 0 then
        local area = Geom:new{ x = f.x + self.ox, y = f.y + self.oy, w = f.w, h = f.h }
        UIManager:setDirty(self, function() return "ui", area end)
    else
        UIManager:setDirty(self, "ui")
    end
end

function DrawScreen:setFlyout(which)
    self.flyout = which
    self:layoutBar()
    UIManager:setDirty(self, "ui")
end

--- The pen's colour ("#rrggbb"; memos' ink: its own colour or nil), kept for next time.
function DrawScreen:setColor(hex)
    self.color = Sketch.inkColor(hex)
    if self.tool ~= "shape" then self.tool = "pen" end
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_color", self.color or Drawing.INK) end
    self:syncTool()
end

--- The highlighter's colour, kept for next time; the highlighter in hand.
function DrawScreen:setHighlight(hex)
    self.hl_color = hex
    self.tool = "highlighter"
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_hl_color", hex) end
    self:syncTool()
end

function DrawScreen:customColour()
    local highlight = self.flyout == "highlighter"
    local title = highlight and _("Highlighter colour") or _("Pen colour")
    local initial = highlight and self.hl_color or self.color or Drawing.INK
    local panel = self.frames and self.frames.flyout
    local anchor = panel and { x = panel.x + self.ox, y = panel.y + self.oy, w = panel.w, h = panel.h }
    require("gzreader_colourwheel").show(title, initial, function(hex)
        if self._closed then return end
        if G_reader_settings then
            G_reader_settings:saveSetting("gzreader_drawing_recent_inks", recentInks(hex))
        end
        if highlight then self:setHighlight(hex) else self:setColor(hex) end
        self:setFlyout(nil)
    end, anchor)
end

--- A pen Kindle: draw with a finger (true), as the Kindles without a pen do, or
--- with the pen (false: fingers don't draw, a hand can rest on the screen, and
--- a finger moves a zoomed page). Kept for next time.
function DrawScreen:setDrawWithFinger(on)
    if not self.has_pen then return end
    self.pen_only = not on
    if self.sketch then self.sketch.pen_only = self.pen_only end
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_draw_with_finger", on == true) end
    Log.info("drawing: draw with", on and "a finger" or "the pen")
    self:layoutBar()
    UIManager:setDirty(self, "ui")
end

--- The tool in hand ("pen", "highlighter", "shape", "eraser"), and the pen's width.
function DrawScreen:setTool(tool, width)
    if tool ~= "text" and self.text_sel then self.text_sel = nil; UIManager:setDirty(self, "ui") end
    self.tool = tool
    if width then
        self.width = width
        if G_reader_settings then G_reader_settings:saveSetting(widthKey(self.writing), width) end
    end
    self:syncTool()
end

--- The writing tool (Sketch.TOOL_IDS), kept for next time; the pen in hand
--- (the highlighter: its own button).
function DrawScreen:setWriting(id)
    if not Sketch.TOOL_STYLE[id] then return end
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_writing", id) end
    if id == "highlighter" then
        self:setTool("highlighter")
    else
        self.writing = id
        self.width = DrawScreen.lastWidth(id)
        self:setTool("pen")
    end
    Log.info("drawing: writing with the", id)
end

--- A setting kept for next time.
local function keep(key, value)
    if G_reader_settings then G_reader_settings:saveSetting(key, value) end
end

--- The drawing's name (a new drawing's), asked for in a small window.
function DrawScreen:rename()
    if not self.meta then return end
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = _("Name this drawing"),
        input = self.meta.title,
        input_hint = _("Untitled drawing"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                self.meta.title = (dialog:getInputText() or ""):gsub("[\r\n]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
                UIManager:close(dialog)
                self.changed = true
                UIManager:setDirty(self, "ui")
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- Tag `name` on the drawing, or off it when it's there.
function DrawScreen:toggleTag(name)
    if not self.meta then return end
    self.meta.tags = require("gzreader_newdrawing").toggle(self.meta.tags, name)
    self.changed = true
end

--- A tag of your own, asked for in a small window.
function DrawScreen:newTag()
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = _("New tag"),
        input_hint = _("tag"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local name = require("gzreader_noteeditor").cleanTag(dialog:getInputText() or "")
                UIManager:close(dialog)
                if name ~= "" then
                    local had = false
                    for _i, t in ipairs(self.meta.tags) do if t == name then had = true end end
                    if not had then self:toggleTag(name) end
                end
                self:setFlyout("tags")
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- The pen's shortcut button: the next tool (Settings → Notes has the same choice).
function DrawScreen:nextShortcut()
    local now, list = DrawScreen.shortcut(), Sketch.SHORTCUTS
    local k = 1
    for i, id in ipairs(list) do if id == now then k = i end end
    local id = list[k % #list + 1]
    keep("gzreader_drawing_shortcut", id)
    Log.info("drawing: the pen's shortcut button:", id)
end

function DrawScreen:use(t)
    if self:lookOnly(t) then return end
    local sk = self.sketch
    -- a tool: taken in hand; again: its choices
    local function tool(id)
        if self.tool == id then return self:setFlyout(self.flyout ~= id and id or nil) end
        local previous = self.tool
        self:setTool(id)
        if not self:liveToolbar(previous) then self:setFlyout(nil) end
    end
    -- (Paste was on offer and something else was tapped: put away)
    if self.paste_at and t.id ~= "paste" then
        self.paste_at = nil
        self:layoutBar()
        UIManager:setDirty(self, "ui")
    end
    if t.writing then self:setWriting(t.writing); self:setFlyout("pen") -- (stays open: a thickness next)
    elseif t.width then self:setTool(self.tool == "shape" and "shape" or "pen", t.width); self:setFlyout(nil)
    elseif t.hl_width then
        self.hl_width = t.hl_width
        keep("gzreader_drawing_hl_width", t.hl_width)
        self:setTool("highlighter"); self:setFlyout(nil)
    elseif t.shape then
        self.shape = t.shape
        keep("gzreader_drawing_shape", t.shape)
        self:setTool("shape"); self:setFlyout(nil)
        Log.info("drawing: shape", t.shape)
    elseif t.id == "erase-parts" then
        self.erase_parts = not self.erase_parts
        keep("gzreader_drawing_erase_parts", self.erase_parts)
        self:setTool("eraser"); self:setFlyout(nil)
    elseif t.eraser_width then
        self.eraser_width = t.eraser_width
        keep("gzreader_drawing_eraser_width", t.eraser_width)
        self:setTool("eraser"); self:setFlyout(nil)
    elseif t.id == "custom-colour" then self:customColour()
    elseif t.hl_color then self:setHighlight(t.hl_color); self:setFlyout(nil)
    elseif t.color then self:setColor(t.color); self:setFlyout(nil)
    elseif t.tagname then self:toggleTag(t.tagname); self:setFlyout("tags")
    elseif t.id == "newtag" then self:newTag()
    elseif t.id == "sticker" then
        -- none chosen yet, or in hand already: the stickers to choose from; else the one chosen last, in hand
        if self.tool == "sticker" or not self.sticker then self:setFlyout(nil); self:pickSticker()
        else self:setTool("sticker"); self:setFlyout(nil) end
    elseif t.id == "tag" then self:setFlyout(self.flyout ~= "tags" and "tags" or nil)
    elseif t.id == "title" then self:setFlyout(nil); self:rename()
    elseif t.id == "smooth-pen" then
        self.smooth_pen = not self.smooth_pen
        keep("gzreader_smooth_pen", self.smooth_pen)
        self:syncTool()
        self:setFlyout("pen")
    elseif t.id == "snap" then
        self.snap_shapes = not self.snap_shapes
        keep("gzreader_drawing_snap", self.snap_shapes)
        self:syncTool()
        Log.info("drawing: draw and hold for clean shapes", self.snap_shapes and "on" or "off")
        self:setFlyout("shape")
    elseif t.id == "live-colour" then
        self.live_enabled = not self.live_enabled
        keep("gzreader_drawing_live_colour", self.live_enabled)
        self:setFlyout("pen")
    elseif t.id == "pressure" then
        self.pressure_on = not self.pressure_on
        keep("gzreader_drawing_pressure", self.pressure_on)
        self:syncTool()
        self:setFlyout("pen") -- (laid out again: its switch changed)
    elseif t.id == "pen" or t.id == "highlighter" or t.id == "shape" or t.id == "eraser" then tool(t.id)
    elseif t.id == "lasso" then
        -- the lasso: a loop around strokes chooses them (to move, resize, copy, cut, delete)
        self:setTool("lasso"); self:setFlyout(nil)
        Log.info("drawing: the lasso")
    elseif t.id == "sel-copy" then
        -- (as the Kindle's: copied, and let go of; a tap on an empty place then offers Paste)
        local n = sk.selection and #sk.selection.strokes or 0
        if sk:lassoCopy() then
            sk:clearSelection()
            Log.info("drawing: lasso,", n, "strokes copied")
        end
        self:layoutBar()
        UIManager:setDirty(self, "ui")
    elseif t.id == "sel-cut" or t.id == "sel-delete" then
        local n = sk.selection and #sk.selection.strokes or 0
        local changed, area
        if t.id == "sel-cut" then changed, area = sk:lassoCut() else changed, area = sk:lassoDelete() end
        if changed then
            self:touched()
            Log.info("drawing: lasso,", n, "strokes", t.id == "sel-cut" and "cut" or "deleted")
            self:layoutBar()
            if not self:repaintArea(area) then self:repaintCanvas() end
        else
            self:layoutBar()
        end
        UIManager:setDirty(self, "ui")
    elseif t.id == "sel-tidy" then
        -- the writing chosen: lines made level, words even in size and spacing
        local Tidy = require("gzreader_tidy")
        local changed, area, sum = Tidy.apply(sk, sk.selection and sk.selection.strokes)
        Log.info("drawing: lasso, tidy:", sum.lines, "lines,", sum.words, "words;", sum.turned, "turned level,",
            sum.moved, "words set on the line,", sum.sized, "resized,", sum.spaced, "lines spaced evenly")
        sk:clearSelection()
        self:layoutBar()
        if changed then
            self:touched()
            if not self:repaintArea(area) then self:repaintCanvas() end
        else
            UIManager:show(require("ui/widget/infomessage"):new{ timeout = 3,
                text = _("That writing is already tidy (or isn't writing: shapes and highlighter aren't tidied).") })
        end
        UIManager:setDirty(self, "ui")
    elseif t.id == "paste" then
        local at = self.paste_at
        self.paste_at = nil
        local changed, area
        if at then changed, area = sk:lassoPaste(at.x, at.y) end
        if changed then
            self:touched()
            Log.info("drawing: lasso,", #sk.selection.strokes, "strokes pasted")
            if not self:repaintArea(area) then self:repaintCanvas() end
        end
        self:layoutBar()
        UIManager:setDirty(self, "ui")
    elseif t.id == "hand" then
        -- the hand: the pen (or a finger) moves the page about, and nothing is drawn
        self:setTool("hand"); self:setFlyout(nil)
        Log.info("drawing: the hand tool")
    elseif t.id == "fingers" then
        self:setDrawWithFinger(self.pen_only)
    elseif t.id == "text" then
        -- (in hand already: its panel, Type or Write by hand)
        if self.tool == "text" then self:setFlyout(self.flyout ~= "text" and "text" or nil)
        else self:setTool("text"); self:setFlyout(nil) end
        Log.info("drawing: the text tool", self.write_text and "(write by hand)" or "")
    elseif t.id == "write-text" then
        self.write_text = not self.write_text
        keep("gzreader_drawing_write_text", self.write_text)
        self.hw_box = nil
        self:setTool("text")
        Log.info("drawing: the text tool:", self.write_text and "write by hand" or "type")
        self:setFlyout("text")
    elseif t.id == "hw-how" then
        self:setFlyout(nil)
        UIManager:show(require("ui/widget/infomessage"):new{ text = DrawScreen.hwHow(self.plugin) })
    elseif t.id == "sel-text" then
        self:selectionToText()
    elseif t.id == "more" or t.id == "options" then self:setFlyout(self.flyout ~= t.id and t.id or nil)
    elseif t.id == "shortcut" then self:nextShortcut(); self:setFlyout("more")
    elseif t.id == "undo" or t.id == "redo" then
        local changed, area
        if t.id == "undo" then changed, area = sk:undo() else changed, area = sk:redo() end
        if changed then
            self:touched()
            -- (a stroke taken back or put back: only where it is; and the tools, for Undo and Redo themselves)
            if area and self:liveToolbar(nil, area) then return end
            if self:repaintArea(area) then self:refreshBar() else self:redrawAll() end
        end
    elseif t.id == "clear" then
        self.flyout = nil
        self:layoutBar()
        if sk:clear() then self:touched() end
        self:redrawAll()
    elseif t.id == "delete-page" then
        self.flyout = nil
        self:layoutBar()
        self:redrawAll()
        self:askDeletePage(self.index)
    elseif t.id == "whole" then
        self.flyout = nil
        self:layoutBar()
        sk:unzoom()
        self:redrawAll()
    elseif t.id == "cancel" and self.journal and not t.row then
        -- a journal entry's drawing: back to the whole entry, the drawing kept
        self.flyout = nil; self.after = "entry"; self:done()
    elseif t.id == "cancel" then self.flyout = nil; self:layoutBar(); self:cancel()
    elseif t.id == "links" then self:setFlyout(nil); self:showLinks()
    elseif t.id == "print-page" or t.id == "print-all" then self:setFlyout(nil); self:askPrint(t.id == "print-all")
    elseif t.id == "typing" then
        -- a journal entry's drawing, or the quick note's: back to typing (the drawing kept)
        Log.info("drawing:", self.sticky and "quick note" or "journal", "back to typing")
        self.after = "typing"; self:done()
    elseif t.id == "show-note" then
        -- (what was written is saved first, then the note shown)
        Log.info("drawing: show as a note")
        self.after = "note"; self:done()
    elseif t.id == "archive-note" or t.id == "delete-note" then
        self.flyout = nil
        self:layoutBar()
        self:redrawAll()
        Log.info("drawing:", t.id)
        if t.id == "archive-note" then self.note_actions.archive(self) else self.note_actions.delete(self) end
    elseif t.id == "done" then
        -- (a journal entry's: Save, the drawing kept and the entry saved)
        if self.journal then self.after = "save" end
        self:done()
    elseif t.sticky_paper then
        require("gzreader_notepaper").setStickyLast(t.sticky_paper)
        self.flyout = nil
        self:layoutBar()
        if t.sticky_paper ~= self.sketch:paper() then self:setPaper(t.sticky_paper) else self:redrawAll() end
    elseif t.id == "paper" and self.sticky then self:setFlyout(self.flyout ~= "sticky-paper" and "sticky-paper" or nil)
    elseif t.id == "paper" then self:pickPaper()
    elseif t.id == "pages" then self:showPages()
    elseif t.id == "side" then
        self.toolbar_side = self.toolbar_side == "left" and "right" or "left"
        keep("gzreader_drawing_toolbar_side", self.toolbar_side)
        self:setFlyout(nil)
    elseif t.id == "hide" or t.id == "show" then
        self.toolbar_hidden = t.id == "hide"
        self:setFlyout(nil)
    elseif t.id == "topfold" then
        self.top_hidden = not self.top_hidden
        self:setFlyout(nil)
        UIManager:setDirty(self, "ui")
        Log.info("drawing: the top bar", self.top_hidden and "folded away" or "shown")
    elseif t.id == "prev" then if self.index > 1 then self:showPage(self.index - 1) end
    elseif t.id == "next" then if self.index < #self.pages then self:showPage(self.index + 1) end
    elseif t.id == "newpage" or t.id == "newpage2" then self.flyout = nil; self:newPage()
    elseif t.id == "immich" then self:setFlyout(nil); self:pickPictures()
    elseif t.id == "ask" then self:setFlyout(nil); require("gzreader_drawask").tap(self)
    elseif t.fn and t.id:sub(1, 5) == "note-" then
        -- (the note's own icons: the editor behind does it, as in its bar)
        self:setFlyout(nil)
        t.fn()
    end
end

-- ------------------------------------------------------------------ pages

--- + New page: another drawing for the note, on the last paper chosen,
--- after page `after` (the page shown).
function DrawScreen:newPage(after)
    after = after or self.index
    -- (writing on a PDF: its pages stay together; a page of your own goes after them)
    if self.sheet then after = #self.pages end
    table.insert(self.pages, after + 1, { new = true, paper = self:newPagePaper(), modified = true })
    self.changed = true
    if after + 1 < #self.pages then self.reordered = true end
    self:showPage(after + 1)
    Log.info("drawing: a new page,", #self.pages, "now")
end

--- A copy of page `i`, after it.
function DrawScreen:duplicatePage(i)
    -- (a drawing that couldn't be read is here as its picture only: a copy of that would be a new drawing of a picture)
    if self.pages[i].broken then return false end
    local sk = self:sketchOf(self.pages[i])
    if not sk then return false end
    -- (Drawing.encode raises on a page it won't put into text: then there's no copy, as when it can't be read back)
    local ok, copy = pcall(function() return Drawing.decode(Drawing.encode(sk:scene())) end)
    if not ok or not copy then return false end
    table.insert(self.pages, i + 1, { new = true, modified = true, sketch = self:newSketch(copy) })
    self.changed, self.reordered = true, true
    Log.info("drawing: page", i, "duplicated")
    return true
end

--- Moves page `i` one place (`d`: -1 earlier, 1 later).
function DrawScreen:movePage(i, d)
    local j = i + d
    if j < 1 or j > #self.pages then return false end
    self.pages[i], self.pages[j] = self.pages[j], self.pages[i]
    if self.index == i then self.index = j elseif self.index == j then self.index = i end
    self.changed, self.reordered = true, true
    return true
end

--- Asks before taking page `i` off the note (⋮ → Delete page…).
function DrawScreen:askDeletePage(i)
    local dialog
    dialog = ButtonDialog:new{ title = T(_("Delete page %1?"), i), buttons = {
        { { text = _("Delete the page"), align = "left", callback = function()
            UIManager:close(dialog); self:deletePage(i)
        end } },
        { { text = _("Keep it"), align = "left", callback = function() UIManager:close(dialog) end } },
    } }
    UIManager:show(dialog)
    return dialog
end

--- Takes page `i` off the note (the only page: emptied instead).
function DrawScreen:deletePage(i)
    local p = table.remove(self.pages, i)
    if not p then return false end
    self.gone[#self.gone + 1] = p
    self:freePictures(p)
    if p.thumb then p.thumb:free(); p.thumb = nil end
    if #self.pages == 0 then self.pages[1] = { new = true, paper = self:newPagePaper(), modified = true } end
    self.changed = true
    self:showPage(math.max(1, math.min(self.index > i and self.index - 1 or self.index, #self.pages)), true)
    Log.info("drawing: page", i, "deleted,", #self.pages, "left")
    return true
end

-- ------------------------------------------------------------ printing

--- Printing is offered: a printer can be reached (Wi-Fi Kindles), and this isn't the quick note's small drawing.
function DrawScreen:canPrint()
    if self.sticky or not self.plugin then return false end
    local ok, Print = pcall(require, "gzreader_print")
    return ok and Print.available(self.plugin) == true
end

--- The page showing as a picture for the paper: its own paper where it has
--- one (a template, a planner's page), else the whole page; ink, pictures
--- and what it's written on, none of the tools. A copy: the caller frees it.
function DrawScreen:pagePicture()
    local c = self.canvas
    local r = self.sketch:pageRect()
    local x0, y0, cw, ch = 0, 0, c.w, c.h
    if r then
        x0, y0 = math.max(0, math.floor(r.x)), math.max(0, math.floor(r.y))
        cw, ch = math.min(c.w - x0, math.floor(r.w)), math.min(c.h - y0, math.floor(r.h))
    end
    if cw < 1 or ch < 1 then x0, y0, cw, ch = 0, 0, c.w, c.h end
    local part = Blitbuffer.new(cw, ch, self.canvas_bb:getType())
    part:blitFrom(self.canvas_bb, 0, 0, x0, y0, cw, ch)
    return part
end

--- The pages to print: this one, or all of them in order (of all, one with
--- nothing on it and no paper of its own is left out when they're made).
function DrawScreen:printList(all)
    if not all then return { self.index } end
    local list = {}
    for i = 1, #self.pages do list[#list + 1] = i end
    return list
end

--- Print, from Options: the print window (paper, sides, colour, copies), then printPages.
function DrawScreen:askPrint(all)
    local Print = require("gzreader_print")
    local n = #self:printList(all)
    return Print.ask(self.plugin, self.title and self.title ~= "" and self.title or _("Drawing"), n, function() self:printPages(all) end)
end

--- Prints this page, or all of them, as they are now (saved or not). The
--- pages are made into pictures in the background process: it turns the
--- pages there, this screen stays on the page it's on.
function DrawScreen:printPages(all)
    local Print = require("gzreader_print")
    local list = self:printList(all)
    local function go()
        Print.start(self.plugin, { title = self.title and self.title ~= "" and self.title or "Drawing", total = #list, produce = function(add)
            self._saving = true -- (pages shown only to be pictured: nothing written down on the way)
            for _i, i in ipairs(list) do
                if self.index ~= i then self:showPage(i, true)
                elseif self.sketch:unzoom() then self:repaintCanvas() end
                -- (of all pages, one with nothing on it and no paper of its own is left out)
                if #list == 1 or not self.sketch:isEmpty() or self.sketch:pageRect() then
                    local bb = self:pagePicture()
                    local more = add(bb)
                    bb:free()
                    if more == false then return end
                end
            end
        end })
    end
    if #list > Print.ASK_ABOVE then
        local ConfirmBox = require("ui/widget/confirmbox")
        return UIManager:show(ConfirmBox:new{ text = T(_("Print %1 pages?"), math.min(#list, Print.MAX_PAGES)), ok_text = _("Print"), ok_callback = go })
    end
    go()
end

--- Page `i` as a small picture at most w x h (kept until the page changes):
--- its paper when it has one, else the whole page.
function DrawScreen:pageThumb(i, w, h)
    local p = self.pages[i]
    local key = w .. "x" .. h
    if p.thumb and not p.thumb_stale and p.thumb_key == key then return p.thumb end
    if p.thumb then p.thumb:free(); p.thumb = nil end
    local shown = self.index
    if shown ~= i then self:showPage(i, true) end
    local c = self.canvas
    local r = self.sketch:pageRect()
    local x0, y0, cw, ch = 0, 0, c.w, c.h
    if r then
        x0, y0 = math.max(0, math.floor(r.x)), math.max(0, math.floor(r.y))
        cw, ch = math.min(c.w - x0, math.floor(r.w)), math.min(c.h - y0, math.floor(r.h))
    end
    local scale = math.min(w / cw, h / ch)
    local part = Blitbuffer.new(cw, ch, Blitbuffer.TYPE_BB8)
    part:blitFrom(self.canvas_bb, 0, 0, x0, y0, cw, ch)
    local small = part:scale(math.max(1, math.floor(cw * scale)), math.max(1, math.floor(ch * scale)))
    part:free()
    p.thumb, p.thumb_key, p.thumb_stale = small, key, nil
    if shown ~= i then self:showPage(shown, true) end
    return small
end

-- ------------------------------------------------------------ pictures

--- The Stickers tool's picker (gzreader_stickergrid.lua): the sticker picked is the one each tap puts down.
function DrawScreen:pickSticker()
    return require("gzreader_stickergrid").show(self.plugin, { on_pick = function(item)
        if self._closed then return end
        self.sticker = item
        self:stickerShape()
        if G_reader_settings then
            G_reader_settings:saveSetting("gzreader_drawing_sticker", { slug = item.slug, n = require("gzreader_stickers").number(item) })
        end
        self:setTool("sticker"); self:setFlyout(nil)
    end })
end

--- The sticker in hand's shape (its width over its height), told to the sketch
--- so the box dragged out for it has that shape.
function DrawScreen:stickerShape()
    local item = self.sticker
    if self.sketch then
        self.sketch.sticker_aspect = (item and tonumber(item.w) and tonumber(item.h) and item.h > 0) and item.w / item.h or 1
    end
end

--- The Stickers tool put to the page: a tap at canvas point (x, y) puts the
--- sticker down there at its usual size, centred on it; a drag (`box`: canvas
--- { x0, y0, x1, y1 }, already the sticker's shape: Sketch.stickerBox) puts it
--- down filling the box. A picture in the drawing, as Memos' Kid Pix mode puts
--- its stickers in; Undo takes it off, the lasso moves and sizes it.
function DrawScreen:stampSticker(x, y, box)
    local Stickers = require("gzreader_stickers")
    local item = self.sticker
    if not item then return self:pickSticker() end
    local sk = self.sketch
    local w, h = Stickers.size(item)
    if box then
        -- (the box is in canvas px: its size in the drawing's own units)
        w, h = (box.x1 - box.x0) / sk.per_unit, (box.y1 - box.y0) / sk.per_unit
        x, y = (box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2
    end
    -- (drawn from its SVG at the size it goes down: sharp at any size)
    local url = Stickers.dataURL(item, w, h)
    if not url then return self:pickSticker() end
    local sx, sy = sk:toScene(x, y)
    local el = sk:addPicture(url, "image/png", w, h, sx, sy)
    el.customData = { gzSticker = true }
    self:touched()
    Log.info("drawing: a sticker,", item.file, box and "sized by a drag" or "at its usual size")
    -- (only where it went)
    local x0, y0 = sk:toCanvas(el.x, el.y)
    local x1, y1 = sk:toCanvas(el.x + el.width, el.y + el.height)
    local area = { x0 = math.floor(x0) - 1, y0 = math.floor(y0) - 1, x1 = math.ceil(x1) + 1, y1 = math.ceil(y1) + 1 }
    if self:repaintArea(area) then self:refreshBar() else self:redrawAll() end
    return el
end

--- Photos from Immich (gzreader_immichpick.lua), placed on the page as
--- memos' drawing sheet places them: in the middle of what's shown.
function DrawScreen:pickPictures()
    require("gzreader_immichpick").show(DrawScreen.immich, { on_pick = function(files)
        if self._closed then for _i, f in ipairs(files) do os.remove(f.path) end; return end
        self:addPictures(files)
    end })
end

--- Puts pictures (files { path, type, w, h }) on the page shown; undo takes each off.
function DrawScreen:addPictures(files)
    local sk = self.sketch
    local c = self.canvas
    -- what's shown, in scene units (the canvas is the page on the screen)
    local x0, y0 = sk:toScene(0, 0)
    local x1, y1 = sk:toScene(c.w, c.h)
    local view = { cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, w = x1 - x0, h = y1 - y0 }
    local sizes = {}
    for i, f in ipairs(files) do sizes[i] = { w = f.w, h = f.h } end
    local places = Sketch.placePictures(sizes, view)
    local b64 = require("gzreader_b64").encode
    local added, els = 0, {}
    for i, f in ipairs(files) do
        local fh = io.open(f.path, "rb")
        local data = fh and fh:read("*a")
        if fh then fh:close() end
        os.remove(f.path) -- (its pixels are in the drawing now)
        if data and #data > 0 then
            local pl = places[i]
            els[#els + 1] = sk:addPicture("data:" .. (f.type or "image/jpeg") .. ";base64," .. b64(data), f.type or "image/jpeg", pl.w, pl.h, pl.cx, pl.cy)
            els[#els].customData = { gzSticker = false }
            added = added + 1
        end
    end
    if added > 0 then
        self:touched()
        Log.info("drawing:", added, "picture(s) from Immich placed, chosen with the lasso to move and size")
        -- chosen with the lasso: drag to move them, a corner to make them bigger or smaller
        self:setTool("lasso"); self:setFlyout(nil)
        sk:selectPictures(els)
        self:layoutBar()
        self:redrawAll()
    end
    return added
end

--- All pages: small pictures of the note's pages, to go to one, add, copy, move or delete.
function DrawScreen:showPages()
    self:setFlyout(nil)
    return require("gzreader_drawpages").showPages(self)
end

--- Paper: the page's background (and the one new pages start on), picked from pictures of each,
--- in a window over the drawing (as a new drawing's paper is over the Notes tab).
function DrawScreen:pickPaper()
    self:setFlyout(nil)
    return require("gzreader_drawpages").showPapers{
        current = self.sketch:paper(),
        plugin = self.plugin,
        window = true,
        title = T(_("Paper for page %1"), self.index),
        on_pick = function(id)
            DrawScreen.setLastPaper(id)
            if id ~= self.sketch:paper() then self:setPaper(id) end
        end,
    }
end

function DrawScreen:setPaper(id)
    self.sketch:setPaper(id)
    self:syncTool()
    self:touched()
    Log.info("drawing: paper", id)
    self:redrawAll()
end

-- ---------------------------------------------------------------- closing

function DrawScreen:onShow()
    self:hook()
    UIManager:setDirty(self, "full")
end

function DrawScreen:onCloseWidget()
    -- (written at once: if KOReader stops while the page's pictures and the PDF are let go, the log says so)
    Log.infoNow(false, "drawing: closing,", #(self.pages or {}), "pages")
    if self._hw_task then UIManager:unschedule(self._hw_task) end
    -- Navigation or a restart can close the widget before the next pause,
    -- even while an older copy is being written in the background. Write
    -- before releasing any page. Draft.write invalidates that older copy.
    if self.changed and not self._leaving and not self._closed then
        self:keepNow("drawing interrupted")
    end
    self._closed = true
    if self._keep_task then UIManager:unschedule(self._keep_task) end
    -- (nothing left waiting that would draw on the page once it's gone)
    for _i, timer in ipairs({ "_ink_timer", "_settle_timer" }) do
        if self[timer] then UIManager:unschedule(self[timer]); self[timer] = nil end
    end
    -- (beside a book: the book has the whole screen again)
    if self.pane and not self.journal then pcall(function() require("gzreader_splitview").closed(self) end) end
    self:unhook()
    pcall(DrawScreen.savePenRange, self._pen_range_was)
    for _i, bb in ipairs({ "canvas_bb", "ink_bb", "color_bb", "tint_bb" }) do
        if self[bb] then self[bb]:free(); self[bb] = nil end
    end
    if self._view_base then self._view_base.bb:free(); self._view_base = nil end
    if self._zoom_paper then self._zoom_paper.canvas:free(); self._zoom_paper.ink:free(); self._zoom_paper = nil end
    -- (writing on a PDF: the PDF, open while its pages were made, closed)
    if self.sheet and self.sheet.close then pcall(self.sheet.close); self.sheet.close = nil end
    for _i, p in ipairs(self.pages or {}) do
        self:freePictures(p)
        if p.thumb then p.thumb:free(); p.thumb = nil end
    end
    if self.papers then
        for _i, bb in ipairs(PicCache.clear(self.papers)) do bb:free() end
    end
    for _k, icon in pairs(self.icons or {}) do if icon.free then icon:free() end end
    self.icons = {}
    local v = self._view_paints
    if v and v.n > 0 then
        Log.info(string.format("drawing: zoomed page drawn %d times, %.1f ms each on average; %d of %d strokes inked (the rest off the screen)",
            v.n, v.cpu * 1000 / v.n, v.inked, v.strokes))
    end
    local sk = self.sketch
    if sk then
        Log.info("drawing: closed;", #self.pages, "pages;", #sk:live(), "strokes on the last;", sk.stats.palm,
            "palm contacts and", sk.stats.ignored, "other contacts ignored;", sk.stats.panned or 0, "moves of the page by a finger or the hand tool")
    end
    -- (numbers only: strokes with the quick ink, strokes over a picture: the paper, a photo, a sticker)
    local n = self._ink_counts
    if n then Log.info("drawing: ink refresh:", n.quick, "strokes quick (A2),", n.picture, "over a picture (DU)") end
    if self._tint_redrawn then Log.info("drawing: pauses where a tint under the ink was shown again in full:", self._tint_redrawn) end
end

function DrawScreen:close()
    -- Done, Discard, an unchanged page or a confirmed note deletion.
    self._leaving = true
    UIManager:close(self, "full")
end

function DrawScreen:cancel()
    if not self.changed then
        self:close()
        if self.on_cancel then self.on_cancel() end
        return
    end
    -- (✕ with something drawn: Save, Discard or Keep drawing, as the note editor's ✕)
    local dialog
    dialog = ButtonDialog:new{ title = _("Save this drawing?"), buttons = {
        { { text = _("Save"), align = "left", callback = function()
            UIManager:close(dialog)
            Log.info("drawing: closed with changes: saved")
            self:done()
        end } },
        { { text = _("Discard changes"), align = "left", callback = function()
            if not self.journal then require("gzreader_drawdraft").clear(self.draft_id, "discarded") end
            if self._keep_task then UIManager:unschedule(self._keep_task) end
            UIManager:close(dialog); self:close()
            if self.on_cancel then self.on_cancel() end
        end } },
        { { text = _("Keep drawing"), align = "left", callback = function() UIManager:close(dialog) end } },
    } }
    self.leave_dialog = dialog
    UIManager:show(dialog)
end

--- `#rrggbb` as r, g, b.
function DrawScreen.hexRGB(hex)
    return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

--- The PNG's pixels: the cropped page (canvas pixels `crop`), 8-bit RGB rows:
--- the ink (`ink_bb`, grey 0 ink … 255 none) in memos' ink colour, or in
--- each stroke's own (`tint_bb`, when a stroke has one), over the pictures
--- (`color_bb`, in colour) or memos' paper. Returns a uint8_t array and its size.
function DrawScreen.pixels(ink_bb, crop, color_bb, tint_bb)
    local pr, pg, pb = DrawScreen.hexRGB(Drawing.PAPER)
    local ir, ig, ib = DrawScreen.hexRGB(Drawing.INK)
    local w, h = crop.w, crop.h
    local mem = ffi.new("uint8_t[?]", w * h * 3)
    -- (an 8-bit page, not rotated: its rows straight from memory)
    local data = ink_bb.data and ffi.cast("uint8_t *", ink_bb.data)
    local stride = tonumber(ink_bb.stride)
    local i = 0
    if not color_bb and not tint_bb then
        local lr, lg, lb = ffi.new("uint8_t[256]"), ffi.new("uint8_t[256]"), ffi.new("uint8_t[256]")
        for g = 0, 255 do
            local f = g / 255
            lr[g] = math.floor(ir + (pr - ir) * f + 0.5)
            lg[g] = math.floor(ig + (pg - ig) * f + 0.5)
            lb[g] = math.floor(ib + (pb - ib) * f + 0.5)
        end
        for y = crop.y, crop.y + h - 1 do
            local row = data and (y * stride)
            for x = crop.x, crop.x + w - 1 do
                local g = data and data[row + x] or ink_bb:getPixel(x, y):getColor8().a
                mem[i], mem[i + 1], mem[i + 2] = lr[g], lg[g], lb[g]
                i = i + 3
            end
        end
        return mem, w * h * 3
    end
    -- (a 24-bit buffer's rows straight from memory too; otherwise pixel by pixel)
    local function rows(bb)
        if not bb then return nil end
        return bb.data and ffi.cast("uint8_t *", bb.data), tonumber(bb.stride)
    end
    local function at(bb, bdata, bstride, x, y, dr, dg, db)
        if not bb then return dr, dg, db end
        if bdata then
            local o = y * bstride + x * 3
            return bdata[o], bdata[o + 1], bdata[o + 2]
        end
        local c = bb:getPixel(x, y)
        return c.r or dr, c.g or dg, c.b or db
    end
    local cdata, cstride = rows(color_bb)
    local tdata, tstride = rows(tint_bb)
    for y = crop.y, crop.y + h - 1 do
        local row = data and (y * stride)
        for x = crop.x, crop.x + w - 1 do
            local g = data and data[row + x] or ink_bb:getPixel(x, y):getColor8().a
            local r, gg, b = at(color_bb, cdata, cstride, x, y, pr, pg, pb)
            local f = g / 255
            if g == 255 then
                mem[i], mem[i + 1], mem[i + 2] = r, gg, b
            else
                local tr, tg, tb = at(tint_bb, tdata, tstride, x, y, ir, ig, ib)
                mem[i] = math.floor(tr + (r - tr) * f + 0.5)
                mem[i + 1] = math.floor(tg + (gg - tg) * f + 0.5)
                mem[i + 2] = math.floor(tb + (b - tb) * f + 0.5)
            end
            i = i + 3
        end
    end
    return mem, w * h * 3
end

--- Saves the page shown: the PNG of the page (cropped, memos' colours) with
--- the scene inside. Returns { path, filename } or nil, err.
function DrawScreen:save()
    local sk, p = self.sketch, self.page
    -- (zoomed: the whole page again first; the picture is made from the screen's)
    if sk:unzoom() then self:repaintCanvas() end
    local crop = sk:cropRect()
    if not crop then return nil, "empty" end
    local path, filename = p.path, p.path and p.path:match("[^/]+$")
    if not path then
        if p.att and p.att.filename then
            filename = p.att.filename
            path = DrawScreen.dir() .. "/" .. filename
        else
            path, filename = DrawScreen.newPath()
        end
    end
    -- (a PDF's page: named for the PDF and the page, as the Memos fork names its writing)
    if p.save_as then filename = p.save_as end
    local tmp = path .. ".pixels.png"
    local mem = DrawScreen.pixels(self.ink_bb, crop, self.color_bb, self.tint_bb)
    local Png = require("ffi/png")
    local ok, err = Png.encodeToFile(tmp, mem, crop.w, crop.h, 3)
    if ok == false then os.remove(tmp); return nil, err or "png" end
    local scene = sk:scene()
    local wrote, why = Drawing.writeFile(tmp, scene, path)
    os.remove(tmp)
    if not wrote then return nil, why end
    Log.info("drawing: saved,", #sk:live(), "strokes, paper", sk:paper(), crop.w .. "x" .. crop.h, lfs.attributes(path, "size") or 0, "bytes")
    return { path = path, filename = filename }
end

--- Done: every page as the note should have it, in order:
--- { att, path, filename, changed, removed } (a page left as it was: no path
--- of its own unless it had one; emptied: removed, when it's in Memos).
function DrawScreen:done()
    local results = {}
    self._saving = true -- (pages shown here only to be saved: not written down on the way too)
    -- A drawing that couldn't be read is never made into a picture and handed on in its place,
    -- whatever happened on its page: it goes back as it came (below: "left as it was").
    for _i, p in ipairs(self.pages) do if p.broken then p.modified = nil end end
    -- "Saving…" at once when pages are to be made into pictures (a second or more on a big screen)
    local box
    for _i, p in ipairs(self.pages) do
        if p.modified then box = require("gzreader_saving").show(); break end
    end
    local function closeBox() if box then require("gzreader_saving").close(box); box = nil end end
    -- (written at once, as each step below is: a save that stops KOReader is then found in the log)
    local to_make = 0
    for _i, p in ipairs(self.pages) do if p.modified then to_make = to_make + 1 end end
    Log.infoNow(false, "drawing: Done,", #self.pages, "pages,", to_make, "to make into pictures, now on page", self.index)
    for i, p in ipairs(self.pages) do
        if not p.modified then
            -- left as it was (this time): as it came
            if p.att or p.path then
                results[#results + 1] = { att = p.att, path = p.path, filename = p.filename, changed = p.changed, removed = p.removed }
            end
        else
            if self.index ~= i then self:showPage(i, true) end
            if self.sketch:isEmpty() then
                if p.path and not p.att then os.remove(p.path) end
                if p.att then results[#results + 1] = { att = p.att, removed = true, changed = true } end
            else
                local res, err = self:save()
                if not res then
                    Log.warn("drawing: couldn't save page", i, tostring(err))
                    self._saving = nil
                    closeBox()
                    UIManager:show(require("ui/widget/infomessage"):new{ text = _("Couldn't save the drawing."), timeout = 3 })
                    return
                end
                results[#results + 1] = { att = p.att, path = res.path, filename = res.filename, changed = true }
                Log.infoNow(false, "drawing: Done: page", i, "made into its picture")
            end
        end
    end
    -- pages deleted here: gone from Memos too; a new one's waiting file with it
    for _i, p in ipairs(self.gone or {}) do
        if p.att then results[#results + 1] = { att = p.att, removed = true, changed = true }
        elseif p.path then os.remove(p.path) end
    end
    results.reordered = self.reordered or nil
    -- A journal entry keeps its copy until the entry itself is saved.
    if self.journal and (self._keep_planned or self.changed) then self:keepNow("back to the entry") end
    if self._keep_task then UIManager:unschedule(self._keep_task) end
    self:close()
    Log.infoNow(false, "drawing: Done: closed,", #results, "pages handed on")
    if self.on_done then self.on_done(results) end
    -- Leave recovery intact if closing or handing pages to the editor fails.
    if not self.journal then require("gzreader_drawdraft").clear(self.draft_id, "saved") end
    Log.infoNow(false, "drawing: Done: handed on")
    -- (the note's own Saving… follows when it's saved from here: this one goes once that's up)
    if box then UIManager:scheduleIn(0.2, closeBox) end
end

--- opts: pages ({ att, path, filename, changed, removed }: the note's
--- drawings, or { scene }: a new page ready to draw on, e.g. a PDF's page;
--- none: a new page), start (the page shown first),
--- on_done(pages), on_cancel; meta ({ title, tags, offered }: a new
--- drawing's name and tags, set in the top bar and given back as
--- pages.title and pages.tags); choose_paper: a new drawing (no pages) asks
--- which paper first, as the Kindle Scribe's Create notebook does (Cancel
--- there: on_cancel, nothing opened).
function DrawScreen.show(opts)
    -- Beside a book (gzreader_splitview): this drawing opens in the notes' part of the
    -- screen, on the paper used last (no chooser over the book), named for the book.
    local split = package.loaded["gzreader_splitview"]
    local taken = split and not opts.journal and not opts.sticky and split.take()
    if taken then
        local o = {}
        for k, v in pairs(opts) do o[k] = v end
        o.pane, o.choose_paper = taken.pane, nil
        if type(o.meta) == "table" and (o.meta.title or "") == "" and (taken.title or "") ~= "" then
            o.meta.title = T(_("Notes on %1"), taken.title)
        end
        opts = o
    end
    if opts.choose_paper and DrawScreen.asksPaper(opts.pages) then
        return require("gzreader_drawpages").showPapers{
            create = true,
            plugin = opts.plugin,
            current = DrawScreen.lastPaper(),
            title = _("New drawing"),
            on_pick = function(id, item)
                local tags = require("gzreader_paperpacks").tagsFor(id, item)
                if item and item.pdf then
                    if opts.on_cancel then pcall(opts.on_cancel) end
                    return require("gzreader_planner").send(opts.plugin, item.pdf, item.label, nil, tags)
                end
                -- a planner book (gzreader_planner): a planner of its own, not a drawing on paper
                if type(id) == "string" and id:sub(1, 8) == "planner:" then
                    Log.info("drawing: a planner book chosen,", id)
                    return require("gzreader_planner").choose(opts.plugin, id, opts.on_cancel, tags)
                end
                -- Seed only a new drawing. Later changes to its paper leave the note's tags alone.
                if tags and opts.meta and not opts.note_actions and #(opts.meta.tags or {}) == 0 then opts.meta.tags = tags end
                DrawScreen.setLastPaper(id)
                Log.info("drawing: new, on paper", id)
                local o = {}
                for k, v in pairs(opts) do o[k] = v end
                o.choose_paper = nil
                DrawScreen.show(o)
            end,
            on_back = function() if opts.on_cancel then opts.on_cancel() end end,
        }
    end
    -- (the plugin, when a way to Immich is set up: Picture from Immich in ⋮; one drawing screen at a time)
    DrawScreen.immich = opts.immich

    local pages = {}
    for _i, p in ipairs(opts.pages or {}) do
        if not p.removed then
            pages[#pages + 1] = { att = p.att, path = p.path, filename = p.filename, changed = p.changed,
                new = p.scene and true or nil, scene = p.scene, modified = p.scene and true or nil,
                load = p.load, pdf_page = p.pdf_page, save_as = p.save_as, links = p.links }
        end
    end
    -- (pages taken off earlier stay off: given back as they were)
    local gone = {}
    for _i, p in ipairs(opts.pages or {}) do if p.removed then gone[#gone + 1] = p end end
    local on_done = opts.on_done
    local w
    w = DrawScreen:new{ pages = pages, draft_id = opts.draft_id, start = opts.start, on_cancel = opts.on_cancel, title = opts.title, meta = opts.meta,
        plugin = opts.plugin, -- (the quick panel, pulled down)
        pane = opts.pane,
        sticky = opts.sticky, -- the quick note's drawing: `pane` is a sticky note's window (gzreader_noteeditor)
        journal = opts.journal, -- { under }: a journal entry's drawing, in `pane` under its prompt (the entry: `under`)
        note_actions = opts.note_actions, -- { archive(screen), delete(screen) }: a note that's already there
        show_note = opts.show_note, -- true: ⋮ has Show as a note (Done's result then says after = "note")
        note_icons = opts.note_icons, -- fn(screen) → the note's icons' actions (gzreader_notebar.noteIcons)
        no_paper = opts.no_paper or (opts.sheet and true) or nil, -- (a book's page marked up, a PDF: the page is the paper, no Paper icon)
        sheet = opts.sheet, -- { pdf, close }: writing on a PDF, every page of it (gzreader_pdfmarkup.sheet)
        on_done = on_done and function(res)
            for _i, p in ipairs(gone) do res[#res + 1] = p end
            -- (a journal entry's: what comes next, "entry", "typing" or "save")
            res.after = w.after
            -- (a new drawing: the name and tags given in the top bar)
            if w.meta then res.title, res.tags = w.meta.title, w.meta.tags end
            on_done(res)
        end }
    if w.pane then
        UIManager:show(w, "ui", nil, w.pane.x, w.pane.y)
    else
        UIManager:show(w, "full")
    end
    return w
end

return DrawScreen
