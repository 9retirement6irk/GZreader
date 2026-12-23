--[[--
The game board's Friends and Your online games, as cards (the owner,
2026-11-30: "The Friends and Your online games screens are plain lists,
not the card style of the mockup"; the mockup: the Design canvas "Game
board: trophies, scores and friends", boards 4 and 5). The data and the
actions are gzreader_gamefriends.lua's; this draws them.

- Friends: the invites to you as cards (who, which game, how long ago,
  Play and Not now), the ones you sent (Cancel invite); then each friend:
  their initial in a circle (dashed for a guest), the games waiting on
  you and on them, your wins against them, and Invite.
- Your games (one game's, or all): tabs Your turn, Their turn, Finished;
  each game a card with its mini board (the squares with a tile, from its
  glance), who's in it, whose turn, the scores, how long ago; invites to
  you among Your turn; New game with friends at the bottom.

Touch: tap a card or its buttons, the tabs, ‹ › or swipe for pages. Keys:
Up/Down choose a card, Press opens it, Left/Right pages, Back closes.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local function GF() return require("gzreader_gamefriends") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboardscreen") end

local Cards = {}

--- Cards a page holds: how many fit in `room` of height `card_h` with `gap`.
function Cards.perPage(room, card_h, gap)
    return math.max(1, math.floor((room + gap) / (card_h + gap)))
end

local Screen

local function screenClass()
    if Screen then return Screen end
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local DScreen = Device.screen
    local S = function(n) return DScreen:scaleBySize(n) end
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    local function grey(v) return Blitbuffer.gray(v) end

    Screen = InputContainer:extend{ covers_fullscreen = true, name = "gz_friends" }

    function Screen:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = DScreen:getWidth(), h = DScreen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.tab = self.tab or "yours"
        self.page, self.focus = 1, 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                FcClose = { { g.Back } },
                FcPrev = { { "Left" }, event = "FcTurn", args = -1 },
                FcNext = { { "Right" }, event = "FcTurn", args = 1 },
                FcUp = { { "Up" }, event = "FcMove", args = -1 },
                FcDown = { { "Down" }, event = "FcMove", args = 1 },
                FcPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = {
                FcTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
                FcSwipe = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
            }
        end
        self.widgets = {}
        self:build()
    end

    function Screen:free()
        for _i, w in ipairs(self.widgets or {}) do if w.free then w:free() end end
        self.widgets = {}
    end

    Screen.FONT = { title = 20, name = 16, bold = 13, mid = 13, small = 11 }

    function Screen:text(str, f, max_w, fg)
        local w = TextWidget:new{ text = str, face = f, max_width = max_w, fgcolor = fg }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    --- The rows of this screen: { kind = "head"|"invite"|"sent"|"friend"|"game"|"note", … } with what each says and does.
    function Screen:rows()
        local sorted, people = self.sorted, self.people
        local out = {}
        if self.mode == "friends" then
            if #sorted.invites + #sorted.sent > 0 then out[#out + 1] = { kind = "head", text = _("INVITES"), right = T(_("%1 for you · %2 you sent"), #sorted.invites, #sorted.sent) } end
            for _i, g in ipairs(sorted.invites) do out[#out + 1] = { kind = "invite", g = g } end
            for _i, g in ipairs(sorted.sent) do out[#out + 1] = { kind = "sent", g = g } end
            local guests = 0
            for _i, p in ipairs(people) do if p.guest then guests = guests + 1 end end
            out[#out + 1] = { kind = "head", text = _("FRIENDS"), right = guests > 0 and T(_("%1 people · %2 guests"), #people - guests, guests) or (#people == 1 and _("1 person") or T(_("%1 people"), #people)) }
            for _i, p in ipairs(people) do out[#out + 1] = { kind = "friend", p = p } end
            if #people == 0 then out[#out + 1] = { kind = "note", text = _("Nobody else is on your hub yet. Add people on the hub's Users page, or hand this Kindle to a friend.") } end
        else
            local list = self.tab == "yours" and sorted.yours or self.tab == "theirs" and sorted.theirs or sorted.done
            if self.tab == "yours" then for _i, g in ipairs(sorted.invites) do out[#out + 1] = { kind = "invite", g = g } end end
            for _i, g in ipairs(list) do out[#out + 1] = { kind = "game", g = g } end
            if #out == 0 then
                out[#out + 1] = { kind = "note", text = self.tab == "yours" and _("Nothing waiting on you.") or self.tab == "theirs" and _("Nothing waiting on anyone else.") or _("No games finished lately.") }
            end
        end
        return out
    end

    function Screen:build()
        self:free()
        local W, H = self.dimen.w, self.dimen.h
        local m = S(14)
        local me = self.me
        self.draw, self.hits, self.cards = {}, {}, {}
        local function add(d) self.draw[#self.draw + 1] = d; return d end
        local function hit(x, y, w, h, run, card) self.hits[#self.hits + 1] = { x = x, y = y, w = w, h = h, run = run, card = card } end
        -- (sizes to read at arm's length: at 8 to 11 the names and lines were tiny on a Scribe; the owner, 2026-12-14)
        local title_face = Font:getFace("smallinfofontbold", Screen.FONT.title)
        local bold = Font:getFace("smallinfofontbold", Screen.FONT.bold)
        local name_face = Font:getFace("smallinfofontbold", Screen.FONT.name)
        local small = Font:getFace("smallinfofont", Screen.FONT.small)
        local mid = Font:getFace("smallinfofont", Screen.FONT.mid)
        -- the bar on top: black, the title, how many
        local bar_h = math.max(S(44), self:text("Ag", title_face):getSize().h + S(16))
        local title = self.mode == "friends" and _("Friends") or (self.kind == "challenge" and _("YOUR CHALLENGES"))
            or (self.kind and Board().gameName(self.kind):upper() or _("YOUR GAMES"))
        local count = self.mode == "friends" and _("on your hub")
            or T(_("%1 games · %2 invites"), #self.sorted.yours + #self.sorted.theirs, #self.sorted.invites)
        add({ kind = "bar", h = bar_h, title = self:text(title, title_face, W - m * 4 - S(120), white), right = self:text(count, small, S(220), white) })
        if self.touch then hit(W - bar_h - m, 0, bar_h + m, bar_h, function() return self:onFcClose() end) end
        local y = bar_h
        -- the tabs (Your games)
        if self.mode == "games" then
            local defs = { { "yours", T(_("Your turn (%1)"), #self.sorted.yours + #self.sorted.invites) }, { "theirs", T(_("Their turn (%1)"), #self.sorted.theirs) }, { "done", _("Finished") } }
            local tw = math.floor(W / 3)
            local th = math.max(S(40), self:text("Ag", bold):getSize().h + S(18))
            local tabs = {}
            for i, d in ipairs(defs) do
                local x = (i - 1) * tw
                tabs[i] = { x = x, w = i == 3 and W - x or tw, label = self:text(d[2], d[1] == self.tab and bold or mid, tw - S(8)), on = d[1] == self.tab }
                hit(x, y, tabs[i].w, th, function() self.tab, self.page, self.focus = d[1], 1, 1; return self:rebuild() end)
            end
            add({ kind = "tabs", y = y, h = th, tabs = tabs })
            y = y + th
        end
        -- the bottom: New game with friends, Close (touch); a hint (keys)
        local foot_h = self.touch and math.max(S(52), self:text("Ag", bold):getSize().h + S(24)) or (self:text("Ag", small):getSize().h + S(10))
        local foot = { kind = "foot", h = foot_h, buttons = {} }
        if self.touch then
            local defs
            if self.mode == "friends" then
                defs = { { _("Your games"), function() return self:switch("games") end, false }, { _("Close"), function() return self:onFcClose() end, false } }
            else
                defs = { { _("Friends"), function() return self:switch("friends") end, false } }
                -- (a challenge is started from its puzzle's menu: Challenge friends…)
                if self.kind and self.kind ~= "challenge" then defs[#defs + 1] = { _("New game with friends"), function() return self:newGame() end, true } end
                defs[#defs + 1] = { _("Close"), function() return self:onFcClose() end, false }
            end
            local gap = S(8)
            local bw = math.floor((W - m * 2 - gap * (#defs - 1)) / #defs)
            for i, d in ipairs(defs) do
                local bx = m + (i - 1) * (bw + gap)
                foot.buttons[i] = { x = bx, w = bw, dark = d[3], label = self:text(d[1], bold, bw - S(10), d[3] and white or nil) }
                hit(bx, H - foot_h + S(6), bw, foot_h - S(12), d[2])
            end
        else
            -- (Press on a game you're in asks: open it, leave it, or (yours to close) close it)
            foot.hint = self:text(self.mode == "games" and _("Up/Down: choose · Press: open or leave a game · Left/Right: pages · Back: close")
                or _("Up/Down: choose · Press: open · Left/Right: pages · Back: close"), small, W - m * 2)
        end
        add(foot)
        -- the cards
        local rows = self:rows()
        local top = y + S(10)
        local bottom = H - foot_h - S(6)
        local pager_h = S(36)
        local name_h = self:text("Ag", name_face):getSize().h
        local line_h = self:text("Ag", mid):getSize().h
        local heights = {
            head = self:text("Ag", bold):getSize().h + S(12),
            invite = name_h + line_h + S(30),
            sent = math.max(S(44), line_h * 2 + S(16)),
            friend = name_h + line_h * 2 + S(26),
            game = math.max(S(84), name_h + line_h * 2 + S(28)),
            note = line_h * 3 + S(16),
        }
        -- pages: as many rows as fit
        local pages, cur, used = {}, {}, 0
        local room = bottom - top - pager_h
        for _i, r in ipairs(rows) do
            local h = heights[r.kind] + S(8)
            if used + h > room and #cur > 0 then pages[#pages + 1] = cur; cur, used = {}, 0 end
            cur[#cur + 1] = r
            used = used + h
        end
        pages[#pages + 1] = cur
        self.pages_n = #pages
        if self.page > #pages then self.page = #pages end
        local cy = top
        for _i, r in ipairs(pages[self.page]) do
            local h = heights[r.kind]
            local d = { kind = r.kind, x = m, y = cy, w = W - m * 2, h = h }
            if r.kind == "head" then
                d.label, d.right = self:text(r.text, bold), self:text(r.right or "", small, S(300))
            elseif r.kind == "note" then
                d.lines = self:text(r.text, mid, d.w - S(16))
            elseif r.kind == "invite" then
                local g = r.g
                d.initial = self:text(HG().name(g.by):sub(1, 1):upper(), name_face, nil, white)
                local said = g.challenge and T(_("%1 challenges you: %2"), HG().name(g.by), Board().gameName(g.challenge.game))
                    or T(_("%1 invites you to %2"), HG().name(g.by), Board().gameName(g.kind))
                d.name = self:text(said, name_face, d.w - S(236))
                local bits = { T(_("%1 players"), #g.players + #g.invited) }
                if g.challenge then bits[1] = tostring(g.challenge.title or "") .. " · " .. _("fastest wins") end
                if g.pace then bits[#bits + 1] = T(_("a turn within %1"), GF().paceText(g.pace)) end
                bits[#bits + 1] = GF().ago(g.updated)
                d.line = self:text(table.concat(bits, " · "), small, d.w - S(236))
                d.play = { label = self:text(_("Play"), bold, nil, white), dark = true }
                d.no = { label = self:text(_("Not now"), bold) }
                local bw, bh = S(112), math.floor((h - S(20)) / 2)
                d.play.x, d.play.y, d.play.w, d.play.h = d.x + d.w - bw - S(10), d.y + S(8), bw, bh
                d.no.x, d.no.y, d.no.w, d.no.h = d.play.x, d.play.y + bh + S(4), bw, bh
                hit(d.play.x, d.play.y, bw, bh, function() return self:act("play", g) end)
                hit(d.no.x, d.no.y, bw, bh, function() return self:act("no", g) end)
                self.cards[#self.cards + 1] = { d = d, run = function() return GF().answer(self.plugin, g, function() self:reload() end) end }
                hit(d.x, d.y, d.w - bw - S(16), h, self.cards[#self.cards].run)
            elseif r.kind == "sent" then
                local g = r.g
                -- (someone without a Kindle among those asked: their link's QR code again, gzreader_gamefriends.lua)
                local guest
                for _j, p in ipairs(self.people or {}) do
                    for _k, who in ipairs(g.invited) do if p.guest and p.id == who and not guest then guest = who end end
                end
                -- the card's keys, from the right: Cancel invite (yours), Show code (your code for people without a
                -- Kindle, while it works and a seat is free), QR code (a guest asked)
                local asked = g.by == me and #g.invited > 0
                local keys = {}
                if asked then keys[#keys + 1] = { id = "cancel", text = _("Cancel invite"), w = S(164) } end
                if g.code then keys[#keys + 1] = { id = "code", text = _("Show code"), w = S(140) } end
                if guest then keys[#keys + 1] = { id = "qr", text = _("QR code"), w = S(118) } end
                local keys_w = 0
                for _j, k in ipairs(keys) do keys_w = keys_w + k.w + S(4) end
                d.line = self:text(asked and T(_("You invited %1 to %2 · waiting for them to say yes"), HG().namesOf(g.invited), Board().gameName(g.kind))
                    or T(_("%1 · waiting for people without a Kindle to join"), Board().gameName(g.kind)), mid, d.w - S(32) - keys_w)
                d.keys = {}
                local kx = d.x + d.w - S(4)
                for _j, k in ipairs(keys) do
                    kx = kx - k.w
                    local b = { label = self:text(k.text, bold), x = kx, y = d.y + S(6), w = k.w, h = h - S(12), id = k.id }
                    d.keys[#d.keys + 1] = b
                    hit(b.x, b.y, b.w, b.h, function() return self:act(b.id, g, guest) end)
                    kx = kx - S(4)
                end
                local first = keys[1] and keys[1].id
                self.cards[#self.cards + 1] = { d = d, run = function() return first and self:act(first, g, guest) end }
            elseif r.kind == "friend" then
                local p = r.p
                d.guest = p.guest
                d.initial = self:text(p.name:sub(1, 1):upper(), name_face, nil, (not p.guest) and white or nil)
                d.name = self:text(p.name .. (p.guest and ("  · " .. _("a guest")) or ""), name_face, d.w - S(204))
                d.line = self:text(GF().personLine(p), mid, d.w - S(204))
                d.bold_line = p.yours + p.asked_you > 0
                local rec = GF().recordText(p)
                d.record = rec and self:text(rec, small, d.w - S(204)) or nil
                d.invite = { label = self:text(_("Invite"), bold) }
                local bw = S(108)
                d.invite.x, d.invite.y, d.invite.w, d.invite.h = d.x + d.w - bw - S(10), d.y + math.floor((h - S(44)) / 2), bw, S(44)
                local run = function() return self:invite(p) end
                hit(d.invite.x, d.invite.y, bw, S(44), run)
                hit(d.x, d.y, d.w - bw - S(14), h, run)
                self.cards[#self.cards + 1] = { d = d, run = run }
            elseif r.kind == "game" then
                local g = r.g
                -- (yours to play: your turn, or a game without turns that waits on you: gzreader_gamefriends.lua)
                local waits = #g.players >= 2 and GF().waitsOn(g, me)
                d.mine = (g.turn == me or waits) and g.state ~= "over"
                d.board = GF().board(g)
                local others = HG().namesOf(g.players, me)
                if others == "" and #g.invited > 0 then others = HG().namesOf(g.invited) end
                local kind_name = g.challenge and T(_("%1 challenge"), Board().gameName(g.challenge.game)) or Board().gameName(g.kind)
                local who = self.kind and self.kind ~= "challenge" and (others ~= "" and others or _("Nobody yet")) or (kind_name .. (others ~= "" and (" · " .. others) or ""))
                -- (Leave game, on a game you're in that's still on: forfeit, or out of a room; and Close game, on one
                -- that's yours to close with nobody else in it, or with no leaving it. The hub says which. A key on
                -- the card where the screen is touched; with keys, Press asks: gzreader_gamefriends.lua)
                local key = GF().cardKey(g)
                d.game = g.id -- (which game the card is: for the tours)
                local close_w = key and self.touch and S(126) or 0
                d.name = self:text(who, name_face, d.w - S(200) - close_w)
                local state
                if g.state == "over" then
                    local o = GF().outcome(g, me)
                    state = o == "solved" and _("Solved") or o == "won" and _("Won") or o == "lost" and _("Lost") or o == "draw" and _("A draw") or o == "closed" and _("Closed") or _("Over")
                elseif #g.invited > 0 and g.by == me then state = _("Invited")
                elseif g.turn == me and #g.players >= 2 then state = _("Your turn")
                elseif waits then state = _("Your turn")
                elseif #g.players < 2 then state = _("Waiting")
                elseif g.turn then state = T(_("%1's turn"), HG().name(g.turn))
                elseif GF().waitingFor(g, me) ~= "" then state = T(_("Waiting for %1"), GF().waitingFor(g, me)) end
                if g.challenge and g.state ~= "over" then
                    -- (no turns: your go till your time's in)
                    local c = g.challenge
                    local sent = false
                    for _j, w in ipairs(type(c.results) == "table" and c.results or {}) do if tonumber(w) == me then sent = true end end
                    state = sent and T(_("%1 of %2 done"), #c.results, #g.players + #g.invited) or _("Your go")
                    d.mine = not sent
                end
                if g.late and g.state ~= "over" then state = (state or "") .. " · " .. _("late") end
                d.pill_dark = d.mine or (g.state == "over" and GF().outcome(g, me) == "won")
                d.pill = state and self:text(state:upper(), small, S(210), d.pill_dark and white or nil) or nil
                local score = GF().scoresText(g, me)
                if g.challenge and not score then score = tostring(g.challenge.title or "") end
                if not score and #g.invited > 0 then score = T(_("waiting for %1 to say yes"), HG().namesOf(g.invited)) end
                d.score = self:text(score or (#g.players < 2 and _("waiting for someone to join") or " "), mid, d.w - S(120) - close_w)
                local tail = GF().ago(g.updated)
                if g.pace and g.state ~= "over" then tail = tail .. " · " .. T(_("a turn within %1"), GF().paceText(g.pace)) end
                d.last = self:text(tail, small, d.w - S(120) - close_w)
                local run = function() GF().open(self.plugin, g, false, function() self:reload() end); return true end
                if close_w > 0 then
                    -- (the key first: a tap takes the first place it falls in)
                    local kh = math.min(h - S(16), S(46))
                    -- ("Close game", "Leave game": the bar below has Close, which closes this list)
                    d.close = { label = self:text(key == "leave" and _("Leave game") or _("Close game"), bold), what = key,
                        x = d.x + d.w - S(34) - close_w, y = d.y + math.floor((h - kh) / 2), w = close_w, h = kh }
                    hit(d.close.x - S(6), d.y, close_w + S(12), h, function() return self:act(key, g) end)
                end
                hit(d.x, d.y, d.w, h, run)
                self.cards[#self.cards + 1] = { d = d, run = key and not self.touch and function() return self:openOrClose(g, run) end or run }
            end
            add(d)
            cy = cy + h + S(8)
        end
        if self.focus > #self.cards then self.focus = math.max(1, #self.cards) end
        if #pages > 1 then
            add({ kind = "pager", y = bottom - pager_h, h = pager_h, label = self:text(T(_("%1 / %2"), self.page, #pages), bold) })
            if self.touch then
                hit(0, bottom - pager_h, math.floor(W / 3), pager_h, function() return self:onFcTurn(-1) end)
                hit(W - math.floor(W / 3), bottom - pager_h, math.floor(W / 3), pager_h, function() return self:onFcTurn(1) end)
            end
        end
    end

    ---------------------------------------------------------------- drawing

    local function button(bb, x, y, w, h, b, thick)
        local r = math.min(S(8), math.floor(h / 2))
        bb:paintRoundedRect(x, y, w, h, b.dark and black or white, r)
        bb:paintBorder(x, y, w, h, thick, black, r)
        b.label:paintTo(bb, x + math.floor((w - b.label:getSize().w) / 2), y + math.floor((h - b.label:getSize().h) / 2))
    end

    local function circle(bb, cx, cy, r, filled, dashed, thick)
        if filled then bb:paintCircle(cx, cy, r, black)
        else
            bb:paintCircle(cx, cy, r, white)
            if dashed then
                for a = 0, 23, 2 do
                    local t0 = a / 24 * 2 * math.pi
                    for k = 0, 5 do
                        local t = t0 + k / 6 * (2 * math.pi / 24)
                        bb:paintRect(cx + math.floor(math.cos(t) * (r - 1)) - 1, cy + math.floor(math.sin(t) * (r - 1)) - 1, thick, thick, black)
                    end
                end
            else bb:paintCircle(cx, cy, r, black, thick) end
        end
    end

    function Screen:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        local W, H = self.dimen.w, self.dimen.h
        local m = S(14)
        local line = math.max(1, S(1))
        local thick = math.max(2, S(2))
        bb:paintRect(x, y, W, H, grey(0.04))
        local focused = (not self.touch) and self.cards[self.focus] and self.cards[self.focus].d or nil
        for _i, d in ipairs(self.draw) do
            if d.kind == "bar" then
                bb:paintRect(x, y, W, d.h, black)
                d.title:paintTo(bb, x + m, y + math.floor((d.h - d.title:getSize().h) / 2))
                local rx = x + W - m - d.right:getSize().w - (self.touch and (d.h - S(4)) or 0)
                d.right:paintTo(bb, rx, y + math.floor((d.h - d.right:getSize().h) / 2))
                if self.touch then
                    local r = math.floor(math.min(d.h - S(14), S(32)) / 2)
                    local cx, cy = x + W - m - r, y + math.floor(d.h / 2)
                    bb:paintCircle(cx, cy, r, white, thick)
                    local arm = math.floor(r * 0.45)
                    for k = -arm, arm do
                        bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, white)
                        bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, white)
                    end
                end
            elseif d.kind == "tabs" then
                bb:paintRect(x, y + d.y, W, d.h, white)
                for _j, t in ipairs(d.tabs) do
                    t.label:paintTo(bb, x + t.x + math.floor((t.w - t.label:getSize().w) / 2), y + d.y + math.floor((d.h - t.label:getSize().h) / 2))
                    if t.on then bb:paintRect(x + t.x + S(8), y + d.y + d.h - S(4), t.w - S(16), S(4), black) end
                end
                bb:paintRect(x, y + d.y + d.h - line, W, line, grey(0.4))
            elseif d.kind == "foot" then
                local fy = y + H - d.h
                bb:paintRect(x, fy, W, d.h, white)
                bb:paintRect(x, fy, W, thick, black)
                if d.hint then d.hint:paintTo(bb, x + m, fy + S(5))
                else for _j, b in ipairs(d.buttons) do button(bb, x + b.x, fy + S(6), b.w, d.h - S(12), b, thick) end end
            elseif d.kind == "head" then
                d.label:paintTo(bb, x + d.x, y + d.y + S(4))
                d.right:paintTo(bb, x + d.x + d.w - d.right:getSize().w, y + d.y + S(4) + d.label:getSize().h - d.right:getSize().h)
                bb:paintRect(x + d.x, y + d.y + d.h - thick, d.w, thick, black)
            elseif d.kind == "note" then
                d.lines:paintTo(bb, x + d.x + S(8), y + d.y + S(8))
            elseif d.kind == "pager" then
                d.label:paintTo(bb, x + math.floor((W - d.label:getSize().w) / 2), y + d.y + math.floor((d.h - d.label:getSize().h) / 2))
                local a = math.floor(d.h * 0.3)
                for k = 0, a do
                    bb:paintRect(x + m + S(20) + k, y + d.y + math.floor(d.h / 2) - k, 2, k * 2 + 1, black)
                    bb:paintRect(x + W - m - S(20) - k, y + d.y + math.floor(d.h / 2) - k, 2, k * 2 + 1, black)
                end
            else
                -- a card: white, a black border, and the board's offset shadow when it's yours to act on
                local cx, cyy = x + d.x, y + d.y
                local raised = d.kind == "invite" or d.mine
                if raised then bb:paintRoundedRect(cx + S(4), cyy + S(4), d.w, d.h, black, S(10)) end
                bb:paintRoundedRect(cx, cyy, d.w, d.h, white, S(10))
                bb:paintBorder(cx, cyy, d.w, d.h, d.kind == "sent" and line or thick, black, S(10))
                if focused == d then bb:paintBorder(cx - S(4), cyy - S(4), d.w + S(8), d.h + S(8), thick, black, S(12)) end
                if d.kind == "invite" or d.kind == "friend" then
                    local r = S(22)
                    local ccx, ccy = cx + S(10) + r, cyy + math.floor(d.h / 2)
                    circle(bb, ccx, ccy, r, not d.guest, d.guest, thick)
                    d.initial:paintTo(bb, ccx - math.floor(d.initial:getSize().w / 2), ccy - math.floor(d.initial:getSize().h / 2))
                    local tx = cx + S(20) + r * 2
                    local ty = cyy + S(10)
                    d.name:paintTo(bb, tx, ty)
                    ty = ty + d.name:getSize().h + S(2)
                    if d.bold_line then bb:paintRect(tx, ty + d.line:getSize().h, d.line:getSize().w, line, black) end
                    d.line:paintTo(bb, tx, ty)
                    if d.record then d.record:paintTo(bb, tx, ty + d.line:getSize().h + S(3)) end
                    if d.play then
                        button(bb, x + d.play.x, y + d.play.y, d.play.w, d.play.h, d.play, thick)
                        button(bb, x + d.no.x, y + d.no.y, d.no.w, d.no.h, d.no, thick)
                    end
                    if d.invite then button(bb, x + d.invite.x, y + d.invite.y, d.invite.w, d.invite.h, d.invite, thick) end
                elseif d.kind == "sent" then
                    d.line:paintTo(bb, cx + S(10), cyy + math.floor((d.h - d.line:getSize().h) / 2))
                    for _j, b in ipairs(d.keys) do button(bb, x + b.x, y + b.y, b.w, b.h, b, thick) end
                elseif d.kind == "game" then
                    -- the mini board: 15 × 15, filled squares dark
                    local bs = d.h - S(16)
                    local bx, by = cx + S(8), cyy + S(8)
                    bb:paintRect(bx, by, bs, bs, white)
                    if d.board then
                        local c = bs / 15
                        for i = 1, 225 do
                            if d.board[i] then
                                local col, row = (i - 1) % 15, math.floor((i - 1) / 15)
                                bb:paintRect(bx + math.floor(col * c), by + math.floor(row * c), math.max(1, math.ceil(c) - 1), math.max(1, math.ceil(c) - 1), black)
                            end
                        end
                    else
                        for k = 1, 4 do bb:paintRect(bx + math.floor(bs * k / 5), by, line, bs, grey(0.25)); bb:paintRect(bx, by + math.floor(bs * k / 5), bs, line, grey(0.25)) end
                    end
                    bb:paintBorder(bx, by, bs, bs, thick, black)
                    local tx = bx + bs + S(12)
                    local ty = cyy + S(8)
                    d.name:paintTo(bb, tx, ty)
                    if d.pill then
                        local pw, ph = d.pill:getSize().w + S(14), d.pill:getSize().h + S(4)
                        local px = tx + d.name:getSize().w + S(10)
                        -- (not over the Close key, when the card has one)
                        local right = d.close and (x + d.close.x - S(8)) or (cx + d.w - S(8))
                        if px + pw > right then px = right - pw end
                        local py = ty + math.floor((d.name:getSize().h - ph) / 2)
                        bb:paintRoundedRect(px, py, pw, ph, d.pill_dark and black or white, math.floor(ph / 2))
                        bb:paintBorder(px, py, pw, ph, line, black, math.floor(ph / 2))
                        d.pill:paintTo(bb, px + S(7), py + S(2))
                    end
                    ty = ty + d.name:getSize().h + S(4)
                    d.score:paintTo(bb, tx, ty)
                    ty = ty + d.score:getSize().h + S(3)
                    d.last:paintTo(bb, tx, ty)
                    if d.close then button(bb, x + d.close.x, y + d.close.y, d.close.w, d.close.h, d.close, thick) end
                    -- ›
                    local a = S(6)
                    local ax, ay = cx + d.w - S(18), cyy + math.floor(d.h / 2)
                    for k = 0, a do bb:paintRect(ax - a + k, ay - (a - k), 2, (a - k) * 2 + 1, black) end
                end
            end
        end
    end

    ---------------------------------------------------------------- doing

    function Screen:rebuild()
        if self.closed then return true end
        self:build()
        UIManager:setDirty(self, "ui")
        return true
    end

    --- Fetch again (after a game, an invite answered…), and draw.
    function Screen:reload()
        if self.closed then return end
        self.loading = true
        GF().fetch(self.plugin, self.kind, function(sorted, people, me, key)
            self.loading = nil
            if self.closed or not sorted then return end
            self.invite_key = key
            self.sorted, self.people, self.me = sorted, people, me
            self:rebuild()
        end)
    end

    function Screen:refreshInvites()
        if not self.loading then self:reload() end
    end

    function Screen:switch(mode)
        self.mode, self.page, self.focus = mode, 1, 1
        if mode == "games" then self.tab = "yours" end
        return self:rebuild()
    end

    function Screen:act(what, g, who)
        if what == "qr" then GF().guestLink(self.plugin, g, who); return true end
        if what == "code" then GF().makeCode(self.plugin, g); return true end
        if what == "play" then
            GF().note(self.plugin, { invites_played = 1 })
            GF().open(self.plugin, g, true, function() self:reload() end)
        elseif what == "no" then
            HG().request(self.plugin, "POST", "/api/v1/games/" .. g.id .. "/decline", { no = true }, function() self:reload() end)
        elseif what == "cancel" then
            GF().cancelInvites(self.plugin, g, function() self:reload() end)
        elseif what == "close" then
            -- (asked first; then it's over for everyone, and the list is fetched again)
            GF().askClose(self.plugin, g, self.me, function() self:reload() end)
        elseif what == "leave" then
            -- (said first what leaving does: forfeit, or out of a room; one that's yours to close has Close under
            -- it; then the list is fetched again)
            GF().askLeaveOrClose(self.plugin, g, self.me, function() self:reload() end)
        elseif what == "leave only" then
            GF().askLeave(self.plugin, g, self.me, function() self:reload() end)
        end
        return true
    end

    --- A game you can leave or close, on a Kindle with keys (its card has no key to press): open it, leave it, or
    --- (yours to close) close it? Each asks before it's done.
    function Screen:openOrClose(g, open)
        local ButtonDialog = require("ui/widget/buttondialog")
        local d
        local buttons = { { { text = _("Open"), callback = function() UIManager:close(d); open() end } } }
        if GF().cardKey(g) == "leave" then
            buttons[#buttons + 1] = { { text = _("Leave the game…"), callback = function() UIManager:close(d); self:act("leave only", g) end } }
        end
        if g.may_close then
            buttons[#buttons + 1] = { { text = _("Close the game…"), callback = function() UIManager:close(d); self:act("close", g) end } }
        end
        buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(d) end } }
        d = ButtonDialog:new{ title = GF().gameLine(g, self.me), title_align = "center", buttons = buttons }
        UIManager:show(d)
        return true
    end

    function Screen:invite(p)
        local ButtonDialog = require("ui/widget/buttondialog")
        local d
        local buttons = {}
        local kinds = { "wordtiles", "mancala", "mosaic", "bingo", "hangman", "battleship", "wordguess" }
        for _k, kind in ipairs(require("gzreader_tablegames").ORDER) do kinds[#kinds + 1] = kind end
        for _k, kind in ipairs(kinds) do
            buttons[#buttons + 1] = { { text = T(_("Invite to %1"), Board().gameName(kind)), callback = function()
                UIManager:close(d)
                GF().newGame(self.plugin, kind, { [p.id] = true }, function(room)
                    require(Board().HUB_GAMES[kind].screen).show(self.plugin, { room = room, on_close = function() self:reload() end })
                end)
            end } }
        end
        buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(d) end } }
        d = ButtonDialog:new{ title = p.name .. "\n" .. GF().personLine(p), title_align = "center", buttons = buttons }
        UIManager:show(d)
        return true
    end

    function Screen:newGame()
        GF().newGame(self.plugin, self.kind, nil, function(room)
            require(Board().HUB_GAMES[self.kind].screen).show(self.plugin, { room = room, on_close = function() self:reload() end })
        end)
        return true
    end

    function Screen:onFcMove(step)
        if #self.cards == 0 then return true end
        local f = self.focus + step
        if f < 1 then
            if self.page > 1 then self.page = self.page - 1; self:build(); self.focus = #self.cards; return self:rebuild() end
            f = 1
        elseif f > #self.cards then
            if self.page < (self.pages_n or 1) then self.page = self.page + 1; self.focus = 1; return self:rebuild() end
            f = #self.cards
        end
        self.focus = f
        UIManager:setDirty(self, "ui")
        return true
    end

    function Screen:onFcPress()
        local c = self.cards[self.focus]
        if c then return c.run() end
        return true
    end

    function Screen:onFcTurn(step)
        local n = self.pages_n or 1
        local p = math.max(1, math.min(n, self.page + step))
        if p ~= self.page then self.page, self.focus = p, 1; self:rebuild() end
        return true
    end

    function Screen:onFcTap(_arg, ges)
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        for _i, h in ipairs(self.hits) do
            if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then return h.run() end
        end
        return true
    end

    function Screen:onFcSwipe(_arg, ges)
        local Paper = require("gzreader_dailyscreen")
        if Paper.pulledDown(ges) then return Paper.openPanel(self.plugin) end
        if ges.direction == "west" then return self:onFcTurn(1) end
        if ges.direction == "east" then return self:onFcTurn(-1) end
        return false
    end

    function Screen:onFcClose()
        UIManager:close(self, "full")
        return true
    end

    function Screen:onCloseWidget()
        self.closed = true
        if Cards.instance == self then Cards.instance = nil end
        self:free()
        if self.on_close then self.on_close() end
    end

    return Screen
end

--- Show Friends (`mode` "friends") or Your games ("games", of `kind` or all), once fetched.
function Cards.show(plugin, mode, kind, on_close)
    -- Taps can queue while the network recovers. Only the latest may open a page.
    local request, hub, guest = {}, plugin.store.hub, HG().guest(plugin)
    Cards.opening = request
    GF().fetch(plugin, kind, function(sorted, people, me, key)
        if Cards.opening ~= request then return end
        Cards.opening = nil
        if plugin.store.hub ~= hub or HG().guest(plugin) ~= guest then return end
        if not sorted then
            return UIManager:show(require("ui/widget/infomessage"):new{ text = HG().whyText(nil), timeout = 4 })
        end
        local w = screenClass():new{ plugin = plugin, mode = mode, kind = kind, sorted = sorted, people = people, me = me, on_close = on_close }
        UIManager:show(w, "full")
        w.invite_key = key
        Cards.instance = w
        require("gzreader_gameinvites").start(plugin)
    end)
end

return Cards
