--[[--
The Word Tiles table: the game board's Word Tiles (gzreader_wordtiles.lua),
drawn. Against the computer, or with people on the hub (opts.room:
gzreader_wordtilesroom.lua).

From the top: the banner (at its right, whose turn it is: YOUR TURN on a
white plate, anyone else's in an outline), the scores (the one whose turn
it is on a black plate, and the tiles left in the bag), the board of 15 × 15 with its bonus squares, what
just happened, your rack of seven, and the buttons: Play (with what it
would score), Clear (Shuffle when nothing's laid), Swap, Pass and More
(Rules, New game; Leave in a game on the hub).

- Touch: tap a tile on your rack, then a square: it's laid there (a blank
  tile asks which letter). Tap a tile you've laid to take it back. Tap two
  rack tiles one after the other to change their places. Swap: tap the
  tiles to swap, then Swap.
- Keys: the 5-way goes over the board, the rack (Down from the bottom row)
  and the buttons; Press picks a rack tile, lays it on a square or takes
  it back, or presses a button. Back closes.
- A word on the board: tap one of its tiles (keys: Press on it) to look it
  up in the dictionary (KOReader's lookup window, GZreader's dictionary);
  where two words cross, it asks which.

The tiles laid this turn have a heavy border; the last turn's tiles a
corner mark. On a colour screen the bonus squares and the tiles are in
colour (gzreader_gamecolour.lua); otherwise they're greys, and every bonus
square says what it is.
]]

local Blitbuffer = require("ffi/blitbuffer")
-- (a disc a row at a time: gzreader_gamecolour.lua)
local function fillDisc(...) return require("gzreader_gamecolour").disc(...) end
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function WT() return require("gzreader_wordtiles") end
local function Room() return require("gzreader_wordtilesroom") end
local function HG() return require("gzreader_hubgames") end

function Screen_.rules()
    local W = WT()
    return table.concat({
        _("Word Tiles is a crossword game with letter tiles, against the computer or people on your hub. Each player has a rack of seven tiles; the bag holds 100 (two of them blank tiles that can be any letter but score nothing)."),
        _("YOUR TURN. Lay tiles from your rack in one row or one column, joined to the tiles already on the board, so that every line of two or more tiles they make is a word. The first word covers the star in the middle."),
        T(_("SCORING. Each word made scores its letters' points. A 2L or 3L square counts its letter twice or three times; a 2W or 3W square counts the whole word twice or three times. A bonus square counts only on the turn a tile is laid on it. Laying all seven tiles in one turn scores %1 more."), W.ALL),
        T(_("INSTEAD, you may swap some of your tiles for new ones (while the bag has %1 or more), or pass. Either scores nothing."), W.RACK),
        _("THE END. When the bag is empty and someone lays their last tile, the game is over: the points on everyone else's racks are taken off their scores and added to theirs. When every player has scored nothing twice running, the game is over too, and each loses what they hold. The highest score wins."),
        _("Words are checked against a list of about 170,000 English words (ENABLE). The computer plays only everyday words."),
        _("ON A KINDLE WITH A KEYBOARD, type: a letter lays that tile from your rack on the square you're on and moves to the next, across or down as you last moved with the 5-way (spell the whole word, typing over the tiles already there, or type only your own letters: they go past them). With none of that letter, a blank tile stands for it. Del takes the last one back. While swapping, a letter ticks that tile."),
        _("WHAT DOES IT MEAN? Tap a tile of a word on the board (with a 5-way: press on it) to look the word up in the dictionary. Where two words cross, choose which."),
    }, "\n\n")
end

---------------------------------------------------------------- typing tiles (a Kindle with a keyboard)

--- The rack tile a typed `letter` lays (pure): the first of `tray` not in `used` ({ [k] = true })
--- that is that letter, else a blank tile ("?") to stand for it. Returns its place in the tray and
--- whether it's a blank; nil when the rack has neither.
function Screen_.typeTile(tray, used, letter)
    local blank
    for k, l in ipairs(tray or {}) do
        if not (used and used[k]) then
            if l == letter then return k, false end
            if l == "?" and not blank then blank = k end
        end
    end
    if blank then return blank, true end
end

--- The square after `i` across ("a") or down ("d") (pure); nil at the edge.
function Screen_.typeNext(i, dir)
    local r, c = WT().rc(i)
    if dir == "d" then r = r + 1 else c = c + 1 end
    if r > 15 or c > 15 then return nil end
    return WT().at(r, c)
end

--- Where a typed `letter` goes, from square `i` (pure). An empty square: there ("lay"). A square
--- holding that letter: typed over, nothing laid ("over": a word spelled through the board's
--- tiles). A square holding another: past the board's tiles to the first empty square ("lay":
--- only your own letters typed), unless that letter comes up among them first ("over").
--- Returns the square and which; nil when the line ends first.
function Screen_.typeSpot(board, i, dir, letter)
    local j = i
    while j do
        local here = board:sub(j, j)
        if here == "." then return j, "lay" end
        if here:upper() == letter then return j, "over" end
        j = Screen_.typeNext(j, dir)
    end
end

--- Where Del takes a tile back from when square `i` holds none of this turn's (pure): the nearest
--- one laid this turn back along the line (to the left, or above), over the board's own tiles
--- and no further than the first empty square. nil: none.
function Screen_.typeBack(board, placed, i, dir)
    local r, c = WT().rc(i)
    for _n = 1, 15 do
        if dir == "d" then r = r - 1 else c = c - 1 end
        if r < 1 or c < 1 then return nil end
        local j = WT().at(r, c)
        if placed and placed[j] then return j end
        if board:sub(j, j) == "." then return nil end
    end
end

--- Why a turn can't be played, said.
function Screen_.whyText(why, word)
    if why == "none" then return _("Lay some tiles first.") end
    if why == "taken" then return _("That square has a tile.") end
    if why == "line" then return _("Lay your tiles in one row or one column.") end
    if why == "gap" then return _("Leave no gaps between your tiles.") end
    if why == "start" then return _("The first word goes over the star in the middle.") end
    if why == "short" then return _("A word needs two letters or more.") end
    if why == "alone" then return _("Join your tiles to the ones on the board.") end
    if why == "word" then return T(_("%1 isn't in the word list."), word or "?") end
    if why == "nolist" then return _("The word list isn't on this device yet. Close Word Tiles and open it again with Wi-Fi on to download it.") end
    if why == "bag" then return T(_("You can swap only while the bag has %1 tiles or more."), WT().RACK) end
    if why == "over" then return _("The game is over. New game starts another.") end
    if why == "not your turn" then return _("It's not your turn.") end
    return _("That can't be played.")
end

--- Whose turn it is, for the banner (`v`: the page's view): the words, and whether it's yours.
--- "YOUR TURN", "MAYA'S TURN", "COMPUTER'S TURN", "GAME OVER"; nil while nobody's is (waiting for players).
function Screen_.whoseTurn(v)
    if v.over then return _("GAME OVER"), false end
    for _i, s in ipairs(v.scores or {}) do
        if s.turn then
            if s.me then return _("YOUR TURN"), true end
            return T(_("%1'S TURN"), tostring(s.name):upper()), false
        end
    end
    return nil, false
end

--- The words through square `i` of a board (225 characters, "." empty; a blank tile's letter is small):
--- { { word = "CAT", across = true }, … }, the one across first; a tile on its own: none.
function Screen_.wordsAt(board, i)
    local out = {}
    if type(board) ~= "string" or #board ~= 225 or type(i) ~= "number" or i < 1 or i > 225 or board:sub(i, i) == "." then return out end
    local r, c = WT().rc(i)
    for _k, across in ipairs({ true, false }) do
        local function at(n) return across and board:sub((r - 1) * 15 + n, (r - 1) * 15 + n) or board:sub((n - 1) * 15 + c, (n - 1) * 15 + c) end
        local from, to = across and c or r, across and c or r
        while from > 1 and at(from - 1) ~= "." do from = from - 1 end
        while to < 15 and at(to + 1) ~= "." do to = to + 1 end
        if to > from then
            local letters = {}
            for n = from, to do letters[#letters + 1] = at(n):upper() end
            out[#out + 1] = { word = table.concat(letters), across = across }
        end
    end
    return out
end

--- Look a word up in the dictionary (KOReader's window; with no dictionary, GZreader offers its download).
--- Returns false when there's nothing to look it up with here.
function Screen_.lookup(word)
    local ui
    local okr, ReaderUI = pcall(require, "apps/reader/readerui")
    if okr and ReaderUI and ReaderUI.instance then ui = ReaderUI.instance end
    if not ui then
        local okf, FM = pcall(require, "apps/filemanager/filemanager")
        ui = okf and FM and FM.instance or nil
    end
    if not (ui and ui.dictionary and ui.dictionary.onLookupWord) then return false end
    require("gzreader_log").info("game board: word tiles: a word looked up")
    ui.dictionary:onLookupWord(word:lower(), true)
    return true
end

--- A turn on your own in words (gzreader_wordtiles.lua's turn result).
function Screen_.turnText(what)
    local Wt = WT()
    local mine = what.player == Wt.YOU
    if what.kind == "play" then
        local list = Room().wordList(what.words)
        local line = mine and T(_("You played %1 for %2."), list, what.score) or T(_("The computer played %1 for %2."), list, what.score)
        if what.all then line = line .. " " .. T(_("All seven tiles: %1 more!"), Wt.ALL) end
        return line
    elseif what.kind == "swap" then
        return mine and T(_("You swapped %1 tiles."), what.n) or T(_("The computer swapped %1 tiles."), what.n)
    end
    return mine and _("You passed.") or _("The computer passed.")
end

function Screen_.overText(g)
    local line = T(_("The game is over: you %1, the computer %2."), g.scores[1], g.scores[2]) .. " "
    if g.winner == 1 then return line .. _("You win!") end
    if g.winner == 2 then return line .. _("The computer wins.") end
    return line .. _("A draw.")
end

--- Where everything goes on a screen w × h.
function Screen_.layout(w, h, px, keys)
    local margin, gap = px(10), px(6)
    local banner_h = px(40)
    local score_h = px(24)
    local note_h = px(40)
    local button_h = px(42)
    local hint_h = keys and px(18) or 0
    local rack_tile = math.min(px(58), math.floor((w - margin * 2) / 7.6))
    local rack_h = rack_tile + gap * 2
    local free = h - banner_h - score_h - note_h - rack_h - button_h - hint_h - margin * 2 - gap * 4
    local size = math.min(w - margin * 2, free)
    local cell = math.floor(size / 15)
    local bw = cell * 15
    local L = { margin = margin, gap = gap, banner_h = banner_h, cell = cell }
    local y = banner_h + gap
    L.score = { x = margin, y = y, w = w - margin * 2, h = score_h }
    y = y + score_h + gap
    L.board = { x = math.floor((w - bw) / 2), y = y, w = bw, h = bw }
    y = y + bw + gap
    L.note = { x = margin, y = y, w = w - margin * 2, h = note_h }
    y = y + note_h
    local rw = rack_tile * 7 + gap * 6
    L.rack = {}
    for k = 1, 7 do
        L.rack[k] = { x = math.floor((w - rw) / 2) + (k - 1) * (rack_tile + gap), y = y + gap, w = rack_tile, h = rack_tile }
    end
    y = y + rack_h + gap
    L.buttons_y, L.button_h = y, button_h
    L.hint_y = y + button_h + px(4)
    L.fits = cell >= px(16)
    return L
end

--- (the buttons along the bottom, laid out for `ids`)
local function buttonRects(L, w, ids)
    local n = #ids
    local bw = math.floor((w - L.margin * 2 - L.gap * (n - 1)) / n)
    local out = {}
    for k, id in ipairs(ids) do out[k] = { id = id, x = L.margin + (k - 1) * (bw + L.gap), y = L.buttons_y, w = bw, h = L.button_h } end
    return out
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

-- (the bonus squares: their colours, greys and labels)
local BONUS = {
    TW = { hex = "#e8590c", grey = 0.55, label = "3W" },
    DW = { hex = "#f783ac", grey = 0.3, label = "2W" },
    TL = { hex = "#1c7ed6", grey = 0.45, label = "3L" },
    DL = { hex = "#a5d8ff", grey = 0.18, label = "2L" },
}
Screen_.BONUS = BONUS

--- A tile at x, y, s × s: its letter and points (a blank laid: the letter alone, in outline).
function Screen_.drawTile(bb, x, y, s, letter, opts, texts)
    opts = opts or {}
    local GC = require("gzreader_gamecolour")
    local r = math.max(2, math.floor(s / 8))
    bb:paintRoundedRect(x, y, s, s, opts.dim and shade(0.25) or shade(0.08), r)
    GC.rounded(bb, x, y, s, s, opts.dim and "#d9c9a3" or "#f6e3b4", nil, r)
    bb:paintBorder(x, y, s, s, opts.heavy and math.max(3, math.floor(s / 10)) or math.max(1, math.floor(s / 24)), black, r)
    if letter and letter ~= "" then
        local blank = letter == "?" or letter:match("%l")
        local shown = letter == "?" and "" or letter:upper()
        if shown ~= "" then
            local face = Font:getFace("smallinfofontbold", math.max(6, math.floor(s * 0.5 * 160 / Device.screen:getDPI() + 0.5)))
            local t = texts(shown, face, blank and shade(0.45) or nil)
            local tw, th = t:getSize().w, t:getSize().h
            t:paintTo(bb, x + math.floor((s - tw) / 2) - (blank and 0 or math.floor(s * 0.05)), y + math.floor((s - th) / 2))
        end
        local v = WT().value(letter)
        if v > 0 and s >= Device.screen:scaleBySize(22) then
            local face = Font:getFace("smallinfofont", math.max(5, math.floor(s * 0.22 * 160 / Device.screen:getDPI() + 0.5)))
            local t = texts(tostring(v), face)
            t:paintTo(bb, x + s - t:getSize().w - math.max(2, math.floor(s / 12)), y + s - t:getSize().h - math.max(1, math.floor(s / 16)))
        end
    end
    if opts.mark then
        -- (the last turn's tiles: a corner turned down)
        local m = math.max(4, math.floor(s / 4))
        local inset = math.max(2, math.floor(s / 12))
        for k = 0, m - 1 do bb:paintRect(x + s - inset - m + k, y + inset + k, m - k, 1, black) end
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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "wordtiles" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                WtClose = { { g.Back } },
                WtHome = { { "Home" } },
                WtUp = { { "Up" }, event = "WtMove", args = "n" },
                WtDown = { { "Down" }, event = "WtMove", args = "s" },
                WtLeft = { { "Left" }, event = "WtMove", args = "w" },
                WtRight = { { "Right" }, event = "WtMove", args = "e" },
                WtPress = { { "Press" } },
            }
            -- (a keyboard: a letter lays that tile from your rack on the square you're on: Page:onWtKey)
            self.keyboard = Device:hasKeyboard() and true or false
            if self.keyboard then
                for b = 65, 90 do
                    local letter = string.char(b)
                    self.key_events["WtKey" .. letter] = { { letter }, event = "WtKey", args = letter }
                end
                self.key_events.WtDel = { { "Del" }, { "Backspace" } }
            end
        end
        if self.touch then
            self.ges_events = { WtTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        self.placed, self.blankAs, self.tray = {}, {}, {}
        self.focus = { zone = "board", r = 8, c = 8, k = 1, b = 1 }
        self.lines = {}
        self:sync()
        local v = self:view()
        if not self.room then
            local g = select(2, WT().state(self.plugin))
            if g.over then self.lines = { Screen_.overText(g) }
            elseif not WT().begun(g) then
                self.lines = { g.turn == WT().COMPUTER and _("The computer begins.") or (self.touch and _("Tap a tile on your rack, then a square on the board. The first word goes over the star.")
                    or (Device:hasKeyboard() and _("Type your word: each letter lays that tile from your rack on the square you're on. The first word goes over the star.")
                        or _("Pick a tile from your rack with Press, then lay it on a square. The first word goes over the star."))) }
            elseif g.last and g.last.player == WT().COMPUTER then
                self.lines = { Screen_.turnText(g.last) }
            end
        elseif v then
            self.lines = { _("Fetching the game from your hub…") }
        end
    end

    function Page:freeWidgets()
        for _i, w in ipairs(self.widgets) do if w.free then w:free() end end
        self.widgets = {}
    end

    function Page:text(str, f, colour, max_w)
        local w = TextWidget:new{ text = str, face = f, fgcolor = colour, max_width = max_w }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    --- The game as drawn: { board, rack, scores = { { name, score, turn } }, myTurn, left, over, banner, last }.
    function Page:view()
        if self.room then
            local R = Room()
            local r = self.room
            return { board = r.board, rack = r.rack, scores = R.scores(r), myTurn = R.myTurn(r), left = r.left, over = r.over or r.state == "over",
                banner = R.banner(r), last = r.last and r.last.tiles, canSwap = r.left >= WT().RACK }
        end
        local m, g = WT().state(self.plugin)
        return { board = g.board, rack = g.racks[1],
            scores = { { name = _("You"), score = g.scores[1], turn = not g.over and g.turn == 1, me = true }, { name = _("Computer"), score = g.scores[2], turn = not g.over and g.turn == 2 } },
            myTurn = not g.over and g.turn == WT().YOU and not self.thinking, left = #g.bag, over = g.over,
            banner = T(_("Game %1 · won %2"), m.played or 1, m.wins or 0), last = g.last and g.last.tiles, canSwap = #g.bag >= WT().RACK }
    end

    --- The rack as laid out here (your order kept; new tiles at the end). Clears what's laid when the rack changed.
    function Page:sync()
        local rack = self:view().rack or ""
        local key = rack
        if key == self.rack_seen then return end
        self.rack_seen = key
        local left = {}
        for i = 1, #rack do left[#left + 1] = rack:sub(i, i) end
        local tray = {}
        for _i, l in ipairs(self.tray) do
            for k, have in ipairs(left) do if have == l then tray[#tray + 1] = l; table.remove(left, k); break end end
        end
        for _i, l in ipairs(left) do tray[#tray + 1] = l end
        self.tray = tray
        self.placed, self.blankAs, self.sel, self.swapping = {}, {}, nil, nil
    end

    --- The tiles laid this turn: { { i, l, blank } }.
    function Page:laid()
        local out = {}
        for i, k in pairs(self.placed) do
            local l = self.tray[k]
            if l == "?" then out[#out + 1] = { i = i, l = self.blankAs[k] or "A", blank = true }
            else out[#out + 1] = { i = i, l = l } end
        end
        table.sort(out, function(a, b) return a.i < b.i end)
        return out
    end

    function Page:usedTray()
        local used = {}
        for _i, k in pairs(self.placed) do used[k] = true end
        return used
    end

    --- What Play would score now (nil: not a turn yet).
    function Page:preview()
        local laid = self:laid()
        if #laid == 0 then return nil end
        local got = WT().check(self:view().board, laid)
        return got and got.score or nil
    end

    function Page:buttonIds()
        if self.swapping then return { "swapgo", "cancel" } end
        return { "play", "clear", "swap", "pass", "more" }
    end

    function Page:buttonLabel(id)
        if id == "play" then
            local p = self:preview()
            return p and T(_("Play · %1"), p) or _("Play")
        end
        if id == "clear" then return next(self.placed) and _("Clear") or _("Shuffle") end
        if id == "swap" then return _("Swap") end
        if id == "pass" then return _("Pass") end
        if id == "more" then return _("More") end
        if id == "swapgo" then
            local n = 0
            for _k in pairs(self.swapping or {}) do n = n + 1 end
            return n > 0 and T(_("Swap %1"), n) or _("Choose tiles")
        end
        if id == "cancel" then return _("Cancel") end
        return id
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        self:sync()
        local GC = require("gzreader_gamecolour")
        local v = self:view()
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        local texts = function(str, face, colour) return self:text(str, face, colour) end
        bb:paintRect(x, y, W, H, white)
        -- the banner and the X
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("WORD TILES"), Font:getFace("smallinfofontbold", 16), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        -- whose turn it is, at the banner's right: yours on a white plate (yellow on a colour screen), anyone else's in an outline
        local right = W - L.margin - (self.touch and (S(30) + S(10)) or 0)
        local turn_text, turn_mine = Screen_.whoseTurn(v)
        if turn_text then
            local tw = self:text(turn_text, Font:getFace("smallinfofontbold", 13), turn_mine and black or white, math.floor(W * 0.42))
            local pw, ph = tw:getSize().w + S(16), math.min(L.banner_h - S(8), tw:getSize().h + S(8))
            local px, py = x + right - pw, y + math.floor((L.banner_h - ph) / 2)
            if turn_mine then
                bb:paintRoundedRect(px, py, pw, ph, white, S(6))
                GC.rounded(bb, px, py, pw, ph, GC.YELLOW, nil, S(6))
            else
                bb:paintBorder(px, py, pw, ph, math.max(1, S(1)), white, S(6))
            end
            tw:paintTo(bb, px + S(8), py + math.floor((ph - tw:getSize().h) / 2))
            self.turn_plate = { x = px - x, y = py - y, w = pw, h = ph, mine = turn_mine, text = turn_text }
            right = right - pw - S(10)
        else
            self.turn_plate = nil
        end
        local sub = self:text(v.banner or "", Font:getFace("smallinfofont", 12), white, math.max(S(20), right - L.margin - title:getSize().w - S(14)))
        sub:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - sub:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            self.close = { x = W - L.margin - d, y = math.floor((L.banner_h - d) / 2), d = d }
            local cx, cy, r = x + self.close.x + math.floor(d / 2), y + self.close.y + math.floor(d / 2), math.floor(d / 2)
            fillDisc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
        end
        -- the scores: the one whose turn it is on a black plate; the bag
        local sx = x + L.score.x
        local face = Font:getFace("smallinfofontbold", 13)
        for _i, s in ipairs(v.scores or {}) do
            local t = self:text(s.out and T(_("%1 %2 (gave up)"), s.name, s.score) or T(_("%1 %2"), s.name, s.score), face, s.turn and white or nil)
            if s.turn then
                bb:paintRoundedRect(sx, y + L.score.y - S(2), t:getSize().w + S(12), t:getSize().h + S(4), black, S(5))
                t:paintTo(bb, sx + S(6), y + L.score.y)
                sx = sx + S(12)
            else
                t:paintTo(bb, sx, y + L.score.y)
            end
            sx = sx + t:getSize().w + S(14)
        end
        local bag = self:text(v.left == 1 and _("1 tile in the bag") or T(_("%1 in the bag"), v.left), Font:getFace("smallinfofont", 12))
        bag:paintTo(bb, x + W - L.margin - bag:getSize().w, y + L.score.y)
        -- the board
        local B = L.board
        local cell = L.cell
        local board = v.board
        local last = {}
        for _i, t in ipairs(v.last or {}) do last[t.i] = true end
        local label_face = Font:getFace("smallinfofont", math.max(5, math.floor(cell * 0.3 * 160 / Screen:getDPI() + 0.5)))
        local focus = self.keys and self.focus or nil
        bb:paintRect(x + B.x - 2, y + B.y - 2, B.w + 4, B.h + 4, black)
        for i = 1, 225 do
            local r, c = WT().rc(i)
            local cx, cy = x + B.x + (c - 1) * cell, y + B.y + (r - 1) * cell
            local ch = board:sub(i, i)
            local k = self.placed[i]
            if ch ~= "." then
                Screen_.drawTile(bb, cx, cy, cell, ch, { mark = last[i] }, texts)
            elseif k then
                local l = self.tray[k]
                Screen_.drawTile(bb, cx, cy, cell, l == "?" and (self.blankAs[k] or "?"):lower() or l, { heavy = true }, texts)
            else
                local bon = WT().BONUS[i]
                local spec = bon and BONUS[bon]
                bb:paintRect(cx, cy, cell, cell, spec and shade(spec.grey) or white)
                if spec then GC.rect(bb, cx, cy, cell, cell, spec.hex, nil) end
                bb:paintBorder(cx, cy, cell + 1, cell + 1, 1, shade(0.6))
                if spec and cell >= S(14) then
                    local t = self:text(spec.label, label_face, spec.grey >= 0.45 and white or black)
                    t:paintTo(bb, cx + math.floor((cell - t:getSize().w) / 2), cy + math.floor((cell - t:getSize().h) / 2))
                elseif i == WT().CENTRE then
                    -- (the star: a diamond)
                    local m = math.floor(cell / 2)
                    for d = 0, math.floor(cell * 0.3) do bb:paintRect(cx + m - d, cy + m - math.floor(cell * 0.3) + d, d * 2 + 1, 1, black) end
                    for d = 0, math.floor(cell * 0.3) do bb:paintRect(cx + m - d, cy + m + math.floor(cell * 0.3) - d, d * 2 + 1, 1, black) end
                end
            end
            if focus and focus.zone == "board" and focus.r == r and focus.c == c then
                bb:paintBorder(cx - 1, cy - 1, cell + 2, cell + 2, math.max(3, S(3)), black)
            end
        end
        -- what just happened
        local note = table.concat(self.lines or {}, " ")
        if self.note and self.note ~= "" then note = self.note .. (note ~= "" and " " or "") .. note end
        if note ~= "" then
            local box = TextBoxWidget:new{ text = note, face = Font:getFace("smallinfofont", 12), width = L.note.w, height = L.note.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.note.x, y + L.note.y + S(2))
        end
        -- the rack
        local used = self:usedTray()
        for k = 1, 7 do
            local t = L.rack[k]
            local l = self.tray[k]
            if l and not used[k] then
                local picked = self.sel == k or (self.swapping and self.swapping[k])
                Screen_.drawTile(bb, x + t.x, y + t.y - (picked and S(6) or 0), t.w, l, { heavy = picked }, texts)
            else
                bb:paintBorder(x + t.x, y + t.y, t.w, t.h, 1, shade(0.4), math.max(2, math.floor(t.w / 8)))
            end
            if focus and focus.zone == "rack" and focus.k == k then
                bb:paintBorder(x + t.x - S(4), y + t.y - S(4) - (self.sel == k and S(6) or 0), t.w + S(8), t.h + S(8), math.max(2, S(2)), black)
            end
        end
        -- the buttons
        self.buttons = buttonRects(L, W, self:buttonIds())
        for k, b in ipairs(self.buttons) do
            local off = (b.id == "play" and not (v.myTurn and self:preview())) or ((b.id == "swap" or b.id == "pass") and not v.myTurn)
            bb:paintRoundedRect(x + b.x + S(2), y + b.y + S(2), b.w, b.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + b.x, y + b.y, b.w, b.h, off and shade(0.45) or black, S(8))
            if focus and focus.zone == "button" and focus.b == k then
                bb:paintBorder(x + b.x + S(4), y + b.y + S(4), b.w - S(8), b.h - S(8), math.max(2, S(2)), white, S(6))
            end
            local l = self:text(self:buttonLabel(b.id), Font:getFace("smallinfofontbold", 14), white, b.w - S(8))
            l:paintTo(bb, x + b.x + math.floor((b.w - l:getSize().w) / 2), y + b.y + math.floor((b.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(self.keyboard and (self.type_dir == "d" and _("Letters: lay tiles, going down · Del: take back · 5-way: move · Press: pick, lay, a button")
                    or _("Letters: lay tiles, going across · Del: take back · 5-way: move · Press: pick, lay, a button"))
                or _("5-way: move · Press: pick a tile, lay it, or press a button · Back: close"), Font:getFace("smallinfofont", 12), nil, W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    ---------------------------------------------------------------- laying tiles

    --- A blank tile laid: which letter? then(letter).
    function Page:askLetter(then_)
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        local rows, row = {}, {}
        for b = 65, 90 do
            local l = string.char(b)
            row[#row + 1] = { text = l, callback = function() UIManager:close(dialog); then_(l) end }
            if #row == 7 then rows[#rows + 1] = row; row = {} end
        end
        if #row > 0 then rows[#rows + 1] = row end
        rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
        dialog = ButtonDialog:new{ title = _("Which letter is the blank tile?"), title_align = "center", buttons = rows }
        UIManager:show(dialog)
    end

    --- A rack tile pressed.
    function Page:rackTile(k)
        if not self.tray[k] or self:usedTray()[k] then
            self.sel = nil
            return self:redraw()
        end
        if self.swapping then
            self.swapping[k] = not self.swapping[k] or nil
            return self:redraw()
        end
        if self.sel == k then self.sel = nil
        elseif self.sel then
            -- (two tiles one after the other: they change places)
            self.tray[self.sel], self.tray[k] = self.tray[k], self.tray[self.sel]
            self.sel = nil
        else
            self.sel = k
        end
        self.note = ""
        return self:redraw()
    end

    --- A tile on the board pressed: its word looked up in the dictionary (where two cross: which?).
    function Page:define(i)
        local words = Screen_.wordsAt(self:view().board, i)
        local function look(word)
            if Screen_.lookup(word) then self.note = ""
            else self.note = _("The dictionary can't be opened here.") end
            self:redraw()
        end
        if #words == 0 then return true end
        if #words == 1 then
            look(words[1].word)
            return true
        end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        local buttons = {}
        for _k, w in ipairs(words) do
            buttons[#buttons + 1] = { { text = w.across and T(_("%1 (across)"), w.word) or T(_("%1 (down)"), w.word), callback = function()
                UIManager:close(dialog)
                look(w.word)
            end } }
        end
        buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
        dialog = ButtonDialog:new{ title = _("Look up which word?"), title_align = "center", buttons = buttons }
        UIManager:show(dialog)
        return true
    end

    --- A board square pressed: lay the picked tile, take one back, or (a tile on the board) look its word up.
    function Page:square(i)
        local v = self:view()
        if self.placed[i] then
            local k = self.placed[i]
            self.placed[i], self.blankAs[k] = nil, nil
            self.note = ""
            return self:redraw()
        end
        if v.board:sub(i, i) ~= "." then return self:define(i) end
        if not self.sel then
            self.note = self.touch and _("Tap a tile on your rack first.") or _("Pick a tile from your rack first.")
            return self:redraw()
        end
        local k = self.sel
        self.sel = nil
        local function lay(letter)
            self.placed[i] = k
            if letter then self.blankAs[k] = letter end
            self.note = ""
            self:redraw()
        end
        if self.tray[k] == "?" then self:askLetter(lay) else lay() end
        return true
    end

    function Page:clear()
        if next(self.placed) then
            self.placed, self.blankAs, self.sel = {}, {}, nil
        else
            -- (shuffle)
            for n = #self.tray, 2, -1 do
                local j = math.random(n)
                self.tray[n], self.tray[j] = self.tray[j], self.tray[n]
            end
            self.sel = nil
        end
        self.note = ""
        return self:redraw()
    end

    ---------------------------------------------------------------- turns

    --- The game's news from the hub (in a room).
    function Page:news(data)
        if not self.room or self.closed then return end
        local lines, loud = Room().take(self.plugin, self.room, data)
        if #lines > 0 then
            self.note = ""
            local from = math.max(1, #lines - 2)
            self.lines = {}
            for k = from, #lines do self.lines[#self.lines + 1] = lines[k] end
        elseif self.lines[1] == _("Fetching the game from your hub…") then
            self.lines = {}
        end
        -- (your first seven, once you're in)
        if not self.room.drew[self.room.me] and not self.room.over then
            Room().drawFirst(self.plugin, self.room, function() if not self.closed then self:fetch() end end)
        end
        self:sync()
        -- (the turn come round to you: the screen flashes, so it's noticed)
        local mine = Room().myTurn(self.room)
        if mine and self.turn_was_mine == false then loud = true end
        self.turn_was_mine = mine
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (the end, the tiles left counted: Play again, or another game with the same people: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "wordtiles", (self.room.final or (self.room.over and self.room.state == "over")) and true or false, data)
    end

    function Page:fetch()
        if not self.room then return end
        Room().fetch(self.plugin, self.room, function(data) if data then self:news(data) end end)
    end

    --- The computer's turn, after yours (shown first: "thinking").
    function Page:computer()
        local g = select(2, WT().state(self.plugin))
        if g.over or g.turn ~= WT().COMPUTER then return end
        self.thinking = true
        self.note = _("The computer is thinking…")
        self:redraw()
        UIManager:scheduleIn(0.3, function()
            if self.closed then return end
            local did, unlocked = WT().answer(self.plugin)
            self.thinking = false
            self.note = ""
            for _i, what in ipairs(did) do self.lines[#self.lines + 1] = Screen_.turnText(what) end
            if g.over then self.lines[#self.lines + 1] = Screen_.overText(g) end
            self:sync()
            self:redraw(g.over)
            if type(unlocked) == "table" and #unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(unlocked) end) end
        end)
    end

    --- Play, swap or pass.
    function Page:turn(kind, arg)
        local v = self:view()
        if not v.myTurn then
            self.note = v.over and Screen_.whyText("over") or _("It's not your turn.")
            if self.room and not v.over and not Room().full(self.room) then self.note = _("Wait for everyone to join.") end
            return self:redraw()
        end
        if self.room then
            self.note = _("Sending…")
            self:redraw()
            Room().send(self.plugin, self.room, kind, arg, function(note, why, word)
                if self.closed then return end
                if why then self.note = Screen_.whyText(why, word)
                elseif note then self.note = note end
                if note == "" then self.placed, self.blankAs, self.swapping = {}, {}, nil end
                self:fetch()
                self:redraw()
            end)
            return true
        end
        local out, why, word = WT().play(self.plugin, kind, arg)
        if not out then
            self.note = Screen_.whyText(why, word)
            return self:redraw()
        end
        self.note = ""
        self.lines = { Screen_.turnText(out.yours) }
        local g = select(2, WT().state(self.plugin))
        if g.over then self.lines[#self.lines + 1] = Screen_.overText(g) end
        self.swapping = nil
        self:sync()
        self:redraw(g.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        self:computer()
        return true
    end

    function Page:play() return self:turn("play", self:laid()) end

    function Page:swapGo()
        local letters = {}
        for k in pairs(self.swapping or {}) do letters[#letters + 1] = self.tray[k] end
        if #letters == 0 then
            self.note = self.touch and _("Tap the tiles to swap.") or _("Press the tiles to swap.")
            return self:redraw()
        end
        return self:turn("swap", letters)
    end

    function Page:startSwap()
        local v = self:view()
        if not v.myTurn then return self:turn("swap", {}) end
        if not v.canSwap then
            self.note = Screen_.whyText("bag")
            return self:redraw()
        end
        self.placed, self.blankAs, self.sel = {}, {}, nil
        self.swapping = {}
        self.note = self.touch and _("Tap the tiles to swap, then Swap.") or _("Press the tiles to swap, then Swap.")
        self.focus = { zone = "rack", k = 1, r = self.focus.r, c = self.focus.c, b = 1 }
        return self:redraw()
    end

    function Page:more()
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        local function row(text, fn) return { { text = text, callback = function() UIManager:close(dialog); fn() end } } end
        local rows = { row(_("Rules"), function() self:rules() end) }
        if self.room then
            if not self:view().over and Room().full(self.room) then
                -- (a game with a turn limit: another player's late turn may be skipped)
                if self.room.pace and self.room.turn and self.room.turn ~= self.room.me then
                    rows[#rows + 1] = row(T(_("Skip %1's turn (a turn within %2 days)"), require("gzreader_hubgames").name(self.room.turn), self.room.pace), function()
                        Room().skip(self.plugin, self.room, function(note)
                            if self.closed then return end
                            if note ~= "" then self.note = note; return self:redraw() end
                            self:fetch()
                        end)
                    end)
                end
                rows[#rows + 1] = row(_("Leave, and keep the game for later"), function() self:onWtClose() end)
                -- (not for someone who gave up already: Your online games has Leave game, to take it off the list)
                if Room().mayResign(self.room) then
                    rows[#rows + 1] = row(_("Give up"), function()
                        Room().resign(self.plugin, self.room, function(note)
                            if self.closed then return end
                            if note and note ~= "" then self.note = note; return self:redraw() end
                            self:fetch()
                        end)
                    end)
                end
            else
                rows[#rows + 1] = row(_("Leave"), function() self:onWtClose() end)
            end
        else
            rows[#rows + 1] = row(_("New game"), function() self:newGame() end)
        end
        rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
        dialog = ButtonDialog:new{ title = _("Word Tiles"), title_align = "center", buttons = rows }
        UIManager:show(dialog)
        return true
    end

    function Page:newGame(asked)
        -- (a finished game with people: Play again, or another game with them)
        if self.room and self.again and not asked then return require("gzreader_gameagain").ask(self) end
        if not asked then
            -- (on a device joined to a hub: on your own again, or with people on the hub?)
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "wordtiles", self, function() self:newGame(true) end)
            return true
        end
        WT().deal(self.plugin)
        self.tray, self.rack_seen = {}, nil
        self:sync()
        self.note = ""
        local g = select(2, WT().state(self.plugin))
        self.lines = { g.turn == WT().COMPUTER and _("A new game. The computer begins.") or _("A new game. You begin.") }
        self:redraw(true)
        self:computer()
        return true
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Word Tiles: the rules"), text = Screen_.rules(), justified = false })
        return true
    end

    function Page:button(id)
        if id == "play" then return self:play() end
        if id == "clear" then return self:clear() end
        if id == "swap" then return self:startSwap() end
        if id == "pass" then return self:turn("pass") end
        if id == "more" then return self:more() end
        if id == "swapgo" then return self:swapGo() end
        if id == "cancel" then self.swapping = nil; self.note = ""; return self:redraw() end
        return true
    end

    ---------------------------------------------------------------- input

    --- What's at a point: "close", { square }, { rack }, { button } or nil.
    function Page:at_(px, py)
        local L = self.L
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        local B = L.board
        if px >= B.x and px < B.x + B.w and py >= B.y and py < B.y + B.h then
            return { square = WT().at(math.floor((py - B.y) / L.cell) + 1, math.floor((px - B.x) / L.cell) + 1) }
        end
        for k, t in ipairs(L.rack) do
            if px >= t.x - L.gap and px < t.x + t.w + L.gap and py >= t.y - S(8) and py < t.y + t.h + S(8) then return { rack = k } end
        end
        for _i, b in ipairs(self.buttons or buttonRects(L, self.dimen.w, self:buttonIds())) do
            if px >= b.x and px < b.x + b.w and py >= b.y and py < b.y + b.h then return { button = b.id } end
        end
    end

    function Page:run(it)
        if not it then return true end
        if it.square then return self:square(it.square) end
        if it.rack then return self:rackTile(it.rack) end
        if it.button then return self:button(it.button) end
        return true
    end

    function Page:onWtTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onWtClose() end
        return self:run(what)
    end

    --- A letter typed: that tile from your rack (a blank when you have none of it) laid on the square
    --- you're on, and on to the next square, across or down as you last moved. A square that holds
    --- that letter already is typed over (a word spelled through the tiles on the board).
    function Page:onWtKey(letter)
        local v = self:view()
        if not v or v.over then return true end
        if self.swapping then
            -- (choosing tiles to swap: the letter ticks that tile, or unticks it when each of them is ticked)
            local pick, last
            for k, l in ipairs(self.tray) do
                if l == letter then
                    last = k
                    if not self.swapping[k] and not pick then pick = k end
                end
            end
            if pick then self.swapping[pick] = true elseif last then self.swapping[last] = nil end
            return self:redraw()
        end
        local f = self.focus
        f.zone = "board"
        local dir = self.type_dir or "a"
        local i, what = Screen_.typeSpot(v.board, WT().at(f.r, f.c), dir, letter)
        if not i then
            self.note = _("No empty square left on this line.")
            return self:redraw()
        end
        local function onward()
            local nxt = Screen_.typeNext(i, dir)
            f.r, f.c = WT().rc(nxt or i)
        end
        if what == "over" then
            self.note = ""
            onward()
            return self:redraw()
        end
        -- (a tile of this turn's on the square: the typed one takes its place, when you hold it)
        local used, was = self:usedTray(), self.placed[i]
        if was then used[was] = nil end
        local k, blank = Screen_.typeTile(self.tray, used, letter)
        if not k then
            self.note = T(_("You have no %1 on your rack."), letter)
            return self:redraw()
        end
        if was then self.blankAs[was] = nil end
        self.sel = nil
        self.placed[i] = k
        if blank then self.blankAs[k] = letter end
        self.note = blank and T(_("Your blank tile stands for %1."), letter) or ""
        onward()
        return self:redraw()
    end

    --- Del: the tile on the square you're on back to your rack; none there: the last one typed before it.
    function Page:onWtDel()
        local v = self:view()
        if not v or self.swapping then return true end
        local f = self.focus
        if f.zone ~= "board" then return true end
        local i = WT().at(f.r, f.c)
        if not self.placed[i] then
            i = Screen_.typeBack(v.board, self.placed, i, self.type_dir or "a")
            if not i then return true end
            f.r, f.c = WT().rc(i)
        end
        local k = self.placed[i]
        self.placed[i], self.blankAs[k] = nil, nil
        self.note = ""
        return self:redraw()
    end

    function Page:onWtMove(side)
        local f = self.focus
        local nb = #self:buttonIds()
        -- (typing follows the way you last moved over the board: down a column, or along a row)
        if f.zone == "board" then self.type_dir = (side == "n" or side == "s") and "d" or "a" end
        if f.zone == "board" then
            if side == "n" then f.r = math.max(1, f.r - 1)
            elseif side == "w" then f.c = math.max(1, f.c - 1)
            elseif side == "e" then f.c = math.min(15, f.c + 1)
            elseif f.r < 15 then f.r = f.r + 1
            else f.zone = "rack" end
        elseif f.zone == "rack" then
            if side == "w" then f.k = math.max(1, f.k - 1)
            elseif side == "e" then f.k = math.min(7, f.k + 1)
            elseif side == "n" then f.zone = "board"
            else f.zone = "button"; f.b = math.min(f.b, nb) end
        else
            if side == "w" then f.b = math.max(1, f.b - 1)
            elseif side == "e" then f.b = math.min(nb, f.b + 1)
            elseif side == "n" then f.zone = "rack" end
        end
        return self:redraw()
    end

    function Page:onWtPress()
        local f = self.focus
        if f.zone == "board" then return self:square(WT().at(f.r, f.c)) end
        if f.zone == "rack" then
            local was = self.sel
            self:rackTile(f.k)
            -- (a tile picked: up to the board, to lay it)
            if not was and self.sel and not self.swapping then f.zone = "board" end
            return true
        end
        local b = self:buttonIds()[f.b]
        return b and self:button(b) or true
    end

    function Page:onWtHome() return require("gzreader_tabs").goHome(self) end

    function Page:onWtClose()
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

--- Open the table. opts.on_close: called when it closes; opts.room: a game on the hub.
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    -- (the word list isn't in GZreader's packages: downloaded first, the table opened after)
    local Assets = require("gzreader_assets")
    if not Assets.usable("game-words") then
        return Assets.ensure("game-words", function() Screen_.show(plugin, opts) end)
    end
    local room = opts and opts.room
    if room then Room().reset(room) end -- (the game played again from its first event)
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, room = room }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    if room then
        self.watcher = HG().watch(plugin, room.id, 0, function(data) self:news(data) end)
        if require("gzreader_async").sync then self.watcher:tick(0)
        else self:fetch() end -- (at once: a new game has no news for the watcher, and your seven aren't drawn until there is)
    else
        -- (the computer's turn, if it's its)
        self:computer()
    end
    require("gzreader_log").info("game board: word tiles opened", room and ("(game " .. room.id .. ")") or "")
    return self
end

return Screen_
