--[[--
Scents, opened from the House tab (its Scents plate in the hallway, or the
Scents row of the list): a window of its own, on every view. Two tabs across
the top keep what you wear apart from the home's fragrance (the owner,
2026-12-16): Personal (Wear, Shelf) and Home (Home, Stock), a two-part switch
with the chosen half black; under it the chosen tab's pages on tape labels
(only the ones there's something for; a tab with nothing isn't shown):

- Wear: today's and tonight's bottles on a tray under a mirror, each with
  a card: its name, brand, what it's a dupe of, its main accords and how
  long it lasts, why it was picked, Wearing it, More like this / Less, its
  stars; then the runner-ups ("Also good"; a tap wears one). New pick asks
  Home Assistant for another (two taps).
- Shelf: the bottles on a glass cabinet's shelves (Parfumo's picture once
  it's on the Kindle, a drawn bottle until then), their main accords as
  tabs along the base to choose from, Finished (bottles checked off) and
  Search. A tap opens the bottle's card: notes, your own seasons and rule,
  Parfumo's score, longevity and sillage, the season votes and occasions,
  Wearing it, Finished it (two taps) or Back on the shelf.
- Home: each room's Pura (a tap on a pod starts it, or stops the running
  one), Scentsy warmer and candle warmer lamp (a tap switches them), and
  today's pick there on a note with Start it and More / Less.
- Stock: the Pura pods, Scentsy bars and candles as a chest of drawers, a
  Running low slip pinned on top, the families as tabs, and each scent
  with − count +. A tap on one opens its card: notes, how it feels, its
  stars, the open pod's level, Used one up (two taps; the last one is
  checked off the list).

What it says comes from gzreader_scents.lua (Scents.model); every tap is a
list of service calls from Scents.calls, shown on the page at once
(Scents.applyLocal) and fetched again from Home Assistant a moment later.

Touch: taps, a swipe left or right turns the page, down closes. Keys: Back
closes (a card first), the page keys turn the page, the 5-way moves over
what can be pressed and Press presses it.

On a colour screen the cabinet is wood, the liquid in each drawn bottle
and the accords' tabs are in the accord's colour; greys everywhere else.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local function Scents() return require("gzreader_scents") end
local function Shop() return require("gzreader_bookshop") end
local function Async() return require("gzreader_async") end
local function Net() return require("gzreader_net") end
local function Log() return require("gzreader_log") end

local View = {
    -- the home's fragrance first, then what you wear
    PAGES = { "home", "stock", "wear", "shelf" },
    ROOM_MIN = 280,   -- a room's card: no shorter than this (S units: as many as fit a page)
    ROOM_MAX = 420,   -- and no taller
    ALSO_MIN = 170,   -- the runner-ups' shelf on Wear: at least this tall
    ARM = 4,          -- seconds a two-tap button waits for its second tap
    AFTER = 2.5,      -- seconds after a change before Home Assistant is asked again
    PICTURES = 6,     -- pictures fetched at a time
    -- { grey (0 white … 1 black), { r, g, b } on a colour screen }
    PAL = {
        wall = { 0.03, { 247, 243, 236 } },
        wood = { 0.45, { 150, 104, 64 } },
        glass = { 0.05, { 233, 242, 240 } },
        shelf = { 0.30, { 150, 186, 180 } },
        tray = { 0.30, { 196, 170, 120 } },
        paper = { 0, { 255, 253, 246 } },
        drawer = { 0.12, { 222, 196, 150 } },
        slip = { 0, { 255, 250, 214 } },
        level = { 0.55, { 120, 150, 110 } },
        low = { 0.85, { 200, 70, 50 } },
    },
    -- an accord's colour (its bottle's liquid, its tab) on a colour screen
    ACCORDS = {
        woody = { 160, 112, 64 }, spicy = { 214, 110, 70 }, sweet = { 230, 160, 180 }, gourmand = { 196, 140, 90 },
        fresh = { 120, 196, 186 }, citrus = { 240, 200, 80 }, fruity = { 236, 120, 120 }, floral = { 222, 150, 200 },
        green = { 130, 180, 100 }, aquatic = { 90, 150, 210 }, earthy = { 150, 140, 90 }, leathery = { 120, 80, 60 },
        smoky = { 120, 120, 120 }, oriental = { 200, 120, 60 }, resinous = { 190, 130, 60 }, powdery = { 220, 200, 220 },
        creamy = { 240, 226, 190 }, amber = { 220, 150, 60 }, synthetic = { 170, 180, 200 }, aromatic = { 140, 170, 140 },
    },
}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function face(size) return Font:getFace("cfont", size) end

---------------------------------------------------------------- pure parts (tested)

--- Which pages there's something for, in order.
function View.pagesFor(m)
    local out = {}
    for _i, p in ipairs(View.PAGES) do
        local yes = false
        if p == "wear" then yes = m.day ~= nil or m.evening ~= nil
        elseif p == "shelf" then yes = #m.bottles > 0
        elseif p == "home" then yes = #m.rooms > 0
        elseif p == "stock" then yes = next(m.stock) ~= nil end
        if yes then out[#out + 1] = p end
    end
    return out
end

View.LABELS = { wear = _("Wear"), shelf = _("Shelf"), home = _("Rooms"), stock = _("Stock") }

-- the two tabs: what you wear, and the home's fragrance
View.TABS = {
    { id = "personal", label = _("Personal"), pages = { "wear", "shelf" } },
    { id = "home", label = _("Home"), pages = { "home", "stock" } },
}

--- The tab a page is under ("personal" or "home").
function View.tabOf(page)
    for _i, t in ipairs(View.TABS) do
        for _j, p in ipairs(t.pages) do
            if p == page then return t.id end
        end
    end
    return View.TABS[1].id
end

--- The tabs there's something for (pure): { { id, label, pages = those of `pages` under it } },
--- Personal first.
function View.tabsFor(pages)
    local has = {}
    for _i, p in ipairs(pages or {}) do has[p] = true end
    local out = {}
    for _i, t in ipairs(View.TABS) do
        local mine = {}
        for _j, p in ipairs(t.pages) do
            if has[p] then mine[#mine + 1] = p end
        end
        if #mine > 0 then out[#out + 1] = { id = t.id, label = t.label, pages = mine } end
    end
    return out
end

--- The pages of the tab `page` is under (pure), in order.
function View.pagesOfTab(pages, page)
    local id = View.tabOf(page)
    for _i, t in ipairs(View.tabsFor(pages)) do
        if t.id == id then return t.pages end
    end
    return {}
end

--- The picks to show on Wear: today's, and tonight's when it was picked
--- today. { { key = "day" | "evening", pick, bottle } }.
function View.picks(m, today)
    local out = {}
    if m.day then out[#out + 1] = { key = "day", pick = m.day, bottle = Scents().find(m.bottles, m.day.name) } end
    if m.evening and (not m.evening.at or Scents().localDay(m.evening.at) == today) then
        out[#out + 1] = { key = "evening", pick = m.evening, bottle = Scents().find(m.bottles, m.evening.name) }
    end
    return out
end

--- The runner-ups: the scores that aren't today's picks, as bottles on the
--- shelf (at most `max`).
function View.alsoGood(m, picks, max)
    local out, taken = {}, {}
    for _i, p in ipairs(picks) do taken[p.pick.name:lower()] = true end
    for _i, s in ipairs(m.scores or {}) do
        if #out >= (max or 4) then break end
        if not taken[s.name:lower()] then
            local b = Scents().find(m.bottles, s.name)
            if b and not b.done then out[#out + 1] = { bottle = b, score = s.score } end
        end
    end
    return out
end

--- The shelf's bottles: on the shelf or finished, of one main accord (nil:
--- all), matching `q` (name, brand, dupe, notes, accords).
function View.shelfBottles(m, finished, family, q)
    local out = {}
    q = q and q ~= "" and q:lower() or nil
    for _i, b in ipairs(m.bottles) do
        if b.done == (finished == true) and (not family or b.family == family) then
            local hay = q and table.concat({ b.name, b.brand or "", b.dupe or "", b.notes or "", table.concat(b.accords, " ") }, " "):lower()
            if not q or hay:find(q, 1, true) then out[#out + 1] = b end
        end
    end
    return out
end

--- Families and how many: { { name, n } … }, most first.
function View.families(things, field)
    local count, out = {}, {}
    for _i, t in ipairs(things) do
        local k = t[field or "family"]
        if k then
            if not count[k] then out[#out + 1] = k end
            count[k] = (count[k] or 0) + 1
        end
    end
    local list = {}
    for _i, k in ipairs(out) do list[#list + 1] = { name = k, n = count[k] } end
    table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.name < b.name end)
    return list
end

--- What's running low on every home list, least left first.
function View.low(m)
    local S2 = Scents()
    local out = {}
    for _i, kind in ipairs({ "pura", "scentsy", "candle" }) do
        for _j, s in ipairs(m.stock[kind] or {}) do
            local why = S2.lowWhy(s)
            if why then out[#out + 1] = { s = s, why = why } end
        end
    end
    table.sort(out, function(a, b)
        local ra, rb = S2.remaining(a.s), S2.remaining(b.s)
        if ra ~= rb then return ra < rb end
        return a.s.name < b.s.name
    end)
    return out
end

--- Cut `n` things into pages of `per`: the things on page `p`, and how many pages.
function View.slice(list, per, p)
    per = math.max(1, per)
    local pages = math.max(1, math.ceil(#list / per))
    p = clamp(p or 1, 1, pages)
    local out = {}
    for i = (p - 1) * per + 1, math.min(#list, p * per) do out[#out + 1] = list[i] end
    return out, pages, p
end

--- A drawn bottle (SVG), one of four shapes by its name, the liquid in `hex`.
function View.bottleSvg(shape, hex, level)
    local SH = {
        { cap = { 22, 4, 16, 16, 2 }, neck = { 26, 20, 8, 6 }, body = { 14, 26, 32, 70, 4 } },
        { cap = { 24, 6, 12, 18, 6 }, neck = { 27, 24, 6, 8 }, body = { 8, 32, 44, 64, 22 } },
        { cap = { 18, 10, 24, 14, 2 }, neck = { 25, 24, 10, 6 }, body = { 6, 30, 48, 66, 6 } },
        { cap = { 23, 2, 14, 22, 3 }, neck = { 26, 24, 8, 14 }, body = { 12, 38, 36, 58, 10 } },
    }
    local s = SH[((shape or 1) - 1) % 4 + 1]
    local c, n, b = s.cap, s.neck, s.body
    local ih = (b[4] - 6) * clamp(level or 0.7, 0, 1)
    local f = string.format
    return table.concat({
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 100" width="60" height="100">',
        f('<rect x="%d" y="%d" width="%d" height="%d" rx="%d" fill="#3a3a3a" stroke="#111" stroke-width="1.5"/>', c[1], c[2], c[3], c[4], c[5]),
        f('<rect x="%d" y="%d" width="%d" height="%d" fill="#d9d9d9" stroke="#111" stroke-width="1.5"/>', n[1], n[2], n[3], n[4]),
        f('<rect x="%d" y="%d" width="%d" height="%d" rx="%d" fill="#ffffff" stroke="#111" stroke-width="2"/>', b[1], b[2], b[3], b[4], b[5]),
        f('<rect x="%d" y="%.1f" width="%d" height="%.1f" rx="%d" fill="%s"/>', b[1] + 3, b[2] + 3 + (b[4] - 6 - ih), b[3] - 6, ih, math.max(0, b[5] - 3), hex),
        f('<rect x="%d" y="%.1f" width="%d" height="%.1f" fill="#ffffff" stroke="#111" stroke-width="1"/>', b[1] + 6, b[2] + b[4] * 0.32, b[3] - 12, b[4] * 0.26),
        f('<rect x="%d" y="%d" width="3" height="%d" rx="1.5" fill="#ffffff" opacity="0.7"/>', b[1] + 4, b[2] + 6, b[4] - 14),
        '</svg>',
    })
end

--- Words to show: Home Assistant's 🆕 marks taken out (they're in the
--- picks' text for the scripts), spaces tidied.
function View.plain(str)
    return (tostring(str or ""):gsub("\240\159\134\149", ""):gsub("%s%s+", " "))
end

--- What's on in a room, in words: the running pod, the warming bar.
function View.roomOn(room)
    local out = {}
    for _i, sl in ipairs(room.pura and room.pura.slots or {}) do if sl.on and sl.name then out[#out + 1] = sl.name end end
    for _i, w in ipairs(room.warmers or {}) do
        if w.on then out[#out + 1] = room.bar and room.bar.name or _("Scentsy"); break end
    end
    return out
end

--- A drawn Pura pod (SVG): a vial with a cap.
function View.podSvg()
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 100" width="40" height="100"><rect x="12" y="2" width="16" height="14" rx="2" fill="#3a3a3a" stroke="#111" stroke-width="2"/><rect x="6" y="16" width="28" height="80" rx="8" fill="#fff" stroke="#111" stroke-width="2.5"/><rect x="10" y="40" width="20" height="52" rx="5" fill="#bdbdbd"/></svg>'
end

--- A star (SVG), filled or not.
function View.starSvg(on)
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24"><path d="M12 2l2.9 6.6 7.1.6-5.4 4.7 1.6 7-6.2-3.8-6.2 3.8 1.6-7L2 9.2l7.1-.6z" fill="'
        .. (on and "#1a1a1a" or "#ffffff") .. '" stroke="#1a1a1a" stroke-width="1.6" stroke-linejoin="round"/></svg>'
end

---------------------------------------------------------------- the window

local Win = InputContainer:extend{ covers_fullscreen = true, house = nil }
View.Win = Win

function Win:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.colour = require("gzreader_colour").enabled()
    self.pics = {}
    self.got = self.got or Scents().loadCache()
    self:rebuild()
    self.page = self.page or (self.pages[1] or "wear")
    self.at = {}            -- [page] = its page number
    self.stock_kind = nil
    self.zones, self.focus = {}, nil
    self.keys = Device:hasDPad()
    if Device:hasKeys() then
        local g = Device.input.group
        self.key_events = {
            GzClose = { { g.Back } }, GzNext = { { g.PgFwd } }, GzPrev = { { g.PgBack } },
            GzRight = { { "Right" } }, GzLeft = { { "Left" } }, GzDown = { { "Down" } }, GzUp = { { "Up" } },
            GzPress = { { "Press" } },
        }
    end
    if Device:isTouchDevice() then
        local range = function() return self.dimen end
        self.ges_events = {
            GzTap = { GestureRange:new{ ges = "tap", range = range } },
            GzSwipe = { GestureRange:new{ ges = "swipe", range = range } },
        }
    end
end

function Win:getSize() return self.dimen end

function Win:client() return require("gzreader_house").client(self.house.plugin) end

function Win:rebuild()
    local Sc = Scents()
    self.m = Sc.model(self.got and self.got.t, self.got and self.got.lists)
    self.pages = View.pagesFor(self.m)
end

function Win:redraw() UIManager:setDirty(self, function() return "ui", self.dimen end) end

function Win:onCloseWidget()
    self.closed = true
    if self.arm_timer then UIManager:unschedule(self.arm_timer) end
    if self.again then UIManager:unschedule(self.again) end
    for k, bb in pairs(self.pics) do
        if bb then pcall(bb.free, bb) end
        self.pics[k] = nil
    end
    pcall(function() require("gzreader_houseview").free() end)
    if View.instance == self then View.instance = nil end
    -- (the House tab's Scents plate says what's new)
    local house = self.house
    if house and not house.closed and self.got then
        house.scents = self.got
        UIManager:nextTick(function() pcall(house.redraw, house) end)
    end
end

---------------------------------------------------------------- Home Assistant

--- Ask Home Assistant again (in the background); drawn again if something changed.
function Win:refresh(asked)
    if self.fetching or self.closed then return end
    local client = self:client()
    if not client:isConnected() then return end
    Net().run(function()
        if self.fetching or self.closed then return end
        self.fetching = true
        if asked then self:redraw() end
        Async().run(nil, function() return Scents().fetch(client) end, function(got, err)
            self.fetching = false
            if self.closed then return end
            if got then
                local JSON = require("gzreader_json")
                local before = self.got and JSON.encode({ self.got.t, self.got.lists }) or ""
                self.got, self.err = got, nil
                Scents().saveCache(got)
                self:rebuild()
                if not self:hasPage(self.page) then self.page = self.pages[1] or self.page end
                if asked or JSON.encode({ got.t, got.lists }) ~= before then self:redraw() end
                self:pictures()
            elseif err == "no_cards" then
                -- (the Fragrance Cards were taken off this Home Assistant: Scents goes)
                Log().info("scents: this Home Assistant has no Fragrance Cards")
                self.got = nil
                Scents().clearCache()
                local house = self.house
                if house and not house.closed then
                    house.scents = nil
                    UIManager:nextTick(function() pcall(house.redraw, house) end)
                end
                UIManager:close(self)
                UIManager:show(require("ui/widget/infomessage"):new{ text = _("Scents needs the Fragrance Cards dashboard cards in Home Assistant."), timeout = 4 })
            else
                self.err = err
                Log().warn("scents: couldn't update:", tostring(err))
                self:redraw()
            end
        end, "scents")
    end, { reason = "Home Assistant", quiet = not asked })
end

function Win:hasPage(p)
    for _i, q in ipairs(self.pages) do if q == p then return true end end
    return false
end

--- Bring the bottles' pictures to the Kindle, a few at a time.
function Win:pictures(round)
    round = round or 1
    if self.closed or self.picturing or round > 8 then return end
    local lfs = require("libs/libkoreader-lfs")
    local Sc = Scents()
    local want, seen = {}, {}
    local function need(image)
        local path = image and Sc.picturePath(image)
        if path and not seen[image] and lfs.attributes(path, "mode") ~= "file" and not (self.no_picture or {})[image] then
            seen[image] = true
            want[#want + 1] = image
        end
    end
    -- (the pods in the diffusers first: they're on the Home page)
    for _i, room in ipairs(self.m.rooms) do
        for _j, sl in ipairs(room.pura and room.pura.slots or {}) do need(sl.picture) end
    end
    for _i, b in ipairs(self.m.bottles) do if not b.done then need(b.image) end end
    for _i, st in ipairs(self.m.stock.pura or {}) do need(st.picture) end
    if #want == 0 then return end
    local client = self:client()
    self.picturing = true
    Async().run(nil, function() return Sc.fetchPictures(client, want, View.PICTURES) end, function(got)
        self.picturing = false
        if self.closed then return end
        if (tonumber(got) or 0) > 0 then
            self:redraw()
            self:pictures(round + 1)
        else
            -- (none came: don't ask for these again while the window is open)
            self.no_picture = self.no_picture or {}
            for _i, im in ipairs(want) do self.no_picture[im] = true end
        end
    end, "scents", { nice = true })
end

--- Do `what` (Scents.calls): shown at once, sent, then asked again.
function Win:act(what, a, done_text)
    local Sc = Scents()
    local calls = Sc.calls(self.m, what, a)
    if #calls == 0 then return true end
    Sc.applyLocal(self.got.lists, calls)
    self:rebuild()
    self:redraw()
    if done_text then pcall(function() UIManager:show(require("ui/widget/notification"):new{ text = done_text, timeout = 2 }) end) end
    local client = self:client()
    Net().run(function()
        Async().run(nil, function() return Sc.run(client, calls) end, function(ok, err)
            if self.closed then return end
            if not ok then
                Log().warn("scents: a change didn't go through:", tostring(err))
                UIManager:show(require("ui/widget/infomessage"):new{ text = require("gzreader_homeassistant").why(err), timeout = 4 })
            end
            if self.again then UIManager:unschedule(self.again) end
            self.again = function() self.again = nil; self:refresh(false) end
            UIManager:scheduleIn(View.AFTER, self.again)
        end, "scents")
    end, { reason = "Home Assistant" })
    return true
end

--- Two taps: the first arms `key` (its button says Tap again), the
--- second within View.ARM seconds runs `fn`.
function Win:twice(key, fn)
    if self.armed == key then
        self.armed = nil
        if self.arm_timer then UIManager:unschedule(self.arm_timer) end
        return fn()
    end
    self.armed = key
    if self.arm_timer then UIManager:unschedule(self.arm_timer) end
    self.arm_timer = function() self.armed = nil; self:redraw() end
    UIManager:scheduleIn(View.ARM, self.arm_timer)
    self:redraw()
    return true
end

---------------------------------------------------------------- moving about

function Win:go(page)
    self.page, self.open, self.focus = page, nil, nil
    self:redraw()
    return true
end

function Win:turn(by)
    if self.open then return true end
    local n = (self.at[self.page] or 1) + by
    local pages = self.page_count or 1
    if n < 1 or n > pages then
        -- past the last page: the tab's other page (and back); the other tab is a tap on the switch
        local idx
        local mine = View.pagesOfTab(self.pages, self.page)
        for i, p in ipairs(mine) do if p == self.page then idx = i end end
        local to = idx and mine[idx + (by > 0 and 1 or -1)]
        if to then
            self.page, self.focus = to, nil
            self.at[to] = by > 0 and 1 or 99
            self:redraw()
        end
        return true
    end
    self.at[self.page], self.focus = n, nil
    self:redraw()
    return true
end

function Win:onGzClose()
    if self.open then self.open, self.focus = nil, nil; self:redraw(); return true end
    UIManager:close(self)
    return true
end
function Win:onGzNext() return self:turn(1) end
function Win:onGzPrev() return self:turn(-1) end

function Win:moveFocus(by)
    if #self.zones == 0 then return true end
    self.focus = clamp((self.focus or 0) + by, 1, #self.zones)
    self:redraw()
    return true
end
function Win:onGzRight() return self:moveFocus(1) end
function Win:onGzDown() return self:moveFocus(1) end
function Win:onGzLeft() return self:moveFocus(-1) end
function Win:onGzUp() return self:moveFocus(-1) end
function Win:onGzPress()
    local z = self.focus and self.zones[self.focus]
    if z then return z.fn() end
    return true
end

local function inside(r, pos) return r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h end

function Win:onGzTap(_arg, ges)
    for i = #self.zones, 1, -1 do
        local z = self.zones[i]
        if inside(z, ges.pos) then
            self.focus = nil
            return z.fn()
        end
    end
    return true
end

function Win:onGzSwipe(_arg, ges)
    if ges.direction == "west" then return self:turn(1) end
    if ges.direction == "east" then return self:turn(-1) end
    if ges.direction == "south" then return self:onGzClose() end
    return true
end

---------------------------------------------------------------- drawing helpers

local function fill(bb, colour, c, x, y, w, h, r) return require("gzreader_recipebox").fillWith(bb, colour, c, x, y, w, h, r) end

--- An accord's colour as a palette entry, and as #hex for a drawing.
function Win:accord(name)
    local c = View.ACCORDS[tostring(name or ""):lower()]
    if self.colour and c then
        return { 0.3, c }, string.format("#%02x%02x%02x", c[1], c[2], c[3])
    end
    return { 0.45, { 128, 128, 128 } }, "#8a8a8a"
end

--- A place that does something: `fn` on a tap, Press when focused.
function Win:zone(r, fn)
    local z = { x = r.x, y = r.y, w = r.w, h = r.h, fn = fn }
    self.zones[#self.zones + 1] = z
    return z
end

--- Text, cut to `w`; returns its size.
local function text(bb, str, f, x, y, opts)
    return Shop().draw.text(bb, tostring(str or ""), f, x, y, opts)
end

--- `str` cut into lines no wider than `w` in `f` (words kept whole; a word
--- wider than a line on its own line).
local function wrap(str, f, w)
    local RenderText = require("ui/rendertext")
    local out = {}
    for line in (tostring(str or "") .. "\n"):gmatch("(.-)\n") do
        local cur = ""
        for word in line:gmatch("%S+") do
            local try = cur == "" and word or (cur .. " " .. word)
            if cur == "" or RenderText:sizeUtf8Text(0, w * 4, f, try, true, false).x <= w then cur = try
            else out[#out + 1] = cur; cur = word end
        end
        if cur ~= "" then out[#out + 1] = cur end
    end
    return out
end
View.wrap = wrap

--- Text wrapped in `w`, at most `lines` lines (the last one cut with …),
--- drawn without a background: its height.
local function para(bb, str, f, x, y, w, lines, color, bold)
    if not str or str == "" then return 0 end
    local TextWidget = require("ui/widget/textwidget")
    local all = wrap(str, f, w)
    local n = lines and math.min(lines, #all) or #all
    local h = 0
    for i = 1, n do
        local t = all[i]
        if i == n and n < #all then t = table.concat(all, " ", i) end
        local tw = TextWidget:new{ text = t, face = f, fgcolor = color, max_width = w, bold = bold }
        tw:paintTo(bb, x, y + h)
        h = h + tw:getSize().h
        tw:free()
    end
    return h
end

--- A button: a box with its words. `on` filled black. Returns its place.
function Win:button(bb, label, x, y, h, opts)
    opts = opts or {}
    local f = face(opts.size or 14)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = label, face = f, bold = true, fgcolor = opts.on and Blitbuffer.COLOR_WHITE or nil,
        max_width = opts.max_w }
    local sz = t:getSize()
    local w = opts.w or (sz.w + S(24))
    if opts.right then x = x - w end
    local bw = math.max(2, S(2))
    if opts.on then bb:paintRect(x, y, w, h, Blitbuffer.COLOR_BLACK)
    else
        bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(x, y, w, h, opts.dashed and math.max(1, S(1)) or bw, Blitbuffer.COLOR_BLACK)
    end
    t:paintTo(bb, x + math.floor((w - sz.w) / 2), y + math.floor((h - sz.h) / 2))
    t:free()
    return { x = x, y = y, w = w, h = h }
end

--- The two tabs as one switch: a box in halves, the chosen half black, a hard shadow under it
--- (the House board's look). A tap on the other half opens that tab at the page it was left on.
function Win:switch(bb, tabs, x, y, w, h)
    local D = Shop().draw
    local bw = math.max(2, S(2))
    local now = View.tabOf(self.page)
    bb:paintRect(x + S(3), y + S(3), w, h, D.gray(0.4))
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    local each = math.floor(w / #tabs)
    for i, t in ipairs(tabs) do
        local tx = x + (i - 1) * each
        local tw = i == #tabs and (w - (i - 1) * each) or each
        local on = t.id == now
        if on then bb:paintRect(tx, y, tw, h, Blitbuffer.COLOR_BLACK) end
        text(bb, t.label, face(16), tx + math.floor(tw / 2), y + math.floor(h / 2),
            { center = true, middle = true, bold = true, color = on and Blitbuffer.COLOR_WHITE or nil, max_width = tw - S(12) })
        if i > 1 then bb:paintRect(tx, y, bw, h, Blitbuffer.COLOR_BLACK) end
        self:zone({ x = tx, y = y, w = tw, h = h }, function()
            if on then return true end
            self.tab_page = self.tab_page or {}
            self.tab_page[now] = self.page
            local to = self.tab_page[t.id]
            local ok = false
            for _j, p in ipairs(t.pages) do if p == to then ok = true end end
            return self:go(ok and to or t.pages[1])
        end)
    end
    bb:paintBorder(x, y, w, h, bw, Blitbuffer.COLOR_BLACK)
end

--- A label tape (a page's name along the top).
function Win:tape(bb, label, x, y, h, on)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = label:upper(), face = face(14), bold = true, fgcolor = on and Blitbuffer.COLOR_WHITE or nil }
    local sz = t:getSize()
    local w = sz.w + S(28)
    bb:paintRect(x, y, w, h, on and Blitbuffer.COLOR_BLACK or Shop().draw.gray(0.12))
    t:paintTo(bb, x + S(14), y + math.floor((h - sz.h) / 2))
    t:free()
    return { x = x, y = y, w = w, h = h }
end

--- A drawing (SVG) w x h at x, y.
function Win:art(bb, key, svg, x, y, w, h)
    local img = require("gzreader_houseview").artImage({ key = "scent-" .. key, svg = svg }, w, h)
    if img then bb:alphablitFrom(img, x, y, 0, 0, img:getWidth(), img:getHeight()) end
end

--- A picture (an address: Parfumo's, Pura's) in a w x h box, centred,
--- its foot on the box's bottom (`middle`: centred up and down too), when
--- it's on the Kindle: true; else false (nothing drawn).
function Win:picture(bb, image, x, y, w, h, middle)
    local path = image and Scents().picturePath(image)
    if not path or w <= 0 or h <= 0 or require("libs/libkoreader-lfs").attributes(path, "mode") ~= "file" then return false end
    local key = path .. "@" .. w .. "x" .. h
    if self.pics[key] == nil then
        local ok, img = pcall(function()
            local RenderImage = require("ui/renderimage")
            local raw = RenderImage:renderImageFile(path, false)
            if not raw then return false end
            local iw, ih = raw:getWidth(), raw:getHeight()
            local k = math.min(w / iw, h / ih)
            return RenderImage:scaleBlitBuffer(raw, math.max(1, math.floor(iw * k)), math.max(1, math.floor(ih * k)), true)
        end)
        self.pics[key] = ok and img or false
    end
    local img = self.pics[key]
    if not img then return false end
    local iw, ih = img:getWidth(), img:getHeight()
    local px, py = x + math.floor((w - iw) / 2), middle and (y + math.floor((h - ih) / 2)) or (y + h - ih)
    -- (a picture with see-through parts, as Pura's pods: over what's behind it)
    local t = img.getType and img:getType()
    if (t == Blitbuffer.TYPE_BBRGB32 or t == Blitbuffer.TYPE_BB8A) and bb.alphablitFrom then
        bb:alphablitFrom(img, px, py, 0, 0, iw, ih)
    else
        bb:blitFrom(img, px, py, 0, 0, iw, ih)
    end
    return true
end

--- A bottle in a w x h box (its foot on the box's bottom): Parfumo's
--- picture when it's on the Kindle, else a drawn one.
function Win:bottle(bb, b, x, y, w, h)
    if b and b.image and self:picture(bb, b.image, x, y, w, h) then return end
    local hex = select(2, self:accord(b and b.family))
    local shape = (Shop().draw.hash(b and b.name or "") % 4) + 1
    local bh = h
    local bw2 = math.floor(bh * 0.6)
    if bw2 > w then bw2 = w; bh = math.floor(w / 0.6) end
    self:art(bb, "bottle-" .. shape .. "-" .. hex:sub(2), function() return View.bottleSvg(shape, hex, 0.7) end,
        x + math.floor((w - bw2) / 2), y + h - bh, bw2, bh)
end

--- Five stars, `n` filled; each a zone that rates `fn(k)`.
function Win:stars(bb, n, x, y, side, fn)
    for k = 1, 5 do
        local sx = x + (k - 1) * (side + S(4))
        self:art(bb, "star-" .. (k <= n and "on" or "off"), function() return View.starSvg(k <= n) end, sx, y, side, side)
        if fn then self:zone({ x = sx - S(2), y = y - S(4), w = side + S(4), h = side + S(8) }, function() return fn(k) end) end
    end
    return 5 * (side + S(4))
end

--- A bar `pct` (0–100) full, w x h.
function Win:bar(bb, x, y, w, h, pct, low)
    local bw = math.max(1, S(1))
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    fill(bb, self.colour, low and View.PAL.low or View.PAL.level, x, y, math.floor(w * clamp(pct or 0, 0, 100) / 100), h)
    bb:paintBorder(x, y, w, h, bw, Blitbuffer.COLOR_BLACK)
end

---------------------------------------------------------------- the frame

function Win:paintTo(bb, x, y)
    local D = Shop().draw
    local W, H = self.dimen.w, self.dimen.h
    self.zones = {}
    self.page_count = 1
    fill(bb, self.colour, View.PAL.wall, x, y, W, H)
    -- the top: back to the House tab, the title, when it was updated
    local top_h = S(50)
    bb:paintRect(x, y, W, top_h, Blitbuffer.COLOR_WHITE)
    bb:paintRect(x, y + top_h - math.max(1, S(1)), W, math.max(1, S(1)), D.gray(0.4))
    local back = self:button(bb, self.open and ("‹ " .. View.LABELS[self.page]) or ("‹ " .. _("House")), x + S(10), y + S(7), top_h - S(14), { size = 14 })
    self:zone(back, function() return self:onGzClose() end)
    text(bb, _("Scents"), face(18), x + math.floor(W / 2), y + math.floor(top_h / 2), { center = true, middle = true, bold = true })
    local status = self.fetching and _("updating…") or (self.err and require("gzreader_homeassistant").why(self.err))
        or (self.got and self.got.at and T(_("updated %1"), os.date("%H:%M", self.got.at))) or _("Loading…")
    text(bb, status, face(12), x + W - S(12) - S(140), y + math.floor(top_h / 2), { middle = true, max_width = S(140), color = D.gray(0.8) })
    self:zone({ x = x + W - S(160), y = y, w = S(160), h = top_h }, function() self:refresh(true); return true end)
    if not self.got then
        text(bb, self.err and require("gzreader_homeassistant").why(self.err) or _("Loading…"), face(16), x + math.floor(W / 2), y + math.floor(H / 2), { center = true })
        return self:paintFocus(bb)
    end
    if #self.pages == 0 then
        para(bb, _("Nothing here yet. Scents shows the to-do lists of your perfumes, Pura pods, Scentsy bars and candles, and the wear and scent suggestions (input_text.wear_suggestion_day, input_text.scent_suggestion_<room>) from Home Assistant."),
            face(15), x + S(24), y + top_h + S(30), W - S(48))
        return self:paintFocus(bb)
    end
    -- the two tabs (Personal | Home), then the chosen tab's pages on tapes
    local ty = y + top_h + S(10)
    local tx = x + S(14)
    local th = S(36)
    if not self.open then
        local tabs = View.tabsFor(self.pages)
        if #tabs > 1 then
            self:switch(bb, tabs, x + S(14), ty, W - S(28), S(44))
            ty = ty + S(44) + S(10)
        end
        local mine = View.pagesOfTab(self.pages, self.page)
        for _i, p in ipairs(#mine > 1 and mine or {}) do
            local r = self:tape(bb, View.LABELS[p], tx, ty, th, p == self.page)
            self:zone(r, function() return self:go(p) end)
            tx = tx + r.w + S(8)
        end
    end
    local body = { x = x, y = ty + th + S(10), w = W, h = H - (ty + th + S(10) - y) }
    if self.open then body = { x = x, y = y + top_h + S(8), w = W, h = H - top_h - S(8) } end
    local right = x + W - S(14)
    local ok, err = pcall(function()
        if self.open and self.open.kind == "bottle" then self:paintBottleCard(bb, body)
        elseif self.open and self.open.kind == "stock" then self:paintStockCard(bb, body)
        elseif self.page == "wear" then self:paintWear(bb, body, { x = right, y = ty, h = th })
        elseif self.page == "shelf" then self:paintShelf(bb, body, { x = right, y = ty, h = th })
        elseif self.page == "home" then self:paintHome(bb, body, { x = right, y = ty, h = th })
        elseif self.page == "stock" then self:paintStock(bb, body, { x = right, y = ty, h = th }) end
    end)
    if not ok then Log().warn("scents: drawing", self.page, tostring(err)) end
    self:paintFocus(bb)
end

function Win:paintFocus(bb)
    local z = self.keys and self.focus and self.zones[self.focus]
    if z then Shop().draw.focusRing(bb, z) end
end

--- Page N of M along the foot, with its arrows.
function Win:paintFoot(bb, body, pages, at)
    self.page_count = pages
    if pages <= 1 then return end
    local D = Shop().draw
    local h = S(40)
    local y = body.y + body.h - h - S(8)
    local mid = body.x + math.floor(body.w / 2)
    text(bb, T(_("Page %1 of %2"), at, pages), face(13), mid, y + math.floor(h / 2), { center = true, middle = true, color = D.gray(0.85) })
    if at > 1 then self:zone(self:button(bb, "‹", body.x + S(14), y, h, { w = S(56) }), function() return self:turn(-1) end) end
    if at < pages then self:zone(self:button(bb, "›", body.x + body.w - S(14), y, h, { w = S(56), right = true }), function() return self:turn(1) end) end
end

function Win:footRoom() return S(56) end

---------------------------------------------------------------- Wear

function Win:paintWear(bb, body, corner)
    local D = Shop().draw
    local m = self.m
    local today = Scents().today()
    if m.wear_refresh then
        local armed = self.armed == "new_wear"
        local r = self:button(bb, armed and _("Tap again") or _("New pick"), corner.x, corner.y, corner.h, { right = true, on = armed })
        self:zone(r, function() return self:twice("new_wear", function() return self:act("new_wear", {}, _("Picking something to wear…")) end) end)
    end
    local picks = View.picks(m, today)
    local mx = S(12)
    local x0, w = body.x + mx, body.w - 2 * mx
    local bottom = body.y + body.h - S(8)
    -- the mirror and the tray, the bottles standing on it
    local mh = clamp(math.floor(body.h * 0.30), S(160), S(340))
    local my = body.y + S(2)
    local mirror = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 300" width="640" height="300" preserveAspectRatio="none"><path d="M60 300 V130 A260 120 0 0 1 580 130 V300" fill="#f2f2f2" stroke="#111" stroke-width="4"/><path d="M78 300 V136 A242 106 0 0 1 562 136 V300" fill="none" stroke="#999" stroke-width="2"/><path d="M140 84 L210 56 M150 106 L250 64" stroke="#d6d6d6" stroke-width="7" stroke-linecap="round"/></svg>'
    self:art(bb, "mirror", function() return mirror end, x0 + S(30), my, w - S(60), mh - S(16))
    local tray_y = my + mh - S(20)
    local slots = #picks
    for i, p in ipairs(picks) do
        local cx = x0 + math.floor(w * (2 * i - 1) / (2 * math.max(1, slots)))
        local bh = mh - S(50)
        local bw = math.floor(bh * 0.8)
        self:bottle(bb, p.bottle, cx - math.floor(bw / 2), tray_y - bh + S(2), bw, bh)
        -- the tag beside it
        local label = p.key == "day" and _("Today") or _("Tonight")
        local tw = require("ui/widget/textwidget"):new{ text = label, face = D.hand(24), bold = true }
        local tsz = tw:getSize()
        local tgx, tgy = cx - math.floor(bw / 2) - tsz.w - S(10), tray_y - math.floor(bh * 0.7)
        if tgx < x0 then tgx = cx + math.floor(bw / 2) + S(10) end
        bb:paintRect(tgx - S(8), tgy - S(2), tsz.w + S(16), tsz.h + S(4), Blitbuffer.COLOR_WHITE)
        bb:paintBorder(tgx - S(8), tgy - S(2), tsz.w + S(16), tsz.h + S(4), math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
        tw:paintTo(bb, tgx, tgy)
        tw:free()
    end
    fill(bb, self.colour, View.PAL.tray, x0, tray_y, w, S(16), S(4))
    bb:paintBorder(x0, tray_y, w, S(16), math.max(2, S(2)), Blitbuffer.COLOR_BLACK, S(4))
    -- the cards: side by side when there are two, as tall as they need
    local cy = tray_y + S(26)
    local gap = S(12)
    local cw = slots > 1 and math.floor((w - gap) / 2) or w
    local ch = slots > 1 and S(310) or S(270)
    local also = View.alsoGood(m, picks, 8)
    -- (the runner-ups' shelf gets what's left, at least View.ALSO_MIN; the cards give way)
    local room_left = bottom - cy - ch
    if #also > 0 and room_left < S(View.ALSO_MIN) then ch = math.max(S(250), bottom - cy - S(View.ALSO_MIN)) end
    if #also == 0 then ch = math.min(bottom - cy, S(420)) end
    for i, p in ipairs(picks) do
        self:paintPickCard(bb, p, x0 + (i - 1) * (cw + gap), cy, cw, ch, today)
    end
    if slots == 0 then
        para(bb, _("No pick yet. Tap New pick."), face(16), x0, cy, w)
        ch = S(40)
    end
    -- also good: the runner-ups standing on a shelf, their pictures, names and scores
    if #also > 0 then
        local sy = cy + ch + S(14)
        local sh = bottom - sy
        if sh >= S(110) then
            text(bb, _("Also good"), face(13), x0, sy, { bold = true })
            local ty = sy + S(22)
            local th = sh - S(22)
            local tile = clamp(math.floor(w / math.min(#also, 5)), S(100), S(140))
            local n = math.min(#also, math.floor(w / tile))
            tile = math.floor(w / math.max(1, n))
            local img_h = th - S(48)
            for i = 1, n do
                local o = also[i]
                local tx = x0 + (i - 1) * tile
                local key = "wear:" .. o.bottle.uid
                local armed = self.armed == key
                self:bottle(bb, o.bottle, tx + S(10), ty, tile - S(20), img_h)
                local label = armed and _("Tap again: wear it") or (o.bottle.name .. (o.score and (" · " .. o.score) or ""))
                para(bb, label, face(12), tx + S(4), ty + img_h + S(10), tile - S(8), 2, nil, armed)
                self:zone({ x = tx, y = ty, w = tile, h = th }, function()
                    return self:twice(key, function() return self:act("wear", { b = o.bottle }, T(_("Wearing %1 today"), o.bottle.name)) end)
                end)
            end
            fill(bb, self.colour, View.PAL.tray, x0, ty + img_h + S(2), w, S(6))
            bb:paintRect(x0, ty + img_h + S(8), w, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
        end
    end
end

function Win:paintPickCard(bb, p, x, y, w, h, today)
    local D = Shop().draw
    local b = p.bottle
    local bw = math.max(2, S(2))
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(x, y, w, h, bw, Blitbuffer.COLOR_BLACK)
    local px, pw = x + S(14), w - S(28)
    local cy = y + S(12)
    -- the score in a ring, the name
    if p.pick.score then
        local r = S(17)
        bb:paintCircle(x + w - S(14) - r, cy + r, r, Blitbuffer.COLOR_BLACK, math.max(1, S(2)))
        text(bb, tostring(p.pick.score), face(13), x + w - S(14) - r, cy + r, { center = true, middle = true, bold = true })
        pw = pw - 2 * r - S(8)
    end
    cy = cy + para(bb, View.plain(p.pick.name), face(19), px, cy, pw, 2)
    local sub = {}
    if b and b.brand and not p.pick.name:lower():find(b.brand:lower(), 1, true) then sub[#sub + 1] = b.brand end
    if b and b.stars > 0 then sub[#sub + 1] = T(_("%1/5"), b.stars) end
    if b then sub[#sub + 1] = Scents().wornAgo(b.last, today) end
    if #sub > 0 then cy = cy + text(bb, table.concat(sub, " · "), face(13), px, cy + S(2), { max_width = w - S(28), color = D.gray(0.8) }).h + S(4) end
    if b and b.dupe then cy = cy + text(bb, T(_("Dupe of %1"), b.dupe), face(13), px, cy, { max_width = w - S(28), bold = true }).h + S(4) end
    -- accords and how long it lasts
    if b then
        local ax = px
        local chips = {}
        for k = 1, math.min(3, #b.accords) do chips[#chips + 1] = b.accords[k] end
        if b.longevity then chips[#chips + 1] = T(_("lasts %1/10"), b.longevity) end
        for _i, c in ipairs(chips) do
            local tw = require("ui/widget/textwidget"):new{ text = c, face = face(12) }
            local sz = tw:getSize()
            if ax + sz.w + S(14) > x + w - S(14) then tw:free() break end
            local pal = self:accord(c)
            if self.colour and View.ACCORDS[c:lower()] then fill(bb, true, pal, ax, cy, sz.w + S(14), sz.h + S(6)) end
            bb:paintBorder(ax, cy, sz.w + S(14), sz.h + S(6), math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
            tw:paintTo(bb, ax + S(7), cy + S(3))
            ax = ax + sz.w + S(20)
            tw:free()
        end
        cy = cy + S(30)
    end
    -- the buttons at the foot, the reason above them
    local bh = S(44)
    local by = y + h - bh - S(12)
    local stars_side = S(24)
    local stars_y = by - stars_side - S(12)
    if b then
        self:stars(bb, b.stars, px, stars_y, stars_side, function(k) return self:act("rate", { b = b, n = k }, T(_("Rated %1 of 5"), k)) end)
    end
    local lines = math.max(1, math.floor((stars_y - S(6) - cy) / S(22)))
    if p.pick.reason ~= "" then para(bb, View.plain(p.pick.reason), face(14), px, cy + S(4), w - S(28), lines) end
    if b then
        local bx = px
        if b.last == today then
            local r = self:button(bb, _("Worn today"), bx, by, bh, { size = 14, dashed = true })
            bx = bx + r.w + S(8)
        else
            local r = self:button(bb, p.key == "day" and _("Wearing it") or _("Wear tonight"), bx, by, bh, { size = 14, on = true })
            self:zone(r, function() return self:act("wear", { b = b }, T(_("Wearing %1"), b.name)) end)
            bx = bx + r.w + S(8)
        end
        if self.m.scripts.fragrance_feedback then
            local up = self:button(bb, "👍", bx, by, bh, { w = S(52), size = 20 })
            self:zone(up, function() return self:act("up", { b = b }, T(_("Noted: more like %1"), b.name)) end)
            local down = self:button(bb, "👎", up.x + up.w + S(8), by, bh, { w = S(52), size = 20 })
            self:zone(down, function() return self:act("down", { b = b }, T(_("Noted: less like %1"), b.name)) end)
        end
        -- the card's name opens the bottle
        self:zone({ x = x, y = y, w = w, h = math.max(S(40), stars_y - y - S(30)) }, function()
            self.open = { kind = "bottle", uid = b.uid }; self.focus = nil; self:redraw(); return true end)
    else
        text(bb, _("Not on your perfume list"), face(13), px, by + math.floor(bh / 2), { middle = true, color = D.gray(0.8) })
    end
end

---------------------------------------------------------------- Shelf

function Win:paintShelf(bb, body, corner)
    local D = Shop().draw
    local m = self.m
    local finished = self.finished == true
    local all = View.shelfBottles(m, finished, nil, self.q)
    local fams = View.families(all)
    if self.family then
        local still = false
        for _i, f in ipairs(fams) do if f.name == self.family then still = true end end
        if not still then self.family = nil end
    end
    local list = View.shelfBottles(m, finished, self.family, self.q)
    -- Search, in the corner
    local sr = self:button(bb, self.q and self.q ~= "" and T(_("Search: %1"), self.q) or _("Search"), corner.x, corner.y, corner.h, { right = true, max_w = S(200) })
    self:zone(sr, function() return self:search() end)
    -- the cabinet
    local mx = S(16)
    local cab = { x = body.x + mx, y = body.y, w = body.w - 2 * mx }
    local base_h = S(108)
    cab.h = body.h - S(70) - base_h
    local frame = S(10)
    fill(bb, self.colour, View.PAL.wood, cab.x, cab.y, cab.w, cab.h + base_h, S(6))
    bb:paintBorder(cab.x, cab.y, cab.w, cab.h + base_h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK, S(6))
    local inner = { x = cab.x + frame, y = cab.y + frame, w = cab.w - 2 * frame, h = cab.h - frame }
    fill(bb, self.colour, View.PAL.glass, inner.x, inner.y, inner.w, inner.h)
    local cell_w = S(118)
    local cols = math.max(2, math.floor(inner.w / cell_w))
    cell_w = math.floor(inner.w / cols)
    local row_h = S(206)
    local rows = math.max(1, math.floor(inner.h / row_h))
    row_h = math.floor(inner.h / rows)
    local shown, pages, at = View.slice(list, cols * rows, self.at.shelf)
    self.at.shelf = at
    for i, b in ipairs(shown) do
        local r, c = math.floor((i - 1) / cols), (i - 1) % cols
        local cx, cy = inner.x + c * cell_w, inner.y + r * row_h
        local img_h = row_h - S(84)
        self:bottle(bb, b, cx + S(8), cy + S(6), cell_w - S(16), img_h)
        local name_y = cy + S(6) + img_h + S(14)
        para(bb, b.name, face(12), cx + S(4), name_y, cell_w - S(8), 2)
        local sub = b.pending and _("Looking up…") or b.not_found and _("Not on Parfumo")
            or (b.stars > 0 and (T(_("%1/5"), b.stars) .. " · ") or "") .. (b.last and Scents().wornAgo(b.last) or (b.dupe and T(_("dupe of %1"), b.dupe)) or b.family)
        text(bb, sub, face(11), cx + S(4), cy + row_h - S(16), { max_width = cell_w - S(8), color = D.gray(0.8) })
        self:zone({ x = cx, y = cy, w = cell_w, h = row_h }, function() self.open = { kind = "bottle", uid = b.uid }; self.focus = nil; self:redraw(); return true end)
    end
    -- the glass shelves under each row
    for r = 1, rows do
        local sy = inner.y + (r - 1) * row_h + S(6) + row_h - S(84)
        fill(bb, self.colour, View.PAL.shelf, inner.x, sy, inner.w, S(8))
        bb:paintRect(inner.x, sy, inner.w, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    end
    if #list == 0 then
        para(bb, finished and _("Nothing finished yet.") or _("Nothing matches."), face(15), inner.x + S(16), inner.y + S(30), inner.w - S(32))
    end
    -- the base: All, the main accords, Finished
    local by = cab.y + cab.h + S(14)
    local bx = cab.x + frame + S(4)
    local bh = S(40)
    local limit = cab.x + cab.w - frame - S(4)
    local chips = { { label = T(_("All %1"), #all), on = self.family == nil, fn = function() self.family = nil end } }
    for _i, f in ipairs(fams) do
        chips[#chips + 1] = { label = f.name .. " " .. f.n, on = self.family == f.name, family = f.name, fn = function() self.family = f.name end }
    end
    local done_n = #View.shelfBottles(m, true, nil, nil)
    if done_n > 0 or finished then
        chips[#chips + 1] = { label = finished and _("On the shelf") or T(_("Finished %1"), done_n), last = true, fn = function() self.finished = not finished; self.family = nil end }
    end
    local line = 0
    for _i, c in ipairs(chips) do
        local tw = require("ui/widget/textwidget"):new{ text = c.label, face = face(13), bold = true }
        local need = tw:getSize().w + S(24)
        tw:free()
        if bx + need > limit then
            line = line + 1
            if line > 1 then break end
            bx = cab.x + frame + S(4)
            by = by + bh + S(8)
        end
        local r = self:button(bb, c.label, bx, by, bh, { size = 13, on = c.on })
        if self.colour and c.family and not c.on and View.ACCORDS[c.family:lower()] then
            fill(bb, true, (self:accord(c.family)), r.x + S(2), r.y + S(2), r.w - S(4), math.max(2, S(5)))
        end
        self:zone(r, function() c.fn(); self.at.shelf = 1; self:redraw(); return true end)
        bx = bx + r.w + S(8)
    end
    self:paintFoot(bb, body, pages, at)
end

function Win:search()
    local InputDialog = require("ui/widget/inputdialog")
    local d
    d = InputDialog:new{
        title = _("Search the shelf"), input = self.q or "", input_hint = _("name, brand, note or accord"),
        buttons = { {
            { text = _("Clear"), callback = function() UIManager:close(d); self.q = nil; self.at.shelf = 1; self:redraw() end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = Scents().trim(d:getInputText())
                UIManager:close(d)
                self.q = q ~= "" and q or nil
                self.at.shelf = 1
                self:redraw()
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return true
end

---------------------------------------------------------------- a bottle's card

function Win:bottleOpen()
    for _i, b in ipairs(self.m.bottles) do if b.uid == self.open.uid then return b end end
    return nil
end

function Win:paintBottleCard(bb, body)
    local D = Shop().draw
    local b = self:bottleOpen()
    if not b then self.open = nil; return end
    local today = Scents().today()
    local mx = S(18)
    local c = { x = body.x + mx, y = body.y + S(8), w = body.w - 2 * mx, h = body.h - S(30) }
    bb:paintRect(c.x + S(6), c.y + S(6), c.w, c.h, D.gray(0.35))
    fill(bb, self.colour, View.PAL.paper, c.x, c.y, c.w, c.h)
    bb:paintBorder(c.x, c.y, c.w, c.h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    local px = c.x + S(20)
    local pw = c.w - S(40)
    local img = clamp(math.floor(c.w * 0.32), S(120), S(300))
    local iy = c.y + S(20)
    bb:paintRect(px, iy, img, math.floor(img * 1.2), Blitbuffer.COLOR_WHITE)
    bb:paintBorder(px, iy, img, math.floor(img * 1.2), math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    self:bottle(bb, b, px + S(8), iy + S(8), img - S(16), math.floor(img * 1.2) - S(16))
    local rx = px + img + S(18)
    local rw = c.x + c.w - S(20) - rx
    local ry = iy
    ry = ry + para(bb, b.name, face(24), rx, ry, rw, 3)
    local facts = {}
    for _i, v in ipairs({ b.brand, b.kind, b.size }) do if v then facts[#facts + 1] = v end end
    if #facts > 0 then ry = ry + S(4) + para(bb, table.concat(facts, " · "), face(13), rx, ry + S(4), rw, 2, D.gray(0.85)) end
    if b.dupe then ry = ry + S(4) + text(bb, T(_("Dupe of %1"), b.dupe), face(14), rx, ry + S(4), { bold = true, max_width = rw }).h end
    local worn = Scents().wornAgo(b.last, today)
    if b.liked > 0 or b.disliked > 0 then worn = worn .. " · " .. T(_("liked %1 · not %2"), b.liked, b.disliked) end
    ry = ry + S(6) + text(bb, worn, face(13), rx, ry + S(6), { max_width = rw, color = D.gray(0.85) }).h
    ry = ry + S(10)
    self:stars(bb, b.stars, rx, ry, S(30), function(k) return self:act("rate", { b = b, n = k }, T(_("Rated %1 of 5"), k)) end)
    ry = ry + S(42)
    local ax = rx
    for _i, a in ipairs(b.accords) do
        local tw = require("ui/widget/textwidget"):new{ text = a, face = face(13) }
        local sz = tw:getSize()
        if ax + sz.w + S(16) > rx + rw then tw:free() break end
        if self.colour and View.ACCORDS[a:lower()] then fill(bb, true, (self:accord(a)), ax, ry, sz.w + S(16), sz.h + S(6)) end
        bb:paintBorder(ax, ry, sz.w + S(16), sz.h + S(6), math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
        tw:paintTo(bb, ax + S(8), ry + S(3))
        ax = ax + sz.w + S(22)
        tw:free()
    end
    local y = math.max(ry + S(40), iy + math.floor(img * 1.2) + S(18))
    -- notes and your own lines
    if b.pending then y = y + para(bb, _("Home Assistant is looking it up on Parfumo…"), face(14), px, y, pw, 2) + S(8) end
    if b.not_found then y = y + para(bb, _("Parfumo didn't find this one. In Home Assistant, paste its Parfumo page link on the Parfumo: line and look it up again."), face(14), px, y, pw, 3) + S(8) end
    if b.notes then
        text(bb, _("NOTES"), face(12), px, y, { bold = true })
        y = y + para(bb, b.notes, face(14), px + S(76), y - S(2), pw - S(76), 3) + S(10)
    end
    local mine = {}
    if b.mine then mine[#mine + 1] = b.mine end
    if b.rule then mine[#mine + 1] = b.rule end
    if #mine > 0 then
        text(bb, _("YOURS"), face(12), px, y + S(4), { bold = true })
        y = y + para(bb, table.concat(mine, " · "), D.hand(22), px + S(76), y - S(2), pw - S(76), 2) + S(10)
    end
    -- the meters and the seasons, side by side
    local half = math.floor((pw - S(20)) / 2)
    local my0 = y
    local any_meter = false
    for _i, mt in ipairs({ { _("Parfumo"), b.score }, { _("Longevity"), b.longevity }, { _("Sillage"), b.sillage } }) do
        if mt[2] then
            any_meter = true
            text(bb, mt[1], face(13), px, y + S(8), { middle = true })
            self:bar(bb, px + S(96), y, half - S(140), S(16), mt[2] * 10)
            text(bb, tostring(mt[2]), face(13), px + half - S(36), y + S(8), { middle = true, bold = true })
            y = y + S(28)
        end
    end
    local sy = my0
    if #b.seasons > 0 then
        local sx = px + half + S(20)
        text(bb, _("SEASONS · VOTES"), face(11), sx, sy, { bold = true })
        local top = b.seasons[1][2]
        local bars_h = S(56)
        local n = math.min(4, #b.seasons)
        local bw2 = math.floor((half - S(10) * (n - 1)) / n)
        for k = 1, n do
            local sname, v = b.seasons[k][1], b.seasons[k][2]
            local hh = math.max(S(3), math.floor(bars_h * v / math.max(1, top)))
            local bx = sx + (k - 1) * (bw2 + S(10))
            local base = sy + S(20) + bars_h
            local col = ({ winter = { 0.25, { 110, 160, 220 } }, fall = { 0.75, { 210, 110, 50 } }, autumn = { 0.75, { 210, 110, 50 } },
                spring = { 0.45, { 130, 190, 100 } }, summer = { 0.6, { 240, 190, 60 } } })[sname:lower()] or { 0.5, { 140, 140, 140 } }
            fill(bb, self.colour, col, bx, base - hh, bw2, hh)
            bb:paintBorder(bx, base - hh, bw2, hh, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
            text(bb, sname .. " " .. math.floor(v + 0.5) .. "%", face(10), bx + math.floor(bw2 / 2), base + S(4), { center = true, max_width = bw2 + S(8) })
        end
        sy = sy + S(20) + bars_h + S(24)
    end
    y = math.max(y, sy) + S(6)
    if not any_meter and #b.seasons == 0 then y = my0 end
    if #b.occasions > 0 then
        local occ = {}
        for k = 1, math.min(4, #b.occasions) do occ[#occ + 1] = b.occasions[k][1] .. " " .. math.floor(b.occasions[k][2] + 0.5) .. "%" end
        text(bb, _("OCCASIONS"), face(11), px, y, { bold = true })
        para(bb, table.concat(occ, " · "), face(13), px + S(96), y - S(2), pw - S(96), 2)
    end
    -- the buttons
    local bh = S(46)
    local by = c.y + c.h - bh - S(16)
    local bx = px
    if not b.done then
        if b.last == today then
            local r = self:button(bb, _("Worn today"), bx, by, bh, { dashed = true })
            bx = bx + r.w + S(10)
        else
            local r = self:button(bb, _("Wearing it"), bx, by, bh, { on = true })
            self:zone(r, function() return self:act("wear", { b = b }, T(_("Wearing %1"), b.name)) end)
            bx = bx + r.w + S(10)
        end
        if self.m.scripts.fragrance_feedback then
            local up = self:button(bb, "👍 " .. _("More like it"), bx, by, bh)
            self:zone(up, function() return self:act("up", { b = b }, T(_("Noted: more like %1"), b.name)) end)
            local dn = self:button(bb, "👎 " .. _("Less"), up.x + up.w + S(10), by, bh)
            self:zone(dn, function() return self:act("down", { b = b }, T(_("Noted: less like %1"), b.name)) end)
        end
        local key = "finish:" .. b.uid
        local armed = self.armed == key
        local fr = self:button(bb, armed and _("Tap again") or _("Finished it"), c.x + c.w - S(20), by, bh, { right = true, dashed = not armed, on = armed })
        self:zone(fr, function() return self:twice(key, function()
            self.open = nil
            return self:act("finish", { b = b }, T(_("%1 moved to Finished."), b.name))
        end) end)
    else
        local r = self:button(bb, _("Back on the shelf"), bx, by, bh, { on = true })
        self:zone(r, function() return self:act("restock", { b = b }, T(_("%1 is back on the shelf."), b.name)) end)
    end
end

---------------------------------------------------------------- Home

function Win:paintHome(bb, body, corner)
    local D = Shop().draw
    local m = self.m
    if m.home_refresh then
        local armed = self.armed == "new_home"
        local r = self:button(bb, armed and _("Tap again") or _("New picks"), corner.x, corner.y, corner.h, { right = true, on = armed })
        self:zone(r, function() return self:twice("new_home", function() return self:act("new_home", {}, _("Picking today's scents…")) end) end)
    end
    local mx = S(12)
    local x0, w = body.x + mx, body.w - 2 * mx
    local y = body.y + S(2)
    -- the whole home's line, on the first page
    if m.whole and (self.at.home or 1) == 1 then
        y = y + para(bb, View.plain(m.whole), D.hand(21), x0 + S(4), y, w - S(8), 2) + S(6)
    end
    -- the rooms as cards: as many rows as fit at View.ROOM_MIN, each as tall as the page allows
    local bottom = body.y + body.h - self:footRoom()
    local gap = S(12)
    local cols = w >= S(760) and 2 or 1
    local rows = math.max(1, math.floor((bottom - y + gap) / (S(View.ROOM_MIN) + gap)))
    local shown, pages, at = View.slice(m.rooms, cols * rows, self.at.home)
    self.at.home = at
    -- (with rooms enough for fewer rows, those rows get the room)
    local used = math.max(1, math.ceil(#shown / cols))
    local ch = math.min(math.floor((bottom - y - gap * (used - 1)) / used), S(View.ROOM_MAX))
    local cw = math.floor((w - gap * (cols - 1)) / cols)
    for i, room in ipairs(shown) do
        local r, c = math.floor((i - 1) / cols), (i - 1) % cols
        self:paintRoom(bb, room, x0 + c * (cw + gap), y + r * (ch + gap), cw, ch)
    end
    self:paintFoot(bb, body, pages, at)
end

--- One room's card: its name and what's on, its Pura's pods, Scentsy
--- warmer and candle lamp along a shelf, today's pick on a note under them.
function Win:paintRoom(bb, room, x, y, w, h)
    local D = Shop().draw
    local bw = math.max(2, S(2))
    bb:paintRect(x + S(4), y + S(4), w, h, D.gray(0.25))
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(x, y, w, h, bw, Blitbuffer.COLOR_BLACK, S(6))
    local pad = S(10)
    local ix, iw = x + pad, w - 2 * pad
    -- the name, and what's on in the room
    local tape = self:tape(bb, room.name, ix, y + pad, S(30), true)
    local on = View.roomOn(room)
    if #on > 0 then
        text(bb, T(_("On: %1"), table.concat(on, ", ")), face(13), tape.x + tape.w + S(12), y + pad + S(15),
            { middle = true, bold = true, max_width = ix + iw - (tape.x + tape.w + S(12)) })
    end
    local top = y + pad + S(30) + S(8)
    local p = room.pick
    local note_h = p and clamp(math.floor(h * 0.36), S(96), S(160)) or 0
    local dev_h = y + h - pad - top - (p and (note_h + S(8)) or 0)
    local label_h = S(40)                      -- a fitting's name and state under it
    local fit_h = dev_h - label_h              -- the fittings themselves
    -- what's in the room, side by side: the pods, the warmer, the lamp
    local items = {}
    if room.pura then for k, sl in ipairs(room.pura.slots) do items[#items + 1] = { kind = "pod", k = k, sl = sl, w = 1 } end end
    if #room.warmers > 0 or room.bar then items[#items + 1] = { kind = "warmer", w = 1.1 } end
    if room.lamp then items[#items + 1] = { kind = "lamp", w = 0.9 } end
    local units = 0
    for _i, it in ipairs(items) do units = units + it.w end
    local igap = S(10)
    -- (each fitting as big as the height allows, spread evenly across the card)
    local unit = units > 0 and math.min(math.floor((iw - igap * (#items - 1)) / units), math.floor(fit_h * 0.75), S(150)) or 0
    local slot = #items > 0 and math.floor(iw / #items) or iw
    -- (the shelf they stand on)
    if #items > 0 then
        fill(bb, self.colour, View.PAL.tray, ix, top + fit_h - S(2), iw, S(6))
        bb:paintRect(ix, top + fit_h + S(4), iw, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    end
    for i, it in ipairs(items) do
        local iw2 = math.min(math.floor(unit * it.w), slot - igap)
        local fx = ix + (i - 1) * slot + math.floor((slot - iw2) / 2)
        if it.kind == "pod" then
            local sl = it.sl
            local px, py, pw, ph = fx, top, iw2, fit_h - S(6)
            local left = sl.left or 0
            local low = left <= 20
            local col = low and View.PAL.low or View.PAL.level
            if self.colour and sl.color and not low then
                col = { 0.55, { tonumber(sl.color:sub(2, 3), 16), tonumber(sl.color:sub(4, 5), 16), tonumber(sl.color:sub(6, 7), 16) } }
            end
            bb:paintRect(px, py, pw, ph, Blitbuffer.COLOR_WHITE)
            local bar_h = math.max(S(8), math.floor(ph * 0.08))
            local by = py + ph - bar_h - S(6)
            if not (sl.picture and self:picture(bb, sl.picture, px + S(4), py + S(4), pw - S(8), by - py - S(8), true)) then
                -- (no picture yet: a drawn pod)
                self:art(bb, "pod", function() return View.podSvg() end, px + math.floor(pw * 0.2), py + S(6), math.floor(pw * 0.6), by - py - S(12))
            end
            self:bar(bb, px + S(6), by, pw - S(12), bar_h, left, low)
            if self.colour and sl.color and not low then fill(bb, true, col, px + S(6) + 1, by + 1, math.max(0, math.floor((pw - S(12)) * left / 100) - 2), bar_h - 2) end
            bb:paintBorder(px, py, pw, ph, sl.on and math.max(4, S(4)) or bw, Blitbuffer.COLOR_BLACK, S(10))
            local cap = (sl.left and (math.floor(sl.left + 0.5) .. "%") or "—") .. (sl.on and (" · " .. _("on")) or "")
            text(bb, cap, face(12), px + math.floor(pw / 2), top + fit_h + S(8), { center = true, bold = sl.on, max_width = pw + S(8) })
            text(bb, sl.name or _("empty"), face(11), px + math.floor(pw / 2), top + fit_h + S(24), { center = true, max_width = slot - S(4), color = D.gray(0.85) })
            self:zone({ x = px, y = py, w = pw, h = fit_h + label_h }, function()
                return self:act("pod", { room = room, slot = it.k }, sl.on and T(_("%1: Pura off"), room.name) or T(_("%1: %2"), room.name, sl.name or ""))
            end)
        elseif it.kind == "warmer" then
            local won = false
            for _k, wm in ipairs(room.warmers) do won = won or wm.on end
            local svg = string.format('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 110 104" width="110" height="104"><path d="M30 50 Q55 26 80 50" fill="none" stroke="#111" stroke-width="2.5"/><ellipse cx="55" cy="50" rx="30" ry="7" fill="#9a9a9a" stroke="#111" stroke-width="2"/><path d="M24 54 L32 96 H78 L86 54" fill="#ffffff" stroke="#111" stroke-width="2.5"/><circle cx="55" cy="76" r="9" fill="%s" stroke="#111" stroke-width="2"/>%s</svg>',
                won and "#111" or "#fff", won and '<path d="M48 30 c-3-6 3-9 0-15 M62 30 c-3-6 3-9 0-15" fill="none" stroke="#555" stroke-width="2.5"/>' or "")
            local ah = math.min(fit_h - S(6), math.floor(iw2 * 104 / 110))
            self:art(bb, "warmer-" .. (won and "on" or "off"), function() return svg end, fx, top + fit_h - S(4) - ah, iw2, ah)
            text(bb, won and _("warming") or _("off"), face(12), fx + math.floor(iw2 / 2), top + fit_h + S(8), { center = true, bold = won })
            text(bb, room.bar and room.bar.name or _("Scentsy"), face(11), fx + math.floor(iw2 / 2), top + fit_h + S(24), { center = true, max_width = slot - S(4), color = D.gray(0.85) })
            if #room.warmers > 0 then
                self:zone({ x = fx, y = top, w = iw2, h = fit_h + label_h }, function()
                    return self:act("warm", { room = room }, won and T(_("%1: warmers off"), room.name) or T(_("%1: warmers on"), room.name))
                end)
            end
        elseif it.kind == "lamp" then
            local svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 84 110" width="84" height="110"><path d="M42 6 V30" stroke="#111" stroke-width="2.5"/><path d="M14 30 H70 L60 50 H24 Z" fill="#fff" stroke="#111" stroke-width="2.5"/><rect x="22" y="58" width="40" height="40" rx="6" fill="#d9d9d9" stroke="#111" stroke-width="2.5"/><rect x="26" y="70" width="32" height="14" fill="#fff" stroke="#111"/><rect x="12" y="98" width="60" height="8" fill="#6b6b6b" stroke="#111" stroke-width="2"/></svg>'
            local ah = math.min(fit_h - S(6), math.floor(iw2 * 110 / 84))
            self:art(bb, "lamp", function() return svg end, fx, top + fit_h - S(4) - ah, iw2, ah)
            text(bb, _("Candle"), face(12), fx + math.floor(iw2 / 2), top + fit_h + S(8), { center = true })
            self:zone({ x = fx, y = top, w = iw2, h = fit_h + label_h }, function() return self:act("lamp", { room = room }, T(_("%1: candle lamp"), room.name)) end)
        end
    end
    if #items == 0 then text(bb, _("Nothing in Home Assistant for this room yet"), face(13), ix, top + S(10), { color = D.gray(0.8) }) end
    -- today's pick, on a note across the card
    if p then
        local ny = y + h - pad - note_h
        fill(bb, self.colour, View.PAL.slip, ix, ny, iw, note_h)
        bb:paintBorder(ix, ny, iw, note_h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
        local bh = S(44)
        local can_vote = self.m.scripts.scent_feedback and self.m.lists[p.kind]
        local btn_w = S(100) + (can_vote and 2 * (S(50) + S(8)) or 0)
        local head = T(_("Today: %1"), p.name) .. (p.score and (" · " .. p.score) or "")
        local hy = ny + S(6)
        hy = hy + para(bb, head, D.hand(23), ix + S(10), hy, iw - S(20), 1)
        local by = ny + note_h - bh - S(8)
        -- (the reason across the note above the buttons; beside them when there's no room above)
        local above = math.floor((by - S(4) - hy) / S(20))
        if above >= 2 then
            para(bb, View.plain(p.reason), face(13), ix + S(10), hy + S(2), iw - S(20), above)
        else
            para(bb, View.plain(p.reason), face(13), ix + S(10), hy + S(2), iw - S(30) - btn_w, math.max(1, math.floor((ny + note_h - S(6) - hy) / S(20))))
        end
        local sr = self:button(bb, _("Start it"), ix + iw - S(10) - btn_w, by, bh, { on = true, size = 14, w = S(100) })
        self:zone(sr, function() return self:act("start", { room = room }, T(_("%1: %2"), room.name, p.name)) end)
        if can_vote then
            local up = self:button(bb, "👍", sr.x + sr.w + S(8), by, bh, { w = S(50), size = 20 })
            self:zone(up, function() return self:act("vote", { room = room, v = "up" }, T(_("Noted: more %1"), p.name)) end)
            local dn = self:button(bb, "👎", up.x + up.w + S(8), by, bh, { w = S(50), size = 20 })
            self:zone(dn, function() return self:act("vote", { room = room, v = "down" }, T(_("Noted: less %1"), p.name)) end)
        end
    end
end

---------------------------------------------------------------- Stock

View.STOCK_LABELS = { pura = _("Pura pods"), scentsy = _("Scentsy bars"), candle = _("Candles") }

function Win:stockKinds()
    local out = {}
    for _i, k in ipairs({ "pura", "scentsy", "candle" }) do if self.m.stock[k] then out[#out + 1] = k end end
    return out
end

function Win:paintStock(bb, body, corner)
    local D = Shop().draw
    local m = self.m
    local kinds = self:stockKinds()
    if not self.stock_kind or not m.stock[self.stock_kind] then self.stock_kind = kinds[1] end
    local kind = self.stock_kind
    local items = m.stock[kind] or {}
    local add = self:button(bb, "+ " .. _("Add"), corner.x, corner.y, corner.h, { right = true })
    self:zone(add, function() return self:addDialog(kind) end)
    local mx = S(16)
    local x0, w = body.x + mx, body.w - 2 * mx
    local y = body.y
    -- the drawers' fronts
    local n = #kinds
    local dw = math.floor((w - S(8) * (n - 1)) / math.max(1, n))
    local dh = S(64)
    for i, k in ipairs(kinds) do
        local dx = x0 + (i - 1) * (dw + S(8))
        local on = k == kind
        local list = m.stock[k]
        local units = 0
        for _j, s in ipairs(list) do units = units + s.count end
        if on then bb:paintRect(dx, y, dw, dh, Blitbuffer.COLOR_BLACK)
        else fill(bb, self.colour, View.PAL.drawer, dx, y, dw, dh) end
        bb:paintBorder(dx, y, dw, dh, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
        local fg = on and Blitbuffer.COLOR_WHITE or nil
        text(bb, View.STOCK_LABELS[k], face(14), dx + math.floor(dw / 2), y + S(18), { center = true, middle = true, bold = true, color = fg, max_width = dw - S(8) })
        bb:paintBorder(dx + math.floor(dw / 2) - S(18), y + S(30), S(36), S(8), math.max(1, S(2)), on and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK, S(4))
        local units_word = units == 1 and ({ pura = _("pod"), scentsy = _("bar"), candle = _("candle") })[k]
            or ({ pura = _("pods"), scentsy = _("bars"), candle = _("candles") })[k]
        text(bb, (#list == 1 and _("1 scent") or T(_("%1 scents"), #list)) .. " · " .. units .. " " .. units_word, face(11), dx + math.floor(dw / 2), y + S(50), { center = true, middle = true, color = fg, max_width = dw - S(8) })
        self:zone({ x = dx, y = y, w = dw, h = dh }, function() self.stock_kind, self.fam = k, nil; self.at.stock = 1; self:redraw(); return true end)
    end
    y = y + dh + S(12)
    -- the Running low slip
    local low = View.low(m)
    if #low > 0 then
        local parts = {}
        for k = 1, math.min(5, #low) do parts[#parts + 1] = low[k].s.name .. ": " .. low[k].why end
        local hf = D.hand(20)
        local sx, sw = x0 + S(10), w - S(20)
        local probe = require("ui/widget/textboxwidget"):new{ text = table.concat(parts, " · "), face = hf, width = sw - S(24) }
        local ph = math.min(probe:getSize().h, S(80))
        probe:free()
        local sh = ph + S(40)
        bb:paintRect(sx + S(3), y + S(3), sw, sh, D.gray(0.3))
        fill(bb, self.colour, View.PAL.slip, sx, y, sw, sh)
        bb:paintBorder(sx, y, sw, sh, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
        bb:paintCircle(sx + math.floor(sw / 2), y + S(2), S(6), Blitbuffer.COLOR_BLACK)
        text(bb, T(_("Running low · %1"), #low), D.hand(24), sx + S(12), y + S(6), { bold = true })
        para(bb, table.concat(parts, " · "), hf, sx + S(12), y + S(34), sw - S(24), 3)
        y = y + sh + S(14)
    end
    -- the drawer, open: its families as tabs, then the scents
    local fams = View.families(items)
    if self.fam then
        local still = false
        for _i, f in ipairs(fams) do if f.name == self.fam then still = true end end
        if not still then self.fam = nil end
    end
    local tabs = { { label = T(_("All %1"), #items) } }
    for _i, f in ipairs(fams) do tabs[#tabs + 1] = { label = f.name .. " " .. f.n, fam = f.name } end
    local tx = x0
    local tab_h = S(34)
    for _i, t in ipairs(tabs) do
        local tw = require("ui/widget/textwidget"):new{ text = t.label, face = face(12), bold = true }
        local need = tw:getSize().w + S(22)
        tw:free()
        if tx + need > x0 + w then break end
        local on = self.fam == t.fam
        local r = self:button(bb, t.label, tx, y, tab_h, { size = 12, on = on })
        self:zone(r, function() self.fam = t.fam; self.at.stock = 1; self:redraw(); return true end)
        tx = tx + r.w + S(6)
    end
    y = y + tab_h + S(10)
    local list = {}
    for _i, s in ipairs(items) do if not self.fam or s.family == self.fam then list[#list + 1] = s end end
    local row_h = S(66)
    local per = math.max(1, math.floor((body.y + body.h - self:footRoom() - y) / (row_h + S(8))))
    local shown, pages, at = View.slice(list, per, self.at.stock)
    self.at.stock = at
    for _i, s in ipairs(shown) do
        self:paintStockRow(bb, s, x0, y, w, row_h)
        y = y + row_h + S(8)
    end
    if #list == 0 then para(bb, _("Nothing in this drawer."), face(15), x0, y + S(10), w) end
    self:paintFoot(bb, body, pages, at)
end

function Win:paintStockRow(bb, s, x, y, w, h)
    local D = Shop().draw
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(x, y, w, h, math.max(1, S(1)), Blitbuffer.COLOR_BLACK)
    local bs = S(44)
    local right = x + w - S(10)
    local plus = { x = right - bs, y = y + math.floor((h - bs) / 2), w = bs, h = bs }
    local cnt = { x = plus.x - S(6) - S(44), y = plus.y, w = S(44), h = bs }
    local minus = { x = cnt.x - S(6) - bs, y = plus.y, w = bs, h = bs }
    for _i, b in ipairs({ { minus, "−" }, { plus, "+" } }) do
        local r = b[1]
        bb:paintRect(r.x, r.y, r.w, r.h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(r.x, r.y, r.w, r.h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK, math.floor(r.w / 2))
        text(bb, b[2], face(22), r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2), { center = true, middle = true, bold = true })
    end
    bb:paintRect(cnt.x, cnt.y, cnt.w, cnt.h, D.gray(0.06))
    bb:paintBorder(cnt.x, cnt.y, cnt.w, cnt.h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    text(bb, tostring(s.count), face(20), cnt.x + math.floor(cnt.w / 2), cnt.y + math.floor(cnt.h / 2), { center = true, middle = true, bold = true })
    self:zone(minus, function() return self:act("count", { s = s, n = s.count - 1 }) end)
    self:zone(plus, function() return self:act("count", { s = s, n = s.count + 1 }) end)
    local lx = x + S(12)
    -- Pura's picture of the pod, when a diffuser has shown it
    if s.picture and self:picture(bb, s.picture, x + S(6), y + S(4), h - S(8), h - S(8), true) then lx = x + h + S(6) end
    local tw = minus.x - S(12) - lx
    text(bb, s.name, face(16), lx, y + S(8), { bold = true, max_width = tw })
    local meta = { s.family }
    if s.stars > 0 then meta[#meta + 1] = T(_("%1/5"), s.stars) end
    local why = Scents().lowWhy(s)
    if s.has_level and s.level < 100 and s.count > 0 then meta[#meta + 1] = T(_("open %1%"), math.floor(s.level + 0.5)) end
    if s.count <= 0 and #s.others > 0 then meta[#meta + 1] = table.concat(s.others, ", ") end
    text(bb, table.concat(meta, " · "), face(12), lx, y + S(32), { max_width = tw, color = why and nil or D.gray(0.8), bold = why ~= nil })
    if s.has_level then self:bar(bb, lx, y + h - S(14), math.min(S(140), tw), S(6), s.count > 0 and s.level or 0, why ~= nil) end
    self:zone({ x = x, y = y, w = minus.x - x - S(4), h = h }, function() self.open = { kind = "stock", uid = s.uid, list = s.kind }; self.focus = nil; self:redraw(); return true end)
end

function Win:stockOpen()
    for _i, s in ipairs(self.m.stock[self.open.list] or {}) do if s.uid == self.open.uid then return s end end
    return nil
end

function Win:paintStockCard(bb, body)
    local D = Shop().draw
    local s = self:stockOpen()
    if not s then self.open = nil; return end
    local mx = S(18)
    local c = { x = body.x + mx, y = body.y + S(8), w = body.w - 2 * mx, h = math.min(body.h - S(30), S(640)) }
    bb:paintRect(c.x + S(6), c.y + S(6), c.w, c.h, D.gray(0.35))
    fill(bb, self.colour, View.PAL.paper, c.x, c.y, c.w, c.h)
    bb:paintBorder(c.x, c.y, c.w, c.h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    local px, pw = c.x + S(20), c.w - S(40)
    local y = c.y + S(18)
    -- the count, top right
    local bs = S(48)
    local plus = { x = c.x + c.w - S(20) - bs, y = y, w = bs, h = bs }
    local cnt = { x = plus.x - S(8) - S(54), y = y - S(2), w = S(54), h = bs + S(4) }
    local minus = { x = cnt.x - S(8) - bs, y = y, w = bs, h = bs }
    for _i, b in ipairs({ { minus, "−" }, { plus, "+" } }) do
        local r = b[1]
        bb:paintRect(r.x, r.y, r.w, r.h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(r.x, r.y, r.w, r.h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK, math.floor(r.w / 2))
        text(bb, b[2], face(24), r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2), { center = true, middle = true, bold = true })
    end
    bb:paintBorder(cnt.x, cnt.y, cnt.w, cnt.h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK)
    text(bb, tostring(s.count), face(26), cnt.x + math.floor(cnt.w / 2), cnt.y + math.floor(cnt.h / 2), { center = true, middle = true, bold = true })
    self:zone(minus, function() return self:act("count", { s = s, n = s.count - 1 }) end)
    self:zone(plus, function() return self:act("count", { s = s, n = s.count + 1 }) end)
    local nw = minus.x - S(12) - px
    y = y + para(bb, s.name, face(26), px, y, nw, 2)
    local facts = {}
    for _i, v in ipairs({ View.STOCK_LABELS[s.kind] or false, s.brand or false, s.family or false, s.last and T(_("last used %1"), s.last) or false }) do
        if v then facts[#facts + 1] = v end
    end
    y = y + S(6) + para(bb, table.concat(facts, " · "), face(13), px, y + S(6), nw, 2, D.gray(0.85))
    y = math.max(y, cnt.y + cnt.h) + S(16)
    bb:paintRect(px, y, pw, math.max(1, S(1)), D.gray(0.5))
    y = y + S(12)
    -- Pura's picture of the pod, on the right
    if s.picture then
        local side = S(150)
        if self:picture(bb, s.picture, px + pw - side, y, side, side, true) then pw = pw - side - S(14) end
    end
    if s.notes then y = y + para(bb, s.notes, D.hand(23), px, y, pw, 4) + S(8) end
    if s.feels then y = y + para(bb, T(_("Feels: %1"), s.feels), D.hand(23), px, y, pw, 2) + S(8) end
    if s.season then y = y + para(bb, T(_("Season: %1"), s.season), face(13), px, y, pw, 1, D.gray(0.85)) + S(10) end
    if s.has_level then
        text(bb, _("Open pod"), face(14), px, y + S(8), { middle = true, bold = true })
        self:bar(bb, px + S(100), y, pw - S(160), S(16), s.count > 0 and s.level or 0, Scents().lowWhy(s) ~= nil)
        text(bb, (s.count > 0 and math.floor(s.level + 0.5) or 0) .. "%", face(14), px + pw - S(48), y + S(8), { middle = true })
        y = y + S(34)
    end
    self:stars(bb, s.stars, px, y, S(30), function(k) return self:act("rate", { s = s, n = k }, T(_("Rated %1 of 5"), k)) end)
    y = y + S(46)
    local why = Scents().lowWhy(s)
    if why then para(bb, T(_("Running low: %1"), why), face(14), px, y, pw, 2) end
    local bh = S(48)
    local by = c.y + c.h - bh - S(18)
    local key = "used:" .. s.uid
    local armed = self.armed == key
    local last = s.count <= 1 and #s.others == 0
    local label = armed and (last and _("Tap again: used up and off the list") or _("Tap again")) or _("Used one up")
    local r = self:button(bb, label, px, by, bh, { on = true })
    self:zone(r, function() return self:twice(key, function()
        if last then self.open = nil end
        return self:act("used", { s = s }, last and T(_("%1 is used up and off the list."), s.name) or T(_("%1: one used up."), s.name))
    end) end)
end

--- Add a scent to a home list (or a bottle to the perfumes).
function Win:addDialog(kind)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local fams = {}
    for _i, f in ipairs(View.families(self.m.stock[kind] or {})) do fams[#fams + 1] = f.name end
    local d
    d = MultiInputDialog:new{
        title = T(_("Add to %1"), View.STOCK_LABELS[kind] or kind),
        fields = {
            { description = _("Name"), text = "" },
            { description = _("Brand (optional)"), text = "" },
            { description = T(_("Family (%1)"), table.concat(fams, ", ")), text = "" },
            { description = _("How many"), text = "1", input_type = "number" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                local name = Scents().trim(f[1])
                if name == "" then return end
                self:act("add", { kind = kind, name = name, brand = f[2], family = f[3], count = math.max(0, math.floor(tonumber(f[4]) or 1)) },
                    T(_("Added %1"), name))
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return true
end

---------------------------------------------------------------- opening

--- Open Scents from the House tab (`house`: its House instance).
function View.show(house, page)
    local w = Win:new{ house = house, page = page }
    View.instance = w
    UIManager:show(w, "full")
    w:refresh(true)
    w:pictures()
    return w
end

return View
