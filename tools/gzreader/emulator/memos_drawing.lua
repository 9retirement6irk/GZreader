-- Memos' own drawings on the drawing screen: what its sheet makes in scene
-- format versions 2 and 3 (sticky notes, words in shapes and on arrows, its
-- highlighter, strokes its eraser cut, curved arrows, heads at both ends,
-- ruled paper, a step marker), and a drawing from a later version.
-- A touch model with a pen or without (scribe, pw3, kt).
--   GZ_MEMOS_MEDIA=<repo>/tools/gzreader/tests/media GZ_EMU_MODEL=scribe GZ_EMU_TREE=<tree>/koreader \
--     run.sh memos_drawing.lua <out>
--   GZ_MEMOS_COLOUR=1: as a colour Kindle (Scribe Colorsoft) has it: colour switched on before the drawing
--     opens, and each shot the screen painted again onto a colour canvas (the emulator's screen is grey).
-- It opens media/memos-v3.canvas.png and memos-v2.canvas.png (made with memos' engine: tests/memos_engine.py)
-- and memos-newer.canvas.png (stored as version 4); draws one stroke on the first; taps Done. The pages as they were handed back
-- are kept in <out> (page-1.canvas.png …), to open in memos' engines (tests/memos_engine.py check <out>, and
-- same <out>/page-1.canvas.png media/memos-v3.canvas.png). Checks go to <out>/memos-drawing-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function fm() return require("apps/filemanager/filemanager").instance end
local function plugin() return fm() and fm().gzreader end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function screen() return find("gz_drawscreen") end
local MODEL = os.getenv("GZ_EMU_MODEL") or "pw3"
local MEDIA = os.getenv("GZ_MEMOS_MEDIA")
local COLOUR = os.getenv("GZ_MEMOS_COLOUR") == "1"
local PEN = MODEL == "scribe"
local WORK, handed
local function readFile(path) local f = io.open(path, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function writeFile(path, data) local f = assert(io.open(path, "wb")); f:write(data); f:close() end

local function colourOn()
    local Device = require("device")
    local Screen = Device.screen
    Screen.isColorEnabled = function() return true end
    Screen.isColorScreen = function() return true end
    Device.hasColorScreen = function() return true end
    require("gzreader_colour").enabled = function() return true end
    pcall(function() require("ffi/mupdf").color = true end)
    pcall(function() require("ffi/pic").color = true end)
    pcall(function() require("document/canvascontext"):setColorRenderingEnabled(true) end)
end
-- (a colour shot: everything on screen painted again onto a colour canvas)
local function shot(E, name)
    if not COLOUR then return E.shot(name) end
    local Blitbuffer = require("ffi/blitbuffer")
    local Screen = require("device").screen
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function()
        for _i, w in ipairs(UIM()._window_stack) do w.widget:paintTo(bb, w.x or 0, w.y or 0) end
    end)
    if ok then bb:writePNG(E.out .. "/" .. name .. ".png") end
    E.say("colour shot", name, ok and "" or tostring(err))
    bb:free()
end
-- a pixel of the page (canvas pixels → what the drawing screen holds): r, g, b on the screen; the ink there (0 solid … 255 none)
local function at(d, sx, sy)
    local x, y = d.sketch:toCanvas(sx, sy)
    x, y = math.floor(x + 0.5), math.floor(y + 0.5)
    local c = d.canvas_bb:getPixel(x, y):getColorRGB32()
    return c.r, c.g, c.b, d.ink_bb:getPixel(x, y):getColor8().a
end
local function inkNear(d, sx, sy, r)
    local x, y = d.sketch:toCanvas(sx, sy)
    x, y = math.floor(x + 0.5), math.floor(y + 0.5)
    for dy = -r, r do for dx = -r, r do
        if d.ink_bb:getPixel(x + dx, y + dy):getColor8().a < 128 then return true end
    end end
    return false
end

add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    if COLOUR then colourOn() end
    local Drawing = require("gzreader_drawing")
    local Json = require("gzreader_json")
    WORK = E.out .. "/work"
    os.execute("mkdir -p '" .. WORK .. "'")
    local v3, v2 = MEDIA and readFile(MEDIA .. "/memos-v3.canvas.png"), MEDIA and readFile(MEDIA .. "/memos-v2.canvas.png")
    check(v3 ~= nil and v2 ~= nil, "the drawings made with memos' engine are there (GZ_MEMOS_MEDIA)")
    if not (v3 and v2) then return end
    writeFile(WORK .. "/drawing-20261221-090000.canvas.png", v3)
    writeFile(WORK .. "/drawing-20261221-090100.canvas.png", v2)
    local scene, why = Drawing.readScene(v3)
    check(scene ~= nil and scene.version == 3 and #scene.elements == 17, "the version 3 drawing reads on the Kindle (" .. tostring(why) .. ")")
    -- the Kindle's own JSON library: a null read as nothing, written back as a null
    local line
    for _i, el in ipairs(scene and scene.elements or {}) do if el.id == "yes" then line = el end end
    check(Json.fast == true, "KOReader's rapidjson is the JSON library in use")
    check(line ~= nil and line.endArrowhead == nil and line.label ~= nil and type(line.label) == "table" and Drawing.nullsOf(line) ~= nil
        and Drawing.nullsOf(line).endArrowhead == true, "a null memos wrote is nothing in the scene, and remembered")
    local text = scene and Drawing.encode(scene) or ""
    check(text:find('"endArrowhead":null', 1, true) ~= nil and text:find('"startBinding":null', 1, true) ~= nil and text:find('"version":3', 1, true) ~= nil,
        "…and written back as null, in a version 3 scene")
    -- a drawing stored as a later version of the format: media/memos-newer.canvas.png, the one to try on
    -- a Kindle (made with memos' engine, stored as version 4); without it, the drawing above stored as one
    local later = readFile(MEDIA .. "/memos-newer.canvas.png")
    if not later and scene then
        scene.version = 4
        later = assert(Drawing.withScene(v3, scene))
    end
    if later then writeFile(WORK .. "/drawing-20270101-090000.canvas.png", later) end
    E.say("model", MODEL, "pen:", tostring(PEN), "colour:", tostring(COLOUR), "rapidjson:", tostring(Json.fast))
    require("gzreader_drawscreen").show{
        plugin = plugin(), title = "From Memos",
        pages = {
            { path = WORK .. "/drawing-20261221-090000.canvas.png", filename = "drawing-20261221-090000.canvas.png" },
            { path = WORK .. "/drawing-20261221-090100.canvas.png", filename = "drawing-20261221-090100.canvas.png" },
            { path = WORK .. "/drawing-20270101-090000.canvas.png", filename = "drawing-20270101-090000.canvas.png" },
        },
        on_done = function(res) handed = res end,
    }
end, after = 6 })
add({ fn = function(E)
    local d = screen()
    check(d ~= nil and top() == d, "the drawing screen opens on it")
    if not d then return end
    local sk = d.sketch
    local kinds = {}
    for _i, st in ipairs(sk.strokes) do kinds[st.kind or "pen"] = (kinds[st.kind or "pen"] or 0) + 1 end
    check(#sk.strokes == 7 and kinds.highlight == 3 and kinds.drawn == 2 and kinds.pen == 2 and #sk.locked == 9 and d.page.broken == nil and not sk.read_only,
        "version 3: 3 strokes of memos' highlighter, 2 stored as drawn, 2 pen strokes, 9 shapes and lines; a page to draw on")
    E.say("page 1: per unit", sk.per_unit, "canvas", d.canvas.w, d.canvas.h, "colour layer", tostring(d.color_bb ~= nil), "ink colours", tostring(d.tint_bb ~= nil))
    -- what's painted, with KOReader's own fonts
    local r, g, b, ink = at(d, 140, 400)
    E.say("the note's fill:", r, g, b, "ink", ink)
    if COLOUR then
        check(r == 255 and g == 236 and b == 153 and ink == 255, "the sticky note is filled with its yellow")
        r, g, b = at(d, 432, 40)
        check(r == 211 and g == 249 and b == 216, "the diamond with its green")
        r, g, b = at(d, 700, 70)
        check(r == 25 and g == 113 and b == 194, "the ellipse's outline in its blue")
        r, g, b = at(d, 350, 255)
        check(r == 255 and g == 234 and b == 157, "the highlight: the page multiplied by its yellow at half strength (" .. r .. "," .. g .. "," .. b .. ")")
    else
        check(r == 232 and ink == 255, "the sticky note is filled with its grey (" .. r .. ")")
        r = at(d, 432, 40)
        check(r == 233, "the diamond with its grey (" .. r .. ")")
        local er, eink = at(d, 700, 70), select(4, at(d, 700, 70))
        check(er == 0 and eink < 128, "the ellipse's outline black")
        r = at(d, 350, 255)
        check(r == 200, "the highlight a grey band (" .. r .. ")")
    end
    check(d.color_bb ~= nil, "the page has its colours for the saved picture")
    -- the note's words: inside it, from 16 in; none in its right margin
    local words, margin = 0, 0
    for y = 240, 330, 2 do
        for x = 58, 222, 2 do if inkNear(d, x, y, 0) then words = words + 1 end end
        for x = 228, 238, 2 do if inkNear(d, x, y, 0) then margin = margin + 1 end end
    end
    check(words > 80 and margin == 0, "the note's words are set inside it, wrapped short of its right edge (" .. words .. " inked, " .. margin .. " in the margin)")
    -- a word in the box, in the diamond, on the arrow; the line left out under the arrow's word
    local function inkIn(x0, y0, x1, y1) local n = 0; for y = y0, y1, 2 do for x = x0, x1, 2 do if inkNear(d, x, y, 0) then n = n + 1 end end end; return n end
    check(inkIn(52, 56, 172, 84) > 40 and inkIn(400, 60, 464, 122) > 40 and inkIn(735, 58, 785, 82) > 15, "words in the box, the diamond and the ellipse")
    check(inkIn(250, 68, 300, 90) > 15 and inkNear(d, 200, 76, 2) and inkNear(d, 340, 83, 2), "the arrow's word in its middle, its line either side")
    check(inkNear(d, 480, 500, 2) and not inkNear(d, 480, 425, 4), "the curved arrow bends through its middle point")
    local Shapes = require("gzreader_drawshapes")
    local both
    for _i, el in ipairs(sk.locked) do if el.id == "both" then both = el end end
    local heads = both and Shapes.heads(both) or {}
    check(#heads == 2 and inkNear(d, heads[1][3], heads[1][4], 2) and inkNear(d, heads[2][5], heads[2][6], 2), "the line marked at both ends has a head at each")
    -- the strokes memos' eraser cut: the gap still there
    check(not inkNear(d, 160, 598, 3) and inkNear(d, 148, 596, 3) and inkNear(d, 172, 596, 3), "the cut pen stroke: both pieces, the gap between them empty")
    r = at(d, 420, 597)
    check(r == 255, "the cut highlight: the page between its pieces untouched (" .. r .. ")")
    -- ruled paper
    local on_line, beside = at(d, 600, 352), at(d, 600, 360)
    check(on_line < 230 and beside == 255, "ruled paper: a line every 32 (" .. on_line .. " on it, " .. beside .. " beside it)")
    check(d:inkRefresh() == "fast", "new ink there goes on with the refresh that's solid on greys")
end, after = 1 })
add({ fn = function(E) shot(E, "1-version-3") end, after = 2 })
-- one stroke on it, in the empty corner under the filled box
add({ fn = function(E)
    local d = screen()
    if not d then return end
    local c = d.canvas
    local function pt(sx, sy) local x, y = d.sketch:toCanvas(sx, sy); return { math.floor(x + c.x + d.ox), math.floor(y + c.y + d.oy) } end
    local pts = { pt(720, 540), pt(760, 570), pt(800, 545), pt(840, 575), pt(880, 550) }
    if PEN then E.pen(pts, 0.4) else E.finger(pts, 0.4) end
end, after = 3 })
add({ fn = function(E)
    local d = screen()
    if not d then return end
    check(#d.sketch:live() == 8 and d.page.modified == true, "a stroke drawn on it (" .. #d.sketch:live() .. " strokes now)")
    shot(E, "2-version-3-written-on")
    d:showPage(2)
end, after = 4 })
add({ fn = function(E)
    local d = screen()
    if not d then return end
    local step
    for _i, el in ipairs(d.sketch.locked) do if el.step == true then step = el end end
    check(d.index == 2 and d.page.broken == nil and step ~= nil, "version 2: opened to draw on; it has a step marker")
    if step then
        local r, g, b = at(d, step.x + step.width / 2, step.y + 3)
        local Shapes = require("gzreader_drawshapes")
        local fr, fg, fb = Shapes.rgb(step.backgroundColor)
        check((COLOUR and r == fr and g == fg and b == fb) or (not COLOUR and r == Shapes.grey(fr, fg, fb)), "the step marker: a filled circle (" .. r .. "," .. g .. "," .. b .. ")")
        local cx, cy = d.sketch:toCanvas(step.x + step.width / 2, step.y + step.height / 2)
        local light = 0
        for dy = -8, 8 do for dx = -6, 6 do
            local c = d.canvas_bb:getPixel(math.floor(cx) + dx, math.floor(cy) + dy):getColorRGB32()
            if c.r > 240 and c.g > 240 and c.b > 240 then light = light + 1 end
        end end
        check(light > 4, "…its number in white on it (" .. light .. " light pixels)")
    end
    shot(E, "3-version-2")
    d:showPage(3)
end, after = 4 })
add({ fn = function(E)
    local d = screen()
    if not d then return end
    local msg
    for _i, w in ipairs(UIM()._window_stack) do
        if type(w.widget.text) == "string" and w.widget.text:find("newer Memos", 1, true) then msg = w.widget end
    end
    check(d.index == 3 and d.page.broken == "version-too-high" and d.sketch.read_only == true and #d.sketch.locked == 1 and d.sketch.locked[1].type == "image",
        "a drawing from a later version (4): shown as its picture, only to look at")
    check(msg ~= nil, "…and it says it needs a newer GZreader")
    shot(E, "4-later-version")
    if msg then UIM():close(msg) end
end, after = 3 })
add({ fn = function(E)
    local d = screen()
    if not d then return end
    check(d:hint():find("can't be changed here", 1, true) ~= nil, "…the line under its name says so too")
    shot(E, "5-later-version-page")
    -- the pen on it: nothing
    local c = d.canvas
    local pts = { { c.x + 300, c.y + 500 }, { c.x + 500, c.y + 620 }, { c.x + 700, c.y + 520 } }
    if PEN then E.pen(pts, 0.4) else E.finger(pts, 0.4) end
end, after = 3 })
add({ fn = function(E)
    local d = screen()
    if not d then return end
    check(#d.sketch:live() == 0 and not d.page.modified and #d.sketch.locked == 1, "the pen on that page draws nothing")
    d:done()
end, after = 6 })
add({ fn = function(E)
    local Drawing = require("gzreader_drawing")
    check(handed ~= nil and #handed == 3, "Done hands back the three pages")
    if not handed then return end
    for i, p in ipairs(handed) do
        if p.path then os.execute("cp '" .. p.path .. "' '" .. E.out .. "/page-" .. i .. ".canvas.png'") end
    end
    local one = handed[1].path and Drawing.readFile(handed[1].path)
    check(handed[1].changed == true and one ~= nil and one.version == 3 and #one.elements == 18 and one.elements[18].type == "freedraw"
        and one.elements[18].highlight == nil, "page 1: saved as version 3 with the new stroke after memos' 17 elements")
    local kept = 0
    for _i, el in ipairs(one and one.elements or {}) do
        if (el.highlight == true or el.asDrawn == true or type(el.label) == "table" or type(el.note) == "table" or el.curved == true) then kept = kept + 1 end
    end
    -- (3 highlights and 2 pen strokes stored as drawn, 6 shapes and lines with words (the note one of them), the curve)
    check(kept == 12 and one ~= nil and one.appState.paperPattern == "ruled", "…its highlights, cut strokes, labels, note and curve still in it, and its ruled paper (" .. kept .. ")")
    check(handed[2].changed == nil and handed[2].path == WORK .. "/drawing-20261221-090100.canvas.png"
        and readFile(handed[2].path) == readFile(MEDIA .. "/memos-v2.canvas.png"), "page 2, only looked at: handed back as it was, its file untouched")
    local newer = readFile(WORK .. "/drawing-20270101-090000.canvas.png")
    check(handed[3].changed == nil and handed[3].path == WORK .. "/drawing-20270101-090000.canvas.png"
        and select(2, Drawing.readScene(newer)) == "version-too-high", "page 3, from a later version: handed back as it came, never written over")
    local f = io.open(E.out .. "/memos-drawing-checks.txt", "w")
    for _i, l in ipairs(lines) do f:write(l, "\n"); E.say(l) end
    f:close()
end, after = 2 })
return s
