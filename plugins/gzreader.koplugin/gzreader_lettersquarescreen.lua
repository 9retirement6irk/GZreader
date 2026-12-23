--[[--
The Letter Square board: the game board's Letter Square (gzreader_lettersquare.lua), drawn.

From the top: how many letters are used, the word being made, the square
with its twelve letters (three a side, each on a chip with a dot on the
square's edge; lines join the letters of the words: the word being made
dark, earlier ones pale), Delete / Enter, the words played, and Rules /
Solution / New game along the foot.

A letter's chip: white while it hasn't been used, grey once it has (pale
gold on a colour screen), black while it's in the word being made.

- Touch: tap letters, Enter to play the word, Delete to take a letter back
  (past the start of a word: the word before comes back). The X closes.
- Keys: on a Kindle with a keyboard, type the letters; Del takes one back
  and Enter plays. The 5-way moves over the letters and the buttons, Press
  uses the one marked. Back closes.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function G() return require("gzreader_lettersquare") end

function Screen_.rules()
    return table.concat({
        _("Letter Square: twelve letters stand round a square, three on each side. Join them into words until every letter has been used."),
        _("A word has three letters or more. Two letters that follow each other can't be on the same side of the square."),
        _("Each word after the first starts with the last letter of the word before. A letter can be used again, in the same word or a later one."),
        _("Every letter used: solved. The fewer words the better: every square can be done in two."),
        _("Delete takes a letter back; at the start of a word it brings the word before back. Solution shows two words that do it, and ends the game."),
    }, "\n\n")
end

function Screen_.whyText(why, k)
    if why == "over" then return _("The game is over. New game starts another.") end
    if why == "short" then return _("Three letters or more.") end
    if why == "letters" then return _("That letter isn't on the square.") end
    if why == "side" then return _("Two letters in a row can't be from the same side.") end
    if why == "start" then
        local must = k and G().mustStart(k)
        return must and T(_("The word must start with %1."), must:upper()) or _("The word must start with the last word's last letter.")
    end
    if why == "again" then return _("You've played that word.") end
    if why == "word" then return _("That isn't in the word list.") end
    if why == "lists" then return _("The word lists aren't on this device yet.") end
    return ""
end

function Screen_.overText(k)
    if k.won then return #k.words == 1 and _("Solved in 1 word!") or T(_("Solved in %1 words!"), #k.words) end
    return T(_("One way: %1, then %2."), tostring(k.answer[1]):upper(), tostring(k.answer[2]):upper())
end

--- "7 of 12 letters used · word 3"
function Screen_.standingText(k, typed)
    local n = select(2, G().used(k, typed))
    local said = T(_("%1 of 12 letters used"), n)
    if not k.over then said = said .. " \u{00B7} " .. T(_("word %1"), #k.words + 1) end
    return said
end

--- Where everything is on a screen of w × h: status, word, square = { x, y, s }, chip (a chip's radius), spots = { 12 ×
--- { side, at (1–3), dx, dy (the dot on the edge), cx, cy (the chip's middle), x, y, w, h } } in the order top, right,
--- bottom, left, actions = { del, enter }, played, buttons = { rules, solution, new }.
function Screen_.layout(w, h, px, keys)
    local margin, gap = px(12), px(8)
    local banner_h, button_h, status_h, word_h = px(40), px(42), px(26), px(46)
    local hint_h = keys and px(18) or 0
    local L = { margin = margin, gap = gap, banner_h = banner_h }
    local by = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local bw = math.floor((w - margin * 2 - gap * 2) / 3)
    L.buttons = {
        rules = { x = margin, y = by, w = bw, h = button_h },
        solution = { x = margin + bw + gap, y = by, w = bw, h = button_h },
        new = { x = margin + (bw + gap) * 2, y = by, w = bw, h = button_h },
    }
    L.status = { x = margin, y = banner_h + gap, w = w - margin * 2, h = status_h }
    L.word = { x = margin, y = L.status.y + status_h, w = w - margin * 2, h = word_h }
    local top = L.word.y + word_h + gap
    local room = by - gap - top
    local played_h = math.max(px(44), math.floor(room * 0.14))
    local area_h = room - played_h - button_h - gap * 2
    -- the square, with a chip outside each letter's dot
    local side_room = math.min(w - margin * 2, area_h)
    local chip = math.floor(math.min(side_room * 0.07, px(46)))
    local out = chip * 2 + math.max(4, px(6)) -- (from the edge to the far side of a chip)
    local s = side_room - out * 2
    local sx, sy = math.floor((w - s) / 2), top + math.floor((area_h - s) / 2)
    L.square, L.chip = { x = sx, y = sy, s = s }, chip
    L.spots = {}
    local reach = chip + math.max(4, px(6))
    for side = 1, 4 do
        for at = 1, 3 do
            local along = math.floor(s * at / 4)
            local dx, dy, cx, cy
            if side == 1 then dx, dy = sx + along, sy; cx, cy = dx, dy - reach
            elseif side == 2 then dx, dy = sx + s, sy + along; cx, cy = dx + reach, dy
            elseif side == 3 then dx, dy = sx + along, sy + s; cx, cy = dx, dy + reach
            else dx, dy = sx, sy + along; cx, cy = dx - reach, dy end
            local half = math.floor(math.min(s / 8, chip * 1.5))
            L.spots[#L.spots + 1] = { side = side, at = at, dx = dx, dy = dy, cx = cx, cy = cy,
                x = math.min(cx, dx) - half, y = math.min(cy, dy) - half, w = math.abs(cx - dx) + half * 2, h = math.abs(cy - dy) + half * 2 }
        end
    end
    local ay = top + area_h + gap
    local aw = math.floor((w - margin * 2 - gap) / 2)
    L.actions = { del = { x = margin, y = ay, w = aw, h = button_h }, enter = { x = margin + aw + gap, y = ay, w = aw, h = button_h } }
    L.played = { x = margin, y = ay + button_h + gap, w = w - margin * 2, h = by - gap - (ay + button_h + gap) }
    L.fits = chip >= px(14) and s >= px(120)
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A straight line `t` thick from x1, y1 to x2, y2: `hex` in colour, `grey` otherwise.
function Screen_.line(bb, x1, y1, x2, y2, t, hex, grey)
    local GC = require("gzreader_gamecolour")
    local ink = GC.ink(hex)
    local fill = (ink and bb.paintRectRGB32) and bb.paintRectRGB32 or bb.paintRect
    local colour = (ink and bb.paintRectRGB32) and ink or grey
    if not colour then return end
    local dx, dy = x2 - x1, y2 - y1
    local steps = math.max(math.abs(dx), math.abs(dy))
    local half = math.floor(t / 2)
    if steps == 0 then return fill(bb, x1 - half, y1 - half, t, t, colour) end
    -- (runs along the longer way are painted as one rectangle each)
    if math.abs(dx) >= math.abs(dy) then
        local from, last_y = 0, y1
        for i = 0, steps do
            local yy = y1 + math.floor(dy * i / steps + 0.5)
            if yy ~= last_y or i == steps then
                local to = (i == steps and yy == last_y) and i or i - 1
                local xa, xb = x1 + (dx >= 0 and from or -to), x1 + (dx >= 0 and to or -from)
                fill(bb, xa, last_y - half, xb - xa + 1, t, colour)
                if i == steps and yy ~= last_y then fill(bb, x2, yy - half, 1, t, colour) end
                from, last_y = i, yy
            end
        end
    else
        local from, last_x = 0, x1
        for i = 0, steps do
            local xx = x1 + math.floor(dx * i / steps + 0.5)
            if xx ~= last_x or i == steps then
                local to = (i == steps and xx == last_x) and i or i - 1
                local ya, yb = y1 + (dy >= 0 and from or -to), y1 + (dy >= 0 and to or -from)
                fill(bb, last_x - half, ya, t, yb - ya + 1, colour)
                if i == steps and xx ~= last_x then fill(bb, xx - half, y2, t, 1, colour) end
                from, last_x = i, xx
            end
        end
    end
end

local ACTIONS = { "del", "enter" }
local BUTTONS = { "rules", "solution", "new" }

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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "letter square" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.typed, self.focus = "", 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                LsClose = { { g.Back } },
                LsHome = { { "Home" } },
                LsUp = { { "Up" }, event = "LsMove", args = "n" },
                LsDown = { { "Down" }, event = "LsMove", args = "s" },
                LsLeft = { { "Left" }, event = "LsMove", args = "w" },
                LsRight = { { "Right" }, event = "LsMove", args = "e" },
                LsPress = { { "Press" } },
            }
            if Device:hasKeyboard() then
                for i = 1, 26 do
                    local l = string.char(64 + i)
                    self.key_events["LsLetter" .. l] = { { l }, event = "LsKey", args = l:lower() }
                end
                self.key_events.LsDel = { { "Del" }, { "Backspace" }, event = "LsDo", args = "del" }
                self.key_events.LsEnter = { { "Enter" }, { "Return" }, event = "LsDo", args = "enter" }
            end
        end
        if self.touch then
            self.ges_events = { LsTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        local L = self.L
        self.items = {}
        for i, sp in ipairs(L.spots) do self.items[#self.items + 1] = { x = sp.x, y = sp.y, w = sp.w, h = sp.h, spot = i } end
        for _i, id in ipairs(ACTIONS) do local t = L.actions[id]; self.items[#self.items + 1] = { x = t.x, y = t.y, w = t.w, h = t.h, action = id } end
        for _i, id in ipairs(BUTTONS) do local t = L.buttons[id]; self.items[#self.items + 1] = { x = t.x, y = t.y, w = t.w, h = t.h, button = id } end
        local k = select(2, G().state(self.plugin))
        self:start(k)
        self.note = k and (k.over and Screen_.overText(k) or (#k.words == 0 and _("Join the letters into a word. Not two in a row from one side.") or "")) or ""
    end

    --- The word being made starts with the last word's last letter.
    function Page:start(k)
        self.typed = (k and not k.over and G().mustStart(k)) or ""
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

    --- The spot a letter is at (1–12).
    function Page:spotOf(k, ch)
        for side = 1, 4 do
            local at = k.sides[side]:find(ch, 1, true)
            if at then return (side - 1) * 3 + at end
        end
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local GC = require("gzreader_gamecolour")
        local Gm = G()
        local m, k = Gm.state(self.plugin)
        local L = self.L
        local W = self.dimen.w
        bb:paintRect(x, y, W, self.dimen.h, white)
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("LETTER SQUARE"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(m.label or T(_("Square %1 \u{00B7} %2 solved"), m.played or 1, m.wins or 0), Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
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
        if not k then
            local none = self:text(Screen_.whyText("lists"), Font:getFace("smallinfofont", 14), W - L.margin * 2)
            none:paintTo(bb, x + L.margin, y + L.status.y)
            return
        end
        local stand = self:text(Screen_.standingText(k, self.typed), Font:getFace("smallinfofontbold", 13), L.status.w)
        stand:paintTo(bb, x + L.status.x, y + L.status.y)
        -- the word being made, or what was last said
        local wd = L.word
        bb:paintRect(x + wd.x, y + wd.y + wd.h - 2, wd.w, 2, shade(0.4))
        -- (something said stays until the next letter)
        if self.note and self.note ~= "" then
            local box = TextBoxWidget:new{ text = self.note, face = Font:getFace("smallinfofont", 13), width = wd.w, height = wd.h - S(4), alignment = "center",
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + wd.x, y + wd.y + math.max(0, math.floor((wd.h - box:getSize().h) / 2)))
        elseif self.typed ~= "" then
            local word = self:text(self.typed:upper(), Font:getFace("smallinfofontbold", sizeFor(wd.h * 0.5)), wd.w)
            word:paintTo(bb, x + wd.x + math.floor((wd.w - word:getSize().w) / 2), y + wd.y + math.floor((wd.h - word:getSize().h) / 2))
        end
        -- the square
        local sq = L.square
        bb:paintRect(x + sq.x, y + sq.y, sq.s, sq.s, white)
        GC.rect(bb, x + sq.x, y + sq.y, sq.s, sq.s, GC.PALE, nil)
        bb:paintBorder(x + sq.x, y + sq.y, sq.s, sq.s, math.max(2, S(3)), black)
        -- the words' lines: earlier words pale, the one being made dark (blue in colour)
        local function trace(word, t, hex, grey)
            for i = 2, #word do
                local a, b = self:spotOf(k, word:sub(i - 1, i - 1)), self:spotOf(k, word:sub(i, i))
                if a and b then
                    Screen_.line(bb, x + L.spots[a].dx, y + L.spots[a].dy, x + L.spots[b].dx, y + L.spots[b].dy, t, hex, grey)
                end
            end
        end
        local shown = k.words
        if k.over and not k.won then shown = k.answer end
        for _i, word in ipairs(shown) do trace(word, math.max(2, S(2)), nil, shade(0.45)) end
        if not k.over then trace(self.typed, math.max(4, S(5)), GC.BLUE, black) end
        -- the letters
        local used = Gm.used(k)
        local in_word = {}
        if not k.over then for ch in self.typed:gmatch("%l") do in_word[ch] = true end end
        local last = (not k.over and self.typed ~= "") and self.typed:sub(-1) or nil
        local on = self.keys and self.items[self.focus] or nil
        local dot = math.max(4, math.floor(L.chip * 0.3))
        for i, sp in ipairs(L.spots) do
            local side, at = math.floor((i - 1) / 3) + 1, (i - 1) % 3 + 1
            local ch = k.sides[side]:sub(at, at)
            local cx, cy = x + sp.cx, y + sp.cy
            GC.disc(bb, cx, cy, L.chip, black)
            local letter_colour = black
            if in_word[ch] then
                GC.circle(bb, cx, cy, L.chip - math.max(2, S(2)), GC.BLUE, nil)
                letter_colour = white
            elseif used[ch] then
                GC.circle(bb, cx, cy, L.chip - math.max(2, S(2)), GC.YELLOW, shade(0.3))
            else
                GC.disc(bb, cx, cy, L.chip - math.max(2, S(2)), white)
            end
            if on and on.spot == i then GC.disc(bb, cx, cy, L.chip + math.max(4, S(5)), black, math.max(2, S(3))) end
            local t = self:text(ch:upper(), Font:getFace("smallinfofontbold", sizeFor(L.chip * 1.0)), nil, letter_colour)
            t:paintTo(bb, cx - math.floor(t:getSize().w / 2), cy - math.floor(t:getSize().h / 2))
            -- its dot on the edge: filled once the letter is used, larger where the word stands
            GC.disc(bb, x + sp.dx, y + sp.dy, ch == last and dot + math.max(2, S(3)) or dot, black)
            if not (used[ch] or in_word[ch]) then GC.disc(bb, x + sp.dx, y + sp.dy, dot - math.max(2, S(2)), white) end
        end
        -- Delete, Enter
        local names = { del = _("Delete"), enter = _("Enter") }
        for id, t in pairs(L.actions) do
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, white, S(8))
            bb:paintBorder(x + t.x, y + t.y, t.w, t.h, math.max(2, S(2)), black, S(8))
            if on and on.action == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), black, S(5)) end
            local l = self:text(names[id], Font:getFace("smallinfofontbold", 14), t.w - S(12))
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        -- the words played, in order
        local p = L.played
        local list = {}
        for _i, word in ipairs(k.words) do list[#list + 1] = word:upper() end
        local said = #list > 0 and table.concat(list, " \u{2013} ") or _("No words yet.")
        local box = TextBoxWidget:new{ text = said, face = Font:getFace("smallinfofont", 13), width = p.w, height = p.h, alignment = "center",
            height_adjust = true, height_overflow_show_ellipsis = true }
        self.widgets[#self.widgets + 1] = box
        box:paintTo(bb, x + p.x, y + p.y)
        -- the foot's buttons
        local foot = { rules = _("Rules"), solution = _("Solution"), new = _("New game") }
        for id, t in pairs(L.buttons) do
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if on and on.button == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(foot[id], Font:getFace("smallinfofontbold", 14), t.w - S(12), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(Device:hasKeyboard() and _("Type the letters · Del: back one · Enter: play the word · Back: close")
                or _("5-way: a letter · Press: use it · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    --- A letter typed or tapped (small).
    function Page:letter(ch)
        local k = select(2, G().state(self.plugin))
        if not k then return true end
        if k.over then
            self.note = Screen_.whyText("over")
            return self:redraw()
        end
        local ok, why = G().canAdd(k, self.typed, ch)
        if not ok then
            self.note = Screen_.whyText(why, k)
            return self:redraw()
        end
        if #self.typed < 19 then self.typed = self.typed .. ch end
        self.note = ""
        return self:redraw()
    end

    function Page:enter()
        local k = select(2, G().state(self.plugin))
        if not k then return true end
        if k.over then
            self.note = Screen_.whyText("over")
            return self:redraw()
        end
        local out, why = G().play(self.plugin, self.typed)
        if not out then
            self.note = Screen_.whyText(why, k)
            return self:redraw()
        end
        self:start(k)
        self.note = k.over and Screen_.overText(k) or (out.left == 1 and _("1 letter to go.") or T(_("%1 letters to go."), out.left))
        self:redraw(k.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    --- Delete: a letter back; at a word's start, the word before comes back to be changed.
    function Page:delete()
        local k = select(2, G().state(self.plugin))
        if not k or k.over then return true end
        local keep = G().mustStart(k) and 1 or 0
        if #self.typed > keep then
            self.typed = self.typed:sub(1, -2)
        elseif #k.words > 0 then
            local word = k.words[#k.words]
            G().undo(k)
            self.typed = word
            if self.plugin.saveSoon then self.plugin:saveSoon() else self.plugin:save() end
        end
        self.note = ""
        return self:redraw()
    end

    function Page:action(id)
        if id == "del" then return self:delete() end
        return self:enter()
    end

    function Page:solution()
        local k = select(2, G().state(self.plugin))
        if not k then return true end
        if k.over then
            self.note = Screen_.overText(k)
            return self:redraw()
        end
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = _("Show two words that solve it? This ends the game."),
            ok_text = _("Show"),
            ok_callback = function()
                G().giveUp(k)
                self.plugin:save()
                self.typed, self.note = "", Screen_.overText(k)
                self:redraw(true)
            end,
        })
        return true
    end

    function Page:button(id)
        if id == "rules" then
            UIManager:show(require("ui/widget/textviewer"):new{ title = _("Letter Square: the rules"), text = Screen_.rules(), justified = false })
            return true
        elseif id == "solution" then
            return self:solution()
        end
        local k = select(2, G().deal(self.plugin))
        self:start(k)
        self.note = _("A new square.")
        return self:redraw(true)
    end

    function Page:use(item)
        if item.spot then
            local k = select(2, G().state(self.plugin))
            if not k then return true end
            local side, at = math.floor((item.spot - 1) / 3) + 1, (item.spot - 1) % 3 + 1
            return self:letter(k.sides[side]:sub(at, at))
        end
        if item.action then return self:action(item.action) end
        return self:button(item.button)
    end

    function Page:onLsTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onLsClose() end
        local i = require("gzreader_gamefocus").at(self.items, px, py)
        if i then return self:use(self.items[i]) end
        return true
    end

    function Page:onLsKey(ch) return self:letter(ch) end
    function Page:onLsDo(id) return self:action(id) end

    function Page:onLsMove(side)
        local to = require("gzreader_gamefocus").move(self.items, self.focus, side)
        if to then self.focus = to end
        return self:redraw()
    end

    function Page:onLsPress()
        local item = self.items[self.focus]
        return item and self:use(item) or true
    end

    function Page:onLsHome() return require("gzreader_tabs").goHome(self) end

    function Page:onLsClose()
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

--- Open Letter Square. opts.on_close: called when it closes (the game board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    -- (the word lists aren't in GZreader's packages: downloaded first, the square opened after)
    local Assets = require("gzreader_assets")
    if not Assets.usable("game-words") then
        return Assets.ensure("game-words", function() Screen_.show(plugin, opts) end)
    end
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: letter square opened")
    return self
end

return Screen_
