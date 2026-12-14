--[[--
Downloaded music had a stand-in book each: <GZreader folder>/Music/<album>.epub,
a small EPUB per downloaded album or playlist, so Downloads showed a Music
folder (on the bookshelf: the CD player) whose "books" played when opened.

They aren't made any more: the CD player on the shelf opens the music player
itself (gzreader_shelforder.lua's Order.open), whose Collection page has what's
downloaded. What this module does now:

- keeps the CD player's place on the shelf: an empty Music folder in the books'
  folder while there's music on the Kindle (Downloads shows GZreader's Music
  folder as the CD player; choosing it opens the player), none when there isn't;
- takes away the stand-ins it made before (the files it recorded in
  plugin.store.music_stubs, and their lines in the reading history), so no dead
  "books" are left behind.

The music itself is in GZreader/music (gzreader_music.lua), untouched.
]]

local lfs = require("libs/libkoreader-lfs")
local Log = require("gzreader_log")

local Folder = {
    ENTRY = "Music",
}

function Folder.entryDir(plugin) return plugin:libraryDir() .. "/" .. Folder.ENTRY end

local function stubs(plugin)
    return type(plugin.store.music_stubs) == "table" and plugin.store.music_stubs or {}
end

--- The music folder a stand-in's path stood for, or nil. A stand-in is known by
--- its name in a folder called Music: the one in the books' folder, or one by
--- another spelling of the path (/mnt/base-us for /mnt/us).
function Folder.folderForPath(plugin, path)
    if type(path) ~= "string" then return nil end
    local dir, name = path:match("^(.*)/([^/]+%.epub)$")
    if not dir then return nil end
    if dir ~= Folder.entryDir(plugin) and dir:match("[^/]+$") ~= Folder.ENTRY then return nil end
    return stubs(plugin)[name]
end

--- The stand-ins' lines taken out of the reading history (Home's Recently read). → how many.
function Folder.guardHistory(plugin)
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok or not ReadHistory then return 0 end
    local gone = 0
    for i = #(ReadHistory.hist or {}), 1, -1 do
        local e = ReadHistory.hist[i]
        if type(e) == "table" and Folder.folderForPath(plugin, e.file) then
            pcall(ReadHistory.removeItem, ReadHistory, e, i, true)
            gone = gone + 1
        end
    end
    if gone > 0 then
        pcall(ReadHistory._flush, ReadHistory)
        Log.info("music stand-ins taken out of the reading history:", gone)
    end
    return gone
end

--- The CD player's place: the Music folder there while there's music on the Kindle (`has`),
--- gone when there isn't (only when it's empty: rmdir). → true when it's there.
function Folder.place(plugin, has)
    local edir = Folder.entryDir(plugin)
    local there = lfs.attributes(edir, "mode") == "directory"
    if has and not there then
        lfs.mkdir(edir)
    elseif not has and there then
        pcall(lfs.rmdir, edir)
    end
    return lfs.attributes(edir, "mode") == "directory"
end

--- After a start, a download, a delete: the stand-ins made before taken away (their files, their
--- cover records; only files this module recorded), and the CD player's place kept. → how many
--- stand-ins went.
function Folder.sync(plugin)
    local gone = Folder.clear(plugin)
    Folder.place(plugin, require("gzreader_shelforder").hasMusic(plugin))
    return gone
end

function Folder.clear(plugin)
    local list = stubs(plugin)
    if next(list) == nil then return 0 end
    local edir = Folder.entryDir(plugin)
    local gone = 0
    for name in pairs(list) do
        local path = edir .. "/" .. name
        if lfs.attributes(path, "mode") == "file" then
            os.remove(path)
            pcall(function()
                local BIM = require("bookinfomanager")
                if BIM.deleteBookInfo then BIM:deleteBookInfo(path) end
            end)
        end
        pcall(function() require("ffi/util").purgeDir(path:gsub("%.epub$", ".sdr")) end)
        gone = gone + 1
    end
    plugin.store.music_stubs = nil
    plugin:save()
    Log.info("music stand-ins removed:", gone, "(the shelf's CD player opens the music player now)")
    return gone
end

function Folder.start(plugin)
    -- once a run: KOReader starts the plugin again every time a book closes
    if Folder.synced then return end
    Folder.synced = true
    pcall(Folder.guardHistory, plugin) -- (while it still knows which files were its own)
    pcall(Folder.sync, plugin)
end

return Folder
