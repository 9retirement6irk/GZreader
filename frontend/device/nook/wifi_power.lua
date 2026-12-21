--[[--
The Nook 1st Edition's Wi-Fi power saving, through the wireless extensions'
ioctls (SIOCGIWPOWER / SIOCSIWPOWER: what `iwconfig eth0 power off` does;
Android 1.5 has no iwconfig). With power saving on, the Marvell chip naps
between packets: a strong signal still lost 2 pings in 5 and took 50-75 ms
to the router, and GZreader's HTTPS requests timed out. Android manages it
itself; while GZreader runs, its start script brings Wi-Fi up and turns
power saving off (gzreader.sh).

As a module: WifiPower.get(ifname) -> "on" / "off", nil, how; or nil, err.
WifiPower.set(ifname, on, how) -> true or nil, err.
As a script (from koreader/): ./luajit frontend/device/nook/wifi_power.lua get|off|on [eth0]

`how` is the rest of what the driver answered ({ value, flags, fixed }): its
own description of "on". A driver may want that back to turn power saving on
again: on the owner's Kindle Scribe a plain "on" (nothing but disabled = 0)
was accepted and power saving still read off (six times in its logs between
2026-11-17 and 12-14), so whoever turns it off keeps `how` and gives it back.
Its driver's code says why (read out of the 5.20.3 firmware, 2026-12-21): the
value is the mode, 0 off, 1 and 2 the two kinds of saving, whether or not
`disabled` is set.

Where the driver has no wireless extensions for it, nl80211 has: the
Paperwhite 3's cfg80211 was built without them (the ioctl answers "Operation
not supported") and takes "set power save" from the `iw` that is on the
Kindle (`iw dev wlan0 set power_save off`; read out of its 5.16.2.1.1
firmware, where the Kindle's own Wi-Fi service sends the same command).
Tried only when the ioctl says it isn't there and an `iw` is; `how` is nil
then.
]]

local ffi = require("ffi")

pcall(ffi.cdef, [[
int socket(int domain, int type, int protocol);
int ioctl(int fd, unsigned long request, ...);
int close(int fd);
char *strerror(int errnum);
struct gz_iw_param { int32_t value; uint8_t fixed; uint8_t disabled; uint16_t flags; };
struct gz_iwreq { char name[16]; union { struct gz_iw_param power; char pad[16]; } u; };
]])

local WifiPower = {
    SIOCGIWPOWER = 0x8B2D,
    SIOCSIWPOWER = 0x8B2C,
    AF_INET = 2, SOCK_DGRAM = 2,
    C = ffi.C, -- (a test replaces it)
    errno = ffi.errno,
    EOPNOTSUPP = 95, ENOTTY = 25, -- "there are no wireless extensions for this here"
    -- nl80211 instead, through the device's own iw (never one of ours)
    IW = { "/usr/sbin/iw", "/sbin/iw", "/usr/bin/iw", "/bin/iw" },
    exists = function(path) local f = io.open(path, "r"); if f then f:close() end; return f ~= nil end,
    popen = io.popen,
    iw_bin = nil,  -- the iw found (false: none)
    via_iw = {},   -- interfaces that answered through iw: asked there from then on
}

local function request(ifname, ioc, disabled, how)
    local C = WifiPower.C
    local fd = C.socket(WifiPower.AF_INET, WifiPower.SOCK_DGRAM, 0)
    if fd < 0 then return nil, "no socket: " .. ffi.string(C.strerror(ffi.errno())) end
    local req = ffi.new("struct gz_iwreq")
    ffi.copy(req.name, ifname, math.min(#ifname, 15))
    if disabled ~= nil then req.u.power.disabled = disabled and 1 or 0 end
    if type(how) == "table" then
        req.u.power.value = tonumber(how.value) or 0
        req.u.power.flags = tonumber(how.flags) or 0
        req.u.power.fixed = tonumber(how.fixed) or 0
    end
    local r = C.ioctl(fd, ioc, req)
    local errno = r < 0 and WifiPower.errno() or nil
    local err = errno and ffi.string(C.strerror(errno)) or nil
    C.close(fd)
    if err then return nil, err, errno end
    return req
end

local function iwBin()
    if WifiPower.iw_bin == nil then
        WifiPower.iw_bin = false
        for _i, path in ipairs(WifiPower.IW) do
            if WifiPower.exists(path) then WifiPower.iw_bin = path; break end
        end
    end
    return WifiPower.iw_bin or nil
end

-- `iw dev <ifname> <what>`: what it printed, or nil, why
local function iw(ifname, what)
    local bin = iwBin()
    if not bin then return nil, "no iw" end
    if not ifname:match("^[%w_.-]+$") then return nil, "not an interface's name" end
    local ok, p = pcall(WifiPower.popen, bin .. " dev " .. ifname .. " " .. what .. " 2>&1", "r")
    if not ok or not p then return nil, "iw didn't start" end
    local out = p:read("*a") or ""
    p:close()
    return out
end

local function firstLine(out) return (out:match("([^\r\n]+)") or "nothing"):sub(1, 80) end

local function iwGet(ifname)
    local out, why = iw(ifname, "get power_save")
    if not out then return nil, why end
    local state = out:match("Power save:%s*(%a+)")
    if state ~= "on" and state ~= "off" then return nil, "iw: " .. firstLine(out) end
    return state
end

-- (iw prints nothing when the kernel took it)
local function iwSet(ifname, on)
    local out, why = iw(ifname, "set power_save " .. (on and "on" or "off"))
    if not out then return nil, why end
    if out:match("%S") then return nil, "iw: " .. firstLine(out) end
    return true
end

local function noWext(errno) return errno == WifiPower.EOPNOTSUPP or errno == WifiPower.ENOTTY end

--- "on" or "off", nil, and how the driver describes it; or nil, why.
function WifiPower.get(ifname)
    ifname = ifname or "eth0"
    if WifiPower.via_iw[ifname] then return iwGet(ifname) end
    local req, err, errno = request(ifname, WifiPower.SIOCGIWPOWER)
    if not req then
        if noWext(errno) and iwBin() then
            local state, why = iwGet(ifname)
            if state then
                WifiPower.via_iw[ifname] = true
                return state
            end
            return nil, err .. " (" .. tostring(why) .. ")" -- (both reasons, for the log)
        end
        return nil, err
    end
    local p = req.u.power
    return p.disabled ~= 0 and "off" or "on", nil,
        { value = tonumber(p.value), flags = tonumber(p.flags), fixed = tonumber(p.fixed) }
end

--- Power saving on or off. True, or nil, why. `how` (what get answered while
--- it was on) goes with "on" only: "off" is disabled = 1 and nothing else.
function WifiPower.set(ifname, on, how)
    ifname = ifname or "eth0"
    if WifiPower.via_iw[ifname] then return iwSet(ifname, on) end
    local req, err, errno = request(ifname, WifiPower.SIOCSIWPOWER, not on, on and how or nil)
    if not req then
        if noWext(errno) and iwBin() then
            local ok, why = iwSet(ifname, on)
            if ok then
                WifiPower.via_iw[ifname] = true
                return true
            end
            return nil, err .. " (" .. tostring(why) .. ")"
        end
        return nil, err
    end
    return true
end

-- run as a script: print what it did (the start script logs it)
if arg and arg[0] and arg[0]:match("wifi_power%.lua$") then
    local what, ifname = arg[1] or "get", arg[2] or "eth0"
    if what == "off" or what == "on" then
        local before = WifiPower.get(ifname)
        local ok, err = WifiPower.set(ifname, what == "on")
        local after = WifiPower.get(ifname)
        print(ok and ("power saving " .. tostring(before) .. " -> " .. tostring(after))
            or ("power saving not changed (" .. tostring(before) .. "): " .. tostring(err)))
        os.exit(ok and 0 or 1)
    end
    local state, err = WifiPower.get(ifname)
    print(state and ("power saving " .. state) or ("power saving unknown: " .. tostring(err)))
    os.exit(state and 0 or 1)
end

return WifiPower
