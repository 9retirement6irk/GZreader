--[[--
The Hangman board: the game board's Hangman (gzreader_hangman.lua), drawn.

The gallows on the left, with a part of the figure for every wrong letter
(head, body, two arms, two legs: six and the game is lost). Beside it, what
the word is about (on your own: its theme) and the wrong letters so far.
Under them the word, a dash for each letter still hidden. Then the
alphabet: a letter guessed and in the word is black, one that wasn't is
crossed out. Along the foot: Rules, New game.

- Touch: tap a letter to guess it. The X closes.
- Keys: on a Kindle with a keyboard, press the letter. The 5-way moves over
  the alphabet, Press guesses; Down from the last row goes to the buttons,
  Up back. Back closes.

On a colour screen a letter in the word is green and a wrong one red
(gzreader_gamecolour.lua); black and the cross say the same without colour.

With people on the device hub (opts.room: gzreader_hangmanroom.lua) one
chooses the word and the others guess it in turns: whoever started the
game is asked for the word (typed, or one picked for them), and sees it
filled in as the others guess. Leave takes the place of New game.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil, COLUMNS = 7 }
local function H() return require("gzreader_hangman") end
local function Room() return require("gzreader_hangmanroom") end
local function HG() return require("gzreader_hubgames") end

function Screen_.rules(room)
    return table.concat({
        room and _("Hangman with people on your hub: whoever starts the game chooses a word (or a few words), and the others guess it a letter at a time, taking turns.")
            or _("Hangman: a word is hidden, a dash for each of its letters. Guess it a letter at a time. On your own the word comes from the game board's themes, and the theme is your hint."),
        _("A LETTER IN THE WORD is shown everywhere it stands."),
        _("A LETTER THAT ISN'T adds a part to the figure on the gallows: the head, the body, two arms, two legs. Six wrong letters and the game is lost."),
        room and _("WHO WINS. The guesser whose letter finishes the word. If the figure is finished first, whoever chose the word wins. The guessers share the one gallows.")
            or _("YOU WIN when every letter is shown before the figure is finished."),
        room and _("No other Kindle has the word: the hub keeps it, and says where each guessed letter stands. It's shown to everyone when the game is over.") or nil,
    }, "\n\n")
end

--- A guess in words (`what`: Hangman.apply's result), on your own.
function Screen_.guessText(what, g)
    if what.hit then
        return #what.places == 1 and T(_("%1: yes, one."), what.letter) or T(_("%1: yes, %2 of them."), what.letter, #what.places)
    end
    local left = H().allowed(g) - g.misses
    if left <= 0 then return T(_("%1: not in the word."), what.letter) end
    return T(_("%1: not in the word."), what.letter) .. " " .. (left == 1 and _("One wrong letter left.") or T(_("%1 wrong letters left."), left))
end

function Screen_.overText(k)
    if k.g.won then return T(_("You got it: %1. You win!"), k.word) end
    return T(_("Six wrong letters. The word was %1."), k.word)
end

--- The word's rows: it's broken between words when it's longer than `max` squares.
--- Returns { { from, to }, … } (places in the word) and the longest row.
function Screen_.rows(show, max)
    local rows, from, longest = {}, 1, 0
    local n = #show
    while from <= n do
        local to = math.min(n, from + max - 1)
        if to < n then
            -- (back to the last gap in the row, when there is one)
            local cut
            for i = to + 1, from + 1, -1 do if show:sub(i, i) == " " then cut = i; break end end
            if cut then to = cut - 1 end
        end
        rows[#rows + 1] = { from, to }
        longest = math.max(longest, to - from + 1)
        from = to + 1
        if show:sub(from, from) == " " then from = from + 1 end
    end
    return rows, longest
end

--- Where everything is on a screen of w × h.
function Screen_.layout(w, h, px, keys)
    local margin, gap = px(12), px(8)
    local banner_h = px(40)
    local hint_h = keys and px(18) or 0
    local button_h = px(42)
    local L = { margin = margin, gap = gap, banner_h = banner_h, button_h = button_h }
    L.buttons_y = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local y = banner_h + gap
    local room = L.buttons_y - gap - y
    -- the alphabet: four rows of seven, at the foot of the room
    local cols = Screen_.COLUMNS
    local key = math.floor(math.min((w - margin * 2) / cols, room * 0.36 / 4))
    L.keys = { x = math.floor((w - key * cols) / 2), y = L.buttons_y - gap - key * 4, c = key }
    -- the gallows and what's said beside it, then the word
    local gal = math.floor(math.min(w * 0.44, room * 0.4))
    L.gallows = { x = margin, y = y, w = gal, h = gal }
    L.side = { x = margin + gal + gap * 2, y = y, w = w - margin * 2 - gal - gap * 2, h = gal }
    local wy = y + gal + gap
    L.word = { x = margin, y = wy, w = w - margin * 2, h = L.keys.y - gap - wy }
    L.fits = key >= px(26) and L.word.h >= px(30)
    return L
end

function Screen_.buttons(L, w, ids)
    local out = {}
    local n = #ids
    local bw = math.floor((w - L.margin * 2 - L.gap * (n - 1)) / n)
    for i, id in ipairs(ids) do out[id] = { x = L.margin + (i - 1) * (bw + L.gap), y = L.buttons_y, w = bw, h = L.button_h } end
    return out
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A straight stroke from (x1, y1) to (x2, y2), `t` thick.
local function stroke(bb, x1, y1, x2, y2, t, colour)
    local steps = math.max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
    local half = math.floor(t / 2)
    for k = 0, steps do
        bb:paintRect(math.floor(x1 + (x2 - x1) * k / steps) - half, math.floor(y1 + (y2 - y1) * k / steps) - half, t, t, colour)
    end
end

--- The gallows in the box w × h at x, y, with `misses` parts of the figure (0 to 6).
function Screen_.drawGallows(bb, x, y, w, h, misses)
    local GC = require("gzreader_gamecolour")
    local t = math.max(3, math.floor(w / 28))
    local base_y = y + h - t
    local post_x = x + math.floor(w * 0.22)
    local beam_y = y + math.floor(h * 0.06)
    local rope_x = x + math.floor(w * 0.66)
    bb:paintRect(x + math.floor(w * 0.04), base_y, math.floor(w * 0.6), t, black)                       -- the ground
    bb:paintRect(post_x, beam_y, t, base_y - beam_y, black)                                            -- the post
    bb:paintRect(post_x, beam_y, rope_x - post_x + t, t, black)                                        -- the beam
    stroke(bb, post_x, beam_y + math.floor(h * 0.16), post_x + math.floor(w * 0.14), beam_y, t, black) -- the brace
    local thin = math.max(2, math.floor(t / 2))
    local head_r = math.floor(h * 0.085)
    local rope_end = beam_y + math.floor(h * 0.12)
    bb:paintRect(rope_x, beam_y, thin, rope_end - beam_y, black)                                       -- the rope
    local cx = rope_x + math.floor(thin / 2)
    local head_cy = rope_end + head_r
    local neck = head_cy + head_r
    local hip = neck + math.floor(h * 0.26)
    local arm_y = neck + math.floor(h * 0.07)
    local reach = math.floor(w * 0.13)
    if misses >= 1 then GC.disc(bb, cx, head_cy, head_r, black, math.max(2, math.floor(t * 0.8))) end
    if misses >= 2 then bb:paintRect(cx - math.floor(t / 2), neck, t, hip - neck, black) end
    if misses >= 3 then stroke(bb, cx, arm_y, cx - reach, arm_y + math.floor(h * 0.12), t, black) end
    if misses >= 4 then stroke(bb, cx, arm_y, cx + reach, arm_y + math.floor(h * 0.12), t, black) end
    if misses >= 5 then stroke(bb, cx, hip, cx - reach, hip + math.floor(h * 0.17), t, black) end
    if misses >= 6 then stroke(bb, cx, hip, cx + reach, hip + math.floor(h * 0.17), t, black) end
end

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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "hangman" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.cur, self.zone, self.focus = 1, "letters", 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                HmClose = { { g.Back } },
                HmHome = { { "Home" } },
                HmUp = { { "Up" }, event = "HmMove", args = "n" },
                HmDown = { { "Down" }, event = "HmMove", args = "s" },
                HmLeft = { { "Left" }, event = "HmMove", args = "w" },
                HmRight = { { "Right" }, event = "HmMove", args = "e" },
                HmPress = { { "Press" } },
            }
            -- (a Kindle with a keyboard: the letter itself)
            if Device:hasKeyboard() then
                for i = 1, 26 do
                    local l = string.char(64 + i)
                    self.key_events["HmLetter" .. l] = { { l }, event = "HmLetter", args = l }
                end
            end
        end
        if self.touch then
            self.ges_events = { HmTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        local v = self:view()
        self.lines = {}
        if not self.room then
            if v.over then self.lines = { Screen_.overText(select(2, H().state(self.plugin))) }
            elseif #v.g.tried == 0 then
                self.lines = { self.touch and _("Tap a letter to guess it.") or _("Choose a letter and press, to guess it.") }
            end
        end
        self:build()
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

    --- The game as it's drawn: { g (nil: no word yet), word (when it may be shown whole), hint, status, can (may you guess), over }.
    function Page:view()
        if self.room then
            local room = self.room
            local labels = Room().labels(room)
            return { g = room.g, word = Room().word(room), status = labels.status, banner = labels.banner,
                can = Room().myTurn(room), over = Room().over(room), chooser = Room().chooser(room) }
        end
        local m, k = H().state(self.plugin)
        return { g = k.g, word = k.g.over and k.word or nil, hint = k.hint, can = not k.g.over, over = k.g.over,
            banner = T(_("Game %1 · won %2"), m.played or 1, m.wins or 0) }
    end

    function Page:build()
        local ids = { "rules" }
        if self.room and Room().chooser(self.room) and not self.room.g and not Room().over(self.room) then ids[#ids + 1] = "word" end
        ids[#ids + 1] = "new"
        self.ids = ids
        self.buttons = Screen_.buttons(self.L, self.dimen.w, ids)
        self.can = self:view().can
        if not self.can then self.zone = "buttons" end
        if self.focus > #ids then self.focus = #ids end
        if self.focus < 1 then self.focus = 1 end
    end

    function Page:buttonLabel(id)
        if id == "rules" then return _("Rules") end
        if id == "word" then return _("Choose the word") end
        return self.room and _("Leave") or _("New game")
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local GC = require("gzreader_gamecolour")
        local v = self:view()
        local g = v.g
        local L = self.L
        local W, Ht = self.dimen.w, self.dimen.h
        local thin = math.max(1, S(1))
        bb:paintRect(x, y, W, Ht, white)
        -- the banner and the X
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("HANGMAN"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(v.banner or "", Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
        sub:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - sub:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            self.close = { x = W - L.margin - d, y = math.floor((L.banner_h - d) / 2), d = d }
            local cx, cy, r = x + self.close.x + math.floor(d / 2), y + self.close.y + math.floor(d / 2), math.floor(d / 2)
            GC.disc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
        end
        -- the gallows, and beside it what's said
        local gl = L.gallows
        Screen_.drawGallows(bb, x + gl.x, y + gl.y, gl.w, gl.h, g and H().stage(g) or 0)
        local said = {}
        if v.hint then said[#said + 1] = T(_("The theme: %1"), v.hint) end
        if v.status then said[#said + 1] = v.status end
        if g then
            local wrong = H().wrong(g)
            said[#said + 1] = #wrong == 0 and T(_("No wrong letters yet (%1 allowed)."), H().allowed(g) - 1)
                or T(_("Wrong (%1 of %2): %3"), #wrong, H().allowed(g), (wrong:gsub(".", "%0 ")))
        end
        if self.note and self.note ~= "" then said[#said + 1] = self.note end
        for _i, line in ipairs(self.lines) do if line ~= "" then said[#said + 1] = line end end
        if #said > 0 then
            local box = TextBoxWidget:new{ text = table.concat(said, "\n\n"), face = Font:getFace("smallinfofont", 13), width = L.side.w, height = L.side.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.side.x, y + L.side.y)
        end
        -- the word: a square for each letter, a dash under the hidden ones
        if g then
            local show = v.word or g.show
            local rows, longest = Screen_.rows(g.show, 13)
            local c = math.floor(math.min(L.word.w / longest, L.word.h / #rows, S(64)))
            local face = Font:getFace("smallinfofontbold", sizeFor(c * 0.62))
            local oy = L.word.y + math.floor((L.word.h - c * #rows) / 2)
            for r, row in ipairs(rows) do
                local n = row[2] - row[1] + 1
                local ox = L.word.x + math.floor((L.word.w - c * n) / 2)
                for i = row[1], row[2] do
                    local ch = show:sub(i, i)
                    local cx, cy = x + ox + (i - row[1]) * c, y + oy + (r - 1) * c
                    if g.show:sub(i, i) ~= " " then
                        local found = g.show:sub(i, i) ~= "_"
                        bb:paintRect(cx + math.floor(c * 0.12), cy + c - math.max(3, S(3)) - S(2), c - math.floor(c * 0.24), math.max(3, S(3)), black)
                        if ch ~= "_" then
                            -- (a letter nobody guessed, shown at the end: grey)
                            local l = self:text(ch, face, c, (not found) and shade(0.5) or nil)
                            l:paintTo(bb, cx + math.floor((c - l:getSize().w) / 2), cy + math.floor((c - S(6) - l:getSize().h) / 2))
                        end
                    end
                end
            end
        end
        -- the alphabet
        local kb = L.keys
        local key_face = Font:getFace("smallinfofontbold", sizeFor(kb.c * 0.5))
        local on = self.keys and self.zone == "letters" and self.can and self.cur or nil
        for i = 1, 26 do
            local l = string.char(64 + i)
            local kx, ky = x + kb.x + ((i - 1) % Screen_.COLUMNS) * kb.c, y + kb.y + math.floor((i - 1) / Screen_.COLUMNS) * kb.c
            local pad = math.max(2, S(3))
            local bx, by, bs = kx + pad, ky + pad, kb.c - pad * 2
            local tried = g and H().wasTried(g, l)
            local hit = tried and g.show:find(l, 1, true) ~= nil
            if hit then
                bb:paintRoundedRect(bx, by, bs, bs, black, S(6))
                GC.rounded(bb, bx, by, bs, bs, GC.GREEN, nil, S(6))
            else
                bb:paintRoundedRect(bx, by, bs, bs, tried and shade(0.12) or white, S(6))
                if tried then GC.rounded(bb, bx, by, bs, bs, "#ffc9c9", nil, S(6)) end
                bb:paintBorder(bx, by, bs, bs, thin, tried and shade(0.5) or black, S(6))
            end
            local t = self:text(l, key_face, bs, hit and white or (tried and shade(0.5) or nil))
            t:paintTo(bb, bx + math.floor((bs - t:getSize().w) / 2), by + math.floor((bs - t:getSize().h) / 2))
            if tried and not hit then stroke(bb, bx + pad, by + bs - pad, bx + bs - pad, by + pad, math.max(2, S(2)), shade(0.4)) end
            if on == i then bb:paintBorder(kx, ky, kb.c, kb.c, math.max(3, S(3)), black, S(8)) end
        end
        -- the buttons
        local focus = self.keys and self.zone == "buttons" and self.ids[self.focus] or nil
        for _i, id in ipairs(self.ids) do
            local t = self.buttons[id]
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if focus == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(self:buttonLabel(id), Font:getFace("smallinfofontbold", 14), t.w - S(12), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(Device:hasKeyboard() and _("A letter's key: guess it · 5-way and Press too · Back: close")
                or _("5-way: a letter · Press: guess · Down: the buttons · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    function Page:fetch()
        if not self.room then return end
        Room().fetch(self.plugin, self.room, function(data) if data then self:news(data) end end)
    end

    --- The hub's news for the game: the word chosen, the guesses, who joined, the end.
    function Page:news(data)
        if not self.room or self.closed then return end
        local lines, loud = Room().take(self.plugin, self.room, data)
        if #lines > 0 then
            self.note = ""
            -- (the newest: what the game says now is in its status line)
            self.lines = Room().over(self.room) and {} or { lines[#lines] }
        end
        self:build()
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (whoever started it, with no word yet: asked for it once the board is up)
        if Room().chooser(self.room) and not self.room.g and not Room().over(self.room) and not self.asked_word then
            self.asked_word = true
            self:askWord()
        end
        -- (the end: Play again, or another game with the same people: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "hangman", Room().over(self.room), data)
    end

    --- Guess a letter (on your own: answered here; in a room: by the hub).
    function Page:guess(letter)
        if self.room then
            self.note = T(_("Guessing %1…"), letter)
            self:redraw()
            Room().guess(self.plugin, self.room, letter, function(note)
                if self.closed then return end
                if note then self.note = note end
                self:fetch()
                self:redraw()
            end)
            return true
        end
        local out, why = H().play(self.plugin, letter)
        local k = select(2, H().state(self.plugin))
        if not out then
            if why == "over" then self.note = _("The game is over. New game starts another.")
            elseif why == "again" then self.note = T(_("%1 has been guessed already."), letter)
            else self.note = "" end
            return self:redraw()
        end
        self.note = ""
        self.lines = k.g.over and { Screen_.overText(k) } or { Screen_.guessText(out, k.g) }
        self:build()
        self:redraw(k.g.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    --- The word, asked of whoever started the game: typed, or one picked for them.
    function Page:askWord()
        if not self.room or self.closed then return true end
        local InputDialog = require("ui/widget/inputdialog")
        local input
        local function send(text)
            Room().setWord(self.plugin, self.room, text, function(note)
                if self.closed then return end
                if note == "" then
                    UIManager:close(input)
                    self.note = ""
                    self.lines = { _("Your word is with the hub. The others can guess now.") }
                    self:fetch()
                elseif note then
                    UIManager:show(require("ui/widget/infomessage"):new{ text = note, timeout = 3 })
                end
                self:build()
                self:redraw()
            end)
        end
        input = InputDialog:new{
            title = _("Choose the word"),
            description = T(_("A word, or a few words, for the others to guess: the letters A to Z, %1 to %2 characters. Your hub keeps it; no other Kindle has it until the game is over."), H().MIN, H().MAX),
            input = "",
            input_hint = _("The word"),
            buttons = { {
                { text = _("Later"), id = "close", callback = function() UIManager:close(input) end },
                { text = _("Pick one for me"), callback = function()
                    send((H().pick(require("gzreader_puzzles").rng("hangman room:" .. self.room.id .. ":" .. os.time()))))
                end },
                { text = _("Use it"), is_enter_default = true, callback = function() send(input:getInputText()) end },
            } },
        }
        UIManager:show(input)
        input:onShowKeyboard()
        return true
    end

    --- Leave a game with people: keep it for later, or (its chooser, or a lone guesser) give up.
    function Page:leave()
        if Room().over(self.room) or #self.room.players < 2 or not Room().mayResign(self.room) then return self:onHmClose() end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onHmClose() end } },
            { { text = Room().chooser(self.room) and _("End the game (the word is shown)") or _("Give up"), callback = function()
                UIManager:close(dialog)
                Room().resign(self.plugin, self.room, function(note)
                    if self.closed then return end
                    if note and note ~= "" then self.note = note; return self:redraw() end
                    self:fetch()
                end)
            end } },
            { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
        } }
        UIManager:show(dialog)
        return true
    end

    function Page:newGame(asked)
        if self.room then
            -- (a finished game with people: Play again, or another game with them)
            if self.again then return require("gzreader_gameagain").ask(self) end
            return self:leave()
        end
        if not asked then
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "hangman", self, function() self:newGame(true) end)
            return true
        end
        H().deal(self.plugin)
        self.note, self.focus, self.zone, self.cur = "", 1, "letters", 1
        self.lines = { _("A new word.") }
        self:build()
        return self:redraw(true)
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Hangman: the rules"), text = Screen_.rules(self.room ~= nil), justified = false })
        return true
    end

    function Page:run(it)
        if not it then return true end
        if it.letter then return self:guess(it.letter) end
        if it.button == "rules" then return self:rules() end
        if it.button == "word" then return self:askWord() end
        if it.button == "new" then return self:newGame() end
        return true
    end

    --- What's at a point: "close", { letter }, { button } or nil.
    function Page:at_(px, py)
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        local kb = self.L.keys
        if px >= kb.x and px < kb.x + kb.c * Screen_.COLUMNS and py >= kb.y and py < kb.y + kb.c * 4 then
            local i = math.floor((py - kb.y) / kb.c) * Screen_.COLUMNS + math.floor((px - kb.x) / kb.c) + 1
            if i >= 1 and i <= 26 then return { letter = string.char(64 + i) } end
            return nil
        end
        for id, t in pairs(self.buttons) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return { button = id } end
        end
    end

    function Page:onHmTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onHmClose() end
        return self:run(what)
    end

    function Page:onHmLetter(letter)
        if not self.can then return true end
        return self:guess(letter)
    end

    function Page:onHmMove(side)
        local cols = Screen_.COLUMNS
        if self.zone == "letters" and self.can then
            local i = self.cur
            if side == "e" then i = i < 26 and i + 1 or 1
            elseif side == "w" then i = i > 1 and i - 1 or 26
            elseif side == "n" then i = i - cols >= 1 and i - cols or i
            elseif side == "s" then
                if i + cols <= 26 then i = i + cols else self.zone = "buttons" end
            end
            self.cur = i
        else
            local n = #self.ids
            if side == "e" then self.focus = self.focus < n and self.focus + 1 or 1
            elseif side == "w" then self.focus = self.focus > 1 and self.focus - 1 or n
            elseif side == "n" and self.can then self.zone = "letters" end
        end
        return self:redraw()
    end

    function Page:onHmPress()
        if self.zone == "letters" and self.can then return self:run({ letter = string.char(64 + self.cur) }) end
        return self:run({ button = self.ids[self.focus] })
    end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onHmHome() return require("gzreader_tabs").goHome(self) end

    function Page:onHmClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        if self.watcher then self.watcher:stop() end
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        pcall(function() self.plugin:save() end)
        if self.on_close then pcall(self.on_close) end
    end

    return Page
end

--- Open the Hangman board. opts.on_close: called when it closes (the game board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local room = opts and opts.room
    if room then Room().reset(room) end -- (the game played again from its first event)
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, room = room }
    Screen_.instance = self
    UIManager:show(self, "full")
    if room then
        self.watcher = HG().watch(plugin, room.id, 0, function(data) self:news(data) end)
        if require("gzreader_async").sync then self.watcher:tick(0) end
        -- (whoever started it, with no word at the hub yet: asked for it straight away; a game with nothing
        -- on its list yet has no news to wait for)
        if Room().chooser(room) and not room.my_keep and not Room().over(room) and not self.asked_word then
            self.asked_word = true
            UIManager:nextTick(function() if not self.closed and not room.g then self:askWord() end end)
        end
    end
    require("gzreader_log").info("game board: hangman opened", room and ("(game " .. room.id .. ")") or "")
    return self
end

return Screen_
