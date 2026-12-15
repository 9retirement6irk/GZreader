-- The Stickers window with a pack that has sub-packs: the sub-pack's name is a
-- button that drops the list of them, one sub-pack shown at a time (as Kid
-- Pix's categories). The Whimsy pack is downloaded from GZreader's site
-- (docs/stickers, served here) and given sub-packs as a hub would.
--   (cd docs/stickers && python3 -m http.server 18190 --bind 127.0.0.1) &
--   GZ_STICKER_SITE=http://127.0.0.1:18190 GZ_EMU_MODEL=pw3 GZ_EMU_TREE=<tree>/koreader run.sh sticker_subpacks_tour.lua <out>
-- Checks go to <out>/sticker-subpacks.txt.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local lines = {}
local function check(ok, what) lines[#lines + 1] = (ok and "ok   " or "FAIL ") .. what end
local function UIM() return require("ui/uimanager") end
local function find(name) for _i, w in ipairs(UIM()._window_stack) do if w.widget.name == name then return w.widget end end end
local function grid()
    for _i, w in ipairs(UIM()._window_stack) do if w.widget.chooseSubPack and w.widget.cells then return w.widget end end
end
local err

add({ fn = function()
    for _i, w in ipairs(UIM()._window_stack) do
        if w.widget.name == "setup guide" or w.widget.name == "QR code screen" then UIM():close(w.widget) end
    end
    local Stickers = require("gzreader_stickers")
    G_reader_settings:delSetting("gzreader_drawing_sticker_category")
    G_reader_settings:delSetting("gzreader_drawing_sticker_subpacks")
    os.execute("rm -rf '" .. Stickers.dir() .. "' '" .. Stickers.packDir() .. "'")
    Stickers._installed, Stickers._packs = nil, nil
    local fetch = Stickers.siteFetcher()
    local list, lerr = Stickers.fetchPacks(fetch)
    local pack
    for _i, p in ipairs(list and list.packs or list or {}) do if p.slug == "whimsy" then pack = p end end
    if not pack then err = "no Whimsy pack from the site: " .. tostring(lerr); return end
    local ok, ierr = Stickers.install(fetch, pack)
    if not ok then err = "install: " .. tostring(ierr); return end
    -- (sub-packs, as the hub's Stickers page would make them: the first two loose, then three groups, one inside another)
    Stickers._installed = nil
    local inst = Stickers.installed()
    local p = inst.packs[1]
    p.groups = { "Nature", "Nature › Sky", "Party" }
    for i, it in ipairs(p.items) do
        if i <= 2 then it.group = nil
        else it.group = (i % 3 == 0 and "Nature") or (i % 3 == 1 and "Nature › Sky") or "Party" end
    end
    Stickers.setInstalled(inst)
    Stickers._installed, Stickers._packs = nil, nil
    local plugin = require("apps/filemanager/filemanager").instance.gzreader
    require("gzreader_drawscreen").show{ title = "Stickers", plugin = plugin, on_done = function() end, on_cancel = function() end }
end, after = 5 })
add({ fn = function()
    if err then return check(false, err) end
    find("gz_drawscreen"):pickSticker()
end, after = 4 })
add({ shot = "subpacks-1-first" })
add({ fn = function()
    local g = grid()
    if not g then return check(false, "the stickers window is open") end
    local names = {}
    for i, p in ipairs(g.parts or {}) do names[i] = p.name .. ":" .. #p.items end
    check(g.part and g.part.name == "Other" and #g.cells == 2 and g.group_button ~= nil,
        "a pack with sub-packs opens on its first (the stickers in none: Other), only its stickers drawn; " .. table.concat(names, " "))
    g:chooseSubPack()
end, after = 2 })
add({ shot = "subpacks-2-list" })
add({ fn = function()
    local g = grid()
    if not (g and g.drop) then return check(false, "the list dropped down") end
    local rows = g.drop.buttons
    check(#rows == 4 and rows[1][1].text:find("^Other  %(2%)") ~= nil and rows[3][1].text:find("^Nature › Sky  %(") ~= nil,
        "the list: Other, Nature, Nature › Sky, Party, each with how many (" .. tostring(rows[3] and rows[3][1].text) .. ")")
    rows[3][1].callback()
end, after = 3 })
add({ shot = "subpacks-3-picked" })
add({ fn = function(E)
    local g = grid()
    check(g and g.part and g.part.name == "Nature › Sky" and #g.cells == #g.part.items and #g.cells > 2
        and require("gzreader_stickergrid").openSubPack("gz-whimsy") == "Nature › Sky",
        "picking one shows its stickers, and it's kept for next time")
    if g then g:onClose() end
    local f = io.open(E.out .. "/sticker-subpacks.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
    for _i, l in ipairs(lines) do print("[emu] " .. l) end
end, after = 1 })
return s
