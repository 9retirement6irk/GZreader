-- Scents in the House tab (gzreader_scents.lua, gzreader_scentview.lua), with
-- demo/mock_homeassistant.py on 127.0.0.1:18095: the hallway's Scents plate,
-- then the Scents window's pages (Home and its second page, Wear, Shelf, a
-- bottle's card, Stock, a scent's card), and a tap that sends something (+ on a pod).
--   python3 -I demo/mock_homeassistant.py 18095 &      (a fresh one each run: it keeps its state)
--   GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader ./run.sh scents_tour.lua <out>
local s = { start = 12 }
local function add(t) s[#s + 1] = t end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function House() return require("gzreader_house") end
local function Win() return require("gzreader_scentview").instance end
local function zones(E, label)
    local w = Win()
    E.say(label, w and ("page " .. tostring(w.page) .. (w.open and (" open " .. w.open.kind) or "") .. " zones " .. #w.zones) or "NO WINDOW")
end
add({ fn = function()
    local UIManager = require("ui/uimanager")
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIManager:close(w.widget) end
    end
end, after = 4 })
add({ fn = function(E)
    local ok, err = require("gzreader_homeassistant").connect(plugin(), "127.0.0.1:18095", "ha-test-token")
    E.say("connect ->", tostring(ok), tostring(err))
    House().setTabShown(true)
    require("common/gz_view").set("bookshelf")
end, after = 8 })
add({ fn = function() House().show(plugin()) end, after = 14 })
add({ shot = "scents-1-hallway" })
add({ fn = function(E)
    local t = House().instance
    local row
    for _i, r in ipairs(t.menu.item_table) do if r.gz_scents then row = r end end
    E.say("scents row:", row and tostring(row.mandatory) or "NONE")
    require("gzreader_scentview").show(t)
end, after = 12 })
add({ shot = "scents-2-home" })
add({ fn = function(E) zones(E, "home:"); Win():turn(1) end, after = 6 })
add({ shot = "scents-2b-home-page-2" })
add({ fn = function(E) Win():go("wear") end, after = 8 })
add({ shot = "scents-2c-wear" })
add({ fn = function(E) zones(E, "wear:"); Win():go("shelf") end, after = 10 })
add({ shot = "scents-3-shelf" })
add({ fn = function(E)
    zones(E, "shelf:")
    local w = Win()
    w.open = { kind = "bottle", uid = "p1" }
    w:redraw()
end, after = 6 })
add({ shot = "scents-4-bottle" })
add({ fn = function(E) zones(E, "bottle:"); Win():go("stock") end, after = 6 })
add({ shot = "scents-6-stock" })
add({ fn = function(E)
    zones(E, "stock:")
    local w = Win()
    w.open = { kind = "stock", uid = "q1", list = "pura" }
    w:redraw()
end, after = 6 })
add({ shot = "scents-7-pod" })
add({ fn = function(E)
    local w = Win()
    local s2 = w:stockOpen()
    w:act("count", { s = s2, n = s2.count + 1 })
end, after = 8 })
add({ shot = "scents-8-pod-plus" })
add({ fn = function(E)
    local h = io.popen("curl -s http://127.0.0.1:18095/__state")
    local st = h:read("*a"); h:close()
    E.say("after +:", st:match('"uid": "q1"[^}]*') or st:match('Apple Cider[^}]*') or "?")
    zones(E, "pod:")
end, after = 2 })
return s
