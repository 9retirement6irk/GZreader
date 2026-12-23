--[[
Downloads of their own: files GZreader needs only sometimes, which aren't in
its packages so that updates are smaller (the owner, 2026-12-04). They come
from GZreader's site, beside the sticker, paper, ornament and wallpaper packs
and the dictionary (docs/<folder>: index.json and a zip, made by
tools/gzreader/make_site_assets.py; a test build reads the beta branch's copy,
as the packs do), checked against the list's size and SHA-256, and are kept
in <data>/data/gzreader-assets/<id>/, which updates don't touch.

- game-words: Word Tiles' word list and the game board's dictionary themes
  (0.6 MB). Downloaded the first time they're needed: Word Tiles, or the
  board's "The dictionary…" (Assets.ensure, with a window saying so).
- colour-emoji: OpenMoji's colour font (1.5 MB), only on a colour screen
  (frontend/gzcoloremoji.lua). Downloaded in the background once Wi-Fi is
  on; until then emoji are drawn in black, as on a grey screen.

A device updated from a version that had them inside downloads them like any
other (the update in use then is the old version's, which knows nothing of
this). A tree with the files still in the plugin (the repository, the
emulator) uses those.
]]

local Log = require("gzreader_log")
-- (loaded when first needed: the game board's tests read the word lists without KOReader's lfs)
local lfs = setmetatable({}, { __index = function(_t, k) return require("libs/libkoreader-lfs")[k] end })
local _ = require("gettext")
local T = require("ffi/util").template

local Assets = {
    SITE = "https://9retirement6irk.github.io/GZreader",
    TEST_SITE = "https://raw.githubusercontent.com/9retirement6irk/GZreader/beta/docs",
    LIST = "index.json",
    MAX_ZIP = 8 * 1024 * 1024,
}

Assets.ITEMS = {
    ["game-words"] = { folder = "games", file = "gzreader-game-words.zip", size_text = "0.6 MB",
        old = "plugins/gzreader.koplugin/data/games",
        names = { "words_en.txt", "dictionary_easy_en.txt", "dictionary_hard_en.txt", "NOTICE.md" },
        need = { "words_en.txt", "dictionary_easy_en.txt", "dictionary_hard_en.txt" },
        what = _("the games' word lists") },
    ["colour-emoji"] = { folder = "fonts", file = "gzreader-colour-emoji.zip", size_text = "1.5 MB",
        old = "plugins/gzreader.koplugin/fonts",
        names = { "OpenMoji-color-glyf_colr_0.ttf" },
        need = { "OpenMoji-color-glyf_colr_0.ttf" },
        what = _("colour emoji") },
}

local function isFile(p)
    local f = io.open(p, "rb")
    if not f then return false end
    local ok = f:read(0) ~= nil or f:seek("end") == 0 -- (a folder opens on some systems, but can't be read)
    f:close()
    return ok
end
local function isDir(p) return lfs.attributes(p, "mode") == "directory" end
local function rmTree(p)
    if isDir(p) then
        for e in lfs.dir(p) do
            if e ~= "." and e ~= ".." then rmTree(p .. "/" .. e) end
        end
        lfs.rmdir(p)
    else
        os.remove(p)
    end
end
local function mkdirs(p)
    local acc = p:sub(1, 1) == "/" and "" or nil
    for part in p:gmatch("[^/]+") do
        acc = acc and (acc .. "/" .. part) or part
        if not isDir(acc) then lfs.mkdir(acc) end
    end
end

--- (the plugin's folder: where a tree with the files still in it has them)
local function pluginDir()
    local src = debug.getinfo(1, "S").source or ""
    return (src:gsub("^@", ""):match("^(.*)/[^/]*$")) or "."
end

--- Where they're all kept (Assets.BASE: tests).
function Assets.base()
    if Assets.BASE then return Assets.BASE end
    local ok, DataStorage = pcall(require, "datastorage")
    return (ok and DataStorage:getDataDir() or ".") .. "/data/gzreader-assets"
end

function Assets.dir(id) return Assets.base() .. "/" .. id end

--- Whether `id` has been downloaded (each of its files there).
function Assets.here(id)
    local item = Assets.ITEMS[id]
    if not item then return false end
    for _i, name in ipairs(item.need) do
        if not isFile(Assets.dir(id) .. "/" .. name) then return false end
    end
    return true
end

--- The file `name` of `id`: the downloaded one, else the plugin's own (a
--- tree that still has it), else the downloaded one's path (not there yet).
function Assets.path(id, name)
    local mine = Assets.dir(id) .. "/" .. name
    if isFile(mine) then return mine end
    local item = Assets.ITEMS[id]
    local sub = item and item.old:match("^plugins/gzreader%.koplugin/(.+)$")
    local own = sub and (pluginDir() .. "/" .. sub .. "/" .. name)
    if own and isFile(own) then return own end
    return mine
end

--- Whether `id`'s files can be read now (downloaded, or in the plugin).
function Assets.usable(id)
    local item = Assets.ITEMS[id]
    if not item then return false end
    for _i, name in ipairs(item.need) do
        if not isFile(Assets.path(id, name)) then return false end
    end
    return true
end

--- The site's folder for this build (GZ_ASSET_SITE: tests and the emulator).
function Assets.site()
    local env = os.getenv("GZ_ASSET_SITE")
    if env and env ~= "" then return (env:gsub("/+$", "")) end
    local ok, version = pcall(function() return require("gzreader_update").currentVersion() end)
    if ok and type(version) == "string" and version:find("-beta.", 1, true) then return Assets.TEST_SITE end
    return Assets.SITE
end

--- The site's list for `id`, checked: { version, size, sha256, file } or nil.
function Assets.parseList(id, text)
    local item = Assets.ITEMS[id]
    local ok, j = pcall(require("gzreader_json").decode, type(text) == "string" and text or "")
    if not item or not ok or type(j) ~= "table" or type(j.version) ~= "string" or not j.version:match("^[%w._-]+$")
            or type(j.size) ~= "number" or j.size <= 0 or j.size > Assets.MAX_ZIP or j.file ~= item.file
            or type(j.sha256) ~= "string" or not j.sha256:match("^[0-9a-f]+$") or #j.sha256 ~= 64 then
        return nil
    end
    return { version = j.version, size = j.size, sha256 = j.sha256, file = j.file }
end

--- Whether the file at `path` is `info`'s: its size and SHA-256.
function Assets.matches(path, info)
    if lfs.attributes(path, "size") ~= info.size then return false, "incomplete" end
    local fh = io.open(path, "rb")
    if not fh then return false, "incomplete" end
    local data = fh:read("*a")
    fh:close()
    local ok, sum = pcall(function() local S = require("gzreader_spake"); return S.hex(S.sha256(data)) end)
    if not ok then return false, "no_hash" end
    if sum ~= info.sha256 then return false, "not_intact" end
    return true
end

--- Unpacks `id`'s own files from `zip` (nothing else) in place of the ones there. true, or nil, err.
function Assets.install(id, zip, version)
    local item = Assets.ITEMS[id]
    local allowed = {}
    for _i, name in ipairs(item.names) do allowed[name] = true end
    mkdirs(Assets.base())
    local new = Assets.base() .. "/." .. id .. ".new"
    rmTree(new)
    lfs.mkdir(new)
    local Archiver = require("ffi/archiver")
    local reader = Archiver.Reader:new()
    if not reader:open(zip) then rmTree(new); return nil, "not_a_zip" end
    for entry in reader:iterate() do
        if entry.mode == "file" and allowed[entry.path] then
            if not reader:extractToPath(entry.path, new .. "/" .. entry.path) then
                reader:close(); rmTree(new); return nil, "unpack"
            end
        end
    end
    reader:close()
    for _i, name in ipairs(item.need) do
        if not isFile(new .. "/" .. name) then rmTree(new); return nil, "not_complete" end
    end
    if version then
        local vf = io.open(new .. "/.version", "wb")
        if vf then vf:write(version, "\n"); vf:close() end
    end
    rmTree(Assets.dir(id))
    if not os.rename(new, Assets.dir(id)) then rmTree(new); return nil, "write" end
    Log.info("assets:", id, "installed", tostring(version or "?"))
    return true
end

--- Downloads and installs `id` from the site (blocking; with Wi-Fi up). true, or nil, err.
function Assets.download(id)
    local item = Assets.ITEMS[id]
    if not item then return nil, "unknown" end
    local Update = require("gzreader_update")
    local site = Assets.site() .. "/" .. item.folder
    local code, body, err = Update.get(site .. "/" .. Assets.LIST, nil, "application/json")
    if type(code) ~= "number" then Log.info("assets:", id, "list not reached:", tostring(err)); return nil, "unreachable" end
    if code ~= 200 then return nil, "http_" .. code end
    local info = Assets.parseList(id, body)
    if not info then return nil, "bad_info" end
    mkdirs(Assets.base())
    local free = Update.freeSpace(Assets.base())
    if free and free < info.size * 4 then return nil, "no_room" end
    local zip = Assets.base() .. "/." .. id .. ".zip"
    os.remove(zip)
    local got, _, ferr = Update.get(site .. "/" .. info.file, zip)
    if type(got) ~= "number" then os.remove(zip); return nil, "unreachable", ferr end
    if got ~= 200 then os.remove(zip); return nil, "http_" .. got end
    local ok, why = Assets.matches(zip, info)
    if not ok then os.remove(zip); Log.info("assets:", id, "not taken:", tostring(why)); return nil, why end
    local done, ierr = Assets.install(id, zip, info.version)
    os.remove(zip)
    return done, ierr
end

--- What went wrong, for the screen.
function Assets.why(id, err)
    local what = Assets.ITEMS[id] and Assets.ITEMS[id].what or id
    if err == "unreachable" then return T(_("Couldn't reach GZreader's website for %1. Check the Wi-Fi and try again."), what) end
    if err == "no_room" then return T(_("There isn't room on this device for %1."), what) end
    if err == "not_intact" or err == "incomplete" then return T(_("%1 didn't download completely. Try again."), what) end
    return T(_("%1 couldn't be downloaded (%2). Try again later."), what, tostring(err))
end

--- `after()` once `id` can be used: at once when it's here, else after
--- downloading it, with a window saying so (Wi-Fi turned on for it). When
--- it can't be had, says why and `after` isn't called.
function Assets.ensure(id, after)
    if Assets.usable(id) then return after() end
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local item = Assets.ITEMS[id]
    local okn, Net = pcall(require, "gzreader_net")
    if okn and Net.noWifi and Net.noWifi() then
        UIManager:show(InfoMessage:new{ text = T(_("This needs %1, a download from GZreader's website, and this device has no Wi-Fi."), item.what) })
        return
    end
    local function go()
        local msg = require("gzreader_noticebar").message(InfoMessage, { text = T(_("Downloading %1 (%2)…"), item.what, item.size_text), held = true })
        UIManager:show(msg)
        UIManager:forceRePaint()
        UIManager:nextTick(function()
            local ok, err = Assets.download(id)
            UIManager:close(msg)
            if ok then after() else UIManager:show(InfoMessage:new{ text = Assets.why(id, err) }) end
        end)
    end
    require("ui/network/manager"):runWhenOnline(go)
end

--- Whether this device's screen shows colour.
function Assets.colourScreen()
    local ok, Device = pcall(require, "device")
    if not ok or type(Device) ~= "table" or type(Device.hasColorScreen) ~= "function" then return false end
    return Device:hasColorScreen() == true
end

--- On a colour screen without the colour emoji yet: downloaded in the
--- background while Wi-Fi is on (main.lua: at the start and when Wi-Fi
--- connects). Emoji are drawn in colour once it's here.
function Assets.colourEmojiSoon()
    if Assets.busy or not Assets.colourScreen() or Assets.usable("colour-emoji") then return false end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok or not NetworkMgr:isConnected() then return false end
    Assets.busy = true
    require("gzreader_async").run(nil, function() return Assets.download("colour-emoji") end, function(done, err)
        Assets.busy = false
        if not done then return Log.info("assets: colour emoji not downloaded:", tostring(err)) end
        local okc, E = pcall(require, "gzcoloremoji")
        if okc and E.reset then E.reset() end
        pcall(function() require("ui/uimanager"):setDirty("all", "ui") end)
    end, "colour emoji", { aside = true, timeout = 600 })
    return true
end

return Assets
