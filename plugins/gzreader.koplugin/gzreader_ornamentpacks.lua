--[[--
The bookshelves' ornaments as packs to download (the owner, 2026-12-01: not in
GZreader's package, opt in, in categories, managed by a hub as the stickers
are). gzreader_shelftheme.lua stands what's downloaded here on the shelves,
with your own ornaments (koreader/settings/gzreader/ornaments).

GZreader's own packs (tools/gzreader/make_ornament_packs.py) are on its site
(docs/ornaments): Plants, Clocks and lights, Vases and jugs, Curios (Figures,
Seaside) and Seasonal. A Kindle joined to a device hub gets the hub's instead
(its Wallpapers → Ornaments page), kept as the hub has them from each check-in.

An ornament is a PNG in greys with transparency (its bottom edge stands on the
plank); its `tile` is its colour picture, for colour screens. `tall` is its
height of the books' room on the shelf, `season` when it stands (unless ticked
by hand), and `key` the name GZreader knew it by before, so what was ticked or
unticked in Settings stays so.

Settings → Downloads → Appearance → Bookshelf theme → Ornament packs: the Paper
window (gzreader_drawpages.lua's PaperList) on its + Packs tab, to download,
update or remove them.
]]

local Packs = require("gzreader_packs")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {
    MANAGE = "\0manage",
    store = Packs.new{ kind = "ornaments", types = { png = true }, max_file = 512 * 1024, max_side = 1024 },
}

--- The downloaded ornaments, for the shelves: { { path, colour, name, label, tall, season, when, photo, pack } },
--- pack by pack, in the packs' order (a pack's sub-packs as the hub sorted them).
function M.entries()
    local out = {}
    for _i, pk in ipairs(M.store:installed().packs) do
        for _k, it in ipairs(pk.items) do
            local path = M.store:fileOf(it)
            if lfs.attributes(path, "mode") == "file" then
                local colour = M.store:tileOf(it)
                out[#out + 1] = { path = path, colour = colour and lfs.attributes(colour, "mode") == "file" and colour or nil,
                    name = it.key or ("pack-" .. it.id .. ".png"), label = it.name ~= "" and it.name or pk.name,
                    tall = it.tall, season = it.season, when = it.when, photo = true, pack = pk.slug }
            end
        end
    end
    return out
end

--- How many are downloaded.
function M.count() return #M.entries() end

--- The downloaded packs, a group a pack (for the window): { { label, slug, items = { { id = "orn:<id>", label, path, tile } } } }.
function M.groups()
    local out = {}
    for _i, pk in ipairs(M.store:installed().packs) do
        local g = { label = pk.name, slug = pk.slug, items = {} }
        for _k, it in ipairs(pk.items) do
            local path = M.store:fileOf(it)
            if lfs.attributes(path, "mode") == "file" then
                local tile = M.store:tileOf(it)
                tile = tile and lfs.attributes(tile, "mode") == "file" and tile or nil
                g.items[#g.items + 1] = { id = "orn:" .. it.id, label = it.name ~= "" and it.name or pk.name, path = path,
                    -- (drawn with its transparency on the white note: the colour picture on a colour screen)
                    paint = function(bb, x, y, w, h, colour) M.paint(bb, x, y, w, h, colour and tile or path) end }
            end
        end
        if #g.items > 0 then out[#out + 1] = g end
    end
    return out
end

--- Ornament picture `file` drawn into (x, y, w, h) of `bb`, whole, centred, its clear parts showing what's under them.
function M.paint(bb, x, y, w, h, file)
    local ImageWidget = require("ui/widget/imagewidget")
    local ok, pic = pcall(ImageWidget.new, ImageWidget, { file = file, width = w, height = h, scale_factor = 0, alpha = true })
    if not ok or not pic then return end
    pcall(function()
        local size = pic:getSize()
        pic:paintTo(bb, x + math.floor((w - size.w) / 2), y + math.floor((h - size.h) / 2))
    end)
    pcall(pic.free, pic)
end

--- What the window shows: the downloaded ornaments, on the + Packs tab.
function M.all()
    local papers, groups = {}, M.groups()
    for _i, g in ipairs(groups) do
        for _k, p in ipairs(g.items) do papers[#papers + 1] = p end
    end
    return papers, { { id = "packs", label = _("+ Packs"), packs = true, tint = { 0xEC, 0xE6, 0xFB }, edge = { 0x7A, 0x4B, 0xD6 }, groups = groups } }
end

--- Why fetching failed, in words.
function M.why(err)
    if err == "unreachable" then return _("Couldn't reach GZreader's ornament packs. Check the Wi-Fi and try again.") end
    if err == "hub_unreachable" then return _("Couldn't reach your hub for the ornament packs. Check the Wi-Fi and try again.") end
    -- (a hub from before ornament packs, or the site before they're published)
    if err == "http_404" then return _("There are no ornament packs there yet. If this Kindle is joined to a device hub, update the hub, then try again.") end
    return _("Couldn't fetch the ornament packs.") .. " (" .. tostring(err) .. ")"
end

--- How this Kindle fetches ornament packs: from its hub when it's joined to one, else from GZreader's site.
function M.fetcher(plugin) return M.store:fetcher(plugin) end
function M.fromHub(plugin) return Packs.fromHub(plugin) end

--- The shelves drawn again with what's here now.
local function changed()
    local ok, Theme = pcall(require, "gzreader_shelftheme")
    if ok and Theme.changed then pcall(Theme.changed) end
end

--- The downloaded packs brought up to date with the hub's, in the background (a check-in said they changed).
function M.syncHub(plugin, on_done)
    return M.store:syncHub(plugin, function(...)
        changed()
        if on_done then on_done(...) end
    end)
end

--- The window: the packs to download, update or remove. on_done() after it closes.
function M.show(plugin, on_done)
    local Pages = require("gzreader_drawpages")
    local papers, tabs = M.all()
    local list = Pages.PaperList:new{
        title = _("Ornament packs"),
        -- (over the Bookshelf theme screen, which is modal: a window that isn't would open under it)
        modal = true,
        papers = papers, tabs = tabs, current = nil, plugin = plugin, window = true,
        what = {
            hint = function() return _("Ornaments for the bookshelves") end,
            packs = { store = M.store, fetcher = M.fetcher, why = M.why, manage = M.MANAGE, fromHub = M.fromHub,
                note = _("Ornaments for the bookshelves, to download and keep on this Kindle. Which of them stand: Which ornaments."),
                hub_note = _("Your hub's ornament packs, to download and keep on this Kindle. The ones you download are kept as the hub has them."),
                count = function(n) return T(_("%1 ornaments"), n) end,
                looking = _("Looking for ornament packs…"), none = _("No ornament packs to download yet."), reason = "ornaments" },
            reload = function() changed(); return M.all() end,
            has = function(id) for _i, p in ipairs((M.all())) do if p.id == id then return true end end return false end,
        },
        -- (Done or Back: the shelves drawn again with what's here now)
        on_pick = function() changed(); if on_done then on_done() end end,
        on_back = function() changed(); if on_done then on_done() end end,
    }
    require("ui/uimanager"):show(list, "ui")
    -- (it opens on + Packs with nothing downloaded: the list of packs is fetched now, not only when a tab is changed)
    if list.managing then list:openPacks() end
    return list
end

return M
