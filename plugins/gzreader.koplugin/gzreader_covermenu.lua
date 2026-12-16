--[[--
Covers in the Grimmory tab: book lists drawn like Downloads, following the
same Display choice (Menu → Display): List with details (cover, title,
author, format and progress), Tiles (a 3 x 3 grid of covers) or Simple list
(KOReader's text list, no covers).

Applied to the browser's Menu by replacing its updateItems for book lists
(lists whose entries carry .book). Other lists (the root, libraries,
authors…) stay KOReader's text list. Covers come from gzreader_covers.lua:
what's missing on the page is fetched in the background and the page is
redrawn when it arrives.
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
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local TopContainer = require("ui/widget/container/topcontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local UnderlineContainer = require("ui/widget/container/underlinecontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Covers = require("gzreader_covers")

local Screen = Device.screen

local CoverMenu = {
    LIST_PER_PAGE = 6,
    COLS = 3,
    ROWS = 3,
}

function CoverMenu.mode()
    -- (the Library has its own choice of Covers or List: gzreader_library.lua)
    local okl, Lib = pcall(require, "gzreader_library")
    if okl and Lib.enabled() then return Lib.view() end
    local ok, HM = pcall(require, "gzreader_homemenu")
    local mode = ok and HM.displayMode() or "list_image_meta"
    return mode == "bookshelf" and "mosaic_image" or mode -- (no shelves here yet: tiles)
end

local function coverOf(entry)
    local book = entry and entry.book
    if type(book) ~= "table" or not book.id then return nil end
    return book.id, entry.cover_kind
end

--- The picture of a line that isn't a book (gzreader_browser.lua puts one on authors, series and
--- magazines): its id and kind for gzreader_covers.lua, or nil when it has none to fetch.
local function pictureOf(entry)
    local pic = type(entry) == "table" and entry.book == nil and entry.gz_picture
    if type(pic) ~= "table" or pic.id == nil then return nil end
    return pic.id, pic.kind
end
CoverMenu.pictureOf = pictureOf

function CoverMenu.hasBooks(items)
    for _i, e in ipairs(items or {}) do
        if coverOf(e) then return true end
    end
    return false
end

---------------------------------------------------------------- one item

local Item = InputContainer:extend{
    entry = nil,
    menu = nil,
    dimen = nil,
    shortcut = nil,
    shortcut_style = "square",
    mosaic = false,
}

local function placeholder(w, h, text)
    return FrameContainer:new{
        width = w, height = h, padding = 0, margin = 0,
        bordersize = Size.border.thin, color = Blitbuffer.COLOR_DARK_GRAY,
        background = Blitbuffer.COLOR_LIGHT_GRAY,
        CenterContainer:new{
            dimen = Geom:new{ w = w - 2 * Size.border.thin, h = h - 2 * Size.border.thin },
            text and TextBoxWidget:new{
                text = text, face = Font:getFace("cfont", 11), width = w - Screen:scaleBySize(8),
                alignment = "center", height = h - Screen:scaleBySize(8), height_adjust = true,
                height_overflow_show_ellipsis = true,
            } or VerticalSpan:new{ width = 0 },
        },
    }
end

local function coverWidget(entry, w, h)
    local id, kind = coverOf(entry)
    local bb = id and Covers.image(id, kind, w, h)
    if bb then
        return CenterContainer:new{
            dimen = Geom:new{ w = w, h = h },
            FrameContainer:new{
                padding = 0, margin = 0, bordersize = Size.border.thin,
                ImageWidget:new{ image = bb, image_disposable = false },
            },
        }
    end
    local title = entry.book and entry.book.title or entry.text
    return placeholder(w, h, title)
end

--- The picture of an author, a series or a magazine, fitted to w x h: the photo or cover once it's
--- here; else a grey card with the author's initials, or the name.
local function pictureWidget(entry, w, h)
    local id, kind = pictureOf(entry)
    local bb = id and Covers.image(id, kind, w, h)
    if bb then
        return CenterContainer:new{
            dimen = Geom:new{ w = w, h = h },
            FrameContainer:new{ padding = 0, margin = 0, bordersize = Size.border.thin, ImageWidget:new{ image = bb, image_disposable = false } },
        }
    end
    local pic = entry.gz_picture or {}
    if pic.kind == "author" then
        local side = math.min(w, h)
        return CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, FrameContainer:new{
            width = side, height = side, padding = 0, margin = 0, radius = math.floor(side / 2),
            bordersize = Size.border.thin, color = Blitbuffer.COLOR_DARK_GRAY, background = Blitbuffer.COLOR_LIGHT_GRAY,
            CenterContainer:new{ dimen = Geom:new{ w = side - 2 * Size.border.thin, h = side - 2 * Size.border.thin },
                TextWidget:new{ text = require("gzreader_library").initials(entry.gz_name or entry.text), face = Font:getFace("cfont", math.max(10, math.floor(side / Screen:scaleBySize(3.2)))),
                    bold = true, fgcolor = Blitbuffer.COLOR_DARK_GRAY } },
        } }
    end
    return placeholder(w, h, entry.gz_name or entry.text)
end

--- Something small drawn by hand (the Library's device mark, a track, the Covers / List key's pictures).
local Paint = require("ui/widget/widget"):extend{ w = 0, h = 0, paint = nil }
function Paint:getSize() return Geom:new{ w = self.w, h = self.h } end
function Paint:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    self.paint(bb, x, y, self.w, self.h)
end

local function S(px) return Screen:scaleBySize(px) end

--- A book of the Library (gzreader_library.lua): its cover, a track for how far you are, its name,
--- then "4% · Oct 25" or "Read · Oct 2026" (or who wrote it) and a small device when it's here.
local function libraryCell(entry, w, h, plugin)
    local Lib = require("gzreader_library")
    local book = entry.book or {}
    local pad = S(6)
    local name_h, cap_h, track_h = S(22), S(19), S(4)
    local cw, ch = w - 2 * pad, h - name_h - cap_h - track_h - 3 * pad
    local cover = coverOf(entry) and coverWidget(entry, cw, ch) or placeholder(cw, ch, book.title or entry.text)
    local path = book.gz_path or (book.id and plugin and plugin.localPathFor and plugin:localPathFor(book.id)) or nil
    local queued = not path and book.id and require("gzreader_download").isQueued(book.id)
    local cap = Lib.caption(book, Lib.stateOf(book, path and Lib.localState(path) or nil), os.time())
    local share = cap.share
    local track = Paint:new{ w = cw, h = track_h, paint = function(bb, x, y, tw, th)
        if not share then return end
        -- (a colour screen: how far in the accent, a finished book's whole line in the "here" green)
        local Tint = require("gzreader_tint")
        bb:paintRect(x, y, tw, th, Blitbuffer.gray(0.2))
        Tint.box(bb, x, y, math.max(th, math.floor(tw * share)), th, share >= 0.995 and Tint.named("here") or Tint.accent(), Blitbuffer.COLOR_BLACK)
    end }
    local mark_w = (path or queued) and S(16) or 0
    local line = HorizontalGroup:new{ align = "center" }
    local used = 0
    if cap.bold then
        local t = TextWidget:new{ text = cap.bold, face = Font:getFace("cfont", 12), bold = true, max_width = cw - mark_w }
        line[#line + 1] = t
        used = t:getSize().w
    end
    if cap.rest and cw - mark_w - used > S(30) then
        local t = TextWidget:new{ text = (cap.bold and " \u{00B7} " or "") .. cap.rest, face = Font:getFace("cfont", 12),
            fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = cw - mark_w - used }
        line[#line + 1] = t
        used = used + t:getSize().w
    end
    if mark_w > 0 then
        line[#line + 1] = HorizontalSpan:new{ width = math.max(0, cw - used - mark_w) }
        line[#line + 1] = Paint:new{ w = mark_w, h = cap_h, paint = function(bb, x, y, mw, mh)
            -- a small device (on this Kindle), or an arrow down (waiting to come)
            local dw, dh = S(9), S(13)
            local dx, dy = x + mw - dw, y + math.floor((mh - dh) / 2)
            if queued then
                bb:paintRect(dx + math.floor(dw / 2) - 1, dy, 2, dh - S(4), Blitbuffer.COLOR_BLACK)
                for i = 0, S(4) do bb:paintRect(dx + math.floor(dw / 2) - i, dy + dh - S(4) - i + S(4) - 1, 2 * i + 1, 1, Blitbuffer.COLOR_BLACK) end
            else
                local here = require("gzreader_tint").named("here")
                if here then
                    -- (a colour screen: the little device filled green, its key white)
                    require("gzreader_tint").box(bb, dx, dy, dw, dh, here, nil, S(2))
                    bb:paintRect(dx + S(3), dy + dh - S(4), dw - 2 * S(3), math.max(1, S(1)), Blitbuffer.COLOR_WHITE)
                else
                    bb:paintBorder(dx, dy, dw, dh, math.max(1, S(1.5)), Blitbuffer.COLOR_BLACK, S(2))
                    bb:paintRect(dx + S(3), dy + dh - S(4), dw - 2 * S(3), math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
                end
            end
        end }
    end
    return VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = pad },
        cover,
        track,
        VerticalSpan:new{ width = pad - S(2) },
        LeftContainer:new{ dimen = Geom:new{ w = cw, h = name_h },
            TextWidget:new{ text = book.title or entry.text or "", face = Font:getFace("cfont", 14), bold = true, max_width = cw } },
        LeftContainer:new{ dimen = Geom:new{ w = cw, h = cap_h }, line },
    }
end
CoverMenu.libraryCell = libraryCell

function Item:init()
    self.ges_events = {
        TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    local w, h = self.dimen.w, self.dimen.h
    local pad = Screen:scaleBySize(6)
    local sc_side = Screen:scaleBySize(26)
    local shortcut = self.shortcut and self.menu:getItemShortCutIcon(
        Geom:new{ w = sc_side, h = sc_side }, self.shortcut, self.shortcut_style)
    local entry = self.entry
    local content
    if self.mosaic and self.library and type(entry.book) == "table" then
        content = OverlapGroup:new{
            dimen = Geom:new{ w = w, h = h - Size.line.thick },
            CenterContainer:new{ dimen = Geom:new{ w = w, h = h - Size.line.thick }, libraryCell(entry, w, h - Size.line.thick, self.plugin) },
        }
        if shortcut then
            table.insert(content, LeftContainer:new{
                dimen = Geom:new{ w = sc_side + pad, h = sc_side + pad },
                HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, shortcut },
            })
        end
    elseif self.mosaic and not coverOf(entry) and not entry.gz_picture then
        -- a line that isn't a book (Search…, Load more…): a framed label
        -- where a cover would be, cover-sized
        local title_h = Screen:scaleBySize(20)
        local fh = h - title_h - 3 * pad
        local fw = math.min(w - 2 * pad, math.floor(fh * 0.714))
        content = CenterContainer:new{
            dimen = Geom:new{ w = w, h = h - Size.line.thick },
            VerticalGroup:new{ align = "center", FrameContainer:new{
                width = fw, height = fh, padding = 0, margin = 0,
                bordersize = Size.border.thin, color = Blitbuffer.COLOR_DARK_GRAY,
                CenterContainer:new{
                    dimen = Geom:new{ w = fw - 2 * Size.border.thin, h = fh - 2 * Size.border.thin },
                    TextBoxWidget:new{
                        text = entry.text or "", face = Font:getFace("cfont", 16), bold = true,
                        width = fw - 2 * pad, alignment = "center",
                        fgcolor = entry.select_enabled == false and Blitbuffer.COLOR_DARK_GRAY or nil,
                    },
                },
            }, VerticalSpan:new{ width = title_h + pad } },
        }
        if shortcut then
            content = OverlapGroup:new{
                dimen = Geom:new{ w = w, h = h - Size.line.thick },
                content,
                LeftContainer:new{
                    dimen = Geom:new{ w = sc_side + pad, h = sc_side + pad },
                    HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, shortcut },
                },
            }
        end
    elseif self.mosaic then
        local title_h = Screen:scaleBySize(20)
        local cw, ch = w - 2 * pad, h - title_h - 3 * pad
        local cover = coverOf(entry) and coverWidget(entry, cw, ch) or (entry.gz_picture and pictureWidget(entry, cw, ch)) or placeholder(cw, ch, entry.text)
        local title = entry.book and (entry.book.title or entry.text) or entry.gz_name or entry.text or ""
        local stack = VerticalGroup:new{
            align = "center",
            VerticalSpan:new{ width = pad },
            cover,
            VerticalSpan:new{ width = pad },
            TextWidget:new{ text = title, face = Font:getFace("cfont", 13), max_width = w - 2 * pad },
        }
        content = OverlapGroup:new{
            dimen = Geom:new{ w = w, h = h - Size.line.thick },
            CenterContainer:new{ dimen = Geom:new{ w = w, h = h - Size.line.thick }, stack },
        }
        if shortcut then
            table.insert(content, LeftContainer:new{
                dimen = Geom:new{ w = sc_side + pad, h = sc_side + pad },
                HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, shortcut },
            })
        end
    else
        local cover_h = h - 2 * pad
        local cover_w = math.floor(cover_h * 0.71)
        local row = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = Size.padding.fullscreen } }
        if shortcut then
            table.insert(row, shortcut)
            table.insert(row, HorizontalSpan:new{ width = Size.span.horizontal_default })
        end
        -- (an author, a series, a magazine: its picture where a book's cover would be)
        local has_cover = coverOf(entry) ~= nil or (entry.book == nil and entry.gz_picture ~= nil)
        if has_cover then
            table.insert(row, coverOf(entry) and coverWidget(entry, cover_w, cover_h) or pictureWidget(entry, cover_w, cover_h))
            table.insert(row, HorizontalSpan:new{ width = Screen:scaleBySize(10) })
        end
        local used = Size.padding.fullscreen * 2 + (shortcut and (sc_side + Size.span.horizontal_default) or 0)
            + (has_cover and (cover_w + Screen:scaleBySize(10)) or 0)
        local text_w = w - used
        local texts = VerticalGroup:new{ align = "left" }
        local book = entry.book
        if book then
            local authors = type(book.authors) == "table" and table.concat(book.authors, ", ") or ""
            table.insert(texts, TextBoxWidget:new{
                text = entry.gz_title or book.title or entry.text, face = Font:getFace("cfont", 19), bold = true,
                width = text_w, height = Screen:scaleBySize(50), height_adjust = true,
                height_overflow_show_ellipsis = true,
            })
            if authors ~= "" then
                table.insert(texts, TextWidget:new{ text = authors, face = Font:getFace("cfont", 16), max_width = text_w })
            end
            if entry.mandatory and entry.mandatory ~= "" then
                table.insert(texts, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(texts, TextWidget:new{ text = entry.mandatory, face = Font:getFace("cfont", 14),
                    fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = text_w })
            end
        else
            table.insert(texts, TextWidget:new{ text = entry.text or "", face = Font:getFace("cfont", 19), max_width = text_w })
            -- (a group: how many books, or issues, under its name)
            if entry.gz_kind ~= nil and entry.mandatory and entry.mandatory ~= "" then
                table.insert(texts, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(texts, TextWidget:new{ text = entry.mandatory, face = Font:getFace("cfont", 14),
                    fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = text_w })
            end
        end
        table.insert(row, texts)
        content = LeftContainer:new{ dimen = Geom:new{ w = w, h = h - Size.line.thick }, row }
    end
    self._underline_container = UnderlineContainer:new{
        vertical_align = "center",
        dimen = Geom:new{ w = w, h = h },
        linesize = Size.line.thick,
        color = self.mosaic and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_LIGHT_GRAY,
        content,
    }
    self[1] = FrameContainer:new{ bordersize = 0, padding = 0, self._underline_container }
end

function Item:onFocus()
    self._underline_container.color = Blitbuffer.COLOR_BLACK
    return true
end

function Item:onUnfocus()
    self._underline_container.color = self.mosaic and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_LIGHT_GRAY
    return true
end

function Item:onTapSelect()
    if not self[1].dimen then return end
    self.menu:onMenuSelect(self.entry)
    return true
end

function Item:onHoldSelect()
    if not self[1].dimen then return end
    self.menu:onMenuHold(self.entry)
    return true
end

---------------------------------------------------------------- the page

--- A key of the Library's row that the 5-way can be on: a line under it then.
local BarKey = InputContainer:extend{ callback = nil }
function BarKey:init()
    self.under = UnderlineContainer:new{ vertical_align = "center", linesize = Size.line.thick, color = Blitbuffer.COLOR_WHITE, self.inner }
    self[1] = self.under
    self.dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 }
    self.ges_events = { TapKey = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
end
function BarKey:getSize() return self.under:getSize() end
function BarKey:paintTo(bb, x, y)
    local s = self.under:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    self.under:paintTo(bb, x, y)
end
function BarKey:onTapKey()
    if self.callback then self.callback(self.dimen) end
    return true
end
function BarKey:onTapSelect() return self:onTapKey() end
function BarKey:handleEvent(event)
    if event.handler == "onFocus" or event.handler == "onUnfocus" then
        self.under.color = event.handler == "onFocus" and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
        UIManager:setDirty(self.show_parent, function() return "fast", self.dimen end)
        return true
    end
    return InputContainer.handleEvent(self, event)
end

--- The Library's A–Z strip down the right of its list: a tap, or a finger run along it, picks a
--- letter (the one under the finger when it lifts); `current` is drawn black.
local Strip = InputContainer:extend{ w = 0, h = 0, letters = nil, current = nil, callback = nil }
function Strip:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.w, h = self.h }
    local range = function() return self.dimen end
    self.ges_events = {
        TapStrip = { GestureRange:new{ ges = "tap", range = range } },
        PanStrip = { GestureRange:new{ ges = "pan", range = range } },
        PanStripEnd = { GestureRange:new{ ges = "pan_release", range = range } },
        SwipeStrip = { GestureRange:new{ ges = "swipe", range = range } },
        HoldStrip = { GestureRange:new{ ges = "hold_release", range = range } },
    }
end
function Strip:getSize() return Geom:new{ w = self.w, h = self.h } end
--- The letter at a height of the strip (pure): `y` from its top, `h` its height.
function CoverMenu.stripLetter(letters, y, h)
    local n = #letters
    return letters[math.max(1, math.min(n, math.floor(y / math.max(1, h) * n) + 1))]
end
function Strip:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local n = #self.letters
    local cell = self.h / n
    local size = math.max(8, math.min(15, math.floor(cell * 0.62 * 160 / Screen:getDPI() + 0.5)))
    bb:paintRect(x, y, 1, self.h, Blitbuffer.COLOR_LIGHT_GRAY)
    for i, letter in ipairs(self.letters) do
        local on = letter == self.current
        local cy = y + math.floor((i - 1) * cell)
        local ch = math.floor(i * cell) - math.floor((i - 1) * cell)
        if on then require("gzreader_tint").box(bb, x + S(3), cy, self.w - S(6), ch, require("gzreader_tint").accent(), Blitbuffer.COLOR_BLACK, S(4)) end
        local t = TextWidget:new{ text = letter, face = Font:getFace("cfont", size), bold = on,
            fgcolor = on and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK }
        local ts = t:getSize()
        t:paintTo(bb, x + math.floor((self.w - ts.w) / 2), cy + math.floor((ch - ts.h) / 2))
        t:free()
    end
end
function Strip:pick(ges)
    local pos = ges and (ges.end_pos or ges.pos)
    if not pos then return true end
    local letter = CoverMenu.stripLetter(self.letters, pos.y - self.dimen.y, self.dimen.h)
    if letter and self.callback then self.callback(letter) end
    return true
end
function Strip:onTapStrip(_arg, ges) return self:pick(ges) end
function Strip:onPanStrip() return true end -- (held while the finger runs along it: the list doesn't scroll)
function Strip:onPanStripEnd(_arg, ges) return self:pick(ges) end
function Strip:onSwipeStrip(_arg, ges) return self:pick(ges) end
function Strip:onHoldStrip(_arg, ges) return self:pick(ges) end
CoverMenu.Strip = Strip

--- The Library's scroll bar, in the strip's place where the list doesn't run by name (by date,
--- rating…): a track with a thumb for the part on screen; a tap, or a finger run along it, puts the
--- list there (where the finger lifts).
local ScrollBar = InputContainer:extend{ w = 0, h = 0, top = 1, shown = 1, n = 1, across = 1, callback = nil }
function ScrollBar:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.w, h = self.h }
    local range = function() return self.dimen end
    self.ges_events = {
        TapBar = { GestureRange:new{ ges = "tap", range = range } },
        PanBar = { GestureRange:new{ ges = "pan", range = range } },
        PanBarEnd = { GestureRange:new{ ges = "pan_release", range = range } },
        SwipeBar = { GestureRange:new{ ges = "swipe", range = range } },
        HoldBar = { GestureRange:new{ ges = "hold_release", range = range } },
    }
end
function ScrollBar:getSize() return Geom:new{ w = self.w, h = self.h } end
function ScrollBar:room() return S(6), math.max(1, self.h - 2 * S(6)) end -- (the track: a little in from both ends)
function ScrollBar:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local Lib = require("gzreader_library")
    local pad, track = self:room()
    local tw = math.max(2, S(4))
    local cx = x + math.floor((self.w - tw) / 2)
    bb:paintRoundedRect(cx, y + pad, tw, track, Blitbuffer.COLOR_LIGHT_GRAY, math.floor(tw / 2))
    local at, len = Lib.barThumb(self.top, self.shown, self.n, track, S(36), self.across)
    local bw = math.max(tw, S(10))
    require("gzreader_tint").box(bb, x + math.floor((self.w - bw) / 2), y + pad + at, bw, len, require("gzreader_tint").accent(), Blitbuffer.COLOR_BLACK, math.floor(bw / 2))
end
function ScrollBar:pick(ges)
    local pos = ges and (ges.end_pos or ges.pos)
    if not pos then return true end
    local pad, track = self:room()
    local top = require("gzreader_library").barTop(pos.y - self.dimen.y - pad, track, self.n, self.shown, self.across, S(36))
    if self.callback then self.callback(top) end
    return true
end
function ScrollBar:onTapBar(_arg, ges) return self:pick(ges) end
function ScrollBar:onPanBar() return true end -- (held while the finger runs along it)
function ScrollBar:onPanBarEnd(_arg, ges) return self:pick(ges) end
function ScrollBar:onSwipeBar(_arg, ges) return self:pick(ges) end
function ScrollBar:onHoldBar(_arg, ges) return self:pick(ges) end
CoverMenu.ScrollBar = ScrollBar

--- The Library's row over its books: the order, what's shown and Browse as drop-downs; at the
--- right a search key and Covers / List. → the row, and its keys for the 5-way.
function CoverMenu.libraryBar(m, plugin, width)
    local Lib = require("gzreader_library")
    local Browser = require("gzreader_browser")
    local browser = Browser.current
    local h = S(Lib.BAR)
    local labels = Lib.barLabels(m)
    local keys = {}
    local function key(inner, callback)
        local k = BarKey:new{ inner = inner, callback = callback, show_parent = m.show_parent }
        keys[#keys + 1] = k
        return k
    end
    local seg_w, find_w, gap = S(84), S(40), S(14)
    -- (BookOrbit: a key to ask for a book it doesn't have)
    local ask_w = browser and Lib.canRequest(browser) and S(40) or 0
    local room = width - 2 * Size.padding.fullscreen - seg_w - find_w - 4 * gap - (ask_w > 0 and ask_w + gap or 0)
    local each = math.floor(room / 3)
    local function drop(text, rows_of)
        local t = TextWidget:new{ text = text .. " \u{25BE}", face = Font:getFace("cfont", 17), bold = true, max_width = each }
        return key(CenterContainer:new{ dimen = Geom:new{ w = math.min(each, t:getSize().w + S(4)), h = h - Size.line.thick }, t },
            function(at) if browser then Lib.drop(browser, at, rows_of(browser)) end end)
    end
    -- (the same keys over a list Browse opened: its order, what's shown, and Browse, which says
    -- which list it is: gzreader_library.lua's Lib.arrange applies them to it)
    local sort = drop(labels.sort, Lib.sortRows)
    local show = drop(labels.filter, Lib.filterRows)
    local browse = drop(labels.browse, Lib.browseRows)
    -- the request key: a book with a plus on it
    local ask = ask_w > 0 and key(Paint:new{ w = ask_w, h = h - Size.line.thick, paint = function(bb, x, y, pw, ph)
        local bw, bh = S(20), S(26)
        local bx, by = x + math.floor((pw - bw) / 2), y + math.floor((ph - bh) / 2)
        local t = math.max(2, S(2))
        bb:paintBorder(bx, by, bw, bh, t, Blitbuffer.COLOR_BLACK, S(2))
        bb:paintRect(bx + S(4), by, t, bh, Blitbuffer.COLOR_BLACK) -- (its spine)
        local cx, cy, arm = bx + S(4) + math.floor((bw - S(4)) / 2), by + math.floor(bh / 2), S(5)
        local Tint = require("gzreader_tint")
        Tint.box(bb, cx - arm, cy - math.floor(t / 2), 2 * arm + 1, t, Tint.accent(), Blitbuffer.COLOR_BLACK)
        Tint.box(bb, cx - math.floor(t / 2), cy - arm, t, 2 * arm + 1, Tint.accent(), Blitbuffer.COLOR_BLACK)
    end }, function() if browser then Lib.request(browser) end end) or nil
    -- the search key: a ring and its handle
    local find = key(Paint:new{ w = find_w, h = h - Size.line.thick, paint = function(bb, x, y, pw, ph)
        local r = S(8)
        local cx, cy = x + math.floor(pw / 2) - S(2), y + math.floor(ph / 2) - S(2)
        bb:paintCircle(cx, cy, r, Blitbuffer.COLOR_BLACK, math.max(2, S(2)))
        for i = 0, S(6) do bb:paintRect(cx + math.floor(r * 0.7) + i, cy + math.floor(r * 0.7) + i, math.max(2, S(2)), math.max(2, S(2)), Blitbuffer.COLOR_BLACK) end
    end }, function() if browser then browser:promptSearch() end end)
    -- Covers / List: two halves, the one showing black
    local covers = Lib.view() == "mosaic_image"
    local seg = key(Paint:new{ w = seg_w, h = h - Size.line.thick, paint = function(bb, x, y, pw, ph)
        local bh = math.min(ph - S(8), S(34))
        local by = y + math.floor((ph - bh) / 2)
        local half = math.floor(pw / 2)
        bb:paintRoundedRect(x, by, pw, bh, Blitbuffer.COLOR_BLACK, S(8))
        bb:paintRoundedRect(x + S(2), by + S(2), pw - S(4), bh - S(4), Blitbuffer.COLOR_WHITE, S(6))
        local on_x = covers and (x + half) or x
        require("gzreader_tint").box(bb, on_x, by, half, bh, require("gzreader_tint").accent(), Blitbuffer.COLOR_BLACK, S(8))
        local function ink(on) return on and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK end
        -- a list: three lines, a dot before each
        local lx, lc = x + math.floor(half / 2) - S(9), ink(not covers)
        for i = 0, 2 do
            local ly = by + math.floor(bh / 2) - S(6) + i * S(6)
            bb:paintRect(lx, ly, S(2), S(2), lc)
            bb:paintRect(lx + S(5), ly, S(13), S(2), lc)
        end
        -- covers: four squares
        local gx, gc = x + half + math.floor(half / 2) - S(8), ink(covers)
        for i = 0, 3 do
            local sx, sy = gx + (i % 2) * S(9), by + math.floor(bh / 2) - S(8) + math.floor(i / 2) * S(9)
            bb:paintBorder(sx, sy, S(7), S(7), math.max(1, S(1.5)), gc)
        end
    end }, function()
        -- (a tap, or Press with the 5-way on it: the other one)
        if browser then Lib.setView(browser, covers and "list_image_meta" or "mosaic_image") end
    end)
    local left = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = Size.padding.fullscreen } }
    for _i, k in ipairs({ sort or false, show or false, browse }) do
        if k then
            if #left > 1 then left[#left + 1] = HorizontalSpan:new{ width = gap } end
            left[#left + 1] = k
        end
    end
    local spare = width - left:getSize().w - find_w - gap - seg_w - Size.padding.fullscreen - (ask and ask_w + gap or 0)
    local row = HorizontalGroup:new{ align = "center", left, HorizontalSpan:new{ width = math.max(0, spare) } }
    if ask then
        row[#row + 1] = ask
        row[#row + 1] = HorizontalSpan:new{ width = gap }
    end
    for _i, part in ipairs({ find, HorizontalSpan:new{ width = gap }, seg }) do row[#row + 1] = part end
    local LineWidget = require("ui/widget/linewidget")
    return VerticalGroup:new{ align = "left",
        CenterContainer:new{ dimen = Geom:new{ w = width, h = h - Size.line.thick }, LeftContainer:new{ dimen = Geom:new{ w = width, h = h - Size.line.thick }, row } },
        LineWidget:new{ dimen = Geom:new{ w = width, h = Size.line.thick }, background = Blitbuffer.COLOR_BLACK },
    }, keys
end

--- Covers across in the Library: four, three on a narrow screen.
function CoverMenu.libraryCols()
    return require("gzreader_library").cols(Screen:getWidth(), Screen:scaleBySize(1000) / 1000)
end

--- Draw the current page of `m` (a book list) as cover rows or tiles.
--- The foot of a list (‹ Page 1 of 7 ›): there for every list but the Library, which scrolls. Its
--- room is given to the Library's books (after the menu has worked out its sizes).
function CoverMenu.footer(m, show)
    local parts = { m.page_info_left_chev, m.page_info_right_chev, m.page_info_first_chev, m.page_info_last_chev, m.page_info_text, m.page_return_arrow }
    -- (ZenOS draws its own pager in the foot's place, with touch zones for its arrows: neither while
    --  the Library shows)
    local zones = m._zen_page_number_zones
    if show then
        if m._gz_no_footer then
            m._gz_no_footer = nil
            for _i, b in ipairs(parts) do b.enabled = true end -- (the menu shows and greys them itself from here)
            if zones and m._gz_zones_off then pcall(m.registerTouchZones, m, zones) end
            m._gz_zones_off = nil
        end
        return
    end
    if zones and not m._gz_zones_off then
        pcall(m.unRegisterTouchZones, m, zones)
        m._gz_zones_off = true
    end
    if m.page_info and not m._gz_footer_wrapped then
        m._gz_footer_wrapped = true
        local paint = m.page_info.paintTo
        m.page_info.paintTo = function(w, bb, x, y)
            if m._gz_no_footer then return end
            return paint(w, bb, x, y)
        end
    end
    m._gz_no_footer = true
    if m.page_return_arrow and m.page_info_text then
        local h = math.max(m.page_return_arrow:getSize().h, m.page_info_text:getSize().h) + Size.padding.button
        if not m._gz_footer_room or m._gz_footer_room ~= m.available_height then
            m.available_height = m.available_height + h
            m._gz_footer_room = m.available_height
            m.item_dimen.h = math.floor(m.available_height / m.perpage)
        end
    end
end

--- …hidden once the menu has filled it in.
function CoverMenu.hideFooter(m)
    if not m._gz_no_footer then return end
    for _i, b in ipairs({ m.page_info_left_chev, m.page_info_right_chev, m.page_info_first_chev, m.page_info_last_chev, m.page_return_arrow }) do
        if b then
            pcall(b.hide, b)
            b.enabled = false
        end
    end
    if m.page_info_text then
        pcall(m.page_info_text.setText, m.page_info_text, "")
        m.page_info_text.enabled = false
    end
end

--- The Library's books (`rows`: the list's rows or the covers' rows) with the A–Z strip at their
--- right; the letter of the first book showing is the black one.
function CoverMenu.withStrip(m, rows, entries, strip_w, strip_h)
    local Lib = require("gzreader_library")
    -- (over covers, the letter just asked for, until the covers are scrolled)
    if m._gz_letter and m._gz_letter_top == nil then m._gz_letter_top = m._gz_top end
    if not (m._gz_letter and m._gz_letter_top == m._gz_top) then m._gz_letter, m._gz_letter_top = nil, nil end
    local browser = require("gzreader_browser").current
    if Lib.stripKind(Lib.order(), Lib.hasBooks(m.item_table)) == "bar" then
        -- (by date, rating, pages…: a scroll bar, the part on screen its thumb)
        return HorizontalGroup:new{ align = "top",
            TopContainer:new{ dimen = Geom:new{ w = m.item_dimen.w - strip_w, h = strip_h }, rows },
            ScrollBar:new{ w = strip_w, h = strip_h, top = m._gz_top or 1, shown = math.max(1, m.perpage or #entries), n = #m.item_table, across = m._gz_across or 1,
                show_parent = m.show_parent, callback = function(top) if browser then Lib.scrollTo(browser, top) end end },
        }
    end
    local by_series = Lib.order() == "series" and Lib.hasBooks(m.item_table)
    local current
    for _i, e in ipairs(entries) do
        if not current and Lib.nameOf(e, by_series) then current = Lib.letterOf(Lib.nameOf(e, by_series)) end
    end
    if m._gz_letter then current = m._gz_letter end
    return HorizontalGroup:new{ align = "top",
        TopContainer:new{ dimen = Geom:new{ w = m.item_dimen.w - strip_w, h = strip_h }, rows },
        Strip:new{ w = strip_w, h = strip_h, letters = Lib.LETTERS, current = current, show_parent = m.show_parent,
            callback = function(letter) if browser then Lib.jump(browser, letter) end end },
    }
end

function CoverMenu.build(m, plugin, mode, select_number, no_recalculate_dimen)
    local old_dimen = m.dimen and m.dimen:copy()
    m.layout = {}
    m.item_group:clear()
    m.page_info:resetLayout()
    m.return_button:resetLayout()
    m.content_group:resetLayout()
    m:_recalculateDimen(no_recalculate_dimen)
    local per = m.perpage
    local offset = (m.page - 1) * per
    -- the Library scrolls by rows (of books, or of covers): it starts at any row (m._gz_top), not
    -- only at a page's first, and has no page numbers at its foot (their room goes to the books)
    local scrolls = type(m.item_table) == "table" and m.item_table.gz_library == true
    local across = mode == "mosaic_image" and CoverMenu.libraryCols() or 1
    CoverMenu.footer(m, not scrolls)
    if scrolls then
        local Lib = require("gzreader_library")
        if m._gz_top_for ~= m.item_table then
            -- another list (a new order, more books fetched): from the page asked for, or, after
            -- books were fetched by themselves, from the row that was at the top
            m._gz_top_for, m._gz_top = m.item_table, nil
            if m._gz_anchor then
                for i, it in ipairs(m.item_table) do
                    if it == m._gz_anchor then m._gz_top = i; break end
                end
            end
        end
        m._gz_top = Lib.scrollTop(m._gz_top or (offset + 1), 0, #m.item_table, per, across)
        m._gz_across = across
        offset = m._gz_top - 1
        m.page = math.floor(offset / per) + 1
    else
        m._gz_top = nil
    end
    Covers.beginPage()
    local entries = {}
    for i = 1, per do
        local e = m.item_table[offset + i]
        if not e then break end
        e.idx = offset + i
        if offset + i == m.itemnumber then select_number = i end
        entries[#entries + 1] = e
    end
    local function shortcutFor(i)
        if not m.is_enable_shortcut then return nil end
        return m.item_shortcuts[i], (i < 11 or i > 20) and "square" or "grey_square"
    end
    local wanted = {}
    -- the Library: its row of drop-downs over the books, four covers across
    local library = m.item_table.gz_library == true
    local bar_h = 0
    if library then
        local bar, keys = CoverMenu.libraryBar(m, plugin, m.item_dimen.w)
        bar_h = bar:getSize().h
        table.insert(m.item_group, bar)
        table.insert(m.layout, keys)
        if #entries == 0 then
            table.insert(m.item_group, CenterContainer:new{ dimen = Geom:new{ w = m.item_dimen.w, h = math.max(0, m.available_height - bar_h) },
                TextWidget:new{ text = require("gettext")("No books here."), face = Font:getFace("cfont", 18), fgcolor = Blitbuffer.COLOR_DARK_GRAY } })
        end
    end
    if mode == "mosaic_image" then
        local cols = library and CoverMenu.libraryCols() or CoverMenu.COLS
        -- the Library's covers in name order: the A–Z strip down their right side too
        local LibM = library and require("gzreader_library") or nil
        local strip_w = LibM and LibM.hasLetters() and #entries > 0 and S(LibM.STRIP) or 0
        local rows_group = strip_w > 0 and VerticalGroup:new{ align = "left" } or m.item_group
        local cell_w = math.floor((m.item_dimen.w - strip_w) / cols)
        local cell_h = math.floor((m.available_height - bar_h) / CoverMenu.ROWS)
        m._gz_row_h = cell_h
        local row, layout_row
        for i, e in ipairs(entries) do
            if (i - 1) % cols == 0 then
                row = HorizontalGroup:new{ align = "top" }
                layout_row = {}
                table.insert(rows_group, row)
                table.insert(m.layout, layout_row)
            end
            local sc, style = shortcutFor(i)
            local item = Item:new{ entry = e, menu = m, mosaic = true, shortcut = sc, shortcut_style = style, library = library, plugin = plugin,
                dimen = Geom:new{ w = cell_w, h = cell_h }, show_parent = m.show_parent }
            table.insert(row, item)
            table.insert(layout_row, item)
            local id, kind = coverOf(e)
            if not id then id, kind = pictureOf(e) end
            if id then wanted[#wanted + 1] = { id = id, kind = kind } end
        end
        -- (the Library's last row starts at the left, under the others)
        if library and row and #layout_row < cols then
            table.insert(row, HorizontalSpan:new{ width = (cols - #layout_row) * cell_w })
        end
        if strip_w > 0 then
            table.insert(m.item_group, CoverMenu.withStrip(m, rows_group, entries, strip_w, math.max(0, m.available_height - bar_h)))
        end
    else
        -- the Library's list in name order: an A–Z strip down its right side
        local Lib = library and require("gzreader_library") or nil
        local strip_w = Lib and Lib.hasLetters() and #entries > 0 and S(Lib.STRIP) or 0
        local rows_group = strip_w > 0 and VerticalGroup:new{ align = "left" } or m.item_group
        local row_h
        for i, e in ipairs(entries) do
            local sc, style = shortcutFor(i)
            local dimen = m.item_dimen:copy()
            if bar_h > 0 then dimen.h = math.floor((m.available_height - bar_h) / per) end -- (room for the Library's row)
            dimen.w = dimen.w - strip_w
            row_h = dimen.h
            local item = Item:new{ entry = e, menu = m, shortcut = sc, shortcut_style = style,
                dimen = dimen, show_parent = m.show_parent }
            table.insert(rows_group, item)
            table.insert(m.layout, { item })
            local id, kind = coverOf(e)
            if not id then id, kind = pictureOf(e) end
            if id then wanted[#wanted + 1] = { id = id, kind = kind } end
        end
        m._gz_row_h = row_h
        if strip_w > 0 then
            table.insert(m.item_group, CoverMenu.withStrip(m, rows_group, entries, strip_w, math.max(0, m.available_height - bar_h)))
        end
    end
    -- "Load more" come into view: the next books are fetched by themselves, the list staying where it is
    if scrolls and not m._gz_loading then
        for _i, e in ipairs(entries) do
            if e.gz_action == "more" and e.callback then
                m._gz_loading, m._gz_anchor = true, entries[1]
                UIManager:nextTick(function()
                    if m._gz_closed then return end
                    local ok = pcall(e.callback)
                    if not ok then m._gz_loading, m._gz_anchor = nil, nil end
                end)
                break
            end
        end
    end
    m:updatePageInfo(select_number)
    CoverMenu.hideFooter(m)
    m:mergeTitleBarIntoLayout()
    UIManager:setDirty(m.show_parent, function()
        return "ui", old_dimen and old_dimen:combine(m.dimen) or m.dimen
    end)
    -- covers not on the Kindle yet: fetch this page's, then redraw it
    local page, items = m.page, m.item_table
    Covers.fetch(plugin, wanted, function(got)
        if got > 0 and m.page == page and m.item_table == items and not m._gz_closed then
            -- (the Library's row of keys isn't a row of books)
            local rows_before = library and 1 or 0
            local sel = m.selected and m.selected.y > rows_before and m.layout[m.selected.y]
                and ((m.selected.y - 1 - rows_before) * #m.layout[1 + rows_before] + m.selected.x) or nil
            m.itemnumber = sel and (offset + sel) or nil
            m:updateItems()
        end
    end)
end

CoverMenu.open_menus = setmetatable({}, { __mode = "k" })

--- Redraw open Grimmory tab lists (after Menu → Display changed the view).
function CoverMenu.refresh()
    for m in pairs(CoverMenu.open_menus) do
        if not m._gz_closed then pcall(m.updateItems, m) end
    end
end

--- Take over `menu`'s drawing for book lists.
function CoverMenu.apply(menu, plugin)
    if menu._gz_covermenu then return end
    menu._gz_covermenu = true
    CoverMenu.open_menus[menu] = true
    local orig_update = menu.updateItems
    menu.updateItems = function(m, select_number, no_recalculate_dimen)
        local mode = CoverMenu.mode()
        local library = type(m.item_table) == "table" and m.item_table.gz_library == true
        if (mode == "list_image_meta" or mode == "mosaic_image") and (library or CoverMenu.hasBooks(m.item_table)) then
            local per = mode == "mosaic_image" and (library and CoverMenu.libraryCols() or CoverMenu.COLS) * CoverMenu.ROWS or CoverMenu.LIST_PER_PAGE
            if m.items_per_page ~= per then
                m.items_per_page = per
                no_recalculate_dimen = false
            end
            return CoverMenu.build(m, plugin, mode, select_number, no_recalculate_dimen)
        end
        if m.items_per_page then
            m.items_per_page = nil
            no_recalculate_dimen = false
        end
        if m._gz_no_footer then
            CoverMenu.footer(m, true) -- (another list: its foot is back)
            m._gz_footer_room = nil
            no_recalculate_dimen = false
        end
        return orig_update(m, select_number, no_recalculate_dimen)
    end
    -- the Library's list: a page turned starts at that page's first row; after more books were
    -- fetched by themselves it stays on the row it was on
    local orig_goto = menu.onGotoPage
    menu.onGotoPage = function(m, page)
        if (m._gz_top or m._gz_anchor) and type(m.item_table) == "table" and m.item_table.gz_library then
            local anchor = m._gz_anchor
            m._gz_loading, m._gz_anchor = nil, nil
            local top = ((tonumber(page) or 1) - 1) * (m.perpage or 1) + 1
            if anchor then
                for i, it in ipairs(m.item_table) do
                    if it == anchor then top = i; break end
                end
            end
            m._gz_top = top
        end
        return orig_goto(m, page)
    end
    -- …and a swipe up or down scrolls it by as many rows as the finger went (a swipe left or right
    -- still turns a page)
    local orig_swipe = menu.onSwipe
    menu.onSwipe = function(m, arg, ges)
        local dir = ges and ges.direction
        if m._gz_top and (dir == "north" or dir == "south") and type(m.item_table) == "table" and m.item_table.gz_library
            and not require("gzreader_library").fromTop(ges, Screen:getHeight()) then
            local Lib = require("gzreader_library")
            local across = m._gz_across or 1
            local rows = Lib.rowsOf(ges.distance, m._gz_row_h or 1) * (dir == "north" and 1 or -1)
            local top = Lib.scrollTop(m._gz_top, rows * across, #m.item_table, m.perpage or 1, across)
            if top ~= m._gz_top then
                m._gz_top = top
                m.page = math.floor((top - 1) / (m.perpage or 1)) + 1
                m:updateItems(1, true)
            end
            return true
        end
        return orig_swipe(m, arg, ges)
    end
    -- (whoever fills the foot in, and whenever: the Library's stays empty)
    local orig_info = menu.updatePageInfo
    menu.updatePageInfo = function(m, ...)
        local r = orig_info(m, ...)
        CoverMenu.hideFooter(m)
        return r
    end
    local orig_close = menu.onCloseWidget
    menu.onCloseWidget = function(m, ...)
        m._gz_closed = true
        CoverMenu.open_menus[m] = nil
        Covers.release()
        if orig_close then return orig_close(m, ...) end
    end
end

return CoverMenu
