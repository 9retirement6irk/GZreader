--[[--
The device hub (hub/ in the repository; the wiki's Device hub page): a small
server of the owner's own that every GZreader of a household checks in to.

Joining: the hub's portal gives a one-time code; with the hub's address and
that code the device asks to join (`Hub.connect`) and gets a token of its
own, kept with the other sign-ins (gzreader_secrets.lua: `hub.token`),
never logged.

Checking in (`Hub.checkin`): at most every CHECK_EVERY, in the background:
when Wi-Fi comes up; every CHECK_EVERY while awake with Wi-Fi on; and at
start and on waking, Wi-Fi turned on for it (quietly; not when Wi-Fi is set
to Off) when the last check-in is over STALE_AFTER old (`Hub.onWake`). Before
2026-12-18 it was only when Wi-Fi came up, so a Kindle on Home with Wi-Fi
off, or one the Kindle itself kept connected, could go days without one. The device says how it is: its name, model,
GZreader version, battery, which accounts are connected (the service, the
server and the user name: never a password, key, token or calendar link),
and the "Install updates automatically" switch. The hub answers with the
name and the switch as they should be. Whatever was changed here since the
last check-in (`store.hub.changed`) the hub takes; for the rest the hub's
value is applied here. No clocks are compared: a Kindle's can be years off.

Sign-ins from the hub (the hub's Credentials page; gzreader_hubvault.lua):
the device makes a key pair at joining and sends the public key. A manager
keeps a person's sign-ins at the hub, sealed so that the hub can't read
them; a check-in's answer says when there's something newer
(`vault = { rev, key }`), and the device then fetches the sealed sign-ins,
opens them with its private key and signs in to each service exactly as
if they had been typed (`Hub.signIn`). Never while a book is open. What's
opened is used at once and kept nowhere but in each service's own sign-in.

The game board and the daily paper's settings are the same on all of a
person's devices too (`state` in the check-in: gzreader_hubsync.lua).

The daily paper (the hub's Daily paper page): whether it's on, which of
GZreader's own feeds are ticked and the person's own feeds are the same on
all of a person's devices. Each check-in carries `paper = { rev, state? }`:
the state goes along when it was changed here since the last check-in (the
hub takes it) or when this device has never had the hub's (the hub takes it
only if it has none). The hub answers `paper = { rev, state? }`, with its
state when this device should take it. The person's own feeds (whose
addresses can carry a key) travel apart from that, as `paper.feeds`: a list
sealed under the person's vault key, which the hub keeps but can't read,
with a `feeds_rev` of its own. A device sends and takes them only once it
holds that key (`store.hub.box`, from the check-in's answer). Feed
addresses are never logged.

store.hub = { server, token, id, name, owner, at (last check-in),
              paper_rev (the hub's paper this device has), paper_seen (what the paper here looked like then: a digest),
              feeds_rev, feeds_seen (the same for the person's own feeds),
              box = { epk, wrapped, person } (this device's sealed copy of its person's vault key),
              changed = { name = true, auto_update = true },
              priv, pub (this device's key pair; priv is a secret),
              vault_off (don't take sign-ins from the hub),
              wifi_key, wifi_seen, wifi_here, wifi_rev, wifi_house, wifi_off, wifi_at (the Wi-Fi networks every Kindle of the hub shares: gzreader_hubwifi.lua),
              vault = { rev, done = { [service] = rev }, failed = { [service] = rev },
                        has = { [service] = true } (the hub keeps one: as last seen),
                        links = { [address] = true } (calendar links here that are on the hub's list) } }

Sending sign-ins to the hub (`Hub.sendSignIns`; Settings → Device hub →
Send sign-ins to the hub): a device that has been handed its person's key
seals its own sign-ins for the ticked services under that key and posts
them (`POST /api/v1/vault/item`). The hub keeps them for the person's other
devices and still can't read them.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Hub = {
    CHECK_EVERY = 30 * 60,
    STALE_AFTER = 6 * 3600, -- (at start and on waking: Wi-Fi turned on just to check in, past this)
    NAME_LIMIT = 60,
    VAULT_RETRY = 60, -- a book is open: look again this often (seconds)
    -- Sign-ins this device can send to the hub (Books with Grimmory isn't one: its password isn't kept here).
    SENDABLE = { "bookorbit", "memos", "immich", "mealie", "homeassistant", "caldav", "calendar_links", "ai_claude", "ai_openai", "plex", "musicassistant", "pinepods" },
    -- A sign-in's service at the hub -> what it's called here.
    SERVICE_NAMES = { grimmory = _("Books"), bookorbit = _("Books"), memos = _("Notes"), immich = _("Photos"),
        mealie = _("Recipes"), homeassistant = _("House"), caldav = _("Calendar"),
        ai_claude = _("AI (Claude)"), ai_openai = _("AI (online service)"), calendar_links = _("Calendar links"), plex = _("Music (Plex)"), musicassistant = _("Speakers (Music Assistant)"),
        pinepods = _("Podcasts (PinePods)") },
    -- Which part of GZreader a sign-in kept at the hub looks after (for "Managed by your hub").
    AREAS = { grimmory = "books", bookorbit = "books", memos = "notes", immich = "photos", mealie = "recipes", homeassistant = "house",
        caldav = "calendar", ai_claude = "ai", ai_openai = "ai", plex = "music", pinepods = "podcasts" },
}

local function store(plugin) return type(plugin.store.hub) == "table" and plugin.store.hub or {} end
local paperReport -- (below, with the daily paper)

function Hub.connected(plugin)
    local st = store(plugin)
    return st.server ~= nil and st.token ~= nil
end

--- The hub's address as typed or pasted: scheme://host[:port][/path], or
--- nil. No scheme typed: https://. A path is kept (a hub under /hub).
function Hub.normalizeServer(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    local scheme = s:match("^(%a[%w+.-]*)://")
    if scheme and scheme:lower() ~= "http" and scheme:lower() ~= "https" then return nil end
    if not scheme then s = "https://" .. s end
    local base, path = s:match("^(%a+://[^/?#]+)([^?#]*)")
    if not base or base:match("://(.+)$"):find("[%s@]") then return nil end
    path = (path or ""):gsub("/+$", "")
    -- (a pasted portal page: its address without the page)
    path = path:gsub("/login$", ""):gsub("/setup$", ""):gsub("/devices/add$", "")
    return base .. path
end

--- A device name as kept: one line, at most NAME_LIMIT bytes; nil when empty.
function Hub.cleanName(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("%c+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    if #s > Hub.NAME_LIMIT then
        local next_byte = s:byte(Hub.NAME_LIMIT + 1)
        s = s:sub(1, Hub.NAME_LIMIT)
        -- (cut through the middle of a letter: that letter goes too)
        if next_byte >= 128 and next_byte < 192 then s = s:gsub("[\192-\255][\128-\191]*$", "") end
    end
    return s
end

--- The name this device goes by: the hub's, or the model with its id.
function Hub.name(plugin)
    local st = store(plugin)
    if type(st.name) == "string" and st.name ~= "" then return st.name end
    local ok, name = pcall(function() return require("gzreader_copy").deviceName(plugin) end)
    return ok and name or "GZreader"
end

local function host(server) return type(server) == "string" and (server:gsub("^%a+://", "")) or nil end
Hub.host = host

local function info(text, timeout)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout })
end

local function Net() return require("gzreader_net") end

--- Which accounts are connected, for the portal: { service, server, user,
--- host } each, and nothing that signs in anywhere.
function Hub.accounts(plugin)
    local s, out = plugin.store, {}
    local function add(service, server, user, address)
        out[#out + 1] = { service = service, server = server, user = user ~= nil and tostring(user) or nil,
            host = address and (host(address):gsub("/.*$", "")) or nil }
    end
    local okp, paired = pcall(function() return plugin.api and plugin.api:isPaired() end)
    if okp and paired then
        local okn, name = pcall(function() return plugin:serverName() end)
        add("books", okn and name or nil, s.username, s.server)
    end
    local t = s.memos
    if type(t) == "table" and t.server and t.token then add("notes", "Memos", t.user, t.server) end
    t = s.caldav
    if type(t) == "table" and t.server and t.username then add("calendar", "CalDAV", t.username, t.server) end
    t = s.immich
    if type(t) == "table" and t.server and t.key then add("photos", "Immich", t.user, t.server) end
    t = s.plex
    if type(t) == "table" and t.token then add("music", "Plex", t.username or t.user, nil) end
    t = s.homeassistant
    if type(t) == "table" and t.server and t.token then add("house", "Home Assistant", nil, t.server) end
    t = s.mealie
    if type(t) == "table" and t.server and t.token then add("recipes", "Mealie", t.name or t.username, t.server) end
    return out
end

local function battery()
    local ok, cap, charging = pcall(function()
        local powerd = require("device"):getPowerDevice()
        return powerd:getCapacity(), powerd:isCharging() == true
    end)
    if ok and type(cap) == "number" then return cap, charging end
    return nil, nil
end

local function autoUpdate() return require("gzreader_update").autoInstallEnabled() end

local function readFirst(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

--- How the device is, for its card on the hub: free storage, free memory, the firmware, how long it's been up, and the
--- last warning or error in its log (how long ago, not when: a Kindle's clock can be years off). Nothing secret: the
--- log line was redacted when it was written (gzreader_log.lua), and it's cut to 200 characters.
function Hub.health(plugin)
    local h = {}
    pcall(function()
        local dir = require("datastorage"):getDataDir()
        local du = require("util").diskUsage(dir)
        if type(du) == "table" and tonumber(du.available) and tonumber(du.total) then
            h.free, h.total = math.floor(tonumber(du.available)), math.floor(tonumber(du.total))
        end
    end)
    local meminfo = readFirst("/proc/meminfo") or ""
    local avail = tonumber(meminfo:match("MemAvailable:%s*(%d+)")) or tonumber(meminfo:match("MemFree:%s*(%d+)"))
    if avail then h.memory = math.floor(avail / 1024) end
    local firmware = (readFirst("/etc/prettyversion.txt") or ""):match("[^\n]+")
    if firmware then h.firmware = firmware:gsub("%s+", " "):gsub("^%s+", ""):sub(1, 60) end
    local up = tonumber((readFirst("/proc/uptime") or ""):match("^(%d+)"))
    if up then h.uptime = up end
    local p = Log.last_problem
    if type(p) == "table" and type(p.text) == "string" then
        h.problem = { level = p.level == "ERROR" and "error" or "warning", text = p.text:sub(1, 200), ago = math.max(0, os.time() - (p.at or os.time())) }
    end
    return h
end

local function Vault() return require("gzreader_hubvault") end

--- This device's public key (hex), making the key pair the first time; nil
--- when not joined or the device can't do the arithmetic.
function Hub.publicKey(plugin)
    if not Hub.connected(plugin) then return nil end
    local st = plugin.store.hub
    if type(st.priv) == "string" and type(st.pub) == "string" then return st.pub end
    local ok, priv, pub = pcall(function() return Vault().keypair() end)
    if not ok or not priv then return nil end
    st.priv, st.pub = priv, pub
    plugin:saveSoon()
    Log.info("hub: this device made its key pair")
    return pub
end

--- The key's short name, as the hub's Credentials page shows it.
function Hub.keyName(plugin)
    local pub = store(plugin).pub
    return pub and Vault().fingerprint(pub) or nil
end

--- What a check-in sends.
function Hub.report(plugin)
    local st = store(plugin)
    local Json = require("gzreader_json")
    local changed = {}
    for _i, key in ipairs({ "name", "auto_update", "backup_every" }) do
        if type(st.changed) == "table" and st.changed[key] then changed[#changed + 1] = key end
    end
    local paper, paper_changed = paperReport(plugin, st)
    for _i, key in ipairs(paper_changed) do changed[#changed + 1] = key end
    local cap, charging = battery()
    local ok, model = pcall(function() return require("gzreader_copy").modelName() end)
    local Sync = require("gzreader_hubsync")
    return {
        paper = paper,
        -- (the game board and the daily paper's settings, the same on all of this person's devices: gzreader_hubsync.lua)
        state = Sync.report(plugin, st), game_stats = Sync.gameStats(plugin),
        name = Hub.name(plugin), model = ok and model or nil, version = require("gzreader_update").currentVersion(),
        battery = cap, charging = charging, auto_update = autoUpdate(), pubkey = Hub.publicKey(plugin), health = Hub.health(plugin),
        backup_every = require("gzreader_hubbackup").every(),
        -- (how the hub's actions went: gzreader_hubactions.lua)
        actions_done = require("gzreader_hubactions").report(plugin),
        notices_shown = require("gzreader_hubnotices").report(plugin),  -- (Home Assistant's notifications shown: gzreader_hubnotices.lua)
        accounts = Json.list(Hub.accounts(plugin)), changed = Json.list(changed),
    }
end

--- Is `server` one this device may talk to? Only over HTTPS (whose certificate is checked: gzreader_tls.lua), so
--- the hub's code, this device's signatures and what the hub answers never travel in the clear. Plain http only to
--- this device itself (127.0.0.1, localhost: nothing leaves it).
function Hub.secureServer(server)
    if type(server) ~= "string" then return false end
    local scheme, hostport = server:match("^(%a+)://([^/?#]+)")
    if not scheme then return false end
    if scheme:lower() == "https" then return true end
    local h = hostport:lower():gsub(":%d+$", "")
    return scheme:lower() == "http" and (h == "localhost" or h:match("^127%.%d+%.%d+%.%d+$") ~= nil or h == "[::1]")
end

--- GZH1 (the hub's server.py): a request signed with the SHA-256 of this device's token, which isn't sent itself;
--- the hub's answer is signed back the same way. Hub.signRequest / Hub.checkReply are those two signatures.
local function Crypto() return require("gzreader_spake") end
function Hub.signRequest(token, method, path, nonce, body)
    local s = Crypto()
    return s.hex(s.hmac(s.sha256(token), "GZH1 request\n" .. method .. "\n" .. path .. "\n" .. nonce .. "\n" .. s.hex(s.sha256(body or ""))))
end
function Hub.checkReply(token, nonce, status, body, proof)
    if type(proof) ~= "string" or #proof ~= 64 then return false end
    local s = Crypto()
    local want = s.hex(s.hmac(s.sha256(token), "GZH1 reply\n" .. nonce .. "\n" .. tostring(status) .. "\n" .. s.hex(s.sha256(body or ""))))
    return s.equal(want, proof:lower())
end

--- A request to the hub: only to a secure address (Hub.secureServer), over a connection whose certificate is
--- checked, signed when `who` ({ id, token }: this device) is given (the token itself never travels), and its
--- answer taken only when the hub signed it back. Returns the status and the answer (a table), or nil and why ("not_https", "certificate",
--- "unreachable", "not_our_hub").
function Hub.request(method, server, path, body, who, timeout)
    local token = type(who) == "table" and who.token or nil
    if not Hub.secureServer(server) then
        Log.warn("hub: not sent: the hub's address isn't https://", host(server))
        return nil, "not_https"
    end
    local Api = require("gzreader_api")
    -- (`timeout`: in all, for something big, a backup; else 20 s)
    local opts = { timeouts = { math.min(timeout or 10, 60), timeout or 20 }, want_raw = true, headers = {}, expected = { [401] = true, [403] = true } }
    if server:match("^https://") then
        local create, why = require("gzreader_tls").create(Api.originOf(server):match("^https://([^:/]+)"))
        if not create then
            Log.warn("hub: not sent:", tostring(why))
            return nil, "certificate"
        end
        opts.create = create
    end
    local raw = body ~= nil and require("gzreader_json").encode(body) or nil
    if raw then opts.raw_body, opts.headers["Content-Type"] = raw, "application/json" end
    local nonce
    if token then
        nonce = Crypto().hex(Crypto().random(16))
        opts.headers["Authorization"] = "GZH1 " .. tostring(tonumber(who.id) or 0) .. "." .. nonce .. "." .. Hub.signRequest(token, method, (path:gsub("%?.*$", "")), nonce, raw)
    end
    local code, text, headers, why = Api.rawRequest(method, server .. path, opts)
    if type(code) ~= "number" then
        return nil, tostring(why or ""):find("certificate", 1, true) and "certificate" or "unreachable"
    end
    if token and code ~= 401 then
        local proof = type(headers) == "table" and (headers["x-gz-proof"] or headers["X-GZ-Proof"]) or nil
        if not Hub.checkReply(token, nonce, code, text, proof) then
            Log.warn("hub: an answer not signed by the hub this device joined: not taken (", host(server), code, ")")
            return nil, "not_our_hub"
        end
    end
    local ok, data = pcall(require("gzreader_json").decode, type(text) == "string" and text ~= "" and text or "{}")
    -- (third: the answer as it came, for one that isn't JSON: a sticker's picture)
    return code, ok and type(data) == "table" and data or {}, text
end

local function post(server, path, body, who)
    return Hub.request("POST", server, path, body, who)
end

---------------------------------------------------------------- the daily paper

--- This person's vault key, opened from this device's own sealed copy of it
--- (which each check-in's answer carries once the hub's manager has handed
--- it over); nil until then.
function Hub.vaultKey(plugin)
    local st = store(plugin)
    local box = st.box
    if type(box) ~= "table" or not st.priv or not st.pub or type(box.wrapped) ~= "string" then return nil end
    if Hub.key_cache and Hub.key_cache.wrapped == box.wrapped then return Hub.key_cache.key, box.person end
    local ok, key = pcall(function() return Vault().openKey(st.priv, st.pub, box, st.id) end)
    if not ok or not key then return nil end
    Hub.key_cache = { wrapped = box.wrapped, key = key }
    return key, box.person
end

--- The daily paper's plain settings the hub keeps, as they are here now
--- (on or off, which of GZreader's own feeds are ticked); nil on a device
--- with no daily paper (no Wi-Fi).
function Hub.paperState(plugin)
    local Daily = require("gzreader_daily")
    if Daily.noWifi() then return nil end
    local st = Daily.store(plugin)
    local defaults = {}
    for _i, f in ipairs(Daily.DEFAULT_FEEDS) do defaults[f.id] = Daily.defaultOn(plugin, f) end
    return { enabled = st.enabled == true, defaults = defaults }
end

--- This person's own feeds here: { { url, name, topic, on } }. Their
--- addresses can carry a key, so they only ever leave this device sealed.
function Hub.paperFeeds(plugin)
    local out = {}
    for _i, f in ipairs(require("gzreader_daily").store(plugin).feeds) do
        if type(f.url) == "string" then out[#out + 1] = { url = f.url, name = f.name, topic = f.topic, on = f.enabled ~= false } end
    end
    return out
end

-- (a short stand-in for some text, to tell whether it changed)
local function digest(text)
    local ok, sum = pcall(function() local S = require("gzreader_spake"); return S.hex(S.sha256(text)) end)
    if ok and type(sum) == "string" then return sum:sub(1, 32) end
    local h = 5381 -- (no crypto library here: a plain sum does)
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return #text .. ":" .. h
end

Hub.digest = digest

function Hub.paperDigest(state)
    if type(state) ~= "table" then return nil end
    local parts, ids = { state.enabled and "on" or "off" }, {}
    for id in pairs(state.defaults or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _i, id in ipairs(ids) do parts[#parts + 1] = id .. "=" .. tostring(state.defaults[id]) end
    return digest(table.concat(parts, "\2"))
end

function Hub.feedsDigest(feeds)
    local parts = {}
    for _i, f in ipairs(feeds or {}) do
        parts[#parts + 1] = table.concat({ f.url or "", f.name or "", f.topic or "", tostring(f.on ~= false) }, "\1")
    end
    return digest("feeds\2" .. table.concat(parts, "\2"))
end

-- Check-in syncs settings and sealed feeds, never readable personal feed URLs.
function paperReport(plugin, st)
    local state = Hub.paperState(plugin)
    if not state then Hub.paper_sent = nil; return nil, {} end
    local feeds = Hub.paperFeeds(plugin)
    local sent = { plain = Hub.paperDigest(state), feeds = Hub.feedsDigest(feeds) }
    Hub.paper_sent = sent
    local key, person = Hub.vaultKey(plugin)
    local body, changed = { rev = st.paper_rev or 0, feeds_rev = st.feeds_rev or 0, key = key ~= nil }, {}
    if st.paper_rev ~= nil and sent.plain ~= st.paper_seen then changed[#changed + 1] = "paper" end
    if #changed > 0 or st.paper_rev == nil then body.state = state end
    if key then
        local feeds_changed = st.feeds_rev ~= nil and sent.feeds ~= st.feeds_seen
        if feeds_changed or st.feeds_rev == nil then
            local ok, sealed = pcall(function() return Vault().sealFeeds(key, person, feeds) end)
            if ok and sealed then
                body.feeds, body.count, sent.with_feeds = sealed, #feeds, true
                if feeds_changed then changed[#changed + 1] = "paper_feeds" end
            end
        end
    end
    return body, changed
end

--- Make the daily paper's plain settings here what the hub keeps. The
--- sections the person turned off on the hub (`state.sections`, { name =
--- false }) are kept with the hub's settings here (`paper_sections_off`):
--- set only on the hub, never sent back, gone when this device leaves it.
function Hub.applyPaper(plugin, state)
    local Daily = require("gzreader_daily")
    local st = Daily.store(plugin)
    st.enabled = state.enabled == true or nil
    for _i, f in ipairs(Daily.DEFAULT_FEEDS) do
        local on = type(state.defaults) == "table" and state.defaults[f.id]
        if type(on) == "boolean" then Daily.setDefaultOn(plugin, f, on) end
    end
    local off
    for name, on in pairs(type(state.sections) == "table" and state.sections or {}) do
        if type(name) == "string" and on == false then off = off or {}; off[name] = true end
    end
    store(plugin).paper_sections_off = off
    Daily.feedsChanged()
end

--- Make this person's own feeds here the list the hub kept (opened).
function Hub.applyFeeds(plugin, list)
    local Daily = require("gzreader_daily")
    local feeds, have = {}, {}
    for _i, f in ipairs(type(list) == "table" and list or {}) do
        local url = type(f) == "table" and Daily.normalizeUrl(f.url) or nil
        if url and not have[url] and #feeds < Daily.MAX_FEEDS then
            have[url] = true
            local entry = { url = url, name = type(f.name) == "string" and f.name ~= "" and f.name or nil,
                topic = type(f.topic) == "string" and f.topic ~= "" and f.topic or nil }
            if f.on == false then entry.enabled = false end
            feeds[#feeds + 1] = entry
        end
    end
    Daily.store(plugin).feeds = feeds
    Daily.feedsChanged()
end

--- Join the hub at `server_input` with the portal's one-time `code`.
--- Returns true, or nil and a sentence for the user.
function Hub.connect(plugin, server_input, code)
    local server = Hub.normalizeServer(server_input)
    if not server then return nil, _("Enter the hub's address.") end
    code = type(code) == "string" and code:gsub("%s+", "") or ""
    if code == "" then return nil, _("Enter the code from the hub (Add a Kindle).") end
    if not Hub.secureServer(server) then
        return nil, _("The hub's address has to start with https://. This device sends its hub nothing over plain http: on the way, anyone could read it. Put the hub behind a reverse proxy with a certificate (Caddy gets one by itself).")
    end
    local status0, about = Hub.request("GET", server, "/api/v1/hub")
    if not status0 then
        if about == "certificate" then
            return nil, _("The hub's certificate couldn't be checked: it isn't signed by an authority this device trusts, or isn't for this address. (A self-signed certificate won't do; Caddy or Let's Encrypt's will.)")
        end
        return nil, _("Couldn't reach a hub at that address.")
    end
    if status0 ~= 200 then return nil, T(_("That doesn't look like a GZreader hub (%1)."), tostring(status0)) end
    if type(about) ~= "table" or type(about.api) ~= "number" then return nil, _("That doesn't look like a GZreader hub.") end
    local report = Hub.report(plugin)
    -- (a key pair of this device's own: the hub gets the public half, to seal the person's sign-ins for)
    local okk, priv, pub = pcall(function() return Vault().keypair() end)
    if not okk then priv, pub = nil, nil end
    local status, data = post(server, "/api/v1/enrol", { code = code, name = report.name, model = report.model, version = report.version, pubkey = pub })
    if not status then return nil, _("Couldn't reach a hub at that address.") end
    if status == 403 then return nil, _("The hub didn't take that code. Codes work once, for 15 minutes: make a new one with Add a Kindle.") end
    if status == 429 then return nil, _("Too many tries. Wait a minute, then try a new code.") end
    local dev = type(data.device) == "table" and data.device or {}
    if status >= 300 or type(data.token) ~= "string" or data.token == "" then
        return nil, T(_("The hub didn't let this device join (%1)."), tostring(data.error or status))
    end
    plugin.store.hub = { server = server, token = data.token, id = dev.id, name = Hub.cleanName(dev.name) or report.name,
        owner = type(data.owner) == "string" and data.owner or nil, at = os.time(), changed = {}, priv = priv, pub = pub }
    plugin:save()
    require("gzreader_gameinvites").start(plugin, true)
    Log.info("hub: joined", host(server), "as device", tostring(dev.id))
    return true
end

--- Leave the hub: the hub is told (when it can be reached) and the sign-in forgotten.
function Hub.disconnect(plugin)
    local st = store(plugin)
    -- (a body with something in it: an empty table would go as a JSON list)
    if st.server and st.token then pcall(post, st.server, "/api/v1/leave", { leave = true }, { id = st.id, token = st.token }) end
    plugin.store.hub = nil
    plugin:save()
    Log.info("hub: disconnected")
end

--- Something was changed on this device that the hub keeps too ("name",
--- "auto_update"): it's sent with the next check-in, and wins there.
function Hub.changed(plugin, key)
    if not Hub.connected(plugin) then return end
    local st = plugin.store.hub
    st.changed = type(st.changed) == "table" and st.changed or {}
    st.changed[key] = true
    plugin:saveSoon()
end

--- Rename this device (Settings → Accounts and services → Device hub).
function Hub.rename(plugin, name)
    name = Hub.cleanName(name)
    if not name or not Hub.connected(plugin) then return false end
    plugin.store.hub.name = name
    Hub.changed(plugin, "name")
    Log.info("hub: this device renamed here")
    return true
end

--- The hub's answer to a check-in, applied. `sent` is what was reported.
--- What the check-in said of the hub's AI ({ on, name, model }): kept; the service in use changes when it's turned
--- on or off at the hub (a service chosen on the Kindle in between stays chosen).
function Hub.applyAi(plugin, ai)
    local st = plugin.store.hub
    if type(st) ~= "table" then return end
    local was = type(st.ai) == "table" and st.ai.on == true
    local on = ai.on == true
    st.ai = on and { on = true, name = type(ai.name) == "string" and ai.name:sub(1, 40) or nil,
        model = type(ai.model) == "string" and ai.model:sub(1, 80) or nil } or nil
    if on == was then return end
    plugin.store.ai = type(plugin.store.ai) == "table" and plugin.store.ai or {}
    if on then
        plugin.store.ai.provider = "hub"
    elseif plugin.store.ai.provider == "hub" then
        plugin.store.ai.provider = nil
    end
    Log.info("hub: the hub's AI turned", on and "on: asking through the hub" or "off: this Kindle's own key, if any")
    if plugin.saveSoon then plugin:saveSoon() end
end

function Hub.apply(plugin, answer, sent)
    local st = plugin.store.hub
    if type(st) ~= "table" then return end
    local dev = type(answer) == "table" and type(answer.device) == "table" and answer.device or {}
    st.at = os.time()
    if type(answer) == "table" and type(answer.card_themes) == "table" then st.card_themes = answer.card_themes end
    -- (Home Assistant's notifications: those said to be shown are off the list; new ones shown: gzreader_hubnotices.lua)
    local Notices = require("gzreader_hubnotices")
    if type(sent) == "table" and sent.notices_shown then Notices.sent(plugin, sent.notices_shown) end
    if type(answer) == "table" and type(answer.notices) == "table" then Notices.take(plugin, answer.notices) end
    -- (what the hub was told of its actions is gone from the list; what it asks now, done)
    local Actions = require("gzreader_hubactions")
    if type(sent) == "table" and sent.actions_done then Actions.sent(plugin, sent.actions_done) end
    if type(answer) == "table" and type(answer.actions) == "table" then Actions.take(plugin, answer.actions) end
    -- (the hub's AI, when a manager set one up: gzreader_ai.lua asks through it. Turned on at the hub, it's the
    -- one used; turned off, the Kindle's own key is used again)
    if type(answer) == "table" and type(answer.ai) == "table" then Hub.applyAi(plugin, answer.ai) end
    -- (games waiting on this person and invites to them: the game board's Friends card, gzreader_gamefriends.lua)
    local g = type(answer) == "table" and type(answer.games) == "table" and answer.games or nil
    if g then require("gzreader_gameinvites").take(plugin, g) end
    -- (changed again while the check-in was on its way: that goes with the next one)
    local now_changed = type(st.changed) == "table" and st.changed or {}
    local was = {}
    for _i, key in ipairs(type(sent) == "table" and type(sent.changed) == "table" and sent.changed or {}) do was[key] = true end
    if type(answer) == "table" and type(answer.owner) == "string" then st.owner = answer.owner end
    local name = Hub.cleanName(dev.name)
    if name and not (now_changed.name and (not was.name or st.name ~= sent.name)) then
        if st.name ~= name then Log.info("hub: this device's name set by the hub") end
        st.name = name
        now_changed.name = nil
    end
    local Update = require("gzreader_update")
    if type(dev.auto_update) == "boolean" and not (now_changed.auto_update and (not was.auto_update or autoUpdate() ~= sent.auto_update)) then
        if dev.auto_update ~= autoUpdate() then
            Log.info("hub: install updates automatically turned", dev.auto_update and "on" or "off", "by the hub")
            Update.setAutoInstall(dev.auto_update)
        end
        now_changed.auto_update = nil
    end
    -- automatic backups: how often, both ways like the name; one made when the hub says the last is that old
    local Backup = require("gzreader_hubbackup")
    if Backup.EVERY[dev.backup_every] and not (now_changed.backup_every and (not was.backup_every or Backup.every() ~= sent.backup_every)) then
        Backup.setEvery(plugin, dev.backup_every, true)
        now_changed.backup_every = nil
    end
    if type(answer) == "table" and type(answer.backup) == "table" and Backup.due(answer.backup.ago) then Backup.soon(plugin) end
    st.changed = now_changed
    -- the daily paper: the hub took this device's, or sends its own
    if type(answer) == "table" and type(answer.state) == "table" then
        local taken = require("gzreader_hubsync").apply(plugin, st, answer.state)
        if #taken > 0 then plugin:saveSoon() end
    end
    -- (this device's sealed copy of its person's key: kept, to seal and open their own feeds)
    local vb = type(answer) == "table" and type(answer.vault) == "table" and answer.vault or nil
    if vb then
        if type(vb.box) == "table" and type(vb.box.epk) == "string" and type(vb.box.wrapped) == "string" then
            st.box = { epk = vb.box.epk, wrapped = vb.box.wrapped, person = vb.person }
        elseif vb.key == false then
            st.box = nil
        end
    end
    local p = type(answer) == "table" and type(answer.paper) == "table" and answer.paper or nil
    -- Independent of the person's synced preferences and their revision.
    if p then
        local controls = type(p.controls) == "table" and p.controls or {}
        st.paper_maker = p.edition == true and {
            order = type(controls.order) == "string" and controls.order or nil,
            full = controls.full ~= false,
        } or nil
    end
    local was_sent = Hub.paper_sent
    if p and was_sent and tonumber(p.rev) and tonumber(p.rev) > 0 then
        if type(p.state) ~= "table" then
            st.paper_rev, st.paper_seen = tonumber(p.rev), was_sent.plain
        elseif Hub.paperDigest(Hub.paperState(plugin)) == was_sent.plain then
            -- (changed here while the check-in was on its way: left, and sent with the next one)
            Hub.applyPaper(plugin, p.state)
            st.paper_rev, st.paper_seen = tonumber(p.rev), Hub.paperDigest(Hub.paperState(plugin))
            if st.paper_seen ~= was_sent.plain then Log.info("hub: the daily paper set by the hub") end
        end
    end
    if p and was_sent and tonumber(p.feeds_rev) and tonumber(p.feeds_rev) > 0 then
        if type(p.feeds) == "string" then
            -- the hub's list of this person's own feeds: opened with their key, never kept sealed or logged
            local key, person = Hub.vaultKey(plugin)
            local list = key and Vault().openFeeds(key, person, p.feeds) or nil
            if list and Hub.feedsDigest(Hub.paperFeeds(plugin)) == was_sent.feeds then
                Hub.applyFeeds(plugin, list)
                st.feeds_rev, st.feeds_seen = tonumber(p.feeds_rev), Hub.feedsDigest(Hub.paperFeeds(plugin))
                if st.feeds_seen ~= was_sent.feeds then Log.info("hub: the daily paper's own feeds set by the hub") end
            elseif key and not list then
                Log.warn("hub: the daily paper's own feeds from the hub couldn't be opened")
            end
        elseif was_sent.with_feeds then
            st.feeds_rev, st.feeds_seen = tonumber(p.feeds_rev), was_sent.feeds
        end
    end
    plugin:saveSoon()
    -- the hub's sticker packs (its Stickers page): another version than this device has? Fetched in the background.
    local sk = type(answer) == "table" and type(answer.stickers) == "table" and answer.stickers or nil
    if sk and tonumber(sk.rev) and tonumber(sk.rev) ~= st.stickers_rev then
        require("gzreader_stickers").syncHub(plugin)
    end
    -- … and its paper packs (its Papers page), the same way
    local pp = type(answer) == "table" and type(answer.papers) == "table" and answer.papers or nil
    if pp and tonumber(pp.rev) and tonumber(pp.rev) ~= st.papers_rev then
        require("gzreader_paperpacks").syncHub(plugin)
    end
    local wp = type(answer) == "table" and type(answer.wallpapers) == "table" and answer.wallpapers or nil
    if wp and tonumber(wp.rev) and tonumber(wp.rev) ~= st.wallpapers_rev then
        require("gzreader_wallpapers").syncHub(plugin)
    end
    -- … and its ornament packs (its Wallpapers → Ornaments page)
    local op = type(answer) == "table" and type(answer.ornaments) == "table" and answer.ornaments or nil
    if op and tonumber(op.rev) and tonumber(op.rev) ~= st.ornaments_rev then
        require("gzreader_ornamentpacks").syncHub(plugin)
    end
    -- sign-ins kept at the hub for this person: something newer than what this device has?
    local v = type(answer) == "table" and type(answer.vault) == "table" and answer.vault or nil
    if v and v.key == true and not st.vault_off and tonumber(v.rev) and tonumber(v.rev) ~= (type(st.vault) == "table" and st.vault.rev or nil) then
        Hub.fetchVault(plugin)
    end
    -- Wi-Fi networks shared by every Kindle of the hub (gzreader_hubwifi.lua): brought together when either side changed
    local ok_wifi, err_wifi = pcall(function() require("gzreader_hubwifi").checkin(plugin, v) end)
    if not ok_wifi then Log.warn("hub: Wi-Fi networks:", tostring(err_wifi)) end
end

---------------------------------------------------------------- sign-ins from the hub

local function get(server, path, who)
    return Hub.request("GET", server, path, nil, who)
end

-- (already signed in with exactly this: nothing to do)
local function sameAsNow(plugin, d)
    local s = plugin.store
    local function at(t, server, field, value)
        return type(t) == "table" and type(server) == "string" and type(value) == "string"
            and host(t.server) == host(server):gsub("/+$", "") and t[field] == value
    end
    if d.service == "immich" then return at(s.immich, d.server, "key", d.key) end
    if d.service == "memos" then return at(s.memos, d.server, "token", d.token) end
    if d.service == "mealie" then return at(s.mealie, d.server, "token", d.token) end
    if d.service == "homeassistant" then return at(s.homeassistant, d.server, "token", d.token) end
    if d.service == "musicassistant" then return at(s.musicassistant, d.server, "token", d.token) end
    if d.service == "pinepods" then return at(s.pinepods, d.server, "key", d.key) end
    if d.service == "bookorbit" then
        return type(s.bookorbit) == "table" and type(d.api_key) == "string" and s.bookorbit.api_key == d.api_key
            and type(s.server) == "string" and type(d.server) == "string" and host(s.server):gsub("/+$", "") == host(d.server):gsub("/+$", "")
    end
    if d.service == "caldav" then
        return at(s.caldav, d.server, "password", d.password) and s.caldav.username == d.username
    end
    if d.service == "plex" then
        return type(s.plex) == "table" and type(d.token) == "string" and s.plex.token == d.token and type(s.plex.server) == "table"
    end
    if d.service == "calendar_links" then
        -- every link the hub keeps is here under the hub's name, and none that came from the hub earlier is left over
        local wanted = Hub.hubLinks(d)
        local st = store(plugin)
        local from_hub = type(st.vault) == "table" and type(st.vault.links) == "table" and st.vault.links or {}
        local have = {}
        for _i, f in ipairs(require("gzreader_calendar").feeds(plugin)) do
            if type(f.url) == "string" then
                have[f.url] = f
                if from_hub[f.url] and not wanted[f.url] then return false end
            end
        end
        for url, name in pairs(wanted) do
            if not have[url] then return false end
            if name ~= "" and have[url].name ~= name then return false end
        end
        return true
    end
    if d.service == "ai_claude" or d.service == "ai_openai" then
        local ai = require("gzreader_ai").settings(plugin)
        local function same(a, b) return (a or "") == (type(b) == "string" and b or "") end
        if d.service == "ai_claude" then return type(d.key) == "string" and ai.claude.key == d.key and (same(ai.claude.model, d.model) or (d.model or "") == "") end
        return type(d.key) == "string" and ai.openai.key == d.key and same(ai.openai.url, d.server) and same(ai.openai.model, d.model)
    end
    return false
end

--- The links in a "calendar_links" sign-in: { [address] = name or "" }.
function Hub.hubLinks(d)
    local CalDAV = require("gzreader_caldav")
    local out, n = {}, 0
    for _i, l in ipairs(type(d) == "table" and type(d.links) == "table" and d.links or {}) do
        local url = type(l) == "table" and CalDAV.normalizeFeed(l.url) or nil
        if url and out[url] == nil and n < 40 then
            out[url] = type(l.name) == "string" and l.name or ""
            n = n + 1
        end
    end
    return out
end

--- Calendar links (a calendar's secret address) as the hub keeps them for
--- this person: this device's are brought level with the list. A link the
--- device lacks is added (as if pasted on the setup page); one that came
--- from the hub before and is no longer on its list is removed; a name
--- changed at the hub is taken. A link that was only ever this device's
--- own (never sent to the hub) is left alone. No address is logged.
function Hub.takeCalendarLinks(plugin, d)
    if sameAsNow(plugin, d) then return true end
    local Calendar = require("gzreader_calendar")
    local wanted = Hub.hubLinks(d)
    local st = plugin.store.hub
    st.vault = type(st.vault) == "table" and st.vault or {}
    local from_hub = type(st.vault.links) == "table" and st.vault.links or {}
    local feeds = Calendar.feeds(plugin)
    local have = {}
    for i = #feeds, 1, -1 do
        local f = feeds[i]
        if type(f.url) == "string" then
            if from_hub[f.url] and not wanted[f.url] then
                Calendar.removeFeed(plugin, i)
            else
                have[f.url] = f
                if wanted[f.url] and wanted[f.url] ~= "" and f.name ~= wanted[f.url] then f.name = wanted[f.url] end
            end
        end
    end
    local entries = {}
    for url, name in pairs(wanted) do
        if not have[url] then entries[#entries + 1] = { url = url, name = name ~= "" and name or nil } end
    end
    table.sort(entries, function(a, b) return a.url < b.url end)
    local failed = 0
    if #entries > 0 then
        for _i, r in ipairs(Calendar.addFeeds(plugin, entries)) do
            if not r.ok then failed = failed + 1 end
        end
    end
    -- (which of this device's links are the hub's: the ones on its list that are here now)
    local now = {}
    for _i, f in ipairs(Calendar.feeds(plugin)) do
        if type(f.url) == "string" and wanted[f.url] then now[f.url] = true end
    end
    st.vault.links = now
    plugin:save()
    if failed > 0 then return false, failed .. " of " .. #entries .. " new links didn't work" end
    return true
end

--- An AI service's key from the hub (Settings → Accounts and services → AI):
--- kept as if it had been typed there. Nothing is asked of the service: a
--- key that doesn't work shows when it's first used, as a typed one does.
function Hub.takeAiKey(plugin, d)
    if type(d.key) ~= "string" or d.key == "" then return false, "no key" end
    if sameAsNow(plugin, d) then return true end
    local AI = require("gzreader_ai")
    local ai = AI.settings(plugin)
    local model = type(d.model) == "string" and d.model:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if d.service == "ai_claude" then
        ai.claude.key = d.key
        if model ~= "" then ai.claude.model = model end
    else
        local url = type(d.server) == "string" and d.server:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "") or ""
        if not url:match("^https?://") then url = "https://" .. url end
        -- (a key is only ever sent to HTTPS, or to a computer on this network)
        if not AI.safeUrl(url) then return false, "the address isn't one a key may be sent to" end
        if model == "" then return false, "no model" end
        ai.openai.url, ai.openai.key, ai.openai.model = url, d.key, model
    end
    plugin:save()
    return true
end

--- Which AI service the hub's sign-ins say to use: the AI sign-in changed
--- there most recently (the highest `rev`) among those this device has taken
--- (`done[service] == rev`). "claude", "openai", or nil when it has taken
--- none. Pure. (The hub can keep a key for both: the one changed last is the
--- one the person just chose.)
function Hub.aiInUse(items, done)
    local best, best_rev
    for _i, item in ipairs(type(items) == "table" and items or {}) do
        local service = type(item) == "table" and item.service
        local rev = type(item) == "table" and tonumber(item.rev) or nil
        if (service == "ai_claude" or service == "ai_openai") and rev and type(done) == "table" and done[service] == rev
            and (not best_rev or rev > best_rev) then
            best, best_rev = service, rev
        end
    end
    if best == "ai_claude" then return "claude" end
    if best == "ai_openai" then return "openai" end
    return nil
end

--- Is this device signed in with exactly the sign-in `d` from the hub? nil
--- for a service where that can't be told (Books with Grimmory: no
--- password is kept here to compare).
function Hub.hasSignIn(plugin, d)
    if type(d) ~= "table" or d.service == "grimmory" then return nil end
    return sameAsNow(plugin, d)
end

--- Sign in to one service with what the hub kept (`d` = { service, server, … },
--- opened by gzreader_hubvault.lua), as if it had been typed on the setup
--- page. Returns true, or false and why.
function Hub.signIn(plugin, d)
    if type(d) ~= "table" then return false, "not a sign-in" end
    if d.service == "ai_claude" or d.service == "ai_openai" then return Hub.takeAiKey(plugin, d) end
    if d.service == "calendar_links" then return Hub.takeCalendarLinks(plugin, d) end
    if d.service == "plex" then
        -- a Plex account's token (from Plex's own sign-in, on the hub's page): the server is found as when signing in here
        if type(d.token) ~= "string" or d.token == "" then return false, "no token" end
        if sameAsNow(plugin, d) then return true end
        local ok_p, a_p, b_p = pcall(function() return require("gzreader_music").plex(plugin):connect(d.token) end)
        if ok_p and a_p then plugin:save(); return true end
        return false, ok_p and type(b_p) == "string" and b_p or "refused"
    end
    if type(d.server) ~= "string" then return false, "not a sign-in" end
    if sameAsNow(plugin, d) then return true end
    local function text(v) return type(v) == "string" and v or "" end
    local ok, a, b = pcall(function()
        if d.service == "immich" then return require("gzreader_immich").connect(plugin, d.server, text(d.key)) end
        if d.service == "memos" then return require("gzreader_notes").connect(plugin, d.server, text(d.token)) end
        if d.service == "mealie" then return require("gzreader_mealie").connect(plugin, d.server, text(d.token)) end
        if d.service == "homeassistant" then return require("gzreader_homeassistant").connect(plugin, d.server, text(d.token)) end
        if d.service == "musicassistant" then return require("gzreader_musicassistant").connect(plugin, d.server, text(d.token)) end
        if d.service == "pinepods" then return require("gzreader_pinepods").connect(plugin, d.server, text(d.key)) end
        if d.service == "caldav" then return require("gzreader_calendar").connect(plugin, d.server, text(d.username), text(d.password)) end
        if d.service == "grimmory" then return plugin:connect(d.server, text(d.username), text(d.password), "grimmory") end
        if d.service == "bookorbit" then return plugin:connectWithApiKey(d.server, text(d.api_key)) end
        return false, "unknown service"
    end)
    if not ok then return false, "error" end
    if a then return true end
    return false, type(b) == "string" and b or "refused"
end

--- Fetch this person's sign-ins from the hub, open them and sign in with the
--- ones this device hasn't taken yet. opts.force: also ones that failed
--- before, and also while a book is open. on_done(ok, why, result) with
--- result = { connected = { names }, failed = { names } }; why: "not_connected",
--- "off", "usb", "busy", "unreachable", "removed", "no_key" (the hub hasn't
--- handed this device its person's key yet), "locked" (sealed for another
--- key), "reading" (a book is open: later).
function Hub.fetchVault(plugin, opts, on_done)
    opts = opts or {}
    local function finish(ok, why, result) if on_done then on_done(ok, why, result) end end
    if not Hub.connected(plugin) then return finish(false, "not_connected") end
    local st = plugin.store.hub
    if st.vault_off then return finish(false, "off") end
    if require("gzreader_net").usb then return finish(false, "usb") end
    if not opts.force and require("apps/reader/readerui").instance then
        -- never in the middle of reading: signing in holds the screen for a few seconds
        if not Hub.vault_timer then
            Hub.vault_timer = function() Hub.vault_timer = nil; Hub.fetchVault(plugin) end
            UIManager:scheduleIn(Hub.VAULT_RETRY, Hub.vault_timer)
        end
        return finish(false, "reading")
    end
    if Hub.vault_busy then return finish(false, "busy") end
    Hub.vault_busy = true
    local server, token, who = st.server, st.token, { id = st.id, token = st.token }
    require("gzreader_async").run({ hub = true }, function() return get(server, "/api/v1/vault", who) end, function(status, data)
        Hub.vault_busy = false
        if not Hub.connected(plugin) or plugin.store.hub.token ~= token then return finish(false, "not_connected") end
        if status == 401 then return finish(false, "removed") end
        if type(status) ~= "number" or status >= 300 then return finish(false, "unreachable") end
        st = plugin.store.hub
        if type(data.key) ~= "table" then
            Log.info("hub: no sign-ins taken: the hub hasn't handed this device its key yet (its page does, when its padlock is next unlocked)")
            return finish(false, "no_key")
        end
        local vault_key = st.priv and st.pub and Vault().openKey(st.priv, st.pub, data.key, data.device)
        if not vault_key then
            Log.warn("hub: the key the hub holds for this device isn't sealed for it")
            return finish(false, "locked")
        end
        st.vault = type(st.vault) == "table" and st.vault or {}
        local done = type(st.vault.done) == "table" and st.vault.done or {}
        local failed = type(st.vault.failed) == "table" and st.vault.failed or {}
        st.vault.done, st.vault.failed = done, failed
        local result, newest = { connected = {}, failed = {} }, 0
        local ai_changed = false -- (an AI key taken just now: then the one in use is the hub's newest)
        for _i, item in ipairs(type(data.items) == "table" and data.items or {}) do
            local rev = tonumber(item.rev) or 0
            if rev > newest then newest = rev end
            local take = done[item.service] ~= rev and (opts.force or failed[item.service] ~= rev)
            local opened
            if not take and opts.force and done[item.service] == rev then
                -- asked for by hand: one taken before that's no longer what this device has (disconnected or
                -- changed here since) is taken again. Not by itself: a service disconnected here stays so.
                opened = Vault().openItem(vault_key, data.person, item)
                take = opened ~= nil and Hub.hasSignIn(plugin, opened) == false
            end
            if take then
                local name = Hub.SERVICE_NAMES[item.service] or tostring(item.service)
                opened = opened or Vault().openItem(vault_key, data.person, item)
                local ok, why = false, "couldn't be opened"
                if opened then ok, why = Hub.signIn(plugin, opened) end
                if ok then
                    done[item.service], failed[item.service] = rev, nil
                    if item.service == "ai_claude" or item.service == "ai_openai" then ai_changed = true end
                    result.connected[#result.connected + 1] = name
                    Log.info("hub: signed in from the hub's sign-ins:", item.service)
                else
                    -- (not tried again by itself until the hub has a newer one)
                    failed[item.service] = rev
                    result.failed[#result.failed + 1] = name
                    Log.warn("hub: a sign-in from the hub didn't work:", item.service, tostring(why))
                end
            end
        end
        st.vault.rev = newest
        -- (which services the hub keeps a sign-in for: for "Send sign-ins to the hub")
        local had = type(st.vault.has) == "table" and st.vault.has or {}
        st.vault.has = {}
        for _i, item in ipairs(type(data.items) == "table" and data.items or {}) do
            if type(item.service) == "string" then st.vault.has[item.service] = true end
        end
        -- AI: the hub's AI sign-ins changed (one taken, or one removed there), so the one in use is the
        -- one changed at the hub last. Taking a key used to leave the service in use as it was: a device
        -- that had a Claude key went on asking Claude after the hub was changed to another service.
        if ai_changed or (had.ai_claude and not st.vault.has.ai_claude) or (had.ai_openai and not st.vault.has.ai_openai) then
            local use = Hub.aiInUse(data.items, done)
            local AI = require("gzreader_ai")
            if use and AI.ready(plugin, use) and AI.provider(plugin) ~= use then
                AI.setProvider(plugin, use)
                Log.info("hub: AI now uses", use, "(the AI sign-in changed at the hub most recently)")
            end
        end
        -- the hub's list of calendar links is gone (the last one was removed there): the ones that came from it go from here too
        if not st.vault.has.calendar_links and type(st.vault.links) == "table" and next(st.vault.links) then
            local ok_links = pcall(Hub.takeCalendarLinks, plugin, { service = "calendar_links", links = {} })
            if ok_links then
                done.calendar_links, failed.calendar_links = nil, nil
                result.connected[#result.connected + 1] = Hub.SERVICE_NAMES.calendar_links
                Log.info("hub: the calendar links kept at the hub were removed there: removed here too")
            end
        end
        plugin:save()
        Hub.announce(result)
        finish(true, nil, result)
    end, "hub sign-ins")
end

--- This device's own sign-in for `service`, shaped as the hub's vault keeps
--- one ({ v, service, server, … }), or nil when it isn't signed in or
--- doesn't keep what's needed (Books with Grimmory: the password isn't kept).
function Hub.ownSignIn(plugin, service)
    local s = plugin.store
    local function str(v) return type(v) == "string" and v ~= "" and v or nil end
    local function of(t, field)
        if type(t) ~= "table" or not str(t.server) or not str(t[field]) then return nil end
        return { v = 1, service = service, server = t.server, [field] = t[field] }
    end
    if service == "immich" then return of(s.immich, "key") end
    if service == "memos" then return of(s.memos, "token") end
    if service == "mealie" then return of(s.mealie, "token") end
    if service == "homeassistant" then return of(s.homeassistant, "token") end
    if service == "musicassistant" then return of(s.musicassistant, "token") end
    if service == "pinepods" then return of(s.pinepods, "key") end
    if service == "caldav" then
        local c = s.caldav
        if type(c) ~= "table" or not str(c.server) or not str(c.username) or not str(c.password) then return nil end
        return { v = 1, service = service, server = c.server, username = c.username, password = c.password }
    end
    if service == "bookorbit" then
        if type(s.bookorbit) ~= "table" or not str(s.bookorbit.api_key) or not str(s.server) then return nil end
        return { v = 1, service = service, server = s.server, api_key = s.bookorbit.api_key }
    end
    if service == "plex" then
        local p = type(s.plex) == "table" and s.plex or {}
        if not str(p.token) then return nil end
        return { v = 1, service = service, token = p.token, username = str(p.username) }
    end
    if service == "calendar_links" then
        local links = {}
        for _i, f in ipairs(require("gzreader_calendar").feeds(plugin)) do
            if type(f.url) == "string" and f.url:match("^https?://") then
                links[#links + 1] = { url = f.url, name = str(f.name) or str(f.own_name) }
            end
        end
        if #links == 0 then return nil end
        return { v = 1, service = service, links = require("gzreader_json").list(links) }
    end
    if service == "ai_claude" or service == "ai_openai" then
        local AI = require("gzreader_ai")
        local ai = AI.settings(plugin)
        if service == "ai_claude" then
            if not str(ai.claude.key) then return nil end
            return { v = 1, service = service, key = ai.claude.key, model = str(ai.claude.model) }
        end
        if not str(ai.openai.key) or not str(ai.openai.model) then return nil end
        return { v = 1, service = service, server = str(ai.openai.url) or AI.OPENAI_URL, key = ai.openai.key, model = ai.openai.model }
    end
    return nil
end

--- The sign-ins this device could send to the hub: { { service, name, site,
--- at_hub (the hub had one when this device last looked) } }.
function Hub.sendable(plugin)
    local st = store(plugin)
    local has = type(st.vault) == "table" and type(st.vault.has) == "table" and st.vault.has or {}
    local out = {}
    for _i, service in ipairs(Hub.SENDABLE) do
        local own = Hub.ownSignIn(plugin, service)
        if own then
            local site = host(own.server)
            if service == "calendar_links" then site = T(_("%1 calendars"), #own.links) end
            if service == "plex" then site = own.username end
            out[#out + 1] = { service = service, name = Hub.SERVICE_NAMES[service], site = site, at_hub = has[service] == true }
        end
    end
    return out
end

--- Send this device's own sign-ins for `services` ({ "immich", … }) to the
--- hub, sealed under this person's key, for their other devices to pick
--- up. A service the hub already has one for is left as it is there unless
--- opts.replace[service]. on_done(ok, why, result) with result = { sent,
--- kept (the hub's own was left), failed } (names); why as Hub.fetchVault's,
--- or "nothing" (none of them is signed in here).
function Hub.sendSignIns(plugin, services, opts, on_done)
    opts = opts or {}
    local function finish(ok, why, result) if on_done then on_done(ok, why, result) end end
    if not Hub.connected(plugin) then return finish(false, "not_connected") end
    if require("gzreader_net").usb then return finish(false, "usb") end
    local wanted = {}
    for _i, service in ipairs(services or {}) do
        local own = Hub.ownSignIn(plugin, service)
        if own then wanted[#wanted + 1] = own end
    end
    if #wanted == 0 then return finish(false, "nothing") end
    if Hub.vault_busy then return finish(false, "busy") end
    Hub.vault_busy = true
    local st = plugin.store.hub
    local server, token, who = st.server, st.token, { id = st.id, token = st.token }
    local Async = require("gzreader_async")
    Async.run({ hub = true }, function() return get(server, "/api/v1/vault", who) end, function(status, data)
        local function stop(why) Hub.vault_busy = false; return finish(false, why) end
        if not Hub.connected(plugin) or plugin.store.hub.token ~= token then return stop("not_connected") end
        if status == 401 then return stop("removed") end
        if type(status) ~= "number" or status >= 300 then return stop("unreachable") end
        st = plugin.store.hub
        if type(data.key) ~= "table" then return stop("no_key") end
        local vault_key = st.priv and st.pub and Vault().openKey(st.priv, st.pub, data.key, data.device)
        if not vault_key then return stop("locked") end
        local replace = type(opts.replace) == "table" and opts.replace or {}
        local bodies = {}
        for _i, own in ipairs(wanted) do
            local sealed = Vault().sealItem(vault_key, data.person, own)
            if sealed then
                bodies[#bodies + 1] = { service = own.service, label = own.server and (host(own.server):gsub("/.*$", "")) or (own.links and (#own.links .. " calendars"))
                    or (own.service == "plex" and (own.username or "Plex")) or "Claude", sealed = sealed, replace = replace[own.service] and true or nil }
            end
        end
        Async.run({ hub = true }, function()
            local out = {}
            for _i, body in ipairs(bodies) do
                local code, answer = post(server, "/api/v1/vault/item", body, who)
                out[#out + 1] = { service = body.service, code = tonumber(code) or 0, rev = type(answer) == "table" and tonumber(answer.rev) or nil,
                    have = type(answer) == "table" and answer.error == "have" or nil }
            end
            return 200, out
        end, function(_status, out)
            Hub.vault_busy = false
            if not Hub.connected(plugin) or plugin.store.hub.token ~= token then return finish(false, "not_connected") end
            st = plugin.store.hub
            st.vault = type(st.vault) == "table" and st.vault or {}
            st.vault.done = type(st.vault.done) == "table" and st.vault.done or {}
            st.vault.has = type(st.vault.has) == "table" and st.vault.has or {}
            local result = { sent = {}, kept = {}, failed = {} }
            for _i, r in ipairs(type(out) == "table" and out or {}) do
                local name = Hub.SERVICE_NAMES[r.service] or tostring(r.service)
                if r.code == 200 and r.rev then
                    -- (it's this device's own: not to be signed in with again when it comes back)
                    st.vault.done[r.service], st.vault.has[r.service] = r.rev, true
                    if r.service == "calendar_links" then
                        -- (every link this device has is now on the hub's list: one taken off there later goes from here too)
                        st.vault.links = {}
                        for _j, f in ipairs(require("gzreader_calendar").feeds(plugin)) do
                            if type(f.url) == "string" then st.vault.links[f.url] = true end
                        end
                    end
                    result.sent[#result.sent + 1] = name
                    Log.info("hub: sent this device's sign-in to the hub:", r.service)
                elseif r.have then
                    st.vault.has[r.service] = true
                    result.kept[#result.kept + 1] = name
                else
                    result.failed[#result.failed + 1] = name
                    Log.warn("hub: a sign-in couldn't be sent to the hub:", r.service, "http", tostring(r.code))
                end
            end
            plugin:save()
            finish(true, nil, result)
        end, "hub send sign-ins")
    end, "hub sign-ins")
end

--- What to say after Hub.sendSignIns.
function Hub.sendText(ok, why, result)
    if not ok then
        if why == "no_key" then return _("The hub hasn't handed this device its key yet. On the hub's page, unlock the padlock at the top, and try again.") end
        if why == "locked" then return _("The key the hub holds for this device isn't sealed for it. On the hub's page, open the padlock and check that this device's key name matches.") end
        if why == "removed" then return _("This device was removed at the hub. Join again with a new code.") end
        if why == "nothing" then return _("Nothing is ticked.") end
        if why == "busy" then return _("The hub's sign-ins are being fetched. Try again in a moment.") end
        return _("Couldn't reach the hub.")
    end
    local lines = {}
    if #result.sent > 0 then lines[#lines + 1] = T(_("Sent to your hub: %1. Your other devices pick them up at their next check-in."), table.concat(result.sent, ", ")) end
    if #result.kept > 0 then lines[#lines + 1] = T(_("The hub already has a sign-in for %1: left as it is."), table.concat(result.kept, ", ")) end
    if #result.failed > 0 then lines[#lines + 1] = T(_("Couldn't send: %1."), table.concat(result.failed, ", ")) end
    return table.concat(lines, "\n")
end

--- Settings → Device hub → Send sign-ins to the hub: a tick for each
--- service this device is signed in to, and Send.
function Hub.sendItems(plugin)
    local list = Hub.sendable(plugin)
    if #list == 0 then
        return { { text = _("This device has no sign-ins the hub can keep"), enabled = false } }
    end
    local ticks = {}
    for _i, e in ipairs(list) do ticks[e.service] = not e.at_hub end
    Hub.send_ticks = ticks
    local items = {}
    for _i, e in ipairs(list) do
        items[#items + 1] = {
            text = e.name .. (e.site and (" · " .. e.site) or ""),
            mandatory = e.at_hub and _("replaces the hub's") or nil,
            checked_func = function() return ticks[e.service] == true end,
            callback = function() ticks[e.service] = not ticks[e.service] end,
        }
    end
    items[#items].separator = true
    items[#items + 1] = {
        text = _("Send the ticked ones"),
        enabled_func = function() for _s, on in pairs(ticks) do if on then return true end end return false end,
        keep_menu_open = true,
        callback = function()
            local chosen, replace = {}, {}
            for _i, e in ipairs(list) do
                if ticks[e.service] then chosen[#chosen + 1] = e.service; replace[e.service] = e.at_hub or nil end
            end
            Net().run(function()
                Hub.sendSignIns(plugin, chosen, { replace = replace }, function(ok, why, result) info(Hub.sendText(ok, why, result)) end)
            end, { reason = "the hub" })
        end,
    }
    return items
end

--- The parts of GZreader whose sign-in the hub looks after on this device:
--- { books = true, notes = true, … } (Hub.AREAS). A part is managed once
--- this device has the hub's sign-in for it (taken, or sent from here) and
--- the hub still keeps one; never with Sign-ins from the hub switched off.
function Hub.managed(plugin)
    local out = {}
    if not Hub.connected(plugin) then return out end
    local st = plugin.store.hub
    local v = type(st.vault) == "table" and st.vault or nil
    if st.vault_off or not v or type(v.done) ~= "table" or type(v.has) ~= "table" then return out end
    for service in pairs(v.done) do
        if v.has[service] and Hub.AREAS[service] then out[Hub.AREAS[service]] = true end
    end
    return out
end

function Hub.managedText()
    return _("Managed by your hub: this sign-in is set at the hub, for all of your devices. To change it, change it there (Users, then your name), or turn off Sign-ins from the hub in Settings → Accounts and services → Device hub.")
end

-- (rows that sign in, connect or disconnect, by their words: greyed when the hub looks after the sign-in)
local SIGN_IN_ROWS = {
    [_("Connect with QR code")] = true, [_("Connect by typing")] = true, [_("Connect again")] = true, [_("Connect")] = true,
    [_("Disconnect")] = true, [_("Disconnect from Memos")] = true, [_("Sign in")] = true, [_("Sign out")] = true,
    [_("Sign in with QR code")] = true, [_("Sign in by typing")] = true,
    [_("Connect to Grimmory by typing")] = true, [_("Connect to BookOrbit by typing")] = true, [_("Single sign-on (SSO)")] = true,
    [_("Plex: sign in with a code")] = true, [_("Plex: sign in with QR code")] = true, [_("Sign out of Plex")] = true,
}

--- A service's settings page (`items`) as shown while the hub looks after
--- its sign-in: a first line saying so, and the rows that would sign in or
--- disconnect greyed out. Everything else on the page works as before.
function Hub.markManaged(plugin, area, items)
    local ok, managed = pcall(Hub.managed, plugin)
    if not ok or not managed[area] or type(items) ~= "table" then return items end
    local function grey(list, depth)
        for _i, item in ipairs(list) do
            if type(item) == "table" then
                if type(item.text) == "string" and SIGN_IN_ROWS[item.text] then
                    item.enabled, item.enabled_func, item.gz_managed = false, nil, true
                end
                if type(item.sub_item_table) == "table" and depth < 3 then grey(item.sub_item_table, depth + 1) end
            end
        end
    end
    grey(items, 0)
    table.insert(items, 1, { text = _("Managed by your hub"), enabled = false, gz_managed = true, separator = true,
        help_text = Hub.managedText() })
    return items
end

--- Why no sign-ins could be taken from the hub, in words, when there's
--- something the reader can do about it; nil otherwise.
function Hub.vaultWhy(why)
    if why == "no_key" then
        return _("Checked in. This device is still waiting for its key, so it can't take sign-ins from the hub yet.\n\nOn the hub's page, unlock the padlock at the top (already unlocked: open it and press Look for new Kindles), then check in here again.")
    end
    if why == "locked" then
        return _("Checked in, but the key the hub holds for this device isn't sealed for it. On the hub's page, open the padlock and check that this device's key name matches the one in these settings.")
    end
    return nil
end

--- Why nothing was sent to the hub, or nothing taken from it, for its safety; nil for other reasons.
function Hub.unsafeWhy(why)
    if why == "not_https" then
        return _("Nothing was sent: the hub's address starts with http://, so everything would travel unencrypted. Leave the hub and join again with its https:// address.")
    end
    if why == "certificate" then
        return _("Nothing was sent: the hub's certificate couldn't be checked (it isn't signed by an authority this device trusts, or isn't for this address).")
    end
    if why == "not_our_hub" then
        return _("The answer didn't come from the hub this device joined, so it wasn't taken. If the hub was set up again, leave it and join again with a new code.")
    end
    return nil
end

--- Tell the reader what came from the hub.
function Hub.announce(result)
    local lines = {}
    if #result.connected > 0 then lines[#lines + 1] = T(_("From your hub: signed in to %1."), table.concat(result.connected, ", ")) end
    if #result.failed > 0 then lines[#lines + 1] = T(_("From your hub: the sign-in for %1 didn't work. Check it on the hub's page (Users, then your name)."), table.concat(result.failed, ", ")) end
    if #lines > 0 then
        UIManager:show(require("ui/widget/infomessage"):new{ text = table.concat(lines, "\n"), timeout = #result.failed > 0 and 8 or 4 })
    end
end

--- Check in now, in the background. opts.force: whatever the last time.
--- on_done(true), or (false, why): "not_connected", "recent", "busy",
--- "usb", "unreachable", "removed" (the portal took this device out), "http_<code>".
function Hub.checkin(plugin, opts, on_done)
    opts = opts or {}
    local function finish(ok, why) if on_done then on_done(ok, why) end end
    if not Hub.connected(plugin) then return finish(false, "not_connected") end
    if require("gzreader_net").usb then return finish(false, "usb") end
    local st = plugin.store.hub
    local since = os.time() - (tonumber(st.at) or 0)
    if not opts.force and since >= 0 and since < Hub.CHECK_EVERY then return finish(false, "recent") end
    if Hub.busy then return finish(false, "busy") end
    Hub.busy = true
    local server, token, sent = st.server, st.token, Hub.report(plugin)
    local who = { id = st.id, token = token }
    require("gzreader_async").run({ hub = true }, function() return post(server, "/api/v1/checkin", sent, who) end, function(status, data)
        Hub.busy = false
        if not Hub.connected(plugin) or plugin.store.hub.token ~= token then return finish(false, "not_connected") end
        if status == 401 then
            -- taken out in the portal: nothing to check in to any more
            plugin.store.hub = nil
            plugin:save()
            Log.info("hub: this device was removed at the hub; disconnected")
            return finish(false, "removed")
        end
        if type(status) ~= "number" then
            Log.info("hub: check-in didn't get through:", tostring(data or "unreachable"))
            local why = tostring(data or "")
            return finish(false, (why == "not_https" or why == "certificate" or why == "not_our_hub") and why or "unreachable")
        end
        if status >= 300 then
            Log.warn("hub: check-in refused:", status)
            return finish(false, "http_" .. status)
        end
        Hub.apply(plugin, data, sent)
        Log.info("hub: checked in")
        finish(true)
    end, "hub check-in")
end

--- Wi-Fi came up (main.lua).
function Hub.onNetworkConnected(plugin) Hub.checkin(plugin) end

--- Started or woken (main.lua): Wi-Fi on already, a check-in (if CHECK_EVERY has passed); off, and the last one
--- over STALE_AFTER old, Wi-Fi turned on for one, quietly (left off when Wi-Fi is set to Off). Also keeps a check-in
--- every CHECK_EVERY while awake with Wi-Fi on (`Hub.keepTicking`). (owner, 2026-12-18: a Paperwhite "Last seen 7
--- days ago": a Kindle only checked in when Wi-Fi came up.)
function Hub.onWake(plugin)
    if not Hub.connected(plugin) then return end
    Hub.keepTicking(plugin)
    if Net().usb then return end
    if Net().connected() then return Hub.checkin(plugin) end
    local since = os.time() - (tonumber(plugin.store.hub.at) or 0)
    -- (a clock set back since: as good as stale; a Kindle's can be years off)
    if since >= 0 and since < Hub.STALE_AFTER then return end
    Log.info("hub: last check-in", since >= 0 and math.floor(since / 3600) or "?", "h ago: Wi-Fi on for one")
    Net().run(function() Hub.checkin(plugin) end, { quiet = true, reason = "the hub's check-in" })
end

--- While awake: every CHECK_EVERY, a check-in when Wi-Fi is on (it isn't turned on for it). Once per run; the timer
--- doesn't run while the Kindle sleeps.
function Hub.keepTicking(plugin)
    if Hub.tick then return end
    Hub.tick = function()
        if Hub.connected(plugin) and require("gzreader_net").connected() then Hub.checkin(plugin) end
        UIManager:scheduleIn(Hub.CHECK_EVERY, Hub.tick)
    end
    UIManager:scheduleIn(Hub.CHECK_EVERY, Hub.tick)
end

---------------------------------------------------------------- on the device

function Hub.aboutText()
    return _("A GZreader hub is a small server of your own that the GZreaders of a household check in to. Its page lists each device with its name, when it was last seen, its battery and which accounts it's connected to, and can turn Install updates automatically on or off for it.\n\nTo join: open the hub's page, press Add a Kindle under your name, and enter the hub's address and the code shown there, here or on the setup page.\n\nThe hub gets this device's name, model, GZreader version, battery, free storage and memory, firmware, the last warning in its log and the names of its connected accounts. It never gets a password, key or token it can read: sign-ins a manager keeps there for your devices are encrypted before they reach it.")
end

--- Connect with QR code: the setup page, at its Hub tab.
function Hub.qrConnect(plugin, after)
    Net().run(function()
        require("gzreader_phone").open(plugin, { section = "devicehub", on_close = function(changes)
            if changes.devicehub and after then after() end
        end })
    end, { reason = "connecting to the hub" })
end

--- The address and the code typed on the device.
function Hub.typeConnect(plugin, after)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local d
    d = MultiInputDialog:new{
        title = _("Connect to a hub"),
        fields = {
            { description = _("Hub address"), text = store(plugin).server or "", hint = "hub.example.com" },
            { description = _("Code"), text = "", hint = _("from the hub: Add a Kindle") },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                Net().run(function()
                    local ok, err = Hub.connect(plugin, f[1], f[2])
                    if ok then
                        info(T(_("Joined the hub as “%1”."), Hub.name(plugin)), 3)
                        if after then after() end
                    else
                        info(err)
                    end
                end, { reason = "connecting to the hub" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- Type a new name for this device.
function Hub.askName(plugin, after)
    local InputDialog = require("ui/widget/inputdialog")
    local d
    d = InputDialog:new{
        title = _("Device name"),
        input = Hub.name(plugin),
        description = _("How this device is listed at the hub."),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local name = d:getInputText()
                UIManager:close(d)
                if Hub.rename(plugin, name) then
                    Net().run(function() Hub.checkin(plugin, { force = true }) end, { reason = "the hub", quiet = true })
                    if after then after() end
                end
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
end

--- When this device last checked in, in words.
function Hub.seenText(plugin)
    local at = tonumber(store(plugin).at)
    if not at then return _("Not checked in yet") end
    local gap = os.time() - at
    if gap < 0 or gap < 90 then return _("Checked in just now") end
    if gap < 3600 then return T(_("Checked in %1 min ago"), math.floor(gap / 60)) end
    if gap < 86400 then return T(_("Checked in %1 h ago"), math.floor(gap / 3600)) end
    return T(_("Checked in %1 days ago"), math.floor(gap / 86400))
end

--- Settings → Accounts and services → Device hub.
function Hub.settingsItems(plugin)
    local function closeTouchMenu(tm) if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end end
    local function redraw(tm) if tm and tm.updateItems then pcall(tm.updateItems, tm) end end
    if not Hub.connected(plugin) then
        return {
            { text = _("Not connected to a hub"), enabled = false, separator = true },
            { text = _("Connect with QR code"), callback = function(tm) closeTouchMenu(tm); Hub.qrConnect(plugin) end },
            { text = _("Connect by typing"), callback = function(tm) closeTouchMenu(tm); Hub.typeConnect(plugin) end },
            { text = _("About the hub"), keep_menu_open = true, callback = function() info(Hub.aboutText()) end },
        }
    end
    local items = {
        {
            text_func = function()
                local st = store(plugin)
                return T(_("Connected: %1"), host(st.server) or "?") .. (st.owner and (" · " .. st.owner) or "")
            end,
            enabled = false,
        },
        { text_func = function() return Hub.seenText(plugin) end, enabled = false, separator = true },
        {
            text = _("Device name"),
            mandatory_func = function() return Hub.name(plugin) end,
            help_text = _("How this device is listed at the hub. It can be changed here or at the hub; a change reaches the other side at the next check-in."),
            keep_menu_open = true,
            callback = function(tm) Hub.askName(plugin, function() redraw(tm) end) end,
        },
        {
            text = _("Check in now"),
            keep_menu_open = true,
            callback = function(tm)
                Net().run(function()
                    Hub.checkin(plugin, { force = true }, function(ok, why)
                        if ok then
                            info(_("Checked in."), 2)
                            -- (asked for by hand: sign-ins that didn't work before are tried again, and a reason is given when none can be taken)
                            if not store(plugin).vault_off then
                                Hub.fetchVault(plugin, { force = true }, function(_ok, reason) local text = Hub.vaultWhy(reason); if text then info(text) end end)
                            end
                        elseif why == "removed" then
                            info(_("This device was removed at the hub. Join again with a new code."))
                        elseif Hub.unsafeWhy(why) then
                            info(Hub.unsafeWhy(why))
                        else
                            info(_("Couldn't reach the hub."), 3)
                        end
                        redraw(tm)
                    end)
                end, { reason = "the hub" })
            end,
        },
        {
            text = _("Sign-ins from the hub"),
            help_text = _("The hub can keep the sign-ins of your services (Books, Notes, Photos, Recipes, House, Calendar, AI), so each of your devices picks them up, also when one changes. They're encrypted before they reach the hub; this device opens them with a key of its own and signs in as if you had typed them. Off: this device keeps the sign-ins it has and takes none from the hub."),
            checked_func = function() return not store(plugin).vault_off end,
            callback = function()
                local st = plugin.store.hub
                st.vault_off = not st.vault_off and true or nil
                plugin:saveSoon()
                Log.info("hub: sign-ins from the hub", st.vault_off and "off" or "on")
                if not st.vault_off then Net().run(function() Hub.fetchVault(plugin, { force = true }) end, { reason = "the hub", quiet = true }) end
            end,
        },
        {
            text = _("This device's key"),
            mandatory_func = function() return Hub.keyName(plugin) or _("none") end,
            help_text = _("The short name of this device's key. The hub's Credentials page shows the same name beside this device: if they match, sign-ins are sealed for this device and no other."),
            keep_menu_open = true,
            callback = function()
                info(T(_("This device's key: %1\n\nThe hub's Credentials page shows the same name beside this device. If they match, sign-ins kept at the hub are sealed for this device and no other."), Hub.keyName(plugin) or _("none")))
            end,
        },
        {
            text = _("Send sign-ins to the hub"),
            help_text = _("Sends sign-ins this device already has (Books with BookOrbit, Notes, Photos, Recipes, House, Calendar, AI) to the hub, so your other devices pick them up. You tick which. They're sealed on this device with your key before they leave it: the hub keeps them but can't read them. Books with Grimmory can't be sent: this device doesn't keep that password."),
            sub_item_table_func = function() return Hub.sendItems(plugin) end,
        },
        {
            text = _("Backups"),
            help_text = _("Back this Kindle up to the hub (GZreader's settings and game progress, KOReader's settings, reading statistics, the vocabulary builder), now or every day or week, and take a backup of one of your Kindles onto this one."),
            sub_item_table_func = function() return require("gzreader_hubbackup").settingsItems(plugin) end,
        },
        { text = _("About the hub"), keep_menu_open = true, callback = function() info(Hub.aboutText()) end, separator = true },
        {
            text = _("Disconnect"),
            keep_menu_open = true,
            callback = function(tm)
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = _("Disconnect from the hub? This device is taken off the hub's list. Its accounts and settings stay as they are."),
                    ok_text = _("Disconnect"),
                    ok_callback = function()
                        Hub.disconnect(plugin)
                        closeTouchMenu(tm)
                    end,
                })
            end,
        },
    }
    -- (Share Wi-Fi networks: Kindles only)
    require("gzreader_hubwifi").addSettings(plugin, items)
    return items
end

return Hub
