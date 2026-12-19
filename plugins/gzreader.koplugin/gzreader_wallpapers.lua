--[[--
The wallpaper behind Home and the tabs, chosen from pictures: Settings →
Sleep and wallpaper → Home background → Choose a wallpaper. (ZenOS draws it: its
`library_background` setting, common/ui/background.lua. This is the window to
choose one in, and the packs.)

The window is the Paper window (gzreader_drawpages.lua's PaperList), with two
tabs:

- Yours: None, and the pictures in <data>/resources/wallpapers (JPEG or PNG:
  put there over USB, or sent from the setup page in a browser).
- + Packs: wallpaper packs, which aren't part of GZreader (surfaces: a desk's
  wood, leather and felt; linen, kraft paper, cork…; all drawn by
  tools/gzreader/make_wallpapers.py). Each is downloaded here and kept on the
  Kindle (gzreader_packs.lua: <data>/wallpapers/), from GZreader's site, or
  from the device hub this Kindle is joined to.

A wallpaper chosen is used at once; the picture from Immich (if that was on)
is turned off, as when one is chosen by hand in ZenOS's own menu.
]]

local Packs = require("gzreader_packs")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {
    MANAGE = "\0manage",
    store = Packs.new{ kind = "wallpapers", types = { jpg = true, png = true }, max_file = 2 * 1024 * 1024, max_side = 4096 },
}

local function Bg() return require("common/gz_immich_wallpaper") end

--- Whether the wallpaper can be set from here (ZenOS's wallpaper module is there).
function M.available()
    local ok, B = pcall(require, "common/gz_immich_wallpaper")
    return ok and type(B) == "table" and B.setPicture ~= nil
end

--- Where your own wallpapers are (ZenOS's folder for them).
function M.ownDir()
    if M.OWN_DIR then return M.OWN_DIR end -- (tests)
    local DataStorage = require("datastorage")
    return (DataStorage.getFullDataDir and DataStorage:getFullDataDir() or DataStorage:getDataDir()) .. "/resources/wallpapers"
end

--- Your own wallpapers: { id = "file:<name>", label, path }, by name.
function M.own()
    local dir = M.ownDir()
    if lfs.attributes(dir, "mode") ~= "directory" then return {} end
    local out = {}
    for name in lfs.dir(dir) do
        local lower = name:lower()
        if name:sub(1, 1) ~= "." and (lower:match("%.png$") or lower:match("%.jpe?g$")) and lfs.attributes(dir .. "/" .. name, "mode") == "file" then
            out[#out + 1] = { id = "file:" .. name, label = (name:gsub("%.%w+$", "")), path = dir .. "/" .. name }
        end
    end
    table.sort(out, function(a, b) return a.label:lower() < b.label:lower() end)
    return out
end

--- The downloaded packs' wallpapers, a group a pack: { { label, slug, items = { { id = "wp:<id>", label, path, tile } } } }.
function M.groups()
    local out = {}
    for _i, pk in ipairs(M.store:installed().packs) do
        local g = { label = pk.name, slug = pk.slug, items = {} }
        for _k, it in ipairs(pk.items) do
            local path = M.store:fileOf(it)
            if lfs.attributes(path, "mode") == "file" then
                local tile = M.store:tileOf(it)
                g.items[#g.items + 1] = { id = "wp:" .. it.id, label = it.name ~= "" and it.name or pk.name, path = path,
                    tile = tile and lfs.attributes(tile, "mode") == "file" and tile or nil }
            end
        end
        if #g.items > 0 then out[#out + 1] = g end
    end
    return out
end

local function blank(bb, x, y, w, h)
    -- (None: an empty frame with a line across it)
    local Blitbuffer = require("ffi/blitbuffer")
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    for i = 0, math.min(w, h) - 1, 1 do bb:paintRect(x + math.floor(i * w / math.min(w, h)), y + h - 1 - math.floor(i * h / math.min(w, h)), 2, 2, Blitbuffer.COLOR_GRAY) end
end

M.NONE = { id = "none", label = _("None"), paint = blank }

--- What the window shows: every wallpaper (None first), and its tabs.
function M.all()
    local papers = { M.NONE }
    local own = M.own()
    for _i, p in ipairs(own) do papers[#papers + 1] = p end
    local groups = M.groups()
    for _i, g in ipairs(groups) do
        for _k, p in ipairs(g.items) do papers[#papers + 1] = p end
    end
    local yours = { { label = _("No wallpaper"), items = { M.NONE } } }
    if #own > 0 then yours[#yours + 1] = { label = _("Your pictures"), items = own } end
    local tabs = {
        { id = "yours", label = _("Yours"), tint = { 0xFD, 0xF0, 0xD9 }, edge = { 0xE8, 0x9A, 0x1C }, groups = yours },
        { id = "packs", label = _("+ Packs"), packs = true, tint = { 0xEC, 0xE6, 0xFB }, edge = { 0x7A, 0x4B, 0xD6 }, groups = groups },
    }
    return papers, tabs
end

--- The wallpaper in use: one of M.all()'s ids ("none" when there's none, or it's another picture: Immich's, one chosen elsewhere).
function M.current()
    local path = Bg().picture()
    if not path then return "none" end
    for _i, p in ipairs((M.all())) do if p.path == path then return p.id end end
    return nil
end

--- Wallpaper `item` (one of M.all()'s) used from now on. Returns true, or false and why.
function M.use(item)
    if not item or item.id == "none" then
        Bg().setPicture(nil)
        require("gzreader_log").info("wallpaper: none")
        return true
    end
    local ok, why = pcall(function()
        local good, reason = require("common/ui/background").validateImage(item.path)
        if not good then error(reason or "unsupported", 0) end
    end)
    if not ok then return false, why end
    Bg().setPicture(item.path)
    require("gzreader_log").info("wallpaper:", item.id:sub(1, 3) == "wp:" and "one of a pack's" or "one of your own")
    return true
end

--- Why fetching failed, in words.
function M.why(err)
    if err == "unreachable" then return _("Couldn't reach GZreader's wallpaper packs. Check the Wi-Fi and try again.") end
    if err == "hub_unreachable" then return _("Couldn't reach your hub for the wallpaper packs. Check the Wi-Fi and try again.") end
    if err == "not_the_file" or err == "not_a_picture" then return _("A wallpaper didn't arrive as it should have, so the pack wasn't kept. Try again.") end
    return _("Couldn't fetch the wallpaper packs.") .. " (" .. tostring(err) .. ")"
end

--- How this Kindle fetches wallpaper packs: from its hub when it's joined to one (the hub's Wallpapers page), else from GZreader's site.
function M.fetcher(plugin) return M.store:fetcher(plugin) end
function M.fromHub(plugin) return Packs.fromHub(plugin) end

--- The downloaded packs brought up to date with the hub's, in the background (a check-in said they changed).
--- A wallpaper in use that the hub took away: no wallpaper (ZenOS turns a missing picture off itself, and says so).
--- Then the hub's sleep pictures and a picture of the hub's waited for (gzreader_wallsync.lua), as the packs are now.
function M.syncHub(plugin, on_done)
    return M.store:syncHub(plugin, function(ok, err)
        if ok then pcall(function() require("gzreader_wallsync").tick(plugin, true) end) end
        if on_done then on_done(ok, err) end
    end)
end

--- The window: Settings → Sleep and wallpaper → Home background → Choose a wallpaper. on_done(): after one was chosen.
function M.show(plugin, on_done)
    local Pages = require("gzreader_drawpages")
    local papers, tabs = M.all()
    local now = M.current()
    local list
    list = Pages.PaperList:new{
        title = _("Wallpaper"),
        papers = papers, tabs = tabs, current = now, plugin = plugin, window = true,
        what = {
            hint = function(id)
                local name
                for _i, p in ipairs((M.all())) do if p.id == id then name = p.label end end
                return name and T(_("Behind Home and the tabs · %1"), name) or _("Behind Home and the tabs")
            end,
            packs = { store = M.store, fetcher = M.fetcher, why = M.why, manage = M.MANAGE, fromHub = M.fromHub,
                note = _("Packs of wallpapers to download and keep on this Kindle."),
                hub_note = _("Your hub's packs of wallpapers, to download and keep on this Kindle. The ones you download are kept as the hub has them."),
                count = function(n) return T(_("%1 wallpapers"), n) end,
                looking = _("Looking for wallpaper packs…"), none = _("No wallpaper packs to download yet."), reason = "wallpapers" },
            reload = function() return M.all() end,
            has = function(id) for _i, p in ipairs((M.all())) do if p.id == id then return true end end return false end,
        },
        on_pick = function(_id, item)
            -- (Done with nothing chosen, over a wallpaper that isn't one of these, such as Immich's: it stays)
            if list.current == nil then return end
            local ok, why = M.use(item)
            if not ok then
                require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
                    text = _("That picture couldn't be used as the wallpaper.") .. " (" .. tostring(why) .. ")", timeout = 4 })
            end
            if on_done then on_done() end
        end,
    }
    require("ui/uimanager"):show(list, "ui")
    return list
end

--- Settings → Sleep and wallpaper → Home background (ZenOS's Interface → Wallpaper): its first row.
function M.menuItem(plugin_of)
    return {
        text = _("Choose a wallpaper"),
        help_text = _("Pictures to put behind Home and the tabs: your own (from the setup page in a browser, or the resources/wallpapers folder) and wallpaper packs to download."),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            M.show(plugin_of and plugin_of() or nil, function()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end)
        end,
    }
end

return M
