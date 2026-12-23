--[[--
The Five Letters board: the game board's Five Letters (gzreader_wordguess.lua), drawn.

Six rows of five squares; under them what the game says, then a keyboard
of letters with Delete and Enter, and Rules and New game along the foot.

A letter's mark, on a grey screen and in colour:
- in the word, in its place: a black square, the letter white (green);
- in the word, somewhere else: a grey square with a ring in its corner (gold);
- not in the word: the letter struck through, pale.
The keyboard's letters take the best mark each has had.

- Touch: tap letters, Enter to guess, Delete to take one back. The X closes.
- Keys: on a Kindle with a keyboard, type the letters; Del takes one back
  and Enter (or Press on ENTER) guesses. The 5-way moves over the on-screen
  keys and the buttons. Back closes.

With someone on the device hub (opts.room: gzreader_wordguessroom.lua) the
board is a game of two: first you type a word for the other to guess (Enter
gives it to the hub, which keeps it from everyone), then you guess theirs as
on your own, the hub marking each guess. Beside your rows, small, how the
other's guesses at your word were marked. Leave takes the place of New game
(keep it for later, or give up); at the end it asks to play again
(gzreader_gameagain.lua). The game's news comes from the hub while the board
is open.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil, ROWS = { "QWERTYUIOP", "ASDFGHJKL", "<ZXCVBNM>" } } -- ("<" Delete, ">" Enter)
local function G() return require("gzreader_wordguess") end
local function Room() return require("gzreader_wordguessroom") end
local function HG() return require("gzreader_hubgames") end

function Screen_.rules()
    return table.concat({
        _("Five Letters: a five-letter word is hidden. Guess it in six tries. Each guess must be a word."),
        _("After a guess every letter is marked. A BLACK square (green on a colour screen): the letter is in the word and in its place. A GREY square with a ring in its corner (gold): it's in the word, somewhere else. STRUCK THROUGH: it isn't in the word."),
        _("A letter that's in the word once is marked once: a second one of it in your guess is struck through."),
        _("The keyboard shows what's known of each letter. Guess the word within six tries to win."),
        _("Six tries is Normal. Easy gives eight, Hard four: Difficulty… in the game's menu on the board."),
    }, "\n\n")
end

--- The rules of a game with someone on the hub.
function Screen_.roomRules()
    return table.concat({
        _("Five Letters with someone on your hub: each of you chooses a five-letter word for the other to guess. Your hub keeps the words: nobody's Kindle has the other's until the game is over."),
        _("Then guess the other's word in six tries, in your own time: there are no turns. Each guess must be a word, and the hub marks it as on your own: a BLACK square (green on a colour screen) is in the word and in its place, a GREY square with a ring (gold) is in the word somewhere else, STRUCK THROUGH isn't in the word."),
        _("Beside your guesses you see how the other's guesses at your word were marked."),
        _("When both have finished, whoever took fewer guesses wins. The same number, or neither getting it, is a draw."),
        _("The word you choose must be one the other can guess: an everyday word, or any word in Word Tiles' list when that's on this Kindle."),
    }, "\n\n")
end

function Screen_.whyText(why)
    if why == "short" then return _("Five letters make a guess.") end
    if why == "word" then return _("That isn't in the word list.") end
    if why == "over" then return _("The game is over. New game starts another.") end
    return ""
end

function Screen_.overText(k)
    if k.won then return #k.guesses == 1 and T(_("%1, first try! You win!"), k.answer) or T(_("%1, in %2 tries. You win!"), k.answer, #k.guesses) end
    local n = G().tries(k)
    if n ~= G().TRIES then return T(_("%1 tries. The word was %2."), n, k.answer) end
    return T(_("Six tries. The word was %1."), k.answer)
end

--- Where everything is on a screen of w × h: grid = { x, y, c } (six rows of five), keys = { [char] = { x, y, w, h } },
--- buttons = { rules, new }, note; with `them` (a game with someone), them = { x, y, c, w } (the other's guesses at
--- your word, small, to the right of your own; nil when there's no room for it).
function Screen_.layout(w, h, px, keys, rows, them)
    rows = rows or 6 -- (the guesses the game gives: more on Easy, fewer on Hard)
    local margin, gap = px(12), px(6)
    local banner_h, button_h, note_h = px(40), px(42), px(46)
    local hint_h = keys and px(18) or 0
    local L = { margin = margin, gap = gap, banner_h = banner_h }
    local by = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local bw = math.floor((w - margin * 2 - gap) / 2)
    L.buttons = { rules = { x = margin, y = by, w = bw, h = button_h }, new = { x = margin + bw + gap, y = by, w = bw, h = button_h } }
    local room = by - gap - banner_h - gap
    -- the keyboard: three rows, ten keys wide
    local kw = math.floor((w - margin * 2) / 10)
    local kh = math.floor(math.min(kw * 1.25, room * 0.3 / 3))
    local ky = by - gap * 2 - kh * 3
    L.keys = {}
    for r, row in ipairs(Screen_.ROWS) do
        -- (Delete and Enter are half as wide again as a letter)
        local total = 0
        for i = 1, #row do total = total + ((row:sub(i, i) == "<" or row:sub(i, i) == ">") and math.floor(kw * 1.5) or kw) end
        local at = math.floor((w - total) / 2)
        for i = 1, #row do
            local ch = row:sub(i, i)
            local this = (ch == "<" or ch == ">") and math.floor(kw * 1.5) or kw
            L.keys[ch] = { x = at, y = ky + (r - 1) * kh, w = this, h = kh, row = r, col = i }
            at = at + this
        end
    end
    L.key_w, L.key_h = kw, kh
    local grid_room = ky - gap - note_h - banner_h - gap
    local c = math.floor(math.min((w - margin * 2) / 5, grid_room / rows, px(96)))
    L.grid = { x = math.floor((w - c * 5) / 2), y = banner_h + gap + math.floor((grid_room - c * rows) / 2), c = c, rows = rows }
    L.note = { x = margin, y = L.grid.y + c * rows + gap, w = w - margin * 2, h = ky - gap - (L.grid.y + c * rows + gap) }
    L.fits = c >= px(30) and kh >= px(22)
    if them then
        local tx = L.grid.x + c * 5 + gap * 2
        local tc = math.floor(math.min((w - margin - tx) / 5, c * 0.42))
        if tc >= px(9) then L.them = { x = tx, y = L.grid.y, c = tc, w = tc * 5 } end
    end
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A square of side s at x, y with a letter and its mark ("g", "y", ".", or nil: not judged yet). `text(str, px, colour)` makes the letter.
function Screen_.drawLetter(bb, x, y, s, letter, mark, text, heavy)
    local GC = require("gzreader_gamecolour")
    local pad = math.max(2, math.floor(s * 0.06))
    local bx, by, bs = x + pad, y + pad, s - pad * 2
    local r = math.max(2, math.floor(bs / 8))
    local colour = nil
    if mark == "g" then
        bb:paintRoundedRect(bx, by, bs, bs, black, r)
        GC.rounded(bb, bx, by, bs, bs, GC.GREEN, nil, r)
        colour = white
    elseif mark == "y" then
        bb:paintRoundedRect(bx, by, bs, bs, shade(0.3), r)
        GC.rounded(bb, bx, by, bs, bs, GC.GOLD, nil, r)
        bb:paintBorder(bx, by, bs, bs, math.max(1, math.floor(bs / 24)), black, r)
        local d = math.max(3, math.floor(bs * 0.11))
        GC.disc(bb, bx + bs - d * 2, by + d * 2, d, black, math.max(1, math.floor(d / 2)))
    else
        bb:paintRoundedRect(bx, by, bs, bs, white, r)
        bb:paintBorder(bx, by, bs, bs, heavy and math.max(2, math.floor(bs / 16)) or 1, mark == "." and shade(0.55) or (letter and black or shade(0.45)), r)
        if mark == "." then colour = shade(0.55) end
    end
    if letter then
        local t = text(letter, bs * 0.6, colour)
        t:paintTo(bb, bx + math.floor((bs - t:getSize().w) / 2), by + math.floor((bs - t:getSize().h) / 2))
        if mark == "." then
            local w2 = math.max(2, math.floor(bs / 20))
            for k = 0, bs - pad * 4 do bb:paintRect(bx + pad * 2 + k, by + bs - pad * 2 - k - w2, w2, w2, shade(0.55)) end
        end
    end
end

--- Guesses by their marks alone, small (the other's guesses at your word, in a game with someone): a square a
--- letter of side c (less `gap`), a row a guess: black in its place, grey with an edge elsewhere, an outline when
--- not in the word; green and gold on a colour screen.
function Screen_.drawMarks(bb, x, y, c, gap, rows)
    local GC = require("gzreader_gamecolour")
    for row, guess in ipairs(rows) do
        for col = 1, #guess.marks do
            local mk = guess.marks:sub(col, col)
            local sx, sy, sc = x + (col - 1) * c, y + (row - 1) * c, c - gap
            if mk == "g" then
                bb:paintRect(sx, sy, sc, sc, black)
                GC.rect(bb, sx, sy, sc, sc, GC.GREEN, nil)
            elseif mk == "y" then
                bb:paintRect(sx, sy, sc, sc, shade(0.3))
                GC.rect(bb, sx, sy, sc, sc, GC.GOLD, nil)
                bb:paintBorder(sx, sy, sc, sc, 1, black)
            else
                bb:paintBorder(sx, sy, sc, sc, 1, shade(0.55))
            end
        end
    end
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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "five letters" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.typed, self.focus = "", { zone = "keys", key = "Q" }
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                WgClose = { { g.Back } },
                WgHome = { { "Home" } },
                WgUp = { { "Up" }, event = "WgMove", args = "n" },
                WgDown = { { "Down" }, event = "WgMove", args = "s" },
                WgLeft = { { "Left" }, event = "WgMove", args = "w" },
                WgRight = { { "Right" }, event = "WgMove", args = "e" },
                WgPress = { { "Press" } },
            }
            if Device:hasKeyboard() then
                for i = 1, 26 do
                    local l = string.char(64 + i)
                    self.key_events["WgLetter" .. l] = { { l }, event = "WgKey", args = l }
                end
                self.key_events.WgDel = { { "Del" }, { "Backspace" }, event = "WgKey", args = "<" }
                self.key_events.WgEnter = { { "Enter" }, { "Return" }, event = "WgKey", args = ">" }
            end
        end
        if self.touch then
            self.ges_events = { WgTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.lines = {}
        if self.room then
            self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys, self.room.tries, true)
            self.note = ""
            return
        end
        local k = select(2, G().state(self.plugin))
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys, G().tries(k))
        self.note = k.over and Screen_.overText(k) or (#k.guesses == 0 and _("Type a five-letter word, then Enter.") or "")
    end

    --- What's drawn, from the game on your own or the game with someone: { rows = { { word, marks } }, tries, known
    --- (each letter's best mark), typing ("guess", "choose" or nil), over, sub (the top line), second (the second
    --- button), and in a game with someone: room, status, them, their_rows, their_done }.
    function Page:view()
        local Gm = G()
        if self.room then
            local v = Room().view(self.room)
            local labels = Room().labels(self.room)
            return { room = true, rows = v.rows, tries = v.tries, known = v.typing == "choose" and {} or v.known, over = v.over, typing = v.typing,
                sub = labels.banner, status = labels.status, second = self.again and _("New game") or _("Leave"),
                them = v.them, their_rows = v.their_rows, their_done = v.their_done }
        end
        local m, k = Gm.state(self.plugin)
        local rows = {}
        for i, guess in ipairs(k.guesses) do rows[i] = { word = guess, marks = Gm.marks(k.answer, guess) } end
        -- (a lent game says what it is: today's word, a challenge: gzreader_gameslot.lua)
        local run = m.label or (tonumber(m.run) or 0) > 1 and T(_("Game %1 · won %2 · %3 in a row"), m.played or 1, m.wins or 0, m.run) or T(_("Game %1 · won %2"), m.played or 1, m.wins or 0)
        return { rows = rows, tries = Gm.tries(k), known = Gm.letters(k), over = k.over == true, typing = not k.over and "guess" or nil, sub = run, second = _("New game") }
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
        local v = self:view()
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        bb:paintRect(x, y, W, H, white)
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("FIVE LETTERS"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local sub = self:text(v.sub, Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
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
        local function letter(str, px, colour) return self:text(str, Font:getFace("smallinfofontbold", sizeFor(px)), nil, colour) end
        -- the six rows
        local g = L.grid
        for row = 1, v.tries do
            local guess = v.rows[row]
            local marks = guess and guess.marks or nil
            local typing = (not guess) and row == #v.rows + 1 and v.typing ~= nil
            for col = 1, Gm.LENGTH do
                local ch = guess and guess.word:sub(col, col) or (typing and self.typed:sub(col, col)) or ""
                Screen_.drawLetter(bb, x + g.x + (col - 1) * g.c, y + g.y + (row - 1) * g.c, g.c, ch ~= "" and ch or nil, marks and marks:sub(col, col) or nil,
                    letter, typing and col == #self.typed + 1)
            end
        end
        -- a game with someone: how their guesses at your word were marked, small, beside your own
        local tm = v.room and L.them
        if tm and v.them and #v.their_rows > 0 then
            local name = self:text(v.them, Font:getFace("smallinfofont", 11), tm.w)
            name:paintTo(bb, x + tm.x, y + tm.y)
            Screen_.drawMarks(bb, x + tm.x, y + tm.y + name:getSize().h + S(3), tm.c, math.max(1, S(1)), v.their_rows)
        end
        -- what the game says: a line of your own doing first (a word refused), else how it stands, then the news
        local said = self.note and self.note ~= "" and self.note or v.status or ""
        -- (not once it's over: how it ended is the whole of it)
        if v.room and not v.over and #self.lines > 0 and (self.note == nil or self.note == "") then said = said .. "\n" .. self.lines[#self.lines] end
        if said ~= "" then
            local box = TextBoxWidget:new{ text = said, face = Font:getFace("smallinfofont", 13), width = L.note.w, height = L.note.h, alignment = "center",
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.note.x, y + L.note.y)
        end
        -- the keyboard: each letter with the best mark it's had
        local known = v.known
        local on = self.keys and self.focus.zone == "keys" and self.focus.key or nil
        for ch, t in pairs(L.keys) do
            if ch == "<" or ch == ">" then
                local pad = math.max(2, S(2))
                bb:paintRoundedRect(x + t.x + pad, y + t.y + pad, t.w - pad * 2, t.h - pad * 2, black, S(5))
                -- (the whole word, in letters small enough for the key: ENTER was cut short on a wide screen)
                local label, size, room_w = ch == "<" and _("DEL") or _("ENTER"), sizeFor(t.h * 0.3), math.floor((t.w - pad * 2) * 0.8)
                local l = self:text(label, Font:getFace("smallinfofontbold", size), nil, white)
                while l:getSize().w > room_w and size > 6 do
                    size = size - 1
                    l = self:text(label, Font:getFace("smallinfofontbold", size), nil, white)
                end
                l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
            else
                local s = math.min(t.w, t.h)
                Screen_.drawLetter(bb, x + t.x + math.floor((t.w - s) / 2), y + t.y + math.floor((t.h - s) / 2), s, ch, known[ch], letter)
            end
            if on == ch then bb:paintBorder(x + t.x, y + t.y, t.w, t.h, math.max(3, S(3)), black, S(6)) end
        end
        for id, t in pairs(L.buttons) do
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if self.keys and self.focus.zone == "buttons" and self.focus.button == id then
                bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6))
            end
            local l = self:text(id == "rules" and _("Rules") or v.second, Font:getFace("smallinfofontbold", 14), t.w - S(12), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(Device:hasKeyboard() and _("Type the letters · Del: back one · Enter: guess · Back: close")
                or _("5-way: a key · Press: type it · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    --- A key of the game's keyboard: a letter, "<" (Delete) or ">" (Enter).
    function Page:key(ch)
        local v = self:view()
        if not v.typing then
            -- (a game with someone says how it stands itself: who it waits for, or how it ended)
            self.note = v.room and "" or Screen_.whyText("over")
            return self:redraw()
        end
        if ch == "<" then
            self.typed = self.typed:sub(1, -2)
            self.note = ""
        elseif ch == ">" then
            return self:guess()
        elseif #self.typed < G().LENGTH then
            self.typed = self.typed .. ch
            self.note = ""
        end
        return self:redraw()
    end

    -- (the game's news straight away, not waiting for the watcher's next answer)
    function Page:fetch()
        if not self.room then return end
        Room().fetch(self.plugin, self.room, function(data) if data then self:news(data) end end)
    end

    --- The hub's news for the game: the other's word chosen, their guesses, yours marked, the end.
    function Page:news(data)
        if not self.room or self.closed then return end
        local lines, loud = Room().take(self.plugin, self.room, data)
        for _i, line in ipairs(lines) do self.lines[#self.lines + 1] = line end
        if #lines > 0 then self.note = "" end
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (the end: Play again, or another game with the same person: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "wordguess", Room().over(self.room), data)
    end

    --- Enter in a game with someone: your word for the other, or your guess at theirs, to the hub.
    function Page:send()
        local v = self:view()
        local function done(note)
            if self.closed then return end
            if note == "" then self.typed, self.note = "", "" elseif note then self.note = note end
            self:fetch()
            self:redraw()
        end
        if v.typing == "choose" then
            self.note = _("Giving your hub the word…")
            self:redraw()
            Room().setWord(self.plugin, self.room, self.typed, done)
        elseif v.typing == "guess" then
            self.note = _("Asking your hub…")
            self:redraw()
            Room().guess(self.plugin, self.room, self.typed, done)
        end
        return true
    end

    --- Leave a game with someone: keep it for later, or give up.
    function Page:leave()
        if not Room().mayResign(self.room) then return self:onWgClose() end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onWgClose() end } },
            { { text = _("Give up"), callback = function()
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

    function Page:guess()
        if self.room then return self:send() end
        local out, why = G().play(self.plugin, self.typed)
        if not out then
            self.note = Screen_.whyText(why)
            return self:redraw()
        end
        self.typed = ""
        local k = select(2, G().state(self.plugin))
        self.note = k.over and Screen_.overText(k) or ""
        self:redraw(k.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    function Page:newGame(asked)
        if self.room then
            -- (a finished game with someone: Play again, or another game with them)
            if self.again then return require("gzreader_gameagain").ask(self) end
            return self:leave()
        end
        -- (on a device joined to a hub: on your own again, or with someone on the hub? Not for a game lent to this
        -- screen, today's word or a challenge: gzreader_gameslot.lua says what New game means there)
        local lent = package.loaded["gzreader_gameslot"] and package.loaded["gzreader_gameslot"].active
        if not asked and not lent then
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "wordguess", self, function() self:newGame(true) end)
            return true
        end
        local k = select(2, G().deal(self.plugin))
        -- (another level since: more rows, or fewer)
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys, G().tries(k))
        self.typed, self.note = "", _("A new word.")
        return self:redraw(true)
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Five Letters: the rules"), text = self.room and Screen_.roomRules() or Screen_.rules(), justified = false })
        return true
    end

    function Page:button(id)
        if id == "rules" then return self:rules() end
        return self:newGame()
    end

    function Page:onWgTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return self:onWgClose() end
        for ch, t in pairs(self.L.keys) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return self:key(ch) end
        end
        for id, t in pairs(self.L.buttons) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return self:button(id) end
        end
        return true
    end

    function Page:onWgKey(ch) return self:key(ch) end

    function Page:onWgMove(side)
        local f = self.focus
        if f.zone == "keys" then
            local t = self.L.keys[f.key]
            local row, col = t.row, t.col
            if side == "e" then col = col < #Screen_.ROWS[row] and col + 1 or 1
            elseif side == "w" then col = col > 1 and col - 1 or #Screen_.ROWS[row]
            elseif side == "n" then row = math.max(1, row - 1)
            elseif side == "s" then
                if row == #Screen_.ROWS then f.zone, f.button = "buttons", "rules" else row = row + 1 end
            end
            col = math.min(col, #Screen_.ROWS[row])
            f.key = Screen_.ROWS[row]:sub(col, col)
        else
            if side == "e" or side == "w" then f.button = f.button == "rules" and "new" or "rules"
            elseif side == "n" then f.zone = "keys" end
        end
        return self:redraw()
    end

    function Page:onWgPress()
        if self.focus.zone == "keys" then return self:key(self.focus.key) end
        return self:button(self.focus.button)
    end

    function Page:onWgHome() return require("gzreader_tabs").goHome(self) end

    function Page:onWgClose()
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

--- Open Five Letters. opts.on_close: called when it closes (the game board draws itself again).
--- opts.room: a game with someone on the hub (gzreader_wordguessroom.lua).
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
    end
    require("gzreader_log").info("game board: five letters opened", room and ("(game " .. room.id .. ")") or "")
    return self
end

return Screen_
