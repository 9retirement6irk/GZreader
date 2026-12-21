--[[--
The Pattern Tiles tray: the game board's Pattern Tiles (gzreader_patterntiles.lua), drawn.

Five tiles by six. A tile shows up to three things: its ground (a pattern
over the whole tile: stripes across, stripes down, dots, checks, slanting
steps, or plain shade), its frame (an outline in the middle: a ring, a
square, a diamond, a plus or a cross) and its heart (a small solid shape:
a disc, a square, a diamond, a bar or a triangle). Each kind has its own
shape, so a grey screen tells them apart; a colour screen gives each a
colour too. The tile you're on has a heavy border; a bare tile is an empty
place.

- Touch: tap a tile. The X closes.
- Keys: the 5-way moves over the tiles and the buttons, Press chooses.
  Back closes.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function G() return require("gzreader_patterntiles") end

-- (a ground's pale tint and its marks; a frame's colour; a heart's colour: only on a colour screen)
Screen_.GROUND = { { "#d0ebff", "#4dabf7" }, { "#ffe3e3", "#ff8787" }, { "#d3f9d8", "#51cf66" }, { "#fff3bf", "#fcc419" }, { "#e5dbff", "#9775fa" }, { "#ffe8cc", "#ffa94d" } }
Screen_.FRAME = { "#1c7ed6", "#c92a2a", "#2b8a3e", "#7048e8", "#e8590c" }
Screen_.HEART = { "#d6336c", "#e8a100", "#0b7285", "#5c940d", "#862e9c" }

function Screen_.rules()
    return table.concat({
        _("Pattern Tiles: every tile has up to three things on it: a ground (the pattern over the whole tile), a frame (the outline in the middle) and a heart (the small solid shape)."),
        _("Choose a tile, then another with the same ground, frame or heart. Everything the two share comes off both, and you go on from the second tile."),
        _("Each match makes your run one longer. A tile that shares nothing ends the run, and you go on from it. When the tile you're on is bare, choose any tile: the run goes on."),
        _("Clear every tile to finish. Your score is your longest run; a tray cleared without the run ending is unbroken."),
        _("Hint marks a tile that matches the one you're on."),
    }, "\n\n")
end

function Screen_.whyText(why)
    if why == "over" then return _("The tray is clear. New game deals another.") end
    if why == "bare" then return _("Nothing on that one.") end
    if why == "same" then return _("That's the tile you're on. Choose another.") end
    return ""
end

function Screen_.overText(k)
    if k.breaks == 0 then return T(_("Cleared in one unbroken run of %1!"), k.best) end
    return T(_("Cleared! Your longest run: %1."), k.best)
end

--- "Run 7 · best 12 · 34 left"
function Screen_.standingText(k)
    return T(_("Run %1 \u{00B7} best %2 \u{00B7} %3 left"), k.run, k.best, G().left(k))
end

--- What choosing a tile says.
function Screen_.choseText(out, k)
    if out.won then return Screen_.overText(k) end
    if out.broke then return _("Nothing shared: the run starts again from this tile.") end
    if out.matched then
        if out.matched >= 2 then return T(_("%1 things matched. Run %2."), out.matched, k.run) end
        return T(_("Matched. Run %1."), k.run)
    end
    if out.free then return _("A bare tile: go on from any tile. The run goes on.") end
    return _("Now a tile with the same ground, frame or heart.")
end

--- Where everything is on a screen of w × h for a tray of cols × rows: status, note, grid = { x, y, c }, buttons = { rules, hint, new }.
function Screen_.layout(w, h, px, keys, cols, rows)
    local margin, gap = px(12), px(8)
    local banner_h, button_h, status_h, note_h = px(40), px(42), px(26), px(40)
    local hint_h = keys and px(18) or 0
    local L = { margin = margin, gap = gap, banner_h = banner_h }
    local by = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local bw = math.floor((w - margin * 2 - gap * 2) / 3)
    L.buttons = {
        rules = { x = margin, y = by, w = bw, h = button_h },
        hint = { x = margin + bw + gap, y = by, w = bw, h = button_h },
        new = { x = margin + (bw + gap) * 2, y = by, w = bw, h = button_h },
    }
    L.status = { x = margin, y = banner_h + gap, w = w - margin * 2, h = status_h }
    L.note = { x = margin, y = L.status.y + status_h, w = w - margin * 2, h = note_h }
    local top = L.note.y + note_h + gap
    local room = by - gap - top
    local c = math.floor(math.min((w - margin * 2) / cols, room / rows))
    L.grid = { x = math.floor((w - c * cols) / 2), y = top + math.floor((room - c * rows) / 2), c = c }
    L.fits = c >= px(40)
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A tile of side s at x, y: `cell` its ground, frame and heart ("-" where one's gone).
function Screen_.tile(bb, x, y, s, cell)
    local GC = require("gzreader_gamecolour")
    local line = require("gzreader_lettersquarescreen").line
    local pad = math.max(2, math.floor(s * 0.05))
    local bx, by, bs = x + pad, y + pad, s - pad * 2
    local r = math.max(2, math.floor(bs / 10))
    if cell == "---" then
        bb:paintBorder(bx, by, bs, bs, 1, shade(0.25), r)
        return
    end
    bb:paintRoundedRect(bx, by, bs, bs, white, r)
    -- the ground: a pattern inside the tile's edge
    local g = cell:byte(1) - 96
    local inset = math.max(2, math.floor(bs * 0.06))
    local ix, iy, is = bx + inset, by + inset, bs - inset * 2
    if g >= 1 then
        local tint, mark = Screen_.GROUND[g][1], Screen_.GROUND[g][2]
        GC.rounded(bb, bx, by, bs, bs, tint, nil, r)
        local grey = shade(0.35)
        local n = 5
        local step = math.floor(is / (n * 2 - 1))
        if g == 1 then
            for k = 0, n - 1 do GC.rect(bb, ix, iy + k * step * 2, is, step, mark, grey) end
        elseif g == 2 then
            for k = 0, n - 1 do GC.rect(bb, ix + k * step * 2, iy, step, is, mark, grey) end
        elseif g == 3 then
            local d = math.max(2, math.floor(step * 0.55))
            for a = 0, n - 1 do
                for b = 0, n - 1 do GC.circle(bb, ix + a * step * 2 + math.floor(step / 2), iy + b * step * 2 + math.floor(step / 2), d, mark, grey) end
            end
        elseif g == 4 then
            local q = math.floor(is / 6)
            for a = 0, 5 do
                for b = 0, 5 do
                    if (a + b) % 2 == 0 then GC.rect(bb, ix + a * q, iy + b * q, q, q, mark, grey) end
                end
            end
        elseif g == 5 then
            -- (slanting steps: small squares down each slant)
            local q = math.max(2, math.floor(is / 12))
            for a = 0, 11 do
                for b = 0, 11 do
                    if (a + b) % 4 == 0 then GC.rect(bb, ix + a * q, iy + b * q, q, q, mark, grey) end
                end
            end
        else
            GC.rect(bb, ix, iy, is, is, mark, shade(0.22))
        end
    end
    bb:paintBorder(bx, by, bs, bs, math.max(1, math.floor(bs / 40)), black, r)
    local cx, cy = x + math.floor(s / 2), y + math.floor(s / 2)
    -- the frame: an outline in the middle, on a white patch so the ground doesn't run through it
    local f = cell:byte(2) - 96
    if f >= 1 then
        local half = math.floor(bs * 0.31)
        local t = math.max(3, math.floor(bs * 0.075))
        local hex = Screen_.FRAME[f]
        if f == 1 then
            GC.disc(bb, cx, cy, half + 1, white)
            GC.circle(bb, cx, cy, half, hex, black, t)
        elseif f == 2 then
            bb:paintRect(cx - half - 1, cy - half - 1, half * 2 + 2, half * 2 + 2, white)
            GC.rect(bb, cx - half, cy - half, half * 2, half * 2, hex, black)
            bb:paintRect(cx - half + t, cy - half + t, (half - t) * 2, (half - t) * 2, white)
        elseif f == 3 then
            for dy = -half, half do
                local wdt = half - math.abs(dy)
                bb:paintRect(cx - wdt - 1, cy + dy, wdt * 2 + 2, 1, white)
            end
            line(bb, cx, cy - half, cx + half, cy, t, hex, black)
            line(bb, cx + half, cy, cx, cy + half, t, hex, black)
            line(bb, cx, cy + half, cx - half, cy, t, hex, black)
            line(bb, cx - half, cy, cx, cy - half, t, hex, black)
        elseif f == 4 then
            local arm = math.floor(t * 1.4)
            bb:paintRect(cx - half - 1, cy - arm - 1, half * 2 + 2, arm * 2 + 2, white)
            bb:paintRect(cx - arm - 1, cy - half - 1, arm * 2 + 2, half * 2 + 2, white)
            GC.rect(bb, cx - half, cy - arm, half * 2, arm * 2, hex, black)
            GC.rect(bb, cx - arm, cy - half, arm * 2, half * 2, hex, black)
        else
            line(bb, cx - half, cy - half, cx + half, cy + half, t + 4, nil, white)
            line(bb, cx - half, cy + half, cx + half, cy - half, t + 4, nil, white)
            line(bb, cx - half, cy - half, cx + half, cy + half, t, hex, black)
            line(bb, cx - half, cy + half, cx + half, cy - half, t, hex, black)
        end
    end
    -- the heart: a small solid shape, on a white patch
    local hh = cell:byte(3) - 96
    if hh >= 1 then
        local q = math.max(3, math.floor(bs * 0.12))
        local hex = Screen_.HEART[hh]
        local ink = GC.ink(hex)
        local fill = (ink and bb.paintRectRGB32) and bb.paintRectRGB32 or bb.paintRect
        local colour = (ink and bb.paintRectRGB32) and ink or black
        local m = math.max(2, math.floor(q * 0.35))
        if hh == 1 then
            GC.disc(bb, cx, cy, q + m, white)
            GC.circle(bb, cx, cy, q, hex, black)
        elseif hh == 2 then
            bb:paintRect(cx - q - m, cy - q - m, (q + m) * 2, (q + m) * 2, white)
            fill(bb, cx - q, cy - q, q * 2, q * 2, colour)
        elseif hh == 3 then
            local big = q + m + 2
            for dy = -big, big do bb:paintRect(cx - (big - math.abs(dy)), cy + dy, (big - math.abs(dy)) * 2 + 1, 1, white) end
            local d = q + 2
            for dy = -d, d do fill(bb, cx - (d - math.abs(dy)), cy + dy, (d - math.abs(dy)) * 2 + 1, 1, colour) end
        elseif hh == 4 then
            local half_h = math.max(2, math.floor(q * 0.5))
            bb:paintRect(cx - q - m - 2, cy - half_h - m, (q + m + 2) * 2, (half_h + m) * 2, white)
            fill(bb, cx - q - 2, cy - half_h, (q + 2) * 2, half_h * 2, colour)
        else
            -- a triangle, point up
            local tall = q * 2
            for k = -m, tall + m do
                local wdt = math.floor((k + m) * (q + m) / (tall + m))
                bb:paintRect(cx - wdt - m, cy - q + k - m, (wdt + m) * 2 + 1, 1, white)
            end
            for k = 0, tall do
                local wdt = math.floor(k * q / tall)
                fill(bb, cx - wdt, cy - q + k, wdt * 2 + 1, 1, colour)
            end
        end
    end
end

local BUTTONS = { "rules", "hint", "new" }

local Page

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "pattern tiles" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.focus = 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                PtClose = { { g.Back } },
                PtHome = { { "Home" } },
                PtUp = { { "Up" }, event = "PtMove", args = "n" },
                PtDown = { { "Down" }, event = "PtMove", args = "s" },
                PtLeft = { { "Left" }, event = "PtMove", args = "w" },
                PtRight = { { "Right" }, event = "PtMove", args = "e" },
                PtPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { PtTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        local k = select(2, self:state())
        self:lay(k)
        self.note = k.over and Screen_.overText(k) or (k.moves == 0 and _("Choose a tile, then another that shares its ground, frame or heart.") or "")
    end

    --- The kept game and its tray: the board's own, or a challenge's (self.challenge: gzreader_challenge.lua).
    function Page:state()
        if self.challenge then return self.challenge, self.challenge.game end
        return G().state(self.plugin)
    end

    --- Choose a tile: the board's game (P.play) or a challenge's (its time to the hub once the tray is clear).
    function Page:take(i)
        if not self.challenge then return G().play(self.plugin, i) end
        local k = self.challenge.game
        local out, why = G().choose(k, i)
        if not out then return nil, why end
        k.began = k.began or os.time()
        if self.plugin.saveSoon then self.plugin:saveSoon() else self.plugin:save() end
        if out.won then pcall(function() require("gzreader_challenge").patternDone(self.plugin, self.challenge.id, k) end) end
        return out
    end

    --- (the tray's places and the buttons: what a tap or the 5-way reaches)
    function Page:lay(k)
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys, k.cols, k.rows)
        local L = self.L
        self.items = {}
        for i = 1, k.cols * k.rows do
            local col, row = (i - 1) % k.cols, math.floor((i - 1) / k.cols)
            self.items[i] = { x = L.grid.x + col * L.grid.c, y = L.grid.y + row * L.grid.c, w = L.grid.c, h = L.grid.c, tile = i }
        end
        for _i, id in ipairs(BUTTONS) do local t = L.buttons[id]; self.items[#self.items + 1] = { x = t.x, y = t.y, w = t.w, h = t.h, button = id } end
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
        local GC = require("gzreader_gamecolour")
        local m, k = self:state()
        local L = self.L
        local W = self.dimen.w
        bb:paintRect(x, y, W, self.dimen.h, white)
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("PATTERN TILES"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(self.challenge and _("Challenge \u{00B7} everyone has this tray") or T(_("Tray %1 \u{00B7} %2 cleared"), m.played or 1, m.wins or 0),
            Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
        sub:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - sub:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            self.close = { x = W - L.margin - d, y = math.floor((L.banner_h - d) / 2), d = d }
            local cx, cy, r = x + self.close.x + math.floor(d / 2), y + self.close.y + math.floor(d / 2), math.floor(d / 2)
            GC.disc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for n = -arm, arm do
                bb:paintRect(cx + n - 1, cy + n - 1, 3, 3, black)
                bb:paintRect(cx + n - 1, cy - n - 1, 3, 3, black)
            end
        end
        local stand = self:text(Screen_.standingText(k), Font:getFace("smallinfofontbold", 13), L.status.w)
        stand:paintTo(bb, x + L.status.x, y + L.status.y)
        if self.note and self.note ~= "" then
            local box = TextBoxWidget:new{ text = self.note, face = Font:getFace("smallinfofont", 13), width = L.note.w, height = L.note.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.note.x, y + L.note.y)
        end
        local on = self.keys and self.items[self.focus] or nil
        local g = L.grid
        for i, cell in ipairs(k.cells) do
            local t = self.items[i]
            Screen_.tile(bb, x + t.x, y + t.y, g.c, cell)
            local edge = math.max(3, math.floor(g.c * 0.07))
            if k.at == i then
                -- the tile you're on: a heavy border (blue in colour)
                bb:paintBorder(x + t.x + 1, y + t.y + 1, g.c - 2, g.c - 2, edge, black, math.floor(g.c / 9))
                GC.border(bb, x + t.x + 1, y + t.y + 1, g.c - 2, g.c - 2, edge, GC.BLUE, nil, math.floor(g.c / 9))
            end
            if self.hinted == i then
                -- a hint: corner marks
                local q = math.floor(g.c * 0.22)
                for _j, c in ipairs({ { 0, 0 }, { g.c - q, 0 }, { 0, g.c - edge }, { g.c - q, g.c - edge } }) do bb:paintRect(x + t.x + c[1], y + t.y + c[2], q, edge, black) end
                for _j, c in ipairs({ { 0, 0 }, { g.c - edge, 0 }, { 0, g.c - q }, { g.c - edge, g.c - q } }) do bb:paintRect(x + t.x + c[1], y + t.y + c[2], edge, q, black) end
            end
            if on and on.tile == i then
                -- the 5-way's mark: a dashed ring round the tile
                local dash = math.floor(g.c / 8)
                for d = 0, 7, 2 do
                    bb:paintRect(x + t.x + d * dash, y + t.y, dash, edge, black)
                    bb:paintRect(x + t.x + d * dash, y + t.y + g.c - edge, dash, edge, black)
                    bb:paintRect(x + t.x, y + t.y + d * dash, edge, dash, black)
                    bb:paintRect(x + t.x + g.c - edge, y + t.y + d * dash, edge, dash, black)
                end
            end
        end
        local foot = { rules = _("Rules"), hint = _("Hint"), new = _("New game") }
        for id, t in pairs(L.buttons) do
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if on and on.button == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(foot[id], Font:getFace("smallinfofontbold", 14), t.w - S(12), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(_("5-way: a tile · Press: choose it · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    function Page:choose(i)
        local out, why = self:take(i)
        self.hinted = nil
        local k = select(2, self:state())
        if not out then
            self.note = Screen_.whyText(why)
            return self:redraw()
        end
        self.note = Screen_.choseText(out, k)
        if out.won and self.challenge then self.note = self.note .. " " .. _("Your time goes to the hub.") end
        self:redraw(out.won)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    function Page:button(id)
        if id == "rules" then
            UIManager:show(require("ui/widget/textviewer"):new{ title = _("Pattern Tiles: the rules"), text = Screen_.rules(), justified = false })
            return true
        elseif id == "hint" then
            local k = select(2, self:state())
            if k.over then self.note = Screen_.whyText("over")
            elseif k.at == 0 or G().bare(k.cells[k.at]) then self.note = _("Choose any tile to go on from.")
            else
                self.hinted = G().hint(k)
                self.note = self.hinted and _("The marked tile shares something with yours.") or _("Nothing matches this tile: the next one ends the run.")
                -- (a challenge: a hint is help, 30 seconds on your time)
                if self.challenge and self.hinted then
                    k.hints = (tonumber(k.hints) or 0) + 1
                    if self.plugin.saveSoon then self.plugin:saveSoon() else self.plugin:save() end
                end
            end
            return self:redraw()
        end
        if self.challenge then
            self.note = _("This is a challenge: everyone plays this same tray. Close it to stop; a hint counts as help.")
            return self:redraw()
        end
        local k = select(2, G().deal(self.plugin))
        self:lay(k)
        self.hinted, self.note = nil, _("A new tray.")
        return self:redraw(true)
    end

    function Page:use(item)
        if item.tile then return self:choose(item.tile) end
        return self:button(item.button)
    end

    function Page:onPtTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onPtClose() end
        local i = require("gzreader_gamefocus").at(self.items, px, py)
        if i then return self:use(self.items[i]) end
        return true
    end

    function Page:onPtMove(side)
        local to = require("gzreader_gamefocus").move(self.items, self.focus, side)
        if to then self.focus = to end
        return self:redraw()
    end

    function Page:onPtPress()
        local item = self.items[self.focus]
        return item and self:use(item) or true
    end

    function Page:onPtHome() return require("gzreader_tabs").goHome(self) end

    function Page:onPtClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        pcall(function() self.plugin:save() end)
        if self.on_close then pcall(self.on_close) end
    end

    return Page
end

--- Open Pattern Tiles. opts.on_close: called when it closes (the game board draws itself again).
--- opts.challenge { id, game }: a challenge's tray (gzreader_challenge.lua), the same for everyone asked.
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, challenge = opts and opts.challenge }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: pattern tiles opened", self.challenge and "(a challenge)" or "")
    return self
end

return Screen_
