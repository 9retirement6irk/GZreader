--[[--
Kid Pix stickers for the drawing screen's Stickers tool (gzreader_drawscreen.lua,
picked in gzreader_stickergrid.lua).

The stickers are the Memos fork's: Kid Pix Deluxe 4's 935 stickers, which the
fork draws from their Flash movies in its own drawing sheet. A Kindle can't read
Flash, so they also come as SVG pictures, gzipped.

Since December 2026 Kid Pix is a plugin of the fork (a zip an admin uploads in
Memos: Settings → System → Extensions), not part of the fork itself. Memos
lists what's installed and serves a plugin's files under an address that
changes with every upload (the fork's docs/fork/extensions.md):

    <memos>/api/extensions
        { extensions = { { kind = "plugin", revision = "…", manifest = { id = "kidpix", … } }, … } }
    <memos>/api/extensions/plugin/files/<revision>/library/sticker-svg/index.json
        { version = 1, categories = { { slug, name, items = { { name, file, width, height } } } } }
    <memos>/api/extensions/plugin/files/<revision>/library/sticker-svg/<slug>/<n>.svgz
        (the sticker's shapes, at its own size, a clear ground)

So the plugin's revision is asked first, each time something is fetched
(Stickers.base). They're public (no sign-in). The list and a category's
pictures are fetched the first time they're opened (over Wi-Fi), unzipped and
kept in cache/gzreader-stickers/ as <slug>/<n>.svg, so a category opened once
works without Wi-Fi.

Kid Pix is offered only when the Memos server GZreader is signed in to has
those files (Stickers.kidpix: asked once, in the background, the answer kept
with the server's address): upstream Memos doesn't.

GZreader's own packs (Whimsy, Neon dream, Planner: all its own drawings, made
by tools/gzreader/make_stickers.py) aren't part of GZreader: each is downloaded
from the Stickers window's "+ Packs" tab and kept on the Kindle. They come
from GZreader's site:

    <site>/index.json
        { version = 1, packs = { { slug, name, tint, edge, items = { { id, name, type, w, h } } } } }
    <site>/files/<id>.<type>     (type: svg or png; id: the first 16 hex digits of the file's SHA-256)

A Kindle joined to a device hub gets its packs from the hub instead of the
site (its manager edits them on the hub's Stickers page: new packs, uploaded
SVG and PNG pictures, the order): the same list and files from the hub's
/api/v1/stickers/. "+ Packs" lists the hub's packs, and the Kindle has only
the ones downloaded there. Those are kept as the hub has them: whenever a
check-in says the hub's library changed, the downloaded packs are brought up
to date in the background, and one the hub no longer has is taken off
(Stickers.syncHub). A pack new at the hub waits in "+ Packs".

A file is kept only when its SHA-256 starts with its id. On the Kindle:
<data>/stickers/packs.json (the packs downloaded, in the same shape) and
<data>/stickers/files/<id>.<type>. Their categories' slugs start "gz-";
Stickers.packs() lists them.

A sticker goes on the page as a picture (Sketch:addPicture), as the fork's own
Kid Pix mode puts its stickers into the drawing: drawn from its SVG at the size
it's put down (sharp at any size), kept in the drawing as a PNG. Memos shows it,
the lasso moves and sizes it, Undo takes it off.
]]

local DataStorage = require("datastorage")
local JSON = require("gzreader_json")
local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")

local Stickers = {
    EXTENSIONS = "/api/extensions", -- (what the Memos fork has installed: its Kid Pix plugin's revision)
    PLUGIN_ID = "kidpix",
    FILES = "/api/extensions/plugin/files/", -- (… then <revision>/ and the file's place in the zip)
    FOLDER = "/library/sticker-svg/",
    MAX_EXTENSIONS_BYTES = 256 * 1024,
    MAX_BYTES = 512 * 1024, -- (a sticker as fetched, gzipped; the biggest is about 60 kB)
    MAX_SVG_BYTES = 4 * 1024 * 1024, -- (unzipped; the biggest is about 250 kB)
    PX_PER_UNIT = 2, -- (a sticker put down: drawn at 2 pixels a drawing unit, as sharp as a Scribe shows it)
    MAX_SIDE = 1600, -- (… and never more than this many pixels a side)
    MAX_INDEX_BYTES = 1024 * 1024, -- (the list; the fork's is about 100 kB)
    MAX_CATEGORIES = 100, -- (the fork has 42)
    MAX_ITEMS = 500, -- (in a category; the fork's biggest has about 60)
    -- a tap puts a sticker down at its own size (1x: as Kid Pix put it down) times this;
    -- a drag gives it the drag's size (gzreader_sketch's stickerBox)
    SIZE = 1.6,
    -- GZreader's own packs: where they're downloaded from (tests and the emulator: GZ_STICKER_SITE)
    SITE = "https://9retirement6irk.github.io/GZreader/stickers",
    TEST_SITE = "https://raw.githubusercontent.com/9retirement6irk/GZreader/beta/docs/stickers",
    MAX_CATALOGUE_BYTES = 4 * 1024 * 1024, -- (the list of packs: a hub's pack of 1000 stickers is about 150 kB of it)
    MAX_PACKS = 60,
    MAX_PACK_ITEMS = 1000, -- (a pack's stickers: the hub's limit)
    MAX_FILE_BYTES = 1024 * 1024, -- (a pack's sticker: GZreader's own are 1 to 6 kB each)
    KIDPIX_ASK_AGAIN = 24 * 3600, -- (a Memos without Kid Pix stickers: asked again after a day, in case it's the fork by now)
}

--- Where the list and the pictures are kept.
function Stickers.dir()
    local dir = DataStorage:getDataDir() .. "/cache/gzreader-stickers"
    if lfs.attributes(dir, "mode") ~= "directory" then
        lfs.mkdir(DataStorage:getDataDir() .. "/cache")
        lfs.mkdir(dir)
    end
    return dir
end

--- The Memos server the stickers come from (GZreader's Memos sign-in), or nil.
function Stickers.server(plugin)
    local m = plugin and plugin.store and plugin.store.memos
    local s = type(m) == "table" and m.server
    if type(s) ~= "string" or not s:match("^https?://") then return nil end
    return (s:gsub("/+$", ""))
end

--- Whether the Memos server GZreader is signed in to has the fork's Kid Pix
--- stickers: true or false as it answered last (and when), nil when it hasn't
--- been asked (or no Memos sign-in). Upstream Memos has none: no Kid Pix there.
function Stickers.kidpix(plugin)
    local server = Stickers.server(plugin)
    local k = G_reader_settings and G_reader_settings:readSetting("gzreader_kidpix")
    if not server or type(k) ~= "table" or k.server ~= server then return nil end
    -- (an answer about where the fork kept them before its plugins: not an answer about now)
    if k.via ~= Stickers.EXTENSIONS then return nil end
    return k.has == true, tonumber(k.at) or 0
end

--- `server` answered: it has the stickers, or not.
function Stickers.setKidpix(server, has)
    if G_reader_settings and type(server) == "string" then
        G_reader_settings:saveSetting("gzreader_kidpix", { server = server, has = has and true or false, at = os.time(), via = Stickers.EXTENSIONS })
    end
end

--- Asks the Memos server whether it has Kid Pix stickers, in the background,
--- when that isn't known yet (or it said no over a day ago) and Wi-Fi is up.
--- on_done(has) once it answered. Returns whether it asked.
function Stickers.probe(plugin, on_done)
    local server = Stickers.server(plugin)
    if not server then return false end
    local has, at = Stickers.kidpix(plugin)
    if has or (has == false and os.time() - at < Stickers.KIDPIX_ASK_AGAIN and os.time() >= at) then return false end
    if Stickers.probing or not require("gzreader_net").connected() then return false end
    Stickers.probing = true
    require("gzreader_async").run({ stickers = true }, function()
        local index, err = Stickers.fetchIndex(server)
        return index ~= nil, err
    end, function(found, err)
        Stickers.probing = nil
        if found == true or err == "no_stickers" then
            Stickers.setKidpix(server, found == true)
            Log.info("stickers: this Memos", found == true and "has Kid Pix stickers" or "has no Kid Pix stickers")
            if on_done then on_done(found == true) end
        end
    end, "kid pix stickers")
    return true
end

local function safe(s) return type(s) == "string" and s:match("^[%w][%w%-_]*$") ~= nil end

--- The fork's index.json, checked: { categories = { { slug, name, items = { { name, file, w, h } } } } } or nil.
--- (A file name must be "<slug>/<n>.svgz": nothing else is fetched or written.)
function Stickers.parseIndex(data)
    if type(data) ~= "table" or tonumber(data.version) ~= 1 or type(data.categories) ~= "table" then return nil end
    local out = { scale = tonumber(data.scale) or 2, categories = {} }
    for _i, c in ipairs(data.categories) do
        if #out.categories >= Stickers.MAX_CATEGORIES then break end
        if type(c) == "table" and safe(c.slug) and type(c.items) == "table" then
            local cat = { slug = c.slug, name = type(c.name) == "string" and c.name or c.slug, items = {} }
            for n, it in ipairs(c.items) do
                if n > Stickers.MAX_ITEMS then break end
                local file = type(it) == "table" and it.file
                local w, h = tonumber(type(it) == "table" and it.width), tonumber(type(it) == "table" and it.height)
                if file == c.slug .. "/" .. (n - 1) .. ".svgz" and w and h and w > 0 and h > 0 then
                    cat.items[#cat.items + 1] = { name = type(it.name) == "string" and it.name or "", file = file,
                        here = c.slug .. "/" .. (n - 1) .. ".svg", w = w, h = h, slug = c.slug }
                end
            end
            if #cat.items > 0 then out.categories[#out.categories + 1] = cat end
        end
    end
    return #out.categories > 0 and out or nil
end

---------------------------------------------------------------- GZreader's packs (downloaded)

--- Where the downloaded packs are kept (not in the cache: they stay).
function Stickers.packDir()
    local dir = DataStorage:getDataDir() .. "/stickers"
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    if lfs.attributes(dir .. "/files", "mode") ~= "directory" then lfs.mkdir(dir .. "/files") end
    return dir
end

--- Where packs are downloaded from: GZreader's site; a test build, the test
--- builds' own branch (packs that aren't released yet are there too).
function Stickers.site()
    local env = os.getenv("GZ_STICKER_SITE")
    if env and env ~= "" then return (env:gsub("/+$", "")) end
    local ok, version = pcall(function() return require("gzreader_update").currentVersion() end)
    if ok and type(version) == "string" and version:find("-beta.", 1, true) then return Stickers.TEST_SITE end
    return Stickers.SITE
end

local function hexColour(s)
    local r, g, b = tostring(s or ""):match("^#(%x%x)(%x%x)(%x%x)$")
    return r and { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } or nil
end

--- A list of packs (the site's index.json, or packs.json on the Kindle), checked:
--- { rev, packs = { { slug, name, tint, edge, items = { { id, name, type, w, h } } } } } or nil.
--- (An id is 16 hex digits and a type svg or png: nothing else is fetched or written.)
function Stickers.parsePacks(data)
    if type(data) ~= "table" or tonumber(data.version) ~= 1 or type(data.packs) ~= "table" then return nil end
    local out = { rev = tonumber(data.rev), packs = {} }
    local seen = {}
    for _i, p in ipairs(data.packs) do
        if #out.packs >= Stickers.MAX_PACKS then break end
        if type(p) == "table" and safe(p.slug) and #p.slug <= 40 and not seen[p.slug] and type(p.items) == "table" then
            seen[p.slug] = true
            local name = type(p.name) == "string" and p.name:gsub("%c", " "):sub(1, 60) or p.slug
            local groups, known = require("gzreader_packs").groupsOf(p)
            local pack = { slug = p.slug, name = name ~= "" and name or p.slug, tint = hexColour(p.tint) and p.tint or nil,
                edge = hexColour(p.edge) and p.edge or nil, own = p.own == true or nil, groups = groups, items = {} }
            for n, it in ipairs(p.items) do
                if n > Stickers.MAX_PACK_ITEMS then break end
                local w, h = tonumber(type(it) == "table" and it.w), tonumber(type(it) == "table" and it.h)
                if w and h and w > 0 and h > 0 and w <= 4096 and h <= 4096 and type(it.id) == "string" and it.id:match("^[0-9a-f]+$") and #it.id == 16
                    and (it.type == "svg" or it.type == "png") then
                    local group = type(it.group) == "string" and it.group:gsub("%c", " "):sub(1, 60) or nil
                    pack.items[#pack.items + 1] = { id = it.id, name = type(it.name) == "string" and it.name:gsub("%c", " "):sub(1, 60) or "",
                        type = it.type, w = w, h = h, group = known[group] and group or nil }
                end
            end
            out.packs[#out.packs + 1] = pack
        end
    end
    return out
end

--- The packs downloaded to this Kindle: { packs = { … } } (never nil).
function Stickers.installed()
    if Stickers._installed then return Stickers._installed end
    local f = io.open(Stickers.packDir() .. "/packs.json", "rb")
    local text = f and f:read("*a")
    if f then f:close() end
    local ok, data = pcall(JSON.decode, text or "")
    Stickers._installed = ok and Stickers.parsePacks(data) or { packs = {} }
    return Stickers._installed
end

local function fileOf(item) return Stickers.packDir() .. "/files/" .. item.id .. "." .. item.type end

--- Writes the list of downloaded packs, and removes pictures no pack has any more.
function Stickers.setInstalled(list)
    local dir = Stickers.packDir()
    local out = { version = 1, rev = list.rev, packs = JSON.list({}) }
    local used = {}
    for _i, p in ipairs(list.packs or {}) do
        local items = JSON.list({})
        for _k, it in ipairs(p.items) do
            items[#items + 1] = { id = it.id, name = it.name, type = it.type, w = it.w, h = it.h, group = it.group }
            used[it.id .. "." .. it.type] = true
        end
        out.packs[#out.packs + 1] = { slug = p.slug, name = p.name, tint = p.tint, edge = p.edge, own = p.own or nil,
            groups = p.groups and JSON.list(p.groups) or nil, items = items }
    end
    local f = io.open(dir .. "/packs.json.part", "wb")
    if not f then return false end
    f:write(JSON.encode(out))
    f:close()
    os.rename(dir .. "/packs.json.part", dir .. "/packs.json")
    for name in lfs.dir(dir .. "/files") do
        if name ~= "." and name ~= ".." and not used[name] then os.remove(dir .. "/files/" .. name) end
    end
    Stickers._installed, Stickers._packs = nil, nil
    return true
end

--- A pack's stickers in sections: those in no sub-pack first (no heading), then each of its sub-packs (`groups`,
--- names in order) that has any, with its name. Without sub-packs, one section of them all.
function Stickers.sections(groups, items)
    if not groups or #groups == 0 then return { { items = items } } end
    local loose, by, out = { items = {} }, {}, {}
    out[1] = loose
    for _i, name in ipairs(groups) do
        by[name] = { label = name, items = {} }
        out[#out + 1] = by[name]
    end
    for _i, item in ipairs(items) do
        local into = by[item.group or ""] or loose
        into.items[#into.items + 1] = item
    end
    local kept = {}
    for _i, part in ipairs(out) do if #part.items > 0 then kept[#kept + 1] = part end end
    return kept
end

--- The downloaded packs as categories like the Kid Pix ones: { { slug ("gz-…"),
--- pack (its own slug), name, tint, edge, items = { { name, id, type, file, w, h, slug, pack_path } } } }.
function Stickers.packs()
    if Stickers._packs then return Stickers._packs end
    local out = {}
    for _i, pk in ipairs(Stickers.installed().packs) do
        local slug = "gz-" .. pk.slug
        local cat = { slug = slug, pack = pk.slug, name = pk.name, tint = hexColour(pk.tint), edge = hexColour(pk.edge), groups = pk.groups, items = {} }
        for _n, it in ipairs(pk.items) do
            cat.items[#cat.items + 1] = { name = it.name, id = it.id, type = it.type, file = slug .. "/" .. it.id .. "." .. it.type,
                w = it.w, h = it.h, slug = slug, pack_path = fileOf(it), group = it.group }
        end
        out[#out + 1] = cat
    end
    Stickers._packs = out
    return out
end

--- Whether pack `pack` (from a list of packs) is on this Kindle as it is there:
--- "same", "changed" (another name, or other stickers or another order), or nil (not here).
function Stickers.packState(pack)
    for _i, p in ipairs(Stickers.installed().packs) do
        if p.slug == pack.slug then
            if p.name ~= pack.name or #p.items ~= #pack.items then return "changed" end
            if table.concat(p.groups or {}, "\0") ~= table.concat(pack.groups or {}, "\0") then return "changed" end
            for k, it in ipairs(pack.items) do
                if p.items[k].id ~= it.id or p.items[k].name ~= it.name or p.items[k].group ~= it.group then return "changed" end
            end
            return "same"
        end
    end
end

--- The list kept on the Kindle (from the last time it was fetched), or nil.
function Stickers.index()
    local f = io.open(Stickers.dir() .. "/index.json", "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local ok, data = pcall(JSON.decode, text)
    return ok and Stickers.parseIndex(data) or nil
end

--- A sticker's picture on the Kindle (its SVG's path), or nil when it isn't there yet.
function Stickers.path(item)
    local p = item.pack_path or (Stickers.dir() .. "/" .. item.here)
    return lfs.attributes(p, "mode") == "file" and p or nil
end

--- How many of a category's pictures are on the Kindle.
function Stickers.have(cat)
    local n = 0
    for _i, it in ipairs(cat.items) do if Stickers.path(it) then n = n + 1 end end
    return n
end

--- GET `url` into `sink`, at most `max` bytes (more: the download stops).
--- Returns the HTTP code (nil: no answer, or stopped) and whether it was too big.
local function get(url, sink, max)
    local Api = require("gzreader_api")
    local got, over = 0, false
    local function capped(chunk, err)
        if chunk then
            got = got + #chunk
            if got > max then over = true; return nil, "too big" end
        end
        return sink(chunk, err)
    end
    local code = Api.rawRequest("GET", url, { headers = { Accept = "image/svg+xml, application/gzip, application/json" }, sink = capped,
        timeouts = { 10, 30 } })
    return code, over
end

--- The Kid Pix plugin's revision in what Memos says it has installed (the
--- decoded answer of /api/extensions), or nil: no such plugin there. Pure.
--- (A revision is part of an address: only letters, digits, - _ and . are taken.)
function Stickers.revision(data)
    local list = type(data) == "table" and data.extensions
    if type(list) ~= "table" then return nil end
    for _i, e in ipairs(list) do
        local m = type(e) == "table" and e.manifest
        if type(e) == "table" and e.kind == "plugin" and type(m) == "table" and m.id == Stickers.PLUGIN_ID
            and type(e.revision) == "string" and #e.revision <= 128 and e.revision:match("^[%w][%w%-_%.]*$") and not e.revision:find("..", 1, true) then
            return e.revision
        end
    end
    return nil
end

--- Where `server`'s Kid Pix stickers are now (the address of their folder, ending
--- in a slash), asked of the server: or nil and "no_stickers" (a Memos without the
--- plugin, or upstream Memos), "unreachable", "too_big", "http_<code>".
function Stickers.base(server)
    local parts = {}
    local code, over = get(server .. Stickers.EXTENSIONS, ltn12.sink.table(parts), Stickers.MAX_EXTENSIONS_BYTES)
    local text = table.concat(parts)
    if over then return nil, "too_big" end
    if type(code) ~= "number" then return nil, "unreachable" end
    -- (a Memos from before extensions, or upstream Memos: no such address, or its web app's page in its place)
    if code == 404 or (code == 200 and text:match("^%s*<")) then return nil, "no_stickers" end
    if code ~= 200 then return nil, "http_" .. code end
    local ok, data = pcall(JSON.decode, text)
    local rev = ok and Stickers.revision(data) or nil
    if not rev then return nil, "no_stickers" end
    return server .. Stickers.FILES .. rev .. Stickers.FOLDER
end

--- Fetches the list from `server` and keeps it: the list, or nil, err.
--- (In a background process or with Wi-Fi up: it waits for the answer.)
function Stickers.fetchIndex(server)
    local base, why = Stickers.base(server)
    if not base then
        if why == "no_stickers" then Stickers.setKidpix(server, false) end
        return nil, why
    end
    local parts = {}
    local code, over = get(base .. "index.json", ltn12.sink.table(parts), Stickers.MAX_INDEX_BYTES)
    local text = table.concat(parts)
    if over then return nil, "too_big" end
    if type(code) ~= "number" then return nil, "unreachable" end
    -- (the plugin is there without its sticker pictures: an older zip)
    if code == 404 or (code == 200 and text:match("^%s*<")) then
        Stickers.setKidpix(server, false)
        return nil, "no_stickers"
    end
    if code ~= 200 then return nil, "http_" .. code end
    local ok, data = pcall(JSON.decode, type(text) == "string" and text or "")
    local index = ok and Stickers.parseIndex(data) or nil
    if not index then return nil, "bad_index" end
    Stickers.setKidpix(server, true)
    local f = io.open(Stickers.dir() .. "/index.json", "wb")
    if f then f:write(text); f:close() end
    Log.info("stickers: the list,", #index.categories, "categories")
    return index
end

--- Fetches the pictures of category `cat` that aren't on the Kindle yet
--- (each gzipped SVG, unzipped and checked): how many it has now, and an
--- error when some couldn't be fetched.
function Stickers.fetchCategory(server, cat)
    local Gzip = require("gzreader_gzip")
    if not Gzip.available() then return Stickers.have(cat), "no_gzip" end
    local dir = Stickers.dir() .. "/" .. cat.slug
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local err
    -- (where the plugin's files are now: asked once, when a picture is missing)
    local base
    for _i, it in ipairs(cat.items) do
        if not Stickers.path(it) then
            if not base then
                local why
                base, why = Stickers.base(server)
                if not base then err = why; break end
            end
            local parts = {}
            local code, over = get(base .. it.file, ltn12.sink.table(parts), Stickers.MAX_BYTES)
            local data = table.concat(parts)
            local svg, zerr
            if code == 200 and not over and data:sub(1, 2) == "\31\139" then
                svg, zerr = Gzip.inflate(data, Stickers.MAX_SVG_BYTES)
            end
            if svg and svg:match("^%s*<svg[%s>]") then
                local path = Stickers.dir() .. "/" .. it.here
                local fh = io.open(path .. ".part", "wb")
                if not fh then err = "write"; break end
                fh:write(svg)
                fh:close()
                os.rename(path .. ".part", path)
            else
                err = (over or zerr == "too big") and "too_big" or type(code) ~= "number" and "unreachable"
                    or code ~= 200 and ("http_" .. code) or "not_svg"
                if err == "unreachable" then break end
            end
        end
    end
    local n = Stickers.have(cat)
    Log.info("stickers:", cat.slug, n, "of", #cat.items, err and ("(" .. err .. ")") or "")
    return n, err
end

---------------------------------------------------------------- downloading packs

--- How packs are fetched from GZreader's site: fetch(path, max) -> HTTP code
--- (nil: no answer), the body, whether it was too big. `path`: "index.json" or "files/<id>.<type>".
function Stickers.siteFetcher()
    local base = Stickers.site()
    return function(path, max)
        local parts = {}
        local code, over = get(base .. "/" .. path, ltn12.sink.table(parts), max)
        return code, table.concat(parts), over
    end
end

--- The packs there are to download: the checked list, or nil, err.
--- (In a background process or with Wi-Fi up: it waits for the answer.)
function Stickers.fetchPacks(fetch)
    local code, text, over = fetch("index.json", Stickers.MAX_CATALOGUE_BYTES)
    if over then return nil, "too_big" end
    if type(code) ~= "number" then return nil, "unreachable" end
    if code ~= 200 then return nil, "http_" .. code end
    local ok, data = pcall(JSON.decode, type(text) == "string" and text or "")
    local list = ok and Stickers.parsePacks(data) or nil
    if not list then return nil, "bad_list" end
    return list
end

--- Whether `data` is a picture of kind `kind` (svg, png) by its first bytes.
function Stickers.looksLike(kind, data)
    if type(data) ~= "string" then return false end
    if kind == "png" then return data:sub(1, 8) == "\137PNG\r\n\26\n" end
    return data:match("^%s*<svg[%s>]") ~= nil or (data:match("^%s*<%?xml") ~= nil and data:find("<svg", 1, true) ~= nil)
end

--- Fetches a pack's sticker `item` unless it's here: kept only when it's a
--- picture of its kind and its SHA-256 starts with its id. Returns true, or false, err.
function Stickers.fetchFile(fetch, item)
    local path = fileOf(item)
    if lfs.attributes(path, "mode") == "file" then return true end
    local code, data, over = fetch("files/" .. item.id .. "." .. item.type, Stickers.MAX_FILE_BYTES)
    if over then return false, "too_big" end
    if type(code) ~= "number" then return false, "unreachable" end
    if code ~= 200 then return false, "http_" .. code end
    if not Stickers.looksLike(item.type, data) then return false, "not_a_picture" end
    local ok, sum = pcall(function() local S = require("gzreader_spake"); return S.hex(S.sha256(data)) end)
    if not ok or sum:sub(1, 16) ~= item.id then return false, "not_the_file" end
    local fh = io.open(path .. ".part", "wb")
    if not fh then return false, "write" end
    fh:write(data)
    fh:close()
    os.rename(path .. ".part", path)
    return true
end

--- Downloads `pack` (one of a fetched list's): its pictures that aren't here
--- yet, then it's among this Kindle's packs (in its old place when it was
--- here before). Returns true, or false, err (nothing changed then).
function Stickers.install(fetch, pack)
    for _i, it in ipairs(pack.items) do
        local ok, err = Stickers.fetchFile(fetch, it)
        if not ok then
            Log.info("stickers: pack", pack.slug, "not downloaded:", err)
            return false, err
        end
    end
    local packs, placed = {}, false
    for _i, p in ipairs(Stickers.installed().packs) do
        if p.slug == pack.slug then packs[#packs + 1] = pack; placed = true else packs[#packs + 1] = p end
    end
    if not placed then packs[#packs + 1] = pack end
    if not Stickers.setInstalled({ packs = packs }) then return false, "write" end
    Log.info("stickers: pack", pack.slug, "downloaded,", #pack.items, "stickers")
    return true
end

--- Takes pack `slug` off this Kindle (its pictures too, unless another pack has them).
function Stickers.remove(slug)
    local packs = {}
    for _i, p in ipairs(Stickers.installed().packs) do
        if p.slug ~= slug then packs[#packs + 1] = p end
    end
    Log.info("stickers: pack", slug, "removed")
    return Stickers.setInstalled({ packs = packs })
end

---------------------------------------------------------------- your own stickers (sent from the setup page in a browser)

Stickers.OWN = "my-own-stickers" -- your own stickers' pack (its folder name; a downloaded pack is never called this)
Stickers.MAX_OWN = 120
Stickers.MAX_OWN_SVG, Stickers.MAX_OWN_PNG = 512 * 1024, 1024 * 1024

--- What picture `data` is: "svg" or "png", and its size on the page (its longer side 72, as the packs' stickers); or nil, why.
function Stickers.inspect(data)
    if type(data) ~= "string" or data == "" then return nil, "empty" end
    local w, h, kind
    if Stickers.looksLike("png", data) then
        if #data > Stickers.MAX_OWN_PNG then return nil, "too_big" end
        if #data < 24 then return nil, "not_a_picture" end
        local function be(i) local a, b, c, d = data:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
        w, h, kind = be(17), be(21), "png"
    elseif Stickers.looksLike("svg", data) then
        if #data > Stickers.MAX_OWN_SVG then return nil, "too_big" end
        local tag = data:match("<svg[^>]*>") or ""
        local vw, vh = tag:match('viewBox%s*=%s*["\']%s*[%d%.%-]+[%s,]+[%d%.%-]+[%s,]+([%d%.]+)[%s,]+([%d%.]+)')
        w = tonumber(vw) or tonumber(tag:match('%swidth%s*=%s*["\']([%d%.]+)'))
        h = tonumber(vh) or tonumber(tag:match('%sheight%s*=%s*["\']([%d%.]+)'))
        kind = "svg"
    else
        return nil, "not_a_picture"
    end
    if not (w and h and w > 0 and h > 0 and w <= 8192 and h <= 8192) then return nil, "no_size" end
    local k = 72 / math.max(w, h)
    return kind, math.max(1, math.floor(w * k + 0.5)), math.max(1, math.floor(h * k + 0.5))
end

--- A sticker's name from its file's: "gold_star-2.png" -> "Gold star 2".
function Stickers.nameFromFile(file)
    local base = tostring(file or ""):match("[^/\\]+$") or ""
    base = base:gsub("%.%w+$", ""):gsub("[_%-]+", " "):gsub("%c", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 40)
    if base == "" then return "Sticker" end
    return base:sub(1, 1):upper() .. base:sub(2)
end

--- Your own stickers' pack (nil when there are none).
function Stickers.own()
    for _i, p in ipairs(Stickers.installed().packs) do if p.own then return p end end
end

--- Picture `data` (an SVG or a PNG) kept as one of your own stickers, named `name`:
--- true and its item, or false and why ("not_a_picture", "too_big", "no_size", "full", "write").
function Stickers.addOwn(name, data)
    local kind, w, h = Stickers.inspect(data)
    if not kind then return false, w end
    local own = Stickers.own()
    if own and #own.items >= Stickers.MAX_OWN then return false, "full" end
    local ok, sum = pcall(function() local S = require("gzreader_spake"); return S.hex(S.sha256(data)) end)
    if not ok then return false, "write" end
    local item = { id = sum:sub(1, 16), name = tostring(name or ""):gsub("%c", " "):sub(1, 60), type = kind, w = w, h = h }
    for _i, it in ipairs(own and own.items or {}) do if it.id == item.id then return true, it end end
    local path = fileOf(item)
    local fh = io.open(path .. ".part", "wb")
    if not fh then return false, "write" end
    fh:write(data)
    fh:close()
    os.rename(path .. ".part", path)
    local packs, placed = {}, false
    for _i, p in ipairs(Stickers.installed().packs) do
        if p.own then
            local items = {}
            for _k, it in ipairs(p.items) do items[#items + 1] = it end
            items[#items + 1] = item
            packs[#packs + 1] = { slug = p.slug, name = p.name, tint = p.tint, edge = p.edge, own = true, items = items }
            placed = true
        else
            packs[#packs + 1] = p
        end
    end
    if not placed then
        packs[#packs + 1] = { slug = Stickers.OWN, name = require("gettext")("My stickers"), tint = "#FDF0D9", edge = "#E89A1C", own = true, items = { item } }
    end
    if not Stickers.setInstalled({ rev = Stickers.installed().rev, packs = packs }) then return false, "write" end
    Log.info("stickers: one of your own added,", kind)
    return true, item
end

--- Your own sticker `id` taken off (the pack goes with its last one). Whether it was there.
function Stickers.removeOwn(id)
    local packs, found = {}, false
    for _i, p in ipairs(Stickers.installed().packs) do
        if p.own then
            local items = {}
            for _k, it in ipairs(p.items) do if it.id == id then found = true else items[#items + 1] = it end end
            if #items > 0 then packs[#packs + 1] = { slug = p.slug, name = p.name, tint = p.tint, edge = p.edge, own = true, items = items } end
        else
            packs[#packs + 1] = p
        end
    end
    if found then Stickers.setInstalled({ rev = Stickers.installed().rev, packs = packs }) end
    return found
end

---------------------------------------------------------------- a device hub's packs

--- Whether this Kindle's packs come from a hub (it's joined to one), not from GZreader's site.
function Stickers.fromHub(plugin)
    local ok, Hub = pcall(require, "gzreader_hub")
    return ok and plugin ~= nil and Hub.connected(plugin) and true or false
end

--- How packs are fetched from the hub this Kindle is joined to (each request
--- signed, each answer checked to be the hub's: gzreader_hub.lua).
function Stickers.hubFetcher(plugin)
    local Hub = require("gzreader_hub")
    local st = plugin.store.hub
    local server, who = st.server, { id = st.id, token = st.token }
    return function(path, max)
        local code, _, text = Hub.request("GET", server, "/api/v1/stickers/" .. path, nil, who)
        if type(code) ~= "number" then return nil, "", false end
        text = type(text) == "string" and text or ""
        return code, text, #text > max
    end
end

--- Brings the packs downloaded to this Kindle up to date with the ones
--- `fetch` lists (a hub's): each one the list has is made as it is there (its
--- name, stickers and order; pictures that aren't here fetched), in the
--- list's order; one the list doesn't have is taken off. Packs of the list
--- that aren't on this Kindle are left for "+ Packs". Returns true, the
--- list's rev, how many packs are here; or false, err (nothing changed then).
function Stickers.syncFrom(fetch)
    local list, err = Stickers.fetchPacks(fetch)
    if not list then return false, err end
    local here = {}
    for _i, p in ipairs(Stickers.installed().packs) do here[p.slug] = true end
    local keep = {}
    for _i, pack in ipairs(list.packs) do
        if here[pack.slug] then
            for _k, it in ipairs(pack.items) do
                local ok, ferr = Stickers.fetchFile(fetch, it)
                if not ok then return false, ferr end
            end
            keep[#keep + 1] = pack
        end
    end
    -- (your own stickers, sent from the setup page, aren't the hub's: they stay)
    for _i, p in ipairs(Stickers.installed().packs) do
        if p.own then keep[#keep + 1] = p end
    end
    if not Stickers.setInstalled({ rev = list.rev, packs = keep }) then return false, "write" end
    return true, list.rev or 0, #keep
end

--- This Kindle's downloaded packs brought up to date with the hub's, in the
--- background (a check-in said the hub's changed). on_done(ok, err) when it's over.
function Stickers.syncHub(plugin, on_done)
    local function finish(ok, err) if on_done then on_done(ok, err) end end
    if not Stickers.fromHub(plugin) then return finish(false, "not_connected") end
    if Stickers.hub_busy then return finish(false, "busy") end
    Stickers.hub_busy = true
    local token = plugin.store.hub.token
    local fetch = Stickers.hubFetcher(plugin)
    require("gzreader_async").run({ hub = true }, function() return Stickers.syncFrom(fetch) end, function(ok, rev, count)
        Stickers.hub_busy = nil
        Stickers._installed, Stickers._packs = nil, nil -- (written by the background process: read again)
        local st = plugin.store.hub
        if ok ~= true or type(st) ~= "table" or st.token ~= token then
            Log.info("stickers: the hub's packs not fetched:", tostring(rev or "unreachable"))
            return finish(false, ok == false and rev or "unreachable")
        end
        st.stickers_rev = tonumber(rev) or 0
        plugin:saveSoon()
        Log.info("stickers: up to date with the hub,", tostring(count), "packs here")
        finish(true)
    end, "hub stickers")
end

--- Sticker `item` as a tap puts it down: its width and height in the
--- drawing's units (the drawing's units are Memos' pixels: a sticker at 1x
--- is as big as Kid Pix put it down).
function Stickers.size(item)
    return item.w * Stickers.SIZE, item.h * Stickers.SIZE
end

--- Sticker `item` drawn from its SVG (or its PNG) to fit `w` x `h` pixels (its
--- shape kept): a BlitBuffer with a clear ground, or nil.
function Stickers.render(item, w, h)
    local p = Stickers.path(item)
    if not p then return nil end
    w, h = math.max(1, math.floor(w + 0.5)), math.max(1, math.floor(h + 0.5))
    local ok, bb = pcall(function()
        local RenderImage = require("ui/renderimage")
        if item.type == "png" then
            -- (a PNG: scaled to fit, its shape kept)
            local k = math.min(w / item.w, h / item.h)
            return RenderImage:renderImageFile(p, false, math.max(1, math.floor(item.w * k + 0.5)), math.max(1, math.floor(item.h * k + 0.5)))
        end
        return RenderImage:renderSVGImageFile(p, w, h)
    end)
    if not ok or not bb then
        Log.warn("stickers: couldn't draw", item.here or item.file, ok and "" or tostring(bb))
        return nil
    end
    return bb
end

--- The sticker's picture as the drawing keeps it, for a sticker `w` x `h`
--- drawing units: drawn from its SVG at that size (PX_PER_UNIT, at most
--- MAX_SIDE a side), as a PNG data URL; or nil.
function Stickers.dataURL(item, w, h)
    local k = math.min(Stickers.PX_PER_UNIT, Stickers.MAX_SIDE / math.max(w, h))
    local bb = Stickers.render(item, w * k, h * k)
    if not bb then return nil end
    local tmp = Stickers.dir() .. "/stamp.png"
    local ok = pcall(bb.writePNG, bb, tmp)
    bb:free()
    local f = ok and io.open(tmp, "rb")
    local data = f and f:read("*a")
    if f then f:close() end
    os.remove(tmp)
    if not data or data:sub(1, 8) ~= "\137PNG\r\n\26\n" then return nil end
    return "data:image/png;base64," .. require("gzreader_b64").encode(data)
end

--- The sticker last used (kept for next time): { slug, n }, or nil.
--- (`n`: a Kid Pix sticker's number, a pack's sticker's id.)
function Stickers.last()
    local s = G_reader_settings and G_reader_settings:readSetting("gzreader_drawing_sticker")
    local good = type(s) == "table" and safe(s.slug) and (tonumber(s.n) or (type(s.n) == "string" and s.n:match("^[0-9a-f]+$")))
    return good and s or nil
end

--- The sticker `slug`/`n` in this Kindle's packs (n: its id) or in Kid Pix's
--- `index` (n: 0-based, as the fork's files), or nil.
function Stickers.find(index, slug, n)
    for _i, c in ipairs(Stickers.packs()) do
        if c.slug == slug then
            for _k, it in ipairs(c.items) do if it.id == n then return it, c end end
            return nil
        end
    end
    for _i, c in ipairs(index and index.categories or {}) do
        if c.slug == slug then return c.items[(tonumber(n) or -1) + 1], c end
    end
end

--- What a sticker is found again by in its category: a pack's sticker's id,
--- a Kid Pix one's number (0-based, as its file).
function Stickers.number(item) return item.id or tonumber(item.file:match("/(%d+)%.svgz$")) end

--- Why fetching failed, in words.
function Stickers.why(err)
    local _ = require("gettext")
    if err == "no_server" then return _("Stickers come from your Memos server: sign in to Memos first (Settings → Accounts and services → Memos).") end
    if err == "no_stickers" then return _("Your Memos server has no Kid Pix stickers. They come with the Memos fork's Kid Pix plugin: an admin uploads it in Memos under Settings → System → Extensions.") end
    if err == "unreachable" then return _("Couldn't reach your Memos server for the stickers.") end
    if err == "hub_unreachable" then return _("Couldn't reach your hub for the sticker packs. Check the Wi-Fi and try again.") end
    if err == "packs_unreachable" then return _("Couldn't reach GZreader's sticker packs. Check the Wi-Fi and try again.") end
    if err == "not_the_file" or err == "not_a_picture" then return _("A sticker didn't arrive as it should have, so the pack wasn't kept. Try again.") end
    if err == "no_gzip" then return _("This Kindle can't unpack the stickers (no zlib).") end
    return _("Couldn't fetch the stickers.") .. " (" .. tostring(err) .. ")"
end

return Stickers
