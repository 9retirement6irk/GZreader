--[[--
The Friends tab of the reading stats page (gzreader_statspage.lua is the You tab): your
friends who share their reading on BookOrbit, a friend's reading (one or two pages), and
what you share yourself. The numbers come from gzreader_friends.lua.

One full-screen page with three views:

- list     the friends who share (from BookOrbit's accounts list, which records no look),
           how many keep their reading private, and a row for what you share;
- friend   a friend's numbers for a period (7, 30 or 90 days, or a year), a chart, and the
           formats, genres and apps they read with; a second page of their books when they
           share Detailed. Opening it is a look BookOrbit records and shows them;
- sharing  Private, Summary or Detailed for your own reading.

Touch: tap. The tabs at the top switch to You; ✕ closes.
Keys: Up and Down move, Press opens or chooses; on the list Left goes to You; on a friend
Left and Right change the period and Down (or a page-turn key) goes to the books page;
Back goes back, and closes from the list.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function F() return require("gzreader_friends") end

local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local function shade(v) return Blitbuffer.gray(v) end

--- The two tabs, You and Friends, in a bar of w × h at x, y (`which`: "you" or "friends").
--- Returns the two tabs' rectangles (relative to x, y).
function Screen_.drawTabs(bb, x, y, w, h, which, face)
    local TextWidget = require("ui/widget/textwidget")
    local half = math.floor(w / 2)
    local rects = { you = { x = 0, y = 0, w = half, h = h }, friends = { x = half, y = 0, w = w - half, h = h } }
    for id, r in pairs(rects) do
        local on = id == which
        -- (a colour screen: the tab chosen in the accent)
        require("gzreader_tint").box(bb, x + r.x, y + r.y, r.w, r.h, on and require("gzreader_tint").accent() or nil, on and black or white)
        bb:paintBorder(x + r.x, y + r.y, r.w, r.h, math.max(1, Device.screen:scaleBySize(1)), black)
        local tw = TextWidget:new{ text = id == "you" and _("You") or _("Friends"), face = face, bold = true, fgcolor = on and white or black }
        local sz = tw:getSize()
        tw:paintTo(bb, x + r.x + math.floor((r.w - sz.w) / 2), y + r.y + math.floor((r.h - sz.h) / 2))
        tw:free()
    end
    return rects
end

local Page

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "friends' reading" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys()
        self.view = "list"
        self.period = F().DEFAULT_PERIOD
        self.focus = 1
        self.widgets = {}
        if self.keys then
            local g = Device.input.group
            self.key_events = {
                FrBack = { { g.Back } },
                FrUp = { { "Up" }, event = "FrMove", args = "n" },
                FrDown = { { "Down" }, event = "FrMove", args = "s" },
                FrLeft = { { "Left" }, event = "FrMove", args = "w" },
                FrRight = { { "Right" }, event = "FrMove", args = "e" },
                FrPress = { { "Press" } },
                FrPageFwd = { { g.PgFwd } },
                FrPageBack = { { g.PgBack } },
            }
        end
        if self.touch then
            self.ges_events = { FrTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
    end

    function Page:freeWidgets()
        for _i, w in ipairs(self.widgets) do if w.free then w:free() end end
        self.widgets = {}
    end

    function Page:text(str, face, max_w, colour, bold)
        local w = TextWidget:new{ text = str or "", face = face, max_width = max_w, fgcolor = colour, bold = bold }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    function Page:box(str, face, width, height)
        local w = TextBoxWidget:new{ text = str or "", face = face, width = width, height = height, height_adjust = height ~= nil,
            height_overflow_show_ellipsis = height ~= nil }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    ---------------------------------------------------------------- what's there

    function Page:redraw(full)
        UIManager:setDirty(self, full and "flashui" or "ui")
        return true
    end

    function Page:go(view)
        self.view, self.focus, self.note = view, 1, nil
        return self:redraw(true)
    end

    --- Fetch the list (after the page has been drawn once, so "Fetching…" shows).
    function Page:loadList()
        self.list, self.list_err, self.loading = nil, nil, true
        self:redraw()
        UIManager:nextTick(function()
            if self.closed then return end
            require("gzreader_net").run(function()
                if self.closed then return end
                local list, err = self.plugin.api:readers()
                self.loading = false
                if list then
                    local shared, private = {}, 0
                    for _i, r in ipairs(list) do
                        if r.level == "private" then private = private + 1 else shared[#shared + 1] = r end
                    end
                    table.sort(shared, function(a, b) return a.name:lower() < b.name:lower() end)
                    self.list, self.private = shared, private
                    require("gzreader_log").info("friends:", #shared, "share their reading,", private, "keep it private")
                else
                    self.list_err = err
                    require("gzreader_log").warn("friends: the list didn't come:", tostring(err))
                end
                local mine = self.plugin.api:mySharing()
                if mine then self.mine = mine end
                self:redraw()
            end, { reason = "friends' reading" })
        end)
    end

    function Page:openFriend(friend)
        self.friend, self.page_n = friend, 1
        self.summary, self.detail, self.friend_err = nil, nil, nil
        self:go("friend")
        self:loadFriend()
    end

    function Page:loadFriend()
        local friend, days = self.friend, self.period
        self.loading, self.friend_err = true, nil
        self:redraw()
        UIManager:nextTick(function()
            if self.closed then return end
            require("gzreader_net").run(function()
                if self.closed or self.friend ~= friend then return end
                local summary, detail = F().fetch(self.plugin, friend.id, days, true)
                self.loading = false
                if summary then
                    self.summary, self.detail = summary, detail
                else
                    self.friend_err = detail
                end
                self:redraw()
            end, { reason = "a friend's reading" })
        end)
    end

    function Page:setPeriod(days)
        if days == self.period then return true end
        self.period = days
        if self.view == "friend" then self:loadFriend() end
        return true
    end

    function Page:choose(level)
        self.note = _("Saving…")
        self:redraw()
        UIManager:nextTick(function()
            require("gzreader_net").run(function()
                if self.closed then return end
                local now, err = self.plugin.api:setMySharing(level)
                if now then
                    self.mine = now
                    self.note = T(_("Saved: %1."), F().levelName(now))
                    require("gzreader_log").info("friends: your reading is now shared as", now)
                else
                    self.note = self.plugin:describeError(err)
                end
                self:redraw()
            end, { reason = "what you share" })
        end)
        return true
    end

    ---------------------------------------------------------------- drawing

    local function face(name, size) return Font:getFace(name, size) end

    --- A button: a rounded box with a label. `on`: filled.
    function Page:button(bb, x, y, r, label, on, focused, f)
        require("gzreader_tint").box(bb, x + r.x, y + r.y, r.w, r.h, on and require("gzreader_tint").accent() or nil, on and black or white, S(8))
        bb:paintBorder(x + r.x, y + r.y, r.w, r.h, math.max(1, S(1)), black, S(8))
        if focused then bb:paintBorder(x + r.x + S(3), y + r.y + S(3), r.w - S(6), r.h - S(6), math.max(2, S(2)), on and white or black, S(6)) end
        local t = self:text(label, f or face("smallinfofontbold", 12), r.w - S(12), on and white or nil, true)
        t:paintTo(bb, x + r.x + math.floor((r.w - t:getSize().w) / 2), y + r.y + math.floor((r.h - t:getSize().h) / 2))
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local W, H = self.dimen.w, self.dimen.h
        local pad = S(18)
        self.pad = pad
        self.items = {}
        bb:paintRect(x, y, W, H, white)
        -- the title, ✕, the tabs (as on the You tab)
        local title = self:text(T(_("Reading stats · %1"), "BookOrbit"), face("tfont", 22), W - pad * 2 - S(50), nil, true)
        title:paintTo(bb, x + pad, y + pad)
        local ty = y + pad + title:getSize().h + S(8)
        if self.touch then
            local d = S(36)
            local c = { x = W - pad - d, y = pad - S(2), w = d, h = d, id = "close" }
            bb:paintCircle(x + c.x + math.floor(d / 2), y + c.y + math.floor(d / 2), math.floor(d / 2), black)
            bb:paintCircle(x + c.x + math.floor(d / 2), y + c.y + math.floor(d / 2), math.floor(d / 2) - math.max(2, S(2)), white)
            local cx, cy, arm = x + c.x + math.floor(d / 2), y + c.y + math.floor(d / 2), math.floor(d / 5)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
            self.items[#self.items + 1] = c
        end
        local tab_h = S(40)
        local tabs = Screen_.drawTabs(bb, x + pad, ty, W - pad * 2, tab_h, "friends", face("smallinfofontbold", 14))
        self.items[#self.items + 1] = { x = pad + tabs.you.x, y = ty - y, w = tabs.you.w, h = tab_h, id = "you" }
        local top = ty - y + tab_h + S(14)
        local area = { x = pad, y = top, w = W - pad * 2, h = H - top - pad }
        if self.view == "list" then self:paintList(bb, x, y, area)
        elseif self.view == "friend" then self:paintFriend(bb, x, y, area)
        else self:paintSharing(bb, x, y, area) end
    end

    --- The words at the foot of a view; returns the y it starts at.
    function Page:footer(bb, x, y, area, str)
        local box = self:box(str, face("smallinfofont", 12), area.w)
        local fy = area.y + area.h - box:getSize().h
        bb:paintRect(x + area.x, y + fy - S(8), area.w, 1, shade(0.5))
        box:paintTo(bb, x + area.x, y + fy)
        return fy - S(14)
    end

    function Page:message(bb, x, y, area, str)
        local box = self:box(str, face("smallinfofont", 15), area.w)
        box:paintTo(bb, x + area.x, y + area.y)
        return area.y + box:getSize().h + S(14)
    end

    function Page:paintList(bb, x, y, area)
        local bottom = self:footer(bb, x, y, area,
            _("Opening a friend's reading is recorded by BookOrbit, and they can see that you looked. This list shows only what each friend chose to share."))
        local cy = area.y
        local head = self:text(_("FRIENDS WHO SHARE THEIR READING"), face("smallinfofontbold", 12), area.w, nil, true)
        head:paintTo(bb, x + area.x, y + cy)
        cy = cy + head:getSize().h + S(4)
        bb:paintRect(x + area.x, y + cy, area.w, 1, shade(0.5))
        cy = cy + S(6)
        local focusable = {}
        if self.loading and not self.list then
            cy = self:message(bb, x, y, { x = area.x, y = cy, w = area.w }, _("Fetching from BookOrbit…"))
        elseif self.list_err then
            cy = self:message(bb, x, y, { x = area.x, y = cy, w = area.w }, self.plugin:describeError(self.list_err))
            local r = { x = area.x, y = cy, w = S(160), h = S(44), id = "retry" }
            self.items[#self.items + 1] = r
            focusable[#focusable + 1] = r
            cy = cy + r.h + S(14)
        elseif self.list then
            if #self.list == 0 then
                cy = self:message(bb, x, y, { x = area.x, y = cy, w = area.w }, _("Nobody on this BookOrbit shares their reading yet."))
            end
            local row_h = S(62)
            local mine_h = S(50)
            local room = math.max(1, math.floor((bottom - cy - mine_h - S(40)) / row_h))
            self.per_page = room
            self.list_page = math.max(1, math.min(self.list_page or 1, math.ceil(#self.list / room)))
            local first = (self.list_page - 1) * room + 1
            for i = first, math.min(#self.list, first + room - 1) do
                local f = self.list[i]
                local r = { x = area.x, y = cy, w = area.w, h = row_h, id = "friend", friend = f }
                self.items[#self.items + 1] = r
                focusable[#focusable + 1] = r
                cy = cy + row_h
            end
            if #self.list > room then
                local pages = math.ceil(#self.list / room)
                local t = self:text(T(_("Page %1 of %2"), self.list_page, pages), face("smallinfofont", 12))
                t:paintTo(bb, x + area.x, y + cy + S(10))
                local nr = { x = area.x + area.w - S(110), y = cy + S(4), w = S(110), h = S(36), id = "next" }
                local pr = { x = area.x + area.w - S(230), y = cy + S(4), w = S(110), h = S(36), id = "prev" }
                if self.list_page < pages then self.items[#self.items + 1] = nr; self:button(bb, x, y, nr, _("More ›")) end
                if self.list_page > 1 then self.items[#self.items + 1] = pr; self:button(bb, x, y, pr, _("‹ Back")) end
                cy = cy + S(44)
            end
            if (self.private or 0) > 0 then
                local t = self:text(self.private == 1 and _("1 other keeps their reading private.") or T(_("%1 others keep their reading private."), self.private),
                    face("smallinfofont", 12), area.w, shade(0.7))
                t:paintTo(bb, x + area.x, y + cy + S(6))
                cy = cy + t:getSize().h + S(14)
            end
        end
        -- what you share
        local mr = { x = area.x, y = math.max(cy + S(6), bottom - S(50)), w = area.w, h = S(50), id = "sharing" }
        self.items[#self.items + 1] = mr
        focusable[#focusable + 1] = mr
        self.focusable = focusable
        if self.focus > #focusable then self.focus = #focusable end
        local focused = self.keys and focusable[self.focus] or nil
        -- the rows themselves
        for _i, r in ipairs(self.items) do
            if r.id == "friend" then
                local f = r.friend
                local d = S(44)
                local cx, ccy = x + r.x + math.floor(d / 2), y + r.y + math.floor(r.h / 2)
                bb:paintCircle(cx, ccy, math.floor(d / 2), black)
                bb:paintCircle(cx, ccy, math.floor(d / 2) - math.max(2, S(2)), white)
                local ini = self:text(f.name:sub(1, 1):upper(), face("tfont", 18), d, nil, true)
                ini:paintTo(bb, cx - math.floor(ini:getSize().w / 2), ccy - math.floor(ini:getSize().h / 2))
                local nm = self:text(f.name, face("smallinfofontbold", 16), r.w - d - S(70), nil, true)
                nm:paintTo(bb, x + r.x + d + S(14), y + r.y + S(8))
                local lv = self:text(f.level == "detailed" and _("Shares detailed reading") or _("Shares a summary"), face("smallinfofont", 12), r.w - d - S(70), shade(0.7))
                lv:paintTo(bb, x + r.x + d + S(14), y + r.y + S(10) + nm:getSize().h)
                local ch = self:text("›", face("tfont", 26))
                ch:paintTo(bb, x + r.x + r.w - ch:getSize().w - S(6), ccy - math.floor(ch:getSize().h / 2))
                bb:paintRect(x + r.x, y + r.y + r.h - 1, r.w, 1, shade(0.3))
                if focused == r then bb:paintBorder(x + r.x - S(4), y + r.y, r.w + S(8), r.h, math.max(3, S(3)), black, S(6)) end
            elseif r.id == "retry" then
                self:button(bb, x, y, r, _("Try again"), false, focused == r)
            elseif r.id == "sharing" then
                bb:paintRoundedRect(x + r.x, y + r.y, r.w, r.h, shade(0.08), S(8))
                bb:paintBorder(x + r.x, y + r.y, r.w, r.h, math.max(1, S(1)), black, S(8))
                local lbl = self:text(self.mine and T(_("What you share: %1"), F().levelName(self.mine)) or _("What you share"),
                    face("smallinfofontbold", 14), r.w - S(50), nil, true)
                lbl:paintTo(bb, x + r.x + S(14), y + r.y + math.floor((r.h - lbl:getSize().h) / 2))
                local ch = self:text("›", face("tfont", 24))
                ch:paintTo(bb, x + r.x + r.w - ch:getSize().w - S(12), y + r.y + math.floor((r.h - ch:getSize().h) / 2))
                if focused == r then bb:paintBorder(x + r.x + S(3), y + r.y + S(3), r.w - S(6), r.h - S(6), math.max(2, S(2)), black, S(6)) end
            end
        end
    end

    function Page:paintFriend(bb, x, y, area)
        local Fr = F()
        local f = self.friend
        local P = require("gzreader_statspage").painter()
        local focusable = {}
        -- ‹ Friends, the name, what they share
        local back = { x = area.x, y = area.y, w = S(110), h = S(36), id = "back" }
        self.items[#self.items + 1] = back
        focusable[#focusable + 1] = back
        local nm = self:text(f.name, face("tfont", 20), area.w - S(260), nil, true)
        nm:paintTo(bb, x + area.x + back.w + S(14), y + area.y + math.floor((back.h - nm:getSize().h) / 2))
        local lvl = self:text(self.summary and (self.summary.sharingLevel == "detailed" and _("Detailed") or _("Summary"))
            or (f.level == "detailed" and _("Detailed") or _("Summary")), face("smallinfofont", 12), S(120), shade(0.7))
        lvl:paintTo(bb, x + area.x + area.w - lvl:getSize().w, y + area.y + math.floor((back.h - lvl:getSize().h) / 2))
        local cy = area.y + back.h + S(12)
        local view = self.summary and Fr.view(self.summary, self.period) or nil
        local two = view and view.detailed and self.detail ~= nil
        local bottom = self:footer(bb, x, y, area, T(_("%1 chose to share this, and can see that you looked."), f.name))
        -- the page buttons at the foot
        local nav_y = bottom - S(40)
        if two then
            local pg = self:text(T(_("%1 / 2"), self.page_n), face("smallinfofontbold", 12))
            pg:paintTo(bb, x + area.x + math.floor((area.w - pg:getSize().w) / 2), y + nav_y + S(10))
            local r = self.page_n == 1 and { x = area.x + area.w - S(130), y = nav_y, w = S(130), h = S(36), id = "books" }
                or { x = area.x + area.w - S(130), y = nav_y, w = S(130), h = S(36), id = "stats" }
            self.items[#self.items + 1] = r
            focusable[#focusable + 1] = r
            bottom = nav_y - S(10)
        end
        if self.page_n == 1 then
            -- the periods
            local chip_w = math.floor((area.w - S(24)) / 4)
            for i, days in ipairs(Fr.PERIODS) do
                local r = { x = area.x + (i - 1) * (chip_w + S(8)), y = cy, w = chip_w, h = S(36), id = "period", days = days }
                self.items[#self.items + 1] = r
            end
            cy = cy + S(36) + S(14)
        end
        self.focusable = focusable
        if self.focus > #focusable then self.focus = #focusable end
        local focused = self.keys and focusable[self.focus] or nil
        for _i, r in ipairs(self.items) do
            if r.id == "back" then self:button(bb, x, y, r, _("‹ Friends"), false, focused == r)
            elseif r.id == "books" then self:button(bb, x, y, r, _("Books ›"), false, focused == r)
            elseif r.id == "stats" then self:button(bb, x, y, r, _("‹ Numbers"), false, focused == r)
            elseif r.id == "period" then self:button(bb, x, y, r, Fr.periodChip(r.days), r.days == self.period, false) end
        end
        local body = { x = area.x, y = cy, w = area.w, h = bottom - cy }
        if self.loading then
            self:message(bb, x, y, body, T(_("Fetching %1's reading from BookOrbit…"), f.name))
            return
        end
        if self.friend_err then
            self:message(bb, x, y, body, self.plugin:describeError(self.friend_err))
            return
        end
        if not view then return end
        if self.page_n == 2 and self.detail then return self:paintBooks(bb, x, y, body) end
        -- the numbers
        local tiles = {
            { _("Reading time"), view.time },
            { _("Days read"), T(_("%1 of %2"), view.active, view.days) },
            { _("Sessions"), tostring(view.sessions) },
            { _("Books"), T(_("%1 done · %2 begun"), view.finished, view.started) },
        }
        local tw = math.floor((body.w - S(24)) / 4)
        local big = face("tfont", 20)
        local th = 0
        for i, t in ipairs(tiles) do
            local tx = x + body.x + (i - 1) * (tw + S(8))
            local l = self:text(t[1], face("smallinfofont", 11), tw - S(12), shade(0.7))
            local v = self:text(t[2], i == 4 and face("smallinfofontbold", 14) or big, tw - S(12), nil, true)
            local h = l:getSize().h + v:getSize().h + S(16)
            th = math.max(th, h)
            bb:paintBorder(tx, y + cy, tw, h, math.max(2, S(2)), black, S(6))
            l:paintTo(bb, tx + S(8), y + cy + S(6))
            v:paintTo(bb, tx + S(8), y + cy + S(8) + l:getSize().h)
        end
        cy = cy + th + S(16)
        -- the chart
        local ct = self:text(view.bars_title, face("smallinfofontbold", 12), body.w, nil, true)
        ct:paintTo(bb, x + body.x, y + cy)
        cy = cy + ct:getSize().h + S(6)
        local small = face("smallinfofont", 11)
        local lab_h = self:text("Ag", small):getSize().h
        local chart_h = math.max(S(50), math.min(S(130), math.floor((bottom - cy) * 0.36)))
        local max = 0
        for _i, b in ipairs(view.bars) do max = math.max(max, b.value) end
        local n = #view.bars
        local cell = body.w / n
        local bw = math.max(2, math.floor(cell * 0.7))
        local base = cy + chart_h
        bb:paintRect(x + body.x, y + base, body.w, math.max(1, S(1)), black)
        for i, b in ipairs(view.bars) do
            local bx = x + body.x + math.floor((i - 1) * cell + (cell - bw) / 2)
            local h = max > 0 and b.value > 0 and math.max(2, math.floor(chart_h * b.value / max)) or 0
            if h > 0 then P.accent(bb, bx, y + base - h, bw, h, true)
            else bb:paintRect(bx, y + base - 2, bw, 2, shade(0.25)) end
            if b.label ~= "" then
                local l = self:text(b.label, small)
                local lx = math.max(x + body.x, math.min(x + body.x + body.w - l:getSize().w, bx + math.floor((bw - l:getSize().w) / 2)))
                l:paintTo(bb, lx, y + base + S(3))
            end
        end
        cy = base + lab_h + S(8)
        if view.busiest and view.busiest.day then
            local t = self:text(T(_("Most in a day: %1, on %2."), view.busiest.time, view.busiest.day), small, body.w, shade(0.7))
            t:paintTo(bb, x + body.x, y + cy)
            cy = cy + t:getSize().h + S(10)
        end
        -- formats, genres, apps
        local cols = { { _("Formats"), view.formats }, { _("Genres"), view.genres }, { _("Read with"), view.sources } }
        local colw = math.floor((body.w - S(32)) / 3)
        for i, c in ipairs(cols) do
            local cx = x + body.x + (i - 1) * (colw + S(16))
            local yy = y + cy
            local h = self:text(c[1], face("smallinfofontbold", 12), colw, nil, true)
            h:paintTo(bb, cx, yy)
            yy = yy + h:getSize().h + S(6)
            if #c[2] == 0 then
                self:text(_("Nothing yet"), small, colw, shade(0.6)):paintTo(bb, cx, yy)
            end
            for _j, r in ipairs(c[2]) do
                if yy + lab_h + S(12) > y + bottom then break end
                local nm2 = self:text(r.name, small, colw - S(40))
                nm2:paintTo(bb, cx, yy)
                local pc = self:text(r.pct .. "%", small)
                pc:paintTo(bb, cx + colw - pc:getSize().w, yy)
                yy = yy + lab_h + S(2)
                bb:paintBorder(cx, yy, colw, S(8), math.max(1, S(1)), black)
                P.accent(bb, cx + 1, yy + 1, math.floor((colw - 2) * r.pct / 100), S(8) - 2, false)
                yy = yy + S(14)
            end
        end
    end

    function Page:paintBooks(bb, x, y, body)
        local sections = F().books(self.detail)
        local cy = body.y
        if #sections == 0 then
            self:message(bb, x, y, body, _("Nothing read in this period."))
            return
        end
        local small = face("smallinfofont", 12)
        local text = face("smallinfofont", 15)
        local half = math.floor((body.w - S(20)) / 2)
        local col, col_y = 0, nil
        for _i, sec in ipairs(sections) do
            local w = sec.books and body.w or half
            local sx = x + body.x + (sec.books and 0 or col * (half + S(20)))
            if not sec.books and col == 0 then col_y = cy end
            local yy = sec.books and cy or col_y
            local head = self:text(sec.title:upper(), face("smallinfofontbold", 12), w, nil, true)
            if yy + head:getSize().h * 3 > body.y + body.h then break end
            head:paintTo(bb, sx, y + yy)
            yy = yy + head:getSize().h + S(4)
            for _j, r in ipairs(sec.rows) do
                local right = self:text(r.right, face("smallinfofontbold", 13), S(90), nil, true)
                local t = self:text(r.text, text, w - right:getSize().w - S(12))
                if yy + t:getSize().h > body.y + body.h then break end
                t:paintTo(bb, sx, y + yy)
                right:paintTo(bb, sx + w - right:getSize().w, y + yy)
                yy = yy + t:getSize().h
                if r.note then
                    local n = self:text(r.note, small, w, shade(0.7))
                    n:paintTo(bb, sx, y + yy)
                    yy = yy + n:getSize().h
                end
                yy = yy + S(6)
            end
            yy = yy + S(10)
            if sec.books then cy = yy
            elseif col == 0 then col, cy = 1, math.max(cy, yy)
            else col, cy = 0, math.max(cy, yy) end
        end
    end

    function Page:paintSharing(bb, x, y, area)
        local Fr = F()
        local focusable = {}
        local back = { x = area.x, y = area.y, w = S(110), h = S(36), id = "back" }
        self.items[#self.items + 1] = back
        focusable[#focusable + 1] = back
        local h = self:text(_("What you share"), face("tfont", 20), area.w - back.w - S(20), nil, true)
        h:paintTo(bb, x + area.x + back.w + S(14), y + area.y + math.floor((back.h - h:getSize().h) / 2))
        local cy = area.y + back.h + S(14)
        local intro = self:box(_("Who on this BookOrbit can see your reading: only people its admin lets see others' activity. It's the same setting as on BookOrbit's website."),
            face("smallinfofont", 13), area.w)
        intro:paintTo(bb, x + area.x, y + cy)
        cy = cy + intro:getSize().h + S(14)
        for _i, l in ipairs(Fr.LEVELS) do
            local txt = self:box(l.text, face("smallinfofont", 12), area.w - S(60))
            local r = { x = area.x, y = cy, w = area.w, h = txt:getSize().h + S(44), id = "level", level = l, txt = txt }
            self.items[#self.items + 1] = r
            focusable[#focusable + 1] = r
            cy = cy + r.h + S(10)
        end
        self:footer(bb, x, y, area, _("Your own numbers on the You tab don't change, whatever you choose here."))
        if self.note then
            local n = self:box(self.note, face("smallinfofont", 13), area.w)
            n:paintTo(bb, x + area.x, y + cy + S(4))
        elseif not self.mine then
            local n = self:box(_("BookOrbit didn't say what you share now."), face("smallinfofont", 13), area.w)
            n:paintTo(bb, x + area.x, y + cy + S(4))
        end
        self.focusable = focusable
        if self.focus > #focusable then self.focus = #focusable end
        local focused = self.keys and focusable[self.focus] or nil
        for _i, r in ipairs(self.items) do
            if r.id == "back" then self:button(bb, x, y, r, _("‹ Friends"), false, focused == r)
            elseif r.id == "level" then
                local on = self.mine == r.level.id
                bb:paintBorder(x + r.x, y + r.y, r.w, r.h, on and math.max(3, S(3)) or math.max(1, S(1)), black, S(8))
                local rad = S(11)
                local cx, ccy = x + r.x + S(14) + rad, y + r.y + S(14) + rad
                bb:paintCircle(cx, ccy, rad, black)
                bb:paintCircle(cx, ccy, rad - math.max(2, S(2)), white)
                if on then bb:paintCircle(cx, ccy, rad - S(6), black) end
                local nm = self:text(r.level.name, face("smallinfofontbold", 15), r.w - S(60), nil, true)
                nm:paintTo(bb, x + r.x + S(48), y + r.y + S(12))
                r.txt:paintTo(bb, x + r.x + S(48), y + r.y + S(16) + nm:getSize().h)
                if focused == r then bb:paintBorder(x + r.x + S(4), y + r.y + S(4), r.w - S(8), r.h - S(8), math.max(2, S(2)), black, S(6)) end
            end
        end
    end

    ---------------------------------------------------------------- input

    function Page:run(it)
        if not it then return true end
        if it.id == "close" then return self:close() end
        if it.id == "you" then return self:toYou() end
        if it.id == "retry" then self:loadList() return true end
        if it.id == "friend" then self:openFriend(it.friend) return true end
        if it.id == "sharing" then return self:go("sharing") end
        if it.id == "next" then self.list_page = (self.list_page or 1) + 1; self.focus = 1; return self:redraw() end
        if it.id == "prev" then self.list_page = math.max(1, (self.list_page or 1) - 1); self.focus = 1; return self:redraw() end
        if it.id == "back" then
            if self.view == "friend" then self.friend, self.summary, self.detail = nil, nil, nil end
            return self:go("list")
        end
        if it.id == "books" then self.page_n = 2; self.focus = 1; return self:redraw(true) end
        if it.id == "stats" then self.page_n = 1; self.focus = 1; return self:redraw(true) end
        if it.id == "period" then return self:setPeriod(it.days) end
        if it.id == "level" then return self:choose(it.level.id) end
        return true
    end

    function Page:onFrTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        for _i, it in ipairs(self.items or {}) do
            if px >= it.x and px < it.x + it.w and py >= it.y and py < it.y + it.h then return self:run(it) end
        end
        return true
    end

    function Page:onFrMove(side)
        if self.view == "list" and side == "w" then return self:toYou() end
        if self.view == "friend" and (side == "w" or side == "e") and self.page_n == 1 then
            local P = F().PERIODS
            for i, d in ipairs(P) do
                if d == self.period then
                    local j = math.max(1, math.min(#P, i + (side == "e" and 1 or -1)))
                    return self:setPeriod(P[j])
                end
            end
            return true
        end
        local n = #(self.focusable or {})
        if n == 0 then return true end
        if side == "s" then self.focus = self.focus % n + 1
        elseif side == "n" then self.focus = (self.focus - 2) % n + 1 end
        return self:redraw()
    end

    function Page:onFrPress()
        return self:run(self.focusable and self.focusable[self.focus])
    end

    function Page:onFrPageFwd()
        if self.view == "friend" and self.page_n == 1 and self.detail then self.page_n = 2; self.focus = 1; return self:redraw(true) end
        if self.view == "list" then return self:run({ id = "next" }) end
        return true
    end

    function Page:onFrPageBack()
        if self.view == "friend" and self.page_n == 2 then self.page_n = 1; self.focus = 1; return self:redraw(true) end
        if self.view == "list" then return self:run({ id = "prev" }) end
        return true
    end

    function Page:onFrBack()
        if self.view ~= "list" then return self:run({ id = "back" }) end
        return self:close()
    end

    function Page:toYou()
        local plugin = self.plugin
        self.switching = true
        UIManager:close(self)
        require("gzreader_statspage").show(plugin)
        return true
    end

    function Page:close()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        if not self.switching then F().forget() end
    end

    return Page
end

--- Open the Friends tab.
function Screen_.show(plugin)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local self = pageClass():new{ plugin = plugin }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("reading stats page: Friends")
    self:loadList()
    return self
end

return Screen_
