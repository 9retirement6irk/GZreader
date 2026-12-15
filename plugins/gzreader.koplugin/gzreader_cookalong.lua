--[[--
Cook along: a recipe one step at a time, on a cookbook stand, with a kitchen
timer. Opened from a recipe's page in the binder (gzreader_recipepage.lua).

- the step in large type on a page held by the stand's brass clips, "Step 3
  of 5" and a dot for each step; under it "You'll need": the ingredients
  the step names (Cook.needs);
- Back a step / Next step under the stand (also swipes, the page keys,
  Left and Right);
- a round kitchen timer: it's set from the step's time when it has one
  ("Bake 50 to 60 minutes" sets 50; Cook.minutesIn), shaded for what's set;
  Start / Pause, − 5 and + 5 minutes. It keeps going when Cook along is
  closed and rings with a message that stays on screen (and a flash) when
  it's done, for the time GZreader runs. Its clock counts the time the
  Kindle sleeps: if it sleeps through the end, the message is there when
  it wakes.

On a colour screen the stand is wood, the clips brass and the timer
tomato red; greys everywhere else.

Cook.steps, Cook.minutesIn, Cook.needs and the timer's sums (Cook.left,
Cook.start, Cook.pause, Cook.add) are pure and tested in run_tests.lua.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local function Shop() return require("gzreader_bookshop") end
local function Box() return require("gzreader_recipebox") end

local Cook = {
    MAX_MINUTES = 600,
    TICK = 30,           -- seconds between the timer's looks at the clock while it runs
    PAL = {
        counter = { 0.10, { 235, 228, 211 } },
        paper = { 0, { 253, 249, 238 } },
        wood = { 0.40, { 189, 143, 98 } },
        ledge = { 0.62, { 138, 96, 56 } },
        brass = { 0.16, { 220, 187, 106 } },
        timer = { 0.55, { 232, 85, 63 } },
        set = { 0.25, { 245, 177, 159 } },
        chip = { 0.06, { 216, 236, 217 } },
    },
    timer = nil, -- { set = s, ends = clock s (running) | nil, left = s (paused), what = text }
}

---------------------------------------------------------------- the steps

--- The recipe's steps for cooking along: { { n, text, section } … } (the
--- numbers from 1 again in each section, as the page shows them).
function Cook.steps(r)
    local out, n, section = {}, 0, nil
    for _i, st in ipairs(type(r) == "table" and r.steps or {}) do
        if st.title then
            section, n = st.title, 0
        elseif st.text then
            n = n + 1
            out[#out + 1] = { n = n, text = st.text, section = section }
        end
    end
    return out
end

--- The first time a step's text gives, in minutes (nil: none). "50 to 60
--- minutes" and "50–60 min" give 50, "1 hour 20 minutes" 80, "an hour" 60.
function Cook.minutesIn(text)
    if type(text) ~= "string" then return nil end
    local s = " " .. text:lower():gsub("–", "-"):gsub("—", "-") .. " "
    s = s:gsub("(%d+)%s*%-%s*%d+", "%1"):gsub("(%d+)%s+to%s+%d+", "%1"):gsub("(%d+)%s+or%s+%d+", "%1")
    s = s:gsub("half an hour", "30 minutes"):gsub("an hour and a half", "90 minutes"):gsub("%f[%a]an hour", "1 hour")
    local hm_h, hm_m = s:match("(%d+)%s*h[ou]*r?s?%f[%A]%s*(%d+)%s*m[in]*")
    if hm_h then return math.min(Cook.MAX_MINUTES, tonumber(hm_h) * 60 + tonumber(hm_m)) end
    local best, best_at
    local function try(pat, mult)
        local at, num = select(1, s:find(pat)), select(3, s:find(pat))
        if at and (not best_at or at < best_at) then best, best_at = tonumber(num) * mult, at end
    end
    try("(%d+)%s*hours?%f[%A]", 60)
    try("(%d+)%s*hrs?%f[%A]", 60)
    try("(%d+)%s*h%f[%A]", 60)
    try("(%d+)%s*minutes?%f[%A]", 1)
    try("(%d+)%s*mins?%f[%A]", 1)
    if not best or best <= 0 then return nil end
    return math.min(Cook.MAX_MINUTES, best)
end

local STOP = {}
for w in ([[cup cups tbsp tsp tbs teaspoon teaspoons tablespoon tablespoons gram grams ounce ounces pound pounds
    large small medium fresh freshly chopped minced sliced diced melted softened beaten ripe room temperature plus more
    optional pinch about into cut and the for with divided finely roughly cold warm hot whole ground taste extra some
    can cans package packages piece pieces clove cloves stick sticks handful dash quart quarts pint pints litre liter
    litres liters peeled grated packed heaping level few each cooked uncooked dried drained rinsed halved quartered]]):gmatch("%a+") do
    STOP[w] = true
end

local function stem(w)
    if #w > 4 and w:sub(-3) == "ies" then return w:sub(1, -4) .. "y" end
    if #w > 4 and w:sub(-2) == "es" and not w:match("[aeiou]es$") then return w:sub(1, -3) end
    if #w > 3 and w:sub(-1) == "s" and w:sub(-2) ~= "ss" then return w:sub(1, -2) end
    return w
end

--- The ingredients (their texts, in the recipe's order) a step's text
--- names: a word of the ingredient's (not a measure or a word like
--- "chopped") is in the step, singular or plural. At most `max` (6).
function Cook.needs(text, ingredients, max)
    max = max or 6
    local said = {}
    for w in tostring(text or ""):lower():gmatch("%a+") do said[stem(w)] = true end
    local out = {}
    for _i, ing in ipairs(ingredients or {}) do
        if ing.text and #out < max then
            local hit = false
            for w in ing.text:lower():gsub("%b()", ""):gmatch("%a+") do
                if #w >= 3 and not STOP[w] and said[stem(w)] then hit = true end
            end
            if hit then out[#out + 1] = ing.text end
        end
    end
    return out
end

---------------------------------------------------------------- the timer's sums

--- Seconds left on timer `t` at clock `now` (seconds), never below 0.
function Cook.left(t, now)
    if not t then return 0 end
    if t.ends then return math.max(0, t.ends - now) end
    return math.max(0, t.left or t.set or 0)
end

function Cook.running(t) return t ~= nil and t.ends ~= nil end

--- A timer set to `minutes` (not running).
function Cook.set(minutes, what)
    local s = math.max(0, math.min(Cook.MAX_MINUTES, minutes or 0)) * 60
    return { set = s, left = s, what = what }
end

function Cook.start(t, now)
    if t and not t.ends and Cook.left(t, now) > 0 then t.ends = now + Cook.left(t, now); t.left = nil end
    return t
end

function Cook.pause(t, now)
    if t and t.ends then t.left = Cook.left(t, now); t.ends = nil end
    return t
end

--- `minutes` more (or fewer) on the timer, running or not; never below 0.
function Cook.add(t, minutes, now)
    if not t then return t end
    local left = math.max(0, math.min(Cook.MAX_MINUTES * 60, Cook.left(t, now) + minutes * 60))
    if t.ends then t.ends = now + left else t.left = left end
    t.set = math.max(t.set or 0, left)
    return t
end

--- The clock the timer goes by: counts the time asleep where it can.
function Cook.now()
    local ok, time = pcall(require, "ui/time")
    if ok and time.boottime_or_realtime_coarse then return time.to_s(time.boottime_or_realtime_coarse()) end
    return os.time()
end

---------------------------------------------------------------- ringing

local function tickTask() Cook.tick() end

function Cook.tick()
    UIManager:unschedule(tickTask)
    local t = Cook.timer
    if not Cook.running(t) then return end
    local left = Cook.left(t, Cook.now())
    if left <= 0 then
        Cook.timer = nil
        Cook.ring(t)
    else
        UIManager:scheduleIn(math.min(Cook.TICK, left), tickTask)
    end
    if Cook.page then Cook.page:redraw() end
end

function Cook.ring(t)
    require("gzreader_log").info("cook along: the timer rang")
    local InfoMessage = require("ui/widget/infomessage")
    UIManager:show(InfoMessage:new{ text = t and t.what and T(_("Time's up!\n\n%1"), t.what) or _("Time's up!") })
    UIManager:setDirty(nil, "full")
end

---------------------------------------------------------------- the page

local Page = InputContainer:extend{ covers_fullscreen = true, recipe = nil, at = 1 }

--- Where things go on a w x h screen. Pure. { fits, bar, stand, sheet,
--- nav = { y, h }, dial = { cx, cy, r }, side = { x, y, w } }.
function Cook.layout(w, h, s)
    s = s or S
    local L = { w = w, h = h }
    L.bar = { h = s(56) }
    local pad = s(24)
    local body_y = L.bar.h + s(18)
    local body_h = h - body_y - s(16)
    local stand_h = math.floor(body_h * 0.52)
    L.stand = { x = pad, y = body_y, w = w - 2 * pad, h = stand_h }
    L.sheet = { x = L.stand.x + s(22), y = L.stand.y + s(20), w = L.stand.w - s(44), h = stand_h - s(20) - s(36) }
    L.nav = { y = L.stand.y + stand_h + s(14), h = s(52) }
    local area_y = L.nav.y + L.nav.h + s(16)
    local area_h = h - s(16) - area_y
    local r = math.floor(math.min(s(98), (area_h - s(24)) / 2, (w - 2 * pad) / 4))
    L.dial = { cx = pad + s(6) + r, cy = area_y + s(14) + r, r = r }
    L.side = { x = L.dial.cx + r + s(26), y = area_y + s(4), w = w - pad - (L.dial.cx + r + s(26)) }
    L.fits = r >= s(56) and L.sheet.h >= s(150) and L.side.w >= s(150)
    return L
end

function Page:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.colour = require("gzreader_colour").enabled()
    self.L = Cook.layout(self.dimen.w, self.dimen.h)
    self.steps = Cook.steps(self.recipe)
    self.ings = {}
    for _i, ing in ipairs(self.recipe.ingredients or {}) do
        if ing.text then self.ings[#self.ings + 1] = ing end
    end
    self:setFor()
    if Device:hasKeys() then
        local g = Device.input.group
        self.key_events = {
            GzClose = { { g.Back } },
            GzNext = { { g.PgFwd } }, GzPrev = { { g.PgBack } },
            GzRight = { { "Right" } }, GzLeft = { { "Left" } },
            GzMore = { { "Up" } }, GzLess = { { "Down" } },
            GzPress = { { "Press" } },
        }
    end
    if Device:isTouchDevice() then
        local range = function() return self.dimen end
        self.ges_events = {
            GzTap = { GestureRange:new{ ges = "tap", range = range } },
            GzSwipe = { GestureRange:new{ ges = "swipe", range = range } },
        }
    end
    Cook.page = self
end

--- The timer for this step: a running one is kept; otherwise set from the
--- step's time (or left at nothing).
function Page:setFor()
    if Cook.running(Cook.timer) then return end
    local st = self.steps[self.at]
    local mins = st and Cook.minutesIn(st.text)
    local what = st and T(_("%1, step %2"), self.recipe.name or "", st.n) or nil
    Cook.timer = mins and Cook.set(mins, what) or Cook.set(0, what)
end

function Page:onCloseWidget()
    if Cook.page == self then Cook.page = nil end
    if Cook.timer and not Cook.running(Cook.timer) then Cook.timer = nil end
end

function Page:getSize() return self.dimen end
function Page:redraw() UIManager:setDirty(self, function() return "ui", self.dimen end) end

function Page:go(by)
    local to = math.max(1, math.min(#self.steps, self.at + by))
    if to ~= self.at then
        self.at = to
        self:setFor()
        self:redraw()
    end
    return true
end

function Page:toggle()
    local t, now = Cook.timer, Cook.now()
    if Cook.running(t) then Cook.pause(t, now)
    elseif t and Cook.left(t, now) > 0 then
        Cook.start(t, now)
        Cook.tick()
    end
    self:redraw()
    return true
end

function Page:plus(minutes)
    Cook.timer = Cook.timer or Cook.set(0)
    Cook.add(Cook.timer, minutes, Cook.now())
    if Cook.running(Cook.timer) then Cook.tick() end
    self:redraw()
    return true
end

function Page:onGzClose() UIManager:close(self); return true end
function Page:onGzNext() return self:go(1) end
function Page:onGzPrev() return self:go(-1) end
function Page:onGzRight() return self:go(1) end
function Page:onGzLeft() return self:go(-1) end
function Page:onGzMore() return self:plus(5) end
function Page:onGzLess() return self:plus(-5) end
function Page:onGzPress() return self:toggle() end

local function inside(r, pos) return r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h end

function Page:onGzTap(_arg, ges)
    local z, pos = self.zones or {}, ges.pos
    if inside(z.close, pos) then return self:onGzClose() end
    if inside(z.prev, pos) then return self:go(-1) end
    if inside(z.next, pos) then
        if self.at >= #self.steps then return self:onGzClose() end
        return self:go(1)
    end
    if inside(z.start, pos) or inside(z.dial, pos) then return self:toggle() end
    if inside(z.less, pos) then return self:plus(-5) end
    if inside(z.more, pos) then return self:plus(5) end
    return true
end

function Page:onGzSwipe(_arg, ges)
    if ges.direction == "west" then return self:go(1) end
    if ges.direction == "east" then return self:go(-1) end
    return true
end

---------------------------------------------------------------- painting

local function fill(...) return Box().fillWith(...) end

--- `text` in lines at most `max` px wide in `face` (as the font measures).
local function wrapLines(face, max, text)
    local RenderText = require("ui/rendertext")
    local lines = {}
    for para in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
        local cur = ""
        for word in para:gmatch("%S+") do
            local try = cur == "" and word or (cur .. " " .. word)
            if cur == "" or RenderText:sizeUtf8Text(0, max * 4, face, try, true, false).x <= max then cur = try
            else lines[#lines + 1] = cur; cur = word end
        end
        if cur ~= "" then lines[#lines + 1] = cur end
    end
    return lines
end

local function key(bb, label, x, y, w, h, opts)
    opts = opts or {}
    local r = opts.round and math.floor(h / 2) or S(6)
    if opts.dark then bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_BLACK, r)
    elseif opts.paint then fill(bb, opts.colour, opts.paint, x, y, w, h, r)
    else bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_WHITE, r) end
    bb:paintBorder(x, y, w, h, math.max(2, S(2)), Blitbuffer.COLOR_BLACK, r)
    Shop().draw.text(bb, label, Font:getFace("cfont", opts.size or 16), x + math.floor(w / 2), y + math.floor(h / 2),
        { center = true, middle = true, bold = true, max_width = w - S(12), color = opts.dark and Blitbuffer.COLOR_WHITE or nil })
    return { x = x, y = y, w = w, h = h }
end

--- The dial's shaded part: `deg` degrees clockwise from the top.
local function sector(bb, colour, c, cx, cy, r, deg)
    if deg <= 0 then return end
    local full = deg >= 360
    for dy = -r, r do
        local hw = math.floor(math.sqrt(r * r - dy * dy))
        local run_x
        for dx = -hw, hw + 1 do
            local on = false
            if dx <= hw then
                if full then on = true
                else
                    local a = math.deg(math.atan2(dx, -dy))
                    if a < 0 then a = a + 360 end
                    on = a <= deg
                end
            end
            if on and not run_x then run_x = dx
            elseif not on and run_x then
                fill(bb, colour, c, cx + run_x, cy + dy, dx - run_x, 1)
                run_x = nil
            end
        end
    end
end
Cook.sector = sector

function Page:paintTo(bb, x, y)
    local D = Shop().draw
    local L, PAL = self.L, Cook.PAL
    local bw = math.max(2, S(2))
    local W, H = self.dimen.w, self.dimen.h
    self.zones = {}
    -- the bar
    bb:paintRect(x, y, W, L.bar.h, Blitbuffer.COLOR_WHITE)
    bb:paintRect(x, y + L.bar.h - bw, W, bw, Blitbuffer.COLOR_BLACK)
    local mid = y + math.floor(L.bar.h / 2)
    D.text(bb, "✕", Font:getFace("cfont", 20), x + S(28), mid, { center = true, middle = true, bold = true })
    self.zones.close = { x = x, y = y, w = S(64), h = L.bar.h }
    D.text(bb, T(_("%1 · cook along"), self.recipe.name or ""), Font:getFace("cfont", 17), x + math.floor(W / 2), mid,
        { center = true, middle = true, bold = true, max_width = W - S(150) })
    fill(bb, self.colour, PAL.counter, x, y + L.bar.h, W, H - L.bar.h)
    -- the stand: wood with its grain, the page, the brass clips, the ledge
    local st, sh = L.stand, L.sheet
    fill(bb, self.colour, PAL.wood, x + st.x, y + st.y, st.w, st.h, S(12))
    for gy = y + st.y + S(16), y + st.y + st.h - S(8), S(18) do
        fill(bb, self.colour, PAL.ledge, x + st.x + S(6), gy, st.w - S(12), math.max(1, S(1)))
    end
    bb:paintBorder(x + st.x, y + st.y, st.w, st.h, bw, Blitbuffer.COLOR_BLACK, S(12))
    bb:paintRect(x + sh.x + S(4), y + sh.y + S(4), sh.w, sh.h, D.gray(0.35))
    fill(bb, self.colour, PAL.paper, x + sh.x, y + sh.y, sh.w, sh.h)
    bb:paintBorder(x + sh.x, y + sh.y, sh.w, sh.h, bw, Blitbuffer.COLOR_BLACK)
    for _i, cx in ipairs({ sh.x + math.floor(sh.w * 0.2), sh.x + math.floor(sh.w * 0.8) - S(34) }) do
        fill(bb, self.colour, PAL.brass, x + cx, y + st.y + S(8), S(34), S(22), S(4))
        bb:paintBorder(x + cx, y + st.y + S(8), S(34), S(22), bw, Blitbuffer.COLOR_BLACK, S(4))
    end
    fill(bb, self.colour, PAL.ledge, x + st.x - S(8), y + st.y + st.h - S(30), st.w + S(16), S(24), S(4))
    bb:paintBorder(x + st.x - S(8), y + st.y + st.h - S(30), st.w + S(16), S(24), bw, Blitbuffer.COLOR_BLACK, S(4))
    -- the step
    local step = self.steps[self.at]
    local tx, tw = x + sh.x + S(22), sh.w - S(44)
    local ty = y + sh.y + S(20)
    if not step then
        D.text(bb, _("This recipe has no steps to cook along with."), Font:getFace("cfont", 18), tx, ty + S(20), { max_width = tw })
    else
        local head = T(_("STEP %1 OF %2"), self.at, #self.steps)
        if step.section then head = head .. " · " .. step.section:upper() end
        D.text(bb, head, Font:getFace("cfont", 14), tx, ty, { bold = true, max_width = tw - #self.steps * S(18) })
        for k = 1, #self.steps do
            local dx = x + sh.x + sh.w - S(22) - (#self.steps - k) * S(18) - S(6)
            if #self.steps <= 12 then
                if k <= self.at then bb:paintCircle(dx, ty + S(9), S(6), Blitbuffer.COLOR_BLACK)
                else bb:paintCircle(dx, ty + S(9), S(6), Blitbuffer.COLOR_BLACK, bw) end
            end
        end
        -- the words: as large as fit with "You'll need" under them
        local needs = Cook.needs(step.text, self.ings)
        local need_h = #needs > 0 and S(82) or 0
        local room = sh.h - S(20) - S(36) - need_h - S(10)
        local lines, lh
        for _i, size in ipairs({ 26, 22, 18, 15 }) do
            lh = math.floor(S(size) * 1.4)
            lines = wrapLines(Font:getFace("cfont", size), tw, step.text)
            lines.face = Font:getFace("cfont", size)
            if #lines * lh <= room then break end
        end
        local ly = ty + S(30)
        for _i, line in ipairs(lines) do
            if ly + lh > ty + S(30) + room then break end
            D.text(bb, line, lines.face, tx, ly, { max_width = tw })
            ly = ly + lh
        end
        if #needs > 0 then
            local ny = y + sh.y + sh.h - S(14) - need_h
            D.text(bb, _("You'll need"), D.hand(22), tx, ny, {})
            local cx, cy = tx, ny + S(30)
            local cface = Font:getFace("cfont", 13)
            for _i, n in ipairs(needs) do
                local TextWidget = require("ui/widget/textwidget")
                local t = TextWidget:new{ text = n, face = cface, max_width = tw - S(24) }
                local w = t:getSize().w + S(24)
                if cx + w > tx + tw then
                    cx, cy = tx, cy + S(34)
                    if cy + S(30) > y + sh.y + sh.h then t:free(); break end
                end
                fill(bb, self.colour, PAL.chip, cx, cy, w, S(28), S(14))
                bb:paintBorder(cx, cy, w, S(28), bw, Blitbuffer.COLOR_BLACK, S(14))
                t:paintTo(bb, cx + S(12), cy + math.floor((S(28) - t:getSize().h) / 2))
                t:free()
                cx = cx + w + S(8)
            end
        end
    end
    -- back a step, next step
    local nw = math.floor((st.w - S(12)) / 2)
    self.zones.prev = key(bb, "‹ " .. _("Back a step"), x + st.x, y + L.nav.y, nw, L.nav.h, { colour = self.colour })
    self.zones.next = key(bb, self.at >= #self.steps and _("Done") or (_("Next step") .. " ›"), x + st.x + nw + S(12), y + L.nav.y, nw, L.nav.h,
        { dark = true })
    -- the kitchen timer
    local dl = L.dial
    local cx, cy, r = x + dl.cx, y + dl.cy, dl.r
    local t, now = Cook.timer, Cook.now()
    local left = Cook.left(t, now)
    local function circle(rad, c, width) bb:paintCircle(cx, cy, rad, c, width) end
    -- the knob on top, the body, the face
    fill(bb, self.colour, PAL.timer, cx - S(14), cy - r - S(14), S(28), S(18), S(5))
    bb:paintBorder(cx - S(14), cy - r - S(14), S(28), S(18), bw, Blitbuffer.COLOR_BLACK, S(5))
    local body = self.colour and Blitbuffer.ColorRGB32 and Blitbuffer.ColorRGB32(PAL.timer[2][1], PAL.timer[2][2], PAL.timer[2][3], 0xFF) or D.gray(PAL.timer[1])
    circle(r, body)
    circle(r, Blitbuffer.COLOR_BLACK, bw)
    local fr = r - S(16)
    circle(fr, Blitbuffer.COLOR_WHITE)
    sector(bb, self.colour, PAL.set, cx, cy, fr - 1, math.min(360, math.floor(left / 3600 * 360 + 0.5)))
    circle(fr, Blitbuffer.COLOR_BLACK, bw)
    for k = 0, 11 do
        local a = math.rad(k * 30)
        local px, py = cx + math.floor(math.sin(a) * (fr - S(7))), cy - math.floor(math.cos(a) * (fr - S(7)))
        bb:paintCircle(px, py, k % 3 == 0 and S(3) or S(2), Blitbuffer.COLOR_BLACK)
    end
    local ir = math.floor(fr * 0.55)
    circle(ir, Blitbuffer.COLOR_WHITE)
    circle(ir, Blitbuffer.COLOR_BLACK, bw)
    local mins = math.ceil(left / 60)
    D.text(bb, left > 0 and left < 60 and "<1" or tostring(mins), Font:getFace("cfont", math.max(16, math.floor(ir * 0.6))), cx, cy - S(6),
        { center = true, middle = true, bold = true })
    D.text(bb, _("min"), Font:getFace("cfont", 12), cx, cy + math.floor(ir * 0.45), { center = true, middle = true })
    -- (the pointer at the top)
    for k = 0, S(8) do bb:paintRect(cx - S(8) + k, cy - fr + S(1) + k, 2 * (S(8) - k) + 1, 1, Blitbuffer.COLOR_BLACK) end
    self.zones.dial = { x = cx - r, y = cy - r, w = 2 * r, h = 2 * r }
    -- beside it
    local sd = L.side
    local sx, sy = x + sd.x, y + sd.y
    D.text(bb, _("Kitchen timer"), D.hand(28), sx, sy, {})
    local note
    if Cook.running(t) then note = T(_("Running: %1 min left."), mins)
    elseif left > 0 then
        local stm = step and Cook.minutesIn(step.text)
        note = stm and stm * 60 == left and T(_("Set from this step: %1 min."), stm) or T(_("Set to %1 min."), mins)
    else note = _("No time in this step. Use + 5 to set one.") end
    local nface = Font:getFace("cfont", 14)
    local nlines = wrapLines(nface, sd.w, note)
    local nh = 0
    for _i, line in ipairs(nlines) do
        D.text(bb, line, nface, sx, sy + S(38) + nh, { max_width = sd.w })
        nh = nh + S(20)
    end
    local ky = sy + S(42) + nh + S(10)
    local label = Cook.running(t) and _("Pause") or (left > 0 and T(_("Start %1 min"), mins) or _("Set a time"))
    self.zones.start = key(bb, label, sx, ky, sd.w, S(48), { round = true, paint = PAL.brass, colour = self.colour })
    local hw = math.floor((sd.w - S(10)) / 2)
    self.zones.less = key(bb, "− 5", sx, ky + S(58), hw, S(44), { round = true })
    self.zones.more = key(bb, "+ 5", sx + hw + S(10), ky + S(58), hw, S(44), { round = true })
end

Cook.Page = Page

--- Cook along with `r` (Mealie.recipe). Returns the widget.
function Cook.show(r)
    local page = Page:new{ recipe = r }
    UIManager:show(page, "full")
    return page
end

return Cook
