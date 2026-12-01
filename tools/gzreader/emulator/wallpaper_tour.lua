-- Settings → Sleep and wallpaper → Home background → Choose a wallpaper, on a touch Kindle: the
-- window (the Paper window, with wallpapers), no pack on the Kindle yet, so
-- + Packs lists the packs to download (read here from docs/wallpapers on disk,
-- not over Wi-Fi); Desk is downloaded, Light oak chosen, and Home shown over it.
--   GZ_WALLPAPERS_DIR=<repo>/docs/wallpapers GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh wallpaper_tour.lua <out>
-- Checks go to <out>/checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local SITE = os.getenv("GZ_WALLPAPERS_DIR")
add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local Wall = require("gzreader_wallpapers")
    os.execute("rm -rf '" .. Wall.store:dir() .. "'")
    Wall.store:forget()
    Wall.fetcher = function() return function(path, max)
        local fh = io.open(SITE .. "/" .. path, "rb"); if not fh then return 404, "", false end
        local d = fh:read("*a"); fh:close(); return 200, d, #d > max end end
    require("gzreader_net").run = function(fn) fn() end
end, after = 2 })
add({ shot = "0-home-before" })
add({ fn = function(E)
    local p = require("apps/filemanager/filemanager").instance.gzreader
    require("gzreader_wallpapers").show(p)
end, after = 4 })
add({ shot = "1-window" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    check(l ~= nil and #l.tabs == 2 and l.tab == "yours" and l.papers[1].id == "none", "the window: Yours (None) and + Packs")
    l:setTab("packs")
end, after = 4 })
add({ shot = "2-get-packs" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local names = {}
    for _i, r in ipairs(l.pack_rows or {}) do names[#names + 1] = r.pack.name end
    check(l.managing and table.concat(names, ",") == "Desk,Paper and cloth", "+ Packs lists the packs to download (" .. table.concat(names, ",") .. ")")
    l.pack_rows[1].actions.download()
end, after = 6 })
add({ shot = "3-desk" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local g = l.tabs[#l.tabs].groups[1]
    check(g and g.label == "Desk" and #g.items == 5, "Desk downloaded: its five wallpapers shown")
    for i, p in ipairs(l.papers) do if p.id == g.items[1].id then l:tapped(i) end end
end, after = 3 })
add({ shot = "4-chosen" })
add({ fn = function(E) local l = find("gz_paperlist"); l:pick(l:chosenIndex()) end, after = 6 })
add({ shot = "5-home-oak" })
add({ fn = function(E)
    local Wall = require("gzreader_wallpapers")
    check(tostring(Wall.current()):match("^wp:") ~= nil, "Light oak is the wallpaper (" .. tostring(Wall.current()) .. ")")
    local f = io.open(E.out .. "/checks.txt", "w"); f:write(table.concat(lines, "\n"), "\n"); f:close()
end, after = 1 })
return s
