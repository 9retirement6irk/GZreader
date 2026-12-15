--[[
A game's menu on a touch screen (the game board's card, a game's New game):
the same choices as the list it replaces (gzreader_gameboardscreen.lua's
Screen_.gameMenu, which still makes that list on a Kindle with keys), set
out by what they are instead of one under another:

  the game and how it stands, a ✕ to close;
  one main key: Continue (a game is going), else the new game on your own;
  NEW GAME: the ways to start one, as tiles with a line on what each does;
  ON YOUR HUB: your games there (with how many wait on you), challenges, the leaderboard;
  the rest (Theme…, Hand this Kindle to a friend…) as small keys.

Each row is the list's own ({ text, callback }) with where it goes (`group`)
and, for the sheet, a shorter `label`, a `note` and a `badge`. `sheet.buttons`
is the list as the list has it, so whatever picked a row by its text still can.
On a colour screen the main key is the accent colour, the tiles' pictures and
the badge are in colour.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local GameMenu = {}

local function S(n) return Device.screen:scaleBySize(n) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

GameMenu.FONT = { title = 26, standing = 14, main = 20, label = 11, tile = 15, note = 12, row = 16, badge = 12, extra = 14 }

--- The rows sorted by where they go (pure): { main = row or nil, new = { … }, hub = { … }, extra = { … } }.
--- With nothing to continue, the first "new" row that is the game on your own is the main key.
function GameMenu.groups(rows)
    local g = { new = {}, hub = {}, extra = {} }
    for _i, r in ipairs(rows or {}) do
        local b = type(r) == "table" and r[1]
        if type(b) == "table" then
            if b.group == "main" and not g.main then g.main = b
            elseif b.group == "new" then g.new[#g.new + 1] = b
            elseif b.group == "hub" then g.hub[#g.hub + 1] = b
            elseif b.group == "extra" then g.extra[#g.extra + 1] = b end
        end
    end
    if not g.main then
        for i, b in ipairs(g.new) do
            if b.id == "alone" then g.main = table.remove(g.new, i); break end
        end
    end
    return g
end

--- How many tiles go across for `n` of them (pure): three at most; four are two and two.
function GameMenu.across(n)
    if n <= 3 then return math.max(1, n) end
    if n == 4 then return 2 end
    return 3
end

--- The small keys put in rows `inner` wide (pure): `widths` of each, `gap` between → { { i, … }, … }.
function GameMenu.wrap(widths, inner, gap)
    local out, cur, used = {}, {}, 0
    for i, w in ipairs(widths) do
        local need = (#cur > 0 and gap or 0) + w
        if #cur > 0 and used + need > inner then out[#out + 1] = cur; cur, used, need = {}, 0, w end
        cur[#cur + 1] = i
        used = used + need
    end
    if #cur > 0 then out[#out + 1] = cur end
    return out
end

local Sheet = InputContainer:extend{ name = "game menu", modal = true, title = "", standing = nil, buttons = nil }

function Sheet:init()
    local W, H = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.ges_events = {
        GmTap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        GmSwipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then self.key_events = { GmClose = { { Device.input.group.Back } } } end
    self.widgets = {}
    self:build()
end

function Sheet:text(str, face, max_w, fg, bold)
    local w = TextWidget:new{ text = tostring(str or ""), face = face, max_width = max_w, fgcolor = fg, bold = bold }
    self.widgets[#self.widgets + 1] = w
    return w
end

function Sheet:build()
    local W, H = self.dimen.w, self.dimen.h
    local F = GameMenu.FONT
    local pad, gap = S(22), S(16)
    local sw = math.min(W - S(48), S(620))
    local inner = sw - pad * 2
    local g = GameMenu.groups(self.buttons)
    local f_label = Font:getFace("smallinfofontbold", F.label)
    self.hits, self.parts = {}, {}
    local y = pad
    local function part(p) self.parts[#self.parts + 1] = p; return p end
    local function hit(x, yy, w, h, b) self.hits[#self.hits + 1] = { x = x, y = yy, w = w, h = h, run = b.callback } end
    -- the game, how it stands, ✕
    local cd = S(46)
    local oks, serif = pcall(Font.getFace, Font, "NotoSerif-Regular.ttf", F.title)
    local title = self:text(self.title, oks and serif or Font:getFace("smallinfofontbold", F.title), inner - cd - S(12), nil, true)
    local standing = self.standing and self:text(self.standing, Font:getFace("smallinfofont", F.standing), inner - cd - S(12)) or nil
    local head_h = math.max(cd, title:getSize().h + (standing and standing:getSize().h + S(2) or 0))
    part({ kind = "head", y = y, h = head_h, title = title, standing = standing, cd = cd })
    self.close_at = { x = sw - pad - cd, y = y, w = cd, h = cd }
    y = y + head_h + gap
    -- the main key
    if g.main then
        local mh = S(64)
        part({ kind = "main", y = y, h = mh, label = self:text(g.main.id == "alone" and g.main.text or g.main.label or g.main.text, Font:getFace("smallinfofontbold", F.main), inner - S(60), white) })
        hit(pad, y, inner, mh, g.main)
        y = y + mh + gap
    end
    -- NEW GAME: tiles
    if #g.new > 0 then
        local label = self:text(_("NEW GAME"), f_label)
        part({ kind = "label", y = y, label = label })
        y = y + label:getSize().h + S(8)
        local across = GameMenu.across(#g.new)
        local tg = S(10)
        local tw = math.floor((inner - tg * (across - 1)) / across)
        local f_tile, f_note = Font:getFace("smallinfofontbold", F.tile), Font:getFace("smallinfofont", F.note)
        local th = S(14) + S(34) + S(8) + self:text("Ag", f_tile):getSize().h + S(4) + self:text("Ag", f_note):getSize().h + S(14)
        for i, b in ipairs(g.new) do
            local col, row = (i - 1) % across, math.floor((i - 1) / across)
            local tx, ty = pad + col * (tw + tg), y + row * (th + tg)
            part({ kind = "tile", x = tx, y = ty, w = tw, h = th, id = b.id,
                label = self:text(b.label or b.text, f_tile, tw - S(12)), note = b.note and self:text(b.note, f_note, tw - S(12)) or nil })
            hit(tx, ty, tw, th, b)
        end
        local rows = math.ceil(#g.new / across)
        y = y + rows * th + (rows - 1) * tg + gap
    end
    -- ON YOUR HUB: a list
    if #g.hub > 0 then
        local label = self:text(_("ON YOUR HUB"), f_label)
        part({ kind = "label", y = y, label = label })
        y = y + label:getSize().h + S(8)
        local rh = S(54)
        local f_row, f_badge = Font:getFace("smallinfofontbold", F.row), Font:getFace("smallinfofontbold", F.badge)
        local list = part({ kind = "list", y = y, h = rh * #g.hub, rh = rh, rows = {} })
        for i, b in ipairs(g.hub) do
            local badge = b.badge and self:text(b.badge, f_badge, math.floor(inner * 0.5), white) or nil
            list.rows[i] = { label = self:text(b.label or b.text, f_row, inner - S(50) - (badge and badge:getSize().w + S(30) or 0)), badge = badge }
            hit(pad, y + (i - 1) * rh, inner, rh, b)
        end
        y = y + list.h + gap
    end
    -- the rest: small keys
    if #g.extra > 0 then
        local f_extra = Font:getFace("smallinfofont", F.extra)
        local eh, eg = S(46), S(10)
        local labels, widths = {}, {}
        for i, b in ipairs(g.extra) do
            labels[i] = self:text(b.label or b.text, f_extra, inner - S(32))
            widths[i] = labels[i]:getSize().w + S(32)
        end
        for _r, row in ipairs(GameMenu.wrap(widths, inner, eg)) do
            -- (a row's keys share its width)
            local sum = 0
            for _k, i in ipairs(row) do sum = sum + widths[i] end
            local spare = math.floor((inner - sum - eg * (#row - 1)) / #row)
            local ex = pad
            for _k, i in ipairs(row) do
                local w = widths[i] + spare
                part({ kind = "extra", x = ex, y = y, w = w, h = eh, label = labels[i] })
                hit(ex, y, w, eh, g.extra[i])
                ex = ex + w + eg
            end
            y = y + eh + eg
        end
        y = y - eg + gap
    end
    local sh = y - gap + pad
    self.sheet = { x = math.floor((W - sw) / 2), y = math.max(S(8), math.floor((H - sh) / 2)), w = sw, h = sh, pad = pad }
end

-- a tile's picture, 34 units square at (x, y): the Kindle (on your own), two people (with friends), a door (open game),
-- a stopwatch (a challenge)
local function picture(bb, id, x, y, u, ink, tint)
    local Tint = require("gzreader_tint")
    local t = math.max(2, math.floor(u * 2.5))
    local function box(bx, by, bw, bh, r, fill)
        if fill then Tint.box(bb, x + bx * u, y + by * u, bw * u, bh * u, tint, ink, r and r * u or 0)
        else bb:paintBorder(x + bx * u, y + by * u, bw * u, bh * u, t, ink, r and r * u or 0) end
    end
    local function dot(cx, cy, r) bb:paintCircle(math.floor(x + cx * u), math.floor(y + cy * u), math.floor(r * u), ink) end
    if id == "friends" then
        Tint.box(bb, x + 3 * u, y + 20 * u, 18 * u, 11 * u, tint, ink, 5 * u)
        Tint.box(bb, x + 19 * u, y + 21 * u, 12 * u, 10 * u, tint, ink, 5 * u)
        dot(12, 12, 6); dot(25, 14, 5)
    elseif id == "open" then
        box(8, 4, 18, 27, 2, true)
        bb:paintRect(math.floor(x + 12 * u), math.floor(y + 8 * u), math.floor(10 * u), math.floor(23 * u), white)
        dot(19, 20, 2)
    elseif id == "challenge" then
        box(13, 2, 8, 4, 1, true)
        Tint.box(bb, x + 5 * u, y + 7 * u, 24 * u, 24 * u, tint, ink, 12 * u)
        bb:paintCircle(math.floor(x + 17 * u), math.floor(y + 19 * u), math.floor(8.5 * u), white)
        bb:paintRect(math.floor(x + 16 * u), math.floor(y + 12 * u), t, math.floor(8 * u), ink)
    else -- on your own: against this Kindle
        box(5, 8, 24, 19, 4, true)
        bb:paintRect(math.floor(x + 8 * u), math.floor(y + 11 * u), math.floor(18 * u), math.floor(13 * u), white)
        dot(13, 17.5, 2.2); dot(21, 17.5, 2.2)
        bb:paintRect(math.floor(x + 16 * u), math.floor(y + 3 * u), t, math.floor(5 * u), ink)
    end
end

GameMenu.TILE_COLOURS = { alone = "sky", friends = "here", open = "warm", challenge = "storm" }

function Sheet:paintTo(bb, x, y)
    local Tint = require("gzreader_tint")
    local s = self.sheet
    local sx, sy = x + s.x, y + s.y
    local line, thick = math.max(1, S(1)), math.max(2, S(3))
    local accent = Tint.accent()
    -- the sheet, raised
    bb:paintRoundedRect(sx + S(5), sy + S(5), s.w, s.h, Blitbuffer.gray(0.6), S(18))
    bb:paintRoundedRect(sx, sy, s.w, s.h, white, S(18))
    bb:paintBorder(sx, sy, s.w, s.h, thick, black, S(18))
    local px = sx + s.pad
    local inner = s.w - s.pad * 2
    for _i, p in ipairs(self.parts) do
        local py = sy + p.y
        if p.kind == "head" then
            p.title:paintTo(bb, px, py)
            if p.standing then p.standing:paintTo(bb, px, py + p.title:getSize().h + S(2)) end
            local c = self.close_at
            local cx, cy, r = sx + c.x + math.floor(c.w / 2), sy + c.y + math.floor(c.h / 2), math.floor(c.w / 2)
            bb:paintCircle(cx, cy, r, black)
            bb:paintCircle(cx, cy, r - math.max(2, S(2)), white)
            local a = S(8)
            for k = -a, a do
                bb:paintRect(cx + k - 1, cy + k - 1, math.max(2, S(3)), math.max(2, S(3)), black)
                bb:paintRect(cx + k - 1, cy - k - 1, math.max(2, S(3)), math.max(2, S(3)), black)
            end
        elseif p.kind == "main" then
            Tint.box(bb, px, py, inner, p.h, accent, black, S(14))
            local lw, lh = p.label:getSize().w, p.label:getSize().h
            local tri = S(18)
            local lx = px + math.floor((inner - lw - tri - S(12)) / 2)
            -- (a play mark before the words)
            for k = 0, tri - 1 do
                local half = math.floor((tri - k) * 0.6)
                bb:paintRect(lx + k, py + math.floor(p.h / 2) - half, 1, half * 2 + 1, white)
            end
            p.label:paintTo(bb, lx + tri + S(12), py + math.floor((p.h - lh) / 2))
        elseif p.kind == "label" then
            Tint.text(bb, p.label, px, py, accent)
        elseif p.kind == "tile" then
            local tx = sx + p.x
            bb:paintRoundedRect(tx, py, p.w, p.h, white, S(12))
            bb:paintBorder(tx, py, p.w, p.h, math.max(2, S(2)), black, S(12))
            local u = S(34) / 34
            picture(bb, p.id, tx + math.floor((p.w - S(34)) / 2), py + S(14), u, black, Tint.named(GameMenu.TILE_COLOURS[p.id] or "sky"))
            local ly = py + S(14) + S(34) + S(8)
            p.label:paintTo(bb, tx + math.floor((p.w - p.label:getSize().w) / 2), ly)
            if p.note then p.note:paintTo(bb, tx + math.floor((p.w - p.note:getSize().w) / 2), ly + p.label:getSize().h + S(4)) end
        elseif p.kind == "list" then
            bb:paintBorder(px, py, inner, p.h, math.max(2, S(2)), black, S(12))
            for i, r in ipairs(p.rows) do
                local ry = py + (i - 1) * p.rh
                if i > 1 then bb:paintRect(px + S(2), ry, inner - S(4), line, black) end
                r.label:paintTo(bb, px + S(14), ry + math.floor((p.rh - r.label:getSize().h) / 2))
                -- (›)
                local ax, ay, a = px + inner - S(20), ry + math.floor(p.rh / 2), S(6)
                for k = 0, a do
                    bb:paintRect(ax + k - a, ay - (a - k), math.max(2, S(2)), math.max(2, S(2)), black)
                    bb:paintRect(ax + k - a, ay + (a - k), math.max(2, S(2)), math.max(2, S(2)), black)
                end
                if r.badge then
                    local bw, bh = r.badge:getSize().w + S(20), r.badge:getSize().h + S(8)
                    local bx = px + inner - S(34) - bw
                    Tint.box(bb, bx, ry + math.floor((p.rh - bh) / 2), bw, bh, Tint.named("red"), black, math.floor(bh / 2))
                    r.badge:paintTo(bb, bx + S(10), ry + math.floor((p.rh - r.badge:getSize().h) / 2))
                end
            end
        elseif p.kind == "extra" then
            local ex = sx + p.x
            bb:paintRoundedRect(ex, py, p.w, p.h, white, math.floor(p.h / 2))
            bb:paintBorder(ex, py, p.w, p.h, math.max(1, S(1.5)), black, math.floor(p.h / 2))
            p.label:paintTo(bb, ex + math.floor((p.w - p.label:getSize().w) / 2), py + math.floor((p.h - p.label:getSize().h) / 2))
        end
    end
end

function Sheet:close()
    UIManager:close(self)
    return true
end

function Sheet:onGmClose() return self:close() end

function Sheet:onGmTap(_arg, ges)
    local s = self.sheet
    local px, py = ges.pos.x - self.dimen.x - s.x, ges.pos.y - self.dimen.y - s.y
    if px < 0 or py < 0 or px >= s.w or py >= s.h then return self:close() end -- (beside it: put away)
    local c = self.close_at
    if px >= c.x - S(8) and px < c.x + c.w + S(8) and py >= c.y - S(8) and py < c.y + c.h + S(8) then return self:close() end
    for _i, h in ipairs(self.hits) do
        if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then
            if h.run then h.run() end
            return true
        end
    end
    return true
end

function Sheet:onGmSwipe() return true end

function Sheet:onShow()
    UIManager:setDirty(self, function() return "ui", Geom:new{ x = self.sheet.x, y = self.sheet.y, w = self.sheet.w + S(6), h = self.sheet.h + S(6) } end)
    return true
end

function Sheet:onCloseWidget()
    for _i, w in ipairs(self.widgets or {}) do if w.free then w:free() end end
    self.widgets = {}
    UIManager:setDirty(nil, function() return "ui", Geom:new{ x = self.sheet.x, y = self.sheet.y, w = self.sheet.w + S(6), h = self.sheet.h + S(6) } end)
end

GameMenu.Sheet = Sheet

--- The sheet for a game: `o.title`, `o.standing` (a line under it, or nil), `o.buttons` (the list's rows).
function GameMenu.new(o)
    return Sheet:new(o)
end

return GameMenu
