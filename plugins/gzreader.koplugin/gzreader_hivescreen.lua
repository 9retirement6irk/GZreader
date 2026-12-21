--[[--
The Spelling Hive board: the game board's Spelling Hive (gzreader_hive.lua), drawn.

From the top: how far you are (the share's name, a bar with a notch at each
name, your points), the word being made, the honeycomb (the middle letter
dark; gold on a colour screen), Delete / Shuffle / Enter, the words found,
and Rules / Words / New game along the foot.

- Touch: tap letters, Enter to play the word, Delete to take a letter back,
  Shuffle to turn the outer letters round. The X closes.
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
local function G() return require("gzreader_hive") end

function Screen_.rules()
    return table.concat({
        _("Spelling Hive: make words from the seven letters."),
        _("A word has four letters or more, uses only these letters, and always the one in the middle. A letter can be used as often as you like."),
        _("Four letters score 1 point. A longer word scores a point a letter. A word that uses all seven letters scores 7 more: every hive has at least one."),
        _("Your points are a share of all the points in the hive. Reach Brilliant to finish the game; go on to find every word for a full hive."),
        _("Words: the words you've found, and how many are still to find by their first letter."),
    }, "\n\n")
end

function Screen_.whyText(why)
    if why == "short" then return _("Four letters or more.") end
    if why == "letters" then return _("Only the hive's letters.") end
    if why == "centre" then return _("It needs the middle letter.") end
    if why == "found" then return _("You have that one.") end
    if why == "word" then return _("That isn't in the word list.") end
    if why == "lists" then return _("The word lists aren't on this device yet.") end
    return ""
end

--- What a word just played says: "+7", "All seven letters! +14", and the name reached.
function Screen_.playedText(out)
    local said = out.pangram and T(_("All seven letters! +%1"), out.points) or T(_("+%1"), out.points)
    if out.full then return said .. " \u{00B7} " .. _("A full hive: every word found!") end
    if out.goal then return said .. " \u{00B7} " .. _("Brilliant! Go on for a full hive.") end
    if out.up then return said .. " \u{00B7} " .. out.up end
    return said
end

--- "Solid · 23 points · 5 to Great"
function Screen_.standingText(k)
    local Gm = G()
    local name, at, next_at = Gm.rank(k.score, k.total)
    local said = name .. " \u{00B7} " .. (k.score == 1 and _("1 point") or T(_("%1 points"), k.score))
    if next_at then said = said .. " \u{00B7} " .. T(_("%1 to %2"), next_at - k.score, Gm.RANKS[at + 1].name) end
    return said
end

--- The Words window's text: yours in order of the alphabet (a star on one with all seven letters), then what's left.
function Screen_.wordsText(k)
    local Gm = G()
    local mine = {}
    for _i, w in ipairs(k.found) do mine[#mine + 1] = w end
    table.sort(mine)
    local lines = { T(_("%1 of %2 words \u{00B7} %3 of %4 points"), #k.found, #k.words, k.score, k.total), "" }
    for _i, w in ipairs(mine) do
        lines[#lines + 1] = (Gm.isPangram(w, k.letters) and "\u{2605} " or "") .. w:upper() .. "  " .. Gm.points(w, k.letters)
    end
    if #mine == 0 then lines[#lines + 1] = _("No words yet.") end
    local has = {}
    for _i, w in ipairs(k.found) do has[w] = true end
    local left, order = {}, {}
    for _i, w in ipairs(k.words) do
        if not has[w] then
            local first = w:sub(1, 1):upper()
            if not left[first] then left[first] = 0; order[#order + 1] = first end
            left[first] = left[first] + 1
        end
    end
    if #order > 0 then
        local parts = {}
        for _i, first in ipairs(order) do parts[#parts + 1] = first .. " \u{00D7}" .. left[first] end
        lines[#lines + 1] = ""
        lines[#lines + 1] = _("Still to find, by first letter:")
        lines[#lines + 1] = table.concat(parts, "   ")
    end
    return table.concat(lines, "\n")
end

--- Where everything is on a screen of w × h: bar, word, cells = { 7 × { cx, cy, x, y, w, h } } (the middle first, then
--- clockwise from the top), r (a cell's corner radius), actions = { del, shuffle, enter }, found, buttons = { rules, words, new }.
function Screen_.layout(w, h, px, keys)
    local margin, gap = px(12), px(8)
    local banner_h, button_h, bar_h, word_h = px(40), px(42), px(46), px(46)
    local hint_h = keys and px(18) or 0
    local L = { margin = margin, gap = gap, banner_h = banner_h }
    local by = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local bw = math.floor((w - margin * 2 - gap * 2) / 3)
    L.buttons = {
        rules = { x = margin, y = by, w = bw, h = button_h },
        words = { x = margin + bw + gap, y = by, w = bw, h = button_h },
        new = { x = margin + (bw + gap) * 2, y = by, w = bw, h = button_h },
    }
    L.bar = { x = margin, y = banner_h + gap, w = w - margin * 2, h = bar_h }
    L.word = { x = margin, y = L.bar.y + bar_h + gap, w = w - margin * 2, h = word_h }
    local top = L.word.y + word_h + gap
    local room = by - gap - top
    -- the words found: about a fifth of the room, under the action keys
    local found_h = math.max(px(54), math.floor(room * 0.2))
    local hive_h = room - found_h - button_h - gap * 2
    -- the honeycomb: flat-topped cells, the six round the middle one; 5 radii wide, 3 cells (3 × √3 radii) tall
    local spread = 1.07
    local r = math.floor(math.min(hive_h / (3 * 1.7321 * spread), (w - margin * 2) / (5 * spread), px(110)))
    local ch = math.floor(r * 1.7321)
    local cx, cy = math.floor(w / 2), top + math.floor(hive_h / 2)
    local dx, dy = math.floor(r * 1.5 * spread), math.floor(ch * spread)
    local at = { { 0, 0 }, { 0, -dy }, { dx, -math.floor(dy / 2) }, { dx, math.floor(dy / 2) }, { 0, dy }, { -dx, math.floor(dy / 2) }, { -dx, -math.floor(dy / 2) } }
    L.cells, L.r = {}, r
    for i, p in ipairs(at) do
        L.cells[i] = { cx = cx + p[1], cy = cy + p[2], x = cx + p[1] - r, y = cy + p[2] - math.floor(ch / 2), w = r * 2, h = ch }
    end
    local ay = top + hive_h + gap
    local aw = math.floor((w - margin * 2 - gap * 2) / 3)
    L.actions = {
        del = { x = margin, y = ay, w = aw, h = button_h },
        shuffle = { x = margin + aw + gap, y = ay, w = aw, h = button_h },
        enter = { x = margin + (aw + gap) * 2, y = ay, w = aw, h = button_h },
    }
    L.found = { x = margin, y = ay + button_h + gap, w = w - margin * 2, h = by - gap - (ay + button_h + gap) }
    L.fits = r >= px(26) and L.found.h >= px(30)
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A flat-topped six-sided cell of radius r round cx, cy: `hex` in colour, `grey` otherwise. A rectangle a row.
function Screen_.cell(bb, cx, cy, r, hex, grey)
    local GC = require("gzreader_gamecolour")
    local ink = GC.ink(hex)
    local fill = (ink and bb.paintRectRGB32) and bb.paintRectRGB32 or bb.paintRect
    local colour = (ink and bb.paintRectRGB32) and ink or grey
    if not colour then return end
    local half_h = math.floor(r * 0.866)
    for dy = -half_h, half_h do
        local half = math.floor(r - math.abs(dy) * 0.5774)
        fill(bb, cx - half, cy + dy, half * 2 + 1, 1, colour)
    end
end

local ACTIONS = { "del", "shuffle", "enter" }
local BUTTONS = { "rules", "words", "new" }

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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "spelling hive" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.typed, self.focus = "", 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                HvClose = { { g.Back } },
                HvHome = { { "Home" } },
                HvUp = { { "Up" }, event = "HvMove", args = "n" },
                HvDown = { { "Down" }, event = "HvMove", args = "s" },
                HvLeft = { { "Left" }, event = "HvMove", args = "w" },
                HvRight = { { "Right" }, event = "HvMove", args = "e" },
                HvPress = { { "Press" } },
            }
            if Device:hasKeyboard() then
                for i = 1, 26 do
                    local l = string.char(64 + i)
                    self.key_events["HvLetter" .. l] = { { l }, event = "HvKey", args = l:lower() }
                end
                self.key_events.HvDel = { { "Del" }, { "Backspace" }, event = "HvDo", args = "del" }
                self.key_events.HvEnter = { { "Enter" }, { "Return" }, event = "HvDo", args = "enter" }
            end
        end
        if self.touch then
            self.ges_events = { HvTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        -- (what the 5-way moves over: the seven cells, the three action keys, the three buttons)
        local L = self.L
        self.items = {}
        for i = 1, 7 do self.items[#self.items + 1] = { x = L.cells[i].x, y = L.cells[i].y, w = L.cells[i].w, h = L.cells[i].h, cell = i } end
        for _i, id in ipairs(ACTIONS) do local t = L.actions[id]; self.items[#self.items + 1] = { x = t.x, y = t.y, w = t.w, h = t.h, action = id } end
        for _i, id in ipairs(BUTTONS) do local t = L.buttons[id]; self.items[#self.items + 1] = { x = t.x, y = t.y, w = t.w, h = t.h, button = id } end
        local k = select(2, G().state(self.plugin))
        self.note = (k and #k.found == 0) and _("Make a word of four letters or more with the middle letter.") or ""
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
        local Gm = G()
        local m, k = Gm.state(self.plugin)
        local L = self.L
        local W = self.dimen.w
        bb:paintRect(x, y, W, self.dimen.h, white)
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("SPELLING HIVE"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(m.label or T(_("Hive %1 \u{00B7} %2 finished"), m.played or 1, m.wins or 0), Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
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
            none:paintTo(bb, x + L.margin, y + L.bar.y)
            return
        end
        -- how far: the name and the points over a bar with a notch where each name starts
        local b = L.bar
        local stand = self:text(Screen_.standingText(k), Font:getFace("smallinfofontbold", 13), b.w)
        stand:paintTo(bb, x + b.x, y + b.y)
        local line_h = math.max(6, S(8))
        local ly = y + b.y + b.h - line_h - S(6)
        bb:paintRoundedRect(x + b.x, ly, b.w, line_h, shade(0.2), math.floor(line_h / 2))
        local share = math.min(1, k.score / k.total)
        local done_w = math.floor(b.w * share)
        if done_w > 0 then
            bb:paintRoundedRect(x + b.x, ly, math.max(line_h, done_w), line_h, black, math.floor(line_h / 2))
            GC.rounded(bb, x + b.x, ly, math.max(line_h, done_w), line_h, GC.GOLD, nil, math.floor(line_h / 2))
        end
        for _i, rk in ipairs(Gm.RANKS) do
            local nx = x + b.x + math.min(b.w - 2, math.floor(b.w * rk.at))
            local reached = k.score >= math.ceil(rk.at * k.total)
            bb:paintRect(nx, ly - S(3), math.max(2, S(2)), line_h + S(6), reached and black or shade(0.5))
        end
        -- the word being made (the middle letter underlined), or what was last said
        local wd = L.word
        bb:paintRect(x + wd.x, y + wd.y + wd.h - 2, wd.w, 2, shade(0.4))
        if self.typed ~= "" then
            local word = self:text(self.typed:upper(), Font:getFace("smallinfofontbold", sizeFor(wd.h * 0.5)), wd.w)
            word:paintTo(bb, x + wd.x + math.floor((wd.w - word:getSize().w) / 2), y + wd.y + math.floor((wd.h - word:getSize().h) / 2))
        elseif self.note and self.note ~= "" then
            local box = TextBoxWidget:new{ text = self.note, face = Font:getFace("smallinfofont", 13), width = wd.w, height = wd.h - S(4), alignment = "center",
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + wd.x, y + wd.y + math.max(0, math.floor((wd.h - box:getSize().h) / 2)))
        end
        -- the honeycomb
        local on = self.keys and self.items[self.focus] or nil
        local colour = GC.on()
        for i, c in ipairs(L.cells) do
            local middle = i == 1
            Screen_.cell(bb, x + c.cx, y + c.cy, L.r, nil, black)
            local inset = math.max(2, S(2))
            if middle then
                -- (dark on a grey screen, the letter white; gold in colour, the letter black)
                Screen_.cell(bb, x + c.cx, y + c.cy, L.r - inset, GC.GOLD, black)
            else
                Screen_.cell(bb, x + c.cx, y + c.cy, L.r - inset, GC.PALE, white)
            end
            if on and on.cell == i then
                Screen_.cell(bb, x + c.cx, y + c.cy, L.r - inset * 3, nil, middle and white or black)
                Screen_.cell(bb, x + c.cx, y + c.cy, L.r - inset * 5, middle and GC.GOLD or GC.PALE, middle and black or white)
            end
            local ch = k.letters:sub(i, i):upper()
            local t = self:text(ch, Font:getFace("smallinfofontbold", sizeFor(L.r * 0.8)), nil, (middle and not colour) and white or black)
            t:paintTo(bb, x + c.cx - math.floor(t:getSize().w / 2), y + c.cy - math.floor(t:getSize().h / 2))
        end
        -- Delete, Shuffle, Enter
        local names = { del = _("Delete"), shuffle = _("Shuffle"), enter = _("Enter") }
        for id, t in pairs(L.actions) do
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, white, S(8))
            bb:paintBorder(x + t.x, y + t.y, t.w, t.h, math.max(2, S(2)), black, S(8))
            if on and on.action == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), black, S(5)) end
            local l = self:text(names[id], Font:getFace("smallinfofontbold", 14), t.w - S(12))
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        -- the words found, the newest first
        local f = L.found
        local head = self:text(T(_("%1 of %2 words"), #k.found, #k.words), Font:getFace("smallinfofontbold", 12), f.w)
        head:paintTo(bb, x + f.x, y + f.y)
        local list = {}
        for i = #k.found, 1, -1 do list[#list + 1] = (Gm.isPangram(k.found[i], k.letters) and "\u{2605}" or "") .. k.found[i]:upper() end
        if #list > 0 and f.h - head:getSize().h > S(16) then
            local box = TextBoxWidget:new{ text = table.concat(list, "  "), face = Font:getFace("smallinfofont", 12), width = f.w, height = f.h - head:getSize().h - S(2),
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + f.x, y + f.y + head:getSize().h + S(2))
        end
        -- the foot's buttons
        local foot = { rules = _("Rules"), words = _("Words"), new = _("New game") }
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
        if not k.letters:find(ch, 1, true) then
            self.typed, self.note = self.typed, Screen_.whyText("letters")
            if self.typed == "" then return self:redraw() end
            return true
        end
        if #self.typed < 19 then self.typed = self.typed .. ch end
        self.note = ""
        return self:redraw()
    end

    function Page:enter()
        if self.typed == "" then return true end
        local out, why = G().play(self.plugin, self.typed)
        self.typed = ""
        if not out then
            self.note = Screen_.whyText(why)
            return self:redraw()
        end
        self.note = Screen_.playedText(out)
        self:redraw(out.goal or out.full)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    function Page:action(id)
        if id == "del" then
            self.typed = self.typed:sub(1, -2)
            self.note = ""
            return self:redraw()
        elseif id == "shuffle" then
            local k = select(2, G().state(self.plugin))
            if k then
                self.shuffles = (self.shuffles or 0) + 1
                G().shuffle(k, require("gzreader_puzzles").rng("hive shuffle:" .. k.letters .. ":" .. self.shuffles))
            end
            return self:redraw()
        end
        return self:enter()
    end

    function Page:button(id)
        if id == "rules" then
            UIManager:show(require("ui/widget/textviewer"):new{ title = _("Spelling Hive: the rules"), text = Screen_.rules(), justified = false })
        elseif id == "words" then
            local k = select(2, G().state(self.plugin))
            if k then UIManager:show(require("ui/widget/textviewer"):new{ title = _("Spelling Hive: your words"), text = Screen_.wordsText(k), justified = false }) end
        else
            G().deal(self.plugin)
            self.typed, self.note = "", _("A new hive.")
            return self:redraw(true)
        end
        return true
    end

    function Page:use(item)
        if item.cell then
            local k = select(2, G().state(self.plugin))
            return k and self:letter(k.letters:sub(item.cell, item.cell)) or true
        end
        if item.action then return self:action(item.action) end
        return self:button(item.button)
    end

    function Page:onHvTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onHvClose() end
        local i = require("gzreader_gamefocus").at(self.items, px, py)
        if i then return self:use(self.items[i]) end
        return true
    end

    function Page:onHvKey(ch) return self:letter(ch) end
    function Page:onHvDo(id) return self:action(id) end

    function Page:onHvMove(side)
        local to = require("gzreader_gamefocus").move(self.items, self.focus, side)
        if to then self.focus = to end
        return self:redraw()
    end

    function Page:onHvPress()
        local item = self.items[self.focus]
        return item and self:use(item) or true
    end

    function Page:onHvHome() return require("gzreader_tabs").goHome(self) end

    function Page:onHvClose()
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

--- Open Spelling Hive. opts.on_close: called when it closes (the game board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    -- (the word lists aren't in GZreader's packages: downloaded first, the hive opened after)
    local Assets = require("gzreader_assets")
    if not Assets.usable("game-words") then
        return Assets.ensure("game-words", function() Screen_.show(plugin, opts) end)
    end
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: spelling hive opened")
    return self
end

return Screen_
