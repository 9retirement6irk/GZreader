-- A Kindle joined to a device hub downloads the sticker packs it wants from
-- the hub: joined with a code, the first check-in downloads nothing; the
-- Stickers window opens on "+ Packs" with the hub's packs, one is downloaded.
--   (cd hub && HUB_DATA=/tmp/hubdata HUB_HOST=127.0.0.1 HUB_PORT=18377 python3 -m gzhub) &
--   set the hub up and take a code from its page (Add a device), then:
--   GZ_HUB_SERVER=http://127.0.0.1:18377 GZ_HUB_CODE=<code> GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh hub_stickers_tour.lua <out>
-- Checks go to <out>/hub-sticker-checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local p

add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    p = require("apps/filemanager/filemanager").instance.gzreader
    local Stickers = require("gzreader_stickers")
    os.execute("rm -rf '" .. Stickers.packDir() .. "'")
    local ok, why = require("gzreader_hub").connect(p, os.getenv("GZ_HUB_SERVER"), os.getenv("GZ_HUB_CODE"))
    check(ok and Stickers.fromHub(p), "joined the hub with its code (" .. tostring(why) .. ")")
    require("gzreader_hub").checkin(p, { force = true })
end, after = 25 })
add({ fn = function(E)
    local Stickers = require("gzreader_stickers")
    check(#Stickers.packs() == 0 and tonumber(p.store.hub.stickers_rev), "the first check-in noted the hub's packs' version and downloaded none")
    require("gzreader_drawscreen").show{ title = "Stickers", plugin = p, on_done = function() end, on_cancel = function() end }
end, after = 4 })
add({ fn = function(E) find("gz_drawscreen"):pickSticker() end, after = 8 })
add({ shot = "hub-packs", after = 0.5 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    local names = {}
    for _i, r in ipairs(g and g.more_rows or {}) do names[#names + 1] = r.pack.name .. (r.actions.download and ":download" or "") end
    check(g and g.tab == "more" and table.concat(names, ",") == "Whimsy:download,Neon dream:download,Planner:download" and g:moreHint():find("hub", 1, true) ~= nil,
        "the Stickers window opens on + Packs: the hub's three packs, each with Download (" .. table.concat(names, ",") .. ")")
    g.more_rows[2].actions.download()
end, after = 10 })
add({ shot = "hub-pack-downloaded", after = 0.5 })
add({ fn = function(E)
    local Stickers = require("gzreader_stickers")
    local g = find("gz_sticker_grid")
    local c = Stickers.packs()[1]
    check(g.tab == "gz-neon-dream" and #g.cells == 15 and #Stickers.packs() == 1 and Stickers.have(c) == 15,
        "Neon dream downloaded from the hub with the Kindle's own crypto checks: its tab, 15 stickers; the other packs not downloaded")
    local f = io.open(E.out .. "/hub-sticker-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
