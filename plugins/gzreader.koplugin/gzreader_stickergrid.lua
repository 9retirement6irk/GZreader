--[[--
The Stickers tool's picker (gzreader_stickers.lua): a window over the drawing,
as the Paper window is (gzreader_drawpages.lua's PaperList: the same sheet,
shadow, tape and index tabs, drawn by its own code). A tab for each sticker
pack downloaded to this Kindle, then Kid Pix only when your Memos has the
fork's stickers (upstream Memos doesn't): its category's name opens the list of
categories, and a category's pictures are fetched the first time it's opened,
then kept. The last tab, "+ Packs", lists GZreader's packs to download
(Whimsy, Neon dream, Planner) or take off again; with no pack yet the window
opens there. On a Kindle joined to a device hub "+ Packs" lists the hub's packs
(edited on its Stickers page) in the site's place, to download the same way;
the ones downloaded are kept as the hub has them by themselves. A tap on a sticker picks it (the window closes); a tap outside,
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
Grid.MORE = "more"
Grid.NEXT = "next"
Grid.MAX_TABS = 6 -- (more tabs than this: the packs a few at a time, a › tab for the rest)
-- tab colours on a colour screen (a tint and a top edge): a pack's own come with it
Grid.LOOKS = {
    kidpix = { tint = { 0xE3, 0xF1, 0xFF }, edge = { 0x2F, 0x80, 0xED } },
    more = { tint = { 0xEE, 0xEE, 0xEE }, edge = { 0x77, 0x77, 0x77 } },
}

--- The window's tabs: each pack on this Kindle, then Kid Pix only when the
--- Memos server GZreader is signed in to has the fork's stickers
--- (Stickers.kidpix: upstream Memos has none, so no tab there), then "+ Packs".
function Grid.tabsFor(plugin)
    local tabs = {}
    for _i, c in ipairs(Stickers.packs()) do
        tabs[#tabs + 1] = { id = c.slug, label = c.name, cat = c, tint = c.tint, edge = c.edge }
    end
    if Stickers.kidpix(plugin) == true then
        local look = Grid.LOOKS.kidpix
        tabs[#tabs + 1] = { id = Grid.KIDPIX, label = _("Kid Pix"), tint = look.tint, edge = look.edge }
    end
    tabs[#tabs + 1] = { id = Grid.MORE, label = _("+ Packs"), tint = Grid.LOOKS.more.tint, edge = Grid.LOOKS.more.edge }
    return tabs
end

--- The tabs drawn, of `all`: all of them while they fit (`max`); else the page
--- of them tab `current` is on (`page` when it's "+ Packs"), a › tab to the
--- next page, and "+ Packs". Returns them and the page.
function Grid.shownTabs(all, current, page, max)
    if #all <= max then return all, 1 end
    local per = max - 2
    local rest = {}
    for _i, t in ipairs(all) do if t.id ~= Grid.MORE then rest[#rest + 1] = t end end
    local pages = math.ceil(#rest / per)
    for i, t in ipairs(rest) do if t.id == current then page = math.ceil(i / per) end end
    page = math.max(1, math.min(pages, page or 1))
    local out = {}
    for i = (page - 1) * per + 1, math.min(#rest, page * per) do out[#out + 1] = rest[i] end
    out[#out + 1] = { id = Grid.NEXT, label = "\u{203A}" }
    out[#out + 1] = all[#all]
    return out, page
end

--- How many stickers a row holds in a sheet `w` wide, and a cell's side.
function Grid.layout(w)
    local cols = w >= 1000 and 6 or (w >= 700 and 5 or 4)
    return cols, math.floor(w / cols)
end

--- The visible cells can share a picture, including two copies of the same sticker.
function Grid:thumb(item, side)
    self.bbs = self.bbs or {}
    local key = item.file .. ":" .. side
    local entry = self.bbs[key]
    if not entry then
        entry = { key = key, bb = Stickers.render(item, side, side), users = 0 }
        self.bbs[key] = entry
    end
    return entry.bb, entry
end

local StickerCell = InputContainer:extend{}

function StickerCell:free()
    if not self.entry then return end
    self[1]:free()
    self[1] = nil
    local entry = self.entry
    self.entry = nil
    entry.users = entry.users - 1
    if entry.users == 0 then
        self.grid.bbs[entry.key] = nil
        if entry.bb then entry.bb:free() end
    end
end

function StickerCell:paintTo(bb, x, y)
    -- ScrollableContainer positions every row, including the ones it crops away.
    -- Move the tap range even when there is no picture to paint.
    local scroller = self.grid.scroller
    local top = scroller.dimen.y
    local height = scroller._crop_h_limited or scroller._crop_h or scroller.dimen.h
    if y + self.dimen.h <= top or y >= top + height then
        self.dimen.x, self.dimen.y = x, y
        self:free()
        return
    end
    if not self.entry then
        local tb, entry = self.grid:thumb(self.item, self.side)
        self.entry = entry
        entry.users = entry.users + 1
        local inside = tb and ImageWidget:new{ image = tb, image_disposable = false, alpha = true }
            or TextWidget:new{ text = self.item.name ~= "" and self.item.name or "?", face = Font:getFace("cfont", 12), max_width = self.dimen.w - S(16) }
        self[1] = CenterContainer:new{ dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h }, inside }
    end
    InputContainer.paintTo(self, bb, x, y)
end

function StickerCell:onTapSticker()
    self.grid:pick(self.item)
    return true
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
    self.all_tabs = self.all_tabs or Grid.tabsFor(self.plugin)
    local tab
    for _i, t in ipairs(self.all_tabs) do if t.id == self.tab then tab = t end end
    tab = tab or self.all_tabs[1]
    self.tab = tab.id
    self.tabs, self.tab_page = Grid.shownTabs(self.all_tabs, self.tab, self.tab_page, Grid.MAX_TABS)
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
    local more = tab.id == Grid.MORE
    -- (a pack with sub-packs: one of them at a time, chosen from a list like Kid Pix's categories)
    local items = not more and self.cat and (self.cat.pack or kidpix) and self.cat.items or {}
    self.parts, self.part = nil, nil
    if not kidpix and not more and self.cat then
        self.parts, self.part = Grid.subPacks(self.cat, items, Grid.openSubPack(self.cat.slug))
    end
    if self.part then
        items = self.part.items
        self.group_button = Button:new{ text = self.part.name .. "  \u{25BE}", callback = function() self:chooseSubPack() end, show_parent = self,
            bordersize = Size.border.thin, radius = Size.radius.button, margin = 0, padding = Size.padding.small, text_font_size = 17 }
        head[#head + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(12) }, self.group_button }
    elseif kidpix and self.cat and not self.cat.pack then
        -- (kept: the list of categories drops down from it)
        self.cat_button = Button:new{ text = self.cat.name .. "  \u{25BE}", callback = function() self:chooseCategory() end, show_parent = self,
            bordersize = Size.border.thin, radius = Size.radius.button, margin = 0, padding = Size.padding.small, text_font_size = 17 }
        head[#head + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(12) }, self.cat_button }
    else
        head[#head + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(16) },
            TextWidget:new{ text = more and self:moreHint() or kidpix and _("Kid Pix stickers from your Memos") or _("Tap one to put it on the page"),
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
    local row
    for k, item in ipairs(items) do
        if (k - 1) % self.cols == 0 then
            row = HorizontalGroup:new{ align = "top" }
            list[#list + 1] = row
        end
        local box = StickerCell:new{ dimen = Geom:new{ w = cell, h = cell }, grid = self, item = item, side = cell - 2 * pad }
        box.ges_events = { TapSticker = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
        self.cells[#self.cells + 1] = { w = box, item = item }
        row[#row + 1] = box
    end
    if more then
        self:moreRows(list, sw - S(12))
    elseif #items == 0 then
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
    -- (everything: the tab that was on is taller than the others, and what's under the window draws over where it stood)
    UIManager:setDirty("all", "ui")
end

--- Tab `id` shown: a pack; Kid Pix at the category last opened there (fetched
--- when needed); "+ Packs", the packs to download (looked up the first time); ›, the next few tabs.
function Grid:setTab(id)
    if id == Grid.NEXT then
        local per = Grid.MAX_TABS - 2
        local page = (self.tab_page or 1) + 1
        if (page - 1) * per >= #self.all_tabs - 1 then page = 1 end
        local t = self.all_tabs[(page - 1) * per + 1]
        if not t or t.id == Grid.MORE then return end
        id = t.id
    end
    if id == self.tab then return end
    self.tab = id
    if id == Grid.MORE then
        self.cat = nil
        self:rebuild()
        return self:openMore()
    end
    if id == Grid.KIDPIX then
        self.cat = nil
        return self:openKidPix()
    end
    if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_sticker_category", id) end
    self:rebuild()
end

---------------------------------------------------------------- "+ Packs": packs to download

--- How this Kindle fetches packs (gzreader_stickers.lua: fetch(path, max)):
--- from its hub when it's joined to one, else from GZreader's site.
function Grid:fetcher()
    if Stickers.fromHub(self.plugin) then return Stickers.hubFetcher(self.plugin) end
    return Stickers.siteFetcher()
end

--- The line under "Stickers" on the "+ Packs" tab.
function Grid:moreHint()
    if Stickers.fromHub(self.plugin) then return _("Your hub's sticker packs, to download and keep on this Kindle") end
    return _("Sticker packs to download and keep on this Kindle")
end

--- The "+ Packs" tab's rows, into `list`: each pack there is, with Download, or Update and Remove.
function Grid:moreRows(list, w)
    local function note(text)
        list[#list + 1] = VerticalSpan:new{ width = S(10) }
        list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(4) },
            require("ui/widget/textboxwidget"):new{ text = text, face = Font:getFace("cfont", 16), width = w - S(24) } }
    end
    local function button(text, cb)
        return Button:new{ text = text, callback = cb, show_parent = self, bordersize = Size.border.thin, radius = Size.radius.button,
            margin = 0, padding = Size.padding.default, text_font_size = 17 }
    end
    self.more_rows = {}
    local function row(pack, sub, actions)
        local buttons = HorizontalGroup:new{ align = "center" }
        local entry = { pack = pack, actions = {} }
        for _i, a in ipairs(actions) do
            buttons[#buttons + 1] = HorizontalSpan:new{ width = S(8) }
            buttons[#buttons + 1] = button(a[1], a[2])
            entry.actions[a.id] = a[2]
        end
        self.more_rows[#self.more_rows + 1] = entry
        local tw = math.max(S(60), w - buttons:getSize().w - S(28))
        local words = VerticalGroup:new{ align = "left",
            TextWidget:new{ text = pack.name, face = Font:getFace("cfont", 20), bold = true, max_width = tw },
            TextWidget:new{ text = sub, face = Font:getFace("cfont", 14), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = tw } }
        list[#list + 1] = VerticalSpan:new{ width = S(12) }
        list[#list + 1] = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = S(4) }, words,
            HorizontalSpan:new{ width = math.max(0, tw - words:getSize().w) }, buttons }
    end
    local function count(pack) return T(_("%1 stickers"), #pack.items) end
    local listed = {}
    for _i, p in ipairs(self.catalogue and self.catalogue.packs or {}) do
        listed[p.slug] = true
        local state = Stickers.packState(p)
        if state == "same" then
            row(p, count(p) .. " \u{00B7} " .. _("on this Kindle"), { { _("Remove"), function() self:removePack(p) end, id = "remove" } })
        elseif state == "changed" then
            row(p, count(p) .. " \u{00B7} " .. _("a newer one to download"), { { _("Update"), function() self:downloadPack(p) end, id = "download" },
                { _("Remove"), function() self:removePack(p) end, id = "remove" } })
        else
            row(p, count(p), { { _("Download"), function() self:downloadPack(p) end, id = "download" } })
        end
    end
    -- (packs on this Kindle that the list doesn't have, or the list couldn't be fetched: they can still be taken off)
    for _i, p in ipairs(Stickers.installed().packs) do
        if not listed[p.slug] then row(p, count(p) .. " \u{00B7} " .. _("on this Kindle"), { { _("Remove"), function() self:removePack(p) end, id = "remove" } }) end
    end
    if self.more_busy then
        note(_("Looking for sticker packs…"))
    elseif self.more_err then
        note(Stickers.why(self.more_err))
        list[#list + 1] = VerticalSpan:new{ width = S(8) }
        list[#list + 1] = HorizontalGroup:new{ HorizontalSpan:new{ width = S(4) }, button(_("Try again"), function() self:openMore(true) end) }
    elseif self.catalogue and #self.catalogue.packs == 0 and #self.more_rows == 0 then
        note(_("No sticker packs to download yet."))
    elseif self.catalogue and Stickers.fromHub(self.plugin) then
        note(_("These are your hub's packs. The ones you download are kept as the hub has them."))
    end
end

--- The list of packs to download, fetched (once while the window is open; `again`: once more).
function Grid:openMore(again)
    if self.more_busy or (self.catalogue and not again) then return end
    self.more_busy, self.more_err = true, nil
    self:rebuild()
    local function done(list, err)
        self.more_busy = nil
        local unreachable = Stickers.fromHub(self.plugin) and "hub_unreachable" or "packs_unreachable"
        self.catalogue, self.more_err = list or self.catalogue, (not list) and (err == "unreachable" and unreachable or err or "?") or nil
        if not list then Log.warn("stickers: the packs to download:", tostring(err)) end
        if UIManager:isWidgetShown(self) and self.tab == Grid.MORE then self:rebuild() end
    end
    require("gzreader_net").run(function()
        UIManager:forceRePaint()
        done(Stickers.fetchPacks(self:fetcher()))
    end, { reason = "stickers" })
end

--- Pack `pack` downloaded (or brought up to date); the window goes to its tab.
function Grid:downloadPack(pack)
    require("gzreader_net").run(function()
        local busy = InfoMessage:new{ text = T(_("Downloading %1…"), pack.name), timeout = 0 }
        UIManager:show(busy)
        UIManager:forceRePaint()
        local ok, err = Stickers.install(self:fetcher(), pack)
        UIManager:close(busy)
        if not ok then
            local unreachable = Stickers.fromHub(self.plugin) and "hub_unreachable" or "packs_unreachable"
            return UIManager:show(InfoMessage:new{ text = Stickers.why(err == "unreachable" and unreachable or err), timeout = 5 })
        end
        self.all_tabs, self.tab, self.cat = nil, "gz-" .. pack.slug, nil
        if G_reader_settings then G_reader_settings:saveSetting("gzreader_drawing_sticker_category", self.tab) end
        self:rebuild()
    end, { reason = "stickers" })
end

--- Pack `pack` taken off this Kindle (it can be downloaded again).
function Grid:removePack(pack)
    Stickers.remove(pack.slug)
    self.all_tabs = nil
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
        local busy = require("gzreader_noticebar").message(InfoMessage, { text = _("Fetching the stickers…"), timeout = 0 })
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
        local busy = require("gzreader_noticebar").message(InfoMessage, { text = T(_("Fetching %1 stickers…"), cat.name), timeout = 0 })
        UIManager:show(busy)
        UIManager:forceRePaint()
        local n, err = Stickers.fetchCategory(server, cat)
        UIManager:close(busy)
        if n == 0 then return UIManager:show(InfoMessage:new{ text = Stickers.why(err), timeout = 5 }) end
        show()
    end, { reason = "stickers" })
end

--- Kid Pix's categories, as a list that drops down from the category's
--- button (each with how many stickers it has; the one open in bold); a tap
--- outside it puts it away. Grid.DROP_ROWS rows at a time, the rest scrolled to.
Grid.DROP_ROWS = 9
function Grid.categoryRows(cats, current, on_pick)
    local rows = {}
    for _i, c in ipairs(cats or {}) do
        rows[#rows + 1] = { { text = T(_("%1  (%2)"), c.name, #c.items), align = "left", font_bold = c == current,
            callback = function() on_pick(c) end } }
    end
    return rows
end

--- A pack's sub-packs as the list's entries: { { name, items, key } } in the
--- pack's order (stickers in no sub-pack first, as "Other"), and the one open:
--- `open` (a key kept from last time) when the pack still has it, else the
--- first. Nil, nil for a pack without sub-packs (its stickers all together).
function Grid.subPacks(cat, items, open)
    local sections = Stickers.sections(cat and cat.groups, items or {})
    local named = false
    for _i, part in ipairs(sections) do if part.label then named = true end end
    if not named then return nil, nil end
    local parts, current = {}, nil
    for _i, part in ipairs(sections) do
        local p = { name = part.label or _("Other"), items = part.items, key = part.label or "" }
        parts[#parts + 1] = p
        if open ~= nil and p.key == open then current = p end
    end
    return parts, current or parts[1]
end

--- The sub-pack last opened in pack `slug` (kept for next time), and keeping it.
function Grid.openSubPack(slug)
    local kept = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_sticker_subpacks")
    return type(kept) == "table" and kept[slug] or nil
end
function Grid.keepSubPack(slug, key)
    if not G_reader_settings then return end
    local kept = G_reader_settings:readSetting("gzreader_drawing_sticker_subpacks")
    kept = type(kept) == "table" and kept or {}
    kept[slug] = key
    G_reader_settings:saveSetting("gzreader_drawing_sticker_subpacks", kept)
end

--- A pack's sub-packs, as the list that drops down from the sub-pack's
--- button (the same list as Kid Pix's categories): a tap shows that one.
function Grid:chooseSubPack()
    local ButtonDialog = require("ui/widget/buttondialog")
    local drop
    local rows = Grid.categoryRows(self.parts, self.part, function(p)
        UIManager:close(drop)
        if p == self.part or not self.cat then return end
        Grid.keepSubPack(self.cat.slug, p.key)
        self:rebuild()
    end)
    local button = self.group_button
    drop = ButtonDialog:new{
        buttons = rows,
        width = math.min(S(320), self.win.w - S(24)),
        rows_per_page = Grid.DROP_ROWS,
        anchor = button and function() return button.dimen, true end or nil,
    }
    self.drop = drop
    UIManager:show(drop)
    return drop
end

function Grid:chooseCategory()
    local ButtonDialog = require("ui/widget/buttondialog")
    local drop
    local rows = Grid.categoryRows(self.index and self.index.categories, self.cat, function(c)
        UIManager:close(drop)
        self:showCategory(c)
    end)
    local button = self.cat_button
    drop = ButtonDialog:new{
        buttons = rows,
        width = math.min(S(320), self.win.w - S(24)),
        rows_per_page = Grid.DROP_ROWS,
        -- (under the button, its left edge on the button's: a dropdown)
        anchor = button and function() return button.dimen, true end or nil,
    }
    self.drop = drop
    UIManager:show(drop)
    return drop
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
    for _i, c in ipairs(self.cells or {}) do c.w:free() end
    -- Thumbnails requested directly (e.g. by the emulator tour) have no cell.
    for _k, entry in pairs(self.bbs or {}) do if entry.bb then entry.bb:free() end end
    self.bbs = nil
end

--- The picker, on the pack (or Kid Pix category) last opened; the first pack
--- the first time; with nothing to show yet, on "+ Packs" (the packs to download).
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
    if grid.tab == Grid.MORE then grid:openMore() end
    -- (not known yet whether this Memos has Kid Pix stickers: asked now; its tab joins the window if it does)
    Stickers.probe(plugin, function(has)
        if has and UIManager:isWidgetShown(grid) then
            grid.all_tabs = nil
            grid:rebuild()
        end
    end)
    return grid
end

return Grid
