-- Cut editable ink against the rounded path swept between two eraser samples.
-- A sparse line can be crossed without either endpoint touching the eraser.
local Part = {}
local min, max, sqrt = math.min, math.max, math.sqrt

-- Interval of the ink segment in a disc, in units of the segment's length.
local function disc(x, y, dx, dy, len2, r)
    local dot = x * dx + y * dy
    local cross = x * dy - y * dx
    local det = r * r * len2 - cross * cross
    if det <= 0 then return 1, 0 end
    local root = sqrt(det)
    local lo, hi = max(0, (-dot - root) / len2), min(1, (-dot + root) / len2)
    if lo >= hi then return 1, 0 end
    return lo, hi
end

local function slab(x, d, low, high)
    if d > 0 then return (low - x) / d, (high - x) / d end
    if d < 0 then return (high - x) / d, (low - x) / d end
    if x >= low and x <= high then return 0, 1 end
    return 1, 0
end

-- Two end discs and a strip between them form a convex shape, so the
-- union of their intersections with a straight line is a single interval.
local function inside(a, b, path, r)
    local x, y = a[1] - path.x, a[2] - path.y
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local len2 = dx * dx + dy * dy
    local u, v = path.u, path.v
    if len2 == 0 then
        local along = max(0, min(path.len, x * u + y * v))
        if (x - u * along)^2 + (y - v * along)^2 < r * r then return 0, 1 end
        return 1, 0
    end
    local lo, hi = disc(x, y, dx, dy, len2, r)
    if path.len > 0 then
        local p, q = disc(x - path.dx, y - path.dy, dx, dy, len2, r)
        if p < q then lo, hi = min(lo, p), max(hi, q) end
        local s, t = slab(x * u + y * v, dx * u + dy * v, 0, path.len)
        local l, h = slab(x * v - y * u, dx * v - dy * u, -r, r)
        p, q = max(0, s, l), min(1, t, h)
        if p < q then lo, hi = min(lo, p), max(hi, q) end
    end
    return lo, hi
end

local function mix(a, b, t)
    if a and b then return a + (b - a) * t end
    return a or b
end

local function point(a, b, t)
    return { mix(a[1], b[1], t), mix(a[2], b[2], t), mix(a[3], b[3], t), mix(a[4], b[4], t), mix(a[5], b[5], t) }
end

-- Copy surviving points only after the first hit. The old stroke must
-- keep its own point tables because zoom transforms even hidden strokes.
local function cut(sk, st, path, reach)
    local pts, base = st.points, sk:radius(st.width)
    local pieces, run, start = {}, nil, 1
    local function finish(last, endpoint)
        if start > last and not run then return end
        local points = run or {}
        for i = start, last do
            local p = pts[i]
            points[#points + 1] = { p[1], p[2], p[3], p[4], p[5] }
        end
        if endpoint then points[#points + 1] = endpoint end
        pieces[#pieces + 1] = { points = points, width = st.width, color = st.color, kind = st.kind, tooth = st.tooth,
            ask = st.ask, hw = st.hw, source = st.source or st.el }
        run = nil
    end
    for i = min(2, #pts), #pts do
        local a, b = pts[max(1, i - 1)], pts[i]
        local radius = sk.toolRadius(st.kind, base, mix(a[3], b[3], 0.5), mix(a[4], b[4], 0.5))
        local lo, hi = inside(a, b, path, reach + radius)
        if hi - lo > 1e-7 then
            if lo > 1e-7 then finish(i - 1, point(a, b, lo)) else finish(i - 2) end
            start = i + 1
            if hi < 1 - 1e-7 then run, start = { point(a, b, hi) }, i end
        end
    end
    if start == 1 then return nil end
    finish(#pts)
    return pieces
end

function Part.erase(sk, contact, from, x, y, out)
    local dx, dy = x - from[1], y - from[2]
    local len = sqrt(dx * dx + dy * dy)
    local path = { x = from[1], y = from[2], dx = dx, dy = dy, len = len,
        u = len > 0 and dx / len or 0, v = len > 0 and dy / len or 0 }
    local reach = sk:radius(sk.eraser_width or 4)
    local x0, y0, x1, y1 = min(path.x, x), min(path.y, y), max(path.x, x), max(path.y, y)
    local changed
    for i = #sk.strokes, 1, -1 do
        local st = sk.strokes[i]
        local h = not st.gone and sk.hitIndex(st)
        if h then
            local radius = sk.toolRadius(st.kind, sk:radius(st.width), 1, 1)
            local r = reach + radius
            if h.x0 <= x1 + r and h.x1 >= x0 - r and h.y0 <= y1 + r and h.y1 >= y0 - r then
                local parts = cut(sk, st, path, reach)
                if parts then
                    changed = max(changed or 0, reach + 2 * radius + 2)
                    local at = i
                    if contact.parts[st] then
                        -- Recutting a piece during this gesture does not add an undo step.
                        contact.parts[st] = nil
                        table.remove(sk.strokes, i)
                    else
                        contact.erased[#contact.erased + 1] = st
                        st.gone = true
                        at = i + 1
                    end
                    for j = #parts, 1, -1 do
                        table.insert(sk.strokes, at, parts[j])
                        contact.parts[parts[j]] = true
                    end
                    out.erased = (out.erased or 0) + 1
                end
            end
        end
    end
    if changed then
        if sk.selection then sk.selection = nil; out.sel_changed = true end
        out.redraw = true
        local area = out.area or { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
        area.x0, area.y0 = min(area.x0, math.floor(x0 - changed)), min(area.y0, math.floor(y0 - changed))
        area.x1, area.y1 = max(area.x1, math.ceil(x1 + changed)), max(area.y1, math.ceil(y1 + changed))
        out.area = area
    end
end

return Part
