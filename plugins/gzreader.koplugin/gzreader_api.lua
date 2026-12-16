--[[--
Minimal Grimmory REST client.

Grimmory issues a short-lived JWT access token (2 h) and a rotating refresh
token (30 days, replaced on every refresh). Only the tokens are stored on the
device; the account password is never written to disk.
]]

local Gzip = require("gzreader_gzip")
local JSON = require("gzreader_json")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local logger = require("logger")
local Log = require("gzreader_log")
local socket = require("socket")
local socketutil = require("socketutil")
local url = require("socket.url")

local Api = {}
Api.__index = Api

-- Only keep plain strings/numbers coming out of decoded JSON (null sentinels
-- from the JSON library are userdata/functions).
local function str(v)
    if type(v) == "string" then return v end
    if type(v) == "number" then return tostring(v) end
    return nil
end
Api.str = str

function Api.normalizeServer(server)
    if type(server) ~= "string" then return nil end
    server = server:gsub("^%s+", ""):gsub("%s+$", "")
    if server == "" then return nil end
    if not server:match("^https?://") then
        server = "https://" .. server
    end
    server = server:gsub("/+$", "")
    -- People often paste the web UI login URL or the KOReader API path.
    server = server:gsub("/login.*$", ""):gsub("/api/koreader$", "")
    local parsed = url.parse(server)
    if not parsed or not parsed.host or parsed.host == "" then return nil end
    return server
end

--- @param store table holding persisted fields (server, username, access_token,
--- access_expires_at, refresh_token); `on_change` is called after it changes.
function Api:new(store, on_change)
    return setmetatable({ store = store, on_change = on_change or function() end }, self)
end

--[[ Keep-alive inside a background process.
Every request was a new TCP and TLS connection (http.request closes it after
the reply): on a Kindle 3 the handshake is most of a request's 0.3–3.5 s.
Between Api.poolBegin() and Api.poolEnd() (a background process's life:
gzreader_async.lua, gzreader_index.lua) a connection whose reply said it can
stay open (HTTP/1.1, no "Connection: close", a length or chunked body) is
kept, and the next request to the same server and port uses it if it has
been idle at most IDLE_MAX seconds. A request on a kept connection that fails
(the server closed it meanwhile) is sent once more on a new one; a POST never
takes a kept connection (it isn't sent twice). Downloads (opts.sink) and the
main process don't use it.
]]
local Pool = { on = false, idle = {}, IDLE_MAX = 4, made = 0, reused = 0, requests = 0, helped = 0 }
Api.pool = Pool

function Api.poolBegin()
    Pool.on, Pool.idle, Pool.made, Pool.reused, Pool.requests, Pool.broken = true, {}, 0, 0, 0, false
    Pool.helped = 0
    -- (off: a file named gz-no-keepalive in the koreader folder)
    if lfs.attributes("gz-no-keepalive", "mode") == "file" then Pool.on = false end
end

function Api.poolEnd()
    for _k, c in pairs(Pool.idle) do pcall(c.sock.close, c.sock) end
    Pool.idle, Pool.on = {}, false
    if Pool.requests > 1 then
        if Pool.helped > 0 then
            -- (through the request helper, which keeps its own connections: none here)
            Log.info("http:", Pool.requests, "requests,", Pool.helped, "through the request helper,", Pool.made, "connection(s) here")
        else
            Log.info("http:", Pool.requests, "requests on", Pool.made, "connection(s)")
        end
    end
end

local Conn = {}
Conn.__index = function(self, k)
    if Conn[k] then return Conn[k] end
    local inner = rawget(self, "inner")
    local v = inner and inner[k]
    if type(v) == "function" then return function(_s, ...) return v(inner, ...) end end
    return v
end

function Conn:settimeout(t, mode)
    self.timeout = { t, mode }
    if self.inner then return self.inner:settimeout(t, mode) end
    return 1
end

function Conn:connect(host, port)
    self.key = self.scheme .. "://" .. tostring(host) .. ":" .. tostring(port)
    local idle = Pool.idle[self.key]
    if idle and self.may_reuse and socket.gettime() - idle.at <= Pool.IDLE_MAX then
        Pool.idle[self.key] = nil
        self.inner, self.reused = idle.sock, true
        Pool.reused = Pool.reused + 1
        if self.timeout then self.inner:settimeout(self.timeout[1], self.timeout[2]) end
        return 1
    end
    if idle and socket.gettime() - idle.at > Pool.IDLE_MAX then
        Pool.idle[self.key] = nil
        pcall(idle.sock.close, idle.sock)
    end
    if self.scheme == "https" then
        self.inner = require("ssl.https").tcp(self.params)()
    else
        self.inner = socket.tcp()
    end
    Pool.made = Pool.made + 1
    if self.timeout then self.inner:settimeout(self.timeout[1], self.timeout[2]) end
    return self.inner:connect(host, port)
end

Api._Conn = Conn -- (tests)

--- (http.lua closes after every reply: rawRequest decides, see keepOrClose)
function Conn:close() return 1 end

local function keepOrClose(conn, code, resp_headers, status)
    if not conn.inner then return end
    local h = type(resp_headers) == "table" and resp_headers or {}
    local connection = tostring(h["connection"] or ""):lower()
    local framed = tonumber(h["content-length"]) ~= nil or (h["transfer-encoding"] and h["transfer-encoding"] ~= "identity")
    if type(code) == "number" and type(status) == "string" and status:match("^HTTP/1%.1 ")
            and not connection:find("close", 1, true) and framed and conn.key then
        local old = Pool.idle[conn.key]
        if old and old.sock ~= conn.inner then pcall(old.sock.close, old.sock) end
        Pool.idle[conn.key] = { sock = conn.inner, at = socket.gettime() }
    else
        pcall(conn.inner.close, conn.inner)
    end
    conn.inner = nil
end

--[[ Redirects. LuaSocket follows a GET's redirect by itself, to any host,
with the same headers: the Grimmory sign-in (Authorization), Plex's token,
Immich's key and the Access key / Cloudflare token went wherever a server
redirected (a sign-in proxy's page, another site). rawRequest follows
redirects itself instead: on the same server (scheme, host and port) as
before; to another one only with the harmless headers (SAFE_ON_REDIRECT), the
Access headers worked out again for the new host (gzreader_access.lua), and
never from https to http. ]]
Api.REDIRECTS = { [301] = true, [302] = true, [303] = true, [307] = true, [308] = true }
Api.MAX_REDIRECTS = 5
Api.HELPER_BODY_MAX = 64 * 1024 -- a bigger body than this isn't sent through the request helper
Api.SAFE_ON_REDIRECT = { ["accept"] = true, ["accept-encoding"] = true, ["accept-language"] = true,
    ["user-agent"] = true, ["range"] = true }

--- scheme://host:port of a URL (lower case, the default port filled in).
function Api.originOf(u)
    local p = url.parse(tostring(u or ""))
    if not p or not p.scheme or not p.host then return nil end
    local scheme = p.scheme:lower()
    return scheme .. "://" .. p.host:lower() .. ":" .. tostring(p.port or (scheme == "https" and 443 or 80))
end

--- The headers that may go to another server after a redirect.
function Api.safeHeaders(h)
    local out = {}
    for k, v in pairs(h or {}) do
        if Api.SAFE_ON_REDIRECT[tostring(k):lower()] then out[k] = v end
    end
    return out
end

--- A sink that holds the start of a body (up to `limit` bytes, 4 KB: a
--- redirect's page is a few hundred bytes, and a download's progress shouldn't
--- wait longer) until the answer is known: a redirect's body is dropped
--- instead of ending up in the file being downloaded.
function Api.deferredSink(real, limit)
    limit = limit or 4096
    local buf, size, through, ended = {}, 0, false, false
    local d = {}
    d.sink = function(chunk, err)
        if through then return real(chunk, err) end
        if chunk == nil then ended = true; return 1 end
        buf[#buf + 1] = chunk
        size = size + #chunk
        if size > limit then
            through = true
            for _i, c in ipairs(buf) do
                local ok, e = real(c)
                if not ok then buf = {}; return nil, e end
            end
            buf = {}
        end
        return 1
    end
    --- (a redirect) drop what was held; false if some of it was passed on already
    function d.discard()
        local clean = not through
        buf, size, ended = {}, 0, false
        return clean
    end
    --- (the real answer) pass on what was held, and the end if it came
    function d.finish()
        if through then return end
        through = true
        for _i, c in ipairs(buf) do real(c) end
        buf = {}
        if ended then real(nil) end
    end
    return d
end

--- opts.log_url: what the log shows instead of the address (a secret link,
--- e.g. a calendar link with its keys in it). opts.want_raw: the body as
--- text (gzip unpacked) instead of decoded JSON. opts.expected: error codes
--- that are an answer, not a problem ({ [403] = true }): logged as info, not
--- as a warning (warnings go into debug reports).
--- opts.timeouts: { block, total } seconds (block: the longest wait for any byte, so a
--- reply that only comes when the server is done needs block as long as that). opts.direct:
--- never through the request helper (gzreader_reqhelper.lua).
local function rawRequest(method, full_url, opts)
    opts = opts or {}
    local shown_url = opts.log_url or full_url
    local headers = { ["Accept"] = "application/json", ["Accept-Encoding"] = "identity" }
    -- (your own servers: the Access key / Cloudflare token, gzreader_access.lua)
    if Api.extra_headers then
        local ok, extra = pcall(Api.extra_headers, full_url)
        for k, v in pairs(ok and type(extra) == "table" and extra or {}) do headers[k] = v end
    end
    for k, v in pairs(opts.headers or {}) do headers[k] = v end
    local body = opts.body or opts.raw_body
    if type(body) == "table" then
        body = JSON.encode(body)
        headers["Content-Type"] = "application/json"
    end
    if body then
        headers["Content-Length"] = tostring(#body)
    end
    local chunks = {}
    local sink = opts.sink or socketutil.table_sink(chunks)
    -- (a GET or HEAD may be redirected: hold the start of a download's body until that's known)
    local follows = method == "GET" or method == "HEAD"
    local deferred = follows and opts.sink and Api.deferredSink(opts.sink) or nil
    if deferred then sink = deferred.sink end
    -- JSON replies: ask for gzip (5-10x smaller to receive and decrypt)
    local gzip = not opts.sink and Gzip.available()
    if gzip then headers["Accept-Encoding"] = "gzip" end
    if opts.timeouts then
        socketutil:set_timeout(opts.timeouts[1], opts.timeouts[2])
    else
        socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    end
    -- (opts.create: a connection of the caller's, e.g. one that checks the certificate (gzreader_tls.lua): used as it is,
    -- never kept, never through the request helper, and no redirect followed)
    local pooled = Pool.on and not Pool.broken and not opts.sink and not opts.create
    local scheme = full_url:match("^(%a+)://")
    scheme = scheme and scheme:lower()
    if pooled and (scheme == "https" or scheme == "http") then
        headers["Connection"] = "keep-alive, TE"
    else
        pooled = false
    end
    -- the request helper (gzreader_reqhelper.lua: opt-in), as an HTTP proxy on 127.0.0.1
    local helper_port, helper_token
    -- (an upload goes straight to the server: through the helper nothing comes
    -- back until the helper has sent all of it on, and the wait for that first
    -- byte ran out while the upload was still going)
    -- (opts.direct: a reply that comes only after a long wait, e.g. an AI's, goes straight to
    -- the server too: the helper's own request would give up after its 10 s)
    if pooled and not opts.direct and not (body and #body > Api.HELPER_BODY_MAX) then
        local okh, Helper = pcall(require, "gzreader_reqhelper")
        if okh then helper_port, helper_token = Helper.endpoint() end
    end
    local function attempt(may_reuse, direct)
        local request = {
            url = full_url,
            method = method,
            headers = headers,
            source = body and ltn12.source.string(body) or nil,
            sink = sink,
            redirect = false, -- (followed below, without the sign-in to other servers)
            create = opts.create,
        }
        if helper_port and not direct then
            local h2 = {}
            for k, v in pairs(headers) do h2[k] = v end
            h2["X-Gz-Helper"], h2["Connection"] = helper_token, nil
            request.headers, request.proxy = h2, "http://127.0.0.1:" .. helper_port
            local ok, c, h, st = pcall(function() return socket.skip(1, http.request(request)) end)
            if ok and c == 502 and type(h) == "table" and h["x-gz-helper-error"] then
                return true, h["x-gz-helper-error"], nil, nil, false, "answered" -- (the server's error, through the helper)
            end
            return ok, c, h, st, false, true
        end
        local conn
        if pooled then
            conn = setmetatable({ scheme = scheme, params = request, may_reuse = may_reuse }, Conn)
            request.create = function() return conn end
        end
        -- LuaSocket/LuaSec raise (rather than return) on some failures, e.g. a TLS
        -- handshake error; treat those like any other network error.
        local ok, c, h, st = pcall(function()
            return socket.skip(1, http.request(request))
        end)
        if conn then keepOrClose(conn, ok and c, ok and h, ok and st) end
        return ok, c, h, st, conn and conn.reused
    end
    logger.dbg("Grimmory:", method, shown_url)
    pcall(function() require("gzreader_net").touch() end)
    local t0 = socket.gettime()
    if pooled then Pool.requests = Pool.requests + 1 end
    local pcall_ok, code, resp_headers, status, reused, via_helper = attempt(method ~= "POST")
    if pooled and via_helper == true and pcall_ok and type(code) == "number" then Pool.helped = Pool.helped + 1 end
    if via_helper == true and (not pcall_ok or type(code) ~= "number") and tostring(code):find("refused", 1, true) then
        -- (the helper isn't there after all: nothing was sent; directly, and not again in this process)
        pcall(function() require("gzreader_reqhelper").dead = true end)
        chunks = {}
        sink = socketutil.table_sink(chunks)
        pcall_ok, code, resp_headers, status, reused = attempt(method ~= "POST", true)
    end
    if reused and (not pcall_ok or type(code) ~= "number") and not opts.sink then
        -- (the server closed the kept connection meanwhile: once more, on a new one)
        Log.info("HTTP", method, shown_url, "kept connection closed by the server: again on a new one")
        chunks = {}
        sink = socketutil.table_sink(chunks)
        pcall_ok, code, resp_headers, status = attempt(false)
    end
    if pooled and not pcall_ok and tostring(code):find("%.lua:%d+:") then
        -- a Lua error, not the network's: keep-alive off for this process, the request as before
        Pool.broken = true
        Log.warn("HTTP keep-alive off:", tostring(code))
        pooled = false
        chunks = {}
        sink = socketutil.table_sink(chunks)
        headers["Connection"] = nil
        pcall_ok, code, resp_headers, status = attempt(false)
    end
    socketutil:reset_timeout()
    pcall(function() require("gzreader_net").touch() end)
    local ms = math.floor((socket.gettime() - t0) * 1000)
    if pcall_ok and follows and not opts.create and Api.REDIRECTS[code] and type(resp_headers) == "table" and resp_headers["location"]
            and (opts._hops or 0) < Api.MAX_REDIRECTS then
        local next_url = url.absolute(full_url, (tostring(resp_headers["location"]):gsub("%s", "")))
        local from, to = Api.originOf(full_url), Api.originOf(next_url)
        local same = from ~= nil and from == to
        local downgrade = from and from:match("^https:") and not (to or ""):match("^https:")
        if to and to:match("^https?:") and not downgrade and (not deferred or deferred.discard()) then
            local o2 = {}
            for k, v in pairs(opts) do o2[k] = v end
            o2._hops = (opts._hops or 0) + 1
            o2.log_url = opts.log_url or next_url:gsub("[?#].*$", "")
            if deferred then o2.sink = opts.sink end
            if not same then o2.headers = Api.safeHeaders(opts.headers) end
            Log.info("HTTP", method, shown_url, code, ms .. "ms", same and "redirected"
                or "redirected to another server (without the sign-in)")
            return rawRequest(method, next_url, o2)
        end
    end
    if deferred then deferred.finish() end
    if not pcall_ok then
        logger.warn("Grimmory: request failed", method, shown_url, code)
        Log.err("HTTP", method, shown_url, "raised:", code, ms .. "ms")
        return nil, nil, nil, code
    end
    local raw = table.concat(chunks)
    local enc = type(resp_headers) == "table" and (resp_headers["content-encoding"] or resp_headers["Content-Encoding"])
    if gzip and not opts.no_inflate and raw ~= "" and type(enc) == "string" and enc:lower():find("gzip", 1, true) then
        local plain, zerr = Gzip.inflate(raw)
        if plain then raw = plain else Log.warn("HTTP", method, shown_url, "gzip:", tostring(zerr)) end
    end
    local data
    if opts.want_raw then
        data = raw
    elseif raw ~= "" and not opts.sink then
        local ok, decoded = pcall(JSON.decode, raw)
        if ok then data = decoded end
    end
    if type(code) == "number" and type(resp_headers) == "table" then
        -- (a Nook or Kindle whose clock ran down: set from the server's)
        pcall(function() require("gzreader_clock").fromServer(resp_headers) end)
    end
    if type(code) ~= "number" then
        logger.warn("Grimmory: network error", method, shown_url, code)
        Log.warn("HTTP", method, shown_url, "network error:", code, ms .. "ms")
        return nil, data, resp_headers, code
    end
    if code >= 400 and opts.expected and opts.expected[code] then
        Log.info("HTTP", method, shown_url, code, ms .. "ms", "(an answer: " .. (raw ~= "" and raw:sub(1, 120) or "?") .. ")")
    elseif code >= 400 then
        Log.warn("HTTP", method, shown_url, code, ms .. "ms", raw ~= "" and raw:sub(1, 300) or "")
    else
        Log.info("HTTP", method, shown_url, code, ms .. "ms")
    end
    return code, data, resp_headers, status
end

function Api:isPaired()
    return self.store.server ~= nil and self.store.refresh_token ~= nil
end

function Api:_saveTokens(data)
    self.store.access_token = str(data.accessToken)
    self.store.refresh_token = str(data.refreshToken) or self.store.refresh_token
    local ttl = tonumber(data.expires) or 7200
    self.store.access_expires_at = os.time() + ttl
    self.on_change()
end

---------------------------------------------------------------- a rotated login, kept safe

-- Grimmory hands out a new refresh token each time one is used, and the old
-- one stops working. A background process that got a new one must not lose
-- it: if GZreader restarts (an update) or is closed before the main process
-- saved it, the Kindle is left with the old one, Grimmory says no, and the
-- Kindle is "not connected" any more (1.22.0 after an update). So the
-- background process writes the new tokens to a file next to the settings
-- straight away; the main process removes it once it has saved them, and
-- picks them up from it at start if it never did.

local function pendingPath()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok then return nil end
    -- (off the USB drive on a Kindle, with the other sign-ins: gzreader_secrets.lua)
    local okS, dir = pcall(function() return require("gzreader_secrets").pendingDir() end)
    return ((okS and dir) or DataStorage:getSettingsDir()) .. "/gzreader_tokens.pending"
end

--- A token's fingerprint (the file never holds the old token itself).
local function fingerprint(token)
    if not token then return "" end
    local ok, sha2 = pcall(require, "ffi/sha2")
    if ok and sha2 and sha2.sha256 then return sha2.sha256(token) end
    return tostring(#token) .. ":" .. token:sub(-6)
end
Api.fingerprint = fingerprint

--- (background process) The tokens changed from `old_refresh`: keep them on disk.
function Api.writePending(store, old_refresh, path)
    path = path or pendingPath()
    if not path or not store.refresh_token or store.refresh_token == old_refresh then return false end
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    f:write(fingerprint(old_refresh), "\n", store.refresh_token, "\n", tostring(store.access_token or ""), "\n",
        tostring(store.access_expires_at or 0), "\n")
    f:close()
    return os.rename(tmp, path) and true or false
end

--- (main process) Saved: the file isn't needed any more.
function Api.dropPending(path)
    path = path or pendingPath()
    if path then os.remove(path) end
end

--- (main process, at start) Tokens a background process got but that were
--- never saved: take them, if they follow the ones saved. True if it did.
function Api.recoverPending(store, path)
    path = path or pendingPath()
    local f = path and io.open(path, "r")
    if not f and path then
        -- (written next to the settings by a GZreader before the sign-ins moved off the drive)
        local okd, DataStorage = pcall(require, "datastorage")
        local legacy = okd and (DataStorage:getSettingsDir() .. "/gzreader_tokens.pending")
        if legacy and legacy ~= path then
            f = io.open(legacy, "r")
            if f then path = legacy end
        end
    end
    if not f then return false end
    local old, refresh, access, expires = f:read("*l"), f:read("*l"), f:read("*l"), f:read("*l")
    f:close()
    os.remove(path)
    if not (old and refresh and refresh ~= "") then return false end
    if store.refresh_token == refresh then return false end -- (saved after all)
    if old ~= fingerprint(store.refresh_token) then return false end -- (not from these: a new login since)
    store.refresh_token = refresh
    store.access_token = access ~= "" and access or nil
    store.access_expires_at = tonumber(expires)
    return true
end

function Api:clearTokens()
    self.store.access_token = nil
    self.store.access_expires_at = nil
    self.store.refresh_token = nil
    self.on_change()
end

--- Log in with a username/password. Returns true or false, error_message.
--- On a scheme-less address we try https first, then plain http (common on LANs).
function Api:login(server, username, password)
    -- no scheme typed and no HTTPS: plain HTTP only on the home network (gzreader_lan.lua)
    local candidates = { server }
    local typed_bare = server:match("^https://") and not self.explicit_https
    if typed_bare and require("gzreader_lan").isPrivate(server) then
        candidates[2] = "http://" .. server:sub(9)
    end
    local last_err
    for _, base in ipairs(candidates) do
        local code, data = rawRequest("POST", base .. "/api/v1/auth/login", {
            body = { username = username, password = password },
            timeouts = { 10, 20 },
        })
        if code == 200 and type(data) == "table" and str(data.accessToken) then
            self.store.server = base
            self.store.username = username
            self:_saveTokens(data)
            return true
        elseif code == 401 or code == 403 or code == 400 then
            return false, "bad_credentials"
        elseif code == 429 then
            return false, "rate_limited"
        elseif code then
            last_err = "http_" .. code
            break -- server answered; don't retry over http
        else
            last_err = "unreachable"
        end
    end
    if last_err == "unreachable" and typed_bare and not candidates[2] then last_err = "no_https" end
    return false, last_err
end

--- How long a refresh of the login is waited for (s: a block, the whole).
Api.REFRESH_TIMEOUTS = { 45, 90 }

--- Make sure we hold a valid access token, refreshing it if needed.
function Api:ensureToken()
    if self.store.access_token and os.time() < (self.store.access_expires_at or 0) - 120 then
        return true
    end
    if not self.store.refresh_token or not self.store.server then
        return false, "not_paired"
    end
    if self.no_refresh then
        -- download subprocess: a rotated refresh token would be lost on exit
        return false, "expired"
    end
    -- (Grimmory replaces the refresh token on every refresh: a reply given up on
    -- leaves this Kindle with one Grimmory has already thrown away, and the next
    -- refresh is refused: signed out. A Kindle 3 just awake, Wi-Fi coming up,
    -- took over 10 s, the old limit, twice in a week. So it waits much longer.)
    local code, data = rawRequest("POST", self.store.server .. "/api/v1/auth/refresh", {
        body = { refreshToken = self.store.refresh_token },
        timeouts = Api.REFRESH_TIMEOUTS,
    })
    if not code then
        Log.warn("Grimmory: the login's refresh got no answer: if Grimmory replaced it meanwhile, this Kindle must connect again")
    end
    if code == 200 and type(data) == "table" and str(data.accessToken) then
        self:_saveTokens(data)
        return true
    elseif code == 400 or code == 401 or code == 403 then
        -- Refresh token expired/revoked: the user must pair again.
        Log.warn("Grimmory refused this Kindle's login (HTTP " .. tostring(code) .. "): it must connect again")
        self:clearTokens()
        return false, "expired"
    end
    return false, code and ("http_" .. code) or "unreachable"
end

--- Authenticated request. path is relative to the server, e.g. "/api/v1/app/books".
function Api:call(method, path, opts)
    opts = opts or {}
    local ok, err = self:ensureToken()
    if not ok then return nil, nil, err end
    for attempt = 1, 2 do
        local o = {}
        for k, v in pairs(opts) do o[k] = v end
        o.headers = { ["Authorization"] = "Bearer " .. self.store.access_token }
        for k, v in pairs(opts.headers or {}) do o.headers[k] = v end
        local code, data, headers = rawRequest(method, self.store.server .. path, o)
        if code == 401 and attempt == 1 then
            -- Token rejected early (server restart, clock skew): force a refresh once.
            self.store.access_token = nil
            ok, err = self:ensureToken()
            if not ok then return nil, nil, err end
        else
            if not code then return nil, nil, "unreachable" end
            return code, data, nil, headers
        end
    end
end

function Api:logout()
    if self.store.server and self.store.refresh_token then
        pcall(rawRequest, "POST", self.store.server .. "/api/v1/auth/logout", {
            body = { refreshToken = self.store.refresh_token },
            headers = self.store.access_token and { ["Authorization"] = "Bearer " .. self.store.access_token } or nil,
            timeouts = { 5, 10 },
        })
    end
    self:clearTokens()
end

local function query(params)
    local parts = {}
    for k, v in pairs(params or {}) do
        if type(v) == "table" then
            for _, item in ipairs(v) do
                parts[#parts + 1] = url.escape(k) .. "=" .. url.escape(tostring(item))
            end
        elseif v ~= nil then
            parts[#parts + 1] = url.escape(k) .. "=" .. url.escape(tostring(v))
        end
    end
    table.sort(parts)
    return #parts > 0 and ("?" .. table.concat(parts, "&")) or ""
end
Api.query = query

-- Formats KOReader can open on a Kindle Keyboard; audiobooks are excluded.
Api.READABLE_TYPES = { "EPUB", "PDF", "FB2", "MOBI", "AZW3", "CBX" }

function Api:listBooks(params)
    local code, data, err = self:call("GET", "/api/v1/app/books" .. query(params))
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

--- GET /api/v1/books/page (the web app's list: full metadata, incl. subtitle).
function Api:listWebBooks(page, size)
    local code, data, err = self:call("GET", "/api/v1/books/page" .. query{ page = page, size = size },
        { timeouts = { 15, 60 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code)), code
end

--- GET /api/v1/app/libraries -> list of { id, name, bookCount, ... }
function Api:listLibraries()
    local code, data, err = self:call("GET", "/api/v1/app/libraries")
    if code == 200 and type(data) == "table" then return data end
    if code and code >= 500 then
        -- Some Grimmory versions fail here (library paths mapped outside a DB
        -- transaction). The web app's endpoint lists the same libraries.
        local c2, d2, e2 = self:call("GET", "/api/v1/libraries")
        if c2 == 200 and type(d2) == "table" then return d2 end
        return nil, e2 or ("http_" .. tostring(c2))
    end
    return nil, err or ("http_" .. tostring(code))
end

--- GET /api/v1/app/shelves and /api/v1/app/shelves/magic -> both lists
--- (magic ones marked magic = true).
function Api:listShelves()
    local code, data, err = self:call("GET", "/api/v1/app/shelves", { timeouts = { 10, 20 } })
    if code ~= 200 or type(data) ~= "table" then return nil, err or ("http_" .. tostring(code)) end
    local out = {}
    for _i, s in ipairs(data) do if type(s) == "table" then out[#out + 1] = s end end
    local c2, magic = self:call("GET", "/api/v1/app/shelves/magic", { timeouts = { 10, 20 } })
    if c2 == 200 and type(magic) == "table" then
        for _i, s in ipairs(magic) do
            if type(s) == "table" then s.magic = true; out[#out + 1] = s end
        end
    end
    return out
end

--- The signed-in user (GET /api/v1/users/me: id, username, name…), or nil, err.
function Api:me()
    local code, data, err = self:call("GET", "/api/v1/users/me", { timeouts = { 8, 15 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

--- Your own regular shelves (GET /api/v1/shelves: yours and other people's
--- public ones, each with its userId; Grimmory only lets you put books on
--- your own). me: your user id (nil: the ones that aren't public).
function Api:listMyShelves(me)
    local code, data, err = self:call("GET", "/api/v1/shelves", { timeouts = { 10, 20 } })
    if code ~= 200 or type(data) ~= "table" then return nil, err or ("http_" .. tostring(code)) end
    local own = require("gzreader_shelves").own
    local out = {}
    for _i, s in ipairs(data) do
        if own(s, me) then
            out[#out + 1] = { id = s.id, name = str(s.name) or ("#" .. tostring(s.id)), bookCount = tonumber(s.bookCount) }
        end
    end
    return out
end

--- Put book `book_id` on shelves `add` and take it off shelves `remove`
--- (lists of shelf ids; POST /api/v1/books/shelves). Returns Grimmory's
--- record of the book afterwards (with its shelves), or nil, err.
function Api:setBookShelves(book_id, add, remove)
    local list = require("gzreader_shelves").list
    local code, data, err = self:call("POST", "/api/v1/books/shelves", {
        body = { bookIds = list{ tonumber(book_id) or book_id }, shelvesToAssign = list(add), shelvesToUnassign = list(remove) },
        timeouts = { 10, 20 } })
    if code == 200 or code == 204 then
        return type(data) == "table" and type(data[1]) == "table" and data[1] or {}
    end
    return nil, err or ("http_" .. tostring(code)), code
end

--- GET /api/v1/app/authors (paged; sort=name|bookCount..., search=...)
function Api:listAuthors(params)
    local code, data, err = self:call("GET", "/api/v1/app/authors" .. query(params))
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

--- The authors that have a photo on the server, by name: { [name] = author id } (the Library's
--- Authors list shows them: Api:downloadThumbnail with kind "author"). Grimmory's app list pages
--- 50 at a time; `pages` at most (nil and why when the first page can't be had).
function Api:authorPhotoIds(pages)
    local out, page, total = {}, 0, 1
    while page < total and page < (pages or 40) do
        local data, err = self:listAuthors{ page = page, size = 50, sort = "name", dir = "asc", hasPhoto = "true" }
        if not data then
            if page == 0 then return nil, err end
            break
        end
        total = tonumber(data.totalPages) or 1
        for _i, a in ipairs(type(data.content) == "table" and data.content or {}) do
            if type(a) == "table" and type(a.name) == "string" and a.id ~= nil and a.hasPhoto ~= false then out[a.name] = a.id end
        end
        page = page + 1
    end
    return out
end

--- GET /api/v1/app/series (paged; sort=name|bookCount|recentlyAdded...)
function Api:listSeries(params)
    local code, data, err = self:call("GET", "/api/v1/app/series" .. query(params))
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

function Api:searchBooks(q, page, size)
    local code, data, err = self:call("GET", "/api/v1/app/books/search" .. query{ q = q, page = page or 0, size = size or 25 })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

function Api:simpleList(endpoint, limit)
    local code, data, err = self:call("GET", "/api/v1/app/books/" .. endpoint .. query{ limit = limit or 20 })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

-- What the web dashboard's Continue Reading counts as in progress.
Api.IN_PROGRESS = { "READING", "RE_READING", "PAUSED" }

--- Books in progress, as Grimmory's web dashboard shows them. The app's
--- /continue-reading only has books marked Reading with a last-read time;
--- the web also shows Paused ones (and those without a time), so the book
--- list filtered by those statuses is asked too and the two are merged,
--- most recently read first. Either one alone does if the other fails.
function Api:continueReading(limit)
    limit = limit or 20
    local list, err = self:simpleList("continue-reading", limit)
    local page = self:listBooks{ page = 0, size = limit, status = Api.IN_PROGRESS,
        sort = "lastReadTime", dir = "desc", fileType = Api.READABLE_TYPES }
    local more = type(page) == "table" and type(page.content) == "table" and page.content or nil
    if not list and not more then return nil, err end
    local out, seen, order = {}, {}, {}
    for _i, src in ipairs{ list or {}, more or {} } do
        for _j, b in ipairs(src) do
            if type(b) == "table" and b.id ~= nil and not seen[b.id] then
                seen[b.id] = true
                out[#out + 1] = b
                order[b] = #out
            end
        end
    end
    local function when(b) return type(b.lastReadTime) == "string" and b.lastReadTime or nil end
    table.sort(out, function(a, b)
        local ta, tb = when(a), when(b)
        if ta and tb and ta ~= tb then return ta > tb end
        if (ta ~= nil) ~= (tb ~= nil) then return ta ~= nil end
        return order[a] < order[b]
    end)
    while #out > limit do out[#out] = nil end
    logger.info("Grimmory: continue reading:", list and #list or "failed", "reading,",
        more and #more or "failed", "in progress ->", #out)
    return out
end

--- Audiobooks in progress, most recently listened to first (Home's recently
--- read from the server: gzreader_serverrecent.lua).
function Api:continueListening(limit)
    local page, err = self:listBooks{ page = 0, size = limit or 10, status = Api.IN_PROGRESS,
        sort = "lastReadTime", dir = "desc", fileType = { "AUDIOBOOK" } }
    if type(page) ~= "table" or type(page.content) ~= "table" then return nil, err end
    return page.content
end

--- Grimmory's cover thumbnail for a book, saved to `path`: 250 x 350 JPEG, or
--- with kind = "audiobook" the square audiobook cover (250 x 250), with kind = "author"
--- an author's photo (`book_id` the author's id). Grimmory
--- has no smaller size; GZreader keeps and shrinks them on the Kindle.
function Api:downloadThumbnail(book_id, path, kind)
    local ok, err = self:ensureToken()
    if not ok then return false, err end
    local part = path .. ".part"
    local fh, ferr = io.open(part, "wb")
    if not fh then return false, ferr end
    -- (kind "author": an author's photo, its small copy; `book_id` is then the author's id)
    local where = kind == "author" and ("/api/v1/media/author/" .. tostring(book_id) .. "/thumbnail")
        or ("/api/v1/media/book/" .. tostring(book_id) .. (kind == "audiobook" and "/audiobook-thumbnail" or "/thumbnail"))
    local code, _, headers = rawRequest("GET", self.store.server .. where, {
        headers = { ["Authorization"] = "Bearer " .. self.store.access_token, ["Accept"] = "image/*" },
        sink = ltn12.sink.file(fh),
        timeouts = { 10, 30 },
    })
    local ctype = type(headers) == "table" and (headers["content-type"] or headers["Content-Type"]) or ""
    if code == 200 and (lfs.attributes(part, "size") or 0) > 0 and tostring(ctype):find("image", 1, true) then
        os.rename(part, path)
        return true
    end
    os.remove(part)
    return false, code and ("http_" .. code) or "unreachable", code
end

--- Several thumbnails in one go (a page of the Grimmory tab), in the
--- background process. items = { { id, path, kind } }. Returns
--- { got = n, none = { id… } } (none: Grimmory has no cover for it).
function Api:downloadThumbnails(items)
    local got, none = 0, {}
    for _i, it in ipairs(items or {}) do
        local ok, err, code = self:downloadThumbnail(it.id, it.path, it.kind)
        if ok then
            got = got + 1
        elseif code == 404 then
            none[#none + 1] = it.id
        elseif err == "unreachable" or err == "expired" or err == "not_paired" then
            break
        end
    end
    return { got = got, none = none }
end

--- Stream a book's primary file straight into `path` (used by the download
--- subprocess, which writes the ".part" file). Returns true or false, err.
function Api:downloadToFile(book_id, path, resume)
    local ok, err = self:ensureToken()
    if not ok then return false, err end
    local have = resume and (lfs.attributes(path, "size") or 0) or 0
    local fh, ferr = io.open(path, have > 0 and "ab" or "wb")
    if not fh then return false, ferr end
    local headers = { ["Authorization"] = "Bearer " .. self.store.access_token, ["Accept"] = "*/*" }
    if have > 0 then headers["Range"] = "bytes=" .. have .. "-" end
    local code, _, resp_headers, status = rawRequest("GET", self.store.server .. "/api/v1/books/" .. tostring(book_id) .. "/download", {
        headers = headers,
        -- (closes the file when the transfer ends; its speed every 15 s in the log: gzreader_xferlog.lua)
        sink = require("gzreader_xferlog").sink(ltn12.sink.file(fh), "book " .. tostring(book_id)),
        timeouts = { 30, -1 },      -- 30 s per block; no overall cap (big books on slow Wi-Fi)
    })
    if code == 206 or (code == 200 and have == 0) or (code == 416 and have > 0) then return true end
    if code == 200 and have > 0 then
        -- the server ignored Range and sent the whole book after the part we had
        local h = resp_headers and tonumber(resp_headers["content-length"])
        local size = lfs.attributes(path, "size") or 0
        if h and size == have + h then
            local inp, out = io.open(path, "rb"), io.open(path .. ".full", "wb")
            if not (inp and out) then
                -- (only one opened: closed, not left open)
                if inp then inp:close() end
                if out then out:close() end
                inp, out = nil, nil
            end
            if inp and out then
                inp:seek("set", have)
                while true do
                    local buf = inp:read(1048576)
                    if not buf then break end
                    out:write(buf)
                end
                inp:close(); out:close()
                os.rename(path .. ".full", path)
                return true
            end
        end
        os.remove(path)
        return false, "server ignored Range"
    end
    return false, code and ("http_" .. code) or tostring(status or "unreachable")
end

--- Full book record (includes this user's progress for its files).
function Api:getBook(book_id)
    local code, data, err = self:call("GET", "/api/v1/books/" .. tostring(book_id),
        { timeouts = { 8, 15 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

--- A book's page (GET /api/v1/app/books/{id}, AppBookDetail): description,
--- categories, goodreadsRating, goodreadsReviewCount, pageCount, publisher,
--- publishedDate, subtitle… Older Grimmory: /api/v1/books/{id}'s metadata.
function Api:getBookDetail(book_id)
    local code, data, err = self:call("GET", "/api/v1/app/books/" .. tostring(book_id), { timeouts = { 8, 15 } })
    if code == 200 and type(data) == "table" then return data end
    if code ~= 404 and code ~= 405 and code ~= 500 then return nil, err or ("http_" .. tostring(code)) end
    local full, err2 = self:getBook(book_id)
    if type(full) ~= "table" then return nil, err2 end
    local m = type(full.metadata) == "table" and full.metadata or {}
    return { id = full.id, title = m.title or full.title, subtitle = m.subtitle, description = m.description,
        categories = m.categories, goodreadsRating = m.goodreadsRating, goodreadsReviewCount = m.goodreadsReviewCount,
        pageCount = m.pageCount, publisher = m.publisher, publishedDate = m.publishedDate,
        seriesName = m.seriesName, seriesNumber = m.seriesNumber }
end

--- The books Grimmory recommends beside a book (GET /api/v1/books/{id}/recommendations: the web
--- app's "Similar books"), as the app's lists give a book, the ones a Kindle can open only.
function Api:recommendations(book_id, limit)
    local code, data, err = self:call("GET", "/api/v1/books/" .. tostring(book_id) .. "/recommendations"
        .. query{ limit = math.max(1, math.min(25, tonumber(limit) or 12)) }, { timeouts = { 8, 20 } })
    if code ~= 200 or type(data) ~= "table" then return nil, err or ("http_" .. tostring(code)) end
    return Api.recommended(data)
end

--- Pure (run_tests.lua): Grimmory's recommended books ([ Book ] or [ { book, similarityScore } ])
--- as list books.
function Api.recommended(data)
    local readable = {}
    for _i, t in ipairs(Api.READABLE_TYPES) do readable[t] = true end
    local out = {}
    for _i, item in ipairs(type(data) == "table" and data or {}) do
        local b = type(item) == "table" and (type(item.book) == "table" and item.book or item) or {}
        local m = type(b.metadata) == "table" and b.metadata or {}
        local pf = type(b.primaryFile) == "table" and b.primaryFile or {}
        local kind = type(pf.bookType) == "string" and pf.bookType:upper() or (type(b.primaryFileType) == "string" and b.primaryFileType:upper()) or nil
        local authors = {}
        for _j, a in ipairs(type(m.authors) == "table" and m.authors or (type(b.authors) == "table" and b.authors) or {}) do
            if type(a) == "string" then authors[#authors + 1] = a end
        end
        if b.id ~= nil and kind and readable[kind] then
            out[#out + 1] = { id = b.id, title = m.title or b.title, authors = authors,
                seriesName = type(m.seriesName) == "string" and m.seriesName or nil, seriesNumber = tonumber(m.seriesNumber),
                primaryFileType = kind, fileSizeKb = tonumber(pf.fileSizeKb) or tonumber(b.fileSizeKb),
                primaryFileName = type(pf.fileName) == "string" and pf.fileName or nil }
        end
    end
    return out
end

--- PUT /api/v1/app/books/{id}/progress with { fileProgress = {...} }.
function Api:putProgress(book_id, body)
    local clean = {}
    for k, v in pairs(body) do if not tostring(k):match("^gz_") then clean[k] = v end end
    local code, _, err = self:call("PUT", "/api/v1/app/books/" .. tostring(book_id) .. "/progress",
        { body = clean, timeouts = { 8, 15 } })
    if code == 200 or code == 204 then return true end
    return false, err or ("http_" .. tostring(code)), code
end

--- Audiobooks: duration, chapters, tracks (folder-based books), codec.
function Api:audiobookInfo(book_id)
    local code, data, err = self:call("GET", "/api/v1/audiobooks/" .. tostring(book_id) .. "/info",
        { timeouts = { 10, 30 } })
    if code == 200 and type(data) == "table" then
        -- the description is in the book's metadata (not in the audio info)
        local ok, full = pcall(self.getBook, self, book_id)
        local m = ok and type(full) == "table" and full.metadata
        if type(m) == "table" and type(m.description) == "string" then data.gz_description = m.description end
        return data
    end
    return nil, err or ("http_" .. tostring(code))
end

--- Download one track of a folder-based audiobook (or, with track=nil, the
--- whole single-file audiobook) to `path`.
--- Download an audiobook file (track = Grimmory track index for folder
--- audiobooks, nil for a single-file one) to `path`, resuming whatever is
--- already there (HTTP Range on the audiobook stream endpoints).
--- Returns true | false, err, retryable.
function Api:downloadAudio(book_id, track, path)
    local ok, err = self:ensureToken()
    if not ok then return false, err, true end
    local have = lfs.attributes(path, "size") or 0
    local fh, ferr = io.open(path, have > 0 and "ab" or "wb")
    if not fh then return false, ferr end
    local base = self.store.server .. "/api/v1/audiobooks/" .. tostring(book_id)
    local full_url = track and (base .. "/track/" .. tostring(track) .. "/stream") or (base .. "/stream")
    local headers = { ["Authorization"] = "Bearer " .. self.store.access_token, ["Accept"] = "*/*" }
    if have > 0 then headers["Range"] = "bytes=" .. have .. "-" end
    local code, _, resp_headers, status = rawRequest("GET", full_url, {
        headers = headers,
        sink = ltn12.sink.file(fh), -- closes fh
        timeouts = { 60, -1 },
    })
    if code == 206 or (code == 200 and have == 0) then return true end
    if code == 416 then return true end -- nothing left to fetch
    if code == 200 and have > 0 then
        -- the server ignored Range and sent the whole file after the part we had
        local h = resp_headers and tonumber(resp_headers["content-length"])
        local size = lfs.attributes(path, "size") or 0
        if h and size == have + h then
            local inp, out = io.open(path, "rb"), io.open(path .. ".full", "wb")
            if not (inp and out) then
                -- (only one opened: closed, not left open)
                if inp then inp:close() end
                if out then out:close() end
                inp, out = nil, nil
            end
            if inp and out then
                inp:seek("set", have)
                while true do
                    local buf = inp:read(1048576)
                    if not buf then break end
                    out:write(buf)
                end
                inp:close(); out:close()
                os.rename(path .. ".full", path)
                return true
            end
        end
        os.remove(path)
        return false, "server ignored Range", true
    end
    if code == 401 then return false, "http_401", true end
    if code and code >= 400 then return false, "http_" .. code, code >= 500 end
    return false, tostring(status or "unreachable"), true -- network error: partial data kept, resume
end

--- Bookmarks (Grimmory's own: EPUB by CFI, PDF by page number).
function Api:listBookmarks(book_id)
    local code, data, err = self:call("GET", "/api/v1/bookmarks/book/" .. tostring(book_id),
        { timeouts = { 8, 15 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code))
end

function Api:createBookmark(body)
    local code, data, err = self:call("POST", "/api/v1/bookmarks", { body = body, timeouts = { 8, 15 } })
    if code and code >= 200 and code < 300 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code)), code
end

function Api:deleteBookmark(id)
    local code, _, err = self:call("DELETE", "/api/v1/bookmarks/" .. tostring(id), { timeouts = { 8, 15 } })
    if code == 204 or code == 200 or code == 404 then return true end
    return false, err or ("http_" .. tostring(code)), code
end

---------------------------------------------------------------- highlights and notes

--- Grimmory's highlights and notes for a book (its web reader's annotations).
function Api:listAnnotations(book_id)
    local code, data, err = self:call("GET", "/api/v1/annotations/book/" .. tostring(book_id),
        { timeouts = { 10, 30 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code)), code
end

--- body: bookId, cfi, text, color, style, note, chapterTitle. 409 = that range already exists.
function Api:createAnnotation(body)
    local code, data, err = self:call("POST", "/api/v1/annotations", { body = body, timeouts = { 8, 15 } })
    if code and code >= 200 and code < 300 then return type(data) == "table" and data or true, nil, code end
    return nil, err or ("http_" .. tostring(code)), code
end

--- body: color, style, note (the range and text can't change).
function Api:updateAnnotation(id, body)
    local code, data, err = self:call("PUT", "/api/v1/annotations/" .. tostring(id), { body = body, timeouts = { 8, 15 } })
    if code and code >= 200 and code < 300 then return type(data) == "table" and data or true, nil, code end
    return nil, err or ("http_" .. tostring(code)), code
end

function Api:deleteAnnotation(id)
    local code, _, err = self:call("DELETE", "/api/v1/annotations/" .. tostring(id), { timeouts = { 8, 15 } })
    if code == 204 or code == 200 or code == 404 then return true, nil, code end
    return false, err or ("http_" .. tostring(code)), code
end

--- Grimmory's notes for a book (its web reader's Notes tab; v2: one per CFI range).
function Api:listBookNotes(book_id)
    local code, data, err = self:call("GET", "/api/v2/book-notes/book/" .. tostring(book_id),
        { timeouts = { 10, 30 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, err or ("http_" .. tostring(code)), code
end

--- body: bookId, cfi, noteContent, selectedText, color (#RRGGBB), chapterTitle. 409 = a note at that CFI exists.
function Api:createBookNote(body)
    local code, data, err = self:call("POST", "/api/v2/book-notes", { body = body, timeouts = { 8, 15 } })
    if code and code >= 200 and code < 300 then return type(data) == "table" and data or true, nil, code end
    return nil, err or ("http_" .. tostring(code)), code
end

--- body: noteContent (color, chapterTitle).
function Api:updateBookNote(id, body)
    local code, data, err = self:call("PUT", "/api/v2/book-notes/" .. tostring(id), { body = body, timeouts = { 8, 15 } })
    if code and code >= 200 and code < 300 then return type(data) == "table" and data or true, nil, code end
    return nil, err or ("http_" .. tostring(code)), code
end

function Api:deleteBookNote(id)
    local code, _, err = self:call("DELETE", "/api/v2/book-notes/" .. tostring(id), { timeouts = { 8, 15 } })
    if code == 204 or code == 200 or code == 404 then return true, nil, code end
    return false, err or ("http_" .. tostring(code)), code
end

--- The user's rating of a book: 1-10 (Grimmory's personal rating), or nil
--- to remove it. PUT /api/v1/books/personal-rating { ids, rating } /
--- POST /api/v1/books/reset-personal-rating [ id ].
function Api:putRating(book_id, rating)
    local id = tonumber(book_id)
    local code, _, err
    if rating then
        code, _, err = self:call("PUT", "/api/v1/books/personal-rating",
            { body = { ids = { id }, rating = math.floor(rating) }, timeouts = { 8, 15 } })
    else
        code, _, err = self:call("POST", "/api/v1/books/reset-personal-rating",
            { body = { id }, timeouts = { 8, 15 } })
    end
    if code and code >= 200 and code < 300 then return true, nil, code end
    return false, err or ("http_" .. tostring(code)), code
end

--- POST /api/v1/reading-sessions (feeds Grimmory's reading statistics).
function Api:postSession(body)
    local clean = {}
    for k, v in pairs(body) do if not tostring(k):match("^gz_") then clean[k] = v end end
    local code, _, err = self:call("POST", "/api/v1/reading-sessions", { body = clean, timeouts = { 8, 15 } })
    if code and code >= 200 and code < 300 then return true end
    return false, err or ("http_" .. tostring(code)), code
end

local function isoKey(t)
    -- "2026-10-29T13:00:00Z", "2026-10-29T13:00:00.123Z", "...+00:00" -> "2026-10-29T13:00:00"
    return type(t) == "string" and t:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d)") or nil
end
Api.isoKey = isoKey

--- Is this reading session already in Grimmory's history? (A POST whose
--- reply was lost may still have been saved.) true / false / nil (unknown).
function Api:hasSession(body)
    local want = isoKey(body.startTime)
    if not want or not body.bookId then return nil end
    for page = 0, 2 do
        local code, data = self:call("GET", "/api/v1/reading-sessions/book/" .. tostring(body.bookId)
            .. "?page=" .. page .. "&size=100", { timeouts = { 8, 15 } })
        if code ~= 200 or type(data) ~= "table" then return nil end
        local items = type(data.content) == "table" and data.content or data
        for _i, r in ipairs(items) do
            if type(r) == "table" and isoKey(r.startTime) == want
                    and tonumber(r.durationSeconds) == tonumber(body.durationSeconds) then
                return true
            end
        end
        if #items < 100 then break end
    end
    return false
end

---------------------------------------------------------------- single sign-on (OIDC)

local function urlencodeForm(t)
    local parts = {}
    for k, v in pairs(t) do
        parts[#parts + 1] = url.escape(k) .. "=" .. url.escape(tostring(v))
    end
    table.sort(parts)
    return table.concat(parts, "&")
end

--- RFC 7636 S256 code challenge for a verifier.
function Api.pkceChallenge(verifier)
    local sha2 = require("ffi/sha2")
    local b64 = sha2.bin_to_base64(sha2.hex_to_bin(sha2.sha256(verifier)))
    return (b64:gsub("%+", "-"):gsub("/", "_"):gsub("=", ""))
end

--- Unauthenticated GET returning decoded JSON.
function Api.fetchJson(full_url)
    local code, data = rawRequest("GET", full_url, { timeouts = { 10, 20 } })
    if code == 200 and type(data) == "table" then return data end
    return nil, code and ("http_" .. code) or "unreachable"
end

--- Grimmory's public settings (SSO on/off, provider details). Tries https
--- then (on the home network) http for a scheme-less address, like login.
--- Returns base, settings.
function Api:publicSettings(server)
    local candidates = { server }
    local typed_bare = server:match("^https://") and not self.explicit_https
    if typed_bare and require("gzreader_lan").isPrivate(server) then
        candidates[2] = "http://" .. server:sub(9)
    end
    local last_err
    for _, base in ipairs(candidates) do
        local data, err = Api.fetchJson(base .. "/api/v1/public-settings")
        if data then return base, data end
        last_err = err
        if err ~= "unreachable" then break end
    end
    if last_err == "unreachable" and typed_bare and not candidates[2] then last_err = "no_https" end
    return nil, last_err
end

--- Authorization endpoint from the provider's discovery document.
function Api.discoverAuthorizationEndpoint(issuer)
    issuer = (issuer or ""):gsub("/+$", "")
    local doc, err = Api.fetchJson(issuer .. "/.well-known/openid-configuration")
    if not doc then return nil, err end
    return str(doc.authorization_endpoint), "no_authorization_endpoint"
end

--- One-time state from Grimmory (it validates and consumes it on exchange).
function Api.oidcState(base)
    local data, err = Api.fetchJson(base .. "/api/v1/auth/oidc/state")
    if data and str(data.state) then return data.state end
    return nil, err or "no_state"
end

--- Exchange the provider's code for Grimmory tokens via the mobile callback.
--- `origin` must be the origin of redirect_uri: Grimmory checks they match.
function Api:oidcExchange(base, params, origin)
    local form = urlencodeForm(params)
    local code, data = rawRequest("POST", base .. "/api/v1/auth/oidc/mobile/callback", {
        headers = {
            ["Content-Type"] = "application/x-www-form-urlencoded",
            ["Content-Length"] = tostring(#form),
            ["Origin"] = origin,
        },
        raw_body = form,
        timeouts = { 15, 30 },
    })
    if code == 200 and type(data) == "table" and str(data.accessToken) then
        self.store.server = base
        self:_saveTokens(data)
        local c2, me = self:call("GET", "/api/v1/users/me")
        if c2 == 200 and type(me) == "table" then
            self.store.username = str(me.username) or str(me.name) or self.store.username
            self.on_change()
        end
        return true
    end
    local msg = type(data) == "table" and (str(data.message) or str(data.error)) or nil
    return false, msg or (code and ("http_" .. code) or "unreachable")
end

--- The plain request helper (logging, gzip, timeouts), for other clients (Memos).
Api.rawRequest = rawRequest

return Api
