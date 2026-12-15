--[[
The Notes board's scroll bar (scrolling: Layout → Scroll up and down): a
track down the right edge with a thumb for the rows on screen, and the
dates the notes run through beside it (a month where it begins, a year
where it changes), since notes are sorted by the date they were written or
edited. A tap, or a finger run along it, puts the notes there (where the
finger lifts).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")

local function S(px) return Device.screen:scaleBySize(px) end

local DateBar = InputContainer:extend{ w = 0, h = 0, top = 1, shown = 1, n = 1, marks = nil, callback = nil }

DateBar.WIDTH = 46 -- (scaled by the caller)

--- The thumb (pure): where it starts and how long it is in a track `h` px tall, rows
--- `top`…`top + shown - 1` of `n` on screen; at least `least` px long.
function DateBar.thumb(top, shown, n, h, least)
    n = math.max(1, n or 1)
    shown = math.max(1, math.min(n, shown or 1))
    local last = n - shown + 1
    if last <= 1 then return 0, h end
    local len = math.max(math.min(h, least or 0), math.floor(h * shown / n + 0.5))
    local at = math.floor((h - len) * (math.min(last, math.max(1, top or 1)) - 1) / (last - 1) + 0.5)
    return math.max(0, math.min(h - len, at)), len
end

--- The row to put first for a touch `y` px down the track (pure): the thumb's middle under the finger.
function DateBar.rowAt(y, shown, n, h, least)
    n = math.max(1, n or 1)
    shown = math.max(1, math.min(n, shown or 1))
    local last = n - shown + 1
    if last <= 1 then return 1 end
    local len = select(2, DateBar.thumb(1, shown, n, h, least))
    local f = math.max(0, math.min(1, (y - len / 2) / math.max(1, h - len)))
    return math.floor(f * (last - 1) + 0.5) + 1
end

--- The dates along the rows (pure). `stamps[i]`: the date of row i's first note ("2026-12-14…"),
--- or false for a row that isn't in date order (pinned notes). → { { row =, year =, month =,
--- new_year = bool }… }: a mark where a month begins; `new_year` where the year isn't the one
--- before's (or, for the first, isn't `this_year`).
function DateBar.marks(stamps, this_year)
    local out = {}
    local prev_y, prev_m
    for i = 1, #stamps do
        local st = stamps[i]
        local y, m
        if type(st) == "string" then y, m = st:match("^(%d%d%d%d)%-(%d%d)") end
        y, m = tonumber(y), tonumber(m)
        if y and m and m >= 1 and m <= 12 and (y ~= prev_y or m ~= prev_m) then
            out[#out + 1] = { row = i, year = y, month = m, new_year = y ~= (prev_y or this_year) }
            prev_y, prev_m = y, m
        end
    end
    return out
end

--- Which marks are written (pure), given each one's place `ys[i]` (px down the track), a label's
--- height `lh` and the track's `h`: the years first, then the months that fit between them.
--- → { [i] = true }.
function DateBar.place(marks, ys, lh, h)
    local taken, chosen = {}, {}
    local function fits(y)
        if y < 0 or y + lh > h then return false end
        for _i, t in ipairs(taken) do
            if math.abs(t - y) < lh then return false end
        end
        return true
    end
    for pass = 1, 2 do
        for i, mk in ipairs(marks) do
            if not chosen[i] and (pass == 2 or mk.new_year) and fits(ys[i]) then
                chosen[i] = true
                taken[#taken + 1] = ys[i]
            end
        end
    end
    return chosen
end

--- A mark's words (pure but for the month's name): the year where it changes, else the month.
function DateBar.label(mk)
    if mk.new_year then return tostring(mk.year) end
    return os.date("%b", os.time({ year = mk.year, month = mk.month, day = 1, hour = 12 }))
end

function DateBar:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.w, h = self.h }
    local GestureRange = require("ui/gesturerange")
    local range = function() return self.dimen end
    self.ges_events = {
        TapBar = { GestureRange:new{ ges = "tap", range = range } },
        PanBar = { GestureRange:new{ ges = "pan", range = range } },
        PanBarEnd = { GestureRange:new{ ges = "pan_release", range = range } },
        SwipeBar = { GestureRange:new{ ges = "swipe", range = range } },
        HoldBar = { GestureRange:new{ ges = "hold_release", range = range } },
    }
end

function DateBar:getSize() return Geom:new{ w = self.w, h = self.h } end
function DateBar:room() return S(6), math.max(1, self.h - 2 * S(6)) end -- (the track: a little in from both ends)

function DateBar:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local pad, track = self:room()
    local tw = math.max(2, S(4))
    local bw = math.max(tw, S(10))
    local cx = x + self.w - bw - S(2)
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    bb:paintRoundedRect(cx + math.floor((bw - tw) / 2), y + pad, tw, track, Blitbuffer.COLOR_LIGHT_GRAY, math.floor(tw / 2))
    local least = S(36)
    local at, len = DateBar.thumb(self.top, self.shown, self.n, track, least)
    local Tint = require("gzreader_tint")
    Tint.box(bb, cx, y + pad + at, bw, len, Tint.accent(), Blitbuffer.COLOR_BLACK, math.floor(bw / 2))
    -- the dates, beside the track where the thumb's top is when that row is first
    local marks = self.marks or {}
    if #marks == 0 then return end
    local TextWidget = require("ui/widget/textwidget")
    local face = require("ui/font"):getFace("cfont", 11)
    local probe = TextWidget:new{ text = "2026", face = face }
    local lh = probe:getSize().h
    probe:free()
    local ys = {}
    for i, mk in ipairs(marks) do ys[i] = (DateBar.thumb(mk.row, self.shown, self.n, track, least)) end
    local chosen = DateBar.place(marks, ys, lh, track)
    local room = cx - x - S(3)
    for i, mk in ipairs(marks) do
        if chosen[i] then
            local t = TextWidget:new{ text = DateBar.label(mk), face = face, max_width = room, bold = mk.new_year,
                fgcolor = mk.new_year and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY }
            t:paintTo(bb, x + math.max(0, room - t:getSize().w), y + pad + ys[i])
            t:free()
        end
    end
end

function DateBar:pick(ges)
    local pos = ges and (ges.end_pos or ges.pos)
    if not pos then return true end
    local pad, track = self:room()
    local row = DateBar.rowAt(pos.y - self.dimen.y - pad, self.shown, self.n, track, S(36))
    if self.callback then self.callback(row) end
    return true
end
function DateBar:onTapBar(_arg, ges) return self:pick(ges) end
function DateBar:onPanBar() return true end -- (held while the finger runs along it)
function DateBar:onPanBarEnd(_arg, ges) return self:pick(ges) end
function DateBar:onSwipeBar(_arg, ges) return self:pick(ges) end
function DateBar:onHoldBar(_arg, ges) return self:pick(ges) end

return DateBar
