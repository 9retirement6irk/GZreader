--[[--
A person's Sleep and wallpaper settings, the same on all their Kindles through
their device hub: the "wallpaper" document of the check-in
(gzreader_hubsync.lua), which the hub's Customization → Sleep and wallpaper
page sets too (hub/gzhub/sleepwall.py).

    home  = { pic = "none" | "pack" | "file" | "immich" | "other",
              pack, id  (pic "pack": a wallpaper pack of the hub's, by its slug, and one of its pictures' id),
              name      (pic "file": a picture of this Kindle's own, in resources/wallpapers),
              opacity   (0-100), invert (dark mode inverts it with everything else) }
    sleep = { mode = "auto" | "cover" | "random_image" | "readingprogress" | … (gzsleepmode.lua),
              source = "folder" | "immich" | "hub", pack (source "hub": a wallpaper pack of the hub's) }

What a Kindle says is what it has (`actual`), with one turn: right after it
took the hub's document it says that document back, until something is
changed here by hand (store.hub.wallpaper = { doc, here }: the document taken
and a digest of what this Kindle had once it was taken). So a part this Kindle
can't follow (no Immich album, a picture only another Kindle has) never goes
back to the hub as a change, and a choice made here does.

A picture of a pack this Kindle hasn't downloaded is downloaded first, in the
background, then used. The pictures of the pack chosen for the sleep screen
are kept in gzsleepmode.hubDir() (only those), brought up to date when the
hub's wallpaper packs change. The hub's document is taken only on Home with
nothing over it, as the game board's is, so nothing is drawn again over a book.
]]

local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")

local W = {
    MAX_SLEEP = 120, -- pictures kept for the sleep screen (a wallpaper pack holds 40 on the hub)
}

local function Bg() return require("common/gz_immich_wallpaper") end
local function Walls() return require("gzreader_wallpapers") end
local function Mode() return require("gzsleepmode") end
local function Sync() return require("gzreader_hubsync") end

--- Whether the wallpaper can be read and set here (ZenOS's wallpaper module is there).
function W.available()
    local ok, B = pcall(require, "common/gz_immich_wallpaper")
    return ok and type(B) == "table" and B.setLook ~= nil and B.picture ~= nil
end

local function hubStore(plugin)
    local st = plugin and plugin.store and plugin.store.hub
    return type(st) == "table" and st or nil
end

local function idle()
    local ok, place = pcall(function() return require("gzreader_update").idlePlace() end)
    return ok and place ~= nil
end

local function digest(doc) return Sync().digest(doc) end

--- A picture of a downloaded wallpaper pack: pack, item, its file; or nil.
function W.installed(slug, id)
    local store = Walls().store
    for _i, pk in ipairs(store:installed().packs) do
        if pk.slug == slug then
            for _k, it in ipairs(pk.items) do
                if it.id == id and it.type ~= "builtin" then
                    local path = store:fileOf(it)
                    if lfs.attributes(path, "mode") == "file" then return pk, it, path end
                end
            end
        end
    end
end

-- which downloaded pack's picture `path` is: slug, id; or nil
local function packOf(path)
    local store = Walls().store
    for _i, pk in ipairs(store:installed().packs) do
        for _k, it in ipairs(pk.items) do
            if it.type ~= "builtin" and store:fileOf(it) == path then return pk.slug, it.id end
        end
    end
end

--- The sleep screen chosen here, as the document says it.
function W.sleepNow()
    local id = Mode().current(G_reader_settings)
    local mode, source = id, "folder"
    if id == "immich_auto" or id == "hub_auto" then
        mode, source = "auto", id:sub(1, -6)
    elseif id == "immich" or id == "hub" then
        mode, source = "random_image", id
    end
    local out = { mode = mode, source = source }
    local slug = G_reader_settings:readSetting("gzreader_sleep_hub_pack")
    if source == "hub" and type(slug) == "string" then out.pack = slug end
    return out
end

--- What this Kindle has now, as the document says it.
function W.actual(_plugin)
    local B = Bg()
    local home = {}
    local path = B.picture()
    if B.isOn() then
        home.pic = "immich"
    elseif not path then
        home.pic = "none"
    else
        local slug, id = packOf(path)
        if slug then
            home.pic, home.pack, home.id = "pack", slug, id
        else
            local dir = Walls().ownDir() .. "/"
            local name = path:sub(1, #dir) == dir and path:sub(#dir + 1) or nil
            if name and name ~= "" and not name:find("/", 1, true) then home.pic, home.name = "file", name else home.pic = "other" end
        end
    end
    home.opacity, home.invert = B.look()
    return { v = 1, home = home, sleep = W.sleepNow() }
end

--- What a check-in says: the hub's document as it was taken, while nothing was changed here since; else what's here.
function W.get(plugin)
    if not W.available() then return nil end
    local now = W.actual(plugin)
    local st = hubStore(plugin)
    local rec = st and st.wallpaper
    if type(rec) == "table" and type(rec.doc) == "table" and rec.here == digest(now) then return Sync().copy(rec.doc) end
    return now
end

-- picture `path` as the wallpaper (the one chosen here by hand stops being Immich's)
local function use(path)
    local B = Bg()
    if B.picture() == path and not B.isOn() then return true end
    local ok, good = pcall(function() return require("common/ui/background").validateImage(path) end)
    if not ok or not good then
        Log.info("wallpaper: the hub's picture couldn't be used here")
        return false
    end
    B.setPicture(path)
    return true
end

--- The sleep screen's id here (gzsleepmode.lua) for a document's `sleep`.
function W.sleepId(sleep)
    local mode = type(sleep.mode) == "string" and sleep.mode:match("^[a-z][a-z0-9_]*$") and sleep.mode or "auto"
    local source = (sleep.source == "immich" or sleep.source == "hub") and sleep.source or "folder"
    if source == "hub" and type(sleep.pack) ~= "string" then source = "folder" end
    if mode == "auto" and source ~= "folder" then return source .. "_auto" end
    if mode == "random_image" and source ~= "folder" then return source end
    return mode
end

--- The hub's document `doc` taken here. false: not now (not on Home): the next check-in brings it again.
function W.apply(plugin, doc)
    if not W.available() or not idle() then return false end
    local B = Bg()
    local home = type(doc.home) == "table" and doc.home or {}
    local sleep = type(doc.sleep) == "table" and doc.sleep or {}
    local waiting
    B.setLook(tonumber(home.opacity) or 100, home.invert ~= false)
    if home.pic == "none" then
        if B.picture() or B.isOn() then B.setPicture(nil) end
    elseif home.pic == "immich" then
        if not B.isOn() and B.toggle(plugin) == "no_album" then Log.info("wallpaper: the hub's says Immich; no album on this Kindle") end
    elseif home.pic == "pack" and type(home.pack) == "string" and type(home.id) == "string" then
        local path = select(3, W.installed(home.pack, home.id))
        if path then use(path) else waiting = { pack = home.pack, id = home.id } end
    elseif home.pic == "file" and type(home.name) == "string" and home.name ~= "" and not home.name:find("/", 1, true) then
        local path = Walls().ownDir() .. "/" .. home.name
        if lfs.attributes(path, "mode") == "file" then use(path) end
    end -- ("other": a picture chosen on another Kindle: this one keeps its own)
    local id = W.sleepId(sleep)
    Mode().use(G_reader_settings, id)
    if id == "hub" or id == "hub_auto" then
        G_reader_settings:saveSetting("gzreader_sleep_hub_pack", sleep.pack)
    else
        G_reader_settings:delSetting("gzreader_sleep_hub_pack")
    end
    local st = hubStore(plugin)
    if st then st.wallpaper = { doc = Sync().copy(doc), here = digest(W.actual(plugin)), waiting = waiting } end
    Log.info("wallpaper: the hub's taken:", tostring(home.pic), id, waiting and "(its pack downloaded first)" or "")
    if waiting then W.fetchPicture(plugin) end
    W.keepSleepPictures(plugin)
    return true
end

--- The pack holding the hub's picture this Kindle waits for, downloaded in the background (then used: W.tick).
function W.fetchPicture(plugin)
    local st = hubStore(plugin)
    local want = st and type(st.wallpaper) == "table" and st.wallpaper.waiting
    if type(want) ~= "table" or W.picture_busy then return end
    local Packs = require("gzreader_packs")
    if not Packs.fromHub(plugin) then return end
    W.picture_busy = true
    local store = Walls().store
    local fetch = store:hubFetcher(plugin)
    local token = st.token
    require("gzreader_async").run({ hub = true }, function()
        local list, err = store:fetchList(fetch)
        if not list then return false, err end
        for _i, pack in ipairs(list.packs) do
            if pack.slug == want.pack then return store:install(fetch, pack) end
        end
        return false, "gone"
    end, function(ok, err)
        W.picture_busy = nil
        store:forget()
        local now = hubStore(plugin)
        if not now or now.token ~= token then return end
        if ok ~= true then
            Log.info("wallpaper: the hub's picture not downloaded:", tostring(err))
            if err == "gone" and type(now.wallpaper) == "table" then now.wallpaper.waiting = nil end
            return
        end
        Log.info("wallpaper: the hub's picture's pack downloaded")
        W.tick(plugin)
    end, "hub wallpaper")
end

--- The sleep screen's pictures of the hub's pack, kept in gzsleepmode.hubDir() (in the background): that pack's, when
--- the sleep screen's pictures come from the hub; none otherwise. `force`: fetched again (the hub's packs changed).
function W.keepSleepPictures(plugin, force)
    local dir = Mode().hubDir()
    local slug = Mode().source(G_reader_settings) == "hub" and G_reader_settings:readSetting("gzreader_sleep_hub_pack") or nil
    local st = hubStore(plugin)
    if type(slug) ~= "string" then
        -- (not the hub's any more: its pictures go)
        if lfs.attributes(dir, "mode") == "directory" then
            for name in lfs.dir(dir) do
                if name ~= "." and name ~= ".." then os.remove(dir .. "/" .. name) end
            end
        end
        if st then st.sleep_pics = nil end
        return
    end
    if W.sleep_busy or not st or (not force and st.sleep_pics == slug) then return end
    local Packs = require("gzreader_packs")
    if not Packs.fromHub(plugin) then return end
    W.sleep_busy = true
    local store = Walls().store
    local fetch = store:hubFetcher(plugin)
    local token = st.token
    require("gzreader_async").run({ hub = true }, function()
        local list, err = store:fetchList(fetch)
        if not list then return false, err end
        local pack
        for _i, p in ipairs(list.packs) do
            if p.slug == slug then pack = p end
        end
        if not pack then return false, "gone" end
        if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
        local keep, count = {}, 0
        for _i, it in ipairs(pack.items) do
            if it.type ~= "builtin" and count < W.MAX_SLEEP then
                local ok, ferr = store:fetchOne(fetch, it.id, it.type, store.max_file, dir)
                if not ok then return false, ferr end
                keep[it.id .. "." .. it.type] = true
                count = count + 1
            end
        end
        for name in lfs.dir(dir) do
            if name ~= "." and name ~= ".." and not keep[name] then os.remove(dir .. "/" .. name) end
        end
        return true, count
    end, function(ok, count)
        W.sleep_busy = nil
        local now = hubStore(plugin)
        if not now or now.token ~= token then return end
        if ok ~= true then
            Log.info("wallpaper: the hub's sleep pictures not fetched:", tostring(count or "unreachable"))
            return
        end
        now.sleep_pics = slug
        plugin:saveSoon()
        Log.info("wallpaper: the hub's sleep pictures here:", tostring(count))
    end, "hub sleep pictures")
end

--- At each check-in (gzreader_hubsync.lua) and when a download is done: the hub's picture this Kindle waits for, used
--- once it's here and Home is idle (unless the wallpaper was changed here meanwhile: that stands); the sleep screen's
--- pictures kept (`force`: fetched again).
function W.tick(plugin, force)
    if not W.available() then return end
    local st = hubStore(plugin)
    local rec = st and st.wallpaper
    if type(rec) == "table" and type(rec.waiting) == "table" then
        if digest(W.actual(plugin)) ~= rec.here then
            rec.waiting = nil
        else
            local path = select(3, W.installed(rec.waiting.pack, rec.waiting.id))
            if path and idle() then
                if use(path) then Log.info("wallpaper: the hub's picture used, now that it's here") end
                rec.waiting = nil
                rec.here = digest(W.actual(plugin))
                plugin:saveSoon()
            elseif not path then
                W.fetchPicture(plugin)
            end
        end
    end
    W.keepSleepPictures(plugin, force)
end

return W
