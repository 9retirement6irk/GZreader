--[[--
Triangles for the game board (gzreader_gameboard.lua): dots on a page; join
them with lines to make triangles, and the triangles colour in a picture.
Drawn by gzreader_trianglesscreen.lua.

Each dot shows how many lines still start at it. Choose a dot, then another:
when a line of the picture joins the two it's drawn, and when all three
sides of a triangle are there the triangle is filled (in its colour on a
colour screen, in its own grey otherwise). Two dots that no line joins: a
miss, counted. Every line drawn: the picture is finished and named. A hint
draws one line for you (the picture then isn't "clean").

The pictures (T.PICTURES) are drawn on a grid of 0–12 each way as lists of
triangles { x1, y1, x2, y2, x3, y3, colour }; their dots and lines are worked
out from those. A picture is sound (T.sound) when no dot lies on another
line or inside a triangle and no two lines cross, so a line can only be
what it looks like.

Kept: store.games.triangles = { played, wins, game = { pic (a picture's id),
drawn = { "3-7", … } (lines, by their dots' numbers, the lower first), misses,
hints, over } }: strings, numbers and lists (it's also sent as JSON to the
person's other devices).
]]

local T = { GRID = 12 }

local _ = require("gettext")

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

-- A colour's name: what it is on a colour screen, and its grey (0 white – 1 black) on any other.
T.COLOURS = {
    white = { "#ffffff", 0.0 }, cream = { "#fff3bf", 0.08 }, sky = { "#a5d8ff", 0.2 }, gold = { "#f5c211", 0.3 },
    orange = { "#f08c00", 0.4 }, rose = { "#e64980", 0.45 }, green = { "#37b24d", 0.5 }, blue = { "#1c7ed6", 0.6 },
    red = { "#c92a2a", 0.65 }, purple = { "#7048e8", 0.7 }, brown = { "#9c6644", 0.75 }, pine = { "#2b6e3f", 0.8 }, dark = { "#343a40", 0.9 },
}

T.PICTURES = {
    { id = "boat", title = _("Sailboat"), tris = {
        { 6, 1, 1, 9, 6, 9, "cream" }, { 6, 1, 6, 9, 11, 9, "red" },
        { 1, 9, 3, 11, 6, 9, "brown" }, { 3, 11, 9, 11, 6, 9, "dark" }, { 9, 11, 11, 9, 6, 9, "brown" },
    } },
    { id = "house", title = _("House"), tris = {
        { 6, 1, 2, 5, 10, 5, "red" },
        { 2, 5, 10, 5, 6, 8, "cream" }, { 10, 5, 10, 11, 6, 8, "gold" }, { 10, 11, 2, 11, 6, 8, "orange" }, { 2, 11, 2, 5, 6, 8, "gold" },
    } },
    { id = "heart", title = _("Heart"), tris = {
        { 3, 1, 0, 4, 6, 3, "rose" }, { 6, 3, 9, 1, 12, 4, "rose" },
        { 0, 4, 6, 3, 6, 6, "red" }, { 6, 3, 12, 4, 6, 6, "red" }, { 0, 4, 6, 6, 6, 11, "purple" }, { 6, 6, 12, 4, 6, 11, "red" },
    } },
    { id = "mountains", title = _("Mountains"), tris = {
        { 4, 3, 0, 10, 7, 10, "blue" }, { 9, 1, 7, 10, 12, 10, "purple" },
        { 0, 10, 7, 10, 0, 12, "green" }, { 7, 10, 12, 12, 0, 12, "pine" }, { 7, 10, 12, 10, 12, 12, "green" },
    } },
    { id = "fish", title = _("Fish"), tris = {
        { 2, 6, 6, 3, 9, 6, "orange" }, { 2, 6, 6, 9, 9, 6, "gold" },
        { 9, 6, 12, 3, 11, 6, "red" }, { 9, 6, 11, 6, 12, 9, "red" }, { 6, 3, 5, 1, 8, 3, "red" },
    } },
    { id = "tree", title = _("Pine tree"), tris = {
        { 6, 1, 3, 5, 9, 5, "green" },
        { 3, 5, 1, 9, 5, 9, "pine" }, { 3, 5, 5, 9, 9, 5, "green" }, { 5, 9, 7, 9, 9, 5, "pine" }, { 7, 9, 11, 9, 9, 5, "green" },
        { 5, 9, 7, 9, 7, 12, "brown" }, { 5, 9, 7, 12, 5, 12, "dark" },
    } },
    { id = "gem", title = _("Gem"), tris = {
        { 3, 2, 1, 5, 4, 5, "sky" }, { 3, 2, 4, 5, 6, 2, "blue" }, { 6, 2, 4, 5, 8, 5, "sky" }, { 6, 2, 8, 5, 9, 2, "blue" }, { 9, 2, 8, 5, 11, 5, "sky" },
        { 1, 5, 4, 5, 6, 11, "blue" }, { 4, 5, 8, 5, 6, 11, "purple" }, { 8, 5, 11, 5, 6, 11, "blue" },
    } },
    { id = "rocket", title = _("Rocket"), tris = {
        { 6, 0, 4, 3, 8, 3, "red" },
        { 4, 3, 8, 3, 6, 9, "cream" }, { 4, 3, 6, 9, 4, 9, "sky" }, { 8, 3, 8, 9, 6, 9, "sky" },
        { 4, 9, 2, 9, 2, 12, "red" }, { 8, 9, 10, 9, 10, 12, "red" },
        { 4, 9, 6, 9, 5, 12, "gold" }, { 6, 9, 8, 9, 7, 12, "orange" },
    } },
    { id = "fox", title = _("Fox"), tris = {
        { 1, 1, 1, 5, 4, 3, "orange" }, { 11, 1, 11, 5, 8, 3, "orange" },
        { 1, 5, 4, 3, 6, 5, "gold" }, { 4, 3, 8, 3, 6, 5, "orange" }, { 8, 3, 11, 5, 6, 5, "gold" },
        { 1, 5, 6, 5, 3, 9, "orange" }, { 11, 5, 6, 5, 9, 9, "orange" },
        { 6, 5, 3, 9, 6, 11, "cream" }, { 6, 5, 9, 9, 6, 11, "white" },
    } },
}

function T.picture(id)
    for _i, p in ipairs(T.PICTURES) do if p.id == id then return p end end
end

local function key(a, b) return (a < b and a or b) .. "-" .. (a < b and b or a) end
T.lineKey = key

--- A picture worked out: dots = { { x, y } } (in the order they first come up), lines = { { a, b, key } } (dots'
--- numbers, the lower first), tris = { { a, b, c, colour } }, line = { [key] = its number }.
local built = {}
function T.build(pic)
    if built[pic.id] then return built[pic.id] end
    local dots, at = {}, {}
    local function dot(x, y)
        local name = x .. "," .. y
        if not at[name] then dots[#dots + 1] = { x = x, y = y }; at[name] = #dots end
        return at[name]
    end
    local lines, line, tris = {}, {}, {}
    local function add(a, b)
        local kk = key(a, b)
        if not line[kk] then
            lines[#lines + 1] = { a = math.min(a, b), b = math.max(a, b), key = kk }
            line[kk] = #lines
        end
    end
    for _i, t in ipairs(pic.tris) do
        local a, b, c = dot(t[1], t[2]), dot(t[3], t[4]), dot(t[5], t[6])
        tris[#tris + 1] = { a = a, b = b, c = c, colour = t[7] }
        add(a, b); add(b, c); add(a, c)
    end
    built[pic.id] = { dots = dots, lines = lines, line = line, tris = tris }
    return built[pic.id]
end

local function cross(ox, oy, ax, ay, bx, by) return (ax - ox) * (by - oy) - (ay - oy) * (bx - ox) end

--- Is a picture sound? true, or false and what's wrong. (For the tests: every picture shipped must be.)
function T.sound(pic)
    local B = T.build(pic)
    local d = B.dots
    for _i, p in ipairs(d) do
        if p.x < 0 or p.y < 0 or p.x > T.GRID or p.y > T.GRID then return false, "a dot off the grid" end
    end
    for _i, t in ipairs(B.tris) do
        if T.COLOURS[t.colour] == nil then return false, "a colour with no name: " .. tostring(t.colour) end
        if cross(d[t.a].x, d[t.a].y, d[t.b].x, d[t.b].y, d[t.c].x, d[t.c].y) == 0 then return false, "a triangle with no area" end
    end
    -- no dot on another line
    for _i, l in ipairs(B.lines) do
        local a, b = d[l.a], d[l.b]
        for n, p in ipairs(d) do
            if n ~= l.a and n ~= l.b and cross(a.x, a.y, b.x, b.y, p.x, p.y) == 0
                and p.x >= math.min(a.x, b.x) and p.x <= math.max(a.x, b.x) and p.y >= math.min(a.y, b.y) and p.y <= math.max(a.y, b.y) then
                return false, "dot " .. n .. " lies on line " .. l.key
            end
        end
    end
    -- no two lines cross
    for i = 1, #B.lines do
        for j = i + 1, #B.lines do
            local l, m = B.lines[i], B.lines[j]
            if l.a ~= m.a and l.a ~= m.b and l.b ~= m.a and l.b ~= m.b then
                local a, b, c, e = d[l.a], d[l.b], d[m.a], d[m.b]
                local s1, s2 = cross(a.x, a.y, b.x, b.y, c.x, c.y), cross(a.x, a.y, b.x, b.y, e.x, e.y)
                local s3, s4 = cross(c.x, c.y, e.x, e.y, a.x, a.y), cross(c.x, c.y, e.x, e.y, b.x, b.y)
                if s1 * s2 < 0 and s3 * s4 < 0 then return false, "lines " .. l.key .. " and " .. m.key .. " cross" end
            end
        end
    end
    -- no dot inside a triangle, no triangle twice
    local seen = {}
    for _i, t in ipairs(B.tris) do
        local ids = { t.a, t.b, t.c }
        table.sort(ids)
        local name = table.concat(ids, "-")
        if seen[name] then return false, "a triangle twice" end
        seen[name] = true
        local a, b, c = d[t.a], d[t.b], d[t.c]
        for n, p in ipairs(d) do
            if n ~= t.a and n ~= t.b and n ~= t.c then
                local s1, s2, s3 = cross(a.x, a.y, b.x, b.y, p.x, p.y), cross(b.x, b.y, c.x, c.y, p.x, p.y), cross(c.x, c.y, a.x, a.y, p.x, p.y)
                if (s1 > 0 and s2 > 0 and s3 > 0) or (s1 < 0 and s2 < 0 and s3 < 0) then return false, "dot " .. n .. " is inside a triangle" end
            end
        end
    end
    return true
end

---------------------------------------------------------------- playing

local function drawnSet(k)
    local set = {}
    for _i, kk in ipairs(k.drawn) do set[kk] = true end
    return set
end
T.drawnSet = drawnSet

--- How many lines still start at each dot: { [dot] = count }.
function T.counts(k)
    local B = T.build(T.picture(k.pic))
    local set, out = drawnSet(k), {}
    for i = 1, #B.dots do out[i] = 0 end
    for _i, l in ipairs(B.lines) do
        if not set[l.key] then out[l.a] = out[l.a] + 1; out[l.b] = out[l.b] + 1 end
    end
    return out
end

--- The triangles whose three sides are drawn: { [triangle] = true }.
function T.filled(k)
    local B = T.build(T.picture(k.pic))
    local set, out = drawnSet(k), {}
    for i, t in ipairs(B.tris) do
        if set[key(t.a, t.b)] and set[key(t.b, t.c)] and set[key(t.a, t.c)] then out[i] = true end
    end
    return out
end

--- Join dots a and b. Returns { drawn = true, filled (how many triangles it finished), won }, { miss = true }, or nil and
--- why: "over", "same" (one dot twice), "there" (that line is drawn already).
function T.join(k, a, b)
    if k.over then return nil, "over" end
    if a == b then return nil, "same" end
    local B = T.build(T.picture(k.pic))
    local kk = key(a, b)
    if not B.line[kk] then
        k.misses = k.misses + 1
        return { miss = true }
    end
    if drawnSet(k)[kk] then return nil, "there" end
    local before = 0
    for _i in pairs(T.filled(k)) do before = before + 1 end
    k.drawn[#k.drawn + 1] = kk
    local after = 0
    for _i in pairs(T.filled(k)) do after = after + 1 end
    local out = { drawn = true, filled = after - before }
    if #k.drawn == #B.lines then k.over = true; out.won = true end
    return out
end

--- A line not drawn yet (from dot `from` when one starts there): its two dots, or nil.
function T.undrawn(k, from)
    local B = T.build(T.picture(k.pic))
    local set = drawnSet(k)
    local any
    for _i, l in ipairs(B.lines) do
        if not set[l.key] then
            if from and (l.a == from or l.b == from) then return l.a, l.b end
            any = any or l
        end
    end
    if any then return any.a, any.b end
end

---------------------------------------------------------------- the game kept

local function valid(k)
    return type(k) == "table" and type(k.pic) == "string" and T.picture(k.pic) ~= nil and type(k.drawn) == "table" and type(k.misses) == "number"
end

function T.state(plugin)
    local games = Board().store(plugin)
    local m = games.triangles
    if not (type(m) == "table" and valid(m.game)) then
        m = type(m) == "table" and m or {}
        m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
        games.triangles = m
        T.deal(plugin)
    end
    return games.triangles, games.triangles.game
end

function T.deal(plugin)
    local games = Board().store(plugin)
    local m = type(games.triangles) == "table" and games.triangles or {}
    games.triangles = m
    m.played = (tonumber(m.played) or 0) + 1
    m.wins = tonumber(m.wins) or 0
    -- (the pictures in turn, starting at one this person's games settle on)
    m.first = tonumber(m.first) or Pz().rng("triangles:" .. tostring(os.time())).pick(#T.PICTURES)
    local pic = T.PICTURES[(m.first + m.played - 2) % #T.PICTURES + 1]
    m.game = { pic = pic.id, drawn = {}, misses = 0, hints = 0 }
    m.recorded = nil
    plugin:save()
    return m, m.game
end

function T.begun(k) return #k.drawn > 0 end

local function finish(plugin, m, k, out, now)
    if k.over and not m.recorded then
        m.recorded = true
        m.wins = (tonumber(m.wins) or 0) + 1
        local stats = Board().store(plugin).stats
        if k.misses == 0 and (k.hints or 0) == 0 then stats.triangles_clean = (stats.triangles_clean or 0) + 1 end
        stats.triangles_seen = type(stats.triangles_seen) == "table" and stats.triangles_seen or {}
        stats.triangles_seen[k.pic] = true
        out.unlocked = Board().record(plugin, { kind = "triangles", set = { title = T.picture(k.pic).title } }, now)
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

--- Join two dots. Returns T.join's result with `unlocked` (achievements, when the picture is finished), or nil and why.
function T.play(plugin, a, b, now)
    local m, k = T.state(plugin)
    local out, why = T.join(k, a, b)
    if not out then return nil, why end
    return finish(plugin, m, k, out, now)
end

--- A hint: one line drawn for you (from dot `from` when one starts there). Returns T.join's result with the dots `a`, `b`.
function T.hint(plugin, from, now)
    local m, k = T.state(plugin)
    if k.over then return nil, "over" end
    local a, b = T.undrawn(k, from)
    if not a then return nil, "over" end
    k.hints = (k.hints or 0) + 1
    local out = T.join(k, a, b)
    out.a, out.b = a, b
    return finish(plugin, m, k, out, now)
end

return T
