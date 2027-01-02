--[[--
The hub's leaderboard on the Kindle (the owner, 2026-12-03: "a leaderboard
of who's completing the most word searches for example").

From GET /api/v1/leaderboard?period= (hub/gzhub/games.py, `leaderboard`):
the totals every Kindle on the hub sends with its check-in
(gzreader_hubsync.lua, Sync.gameStats), and the challenges each person has
won. Someone who turned off Settings → Game board → Show me on the hub's
leaderboard isn't on it.

A page: This week, This month and All time along the top; under them,
which game (All games, or one); then for all games who's finished the
most, who's won the most challenges and who has the most days running,
or for one game who's finished it most and their best time. You're in
bold. Keys: Left and Right change the time, Press chooses the game, Back
closes.

Nothing is logged but which page is asked for.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboardscreen") end

local LB = {
    PERIODS = { "week", "month", "all" },
    GAMES = { "cross", "words", "scramble", "maze", "sudoku", "meowdoku", "mahjong", "bingo", "mosaic", "mancala", "wordtiles", "hangman", "battleship", "wordguess", "groups", "hive", "square", "pattern", "triangles" },
    instance = nil,
}

function LB.periodName(p)
    if p == "month" then return _("This month") end
    if p == "all" then return _("All time") end
    return _("This week")
end

--- The rows a page shows, from the hub's answer `b`: { { title, rows = { { place, name, n, extra, me } } } }.
--- `game`: one game's (nil: all games). `names`: { [id] = name } (the hub's `people`).
function LB.sections(b, game, me)
    local names = {}
    for _i, p in ipairs(type(b) == "table" and type(b.people) == "table" and b.people or {}) do
        if type(p) == "table" and tonumber(p.id) then names[tonumber(p.id)] = tostring(p.name or "?") end
    end
    local function rows(list, max, extra)
        local out, last, place = {}, nil, 0
        for i, r in ipairs(type(list) == "table" and list or {}) do
            if i > max then break end
            local n = tonumber(r.n) or 0
            if n ~= last then place, last = i, n end
            out[#out + 1] = { place = place, name = names[tonumber(r.id)] or _("Someone"), n = n, extra = extra and extra(r) or nil, me = tonumber(r.id) == me }
        end
        return out
    end
    if game then
        local list = type(b.games) == "table" and b.games[game] or nil
        return { { title = T(_("%1: finished"), Board().gameName(game)), rows = rows(list, 10, function(r)
            return tonumber(r.best) and T(_("best %1"), require("gzreader_challenge").timeText(r.best)) or nil end) } }
    end
    return {
        { title = _("Finished"), rows = rows(b.total, 8) },
        { title = _("Challenges won"), rows = rows(b.challenges, 5) },
        { title = _("Days running"), rows = rows(b.running, 5, function(r) return tonumber(r.best) and T(_("best %1"), r.best) or nil end) },
    }
end

local Page

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

    Page = InputContainer:extend{ covers_fullscreen = true, name = "leaderboard" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.widgets = {}
        self.period = self.period or "week"
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                LbClose = { { g.Back } },
                LbLeft = { { "Left" }, event = "LbStep", args = -1 },
                LbRight = { { "Right" }, event = "LbStep", args = 1 },
                LbPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { LbTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self:fetch()
    end

    function Page:fetch()
        self.loading = true
        HG().request(self.plugin, "GET", "/api/v1/leaderboard?period=" .. self.period, nil, function(code, data)
            if self.closed then return end
            self.loading = false
            if code == 200 and type(data) == "table" then
                self.board, self.me, self.error = data, tonumber(data.me), nil
            else
                self.error = HG().whyText(nil)
            end
            UIManager:setDirty(self, "ui")
        end)
        require("gzreader_log").info("leaderboard:", self.period)
    end

    function Page:freeWidgets()
        for _i, w in ipairs(self.widgets) do if w.free then w:free() end end
        self.widgets = {}
    end

    function Page:text(str, f, max_w, colour)
        local w = TextWidget:new{ text = str, face = f, max_width = max_w, fgcolor = colour }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local W, H = self.dimen.w, self.dimen.h
        local m = S(16)
        bb:paintRect(x, y, W, H, white)
        local banner_h = S(44)
        bb:paintRect(x, y, W, banner_h, black)
        local title = self:text(_("LEADERBOARD"), Font:getFace("smallinfofontbold", 16), W - S(120), white)
        title:paintTo(bb, x + m, y + math.floor((banner_h - title:getSize().h) / 2))
        self.hits = {}
        if self.touch then
            local cl = self:text("\u{2715}", Font:getFace("smallinfofontbold", 16), nil, white)
            local cs = cl:getSize()
            cl:paintTo(bb, x + W - m - cs.w, y + math.floor((banner_h - cs.h) / 2))
            self.hits[#self.hits + 1] = { x = W - m - cs.w - S(14), y = 0, w = cs.w + S(28), h = banner_h, run = function() return self:onLbClose() end }
        end
        -- the time: three boxes; the one shown dark
        local ty = banner_h + S(12)
        local bh = S(40)
        local gap = S(8)
        local bw = math.floor((W - m * 2 - gap * 2) / 3)
        for i, p in ipairs(LB.PERIODS) do
            local bx = m + (i - 1) * (bw + gap)
            local on = p == self.period
            bb:paintRoundedRect(x + bx, y + ty, bw, bh, on and black or white, S(8))
            bb:paintBorder(x + bx, y + ty, bw, bh, math.max(2, S(2)), black, S(8))
            local l = self:text(LB.periodName(p), Font:getFace("smallinfofontbold", 14), bw - S(10), on and white or nil)
            l:paintTo(bb, x + bx + math.floor((bw - l:getSize().w) / 2), y + ty + math.floor((bh - l:getSize().h) / 2))
            self.hits[#self.hits + 1] = { x = bx, y = ty, w = bw, h = bh, run = function() return self:setPeriod(p) end }
        end
        -- the game
        local gy = ty + bh + S(10)
        local game_label = self:text(T(_("Game: %1 \u{25BE}"), self.game and Board().gameName(self.game) or _("All games")),
            Font:getFace("smallinfofontbold", 14), W - m * 2 - S(24))
        local gw = game_label:getSize().w + S(28)
        bb:paintBorder(x + m, y + gy, gw, bh, math.max(1, S(1)), black, S(8))
        game_label:paintTo(bb, x + m + S(14), y + gy + math.floor((bh - game_label:getSize().h) / 2))
        self.hits[#self.hits + 1] = { x = m, y = gy, w = gw, h = bh, run = function() return self:chooseGame() end }
        local cy = gy + bh + S(18)
        if self.loading and not self.board then
            self:text(_("Asking your hub…"), Font:getFace("smallinfofont", 15)):paintTo(bb, x + m, y + cy)
            return
        end
        if self.error then
            local e = require("ui/widget/textboxwidget"):new{ text = self.error, face = Font:getFace("smallinfofont", 15), width = W - m * 2 }
            self.widgets[#self.widgets + 1] = e
            e:paintTo(bb, x + m, y + cy)
            return
        end
        local head = Font:getFace("NotoSerif-Bold.ttf", 15)
        local row_face, me_face = Font:getFace("smallinfofont", 15), Font:getFace("smallinfofontbold", 15)
        local foot = self:text(_("Everyone on your hub who shares their numbers (Settings → Game board)."), Font:getFace("smallinfofont", 12), W - m * 2)
        local foot_y = H - m - foot:getSize().h
        for _k, sec in ipairs(LB.sections(self.board, self.game, self.me)) do
            if cy > foot_y - S(40) then break end
            local h = self:text(sec.title:upper(), head, W - m * 2)
            h:paintTo(bb, x + m, y + cy)
            cy = cy + h:getSize().h + S(4)
            bb:paintRect(x + m, y + cy, W - m * 2, math.max(1, S(1)), black)
            cy = cy + S(6)
            if #sec.rows == 0 then
                local none = self:text(_("Nobody yet."), row_face, W - m * 2)
                none:paintTo(bb, x + m, y + cy)
                cy = cy + none:getSize().h + S(8)
            end
            for _i, r in ipairs(sec.rows) do
                local f = r.me and me_face or row_face
                local place = self:text(tostring(r.place) .. ".", f)
                local n = self:text(tostring(r.n), me_face)
                local extra = r.extra and self:text(r.extra, Font:getFace("smallinfofont", 12)) or nil
                local right = n:getSize().w + (extra and extra:getSize().w + S(12) or 0)
                local name = self:text(r.name .. (r.me and ("  \u{25C0} " .. _("you")) or ""), f, W - m * 2 - S(40) - right - S(10))
                local rh = math.max(name:getSize().h, n:getSize().h) + S(6)
                if cy + rh > foot_y - S(6) then break end
                if r.me then
                    require("gzreader_tint").box(bb, x + m - S(4), y + cy - S(2), W - m * 2 + S(8), rh,
                        require("gzreader_tint").named("tag"), Blitbuffer.gray(0.12))
                end
                -- (a colour screen: first, second and third in gold, silver and bronze)
                local Tint = require("gzreader_tint")
                Tint.text(bb, place, x + m, y + cy, Tint.named(({ "gold", "silver", "bronze" })[r.place] or ""))
                name:paintTo(bb, x + m + S(40), y + cy)
                n:paintTo(bb, x + W - m - n:getSize().w, y + cy)
                if extra then extra:paintTo(bb, x + W - m - right, y + cy + math.floor((n:getSize().h - extra:getSize().h) / 2)) end
                cy = cy + rh
            end
            cy = cy + S(14)
        end
        foot:paintTo(bb, x + m, y + foot_y)
    end

    function Page:setPeriod(p)
        if p == self.period then return true end
        self.period = p
        self.board = nil
        self:fetch()
        UIManager:setDirty(self, "ui")
        return true
    end

    function Page:onLbStep(by)
        local k = 1
        for i, p in ipairs(LB.PERIODS) do if p == self.period then k = i end end
        return self:setPeriod(LB.PERIODS[(k - 1 + by) % #LB.PERIODS + 1])
    end

    function Page:chooseGame()
        local ButtonDialog = require("ui/widget/buttondialog")
        local d
        local rows = { { { text = (self.game == nil and "\u{2713} " or "") .. _("All games"), callback = function()
            UIManager:close(d); self.game = nil; UIManager:setDirty(self, "ui") end } } }
        for _i, g in ipairs(LB.GAMES) do
            rows[#rows + 1] = { { text = (self.game == g and "\u{2713} " or "") .. Board().gameName(g), callback = function()
                UIManager:close(d); self.game = g; UIManager:setDirty(self, "ui") end } }
        end
        d = ButtonDialog:new{ title = _("Which game?"), title_align = "center", buttons = rows }
        UIManager:show(d)
        LB.dialog = d
        return true
    end

    function Page:onLbPress() return self:chooseGame() end

    function Page:onLbTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        for _i, h in ipairs(self.hits or {}) do
            if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then return h.run() end
        end
        return true
    end

    function Page:onLbClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        self:freeWidgets()
        if LB.instance == self then LB.instance = nil end
        if self.on_close then pcall(self.on_close) end
    end

    return Page
end

--- Open the leaderboard (on `game`'s page when it's one the leaderboard has).
function LB.show(plugin, game, on_close)
    if LB.instance and not LB.instance.closed then return LB.instance end
    local want
    for _i, g in ipairs(LB.GAMES) do if g == game then want = g end end
    local self = pageClass():new{ plugin = plugin, game = want, on_close = on_close }
    LB.instance = self
    UIManager:show(self, "full")
    return self
end

return LB
