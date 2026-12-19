--[[--
The Groups of Four board: the game board's Groups of Four (gzreader_groups.lua), drawn.

The groups found so far across the top, each a dark band with its name and
its four words; under them the words still in play, four to a row; then
how many mistakes are left and what just happened. Along the foot: Submit,
Shuffle, Clear, Rules, New game.

- Touch: tap a word to choose it (up to four; again to let it go), then
  Submit. The X closes.
- Keys: the 5-way moves over the words, Press chooses one; Down from the
  last row goes to the buttons, Up back. Back closes.

A chosen word is black with white letters. On a colour screen each found
group's band has a colour of its own (gzreader_gamecolour.lua).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil, BUTTONS = { "submit", "shuffle", "clear", "rules", "new" } }
local function G() return require("gzreader_groups") end

function Screen_.rules()
    return table.concat({
        _("Groups of Four: sixteen words belong to four groups of four. Each group has something in common: its name is shown when you find it."),
        _("Choose four words you think go together, then Submit. Right: the group is set aside. Wrong: that's a mistake; you're told when three of your four were right."),
        _("Four mistakes and the game is lost, and the groups are shown. Find all four groups to win. Shuffle moves the words about; it changes nothing else."),
        _("Four mistakes is Normal. Easy allows six, Hard two: Difficulty… in the game's menu on the board."),
        _("The groups come from the game board's themes: the seasons, animals, food, space, music and the rest."),
    }, "\n\n")
end

function Screen_.overText(k)
    if k.won then return k.mistakes == 0 and _("All four groups, no mistakes. You win!") or T(_("All four groups, with %1. You win!"), G().result(k.mistakes)) end
    local n = G().allowed(k)
    if n ~= G().MISTAKES then return T(_("%1 mistakes. The groups are shown."), n) end
    return _("Four mistakes. The groups are shown.")
end

--- Where everything is on a screen of w × h, with `found` groups set aside: bands = { { x, y, w, h } },
--- cells = { { x, y, w, h } } for the words in play, in order; note; buttons.
function Screen_.layout(w, h, px, keys, found)
    local margin, gap = px(12), px(8)
    local banner_h, button_h, note_h = px(40), px(42), px(64)
    local hint_h = keys and px(18) or 0
    local L = { margin = margin, gap = gap, banner_h = banner_h, bands = {}, cells = {} }
    local by = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local n = #Screen_.BUTTONS
    local bw = math.floor((w - margin * 2 - gap * (n - 1)) / n)
    L.buttons = {}
    for i, id in ipairs(Screen_.BUTTONS) do L.buttons[id] = { x = margin + (i - 1) * (bw + gap), y = by, w = bw, h = button_h } end
    local top = banner_h + gap
    local room = by - gap - note_h - top
    local row_h = math.floor(math.min((room - gap * 3) / 4, px(120)))
    local cw = math.floor((w - margin * 2 - gap * 3) / 4)
    local y = top
    for i = 1, found do
        L.bands[i] = { x = margin, y = y, w = w - margin * 2, h = row_h }
        y = y + row_h + gap
    end
    for i = 1, (4 - found) * 4 do
        local r, c = math.floor((i - 1) / 4), (i - 1) % 4
        L.cells[i] = { x = margin + c * (cw + gap), y = y + r * (row_h + gap), w = cw, h = row_h }
    end
    L.note = { x = margin, y = top + (row_h + gap) * 4, w = w - margin * 2, h = by - gap - (top + (row_h + gap) * 4) }
    L.fits = row_h >= px(40) and cw >= px(60)
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

local Page

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "groups of four" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.chosen, self.focus = {}, { zone = "words", i = 1, b = 1 }
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                GrClose = { { g.Back } },
                GrHome = { { "Home" } },
                GrUp = { { "Up" }, event = "GrMove", args = "n" },
                GrDown = { { "Down" }, event = "GrMove", args = "s" },
                GrLeft = { { "Left" }, event = "GrMove", args = "w" },
                GrRight = { { "Right" }, event = "GrMove", args = "e" },
                GrPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { GrTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        local k = select(2, G().state(self.plugin))
        self.note = k.over and Screen_.overText(k) or (not G().begun(k) and (self.touch and _("Tap four words that go together, then Submit.")
            or _("Choose four words that go together with Press, then Submit.")) or "")
        self:build()
    end

    --- The layout for the groups found so far (all four once it's over), and the words in play.
    function Page:build()
        local k = select(2, G().state(self.plugin))
        self.shown = {}
        for _i, g in ipairs(k.found) do self.shown[#self.shown + 1] = g end
        if k.over then
            for g = 1, 4 do if not G().isFound(k, g) then self.shown[#self.shown + 1] = g end end
        end
        self.words = k.over and {} or G().left(k)
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys, #self.shown)
        for w in pairs(self.chosen) do
            local here = false
            for _i, x in ipairs(self.words) do if x == w then here = true end end
            if not here then self.chosen[w] = nil end
        end
        if #self.words == 0 then self.focus.zone = "buttons" end
        if self.focus.i > #self.words then self.focus.i = math.max(1, #self.words) end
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

    function Page:count()
        local n = 0
        for _w in pairs(self.chosen) do n = n + 1 end
        return n
    end

    function Page:buttonLabel(id)
        if id == "submit" then return _("Submit") end
        if id == "shuffle" then return _("Shuffle") end
        if id == "clear" then return _("Clear") end
        if id == "rules" then return _("Rules") end
        return _("New game")
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local GC = require("gzreader_gamecolour")
        local m, k = G().state(self.plugin)
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        bb:paintRect(x, y, W, H, white)
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("GROUPS OF FOUR"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(m.label or T(_("Game %1 · won %2"), m.played or 1, m.wins or 0), Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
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
        -- the groups set aside: a band each, its name over its words (one found by you: dark; shown at the end: outlined)
        local hues = { GC.GOLD, GC.GREEN, GC.BLUE, GC.PURPLE }
        for i, g in ipairs(self.shown) do
            local t = L.bands[i]
            local mine = G().isFound(k, g)
            if mine then
                bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, shade(0.75), S(8))
                GC.rounded(bb, x + t.x, y + t.y, t.w, t.h, hues[(i - 1) % 4 + 1], nil, S(8))
            else
                bb:paintBorder(x + t.x, y + t.y, t.w, t.h, math.max(2, S(2)), black, S(8))
            end
            local ink = mine and white or black
            local name = self:text(tostring(k.groups[g].title):upper(), Font:getFace("smallinfofontbold", 14), t.w - S(16), ink)
            local words = self:text(table.concat(k.groups[g].words, " · "), Font:getFace("smallinfofont", 13), t.w - S(16), ink)
            local th = name:getSize().h + S(4) + words:getSize().h
            name:paintTo(bb, x + t.x + math.floor((t.w - name:getSize().w) / 2), y + t.y + math.floor((t.h - th) / 2))
            words:paintTo(bb, x + t.x + math.floor((t.w - words:getSize().w) / 2), y + t.y + math.floor((t.h - th) / 2) + name:getSize().h + S(4))
        end
        -- the words in play
        local on = self.keys and self.focus.zone == "words" and self.focus.i or nil
        for i, word in ipairs(self.words) do
            local t = L.cells[i]
            local picked = self.chosen[word]
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, picked and black or white, S(8))
            bb:paintBorder(x + t.x, y + t.y, t.w, t.h, math.max(1, S(1)), black, S(8))
            -- (the biggest of three sizes at which the word fits its card)
            local label
            for _j, size in ipairs({ 15, 13, 11, 9 }) do
                label = self:text(word, Font:getFace("smallinfofontbold", size), nil, picked and white or nil)
                if label:getSize().w <= t.w - S(8) then break end
            end
            label:paintTo(bb, x + t.x + math.max(S(2), math.floor((t.w - label:getSize().w) / 2)), y + t.y + math.floor((t.h - label:getSize().h) / 2))
            if on == i then bb:paintBorder(x + t.x - S(3), y + t.y - S(3), t.w + S(6), t.h + S(6), math.max(3, S(3)), black, S(10)) end
        end
        -- mistakes left, and what just happened
        local left = G().allowed(k) - k.mistakes
        local said = {}
        if not k.over then
            said[#said + 1] = T(_("Mistakes left: %1 of %2"), left, G().allowed(k))
        end
        if self.note and self.note ~= "" then said[#said + 1] = self.note end
        if #said > 0 then
            local box = TextBoxWidget:new{ text = table.concat(said, "\n"), face = Font:getFace("smallinfofont", 13), width = L.note.w, height = L.note.h, alignment = "center",
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.note.x, y + L.note.y)
        end
        -- the buttons
        local focus = self.keys and self.focus.zone == "buttons" and Screen_.BUTTONS[self.focus.b] or nil
        for _i, id in ipairs(Screen_.BUTTONS) do
            local t = L.buttons[id]
            local off = (id == "submit" and (k.over or self:count() ~= 4)) or (id == "clear" and self:count() == 0) or (id == "shuffle" and k.over)
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, off and shade(0.45) or black, S(8))
            if focus == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(self:buttonLabel(id), Font:getFace("smallinfofontbold", 13), t.w - S(8), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(_("5-way: a word · Press: choose it · Down: the buttons · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    --- A word chosen, or let go.
    function Page:toggle(word)
        if self.chosen[word] then self.chosen[word] = nil
        elseif self:count() < 4 then self.chosen[word] = true
        else self.note = _("Four are chosen. Let one go, or Submit.") return self:redraw() end
        self.note = ""
        return self:redraw()
    end

    function Page:submit()
        local four = {}
        for _i, w in ipairs(self.words) do if self.chosen[w] then four[#four + 1] = w end end
        local k = select(2, G().state(self.plugin))
        if k.over then self.note = _("The game is over. New game starts another.") return self:redraw() end
        if #four ~= 4 then self.note = _("Choose four words first.") return self:redraw() end
        local out, why = G().play(self.plugin, four)
        if not out then
            self.note = why == "again" and _("You've tried those four already.") or ""
            return self:redraw()
        end
        if out.right then
            self.chosen = {}
            self.note = T(_("Yes: %1."), k.groups[out.right].title)
        else
            self.note = out.close and _("Not a group. Three of those go together: one away.") or _("Not a group.")
        end
        if k.over then self.note = Screen_.overText(k) end
        self:build()
        self:redraw(k.over or out.right ~= nil)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    function Page:button(id)
        local k = select(2, G().state(self.plugin))
        if id == "submit" then return self:submit() end
        if id == "shuffle" then
            if not k.over then
                self.shuffles = (self.shuffles or 0) + 1
                G().shuffle(k, require("gzreader_puzzles").rng("groups shuffle:" .. os.time() .. ":" .. self.shuffles))
                self:build()
            end
            return self:redraw()
        end
        if id == "clear" then self.chosen = {} return self:redraw() end
        if id == "rules" then
            UIManager:show(require("ui/widget/textviewer"):new{ title = _("Groups of Four: the rules"), text = Screen_.rules(), justified = false })
            return true
        end
        G().deal(self.plugin)
        self.chosen, self.note, self.focus = {}, _("Sixteen new words."), { zone = "words", i = 1, b = 1 }
        self:build()
        return self:redraw(true)
    end

    function Page:onGrTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onGrClose() end
        for i, word in ipairs(self.words) do
            local t = self.L.cells[i]
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return self:toggle(word) end
        end
        for id, t in pairs(self.L.buttons) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return self:button(id) end
        end
        return true
    end

    function Page:onGrMove(side)
        local f = self.focus
        local n = #self.words
        if f.zone == "words" and n > 0 then
            local i = f.i
            if side == "e" then i = i < n and i + 1 or 1
            elseif side == "w" then i = i > 1 and i - 1 or n
            elseif side == "n" then i = i - 4 >= 1 and i - 4 or i
            elseif side == "s" then
                if i + 4 <= n then i = i + 4 else f.zone = "buttons" end
            end
            f.i = i
        else
            local b = #Screen_.BUTTONS
            if side == "e" then f.b = f.b < b and f.b + 1 or 1
            elseif side == "w" then f.b = f.b > 1 and f.b - 1 or b
            elseif side == "n" and n > 0 then f.zone = "words" end
        end
        return self:redraw()
    end

    function Page:onGrPress()
        if self.focus.zone == "words" and self.words[self.focus.i] then return self:toggle(self.words[self.focus.i]) end
        return self:button(Screen_.BUTTONS[self.focus.b])
    end

    function Page:onGrHome() return require("gzreader_tabs").goHome(self) end

    function Page:onGrClose()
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

--- Open Groups of Four. opts.on_close: called when it closes (the game board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close }
    Screen_.instance = self
    UIManager:show(self, "full")
    require("gzreader_log").info("game board: groups of four opened")
    return self
end

return Screen_
