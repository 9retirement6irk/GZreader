--[[--
Wi-Fi networks shared between every Kindle on the device hub.

The hub keeps one list of Wi-Fi networks for all its Kindles (whoever's
they are), sealed with the household key: a key the hub's vault page makes
once (static/vault.js) and seals for each person under their own vault key,
as their vault item "house". A Kindle that has been handed its person's key
(gzreader_hubvault.lua) opens the household key with it, and with that the
list. The hub keeps the list but can't read it. Each Kindle adds the
networks saved on it (those whose password wifid hands back:
gzreader_wifiprofiles.lua) and saves the ones it hasn't got.

- A network saved on one Kindle (in its own Wi-Fi settings, or on the phone
  setup page's Wi-Fi tab) is saved on every other Kindle of the hub at its
  next check-in.
- A password changed on one Kindle replaces the old one on the others.
- A network forgotten on a Kindle comes off the hub's list: the other
  Kindles keep theirs; a new Kindle doesn't get it.
- One taken off the list on the hub's page isn't given out again; Kindles
  that have it keep it. One added there is saved on every Kindle.
- The network a Kindle is on right now is never replaced from the hub.

Which side changed: after each sync this Kindle keeps, for each network
both sides agreed on, a keyed hash of its name and one of its name with
its password (`seen`: HMAC-SHA-256 under a random key of this Kindle's,
both kept with the sign-ins, off the USB drive; no name is kept). One here
that still matches what was seen but differs at the hub changed at the
hub; the other way round, here. One the hub has, that this Kindle saw but
no longer has, was forgotten here. The hub takes a new list only from a
Kindle that started from the one it has now (`base`); otherwise this one
looks again.

When: at a check-in, when the networks here changed since the last sync
(their digest, `wifi_here`), the hub's list did (the check-in's
`vault.shared`), or the household key has just come (`vault.house`); and
when a network is added or forgotten on the phone page's Wi-Fi tab.

Settings → Device hub → Share Wi-Fi networks (st.wifi_off) turns it off;
so does Sign-ins from the hub (st.vault_off). Names and passwords are
never logged.

store.hub: wifi_key, wifi_seen, wifi_here (kept with the sign-ins:
gzreader_secrets.lua), wifi_rev (the hub's list last brought together
with), wifi_house (the household key was found), wifi_off, wifi_at.

The list as sealed (label "gzhub:shared:wifi"): { v = 1, service = "wifi",
networks = { { name, psk } or { name, open = true } } }; the household key
(the vault's answer's `house`, apart from the sign-ins): { v = 1, service =
"house", key = <64 hex> }.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template
local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end

local HubWifi = {
    LABEL = "gzhub:shared:wifi", -- (what the list is sealed with, beside the household key)
    MAX = 30,        -- networks on the hub's list
    MAX_ADD = 20,    -- networks saved here from the hub at one time
    LIMIT = 8000,    -- bytes of the list as JSON, before it's sealed (the hub keeps up to 8192 sealed)
    SOON = 3,        -- seconds: a sync asked for starts this much later
    RETRY = 60,      -- seconds: a book is open, or a sync is under way: look again
    pending = nil,
    busy = false,
}

local function Hub() return require("gzreader_hub") end
local function Profiles() return require("gzreader_wifiprofiles") end
local function Spake() return require("gzreader_spake") end
local function store(plugin) return type(plugin.store.hub) == "table" and plugin.store.hub or nil end

--- Is sharing on, on a Kindle that can do it? (Whether it holds the household key is found out at the hub.)
function HubWifi.on(plugin)
    local st = store(plugin)
    return st ~= nil and Hub().connected(plugin) and not st.wifi_off and not st.vault_off and Profiles().available()
end

-- (this Kindle's key for its hashes: made once, kept with the sign-ins)
local function key(st)
    if type(st.wifi_key) ~= "string" or #st.wifi_key ~= 64 or not st.wifi_key:match("^%x+$") then
        st.wifi_key = Spake().hex(Spake().random(32))
    end
    return Spake().unhex(st.wifi_key)
end

local function mac(k, ...) return Spake().hex(Spake().hmac(k, table.concat({ ... }, "\0"))):sub(1, 16) end
local function nameMac(k, name) return mac(k, "n", name) end
local function versionMac(k, name, net) return mac(k, "v", name, net.open and "\1open" or (net.psk or "")) end

--- `seen` as kept ("name:version,…", hashes) and back.
function HubWifi.readSeen(s)
    local out = {}
    for id, v in tostring(s or ""):gmatch("(%x+):(%x+)") do out[id] = v end
    return out
end

function HubWifi.writeSeen(t)
    local parts = {}
    for id, v in pairs(t) do parts[#parts + 1] = id .. ":" .. v end
    table.sort(parts)
    return table.concat(parts, ",")
end

--- The networks saved here as { [name] = { psk } or { open = true } }, and
--- one whose password wifid doesn't hand back as { unknown = true }.
function HubWifi.here(list)
    local here = {}
    for _i, p in ipairs(list or {}) do
        if p.psk then here[p.name] = { psk = p.psk }
        elseif p.open then here[p.name] = { open = true }
        else here[p.name] = { unknown = true } end
    end
    return here
end

--- The hub's list, opened ({ networks = … }), as { [name] = { psk } or { open = true } }: anything else in it is left out.
function HubWifi.fromItem(d)
    local P = Profiles()
    local there = {}
    for _i, n in ipairs(type(d) == "table" and type(d.networks) == "table" and d.networks or {}) do
        local name = type(n) == "table" and n.name or nil
        if P.validName(name) and not there[name] then
            if n.open == true then
                there[name] = { open = true }
            elseif type(n.psk) == "string" and n.psk ~= "" and P.validPsk(n.psk) then
                there[name] = { psk = n.psk }
            end
        end
    end
    return there
end

--- The list to seal: { v, service, networks }, sorted by name, at most MAX networks and LIMIT bytes.
function HubWifi.item(list)
    local names = {}
    for name in pairs(list) do names[#names + 1] = name end
    table.sort(names)
    local nets = {}
    for _i, name in ipairs(names) do
        if #nets >= HubWifi.MAX then break end
        local n = list[name]
        nets[#nets + 1] = n.open and { name = name, open = true } or { name = name, psk = n.psk }
    end
    local Json = require("gzreader_json")
    while #nets > 0 and #Json.encode({ v = 1, service = "wifi", networks = nets }) > HubWifi.LIMIT do table.remove(nets) end
    return { v = 1, service = "wifi", networks = Json.list(nets) }
end

--- What to do, worked out from both sides (no lipc, no network): `here`
--- (HubWifi.here), `there` (HubWifi.fromItem), `seen` (HubWifi.readSeen),
--- `current` (the network the Kindle is on now) and `k` (the hashes' key).
--- Returns { add, replace = { { name, psk?, open? } } (to save here),
--- list = { [name] = net } (the hub's list after), changed (it differs from
--- the hub's now), seen = { [name hash] = version hash } (to keep),
--- after = { [name] = version hash } (kept once saved here) }.
function HubWifi.plan(here, there, seen, current, k)
    local plan = { add = {}, replace = {}, list = {}, changed = false, seen = {}, after = {} }
    local names, all = {}, {}
    for name in pairs(here) do all[name] = true end
    for name in pairs(there) do all[name] = true end
    for name in pairs(all) do names[#names + 1] = name end
    table.sort(names)
    for _i, name in ipairs(names) do
        local L, H = here[name], there[name]
        local id = nameMac(k, name)
        local S = seen[id]
        local vL = L and not L.unknown and versionMac(k, name, L) or nil
        local vH = H and versionMac(k, name, H) or nil
        if L and H then
            plan.list[name] = H
            if not vL or vL == vH then
                -- the same on both sides (or its password can't be read here: both stay as they are)
                plan.seen[id] = vL or S
            elseif S == vL and (not current or name == current) then
                -- Retry when the active network changes, even if both lists stay the same.
                plan.seen[id], plan.deferred = S, true
            elseif S == vL then
                -- unchanged here since the last time, changed at the hub: the hub's is saved here
                plan.replace[#plan.replace + 1] = { name = name, psk = H.psk, open = H.open }
                plan.seen[id], plan.after[name] = S, vH
            elseif S == vH or (S ~= vL and name == current) then
                -- changed here (or never compared, and the Kindle is on it now, so this one works): this Kindle's goes to the hub
                plan.list[name], plan.changed, plan.seen[id] = L, true, vL
            else
                -- (both changed, or never compared; or the hub's is newer but the Kindle is on this network now: left for later)
                plan.seen[id] = S
            end
        elseif L then
            if vL and S ~= vL then
                -- saved here since the last time, or changed here: to the hub's list
                plan.list[name], plan.changed, plan.seen[id] = L, true, vL
            else
                -- (its password can't be read here; or the hub had it and it was taken off its list since: kept here, not sent again)
                plan.seen[id] = S
            end
        elseif not S then
            -- new at the hub: saved here
            plan.list[name] = H
            plan.add[#plan.add + 1] = { name = name, psk = H.psk, open = H.open }
            plan.after[name] = vH
        elseif S == vH then
            -- this Kindle had it and doesn't any more: forgotten here, so off the hub's list
            plan.changed = true
        else
            -- (forgotten here, but changed at the hub meanwhile: it stays there, and isn't saved here again)
            plan.list[name], plan.seen[id] = H, S
        end
    end
    return plan
end

--- A digest of the networks here, to tell at a check-in whether they changed since the last sync.
function HubWifi.digest(k, here)
    local names = {}
    for name in pairs(here) do names[#names + 1] = name end
    table.sort(names)
    local parts = {}
    for _i, name in ipairs(names) do
        local net = here[name]
        parts[#parts + 1] = net.unknown and mac(k, "u", name) or versionMac(k, name, net)
    end
    return mac(k, "d", table.concat(parts, ","))
end

local function reading()
    local ok, RUI = pcall(require, "apps/reader/readerui")
    return ok and type(RUI) == "table" and RUI.instance ~= nil
end

-- (the networks from the hub saved here: added and replaced, up to MAX_ADD; how many were, how many weren't)
local function apply(plan, k)
    local todo = {}
    for _i, n in ipairs(plan.replace) do todo[#todo + 1] = n end
    for _i, n in ipairs(plan.add) do todo[#todo + 1] = n end
    local saved, failed = 0, 0
    for i, n in ipairs(todo) do
        if i > HubWifi.MAX_ADD then break end
        if Profiles().add(n.name, n.psk) then
            saved = saved + 1
            plan.seen[nameMac(k, n.name)] = plan.after[n.name]
        else
            failed = failed + 1
        end
    end
    return saved, failed
end

local function say(saved, failed, quiet)
    if quiet or (saved == 0 and failed == 0) then return end
    local lines = {}
    if saved > 0 then
        lines[#lines + 1] = T(N_("From your hub: a Wi-Fi network was saved on this Kindle. It connects by itself when it's in range.",
            "From your hub: %1 Wi-Fi networks were saved on this Kindle. They connect by themselves when they're in range.", saved), saved)
    end
    if failed > 0 then
        lines[#lines + 1] = T(N_("A Wi-Fi network from your hub couldn't be saved on this Kindle.",
            "%1 Wi-Fi networks from your hub couldn't be saved on this Kindle.", failed), failed)
    end
    UIManager:show(require("ui/widget/infomessage"):new{ text = table.concat(lines, "\n"), timeout = failed > 0 and 6 or 4 })
end

--- The household key (32 bytes): the vault's answer's `house` ({ sealed, rev }, sealed under the person's key like a
--- sign-in), opened; nil when it isn't there (yet).
function HubWifi.houseKey(vault_key, person, house)
    if type(house) ~= "table" or type(house.sealed) ~= "string" then return nil end
    local opened = require("gzreader_hubvault").openItem(vault_key, person, { service = "house", sealed = house.sealed })
    local hex = type(opened) == "table" and opened.key or nil
    if type(hex) == "string" and #hex == 64 and hex:match("^%x+$") then return Spake().unhex(hex:lower()) end
    return nil
end

--- The hub's list sealed with the household key, opened: { networks = … }, or nil when it can't be.
function HubWifi.open(house, sealed)
    local plain = type(sealed) == "string" and Spake().open(house, sealed, HubWifi.LABEL) or nil
    if not plain then return nil end
    local ok, data = pcall(require("gzreader_json").decode, plain)
    return ok and type(data) == "table" and data.service == "wifi" and data or nil
end

--- Bring this Kindle's networks and the hub's list together, now (in the
--- background; the networks are saved here on the screen's thread, a
--- moment each). opts.force: also while a book is open; opts.quiet: no
--- message. on_done(ok, why, result) with result = { saved, failed, sent
--- (the hub's list was changed), networks (on it) }; why: "off", "usb",
--- "busy", "reading", "unreadable" (wifid didn't answer), "not_connected",
--- "removed", "unreachable", "no_key" (this Kindle hasn't been handed its
--- key), "locked", "no_house" (no household key yet: the hub's page makes
--- it when its padlock is next opened), "changed" (another Kindle sent its
--- list meanwhile: looked at again soon).
function HubWifi.sync(plugin, opts, on_done)
    opts = opts or {}
    local function finish(ok, why, result) if on_done then on_done(ok, why, result) end end
    if not HubWifi.on(plugin) then return finish(false, "off") end
    if require("gzreader_net").usb then return finish(false, "usb") end
    local H = Hub()
    if HubWifi.busy then return finish(false, "busy") end
    if not opts.force and reading() then return finish(false, "reading") end
    -- (a Kindle on Wi-Fi has at least the network it's on: none at all means wifid didn't answer, and nothing is taken off the hub's list for it)
    local first = Profiles().list()
    if not first or #first == 0 then return finish(false, "unreadable") end
    local st = store(plugin)
    local server, token, who = st.server, st.token, { id = st.id, token = st.token }
    HubWifi.busy = true
    local Async = require("gzreader_async")
    Async.run({ hub = true }, function() return H.request("GET", server, "/api/v1/vault", nil, who) end, function(status, data)
        local function stop(why)
            HubWifi.busy = false
            if why ~= "not_connected" then Log.info("hub: Wi-Fi networks not shared this time:", why) end
            return finish(false, why)
        end
        if not H.connected(plugin) or store(plugin).token ~= token then return stop("not_connected") end
        if status == 401 then return stop("removed") end
        if type(status) ~= "number" or status >= 300 or type(data) ~= "table" then return stop("unreachable") end
        st = store(plugin)
        if type(data.key) ~= "table" then return stop("no_key") end
        local vault_key = st.priv and st.pub and require("gzreader_hubvault").openKey(st.priv, st.pub, data.key, data.device)
        if not vault_key then return stop("locked") end
        local list = Profiles().list()
        if not list or #list == 0 then return stop("unreadable") end
        local k = key(st)
        local house = HubWifi.houseKey(vault_key, data.person, data.house)
        if not house then
            -- (looked at again when the household key comes, the check-in's vault.house, or the networks here change)
            st.wifi_house, st.wifi_here = nil, HubWifi.digest(k, HubWifi.here(list))
            return stop("no_house")
        end
        st.wifi_house = true
        local item
        for _i, it in ipairs(type(data.shared) == "table" and data.shared or {}) do
            if type(it) == "table" and it.service == "wifi" then item = it end
        end
        local opened = item and HubWifi.open(house, item.sealed) or nil
        -- (no list at the hub, or one sealed with another household key: started again from what's here)
        local fresh = item ~= nil and opened == nil
        local seen = opened and HubWifi.readSeen(st.wifi_seen) or {}
        if fresh then Log.warn("hub: the shared Wi-Fi networks couldn't be opened with the household key: a new list is started") end
        local current = Profiles().current()
        local plan = HubWifi.plan(HubWifi.here(list), opened and HubWifi.fromItem(opened) or {}, seen, current, k)
        local saved, failed = apply(plan, k)
        local result = { saved = saved, failed = failed, sent = false }
        local base = item and tonumber(item.rev) or 0
        -- (kept once the hub has the list: the networks here now, and what both sides agree on)
        local function keep(rev)
            local here = HubWifi.digest(k, HubWifi.here(Profiles().list() or list))
            -- Store only a keyed fingerprint of the active network, and only while waiting.
            if plan.deferred then here = here .. ":" .. nameMac(k, current or "") end
            if saved + failed < #plan.add + #plan.replace or failed > 0 then here = nil end
            st.wifi_here = here
            st.wifi_seen = HubWifi.writeSeen(plan.seen)
            st.wifi_rev, st.wifi_at = rev, os.time()
            plugin:saveSoon()
        end
        if not plan.changed and not (fresh and next(plan.list) ~= nil) then
            HubWifi.busy = false
            keep(base)
            result.networks = opened and #HubWifi.item(plan.list).networks or 0
            if saved + failed > 0 then Log.info("hub: Wi-Fi networks from the hub:", saved, "saved here,", failed, "not") end
            say(saved, failed, opts.quiet)
            return finish(true, nil, result)
        end
        local payload = HubWifi.item(plan.list)
        local n = #payload.networks
        local sealed = Spake().seal(house, require("gzreader_json").encode(payload), HubWifi.LABEL)
        Async.run({ hub = true }, function()
            return H.request("POST", server, "/api/v1/vault/item",
                { service = "wifi", label = n .. (n == 1 and " network" or " networks"), sealed = sealed, base = base }, who)
        end, function(code, answer)
            HubWifi.busy = false
            if not H.connected(plugin) or store(plugin).token ~= token then return finish(false, "not_connected") end
            say(saved, failed, opts.quiet)
            if code == 409 and type(answer) == "table" and answer.error == "changed" then
                -- (another Kindle sent its list meanwhile: brought together again with that one, in a moment)
                Log.info("hub: the shared Wi-Fi networks changed meanwhile: looked at again")
                return finish(false, "changed", result)
            end
            if code ~= 200 or type(answer) ~= "table" or not tonumber(answer.rev) then
                -- (what was saved here stays; nothing is marked as agreed, so the list goes again next time)
                Log.warn("hub: Wi-Fi networks couldn't be sent to the hub: http", tostring(code))
                return finish(false, code == 409 and "no_key" or "unreachable", result)
            end
            keep(tonumber(answer.rev))
            result.sent, result.networks = true, n
            Log.info("hub: Wi-Fi networks shared:", n, "on the hub's list;", saved, "saved here from it")
            finish(true, nil, result)
        end, "hub wifi send")
    end, "hub wifi")
end

--- A sync in a moment (once; again later while a book is open or another is under way).
function HubWifi.soon(plugin, delay)
    if HubWifi.pending or not HubWifi.on(plugin) then return end
    HubWifi.pending = function()
        HubWifi.pending = nil
        HubWifi.sync(plugin, nil, function(_ok, why)
            if why == "busy" or why == "reading" then HubWifi.soon(plugin, HubWifi.RETRY) end
            if why == "changed" then HubWifi.soon(plugin) end
        end)
    end
    UIManager:scheduleIn(delay or HubWifi.SOON, HubWifi.pending)
end

--- After a check-in (gzreader_hub.lua's Hub.apply; `v`: its answer's `vault`): a sync when the household key
--- has come, or the hub's list changed, or the networks here did, since the last one.
function HubWifi.checkin(plugin, v)
    if not HubWifi.on(plugin) then return end
    local st = store(plugin)
    if type(st.box) ~= "table" then return end -- (no key handed to this Kindle yet: the household key can't be opened)
    v = type(v) == "table" and v or {}
    if v.house == true and not st.wifi_house then return HubWifi.soon(plugin) end
    if st.wifi_house and tonumber(v.shared) and tonumber(v.shared) ~= (tonumber(st.wifi_rev) or 0) then return HubWifi.soon(plugin) end
    local list = Profiles().list()
    if not list or #list == 0 then return end
    local k = key(st)
    local here = HubWifi.digest(k, HubWifi.here(list))
    if st.wifi_here and st.wifi_here:find(":", 1, true) then
        here = here .. ":" .. nameMac(k, Profiles().current() or "")
    end
    if st.wifi_here ~= here then HubWifi.soon(plugin) end
end

--- The phone page's Wi-Fi tab: whether networks saved here are shared, in a word: "on", "waiting" (no key
--- or no household key here yet), "off" (turned off), or nil (no hub, or not a Kindle that can).
function HubWifi.status(plugin)
    local st = store(plugin)
    if not st or not Hub().connected(plugin) or not Profiles().available() then return nil end
    if st.wifi_off or st.vault_off then return "off" end
    return st.box and st.wifi_house and "on" or "waiting"
end

--- Settings → Device hub: Share Wi-Fi networks, before Backups (Kindles only).
function HubWifi.addSettings(plugin, items)
    if not Profiles().available() then return end
    local item = {
        text = _("Share Wi-Fi networks"),
        help_text = _("Every Kindle on the hub shares its Wi-Fi networks: a network saved on one (in its Wi-Fi settings, or on the phone setup page) is saved on the others at their next check-in, and a changed password reaches them too. The list is sealed with the household key before it leaves the Kindle: the hub keeps it but can't read it. A network forgotten here comes off the hub's list; the other Kindles keep theirs. Off: this Kindle neither sends its networks nor takes the hub's."),
        checked_func = function() return not (store(plugin) or {}).wifi_off end,
        callback = function()
            local st = plugin.store.hub
            st.wifi_off = not st.wifi_off and true or nil
            plugin:saveSoon()
            Log.info("hub: sharing Wi-Fi networks", st.wifi_off and "off" or "on")
            if not st.wifi_off then
                st.wifi_here = nil -- (looked at again at once)
                HubWifi.soon(plugin, 1)
            end
        end,
    }
    local at = #items + 1
    for i, it in ipairs(items) do
        if it.text == _("Backups") then at = i; break end
    end
    table.insert(items, at, item)
end

return HubWifi
