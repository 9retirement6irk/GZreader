--[[--
The audiobook player's Browse (its Shelf page's Browse key): the server's audiobook
catalog inside the player, as the music player's Browse has Plex's music. Search,
Continue listening, Recently added, All audiobooks, Authors, Series, Genres… are the
Catalog's Audiobooks page's own lists (gzreader_browser.lua, section "audiobooks":
Grimmory, BookOrbit, or a Plex library when that's where audiobooks come from),
drawn here as the player's lines: nothing new is asked of a server.

A Browser is made for it whose menu is a stand-in (Nav below: what the Browser uses
of KOReader's Menu), so its lists arrive here. Choosing an audiobook does what it
does in the Catalog: it opens if it's on the Kindle (this player then becomes that
book's), else it offers to download it.

Keys: ▲ ▼ choose, Press opens, ◀ ▶ pages; Back goes up a list, then back to the Shelf.
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Log = require("gzreader_log")
local Touch = require("gzreader_touch")
local _ = require("gettext")
local T = require("ffi/util").template

local Browse = { ROW = 58 }

local function S(px) return Device.screen:scaleBySize(px) end
local function CD() return require("gzreader_cdscreen") end
local BLACK, WHITE, GREY = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_DARK_GRAY

---------------------------------------------------------------- the Browser's menu, stood in for

local Nav = {}
Nav.__index = Nav

function Nav:switchItemTable(title, items, at)
    local depth = #self.item_table_stack
    if depth > self.depth then
        table.insert(self.sels, self.sel or 1) -- a list opened: where we were, for Back
        self.sel = 1
    end
    self.depth = depth
    if title then self.title = title end
    if items then self.item_table = items end
    if tonumber(at) then self.sel = tonumber(at) end
    self.sel = math.max(1, math.min(self.sel or 1, math.max(1, #self.item_table)))
    self.page = math.floor((self.sel - 1) / self.perpage) + 1
    self:updateItems()
end

function Nav:updateItems()
    local screen = self.screen
    if screen and not screen.closed and screen.mode == "shelf" and screen.browse then screen:refresh() end
end

--- (the Browser: the page holding what it just loaded)
function Nav:onGotoPage(page)
    page = math.max(1, tonumber(page) or 1)
    self.sel = math.max(1, math.min(#self.item_table, (page - 1) * self.perpage + 1))
    self.page = page
    self:updateItems()
end

--- Back: the list this one was opened from. → false at the first list.
function Nav:onClose()
    local prev = table.remove(self.item_table_stack)
    if not prev then return false end
    self.item_table = prev
    self.title = prev.title or self.title
    self.sel = table.remove(self.sels) or 1
    self.depth = #self.item_table_stack
    self.page = math.floor((self.sel - 1) / self.perpage) + 1
    self:updateItems()
    return true
end
Browse.Nav = Nav

--- A line's two parts (pure): a book's name and who wrote it (the lists join them with " — "),
--- any other line as it is; and what's said at its right ("on Kindle", a count…).
function Browse.line(item)
    if type(item) ~= "table" then return "", nil, nil end
    local book = type(item.book) == "table" and item.book or nil
    if book then
        local authors = type(book.authors) == "table" and table.concat(book.authors, ", ") or ""
        return tostring(book.title or item.text or "?"), authors ~= "" and authors or nil, item.mandatory
    end
    return tostring(item.text or ""), nil, item.mandatory
end

--- Where the lists are: "Browse" at the first, then the list's name, then "… › the one before › this one" (pure).
function Browse.where(depth, title, before)
    if depth <= 0 then return _("Browse") end
    if depth == 1 then return tostring(title or "") end
    return T("… › %1 › %2", tostring(before or ""), tostring(title or ""))
end

--- The player's own Browser and its stand-in menu, made at the first Browse.
function Browse.ensure(screen)
    if screen.nav then return screen.nav end
    local Browser = require("gzreader_browser")
    local browser = Browser:new(screen.player.plugin)
    browser.section, browser.only = "audiobooks", "audiobooks"
    local nav = setmetatable({ screen = screen, item_table_stack = {}, sels = {}, depth = 0, sel = 1, page = 1, perpage = 6,
        title = _("Audiobooks"), show_parent = screen }, Nav)
    browser.menu = nav
    local ok, items = pcall(browser.rootItems, browser)
    nav.item_table = ok and type(items) == "table" and items or { { text = _("Nothing here yet."), select_enabled = false } }
    if not ok then Log.warn("audiobook: the catalog couldn't be listed:", tostring(items)) end
    screen.nav, screen.browser = nav, browser
    Log.info("audiobook: the catalog opened in the player,", #nav.item_table, "lines")
    return nav
end

--- Browse left (the player closes, or the Shelf is shown again): its Browser asks nothing more.
function Browse.close(screen)
    if screen.browser then screen.browser.closed = true end
end

---------------------------------------------------------------- drawn

local function words(str, size, bold, max_width, color, face)
    return TextWidget:new{ text = str, face = face or Font:getFace(bold and "smalltfont" or "cfont", size), bold = bold,
        max_width = max_width, fgcolor = color }
end

--- The Shelf page while browsing: Back and where you are; the list's lines (a book: its cover when
--- the lists have fetched it, its name, who wrote it; "on Kindle" at the right); the pages; what plays.
function Browse.body(screen, inner, avail, v)
    local nav = Browse.ensure(screen)
    local SZ = screen.SIZE
    local items = nav.item_table
    local depth = #nav.item_table_stack
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local prev = nav.item_table_stack[#nav.item_table_stack]
    local bw = S(Touch.keys() and 110 or 84)
    local serif = (function()
        local ok, f = pcall(Font.getFace, Font, "NotoSerif-Regular.ttf", 24)
        return ok and f or nil
    end)()
    add(HorizontalGroup:new{ align = "center",
        screen:key{ w = bw, icon = "left", label = Touch.keys() and _("Back") or nil, callback = function() Browse.back(screen) end },
        HorizontalSpan:new{ width = S(12) },
        LeftContainer:new{ dimen = Geom:new{ w = inner - bw - S(12), h = S(SZ.key) },
            words(Browse.where(depth, nav.title, prev and prev.title), 24, false, inner - bw - S(12), nil, serif) },
    })
    gap(8)
    local mini = screen.Spot:new{ screen:miniBar(inner, v) }
    screen.live = { key = v.key, left = v.left, right = v.right, spot = mini, make = function(nv) return screen:miniBar(inner, nv) end }
    local hint = Touch.keys() and words(_("▲ ▼ choose  ·  Press opens  ·  ◀ ▶ pages  ·  Back: up a list"), 13, false, inner, GREY) or nil
    local foot = mini:getSize().h + S(8) + (hint and (hint:getSize().h + S(6)) or 0)
    local rh = S(Browse.ROW)
    local rows = math.max(2, math.floor((avail - body:getSize().h - foot - S(SZ.key) - S(18)) / rh))
    body:resetLayout()
    nav.perpage = rows
    local n = #items
    nav.sel = math.max(1, math.min(nav.sel or 1, math.max(1, n)))
    local first, page, pages = CD().pageOf(nav.sel, rows, n)
    nav.page = page
    local rule = math.max(1, S(1))
    local list = VerticalGroup:new{ align = "left" }
    local five_way = Device:hasDPad() and not Device:isTouchDevice()
    local wanted = {}
    local Covers = require("gzreader_covers")
    for i = first, math.min(n, first + rows - 1) do
        local it = items[i]
        local name, by, right = Browse.line(it)
        local sel = five_way and nav.sel == i
        local off = it.select_enabled == false
        local b = sel and S(3) or 0
        local thumb, lead = nil, 0
        local book = type(it.book) == "table" and it.book or nil
        if book and book.id ~= nil then
            local side = rh - S(12)
            lead = side + S(10)
            local ok, img = pcall(function() return Covers.state(book.id, it.cover_kind) == "have" and Covers.image(book.id, it.cover_kind, side, side) or nil end)
            if ok and img then
                thumb = CenterContainer:new{ dimen = Geom:new{ w = side, h = side },
                    require("ui/widget/imagewidget"):new{ image = img:copy(), image_disposable = true } }
            else
                thumb = FrameContainer:new{ width = side, height = side, padding = 0, bordersize = 1, background = Blitbuffer.COLOR_LIGHT_GRAY,
                    HorizontalSpan:new{ width = 0 } }
                wanted[#wanted + 1] = { id = book.id, kind = it.cover_kind }
            end
        end
        local rt = right and right ~= "" and words(tostring(right), 13, false, math.floor(inner * 0.34), GREY) or nil
        local rt_w = rt and (rt:getSize().w + S(12)) or 0
        local text_w = inner - S(20) - lead - rt_w - 2 * b
        local texts = VerticalGroup:new{ align = "left", words(name, 16, book ~= nil or depth == 0, text_w, off and GREY or nil) }
        if by then texts[#texts + 1] = words(by, 13, false, text_w, GREY) end
        local row = HorizontalGroup:new{ align = "center" }
        if thumb then row[#row + 1] = thumb; row[#row + 1] = HorizontalSpan:new{ width = S(10) } end
        row[#row + 1] = LeftContainer:new{ dimen = Geom:new{ w = text_w, h = rh - rule - 2 * b }, texts }
        if rt then
            row[#row + 1] = HorizontalSpan:new{ width = S(12) }
            row[#row + 1] = rt
        end
        local line = CD().Tap:new{ w = inner, h = rh, callback = function() Browse.choose(screen, i) end }
        line[1] = VerticalGroup:new{ align = "left",
            FrameContainer:new{ width = inner, height = rh - rule, padding = 0, padding_left = S(10) - b, bordersize = b, color = BLACK,
                radius = sel and S(8) or 0, background = WHITE,
                LeftContainer:new{ dimen = Geom:new{ w = inner - S(10), h = rh - rule - 2 * b }, row } },
            require("ui/widget/linewidget"):new{ dimen = Geom:new{ w = inner, h = rule }, background = Blitbuffer.gray(0.4) },
        }
        list[#list + 1] = line
    end
    add(list)
    gap(10)
    local kw = S(72)
    add(HorizontalGroup:new{ align = "center",
        screen:key{ w = kw, icon = "left", callback = function() Browse.turn(screen, -1) end },
        CenterContainer:new{ dimen = Geom:new{ w = inner - 2 * kw, h = S(SZ.key) },
            words(pages > 1 and T(_("page %1 of %2"), page, pages) or (n == 1 and _("1 line") or T(_("%1 lines"), n)), 14, false, inner - 2 * kw - S(8), GREY) },
        screen:key{ w = kw, icon = "play", callback = function() Browse.turn(screen, 1) end },
    })
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if hint then add(hint); gap(6) end
    add(mini); gap(8)
    -- the covers this page hasn't got yet: fetched (with Wi-Fi up), then the page drawn again
    if #wanted > 0 then
        local at_items, at_page = items, page
        pcall(Covers.fetch, screen.player.plugin, wanted, function(got)
            if (tonumber(got) or 0) > 0 and not screen.closed and screen.browse and nav.item_table == at_items and nav.page == at_page then
                screen:refresh()
            end
        end)
    end
    return body
end

---------------------------------------------------------------- used

--- A line chosen (a tap, or Press on the one the 5-way is on): its list opens, or its audiobook.
function Browse.choose(screen, i)
    local nav = Browse.ensure(screen)
    local it = nav.item_table[i or nav.sel]
    if type(it) ~= "table" or it.select_enabled == false then return true end
    nav.sel = i or nav.sel
    if it.callback then
        local ok, err = pcall(it.callback)
        if not ok then Log.warn("audiobook: a line of the catalog failed:", tostring(err)) end
    end
    return true
end

--- ▲ ▼: the line before or after.
function Browse.step(screen, d)
    local nav = Browse.ensure(screen)
    nav.sel = math.max(1, math.min(math.max(1, #nav.item_table), (nav.sel or 1) + d))
    screen:refresh()
    return true
end

--- ◀ ▶ (and the keys under the list): a page back or on.
function Browse.turn(screen, d)
    local nav = Browse.ensure(screen)
    local n = math.max(1, #nav.item_table)
    local first = CD().pageOf(nav.sel or 1, nav.perpage, n)
    nav.sel = math.max(1, math.min(n, first + d * nav.perpage))
    screen:refresh()
    return true
end

--- Back: up a list; at the first, the Shelf's own page again.
function Browse.back(screen)
    local nav = Browse.ensure(screen)
    if nav:onClose() then return true end
    screen.browse = false
    screen:refresh()
    return true
end

return Browse
