--[[--
The Battleship board: the game board's Battleship (gzreader_battleship.lua), drawn.

The other side's sea on top, big: the ten by ten squares you fire at, the
columns lettered A to J and the rows numbered 1 to 10. A miss is a small
ring, a hit a cross, a sunk ship the ship itself, black, with a white cross
on each of its squares. Under it, small, your own fleet with the shots fired
at it, and beside that what just happened.

The ships are drawn as ships, seen from above, each lying across its own
squares (the owner, 2026-12-21: "can you make battleship show actual
ships"): a Carrier with its flight deck and island, a Battleship and a
Cruiser with their turrets, a Submarine round at both ends with its tower,
a Destroyer. Across the sea the bow points right; up and down, up. Along the foot: Rules, Move my fleet (until the first shot),
New game.

- Touch: tap a square of the top sea to fire at it. The X closes.
- Keys: the 5-way moves over the top sea, Press fires; Down from the last
  row goes to the buttons, Up back to the sea. Back closes.

The computer fires as soon as you have.

On a colour screen the sea is blue and a hit red (gzreader_gamecolour.lua);
the ring and the cross say the same without colour.

With someone on the device hub (opts.room: gzreader_battleshiproom.lua)
the top sea is theirs and the shots come and go through the hub while the
board is open. Before the first shot each places their fleet: Move my fleet
tries another arrangement, Place fleet hands it to the hub. Leave takes the
place of New game (keep the game for later, or give up).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function B() return require("gzreader_battleship") end
local function Room() return require("gzreader_battleshiproom") end
local function HG() return require("gzreader_hubgames") end

function Screen_.rules(room)
    return table.concat({
        room and _("Battleship is a game for two. Each has a fleet of five ships hidden on a sea of ten squares by ten: a Carrier (5 squares), a Battleship (4), a Cruiser (3), a Submarine (3) and a Destroyer (2). Sink the other's whole fleet first to win.")
            or _("Battleship is a game for you and the computer. Each has a fleet of five ships hidden on a sea of ten squares by ten: a Carrier (5 squares), a Battleship (4), a Cruiser (3), a Submarine (3) and a Destroyer (2). Sink the computer's whole fleet first to win."),
        _("YOUR FLEET. Your ships are placed for you, each in a straight line. Move my fleet tries another arrangement, until the first shot."),
        _("YOUR TURN. Fire at one square of the top sea. A ring is a miss, a cross a hit. When every square of a ship is hit it's sunk, and you're told which ship it was."),
        _("THEIR TURN. They fire one shot at your sea, the small one at the bottom. Then it's your turn again: one shot each, hit or miss."),
        room and _("With someone on your hub, neither Kindle has the other's fleet: the hub keeps both, and says what each shot found. Both fleets are shown when the game is over.") or nil,
    }, "\n\n")
end

--- A shot in words (`what`: Battleship.mark's result), yours or the computer's.
function Screen_.shotText(what, mine)
    local at = B().name(what.cell)
    if not what.hit then return mine and T(_("%1: a miss."), at) or T(_("The computer fired at %1: a miss."), at) end
    if what.sunk then
        return mine and T(_("%1: a hit. You sank its %2!"), at, B().shipName(what.ship)) or T(_("The computer fired at %1 and sank your %2."), at, B().shipName(what.ship))
    end
    return mine and T(_("%1: a hit!"), at) or T(_("The computer fired at %1: a hit."), at)
end

function Screen_.overText(g)
    if g.winner == B().YOU then return T(_("You sank the computer's whole fleet in %1 shots. You win!"), g.out.count) end
    return _("The computer sank your whole fleet. It wins. Its ships that were left are shown.")
end

--- What to say after a turn (Battleship.play's result): a list of lines.
function Screen_.describe(out, g)
    local lines = {}
    if out.yours then lines[#lines + 1] = Screen_.shotText(out.yours, true) end
    if out.theirs then lines[#lines + 1] = Screen_.shotText(out.theirs, false) end
    if g.over then lines[#lines + 1] = Screen_.overText(g) end
    return lines
end

--- Where everything is on a screen of w × h: { sea = { x, y, c } (their sea: square i at
--- column (i-1)%10, row floor((i-1)/10)), own = { x, y, c }, labels, notes, buttons_y, button_h }.
function Screen_.layout(w, h, px, keys)
    local margin, gap = px(12), px(8)
    local banner_h, label_h, axis = px(40), px(22), px(18)
    local hint_h = keys and px(18) or 0
    local button_h = px(42)
    local L = { margin = margin, gap = gap, banner_h = banner_h, axis = axis, button_h = button_h }
    local y = banner_h + gap
    L.top_label = { x = margin, y = y }
    y = y + label_h
    local c = math.floor(math.min((w - margin * 2 - axis) / 10, (h * 0.54 - axis) / 10))
    L.sea = { x = math.floor((w - axis - c * 10) / 2) + axis, y = y + axis, c = c }
    y = L.sea.y + c * 10 + gap
    L.bottom_label = { x = margin, y = y }
    y = y + label_h
    L.buttons_y = h - margin - hint_h - button_h
    L.hint_y = h - margin - hint_h + px(2)
    local own_h = L.buttons_y - gap - y
    local c2 = math.max(px(6), math.floor(math.min(own_h / 10, c * 0.62, w * 0.42 / 10)))
    L.own = { x = margin, y = y, c = c2 }
    local nx = margin + c2 * 10 + gap * 2
    L.notes = { x = nx, y = y, w = w - nx - margin, h = own_h }
    L.fits = c >= px(24) and own_h >= px(60)
    return L
end

--- The buttons along the foot, for `ids` (left to right): { [id] = { x, y, w, h } }.
function Screen_.buttons(L, w, ids)
    local out = {}
    local n = #ids
    local bw = math.floor((w - L.margin * 2 - L.gap * (n - 1)) / n)
    for i, id in ipairs(ids) do
        out[id] = { x = L.margin + (i - 1) * (bw + L.gap), y = L.buttons_y, w = bw, h = L.button_h }
    end
    return out
end

local function shade(v) return Blitbuffer.gray(v) end
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

--- A cross in the square of side c at x, y (`arm`: how far it reaches from its middle; a little over a quarter
--- of the square when not said).
local function cross(bb, x, y, c, colour, t, arm)
    arm = arm or math.floor(c * 0.28)
    local cx, cy = x + math.floor(c / 2), y + math.floor(c / 2)
    t = t or math.max(2, math.floor(c / 12))
    local half = math.floor(t / 2)
    -- (a colour is painted with the colour painter: the plain one would make it a grey)
    local ok, rgb = pcall(function() return require("ffi").istype("ColorRGB32", colour) end)
    local fill = (ok and rgb and bb.paintRectRGB32) and bb.paintRectRGB32 or bb.paintRect
    for k = -arm, arm do
        fill(bb, cx + k - half, cy + k - half, t, t, colour)
        fill(bb, cx + k - half, cy - k - half, t, t, colour)
    end
end

--- How each ship is drawn: its hull's shape ("hull": a round stern and a pointed bow; "deck": a carrier's, square
--- with the bow a little narrower; "sub": round at both ends) and half its width, as a share of a square's side.
Screen_.SHIPS = {
    [1] = { shape = "deck", half = 0.44 },
    [2] = { shape = "hull", half = 0.40 },
    [3] = { shape = "hull", half = 0.36 },
    [4] = { shape = "sub", half = 0.29 },
    [5] = { shape = "hull", half = 0.33 },
}

--- How wide a hull is `u` along it (0 at the stern, `len` at the bow), as a share of its half-width (0 to 1).
--- `c`: a square's side, which the bow and the stern are measured against.
function Screen_.hullAt(shape, u, len, c)
    if u < 0 or u > len then return 0 end
    if shape == "deck" then
        local stern, bow = c * 0.14, c * 0.55
        if u < stern then return 0.8 + 0.2 * (u / stern) end
        if u > len - bow then
            local k = (u - (len - bow)) / bow
            return 1 - 0.45 * k * k
        end
        return 1
    end
    if shape == "sub" then
        local tip = math.min(c * 0.85, len / 2)
        local k = 0
        if u < tip then k = 1 - u / tip elseif u > len - tip then k = (u - (len - tip)) / tip end
        return math.sqrt(math.max(0, 1 - k * k))
    end
    local stern, bow = c * 0.3, math.min(c * 1.05, len * 0.6)
    if u < stern then
        local k = 1 - u / stern
        return 0.6 + 0.4 * math.sqrt(math.max(0, 1 - k * k))
    end
    if u > len - bow then
        local k = (u - (len - bow)) / bow
        return math.max(0, 1 - k ^ 1.7)
    end
    return 1
end

--- The squares of a ship, in order, and whether it lies down the sea (not across): from its squares in any order.
function Screen_.lie(cells)
    local sorted = {}
    for i, cell in ipairs(cells) do sorted[i] = cell end
    table.sort(sorted)
    return sorted, #sorted > 1 and sorted[2] - sorted[1] == 10
end

--- A ship drawn from above across its squares: ship `id` on `cells` of the sea at (x, y) with squares of side c.
--- Across the sea its bow points right; down it, up. `sunk`: black, what's on its deck grey.
function Screen_.drawShip(bb, x, y, c, id, cells, sunk)
    local spec = Screen_.SHIPS[id]
    local sorted, down = Screen_.lie(cells)
    local n = #sorted
    if not spec or n == 0 then return end
    local GC = require("gzreader_gamecolour")
    local row, col = math.floor((sorted[1] - 1) / 10), (sorted[1] - 1) % 10
    local ends = math.max(1, math.floor(c * 0.08))
    local len = n * c - ends * 2
    local half = math.max(2, math.floor(c * spec.half))
    local line = math.max(1, math.floor(c / 22))
    -- (along the ship from its stern, u; across it from its middle, v: to the screen)
    local ox, oy = x + col * c, y + row * c
    local mid = math.floor(c / 2)
    local function slab(u, v, du, dv, colour)
        if du <= 0 or dv <= 0 then return end
        if down then bb:paintRect(ox + mid + v, oy + n * c - ends - u - du, dv, du, colour)
        else bb:paintRect(ox + ends + u, oy + mid + v, du, dv, colour) end
    end
    local function dot(u, v, r, colour)
        if down then GC.disc(bb, ox + mid + v, oy + n * c - ends - u, r, colour)
        else GC.disc(bb, ox + ends + u, oy + mid + v, r, colour) end
    end
    -- the hull: black, and inside its edge the grey of a ship afloat
    local body = sunk and black or shade(0.36)
    for u = 0, len - 1 do
        local hw = math.floor(half * Screen_.hullAt(spec.shape, u + 0.5, len, c) + 0.5)
        if hw > 0 then
            slab(u, -hw, 1, hw * 2 + 1, black)
            local inner = math.floor(half * math.min(Screen_.hullAt(spec.shape, u + 0.5 - line, len, c), Screen_.hullAt(spec.shape, u + 0.5 + line, len, c)) + 0.5) - line
            if not sunk and inner > 0 and u >= line and u < len - line then slab(u, -inner, 1, inner * 2 + 1, body) end
        end
    end
    if c < 14 then return end -- (too small for what's on deck)
    local dark, light = sunk and shade(0.6) or shade(0.82), sunk and shade(0.45) or white
    local function turret(u, aft)
        local r = math.max(2, math.floor(half * 0.46))
        local gun = math.max(1, math.floor(r * 0.4))
        local reach = math.floor(r * 1.9)
        slab(aft and (u - reach) or u, -gun, reach, gun, dark)
        slab(aft and (u - reach) or u, 1, reach, gun, dark)
        dot(u, 0, r, dark)
        dot(u, 0, math.max(1, r - math.max(1, line)), light)
    end
    if id == 1 then
        -- a carrier: the line down its flight deck, and the island on one side
        local dash, t = math.max(2, math.floor(c * 0.28)), math.max(1, math.floor(c / 16))
        local u = math.floor(c * 0.45)
        while u + dash < len - c * 0.6 do
            slab(u, -math.floor(t / 2), dash, t, light)
            u = u + dash + math.max(2, math.floor(c * 0.2))
        end
        slab(math.floor(len * 0.5), math.floor(half * 0.3), math.floor(c * 0.75), math.max(2, math.floor(half * 0.5)), dark)
    elseif id == 2 then
        -- a battleship: two turrets forward and one aft, the bridge between
        slab(math.floor(len * 0.36), -math.floor(half * 0.55), math.floor(len * 0.2), math.floor(half * 0.55) * 2 + 1, dark)
        turret(math.floor(len * 0.2), true)
        turret(math.floor(len * 0.64), false)
        turret(math.floor(len * 0.79), false)
    elseif id == 3 then
        -- a cruiser: a turret forward and one aft
        slab(math.floor(len * 0.4), -math.floor(half * 0.5), math.floor(len * 0.18), math.floor(half * 0.5) * 2 + 1, dark)
        turret(math.floor(len * 0.22), true)
        turret(math.floor(len * 0.72), false)
    elseif id == 4 then
        -- a submarine: its tower, and a hatch forward
        local tw = math.max(2, math.floor(half * 0.55))
        slab(math.floor(len * 0.4), -tw, math.floor(len * 0.2), tw * 2 + 1, dark)
        dot(math.floor(len * 0.72), 0, math.max(1, math.floor(half * 0.3)), dark)
    elseif id == 5 then
        -- a destroyer: one turret forward, the bridge behind it
        slab(math.floor(len * 0.26), -math.floor(half * 0.5), math.floor(len * 0.22), math.floor(half * 0.5) * 2 + 1, dark)
        turret(math.floor(len * 0.66), false)
    end
end

--- The ships a sea has to show, each { id, cells, sunk }: those of `fleet` (your own, or theirs once it's over),
--- or with no fleet the ones sunk (a sunk ship's squares are all hits, so the sea itself says where it lay).
function Screen_.shipsToShow(sea, fleet)
    local Bs = B()
    local out = {}
    if fleet then
        for _i, ship in ipairs(fleet) do
            if type(ship) == "table" and type(ship.cells) == "table" then
                out[#out + 1] = { id = ship.id, cells = ship.cells, sunk = Bs.isSunk(sea, ship.id) }
            end
        end
        return out
    end
    for _i, ship in ipairs(Bs.SHIPS) do
        if Bs.isSunk(sea, ship.id) then
            local cells = {}
            for i = 1, 100 do
                local what, id = Bs.shot(sea, i)
                if what == "hit" and id == ship.id then cells[#cells + 1] = i end
            end
            if #cells == ship.size then out[#out + 1] = { id = ship.id, cells = cells, sunk = true } end
        end
    end
    return out
end

--- A sea drawn: `sea` (the shots at it), `fleet` (ships to show: your own, or theirs once it's over; nil: hidden),
--- `last` (the square of the newest shot), `focus` (the square the keys are on). The ships lie over the lines
--- between the squares; a hit on one is a cross in a disc on its deck, and a sunk one is black with a white cross
--- on each of its squares.
function Screen_.drawSea(bb, x, y, c, sea, fleet, last, focus, thin)
    local GC = require("gzreader_gamecolour")
    local Bs = B()
    local at = fleet and Bs.lookup(fleet) or {}
    local side = c * 10
    GC.rect(bb, x, y, side, side, "#d0ebff", white)
    -- a hit in water not known yet (the ship isn't shown till it's sunk): the square tinted, under the lines
    for i = 1, 100 do
        local what, id = Bs.shot(sea, i)
        if what == "hit" and not at[i] and not Bs.isSunk(sea, id) then
            GC.rect(bb, x + ((i - 1) % 10) * c, y + math.floor((i - 1) / 10) * c, c, c, "#ffc9c9", nil)
        end
    end
    for k = 0, 10 do
        bb:paintRect(x + k * c, y, thin, side + thin, k % 10 == 0 and black or shade(0.45))
        bb:paintRect(x, y + k * c, side + thin, thin, k % 10 == 0 and black or shade(0.45))
    end
    bb:paintBorder(x - thin, y - thin, side + thin * 3, side + thin * 3, thin * 2, black)
    -- the ships, over the lines
    for _i, ship in ipairs(Screen_.shipsToShow(sea, fleet)) do
        Screen_.drawShip(bb, x + thin, y + thin, c, ship.id, ship.cells, ship.sunk)
    end
    -- the shots, over the ships
    for i = 1, 100 do
        local cx, cy = x + ((i - 1) % 10) * c, y + math.floor((i - 1) / 10) * c
        local what, id = Bs.shot(sea, i)
        local mx, my = cx + math.floor(c / 2) + thin, cy + math.floor(c / 2) + thin
        if what == "hit" and Bs.isSunk(sea, id) then
            -- (a sunk ship's square: a white cross that stays on its deck)
            local half = (Screen_.SHIPS[id] or Screen_.SHIPS[5]).half
            cross(bb, cx + thin, cy + thin, c, white, nil, math.max(2, math.floor(c * half * 0.62)))
        elseif what == "hit" and at[i] then
            -- (a hit on a ship still afloat: a cross in a disc on its deck, red on a colour screen)
            local r = math.max(3, math.floor(c * 0.3))
            local red = GC.ink(GC.RED)
            GC.disc(bb, mx, my, r, red or white)
            GC.disc(bb, mx, my, r, black, math.max(1, math.floor(c / 20)))
            cross(bb, cx + thin, cy + thin, c, red and white or black, math.max(2, math.floor(c / 11)))
        elseif what == "hit" then
            cross(bb, cx, cy, c, GC.ink(GC.RED) or black)
        elseif what == "miss" then
            local r = math.max(2, math.floor(c * 0.2))
            GC.circle(bb, cx + math.floor(c / 2), cy + math.floor(c / 2), r, GC.BLUE, black, math.max(2, math.floor(c / 12)))
        end
    end
    local function ring(i, bw)
        local cx, cy = x + ((i - 1) % 10) * c, y + math.floor((i - 1) / 10) * c
        bb:paintBorder(cx, cy, c + thin, c + thin, bw, black)
    end
    if last and Bs.name(last) then ring(last, math.max(2, thin * 2)) end
    if focus and Bs.name(focus) then ring(focus, math.max(3, math.floor(c / 9))) end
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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "battleship" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        self.cur, self.zone, self.focus = 45, "sea", 1
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                BsClose = { { g.Back } },
                BsHome = { { "Home" } },
                BsUp = { { "Up" }, event = "BsMove", args = "n" },
                BsDown = { { "Down" }, event = "BsMove", args = "s" },
                BsLeft = { { "Left" }, event = "BsMove", args = "w" },
                BsRight = { { "Right" }, event = "BsMove", args = "e" },
                BsPress = { { "Press" } },
            }
        end
        if self.touch then
            self.ges_events = { BsTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
        end
        self.widgets = {}
        self.L = Screen_.layout(self.dimen.w, self.dimen.h, S, self.keys)
        local v = self:view()
        self.lines = {}
        if self.room then
            if #self.room.players < 2 then self.lines = { _("Waiting for someone to join. Meanwhile, place your fleet.") }
            elseif not v.placed then self.lines = { _("Your fleet is the small sea at the bottom. Move my fleet tries another arrangement; Place fleet when you're happy with it.") } end
        elseif v.over then self.lines = { Screen_.overText(select(2, B().state(self.plugin))) }
        elseif not v.begun then
            self.lines = { self.touch and _("Tap a square of the top sea to fire at it. Your fleet is the small sea at the bottom.")
                or _("Move over the top sea and press to fire. Your fleet is the small sea at the bottom.") }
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

    --- The game as it's drawn: on your own, or the room's.
    function Page:view()
        if self.room then
            local v = Room().view(self.room)
            v.begun = v.out.count > 0 or v.back.count > 0
            v.last_out = self.room.last and self.room.last.by == self.room.me and self.room.last.cell or nil
            v.last_back = self.room.last and self.room.last.by ~= self.room.me and self.room.last.cell or nil
            return v
        end
        local g = select(2, B().state(self.plugin))
        return { mine = g.mine, out = g.out, back = g.back, placed = true, their_ready = true, my_turn = not g.over, over = g.over,
            winner = g.winner, revealed = g.over and g.theirs or nil, begun = B().begun(g), last_out = self.last_out, last_back = self.last_back }
    end

    --- The buttons there are now, and where the keys may go.
    function Page:build()
        local v = self:view()
        local ids = { "rules" }
        if self.room then
            if not v.placed and not v.over then ids[#ids + 1] = "shuffle"; ids[#ids + 1] = "place" end
        elseif not v.begun and not v.over then ids[#ids + 1] = "shuffle" end
        ids[#ids + 1] = "new"
        self.ids = ids
        self.buttons = Screen_.buttons(self.L, self.dimen.w, ids)
        self.can_fire = v.my_turn
        if not self.can_fire then self.zone = "buttons" end
        if self.focus > #ids then self.focus = #ids end
        if self.focus < 1 then self.focus = 1 end
    end

    function Page:buttonLabel(id)
        if id == "rules" then return _("Rules") end
        if id == "shuffle" then return _("Move my fleet") end
        if id == "place" then return _("Place fleet") end
        return self.room and _("Leave") or _("New game")
    end

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        local v = self:view()
        local labels = self.room and Room().labels(self.room)
        local L = self.L
        local W, H = self.dimen.w, self.dimen.h
        local thin = math.max(1, S(1))
        bb:paintRect(x, y, W, H, white)
        -- the banner and the X
        bb:paintRect(x, y, W, L.banner_h, black)
        local title = self:text(_("BATTLESHIP"), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + L.margin, y + math.floor((L.banner_h - title:getSize().h) / 2))
        local m = (not self.room) and B().state(self.plugin) or nil
        local sub = labels and labels.banner or T(_("Game %1 · won %2"), m.played or 1, m.wins or 0)
        local games = self:text(sub, Font:getFace("smallinfofont", 12), W - S(190) - title:getSize().w, white)
        games:paintTo(bb, x + L.margin + title:getSize().w + S(14), y + math.floor((L.banner_h - games:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            self.close = { x = W - L.margin - d, y = math.floor((L.banner_h - d) / 2), d = d }
            local cx, cy, r = x + self.close.x + math.floor(d / 2), y + self.close.y + math.floor(d / 2), math.floor(d / 2)
            require("gzreader_gamecolour").disc(bb, cx, cy, r, white)
            cross(bb, x + self.close.x, y + self.close.y, d, black, 3)
        end
        local label_face = Font:getFace("smallinfofontbold", 13)
        local top = labels and labels.top or (T(_("THE COMPUTER'S SEA · %1 of 5 sunk"), v.out.down) .. (v.over and "" or (" · " .. _("your turn: fire"))))
        self:text(top, label_face, W - L.margin * 2):paintTo(bb, x + L.top_label.x, y + L.top_label.y)
        local bottom = labels and labels.bottom or T(_("YOUR FLEET · %1 of 5 sunk"), v.back.down)
        self:text(bottom, label_face, W - L.margin * 2):paintTo(bb, x + L.bottom_label.x, y + L.bottom_label.y)
        -- their sea, with its letters and numbers
        local sea = L.sea
        local axis_face = Font:getFace("smallinfofont", sizeFor(L.axis * 0.7))
        for k = 1, 10 do
            local letter = self:text(string.char(64 + k), axis_face)
            letter:paintTo(bb, x + sea.x + (k - 1) * sea.c + math.floor((sea.c - letter:getSize().w) / 2), y + sea.y - L.axis + math.floor((L.axis - letter:getSize().h) / 2))
            local number = self:text(tostring(k), axis_face)
            number:paintTo(bb, x + sea.x - L.axis + math.floor((L.axis - number:getSize().w) / 2), y + sea.y + (k - 1) * sea.c + math.floor((sea.c - number:getSize().h) / 2))
        end
        local focus = self.keys and self.zone == "sea" and self.can_fire and self.cur or nil
        Screen_.drawSea(bb, x + sea.x, y + sea.y, sea.c, v.out, v.revealed, v.last_out, focus, thin)
        -- your own, small
        Screen_.drawSea(bb, x + L.own.x, y + L.own.y, L.own.c, v.back, v.mine, v.last_back, nil, thin)
        -- what just happened
        local note = table.concat(self.lines, "\n")
        if self.note and self.note ~= "" then note = self.note .. (note ~= "" and "\n" or "") .. note end
        if note ~= "" and L.notes.w > S(60) then
            local box = TextBoxWidget:new{ text = note, face = Font:getFace("smallinfofont", 13), width = L.notes.w, height = L.notes.h,
                height_adjust = true, height_overflow_show_ellipsis = true }
            self.widgets[#self.widgets + 1] = box
            box:paintTo(bb, x + L.notes.x, y + L.notes.y)
        end
        -- the buttons
        local on = self.keys and self.zone == "buttons" and self.ids[self.focus] or nil
        for _i, id in ipairs(self.ids) do
            local t = self.buttons[id]
            bb:paintRoundedRect(x + t.x + S(2), y + t.y + S(2), t.w, t.h, shade(0.5), S(8))
            bb:paintRoundedRect(x + t.x, y + t.y, t.w, t.h, black, S(8))
            if on == id then bb:paintBorder(x + t.x + S(4), y + t.y + S(4), t.w - S(8), t.h - S(8), math.max(2, S(2)), white, S(6)) end
            local l = self:text(self:buttonLabel(id), Font:getFace("smallinfofontbold", #self.ids > 3 and 12 or 14), t.w - S(12), white)
            l:paintTo(bb, x + t.x + math.floor((t.w - l:getSize().w) / 2), y + t.y + math.floor((t.h - l:getSize().h) / 2))
        end
        if self.keys then
            local hint = self:text(_("5-way: a square · Press: fire · Down: the buttons · Back: close"), Font:getFace("smallinfofont", 12), W - L.margin * 2)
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

    --- The hub's news for the game: the shots, who joined, the fleets placed, the end.
    function Page:news(data)
        if not self.room or self.closed then return end
        local lines, loud = Room().take(self.plugin, self.room, data)
        if #lines > 0 then
            self.note = ""
            local from = math.max(1, #lines - 3)
            self.lines = {}
            for i = from, #lines do self.lines[#self.lines + 1] = lines[i] end
        end
        self:build()
        UIManager:setDirty(self, loud and "flashui" or "ui")
        -- (the end: Play again, or another game with the same people: gzreader_gameagain.lua)
        require("gzreader_gameagain").ended(self, "battleship", Room().view(self.room).over, data)
    end

    --- Fire at a square of their sea; the computer answers (or, in a room, it goes to the hub).
    function Page:fire(cell)
        if self.room then
            self.note = T(_("Firing at %1…"), B().name(cell) or "?")
            self:redraw()
            Room().fire(self.plugin, self.room, cell, function(note)
                if self.closed then return end
                if note then self.note = note end
                self:fetch()
                self:redraw()
            end)
            return true
        end
        local Bs = B()
        local out, why = Bs.play(self.plugin, cell)
        if not out then
            if why == "over" then self.note = _("The game is over. New game starts another.")
            elseif why == "again" then self.note = T(_("You've fired at %1 already."), Bs.name(cell))
            else self.note = "" end
            return self:redraw()
        end
        local g = select(2, Bs.state(self.plugin))
        self.note = ""
        self.last_out, self.last_back = cell, out.theirs and out.theirs.cell or nil
        self.lines = Screen_.describe(out, g)
        self:build()
        self:redraw(g.over)
        if type(out.unlocked) == "table" and #out.unlocked > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(out.unlocked) end) end
        return true
    end

    --- Your fleet somewhere else (before the first shot; in a room, before it's placed).
    function Page:shuffle()
        local moved
        if self.room then moved = Room().shuffle(self.plugin, self.room) else moved = B().shuffle(self.plugin) end
        self.note = moved and _("Your fleet has moved.") or ""
        self:build()
        return self:redraw()
    end

    --- Place your fleet (a room): the hub keeps it from here on.
    function Page:place()
        if not self.room then return true end
        self.note = _("Placing your fleet…")
        self:redraw()
        Room().place(self.plugin, self.room, function(note)
            if self.closed then return end
            if note == "" then
                self.note = ""
                self.lines = { Room().view(self.room).their_ready and _("Your fleet is in place.") or _("Your fleet is in place. Waiting for theirs.") }
                self.zone = "sea"
            elseif note then self.note = note end
            self:build()
            self:fetch()
            self:redraw()
        end)
        return true
    end

    --- Leave a game with someone: keep it for later, or give up.
    function Page:leave()
        if Room().view(self.room).over or #self.room.players < 2 then return self:onBsClose() end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onBsClose() end } },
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
            require("gzreader_gameboardscreen").newGameAsk(self.plugin, "battleship", self, function() self:newGame(true) end)
            return true
        end
        B().deal(self.plugin)
        self.note, self.focus, self.zone, self.cur = "", 1, "sea", 45
        self.last_out, self.last_back = nil, nil
        self.lines = { _("A new game. Both fleets are placed. You fire first.") }
        self:build()
        return self:redraw(true)
    end

    function Page:rules()
        UIManager:show(require("ui/widget/textviewer"):new{ title = _("Battleship: the rules"), text = Screen_.rules(self.room ~= nil), justified = false })
        return true
    end

    function Page:run(it)
        if not it then return true end
        if it.cell then return self:fire(it.cell) end
        if it.button == "rules" then return self:rules() end
        if it.button == "shuffle" then return self:shuffle() end
        if it.button == "place" then return self:place() end
        if it.button == "new" then return self:newGame() end
        return true
    end

    --- What's at a point: "close", { cell }, { button } or nil.
    function Page:at_(px, py)
        local L = self.L
        local c = self.close
        if c and px >= c.x - S(8) and px < c.x + c.d + S(8) and py >= c.y - S(8) and py < c.y + c.d + S(8) then return "close" end
        local sea = L.sea
        if px >= sea.x and px < sea.x + sea.c * 10 and py >= sea.y and py < sea.y + sea.c * 10 then
            return { cell = math.floor((py - sea.y) / sea.c) * 10 + math.floor((px - sea.x) / sea.c) + 1 }
        end
        for id, t in pairs(self.buttons) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h then return { button = id } end
        end
    end

    function Page:onBsTap(_arg, ges)
        local what = self:at_(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y)
        if what == "close" then return self:onBsClose() end
        return self:run(what)
    end

    function Page:onBsMove(side)
        if self.zone == "sea" and self.can_fire then
            local row, col = B().rowCol(self.cur)
            if side == "e" then col = col < 10 and col + 1 or 1
            elseif side == "w" then col = col > 1 and col - 1 or 10
            elseif side == "n" then row = row > 1 and row - 1 or row
            elseif side == "s" then
                if row == 10 then self.zone = "buttons" else row = row + 1 end
            end
            self.cur = (row - 1) * 10 + col
        else
            local n = #self.ids
            if side == "e" then self.focus = self.focus < n and self.focus + 1 or 1
            elseif side == "w" then self.focus = self.focus > 1 and self.focus - 1 or n
            elseif side == "n" and self.can_fire then self.zone = "sea" end
        end
        return self:redraw()
    end

    function Page:onBsPress()
        if self.zone == "sea" and self.can_fire then return self:run({ cell = self.cur }) end
        return self:run({ button = self.ids[self.focus] })
    end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onBsHome() return require("gzreader_tabs").goHome(self) end

    function Page:onBsClose()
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

--- Open the Battleship board. opts.on_close: called when it closes (the game board draws itself again).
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
    require("gzreader_log").info("game board: battleship opened", room and ("(game " .. room.id .. ")") or "")
    return self
end

return Screen_
