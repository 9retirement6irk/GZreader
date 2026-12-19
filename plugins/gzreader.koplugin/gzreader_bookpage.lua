--[[--
A Grimmory book's page (the Grimmory tab, a book not on the Kindle yet), the
whole screen: ‹ Back; its cover beside its title, subtitle, authors, series,
stars (the rating others gave it) and the server it's on in a pill; "Not on
this device" with its format and size over a black Download button and
Download & open; a row of facts (published, language, pages, file) between two
rules; its description (scrolls: page keys, a swipe); its genres as pills. A
BookOrbit book with its own narration has a choice over the buttons: With
narration or Book only, each with its size (gzreader_narratedopen.lua). At the
foot, the books that go with it (gzreader_related.lua): More in series, By
author, Similar, each offered only when the server has some; a row of covers
under the one chosen; a tap on a cover opens that book (its page, or the book
when it's on the device).

What the list already has shows at once; the rest (description, genres,
rating…) comes from Grimmory's book page (/api/v1/app/books/{id}) in the
background, and the cover from the Kindle's cache (the one the list
shows) or Grimmory.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FocusManager = require("ui/widget/focusmanager")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local BookPage = FocusManager:extend{ name = "gzreader book page", modal = true, covers_fullscreen = true, browser = nil, book = nil, detail = nil }

---------------------------------------------------------------- what it says (pure: run_tests.lua)

local function thousands(n)
    local s = tostring(math.floor(n))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- The book's genres one by one, sorted, none twice ({ "Adventure", "Fantasy" }). Pure.
function BookPage.tags(detail)
    local cats, seen_cat = {}, {}
    if type(detail) == "table" and type(detail.categories) == "table" then
        for _k, c in pairs(detail.categories) do
            -- (one entry may hold several: "Audiobook;Nonfiction;Technology")
            for one in (type(c) == "string" and c or ""):gmatch("[^;|]+") do
                one = one:gsub("^%s+", ""):gsub("%s+$", "")
                if one ~= "" and not seen_cat[one:lower()] then seen_cat[one:lower()] = true; cats[#cats + 1] = one end
            end
        end
    end
    table.sort(cats)
    return cats
end

--- The rating others gave it, as stars: { stars = "★★★★☆", says = "4.12 · 1,234 ratings" }, or nil with none. Pure.
function BookPage.stars(detail)
    detail = detail or {}
    local cr = type(detail.communityRating) == "table" and detail.communityRating or {}
    local r = tonumber(detail.goodreadsRating)
    local count = tonumber(detail.goodreadsReviewCount)
    if not (r and r > 0) then r, count = tonumber(cr.rating), tonumber(cr.count) end
    if not (r and r > 0) then return nil end
    local full = math.max(0, math.min(5, math.floor(r + 0.5)))
    return { stars = string.rep("\u{2605}", full) .. string.rep("\u{2606}", 5 - full),
        says = string.format("%.2f", r) .. (count and count > 0 and (" · " .. T(_("%1 ratings"), thousands(count))) or "") }
end

BookPage.LANGUAGES = { en = _("English"), es = _("Spanish"), fr = _("French"), de = _("German"), it = _("Italian"), pt = _("Portuguese"),
    nl = _("Dutch"), sv = _("Swedish"), da = _("Danish"), no = _("Norwegian"), fi = _("Finnish"), pl = _("Polish"), ru = _("Russian"),
    ja = _("Japanese"), zh = _("Chinese"), ko = _("Korean"), ar = _("Arabic"), tr = _("Turkish"), el = _("Greek"), he = _("Hebrew") }

--- The row of facts between the rules: { { value, label } … }, four at most: when it was published, its
--- language, how long, its file. Only what's known. Pure.
function BookPage.cells(book, detail)
    detail = detail or {}
    local out = {}
    local year = type(detail.publishedDate) == "string" and detail.publishedDate:match("^(%d%d%d%d)")
    if year then out[#out + 1] = { value = year, label = _("Published") } end
    local lang = type(detail.language) == "string" and detail.language:gsub("%s", "") or ""
    if lang ~= "" then
        out[#out + 1] = { value = BookPage.LANGUAGES[lang:lower():match("^%a+") or ""] or lang, label = _("Language") }
    end
    local pages = tonumber(detail.pageCount)
    if pages and pages > 0 then out[#out + 1] = { value = tostring(pages), label = _("Pages") } end
    local file = BookPage.fileLine(book)
    if file then out[#out + 1] = { value = file, label = type(detail.publisher) == "string" and detail.publisher ~= "" and detail.publisher or _("File") } end
    return out
end

--- The book's file, short: "EPUB · 4.2 MB"; nil when the list says neither. Pure.
function BookPage.fileLine(book)
    local bits = {}
    if type(book.primaryFileType) == "string" then bits[#bits + 1] = book.primaryFileType:upper() end
    local kb = tonumber(book.fileSizeKb)
    if kb then bits[#bits + 1] = kb >= 1024 and string.format("%.1f MB", kb / 1024) or T("%1 KB", kb) end
    return #bits > 0 and table.concat(bits, " · ") or nil
end

--- The lines under the title: { subtitle, authors, series, rating, genres, facts }.
function BookPage.facts(book, detail)
    detail = detail or {}
    local out = {}
    local sub = detail.subtitle
    if type(sub) == "string" and sub ~= "" then out.subtitle = sub end
    local authors = type(book.authors) == "table" and book.authors or detail.authors
    if type(authors) == "table" and #authors > 0 then out.authors = table.concat(authors, ", ") end
    local series = book.seriesName or detail.seriesName
    if type(series) == "string" and series ~= "" then
        local n = tonumber(book.seriesNumber or detail.seriesNumber)
        out.series = n and T(_("Book %1 of %2"), (n == math.floor(n)) and string.format("%d", n) or tostring(n), series) or series
    end
    local r = tonumber(detail.goodreadsRating)
    if r and r > 0 then
        local count = tonumber(detail.goodreadsReviewCount)
        out.rating = T(_("Goodreads ★ %1"), string.format("%.2f", r))
            .. (count and count > 0 and (" · " .. T(_("%1 ratings"), thousands(count))) or "")
    end
    -- (BookOrbit: the community rating it fetched, from Goodreads, Hardcover…)
    local cr = type(detail.communityRating) == "table" and detail.communityRating
    if not out.rating and cr and tonumber(cr.rating) and tonumber(cr.rating) > 0 then
        local count = tonumber(cr.count)
        out.rating = T(_("%1 ★ %2"), cr.provider or "", string.format("%.2f", tonumber(cr.rating)))
            .. (count and count > 0 and (" · " .. T(_("%1 ratings"), thousands(count))) or "")
    end
    local cats = BookPage.tags(detail)
    if #cats > 0 then
        local shown = {}
        for i = 1, math.min(4, #cats) do shown[i] = cats[i] end
        out.genres = table.concat(shown, " · ") .. (#cats > 4 and " …" or "")
    end
    local facts = {}
    local pages = tonumber(detail.pageCount)
    if pages and pages > 0 then facts[#facts + 1] = T(_("%1 pages"), pages) end
    local year = type(detail.publishedDate) == "string" and detail.publishedDate:match("^(%d%d%d%d)")
    if year then facts[#facts + 1] = year end
    if type(detail.publisher) == "string" and detail.publisher ~= "" then facts[#facts + 1] = detail.publisher end
    if type(book.primaryFileType) == "string" then facts[#facts + 1] = book.primaryFileType:upper() end
    local kb = tonumber(book.fileSizeKb)
    if kb then facts[#facts + 1] = kb >= 1024 and string.format("%.1f MB", kb / 1024) or T("%1 KB", kb) end
    if #facts > 0 then out.facts = table.concat(facts, " · ") end
    -- the audiobook: how long, who reads it
    local ai = type(detail.audio) == "table" and detail.audio
    if ai then
        local bits = { _("Audiobook") }
        local ms = tonumber(ai.durationMs)
        if ms and ms > 0 then
            local mins = math.floor(ms / 60000 + 0.5)
            bits[#bits + 1] = mins >= 60 and T(_("%1 h %2 min"), math.floor(mins / 60), mins % 60) or T(_("%1 min"), mins)
        end
        if type(ai.narrator) == "string" and ai.narrator ~= "" then bits[#bits + 1] = T(_("read by %1"), ai.narrator) end
        out.audio = table.concat(bits, " · ")
    end
    return out
end

--- The choices over the page's buttons: { { id, label } … } and which is chosen first.
--- A book that has an audiobook too (`audio`): narrated book (when its EPUB has narration),
--- ebook only, audiobook only, with their sizes (gzreader_narratedopen.lua); an audiobook
--- with no ebook: none (it's the audiobook); a narrated book alone: with narration or
--- book only; another: none.
function BookPage.choices(narr, audio, audio_bytes, has_ebook, start)
    local Open = require("gzreader_narratedopen")
    -- An ebook needs no format picker without playback. An audiobook opened
    -- on its own isn't an ebook unless the server confirms a companion file.
    if not Open.sound() and (start ~= "audio" or has_ebook == true) then
        return {}, narr and narr.has and "audioless_epub" or nil
    end
    local list = {}
    if audio then
        if has_ebook ~= true then return {}, "audio" end
        for _i, c in ipairs(Open.bothChoices(narr, audio_bytes)) do
            list[#list + 1] = { id = c.how == "narrated" and "original" or c.how == "ebook" and "ebook" or "audio", label = c.label }
        end
        if start == "audio" then table.insert(list, 1, table.remove(list)) end
        return list, list[1].id
    end
    if narr and narr.has then
        for _i, c in ipairs(Open.pageChoices(narr)) do list[#list + 1] = { id = c.variant, label = c.label } end
        return list, "original"
    end
    return list, nil
end

--- The description as text (Grimmory keeps it as HTML).
function BookPage.description(detail)
    local html = type(detail) == "table" and detail.description
    if type(html) ~= "string" or html == "" then return nil end
    local ok, AB = pcall(require, "gzreader_audiobook")
    if ok and AB.plainText then return AB.plainText(html) end
    return (html:gsub("<[^>]+>", ""))
end

---------------------------------------------------------------- the cover

--- The book's cover as an image widget fitting cw x ch, or nil: the one the
--- Grimmory tab's list already shows (gzreader_covers.lua's cache: until
--- now the page looked only in a cache of its own, kept by the old download
--- box, and showed no cover when that fetch didn't come back), else that old
--- cache.
function BookPage.coverImage(book, cw, ch)
    local ok, img = pcall(function()
        local ImageWidget = require("ui/widget/imagewidget")
        local Covers = require("gzreader_covers")
        if book.id ~= nil and Covers.state(book.id) == "have" then
            local bb = Covers.image(book.id, nil, cw, ch)
            -- (a copy: Covers may let its own go while the page is open, when
            -- the list behind it draws other covers)
            if bb then return ImageWidget:new{ image = bb:copy(), image_disposable = true } end
        end
        local thumb = require("gzreader_browser").thumbPath(book)
        if lfs.attributes(thumb, "size") then
            return ImageWidget:new{ file = thumb, width = cw, height = ch, scale_factor = 0, file_do_cache = false }
        end
    end)
    if ok then return img end
    require("gzreader_log").warn("book page cover:", tostring(img))
    return nil
end

---------------------------------------------------------------- the page

function BookPage:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local back = Device.input and Device.input.group and Device.input.group.Back or "Back"
    -- (added to FocusManager's keys, not instead of them: until 1.23.10 the
    -- 5-way's arrows and Press did nothing here, so a Kindle with keys
    -- couldn't press Download)
    self.key_events = self.key_events or {}
    self.key_events.Close = { { back } }
    self.key_events.ScrollDown = { { Device.input and Device.input.group and Device.input.group.PgFwd or "RPgFwd" } }
    self.key_events.ScrollUp = { { Device.input and Device.input.group and Device.input.group.PgBack or "RPgBack" } }
    -- (the whole screen: a swipe to the right goes back, as ‹ Back and the Back key do)
    self.ges_events = {
        SwipeBack = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    self:build()
end

--- A button as a pill: black with white words (the one to press), or white with a line round it.
--- → what to draw (the button in a ring that's black while the 5-way is on it), and the button.
function BookPage:pill(text, width, dark, callback)
    local Button = require("ui/widget/button")
    local gap = S(3) + S(2)
    local btn = Button:new{ text = text, width = width - 2 * gap, radius = S(22), padding_v = S(9), text_font_size = 16,
        bordersize = dark and 0 or S(2), background = dark and Blitbuffer.COLOR_BLACK or nil, callback = callback, show_parent = self }
    if dark and btn.label_widget then btn.label_widget.fgcolor = Blitbuffer.COLOR_WHITE end
    local ring = FrameContainer:new{ padding = S(3), bordersize = S(2), margin = 0, radius = S(26), color = Blitbuffer.COLOR_WHITE, btn }
    -- (not the button's own way, turned inside out: a black button would go white)
    local page = self
    local function mark(on)
        ring.color = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
        UIManager:setDirty(page, function() return "fast", ring.dimen end)
        return true
    end
    function btn:onFocus() return mark(true) end
    function btn:onUnfocus() return mark(false) end
    return ring, btn
end

--- Something in the foot's row that's tapped (or pressed with the 5-way on it): a ring round it
--- that's black while the 5-way is there.
local Cell = InputContainer:extend{ callback = nil, page = nil }
function Cell:init()
    self.ring = FrameContainer:new{ padding = S(2), bordersize = S(2), margin = 0, radius = self.radius or S(6), color = Blitbuffer.COLOR_WHITE, self.inner }
    self[1] = self.ring
    self.dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 }
    self.ges_events = { TapCell = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
end
function Cell:getSize() return self.ring:getSize() end
function Cell:paintTo(bb, x, y)
    local s = self.ring:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    self.ring:paintTo(bb, x, y)
end
function Cell:onTapCell()
    if self.callback then self.callback() end
    return true
end
function Cell:mark(on)
    self.ring.color = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
    UIManager:setDirty(self.page, function() return "fast", self.dimen end)
    return true
end
--- (the 5-way's mark is the ring: what's inside isn't told, or a button there would turn itself inside out)
function Cell:handleEvent(event)
    if event.handler == "onFocus" then return self:mark(true) end
    if event.handler == "onUnfocus" then return self:mark(false) end
    return InputContainer.handleEvent(self, event)
end
BookPage.Cell = Cell

--- The foot: the sections' names as pills (the one showing black), and under them a row of that
--- section's covers with their titles (`compact`: smaller covers, no titles), › for the next ones
--- when they don't all fit. → the widget and its rows for the 5-way, or nil with nothing to offer.
function BookPage:relatedStrip(inner, compact)
    local sections = self.related
    if type(sections) ~= "table" or #sections == 0 then return nil end
    local Related = require("gzreader_related")
    local TextWidget = require("ui/widget/textwidget")
    local Button = require("ui/widget/button")
    local cur = sections[1]
    for _i, sec in ipairs(sections) do if sec.id == self.rel_tab then cur = sec end end
    self.rel_tab = cur.id
    -- the names
    local tabs = HorizontalGroup:new{ align = "center" }
    local tab_row = {}
    for i, sec in ipairs(sections) do
        local on = sec.id == cur.id
        local btn = Button:new{ text = sec.label, radius = S(15), padding_v = S(4), padding_h = S(12), text_font_size = 14, text_font_bold = on,
            bordersize = on and 0 or S(2), background = on and Blitbuffer.COLOR_BLACK or nil, show_parent = self,
            callback = function()
                if self.rel_tab == sec.id then return end
                self.rel_tab, self.rel_page = sec.id, 1
                self.focus_want = { i, "tabs" }
                self:refresh()
            end }
        if on and btn.label_widget then btn.label_widget.fgcolor = Blitbuffer.COLOR_WHITE end
        local cell = Cell:new{ inner = btn, page = self, callback = btn.callback, radius = S(19) }
        if i > 1 then tabs[#tabs + 1] = HorizontalSpan:new{ width = S(4) } end
        tabs[#tabs + 1] = cell
        tab_row[#tab_row + 1] = cell
    end
    -- its covers
    local cw = compact and S(56) or S(78)
    local ch = math.floor(cw * 1.5)
    local gap = S(6)
    local cell_w = cw + 2 * S(4)
    local more_w = S(40)
    local fit = math.max(1, math.floor((inner + gap) / (cell_w + gap)))
    if #cur.books > fit then fit = math.max(1, math.floor((inner - more_w) / (cell_w + gap))) end
    local first, last, pages, page = Related.window(#cur.books, fit, self.rel_page)
    self.rel_page = page
    local row = HorizontalGroup:new{ align = "top" }
    local cover_row = {}
    local plugin = self.browser and self.browser.plugin
    for i = first, last do
        local b = cur.books[i]
        local art
        local ok, bb = pcall(function()
            local Covers = require("gzreader_covers")
            return Covers.state(b.id) == "have" and Covers.image(b.id, nil, cw, ch) or nil
        end)
        if ok and bb then
            art = CenterContainer:new{ dimen = Geom:new{ w = cw, h = ch },
                require("ui/widget/imagewidget"):new{ image = bb:copy(), image_disposable = true } }
        else
            art = FrameContainer:new{ width = cw, height = ch, padding = 0, bordersize = 1, background = Blitbuffer.COLOR_LIGHT_GRAY,
                CenterContainer:new{ dimen = Geom:new{ w = cw - 2, h = ch - 2 },
                    TextBoxWidget:new{ text = b.title or "?", face = Font:getFace("cfont", 10), width = cw - S(8), alignment = "center",
                        height = ch - S(10), height_adjust = true, height_overflow_show_ellipsis = true, bgcolor = Blitbuffer.COLOR_LIGHT_GRAY } } }
        end
        local col = VerticalGroup:new{ align = "left", art }
        if not compact then
            local here = plugin and plugin.localPathFor and plugin:localPathFor(b.id)
            col[#col + 1] = TextWidget:new{ text = (here and "\u{2713} " or "") .. Related.caption(cur.id, b), face = Font:getFace("cfont", 11),
                max_width = cw, fgcolor = Blitbuffer.COLOR_DARK_GRAY }
        end
        local cell = Cell:new{ inner = col, page = self, callback = function() self:openRelated(b) end }
        if #row > 0 then row[#row + 1] = HorizontalSpan:new{ width = gap } end
        row[#row + 1] = cell
        cover_row[#cover_row + 1] = cell
    end
    if pages > 1 then
        local nxt = Button:new{ text = "\u{203A}", width = more_w - S(12), radius = S(15), padding_v = S(10), text_font_size = 18, bordersize = S(2),
            show_parent = self, callback = function()
                self.rel_page = page % pages + 1
                self.focus_want = { "last", "covers" }
                self:refresh()
            end }
        local cell = Cell:new{ inner = nxt, page = self, callback = nxt.callback, radius = S(19) }
        row[#row + 1] = HorizontalSpan:new{ width = gap }
        row[#row + 1] = CenterContainer:new{ dimen = Geom:new{ w = cell:getSize().w, h = ch }, cell }
        cover_row[#cover_row + 1] = cell
    end
    return VerticalGroup:new{ align = "left", tabs, VerticalSpan:new{ width = S(6) }, row }, { tab_row, cover_row }
end

--- A cover at the foot tapped: that book. On the device: this page closes and the book opens; not
--- yet: its own page over this one (Back comes back here).
function BookPage:openRelated(b)
    local browser = self.browser
    if not (browser and browser.onBook) then return true end
    local plugin = browser.plugin
    if plugin and plugin.localPathFor and plugin:localPathFor(b.id) then UIManager:close(self) end
    require("gzreader_log").info("book page: a related book opened from", tostring(self.rel_tab))
    browser:onBook(b)
    return true
end

function BookPage:build()
    local book = self.book
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad = S(16)
    local inner = sw - 2 * pad
    local LineWidget = require("ui/widget/linewidget")
    local TextWidget = require("ui/widget/textwidget")
    local function rule() return LineWidget:new{ dimen = Geom:new{ w = inner, h = math.max(1, S(1)) }, background = Blitbuffer.COLOR_GRAY } end
    -- ‹ Back
    local Button = require("ui/widget/button")
    local back = Button:new{ text = "\u{2039}  " .. _("Back"), bordersize = 0, padding_h = 0, text_font_size = 16, align = "left",
        callback = function() self:onClose() end, show_parent = self }
    -- the cover beside what it is
    local cw = math.min(S(190), math.floor(inner * 0.3))
    local ch = math.floor(cw * 1.5)
    local cover
    local img = BookPage.coverImage(book, cw, ch)
    if img then cover = FrameContainer:new{ padding = 0, bordersize = 1, color = Blitbuffer.COLOR_DARK_GRAY, img } end
    cover = cover or FrameContainer:new{ width = cw, height = ch, padding = 0, bordersize = 1, background = Blitbuffer.COLOR_LIGHT_GRAY,
        CenterContainer:new{ dimen = Geom:new{ w = cw - 2, h = ch - 2 },
            TextBoxWidget:new{ text = book.title or "?", face = Font:getFace("cfont", 12), width = cw - S(12), alignment = "center",
                bgcolor = Blitbuffer.COLOR_LIGHT_GRAY } } }
    local rw = inner - cover:getSize().w - S(16)
    local info = BookPage.facts(book, self.detail)
    if self.audio then info.audio = BookPage.facts(book, { audio = self.audio_info or {} }).audio end
    local col = VerticalGroup:new{ align = "left" }
    local function add(widget, gap)
        if not widget then return end
        if #col > 0 then col[#col + 1] = VerticalSpan:new{ width = S(gap or 4) } end
        col[#col + 1] = widget
    end
    local function line(text, size, opts)
        if not text then return end
        opts = opts or {}
        add(TextBoxWidget:new{ text = text, face = Font:getFace("cfont", size), bold = opts.bold, width = rw,
            fgcolor = opts.gray and Blitbuffer.COLOR_DARK_GRAY or nil,
            height = opts.lines and math.floor(opts.lines * size * 1.5 * Screen:getDPI() / 160) or nil,
            height_adjust = true, height_overflow_show_ellipsis = true }, opts.gap)
    end
    line(book.title or "?", 21, { bold = true, lines = 3 })
    line(info.subtitle, 14, { gray = true, lines = 2 })
    line(info.authors, 15, { gap = 2, lines = 2 })
    line(info.series, 13, { gray = true })
    -- its stars, and the server it's on in a pill at the right
    local server = require("gzreader_servername").fix("Grimmory")
    local plate = FrameContainer:new{ bordersize = S(2), radius = S(14), padding = S(4), padding_left = S(10), padding_right = S(10), margin = 0,
        TextWidget:new{ text = server, face = Font:getFace("cfont", 12), bold = true, max_width = math.floor(rw * 0.45) } }
    local stars = BookPage.stars(self.detail)
    local row = HorizontalGroup:new{ align = "center" }
    local row_w = 0 -- (kept by hand: a group asked its size before it's whole keeps the wrong one)
    if stars then
        local sw_ = TextWidget:new{ text = stars.stars, face = Font:getFace("cfont", 17) }
        -- (a colour screen: the stars in their gold)
        row[#row + 1] = require("gzreader_tint").inked(sw_, require("gzreader_tint").named("star"))
        row_w = sw_:getSize().w
        local room = rw - row_w - plate:getSize().w - S(14)
        if room > S(50) then
            local says = TextWidget:new{ text = stars.says, face = Font:getFace("cfont", 12), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = room }
            row[#row + 1] = HorizontalSpan:new{ width = S(6) }
            row[#row + 1] = says
            row_w = row_w + S(6) + says:getSize().w
        end
    end
    row[#row + 1] = HorizontalSpan:new{ width = math.max(S(6), rw - row_w - plate:getSize().w) }
    row[#row + 1] = plate
    add(row, 8)
    -- the buttons
    local Download = require("gzreader_download")
    local busy = Download.active ~= nil
    local usb = require("gzreader_net").usb
    local choices, first = BookPage.choices(self.narr, self.audio, self.audio_bytes, self.has_ebook, self.start)
    -- (what the page starts on, until a choice is tapped: it can change as the details come in)
    if not self.user_chosen then self.chosen = first end
    local is_audio = self.chosen == "audio"
    if is_audio then busy = false end -- (an audiobook downloads on its own)
    if usb then busy = false end
    line(busy and T(_("Queued behind another download (%1 waiting)"), #Download.queue) or _("Not on this device"), 15, { bold = true, gap = 12, lines = 2 })
    line(BookPage.fileLine(book), 13, { gray = true, gap = 0 })
    line(info.audio, 13, { gray = true, gap = 0, lines = 2 })
    local layout = {}
    if not usb and #choices > 0 then
        -- which copy, over the download buttons: one under another
        local rows = {}
        for _i, c in ipairs(choices) do
            rows[#rows + 1] = { { text = (self.chosen == c.id and "● " or "○ ") .. c.label, align = "left", font_size = 15, font_bold = self.chosen == c.id, callback = function()
                self.chosen, self.user_chosen = c.id, true
                self:refresh()
            end } }
        end
        self.buttontable = ButtonTable:new{ width = rw, buttons = rows, zero_sep = true, show_parent = self }
        for _i, r in ipairs(self.buttontable.layout or {}) do layout[#layout + 1] = r end
        self.buttontable.layout = nil
        add(self.buttontable, 6)
    else
        self.buttontable = nil
    end
    -- (no Wi-Fi: the next sync with the computer brings it: gzreader_usbsync.lua)
    local main, main_btn = self:pill(usb and _("Add to sync queue") or busy and _("Add to queue") or _("Download"), rw, true, function() self:download(false) end)
    add(main, 8)
    layout[#layout + 1] = { main_btn }
    if not usb and not busy then
        local second, second_btn = self:pill(is_audio and _("Download & listen") or _("Download & open"), rw, false, function() self:download(true) end)
        add(second, 0)
        layout[#layout + 1] = { second_btn }
    end
    local head = HorizontalGroup:new{ align = "top", cover, HorizontalSpan:new{ width = S(16) }, col }
    -- the facts, between two rules
    local cells = BookPage.cells(book, self.detail)
    local facts_row
    if #cells > 0 then
        local n = math.min(#cells, inner >= S(520) and 4 or 3)
        local cell_w = math.floor((inner - (n - 1) * S(17)) / n)
        local hg = HorizontalGroup:new{ align = "center" }
        for i = 1, n do
            if i > 1 then
                hg[#hg + 1] = HorizontalSpan:new{ width = S(8) }
                hg[#hg + 1] = LineWidget:new{ dimen = Geom:new{ w = math.max(1, S(1)), h = S(38) }, background = Blitbuffer.COLOR_GRAY }
                hg[#hg + 1] = HorizontalSpan:new{ width = S(8) }
            end
            hg[#hg + 1] = VerticalGroup:new{ align = "left",
                TextWidget:new{ text = cells[i].value, face = Font:getFace("cfont", 15), bold = true, max_width = cell_w },
                TextWidget:new{ text = cells[i].label, face = Font:getFace("cfont", 12), fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = cell_w },
                HorizontalSpan:new{ width = cell_w } }
        end
        facts_row = VerticalGroup:new{ align = "left", rule(), VerticalSpan:new{ width = S(8) }, hg, VerticalSpan:new{ width = S(8) }, rule() }
    end
    -- its genres, as pills: as many as fit on one line, then how many more
    local tags = BookPage.tags(self.detail)
    local tag_row
    if #tags > 0 then
        tag_row = HorizontalGroup:new{ align = "center" }
        local used_w, shown = 0, 0
        local function tag(text, plain)
            return FrameContainer:new{ bordersize = plain and 0 or S(2), radius = S(15), padding = S(5), padding_left = S(12), padding_right = S(12), margin = 0,
                -- (a colour screen: a genre's name in the accent)
                require("gzreader_tint").inked(TextWidget:new{ text = text, face = Font:getFace("cfont", 13), fgcolor = plain and Blitbuffer.COLOR_DARK_GRAY or nil, max_width = math.floor(inner * 0.5) },
                    not plain and require("gzreader_tint").accent() or nil) }
        end
        for i, name in ipairs(tags) do
            local w = tag(name)
            local more = i < #tags and S(46) or 0
            if used_w + w:getSize().w + more > inner then w:free(); break end
            if shown > 0 then tag_row[#tag_row + 1] = HorizontalSpan:new{ width = S(8) } end
            tag_row[#tag_row + 1] = w
            used_w, shown = used_w + w:getSize().w + S(8), shown + 1
        end
        if shown < #tags then tag_row[#tag_row + 1] = tag("+" .. (#tags - shown), true) end
    end
    -- the books that go with it, at the foot (small when the screen is short of room)
    local fixed = 2 * pad + back:getSize().h + S(6) + head:getSize().h + S(14)
        + (facts_row and facts_row:getSize().h + S(12) or 0) + (tag_row and tag_row:getSize().h + S(12) or 0)
    local dl_row = math.max(1, #layout - ((not usb and not busy) and 1 or 0))
    local strip, strip_rows = self:relatedStrip(inner, false)
    if strip and sh - fixed - strip:getSize().h - S(12) < S(110) then
        if strip.free then pcall(strip.free, strip) end
        strip, strip_rows = self:relatedStrip(inner, true)
    end
    local tabs_at, covers_at
    if strip then
        layout[#layout + 1] = strip_rows[1]; tabs_at = #layout
        layout[#layout + 1] = strip_rows[2]; covers_at = #layout
    end
    -- the description takes the rest
    local desc = BookPage.description(self.detail)
    if not desc then
        desc = require("gzreader_servername").fix(self.detail and _("No description in Grimmory.") or (self.failed and _("Couldn't get the description from Grimmory.") or _("Getting the description…")))
    end
    local used = fixed + (strip and strip:getSize().h + S(12) or 0)
    local dh = math.max(S(60), sh - used)
    -- (a short description is as tall as it is: its genres come right under it)
    local probe = TextBoxWidget:new{ text = desc, face = Font:getFace("cfont", 15), width = inner - S(20) }
    dh = math.min(dh, probe:getSize().h + S(4))
    probe:free()
    self.desc = ScrollTextWidget:new{ text = desc, face = Font:getFace("cfont", 15), width = inner, height = dh,
        dialog = self, justified = false }
    local body = VerticalGroup:new{ align = "left", back, VerticalSpan:new{ width = S(6) }, head, VerticalSpan:new{ width = S(14) } }
    if facts_row then
        body[#body + 1] = facts_row
        body[#body + 1] = VerticalSpan:new{ width = S(12) }
    end
    body[#body + 1] = self.desc
    if tag_row then
        body[#body + 1] = VerticalSpan:new{ width = S(12) }
        body[#body + 1] = tag_row
    end
    if strip then
        body[#body + 1] = VerticalSpan:new{ width = S(12) }
        body[#body + 1] = strip
    end
    self.frame = FrameContainer:new{ width = sw, height = sh, padding = pad, bordersize = 0, background = Blitbuffer.COLOR_WHITE, body }
    self[1] = self.frame
    self.layout = layout
    -- (the 5-way starts on Download, under any choice of copy)
    -- (…or stays on the foot's row when one of its keys drew the page again)
    local want = self.focus_want
    self.focus_want = nil
    if want and want[2] == "tabs" and tabs_at then
        self:moveFocusTo(math.min(tonumber(want[1]) or 1, #layout[tabs_at]), tabs_at, FocusManager.FOCUS_ONLY_ON_NT)
    elseif want and want[2] == "covers" and covers_at then
        self:moveFocusTo(#layout[covers_at], covers_at, FocusManager.FOCUS_ONLY_ON_NT)
    else
        self:moveFocusTo(1, dl_row, FocusManager.FOCUS_ONLY_ON_NT)
    end
end

function BookPage:refresh()
    if self.closed then return end
    -- (the cover drawn before: its copy let go)
    if self[1] and self[1].free then pcall(self[1].free, self[1]) end
    self:build()
    -- (the whole screen: a FrameContainer's dimen is its content's size, not the width and height it
    -- paints, so a page shorter than the screen left what was under it showing below its last row)
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function BookPage:download(open)
    UIManager:close(self)
    local b = self.browser
    local book = self.book
    local Open = require("gzreader_narratedopen")
    if self.chosen == "audio" and self.audio then
        -- the audiobook: downloaded, and played when asked
        if open then return Open.downloadAudio(b.plugin, self.audio) end
        local AB = require("gzreader_audiobook")
        return require("ui/network/manager"):runWhenOnline(function()
            AB.download(b.plugin, self.audio, function(got, err) if not got then b.plugin:showError(err) end end)
        end)
    end
    if self.narr and self.narr.has then
        -- (the copy chosen on the page: not asked again)
        book = Open.asVariant(book, self.narr, self.chosen == "original" and "original" or "audioless_epub")
    end
    if open then
        b.plugin:downloadAndOpen(book, b.menu)
    else
        b.plugin:downloadAndOpen(book, b.menu, { no_open = true })
    end
    if require("gzreader_download").isQueued(book.id) then b:markQueued(book) end
end

function BookPage:onScrollDown() if self.desc then self.desc:onScrollDown() end; return true end
function BookPage:onScrollUp() if self.desc then self.desc:onScrollUp() end; return true end

function BookPage:onSwipeBack(_arg, ges)
    if not (ges and ges.direction == "east") then return false end -- (up and down: the description's)
    return self:onClose()
end

function BookPage:onClose()
    UIManager:close(self)
    return true
end

function BookPage:onCloseWidget()
    self.closed = true
    UIManager:setDirty(nil, function() return "ui", self.dimen end)
end

--- Show `book`'s page; fetch its details and cover. opts.audio: its audiobook (the
--- audiobook's summary, as Audiobook.choose takes it): the page offers it too;
--- opts.start = "audio": the audiobook chosen to begin with (the Audiobooks page).
function BookPage.show(browser, book, opts)
    opts = opts or {}
    local page = BookPage:new{ browser = browser, book = book, audio = opts.audio, start = opts.start,
        audio_bytes = opts.audio and tonumber(opts.audio.fileSizeKb) and opts.audio.fileSizeKb * 1024 or nil }
    UIManager:show(page, "ui") -- (the whole screen at once, not only where the page has words)
    if book.id and browser.api then
        -- (the list opens from what's saved on the Kindle, so Wi-Fi may be off:
        -- on first, as the rest of the Grimmory tab does)
        require("gzreader_net").run(function() BookPage.fetch(page, browser, book) end,
            { reason = "a book's details", usb = true })
    end
    return page
end

--- The book's details and, if it isn't on the Kindle yet, its cover.
function BookPage.fetch(page, browser, book)
    if page.closed then return end
    local Async = require("gzreader_async")
    Async.call(browser.api, "getBookDetail", { book.id }, function(detail)
        if page.closed then return end
        if type(detail) == "table" then page.detail = detail else page.failed = true end
        if type(detail) == "table" and detail.has_ebook ~= nil then page.has_ebook = detail.has_ebook end
        page:refresh()
        BookPage.fetchRelated(page, browser, book)
    end)
    -- its audiobook: how big, how long, who reads it
    if page.audio and browser.api.audiobookInfo and not page.audio.plex then
        Async.run(browser.api, function(api) return api:audiobookInfo(page.audio.id) end, function(info)
            if page.closed or type(info) ~= "table" then return end
            page.audio_info = { durationMs = info.durationMs, narrator = info.narrator }
            if tonumber(info.totalSizeBytes) and info.totalSizeBytes > 0 then page.audio_bytes = info.totalSizeBytes end
            page:refresh()
        end, "audiobook info")
    end
    -- BookOrbit: does it have its own narration? (the choice and the sizes)
    if browser.api.readAloudChoices and not require("gzreader_net").usb then
        Async.run(browser.api, function(api) return api:readAloudChoices(book.id) end, function(info)
            if page.closed or type(info) ~= "table" or not info.has then return end
            page.narr = info
            page:refresh()
        end, "read-aloud choices")
    end
    -- not on the Kindle yet: into the list's cover cache (the list then
    -- has it too)
    local Covers = require("gzreader_covers")
    if not book.id then return end
    if Covers.state(book.id) == "missing" and not lfs.attributes(require("gzreader_browser").thumbPath(book), "size") then
        Async.call(browser.api, "downloadThumbnail", { book.id, Covers.path(book.id) }, function(ok)
            if ok and not page.closed then page:refresh() end
        end)
    end
end

--- The books that go with it (after its details: they can name its series and authors), then
--- the covers of those that aren't on the Kindle yet.
function BookPage.fetchRelated(page, browser, book)
    if page.closed or page.related_asked or not (browser.api and book.id) then return end
    page.related_asked = true
    local Related = require("gzreader_related")
    local d = type(page.detail) == "table" and page.detail or {}
    local about = { id = book.id, seriesName = book.seriesName or d.seriesName,
        authors = (type(book.authors) == "table" and #book.authors > 0) and book.authors or d.authors }
    require("gzreader_async").run(browser.api, function(api) return Related.gather(api, about) end, function(lists)
        if page.closed or type(lists) ~= "table" then return end
        page.related = Related.sections(lists, book)
        local count, wanted = 0, {}
        for _i, sec in ipairs(page.related) do
            count = count + #sec.books
            for _j, b in ipairs(sec.books) do wanted[#wanted + 1] = { id = b.id } end
        end
        require("gzreader_log").info("book page: related books,", #page.related, "sections,", count, "books")
        if #page.related == 0 then return end
        page:refresh()
        pcall(function()
            require("gzreader_covers").fetch(browser.plugin, wanted, function(got)
                if (tonumber(got) or 0) > 0 and not page.closed then page:refresh() end
            end)
        end)
    end, "related books")
end

return BookPage
