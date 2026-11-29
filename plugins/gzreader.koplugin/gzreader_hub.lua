--[[--
The device hub (hub/ in the repository; the wiki's Device hub page): a small
server of the owner's own that every GZreader of a household checks in to.

Joining: the hub's portal gives a one-time code; with the hub's address and
that code the device asks to join (`Hub.connect`) and gets a token of its
own, kept with the other sign-ins (gzreader_secrets.lua: `hub.token`),
never logged.

Checking in (`Hub.checkin`): when Wi-Fi comes up, at most every
CHECK_EVERY, in the background. The device says how it is: its name, model,
GZreader version, battery, which accounts are connected (the service, the
server and the user name: never a password, key, token or calendar link),
and the "Install updates automatically" switch. The hub answers with the
name and the switch as they should be. Whatever was changed here since the
last check-in (`store.hub.changed`) the hub takes; for the rest the hub's
value is applied here. No clocks are compared: a Kindle's can be years off.

store.hub = { server, token, id, name, owner, at (last check-in),
              changed = { name = true, auto_update = true } }
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Hub = {
    CHECK_EVERY = 30 * 60,
    NAME_LIMIT = 60,
}

local function store(plugin) return type(plugin.store.hub) == "table" and plugin.store.hub or {} end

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

--- What a check-in sends.
function Hub.report(plugin)
    local st = store(plugin)
    local Json = require("gzreader_json")
    local changed = {}
    for _i, key in ipairs({ "name", "auto_update" }) do
        if type(st.changed) == "table" and st.changed[key] then changed[#changed + 1] = key end
    end
    local cap, charging = battery()
    local ok, model = pcall(function() return require("gzreader_copy").modelName() end)
    return {
        name = Hub.name(plugin), model = ok and model or nil, version = require("gzreader_update").currentVersion(),
        battery = cap, charging = charging, auto_update = autoUpdate(),
        accounts = Json.list(Hub.accounts(plugin)), changed = Json.list(changed),
    }
end

local function post(server, path, body, token)
    local Api = require("gzreader_api")
    local code, data = Api.rawRequest("POST", server .. path, { body = body, timeouts = { 10, 20 },
        headers = token and { ["Authorization"] = "Bearer " .. token } or nil, expected = { [401] = true, [403] = true } })
    if type(code) ~= "number" then return nil, "unreachable" end
    return code, type(data) == "table" and data or {}
end

--- Join the hub at `server_input` with the portal's one-time `code`.
--- Returns true, or nil and a sentence for the user.
function Hub.connect(plugin, server_input, code)
    local server = Hub.normalizeServer(server_input)
    if not server then return nil, _("Enter the hub's address.") end
    code = type(code) == "string" and code:gsub("%s+", "") or ""
    if code == "" then return nil, _("Enter the code from the hub (Add a device).") end
    local Api = require("gzreader_api")
    local Lan = require("gzreader_lan")
    local info, err = Api.fetchJson(server .. "/api/v1/hub")
    if not info and err == "unreachable" and Lan.plainRetry(server_input) then
        -- (no https:// typed and no HTTPS there: a hub on the home network)
        local plain = server:gsub("^https://", "http://")
        local i2, e2 = Api.fetchJson(plain .. "/api/v1/hub")
        if i2 or e2 ~= "unreachable" then server, info, err = plain, i2, e2 end
    end
    if not info then
        if err == "unreachable" then return nil, _("Couldn't reach a hub at that address.") end
        return nil, T(_("That doesn't look like a GZreader hub (%1)."), tostring(err))
    end
    if type(info) ~= "table" or type(info.api) ~= "number" then return nil, _("That doesn't look like a GZreader hub.") end
    local report = Hub.report(plugin)
    local status, data = post(server, "/api/v1/enrol", { code = code, name = report.name, model = report.model, version = report.version })
    if not status then return nil, _("Couldn't reach a hub at that address.") end
    if status == 403 then return nil, _("The hub didn't take that code. Codes work once, for 15 minutes: make a new one with Add a device.") end
    if status == 429 then return nil, _("Too many tries. Wait a minute, then try a new code.") end
    local dev = type(data.device) == "table" and data.device or {}
    if status >= 300 or type(data.token) ~= "string" or data.token == "" then
        return nil, T(_("The hub didn't let this device join (%1)."), tostring(data.error or status))
    end
    plugin.store.hub = { server = server, token = data.token, id = dev.id, name = Hub.cleanName(dev.name) or report.name,
        owner = type(data.owner) == "string" and data.owner or nil, at = os.time(), changed = {} }
    plugin:save()
    Log.info("hub: joined", host(server), "as device", tostring(dev.id))
    return true
end

--- Leave the hub: the hub is told (when it can be reached) and the sign-in forgotten.
function Hub.disconnect(plugin)
    local st = store(plugin)
    -- (a body with something in it: an empty table would go as a JSON list)
    if st.server and st.token then pcall(post, st.server, "/api/v1/leave", { leave = true }, st.token) end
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
function Hub.apply(plugin, answer, sent)
    local st = plugin.store.hub
    if type(st) ~= "table" then return end
    local dev = type(answer) == "table" and type(answer.device) == "table" and answer.device or {}
    st.at = os.time()
    -- (changed again while the check-in was on its way: that goes with the next one)
    local now_changed = type(st.changed) == "table" and st.changed or {}
    local was = {}
    for _i, key in ipairs(type(sent) == "table" and type(sent.changed) == "table" and sent.changed or {}) do was[key] = true end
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
    st.changed = now_changed
    plugin:saveSoon()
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
    require("gzreader_async").run({ hub = true }, function() return post(server, "/api/v1/checkin", sent, token) end, function(status, data)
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
            return finish(false, "unreachable")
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

---------------------------------------------------------------- on the device

local function info(text, timeout)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout })
end

local function Net() return require("gzreader_net") end

function Hub.aboutText()
    return _("A GZreader hub is a small server of your own that the GZreaders of a household check in to. Its page lists each device with its name, when it was last seen, its battery and which accounts it's connected to, and can turn Install updates automatically on or off for it.\n\nTo join: open the hub's page, press Add a device, and enter the hub's address and the code shown there, here or on the setup page.\n\nThe hub gets this device's name, model, GZreader version, battery and the names of its connected accounts. It never gets a password, key or token.")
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
            { description = _("Code"), text = "", hint = _("from the hub: Add a device") },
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
    return {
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
                        elseif why == "removed" then
                            info(_("This device was removed at the hub. Join again with a new code."))
                        else
                            info(_("Couldn't reach the hub."), 3)
                        end
                        redraw(tm)
                    end)
                end, { reason = "the hub" })
            end,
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
end

return Hub
