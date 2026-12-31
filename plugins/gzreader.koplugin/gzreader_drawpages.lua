--[[--
Two screens of the drawing screen (`gzreader_drawscreen.lua`), each a grid
of small pictures:

- All pages: the note's pages, three across. Tap a page to choose it (a
  thick frame), tap it again (or Open) to go to it. The buttons under them
  act on the chosen page: Add after, Duplicate, Move earlier / later,
  Delete.
- Paper: every paper (Blank, the ones that come with GZreader, your own
  PNGs in settings/gzreader-notepaper) in tabs and groups, each a small
  sticky note, six to a row (as the Kindle Scribe's templates); tap one to
  put the page on it.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Notepaper = require("gzreader_notepaper")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local T = require("ffi/util").template
local _ = require("gettext")

local Screen = Device.screen
local S = function(px) return Screen:scaleBySize(px) end

local Pages = {}

-- ---------------------------------------------------------------- the grid

--- A full-screen grid of pictures with a line under each.
--- count(), picture(i, w, h) → widget or nil (an empty frame), caption(i),
--- chosen(i), on_tap(i), actions() → rows of { text, callback, enabled },
--- on_back().
local Grid = InputContainer:extend{
    name = "gz_drawgrid",
    covers_fullscreen = true,
    title = "", hint = nil, cols = 3, first = 1,
}

--- How the cells fit: cell width, picture height, rows a screen.
function Pages.fit(width, height, cols, gap, caption_h)
    local cw = math.floor((width - (cols + 1) * gap) / cols)
    local ph = math.floor(cw * 1.3)
    local rows = math.max(1, math.floor((height + gap) / (ph + caption_h + gap)))
    return cw, ph, rows
end

function Grid:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self:build()
end

function Grid:build()
    local sw, sh = self.dimen.w, self.dimen.h
    local gap, cap_h = S(12), S(26)
    local n = self.count()
    -- the top: Back and the title
    local back = Button:new{ text = "\u{2190} " .. _("Back"), callback = function() self:back() end, show_parent = self,
        bordersize = Size.border.thin, radius = Size.radius.button, margin = 0, padding = Size.padding.small, text_font_size = 17 }
    local top = HorizontalGroup:new{ align = "center",
        HorizontalSpan:new{ width = S(8) }, back, HorizontalSpan:new{ width = S(12) },
        TextWidget:new{ text = self.title_fn and self.title_fn() or self.title, face = Font:getFace("cfont", 19), bold = true,
            max_width = sw - back:getSize().w - S(40) } }
    local col = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = S(6) }, top, VerticalSpan:new{ width = S(6) } }
    if self.hint then
        col[#col + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(12) },
            TextWidget:new{ text = self.hint, face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = sw - S(24) } }
        col[#col + 1] = VerticalSpan:new{ width = S(4) }
    end
    -- the buttons under the grid
    local rows = self.actions and self.actions() or {}
    local table_rows = {}
    for _i, row in ipairs(rows) do
        local r = {}
        for _j, a in ipairs(row) do
            r[#r + 1] = { text = a.text, enabled = a.enabled ~= false, font_size = 16, font_bold = false,
                callback = function() a.callback() end }
        end
        table_rows[#table_rows + 1] = r
    end
    local bottom = #table_rows > 0 and ButtonTable:new{ width = sw - S(16), buttons = table_rows, zero_sep = true, show_parent = self } or nil
    local bottom_h = bottom and (bottom:getSize().h + S(8)) or 0
    local used = col:getSize().h
    local pager_h = S(48)
    local cw, ph, per_col = Pages.fit(sw, sh - used - bottom_h - pager_h, self.cols, gap, cap_h)
    local per = per_col * self.cols
    self.per = per
    local pages = math.max(1, math.ceil(n / per))
    self.first = math.max(1, math.min(self.first, (pages - 1) * per + 1))
    self.cells = {}
    local k = self.first
    for _r = 1, per_col do
        if k > n then break end
        local row = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = gap } }
        for _c = 1, self.cols do
            if k > n then break end
            row[#row + 1] = self:cell(k, cw, ph, cap_h)
            row[#row + 1] = HorizontalSpan:new{ width = gap }
            k = k + 1
        end
        col[#col + 1] = row
        col[#col + 1] = VerticalSpan:new{ width = gap }
    end
    if pages > 1 then
        local page = math.floor((self.first - 1) / per) + 1
        col[#col + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(8) }, ButtonTable:new{ width = sw - S(16), zero_sep = true, show_parent = self,
            buttons = { { { text = "\u{25C0}", enabled = page > 1, callback = function() self.first = self.first - per; self:refresh() end },
                { text = T(_("%1 of %2"), page, pages), enabled = false },
                { text = "\u{25B6}", enabled = page < pages, callback = function() self.first = self.first + per; self:refresh() end } } } } }
    end
    col:resetLayout() -- (measured above, before its rows were in)
    self.bottom = bottom
    self.body = col
    self[1] = FrameContainer:new{ width = sw, height = sh, padding = 0, margin = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, col }
end

function Grid:cell(i, cw, ph, cap_h)
    local chosen = self.chosen and self.chosen(i)
    local b = chosen and Size.border.thick or Size.border.thin
    local pic = self.picture(i, cw - 2 * b - S(4), ph - 2 * b - S(4)) or HorizontalSpan:new{ width = 1 }
    local cell = InputContainer:new{ dimen = Geom:new{ w = cw, h = ph + cap_h }, index = i,
        VerticalGroup:new{ align = "center",
            FrameContainer:new{ width = cw, height = ph, padding = 0, margin = 0, bordersize = b, radius = S(4),
                color = chosen and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
                CenterContainer:new{ dimen = Geom:new{ w = cw - 2 * b, h = ph - 2 * b }, pic } },
            CenterContainer:new{ dimen = Geom:new{ w = cw, h = cap_h },
                TextWidget:new{ text = self.caption(i), face = Font:getFace("cfont", 14), bold = chosen == true, max_width = cw } } } }
    cell.ges_events = { TapCell = { GestureRange:new{ ges = "tap", range = function() return cell.dimen end } } }
    local grid = self
    function cell:onTapCell() grid.on_tap(i); return true end
    self.cells[#self.cells + 1] = cell
    return cell
end

function Grid:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self[1]:paintTo(bb, x, y)
    if self.bottom then
        local sz = self.bottom:getSize()
        self.bottom:paintTo(bb, x + S(8), y + self.dimen.h - sz.h - S(4))
    end
end

--- (the buttons under the grid are painted apart from the column: they get the touches too)
function Grid:handleEvent(event)
    if self.bottom and self.bottom:handleEvent(event) then return true end
    return InputContainer.handleEvent(self, event)
end

function Grid:refresh()
    if self[1] and self[1].free then self[1]:free() end
    if self.bottom and self.bottom.free then self.bottom:free() end
    self:build()
    UIManager:setDirty(self, "ui")
end

function Grid:back()
    UIManager:close(self, "ui")
    if self.on_back then self.on_back() end
end

function Grid:onCloseWidget()
    if self[1] and self[1].free then self[1]:free() end
end

Pages.Grid = Grid

-- ------------------------------------------------------------- all pages

--- The note's pages (`ds`: the drawing screen).
function Pages.showPages(ds)
    local grid
    local sel = ds.index
    local function redraw() sel = math.max(1, math.min(sel, #ds.pages)); grid.first = math.floor((sel - 1) / grid.per) * grid.per + 1; grid:refresh() end
    local function open()
        UIManager:close(grid, "ui")
        ds:showPage(sel)
    end
    grid = Grid:new{
        title_fn = function() return #ds.pages == 1 and _("1 page") or T(_("%1 pages"), #ds.pages) end,
        hint = _("Tap a page to choose it. Tap it again to open it."),
        count = function() return #ds.pages end,
        picture = function(i, w, h)
            local ok, bb = pcall(ds.pageThumb, ds, i, w, h)
            if not ok or not bb then return nil end
            return ImageWidget:new{ image = bb, image_disposable = false, width = bb:getWidth(), height = bb:getHeight() }
        end,
        caption = function(i) return tostring(i) end,
        chosen = function(i) return i == sel end,
        on_tap = function(i)
            if i == sel then return open() end
            sel = i
            grid:refresh()
        end,
        actions = function()
            -- (writing on a PDF: its pages stay as the PDF has them; a page added is a drawing of its own, at the end)
            if ds.sheet then
                return { { { text = _("Open"), callback = open },
                    { text = "+ " .. _("Add a page at the end"), callback = function()
                        ds:newPage(#ds.pages); sel = #ds.pages; redraw()
                    end } } }
            end
            return {
                { { text = _("Open"), callback = open },
                  { text = "+ " .. _("Add after"), callback = function()
                      ds:newPage(sel); sel = sel + 1; redraw()
                  end },
                  { text = _("Duplicate"), callback = function()
                      if ds:duplicatePage(sel) then sel = sel + 1 end
                      redraw()
                  end } },
                { { text = "\u{25C0} " .. _("Move"), enabled = sel > 1, callback = function()
                      if ds:movePage(sel, -1) then sel = sel - 1 end
                      redraw()
                  end },
                  { text = _("Move") .. " \u{25B6}", enabled = sel < #ds.pages, callback = function()
                      if ds:movePage(sel, 1) then sel = sel + 1 end
                      redraw()
                  end },
                  { text = _("Delete"), callback = function()
                      local dialog
                      dialog = ButtonDialog:new{ title = T(_("Delete page %1?"), sel), buttons = {
                          { { text = _("Delete the page"), align = "left", callback = function()
                              UIManager:close(dialog); ds:deletePage(sel); redraw()
                          end } },
                          { { text = _("Keep it"), align = "left", callback = function() UIManager:close(dialog) end } },
                      } }
                      UIManager:show(dialog)
                      grid.dialog = dialog
                  end } },
            }
        end,
        on_back = function() ds:showPage(ds.index) end,
    }
    grid.kind = "pages"
    grid.selected = function() return sel end
    UIManager:show(grid, "ui")
    return grid
end

-- ------------------------------------------------------------------ paper

--- The paper chooser, as the Kindle Scribe's "Choose a template" (the
--- owner, 2026-11-16, with photos of it), dressed as the Notes tab (the
--- owner, 2026-11-29: "skeuomorphic like the memos tab, the same style
--- buttons"): a sheet in a window over what's behind it, with its shadow and
--- a strip of tape, index tabs along its top (Paper, Planners, your own:
--- Notepaper.tabs), the tab's groups as the Notes tab's chips (All, Lines,
--- Grids and dots…), and each paper a small sticky note (a corner of the
--- paper, tilted and taped as the Notes tab's notes, its name in
--- handwriting); the chosen one has a thick frame. More than fit: the list
--- scrolls (a finger). A tap chooses, the bold button takes it (Create for
--- a new drawing, `create`; Done for a page's paper), Cancel or a tap
--- outside leaves. On a colour screen each tab has its colour. Without
--- `window` it's the whole screen and a tap picks at once.
local PaperList = InputContainer:extend{
    name = "gz_paperlist",
    covers_fullscreen = true, -- (a new drawing's: a window over the Notes tab, see init)
    kind = "papers",
    title = "", papers = nil, current = nil, on_pick = nil, create = nil, window = nil,
    tab = nil, group = nil, -- (the tab shown, by id; the group chip: nil = All)
    -- What the window chooses among, when it isn't paper (gzreader_wallpapers.lua): { hint(current) -> the line under the
    -- title, packs = { store, fetcher(plugin), why(err), manage (the Get packs chip's group), note, count(n), looking, none },
    -- reload() -> papers, tabs (after a pack came or went), has(id) }. nil: the papers.
    what = nil,
}

--- What the "+ Packs" tab works with: the window's own (`what.packs`), or the paper packs.
function PaperList:packsOf()
    if self.what and self.what.packs then return self.what.packs end
    local PP = require("gzreader_paperpacks")
    return { store = PP.store, fetcher = PP.fetcher, why = PP.why, manage = PP.MANAGE, fromHub = PP.fromHub, tab_of = PP.TAB_OF,
        note = _("Packs of pages to download and keep on this Kindle."),
        hub_note = _("Your hub's pages and PDF books. Start a new drawing to use a book. Downloaded packs stay up to date with your hub."),
        count = function(n, pack)
            local books = 0
            for _, it in ipairs(pack.items) do
                if it.type == "pdf" or (it.ref and it.ref:match("^planner:")) then books = books + 1 end
            end
            local pages = n - books
            local p = pages == 1 and _("1 page") or T(_("%1 pages"), pages)
            local b = books == 1 and _("1 book") or T(_("%1 books"), books)
            if books == 0 then return p end
            return pages == 0 and b or T(_("%1, %2"), p, b)
        end,
        looking = _("Looking for paper packs…"), none = _("No paper packs to download yet."), reason = "papers" }
end

--- A line of a paper's name (names run to three: "Medium ruled with margin").
Pages.PAPER_FONT = 15
Pages.PAPER_LINE = S(20)
Pages.TAB_H = 46 -- the index tabs' height (the one shown; the others a little lower)

--- The grid's sizes for a screen `width` wide: columns, a tile's side, a
--- cell's width and height, the gap between cells.
function Pages.paperCell(width)
    local cols = width >= 1000 and 6 or 4
    local gap = S(10)
    local cell_w = math.floor((width - ScrollableContainer:getScrollbarWidth() - S(12) - gap * (cols + 1)) / cols)
    local tile = math.floor(cell_w * 0.82)
    return cols, tile, cell_w, tile + S(4) + 3 * Pages.PAPER_LINE, gap
end

--- A new drawing's window: its size and place on a screen sw × sh (the owner, 2026-11-19:
--- "new drawing template in a popup window"), as the Kindle Scribe's Create notebook.
Pages.POPUP_W, Pages.POPUP_H = 0.88, 0.74
function Pages.popupRect(sw, sh)
    local w, h = math.floor(sw * Pages.POPUP_W), math.floor(sh * Pages.POPUP_H)
    return Geom:new{ x = math.floor((sw - w) / 2), y = math.floor((sh - h) / 2), w = w, h = h }
end

-- (the sticky notes made for the window, kept while it's open: a tap draws the window again)
local tiles = {}
function Pages.freeTiles()
    for _k, bb in pairs(tiles) do bb:free() end
    tiles = {}
end

--- Paper (or planner) `item` as a small sticky note `side` px square: its
--- tile under a shadow, framed (thick when `chosen`), taped and tilted as the
--- Notes tab's note at place `i` (Sticky.look). In colour on a colour screen.
function Pages.stickyTile(item, side, i, chosen, colour)
    local key = table.concat({ tostring(item.id), side, (i - 1) % 6, chosen and 1 or 0, colour and 1 or 0 }, ":")
    if tiles[key] then return tiles[key] end
    local Sticky = require("gzreader_sticky")
    local look = Sticky.look(i)
    local m = S(10)
    local canvas = Blitbuffer.new(side + 2 * m, side + 2 * m, colour and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    canvas:paintRect(m + S(4), m + S(5), side, side, Blitbuffer.gray(0.30)) -- shadow
    canvas:paintRect(m, m, side, side, Blitbuffer.COLOR_WHITE)
    local b = chosen and S(4) or math.max(1, S(1))
    local inner = side - 2 * b - S(6)
    local small = item.tile or Notepaper.tile(item)
    local path = small or (not item.paint and Notepaper.path(item)) or nil -- (a made paper draws its own tile: not made for it)
    if item.paint then -- (not a paper: a planner book draws its own little page)
        pcall(item.paint, canvas, m + b + S(3), m + b + S(3), side - 2 * b - S(6), side - 2 * b - S(6), colour)
    elseif path then
        local pw = small and inner or math.floor(inner / 1.3) -- (your own paper: the whole page, small)
        local okp, pic = pcall(ImageWidget.new, ImageWidget, { file = path, width = pw, height = inner, scale_factor = 0 })
        if okp and pic then
            pcall(pic.paintTo, pic, canvas, m + math.floor((side - pw) / 2), m + math.floor((side - inner) / 2))
            pcall(pic.free, pic)
        end
    end
    canvas:paintBorder(m, m, side, side, b, Blitbuffer.COLOR_BLACK)
    if item.playful then Pages.sparkle(canvas, m + side - S(6), m + S(6), S(13), colour) end
    if look.tape and not chosen then
        local tw, th = math.floor(side * 0.42), S(11)
        canvas:paintRect(m + math.floor((side - tw) / 2) + math.floor(S(look.tape_shift or 0) / 3), m - math.floor(th / 2), tw, th, Blitbuffer.gray(0.22))
    end
    local img = Sticky.rotate(canvas, Sticky.tilt(look.angle or 0, side, side))
    canvas:free()
    tiles[key] = img
    return img
end

--- A four-pointed sparkle centred at (cx, cy), `r` from the middle to a
--- point, as a sticker: white round it, amber on a colour screen, black on a
--- grey one (the playful planner pages' tiles: gzreader_plannerpages).
function Pages.sparkle(bb, cx, cy, r, colour)
    local fill = colour and Blitbuffer.ColorRGB32(0xE8, 0x9A, 0x1C, 0xFF) or Blitbuffer.COLOR_BLACK
    local function inside(dx, dy, rr) return math.sqrt(math.abs(dx)) + math.sqrt(math.abs(dy)) <= math.sqrt(rr) end
    local edge = r + math.max(2, math.floor(r / 4))
    local w, h = bb:getWidth(), bb:getHeight()
    for y = math.max(0, cy - edge), math.min(h - 1, cy + edge) do
        for x = math.max(0, cx - edge), math.min(w - 1, cx + edge) do
            local dx, dy = x - cx, y - cy
            if inside(dx, dy, r) then bb:setPixel(x, y, fill)
            elseif inside(dx, dy, edge) then bb:setPixel(x, y, Blitbuffer.COLOR_WHITE) end
        end
    end
end

-- (more tabs than fit: Notepaper.shownTabs, a few at a time and a › tab)
Pages.MAX_TABS, Pages.NEXT = Notepaper.MAX_TABS, Notepaper.NEXT

--- The tab paper `id` is in (by its id; the first tab when it's in none).
function Pages.tabOf(tabs, id)
    for _i, t in ipairs(tabs) do
        for _j, g in ipairs(t.groups) do
            for _k, it in ipairs(g.items) do if it.id == id then return t.id, g.label end end
        end
    end
    return tabs[1] and tabs[1].id
end

function PaperList:colourOn()
    local ok, Colour = pcall(require, "gzreader_colour")
    return ok and Colour.enabled and Colour.enabled() or false
end

function PaperList:init()
    local full_w, full_h = Screen:getWidth(), Screen:getHeight()
    local sw, sh = full_w, full_h
    -- a window (what's behind it around it): a new drawing's, and a page's paper
    if self.create then self.window = true end
    local win = self.window and Pages.popupRect(full_w, full_h) or nil
    self.win = win
    local Sticky = require("gzreader_sticky")
    local Touch = require("gzreader_touch")
    self.colour = self:colourOn()
    self.tabs = self.tabs or Notepaper.tabs({ create = self.create })
    self.tab = self.tab or Pages.tabOf(self.tabs, self.current)
    local tab
    for _i, t in ipairs(self.tabs) do if t.id == self.tab then tab = t end end
    tab = tab or self.tabs[1]
    self.tab = tab.id
    self.shown_tabs, self.tab_page = Notepaper.shownTabs(self.tabs, self.tab, self.tab_page, Pages.MAX_TABS)
    local tab_h = S(Pages.TAB_H)
    self.tab_h = tab_h
    local border = math.max(1, S(1.5))
    if win then
        self.covers_fullscreen = false
        sw, sh = win.w - 2 * border, win.h - tab_h - 2 * border
        self.dimen = Geom:new{ x = win.x, y = win.y, w = win.w, h = win.h }
        -- (a tap outside the window: Cancel; on a tab: that tab)
        self.ges_events = { TapOutside = { GestureRange:new{ ges = "tap",
            range = Geom:new{ x = 0, y = 0, w = full_w, h = full_h } } } }
    else
        sh = sh - tab_h - 2 * border
        sw = sw - 2 * border
        self.dimen = Geom:new{ x = 0, y = 0, w = full_w, h = full_h }
        self.ges_events = { TapOutside = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = full_w, h = full_h } } } }
    end
    -- the sheet's top: its name in handwriting, the paper in use; Back on the whole screen
    local back = win and HorizontalSpan:new{ width = S(6) } or Button:new{ text = "\u{2190} " .. _("Back"),
        callback = function() self:back() end, show_parent = self,
        bordersize = Size.border.thin, radius = Size.radius.button, margin = 0, padding = Size.padding.small, text_font_size = 17 }
    local now = not self.what and (self.chosen_item or Notepaper.get(self.current)) or nil
    local hint = self.what and self.what.hint and self.what.hint(self.current)
        or (now and T(_("Choose a template · now %1"), now.label) or _("Choose a template"))
    local head = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = S(6) },
        HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = S(8) }, back, HorizontalSpan:new{ width = S(8) },
            TextWidget:new{ text = self.title, face = Sticky.hand(26), max_width = sw - back:getSize().w - S(40) } },
        HorizontalGroup:new{ HorizontalSpan:new{ width = S(16) },
            TextWidget:new{ text = hint,
                face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = sw - S(32) } },
        VerticalSpan:new{ width = S(6) } }
    -- the tab's groups: the Notes tab's chips (All, then each group; the one shown thick and bold)
    local actions = { { _("All"), function() self:setGroup(nil) end, chosen = self.group == nil } }
    local tint = self.colour and tab.tint and Blitbuffer.ColorRGB32(tab.tint[1], tab.tint[2], tab.tint[3], 0xFF) or nil
    for _i, g in ipairs(tab.groups) do
        actions[#actions + 1] = { g.label, function() self:setGroup(g.label) end, chosen = self.group == g.label, background = tint }
    end
    local chips = #tab.groups > 1 and Touch.chips(sw - S(24), actions, self) or nil
    -- "+ Packs": the papers of the packs on this Kindle, or the packs there are to download
    local PaperPacks = { MANAGE = self:packsOf().manage }
    local manage = tab.packs and (self.group == PaperPacks.MANAGE or #tab.groups == 0) or false
    self.managing = manage
    if tab.packs then
        chips = #tab.groups > 0 and Touch.chips(sw - S(24), {
            { _("On this Kindle"), function() self:setGroup(nil) end, chosen = not manage, background = tint },
            { _("Get packs"), function() self:setGroup(PaperPacks.MANAGE) end, chosen = manage, background = tint },
        }, self) or nil
    end
    -- the bottom: what's chosen, Cancel, and Create (a new drawing) or Done (a page's paper)
    local foot
    if self.window then
        local function btn(text, bold, fn)
            return Button:new{ text = text, callback = fn, show_parent = self, bordersize = bold and Size.border.thick or Size.border.thin,
                radius = Size.radius.button, margin = 0, padding = bold and Size.padding.large or Size.padding.small,
                text_font_size = bold and 20 or 17, text_font_bold = bold or false, preselect = bold or nil }
        end
        local cancel = btn(_("Cancel"), false, function() self:back() end)
        local ok = btn(self.create and _("Create") or _("Done"), true, function() self:pick(self:chosenIndex()) end)
        local chosen = self.chosen_item or self.papers[self:chosenIndex()]
        local name_w = math.max(S(40), sw - cancel:getSize().w - ok:getSize().w - S(48))
        foot = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = S(6) },
            HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = S(16) },
                TextWidget:new{ text = chosen and chosen.label or "", face = Sticky.hand(22), max_width = name_w },
                HorizontalSpan:new{ width = name_w - math.min(name_w, TextWidget:new{ text = chosen and chosen.label or "", face = Sticky.hand(22) }:getSize().w) },
                cancel, HorizontalSpan:new{ width = S(10) }, ok },
            VerticalSpan:new{ width = S(10) } }
    end
    -- the papers: each group's name in handwriting, then its papers as sticky notes
    local sizes = { Pages.paperCell(sw) }
    local cols, cell_w, cell_h, gap = sizes[1], sizes[3], sizes[4], sizes[5]
    local side = math.floor((cell_w - 2 * S(10)) / 1.08)
    local face = Sticky.hand(Pages.PAPER_FONT + 3)
    local list = VerticalGroup:new{ align = "left" }
    self.rows = {}
    local index = {}
    for i, paper in ipairs(self.papers) do index[paper.id] = i end
    local n = 0
    local chosen_at
    if manage then self:packRows(list, sw - S(12)) end
    for _i, g in ipairs(manage and {} or tab.groups) do
        if self.group == nil or self.group == g.label then
            list[#list + 1] = VerticalSpan:new{ width = S(4) }
            list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = gap },
                TextWidget:new{ text = g.label, face = Sticky.hand(21), max_width = sw - S(40) } }
            list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = gap }, FrameContainer:new{ padding = 0, margin = 0,
                bordersize = 0, background = Blitbuffer.COLOR_GRAY, HorizontalSpan:new{ width = cols * cell_w + (cols - 1) * gap } } }
            list[#list + 1] = VerticalSpan:new{ width = S(6) }
            local line
            for k, paper in ipairs(g.items) do
                n = n + 1
                -- Two packs can use the same file with different tag settings.
                local at = index[paper.id] or paper
                local chosen = paper.id == self.current and (not self.chosen_item or self.chosen_item.pack == paper.pack)
                local img = Pages.stickyTile(paper, side, n, chosen, self.colour)
                local cell = InputContainer:new{ dimen = Geom:new{ w = cell_w, h = cell_h }, show_parent = self,
                    VerticalGroup:new{ align = "center",
                        CenterContainer:new{ dimen = Geom:new{ w = cell_w, h = img:getHeight() },
                            ImageWidget:new{ image = img, image_disposable = false, width = img:getWidth(), height = img:getHeight() } },
                        TextBoxWidget:new{ text = paper.label, face = face, width = cell_w, alignment = "center",
                            height = math.max(Pages.PAPER_LINE, cell_h - img:getHeight()), height_adjust = true,
                            height_overflow_show_ellipsis = true, bold = chosen } } }
                cell.ges_events = { TapPaper = { GestureRange:new{ ges = "tap", range = function() return cell.dimen end } } }
                local me = self
                function cell:onTapPaper() me:tapped(me.create and paper.pack and paper or at); return true end
                if type(at) == "number" then self.rows[at] = cell end
                if (k - 1) % cols == 0 then
                    line = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = gap } }
                    list[#list + 1] = line
                    list[#list + 1] = VerticalSpan:new{ width = gap }
                end
                if chosen then chosen_at = #list - 1 end -- (its row: brought into view below)
                line[#line + 1] = cell
                line[#line + 1] = HorizontalSpan:new{ width = gap }
            end
        end
    end
    local body = VerticalGroup:new{ align = "left", head }
    if chips then
        body[#body + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(12) }, chips }
        body[#body + 1] = VerticalSpan:new{ width = S(8) }
    end
    local view_h = sh - body:getSize().h - (foot and foot:getSize().h or 0) - S(8)
    self.scroller = ScrollableContainer:new{ dimen = Geom:new{ w = sw - S(12), h = math.max(S(60), view_h) }, show_parent = self,
        swipe_full_view = false, list }
    self.cropping_widget = self.scroller
    body[#body + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(6) }, self.scroller }
    if foot then body[#body + 1] = foot end
    body:resetLayout() -- (measured above, before the list and the buttons were in)
    -- the sheet (the tabs, its shadow and its tape are painted round it: paintTo)
    self.sheet_w, self.sheet_h, self.border = sw + 2 * border, sh + 2 * border, border
    self[1] = FrameContainer:new{ width = sw + 2 * border, height = sh + 2 * border, padding = 0, margin = 0,
        bordersize = border, background = Blitbuffer.COLOR_WHITE, body }
    -- (the chosen paper in view; after a tap: where the list was. The
    -- scroller measures itself when first painted: before that it can't be moved.)
    self.scroller:initState()
    if self.keep_offset then
        if self.scroller._is_scrollable then self.scroller:setScrolledOffset(self.keep_offset) end
        self.keep_offset = nil
    elseif chosen_at and self.scroller._is_scrollable then
        -- the paper in use, in view (its row's middle where it can be)
        local y, total = 0, list:getSize().h
        for k = 1, chosen_at - 1 do y = y + list[k]:getSize().h end
        if y + cell_h > self.scroller.dimen.h then
            self.scroller:scrollToRatio(0, math.min(1, (y + cell_h / 2) / total))
        end
    end
end

--- The group chip `label` (nil: All) shown.
function PaperList:setGroup(label)
    if self.group == label then return end
    self.group = label
    self:rebuild(true)
    if self.managing then self:openPacks() end
end

--- Tab `id` shown, from All (›: the first of the next few tabs).
function PaperList:setTab(id)
    if id == Pages.NEXT then
        local per = Pages.MAX_TABS - 2
        local page = (self.tab_page or 1) + 1
        if (page - 1) * per >= #self.tabs - 1 then page = 1 end
        self.tab_page = page
        id = self.tabs[(page - 1) * per + 1].id
    end
    if self.tab == id then return end
    self.tab, self.group = id, nil
    self:rebuild(true)
    if self.managing then self:openPacks() end
end

---------------------------------------------------------------- "+ Packs": paper packs to download

--- The rows of the packs there are, into `list`: each with Download, or Update and Remove
--- (as the Stickers window's "+ Packs": gzreader_stickergrid.lua).
function PaperList:packRows(list, w)
    local PP = self:packsOf()
    local function note(text)
        list[#list + 1] = VerticalSpan:new{ width = S(10) }
        list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(10) },
            TextBoxWidget:new{ text = text, face = Font:getFace("cfont", 16), width = w - S(30) } }
    end
    local function button(text, cb)
        return Button:new{ text = text, callback = cb, show_parent = self, bordersize = Size.border.thin, radius = Size.radius.button,
            margin = 0, padding = Size.padding.default, text_font_size = 17 }
    end
    self.pack_rows = {}
    local function row(pack, sub, actions)
        local buttons = HorizontalGroup:new{ align = "center" }
        local entry = { pack = pack, actions = {} }
        for _i, a in ipairs(actions) do
            buttons[#buttons + 1] = HorizontalSpan:new{ width = S(8) }
            buttons[#buttons + 1] = button(a[1], a[2])
            entry.actions[a.id] = a[2]
        end
        self.pack_rows[#self.pack_rows + 1] = entry
        local tw = math.max(S(60), w - buttons:getSize().w - S(40))
        local words = VerticalGroup:new{ align = "left",
            TextWidget:new{ text = pack.name, face = Font:getFace("cfont", 20), bold = true, max_width = tw },
            TextWidget:new{ text = sub, face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = tw } }
        list[#list + 1] = VerticalSpan:new{ width = S(12) }
        list[#list + 1] = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = S(10) }, words,
            HorizontalSpan:new{ width = math.max(0, tw - words:getSize().w) }, buttons }
    end
    local function count(pack) return PP.count(#pack.items, pack) end
    local function remove(p) return { _("Remove"), function() self:removePack(p) end, id = "remove" } end
    local function download(p, text) return { text, function() self:downloadPack(p) end, id = "download" } end
    note(self.plugin and PP.fromHub(self.plugin) and PP.hub_note or PP.note)
    local listed = {}
    for _i, p in ipairs(self.catalogue and self.catalogue.packs or {}) do
        listed[p.slug] = true
        local state = PP.store:state(p)
        if state == "same" then row(p, count(p) .. " \u{00B7} " .. _("on this Kindle"), { remove(p) })
        elseif state == "changed" then row(p, count(p) .. " \u{00B7} " .. _("a newer one to download"), { download(p, _("Update")), remove(p) })
        else row(p, count(p), { download(p, _("Download")) }) end
    end
    -- (packs on this Kindle that the list doesn't have, or the list couldn't be fetched: they can still be taken off)
    for _i, p in ipairs(PP.store:installed().packs) do
        if not listed[p.slug] then row(p, count(p) .. " \u{00B7} " .. _("on this Kindle"), { remove(p) }) end
    end
    if self.packs_busy then
        note(PP.looking)
    elseif self.packs_err then
        note(PP.why(self.packs_err))
        list[#list + 1] = VerticalSpan:new{ width = S(8) }
        list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(10) }, button(_("Try again"), function() self:openPacks(true) end) }
    elseif self.catalogue and #self.catalogue.packs == 0 and #self.pack_rows == 0 then
        note(PP.none)
    end
end

--- The list of packs to download, fetched (once while the window is open; `again`: once more).
function PaperList:openPacks(again)
    if self.packs_busy or (self.catalogue and not again) then return end
    local PP = self:packsOf()
    self.packs_busy, self.packs_err = true, nil
    self:rebuild()
    local function done(list, err)
        self.packs_busy = nil
        if err == "unreachable" and PP.fromHub(self.plugin) then err = "hub_unreachable" end
        self.catalogue, self.packs_err = list or self.catalogue, (not list) and (err or "?") or nil
        if not list then require("gzreader_log").warn(PP.reason .. ": the packs to download:", tostring(err)) end
        if UIManager:isWidgetShown(self) and self.managing then self:rebuild() end
    end
    require("gzreader_net").run(function()
        UIManager:forceRePaint()
        done(PP.store:fetchList(PP.fetcher(self.plugin)))
    end, { reason = PP.reason })
end

--- Pack `pack` downloaded (or brought up to date); the window shows its pages.
function PaperList:downloadPack(pack)
    local PP = self:packsOf()
    local InfoMessage = require("ui/widget/infomessage")
    require("gzreader_net").run(function()
        local busy = InfoMessage:new{ text = T(_("Downloading %1…"), pack.name), timeout = 0 }
        UIManager:show(busy)
        UIManager:forceRePaint()
        local ok, err = PP.store:install(PP.fetcher(self.plugin), pack)
        UIManager:close(busy)
        if not ok then return UIManager:show(InfoMessage:new{ text = PP.why(err == "unreachable" and PP.fromHub(self.plugin) and "hub_unreachable" or err), timeout = 5 }) end
        self:packsChanged(nil, PP.tab_of and (PP.tab_of .. pack.slug) or nil)
    end, { reason = PP.reason })
end

--- Pack `pack` taken off this Kindle (it can be downloaded again; pages drawn on its paper keep it).
function PaperList:removePack(pack)
    local PP = self:packsOf()
    PP.store:remove(pack.slug)
    self:packsChanged(PP.manage)
end

--- The packs on this Kindle changed: the window's papers and tabs read again, the "+ Packs" tab at `group` (or, a
--- pack just downloaded, tab `show`: the pack's own, when there is one).
function PaperList:packsChanged(group, show)
    Pages.freeTiles()
    if self.what and self.what.reload then
        self.papers, self.tabs = self.what.reload()
        if not self.what.has(self.current) then self.current = nil end
    else
        self.papers = Notepaper.all()
        self.tabs = nil
        self.chosen_item = nil
        if not Notepaper.get(self.current) then self.current = nil end
    end
    if show then
        for _i, t in ipairs(self.tabs or Notepaper.tabs({ create = self.create })) do
            if t.id == show then self.tab, group = show, nil end
        end
    end
    self.group = group
    self:rebuild(true)
end

--- Built again (`top`: the list from its top; else where it was).
function PaperList:rebuild(top)
    self.keep_offset = (not top) and self.scroller and self.scroller._is_scrollable and self.scroller:getScrolledOffset() or nil
    self:free()
    self:init()
    UIManager:setDirty(self, "ui")
end

function PaperList:free()
    InputContainer.free(self)
end

function PaperList:onCloseWidget()
    Pages.freeTiles()
end

--- The index tabs along the sheet's top, painted at (x, y) (the window's corner).
function PaperList:paintTabs(bb, x, y, sheet_top)
    local tabs = self.shown_tabs or self.tabs or {} -- (the sticker window pages its own: self.tabs)
    if #tabs == 0 then return end
    local Sticky = require("gzreader_sticky")
    local pad, gap = S(14), S(4)
    local w = self.sheet_w - 2 * pad
    local tw = math.floor((w - gap * (#tabs - 1)) / #tabs)
    local r = S(10)
    self.tab_hits = {}
    for i, t in ipairs(tabs) do
        local on = t.id == self.tab
        local th = on and self.tab_h or (self.tab_h - S(8))
        local tx, ty = x + pad + (i - 1) * (tw + gap), sheet_top - th
        local edge = self.colour and t.edge and Blitbuffer.ColorRGB32(t.edge[1], t.edge[2], t.edge[3], 0xFF) or nil
        local fill = (self.colour and t.tint and Blitbuffer.ColorRGB32(t.tint[1], t.tint[2], t.tint[3], 0xFF))
            or (on and Blitbuffer.COLOR_WHITE or Blitbuffer.gray(0.08))
        if self.colour and bb.paintRoundedRectRGB32 then bb:paintRoundedRectRGB32(tx, ty, tw, th + r, fill, r)
        else bb:paintRoundedRect(tx, ty, tw, th + r, on and Blitbuffer.COLOR_WHITE or Blitbuffer.gray(0.08), r) end
        if edge and bb.paintRectRGB32 then bb:paintRectRGB32(tx + r, ty + self.border, tw - 2 * r, on and S(5) or S(3), edge) end
        bb:paintBorder(tx, ty, tw, th + r, on and math.max(2, S(2)) or self.border, Blitbuffer.COLOR_BLACK, r)
        local label = TextWidget:new{ text = t.label, face = Sticky.hand(on and 21 or 19), bold = on, max_width = tw - S(8),
            fgcolor = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY }
        local lw, lh = label:getSize().w, label:getSize().h
        label:paintTo(bb, tx + math.floor((tw - lw) / 2), ty + math.floor((th - lh) / 2) + S(2))
        label:free()
        self.tab_hits[i] = { x = tx, y = ty, w = tw, h = th, id = t.id }
    end
end

function PaperList:paintTo(bb, x, y)
    -- (a window: painted where it is, the Notes tab around it as it was)
    local win = self.win
    local wx, wy = x + (win and win.x or 0), y + (win and win.y or 0)
    local sheet_top = wy + self.tab_h
    -- the tabs first (the sheet covers their bottoms), then the sheet's shadow and the sheet
    self:paintTabs(bb, wx, wy, sheet_top + S(10))
    if win then bb:paintRect(wx + S(6), sheet_top + S(7), self.sheet_w, self.sheet_h, Blitbuffer.gray(0.30)) end
    self[1]:paintTo(bb, wx, sheet_top)
    self.dimen = Geom:new{ x = wx, y = wy, w = self.sheet_w, h = self.tab_h + self.sheet_h }
    -- the tab shown joins the sheet (its line across is gone)
    for _i, h in ipairs(self.tab_hits or {}) do
        if h.id == self.tab then bb:paintRect(h.x + S(2), sheet_top, h.w - S(4), self.border, Blitbuffer.COLOR_WHITE) end
    end
    -- a strip of tape across the sheet's bottom edge (its top has the tabs), as the Quick note's
    if win then
        local tw, th = S(70), S(18)
        bb:paintRect(wx + math.floor((self.sheet_w - tw) / 2), sheet_top + self.sheet_h - math.floor(th / 2), tw, th, Blitbuffer.gray(0.22))
    end
end

--- The window: a tap outside it is Cancel (inside, the tiles and buttons have it).
function PaperList:onTapOutside(_arg, ges)
    if not ges or not ges.pos then return false end
    for _i, h in ipairs(self.tab_hits or {}) do
        if ges.pos.x >= h.x and ges.pos.x < h.x + h.w and ges.pos.y >= h.y and ges.pos.y < h.y + h.h then
            self:setTab(h.id)
            return true
        end
    end
    if not self.window then return false end
    if ges.pos:intersectWith(self.dimen) then return false end
    self:back()
    return true
end

function PaperList:chosenIndex()
    for i, paper in ipairs(self.papers) do if paper.id == self.current then return i end end
    if self.chosen_item then return self.chosen_item end
    return 1
end

--- A tap on paper `i`: in a window it's chosen (Create or Done takes it); on the whole screen it's picked at once.
--- (`i`: a paper's place in `papers`, or an item that isn't a paper, such as a planner book.)
function PaperList:tapped(i)
    local item = type(i) == "table" and i or self.papers[i]
    if not self.window then return self:pick(i) end
    if item.id == self.current and (not self.create or (self.chosen_item or self.papers[self:chosenIndex()]) == item) then return end
    self.current = item.id
    self.chosen_item = type(i) == "table" and i or nil
    self:rebuild()
end

function PaperList:pick(i)
    local item = type(i) == "table" and i or self.chosen_item or self.papers[i]
    UIManager:close(self, "ui")
    -- (Done with nothing to choose, e.g. the ornament packs' window with none downloaded: as Cancel)
    if not item then
        if self.on_back then self.on_back() end
        return
    end
    if self.on_pick then self.on_pick(item.id, item) end
end

function PaperList:back()
    UIManager:close(self, "ui")
    if self.on_back then self.on_back() end
end

Pages.PaperList = PaperList

--- opts: current (the page's paper id), title, on_pick(id), on_back();
--- create: a new drawing's (a tap chooses; Create picks, Cancel is on_back);
--- window: the same window for a page's paper (Done picks).
function Pages.showPapers(opts)
    local list = PaperList:new{
        title = opts.title or _("Paper"),
        papers = Notepaper.all(),
        current = opts.current,
        on_pick = opts.on_pick,
        on_back = opts.on_back,
        plugin = opts.plugin,
        create = opts.create,
        window = opts.window or opts.create,
    }
    UIManager:show(list, "ui")
    return list
end

return Pages
