-- The shelves' look (ZenOS's home/widgets/shelf.lua, GZreader's bookshelf):
-- page-block tops, the cloth's light, the board, the books' shadow on the
-- wall, drawn after AndyHazz's Bookshelf plugin. Painted into real
-- Blitbuffers and read back.
--   luajit shelf_look_test.lua <repo> <koreader dir>
local REPO, KOROOT = arg[1], arg[2]
package.path = REPO .. "/frontend/?.lua;" .. KOROOT .. "/?.lua;" .. KOROOT .. "/frontend/?.lua;" .. package.path
local function preload(name, val) package.preload[name] = function() return val end end
preload("libs/libkoreader-lfs", { attributes = function() end, currentdir = function() return "." end })
preload("logger", { dbg = function() end, info = function() end, warn = function() end, err = print })
preload("device", { screen = {} })
local pass, fail = 0, 0
local function check(ok, what)
    if ok then pass = pass + 1 else fail = fail + 1 end
    print((ok and "  ok   " or "  FAIL ") .. what)
end

print("The shelves' look: page-block tops, the wall's shadow, the board (after Bookshelf's)")
do
    local Device = require("device")
    local was_screen = Device.screen
    Device.screen = { getWidth = function() return 600 end, getHeight = function() return 800 end, scaleBySize = function(_s, v) return v end }
    local SHELF = "modules/filebrowser/patches/home/widgets/shelf"
    local names = { SHELF, "ui/font", "ui/geometry", "ui/gesturerange", "ui/widget/container/inputcontainer",
        "ui/widget/textwidget", "ui/widget/container/widgetcontainer", "modules/filebrowser/patches/home/widgets/cover_common", "common/cover_utils" }
    local saved = {}
    for _i, m in ipairs(names) do saved[m] = package.loaded[m] end
    local function class() return { extend = function(_s, o) return o or {} end, new = function(_s, o) return o or {} end } end
    local okb, BB = pcall(require, "ffi/blitbuffer")
    for _i, m in ipairs({ "ui/font", "ui/geometry", "ui/gesturerange", "ui/widget/container/inputcontainer", "ui/widget/textwidget",
        "ui/widget/container/widgetcontainer", "modules/filebrowser/patches/home/widgets/cover_common", "common/cover_utils" }) do
        package.loaded[m] = class()
    end
    package.loaded[SHELF] = nil
    local oks, Sh = pcall(dofile, REPO .. "/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua")
    check(okb and oks, "shelf.lua loads with the real Blitbuffer " .. tostring(not oks and Sh or ""))
    if okb and oks then
        check(Sh.topEdge(50) == 0 and Sh.topEdge(60) == 8 and Sh.topEdge(90) == 12 and Sh.topEdge(150) == 13 and Sh.topEdge(400) == 13,
            "a book's top: its cover's width seen from 12 degrees above, none on a short book, 13 px at most (" .. Sh.topEdge(60) .. ", " .. Sh.topEdge(90) .. ", " .. Sh.topEdge(150) .. ")")
        check(Sh.boardShade(0.2) > 0.2 and Sh.boardShade(0.2) < 1 and Sh.boardShade(0.9) <= 1 and Sh.boardShade(0.9) > 0.9, "the boards: darker than the cloth, never past black")
        -- lettering: 1 px a letter per type size (bold or not), a line as tall as its size
        local m = { width = function(str, size) return #str * size / 2 end, lineH = function(size) return size end,
            tuck = function() return 0 end, gap = 10, max = 20 }
        local function show(f) return f.size .. ":" .. table.concat(f.lines, "/") .. ":" .. tostring(f.author) end
        local f = Sh.fitSpine("Emma", "Jane Austen", 200, 50, m)
        check(f.size == 20 and #f.lines == 1 and f.author == "after" and f.a_size == 17, "a short title: big, its author after it on the same line (" .. show(f) .. ")")
        f = Sh.fitSpine("Frankenstein", "Mary Shelley", 130, 50, m)
        check(f.size == 20 and #f.lines == 1 and f.author == "line", "no room after it: the author on a line of its own (" .. show(f) .. ")")
        f = Sh.fitSpine("Alice's Adventures in Wonderland", "Lewis Carroll", 130, 50, m)
        check(not f.cut and #f.lines == 2 and f.lines[1] == "Alice's Adventures" and f.lines[2] == "in Wonderland" and f.size <= 14,
            "a long title: whole, in two lines of about the same length, in smaller type (" .. show(f) .. ")")
        f = Sh.fitSpine("Kidnapped", "R. L. Stevenson", 110, 40, m)
        check(f.lines[1] == "Kidnapped" and f.author == "line" and f.size == 17, "a long name: the title a little smaller so the author has its line (" .. show(f) .. ")")
        f = Sh.fitSpine("Hamlet", "", 100, 40, m)
        check(f.size == 20 and f.author == nil, "no author: the title alone")
        f = Sh.fitSpine("The Innocence of Father Brown and Other Stories of Detection", "G. K. Chesterton", 90, 30, m)
        check(f.cut and f.size == Sh.TITLE_MIN and #f.lines == 2 and f.author == nil, "too long for the spine even in the smallest type: as many lines as fit, the last cut (" .. show(f) .. ")")
        check(Sh.wrapTitle("Supercalifragilistic", 50, function(str) return #str * 6 end, 3) == nil
            and #Sh.wrapTitle("a b c d e f", 12, function(str) return #str * 6 end, 6) == 6
            and Sh.wrapTitle("a b c d e f", 12, function(str) return #str * 6 end, 5) == nil, "a word too long for the run, or more lines than fit: not wrapped")
        local function lum(bb, x, y) return bb:getPixel(x, y):getColor8().a end
        -- the page block between its boards
        local bb = BB.new(60, 40, BB.TYPE_BB8)
        bb:fill(BB.COLOR_WHITE)
        Sh.paintTop(bb, 10, 5, 40, 12, 0.5)
        local board, paper = lum(bb, 10, 10), lum(bb, 30, 16)
        local lines = 0
        for x = 14, 45 do if lum(bb, x, 10) < 200 and lum(bb, x, 10) > board then lines = lines + 1 end end
        check(board < 100 and lum(bb, 49, 10) == board and lum(bb, 12, 10) == board, "the top: a board up each side, darker than the cloth (" .. board .. ")")
        check(lines >= 5 and lines <= 26, "…page lines on paper between them (" .. lines .. " of 32 columns)")
        check(lum(bb, 30, 5) < 200 and lum(bb, 30, 5) > board and lum(bb, 30, 4) == 255 and lum(bb, 30, 17) == 255,
            "…the row above the paper is the wall's shadow; nothing outside its box")
        check(paper ~= nil and lum(bb, 13, 16) == board and lum(bb, 46, 16) == board, "…the boards turn in where they meet the spine")
        -- the cloth's light
        local cl = BB.new(40, 10, BB.TYPE_BB8)
        cl:fill(BB.gray(0.5))
        Sh.shadeRamp(cl, 0, 0, 40, 10)
        check(lum(cl, 0, 5) < lum(cl, 20, 5) and lum(cl, 20, 5) < lum(cl, 39, 5) and math.abs(lum(cl, 20, 5) - 128) <= 3,
            "a spine is a touch darker at its left edge than its right (" .. lum(cl, 0, 5) .. ", " .. lum(cl, 20, 5) .. ", " .. lum(cl, 39, 5) .. ")")
        -- the board: its top darkest at the back, a bright edge, the front, a shadow under it
        local wall = BB.new(200, 60, BB.TYPE_BB8)
        wall:fill(BB.COLOR_WHITE)
        Sh.paintBoard(wall, 0, 20, 200)
        local back, near = lum(wall, 100, 17), lum(wall, 100, 24)
        local front = lum(wall, 100, 28)
        check(back < near and near <= 255 and lum(wall, 100, 16) == 255, "the board's top starts " .. Sh.STAND .. " px behind the books' feet, darkest at the back (" .. back .. " to " .. near .. ")")
        check(lum(wall, 2, 17) == 255 and lum(wall, 2, 28) == front, "…narrower at the back than its front")
        check(lum(wall, 100, 25) > front and lum(wall, 100, 20 + Sh.BOARD_H - 1) < front, "…a bright line along its edge, a dark one under its front")
        check(lum(wall, 100, 20 + Sh.BOARD_H) < 255 and lum(wall, 100, 20 + Sh.BOARD_H + Sh.UNDER_H + 1) == 255, "…and its shadow on the wall below")
        -- the books' shadow on the wall
        local spans = { { x = 40, w = 20, h = 60 }, { x = 60, w = 20, h = 40 } }
        check(Sh.recessHorizon(spans, 45, 14) == 60 and Sh.recessHorizon(spans, 65, 14) == 54 and Sh.recessHorizon(spans, 85, 14) == 34
            and Sh.recessHorizon(spans, 30, 14) == 50 and Sh.recessHorizon(spans, 10, 14) == 0,
            "the shadow leans over what's beside a book and falls away at 45 degrees, " .. Sh.RECESS_SIDE .. " px at most")
        local room = BB.new(140, 100, BB.TYPE_BB8)
        room:fill(BB.COLOR_WHITE)
        Sh.paintDepth(room, 90, spans)
        check(lum(room, 50, 90 - Sh.STAND - 61) < 255 and lum(room, 50, 90 - Sh.STAND - 60 - Sh.RECESS_HALO - 2) == 255, "a little of it shows above a book's top, and no further")
        check(lum(room, 84, 80) < 255 and lum(room, 84, 80) < lum(room, 92, 80) + 1 and lum(room, 110, 80) == 255 and lum(room, 36, 80) < 255,
            "…and past both ends of the row, fading out")
        check(lum(room, 50, 90) < 255, "…and the books darken the board where they stand")
        local empty = BB.new(20, 20, BB.TYPE_BB8)
        empty:fill(BB.COLOR_WHITE)
        check(pcall(Sh.paintDepth, empty, 10, {}) and lum(empty, 5, 5) == 255, "an empty shelf has no shadow")
    end
    for _i, m in ipairs(names) do package.loaded[m] = saved[m] end
    Device.screen = was_screen
end

print("The shelves' theme and ornaments (gzreader_shelftheme.lua)")
do
    local settings = {}
    G_reader_settings = { -- luacheck: ignore
        readSetting = function(_s, k) return settings[k] end,
        saveSetting = function(_s, k, v) settings[k] = v end,
    }
    local Device = require("device")
    Device.screen = { scaleBySize = function(_s, v) return v end }
    local dir_files
    package.loaded["libs/libkoreader-lfs"] = {
        attributes = function(path) return dir_files and path:match("/ornaments$") and "directory" or nil end,
        dir = function() local i = 0; return function() i = i + 1; return dir_files[i] end end,
        mkdir = function() end,
    }
    package.preload["gettext"] = function() return function(str) return str end end
    local WORK = os.getenv("TMPDIR") or "/tmp"
    local udir = WORK .. "/gz-orn-test"
    os.execute("rm -rf '" .. udir .. "' && mkdir -p '" .. udir .. "/gzreader/ornaments'")
    package.loaded["datastorage"] = { getSettingsDir = function() return udir end }
    local ok, Theme = pcall(dofile, REPO .. "/plugins/gzreader.koplugin/gzreader_shelftheme.lua")
    check(ok, "gzreader_shelftheme loads " .. tostring(not ok and Theme or ""))
    if ok then
        local real_changed = Theme.changed
        Theme.changed = function() Theme.planks, Theme.images, Theme.found = {}, {}, nil end
        check(Theme.get() == "oak" and Theme.ornaments() == "room", "to begin with: the Oak plank, ornaments where there's room")
        check(Theme.set("walnut") and Theme.get() == "walnut" and not Theme.set("marble") and Theme.get() == "walnut", "a theme is one of Plain, Oak, Walnut")
        settings[Theme.SETTING] = "nonsense"
        check(Theme.get() == "oak", "a theme this version doesn't know: Oak")
        check(Theme.setOrnaments("always") and Theme.ornaments() == "always" and not Theme.setOrnaments("lots"), "ornaments: off, where there's room, or on every page")
        Theme.set("plain")
        check(Theme.plank(600, 8, 9) == nil, "Plain: no picture for the plank (the board is drawn in greys)")
        -- none comes with GZreader now: the ornament packs (docs/ornaments), as gzreader_ornamentpacks.lua gives them once downloaded
        Theme.today = { 6, 10 }
        check(#Theme.BUILT_IN == 0 and #Theme.list() == 0, "no ornament comes with GZreader: none until packs are downloaded (or your own)")
        local ORN = REPO .. "/docs/ornaments"
        local index = dofile(KOROOT .. "/common/dkjson.lua").decode(io.open(ORN .. "/index.json", "rb"):read("*a"))
        package.loaded["gzreader_ornamentpacks"] = { entries = function()
            local out = {}
            for _i, pk in ipairs(index.packs) do
                for _k, it in ipairs(pk.items) do
                    out[#out + 1] = { path = ORN .. "/files/" .. it.id .. ".png", colour = ORN .. "/files/" .. it.tile .. ".png", name = it.key,
                        label = it.name, tall = it.tall, season = it.season, when = it.when, photo = true, pack = pk.slug }
                end
            end
            return out
        end }
        Theme.found = nil
        local list = Theme.list()
        check(#list == 19 and list[1].name == "ornament-photo-potted-plant-01.png" and list[1].aspect > 0.3 and list[1].aspect < 0.6 and list[19].name == "ornament-photo-christmas-tree.png",
            "GZreader's 19 ornaments, all five packs downloaded (their shape from the picture's header, their names as before)")
        local photos = 0
        for _i, e in ipairs(list) do
            if e.photo then
                photos = photos + 1
                local head = io.open(e.path, "rb")
                local magic = head and head:read(4) or ""
                if head then head:close() end
                if magic ~= "\137PNG" then photos = -100 end
            end
        end
        local credits = io.open(ORN .. "/CREDITS.md", "r"):read("*a")
        local shipped = 0
        local ls = io.popen("ls '" .. REPO .. "/plugins/gzreader.koplugin/icons/shelf'")
        for name in ls:lines() do if name:match("^ornament%-") then shipped = shipped + (name:match("^ornament%-photo%-.*%.png$") and 1 or -100) end end
        ls:close()
        check(photos == 19 and shipped == 0 and list[17].label == "Seashell" and not list[17].season and list[18].label == "Pumpkin" and list[18].season,
            "all are photorealistic pictures, none left in GZreader's own folder: 17 standing all year, and the pumpkin and the Christmas tree")
        check(credits:find("ornament-photo-christmas-tree", 1, true) and credits:find("supplied by the owner", 1, true),
            "…the three the owner supplied are listed as his, their source not recorded")
        check(credits:find("Poly Haven", 1, true) and credits:find("CC0", 1, true) and credits:find("concrete_cat_statue", 1, true) and credits:find("dutch_ship_medium", 1, true),
            "…credited: Poly Haven's objects, CC0, by name")
        -- seasons
        local tree
        for _i, e in ipairs(list) do if e.name == "ornament-photo-christmas-tree.png" then tree = e end end
        check(Theme.inSeason({ 11, 20, 1, 6 }, 12, 25) and Theme.inSeason({ 11, 20, 1, 6 }, 1, 6) and Theme.inSeason({ 11, 20, 1, 6 }, 11, 20)
            and not Theme.inSeason({ 11, 20, 1, 6 }, 1, 7) and not Theme.inSeason({ 11, 20, 1, 6 }, 11, 19)
            and Theme.inSeason({ 3, 1, 5, 31 }, 4, 15) and not Theme.inSeason({ 3, 1, 5, 31 }, 6, 1) and Theme.inSeason(nil, 6, 1),
            "a season runs from a day to a day, over New Year too")
        local function names(t) local o = {}; for i, e in ipairs(t) do o[i] = e.label end; return table.concat(o, ", ") end
        check(#(Theme.standing()) == 17 and (Theme.standing())[1].photo and (Theme.standing())[17].label == "Seashell",
            "in June: the 17 that stand all year")
        Theme.today = { 12, 10 }
        local on, seasonal = Theme.standing()
        check(#on == 18 and names(seasonal) == "Christmas tree", "in December: the Christmas tree joins them")
        local festive = 0
        for i = 1, 300 do if Theme.pick("downloads:" .. i .. ":2").season then festive = festive + 1 end end
        check(festive > 180 and festive < 270, "…and takes about two places of three (" .. festive .. " of 300)")
        Theme.today = { 10, 31 }
        check(names(select(2, Theme.standing())) == "Pumpkin", "in October: the pumpkin")
        Theme.today = { 4, 2 }
        check(#select(2, Theme.standing()) == 0 and #(Theme.standing()) == 17, "in April: no seasonal one")
        Theme.today = { 6, 10 }
        Theme.setOn(tree, true)
        check(Theme.isOn(tree) and #select(2, Theme.standing()) == 0 and #(Theme.standing()) == 18, "ticked by hand: the Christmas tree stands in June too, as one among the others")
        Theme.today = { 12, 10 }
        Theme.setOn(tree, false)
        check(not Theme.isOn(tree) and #select(2, Theme.standing()) == 0 and #(Theme.standing()) == 17, "unticked by hand: not even at Christmas")
        Theme.resetChosen()
        check(Theme.isOn(tree), "\"Seasonal ones in their season again\": back to its season")
        Theme.today = { 6, 10 }
        -- the reader's own: PNG and SVG files, by name, others left out
        local function write(name, data) local f = io.open(udir .. "/gzreader/ornaments/" .. name, "wb"); f:write(data); f:close() end
        write("globe.png", "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\200\0\0\0\100" .. string.rep("\0", 16))
        write("Vase.SVG", '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 80"></svg>')
        write("notes.txt", "x")
        write("broken.svg", "<svg></svg>")
        dir_files = { ".", "..", "notes.txt", "globe.png", "broken.svg", "Vase.SVG", ".hidden.png" }
        Theme.found = nil
        list = Theme.list()
        check(#list == 21 and list[20].name == "Vase.SVG" and list[20].aspect == 0.5 and list[20].label == "Vase" and list[21].name == "globe.png" and list[21].aspect == 2,
            "your own PNG and SVG files join them (their shape from the file); other files and broken ones don't (" .. #list .. ")")
        check(Theme.userDir(false) == udir .. "/gzreader/ornaments", "…from koreader/settings/gzreader/ornaments")
        -- which one stands where: the same every time
        local a, b = Theme.pick("downloads:1:3"), Theme.pick("downloads:1:3")
        local seen = {}
        for i = 1, 40 do seen[Theme.pick("downloads:" .. i .. ":1").name] = true end
        local kinds = 0
        for _k in pairs(seen) do kinds = kinds + 1 end
        check(a == b and kinds >= 12, "the same place has the same ornament every time; different places, different ones (" .. kinds .. " of 19)")
        -- sizes: 80% of the books' room, narrower when the room is, never under 2/3
        local plant = list[1]
        local w, h = Theme.size(plant, 150, 400)
        check(h == 120 and math.abs(w - 120 * plant.aspect) <= 1, "an ornament stands 80% as tall as the books' room (" .. tostring(w) .. " x " .. tostring(h) .. ")")
        local w2, h2 = Theme.size(plant, 150, 60)
        check(w2 == 40 and h2 and h2 < 120 and h2 >= 80, "less room: smaller, its shape kept (" .. tostring(w2) .. " x " .. tostring(h2) .. ")")
        check(Theme.size(plant, 150, 50) == nil and Theme.size(plant, 20, 400) == nil, "too little room, or a tiny shelf: none")
        check(Theme.reserve(150) == 120 + 20, "an ornament on every page: the bottom shelf keeps room for the widest (as wide as the usual height at most)")
        local vase
        for _i, e in ipairs(list) do if e.label == "Blue and white vase" then vase = e end end
        check(select(2, Theme.size(vase, 150, 400)) == 108 and select(2, Theme.size(tree, 150, 400)) == 142, "some stand shorter or taller than the rest: a vase 72% of the books' room, the tree 95%")
        -- an ornament stands on its lowest drawn row
        local pic = { getWidth = function() return 20 end, getHeight = function() return 30 end,
            getPixel = function(_s, x, y) return { alpha = (y <= 24 and x >= 8 and x <= 12) and 255 or 0 } end }
        check(Theme.emptyFoot(pic) == 5, "the empty rows under a picture are measured (Bookshelf's two leave a margin there): it stands on what's drawn")
        -- shading on 16 greys: dithered, not banded
        do
            local BBm = require("ffi/blitbuffer")
            local g = BBm.new(64, 16, BBm.TYPE_BB8A)
            for gx = 0, 63 do for gy = 0, 15 do g:setPixel(gx, gy, BBm.Color8A(104 + math.floor(gx / 4), gy < 12 and 255 or 0)) end end
            local before = g:getPixel(10, 14):getColor8A().a
            check(Theme.dither(g), "a shaded picture's greys are dithered")
            local levels, sum, off = {}, 0, 0
            for gx = 0, 63 do for gy = 0, 11 do
                local v = g:getPixel(gx, gy):getColor8A().a
                levels[v] = true
                sum = sum + v
                if v % 17 ~= 0 then off = off + 1 end
            end end
            local n = 0
            for _v in pairs(levels) do n = n + 1 end
            local mean = sum / (64 * 12)
            check(off == 0 and n == 2 and levels[102] and levels[119], "…to the screen's 16 greys: a slope from 104 to 119 becomes a mix of 102 and 119, no in-between")
            check(math.abs(mean - 111.5) < 2, "…its tone kept (" .. string.format("%.1f", mean) .. " for 111.5)")
            local row_a, row_b = 0, 0
            for gy = 0, 11 do if g:getPixel(2, gy):getColor8A().a == 119 then row_a = row_a + 1 end; if g:getPixel(60, gy):getColor8A().a == 119 then row_b = row_b + 1 end end
            check(row_b > row_a, "…the lighter end has more of the lighter grey (" .. row_a .. " then " .. row_b .. " of 12)")
            check(g:getPixel(10, 14):getColor8A().a == before and g:getPixel(10, 14):getColor8A().alpha == 0, "…what's transparent is left alone")
            g:free()
        end
        -- colour screens (the Colorsoft): ornaments and the players keep their colour
        do
            local BBm = require("ffi/blitbuffer")
            local Colour = dofile(REPO .. "/plugins/gzreader.koplugin/gzreader_colour.lua")
            package.loaded["gzreader_colour"] = Colour
            local screen = require("device").screen
            local SHELF_DIR = REPO .. "/plugins/gzreader.koplugin/icons/shelf"
            local function read(path) local f = io.open(path, "rb"); local d = f and f:read("*a") or ""; if f then f:close() end; return d end
            check(not Colour.enabled() and not Theme.colour(), "a grey screen: the grey pictures, as before")
            screen.isColorEnabled = function() return true end
            local tsrc = read(REPO .. "/plugins/gzreader.koplugin/gzreader_shelftheme.lua")
            check(Colour.enabled() and Theme.colour() and tsrc:find('path = entry.colour or require("gzreader_colour").variant(path)', 1, true) ~= nil,
                "a colour screen: a pack's ornament shows its colour picture (its tile)")
            check(Colour.variant(SHELF_DIR .. "/plank-oak.png") == SHELF_DIR .. "/plank-oak.png" and Colour.variant("/nowhere/vase.png") == "/nowhere/vase.png",
                "…a picture without a colour version (your own ornaments too): itself")
            local missing, grey_ones = {}, 0
            for _i, e in ipairs(Theme.list()) do
                if e.photo then
                    local gp, cp = read(e.path), read(e.colour or "")
                    -- (PNG header: width and height at 17..24, colour type at 26: 4 grey + alpha, 6 colour + alpha)
                    if not (e.colour and cp:sub(1, 4) == "\137PNG" and cp:byte(26) == 6 and gp:byte(26) == 4 and gp:sub(17, 24) == cp:sub(17, 24)) then
                        missing[#missing + 1] = e.name
                    end
                    grey_ones = grey_ones + 1
                end
            end
            check(grey_ones == 19 and #missing == 0, "all 19 of GZreader's ornaments have a colour picture of the same size (" .. table.concat(missing, ", ") .. ")")
            local cred = read(REPO .. "/docs/ornaments/CREDITS.md")
            check(cred:find("Colour versions", 1, true) ~= nil, "…and the credits say where the colour ones are from")
            local function shape(svg) return (svg:gsub("#%x%x%x%x%x%x", "#"):gsub("#%x%x%x", "#")) end
            local function coloured(svg)
                for r, g2, bl in svg:gmatch("#(%x%x)(%x%x)(%x%x)") do
                    if math.abs(tonumber(r, 16) - tonumber(bl, 16)) > 40 or math.abs(tonumber(r, 16) - tonumber(g2, 16)) > 40 then return true end
                end
                return false
            end
            for _i, name in ipairs({ "walkman", "cdplayer", "walkman_player", "cd_player" }) do
                local grey, col = read(SHELF_DIR .. "/" .. name .. ".svg"), read(SHELF_DIR .. "/colour/" .. name .. ".svg")
                check(#col > 0 and Colour.variant(SHELF_DIR .. "/" .. name .. ".svg") == SHELF_DIR .. "/colour/" .. name .. ".svg"
                    and shape(grey) == shape(col) and coloured(col) and not coloured(grey),
                    name .. ".svg: a colour drawing, the same shapes as the grey one")
            end
            check(read(REPO .. "/plugins/gzreader.koplugin/gzreader_shelfview.lua"):find('require("gzreader_colour").variant(file)', 1, true) ~= nil
                and read(REPO .. "/plugins/gzreader.koplugin/gzreader_deck.lua"):find('require("gzreader_colour").variant(file)', 1, true) ~= nil,
                "the shelf's players and the player screens ask for the colour drawing")
            -- dithering keeps the colour there: each of red, green and blue to 16 levels
            local c = BBm.new(64, 16, BBm.TYPE_BBRGB32)
            for gx = 0, 63 do for gy = 0, 15 do c:setPixel(gx, gy, BBm.ColorRGB32(200 + math.floor(gx / 4), 110, 40, gy < 12 and 255 or 0)) end end
            check(Theme.dither(c, true), "a colour picture is dithered")
            local off, reds, sum_r, sum_g, sum_b = 0, {}, 0, 0, 0
            for gx = 0, 63 do for gy = 0, 11 do
                local px = c:getPixel(gx, gy):getColorRGB32()
                if px.r % 17 ~= 0 or px.g % 17 ~= 0 or px.b % 17 ~= 0 then off = off + 1 end
                reds[px.r] = true
                sum_r, sum_g, sum_b = sum_r + px.r, sum_g + px.g, sum_b + px.b
            end end
            local n = 64 * 12
            check(off == 0 and reds[204] and reds[221] and math.abs(sum_r / n - 207.5) < 3 and math.abs(sum_g / n - 110) < 3 and math.abs(sum_b / n - 40) < 3,
                "…its colour kept: an orange stays orange (" .. string.format("%.0f, %.0f, %.0f", sum_r / n, sum_g / n, sum_b / n) .. ")")
            local t = c:getPixel(10, 14):getColorRGB32()
            check(t.alpha == 0 and t.r == 202 and t.g == 110, "…what's transparent is left alone")
            Theme.dither(c)
            local gpx = c:getPixel(10, 3):getColorRGB32()
            check(gpx.r == gpx.g and gpx.g == gpx.b, "a grey screen: the same picture comes out in greys, as before")
            c:free()
            screen.isColorEnabled = nil
            check(not Colour.enabled() and Colour.variant(jug) == jug, "colour switched off (KOReader's Color rendering): the grey pictures again")
        end
        check(Theme.emptyFoot({ getWidth = function() return 20 end, getHeight = function() return 30 end, getPixel = function() return {} end }) == 0,
            "a picture without transparency stands on its edge")
        -- where, how many, which end
        local function sides(t) local o = {}; for r = 1, 4 do o[r] = t[r] and t[r]:sub(1, 1) or "-" end; return table.concat(o) end
        check(Theme.count() == 1 and Theme.side() == "right" and Theme.placeOn("home") and Theme.placeOn("downloads") and Theme.placeOn("catalog"),
            "to begin with: one on a page, at the right end, on Home, in Downloads and in the Catalog")
        check(sides(Theme.rowsFor("downloads", { 1, 2, 3 })) == "--r-", "one on a page: the lowest shelf with books")
        check(sides(Theme.rowsFor("downloads", { 1 })) == "r---" and sides(Theme.rowsFor("downloads", {})) == "----", "…a page with one shelf of books: that one; no books: none")
        Theme.setCount(2)
        check(sides(Theme.rowsFor("downloads", { 1, 2, 3 })) == "-rr-" and sides(Theme.rowsFor("downloads", { 1 })) == "r---", "up to two: the two lowest")
        Theme.setCount("all")
        check(Theme.count() == math.huge and sides(Theme.rowsFor("downloads", { 1, 2, 3, 4 })) == "rrrr", "one on every shelf")
        Theme.setSide("left")
        check(sides(Theme.rowsFor("home", { 1, 2 })) == "ll--", "at the left end")
        Theme.setSide("scattered")
        check(sides(Theme.rowsFor("downloads", { 1, 2, 3 })) == "rlr-" and sides(Theme.rowsFor("downloads", { 2, 3 })) == "-rl-",
            "scattered: the first on the right, the next on the left, then the right again")
        check(not Theme.setSide("middle") and not Theme.setCount(7) and not Theme.setCount(0) and Theme.side() == "scattered", "only the choices there are")
        Theme.setPlace("home", false)
        check(not Theme.placeOn("home") and Theme.placeOn("downloads") and sides(Theme.rowsFor("home", { 1 })) == "----" and sides(Theme.rowsFor("downloads", { 1 })) == "r---",
            "Home switched off: none there, Downloads keeps its own")
        Theme.setCount(2)
        check(Theme.keeps("downloads", 3, 3) and Theme.keeps("downloads", 2, 3) and not Theme.keeps("downloads", 1, 3) and not Theme.keeps("home", 1, 1),
            "an ornament on every page: the shelves that get one keep room for it (the two lowest of three; none on Home, switched off)")
        Theme.setPlace("home", true)
        Theme.setCount(1)
        Theme.setSide("right")
        Theme.setOrnaments("room")
        check(not Theme.keeps("downloads", 3, 3), "where there's room: nothing is kept for them")
        check(Theme.plan("x", 30, 150) == nil, "no room beside the books: no ornament planned")
        -- a page's ornaments differ from each other; in season about two of three are seasonal
        Theme.today = { 10, 31 } -- (one seasonal ornament: the pumpkin)
        local repeats, pumpkins, pages = 0, 0, 60
        for pg = 1, pages do
            local p1, p2, p3 = Theme.pick("downloads:" .. pg, 1), Theme.pick("downloads:" .. pg, 2), Theme.pick("downloads:" .. pg, 3)
            if p1 == p2 or p2 == p3 or p1 == p3 then repeats = repeats + 1 end
            for _i, e in ipairs({ p1, p2, p3 }) do if e.label == "Pumpkin" then pumpkins = pumpkins + 1 end end
            if Theme.pick("downloads:" .. pg, 2) ~= p2 then repeats = repeats + 100 end
        end
        check(repeats == 0, "three ornaments on a page are three different ones, the same each time (60 pages)")
        check(pumpkins == pages, "…in October one of the three is the pumpkin (" .. pumpkins .. " on " .. pages .. " pages)")
        Theme.today = { 12, 10 }
        local festive3 = 0
        for pg = 1, pages do for k = 1, 3 do if Theme.pick("downloads:" .. pg, k).season then festive3 = festive3 + 1 end end end
        check(festive3 == pages, "…in December one of the three is the Christmas tree (" .. festive3 .. " on " .. pages .. " pages)")
        Theme.today = { 6, 10 }
        Theme.setOrnaments("off")
        local BB = require("ffi/blitbuffer")
        local wall = BB.new(300, 200, BB.TYPE_BB8)
        wall:fill(BB.COLOR_WHITE)
        check(Theme.paintOrnament(wall, "x", 0, 300, 180, 150) == nil and wall:getPixel(250, 181):getColor8().a == 255
            and Theme.plan("x", 300, 150) == nil and sides(Theme.rowsFor("downloads", { 1, 2 })) == "----", "no ornaments: nothing is planned or drawn")
        -- Settings → … → Bookshelf theme: the theme screen (gzreader_shelfpreview.lua)
        local item = Theme.settingsItem()
        local shown_with
        package.loaded["gzreader_shelfpreview"] = { show = function(cb) shown_with = cb or true; return true end }
        local refreshed
        item.callback({ updateItems = function() refreshed = true end })
        check(item.text == "Bookshelf theme" and item.sub_item_table == nil and item.keep_menu_open and type(shown_with) == "function",
            "Settings: Bookshelf theme opens the theme screen (no list of rows)")
        shown_with()
        check(refreshed, "…and Settings' row is drawn again when it closes")
        package.loaded["gzreader_shelfpreview"] = nil
        package.loaded["gzreader_shelftheme"] = Theme
        local okp, P = pcall(dofile, REPO .. "/plugins/gzreader.koplugin/gzreader_shelfpreview.lua")
        check(okp, "gzreader_shelfpreview loads " .. tostring(not okp and P or ""))
        if okp then
            -- the theme screen's choices
            local secs = P.sections()
            local sec_names = {}
            for i, sec in ipairs(secs) do
                local labels = {}
                for j, c in ipairs(sec.items) do labels[j] = c.label end
                sec_names[i] = sec.title .. ": " .. table.concat(labels, ", ")
            end
            check(table.concat(sec_names, " | ") == "Plank: Oak, Walnut, Plain | Ornaments: None, Where there's room, On every page | Where on the shelf: Right end, Left end, Scattered | How many on a page: One, Up to two, Up to three, Every shelf",
                "the theme screen: " .. table.concat(sec_names, " | "))
            secs[1].items[2].pick(); secs[2].items[3].pick(); secs[3].items[3].pick(); secs[4].items[4].pick()
            check(Theme.get() == "walnut" and Theme.ornaments() == "always" and Theme.side() == "scattered" and Theme.count() == math.huge
                and secs[1].items[2].on() and not secs[1].items[1].on() and secs[2].items[3].on() and secs[3].items[3].on() and secs[4].items[4].on(),
                "a tile sets what it says, and is the one marked")
            secs[1].items[1].pick(); secs[2].items[2].pick(); secs[3].items[1].pick(); secs[4].items[1].pick()
            check(Theme.get() == "oak" and Theme.ornaments() == "room" and Theme.side() == "right" and Theme.count() == 1 and secs[4].items[1].on(),
                "…and back")
            local places = P.places()
            check(#places == 3 and places[1].label == "Home" and places[3].label == "Catalog" and places[1].on(), "chips: Home, Downloads, Catalog")
            places[1].pick()
            check(not Theme.placeOn("home") and not places[1].on(), "…a chip turns its screen's ornaments off")
            places[1].pick()
            check(Theme.placeOn("home"), "…and on")
            -- Which ornaments
            Theme.today = { 6, 10 }
            local all = Theme.list()
            local function find(label) for _i, e in ipairs(all) do if e.label == label then return e end end end
            local xmas, pumpkin = find("Christmas tree"), find("Pumpkin")
            local on_n, total = P.counts()
            local want = 0
            for _i, e in ipairs(all) do if Theme.isOn(e) then want = want + 1 end end
            check(total == #all and on_n == want and on_n == total - 2, "Which ornaments: " .. on_n .. " of " .. total .. " stand (in June, not the seasonal two)")
            check(P.seasonTag(xmas) == "Not in season" and P.seasonTag(find("Potted plant")) == nil, "a seasonal one out of its season says so; the others have no tag")
            Theme.today = { 10, 31 }
            check(P.seasonTag(pumpkin) == "In season" and P.firstShown() == pumpkin, "…in its season it says so, and the preview starts with it")
            Theme.today = { 6, 10 }
            check(not P.seasonalByHand(), "nothing ticked by hand yet")
            Theme.setOn(xmas, true)
            check(Theme.isOn(xmas) and P.seasonTag(xmas) == nil and P.seasonalByHand(), "ticking the Christmas tree in June: it stands all year, no season tag")
            Theme.resetChosen()
            check(not Theme.isOn(xmas) and not P.seasonalByHand(), "Seasonal ones in their season again")
            local n_pages, pg, first, last = P.pageOf(21, 20, 2)
            local pages1, pg1, first1, last1 = P.pageOf(19, 20, 1)
            check(n_pages == 2 and pg == 2 and first == 21 and last == 22 and pages1 == 1 and pg1 == 1 and first1 == 1 and last1 == 20,
                "ornaments on pages: Your own… the last place")
            -- what fits on a screen
            for _i, size in ipairs({ { 600, 800 }, { 1072, 1448 }, { 758, 1024 }, { 824, 1200 } }) do
                local L = P.themeLayout(size[1], size[2])
                local W2 = P.whichLayout(size[1], size[2])
                local grid_end = W2.grid_y + W2.rows * (W2.ph + W2.cap_h) + (W2.rows - 1) * W2.gap
                check(L.rows_y + 2 * L.row_h <= size[2] and L.ph >= 36 and L.sections[4].y + L.sections[4].ph + L.cap_h < L.rows_y
                    and grid_end <= W2.footer_y and W2.per >= 12,
                    "the theme screen and Which ornaments fit " .. size[1] .. " x " .. size[2] .. " (" .. W2.cols .. " x " .. W2.rows .. ")")
            end
        end
        -- while the theme screen is open, a change is only noted; the shelves are drawn again once, when it closes
        local stub_changed = Theme.changed
        Theme.changed = real_changed
        Theme.defer(true)
        local planks_before = Theme.planks
        Theme.found = Theme.list()
        Theme.setOrnaments("always")
        check(Theme.deferred == "pending" and Theme.planks == planks_before and Theme.found == nil and Theme.ornaments() == "always",
            "a change while the theme screen is open: kept, the shelves not drawn yet")
        Theme.defer(false)
        check(Theme.deferred == nil and Theme.planks ~= planks_before, "…drawn again when it closes")
        Theme.defer(true); Theme.defer(false)
        check(Theme.deferred == nil, "…and nothing to do when nothing changed")
        Theme.changed = stub_changed
        -- the little pictures take narrow ornaments the shelves would leave out
        local narrow = { aspect = 0.3, tall = 0.6 }
        check(Theme.size(narrow, 60, 400) == nil and Theme.size(narrow, 60, 400, true) ~= nil, "narrow ornaments: only in the theme screen's pictures")
        -- a hold on an ornament: the theme screen
        local shelf_w, other = {}, {}
        local wall2 = BB.new(300, 200, BB.TYPE_BB8)
        wall2:fill(BB.COLOR_WHITE)
        -- (a picture of its own: pictures aren't decoded here)
        local spot = Theme.paintPlanned(wall2, { img = BB.new(40, 60, BB.TYPE_BB8), w = 40, h = 60 }, 200, 180, shelf_w)
        check(spot ~= nil and Theme.at(shelf_w, { x = spot.x + 2, y = spot.y + 2 }) == spot
            and Theme.at(shelf_w, { x = spot.x - 5, y = spot.y + 2 }) == nil and Theme.at(other, { x = spot.x + 2, y = spot.y + 2 }) == nil,
            "a drawn ornament's place is kept by the shelf that drew it")
        local opened = nil
        package.loaded["gzreader_shelfpreview"] = { show = function() opened = true; return true end }
        local off_it = Theme.hold(shelf_w, { x = spot.x - 5, y = spot.y + 2 })
        check(off_it == false and opened == nil, "a hold beside the ornament: nothing (the shelf's own hold, if any)")
        local on_it = Theme.hold(shelf_w, { x = spot.x + math.floor(spot.w / 2), y = spot.y + math.floor(spot.h / 2) })
        check(on_it == true and opened, "a hold on the ornament: the theme screen")
        package.loaded["gzreader_shelfpreview"] = nil
        Theme.forget(shelf_w)
        check(Theme.at(shelf_w, { x = spot.x + 2, y = spot.y + 2 }) == nil, "drawn again: the old place is forgotten")
    end
    os.execute("rm -rf '" .. udir .. "'")
    -- where it's asked for
    local function slurp(path) local fh = io.open(REPO .. "/" .. path, "r"); local t = fh and fh:read("*a"); if fh then fh:close() end; return t or "" end
    check(slurp("plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua"):find('Theme.plank(w, top_h, front_h)', 1, true)
        and slurp("plugins/gzreader.koplugin/gzreader_bookshop.lua"):find('Theme.plank(r.w, top_h, r.h - top_h)', 1, true),
        "the boards (Home, Downloads) and the Catalog's ledges ask for the theme's plank")
    check(slurp("plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua"):find('rowsFor("home", occupied)', 1, true)
        and slurp("plugins/gzreader.koplugin/gzreader_shelfview.lua"):find('rowsFor("downloads", occupied)', 1, true)
        and slurp("plugins/gzreader.koplugin/gzreader_bookshop.lua"):find('Theme.placeOn("catalog")', 1, true),
        "Home's shelf, Downloads' shelves and the Catalog's ledges ask where their ornaments go")
    for _i, w in ipairs({ { "plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua", "Shelf" },
            { "plugins/gzreader.koplugin/gzreader_shelfview.lua", "Row" }, { "plugins/gzreader.koplugin/gzreader_bookshop.lua", "Page" } }) do
        local src = slurp(w[1])
        local gesture = src:match("function " .. w[2] .. ":onGesture%(ev%)(.-)\nend\n") or ""
        local paint = src:match("function " .. w[2] .. ":paintTo%(bb, x, y%)\n(.-)\n") or ""
        local paint2 = src:match("function " .. w[2] .. ":paintTo%(bb, x, y%)\n.-\n(.-)\n") or ""
        check(gesture:find('ev.ges == "hold"', 1, true) and gesture:find("Theme.hold(self, ev.pos)", 1, true)
            and (paint .. paint2):find('.forget(self)', 1, true)
            and (src:find("board_y, self)", 1, true) or src:find("led.box_h, i, self)", 1, true)),
            w[1]:match("[^/]+$") .. ": a hold on its ornament opens the settings; it says where it drew one, and forgets it when drawn again")
    end
    check(slurp("plugins/zenos.koplugin/modules/settings/sections/library_settings.lua"):find('ShelfTheme.settingsItem()', 1, true),
        "Settings → Downloads → Appearance has Bookshelf theme")
    local png = io.open(REPO .. "/plugins/gzreader.koplugin/icons/shelf/plank-oak.png", "rb")
    local head = png and png:read(24) or ""
    if png then png:close() end
    check(head:sub(1, 4) == "\137PNG" and head:byte(20) == 480 % 256 and head:byte(24) == 32, "the oak plank's picture: 480 x 32 (24 rows of its top, 8 of its front)")
end

print("Reading stats in colour (the notebook page, the goals' bars; colour screens)")
do
    local BBm = require("ffi/blitbuffer")
    local Device = require("device")
    local was_screen, was_font = Device.screen, package.loaded["ui/font"]
    Device.screen = { scaleBySize = function(_s, v) return v end }
    package.loaded["ui/font"] = { getFace = function() return {} end }
    package.loaded["gzreader_sticky"] = nil
    local okS, Sticky = pcall(dofile, REPO .. "/plugins/gzreader.koplugin/gzreader_sticky.lua")
    check(okS and Sticky.rotate, "gzreader_sticky loads " .. tostring(not okS and Sticky or ""))
    if okS then
        -- a colour page turned keeps its colour (it was always made grey)
        local c = BBm.new(60, 40, BBm.TYPE_BBRGB32)
        c:fill(BBm.COLOR_WHITE)
        c:paintRectRGB32(10, 10, 40, 20, BBm.ColorRGB32(200, 30, 40, 0xFF))
        local t = Sticky.rotate(c, -0.8)
        local mid = t:getPixel(math.floor(t:getWidth() / 2), math.floor(t:getHeight() / 2)):getColorRGB32()
        local corner = t:getPixel(0, 0):getColorRGB32()
        check(t:getType() == BBm.TYPE_BBRGB32 and math.abs(mid.r - 200) <= 2 and math.abs(mid.g - 30) <= 2 and math.abs(mid.b - 40) <= 2
            and corner.r == 255 and corner.g == 255 and corner.b == 255,
            "a colour picture turned stays in colour (its middle red, outside white) " .. string.format("%d,%d,%d", mid.r, mid.g, mid.b))
        local g = BBm.new(60, 40, BBm.TYPE_BB8)
        g:fill(BBm.COLOR_WHITE)
        g:paintRect(10, 10, 40, 20, BBm.Color8(60))
        local tg = Sticky.rotate(g, -0.8)
        check(tg:getType() == BBm.TYPE_BB8 and math.abs(tg:getPixel(math.floor(tg:getWidth() / 2), math.floor(tg:getHeight() / 2)):getColor8().a - 60) <= 2,
            "a grey one as before")
        c:free(); t:free(); g:free(); tg:free()
    end
    Device.screen, package.loaded["ui/font"] = was_screen, was_font
    local W = REPO .. "/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/"
    local function read(p) local f = io.open(p, "rb"); local x = f and f:read("*a") or ""; if f then f:close() end; return x end
    local st, rg = read(W .. "stats_triplet.lua"), read(W .. "reading_goals.lua")
    check(st:find("col and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8", 1, true) and st:find("col and col.margin", 1, true)
        and st:find("col and col.line", 1, true) and st:find("col and col.tape", 1, true) and st:find("top, col and col.pen)", 1, true)
        and st:find("streak, th, col and col.pen", 1, true),
        "the stats notebook on a colour screen: blue lines, a red margin, red pen, yellow tape (greys elsewhere)")
    check(rg:find("local col = goal_color(pct >= 1)", 1, true) and rg:find("bb:paintRectRGB32(rx, ry, rw, rh, col)", 1, true),
        "reading goals' bars green on a colour screen (a deeper green when reached)")
end

print("Spines in their cover's colour, and the stats notebook's words in colour (colour screens)")
do
    package.path = REPO .. "/plugins/gzreader.koplugin/?.lua;" .. package.path
    package.loaded["gzreader_colour"], package.loaded["gzreader_spinecolour"] = nil, nil
    local Colour = require("gzreader_colour")
    -- covers as functions of x, y
    local function cover(fn) return function(x, y) return fn(x, y) end end
    check(Colour.fromCover(cover(function() return 128, 128, 128 end), 120, 180) == nil
        and Colour.fromCover(cover(function(x) return x < 60 and 20 or 240, x < 60 and 20 or 240, x < 60 and 20 or 240 end), 120, 180) == nil,
        "a cover in greys (or black and white): no colour, the spine stays grey")
    local red = Colour.fromCover(cover(function() return 170, 40, 35 end), 120, 180)
    check(red and red.r > 170 and red.g < 40 and red.b < 40, "a red cover: a red spine, a little stronger (" .. (red and string.format("%d,%d,%d", red.r, red.g, red.b) or "nil") .. ")")
    -- a white cover with a blue band across its middle third, a few red letters
    local blue = Colour.fromCover(cover(function(x, y)
        if y > 60 and y < 120 then return 30, 70, 160 end
        if y > 150 and x < 20 then return 200, 20, 20 end
        return 250, 248, 245
    end), 120, 180)
    check(blue and blue.b > 150 and blue.r < 60, "a white cover with a blue band: the band's blue (the white and a few red letters left out)")
    check(Colour.fromCover(cover(function(x, y) return (x + y) % 9 == 0 and 200 or 240, 30, 30 end), 120, 180) ~= nil
        and Colour.fromCover(cover(function(x, y) return (x * 7 + y * 3) % 50 == 0 and 220 or 245, 245, 245 end), 120, 180) == nil,
        "colour needs a good part of the cover: a speck of red on white isn't a red book")
    check(Colour.lightness({ r = 255, g = 255, b = 255 }) > 0.99 and Colour.lightness({ r = 30, g = 70, b = 160 }) < 0.35,
        "how light a colour is (white 1, a dark blue low)")

    -- remembered once per book file; a cover not read yet is asked again
    local Spines = require("gzreader_spinecolour")
    local saves = {}
    Spines.store = { readSetting = function(_s, k) return saves[k] end, saveSetting = function(_s, k, v) saves[k] = v end, flush = function() end }
    local asked = 0
    local okb2, BBm = pcall(require, "ffi/blitbuffer")
    local red_bb = okb2 and BBm.new(30, 40, BBm.TYPE_BBRGB32)
    if red_bb then red_bb:paintRectRGB32(0, 0, 30, 40, BBm.ColorRGB32(160, 30, 30, 0xFF)) end
    local fetched = false
    local function read_cover(path)
        asked = asked + 1
        if path == "/b/grey.epub" then return nil, false, true end
        return red_bb, true, fetched
    end
    check(Spines.of("/b/red.epub", read_cover) == nil and asked == 1 and next(saves) == nil,
        "a cover not read yet: no colour, nothing kept (asked again next time)")
    fetched = true
    local c = Spines.of("/b/red.epub", read_cover)
    local c2 = Spines.of("/b/red.epub", read_cover)
    local kept
    for k, v in pairs(saves) do if k:find("/b/red.epub", 1, true) then kept = v end end
    check(c and c.r > 150 and c.g < 40 and c2 == c and asked == 2 and kept and kept:match("^#%x%x%x%x%x%x$"),
        "read once: the cover's red, kept as " .. tostring(kept) .. "; the next shelf asks nothing")
    Spines.seen = {}
    local c3 = Spines.of("/b/red.epub", function() asked = asked + 1; return nil, false, true end)
    check(c3 and c3.r == c.r and asked == 2, "after a restart: read from what was kept, not from the cover")
    check(Spines.of("/b/grey.epub", read_cover) == nil and saves[next(saves) and (function() for k in pairs(saves) do if k:find("grey", 1, true) then return k end end end)()] == "",
        "a cover in greys: kept as grey (\"\"), not read again")
    local real_enabled = Colour.enabled
    Colour.enabled = function() return false end
    check(Spines.forBook({ path = "/b/red.epub" }) == nil, "a grey screen: no colour asked for")
    Colour.enabled = function() return true end
    local fb = Spines.forBook({ path = "/b/red.epub" })
    check(fb and fb.r == c.r and Spines.forBook({ path = "/b/red.epub", is_group = true }) == nil, "a colour screen: the book's colour (a series' group: none)")
    Colour.enabled = real_enabled
    Spines.install()
    check(rawget(_G, "__GZ_SPINE_COLOUR") == Spines.forBook, "installed as the hook ZenOS's shelf asks")

    -- the shelf asks the hook for books only (not magazines, cassettes or series)
    local Device = require("device")
    local was_screen = Device.screen
    Device.screen = { getWidth = function() return 600 end, getHeight = function() return 800 end, scaleBySize = function(_s, v) return v end }
    local names = { "ui/font", "ui/geometry", "ui/gesturerange", "ui/widget/container/inputcontainer",
        "ui/widget/textwidget", "ui/widget/container/widgetcontainer", "modules/filebrowser/patches/home/widgets/cover_common", "common/cover_utils" }
    local saved = {}
    for _i, m in ipairs(names) do saved[m] = package.loaded[m]; package.loaded[m] = { extend = function(_s, o) return o or {} end, new = function(_s, o) return o or {} end } end
    local oks, Sh = pcall(dofile, REPO .. "/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua")
    rawset(_G, "__GZ_SPINE_COLOUR", function(book) return { r = 10, g = 120, b = 90, path = book.path } end)
    check(oks and Sh.spineColour({ path = "/b/x.epub" }).g == 120 and Sh.spineColour({ path = "/m.pdf", gz_magazine = true }) == nil
        and Sh.spineColour({ path = "/a", gz_shape = {} }) == nil and Sh.spineColour({ group_label = "S", is_group = true }) == nil,
        "the shelf: a book's spine takes the hook's colour; magazines, cassettes and series groups don't ask")
    rawset(_G, "__GZ_SPINE_COLOUR", function() error("broken") end)
    check(oks and Sh.spineColour({ path = "/b/x.epub" }) == nil, "a hook that fails: a grey spine, no error")
    rawset(_G, "__GZ_SPINE_COLOUR", nil)
    check(oks and Sh.spineColour({ path = "/b/x.epub" }) == nil, "no hook (ZenOS without GZreader): grey spines")
    for m, v in pairs(saved) do package.loaded[m] = v end
    Device.screen = was_screen
    local src = (function() local f = io.open(REPO .. "/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua", "rb"); local x = f:read("*a"); f:close(); return x end)()
    check(src:find("col and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8", 1, true) and src:find("lying:paintRectRGB32(0, 0, h, w, Blitbuffer.ColorRGB32(col.r, col.g, col.b, 0xFF))", 1, true)
        and src:find("local key = cache_key(book, w, h, shade, col)", 1, true) and src:find("or draw_spine(book, w, h, shade, col)", 1, true),
        "a coloured spine: painted on a colour canvas in the cover's colour, kept apart from the grey one in the spines' cache")

    -- the notebook's words in colour: the text as a mask, blitted in the pen's colour
    if okb2 then
        local canvas = BBm.new(40, 20, BBm.TYPE_BBRGB32)
        canvas:fill(BBm.COLOR_WHITE)
        local tw = { getSize = function() return { w = 10, h = 10 } end, fgcolor = nil,
            paintTo = function(self, bb, x, y) bb:paintRect(x + 2, y + 2, 6, 6, self.fgcolor) end }
        local okp, perr = pcall(Colour.paintText, canvas, tw, 5, 5, BBm.ColorRGB32(29, 58, 138, 0xFF))
        if not okp then print("  paintText: " .. tostring(perr)) end
        local ink = canvas:getPixel(9, 9):getColorRGB32()
        local paper = canvas:getPixel(1, 1):getColorRGB32()
        check(math.abs(ink.r - 29) <= 3 and math.abs(ink.g - 58) <= 3 and math.abs(ink.b - 138) <= 3 and paper.r == 255 and paper.b == 255 and tw.fgcolor == nil,
            "text in colour: its letters in the pen's blue, the paper around them untouched " .. string.format("(%d,%d,%d)", ink.r, ink.g, ink.b))
        canvas:free()
        red_bb:free()
    end
    local W = REPO .. "/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/"
    local st = (function() local f = io.open(W .. "stats_triplet.lua", "rb"); local x = f:read("*a"); f:close(); return x end)()
    check(st:find("ink(canvas, value, cx + math.floor((cell_w - vs.w) / 2), top, col and col.pen)", 1, true)
        and select(2, st:gsub("ink%(canvas, label,", "")) == 2 and st:find('pen = "#b3261e"', 1, true) and st:find('label = "#c4574d"', 1, true),
        "the reading stats' numbers in red ink and their words in a lighter red (KOReader's text alone would be grey)")
end

print("The shelves' wood in colour (colour screens)")
do
    package.loaded["gzreader_shelftheme"] = nil
    local okt, Theme = pcall(require, "gzreader_shelftheme")
    local Colour = require("gzreader_colour")
    local real = Colour.enabled
    Colour.enabled = function() return false end
    check(okt and Theme.wood("oak") == nil, "a grey screen: no wood colours, the shelves stay grey " .. tostring(not okt and Theme or ""))
    Colour.enabled = function() return true end
    local oak, walnut, plain = okt and Theme.wood("oak"), okt and Theme.wood("walnut"), okt and Theme.wood("plain")
    check(oak and walnut and plain and Theme.wood("nonsense") == Theme.WOOD.plain, "a colour screen: each theme's wood (an unknown one: plain's)")
    if oak then
        local r1, g1, b1 = Theme.woodAt(oak, 0)
        local r2, g2, b2 = Theme.woodAt(oak, 255)
        local wr = Theme.woodAt(walnut, 200)
        local orr = Theme.woodAt(oak, 200)
        check(r1 == oak.dark[1] and g1 == oak.dark[2] and b1 == oak.dark[3] and r2 == oak.light[1] and g2 == oak.light[2] and b2 == oak.light[3]
            and r2 > g2 and g2 > b2 and wr < orr,
            "a grey as wood: black the grain's darkest, white its lightest, browns between (walnut darker than oak)")
    end
    Colour.enabled = real
    local function read(p) local f = io.open(REPO .. p, "rb"); local x = f and f:read("*a") or ""; if f then f:close() end; return x end
    local th, sh, shop, views = read("/plugins/gzreader.koplugin/gzreader_shelftheme.lua"), read("/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/shelf.lua"),
        read("/plugins/gzreader.koplugin/gzreader_bookshop.lua"), read("/plugins/gzreader.koplugin/gzreader_shopviews.lua")
    check(th:find('wood and "colour" or "grey"', 1, true) and th:find("Blitbuffer.new(w, top_h + front_h, Blitbuffer.TYPE_BBRGB32)", 1, true),
        "oak and walnut planks: their grain tinted in the wood's colours (cached apart from the grey ones)")
    check(sh:find("local colour = okt and Theme.wood and Theme.wood() or nil", 1, true) and sh:find("fill(x, fy, w, front_h, base)", 1, true),
        "the plain board on Home and in Downloads: painted wood on a colour screen")
    check(shop:find("wood(bb, x, y, w, h, 0.1)", 1, true) and shop:find("wood(bb, cx, cy, c.w, c.h, 0.86)", 1, true)
        and select(2, views:gsub("D%.wood%(", "")) >= 4 and shop:find("Theme.woodAt(colour, math.floor((1 - d) * 255 + 0.5))", 1, true),
        "the Catalog's bookcase, its compartments and its plain ledges: the same wood")
    local pv = read("/plugins/gzreader.koplugin/gzreader_shelfpreview.lua")
    check(select(2, pv:gsub("P%.canvasType%(%)%)", "")) == 3 and not pv:find("Blitbuffer.TYPE_BB8)", 1, true),
        "the Bookshelf theme screen: its previews and tiles on colour canvases on a colour screen (spines, wood and ornaments in colour)")
    check(pv:find("local col = M.spineColour and bb.paintRectRGB32 and M.spineColour(book) or nil", 1, true),
        "…its tiles' little books in their spines' colours too")
    check(select(2, shop:gsub("\n%s+cloth%(bb, ", "")) >= 4 and views:find("D.cloth(bb, sx, sy, sw, sh, shade,", 1, true)
        and shop:find("local list = shade >= 0.5 and Shop.CLOTH.dark or Shop.CLOTH.light", 1, true),
        "the Catalog's made-up books (bundles, spines, piles, the bay's): book cloth in colour, as dark or light as their greys")
end

print(string.format("\n%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
