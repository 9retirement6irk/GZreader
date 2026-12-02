-- Ornament packs from the Bookshelf theme screen (gzreader_ornamentpacks.lua), as the owner hit them on his
-- Scribe (2026-12-01): the row's tap opens the packs' window over the theme screen (not under it), the
-- list of packs is fetched at once, Done with nothing chosen closes it (it crashed GZreader), and a pack
-- downloaded stands on the shelves. The packs come from a web server on this computer:
--   (cd docs && python3 -m http.server 18431) &
--   GZ_EMU_MODEL=pw3 GZ_PACK_SITE=http://127.0.0.1:18431 GZ_EMU_TREE=<tree>/koreader run.sh ornament_packs.lua <out>
-- Checks go to <out>/ornament-packs-checks.txt.
local s = { start = 14 }
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UI() return require("ui/uimanager") end
local function top() local ws = UI()._window_stack; return ws[#ws].widget end
local function spot(label)
    for _i, p in ipairs(top().spots or {}) do if p.spot.label == label then return p.spot end end
end
s[#s + 1] = { fn = function()
    for i = #UI()._window_stack, 1, -1 do
        local w = UI()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UI():close(w) end
    end
    local Orn = require("gzreader_ornamentpacks")
    os.execute("rm -rf '" .. Orn.store:dir() .. "'")
    Orn.store:forget()
    require("gzreader_shelftheme").changed()
    require("gzreader_shelfpreview").show()
end, after = 12 }
s[#s + 1] = { fn = function(E)
    local row = spot("Ornament packs…")
    check(row ~= nil and row.value == "Download some", "the theme screen: Ornament packs…, Download some")
    if row then E.tap({ row.dimen.x + math.floor(row.dimen.w / 2), row.dimen.y + math.floor(row.dimen.h / 2) }) end
end, after = 14 }
s[#s + 1] = { shot = "ornament-packs-1-window" }
s[#s + 1] = { fn = function()
    local w = top()
    local under = UI()._window_stack[#UI()._window_stack - 1]
    check(w.title == "Ornament packs" and under and under.widget.name == "gzreader bookshelf theme",
        "the row's tap: the packs' window on top of the theme screen (" .. tostring(w.title) .. ")")
    local n = w.catalogue and #w.catalogue.packs or 0
    check(w.managing and n == 5 and #(w.pack_rows or {}) == 5, "…the packs to download listed at once: " .. n)
    -- Done with nothing chosen: closes, no crash
    w:pick(w:chosenIndex())
end, after = 6 }
s[#s + 1] = { fn = function(E)
    check(top().name == "gzreader bookshelf theme", "Done with nothing chosen: the window closes (GZreader carried on)")
    local row = spot("Ornament packs…")
    if row then E.tap({ row.dimen.x + math.floor(row.dimen.w / 2), row.dimen.y + math.floor(row.dimen.h / 2) }) end
end, after = 12 }
s[#s + 1] = { fn = function()
    local w = top()
    local plants
    for _i, p in ipairs(w.catalogue and w.catalogue.packs or {}) do if p.slug == "plants" then plants = p end end
    if plants then w:downloadPack(plants) end
end, after = 14 }
s[#s + 1] = { shot = "ornament-packs-2-downloaded" }
s[#s + 1] = { fn = function()
    local Orn = require("gzreader_ornamentpacks")
    check(Orn.count() == 3 and #require("gzreader_shelftheme").list() == 3, "Plants downloaded: three ornaments to stand on the shelves")
    top():pick(top():chosenIndex())
end, after = 8 }
s[#s + 1] = { fn = function(E)
    local row = spot("Ornament packs…")
    check(row ~= nil and row.value == "1 downloaded", "…and the theme screen says so: " .. tostring(row and row.value))
    local f = io.open(E.out .. "/ornament-packs-checks.txt", "w")
    f:write(table.concat(lines, "\n"), "\n")
    f:close()
end, after = 2 }
return s
