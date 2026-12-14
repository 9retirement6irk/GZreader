--[[--
GZreader's own folders in the home folder: Audiobooks and Music. In lists
and tiles they're always first, whatever the sort; on the bookshelf they
stand to the right of the books (gzreader_shelfview.lua).
]]

local _ = require("gettext")

local Order = {
    SPECIAL = {
        -- (height: drawn to the same scale, the CD player is lower than the
        -- walkman; 1.21.1 drew both as tall, the CD player much bigger)
        Audiobooks = { icon = "walkman", ratio = 130 / 160, height = 1, label = _("Audiobooks") },
        Music = { icon = "cdplayer", ratio = 170 / 104, height = 104 / 160, label = _("Music") }, -- (lying flat on the shelf)
    },
    SPECIAL_ORDER = { "Audiobooks", "Music" },
}

local lfs = require("libs/libkoreader-lfs")

local function homeDir()
    local h = G_reader_settings:readSetting("home_dir")
    return h and (h:gsub("/+$", "")) or nil
end

function Order.homeDir() return homeDir() end

--- "Audiobooks" / "Music" for GZreader's own folders (in the home folder), else nil.
function Order.specialOf(entry)
    if type(entry) ~= "table" or entry.is_file or type(entry.path) ~= "string" then return nil end
    local dir, name = entry.path:gsub("/+$", ""):match("^(.*)/([^/]+)$")
    if not (name and Order.SPECIAL[name]) then return nil end
    local home = homeDir()
    if home and dir ~= home then return nil end
    return name
end

--- Is there music on this Kindle? (A folder in GZreader's music folder.)
function Order.hasMusic(plugin)
    local ok, found = pcall(function()
        local root = require("gzreader_music").root(plugin)
        if lfs.attributes(root, "mode") ~= "directory" then return false end
        for name in lfs.dir(root) do
            if name:sub(1, 1) ~= "." and lfs.attributes(root .. "/" .. name, "mode") == "directory" then return true end
        end
        return false
    end)
    return ok and found == true
end

--- The walkman or the CD player chosen (a tap, Press, its letter; in any view): its player, not a
--- folder of stand-in books. Music: the music player (what plays, or the Collection). Audiobooks:
--- the audiobook player (the one playing, or the last listened to on its Shelf page; the Catalog's
--- Audiobooks page when none is downloaded). → false when the folder should open after all (only
--- narrated books not listened to yet: their cassettes are in it).
function Order.open(plugin, name)
    require("gzreader_log").info("shelf: the", name == "Music" and "CD player" or "walkman", "opens its player")
    if name == "Music" then
        require("gzreader_cdscreen").show(plugin)
    elseif require("gzreader_audiobook").openShelf(plugin) == false then
        return false -- (nothing for the player yet: the folder, as before)
    end
    return true
end

--- Move them to the top of a file list (after "..").
function Order.specialsFirst(items)
    local found = {}
    for i = #items, 1, -1 do
        local name = Order.specialOf(items[i])
        if name then found[name] = table.remove(items, i) end
    end
    local at = 1
    while items[at] and items[at].is_go_up do at = at + 1 end
    for _i, name in ipairs(Order.SPECIAL_ORDER) do
        if found[name] then table.insert(items, at, found[name]); at = at + 1 end
    end
end

return Order
