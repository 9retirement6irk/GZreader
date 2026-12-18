--[[--
Actions from the device hub: what a person asked a Kindle to do from the hub's page ("Install update", "Restart
GZreader", "Take sign-ins again", "Back up now": gzreader_hubbackup.lua), and notifications (Home Assistant's, through
the hub: shown as they come). The hub hands them over in a check-in's answer (`actions`: { {id, action} }); each is
done once, and how it went goes back in the next check-in (`actions_done`: { {id, ok, note} }), which the hub shows on
the Kindle's card and in its activity log.

An update or a restart never interrupts: each waits until Home (or the Downloads tab) is on screen with nothing over
it, as installing updates automatically does (gzreader_update.lua's idlePlace), and an update waits for downloads,
playing and a nearly empty battery too.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")

local HA = {
    KNOWN = { update = true, restart = true, signins = true, backup = true, notify = true },
    TITLE_MAX = 80, MESSAGE_MAX = 500, TIMEOUT_MAX = 3600,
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

--- A notification (from Home Assistant, through the hub: `body` = {title, message, timeout}): shown at once, over
--- whatever is on screen, until it's tapped away (or for `timeout` seconds).
function HA.noticeText(body)
    if type(body) ~= "table" or type(body.message) ~= "string" then return nil end
    local function clean(s, most) return (tostring(s):gsub("[%z\1-\8\11-\31\127]", " "):sub(1, most)) end
    local message = clean(body.message, HA.MESSAGE_MAX)
    if not message:find("%S") then return nil end
    local title = type(body.title) == "string" and clean(body.title, HA.TITLE_MAX) or ""
    return title:find("%S") and (title .. "\n\n" .. message) or message
end

function DO.notify(plugin, id, a)
    local text = HA.noticeText(a and a.body)
    if not text then return HA.finish(plugin, id, false, "no words in it") end
    local timeout = a.body.timeout
    timeout = type(timeout) == "number" and timeout >= 1 and timeout <= HA.TIMEOUT_MAX and math.floor(timeout) or nil
    local InfoMessage = require("ui/widget/infomessage")
    UIManager:show(InfoMessage:new { text = text, timeout = timeout })
    HA.finish(plugin, id, true, "shown")
end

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
