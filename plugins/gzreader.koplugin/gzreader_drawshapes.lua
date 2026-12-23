--[[--
What memos' drawing sheet puts in a drawing that the tools here don't make,
and how each is drawn on the page: its highlighter, sticky notes, the text
that belongs to a shape or lies on an arrow, curved lines, arrowheads at
either end, lines or dots on the paper (scene format versions 2 and 3,
@usememos/canvas 26.12.3: `render/draw.ts`, `text/label.ts`,
`geometry/curve.ts`, `render/paper.ts`).

None of it is changed here: the elements stay in the scene as they were
read (gzreader_sketch.lua keeps them), and this only draws them, so the page
on the Kindle and the picture saved with the drawing show what Memos shows.

No UI, so it's tested on its own (`drawshapes_test.lua`). Two parts:
  * where things are, in the scene's own units (a shape's outline, a line's
    path, an arrowhead's barbs, where a label goes and where its lines wrap);
  * painting on the page's layers (`layers`): `screen`, what the Kindle shows
    (in colour on a colour screen, grey on the others); `paper`, the saved
    picture's paper with its colours (24-bit, under the ink); `ink`, the
    saved picture's ink (255 where there is none). gzreader_drawscreen.lua
    owns them and puts the ink on (outlines and text are ink).

What isn't followed: an element turned about its middle (`angle`) is drawn
upright, as every element is here; and a shape over ink drawn earlier covers
it on the page only if it's one of memos' shapes too (the pen's strokes are
drawn after every shape).
]]

local Shapes = {
    --- Space between a shape's outline and its text, on each side (scene units).
    LABEL_PADDING = 8,
    --- A label on a line or arrow wraps at this many times its text size.
    LINE_LABEL_EMS = 12,
    --- The line isn't drawn this close to its label.
    LABEL_GAP = 4,
    --- Space between a sticky note's edge and its text.
    NOTE_PADDING = 16,
    --- Line height, as a multiple of the text size.
    LINE_HEIGHT = 1.25,
    --- A sticky note's shadow: this far right and down, black at `shadow`; a line just inside its edge at `line`
    --- (white at `dark_line` on a dark note).
    NOTE_EDGE = { dx = 2, dy = 3, shadow = 0.16, line = 0.08, dark_line = 0.2 },
    --- An arrowhead's barbs: each max(HEAD_MIN, HEAD_WIDTHS x the line's width) long, HEAD_ANGLE degrees either side.
    HEAD_MIN = 10, HEAD_WIDTHS = 5, HEAD_ANGLE = 25,
    --- A curve is drawn (and measured) in this many straight pieces.
    CURVE_PIECES = 32,
    --- An ellipse's outline in this many.
    ELLIPSE_PIECES = 48,
    --- Paper patterns: the spacing allowed and used when none is given; a dot's radius; a pattern whose lines would
    --- be closer than PAPER_MIN_SHOWN screen pixels is left out; how much of black is mixed into the paper's colour.
    PAPER_MIN = 8, PAPER_MAX = 512, PAPER_SPACING = 32, PAPER_DOT = 1.5, PAPER_MIN_SHOWN = 4,
    PAPER_LINES = 0.15, PAPER_DOTS = 0.30,
    --- How strongly memos' highlighter is drawn, as a share of its stroke's opacity.
    HIGHLIGHT_STRENGTH = 0.5,
    --- On a grey screen its band is at least as dark as this (the highlighter's grey here, gzreader_sketch.lua:
    --- a pale yellow at half strength would be next to white on e-ink).
    HIGHLIGHT_GREY = 0xC8,
}

local floor, ceil, sqrt, abs, max, min = math.floor, math.ceil, math.sqrt, math.abs, math.max, math.min

-- ------------------------------------------------------------------ colours

--- `#rrggbb` as r, g, b; nil for anything else ("transparent", no colour).
function Shapes.rgb(hex)
    if type(hex) ~= "string" then return nil end
    local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

--- A colour's grey, as KOReader's screens make it (0 black … 255 white).
function Shapes.grey(r, g, b) return floor((r * 4898 + g * 9618 + b * 1869) / 16384) end

--- True for a dark paper or fill (memos' measure: 0.2126 R + 0.7152 G + 0.0722 B under 128).
function Shapes.isDark(r, g, b) return 0.2126 * r + 0.7152 * g + 0.0722 * b < 128 end

--- What memos' highlighter multiplies the page by, for each of red, green
--- and blue (0 to 255): its colour at half strength, on top of the stroke's
--- opacity (0 to 100). Ink under it stays as dark: black times anything is black.
function Shapes.highlightFactor(r, g, b, opacity)
    local a = Shapes.HIGHLIGHT_STRENGTH * max(0, min(100, tonumber(opacity) or 100)) / 100
    local function f(c) return floor(255 - a * (255 - c) + 0.5) end
    return f(r), f(g), f(b)
end

-- ------------------------------------------------------------------- shapes

local SHAPE = { rectangle = true, ellipse = true, diamond = true }

--- True for one of memos' shapes that has a fill (a sticky note; a box, an ellipse or a diamond with a colour inside).
function Shapes.filled(el)
    return type(el) == "table" and SHAPE[el.type] == true and Shapes.rgb(el.backgroundColor) ~= nil
end

--- True for a sticky note: a rectangle with the mark (scene format version 3).
function Shapes.isNote(el) return type(el) == "table" and el.type == "rectangle" and type(el.note) == "table" end

--- True for a numbered step marker: an ellipse marked as one (releases 26.12.0 and 26.12.1 placed them).
function Shapes.isStep(el) return type(el) == "table" and el.type == "ellipse" and el.step == true end

--- The element's box, its corners in order: x0, y0, x1, y1 (x0 <= x1, y0 <= y1).
function Shapes.box(el)
    local x, y = tonumber(el.x) or 0, tonumber(el.y) or 0
    local w, h = tonumber(el.width) or 0, tonumber(el.height) or 0
    return min(x, x + w), min(y, y + h), max(x, x + w), max(y, y + h)
end

--- A rectangle's corner radius: `roundness`, never more than half a side.
function Shapes.corner(el)
    if el.type ~= "rectangle" then return 0 end
    local x0, y0, x1, y1 = Shapes.box(el)
    return max(0, min(tonumber(el.roundness) or 0, (x1 - x0) / 2, (y1 - y0) / 2))
end

--- The shape's outline, a closed run of points { x, y } (the first again at the end).
function Shapes.outline(el)
    local x0, y0, x1, y1 = Shapes.box(el)
    local pts = {}
    local function to(x, y) pts[#pts + 1] = { x, y } end
    if el.type == "ellipse" then
        local cx, cy, rx, ry = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
        local n = Shapes.ELLIPSE_PIECES
        for k = 0, n do
            local a = 2 * math.pi * k / n
            to(cx + rx * math.cos(a), cy + ry * math.sin(a))
        end
    elseif el.type == "diamond" then
        local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        to(cx, y0); to(x1, cy); to(cx, y1); to(x0, cy); to(cx, y0)
    else
        local r = Shapes.corner(el)
        if r <= 0 then
            to(x0, y0); to(x1, y0); to(x1, y1); to(x0, y1); to(x0, y0)
        else
            -- (each corner a quarter circle in a few pieces, clockwise from the top left's end)
            local function arc(cx, cy, from)
                for k = 0, 6 do
                    local a = from + (math.pi / 2) * k / 6
                    to(cx + r * math.cos(a), cy + r * math.sin(a))
                end
            end
            arc(x1 - r, y0 + r, -math.pi / 2)
            arc(x1 - r, y1 - r, 0)
            arc(x0 + r, y1 - r, math.pi / 2)
            arc(x0 + r, y0 + r, math.pi)
            to(pts[1][1], pts[1][2])
        end
    end
    return pts
end

--- The rows of pixels inside a shape of `kind` whose box is (x0, y0)-(x1, y1)
--- in pixels (`corner`: a rectangle's corner radius): `each(y, xa, xb)` for
--- each row, the pixels xa to xb whose middles are inside. `clip`
--- ({ x0, y0, x1, y1 }, x1 and y1 just past it): only what's in it.
function Shapes.rows(kind, x0, y0, x1, y1, corner, clip, each)
    if x1 < x0 then x0, x1 = x1, x0 end
    if y1 < y0 then y0, y1 = y1, y0 end
    local cx, cy, rx, ry = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    if rx <= 0 or ry <= 0 then return end
    local ya, yb = ceil(y0 - 0.5), floor(y1 - 0.5)
    if clip then ya, yb = max(ya, clip.y0), min(yb, clip.y1 - 1) end
    for y = ya, yb do
        local my = y + 0.5
        local a, b
        if kind == "ellipse" then
            local t = (my - cy) / ry
            local half = rx * sqrt(max(0, 1 - t * t))
            a, b = cx - half, cx + half
        elseif kind == "diamond" then
            local half = rx * max(0, 1 - abs(my - cy) / ry)
            a, b = cx - half, cx + half
        else
            local inset = 0
            if corner and corner > 0 then
                local d = corner - min(my - y0, y1 - my)
                if d > 0 then inset = corner - sqrt(max(0, corner * corner - d * d)) end
            end
            a, b = x0 + inset, x1 - inset
        end
        local xa, xb = ceil(a - 0.5), floor(b - 0.5)
        if clip then xa, xb = max(xa, clip.x0), min(xb, clip.x1 - 1) end
        if xb >= xa then each(y, xa, xb) end
    end
end

-- ----------------------------------------------------------- lines and arrows

--- True when a line's or an arrow's path is one curve through its three points.
function Shapes.isCurved(el)
    return type(el) == "table" and el.curved == true and type(el.points) == "table" and #el.points == 3
end

local function point(el, k)
    local p = el.points[k]
    return (tonumber(el.x) or 0) + (tonumber(type(p) == "table" and p[1]) or 0),
        (tonumber(el.y) or 0) + (tonumber(type(p) == "table" and p[2]) or 0)
end

--- The control point of the curve from (ax, ay) to (bx, by) that passes through (mx, my) halfway.
function Shapes.control(ax, ay, mx, my, bx, by) return 2 * mx - (ax + bx) / 2, 2 * my - (ay + by) / 2 end

--- The path a line or an arrow is drawn along, as points { x, y }: its own
--- points for straight pieces, the curve in CURVE_PIECES otherwise.
function Shapes.path(el)
    local out = {}
    if type(el.points) ~= "table" then return out end
    if Shapes.isCurved(el) then
        local ax, ay = point(el, 1)
        local mx, my = point(el, 2)
        local bx, by = point(el, 3)
        local cx, cy = Shapes.control(ax, ay, mx, my, bx, by)
        local n = Shapes.CURVE_PIECES
        for i = 0, n do
            local t = i / n
            local u = 1 - t
            out[i + 1] = { u * u * ax + 2 * u * t * cx + t * t * bx, u * u * ay + 2 * u * t * cy + t * t * by }
        end
        return out
    end
    for k = 1, #el.points do
        local x, y = point(el, k)
        out[k] = { x, y }
    end
    return out
end

--- The point halfway along `path`, measured along it.
function Shapes.middle(path)
    local total = 0
    for i = 2, #path do total = total + sqrt((path[i][1] - path[i - 1][1]) ^ 2 + (path[i][2] - path[i - 1][2]) ^ 2) end
    local left = total / 2
    for i = 2, #path do
        local a, b = path[i - 1], path[i]
        local len = sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
        if len >= left and len > 0 then return a[1] + (b[1] - a[1]) * left / len, a[2] + (b[2] - a[2]) * left / len end
        left = left - len
    end
    if path[1] then return path[1][1], path[1][2] end
    return 0, 0
end

--- The two barbs of an arrowhead at (x, y) pointing along (dx, dy), for a
--- line `width` wide: ax, ay, bx, by, their far ends.
function Shapes.barbs(x, y, dx, dy, width)
    local len = sqrt(dx * dx + dy * dy)
    if len == 0 then len = 1 end
    local ux, uy = dx / len, dy / len
    local l = max(Shapes.HEAD_MIN, (tonumber(width) or 2) * Shapes.HEAD_WIDTHS)
    local a = Shapes.HEAD_ANGLE * math.pi / 180
    local cos, sin = math.cos(a), math.sin(a)
    return x - l * (ux * cos - uy * sin), y - l * (uy * cos + ux * sin),
        x - l * (ux * cos + uy * sin), y - l * (uy * cos - ux * sin)
end

--- A line's or an arrow's heads: { { x, y, ax, ay, bx, by } } (the tip and
--- the barbs' far ends) for each end marked "arrow", on lines as on arrows.
--- An end without the mark has none, an arrow's too. A head points along the
--- path where it ends: along the curve, for a curved one.
function Shapes.heads(el)
    local out = {}
    local n = type(el.points) == "table" and #el.points or 0
    if n < 2 then return out end
    local curved = Shapes.isCurved(el)
    local function head(tip, other, before)
        local tx, ty = point(el, tip)
        local fx, fy = point(el, before)
        if curved then
            -- (where the curve comes from as it ends: its control point; the other end when that's the tip itself)
            local ax, ay = point(el, 1)
            local mx, my = point(el, 2)
            local bx, by = point(el, 3)
            fx, fy = Shapes.control(ax, ay, mx, my, bx, by)
            if sqrt((fx - tx) ^ 2 + (fy - ty) ^ 2) <= 1e-6 then fx, fy = point(el, other) end
        end
        local ax, ay, bx, by = Shapes.barbs(tx, ty, tx - fx, ty - fy, el.strokeWidth)
        out[#out + 1] = { tx, ty, ax, ay, bx, by }
    end
    if el.endArrowhead == "arrow" then head(n, 1, n - 1) end
    if el.startArrowhead == "arrow" then head(1, n, 2) end
    return out
end

--- The parts of the line from (ax, ay) to (bx, by) that aren't inside
--- rectangle `r` ({ x0, y0, x1, y1 }; none: all of it): { { x1, y1, x2, y2 } }.
--- A line isn't drawn through its own label.
function Shapes.outside(ax, ay, bx, by, r)
    if not r then return { { ax, ay, bx, by } } end
    local dx, dy = bx - ax, by - ay
    -- (the stretch of it inside, as shares of its length: Liang and Barsky's way)
    local t0, t1 = 0, 1
    local function edge(p, q)
        if p == 0 then return q >= 0 end
        local t = q / p
        if p < 0 then
            if t > t1 then return false end
            if t > t0 then t0 = t end
        else
            if t < t0 then return false end
            if t < t1 then t1 = t end
        end
        return true
    end
    if not (edge(-dx, ax - r.x0) and edge(dx, r.x1 - ax) and edge(-dy, ay - r.y0) and edge(dy, r.y1 - ay)) or t0 >= t1 then
        return { { ax, ay, bx, by } }
    end
    local out = {}
    if t0 > 0 then out[#out + 1] = { ax, ay, ax + dx * t0, ay + dy * t0 } end
    if t1 < 1 then out[#out + 1] = { ax + dx * t1, ay + dy * t1, bx, by } end
    return out
end

-- ------------------------------------------------------------------- labels

--- The element's label when it has one to draw: a table with words in it
--- (a label left empty or blank is no label; a null one read by a library
--- that keeps a placeholder for it isn't a table).
function Shapes.label(el)
    local l = type(el) == "table" and el.label
    if type(l) ~= "table" or type(l.text) ~= "string" or not l.text:match("%S") then return nil end
    return l
end

--- A label's text size (scene units).
function Shapes.fontSize(label) return max(1, tonumber(label.fontSize) or 20) end

--- Where the lines of a shape's label wrap (scene units), or nil for a step
--- marker's number, which never wraps. `lines(width)`: how many lines the
--- label's text takes at that width.
---
--- A sticky note's text has the note's width less its padding. A rectangle
--- offers its width. An ellipse or a diamond offers more width to fewer
--- lines: for n lines, the widest box of that height that fits inside the
--- outline; the label takes the smallest n whose box holds it in n lines.
--- A shape too small for its label: the box inscribed in it, never narrower
--- than a letter.
function Shapes.labelWrap(el, label, lines)
    if Shapes.isStep(el) then return nil end
    local x0, y0, x1, y1 = Shapes.box(el)
    local w, h = x1 - x0, y1 - y0
    if Shapes.isNote(el) then return max(1, w - 2 * Shapes.NOTE_PADDING) end
    local size, pad = Shapes.fontSize(label), Shapes.LABEL_PADDING
    local lh = size * Shapes.LINE_HEIGHT
    local share = el.type == "ellipse" and math.sqrt(0.5) or el.type == "diamond" and 0.5 or 1
    local fallback = max(size, w * share - 2 * pad)
    if el.type == "rectangle" then
        local fit = w - 2 * pad
        if fit >= size and lines(fit) * lh + 2 * pad <= h + 1e-6 then return fit end
        return fallback
    end
    for n = 1, 200 do
        local s = (n * lh + 2 * pad) / h
        if s >= 1 or s ~= s then return fallback end -- (no room for n lines; or a shape with no height)
        local fit = w * (el.type == "ellipse" and sqrt(1 - s * s) or (1 - s)) - 2 * pad
        if fit < size then return fallback end
        if lines(fit) <= n then return fit end
    end
    return fallback
end

--- Where a shape's label goes: the top left corner (scene units) of the box
--- its lines are set in, `wrap` wide (the label's own alignment places them in
--- it) and `height` high: in the middle of the shape, or for a sticky note at
--- its top left, inside its padding.
function Shapes.labelAt(el, wrap, height)
    local x0, y0, x1, y1 = Shapes.box(el)
    if Shapes.isNote(el) then return x0 + Shapes.NOTE_PADDING, y0 + Shapes.NOTE_PADDING end
    return x0 + ((x1 - x0) - wrap) / 2, y0 + ((y1 - y0) - height) / 2
end

--- Where the lines of a label on a line or an arrow wrap, from how wide its
--- text is unwrapped (`natural`): as wide as that, up to LINE_LABEL_EMS text sizes.
function Shapes.lineLabelWrap(label, natural)
    return min(natural, Shapes.fontSize(label) * Shapes.LINE_LABEL_EMS)
end

--- A label on a line or an arrow, `width` by `height`: its top left corner
--- (in the middle of the path's length, upright) and the box the line is left
--- out of ({ x0, y0, x1, y1 }: the text and LABEL_GAP around it).
function Shapes.lineLabelAt(path, width, height)
    local mx, my = Shapes.middle(path)
    local x, y = mx - width / 2, my - height / 2
    local g = Shapes.LABEL_GAP
    return x, y, { x0 = x - g, y0 = y - g, x1 = x + width + g, y1 = y + height + g }
end

--- How far (scene units) what's drawn of element `el` can reach outside its
--- box: an arrowhead's barbs, a label wider than a short line, a note's shadow.
function Shapes.reach(el)
    local r = (tonumber(el.strokeWidth) or 0) / 2
    if Shapes.isNote(el) then r = max(r, Shapes.NOTE_EDGE.dy) end
    if el.type == "line" or el.type == "arrow" then
        if el.endArrowhead == "arrow" or el.startArrowhead == "arrow" then
            r = max(r, Shapes.HEAD_MIN, (tonumber(el.strokeWidth) or 2) * Shapes.HEAD_WIDTHS)
        end
        local label = Shapes.label(el)
        if label then r = max(r, Shapes.fontSize(label) * Shapes.LINE_LABEL_EMS / 2 + Shapes.LABEL_GAP) end
    end
    return r
end

-- -------------------------------------------------------------------- paper

--- The drawing's paper pattern from its `appState`: { pattern = "ruled" |
--- "grid" | "dots", spacing (scene units), r, g, b (its colour) }, or nil
--- when it has none or names one not known here (which draws nothing).
--- The colour is the paper's with black mixed in (more for dots). The page
--- here is always light: a dark paper's pattern is made for the paper here.
function Shapes.paper(app, default_paper)
    if type(app) ~= "table" then return nil end
    local pattern = app.paperPattern
    if pattern ~= "ruled" and pattern ~= "grid" and pattern ~= "dots" then return nil end
    local spacing = tonumber(app.paperSpacing)
    if type(app.paperSpacing) ~= "number" or spacing ~= spacing or abs(spacing) == math.huge then
        spacing = Shapes.PAPER_SPACING
    end
    spacing = max(Shapes.PAPER_MIN, min(Shapes.PAPER_MAX, spacing))
    local r, g, b = Shapes.rgb(app.viewBackgroundColor)
    if not r or Shapes.isDark(r, g, b) then r, g, b = Shapes.rgb(default_paper or "#ffffff") end
    local share = pattern == "dots" and Shapes.PAPER_DOTS or Shapes.PAPER_LINES
    local function mix(c) return floor(c * (1 - share) + 0.5) end
    return { pattern = pattern, spacing = spacing, r = mix(r), g = mix(g), b = mix(b) }
end

--- Whether the pattern shows on a page drawn at `per_unit` screen pixels a
--- scene unit: one whose lines or dots would be closer than PAPER_MIN_SHOWN
--- pixels is left out (the page zoomed far out), as Memos leaves it out.
function Shapes.paperShown(paper, per_unit)
    return type(paper) == "table" and paper.spacing * per_unit >= Shapes.PAPER_MIN_SHOWN
end

--- The pattern's marks on a page seen through `view` ({ per_unit, ox, oy }:
--- screen pixels a scene unit, and the scene point at the page's top left)
--- in pixels (x0, y0)-(x1, y1) (x1, y1 just past them): lines one unit wide
--- (a pixel at least) or dots, at whole multiples of the spacing in the
--- scene's own coordinates, so a line stays under the same writing at any
--- zoom. `rect(x, y, w, h)` for each line or part of a dot. Returns false
--- when the pattern is too fine to show at this size (nothing drawn).
function Shapes.paperMarks(paper, view, x0, y0, x1, y1, rect)
    local k, s = view.per_unit, paper.spacing
    if not Shapes.paperShown(paper, k) or x1 <= x0 or y1 <= y0 then return false end
    local function clipped(x, y, w, h)
        local ax, ay, bx, by = max(x, x0), max(y, y0), min(x + w, x1), min(y + h, y1)
        if bx > ax and by > ay then rect(ax, ay, bx - ax, by - ay) end
    end
    -- (the crossings whose marks can reach into the part: a little over, then clipped to it)
    local reach = paper.pattern == "dots" and (Shapes.PAPER_DOT + 1) or 1
    local function first(px, o) return ceil(((px / k + o) - reach) / s - 1e-9) end
    local function last(px, o) return floor(((px / k + o) + reach) / s + 1e-9) end
    local i0, i1, j0, j1 = first(x0, view.ox), last(x1, view.ox), first(y0, view.oy), last(y1, view.oy)
    if paper.pattern == "dots" then
        local r = max(0.75, Shapes.PAPER_DOT * k)
        for j = j0, j1 do
            local cy = (j * s - view.oy) * k
            for i = i0, i1 do
                local cx = (i * s - view.ox) * k
                if r < 1.5 then
                    -- (a dot of a pixel or two is a square to the eye)
                    local d = max(1, floor(2 * r + 0.5))
                    clipped(floor(cx - r + 0.5), floor(cy - r + 0.5), d, d)
                else
                    -- (the pixels whose middles are in the disc)
                    for y = ceil(cy - r - 0.5), floor(cy + r - 0.5) do
                        local dy = y + 0.5 - cy
                        local half = sqrt(max(0, r * r - dy * dy))
                        local xa, xb = ceil(cx - half - 0.5), floor(cx + half - 0.5)
                        if xb >= xa then clipped(xa, y, xb - xa + 1, 1) end
                    end
                end
            end
        end
        return true
    end
    local t = max(1, floor(k + 0.5))
    for j = j0, j1 do clipped(x0, floor((j * s - view.oy) * k - t / 2 + 0.5), x1 - x0, t) end
    if paper.pattern == "grid" then
        for i = i0, i1 do clipped(floor((i * s - view.ox) * k - t / 2 + 0.5), y0, t, y1 - y0) end
    end
    return true
end

-- ----------------------------------------------------------------- painting

local BB -- (KOReader's Blitbuffer, when something is painted)
local function bb() BB = BB or require("ffi/blitbuffer"); return BB end

--- A colour laid on rows (x, y, w, h) of the page's layers: on the screen
--- (grey on a grey one) and on the saved picture's paper. `alpha` (0 to 1;
--- 1 when not given): how much of it, over what's there. An opaque one hides
--- the ink already under it in the saved picture too, as on the screen.
function Shapes.paint(layers, x, y, w, h, r, g, b, alpha)
    if w <= 0 or h <= 0 then return end
    local B = bb()
    if alpha and alpha < 1 then
        if alpha <= 0 then return end
        local c = B.ColorRGB32(r, g, b, floor(alpha * 255 + 0.5))
        if layers.screen then layers.screen:blendRectRGB32(x, y, w, h, c) end
        if layers.paper then layers.paper:blendRectRGB32(x, y, w, h, c) end
        return
    end
    local c = B.ColorRGB32(r, g, b, 0xFF)
    if layers.screen then layers.screen:paintRectRGB32(x, y, w, h, c) end
    if layers.paper then layers.paper:paintRectRGB32(x, y, w, h, c) end
    if layers.ink then layers.ink:paintRect(x, y, w, h, B.COLOR_WHITE) end
end

--- A shape's fill: `kind` in box (x0, y0)-(x1, y1) (pixels), `corner` its
--- corner radius, in colour r, g, b at `alpha`. Only inside `clip`
--- ({ x0, y0, x1, y1 }, at least the page).
function Shapes.fill(layers, kind, x0, y0, x1, y1, corner, r, g, b, alpha, clip)
    Shapes.rows(kind, x0, y0, x1, y1, corner, clip, function(y, xa, xb)
        Shapes.paint(layers, xa, y, xb - xa + 1, 1, r, g, b, alpha)
    end)
end

--- A sticky note's edge, so it reads as a sheet on the paper: its shadow
--- (the note moved right and down, where the note itself doesn't cover it)
--- before its fill (`after` false), and a faint line just inside its outline
--- after it (`after` true). (x0, y0)-(x1, y1): the note in pixels; `unit`:
--- pixels a scene unit; `dark`: a dark note (its line is light); `strength`
--- (0 to 1; 1 when not given): the note's own opacity, which its edge shares.
function Shapes.noteEdge(layers, x0, y0, x1, y1, unit, dark, clip, after, strength)
    local E = Shapes.NOTE_EDGE
    strength = strength or 1
    local function part(x, y, w, h, alpha, white)
        local ax, ay, bx, by = max(x, clip.x0), max(y, clip.y0), min(x + w, clip.x1), min(y + h, clip.y1)
        if bx <= ax or by <= ay then return end
        local c = white and 255 or 0
        local only = { screen = layers.screen, paper = layers.paper } -- (never the ink: it's a shade, not a cover)
        Shapes.paint(only, ax, ay, bx - ax, by - ay, c, c, c, alpha * strength)
    end
    x0, y0, x1, y1 = floor(x0 + 0.5), floor(y0 + 0.5), floor(x1 + 0.5), floor(y1 + 0.5)
    if not after then
        local dx, dy = max(1, floor(E.dx * unit + 0.5)), max(1, floor(E.dy * unit + 0.5))
        part(x1, y0 + dy, dx, y1 - y0, E.shadow)       -- to its right
        part(x0 + dx, y1, x1 - x0 - dx, dy, E.shadow)  -- and below
        return
    end
    local t = max(1, floor(unit + 0.5))
    local alpha = dark and E.dark_line or E.line
    part(x0, y0, x1 - x0, t, alpha, dark)
    part(x0, y1 - t, x1 - x0, t, alpha, dark)
    part(x0, y0 + t, t, y1 - y0 - 2 * t, alpha, dark)
    part(x1 - t, y0 + t, t, y1 - y0 - 2 * t, alpha, dark)
end

--- The pattern of the paper on the layers (Shapes.paperMarks). Returns whether it's shown at this size.
function Shapes.paintPaper(layers, paper, view, x0, y0, x1, y1)
    local only = { screen = layers.screen, paper = layers.paper } -- (under everything: nothing of the ink is touched)
    return Shapes.paperMarks(paper, view, x0, y0, x1, y1, function(x, y, w, h)
        Shapes.paint(only, x, y, w, h, paper.r, paper.g, paper.b)
    end)
end

--- The letters of `src` (a picture of black text on white, as KOReader's
--- text widgets make one) as a mask: 8 bits a pixel, 0 where there's no ink
--- to 255 where it's solid. The caller frees it.
function Shapes.lettersMask(src)
    local B = bb()
    local w, h = src:getWidth(), src:getHeight()
    local mask = B.new(w, h, B.TYPE_BB8)
    mask:blitFrom(src, 0, 0, 0, 0, w, h)
    local p, n = require("ffi").cast("uint8_t *", mask.data), tonumber(mask.stride) * h
    for i = 0, n - 1 do p[i] = 255 - p[i] end
    return mask, w, h
end

--- Letters on the layers: `mask` (an 8-bit picture of them, 0 where there
--- are none to 255 where the ink is solid), w by h, with its corner at
--- (x, y). They're ink. On the screen they're black, or `shown` ({ r, g, b })
--- when given: their colour where the screen shows colour, or white for
--- light letters on a dark fill. In the saved picture they're ink in their
--- own colour `ink` ({ r, g, b }) when it has ink colours (`layers.tint`):
--- every pixel a letter touches takes the colour whole, so a letter's soft
--- edge is the colour thinned, not the colour mixed with another ink's.
function Shapes.inkMask(layers, mask, x, y, w, h, ink, shown)
    local B = bb()
    if layers.screen then
        if shown then
            layers.screen:colorblitFromRGB32(mask, x, y, 0, 0, w, h, B.ColorRGB32(shown[1], shown[2], shown[3], 0xFF))
        else
            layers.screen:colorblitFrom(mask, x, y, 0, 0, w, h, B.COLOR_BLACK)
        end
    end
    if layers.ink then layers.ink:colorblitFrom(mask, x, y, 0, 0, w, h, B.COLOR_BLACK) end
    if layers.tint and ink then
        local solid = B.new(w, h, B.TYPE_BB8)
        solid:blitFrom(mask, 0, 0, 0, 0, w, h)
        local ffi = require("ffi")
        local p, n = ffi.cast("uint8_t *", solid.data), tonumber(solid.stride) * h
        for i = 0, n - 1 do if p[i] ~= 0 then p[i] = 255 end end
        layers.tint:colorblitFromRGB32(solid, x, y, 0, 0, w, h, B.ColorRGB32(ink[1], ink[2], ink[3], 0xFF))
        solid:free()
    end
end

-- --------------------------------------------------- memos' own strokes
--
-- Its highlighter, and the strokes it stores as drawn (what its part eraser
-- leaves of a stroke: the finished line, with how wide it is at each point).
-- Both are painted whole, from where they lie on the page (a band), not bit
-- by bit as the ink of the tools here is: a highlight must be laid on once
-- however it crosses itself, and a stroke stored as drawn ends straight
-- across where it was cut, which round pen marks can't make.

--- Where such a stroke lies on the page: a band along `points`
--- ({ { x, y, share }, … }, page pixels; `share`: how much of the full width
--- it has there, 0 to 1, all of it when not given), `half` pixels to each
--- side at full width. `flat`: stored as drawn, so it ends straight across at
--- its first and last point; otherwise its ends are round. Only what's inside
--- `clip` ({ x0, y0, x1, y1 }, x1 and y1 just past it).
--- Returns { x0, y0, w, h, mask (a byte a pixel, 1 inside), lo, hi (each
--- row's first and last pixel inside), n (how many are) }, or nil when none of it is there.
function Shapes.band(points, half, flat, clip)
    local n = #points
    if n == 0 then return nil end
    local function radius(p) return max(0.5, half * max(0, min(1, tonumber(p[3]) or 1))) end
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _i, p in ipairs(points) do
        x0, y0, x1, y1 = min(x0, p[1]), min(y0, p[2]), max(x1, p[1]), max(y1, p[2])
    end
    local reach = max(half, 1) + 1
    x0, y0 = max(clip.x0, floor(x0 - reach)), max(clip.y0, floor(y0 - reach))
    x1, y1 = min(clip.x1, ceil(x1 + reach) + 1), min(clip.y1, ceil(y1 + reach) + 1)
    local w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0 then return nil end
    local ffi = require("ffi")
    local band = { x0 = x0, y0 = y0, w = w, h = h, mask = ffi.new("uint8_t[?]", w * h), lo = {}, hi = {}, n = 0 }
    local mask, lo, hi = band.mask, band.lo, band.hi
    -- (pixels xa to xb of row y, in the band's own coordinates)
    local function mark(y, xa, xb)
        if y < 0 or y >= h then return end
        if xa < 0 then xa = 0 end
        if xb > w - 1 then xb = w - 1 end
        if xb < xa then return end
        ffi.fill(mask + y * w + xa, xb - xa + 1, 1)
        if not lo[y] or xa < lo[y] then lo[y] = xa end
        if not hi[y] or xb > hi[y] then hi[y] = xb end
    end
    -- (a pixel is inside when its middle is)
    local function disc(cx, cy, r)
        for y = max(0, ceil(cy - r - 0.5)), min(h - 1, floor(cy + r - 0.5)) do
            local d = y + 0.5 - cy
            local across = sqrt(max(0, r * r - d * d))
            mark(y, ceil(cx - across - 0.5), floor(cx + across - 0.5))
        end
    end
    local function quad(q)
        local ya, yb = math.huge, -math.huge
        for i = 1, 4 do ya, yb = min(ya, q[i][2]), max(yb, q[i][2]) end
        for y = max(0, ceil(ya - 0.5)), min(h - 1, floor(yb - 0.5)) do
            local my = y + 0.5
            local xa, xb = math.huge, -math.huge
            for i = 1, 4 do
                local a, b = q[i], q[i % 4 + 1]
                if (a[2] <= my and b[2] > my) or (b[2] <= my and a[2] > my) then
                    local x = a[1] + (b[1] - a[1]) * (my - a[2]) / (b[2] - a[2])
                    if x < xa then xa = x end
                    if x > xb then xb = x end
                end
            end
            if xb >= xa then mark(y, ceil(xa - 0.5), floor(xb - 0.5)) end
        end
    end
    -- (the points without repeats: a piece of no length has no direction)
    local pts = {}
    for _i, p in ipairs(points) do
        local q = pts[#pts]
        if not q or q[1] ~= p[1] or q[2] ~= p[2] then pts[#pts + 1] = p end
    end
    n = #pts
    if n == 1 then
        -- (a dot: as Memos draws one, never smaller than a third of the full width)
        disc(pts[1][1] - x0, pts[1][2] - y0, max(radius(pts[1]), flat and 0.6 * half or 0))
    end
    local dirs = {}
    for j = 1, n - 1 do
        local dx, dy = pts[j + 1][1] - pts[j][1], pts[j + 1][2] - pts[j][2]
        local len = sqrt(dx * dx + dy * dy)
        dirs[j] = { dx / len, dy / len }
    end
    -- (a turn sharper than a right angle at point j: its two pieces don't share an edge there)
    local function sharp(j)
        return j > 1 and j < n and dirs[j - 1][1] * dirs[j][1] + dirs[j - 1][2] * dirs[j][2] < 0
    end
    -- Which way is across the stroke at point j, for its piece `piece`. Stored as drawn: across the
    -- line as it runs through the point (the mean of the pieces before and after it), so the pieces
    -- share an edge and the first and the last end straight across, as Memos outlines one.
    -- Otherwise across the piece itself, with a round join (below).
    local function across(j, piece)
        local d = dirs[piece]
        if flat and j > 1 and j < n and not sharp(j) then
            local sx, sy = dirs[j - 1][1] + dirs[j][1], dirs[j - 1][2] + dirs[j][2]
            local len = sqrt(sx * sx + sy * sy)
            if len > 1e-6 then d = { sx / len, sy / len } end
        end
        return -d[2], d[1]
    end
    for j = 1, n - 1 do
        local a, b = pts[j], pts[j + 1]
        local ra, rb = radius(a), radius(b)
        local ax, ay, bx, by = a[1] - x0, a[2] - y0, b[1] - x0, b[2] - y0
        local r = max(ra, rb)
        -- (a piece of the stroke off the part being painted costs nothing: zoomed in, most of a long one)
        if not (max(ax, bx) + r < 0 or min(ax, bx) - r > w or max(ay, by) + r < 0 or min(ay, by) - r > h) then
            local nax, nay = across(j, j)
            local nbx, nby = across(j + 1, j)
            quad({ { ax + nax * ra, ay + nay * ra }, { bx + nbx * rb, by + nby * rb }, { bx - nbx * rb, by - nby * rb }, { ax - nax * ra, ay - nay * ra } })
            if not flat or sharp(j) then disc(ax, ay, ra) end
            if j == n - 1 and not flat then disc(bx, by, rb) end
        end
    end
    for y = 0, h - 1 do
        local xa, xb = lo[y], hi[y]
        if xa then
            local row = mask + y * w
            for x = xa, xb do band.n = band.n + row[x] end
        end
    end
    if band.n == 0 then return nil end
    return band
end

--- Each run of a band's pixels in a row: `each(x, y, length)`, page pixels.
function Shapes.runs(band, each)
    local w, mask = band.w, band.mask
    for y = 0, band.h - 1 do
        local xa, xb = band.lo[y], band.hi[y]
        if xa then
            local row = mask + y * w
            local x = xa
            while x <= xb do
                if row[x] == 1 then
                    local from = x
                    while x <= xb and row[x] == 1 do x = x + 1 end
                    each(band.x0 + from, band.y0 + y, x - from)
                else
                    x = x + 1
                end
            end
        end
    end
end

--- A stroke of memos' highlighter (its band) on the layers. Everything under
--- it is multiplied by the factor (fr, fg, fb: Shapes.highlightFactor), on
--- the screen and in the saved picture's paper: once wherever the band lies,
--- however often the stroke passes there, so one that crosses itself is no
--- stronger at the crossing (two strokes over each other are). On a grey
--- screen (`grey`): by the factor's grey, at least as dark as HIGHLIGHT_GREY.
function Shapes.highlight(layers, band, fr, fg, fb, grey)
    local B = bb()
    local true_c = B.ColorRGB24(fr, fg, fb)
    local shown = true_c
    if grey then
        local g = min(Shapes.grey(fr, fg, fb), Shapes.HIGHLIGHT_GREY)
        shown = B.ColorRGB24(g, g, g)
    end
    Shapes.runs(band, function(x, y, len)
        if layers.screen then layers.screen:multiplyRectRGB(x, y, len, 1, shown) end
        if layers.paper then layers.paper:multiplyRectRGB(x, y, len, 1, true_c) end
    end)
end

--- A stroke memos stored as drawn (its band) on the layers, as ink: black on
--- the screen, or its own colour (r, g, b) where the screen shows colour
--- (`layers.colour`); ink in the saved picture, in that colour when the
--- picture has ink colours (`layers.tint`).
function Shapes.inkBand(layers, band, r, g, b)
    local B = bb()
    local colour = r and B.ColorRGB32(r, g, b, 0xFF)
    Shapes.runs(band, function(x, y, len)
        if layers.screen then
            if colour and layers.colour then layers.screen:paintRectRGB32(x, y, len, 1, colour)
            else layers.screen:paintRect(x, y, len, 1, B.COLOR_BLACK) end
        end
        if layers.ink then layers.ink:paintRect(x, y, len, 1, B.COLOR_BLACK) end
        if layers.tint and colour then layers.tint:paintRectRGB32(x, y, len, 1, colour) end
    end)
end

return Shapes
