--[[--
The Kindle's saved Wi-Fi networks, through its own Wi-Fi service (wifid,
over lipc with libopenlipclua, the way KOReader's and ZenOS's network menus
reach it): read, add, forget, and the names of the networks in range.

Used by the phone setup page's Wi-Fi tab (gzreader_phone.lua) and by the
sharing of networks between a person's Kindles through the device hub
(gzreader_hubwifi.lua).

wifid keeps the networks in its own files: nothing here writes anywhere,
on the Kindle's system or on its drive. A network is saved the way
KOReader saves one, without letting Amazon keep its password
(store_nw_user_pref = 0).

Names and passwords are never logged: only counts, and why something
didn't work.

Whether wifid hands back a saved network's password depends on the
firmware: one without it can be listed and forgotten, but not shared.

  Profiles.list()          -> { { name, psk?, open?, netid? } } or nil, why
  Profiles.current()       -> the name of the network the Kindle is on, or nil
  Profiles.inRange()       -> { { name, secured, signal } } (wifid's last scan)
  Profiles.scan()          -> true once wifid has looked again (waits up to SCAN_WAIT seconds)
  Profiles.add(name, psk)  -> true, or false and why ("name", "password", "refused", "not saved", …)
  Profiles.forget(name)    -> true, or false and why
]]

local Profiles = {
    WIFID = "com.lab126.wifid",
    WAIT = 20,        -- looks, 100 ms apart, for wifid to show a change
    SCAN_WAIT = 6,    -- seconds for a scan
    open_lipc = nil,  -- (tests: stands in for libopenlipclua's open_no_name)
    sleep = nil,      -- (tests: stands in for the 100 ms waits)
}

local function sleep(seconds)
    if Profiles.sleep then return Profiles.sleep(seconds) end
    require("ffi/util").usleep(math.floor(seconds * 1000000))
end

local function lipcOpen()
    if Profiles.open_lipc then return Profiles.open_lipc() end
    local ok, lipc = pcall(require, "libopenlipclua")
    if not ok or type(lipc) ~= "table" or type(lipc.open_no_name) ~= "function" then return nil, "no lipc" end
    local opened, handle = pcall(lipc.open_no_name)
    if not opened or not handle then return nil, "lipc" end
    return handle
end

--- A Kindle whose Wi-Fi service can be asked for its networks.
function Profiles.available()
    if Profiles.open_lipc then return true end
    local okd, Device = pcall(require, "device")
    if not (okd and type(Device) == "table" and Device.isKindle and Device:isKindle()) then return false end
    if Device.model == "Kindle2" or Device.model == "KindleDX" or Device.model == "KindleDXG" then return false end
    local ok, lipc = pcall(require, "libopenlipclua")
    return ok and type(lipc) == "table" and type(lipc.open_no_name) == "function"
end

-- (one of wifid's lists, as a Lua table; nil and why when it can't be read)
local function readHash(property)
    local handle, why = lipcOpen()
    if not handle then return nil, why end
    local input, result, rows
    local ok = pcall(function()
        input = handle:new_hasharray()
        result = handle:access_hash_property(Profiles.WIFID, property, input)
        rows = result and result:to_table()
    end)
    if result then pcall(result.destroy, result) end
    if input then pcall(input.destroy, input) end
    pcall(handle.close, handle)
    if not ok or type(rows) ~= "table" then return nil, "unreadable" end
    return rows
end

local function text(v) return type(v) == "string" and v ~= "" and v or nil end

--- A network's name as wifid takes it: 1 to 32 bytes, one line.
function Profiles.validName(name)
    return type(name) == "string" and #name >= 1 and #name <= 32 and not name:find("[%z\r\n]")
end

--- A WPA password: 8 to 63 characters, or 64 hex digits; nil or "" is an open network.
function Profiles.validPsk(psk)
    if psk == nil or psk == "" then return true end
    if type(psk) ~= "string" then return false end
    if #psk == 64 and psk:match("^%x+$") then return true end
    return #psk >= 8 and #psk <= 63 and not psk:find("%c")
end

local function yes(value)
    return value == true or value == 1 or tostring(value):lower() == "yes" or value == "1"
end

-- The hub item only represents open and personal networks. Other methods
-- can carry similarly named fields, but need more than a shared password.
local function unsupported(row)
    local flags = (tostring(row.smethod or "") .. " " .. tostring(row.key_mgmt or row.flags or "")):upper()
    return yes(row.enterprise) or flags:find("EAP", 1, true) or flags:find("WEP", 1, true)
        or flags:find("OWE", 1, true) or flags:find("WAPI", 1, true)
end

--- The saved networks: { name, psk (when wifid hands it back), open (an
--- open network), netid }, each name once. nil and why when wifid can't be
--- asked.
function Profiles.list()
    local rows, why = readHash("profileData")
    if not rows then return nil, why end
    local out, have = {}, {}
    for _i, p in ipairs(rows) do
        local name = type(p) == "table" and text(p.essid) or nil
        -- A partial reply must not look like networks forgotten on this Kindle.
        if not Profiles.validName(name) then return nil, "unreadable" end
        if not have[name] then
            have[name] = true
            local psk = text(p.psk)
            local hidden = unsupported(p) or (psk and (not Profiles.validPsk(psk) or psk:match("^%*+$")))
            if hidden then psk = nil end
            local secured = p.secured
            if type(secured) == "string" then secured = secured:lower() end
            local method = type(p.smethod) == "string" and p.smethod:lower() or ""
            local open = not psk and not hidden and (secured == "no" or secured == 0 or secured == false
                or (secured == nil and (method == "none" or method == "open")))
            out[#out + 1] = { name = name, psk = psk, open = open or nil, netid = tonumber(p.netid) }
        end
    end
    return out
end

--- The name of the network the Kindle is on now, or nil.
function Profiles.current()
    local rows = readHash("currentEssid")
    local row = type(rows) == "table" and rows[1] or nil
    return type(row) == "table" and text(row.essid) or nil
end

--- The networks wifid saw at its last look: { name, secured, signal (0–100 or nil) }, strongest first, each name once.
function Profiles.inRange()
    local rows = readHash("scanList")
    local best = {}
    for _i, n in ipairs(rows or {}) do
        local name = type(n) == "table" and text(n.essid) or nil
        if name and Profiles.validName(name) then
            -- Older scans can have just the secured field, without key_mgmt.
            local flags = tostring(n.key_mgmt or n.flags or ""):upper()
            local secured = yes(n.secured) or yes(n.enterprise) or flags:find("WPA", 1, true)
                or flags:find("SAE", 1, true) or flags:find("PSK", 1, true) or flags:find("WEP", 1, true)
                or flags:find("EAP", 1, true)
            local signal, top = tonumber(n.signal), tonumber(n.signal_max)
            local quality = signal and top and top > 0 and math.floor(signal * 100 / top) or nil
            local was = best[name]
            if not was or (quality or -1) > (was.signal or -1) then
                best[name] = { name = name, secured = not not (secured or (was and was.secured)), signal = quality }
            elseif secured then
                was.secured = true
            end
        end
    end
    local out = {}
    for _name, n in pairs(best) do out[#out + 1] = n end
    table.sort(out, function(a, b)
        if (a.signal or -1) ~= (b.signal or -1) then return (a.signal or -1) > (b.signal or -1) end
        return a.name < b.name
    end)
    return out
end

--- Ask wifid to look for networks again, and wait (up to SCAN_WAIT seconds) until it has.
function Profiles.scan()
    local handle = lipcOpen()
    if not handle then return false end
    local asked, value, err = pcall(handle.set_string_property, handle, Profiles.WIFID, "scan", "")
    asked = asked and value ~= false and not (value == nil and err ~= nil)
    local started, done = false, false
    if asked then
        for i = 1, Profiles.SCAN_WAIT * 4 do
            sleep(0.25)
            local ok, state = pcall(handle.get_string_property, handle, Profiles.WIFID, "scanState")
            if not ok or type(state) ~= "string" or state == "" then break end
            local scanning = state ~= "idle"
            -- (done once it has looked, or when it never seemed to start: a second gone by)
            if scanning then started = true elseif started or i >= 4 then done = true; break end
        end
    end
    pcall(handle.close, handle)
    return done
end

-- (the saved network of that name, false when there's none, nil and why when wifid can't be asked)
local function find(name)
    local list, why = Profiles.list()
    if not list then return nil, why end
    for _i, p in ipairs(list) do
        if p.name == name then return p end
    end
    return false
end

-- (wifid shows the change: the network there, or gone)
local function waitFor(name, present)
    for _i = 1, Profiles.WAIT do
        local p = find(name)
        if p ~= nil and (p ~= false) == present then return true end
        sleep(0.1)
    end
    return false
end

local function create(name, psk)
    local handle, why = lipcOpen()
    if not handle then return false, why end
    local input, result
    local ok = pcall(function()
        input = handle:new_hasharray()
        input:add_hash()
        input:put_string(0, "essid", name)
        if psk and psk ~= "" then
            input:put_string(0, "secured", "yes")
            input:put_string(0, "psk", psk)
            input:put_int(0, "store_nw_user_pref", 0) -- (as KOReader: the password isn't for Amazon to keep)
        else
            input:put_string(0, "secured", "no")
        end
        result = handle:access_hash_property(Profiles.WIFID, "createProfile", input)
    end)
    if result then pcall(result.destroy, result) end
    if input then pcall(input.destroy, input) end
    pcall(handle.close, handle)
    if not ok then return false, "refused" end
    if not waitFor(name, true) then return false, "not saved" end
    return true
end

local function delete(name, netid)
    local function ask(value, numeric)
        -- The radio can roam after the page was shown or the sync was planned.
        local current = Profiles.current()
        if not current or current == name then return false end
        local handle = lipcOpen()
        if not handle then return false end
        local ok, result, err = pcall(numeric and handle.set_int_property or handle.set_string_property, handle, Profiles.WIFID, "deleteProfile", value)
        pcall(handle.close, handle)
        return ok and result ~= false and not (result == nil and err ~= nil)
    end
    -- (deleteProfile is a string on a Paperwhite 3: the network's name; its number where that's refused, as ZenOS's menu does)
    if ask(name, false) and waitFor(name, false) then return true end
    -- Never pass a numeric ID as a string. It could name a different network.
    if netid and ask(netid, true) and waitFor(name, false) then return true end
    return false, "not forgotten"
end

--- Save a network: `psk` nil or "" for an open one. One of that name that's
--- already saved is replaced (and put back as it was if the new one isn't
--- taken).
function Profiles.add(name, psk)
    if not Profiles.validName(name) then return false, "name" end
    if not Profiles.validPsk(psk) then return false, "password" end
    psk = psk ~= "" and psk or nil
    local had, why = find(name)
    if had == nil then return false, why end
    if not had then return create(name, psk) end
    if (psk and had.psk == psk) or (not psk and had.open) then return true end -- (already so)
    if not had.psk and not had.open then return false, "unreadable" end
    if not delete(name, had.netid) then return false, "not replaced" end
    local made, err = create(name, psk)
    if not made and (had.psk or had.open) then create(name, had.psk) end
    return made, err
end

--- Forget a saved network (true when it's gone, or wasn't saved).
function Profiles.forget(name)
    if not Profiles.validName(name) then return false, "name" end
    local had, why = find(name)
    if had == nil then return false, why end
    if not had then return true end
    return delete(name, had.netid)
end

return Profiles
