-- The drawing screen's input (gzreader_sketch.lua): finger drawing on touch
-- Kindles; pen-only drawing with palm rejection on pen Kindles (the Scribe);
-- the eraser, undo, clear; the PNG's crop and the memos scene.
--   luajit sketch_test.lua <gzreader.koplugin> <tests lib> [<koreader base>]
local PLUGIN, LIB, KOROOT = arg[1], arg[2], arg[3]
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. (KOROOT and (KOROOT .. "/?.lua;") or "") .. package.path
local HERE = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") or "."

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

-- (LuaJSON stand-in: dkjson, with a null read as LuaJSON reads one, a function, so a drawing's nulls are there to keep)
local dkjson = require("dkjson")
local JSON_NULL = function() end
package.preload["json"] = function()
    return { decode = function(s) local v, _, err = dkjson.decode(s, 1, JSON_NULL); if err then error(err) end; return v end,
        encode = function(v) return dkjson.encode(v) end }
end

package.preload["gettext"] = package.preload["gettext"] or function() return function(t) return t end end
local Sketch = require("gzreader_sketch")
local Drawing = require("gzreader_drawing")

local FINGER, PEN, ERASER = 0, 1, 2
local PEN_SLOT = 4
local CANVAS = { x = 0, y = 100, w = 1000, h = 1300 }

-- input frames, as KOReader's MTSlots
local function finger(slot, x, y) return { slot = slot, id = slot + 10, x = x, y = y, tool = FINGER } end
local function lift(slot, tool) return { slot = slot, id = -1, x = 0, y = 0, tool = tool or FINGER } end
local function pen(x, y, tool) return { slot = PEN_SLOT, id = PEN_SLOT, x = x, y = y, tool = tool or PEN } end
local function hover(x, y, tool) return { slot = PEN_SLOT, id = -1, x = x, y = y, tool = tool or PEN } end
local function penGone() return { slot = PEN_SLOT, id = -1, x = 0, y = 0, tool = FINGER } end

local function run(sk, frames, t0, dt)
    local t, all = t0 or 0, { segments = 0, taps = {}, redraw = false }
    for _i, f in ipairs(frames) do
        local out = sk:frame(f, t)
        all.segments = all.segments + #out.segments
        for _j, tap in ipairs(out.taps) do all.taps[#all.taps + 1] = tap end
        all.redraw = all.redraw or out.redraw
        t = t + (dt or 0.01)
    end
    return all, t
end

print("== which Kindles draw with a pen")
;(function()
    check(Sketch.penDevice({ input = { wacom_protocol = true }, model = "KindleScribe" }), "the Scribe (wacom protocol): a pen Kindle")
    check(Sketch.penDevice({ input = {}, model = "KindleScribe2" }), "…by its model too")
    check(not Sketch.penDevice({ input = {}, model = "KindlePaperWhite3" }), "a Paperwhite 3: a finger Kindle")
    check(not Sketch.penDevice(nil), "no device: no pen")
    local kobo_pens = Sketch.penDevice({ input = {}, model = "Kobo_europa" }) and Sketch.penDevice({ input = {}, model = "Kobo_cadmus" })
        and Sketch.penDevice({ input = {}, model = "Kobo_condor" }) and Sketch.penDevice({ input = {}, model = "Kobo_monza" })
    check(kobo_pens and not Sketch.penDevice({ input = {}, model = "Kobo_io" }) and not Sketch.penDevice({ input = {}, model = "Kobo_spaColour" }),
        "the Kobos with a pen (Elipsa, Sage, Elipsa 2E, Libra Colour): pen devices; a Libra 2 or a Clara Colour: no")
    check(Sketch.perUnitFor(300) == 2 and Sketch.perUnitFor(167) > 1 and Sketch.perUnitFor(100) == 1,
        "2 screen pixels per scene unit at 300 dpi (memos' 2x), never under 1")
    check(Sketch.radiusFor(1, 2) == 2 and Sketch.radiusFor(2, 2) == 3 and Sketch.radiusFor(4, 2) == 6,
        "radius 2 / 3 / 6 px for memos widths 1 / 2 / 4 at 300 dpi (as memos draws them: 0.42 of full width)")
end)()

print("== a finger Kindle (Paperwhite 3)")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    local out = run(sk, { { finger(0, 100, 200) }, { finger(0, 150, 220) }, { finger(0, 150, 220) }, { finger(0, 220, 300) }, { lift(0) } })
    check(#sk.strokes == 1 and #sk.strokes[1].points == 3, "a finger draws one stroke (a repeated point left out)")
    check(out.segments == 3, "each new point gives a segment to paint")
    check(sk.strokes[1].points[1][1] == 100 and sk.strokes[1].points[1][2] == 100, "points relative to the canvas")
    -- a second finger while drawing (after the pinch window): ignored
    run(sk, { { finger(0, 300, 300) }, { finger(1, 600, 600), finger(0, 320, 310) }, { finger(1, 650, 650) }, { lift(1) }, { lift(0) } }, 0, Sketch.PINCH_WINDOW + 0.05)
    check(#sk.strokes == 2 and #sk.strokes[2].points == 2, "a second finger while drawing doesn't draw")
    -- a tap outside the canvas: for the toolbar
    out = run(sk, { { finger(0, 500, 40) }, { finger(0, 505, 45) }, { lift(0) } })
    check(#out.taps == 1 and out.taps[1].x == 500 and out.taps[1].y == 40 and #sk.strokes == 2, "a tap above the canvas goes to the toolbar")
    out = run(sk, { { finger(0, 500, 40) }, { finger(0, 600, 45) }, { lift(0) } })
    check(#out.taps == 0, "a swipe up there isn't a tap")
    out = run(sk, { { finger(0, 500, 40) }, { finger(0, 500, 400) }, { lift(0) } })
    check(#out.taps == 0 and #sk.strokes == 2, "a contact that starts on the toolbar never draws")
end)()

print("== pictures (photos from Immich), as memos' drawing sheet places them")
;(function()
    -- placing: in the middle of what's shown, at most 60 % of it, never enlarged; several fanned out
    local view = { cx = 500, cy = 400, w = 1000, h = 800 }
    local one = Sketch.placePictures({ { w = 1440, h = 1080 } }, view)
    check(math.abs(one[1].w - 600) < 0.01 and math.abs(one[1].h - 450) < 0.01 and one[1].cx == 500 and one[1].cy == 400,
        "a big photo: 60 % of the page shown (here across: 600 of 1000), its shape kept, in its middle")
    local small = Sketch.placePictures({ { w = 200, h = 100 } }, view)
    check(small[1].w == 200 and small[1].h == 100, "a small one: its own size")
    local three = Sketch.placePictures({ { w = 100, h = 100 }, { w = 100, h = 100 }, { w = 100, h = 100 } }, view)
    check(three[1].cx == 500 - Sketch.PICTURE_STEP and three[2].cx == 500 and three[3].cy == 400 + Sketch.PICTURE_STEP,
        "three: fanned out from the middle, a step down and to the right each")
    -- on the page: an image element and its file in the scene; undo takes it off, redo puts it back
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    run(sk, { { finger(0, 100, 200) }, { finger(0, 300, 200) }, { lift(0) } })
    local url = "data:image/jpeg;base64,/9j/AAAA"
    local el = sk:addPicture(url, "image/jpeg", 320, 240, 250, 300, 1700000000000)
    check(el.type == "image" and el.x == 90 and el.y == 180 and el.width == 320 and el.height == 240 and el.locked == false
        and sk.base.files[el.fileId].dataURL == url and sk.base.files[el.fileId].mimeType == "image/jpeg",
        "a picture: an image element centred where asked, its pixels a file of the scene (movable in memos)")
    local scene = sk:scene()
    local kinds = {}
    for _i, e in ipairs(scene.elements) do kinds[#kinds + 1] = e.type end
    local live = Drawing.liveScene and Drawing.liveScene(scene) or scene
    check(table.concat(kinds, ",") == "image,freedraw" and live.files[el.fileId] ~= nil,
        "the drawing as memos keeps it: the picture, the ink drawn before it, the file kept (" .. table.concat(kinds, ",") .. ")")
    local b = sk:bounds()
    check(b and b.w >= 320 * 2 and b.h >= 240 * 2, "the drawing's picture (its crop) takes the picture in")
    check(sk:undo() and #sk:scene().elements == 1 and sk:scene().elements[1].type == "freedraw", "undo: the picture off, the ink left")
    check(sk:redo() and sk:scene().elements[1] == el and #sk:scene().elements == 2, "redo: back")
    -- on a new page with nothing drawn
    local sk2 = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    local el2 = sk2:addPicture(url, "image/jpeg", 100, 50, 0, 0)
    check(sk2.base and #sk2:scene().elements == 1 and sk2:scene().elements[1] == el2, "a blank page: the picture alone")
    -- a page that was in memos: its own pictures stay, the new one goes after
    local old = Drawing.newScene()
    old.elements[1] = { id = "x", type = "image", x = 0, y = 0, width = 10, height = 10, fileId = "f1", locked = true }
    old.files = { f1 = { mimeType = "image/png", dataURL = "data:image/png;base64,AA" } }
    local sk3 = Sketch.fromScene(old, { canvas = CANVAS, per_unit = 2 })
    local el3 = sk3:addPicture(url, "image/jpeg", 10, 10, 50, 50)
    local s3 = sk3:scene()
    check(#s3.elements == 2 and s3.elements[1].id == "x" and s3.elements[2] == el3 and s3.files.f1 and s3.files[el3.fileId],
        "an opened drawing: its own picture first, the new one after, both files kept")
end)()

print("== a pen Kindle (Scribe): only the pen draws")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    local out = run(sk, { { finger(0, 100, 200) }, { finger(0, 300, 400) }, { lift(0) } })
    check(#sk.strokes == 0 and out.segments == 0, "a finger on the canvas draws nothing")
    out = run(sk, { { hover(100, 200) }, { pen(100, 200) }, { pen(140, 260) }, { pen(180, 300) }, { hover(180, 300) }, { penGone() } })
    check(#sk.strokes == 1 and #sk.strokes[1].points == 3 and out.segments == 3, "the pen draws a stroke")
    check(sk.strokes[1].width == 2, "with the chosen width")
    out = run(sk, { { finger(0, 500, 40) }, { lift(0) } }, 10)
    check(#out.taps == 1 and not out.taps[1].pen, "with the pen away, a finger taps the toolbar")
    out = run(sk, { { hover(500, 40) }, { pen(500, 40) }, { hover(500, 40) }, { penGone() } }, 20)
    check(#out.taps == 1 and out.taps[1].pen, "the pen taps the toolbar")
end)()

print("== smooth pen strokes")
;(function()
    local function start(tool, enabled)
        local sk = Sketch.new{ canvas = CANVAS, per_unit = 2, pen_slot = PEN_SLOT }
        sk.smooth_pen, sk.writing, sk.width = enabled, tool, 5
        return sk
    end
    local function arc(sk, sample)
        for _, x in ipairs{ 120, 140 } do sk:frame({ sample(x, 200) }, 1) end
        local out = sk:frame({ sample(156, 212) }, 1.01)
        local tip = out.segments[#out.segments]
        sk:frame({ lift(PEN_SLOT, PEN), lift(0) }, 1.02)
        return sk:live()[1].points, tip
    end
    local sk = start("pen", true)
    local pts, tip = arc(sk, pen)
    check(#pts == 4 and pts[2][1] == 140 and pts[3][1] > 148 and pts[3][2] < 106
        and pts[4][1] == 156 and pts[4][2] == 112, "one extra point bows the chord and keeps every sample")
    check(tip[3] == 156 and tip[4] == 212, "the newest tip is shown in the same frame")
    check(sk:undo() and #sk:live() == 0 and sk:redo() and #sk:live() == 1, "one undo and redo for the curved line")
    local saved = Sketch.fromScene(Drawing.decode(Drawing.encode(sk:scene())), { canvas = CANVAS, per_unit = 2 })
    local pts2 = saved:live()[1].points
    check(#pts2 == 4 and pts2[3][1] - pts2[2][1] > 8, "the curved ink stays editable after saving and reopening")
    local hw = start("pen", true)
    hw.hw = true
    check(#arc(start("pen", false), pen) == 3 and #arc(start("pen", true), function(x,y) return finger(0,x,y) end) == 3
        and #arc(hw, pen) == 3 and #arc(start("highlighter", true), pen) == 3 and #arc(start("shader", true), pen) == 3,
        "off, finger, recognition, highlighter and shader keep their input points")
    local plain = start("pen", true)
    run(plain, { { pen(100, 210) }, { pen(135, 210) }, { pen(170, 210) }, { pen(170, 245) },
        { pen(170, 240) }, { pen(172, 237) }, { pen(340, 175) }, { hover(340, 175) } }, 1)
    check(#plain:live()[1].points == 7, "straight lines, corners, reversals, dense points and jumps stay exact")
    local edge = start("marker", true)
    edge.pageRect = function(s)
        local pad = s:radius(s.width)
        return { x = 0, y = 100 - pad, w = 300, h = 200 }
    end
    run(edge, { { pen(100, 212) }, { pen(116, 200) }, { pen(136, 200) }, { hover(136, 200) } }, 1)
    check(#edge:live()[1].points == 3, "a curve at the top edge stays on the paper")
    local function pressed(x, pressure, tilt)
        local p = pen(x, 300)
        p.pressure, p.tilt_x = pressure, tilt
        return {p}
    end
    local fountain = start("fountain", true)
    fountain:frame(pressed(100, 205), 1)
    local out = fountain:frame(pressed(140, 4095), 1.01)
    local n = #out.segments
    check(n > 1 and n <= 4 and out.segments[1][5] < out.segments[n][5] and out.segments[n][3] == 140,
        "a rapid pressure change tapers with at most three extra points")
    local pencil = start("pencil", true)
    pencil:frame(pressed(100, 300, 0), 1)
    local bits = pencil:frame(pressed(140, 3800, 60), 1.01).segments
    pencil:frame({ hover(140, 300) }, 1.02)
    local points = pencil:live()[1].points
    local same = #bits > 1
    for i, b in ipairs(bits) do
        local p, q = points[i], points[i + 1]
        local grain = Sketch.grainDensity("pencil", (p[3] + q[3]) / 2, (p[4] + q[4]) / 2)
        if b[8] ~= grain or p[3] >= q[3] or p[4] >= q[4] then same = false end
    end
    check(same, "pressure and tilt change gradually with the same pencil grain live and on repaint")
end)()

print("== palm rejection")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    -- the pen hovers, the palm lands on the toolbar: ignored
    local out = run(sk, { { hover(300, 300) }, { finger(0, 500, 40) }, { lift(0) } }, 0)
    check(#out.taps == 0 and sk.stats.palm == 1, "pen hovering: a palm on the toolbar taps nothing")
    -- the palm down first (on the toolbar), then the pen comes: the palm's contact is dropped
    sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    out = run(sk, { { finger(0, 500, 40) }, { hover(300, 300) }, { pen(300, 300) }, { pen(350, 320) }, { finger(0, 501, 41) }, { lift(0) },
        { hover(350, 320) }, { penGone() } }, 0)
    check(#out.taps == 0 and #sk.strokes == 1, "a palm already down when the pen comes: its tap is dropped, the stroke drawn")
    -- writing with the hand resting on the canvas and moving
    sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    run(sk, { { hover(300, 300) }, { pen(300, 300), finger(0, 600, 700) }, { pen(320, 330), finger(0, 620, 720) },
        { pen(360, 350), finger(1, 640, 760) }, { hover(360, 350) }, { lift(0), lift(1) }, { penGone() } }, 0)
    check(#sk.strokes == 1 and #sk.strokes[1].points == 3, "a hand resting and sliding while writing: only the pen's stroke")
    -- just after the pen leaves: still ignored; later: a tap works again
    sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    run(sk, { { hover(300, 300) }, { penGone() } }, 0)
    sk:frame({ finger(0, 500, 40) }, 0.3); sk:frame({ lift(0) }, 0.35)
    local after = sk.stats.palm
    out = run(sk, { { finger(0, 500, 40) }, { lift(0) } }, 2)
    check(after == 1 and #out.taps == 1, "a finger 0.3 s after the pen left: ignored; 2 s after: taps")
    -- the pen's leaving missed: after PEN_TIMEOUT without a word from it, fingers work again
    sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    run(sk, { { hover(300, 300) } }, 0)
    out = run(sk, { { finger(0, 500, 40) }, { lift(0) } }, Sketch.PEN_TIMEOUT + Sketch.PEN_GRACE + 1)
    check(#out.taps == 1, "no word from the pen for a while: it counts as gone")
    -- a finger Kindle has no palm guard
    local f = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    check(f:palmGuard(0) == false, "a finger Kindle never ignores fingers")
end)()

print("== a pull down from the top: the quick panel")
;(function()
    local function pulled(sk, frames)
        local any, taps, t = false, 0, 0
        for _i, f in ipairs(frames) do
            local out = sk:frame(f, t)
            any = any or out.pull == true
            taps = taps + #out.taps
            t = t + 0.01
        end
        return any, taps
    end
    -- a finger Kindle, the top bar shown (it's a hole, 52 px high)
    local sk = Sketch.new{ canvas = { x = 0, y = 0, w = 1000, h = 1400 }, per_unit = 2 }
    sk.holes, sk.pull_zone, sk.pull_distance = { { x = 0, y = 0, w = 1000, h = 52 } }, 52, 60
    local p, taps = pulled(sk, { { finger(0, 500, 20) }, { finger(0, 505, 90) }, { finger(0, 510, 200) }, { lift(0) } })
    check(p and taps == 0 and #sk.strokes == 0, "a finger pulled down from the top bar: the quick panel, no ink, no tap")
    p, taps = pulled(sk, { { finger(0, 500, 20) }, { finger(0, 502, 22) }, { lift(0) } })
    check(not p and taps == 1, "a tap on the top bar is still a tap (its buttons)")
    p = pulled(sk, { { finger(0, 500, 20) }, { finger(0, 700, 60) }, { lift(0) } })
    check(not p, "a drag along the bar isn't a pull")
    p = pulled(sk, { { finger(0, 500, 400) }, { finger(0, 500, 700) }, { lift(0) } })
    check(not p and #sk.strokes == 1, "a stroke down the page draws, as before")
    -- the top bar folded away: only a strip at the very top
    sk.holes, sk.pull_zone = {}, 24
    p = pulled(sk, { { finger(0, 300, 5) }, { finger(0, 300, 150) }, { lift(0) } })
    check(p and #sk.strokes == 1, "folded away: a pull from the top edge still opens it")
    p = pulled(sk, { { finger(0, 300, 40) }, { finger(0, 300, 200) }, { lift(0) } })
    check(not p and #sk.strokes == 2, "…a stroke starting under that strip draws")
    -- a pen Kindle: a finger pulls; the pen on the page still draws, even at the top
    local pk = Sketch.new{ canvas = { x = 0, y = 0, w = 1000, h = 1400 }, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    pk.holes, pk.pull_zone, pk.pull_distance = {}, 24, 60
    p = pulled(pk, { { finger(0, 400, 4) }, { finger(0, 400, 160) }, { lift(0) } })
    check(p and #pk.strokes == 0, "a pen Kindle: a finger pulled down from the top edge opens it")
    p = pulled(pk, { { pen(400, 10) }, { pen(400, 200) }, { hover(400, 200) } })
    check(not p and #pk.strokes == 1, "…the pen there draws")
    check(Sketch.pulledDown(0, 0, 10, 80, 60) and not Sketch.pulledDown(0, 0, 10, 40, 60) and not Sketch.pulledDown(0, 0, 90, 80, 60),
        "far enough down, and more down than across")
end)()

print("== the hand tool; a page opened smaller than full size (a journal's drawing under its prompt)")
;(function()
    local function run_frames(sk, list)
        local any = false
        for i, f in ipairs(list) do any = sk:frame(f, i * 0.4).view or any end
        return any
    end
    -- a page made at full size (930 x 1240 units, 2 pixels a unit) opened in a shorter canvas:
    -- fitted smaller, and that's its view to come back to (a pinch is measured from it)
    local Drawing = require("gzreader_drawing")
    local scene = Drawing.newScene()
    scene.elements[1] = { id = "paper", type = "image", x = 0, y = 0, width = 930, height = 1240, locked = true, fileId = "p" }
    scene.files = { p = { dataURL = "data:image/png;base64,AA" } }
    local opts = { canvas = { x = 0, y = 0, w = 1860, h = 2300 }, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2, max_per_unit = 2 }
    local sk = Sketch.fromScene(scene, opts)
    local fv = sk:fitView()
    check(sk.per_unit < 2 and math.abs(fv.per_unit - sk.per_unit) < 1e-9 and sk:zoom() == 1 and not sk.zoomed,
        "a page that doesn't fit at full size: fitted smaller (" .. string.format("%.2f", sk.per_unit) .. " px a unit), and that's its unzoomed view (zoom 1)")
    check(sk:zoomBy(1.5, 900, 1000, 900, 1000) > 1.4 and sk.zoomed, "…pinched bigger from there")
    local oy = sk.oy
    local moved = run_frames(sk, { { finger(0, 900, 1500) }, { finger(0, 900, 1300) }, { finger(0, 900, 1000) }, { lift(0) } })
    check(moved and sk.oy > oy and #sk.strokes == 0, "…and a finger moves it (a pen Kindle, zoomed in)")
    -- the hand tool: the pen moves the page too, nothing drawn
    sk.tool = "hand"
    oy = sk.oy
    moved = run_frames(sk, { { pen(900, 1600) }, { pen(900, 1400) }, { pen(900, 1200) }, { hover(900, 1200) } })
    check(moved and sk.oy > oy and #sk.strokes == 0, "the hand tool: the pen moves the page, nothing drawn")
    -- not zoomed: a pen Kindle's finger still does nothing
    local nk = Sketch.new{ canvas = { x = 0, y = 0, w = 1000, h = 1400 }, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    local panned = run_frames(nk, { { finger(0, 500, 900) }, { finger(0, 500, 600) }, { lift(0) } })
    check(not panned and #nk.strokes == 0, "the full drawing screen, not zoomed: a finger still does nothing")
end)()

print("== the lasso: choose, move, resize, copy, cut, paste")
;(function()
    local Lasso = require("gzreader_lasso")
    -- its rules
    local square = { { 0, 0 }, { 100, 0 }, { 100, 100 }, { 0, 100 } }
    check(Lasso.inside(square, 50, 50) and not Lasso.inside(square, 150, 50) and not Lasso.inside(square, 50, -1) and not Lasso.inside({ { 0, 0 }, { 5, 5 } }, 1, 1),
        "inside a loop or not (a loop of two points encloses nothing)")
    local horseshoe = { { 0, 0 }, { 100, 0 }, { 100, 100 }, { 70, 100 }, { 70, 30 }, { 30, 30 }, { 30, 100 }, { 0, 100 } }
    check(Lasso.inside(horseshoe, 15, 80) and not Lasso.inside(horseshoe, 50, 80) and Lasso.inside(horseshoe, 50, 15), "…a loop that bends back on itself: the hollow isn't inside")
    local inside_st = { points = { { 20, 20 }, { 40, 40 }, { 60, 60 } } }
    local half_st = { points = { { 90, 50 }, { 110, 50 }, { 130, 50 }, { 150, 50 } } }
    local most_st = { points = { { 50, 50 }, { 70, 50 }, { 90, 50 }, { 110, 50 } } }
    local gone_st = { points = { { 20, 20 }, { 30, 30 } }, gone = true }
    local picked = Lasso.pick({ inside_st, half_st, most_st, gone_st }, square)
    check(#picked == 2 and picked[1] == inside_st and picked[2] == most_st, "a loop chooses the strokes mostly inside it (not one mostly outside, not one rubbed out)")
    local box = { x0 = 100, y0 = 100, x1 = 300, y1 = 200 }
    check(Lasso.hit(box, 102, 98, 20) == "nw" and Lasso.hit(box, 310, 205, 20) == "se" and Lasso.hit(box, 295, 95, 20) == "ne" and Lasso.hit(box, 95, 205, 20) == "sw"
        and Lasso.hit(box, 200, 150, 20) == "inside" and Lasso.hit(box, 400, 150, 20) == nil and Lasso.hit(nil, 1, 1, 20) == nil,
        "a touch on the frame: a corner's handle, inside, or elsewhere")
    local f, ax, ay = Lasso.scaleFor(box, "se", 300, 200, 400, 250)
    check(math.abs(f - 1.5) < 1e-9 and ax == 100 and ay == 100, "the bottom right corner dragged out by half the frame's width: 1.5 times, from the top left corner")
    local f2, ax2, ay2 = Lasso.scaleFor(box, "nw", 100, 100, 150, 125)
    check(math.abs(f2 - 0.75) < 1e-9 and ax2 == 300 and ay2 == 200, "the top left corner dragged in: 0.75 times, from the bottom right corner")
    check(Lasso.scaleFor(box, "se", 300, 200, 105, 105) == Lasso.MIN_SCALE and Lasso.scaleFor(box, "se", 300, 200, 5000, 5000) == Lasso.MAX_SCALE,
        "never under " .. Lasso.MIN_SCALE .. " or over " .. Lasso.MAX_SCALE .. " times in one drag")
    local after = Lasso.boxAfter(box, "se", 0, 0, 1.5, 100, 100)
    check(after.x0 == 100 and after.y0 == 100 and after.x1 == 400 and after.y1 == 250 and Lasso.boxAfter(box, "inside", 10, -5).y0 == 95, "the frame after a drag: scaled from the corner that stays, or moved")

    -- on a pen Kindle, with the pen
    local sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    local oy = CANVAS.y
    -- two strokes near each other and one far away
    run(sk, { { hover(200, 300) }, { pen(200, 300) }, { pen(260, 300) }, { pen(320, 300) }, { hover(320, 300) },
        { pen(200, 360) }, { pen(260, 360) }, { pen(320, 360) }, { hover(320, 360) },
        { pen(700, 900) }, { pen(760, 900) }, { hover(760, 900) }, { penGone() } }, 0)
    check(#sk:live() == 3, "three strokes drawn")
    sk:setTool("lasso")
    local loop_bits, changed = 0, false
    local function lasso(frames, t)
        local res = { taps = {} }
        for i, fr in ipairs(frames) do
            local o = sk:frame(fr, t + i * 0.4)
            loop_bits = loop_bits + #(o.loop or {})
            for k, v in pairs(o) do if k ~= "segments" and k ~= "taps" and v then res[k] = v end end
        end
        return res
    end
    -- a loop around the first two
    local o = lasso({ { hover(150, 250) }, { pen(150, 250) }, { pen(400, 250) }, { pen(400, 420) }, { pen(150, 420) }, { pen(150, 260) }, { hover(150, 260) } }, 10)
    local b = sk:selectionBox()
    check(o.sel_changed and sk.selection and #sk.selection.strokes == 2 and loop_bits >= 4 and #sk:live() == 3 and #sk.history == 3,
        "a loop around two of them: those two chosen (its bits given to draw, nothing drawn on the page, nothing to undo)")
    check(b and b.x0 < 200 and b.x1 > 320 and b.y0 < 300 - oy and b.y1 > 360 - oy and b.y1 < 500 - oy, "…their frame around them both")
    -- dragged from inside the frame: they move, the third stays
    local far = sk:live()[3].points[1][1]
    o = lasso({ { hover(260, 330) }, { pen(260, 330) }, { pen(300, 400) }, { pen(360, 530) }, { hover(360, 530) } }, 20)
    local p1 = sk.selection.strokes[1].points[1]
    check(o.redraw and o.sel_changed and o.area and math.abs(p1[1] - 300) < 1e-6 and math.abs(p1[2] - (300 - oy + 200)) < 1e-6 and sk:live()[3].points[1][1] == far
        and o.area.y0 < 300 - oy and o.area.y1 > 560 - oy,
        "dragged from inside the frame: the two moved as far as the pen went (100 right, 200 down), the other where it was; from where they were to where they are, drawn again")
    check(sk:undo() and math.abs(sk:live()[1].points[1][1] - 200) < 1e-6 and sk.selection == nil, "Undo: back where they were, let go of")
    check(sk:redo() and math.abs(sk:live()[1].points[1][1] - 300) < 1e-6, "Redo: moved again")
    -- chosen again, a corner dragged: bigger, in proportion, from the opposite corner
    lasso({ { hover(250, 440) }, { pen(250, 440) }, { pen(500, 440) }, { pen(500, 620) }, { pen(250, 620) }, { pen(250, 450) }, { hover(250, 450) } }, 30)
    b = sk:selectionBox()
    local w0, h0 = b.x1 - b.x0, b.y1 - b.y0
    local first_before = { sk.selection.strokes[1].points[1][1], sk.selection.strokes[1].points[1][2] }
    lasso({ { hover(b.x1 + CANVAS.x, b.y1 + oy) }, { pen(b.x1 + CANVAS.x, b.y1 + oy) }, { pen(b.x1 + CANVAS.x + w0 / 2, b.y1 + oy + 10) },
        { pen(b.x1 + CANVAS.x + w0, b.y1 + oy + 10) }, { hover(b.x1 + CANVAS.x + w0, b.y1 + oy + 10) } }, 40)
    local first_after = sk.selection.strokes[1].points[1]
    check(math.abs((first_after[1] - b.x0) - 2 * (first_before[1] - b.x0)) < 1e-6 and math.abs((first_after[2] - b.y0) - 2 * (first_before[2] - b.y0)) < 1e-6,
        "the bottom right handle dragged out by the frame's width: twice the size, from the top left corner (" .. string.format("%.0f x %.0f", w0, h0) .. " before)")
    sk:undo()
    -- Copy, a tap on an empty place: Paste offered there; pasted: new strokes, chosen
    lasso({ { hover(250, 440) }, { pen(250, 440) }, { pen(500, 440) }, { pen(500, 620) }, { pen(250, 620) }, { pen(250, 450) }, { hover(250, 450) } }, 50)
    check(sk:lassoCopy() and Lasso.clipboard and #Lasso.clipboard.strokes == 2 and math.abs(Lasso.clipboard.w - 60) < 1e-6 and math.abs(Lasso.clipboard.h - 30) < 1e-6,
        "Copy: the two strokes kept, in the drawing's own units (60 x 30 at 2 pixels a unit)")
    o = lasso({ { hover(900, 200) }, { pen(900, 200) }, { hover(900, 200) } }, 60)
    check(o.sel_changed and sk.selection == nil and not o.paste_at, "a tap elsewhere: lets go of them")
    o = lasso({ { hover(900, 200) }, { pen(900, 200) }, { hover(900, 200) } }, 62)
    check(o.paste_at and o.paste_at.x == 900 and o.paste_at.y == 200, "with something copied, a tap on an empty place: Paste, there")
    local ok, area = sk:lassoPaste(900, 200)
    b = sk:selectionBox()
    check(ok and #sk:live() == 5 and #sk.selection.strokes == 2 and area and math.abs((b.x0 + b.x1) / 2 - 900) < 2 and math.abs((b.y0 + b.y1) / 2 - (200 - oy)) < 2,
        "Paste: two new strokes, their middle where the tap was, chosen (to move into place)")
    check(sk:undo() and #sk:live() == 3, "Undo takes the pasted strokes back")
    -- Cut: gone from the page, kept for Paste; Delete
    lasso({ { hover(250, 440) }, { pen(250, 440) }, { pen(500, 440) }, { pen(500, 620) }, { pen(250, 620) }, { pen(250, 450) }, { hover(250, 450) } }, 70)
    Lasso.clipboard = nil
    local cut, cut_area = sk:lassoCut()
    check(cut and cut_area and #sk:live() == 1 and Lasso.clipboard and sk.selection == nil, "Cut: off the page, kept for Paste")
    check(sk:undo() and #sk:live() == 3, "Undo brings them back")
    lasso({ { hover(250, 440) }, { pen(250, 440) }, { pen(500, 440) }, { pen(500, 620) }, { pen(250, 620) }, { pen(250, 450) }, { hover(250, 450) } }, 80)
    Lasso.clipboard = nil
    check(sk:lassoDelete() and #sk:live() == 1 and Lasso.clipboard == nil, "Delete: off the page, nothing kept")
    sk:undo()
    -- a moved stroke of an opened drawing is written where it is now
    local st1 = sk:live()[1]
    st1.el = { id = "from-memos" }
    lasso({ { hover(250, 440) }, { pen(250, 440) }, { pen(500, 440) }, { pen(500, 620) }, { pen(250, 620) }, { pen(250, 450) }, { hover(250, 450) } }, 90)
    b = sk:selectionBox()
    lasso({ { hover(b.x0 + 20 + CANVAS.x, b.y0 + 20 + oy) }, { pen(b.x0 + 20 + CANVAS.x, b.y0 + 20 + oy) }, { pen(b.x0 + 80 + CANVAS.x, b.y0 + 20 + oy) }, { hover(b.x0 + 80 + CANVAS.x, b.y0 + 20 + oy) } }, 100)
    check(st1.el == nil, "a stroke that came with an opened drawing, moved: saved where it is now (not as it came)")
    check(st1.source ~= nil and st1.source.id == "from-memos", "…from the element it came as (what it is stays with it)")
    check(sk:undo() and st1.el ~= nil and st1.el.id == "from-memos" and st1.source == nil, "…Undo: back where it was, saved as it came again")
    check(sk:redo() and st1.el == nil and st1.source ~= nil and st1.source.id == "from-memos", "…Redo: moved again")
    st1.source = nil
    -- another tool: let go of
    lasso({ { hover(900, 200) }, { pen(900, 200) }, { hover(900, 200) } }, 110)
    lasso({ { hover(350, 440) }, { pen(350, 440) }, { pen(600, 440) }, { pen(600, 620) }, { pen(350, 620) }, { pen(350, 450) }, { hover(350, 450) } }, 120)
    local had = sk.selection ~= nil
    sk:setTool("pen")
    check(had and sk.selection == nil, "another tool taken: nothing chosen any more")
    -- a finger on a pen Kindle doesn't lasso
    sk:setTool("lasso")
    run(sk, { { penGone() }, { finger(0, 150, 250) }, { finger(0, 400, 250) }, { finger(0, 400, 420) }, { finger(0, 150, 420) }, { lift(0) } }, 200, 0.4)
    check(sk.selection == nil, "a finger on a pen Kindle doesn't lasso (fingers don't draw there)")
    Lasso.clipboard = nil
end)()

print("== memos' own strokes (its highlighter, strokes stored as drawn): what they are stays with them")
;(function()
    local Lasso = require("gzreader_lasso")
    -- which tool a stroke from memos was drawn with
    local function tool(t) return Sketch.toolOf(t) end
    check(tool({ highlight = true, opacity = 100 }) == "highlight" and tool({ highlight = true, opacity = 40 }) == "highlight",
        "a stroke memos marks as its highlighter's is one, whatever its opacity (it was guessed a pen or a pencil from that)")
    check(tool({ opacity = 40 }) == "highlighter" and tool({ opacity = 80 }) == "pencil" and tool({ opacity = 100 }) == nil and tool({ highlight = false, opacity = 40 }) == "highlighter",
        "without the mark: guessed from how see-through it is, as before")
    check(tool({ customData = { gzTool = "highlighter" }, opacity = 35 }) == "highlighter" and tool({ customData = { gzTool = "pencil" }, highlight = true }) == "pencil"
        and tool({ customData = { gzTool = "pen" }, opacity = 40 }) == nil,
        "a stroke drawn here says its own tool, which comes first")
    check(tool({ asDrawn = true }) == "drawn" and tool({ asDrawn = true, customData = { gzTool = "pen" } }) == "drawn"
        and tool({ asDrawn = true, customData = { gzTool = "marker" } }) == "marker" and tool({ asDrawn = true, highlight = true }) == "highlight"
        and tool({ asDrawn = false }) == nil and tool(nil) == nil and tool({ asDrawn = function() end }) == nil,
        "a pen's line memos stored as drawn (what its eraser left of one): drawn as stored; another tool's keeps its tool")
    check(Sketch.TOOL_STYLE.highlight == nil and Sketch.TOOL_STYLE.drawn == nil and Sketch.toolStyle("highlight") == Sketch.MEMOS_STYLE.highlight
        and Sketch.toolStyle("drawn").scale == 1 and Sketch.toolStyle("no such tool") == Sketch.TOOL_STYLE.pen,
        "they aren't tools to take in hand (kept apart from the tools' styles)")
    -- as wide as memos draws them
    check(Sketch.radiusFor(Sketch.widthAcross(20), 2) == 20 and Sketch.radiusFor(Sketch.widthAcross(12), 2) == 12 and Sketch.radiusFor(Sketch.widthAcross(36), 1) == 18
        and Sketch.radiusFor(Sketch.widthAcross(14), 2) == 14,
        "a width for a line of a given size across: half of it, in pixels, to each side")
    check(Sketch.toolRadius("highlight", 20, 1) == 20 and Sketch.toolRadius("highlight", 20, 0.5) == 10 and Sketch.toolRadius("drawn", 14, 0.81) == 11
        and Sketch.toolRadius("drawn", 14, 0) == 1 and Sketch.toolRadius("highlight", 20) == 20,
        "…and at each point the share of it the point says")

    local scene = assert(Drawing.readFile(HERE .. "/media/memos-v3.canvas.png"))
    local original = Drawing.encode(scene)
    local PAGE = { x = 0, y = 100, w = 1900, h = 1400 }
    local sk = Sketch.fromScene(scene, { canvas = PAGE, per_unit = 2, pen_only = true, pen_slot = PEN_SLOT })
    local kinds = {}
    for _i, st in ipairs(sk.strokes) do kinds[st.kind or "pen"] = (kinds[st.kind or "pen"] or 0) + 1 end
    check(sk.per_unit == 2 and #sk.strokes == 7 and kinds.pen == 2 and kinds.drawn == 2 and kinds.highlight == 3 and #sk.locked == 9 and #sk:liveTexts() == 1,
        "a version 3 drawing opened: 2 pen strokes, 2 stored as drawn, 3 of memos' highlighter; its shapes kept as they are")
    check(Drawing.encode(sk:scene()) == original and original:find('"endArrowhead":null', 1, true) ~= nil and original:find('"startBinding":null', 1, true) ~= nil
        and original:find('"note":null', 1, true) ~= nil, "…and written back untouched as it was read, with what memos wrote as null")
    local hl, cut_hl, cut_pen
    for _i, st in ipairs(sk.strokes) do
        if st.kind == "highlight" and st.el.asDrawn ~= true then hl = st end
        if st.kind == "highlight" and st.el.asDrawn == true then cut_hl = cut_hl or st end
        if st.kind == "drawn" then cut_pen = cut_pen or st end
    end
    check(sk:radius(hl.width) == 20 and hl.points[1][3] == 1 and hl.points[#hl.points][3] == 1 and hl.color == "#ffd43b",
        "its highlighter: 20 across for a width of 2 (40 pixels at 2 a unit), one width all along whatever the points' pressures")
    check(sk:radius(cut_hl.width) == 20 and cut_hl.points[1][3] == 0 and cut_hl.points[#cut_hl.points][3] == 1,
        "a highlight stored as drawn: as wide at each point as the point says (its round end, its straight cut)")
    check(sk:radius(cut_pen.width) == 14 and cut_pen.points[1][3] == 0 and math.abs(cut_pen.points[#cut_pen.points][3] - 0.81) < 1e-9 and cut_pen.color == nil,
        "a pen stroke stored as drawn: 14 across at full width for a width of 4, by its points")
    local b = sk:strokeBox(hl)
    local hx, hy = sk:toCanvas(310, 262)
    check(b.x0 <= hx - 20 and b.y0 <= hy - 20 and b.y1 >= hy + 20, "its box on the page takes in its whole width (to draw it again, to rub it out)")
    check(Drawing.encode(sk:scene()) == original, "nothing changed: the same scene goes back, exactly")

    -- moved with the lasso: still a highlight
    sk:setTool("lasso")
    local function frames(list, t) for i, fr in ipairs(list) do sk:frame(fr, t + i * 0.4) end end
    local x0, y0 = b.x0 - 10, b.y0 - 10 + PAGE.y
    local x1, y1 = b.x1 + 10, b.y1 + 10 + PAGE.y
    frames({ { hover(x0, y0) }, { pen(x0, y0) }, { pen(x1, y0) }, { pen(x1, y1) }, { pen(x0, y1) }, { pen(x0, y0 + 4) }, { hover(x0, y0 + 4) } }, 10)
    check(sk.selection and #sk.selection.strokes == 1 and sk.selection.strokes[1] == hl, "a loop around the highlight over the words: it's chosen (the words under it aren't a stroke)")
    local el = hl.el
    local mx, my = (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2 + PAGE.y
    frames({ { hover(mx, my) }, { pen(mx, my) }, { pen(mx + 100, my + 60) }, { hover(mx + 100, my + 60) } }, 20)
    check(hl.el == nil and hl.source == el and hl.kind == "highlight", "moved: no longer where its element has it, still what it was")
    local out = sk:scene()
    local moved, at
    for i, e in ipairs(out.elements) do if e.id == el.id then moved, at = e, i end end
    local was
    for i, e in ipairs(scene.elements) do if e == el then was = i end end
    check(moved ~= nil and moved ~= el and moved.highlight == true and moved.asDrawn == false and moved.strokeColor == "#ffd43b" and moved.strokeWidth == 2
        and moved.simulatePressure == true and moved.opacity == 100,
        "a moved highlight is written as a highlight: its mark, colour, width and opacity as memos made them")
    check(math.abs(moved.x - (el.x + 50)) < 0.02 and math.abs(moved.y - (el.y + 30)) < 0.02 and moved.width == el.width and #moved.points == #el.points
        and moved.points[2][1] == el.points[2][1] and moved.points[2][3] == el.points[2][3],
        "…where it is now (50 right, 30 down in the drawing's units), its points as they were")
    check(at == was and #out.elements == #scene.elements and out.version == 3 and Drawing.validElement(moved),
        "…in its own place among the elements, with its own id; the drawing still version 3")
    local others = true
    for i, e in ipairs(out.elements) do if i ~= at and e ~= scene.elements[i] then others = false end end
    check(others and el.x == 310, "…every other element is memos' own, untouched (and so is the element it was read from)")
    check(Drawing.decode(Drawing.encode(out)) ~= nil, "…and the scene is one memos opens")
    -- resized: the same
    b = sk:selectionBox()
    frames({ { hover(b.x1, b.y1 + PAGE.y) }, { pen(b.x1, b.y1 + PAGE.y) }, { pen(b.x1 + 60, b.y1 + PAGE.y + 20) }, { hover(b.x1 + 60, b.y1 + PAGE.y + 20) } }, 30)
    out = sk:scene()
    local bigger
    for _i, e in ipairs(out.elements) do if e.id == el.id then bigger = e end end
    check(bigger and bigger.highlight == true and bigger.width > el.width + 5 and bigger.strokeWidth == 2, "resized: longer, and still a highlight of its width")
    check(sk:undo() and sk:undo() and hl.el == el and hl.source == nil and Drawing.encode(sk:scene()) == original,
        "Undo, twice: back where it was, and the scene exactly as it was read again")
    check(sk:redo() and hl.el == nil and hl.source == el, "Redo: moved again, still written from its element")
    sk:undo()

    -- copied and pasted: a second highlight; cut and pasted: the same one, elsewhere
    frames({ { hover(60, 60 + PAGE.y) }, { pen(60, 60 + PAGE.y) }, { hover(60, 60 + PAGE.y) } }, 40) -- (a tap elsewhere: let go)
    frames({ { hover(x0, y0) }, { pen(x0, y0) }, { pen(x1, y0) }, { pen(x1, y1) }, { pen(x0, y1) }, { pen(x0, y0 + 4) }, { hover(x0, y0 + 4) } }, 50)
    Lasso.clipboard = nil
    check(sk:lassoCopy() and Lasso.clipboard and Lasso.clipboard.strokes[1].source == el and Lasso.clipboard.strokes[1].kind == "highlight",
        "copied: what it is goes with the copy")
    check(sk:lassoPaste(1500, 1200), "pasted")
    out = sk:scene()
    local copy = out.elements[#out.elements]
    check(#out.elements == #scene.elements + 1 and copy.highlight == true and copy.id ~= el.id and #copy.id == 10 and copy.strokeColor == "#ffd43b"
        and out.elements[was] == el and #copy.boundElements == 0,
        "a pasted copy is a highlight too: a new element with its own id, over the rest; the first still in its place")
    check(Drawing.decode(Drawing.encode(out)) ~= nil, "…in a scene memos opens")
    sk:undo()
    frames({ { hover(60, 60 + PAGE.y) }, { pen(60, 60 + PAGE.y) }, { hover(60, 60 + PAGE.y) } }, 60)
    frames({ { hover(x0, y0) }, { pen(x0, y0) }, { pen(x1, y0) }, { pen(x1, y1) }, { pen(x0, y1) }, { pen(x0, y0 + 4) }, { hover(x0, y0 + 4) } }, 70)
    check(sk:lassoCut() and sk:lassoPaste(1500, 1200) and sk:lassoPaste(1500, 600), "cut, and pasted twice")
    out = sk:scene()
    local same_id, n_hl = 0, 0
    for i, e in ipairs(out.elements) do
        if e.id == el.id then same_id = same_id + 1; at = i end
        if e.highlight == true then n_hl = n_hl + 1 end
    end
    check(#out.elements == #scene.elements + 1 and same_id == 1 and at == was and out.elements[was + 1].highlight == true and out.elements[was + 1].id ~= el.id
        and n_hl == 4, "cut and pasted: the first copy takes its element's place and id (as a move), the second follows it with an id of its own")
    sk:undo(); sk:undo(); sk:undo()
    check(Drawing.encode(sk:scene()) == original, "…all taken back: the scene as it was read")

    -- pasted into another drawing (a new one, made here: version 1)
    local other = Sketch.new{ canvas = PAGE, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    other:setTool("lasso")
    check(other:lassoPaste(400, 400), "pasted into a new drawing")
    out = other:scene()
    check(#out.elements == 1 and out.elements[1].highlight == true and out.elements[1].strokeColor == "#ffd43b" and out.elements[1].id ~= el.id
        and out.version == 1 and (out.elements[1].customData == nil or out.elements[1].customData.gzTool == nil),
        "…a highlight there too, never written as a tool of ours; the new drawing stays version 1")
    local again = Sketch.fromScene(Drawing.decode(Drawing.encode(out)), { canvas = PAGE, per_unit = 2 })
    check(#again.strokes == 1 and again.strokes[1].kind == "highlight" and again:radius(again.strokes[1].width) == 20,
        "…and read back as one, as wide")
    Lasso.clipboard = nil

    -- one of them with nothing to go by (it can't be, by any way to one): still written as what it is
    local lost = Sketch.new{ canvas = PAGE, per_unit = 2 }
    lost.strokes[1] = { points = { { 100, 100, 1 }, { 300, 100, 1 } }, width = Sketch.widthAcross(36), color = "#ffd43b", kind = "highlight" }
    lost.strokes[2] = { points = { { 100, 300, 0.5 }, { 300, 300, 1 } }, width = Sketch.widthAcross(8), kind = "drawn" }
    out = lost:scene()
    check(#out.elements == 2 and out.elements[1].highlight == true and out.elements[1].strokeWidth == 4 and out.elements[1].customData == nil
        and out.elements[2].asDrawn == true and out.elements[2].strokeWidth == 2 and out.elements[2].simulatePressure == false
        and out.elements[2].points[1][3] == 0.5 and Drawing.validElement(out.elements[1]) and Drawing.validElement(out.elements[2]),
        "a stroke of memos' own that lost its element: written as a highlight (or as drawn) of its width, not as a tool memos doesn't know")
    -- what a stroke was given after it left its element goes with it (the pen pal's mark, in a build that has one)
    hl.ask = "memo-7"
    hl.source, hl.el = el, nil
    out = sk:scene()
    for _i, e in ipairs(out.elements) do if e.id == el.id then moved = e end end
    check(moved.customData ~= nil and moved.customData.gzAsked == "memo-7" and el.customData == nil, "a mark put on a stroke after it was moved is written with it (not on the element it was read from)")
    hl.ask, hl.el, hl.source = nil, el, nil

    -- Tidy on writing that came with a drawing: saved where it's tidied to (it was saved where it came)
    ;(function()
        local Tidy = require("gzreader_tidy")
        local written = Drawing.newScene()
        for w = 0, 5 do
            local pts = {}
            for i = 0, 10 do pts[#pts + 1] = { 100 + w * 80 + i * 5, 200 + w * 9 + ((i % 2 == 0) and 0 or 18) } end
            Drawing.addStroke(written, pts, { width = 2, color = "#c92a2a" })
        end
        local tsk = Sketch.fromScene(Drawing.decode(Drawing.encode(written)), { canvas = PAGE, per_unit = 2 })
        local as_read = Drawing.encode(tsk:scene())
        local first = tsk.strokes[1].el
        local tidied = Tidy.apply(tsk, tsk.strokes)
        local now = tsk:scene()
        check(tidied and Drawing.encode(now) ~= as_read and #now.elements == 6 and now.elements[1].id == first.id and now.elements[1].strokeColor == "#c92a2a"
            and now.elements[6].y ~= tsk.base.elements[6].y,
            "Tidy on writing that came with an opened drawing: written where it was tidied to, each stroke still its element (id, colour)")
        check(tsk:undo() and Drawing.encode(tsk:scene()) == as_read and tsk.strokes[1].el == first, "…Undo: the drawing as it was read")
        check(tsk:redo() and Drawing.encode(tsk:scene()) ~= as_read and tsk.strokes[1].el == nil, "…Redo: tidied again")
    end)()

    -- a page only to look at: nothing draws on it, whatever tool is in hand
    local look = Sketch.fromScene(Drawing.pictureScene(io.open(HERE .. "/media/memos-v3.canvas.png", "rb"):read("*a"), require("gzreader_b64").encode),
        { canvas = PAGE, per_unit = 2, pen_only = true, pen_slot = PEN_SLOT })
    look.read_only = true
    check(#look.locked == 1 and look.locked[1].type == "image" and #look.strokes == 0, "a drawing shown as its picture: one picture, nothing to change")
    for _i, name in ipairs({ "pen", "highlighter", "eraser", "lasso", "text", "sticker", "shape" }) do
        look:setTool(name)
        local o = run(look, { { hover(300, 500) }, { pen(300, 500) }, { pen(380, 560) }, { pen(460, 520) }, { hover(460, 520) }, { penGone() } }, 100 + _i * 10)
        check(#look.strokes == 0 and #look:liveTexts() == 0 and #look.locked == 1 and #look.history == 0 and o.segments == 0 and look.selection == nil,
            "…the pen with the " .. name .. " in hand: nothing drawn, chosen, rubbed out or put down")
    end
end)()

print("== pictures with the lasso: placed chosen, moved, resized, copied, deleted")
;(function()
    local Lasso = require("gzreader_lasso")
    Lasso.clipboard = nil
    local sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    local cx0, cy0 = CANVAS.x, CANVAS.y
    local function lasso(frames, t)
        local res = {}
        for i, fr in ipairs(frames) do
            local o = sk:frame(fr, t + i * 0.4)
            for k, v in pairs(o) do if k ~= "segments" and k ~= "taps" and v then res[k] = v end end
        end
        return res
    end
    local function near(a, b) return math.abs(a - b) < 1e-6 end
    -- a picture 100 x 50 (scene units) with its middle at (200, 200): on the canvas 300..500 across, 350..450 down
    local pic = sk:addPicture("data:image/png;base64,AAAA", "image/png", 100, 50, 200, 200)
    -- the page's paper: a picture too, but never chosen
    local paper = { type = "image", x = 0, y = 0, width = 800, height = 1000, locked = true, fileId = "paper" }
    table.insert(sk.locked, 1, paper)
    check(sk:selectPictures({ pic }) and sk.tool == "lasso" and sk.selection.pictures[1] == pic, "a picture just put on the page: chosen with the lasso")
    local b = sk:selectionBox()
    check(b and b.x0 <= 300 and b.x0 > 280 and b.x1 >= 500 and b.y0 <= 350 and b.y1 >= 450 and b.y1 < 470, "…its frame around it")
    -- dragged from inside: moved as far as the pen went
    local o = lasso({ { hover(400 + cx0, 400 + cy0) }, { pen(400 + cx0, 400 + cy0) }, { pen(450 + cx0, 430 + cy0) }, { pen(500 + cx0, 460 + cy0) }, { hover(500 + cx0, 460 + cy0) } }, 10)
    check(o.redraw and o.area and near(pic.x, 200) and near(pic.y, 205) and near(pic.width, 100) and o.area.y0 <= 350 and o.area.y1 >= 510,
        "dragged 100 right and 60 down (pixels, 2 a unit): the picture 50 and 30 units on, its old and new place drawn again (" .. pic.x .. ", " .. pic.y .. ")")
    check(sk:undo() and near(pic.x, 150) and near(pic.y, 175) and sk:redo() and near(pic.x, 200), "Undo: back where it was; Redo: moved again")
    -- a corner: bigger, in proportion, from the opposite corner
    sk:selectPictures({ pic })
    b = sk:selectionBox()
    local pad = sk.lasso_pad or 0
    local bx1, by1 = b.x1 - pad, b.y1 - pad
    lasso({ { hover(bx1 + cx0, by1 + cy0) }, { pen(bx1 + cx0, by1 + cy0) }, { pen(bx1 + 100 + cx0, by1 + cy0) }, { pen(bx1 + 200 + cx0, by1 + 10 + cy0) },
        { hover(bx1 + 200 + cx0, by1 + 10 + cy0) } }, 20)
    check(near(pic.width, 200) and near(pic.height, 100) and near(pic.x, 200) and near(pic.y, 205),
        "the bottom right handle dragged out by its width: twice the size, its top left corner where it was (" .. pic.width .. " x " .. pic.height .. ")")
    check(sk:undo() and near(pic.width, 100) and near(pic.height, 50), "Undo: its size back")
    check(pic.version and pic.version > 1, "moved or resized: Memos is told it changed (its version)")
    -- a loop round its middle chooses it (not the paper under everything)
    lasso({ { hover(900 + cx0, 900 + cy0) }, { pen(900 + cx0, 900 + cy0) }, { hover(900 + cx0, 900 + cy0) } }, 30)
    local pb = sk:pictureBox(pic)
    local mx, my = (pb.x0 + pb.x1) / 2, (pb.y0 + pb.y1) / 2
    local sel_o = lasso({ { hover(mx - 60 + cx0, my - 40 + cy0) }, { pen(mx - 60 + cx0, my - 40 + cy0) }, { pen(mx + 60 + cx0, my - 40 + cy0) }, { pen(mx + 60 + cx0, my + 40 + cy0) },
        { pen(mx - 60 + cx0, my + 40 + cy0) }, { pen(mx - 60 + cx0, my - 30 + cy0) }, { hover(mx - 60 + cx0, my - 30 + cy0) } }, 40)
    check(sel_o.sel_changed and sk.selection and #sk.selection.pictures == 1 and sk.selection.pictures[1] == pic and #sk.selection.strokes == 0,
        "a loop round the picture's middle: the picture chosen, not the paper")
    -- copied and pasted: a new picture, chosen; Undo takes it away
    check(sk:lassoCopy() and Lasso.clipboard and #Lasso.clipboard.pictures == 1 and near(Lasso.clipboard.w, 100), "Copy: the picture kept, at its size")
    local n0 = #sk.locked
    local ok = sk:lassoPaste(700 + cx0, 300 + cy0)
    local new = sk.selection and sk.selection.pictures and sk.selection.pictures[1]
    check(ok and new and new ~= pic and #sk.locked == n0 + 1 and near(new.width, 100) and near(new.x + 50, 350) and near(new.y + 25, 150)
        and sk.base.files[new.fileId] and sk.base.files[new.fileId].dataURL == "data:image/png;base64,AAAA",
        "Paste: a new picture, its middle where the tap was, chosen")
    check(sk:undo() and #sk.locked == n0, "Undo takes the pasted picture back")
    -- deleted, and back
    sk:selectPictures({ pic })
    check(sk:lassoDelete() and #sk:movablePictures() == 0, "Delete: the picture off the page")
    local in_scene = false
    for _i, el in ipairs(sk.base.elements) do if el == pic then in_scene = true end end
    check(not in_scene and sk:undo() and #sk:movablePictures() == 1, "…not saved with the drawing; Undo brings it back")
    Lasso.clipboard = nil
end)()

print("== pinch to zoom")
;(function()
    local W, H = CANVAS.w, CANVAS.h
    local function pinch(sk, a0, b0, a1, b1, t0, ta)
        return run(sk, { { finger(0, a0[1], a0[2]) }, { finger(0, a0[1], a0[2]), finger(1, b0[1], b0[2]) },
            { finger(0, a1[1], a1[2]), finger(1, b1[1], b1[2]) }, { lift(1) }, { lift(0) } }, t0 or 0, ta or 0.05)
    end
    -- a finger Kindle: a stroke, then two fingers apart from the middle
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    run(sk, { { finger(0, 200, 300) }, { finger(0, 300, 300) }, { lift(0) } })
    local before = { sk.strokes[1].points[1][1], sk.strokes[1].points[1][2] }
    local sx, sy = sk:toScene(before[1], before[2])
    local out = pinch(sk, { 400, 500 }, { 500, 500 }, { 350, 500 }, { 550, 500 }, 10)
    check(out.redraw and math.abs(sk:zoom() - 2) < 0.01 and sk.zoomed and #sk.strokes == 1,
        "two fingers spread twice as far: the page twice as big (the stroke kept, no stroke from the fingers)")
    local ax, ay = sk:toScene(sk.strokes[1].points[1][1], sk.strokes[1].points[1][2])
    check(math.abs(ax - sx) < 0.01 and math.abs(ay - sy) < 0.01 and sk.strokes[1].points[1][1] ~= before[1],
        "…the stroke is in the same place on the page, bigger on the screen")
    check(math.abs(sk:radius(2) - Sketch.radiusFor(2, 4)) < 0.01, "…and drawn thicker (the pen's width is the page's)")
    -- a point's own weight (a pen's pressure) goes with it through a zoom
    sk.strokes[1].points[1][3] = 0.7
    sk:zoomBy(1.5, 100, 100, 100, 100)
    local kept = sk.strokes[1].points[1][3] == 0.7
    sk:unzoom()
    check(kept and sk.strokes[1].points[1][3] == 0.7, "…a point's pressure weight kept through zooming in and out")
    sk:zoomBy(2, 0, 0, 0, 0)
    -- a stroke drawn while zoomed: the right size on the page
    run(sk, { { finger(0, 100, 100) }, { finger(0, 300, 100) }, { lift(0) } }, 20)
    local p1x = sk:toScene(100, 100)
    local p2x = sk:toScene(300, 100)
    check(#sk.strokes == 2 and math.abs((p2x - p1x) - 50) < 0.01, "a stroke of 200 px at 2x is 50 units long on the page (100 at 1x)")
    -- pinched in again: back to the fitted page
    pinch(sk, { 300, 500 }, { 700, 500 }, { 450, 500 }, { 550, 500 }, 30)
    check(not sk.zoomed and sk:zoom() == 1 and math.abs(sk:toScene(before[1], before[2]) - sx) < 0.01
        and sk.strokes[1].points[1][1] == before[1], "pinched in: back to the page as it fits (never smaller)")
    -- at most MAX_ZOOM
    pinch(sk, { 480, 500 }, { 520, 500 }, { 100, 500 }, { 900, 500 }, 40)
    check(math.abs(sk:zoom() - Sketch.MAX_ZOOM) < 0.01, "at most " .. Sketch.MAX_ZOOM .. "x")
    -- two fingers dragged while zoomed: moved, not zoomed; never past the page's edge
    local z, ox = sk:zoom(), sk.ox
    pinch(sk, { 400, 500 }, { 500, 500 }, { 300, 500 }, { 400, 500 }, 50)
    check(sk:zoom() == z and sk.ox > ox, "two fingers dragged left while zoomed: the page moves, same size")
    pinch(sk, { 400, 500 }, { 500, 500 }, { 400 + 3000, 500 }, { 500 + 3000, 500 }, 60)
    local f = sk:fitView()
    check(math.abs(sk.ox - f.ox) < 0.01, "…dragged far: stops at the page's edge")
    -- unzoom (before saving)
    check(sk:unzoom() and not sk.zoomed and sk.per_unit == f.per_unit and not sk:unzoom(), "unzoom: the fitted page again (once)")
    -- two fingers resting (not moving): nothing
    out = pinch(sk, { 400, 500 }, { 500, 500 }, { 402, 500 }, { 501, 500 }, 70)
    check(not out.zoom and not sk.zoomed, "two fingers resting, not moving: nothing")
    -- a second finger after the pinch window: no pinch, the stroke is drawn
    local n = #sk.strokes
    pinch(sk, { 400, 500 }, { 500, 500 }, { 350, 600 }, { 550, 500 }, 80, Sketch.PINCH_WINDOW + 0.1)
    check(not sk.zoomed and #sk.strokes == n + 1, "a second finger later than " .. Sketch.PINCH_WINDOW .. " s: no zoom, the first finger's stroke kept")
    -- a pen Kindle: two fingers zoom when the pen is away; a hand (3 contacts) or the pen near: no
    local pk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    pinch(pk, { 400, 500 }, { 500, 500 }, { 350, 500 }, { 550, 500 }, 100)
    check(math.abs(pk:zoom() - 2) < 0.01 and #pk.strokes == 0, "a pen Kindle: two fingers spread: zoomed (fingers still never draw)")
    pk:unzoom()
    run(pk, { { finger(0, 400, 500) }, { finger(0, 400, 500), finger(1, 500, 500) }, { finger(0, 400, 500), finger(1, 500, 500), finger(2, 600, 700) },
        { finger(0, 300, 500), finger(1, 700, 500), finger(2, 600, 700) }, { lift(0), lift(1), lift(2) } }, 110)
    check(not pk.zoomed, "…a hand (a third contact): no zoom")
    run(pk, { { hover(100, 100) } }, 120)
    pinch(pk, { 400, 500 }, { 500, 500 }, { 350, 500 }, { 550, 500 }, 120.1)
    check(not pk.zoomed, "…the pen near the screen: fingers are a palm, no zoom")
    run(pk, { { penGone() } }, 121)
    pinch(pk, { 400, 500 }, { 500, 500 }, { 350, 500 }, { 550, 500 }, 125, Sketch.PINCH_PAIR + 0.1)
    check(not pk.zoomed, "…two fingers landing " .. Sketch.PINCH_PAIR .. " s apart: no zoom")
    -- a pinch's steps are a quick look; the fingers lifting asks for the page drawn properly (view_final)
    do
        local vk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
        local outs = {}
        local frames = { { finger(0, 400, 500) }, { finger(0, 400, 500), finger(1, 500, 500) },
            { finger(0, 380, 500), finger(1, 520, 500) }, { finger(0, 350, 500), finger(1, 550, 500) }, { lift(1) }, { lift(0) } }
        local t = 200
        for i, f in ipairs(frames) do outs[#outs + 1] = vk:frame(f, t); t = t + (i == 1 and 0.05 or 0.4) end
        local steps, final_at = 0, nil
        for i, o in ipairs(outs) do
            if o.view and not o.view_final then steps = steps + 1 end
            if o.view_final then final_at = i end
        end
        check(steps >= 1 and final_at == 5 and outs[5].redraw and outs[5].view, "a pinch: its steps only move the view (" .. steps
            .. "), the fingers lifting asks once for the page drawn properly")
        -- a finger moving a zoomed page (a pen Kindle): the same, at its lift
        local pz = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
        pz:zoomBy(2, 500, 500, 500, 500)
        local po = {}
        t = 300
        for _i, f in ipairs({ { finger(0, 500, 500) }, { finger(0, 400, 500) }, { finger(0, 300, 500) }, { lift(0) } }) do po[#po + 1] = pz:frame(f, t); t = t + 0.4 end
        check(po[2].view and not po[2].view_final and po[4].view_final and po[4].redraw, "a finger moving a zoomed page: the same, drawn properly when it lifts")
    end
    -- zoomed, the page kept for the PNG: the scene doesn't change with the view
    local zk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    run(zk, { { finger(0, 200, 300) }, { finger(0, 300, 300) }, { lift(0) } })
    local s1 = zk:scene().elements[1]
    pinch(zk, { 400, 500 }, { 500, 500 }, { 300, 500 }, { 600, 500 }, 10)
    local s2 = zk:scene().elements[1]
    check(math.abs(s1.x - s2.x) < 0.01 and math.abs(s1.y - s2.y) < 0.01 and #s1.points == #s2.points,
        "the drawing saved is the same zoomed or not")
    -- a zoom or a pan moves each point in place (no new table for every point at every step), to
    -- exactly the numbers setView gave before (a twin page moved the old way), and saves the same
    local function oldSetView(sk, per_unit, ox, oy) -- (setView as it was: two new tables for every point)
        local scene_pts = {}
        for i, st in ipairs(sk.strokes) do
            local pts = {}
            for j, p in ipairs(st.points) do local x, y = sk:toScene(p[1], p[2]); pts[j] = { x, y, p[3], p[4] } end
            scene_pts[i] = pts
        end
        sk.per_unit, sk.ox, sk.oy = per_unit, ox, oy
        for i, st in ipairs(sk.strokes) do
            for j, p in ipairs(scene_pts[i]) do local x, y = sk:toCanvas(p[1], p[2]); st.points[j] = { x, y, p[3], p[4] } end
        end
    end
    local function twin()
        local tk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
        run(tk, { { finger(0, 203, 301) }, { finger(0, 261, 347) }, { finger(0, 333, 309) }, { lift(0) } })
        run(tk, { { finger(0, 611, 907) }, { finger(0, 707, 1013) }, { lift(0) } }, 5)
        tk.strokes[1].points[2][3], tk.strokes[2].points[1][4] = 0.6, 0.3
        return tk
    end
    local ik, ref = twin(), twin()
    ref.setView = oldSetView
    local own = {}
    for _i, st in ipairs(ik.strokes) do for _j, p in ipairs(st.points) do own[#own + 1] = p end end
    local exact, inplace, npts = true, true, 0
    local function compare()
        local k = 0
        for i, st in ipairs(ik.strokes) do
            for j, p in ipairs(st.points) do
                k = k + 1
                local q = ref.strokes[i].points[j]
                if p[1] ~= q[1] or p[2] ~= q[2] or p[3] ~= q[3] or p[4] ~= q[4] then exact = false end
                if p ~= own[k] then inplace = false end
            end
        end
        npts = k
    end
    for _i, v in ipairs({ ik, ref }) do v:zoomBy(2.3, 317, 411, 317, 411) end
    compare()
    for _i, v in ipairs({ ik, ref }) do v:zoomBy(1, 500, 600, 437, 523) end -- (a pan: the same size, moved)
    compare()
    for _i, v in ipairs({ ik, ref }) do v:zoomBy(1.37, 251, 777, 260, 700) end
    compare()
    local zoomed_saved, zoomed_ref = ik:scene().elements, ref:scene().elements
    for _i, v in ipairs({ ik, ref }) do v:unzoom() end
    compare()
    local saved, saved_ref = ik:scene().elements, ref:scene().elements
    local function samePoints(a, b)
        if #a ~= #b then return false end
        for i = 1, #a do
            if a[i].x ~= b[i].x or a[i].y ~= b[i].y or #a[i].points ~= #b[i].points then return false end
            for j, p in ipairs(a[i].points) do
                local q = b[i].points[j]
                if p[1] ~= q[1] or p[2] ~= q[2] or p[3] ~= q[3] then return false end
            end
        end
        return true
    end
    check(exact and npts >= 4 and npts == #own and ik.per_unit == ref.per_unit and ik.ox == ref.ox and ik.oy == ref.oy,
        "a zoom, a pan, a zoom and back: every point exactly where setView put it before (in new tables then)")
    check(inplace and ik.strokes[1].points[2][3] == 0.6 and ik.strokes[2].points[1][4] == 0.3,
        "…each point moved in its own table (none made at each step), its pressure and tilt kept")
    check(#saved > 0 and samePoints(saved, saved_ref) and samePoints(zoomed_saved, zoomed_ref),
        "…and the drawing saved is the same as before, zoomed or not")
    -- the eraser's boxes (Sketch.hitIndex) made again where the stroke is now
    local hst = ik.strokes[1]
    Sketch.hitIndex(hst)
    ik:zoomBy(2, 0, 0, 0, 0)
    local hb = Sketch.hitIndex(hst)
    local minx = math.huge
    for _j, p in ipairs(hst.points) do minx = math.min(minx, p[1]) end
    check(ik.zoomed and hst._hit == hb and hb.x0 == minx, "…the eraser's boxes for a stroke follow it")
end)()

print("== the eraser, undo, clear")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    run(sk, { { hover(100, 200) }, { pen(100, 200) }, { pen(300, 200) }, { hover(300, 200) },
        { pen(100, 600) }, { pen(300, 600) }, { hover(300, 600) }, { penGone() } }, 0)
    check(#sk:live() == 2, "two strokes")
    -- the pen's other end crosses the first stroke
    local out = run(sk, { { hover(200, 150, ERASER) }, { pen(200, 150, ERASER) }, { pen(200, 260, ERASER) }, { hover(200, 260, ERASER) }, { penGone() } }, 10)
    check(#sk:live() == 1 and out.redraw and sk:live()[1].points[1][2] == 500, "the pen's eraser end rubs out the stroke it crosses")
    -- what changed on the page: the rubbed-out stroke's place (only that is drawn again and refreshed)
    local sk2 = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    run(sk2, { { hover(100, 200) }, { pen(100, 200) }, { pen(300, 200) }, { hover(300, 200) }, { penGone() } }, 0)
    local area
    for i, fr in ipairs({ { hover(200, 150, ERASER) }, { pen(200, 150, ERASER) }, { pen(200, 260, ERASER) }, { hover(200, 260, ERASER) } }) do
        local o = sk2:frame(fr, 10 + i * 0.01)
        area = o.area or area
    end
    -- (the page's own pixels: the canvas starts at CANVAS.x, CANVAS.y on the screen)
    local ly = 200 - CANVAS.y
    check(area and area.x0 <= 100 - CANVAS.x and area.x0 > 80 - CANVAS.x and area.x1 >= 300 - CANVAS.x and area.x1 < 320 - CANVAS.x
        and area.y0 < ly and area.y0 > ly - 20 and area.y1 > ly and area.y1 < ly + 20,
        "…and says where it was: the stroke's own rectangle (" .. tostring(area and (area.x0 .. "," .. area.y0 .. " to " .. area.x1 .. "," .. area.y1)) .. "), not the whole page")
    local back, back_area = sk2:undo()
    local again, again_area = sk2:redo()
    check(back and back_area and back_area.x0 == area.x0 and back_area.y1 == area.y1 and again and again_area and again_area.x1 == area.x1,
        "Undo and Redo of it say the same rectangle")
    sk2:undo() -- (the stroke back on the page)
    check(sk2:clear(), "the page cleared")
    local cleared, clear_area = sk2:undo()
    check(cleared and clear_area == nil, "Undo of a cleared page: the whole page (no rectangle)")
    check(sk:undo() and #sk:live() == 2, "undo brings it back")
    -- the pen's side button held (the Premium Pen): the tip rubs out; let go, it draws again
    sk.side_button = true
    run(sk, { { hover(200, 150) }, { pen(200, 150) }, { pen(200, 260) }, { hover(200, 260) }, { penGone() } }, 12)
    local rubbed = #sk:live() == 1 and sk.tool == "pen"
    sk.side_button = false
    check(rubbed and sk:undo() and #sk:live() == 2, "the side button held: the pen tip rubs out (the Pen tool stays chosen)")
    run(sk, { { hover(700, 150) }, { pen(700, 150) }, { pen(700, 260) }, { hover(700, 260) }, { penGone() } }, 14)
    check(#sk:live() == 3, "…let go: the tip draws again")
    sk:undo()
    sk.side_button = true
    run(sk, { { finger(0, 200, 150) }, { finger(0, 200, 260) }, { lift(0) } }, 40)
    sk.side_button = false
    check(#sk:live() == 2, "…a finger with the button held doesn't rub out (fingers don't draw or erase on a pen Kindle)")
    sk:setTool("eraser")
    run(sk, { { hover(200, 600) }, { pen(200, 600) }, { hover(200, 600) }, { penGone() } }, 20)
    check(#sk:live() == 1, "the Eraser tool: the pen tip rubs out too")
    sk:setWidth(4)
    check(sk.tool == "pen" and sk.width == 4, "choosing a width goes back to the pen")
    run(sk, { { hover(500, 900) }, { pen(500, 900) }, { pen(520, 940) }, { hover(520, 940) }, { penGone() } }, 30)
    check(#sk:live() == 2 and sk:live()[2].width == 4, "a thick stroke")
    check(sk:clear() and sk:isEmpty(), "clear empties the page")
    check(sk:undo() and #sk:live() == 2, "undo brings the page back")
    check(sk:undo() and #sk:live() == 1, "undo takes back the last stroke")
    check(sk:undo() and #sk:live() == 2, "undo takes back the Eraser tool's rubbing out")
    while sk:undo() do end
    check(sk:isEmpty() and not sk:canUndo(), "undo back to the empty page")
    check(not sk:clear(), "clearing an empty page changes nothing")
end)()

print("== text boxes: added, moved, resized, undone; in the memos scene")
;(function()
    local DrawText = require("gzreader_drawtext")
    local sk = Sketch.new{ canvas = { x = 0, y = 0, w = 1000, h = 1400 }, per_unit = 2 }
    sk.tool, sk.text_handle = "text", 40
    sk.text_height = function(el) return 25 * math.ceil(#el.text * 10 / (el.width * 2)) / 2 end
    local function frames(list)
        local last
        for i, f in ipairs(list) do last = sk:frame(f, i * 0.4) end
        return last
    end
    -- a tap where there's no box: the drawing screen asks for its words
    local out = frames({ { finger(0, 200, 300) }, { lift(0) } })
    check(out.text_tap and out.text_tap.el == nil and out.text_tap.x == 200 and out.text_tap.y == 300 and #sk.strokes == 0,
        "the text tool: a tap on the page is for a new box there (no ink)")
    local el = DrawText.element(100, 150, 200, "Buy milk", nil)
    sk:addText(el)
    check(not sk:isEmpty() and #sk:liveTexts() == 1 and el.type == "text" and el.autoWidth == false and el.fontSize == 20
        and el.fontFamily == "system-ui, sans-serif" and el.height == 25, "a box: memos' text element, 20 units, wrapping at its width")
    -- canvas: x 200..600, y 300..350 (2 px a unit)
    local hit, part = sk:textAt(300, 320)
    check(hit == el and part == "move", "a point in it: the box, to move")
    hit, part = sk:textAt(590, 345)
    check(hit == el and part == "resize", "its bottom right corner: to resize")
    check(sk:textAt(700, 700) == nil, "elsewhere: no box")
    out = frames({ { finger(0, 300, 320) }, { lift(0) } })
    check(out.text_tap and out.text_tap.el == el, "a tap on a box: that box (chosen, or its words to change)")
    -- drag it 100 px right, 60 down
    out = frames({ { finger(0, 300, 320) }, { finger(0, 350, 350) }, { finger(0, 400, 380) }, { lift(0) } })
    check(el.x == 150 and el.y == 180 and out.stroke_done and out.redraw and #sk.strokes == 0, "dragged: the box moves with it (in scene units), no ink")
    -- resize from its corner: 200 px wider
    local cx, cy = sk:toCanvas(el.x + el.width, el.y + el.height)
    frames({ { finger(0, cx - 5, cy - 5) }, { finger(0, cx + 95, cy) }, { finger(0, cx + 195, cy - 5) }, { lift(0) } })
    check(el.width == 300 and el.x == 150 and el.height >= 25, "its corner dragged: wider (" .. el.width .. "), not moved, never shorter than its lines")
    local narrow = frames({ { finger(0, sk:toCanvas(el.x + el.width, el.y + el.height)) }, { finger(0, 120, 500) }, { lift(0) } })
    check(narrow and el.width == DrawText.MIN_WIDTH, "…never narrower than " .. DrawText.MIN_WIDTH .. " units")
    sk:undo()
    check(el.width == 300, "Undo: the size back")
    sk:undo()
    check(el.width == 200 and el.x == 150, "…again: the size before")
    sk:undo()
    check(el.x == 100 and el.y == 150, "…again: where it was")
    sk:redo()
    check(el.x == 150 and el.y == 180, "Redo: moved again")
    sk:changeText(el, { text = "Buy oat milk" })
    sk:removeText(el)
    check(#sk:liveTexts() == 0 and sk:isEmpty(), "deleted: off the page")
    sk:undo()
    check(#sk:liveTexts() == 1 and el.text == "Buy oat milk", "Undo: back, its words as changed")
    sk:undo()
    check(el.text == "Buy milk", "…and its words before")
    -- Clear takes boxes too; Undo brings them back
    check(sk:clear() and #sk:liveTexts() == 0, "Erase page: the boxes go too")
    sk:undo()
    check(#sk:liveTexts() == 1, "…Undo: back")
    -- the scene: the box, as memos reads text (containerId null)
    local scene = sk:scene()
    local found
    for _i, e in ipairs(scene.elements) do if e.type == "text" then found = e end end
    local txt = Drawing.encode(scene)
    check(found == el and txt:find('"containerId":null', 1, true) and txt:find('"text":"Buy milk"', 1, true)
        and txt:find('"autoWidth":false', 1, true), "the memos scene has it: a text element, containerId null")
    -- a drawing with a box (made here or in memos): the box can be moved, and goes back in its place
    local back = Drawing.decode(txt)
    local sk2 = Sketch.fromScene(back, { canvas = { x = 0, y = 0, w = 1000, h = 1400 }, per_unit = 2 })
    check(#sk2:liveTexts() == 1 and #sk2.locked == 0, "opened again: its box is a box (not kept as it is)")
    sk2.tool, sk2.text_handle = "text", 40
    local bx, by = sk2:toCanvas(sk2.texts[1].x + 10, sk2.texts[1].y + 5)
    for i, f in ipairs({ { finger(0, bx, by) }, { finger(0, bx + 40, by) }, { finger(0, bx + 80, by) }, { lift(0) } }) do sk2:frame(f, i * 0.4) end
    local s2 = sk2:scene()
    local n_text = 0
    for _i, e in ipairs(s2.elements) do if e.type == "text" then n_text = n_text + 1 end end
    check(n_text == 1 and s2.elements[#s2.elements].type == "text" and s2.elements[#s2.elements].x > back.elements[#back.elements].x - 1,
        "…moved, written back once, in its place")
    -- the pen draws as before when the tool isn't text
    sk.tool = "pen"
    frames({ { finger(0, 600, 900) }, { finger(0, 650, 950) }, { lift(0) } })
    check(#sk.strokes == 1, "another tool: a stroke over the box draws as before")
end)()

print("== the Stickers tool: a tap puts a sticker down; a picture in the scene, undone")
;(function()
    local sk = Sketch.new{ canvas = { x = 0, y = 0, w = 1000, h = 1400 }, per_unit = 2 }
    sk.tool = "sticker"
    local function frames(list)
        local last
        for i, f in ipairs(list) do last = sk:frame(f, i * 0.4) end
        return last
    end
    local out = frames({ { finger(0, 200, 300) }, { lift(0) } })
    check(out.sticker_tap and out.sticker_tap.x == 200 and out.sticker_tap.y == 300 and #sk.strokes == 0,
        "the Stickers tool: a tap on the page is for a sticker there (no ink)")
    out = frames({ { pen(400, 500) }, { lift(PEN_SLOT, PEN) } })
    check(out.sticker_tap and out.sticker_tap.x == 400, "…with the pen too")
    out = frames({ { finger(0, 200, 300) }, { finger(0, 300, 400) }, { finger(0, 400, 500) }, { lift(0) } })
    check(not out.sticker_tap and #sk.strokes == 0, "a drag: nothing (no sticker, no ink)")
    -- what the drawing screen does with the tap (DrawScreen:stampSticker): a picture, centred there
    local sx, sy = sk:toScene(200, 300)
    local el = sk:addPicture("data:image/png;base64,iVBORw0KGgo=", "image/png", 64, 48, sx, sy)
    check(el.type == "image" and el.x == sx - 32 and el.y == sy - 24 and el.width == 64
        and sk.base.files[el.fileId].mimeType == "image/png" and #sk:movablePictures() == 1,
        "a sticker: a picture in the scene, centred where tapped, a PNG; the lasso can take it")
    check(sk:undo() and #sk:movablePictures() == 0, "Undo takes it off")
end)()

print("== the PNG's crop and the memos scene")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    check(sk:cropRect() == nil and sk:bounds() == nil, "nothing drawn: no crop")
    run(sk, { { finger(0, 200, 300) }, { finger(0, 400, 500) }, { lift(0) } })
    local b, c = sk:bounds(), sk:cropRect()
    check(b.x == 197 and b.y == 197 and b.w == 206, "bounds: the points, plus the ink's radius")
    check(c.x == 197 - 48 and c.y == 197 - 48 and c.w == 206 + 96, "crop: plus memos' padding (24 units = 48 px)")
    run(sk, { { finger(0, 5, 105) }, { finger(0, 10, 110) }, { lift(0) } })
    c = sk:cropRect()
    check(c.x == 0 and c.y == 0, "…never outside the canvas")
    local scene = sk:scene()
    check(#scene.elements == 2 and scene.elements[1].type == "freedraw", "the scene: one freedraw per stroke")
    local el = scene.elements[1]
    check(el.x == 100 and el.y == 100 and el.width == 100 and el.height == 100, "in scene units (canvas pixels / 2)")
    check(el.simulatePressure == true and el.strokeWidth == 2 and el.strokeColor == Drawing.INK, "width from speed, memos' ink")
    check(scene.appState.viewBackgroundColor == Drawing.PAPER, "on memos' paper")
    local text = Drawing.encode(scene)
    local back = Drawing.decode(text)
    check(back and #back.elements == 2, "it encodes as a scene memos reads")
end)()

print("== painting")
;(function()
    local st = Sketch.stamps(0, 0, 10, 0, 4)
    check(#st == 6 and st[1][1] == 0 and st[#st][1] == 10, "a segment is stamped every r/2 pixels, both ends included")
    st = Sketch.stamps(5, 5, 5, 5, 3)
    check(#st == 2 and st[1][1] == 5, "a dot: stamped where it is")
    local d = Sketch.disc(3)
    check(d[0] == 3 and d[3] == 0 and d[-3] == 0 and d[2] == 2, "a disc's rows")
    check(Sketch.distToSegment(5, 5, 0, 0, 10, 0) == 5 and Sketch.distToSegment(-3, 4, 0, 0, 10, 0) == 5, "distance to a segment")
end)()

print("== opening a drawing to go on with it (one made in memos' web app)")
;(function()
    local scene = Drawing.readFile(HERE .. "/media/memos-drawing.canvas.png")
    check(scene ~= nil, "memos' drawing reads")
    if not scene then return end
    local original = Drawing.encode(scene)
    local PW3 = { x = 0, y = 100, w = 1072, h = 1300 }
    local sk = Sketch.fromScene(scene, { canvas = PW3, per_unit = 2 })
    check(#sk.strokes == 6 and #sk.locked == 1 and #sk:liveTexts() == 1,
        "its 6 pen strokes can be changed; its text is a box to move or retype; the ellipse is kept as it is")
    local b = sk:bounds()
    check(sk.per_unit < 2 and b.x >= 0 and b.y >= 0 and b.x + b.w <= PW3.w + 1 and b.y + b.h <= PW3.h + 1,
        "bigger than the page: scaled down to fit (" .. string.format("%.2f", sk.per_unit) .. " px a unit), all on the page")
    check(Drawing.encode(sk:scene()) == original, "nothing changed: the same scene goes back, exactly")
    check(not sk:isEmpty(), "not empty")
    -- a stroke from memos maps back to the same scene point
    local el = sk.strokes[1].el
    local sx, sy = sk:toScene(sk.strokes[1].points[1][1], sk.strokes[1].points[1][2])
    check(math.abs(sx - (el.x + el.points[1][1])) < 1e-6 and math.abs(sy - (el.y + el.points[1][2])) < 1e-6,
        "canvas pixels and scene units: there and back")
    -- rub out one of memos' strokes, draw a new one
    local p = sk.strokes[2].points[math.floor(#sk.strokes[2].points / 2)]
    local cx, cy = p[1] + PW3.x, p[2] + PW3.y
    sk:setTool("eraser")
    sk:frame({ finger(0, cx, cy) }, 0); sk:frame({ lift(0) }, 0.1)
    local erased = 6 - #sk:live()
    sk:setWidth(2)
    sk:frame({ finger(0, 50, 1300) }, 1); sk:frame({ finger(0, 200, 1350) }, 1.1); sk:frame({ lift(0) }, 1.2)
    local out = sk:scene()
    local kinds = {}
    for _i, e in ipairs(out.elements) do kinds[#kinds + 1] = e.type end
    check(erased >= 1 and #out.elements == 8 - erased + 1 and out.elements[#out.elements].type == "freedraw" and not out.elements[#out.elements].el,
        "rubbed out " .. erased .. ", drew one: the rest kept in order, the new stroke last (" .. table.concat(kinds, " ") .. ")")
    local kept_same = true
    for _i, e in ipairs(out.elements) do
        if e.type ~= "freedraw" or e ~= out.elements[#out.elements] then
            local found = false
            for _j, o in ipairs(scene.elements) do if o == e then found = true end end
            if not found then kept_same = false end
        end
    end
    check(kept_same, "the strokes, ellipse and text left alone are memos' own elements, unchanged")
    local new = out.elements[#out.elements]
    local nx, ny = sk:toScene(50 - PW3.x, 1300 - PW3.y)
    check(math.abs(new.x - Drawing.round2(nx)) < 0.02 and math.abs(new.y - Drawing.round2(ny)) < 0.02,
        "the new stroke is placed in the drawing's own units (where it was drawn on it)")
    check(out.appState.viewBackgroundColor == scene.appState.viewBackgroundColor and out.files == scene.files,
        "its paper and files kept")
    check(sk:clear() and not sk:isEmpty() and #sk:live() == 0 and #sk:liveTexts() == 0, "Clear rubs out the strokes and text boxes; memos' shapes stay")
    -- a small drawing isn't enlarged
    local small = Drawing.newScene()
    Drawing.addStroke(small, { { 10, 10 }, { 60, 40 } })
    local ss = Sketch.fromScene(small, { canvas = PW3, per_unit = 2 })
    check(ss.per_unit == 2 and #ss.strokes == 1, "a drawing that fits: opened at its size (never enlarged)")
    local empty = Sketch.fromScene(Drawing.newScene(), { canvas = PW3, per_unit = 2 })
    check(empty:isEmpty() and empty.per_unit == 2, "an empty drawing: an empty page")
end)()

print("== notepaper: a page's background, as memos keeps one")
;(function()
    local PW3 = { x = 0, y = 100, w = 1072, h = 1300 }
    local Notepaper = require("gzreader_notepaper")
    local sk = Sketch.new{ canvas = PW3, per_unit = 2 }
    run(sk, { { finger(0, 100, 300) }, { finger(0, 300, 400) }, { lift(0) } })
    local before = { sk:toScene(sk.strokes[1].points[2][1], sk.strokes[1].points[2][2]) }
    check(sk:paper() == "blank", "a new page: blank")
    sk:setPaper("college")
    local bg = sk.base.elements[1]
    check(bg and bg.type == "image" and bg.locked == true and bg.x == 0 and bg.y == 0 and bg.width == Notepaper.W
        and bg.height == Notepaper.H and sk.base.files[bg.fileId].mimeType == "image/png"
        and sk.base.files[bg.fileId].dataURL:match("^data:image/png;base64,iVBOR") ~= nil,
        "College ruled: a locked picture at (0, 0) at its stored size, under everything, its PNG in the scene's files")
    check(sk:paper() == "college", "…and it's known again as College rule")
    local after = { sk:toScene(sk.strokes[1].points[2][1], sk.strokes[1].points[2][2]) }
    check(sk.per_unit < 2 and Notepaper.W * sk.per_unit <= PW3.w and Notepaper.H * sk.per_unit <= PW3.h
        and math.abs(before[1] - after[1]) < 0.01 and math.abs(before[2] - after[2]) < 0.01,
        "the page fitted to the screen (" .. string.format("%.2f", sk.per_unit) .. " px a unit); the stroke stays where it was on it")
    sk:setPaper("graph")
    local n_bg, n_files = 0, 0
    for _i, el in ipairs(sk.base.elements) do if el.type == "image" then n_bg = n_bg + 1 end end
    for _k in pairs(sk.base.files) do n_files = n_files + 1 end
    check(sk:paper() == "graph" and n_bg == 1 and n_files == 1 and sk.base.elements[1].type == "image",
        "another paper: in place of the first (one picture, one file)")
    local out = sk:scene()
    check(out.elements[1].type == "image" and out.elements[2].type == "freedraw" and out.files[out.elements[1].fileId] ~= nil,
        "the scene: the paper first, then the strokes")
    local text = Drawing.encode(out)
    local back = Drawing.decode(text)
    check(back and back.elements[1].locked == true and back.files[back.elements[1].fileId].dataURL == Notepaper.dataURL("graph"),
        "written and read back as memos reads it")
    sk:clear()
    check(sk:isEmpty(), "only the paper left: an empty page")
    sk:setPaper("blank")
    n_files = 0
    for _k in pairs(sk.base.files) do n_files = n_files + 1 end
    check(sk:paper() == "blank" and n_files == 0 and #sk.locked == 0, "Blank: the paper taken off")
    local only = Sketch.new{ canvas = PW3, per_unit = 2 }
    only:setPaper("dots")
    check(only:isEmpty() and only:cropRect() and only:cropRect().w > 500, "a page with only its paper: empty, its PNG the whole page")
    -- memos' own drawing on paper (a picture added in memos, not locked): kept as it is
    local mine = Drawing.readFile(HERE .. "/media/memos-paper.canvas.png")
    local ms = Sketch.fromScene(mine, { canvas = PW3, per_unit = 2 })
    local pic
    for _i, el in ipairs(ms.locked) do if el.type == "image" then pic = el end end
    check(pic and not pic.locked and ms:paper() == "blank" and not ms:isEmpty(),
        "a drawing made in memos over a picture of College ruled paper (the owner's): the picture is part of the drawing, kept")
    check(ms:scene().files[pic.fileId] == mine.files[pic.fileId], "…its picture's file kept as it was")
    -- on paper, strokes stay on it
    local ps = Sketch.new{ canvas = PW3, per_unit = 2 }
    ps:setPaper("college")
    local page = ps:pageRect()
    check(page and page.w > 800 and page.w < PW3.w and page.x > 0, "the paper's place on the canvas")
    local r = ps:radius(ps.width)
    local midy = PW3.y + page.y + page.h / 2
    -- across the paper's right edge and back
    local all = run(ps, { { finger(0, page.x + page.w - 100, midy) }, { finger(0, PW3.w - 5, midy) },
        { finger(0, PW3.w - 3, midy + 40) }, { finger(0, page.x + page.w - 100, midy + 40) }, { lift(0) } })
    local live = ps:live()
    local maxx = 0
    for _i, st in ipairs(live) do for _j, p in ipairs(st.points) do maxx = math.max(maxx, p[1]) end end
    check(#live == 2 and math.abs(maxx - (page.x + page.w - r)) < 0.01,
        "a stroke over the paper's edge: two pieces, both ending at the edge (ink inside it): " .. #live .. ", " .. string.format("%.1f", maxx))
    check(all.segments > 0, "…and ink only on the paper")
    check(ps:undo() and #ps:live() == 0, "one Undo takes back the whole stroke")
    -- begun off the paper
    run(ps, { { finger(0, PW3.w - 4, midy) }, { finger(0, page.x + page.w / 2, midy) }, { lift(0) } })
    live = ps:live()
    check(#live == 1 and math.abs(live[1].points[1][1] - (page.x + page.w - r)) < 0.01,
        "begun off the paper: the stroke starts at its edge")
    run(ps, { { finger(0, PW3.w - 4, midy) }, { finger(0, PW3.w - 2, midy + 30) }, { lift(0) } })
    check(#ps:live() == 1 and #ps.history == 1, "all off the paper: nothing drawn")
    local blank = Sketch.new{ canvas = PW3, per_unit = 2 }
    check(blank:pageRect() == nil, "a blank page: the whole canvas")
    -- a drawing made here, opened again: where it was, at its size
    local here = Drawing.newScene()
    Drawing.addStroke(here, { { 200, 300 }, { 260, 340 } })
    local hs = Sketch.fromScene(here, { canvas = PW3, per_unit = 2 })
    check(hs.ox == 0 and hs.oy == 0 and hs.per_unit == 2, "a drawing made here comes back where it was drawn")
end)()

print("== redo, the controls over the page, pen thicknesses")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    run(sk, { { finger(0, 100, 200) }, { finger(0, 200, 260) }, { lift(0) } })
    run(sk, { { finger(0, 300, 400) }, { finger(0, 400, 460) }, { lift(0) } })
    check(not sk:canRedo() and not sk:redo(), "nothing to redo before an undo")
    check(sk:undo() and #sk:live() == 1 and sk:canRedo(), "undo: the last stroke gone, redo possible")
    check(sk:redo() and #sk:live() == 2 and not sk:canRedo() and sk:canUndo(), "redo brings it back (and can be undone again)")
    check(sk:undo() and sk:undo() and sk:isEmpty() and sk:redo() and sk:redo() and #sk:live() == 2, "two undos, two redos: both strokes back")
    sk:undo()
    run(sk, { { finger(0, 500, 600) }, { finger(0, 600, 660) }, { lift(0) } })
    check(not sk:canRedo() and #sk:live() == 2, "a new stroke after an undo: nothing left to redo")
    sk:clear()
    check(sk:isEmpty() and sk:undo() and #sk:live() == 2 and sk:redo() and sk:isEmpty(), "Clear can be undone and redone")
    sk:undo()
    -- the toolbar and the page pill lie over the page: a contact there is a tap for them, never ink
    sk.holes = { { x = 10, y = 120, w = 60, h = 400 } }
    local before = #sk.strokes
    local out = run(sk, { { finger(0, 30, 200) }, { finger(0, 32, 202) }, { lift(0) } })
    check(#out.taps == 1 and out.taps[1].x == 30 and #sk.strokes == before, "a tap on the toolbar (over the page) goes to it and draws nothing")
    out = run(sk, { { finger(0, 30, 200) }, { finger(0, 300, 500) }, { lift(0) } })
    check(#sk.strokes == before and #out.taps == 0, "a contact that starts on the toolbar never draws, wherever it goes")
    out = run(sk, { { finger(0, 300, 300) }, { finger(0, 320, 330) }, { lift(0) } })
    check(#sk.strokes == before + 1, "beside it, the page draws as before")
    check(not sk:inCanvas(30, 200) and sk:inCanvas(300, 300) and not sk:inCanvas(500, 40), "inCanvas: on the page and not under a control")
    -- thicknesses: five, from very fine to very thick; a stroke keeps the one it was drawn with
    check(#Sketch.WIDTHS == 5 and Sketch.WIDTHS[1] == 0.5 and Sketch.WIDTHS[3] == 2 and Sketch.WIDTHS[5] == 7, "five pen thicknesses (0.5 to 7; memos' own 1, 2 and 4 among them)")
    sk.holes = nil
    sk:setWidth(7)
    run(sk, { { finger(0, 600, 300) }, { finger(0, 700, 330) }, { lift(0) } })
    sk:setWidth(0.5)
    run(sk, { { finger(0, 600, 500) }, { finger(0, 700, 530) }, { lift(0) } })
    local scene = Drawing.decode(Drawing.encode(sk:scene()))
    local widths = {}
    for _i, el in ipairs(scene and scene.elements or {}) do if el.type == "freedraw" then widths[#widths + 1] = el.strokeWidth end end
    check(widths[#widths] == 0.5 and widths[#widths - 1] == 7, "…written into the drawing as memos' stroke widths (7 and 0.5)")
    local again = Sketch.fromScene(scene, { canvas = CANVAS, per_unit = 2 })
    local live = again:live()
    check(live[#live].width == 0.5 and live[#live - 1].width == 7, "…and read back as drawn")
end)()

print("== pen colours (colour screens): memos' own palette")
;(function()
    local ids, vals = {}, {}
    for i, c in ipairs(Sketch.COLORS) do ids[i], vals[i] = c.id, c.value end
    check(table.concat(ids, ",") == "ink,gray,red,orange,yellow,green,teal,blue,violet,pink"
        and table.concat(vals, ",") == "#1a1a1a,#868e96,#e03131,#f08c00,#e0b400,#2f9e44,#0c8599,#1971c2,#7048e8,#d6336c",
        "the pen's ten colours, as the Scribe Colorsoft's: memos' ink and its hues (the ids kept), a yellow and a pink")
    local hl = {}
    for i, c in ipairs(Sketch.HIGHLIGHTS) do hl[i] = c.id end
    check(table.concat(hl, ",") == "yellow,green,blue,pink,orange", "the highlighter's five colours")
    check(Sketch.inkColor("#E03131") == "#e03131" and Sketch.inkColor("#1a1a1a") == nil and Sketch.inkColor("#1A1A1A") == nil
        and Sketch.inkColor("red") == nil and Sketch.inkColor(nil) == nil and Sketch.inkColor("#12345") == nil and Sketch.inkColor(5) == nil,
        "a colour is kept as #rrggbb in lower case; memos' ink (and anything that isn't a colour) is no colour")
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    local segs = {}
    local function draw(frames)
        segs = {}
        for i, f in ipairs(frames) do
            for _j, seg in ipairs(sk:frame(f, i * 0.01).segments) do segs[#segs + 1] = seg end
        end
    end
    draw({ { finger(0, 100, 200) }, { finger(0, 200, 260) }, { lift(0) } })
    check(sk.color == nil and sk:live()[1].color == nil and #segs > 0 and segs[1][6] == nil, "a new drawing draws in memos' ink")
    sk:setTool("eraser")
    sk:setColor("#1971C2")
    check(sk.color == "#1971c2" and sk.tool == "pen", "choosing a colour takes the pen")
    draw({ { finger(0, 300, 400) }, { finger(0, 400, 460) }, { finger(0, 450, 500) }, { lift(0) } })
    local live = sk:live()
    check(#live == 2 and live[2].color == "#1971c2" and live[1].color == nil, "the next stroke is blue; the one before stays as it was")
    local all_blue = #segs > 0
    for _i, seg in ipairs(segs) do if seg[6] ~= "#1971c2" then all_blue = false end end
    check(all_blue, "…and each piece drawn says so (the screen and the PNG paint it in that colour)")
    sk:setColor("#1a1a1a")
    run(sk, { { finger(0, 500, 600) }, { finger(0, 600, 660) }, { lift(0) } })
    check(sk.color == nil and sk:live()[3].color == nil, "back to the ink")
    local scene = Drawing.decode(Drawing.encode(sk:scene()))
    local cols = {}
    for _i, el in ipairs(scene.elements) do if el.type == "freedraw" then cols[#cols + 1] = el.strokeColor end end
    check(table.concat(cols, ",") == "#1a1a1a,#1971c2,#1a1a1a", "written into the drawing as memos' stroke colours: " .. table.concat(cols, ","))
    local again = Sketch.fromScene(scene, { canvas = CANVAS, per_unit = 2 })
    local l2 = again:live()
    check(l2[1].color == nil and l2[2].color == "#1971c2" and l2[3].color == nil, "…and read back (a stroke coloured in Memos keeps its colour here too)")
    again:undo()
    check(again:scene().elements and true, "an opened drawing still saves")
    -- colour on the grey tools (a colour screen): the pencil and the shader in the pen's colour,
    -- the highlighter in its own; without a colour screen (both nil) they stay grey
    local sk3 = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    sk3.color, sk3.hl_color = "#e03131", "#ffd43b"
    local function drawWith(writing, y)
        sk3.writing = writing
        local got = {}
        for i, f in ipairs({ { finger(0, 100, y) }, { finger(0, 200, y + 40) }, { lift(0) } }) do
            for _j, seg in ipairs(sk3:frame(f, i * 0.01).segments) do got[#got + 1] = seg end
        end
        return sk3:live()[#sk3:live()], got
    end
    local pencil, pseg = drawWith("pencil", 100)
    local hlst, hseg = drawWith("highlighter", 200)
    local shader, sseg = drawWith("shader", 300)
    check(pencil.color == "#e03131" and pseg[1][6] == "#e03131" and pseg[1][7] ~= nil,
        "a colour screen: the pencil draws in the pen's colour (a coloured pencil, still grained)")
    check(hlst.color == "#ffd43b" and hseg[1][6] == "#ffd43b", "…the highlighter in its own colour")
    check(shader.kind == "shader" and shader.color == "#e03131" and sseg[1][9] == shader and Sketch.TOOL_STYLE.shader.shade
        and Sketch.toolRadius("shader", 4) > Sketch.toolRadius("highlighter", 4),
        "…the shader: a broad wash in the pen's colour, each piece knowing its stroke (deeper with each stroke over it)")
    local sc3 = Drawing.decode(Drawing.encode(sk3:scene()))
    local byTool = {}
    for _i, el in ipairs(sc3.elements) do
        if el.type == "freedraw" then byTool[(el.customData or {}).gzTool or "pen"] = el end
    end
    check(byTool.shader and byTool.shader.strokeColor == "#e03131" and byTool.shader.opacity == 20
        and byTool.highlighter and byTool.highlighter.strokeColor == "#ffd43b" and byTool.highlighter.opacity == 35
        and byTool.pencil and byTool.pencil.strokeColor == "#e03131",
        "…saved to Memos in their colours, see-through as Memos draws them")
    local back3 = Sketch.fromScene(sc3, { canvas = CANVAS, per_unit = 2 })
    local kinds = {}
    for _i, st in ipairs(back3:live()) do kinds[#kinds + 1] = (st.kind or "pen") .. ":" .. tostring(st.color) end
    check(table.concat(kinds, ",") == "pencil:#e03131,highlighter:#ffd43b,shader:#e03131", "…and read back: " .. table.concat(kinds, ","))
    local sk4 = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    sk4.writing = "highlighter"
    for i, f in ipairs({ { finger(0, 100, 100) }, { finger(0, 200, 140) }, { lift(0) } }) do sk4:frame(f, i * 0.01) end
    check(sk4:live()[1].color == nil, "a greyscale Kindle (no colours chosen): the highlighter stays grey")

    local Ink = require("gzreader_inkcolour")
    local rgb_ok = true
    for r = 0, 255, 17 do
        for g = 0, 255, 17 do
            for b = 0, 255, 17 do
                local hex = string.format("#%02x%02x%02x", r, g, b)
                if Ink.hex(Ink.hsv(hex)) ~= hex then rgb_ok = false end
            end
        end
    end
    check(rgb_ok, "wheel: RGB survives conversion in both directions, including the greys and hue boundaries")
    local function pick(x, y, v)
        local hue, sat = Ink.polar(x, y, 100)
        return Ink.hex(hue, sat, v)
    end
    check(pick(0, 0, 1) == "#ffffff" and pick(0, 0, 0.5) == "#808080" and pick(100, 0, 1) == "#ff0000"
        and pick(-120, 0, 1) == "#00ffff" and pick(0, 76, 0) == "#000000" and pick(50, 0, 1) == "#ff8080",
        "wheel: centre, brightness, primary hues, clamping at the edge and a tint halfway out")
    check(Ink.parse("  4C90FE ") == "#4c90fe" and Ink.parse("#005050") == "#005050" and not Ink.parse("345")
        and not Ink.parse("#0R0500") and not Ink.parse("##123456") and not Ink.valid(42) and not Ink.valid("123456"),
        "wheel: allow bare digits only in the hex input and reject invalid colours")
    local previous = { "#2345FA", "red", "#2345fa", "#013b40", "#77ff88", "#111111", "#000000", "#ffffff" }
    local recent = Ink.recent(previous, "#77FF88")
    check(table.concat(recent, ",") == "#77ff88,#2345fa,#013b40,#111111,#000000" and previous[1] == "#2345FA"
        and #Ink.recent(false) == 0 and Ink.recent(recent, "#113322")[5] == "#111111",
        "wheel: five unique custom swatches, most recent first, without changing the old list")
    sk3.color, sk3.hl_color = "#1d7c62", "#fabe8a"
    drawWith("marker", 400)
    drawWith("highlighter", 500)
    local again3 = Sketch.fromScene(Drawing.decode(Drawing.encode(sk3:scene())), { canvas = CANVAS, per_unit = 2 }):live()
    check(again3[4].color == sk3.color and again3[5].color == sk3.hl_color,
        "wheel: custom marker and highlighter colours stay separate after reopening the Memos scene")
    -- a coloured stroke undone and redone keeps its colour
    sk:undo(); sk:undo()
    sk:redo()
    check(sk:live()[2].color == "#1971c2", "undo and redo keep a stroke's colour")
end)()

print("== pen pressure and tilt (a Kindle with a pen)")
;(function()
    local kept_range = Sketch.range
    local R = { p_seen = 0, t_seen = 0, n = 0 }
    check(Sketch.pressureTop(R) == 4095 and Sketch.tiltTop(R) == 60, "before the pen has shown its range: 4095 levels of pressure, 60 degrees of tilt")
    check(Sketch.weight(R, nil) == nil and Sketch.weight(R, 0) == nil, "no pressure (a finger, a hovering pen): no weight")
    local half = Sketch.weight(R, 2048)
    check(math.abs(half - 0.5) < 0.01 and Sketch.weight(R, 4095) == 1 and Sketch.weight(R, 100) == 0.05,
        "pressure alone: half pressure is the chosen thickness, full is the heaviest, the lightest touch still leaves a line")
    check(Sketch.weight(R, 2048, 60, 0) == half, "the weight is the pressure alone (tilt is its own number)")
    -- tilt: how far the pen is laid over, and what each tool does with it
    check(Sketch.tilt(R, nil, nil) == nil and Sketch.tilt(R, 0, 0) == 0 and Sketch.tilt(R, 35, 0) == 0 and Sketch.tilt(R, 0, -40) == 0,
        "tilt: none told, none; a pen held to write (up to 40 degrees over) counts as upright")
    check(math.abs(Sketch.tilt(R, 50, 0) - 0.5) < 0.01 and Sketch.tilt(R, 0, -60) == 1 and Sketch.tilt(R, 63, 20) == 1
        and math.abs(Sketch.tilt(R, 36, 36) - 0.289) < 0.01,
        "…from there to 60 degrees: 0 to 1, whichever way it leans (both axes together)")
    local diag, angle = Sketch.tilt(R, 40, -40)
    local side = Sketch.tilt(R, 49.87926, 0)
    check(math.abs(diag - side) < 0.0001 and math.abs(angle - 49.87926) < 0.001
        and diag == Sketch.tilt(R, -40, 40) and Sketch.tilt(R, -30, 30) == 0,
        "the same physical lean shades equally at an angle and sideways")
    check(Sketch.toolRadius("pencil", 10, 0.5, diag) == Sketch.toolRadius("pencil", 10, 0.5, side)
        and Sketch.toolRadius("marker", 10, nil, diag) == Sketch.toolRadius("marker", 10, nil, side),
        "the pencil and marker keep their widths when the pen turns")
    local hundredths = {}
    local scale = Sketch.noteRange(hundredths, 1024, 4000, -4000)
    check(scale == diag and hundredths.lean_max == angle and hundredths.lean_sum == angle
        and Sketch.tilt(hundredths, -9000, 20) == 1 and Sketch.tilt(hundredths, nil, 5000) == 0.5,
        "the log and ink agree in hundredths of a degree, even with one axis or a horizontal pen")
    check(Sketch.toolRadius("pencil", 10, 0.5, 0) == Sketch.toolRadius("pencil", 10, 0.5) and math.abs(Sketch.toolRadius("pencil", 10, 0.5, 1) - 4 * Sketch.toolRadius("pencil", 10, 0.5)) <= 2
        and Sketch.toolRadius("pencil", 10, 0.5, 0.5) > 2 * Sketch.toolRadius("pencil", 10, 0.5),
        "the pencil laid over: up to four times as wide (the side of the lead)")
    check(Sketch.grainDensity("pencil", 0.5, 1) < 0.6 * Sketch.grainDensity("pencil", 0.5) and Sketch.grainDensity("pencil", 0.5, 0) == Sketch.grainDensity("pencil", 0.5)
        and Sketch.grainDensity("pencil", 1, 1) > Sketch.grainDensity("pencil", 0.2, 1),
        "…and lighter (shading), darker again the harder it's pressed")
    check(Sketch.toolRadius("marker", 10, nil, 1) == 2 * Sketch.toolRadius("marker", 10, nil) and Sketch.toolRadius("marker", 10, nil, 0) == Sketch.toolRadius("marker", 10, nil),
        "the marker laid over: twice as wide (its chisel tip)")
    check(Sketch.toolRadius(nil, 10, 0.5, 1) == Sketch.toolRadius(nil, 10, 0.5) and Sketch.toolRadius("fountain", 10, 0.5, 1) == Sketch.toolRadius("fountain", 10, 0.5)
        and Sketch.toolRadius("highlighter", 10, nil, 1) == Sketch.toolRadius("highlighter", 10, nil),
        "the pen, the fountain pen and the highlighter: the same at any angle")
    check(Sketch.weightRadius(10, nil) == 10 and Sketch.weightRadius(10, 0.5) == 10 and Sketch.weightRadius(10, 1) == 16
        and Sketch.weightRadius(10, 0.05) == 5 and Sketch.weightRadius(1, 0.05) == 1,
        "the line's width: the chosen thickness at half weight, 0.4 to 1.6 of it across the range")
    -- the range is learned from the pen
    Sketch.noteRange(R, 8000, 0, 0)
    check(Sketch.pressureTop(R) == 8000 and R.n == 1, "a pen that reports more than 4095: its own top")
    R = { p_seen = 0, t_seen = 0, n = 0 }
    for _i = 1, 299 do Sketch.noteRange(R, 1000, 5, -8) end
    local early = Sketch.pressureTop(R)
    Sketch.noteRange(R, 1023, 0, 0)
    check(early == 4095 and Sketch.pressureTop(R) == 1023 and R.t_seen == 8, "a pen that never comes near it (1024 levels): after 300 samples, its own top")
    Sketch.noteRange(R, 500, -4200, 100)
    check(Sketch.tiltTop(R) == 6000 and math.abs(Sketch.tilt(R, 5000, 0) - 0.5) < 0.01 and Sketch.tilt(R, 3000, 0) == 0 and Sketch.tilt(R, 6300, 0) == 1,
        "a pen that reports tilt in hundredths of a degree is read that way")
    -- strokes
    Sketch.range = { p_seen = 0, t_seen = 0, n = 0 }
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2, pen_only = true }
    local function pen(x, y, pr, tx, ty) return { slot = 4, id = 4, x = x, y = y, tool = Sketch.TOOL_PEN, pressure = pr, tilt_x = tx, tilt_y = ty } end
    local function up() return { slot = 4, id = -1, tool = Sketch.TOOL_PEN, pressure = 0 } end
    local segs = {}
    local function draw(frames)
        segs = {}
        for i, f in ipairs(frames) do
            for _j, seg in ipairs(sk:frame(f, 100 + i * 0.01).segments) do segs[#segs + 1] = seg end
        end
    end
    draw({ { pen(100, 300, 600) }, { pen(200, 300, 600) }, { pen(300, 300, 600) }, { pen(400, 300, 4095) }, { pen(500, 300, 4095) },
        { pen(600, 300, 4095) }, { pen(700, 300, 4095) }, { up() } })
    local st = sk:live()[1]
    local base = sk:radius(st.width)
    check(st and #st.points == 7 and st.points[1][3] ~= nil and st.points[1][3] < 0.2 and st.points[7][3] > 0.9,
        "a pen stroke: every point has its weight (light, then pressed hard)")
    check(segs[1][5] < base and segs[#segs][5] > base and segs[#segs][5] > segs[1][5],
        "…drawn thin where it was light and wide where it was pressed (" .. segs[1][5] .. " to " .. segs[#segs][5] .. " px around " .. base .. ")")
    check(Sketch.range.p_seen == 4095 and Sketch.range.n == 7, "…and the pen's range is noted as it draws")
    local scene = Drawing.decode(Drawing.encode(sk:scene()))
    local el
    for _i, e in ipairs(scene.elements) do if e.type == "freedraw" then el = e end end
    check(el and el.simulatePressure == false and el.points[1][3] < 0.2 and el.points[#el.points][3] > 0.9,
        "written into the drawing as memos' pressures (it draws the stroke by them, not by speed)")
    local again = Sketch.fromScene(scene, { canvas = CANVAS, per_unit = 2 })
    local st2 = again:live()[1]
    check(st2.points[1][3] ~= nil and math.abs(st2.points[1][3] - el.points[1][3]) < 0.01 and st2.points[#st2.points][3] > 0.9,
        "…and read back: an opened drawing shows the stroke as wide as it was pressed")
    -- tilt on a stroke
    draw({ { pen(100, 500, 2048, 0) }, { pen(200, 500, 2048, 0) }, { pen(300, 500, 2048, 55) }, { pen(400, 500, 2048, 55) },
        { pen(500, 500, 2048, 55) }, { pen(600, 500, 2048, 55) }, { up() } })
    local tilted = sk:live()[2]
    check(tilted.points[#tilted.points][3] == tilted.points[1][3] and tilted.points[1][4] == nil,
        "the pen: laying it over part way through a stroke changes nothing (and no tilt is kept on its points)")
    -- …with the pencil: wider from there, kept in the drawing, and read back
    sk.writing = "pencil"
    draw({ { pen(100, 600, 2048, 0) }, { pen(200, 600, 2048, 0) }, { pen(300, 600, 2048, 60) }, { pen(400, 600, 2048, 60) },
        { pen(500, 600, 2048, 60) }, { pen(600, 600, 2048, 0, 60) }, { up() } })
    sk.writing = "pen"
    local shade = sk:live()[3]
    local first_r, last_r = segs[1][5], segs[#segs][5]
    check(shade.kind == "pencil" and shade.points[1][4] == 0 and shade.points[#shade.points][4] > 0.7 and last_r > 2.5 * first_r,
        "the pencil: laying it over part way through a stroke widens it from there, gradually (" .. first_r .. " to " .. last_r .. " pixels)")
    local scene2 = Drawing.decode(Drawing.encode(sk:scene()))
    local el2
    for _i, e in ipairs(scene2.elements) do if e.type == "freedraw" and e.customData and e.customData.gzTool == "pencil" then el2 = e end end
    check(el2 and type(el2.customData.gzTilt) == "table" and #el2.customData.gzTilt == #el2.points and el2.customData.gzTilt[1] == 0
        and el2.customData.gzTilt[#el2.points] > 0.7, "…kept in the drawing beside its points (customData.gzTilt, one each)")
    local el1
    for _i, e in ipairs(scene2.elements) do if e.type == "freedraw" and not e.customData then el1 = e end end
    check(el1 ~= nil, "…a stroke that was never laid over has none")
    local back = Sketch.fromScene(scene2, { canvas = CANVAS, per_unit = 2 })
    local sb
    for _i, x in ipairs(back:live()) do if x.kind == "pencil" then sb = x end end
    check(sb and sb.points[1][4] == 0 and math.abs(sb.points[#sb.points][4] - shade.points[#shade.points][4]) < 0.01,
        "…and read back: an opened drawing shows the shading as wide as it was")
    local final = shade.points[#shade.points]
    check(final[5] > 0.5 and segs[#segs][11] == final[5] and el2.customData.gzLean
        and #el2.customData.gzLean == #el2.points and math.abs(sb.points[#sb.points][5] - final[5]) < 0.01,
        "turning a tilted pencil turns the contact edge live and after reopening")
    -- turned off: uniform, as a pen without pressure
    sk.pressure_on = false
    draw({ { pen(100, 700, 600) }, { pen(300, 700, 4095) }, { pen(500, 700, 4095) }, { up() } })
    local flat = sk:live()[4]
    local off_scene = sk:scene()
    local off_el = off_scene.elements[#off_scene.elements]
    check(flat.points[1][3] == nil and segs[1][5] == base and segs[#segs][5] == base and off_el.simulatePressure == true,
        "Pressure and tilt off: an even line of the chosen thickness, saved as before")
    sk.pressure_on = true
    -- the writing tools (as on the Kindle Scribe): pen, pencil, fountain pen, highlighter
    local function stroke(tool, y)
        sk.writing = tool
        draw({ { pen(100, y, 400) }, { pen(250, y, 400) }, { pen(400, y, 4095) }, { pen(550, y, 4095) }, { up() } })
        local l = sk:live()
        return l[#l], { light = segs[2][5], hard = segs[#segs][5], gray = segs[#segs][7] }
    end
    local stp, pn = stroke("pen", 900)
    local stf, fo = stroke("fountain", 1000)
    local stc, pc = stroke("pencil", 1100)
    local sth, hl = stroke("highlighter", 1200)
    check(stp.kind == nil and stf.kind == "fountain" and stc.kind == "pencil" and sth.kind == "highlighter",
        "each stroke keeps its tool (the pen's has none, as before)")
    check(fo.light < pn.light and fo.hard > pn.hard,
        "fountain pen: thinner than the pen when light, wider when pressed (" .. fo.light .. "–" .. fo.hard .. " px; pen "
            .. pn.light .. "–" .. pn.hard .. ")")
    -- (wider than the pen's line: a pencil line two or three pixels across was too thin for its
    -- grain to show, a hairline in Memos on the web; the owner, 2026-11-17)
    check(pc.gray and pc.gray > 0 and pc.gray < 0xC0 and pc.light > pn.light and pc.hard >= pn.hard and pc.hard <= pn.hard * 1.5
        and pc.hard - pc.light <= pn.hard - pn.light,
        "pencil: grey, a little wider than the pen, and pressure changes it no more (" .. pc.light .. "–" .. pc.hard .. " px; pen "
            .. pn.light .. "–" .. pn.hard .. ")")
    check(hl.gray and hl.gray > pc.gray and hl.light == hl.hard and hl.hard > 3 * pn.light and sth.points[1][3] == nil,
        "highlighter: light grey, broad, even (no pressure)")
    local tsc = Drawing.decode(Drawing.encode(sk:scene()))
    local byTool = {}
    for _i, e in ipairs(tsc.elements) do
        if e.type == "freedraw" then byTool[(e.customData and e.customData.gzTool) or "pen"] = e end
    end
    check(byTool.fountain and byTool.pencil.opacity == 70 and byTool.highlighter.opacity == 35 and byTool.highlighter.simulatePressure == true
        and byTool.highlighter.strokeWidth > byTool.pen.strokeWidth and byTool.pen.opacity == 100,
        "saved for Memos: the tool kept (customData), the pencil and highlighter see-through, the highlighter broad")
    local back = Sketch.fromScene(tsc, { canvas = CANVAS, per_unit = 2 })
    local kinds = {}
    for _i, bst in ipairs(back:live()) do kinds[#kinds + 1] = bst.kind or "pen" end
    local hb
    for _i, bst in ipairs(back:live()) do if bst.kind == "highlighter" then hb = bst end end
    check(table.concat(kinds, ","):find("pen,fountain,pencil,highlighter", 1, true) and hb.width == sth.width,
        "…read back with their tools, the highlighter at the thickness it was drawn with")
    check(Sketch.toolOf({ opacity = 30 }) == "highlighter" and Sketch.toolOf({ opacity = 80 }) == "pencil"
        and Sketch.toolOf({ opacity = 100 }) == nil and Sketch.toolOf({ opacity = 30, customData = { gzTool = "fountain" } }) == "fountain",
        "a see-through stroke drawn in Memos opens as a highlighter or a pencil")
    -- the pen's shortcut button: held, its tool (Settings → Notes); the eraser by default
    sk.writing = "pen"
    sk.side_button, sk.shortcut = true, "highlighter"
    draw({ { pen(100, 1250, 2000) }, { pen(300, 1250, 2000) }, { up() } })
    local viaButton = sk:live()[#sk:live()]
    sk.shortcut = "fountain"
    draw({ { pen(100, 1280, 2000) }, { pen(300, 1280, 2000) }, { up() } })
    local viaFountain = sk:live()[#sk:live()]
    sk.side_button = false
    draw({ { pen(100, 1310, 2000) }, { pen(300, 1310, 2000) }, { up() } })
    local after = sk:live()[#sk:live()]
    check(viaButton.kind == "highlighter" and viaFountain.kind == "fountain" and after.kind == nil and sk.writing == "pen",
        "the shortcut button held: its tool (highlighter, fountain pen); let go: the tool in hand again")
    check(Sketch.shortcutTool({}) == "eraser" and Sketch.shortcutTool({ shortcut = "nonsense" }) == "eraser"
        and Sketch.shortcutTool({ shortcut = "pencil" }) == "pencil", "the shortcut button's tool: the eraser unless chosen")
    -- a finger (no pressure reported) and a pen that reports none: as before
    local fsk = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    run(fsk, { { finger(0, 100, 200) }, { finger(0, 200, 260) }, { lift(0) } })
    local fscene = fsk:scene()
    check(fsk:live()[1].points[1][3] == nil and fscene.elements[#fscene.elements].simulatePressure == true,
        "a finger: no weights, memos draws the stroke by its speed as before")
    local psk = Sketch.new{ canvas = CANVAS, per_unit = 2, pen_only = true }
    psk:frame({ { slot = 4, id = 4, x = 100, y = 300, tool = Sketch.TOOL_PEN } }, 1)
    psk:frame({ { slot = 4, id = 4, x = 300, y = 300, tool = Sketch.TOOL_PEN } }, 1.01)
    psk:frame({ { slot = 4, id = -1, tool = Sketch.TOOL_PEN } }, 1.02)
    check(psk:live()[1] and psk:live()[1].points[1][3] == nil, "a pen that reports no pressure draws as before too")
    -- undo / redo keep the weights; the eraser ignores pressure
    sk:undo(); sk:undo(); sk:redo()
    check(sk:live()[2].points[3][3] ~= nil, "undo and redo keep a stroke's weights")
    Sketch.range = kept_range
end)()

-- shapes, the marker and the eraser's sizes (the Kindle Scribe's tools)
;(function()
    local function sketch()
        return Sketch.new{ canvas = { x = 0, y = 0, w = 600, h = 800 }, per_unit = 1, tap_slop = 8 }
    end
    local function drag(sk, x0, y0, x1, y1, t)
        local outs = {}
        outs[1] = sk:frame({ { slot = 0, id = 1, x = x0, y = y0 } }, t)
        outs[2] = sk:frame({ { slot = 0, id = 1, x = (x0 + x1) / 2, y = (y0 + y1) / 2 } }, t + 0.01)
        outs[3] = sk:frame({ { slot = 0, id = 1, x = x1, y = y1 } }, t + 0.02)
        outs[4] = sk:frame({ { slot = 0, id = -1 } }, t + 0.03)
        return outs
    end
    local sq = Sketch.outline("square", 10, 20, 110, 220)
    check(#sq == 5 and sq[1][1] == 10 and sq[3][1] == 110 and sq[3][2] == 220 and sq[5][1] == sq[1][1] and sq[5][2] == sq[1][2],
        "a square's outline: its four corners, closed")
    local ci = Sketch.outline("circle", 0, 0, 200, 100)
    local minx, maxx, miny, maxy = math.huge, -math.huge, math.huge, -math.huge
    for _i, p in ipairs(ci) do minx, maxx, miny, maxy = math.min(minx, p[1]), math.max(maxx, p[1]), math.min(miny, p[2]), math.max(maxy, p[2]) end
    check(#ci >= 25 and math.abs(maxx - 200) < 1 and math.abs(minx) < 1 and math.abs(maxy - 100) < 1 and math.abs(miny) < 1
        and math.abs(ci[1][1] - ci[#ci][1]) < 0.001, "a circle's outline: an oval in the box dragged, closed")
    local tr = Sketch.outline("triangle", 0, 100, 100, 0)
    check(#tr == 4 and tr[1][1] == 50 and tr[1][2] == 0 and tr[2][2] == 100 and tr[3][2] == 100, "a triangle: its point up, whichever way it's dragged")
    local ar = Sketch.outline("arrow", 0, 0, 100, 0)
    check(#Sketch.outline("line", 0, 0, 5, 5) == 2 and #ar == 5 and ar[2][1] == 100 and ar[4][1] == 100 and ar[3][1] < 100 and ar[3][2] == -ar[5][2],
        "a line: two points; an arrow: the line and two barbs back from its tip")
    local sk = sketch()
    sk.tool, sk.shape, sk.width = "shape", "square", 2
    local outs = drag(sk, 100, 100, 300, 250, 1)
    local st = sk:live()[1]
    check(st and #st.points == 5 and st.points[3][1] == 300 and st.points[3][2] == 250 and st.kind == nil and st.width == 2
        and #outs[2].segments == 0 and outs[4].redraw and outs[4].stroke_done,
        "the shape tool: nothing drawn on the way, a square from where the pen landed to where it lifted (a stroke in the pen's ink)")
    -- (its outline follows the pen: shown, not drawn, and only its own part of the page asked for)
    check(type(outs[2].shape_preview) == "table" and outs[2].shape_preview.x1 >= 200 and outs[2].shape_preview.x0 <= 100 and outs[3].shape_preview == nil
        and sk.shape_preview == nil and outs[4].area and outs[4].area.x0 <= 100 and outs[4].area.x1 >= 300 and outs[4].area.x1 < 320,
        "…its outline shown as the pen goes (not at every sample: " .. Sketch.SHAPE_INTERVAL .. " s apart); gone at the lift, when only the shape's part of the page is drawn again")
    do
        local sk3 = sketch()
        sk3.tool, sk3.shape, sk3.width = "shape", "circle", 2
        sk3:frame({ { slot = 0, id = 1, x = 100, y = 100 } }, 5)
        local o1 = sk3:frame({ { slot = 0, id = 1, x = 200, y = 180 } }, 5.2)
        local p1 = sk3.shape_preview
        local o2 = sk3:frame({ { slot = 0, id = 1, x = 400, y = 300 } }, 5.4)
        local p2 = sk3.shape_preview
        check(p1 and #p1.points >= 25 and p2 and p2 ~= p1 and o1.shape_preview.x1 < 220 and o2.shape_preview.x0 <= 100 and o2.shape_preview.x1 >= 400
            and #sk3:live() == 0 and #o1.segments == 0,
            "a circle dragged out: the outline as it is at each step (nothing on the page yet); each step asks for where it is and where it was")
        sk3:frame({ { slot = 0, id = -1 } }, 5.5)
        check(sk3.shape_preview == nil and #sk3:live() == 1, "…lifted: the circle on the page, the outline put away")
    end
    check(sk:canUndo() and sk:undo() and #sk:live() == 0 and sk:redo() and #sk:live() == 1, "…undone and redone like any stroke")
    local scene = sk:scene()
    local el
    for _i, e in ipairs(scene.elements) do if e.type == "freedraw" then el = e end end
    check(el and #el.points == 5, "…sent to Memos as a stroke along its outline")
    -- draw and hold: a rough circle, held still at the end, becomes a clean one (gzreader_shapesnap.lua)
    do
        local function roughCircle(skx, hold, t0)
            local n = 40
            for i = 0, n do
                local a = 2 * math.pi * i / n
                skx:frame({ { slot = 0, id = 1, x = 300 + 100 * math.cos(a) + (i % 3) * 2, y = 400 + 100 * math.sin(a) - (i % 2) * 3 } }, t0 + i * 0.01)
            end
            local t = t0 + n * 0.01
            if hold then
                for k = 1, 8 do skx:frame({ { slot = 0, id = 1, x = 400 + (k % 2), y = 400 } }, t + k * 0.1) end
                t = t + 0.85
            end
            return skx:frame({ { slot = 0, id = -1 } }, t + 0.01)
        end
        local a = sketch(); a.snap_shapes = true
        local out = roughCircle(a, true, 10)
        local st = a:live()[1]
        local wobbly = false
        for _i, p in ipairs(st.points) do
            local r = math.sqrt((p[1] - 300) ^ 2 + (p[2] - 400) ^ 2)
            if r < 95 or r > 107 then wobbly = true end
        end
        check(out.snapped == "circle" and not wobbly and out.redraw and out.area and #a:live() == 1,
            "draw and hold: a rough circle held at its end becomes a round one, in its place (redrawn there)")
        check(a:canUndo() and a:undo() and #a:live() == 0, "…one Undo takes it away")
        local b = sketch(); b.snap_shapes = true
        local out2 = roughCircle(b, false, 20)
        check(out2.snapped == nil and #b:live()[1].points > 30, "lifted at once: left as drawn")
        local c = sketch(); c.snap_shapes = false
        local out3 = roughCircle(c, true, 30)
        check(out3.snapped == nil, "the switch off (Shapes panel): left as drawn, even held")
    end
    local sk2 = sketch()
    sk2.tool, sk2.shape = "shape", "line"
    drag(sk2, 100, 100, 102, 101, 1)
    check(#sk2:live() == 0, "a tap with a shape in hand draws nothing")
    -- the marker: as wide all along, black
    check(Sketch.TOOL_STYLE.marker.flat and not Sketch.TOOL_STYLE.marker.gray and Sketch.toolRadius("marker", 4, 0.1) == Sketch.toolRadius("marker", 4, 0.9)
        and Sketch.toolRadius("marker", 4) > Sketch.toolRadius("pen", 4)
        and table.concat(Sketch.PEN_IDS, ",") == "pen,fountain,marker,pencil,shader",
        "the marker: black, wider than the pen, the same however hard it's pressed; the pen's tools in the Scribe's order")
    -- the eraser's sizes: how near a stroke it takes it
    local sk3 = sketch()
    sk3.width = 1
    drag(sk3, 100, 300, 300, 300, 1)
    sk3.tool, sk3.eraser_width = "eraser", 1
    drag(sk3, 200, 305, 201, 306, 2)
    local near = #sk3:live()
    sk3.eraser_width = 12
    drag(sk3, 200, 305, 201, 306, 3)
    check(near == 1 and #sk3:live() == 0 and Sketch.ERASER_WIDTHS[1] == 1 and Sketch.ERASER_WIDTHS[5] == 12,
        "the eraser: Fine passes a stroke 5 px away, Heavy takes it")
end)()

-- zoomed in: the page follows a pinch as it goes, and (a pen Kindle) one finger moves it
;(function()
    local function sketch()
        local sk = Sketch.new{ canvas = { x = 0, y = 0, w = 600, h = 800 }, per_unit = 1, tap_slop = 8, pen_only = true, pen_slot = 4 }
        sk:zoomBy(2, 300, 400, 300, 400)
        return sk
    end
    local sk = sketch()
    local ox0, oy0 = sk.ox, sk.oy
    check(sk.zoomed and math.abs(sk:zoom() - 2) < 0.01, "zoomed to 2x")
    local o1 = sk:frame({ { slot = 0, id = 1, x = 300, y = 400 } }, 10)
    local o2 = sk:frame({ { slot = 0, id = 1, x = 300, y = 340 } }, 10.1)
    local o3 = sk:frame({ { slot = 0, id = 1, x = 300, y = 300 } }, 10.4)
    local mid_oy = sk.oy
    local o4 = sk:frame({ { slot = 0, id = 1, x = 300, y = 280 } }, 10.45)
    local o5 = sk:frame({ { slot = 0, id = -1 } }, 10.5)
    check(not o1.redraw and not o2.redraw and o3.redraw and o3.view and math.abs((mid_oy - oy0) - 50) < 0.5 and sk.ox == ox0,
        "a pen Kindle, zoomed: one finger moves the page while it's still down (100 px up the screen at 2x: 50 of the page), a step at a time")
    check(not o4.redraw and o5.redraw and o5.view and math.abs((sk.oy - oy0) - 60) < 0.5 and #sk:live() == 0 and not sk:canUndo(),
        "…and it settles where the finger lifts; nothing is drawn, nothing to undo")
    local un = Sketch.new{ canvas = { x = 0, y = 0, w = 600, h = 800 }, per_unit = 1, tap_slop = 8, pen_only = true, pen_slot = 4 }
    un:frame({ { slot = 0, id = 1, x = 300, y = 400 } }, 1)
    local u2 = un:frame({ { slot = 0, id = 1, x = 300, y = 200 } }, 2)
    check(not u2.redraw and un.contacts[0].kind == "ignore", "not zoomed: a finger does nothing, as before")
    -- the pen near: a hand on the screen doesn't move the page
    local pk = sketch()
    pk:frame({ { slot = 4, id = 4, x = 100, y = 100, tool = Sketch.TOOL_PEN } }, 20)
    pk:frame({ { slot = 0, id = 1, x = 300, y = 500 } }, 20.1)
    local p3 = pk:frame({ { slot = 0, id = 1, x = 300, y = 300 } }, 20.6)
    check(not p3.view and pk.contacts[0].kind == "ignore", "the pen writing: a hand resting on the zoomed page doesn't move it")
    -- a pinch follows the fingers too
    local pz = sketch()
    pz:frame({ { slot = 0, id = 1, x = 250, y = 400 } }, 30)
    pz:frame({ { slot = 0, id = 1, x = 250, y = 400 }, { slot = 1, id = 2, x = 350, y = 400 } }, 30.05)
    local z1 = pz:frame({ { slot = 0, id = 1, x = 220, y = 400 }, { slot = 1, id = 2, x = 380, y = 400 } }, 30.5)
    local zmid = pz:zoom()
    local z2 = pz:frame({ { slot = 0, id = 1, x = 200, y = 400 }, { slot = 1, id = 2, x = 400, y = 400 } }, 30.9)
    local z3 = pz:frame({ { slot = 0, id = -1 }, { slot = 1, id = 2, x = 400, y = 400 } }, 31)
    check(z1.redraw and z1.view and z1.zoom == nil and zmid > 2.4 and zmid < 3.3 and z2.redraw and math.abs(pz:zoom() - 4) < 0.05
        and z3.zoom and math.abs(z3.zoom.from - 2) < 0.01 and math.abs(z3.zoom.to - 4) < 0.05,
        "a pinch: the page zooms while the fingers are still down (2x, part of the way, 4x), told once when they lift")
end)()

-- the hand tool, and a finger moving a zoomed page while something else rests on the screen
;(function()
    local function sketch(pen_only)
        local sk = Sketch.new{ canvas = { x = 0, y = 0, w = 600, h = 800 }, per_unit = 1, tap_slop = 8, pen_only = pen_only, pen_slot = pen_only and 4 or nil }
        sk:zoomBy(2, 300, 400, 300, 400)
        return sk
    end
    -- a thumb at the screen's edge first, then a finger: the finger moves the page
    local sk = sketch(true)
    local oy0 = sk.oy
    sk:frame({ { slot = 0, id = 1, x = 20, y = 700 } }, 1)
    sk:frame({ { slot = 0, id = 1, x = 21, y = 701 } }, 3)
    sk:frame({ { slot = 0, id = 1, x = 21, y = 701 }, { slot = 1, id = 2, x = 300, y = 400 } }, 4)
    local o = sk:frame({ { slot = 0, id = 1, x = 21, y = 701 }, { slot = 1, id = 2, x = 300, y = 300 } }, 4.5)
    check(o.redraw and o.view and math.abs((sk.oy - oy0) - 50) < 0.5 and sk.stats.panned == 1,
        "a thumb resting at the edge, then a finger: the finger moves the zoomed page (it didn't: only a first, lone finger could)")
    sk:frame({ { slot = 0, id = 1, x = 21, y = 701 }, { slot = 1, id = -1 } }, 5)
    -- the thumb shuffles a little afterwards: under the limit, nothing; the next finger moves the page again
    local o2 = sk:frame({ { slot = 0, id = 1, x = 24, y = 704 } }, 6)
    sk:frame({ { slot = 0, id = 1, x = 24, y = 704 }, { slot = 2, id = 3, x = 300, y = 400 } }, 7)
    local o3 = sk:frame({ { slot = 0, id = 1, x = 24, y = 704 }, { slot = 2, id = 3, x = 300, y = 440 } }, 7.5)
    check(not o2.redraw and o3.view and sk.pan_slot == 2 and sk.stats.panned == 2, "…and again with the next finger; the thumb's small shuffle moves nothing")
    -- the pen arrives while a finger holds the page: the finger is dropped, and later fingers still move it
    sk:frame({ { slot = 4, id = 9, x = 100, y = 100, tool = Sketch.TOOL_PEN } }, 8)
    sk:frame({ { slot = 4, id = -1, tool = Sketch.TOOL_PEN } }, 8.1)
    sk:frame({ { slot = 2, id = -1 }, { slot = 0, id = -1 } }, 8.2)
    sk:frame({ { slot = 4, id = -1 } }, 12)
    sk:frame({ { slot = 1, id = 5, x = 300, y = 400 } }, 20)
    local o4 = sk:frame({ { slot = 1, id = 5, x = 300, y = 460 } }, 20.5)
    check(o4.view == true, "after the pen has come and gone: a finger moves the page as before")
    -- the hand tool: the pen moves the page and draws nothing; on a finger Kindle a finger does
    local hp = sketch(true)
    hp.tool = "hand"
    local hy0 = hp.oy
    hp:frame({ { slot = 4, id = 9, x = 300, y = 400, tool = Sketch.TOOL_PEN } }, 30)
    local h1 = hp:frame({ { slot = 4, id = 9, x = 300, y = 340, tool = Sketch.TOOL_PEN } }, 30.4)
    local h2 = hp:frame({ { slot = 4, id = -1, tool = Sketch.TOOL_PEN } }, 30.5)
    check(h1.view and #h1.segments == 0 and math.abs((hp.oy - hy0) - 30) < 0.5 and #hp:live() == 0 and not h2.stroke_done and not hp:canUndo(),
        "the hand tool: the pen moves the page (60 px up the screen at 2x: 30 of the page) and draws nothing")
    local hf = sketch(false)
    hf.tool = "hand"
    local fy0 = hf.oy
    hf:frame({ { slot = 0, id = 1, x = 300, y = 400 } }, 40)
    local f1 = hf:frame({ { slot = 0, id = 1, x = 300, y = 480 } }, 40.4)
    hf:frame({ { slot = 0, id = -1 } }, 40.5)
    hf.tool = "pen"
    hf:frame({ { slot = 0, id = 1, x = 300, y = 400 } }, 41)
    hf:frame({ { slot = 0, id = 1, x = 320, y = 420 } }, 41.1)
    hf:frame({ { slot = 0, id = -1 } }, 41.2)
    check(f1.view and math.abs((hf.oy - fy0) + 40) < 0.5 and #hf:live() == 1, "…a finger Kindle: a finger moves the page with the hand, and draws again with the pen")
end)()

-- the pencil's ink as a picture for Memos
;(function()
    local function sketch()
        return Sketch.new{ canvas = { x = 0, y = 0, w = 600, h = 800 }, per_unit = 2, tap_slop = 8 }
    end
    local function line(sk, y, t)
        sk:frame({ { slot = 0, id = 1, x = 100, y = y } }, t)
        sk:frame({ { slot = 0, id = 1, x = 300, y = y } }, t + 0.01)
        sk:frame({ { slot = 0, id = 1, x = 500, y = y } }, t + 0.02)
        sk:frame({ { slot = 0, id = -1 } }, t + 0.03)
    end
    local sk = sketch()
    sk.width = 7
    line(sk, 100, 1)
    sk.writing = "pencil"
    line(sk, 200, 2)
    line(sk, 300, 3)
    -- saved: the pencil's strokes are ordinary see-through strokes, shown, with their tool
    -- (Memos' editor can move and erase them; the owner, 2026-11-17), and no picture of them
    local scene = sk:scene()
    local shown, pictures = 0, 0
    for _i, e in ipairs(scene.elements) do
        if e.type == "freedraw" and e.customData and e.customData.gzTool == "pencil" and e.opacity == 70 then shown = shown + 1 end
        if e.type == "image" then pictures = pictures + 1 end
    end
    check(shown == 2 and pictures == 0 and Sketch.pencilLayer == nil and Sketch.hidePencil == nil,
        "saved for Memos: the pencil's strokes shown (see-through, their tool kept), editable there; no picture of them")
    -- a drawing saved by the betas that hid the strokes under a picture of them: opened, the
    -- strokes are the pencil's, the picture and its file dropped; saved again, they show
    for _i, e in ipairs(scene.elements) do
        if e.type == "freedraw" and e.customData and e.customData.gzTool == "pencil" then e.opacity = 0 end
    end
    table.insert(scene.elements, 1, { id = "layer", type = "image", locked = true, fileId = "f1", x = 0, y = 0, width = 10, height = 10,
        customData = { gzLayer = "pencil" } })
    scene.files = { f1 = { dataURL = "x" }, other = { dataURL = "y" } }
    local back = Sketch.fromScene(scene, { canvas = { x = 0, y = 0, w = 600, h = 800 }, per_unit = 2, tap_slop = 8 })
    local kinds = {}
    for _i, st in ipairs(back:live()) do kinds[#kinds + 1] = st.kind or "pen" end
    local again = back:scene()
    local has_layer, reshown = false, 0
    for _i, e in ipairs(again.elements) do
        if e.id == "layer" then has_layer = true end
        if e.type == "freedraw" and e.customData and e.customData.gzTool == "pencil" and e.opacity == 70 then reshown = reshown + 1 end
    end
    check(table.concat(kinds, ",") == "pen,pencil,pencil" and #back.locked == 0 and not has_layer and again.files.f1 == nil and again.files.other ~= nil
        and reshown == 2,
        "a drawing with the pencil as a picture (an earlier beta's): pen, pencil, pencil; the picture and its file dropped, the strokes shown again when saved")
end)()

print("== writing widths and graphite")
;(function()
    for _, unit in ipairs({0.92, 1.7, 2}) do
        local page = {fit = {per_unit = unit}, per_unit = unit * 2}
        local distinct = true
        for _, kind in ipairs(Sketch.TOOL_IDS) do
            local last = 0
            for _, size in ipairs(Sketch.WIDTHS) do
                local w = Sketch.nibWidth(kind, size, page)
                local r = Sketch.toolRadius(kind, Sketch.radiusFor(w, unit), 0.5)
                if r <= last or w ~= Sketch.nibWidth(kind, size, {per_unit = unit}) then distinct = false end
                last = r
            end
        end
        check(distinct, "five distinct sizes on fitted paper, unchanged by zoom at " .. unit)
    end
    local opts = {canvas=CANVAS, per_unit=2}
    local sk = Sketch.new(opts)
    for _,kind in ipairs(Sketch.TOOL_IDS) do
        local last, distinct = 0, true
        for _,size in ipairs(Sketch.WIDTHS) do
            local width = Sketch.nibWidth(kind, size)
            local radius = Sketch.toolRadius(kind, sk:radius(width), 0.5, 0)
            if radius <= last then distinct = false end
            last = radius
            sk.writing, sk.width = kind, width
            local y = 200+#sk.strokes*25
            run(sk, {{finger(0,150,y)}, {finger(0,230,y)}, {lift(0)}})
        end
        check(distinct, kind .. " has five increasing tip sizes at 300 dpi")
    end
    local back = Sketch.fromScene(Drawing.decode(Drawing.encode(sk:scene())), opts)
    local same = #back.strokes == #sk.strokes
    local phase, layers = nil, 0
    for i,st in ipairs(back.strokes) do
        local old = sk.strokes[i]
        if st.kind ~= old.kind or math.abs(old.width-st.width) > 0.001 or old.tooth ~= st.tooth then same=false end
        if st.kind == "pencil" and st.tooth ~= phase then layers,phase=layers+1,st.tooth end
    end
    check(same and layers==5, "wide washes and each pencil pass retain their size and grain on reopening")
    local mid = Sketch.grainDensity("pencil",0.5,1)
    local function coverage(weight, dx, dy, ux, uy)
        local n = 0
        local density = Sketch.grainDensity("pencil", weight, 1)
        for y = 0, 63 do for x = 0, 63 do
            if Sketch.sideHit(x, y, density, dx, dy, 1, ux / 20, uy / 20) then n = n + 1 end
        end end
        return n
    end
    local ridge = coverage(0.5, -8, 0, 1, 0)
    check(ridge > 2 * coverage(0.5, 8, 0, 1, 0) and ridge == coverage(0.5, 0, -8, 0, 1)
        and coverage(0.5, 0, -12, 1, 0) == 0, "side shading has a rotating dark edge and a narrow contact across the lead")
    check(coverage(0.1, -8, 0, 1, 0) < ridge and coverage(0.9, -8, 0, 1, 0) > ridge,
        "pressing the tilted pencil fills in more of the tooth")
    local first,both,edge=0,0,0
    for y=0,80 do for x=0,80 do
        local hit = Sketch.grainHit(x,y,mid,0,32)
        if hit then first=first+1 end
        if hit or Sketch.grainHit(x+85,y+98,mid,0,32) then both=both+1 end
        if Sketch.grainHit(x,y,mid,900,32) then edge=edge+1 end
    end end
    check(first>500 and both>first and both<6200 and edge<first/4, "a second shading pass deepens a soft-edged patch")
end)()

-- the pencil's grain
;(function()
    local lo, hi, sum, same = 1, 0, 0, true
    for y = 0, 99 do
        for x = 0, 99 do
            local g = Sketch.grain(x, y)
            lo, hi, sum = math.min(lo, g), math.max(hi, g), sum + g
            if g ~= Sketch.grain(x, y) then same = false end
        end
    end
    check(same and lo >= 0 and hi < 1 and lo < 0.1 and hi > 0.9 and math.abs(sum / 10000 - 0.5) < 0.03,
        "the paper's tooth: between 0 and 1, the same for a pixel every time, even over a patch (mean " .. string.format("%.2f", sum / 10000) .. ")")
    check(Sketch.grain(3, 9) == Sketch.grain(259, 9) and Sketch.grain(3, 9) == Sketch.grain(3, 265) and Sketch.grain(-1, -1) == Sketch.grain(255, 255),
        "…worked out once for a 256-pixel patch that repeats (looked up, not worked out, for each pixel of a line)")
    local function covered(density, d2, r)
        local n = 0
        for y = 0, 99 do for x = 0, 99 do if Sketch.grainHit(x, y, density, d2, r) then n = n + 1 end end end
        return n / 10000
    end
    local light, mid, hard = Sketch.grainDensity("pencil", 0.1), Sketch.grainDensity("pencil"), Sketch.grainDensity("pencil", 1)
    check(light < mid and mid < hard and light >= 0.4 and hard <= 0.85 and Sketch.grainDensity("pen", 0.5) == nil and Sketch.grainDensity("highlighter") == nil
        and Sketch.grainDensity("fountain", 1) == nil,
        "only the pencil has a grain; it covers more of the paper the harder it's pressed")
    local cl, cm, ch, edge = covered(light, 0, 6), covered(mid, 0, 6), covered(hard, 0, 6), covered(mid, 36, 6)
    check(cl > 0.15 and cl < cm and cm < ch and ch < 0.97 and edge < cm * 0.75,
        string.format("…%.0f%%, %.0f%%, %.0f%% of a line's pixels marked (light, as drawn without pressure, pressed); fewer at its edge (%.0f%%)",
            cl * 100, cm * 100, ch * 100, edge * 100))
end)()

print("== writing turned into text (handwriting to text)")
;(function()
    local DrawText = require("gzreader_drawtext")
    local sk = Sketch.new({ canvas = CANVAS, per_unit = 2 })
    local a = { points = { { 100, 100 }, { 140, 100 } }, width = 2, kind = "pen", hw = true }
    local b = { points = { { 160, 100 }, { 200, 110 } }, width = 2, kind = "pen", hw = true }
    sk.strokes = { a, b }
    local el = DrawText.element(50, 50, 200, "hello", "#1e1e1e")
    sk:convertWriting({ a, b }, el)
    check(#sk:live() == 0 and #sk:liveTexts() == 1 and sk:liveTexts()[1].text == "hello", "the writing goes, a text box with its words comes")
    local c = { points = { { 220, 100 }, { 260, 100 } }, width = 2, kind = "pen", hw = true }
    sk.strokes[#sk.strokes + 1] = c
    sk:convertWriting({ c }, el, { text = "hello world" })
    check(#sk:live() == 0 and #sk:liveTexts() == 1 and el.text == "hello world", "more writing: its words at the end of the same box")
    sk:undo()
    check(#sk:live() == 1 and sk:live()[1] == c and el.text == "hello" and c.hw == nil,
        "one Undo: that writing back as ink (not read again by itself), the box as it was")
    sk:undo()
    check(#sk:live() == 3 and #sk:liveTexts() == 0, "…another: all the writing back, no box")
    sk:redo()
    check(#sk:live() == 1 and #sk:liveTexts() == 1 and el.text == "hello", "Redo: the box again, the writing gone")
    sk:redo()
    check(#sk:live() == 0 and el.text == "hello world", "…and the rest")
    local s2 = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT, per_unit = 2 }
    s2.hw = true
    run(s2, { { hover(300, 300) }, { pen(300, 300) }, { pen(320, 310) }, { pen(340, 300) }, { hover(340, 300) }, { penGone() } }, 0)
    check(s2:live()[1] and s2:live()[1].hw == true, "a stroke written with the text tool's Write is marked to be read")
end)()

print("== one eraser pass over text, stamps and shapes")
;(function()
    for _,parts in ipairs({false,true}) do
        local opts = { canvas = CANVAS, per_unit = 2, pen_slot = PEN_SLOT }
        local sk = Sketch.new(opts)
        sk.tool, sk.erase_parts = "sticker", parts
        local stamp = sk:addPicture("data:image/png;base64,iVBORw0KGgo=", "image/png", 30, 30, 70, 100)
        stamp.customData = { gzSticker=true }
        local photo = sk:addPicture("data:image/jpeg;base64,AA==", "image/jpeg", 40, 40, 100, 100)
        local shape = { type="rectangle", x=180, y=80, width=60, height=40, strokeWidth=2 }
        local locked = { type="ellipse", x=280, y=80, width=60, height=40, locked=true }
        for _,el in ipairs({shape,locked}) do
            table.insert(sk.locked,el)
            table.insert(sk.base.elements,el)
        end
        sk:addText({type="text", x=120, y=80, width=30, height=40, text="Hello"})
        sk.strokes = { {points={{700,100},{700,300}},width=2,kind="pen"} }
        local before = #sk.history
        sk:frame({pen(420,300,ERASER)},0)
        sk:frame({hover(420,300,ERASER)},0.1)
        check(#sk.history == before, "empty centre of a hollow shape is safe")
        sk:frame({pen(50,300,ERASER)},1)
        local out = sk:frame({pen(800,300,ERASER)},1.1)
        sk:frame({hover(800,300,ERASER)},1.2)
        check(out.redraw and not out.area and #sk.history == before+1 and #sk.locked==2
            and sk.locked[1]==photo and sk.locked[2]==locked and #sk:liveTexts()==0
            and #sk:live()==(parts and 2 or 0), "eraser end overrides stamp tool and keeps photos and locked shapes")
        local saved = Sketch.fromScene(sk:scene(),opts)
        check(#saved.locked==2 and #saved:liveTexts()==0, "erased objects stay gone on reopening")
        check(sk:undo() and #sk:liveTexts()==1 and sk.locked[1]==stamp and sk.locked[3]==shape
            and #sk:live()==1, "one undo restores the pass in layer order")
        check(sk:redo() and #sk.locked==2 and #sk:liveTexts()==0, "redo removes all objects again")
    end
end)()

print("== sticker recognition and shape fills")
;(function()
    local sk = Sketch.new{canvas=CANVAS, per_unit=2, pen_slot=PEN_SLOT}
    local url = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAFAAAABQ"
    sk:addPicture(url, "image/png", 40, 40, 80, 80)
    local photo = sk:addPicture(url, "image/png", 40, 40, 80, 80)
    photo.customData = { gzSticker=false }
    sk.tool, sk.side_button, sk.shortcut = "text", true, "eraser"
    sk:frame({pen(160,260)},1)
    sk:frame({hover(160,260)},1.1)
    check(#sk.locked==1 and sk.locked[1]==photo, "pen shortcut erases an older stamp but keeps a tagged photo")
    local circle = {type="ellipse",x=150,y=100,width=80,height=80,backgroundColor="#ff0000"}
    table.insert(sk.locked,circle)
    sk.tool,sk.side_button = "eraser",false
    sk:frame({finger(0,380,380)},2)
    sk:frame({lift(0)},2.1)
    check(#sk.locked==1 and sk:undo() and sk.locked[2]==circle, "finger eraser hits a shape's fill")
end)()

print("== erase just the touched parts")
;(function()
    local sk = Sketch.new{ canvas = CANVAS, per_unit = 2, pen_slot = PEN_SLOT }
    local original = { points = { { 50, 150, 0.2, 0.1 }, { 950, 150, 0.8, 0.9 } },
        kind = "fountain", color = "#1971c2", width = 2 }
    sk.strokes = { original }
    sk.erase_parts = true
    sk:frame({ pen(500, 180, ERASER) }, 1)
    local change = sk:frame({ pen(500, 320, ERASER) }, 1.1)
    check(change.redraw and change.area and change.area.x1 - change.area.x0 < 100,
        "a fast eraser crossing refreshes a narrow strip of a long line")
    sk:frame({ pen(500, 250, ERASER) }, 1.15)
    sk:frame({ pen(540, 250, ERASER) }, 1.2)
    sk:frame({ hover(540, 250, ERASER) }, 1.3)
    local a, b = unpack(sk:live())
    check(#sk:live() == 2 and a.points[1][1] == 50 and a.points[2][1] < 500 and b.points[1][1] > 540 and b.points[2][1] == 950,
        "cut between two sparse points, continue along the line, keep the ends")
    check(a.color == original.color and b.kind == original.kind and a.width == 2 and math.abs(a.points[2][3] - 0.5) < 0.03
        and math.abs(b.points[1][4] - 0.54) < 0.03, "cut boundaries interpolate pressure and tilt and keep the brush")
    check(#sk.history == 1 and #sk.strokes == 3 and sk:undo() and #sk:live() == 1 and sk:live()[1] == original,
        "one undo per drag, no trace of intermediate cuts")
    check(sk:redo() and #sk:live() == 2 and sk:live()[2] == b, "redo restores exactly the same pieces")
    sk:setView(4, 0, 0)
    check(original.points[1][1] == 100 and a.points[1][1] == 100, "zoom moves each point once")
    sk:setView(2, 0, 0)
    local reopened = Sketch.fromScene(sk:scene(), { canvas = CANVAS, per_unit = 2 })
    check(#reopened:live() == 2 and not reopened:strokeAt(500, 150, 1) and reopened:live()[1].kind == "fountain",
        "save and reopen keep the gap and the tool")
    reopened.erase_parts, reopened.tool = true, "eraser"
    local second = reopened:live()[2].el
    run(reopened, { { finger(0, 220, 250) }, { lift(0) } })
    local scene = reopened:scene()
    check(#scene.elements == 3 and scene.elements[3] == second and scene.elements[1].id ~= scene.elements[2].id
        and scene.elements[1].strokeColor == "#1971c2", "recut a saved line in its own layer with fresh ids")
    check(reopened:undo() and #reopened:scene().elements == 2 and reopened:redo() and #reopened:live() == 3, "undo and redo an imported line")
    local dots = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    dots.tool, dots.erase_parts = "eraser", true
    dots.strokes = { { points = { { 50, 50 } }, width = 1 }, { points = { { 50, 50 }, { 50, 50 } }, width = 2 },
        { points = { { 200, 50 }, { 300, 50 } }, width = 1 } }
    run(dots, { { finger(0, 50, 150) }, { lift(0) } })
    check(#dots:live() == 1 and dots:undo() and #dots:live() == 3, "a tap removes overlapping dots and repeated points")
    run(dots, { { finger(0, 700, 700) }, { lift(0) } })
    check(dots:canRedo() and #dots.history == 0, "missing ink leaves redo alone")
    local zig = Sketch.new{ canvas = CANVAS, per_unit = 2 }
    zig.tool, zig.erase_parts = "eraser", true
    zig.strokes = { { points = { { 50, 100 }, { 500, 100 }, { 500, 300 }, { 50, 300 } }, width = 2 } }
    run(zig, { { finger(0, 200, 130) }, { finger(0, 200, 450) }, { lift(0) } })
    check(#zig:live() == 3 and not zig:strokeAt(200, 100, 1) and not zig:strokeAt(200, 300, 1) and zig:strokeAt(500, 200, 1),
        "a single sweep can split the same bent line twice")
end)()

print("== the eraser on a full page: only strokes near it tested point by point")
;(function()
    local sk = Sketch.new({ canvas = CANVAS, per_unit = 2 })
    -- (a page of handwriting: 300 strokes of 400 points, lines of words)
    local rnd = 12345
    local function r() rnd = (rnd * 1103515245 + 12345) % 2147483648; return rnd / 2147483648 end
    for s = 1, 300 do
        local pts = {}
        local x0, y0 = 20 + (s % 15) * 64, 30 + math.floor(s / 15) * 60
        for j = 1, 400 do pts[j] = { x0 + j * 0.15 + 6 * math.sin(j / 7), y0 + 18 * math.sin(j / 23) } end
        sk.strokes[#sk.strokes + 1] = { points = pts, width = 2, kind = "pen" }
    end
    -- the old way: every segment of every stroke
    local function brute(x, y, reach)
        for i = #sk.strokes, 1, -1 do
            local st = sk.strokes[i]
            if not st.gone then
                local rr = reach + sk:radius(st.width)
                local pts = st.points
                for j = 2, #pts do
                    if Sketch.distToSegment(x, y, pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2]) <= rr then return st end
                end
            end
        end
    end
    local same, hits = true, 0
    for _k = 1, 400 do
        local x, y = r() * 1000, r() * 1300
        local a, b = sk:strokeAt(x, y, 6), brute(x, y, 6)
        if a ~= b then same = false end
        if a then hits = hits + 1 end
    end
    check(same and hits > 20, "the stroke found under the eraser is the one every point's test finds (400 places, " .. hits .. " on a stroke)")
    local t0 = os.clock()
    for _k = 1, 200 do sk:strokeAt(r() * 1000, r() * 1300, 6) end
    local fast = os.clock() - t0
    t0 = os.clock()
    for _k = 1, 200 do brute(r() * 1000, r() * 1300, 6) end
    local slow = os.clock() - t0
    check(fast * 5 < slow, string.format("…and much quicker: %.1f ms against %.1f ms for 200 places", fast * 1000, slow * 1000))
    -- the boxes follow the points: a stroke moved (the lasso: new points), drawn on, zoomed (moved in place)
    local st = sk.strokes[1]
    local far = { 900, 1250 }
    check(sk:strokeAt(far[1], far[2], 4) ~= st, "…a stroke away from the eraser isn't found")
    local moved = {}
    for j, p in ipairs(st.points) do moved[j] = { p[1] + far[1] - st.points[1][1], p[2] + far[2] - st.points[1][2] } end
    st.points = moved
    check(sk:strokeAt(far[1], far[2], 4) == st, "…moved there with the lasso (its points another table): found there")
    st.points[#st.points + 1] = { 700, 1200 }
    check(sk:strokeAt(700, 1200, 4) == st, "…drawn on (more points): found at its new end")
    for _j, p in ipairs(st.points) do p[1], p[2] = p[1] - 300, p[2] - 300 end
    check(sk:strokeAt(400, 900, 4) == st and sk:strokeAt(700, 1200, 1) ~= st, "…moved in place (zoom): found where it is now, not where it was")
    local dot = { points = { { 50, 1290 } }, width = 2, kind = "pen" }
    sk.strokes[#sk.strokes + 1] = dot
    check(sk:strokeAt(52, 1290, 2) == dot, "…a dot (one point) is found too")
    -- a stroke's box (the place a rubbed-out stroke leaves, drawn again) from the eraser's index while
    -- that's right for its points: no walk through every point; moved, from its points again
    local function walked(s)
        local r = Sketch.toolRadius(s.kind, sk:radius(s.width), 1, 1) + 2
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for _j, p in ipairs(s.points) do
            x0, y0, x1, y1 = math.min(x0, p[1]), math.min(y0, p[2]), math.max(x1, p[1]), math.max(y1, p[2])
        end
        return math.floor(x0 - r), math.floor(y0 - r), math.ceil(x1 + r), math.ceil(y1 + r)
    end
    local function sameBox(s)
        local bx = sk:strokeBox(s)
        local x0, y0, x1, y1 = walked(s)
        return bx ~= nil and bx.x0 == x0 and bx.y0 == y0 and bx.x1 == x1 and bx.y1 == y1
    end
    local s2 = sk.strokes[2]
    local indexed = Sketch.hitIndex(s2) ~= nil and s2._hit ~= nil
    local same_indexed = sameBox(s2)
    s2._hit.x0 = s2._hit.x0 - 50 -- (the index's box changed by hand: the box given follows it, so it's the index's)
    local from_index = sk:strokeBox(s2).x0 == walked(s2) - 50
    s2._hit.x0 = s2._hit.x0 + 50
    local moved2 = {}
    for j, p in ipairs(s2.points) do moved2[j] = { p[1] + 100, p[2] + 40 } end
    s2.points = moved2
    local follows = sameBox(s2) and s2._hit.pts ~= moved2
    local plain = { points = { { 10, 10 }, { 30, 20 } }, width = 2, kind = "pen" }
    check(indexed and same_indexed and from_index and follows and sameBox(plain) and plain._hit == nil,
        "a stroke's box (what a rubbed-out stroke's place repaints) comes from the eraser's index while it's right, the same as through every point; moved: from its points again")
end)()

print("== Tidy handwriting (gzreader_tidy.lua): level lines, even size and spacing, one Undo")
;(function()
    local Tidy = require("gzreader_tidy")
    -- a "word": `n` letters, each a zigzag stroke `h` tall, from x along a line
    -- through (x0, y0) at `slope`; letters 1.0·h apart
    local function word(x, y0, x0, slope, n, h, extra)
        local strokes = {}
        for k = 0, n - 1 do
            local lx = x + k * h * 0.9
            local base = y0 + (lx - x0) * slope
            strokes[#strokes + 1] = { points = { { lx, base }, { lx + h * 0.3, base - h }, { lx + h * 0.6, base }, { lx + h * 0.75, base - h * 0.5 } }, width = 2 }
        end
        if extra then -- a dot above the second letter (an i's)
            local lx = x + h * 0.9
            local base = y0 + (lx - x0) * slope
            strokes[#strokes + 1] = { points = { { lx + 4, base - h * 1.5 }, { lx + 5, base - h * 1.5 - 1 } }, width = 2 }
        end
        return strokes
    end
    local function all(...)
        local out = {}
        for _i, t in ipairs({ ... }) do for _k, st in ipairs(t) do out[#out + 1] = st end end
        return out
    end
    -- line 1: uphill (8°), the third word bigger, uneven gaps; line 2 further down
    local slope = math.tan(math.rad(-8))
    local w1, w2 = word(100, 300, 100, slope, 4, 40, true), word(330, 300, 100, slope, 3, 40)
    local w3, w4 = word(520, 300, 100, slope, 3, 56), word(800, 300, 100, slope, 2, 40)
    local l2 = word(100, 600, 100, 0, 5, 40)
    local shape = { points = { { 50, 50 }, { 900, 50 } }, shape = "line", width = 2 }
    local strokes = all(w1, w2, w3, w4, l2, { shape })
    local items = {}
    for _i, st in ipairs(Tidy.writing(strokes)) do items[#items + 1] = { b = Tidy.box(st.points) } end
    local H = Tidy.letterHeight(items)
    local lines = Tidy.lines(items, H)
    check(#Tidy.writing(strokes) == #strokes - 1 and #lines == 2, "Tidy: shapes left out; the writing in two lines (" .. #lines .. ")")
    check(#Tidy.words(lines[2], H) == 1 and #Tidy.words(lines[1], H) == 4, "Tidy: a line's words told apart by the gaps")
    -- a sketch to undo in
    local sk = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT }
    for _i, st in ipairs(strokes) do sk.strokes[#sk.strokes + 1] = st end
    local before = {}
    for _i, st in ipairs(strokes) do before[st] = { st.points[1][1], st.points[1][2] } end
    local changed, area, sum = Tidy.apply(sk, strokes)
    check(changed and area ~= nil and sum.lines == 2 and sum.turned == 1 and #sk.history == 1 and sk.history[1].kind == "move",
        "Tidy: done as one step (the uphill line turned level)")
    -- level: every word's baseline on line 1 within a pixel or two of the others
    local function base(ws)
        local ys = {}
        for _i, st in ipairs(ws) do
            local b = Tidy.box(st.points)
            if b.h > 20 then ys[#ys + 1] = b.y1 end
        end
        table.sort(ys)
        return ys[1], ys[#ys]
    end
    local lo, hi = base(all(w1, w2, w3, w4))
    check(hi - lo <= 3, ("Tidy: the line's words on one level baseline (%.1f to %.1f)"):format(lo, hi))
    -- even size: the big word brought towards the others (at most a fifth smaller)
    local big = Tidy.box(w3[1].points).h
    check(big < 54 and big >= 56 * 0.8 - 1, ("Tidy: the bigger word made nearer the others' size (%.1f, was 56)"):format(big))
    -- even spacing
    local function box(ws)
        local x0, x1 = math.huge, -math.huge
        for _i, st in ipairs(ws) do local b = Tidy.box(st.points); x0, x1 = math.min(x0, b.x0), math.max(x1, b.x1) end
        return x0, x1
    end
    local a0, a1 = box(w1); local b0, b1 = box(w2); local c0, c1 = box(w3); local d0 = box(w4)
    local g1, g2, g3 = b0 - a1, c0 - b1, d0 - c1
    check(math.abs(g1 - g2) <= 1.5 and math.abs(g2 - g3) <= 1.5, ("Tidy: the gaps between words the same (%.0f, %.0f, %.0f)"):format(g1, g2, g3))
    -- the dot went with its word; the shape and the straight line below didn't move
    local dot = w1[#w1]
    local dotb, letter = Tidy.box(dot.points), Tidy.box(w1[2].points)
    check(dotb.y1 < letter.y0 and math.abs(dotb.cx - letter.cx) < 25, "Tidy: an i's dot stays over its letter")
    check(shape.points[1][2] == 50 and l2[1].points[1][1] == before[l2[1]][1] and l2[1].points[1][2] == before[l2[1]][2],
        "Tidy: a shape, and a line already tidy, left as they were")
    -- one Undo puts it all back; Redo again
    sk:undo()
    local back = true
    for _i, st in ipairs(strokes) do
        if st.points[1][1] ~= before[st][1] or st.points[1][2] ~= before[st][2] then back = false end
    end
    check(back, "Tidy: one Undo puts the writing back as it was")
    sk:redo()
    check(math.abs(Tidy.box(w3[1].points).h - big) < 0.01, "Tidy: Redo tidies it again")
    -- already tidy: nothing to do, no step
    local sk2 = Sketch.new{ canvas = CANVAS, pen_only = true, pen_slot = PEN_SLOT }
    local tidy = all(word(100, 300, 100, 0, 3, 40), word(260, 300, 100, 0, 3, 40))
    local c2 = Tidy.apply(sk2, tidy)
    check(c2 == false and #sk2.history == 0, "Tidy: writing already tidy: nothing changed, no Undo step")
    check(Tidy.apply(sk2, {}) == false and Tidy.apply(sk2, { shape }) == false, "Tidy: nothing chosen, or only shapes: nothing done")
end)()

print(string.format("sketch: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
