--[[--
The Stickers tool's picker (gzreader_stickers.lua): a window over the drawing,
as the Paper window is (gzreader_drawpages.lua's PaperList: the same sheet,
shadow, tape and index tabs, drawn by its own code). A tab for each of
GZreader's built-in packs (Whimsy, Neon dream, Planner), then Kid Pix only when
your Memos has the fork's stickers (upstream Memos doesn't): its category's name opens the list of
categories, and a category's pictures are fetched the first time it's opened,
then kept. A tap on a sticker picks it (the window closes); a tap outside,
or Cancel, closes it.

    StickerGrid.show(plugin, { on_pick = function(item, cat) end })
]]

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Log = require("gzreader_log")
local Stickers = require("gzreader_stickers")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local function S(n) return Screen:scaleBySize(n) end

local Grid = InputContainer:extend{
    name = "gz_sticker_grid",
    covers_fullscreen = false,
    plugin = nil, index = nil, cat = nil,
    on_pick = nil,
}

Grid.KIDPIX = "kidpix"
-- each built-in pack's tab colours (a colour screen): its tint and its top edge
Grid.LOOKS = {
    ["gz-whimsy"] = { tint = { 0xFF, 0xE6, 0xF0 }, edge = { 0xFF, 0x5D, 0x9E } },
    ["gz-neon-dream"] = { tint = { 0xF0, 0xE6, 0xFF }, edge = { 0xA6, 0x5C, 0xFF } },
    ["gz-planner"] = { tint = { 0xFF, 0xF3, 0xD9 }, edge = { 0xF2, 0x9F, 0x1C } },
    kidpix = { tint = { 0xE3, 0xF1, 0xFF }, edge = { 0x2F, 0x80, 0xED } },
}

--- The window's tabs: a built-in pack each, then Kid Pix only when the Memos
--- server GZreader is signed in to has the fork's stickers (Stickers.kidpix:
--- upstream Memos has none, so no tab there).
function Grid.tabsFor(plugin)
    local tabs = {}
    for _i, c in ipairs(Stickers.builtin()) do
        local look = Grid.LOOKS[c.slug] or {}
        tabs[#tabs + 1] = { id = c.slug, label = c.name, cat = c, tint = look.tint, edge = look.edge }
    end
    if Stickers.kidpix(plugin) == true then
        local look = Grid.LOOKS.kidpix
        tabs[#tabs + 1] = { id = Grid.KIDPIX, label = _("Kid Pix"), tint = look.tint, edge = look.edge }
    end
    return tabs
end

--- How many stickers a row holds in a sheet `w` wide, and a cell's side.
function Grid.layout(w)
    local cols = w >= 1000 and 6 or (w >= 700 and 5 or 4)
    return cols, math.floor(w / cols)
end

--- A sticker's picture fitted into a square `side` wide (kept while the picker is open).
function Grid:thumb(item, side)
    self.bbs = self.bbs or {}
    local key = item.file .. ":" .. side
    if self.bbs[key] == nil then
        local bb = Stickers.render(item, side, side) -- (drawn from its SVG, fitted into the square)
        self.bbs[key] = bb or false
    end
    return self.bbs[key] or nil
end

function Grid:colourOn()
    local ok, Colour = pcall(require, "gzreader_colour")
    return ok and Colour.enabled and Colour.enabled() or false
end

function Grid:init()
    local Pages = require("gzreader_drawpages")
    local Sticky = require("gzreader_sticky")
    local full_w, full_h = Screen:getWidth(), Screen:getHeight()
    local win = Pages.popupRect(full_w, full_h)
    self.win, self.window = win, true
    self.colour = self:colourOn()
    self.tabs = self.tabs or Grid.tabsFor(self.plugin)
    local tab
    for _i, t in ipairs(self.tabs) do if t.id == self.tab then tab = t end end
    tab = tab or self.tabs[1]
    self.tab = tab.id
    if tab.cat then self.cat = tab.cat end
    local tab_h = S(Pages.TAB_H)
    self.tab_h = tab_h
    local border = math.max(1, S(1.5))
    local sw, sh = win.w - 2 * border, win.h - tab_h - 2 * border
    self.dimen = Geom:new{ x = win.x, y = win.y, w = win.w, h = win.h }
    self.ges_events = { TapOutside = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = full_w, h = full_h } } } }
    self.key_events = Device:hasKeys() and { Close = { { "Back" } } } or {}
    -- the top: "Stickers" in handwriting; on Kid Pix, its category (a tap: the list of them)
    local head = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = S(6) },
        HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = S(16) },
            TextWidget:new{ text = _("Stickers"), face = Sticky.hand(26), max_width = sw - S(40) } } }
    local kidpix = tab.id == Grid.KIDPIX
    if kidpix and self.cat and not self.cat.builtin then
        head[#head + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(12) },
            Button:new{ text = self.cat.name .. "  \u{25BE}", callback = function() self:chooseCategory() end, show_parent = self,
                bordersize = Size.border.thin, radius = Size.radius.button, margin = 0, padding = Size.padding.small, text_font_size = 17 } }
    else
        head[#head + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(16) },
            TextWidget:new{ text = kidpix and _("Kid Pix stickers from your Memos") or _("Tap one to put it on the page"),
                face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = sw - S(32) } }
    end
    head[#head + 1] = VerticalSpan:new{ width = S(8) }
    -- the bottom: Cancel
    local cancel = Button:new{ text = _("Cancel"), callback = function() self:onClose() end, show_parent = self,
        bordersize = Size.border.thin, radius = Size.radius.button, margin = 0, padding = Size.padding.small, text_font_size = 17 }
    local foot = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = S(6) },
        HorizontalGroup:new{ HorizontalSpan:new{ width = sw - cancel:getSize().w - S(16) }, cancel }, VerticalSpan:new{ width = S(10) } }
    -- the stickers, in rows
    self.cols, self.cell = Grid.layout(sw - S(24))
    local cell, pad = self.cell, S(8)
    local list = VerticalGroup:new{ align = "left" }
    self.cells = {}
    local items = self.cat and (self.cat.builtin or kidpix) and self.cat.items or {}
    local row
    for k, item in ipairs(items) do
        if (k - 1) % self.cols == 0 then
            row = HorizontalGroup:new{ align = "top" }
            list[#list + 1] = row
        end
        local tb = self:thumb(item, cell - 2 * pad)
        local inside = tb and ImageWidget:new{ image = tb, image_disposable = false, alpha = true }
            or TextWidget:new{ text = item.name ~= "" and item.name or "?", face = Font:getFace("cfont", 12), max_width = cell - S(16) }
        local box = InputContainer:new{ dimen = Geom:new{ w = cell, h = cell },
            CenterContainer:new{ dimen = Geom:new{ w = cell, h = cell }, inside } }
        box.ges_events = { TapSticker = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
        local me = self
        function box:onTapSticker() me:pick(item); return true end
        self.cells[#self.cells + 1] = { w = box, item = item }
        row[#row + 1] = box
    end
    if #items == 0 then
        list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(16) },
            TextWidget:new{ text = kidpix and _("Fetching the stickers…") or _("No stickers here."), face = Font:getFace("cfont", 16),
                max_width = sw - S(32) } }
    end
    local body = VerticalGroup:new{ align = "left", head }
    local view_h = sh - head:getSize().h - foot:getSize().h - S(4)
    self.scroller = ScrollableContainer:new{ dimen = Geom:new{ w = sw - S(12), h = math.max(S(60), view_h) }, show_parent = self,
        swipe_full_view = false, list }
    self.cropping_widget = self.scroller
    body[#body + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(12) }, self.scroller }
    body[#body + 1] = foot
    body:resetLayout()
    self.sheet_w, self.sheet_h, self.border = sw + 2 * border, sh + 2 * border, border
    self[1] = FrameContainer:new{ width = sw + 2 * border, height = sh + 2 * border, padding = 0, margin = 0,
        bordersize = border, background = Blitbuffer.COLOR_WHITE, body }
    self.scroller:initState()
end

-- the tabs, the sheet, its shadow and its tape: the Paper window's own
function Grid:paintTabs(bb, x, y, sheet_top) return require("gzreader_drawpages").PaperList.paintTabs(self, bb, x, y, sheet_top) end
function Grid:paintTo(bb, x, y) return require("gzreader_drawpages").PaperList.paintTo(self, bb, x, y) end
function Grid:onTapOutside(arg, ges) return require("gzreader_drawpages").PaperList.onTapOutside(self, arg, ges) end

function Grid:rebuild()
    self:free()
    self:init()
    UIManager:setDirty(self, "ui")
end

--- Tab `id` shown: a built-in pack; Kid Pix at the category last opened there (fetched when needed).
function Grid:setTab(id)
    if id == self.tab then return end
    self.tab = id
    if id == Grid.KIDPIX then
        self.cat = nil
        return self:openKidPix()
    end
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_sticker_category", id) end
    self:rebuild()
end

--- Kid Pix: its list (fetched the first time), then its category last opened.
function Grid:openKidPix()
    local function at(index)
        self.index = index
        local last = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_sticker_category")
        local cat = index.categories[1]
        for _i, c in ipairs(index.categories) do if c.slug == last then cat = c end end
        self:showCategory(cat)
    end
    local index = self.index or Stickers.index()
    if index then return at(index) end
    self:rebuild()
    local server = Stickers.server(self.plugin)
    if not server then return UIManager:show(InfoMessage:new{ text = Stickers.why("no_server"), timeout = 5 }) end
    require("gzreader_net").run(function()
        local busy = InfoMessage:new{ text = _("Fetching the stickers…"), timeout = 0 }
        UIManager:show(busy)
        UIManager:forceRePaint()
        local got, err = Stickers.fetchIndex(server)
        UIManager:close(busy)
        if not got then
            Log.warn("stickers: the list:", tostring(err))
            return UIManager:show(InfoMessage:new{ text = Stickers.why(err), timeout = 5 })
        end
        at(got)
    end, { reason = "stickers" })
end

--- Kid Pix category `cat` shown (its pictures fetched first when they aren't all here).
function Grid:showCategory(cat)
    local function show()
        self.cat, self.tab = cat, Grid.KIDPIX
        if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_sticker_category", cat.slug) end
        self:rebuild()
    end
    if Stickers.have(cat) == #cat.items then return show() end
    local server = Stickers.server(self.plugin)
    if not server then
        if Stickers.have(cat) > 0 then return show() end
        return UIManager:show(InfoMessage:new{ text = Stickers.why("no_server"), timeout = 5 })
    end
    require("gzreader_net").run(function()
        local busy = InfoMessage:new{ text = T(_("Fetching %1 stickers…"), cat.name), timeout = 0 }
        UIManager:show(busy)
        UIManager:forceRePaint()
        local n, err = Stickers.fetchCategory(server, cat)
        UIManager:close(busy)
        if n == 0 then return UIManager:show(InfoMessage:new{ text = Stickers.why(err), timeout = 5 }) end
        show()
    end, { reason = "stickers" })
end

--- Kid Pix's categories (each with how many stickers it has).
function Grid:chooseCategory()
    local Menu = require("ui/widget/menu")
    local menu
    local items = {}
    for _i, c in ipairs(self.index and self.index.categories or {}) do
        items[#items + 1] = { text = c.name, mandatory = tostring(#c.items), bold = c == self.cat,
            callback = function() UIManager:close(menu); self:showCategory(c) end }
    end
    menu = Menu:new{ title = _("Kid Pix stickers"), item_table = items, width = Screen:getWidth(), height = Screen:getHeight(),
        is_borderless = true, covers_fullscreen = true }
    UIManager:show(menu)
    return menu
end

--- Sticker `item` picked: the window closes, the tool takes it.
function Grid:pick(item)
    if not Stickers.path(item) then return end
    Log.info("stickers: picked", item.file)
    local cat = self.cat
    UIManager:close(self, "ui")
    if self.on_pick then self.on_pick(item, cat) end
end

function Grid:back() return self:onClose() end

function Grid:onClose()
    UIManager:close(self, "ui")
    return true
end

function Grid:onCloseWidget()
    for _k, bb in pairs(self.bbs or {}) do if bb then bb:free() end end
    self.bbs = nil
end

--- The picker, on the pack (or Kid Pix category) last opened; the first pack the first time.
function Grid.show(plugin, opts)
    opts = opts or {}
    local last = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_sticker_category")
    local kidpix = Stickers.kidpix(plugin) == true
    local index = kidpix and Stickers.index() or nil
    local grid = Grid:new{ plugin = plugin, index = index, on_pick = opts.on_pick,
        tab = (type(last) == "string" and last:sub(1, 3) == "gz-") and last or nil }
    UIManager:show(grid)
    -- (a Kid Pix category last: opened there, its pictures fetched if needed)
    if type(last) == "string" and last:sub(1, 3) ~= "gz-" and index then
        for _i, c in ipairs(index.categories) do
            if c.slug == last then grid.tab = Grid.KIDPIX; grid:showCategory(c) end
        end
    end
    -- (not known yet whether this Memos has Kid Pix stickers: asked now; its tab joins the window if it does)
    Stickers.probe(plugin, function(has)
        if has and UIManager:isWidgetShown(grid) then
            grid.tabs = nil
            grid:rebuild()
        end
    end)
    return grid
end

return Grid
