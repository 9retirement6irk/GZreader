--[[--
The Podcasts player: PinePods' shows and episodes in the look of the music and
audiobook players (gzreader_cdscreen.lua, gzreader_audiobook.lua): flat keys in a
black line, serif names, the pages named along the foot, ✕ in the corner on touch
Kindles and the quick panel by a pull down or Menu.

- Podcasts: what the Podcasts tab listed (gzreader_podcasts.lua's own rows: Refresh,
  Continue listening, Queue, Latest episodes, On this Kindle, your shows; a show's
  episodes), as the player's lines. A tap on an episode opens its choices (play,
  download, mark as played…) as before.
- On this Kindle: the episodes kept here.
- Listening: the episode in the player (or the one to go on with): its picture in a
  radio's frame, its name and show, how much is left, a strip to tap, and
  15 s back · play / pause · 30 s on, with Episode… and Stop under them.

The lists are a Pod object's (gzreader_podcasts.lua) whose menu is a stand-in (Nav
below), so nothing about fetching, places or downloads is done twice. What plays is
still the music player's Player (one thing plays at a time).

Keys (Kindles with a keyboard): F Podcasts, Q On this Kindle, G Listening; C play /
pause, X 15 s back, V 30 s on, E stop. ▲ ▼ choose a line, ◀ ▶ pages, Press opens.
Back: up a list, then Listening → Podcasts, then close (it keeps playing).
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Log = require("gzreader_log")
local Touch = require("gzreader_touch")
local _ = require("gettext")
local T = require("ffi/util").template

-- (loaded when a page is first drawn, as the audiobook player does: not needed to ask the pure parts)
local HorizontalGroup, HorizontalSpan, LeftContainer, TextWidget
local function widgets()
    HorizontalGroup = HorizontalGroup or require("ui/widget/horizontalgroup")
    HorizontalSpan = HorizontalSpan or require("ui/widget/horizontalspan")
    LeftContainer = LeftContainer or require("ui/widget/container/leftcontainer")
    TextWidget = TextWidget or require("ui/widget/textwidget")
end

local BLACK, WHITE, GREY = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_DARK_GRAY

local function S(px) return Device.screen:scaleBySize(px) end
local function CD() return require("gzreader_cdscreen") end
local function Pod() return require("gzreader_podcasts") end
local function fmt(ms) return require("gzreader_audiobook").fmt(ms) end
local function fiveWay() return Device:hasDPad() and not Device:isTouchDevice() end
local function face(size, bold) return Font:getFace(bold and "smalltfont" or "cfont", size) end
local function other(file, size)
    local ok, f = pcall(Font.getFace, Font, file, size)
    return ok and f or face(size)
end
local function serif(size) return other("NotoSerif-Regular.ttf", size) end
local function mono(size) return other("droid/DroidSansMono.ttf", size) end
local function text(str, size, bold, max_width, color, f)
    return TextWidget:new{ text = tostring(str or ""), face = f or face(size, bold), bold = bold, max_width = max_width, fgcolor = color }
end

local Screen = InputContainer:extend{ plugin = nil, covers_fullscreen = true, gz_player = true }

Screen.SIZE = { tabs = 56, key = 56, transport = 64, row = 58, mini = 60, seek = 48, margin = 24 }
Screen.TABS = {
    { mode = "list", key = "F", label = _("Podcasts") },
    { mode = "kept", key = "Q", label = _("On this Kindle") },
    { mode = "now", key = "G", label = _("Listening") },
}

--- A widget whose place on the screen is remembered (the part redrawn as time passes).
local Spot = WidgetContainer:extend{}
function Spot:getSize() return self[1]:getSize() end
function Spot:paintTo(bb, x, y)
    local s = self[1]:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    self[1]:paintTo(bb, x, y)
end

---------------------------------------------------------------- the lists' menu, stood in for

local Nav = {}
Nav.__index = Nav
Screen.Nav = Nav

--- (gzreader_podcasts.lua: redraw → switchItemTable(title, rows, -1 to stay on the page))
function Nav:switchItemTable(title, items, at)
    if title then self.title = title end
    if items then self.item_table = items end
    if at ~= -1 then self.sel = 1 end
    self.sel = math.max(1, math.min(self.sel or 1, math.max(1, #Screen.rows(self.item_table))))
    self:updateItems()
end

function Nav:updateItems()
    local screen = self.screen
    if screen and not screen.closed and screen.built then screen:refresh() end
end

--- (closed through the stand-in, as the tab's list was)
function Nav:onCloseWidget()
    local screen = self.screen
    if screen and not screen.closed then screen:onCloseWidget() end
end

--- The rows drawn (pure): the list's own "‹ Back" row left out (the page has a Back key).
function Screen.rows(items)
    local rows = {}
    for _i, it in ipairs(items or {}) do
        if type(it) == "table" and not it.gz_back then rows[#rows + 1] = it end
    end
    return rows
end

--- A row's words (pure): an episode listed with its show ("Title — Show") as its name over the
--- show; anything else as it is; what's said at its right.
function Screen.line(item)
    if type(item) ~= "table" then return "", nil, nil end
    local name = tostring(item.text or "")
    if item.gz_episode then
        local title, show = name:match("^(.-) — (.+)$")
        if title and title ~= "" then return title, show, item.mandatory end
    end
    return name, nil, item.mandatory
end

--- How many show tiles go across a page `inner` wide (pure; `unit` = S(1)).
function Screen.tileCols(inner, unit)
    return math.max(3, math.min(5, math.floor(inner / (130 * math.max(1, unit)))))
end

--- The bands a list is drawn as (pure): each row on its own, each run of shows as rows of tiles
--- `cols` across. → { { kind = "row", first = i, last = i } | { kind = "tiles", first = a, last = b } … }.
function Screen.bands(rows, cols)
    local out = {}
    local i, n = 1, #rows
    while i <= n do
        if rows[i].gz_show ~= nil then
            local j = i
            while j < n and j - i + 1 < cols and rows[j + 1].gz_show ~= nil do j = j + 1 end
            out[#out + 1] = { kind = "tiles", first = i, last = j }
            i = j + 1
        else
            out[#out + 1] = { kind = "row", first = i, last = i }
            i = i + 1
        end
    end
    return out
end

--- The bands put on pages `avail` high (pure): a row is `rh` high, a row of tiles `th`; a page
--- always has one band at least. → { { first = band, last = band, from = row, to = row } … }.
function Screen.bandPages(bands, avail, rh, th)
    local pages = {}
    local cur, used
    for b, band in ipairs(bands) do
        local h = band.kind == "tiles" and th or rh
        if not cur or used + h > avail then
            cur = { first = b, last = b, from = band.first, to = band.last }
            pages[#pages + 1] = cur
            used = h
        else
            cur.last, cur.to = b, band.last
            used = used + h
        end
    end
    return pages
end

--- The page row `sel` is on (pure): its number (1 with none).
function Screen.bandPageOf(pages, sel)
    for i, pg in ipairs(pages) do
        if sel >= pg.from and sel <= pg.to then return i end
    end
    return 1
end

--- The page a list view belongs to (pure): the episodes kept here are their own page.
function Screen.modeOf(view) return type(view) == "table" and view.kind == "downloaded" and "kept" or "list" end

--- How far through and what's said under the name (pure). s, length in seconds (length may be unknown).
function Screen.progress(s, length)
    s = math.max(0, tonumber(s) or 0)
    length = tonumber(length)
    if not length or length <= 0 then return 0, fmt(s * 1000), nil end
    s = math.min(s, length)
    return s / length, fmt(s * 1000), fmt(length * 1000)
end

---------------------------------------------------------------- made and shown

function Screen:init()
    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.mode = self.mode or "list"
    self.key_events = {
        FocusMove = { { { "Left", "Right", "Up", "Down" } } },
        FocusPress = { { "Press" } },
        TabList = { { "F" } },
        TabKept = { { "Q" } },
        TabNow = { { "G" } },
        ToggleKey = { { "C" } }, Toggle = { { " " } },
        BackKey = { { "X" } },
        AheadKey = { { "V" } },
        StopKey = { { "E" } },
        Panel = { { "Menu" } },
        Home = { { "Home" } },
        Close = { { Device.input and Device.input.group and Device.input.group.Back or "Back" } },
    }
    self.ges_events = CD().cornerGestures(self)
    self:build()
    self.built = true
end

--- What's in the player, or what there is to go on with: Pod.now's { ep, now, playing, paused, s }, or nil.
function Screen:nowState()
    local ok, now = pcall(Pod().now, self.plugin)
    return ok and now or nil
end

--- What moves as an episode plays: the two times and the strip; `key`: the rest that changes with it.
function Screen:liveView()
    local now = self:nowState()
    local inner = self.dimen.w - 2 * S(Screen.SIZE.margin)
    local ep = now and now.ep
    local frac, left, right = Screen.progress(now and now.s, ep and ep.length)
    return { now = now, ep = ep, inner = inner, frac = frac, left = left, right = right or "",
        key = table.concat({ tostring(self.mode), tostring(ep and ep.id), tostring(now and now.playing), tostring(now and now.now) }, "|") }
end

function Screen:key(o)
    local Skeuo = require("gzreader_skeuo")
    return Skeuo.Key:new{ shape = "flat", w = o.w, h = o.h or S(Screen.SIZE.key), label = o.label or "", icon = o.icon,
        letter = Touch.keys() and o.letter or nil, callback = o.callback, down = (o.dark or o.down) and true or false,
        font_size = o.font_size or 15, focused = o.focused == true }
end

function Screen:keyRow(inner, specs, h)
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

function Screen:heading(inner, name, right)
    local title = text(name, 34, false, inner - (right and (right:getSize().w + S(12)) or 0), nil, serif(34))
    local h = math.max(title:getSize().h, right and right:getSize().h or 0)
    local row = HorizontalGroup:new{ align = "bottom", title }
    if right then
        row[#row + 1] = HorizontalSpan:new{ width = math.max(S(12), inner - title:getSize().w - right:getSize().w) }
        row[#row + 1] = right
    end
    return LeftContainer:new{ dimen = Geom:new{ w = inner, h = h }, row }
end

--- The pages' names along the foot.
function Screen:tabBar(sw)
    local h = S(Screen.SIZE.tabs)
    local n = #Screen.TABS
    local cw = math.floor(sw / n)
    local keys = Touch.keys()
    return CD().Paint:new{ w = sw, h = h,
        paint = function(bb, x, y)
            bb:paintRect(x, y, sw, h, WHITE)
            bb:paintRect(x, y, sw, math.max(2, S(2)), BLACK)
            for i, t in ipairs(Screen.TABS) do
                local on = t.mode == self.mode
                local cx = x + (i - 1) * cw
                if on then bb:paintRect(cx + S(10), y, cw - S(20), S(6), BLACK) end
                local label = keys and (t.key .. "  " .. t.label) or t.label
                local probe = TextWidget:new{ text = label, face = face(15, on), bold = on, max_width = cw - S(8) }
                local tw, th = probe:getSize().w, probe:getSize().h
                probe:paintTo(bb, cx + math.floor((cw - tw) / 2), y + math.floor((h - th) / 2) + S(2))
                probe:free()
            end
        end,
        tap = function(x)
            local t = Screen.TABS[math.max(1, math.min(n, math.floor(x / cw) + 1))]
            self:setMode(t.mode)
        end }
end

--- Show a page. Podcasts and On this Kindle are the lists' two faces: the list goes to the right one.
function Screen:setMode(mode)
    local pod = self.pod
    if mode == "kept" then
        self.mode = "kept"
        if pod.view.kind ~= "downloaded" then return pod:go({ kind = "downloaded" }) or true end
    elseif mode == "list" then
        local again = self.mode == "list"
        self.mode = "list"
        -- (from On this Kindle, or Podcasts pressed again inside a list: the first page)
        if pod.view.kind == "downloaded" or (again and pod.view.kind ~= "root") then return pod:go({ kind = "root" }) or true end
    else
        self.mode = "now"
    end
    self:refresh()
    return true
end

--- What plays, on a strip over the pages' names: a little radio, the episode and its time (a tap:
--- Listening), its pause key. Nothing when there's nothing in the player.
function Screen:miniBar(inner, v)
    local now = v.now
    if not (now and now.now) then return nil end
    local h = S(Screen.SIZE.mini)
    local key_w = S(Touch.keys() and 96 or 64)
    local pad, iw, ih = S(10), S(44), S(30)
    local icon = CD().Paint:new{ w = iw, h = ih, paint = function(bb, x, y)
        bb:paintRect(x, y, iw, ih, BLACK)
        bb:paintRect(x + S(2), y + S(2), iw - S(4), ih - S(4), Blitbuffer.gray(0.85))
        for i = 0, 2 do bb:paintRect(x + S(7), y + S(8) + i * S(6), math.floor(iw * 0.4), math.max(1, S(2)), BLACK) end
        bb:paintCircle(x + math.floor(iw * 0.76), y + math.floor(ih / 2), math.max(3, S(6)), WHITE)
    end }
    local text_w = inner - 2 * S(2) - pad - iw - pad - key_w - S(6) - S(6)
    local info = VerticalGroup:new{ align = "left",
        text(v.ep.title or "?", 16, true, text_w),
        text(v.left .. (v.right ~= "" and (" / " .. v.right) or "") .. "  ·  " .. (v.ep.show or ""), 13, false, text_w, GREY),
    }
    local area = CD().Tap:new{ w = iw + pad + text_w, h = h - 2 * S(2), callback = function() self:setMode("now") end }
    area[1] = HorizontalGroup:new{ align = "center", icon, HorizontalSpan:new{ width = pad },
        LeftContainer:new{ dimen = Geom:new{ w = text_w, h = h - 2 * S(2) }, info } }
    return FrameContainer:new{ width = inner, height = h, padding = 0, padding_left = pad, bordersize = S(2), radius = math.floor(h / 2),
        background = WHITE,
        HorizontalGroup:new{ align = "center",
            area,
            HorizontalSpan:new{ width = S(6) },
            self:key{ w = key_w, h = h - S(12), icon = now.playing and "pause" or "play", letter = "C", dark = now.playing,
                callback = function() self:onToggle() end },
        } }
end

---------------------------------------------------------------- the lists

function Screen:listBody(inner, avail, v)
    local nav, pod = self.nav, self.pod
    local SZ = Screen.SIZE
    local rows = Screen.rows(nav.item_table)
    local deep = pod.view.kind ~= "root" and pod.view.kind ~= "downloaded"
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    local updated = ""
    pcall(function() updated = pod:updatedText() or "" end)
    if deep then
        local bw = S(Touch.keys() and 110 or 84)
        add(HorizontalGroup:new{ align = "center",
            self:key{ w = bw, icon = "left", label = Touch.keys() and _("Back") or nil, callback = function() self:onClose() end },
            HorizontalSpan:new{ width = S(12) },
            LeftContainer:new{ dimen = Geom:new{ w = inner - bw - S(12), h = S(SZ.key) }, text(nav.title or "", 24, false, inner - bw - S(12), nil, serif(24)) },
        })
    else
        add(self:heading(inner, self.mode == "kept" and _("On this Kindle") or _("Podcasts"),
            updated ~= "" and self.mode == "list" and text(updated, 12, false, math.floor(inner * 0.4), GREY, mono(12)) or nil))
    end
    gap(8)
    local mini = self:miniBar(inner, v)
    local spot = mini and Spot:new{ mini } or nil
    self.live = spot and { key = v.key, left = v.left, right = v.right, spot = spot, make = function(nv) return self:miniBar(inner, nv) end } or nil
    local five_way = fiveWay()
    local hint = Touch.keys() and text(_("▲ ▼ choose  ·  Press opens  ·  ◀ ▶ pages  ·  Back: up a list"), 13, false, inner, GREY) or nil
    local foot = (spot and (spot:getSize().h + S(8)) or 0) + (hint and (hint:getSize().h + S(6)) or 0)
    local rh = S(SZ.row)
    local room = avail - body:getSize().h - foot - S(SZ.key) - S(18)
    local per = math.max(2, math.floor(room / rh))
    body:resetLayout()
    nav.perpage = per
    local n = #rows
    nav.sel = math.max(1, math.min(nav.sel or 1, math.max(1, n)))
    local first, page, pages = CD().pageOf(nav.sel, per, n)
    local last = math.min(n, first + per - 1)
    -- the shows as tiles with their pictures (the first page: its lines, then the shows)
    local cols = Screen.tileCols(inner, S(1))
    local tgap = S(12)
    local tside = math.floor((inner - (cols - 1) * tgap) / cols)
    local th = tside + S(46)
    local bands, band_pages
    nav.gz_pages = nil
    if pod.view.kind == "root" and room >= th then
        local shows = {}
        for _i, it in ipairs(rows) do
            if it.gz_show ~= nil then shows[#shows + 1] = { id = it.gz_show, art = it.gz_art } end
        end
        if #shows > 0 then
            bands = Screen.bands(rows, cols)
            band_pages = Screen.bandPages(bands, room, rh, th)
            nav.gz_pages = band_pages
            page, pages = Screen.bandPageOf(band_pages, nav.sel), #band_pages
            self.art_files = Pod().showArt(self.plugin, shows)
        end
    end
    nav.page = page
    local rule = math.max(1, S(1))
    local list = VerticalGroup:new{ align = "left" }
    local function tile(i)
        local it = rows[i]
        local sel = five_way and nav.sel == i
        local b = sel and S(4) or math.max(1, S(1))
        local pic_side = tside - 2 * b
        local bbp = self:artAt(it.gz_show, pic_side)
        local pic = bbp and require("ui/widget/imagewidget"):new{ image = bbp, image_disposable = false, width = pic_side, height = pic_side }
            or CenterContainer:new{ dimen = Geom:new{ w = pic_side, h = pic_side },
                require("ui/widget/textboxwidget"):new{ text = tostring(it.text or ""), face = serif(16), width = pic_side - S(16),
                    alignment = "center", height = math.min(pic_side - S(16), S(88)), height_overflow_show_ellipsis = true,
                    fgcolor = WHITE, bgcolor = Blitbuffer.gray(0.2) } }
        local t = CD().Tap:new{ w = tside, h = th, callback = function() self:choose(i) end }
        t[1] = VerticalGroup:new{ align = "left",
            FrameContainer:new{ width = tside, height = tside, padding = 0, bordersize = b, color = BLACK, radius = S(8),
                background = bbp and WHITE or Blitbuffer.gray(0.2),
                CenterContainer:new{ dimen = Geom:new{ w = pic_side, h = pic_side }, pic } },
            VerticalSpan:new{ width = S(4) },
            text(tostring(it.text or ""), 14, true, tside, it.dim and GREY or nil),
            text(tostring(it.mandatory or ""), 12, false, tside, GREY),
        }
        return t
    end
    local function tiles(band)
        local g = HorizontalGroup:new{ align = "top" }
        for i = band.first, band.last do
            if i > band.first then g[#g + 1] = HorizontalSpan:new{ width = tgap } end
            g[#g + 1] = tile(i)
        end
        return LeftContainer:new{ dimen = Geom:new{ w = inner, h = th }, g }
    end
    local order = {}
    if band_pages then
        local pg = band_pages[page]
        for bi = pg.first, pg.last do
            if bands[bi].kind == "tiles" then order[#order + 1] = bands[bi] else order[#order + 1] = bands[bi].first end
        end
    else
        for i = first, last do order[#order + 1] = i end
    end
    for _o, i in ipairs(order) do
      if type(i) == "table" then
        list[#list + 1] = tiles(i)
      else
        local it = rows[i]
        local name, under, right = Screen.line(it)
        local off = it.select_enabled == false
        local sel = five_way and nav.sel == i and not off
        local b = sel and S(3) or 0
        local rt = right and right ~= "" and text(tostring(right), 13, false, math.floor(inner * 0.36), GREY) or nil
        local rt_w = rt and (rt:getSize().w + S(12)) or 0
        local text_w = inner - S(20) - rt_w - 2 * b
        local texts = VerticalGroup:new{ align = "left",
            text(name, 16, not off and (it.gz_episode ~= nil or it.gz_show ~= nil or it.gz_podcasts ~= nil), text_w, (off or it.dim) and GREY or nil) }
        if under then texts[#texts + 1] = text(under, 13, false, text_w, GREY) end
        local row = HorizontalGroup:new{ align = "center",
            LeftContainer:new{ dimen = Geom:new{ w = text_w, h = rh - rule - 2 * b }, texts } }
        if rt then
            row[#row + 1] = HorizontalSpan:new{ width = S(12) }
            row[#row + 1] = rt
        end
        local line = CD().Tap:new{ w = inner, h = rh, callback = function() self:choose(i) end }
        line[1] = VerticalGroup:new{ align = "left",
            FrameContainer:new{ width = inner, height = rh - rule, padding = 0, padding_left = S(10) - b, bordersize = b, color = BLACK,
                radius = sel and S(8) or 0, background = WHITE,
                LeftContainer:new{ dimen = Geom:new{ w = inner - S(10), h = rh - rule - 2 * b }, row } },
            require("ui/widget/linewidget"):new{ dimen = Geom:new{ w = inner, h = rule }, background = Blitbuffer.gray(0.4) },
        }
        list[#list + 1] = line
      end
    end
    add(list)
    gap(10)
    local kw = S(72)
    if pages > 1 then -- (‹ page › only when there's more than one)
        add(HorizontalGroup:new{ align = "center",
            self:key{ w = kw, icon = "left", callback = function() self:turn(-1) end },
            CenterContainer:new{ dimen = Geom:new{ w = inner - 2 * kw, h = S(SZ.key) },
                text(T(_("page %1 of %2"), page, pages), 14, false, inner - 2 * kw - S(8), GREY) },
            self:key{ w = kw, icon = "play", callback = function() self:turn(1) end },
        })
    else
        gap(SZ.key)
    end
    local left = avail - body:getSize().h - foot
    body:resetLayout()
    if left > 0 then add(VerticalSpan:new{ width = left }) end
    if hint then add(hint); gap(6) end
    if spot then add(spot); gap(8) end
    return body
end

--- A show's picture `side` square (kept while the player is open), or nil while it isn't here.
function Screen:artAt(id, side)
    local file = self.art_files and self.art_files[id]
    if not file then return nil end
    self.art = self.art or {}
    local key = tostring(id) .. "|" .. side
    local got = self.art[key]
    if got ~= nil then return got or nil end
    local bb = false
    local ok, img = pcall(function()
        local RenderImage = require("ui/renderimage")
        local img = RenderImage:renderImageFile(file, false)
        if not img then return nil end
        -- (to fit the tile, whatever its shape)
        local k = side / math.max(img:getWidth(), img:getHeight())
        return RenderImage:scaleBlitBuffer(img, math.max(1, math.floor(img:getWidth() * k)), math.max(1, math.floor(img:getHeight() * k)), true)
    end)
    if ok and img then bb = img end
    self.art[key] = bb
    return bb or nil
end

function Screen:freeArt()
    for _k, bb in pairs(self.art or {}) do if bb and bb.free then bb:free() end end
    self.art = nil
end

--- A line chosen: what the Podcasts tab did with it; "Now playing" is this player's own Listening page.
function Screen:choose(i)
    local rows = Screen.rows(self.nav.item_table)
    local it = rows[i or self.nav.sel]
    if type(it) ~= "table" or it.select_enabled == false then return true end
    self.nav.sel = i or self.nav.sel
    if it.gz_podcasts == "now" then return self:setMode("now") end
    if it.callback then
        local ok, err = pcall(it.callback)
        if not ok then Log.warn("podcasts: a line of the player failed:", tostring(err)) end
    end
    return true
end

function Screen:step(d)
    local n = math.max(1, #Screen.rows(self.nav.item_table))
    self.nav.sel = math.max(1, math.min(n, (self.nav.sel or 1) + d))
    self:refresh()
    return true
end

function Screen:turn(d)
    local n = math.max(1, #Screen.rows(self.nav.item_table))
    local pgs = self.nav.gz_pages
    if pgs then -- (the page of tiles: its pages aren't all as long)
        local at = Screen.bandPageOf(pgs, self.nav.sel or 1)
        local to = pgs[math.max(1, math.min(#pgs, at + d))]
        self.nav.sel = to.from
        self:refresh()
        return true
    end
    local first = CD().pageOf(self.nav.sel or 1, self.nav.perpage or 6, n)
    self.nav.sel = math.max(1, math.min(n, first + d * (self.nav.perpage or 6)))
    self:refresh()
    return true
end

---------------------------------------------------------------- Listening

--- The episode's picture in a radio's frame (a speaker's lines beside it); a tap: play / pause.
function Screen:set(inner, h, v)
    local ep = v.ep
    local side = math.min(h - S(28), math.floor(inner * 0.5))
    local cover
    if ep and side > S(40) then
        -- (only once it's small: gzreader_podart.lua; until then the frame with the show's name)
        local file = Pod().cover(self.plugin, ep)
        if file then
            local ok, w = pcall(function()
                return require("ui/widget/imagewidget"):new{ file = file, width = side, height = side, scale_factor = 0 }
            end)
            cover = ok and w or nil
        end
    end
    local grille_w = inner - side - S(14) * 3 - S(8)
    local grille = CD().Paint:new{ w = math.max(S(20), grille_w), h = side, paint = function(bb, x, y, w, hh)
        local step = S(12)
        for yy = y + S(6), y + hh - S(6), step do bb:paintRect(x, yy, w, math.max(2, S(3)), BLACK) end
        -- (the dial: a line with a mark where the episode is)
        local dy = y + hh - S(4)
        bb:paintRect(x, dy - S(18), w, S(18), WHITE)
        bb:paintRect(x, dy - S(8), w, math.max(1, S(1)), BLACK)
        require("gzreader_tint").box(bb, x + math.floor((w - S(4)) * (v.frac or 0)), dy - S(16), S(4), S(16), require("gzreader_tint").named("red"), BLACK)
    end }
    local picture = cover and CenterContainer:new{ dimen = Geom:new{ w = side, h = side }, cover }
        or FrameContainer:new{ width = side, height = side, padding = S(10), bordersize = 0, background = Blitbuffer.gray(0.2),
            CenterContainer:new{ dimen = Geom:new{ w = side - S(20), h = side - S(20) },
                require("ui/widget/textboxwidget"):new{ text = ep and (ep.show or ep.title) or _("Podcasts"), face = serif(20), width = side - S(20),
                    alignment = "center", bgcolor = Blitbuffer.gray(0.2) } } }
    local tap = CD().Tap:new{ w = inner, h = side + S(28), callback = function() self:onToggle() end }
    tap[1] = FrameContainer:new{ width = inner, height = side + S(28), padding = S(14) - S(3), bordersize = S(3), radius = S(18), background = WHITE,
        HorizontalGroup:new{ align = "center", picture, HorizontalSpan:new{ width = S(14) }, grille } }
    return tap
end

--- The strip between the two times (a tap jumps there).
function Screen:liveStrip(v)
    local inner = v.inner
    local tw = S(64)
    local bar_w = inner - 2 * tw - 2 * S(8)
    return HorizontalGroup:new{ align = "center",
        CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(Screen.SIZE.seek) }, text(v.left, 13, false, tw, nil, mono(13)) },
        HorizontalSpan:new{ width = S(8) },
        CD().SeekBar:new{ w = bar_w, h = S(Screen.SIZE.seek), frac = v.frac, screen = self },
        HorizontalSpan:new{ width = S(8) },
        CenterContainer:new{ dimen = Geom:new{ w = tw, h = S(Screen.SIZE.seek) }, text(v.right, 13, false, tw, nil, mono(13)) },
    }
end

--- A tap on the strip: that point of the episode (when it's in the player and its length is known).
function Screen:seekToFrac(frac)
    local p, ep = Pod().current()
    if not (p and ep and ep.length) then return end
    p:seekTo(math.floor(math.max(0, math.min(1, frac)) * ep.length * 1000))
    self:refresh()
end

function Screen:nowBody(inner, avail, v)
    local SZ = Screen.SIZE
    local now, ep = v.now, v.ep
    local body = VerticalGroup:new{ align = "left" }
    local function add(w) if w then body[#body + 1] = w end end
    local function gap(px) add(VerticalSpan:new{ width = S(px) }) end
    if not ep then
        add(self:heading(inner, _("Listening")))
        gap(16)
        add(text(_("Nothing to listen to yet. Choose an episode on the Podcasts page."), 15, false, inner, GREY))
        self.live = nil
        return body
    end
    local state = now.now and (now.playing and _("playing") or _("paused")) or (now.s > 0 and _("to go on with") or _("next up"))
    local head = VerticalGroup:new{ align = "left",
        self:heading(inner, _("Listening"), text(state, 12, false, math.floor(inner * 0.4), GREY, mono(12))),
        VerticalSpan:new{ width = S(10) },
    }
    local names = VerticalGroup:new{ align = "left",
        text(ep.title or "?", 24, false, inner, nil, serif(24)),
        VerticalSpan:new{ width = S(4) },
        text(ep.show or "", 15, false, inner, GREY),
        text(Pod().leftText(ep, now.s) or "", 13, false, inner, GREY, mono(13)),
    }
    local strip = Spot:new{ self:liveStrip(v) }
    self.live = { key = v.key, left = v.left, right = v.right, spot = strip }
    local in_player = now.now == true
    local transport = self:keyRow(inner, {
        { label = "−15", letter = "X", callback = function() self:onBackKey() end },
        { icon = now.playing and "pause" or "play", letter = "C", dark = true, callback = function() self:onToggle() end },
        { label = "+30", letter = "V", callback = function() self:onAheadKey() end },
    }, S(SZ.transport))
    local more = self:keyRow(inner, {
        { label = _("Episode…"), callback = function() self.pod:openEpisode(ep) end },
        in_player and { label = _("Stop"), letter = "E", callback = function() self:onStopKey() end }
            or { label = _("From the start"), callback = function() Pod().play(self.plugin, ep, true); self:refresh() end },
    })
    local hint = Touch.keys() and text(_("C play / pause  ·  X 15 s back  ·  V 30 s on  ·  E stop"), 13, false, inner, GREY) or nil
    local fixed = head:getSize().h + names:getSize().h + strip:getSize().h + transport:getSize().h + more:getSize().h + S(12) * 4
        + (hint and (hint:getSize().h + S(6)) or 0) + S(8)
    local art_h = math.max(S(110), math.min(avail - fixed, math.floor(inner * 0.62)))
    add(head)
    add(self:set(inner, art_h - S(28), v)); gap(12)
    add(names); gap(12)
    local spare = avail - fixed - art_h
    if spare > 0 then add(VerticalSpan:new{ width = spare }) end
    add(strip); gap(12)
    add(transport); gap(12)
    add(more)
    if hint then gap(6); add(hint) end
    gap(8)
    return body
end

---------------------------------------------------------------- built and redrawn

function Screen:build()
    widgets()
    local sw, sh = self.dimen.w, self.dimen.h
    local margin = S(Screen.SIZE.margin)
    -- (the list may have moved between Podcasts and On this Kindle by itself: a Back row, a reload)
    if self.mode ~= "now" then self.mode = Screen.modeOf(self.pod.view) end
    local v = self:liveView()
    local top = CD().topRoom(Device:isTouchDevice(), S(1000) / 1000)
    local tabs = self:tabBar(sw)
    local avail = sh - top - tabs:getSize().h
    local body = self.mode == "now" and self:nowBody(v.inner, avail, v) or self:listBody(v.inner, avail, v)
    local spare = math.max(0, avail - body:getSize().h)
    self[1] = CD().withCorner(FrameContainer:new{
        background = WHITE, bordersize = 0, padding = 0, width = sw, height = sh,
        VerticalGroup:new{ align = "left",
            VerticalSpan:new{ width = top },
            FrameContainer:new{ bordersize = 0, padding = 0, padding_left = margin, background = WHITE, body },
            VerticalSpan:new{ width = spare },
            tabs,
        },
    }, sw, margin, function() self:closeKeep() end)
end

function Screen:refresh()
    if self.closed then return end
    self:build()
    UIManager:setDirty(self, "ui")
end

--- As the episode plays (the music player's tick): the times and the strip, every 30 s, where they are.
function Screen:refreshTime()
    if self.closed then return end
    local t = os.time()
    if t - (self.last_time_redraw or 0) < 30 then return end
    self.last_time_redraw = t
    local live, v = self.live, self:liveView()
    local spot = live and live.spot
    local region = spot and spot.dimen
    if not (region and region.x and live.key == v.key) then
        self:build(); UIManager:setDirty(self, Touch.liveRefresh())
        return
    end
    if v.left == live.left and v.right == live.right then return end
    local strip = live.make and live.make(v) or self:liveStrip(v)
    if not strip then return self:refresh() end
    local was, size = spot[1]:getSize(), strip:getSize()
    if was.w ~= size.w or was.h ~= size.h then
        self:build(); UIManager:setDirty(self, Touch.liveRefresh())
        return
    end
    spot[1] = strip
    live.left, live.right = v.left, v.right
    UIManager:setDirty(self, Touch.liveRefresh(), region)
end

---------------------------------------------------------------- used

--- Play / pause what's in the player; with nothing there, play the episode Listening shows.
function Screen:onToggle()
    local p = Pod().current()
    if p then
        p:toggle()
    else
        local now = self:nowState()
        if now and now.ep then Pod().play(self.plugin, now.ep) end
    end
    self:refresh()
    return true
end
function Screen:onToggleKey() return self:onToggle() end

function Screen:skip(seconds)
    local p, ep = Pod().current()
    if not p then return true end
    local ok, ms = pcall(p.position, p)
    local to = math.max(0, (ok and tonumber(ms) or 0) + seconds * 1000)
    if ep and ep.length then to = math.min(to, math.max(0, ep.length * 1000 - 1000)) end
    p:seekTo(to)
    self:refresh()
    return true
end
function Screen:onBackKey() return self:skip(-Pod().BACK) end
function Screen:onAheadKey() return self:skip(Pod().AHEAD) end

function Screen:onStopKey()
    local p = Pod().current()
    if p then p:stop() end
    self:refresh()
    return true
end

function Screen:onTabList() return self:setMode("list") end
function Screen:onTabKept() return self:setMode("kept") end
function Screen:onTabNow() return self:setMode("now") end

function Screen:onFocusMove(_arg, key)
    local dir = type(key) == "table" and key.key or key
    if self.mode == "now" then
        if dir == "Left" then return self:onBackKey() end
        if dir == "Right" then return self:onAheadKey() end
        return true
    end
    if dir == "Up" then return self:step(-1) end
    if dir == "Down" then return self:step(1) end
    if dir == "Left" then return self:turn(-1) end
    return self:turn(1)
end

function Screen:onFocusPress()
    if self.mode == "now" then return self:onToggle() end
    return self:choose()
end

--- Back: up a list; Listening → Podcasts; then close (what plays keeps playing).
function Screen:onClose()
    if self.mode == "now" then
        self.mode = Screen.modeOf(self.pod.view)
        self:refresh()
        return true
    end
    local kind = self.pod.view.kind
    if kind ~= "root" and kind ~= "downloaded" then return self.pod:go({ kind = "root" }) or true end
    if kind == "downloaded" and self.mode == "kept" then return self:setMode("list") end
    return self:closeKeep()
end

function Screen:closeKeep()
    UIManager:close(self, "full")
    return true
end

function Screen:onHome() return require("gzreader_tabs").goHome(self) end

function Screen:onPanel() return CD().openPanel(self.plugin, "Menu") end
function Screen:onPlayerSwipe(_arg, ges)
    if CD().pulledDown(ges, self.dimen.h) then return CD().openPanel(self.plugin, "pulled down") end
    return false
end

function Screen:onCloseWidget()
    self.closed = true
    self:freeArt()
    local pod = self.pod
    if pod then
        pod.closed = true
        if Pod().instance == pod then Pod().instance = nil end
    end
    if Screen.shown == self then Screen.shown = nil end
end

--- Open the player (the Podcasts tab, the widget board's card, the quick panel). opts.mode: the page
--- ("now": Listening). → the Pod object the lists are (its `screen`, its `menu` the stand-in).
function Screen.show(plugin, opts)
    opts = opts or {}
    local P = Pod()
    if Screen.shown and not Screen.shown.closed then
        local old = Screen.shown
        if opts.mode then old:setMode(opts.mode) end
        return old.pod
    end
    pcall(function() require("gzreader_tabs").closeOthers(P.TAB_ID) end)
    local pod = P.new(plugin)
    local connected = P.client(plugin):isConnected()
    pod.lists = connected and P.loadLists() or nil
    require("gzreader_music").listeners.podcasts = P.onPlayer
    local nav = setmetatable({ sel = 1, page = 1, perpage = 6, title = _("Podcasts"), item_table = {}, _gz_navbar_tab_id = P.TAB_ID }, Nav)
    pod.menu = nav
    nav.item_table = pod:items()
    local screen = Screen:new{ plugin = plugin, pod = pod, nav = nav, mode = opts.mode == "now" and "now" or "list" }
    nav.screen, nav.show_parent = screen, screen
    pod.screen = screen
    P.instance = pod
    Screen.shown = screen
    UIManager:show(screen)
    Log.info("podcasts: the player opened,", #nav.item_table, "lines, page", screen.mode)
    -- (nothing kept yet: fetched now, Wi-Fi turned on for it; otherwise only when Wi-Fi is on)
    if connected and P.available() and not P.noWifi() then pod:refresh(pod.lists == nil) end
    return pod
end

return Screen
