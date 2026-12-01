-- The drawing screen's Stickers tool, on a touch Kindle: the picker, a window
-- over the drawing. No pack ships with GZreader: the window opens on "+ Packs"
-- (the packs GZreader's site has: docs/stickers, served here), all three are
-- downloaded, two stickers put down on ruled paper, Undo; a pack removed; then
-- Kid Pix (the Memos fork's, from demo/mock_memos.py --stickers on 18090).
--   python3 -I demo/mock_memos.py 18090 --stickers &
--   (cd docs/stickers && python3 -m http.server 18190 --bind 127.0.0.1) &
--   GZ_STICKER_SITE=http://127.0.0.1:18190 GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh sticker_tour.lua <out>
-- Checks go to <out>/sticker-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function screen() return find("gz_drawscreen") end
local W, H
local function button(id)
    local d = screen()
    for _i, b in ipairs(d and d.buttons or {}) do
        if b.tool.id == id then return { b.rect.x + math.floor(b.rect.w / 2), b.rect.y + math.floor(b.rect.h / 2) } end
    end
end

add({ fn = function(E)
    W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local p = require("apps/filemanager/filemanager").instance.gzreader
    p.store.memos = { server = os.getenv("GZ_STICKER_SERVER") or "http://127.0.0.1:18090", token = "memos-test-token", prefix = "/api/v1", user = "Will" }
    G_reader_settings:delSetting("gzreader_drawing_sticker")
    G_reader_settings:delSetting("gzreader_drawing_sticker_category")
    G_reader_settings:delSetting("gzreader_kidpix") -- (not known yet whether this Memos has Kid Pix: asked when the window opens)
    os.execute("rm -rf '" .. require("gzreader_stickers").dir() .. "' '" .. require("gzreader_stickers").packDir() .. "'")
    require("gzreader_drawscreen").show{ title = "Stickers", plugin = p, on_done = function() end, on_cancel = function() end }
end, after = 4 })
add({ fn = function(E) screen():setPaper("ruled-medium") end, after = 3 })
add({ fn = function(E)
    check(button("sticker") ~= nil, "the tools down the side have Stickers")
    E.tap(button("sticker"))
end, after = 6 })
add({ shot = "0-packs", after = 0.5 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    local names = {}
    for _i, r in ipairs(g and g.more_rows or {}) do names[#names + 1] = r.pack.name .. (r.actions.download and ":download" or "") end
    check(g and g.win and g.tab == "more" and table.concat(names, ",") == "Whimsy:download,Neon dream:download,Planner:download",
        "no pack on the Kindle yet: the picker opens on + Packs, the three packs to download (" .. table.concat(names, ",") .. ")")
    g.more_rows[1].actions.download()
end, after = 8 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    check(g and g.tab == "gz-whimsy" and #g.cells == 21, "Whimsy downloaded: the window goes to its tab, 21 stickers")
    g:setTab("more")
end, after = 3 })
add({ fn = function(E) find("gz_sticker_grid").more_rows[2].actions.download() end, after = 8 })
add({ fn = function(E) find("gz_sticker_grid"):setTab("more") end, after = 3 })
add({ shot = "0-packs-some", after = 0.5 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    check(g.more_rows[1].actions.remove ~= nil and g.more_rows[1].actions.download == nil and g.more_rows[3].actions.download ~= nil,
        "+ Packs again: the ones on the Kindle have Remove, the other Download")
    g.more_rows[3].actions.download()
end, after = 8 })
add({ fn = function(E) find("gz_sticker_grid"):setTab("gz-whimsy") end, after = 3 })
add({ shot = "1-picker", after = 0.5 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    local ids = {}
    for _i, t in ipairs(g and g.tabs or {}) do ids[#ids + 1] = t.id end
    check(g and g.tab == "gz-whimsy" and #g.cells == 21 and table.concat(ids, ",") == "gz-whimsy,gz-neon-dream,gz-planner,kidpix,more",
        "all three downloaded: tabs Whimsy, Neon dream, Planner, Kid Pix (Memos said it has it), + Packs (" .. table.concat(ids, ",") .. ")")
    local blank = 0
    for _i, c in ipairs(g and g.cells or {}) do if not g:thumb(c.item, g.cell - 2 * require("device").screen:scaleBySize(8)) then blank = blank + 1 end end
    check(blank == 0, "…every sticker drawn by the Kindle's SVG reader (" .. blank .. " not)")
    -- the window in colour (a Colorsoft): each pack
    local Blitbuffer = require("ffi/blitbuffer")
    local Colour = require("gzreader_colour")
    local real = Colour.enabled
    Colour.enabled = function() return true end
    for _k, id in ipairs({ "gz-whimsy", "gz-neon-dream", "gz-planner" }) do
        g:setTab(id)
        local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BBRGB32)
        bb:fill(Blitbuffer.COLOR_WHITE)
        g:paintTo(bb, 0, 0)
        bb:writePNG(E.out .. "/colour-" .. id .. ".png")
        bb:free()
    end
    Colour.enabled = real
    g:setTab("gz-whimsy")
end, after = 2 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    E.tap({ g.cells[2].w.dimen.x + 20, g.cells[2].w.dimen.y + 20 })
end, after = 3 })
add({ fn = function(E)
    local d = screen()
    check(not find("gz_sticker_grid") and d.tool == "sticker" and d.sticker and d.sticker.name == "Sun",
        "a sticker tapped: the window closes, the Stickers tool in hand with it (Sun)")
    E.tap({ math.floor(W * 0.4), math.floor(H * 0.35) })
end, after = 3 })
add({ fn = function(E) E.tap({ math.floor(W * 0.6), math.floor(H * 0.55) }) end, after = 3 })
add({ shot = "2-stamped", after = 0.5 })
add({ fn = function(E)
    local d = screen()
    local pics = d.sketch:movablePictures()
    check(#pics == 2 and pics[1].width == 72 * require("gzreader_stickers").SIZE, "two taps: two stickers on the page, at their usual size")
    -- the clear ground: the paper's lines go on under the sticker, not a box
    local el = pics[1]
    local x0, y0 = d.sketch:toCanvas(el.x, el.y)
    local px = d.canvas_bb:getPixel(math.floor(x0) + 2, math.floor(y0) + 2)
    local v = px.a or (px.getColor8 and px:getColor8().a)
    check(v and v > 200, "…around the sticker the page shows, not a dark box (corner pixel " .. tostring(v) .. ")")
    -- a drag: the sticker as big as the box dragged out
    E.swipe(math.floor(W * 0.25), math.floor(H * 0.62), math.floor(W * 0.75), math.floor(H * 0.9), 0.8)
end, after = 4 })
add({ fn = function(E)
    local d = screen()
    local pics = d.sketch:movablePictures()
    local big = pics[#pics]
    check(#pics == 3 and big.width > 72 * require("gzreader_stickers").SIZE * 1.5 and d.sketch.shape_preview == nil,
        "a drag: a third sticker, as big as the box dragged out (" .. tostring(big and math.floor(big.width)) .. " units wide)")
    check(d.flyout == nil and button("ss3") == nil and button("sticker-pick") == nil, "no panel of sizes any more")
end, after = 1 })
add({ shot = "4-large", after = 0.5 })
add({ fn = function(E)
    E.tap(button("undo"))
end, after = 3 })
add({ fn = function(E)
    check(#screen().sketch:movablePictures() == 2, "Undo takes the last sticker off")
    -- Kid Pix: its tab (the list and the first category fetched from Memos)
    screen():pickSticker()
end, after = 3 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    check(g and g.tab == "gz-whimsy", "the picker again: on the pack last used")
    g:setTab("more")
end, after = 3 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    g.more_rows[3].actions.remove()
    local ids = {}
    for _i, t in ipairs(g.tabs) do ids[#ids + 1] = t.id end
    check(g.tab == "more" and table.concat(ids, ",") == "gz-whimsy,gz-neon-dream,kidpix,more" and g.more_rows[3].actions.download ~= nil,
        "Planner removed: its tab gone, Download offered again (" .. table.concat(ids, ",") .. ")")
    g:setTab("kidpix")
end, after = 6 })
add({ shot = "5-kidpix", after = 0.5 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    check(g and g.tab == "kidpix" and g.cat and g.cat.slug == "animals" and #g.cells == 3, "Kid Pix: the first category, its 3 stickers fetched")
    E.tap({ g.cells[2].w.dimen.x + 20, g.cells[2].w.dimen.y + 20 })
end, after = 3 })
add({ fn = function(E)
    local d = screen()
    check(not find("gz_sticker_grid") and d.sticker and d.sticker.name == "Baby Zebra", "…a Kid Pix sticker picked (Baby Zebra)")
    local f = io.open(E.out .. "/sticker-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
