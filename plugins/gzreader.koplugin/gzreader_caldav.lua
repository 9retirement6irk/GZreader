--[[--
CalDAV client for the Calendar tab: finds your calendars, fetches their
events for a date range, and adds new events.

- Discovery (RFC 4791 / 6764): the address you give → current-user-principal
  → calendar-home-set → the calendars in it (VEVENT ones). An address that
  is a calendar itself works too, and /.well-known/caldav is tried when the
  address has no path.
- Events: one calendar-query REPORT per calendar with a time range, asking
  the server to expand repeating events (<C:expand>, times then come in
  UTC). Servers that don't expand send the RRULE: it's expanded here
  (DAILY / WEEKLY / MONTHLY / YEARLY with INTERVAL, COUNT, UNTIL, BYDAY,
  BYMONTHDAY, BYMONTH, BYSETPOS, WKST; EXDATE; changed single occurrences
  via RECURRENCE-ID).
- New events (CalDAV:createEvent): one VEVENT PUT as <calendar>/<uid>.ics
  with If-None-Match: * (never over an existing one); timed events in UTC,
  all-day ones as dates. No redirect is followed for a PUT.
- Sign-in: HTTP Basic with your user name and password. Use an app password
  where the server has them (Nextcloud, iCloud, Fastmail, Google…): it's
  kept in GZreader's settings like the Memos token, and never logged (the
  log has addresses only, and passwords are redacted from it anyway).
- Times with a TZID that the server didn't expand are read as the Kindle's
  own time zone (GZreader's time zone setting); UTC and all-day times are
  exact.
]]

local ltn12 = require("ltn12")
local Log = require("gzreader_log")

local CalDAV = {}
CalDAV.__index = CalDAV

--- `store` is plugin.store.caldav (server, username, password, home, calendars).
function CalDAV:new(store)
    return setmetatable({ store = store }, self)
end

function CalDAV:isConnected()
    return self.store.server ~= nil and self.store.username ~= nil and self.store.password ~= nil
end

function CalDAV.normalizeServer(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    if not s:match("^https?://") then s = "https://" .. s end
    if not s:match("^https?://[^/]+") then return nil end
    return s
end

local function b64(s)
    local ok, mime = pcall(require, "mime")
    if ok and mime and mime.b64 then return (mime.b64(s)) end
    return require("ffi/sha2").bin_to_base64(s)
end

--- The scheme and host of a URL ("https://host:port").
local function origin(url) return url:match("^(https?://[^/]+)") end

--- `href` (as servers send it: a path, or a full URL) made absolute against `base`.
function CalDAV.absolute(base, href)
    if href:match("^https?://") then return href end
    if href:sub(1, 1) == "/" then return origin(base) .. href end
    return (base:gsub("[^/]*$", "")) .. href
end

---------------------------------------------------------------- XML

local function localName(name) return (tostring(name or ""):gsub("^.*:", "")) end

local function kids(el, name)
    local out = {}
    for _i, k in ipairs(el and el.kids or {}) do
        if k.type == "element" and (not name or localName(k.name) == name) then out[#out + 1] = k end
    end
    return out
end

local function child(el, name) return kids(el, name)[1] end

local function find(el, name, out)
    out = out or {}
    for _i, k in ipairs(el and el.kids or {}) do
        if k.type == "element" then
            if localName(k.name) == name then out[#out + 1] = k end
            find(k, name, out)
        end
    end
    return out
end

local function text(el)
    if not el then return nil end
    local t = {}
    for _i, k in ipairs(el.kids or {}) do
        if k.type == "text" then t[#t + 1] = k.value
        elseif k.type == "element" then t[#t + 1] = text(k) or "" end
    end
    return table.concat(t)
end

--- The <response> elements of a multistatus document: { href, props = { name = element } }.
function CalDAV.parseMultistatus(xml)
    local SLAXML = require("gzreader_slaxml")
    local ok, doc = pcall(SLAXML.dom, SLAXML, xml or "", { stripWhitespace = false })
    if not ok or not doc then return nil, "bad XML" end
    local out = {}
    for _i, r in ipairs(find(doc, "response")) do
        local item = { href = (text(child(r, "href")) or ""):gsub("^%s+", ""):gsub("%s+$", ""), props = {} }
        for _j, ps in ipairs(kids(r, "propstat")) do
            local status = text(child(ps, "status")) or ""
            if status:match(" 2%d%d") or status == "" then
                for _k, prop in ipairs(kids(ps, "prop")) do
                    for _l, p in ipairs(kids(prop)) do item.props[localName(p.name)] = p end
                end
            end
        end
        out[#out + 1] = item
    end
    return out
end
CalDAV._text, CalDAV._find, CalDAV._kids = text, find, kids

---------------------------------------------------------------- HTTP

--- One request. Returns code, body, headers, err ("unreachable", "unauthorized", "http_<code>").
function CalDAV:request(method, url, body, depth, opts)
    opts = opts or {}
    local Api = require("gzreader_api")
    local chunks = {}
    local headers = {
        ["Authorization"] = "Basic " .. b64((self.store.username or "") .. ":" .. (self.store.password or "")),
        ["Accept"] = "text/xml, application/xml, */*",
        ["Content-Type"] = body and (opts.content_type or "application/xml; charset=utf-8") or nil,
        ["Depth"] = depth,
    }
    for k, v in pairs(opts.headers or {}) do headers[k] = v end
    local code, _, resp_headers = Api.rawRequest(method, url, {
        headers = headers, raw_body = body, sink = ltn12.sink.table(chunks), timeouts = opts.timeouts or { 15, 60 },
    })
    local out = table.concat(chunks)
    if not code then return nil, nil, nil, "unreachable" end
    if code == 401 or code == 403 then return code, out, resp_headers, "unauthorized" end
    if code >= 300 and code < 400 then return code, out, resp_headers end
    if code >= 400 then return code, out, resp_headers, "http_" .. code end
    return code, out, resp_headers
end

--- May a request carrying the account's password follow a redirect from
--- `from` to `to`? Not from https to http, and only within the same site: the
--- same host, one under it, or one beside it under a parent that has a dot
--- (iCloud sends caldav.icloud.com to p12-caldav.icloud.com; dav.example.com
--- may not send it to example.net).
function CalDAV.mayFollow(from, to)
    local fs, fh = tostring(from):lower():match("^(https?)://([^/:?#]+)")
    local ts, th = tostring(to):lower():match("^(https?)://([^/:?#]+)")
    if not fs or not ts then return false end
    if fs == "https" and ts ~= "https" then return false end
    if th == fh or th:sub(-(#fh + 1)) == "." .. fh then return true end
    local parent = fh:match("^[^.]+%.(.+)$")
    if not parent or not parent:find(".", 1, true) or parent:match("^[%d.]+$") then return false end
    return th == parent or th:sub(-(#parent + 1)) == "." .. parent
end

--- PROPFIND, following redirects. Returns responses, final url, err.
function CalDAV:propfind(url, depth, props)
    local body = '<?xml version="1.0" encoding="utf-8"?>'
        .. '<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:ic="http://apple.com/ns/ical/">'
        .. "<d:prop>" .. props .. "</d:prop></d:propfind>"
    for _i = 1, 4 do
        local code, out, headers, err = self:request("PROPFIND", url, body, depth)
        if err then return nil, url, err end
        if code >= 300 and code < 400 then
            local loc = headers and (headers.location or headers.Location)
            if not loc then return nil, url, "http_" .. code end
            local to = CalDAV.absolute(url, loc)
            -- (the password goes with every request: not to another site, never from https to http)
            if not CalDAV.mayFollow(url, to) then
                require("gzreader_log").warn("calendar: not following a redirect from", origin(url), "to", origin(to))
                return nil, url, "redirected_away"
            end
            url = to
        else
            local list, perr = CalDAV.parseMultistatus(out)
            if not list then return nil, url, perr end
            return list, url
        end
    end
    return nil, url, "too many redirects"
end

local function hrefIn(prop)
    local h = prop and child(prop, "href")
    local t = text(h)
    return t and (t:gsub("^%s+", ""):gsub("%s+$", "")) or nil
end

local function isCalendar(props)
    local rt = props.resourcetype
    if not (rt and child(rt, "calendar")) then return false end
    local comps = props["supported-calendar-component-set"]
    if not comps then return true end
    for _i, c in ipairs(kids(comps, "comp")) do
        for _j, a in ipairs(c.attr or {}) do
            if localName(a.name) == "name" and a.value == "VEVENT" then return true end
        end
    end
    return false
end

local CAL_PROPS = "<d:resourcetype/><d:displayname/><c:supported-calendar-component-set/><ic:calendar-color/><cs:getctag/>"

--- Find the calendars. Returns { home, calendars = { {href, name, color} } } or nil, err.
function CalDAV:discover()
    local server = self.store.server
    local tries = { server }
    if not server:match("^https?://[^/]+/.") then tries[#tries + 1] = origin(server) .. "/.well-known/caldav" end
    local principal, home, start, last_err
    for _i, url in ipairs(tries) do
        local list, final, err = self:propfind(url, "0",
            "<d:current-user-principal/><c:calendar-home-set/>" .. CAL_PROPS)
        if err == "unauthorized" then return nil, err end
        if list and list[1] then
            local p = list[1].props
            if isCalendar(p) then -- the address is a calendar
                return { home = nil, calendars = { {
                    href = final, name = text(p.displayname) ~= "" and text(p.displayname) or "Calendar",
                    color = text(p["calendar-color"]),
                } } }
            end
            home = hrefIn(p["calendar-home-set"])
            principal = hrefIn(p["current-user-principal"])
            start = final
            if home or principal then break end
        end
        last_err = err or last_err
    end
    if not home and principal then
        local list, final, err = self:propfind(CalDAV.absolute(start, principal), "0", "<c:calendar-home-set/>")
        if err then return nil, err end
        home = list and list[1] and hrefIn(list[1].props["calendar-home-set"])
        start = final
    end
    if not home then return nil, last_err or "no calendars found at this address" end
    home = CalDAV.absolute(start, home)
    local list, final, err = self:propfind(home, "1", CAL_PROPS)
    if err then return nil, err end
    local cals = {}
    for _i, r in ipairs(list or {}) do
        if isCalendar(r.props) then
            local name = text(r.props.displayname)
            cals[#cals + 1] = {
                href = CalDAV.absolute(final, r.href),
                name = (name and name ~= "") and name or (r.href:match("([^/]+)/?$") or "Calendar"),
                color = text(r.props["calendar-color"]),
            }
        end
    end
    table.sort(cals, function(a, b) return a.name:lower() < b.name:lower() end)
    return { home = home, calendars = cals }
end

---------------------------------------------------------------- iCalendar

--- RFC 5545 lines: unfolded, as { name, params = {}, value }.
function CalDAV.icalLines(data)
    data = (data or ""):gsub("\r\n", "\n"):gsub("\n[ \t]", "")
    local out = {}
    for line in data:gmatch("[^\n]+") do
        local head, value = line:match("^([^:]+):(.*)$")
        if head then
            local name, rest = head:match("^([^;]+)(.*)$")
            local params = {}
            for k, v in rest:gmatch(';([^=;]+)=("?[^;]*"?)') do params[k:upper()] = v:gsub('^"(.*)"$', "%1") end
            out[#out + 1] = { name = name:upper(), params = params, value = value }
        end
    end
    return out
end

local function unescape(s)
    return (s or ""):gsub("\\[nN]", "\n"):gsub("\\([,;\\])", "%1")
end

-- Dates worked out by arithmetic, not os.time / os.date: on a Kindle those
-- only reach 1901–2038 (a 32-bit clock), and calendars have dates outside
-- that. An iCloud link's time zone starts in 1883 (DTSTART:18831118T120358),
-- and os.time gave nil: "attempt to perform arithmetic on local 't'".

--- Days since 1970-01-01 for a (proleptic Gregorian) date.
local function daysFromCivil(y, m, d)
    y = m <= 2 and y - 1 or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
    return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end

--- The other way: days since 1970-01-01 -> year, month, day.
local function civilFromDays(z)
    z = z + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end

--- os.time for UTC fields, any year (fields as os.time takes them: the hour
--- 12 when missing; months and days past their end carry over).
local function timegm(f)
    local y, m = f.year, f.month or 1
    y, m = y + math.floor((m - 1) / 12), (m - 1) % 12 + 1
    return (daysFromCivil(y, m, 1) + (f.day or 1) - 1) * 86400
        + (f.hour or 12) * 3600 + (f.min or 0) * 60 + (f.sec or 0)
end
CalDAV.timegm = timegm

--- os.date("!*t", t), any year: { year, month, day, hour, min, sec, wday, yday }.
local function utcFields(t)
    local days = math.floor(t / 86400)
    local s = t - days * 86400
    local y, m, d = civilFromDays(days)
    return { year = y, month = m, day = d, hour = math.floor(s / 3600), min = math.floor(s % 3600 / 60), sec = s % 60,
        wday = (days + 4) % 7 + 1, yday = days - daysFromCivil(y, 1, 1) + 1, isdst = false }
end
CalDAV.utcFields = utcFields

--- os.time for the Kindle's own time zone; outside the years the Kindle's
--- clock reaches, the offset it has now.
local function localTime(f)
    local t = os.time(f)
    if t then return t end
    local now = os.time()
    return timegm(f) - (timegm(os.date("*t", now)) - now)
end
CalDAV.localTime = localTime

--- localFields(t) in the Kindle's time zone, any year (outside the years
--- the Kindle's clock reaches: the offset it has now).
local function localFields(t)
    if t >= -2147483648 and t < 2147483648 then return os.date("*t", t) end
    local now = os.time()
    local f = utcFields(t + (timegm(os.date("*t", now)) - now))
    f.isdst = nil
    return f
end
CalDAV.localFields = localFields

---------------------------------------------------------------- time zones (VTIMEZONE)

local function tzOffset(s) -- "+0100", "-0430", "+053000" → seconds
    local sign, h, m, sec = (s or ""):match("^([+-])(%d%d)(%d%d)(%d*)$")
    if not sign then return nil end
    local v = tonumber(h) * 3600 + tonumber(m) * 60 + (tonumber(sec) or 0)
    return sign == "-" and -v or v
end

local DAYS = { SU = 1, MO = 2, TU = 3, WE = 4, TH = 5, FR = 6, SA = 7 }

--- Wall-clock fields as if they were UTC (so arithmetic ignores the Kindle's zone).
local function wallTime(f) return timegm(f) end

--- When a yearly transition rule (BYMONTH + BYDAY like 2SU / -1SU) happens in `year`, in wall time.
local function transitionIn(year, rule, at)
    local month = tonumber(rule.BYMONTH)
    local nth, code = (rule.BYDAY or ""):match("^([+-]?%d*)(%a%a)$")
    if not (month and code and DAYS[code:upper()]) then return nil end
    local wd = DAYS[code:upper()]
    local list = {}
    for d = 1, 31 do
        local t = wallTime{ year = year, month = month, day = d, hour = 12 }
        local f = utcFields(t)
        if f.month ~= month then break end
        if f.wday == wd then list[#list + 1] = d end
    end
    local k = tonumber(nth) or 1
    local day = k > 0 and list[k] or list[#list + k + 1]
    if not day then return nil end
    return wallTime{ year = year, month = month, day = day, hour = at.hour, min = at.min, sec = at.sec }
end

--- The UTC offset (s) in force at `wall` (wall-clock time as UTC epoch) in a VTIMEZONE.
function CalDAV.zoneOffset(zone, wall)
    local best_t, best_off
    local year = utcFields(wall).year
    for _i, c in ipairs(zone) do
        local cands = {}
        if c.rule and (c.rule.FREQ or ""):upper() == "YEARLY" and c.rule.BYMONTH then
            local untilt = c.rule.UNTIL and CalDAV.parseTime(c.rule.UNTIL)
            for y = year - 1, year do
                local t = transitionIn(y, c.rule, utcFields(c.start))
                if t and t >= c.start and not (untilt and t - (c.from or 0) > untilt) then cands[#cands + 1] = t end
            end
        else
            cands[1] = c.start
        end
        for _j, t in ipairs(cands) do
            if t <= wall and (not best_t or t > best_t) then best_t, best_off = t, c.to end
        end
    end
    if best_off then return best_off end
    local first
    for _i, c in ipairs(zone) do if not first or c.start < first.start then first = c end end
    return first and (first.from or first.to) or 0
end

--- The VTIMEZONEs in iCalendar lines: { [TZID] = { {start, from, to, rule} } }.
function CalDAV.parseZones(lines)
    local zones, zone, comp = {}, nil, nil
    for _i, l in ipairs(lines) do
        local v = l.value:upper()
        if l.name == "BEGIN" and v == "VTIMEZONE" then zone = { id = nil, comps = {} }
        elseif zone and l.name == "END" and v == "VTIMEZONE" then
            if zone.id and #zone.comps > 0 then zones[zone.id] = zone.comps end
            zone = nil
        elseif zone and l.name == "BEGIN" and (v == "STANDARD" or v == "DAYLIGHT") then comp = {}
        elseif zone and comp and l.name == "END" and (v == "STANDARD" or v == "DAYLIGHT") then
            if comp.start and comp.to then zone.comps[#zone.comps + 1] = comp end
            comp = nil
        elseif zone and not comp and l.name == "TZID" then zone.id = l.value
        elseif comp then
            if l.name == "DTSTART" then
                local Y, M, D, h, mi, sec = l.value:match("^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)(%d%d)")
                if Y then comp.start = wallTime{ year = tonumber(Y), month = tonumber(M), day = tonumber(D),
                    hour = tonumber(h), min = tonumber(mi), sec = tonumber(sec) } end
            elseif l.name == "TZOFFSETTO" then comp.to = tzOffset(l.value)
            elseif l.name == "TZOFFSETFROM" then comp.from = tzOffset(l.value)
            elseif l.name == "RRULE" then
                comp.rule = {}
                for k, val in l.value:gmatch("([^=;]+)=([^;]+)") do comp.rule[k:upper()] = val end
            end
        end
    end
    return zones
end

--- An iCalendar date or date-time: epoch seconds, all_day. `zones`: the
--- VTIMEZONEs of the same data (a TZID time is converted with its zone;
--- a TZID without one, or a floating time, is read in the Kindle's zone).
function CalDAV.parseTime(value, params, zones)
    params = params or {}
    if value:match("^%d%d%d%d%d%d%d%d$") or params.VALUE == "DATE" then
        local y, m, d = value:match("^(%d%d%d%d)(%d%d)(%d%d)")
        if not y then return nil end
        return localTime{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0 }, true
    end
    local Y, M, D, h, mi, sec, z = value:match("^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)(%d%d)(Z?)$")
    if not Y then return nil end
    local f = { year = tonumber(Y), month = tonumber(M), day = tonumber(D), hour = tonumber(h), min = tonumber(mi), sec = tonumber(sec) }
    if z == "Z" then return timegm(f), false end
    local zone = params.TZID and zones and zones[params.TZID]
    if zone then
        local wall = wallTime(f)
        return wall - CalDAV.zoneOffset(zone, wall), false
    end
    f.isdst = nil
    return localTime(f), false -- floating, or a TZID without its VTIMEZONE: the Kindle's time zone
end

--- An iCalendar DURATION in seconds.
function CalDAV.parseDuration(s)
    local sign, rest = (s or ""):match("^([+-]?)P(.*)$")
    if not rest then return nil end
    local secs = 0
    local w = rest:match("^(%d+)W") ; if w then secs = secs + tonumber(w) * 604800 end
    local d = rest:match("(%d+)D") ; if d then secs = secs + tonumber(d) * 86400 end
    local t = rest:match("T(.*)$") or ""
    local h = t:match("(%d+)H") ; if h then secs = secs + tonumber(h) * 3600 end
    local mi = t:match("(%d+)M") ; if mi then secs = secs + tonumber(mi) * 60 end
    local sec = t:match("(%d+)S") ; if sec then secs = secs + tonumber(sec) end
    return sign == "-" and -secs or secs
end

--- The VEVENTs in iCalendar data: { uid, title, start, finish, all_day, location, notes, rrule, exdates, recurrence_id }.
function CalDAV.parseEvents(data)
    local events, ev = {}, nil
    local depth = 0
    local lines = CalDAV.icalLines(data)
    local zones = CalDAV.parseZones(lines)
    for _i, l in ipairs(lines) do
        if l.name == "BEGIN" then
            if l.value:upper() == "VEVENT" and depth == 0 then ev = { exdates = {} } end
            if ev and l.value:upper() ~= "VEVENT" then depth = depth + 1 end -- VALARM inside
        elseif l.name == "END" then
            if ev and l.value:upper() ~= "VEVENT" then depth = depth - 1
            elseif ev and l.value:upper() == "VEVENT" then
                if ev.start and ev.status ~= "CANCELLED" then
                    if not ev.finish then
                        ev.finish = ev.duration and (ev.start + ev.duration) or (ev.all_day and ev.start + 86400 or ev.start)
                    end
                    ev.duration, ev.status = nil, nil
                    events[#events + 1] = ev
                end
                ev = nil
            end
        elseif ev and depth == 0 then
            local n, v = l.name, l.value
            if n == "UID" then ev.uid = v
            elseif n == "SUMMARY" then ev.title = unescape(v)
            elseif n == "LOCATION" then ev.location = unescape(v)
            elseif n == "DESCRIPTION" then ev.notes = unescape(v):sub(1, 2000)
            elseif n == "STATUS" then ev.status = v:upper()
            elseif n == "DTSTART" then ev.start, ev.all_day = CalDAV.parseTime(v, l.params, zones)
            elseif n == "DTEND" then ev.finish = CalDAV.parseTime(v, l.params, zones)
            elseif n == "DURATION" then ev.duration = CalDAV.parseDuration(v)
            elseif n == "RRULE" then ev.rrule = v
            elseif n == "RECURRENCE-ID" then ev.recurrence_id = CalDAV.parseTime(v, l.params, zones)
            elseif n == "EXDATE" then
                for part in v:gmatch("[^,]+") do
                    local t = CalDAV.parseTime(part, l.params, zones)
                    if t then ev.exdates[t] = true end
                end
            end
        end
    end
    return events
end

---------------------------------------------------------------- repeating events

local WEEKDAYS = { SU = 1, MO = 2, TU = 3, WE = 4, TH = 5, FR = 6, SA = 7 }

local function addMonths(t, n)
    local d = localFields(t)
    d.month = d.month + n
    d.isdst = nil
    return localTime(d)
end

local function daysInMonth(y, m) return daysFromCivil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - daysFromCivil(y, m, 1) end

--- BYSETPOS: of a period's candidates (sorted), the ones at these places
--- (1 the first, -1 the last).
local function setPos(cands, spec)
    if not spec or #cands == 0 then return cands end
    local keep, out = {}, {}
    for v in spec:gmatch("[+-]?%d+") do
        local k = tonumber(v)
        local i = k > 0 and k or #cands + k + 1
        if k ~= 0 and i >= 1 and i <= #cands then keep[i] = true end
    end
    for i, d in ipairs(cands) do if keep[i] then out[#out + 1] = d end end
    return out
end

--- A rule's list of numbers ("1,4,7") as a set, or nil.
local function numSet(spec)
    if not spec then return nil end
    local set, any = {}, false
    for v in spec:gmatch("[+-]?%d+") do set[tonumber(v)] = true; any = true end
    return any and set or nil
end

--- The starts of a repeating event between from and to (epoch), at most `max`.
--- RFC 5545's common parts: FREQ DAILY / WEEKLY / MONTHLY / YEARLY with
--- INTERVAL, COUNT, UNTIL, BYDAY (a filter on DAILY; with a number, e.g.
--- 2TU / -1FR, in a month), BYMONTHDAY, BYMONTH, BYSETPOS (within each month:
--- Outlook's and Apple's "first Monday", "last weekday") and WKST (the
--- week's first day, Monday unless the rule says, for every-other-week rules).
function CalDAV.expandRule(ev, from, to, max)
    max = max or 500
    local rule = {}
    for k, v in (ev.rrule or ""):gmatch("([^=;]+)=([^;]+)") do rule[k:upper()] = v end
    local freq = (rule.FREQ or ""):upper()
    local interval = tonumber(rule.INTERVAL) or 1
    if interval < 1 then interval = 1 end
    local count = tonumber(rule.COUNT)
    local untilt = rule.UNTIL and CalDAV.parseTime(rule.UNTIL)
    local months = numSet(rule.BYMONTH)
    local s = localFields(ev.start)
    local out, n = {}, 0
    local function emit(t)
        if t < ev.start then return true end
        if untilt and t > untilt then return false end
        n = n + 1
        if count and n > count then return false end
        if t + (ev.finish - ev.start) > from and t < to and not ev.exdates[t] then out[#out + 1] = t end
        return #out < max and t < to
    end
    local function at(y, mo, d)
        return localTime{ year = y, month = mo, day = d, hour = s.hour, min = s.min, sec = s.sec }
    end
    local guard = 0
    if freq == "DAILY" then
        -- (BYDAY and BYMONTH only filter a daily rule: "every weekday")
        local wdays
        for code in (rule.BYDAY or ""):gmatch("(%a%a)") do
            wdays = wdays or {}
            local wd = WEEKDAYS[code:upper()]
            if wd then wdays[wd] = true end
        end
        local t = ev.start
        while guard < 20000 do
            guard = guard + 1
            local d = localFields(t)
            if (not wdays or wdays[d.wday]) and (not months or months[d.month]) then
                if not emit(t) then break end
            elseif t >= to or (untilt and t > untilt) then
                break
            end
            d.day = d.day + interval; d.isdst = nil; t = localTime(d)
        end
    elseif freq == "WEEKLY" then
        local wkst = WEEKDAYS[(rule.WKST or "MO"):upper()] or 2
        local offsets = {}
        for code in (rule.BYDAY or ""):gmatch("(%a%a)") do
            local wd = WEEKDAYS[code:upper()]
            if wd then offsets[#offsets + 1] = (wd - wkst) % 7 end
        end
        if #offsets == 0 then offsets = { (s.wday - wkst) % 7 } end
        table.sort(offsets)
        local week = localTime{ year = s.year, month = s.month, day = s.day - (s.wday - wkst) % 7, hour = 12 }
        local done = false
        while not done and guard < 5000 do
            guard = guard + 1
            local w = localFields(week)
            for i, off in ipairs(offsets) do
                local t = at(w.year, w.month, w.day + off)
                if offsets[i - 1] ~= off and (not months or months[localFields(t).month]) then
                    if not emit(t) then done = true; break end
                end
            end
            if not done and (week >= to + 7 * 86400 or (untilt and week > untilt)) then done = true end
            w.day = w.day + 7 * interval; w.isdst = nil; week = localTime(w)
        end
    elseif freq == "MONTHLY" or freq == "YEARLY" then
        -- YEARLY with BYMONTH goes month by month through each year it's in
        local by_month = freq == "YEARLY" and months ~= nil
        local step = freq == "MONTHLY" and interval or (by_month and 1 or 12 * interval)
        local base = localTime{ year = s.year, month = by_month and 1 or s.month, day = 1, hour = 12 }
        local done = false
        while not done and guard < 4000 do
            guard = guard + 1
            local m = localFields(base)
            local cands = {}
            local dim = daysInMonth(m.year, m.month)
            local in_period = true
            if by_month then
                in_period = months[m.month] and (m.year - s.year) % interval == 0
            elseif months and not months[m.month] then
                in_period = false -- (MONTHLY;BYMONTH=…: only those months)
            end
            if not in_period then
                cands = {}
            elseif rule.BYDAY and (freq == "MONTHLY" or rule.BYMONTH) then
                local first_wday = utcFields(timegm{ year = m.year, month = m.month, day = 1, hour = 12 }).wday
                for nth, code in rule.BYDAY:gmatch("([+-]?%d*)(%a%a)") do
                    local wd = WEEKDAYS[code:upper()]
                    local list = {}
                    if wd then
                        for d = 1 + (wd - first_wday) % 7, dim, 7 do list[#list + 1] = d end
                    end
                    local k = tonumber(nth)
                    if not k then for _i, d in ipairs(list) do cands[#cands + 1] = d end
                    elseif k > 0 and list[k] then cands[#cands + 1] = list[k]
                    elseif k < 0 and list[#list + k + 1] then cands[#cands + 1] = list[#list + k + 1] end
                end
                -- (BYMONTHDAY too: both must hold, e.g. Friday the 13th)
                local days = numSet(rule.BYMONTHDAY)
                if days then
                    local keep = {}
                    for _i, d in ipairs(cands) do if days[d] or days[d - dim - 1] then keep[#keep + 1] = d end end
                    cands = keep
                end
            elseif rule.BYMONTHDAY then
                for v in rule.BYMONTHDAY:gmatch("[+-]?%d+") do
                    local k = tonumber(v)
                    local d = k > 0 and k or dim + k + 1
                    if d >= 1 and d <= dim then cands[#cands + 1] = d end
                end
            elseif by_month or freq == "MONTHLY" or m.month == s.month then
                if s.day <= dim then cands = { s.day } end
            end
            table.sort(cands)
            local uniq = {}
            for i, d in ipairs(cands) do if cands[i - 1] ~= d then uniq[#uniq + 1] = d end end
            cands = setPos(uniq, rule.BYSETPOS)
            for _i, d in ipairs(cands) do
                if not emit(at(m.year, m.month, d)) then done = true; break end
            end
            -- (a rule that matches nothing more: stop once past the range)
            if not done and (base >= to + 31 * 86400 or (untilt and base > untilt)) then done = true end
            base = addMonths(base, step)
        end
    else
        if ev.start + (ev.finish - ev.start) > from and ev.start < to then out[1] = ev.start end
    end
    return out
end

--- Events between from and to, one entry per occurrence: repeating events
--- expanded, changed occurrences in place of the ones they change.
function CalDAV.occurrences(events, from, to)
    local overrides, out = {}, {}
    for _i, ev in ipairs(events) do
        if ev.recurrence_id and ev.uid then overrides[ev.uid .. "@" .. ev.recurrence_id] = true end
    end
    for _i, ev in ipairs(events) do
        local len = (ev.finish or ev.start) - ev.start
        if ev.rrule and not ev.recurrence_id then
            for _j, t in ipairs(CalDAV.expandRule(ev, from, to)) do
                if not (ev.uid and overrides[ev.uid .. "@" .. t]) then
                    out[#out + 1] = { uid = ev.uid, title = ev.title, location = ev.location, notes = ev.notes,
                        all_day = ev.all_day, start = t, finish = t + len, repeats = true }
                end
            end
        elseif ev.start < to and ev.start + math.max(len, 1) > from then
            out[#out + 1] = { uid = ev.uid, title = ev.title, location = ev.location, notes = ev.notes,
                all_day = ev.all_day, start = ev.start, finish = ev.finish, repeats = ev.recurrence_id ~= nil or nil }
        end
    end
    return out
end

---------------------------------------------------------------- fetching

local function utc(t) return os.date("!%Y%m%dT%H%M%SZ", t) end

--- One calendar's events between from and to: { … } or nil, err.
function CalDAV:events(href, from, to)
    local body = '<?xml version="1.0" encoding="utf-8"?>'
        .. '<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
        .. '<d:prop><c:calendar-data><c:expand start="' .. utc(from) .. '" end="' .. utc(to) .. '"/></c:calendar-data></d:prop>'
        .. '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">'
        .. '<c:time-range start="' .. utc(from) .. '" end="' .. utc(to) .. '"/>'
        .. "</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>"
    local _, out, _, err = self:request("REPORT", href, body, "1")
    if err then return nil, err end
    local list, perr = CalDAV.parseMultistatus(out)
    if not list then return nil, perr end
    local raw = {}
    for _i, r in ipairs(list) do
        local data = text(r.props["calendar-data"])
        if data and data ~= "" then
            for _j, ev in ipairs(CalDAV.parseEvents(data)) do raw[#raw + 1] = ev end
        end
    end
    return CalDAV.occurrences(raw, from, to)
end

--- Events of the chosen calendars between from and to:
--- { events = { …, cal = index }, failed = { names } } or nil, err.
function CalDAV:sync(calendars, from, to)
    local all, failed, ok_any, first_err = {}, {}, false, nil
    for i, cal in ipairs(calendars or {}) do
        if cal.enabled ~= false then
            local evs, err = self:events(cal.href, from, to)
            if evs then
                ok_any = true
                for _j, ev in ipairs(evs) do ev.cal = i; all[#all + 1] = ev end
            else
                failed[#failed + 1] = cal.name
                first_err = first_err or err
                Log.warn("calendar: couldn't read", cal.name, tostring(err))
                if err == "unauthorized" or err == "unreachable" then return nil, err end
            end
        end
    end
    if not ok_any and #failed > 0 then return nil, first_err end
    table.sort(all, function(a, b)
        if a.start ~= b.start then return a.start < b.start end
        if (a.all_day and 1 or 0) ~= (b.all_day and 1 or 0) then return a.all_day == true end
        return (a.title or "") < (b.title or "")
    end)
    return { events = all, failed = failed }
end

---------------------------------------------------------------- new events

--- Text as an iCalendar TEXT value (RFC 5545 3.3.11): \\ ; , and line breaks escaped.
function CalDAV.escape(s)
    s = tostring(s or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    s = s:gsub("\\", "\\\\"):gsub(";", "\\;"):gsub(",", "\\,"):gsub("\n", "\\n")
    return s
end

--- One content line folded at 75 bytes (RFC 5545 3.1), never inside a UTF-8 character.
function CalDAV.fold(line)
    if #line <= 75 then return line end
    local out, i, limit = {}, 1, 75
    while i <= #line do
        local j = math.min(i + limit - 1, #line)
        -- (not before a continuation byte: the character would be cut in two)
        while j < #line and j > i do
            local nb = line:byte(j + 1)
            if nb < 0x80 or nb >= 0xC0 then break end
            j = j - 1
        end
        out[#out + 1] = line:sub(i, j)
        i = j + 1
        limit = 74 -- (the next lines start with a space)
    end
    return table.concat(out, "\r\n ")
end

--- A new event's UID (and file name): a random UUID.
function CalDAV.newUid()
    local raw
    local f = io.open("/dev/urandom", "rb")
    if f then raw = f:read(16); f:close() end
    if not raw or #raw < 16 then
        math.randomseed(os.time() + math.floor(os.clock() * 1e6))
        local t = {}
        for i = 1, 16 do t[i] = string.char(math.random(0, 255)) end
        raw = table.concat(t)
    end
    local hex = raw:gsub(".", function(c) return string.format("%02x", c:byte()) end)
    return hex:sub(1, 8) .. "-" .. hex:sub(9, 12) .. "-" .. hex:sub(13, 16) .. "-" .. hex:sub(17, 20) .. "-" .. hex:sub(21, 32)
end

--- The iCalendar file for a new event { uid, title, start, finish, all_day, location, notes }.
--- Timed events in UTC; an all-day event's start and finish are local midnights (dates).
function CalDAV.buildEvent(ev, now)
    local lines = {
        "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//GZreader//Calendar//EN", "CALSCALE:GREGORIAN",
        "BEGIN:VEVENT",
        "UID:" .. ev.uid,
        "DTSTAMP:" .. os.date("!%Y%m%dT%H%M%SZ", now or os.time()),
        "SUMMARY:" .. CalDAV.escape(ev.title),
    }
    if ev.all_day then
        lines[#lines + 1] = "DTSTART;VALUE=DATE:" .. os.date("%Y%m%d", ev.start)
        lines[#lines + 1] = "DTEND;VALUE=DATE:" .. os.date("%Y%m%d", ev.finish or ev.start + 86400)
    else
        lines[#lines + 1] = "DTSTART:" .. os.date("!%Y%m%dT%H%M%SZ", ev.start)
        lines[#lines + 1] = "DTEND:" .. os.date("!%Y%m%dT%H%M%SZ", ev.finish or ev.start + 3600)
    end
    if ev.location and ev.location ~= "" then lines[#lines + 1] = "LOCATION:" .. CalDAV.escape(ev.location) end
    if ev.notes and ev.notes ~= "" then lines[#lines + 1] = "DESCRIPTION:" .. CalDAV.escape(ev.notes) end
    lines[#lines + 1] = "END:VEVENT"
    lines[#lines + 1] = "END:VCALENDAR"
    for i, l in ipairs(lines) do lines[i] = CalDAV.fold(l) end
    return table.concat(lines, "\r\n") .. "\r\n"
end

--- Where a new event goes: <calendar>/<uid>.ics.
function CalDAV.eventUrl(href, uid)
    return (href:sub(-1) == "/" and href or href .. "/") .. uid .. ".ics"
end

--- Add an event to the calendar at `href`. Returns the event (with its uid), or
--- nil, err ("read_only" when the server refuses writing to it, "unauthorized",
--- "unreachable", "redirected_away", "http_<code>").
function CalDAV:createEvent(href, ev)
    ev.uid = ev.uid or CalDAV.newUid()
    local code, _, _, err = self:request("PUT", CalDAV.eventUrl(href, ev.uid), CalDAV.buildEvent(ev), nil,
        { content_type = "text/calendar; charset=utf-8", headers = { ["If-None-Match"] = "*" } })
    if code == 403 then err = "read_only" end
    if not err and code >= 300 then err = code < 400 and "redirected_away" or "http_" .. code end
    if err then
        Log.warn("calendar: couldn't add an event to", origin(href) or "?", tostring(err))
        return nil, err
    end
    Log.info("calendar: event added to", origin(href) or "?", code)
    return ev
end

---------------------------------------------------------------- calendar links (webcal / ICS)

--- A calendar link as typed or pasted: webcal:// becomes https://. nil if it isn't one.
function CalDAV.normalizeFeed(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    s = s:gsub("^[Ww][Ee][Bb][Cc][Aa][Ll][Ss]?://", "https://")
    if not s:match("^https?://") then s = "https://" .. s end
    if not s:match("^https?://[^/%s]+") or s:match("%s") then return nil end
    return s
end

--- How a link shows in the log: its server only (calendar links are secret:
--- Proton's carries the keys to the calendar in it).
function CalDAV.feedLabel(url)
    return ((url or ""):match("^(https?://[^/?#]+)") or "?") .. "/\u{2026} (calendar link)"
end

--- Fetch a calendar link: { events = occurrences between from and to,
--- name = the calendar's own name or nil, count = events in the file } or nil, err.
function CalDAV.fetchFeed(url, from, to)
    local Api = require("gzreader_api")
    local code, body = Api.rawRequest("GET", url, {
        headers = { ["Accept"] = "text/calendar, */*", ["Accept-Encoding"] = "gzip" },
        want_raw = true, timeouts = { 20, 120 }, log_url = CalDAV.feedLabel(url),
    })
    if not code then return nil, "unreachable" end
    if code == 401 or code == 403 then return nil, "unauthorized" end
    if code == 404 or code == 410 then return nil, "gone" end
    if code >= 400 then return nil, "http_" .. code end
    if type(body) ~= "string" or not body:find("BEGIN:VCALENDAR", 1, true) then return nil, "not a calendar" end
    local name = body:match("\nX%-WR%-CALNAME[^:\r\n]*:([^\r\n]*)")
    -- (its colour, as Apple's and others' calendars give it)
    local color = CalDAV.color(body:match("\nX%-APPLE%-CALENDAR%-COLOR[^:\r\n]*:([^\r\n]*)"))
    local evs = CalDAV.parseEvents(body)
    return { events = CalDAV.occurrences(evs, from, to), name = name and unescape(name) or nil, count = #evs, color = color }
end

--- Everything for the Calendar tab: the CalDAV account's chosen calendars
--- (if any) and the calendar links. Events get `cal`, their place in
--- CalDAV calendars followed by links. { events, failed = { names },
--- names = { {index = link, name = its own name} } } or nil, err.
function CalDAV.syncAll(caldav_store, feeds, from, to)
    local all, failed, names, first_err, ok_any = {}, {}, {}, nil, false
    local cals = caldav_store and caldav_store.calendars or {}
    local n = #cals
    local c = CalDAV:new(caldav_store or {})
    if c:isConnected() and n > 0 then
        local res, err = c:sync(cals, from, to)
        if res then
            ok_any = true
            for _i, ev in ipairs(res.events) do all[#all + 1] = ev end
            for _i, f in ipairs(res.failed) do failed[#failed + 1] = f end
        else
            first_err = err
            failed[#failed + 1] = caldav_store.server or "CalDAV"
        end
    end
    for j, feed in ipairs(feeds or {}) do
        if feed.enabled ~= false then
            local res, err = CalDAV.fetchFeed(feed.url, from, to)
            if res then
                ok_any = true
                if res.name or res.color then names[#names + 1] = { index = j, name = res.name, color = res.color } end
                for _i, ev in ipairs(res.events) do ev.cal = n + j; all[#all + 1] = ev end
            else
                Log.warn("calendar: link", j, "failed:", tostring(err))
                failed[#failed + 1] = feed.name or ("link " .. j)
                first_err = first_err or err
            end
        end
    end
    if not ok_any and first_err then return nil, first_err end
    table.sort(all, function(a, b)
        if a.start ~= b.start then return a.start < b.start end
        if (a.all_day and 1 or 0) ~= (b.all_day and 1 or 0) then return a.all_day == true end
        return (a.title or "") < (b.title or "")
    end)
    return { events = all, failed = failed, names = names }
end

--- A calendar's colour as "#rrggbb" (CalDAV's calendar-color and Apple's
--- X-APPLE-CALENDAR-COLOR are "#RRGGBB" or "#RRGGBBAA"), or nil.
function CalDAV.color(v)
    local hex = type(v) == "string" and v:match("^%s*#(%x%x%x%x%x%x)%x?%x?%s*$")
    return hex and ("#" .. hex:lower()) or nil
end

---------------------------------------------------------------- the cache

function CalDAV.cachePath() return require("datastorage"):getSettingsDir() .. "/gzreader-calendar.json" end

function CalDAV.loadCache()
    local f = io.open(CalDAV.cachePath(), "rb")
    if not f then return nil end
    local ok, data = pcall(require("gzreader_json").decode, f:read("*a"))
    f:close()
    return ok and type(data) == "table" and data or nil
end

function CalDAV.saveCache(data)
    local path = CalDAV.cachePath()
    local f = io.open(path .. ".tmp", "wb")
    if not f then return end
    f:write(require("gzreader_json").encode(data))
    f:close()
    os.rename(path .. ".tmp", path)
end

return CalDAV
