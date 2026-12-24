--[[--
A table the device hub referees, drawn: Five Dice, Four in a Row, Category
Rush, Dots and Boxes, Checkers, Property Lane and the games after them
(gzreader_tablegames.lua; the hub's gzhub/tables.py).

One screen for all of them. The hub says what is on the table for this
player (the view: a status line, what just happened, and `areas`: dice, a
score sheet, a board, a form to fill in, a round's answers, a square of
dots, a board of squares with pieces on it, a board of spaces to go
round, text…) and
what they may do (an area's `act`s, the `buttons`). This screen draws that and sends back what was pressed, with
the table's number as it was seen (`rev`), so a second press on a table
that has moved on does nothing. What the player picks for a button that
asks (the dice kept for Roll again) is kept here until the table moves on.

From the top: the game's name, who's at the table (whose turn it is is
underlined), the status and what just happened, the areas, and along the
bottom the table's buttons, Rules and Leave.

- Touch: tap a die to keep it, a box on the sheet to fill it, a line of a
  form to write on it, a button. On a board of squares (Checkers) tap a
  piece, then the square it goes to. On a board to go round (Property
  Lane) tap a space to see what it is, and what you can do with it.
  The X closes.
- Keys: the 5-way goes to the nearest thing that can be pressed in that
  direction; Press does it. Back closes.

A form (Category Rush) is typed into a line at a time: the keyboard opens
for the line pressed, with Keep, and Next for the line after it. What's
typed is kept on this Kindle at once and goes to the hub quietly, an
answer at a time (never to the log: it's written unseen); the form's
button (Done) sends all of it again. A round that's timed says how long is
left, a minute at a time; a few seconds before the end what's being typed
is kept, and at the end the table is fetched again, which is when the hub
ends the round.

The others' moves come from the hub while the table is open (the game's
watcher: gzreader_hubgames.lua), and the table is fetched again when
there's news. Leave keeps the game for later, or gives up.

On a colour screen the dice kept, your column and what you can press are
coloured (gzreader_gamecolour.lua); on a grey one they are shaded and
outlined, as they always were.

An area is drawn by AREAS[its type]: { want(page, a, w) → the height it
would like and the least it can do with, draw(page, bb, a, x, y, w, h) }.
A new kind of area is a new entry there (and in the hub's page).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen_ = { instance = nil }
local function Tables() return require("gzreader_tablegames") end
local function HG() return require("gzreader_hubgames") end
local function GC() return require("gzreader_gamecolour") end

local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
-- (a grey: 0 is white, 1 is black)
local function shade(v) return Blitbuffer.gray(v) end

--- The colours of the two sides' pieces on a colour screen (the dark ones, the light ones), and of a frame.
Screen_.TONES = { "#e03131", "#fcc419" }
Screen_.FRAME = "#1c7ed6"
--- The streets' sets on a board to go round (Property Lane) on a colour screen, in the board's order.
Screen_.SETS = { "#868e96", "#22b8cf", "#be4bdb", "#fd7e14", "#12b886", "#fab005", "#e64980", "#4c6ef5" }
--- The dark squares of a board of squares (Checkers) on a colour screen.
Screen_.SQUARE = "#7b8fa1"
--- The tints of the other players' boxes in Dots and Boxes on a colour screen, by seat (your own are pale yellow).
Screen_.BOXES = { "#d0ebff", "#ffd8a8", "#d3f9d8", "#eebefa" }

--- A piece of a side (`tone` 0: the dark ones; 1: the light ones; nil: an empty place) at (cx, cy), `rad` across
--- its half. On a grey screen the dark are black and the light white in a heavy ring with a second ring inside, so
--- neither is taken for an empty place (white in a thin ring). `mark`: "last" (the last one played: a dot in its
--- middle), "win" (one of a winning line: a ring inside it and a big dot), "drop" (an empty place a piece of
--- `mine` would come to: a small one of that side in it).
function Screen_.piece(bb, cx, cy, rad, tone, mark, mine)
    local ring = math.max(2, math.floor(rad * 0.16))
    local thin = math.max(1, math.floor(rad * 0.07))
    if tone ~= 0 and tone ~= 1 then
        GC().disc(bb, cx, cy, rad, white)
        GC().disc(bb, cx, cy, rad, shade(0.75), thin)
        if mark == "drop" and (mine == 0 or mine == 1) then Screen_.piece(bb, cx, cy, math.max(3, math.floor(rad * 0.42)), mine) end
        return
    end
    local colour = GC().ink(Screen_.TONES[tone + 1])
    GC().disc(bb, cx, cy, rad, colour or (tone == 0 and black or white))
    GC().disc(bb, cx, cy, rad, black, ring)
    -- (what's drawn on a piece is white on a black one, black on any other)
    local ink = (tone == 0 and not colour) and white or black
    if mark == "win" then
        -- (a winning piece: a ring inside it and a big dot in its middle)
        GC().disc(bb, cx, cy, math.floor(rad * 0.7), ink, math.max(2, math.floor(rad * 0.13)))
        GC().disc(bb, cx, cy, math.max(2, math.floor(rad * 0.3)), ink)
        return
    end
    if tone == 1 and not colour and rad >= 8 then GC().disc(bb, cx, cy, math.floor(rad * 0.62), black, thin) end
    if mark == "last" then GC().disc(bb, cx, cy, math.max(2, math.floor(rad * 0.2)), ink) end
end

--- Where a die's pips are, on a grid of three by three (1 the top left, 9 the bottom right).
Screen_.PIPS = { { 5 }, { 1, 9 }, { 1, 5, 9 }, { 1, 3, 7, 9 }, { 1, 3, 5, 7, 9 }, { 1, 3, 4, 6, 7, 9 } }

--- What the table says to its player, as lines to show: the status, and what just happened.
function Screen_.lines(view)
    local out = {}
    if type(view.status) == "string" and view.status ~= "" then out[#out + 1] = view.status end
    if view.state ~= "lobby" and type(view.note) == "string" and view.note ~= "" then out[#out + 1] = view.note end
    return out
end

--- What happened at a table that says its lines are for reading as a list (`log`), newest first, as one text; nil
--- for a table that doesn't, or with only a line to show.
function Screen_.said(view)
    if type(view) ~= "table" or view.log ~= true or type(view.said) ~= "table" then return nil end
    local lines = {}
    for i = #view.said, 1, -1 do
        if type(view.said[i]) == "string" and view.said[i] ~= "" then lines[#lines + 1] = view.said[i] end
    end
    if #lines < 2 then return nil end
    return table.concat(lines, "\n")
end

--- The seats in a line: "You 63 · Maya 48", which one's turn it is (its place in the list, or nil), and every
--- seat the table waits for ({ [place] = true }: more than one in a game where everyone plays at once).
function Screen_.seatsText(view)
    local parts, turn, waits = {}, nil, {}
    for i, s in ipairs(type(view.seats) == "table" and view.seats or {}) do
        local name = s.me and _("You") or tostring(s.name or "?")
        if type(s.text) == "string" and s.text ~= "" then name = name .. " " .. s.text end
        if s.out then name = T(_("%1 (gave up)"), name) end
        parts[#parts + 1] = name
        if s.turn then turn = turn or i; waits[i] = true end
    end
    return parts, turn, waits
end

--- The nearest of `targets` ({ x, y, w, h }) to target `from` in a direction ("n", "s", "w", "e"): its place in
--- the list, or nil when nothing lies that way. Straight on counts for more than sideways.
function Screen_.nearest(targets, from, side)
    local f = targets[from]
    if not f then return targets[1] and 1 or nil end
    local fx, fy = f.x + f.w / 2, f.y + f.h / 2
    local best, best_d
    for i, t in ipairs(targets) do
        if i ~= from then
            local dx, dy = t.x + t.w / 2 - fx, t.y + t.h / 2 - fy
            local along, across
            if side == "e" then along, across = dx, dy
            elseif side == "w" then along, across = -dx, dy
            elseif side == "s" then along, across = dy, dx
            else along, across = -dy, dx end
            if along > 1 and math.abs(across) <= along * 3 + math.max(f.w, f.h) then
                local d = along + math.abs(across) * 2.5
                if not best_d or d < best_d then best, best_d = i, d end
            end
        end
    end
    return best
end

--- The heights of areas that want { want, min } each, in `room` to share: each its want when they all fit, shrunk
--- towards its min in proportion when they don't (and its min when even those don't).
function Screen_.share(wants, room, gap)
    local n = #wants
    if n == 0 then return {} end
    room = room - gap * (n - 1)
    local want, least = 0, 0
    for _i, a in ipairs(wants) do want, least = want + a.want, least + a.min end
    local out = {}
    for i, a in ipairs(wants) do
        if want <= room then out[i] = a.want
        elseif least >= room or want == least then out[i] = a.min
        else out[i] = math.floor(a.min + (a.want - a.min) * (room - least) / (want - least)) end
    end
    return out
end

--- The time a round has left, said: whole minutes while there's more than one, then less.
function Screen_.leftText(left)
    left = tonumber(left) or 0
    if left <= 0 then return _("Time's up") end
    if left <= 30 then return _("The last 30 seconds") end
    if left < 60 then return _("Less than a minute left") end
    local minutes = math.ceil(left / 60)
    if minutes == 1 then return _("1 minute left") end
    return T(_("%1 minutes left"), minutes)
end

--- With `left` seconds of a round to go, the next time there's something to do, in seconds left: each whole minute
--- and 30 (what's said changes), 4 (what's being typed is kept), then -1 (the round is over: ask the hub).
function Screen_.nextMark(left)
    if left > 60 then return math.floor((left - 1) / 60) * 60 end
    if left > 30 then return 30 end
    if left > 4 then return 4 end
    return -1
end

--- What was typed, as it's kept: one line, its spaces single, at most `max` characters.
function Screen_.clean(text, max)
    text = tostring(text or ""):gsub("%s+", " ")
    text = text:gsub("^ ", "")
    max = tonumber(max)
    if max then
        local out = {}
        for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            if #out >= max then break end
            out[#out + 1] = ch
        end
        text = table.concat(out)
    end
    return (text:gsub(" $", ""))
end

--- A form's name: what it kept for one isn't another's (a round's answers aren't the next round's).
function Screen_.formKey(a)
    if type(a.key) == "string" then return a.key end
    return type(a.id) == "string" and a.id or ""
end

--- Why an answer scores nothing, said (nil: it scores, or nothing was written).
function Screen_.whyNot(why)
    if why == "letter" then return _("not the letter") end
    if why == "same" then return _("same as another") end
    if why == "struck" then return _("struck out") end
    return nil
end

--- Who objects to an answer, said (nil: nobody).
function Screen_.objects(cell)
    local n = tonumber(cell.n) or 0
    if n < 1 then return nil end
    if cell.on then return n == 1 and _("you object") or T(_("you and %1 more object"), n - 1) end
    return n == 1 and _("1 objection") or T(_("%1 objections"), n)
end

--- A round's answers in pages: `count` categories, each its name and a line a player, in a height of `h` with
--- lines `line_h` high and `gap` between categories. Returns how many categories a page has and how many pages
--- (more than one: `pager_h` of the height is kept for Earlier and More).
function Screen_.answerPages(count, players, h, line_h, gap, pager_h)
    local block = (players + 1) * line_h + gap
    local per = math.max(1, math.floor((h + gap) / block))
    if per >= count then return math.max(1, count), 1 end
    per = math.max(1, math.floor((h - pager_h + gap) / block))
    return per, math.ceil(count / per)
end

--- Where the 5-way goes from a line of a square of dots (`key`: "h:<row>:<col>" a line across, "v:<row>:<col>" a
--- line down, both counted from 0) in a direction, on a board `cols` boxes by `rows`: the key of the next line that
--- way that can still be drawn (`free(key)` says which can), or nil when there's none on the board that way.
--- Left and right keep to the line's own row of lines. Up and down go from a line across to a line down and back:
--- a half step to the left, then a half step to the right, so two presses come out in the same column.
function Screen_.dotsMove(free, cols, rows, key, side)
    local way, r, c = tostring(key):match("^([hv]):(%d+):(%d+)$")
    if not way then return nil end
    r, c = tonumber(r), tonumber(c)
    local function at(w, row, col)
        if row < 0 or col < 0 or row > (w == "h" and rows or rows - 1) or col > (w == "h" and cols - 1 or cols) then return nil end
        local k = w .. ":" .. row .. ":" .. col
        return free(k) and k or nil
    end
    if side == "w" or side == "e" then
        local step = side == "e" and 1 or -1
        local col = c + step
        while col >= 0 and col <= cols do
            local k = at(way, r, col)
            if k then return k end
            col = col + step
        end
        return nil
    end
    local down = side == "s"
    for _n = 1, rows * 2 + 2 do
        local next_way, next_r, first, second
        if way == "h" then
            -- (from a line across: the line down from its left end, or the one from its right end)
            next_way, next_r, first, second = "v", down and r or r - 1, c, c + 1
        else
            -- (from a line down: the line across to its right, or the one to its left)
            next_way, next_r, first, second = "h", down and r + 1 or r, c, c - 1
        end
        if next_r < 0 or next_r > (next_way == "h" and rows or rows - 1) then return nil end
        local k = at(next_way, next_r, first) or at(next_way, next_r, second)
        if k then return k end
        -- (both drawn already: on past them, in the same column)
        way, r = next_way, next_r
        c = math.max(0, math.min(way == "h" and cols - 1 or cols, first))
    end
    return nil
end

--- Where the 5-way goes from a square of a board of squares (Checkers) among the squares that can be pressed
--- (`keys`: a list of their names, "pc:<row>:<col>" a piece that can move and "to:<row>:<col>" a square the piece
--- picked up can go to; `key`: the one it's on) in a direction: the name of the one it goes to, or nil when there's
--- none that way on the board. Left and right go through them as they're read, a row after another, so every one of
--- them can be reached. Up and down go to the nearest row that has one, and in it to the one nearest this column
--- (the left one of two as near).
function Screen_.boardMove(keys, key, side)
    local function at(k)
        local r, c = tostring(k):match("^%a+:(%d+):(%d+)$")
        return tonumber(r), tonumber(c)
    end
    local r, c = at(key)
    if not r then return nil end
    local best, best_d
    for _i, k in ipairs(keys) do
        local kr, kc = at(k)
        if kr and k ~= key then
            local d
            if side == "e" or side == "w" then
                -- (how far on it is, read a row after another; back for left)
                local on = (kr - r) * 100 + (kc - c)
                if side == "w" then on = -on end
                if on > 0 then d = on end
            else
                local rows = side == "s" and kr - r or r - kr
                if rows > 0 then d = rows * 100 + math.abs(kc - c) * 2 + (kc > c and 1 or 0) end
            end
            if d and (not best_d or d < best_d) then best, best_d = k, d end
        end
    end
    return best
end

--- Where space `i` (0 to 39, from the corner at the foot on the right, clockwise) of a board to go round is drawn:
--- x, y, w, h and its side (0 the foot, 1 the left, 2 the top, 3 the right; nil a corner). The board's corner is at
--- (ox, oy); `corner` is a corner's side, `step` the short side of each of the nine spaces between two corners.
function Screen_.trackCell(i, ox, oy, corner, step)
    local far = corner + step * 9
    if i % 10 == 0 then
        return ox + ((i == 0 or i == 30) and far or 0), oy + ((i == 0 or i == 10) and far or 0), corner, corner, nil
    end
    if i < 10 then return ox + corner + (9 - i) * step, oy + far, step, corner, 0 end
    if i < 20 then return ox, oy + corner + (19 - i) * step, corner, step, 1 end
    if i < 30 then return ox + corner + (i - 21) * step, oy, step, corner, 2 end
    return ox + far, oy + corner + (i - 31) * step, corner, step, 3
end

--- Where the 5-way goes on a board to go round, from `key` ("sp:<space>" a space, "act:<what>" a button in the
--- board's middle) in a direction: along the side the space is on (round the corners too); from a side towards the
--- middle, the first of the middle's buttons (`acts`, their names from the top) when there are any; up and down
--- through those buttons. nil: nothing that way on the board (the nearest thing elsewhere is gone to instead).
function Screen_.trackMove(key, side, acts)
    acts = acts or {}
    local at = tonumber(tostring(key):match("^sp:(%d+)$"))
    if not at then
        for n, name in ipairs(acts) do
            if name == key then
                if side == "n" then return acts[n - 1] end
                if side == "s" then return acts[n + 1] end
            end
        end
        return nil
    end
    if at > 39 then return nil end
    -- (each side with its two corners: its first space, which way along it the numbers go up, which way the middle is)
    local sides = { { 0, "w", "n" }, { 10, "n", "e" }, { 20, "e", "s" }, { 30, "s", "w" } }
    local back = { n = "s", s = "n", e = "w", w = "e" }
    local inward = false
    for _i, line in ipairs(sides) do
        local from, up, mid = line[1], line[2], line[3]
        if (at >= from and at <= from + 10) or (from == 30 and at == 0) then
            local n = (at == 0 and from == 30) and 10 or at - from
            if side == up and n < 10 then return "sp:" .. (from + n + 1) % 40 end
            if side == back[up] and n > 0 then return "sp:" .. (from + n - 1) end
            if side == mid and n > 0 and n < 10 then inward = true end
        end
    end
    return inward and acts[1] or nil
end

--- The pieces of a board of squares (`a`, the hub's area) that can move now: { ["<row>:<col>"] = true } (rows and
--- columns from 1, as the board is drawn), how many there are, and the last of them (the only one, when there's one).
function Screen_.boardMovers(a)
    local movers, count, only = {}, 0, nil
    for r, row in ipairs(type(a) == "table" and type(a.cells) == "table" and a.cells or {}) do
        for c, cell in ipairs(type(row) == "table" and row or {}) do
            local to = type(cell) == "table" and cell.to
            if type(to) == "table" and type(to[1]) == "table" then
                only = r .. ":" .. c
                movers[only] = true
                count = count + 1
            end
        end
    end
    return movers, count, only
end

--- Where the piece on square `at` ("<row>:<col>", from 1) of board `a` can go: { ["<row>:<col>"] = { act (what's
--- sent to the hub), takes (it jumps a piece on the way) } }, and the first of those squares as the board is read.
--- (The hub counts a square's row and column from 0.)
function Screen_.boardGoes(a, at)
    local goes, first, first_n = {}, nil, nil
    local r, c = tostring(at):match("^(%d+):(%d+)$")
    local row = r and type(a) == "table" and type(a.cells) == "table" and a.cells[tonumber(r)]
    local cell = type(row) == "table" and row[tonumber(c)]
    for _i, to in ipairs(type(cell) == "table" and type(cell.to) == "table" and cell.to or {}) do
        local tr, tc = type(to) == "table" and tonumber(to.r), type(to) == "table" and tonumber(to.c)
        if tr and tc and type(to.act) == "string" then
            local name = (tr + 1) .. ":" .. (tc + 1)
            goes[name] = { act = to.act, takes = to.x == true }
            if not first_n or tr * 100 + tc < first_n then first, first_n = name, tr * 100 + tc end
        end
    end
    return goes, first
end

--- A crown on a piece that's a king, about (cx, cy): `hw` its half width, `hh` its half height. A band, and three
--- points on it.
function Screen_.crown(bb, cx, cy, hw, hh, ink)
    hw, hh = math.max(3, math.floor(hw)), math.max(3, math.floor(hh))
    local top, foot = cy - hh, cy + hh
    local band = math.max(2, math.floor(hh * 0.6))
    bb:paintRect(cx - hw, foot - band + 1, hw * 2 + 1, band, ink)
    local rows = foot - band + 1 - top
    for i = 0, rows - 1 do
        -- (each point widens down to the band: the middle one both ways, the outer two inwards)
        local wide = math.floor((i + 1) * (hw / 2) / rows)
        local row = top + i
        bb:paintRect(cx - wide, row, wide * 2 + 1, 1, ink)
        bb:paintRect(cx - hw, row, wide + 1, 1, ink)
        bb:paintRect(cx + hw - wide, row, wide + 1, 1, ink)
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

    Page = InputContainer:extend{ covers_fullscreen = true, name = "tablegame" }

    function Page:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        self.touch = Device:isTouchDevice()
        self.keys = Device:hasKeys() and not self.touch
        if Device:hasKeys() then
            local g = Device.input.group
            self.key_events = {
                TbClose = { { g.Back } },
                TbHome = { { "Home" } },
                TbUp = { { "Up" }, event = "TbMove", args = "n" },
                TbDown = { { "Down" }, event = "TbMove", args = "s" },
                TbLeft = { { "Left" }, event = "TbMove", args = "w" },
                TbRight = { { "Right" }, event = "TbMove", args = "e" },
                TbPress = { { "Press" } },
            }
        end
        if self.touch then
            local range = function() return self.dimen end
            self.ges_events = { TbTap = { GestureRange:new{ ges = "tap", range = range } } }
            if self.room.kind == "wordrace" or self.room.kind == "wordcoop" then
                for name, ges in pairs({ TbSwipe="swipe", TbPan="pan", TbHoldPan="hold_pan",
                        TbPanRelease="pan_release", TbHoldRelease="hold_release" }) do
                    self.ges_events[name] = { GestureRange:new{ ges=ges, range=range } }
                end
            end
        end
        self.widgets, self.targets, self.picks, self.note = {}, {}, {}, ""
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

    function Page:box(str, f, width, height)
        local w = TextBoxWidget:new{ text = str, face = f, width = width, height = height, height_adjust = true, height_overflow_show_ellipsis = height ~= nil,
            alignment = "left" }
        self.widgets[#self.widgets + 1] = w
        return w
    end

    --- The table as the hub last said it (before the first answer: nothing on it yet).
    function Page:view()
        local v = self.room.view
        if type(v) == "table" then
            -- (a table laid out in a way this GZreader doesn't know yet: nothing of it is drawn wrongly)
            if (tonumber(v.v) or 1) > Tables().VIEW then
                return { title = v.title, state = "newer", status = _("This game needs a newer GZreader than this Kindle has. Update GZreader, then open it again."),
                    seats = {}, areas = {}, buttons = {} }
            end
            return v
        end
        return { title = Tables().title(self.room.kind), state = "loading", status = _("Fetching the table…"), seats = {}, areas = {}, buttons = {} }
    end

    --- Something that can be pressed: where it is, a name for it that lasts from one drawing to the next, what it does.
    --- `area`: the area it's part of, when that area has a way of its own for the 5-way (AREAS[type].move).
    function Page:target(key, x, y, w, h, run, area)
        -- (kept from the screen's own corner, as taps come)
        self.targets[#self.targets + 1] = { key = key, x = x - self.dimen.x, y = y - self.dimen.y, w = w, h = h, run = run, area = area }
    end

    --- What the player has picked in area `a` (a set of places, from 0 as the hub counts them), kept while the table
    --- hasn't moved on; it starts as the hub has it (the dice kept at the last roll).
    function Page:picked(a)
        local view = self:view()
        local id = tostring(a.id or a.type)
        local p = self.picks[id]
        if not p or p.rev ~= view.rev then
            p = { rev = view.rev, set = {} }
            for i, d in ipairs(type(a.dice) == "table" and a.dice or {}) do if d.held then p.set[i - 1] = true end end
            self.picks[id] = p
        end
        return p.set
    end

    --- The piece picked up on board `a` (its square's name, "<row>:<col>" from 1), kept while the table hasn't moved
    --- on and that piece can still move. `movers`: the squares of the pieces that can move ({ [name] = true }), `n` of
    --- them, `only` the one when there's just one: that one is picked up from the start (a jump to go on with).
    --- Returns the pick itself: { rev, at, was (the piece last picked up or put down: where the 5-way stays) }.
    function Page:boardPick(a, movers, n, only)
        local view = self:view()
        local id = tostring(a.id or a.type)
        self.board_picks = self.board_picks or {}
        local p = self.board_picks[id]
        if not p or p.rev ~= view.rev then
            p = { rev = view.rev }
            self.board_picks[id] = p
        end
        if p.at and not movers[p.at] then p.at = nil end
        if n == 1 then p.at = only end
        return p
    end

    --- A piece that can move, pressed: it's picked up; pressed again it's put down, while there's another to choose
    --- (`count`: how many can move). `pick`: Page:boardPick's.
    function Page:boardPress(pick, name, count)
        if pick.at == name and count > 1 then pick.at = nil else pick.at = name end
        pick.was = name
        self.note = ""
        return self:redraw()
    end

    --- The space of a board to go round (`a`) that its player pressed, to see what it is: { at (0 to 39, or nil: the
    --- one the hub points at is shown), focus }. Kept while the hub points at the same space; when it points
    --- somewhere new (someone landed), that is shown.
    function Page:trackPick(a)
        local id = tostring(a.id or a.type)
        local focus = tonumber(a.focus)
        self.track_picks = self.track_picks or {}
        local p = self.track_picks[id]
        if not p or p.focus ~= focus then
            p = { focus = focus }
            self.track_picks[id] = p
        end
        return p
    end

    --- A space pressed: it's shown in the board's middle; pressed again, it's let go.
    function Page:trackPress(pick, at)
        if pick.at == at then pick.at = nil else pick.at = at end
        self.note = ""
        return self:redraw()
    end

    --- The form on the table that's typed into now (with `key`: only the one of that name), or nil.
    function Page:form(key)
        for _i, a in ipairs(type(self:view().areas) == "table" and self:view().areas or {}) do
            if type(a) == "table" and a.type == "form" and type(a.rows) == "table" and (key == nil or Screen_.formKey(a) == key) then
                for _j, row in ipairs(a.rows) do
                    if type(row) == "table" and type(row.act) == "string" and tonumber(row.max) then return a end
                end
            end
        end
        return nil
    end

    --- What's typed into form `a` on this Kindle: kept by the form's name (a round's), and dropped when the table has
    --- another. `vals`: a line's text as typed; `sent`: as the hub last took it.
    function Page:drafts(a)
        local key = Screen_.formKey(a)
        if not self.draft or self.draft.key ~= key then self.draft = { key = key, vals = {}, sent = {} } end
        return self.draft
    end

    --- Line `i` of form `a` as it stands: what was typed here, else what the hub has.
    function Page:typed(a, i)
        local v = self:drafts(a).vals[i]
        if v ~= nil then return v end
        local row = type(a.rows) == "table" and a.rows[i]
        return type(row) == "table" and tostring(row.v or "") or ""
    end

    --- The seconds a timed round has left: what the hub said when the table came, less the time since. nil: no clock.
    function Page:left()
        for _i, a in ipairs(type(self:view().areas) == "table" and self:view().areas or {}) do
            if type(a) == "table" and a.type == "form" and tonumber(a.left) then
                return tonumber(a.left) - math.max(0, os.time() - (tonumber(self.room.view_at) or os.time()))
            end
        end
        return nil
    end

    --- A timed round's clock: what's said of the time left is drawn again as it runs down (each minute, then at 30
    --- seconds); a few seconds before the end what's being typed is kept; at the end the table is fetched again,
    --- which is when the hub ends the round for everyone.
    function Page:clock()
        if self.room.practice then
            if self.tick then UIManager:unschedule(self.tick); self.tick = nil end
            local delay = require("gzreader_practice").delay(self.room.practice)
            if delay then
                self.tick = function() if not self.closed then self:fetch() end end
                UIManager:scheduleIn(delay, self.tick)
            end
            return
        end
        if self.tick then UIManager:unschedule(self.tick); self.tick = nil end
        if self.closed then return end
        local left = self:left()
        if not left then return end
        if left <= -1 then
            -- (asked once a table: a hub whose clock runs behind this Kindle's is asked again when its table comes)
            if self.clock_asked == self.room.view then return end
            self.clock_asked = self.room.view
            return self:fetch()
        end
        local mark = Screen_.nextMark(left)
        self.tick = function()
            self.tick = nil
            if self.closed then return end
            if mark == 4 and self.input then
                -- (nearly out of time with the keyboard open: what's typed is kept, not lost with the round)
                self.nearly = self.input.key
                self.input.keep()
                self.note = _("Time's nearly up: what you were typing is kept.")
            end
            if not self.input then self:redraw() end
            self:clock()
        end
        UIManager:scheduleIn(math.max(0.2, left - mark), self.tick)
    end

    --- A line of a form that's typed: the keyboard, with what's there now. Keep puts it on the form; Next keeps it
    --- and opens the line after.
    function Page:write(a, i)
        local row = type(a.rows) == "table" and a.rows[i]
        if type(row) ~= "table" or self.input then return true end
        local InputDialog = require("ui/widget/inputdialog")
        local key = Screen_.formKey(a)
        local after
        for j = i + 1, #a.rows do
            if not after and type(a.rows[j]) == "table" and type(a.rows[j].act) == "string" and tonumber(a.rows[j].max) then after = j end
        end
        local input
        local function shut()
            UIManager:close(input)
            self.input = nil
            if self.stale then
                self.stale = nil
                self:redraw()
            end
        end
        local function keep(onward)
            local text = Screen_.clean(input:getInputText(), row.max)
            shut()
            local form = self:form(key)
            if not form then return self:redraw() end -- (the round ended while it was open)
            self:put(form, i, text)
            if onward and after then return self:write(form, after) end
        end
        local keys = {
            { text = _("Cancel"), id = "close", callback = shut },
            { text = _("Keep"), is_enter_default = after == nil, callback = function() keep(false) end },
        }
        if after then keys[#keys + 1] = { text = _("Next"), is_enter_default = true, callback = function() keep(true) end } end
        input = InputDialog:new{
            title = tostring(row.t or ""),
            description = type(a.head) == "string" and T(_("Something beginning with %1."), a.head) or nil,
            input = self:typed(a, i),
            buttons = { keys },
        }
        self.input = { dialog = input, key = key, keep = function() keep(false) end }
        UIManager:show(input)
        input:onShowKeyboard()
        return true
    end

    --- Something typed on line `i` of form `a`: on the screen at once, and on its way to the hub.
    function Page:put(a, i, text)
        self:drafts(a).vals[i] = text
        self.note = ""
        self:redraw()
        self:flush()
    end

    --- What's typed and not yet with the hub goes there, an answer at a time, quietly: nothing is drawn again for it
    --- (it's on the screen already) and nobody else's Kindle is told. The log has that a line was written, by its
    --- number, and never what it says.
    function Page:flush()
        if self.closed or self.room.sending then return end
        local a = self:form()
        if not a or a.local_only then return end
        local d = self:drafts(a)
        for i, row in ipairs(a.rows) do
            local v = d.vals[i]
            if v ~= nil and v ~= d.sent[i] and type(row) == "table" and type(row.act) == "string" and tonumber(row.max) then
                self.quiet = true
                Tables().act(self.plugin, self.room, row.act, v, function(note, failed)
                    self.quiet = false
                    if self.closed or note == nil then return end
                    local waiting = self.pending
                    self.pending = nil
                    if failed then
                        -- (refused: the round has ended, most likely. The table as it is now says.)
                        self.note = note
                        return self:fetch()
                    end
                    if self.draft == d then d.sent[i] = v end
                    self:clock()
                    -- (a button pressed while this was on its way: now)
                    if waiting then return self:act(waiting[1], waiting[2]) end
                    return self:flush()
                end)
                return
            end
        end
    end

    function Page:redraw(flash)
        UIManager:setDirty(self, flash and "flashui" or "ui")
        return true
    end

    ---------------------------------------------------------------- the areas

    local AREAS = {}

    -- Dice in a row. `pick`: each can be tapped to keep it (it sits lower, shaded, with KEPT under it).
    AREAS.dice = {
        want = function(_page, a, w)
            local n = math.max(1, #(type(a.dice) == "table" and a.dice or {}))
            local d = math.min(S(92), math.floor((w - S(10) * (n - 1)) / n))
            local label = S(20)
            return { want = d + label + S(6), min = math.max(S(34), math.floor(d * 0.55)) + label }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local dice = type(a.dice) == "table" and a.dice or {}
            local n = math.max(1, #dice)
            local label = S(20)
            local gap = math.max(S(6), math.floor(w * 0.02))
            local d = math.max(S(20), math.min(h - label, math.floor((w - gap * (n - 1)) / n)))
            local x0 = x + math.floor((w - (d * n + gap * (n - 1))) / 2)
            local kept = a.pick and page:picked(a) or nil
            local face = Font:getFace("smallinfofontbold", sizeFor(label * 0.62))
            local thick = math.max(2, S(3))
            for i, die in ipairs(dice) do
                local dx = x0 + (i - 1) * (d + gap)
                local v = tonumber(die.v) or 0
                local held = (kept and kept[i - 1]) or (not kept and die.held == true)
                local r = math.floor(d * 0.16)
                if v == 0 then
                    -- (not rolled yet: an empty place)
                    bb:paintRoundedRect(dx, y, d, d, shade(0.08), r)
                    bb:paintBorder(dx, y, d, d, math.max(1, S(1)), shade(0.45), r)
                else
                    bb:paintRoundedRect(dx + S(3), y + S(3), d, d, shade(0.55), r)
                    bb:paintRoundedRect(dx, y, d, d, held and shade(0.22) or white, r)
                    if held then GC().rounded(bb, dx, y, d, d, GC().YELLOW, nil, r) end
                    bb:paintBorder(dx, y, d, d, held and thick + math.max(1, S(1)) or thick, black, r)
                    local step = d / 4
                    local pr = math.max(2, math.floor(d * 0.085))
                    for _k, at in ipairs(Screen_.PIPS[v] or {}) do
                        local col, row = (at - 1) % 3, math.floor((at - 1) / 3)
                        GC().disc(bb, dx + math.floor(step * (col + 1)), y + math.floor(step * (row + 1)), pr, black)
                    end
                    if held then
                        local l = page:text(_("KEPT"), face, d + gap)
                        l:paintTo(bb, dx + math.floor((d - l:getSize().w) / 2), y + d + S(2))
                    end
                end
                if a.pick and v > 0 then
                    page:target("die:" .. i, dx, y, d, d + label, function()
                        kept[i - 1] = not kept[i - 1] or nil
                        page.note = ""
                        return page:redraw()
                    end)
                end
            end
        end,
    }

    -- A score sheet: a column a player, a row a box. A box the player can fill shows what it would score, outlined.
    AREAS.sheet = {
        want = function(_page, a, _w)
            local rows = #(type(a.rows) == "table" and a.rows or {}) + 1
            return { want = rows * S(40), min = rows * S(21) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols = type(a.cols) == "table" and a.cols or {}
            local rows = type(a.rows) == "table" and a.rows or {}
            local n = math.max(1, #cols)
            local row_h = math.floor(h / (#rows + 1))
            local label_w = math.max(S(120), math.floor(w * (n <= 2 and 0.44 or n <= 4 and 0.36 or 0.3)))
            local cell_w = math.min(S(150), math.floor((w - label_w) / n))
            local tw = label_w + cell_w * n
            local x0 = x + math.floor((w - tw) / 2)
            local size = sizeFor(math.min(row_h * 0.56, S(22)))
            local face, bold = Font:getFace("smallinfofont", size), Font:getFace("smallinfofontbold", size)
            local thin, thick = math.max(1, S(1)), math.max(2, S(2))
            local pad = S(6)
            -- your own column, shaded all the way down
            for i, c in ipairs(cols) do
                if c.me then
                    local cx = x0 + label_w + (i - 1) * cell_w
                    bb:paintRect(cx, y, cell_w, row_h * (#rows + 1), shade(0.08))
                    GC().rect(bb, cx, y, cell_w, row_h * (#rows + 1), GC().PALE, nil)
                end
            end
            -- the names along the top: whose turn it is is underlined
            for i, c in ipairs(cols) do
                local cx = x0 + label_w + (i - 1) * cell_w
                local name = page:text(c.me and _("You") or tostring(c.t or ""), bold, cell_w - S(4))
                local nx = cx + math.floor((cell_w - name:getSize().w) / 2)
                name:paintTo(bb, nx, y + math.floor((row_h - name:getSize().h) / 2))
                if c.turn then bb:paintRect(nx, y + row_h - thick - S(2), name:getSize().w, thick + thin, black) end
            end
            bb:paintRect(x0, y + row_h - thin, tw, thick, black)
            for r, row in ipairs(rows) do
                local ry = y + r * row_h
                if row.rule then bb:paintRect(x0, ry - thin, tw, thick, black) else bb:paintRect(x0, ry, tw, thin, shade(0.3)) end
                local f = row.bold and bold or face
                local l = page:text(tostring(row.t or ""), f, label_w - pad)
                l:paintTo(bb, x0 + pad, ry + math.floor((row_h - l:getSize().h) / 2))
                for i, cell in ipairs(type(row.cells) == "table" and row.cells or {}) do
                    local cx = x0 + label_w + (i - 1) * cell_w
                    local str = tostring(cell.t or "")
                    if type(cell.act) == "string" then
                        -- (a box you can fill now: what it would score, in an outline to press)
                        local bw, bh = math.min(cell_w - S(8), S(96)), row_h - math.max(2, S(4))
                        local bx, by = cx + math.floor((cell_w - bw) / 2), ry + math.floor((row_h - bh) / 2) + thin
                        bb:paintRoundedRect(bx, by, bw, bh, white, S(6))
                        bb:paintBorder(bx, by, bw, bh, thick, shade(0.7), S(6))
                        GC().border(bb, bx, by, bw, bh, thick, GC().BLUE, nil, S(6))
                        local t = page:text(str, bold, bw - S(4))
                        t:paintTo(bb, bx + math.floor((bw - t:getSize().w) / 2), by + math.floor((bh - t:getSize().h) / 2))
                        local act = cell.act
                        page:target("act:" .. act, bx, by, bw, bh, function() return page:act(act) end)
                    elseif str ~= "" then
                        local t = page:text(str, f, cell_w - S(4))
                        t:paintTo(bb, cx + math.floor((cell_w - t:getSize().w) / 2), ry + math.floor((row_h - t:getSize().h) / 2))
                    end
                end
            end
            bb:paintRect(x0, y + row_h * (#rows + 1) - thin, tw, thin, shade(0.5))
        end,
    }

    -- A board of places in rows. "holes": a frame the discs drop into. A column with something to do is pressed
    -- anywhere in it (col_acts); a place with something to do of its own is pressed itself.
    AREAS.grid = {
        want = function(_page, a, w)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local cell = math.min(S(104), math.floor((w - S(16)) / cols))
            return { want = cell * rows + S(22), min = math.max(S(20), math.floor(cell * 0.4)) * rows + S(22) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local cells = type(a.cells) == "table" and a.cells or {}
            local pad = S(8)
            local cell = math.max(S(10), math.min(math.floor((w - pad * 2) / cols), math.floor((h - pad * 2 - S(6)) / rows)))
            local gw, gh = cell * cols + pad * 2, cell * rows + pad * 2
            local gx, gy = x + math.floor((w - gw) / 2), y + math.floor((h - gh) / 2)
            local r = S(12)
            -- the frame: grey, blue on a colour screen
            bb:paintRoundedRect(gx + S(3), gy + S(4), gw, gh, shade(0.6), r)
            bb:paintRoundedRect(gx, gy, gw, gh, shade(0.28), r)
            GC().rounded(bb, gx, gy, gw, gh, Screen_.FRAME, nil, r)
            bb:paintBorder(gx, gy, gw, gh, math.max(2, S(2)), black, r)
            local rad = math.max(3, math.floor(cell * 0.41))
            local mine = tonumber(a.mine)
            for row = 1, rows do
                local line = type(cells[row]) == "table" and cells[row] or {}
                for col = 1, cols do
                    local c = type(line[col]) == "table" and line[col] or {}
                    local cx, cy = gx + pad + (col - 1) * cell + math.floor(cell / 2), gy + pad + (row - 1) * cell + math.floor(cell / 2)
                    Screen_.piece(bb, cx, cy, rad, tonumber(c.p), c.m, mine)
                    if type(c.act) == "string" and not (type(a.col_acts) == "table" and a.col_acts[col]) then
                        local act = c.act
                        page:target("at:" .. row .. "," .. col, cx - math.floor(cell / 2), cy - math.floor(cell / 2), cell, cell, function() return page:act(act) end)
                    end
                end
            end
            -- a column to press: all of it. The 5-way starts on the one nearest the middle
            local best, best_d
            for col = 1, cols do
                local act = type(a.col_acts) == "table" and a.col_acts[col]
                if type(act) == "string" then
                    page:target("col:" .. col, gx + pad + (col - 1) * cell, gy + pad, cell, cell * rows, function() return page:act(act) end)
                    local d = math.abs(col - (cols + 1) / 2)
                    if not best_d or d < best_d then best, best_d = "col:" .. col, d end
                end
            end
            if best then page.prefer_key = page.prefer_key or best end
        end,
    }

    -- A square of dots (Dots and Boxes). A line that's drawn is a thick bar between its two dots, and the last one
    -- drawn has a white core. A line that can be drawn is dotted, with room to press round its middle: half the way
    -- between its dots, and half a box deep, so the lines round a dot don't share a place. A box that's taken has its
    -- owner's letter in it; yours are shaded.
    AREAS.dots = {
        want = function(_page, a, w)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local cell = math.min(S(118), math.floor((w - S(28)) / cols))
            return { want = cell * rows + S(28), min = math.max(S(30), math.floor(cell * 0.45)) * rows + S(28) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local pad = S(14)
            local cell = math.max(S(14), math.min(math.floor((w - pad * 2) / cols), math.floor((h - pad * 2) / rows)))
            local gx, gy = x + math.floor((w - cell * cols) / 2), y + math.floor((h - cell * rows) / 2)
            local dot = math.max(3, math.floor(cell * 0.085))
            local bar = math.max(3, math.floor(cell * 0.1))
            local thin = math.max(1, S(1))
            local mine = tonumber(a.mine)
            local marks = type(a.marks) == "table" and a.marks or {}
            local function cellOf(list, r, c)
                local row = type(list) == "table" and list[r]
                local one = type(row) == "table" and row[c]
                return type(one) == "table" and one or {}
            end
            -- the boxes that are taken, under the lines
            local letter = Font:getFace("smallinfofontbold", sizeFor(cell * 0.42))
            for r = 1, rows do
                for c = 1, cols do
                    local box = cellOf(a.boxes, r, c)
                    local owner = tonumber(box.s)
                    if owner then
                        local bx, by = gx + (c - 1) * cell, gy + (r - 1) * cell
                        if owner == mine then
                            bb:paintRect(bx, by, cell, cell, shade(0.14))
                            GC().rect(bb, bx, by, cell, cell, GC().PALE, nil)
                        else
                            GC().rect(bb, bx, by, cell, cell, Screen_.BOXES[owner % #Screen_.BOXES + 1], nil)
                        end
                        local mark = marks[owner + 1]
                        if type(mark) == "string" or type(mark) == "number" then
                            local l = page:text(tostring(mark), letter, cell - S(4))
                            l:paintTo(bb, bx + math.floor((cell - l:getSize().w) / 2), by + math.floor((cell - l:getSize().h) / 2))
                        end
                        -- (taken by the last line drawn: a frame inside it)
                        if box.m == "new" then
                            local inset = bar + math.max(2, S(3))
                            bb:paintBorder(bx + inset, by + inset, cell - inset * 2, cell - inset * 2, math.max(2, S(2)), black)
                        end
                    end
                end
            end
            -- the lines: across (`way` "h": row 0 is the top edge) and down ("v": column 0 is the left edge)
            local near, near_d
            local function line(way, r, c)
                local one = cellOf(way == "h" and a.h or a.v, r + 1, c + 1)
                local lx, ly = gx + c * cell, gy + r * cell
                local across = way == "h"
                if one.on then
                    local thick = one.m == "last" and bar + math.max(2, math.floor(bar * 0.8)) or bar
                    if across then bb:paintRect(lx, ly - math.floor(thick / 2), cell, thick, black)
                    else bb:paintRect(lx - math.floor(thick / 2), ly, thick, cell, black) end
                    if one.m == "last" then
                        -- (the last one drawn: thicker, with a white core, so it's found at a glance)
                        local core = math.max(1, math.floor(thick / 3))
                        if across then bb:paintRect(lx + dot + thin, ly - math.floor(core / 2), cell - (dot + thin) * 2, core, white)
                        else bb:paintRect(lx - math.floor(core / 2), ly + dot + thin, core, cell - (dot + thin) * 2, white) end
                    end
                    return
                end
                local dash = math.max(2, math.floor(cell / 16))
                for k = dot + dash, cell - dot - dash * 2, dash * 2 do
                    if across then bb:paintRect(lx + k, ly, dash, thin, shade(0.5)) else bb:paintRect(lx, ly + k, thin, dash, shade(0.5)) end
                end
                if type(one.act) == "string" then
                    local act, q = one.act, math.floor(cell / 4)
                    local tx, ty, tw, th
                    if across then tx, ty, tw, th = lx + q, ly - q, cell - q * 2, q * 2 else tx, ty, tw, th = lx - q, ly + q, q * 2, cell - q * 2 end
                    local key = way .. ":" .. r .. ":" .. c
                    page:target(key, tx, ty, tw, th, function() return page:act(act) end, a)
                    -- (keys: the 5-way starts on the line nearest the middle of the board)
                    local d = math.abs(tx + tw / 2 - (gx + cell * cols / 2)) + math.abs(ty + th / 2 - (gy + cell * rows / 2))
                    if not near_d or d < near_d then near, near_d = key, d end
                end
            end
            for r = 0, rows do for c = 0, cols - 1 do line("h", r, c) end end
            for r = 0, rows - 1 do for c = 0, cols do line("v", r, c) end end
            for r = 0, rows do
                for c = 0, cols do GC().disc(bb, gx + c * cell, gy + r * cell, dot, black) end
            end
            if near then page.prefer_key = page.prefer_key or near end
        end,
        -- (keys: from line to line as the board is laid out, not to whatever is nearest)
        move = function(page, a, key, side)
            local free = {}
            for _i, t in ipairs(page.targets) do if t.area == a then free[t.key] = true end end
            return Screen_.dotsMove(function(k) return free[k] end, math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1), key, side)
        end,
    }

    -- A board of squares (Checkers), played on its dark ones. A piece that can be moved is pressed, then the square
    -- it goes to; which piece is picked up is kept by the page (Page:boardPick). A piece that can move has a white
    -- ring round it; the one picked up sits on a white square in a heavy frame, and the squares it can go to have a
    -- dot (with a ring round it where going there takes a piece). The piece that moved last has a frame in its square, and so
    -- has every square it left; a cross is where a piece was taken. A king has a crown on it.
    AREAS.board = {
        want = function(_page, a, w)
            local cols, rows = math.max(1, tonumber(a.cols) or 8), math.max(1, tonumber(a.rows) or 8)
            local cell = math.min(S(92), math.floor((w - S(8)) / cols))
            return { want = cell * rows + S(8), min = math.max(S(22), math.floor(cell * 0.45)) * rows + S(8) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols, rows = math.max(1, tonumber(a.cols) or 8), math.max(1, tonumber(a.rows) or 8)
            local cells = type(a.cells) == "table" and a.cells or {}
            local edge = math.max(2, S(2))
            local cell = math.max(S(12), math.min(math.floor((w - edge * 2) / cols), math.floor((h - edge * 2) / rows)))
            local gx, gy = x + math.floor((w - cell * cols) / 2), y + math.floor((h - cell * rows) / 2)
            local thin = math.max(1, S(1))
            local function cellOf(r, c)
                local row = type(cells[r]) == "table" and cells[r]
                local one = row and row[c]
                return type(one) == "table" and one or {}
            end
            -- which pieces can move, the one picked up, and where it can go
            local movers, count, only = Screen_.boardMovers(a)
            local pick = page:boardPick(a, movers, count, only)
            local goes, first_to = {}, nil
            if pick.at then goes, first_to = Screen_.boardGoes(a, pick.at) end
            -- the board: a frame, the light squares white, the dark ones grey (slate on a colour screen)
            bb:paintRect(gx - edge + S(3), gy - edge + S(4), cell * cols + edge * 2, cell * rows + edge * 2, shade(0.6))
            bb:paintRect(gx - edge, gy - edge, cell * cols + edge * 2, cell * rows + edge * 2, black)
            bb:paintRect(gx, gy, cell * cols, cell * rows, white)
            local dark_odd = tonumber(a.shade) ~= 0
            local rad = math.max(3, math.floor(cell * 0.37))
            local frame = math.max(2, math.floor(cell * 0.06))
            local near, near_d
            for r = 1, rows do
                for c = 1, cols do
                    local one = cellOf(r, c)
                    local sx, sy = gx + (c - 1) * cell, gy + (r - 1) * cell
                    local cx, cy = sx + math.floor(cell / 2), sy + math.floor(cell / 2)
                    local name = r .. ":" .. c
                    local picked = pick.at == name
                    -- (rows and columns from 0, as the hub counts them, say which squares are the dark ones)
                    if ((r - 1 + c - 1) % 2 == 1) == dark_odd and not picked then
                        bb:paintRect(sx, sy, cell, cell, shade(0.4))
                        GC().rect(bb, sx, sy, cell, cell, Screen_.SQUARE, nil)
                    end
                    if picked then
                        -- (the piece picked up: on a white square in a heavy frame)
                        bb:paintBorder(sx + thin, sy + thin, cell - thin * 2, cell - thin * 2, frame + thin, black)
                    elseif one.m == "last" or one.m == "from" then
                        -- (where the piece that moved last is, and each square it left: a white frame inside the square)
                        bb:paintBorder(sx + frame, sy + frame, cell - frame * 2, cell - frame * 2, math.max(2, math.floor(frame * 0.7)), white)
                    end
                    local tone = tonumber(one.p)
                    if tone == 0 or tone == 1 then
                        if movers[name] and not picked then GC().disc(bb, cx, cy, rad + math.max(2, math.floor(cell * 0.06)), white) end
                        Screen_.piece(bb, cx, cy, rad, tone)
                        if one.k == true then
                            -- (white on a black piece, black on any other)
                            local ink = (tone == 0 and not GC().on()) and white or black
                            Screen_.crown(bb, cx, cy, rad * 0.5, rad * 0.3, ink)
                        end
                    elseif one.m == "gone" and not goes[name] then
                        -- (a piece was taken here: a cross)
                        local arm, dot = math.floor(cell * 0.2), math.max(2, math.floor(cell * 0.045))
                        for k = -arm, arm do
                            bb:paintRect(cx + k - math.floor(dot / 2), cy + k - math.floor(dot / 2), dot, dot, white)
                            bb:paintRect(cx + k - math.floor(dot / 2), cy - k - math.floor(dot / 2), dot, dot, white)
                        end
                    end
                    if goes[name] then
                        -- (the piece picked up can go here: a dot; with a ring round it where it takes a piece on the
                        -- way, which no piece looks like)
                        local to = goes[name]
                        local dot = math.max(3, math.floor(cell * 0.13))
                        if to.takes then
                            local ring = math.floor(cell * 0.3)
                            GC().disc(bb, cx, cy, ring + math.max(2, thin * 2), white)
                            GC().disc(bb, cx, cy, ring, black)
                            GC().disc(bb, cx, cy, ring - math.max(2, math.floor(cell * 0.06)), white)
                        else
                            GC().disc(bb, cx, cy, dot + math.max(2, thin * 2), white)
                        end
                        GC().disc(bb, cx, cy, dot, black)
                        page:target("to:" .. name, sx, sy, cell, cell, function() return page:act(to.act) end, a)
                    elseif movers[name] then
                        page:target("pc:" .. name, sx, sy, cell, cell, function() return page:boardPress(pick, name, count) end, a)
                        -- (keys: the 5-way starts on the piece nearest the middle of the board)
                        local d = math.abs(c - (cols + 1) / 2) + math.abs(r - (rows + 1) / 2)
                        if not near_d or d < near_d then near, near_d = "pc:" .. name, d end
                    end
                end
            end
            -- (keys: with a piece picked up the 5-way goes to where it can go; put down again, it stays on that piece)
            local start = (first_to and "to:" .. first_to) or (pick.was and movers[pick.was] and "pc:" .. pick.was) or near
            if start then page.prefer_key = page.prefer_key or start end
        end,
        -- (keys: through the pieces and squares as the board is read, not to whatever is nearest)
        move = function(page, a, key, side)
            local keys = {}
            for _i, t in ipairs(page.targets) do if t.area == a then keys[#keys + 1] = t.key end end
            return Screen_.boardMove(keys, key, side)
        end,
    }

    -- A board to go round (Property Lane): forty spaces round a square, the corners bigger. A street has its set's
    -- band along the board's edge (two greys turn about; the set's colour on a colour screen), with its houses in it.
    -- In a space: its price, a sign, or its owner's letter in a box (struck through when it's mortgaged), and whoever
    -- stands there, as discs with their letters (this player's is the white one; a cell round one held in the jail,
    -- not visiting). In the middle: the dice, the card
    -- just turned over, and the space pressed (or the one the hub points at): what it is and, when it's this
    -- player's to deal with, buttons for what they may do with it.
    AREAS.track = {
        want = function(_page, _a, w)
            local side = math.min(w, S(1100))
            return { want = side, min = math.floor(side * 0.55) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local spaces = type(a.spaces) == "table" and a.spaces or {}
            local marks = type(a.marks) == "table" and a.marks or {}
            local mine = tonumber(a.mine)
            local thin = math.max(1, S(1))
            local corner = math.floor(math.min(w, h) * 1.6 / 12.2)
            local step = math.floor((math.min(w, h) - corner * 2) / 9)
            local whole = corner * 2 + step * 9
            local ox, oy = x + math.floor((w - whole) / 2), y + math.floor((h - whole) / 2)
            local band = math.max(4, math.floor(corner * 0.22))
            local pick = page:trackPick(a)
            local shown = pick.at or tonumber(a.focus)
            local small = Font:getFace("smallinfofont", sizeFor(math.max(11, step * 0.3)))
            local bold = Font:getFace("smallinfofontbold", sizeFor(math.max(11, step * 0.3)))
            local rad = math.max(5, math.floor(step * 0.2))
            -- (a face for `str` no wider than `room`: a size smaller when it wouldn't fit at `size`)
            local function fitted(str, name, size, room)
                local face = Font:getFace(name, sizeFor(size))
                local probe = TextWidget:new{ text = str, face = face }
                local wide = tonumber(probe:getSize().w)
                probe:free()
                if wide and wide > room then face = Font:getFace(name, sizeFor(math.max(7, size * room / wide))) end
                return face
            end
            local letters = {}
            local function letter(mark)
                letters[mark] = letters[mark] or fitted(mark, "smallinfofontbold", math.max(9, rad * 1.25), rad * 1.5)
                return letters[mark]
            end
            bb:paintRect(ox + S(3), oy + S(4), whole, whole, shade(0.6))
            bb:paintRect(ox, oy, whole, whole, white)
            local function centred(widget, cx, cy)
                widget:paintTo(bb, cx - math.floor(widget:getSize().w / 2), cy - math.floor(widget:getSize().h / 2))
            end
            local players = type(a.players) == "table" and a.players or {}
            local function token(cx, cy, seat)
                local me = seat == mine
                -- (held in the jail, not visiting it: a cell round the token)
                if type(players[seat + 1]) == "table" and players[seat + 1].jail == true then
                    local cell = rad + thin * 2
                    bb:paintRect(cx - cell, cy - cell, cell * 2 + 1, cell * 2 + 1, white)
                    bb:paintBorder(cx - cell, cy - cell, cell * 2 + 1, cell * 2 + 1, math.max(1, thin * 2), black)
                end
                if me then
                    GC().disc(bb, cx, cy, rad, white)
                    GC().circle(bb, cx, cy, rad, GC().YELLOW, nil)
                    GC().disc(bb, cx, cy, rad, black, math.max(2, math.floor(rad * 0.3)))
                else
                    GC().disc(bb, cx, cy, rad, black)
                end
                local mark = tostring(marks[seat + 1] or "?")
                centred(page:text(mark, letter(mark), rad * 3, me and black or white), cx, cy)
            end
            for i = 0, 39 do
                local sp = type(spaces[i + 1]) == "table" and spaces[i + 1] or {}
                local cx0, cy0, cw, ch, side = Screen_.trackCell(i, ox, oy, corner, step)
                bb:paintBorder(cx0, cy0, cw + thin, ch + thin, thin, black)
                -- what's left of the space beside its band
                local ix, iy, iw, ih = cx0 + thin, cy0 + thin, cw - thin, ch - thin
                local group = tonumber(sp.g)
                if group and side then
                    local bx, by, bw, bh = ix, iy, iw, band
                    if side == 0 then by = cy0 + ch - band; ih = ih - band
                    elseif side == 2 then iy = iy + band; ih = ih - band
                    elseif side == 1 then bw, bh = band, ih; ix = ix + band; iw = iw - band
                    else bx, bw, bh = cx0 + cw - band, band, ih; iw = iw - band end
                    bb:paintRect(bx, by, bw, bh, shade(group % 2 == 0 and 0.62 or 0.3))
                    GC().rect(bb, bx, by, bw, bh, Screen_.SETS[group % #Screen_.SETS + 1], nil)
                    -- its houses, in the band: white squares; a hotel is one long one
                    local built = tonumber(sp.h) or 0
                    local q = math.max(3, math.floor(band * 0.5))
                    local long = (side == 0 or side == 2) and bw or bh
                    local count, len = built == 5 and 1 or built, built == 5 and q * 2 + thin * 2 or q
                    local at0 = math.floor((long - count * len - (count - 1) * thin * 2) / 2)
                    for k = 0, count - 1 do
                        local hx, hy, hw, hh
                        if side == 0 or side == 2 then hx, hy, hw, hh = bx + at0 + k * (len + thin * 2), by + math.floor((bh - q) / 2), len, q
                        else hx, hy, hw, hh = bx + math.floor((bw - q) / 2), by + at0 + k * (len + thin * 2), q, len end
                        bb:paintRect(hx - thin, hy - thin, hw + thin * 2, hh + thin * 2, black)
                        bb:paintRect(hx, hy, hw, hh, white)
                    end
                end
                -- who stands here: this player first; two at most on a side space, and how many more
                local here, first = {}, nil
                for _k, seat in ipairs(type(sp.w) == "table" and sp.w or {}) do
                    if tonumber(seat) == mine then first = mine elseif tonumber(seat) then here[#here + 1] = tonumber(seat) end
                end
                if first then table.insert(here, 1, first) end
                local fits = side == nil and 6 or 2
                local showing = math.min(#here, #here > fits and fits - 1 or fits)
                -- its label: a corner's name; else its owner's letter, a sign, or its price
                local lx, ly = ix + math.floor(iw / 2), iy + math.floor(ih / 2)
                local room = showing > 0 and rad * 2 + thin * 2 or 0
                if side == 0 then ly = ly + math.floor(room / 2) elseif side == 2 then ly = ly - math.floor(room / 2)
                elseif side == 1 then lx = lx - math.floor(room / 2) elseif side == 3 then lx = lx + math.floor(room / 2) end
                local owner = tonumber(sp.o)
                if side == nil then
                    -- (a corner's name, as big as fits: its longest word across the corner, and its lines above
                    -- whoever stands there; a name of three or four words is written smaller)
                    local words, longest = tostring(sp.t or ""), ""
                    for word in words:gmatch("%S+") do if #word > #longest then longest = word end end
                    local discs = showing + (#here > showing and 1 or 0)
                    local rows = discs > 3 and 2 or discs > 0 and 1 or 0
                    local high = ch - thin * 4 - rows * (rad * 2 + thin) - (rows > 0 and thin * 2 or 0)
                    local size, name = math.max(11, step * 0.3), nil
                    for _try = 1, 4 do
                        name = page:box(words, fitted(longest, "smallinfofont", size, cw - thin * 8), cw - thin * 4)
                        local tall = tonumber(name:getSize().h)
                        if not tall or tall <= high then break end
                        size = size * 0.86
                    end
                    name:paintTo(bb, cx0 + thin * 3, cy0 + thin * 2)
                elseif owner then
                    local l = page:text(tostring(marks[owner + 1] or "?"), bold, iw)
                    local bw2, bh2 = l:getSize().w + thin * 6, l:getSize().h + thin * 2
                    bb:paintRect(lx - math.floor(bw2 / 2), ly - math.floor(bh2 / 2), bw2, bh2, white)
                    bb:paintBorder(lx - math.floor(bw2 / 2), ly - math.floor(bh2 / 2), bw2, bh2, math.max(1, thin), black, thin * 2)
                    centred(l, lx, ly)
                    if sp.m == true then
                        -- (mortgaged: struck through)
                        bb:paintRect(lx - math.floor(bw2 / 2) - thin * 2, ly - thin, bw2 + thin * 4, thin * 2, black)
                    end
                elseif sp.k == "station" or sp.k == "works" then
                    local q = math.max(8, math.floor(step * 0.42))
                    local t = math.max(1, math.floor(q / 9))
                    if sp.k == "station" then
                        -- (rails and sleepers)
                        bb:paintRect(lx - math.floor(q * 0.22) - t, ly - math.floor(q / 2), t * 2, q, black)
                        bb:paintRect(lx + math.floor(q * 0.22) - t, ly - math.floor(q / 2), t * 2, q, black)
                        for k = -1, 1 do bb:paintRect(lx - math.floor(q / 2), ly + k * math.floor(q * 0.3) - t, q, t * 2, black) end
                    else
                        -- (a wheel)
                        GC().disc(bb, lx, ly, math.floor(q / 2), black, t * 2)
                        bb:paintRect(lx - t, ly - math.floor(q / 2), t * 2, q, black)
                        bb:paintRect(lx - math.floor(q / 2), ly - t, q, t * 2, black)
                    end
                else
                    local text = sp.k == "luck" and "?" or sp.k == "fund" and "!" or sp.k == "tax" and ("-" .. tostring(tonumber(sp.pay) or ""))
                        or (tonumber(sp.p) and tostring(sp.p)) or ""
                    if text ~= "" then centred(page:text(text, (sp.k == "luck" or sp.k == "fund") and bold or small, iw), lx, ly) end
                end
                -- the tokens, towards the middle of the board
                local tx, ty = ix + math.floor(iw / 2), iy + math.floor(ih / 2)
                local along_x = side == nil or side == 0 or side == 2
                if side == 0 then ty = iy + rad + thin elseif side == 2 then ty = iy + ih - rad - thin
                elseif side == 1 then tx = ix + iw - rad - thin elseif side == 3 then tx = ix + rad + thin
                else ty = cy0 + ch - rad - thin * 2 end
                local total = showing + (#here > showing and 1 or 0)
                for k = 1, total do
                    local off = math.floor((k - (total + 1) / 2) * (rad * 2 + thin))
                    local px, py = along_x and tx + off or tx, along_x and ty or ty + off
                    if side == nil and total > 3 then
                        -- (a corner with more than three: two rows)
                        local row = k > 3 and 1 or 0
                        local n_row = row == 0 and 3 or total - 3
                        off = math.floor(((k - row * 3) - (n_row + 1) / 2) * (rad * 2 + thin))
                        px, py = tx + off, ty - (1 - row) * (rad * 2 + thin)
                    end
                    if k <= showing then token(px, py, here[k])
                    else centred(page:text("+" .. (#here - showing), small, rad * 4), px, py) end
                end
                if shown == i then
                    local heavy = math.max(3, S(3))
                    bb:paintBorder(cx0 + thin, cy0 + thin, cw - thin, ch - thin, heavy, black)
                end
                page:target("sp:" .. i, cx0, cy0, cw, ch, function() return page:trackPress(pick, i) end, a)
            end
            bb:paintBorder(ox, oy, whole + thin, whole + thin, math.max(2, S(2)), black)
            -- the middle: the dice, the card just turned over, the space shown
            local pad = math.max(S(6), math.floor(step * 0.22))
            local mx, my, mw = ox + corner + pad, oy + corner + pad, step * 9 - pad * 2
            local bottom = oy + corner + step * 9 - pad
            local sp = shown and type(spaces[shown + 1]) == "table" and spaces[shown + 1] or nil
            -- (the buttons for what may be done with the space, at the foot of the middle)
            local acts = sp and type(sp.acts) == "table" and sp.acts or {}
            local act_h = math.max(S(34), math.floor(step * 0.8))
            -- (keys: the button the 5-way was on is gone, the last house sold: it stays in the middle, on the first
            -- button still there, or goes to the space shown; not down to the table's buttons)
            local on = page.focus_key
            if type(on) == "string" and on:sub(1, 4) == "act:" then
                local still, first
                for _n, act in ipairs(acts) do
                    if type(act) == "table" and type(act.id) == "string" then
                        first = first or ("act:" .. act.id)
                        if "act:" .. act.id == on then still = true end
                    end
                end
                if not still then page.focus_key = first or (shown and "sp:" .. shown) or on end
            end
            for n = #acts, 1, -1 do
                local act = acts[n]
                if type(act) == "table" and type(act.id) == "string" then
                    local by = bottom - act_h
                    bb:paintRoundedRect(mx, by, mw, act_h, white, S(8))
                    bb:paintBorder(mx, by, mw, act_h, math.max(2, S(2)), black, S(8))
                    centred(page:text(tostring(act.label or act.id), bold, mw - S(12)), mx + math.floor(mw / 2), by + math.floor(act_h / 2))
                    local id = act.id
                    page:target("act:" .. id, mx, by, mw, act_h, function() return page:act(id) end, a)
                    bottom = by - math.max(S(4), thin * 3)
                end
            end
            local panel = page.lanePanel
            if panel and sp and (not panel.offer or shown == panel.offer.at) and not pick.at and #acts==0 then
                panel:centre(mx,my,mw,bottom-my,sp)
                return
            end
            local dice = type(a.dice) == "table" and a.dice or nil
            if dice and tonumber(dice[1]) and tonumber(dice[2]) then
                local size = math.max(S(22), math.floor(step * 0.8))
                for n = 1, 2 do
                    local dx = mx + (n - 1) * (size + pad)
                    bb:paintRoundedRect(dx, my, size, size, white, math.floor(size * 0.18))
                    bb:paintBorder(dx, my, size, size, math.max(2, thin * 2), black, math.floor(size * 0.18))
                    for _k, at in ipairs(Screen_.PIPS[tonumber(dice[n])] or {}) do
                        local col, row = (at - 1) % 3, math.floor((at - 1) / 3)
                        GC().disc(bb, dx + math.floor(size / 4 * (col + 1)), my + math.floor(size / 4 * (row + 1)), math.max(2, math.floor(size * 0.085)), black)
                    end
                end
                my = my + size + pad
            end
            if type(a.card) == "table" and type(a.card.x) == "string" and not pick.at and bottom - my > S(40) then
                local text = page:box(tostring(a.card.t or "") .. ": " .. a.card.x, small, mw - pad * 2, math.floor((bottom - my) * 0.45))
                local box_h = text:getSize().h + pad
                bb:paintBorder(mx, my, mw, box_h, math.max(1, thin * 2), black, S(6))
                text:paintTo(bb, mx + pad, my + math.floor(pad / 2))
                my = my + box_h + pad
            end
            if sp and bottom - my > S(24) then
                local name = page:text(tostring(sp.t or ""), Font:getFace("smallinfofontbold", sizeFor(math.max(13, step * 0.38))), mw)
                name:paintTo(bb, mx, my)
                my = my + name:getSize().h
                local lines = {}
                if type(sp.st) == "string" then lines[#lines + 1] = sp.st end
                for _k, line in ipairs(type(sp.lines) == "table" and sp.lines or {}) do lines[#lines + 1] = tostring(line) end
                if #lines > 0 and bottom - my > S(14) then page:box(table.concat(lines, "\n"), small, mw, bottom - my):paintTo(bb, mx, my) end
            elseif not sp and bottom - my > S(24) then
                page:box(_("Press a space to see what it is."), small, mw, bottom - my):paintTo(bb, mx, my)
            end
            -- (keys with no button of the table's to start on: the 5-way starts on the space this player stands on)
            local me = mine and type(a.players) == "table" and a.players[mine + 1]
            if type(me) == "table" and tonumber(me.at) then page.prefer_key = page.prefer_key or ("sp:" .. tonumber(me.at)) end
        end,
        -- (keys: along the board's sides and into its middle, not to whatever is nearest)
        move = function(page, a, key, side)
            local acts = {}
            for _i, t in ipairs(page.targets) do if t.area == a and t.key:sub(1, 4) == "act:" then acts[#acts + 1] = t.key end end
            -- (they were made from the foot up: from the top down here)
            for n = 1, math.floor(#acts / 2) do acts[n], acts[#acts + 1 - n] = acts[#acts + 1 - n], acts[n] end
            return Screen_.trackMove(key, side, acts)
        end,
    }

    -- A form to fill in (Category Rush): a line what's asked and what's put. A line with `press` is a choice that
    -- goes round its values at a press; one with `max` is typed: a press opens the keyboard for it. `head`: a big
    -- letter on a tile over the lines; `left`: the time the round has left, beside the tile.
    AREAS.form = {
        want = function(_page, a, _w)
            local n = math.max(1, #(type(a.rows) == "table" and a.rows or {}))
            local head = (type(a.head) == "string" or tonumber(a.left) ~= nil) and 1 or 0
            return { want = head * S(72) + n * S(50), min = head * S(38) + n * S(26) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local rows = type(a.rows) == "table" and a.rows or {}
            local n = math.max(1, #rows)
            local head_h = 0
            if type(a.head) == "string" or tonumber(a.left) ~= nil then head_h = math.max(S(34), math.min(S(72), h - n * S(44))) end
            local row_h = math.max(S(16), math.min(S(58), math.floor((h - head_h) / n)))
            local thin, thick = math.max(1, S(1)), math.max(2, S(2))
            if head_h > 0 then
                local d = head_h - S(8)
                local tx = x
                if type(a.head) == "string" then
                    -- the round's letter on its tile
                    local r = math.floor(d * 0.18)
                    bb:paintRoundedRect(x + S(3), y + S(3), d, d, shade(0.55), r)
                    bb:paintRoundedRect(x, y, d, d, white, r)
                    GC().rounded(bb, x, y, d, d, GC().YELLOW, nil, r)
                    bb:paintBorder(x, y, d, d, thick + thin, black, r)
                    local l = page:text(a.head, Font:getFace("smallinfofontbold", sizeFor(d * 0.6)), d)
                    l:paintTo(bb, x + math.floor((d - l:getSize().w) / 2), y + math.floor((d - l:getSize().h) / 2))
                    tx = x + d + S(14)
                end
                local left = page:left()
                if left then
                    local t = page:text(Screen_.leftText(left), Font:getFace("smallinfofontbold", sizeFor(math.min(S(22), d * 0.42))), x + w - tx)
                    t:paintTo(bb, tx, y + math.floor((d - t:getSize().h) / 2))
                end
            end
            local label_w = math.floor(w * 0.44)
            local bx, bw = x + label_w + S(8), w - label_w - S(8)
            local px = math.min(S(19), row_h * 0.38)
            local face, bold = Font:getFace("smallinfofont", sizeFor(px)), Font:getFace("smallinfofontbold", sizeFor(px))
            local first_empty
            for i, row in ipairs(rows) do
                local ry = y + head_h + (i - 1) * row_h
                local typed = type(row.act) == "string" and tonumber(row.max) ~= nil
                local pressed = type(row.act) == "string" and row.press == true
                local value = typed and page:typed(a, i) or tostring(row.v or "")
                local q = page:box(tostring(row.t or ""), face, label_w, row_h - S(2))
                q:paintTo(bb, x, ry + math.floor((row_h - q:getSize().h) / 2))
                local bh = row_h - math.max(4, S(6))
                local by = ry + math.floor((row_h - bh) / 2)
                if typed or pressed then
                    -- (a line to press: an outline, as a box on a score sheet has)
                    bb:paintRoundedRect(bx, by, bw, bh, white, S(6))
                    bb:paintBorder(bx, by, bw, bh, thick, shade(0.7), S(6))
                    GC().border(bb, bx, by, bw, bh, thick, GC().BLUE, nil, S(6))
                else
                    bb:paintRect(bx, by + bh - thin, bw, thin, shade(0.3))
                end
                local hint_w = 0
                if pressed then
                    -- (a choice: pressing it changes it, and it says so)
                    local c = page:text(_("Change"), face, math.floor(bw * 0.4))
                    hint_w = c:getSize().w + S(10)
                    c:paintTo(bb, bx + bw - S(10) - c:getSize().w, by + math.floor((bh - c:getSize().h) / 2))
                end
                if value ~= "" then
                    local v = page:box(value, bold, bw - S(16) - hint_w, bh - S(2))
                    v:paintTo(bb, bx + S(8), by + math.floor((bh - v:getSize().h) / 2))
                end
                if typed then
                    if value == "" then first_empty = first_empty or ("row:" .. i) end
                    page:target("row:" .. i, x, ry, w, row_h, function() return page:write(a, i) end)
                elseif pressed then
                    local act = row.act
                    page:target("row:" .. i, x, ry, w, row_h, function() return page:act(act) end)
                end
            end
            -- (keys: the 5-way starts on the first line still to write, and goes on to the next as each is written)
            if first_empty then page.prefer_first = page.prefer_first or first_empty end
        end,
    }

    -- A round's answers: a category, and under it what each player put, a line each. One that scores has its point
    -- at the end of its line; one that doesn't is struck through and says why. Someone else's answer that stands is
    -- outlined: press it to object, and again to take that back. More categories than fit are in pages, with
    -- Earlier and More under them.
    AREAS.answers = {
        want = function(_page, a, _w)
            local rows = type(a.rows) == "table" and a.rows or {}
            local players = #(type(rows[1]) == "table" and type(rows[1].cells) == "table" and rows[1].cells or {})
            return { want = #rows * ((players + 1) * S(32) + S(8)), min = (players + 1) * S(24) + S(48) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local rows = type(a.rows) == "table" and a.rows or {}
            local players = #(type(rows[1]) == "table" and type(rows[1].cells) == "table" and rows[1].cells or {})
            local gap, pager_h = S(8), S(44)
            local thin, thick = math.max(1, S(1)), math.max(2, S(2))
            -- (lines as tall as fit them all on one page, up to a comfortable height; else pages of ordinary lines)
            local fit = math.floor((math.floor((h + gap) / math.max(1, #rows)) - gap) / (players + 1))
            local line_h = fit >= S(23) and math.min(S(34), fit) or S(26)
            local per, pages = Screen_.answerPages(#rows, players, h, line_h, gap, pager_h)
            local key = (type(a.head) == "string" and a.head or "") .. ":" .. #rows .. ":" .. players
            if page.answers_key ~= key then page.answers_key, page.answers_at = key, 1 end
            local at = math.max(1, math.min(pages, page.answers_at or 1))
            page.answers_at = at
            local px = math.min(S(19), line_h * 0.6)
            local face, bold = Font:getFace("smallinfofont", sizeFor(px)), Font:getFace("smallinfofontbold", sizeFor(px))
            local small = Font:getFace("smallinfofont", sizeFor(px * 0.82))
            local name_w, pts_w = math.floor(w * 0.22), S(40)
            local ay = y
            for c = (at - 1) * per + 1, math.min(#rows, at * per) do
                local row = type(rows[c]) == "table" and rows[c] or {}
                local title = page:text(tostring(row.t or ""), bold, w)
                title:paintTo(bb, x, ay + math.floor((line_h - title:getSize().h) / 2))
                bb:paintRect(x, ay + line_h - thick, w, thick, black)
                ay = ay + line_h
                for i, cell in ipairs(type(row.cells) == "table" and row.cells or {}) do
                    if cell.me then
                        -- (your own line, shaded: as your column on a score sheet)
                        bb:paintRect(x, ay, w, line_h, shade(0.08))
                        GC().rect(bb, x, ay, w, line_h, GC().PALE, nil)
                    end
                    local name = page:text(cell.me and _("You") or tostring(cell.name or "?"), bold, name_w - S(8))
                    name:paintTo(bb, x + S(4), ay + math.floor((line_h - name:getSize().h) / 2))
                    if (tonumber(cell.pts) or 0) > 0 then
                        local p = page:text("+" .. tostring(cell.pts), bold, pts_w)
                        p:paintTo(bb, x + w - S(4) - p:getSize().w, ay + math.floor((line_h - p:getSize().h) / 2))
                    end
                    -- who objects, and why it scores nothing
                    local tail, tail_w = {}, 0
                    local objects, why = Screen_.objects(cell), Screen_.whyNot(cell.why)
                    if objects then tail[#tail + 1] = objects end
                    if why then tail[#tail + 1] = why end
                    if #tail > 0 then
                        local t = page:text(table.concat(tail, " · "), small, math.floor(w * 0.4))
                        tail_w = t:getSize().w + S(8)
                        t:paintTo(bb, x + w - pts_w - t:getSize().w, ay + math.floor((line_h - t:getSize().h) / 2))
                    end
                    local sx, sw = x + name_w, w - name_w - pts_w - tail_w
                    if type(cell.act) == "string" then
                        local bh = line_h - math.max(2, S(4))
                        local by = ay + math.floor((line_h - bh) / 2)
                        bb:paintRoundedRect(sx, by, sw, bh, cell.on and shade(0.25) or white, S(6))
                        if cell.on then
                            GC().rounded(bb, sx, by, sw, bh, "#ffc9c9", nil, S(6))
                            bb:paintBorder(sx, by, sw, bh, thick + thin, black, S(6))
                        else
                            bb:paintBorder(sx, by, sw, bh, thick, shade(0.7), S(6))
                            GC().border(bb, sx, by, sw, bh, thick, GC().BLUE, nil, S(6))
                        end
                        local act = cell.act
                        page:target("obj:" .. c .. ":" .. i, sx, by, sw, bh, function() return page:act(act) end)
                    end
                    local said = tostring(cell.t or "")
                    if said ~= "" then
                        local t = page:text(said, face, sw - S(16))
                        local ty = ay + math.floor((line_h - t:getSize().h) / 2)
                        t:paintTo(bb, sx + S(8), ty)
                        -- (one that scores nothing: a line through it)
                        if why then bb:paintRect(sx + S(6), ay + math.floor(line_h / 2), t:getSize().w + S(4), thick, black) end
                    else
                        bb:paintRect(sx + S(8), ay + math.floor(line_h / 2), S(14), thin, shade(0.5))
                    end
                    bb:paintRect(x, ay + line_h - thin, w, thin, shade(0.2))
                    ay = ay + line_h
                end
                ay = ay + gap
            end
            if pages > 1 then
                -- Earlier, which page this is, More
                local kw, kh = math.floor(w * 0.3), pager_h - S(10)
                local ky = y + h - kh
                local function pager(label, kx, to)
                    local on = to >= 1 and to <= pages
                    bb:paintRoundedRect(kx, ky, kw, kh, white, S(8))
                    bb:paintBorder(kx, ky, kw, kh, on and thick or thin, on and black or shade(0.4), S(8))
                    local l = page:text(label, on and bold or face, kw - S(10), on and black or shade(0.5))
                    l:paintTo(bb, kx + math.floor((kw - l:getSize().w) / 2), ky + math.floor((kh - l:getSize().h) / 2))
                    if on then
                        page:target(to < at and "pg:earlier" or "pg:more", kx, ky, kw, kh, function()
                            page.answers_at = to
                            return page:redraw()
                        end)
                    end
                end
                pager(_("Earlier"), x, at - 1)
                pager(_("More"), x + w - kw, at + 1)
                local where = page:text(T(_("%1 of %2"), at, pages), face, w - kw * 2 - S(16))
                where:paintTo(bb, x + math.floor((w - where:getSize().w) / 2), ky + math.floor((kh - where:getSize().h) / 2))
            end
        end,
    }

    -- Last Card shares one public, non-interactive discard above the private hand.
    -- Keep the hand wire format so older clients can still show the card.
    local function discard(page, bb, card, x, y, w, h, suits)
        local ch = math.min(h - S(18), S(212))
        local cw = math.min(w - S(16), math.max(S(120), math.floor(ch * 0.76)))
        if cw < 1 or ch < 1 then return end
        local bx, by = x + math.floor((w-cw)/2), y + math.floor((h-ch)/2)
        local function line(text, fraction, size)
            local label = page:text(text, Font:getFace("smallinfofontbold", sizeFor(size)), cw - S(12))
            label:paintTo(bb, bx + math.floor((cw-label:getSize().w)/2), by + math.floor(ch*fraction-label:getSize().h/2))
        end
        bb:paintRoundedRect(x, y, w, h, shade(0.06), S(12))
        bb:paintRoundedRect(bx+S(3), by+S(4), cw, ch, black, S(12))
        bb:paintRoundedRect(bx, by, cw, ch, white, S(12))
        bb:paintBorder(bx, by, cw, ch, S(3), black, S(12))
        local face = tostring(card.t or "")
        if ch >= S(72) and require("gzreader_cardart").draw(bb,bx+S(4),by+S(4),cw-S(8),ch-S(8),
                face,tostring(card.suit or ""),suits,true) then return end
        local rank, power = face:match("^(%d+) (.+)$")
        if ch < S(100) then
            line(face, 0.32, math.min(S(24), ch*0.27))
        else
            line(rank or face, power and 0.29 or 0.38, math.min(S(76), ch*0.45))
            if power then line(power, 0.57, math.min(S(20), ch*0.16)) end
            bb:paintRect(bx+math.floor(cw*0.16), by+math.floor(ch*0.69), math.floor(cw*0.68), S(2), black)
        end
        line(tostring(card.suit or ""), ch < S(100) and 0.72 or 0.84, math.min(S(21), ch*0.19))
    end

    -- A private hand. The hub only gives playable cards an action.
    local function illustrated(page, a)
        if a.id == "tripoly" then return true end
        local kind = page.room and page.room.kind
        local first = a.cards and a.cards[1]
        -- Suit choices and the list of people to ask are buttons, not cards.
        return (kind == "crazyeights" or kind == "gofish" or kind == "rummy")
            and (a.upcard or (first and first.suit and first.suit ~= ""))
    end
    local function handLayout(a, w)
        local n = #(type(a.cards) == "table" and a.cards or {})
        if a.mat and n == 5 then return 5, 1 end
        local cols = math.max(1, math.min(n, tonumber(a.cols) or n, math.max(4, math.floor(w / S(85)))))
        return cols, math.max(1, math.ceil(n / cols))
    end
    AREAS.hand = {
        want = function(page, a, w)
            if illustrated(page, a) then return require("gzreader_tripolyboard").want(page, a, w) end
            if a.mat then return { want = S(66), min = S(35) } end
            if a.id == "discard" then return { want = S(254), min = S(72) } end
            local _, rows = handLayout(a, w)
            local themed = a.id == "lastcard" or page.room and page.room.kind == "propertysets"
            return { want = rows * S(themed and 170 or 104), min = rows * S(36) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            if illustrated(page, a) then return require("gzreader_tripolyboard").draw(page, bb, a, x, y, w, h) end
            if a.id == "discard" and type(a.cards) == "table" and type(a.cards[1]) == "table" then
                return discard(page, bb, a.cards[1], x, y, w, h, a.suits)
            end
            local cols, rows = handLayout(a, w)
            local cw, ch = math.min(math.floor(w / cols), S(124)), math.floor(h / rows)
            local gap = S(3)
            local bw, bh = cw - gap * 2, ch - gap * 2
            if bw < 1 or bh < 1 then return end
            local function line(str, bx, cy, size, ink)
                local t = page:text(str, Font:getFace("smallinfofontbold", sizeFor(size)), bw - S(6), ink)
                t:paintTo(bb, bx + math.floor((bw - t:getSize().w) / 2), cy - math.floor(t:getSize().h / 2))
            end
            for i, card in ipairs(type(a.cards) == "table" and a.cards or {}) do
                local bx = x + math.floor((w - cols * cw) / 2) + (i - 1) % cols * cw + gap
                local by = y + math.floor((i - 1) / cols) * ch + gap
                local act = type(card.act) == "string" and card.act
                if a.mat then
                    -- The five public rank pots, with each stack's chip count in a ring.
                    local radius = math.floor(math.min(bw * 0.225, bh * 0.46))
                    local cx, cy = bx + math.floor(bw * 0.69), by + math.floor(bh / 2)
                    local empty = card.chips == 0
                    local ink = empty and shade(0.5) or black
                    line(tostring(card.t), bx - math.floor(bw * 0.27), cy, math.min(S(22), radius), ink)
                    GC().disc(bb, cx, cy, radius, empty and white or GC().ink(GC().YELLOW) or shade(0.12))
                    GC().disc(bb, cx, cy, radius, ink, math.max(1, math.floor(radius * 0.10)))
                    line(tostring(card.chips), cx - math.floor(bw / 2), cy, math.min(S(18), radius * 0.9), ink)
                else
                    local rank, suit = tostring(card.t or ""), tostring(card.suit or "")
                    local red = suit == "Hearts" or suit == "Diamonds"
                    bb:paintRoundedRect(bx, by, bw, bh, card.selected and black or act and white or shade(0.10), S(6))
                    if red and card.selected then GC().rounded(bb, bx, by, bw, bh, "#a31e32", nil, S(6)) end
                    if red and not card.selected and bh >= S(47) then
                        GC().circle(bb, bx + S(11), by + S(11), S(4), GC().RED)
                    end
                    if act then
                        page.prefer_first = page.prefer_first or "act:" .. act
                        bb:paintBorder(bx, by, bw, bh, S(3), shade(1), S(6))
                        GC().border(bb, bx, by, bw, bh, S(3), GC().BLUE, nil, S(6))
                        page:target("act:" .. act, bx, by, bw, bh, function() return page:act(act) end)
                    end
                    local ink = card.selected and white or black
                    local themed = a.id == "lastcard" or page.room and page.room.kind == "propertysets"
                    local painted = themed and bh >= S(74) and require("gzreader_cardart").draw(bb,bx+gap,by+gap,bw-2*gap,bh-2*gap,
                            rank,suit,a.suits,a.id=="lastcard",a)
                    if not painted and (suit == "" or bh < S(47)) then
                        line(rank .. suit:sub(1, 1), bx, by + math.floor(bh / 2), math.min(S(17), bh * 0.58), ink)
                    elseif not painted then
                        line(rank, bx, by + math.floor(bh * 0.36), math.min(S(#rank > 2 and 17 or 30), bh * 0.42), ink)
                        local size = math.min(S(14), bh * 0.24)
                        if #suit > 6 and a.cols then size = math.min(size, bw * 0.16) end
                        line(suit, bx, by + math.floor(bh * 0.74), size, ink)
                    end
                end
            end
        end,
    }

    -- The first endpoint stays local, even when someone else finds a word.
    local function raceLayout(a)
        if a.type ~= "letters" or type(a.words) ~= "table" or a.cols ~= a.rows then return 0 end
        return math.ceil(#a.words / 4) * S(24) + S(10)
    end

    AREAS.letters = {
        want = function(_page, a, w)
            local rows, cols = tonumber(a.rows) or 1, tonumber(a.cols) or 1
            local extra = raceLayout(a)
            return { want = math.floor(w / math.max(1, cols)) * rows + extra, min = rows * S(19) + extra }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local cols, rows = tonumber(a.cols) or 0, tonumber(a.rows) or 0
            if cols < 1 or rows < 1 or cols * rows > 400 or type(a.cells) ~= "string" then return end
            local extra = raceLayout(a)
            local size = math.floor(math.min(w / cols, (h - extra) / rows))
            if size < 1 then return end
            local live = type(a.act) == "string"
            if not live then page.endpoint = nil end
            local marked = {}
            for _, i in ipairs(type(a.marked) == "table" and a.marked or {}) do marked[i] = true end
            local ox = x + math.floor((w - size * cols) / 2)
            if a.type == "letters" and rows == cols then
                local b = { x=ox, y=y, w=cols*size, h=rows*size, cell=size, n=cols }
                if live then page.race = { board=b, grid=a.cells, words=a.words, act=a.act } end
                if extra > 0 then
                    local list = { x=x+S(3), y=y+b.h+S(7), col_w=math.floor(w/4), line_h=S(24) }
                    require("gzreader_puzzlescreen").paintRace(bb, 0, 0, b, a.cells, a.words, page.endpoint, list, page.widgets)
                end
            end
            local font = Font:getFace("smallinfofontbold", sizeFor(size * 0.56))
            for i = 0, rows * cols - 1 do
                local bx, by = ox + i % cols * size, y + math.floor(i / cols) * size
                local ch = a.cells:sub(i + 1, i + 1)
                if extra == 0 then
                    local picked = page.endpoint == i or ch == "#"
                    bb:paintRect(bx, by, size, size, picked and black or marked[i] and shade(0.3) or white)
                    bb:paintBorder(bx, by, size, size, 1, shade(0.35), 0)
                    local letter = page:text((ch == "#" or ch == ".") and "" or ch, font, size, picked and white or black)
                    letter:paintTo(bb, bx + math.floor((size - letter:getSize().w) / 2), by + math.floor((size - letter:getSize().h) / 2))
                end
                if live and ch ~= "#" then
                    local key = "letter:" .. i
                    page.prefer_key = page.prefer_key or key
                    page:target(key, bx, by, size, size, function()
                        if a.type == "crossgrid" then return page:act(a.act, i) end
                        local first = page.endpoint
                        page.endpoint = nil
                        if first == nil then page.endpoint = i
                        elseif first ~= i then return page:act(a.act, { first, i }) end
                        page:redraw()
                        return true
                    end)
                end
            end
        end,
    }

    AREAS.crossgrid = AREAS.letters
    -- The solo game's faces, with the hub deciding which tiles are free.
    AREAS.tiles = {
        want = function(_page, a, w)
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            return { want = math.floor(w * (rows * 1.3 + 0.5) / (cols + 0.6)), min = S(160) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local mj = require("gzreader_mahjongscreen")
            local cols, rows = math.max(1, tonumber(a.cols) or 1), math.max(1, tonumber(a.rows) or 1)
            local tw = math.floor(math.min(w / (cols + 0.6), h / (rows * 1.3 + 0.6)))
            if tw < 8 then return end
            local th, depth = math.floor(tw * 1.3), math.max(1, math.floor(tw * 0.14))
            local ox = x + math.floor((w - cols * tw - 3 * depth) / 2)
            local r = math.floor(tw / 8)
            local rev = page:view().rev
            if rev ~= page.tile_rev then page.tile_rev, page.tile_pick = rev, nil end
            local function glyph(str, px, bold)
                local ok, face = pcall(Font.getFace, Font, bold and "smallinfofontbold" or "NotoSansCJKsc-Regular.otf", sizeFor(px))
                return page:text(str, ok and face or Font:getFace("cfont", sizeFor(px)), tw)
            end
            for _, t in ipairs(type(a.tiles) == "table" and a.tiles or {}) do
                local bx, by = ox + t.x * tw + t.z * depth, y + t.y * th + (3 - t.z) * depth
                local picked = page.tile_pick == t.id
                bb:paintRoundedRect(bx + depth, by + depth, tw, th, shade(0.55), r)
                bb:paintRoundedRect(bx, by, tw, th, picked and shade(0.3) or t.free and white or shade(0.16), r)
                bb:paintBorder(bx, by, tw, th, picked and S(4) or math.max(1, S(1)), black, r)
                if t.s then mj.drawFace(bb, bx, by, tw, th, t, glyph) end
                if t.free and type(a.act) == "string" then
                    local id = t.id
                    local key = "tile:" .. id
                    page.prefer_key = page.prefer_key or key
                    page:target(key, bx, by, tw, th, function()
                        local first = page.tile_pick
                        page.tile_pick = nil
                        if not first then page.tile_pick = id
                        elseif first ~= id then return page:act(a.act, { first, id }) end
                        page:redraw()
                        return true
                    end)
                end
            end
        end,
    }

    AREAS.text = {
        want = function(page, a, w)
            local b = page:box(tostring(a.t or ""), Font:getFace("smallinfofont", 14), w)
            a._box = b
            local h = b:getSize().h
            return { want = h, min = math.min(h, S(40)) }
        end,
        draw = function(page, bb, a, x, y, w, h)
            local b = a._box
            if not b or b:getSize().h > h then b = page:box(tostring(a.t or ""), Font:getFace("smallinfofont", 14), w, h) end
            b:paintTo(bb, x, y)
        end,
    }
    Screen_.AREAS = AREAS

    ---------------------------------------------------------------- drawing

    function Page:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self:freeWidgets()
        self.targets, self.race = {}, nil
        self.prefer_key, self.prefer_first = nil, nil
        local view = self:view()
        local W, H = self.dimen.w, self.dimen.h
        local margin, gap = S(12), S(8)
        local thin = math.max(1, S(1))
        bb:paintRect(x, y, W, H, white)
        local gameKind = self.room.kind
        if (gameKind=="lastcard" or gameKind=="propertysets" or gameKind=="propertylane")
            and require("gzreader_tablelayout").draw(Screen_,self,bb,x,y,W,H,view) then
            return self:paintFocus(bb,x,y,thin)
        end
        -- the banner: the game, and the X
        local banner_h = S(40)
        bb:paintRect(x, y, W, banner_h, black)
        local title = self:text(tostring(view.title or Tables().title(self.room.kind) or ""):upper(), Font:getFace("smallinfofontbold", 16), W - S(80), white)
        title:paintTo(bb, x + margin, y + math.floor((banner_h - title:getSize().h) / 2))
        if self.touch then
            local d = S(30)
            local cx, cy, r = x + W - margin - math.floor(d / 2), y + math.floor(banner_h / 2), math.floor(d / 2)
            GC().disc(bb, cx, cy, r, white)
            local arm = math.floor(r * 0.45)
            for k = -arm, arm do
                bb:paintRect(cx + k - 1, cy + k - 1, 3, 3, black)
                bb:paintRect(cx + k - 1, cy - k - 1, 3, 3, black)
            end
            self.close = { x = W - margin - d - S(8), y = 0, w = d + S(16), h = banner_h }
        end
        local top = banner_h + gap
        -- who's at the table (unless a sheet on it says so already): whose turn it is is underlined (in a game where
        -- everyone plays at once, everyone the table waits for)
        local has_sheet = false
        for _i, a in ipairs(type(view.areas) == "table" and view.areas or {}) do if type(a) == "table" and a.type == "sheet" then has_sheet = true end end
        local seats, turn, waits = Screen_.seatsText(view)
        if #seats > 0 and not has_sheet then
            local face = Font:getFace("smallinfofontbold", 13)
            local sx = x + margin
            for i, name in ipairs(seats) do
                local t = self:text(name, face, W - margin * 2)
                -- (a game with pieces: one of this seat's side before its name)
                local tone = tonumber(view.seats[i] and view.seats[i].tone)
                local disc = tone and math.floor(t:getSize().h * 0.36) or 0
                if sx + disc * 2 + t:getSize().w > x + W - margin and sx > x + margin then break end
                if tone then
                    Screen_.piece(bb, sx + disc, y + top + math.floor(t:getSize().h / 2), disc, tone)
                    sx = sx + disc * 2 + S(5)
                end
                t:paintTo(bb, sx, y + top)
                if i == turn or waits[i] then bb:paintRect(sx, y + top + t:getSize().h, t:getSize().w, math.max(2, S(2)), black) end
                sx = sx + t:getSize().w + S(8)
                if i < #seats then
                    local dot = self:text("·", face)
                    dot:paintTo(bb, sx, y + top)
                    sx = sx + dot:getSize().w + S(8)
                end
            end
            top = top + S(26)
        end
        -- the status, and under it what just happened (or what this Kindle has to say: a move refused)
        local lines = Screen_.lines(view)
        local status = lines[1] or ""
        if status ~= "" then
            local b = self:box(status, Font:getFace("smallinfofontbold", 15), W - margin * 2, S(64))
            b:paintTo(bb, x + margin, y + top)
            top = top + b:getSize().h + S(2)
        end
        local note = self.note ~= "" and self.note or lines[2] or ""
        if note ~= "" then
            -- (a game with much going on between one's turns, Property Lane: the line is a way into the list of what
            -- happened, and says so with a mark at its end)
            local more = self.note == "" and Screen_.said(view) ~= nil
            local b = self:box(more and note .. "  \u{203A}" or note, Font:getFace("smallinfofont", 13), W - margin * 2, S(44))
            b:paintTo(bb, x + margin, y + top)
            if more then self:target("said", x + margin, y + top, W - margin * 2, math.max(b:getSize().h, S(20)), function() return self:happened() end) end
            top = top + b:getSize().h
        end
        top = top + gap
        -- along the bottom: the table's buttons, Rules, Leave
        local hint_h = self.keys and S(18) or 0
        local button_h = S(44)
        local buttons = {}
        for _i, b in ipairs(type(view.buttons) == "table" and view.buttons or {}) do
            if type(b) == "table" and type(b.id) == "string" then
                buttons[#buttons + 1] = { key = "btn:" .. b.id, label = tostring(b.label or b.id), main = b.main == true, run = function() return self:press(b) end }
            end
        end
        if type(view.rules) == "string" and view.rules ~= "" then
            buttons[#buttons + 1] = { key = "rules", label = _("Rules"), run = function() return self:rules() end }
        end
        buttons[#buttons + 1] = { key = "leave", label = self:mayGiveUp() and _("Leave") or _("Close"), run = function() return self:leave() end }
        local by = H - margin - hint_h - button_h
        local wide = math.floor((W - margin * 2 - gap * (#buttons - 1)) / #buttons)
        for i, b in ipairs(buttons) do
            local bx = margin + (i - 1) * (wide + gap)
            if b.main then
                bb:paintRoundedRect(x + bx + S(2), y + by + S(2), wide, button_h, shade(0.5), S(8))
                bb:paintRoundedRect(x + bx, y + by, wide, button_h, black, S(8))
            else
                bb:paintRoundedRect(x + bx, y + by, wide, button_h, white, S(8))
                bb:paintBorder(x + bx, y + by, wide, button_h, math.max(2, S(2)), black, S(8))
            end
            local l = self:text(b.label, Font:getFace("smallinfofontbold", 14), wide - S(12), b.main and white or black)
            l:paintTo(bb, x + bx + math.floor((wide - l:getSize().w) / 2), y + by + math.floor((button_h - l:getSize().h) / 2))
            self:target(b.key, x + bx, y + by, wide, button_h, b.run)
        end
        if self.keys then
            local hint = self:text(_("The 5-way: choose · Press: do it · Back: close"), Font:getFace("smallinfofont", 12), W - margin * 2)
            hint:paintTo(bb, x + margin, y + H - margin - hint_h + S(2))
        end
        -- the areas, in what's left between
        local room = by - gap - top
        local wants, drawn = {}, {}
        for _i, a in ipairs(type(view.areas) == "table" and view.areas or {}) do
            local kind = type(a) == "table" and AREAS[a.type]
            if kind and a.id ~= "remaining" then
                wants[#wants + 1] = kind.want(self, a, W - margin * 2)
                drawn[#drawn + 1] = a
            end
        end
        local heights = Screen_.share(wants, room, gap)
        local ay = top
        -- (a board with room to spare sits a little down the page, not hard under the words)
        local used, board = gap * math.max(0, #drawn - 1), false
        for i, a in ipairs(drawn) do
            used = used + heights[i]
            if a.type == "grid" or a.type == "board" or a.type == "track" then board = true end
        end
        if board and used < room then ay = top + math.floor((room - used) / 3) end
        for i, a in ipairs(drawn) do
            AREAS[a.type].draw(self, bb, a, x + margin, y + ay, W - margin * 2, heights[i])
            ay = ay + heights[i] + gap
        end
        self:paintFocus(bb,x,y,thin)
    end

    function Page:paintFocus(bb,x,y,thin)
        -- keys: the thing the 5-way is on (the one it was on, while that's still there; else the table's main button, or the first)
        if self.keys and #self.targets > 0 then
            -- (a button of the table's that wasn't there a moment ago, your turn come round: the 5-way goes to it)
            -- (a table with no button to press says where its board would have the 5-way start: prefer_key)
            -- (a form with a line still to write: the 5-way goes to that line, before any button: Done is last)
            local main
            for _i, t in ipairs(self.targets) do if t.key:sub(1, 4) == "btn:" then main = main or t.key end end
            main = self.prefer_first or main or self.prefer_key
            if main and main ~= self.main_was then self.focus_key = main end
            self.main_was = main
            local at
            for i, t in ipairs(self.targets) do if t.key == self.focus_key then at = i end end
            if not at then
                for i, t in ipairs(self.targets) do if t.key == self.prefer_first then at = at or i end end
                for i, t in ipairs(self.targets) do if t.key:sub(1, 4) == "btn:" or t.key == self.prefer_key then at = at or i end end
                at = at or 1
                self.focus_key = self.targets[at].key
            end
            local t = self.targets[at]
            local ring = math.max(3, S(3))
            bb:paintBorder(x + t.x - ring - thin, y + t.y - ring - thin, t.w + (ring + thin) * 2, t.h + (ring + thin) * 2, ring, black, S(8))
        end
    end

    ---------------------------------------------------------------- playing

    --- Is this Kindle's player in a game that's on (so Leave can give up)?
    function Page:mayGiveUp()
        local view = self:view()
        if view.state ~= "playing" or view.me == nil or type(view.me) ~= "number" then return false end
        for _i, s in ipairs(type(view.seats) == "table" and view.seats or {}) do if s.me and s.out then return false end end
        return true
    end

    --- Fetch the table again from the hub and draw it.
    function Page:fetch(flash)
        if self.fetching then self.again_ = true; return end
        self.fetching = true
        Tables().fetch(self.plugin, self.room, function(view, code)
            self.fetching = false
            if self.closed then return end
            if not view then
                if code == 404 then self.note = _("This game has closed.") elseif not self.room.view then self.note = _("Couldn't reach your hub. Close this and try again.") end
            end
            self:took(flash)
            if self.again_ then self.again_ = nil; self:fetch() end
        end)
    end

    --- A new table from the hub is in the room: what follows from it, and draw.
    function Page:took(flash)
        local view = self:view()
        local over = view.state == "over"
        if over and not self.was_over then
            self.was_over = true
            flash = true
            self.room.state = "over"
            if not self.room.practice then
                pcall(function() Tables().room(self.room.kind).keep(self.plugin, self.room) end)
            end
            -- (your win, in the board's history)
            if not self.room.practice and tonumber(view.me) ~= nil and tonumber(view.winner) == tonumber(view.me) then
                local ok, new = pcall(Tables().record, self.plugin, self.room)
                if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
            end
        end
        -- (the form that was being written has gone: the round ended. Its keyboard goes with it, and what this
        -- Kindle said of the time)
        if self.input and not self:form(self.input.key) then
            UIManager:close(self.input.dialog)
            self.input = nil
        end
        if self.nearly and not self:form(self.nearly) then
            self.nearly = nil
            self.note = ""
        end
        -- (not under an open keyboard: someone else's Done would have the whole screen drawn again while this
        -- Kindle's player types. It's drawn when the keyboard closes)
        if self.input then self.stale = true else self:redraw(flash) end
        self:clock()
    end

    --- Something the table offers, pressed: to the hub, and the table it answers with drawn.
    function Page:act(act, pick)
        if self.room.sending then
            -- (an answer just written is on its way to the hub: this goes after it, not nowhere)
            if self.quiet then
                self.pending = { act, pick }
                self.note = _("One moment…")
                self:redraw()
            end
            return true
        end
        self.note = _("One moment…")
        self:redraw()
        Tables().act(self.plugin, self.room, act, pick, function(note, failed)
            if self.closed or note == nil then return end
            self.note = note
            if failed then return self:fetch() end
            self:took()
            self:flush()
        end)
        return true
    end

    --- One of the table's buttons: with what's picked in the area it names, when it names one.
    -- The request uses the Kindle's configured provider. The hub receives only confirmed labels.
    function Page:generate(b)
        local AI = require("gzreader_ai")
        if not AI.ready(self.plugin) then
            self.note = _("Set up AI in Settings first.")
            return self:redraw()
        end
        local dialog
        dialog = require("ui/widget/inputdialog"):new{
            title = _("Make a theme"),
            description = _("Describe a theme for your AI. The names you approve will be shared at this table."),
            input = "",
            buttons = { {
                { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                { text = _("Generate"), is_enter_default = true, callback = function()
                    local wish = require("gzreader_gameboard").wish(dialog:getInputText())
                    if not wish then return end
                    UIManager:close(dialog)
                    local rev = self:view().rev
                    self.note = _("Making a theme…")
                    self:redraw()
                    AI.ask(self.plugin, { system = "Respond only with game labels.", text = b.generate .. wish,
                        max_tokens = 180, timeout = 60, what = "table theme" }, function(answer)
                        if self.closed or self:view().rev ~= rev then return end
                        self.note = ""
                        if not answer or #answer > 360 then
                            self.note = _("No theme returned. Try again.")
                            return self:redraw()
                        end
                        self:redraw()
                        UIManager:show(require("ui/widget/confirmbox"):new{
                            text = ((self.room.kind == "lastcard" or self.room.kind == "propertysets")
                                and not require("gzreader_hubgames").guest(self.plugin)
                                and _("Save this set to Hub customization and share it at the table?")
                                or _("Share these names with the table?")) .. "\n\n" .. answer,
                            ok_text = _("Use theme"), ok_callback = function()
                                if not self.closed and self:view().rev == rev then self:act(b.id, answer) end
                            end,
                        })
                    end)
                end },
            } },
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    function Page:press(b, sure)
        if type(b.generate) == "string" then return self:generate(b) end
        local pick
        -- a button that can't be taken back (Property Lane's Go bankrupt): the hub words what to ask first
        if type(b.ask) == "string" and b.ask ~= "" and not sure then
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = b.ask, ok_text = tostring(b.label or b.id), cancel_text = _("Not now"),
                ok_callback = function() self:press(b, true) end,
            })
            return true
        end
        if type(b.pick) == "string" then
            -- a form's button (Done): everything on the form goes with it, as it stands on this Kindle. With lines
            -- still empty it asks first: Done can't be taken back
            local form = self:form()
            if form and form.id == b.pick then
                local all, empty = {}, 0
                for i in ipairs(form.rows) do
                    all[i] = self:typed(form, i)
                    if all[i] == "" then empty = empty + 1 end
                end
                if empty == 0 then return self:act(b.id, all) end
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = empty == #all and T(_("Nothing is written yet.\n\n%1 anyway?"), tostring(b.label or b.id))
                        or empty == 1 and T(_("1 of %1 is still empty.\n\n%2 anyway?"), #all, tostring(b.label or b.id))
                        or T(_("%1 of %2 are still empty.\n\n%3 anyway?"), empty, #all, tostring(b.label or b.id)),
                    ok_text = tostring(b.label or b.id), cancel_text = _("Keep writing"),
                    ok_callback = function() self:act(b.id, all) end,
                })
                return true
            end
            pick = {}
            for _i, a in ipairs(type(self:view().areas) == "table" and self:view().areas or {}) do
                if type(a) == "table" and tostring(a.id or a.type) == b.pick and a.pick then
                    for at in pairs(self:picked(a)) do pick[#pick + 1] = at end
                end
            end
            table.sort(pick)
            if #pick == 0 then pick = require("gzreader_json").list({}) end
        end
        return self:act(b.id, pick)
    end

    --- What happened lately at the table, newest first (a table that says to offer it: see Screen_.said).
    function Page:happened()
        local text = Screen_.said(self:view())
        if text then UIManager:show(require("ui/widget/textviewer"):new{ title = _("What happened"), text = text, justified = false }) end
        return true
    end

    function Page:rules()
        local view = self:view()
        UIManager:show(require("ui/widget/textviewer"):new{ title = T(_("%1: the rules"), tostring(view.title or "")), text = tostring(view.rules or ""), justified = false })
        return true
    end

    --- Leave: keep the game for later, or give up (once it's begun and you're still in it); else just close.
    function Page:leave()
        if self.again then return require("gzreader_gameagain").ask(self) end
        if not self:mayGiveUp() then return self:onTbClose() end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{ title = _("Leave the game?"), title_align = "center", buttons = {
            { { text = _("Keep it for later"), callback = function() UIManager:close(dialog); self:onTbClose() end } },
            { { text = _("Give up"), callback = function() UIManager:close(dialog); self:act("resign") end } },
            { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
        } }
        UIManager:show(dialog)
        return true
    end

    --- News of the game from the hub (its watcher): the table is fetched again when anything has happened.
    function Page:news(data)
        if self.closed then return end
        if data.gone then
            self.note = _("This game has closed.")
            return self:redraw()
        end
        local seq = tonumber(data.seq) or 0
        -- (who's at the table now, as the hub says with its news: Play again asks the same people)
        if type(data.players) == "table" and #data.players > 0 then
            local players = {}
            for _i, p in ipairs(data.players) do players[#players + 1] = tonumber(p) end
            self.room.players = players
        end
        if data.state == "over" and type(data.result) == "table" then self.room.result = data.result end
        local moved = seq > (self.room.seq or 0) or data.state ~= self.room.state or not self.room.view
        self.room.seq = math.max(self.room.seq or 0, seq)
        if data.state then self.room.state = data.state end
        if moved then self:fetch() end
        require("gzreader_gameagain").ended(self, self.room.kind, data.state == "over", data)
    end

    function Page:onTbPan(_arg, ges)
        local r, p = self.race, ges.start_pos
        if not r or not p or not ges.pos then return false end
        local b = r.board
        if p.x < b.x-b.cell or p.x >= b.x+b.w+b.cell or p.y < b.y-b.cell or p.y >= b.y+b.h+b.cell then return false end
        local path = self.stroke
        if not path or path[1][1] ~= p.x or path[1][2] ~= p.y then
            path = {{p.x, p.y}}
            self.stroke = path
        end
        if #path < 600 then path[#path+1] = {ges.pos.x, ges.pos.y} end
        return true
    end
    Page.onTbHoldPan = Page.onTbPan

    function Page:finishStroke(start, stop)
        local path, r = self.stroke, self.race
        self.stroke = nil
        if not r then return false end
        if start and (not path or start.x ~= path[1][1] or start.y ~= path[1][2]) then path = {{start.x,start.y}} end
        if not path then return false end
        if stop then path[#path+1] = {stop.x,stop.y} end
        local pair = require("gzreader_wordrace").stroke(r, path)
        if not pair then return false end
        if not pair[1] then
            self.endpoint = nil
            self.note = _("Circle one word at a time, all of its letters inside the loop.")
            self:redraw()
        elseif pair[1] ~= pair[2] then
            self.endpoint = nil
            self:act(r.act, pair)
        else
            for _, target in ipairs(self.targets) do
                if target.key == "letter:" .. pair[1] then return target.run() end
            end
        end
        return true
    end
    function Page:onTbPanRelease(_arg, ges) return self:finishStroke(nil, ges.pos) end
    Page.onTbHoldRelease = Page.onTbPanRelease
    function Page:onTbSwipe(_arg, ges)
        if not ges.pos or not ges.end_pos then return false end
        return self:finishStroke(ges.pos, ges.end_pos)
    end

    function Page:onTbTap(_arg, ges)
        self.stroke = nil
        local px, py = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        local c = self.close
        if c and px >= c.x and px < c.x + c.w and py >= c.y and py < c.y + c.h then return self:onTbClose() end
        local hit
        for _i, t in ipairs(self.targets) do
            if px >= t.x and px < t.x + t.w and py >= t.y and py < t.y + t.h and (not hit or t.w * t.h < hit.w * hit.h) then hit = t end
        end
        if hit then return hit.run() end
        return true
    end

    function Page:onTbMove(side)
        if #self.targets == 0 then return true end
        local at
        for i, t in ipairs(self.targets) do if t.key == self.focus_key then at = i end end
        local to
        -- (an area with a way of its own round its board: Dots and Boxes' lines, Checkers' squares. Off its board: the
        -- nearest thing)
        local from = at and self.targets[at]
        local kind = from and type(from.area) == "table" and AREAS[from.area.type]
        if kind and kind.move then
            local key = kind.move(self, from.area, from.key, side)
            for i, t in ipairs(self.targets) do if key and t.key == key then to = i end end
        end
        to = to or Screen_.nearest(self.targets, at, side)
        if to and self.targets[to].key ~= self.focus_key then
            self.focus_key = self.targets[to].key
            self:redraw()
        end
        return true
    end

    function Page:onTbPress()
        for _i, t in ipairs(self.targets) do if t.key == self.focus_key then return t.run() end end
        return true
    end

    -- (the Home key: out of the game and the board under it, to Home)
    function Page:onTbHome() return require("gzreader_tabs").goHome(self) end

    function Page:onTbClose()
        UIManager:close(self, "full")
        return true
    end

    function Page:onCloseWidget()
        self.closed = true
        if self.tick then UIManager:unschedule(self.tick); self.tick = nil end
        if self.input then UIManager:close(self.input.dialog); self.input = nil end
        if self.watcher then self.watcher:stop() end
        self:freeWidgets()
        if Screen_.instance == self then Screen_.instance = nil end
        pcall(function() self.plugin:save() end)
        if self.on_close then pcall(self.on_close) end
    end

    return Page
end

--- Open a table. opts.room: the game's room (gzreader_tablegames.lua's); opts.on_close: called when it closes.
function Screen_.show(plugin, opts)
    if Screen_.instance and not Screen_.instance.closed then return Screen_.instance end
    local room = opts and opts.room
    if not room then return nil end
    local self = pageClass():new{ plugin = plugin, on_close = opts.on_close, room = room }
    Screen_.instance = self
    -- (its own refresh of the whole screen: a menu closing over it refreshes only where the menu was)
    UIManager:show(self, "full")
    self:fetch()
    if room.practice then return self end
    self.watcher = HG().watch(plugin, room.id, room.seq or 0, function(data) self:news(data) end)
    if require("gzreader_async").sync then self.watcher:tick(0) end
    require("gzreader_log").info("game board:", room.kind, "table opened (game " .. room.id .. ")")
    return self
end

--- A game's little picture for its card on the board, in a square of side d at x, y.
function Screen_.picture(bb, x, y, d, kind)
    local thin = math.max(1, math.floor(d / 60))
    if kind == "fivedice" then
        -- three dice, one of them kept
        local s = math.floor(d * 0.4)
        local r = math.floor(s * 0.18)
        for _i, die in ipairs({ { 0.06, 0.12, 5, false }, { 0.52, 0.04, 6, true }, { 0.3, 0.54, 3, false } }) do
            local dx, dy = x + math.floor(d * die[1]), y + math.floor(d * die[2])
            bb:paintRoundedRect(dx + thin * 2, dy + thin * 2, s, s, shade(0.55), r)
            bb:paintRoundedRect(dx, dy, s, s, die[4] and shade(0.22) or white, r)
            if die[4] then GC().rounded(bb, dx, dy, s, s, GC().YELLOW, nil, r) end
            bb:paintBorder(dx, dy, s, s, math.max(2, thin * 2), black, r)
            for _k, at in ipairs(Screen_.PIPS[die[3]]) do
                local col, row = (at - 1) % 3, math.floor((at - 1) / 3)
                GC().disc(bb, dx + math.floor(s / 4 * (col + 1)), dy + math.floor(s / 4 * (row + 1)), math.max(2, math.floor(s * 0.085)), black)
            end
        end
    elseif kind == "fourinarow" then
        -- a frame five across and four high, as a game just won: four of the dark discs on a slant
        local cols, rows = 5, 4
        local cell = math.floor(d / cols)
        local pad = math.max(1, math.floor(cell * 0.12))
        local gw, gh = cell * cols + pad * 2, cell * rows + pad * 2
        local gx, gy = x + math.floor((d - gw) / 2), y + math.floor((d - gh) / 2)
        local r = math.floor(cell * 0.3)
        bb:paintRoundedRect(gx, gy, gw, gh, shade(0.28), r)
        GC().rounded(bb, gx, gy, gw, gh, Screen_.FRAME, nil, r)
        bb:paintBorder(gx, gy, gw, gh, math.max(1, thin), black, r)
        local discs = { ["4,1"] = 1, ["4,2"] = 0, ["4,3"] = 1, ["3,3"] = 0, ["4,4"] = 0, ["3,4"] = 1, ["2,4"] = 0, ["4,5"] = 1, ["3,5"] = 0, ["2,5"] = 1, ["1,5"] = 0 }
        for row = 1, rows do
            for col = 1, cols do
                Screen_.piece(bb, gx + pad + (col - 1) * cell + math.floor(cell / 2), gy + pad + (row - 1) * cell + math.floor(cell / 2),
                    math.max(2, math.floor(cell * 0.38)), discs[row .. "," .. col])
            end
        end
    elseif kind == "dotsandboxes" then
        -- nine dots, some lines drawn between them, and one box taken
        local step = math.floor(d * 0.34)
        local ox, oy = x + math.floor((d - step * 2) / 2), y + math.floor((d - step * 2) / 2)
        local bar = math.max(2, math.floor(d * 0.045))
        bb:paintRect(ox, oy, step, step, shade(0.22))
        GC().rect(bb, ox, oy, step, step, GC().YELLOW, nil)
        -- (each line: where it starts on the grid of dots, and whether it goes across)
        for _i, l in ipairs({ { 0, 0, true }, { 0, 0, false }, { 1, 0, false }, { 0, 1, true }, { 1, 1, true }, { 2, 1, false }, { 0, 2, true } }) do
            local lx, ly = ox + l[1] * step, oy + l[2] * step
            if l[3] then bb:paintRect(lx, ly - math.floor(bar / 2), step, bar, black) else bb:paintRect(lx - math.floor(bar / 2), ly, bar, step, black) end
        end
        for row = 0, 2 do
            for col = 0, 2 do GC().disc(bb, ox + col * step, oy + row * step, math.max(3, math.floor(d * 0.05)), black) end
        end
    elseif kind == "checkers" then
        -- a corner of the board, four squares by four: pieces of both sides on the dark squares, one of them a king
        local cell = math.floor(d * 0.23)
        local ox, oy = x + math.floor((d - cell * 4) / 2), y + math.floor((d - cell * 4) / 2)
        local frame = math.max(1, thin * 2)
        bb:paintRect(ox - frame, oy - frame, cell * 4 + frame * 2, cell * 4 + frame * 2, black)
        bb:paintRect(ox, oy, cell * 4, cell * 4, white)
        for row = 0, 3 do
            for col = 0, 3 do
                if (row + col) % 2 == 1 then
                    bb:paintRect(ox + col * cell, oy + row * cell, cell, cell, shade(0.4))
                    GC().rect(bb, ox + col * cell, oy + row * cell, cell, cell, Screen_.SQUARE, nil)
                end
            end
        end
        local rad = math.max(2, math.floor(cell * 0.36))
        for _i, p in ipairs({ { 0, 1, 1 }, { 1, 2, 1 }, { 2, 1, 0, true }, { 3, 0, 0 }, { 3, 2, 0 } }) do
            local cx, cy = ox + p[2] * cell + math.floor(cell / 2), oy + p[1] * cell + math.floor(cell / 2)
            Screen_.piece(bb, cx, cy, rad, p[3])
            if p[4] then Screen_.crown(bb, cx, cy, rad * 0.5, rad * 0.3, (p[3] == 0 and not GC().on()) and white or black) end
        end
    elseif kind == "lastcard" then
        local w, h = math.floor(d * 0.60), math.floor(d * 0.84)
        local cx, cy = x + math.floor((d-w)/2), y + math.floor((d-h)/2)
        bb:paintRoundedRect(cx, cy, w, h, black, thin * 3)
        GC().disc(bb, cx + math.floor(w/2), cy + math.floor(h/2), math.floor(w*0.27), white)
    elseif kind == "propertysets" then
        local w = math.floor(d * 0.26)
        for i = 0, 2 do
            local bx = x + math.floor(d * (0.05 + i * 0.32))
            local h = math.floor(d * (i == 1 and 0.74 or 0.5))
            local by = y + math.floor(d * 0.9) - h
            bb:paintRect(bx, by, w, h, black)
            for j = 1, (i == 1 and 3 or 2) do
                bb:paintRect(bx + math.floor(w / 4), by + math.floor(d * (j * 0.19 - 0.1)), math.floor(w / 2), math.floor(w / 3), white)
            end
        end
    elseif kind == "mahjongturns" then
        local w, h = math.floor(d * 0.43), math.floor(d * 0.7)
        for i = 0, 1 do
            local cx, cy = x + math.floor(d * (0.03 + i * 0.5)), y + math.floor(d * 0.12)
            bb:paintRoundedRect(cx + 2 * thin, cy + 2 * thin, w, h, shade(0.5), thin * 3)
            bb:paintRoundedRect(cx, cy, w, h, white, thin * 3)
            bb:paintBorder(cx, cy, w, h, thin * 2, black, thin * 3)
            for j = 1, 3 do GC().disc(bb, cx + math.floor(w / 2), cy + math.floor(h * j / 4), math.floor(w * 0.15), black) end
        end
    elseif kind == "sharedcross" or kind == "crossrace" then
        local step = math.floor(d / 5)
        for i = 0, 4 do
            for j = 0, 4 do
                local cx, cy = x + step * i, y + step * j
                bb:paintRect(cx, cy, step, step, i % 2 == 1 and j % 2 == 1 and black or j == 2 and shade(0.3) or white)
                bb:paintBorder(cx, cy, step, step, thin, black, 0)
            end
        end
    elseif kind == "wordrace" or kind == "wordcoop" then
        local step = math.floor(d / 4)
        for i = 0, 3 do
            for j = 0, 3 do
                local cx, cy = x + step * i, y + step * j
                local marked = i == j or (kind == "wordcoop" and i + j == 3)
                bb:paintRect(cx, cy, step - thin, step - thin, marked and black or shade(0.16))
                GC().disc(bb, cx + math.floor(step / 2), cy + math.floor(step / 2), math.floor(step / 5), marked and white or black)
            end
        end
    elseif kind == "sharedhive" then
        local r = math.floor(d * 0.14)
        for i = 0, 6 do
            local cx = x + math.floor(d * (0.5 + (i == 0 and 0 or 0.32 * math.cos(i * math.pi / 3))))
            local cy = y + math.floor(d * (0.5 + (i == 0 and 0 or 0.32 * math.sin(i * math.pi / 3))))
            GC().disc(bb, cx, cy, r, black)
            if i > 0 then GC().disc(bb, cx, cy, r - thin * 2, white) end
        end
    elseif kind == "tripoly" then
        local w, h = math.floor(d * 0.56), math.floor(d * 0.78)
        bb:paintRoundedRect(x, y, w, h, white, thin * 3)
        bb:paintBorder(x, y, w, h, thin * 2, black, thin * 3)
        local half = math.floor(d * 0.15)
        for i = -half, half do
            local dx = half - math.abs(i)
            GC().rect(bb, x + math.floor(w / 2) - dx, y + math.floor(h / 2) + i, dx * 2 + 1, 1, GC().RED, black)
        end
        local cx, cy, r = x + math.floor(d * 0.65), y + math.floor(d * 0.64), math.floor(d * 0.32)
        GC().disc(bb, cx, cy, r, GC().ink(GC().YELLOW) or white)
        GC().disc(bb, cx, cy, r, black, thin * 2)
        GC().disc(bb, cx, cy, math.floor(r * 0.6), black, thin * 2)
    elseif kind == "rummy" then
        local w, h, r = math.floor(d * 0.4), math.floor(d * 0.62), math.floor(d * 0.04)
        for i = 0, 2 do
            local cx, cy = x + math.floor(d * (0.06 + i * 0.24)), y + math.floor(d * (0.05 + i * 0.14))
            bb:paintRoundedRect(cx, cy, w, h, white, r)
            bb:paintBorder(cx, cy, w, h, thin * 2, black, r)
            for j = 0, i do
                GC().disc(bb, cx + math.floor(w * 0.3), cy + math.floor(h * (0.23 + j * 0.26)), math.floor(w * 0.12), black)
            end
        end
    elseif kind == "gofish" then
        local cx, cy, r = x + math.floor(d * 0.58), y + math.floor(d / 2), math.floor(d * 0.31)
        for i = 0, math.floor(d * 0.24) do
            local h = math.floor(d * 0.25) - i
            bb:paintRect(x + math.floor(d * 0.06) + i, cy - h, 1, h * 2 + 1, black)
        end
        GC().disc(bb, cx, cy, r, black)
        GC().disc(bb, cx + math.floor(r * 0.4), cy - math.floor(r * 0.2), math.floor(r * 0.2), white)
    elseif kind == "crazyeights" then
        local w, h, r = math.floor(d * 0.55), math.floor(d * 0.76), math.floor(d * 0.06)
        for i = 0, 1 do
            local cx, cy = x + math.floor(d * (0.08 + 0.28 * i)), y + math.floor(d * (0.03 + 0.16 * i))
            bb:paintRoundedRect(cx, cy, w, h, i == 0 and shade(0.55) or white, r)
            if i == 0 then GC().rounded(bb, cx, cy, w, h, GC().BLUE, nil, r) end
            bb:paintBorder(cx, cy, w, h, thin * 2, black, r)
            if i == 1 then
                for _, pos in ipairs({ 0.33, 0.67 }) do
                    local mx, my = cx + math.floor(w / 2), cy + math.floor(h * pos)
                    GC().disc(bb, mx, my, math.floor(h * 0.19), black)
                    GC().disc(bb, mx, my, math.floor(h * 0.12), white)
                end
            end
        end
    elseif kind == "propertylane" then
        -- a corner of the board: spaces round its edge with their sets' bands, a house on one, and a die
        local side = math.floor(d * 0.86)
        local ox, oy = x + math.floor((d - side) / 2), y + math.floor((d - side) / 2)
        local cell = math.floor(side / 4)
        local frame = math.max(1, thin * 2)
        bb:paintRect(ox, oy, side, side, white)
        bb:paintBorder(ox, oy, side, side, frame, black)
        bb:paintRect(ox, oy + side - cell, side, frame, black)
        bb:paintRect(ox + cell, oy, frame, side, black)
        for k = 1, 3 do
            bb:paintRect(ox + cell + k * cell, oy + side - cell, frame, cell, black)
            bb:paintRect(ox, oy + k * cell - frame, cell, frame, black)
        end
        for k = 1, 3 do
            local bx = ox + k * cell + frame
            local grey = k == 3 and 0.3 or 0.62
            bb:paintRect(bx, oy + side - math.floor(cell * 0.32), cell - frame, math.floor(cell * 0.32) - frame, shade(grey))
            GC().rect(bb, bx, oy + side - math.floor(cell * 0.32), cell - frame, math.floor(cell * 0.32) - frame, Screen_.SETS[k == 3 and 4 or 2], nil)
        end
        -- (a house: a box with a roof)
        local hx, hy, hw = ox + cell + math.floor(cell * 0.3), oy + side - math.floor(cell * 0.78), math.floor(cell * 0.44)
        bb:paintRect(hx, hy, hw, math.floor(hw * 0.6), black)
        for k = 0, math.floor(hw / 2) do bb:paintRect(hx + math.floor(hw / 2) - k, hy - math.floor(hw / 2) + k, k * 2 + 1, 1, black) end
        local size = math.floor(side * 0.34)
        local dx, dy = ox + cell + math.floor((side - cell - size) / 2), oy + math.floor((side - cell - size) / 2)
        bb:paintRoundedRect(dx + thin * 2, dy + thin * 2, size, size, shade(0.55), math.floor(size * 0.18))
        bb:paintRoundedRect(dx, dy, size, size, white, math.floor(size * 0.18))
        bb:paintBorder(dx, dy, size, size, math.max(2, thin * 2), black, math.floor(size * 0.18))
        for _k, at in ipairs(Screen_.PIPS[5]) do
            local col, row = (at - 1) % 3, math.floor((at - 1) / 3)
            GC().disc(bb, dx + math.floor(size / 4 * (col + 1)), dy + math.floor(size / 4 * (row + 1)), math.max(2, math.floor(size * 0.085)), black)
        end
    elseif kind == "categoryrush" then
        -- a list being filled in, and the round's letter on its tile
        local pw, ph = math.floor(d * 0.52), math.floor(d * 0.82)
        local px, py = x + math.floor(d * 0.42), y + math.floor(d * 0.08)
        local r = math.floor(d * 0.05)
        bb:paintRoundedRect(px + thin * 2, py + thin * 2, pw, ph, shade(0.55), r)
        bb:paintRoundedRect(px, py, pw, ph, white, r)
        bb:paintBorder(px, py, pw, ph, math.max(2, thin * 2), black, r)
        for i = 0, 3 do
            bb:paintRect(px + math.floor(pw * 0.34), py + math.floor(ph * (0.2 + i * 0.2)), math.floor(pw * (i == 3 and 0.26 or 0.5)), math.max(2, thin * 2),
                i == 3 and shade(0.45) or black)
        end
        local side = math.floor(d * 0.46)
        local tx, ty = x + math.floor(d * 0.04), y + math.floor(d * 0.26)
        local tr = math.floor(side * 0.2)
        bb:paintRoundedRect(tx + thin * 2, ty + thin * 2, side, side, shade(0.55), tr)
        bb:paintRoundedRect(tx, ty, side, side, white, tr)
        GC().rounded(bb, tx, ty, side, side, GC().YELLOW, nil, tr)
        bb:paintBorder(tx, ty, side, side, math.max(2, thin * 2), black, tr)
        local letter = require("ui/widget/textwidget"):new{ text = "A",
            face = Font:getFace("smallinfofontbold", math.max(5, math.floor(side * 0.62 * 160 / Device.screen:getDPI() + 0.5))) }
        letter:paintTo(bb, tx + math.floor((side - letter:getSize().w) / 2), ty + math.floor((side - letter:getSize().h) / 2))
        letter:free()
    end
end

return Screen_
