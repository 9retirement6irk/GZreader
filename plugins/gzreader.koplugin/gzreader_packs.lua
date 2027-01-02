--[[--
Packs of pictures that aren't part of GZreader: downloaded when wanted and
kept on the Kindle, as the sticker packs are (gzreader_stickers.lua, which
has its own copy of this for stickers). Used for the paper packs
(gzreader_paperpacks.lua).

A kind of pack ("papers") has a list and files, at GZreader's site or at the
device hub this Kindle is joined to:

    <site>/<kind>/index.json
        { version = 1, packs = { { slug, name, tint, edge, items = { { id, name, type, w, h, tile } } } } }
    <site>/<kind>/files/<id>.<type>

`id`: the first 16 hex digits of the file's SHA-256 (a file is kept only when
it is that file, and a picture of its type). `tile`: the id of a small PNG
among the files, shown where the pictures are chosen (optional). On the
Kindle: <data>/<kind>/packs.json (the packs downloaded, in the same shape)
and <data>/<kind>/files/.

A store: Packs.new{ kind, types = { png = true }, max_file, label }.
]]

local JSON = require("gzreader_json")
local Log = require("gzreader_log")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")

local Packs = {
    SITE = "https://9retirement6irk.github.io/GZreader",
    TEST_SITE = "https://raw.githubusercontent.com/9retirement6irk/GZreader/beta/docs",
    MAX_LIST_BYTES = 512 * 1024,
    MAX_PACKS = 60,
    MAX_ITEMS = 120,
    MAX_GROUPS = 100, -- a pack's sub-packs (the hub's limit)
    MAX_TILE_BYTES = 200 * 1024,
    MAGIC = { png = "\137PNG\r\n\26\n", jpg = "\255\216\255", pdf = "%PDF-" },
}
Packs.__index = Packs

local function safe(s) return type(s) == "string" and s:match("^[%w][%w%-_]*$") ~= nil end
local function hexId(s) return type(s) == "string" and #s == 16 and s:match("^[0-9a-f]+$") ~= nil end

--- "#RRGGBB" as { r, g, b }, or nil.
function Packs.colour(s)
    local r, g, b = tostring(s or ""):match("^#(%x%x)(%x%x)(%x%x)$")
    return r and { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } or nil
end

--- A store for packs of kind `o.kind` (its folder's and its address's name):
--- o.types (the picture types it takes), o.max_file (bytes), o.max_side.
function Packs.new(o)
    assert(safe(o.kind))
    return setmetatable({ kind = o.kind, types = o.types or { png = true }, max_file = o.max_file or 1024 * 1024,
        max_side = o.max_side or 4096, builtin = o.builtin, max_book = o.max_book }, Packs)
end

--- Where this kind's downloaded packs are kept (nil when there's no data folder: some tests).
function Packs:dir()
    local base = self.DIR
    if not base then
        local ok, DataStorage = pcall(require, "datastorage")
        if not ok or type(DataStorage) ~= "table" or not DataStorage.getDataDir then return nil end
        base = DataStorage:getDataDir()
    end
    local dir = base .. "/" .. self.kind
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    if lfs.attributes(dir .. "/files", "mode") ~= "directory" then lfs.mkdir(dir .. "/files") end
    return dir
end

--- Where packs are downloaded from: GZreader's site; a test build, the test
--- builds' own branch (GZ_PACK_SITE: tests and the emulator).
function Packs:site()
    local env = os.getenv("GZ_PACK_SITE")
    if env and env ~= "" then return (env:gsub("/+$", "")) .. "/" .. self.kind end
    local ok, version = pcall(function() return require("gzreader_update").currentVersion() end)
    if ok and type(version) == "string" and version:find("-beta.", 1, true) then return Packs.TEST_SITE .. "/" .. self.kind end
    return Packs.SITE .. "/" .. self.kind
end

--- A pack's sub-packs (`groups`, names in order) from a list, checked: names only, each once, at most MAX_GROUPS.
--- Returns the list (nil when it has none) and a set of them.
function Packs.groupsOf(p)
    if type(p.groups) ~= "table" then return nil, {} end
    local out, seen = {}, {}
    for _i, g in ipairs(p.groups) do
        if #out >= Packs.MAX_GROUPS then break end
        if type(g) == "string" then
            g = g:gsub("%c", " "):sub(1, 60)
            if g ~= "" and not seen[g] then seen[g] = true; out[#out + 1] = g end
        end
    end
    return #out > 0 and out or nil, seen
end

--- An item's optional extras, checked (ornaments: gzreader_ornamentpacks.lua): its height of the shelf's room
--- (`tall`, 0.2–1), when it stands (`season`: { from month, day, to month, day }, and `when`, its words), and `key`:
--- the name it's known by in settings (a file name GZreader used before: what was ticked stays ticked).
function Packs.extras(it)
    local out = {}
    local tall = tonumber(it.tall)
    if tall and tall >= 0.2 and tall <= 1 then out.tall = tall end
    local s = it.season
    if type(s) == "table" and #s == 4 then
        local ok = true
        for k = 1, 4 do
            local n = tonumber(s[k])
            if not n or n ~= math.floor(n) or n < 1 or n > (k % 2 == 1 and 12 or 31) then ok = false end
        end
        if ok then out.season = { tonumber(s[1]), tonumber(s[2]), tonumber(s[3]), tonumber(s[4]) } end
    end
    if type(it.when) == "string" and it.when ~= "" then out.when = it.when:gsub("%c", " "):sub(1, 60) end
    if type(it.key) == "string" and #it.key <= 64 and it.key:match("^[%w][%w._%-]*$") then out.key = it.key end
    return out
end

--- A list of packs (a site's or hub's index.json, or packs.json here), checked:
-- Optional paper defaults. Keep an explicit empty string distinct from missing tags.
local function paperTags(value)
    if type(value) ~= "string" or #value > 160 or value:find("[^%w_/%- \128-\255]") then return nil end
    local tags, seen = {}, {}
    for tag in value:gmatch("%S+") do
        if tag:find("%-$") or not tag:find("[%w_\128-\255]") then return nil end
        if not seen[tag] then tags[#tags + 1], seen[tag] = tag, true end
        if #tags > 8 then return nil end
    end
    if value == "" or #tags > 0 then return table.concat(tags, " ") end
end

--- { rev, packs = { { slug, name, tint, edge, groups, items = { { id, name, type, w, h, tile, group } } } } } or nil.
--- (`groups`: the pack's sub-packs' names in order, or nil; an item's `group`, one of them or nil: in none.)
--- (An id is 16 hex digits and a type one of the store's: nothing else is fetched or written.)
function Packs:parse(data)
    if type(data) ~= "table" or tonumber(data.version) ~= 1 or type(data.packs) ~= "table" then return nil end
    local out = { rev = tonumber(data.rev), packs = {} }
    local seen = {}
    for _i, p in ipairs(data.packs) do
        if #out.packs >= Packs.MAX_PACKS then break end
        if type(p) == "table" and safe(p.slug) and #p.slug <= 40 and not seen[p.slug] and type(p.items) == "table" then
            seen[p.slug] = true
            local name = type(p.name) == "string" and p.name:gsub("%c", " "):sub(1, 60) or p.slug
            local groups, known = Packs.groupsOf(p)
            local pack = { slug = p.slug, name = name ~= "" and name or p.slug, tint = Packs.colour(p.tint) and p.tint or nil,
                edge = Packs.colour(p.edge) and p.edge or nil, groups = groups, items = {} }
            if self.kind == "papers" then pack.tags = paperTags(p.tags) end
            for n, it in ipairs(p.items) do
                if n > Packs.MAX_ITEMS then break end
                local w, h = tonumber(type(it) == "table" and it.w), tonumber(type(it) == "table" and it.h)
                local builtin = self.builtin and type(it) == "table" and it.type == "builtin" and type(it.ref) == "string"
                    and #it.ref <= 64 and it.ref:match("^[%w_:%-]+$") ~= nil and hexId(it.id)
                if builtin then
                    -- one of GZreader's own pages (the store's papers only): known by its id here, drawn by the Kindle
                    local group = type(it.group) == "string" and it.group:gsub("%c", " "):sub(1, 60) or nil
                    pack.items[#pack.items + 1] = { id = it.id, name = type(it.name) == "string" and it.name:gsub("%c", " "):sub(1, 60) or "",
                        type = "builtin", ref = it.ref, tags = paperTags(it.tags), w = 1113, h = 1440, group = known[group] and group or nil }
                elseif w and h and w > 0 and h > 0 and w <= self.max_side and h <= self.max_side and hexId(it.id)
                        and (self.types[it.type] or (self.max_book and it.type == "pdf" and hexId(it.tile))) then
                    local group = type(it.group) == "string" and it.group:gsub("%c", " "):sub(1, 60) or nil
                    local item = { id = it.id, name = type(it.name) == "string" and it.name:gsub("%c", " "):sub(1, 60) or "",
                        type = it.type, w = w, h = h, tile = hexId(it.tile) and it.tile or nil, group = known[group] and group or nil }
                    for k, v in pairs(Packs.extras(it)) do item[k] = v end
                    if self.kind == "papers" then item.tags = paperTags(it.tags) end
                    pack.items[#pack.items + 1] = item
                end
            end
            out.packs[#out.packs + 1] = pack
        end
    end
    return out
end

--- The packs downloaded to this Kindle: { packs = { … } } (never nil).
function Packs:installed()
    if self._installed then return self._installed end
    local dir = self:dir()
    local f = dir and io.open(dir .. "/packs.json", "rb")
    local text = f and f:read("*a")
    if f then f:close() end
    local ok, data = pcall(JSON.decode, text or "")
    self._installed = ok and self:parse(data) or { packs = {} }
    return self._installed
end

--- The packs were written by another process (a background one): read again.
function Packs:forget() self._installed = nil end

--- Picture `item`'s file on the Kindle; its tile's (nil without one).
function Packs:fileOf(item) return self:dir() .. "/files/" .. item.id .. "." .. item.type end
function Packs:tileOf(item) return item.tile and (self:dir() .. "/files/" .. item.tile .. ".png") or nil end

--- Writes the list of downloaded packs, and removes pictures no pack has any more.
function Packs:setInstalled(list)
    local dir = self:dir()
    local out = { version = 1, rev = list.rev, packs = JSON.list({}) }
    local used = {}
    for _i, p in ipairs(list.packs or {}) do
        local items = JSON.list({})
        for _k, it in ipairs(p.items) do
            items[#items + 1] = { id = it.id, name = it.name, type = it.type, w = it.w, h = it.h, tile = it.tile, group = it.group, ref = it.ref,
                tall = it.tall, season = it.season and JSON.list({ it.season[1], it.season[2], it.season[3], it.season[4] }) or nil,
                when = it.when, key = it.key, tags = it.tags }
            used[it.id .. "." .. it.type] = true
            if it.tile then used[it.tile .. ".png"] = true end
        end
        out.packs[#out.packs + 1] = { slug = p.slug, name = p.name, tint = p.tint, edge = p.edge, groups = p.groups and JSON.list(p.groups) or nil,
            items = items, tags = p.tags }
    end
    local f = io.open(dir .. "/packs.json.part", "wb")
    if not f then return false end
    f:write(JSON.encode(out))
    f:close()
    os.rename(dir .. "/packs.json.part", dir .. "/packs.json")
    for name in lfs.dir(dir .. "/files") do
        if name ~= "." and name ~= ".." and not used[name] then os.remove(dir .. "/files/" .. name) end
    end
    self._installed = nil
    return true
end

--- Whether pack `pack` (from a fetched list) is on this Kindle as it is there:
--- "same", "changed" (another name, other pictures or another order), or nil (not here).
function Packs:state(pack)
    for _i, p in ipairs(self:installed().packs) do
        if p.slug == pack.slug then
            if p.name ~= pack.name or p.tags ~= pack.tags or #p.items ~= #pack.items then return "changed" end
            if table.concat(p.groups or {}, "\0") ~= table.concat(pack.groups or {}, "\0") then return "changed" end
            for k, it in ipairs(pack.items) do
                if p.items[k].id ~= it.id or p.items[k].name ~= it.name or p.items[k].group ~= it.group or p.items[k].ref ~= it.ref
                        or p.items[k].tags ~= it.tags or p.items[k].tile ~= it.tile or p.items[k].tall ~= it.tall or p.items[k].when ~= it.when
                        or table.concat(p.items[k].season or {}, ",") ~= table.concat(it.season or {}, ",") then return "changed" end
            end
            return "same"
        end
    end
end

--- Whether `data` is a picture of type `kind` (png, jpg), by its first bytes.
function Packs.looksLike(kind, data)
    local magic = Packs.MAGIC[kind]
    return type(data) == "string" and magic ~= nil and data:sub(1, #magic) == magic
end

--- How packs are fetched from GZreader's site: fetch(path, max) -> HTTP code
--- (nil: no answer), the body, whether it was too big. `path`: "index.json" or "files/<id>.<type>".
function Packs:siteFetcher()
    local base = self:site()
    return function(path, max)
        local Api = require("gzreader_api")
        local parts, got, over = {}, 0, false
        local sink = ltn12.sink.table(parts)
        local function capped(chunk, err)
            if chunk then
                got = got + #chunk
                if got > max then over = true; return nil, "too big" end
            end
            return sink(chunk, err)
        end
        local code = Api.rawRequest("GET", base .. "/" .. path, { headers = { Accept = "image/png, image/jpeg, application/json" },
            sink = capped, timeouts = { 10, 30 } })
        return code, table.concat(parts), over
    end
end

--- Whether this Kindle's packs come from a hub (it's joined to one), not from GZreader's site.
function Packs.fromHub(plugin)
    local ok, Hub = pcall(require, "gzreader_hub")
    return ok and plugin ~= nil and Hub.connected(plugin) and true or false
end

--- How packs are fetched from the hub this Kindle is joined to (each request
--- signed, each answer checked to be the hub's: gzreader_hub.lua).
function Packs:hubFetcher(plugin)
    local Hub = require("gzreader_hub")
    local st = plugin.store.hub
    local server, who = st.server, { id = st.id, token = st.token }
    local kind = self.kind
    return function(path, max)
        local code, _, text = Hub.request("GET", server, "/api/v1/" .. kind .. "/" .. path, nil, who, path:match("%.pdf$") and 120 or nil)
        if type(code) ~= "number" then return nil, "", false end
        text = type(text) == "string" and text or ""
        return code, text, #text > max
    end
end

--- The fetcher this Kindle uses: its hub's when it's joined to one, else the site's.
function Packs:fetcher(plugin)
    if Packs.fromHub(plugin) then return self:hubFetcher(plugin) end
    return self:siteFetcher()
end

--- The packs there are to download: the checked list, or nil, err.
--- (In a background process or with Wi-Fi up: it waits for the answer.)
function Packs:fetchList(fetch)
    local code, text, over = fetch("index.json", Packs.MAX_LIST_BYTES)
    if over then return nil, "too_big" end
    if type(code) ~= "number" then return nil, "unreachable" end
    if code ~= 200 then return nil, "http_" .. code end
    local ok, data = pcall(JSON.decode, type(text) == "string" and text or "")
    local list = ok and self:parse(data) or nil
    if not list then return nil, "bad_list" end
    return list
end

--- Fetches file `id`.`kind` unless it's here: kept only when it's a picture of
--- its type and its SHA-256 starts with its id. Returns true, or false, err.
--- (`into`: another folder to keep it in: the hub's sleep pictures, gzreader_wallsync.lua.)
function Packs:fetchOne(fetch, id, kind, max, into)
    local path = (into or (self:dir() .. "/files")) .. "/" .. id .. "." .. kind
    if lfs.attributes(path, "mode") == "file" then return true end
    local code, data, over = fetch("files/" .. id .. "." .. kind, max)
    if over then return false, "too_big" end
    if type(code) ~= "number" then return false, "unreachable" end
    if code ~= 200 then return false, "http_" .. code end
    if not Packs.looksLike(kind, data) then return false, "not_a_picture" end
    local ok, sum = pcall(function() local S = require("gzreader_spake"); return S.hex(S.sha256(data)) end)
    if not ok or sum:sub(1, 16) ~= id then return false, "not_the_file" end
    local fh = io.open(path .. ".part", "wb")
    if not fh then return false, "write" end
    local written = fh:write(data)
    if not fh:close() or not written or not os.rename(path .. ".part", path) then
        os.remove(path .. ".part")
        return false, "write"
    end
    return true
end

--- Fetches a pack's picture `item` (and its tile) unless they're here.
function Packs:fetchFile(fetch, item)
    if item.type == "builtin" then return true end -- (one of GZreader's own pages: the Kindle draws it, nothing to fetch)
    local ok, err = self:fetchOne(fetch, item.id, item.type, item.type == "pdf" and self.max_book or self.max_file)
    if not ok then return false, err end
    if item.tile then return self:fetchOne(fetch, item.tile, "png", Packs.MAX_TILE_BYTES) end
    return true
end

--- Downloads `pack` (one of a fetched list's): its pictures that aren't here
--- yet, then it's among this Kindle's packs (in its old place when it was
--- here before). Returns true, or false, err (nothing changed then).
function Packs:install(fetch, pack)
    for _i, it in ipairs(pack.items) do
        local ok, err = self:fetchFile(fetch, it)
        if not ok then
            Log.info(self.kind .. ": pack", pack.slug, "not downloaded:", err)
            return false, err
        end
    end
    local packs, placed = {}, false
    for _i, p in ipairs(self:installed().packs) do
        if p.slug == pack.slug then packs[#packs + 1] = pack; placed = true else packs[#packs + 1] = p end
    end
    if not placed then packs[#packs + 1] = pack end
    if not self:setInstalled({ rev = self:installed().rev, packs = packs }) then return false, "write" end
    Log.info(self.kind .. ": pack", pack.slug, "downloaded,", #pack.items, "pictures")
    return true
end

--- Takes pack `slug` off this Kindle (its pictures too, unless another pack has them).
function Packs:remove(slug)
    local packs = {}
    for _i, p in ipairs(self:installed().packs) do
        if p.slug ~= slug then packs[#packs + 1] = p end
    end
    Log.info(self.kind .. ": pack", slug, "removed")
    return self:setInstalled({ rev = self:installed().rev, packs = packs })
end

--- Brings the packs downloaded to this Kindle up to date with the ones
--- `fetch` lists (a hub's): each one the list has is made as it is there, in
--- the list's order; one the list doesn't have is taken off. Packs of the
--- list that aren't on this Kindle are left to be downloaded by hand.
--- Returns true, the list's rev, how many packs are here; or false, err.
function Packs:syncFrom(fetch)
    local list, err = self:fetchList(fetch)
    if not list then return false, err end
    local here = {}
    for _i, p in ipairs(self:installed().packs) do here[p.slug] = true end
    local keep = {}
    for _i, pack in ipairs(list.packs) do
        if here[pack.slug] then
            for _k, it in ipairs(pack.items) do
                local ok, ferr = self:fetchFile(fetch, it)
                if not ok then return false, ferr end
            end
            keep[#keep + 1] = pack
        end
    end
    if not self:setInstalled({ rev = list.rev, packs = keep }) then return false, "write" end
    return true, list.rev or 0, #keep
end

--- This Kindle's downloaded packs brought up to date with the hub's, in the
--- background (a check-in said the hub's changed: `rev`). on_done(ok, err).
function Packs:syncHub(plugin, on_done)
    local function finish(ok, err) if on_done then on_done(ok, err) end end
    if not Packs.fromHub(plugin) then return finish(false, "not_connected") end
    if self.hub_busy then return finish(false, "busy") end
    self.hub_busy = true
    local token = plugin.store.hub.token
    local fetch = self:hubFetcher(plugin)
    local kind = self.kind
    require("gzreader_async").run({ hub = true }, function() return self:syncFrom(fetch) end, function(ok, rev, count)
        self.hub_busy = nil
        self:forget()
        local st = plugin.store.hub
        if ok ~= true or type(st) ~= "table" or st.token ~= token then
            Log.info(kind .. ": the hub's packs not fetched:", tostring(rev or "unreachable"))
            return finish(false, ok == false and rev or "unreachable")
        end
        st[kind .. "_rev"] = tonumber(rev) or 0
        plugin:saveSoon()
        Log.info(kind .. ": up to date with the hub,", tostring(count), "packs here")
        finish(true)
    end, "hub " .. kind)
end

return Packs
