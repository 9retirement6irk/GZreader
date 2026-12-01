-- A Kindle joined to a device hub has the hub's sticker packs: joined with a
-- code, the first check-in fetches them in the background; the Stickers
-- window shows them, and its "+ Packs" tab says they're the hub's (Check now).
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
    local names = {}
    for _i, c in ipairs(Stickers.packs()) do names[#names + 1] = c.name .. ":" .. Stickers.have(c) .. "/" .. #c.items end
    check(table.concat(names, ",") == "Whimsy:21/21,Neon dream:15/15,Planner:17/17" and tonumber(p.store.hub.stickers_rev),
        "the first check-in fetched the hub's packs in the background, every picture checked and kept (" .. table.concat(names, ",") .. ")")
    require("gzreader_drawscreen").show{ title = "Stickers", plugin = p, on_done = function() end, on_cancel = function() end }
end, after = 4 })
add({ fn = function(E) find("gz_drawscreen"):pickSticker() end, after = 4 })
add({ fn = function(E) find("gz_sticker_grid"):setTab("more") end, after = 3 })
add({ shot = "hub-packs", after = 0.5 })
add({ fn = function(E)
    local g = find("gz_sticker_grid")
    local with_buttons = 0
    for _i, r in ipairs(g.more_rows or {}) do if next(r.actions) then with_buttons = with_buttons + 1 end end
    check(g.tab == "more" and #g.more_rows == 3 and with_buttons == 0 and g.check_now ~= nil and g:moreHint():find("hub", 1, true) ~= nil,
        "+ Packs on a hub's Kindle: the hub's three packs, nothing to download or remove, Check now")
    local f = io.open(E.out .. "/hub-sticker-checks.txt", "w")
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
