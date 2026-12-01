--[[--
Backing a Kindle up to the device hub, and taking a backup back.

What's in a backup (`PARTS`): GZreader's own state (game progress, its settings, lists, the daily paper's…), KOReader's
settings, the reading statistics and the vocabulary builder. Not notes, drawings or highlights: their services keep them.
Not this Kindle's sign-ins, its place on the hub or its calendar links (gzreader_secrets.lua's PATHS, `hub`,
`calendar_feeds`): a backup taken onto another Kindle leaves that one's own.

It's packed, compressed (zstd, when KOReader has it) and sealed on the Kindle under its person's vault key
(AES-256-GCM, label "gzhub:backup:<person>"): the hub keeps it but can't open it, and only a Kindle of the same person,
which the hub has handed that key, can take it. All of it is done in a background process (gzreader_async), so the
screen never waits; a backup bigger than the memory left allows leaves out the reading statistics and says so.

Automatic backups: Off, Every day or Every week, set here or at the hub (both ways, like the device's name); due when
the hub says this Kindle's last one is that old, and made only when no book is open. "Back up now" from the hub's page
is an action (gzreader_hubactions.lua).

Taking one: the backup's parts are written, KOReader's settings and GZreader's state merged in (what's this Kindle's own
stays), and GZreader restarts.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Backup = {
    MAGIC = "GZB1",
    EVERY = { off = 0, day = 86400, week = 7 * 86400 },
    SLACK = 3600,        -- (due an hour early: a daily one doesn't creep later each day)
    MAX = 24 * 1024 * 1024, -- bytes packed at most (less when memory is short)
    WAIT = 120,          -- seconds between looks while an automatic one waits for no book to be open
    -- what's kept apart from a backup, and kept as it is on the Kindle that takes one
    KEEP_HERE = { "hub", "calendar_feeds", "save_seq" },
}

local function Hub() return require("gzreader_hub") end
local function S() return require("gzreader_spake") end
local function Json() return require("gzreader_json") end

local function settingsDir() return require("datastorage"):getSettingsDir() end

Backup.FILES = {
    statistics = function() return settingsDir() .. "/statistics.sqlite3" end,
    vocabulary = function() return settingsDir() .. "/vocabulary_builder.sqlite3" end,
}

local function readFile(path)
    local f = path and io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function copy(v, depth)
    if type(v) ~= "table" or (depth or 0) > 60 then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x, (depth or 0) + 1) end
    return out
end

--- GZreader's state as a backup keeps it: without this Kindle's sign-ins, its place on the hub, its calendar links.
function Backup.stateOf(store)
    local out = copy(store or {})
    for _i, key in ipairs(Backup.KEEP_HERE) do out[key] = nil end
    for _i, path in ipairs(require("gzreader_secrets").PATHS) do
        local t = out
        for i = 1, #path - 1 do t = type(t) == "table" and t[path[i]] or nil end
        if type(t) == "table" then t[path[#path]] = nil end
    end
    return out
end

local function memoryLeft()
    local f = io.open("/proc/meminfo", "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    local kb = tonumber(s:match("MemAvailable:%s*(%d+)")) or tonumber(s:match("MemFree:%s*(%d+)"))
    return kb and kb * 1024 or nil
end

--- How big a backup may be here: MAX, or a sixth of the memory left (packing, compressing, sealing and sending each
--- hold a copy).
function Backup.limit()
    local left = memoryLeft()
    return left and math.min(Backup.MAX, math.floor(left / 6)) or Backup.MAX
end

local function compress(s)
    local ok, out = pcall(function()
        local zstd, ffi = require("ffi/zstd"), require("ffi")
        local buf, len = zstd.zstd_compress(s, #s)
        local got = ffi.string(buf, len)
        ffi.C.free(buf)
        return got
    end)
    return ok and out or nil
end

local function uncompress(s)
    local ok, out = pcall(function()
        local zstd, ffi = require("ffi/zstd"), require("ffi")
        local buf, len = zstd.zstd_uncompress(s, #s)
        local got = ffi.string(buf, len)
        ffi.C.free(buf)
        return got
    end)
    return ok and out or nil
end

local function b64(s)
    local ok, mime = pcall(require, "mime")
    if ok and mime and mime.b64 then return (mime.b64(s)) end
    local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    return ((s:gsub(".", function(x)
        local r, b = "", x:byte()
        for i = 8, 1, -1 do r = r .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and "1" or "0") end
        return r
    end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
        if #x < 6 then return "" end
        local c = 0
        for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0) end
        return chars:sub(c + 1, c + 1)
    end) .. ({ "", "==", "=" })[#s % 3 + 1])
end

local function unb64(s)
    local ok, mime = pcall(require, "mime")
    if ok and mime and mime.unb64 then return (mime.unb64(s)) end
    local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    s = s:gsub("[^" .. chars .. "=]", "")
    return (s:gsub(".", function(x)
        if x == "=" then return "" end
        local r, f = "", (chars:find(x, 1, true) - 1)
        for i = 6, 1, -1 do r = r .. (f % 2 ^ i - f % 2 ^ (i - 1) > 0 and "1" or "0") end
        return r
    end):gsub("%d%d%d?%d?%d?%d?%d?%d?", function(x)
        if #x ~= 8 then return "" end
        local c = 0
        for i = 1, 8 do c = c + (x:sub(i, i) == "1" and 2 ^ (8 - i) or 0) end
        return string.char(c)
    end))
end
Backup.b64, Backup.unb64 = b64, unb64

--- The backup's plain bytes: "GZB1" .. "Z" (compressed) or "P" .. the rest, where the rest is a JSON header line, then
--- each part's bytes in the header's order. Returns bytes, the parts' names, and what was left out (or nil, why).
function Backup.pack(plugin, limit)
    limit = limit or Backup.limit()
    local Sync = require("gzreader_hubsync")
    local model = select(2, pcall(function() return require("gzreader_copy").modelName() end))
    local parts, blobs, left_out, total = {}, {}, {}, 0
    local function add(name, bytes)
        if not bytes then return end
        if total + #bytes > limit then left_out[#left_out + 1] = name; return end
        parts[#parts + 1] = { name = name, size = #bytes }
        blobs[#blobs + 1] = bytes
        total = total + #bytes
    end
    add("state", Json().encode(Sync.pack(Backup.stateOf(plugin.store))))
    local okg, settings = pcall(function() return G_reader_settings.data end)
    if okg and type(settings) == "table" then add("settings", Json().encode(Sync.pack(settings))) end
    add("vocabulary", readFile(Backup.FILES.vocabulary()))
    add("statistics", readFile(Backup.FILES.statistics()))
    if #parts == 0 then return nil, "nothing" end
    local header = Json().encode({ v = 1, model = type(model) == "string" and model or nil, device = Hub().name(plugin),
        version = require("gzreader_update").currentVersion(), parts = parts })
    local body = header .. "\n" .. table.concat(blobs)
    blobs = nil -- luacheck: ignore
    local small = compress(body)
    local names = {}
    for i, p in ipairs(parts) do names[i] = p.name end
    return Backup.MAGIC .. (small and ("Z" .. small) or ("P" .. body)), names, left_out
end

--- The other way: { header, parts = { name = bytes } }, or nil.
function Backup.unpack(bytes)
    if type(bytes) ~= "string" or bytes:sub(1, 4) ~= Backup.MAGIC then return nil end
    local how, rest = bytes:sub(5, 5), bytes:sub(6)
    if how == "Z" then rest = uncompress(rest) elseif how ~= "P" then return nil end
    if not rest then return nil end
    local line_end = rest:find("\n", 1, true)
    if not line_end then return nil end
    local ok, header = pcall(Json().decode, rest:sub(1, line_end - 1))
    if not ok or type(header) ~= "table" or type(header.parts) ~= "table" then return nil end
    local out, at = {}, line_end + 1
    for _i, p in ipairs(header.parts) do
        local size = tonumber(p.size) or 0
        out[p.name] = rest:sub(at, at + size - 1)
        at = at + size
    end
    return { header = header, parts = out }
end

local function label(person) return "gzhub:backup:" .. tostring(person) end

--- Make one and send it, in the background. `kind`: "auto", "asked" (from the hub) or "device". done(ok, note).
function Backup.make(plugin, kind, done)
    done = done or function() end
    local H = Hub()
    if not H.connected(plugin) then return done(false, "not connected to a hub") end
    local key, person = H.vaultKey(plugin)
    if not key then return done(false, "this Kindle hasn't been handed its key yet") end
    if Backup.busy then return done(false, "a backup is on its way already") end
    Backup.busy = true
    local st = plugin.store.hub
    local server, who = st.server, { id = st.id, token = st.token }
    Log.info("hub: backing up to the hub (" .. tostring(kind) .. ")")
    require("gzreader_async").run({ hub = true }, function()
        local bytes, names, left_out = Backup.pack(plugin)
        if not bytes then return nil, names end
        local sealed = b64(S().sealRaw(key, bytes, label(person)))
        bytes = nil -- luacheck: ignore
        local timeout = 30 + math.floor(#sealed / (100 * 1024))
        local status, data = H.request("POST", server, "/api/v1/backups", { sealed = sealed, kind = kind, what = require("gzreader_json").list(names) }, who, timeout)
        return status, data, left_out
    end, function(status, data, left_out)
        Backup.busy = false
        if status == 200 and type(data) == "table" then
            st.backup_at = os.time()
            plugin:saveSoon()
            local note = T(_("backed up (%1)"), require("gzreader_storage").size(tonumber(data.size) or 0))
            if type(left_out) == "table" and #left_out > 0 then
                note = note .. "; " .. T(_("left out: %1 (too big for the memory left)"), table.concat(left_out, ", "))
            end
            Log.info("hub: backup sent:", note)
            return done(true, note)
        end
        local why = type(data) == "table" and data.error or data
        Log.warn("hub: backup not sent:", tostring(status), tostring(why))
        done(false, why == "too_big" and _("too big for the hub (HUB_BACKUP_MAX_MB)") or why == "no_key" and _("the hub says this Kindle has no key")
            or why == "nothing" and _("nothing to back up") or T(_("didn't reach the hub (%1)"), tostring(why or status)))
    end, "hub backup")
end

---------------------------------------------------------------- automatic

--- How often, here: "off", "day" or "week" (both ways with the hub, like the name).
function Backup.every()
    local v = G_reader_settings:readSetting("gzreader_hub_backup_every")
    return Backup.EVERY[v] and v or "off"
end

function Backup.setEvery(plugin, every, from_hub)
    if not Backup.EVERY[every] or every == Backup.every() then return end
    G_reader_settings:saveSetting("gzreader_hub_backup_every", every)
    local st = plugin.store.hub
    if type(st) == "table" and not from_hub then
        st.changed = type(st.changed) == "table" and st.changed or {}
        st.changed.backup_every = true
        plugin:saveSoon()
    end
    Log.info("hub: automatic backups", every, from_hub and "(set by the hub)" or "")
end

--- A check-in's answer: is one due? (`ago`: seconds since this Kindle's last, by the hub; nil: none yet)
function Backup.due(ago, every)
    local gap = Backup.EVERY[every or Backup.every()] or 0
    if gap == 0 then return false end
    return ago == nil or tonumber(ago) >= gap - Backup.SLACK
end

--- One when no book is open (a book's statistics are written as it closes), looking every WAIT seconds.
function Backup.soon(plugin)
    if Backup.waiting then return end
    Backup.waiting = true
    local function look()
        if require("apps/reader/readerui").instance or Backup.busy then return UIManager:scheduleIn(Backup.WAIT, look) end
        Backup.waiting = nil
        Backup.make(plugin, "auto")
    end
    look()
end

---------------------------------------------------------------- taking one

--- The person's backups the hub has (from all their Kindles). done(list) or done(nil, why).
function Backup.list(plugin, done)
    local H = Hub()
    local st = plugin.store.hub
    require("gzreader_async").run({ hub = true }, function()
        return H.request("GET", st.server, "/api/v1/backups", nil, { id = st.id, token = st.token })
    end, function(status, data)
        if status == 200 and type(data) == "table" and type(data.backups) == "table" then return done(data.backups) end
        done(nil, type(data) == "table" and data.error or data)
    end, "hub backups")
end

--- Write what a backup holds onto this Kindle (the files beside their places, put in place by `finish`), and return
--- what's to be merged in the main process: { state = table, settings = table, same_model = bool }, or nil, why.
function Backup.stage(got, model)
    local out = { files = {} }
    for name, path_of in pairs(Backup.FILES) do
        local bytes = got.parts[name]
        if bytes and #bytes > 0 then
            local path = path_of() .. ".from-backup"
            local f = io.open(path, "wb")
            if not f then return nil, "couldn't write " .. name end
            f:write(bytes)
            f:close()
            out.files[name] = path
        end
    end
    local Sync = require("gzreader_hubsync")
    for _i, name in ipairs({ "state", "settings" }) do
        if got.parts[name] then
            local ok, v = pcall(Json().decode, got.parts[name])
            out[name] = ok and Sync.unpack(v) or nil
        end
    end
    out.same_model = type(got.header.model) == "string" and got.header.model == model
    return out
end

--- In the main process: the state and settings merged in, the files put in place. Returns what was taken.
function Backup.apply(plugin, staged)
    local taken = {}
    if type(staged.state) == "table" then
        local store = plugin.store
        local keep = {}
        for _i, key in ipairs(Backup.KEEP_HERE) do keep[key] = store[key] end
        local secrets = {}
        for _i, path in ipairs(require("gzreader_secrets").PATHS) do
            local t = store
            for i = 1, #path - 1 do t = type(t) == "table" and t[path[i]] or nil end
            if type(t) == "table" and t[path[#path]] ~= nil then secrets[#secrets + 1] = { path, t[path[#path]] } end
        end
        for k in pairs(store) do store[k] = nil end
        for k, v in pairs(staged.state) do store[k] = v end
        for key, v in pairs(keep) do store[key] = v end
        for _i, s in ipairs(secrets) do
            local t = store
            for i = 1, #s[1] - 1 do
                if type(t[s[1][i]]) ~= "table" then t[s[1][i]] = {} end
                t = t[s[1][i]]
            end
            t[s[1][#s[1]]] = s[2]
        end
        taken[#taken + 1] = "state"
    end
    if type(staged.settings) == "table" then
        for k, v in pairs(staged.settings) do
            -- (from another model only GZreader's own: the screen, the light and the like are this Kindle's)
            if staged.same_model or (type(k) == "string" and k:match("^gzreader_")) then G_reader_settings:saveSetting(k, v) end
        end
        if G_reader_settings.flush then G_reader_settings:flush() end
        taken[#taken + 1] = staged.same_model and "settings" or "gzreader settings"
    end
    for name, path in pairs(staged.files or {}) do
        local final = Backup.FILES[name]()
        os.rename(final, final .. ".before-backup")
        if os.rename(path, final) then taken[#taken + 1] = name else os.rename(final .. ".before-backup", final) end
    end
    plugin:save()
    return taken
end

--- Take backup `id` (from Backup.list) onto this Kindle; GZreader restarts. done(false, why) when it couldn't.
function Backup.take(plugin, id, done)
    done = done or function() end
    local H = Hub()
    local key, person = H.vaultKey(plugin)
    if not key then return done(false, _("This Kindle hasn't been handed its key yet: unlock the padlock on the hub's page.")) end
    local st = plugin.store.hub
    local who = { id = st.id, token = st.token }
    local model = select(2, pcall(function() return require("gzreader_copy").modelName() end))
    require("gzreader_async").run({ hub = true }, function()
        local status, data = H.request("GET", st.server, "/api/v1/backups/" .. tostring(id), nil, who, 120)
        if status ~= 200 or type(data) ~= "table" or type(data.sealed) ~= "string" then return nil, "unreachable" end
        local bytes = S().openRaw(key, unb64(data.sealed), label(person))
        if not bytes then return nil, "unopened" end
        local got = Backup.unpack(bytes)
        if not got then return nil, "unopened" end
        local staged, why = Backup.stage(got, model)
        if not staged then return nil, why end
        H.request("POST", st.server, "/api/v1/backups/" .. tostring(id) .. "/taken", { taken = true }, who)
        return staged
    end, function(staged, why)
        if type(staged) ~= "table" then
            Log.warn("hub: backup", id, "not taken:", tostring(why))
            return done(false, why == "unopened" and _("This backup couldn't be opened: it was sealed with another key (made before the person's key was changed?).")
                or _("Couldn't get the backup from the hub."))
        end
        local taken = Backup.apply(plugin, staged)
        Log.info("hub: backup", id, "taken:", table.concat(taken, ", "))
        done(true, taken)
        UIManager:show(require("ui/widget/infomessage"):new{ text = _("Backup taken. Restarting GZreader…"), timeout = 2 })
        UIManager:scheduleIn(2, function() UIManager:restartKOReader() end)
    end, "hub backup take")
end

---------------------------------------------------------------- settings rows

local function info(text, timeout) UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout }) end

local function ago(seconds)
    seconds = tonumber(seconds) or 0
    if seconds < 3600 then return T(_("%1 min ago"), math.max(1, math.floor(seconds / 60))) end
    if seconds < 86400 then return T(_("%1 h ago"), math.floor(seconds / 3600)) end
    return T(_("%1 days ago"), math.floor(seconds / 86400))
end

--- Settings → Device hub → Backups.
function Backup.settingsItems(plugin)
    local names = { off = _("Off"), day = _("Every day"), week = _("Every week") }
    local items = {}
    for _i, every in ipairs({ "off", "day", "week" }) do
        items[#items + 1] = {
            text = names[every],
            radio = true,
            checked_func = function() return Backup.every() == every end,
            callback = function() Backup.setEvery(plugin, every) end,
        }
    end
    items[#items].separator = true
    items[#items + 1] = {
        text = _("Back up now"),
        keep_menu_open = true,
        callback = function()
            require("gzreader_net").run(function()
                info(_("Backing up to the hub…"), 2)
                Backup.make(plugin, "device", function(ok, note) info(ok and T(_("Backed up to the hub: %1."), note) or T(_("Not backed up: %1."), note)) end)
            end, { reason = "the hub" })
        end,
    }
    items[#items + 1] = {
        text = _("Take a backup…"),
        keep_menu_open = true,
        callback = function()
            require("gzreader_net").run(function()
                Backup.list(plugin, function(list)
                    if not list or #list == 0 then return info(list and _("The hub has no backups of your Kindles yet.") or _("Couldn't reach the hub.")) end
                    local ButtonDialog = require("ui/widget/buttondialog")
                    local dialog
                    local buttons = {}
                    for _j, b in ipairs(list) do
                        buttons[#buttons + 1] = { { text = T(_("%1 · %2 · %3"), b.device or "?", ago(b.ago), require("gzreader_storage").size(tonumber(b.size) or 0)), callback = function()
                            UIManager:close(dialog)
                            UIManager:show(require("ui/widget/confirmbox"):new{
                                text = T(_("Take the backup of %1 from %2?\n\nGZreader's settings and game progress, KOReader's settings (from another model only GZreader's own), the reading statistics and the vocabulary builder here are replaced by the backup's. This Kindle's sign-ins and its place on the hub stay. GZreader restarts."), b.device or "?", ago(b.ago)),
                                ok_text = _("Take it"),
                                ok_callback = function() Backup.take(plugin, b.id, function(ok, why) if not ok then info(why) end end) end,
                            })
                        end } }
                    end
                    buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
                    dialog = ButtonDialog:new{ title = _("Backups of your Kindles at the hub"), buttons = buttons }
                    UIManager:show(dialog)
                end)
            end, { reason = "the hub" })
        end,
    }
    items[#items + 1] = {
        text = _("About backups"),
        keep_menu_open = true,
        callback = function()
            info(_("A backup holds GZreader's settings and game progress, KOReader's settings, your reading statistics and the vocabulary builder. Not your notes, drawings or highlights: their services keep them. Not this Kindle's sign-ins or its place on the hub.\n\nIt's sealed on this Kindle with your key before it leaves: the hub keeps it but can't open it, and only your own Kindles can take it. The hub keeps the last few of each Kindle, also after one is removed, so a new Kindle can take an old one's."))
        end,
    }
    return items
end

return Backup
