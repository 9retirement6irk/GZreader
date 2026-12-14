--[[--
IPP, the Internet Printing Protocol (RFC 8010, RFC 8011): what a network
printer speaks on port 631. Enough of it to ask a printer what it takes,
send it a document and ask how the job went.

A request is an HTTP POST of `application/ipp`: eight bytes (version,
operation, request id), groups of attributes, an end tag, then the
document. The answer has the same shape, with a status in the operation's
place.

No UI here; gzreader_print.lua is what prints. Tested against
tools/gzreader/emulator/demo/mock_printer.py.
]]

local Ipp = {}

Ipp.PORT = 631
Ipp.TIMEOUTS = { 15, 60 }
Ipp.SEND_TIMEOUTS = { 30, 600 } -- (a document: a slow printer takes it page by page)

-- operations
Ipp.PRINT_JOB = 0x0002
Ipp.VALIDATE_JOB = 0x0004
Ipp.GET_JOB_ATTRIBUTES = 0x0009
Ipp.GET_PRINTER_ATTRIBUTES = 0x000B

-- groups
local OPERATION, JOB, END = 0x01, 0x02, 0x03

-- value tags
local TAG = {
    integer = 0x21, boolean = 0x22, enum = 0x23, range = 0x33,
    text = 0x41, name = 0x42, keyword = 0x44, uri = 0x45,
    charset = 0x47, language = 0x48, mime = 0x49,
}
Ipp.TAG = TAG

local function u16(n) return string.char(math.floor(n / 256) % 256, n % 256) end
local function u32(n)
    if n < 0 then n = n + 4294967296 end
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end
local function r16(s, i) local a, b = s:byte(i, i + 1); return a * 256 + b end
local function r32(s, i)
    local a, b, c, d = s:byte(i, i + 3)
    local n = ((a * 256 + b) * 256 + c) * 256 + d
    if n >= 2147483648 then n = n - 4294967296 end
    return n
end

local function value(kind, v)
    if kind == "integer" or kind == "enum" then return u32(v) end
    if kind == "boolean" then return string.char(v and 1 or 0) end
    if kind == "range" then return u32(v[1]) .. u32(v[2]) end
    return tostring(v)
end

--- One attribute: { name, kind (a TAG key), value or a list of values }.
function Ipp.attribute(a)
    local name, kind, v = a[1], a[2], a[3]
    local list = (type(v) == "table" and kind ~= "range") and v or { v }
    if kind == "range" and type(v[1]) == "table" then list = v end
    local out = {}
    for i, one in ipairs(list) do
        local bytes = value(kind, one)
        out[#out + 1] = string.char(TAG[kind]) .. u16(i == 1 and #name or 0) .. (i == 1 and name or "") .. u16(#bytes) .. bytes
    end
    return table.concat(out)
end

--- A request's bytes (the document comes after them). `o`: op, id, uri (the
--- printer's ipp:// address), user, operation = { attributes }, job = { attributes }.
function Ipp.encode(o)
    local out = { string.char(2, 0), u16(o.op), u32(o.id or 1), string.char(OPERATION),
        Ipp.attribute{ "attributes-charset", "charset", "utf-8" },
        Ipp.attribute{ "attributes-natural-language", "language", "en" },
        Ipp.attribute{ "printer-uri", "uri", o.uri } }
    if o.user then out[#out + 1] = Ipp.attribute{ "requesting-user-name", "name", o.user } end
    for _i, a in ipairs(o.operation or {}) do out[#out + 1] = Ipp.attribute(a) end
    if o.job and #o.job > 0 then
        out[#out + 1] = string.char(JOB)
        for _i, a in ipairs(o.job) do out[#out + 1] = Ipp.attribute(a) end
    end
    out[#out + 1] = string.char(END)
    return table.concat(out)
end

local function decodeValue(tag, bytes)
    if tag == TAG.integer or tag == TAG.enum then return #bytes == 4 and r32(bytes, 1) or nil end
    if tag == TAG.boolean then return bytes:byte(1) == 1 end
    if tag == TAG.range then return #bytes == 8 and { r32(bytes, 1), r32(bytes, 5) } or nil end
    if tag == 0x32 then -- resolution: across, down, units (3: per inch, 4: per cm)
        if #bytes ~= 9 then return nil end
        local per_inch = bytes:byte(9) == 4 and 2.54 or 1
        return { math.floor(r32(bytes, 1) * per_inch + 0.5), math.floor(r32(bytes, 5) * per_inch + 0.5) }
    end
    if tag == 0x35 or tag == 0x36 then -- text / name with its language: the words only
        if #bytes < 4 then return "" end
        local lang = r16(bytes, 1)
        local at = 3 + lang
        if at + 1 > #bytes then return "" end
        local n = r16(bytes, at)
        return bytes:sub(at + 2, at + 1 + n)
    end
    if tag >= 0x10 and tag <= 0x1F then return nil end -- (unsupported, unknown, no-value)
    return bytes
end

--- An answer read: { version, status, id, attrs = { name = { values } },
--- groups = { { tag, attrs } } }, or nil, "why" for what isn't IPP. A
--- printer's collections (media-col…) are skipped, not read.
function Ipp.decode(data)
    if type(data) ~= "string" or #data < 9 then return nil, "too short" end
    local res = { version = data:byte(1) * 256 + data:byte(2), status = r16(data, 3), id = r32(data, 5), attrs = {}, groups = {} }
    local i, group, last, depth = 9, nil, nil, 0
    while i <= #data do
        local tag = data:byte(i)
        i = i + 1
        if tag == END then return res end
        if tag < 0x10 then
            group = { tag = tag, attrs = {} }
            res.groups[#res.groups + 1] = group
            last = nil
        else
            if i + 1 > #data then return nil, "cut short" end
            local nlen = r16(data, i)
            local name = data:sub(i + 2, i + 1 + nlen)
            i = i + 2 + nlen
            if i + 1 > #data then return nil, "cut short" end
            local vlen = r16(data, i)
            local bytes = data:sub(i + 2, i + 1 + vlen)
            if #bytes < vlen then return nil, "cut short" end
            i = i + 2 + vlen
            if tag == 0x34 then depth = depth + 1 -- a collection begins
            elseif tag == 0x37 then depth = depth - 1
            elseif depth == 0 and group then
                if nlen > 0 then
                    last = {}
                    group.attrs[name] = last
                    if res.attrs[name] == nil then res.attrs[name] = last end
                end
                local v = decodeValue(tag, bytes)
                if last and v ~= nil then last[#last + 1] = v end
            end
            if tag == 0x34 and depth == 1 and group and nlen > 0 then
                last = nil -- (the collection's members aren't this attribute's values)
            end
        end
    end
    return nil, "no end"
end

--- An attribute's first value, or its list with `all`.
function Ipp.get(res, name, all)
    local v = res and res.attrs and res.attrs[name]
    if not v then return nil end
    if all then return v end
    return v[1]
end

--- A status in words. 0x0000–0x00FF: done (0x0001: with something left out or replaced).
Ipp.STATUS = {
    [0x0400] = "bad_request", [0x0401] = "forbidden", [0x0402] = "not_authenticated", [0x0403] = "not_authorized",
    [0x0404] = "not_possible", [0x0405] = "timeout", [0x0406] = "not_found", [0x0407] = "gone",
    [0x0408] = "too_big", [0x040A] = "format", [0x040B] = "attributes", [0x040C] = "uri_scheme",
    [0x040E] = "compression", [0x0411] = "document_error", [0x0412] = "document_access",
    [0x0500] = "printer_error", [0x0501] = "operation", [0x0502] = "unavailable", [0x0503] = "version",
    [0x0504] = "device_error", [0x0505] = "temporary", [0x0506] = "not_accepting", [0x0507] = "busy",
    [0x0508] = "canceled",
}
function Ipp.ok(status) return type(status) == "number" and status >= 0 and status < 0x0100 end
function Ipp.why(status) return Ipp.STATUS[status] or string.format("ipp_%04x", status or 0) end

--- A job's state (the job-state enum) in a word.
Ipp.JOB_STATE = { [3] = "pending", [4] = "held", [5] = "processing", [6] = "stopped", [7] = "canceled", [8] = "aborted", [9] = "completed" }
function Ipp.jobDone(state) return state == 7 or state == 8 or state == 9 end

-- ------------------------------------------------------------------ addresses

--- What was typed as a printer's address, as { uri (ipp://… for the
--- request), url (http(s)://… to send it to), host, shown (host and path:
--- what a log or a message may say) }, or nil. Takes "192.168.1.20",
--- "printer.local", "host:631/ipp/print", ipp://, ipps://, http://, https://;
--- a bare host means port 631 and /ipp/print (what IPP Everywhere and
--- AirPrint printers answer on).
function Ipp.address(typed)
    local s = tostring(typed or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" or s:find("%s") then return nil end
    local scheme, rest = s:match("^(%a[%w+.-]*)://(.*)$")
    scheme = scheme and scheme:lower() or "ipp"
    rest = rest or s
    if scheme ~= "ipp" and scheme ~= "ipps" and scheme ~= "http" and scheme ~= "https" then return nil end
    rest = rest:gsub("^[^/@]*@", "") -- (never a user or password in an address)
    local hostport, path = rest:match("^([^/]+)(/.*)$")
    hostport = hostport or rest
    path = path or "/ipp/print"
    local host, port
    if hostport:sub(1, 1) == "[" then
        host, port = hostport:match("^(%[[%x:.%%%w]+%])%:?(%d*)$")
    else
        host, port = hostport:match("^([%w%.%-_]+)%:?(%d*)$")
    end
    if not host or host == "" then return nil end
    port = tonumber(port)
    if not port then port = (scheme == "http" and 80) or (scheme == "https" and 443) or Ipp.PORT end
    if port < 1 or port > 65535 then return nil end
    local secure = scheme == "ipps" or scheme == "https"
    return {
        uri = (secure and "ipps" or "ipp") .. "://" .. host .. ":" .. port .. path,
        url = (secure and "https" or "http") .. "://" .. host .. ":" .. port .. path,
        host = host, port = port, path = path, secure = secure,
        shown = host .. (path ~= "/ipp/print" and path or ""),
    }
end

-- ------------------------------------------------------------------ sending

local function fileSize(path)
    local fh = path and io.open(path, "rb")
    if not fh then return nil end
    local n = fh:seek("end")
    fh:close()
    return n
end

--- One request sent: the answer decoded, or nil, "unreachable" / "http_N" /
--- "not_ipp". `document`: a file sent after the request (streamed, never
--- read whole into memory).
function Ipp.send(addr, request, document, timeouts)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")
    local size = 0
    local source = ltn12.source.string(request)
    local fh
    if document then
        size = fileSize(document)
        if not size then return nil, "missing_file" end
        fh = io.open(document, "rb")
        if not fh then return nil, "missing_file" end
        source = ltn12.source.cat(source, ltn12.source.file(fh)) -- (closes the file at its end)
    end
    local chunks = {}
    timeouts = timeouts or (document and Ipp.SEND_TIMEOUTS or Ipp.TIMEOUTS)
    socketutil:set_timeout(timeouts[1], timeouts[2])
    local ok, code = pcall(function()
        return require("socket").skip(1, http.request{
            url = addr.url, method = "POST", source = source, sink = ltn12.sink.table(chunks),
            headers = { ["Content-Type"] = "application/ipp", ["Content-Length"] = tostring(#request + size),
                ["Accept"] = "application/ipp", ["Host"] = addr.host .. ":" .. addr.port, ["Connection"] = "close" },
            redirect = false,
        })
    end)
    socketutil:reset_timeout()
    if not ok or type(code) ~= "number" then
        if fh and io.type(fh) == "file" then pcall(fh.close, fh) end
        return nil, "unreachable"
    end
    if code == 426 then return nil, "needs_tls" end -- (the printer only takes ipps://)
    if code ~= 200 then return nil, "http_" .. code end
    local res = Ipp.decode(table.concat(chunks))
    if not res then return nil, "not_ipp" end
    return res
end

Ipp.next_id = 0
local function id() Ipp.next_id = Ipp.next_id + 1; return Ipp.next_id end

Ipp.WANTED = { "printer-name", "printer-info", "printer-make-and-model", "printer-state", "printer-state-reasons",
    "printer-is-accepting-jobs", "document-format-supported", "media-supported", "media-default", "media-ready",
    "print-color-mode-supported", "color-supported", "sides-supported", "copies-supported",
    "print-scaling-supported", "printer-resolution-supported", "pdf-versions-supported", "ipp-versions-supported",
    "operations-supported", "jpeg-k-octets-supported", "pdf-k-octets-supported", "pwg-raster-document-resolution-supported",
    "urf-supported" }

--- What the printer says of itself:
--- { name, model, state (3 idle, 4 printing, 5 stopped), reasons = { … },
---   accepting, formats = { mime = true }, media = { … }, media_default,
---   color (it prints in colour), sides = { … }, copies_max, scaling = { keyword = true } }
--- or nil, why.
function Ipp.printer(addr)
    local res, err = Ipp.send(addr, Ipp.encode{ op = Ipp.GET_PRINTER_ATTRIBUTES, id = id(), uri = addr.uri,
        operation = { { "requested-attributes", "keyword", Ipp.WANTED } } })
    if not res then return nil, err end
    if not Ipp.ok(res.status) then return nil, Ipp.why(res.status) end
    local function set(name)
        local out = {}
        for _i, v in ipairs(Ipp.get(res, name, true) or {}) do if type(v) == "string" then out[v:lower()] = true end end
        return out
    end
    local reasons = {}
    for _i, v in ipairs(Ipp.get(res, "printer-state-reasons", true) or {}) do
        if type(v) == "string" and v ~= "none" then reasons[#reasons + 1] = v end
    end
    local modes = set("print-color-mode-supported")
    local copies = Ipp.get(res, "copies-supported")
    local accepting = Ipp.get(res, "printer-is-accepting-jobs")
    return {
        name = Ipp.get(res, "printer-info") or Ipp.get(res, "printer-name"),
        model = Ipp.get(res, "printer-make-and-model"),
        state = Ipp.get(res, "printer-state"), reasons = reasons,
        accepting = accepting ~= false,
        formats = set("document-format-supported"),
        media = Ipp.get(res, "media-supported", true) or {}, media_default = Ipp.get(res, "media-default"),
        color = Ipp.get(res, "color-supported") == true or modes.color == true,
        modes = modes, sides = set("sides-supported"),
        copies_max = type(copies) == "table" and copies[2] or 1,
        scaling = set("print-scaling-supported"),
    }
end

--- A document sent to print. `o`: file, format (its MIME type), name (the
--- job's), user, copies, media, color (true / false / nil: the printer's
--- own), sides, scaling; `caps` (Ipp.printer's answer): only what the
--- printer says it knows is asked for. Returns { id, state, reasons, status
--- (the IPP status: 1 when the printer left something out) } or nil, why.
function Ipp.print(addr, o, caps)
    caps = caps or {}
    local job = {}
    if (o.copies or 1) > 1 and (caps.copies_max or 1) > 1 then
        job[#job + 1] = { "copies", "integer", math.min(o.copies, caps.copies_max) }
    end
    if o.media then job[#job + 1] = { "media", "keyword", o.media } end
    if o.color ~= nil and caps.modes then
        local want = o.color and "color" or "monochrome"
        if caps.modes[want] then job[#job + 1] = { "print-color-mode", "keyword", want } end
    end
    if o.sides and caps.sides and caps.sides[o.sides] then job[#job + 1] = { "sides", "keyword", o.sides } end
    if o.scaling and caps.scaling and caps.scaling[o.scaling] then job[#job + 1] = { "print-scaling", "keyword", o.scaling } end
    local res, err = Ipp.send(addr, Ipp.encode{ op = Ipp.PRINT_JOB, id = id(), uri = addr.uri, user = o.user or "GZreader",
        operation = { { "job-name", "name", o.name or "GZreader" }, { "document-format", "mime", o.format } },
        job = job }, o.file)
    if not res then return nil, err end
    if not Ipp.ok(res.status) then return nil, Ipp.why(res.status) end
    return { id = Ipp.get(res, "job-id"), state = Ipp.get(res, "job-state"), status = res.status,
        reasons = Ipp.get(res, "job-state-reasons", true) or {} }
end

--- How a job is doing: { state, reasons, pages (printed so far, when the printer counts) } or nil, why.
function Ipp.job(addr, job_id, user)
    local res, err = Ipp.send(addr, Ipp.encode{ op = Ipp.GET_JOB_ATTRIBUTES, id = id(), uri = addr.uri, user = user or "GZreader",
        operation = { { "job-id", "integer", job_id },
            { "requested-attributes", "keyword", { "job-state", "job-state-reasons", "job-impressions-completed", "job-media-sheets-completed" } } } })
    if not res then return nil, err end
    if not Ipp.ok(res.status) then return nil, Ipp.why(res.status) end
    return { state = Ipp.get(res, "job-state"), reasons = Ipp.get(res, "job-state-reasons", true) or {},
        pages = Ipp.get(res, "job-impressions-completed") or Ipp.get(res, "job-media-sheets-completed") }
end

return Ipp
