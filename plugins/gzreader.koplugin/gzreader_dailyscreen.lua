--[[--
The daily paper on the screen (the edition itself: gzreader_daily.lua).

- On Home's bookshelf: a folded newspaper on its side among the books, at
  the start of the first shelf. Picked (a tap, the 5-way) it turns to show
  its front page small (the name, the date, the lead headline), as a book
  shows its cover; a second tap (a press) opens the paper. ZenOS's
  shelf.lua asks for it through __GZ_SHELF_PAPER.
- Optional, off: Home's "Daily paper" widget, a wider folded newspaper with
  the headlines as a row above the books.
- The paper: laid out as a newspaper. The nameplate and the date, the lead
  story across the page, the others in columns (2, or 3 on a wide screen),
  each with its section, headline, source and how it begins; more pages
  behind (swipe, the page keys, or the arrows at the foot). A tap on a story
  (the 5-way: move the frame, press) opens it as text to page through, with
  a QR code of its link for the rest of it on a phone.
- Settings → Home and tabs → Daily paper: on/off, on the bookshelf, as a row, the feeds.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local function Daily() return require("gzreader_daily") end

-- (Home's widget and the shelf's newspaper are registered by main.lua's
-- Grimmory:installDailyPaper, which loads this module only when Home draws them)
local Paper = {
    MAX_HEADLINES = 6,
}

local function info(text, timeout) UIManager:show(InfoMessage:new{ text = text, timeout = timeout }) end

---------------------------------------------------------------- colour

-- On a colour screen each section's heading has its colour, and the
-- nameplate's heavy rule is the paper's red. (Greys everywhere else.)
Paper.TOPIC_COLORS = {
    World = "#c92a2a", Technology = "#1971c2", Science = "#2f9e44",
    Books = "#7048e8", Curiosities = "#e8590c",
    ["Good news"] = "#e8a100",
}
-- (your own sections: one of these, always the same one for a name)
Paper.OTHER_COLORS = { "#0c8599", "#d6336c", "#5c940d", "#9c36b5", "#e67700" }
Paper.MAST_COLOR = "#b02525"

--- A section's colour, "#rrggbb".
function Paper.topicColor(topic)
    topic = tostring(topic or "")
    if Paper.TOPIC_COLORS[topic] then return Paper.TOPIC_COLORS[topic] end
    local n = 0
    for i = 1, #topic do n = (n * 31 + topic:byte(i)) % 1000003 end
    return Paper.OTHER_COLORS[n % #Paper.OTHER_COLORS + 1]
end

--- `hex` as a colour to paint with on a colour screen; nil on a grey one.
function Paper.ink(hex)
    if not require("gzreader_colour").enabled() or type(hex) ~= "string" then return nil end
    local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)$")
    if not r or not Blitbuffer.ColorRGB32 then return nil end
    return Blitbuffer.ColorRGB32(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), 0xFF)
end

---------------------------------------------------------------- words

--- "Tuesday, November 17".
function Paper.dateText(t)
    return (os.date("%A, %B %d", t or os.time()):gsub(" 0(%d)$", " %1"))
end

--- "7:05" (the Kindle's clock).
function Paper.timeText(t)
    return (os.date("%H:%M", t):gsub("^0", ""))
end

--- What the paper says about itself under the headlines / beside Refresh.
function Paper.statusText(plugin, now)
    local D = Daily()
    now = now or os.time()
    local edition = D.load()
    if D.refreshing then return _("fetching today's paper…") end
    if not edition then
        if D.noWifi() then return _("comes with the next sync") end
        if D.last_error then return _("couldn't fetch the paper") end
        return _("comes when Wi-Fi is on")
    end
    if edition.day ~= D.day(now) then
        return T(_("from %1"), Paper.dateText(edition.at))
    end
    local line = T(_("%1 stories · %2"), D.count(edition), Paper.timeText(edition.at))
    if Paper.aiEdition(plugin, edition) then
        line = line .. " · " .. T(_("summaries by %1"), edition.ai == "claude" and "Claude" or _("AI"))
    end
    return line
end

--- Is this edition shown as the AI edition? (Ticked, and it has summaries.)
function Paper.aiEdition(plugin, edition)
    return plugin ~= nil and type(edition) == "table" and (tonumber(edition.summaries) or 0) > 0 and Daily().aiWanted(plugin)
end

--- The AI edition's columns: one article across a 6" page, two on a big one.
function Paper.aiColumns(w, dpi)
    return math.max(1, Paper.columnCount(w, dpi) - 1)
end

--- Said where there's no paper yet.
function Paper.noPaperText()
    if Daily().noWifi() then
        return _("No paper yet. It comes when this Kindle syncs with the computer: plug it in and open the sync page.")
    end
    return _("No paper yet. It's fetched once a day, when Wi-Fi is on.")
end

---------------------------------------------------------------- type

local function face(file, size, fallback)
    local ok, f = pcall(Font.getFace, Font, file, size)
    if ok and f then return f end
    return Font:getFace(fallback or "smallinfofont", size)
end
local function serifBold(size) return face("NotoSerif-Bold.ttf", size, "smallinfofontbold") end
local function serif(size) return face("NotoSerif-Regular.ttf", size, "smallinfofont") end
local function serifItalic(size) return face("NotoSerif-Italic.ttf", size, "smallinfofont") end

--- A widget drawn by a function: paint(bb, x, y).
local function drawn(w, h, paint)
    return {
        dimen = Geom:new{ w = w, h = h },
        getSize = function(self) return self.dimen end,
        handleEvent = function() return false end,
        free = function() end,
        paintTo = function(_self, bb, x, y) paint(bb, x, y) end,
    }
end

--- A story's picture `w` wide: scaled to that width, and cut to `max_h`
--- when it's taller (a little off the top, more off the bottom). nil when
--- the file can't be drawn.
function Paper.pictureWidget(path, w, max_h)
    local ok, bb = pcall(function()
        local RenderImage = require("ui/renderimage")
        local src = RenderImage:renderImageFile(path, false)
        if not src then return nil end
        local sw, sh = src:getWidth(), src:getHeight()
        if sw < 8 or sh < 8 then src:free(); return nil end
        local tw, th = Paper.pictureSize(sw, sh, w)
        return RenderImage:scaleBlitBuffer(src, tw, th, true)
    end)
    if not ok or not bb then return nil end
    local full = bb:getHeight()
    local h = math.min(full, max_h)
    local off = math.floor((full - h) / 3)
    local pic
    pic = drawn(w, h, function(out, x, y)
        if not bb then return end
        out:blitFrom(bb, x, y, 0, off, w, h)
        out:paintBorder(x, y, w, h, 1, Blitbuffer.COLOR_GRAY)
    end)
    pic.free = function()
        if bb then bb:free(); bb = nil end
    end
    -- (the AI edition fits its columns: more of the picture shown, up to all of it)
    pic.full_h = full
    pic.setHeight = function(_self, to)
        h = math.max(1, math.min(full, to))
        off = math.floor((full - h) / 3)
        pic.dimen.h = h
        return h
    end
    return pic
end

--- A story's picture whole, for the opened story: as wide as the column
--- when it's big enough (never more than twice its own size), never taller
--- than `max_h`, its shape kept. Returns the widget (its own size) or nil.
function Paper.pictureWhole(path, max_w, max_h)
    local ok, bb = pcall(function()
        local RenderImage = require("ui/renderimage")
        local src = RenderImage:renderImageFile(path, false)
        if not src then return nil end
        local sw, sh = src:getWidth(), src:getHeight()
        if sw < 8 or sh < 8 then src:free(); return nil end
        local tw, th = Paper.fitSize(sw, sh, max_w, max_h)
        if tw == sw and th == sh then return src end
        return RenderImage:scaleBlitBuffer(src, tw, th, true)
    end)
    if not ok or not bb then return nil end
    local w, h = bb:getWidth(), bb:getHeight()
    local pic = drawn(w, h, function(out, x, y)
        if not bb then return end
        out:blitFrom(bb, x, y, 0, 0, w, h)
        out:paintBorder(x, y, w, h, 1, Blitbuffer.COLOR_GRAY)
    end)
    pic.free = function()
        if bb then bb:free(); bb = nil end
    end
    return pic
end

--- The size a `sw` × `sh` picture is shown at inside max_w × max_h.
function Paper.fitSize(sw, sh, max_w, max_h)
    local scale = math.min(max_w / math.max(1, sw), max_h / math.max(1, sh), 2)
    return math.max(1, math.floor(sw * scale + 0.5)), math.max(1, math.floor(sh * scale + 0.5))
end

--- A `sw` × `sh` picture scaled to `w` wide.
function Paper.pictureSize(sw, sh, w)
    return w, math.max(1, math.floor(sh * w / math.max(1, sw) + 0.5))
end

---------------------------------------------------------------- Home's widget

--- Where things go on Home's folded newspaper, w × h: the sheet (with room
--- for its shadow), and how many headlines fit under the lead in 2 columns.
function Paper.homeLayout(w, h, sizes)
    local shadow, pad = sizes.shadow, sizes.pad
    local sheet_w, sheet_h = w - shadow - sizes.margin * 2, h - shadow - sizes.top
    local inner_w = sheet_w - pad * 2
    local body_h = sheet_h - pad * 2 - sizes.mast_h - sizes.rules_h
    local lead = body_h >= sizes.lead_h
    local rest = body_h - (lead and sizes.lead_h or 0)
    local rows = math.max(0, math.min(3, math.floor(rest / sizes.line_h)))
    return { x = sizes.margin, y = sizes.top, w = sheet_w, h = sheet_h, inner_w = inner_w, lead = lead, rows = rows,
        col_w = math.floor((inner_w - sizes.gutter) / 2) }
end

--- The front page for Home (ZenOS's home/components/registry: build(ctx)):
--- a folded newspaper lying on Home, its name across the top, the lead
--- headline, the next ones in two columns.
function Paper.homeWidget(plugin, ctx)
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end
    local D = Daily()

    local w, h = ctx.width, ctx.height
    local now = os.time()
    local on = D.enabled(plugin)
    local edition = on and D.load() or nil

    local mast = TextWidget:new{ text = _("The Daily Paper"), face = serifBold(14) }
    local small = serifItalic(8)
    local date = TextWidget:new{ text = Paper.dateText(now), face = small, fgcolor = Blitbuffer.COLOR_DARK_GRAY }
    local status = TextWidget:new{ text = on and Paper.statusText(plugin, now) or _("off: Settings → Home and tabs → Daily paper"),
        face = small, fgcolor = Blitbuffer.COLOR_DARK_GRAY }
    local lead_face, line_face = serifBold(11), serif(9)
    local probe_lead = TextWidget:new{ text = "Ag", face = lead_face }
    local probe_line = TextWidget:new{ text = "Ag", face = line_face }
    local sizes = {
        shadow = S(3), pad = S(6), margin = S(2), top = S(2), gutter = S(14),
        mast_h = mast:getSize().h, rules_h = S(7), lead_h = probe_lead:getSize().h + S(2), line_h = probe_line:getSize().h,
    }
    probe_lead:free(); probe_line:free()
    local L = Paper.homeLayout(w, h, sizes)
    -- (keyboard Kindles: the row's letter key is drawn in its top left corner)
    local key_w = (Device:hasKeyboard() and G_reader_settings and G_reader_settings:nilOrTrue("gzreader_tab_key_hints")) and S(24) or 0
    local side_w = math.max(10, math.floor((L.inner_w - mast:getSize().w) / 2) - S(6))
    date:setMaxWidth(side_w - key_w)
    status:setMaxWidth(side_w)

    local texts = {}
    local front = D.front(edition, (L.lead and 1 or 0) + L.rows * 2)
    local lead = L.lead and front[1] and TextWidget:new{ text = front[1].title, face = lead_face, max_width = L.inner_w } or nil
    for i = (lead and 2 or 1), #front do
        texts[#texts + 1] = TextWidget:new{ text = front[i].title, face = line_face, max_width = L.col_w }
    end
    local empty
    if #front == 0 then
        empty = TextWidget:new{ face = serifItalic(10), max_width = L.inner_w, fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            text = not on and _("Turn the daily paper on in Settings.") or D.refreshing and _("Fetching today's paper…")
                or Paper.noPaperText() }
    end

    local sheet = drawn(w, h, function(bb, x, y)
        local sx, sy = x + L.x, y + L.y
        -- the pages under the top one, then the sheet
        bb:paintRect(sx + sizes.shadow, sy + sizes.shadow, L.w, L.h, Blitbuffer.COLOR_GRAY)
        bb:paintRect(sx + 1, sy + 1, L.w, L.h, Blitbuffer.COLOR_DARK_GRAY)
        bb:paintRect(sx, sy, L.w, L.h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(sx, sy, L.w, L.h, 1, Blitbuffer.COLOR_DARK_GRAY)
        local ix, iy = sx + sizes.pad, sy + sizes.pad
        mast:paintTo(bb, ix + math.floor((L.inner_w - mast:getSize().w) / 2), iy)
        local side_y = iy + sizes.mast_h - date:getSize().h - S(2)
        date:paintTo(bb, ix + key_w, side_y)
        status:paintTo(bb, ix + L.inner_w - status:getSize().w, side_y)
        local ry = iy + sizes.mast_h + S(1)
        local mast_ink = Paper.ink(Paper.MAST_COLOR)
        if mast_ink and bb.paintRectRGB32 then bb:paintRectRGB32(ix, ry, L.inner_w, S(2), mast_ink)
        else bb:paintRect(ix, ry, L.inner_w, S(2), Blitbuffer.COLOR_BLACK) end
        bb:paintRect(ix, ry + S(3), L.inner_w, 1, Blitbuffer.COLOR_BLACK)
        local by = iy + sizes.mast_h + sizes.rules_h
        if empty then
            empty:paintTo(bb, ix + math.floor((L.inner_w - empty:getSize().w) / 2), by + S(4))
            return
        end
        if lead then
            lead:paintTo(bb, ix, by)
            by = by + sizes.lead_h
        end
        if #texts > 0 then
            local rows = math.ceil(#texts / 2)
            bb:paintRect(ix + L.col_w + math.floor(sizes.gutter / 2), by + S(1), 1, rows * sizes.line_h - S(2), Blitbuffer.COLOR_GRAY)
            for i, t in ipairs(texts) do
                local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
                t:paintTo(bb, ix + col * (L.col_w + sizes.gutter), by + row * sizes.line_h)
            end
        end
    end)
    sheet.free = function()
        for _i, t in ipairs(texts) do t:free() end
        for _i, t in ipairs({ mast, date, status, lead, empty }) do if t then t:free() end end
    end

    local function open() Paper.show(plugin) end
    local box = InputContainer:new{ dimen = Geom:new{ w = w, h = h } }
    box[1] = sheet
    if Device:isTouchDevice() then
        box.ges_events = { GzDailyTap = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
        box.onGzDailyTap = function() open(); return true end
    end
    if type(ctx.setWidgetActions) == "function" then ctx.setWidgetActions{ activate = open } end

    -- (the row is drawn again when an edition comes; today's is asked for when it's missing)
    Paper.home = { menu = ctx.menu }
    D.listen("home", Paper.redrawHome)
    if on then UIManager:nextTick(function() pcall(D.maybeRefresh, plugin) end) end
    return box
end

---------------------------------------------------------------- on Home's bookshelf

--- Is the newspaper wanted on Home's bookshelf? (On unless unticked.)
function Paper.onShelf(plugin)
    local D = Daily()
    return D.enabled(plugin) and D.store(plugin).shelf ~= false
end

--- The newspaper's size on a shelf whose books stand in `area_h`: a front
--- page a little lower than the books, as wide as a cover at least.
function Paper.shelfSize(area_h, cover_w)
    local h = math.floor(area_h * 0.8)
    return math.max(math.floor(h * 0.7), math.min(cover_w or 0, math.floor(h * 0.8))), h
end

--- How thick the folded newspaper is, on its side: a fat paper, a fifth as
--- thick as the books are tall.
function Paper.spineWidth(area_h)
    return math.max(24, math.floor(area_h * 0.2))
end

--- … and how tall: nearly as tall as the room the books stand in.
function Paper.spineHeight(area_h)
    return math.floor(area_h * 0.93)
end

--- The newspaper standing among Home's books (ZenOS's shelf.lua asks
--- through __GZ_SHELF_PAPER): { spine, spine_w, h, face, face_w, face_h,
--- open } or nil. On its side until it's picked, as the books are: the fold
--- with the name along it. Picked, its front page small: the name, the date,
--- the lead headline, and columns of grey lines.
function Paper.shelfItem(plugin, ctx, area_h, cover_w)
    if not Paper.onShelf(plugin) then return nil end
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end
    local D = Daily()
    local w, h = Paper.shelfSize(area_h, cover_w)
    local pad, pages = S(4), S(3)
    local sheet_w, sheet_h = w - pages, h - pages
    local inner_w = sheet_w - pad * 2
    local now = os.time()
    local edition = D.load()
    local today = edition and edition.day == D.day(now)

    -- the name as big as fits across the sheet
    local mast
    for size = 12, 5, -1 do
        if mast then mast:free() end
        mast = TextWidget:new{ text = _("The Daily Paper"), face = serifBold(size) }
        if mast:getSize().w <= inner_w then break end
    end
    mast:setMaxWidth(inner_w)
    local date = TextWidget:new{ text = (os.date("%a, %b %d", now):gsub(" 0(%d)$", " %1")), face = serifItalic(6),
        max_width = inner_w, fgcolor = Blitbuffer.COLOR_DARK_GRAY }
    local front = D.front(edition, 1)[1]
    local words = front and front.title or D.refreshing and _("Fetching today's paper…") or _("No paper yet")
    if front and not today then words = front.title end
    local lead_face = serifBold(7)
    local lead = TextBoxWidget:new{ text = words, face = lead_face, width = inner_w, alignment = "left" }
    local max_lines = 4
    if lead:getSize().h > lead:getLineHeight() * max_lines then
        local lh = lead:getLineHeight()
        lead:free()
        lead = TextBoxWidget:new{ text = words, face = lead_face, width = inner_w, alignment = "left",
            height = lh * max_lines, height_adjust = true, height_overflow_show_ellipsis = true }
    end

    local shelf_pic -- (made at the first paint; false: none)
    local widget = drawn(w, h, function(bb, x, y)
        -- the pages behind, then the front page
        bb:paintRect(x + pages, y + pages, sheet_w, sheet_h, Blitbuffer.COLOR_GRAY)
        bb:paintRect(x + math.floor(pages / 2), y + math.floor(pages / 2), sheet_w, sheet_h, Blitbuffer.COLOR_LIGHT_GRAY)
        bb:paintBorder(x + math.floor(pages / 2), y + math.floor(pages / 2), sheet_w, sheet_h, 1, Blitbuffer.COLOR_DARK_GRAY)
        bb:paintRect(x, y, sheet_w, sheet_h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(x, y, sheet_w, sheet_h, 1, Blitbuffer.COLOR_BLACK)
        local ix, cy = x + pad, y + pad
        mast:paintTo(bb, ix + math.floor((inner_w - mast:getSize().w) / 2), cy)
        cy = cy + mast:getSize().h
        bb:paintRect(ix, cy, inner_w, math.max(2, S(1)), Blitbuffer.COLOR_BLACK)
        cy = cy + math.max(2, S(1)) + 1
        date:paintTo(bb, ix + math.floor((inner_w - date:getSize().w) / 2), cy)
        cy = cy + date:getSize().h
        bb:paintRect(ix, cy, inner_w, 1, Blitbuffer.COLOR_BLACK)
        cy = cy + S(3)
        lead:paintTo(bb, ix, cy)
        cy = cy + lead:getSize().h + S(3)
        -- the rest of the page: two columns of lines, a picture in the first
        local bottom = y + sheet_h - pad
        local gutter = S(4)
        local col_w = math.floor((inner_w - gutter) / 2)
        local step = math.max(3, S(3))
        if bottom - cy >= step * 3 then
            bb:paintRect(ix + col_w + math.floor(gutter / 2), cy, 1, bottom - cy, Blitbuffer.COLOR_GRAY)
            local pic_h = math.min(math.floor(col_w * 0.7), math.floor((bottom - cy) / 2))
            -- (the lead story's own picture, when it has one)
            if shelf_pic == nil then
                local path = front and D.pictures(plugin) and D.picturePath(front.item)
                shelf_pic = path and Paper.pictureWidget(path, col_w, pic_h) or false
            end
            if shelf_pic then
                pic_h = shelf_pic:getSize().h
                shelf_pic:paintTo(bb, ix, cy)
            else
                bb:paintRect(ix, cy, col_w, pic_h, Blitbuffer.COLOR_LIGHT_GRAY)
                bb:paintBorder(ix, cy, col_w, pic_h, 1, Blitbuffer.COLOR_GRAY)
            end
            local n = 0
            for ly = cy, bottom - 1, step do
                n = n + 1
                if ly >= cy + pic_h + step then bb:paintRect(ix, ly, col_w - (n % 5 == 0 and math.floor(col_w / 3) or 0), 1, Blitbuffer.COLOR_GRAY) end
                bb:paintRect(ix + col_w + gutter, ly, col_w - (n % 4 == 0 and math.floor(col_w / 4) or 0), 1, Blitbuffer.COLOR_GRAY)
            end
        end
    end)
    widget.free = function()
        mast:free(); date:free(); lead:free()
        if shelf_pic then shelf_pic:free(); shelf_pic = nil end
    end
    -- on its side: a folded newspaper standing among the books, nearly as
    -- tall as they are and a good deal thicker than a thin book. Seen from
    -- the fold: the front page wrapped round it (its name up the fold, a
    -- rule, the lead headline, a picture and columns of print), the fold's
    -- curve shaded, and behind it the edges of the sheets, none quite as
    -- tall as the next.
    local spine_w, spine_h = Paper.spineWidth(area_h), Paper.spineHeight(area_h)
    local spine_bb
    local spine = drawn(spine_w, spine_h, function(bb, x, y)
        if not spine_bb then
            -- drawn lying down (spine_h wide, spine_w tall; its left end is the
            -- top, its upper edge the fold), then stood up as the books' spines are
            local L = spine_h
            local lying = Blitbuffer.new(L, spine_w, Blitbuffer.TYPE_BB8)
            lying:fill(Blitbuffer.COLOR_WHITE)
            local px1 = math.max(1, S(1))
            local edges = math.max(5, math.floor(spine_w * 0.2))
            local fold_w = spine_w - edges
            -- the sheets' edges: fine lines of uneven grey, their tops stepped
            for ly = fold_w, spine_w - 1 do
                local n = ly - fold_w
                local top = S(4) + ((n * 37 + 11) % 6) * px1
                lying:paintRect(top, ly, L - top, 1, n % 2 == 0 and Blitbuffer.gray(0.30 + ((n * 13) % 4) * 0.09) or Blitbuffer.gray(0.06))
            end
            lying:paintRect(S(4), spine_w - 1, L - S(4), 1, Blitbuffer.gray(0.6))
            lying:paintRect(S(2), fold_w - 1, L - S(2), 1, Blitbuffer.gray(0.5))
            lying:paintRect(S(2), fold_w - 2, L - S(2), 1, Blitbuffer.gray(0.12))
            -- the fold's curve: darker towards its outer edge, its top corner rounded
            local r = math.max(3, S(5))
            local shades = { 0.75, 0.32, 0.2, 0.12, 0.07, 0.03 }
            for k, g in ipairs(shades) do lying:paintRect(r, k - 1, L - r, 1, Blitbuffer.gray(g)) end
            for k = 0, r - 1 do
                local cut = r - math.floor(math.sqrt(math.max(0, r * r - (r - k) * (r - k))) + 0.5)
                lying:paintRect(0, k, cut, 1, Blitbuffer.COLOR_WHITE)
                lying:paintRect(cut, k, px1, 1, Blitbuffer.gray(0.75))
            end
            lying:paintRect(0, r, 1, fold_w - r, Blitbuffer.gray(0.75)) -- (the folded page's top edge)
            -- the front page, wrapped round the fold. Its band of print:
            local band_y, band_h = #shades + S(1), fold_w - #shades - S(4)
            -- the name, as big as the band lets it be
            local name
            for size = 20, 6, -1 do
                if name then name:free() end
                name = TextWidget:new{ text = _("The Daily Paper"), face = serifBold(size) }
                if name:getSize().h <= band_h and name:getSize().w <= math.floor(L * 0.5) then break end
            end
            local ns = name:getSize()
            local cx = S(9)
            name:paintTo(lying, cx, band_y + math.max(0, math.floor((band_h - ns.h) / 2)))
            name:free()
            cx = cx + ns.w + S(5)
            -- the rules under the name
            lying:paintRect(cx, band_y, math.max(2, S(2)), band_h, Blitbuffer.COLOR_BLACK)
            lying:paintRect(cx + math.max(2, S(2)) + px1, band_y, 1, band_h, Blitbuffer.COLOR_BLACK)
            cx = cx + math.max(2, S(2)) + px1 + S(4)
            -- the lead headline, in two lines when the band takes them
            local room = L - cx - S(6)
            local head_room = math.floor(room * 0.55)
            if head_room > S(40) then
                local hl = TextBoxWidget:new{ text = words, face = serifBold(band_h >= S(40) and 7 or 6), width = head_room, alignment = "left" }
                local lines = math.max(1, math.floor(band_h / hl:getLineHeight()))
                if hl:getSize().h > hl:getLineHeight() * lines then
                    local lh = hl:getLineHeight()
                    hl:free()
                    hl = TextBoxWidget:new{ text = words, face = serifBold(band_h >= S(40) and 7 or 6), width = head_room, alignment = "left",
                        height = lh * lines, height_adjust = true, height_overflow_show_ellipsis = true }
                end
                hl:paintTo(lying, cx, band_y + math.max(0, math.floor((band_h - hl:getSize().h) / 2)))
                hl:free()
                cx = cx + head_room + S(5)
                lying:paintRect(cx - S(3), band_y, 1, band_h, Blitbuffer.gray(0.5))
            end
            -- a picture, then columns of print seen end on
            local pic_len = math.min(math.floor(band_h * 1.2), math.floor((L - cx) * 0.4))
            if pic_len > S(10) then
                lying:paintRect(cx, band_y + px1, pic_len, band_h - 2 * px1, Blitbuffer.gray(0.3))
                lying:paintBorder(cx, band_y + px1, pic_len, band_h - 2 * px1, 1, Blitbuffer.gray(0.6))
                cx = cx + pic_len + S(4)
            end
            local step = math.max(3, S(3))
            local half = math.floor(band_h / 2)
            for lx = cx, L - S(5), step do
                local short = ((lx * 7) % 5 == 0) and math.floor(half / 3) or 0
                lying:paintRect(lx, band_y, 1, half - S(2) - short, Blitbuffer.gray(0.4))
                lying:paintRect(lx, band_y + half + S(1), 1, band_h - half - S(1) - (((lx * 3) % 4 == 0) and math.floor(half / 4) or 0), Blitbuffer.gray(0.4))
            end
            spine_bb = lying:rotatedCopy(270)
            lying:free()
            -- the foot, on the board
            spine_bb:paintRect(0, spine_h - 1, spine_w, 1, Blitbuffer.gray(0.75))
        end
        bb:blitFrom(spine_bb, x, y, 0, 0, spine_w, spine_h)
        Paper.home.spine_at = { x = x, y = y, w = spine_w, h = spine_h }
    end)
    spine.free = function()
        if spine_bb then spine_bb:free(); spine_bb = nil end
    end
    -- (the shelf is drawn again when an edition comes; today's is asked for when it's missing)
    Paper.home = { menu = ctx and ctx.menu, shelf = true }
    D.listen("home", Paper.redrawHome)
    UIManager:nextTick(function() pcall(D.maybeRefresh, plugin) end)
    return { spine = spine, spine_w = spine_w, h = spine_h, face = widget, face_w = w, face_h = h,
        open = function() Paper.show(plugin) end }
end

--- Home's shelf (or the paper's row) again: an edition came, or a try began
--- or ended, while Home is up.
function Paper.redrawHome()
    local home = Paper.home
    if not (home and home.menu and type(home.menu._zen_home_rebuild_rows) == "function") then return end
    local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok_r and ReaderUI.instance then return end
    local ok, done = pcall(home.menu._zen_home_rebuild_rows, { [Daily().ROW_ID] = true, strip = true })
    if ok and done then
        pcall(function()
            local fm = require("apps/filemanager/filemanager").instance
            if fm then UIManager:setDirty(fm, "ui") end
        end)
    else
        pcall(function() require("common/gz_view").redrawHome() end)
    end
end

--- Is the widget ticked in Home's widgets?
function Paper.onHome()
    local ok, on = pcall(function()
        local dcfg = require("config/preset_store").getSettings("home")
        return type(dcfg.rows) == "table" and type(dcfg.rows.enabled) == "table" and dcfg.rows.enabled[Daily().ROW_ID] == true
    end)
    return ok and on == true
end

--- Tick (or untick) the widget in Home's widgets, as Settings → Home →
--- Widgets does. Returns true, or false and "full" (no room on Home: a
--- widget has to go first) or "unavailable".
function Paper.setOnHome(on)
    local ok, res, why = pcall(function()
        local PresetStore = require("config/preset_store")
        local Registry = require("modules/filebrowser/patches/home/components/registry")
        local id = Daily().ROW_ID
        local dcfg = PresetStore.getSettings("home")
        if type(dcfg) ~= "table" or type(dcfg.rows) ~= "table" or type(dcfg.rows.enabled) ~= "table" then return false, "unavailable" end
        if on then
            local comp = Registry.get(id)
            if not comp then return false, "unavailable" end
            if dcfg.rows.enabled[id] ~= true
                    and Registry.totalUnits(dcfg.rows.enabled, dcfg.modules) + Registry.sizeUnits(comp) > Registry.CAPACITY_UNITS then
                return false, "full"
            end
            if dcfg.rows.enabled[id] ~= true then
                -- newly on Home: above the books (Home's bookshelf takes the room
                -- under itself, so it stays last), else at the end
                local order = {}
                for _i, rid in ipairs(type(dcfg.rows.order) == "table" and dcfg.rows.order or {}) do
                    if rid ~= id then order[#order + 1] = rid end
                end
                local at = #order + 1
                for i, rid in ipairs(order) do if rid == "strip" then at = i end end
                table.insert(order, at, id)
                dcfg.rows.order = order
            end
        end
        dcfg.rows.enabled[id] = on and true or false
        PresetStore.saveSettings("home", dcfg)
        return true
    end)
    if not ok then return false, "unavailable" end
    if res then pcall(function() require("common/gz_view").redrawHome() end) end
    return res, why
end

---------------------------------------------------------------- the paper

--- The edition's stories in reading order (its mix: Daily.ordered): { item, topic,
--- kicker = true where the topic changes from the story before }.
function Paper.stories(edition)
    local out, last = {}, nil
    for _i, st in ipairs(Daily().ordered(edition)) do
        out[#out + 1] = { item = st.item, topic = st.topic, kicker = st.topic ~= last }
        last = st.topic
    end
    return out
end

--- The start of a story for the page: one paragraph, at most `max` bytes.
function Paper.excerpt(text, max)
    local s = tostring(text or ""):gsub("%s*\n+%s*", " "):gsub("^%s+", "")
    return require("gzreader_feeds").cut(s, max or 420)
end

--- Columns on a page `width_px` wide at `dpi`: 2 on a 6" Kindle, 3 from
--- about 5.4" of width (the DX, the Scribe).
function Paper.columnCount(width_px, dpi)
    local inches = width_px / math.max(1, dpi or 167)
    return inches >= 5.4 and 3 or 2
end

--- Fill `cols` columns `col_h` tall with stories from `start` (of `n`), top
--- to bottom, left to right. height(i) → a story's block height. Returns
--- the placements { { i, col, y } } and the first story that isn't on the
--- page (n + 1 when all are). A story taller than a column gets one to
--- itself. When a story doesn't fit under the ones above it and a quarter
--- of the column or more would stay empty, it waits for the top of the next
--- column and the stories after it that do fit (3 at most) go there
--- instead: no white holes under a short story.
function Paper.fill(start, n, cols, col_h, gap, height)
    local placed, i, held = {}, start, nil
    for col = 1, cols do
        local y = 0
        if held then
            placed[#placed + 1] = { i = held, col = col, y = 0 }
            y = height(held) + gap
            held = nil
        end
        while i <= n and y < col_h do
            local h = height(i)
            if y > 0 and y + h > col_h then
                if col < cols and (col_h - y) >= col_h * 0.25 then
                    held = i
                    i = i + 1
                    local tried = 0
                    while i <= n and tried < 3 do
                        local h2 = height(i)
                        if y + h2 > col_h then break end
                        placed[#placed + 1] = { i = i, col = col, y = y }
                        y = y + h2 + gap
                        i = i + 1
                        tried = tried + 1
                    end
                end
                break
            end
            placed[#placed + 1] = { i = i, col = col, y = y }
            y = y + h + gap
            i = i + 1
        end
        if i > n and not held then break end
    end
    return placed, i
end

--[[ Fit a column exactly (the AI edition): `blocks` = { { h, grow } } top to
bottom, `h` a story's height and `grow` how much taller its picture can be
made; `gap` the space between two stories. What's left of `col_h` goes to
the pictures first, shared by how much each can grow, then evenly between
the stories. Returns { { y, add } }: where each story starts and how much
taller its picture is; the last story ends at `col_h` when there are two or
more, or a picture took the rest. A column too full already is left as it
is. ]]
function Paper.fit(col_h, gap, blocks)
    local n = #blocks
    local used, room = 0, 0
    for _i, b in ipairs(blocks) do used = used + b.h; room = room + math.max(0, b.grow or 0) end
    local left = col_h - used - gap * math.max(0, n - 1)
    local out = {}
    local adds = {}
    local given = 0
    if left > 0 and room > 0 then
        local share = math.min(left, room)
        for i, b in ipairs(blocks) do
            adds[i] = math.floor(share * math.max(0, b.grow or 0) / room)
            given = given + adds[i]
        end
        -- (the pixels the rounding left, to the first pictures that can still take one)
        local i = 1
        while given < share and i <= n do
            if (blocks[i].grow or 0) > adds[i] then adds[i] = adds[i] + 1; given = given + 1 else i = i + 1 end
        end
    end
    left = math.max(0, left - given)
    local between = n > 1 and math.floor(left / (n - 1)) or 0
    local odd = n > 1 and left - between * (n - 1) or 0
    local y = 0
    for i, b in ipairs(blocks) do
        out[i] = { y = y, add = adds[i] or 0 }
        y = y + b.h + (adds[i] or 0) + gap + between + (i <= odd and 1 or 0)
    end
    return out
end

--- How tall the AI edition's story pictures start (a column `w` wide, a
--- page `page_h` tall) and how tall they may be made to fill a column.
function Paper.aiPicture(w, page_h)
    return math.min(math.floor(w * 0.34), math.floor(page_h * 0.22)), math.min(math.floor(w * 0.8), math.floor(page_h * 0.42))
end

--- Today's calendar events wanted on the front page? (On unless unticked.)
function Paper.calendarOn(plugin)
    return Daily().store(plugin).calendar ~= false
end

--- Today's events from what the Calendar tab last synced (kept on the
--- Kindle: nothing is fetched for this): { { title, when } }, all-day ones
--- first, then by time. `events`: the list to look in (else the kept one).
function Paper.todayEvents(now, events)
    now = now or os.time()
    if not events then
        local ok, cache = pcall(function() return require("gzreader_caldav").loadCache() end)
        events = ok and type(cache) == "table" and cache.events or {}
    end
    local d = os.date("*t", now)
    local from = os.time{ year = d.year, month = d.month, day = d.day, hour = 0 }
    local to = os.time{ year = d.year, month = d.month, day = d.day + 1, hour = 0 }
    local twelve = G_reader_settings and G_reader_settings:isTrue("twelve_hour_clock")
    local out = {}
    for _i, ev in ipairs(type(events) == "table" and events or {}) do
        local start, finish = tonumber(ev.start), tonumber(ev.finish)
        if start and start < to and math.max(finish or start, start + 1) > from then
            local when
            if ev.all_day then
                when = _("All day")
            elseif start < from then
                when = _("Until") .. " " .. Paper.clockText(finish or start, twelve)
            else
                when = Paper.clockText(start, twelve)
            end
            out[#out + 1] = { title = (ev.title and ev.title ~= "") and ev.title or _("(no title)"), when = when,
                all_day = ev.all_day == true, start = start }
        end
    end
    table.sort(out, function(a, b)
        if a.all_day ~= b.all_day then return a.all_day end
        if a.start ~= b.start then return a.start < b.start end
        return a.title < b.title
    end)
    return out
end

--- "9:05", or "9:05 AM" with the 12-hour clock.
function Paper.clockText(t, twelve)
    if twelve then return (os.date("%I:%M %p", t):gsub("^0", "")) end
    return (os.date("%H:%M", t):gsub("^0", ""))
end

--- The diary line for the front page: "All day Birthday  ·  9:00 Dentist  ·  …".
function Paper.diaryText(list, max)
    local parts = {}
    for i, ev in ipairs(list) do
        if i > (max or 8) then
            parts[#parts + 1] = T(_("and %1 more"), #list - (max or 8))
            break
        end
        parts[#parts + 1] = ev.when .. " " .. ev.title
    end
    return table.concat(parts, "   \u{00B7}   ")
end

local PaperPage -- (the page's widget class, made at the first show)

local function pageClass()
    if PaperPage then return PaperPage end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end
    local D = Daily()

    PaperPage = InputContainer:extend{ covers_fullscreen = true, page = 1 }

    function PaperPage:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        -- (in its tab: the space the tab view gives it, between the status row and the tab bar: gzreader_tabs.lua host)
        if self.area then
            self.dimen.w, self.dimen.h = self.area.w, self.area.h
            self.covers_fullscreen = false
        end
        self.starts = { 1 }
        self.keys = Device:hasDPad() and not Device:isTouchDevice()
        self.keyboard = self.keys and Device:hasKeyboard() and true or false
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                GzClose = { { g.Back } },
                GzHome = { { "Home" } },
                GzNextPage = { { g.PgFwd } },
                GzPrevPage = { { g.PgBack } },
                GzUp = { { "Up" }, event = "GzGo", args = "n" },
                GzDown = { { "Down" }, event = "GzGo", args = "s" },
                GzLeft = { { "Left" }, event = "GzGo", args = "w" },
                GzRight = { { "Right" }, event = "GzGo", args = "e" },
                GzPress = { { "Press" } },
            }
            if self.keyboard then
                -- a letter a story (the keys under 1–9, or the numbers), and one for each thing at the foot
                for n, letter in ipairs(Paper.STORY_KEYS) do
                    self.key_events["GzStory" .. n] = { { letter }, { tostring(n) }, event = "GzStory", args = n }
                end
                for letter, what in pairs(Paper.PAGE_KEYS) do
                    self.key_events["GzKey" .. letter] = { { letter }, event = "GzAct", args = what }
                end
            end
            local k = Paper.typeKeys(Device:hasKeyboard())
            self.key_events.GzType = { { k.type } }
            if k.panel then self.key_events.GzPanel = { { k.panel } } end
            -- (in its tab there's nothing to close: Back and Home are the tab view's, as in the other tabs)
            if self.host then self.key_events.GzClose, self.key_events.GzHome = nil, nil end
        end
        if Device:isTouchDevice() then
            local range = function() return self.dimen end
            self.ges_events = {
                GzTap = { GestureRange:new{ ges = "tap", range = range } },
                GzSwipe = { GestureRange:new{ ges = "swipe", range = range } },
            }
        end
        self:build()
    end

    function PaperPage:freeWidgets()
        for _i, w in ipairs(self.widgets or {}) do pcall(function() w:free() end) end
        self.widgets = {}
    end

    --- One story's block, `w` wide: its section over the first of each, the
    --- headline, where it's from, and how it begins.
    --- A story's block. `lead`: across the front page. `feature` (the AI
    --- edition): a bigger headline, its picture whenever it has one, and its
    --- summary whole instead of how the story begins.
    function PaperPage:block(story, w, lead, feature)
        local parts, h = {}, 0
        local function add(widget, gap)
            self.widgets[#self.widgets + 1] = widget
            parts[#parts + 1] = { widget = widget, y = h }
            h = h + widget:getSize().h + (gap or 0)
        end
        -- (the front page's type: Paper.frontFont)
        local ff = Paper.frontFont(self.plugin)
        local function fz(n) return math.max(5, math.floor(n * ff.scale + 0.5)) end
        local head_face = face(ff.face.bold, fz(lead and 17 or feature and 15 or 12), "smallinfofontbold")
        local body_face = face(ff.face.regular, fz(feature and 11 or 10), "smallinfofont")
        if story.kicker then
            add(TextWidget:new{ text = D.topicLabel(story.topic):upper(), face = Font:getFace("smallinfofontbold", fz(8)), max_width = w,
                fgcolor = Paper.ink(Paper.topicColor(story.topic)) }, S(1))
        end
        local head = TextBoxWidget:new{ text = story.item.title, face = head_face, width = w, alignment = "left" }
        local max_lines = lead and 3 or 4
        if head:getSize().h > head:getLineHeight() * max_lines then
            local lh = head:getLineHeight()
            head:free()
            head = TextBoxWidget:new{ text = story.item.title, face = head_face, width = w, alignment = "left",
                height = lh * max_lines, height_adjust = true, height_overflow_show_ellipsis = true }
        end
        add(head, S(2))
        local byline_y, byline_h
        if story.item.source and story.item.source ~= "" then
            byline_y = h
            add(TextWidget:new{ text = story.item.source, face = ff.face.id == "serif" and serifItalic(fz(8)) or face(ff.face.regular, fz(8), "smallinfofont"),
                max_width = w - (self.keyboard and S(22) or 0), fgcolor = Blitbuffer.COLOR_DARK_GRAY }, S(2))
            byline_h = parts[#parts].widget:getSize().h
        end
        local pic_path = D.pictures(self.plugin) and (feature or D.pagePicture(story.item)) and D.picturePath(story.item)
        local pic_low, pic_high = Paper.aiPicture(w, self.dimen.h)
        local pic_h = feature and pic_low or math.floor(w * (lead and 0.3 or 0.5))
        local pic = pic_path and Paper.pictureWidget(pic_path, w, pic_h)
        local pic_at
        if pic then add(pic, S(4)); pic_at = #parts end
        local summary = feature and type(story.item.summary) == "string" and story.item.summary ~= "" and story.item.summary or nil
        local text = summary or Paper.excerpt(story.item.text, (lead or feature) and 700 or 420)
        if text ~= "" and text ~= story.item.title then
            local body = TextBoxWidget:new{ text = text, face = body_face, width = w, alignment = "left", justified = true }
            local lines = feature and 12 or ((lead and 4 or 5) - (pic and 2 or 0))
            if body:getSize().h > body:getLineHeight() * lines then
                local lh = body:getLineHeight()
                body:free()
                body = TextBoxWidget:new{ text = text, face = body_face, width = w, alignment = "left", justified = true,
                    height = lh * lines, height_adjust = true, height_overflow_show_ellipsis = true }
            end
            add(body)
        end
        -- (how much taller its picture can be shown, for Paper.fit)
        local grow = 0
        if feature and pic and pic.full_h then grow = math.max(0, math.min(pic.full_h, pic_high) - pic:getSize().h) end
        return { parts = parts, h = h, story = story, byline_y = byline_y, byline_h = byline_h, summary = summary ~= nil,
            pic_at = pic_at, grow = grow }
    end

    --- Make block `b`'s picture `add` taller: what's under it moves down.
    function PaperPage:growPicture(b, add)
        local part = b.pic_at and b.parts[b.pic_at]
        if not part or add <= 0 or not part.widget.setHeight then return end
        local before = part.widget:getSize().h
        local got = part.widget:setHeight(before + add) - before
        for k = b.pic_at + 1, #b.parts do b.parts[k].y = b.parts[k].y + got end
        b.h = b.h + got
    end

    --- Lay the current page out: the nameplate, the stories in columns.
    function PaperPage:build()
        self:freeWidgets()
        local W, H = self.dimen.w, self.dimen.h
        local margin = S(12)
        local inner_w = W - margin * 2
        local edition = D.load()
        local stories = Paper.stories(edition)
        self.n = #stories
        local first = self.page == 1
        local y = S(8)
        self.header = {}
        local function head(widget, x, gap)
            self.widgets[#self.widgets + 1] = widget
            self.header[#self.header + 1] = { widget = widget, x = x, y = y }
            if gap then y = y + widget:getSize().h + gap end
        end
        -- the top left: fetch again (a refresh icon) and Aa (the front page's type)
        local btn = S(40) -- (the same on every page)
        local top_room = btn * 2 + S(8)
        local name = TextWidget:new{ text = _("The Daily Paper"), face = serifBold(26), max_width = inner_w - (top_room + S(10)) * 2 }
        local name_y = y
        head(name, margin + math.floor((inner_w - name:getSize().w) / 2), S(2))
        do
            local IconWidget = require("ui/widget/iconwidget")
            local by = name_y + math.max(0, math.floor((name:getSize().h - btn) / 2))
            -- (ZenOS's plain refresh arrow; KOReader's reload icon if it's missing)
            local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
            local arrow = here .. "/../zenos.koplugin/icons/settings_refresh.svg"
            local fh = io.open(arrow, "r")
            if fh then fh:close() end
            local icon = IconWidget:new{ file = fh and arrow or nil, icon = (not fh) and "cre.render.reload" or nil, width = btn - S(14), height = btn - S(14) }
            local aa = TextWidget:new{ text = "Aa", face = Font:getFace("smallinfofontbold", 12) }
            self.widgets[#self.widgets + 1] = icon
            self.widgets[#self.widgets + 1] = aa
            self.top = {
                fetch = { widget = icon, x = margin, y = by, w = btn, h = btn },
                type = { widget = aa, x = margin + btn + S(8), y = by, w = btn, h = btn },
            }
        end
        self.rules = { { y = y, h = S(3), color = Paper.ink(Paper.MAST_COLOR) }, { y = y + S(5), h = 1 } }
        y = y + S(8)
        if first then
            local line = TextWidget:new{ text = Paper.dateText(edition and edition.at or nil) .. os.date(", %Y", edition and edition.at or nil),
                face = serifItalic(9), max_width = math.floor(inner_w * 0.6) }
            head(line, margin)
            local status = TextWidget:new{ text = Paper.statusText(self.plugin), face = serifItalic(9), max_width = math.floor(inner_w * 0.4) }
            head(status, margin + inner_w - status:getSize().w, S(2))
            self.rules[#self.rules + 1] = { y = y, h = 1 }
            y = y + S(6)
        end
        local pfont = Paper.frontFont(self.plugin)
        local function pz(n) return math.max(5, math.floor(n * pfont.scale + 0.5)) end
        -- the weather box: now and the next days, each with its sky's engraving
        self.weather = nil
        local Wx = require("gzreader_weather")
        if first and edition and Wx.on(self.plugin) then
            -- (bigger type: fewer days, so each day's line still fits)
            local cells = Wx.cells(edition.weather, nil, Paper.weatherDays(pfont.scale))
            if #cells > 0 then
                local label = TextWidget:new{ text = _("WEATHER"), face = Font:getFace("smallinfofontbold", 8) }
                local lw = label:getSize().w + S(10)
                self.widgets[#self.widgets + 1] = label
                local icon = S(44)
                local cell_w = math.floor((inner_w - lw) / #cells)
                local built = {}
                for i, c in ipairs(cells) do
                    local day = TextWidget:new{ text = c.head, face = Font:getFace("smallinfofontbold", pz(9)), max_width = cell_w - icon - S(12) }
                    local line = TextWidget:new{ text = c.line, face = face(pfont.face.regular, pz(10), "smallinfofont"), max_width = cell_w - icon - S(12) }
                    self.widgets[#self.widgets + 1] = day
                    self.widgets[#self.widgets + 1] = line
                    built[i] = { head = day, line = line, kind = c.kind }
                end
                local box_h = math.max(icon, built[1].head:getSize().h + built[1].line:getSize().h) + S(8)
                self.weather = { x = margin, y = y, w = inner_w, h = box_h, label = label, label_w = lw, cells = built, cell_w = cell_w, icon = icon }
                y = y + box_h + S(7)
            end
        end
        -- today's diary: the day's calendar events in a ruled box under the date
        self.diary = nil
        if first and Paper.calendarOn(self.plugin) then
            local list = Paper.todayEvents()
            if #list > 0 then
                local label = TextWidget:new{ text = _("TODAY"), face = Font:getFace("smallinfofontbold", 8) }
                local lw = label:getSize().w + S(10)
                local text = TextBoxWidget:new{ text = Paper.diaryText(list), face = face(pfont.face.regular, pz(10), "smallinfofont"), width = inner_w - lw - S(12), alignment = "left" }
                if text:getSize().h > text:getLineHeight() * 3 then
                    local lh = text:getLineHeight()
                    text:free()
                    text = TextBoxWidget:new{ text = Paper.diaryText(list), face = face(pfont.face.regular, pz(10), "smallinfofont"), width = inner_w - lw - S(12), alignment = "left",
                        height = lh * 3, height_adjust = true, height_overflow_show_ellipsis = true }
                end
                self.widgets[#self.widgets + 1] = label
                self.widgets[#self.widgets + 1] = text
                local box_h = text:getSize().h + S(8)
                self.diary = { x = margin, y = y, w = inner_w, h = box_h, label = label, text = text, label_w = lw }
                y = y + box_h + S(7)
            end
        end
        -- the foot: the page, the arrows
        local foot_face = Font:getFace("smallinfofont", 10)
        local probe = TextWidget:new{ text = "Page", face = foot_face }
        local foot_h = probe:getSize().h + S(10)
        probe:free()
        local foot_y = H - foot_h
        self.foot = { y = foot_y, h = foot_h }
        -- ✕ at the top right, boxed like a story's (touch only; Back closes it on keys)
        self.close = nil
        if Device:isTouchDevice() and not self.host then -- (no close button in its tab)
            local frame = Paper.boxButton("\u{2715}")
            local sz = frame:getSize()
            self.widgets[#self.widgets + 1] = frame
            self.close = { widget = frame, x = W - margin - sz.w, y = self.top.fetch.y + math.floor((self.top.fetch.h - sz.h) / 2), w = sz.w, h = sz.h }
        end

        self.blocks, self.col_rules = {}, {}
        self.message = nil
        local body_h = foot_y - y - S(4)
        if self.n == 0 then
            local msg = TextBoxWidget:new{ width = inner_w, alignment = "center", face = serifItalic(12),
                text = D.refreshing and _("Fetching today's paper…") or D.last_error and D.why(D.last_error)
                    or Paper.noPaperText() }
            self.widgets[#self.widgets + 1] = msg
            self.message = { widget = msg, x = margin, y = y + math.floor(body_h / 3) }
            self.next_start = 1
        else
            local start = self.starts[self.page] or 1
            -- (the AI edition: every story a feature, one after another; no lead across)
            local ai = Paper.aiEdition(self.plugin, edition)
            self.ai = ai
            if first and not ai then
                -- the lead story across the page
                local lead = self:block(stories[1], inner_w, true)
                lead.x, lead.y, lead.w = margin, y, inner_w
                self.blocks[#self.blocks + 1] = lead
                y = y + lead.h + S(6)
                self.rules[#self.rules + 1] = { y = y - S(3), h = 1 }
                start = 2
            end
            local cols = ai and Paper.aiColumns(W, Screen:getDPI()) or Paper.columnCount(W, Screen:getDPI())
            local gutter = S(16)
            local col_w = math.floor((inner_w - gutter * (cols - 1)) / cols)
            local col_h = foot_y - y - S(4)
            local gap = S(9)
            local built = {}
            local placed, nxt = Paper.fill(start, self.n, cols, col_h, gap, function(i)
                built[i] = built[i] or self:block(stories[i], col_w, false, ai)
                return built[i].h
            end)
            if ai then
                -- each column that has stories after it fills its height exactly:
                -- its pictures taller, then the stories spaced evenly (Paper.fit)
                local by_col = {}
                for _i, p in ipairs(placed) do
                    by_col[p.col] = by_col[p.col] or {}
                    table.insert(by_col[p.col], p)
                end
                local last_col = placed[#placed] and placed[#placed].col
                for col, list in pairs(by_col) do
                    if col < last_col or nxt <= self.n then
                        local hs = {}
                        for k, p in ipairs(list) do hs[k] = { h = built[p.i].h, grow = built[p.i].grow } end
                        for k, f in ipairs(Paper.fit(col_h, gap, hs)) do
                            self:growPicture(built[list[k].i], f.add)
                            list[k].y = f.y
                        end
                        for k = 2, #list do
                            local above = list[k - 1]
                            list[k].rule_up = math.floor((list[k].y - (above.y + built[above.i].h)) / 2)
                        end
                    end
                end
            end
            for _i, p in ipairs(placed) do
                local b = built[p.i]
                b.x, b.y, b.w = margin + (p.col - 1) * (col_w + gutter), y + p.y, col_w
                b.clip = math.min(b.h, col_h - p.y)
                b.rule = p.y > 0 -- (a hairline above every story but a column's first)
                b.rule_up = p.rule_up -- (a fitted column: halfway to the story above)
                self.blocks[#self.blocks + 1] = b
            end
            for c = 1, cols - 1 do
                self.col_rules[#self.col_rules + 1] = { x = margin + c * (col_w + gutter) - math.floor(gutter / 2), y = y, h = col_h }
            end
            self.next_start = nxt
            self.starts[self.page + 1] = nxt
        end
        self.has_next = self.next_start <= self.n
        local label = TextWidget:new{ face = foot_face,
            text = (self.page > 1 and "\u{2039}  " or "") .. T(_("Page %1"), self.page) .. (self.has_next and "  \u{203A}" or "") }
        self.widgets[#self.widgets + 1] = label
        self.foot.label = { widget = label, x = margin + inner_w - label:getSize().w, y = foot_y + S(5) }
        -- the stories' letters (a Kindle with a keyboard): a small key beside each byline
        self.badges = {}
        if self.keyboard then
            for i, b in ipairs(self.blocks) do
                local letter = Paper.STORY_KEYS[i]
                if letter and b.byline_y and (not b.clip or b.byline_y + b.byline_h <= b.clip) then
                    local g = TextWidget:new{ text = letter, face = Font:getFace("smallinfofontbold", 8), fgcolor = Blitbuffer.COLOR_WHITE }
                    self.widgets[#self.widgets + 1] = g
                    local side = math.max(g:getSize().w, g:getSize().h) + S(2)
                    self.badges[i] = { widget = g, side = side, x = b.x + b.w - side, y = b.y + b.byline_y + math.floor((b.byline_h - side) / 2) }
                end
            end
        end
        if self.keys then
            -- (after a page turn: the first story going on, the last going back)
            local stops = self:stops()
            local there = false
            for _i, st in ipairs(stops) do if st.id == self.focus then there = true end end
            if not there then
                self.focus = (self.focus == "last" and #self.blocks > 0) and #self.blocks or (#self.blocks > 0 and 1 or "fetch")
            end
        end
    end

    --- Everything the 5-way can stop on, with where it is: { id, x, y, w, h }.
    --- A story's id is its number on the page; the others "diary", "fetch",
    --- "type" (the top left's buttons).
    function PaperPage:stops()
        local out = {}
        local d = self.diary
        if d then out[#out + 1] = { id = "diary", x = d.x, y = d.y, w = d.w, h = d.h } end
        for i, b in ipairs(self.blocks) do
            out[#out + 1] = { id = i, x = b.x - S(4), y = b.y - S(3), w = b.w + S(8), h = math.min(b.h, b.clip or b.h) + S(6) }
        end
        -- (the top left's buttons first: Up from the first story reaches them)
        local t = self.top
        table.insert(out, 1, { id = "type", x = t.type.x, y = t.type.y, w = t.type.w, h = t.type.h })
        table.insert(out, 1, { id = "fetch", x = t.fetch.x, y = t.fetch.y, w = t.fetch.w, h = t.fetch.h })
        return out
    end

    function PaperPage:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        local W, H = self.dimen.w, self.dimen.h
        local margin = S(12)
        bb:paintRect(x, y, W, H, Blitbuffer.COLOR_WHITE)
        for _i, hd in ipairs(self.header) do hd.widget:paintTo(bb, x + hd.x, y + hd.y) end
        for _i, r in ipairs(self.rules) do
            if r.color and bb.paintRectRGB32 then bb:paintRectRGB32(x + margin, y + r.y, W - margin * 2, r.h, r.color)
            else bb:paintRect(x + margin, y + r.y, W - margin * 2, r.h, Blitbuffer.COLOR_BLACK) end
        end
        if self.close then self.close.widget:paintTo(bb, x + self.close.x, y + self.close.y) end
        if self.weather then
            local wx = self.weather
            bb:paintBorder(x + wx.x, y + wx.y, wx.w, wx.h, 1, Blitbuffer.COLOR_BLACK)
            bb:paintRect(x + wx.x + 1, y + wx.y + 1, wx.label_w - 2, wx.h - 2, Blitbuffer.COLOR_WHITE)
            wx.label:paintTo(bb, x + wx.x + S(5), y + wx.y + math.floor((wx.h - wx.label:getSize().h) / 2))
            bb:invertRect(x + wx.x + 1, y + wx.y + 1, wx.label_w - 2, wx.h - 2)
            for i, c in ipairs(wx.cells) do
                local cx = x + wx.x + wx.label_w + (i - 1) * wx.cell_w
                if i > 1 then bb:paintRect(cx, y + wx.y + S(5), 1, wx.h - S(10), Blitbuffer.COLOR_GRAY) end
                require("gzreader_weather").icon(bb, c.kind, cx + S(6), y + wx.y + S(4), wx.icon)
                local tx = cx + S(6) + wx.icon + S(6)
                local th = c.head:getSize().h + c.line:getSize().h
                local ty = y + wx.y + math.floor((wx.h - th) / 2)
                c.head:paintTo(bb, tx, ty)
                c.line:paintTo(bb, tx, ty + c.head:getSize().h)
            end
        end
        if self.diary then
            local dy = self.diary
            bb:paintBorder(x + dy.x, y + dy.y, dy.w, dy.h, 1, Blitbuffer.COLOR_BLACK)
            bb:paintRect(x + dy.x, y + dy.y, dy.label_w, dy.h, Blitbuffer.COLOR_BLACK)
            -- (white on black: the label painted, then its box turned over)
            bb:paintRect(x + dy.x + 1, y + dy.y + 1, dy.label_w - 2, dy.h - 2, Blitbuffer.COLOR_WHITE)
            dy.label:paintTo(bb, x + dy.x + S(5), y + dy.y + math.floor((dy.h - dy.label:getSize().h) / 2))
            bb:invertRect(x + dy.x + 1, y + dy.y + 1, dy.label_w - 2, dy.h - 2)
            dy.text:paintTo(bb, x + dy.x + dy.label_w + S(6), y + dy.y + S(4))
        end
        if self.message then self.message.widget:paintTo(bb, x + self.message.x, y + self.message.y) end
        for _i, r in ipairs(self.col_rules) do bb:paintRect(x + r.x, y + r.y, 1, r.h, Blitbuffer.COLOR_GRAY) end
        for i, b in ipairs(self.blocks) do
            if b.rule then bb:paintRect(x + b.x, y + b.y - (b.rule_up or S(5)), b.w, 1, Blitbuffer.COLOR_GRAY) end
            for _j, part in ipairs(b.parts) do
                if not b.clip or part.y + part.widget:getSize().h <= b.clip then
                    part.widget:paintTo(bb, x + b.x, y + b.y + part.y)
                end
            end
            local k = self.badges[i]
            if k then
                bb:paintRoundedRect(x + k.x, y + k.y, k.side, k.side, Blitbuffer.COLOR_BLACK, S(3))
                k.widget:paintTo(bb, x + k.x + math.floor((k.side - k.widget:getSize().w) / 2), y + k.y + math.floor((k.side - k.widget:getSize().h) / 2))
            end
        end
        local f = self.foot
        bb:paintRect(x + margin, y + f.y, W - margin * 2, 1, Blitbuffer.COLOR_BLACK)
        f.label.widget:paintTo(bb, x + f.label.x, y + f.label.y)
        -- the top left's two buttons: rounded, their icon or letters in the middle
        for _i, b in ipairs({ self.top.fetch, self.top.type }) do
            bb:paintRoundedRect(x + b.x, y + b.y, b.w, b.h, Blitbuffer.COLOR_WHITE, S(6))
            bb:paintBorder(x + b.x, y + b.y, b.w, b.h, math.max(1, S(1)), Blitbuffer.COLOR_DARK_GRAY, S(6))
            local sz = b.widget:getSize()
            b.widget:paintTo(bb, x + b.x + math.floor((b.w - sz.w) / 2), y + b.y + math.floor((b.h - sz.h) / 2))
        end
        if D.refreshing then
            -- (fetching: the refresh button greyed until it's done)
            local b = self.top.fetch
            bb:lightenRect(x + b.x + 1, y + b.y + 1, b.w - 2, b.h - 2, 0.6)
        end
        -- the 5-way's frame
        if self.keys then
            for _i, st in ipairs(self:stops()) do
                if st.id == self.focus then bb:paintBorder(x + st.x, y + st.y, st.w, st.h, S(2), Blitbuffer.COLOR_BLACK) end
            end
        end
    end

    function PaperPage:redraw(full)
        UIManager:setDirty(self.host or self, function() return full and "partial" or "ui", self.dimen end)
    end

    function PaperPage:turn(by)
        local to = self.page + by
        if to < 1 or (by > 0 and not self.has_next) then return true end
        self.page = to
        self.focus = self.keys and (by > 0 and 1 or "last") or nil
        self.came = nil
        self:build()
        self:redraw(true)
        return true
    end

    --- The edition changed (a new one came, a try began or ended): from page 1.
    function PaperPage:reload()
        self.page, self.starts = 1, { 1 }
        self:build()
        self:redraw(true)
    end

    function PaperPage:open(i)
        local b = self.blocks[i]
        if b then return Paper.article(self.plugin, b.story.item) end
        return self:act(i)
    end

    --- Do one of the page's own things: "fetch", "type", "diary".
    function PaperPage:act(what)
        if what == "fetch" then Paper.refresh(self.plugin, self); return true end
        if what == "type" then Paper.typeDialog(self.plugin); return true end
        if what == "diary" then
            if not self.diary then return true end
            -- (the Calendar tab, for the day's events in full)
            UIManager:close(self.host or self)
            UIManager:nextTick(function() pcall(function() require("gzreader_calendar").show(self.plugin) end) end)
            return true
        end
        return false
    end

    function PaperPage:onGzType() Paper.typeDialog(self.plugin); return true end
    function PaperPage:onGzPanel() return Paper.openPanel(self.plugin, "Menu") end
    function PaperPage:onGzNextPage() return self:turn(1) end
    function PaperPage:onGzPrevPage() return self:turn(-1) end
    function PaperPage:onGzClose()
        if self.host then return false end
        UIManager:close(self)
        return true
    end
    -- (the Home key: out of the paper, and anything opened from it, to Home)
    function PaperPage:onGzHome() return require("gzreader_tabs").goHome(self.host or self) end
    function PaperPage:onGzPress() self:open(self.focus or 0); return true end
    function PaperPage:onGzAct(what) return self:act(what) end
    --- A story's letter (a Kindle with a keyboard): open it.
    function PaperPage:onGzStory(n)
        if self.blocks[n] then self:open(n) end
        return true
    end
    --- The 5-way: to whatever lies that way ("n", "e", "s", "w"); with nothing
    --- further that way, the next page (right, down) or the one before (left, up).
    function PaperPage:onGzGo(side)
        local on = side == "e" or side == "s"
        if not self.keys then return self:turn(on and 1 or -1) end
        local to = Paper.step(self:stops(), self.focus, side, self.came)
        if to then
            self.came = { from = self.focus, to = to, side = side }
            self.focus = to
            self:redraw()
        elseif on then
            if self.has_next then self:turn(1) end
        elseif self.page > 1 then
            self:turn(-1)
        end
        return true
    end

    --- What's at a point of the page: "close", "fetch", "next", "prev", or a story's number.
    function PaperPage:at(px, py)
        local W = self.dimen.w
        local c = self.close
        if c and px >= c.x - S(6) and py >= c.y - S(6) and py < c.y + c.h + S(6) then return "close" end
        for _i, id in ipairs({ "fetch", "type" }) do
            local b = self.top[id]
            if px >= b.x - S(4) and px < b.x + b.w + S(4) and py >= b.y - S(6) and py < b.y + b.h + S(6) then return id end
        end
        if py >= self.foot.y then
            if px >= W * 0.75 then return "next" end
            if px >= W * 0.5 then return "prev" end
            return nil
        end
        local dy = self.diary
        if dy and px >= dy.x and px < dy.x + dy.w and py >= dy.y and py < dy.y + dy.h then return "diary" end
        for i, b in ipairs(self.blocks) do
            if px >= b.x and px < b.x + b.w and py >= b.y and py < b.y + math.min(b.h, b.clip or b.h) then return i end
        end
    end

    function PaperPage:onGzTap(_arg, ges)
        local what = self:at(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onGzClose() end
        if what == "next" then return self:turn(1) end
        if what == "prev" then return self:turn(-1) end
        if what then self:open(what) end
        return true
    end

    function PaperPage:onGzSwipe(_arg, ges)
        if ges.direction == "west" then return self:turn(1) end
        if ges.direction == "east" then return self:turn(-1) end
        -- down from the top: the quick panel, as at Home and in a book (nothing under the
        -- paper gets the swipe: it was lost)
        if Paper.pulledDown(ges) then return Paper.openPanel(self.plugin) end
        return false
    end

    function PaperPage:onCloseWidget()
        self.closed = true
        self:freeWidgets()
        D.listen("paper", nil)
        if Paper.instance == self then Paper.instance = nil end
    end

    return PaperPage
end

--- Fetch now (asked for: Wi-Fi is turned on for it, and what went wrong is said).
function Paper.refresh(plugin, self)
    local D = Daily()
    if D.refreshing then return info(D.why("busy"), 2) end
    if D.noWifi() then return info(D.why("usb"), 6) end
    require("gzreader_net").run(function()
        D.refresh(plugin, function(ok, err)
            if not ok and not (self and self.closed) then info(D.why(err), 4) end
        end)
    end, { reason = "the daily paper" })
end

--- Open the paper: a newspaper's front page, the stories in columns; more
--- pages behind it.
function Paper.show(plugin)
    local D = Daily()
    if not D.enabled(plugin) then
        return info(_("The daily paper is off. Turn it on in Settings → Home and tabs → Daily paper."))
    end
    if Paper.instance and not Paper.instance.closed then return Paper.instance end
    local self = pageClass():new{ plugin = plugin }
    Paper.instance = self
    D.listen("paper", function() if not self.closed then self:reload() end end)
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    pcall(D.maybeRefresh, plugin)
    return self
end

--- The Paper tab: the paper inside a tab view, with ZenOS's status row and the tab bar, and no close button
--- (gzreader_tabs.lua host). Over a book there's no tab bar: the full-screen paper.
function Paper.showTab(plugin)
    local D = Daily()
    local Tabs = require("gzreader_tabs")
    local cur = Paper.instance
    if cur and not cur.closed then
        if cur.host and not cur.host._gz_closed then return cur end
        UIManager:close(cur.host or cur)
    end
    local menu = Tabs.host{
        id = Tabs.PAPER_ID, label = _("Paper"),
        make = function(w, h, m)
            local page = pageClass():new{ plugin = plugin, host = m, area = { w = w, h = h } }
            Paper.instance = page
            D.listen("paper", function() if not page.closed then page:reload() end end)
            return page
        end,
    }
    if not menu then return Paper.show(plugin) end
    pcall(D.maybeRefresh, plugin)
    return Paper.instance
end

--- The paper from its tab in the tab bar: when the paper is off, ask whether to turn it on (the tab was added on
--- purpose, so "it's off" alone would be a dead end), then show it.
function Paper.showFromTab(plugin)
    local D = Daily()
    if D.enabled(plugin) then return Paper.showTab(plugin) end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = _("The daily paper is off. Turn it on? It fetches the news from its feeds once a day, when Wi-Fi is on."),
        ok_text = _("Turn on"),
        ok_callback = function()
            D.store(plugin).enabled = true
            plugin:save()
            require("gzreader_log").info("daily paper: turned on from its tab")
            Paper.showTab(plugin)
        end,
    })
end

--- One story: its text to page through; its link as a QR code.
function Paper.articleText(item)
    local parts = {}
    local by = item.source or ""
    if item.at then by = by .. (by ~= "" and " · " or "") .. Paper.dateText(item.at) .. ", " .. Paper.timeText(item.at) end
    if by ~= "" then parts[#parts + 1] = by end
    -- (the hub's AI editor chose this report over other outlets' of the same story: it names them)
    local also = {}
    for _i, name in ipairs(type(item.also) == "table" and item.also or {}) do
        if type(name) == "string" and name ~= "" and #also < 4 then also[#also + 1] = name end
    end
    if #also > 0 then parts[#parts + 1] = T(_("Also reported by %1. The AI editor chose this report."), table.concat(also, ", ")) end
    -- (the AI edition's summary, said to be one, before the story itself)
    if type(item.summary) == "string" and item.summary ~= "" then parts[#parts + 1] = T(_("In brief (AI summary): %1"), item.summary) end
    if item.text and item.text ~= "" then parts[#parts + 1] = item.text end
    if item.link then
        parts[#parts + 1] = item.full and _("From the story's own page. QR code shows its link for your phone.")
            or (not item.text or #item.text < 600)
            and _("This feed carries only a summary, and the story's page gave no more. The whole story is at its link: QR code shows it for your phone.")
            or _("The story's own page: QR code shows its link for your phone.")
    end
    return table.concat(parts, "\n\n")
end

---------------------------------------------------------------- keys

-- A Kindle with a keyboard: the paper's stories open with the keys under 1–9
-- (the letter is shown beside each byline; the number keys work too)…
Paper.STORY_KEYS = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O" }
-- …and the page's own things with a letter each.
Paper.PAGE_KEYS = { F = "fetch", D = "diary" }

--- Which stop the 5-way goes to from one, towards a side ("n", "e", "s",
--- "w"): its id, or nil when nothing lies that way. `stops` = { { id, x, y,
--- w, h } }. Only stops wholly beyond the one you're on count; of those, the
--- nearest, with ones in line with it (sharing its columns going up or down,
--- its rows going sideways) before ones off to a side, and of two equally
--- near and in line, the one that shares more of its span.
function Paper.neighbour(stops, from, side)
    local cur
    for _i, st in ipairs(stops) do if st.id == from then cur = st end end
    if not cur then return stops[1] and stops[1].id or nil end
    local vertical = side == "n" or side == "s"
    local best, best_score
    for _i, st in ipairs(stops) do
        if st ~= cur then
            local gap
            if side == "s" then gap = st.y - (cur.y + cur.h)
            elseif side == "n" then gap = cur.y - (st.y + st.h)
            elseif side == "e" then gap = st.x - (cur.x + cur.w)
            else gap = cur.x - (st.x + st.w) end
            local a1, a2, b1, b2
            if vertical then a1, a2, b1, b2 = cur.x, cur.x + cur.w, st.x, st.x + st.w
            else a1, a2, b1, b2 = cur.y, cur.y + cur.h, st.y, st.y + st.h end
            -- how far off to a side it is (0: in line), and how much of this one's span it shares
            local off = math.max(0, b1 - a2, a1 - b2)
            local shared = math.max(0, math.min(a2, b2) - math.max(a1, b1))
            -- In line, a little overlap still counts as beyond (frames are drawn a few pixels wide of
            -- their text). Off to a side it must be wholly beyond, and not far off: no more than twice
            -- this one's own span (so Right from the foot doesn't jump up into a column).
            local slack = off == 0 and math.min(vertical and cur.h or cur.w, vertical and st.h or st.w) / 3 or 0
            if gap >= -slack and off <= (a2 - a1) * 2 then
                -- nearest; in line before off to a side; then the one sharing more, then the one nearer this one's start
                local score = math.max(0, gap) + off * 3 - shared / 1e4 + math.abs(b1 - a1) / 1e7
                if not best_score or score < best_score then best, best_score = st.id, score end
            end
        end
    end
    return best
end

--- One press of the 5-way: where the frame goes from `from` towards `side`.
--- Straight back the way you just came (`came` = { from, to, side } of the
--- last move) returns to where you were, whatever else lies that way: Right
--- then Left ends where it began.
function Paper.step(stops, from, side, came)
    local back = { n = "s", s = "n", e = "w", w = "e" }
    if came and came.to == from and back[came.side] == side then
        for _i, st in ipairs(stops) do if st.id == came.from then return came.from end end
    end
    return Paper.neighbour(stops, from, side)
end

---------------------------------------------------------------- the day's puzzles

--- Open the day's puzzles (gzreader_puzzlescreen.lua): the game board's
--- Today's paper cards (the paper itself has no Puzzles button since the game
--- board, gzreader_gameboard.lua, holds them).
function Paper.puzzles(plugin, kind)
    require("gzreader_log").info("daily paper: the puzzles opened")
    return require("gzreader_puzzlescreen").show(plugin, kind)
end

--- A swipe that opens the quick panel: down, starting near the top of the screen.
Paper.PULL_ZONE = 0.12 -- (of the screen's height)
function Paper.pulledDown(ges)
    if not (ges and ges.direction == "south" and ges.pos) then return false end
    return ges.pos.y < Device.screen:getHeight() * Paper.PULL_ZONE
end

--- Which keys open the type box and the quick panel on the paper and in a
--- story. A Kindle with a keyboard has an Aa key: Aa is the type, Menu the
--- quick panel, as in a book. One with keys but no keyboard (the Kindle 4)
--- has no Aa key, so Menu stays the type there.
function Paper.typeKeys(keyboard)
    if keyboard then return { type = "AA", panel = "Menu" } end
    return { type = "Menu" }
end

function Paper.openPanel(plugin, how)
    local ok, Panel = pcall(require, "gzreader_panel")
    if not ok then return false end
    require("gzreader_log").info("daily paper: the quick panel opened (" .. (how or "pulled down") .. ")")
    Panel.show(plugin)
    return true
end

---------------------------------------------------------------- a story's type

--- How the paper's own pages are set (headlines, how stories begin, the
--- weather and TODAY boxes; the paper's name keeps its own face). They follow
--- the one type setting a story uses (Paper.storyFont): its typeface, and its
--- size as a scale (size 12 is 1), held between FRONT_MIN and FRONT_MAX so the
--- columns still work. { face = one of FACES, size, scale }.
Paper.FRONT_MIN, Paper.FRONT_MAX = 0.85, 1.45
function Paper.frontFont(plugin)
    local f = Paper.storyFont(plugin)
    local scale = math.max(Paper.FRONT_MIN, math.min(Paper.FRONT_MAX, f.size / Paper.SIZE_DEFAULT))
    return { face = f.face, size = f.size, scale = math.floor(scale * 100 + 0.5) / 100 }
end

--- How many days the weather box shows at a size of type.
function Paper.weatherDays(scale)
    if scale > 1.3 then return 2 end
    if scale > 1 then return 3 end
    return 4
end

Paper.FACES = {
    { id = "serif", regular = "NotoSerif-Regular.ttf", bold = "NotoSerif-Bold.ttf" },
    { id = "sans", regular = "NotoSans-Regular.ttf", bold = "NotoSans-Bold.ttf" },
    { id = "classic", regular = "FreeSerif.ttf", bold = "FreeSerif.ttf" },
    { id = "typewriter", regular = "DroidSansMono.ttf", bold = "DroidSansMono.ttf" },
}
Paper.SIZE_MIN, Paper.SIZE_MAX, Paper.SIZE_DEFAULT = 8, 30, 12
Paper.SIZE_CHOICES = { 9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 26, 30 }
Paper.SPACINGS = { { id = "tight", em = 0.15 }, { id = "normal", em = 0.3 }, { id = "wide", em = 0.55 } }

function Paper.faceLabel(id)
    if id == "sans" then return _("Sans") end
    if id == "classic" then return _("Classic") end
    if id == "typewriter" then return _("Typewriter") end
    return _("Serif")
end

function Paper.spacingLabel(id)
    if id == "tight" then return _("Tight") end
    if id == "wide" then return _("Wide") end
    return _("Normal")
end

--- How the paper is set, in its stories and (Paper.frontFont) on its pages:
--- { face = one of FACES, size, spacing = one of SPACINGS } (Serif 12,
--- Normal, until changed).
--- (The pages had a setting of their own until 2026.12: one kept from then
--- becomes the one setting, unless a story's type was chosen too.)
Paper.OLD_FRONT_SIZES = { small = 10, normal = 12, large = 14, larger = 17 }
local function carryFront(st)
    local old = st.front
    if old == nil then return end
    st.front = nil
    if type(old) ~= "table" then return end
    if type(st.font) == "table" and (st.font.face or st.font.size or st.font.spacing) then return end
    st.font = {}
    for _i, c in ipairs(Paper.FACES) do if c.id == old.face then st.font.face = old.face end end
    st.font.size = Paper.OLD_FRONT_SIZES[old.size]
end

function Paper.storyFont(plugin)
    local st = Daily().store(plugin)
    carryFront(st)
    local f = type(st.font) == "table" and st.font or {}
    local out = { face = Paper.FACES[1], spacing = Paper.SPACINGS[2] }
    for _i, c in ipairs(Paper.FACES) do if c.id == f.face then out.face = c end end
    for _i, c in ipairs(Paper.SPACINGS) do if c.id == f.spacing then out.spacing = c end end
    out.size = math.max(Paper.SIZE_MIN, math.min(Paper.SIZE_MAX, math.floor(tonumber(f.size) or Paper.SIZE_DEFAULT)))
    return out
end

--- Change one of them ("face", "size", "spacing") and keep it. A size is
--- held between SIZE_MIN and SIZE_MAX; a face or spacing that isn't known
--- changes nothing. Returns true when something changed.
function Paper.setStoryFont(plugin, what, value)
    local st = Daily().store(plugin)
    st.font = type(st.font) == "table" and st.font or {}
    local now = Paper.storyFont(plugin)
    if what == "size" then
        value = math.max(Paper.SIZE_MIN, math.min(Paper.SIZE_MAX, math.floor(tonumber(value) or now.size)))
        if value == now.size then return false end
        st.font.size = value
    elseif what == "face" or what == "spacing" then
        local known = false
        for _i, c in ipairs(what == "face" and Paper.FACES or Paper.SPACINGS) do if c.id == value then known = true end end
        if not known or value == (what == "face" and now.face.id or now.spacing.id) then return false end
        st.font[what] = value
    else
        return false
    end
    plugin:save()
    local story_open = Paper.story and not Paper.story.closed
    if story_open then Paper.story:rebuild() end
    -- the paper's pages too: now, or (under an open story) when it closes,
    -- so the paper doesn't go back to its first page behind the story
    local page = Paper.instance
    if page and not page.closed then
        if story_open then page.retype = true else page:reload() end
    end
    return true
end

--- A button in a story's top bar: its words in a box with round corners. The
--- paper's ✕ is one too, so the two screens' ✕ look the same.
function Paper.boxButton(text)
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")
    local S = function(n) return Device.screen:scaleBySize(n) end
    return FrameContainer:new{ padding = S(6), padding_left = S(14), padding_right = S(14), margin = 0, radius = S(6),
        bordersize = Size.border.thick, TextWidget:new{ text = text, face = Font:getFace("cfont", 16), bold = true } }
end

--- A story's buttons at the top: its type (Aa), its link as a QR code (when it has one), and ✕.
function Paper.articleButtons(item)
    local out = { "type" }
    if item and item.link then out[#out + 1] = "qr" end
    out[#out + 1] = "close"
    return out
end

--- A story, as text that scrolls with the finger in big steps (a flick: a screenful): its
--- headline, where it's from, the story; ✕ and QR code (its link, for a
--- phone) at the top. Page keys and the 5-way ▲ ▼ scroll by most of a
--- screen; Back closes; a swipe down from the top: the quick panel.
local ArticleView
function Paper.article(plugin, item)
    local FrameContainer = require("ui/widget/container/framecontainer")
    local GestureRange = require("ui/gesturerange")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local LineWidget = require("ui/widget/linewidget")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local Size = require("ui/size")
    local Screen = Device.screen
    local function S(n) return Screen:scaleBySize(n) end
    if not ArticleView then
        ArticleView = InputContainer:extend{ covers_fullscreen = true, name = "gz_daily_article" }
        function ArticleView:init()
            self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
            self:build()
            if Device:hasKeys() then
                local g = Device.input.group
                self.key_events = {
                    Close = { { g.Back } },
                    GoHome = { { "Home" } },
                    PageDown = { { g.PgFwd }, { "Down" } },
                    PageUp = { { g.PgBack }, { "Up" } },
                    ShowQR = { { "Press" } },
                }
                local k = Paper.typeKeys(Device:hasKeyboard())
                self.key_events.ShowType = { { k.type } }
                if k.panel then self.key_events.KeyPanel = { { k.panel } } end
            end
            if Device:isTouchDevice() then
                local sw, sh = self.dimen.w, self.dimen.h
                self.ges_events = { PullPanel = { GestureRange:new{ ges = "swipe", range = function()
                    return Geom:new{ x = 0, y = 0, w = sw, h = math.floor(sh * Paper.PULL_ZONE) } end } } }
            end
        end
        --- The bar and the story, set in the type chosen (Paper.storyFont).
        function ArticleView:build()
            local sw, sh = self.dimen.w, self.dimen.h
            local font = Paper.storyFont(self.plugin)
            local margin = S(18)
            local inner = sw - 2 * margin
            local bar_h = S(52)
            local it = self.item
            local function button(text, fn)
                local w = Paper.boxButton(text)
                local box = InputContainer:new{ dimen = Geom:new{ w = w:getSize().w, h = w:getSize().h }, w }
                box.ges_events = { TapButton = { GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
                function box:onTapButton() fn(); return true end
                return box
            end
            local right = HorizontalGroup:new{ align = "center" }
            for _i, id in ipairs(Paper.articleButtons(it)) do
                if id == "type" then right[#right + 1] = button("Aa", function() self:onShowType() end)
                elseif id == "qr" then right[#right + 1] = button(_("QR code"), function() self:onShowQR() end)
                else right[#right + 1] = button("\u{2715}", function() self:onClose() end) end
                right[#right + 1] = HorizontalSpan:new{ width = S(8) }
            end
            local bar = VerticalGroup:new{
                OverlapGroup:new{ dimen = Geom:new{ w = sw, h = bar_h },
                    LeftContainer:new{ dimen = Geom:new{ w = sw, h = bar_h },
                        HorizontalGroup:new{ HorizontalSpan:new{ width = margin },
                            TextWidget:new{ text = it.source or _("Daily paper"), face = serifItalic(10),
                                max_width = sw - right:getSize().w - 2 * margin } } },
                    RightContainer:new{ dimen = Geom:new{ w = sw, h = bar_h }, right } },
                LineWidget:new{ background = Blitbuffer.COLOR_BLACK, dimen = Geom:new{ w = sw, h = Size.line.medium } },
            }
            local col = VerticalGroup:new{ align = "left",
                VerticalSpan:new{ width = S(16) },
                TextBoxWidget:new{ text = it.title or "", face = face(font.face.bold, math.floor(font.size * 1.5 + 0.5), "smallinfofontbold"),
                    width = inner, bold = font.face.bold == font.face.regular or nil },
                VerticalSpan:new{ width = S(10) },
            }
            -- the story's picture, whole, under its headline
            local pic_path = Daily().pictures(self.plugin) and Daily().picturePath(it)
            local pic = pic_path and Paper.pictureWhole(pic_path, inner, math.floor(sh * 0.45))
            self.picture = pic or nil
            if pic then
                col[#col + 1] = CenterContainer:new{ dimen = Geom:new{ w = inner, h = pic:getSize().h }, pic }
                col[#col + 1] = VerticalSpan:new{ width = S(12) }
            end
            for _i, w in ipairs({
                TextBoxWidget:new{ text = Paper.articleText(it), face = face(font.face.regular, font.size, "smallinfofont"), width = inner,
                    line_height = font.spacing.em },
                VerticalSpan:new{ width = S(30) },
            }) do col[#col + 1] = w end
            self.scroller = ScrollableContainer:new{
                dimen = Geom:new{ w = sw, h = sh - bar_h - Size.line.medium }, show_parent = self,
                HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = margin }, col },
            }
            -- (a drag moves the story a third of a screen at a time and it rests where the
            -- finger lifts; a flick turns a screenful; one clean refresh at the end:
            -- gzreader_livescroll.lua's coarse scrolling)
            require("gzreader_livescroll").on(self.scroller, { free = true, coarse = true })
            self[1] = FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
                VerticalGroup:new{ bar, self.scroller } }
        end
        --- Set again after its type changed, at the same place in the story.
        function ArticleView:rebuild()
            local old = self.scroller
            local at = (old and (old._max_scroll_offset_y or 0) > 0) and (old._scroll_offset_y or 0) / old._max_scroll_offset_y or 0
            self:build()
            UIManager:setDirty(self, "ui")
            if at > 0 then
                -- (how long the story is now is known once it has been drawn)
                UIManager:scheduleIn(0.2, function()
                    if self.closed or not self.scroller or (self.scroller._max_scroll_offset_y or 0) <= 0 then return end
                    self.scroller:_scrollBy(0, math.floor(at * self.scroller._max_scroll_offset_y + 0.5) - (self.scroller._scroll_offset_y or 0))
                    UIManager:setDirty(self, function() return "ui", self.scroller.dimen end)
                end)
            end
        end
        --- Aa: the story's type. Smaller / larger, the typeface, the line spacing;
        --- the story behind is set again at each tap.
        function ArticleView:onShowType()
            Paper.typeDialog(self.plugin)
            return true
        end
        function ArticleView:onKeyPanel() return Paper.openPanel(self.plugin, "Menu") end
        function ArticleView:onCloseWidget()
            self.closed = true
            if Paper.story == self then Paper.story = nil end
            -- (the type changed while it was open: the paper's pages too)
            local page = Paper.instance
            if page and not page.closed and page.retype then
                page.retype = nil
                page:reload()
            end
        end
        function ArticleView:scroll(dir)
            local LiveScroll = require("gzreader_livescroll")
            if self.scroller and self.scroller._scrollBy then
                LiveScroll.quiet(function() self.scroller:_scrollBy(0, dir * math.floor(self.scroller.dimen.h * LiveScroll.FLICK_PAGE)) end)
            end
            LiveScroll.settle(self, self.scroller.dimen, LiveScroll.COARSE_SETTLE)
            return true
        end
        function ArticleView:onPageDown() return self:scroll(1) end
        function ArticleView:onPageUp() return self:scroll(-1) end
        function ArticleView:onShowQR()
            if not self.item.link then return true end
            local QRMessage = require("ui/widget/qrmessage")
            UIManager:show(QRMessage:new{ text = self.item.link, width = Screen:getWidth(), height = Screen:getHeight() })
            return true
        end
        function ArticleView:onPullPanel(_arg, ges)
            if not Paper.pulledDown(ges) then return false end
            return Paper.openPanel(self.plugin)
        end
        function ArticleView:onClose() UIManager:close(self, "full"); return true end
        function ArticleView:onGoHome() return require("gzreader_tabs").goHome(self) end
    end
    local v = ArticleView:new{ item = item, plugin = plugin }
    Paper.story = v
    UIManager:show(v, "full")
    return v
end

--- The rows of the Aa box: { { { text, on = chosen, enabled, run } … } … }.
function Paper.typeRows(plugin)
    local font = Paper.storyFont(plugin)
    local rows = { {
        { text = "A\u{2212}", enabled = font.size > Paper.SIZE_MIN, run = function() return Paper.setStoryFont(plugin, "size", font.size - 1) end },
        { text = T(_("Size %1"), font.size), enabled = false },
        { text = "A+", enabled = font.size < Paper.SIZE_MAX, run = function() return Paper.setStoryFont(plugin, "size", font.size + 1) end },
    }, {}, {} }
    for _i, c in ipairs(Paper.FACES) do
        rows[2][#rows[2] + 1] = { text = Paper.faceLabel(c.id), on = c.id == font.face.id, run = function() return Paper.setStoryFont(plugin, "face", c.id) end }
    end
    for _i, c in ipairs(Paper.SPACINGS) do
        rows[3][#rows[3] + 1] = { text = Paper.spacingLabel(c.id), on = c.id == font.spacing.id, run = function() return Paper.setStoryFont(plugin, "spacing", c.id) end }
    end
    return rows
end

--- The Aa box over a story (it stays up while you try sizes and faces).
function Paper.typeDialog(plugin)
    local ButtonDialog = require("ui/widget/buttondialog")
    if Paper.type_dialog then UIManager:close(Paper.type_dialog) end
    local buttons = {}
    for r, row in ipairs(Paper.typeRows(plugin)) do
        buttons[r] = {}
        for _i, b in ipairs(row) do
            buttons[r][#buttons[r] + 1] = { text = (b.on and "\u{2713} " or "") .. b.text, enabled = b.enabled, callback = function()
                if b.run and b.run() then Paper.typeDialog(plugin) end
            end }
        end
    end
    buttons[#buttons + 1] = { { text = _("Done"), id = "close", callback = function()
        UIManager:close(Paper.type_dialog)
        Paper.type_dialog = nil
    end } }
    Paper.type_dialog = ButtonDialog:new{ title = _("Type"), title_align = "center", buttons = buttons,
        tap_close_callback = function() Paper.type_dialog = nil end }
    UIManager:show(Paper.type_dialog)
    return Paper.type_dialog
end

--- Settings → … → Daily paper → Type.
function Paper.fontItems(plugin)
    local function font() return Paper.storyFont(plugin) end
    local faces, sizes, spacings = {}, {}, {}
    for _i, c in ipairs(Paper.FACES) do
        faces[#faces + 1] = { text = Paper.faceLabel(c.id), radio = true, checked_func = function() return font().face.id == c.id end,
            callback = function() Paper.setStoryFont(plugin, "face", c.id) end }
    end
    for _i, n in ipairs(Paper.SIZE_CHOICES) do
        sizes[#sizes + 1] = { text = tostring(n) .. (n == Paper.SIZE_DEFAULT and "  " .. _("(as it comes)") or ""), radio = true,
            checked_func = function() return font().size == n end, callback = function() Paper.setStoryFont(plugin, "size", n) end }
    end
    for _i, c in ipairs(Paper.SPACINGS) do
        spacings[#spacings + 1] = { text = Paper.spacingLabel(c.id), radio = true, checked_func = function() return font().spacing.id == c.id end,
            callback = function() Paper.setStoryFont(plugin, "spacing", c.id) end }
    end
    return {
        { text_func = function() return T(_("Typeface: %1"), Paper.faceLabel(font().face.id)) end, sub_item_table = faces },
        { text_func = function() return T(_("Size: %1"), font().size) end, sub_item_table = sizes },
        { text_func = function() return T(_("Line spacing: %1"), Paper.spacingLabel(font().spacing.id)) end, sub_item_table = spacings },
    }
end

---------------------------------------------------------------- settings

local function feedLabel(f)
    local D = Daily()
    return (f.name and (f.name .. " · ") or "") .. D.site(f.url)
end

-- A story fetched from its own page by an earlier build still has the
-- page's embed code, captions and byline lines in it: tidied when it's
-- shown, as Article.extract tidies new ones. (A feed's own text is left.)
do
    local as_kept = Paper.articleText
    function Paper.articleText(item)
        if type(item) == "table" and item.full and type(item.text) == "string" and item.text ~= "" then
            local copy = {}
            for k, v in pairs(item) do copy[k] = v end
            copy.text = require("gzreader_article").tidyText(item.text, item.title)
            item = copy
        end
        return as_kept(item)
    end
end

--- feeds.txt in the GZreader folder or at the top of the Kindle's drive.
function Paper.feedFiles(plugin)
    local out = {}
    local home = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if type(home) == "string" then
        out[#out + 1] = home .. "/feeds.txt"
        local parent = home:match("^(.*)/[^/]+/?$")
        if parent and parent ~= "" then out[#out + 1] = parent .. "/feeds.txt" end
    end
    if plugin and plugin.feeds_file then table.insert(out, 1, plugin.feeds_file) end
    return out
end

--- Add the feeds of a feeds.txt. Returns how many were added and the file, or nil and why.
function Paper.importFile(plugin)
    local D = Daily()
    for _i, path in ipairs(Paper.feedFiles(plugin)) do
        local f = io.open(path, "rb")
        if f then
            local entries = D.parseFeedLines(f:read("*a"))
            f:close()
            if #entries == 0 then return nil, T(_("%1 has no feeds in it."), path) end
            local added = 0
            for _j, e in ipairs(entries) do
                if D.addFeed(plugin, e.url, e.name, e.topic) then added = added + 1 end
            end
            return added, path
        end
    end
    return nil, _("No feeds.txt found. Put one in the GZreader folder or at the top of the Kindle's USB drive: one feed address per line (\"Name | address\", or \"Topic | Name | address\").")
end

local function changedFeeds(plugin)
    plugin:save()
    -- (today's paper is made again from the new list at the next look)
    Daily().feedsChanged()
end

function Paper.typeAddFeed(plugin, after)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local D = Daily()
    local d
    d = MultiInputDialog:new{
        title = _("Add a feed"),
        fields = {
            { description = _("Feed address (RSS or Atom)"), text = "", hint = "https://blog.example.com/feed" },
            { description = _("Name (optional)"), text = "" },
            { description = _("Section (optional)"), text = "", hint = D.topicLabel(D.OWN_TOPIC) },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                local entry, err = D.addFeed(plugin, f[1], f[2], f[3])
                if not entry then
                    return info(err == "have" and _("That feed is already in the paper.")
                        or err == "full" and _("That's as many feeds as the paper takes. Remove one first.")
                        or _("That isn't a feed's address. It looks like https://blog.example.com/feed"))
                end
                changedFeeds(plugin)
                if after then after() end
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- Settings → Home and tabs → Daily paper → Feeds.
function Paper.feedItems(plugin)
    local D = Daily()
    local st = D.store(plugin)
    local items = {}
    local function localSources() return not D.hubMaker(plugin) end
    local last
    for _i, f in ipairs(D.DEFAULT_FEEDS) do
        if last and last ~= f.topic and items[#items] then items[#items].separator = true end
        last = f.topic
        items[#items + 1] = {
            -- (its section turned off on the hub, on the person's page there: left out whatever the tick)
            text = D.topicLabel(f.topic) .. ": " .. f.name .. (D.sectionOff(plugin, f.topic) and " · " .. _("section off on the hub") or ""),
            enabled_func = function() return localSources() and not D.sectionOff(plugin, f.topic) end,
            checked_func = function() return not D.sectionOff(plugin, f.topic) and D.defaultOn(plugin, f) end,
            callback = function()
                if not localSources() or D.sectionOff(plugin, f.topic) then return end
                D.setDefaultOn(plugin, f, not D.defaultOn(plugin, f))
                changedFeeds(plugin)
            end,
        }
    end
    local defaults = items
    items = { {
        text = _("Built-in feeds"), enabled_func = localSources,
        mandatory_func = function() return not localSources() and _("Set on hub") or "" end,
        help_text = _("When the hub makes the paper, choose its sources under Customization → Daily paper on the hub. Your Kindle keeps its own choices for local editions."),
        sub_item_table = defaults, separator = true,
    } }
    for i, f in ipairs(st.feeds) do
        items[#items + 1] = {
            text = feedLabel(f) .. (D.sectionOff(plugin, f.topic) and " · " .. _("section off on the hub") or ""),
            enabled_func = function() return not D.sectionOff(plugin, f.topic) end,
            checked_func = function() return f.enabled ~= false and not D.sectionOff(plugin, f.topic) end,
            callback = function()
                if D.sectionOff(plugin, f.topic) then return end
                if f.enabled == false then f.enabled = nil else f.enabled = false end
                changedFeeds(plugin)
            end,
            hold_callback = function(touchmenu)
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = T(_("Remove %1 from the paper?"), feedLabel(f)), ok_text = _("Remove"),
                    ok_callback = function()
                        table.remove(st.feeds, i)
                        changedFeeds(plugin)
                        if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
                    end,
                })
            end,
        }
    end
    items[#items + 1] = { text = _("Add a feed"), keep_menu_open = true, callback = function(touchmenu)
        Paper.typeAddFeed(plugin, function() if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end end)
    end }
    if not D.noWifi() then
        items[#items + 1] = { text = _("Set up from a browser (QR code)"), keep_menu_open = true, callback = function() Paper.browserSetup(plugin) end }
    end
    items[#items + 1] = { text = _("Add from feeds.txt"), keep_menu_open = true, callback = function(touchmenu)
        local added, where = Paper.importFile(plugin)
        if not added then return info(where) end
        changedFeeds(plugin)
        info(T(_("%1 feeds added from %2."), added, where), 4)
        if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
    end }
    items[#items + 1] = { text = _("About feeds"), keep_menu_open = true, callback = function()
        info(_("A feed is a site's list of its newest stories (RSS or Atom); most news sites and blogs have one. Tick the ones GZreader comes with, or add your own: type its address, or put a feeds.txt in the GZreader folder with one address per line (\"Name | address\", or \"Topic | Name | address\"). Hold one of your own feeds to remove it.\n\nThe paper shows what a feed carries: some carry whole stories, many only a summary."))
    end }
    return items
end

--- Set the weather's town: found with Open-Meteo (Wi-Fi turned on for it).
--- after(ok) once it's known.
function Paper.setTown(plugin, town, after)
    local W = require("gzreader_weather")
    require("gzreader_net").run(function()
        local found, err = W.geocode(town)
        if not found then
            info(err == "not found" and T(_("No town called “%1” was found. Try its name with the country, or a bigger town nearby."), town)
                or _("Couldn't look the town up. Check the Wi-Fi and try again."))
            return after and after(false)
        end
        local w = W.store(plugin)
        w.lat, w.lon, w.place = found.lat, found.lon, found.place
        w.unit = w.unit or found.unit
        plugin:save()
        Daily().feedsChanged()
        info(T(_("Weather for %1."), found.place), 3)
        if after then after(true) end
    end, { reason = "the weather's town" })
end

--- Settings → Home and tabs → Daily paper → Weather.
function Paper.weatherItems(plugin)
    local W = require("gzreader_weather")
    local function w() return W.store(plugin) end
    local function unit() return w().unit or "C" end
    return {
        {
            text = _("Weather on the front page"),
            help_text = _("A weather box at the top of the front page: now and the next days, each with a small drawing of its sky. It comes with the day's paper: from your Home Assistant when the House tab's is connected (nothing leaves your network), otherwise from Open-Meteo (open-meteo.com, free, no account) for the town you set here. Open-Meteo is sent the town's name once, to find it, and after that its coordinates rounded to about a kilometre; neither is written to the log."),
            checked_func = function() return w().off ~= true end,
            callback = function()
                w().off = (w().off ~= true) or nil
                plugin:save()
            end,
        },
        {
            text_func = function()
                if W.source(plugin) == "ha" then return _("From your Home Assistant") end
                return w().place and T(_("Town: %1"), w().place) or _("Town (none set: no weather yet)")
            end,
            enabled_func = function() return W.source(plugin) ~= "ha" end,
            keep_menu_open = true,
            callback = function(touchmenu)
                local InputDialog = require("ui/widget/inputdialog")
                local d
                d = InputDialog:new{
                    title = _("Town for the weather"), input = "", input_hint = _("e.g. Springfield, Illinois"),
                    buttons = { {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
                        { text = _("Find"), is_enter_default = true, callback = function()
                            local town = d:getInputText()
                            UIManager:close(d)
                            Paper.setTown(plugin, town, function() if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end end)
                        end },
                    } },
                }
                UIManager:show(d)
                d:onShowKeyboard()
            end,
        },
        {
            text_func = function() return unit() == "F" and _("Degrees: Fahrenheit") or _("Degrees: Celsius") end,
            help_text = _("For Open-Meteo's weather. Home Assistant's comes in its own unit."),
            enabled_func = function() return W.source(plugin) ~= "ha" end,
            keep_menu_open = true,
            callback = function(touchmenu)
                w().unit = unit() == "F" and "C" or "F"
                plugin:save()
                Daily().feedsChanged()
                if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
            end,
        },
    }
end

--- The setup page (gzreader_phone.lua) at its Daily paper section.
function Paper.browserSetup(plugin)
    require("gzreader_net").run(function()
        require("gzreader_phone").open(plugin, { section = "paper" })
    end, { reason = "setting up the daily paper" })
end

--- After the order's settings change: today's paper in the new order, on Home and open.
function Paper.reorder(plugin)
    pcall(Daily().rearrange, plugin)
    if Paper.instance and not Paper.instance.closed then Paper.instance:reload() end
    pcall(function() require("common/gz_view").redrawHome() end)
end

--- Settings → Daily paper → Story order: how the stories follow one another.
function Paper.orderItems(plugin)
    local D = Daily()
    local names = {
        mixed_good = { _("Mixed, good news first"), _("The sections' stories mixed through the paper, never the same section twice running, with good news leading and more of it in the first half. The same order all day.") },
        mixed = { _("Mixed"), _("The sections' stories mixed through the paper, never the same section twice running; good news comes up as often as any other section.") },
        newest = { _("Newest first"), _("The newest stories first, whatever their section, by the time their feed gives them (stories without one come after).") },
        sections = { _("By section"), _("Each section's stories together, the sections in the order of the feeds list (Settings → Daily paper → Feeds), as a printed paper has them.") },
    }
    local items = {}
    for _i, k in ipairs(D.ORDER_STYLES) do
        items[#items + 1] = {
            text = names[k][1], help_text = names[k][2], radio = true,
            checked_func = function() return D.orderStyle(plugin) == k end,
            callback = function()
                local st = D.store(plugin)
                st.order = k ~= "mixed_good" and k or nil
                plugin:save()
                Paper.reorder(plugin)
            end,
        }
    end
    items[#items].separator = true
    items[#items + 1] = {
        text = _("The AI chooses the order"),
        help_text = _("In the AI edition, the AI service also puts the day's stories in the order it thinks reads best (asked once when the paper is fetched: the headlines, sections and how each story begins). Off, or when it gives no usable order, the order above is used. The AI is asked to put good news first only with Mixed, good news first chosen above."),
        enabled_func = function() return D.aiOn(plugin) end,
        checked_func = function() return D.aiOn(plugin) and D.aiOrders(plugin) end,
        callback = function()
            local st = D.store(plugin)
            if st.ai_order == false then st.ai_order = nil else st.ai_order = false end
            plugin:save()
            Paper.reorder(plugin)
        end,
    }
    return items
end

local function hubOrder(plugin)
    local D = Daily()
    local maker = D.hubMaker(plugin)
    if not maker then return false end
    if maker.order then return maker.order ~= "kindle" end
    -- Older hubs only report the override in the edition.
    local edition = D.load()
    return type(edition) == "table" and type(edition.house) == "table" and edition.house.style ~= nil
end

--- Story order's row: its choice in the menu.
function Paper.orderText(plugin)
    local D = Daily()
    local label = ({ mixed_good = _("Mixed, good news first"), mixed = _("Mixed"), newest = _("Newest first"), sections = _("By section") })[D.orderStyle(plugin)]
    if D.aiOn(plugin) and D.aiOrders(plugin) then label = _("the AI's") end
    -- (the household set an order for everyone's paper on its hub: today's paper has it)
    if hubOrder(plugin) then label = _("set on the hub") end
    return T(_("Story order: %1"), label)
end

--- Settings → Home and tabs → Daily paper.
function Paper.settingsItems(plugin)
    local D = Daily()
    local usb = D.noWifi()
    local function on() return D.enabled(plugin) end
    local function fullAllowed()
        local maker = D.hubMaker(plugin)
        return not maker or maker.full ~= false
    end
    return {
        {
            text = _("Daily paper"),
            help_text = usb and _("This Kindle syncs through a computer: each time you sync, the sync page fetches the feeds you tick (news sites' and blogs' lists of their newest stories) and GZreader puts them together as a paper to read on Home. A web page can only read a feed whose site allows it, so some feeds can't come this way (the sync page names them), and there are no pictures or weather. Fetching a feed tells its site the computer's internet address; nothing else is sent.")
                or D.hubMaker(plugin) and _("The hub makes the paper and chooses the built-in feeds. Grey settings marked as managed by the hub can be changed there. When fetching a paper, the Kindle sends your selected feed addresses to the hub. If the hub is unavailable, the Kindle can fetch feeds itself, which tells each site its internet address.")
                or _("Once a day GZreader fetches the feeds you tick (news sites' and blogs' lists of their newest stories) and puts them together as a paper to read on Home, also with Wi-Fi off afterwards. Fetching a feed tells its site this Kindle's internet address, as opening the site in a browser would; nothing else is sent."),
            mandatory_func = function()
                if usb then return _("Computer sync") end
                return D.hubMaker(plugin) and _("Made on hub") or _("Made on Kindle")
            end,
            checked_func = on,
            callback = function()
                local st = D.store(plugin)
                st.enabled = not st.enabled or nil
                plugin:save()
                if st.enabled then
                    pcall(D.maybeRefresh, plugin)
                elseif Paper.onHome() then
                    Paper.setOnHome(false)
                end
                pcall(function() require("common/gz_view").redrawHome() end)
            end,
        },
        { text = _("Read the paper"), enabled_func = on, keep_menu_open = true, callback = function() Paper.show(plugin) end },
        usb and { text_func = function() return T(_("Comes with each sync (%1)"), Paper.statusText(plugin)) end, enabled = false, separator = true }
            or { text_func = function() return T(_("Fetch now (%1)"), Paper.statusText(plugin)) end, enabled_func = on, keep_menu_open = true, separator = true,
                callback = function() Paper.refresh(plugin) end },
        { text = _("Feeds"), enabled_func = on, sub_item_table_func = function() return Paper.feedItems(plugin) end },
        { text = _("Stories"), enabled_func = on, sub_item_table = {
            {
                text = _("Story order"),
                text_func = function() return Paper.orderText(plugin) end,
                help_text = _("How the day's stories follow one another: mixed with good news first (the usual), mixed, or by section; and in the AI edition, whether the AI chooses. A change applies to today's paper at once."),
                enabled_func = function() return on() and not hubOrder(plugin) end,
                sub_item_table_func = function() return Paper.orderItems(plugin) end,
            },
            {
                text = _("Whole stories"),
                help_text = usb and _("Many feeds carry only a sentence or two of each story. With this on, the sync page also tries each such story's own page and GZreader takes the article out of it. Only pages whose sites let a web page read them come this way; the others keep the feed's summary.")
                    or _("Many feeds carry only a sentence or two of each story. With this on, such a story's own web page is fetched with the paper and the article taken out of it, as a browser's reader view does, so the paper reads whole with Wi-Fi off. It makes the day's fetch longer (a page a story, up to five minutes in all on a slow Kindle, in the background). Stories behind a paywall, or on pages built by scripts, keep the feed's summary. A story's page can be on another site than its feed (Hacker News links anywhere); that site then also sees this Kindle's internet address."),
                enabled_func = function() return on() and fullAllowed() end,
                mandatory_func = function() return not fullAllowed() and _("Off on hub") or "" end,
                checked_func = function() return on() and fullAllowed() and D.fullStories(plugin) end,
                callback = function()
                    local st = D.store(plugin)
                    if not fullAllowed() then return end
                    if st.full == false then st.full = nil else st.full = false end
                    plugin:save()
                    D.feedsChanged()
                end,
            },
            {
                text = _("AI edition"),
                help_text = _("Each story gets a short summary written by the AI service you set up (Settings → Accounts and services → AI), and the paper becomes pages of articles: a headline, its picture and its summary, one after another. Open a story for the whole of it. For the summaries, each story's headline and text are sent to that service when the paper is fetched (about twenty stories a day, paid by use: a few cents a month with Claude's small model); nothing about you or your Kindle is. Needs an AI key; the next paper fetched is the first AI edition."),
                enabled_func = function() return on() and require("gzreader_ai").ready(plugin) end,
                checked_func = function() return on() and D.aiOn(plugin) end,
                callback = function()
                    local st = D.store(plugin)
                    st.ai = (not D.aiWanted(plugin)) or nil
                    plugin:save()
                    require("gzreader_log").info("daily paper: AI edition", st.ai and "on" or "off")
                    -- (the AI's order goes with it; Paper.reorder reloads an open paper)
                    Paper.reorder(plugin)
                end,
            },
            not usb and {
                text = _("Pictures"),
                help_text = _("Stories' pictures, fetched with the paper and shown in grey (in colour on a colour Kindle): in an opened story under its headline (24 stories at most), and for the lead story and a few more on the paper's pages. Pictures often come from another site than the feed's (a picture server), which then also sees this Kindle's internet address. Without them the paper is fetched faster and takes less room."),
                enabled_func = on,
                checked_func = function() return on() and D.pictures(plugin) end,
                callback = function()
                    local st = D.store(plugin)
                    if st.pictures == false then st.pictures = nil else st.pictures = false end
                    plugin:save()
                    D.feedsChanged()
                end,
            } or nil,
        } },
        { text = _("Reading"), enabled_func = on, sub_item_table = {
            {
                text = _("Type"),
                help_text = _("How the paper is set, on its pages and in its stories: a typeface, a size and (in stories) the line spacing. The paper's pages follow the size too: bigger type means fewer stories on a page and more pages, and fewer days in the weather box. The paper's name keeps its own face. The same can be changed with Aa, at the top left of the paper's pages or at the top of a story (on a Kindle with a keyboard: the Aa key; on a Kindle 4: Menu)."),
                enabled_func = on,
                sub_item_table_func = function() return Paper.fontItems(plugin) end,
            },
            {
                text = _("Today's calendar events"),
                help_text = _("Today's events from the Calendar tab's calendars in a box at the top of the front page (all-day ones first). They are the ones the Calendar tab last synced, kept on this Kindle: nothing is fetched for it, and nothing about them leaves the Kindle. A tap on the box opens the Calendar tab. Nothing is shown on a day without events."),
                enabled_func = on,
                checked_func = function() return on() and Paper.calendarOn(plugin) end,
                callback = function()
                    local st = D.store(plugin)
                    if st.calendar == false then st.calendar = nil else st.calendar = false end
                    plugin:save()
                end,
            },
            not usb and { text = _("Weather"), enabled_func = on, sub_item_table_func = function() return Paper.weatherItems(plugin) end } or nil,
        } },
        { text = _("Home and tabs"), sub_item_table = {
            {
                text = _("On Home's bookshelf"),
                help_text = _("The newspaper stands at the start of Home's bookshelf, among your books (Home's Bookshelf view). Tap it to read."),
                enabled_func = on,
                checked_func = function() return Paper.onShelf(plugin) end,
                callback = function()
                    local st = D.store(plugin)
                    if st.shelf == false then st.shelf = nil else st.shelf = false end
                    plugin:save()
                    pcall(function() require("common/gz_view").redrawHome() end)
                end,
            },
            {
                text = _("Headlines as a row on Home"),
                help_text = _("A wider newspaper with the day's headlines as one of Home's widgets, above the books. It takes a widget's room on Home; the newspaper on the shelf doesn't."),
                enabled_func = on,
                checked_func = function() return on() and Paper.onHome() end,
                callback = function()
                    local ok, why = Paper.setOnHome(not Paper.onHome())
                    if not ok then
                        info(why == "full" and _("Home has no room for it. Turn another widget off in Settings → Home → Widgets first.")
                            or _("Home's widgets can't be changed from here just now. Use Settings → Home → Widgets."))
                    end
                end,
            },
            {
                text = _("Paper tab"),
                help_text = _("Its own tab in the tab bar: the paper between the status bar and the tab bar, like the other tabs, with no close button. It can also be turned on or moved in Settings → Home and tabs → Tab bar → Tabs."),
                checked_func = function() return require("gzreader_tabs").shown(require("gzreader_tabs").PAPER_ID) end,
                callback = function()
                    local Tabs = require("gzreader_tabs")
                    Tabs.setShown(Tabs.PAPER_ID, not Tabs.shown(Tabs.PAPER_ID), Tabs.offered()[2], info)
                end,
            },
        } },
    }
end

return Paper
