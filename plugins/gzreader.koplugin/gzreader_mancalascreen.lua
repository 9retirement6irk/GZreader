--[[--
The mancala board: the game board's Mancala (gzreader_mancala.lua), drawn.

A long board: the computer's six pits along the top, yours along the
bottom, the computer's store at the left end and yours at the right (the
stones go round anticlockwise: along your row to the right, into your
store, back along the computer's row to the left). Every pit shows its
stones and, outside it, how many there are. Under the board: what just
happened, and two buttons: Rules, New game.

- Touch: tap one of your pits to sow its stones. The X closes.
- Keys: Left and Right go over your pits that have stones, Press sows;
  Down goes to the buttons, Up back to the pits. Back closes.

The computer plays as soon as you have (unless you go again).

On a colour screen the stones are coloured (gzreader_gamecolour.lua).

With someone on the device hub (opts.room: gzreader_mancalaroom.lua) the
board is the game's, turned so your pits are along the bottom; the other's
moves come from the hub while the board is open, and Leave takes the place
of New game (keep the game for later, or give up).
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
local function M() return require("gzreader_mancala") end
local function Room() return require("gzreader_mancalaroom") end
local function HG() return require("gzreader_hubgames") end

function Screen_.rules()
    return table.concat({
        _("Mancala is a game for you and the computer. Your six pits are the bottom row and your store is at the right end; the computer's pits are the top row and its store is at the left end. Every pit begins with four stones. More stones in your store at the end wins."),
        _("YOUR TURN. Choose one of your pits. All its stones are picked up and sown one by one into the pits after it, going right along your row, into your store, then left along the computer's row and round again. Your stones skip the computer's store."),
        _("GO AGAIN. If your last stone lands in your store, you have another turn."),
        _("CAPTURE. If your last stone lands in one of your own pits that was empty, and the pit facing it has stones, those stones and your last one all go to your store."),
        _("THE END. When all six pits on one side are empty, the game is over. The stones left on the other side go to that side's store."),
    }, "\n\n")
end

--- A pit's number as it's seen on the board: 1 to 6 from the left, in both rows.
function Screen_.pitNumber(pit)
    if pit >= 8 then return 14 - pit end
    return pit
end

local function stones(n)
    return n == 1 and _("1 stone") or T(_("%1 stones"), n)
end

--- A move in words (`what`: Mancala.sow's result).
function Screen_.moveText(what)
    local mine = what.player == 1
    local line = mine and T(_("You sowed %1 from pit %2."), stones(what.count), Screen_.pitNumber(what.pit))
        or T(_("The computer sowed %1 from its pit %2."), stones(what.count), Screen_.pitNumber(what.pit))
    if what.captured then
        line = line .. " " .. (mine and T(_("You captured %1."), what.captured) or T(_("It captured %1."), what.captured))
    end
    if what.again and not what.swept then line = line .. " " .. (mine and _("You go again.") or _("It goes again.")) end
    if what.swept then
        line = line .. " " .. (what.swept.player == 1 and T(_("The %1 left on your side go to your store."), stones(what.swept.count))
            or T(_("The %1 left on its side go to its store."), stones(what.swept.count)))
    end
    return line
end

function Screen_.overText(g)
    local line = T(_("The game is over: you %1, the computer %2."), g.pits[7], g.pits[14]) .. " "
    if g.winner == 1 then return line .. _("You win!") end
    if g.winner == 2 then return line .. _("The computer wins.") end
    return line .. _("A draw.")
end

--- What to say after a move (Mancala.play's result): a list of lines.
function Screen_.describe(out, g)
    local lines = {}
    if out.yours and (out.yours.again or out.yours.captured or out.yours.swept) then lines[#lines + 1] = Screen_.moveText(out.yours) end
    for _i, what in ipairs(out.theirs or {}) do lines[#lines + 1] = Screen_.moveText(what) end
    if g.over then lines[#lines + 1] = Screen_.overText(g) end
    return lines
end

--- Where everything is on a screen of w × h: { board = { x, y, w, h },
--- store = { [1] = yours, [2] = the computer's: { x, y, w, h } }, pits =
--- { [1..6, 8..13] = { x, y, d } }, labels, notes, buttons }.
function Screen_.layout(w, h, px, keys)
    local margin, gap = px(12), px(8)
    local banner_h = px(40)
    local label_h = px(22)
    local count_h = px(20)
    local bw = w - margin * 2
    local store_w = math.floor(bw * 0.12)
    local cell = math.floor((bw - store_w * 2 - gap * 2) / 6)
    cell = math.min(cell, math.floor(h * 0.17))
    local d = cell - px(8)
    local inner_w = cell * 6
    local board_w = inner_w + store_w * 2 + gap * 4
    local bx = math.floor((w - board_w) / 2)
    local y = banner_h + gap
    local L = { margin = margin, gap = gap, banner_h = banner_h, cell = cell, d = d, pits = {}, store = {}, count_h = count_h }
    L.theirs_label = { x = margin, y = y }
    y = y + label_h
    local board_h = cell * 2 + count_h * 2 + gap * 3
    L.board = { x = bx, y = y, w = board_w, h = board_h }
    L.store[2] = { x = bx + gap, y = y + gap, w = store_w, h = board_h - gap * 2 }
    L.store[1] = { x = bx + board_w - gap - store_w, y = y + gap, w = store_w, h = board_h - gap * 2 }
    local px0 = bx + gap * 2 + store_w
    local top_y = y + gap + count_h
    local bottom_y = top_y + cell + gap
    for col = 1, 6 do
        local cx = px0 + (col - 1) * cell + math.floor((cell - d) / 2)
        L.pits[14 - col] = { x = cx, y = top_y + math.floor((cell - d) / 2), d = d, count_y = y + gap }
        L.pits[col] = { x = cx, y = bottom_y + math.floor((cell - d) / 2), d = d, count_y = bottom_y + cell }
    end
    y = y + board_h + px(4)
    L.mine_label = { x = margin, y = y }
    y = y + label_h + gap
    local hint_h = keys and px(18) or 0
    local button_h = px(42)
    L.buttons = { rules = { x = margin, y = h - margin - hint_h - button_h, w = math.floor((w - margin * 2 - gap) / 2), h = button_h } }
    L.buttons.new = { x = L.buttons.rules.x + L.buttons.rules.w + gap, y = L.buttons.rules.y, w = L.buttons.rules.w, h = button_h }
    L.hint_y = h - margin - hint_h + px(2)
    L.notes = { x = margin, y = y, w = w - margin * 2, h = L.buttons.rules.y - gap - y }
    L.fits = L.notes.h >= px(60) and d >= px(40)
    return L
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- `n` stones in the round hollow of diameter d at x, y: dots in rows (as
--- many as fit; the number beside the pit says how many there really are).
local function drawStones(bb, x, y, d, n, from)
    if n <= 0 then return end
    local GC = require("gzreader_gamecolour")
    local per = n <= 4 and 2 or (n <= 9 and 3 or 4)
    local shown = math.min(n, per * per)
    local rows = math.ceil(shown / per)
    local step = math.floor(d * 0.66 / per)
    local r = math.max(2, math.floor(step * 0.4))
    local ox = x + math.floor((d - (per - 1) * step) / 2)
    local oy = y + math.floor((d - (rows - 1) * step) / 2)
    for i = 0, shown - 1 do
        local row, col = math.floor(i / per), i % per
        -- (the last row centred when it isn't full)
        local in_row = (row == rows - 1) and (shown - row * per) or per
        local shift = math.floor((per - in_row) * step / 2)
        local cx, cy = ox + col * step + shift, oy + row * step
        GC.circle(bb, cx, cy, r, GC.TILES[((from or 0) + i) % #GC.TILES + 1], black)
    end
end
Screen_.drawStones = drawStones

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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "mancala" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.focus = 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                MaClose = { { g.Back } },
                MaHome = { { "Home" } },
                MaUp = { { "Up" }, event = "MaMove", args = "n" },
                MaDown = { { "Down" }, event = "MaMove", args = "s" },
                MaLeft = { { "Left" }, event = "MaMove", args = "w" },
                MaRight = { { "Right" }, event = "MaMove", args = "e" },
                MaPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { MaTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        local g = select(2, self:game())
        self.lines = {}
        if self.room then
            self.lines = { #self.room.players < 2 and _("Waiting for someone to join. You begin once they have.") or "" }
        elseif g.over then self.lines = { Screen_.overText(g) }
        elseif not M().begun(g) then
            self.lines = { self.touch and _("Tap one of your pits (the bottom row) to sow its stones to the right.")
                or _("Choose one of your pits (the bottom row) and press, to sow its stones to the right.") }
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

    --- The game drawn: (kept table, game) on your own; in a room, its banner and the board turned your way.
    function Page:game()
        if self.room then return { banner = Room().labels(self.room).banner }, Room().view(self.room) end
        return M().state(self.plugin)
    end

    --- What the keys go over: your pits with stones (while it's your turn), then the buttons.
    function Page:build()
        local g = select(2, self:game())
        local order = {}
        if (self.room and Room().myTurn(self.room)) or (not self.room and not g.over and g.turn == M().YOU) then
            for pit = 1, 6 do if g.pits[pit] > 0 then order[#order + 1] = { pit = pit } end end
        end
        order[#order + 1] = { button = "rules" }
        order[#order + 1] = { button = "new" }
        self.order = order
        if self.focus > #order then self.focus = #order end
        if self.focus < 1 then self.focus = 1 end
    end

    function Page:focused() return self.order[self.focus] end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local Ma = M()
        local m, g = self:game()
        local labels = self.room and Room().labels(self.room)
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        local thin = math.max(1, S(1))
        local GC = require("gzreader_gamecolour")
        bb:paintRect(x, y, W, H, white)
        -- the banner and the X
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("MANCALA"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local games = self:text(m.banner or T(_("Game %1 · won %2"), m.played or 1, m.wins or 0), Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
        games:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - games:getSize().h) / 2))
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
        local label_face = Font:getFace("smallinfofontbold", 13)
        local tl = self:text(labels and labels.top or T(_("THE COMPUTER · %1 in its store (left)"), g.pits[14]), label_face, W - L.margin * 2)
        tl:paintTo(bb, x + L.theirs_label.x, y + L.theirs_label.y)
        local turn = g.over and "" or (" · " .. _("your turn"))
        local ml = self:text(labels and labels.bottom or (T(_("YOU · %1 in your store (right)"), g.pits[7]) .. turn), label_face, W - L.margin * 2)
        ml:paintTo(bb, x + L.mine_label.x, y + L.mine_label.y)
        -- the board: a wooden plank on a colour screen
        local b = L.board
        bb:paintRoundedRect(x + b.x + S(3), y + b.y + S(3), b.w, b.h, shade(0.5), S(14))
        bb:paintRoundedRect(x + b.x, y + b.y, b.w, b.h, shade(0.14), S(14))
        GC.rounded(bb, x + b.x, y + b.y, b.w, b.h, "#e6c79c", nil, S(14))
        bb:paintBorder(x + b.x, y + b.y, b.w, b.h, math.max(2, S(2)), black, S(14))
        -- the stores
        local count_face = Font:getFace("smallinfofontbold", sizeFor(L.count_h * 0.8))
        local store_face = Font:getFace("smallinfofontbold", sizeFor(L.store[1].w * 0.42))
        for p = 1, 2 do
            local s = L.store[p]
            bb:paintRoundedRect(x + s.x, y + s.y, s.w, s.h, white, S(10))
            bb:paintBorder(x + s.x, y + s.y, s.w, s.h, thin, black, S(10))
            local n = g.pits[Ma.STORE[p]]
            local num = self:text(tostring(n), store_face, s.w - S(4))
            num:paintTo(bb, x + s.x + math.floor((s.w - num:getSize().w) / 2), y + s.y + S(6))
            local room = s.h - num:getSize().h - S(14)
            local side = math.min(s.w - S(6), room)
            if side > S(16) then
                drawStones(bb, x + s.x + math.floor((s.w - side) / 2), y + s.y + num:getSize().h + S(8) + math.floor((room - side) / 2), side, n, p)
            end
        end
        -- the pits
        local focus = self.keys and self:focused() or nil
        for pit, at in pairs(L.pits) do
            local r = math.floor(at.d / 2)
            local cx, cy = x + at.x + r, y + at.y + r
            fillDisc(bb, cx, cy, r, black)
            fillDisc(bb, cx, cy, r - math.max(2, S(2)), white)
            drawStones(bb, x + at.x, y + at.y, at.d, g.pits[pit], pit)
            local n = self:text(tostring(g.pits[pit]), count_face)
            n:paintTo(bb, cx - math.floor(n:getSize().w / 2), y + at.count_y + math.floor((L.count_h - n:getSize().h) / 2))
            if focus and focus.pit == pit then
                bb:paintBorder(x + at.x - S(5), y + at.y - S(5), at.d + S(10), at.d + S(10), math.max(3, S(3)), black, S(8))
            end
        end
        -- what just happened
        local note = table.concat(self.lines, "\n")
        if self.note and self.note ~= "" then note = self.note .. (note ~= "" and "\n" or "") .. note end
        if note ~= "" then
            local box = TextBoxWidget:new{ text = note, face = Font:getFace("smallinfofont", 13), width = L.notes.w, height = L.notes.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.notes.x, y + L.notes.y)
        end
        -- the buttons
        local function button(t, label, focused)
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if focused then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(label, Font:getFace("smallinfofontbold", 14), t.w - S(16), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        button(L.buttons.rules, _("Rules"), focus ~= nil and focus.button == "rules")
        button(L.buttons.new, self.room and _("Leave") or _("New game"), focus ~= nil and focus.button == "new")
        if self.keys then
            local hint = self:text(_("Left, Right: a pit · Press: sow · Down: the buttons · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
            hint:paintTo(bb, x + L.margin, y + L.hint_y)
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    -- (the game's news straight away, not waiting for the watcher's next answer)
    function Page:fetch()
        if not self.room then return end
        Room().fetch(self.plugin, self.room, function(data) if data then self:news(data) end end)
    end

    --- The hub's news for the game: the other's moves (and yours, back), who joined, the end.
    function Page:news(data)
        if not self.room or self.closed then return end
        local lines, loud = Room().take(self.plugin, self.room, data)
        if #lines > 0 then
            self.note = ""
            -- (the last few: a turn that goes again can be several moves)
            local from = math.max(1, #lines - 3)
            self.lines = {}
            for i = from, #lines do self.lines[#self.lines + 1] = lines[i] end
        end
        self:build()
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (the end: Play again, or another game with the same people: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "mancala", Room().view(self.room).over, data)
    end

    --- Sow from one of your pits; the computer answers (or, in a room, it goes to the hub).
    function Page:sow(pit)
        if self.room then
            self.note = _("Sowing…")
            self:redraw()
            Room().sow(self.plugin, self.room, pit, function(note)
                if self.closed then return end
                if note then self.note = note end
                self:fetch()
                self:redraw()
            end)
            return true
        end
        local Ma = M()
        local g = select(2, Ma.state(self.plugin))
        local out, why = Ma.play(self.plugin, pit)
        if not out then
            if why == "over" then self.note = _("The game is over. New game starts another.")
            elseif why == "empty" then self.note = _("That pit is empty.")
            elseif why == "not yours" then self.note = _("Your pits are the bottom row.")
            else self.note = "" end
            return self:redraw()
        end
        self.note = ""
        self.lines = Screen_.describe(out, g)
        self:build()
        self:redraw(g.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    --- Leave a game with someone: keep it for later, or give up.
    function Page:leave()
        if Room().view(self.room).over or #self.room.players < 2 then return self:onMaClose() end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onMaClose() end } },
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

    function Page:newGame(asked)
        if self.room then
            -- (a finished game with people: Play again, or another game with them)
            if self.again then return require("gzreader_gameagain").ask(self) end
            return self:leave()
        end
        if not asked then
            -- (on a device joined to a hub: on your own again, or with people on the hub?)
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "mancala", self, function() self:newGame(true) end)
            return true
        end
        local opening = select(3, M().deal(self.plugin))
        self.note, self.focus = "", 1
        self.lines = { #opening == 0 and _("A new game. You begin.") or _("A new game. The computer began.") }
        for _i, what in ipairs(opening) do self.lines[#self.lines + 1] = Screen_.moveText(what) end
        self:build()
        return self:redraw(true)
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Mancala: the rules"), text = Screen_.rules(), justified = false })
        return true
    end

    function Page:run(it)
        if not it then return true end
        if it.pit then return self:sow(it.pit) end
        if it.button == "rules" then return self:rules() end
        if it.button == "new" then return self:newGame() end
        return true
    end

    --- What's at a point: "close", { pit }, { button } or nil.
    function Page:at_(px, py)
        local L = self.L
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        for pit, at in pairs(L.pits) do
            local pad = math.floor((L.cell - at.d) / 2)
            if px >= at.x - pad and px < at.x + at.d + pad and py >= at.y - pad and py < at.y + at.d + pad then return { pit = pit } end
        end
        for id, t in pairs(L.buttons) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return { button = id } end
        end
    end

    function Page:onMaTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onMaClose() end
        return self:run(what)
    end

    function Page:onMaMove(side)
        local n = #self.order
        local f = self.focus
        local cur = self.order[f]
        if not cur then return true end
        local pits = n - 2
        if cur.pit then
            if side == "e" then f = f < pits and f + 1 or 1
            elseif side == "w" then f = f > 1 and f - 1 or pits
            elseif side == "s" then f = pits + 1 end
        else
            if side == "e" or side == "w" then f = (f == n) and n - 1 or n
            elseif side == "n" and pits > 0 then f = 1 end
        end
        if f ~= self.focus then
            self.focus = f
            self:redraw()
        end
        return true
    end

    function Page:onMaPress() return self:run(self:focused()) end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onMaHome() return require("gzreader_tabs").goHome(self) end

    function Page:onMaClose()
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

--- Open the mancala board. opts.on_close: called when it closes (the game board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local room = opts and opts.room
    if room then Room().reset(room) end -- (the game played again from its first event)
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, room = room }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    if room then
        self.watcher = HG().watch(plugin, room.id, 0, function(data) self:news(data) end)
        if require("gzreader_async").sync then self.watcher:tick(0) end
    end
    require("gzreader_log").info("game board: mancala opened", room and ("(game " .. room.id .. ")") or "")
    return self
end

return Screen_
