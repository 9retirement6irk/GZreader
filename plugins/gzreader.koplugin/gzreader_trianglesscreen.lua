--[[--
The Triangles page: the game board's Triangles (gzreader_triangles.lua), drawn.

The picture's dots on a square page, each with the number of lines that
still start at it (a dot with none left is a small point). Lines drawn are
dark; a triangle whose three sides are there is filled: its colour on a
colour screen, its own grey on any other. The dot you've chosen is black.
Under it what the game says, and Rules / Hint / New game along the foot.

- Touch: tap a dot, then the dot to join it to. The X closes.
- Keys: the 5-way moves over the dots and the buttons, Press chooses.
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
local function G() return require("gzreader_triangles") end

function Screen_.rules()
    return table.concat({
        _("Triangles: join the dots with lines to make triangles. The triangles colour in a picture."),
        _("The number on a dot is how many lines still start there. Choose a dot, then the dot to join it to."),
        _("When a line of the picture joins the two, it's drawn. When all three sides of a triangle are drawn, the triangle is filled."),
        _("Two dots that no line joins: a miss. Lines never cross and never pass through another dot."),
        _("Hint draws one line for you. Every line drawn: the picture is finished."),
    }, "\n\n")
end

function Screen_.whyText(why)
    if why == "over" then return _("The picture is finished. New game starts another.") end
    if why == "there" then return _("That line is already drawn.") end
    return ""
end

function Screen_.overText(k)
    local title = G().picture(k.pic).title
    if k.misses == 0 and (k.hints or 0) == 0 then return T(_("%1! Finished without a miss."), title) end
    return T(_("%1! Finished."), title)
end

--- "7 of 15 lines · 2 misses"
function Screen_.standingText(k)
    local B = G().build(G().picture(k.pic))
    local said = T(_("%1 of %2 lines"), #k.drawn, #B.lines)
    if k.misses > 0 then said = said .. " \u{00B7} " .. (k.misses == 1 and _("1 miss") or T(_("%1 misses"), k.misses)) end
    return said
end

--- Where everything is on a screen of w × h: status, page = { x, y, s } (the square the grid is drawn in), unit (a
--- grid step), dot (a dot's radius), note, buttons = { rules, hint, new }.
function Screen_.layout(w, h, px, keys)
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
    local top = L.status.y + status_h + gap
    local room = by - gap - note_h - gap - top
    local side = math.min(w - margin * 2, room)
    local dot = math.floor(math.min(side * 0.04, px(26)))
    local unit = math.floor((side - dot * 2 - 4) / G().GRID)
    local s = unit * G().GRID
    L.page = { x = math.floor((w - s) / 2), y = top + math.floor((room - s) / 2), s = s }
    L.unit, L.dot = unit, dot
    L.note = { x = margin, y = top + room + gap, w = w - margin * 2, h = note_h }
    L.fits = unit >= px(18) and dot >= px(9)
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A filled triangle: `hex` in colour, the grey `v` (0 white – 1 black) otherwise. A rectangle a row.
function Screen_.triangle(bb, x1, y1, x2, y2, x3, y3, hex, v)
    local GC = require("gzreader_gamecolour")
    local ink = GC.ink(hex)
    local fill = (ink and bb.paintRectRGB32) and bb.paintRectRGB32 or bb.paintRect
    local colour = (ink and bb.paintRectRGB32) and ink or shade(v)
    -- (by height: the top point first)
    if y2 < y1 then x1, y1, x2, y2 = x2, y2, x1, y1 end
    if y3 < y1 then x1, y1, x3, y3 = x3, y3, x1, y1 end
    if y3 < y2 then x2, y2, x3, y3 = x3, y3, x2, y2 end
    if y3 == y1 then return end
    for yy = y1, y3 do
        local xa = x1 + (x3 - x1) * (yy - y1) / (y3 - y1)
        local xb
        if yy < y2 or y3 == y2 then
            xb = (y2 == y1) and x2 or (x1 + (x2 - x1) * (yy - y1) / (y2 - y1))
        else
            xb = x2 + (x3 - x2) * (yy - y2) / (y3 - y2)
        end
        if xa > xb then xa, xb = xb, xa end
        local from, to = math.floor(xa + 0.5), math.floor(xb + 0.5)
        fill(bb, from, yy, to - from + 1, 1, colour)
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
    local function sizeFor(px) return math.max(5, math.floor(px * 160 / Screen:getDPI() + 0.5)) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "triangles" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.focus = 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                TrClose = { { g.Back } },
                TrHome = { { "Home" } },
                TrUp = { { "Up" }, event = "TrMove", args = "n" },
                TrDown = { { "Down" }, event = "TrMove", args = "s" },
                TrLeft = { { "Left" }, event = "TrMove", args = "w" },
                TrRight = { { "Right" }, event = "TrMove", args = "e" },
                TrPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { TrTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        local k = select(2, self:state())
        self:lay(k)
        self.note = k.over and Screen_.overText(k) or (#k.drawn == 0 and _("Choose a dot, then the dot to join it to. The number: lines still to draw there.") or "")
    end

    --- The kept game and its picture: the board's own, or a challenge's (self.challenge: gzreader_challenge.lua).
    function Page:state()
        if self.challenge then return self.challenge, self.challenge.game end
        return G().state(self.plugin)
    end

    --- (a challenge's picture changed: kept, and its time to the hub once it's finished)
    function Page:challengeMoved(k, out)
        k.began = k.began or os.time()
        if self.plugin.saveSoon then self.plugin:saveSoon() else self.plugin:save() end
        if out.won then pcall(function() require("gzreader_challenge").trianglesDone(self.plugin, self.challenge.id, k) end) end
        return out
    end

    --- Join two dots: the board's game (T.play) or a challenge's.
    function Page:join(a, b)
        if not self.challenge then return G().play(self.plugin, a, b) end
        local k = self.challenge.game
        local out, why = G().join(k, a, b)
        if not out then return nil, why end
        return self:challengeMoved(k, out)
    end

    --- A line drawn for you: the board's game (T.hint) or a challenge's (help: 30 seconds on your time).
    function Page:giveHint(from)
        if not self.challenge then return G().hint(self.plugin, from) end
        local k = self.challenge.game
        if k.over then return nil, "over" end
        local a, b = G().undrawn(k, from)
        if not a then return nil, "over" end
        k.hints = (tonumber(k.hints) or 0) + 1
        local out = G().join(k, a, b)
        out.a, out.b = a, b
        return self:challengeMoved(k, out)
    end

    --- (where the picture's dots are, and the buttons: what a tap or the 5-way reaches)
    function Page:lay(k)
        local L = self.L
        local B = G().build(G().picture(k.pic))
        self.items = {}
        -- (a dot's place to tap: as wide as the dots allow, never over a neighbour's)
        local reach = math.max(L.dot, math.floor(L.unit * 0.5))
        for i, d in ipairs(B.dots) do
            local cx, cy = L.page.x + d.x * L.unit, L.page.y + d.y * L.unit
            self.items[i] = { x = cx - reach, y = cy - reach, w = reach * 2, h = reach * 2, dot = i, cx = cx, cy = cy }
        end
        for _i, id in ipairs(BUTTONS) do local t = L.buttons[id]; self.items[#self.items + 1] = { x = t.x, y = t.y, w = t.w, h = t.h, button = id } end
        self.from = nil
        if self.focus > #self.items then self.focus = 1 end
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
        local line = require("gzreader_lettersquarescreen").line
        local Gm = G()
        local m, k = self:state()
        local L = self.L
        local W = self.dimen.w
        bb:paintRect(x, y, W, self.dimen.h, white)
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("TRIANGLES"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(self.challenge and _("Challenge \u{00B7} everyone has this picture") or T(_("Picture %1 \u{00B7} %2 finished"), m.played or 1, m.wins or 0),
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
        local B = Gm.build(Gm.picture(k.pic))
        local function at(i) return x + self.items[i].cx, y + self.items[i].cy end
        -- the triangles made
        local filled = Gm.filled(k)
        for i, t in ipairs(B.tris) do
            if filled[i] then
                local c = Gm.COLOURS[t.colour]
                local ax, ay = at(t.a)
                local bx, by = at(t.b)
                local cx, cy = at(t.c)
                Screen_.triangle(bb, ax, ay, bx, by, cx, cy, c[1], c[2])
            end
        end
        -- the lines drawn
        local set = Gm.drawnSet(k)
        local thick = math.max(2, S(3))
        for _i, l in ipairs(B.lines) do
            if set[l.key] then
                local ax, ay = at(l.a)
                local bx, by = at(l.b)
                line(bb, ax, ay, bx, by, thick, nil, black)
            end
        end
        -- the dots: how many lines still start at each
        local counts = Gm.counts(k)
        local on = self.keys and self.items[self.focus] or nil
        for i = 1, #B.dots do
            local cx, cy = at(i)
            if on and on.dot == i then GC.disc(bb, cx, cy, L.dot + math.max(4, S(5)), black, math.max(2, S(3))) end
            if counts[i] == 0 then
                GC.disc(bb, cx, cy, math.max(3, math.floor(L.dot * 0.3)), black)
            else
                local chosen = self.from == i
                GC.disc(bb, cx, cy, L.dot, black)
                if chosen then
                    GC.circle(bb, cx, cy, L.dot - math.max(2, S(2)), GC.BLUE, nil)
                else
                    GC.disc(bb, cx, cy, L.dot - math.max(2, S(2)), white)
                end
                local t = self:text(tostring(counts[i]), Font:getFace("smallinfofontbold", sizeFor(L.dot * 1.1)), nil, chosen and white or black)
                t:paintTo(bb, cx - math.floor(t:getSize().w / 2), cy - math.floor(t:getSize().h / 2))
            end
        end
        if self.note and self.note ~= "" then
            local box = TextBoxWidget:new{ text = self.note, face = Font:getFace("smallinfofont", 13), width = L.note.w, height = L.note.h, alignment = "center",
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.note.x, y + L.note.y)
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
            local hint = self:text(_("5-way: a dot · Press: choose it · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    function Page:said(out, k)
        if out.won then return Screen_.overText(k) .. (self.challenge and (" " .. _("Your time goes to the hub.")) or "") end
        if out.miss then return _("No line joins those two.") end
        if (out.filled or 0) >= 2 then return T(_("%1 triangles!"), out.filled) end
        if out.filled == 1 then return _("A triangle!") end
        return ""
    end

    function Page:after(out)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    --- A dot chosen: the first of two, or the one to join the first to.
    function Page:dot(i)
        local Gm = G()
        local k = select(2, self:state())
        if k.over then
            self.note = Screen_.whyText("over")
            return self:redraw()
        end
        if not self.from then
            if Gm.counts(k)[i] == 0 then
                self.note = _("Every line at that dot is drawn.")
                return self:redraw()
            end
            self.from, self.note = i, ""
            return self:redraw()
        end
        if self.from == i then
            self.from, self.note = nil, ""
            return self:redraw()
        end
        local out, why = self:join(self.from, i)
        if not out then
            self.note = Screen_.whyText(why)
            self.from = nil
            return self:redraw()
        end
        self.note = self:said(out, k)
        -- (go on from the second dot while lines still start there)
        self.from = (out.drawn and not k.over and Gm.counts(k)[i] > 0) and i or nil
        self:redraw(out.won)
        return self:after(out)
    end

    function Page:button(id)
        local Gm = G()
        if id == "rules" then
            UIManager:show(require("ui/widget/textviewer"):new{ title = _("Triangles: the rules"), text = Screen_.rules(), justified = false })
            return true
        elseif id == "hint" then
            local k = select(2, self:state())
            local out, why = self:giveHint(self.from)
            if not out then
                self.note = Screen_.whyText(why)
                return self:redraw()
            end
            self.note = out.won and self:said(out, k) or _("A line drawn for you.")
            self.from = nil
            self:redraw(out.won)
            return self:after(out)
        end
        if self.challenge then
            self.note = _("This is a challenge: everyone draws this same picture. Close it to stop; a hint counts as help.")
            return self:redraw()
        end
        local k = select(2, Gm.deal(self.plugin))
        self:lay(k)
        self.note = _("A new picture.")
        return self:redraw(true)
    end

    function Page:use(item)
        if item.dot then return self:dot(item.dot) end
        return self:button(item.button)
    end

    function Page:onTrTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onTrClose() end
        -- (the nearest dot under the finger, then the buttons)
        local best, best_d
        for i, t in ipairs(self.items) do
            if t.dot and px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then
                local d = (px - t.cx) * (px - t.cx) + (py - t.cy) * (py - t.cy)
                if not best_d or d < best_d then best, best_d = i, d end
            end
        end
        if best then return self:use(self.items[best]) end
        local i = require("gzreader_gamefocus").at(self.items, px, py)
        if i then return self:use(self.items[i]) end
        return true
    end

    function Page:onTrMove(side)
        local to = require("gzreader_gamefocus").move(self.items, self.focus, side)
        if to then self.focus = to end
        return self:redraw()
    end

    function Page:onTrPress()
        local item = self.items[self.focus]
        return item and self:use(item) or true
    end

    function Page:onTrHome() return require("gzreader_tabs").goHome(self) end

    function Page:onTrClose()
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

--- Open Triangles. opts.on_close: called when it closes (the game board draws itself again).
--- opts.challenge { id, game }: a challenge's picture (gzreader_challenge.lua), the same for everyone asked.
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, challenge = opts and opts.challenge }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: triangles opened", self.challenge and "(a challenge)" or "")
    return self
end

return Screen_
