--[[--
Grimmory covers for the Grimmory tab, kept fast on a Kindle 3.

Grimmory has no small cover size: its thumbnail is 250 x 350 (audiobooks
250 x 250), 10–20 KB. So:
- each thumbnail is downloaded once and kept in koreader/cache/gzreader-covers
  (<id>.jpg, <id>-a.jpg for audiobook covers, <author id>-p.jpg for an author's
  photo; a <id>.none marker when
  Grimmory has none, so it isn't asked again);
- only the covers of the page on screen are fetched, in the background
  process, one page at a time;
- each is decoded and shrunk once per size, and the result kept in memory
  for the session (a few dozen small images). Never one on the page being
  drawn: beginPage() marks where a page starts (1.12.2 could free a cover
  still on screen when several were drawn in the same second, and the
  next screen refresh then read freed memory).
Plex audiobooks (ids "plex-<key>", gzreader_plexaudio.lua) are kept here too,
from Plex's own scaled copy of the picture noted for them (notePlex), never
asked of Grimmory.
]]

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local Log = require("gzreader_log")

local Covers = {
    MEMORY = 60,           -- shrunk covers kept in memory
    memory = {},           -- key -> { bb, used }
    tick = 0,              -- (each use counts one up: the least recently used is the lowest)
    page_start = 0,        -- the tick at which the page being drawn began
    pending = nil,         -- the request waiting for the running fetch
    running = false,
    plex_thumbs = {},      -- Plex audiobook id -> Plex's picture (its thumb path)
    plex_tried = {},       -- (asked for once a session)
}

--- The Plex picture of Plex audiobook `id`, to fetch when it shows.
function Covers.notePlex(id, thumb)
    if id and thumb then Covers.plex_thumbs[tostring(id)] = thumb end
end

--- Covers are kept by book id, and each book server has its own ids: BookOrbit's
--- are in their own folder (space = "bookorbit"; nil: Grimmory's, as before).
function Covers.useSpace(space)
    space = space and ("-" .. space) or ""
    if space == (Covers.space or "") then return end
    Covers.space, Covers.dir_ok = space, nil
    Covers.memory = {} -- (the shrunk ones in memory are the other server's books)
end

function Covers.dir()
    local dir = DataStorage:getDataDir() .. "/cache/gzreader-covers" .. (Covers.space or "")
    if not Covers.dir_ok then
        lfs.mkdir(DataStorage:getDataDir() .. "/cache")
        lfs.mkdir(dir)
        Covers.dir_ok = true
    end
    return dir
end

local function base(id, kind)
    -- (an author's photo is kept by the author's id: "-p", apart from the book of that number)
    return Covers.dir() .. "/" .. tostring(id) .. (kind == "audiobook" and "-a" or kind == "author" and "-p" or "")
end

function Covers.path(id, kind) return base(id, kind) .. ".jpg" end

--- "have", "none" (Grimmory has no cover) or "missing".
function Covers.state(id, kind)
    local b = base(id, kind)
    if lfs.attributes(b .. ".jpg", "mode") == "file" then return "have" end
    if lfs.attributes(b .. ".none", "mode") == "file" then return "none" end
    return "missing"
end

--- The cover shrunk to fit w x h (keeping its shape), or nil if not here.
function Covers.image(id, kind, w, h)
    local key = tostring(id) .. (kind or "") .. "@" .. w .. "x" .. h
    Covers.tick = Covers.tick + 1
    local m = Covers.memory[key]
    if m then
        m.used = Covers.tick
        return m.bb
    end
    local path = Covers.path(id, kind)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    local RenderImage = require("ui/renderimage")
    local ok, bb = pcall(RenderImage.renderImageData, RenderImage, data, #data, false)
    if not ok or not bb then
        Log.warn("cover: can't decode", path)
        os.remove(path)
        return nil
    end
    local bw, bh = bb:getWidth(), bb:getHeight()
    local scale = math.min(w / bw, h / bh)
    local tw, th = math.max(1, math.floor(bw * scale + 0.5)), math.max(1, math.floor(bh * scale + 0.5))
    if tw ~= bw or th ~= bh then
        bb = RenderImage:scaleBlitBuffer(bb, tw, th, true)
    end
    -- keep the memory bounded: drop the least recently used, never one
    -- already drawn on this page
    local n, oldest_key, oldest = 0, nil, math.huge
    for k, v in pairs(Covers.memory) do
        n = n + 1
        if v.used < oldest and v.used < Covers.page_start then oldest_key, oldest = k, v.used end
    end
    if n >= Covers.MEMORY and oldest_key then
        Covers.memory[oldest_key].bb:free()
        Covers.memory[oldest_key] = nil
    end
    Covers.memory[key] = { bb = bb, used = Covers.tick }
    return bb
end

--- A new page of covers is about to be drawn: the ones drawn from now on
--- stay in memory until the next page.
function Covers.beginPage()
    Covers.page_start = Covers.tick + 1
end

--- Fetch the missing covers among `wanted` ({ { id, kind } }) in the
--- background, then on_done(got). Only when Wi-Fi is already up; one fetch
--- at a time (a newer request replaces one still waiting).
function Covers.fetch(plugin, wanted, on_done)
    local items, plex = {}, {}
    for _i, w in ipairs(wanted) do
        if Covers.state(w.id, w.kind) == "missing" then
            local id = tostring(w.id)
            if id:match("^plex%-") then
                local thumb = Covers.plex_thumbs[id]
                if thumb and not Covers.plex_tried[id] then plex[#plex + 1] = { id = id, thumb = thumb, path = Covers.path(w.id, w.kind) } end
            else
                items[#items + 1] = { id = w.id, kind = w.kind, path = Covers.path(w.id, w.kind) }
            end
        end
    end
    if #plex > 0 then Covers.fetchPlex(plugin, plex, on_done) end
    if #items == 0 then return #plex > 0 end
    if not (plugin.api and plugin.api:isPaired()) then return false end
    local ok_net, Net = pcall(require, "gzreader_net")
    if not (ok_net and (Net.connected() or plugin.api.offline)) then return false end
    if Covers.running then
        Covers.pending = { plugin = plugin, wanted = wanted, on_done = on_done }
        return true
    end
    Covers.running = true
    require("gzreader_async").call(plugin.api, "downloadThumbnails", { items }, function(res)
        Covers.running = false
        if type(res) == "table" then
            for _i, id in ipairs(not plugin.api.offline and res.none or {}) do -- (a later copy may have it)
                for _j, it in ipairs(items) do
                    if tostring(it.id) == tostring(id) then
                        local f = io.open(base(it.id, it.kind) .. ".none", "wb")
                        if f then f:close() end
                    end
                end
            end
        end
        local got = type(res) == "table" and tonumber(res.got) or 0
        if on_done then pcall(on_done, got) end
        local nxt = Covers.pending
        Covers.pending = nil
        if nxt then Covers.fetch(nxt.plugin, nxt.wanted, nxt.on_done) end
    end)
    return true
end

--- Forget the shrunk covers in memory (e.g. leaving the Grimmory tab).
--- Plex audiobooks' pictures (Plex scales them: 300 px), in the background.
function Covers.fetchPlex(plugin, items, on_done)
    local ok_net, Net = pcall(require, "gzreader_net")
    if Covers.plex_running or not (ok_net and Net.connected()) then return false end
    local plex = require("gzreader_music").plex(plugin)
    if not plex:isConnected() then return false end
    Covers.plex_running = true
    for _i, it in ipairs(items) do Covers.plex_tried[it.id] = true end
    require("gzreader_async").run(nil, function()
        local got = 0
        for _i, it in ipairs(items) do
            local tmp = it.path .. ".part"
            if plex:downloadThumb(it.thumb, tmp, 300) and os.rename(tmp, it.path) then got = got + 1 else os.remove(tmp) end
        end
        return got
    end, function(got)
        Covers.plex_running = false
        if on_done then pcall(on_done, tonumber(got) or 0) end
    end, "plex audiobook covers")
    return true
end

function Covers.release()
    for _k, v in pairs(Covers.memory) do pcall(v.bb.free, v.bb) end
    Covers.memory = {}
end

return Covers
