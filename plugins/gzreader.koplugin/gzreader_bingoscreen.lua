--[[--
The bingo hall: the game board's bingo (gzreader_bingo.lua), drawn.

The caller's ball at the top (the number just called, how many have been,
the five before it), your card under it (B I N G O over five rows; a daubed
square is a black counter with its number in white; the middle is free),
and two buttons: Call the next ball, New game.

- Touch: tap Call, tap a square to daub it, the X to close.
- Keys: the 5-way moves over the card and the buttons, Press daubs or
  presses; with a keyboard N calls the next ball; Back closes.

A square whose number hasn't been called can't be daubed (a line says so).
Five in a line: BINGO, with how many calls it took and your best.

With people on the device hub (opts.room: gzreader_bingoroom.lua) the hall
is a room's: the hub draws the balls (everyone presses Ready, and the hub
starts calling once all are; in an older room anyone presses Start
calling), your card comes from the room's seed, a line is claimed for
everyone to check, and Leave takes the place of New game (the room stays;
you can come back to it). Whoever made the room has a third button, the
call time ("Call time: 8 s"): how often a ball comes, before it starts and
while it's on. The room's news comes from the hub while the hall is open.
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
local function B() return require("gzreader_bingo") end
local function Room() return require("gzreader_bingoroom") end
local function HG() return require("gzreader_hubgames") end

--- What the hall says under the ball: { count, earlier, note }.
function Screen_.lines(b, note)
    local Bingo = B()
    local called = Bingo.calledBalls(b)
    local earlier = {}
    for i = #called - 1, math.max(1, #called - 5), -1 do earlier[#earlier + 1] = Bingo.name(called[i]) end
    local count
    if b.won then
        count = T(_("BINGO! In %1."), Bingo.calls(b.won))
        if b.best then count = count .. " " .. T(_("Your best: %1."), Bingo.calls(b.best)) end
    elseif #called == 0 then
        count = _("Call the first ball to begin.")
    else
        count = T(_("Ball %1 of %2"), #called, Bingo.BALLS)
    end
    return {
        count = count,
        earlier = #earlier > 0 and (_("Before it: ") .. table.concat(earlier, " · ")) or "",
        note = note or "",
    }
end

--- Where everything is on a screen of w × h (px: 160-dpi pixels to the screen's):
--- { ball = { x, y, d }, text = { x, y, w }, head = { x, y, w, h }, cell, grid = { x, y }, buttons = { call, new },
--- paced = { call, pace, new } (the three a room's maker has: its call time between) }.
function Screen_.layout(w, h, px)
    local margin = px(14)
    local top = px(52)
    local buttons_h = px(56)
    local ball_d = math.min(math.floor(h * 0.17), math.floor(w * 0.3))
    local head_h = px(34)
    local grid_top = top + ball_d + px(18)
    local room_h = h - grid_top - head_h - buttons_h - px(30)
    local cell = math.floor(math.min((w - margin * 2) / 5, room_h / 5))
    local grid_w = cell * 5
    local gx = math.floor((w - grid_w) / 2)
    local by = grid_top + head_h + cell * 5 + px(14)
    local call_w = math.floor(grid_w * 0.62)
    local gap = px(10)
    local call3, pace3 = math.floor(grid_w * 0.42), math.floor(grid_w * 0.32)
    return {
        margin = margin, top = top, cell = cell,
        ball = { x = gx, y = top, d = ball_d },
        text = { x = gx + ball_d + px(14), y = top, w = grid_w - ball_d - px(14) },
        head = { x = gx, y = grid_top, w = grid_w, h = head_h },
        grid = { x = gx, y = grid_top + head_h },
        buttons = {
            call = { x = gx, y = by, w = call_w, h = buttons_h },
            new = { x = gx + call_w + px(10), y = by, w = grid_w - call_w - px(10), h = buttons_h },
        },
        paced = {
            call = { x = gx, y = by, w = call3, h = buttons_h },
            pace = { x = gx + call3 + gap, y = by, w = pace3, h = buttons_h },
            new = { x = gx + call3 + pace3 + gap * 2, y = by, w = grid_w - call3 - pace3 - gap * 2, h = buttons_h },
        },
        fits = cell >= px(40),
    }
end

local Page

local function pageClass()
    if Page then return Page end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local Screen = Device.screen
    local S = function(n) return Screen:scaleBySize(n) end
    local function shade(v) return Blitbuffer.gray(v) end
    local function sizeFor(px) return math.max(5, math.floor(px * 160 / Screen:getDPI() + 0.5)) end

    Page = InputContainer:extend{ covers_fullscreen = true, name = "bingo" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.focus = 26 -- (the Call button)
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                BgClose = { { g.Back } },
                BgHome = { { "Home" } },
                BgUp = { { "Up" }, event = "BgMove", args = "n" },
                BgDown = { { "Down" }, event = "BgMove", args = "s" },
                BgLeft = { { "Left" }, event = "BgMove", args = "w" },
                BgRight = { { "Right" }, event = "BgMove", args = "e" },
                BgPress = { { "Press" } },
            }
            if Device:hasKeyboard() then self.key_events.BgCall = { { "N" } } end
        end
        if self.touch then
            self.ges_events = { BgTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S)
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

    --- The buttons under the card, left to right: { id, t (where) }: Call (26), the call time (28: a room's maker), New game or Leave (27).
    function Page:buttonRow(v)
        local L = self.L
        if (v or self:view()).pace then
            return { { id = 26, t = L.paced.call }, { id = 28, t = L.paced.pace }, { id = 27, t = L.paced.new } }
        end
        return { { id = 26, t = L.buttons.call }, { id = 27, t = L.buttons.new } }
    end

    --- Square `sq`'s place on the screen.
    function Page:squareAt(sq)
        local L = self.L
        return L.grid.x + ((sq - 1) % 5) * L.cell, L.grid.y + math.floor((sq - 1) / 5) * L.cell
    end

    --- What's drawn, from the game on your own or the room's.
    function Page:view()
        local Bingo = B()
        if self.room then
            local r = self.room
            local lines = Room().lines(r)
            local can_call, call_label = Room().callButton(r)
            local note = self.note and self.note ~= "" and self.note or lines.hint or ""
            return { card = r.card, marks = r.marks, called = r.calls, won = r.winner ~= nil, banner = lines.banner,
                lines = { count = lines.count, earlier = lines.earlier, note = note },
                can_call = can_call, call_label = call_label, second = _("Leave"),
                -- (whoever made the room: its call time, on a button of its own)
                pace = Room().mayPace(r) and T(_("Call time: %1 s"), r.every) or nil }
        end
        local b = Bingo.state(self.plugin)
        return { card = b.card, marks = b.marks, called = Bingo.calledBalls(b), won = b.won, banner = T(_("Game %1 · won %2"), b.played or 1, b.wins or 0),
            lines = Screen_.lines(b, self.note), can_call = not b.won and b.called < Bingo.BALLS, second = _("New game") }
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local Bingo = B()
        local v = self:view()
        local b = { card = v.card, marks = v.marks, won = v.won }
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
        bb:paintRect(x, y, W, H, white)
        -- the banner and the X
        local banner_h = S(40)
        bb:paintRect(x, y, W, banner_h, black)
        local title = self:text(_("BINGO"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((banner_h - title:getSize().h) / 2))
        local games = self:text(v.banner, Font:getFace("smallinfofont", 12), W - S(160) - title:getSize().w, white)
        games:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((banner_h - games:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            self.close = { x = W - L.margin - d, y = math.floor((banner_h - d) / 2), d = d }
            local cx, cy, r = x + self.close.x + math.floor(d / 2), y + self.close.y + math.floor(d / 2), math.floor(d / 2)
            fillDisc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
        end
        -- the caller's ball
        local called = v.called
        local last = called[#called]
        local ball = L.ball
        local r = math.floor(ball.d / 2)
        local bx, by = x + ball.x + r, y + ball.y + r
        -- (on a colour screen the ball has its column's colour: B blue, I red, N grey, G green, O orange)
        local GC = require("gzreader_gamecolour")
        fillDisc(bb, bx + S(3), by + S(3), r, shade(0.5))
        fillDisc(bb, bx, by, r, last and (GC.ink(GC.BALLS[math.floor((last - 1) / 15) + 1]) or black) or shade(0.2))
        fillDisc(bb, bx, by, math.floor(r * 0.72), white)
        fillDisc(bb, bx, by, math.floor(r * 0.72), black, math.max(1, S(1)))
        if last then
            local letter = self:text(Bingo.LETTERS[math.floor((last - 1) / 15) + 1], Font:getFace("smallinfofontbold", sizeFor(r * 0.34)))
            local number = self:text(tostring(last), Font:getFace("smallinfofontbold", sizeFor(r * 0.6)))
            local total = letter:getSize().h + number:getSize().h - S(4)
            letter:paintTo(bb, bx - math.floor(letter:getSize().w / 2), by - math.floor(total / 2))
            number:paintTo(bb, bx - math.floor(number:getSize().w / 2), by - math.floor(total / 2) + letter:getSize().h - S(4))
        else
            local q = self:text("?", Font:getFace("smallinfofontbold", sizeFor(r * 0.7)), nil, shade(0.5))
            q:paintTo(bb, bx - math.floor(q:getSize().w / 2), by - math.floor(q:getSize().h / 2))
        end
        -- what the caller says
        local lines = v.lines
        local tx, ty = x + L.text.x, y + L.text.y + S(6)
        local count = self:text(lines.count, Font:getFace("smallinfofontbold", b.won and 13 or 14), L.text.w)
        count:paintTo(bb, tx, ty)
        ty = ty + count:getSize().h + S(8)
        local earlier = self:text(lines.earlier, Font:getFace("smallinfofont", 13), L.text.w)
        earlier:paintTo(bb, tx, ty)
        ty = ty + earlier:getSize().h + S(8)
        local note = self:text(lines.note, Font:getFace("smallinfofont", 13), L.text.w)
        note:paintTo(bb, tx, ty)
        -- the card: B I N G O
        local c = L.cell
        bb:paintRect(x + L.head.x, y + L.head.y, L.head.w, L.head.h, black)
        for col = 1, 5 do
            local l = self:text(Bingo.LETTERS[col], Font:getFace("smallinfofontbold", sizeFor(L.head.h * 0.62)), nil, white)
            l:paintTo(bb, x + L.head.x + (col - 1) * c + math.floor((c - l:getSize().w) / 2), y + L.head.y + math.floor((L.head.h - l:getSize().h) / 2))
        end
        local won_line = {}
        for _i, sq in ipairs(b.won and Bingo.line(b.marks) or {}) do won_line[sq] = true end
        local num_face = Font:getFace("smallinfofontbold", sizeFor(c * 0.36))
        local free_face = Font:getFace("smallinfofontbold", sizeFor(c * 0.2))
        for sq = 1, 25 do
            local sx, sy = self:squareAt(sq)
            sx, sy = x + sx, y + sy
            bb:paintRect(sx, sy, c, c, white)
            if won_line[sq] then GC.rect(bb, sx, sy, c, c, GC.YELLOW, shade(0.25)) end
            bb:paintBorder(sx, sy, c + 1, c + 1, math.max(1, S(1)), black)
            local daubed = b.marks:sub(sq, sq) == "1"
            local n = b.card[sq]
            if daubed then
                GC.circle(bb, sx + math.floor(c / 2), sy + math.floor(c / 2), math.floor(c * 0.4), GC.RED, black)
            end
            local label = n == 0 and self:text(_("FREE"), free_face, c - S(6), white)
                or self:text(tostring(n), num_face, c - S(6), daubed and white or black)
            label:paintTo(bb, sx + math.floor((c - label:getSize().w) / 2), sy + math.floor((c - label:getSize().h) / 2))
            if self.focus == sq and not self.touch then
                bb:paintBorder(sx + S(2), sy + S(2), c - S(3), c - S(3), math.max(3, S(3)), daubed and shade(0.5) or black)
            end
        end
        -- the buttons
        local function button(t, label, enabled, focused)
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, enabled and black or shade(0.35), S(8))
            if focused then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(label, Font:getFace("smallinfofontbold", 14), t.w - S(16), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        local call_label = v.call_label or _("Call the next ball")
        if Device:hasKeyboard() and v.can_call then call_label = call_label .. " (N)" end
        for _i, it in ipairs(self:buttonRow(v)) do
            local focused = self.focus == it.id and not self.touch
            if it.id == 26 then button(it.t, call_label, v.can_call, focused)
            elseif it.id == 28 then button(it.t, v.pace, true, focused)
            else button(it.t, v.second, true, focused) end
        end
    end

    function Page:redraw()
        UIManager:setDirty(self, "ui")
        return true
    end

    -- (the room's news straight away, not waiting for the watcher's next answer)
    function Page:fetch()
        if not self.room then return end
        Room().fetch(self.plugin, self.room, function(data) if data then self:news(data) end end)
    end

    --- The hub's news for the room.
    function Page:news(data)
        if not self.room or self.closed then return end
        local note, loud = Room().take(self.plugin, self.room, data)
        if note then self.note = note end
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (the end: Play again, or another game with the same people: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "bingo", self.room.winner ~= nil or self.room.state == "over", data)
    end

    function Page:call()
        local Bingo = B()
        if self.room then
            local r = self.room
            if not Room().callButton(r) then return true end -- (a room the hub calls by itself: only to begin)
            if Room().mayStart(r) then
                -- (Start anyway, whoever made the room: asked first, naming who it won't wait for)
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = T(_("Start calling now, without waiting for %1?\n\nWhoever was asked can still come in after it starts."), Room().notYet(r)),
                    ok_text = _("Start calling"),
                    cancel_text = _("Wait"),
                    ok_callback = function()
                        if self.closed then return end
                        self.note = _("Starting…")
                        self:redraw()
                        Room().startAnyway(self.plugin, r, function(note)
                            if self.closed then return end
                            if note then self.note = note end
                            self:fetch()
                            self:redraw()
                        end)
                    end,
                })
                return true
            end
            if r.readying and r.every and #r.calls == 0 then
                -- (Ready: the hub calls the first ball once everyone is)
                self.note = _("Telling the others…")
                self:redraw()
                Room().readyUp(self.plugin, r, function(note)
                    if self.closed then return end
                    if note then self.note = note end
                    self:fetch()
                    self:redraw()
                end)
                return true
            end
            self.note = _("Calling…")
            self:redraw()
            Room().callNext(self.plugin, r, function(note)
                if self.closed then return end
                if note then self.note = note end
                self:fetch()
                self:redraw()
            end)
            return true
        end
        local n = Bingo.call(self.plugin)
        local b = Bingo.state(self.plugin)
        if n then
            self.note = ""
        elseif b.won then
            self.note = _("New game deals another card.")
        else
            self.note = _("Every ball has been called.")
        end
        return self:redraw()
    end

    --- Whoever made the room: how often a ball comes, before it starts and while it's on.
    function Page:pace()
        local r = self.room
        if not (r and Room().mayPace(r)) then return true end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        local rows, row = {}, {}
        for _i, n in ipairs(Room().EVERY_CHOICES) do
            row[#row + 1] = { text = (n == r.every and "\u{2713} " or "") .. T(_("%1 s"), n), callback = function()
                UIManager:close(dialog)
                if n == r.every then return end
                self.note = _("Telling the others…")
                self:redraw()
                Room().setEvery(self.plugin, r, n, function(note)
                    if self.closed then return end
                    self.note = note
                    self:fetch()
                    self:redraw()
                end)
            end }
            if #row == 4 then rows[#rows + 1], row = row, {} end
        end
        if #row > 0 then rows[#rows + 1] = row end
        rows[#rows + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
        dialog = ButtonDialog:new{ title = _("Call time: a ball every…"), title_align = "center", buttons = rows }
        UIManager:show(dialog)
        return true
    end

    function Page:daub(sq)
        local Bingo = B()
        if self.room then
            self.note = Room().daubAndClaim(self.plugin, self.room, sq, function() if not self.closed then self:fetch() end end)
            return self:redraw()
        end
        local b = Bingo.state(self.plugin)
        local what, new = Bingo.daub(self.plugin, sq)
        if what == "not called" then
            self.note = T(_("%1 hasn't been called."), Bingo.name(b.card[sq]))
        elseif what == "over" then
            self.note = _("New game deals another card.")
        else
            self.note = ""
        end
        self:redraw()
        if what == "bingo" then
            UIManager:setDirty(self, "flashui")
            if type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
        end
        return true
    end

    function Page:newGame(asked)
        if self.room then
            -- (a finished game with people: Play again, or another game with them)
            if self.again then return require("gzreader_gameagain").ask(self) end
            return self:onBgClose() -- (Leave: the room stays, to come back to)
        end
        if not asked then
            -- (on a device joined to a hub: on your own again, or with people on the hub?)
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "bingo", self, function() self:newGame(true) end)
            return true
        end
        B().deal(self.plugin)
        self.note = ""
        self.focus = 26
        UIManager:setDirty(self, "flashui")
        return true
    end

    --- What's at a point: "close", a square (1..25), 26 (Call), 27 (New game or Leave) or 28 (the call time).
    function Page:at_(px, py)
        local L = self.L
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        local gx, gy = px - L.grid.x, py - L.grid.y
        if gx >= 0 and gy >= 0 and gx < L.cell * 5 and gy < L.cell * 5 then
            return math.floor(gy / L.cell) * 5 + math.floor(gx / L.cell) + 1
        end
        for _i, it in ipairs(self:buttonRow()) do
            local t = it.t
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return it.id end
        end
    end

    function Page:run(what)
        if what == 26 then return self:call() end
        if what == 27 then return self:newGame() end
        if what == 28 then return self:pace() end
        if type(what) == "number" then return self:daub(what) end
        return true
    end

    function Page:onBgTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onBgClose() end
        return self:run(what)
    end

    function Page:onBgMove(side)
        local f = self.focus
        local row_ = self:buttonRow()
        local at = 0
        for i, it in ipairs(row_) do if it.id == f then at = i end end
        if f <= 25 then
            local row, col = math.floor((f - 1) / 5), (f - 1) % 5
            if side == "e" and col < 4 then f = f + 1
            elseif side == "w" and col > 0 then f = f - 1
            elseif side == "n" and row > 0 then f = f - 5
            elseif side == "s" and row < 4 then f = f + 5
            elseif side == "s" then
                -- (the button under the square's middle)
                local mid = self.L.grid.x + col * self.L.cell + math.floor(self.L.cell / 2)
                f = row_[#row_].id
                for _i, it in ipairs(row_) do if mid < it.t.x + it.t.w then f = it.id; break end end
            end
        elseif at == 0 then f = 26 -- (the call time went: the game is over)
        elseif side == "n" then
            -- (the square over the button's middle)
            local t = row_[at].t
            local col = math.floor((t.x + t.w / 2 - self.L.grid.x) / self.L.cell)
            f = 21 + math.max(0, math.min(4, col))
        elseif side == "e" and at < #row_ then f = row_[at + 1].id
        elseif side == "w" and at > 1 then f = row_[at - 1].id end
        if f ~= self.focus then
            self.focus = f
            self:redraw()
        end
        return true
    end

    function Page:onBgPress() return self:run(self.focus) end
    function Page:onBgCall() return self:call() end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onBgHome() return require("gzreader_tabs").goHome(self) end

    function Page:onBgClose()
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

--- Open the bingo hall. opts.on_close: called when it closes (the board draws itself again).
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local room = opts and opts.room
    local self = pageClass():new{ plugin = plugin, on_close = opts and opts.on_close, room = room }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    if room then
        -- (from the room's first event: the balls, who joined, who's ready and the claims, in the hub's order)
        room.seq, room.calls, room.ready = 0, {}, {}
        self.watcher = HG().watch(plugin, room.id, 0, function(data) self:news(data) end)
        if require("gzreader_async").sync then self.watcher:tick(0) end
    end
    require("gzreader_log").info("game board: bingo opened", room and ("(room " .. room.id .. ")") or "")
    return self
end

return Screen_
