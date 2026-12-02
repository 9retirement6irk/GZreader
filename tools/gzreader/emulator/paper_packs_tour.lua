-- The Paper window's "+ Packs" tab on a touch Kindle: no pack on the Kindle
-- yet, so it lists the packs to download (read here from docs/papers on disk,
-- not over Wi-Fi); two are downloaded, one of their pages chosen for the page.
--   GZ_PAPERS_DIR=<repo>/docs/papers GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh paper_packs_tour.lua <out>
-- Checks go to <out>/checks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local SITE = os.getenv("GZ_PAPERS_DIR")
add({ fn = function(E)
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local PP = require("gzreader_paperpacks")
    os.execute("rm -rf '" .. PP.store:dir() .. "'")
    PP.store:forget()
    PP.fetcher = function() return function(path, max)
        local fh = io.open(SITE .. "/" .. path, "rb"); if not fh then return 404, "", false end
        local d = fh:read("*a"); fh:close(); return 200, d, #d > max end end
    require("gzreader_net").run = function(fn) fn() end
    local p = require("apps/filemanager/filemanager").instance.gzreader
    require("gzreader_drawscreen").show{ title = "Packs", plugin = p, on_done = function() end, on_cancel = function() end }
end, after = 4 })
add({ fn = function(E) find("gz_drawscreen"):pickPaper() end, after = 4 })
add({ shot = "0-paper" })
add({ fn = function(E) find("gz_paperlist"):setGroup("Grids and dots") end, after = 3 })
add({ shot = "0b-grids-and-dots" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local names = {}
    for _i, t in ipairs(l.tabs) do
        if t.id == "paper" then
            for _j, g in ipairs(t.groups) do
                if g.label == "Grids and dots" then for _k, it in ipairs(g.items) do names[#names + 1] = it.label end end
            end
        end
    end
    check(table.concat(names, ",") == "Graph,Graph large,Dotted,Dotted top,Dotted bottom,Isometric grid,Isometric dots,Maths squares",
        "Paper's Grids and dots: with the isometric grid and dots and maths squares, no pack needed (" .. table.concat(names, ",") .. ")")
    l:setGroup(nil)
end, after = 2 })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local ids = {}
    for _i, t in ipairs(l.tabs) do ids[#ids + 1] = t.id end
    check(ids[#ids] == "packs", "the last tab is + Packs (" .. table.concat(ids, ",") .. ")")
    l:setTab("packs")
end, after = 4 })
add({ shot = "1-get-packs" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local names = {}
    for _i, r in ipairs(l.pack_rows or {}) do names[#names + 1] = r.pack.name .. (r.actions.download and ":download" or "") end
    check(l.managing and #names == 4, "no pack yet: the tab lists the packs to download (" .. table.concat(names, ",") .. ")")
    l.pack_rows[1].actions.download()
end, after = 5 })
add({ shot = "2-grids" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local on
    for _i, t in ipairs(l.tabs) do if t.id == l.tab then on = t end end
    check(not l.managing and l.tab == "packtab:music" and on and #on.groups == 1 and #on.groups[1].items == 6,
        "Music downloaded: its own tab is shown, its 6 pages on it")
    l:setTab("packs")
end, after = 3 })
add({ fn = function(E) find("gz_paperlist").pack_rows[3].actions.download() end, after = 5 })
add({ shot = "3-two-packs" })
add({ fn = function(E) find("gz_paperlist"):setTab("packs") end, after = 3 })
add({ shot = "4-manage" })
add({ fn = function(E)
    local l = find("gz_paperlist")
    check(l.pack_rows[1].actions.remove and not l.pack_rows[1].actions.download and l.pack_rows[2].actions.download, "Get packs: the ones here have Remove, the others Download")
    l:setTab("packtab:music")
end, after = 3 })
add({ fn = function(E)
    local l = find("gz_paperlist")
    local on
    for _i, t in ipairs(l.tabs) do if t.id == "packtab:music" then on = t end end
    local it = on.groups[1].items[3]
    for i, p in ipairs(l.papers) do if p.id == it.id then l:tapped(i) end end
end, after = 3 })
add({ shot = "5-chosen" })
add({ fn = function(E) local l = find("gz_paperlist"); l:pick(l:chosenIndex()) end, after = 5 })
add({ shot = "6-on-the-page" })
add({ fn = function(E)
    local d = find("gz_drawscreen")
    check(tostring(d.sketch:paper()):match("^pack:") ~= nil, "the page is on the pack's paper (" .. tostring(d.sketch:paper()) .. ")")
    d:pickPaper()
end, after = 4 })
add({ fn = function(E)
    local l = find("gz_paperlist")
    l:setTab("paper")
    local it
    for _i, t in ipairs(l.tabs) do
        if t.id == "paper" then for _j, g in ipairs(t.groups) do for _k, p in ipairs(g.items) do if p.id == "isometric-grid" then it = p end end end end
    end
    local at
    for i, p in ipairs(l.papers) do if p.id == it.id then at = i end end
    l:tapped(at or it)
end, after = 3 })
add({ fn = function(E) local l = find("gz_paperlist"); l:pick(l:chosenIndex()) end, after = 5 })
add({ shot = "7-isometric" })
add({ fn = function(E)
    local d = find("gz_drawscreen")
    check(d.sketch:paper() == "isometric-grid", "Isometric grid chosen from Paper's Grids and dots: the page is on it (" .. tostring(d.sketch:paper()) .. ")")
    local f = io.open(E.out .. "/checks.txt", "w"); f:write(table.concat(lines, "\n"), "\n"); f:close()
end, after = 1 })
return s
