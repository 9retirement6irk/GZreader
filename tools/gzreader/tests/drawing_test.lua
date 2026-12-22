-- Memos drawings (gzreader_drawing.lua): scenes, pen strokes, the scene's
-- stored text, and the PNG chunk memos reads it from. The PNGs it makes are
-- left in <out dir> for drawing_format_test.py, which checks them the way
-- memos' drawing sheet (@usememos/canvas) reads a drawing.
--   luajit drawing_test.lua <gzreader.koplugin> <tests lib> <koreader base> <out dir>
-- media/memos-v1.canvas.png is memos' own test drawing
-- (usememos/memos server/fileserver/testdata/v1.canvas.png, MIT licence).
-- media/memos-v2.canvas.png and media/memos-v3.canvas.png were made with
-- memos' drawing engine itself, the releases that write scene format
-- versions 2 and 3 (memos_engine.py samples; @usememos/canvas, MIT licence).
-- media/memos-newer.canvas.png was made with it too, then stored as version 4,
-- which nothing reads yet: a drawing from a later Memos.
local PLUGIN, LIB, KOROOT, OUT = arg[1], arg[2], arg[3], arg[4]
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. KOROOT .. "/?.lua;" .. package.path

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

-- LuaJSON stand-in: dkjson, with a null read as LuaJSON reads one (a function: a placeholder, true in a test)
local dkjson = require("dkjson")
local NULL = function() end
package.preload["json"] = function()
    return {
        decode = function(s) local v, _, err = dkjson.decode(s, 1, NULL); if err then error(err) end; return v end,
        encode = function(v) return dkjson.encode(v) end,
    }
end

local ffi = require("ffi")
local Drawing = require("gzreader_drawing")
local Json = require("gzreader_json")
local HERE = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") or "."

local function readFile(p) local f = assert(io.open(p, "rb")); local s = f:read("*a"); f:close(); return s end
local function writeFile(p, s) local f = assert(io.open(p, "wb")); f:write(s); f:close() end

local function be32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end
local function chunk(t, d) return be32(#d) .. t .. d .. be32(Drawing.crc32(t .. d)) end

--- A small 8-bit grey PNG (white, with a black diagonal), as bb:writePNG would leave one.
local function greyPng(w, h)
    local rows = {}
    for y = 0, h - 1 do
        local row = { "\0" }
        for x = 0, w - 1 do row[#row + 1] = (x == y) and "\0" or "\255" end
        rows[#rows + 1] = table.concat(row)
    end
    local idat = assert(Drawing.deflate(table.concat(rows)), "zlib on this computer")
    return "\137PNG\r\n\26\n"
        .. chunk("IHDR", be32(w) .. be32(h) .. "\8\0\0\0\0")
        .. chunk("tEXt", "Software\0KOReader")
        .. chunk("IDAT", idat)
        .. chunk("IEND", "")
end

print("== a stroke")
;(function()
    check(Drawing.SCENE_TYPE == "memos-canvas" and Drawing.SCENE_VERSION == 1, "scene type memos-canvas, version 1")
    local scene = Drawing.newScene()
    check(scene.type == "memos-canvas" and scene.version == 1 and #scene.elements == 0, "a new scene: type, version, no elements")
    check(scene.appState.viewBackgroundColor == "#fbfaf7" and scene.appState.zoom == 1 and scene.appState.handDrawn == false,
        "a new scene: memos' paper (#fbfaf7), zoom 1, not hand-drawn")

    local pts = Drawing.fromScreen({ { 400, 600 }, { 410, 590 }, { 410, 590 }, { 430.333, 620.126 } })
    check(pts[1][1] == 200 and pts[1][2] == 300 and pts[4][1] == 215.1665, "screen pixels: 2 per scene unit")
    local el = Drawing.addStroke(scene, pts, { width = 5, color = "#FF0000" })
    check(el and #scene.elements == 1 and el.type == "freedraw", "a stroke is a freedraw element in the scene")
    check(el.x == 200 and el.y == 295 and el.width == 15.17 and el.height == 15.06,
        "its box: the points' top left, width and height (2 decimals)")
    local minx, miny = math.huge, math.huge
    for _i, p in ipairs(el.points) do minx = math.min(minx, p[1]); miny = math.min(miny, p[2]) end
    check(minx == 0 and miny == 0, "its points start from the box's top left (no negative offsets)")
    check(#el.points == 3, "a repeated sample is left out")
    check(el.points[1][1] == 0 and el.points[1][2] == 5 and el.points[3][1] == 15.17 and el.points[3][2] == 15.06,
        "points are offsets from x, y, rounded to 2 decimals")
    check(el.simulatePressure == true and el.points[1][3] == 0.5, "no pressure from the pen: simulated (0.5 stored)")
    check(el.strokeWidth == 5 and el.strokeColor == "#ff0000"
        and Drawing.stroke({ { 0, 0 }, { 5, 5 } }, { width = 40 }).strokeWidth == 12 and Drawing.stroke({ { 0, 0 }, { 5, 5 } }, { width = 0 }).strokeWidth == 0.25
        and Drawing.stroke({ { 0, 0 }, { 5, 5 } }, {}).strokeWidth == 2,
        "its width kept as given (memos draws any; within 0.25 to 12, 2 when not said); colour lower case")
    check(type(el.id) == "string" and el.id:match("^[0-9A-Za-z]+$") and #el.id == 10, "a 10-character id of letters and digits")
    check(el.seed >= 0 and el.seed < 2^31 and el.seed == math.floor(el.seed), "a 31-bit seed")
    check(el.angle == 0 and el.opacity == 100 and el.isDeleted == false and el.locked == false
        and el.backgroundColor == "transparent", "the other fields version 1 asks of every element")

    local p2 = Drawing.stroke({ { 0, 0, 0.2 }, { 5, 5, 1.7 }, { 9, 1, -1 } }, { color = "red", width = 1, opacity = 40 })
    check(p2.simulatePressure == false and p2.points[1][3] == 0.2 and p2.points[2][3] == 1 and p2.points[3][3] == 0,
        "pressure on every point: kept, between 0 and 1")
    check(p2.strokeColor == "#1a1a1a" and p2.strokeWidth == 1 and p2.opacity == 40, "a colour that isn't #rrggbb: memos' ink")
    check(Drawing.stroke({}) == nil and Drawing.stroke({ { 0 / 0, 1 } }) == nil and Drawing.stroke({ { 1, math.huge } }) == nil,
        "no points, or a point that isn't a finite number: no stroke")
    check(Drawing.stroke({ { 7, 8 } }).width == 0, "a dot: a stroke of one point")
    check(Drawing.randomId() ~= Drawing.randomId(), "ids differ")

    local b = Drawing.bounds(scene)
    check(b and b.x == 200 and b.y == 295 and math.abs(b.w - 15.17) < 1e-9 and math.abs(b.h - 15.06) < 1e-9, "the scene's bounds")
    check(Drawing.bounds(Drawing.newScene()) == nil, "an empty scene has no bounds")
end)()

print("== the stored text")
;(function()
    local scene = Drawing.newScene()
    Drawing.addStroke(scene, { { 1, 2 }, { 3.14159, 4 } })
    scene.elements[2] = {
        id = "t1", type = "text", x = 10, y = 20, width = 50, height = 20, angle = 0.123456789,
        text = "Caf\195\169 \226\128\148 \240\159\152\128 \"quoted\"\n\\", fontSize = 20, fontFamily = "sans", textAlign = "left",
        autoWidth = true, containerId = false, groupIds = Drawing.list(), boundElements = Drawing.list(), seed = 1,
    }
    scene.elements[3] = { id = "gone", type = "rectangle", x = 0, y = 0, isDeleted = true }
    scene.elements[4] = { id = "img", type = "image", x = 0, y = 0, fileId = "f1", scale = Drawing.list({ 1, 1 }) }
    scene.files = { f1 = { mimeType = "image/png", dataURL = "data:,", created = 1 }, unused = { mimeType = "image/png", dataURL = "data:,", created = 2 } }
    scene.someFutureField = { kept = true }
    local text = Drawing.encode(scene)
    check(not text:find("[\128-\255]") and not text:find("\127"), "ASCII only (nothing above U+007E written raw)")
    check(text:find("Caf\\u00e9", 1, true) and text:find("\\u2014", 1, true), "accents and dashes as \\uXXXX")
    check(text:find("\\ud83d\\ude00", 1, true), "an emoji as a UTF-16 surrogate pair, as JavaScript writes it")
    check(text:find('\\"quoted\\"\\n\\\\', 1, true), "quotes, newlines and backslashes escaped")
    check(text:find('"x":1,', 1, true) and text:find('"width":2.14', 1, true), "whole numbers without decimals, others to 2 decimals")
    check(text:find('"angle":0.12345678', 1, true), "an angle keeps its precision")
    check(text:find('"groupIds":[]', 1, true) and not text:find('"groupIds":{}', 1, true), "an empty list is []")
    check(not text:find('"gone"', 1, true), "a deleted element isn't written")
    check(text:find('"f1"', 1, true) and not text:find('"unused"', 1, true), "files no image uses are left out")
    check(text:find('"someFutureField":{"kept":true}', 1, true), "fields this version doesn't know are written back")
    check(#scene.elements == 4, "the scene itself isn't changed")

    local back = Json.decode(text)
    check(back and back.type == "memos-canvas" and #back.elements == 3, "it reads back as JSON")
    check(back.elements[2].text == scene.elements[2].text, "text comes back the same, accents and emoji included")

    local again, why = Drawing.decode(text)
    check(again and why == nil and #again.elements == 3, "Drawing.decode accepts it")
    local re = Drawing.encode(again)
    check(re:find('"groupIds":[]', 1, true) and re:find('"boundElements":[]', 1, true),
        "a scene read back writes its empty lists as [] again")
    check(not re:find('"groupIds":{}', 1, true) and not re:find('"boundElements":{}', 1, true), "…never as {}")

    check(select(2, Drawing.decode("{")) == "not-json", "not JSON: not-json")
    check(select(2, Drawing.decode('{"type":"excalidraw","version":1,"elements":[]}')) == "wrong-type", "another type: wrong-type")
    check(select(2, Drawing.decode('{"type":"memos-canvas","version":4,"elements":[]}')) == "version-too-high", "version 4: version-too-high")
    check(select(2, Drawing.decode('{"type":"memos-canvas","version":1.5,"elements":[]}')) == "invalid-scene", "version 1.5: invalid-scene")
    check(select(2, Drawing.decode('{"type":"memos-canvas","version":1,"elements":[{"id":"a","type":"freedraw","x":1,"y":2}]}')) == "invalid-scene",
        "a stroke without points: invalid-scene")
    check(select(2, Drawing.decode('{"type":"memos-canvas","version":1,"elements":[{"id":"","type":"text","x":1,"y":2,"text":""}]}')) == "invalid-scene",
        "an element without an id: invalid-scene")
    local nul = Drawing.encode({ type = "memos-canvas", version = 1, elements = Drawing.list({ { id = "t", type = "text", x = 0, y = 0,
        text = "a", containerId = function() end } }) })
    check(nul:find('"containerId":null', 1, true) ~= nil, "a JSON library's null placeholder (LuaJSON's is a function) is written as null")
    local ok = pcall(Drawing.encode, { type = "memos-canvas", version = 1, elements = Drawing.list({ { id = "n", type = "x", x = 0 / 0, y = 0 } }) })
    check(not ok, "a number that isn't finite can't be written")
end)()

print("== a null is written back as a null")
;(function()
    local text = '{"type":"memos-canvas","version":3,"elements":[{"id":"l","type":"line","x":1,"y":2,"width":3,"height":4,'
        .. '"points":[[0,0],[3,4]],"startBinding":null,"endBinding":{"elementId":"b","fixedPoint":[0.5,0.25],"gap":4},"endArrowhead":null,'
        .. '"label":null,"startArrowhead":null,"curved":false,"customData":{"mine":null,"kept":1}}],"files":{},"appState":{"paperPattern":"none","later":null}}'
    local scene = assert(Drawing.decode(text))
    local el = scene.elements[1]
    check(el.startBinding == nil and el.endArrowhead == nil and el.label == nil and el.startArrowhead == nil and el.customData.mine == nil
        and scene.appState.later == nil and type(el.endBinding) == "table",
        "a field memos stores as null is nothing here (never a placeholder that's true in a test)")
    local nulls = Drawing.nullsOf(el)
    check(nulls and nulls.startBinding and nulls.endArrowhead and nulls.label and nulls.startArrowhead and not nulls.endBinding and not nulls.curved
        and Drawing.nullsOf(el.customData).mine and Drawing.nullsOf(scene.appState).later and Drawing.nullsOf(scene) == nil,
        "…and which fields were null is remembered beside each table")
    local out = Drawing.encode(scene)
    check(out:find('"startBinding":null', 1, true) and out:find('"endArrowhead":null', 1, true) and out:find('"label":null', 1, true)
        and out:find('"startArrowhead":null', 1, true) and out:find('"mine":null', 1, true) and out:find('"later":null', 1, true),
        "…so each is written back as null: memos' sheet can't copy a line whose bindings or end head aren't there")
    -- the same scene, field for field (the stored text of one against the other)
    local was, now = dkjson.decode(text, 1, dkjson.null), dkjson.decode(out, 1, dkjson.null)
    local function equal(a, b)
        if type(a) ~= type(b) then return false end
        if type(a) ~= "table" or a == dkjson.null or b == dkjson.null then return a == b end
        for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
        return true
    end
    check(equal(was, now), "the scene goes back with every field it came with, nulls included")
    -- a field that was null and has been given a value since: the value
    el.endArrowhead = "arrow"
    check(Drawing.encode(scene):find('"endArrowhead":"arrow"', 1, true) ~= nil and not Drawing.encode(scene):find('"endArrowhead":null', 1, true),
        "a field that was null and has a value now: the value")
    -- a stroke written from an element takes its nulls with it; a scene from another library's reader
    local src = { id = "s", type = "freedraw", x = 0, y = 0, points = Drawing.list({ Drawing.list({ 0, 0, 0.5 }) }), later = NULL }
    local checked = assert(Drawing.checked({ type = "memos-canvas", version = 1, elements = { src } }))
    check(checked.elements[1].later == nil and Drawing.nullsOf(src).later == true, "a scene that came another way (a kept copy): its nulls out and remembered too")
    local copy = Drawing.strokeAs(src, { { 5, 5 }, { 6, 6 } })
    check(Drawing.encode({ type = "memos-canvas", version = 1, elements = Drawing.list({ copy }) }):find('"later":null', 1, true) ~= nil,
        "a stroke written from its element has the element's nulls")
    check(select(2, Drawing.decode("null")) == "invalid-scene" and select(2, Drawing.decode("[null]")) == "wrong-type",
        "null alone, or a list of one, isn't a scene")
end)()

print("== the PNG")
;(function()
    local png = greyPng(8, 6)
    local scene = Drawing.newScene()
    Drawing.addStroke(scene, Drawing.fromScreen({ { 10, 10 }, { 60, 40 }, { 120, 20 } }))
    Drawing.addStroke(scene, { { 5, 50, 0.3 }, { 6, 52, 0.6 }, { 9, 58, 0.9 } }, { width = 1 })
    local out = assert(Drawing.withScene(png, scene))
    local cs = Drawing.chunks(out)
    check(cs and cs[1].type == "IHDR" and cs[2].type == "zTXt", "the scene chunk right after IHDR, compressed (zTXt)")
    check(out:sub(cs[2].data, cs[2].data + 13) == "memos-canvas\0\0", "keyword memos-canvas, compression method 0")
    local names = {}
    for _i, c in ipairs(cs) do names[#names + 1] = c.type end
    check(table.concat(names, " ") == "IHDR zTXt tEXt IDAT IEND", "the PNG's own chunks kept, in order")
    local function idat(s) for _i, c in ipairs(Drawing.chunks(s)) do if c.type == "IDAT" then return s:sub(c.data, c.data + c.length - 1) end end end
    check(idat(out) == idat(png), "the pixels untouched")
    local back, why = Drawing.readScene(out)
    check(back and why == nil and #back.elements == 2, "read back: the scene and its two strokes")
    check(back and back.elements[2].points[3][3] == 0.9 and back.elements[2].simulatePressure == false, "…with their points and pressure")

    local again = assert(Drawing.withScene(out, Drawing.newScene()))
    local n = 0
    for _i, c in ipairs(Drawing.chunks(again)) do if c.type == "zTXt" or c.type == "tEXt" then n = n + 1 end end
    check(n == 2 and #assert(Drawing.readScene(again)).elements == 0, "a new scene replaces the old one (one scene chunk)")

    Drawing.no_zlib = true
    local plain = assert(Drawing.withScene(png, scene))
    Drawing.no_zlib = nil
    local pc = Drawing.chunks(plain)
    check(pc[2].type == "tEXt" and plain:sub(pc[2].data, pc[2].data + 12) == "memos-canvas\0", "without zlib: an uncompressed tEXt chunk")
    check(#assert(Drawing.readScene(plain)).elements == 2, "…which reads back too")

    check(select(2, Drawing.withScene("GIF89a", scene)) == "not-png", "not a PNG: not-png")
    check(select(2, Drawing.withScene(png:sub(1, 20), scene)) == "truncated", "a cut-off PNG: truncated")
    check(select(2, Drawing.readScene(png)) == "no-chunk", "a PNG without a scene: no-chunk")
    local broken = out:sub(1, cs[2].data + 20) .. string.char((out:byte(cs[2].data + 21) + 1) % 256) .. out:sub(cs[2].data + 22)
    check(select(2, Drawing.readScene(broken)) == "bad-crc", "a damaged scene chunk: bad-crc")
    -- after IDAT, memos doesn't look: neither do we
    local late = png:sub(1, #png - 12) .. chunk("tEXt", "memos-canvas\0" .. Drawing.encode(scene)) .. png:sub(#png - 11)
    check(select(2, Drawing.readScene(late)) == "no-chunk", "a scene chunk after the pixels isn't read (memos stops at IDAT)")

    local z = Drawing.deflate("hello hello hello")
    check(z and z:byte(1) == 0x78, "deflate is zlib's format (RFC 1950), as zTXt wants")
    check(ffi.sizeof("unsigned long") > 0 and Drawing.crc32("123456789") == 0xCBF43926, "CRC-32 of 123456789 is CBF43926")

    if OUT then
        os.execute("mkdir -p '" .. OUT .. "'")
        writeFile(OUT .. "/drawing-20261111-201500.canvas.png", out)
        writeFile(OUT .. "/drawing-20261111-201501.canvas.png", plain)
        local unicode = Drawing.newScene("#f7f3e8")
        Drawing.addStroke(unicode, { { 0, 0 }, { 1, 1 } }, { width = 2 })
        unicode.elements[2] = { id = "t", type = "text", x = 3, y = 4, text = "na\195\175ve \240\159\147\157", fontSize = 20,
            fontFamily = "sans", textAlign = "left", autoWidth = true, groupIds = Drawing.list(), boundElements = Drawing.list() }
        writeFile(OUT .. "/drawing-20261111-201502.canvas.png", assert(Drawing.withScene(png, unicode)))
    end
end)()

-- ------------------------------------------------- scene format versions 2 and 3
-- (memos' drawing engine 26.12.0 and 26.12.1 write version 2, 26.12.2 and
-- 26.12.3 version 3; each refuses a version above its own)

--- True when a and b hold the same values, tables through and through (a JSON null's placeholder is nothing).
local function same(a, b)
    if type(a) == "function" then a = nil end
    if type(b) == "function" then b = nil end
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k, v in pairs(b) do if type(v) ~= "function" and a[k] == nil then return false end end
    return true
end
local function byId(scene)
    local out = {}
    for _i, el in ipairs(scene.elements) do out[el.id] = el end
    return out
end

print("== scene format versions 2 and 3: read, and written back as read")
;(function()
    check(Drawing.SCENE_VERSION == 1 and Drawing.MAX_VERSION == 3, "a drawing made here is version 1; versions up to 3 are read")
    local function decode(version, element)
        return Drawing.decode('{"type":"memos-canvas","version":' .. version .. ',"elements":[' .. (element or "") .. ']}')
    end
    for v = 1, 3 do
        local scene, why = decode(v)
        check(scene ~= nil and why == nil and scene.version == v, "version " .. v .. ": read, and it stays version " .. v)
        local text = scene and Drawing.encode(scene) or ""
        check(text:find('"version":' .. v, 1, true) ~= nil, "…and is written back as version " .. v .. " (never lowered, never raised)")
    end
    check(select(2, decode(4)) == "version-too-high" and select(2, decode(17)) == "version-too-high" and select(2, decode(0)) == "invalid-scene",
        "version 4 and above: refused (version-too-high); 0: not a scene")
    local made = Drawing.newScene()
    Drawing.addStroke(made, { { 0, 0 }, { 5, 5 } })
    check(Drawing.encode(made):find('"version":1', 1, true) ~= nil, "a new drawing made here: written as version 1, which every release of memos' sheet opens")

    -- what memos checks of each element since version 2 (one that fails and it refuses the whole drawing)
    local base = '"id":"a","type":"rectangle","x":1,"y":2'
    local label = '"label":{"text":"Hi","fontSize":20,"fontFamily":"sans","textAlign":"center","color":"#1a1a1a"}'
    local good = {
        { label, "a label with all its fields" },
        { '"label":null,"note":null,"startArrowhead":null', "null for no label, no note, no head" },
        { '"highlight":true,"asDrawn":false,"curved":true,"step":false', "the marks as true or false" },
        { '"startArrowhead":"arrow","endArrowhead":"arrow"', "a head at the start" },
        { '"note":{"fontSize":20,"height":200}', "a sticky note's mark" },
        { '"note":{"fontSize":20,"height":200,"later":1},"somethingNew":{"a":[1,2]}', "fields this version doesn't know" },
    }
    for _i, g in ipairs(good) do
        local scene, why = decode(3, "{" .. base .. "," .. g[1] .. "}")
        check(scene ~= nil, "an element with " .. g[2] .. ": read (" .. tostring(why) .. ")")
    end
    local bad = {
        { '"label":{"text":"Hi","fontSize":20,"fontFamily":"sans","textAlign":"center"}', "a label without its colour" },
        { '"label":{"text":"Hi","fontSize":0,"fontFamily":"sans","textAlign":"center","color":"#000000"}', "a label of size 0" },
        { '"label":{"text":"Hi","fontSize":20,"fontFamily":"sans","textAlign":"justify","color":"#000000"}', "a label set 'justify'" },
        { '"label":{"text":5,"fontSize":20,"fontFamily":"sans","textAlign":"left","color":"#000000"}', "a label whose text isn't text" },
        { '"label":"Hi"', "a label that's only a string" },
        { '"startArrowhead":"dot"', "a start head that isn't an arrow" },
        { '"highlight":"yes"', "a highlight mark that isn't true or false" },
        { '"curved":1', "a curved mark that's a number" },
        { '"note":{"fontSize":20,"height":0}', "a note of no height" },
        { '"note":{"height":200}', "a note without its text size" },
        { '"note":true', "a note mark that's only true" },
    }
    for _i, b in ipairs(bad) do
        check(select(2, decode(3, "{" .. base .. "," .. b[1] .. "}")) == "invalid-scene", "an element with " .. b[2] .. ": refused, as memos refuses it")
        check(select(2, decode(1, "{" .. base .. "," .. b[1] .. "}")) == "invalid-scene", "…whatever version the scene says it is")
    end
    -- a JSON library that keeps a placeholder for null (KOReader's LuaJSON: a function, true in Lua)
    local null = function() end
    check(Drawing.isNull(null) and Drawing.isNull(nil) and not Drawing.isNull(false) and not Drawing.isNull({}),
        "a null's placeholder is told from a value")
    check(Drawing.validElement({ id = "a", type = "rectangle", x = 0, y = 0, label = null, note = null, startArrowhead = null })
        and not Drawing.validElement({ id = "a", type = "freedraw", x = 0, y = 0, points = {}, highlight = null }),
        "…no label, note or head; but a mark must be true or false or not there (memos refuses a null there too)")

    -- never written: an element memos would refuse the whole drawing for
    local function writes(el)
        local scene = Drawing.newScene()
        scene.version = 3
        scene.elements[1] = el
        return pcall(Drawing.encode, scene)
    end
    local function rect(t)
        local el = { id = "r", type = "rectangle", x = 0, y = 0, width = 10, height = 10 }
        for k, v in pairs(t) do el[k] = v end
        return el
    end
    check(writes(rect({ label = { text = "Hi", fontSize = 20, fontFamily = "sans", textAlign = "left", color = "#000000" } }))
        and writes(rect({ label = null, note = { fontSize = 20, height = 50 }, step = false })),
        "a whole label, a note's mark, a null label: written")
    local ok, err = writes(rect({ label = { text = "Hi" } }))
    check(not ok and tostring(err):find("element 1 (rectangle)", 1, true) ~= nil, "a label missing fields is never written: the save stops (" .. tostring(err) .. ")")
    check(not writes(rect({ note = { fontSize = 20, height = -1 } })) and not writes(rect({ startArrowhead = "bar" }))
        and not writes(rect({ highlight = 1 })) and not writes(rect({ asDrawn = "true" })) and not writes(rect({ curved = {} }))
        and not writes(rect({ step = 0 })) and not writes({ id = "", type = "rectangle", x = 0, y = 0 }),
        "…nor a note of no height, a head that isn't an arrow, a mark that isn't true or false, an element without an id")
    check(Drawing.strokeDiameter(1, true) == 12 and Drawing.strokeDiameter(2, true) == 20 and Drawing.strokeDiameter(4, true) == 36
        and Drawing.strokeDiameter(2) == 8, "memos' highlighter is 12, 20 and 36 across for widths 1, 2 and 4 (its pen 5, 8, 14)")
end)()

print("== drawings made with memos' engine for versions 2 and 3: every element kept as read")
;(function()
    for _i, sample in ipairs({ { 2, "memos-v2.canvas.png", "drawing-20261221-100002.canvas.png", 18 },
        { 3, "memos-v3.canvas.png", "drawing-20261221-100003.canvas.png", 17 } }) do
        local version, name, out_name, count = sample[1], sample[2], sample[3], sample[4]
        local png = readFile(HERE .. "/media/" .. name)
        local scene, why = Drawing.readScene(png)
        check(scene ~= nil and why == nil and scene.version == version and #scene.elements == count,
            name .. ": read (version " .. version .. ", " .. count .. " elements)")
        if not scene then return end
        local els = byId(scene)
        check(scene.appState.paperPattern == "ruled" and scene.appState.paperSpacing == 32, "its paper: ruled, 32 apart")
        -- (what the diagnostic log says of it when it's opened: numbers and the format's names, nothing drawn or written)
        local said = Drawing.describe(scene)
        check(said == (version == 2
            and "version 2, 18 elements: 7 freedraw, 3 rectangle, 2 ellipse, 1 diamond, 2 line, 2 arrow, 1 text; 3 highlighter strokes, 4 strokes stored as drawn, 7 with words, 1 curved, 1 with a head at the start, 4 filled, 1 step markers; paper ruled 32"
            or "version 3, 17 elements: 7 freedraw, 3 rectangle, 1 ellipse, 1 diamond, 2 line, 2 arrow, 1 text; 3 highlighter strokes, 4 strokes stored as drawn, 1 sticky notes, 6 with words, 1 curved, 1 with a head at the start, 3 filled; paper ruled 32"),
            "for the log: its version, how many of each kind of element, what the tools here don't make, its paper (" .. said .. ")")
        check(not said:find(els.charge.label.text, 1, true) and not said:find("#", 1, true), "…and none of its words or colours")
        local n = { label = 0, highlight = 0, drawn = 0, curved = 0, start = 0, note = 0, step = 0, fill = 0 }
        for _j, el in ipairs(scene.elements) do
            if type(el.label) == "table" then n.label = n.label + 1 end
            if el.highlight == true then n.highlight = n.highlight + 1 end
            if el.asDrawn == true then n.drawn = n.drawn + 1 end
            if el.curved == true then n.curved = n.curved + 1 end
            if el.startArrowhead == "arrow" then n.start = n.start + 1 end
            if type(el.note) == "table" then n.note = n.note + 1 end
            if el.step == true then n.step = n.step + 1 end
            if el.type ~= "freedraw" and el.backgroundColor ~= "transparent" then n.fill = n.fill + 1 end
        end
        check(n.highlight == 3 and n.drawn == 4 and n.curved == 1 and n.start == 1 and n.label >= 6 and n.fill >= 3,
            "it has one of each: highlighter strokes, strokes stored as drawn, a curve, a head at a line's start, words in shapes and on lines, fills")
        check((version == 3 and n.note == 1 and n.step == 0) or (version == 2 and n.note == 0 and n.step == 1),
            version == 3 and "…and a sticky note (version 3's mark)" or "…and a step marker (only versions before 3 placed them); no note mark")
        check(Drawing.nullsOf(els.yes).endArrowhead == true and Drawing.nullsOf(els.bend).startBinding == true and Drawing.nullsOf(els.plain).label == true,
            "what memos wrote as null is nothing here, and remembered: a line's end head, a free end's binding, a shape without words")
        check(els.retry.strokeWidth == 0 and els.retry.backgroundColor == "#ffec99" and els.bend.curved == true and #els.bend.points == 3
            and els.both.startArrowhead == "arrow" and els.both.endArrowhead == "arrow" and els.yes.endArrowhead == nil
            and els.charge.label.text == "charge" and els.charge.label.textAlign == "center" and els.done.label.color == "#1971c2",
            "the fields as memos wrote them: a note has no outline, a curve three points, a line no head unless marked, a label its colour")

        -- one new pen stroke, as the Kindle adds one: written back
        local before = Drawing.decode(Drawing.encode(scene)) -- (a copy, as it was read)
        local stroke = Drawing.addStroke(scene, Drawing.fromScreen({ { 100, 1300 }, { 160, 1330 }, { 240, 1290 } }), { width = 2 })
        local text = Drawing.encode(scene)
        local back, why2 = Drawing.decode(text)
        check(back ~= nil and why2 == nil and back.version == version, "a pen stroke added and written back: still version " .. version)
        if not back then return end
        check(#back.elements == count + 1 and back.elements[count + 1].id == stroke.id and back.elements[count + 1].type == "freedraw",
            "…the stroke after everything that was there")
        local changed, order = {}, true
        for j, el in ipairs(before.elements) do
            if not same(el, back.elements[j]) then changed[#changed + 1] = el.id end
            if back.elements[j].id ~= el.id then order = false end
        end
        check(#changed == 0 and order, "…every element that was there is written exactly as it was read, in its place (" .. table.concat(changed, ", ") .. ")")
        check(same(before.appState, back.appState) and back.appState.paperPattern == "ruled" and back.appState.paperSpacing == 32,
            "…the drawing's paper pattern and spacing with it (appState)")
        check(same(before.files, back.files), "…and its files")
        local added = back.elements[count + 1]
        check(Drawing.validElement(added) and added.highlight == nil and added.asDrawn == nil and added.label == nil and added.strokeWidth == 2
            and added.simulatePressure == true, "the stroke added is in its version 1 shape, which a version " .. version .. " scene takes")
        -- the same through the PNG, and left for drawing_format_test.py
        local written = assert(Drawing.withScene(png, scene))
        local from_png = assert(Drawing.readScene(written))
        check(from_png.version == version and #from_png.elements == count + 1 and same(from_png.elements[1], before.elements[1]),
            "…and through the PNG's chunk the same")
        if OUT then writeFile(OUT .. "/" .. out_name, written) end
    end
end)()

print("== what the Kindle writes after memos' own strokes were moved, copied and cut on it")
;(function()
    package.preload["gettext"] = package.preload["gettext"] or function() return function(t) return t end end
    local Sketch = require("gzreader_sketch")
    local png = readFile(HERE .. "/media/memos-v3.canvas.png")
    local scene = assert(Drawing.readScene(png))
    local sk = Sketch.fromScene(scene, { canvas = { x = 0, y = 0, w = 2000, h = 1500 }, per_unit = 2 })
    -- every one of memos' own strokes moved (as the lasso moves them): written from its element, where it is now
    local moved, pen
    for _i, st in ipairs(sk.strokes) do
        if st.kind then
            moved = moved or {}
            moved[#moved + 1] = st
            for _j, p in ipairs(st.points) do p[1], p[2] = p[1] + 40, p[2] + 24 end
        else
            pen = pen or st
        end
    end
    Sketch.unplace(moved)
    -- a copy of a highlight (as Paste makes one), a piece of a pen stroke (as an eraser that cuts leaves one), a new stroke
    local hl = moved[#moved]
    local copy = { points = {}, width = hl.width, color = hl.color, kind = hl.kind, source = hl.source }
    for j, p in ipairs(hl.points) do copy.points[j] = { p[1] + 300, p[2] + 80, p[3] } end
    sk.strokes[#sk.strokes + 1] = copy
    local piece = { points = {}, width = pen.width, color = pen.color, kind = pen.kind, source = pen.el }
    for j = 1, 12 do piece.points[j] = { pen.points[j][1], pen.points[j][2], pen.points[j][3] } end
    pen.gone = true
    sk.strokes[#sk.strokes + 1] = piece
    sk.strokes[#sk.strokes + 1] = { points = { { 200, 1350 }, { 300, 1380 }, { 420, 1340 } }, width = 2 }
    local out = sk:scene()
    local text = Drawing.encode(out)
    local back, why = Drawing.decode(text)
    check(back ~= nil and why == nil and back.version == 3 and #back.elements == #scene.elements + 2, "written: still version 3, a scene that's read back")
    local n = { highlight = 0, drawn = 0, ids = {}, twice = false }
    for _i, el in ipairs(back and back.elements or {}) do
        if el.highlight == true then n.highlight = n.highlight + 1 end
        if el.asDrawn == true then n.drawn = n.drawn + 1 end
        if n.ids[el.id] then n.twice = true end
        n.ids[el.id] = true
    end
    check(n.highlight == 4 and n.drawn == 5 and not n.twice,
        "…4 highlights (3 moved, 1 copied), 5 strokes stored as drawn (4 moved, the copy of one), every id its own")
    local els, was = byId(back), byId(scene)
    check(els[pen.el.id] ~= nil and #els[pen.el.id].points == 12 and els[pen.el.id].simulatePressure == was[pen.el.id].simulatePressure
        and els[pen.el.id].strokeWidth == was[pen.el.id].strokeWidth, "…the piece in its stroke's place, with its id, as the stroke was drawn")
    local same_shapes = true
    for _i, el in ipairs(scene.elements) do
        if el.type ~= "freedraw" and not same(el, els[el.id]) then same_shapes = false end
    end
    check(same_shapes, "…and every shape, line and text exactly as it was read")
    if OUT then writeFile(OUT .. "/drawing-20261221-100005.canvas.png", assert(Drawing.withScene(png, out))) end
end)()

print("== a stroke written again where it is now (moved, copied, a piece of it)")
;(function()
    local src = { id = "hl", type = "freedraw", x = 310, y = 261, width = 210, height = 3, angle = 0, strokeColor = "#ffd43b", backgroundColor = "transparent",
        strokeWidth = 2, opacity = 100, isDeleted = false, groupIds = Drawing.list(), boundElements = Drawing.list({ { id = "x", type = "arrow" } }),
        seed = 7, locked = false, simulatePressure = true, highlight = true, asDrawn = false, somethingNew = { 1, 2 },
        points = Drawing.list({ Drawing.list({ 0, 1, 0.5 }), Drawing.list({ 70, 3, 0.5 }), Drawing.list({ 210, 2, 0.5 }) }) }
    local el = Drawing.strokeAs(src, { { 410, 362 }, { 480, 364 }, { 620, 363 } }, src.id)
    check(el and el ~= src and el.id == "hl" and el.x == 410 and el.y == 362 and el.width == 210 and el.height == 2
        and el.points[1][1] == 0 and el.points[1][2] == 0 and el.points[2][1] == 70 and el.points[2][2] == 2 and el.points[3][1] == 210,
        "a stroke moved: its element with the box and points of where it is now, the same id")
    check(el.highlight == true and el.asDrawn == false and el.strokeColor == "#ffd43b" and el.strokeWidth == 2 and el.simulatePressure == true
        and el.somethingNew == src.somethingNew and el.seed == 7 and el.opacity == 100,
        "…and everything else it had: a highlight stays a highlight (and fields this version doesn't know stay)")
    check(el.points[1][3] == 0.5 and el.points[3][3] == 0.5 and #el.boundElements == 1 and src.x == 310 and #src.points == 3 and src.points[1][2] == 1,
        "…its points' own numbers kept; the element it was read from isn't touched")
    check(Drawing.validElement(el), "…an element memos opens")
    local copy = Drawing.strokeAs(src, { { 0, 0 }, { 10, 10 }, { 20, 0 } })
    check(copy.id ~= "hl" and #copy.id == 10 and #copy.boundElements == 0 and copy.highlight == true, "a copy: a new id, nothing bound to it yet, still a highlight")
    -- a piece (other points): their own weights, and how far the pen was laid over made again from them
    local drawn = { id = "d", type = "freedraw", x = 0, y = 0, width = 30, height = 0, strokeWidth = 4, strokeColor = "#1a1a1a", simulatePressure = false,
        asDrawn = true, customData = { gzTool = "fountain", gzTilt = Drawing.list({ 0, 0.5, 1, 0.5 }), gzAsked = "m1" },
        points = Drawing.list({ Drawing.list({ 0, 0, 0 }), Drawing.list({ 10, 0, 0.6 }), Drawing.list({ 20, 0, 0.81 }), Drawing.list({ 30, 0, 0.81 }) }) }
    local piece = Drawing.strokeAs(drawn, { { 5, 5, 0.3, 0.25 }, { 15, 5, 1.7, 0.75 } })
    check(piece and #piece.points == 2 and piece.points[1][3] == 0.3 and piece.points[2][3] == 1 and piece.asDrawn == true and piece.strokeWidth == 4,
        "a piece of a stroke: its own points and their weights (0 to 1), as drawn if the stroke was")
    check(piece.customData ~= drawn.customData and piece.customData.gzTool == "fountain" and piece.customData.gzAsked == "m1"
        and #piece.customData.gzTilt == 2 and piece.customData.gzTilt[1] == 0.25 and piece.customData.gzTilt[2] == 0.75 and #drawn.customData.gzTilt == 4,
        "…the tool it was drawn with kept, the pen's tilts made again for its points (the stroke's own untouched)")
    local level = Drawing.strokeAs(drawn, { { 5, 5, 0.3 }, { 15, 5, 0.4 } })
    check(level.customData.gzTilt == nil and level.customData.gzTool == "fountain", "…no tilts when the piece has none")
    check(Drawing.strokeAs(src, {}) == nil and Drawing.strokeAs(src, { { 0 / 0, 1 } }) == nil and Drawing.strokeAs(nil, { { 1, 1 } }) == nil,
        "no points, a point that isn't a number, or nothing to go by: no element")
end)()

print("== a drawing that can't be read here: its picture, never its place")
;(function()
    check(Drawing.unreadable("version-too-high") and Drawing.unreadable("invalid-scene") and Drawing.unreadable("not-json") and Drawing.unreadable("bad-crc")
        and not Drawing.unreadable("no-chunk") and not Drawing.unreadable("no-file") and not Drawing.unreadable(nil),
        "a drawing that's there and can't be read (a newer version, a scene this version refuses) is told from a plain picture or a missing file")
    local png = greyPng(40, 30)
    local future = Drawing.newScene()
    future.version = 4
    local newer = assert(Drawing.withScene(png, future))
    check(select(2, Drawing.readScene(newer)) == "version-too-high", "a version 4 drawing: not read")
    local scene, why = Drawing.pictureScene(newer, require("gzreader_b64").encode)
    check(scene ~= nil and why == nil and scene.version == 1 and #scene.elements == 1, "…its picture as a scene to show")
    local pic = scene and scene.elements[1]
    local file = pic and scene.files[pic.fileId]
    check(pic and pic.type == "image" and pic.locked == true and pic.x == 0 and pic.y == 0 and pic.width == 40 / Drawing.SCREEN_PER_UNIT
        and pic.height == 30 / Drawing.SCREEN_PER_UNIT and Drawing.validElement(pic),
        "…one locked picture at its own size (memos stores a drawing's picture at 2 pixels a unit)")
    check(file and file.mimeType == "image/png" and require("gzreader_b64").decode(file.dataURL:match("^data:image/png;base64,(.+)$")) == newer,
        "…the PNG itself, byte for byte")
    check(select(2, Drawing.pictureScene("GIF89a", require("gzreader_b64").encode)) == "not-png", "not a PNG: no picture either")
    -- the sample to try on a Kindle: made with memos' newest engine, then stored as the version after it (memos_engine.py samples)
    local sample = readFile(HERE .. "/media/memos-newer.canvas.png")
    local s_scene, s_why = Drawing.readScene(sample)
    check(s_scene == nil and s_why == "version-too-high" and Drawing.unreadable(s_why), "media/memos-newer.canvas.png (stored as version 4): not read, for its version")
    local shown = Drawing.pictureScene(sample, require("gzreader_b64").encode)
    check(shown ~= nil and #shown.elements == 1 and shown.elements[1].type == "image" and shown.elements[1].width > 400 and shown.elements[1].height > 200
        and Drawing.encode(shown) ~= nil, "…and it has a picture to show in its place")
    -- (left for drawing_format_test.py and the engines: a drawing they refuse)
    if OUT then writeFile(OUT .. "/drawing-20261221-100004.canvas.png", newer) end
end)()

print("== a scene, as the log names it")
;(function()
    check(Drawing.describe(nil) == "not a scene" and Drawing.describe({}) == "version ?, 0 elements"
        and Drawing.describe(Drawing.newScene()) == "version 1, 0 elements", "nothing, an empty table, a new drawing")
    local odd = { version = 3, appState = { paperPattern = "hexagons of my own", paperSpacing = "wide" }, files = { a = {} },
        elements = { { type = "freedraw", isDeleted = true }, { type = "a kind of my own", label = "my words" }, "junk" } }
    check(Drawing.describe(odd) == "version 3, 2 elements: 1 freedraw, 1 other; 1 deleted; 1 pictures; paper of another pattern",
        "a kind or a pattern that isn't memos' is counted, not named (a file's own text never goes in the log): " .. Drawing.describe(odd))
end)()

print("== files")
;(function()
    local dir = os.tmpname()
    os.remove(dir)
    os.execute("mkdir -p '" .. dir .. "'")
    local src, dst = dir .. "/page.png", dir .. "/" .. Drawing.fileName(os.time{ year = 2026, month = 11, day = 11, hour = 20, min = 15, sec = 7 })
    writeFile(src, greyPng(4, 4))
    local scene = Drawing.newScene()
    Drawing.addStroke(scene, { { 1, 1 }, { 2, 3 } })
    check(Drawing.writeFile(src, scene, dst) == true, "writeFile: the PNG with the scene written to a new file")
    check(dst:match("/drawing%-20261111%-201507%.canvas%.png$"), "the name memos gives a drawing: drawing-YYYYMMDD-HHMMSS.canvas.png")
    check(#assert(Drawing.readFile(dst)).elements == 1, "readFile reads it back")
    check(Drawing.writeFile(dst, Drawing.newScene()) == true and #assert(Drawing.readFile(dst)).elements == 0,
        "writeFile over the same file (through a temporary file)")
    local leftovers = io.open(dst .. ".part", "rb")
    check(leftovers == nil, "no temporary file left behind")
    if leftovers then leftovers:close() end
    check(Drawing.writeFile(dir .. "/missing.png", scene) == nil, "a missing PNG: nil")
    check(Drawing.isDrawingName("drawing-20261111-201507.canvas.png") and Drawing.isDrawingName("X.CANVAS.PNG")
        and not Drawing.isDrawingName("photo.png"), "isDrawingName: named like a drawing")
    os.execute("rm -rf '" .. dir .. "'")
end)()

print("== memos' own drawing")
;(function()
    local fixture = HERE .. "/media/memos-v1.canvas.png"
    local png = readFile(fixture)
    local scene, why = Drawing.readScene(png)
    check(scene and why == nil, "memos' test drawing reads (zTXt, written by @usememos/canvas)")
    check(scene and #scene.elements == 0 and scene.appState.viewBackgroundColor == "#1b1b1f", "…an empty dark-paper scene")
    check(scene and scene.appState.futureState == "kept", "…with a field this version doesn't know")
    Drawing.addStroke(scene, { { 0, 0 }, { 2, 2 } })
    local out = assert(Drawing.withScene(png, scene))
    local back = assert(Drawing.readScene(out))
    check(#back.elements == 1 and back.appState.futureState == "kept", "a stroke added to it: written back with the unknown field")
    if OUT then writeFile(OUT .. "/drawing-20261111-201503.canvas.png", out) end
end)()

print("== a drawing made in memos' web app (6 pen strokes, an ellipse, a text)")
;(function()
    local png = readFile(HERE .. "/media/memos-drawing.canvas.png")
    local scene, why = Drawing.readScene(png)
    check(scene and why == nil, "it reads")
    if not scene then return end
    local kinds = {}
    for _i, el in ipairs(scene.elements) do kinds[el.type] = (kinds[el.type] or 0) + 1 end
    check(kinds.freedraw == 6 and kinds.ellipse == 1 and kinds.text == 1, "its elements: 6 strokes, 1 ellipse, 1 text")
    check(scene.appState.viewBackgroundColor == Drawing.PAPER, "its paper is Drawing.PAPER (#fbfaf7)")
    local inks, offsets_ok = true, true
    for _i, el in ipairs(scene.elements) do
        if el.strokeColor ~= Drawing.INK then inks = false end
        if el.type == "freedraw" then
            local mx, my, xx, xy = math.huge, math.huge, 0, 0
            for _j, p in ipairs(el.points) do
                mx, my = math.min(mx, p[1]), math.min(my, p[2]); xx, xy = math.max(xx, p[1]), math.max(xy, p[2])
            end
            if mx ~= 0 or my ~= 0 or math.abs(xx - el.width) > 0.011 or math.abs(xy - el.height) > 0.011 then offsets_ok = false end
        end
    end
    check(inks, "its ink is Drawing.INK (#1a1a1a)")
    check(offsets_ok, "memos' strokes are what Drawing.stroke makes: offsets from the box's top left, box = extent")
    local thick
    for _i, el in ipairs(scene.elements) do if el.type == "freedraw" and el.strokeWidth == 4 then thick = el end end
    check(thick and thick.simulatePressure == true and thick.points[1][3] == 0.5, "a mouse stroke: simulated pressure, 0.5 stored (as ours)")
    check(Drawing.strokeDiameter(2) == 8 and Drawing.strokeDiameter(4) == 14, "full widths 8 and 14 units for widths 2 and 4")
    local text
    for _i, el in ipairs(scene.elements) do if el.type == "text" then text = el end end
    check(text and text.text == "jjjj" and text.containerId == nil, "its text element, its null containerId read as nil")
    check(Drawing.nullsOf(text) ~= nil and Drawing.nullsOf(text).containerId == true and Drawing.encode(scene):find('"containerId":null', 1, true) ~= nil,
        "…and written back as null (memos' sheet can't copy a text whose containerId isn't there)")
    Drawing.addStroke(scene, { { 10, 10 }, { 40, 30 } })
    local back = assert(Drawing.readScene(assert(Drawing.withScene(png, scene))))
    check(#back.elements == 9 and back.elements[9].type == "freedraw", "a stroke added: 9 elements written back")
    if OUT then writeFile(OUT .. "/drawing-20261112-173500.canvas.png", assert(Drawing.withScene(png, scene))) end
end)()

print("== notepaper: a background as memos keeps one")
;(function()
    package.preload["gettext"] = package.preload["gettext"] or function() return function(t) return t end end
    local Notepaper = require("gzreader_notepaper")
    local scene = Notepaper.scene("college")
    local bg = scene.elements[1]
    check(bg and bg.type == "image" and bg.locked and scene.files[bg.fileId] and #Notepaper.LIST == 30
        and Notepaper.LIST[1].id == "blank" and Notepaper.get("checklist").label == "Checklist" and Notepaper.get("cornell").label == "Cornell note"
        and Notepaper.get("gregg") ~= nil,
        "a new page on College rule: its picture under everything, in the scene's files (thirty papers offered, Blank first; the earlier ones still known)")
    local labels = {}
    for _i, p in ipairs(Notepaper.all()) do labels[#labels + 1] = p.label end
    check(table.concat(labels, "|") == "Blank|Narrow ruled|Medium ruled|Wide ruled|Narrow ruled with margin|Legal pad|"
        .. "Medium ruled with margin|College rule|Wide ruled with margin|Medium ruled top|Medium ruled bottom|Vertical ruled with margin|"
        .. "Vertical ruled|Graph|Graph large|Dotted|Dotted top|Dotted bottom|"
        .. "Checklist small|Checklist|2 Column|Daily planner|Weekly boxes|Weekly columns|"
        .. "Monthly planner|Meeting notes|Cornell note|Habit tracker|Storyboard|Music",
        "the papers offered: the Kindle Scribe's thirty templates, in its order (six to a row, as its chooser)")
    local function isFile(path) local f = path and io.open(path, "rb"); if f then f:close() end; return f ~= nil end
    local tiles, seen = true, {}
    for _i, p in ipairs(Notepaper.LIST) do
        if seen[p.id] or (p.file and not (isFile(Notepaper.path(p)) and isFile(Notepaper.tile(p)))) then tiles = false end
        seen[p.id] = true
    end
    check(tiles and Notepaper.tile(Notepaper.get("blank")) == nil, "…each has its page and the chooser's small tile (Blank: neither)")
    -- in colour (blue rules, a red margin line): shown so on a colour screen and in Memos
    local function coloured(path)
        local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
        local at = data:find("PLTE", 1, true)
        if not at then return false end
        local n = ((data:byte(at - 4) * 256 + data:byte(at - 3)) * 256 + data:byte(at - 2)) * 256 + data:byte(at - 1)
        for i = at + 4, at + 3 + n - 2, 3 do
            local r, g, b = data:byte(i, i + 2)
            if math.abs(r - b) > 30 or math.abs(r - g) > 30 then return true end
        end
        return false
    end
    local grey = {}
    for _i, p in ipairs(Notepaper.LIST) do
        if p.file and not p.id:match("^dots") and not coloured(Notepaper.path(p)) then grey[#grey + 1] = p.id end
    end
    -- the papers with a colour of their own: the legal pad's yellow page, the bands of Weekly planner 2 and Meeting notes
    local function has(path, r0, g0, b0)
        local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
        local at = data:find("PLTE", 1, true)
        local n = ((data:byte(at - 4) * 256 + data:byte(at - 3)) * 256 + data:byte(at - 2)) * 256 + data:byte(at - 1)
        for i = at + 4, at + 3 + n - 2, 3 do
            local r, g, b = data:byte(i, i + 2)
            if math.abs(r - r0) + math.abs(g - g0) + math.abs(b - b0) <= 12 then return true end
        end
        return false
    end
    check(has(Notepaper.path(Notepaper.get("legal")), 250, 242, 178) and has(Notepaper.tile(Notepaper.get("legal")), 250, 242, 178)
        and has(Notepaper.path(Notepaper.get("weekly-2")), 168, 214, 214) and has(Notepaper.tile(Notepaper.get("weekly-2")), 168, 214, 214)
        and has(Notepaper.path(Notepaper.get("meeting")), 196, 222, 170) and has(Notepaper.path(Notepaper.get("meeting")), 200, 190, 228),
        "Legal pad is yellow, Weekly planner 2 has its teal band, Meeting notes its teal, green and purple ones (pages and tiles)")
    check(#grey == 0 and coloured(Notepaper.path(Notepaper.get("ruled-medium-margin")))
        and coloured(Notepaper.tile(Notepaper.get("weekly"))),
        "the papers are in colour (a colour screen and Memos show them so; Dotted is grey dots): " .. table.concat(grey, ","))
    local msc = Notepaper.scene("music")
    check(msc.files[msc.elements[1].fileId].dataURL == Notepaper.dataURL("music")
        and require("ffi/sha2").base64_to_bin(Notepaper.dataURL("music"):match(",(.*)$")) == io.open(Notepaper.path(Notepaper.get("music")), "rb"):read("*a"),
        "a page on a paper carries the paper's own PNG to Memos, byte for byte (its colours with it)")
    -- notebook paper: the margin papers have their three punched holes (pale grey discs left of the margin line)
    ;(function()
        local f = io.open(Notepaper.path(Notepaper.get("ruled-medium-margin")), "rb"); local now = f:read("*a"); f:close()
        f = io.open(Notepaper.path(Notepaper.get("ruled-medium-margin-plain")), "rb"); local was = f:read("*a"); f:close()
        check(now ~= was and #now > 0 and #was > 0 and Notepaper.get("ruled-medium-margin").label == "Medium ruled with margin"
            and Notepaper.get("ruled-wide-margin-plain") ~= nil and Notepaper.get("ruled-narrow-margin-plain") ~= nil,
            "the margin papers are notebook paper again (punched holes); the ones without are kept for pages drawn on them")
    end)()
    for _i, p in ipairs(Notepaper.EARLIER) do
        local sc = Notepaper.scene(p.id)
        check(not seen[p.id] and sc.elements[1] and Notepaper.idOf(sc, sc.elements[1]) == p.id,
            p.label .. " (offered before): not in the chooser, a page on it still known as it")
    end
    local every = {}
    for _i, p in ipairs(Notepaper.LIST) do every[#every + 1] = p end
    for _i, p in ipairs(Notepaper.EARLIER) do every[#every + 1] = p end
    for _i, p in ipairs(every) do
        if p.file then
            local url = Notepaper.dataURL(p.id)
            local png = url and require("ffi/sha2").base64_to_bin(url:match(",(.*)$"))
            local w, h = png and png:sub(17, 20), png and png:sub(21, 24)
            local function be(x) local a, b, c, d = x:byte(1, 4); return ((a * 256 + b) * 256 + c) * 256 + d end
            check(png and png:sub(1, 8) == "\137PNG\r\n\26\n" and be(w) == Notepaper.W and be(h) == Notepaper.H,
                p.label .. ": a PNG at memos' stored size (" .. Notepaper.W .. " x " .. Notepaper.H .. ")")
        end
    end
    Drawing.addStroke(scene, { { 100, 120 }, { 400, 160 } })
    local png = greyPng(4, 4)
    local out = assert(Drawing.withScene(png, scene))
    local back = assert(Drawing.readScene(out))
    check(back.files[back.elements[1].fileId].dataURL == Notepaper.dataURL("college"), "read back: the paper's picture as it was")
    if OUT then writeFile(OUT .. "/drawing-20261112-221000.canvas.png", out) end
end)()

print("== your own notepaper (PNG files in settings/gzreader-notepaper)")
;(function()
    local Notepaper = require("gzreader_notepaper")
    package.preload["libs/libkoreader-lfs"] = package.preload["libs/libkoreader-lfs"] or function() return require("lfs") end
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not (ok and lfs and OUT) then print("  (skipped: no lfs / work folder)"); return end
    local dir = OUT .. "/own-paper"
    os.execute("mkdir -p '" .. dir .. "'")
    local real_dir = Notepaper.ownDir
    Notepaper.ownDir = function() return dir end
    check(#Notepaper.own() == 0 and #Notepaper.all() == #Notepaper.LIST, "no files: only the papers that come with GZreader")
    writeFile(dir .. "/Planner page.png", greyPng(60, 80))
    writeFile(dir .. "/notes.txt", "not a picture")
    writeFile(dir .. "/broken.png", "PNG? no")
    writeFile(dir .. "/huge.png", greyPng(1500, 100))
    local own = Notepaper.own()
    check(#own == 1 and own[1].id == "own:Planner page.png" and own[1].label == "Planner page" and own[1].w == 60 and own[1].h == 80,
        "a PNG there is a paper, named after its file (not other files, a broken PNG, or one over 1440 px)")
    local all = Notepaper.all()
    check(#all == #Notepaper.LIST + 1 and all[#all].id == "own:Planner page.png" and Notepaper.get("own:Planner page.png") ~= nil
        and Notepaper.path(Notepaper.get("own:Planner page.png")) == dir .. "/Planner page.png",
        "…listed after GZreader's own")
    local scene = Notepaper.scene("own:Planner page.png")
    local bg = scene.elements[1]
    check(bg and bg.type == "image" and bg.locked and bg.width == 60 and bg.height == 80
        and scene.files[bg.fileId].dataURL:match("^data:image/png;base64,") ~= nil,
        "a page on it: the picture under everything at its own size, as Memos keeps a background")
    check(Notepaper.idOf(scene, bg) == "own:Planner page.png", "…recognised again when the drawing is opened")
    os.remove(dir .. "/Planner page.png")
    check(Notepaper.get("own:Planner page.png") == nil and Notepaper.idOf(scene, bg) == nil,
        "the file gone: the drawing keeps its picture, the paper is no longer offered")
    Notepaper.ownDir = real_dir
end)()

print(string.format("drawing: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
