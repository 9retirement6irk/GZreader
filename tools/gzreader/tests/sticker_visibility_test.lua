-- Real grid, row layout, cells and tap ranges. Stand in for a screen and count
-- image decodes and live buffers as the scroller moves the list past its crop.
local root = assert(arg[1])
package.path = root .. "/frontend/?.lua;" .. root .. "/plugins/gzreader.koplugin/?.lua;" .. package.path
local loaded = package.loaded
local function noop() end
local function value(v) return function() return v end end
local Widget = require("ui/widget/widget")
local tile = Widget:extend{ getSize = value({ w = 10, h = 10 }) }
local renders, live, paints = 0, 0, 0
function tile:paintTo()
    if self.image then
        assert(self.alpha and self.image_disposable == false and not self.image.freed)
        paints = paints + 1
    end
end
loaded.device = { screen = { getWidth = value(1400), getHeight = value(1800), scaleBySize = function(_, n) return n end },
    hasKeys = value(false) }
loaded.gettext = function(s) return s end
loaded["ui/bidi"] = { mirroredUILayout = value(false) }
loaded["ui/font"] = { getFace = noop }
loaded["ui/size"] = { border = {}, radius = {}, padding = {} }
loaded["ui/uimanager"] = { setDirty = noop }
loaded["ui/gesturerange"] = Widget
loaded.optmath = {}
for _, name in ipairs({ "button", "textwidget", "imagewidget", "infomessage" }) do loaded["ui/widget/" .. name] = tile end
for _, name in ipairs({ "ffi/blitbuffer", "ffi/util", "depgraph", "ui/event", "util", "logger", "gzreader_log", "gzreader_colour" }) do loaded[name] = {} end
local Container = require("ui/widget/container/widgetcontainer")
loaded["ui/widget/container/framecontainer"] = Container
loaded["ui/widget/container/scrollablecontainer"] = Container:extend{ initState = noop }
loaded.gzreader_drawpages = { TAB_H = 20, popupRect = value({ x = 50, y = 100, w = 1230, h = 1500 }) }
loaded.gzreader_sticky = { hand = noop }
loaded.gzreader_stickers = { sections = value({}), render = function(item)
    renders = renders + 1
    if item.bad then return nil end
    live = live + 1
    return { free = function(self)
        assert(not self.freed, "double free")
        self.freed = true
        live = live - 1
    end }
end }

local Grid = require("gzreader_stickergrid")
local items = {}
for i = 1, 600 do items[i] = { name = "Star", file = i .. ".svg" } end
local cat = { pack = true, slug = "stars", items = items }
local g = Grid:new{ all_tabs = { { id = "stars", cat = cat } } }
local function paint(offset)
    local sc = g.scroller
    sc.dimen.y, sc.dimen.h = 120, 4 * g.cell
    paints = 0
    sc[1]:paintTo({}, 30, sc.dimen.y - offset)
end
assert(#g.cells == 600 and g.cols == 6 and g.scroller[1]:getSize().h == 100 * g.cell)
assert(renders == 0, "layout decoded pictures")
paint(0)
assert(renders == 24 and paints == 24 and live == 24)
paint(0)
assert(renders == 24 and paints == 24 and live == 24)
paint(1)
assert(renders == 30 and paints == 30 and live == 30, "both partial rows")
paint(g.cell)
assert(renders == 30 and paints == 24 and live == 24)
assert(g.cells[1].w.ges_events.TapSticker[1].range().y == 120 - g.cell)
assert(g.cells[7].w.dimen.y == 120)
local picked
function g:pick(item) picked = item end
assert(g.cells[7].w:onTapSticker() and picked == items[7])
paint(96 * g.cell)
assert(paints == 24 and live == 24 and renders == 54)
paint(0)
assert(paints == 24 and live == 24 and renders == 78, "scroll back")
cat.items = { items[1], { file = "bad.png", name = "Moon", bad = true }, items[1] }
g:rebuild()
assert(live == 0, "changing packs released the old thumbnails")
paint(0)
paint(0)
assert(renders == 80 and paints == 2 and live == 1, "shared image and failed render both cached")
assert(g.cells[2].w[1][1].text == "Moon")
g.cells[1].w:free()
assert(live == 1, "other cell still uses the same picture")
g:onCloseWidget()
g:free()
assert(live == 0)
print("sticker visibility passed (600 stickers, 24 initial renders, 6 for the next row)")
