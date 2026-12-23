-- Wi-Fi networks: the Kindle's saved networks through its Wi-Fi service
-- (gzreader_wifiprofiles.lua, against a stand-in for wifid over lipc), the
-- phone setup page's Wi-Fi tab (gzreader_phone.lua, gzreader_pairpage.lua),
-- and the networks every Kindle of the device hub shares
-- (gzreader_hubwifi.lua: the household key, the sealed list, which side
-- changed), against a stand-in for the hub's vault API. The sealing is the
-- real thing (gzreader_hubvault.lua, gzreader_spake.lua: libcrypto).
--   luajit wifi_test.lua <repo> <tests lib>
local REPO, LIB = arg[1], arg[2]
local PLUGIN = REPO .. "/plugins/gzreader.koplugin"
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. package.path

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

---------------------------------------------------------------- stand-ins
local dkjson = require("dkjson")
local logged = {}
local function line(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    logged[#logged + 1] = table.concat(parts, " ")
end
package.loaded["gzreader_log"] = { info = line, warn = line, err = line, dbg = line, enabled = true }
package.loaded["gettext"] = setmetatable({ ngettext = function(one, many, n) return n == 1 and one or many end },
    { __call = function(_t, s) return s end })
package.loaded["gzreader_json"] = { encode = function(v) return dkjson.encode(v) end, decode = function(s) return (dkjson.decode(s)) end,
    list = function(t) return setmetatable(t, { __jsontype = "array" }) end }
package.loaded["ffi/util"] = {
    template = function(s, ...)
        local args = { ... }
        return (s:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
    end,
    usleep = function() end,
}
local shown, scheduled = {}, {}
package.loaded["ui/uimanager"] = {
    show = function(_s, w) shown[#shown + 1] = w end,
    close = function() end,
    scheduleIn = function(_s, delay, fn) scheduled[#scheduled + 1] = { delay = delay, fn = fn } end,
    unschedule = function() end,
    nextTick = function(_s, fn) fn() end,
}
package.loaded["ui/widget/infomessage"] = { new = function(_s, o) return o end }
package.loaded["ui/network/manager"] = {}
package.loaded["libs/libkoreader-lfs"] = {}
package.loaded["util"] = {}
package.loaded["device"] = { isKindle = function() return true end, screen = {} }
package.loaded["gzreader_net"] = { usb = false }
package.loaded["gzreader_usbsync"] = { noWifi = function() return false end }
package.loaded["apps/reader/readerui"] = { instance = nil }
package.loaded["gzreader_async"] = { run = function(_api, fn, on_done) on_done(fn()) end }

local Spake = require("gzreader_spake")
local Vault = require("gzreader_hubvault")
local Profiles = require("gzreader_wifiprofiles")
Profiles.sleep = function() end

-- wifid: its saved networks (profileData), the one it's on (currentEssid), its last scan (scanList), createProfile,
-- deleteProfile (a name, or with `by_number` only a number), scan and scanState
local function hasharray(rows)
    local ha = { rows = rows or {} }
    function ha.add_hash(self) self.rows[#self.rows + 1] = {} end
    function ha.put_string(self, i, k, v) self.rows[i + 1][k] = v end
    function ha.put_int(self, i, k, v) self.rows[i + 1][k] = v end
    function ha.to_table(self)
        local out = {}
        for i, r in ipairs(self.rows) do
            local c = {}
            for k, v in pairs(r) do c[k] = v end
            out[i] = c
        end
        return out
    end
    function ha.destroy(self) self.gone = true end
    return ha
end

local function Wifid(profiles, current, scan)
    local w = { profiles = profiles or {}, current = current, scan = scan or {}, made = {}, opened = 0, closed = 0, next_id = 100 }
    function w.open()
        if w.down then return nil, "lipc" end
        w.opened = w.opened + 1
        local h = {}
        function h.new_hasharray() return hasharray() end
        function h.access_hash_property(_h, service, prop, input)
            assert(service == "com.lab126.wifid")
            if prop == "profileData" then
                if w.unreadable then error("LipcAccessHasharrayProperty failed") end
                if w.nil_profile then return nil, "no reply", 1 end
                local rows = {}
                for i, p in ipairs(w.profiles) do
                    rows[i] = { essid = p.essid, netid = p.netid, psk = not w.hide_psk and p.psk or nil, secured = p.secured, smethod = p.smethod, key_mgmt = p.key_mgmt }
                end
                return hasharray(rows)
            elseif prop == "createProfile" then
                local r = input.rows[1]
                if w.refuse and (w.refuse == true or w.refuse == r.psk) then error("refused") end
                w.made[#w.made + 1] = r
                w.next_id = w.next_id + 1
                table.insert(w.profiles, { essid = r.essid, psk = r.psk, secured = r.secured, netid = w.next_id })
                return hasharray()
            elseif prop == "currentEssid" then
                return hasharray({ { essid = w.current or "" } })
            elseif prop == "scanList" then
                return hasharray(w.scan)
            end
            error("unknown property")
        end
        function h.set_string_property(_h, _service, prop, value)
            if prop == "deleteProfile" then
                if w.by_number then error("refused") end
                for i, p in ipairs(w.profiles) do
                    if p.essid == value then table.remove(w.profiles, i); return end
                end
            elseif prop == "scan" then
                if w.no_scan then return nil, "unavailable", 1 end
                w.polls = 0
            end
        end
        function h.set_int_property(_h, _service, prop, value)
            if prop == "deleteProfile" then
                for i, p in ipairs(w.profiles) do
                    if p.netid == value then table.remove(w.profiles, i); return end
                end
            end
        end
        function h.get_string_property(_h, _service, prop)
            if prop == "scanState" then
                if w.no_state then return nil, "unavailable", 1 end
                w.polls = (w.polls or 0) + 1
                return w.polls < 3 and "scanning" or "idle"
            end
        end
        function h.close() w.closed = w.closed + 1 end
        return h
    end
    return w
end

local function use(w) Profiles.open_lipc = w.open end
local function profile(w, name)
    for _i, p in ipairs(w.profiles) do if p.essid == name then return p end end
end

---------------------------------------------------------------- the Kindle's networks
print("== the Kindle's saved networks (wifid over lipc)")
local wd = Wifid({
    { essid = "Example Home", psk = "home-password-1", netid = 1, secured = "yes" },
    { essid = "Example Cafe", netid = 2, secured = "no" },
    { essid = "Amazon Saved", netid = 3, secured = "yes" }, -- (its password not handed back)
    { essid = "Example Home", psk = "home-password-1", netid = 4 },
}, "Example Home", {
    { essid = "Example Home", signal = 3, signal_max = 5, key_mgmt = "WPA2-PSK" },
    { essid = "Example Home", signal = 5, signal_max = 5, key_mgmt = "WPA2-PSK" },
    { essid = "Example Guest", signal = 2, signal_max = 5, key_mgmt = "NONE" },
    { essid = "", signal = 4, signal_max = 5 },
})
use(wd)
check(Profiles.available(), "a Kindle whose Wi-Fi service can be asked")
local list = Profiles.list()
check(#list == 3 and list[1].name == "Example Home" and list[1].psk == "home-password-1" and list[2].open == true and list[2].psk == nil
    and list[3].psk == nil and list[3].open == nil, "the saved networks: each name once; a password when wifid hands it back, an open one, one whose password it keeps")
check(wd.opened == wd.closed and wd.opened > 0, "every lipc handle is closed again")
check(Profiles.current() == "Example Home", "the network the Kindle is on")
local near = Profiles.inRange()
check(#near == 2 and near[1].name == "Example Home" and near[1].signal == 100 and near[1].secured and near[2].name == "Example Guest" and not near[2].secured,
    "the networks in range: each once at its strongest, strongest first, nameless ones left out, which need a password")
check(Profiles.validName("x") and not Profiles.validName("") and not Profiles.validName(string.rep("a", 33)) and not Profiles.validName("a\nb"),
    "a network's name: 1 to 32 bytes, one line")
check(Profiles.validPsk("") and Profiles.validPsk("12345678") and Profiles.validPsk(string.rep("ab", 32)) and not Profiles.validPsk("1234567")
    and not Profiles.validPsk(string.rep("g", 64)) and not Profiles.validPsk("tab\there!"), "a password: 8 to 63 characters, or 64 hex digits; empty for an open network")

local ok = Profiles.add("Example New", "new-password-1")
local made = wd.made[#wd.made]
check(ok and made.essid == "Example New" and made.secured == "yes" and made.psk == "new-password-1" and made.store_nw_user_pref == 0,
    "a network saved: wifid's createProfile, as KOReader saves one (not for Amazon to keep its password)")
ok = Profiles.add("Example Open", "")
check(ok and wd.made[#wd.made].secured == "no" and wd.made[#wd.made].psk == nil, "an open network: saved without a password")
local before = #wd.made
check(Profiles.add("Example New", "new-password-1") and #wd.made == before, "the same network again: nothing to do")
ok = Profiles.add("Example New", "changed-password")
check(ok and profile(wd, "Example New").psk == "changed-password" and #wd.made == before + 1, "a new password: the old one forgotten, the new one saved")
wd.refuse = "third-password"
local why
ok, why = Profiles.add("Example New", "third-password")
wd.refuse = false
check(not ok and why == "refused" and profile(wd, "Example New") and profile(wd, "Example New").psk == "changed-password",
    "wifid refuses the new one: the old one is put back")
check(select(2, Profiles.add("", "x")) == "name" and select(2, Profiles.add("Short", "1234")) == "password", "a bad name or password isn't sent to wifid")
wd.by_number = true
ok = Profiles.forget("Example Open")
wd.by_number = nil
check(ok and not profile(wd, "Example Open"), "forgotten: by its number where wifid won't take its name (as ZenOS's menu does)")
check(Profiles.forget("Not Saved"), "forgetting one that isn't saved: nothing to do")
check(Profiles.scan() == true, "looking for networks again: wifid's scan, waited for until it's idle")
wd.down = true
local none, nwhy = Profiles.list()
check(none == nil and nwhy == "lipc" and select(1, Profiles.add("Example X", "12345678")) == false, "wifid can't be reached: nothing read, nothing saved")
wd.down = nil
wd.unreadable = true
check(Profiles.list() == nil, "a list wifid won't give: nil, not an empty list")
wd.unreadable = nil
wd.nil_profile = true
check(Profiles.list() == nil and not Profiles.add("Example New", "changed-password"), "missing list cannot authorize a new profile")
wd.nil_profile = nil
wd.no_scan = true
check(not Profiles.scan(), "a refused scan is not a successful scan")
wd.no_scan, wd.no_state = nil, true
check(not Profiles.scan() and wd.polls == 0, "a failed poll is not an idle scanner")
wd.no_state = nil
check(not Profiles.add("Example Home", "changed-password") and not Profiles.forget("Example Home"), "never remove the connected network")
check(not Profiles.add("Amazon Saved", "changed-password") and profile(wd, "Amazon Saved"), "preserve a saved profile with an unreadable password")
wd.current = nil
check(not Profiles.add("Example New", "changed-again") and not Profiles.forget("Example New"), "no destructive changes when the active network is unknown")
wd.current = "Example Home"
do
    local other = Wifid({ { essid = "Example One", secured = "yes", psk = "********" },
        { essid = "Example Two", psk = "*" } })
    use(other)
    local rows = Profiles.list()
    check(not rows[1].psk and not rows[1].open and not rows[2].psk and not rows[2].open, "masked profiles stay local and protected")
    other.profiles = {
        { essid = "Example A", secured = "yes", smethod = "wep", psk = "1234567890" },
        { essid = "Example B", secured = "yes", key_mgmt = "WPA-EAP", psk = "example-only" },
        { essid = "Example C", secured = "no", smethod = "owe" },
    }
    local excluded = Profiles.list()
    check(not excluded[1].psk and not excluded[2].psk and not excluded[3].open, "do not convert other security methods into personal or open profiles")
    other.scan = { { essid = "Example A", secured = "yes" }, { essid = "Example A", signal = 5, signal_max = 5 } }
    check(Profiles.inRange()[1].secured, "a legacy secured flag survives a stronger duplicate without security information")
    other.profiles[2].essid = nil
    check(Profiles.list() == nil, "a malformed row invalidates the snapshot")
    use(wd)
end
check(wd.closed == wd.opened, "close service handles even on failures")

---------------------------------------------------------------- which side changed
print("== which side changed (the plan)")
local HubWifi = require("gzreader_hubwifi")
local K = Spake.random(32)
local function seenOf(here)
    -- what a sync that agreed on `here` would have kept
    local p = HubWifi.plan(here, here, {}, nil, K)
    return p.seen
end
local base = { ["Example Home"] = { psk = "home-password-1" }, ["Example Office"] = { psk = "office-pass-1" } }
local p = HubWifi.plan({ ["Example Home"] = { psk = "home-password-1" } }, {}, {}, nil, K)
check(p.changed and p.list["Example Home"] and #p.add == 0, "a network saved here and not at the hub: to the hub's list")
p = HubWifi.plan({}, base, {}, nil, K)
check(not p.changed and #p.add == 2 and p.list["Example Office"], "at the hub and new here: saved here")
local seen = seenOf(base)
p = HubWifi.plan({ ["Example Home"] = { psk = "home-password-1" } }, base, seen, nil, K)
check(p.changed and not p.list["Example Office"] and #p.add == 0, "this Kindle had it and doesn't any more: forgotten here, so off the hub's list")
p = HubWifi.plan(base, { ["Example Home"] = { psk = "home-password-1" } }, seen, nil, K)
check(not p.changed and not p.list["Example Office"] and #p.add == 0 and #p.replace == 0, "taken off the hub's list: kept here, not sent again")
p = HubWifi.plan(base, { ["Example Home"] = { psk = "new-home-pass" }, ["Example Office"] = { psk = "office-pass-1" } }, seen, nil, K)
check(p.deferred and #p.replace == 0, "defer a replacement until the current network is known")
p = HubWifi.plan(base, { ["Example Home"] = { psk = "new-home-pass" }, ["Example Office"] = { psk = "office-pass-1" } }, seen, "Example Office", K)
check(#p.replace == 1 and p.replace[1].psk == "new-home-pass" and not p.changed, "changed at the hub, not here: the hub's saved here")
p = HubWifi.plan(base, { ["Example Home"] = { psk = "new-home-pass" }, ["Example Office"] = { psk = "office-pass-1" } }, seen, "Example Home", K)
check(#p.replace == 0 and not p.changed, "…but not the network the Kindle is on right now: left for later")
p = HubWifi.plan({ ["Example Home"] = { psk = "typed-here-now" }, ["Example Office"] = { psk = "office-pass-1" } }, base, seen, nil, K)
check(p.changed and p.list["Example Home"].psk == "typed-here-now" and #p.replace == 0, "changed here, not at the hub: this Kindle's goes to the hub")
p = HubWifi.plan({ ["Example Home"] = { psk = "aaaaaaaa1" } }, { ["Example Home"] = { psk = "bbbbbbbb2" } }, {}, nil, K)
check(not p.changed and #p.replace == 0 and p.list["Example Home"].psk == "bbbbbbbb2", "never compared and different: each left as it is")
p = HubWifi.plan({ ["Example Home"] = { psk = "aaaaaaaa1" } }, { ["Example Home"] = { psk = "bbbbbbbb2" } }, {}, "Example Home", K)
check(p.changed and p.list["Example Home"].psk == "aaaaaaaa1", "…unless the Kindle is on it now: then this one works, and goes to the hub")
p = HubWifi.plan({ ["Amazon Saved"] = { unknown = true } }, {}, {}, nil, K)
check(not p.changed and not p.list["Amazon Saved"], "one whose password wifid keeps: not shared")
p = HubWifi.plan({ ["Amazon Saved"] = { unknown = true } }, { ["Amazon Saved"] = { psk = "from-the-hub" } }, {}, nil, K)
check(not p.changed and #p.add == 0 and #p.replace == 0, "…and one of that name from the hub doesn't replace it")
local kept = HubWifi.writeSeen(seen)
check(kept:match("^[%x:,]+$") and not kept:find("Home", 1, true) and next(HubWifi.readSeen(kept)) ~= nil,
    "what's kept of what was seen: hashes only, no name")
check(HubWifi.fromItem({ networks = { { name = "Ok Net", psk = "12345678" }, { name = "", psk = "12345678" }, { name = "Short", psk = "1" },
    { name = "Open Net", open = true }, { name = "Ok Net", psk = "other-one" }, "junk" } })["Ok Net"].psk == "12345678",
    "the hub's list as opened: bad entries and repeats left out")
local big = {}
for i = 1, 40 do big["Example Network " .. i] = { psk = string.rep("p", 63) } end
local item = HubWifi.item(big)
check(#item.networks == HubWifi.MAX and #dkjson.encode(item) <= HubWifi.LIMIT, "the list sealed: at most 30 networks, small enough for the hub")

---------------------------------------------------------------- the hub: the household key and the shared list
print("== shared by every Kindle of the hub (the household key, the sealed list)")
local Hub = require("gzreader_hub")
local hub = { rev = 10, posts = {}, gets = 0 }
local house = Spake.random(32)
local function person(id)
    local key = Spake.random(32)
    return { id = id, key = key, house = { sealed = Vault.sealItem(key, id, { v = 1, service = "house", key = Spake.hex(house) }), rev = 3 } }
end
local people = { [7] = person(7), [8] = person(8) }
local function kindle(id, person_id, w)
    local priv, pub = Vault.keypair()
    local box = Vault.sealKey(people[person_id].key, pub, id)
    local plugin = { saves = 0 }
    function plugin.saveSoon(self) self.saves = self.saves + 1 end
    function plugin.save(self) self.saves = self.saves + 1 end
    plugin.store = { hub = { server = "https://hub.example.com", token = "token-" .. id, id = id, priv = priv, pub = pub,
        box = { epk = box.epk, wrapped = box.wrapped, person = person_id } } }
    return { id = id, person = person_id, plugin = plugin, wifid = w, box = box }
end
local function serve(k)
    Hub.request = function(method, _server, path, body, who)
        assert(who.id == k.id and who.token == "token-" .. k.id)
        if method == "GET" and path == "/api/v1/vault" then
            hub.gets = hub.gets + 1
            local pp = people[k.person]
            return 200, { person = k.person, device = k.id, key = { epk = k.box.epk, wrapped = k.box.wrapped }, items = {},
                house = not hub.no_house and pp.house or nil,
                shared = hub.shared and { { service = "wifi", sealed = hub.shared.sealed, rev = hub.shared.rev } } or {} }
        end
        if method == "POST" and path == "/api/v1/vault/item" then
            hub.posts[#hub.posts + 1] = { body = body, json = dkjson.encode(body) }
            if hub.meanwhile then hub.meanwhile(); hub.meanwhile = nil end
            if body.service ~= "wifi" or type(body.base) ~= "number" then return 400, { error = "bad_request" } end
            if body.base ~= (hub.shared and hub.shared.rev or 0) then return 409, { error = "changed" } end
            hub.rev = hub.rev + 1
            hub.shared = { sealed = body.sealed, rev = hub.rev, label = body.label }
            return 200, { rev = hub.rev }
        end
        return 404, {}
    end
end
local function hubList()
    local data = HubWifi.open(house, hub.shared and hub.shared.sealed)
    local out = {}
    for _i, n in ipairs(data and data.networks or {}) do out[n.name] = n.open and "open" or n.psk end
    return out, data
end
local function sync(k, opts)
    use(k.wifidev or k.wifid)
    serve(k)
    local got = {}
    HubWifi.sync(k.plugin, opts or { quiet = true }, function(o, w, r) got = { ok = o, why = w, result = r } end)
    return got
end

local A = kindle(3, 7, Wifid({
    { essid = "Example Home", psk = "home-password-1", netid = 1 },
    { essid = "Example Office", psk = "office-pass-1", netid = 2 },
    { essid = "Amazon Saved", netid = 3, secured = "yes" },
}, "Example Home"))
local B = kindle(5, 8, Wifid({
    { essid = "Example Home", psk = "home-password-1", netid = 9 },
    { essid = "Example Guest", netid = 10, secured = "no" },
}, "Example Guest"))

use(A.wifid)
check(HubWifi.on(A.plugin), "sharing is on by itself on a Kindle that joined a hub")
local got = sync(A)
local L = hubList()
check(got.ok and got.result.sent and L["Example Home"] == "home-password-1" and L["Example Office"] == "office-pass-1" and L["Amazon Saved"] == nil,
    "the first Kindle sends its networks (not one whose password wifid keeps), sealed with the household key")
local sent = hub.posts[#hub.posts]
check(sent.body.base == 0 and sent.body.label == "2 networks" and not sent.json:find("Example", 1, true) and not sent.json:find("password", 1, true)
    and not sent.json:find("office-pass", 1, true), "what reaches the hub: a count and sealed bytes; no name or password it could read")
check(Spake.open(people[7].key, sent.body.sealed, "gzhub:shared:wifi") == nil, "…sealed with the household key, not the person's own")
check(A.plugin.store.hub.wifi_rev == hub.rev and A.plugin.store.hub.wifi_house and A.plugin.store.hub.wifi_seen:match("^[%x:,]+$")
    and #A.plugin.store.hub.wifi_key == 64, "this Kindle keeps the list's number and hashes of what both sides have")

got = sync(B)
L = hubList()
check(got.ok and got.result.saved == 1 and profile(B.wifid, "Example Office") and profile(B.wifid, "Example Office").psk == "office-pass-1",
    "a Kindle of someone else on the hub opens the list with the household key from its own person's key, and saves what it hasn't got")
check(L["Example Guest"] == "open" and L["Example Home"] and L["Example Office"] and hub.posts[#hub.posts].body.base == A.plugin.store.hub.wifi_rev,
    "…and adds its own (an open network too), sent on top of the list it opened")

local posts = #hub.posts
got = sync(A)
check(got.ok and got.result.saved == 1 and profile(A.wifid, "Example Guest") and profile(A.wifid, "Example Guest").secured == "no" and #hub.posts == posts,
    "the first Kindle takes the other's network; nothing new to send")

-- forgotten on B: off the hub's list; A keeps it and doesn't send it again
for i, pr in ipairs(B.wifid.profiles) do if pr.essid == "Example Office" then table.remove(B.wifid.profiles, i) break end end
got = sync(B)
L = hubList()
check(got.ok and got.result.sent and L["Example Office"] == nil and L["Example Home"], "forgotten on one Kindle: off the hub's list")
posts = #hub.posts
got = sync(A)
check(got.ok and profile(A.wifid, "Example Office") and #hub.posts == posts and hubList()["Example Office"] == nil,
    "the other Kindles keep theirs, and don't send it back")

-- a password changed on A (not the network it's on) reaches B, but not while B is on that network
A.wifid.current = "Example Guest"
profile(A.wifid, "Example Home").psk = "new-home-pass-2"
got = sync(A)
check(got.ok and got.result.sent and hubList()["Example Home"] == "new-home-pass-2", "a password changed on a Kindle goes to the hub's list")
B.wifid.current = "Example Home"
got = sync(B)
check(got.ok and profile(B.wifid, "Example Home").psk == "home-password-1", "…not saved on a Kindle that's on that network right now")
scheduled, HubWifi.pending = {}, nil
HubWifi.checkin(B.plugin, { house = true, shared = hub.rev })
check(#scheduled == 0, "no repeat hub fetch while the protected network stays active")
B.wifid.current = "Example Guest"
HubWifi.checkin(B.plugin, { house = true, shared = hub.rev })
check(#scheduled == 1, "switching networks retries the deferred password even with the same revision")
scheduled, HubWifi.pending = {}, nil
got = sync(B)
check(got.ok and got.result.saved == 1 and profile(B.wifid, "Example Home").psk == "new-home-pass-2", "…saved there once it's on another")

-- another Kindle sent its list between this one's look and its send: looked at again
table.insert(B.wifid.profiles, { essid = "Example Attic", psk = "attic-pass-1", netid = 77 })
hub.meanwhile = function() hub.rev = hub.rev + 1; hub.shared = { sealed = hub.shared.sealed, rev = hub.rev } end
scheduled = {}
got = sync(B, { quiet = true })
check(got.ok == false and got.why == "changed" and hubList()["Example Attic"] == nil, "the hub's list changed meanwhile: not overwritten")
local was = #scheduled
HubWifi.pending = nil
HubWifi.soon(B.plugin)
check(#scheduled == was + 1, "…looked at again in a moment")
got = sync(B)
check(got.ok and hubList()["Example Attic"] == "attic-pass-1", "…and sent on top of the new one")

-- no household key yet: nothing sent, and not asked again until it comes or something changes here
local C = kindle(6, 7, Wifid({ { essid = "Example Home", psk = "new-home-pass-2", netid = 1 } }, "Example Home"))
hub.no_house = true
posts = #hub.posts
got = sync(C)
check(got.ok == false and got.why == "no_house" and #hub.posts == posts and C.plugin.store.hub.wifi_here ~= nil and not C.plugin.store.hub.wifi_house,
    "no household key for this Kindle yet (the hub's page makes it when its padlock opens): nothing sent")
scheduled = {}
use(C.wifid)
HubWifi.pending = nil
HubWifi.checkin(C.plugin, { key = true, shared = hub.rev, house = false })
check(#scheduled == 0, "…and a check-in doesn't ask again while nothing changed")
HubWifi.checkin(C.plugin, { key = true, shared = hub.rev, house = true })
check(#scheduled == 1, "the household key has come (the check-in says so): looked at at once")
hub.no_house = nil
got = sync(C)
check(got.ok and C.plugin.store.hub.wifi_house and profile(C.wifid, "Example Guest"), "…and the list is taken")

-- check-ins: the hub's list changed, or the networks here
scheduled = {}
HubWifi.pending = nil
use(A.wifid)
HubWifi.checkin(A.plugin, { key = true, shared = A.plugin.store.hub.wifi_rev, house = true })
local quiet_rev = #scheduled
HubWifi.checkin(A.plugin, { key = true, shared = hub.rev + 5, house = true })
check(quiet_rev == 0 and #scheduled == 1, "a check-in looks again when the hub's list has changed, not otherwise")
scheduled = {}
HubWifi.pending = nil
table.insert(A.wifid.profiles, { essid = "Example Shed", psk = "shed-pass-1", netid = 55 })
HubWifi.checkin(A.plugin, { key = true, shared = A.plugin.store.hub.wifi_rev, house = true })
check(#scheduled == 1, "…and when a network was saved here since")
local noKey = kindle(9, 7, Wifid({ { essid = "Example Home", psk = "x1234567" } }))
noKey.plugin.store.hub.box = nil
scheduled = {}
HubWifi.pending = nil
use(noKey.wifid)
HubWifi.checkin(noKey.plugin, { key = false })
check(#scheduled == 0, "a Kindle that hasn't been handed its key: nothing to do")

-- a list sealed with another household key (the vault started again): a new one, from what's here
hub.shared.sealed = Spake.seal(Spake.random(32), dkjson.encode({ v = 1, service = "wifi", networks = { { name = "Example Gone", psk = "gone-pass-1" } } }), "gzhub:shared:wifi")
got = sync(A)
L = hubList()
check(got.ok and got.result.sent and L["Example Home"] and L["Example Gone"] == nil, "a list that can't be opened: a new one started from this Kindle's networks")

-- wifid didn't answer: nothing taken off the hub's list
posts = #hub.posts
A.wifid.unreadable = true
got = sync(A)
A.wifid.unreadable = nil
local empty = Wifid({}, nil)
A.wifidev = empty
local got2 = sync(A)
A.wifidev = nil
check(got.why == "unreadable" and got2.why == "unreadable" and #hub.posts == posts and hubList()["Example Home"],
    "wifid doesn't answer, or answers with no network at all (a Kindle on Wi-Fi has one): nothing taken off the hub's list")

-- turned off on this Kindle; and the Sign-ins from the hub switch
A.plugin.store.hub.wifi_off = true
check(not HubWifi.on(A.plugin) and sync(A).why == "off" and HubWifi.status(A.plugin) == "off", "Share Wi-Fi networks off: nothing sent or taken")
A.plugin.store.hub.wifi_off = nil
A.plugin.store.hub.vault_off = true
check(not HubWifi.on(A.plugin), "…and off with Sign-ins from the hub")
A.plugin.store.hub.vault_off = nil
use(A.wifid)
check(HubWifi.status(A.plugin) == "on" and HubWifi.status(noKey.plugin) == "waiting", "the phone page's word for it: on, or waiting for the keys")

-- what the Kindle says
shown = {}
use(Wifid({ { essid = "Example Home", psk = "new-home-pass-2", netid = 1 } }, "Example Home"))
local D = kindle(12, 8, Wifid({ { essid = "Example Home", psk = "new-home-pass-2", netid = 1 } }, "Example Home"))
sync(D, {})
check(#shown == 1 and shown[1].text:find("Wi-Fi networks were saved on this Kindle", 1, true) and not shown[1].text:find("Example", 1, true),
    "networks saved from the hub: the Kindle says how many (not which)")

-- the log: never a name or a password
local leaked
for _i, l in ipairs(logged) do
    if l:find("Example", 1, true) or l:find("pass", 1, true) or l:find("Amazon", 1, true) then leaked = l end
end
check(leaked == nil, "nothing logged names a network or holds a password" .. (leaked and (": " .. leaked) or ""))

---------------------------------------------------------------- Settings → Device hub
print("== Settings → Device hub → Share Wi-Fi networks")
use(A.wifid)
local items = Hub.settingsItems(A.plugin)
local at, backups
for i, it in ipairs(items) do
    if it.text == "Share Wi-Fi networks" then at = i end
    if it.text == "Backups" then backups = i end
end
check(at and backups and at == backups - 1, "a switch of its own, before Backups")
local sw = items[at]
check(sw.checked_func() == true, "on by itself")
sw.callback()
check(A.plugin.store.hub.wifi_off == true and sw.checked_func() == false, "turned off")
scheduled = {}
HubWifi.pending = nil
sw.callback()
check(A.plugin.store.hub.wifi_off == nil and #scheduled == 1, "turned on again: looked at in a moment")
Profiles.open_lipc = nil
package.loaded["device"] = { isKindle = function() return false end, screen = {} }
local others = Hub.settingsItems(A.plugin)
local found_other = false
for _i, it in ipairs(others) do if it.text == "Share Wi-Fi networks" then found_other = true end end
check(not found_other, "not on a device that isn't a Kindle")
package.loaded["device"] = { isKindle = function() return true end, screen = {} }

-- the hub's check-in hands its answer's vault part over
local Apply = {}
package.loaded["gzreader_hubactions"] = { sent = function() end, take = function() end }
package.loaded["gzreader_update"] = { autoInstallEnabled = function() return false end, setAutoInstall = function() end }
package.loaded["gzreader_hubbackup"] = { EVERY = {}, every = function() return "off" end, setEvery = function() end, due = function() return false end }
local real_checkin = HubWifi.checkin
HubWifi.checkin = function(plugin, v) Apply.plugin, Apply.v = plugin, v end
Hub.apply(A.plugin, { device = {}, vault = { key = true, rev = A.plugin.store.hub.vault and A.plugin.store.hub.vault.rev, shared = 42, house = true } }, {})
HubWifi.checkin = real_checkin
check(Apply.plugin == A.plugin and Apply.v and Apply.v.shared == 42 and Apply.v.house == true, "every check-in hands the hub's word on the list to it")
HubWifi.checkin = function() error("broken") end
local ok_apply = pcall(Hub.apply, A.plugin, { device = {}, vault = { key = true } }, {})
HubWifi.checkin = real_checkin
check(ok_apply, "…and a fault there doesn't stop the check-in")

---------------------------------------------------------------- the phone page's Wi-Fi tab
print("== the phone setup page: Wi-Fi")
local Phone = require("gzreader_phone")
local PairPage = require("gzreader_pairpage")
local pw = Wifid({
    { essid = "Example Home", psk = "home-password-1", netid = 1 },
    { essid = "<b>Odd & \"named\"</b>", psk = "odd-password-1", netid = 2 },
    { essid = "Amazon Saved", netid = 3, secured = "yes" },
}, "Example Home", {
    { essid = "Example Home", signal = 5, signal_max = 5, key_mgmt = "WPA2-PSK" },
    { essid = "Example Neighbour", signal = 4, signal_max = 5, key_mgmt = "WPA2-PSK" },
    { essid = "Example Free", signal = 2, signal_max = 5, key_mgmt = "" },
})
use(pw)
local E = kindle(14, 7, pw)
E.plugin.store.hub.wifi_house = true
local w = Phone.wifiState(E.plugin)
check(w and #w.networks == 3 and w.networks[1].name == "Example Home" and w.networks[1].current and w.networks[1].shareable
    and w.shared == "on", "the saved networks, the one it's on first, and whether they're shared")
local amazon
for _i, n in ipairs(w.networks) do if n.name == "Amazon Saved" then amazon = n end end
check(amazon and not amazon.shareable, "…one whose password wifid keeps can't be shared")
check(#w.near == 3 and w.near[1].saved and not w.near[2].saved, "the networks in range, the saved ones marked")
local st = { base = "/phone/TOKEN", wifi = w, books = {}, sleep = {}, access = {} }
local okp, html = pcall(PairPage.hub, st)
check(okp and html:find('id="wifi"', 1, true) and html:find('data-tab="wifi"', 1, true), "the page has a Wi-Fi tab" .. (okp and "" or (": " .. tostring(html))))
if okp then
    check(not html:find("home-password-1", 1, true) and not html:find("odd-password-1", 1, true), "no password ever goes to the page")
    check(not html:find("<b>Odd", 1, true) and html:find("&lt;b&gt;Odd &amp; &quot;named&quot;&lt;/b&gt;", 1, true), "a network's name is shown as text, whatever it holds")
    check(html:find('value="Example Neighbour"', 1, true) and not html:find('<option value="Example Home">', 1, true),
        "the networks in range not saved yet are offered for the name")
    check(html:find("/phone/TOKEN/wifi/add", 1, true) and html:find("/phone/TOKEN/wifi/forget", 1, true) and html:find("/phone/TOKEN/wifi/scan", 1, true),
        "forms to save one, forget one, and look again")
    check(html:find("Shared with every Kindle on your hub", 1, true), "it says they're shared through the hub")
    local home_row = html:match('<b>Example Home</b>.-</div>')
    check(home_row and home_row:find("connected now", 1, true) and not home_row:find("Forget", 1, true),
        "the network the Kindle is on can't be forgotten from the page (it reaches the Kindle through it)")
end

logged = {}
scheduled = {}
HubWifi.pending = nil
local okA, sayA = Phone.wifiAdd(E.plugin, { name = "  Example Neighbour ", password = "neighbour-pass" })
check(okA and profile(pw, "Example Neighbour") and profile(pw, "Example Neighbour").psk == "neighbour-pass" and sayA:find("other Kindles", 1, true)
    and #scheduled == 1, "a network added on the page: saved on the Kindle, and soon on the hub's list")
check(select(2, Phone.wifiAdd(E.plugin, { name = "Example Neighbour", password = "" })):find("needs its password", 1, true),
    "one in range that needs a password, with none typed: not saved")
check(Phone.wifiAdd(E.plugin, { name = "Example Free", password = "" }) and profile(pw, "Example Free").secured == "no", "an open one: no password needed")
check(not Phone.wifiAdd(E.plugin, { name = "", password = "12345678" }) and not Phone.wifiAdd(E.plugin, { name = "Short Pass", password = "123" }),
    "a missing name or a short password: refused, with why")
check(not Phone.wifiAdd(E.plugin, { name = "Example Home", password = "changed-password" }), "the phone page cannot replace its own connection")
local okF, sayF = Phone.wifiForget(E.plugin, { name = "Example Home" })
check(not okF and sayF:find("on this network now", 1, true) and profile(pw, "Example Home"), "the network it's on: not forgotten from the page")
okF = Phone.wifiForget(E.plugin, { name = "Example Free" })
check(okF and not profile(pw, "Example Free"), "another one: forgotten")
leaked = nil
for _i, l in ipairs(logged) do
    if l:find("Example", 1, true) or l:find("neighbour-pass", 1, true) then leaked = l end
end
check(leaked == nil and #logged > 0, "the page's log lines say what happened, never which network or its password")
package.loaded["gzreader_usbsync"] = { noWifi = function() return true end }
check(Phone.wifiState(E.plugin) == nil, "no Wi-Fi tab on a Kindle without Wi-Fi")
package.loaded["gzreader_usbsync"] = { noWifi = function() return false end }
Profiles.open_lipc = nil
package.loaded["device"] = { isKindle = function() return false end, screen = {} }
check(Phone.wifiState(E.plugin) == nil, "…or on a device that isn't a Kindle")
package.loaded["device"] = { isKindle = function() return true end, screen = {} }

---------------------------------------------------------------- kept off the USB drive
print("== kept with the sign-ins")
local Secrets = require("gzreader_secrets")
local paths = {}
for _i, pth in ipairs(Secrets.PATHS) do paths[table.concat(pth, ".")] = true end
check(paths["hub.wifi_key"] and paths["hub.wifi_seen"] and paths["hub.wifi_here"], "this Kindle's key for its hashes, and the hashes, are kept off the USB drive")
local texts = true
for _i, k in ipairs({ "wifi_key", "wifi_seen", "wifi_here" }) do
    if type(C.plugin.store.hub[k]) ~= "string" then texts = false end
end
check(texts, "…each as text (the secrets file keeps only text)")

print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
