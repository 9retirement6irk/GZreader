--[[
A game's menu on a touch screen or 5-way (the game board's card, a game's New game):
the same choices as the list it replaces (gzreader_gameboardscreen.lua's
Screen_.gameMenu, which keeps the list as a fallback), set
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

The same sheet also asks one question (GameMenu.pick: a game's theme, how
hard it is): the question as its title, a line under it, and the answers as
a list, each with a line on what it means, a tick on the one that holds, and
a › on one that opens another list. Many answers go in two columns.

And Play again at the end of a game with people (gzreader_gameagain.lua):
the main key plays the same again, and the other games with the same people
are tiles (`id` "game:<kind>": each with a picture of the game) under a
heading of its own (`new_label`).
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
    local g = { new = {}, hub = {}, extra = {}, setting = {}, category = {} }
    for _i, r in ipairs(rows or {}) do
        local b = type(r) == "table" and r[1]
        if type(b) == "table" then
            if b.group == "main" and not g.main then g.main = b
            elseif b.group == "category" then g.category[#g.category + 1] = b
            elseif b.group == "setting" then g.setting[#g.setting + 1] = b
            elseif b.group == "new" then table.insert(g.new, b.id == "computer" and 1 or #g.new + 1, b)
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

--- An answer's words for the sheet (pure): its name and the line under it. "A deck (make one first)" that can't be
--- chosen is "A deck" with "make one first" under it; "Easy: six words" given as { text, note } stays as it is.
function GameMenu.answer(item)
    local text, note = tostring(item.text or ""), item.note
    if not note and item.enabled == false then
        local head, rest = text:match("^(.-) %((.+)%)$")
        if head and #head > 0 then text, note = head, rest end
    end
    return text, note
end

--- Does an answer open another list (pure)? Its words end with "…".
function GameMenu.opens(text) return tostring(text or ""):sub(-3) == "\u{2026}" end

--- How `n` answers are set out in `room` of height (pure): columns, a row's height; nil when they don't fit at all
--- (the caller shows a plain list). `tall`, `short`: a row's height at its best and at its least; `noted`: some
--- answer has a line under it (those stay in one column).
function GameMenu.columns(n, room, tall, short, noted)
    if n <= 0 then return nil end
    if n * tall <= room then return 1, tall end
    if noted then
        if n * short <= room then return 1, short end
        return nil
    end
    local half = math.ceil(n / 2)
    if half * tall <= room then return 2, tall end
    if n * short <= room then return 1, short end
    if half * short <= room then return 2, short end
    return nil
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
    if self.dpad then
        local k = self.key_events
        k.GmUp = { { "Up" }, event = "GmMove", args = "up" }
        k.GmDown = { { "Down" }, event = "GmMove", args = "down" }
        k.GmLeft = { { "Left" }, event = "GmMove", args = "left" }
        k.GmRight = { { "Right" }, event = "GmMove", args = "right" }
        k.GmPress = { { "Press" } }
        self.focus = 1
    end
    self.widgets = {}
    self:build()
end

function Sheet:text(str, face, max_w, fg, bold)
    local w = TextWidget:new{ text = tostring(str or ""), face = face, max_width = max_w, fgcolor = fg, bold = bold }
    self.widgets[#self.widgets + 1] = w
    return w
end

--- A letter for a tile's picture (Word Tiles'), made once and kept till the sheet closes.
function Sheet:glyph(str, face, fg)
    self.glyphs = self.glyphs or {}
    local key = tostring(str) .. "|" .. tostring(face) .. "|" .. (fg and "grey" or "")
    if not self.glyphs[key] then self.glyphs[key] = self:text(str, face, nil, fg) end
    return self.glyphs[key]
end

function Sheet:build()
    local W, H = self.dimen.w, self.dimen.h
    local F = GameMenu.FONT
    local g = GameMenu.groups(self.buttons)
    -- Five Letters can have two saved positions and seven ways to play on the same sheet.
    local compact = #g.new >= 5 and #g.hub >= 2
    local pad, gap = S(compact and 16 or 22), S(compact and 9 or 16)
    local sw = math.min(W - S(48), S(620))
    local inner = sw - pad * 2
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
    if standing and self.choices then
        -- (a question's line can be a sentence or two: on as many lines as it needs)
        standing = require("ui/widget/textboxwidget"):new{ text = tostring(self.standing), face = Font:getFace("smallinfofont", F.standing), width = inner - cd - S(12) }
        self.widgets[#self.widgets + 1] = standing
    end
    local head_h = math.max(cd, title:getSize().h + (standing and standing:getSize().h + S(2) or 0))
    part({ kind = "head", y = y, h = head_h, title = title, standing = standing, cd = cd })
    self.close_at = { x = sw - pad - cd, y = y, w = cd, h = cd }
    y = y + head_h + gap
    local function keys(items)
        if #items == 0 then return end
        local f_extra = Font:getFace("smallinfofont", F.extra)
        local eh, eg = S(46), S(10)
        local labels, widths = {}, {}
        for i, b in ipairs(items) do
            labels[i] = self:text(b.label or b.text, f_extra, inner - S(32), b.checked and white or nil)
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
                part({ kind = "extra", x = ex, y = y, w = w, h = eh, label = labels[i], checked = items[i].checked })
                hit(ex, y, w, eh, items[i])
                if self.dpad and items[i].refocus then self.focus = #self.hits end
                ex = ex + w + eg
            end
            y = y + eh + eg
        end
        y = y - eg + gap
    end
    if g.main and g.main.id == "alone" then keys(g.setting) end
    -- the main key
    if g.main then
        local mh = S(compact and 52 or 64)
        part({ kind = "main", y = y, h = mh, label = self:text(g.main.id == "alone" and g.main.text or g.main.label or g.main.text, Font:getFace("smallinfofontbold", F.main), inner - S(60), white) })
        hit(pad, y, inner, mh, g.main)
        y = y + mh + gap
    end
    if not g.main or g.main.id ~= "alone" then keys(g.setting) end
    keys(g.category)
    -- NEW GAME: tiles
    if #g.new > 0 then
        local label = self:text(self.new_label or (g.main and g.main.id == "alone" and _("OTHER WAYS TO PLAY") or _("NEW GAME")), f_label, inner)
        part({ kind = "label", y = y, label = label })
        y = y + label:getSize().h + S(8)
        local across = GameMenu.across(#g.new)
        local tg = S(10)
        local tw = math.floor((inner - tg * (across - 1)) / across)
        local f_tile, f_note = Font:getFace("smallinfofontbold", F.tile), Font:getFace("smallinfofont", F.note)
        local edge, icon, space = S(compact and 6 or 14), S(compact and 26 or 34), S(compact and 4 or 8)
        local th = edge * 2 + icon + space + self:text("Ag", f_tile):getSize().h + S(4) + self:text("Ag", f_note):getSize().h
        for i, b in ipairs(g.new) do
            local col, row = (i - 1) % across, math.floor((i - 1) / across)
            local tx, ty = pad + col * (tw + tg), y + row * (th + tg)
            part({ kind = "tile", x = tx, y = ty, w = tw, h = th, id = b.id, edge = edge, icon = icon, space = space,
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
        local rh = S(compact and 42 or 54)
        local f_row, f_badge = Font:getFace("smallinfofontbold", F.row), Font:getFace("smallinfofontbold", F.badge)
        local list = part({ kind = "list", y = y, h = rh * #g.hub, rh = rh, rows = {} })
        for i, b in ipairs(g.hub) do
            local badge = b.badge and self:text(b.badge, f_badge, math.floor(inner * 0.5), white) or nil
            list.rows[i] = { label = self:text(b.label or b.text, f_row, inner - S(50) - (badge and badge:getSize().w + S(30) or 0)), badge = badge }
            hit(pad, y + (i - 1) * rh, inner, rh, b)
        end
        y = y + list.h + gap
    end
    -- a question's answers: a list (two columns when there are many), a tick on the one that holds
    self.fits = true
    if self.choices then
        local f_row, f_note = Font:getFace("smallinfofontbold", F.row), Font:getFace("smallinfofont", F.note)
        local noted = false
        local rows = {}
        for i, item in ipairs(self.choices) do
            local text, note = GameMenu.answer(item)
            if note then noted = true end
            rows[i] = { item = item, text = text, note = note }
        end
        local line_h, note_h = self:text("Ag", f_row):getSize().h, self:text("Ag", f_note):getSize().h
        local tall = noted and (line_h + note_h + S(20)) or S(54)
        local short = noted and (line_h + note_h + S(6)) or math.max(S(40), line_h + S(12))
        local cols, rh = GameMenu.columns(#rows, H - S(16) - y - pad, tall, short, noted)
        if not cols then
            self.fits = false
            cols, rh = 1, tall
        end
        local per = math.ceil(#rows / cols)
        local cg = S(10)
        local cw = math.floor((inner - cg * (cols - 1)) / cols)
        local list = part({ kind = "choices", y = y, h = rh * per, rh = rh, cols = cols, per = per, cw = cw, cg = cg, rows = rows })
        for i, r in ipairs(rows) do
            local col, row = math.floor((i - 1) / per), (i - 1) % per
            local off = r.item.enabled == false
            local mark = (r.item.checked or GameMenu.opens(r.text)) and S(40) or S(8)
            r.label = self:text(r.text, f_row, cw - S(22) - mark, off and Blitbuffer.gray(0.5) or nil)
            r.sub = r.note and self:text(r.note, f_note, cw - S(22) - mark, off and Blitbuffer.gray(0.5) or nil) or nil
            r.x, r.row, r.off = pad + col * (cw + cg), row, off
            if not off then hit(r.x, y + row * rh, cw, rh, r.item) end
        end
        y = y + list.h + gap
    end
    keys(g.extra)
    local sh = y - gap + pad
    self.sheet = { x = math.floor((W - sw) / 2), y = math.max(S(8), math.floor((H - sh) / 2)), w = sw, h = sh, pad = pad }
end

-- a tile's picture, 34 units square at (x, y): the Kindle (on your own), two people (with friends), a door (open game),
-- a stopwatch (a challenge), a calendar's leaf (today's word)
local function picture(bb, id, x, y, u, ink, tint)
    local Tint = require("gzreader_tint")
    local t = math.max(2, math.floor(u * 2.5))
    -- (whole pixels only: a rounded box given fractions left stray marks beside the picture on a colour screen)
    local function px(v) return math.floor(v * u + 0.5) end
    local function box(bx, by, bw, bh, r, fill)
        if fill then Tint.box(bb, x + px(bx), y + px(by), px(bw), px(bh), tint, ink, r and px(r) or 0)
        else bb:paintBorder(x + px(bx), y + px(by), px(bw), px(bh), t, ink, r and px(r) or 0) end
    end
    local function dot(cx, cy, r) bb:paintCircle(math.floor(x + cx * u), math.floor(y + cy * u), math.floor(r * u), ink) end
    if id == "computer" or id == "teammate" then
        box(1, 3, 32, 22, 3)
        box(15, 25, 4, 5, 0, true)
        box(8, 30, 18, 3, 1, true)
        dot(12, 12, 2); dot(22, 12, 2)
        box(13, 17, 8, 2, 0, true)
    elseif id == "race" then
        -- Chequered flag beside the team's two people.
        box(4, 3, 3, 29, 1, true)
        for row = 0, 2 do
            for col = 0, 3 do
                if (row + col) % 2 == 0 then box(7 + col * 6, 4 + row * 6, 6, 6, 0, true) end
            end
        end
        box(6, 3, 26, 20, 0)
    elseif id == "friends" then
        box(3, 20, 18, 11, 5, true)
        box(19, 21, 12, 10, 4, true)
        dot(12, 12, 6); dot(25, 14, 5)
    elseif id == "open" then
        box(8, 4, 18, 27, 2, true)
        bb:paintRect(math.floor(x + 12 * u), math.floor(y + 8 * u), math.floor(10 * u), math.floor(23 * u), white)
        dot(19, 20, 2)
    elseif id == "challenge" then
        -- a stopwatch: its crown and stem, a round body with a white face, the hand at twelve and a short one at three.
        -- (The body is discs filled a row at a time: a rounded box as round as it is wide came out as one arc on the
        -- Scribe Colorsoft, the owner's photo of 2026-12-15.)
        local GC = require("gzreader_gamecolour")
        local cx, cy = math.floor(x + 17 * u), math.floor(y + 19 * u)
        local r = math.floor(12 * u)
        bb:paintRect(math.floor(x + 13 * u), math.floor(y + 1 * u), math.floor(8 * u), math.max(2, math.floor(3 * u)), ink)
        bb:paintRect(cx - math.floor(t / 2), math.floor(y + 3 * u), t, math.floor(5 * u), ink)
        GC.disc(bb, cx, cy, r, ink)
        if tint then GC.disc(bb, cx, cy, r - t, tint) end
        GC.disc(bb, cx, cy, math.floor(8 * u), white)
        bb:paintRect(cx - math.floor(t / 2), cy - math.floor(6.5 * u), t, math.floor(6.5 * u) + math.floor(t / 2), ink)
        bb:paintRect(cx, cy - math.floor(t / 2), math.floor(4.5 * u), t, ink)
    elseif id == "daily" then
        -- a calendar's leaf: its rings, a band across the top, and a letter tile on it
        box(4, 6, 26, 25, 3, true)
        bb:paintRect(x + px(4), y + px(6), px(26), px(7), ink)
        bb:paintRect(x + px(10), y + px(2), t, px(7), ink)
        bb:paintRect(x + px(23), y + px(2), t, px(7), ink)
        bb:paintRect(x + px(11), y + px(16), px(12), px(11), white)
        bb:paintBorder(x + px(11), y + px(16), px(12), px(11), math.max(1, math.floor(t / 2)), ink)
    else -- on your own: against this Kindle
        box(5, 8, 24, 19, 4, true)
        bb:paintRect(math.floor(x + 8 * u), math.floor(y + 11 * u), math.floor(18 * u), math.floor(13 * u), white)
        dot(13, 17.5, 2.2); dot(21, 17.5, 2.2)
        bb:paintRect(math.floor(x + 16 * u), math.floor(y + 3 * u), t, math.floor(5 * u), ink)
    end
end

GameMenu.TILE_COLOURS = { computer = "sky", alone = "sky", friends = "here", race = "warm", open = "warm", challenge = "storm", daily = "here" }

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
            local u = p.icon / 34
            local game = type(p.id) == "string" and p.id:match("^game:(.+)$")
            if game then
                GameMenu.gamePicture(bb, game, tx + math.floor((p.w - p.icon) / 2), py + p.edge, u, black, Tint.named(GameMenu.GAME_COLOURS[game] or "sky"),
                    function(str, face, fg) return self:glyph(str, face, fg) end)
            else
                picture(bb, p.id, tx + math.floor((p.w - p.icon) / 2), py + p.edge, u, black, Tint.named(GameMenu.TILE_COLOURS[p.id] or "sky"))
            end
            local ly = py + p.edge + p.icon + p.space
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
        elseif p.kind == "choices" then
            local GC = require("gzreader_gamecolour")
            for c = 0, p.cols - 1 do
                local n = math.min(p.per, #p.rows - c * p.per)
                if n > 0 then bb:paintBorder(px + c * (p.cw + p.cg), py, p.cw, p.rh * n, math.max(2, S(2)), black, S(12)) end
            end
            for _j, r in ipairs(p.rows) do
                local rx, ry = sx + r.x, py + r.row * p.rh
                if r.row > 0 then bb:paintRect(rx + S(2), ry, p.cw - S(4), line, black) end
                local th = r.label:getSize().h + (r.sub and r.sub:getSize().h + S(2) or 0)
                local ty = ry + math.floor((p.rh - th) / 2)
                r.label:paintTo(bb, rx + S(14), ty)
                if r.sub then r.sub:paintTo(bb, rx + S(14), ty + r.label:getSize().h + S(2)) end
                local mx, my = rx + p.cw - S(24), ry + math.floor(p.rh / 2)
                if r.item.checked then
                    -- the one that holds: a tick on a dark disc (the accent colour on a colour screen)
                    local d = math.min(S(13), math.floor(p.rh * 0.3))
                    GC.disc(bb, mx, my, d, black)
                    if accent then GC.disc(bb, mx, my, d, accent) end
                    local w2 = math.max(2, S(2))
                    for k = 0, math.floor(d * 0.35) do bb:paintRect(mx - math.floor(d * 0.5) + k, my + k - 1, w2, w2, white) end
                    for k = 0, math.floor(d * 0.7) do bb:paintRect(mx - math.floor(d * 0.15) + k, my + math.floor(d * 0.35) - k - 1, w2, w2, white) end
                elseif GameMenu.opens(r.text) and not r.off then
                    -- (›: it opens another list)
                    local a = S(6)
                    for k = 0, a do
                        bb:paintRect(mx + k - a + S(4), my - (a - k), math.max(2, S(2)), math.max(2, S(2)), black)
                        bb:paintRect(mx + k - a + S(4), my + (a - k), math.max(2, S(2)), math.max(2, S(2)), black)
                    end
                end
            end
        elseif p.kind == "extra" then
            local ex = sx + p.x
            bb:paintRoundedRect(ex, py, p.w, p.h, p.checked and black or white, math.floor(p.h / 2))
            bb:paintBorder(ex, py, p.w, p.h, math.max(1, S(1.5)), black, math.floor(p.h / 2))
            p.label:paintTo(bb, ex + math.floor((p.w - p.label:getSize().w) / 2), py + math.floor((p.h - p.label:getSize().h) / 2))
        end
    end
    local h = self.hits[self.focus]
    if h then
        local d = S(4)
        bb:paintBorder(sx + h.x - d, sy + h.y - d, h.w + 2*d, h.h + 2*d, thick, black, S(6))
    end
end

-- Move along a row or to the nearest key in the next row, including narrow final rows.
function Sheet:onGmMove(direction)
    local here = self.hits[self.focus]
    if not here then return true end
    local best, distance
    for i, h in ipairs(self.hits) do
        local dx, dy = (h.x + h.w/2) - (here.x + here.w/2), h.y - here.y
        local across = dy == 0 and ((direction == "left" and dx < 0) or (direction == "right" and dx > 0))
        if across or (direction == "up" and dy < 0) or (direction == "down" and dy > 0) then
            local cost = math.abs(dy) * self.sheet.w + math.abs(dx)
            if not distance or cost < distance then best, distance = i, cost end
        end
    end
    if best then
        self.focus = best
        self:onShow()
    end
    return true
end

function Sheet:onGmPress()
    local h = self.hits[self.focus]
    if h and h.run then h.run() end
    return true
end

--- Put away without choosing (✕, a tap beside it, Back): `on_cancel` after, when the asker gave one.
function Sheet:close()
    UIManager:close(self)
    if self.on_cancel then self.on_cancel() end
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

function Sheet:onCloseWidget_free()
    for _i, w in ipairs(self.widgets or {}) do if w.free then w:free() end end
    self.widgets = {}
end

function Sheet:onCloseWidget()
    self:onCloseWidget_free()
    UIManager:setDirty(nil, function() return "ui", Geom:new{ x = self.sheet.x, y = self.sheet.y, w = self.sheet.w + S(6), h = self.sheet.h + S(6) } end)
end

GameMenu.Sheet = Sheet

--- The sheet for a game: `o.title`, `o.standing` (a line under it, or nil), `o.buttons` (the list's rows).
function GameMenu.new(o)
    return Sheet:new(o)
end

--- The sheet asking one question: `o.title`, `o.standing` (a line or two under it, or nil), `o.items` = { { text,
--- note (a line on what it means), checked (the one that holds), enabled, callback } }, `o.on_cancel` (after ✕).
--- nil when the answers don't fit the screen even in two columns: the caller shows a plain list.
function GameMenu.pick(o)
    local sheet = Sheet:new{ title = o.title, standing = o.standing, buttons = {}, choices = o.items or {}, on_cancel = o.on_cancel }
    if not sheet.fits then
        sheet:onCloseWidget_free()
        return nil
    end
    return sheet
end

--- Each game's colour on its tile (a colour screen): Mancala's board, Battleship's ship, Bingo's counters and ball.
GameMenu.GAME_COLOURS = { mancala = "wood", battleship = "cloud", bingo = "red", wordguess = "here" }

--- A game's picture on its tile, 34 units square at (x, y): Word Tiles' and Mosaic's own tiles, Hangman's gallows,
--- a Mancala board, a ship on the sea, a Bingo card with a ball, Five Letters' rows of boxes, a table game's own. `tint`: a colour for what's filled (nil on a grey
--- screen: black, with white in it); `texts(str, face, fg)`: a TextWidget kept by the sheet (Word Tiles' letters).
function GameMenu.gamePicture(bb, kind, x, y, u, ink, tint, texts)
    local Tint = require("gzreader_tint")
    local GC = require("gzreader_gamecolour")
    local t = math.max(2, math.floor(u * 2.5))
    -- (whole pixels only, as in a tile's own pictures)
    local function px(v) return math.floor(v * u + 0.5) end
    local function fill(bx, by, bw, bh, r) Tint.box(bb, x + px(bx), y + px(by), px(bw), px(bh), tint, ink, r and px(r) or 0) end
    local function disc(cx, cy, r, colour) GC.disc(bb, x + px(cx), y + px(cy), math.max(1, px(r)), colour) end
    local function corner(i) return x + px((i - 1) % 2 == 0 and 1 or 18), y + px(i <= 2 and 1 or 18) end
    if kind == "wordtiles" then
        local W = require("gzreader_wordtilesscreen")
        for i, l in ipairs({ "W", "O", "R", "D" }) do
            local cx, cy = corner(i)
            W.drawTile(bb, cx, cy, px(15), l, nil, texts)
        end
    elseif kind == "mosaic" then
        local tile = require("gzreader_mosaicscreen").drawTile
        for i, k in ipairs({ 1, 2, 4, 5 }) do
            local cx, cy = corner(i)
            tile(bb, cx, cy, px(15), k)
        end
    elseif kind == "hangman" then
        require("gzreader_hangmanscreen").drawGallows(bb, x + px(3), y + px(1), px(28), px(32), 6)
    elseif kind == "mancala" then
        -- the board, a store at each end, two rows of three pits, a stone in some
        fill(1, 7, 32, 20, 7)
        for _i, sx in ipairs({ 3, 26.5 }) do bb:paintRoundedRect(x + px(sx), y + px(9.5), px(4.5), px(15), white, px(2)) end
        for row = 0, 1 do
            for col = 0, 2 do
                local cx, cy = 12 + col * 5, 12.5 + row * 9
                disc(cx, cy, 2.6, white)
                if (row + col) % 2 == 0 then disc(cx, cy, 1.2, ink) end
            end
        end
    elseif kind == "battleship" then
        -- a ship: the hull narrowing to the keel, a deckhouse and a funnel, portholes; the sea under it
        local rows = px(8)
        for k = 0, rows - 1 do
            local inset = math.floor(px(4) * k / rows)
            Tint.box(bb, x + px(3) + inset, y + px(17) + k, px(28) - inset * 2, 1, tint, ink, 0)
        end
        fill(10, 11, 12, 6, 1)
        fill(17, 5, 4, 6)
        for _i, cx in ipairs({ 11, 17, 23 }) do disc(cx, 20.5, 1.3, white) end
        for _i, wx in ipairs({ 2, 13, 24 }) do bb:paintRect(x + px(wx), y + px(29), px(8), t, ink) end
    elseif kind == "bingo" then
        -- a card three by three with counters on a line, and a ball
        local c = px(7.5)
        local gx, gy = x + px(1), y + px(10)
        local thin = math.max(1, math.floor(t / 2))
        for i = 0, 3 do
            bb:paintRect(gx + i * c, gy, thin, c * 3 + thin, ink)
            bb:paintRect(gx, gy + i * c, c * 3 + thin, thin, ink)
        end
        for i = 0, 2 do
            local cx, cy = gx + i * c + math.floor(c / 2), gy + i * c + math.floor(c / 2)
            GC.disc(bb, cx, cy, math.max(2, math.floor(c * 0.34)), tint or ink)
        end
        disc(28, 8, 5.5, tint or ink)
        disc(28, 8, 3, white)
    elseif kind == "wordguess" then
        -- three rows of five letter boxes: two guesses with more letters placed each time, and the word found
        local c, gap = px(6), px(0.8)
        local thin = math.max(1, math.floor(t / 2))
        local placed = { [0] = { [1] = true }, [1] = { [1] = true, [3] = true, [4] = true } }
        for row = 0, 2 do
            for col = 0, 4 do
                local cx, cy = x + px(0.4) + col * (c + gap), y + px(5) + row * (c + px(2.6))
                if row == 2 or placed[row][col] then Tint.box(bb, cx, cy, c, c, tint, ink, 0)
                else bb:paintBorder(cx, cy, c, c, thin, ink) end
            end
        end
    elseif require("gzreader_tablegames").is(kind) then
        -- (a table the hub referees: its card's own picture)
        require("gzreader_tablescreen").picture(bb, x + px(1), y + px(1), px(32), kind)
    end
end

return GameMenu
