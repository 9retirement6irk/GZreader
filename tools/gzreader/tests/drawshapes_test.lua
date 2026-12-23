-- What Memos' own sheet puts in a drawing (scene format versions 2 and 3),
-- drawn on the Kindle: gzreader_drawshapes.lua, and the drawing screen's
-- painting of it (gzreader_drawscreen.lua), on KOReader's real Blitbuffer.
--   luajit drawshapes_test.lua <gzreader.koplugin> <tests lib> <koreader base>
-- media/memos-v3.canvas.png and media/memos-v2.canvas.png were made with
-- Memos' engine itself (memos_engine.py samples).
local PLUGIN, LIB, KOROOT = arg[1], arg[2], arg[3]
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. KOROOT .. "/?.lua;" .. package.path
local HERE = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") or "."

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local function near(a, b, tol) return type(a) == "number" and math.abs(a - b) <= (tol or 1e-6) end

-- (LuaJSON stand-in: dkjson, with a null read as LuaJSON reads one, a function, so a drawing's nulls are there to keep)
local dkjson = require("dkjson")
local JSON_NULL = function() end
package.preload["json"] = function()
    return { decode = function(s) local v, _, err = dkjson.decode(s, 1, JSON_NULL); if err then error(err) end; return v end,
        encode = function(v) return dkjson.encode(v) end }
end
package.preload["gettext"] = function() return function(t) return t end end
-- (KOReader's Blitbuffer without its C helper: every operation in Lua, the same results)
package.preload["libs/libkoreader-lfs"] = function() return require("lfs") end

local BB = require("ffi/blitbuffer")
local Drawing = require("gzreader_drawing")
local Shapes = require("gzreader_drawshapes")
local Sketch = require("gzreader_sketch")

local function rgb(bb, x, y) local c = bb:getPixel(x, y):getColorRGB32(); return c.r, c.g, c.b end
local function is(bb, x, y, r, g, b, tol)
    local pr, pg, pb = rgb(bb, x, y)
    tol = tol or 0
    return math.abs(pr - r) <= tol and math.abs(pg - g) <= tol and math.abs(pb - b) <= tol
end
local function grey(bb, x, y) return bb:getPixel(x, y):getColor8().a end
local function says(bb, x, y) local r, g, b = rgb(bb, x, y); return "(" .. r .. "," .. g .. "," .. b .. ")" end

--- The page's layers at w by h: a colour screen (or a grey one), the saved picture's paper, ink and ink colours.
local function layers(w, h, grey_screen)
    local l = { screen = BB.new(w, h, grey_screen and BB.TYPE_BB8 or BB.TYPE_BBRGB32), paper = BB.new(w, h, BB.TYPE_BBRGB24),
        ink = BB.new(w, h, BB.TYPE_BB8), tint = BB.new(w, h, BB.TYPE_BBRGB24), colour = not grey_screen }
    l.screen:paintRectRGB32(0, 0, w, h, BB.ColorRGB32(255, 255, 255, 255))
    l.paper:paintRectRGB32(0, 0, w, h, BB.ColorRGB32(251, 250, 247, 255))
    l.ink:paintRect(0, 0, w, h, BB.COLOR_WHITE)
    l.tint:paintRectRGB32(0, 0, w, h, BB.ColorRGB32(26, 26, 26, 255))
    return l
end
local function freeLayers(l) for _i, k in ipairs({ "screen", "paper", "ink", "tint" }) do l[k]:free() end end

print("== colours")
;(function()
    local r, g, b = Shapes.rgb("#FFec99")
    check(r == 255 and g == 236 and b == 153 and Shapes.rgb("transparent") == nil and Shapes.rgb("#fff") == nil and Shapes.rgb(nil) == nil
        and Shapes.rgb(function() end) == nil, "#rrggbb is a colour (either case); transparent, a short form, nothing or a null isn't")
    check(Shapes.isDark(27, 27, 31) and not Shapes.isDark(251, 250, 247) and not Shapes.isDark(128, 128, 128) and Shapes.isDark(127, 127, 127),
        "dark as Memos measures it: 0.2126 R + 0.7152 G + 0.0722 B under 128")
    local fr, fg, fb = Shapes.highlightFactor(255, 212, 59)
    check(fr == 255 and fg == 234 and fb == 157, "the highlighter's yellow (#ffd43b) at half strength multiplies by (255, 234, 157)")
    fr, fg, fb = Shapes.highlightFactor(255, 212, 59, 50)
    check(fr == 255 and fg == 244 and fb == 206, "…a stroke at half opacity: a quarter strength")
    fr, fg, fb = Shapes.highlightFactor(0, 0, 0, 0)
    check(fr == 255 and fg == 255 and fb == 255, "…at no opacity: nothing")
    check(Shapes.grey(255, 255, 255) == 255 and Shapes.grey(0, 0, 0) == 0 and Shapes.grey(255, 236, 153) == 232, "a colour's grey, as KOReader's screens make it")
end)()

print("== shapes")
;(function()
    local note = { type = "rectangle", x = 40, y = 220, width = 200, height = 200, backgroundColor = "#ffec99", strokeWidth = 0,
        note = { fontSize = 20, height = 200 } }
    local box = { type = "rectangle", x = 10, y = 20, width = -30, height = 40, backgroundColor = "transparent", roundness = 100 }
    check(Shapes.filled(note) and not Shapes.filled(box) and not Shapes.filled({ type = "line", backgroundColor = "#ff0000" })
        and not Shapes.filled({ type = "freedraw", backgroundColor = "#ff0000" }) and not Shapes.filled(nil),
        "a fill: a box, an ellipse or a diamond with a colour inside (not a line, a stroke, or transparent)")
    check(Shapes.isNote(note) and not Shapes.isNote(box) and not Shapes.isNote({ type = "rectangle", note = function() end })
        and not Shapes.isNote({ type = "ellipse", note = { fontSize = 20, height = 9 } }),
        "a sticky note: a rectangle with the mark (a null read as a placeholder isn't one)")
    check(Shapes.isStep({ type = "ellipse", step = true }) and not Shapes.isStep({ type = "ellipse", step = false })
        and not Shapes.isStep({ type = "rectangle", step = true }), "a step marker: an ellipse marked as one")
    local x0, y0, x1, y1 = Shapes.box(box)
    check(x0 == -20 and y0 == 20 and x1 == 10 and y1 == 60, "a box drawn leftwards: its corners in order")
    check(Shapes.corner(box) == 15 and Shapes.corner(note) == 0 and Shapes.corner({ type = "ellipse", x = 0, y = 0, width = 9, height = 9, roundness = 4 }) == 0,
        "a rectangle's corner radius: its roundness, at most half a side; other shapes have none")
    local o = Shapes.outline(note)
    check(#o == 5 and o[1][1] == 40 and o[1][2] == 220 and o[3][1] == 240 and o[3][2] == 420 and o[5][1] == o[1][1] and o[5][2] == o[1][2],
        "a rectangle's outline: its four corners, closed")
    o = Shapes.outline({ type = "diamond", x = 0, y = 0, width = 100, height = 60 })
    check(#o == 5 and o[1][1] == 50 and o[1][2] == 0 and o[2][1] == 100 and o[2][2] == 30 and o[3][2] == 60 and o[4][1] == 0,
        "a diamond's: the middles of its box's sides")
    o = Shapes.outline({ type = "ellipse", x = 0, y = 0, width = 100, height = 60 })
    local on = true
    for _i, p in ipairs(o) do
        if not near(((p[1] - 50) / 50) ^ 2 + ((p[2] - 30) / 30) ^ 2, 1, 1e-9) then on = false end
    end
    check(#o == 49 and on and near(o[1][1], 100) and near(o[49][1], 100), "an ellipse's: 48 pieces around, every point on it")
    o = Shapes.outline({ type = "rectangle", x = 0, y = 0, width = 100, height = 60, roundness = 10 })
    local inside = true
    for _i, p in ipairs(o) do if p[1] < -1e-9 or p[1] > 100 + 1e-9 or p[2] < -1e-9 or p[2] > 60 + 1e-9 then inside = false end end
    check(#o == 29 and inside and near(o[1][1], 90) and near(o[1][2], 0) and near(o[7][1], 100) and near(o[7][2], 10),
        "a rounded rectangle's: a quarter circle at each corner")

    -- the pixels inside
    local function count(kind, ax, ay, bx, by, corner, clip)
        local n, rows, widest, first = 0, 0, 0, nil
        Shapes.rows(kind, ax, ay, bx, by, corner, clip, function(y, xa, xb)
            n, rows, widest = n + xb - xa + 1, rows + 1, math.max(widest, xb - xa + 1)
            first = first or { y, xa, xb }
        end)
        return n, rows, widest, first
    end
    local n, rows, widest, first = count("rectangle", 10, 20, 50, 40, 0)
    check(n == 800 and rows == 20 and widest == 40 and first[1] == 20 and first[2] == 10 and first[3] == 49,
        "a rectangle's pixels: those whose middles are inside (40 x 20 for a box 40 by 20)")
    n, rows = count("rectangle", 10.4, 20.4, 50.4, 40.4, 0)
    check(n == 800 and rows == 20, "…the same number wherever it lies between pixels")
    n, rows, widest, first = count("ellipse", 0, 0, 100, 60, 0)
    check(rows == 60 and widest == 100 and near(n, math.pi * 50 * 30, 40) and first[2] > 30 and first[3] < 70,
        "an ellipse's: about pi a b of them, widest in the middle")
    n, rows, widest, first = count("diamond", 0, 0, 100, 60, 0)
    check(rows == 60 and widest >= 98 and near(n, 3000, 60) and first[2] >= 47 and first[3] <= 52, "a diamond's: half its box, a point at the top")
    n, rows, widest, first = count("rectangle", 0, 0, 100, 60, 10)
    check(rows == 60 and n < 6000 and n > 6000 - 100 and first[2] > 0 and first[3] < 99 and widest == 100, "a rounded rectangle's: its corners cut")
    n, rows = count("rectangle", 0, 0, 100, 60, 0, { x0 = 90, y0 = 50, x1 = 200, y1 = 200 })
    check(n == 100 and rows == 10, "only what's in the part being painted")
    check(count("rectangle", 5, 5, 5, 40, 0) == 0, "a box of no width has no pixels")
end)()

print("== lines and arrows")
;(function()
    local curve = { type = "arrow", x = 320, y = 420, points = { { 0, 0 }, { 160, 80 }, { 320, 0 } }, curved = true, strokeWidth = 2, endArrowhead = "arrow" }
    check(Shapes.isCurved(curve) and not Shapes.isCurved({ curved = true, points = { { 0, 0 }, { 1, 1 } } })
        and not Shapes.isCurved({ curved = false, points = curve.points }) and not Shapes.isCurved({ curved = true, points = { {}, {}, {}, {} } }),
        "curved: the mark and exactly three points")
    local cx, cy = Shapes.control(0, 0, 160, 80, 320, 0)
    check(cx == 160 and cy == 160, "the curve's control point: 2 x the middle point - the mean of its ends")
    local path = Shapes.path(curve)
    check(#path == 33 and path[1][1] == 320 and path[1][2] == 420 and path[33][1] == 640 and path[33][2] == 420
        and near(path[17][1], 480) and near(path[17][2], 500), "its path: 32 pieces from the first point to the third, through the second halfway")
    local straight = Shapes.path({ type = "line", x = 10, y = 20, points = { { 0, 0 }, { 30, 0 }, { 30, 40 } } })
    check(#straight == 3 and straight[3][1] == 40 and straight[3][2] == 60, "a straight one's path: its own points, where they are on the page")
    local mx, my = Shapes.middle(straight)
    check(near(mx, 40) and near(my, 25), "the middle of a path: halfway along its length (not between its ends)")
    mx, my = Shapes.middle({ { 5, 5 } })
    check(mx == 5 and my == 5 and select("#", Shapes.middle({})) == 2, "…of a single point: the point")

    local ax, ay, bx, by = Shapes.barbs(100, 50, 1, 0, 2)
    local function len(x, y) return math.sqrt((x - 100) ^ 2 + (y - 50) ^ 2) end
    check(near(len(ax, ay), 10) and near(len(bx, by), 10) and near(math.deg(math.atan2(math.abs(ay - 50), 100 - ax)), 25, 1e-6)
        and near(ay + by, 100) and ax < 100 and bx < 100, "an arrowhead: two barbs 10 long, 25 degrees either side, back along the line")
    ax, ay = Shapes.barbs(100, 50, 0, 3, 4)
    check(near(len(ax, ay), 20) and ay < 50, "…5 line widths long for a thicker line (20 for a width of 4)")

    local arrow = { type = "arrow", x = 0, y = 0, points = { { 0, 0 }, { 100, 0 } }, strokeWidth = 2, endArrowhead = "arrow" }
    local heads = Shapes.heads(arrow)
    check(#heads == 1 and heads[1][1] == 100 and heads[1][2] == 0 and heads[1][3] < 100, "an arrow: a head at its end")
    arrow.endArrowhead = nil
    check(#Shapes.heads(arrow) == 0, "an arrow whose end has no head mark: no head")
    arrow.endArrowhead = function() end
    check(#Shapes.heads(arrow) == 0, "…nor with a null read as a placeholder")
    local both = { type = "line", x = 700, y = 260, points = { { 0, 0 }, { 200, 70 } }, strokeWidth = 2, startArrowhead = "arrow", endArrowhead = "arrow" }
    heads = Shapes.heads(both)
    check(#heads == 2 and heads[1][1] == 900 and heads[1][2] == 330 and heads[2][1] == 700 and heads[2][2] == 260
        and heads[2][3] > 700 and heads[1][3] < 900, "a line with both marks: a head at each end, each pointing outwards")
    heads = Shapes.heads(curve)
    -- (the curve arrives at (640, 420) from its control point (480, 580): up and to the right)
    local hx, hy = (heads[1][3] + heads[1][5]) / 2 - 640, (heads[1][4] + heads[1][6]) / 2 - 420
    check(#heads == 1 and near(hx / hy, -1, 1e-6) and hx < 0 and hy > 0, "a curved arrow's head points along the curve where it ends, not along its ends' line")

    local r = { x0 = 40, y0 = -10, x1 = 60, y1 = 10 }
    local parts = Shapes.outside(0, 0, 100, 0, r)
    check(#parts == 2 and parts[1][1] == 0 and parts[1][3] == 40 and parts[2][1] == 60 and parts[2][3] == 100, "a line through its label: left out under it")
    parts = Shapes.outside(0, 0, 50, 0, r)
    check(#parts == 1 and parts[1][3] == 40, "…one that ends under it: stops at it")
    check(#Shapes.outside(45, 0, 55, 0, r) == 0 and #Shapes.outside(0, 30, 100, 30, r) == 1 and #Shapes.outside(0, 0, 100, 0, nil) == 1
        and #Shapes.outside(50, -50, 50, 50, r) == 2, "…wholly under it: none of it; beside it or with no label: all of it; down through it: two parts")
end)()

print("== labels")
;(function()
    local label = { text = "Paid in full?", fontSize = 20, fontFamily = "sans", textAlign = "center", color = "#1a1a1a" }
    check(Shapes.label({ label = label }) == label and Shapes.label({ label = function() end }) == nil and Shapes.label({}) == nil
        and Shapes.label({ label = { text = "  \n " } }) == nil and Shapes.label({ label = { text = 5 } }) == nil,
        "a label to draw: a table with words (not a null read as a placeholder, not blank)")
    check(Shapes.fontSize(label) == 20 and Shapes.fontSize({}) == 20 and Shapes.fontSize({ fontSize = 0 }) == 1, "its text size")
    -- (a font whose letters are half their size wide: so many letters to a line)
    local function lines(text, size)
        return function(width)
            local per = math.max(1, math.floor(width / (size / 2)))
            local n = 0
            for para in (text .. "\n"):gmatch("(.-)\n") do n = n + math.max(1, math.ceil(#para / per)) end
            return n
        end
    end
    local note = { type = "rectangle", x = 40, y = 220, width = 200, height = 200, note = { fontSize = 20, height = 200 } }
    check(Shapes.labelWrap(note, label, lines(label.text, 20)) == 168, "a sticky note's words wrap at its width less 16 on each side")
    local ax, ay = Shapes.labelAt(note, 168, 75)
    check(ax == 56 and ay == 236, "…and start 16 in from its top left corner")
    local box = { type = "rectangle", x = 40, y = 40, width = 144.78, height = 60 }
    check(near(Shapes.labelWrap(box, label, lines(label.text, 20)), 128.78), "a rectangle's wrap at its width less 8 on each side, when they fit so")
    ax, ay = Shapes.labelAt(box, 128.78, 25)
    check(near(ax, 48) and near(ay, 57.5), "…in the middle of the box")
    local tight = { type = "rectangle", x = 0, y = 0, width = 100, height = 30 }
    check(Shapes.labelWrap(tight, label, lines(label.text, 20)) == 84, "a rectangle too low for its words: the same width (they run over, as in Memos)")
    check(Shapes.labelWrap({ type = "rectangle", x = 0, y = 0, width = 30, height = 300 }, label, lines(label.text, 20)) == 20,
        "…too narrow: never narrower than a letter")
    -- an ellipse offers more width to fewer lines
    local ell = { type = "ellipse", x = 0, y = 0, width = 200, height = 100 }
    local one = 200 * math.sqrt(1 - ((25 + 16) / 100) ^ 2) - 16
    check(near(Shapes.labelWrap(ell, { text = "Done", fontSize = 20 }, lines("Done", 20)), one), "an ellipse: a short label gets the widest line that fits inside")
    local two = 200 * math.sqrt(1 - ((50 + 16) / 100) ^ 2) - 16
    check(near(Shapes.labelWrap(ell, { text = "Seventeen letters", fontSize = 20 }, lines("Seventeen letters", 20)), two),
        "…a longer one the width two lines have room for")
    local dia = { type = "diamond", x = 360, y = 20, width = 144.14, height = 142.59 }
    local d2 = 144.14 * (1 - (50 + 16) / 142.59) - 16
    check(near(Shapes.labelWrap(dia, label, lines(label.text, 16)), d2), "a diamond: the same, by its straight sides (two lines for 'Paid in full?')")
    check(near(Shapes.labelWrap(dia, label, lines(label.text, 20)), 144.14 / 2 - 16), "…words too wide for any number of lines that fit: the box inscribed in it")
    check(near(Shapes.labelWrap({ type = "ellipse", x = 0, y = 0, width = 60, height = 30 }, label, lines(label.text, 20)), 60 * math.sqrt(0.5) - 16),
        "…a shape too small for its words: the box inscribed in it")
    check(Shapes.labelWrap({ type = "ellipse", x = 0, y = 0, width = 36, height = 36, step = true }, { text = "12", fontSize = 20 }, lines("12", 20)) == nil,
        "a step marker's number never wraps")
    ax, ay = Shapes.labelAt({ type = "ellipse", x = 100, y = 100, width = 36, height = 36, step = true }, 20, 25)
    check(ax == 108 and ay == 105.5, "…and sits in the middle of its circle")

    check(Shapes.lineLabelWrap({ fontSize = 20 }, 60) == 60 and Shapes.lineLabelWrap({ fontSize = 20 }, 900) == 240 and Shapes.lineLabelWrap({ fontSize = 10 }, 900) == 120,
        "a label on a line: as wide as its words, up to 12 text sizes")
    local x, y, gap = Shapes.lineLabelAt({ { 0, 0 }, { 200, 0 } }, 60, 25)
    check(x == 70 and y == -12.5 and gap.x0 == 66 and gap.y0 == -16.5 and gap.x1 == 134 and gap.y1 == 16.5,
        "…in the middle of the line's length, and the line is left out under it and 4 around")

    check(Shapes.reach({ type = "rectangle", strokeWidth = 4 }) == 2 and Shapes.reach(note) == 3
        and Shapes.reach({ type = "arrow", strokeWidth = 2, endArrowhead = "arrow" }) == 10
        and Shapes.reach({ type = "line", strokeWidth = 4, startArrowhead = "arrow" }) == 20
        and Shapes.reach({ type = "line", strokeWidth = 2, label = { text = "yes", fontSize = 20 } }) == 124,
        "how far a shape's drawing reaches past its box: half its outline, a note's shadow, an arrowhead, a label on a short line")
end)()

print("== paper patterns")
;(function()
    local p = Shapes.paper({ paperPattern = "ruled", paperSpacing = 32, viewBackgroundColor = "#fbfaf7" })
    check(p and p.pattern == "ruled" and p.spacing == 32 and p.r == 213 and p.g == 213 and p.b == 210, "ruled paper: its spacing, lines the paper's colour 15% towards black")
    p = Shapes.paper({ paperPattern = "dots", viewBackgroundColor = "#ffffff" })
    check(p and p.pattern == "dots" and p.spacing == 32 and p.r == 179 and p.g == 179 and p.b == 179, "dots: 32 apart when not said, 30% towards black (rounded as Memos rounds)")
    check(Shapes.paper({ paperPattern = "grid", paperSpacing = 2 }, "#fbfaf7").spacing == 8 and Shapes.paper({ paperPattern = "grid", paperSpacing = 9999 }).spacing == 512
        and Shapes.paper({ paperPattern = "grid", paperSpacing = "16" }).spacing == 32 and Shapes.paper({ paperPattern = "grid", paperSpacing = 0 / 0 }).spacing == 32,
        "a spacing outside 8 to 512 is brought in; one that isn't a number is 32")
    check(Shapes.paper({ paperPattern = "none" }) == nil and Shapes.paper({ paperPattern = "isometric" }) == nil and Shapes.paper({}) == nil
        and Shapes.paper(nil) == nil and Shapes.paper({ paperPattern = function() end }) == nil,
        "no pattern, 'none', or one this version doesn't know: nothing drawn")
    p = Shapes.paper({ paperPattern = "ruled", viewBackgroundColor = "#1b1b1f" }, "#fbfaf7")
    check(p.r == 213 and p.g == 213 and p.b == 210, "a dark paper's pattern: made for the light page the Kindle draws on")
    check(Shapes.paperShown({ spacing = 32 }, 1) and Shapes.paperShown({ spacing = 8 }, 0.5) and not Shapes.paperShown({ spacing = 8 }, 0.4) and not Shapes.paperShown(nil, 1),
        "a pattern closer than 4 pixels isn't shown (the page far away)")

    local function marks(paper, view, x0, y0, x1, y1)
        local out = {}
        local shown = Shapes.paperMarks(paper, view, x0, y0, x1, y1, function(x, y, w, h) out[#out + 1] = { x, y, w, h } end)
        return out, shown
    end
    local out, shown = marks({ pattern = "ruled", spacing = 32 }, { per_unit = 1, ox = 0, oy = 0 }, 0, 0, 100, 100)
    check(shown and #out == 4 and out[1][2] == 0 and out[2][2] == 32 and out[4][2] == 96 and out[2][1] == 0 and out[2][3] == 100 and out[2][4] == 1,
        "ruled, at 1 pixel a unit: a line 1 pixel high across the page at every 32")
    out = marks({ pattern = "ruled", spacing = 32 }, { per_unit = 2, ox = 10, oy = 5 }, 0, 0, 100, 200)
    check(#out == 3 and out[1][2] == 53 and out[1][4] == 2 and out[2][2] == 117 and out[3][2] == 181,
        "…at 2 pixels a unit with the page moved: 2 pixels high, at whole multiples of the spacing in the drawing's own coordinates")
    out = marks({ pattern = "ruled", spacing = 32 }, { per_unit = 1, ox = 0, oy = 0 }, 20, 30, 60, 40)
    check(#out == 1 and out[1][1] == 20 and out[1][2] == 32 and out[1][3] == 40, "…a part of the page: only the lines in it, only as wide as it")
    out = marks({ pattern = "grid", spacing = 50 }, { per_unit = 1, ox = 0, oy = 0 }, 0, 0, 120, 120)
    local across, down = 0, 0
    for _i, m in ipairs(out) do if m[3] == 120 then across = across + 1 elseif m[4] == 120 then down = down + 1 end end
    check(across == 3 and down == 3, "a grid: lines both ways")
    out = marks({ pattern = "dots", spacing = 32 }, { per_unit = 1, ox = 0, oy = 0 }, 16, 16, 80, 80)
    local area = 0
    for _i, m in ipairs(out) do area = area + m[3] * m[4] end
    check(#out == 8 and area == 16 and out[1][1] == 31 and out[1][2] == 31 and out[1][3] == 2, "dots: a small disc (radius 1.5) at each crossing: the 4 pixels around it")
    out = marks({ pattern = "dots", spacing = 32 }, { per_unit = 2, ox = 0, oy = 0 }, 32, 32, 96, 96)
    area = 0
    for _i, m in ipairs(out) do area = area + m[3] * m[4] end
    check(near(area, math.pi * 9, 6), "…at 2 pixels a unit: a disc of radius 3")
    out = marks({ pattern = "dots", spacing = 32 }, { per_unit = 0.5, ox = 0, oy = 0 }, 8, 8, 40, 40)
    check(#out == 4 and out[1][3] == 2 and out[1][4] == 2, "…a dot of a pixel or two is a square")
    out, shown = marks({ pattern = "ruled", spacing = 8 }, { per_unit = 0.25, ox = 0, oy = 0 }, 0, 0, 100, 100)
    check(shown == false and #out == 0, "too fine to show at this size: nothing")
end)()

print("== painting: fills, a note's edge, paper")
;(function()
    local l = layers(60, 40)
    local clip = { x0 = 0, y0 = 0, x1 = 60, y1 = 40 }
    l.ink:paintRect(12, 12, 3, 3, BB.COLOR_BLACK) -- (ink that was there: an earlier shape's outline)
    Shapes.fill(l, "rectangle", 10, 10, 30, 30, 0, 255, 236, 153, 1, clip)
    check(is(l.screen, 20, 20, 255, 236, 153) and is(l.paper, 20, 20, 255, 236, 153) and is(l.screen, 9, 20, 255, 255, 255) and is(l.paper, 30, 20, 251, 250, 247),
        "a fill: its colour on the screen and in the saved picture's paper, inside the shape only")
    check(grey(l.ink, 13, 13) == 255, "…and ink that was under an opaque fill is hidden in the saved picture too")
    l.ink:paintRect(42, 12, 3, 3, BB.COLOR_BLACK)
    Shapes.fill(l, "rectangle", 40, 10, 55, 30, 0, 0, 0, 255, 0.5, clip)
    check(is(l.screen, 50, 20, 127, 127, 255, 1) and is(l.paper, 50, 20, 125, 125, 251, 1) and grey(l.ink, 43, 13) == 0,
        "a see-through fill: mixed with what's under it, and the ink under it stays")
    Shapes.fill(l, "rectangle", 0, 0, 5, 5, 0, 9, 9, 9, 0, clip)
    check(is(l.screen, 2, 2, 255, 255, 255), "…one at no opacity: nothing")
    freeLayers(l)

    l = layers(60, 40, true)
    Shapes.fill(l, "ellipse", 10, 10, 50, 30, 0, 255, 236, 153, 1, clip)
    check(grey(l.screen, 30, 20) == 232 and grey(l.screen, 11, 11) == 255 and is(l.paper, 30, 20, 255, 236, 153),
        "on a grey screen: the fill's grey (its colour still in the saved picture)")
    freeLayers(l)

    -- a sticky note: a shadow right and below, a faint line inside its edge
    l = layers(80, 80)
    clip = { x0 = 0, y0 = 0, x1 = 80, y1 = 80 }
    Shapes.noteEdge(l, 10, 10, 50, 50, 1, false, clip, false)
    Shapes.fill(l, "rectangle", 10, 10, 50, 50, 0, 255, 236, 153, 1, clip)
    Shapes.noteEdge(l, 10, 10, 50, 50, 1, false, clip, true)
    check(is(l.screen, 50, 30, 214, 214, 214) and is(l.screen, 51, 30, 214, 214, 214) and is(l.screen, 52, 30, 255, 255, 255)
        and is(l.screen, 30, 50, 214, 214, 214) and is(l.screen, 30, 52, 214, 214, 214) and is(l.screen, 30, 53, 255, 255, 255),
        "a note's shadow: 2 to the right and 3 below, 16% of black over the paper")
    check(is(l.screen, 51, 51, 214, 214, 214) and is(l.screen, 50, 11, 255, 255, 255) and is(l.screen, 11, 50, 255, 255, 255),
        "…once in its corner, and it starts 3 down and 2 in (the note moved, not grown)")
    check(is(l.screen, 10, 30, 235, 217, 141, 1) and is(l.screen, 49, 30, 235, 217, 141, 1) and is(l.screen, 30, 10, 235, 217, 141, 1)
        and is(l.screen, 30, 49, 235, 217, 141, 1) and is(l.screen, 11, 30, 255, 236, 153) and is(l.screen, 10, 10, 235, 217, 141, 1),
        "…its edge: a line 1 unit wide just inside, 8% of black over its colour (once in the corners)")
    check(grey(l.ink, 51, 30) == 255 and is(l.paper, 51, 30, 211, 210, 207, 1), "the shadow is in the saved picture's paper, and isn't ink")
    freeLayers(l)
    l = layers(80, 80)
    Shapes.fill(l, "rectangle", 10, 10, 50, 50, 0, 20, 20, 20, 1, clip)
    Shapes.noteEdge(l, 10, 10, 50, 50, 2, true, clip, true)
    check(is(l.screen, 11, 30, 67, 67, 67, 1) and is(l.screen, 12, 30, 20, 20, 20), "a dark note: a light line inside its edge, 2 pixels wide at 2 pixels a unit")
    freeLayers(l)

    l = layers(100, 100)
    l.ink:paintRect(0, 30, 100, 5, BB.COLOR_BLACK)
    local shown = Shapes.paintPaper(l, Shapes.paper({ paperPattern = "ruled", paperSpacing = 32, viewBackgroundColor = "#fbfaf7" }),
        { per_unit = 1, ox = 0, oy = 0 }, 0, 0, 100, 100)
    check(shown and is(l.screen, 50, 32, 213, 213, 210) and is(l.paper, 50, 64, 213, 213, 210) and is(l.screen, 50, 33, 255, 255, 255) and is(l.paper, 50, 31, 251, 250, 247),
        "ruled paper on the page: its lines on the screen and in the saved picture")
    check(grey(l.ink, 50, 32) == 0, "…under the ink, which it leaves alone")
    freeLayers(l)
end)()

print("== painting: memos' own strokes")
;(function()
    local clip = { x0 = 0, y0 = 0, x1 = 200, y1 = 100 }
    -- a highlighter stroke, 20 across, from (40, 50) to (160, 50): round ends
    local band = Shapes.band({ { 40, 50 }, { 100, 50 }, { 160, 50 } }, 10, false, clip)
    local function inside(b, x, y)
        x, y = x - b.x0, y - b.y0
        return x >= 0 and y >= 0 and x < b.w and y < b.h and b.mask[y * b.w + x] == 1
    end
    check(band and inside(band, 100, 41) and inside(band, 100, 59) and not inside(band, 100, 39) and not inside(band, 100, 60),
        "a highlight's band: its full width across (20 pixels for half 10)")
    check(inside(band, 32, 50) and inside(band, 168, 50) and not inside(band, 29, 50) and not inside(band, 171, 50) and not inside(band, 32, 42),
        "…with round ends, half its width past its first and last point")
    check(near(band.n, 120 * 20 + math.pi * 100, 30), "…about its length x its width and a disc of pixels")
    -- stored as drawn: straight across at both ends; as wide at each point as the point says
    local flat = Shapes.band({ { 40, 50, 1 }, { 100, 50, 1 }, { 160, 50, 0.5 } }, 10, true, clip)
    check(flat and inside(flat, 40, 41) and inside(flat, 40, 59) and not inside(flat, 39, 50) and not inside(flat, 160, 56)
        and inside(flat, 159, 54) and not inside(flat, 160, 50) and not inside(flat, 161, 50),
        "a stroke stored as drawn: it ends straight across at its first and last point (nothing past them)")
    check(inside(flat, 130, 56) and not inside(flat, 130, 58) and inside(flat, 70, 59), "…and narrows where its points say (half as wide at the end)")
    -- its pieces share their edges where it bends: no notch, no bulge past the end
    local bent = Shapes.band({ { 40, 80, 1 }, { 100, 80, 1 }, { 130, 50, 1 } }, 10, true, clip)
    local holes = 0
    for x = 60, 100 do if not inside(bent, x, 80) then holes = holes + 1 end end
    check(bent and holes == 0 and inside(bent, 104, 72) and not inside(bent, 135, 45) and not inside(bent, 139, 50),
        "…a bend in it is filled, and its end is still cut straight (across its last piece)")
    local dot = Shapes.band({ { 50, 50, 0.1 } }, 10, true, clip)
    check(dot and inside(dot, 55, 50) and not inside(dot, 57, 50), "a dot stored as drawn: never smaller than 0.3 of the full width")
    check(Shapes.band({ { 400, 400 }, { 500, 400 } }, 10, false, clip) == nil and Shapes.band({}, 10, false, clip) == nil,
        "a stroke off the part being painted, or with no points: no band")
    local part = Shapes.band({ { 40, 50 }, { 160, 50 } }, 10, false, { x0 = 90, y0 = 45, x1 = 110, y1 = 55 })
    check(part and part.x0 == 90 and part.y0 == 45 and part.w == 20 and part.h == 10 and part.n == 200, "only the part of it that's being painted")

    -- the highlight on the page: multiplied once, ink under it as dark
    local l = layers(200, 100)
    l.screen:paintRect(90, 45, 4, 10, BB.COLOR_BLACK)
    l.ink:paintRect(90, 45, 4, 10, BB.COLOR_BLACK)
    local fr, fg, fb = Shapes.highlightFactor(255, 212, 59)
    Shapes.highlight(l, band, fr, fg, fb, false)
    check(is(l.screen, 60, 50, 255, 234, 157) and is(l.paper, 60, 50, 251, 229, 152) and is(l.screen, 60, 30, 255, 255, 255),
        "a highlight: the page under its band multiplied by its colour at half strength (screen and saved picture)")
    check(is(l.screen, 91, 50, 0, 0, 0) and grey(l.ink, 91, 50) == 0 and grey(l.ink, 60, 50) == 255, "…writing under it stays black; the highlight isn't ink")
    -- a stroke that goes back over itself: no stronger there
    local back = Shapes.band({ { 40, 80 }, { 160, 80 }, { 40, 82 } }, 6, false, clip)
    Shapes.highlight(l, back, fr, fg, fb, false)
    check(is(l.screen, 100, 80, 255, 234, 157), "a highlight that crosses itself is no stronger at the crossing")
    Shapes.highlight(l, back, fr, fg, fb, false)
    check(is(l.screen, 100, 80, 255, 215, 97, 1), "…two highlights over each other are")
    freeLayers(l)
    l = layers(200, 100, true)
    Shapes.highlight(l, band, fr, fg, fb, true)
    check(grey(l.screen, 60, 50) == 200 and grey(l.screen, 60, 30) == 255 and is(l.paper, 60, 50, 251, 229, 152),
        "on a grey screen: a grey band no lighter than the highlighter's here (0xC8); its colour in the saved picture")
    freeLayers(l)

    -- a stroke stored as drawn, as ink
    l = layers(200, 100)
    Shapes.inkBand(l, flat, 201, 42, 42)
    check(is(l.screen, 100, 50, 201, 42, 42) and grey(l.ink, 100, 50) == 0 and is(l.tint, 100, 50, 201, 42, 42) and is(l.paper, 100, 50, 251, 250, 247)
        and grey(l.ink, 39, 50) == 255 and is(l.tint, 39, 50, 26, 26, 26),
        "a stroke stored as drawn: ink, in its colour on a colour screen and in the saved picture")
    freeLayers(l)
    l = layers(200, 100, true)
    l.tint:free(); l.tint = nil
    Shapes.inkBand(l, flat, nil)
    check(grey(l.screen, 100, 50) == 0 and grey(l.ink, 100, 50) == 0 and grey(l.screen, 100, 30) == 255, "…black on a grey screen, and in memos' ink when it has no colour of its own")
    freeLayers({ screen = l.screen, paper = l.paper, ink = l.ink, tint = BB.new(1, 1, BB.TYPE_BBRGB24) })

    -- letters
    l = layers(40, 20)
    local mask = BB.new(10, 6, BB.TYPE_BB8)
    mask:paintRect(0, 0, 10, 6, BB.COLOR_BLACK)
    mask:paintRect(2, 1, 4, 4, BB.COLOR_WHITE)
    mask:paintRect(6, 1, 1, 4, BB.Color8(128)) -- (a letter's soft edge)
    Shapes.inkMask(l, mask, 5, 5, 10, 6, { 25, 113, 194 }, { 25, 113, 194 })
    check(is(l.screen, 8, 7, 25, 113, 194) and grey(l.ink, 8, 7) == 0 and is(l.tint, 8, 7, 25, 113, 194) and is(l.screen, 5, 5, 255, 255, 255) and grey(l.ink, 5, 5) == 255,
        "a label's letters: ink in the label's colour, the page showing between them")
    check(is(l.tint, 11, 7, 25, 113, 194) and grey(l.ink, 11, 7) > 100 and grey(l.ink, 11, 7) < 150 and is(l.tint, 12, 7, 26, 26, 26),
        "…a letter's soft edge is its colour thinned (the whole colour in the saved picture's ink colours, half the ink)")
    Shapes.inkMask(l, mask, 20, 5, 10, 6, { 25, 113, 194 })
    check(is(l.screen, 23, 7, 0, 0, 0) and is(l.tint, 23, 7, 25, 113, 194), "…black on a screen without colour (their colour still in the saved picture)")
    mask:free()
    freeLayers(l)
end)()

-- ------------------------------------------------ the drawing screen's painting
-- gzreader_drawscreen.lua itself, on real pixels: KOReader's widgets stood in
-- for (a font whose letters are blocks half their size wide), the rest real.

local COLOUR = true
local function preload(name, val) package.preload[name] = function() return val end end
local ScreenStub = {
    scaleBySize = function(_s, px) return px end, getDPI = function() return 150 end, getWidth = function() return 1000 end, getHeight = function() return 760 end,
    isColorEnabled = function() return COLOUR end, night_mode = false,
}
preload("ui/widget/buttondialog", {})
preload("datastorage", { getDataDir = function() return "/tmp" end, getSettingsDir = function() return "/tmp" end })
preload("device", { screen = ScreenStub, input = {} })
preload("ui/geometry", { new = function(_s, t) return t end })
preload("ui/widget/container/inputcontainer", { extend = function(_s, t) return t end })
preload("ui/size", setmetatable({}, { __index = function() return setmetatable({}, { __index = function() return 1 end }) end }))
-- (what the screen showed over itself, and what it put off to the next tick)
local shown, ticks = {}, {}
preload("ui/uimanager", { show = function(_s, w) shown[#shown + 1] = w end, close = function() end, setDirty = function() end,
    nextTick = function(_s, fn) ticks[#ticks + 1] = fn end, scheduleIn = function() end, unschedule = function() end, forceRePaint = function() end })
preload("ui/widget/infomessage", { new = function(_s, o) return o end })
preload("gzreader_saving", { show = function() return {} end, close = function() end })
preload("gzreader_drawdraft", { clear = function() end, PAUSE = 1, EVERY = 1, LONGEST = 1, QUIET = 1, RETRY = 1 })
preload("gzreader_drawask", { resume = function() end, face = function() end })
-- (a picture in a drawing: any picture will do for where it's put)
preload("ui/renderimage", { renderImageData = function(_s, _data, _n, _a, w, h)
    local bb = BB.new(w and w > 0 and w or 40, h and h > 0 and h or 30, BB.TYPE_BB8)
    bb:paintRect(0, 0, bb:getWidth(), bb:getHeight(), BB.Color8(0x99))
    return bb
end, scaleBlitBuffer = function(_s, bb) return bb end })
preload("ffi/util", { template = function(s) return s end })
preload("gzreader_log", { enabled = false, info = function() end, warn = function() end, infoNow = function() end })
preload("ui/font", { getFace = function(_s, _name, size) return { size = size } end })
-- (a line of text: each letter a block, half the text's size wide; a line 1.25 sizes high)
local function inkLine(bb, text, size, x, y)
    local adv = math.floor(size / 2)
    for i = 1, #text do
        if text:sub(i, i) ~= " " then bb:paintRect(x + (i - 1) * adv + 1, y + math.floor(size * 0.3), adv - 2, math.floor(size * 0.6), BB.COLOR_BLACK) end
    end
end
local TextWidget = {}
TextWidget.__index = TextWidget
function TextWidget:new(o) return setmetatable(o, self) end
function TextWidget:getSize() return { w = #self.text * math.floor(self.face.size / 2), h = math.floor(self.face.size * 1.25 + 0.5) } end
function TextWidget:paintTo(bb, x, y) inkLine(bb, self.text, self.face.size, x, y) end
function TextWidget:free() end
preload("ui/widget/textwidget", TextWidget)
local TextBox = {}
TextBox.__index = TextBox
TextBox.made = 0
function TextBox:new(o)
    setmetatable(o, self)
    TextBox.made = TextBox.made + 1
    local size = o.face.size
    local adv, lh = math.floor(size / 2), math.floor(size * (1 + (o.line_height or 0.3)) + 0.5)
    local per = math.max(1, math.floor(o.width / adv))
    o.lines = {}
    for para in (o.text .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for word in para:gmatch("%S+") do
            if line ~= "" and #line + 1 + #word > per then o.lines[#o.lines + 1] = line; line = "" end
            line = line == "" and word or (line .. " " .. word)
            while #line > per do o.lines[#o.lines + 1] = line:sub(1, per); line = line:sub(per + 1) end
        end
        o.lines[#o.lines + 1] = line
    end
    o.vertical_string_list = {}
    o._bb = BB.new(o.width, lh * #o.lines, BB.TYPE_BB8)
    o._bb:paintRect(0, 0, o.width, lh * #o.lines, BB.COLOR_WHITE)
    for i, line in ipairs(o.lines) do
        local w = #line * adv
        o.vertical_string_list[i] = { width = w }
        local x = o.alignment == "center" and math.floor((o.width - w) / 2) or o.alignment == "right" and (o.width - w) or 0
        inkLine(o._bb, line, size, x, (i - 1) * lh)
    end
    o.lh = lh
    return o
end
function TextBox:getAllLineCount() return #self.lines end
function TextBox:getSize() return { w = self.width, h = self.lh * #self.lines } end
function TextBox:free() if self._bb then self._bb:free(); self._bb = nil end end
preload("ui/widget/textboxwidget", TextBox)

local DS = require("gzreader_drawscreen")
-- (a text box's letters: DrawScreen.inkText makes their mask with Blitbuffer's invertRect, which without
-- its C helper stops on a loop limit that isn't a Lua number. The same mask, made as the labels' is)
DS.inkText = function(dst, tw, x, y)
    local mask, w, h = Shapes.lettersMask(tw._bb)
    dst:colorblitFrom(mask, x, y, 0, 0, w, h, BB.COLOR_BLACK)
    mask:free()
end

--- A drawing screen showing `scene` at 1 pixel a unit (as much of it as is needed to paint a page).
local function screenOf(scene, colour, w, h)
    COLOUR = colour
    local canvas = { x = 0, y = 0, w = w or 1000, h = h or 700 }
    local sk = Sketch.fromScene(scene, { canvas = canvas, per_unit = 1 })
    local d = setmetatable({ canvas = canvas, sketch = sk, page = {}, pages = {}, discs = {}, holes = {}, ox = 0, oy = 0, has_color = colour,
        canvas_bb = BB.new(canvas.w, canvas.h, colour and BB.TYPE_BBRGB32 or BB.TYPE_BB8), ink_bb = BB.new(canvas.w, canvas.h, BB.TYPE_BB8) },
        { __index = function(_t, k) return rawget(DS, k) end })
    d.pages[1] = d.page
    d:repaintCanvas()
    return d, sk
end
-- GZ_SHAPES_SHOTS=<folder>: what each screen below painted, left there as <name>.ppm to look at
-- (the screen) and <name>-saved.ppm (the picture that would be saved with the drawing).
local SHOTS = os.getenv("GZ_SHAPES_SHOTS")
local function shot(d, name)
    if not SHOTS then return end
    local c = d.canvas
    local function write(path, at)
        local f = assert(io.open(path, "wb"))
        f:write(string.format("P6\n%d %d\n255\n", c.w, c.h))
        for y = 0, c.h - 1 do
            local row = {}
            for x = 0, c.w - 1 do row[x + 1] = string.char(at(x, y)) end
            f:write(table.concat(row))
        end
        f:close()
    end
    write(SHOTS .. "/" .. name .. ".ppm", function(x, y) return rgb(d.canvas_bb, x, y) end)
    local mem = DS.pixels(d.ink_bb, { x = 0, y = 0, w = c.w, h = c.h }, d.color_bb, d.tint_bb)
    write(SHOTS .. "/" .. name .. "-saved.ppm", function(x, y) local i = (y * c.w + x) * 3; return mem[i], mem[i + 1], mem[i + 2] end)
end
local function closeScreen(d, name)
    if name then shot(d, name) end
    for _i, k in ipairs({ "canvas_bb", "ink_bb", "color_bb", "tint_bb" }) do if d[k] then d[k]:free(); d[k] = nil end end
end
local function inked(d, x, y) return grey(d.ink_bb, x, y) < 128 end
--- True when some pixel within `r` of (x, y) is inked.
local function inkNear(d, x, y, r)
    for dy = -r, r do for dx = -r, r do if inked(d, x + dx, y + dy) then return true end end end
    return false
end
--- How many of the pixels (x0..x1, y0..y1) are inked.
local function inkIn(d, x0, y0, x1, y1)
    local n = 0
    for y = y0, y1 do for x = x0, x1 do if inked(d, x, y) then n = n + 1 end end end
    return n
end
--- The middle of the ink in (x0..x1, y0..y1), and its box: cx, cy, left, top, right, bottom (nil when there's none).
local function inkMiddle(d, x0, y0, x1, y1)
    local l, t, r, b
    for y = y0, y1 do
        for x = x0, x1 do
            if inked(d, x, y) then l, t, r, b = math.min(l or x, x), math.min(t or y, y), math.max(r or x, x), math.max(b or y, y) end
        end
    end
    if not l then return nil end
    return (l + r) / 2, (t + b) / 2, l, t, r, b
end

print("== the drawing screen: a drawing made with Memos' engine for scene format version 3")
;(function()
    local scene = assert(Drawing.readFile(HERE .. "/media/memos-v3.canvas.png"))
    local d, sk = screenOf(scene, true)
    check(sk.per_unit == 1 and sk.ox == 0 and sk.oy == 0 and d.color_bb ~= nil and d.color_bb:getType() == BB.TYPE_BBRGB24, "it's on the page where it was drawn (and the page has its colours for the saved picture)")
    -- the paper's rules
    check(is(d.canvas_bb, 600, 352, 213, 213, 210) and is(d.color_bb, 600, 352, 213, 213, 210) and is(d.canvas_bb, 600, 353, 255, 255, 255)
        and is(d.color_bb, 600, 353, 251, 250, 247) and is(d.canvas_bb, 600, 384, 213, 213, 210),
        "ruled paper: a line every 32, on the screen and in the saved picture " .. says(d.canvas_bb, 600, 352))
    -- the sticky note
    check(is(d.canvas_bb, 140, 380, 255, 236, 153) and is(d.color_bb, 140, 380, 255, 236, 153) and not inked(d, 140, 380),
        "the sticky note: filled with its colour " .. says(d.canvas_bb, 140, 380))
    check(is(d.canvas_bb, 140, 384, 255, 236, 153), "…which covers the paper's rules")
    check(inkIn(d, 38, 300, 42, 340) == 0 and inkIn(d, 100, 418, 180, 422) == 0, "…with no outline (its width is 0)")
    check(is(d.canvas_bb, 241, 330, 214, 214, 214) and is(d.canvas_bb, 140, 421, 214, 214, 214) and is(d.canvas_bb, 243, 330, 255, 255, 255),
        "…a soft shadow to its right and below " .. says(d.canvas_bb, 241, 330))
    check(inkIn(d, 56, 236, 224, 262) > 100 and inkIn(d, 56, 236, 224, 311) > 300 and inkIn(d, 40, 220, 55, 420) == 0 and inkIn(d, 56, 220, 240, 235) == 0
        and inkIn(d, 225, 220, 240, 420) == 0,
        "…its words start 16 in from its top left corner and wrap 16 short of its right edge")
    check(inkIn(d, 56, 312, 240, 420) == 0, "…three lines of them ('Retry three times, then tell the customer' at 168 wide)")
    -- the box with words, the diamond, the ellipse
    local wx, wy, wl, wt, wr, wb = inkMiddle(d, 44, 44, 180, 96)
    check(inked(d, 40, 70) and inked(d, 185, 70) and inked(d, 110, 40) and inked(d, 110, 100) and near(wx, 40 + 144.78 / 2, 2) and near(wy, 70, 2)
        and wl >= 48 and wr <= 177 and wt > 44 and wb < 96, "a box: its outline, its words in the middle, 8 or more from its sides")
    check(is(d.canvas_bb, 432, 40, 211, 249, 216) and is(d.color_bb, 432, 40, 211, 249, 216) and is(d.canvas_bb, 365, 25, 255, 255, 255),
        "a diamond with a fill: its colour inside its sides only " .. says(d.canvas_bb, 432, 40))
    wx, wy = inkMiddle(d, 400, 50, 465, 132)
    check(near(wx, 360 + 144.14 / 2, 2) and near(wy, 20 + 142.59 / 2, 2), "…its words in its middle")
    check(is(d.canvas_bb, 700, 70, 25, 113, 194) and is(d.tint_bb, 700, 70, 25, 113, 194) and inked(d, 700, 70) and is(d.canvas_bb, 820, 70, 25, 113, 194),
        "an ellipse with a blue outline: blue on a colour screen and in the saved picture's ink " .. says(d.canvas_bb, 700, 70))
    local blue = 0
    for y = 58, 82 do for x = 730, 790 do if is(d.canvas_bb, x, y, 25, 113, 194) then blue = blue + 1 end end end
    check(blue > 50 and inkIn(d, 740, 58, 780, 82) == blue, "…its word in its own colour (blue), in the middle")
    check(is(d.canvas_bb, 780, 445, 255, 216, 168) and inked(d, 700, 445) and inked(d, 860, 445) and is(d.canvas_bb, 700, 445, 0, 0, 0),
        "a filled box without words: its fill and its outline (memos' ink: black)")
    -- the arrow with a word, the red line with a word
    check(inked(d, 200, 76) and inked(d, 230, 77) and inkIn(d, 362 - 12, 84 - 8, 362, 84 + 8) > 20, "an arrow: its line, a head at its end")
    local mx, my = Shapes.middle(Shapes.path(scene.elements[7]))
    mx, my = math.floor(mx), math.floor(my)
    check(inkIn(d, mx - 30, my - 5, mx + 30, my + 5) > 60 and inkIn(d, mx - 32, my - 6, mx - 31, my + 6) == 0 and inkIn(d, mx + 32, my - 6, mx + 33, my + 6) == 0
        and inkNear(d, mx - 40, my - 2, 2) and inkNear(d, mx + 40, my + 2, 2),
        "…its word in the middle of its length, and the line left out under it and a little around")
    check(is(d.canvas_bb, 540, 82, 201, 42, 42) or is(d.canvas_bb, 540, 83, 201, 42, 42) or is(d.canvas_bb, 540, 81, 201, 42, 42),
        "a red line: red " .. says(d.canvas_bb, 540, 82))
    local yes = scene.elements[8]
    local tipx, tipy = yes.x + yes.points[2][1], yes.y + yes.points[2][2]
    local b1x, b1y, b2x, b2y = Shapes.barbs(tipx, tipy, yes.points[2][1] - yes.points[1][1], yes.points[2][2] - yes.points[1][2], 2)
    check(#Shapes.heads(yes) == 0 and not inkNear(d, math.floor(b1x + 0.5), math.floor(b1y + 0.5), 1) and not inkNear(d, math.floor(b2x + 0.5), math.floor(b2y + 0.5), 1)
        and inkNear(d, math.floor(tipx) - 9, math.floor(tipy), 2), "…a line has no head unless an end is marked")
    -- the curved arrow, the line with a head at each end
    check(inkNear(d, 480, 500, 1) and not inkNear(d, 480, 420, 6) and inkNear(d, 400, 480, 2) and not inkNear(d, 400, 460, 4),
        "a curved arrow: one curve through its middle point (not two straight pieces)")
    local heads = Shapes.heads(scene.elements[10])
    check(#heads == 2 and inkNear(d, math.floor(heads[1][3]), math.floor(heads[1][4]), 1) and inkNear(d, math.floor(heads[2][5]), math.floor(heads[2][6]), 1),
        "a line marked at both ends: a head at each")
    -- text on the page, and the highlighter over it
    check(inkIn(d, 320, 250, 500, 275) > 300, "words on the paper (a text element)")
    check(is(d.canvas_bb, 350, 257, 255, 234, 157) and is(d.color_bb, 350, 257, 251, 229, 152) and not inked(d, 350, 257),
        "the highlighter over them: the page multiplied by its yellow at half strength, not ink " .. says(d.canvas_bb, 350, 257))
    local dark = 0
    for x = 320, 500 do if is(d.canvas_bb, x, 263, 0, 0, 0) then dark = dark + 1 end end
    check(dark > 60, "…the words under it as black as they were")
    check(is(d.canvas_bb, 350, 240, 255, 255, 255) and is(d.canvas_bb, 350, 278, 255, 255, 255), "…20 across (its width 2), no wider")
    check(is(d.canvas_bb, 305, 262, 255, 234, 157) and is(d.canvas_bb, 298, 262, 255, 255, 255), "…with a round end, half its width past its first point")
    -- what the part eraser left: straight ends, the gap it made still there
    local cut, rest = scene.elements[13], scene.elements[14]
    local ax, ay = cut.x + cut.points[#cut.points][1], cut.y + cut.points[#cut.points][2]
    local bx = rest.x + rest.points[1][1]
    check(cut.asDrawn == true and inkNear(d, math.floor(ax) - 3, math.floor(ay), 1) and inkIn(d, math.floor(ax) + 2, math.floor(ay) - 12, math.floor(bx) - 2, math.floor(ay) + 12) == 0
        and inkNear(d, math.floor(bx) + 3, math.floor(ay), 2),
        "a pen stroke Memos' part eraser cut: both pieces end straight across, the gap between them empty (" .. math.floor(bx - ax) .. " wide)")
    check(inkIn(d, math.floor(ax) - 6, math.floor(ay) - 12, math.floor(ax) - 4, math.floor(ay) + 12) >= 3 * 9,
        "…as wide at the cut as its points say (0.81 of 14 across for a width of 4)")
    local ha, hb = scene.elements[16], scene.elements[17]
    local hx, hy = ha.x + ha.points[#ha.points][1], ha.y + ha.points[#ha.points][2]
    local hbx = hb.x + hb.points[1][1]
    check(ha.highlight == true and ha.asDrawn == true and is(d.canvas_bb, math.floor(hx) - 3, math.floor(hy), 255, 234, 157)
        and is(d.canvas_bb, math.floor(hx) + 2, math.floor(hy), 255, 255, 255) and is(d.canvas_bb, math.floor(hbx) - 2, math.floor(hy), 255, 255, 255)
        and is(d.canvas_bb, math.floor(hbx) + 3, math.floor(hy), 255, 234, 157),
        "a highlight it cut: the same, the page between the pieces untouched")
    -- the saved picture
    local crop = sk:cropRect()
    local mem = DS.pixels(d.ink_bb, crop, d.color_bb, d.tint_bb)
    local function saved(x, y) local i = ((y - crop.y) * crop.w + (x - crop.x)) * 3; return mem[i], mem[i + 1], mem[i + 2] end
    local function savedIs(x, y, r, g, b) local pr, pg, pb = saved(x, y); return pr == r and pg == g and pb == b end
    check(savedIs(140, 380, 255, 236, 153) and savedIs(432, 40, 211, 249, 216) and savedIs(700, 70, 25, 113, 194) and savedIs(350, 257, 251, 229, 152)
        and savedIs(600, 352, 213, 213, 210) and savedIs(600, 353, 251, 250, 247) and savedIs(700, 445, 26, 26, 26),
        "the picture saved with the drawing shows the same: note, fill, blue outline, highlight, rules, memos' paper and ink")
    check(crop.x <= 40 - 24 + 1 and crop.x + crop.w >= 900 and crop.y + crop.h >= 620, "…all of it (the paper pattern is the page, not a thing with a size)")

    -- a part drawn again (a stroke rubbed out, an Undo): the same pixels as the whole page
    local function snapshot(bb) local out = {}; for y = 570, 640, 3 do for x = 280, 560, 3 do local r, g, bl = rgb(bb, x, y); out[#out + 1] = r * 65536 + g * 256 + bl end end; return table.concat(out, ",") end
    local before_s, before_p, before_i = snapshot(d.canvas_bb), snapshot(d.color_bb), snapshot(d.ink_bb)
    local ok = d:repaintArea({ x0 = 290, y0 = 575, x1 = 550, y1 = 630 }, true)
    check(ok == true and snapshot(d.canvas_bb) == before_s and snapshot(d.color_bb) == before_p and snapshot(d.ink_bb) == before_i,
        "a part of the page drawn again: the highlights in it laid on once, the rules back (the same pixels as before)")
    ok = d:repaintArea({ x0 = 390, y0 = 585, x1 = 450, y1 = 610 }, true)
    check(ok == true and snapshot(d.canvas_bb) == before_s and snapshot(d.color_bb) == before_p,
        "…a part that cuts through a highlight: only that part of it is laid on again")
    check(d:repaintArea({ x0 = 230, y0 = 300, x1 = 245, y1 = 320 }, true) == false and d:repaintArea({ x0 = 362, y0 = 60, x1 = 372, y1 = 70 }, true) == false,
        "…a part with a note's shadow or an arrow's head in it: the whole page instead")
    -- the refresh for new ink
    check(d:inkRefresh() == "fast" and d:inkRefresh({ x0 = 900, y0 = 600, x1 = 910, y1 = 610 }) == "fast",
        "new ink on ruled paper goes on with the refresh that's solid on greys (as on a notepaper), anywhere on the page")
    closeScreen(d, "v3-colour")

    -- the same drawing on a grey screen
    d = screenOf(scene, false)
    check(grey(d.canvas_bb, 140, 380) == 232 and grey(d.canvas_bb, 432, 40) == 233 and grey(d.canvas_bb, 700, 70) == 0 and grey(d.canvas_bb, 350, 257) == 200
        and grey(d.canvas_bb, 600, 352) == 212 and grey(d.canvas_bb, 600, 353) == 255,
        "on a grey screen: fills and rules in their greys, coloured outlines black, the highlight a grey band (" .. grey(d.canvas_bb, 432, 40) .. ")")
    mem = DS.pixels(d.ink_bb, crop, d.color_bb, d.tint_bb)
    check(savedIs(140, 380, 255, 236, 153) and savedIs(700, 70, 25, 113, 194) and savedIs(350, 257, 251, 229, 152), "…and the picture saved from it is in colour all the same")
    closeScreen(d, "v3-grey")
end)()

print("== the drawing screen: version 2 (a step marker), and drawings as they were")
;(function()
    local scene = assert(Drawing.readFile(HERE .. "/media/memos-v2.canvas.png"))
    local step
    for _i, el in ipairs(scene.elements) do if el.step == true then step = el end end
    check(scene.version == 2 and step ~= nil and Shapes.isStep(step) and Shapes.label(step) ~= nil and Shapes.label(step).text == "1", "the version 2 drawing has a step marker, numbered 1")
    local d = screenOf(scene, true)
    local cx, cy = math.floor(step.x + step.width / 2), math.floor(step.y + step.height / 2)
    local fr, fg, fb = Shapes.rgb(step.backgroundColor)
    check(fr ~= nil and is(d.canvas_bb, cx, math.floor(step.y) + 3, fr, fg, fb) and inkIn(d, cx - 8, cy - 10, cx + 8, cy + 10) > 20,
        "a step marker: a filled circle with its number in the middle")
    local note
    for _i, el in ipairs(scene.elements) do if el.id == "retry" then note = el end end
    check(note.note == nil and Shapes.filled(note) and is(d.canvas_bb, 120, 370, Shapes.rgb(note.backgroundColor)),
        "a note made before version 3 has no mark: a filled box, drawn with its fill")
    closeScreen(d, "v2-colour")

    -- a drawing from Memos as it is today (version 1): nothing new on its page
    scene = assert(Drawing.readFile(HERE .. "/media/memos-drawing.canvas.png"))
    d = screenOf(scene, true, 1400, 1400)
    check(scene.version == 1 and d.color_bb == nil and d.tint_bb == nil and d:inkRefresh() == "a2",
        "a version 1 drawing (6 pen strokes, an ellipse, a text): no colours made for its picture, ink goes on as before")
    local n = 0
    for y = 0, 1399, 7 do for x = 0, 1399, 7 do if inked(d, x, y) then n = n + 1 end end end
    check(n > 20, "…and it's drawn")
    closeScreen(d, "v1-colour")
end)()

print("== the drawing screen: labels wrapped and placed; what isn't drawn")
;(function()
    local function shape(t)
        local el = { id = Drawing.randomId(), angle = 0, strokeColor = "#1a1a1a", backgroundColor = "transparent", strokeWidth = 2, opacity = 100,
            isDeleted = false, groupIds = Drawing.list(), boundElements = Drawing.list(), seed = 1, locked = false }
        for k, v in pairs(t) do el[k] = v end
        return el
    end
    local function label(text, t)
        local l = { text = text, fontSize = 20, fontFamily = "sans", textAlign = "center", color = "#1a1a1a" }
        for k, v in pairs(t or {}) do l[k] = v end
        return l
    end
    local scene = Drawing.newScene()
    scene.version = 3
    scene.elements = Drawing.list({
        shape({ type = "rectangle", x = 20, y = 20, width = 200, height = 100, label = label("left", { textAlign = "left" }) }),
        shape({ type = "rectangle", x = 240, y = 20, width = 200, height = 100, label = label("right", { textAlign = "right", color = "#c92a2a" }) }),
        shape({ type = "rectangle", x = 460, y = 20, width = 200, height = 100, strokeColor = "transparent", label = function() end }),
        shape({ type = "ellipse", x = 20, y = 140, width = 200, height = 100, opacity = 0, backgroundColor = "#ff0000", label = label("hidden") }),
        shape({ type = "rectangle", x = 240, y = 140, width = 200, height = 100, backgroundColor = "#0000ff", opacity = 50, strokeWidth = 0 }),
        shape({ type = "line", x = 20, y = 300, width = 400, height = 0, points = Drawing.list({ { 0, 0 }, { 400, 0 } }), strokeWidth = 0,
            label = label("only its words") }),
        shape({ type = "arrow", x = 20, y = 380, width = 400, height = 0, points = Drawing.list({ { 0, 0 }, { 400, 0 } }), endArrowhead = "arrow",
            label = label("a label much too long for one line of twelve text sizes across") }),
        shape({ type = "rectangle", x = 460, y = 140, width = 120, height = 60, roundness = 20, backgroundColor = "#ffd8a8" }),
    })
    TextBox.made = 0
    local d = screenOf(scene, true, 700, 500)
    check(inkIn(d, 28, 58, 68, 82) > 100 and inkIn(d, 100, 58, 212, 82) == 0, "a label set to the left: at the left of its box's room")
    check(inkIn(d, 382, 58, 432, 82) > 100 and inkIn(d, 248, 58, 380, 82) == 0 and is(d.canvas_bb, 385, 70, 201, 42, 42) and is(d.tint_bb, 385, 70, 201, 42, 42),
        "…to the right, in its own colour: at the right, red")
    check(inkIn(d, 455, 15, 665, 125) == 0, "a shape with a transparent outline and a null label: nothing drawn (and nothing breaks)")
    check(inkIn(d, 15, 135, 225, 245) == 0 and is(d.canvas_bb, 120, 190, 255, 255, 255), "a shape at no opacity: nothing of it")
    check(is(d.canvas_bb, 340, 190, 127, 127, 255, 1) and inkIn(d, 236, 136, 444, 244) == 0, "a half see-through fill with no outline: mixed with the page")
    check(inkIn(d, 150, 288, 290, 312) > 200 and inkIn(d, 20, 296, 140, 304) == 0, "a line of width 0: nothing of the line, only its words")
    local lx, ly, ll, lt, lr, lb = inkMiddle(d, 106, 330, 334, 430)
    check(near(lx, 220, 2) and near(ly, 380, 2) and lr - ll <= 240 and lr - ll > 200 and lb - lt > 50 and inkIn(d, 107, 376, 109, 384) == 0
        and inkNear(d, 60, 380, 2) and inkNear(d, 400, 380, 2) and inkNear(d, 100, 380, 2),
        "a long label on an arrow: wrapped at 12 text sizes (240), three lines around the middle of its length, the arrow left out under them")
    check(is(d.canvas_bb, 520, 170, 255, 216, 168) and is(d.canvas_bb, 461, 141, 255, 255, 255) and is(d.canvas_bb, 578, 198, 255, 255, 255) and inkNear(d, 466, 146, 2),
        "a rounded box: its fill and outline follow its corners")
    -- (one widget for each label drawn: the one made to count lines is the one painted)
    check(TextBox.made == 4, "each label's lines are set once (" .. TextBox.made .. " widgets for 4 labels)")
    closeScreen(d, "labels-colour")
end)()

print("== the drawing screen: a drawing it can't read is shown, never written over")
;(function()
    local dir = os.tmpname()
    os.remove(dir)
    os.execute("mkdir -p '" .. dir .. "'")
    local function writeFile(path, data) local f = assert(io.open(path, "wb")); f:write(data); f:close() end
    local function readFile(path) local f = assert(io.open(path, "rb")); local data = f:read("*a"); f:close(); return data end
    local v3 = readFile(HERE .. "/media/memos-v3.canvas.png")
    -- the same drawing as a later version of the format would store it
    local scene = assert(Drawing.readScene(v3))
    scene.version = 4
    local newer = assert(Drawing.withScene(v3, scene))
    writeFile(dir .. "/drawing-20270101-090000.canvas.png", newer)
    writeFile(dir .. "/drawing-20261221-090000.canvas.png", v3)
    writeFile(dir .. "/drawing-20261221-090500.canvas.png", "\137PNG\r\n\26\nnot a picture at all")
    package.loaded["gzreader_memos"] = { filePath = function(att) return att and att.local_path end }

    COLOUR = true
    local canvas = { x = 0, y = 0, w = 1000, h = 700 }
    local saves, handed = 0, nil
    local att = { filename = "drawing-20270101-090000.canvas.png", local_path = dir .. "/drawing-20270101-090000.canvas.png" }
    local d
    d = setmetatable({ canvas = canvas, discs = {}, holes = {}, ox = 0, oy = 0, has_color = true, gone = {}, buttons = {},
        canvas_bb = BB.new(canvas.w, canvas.h, BB.TYPE_BBRGB32), ink_bb = BB.new(canvas.w, canvas.h, BB.TYPE_BB8),
        pages = {
            { att = att, filename = att.filename },                                                   -- 1: from a later version
            { path = dir .. "/drawing-20261221-090000.canvas.png", filename = "drawing-20261221-090000.canvas.png" }, -- 2: version 3
            { path = dir .. "/drawing-20261221-090500.canvas.png", filename = "drawing-20261221-090500.canvas.png" }, -- 3: damaged
            { path = dir .. "/not-there.canvas.png", filename = "not-there.canvas.png" },             -- 4: its file isn't on the Kindle
            { load = function() return nil, "no page" end },                                           -- 5: a page that couldn't be made
        },
        stickerShape = function() end, syncTool = function() end, fitPane = function() end, layoutBar = function() end, setFlyout = function() end,
        keepSoon = function() end, close = function() end, noteMemory = function() end,
        save = function() saves = saves + 1; return { path = dir .. "/saved.png", filename = "saved.png" } end,
        on_done = function(res) handed = res end },
        { __index = function(_t, k) return rawget(DS, k) end })
    local function tick() local list = ticks; ticks = {}; for _i, fn in ipairs(list) do fn() end end

    shown, ticks = {}, {}
    d:showPage(1, true)
    local p = d.pages[1]
    local sk = d.sketch
    check(p.broken == "version-too-high" and sk.read_only == true and #sk.locked == 1 and sk.locked[1].type == "image" and #sk.strokes == 0,
        "a drawing from a later version: its page is the drawing's picture, only to look at")
    check(sk.base.version == 1 and sk.base.files[sk.locked[1].fileId].dataURL:sub(1, 22) == "data:image/png;base64,", "…the picture the drawing was saved as")
    tick()
    check(#shown == 1 and tostring(shown[1].text):find("newer Memos", 1, true) ~= nil and tostring(shown[1].text):find("Update GZreader", 1, true) ~= nil and p.told == true,
        "…and it says why once: made with a newer Memos, update GZreader to draw on it")
    d:showPage(1)
    tick()
    check(#shown == 1, "…not again each time the page is shown")
    check(d:hint():find("can't be changed here", 1, true) ~= nil, "…the line under the name says it's only shown")
    -- nothing changes it
    d:touched()
    check(p.modified == nil and d.changed == nil, "it's never marked as changed")
    shown = {}
    local blocked = 0
    for _i, t in ipairs({ { id = "clear" }, { id = "paper" }, { id = "immich" }, { id = "ask" }, { id = "paste" }, { id = "sel-tidy" }, { sticky_paper = "college" } }) do
        if d:lookOnly(t) then blocked = blocked + 1 end
    end
    check(blocked == 7 and #shown == 7 and not d:lookOnly({ id = "next" }) and not d:lookOnly({ id = "pages" }) and not d:lookOnly({ id = "done" })
        and not d:lookOnly({ id = "delete-page" }),
        "Clear page, Paper, a picture, the pen pal, Paste and Tidy do nothing there and say why; turning pages, Done and Delete page still work")
    check(d:duplicatePage(1) == false and #d.pages == 5, "it isn't copied to a new page (a copy would be a drawing of its picture)")
    local kept = d:keptPages()
    check(#kept == 1 and kept[1].version == 3, "the copy kept while drawing has no stand-in for it (only the drawing beside it, which can be read)")
    -- Done: handed back as it came, whatever happened on its page
    sk.strokes[1] = { points = { { 100, 100 }, { 300, 300 } }, width = 2 } -- (as if something had drawn on it all the same)
    p.modified = true
    d:leaveSheetPage(p)
    check(saves == 0 and p.modified == true, "leaving its page (writing on a PDF) doesn't write it down")
    d:done()
    check(saves == 0 and handed ~= nil and handed[1].att == att and handed[1].path == nil and handed[1].changed == nil and handed[1].removed == nil,
        "Done: the drawing goes back as it came (its attachment, no new file, not changed), never a page made in its place")
    check(readFile(att.local_path) == newer, "…and its file is untouched")
    check(#handed == 4, "…the other pages with it, in their order (one that was never there has nothing to hand on)")

    -- the others
    shown, ticks, d._saving = {}, {}, nil
    -- (with diagnostic logging on, the log says what a drawing held when it was read: counted while page 2 is opened)
    local Log = require("gzreader_log")
    local said, described, describe = {}, 0, Drawing.describe
    Drawing.describe = function(...) described = described + 1; return describe(...) end
    local quiet = Log.info
    Log.enabled, Log.info = true, function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        said[#said + 1] = table.concat(parts, " ")
    end
    local clock = DS.clock
    DS.clock = os.clock -- (with logging on the page's opening is timed: KOReader's clock isn't here)
    d:showPage(2)
    Log.enabled, Log.info, DS.clock = false, quiet, clock
    tick()
    check(d.pages[2].broken == nil and d.sketch.read_only == nil and #d.sketch.strokes == 7 and #shown == 0,
        "a version 3 drawing beside it: opened to draw on, as any other")
    local read_lines = {}
    for _i, line in ipairs(said) do if line:find("drawing: a drawing read:", 1, true) then read_lines[#read_lines + 1] = line end end
    check(#read_lines == 1 and read_lines[1]:find("version 3, 17 elements: 7 freedraw", 1, true) ~= nil
        and read_lines[1]:find("1 sticky notes", 1, true) ~= nil and read_lines[1]:find("paper ruled 32", 1, true) ~= nil,
        "…and the log has what it held, once: its version, its elements by kind, its paper (" .. tostring(read_lines[1]):sub(1, 60) .. "…)")
    d.pages[2].sketch = nil
    d:showPage(2)
    Drawing.describe = describe
    check(described == 1 and #d.sketch.strokes == 7, "…nothing is counted for the log while logging is off")
    -- (Duplicate page: the copy is the same drawing, in the version it was read in, with what Memos wrote as null)
    local as_read = Drawing.encode(d.sketch:scene())
    check(d:duplicatePage(2) == true and #d.pages == 6 and d.pages[3].new == true and d.pages[3].sketch.base.version == 3
        and Drawing.encode(d.pages[3].sketch:scene()) == as_read and as_read:find('"endArrowhead":null', 1, true) ~= nil,
        "…its copy on a new page is the same drawing, still version 3, nulls and all")
    local raises = Drawing.encode
    Drawing.encode = function() error("element 1 (freedraw) isn't one memos would open", 0) end
    local copied = d:duplicatePage(2)
    Drawing.encode = raises
    check(copied == false and #d.pages == 6, "…and a page that can't be put into text isn't copied (nothing stops)")
    table.remove(d.pages, 3)
    d:touched()
    check(d.pages[2].modified == true and d.changed == true, "…and marked as changed when it's written on")
    d:showPage(3)
    tick()
    check(d.pages[3].broken ~= nil and d.sketch.read_only == true and #d.sketch.strokes == 0 and #shown == 1
        and tostring(shown[1].text):find("couldn't be opened", 1, true) ~= nil,
        "a file that isn't a drawing at all (damaged): a page only to look at too, and it says the drawing stays as it is")
    d:showPage(4)
    check(d.pages[4].broken ~= nil and d.sketch.read_only == true, "a drawing whose file isn't on the Kindle: not a blank page to write on (it was, and that was saved over the drawing)")
    d:showPage(5)
    check(d.pages[5].broken == nil and d.sketch.read_only == nil and d.sketch:isEmpty(), "a new page that couldn't be made has no drawing to lose: a blank page, as before")
    saves, handed = 0, nil
    d.pages[2].modified = nil
    d:done()
    check(saves == 0 and handed[2].path == dir .. "/drawing-20261221-090000.canvas.png" and handed[3].path == dir .. "/drawing-20261221-090500.canvas.png"
        and handed[3].changed == nil and readFile(handed[3].path) == "\137PNG\r\n\26\nnot a picture at all",
        "Done again: the damaged file handed back as it is")
    closeScreen(d)
    os.execute("rm -rf '" .. dir .. "'")

    -- the note's editor lets such a drawing through to the drawing screen (it said "isn't on the Kindle yet" and didn't open it)
    local esrc = readFile(PLUGIN .. "/gzreader_noteeditor.lua")
    check(esrc:find("if not scene and not Drawing.unreadable(err) then", 1, true) ~= nil,
        "a note's drawing from a later version opens from the note: as its picture")
end)()

print(string.format("drawshapes: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
