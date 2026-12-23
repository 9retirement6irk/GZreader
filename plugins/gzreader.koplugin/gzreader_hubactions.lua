--[[--
Actions from the device hub: what a person asked a Kindle to do from the hub's page ("Install update", "Restart
GZreader", "Take sign-ins again", "Back up now": gzreader_hubbackup.lua). The hub hands them over in a check-in's answer (`actions`: { {id, action} }); each is
done once, and how it went goes back in the next check-in (`actions_done`: { {id, ok, note} }), which the hub shows on
the Kindle's card and in its activity log.

An update or a restart never interrupts: each waits until Home (or the Downloads tab) is on screen with nothing over
it, as installing updates automatically does (gzreader_update.lua's idlePlace), and an update waits for downloads,
playing and a nearly empty battery too.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")

local HA = {
    KNOWN = { update = true, restart = true, signins = true, backup = true, connect = true },
    WAIT = 60,          -- seconds between looks while an action waits for Home
    REPORT_AFTER = 15,  -- seconds after an action is done, a check-in to say so
    KEEP_SEEN = 30,     -- action ids remembered (none is done twice)
}

local function Hub() return require("gzreader_hub") end

local function store(plugin)
    local st = plugin.store.hub
    if type(st) ~= "table" then return nil end
    st.actions_seen = type(st.actions_seen) == "table" and st.actions_seen or {}
    st.actions_done = type(st.actions_done) == "table" and st.actions_done or {}
    return st
end

--- How it went: kept for the next check-in, and a check-in soon to send it (none when the device restarts anyway).
function HA.finish(plugin, id, ok, note, quiet)
    local st = store(plugin)
    if not st then return end
    st.actions_done[#st.actions_done + 1] = { id = id, ok = ok and true or false, note = note and tostring(note):sub(1, 160) or nil }
    Log.info("hub: action", id, ok and "done" or "failed", note or "")
    plugin:saveSoon()
    if not quiet and not HA._report_timer then
        HA._report_timer = function()
            HA._report_timer = nil
            Hub().checkin(plugin, { force = true })
        end
        UIManager:scheduleIn(HA.REPORT_AFTER, HA._report_timer)
    end
end

local function seen(st, id)
    for _i, v in ipairs(st.actions_seen) do if v == id then return true end end
    st.actions_seen[#st.actions_seen + 1] = id
    while #st.actions_seen > HA.KEEP_SEEN do table.remove(st.actions_seen, 1) end
    return false
end

--- Each `fn(done)` once GZreader is idle (Home or the Downloads tab on screen), looking every WAIT seconds.
function HA.whenIdle(fn)
    local function look()
        if require("gzreader_update").idlePlace() then return fn() end
        UIManager:scheduleIn(HA.WAIT, look)
    end
    look()
end

local DO = {}

function DO.update(plugin, id)
    local Update = require("gzreader_update")
    Update.fetchInBackground()
    local tries = 0
    local function look()
        tries = tries + 1
        if Update.fetching and tries < 90 then return UIManager:scheduleIn(1, look) end
        local st = Update.state
        if not (type(st) == "table" and st.latest) then return HA.finish(plugin, id, false, "couldn't ask for updates") end
        if not st.has_update then return HA.finish(plugin, id, true, "already up to date (" .. tostring(Update.currentVersion()) .. ")") end
        -- (said before it installs: GZreader restarts at the end of it)
        HA.finish(plugin, id, true, "installing " .. tostring(st.latest) .. " when Home is on screen", true)
        plugin:save()
        Update.install_once = true
        Update.autoInstallSoon(1)
    end
    UIManager:scheduleIn(1, look)
end

function DO.restart(plugin, id)
    HA.whenIdle(function()
        HA.finish(plugin, id, true, "restarted", true)
        plugin:save()
        UIManager:scheduleIn(2, function() UIManager:restartKOReader() end)
    end)
end

function DO.signins(plugin, id)
    Hub().fetchVault(plugin, { force = true }, function(ok, why, result)
        local failed = type(result) == "table" and type(result.failed) == "table" and #result.failed or 0
        HA.finish(plugin, id, ok and failed == 0, ok and (failed > 0 and (failed .. " didn't work") or "taken") or tostring(why or "didn't work"))
    end)
end

--- A sign-in the person typed on their own page at the hub, sealed for this Kindle alone (`a` = { service, epk,
--- sealed }: gzreader_hubvault.lua's openOffer). Connected with once GZreader is idle (signing in holds the screen a
--- moment); then, when this Kindle holds the person's vault key, put in the vault for their other Kindles. Nothing of
--- it is logged but the service's name.
function DO.connect(plugin, id, a)
    local st = plugin.store.hub
    local Vault = require("gzreader_hubvault")
    local data = type(st) == "table" and st.priv and st.pub and Vault.openOffer(st.priv, st.pub, a, st.id) or nil
    if not data then return HA.finish(plugin, id, false, "it wasn't locked for this Kindle's key") end
    if a.service == "paper_feed" then return HA.addFeed(plugin, id, data) end
    local name = Hub().SERVICE_NAMES and Hub().SERVICE_NAMES[a.service] or a.service
    HA.whenIdle(function()
        local ok, why = Hub().signIn(plugin, data)
        if not ok then return HA.finish(plugin, id, false, tostring(why or "didn't work")) end
        Log.info("hub: connected from the person's own page:", a.service)
        plugin:save()
        -- (kept at the hub too, for the person's other Kindles, when this one holds their key)
        local note = "connected"
        local key, person = Hub().vaultKey(plugin)
        if key then
            local sealed = Vault.sealItem(key, person, data)
            local label = data.server and (tostring(data.server):gsub("^%a+://", ""):gsub("/.*$", "")) or tostring(name)
            local server, who = st.server, { id = st.id, token = st.token }
            require("gzreader_async").run({ hub = true }, function()
                return Hub().request("POST", server, "/api/v1/vault/item", { service = a.service, label = label, sealed = sealed, replace = true }, who)
            end, function(code)
                HA.finish(plugin, id, true, code == 200 and "connected, and kept at the hub for your other Kindles" or note)
            end, "hub sign-in kept")
        else
            HA.finish(plugin, id, true, note)
        end
        Hub().announce({ connected = { tostring(name) }, failed = {} })
    end)
end

--- A feed for this person's own daily paper, added on their own page at the hub (`data` = { url, name?, topic? },
--- opened from the offer): one of their own feeds here, which then go sealed to their other Kindles at the next
--- check-in. Its address is never logged (it can carry a key).
function HA.addFeed(plugin, id, data)
    local Daily = require("gzreader_daily")
    local entry, why = Daily.addFeed(plugin, data.url, data.name, data.topic)
    if not entry then
        local notes = { have = "already in the paper", full = "the paper has as many feeds as it takes", bad = "not a feed's address" }
        return HA.finish(plugin, id, why == "have", notes[why] or "not added")
    end
    Daily.feedsChanged()
    plugin:saveSoon()
    -- not even its site: a person's own feed can be on a server of theirs
    Log.info("hub: a feed added to the daily paper from the person's own page;", #Daily.store(plugin).feeds, "feeds now")
    HA.finish(plugin, id, true, "added to the paper")
end

function DO.backup(plugin, id)
    require("gzreader_hubbackup").make(plugin, "asked", function(ok, note) HA.finish(plugin, id, ok, note) end)
end

--- A check-in's answer: do what's new in it. Returns how many were started.
function HA.take(plugin, list)
    local st = store(plugin)
    if not st or type(list) ~= "table" then return 0 end
    local started = 0
    for _i, a in ipairs(list) do
        local id = type(a) == "table" and tonumber(a.id) or nil
        if id and not seen(st, id) then
            if HA.KNOWN[a.action] and DO[a.action] then
                Log.info("hub: action from the hub:", a.action)
                started = started + 1
                local ok, err = pcall(DO[a.action], plugin, id, a)
                if not ok then HA.finish(plugin, id, false, "couldn't start: " .. tostring(err):sub(1, 80)) end
            else
                HA.finish(plugin, id, false, "this GZreader doesn't know how")
            end
        end
    end
    if started > 0 then plugin:saveSoon() end
    return started
end

--- For a check-in: how the done ones went (the hub forgets nothing it was sent; the device drops them once sent).
function HA.report(plugin)
    local st = store(plugin)
    if not st or #st.actions_done == 0 then return nil end
    local out = {}
    for i, r in ipairs(st.actions_done) do out[i] = r end
    return out
end

--- A check-in got through: what it said is gone from the list.
function HA.sent(plugin, list)
    local st = store(plugin)
    if not st or type(list) ~= "table" then return end
    local gone = {}
    for _i, r in ipairs(list) do gone[r.id] = true end
    local keep = {}
    for _i, r in ipairs(st.actions_done) do if not gone[r.id] then keep[#keep + 1] = r end end
    st.actions_done = keep
end

return HA
