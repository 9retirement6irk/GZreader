--[[--
Memos (https://usememos.com) client for the Notes tab: notes, tags, checklist
ticks, attachments. Written against Memos v0.31 (REST under /api/v1). Memos
26.10 moved it to /api (and answers /api/v1 with 410 Gone; later releases
with 404): the address that works is remembered, and the other one is tried
when it stops working (a server updated either way).

Sign-in: a personal access token (Memos → Settings → Access Tokens), sent as
"Authorization: Bearer". It's kept in GZreader's settings like the Grimmory
login token and never written to the log.

AI (Memos 26.11 and later, when its admin turned them on in Memos' Settings
→ AI): search by meaning (GET /api/memos:semanticSearch, Memos 26.12: the
notes closest in meaning first) and tag suggestions (POST
/api/ai:suggestTags). Whether this Memos offers them is in its instance
profile (`ai_features`), asked with each refresh (Memos:aiFeatures).

Offline: the last list of notes is kept on the Kindle (gzreader-notes.json),
and new notes, edits and checklist ticks made without Wi-Fi wait in a queue
(store.memos.queue) until the next time GZreader can reach Memos.
]]

local DataStorage = require("datastorage")
local JSON = require("gzreader_json")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")

local Memos = {
    PAGE_SIZE = 50,
    PREFIXES = { "/api", "/api/v1" },
    MEANING_MAX = 20, -- notes a search by meaning shows (the closest first)
}
Memos.__index = Memos

--- `store` is plugin.store.memos (server, token, user, prefix, queue).
function Memos:new(store)
    return setmetatable({ store = store }, self)
end

function Memos.normalizeServer(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
    if s == "" then return nil end
    if not s:match("^https?://") then s = "https://" .. s end
    -- people paste the web page's address
    s = s:gsub("/explore$", ""):gsub("/auth$", ""):gsub("/setting$", ""):gsub("/api/v1$", ""):gsub("/api$", "")
    if not s:match("^https?://[^/]+") then return nil end
    return s
end

function Memos:isConnected()
    -- (usb: notes brought by a computer, gzreader_usbsync.lua; the computer keeps the token)
    return (self.store.server ~= nil and self.store.token ~= nil) or self.store.usb == true
end

local function query(params)
    local t = {}
    local url = require("socket.url")
    for k, v in pairs(params or {}) do
        if v ~= nil and v ~= "" then t[#t + 1] = k .. "=" .. url.escape(tostring(v)) end
    end
    table.sort(t)
    return #t > 0 and ("?" .. table.concat(t, "&")) or ""
end

--- One request. Returns code, data, err ("unreachable", "unauthorized", "http_<code>").
--- opts.here_only: only at the API address found already (a 404 there means
--- this Memos hasn't got it, not that the API moved).
function Memos:request(method, path, body, params, opts)
    opts = opts or {}
    if not self:isConnected() then return nil, nil, "not_connected" end
    local Api = require("gzreader_api")
    -- the remembered API address first, then the other
    local prefixes = {}
    if self.store.prefix then prefixes[1] = self.store.prefix end
    for _i, p in ipairs(Memos.PREFIXES) do
        if p ~= self.store.prefix and not (opts.here_only and self.store.prefix) then prefixes[#prefixes + 1] = p end
    end
    local code, data
    local gone -- a 404 / 410 answer, kept in case no address works
    for _i, prefix in ipairs(prefixes) do
        code, data = Api.rawRequest(method, self.store.server .. prefix .. path .. query(params), {
            headers = { ["Authorization"] = "Bearer " .. self.store.token },
            body = body,
            timeouts = opts.timeouts or { 10, 30 },
            sink = opts.sink,
        })
        if code ~= 404 and code ~= 410 then
            if code and code < 400 and prefix ~= self.store.prefix then
                if self.store.prefix then require("gzreader_log").info("memos: the API moved to", prefix) end
                self.store.prefix = prefix
            end
            gone = nil
            break
        end
        -- On a known modern server, a missing resource is not an API move.
        if code == 404 and prefix == "/api" and self.store.prefix == prefix then break end
        -- 410: "this API address was removed"; 404: no such address (or a
        -- real "not found": then the other address answers 404 / 410 too)
        if not gone or (gone.code == 410 and code == 404) then gone = { code = code, data = data } end
    end
    if gone then code, data = gone.code, gone.data end
    if not code then return nil, nil, "unreachable" end
    if code == 401 or code == 403 then return code, data, "unauthorized" end
    if code >= 400 then return code, data, "http_" .. code end
    return code, data
end

---------------------------------------------------------------- what this Memos lacks
--[[ A stock Memos has no spaces (before v0.31) and no journaling mode (the
fork's /api/journal/settings): every sync asked for both and got "not found"
twice, two requests (and two warnings in the log) each time. What a server
lacks is kept for LACKS_TTL in a small file (the sync runs in a background
process, which can't change the plugin's settings), and asked again after
that, or when you connect again (Memos:me): a server updated meanwhile. ]]
Memos.LACKS_TTL = 6 * 3600

function Memos.lacksPath()
    return require("gzreader_places").notes("memos-lacks.json", DataStorage:getSettingsDir() .. "/gzreader-memos-lacks.json")
end

local function readLacks()
    local f = io.open(Memos.lacksPath(), "rb")
    if not f then return {} end
    local ok, t = pcall(JSON.decode, f:read("*a"))
    f:close()
    return ok and type(t) == "table" and t or {}
end

local function writeLacks(t)
    if next(t) == nil then os.remove(Memos.lacksPath()); return end
    local f = io.open(Memos.lacksPath(), "wb")
    if f then f:write(JSON.encode(t)); f:close() end
end

--- Whether this server was found without `what` ("spaces", "journal") lately.
function Memos:lacks(what)
    local server = self.store.server
    local at = server and (readLacks()[server] or {})[what]
    local now = os.time()
    return type(at) == "number" and at <= now and now - at < Memos.LACKS_TTL
end

--- Note that this server has `what` (has = true) or hasn't.
function Memos:noteLacks(what, has)
    local server = self.store.server
    if not server then return end
    local t = readLacks()
    local cur = t[server] and t[server][what]
    if has and cur == nil then return end -- (nothing kept: nothing to write)
    t[server] = t[server] or {}
    t[server][what] = not has and os.time() or nil
    if next(t[server]) == nil then t[server] = nil end
    writeLacks(t)
end

--- Forget what any server lacked (connecting again, tests).
function Memos.forgetLacks() os.remove(Memos.lacksPath()) end

---------------------------------------------------------------- single sign-on
-- A Memos with an identity provider set up (Settings → SSO; Memos 26.10+ and
-- the fork, whose API is at /api): the setup page signs in at the provider
-- (gzreader_phone.lua, the same hand-off page as Grimmory's), Memos gives a
-- short session for the code, and with it the Kindle makes an access token of
-- its own, named after itself, and signs the session out. What's kept is that
-- token, as when one is pasted: so a sign-in that ends at the provider doesn't
-- sign the Kindle out. The session's tokens, the code and the PKCE secret are
-- never kept or logged.
Memos.SSO_PREFIX = "/api"

local function said(data, code)
    local m = type(data) == "table" and data.message
    return type(m) == "string" and m ~= "" and m or (code and ("http_" .. code) or "unreachable")
end

--- The identity providers this Memos offers: { { name = "identity-providers/…",
--- title, client_id, auth_url, scopes = "…" } } ({} when it has none, or is an
--- older Memos), or nil, err ("unreachable", "http_<code>").
function Memos.ssoProviders(server)
    local Api = require("gzreader_api")
    local code, data = Api.rawRequest("GET", server .. Memos.SSO_PREFIX .. "/identity-providers", { timeouts = { 10, 20 }, expected = { [404] = true, [410] = true } })
    if type(code) ~= "number" then return nil, "unreachable" end
    if code == 404 or code == 410 then return {} end
    if code >= 300 or type(data) ~= "table" then return nil, "http_" .. code end
    local out = {}
    for _i, p in ipairs(type(data.identityProviders) == "table" and data.identityProviders or {}) do
        local o = type(p) == "table" and type(p.config) == "table" and p.config.oauth2Config
        if type(o) == "table" and type(p.name) == "string" and type(o.clientId) == "string" and o.clientId ~= ""
            and type(o.authUrl) == "string" and o.authUrl:match("^https?://") then
            local scopes = {}
            for _j, sc in ipairs(type(o.scopes) == "table" and o.scopes or {}) do scopes[#scopes + 1] = tostring(sc) end
            out[#out + 1] = { name = p.name, title = type(p.title) == "string" and p.title ~= "" and p.title or nil,
                client_id = o.clientId, auth_url = o.authUrl, scopes = table.concat(scopes, " ") }
        end
    end
    return out
end

--- The provider's sign-in address for one of ssoProviders' entries: a code
--- with PKCE, coming back to `redirect_uri`.
function Memos.ssoAuthUrl(provider, redirect_uri, state, challenge)
    local q = query({ response_type = "code", client_id = provider.client_id, redirect_uri = redirect_uri, state = state,
        scope = provider.scopes ~= "" and provider.scopes or nil, code_challenge = challenge, code_challenge_method = "S256" })
    return provider.auth_url .. (provider.auth_url:find("?", 1, true) and ("&" .. q:sub(2)) or q)
end

-- (the session's cookie from the sign-in's answer, to sign that session out)
local function refreshCookie(headers)
    local sc = type(headers) == "table" and (headers["set-cookie"] or headers["Set-Cookie"])
    local v = type(sc) == "string" and sc:match("memos_refresh=([^;,%s]+)")
    return v and ("memos_refresh=" .. v) or nil
end

--- Finish a sign-in with the provider's code. Returns the access token made
--- for this Kindle (described as `token_name`), or nil, err.
function Memos.ssoFinish(server, provider_name, code, redirect_uri, verifier, token_name)
    local Api = require("gzreader_api")
    local base = server .. Memos.SSO_PREFIX
    local c, data, headers = Api.rawRequest("POST", base .. "/auth/signin", { timeouts = { 15, 30 },
        body = { ssoCredentials = { identityProvider = provider_name, code = code, redirectUri = redirect_uri, codeVerifier = verifier } } })
    if type(c) ~= "number" then return nil, "unreachable" end
    local session = type(data) == "table" and type(data.accessToken) == "string" and data.accessToken ~= "" and data.accessToken
    local user = type(data) == "table" and type(data.user) == "table" and type(data.user.name) == "string" and data.user.name:match("^users/[^/]+$")
    if c >= 300 or not session or not user then return nil, said(data, c) end
    local auth = { ["Authorization"] = "Bearer " .. session }
    local tc, tdata = Api.rawRequest("POST", base .. "/" .. user .. "/personalAccessTokens", {
        headers = auth, body = { description = token_name }, timeouts = { 10, 20 } })
    local token = type(tc) == "number" and tc < 300 and type(tdata) == "table" and type(tdata.token) == "string" and tdata.token ~= "" and tdata.token
    -- (the session was only for making the token: signed out whether that worked or not)
    auth["Cookie"] = refreshCookie(headers)
    Api.rawRequest("POST", base .. "/auth/signout", { headers = auth, body = {}, timeouts = { 10, 20 } })
    if not token then return nil, "no_token:" .. said(tdata, type(tc) == "number" and tc or nil) end
    return token
end

--- The signed-in user ({ name, username, displayName }), or nil, err.
function Memos:me()
    local code, data, err = self:request("GET", "/auth/me")
    if err then return nil, err end
    local user = type(data) == "table" and (data.user or data) or nil
    if type(user) ~= "table" or not (user.name or user.username) then return nil, "http_" .. tostring(code) end
    return { name = user.name, username = user.username, displayName = user.displayName }
end

--- A page of notes: { memos = {…}, next = token } or nil, err.
--- filter: Memos' CEL filter (tags, created_ts, pinned, has_task_list…).
--- order: Memos' order_by (pinned, create_time, update_time; pinned first, newest first by default).
function Memos:list(filter, page_token, page_size, order)
    -- (a search by meaning: a filter Memos.meaning(…) made, asked of Memos' AI search, closest first)
    local meaning
    meaning, filter = Memos.splitMeaning(filter)
    -- (the archived notes: a filter Memos.archived(…) made asks for them, with Memos' `state`)
    local state
    filter, state = Memos.splitState(filter)
    local _, data, err
    if meaning then
        _, data, err = self:request("GET", "/memos:semanticSearch", nil, {
            query = meaning, pageSize = page_size or Memos.MEANING_MAX, pageToken = page_token, filter = filter, state = state,
        }, { here_only = true })
    else
        _, data, err = self:request("GET", "/memos", nil, {
            pageSize = page_size or Memos.PAGE_SIZE, pageToken = page_token, filter = filter,
            orderBy = order or "pinned desc, create_time desc", state = state,
        })
    end
    if err then return nil, err end
    data = type(data) == "table" and data or {}
    local out = {}
    for _i, m in ipairs(data.memos or {}) do
        -- (newer Memos and the fork list comments with the notes, e.g. a flashcard quiz's saved
        -- result: they're shown on their note in Memos, not as notes of their own)
        local n = Memos.slim(m)
        if not n.parent then out[#out + 1] = n end
    end
    return { memos = out, next = data.nextPageToken ~= "" and data.nextPageToken or nil }
end

--- A search by meaning: the words `q` and the rest of the filter (CEL, or
--- nil), as one filter the Notes tab hands to Memos:list / listAll like any
--- other. `Memos.splitMeaning` takes it apart again.
Memos.MEANING_MARK = "meaning="
function Memos.meaning(q, cel)
    q = tostring(q or ""):gsub("[%c]", " ")
    return Memos.MEANING_MARK .. #q .. ":" .. q .. (cel or "")
end

--- The words of a search by meaning (nil: not one) and the rest of the filter.
function Memos.splitMeaning(filter)
    local mark = Memos.MEANING_MARK
    if type(filter) ~= "string" or filter:sub(1, #mark) ~= mark then return nil, filter end
    local n, at = filter:match("^(%d+):()", #mark + 1)
    n, at = tonumber(n), tonumber(at)
    if not n then return nil, filter end
    local q = filter:sub(at, at + n - 1)
    local rest = filter:sub(at + n)
    return q, rest ~= "" and rest or nil
end

--- What this Memos' AI does for its users (its instance profile's
--- ai_features): { semantic_search, tag_suggestions }, both false for a Memos
--- without them (older Memos, or AI not set up there); nil when it couldn't
--- be asked.
function Memos:aiFeatures()
    local code, data, err = self:request("GET", "/instance/profile", nil, nil, { here_only = true })
    if err and code ~= 404 and code ~= 410 then return nil end
    local f = type(data) == "table" and (data.aiFeatures or data.ai_features) or nil
    f = type(f) == "table" and f or {}
    return { semantic_search = (f.semanticSearch or f.semantic_search) == true, tag_suggestions = (f.tagSuggestions or f.tag_suggestions) == true }
end

--- The notes closest in meaning to `q` (Memos 26.12's AI search): a list of
--- notes (Memos.slim), at most `n` (MEANING_MAX), or nil, err.
function Memos:searchMeaning(q, n)
    local page, err = self:list(Memos.meaning(q), nil, n or Memos.MEANING_MAX)
    if not page then return nil, err end
    return page.memos
end

--- Tags Memos' AI suggests for a note's text (Memos 26.11.3+): up to three,
--- without their #, preferring `candidates` (your tags, the most used first;
--- at most 64 sent). A list, or nil, err.
function Memos:suggestTags(content, candidates)
    local list = {}
    for _i, t in ipairs(candidates or {}) do
        if #list >= 64 then break end
        if type(t) == "string" and t ~= "" and #t <= 256 then list[#list + 1] = t end
    end
    local _, data, err = self:request("POST", "/ai:suggestTags", { content = tostring(content or ""):sub(1, 65536), candidateTags = list },
        nil, { here_only = true, timeouts = { 10, 25 } })
    if err then return nil, err end
    local out = {}
    for _i, t in ipairs(type(data) == "table" and type(data.tags) == "table" and data.tags or {}) do
        if type(t) == "string" then
            t = t:gsub("^#", "")
            if t:match("^[%w_%-/]+$") then out[#out + 1] = t end
        end
    end
    return out
end

--- The archived notes are listed by Memos' `state` (ARCHIVED), not by its
--- filter. The Notes tab asks for them with a filter of its own: the CEL
--- (if any) after this mark, which `Memos.splitState` takes off again.
Memos.ARCHIVED_MARK = "state=ARCHIVED;"
function Memos.archived(cel) return Memos.ARCHIVED_MARK .. (cel or "") end

--- A filter as Memos takes it, and the state to list (nil: Memos' own, the notes not archived).
function Memos.splitState(filter)
    local mark = Memos.ARCHIVED_MARK
    if type(filter) == "string" and filter:sub(1, #mark) == mark then
        local rest = filter:sub(#mark + 1)
        return rest ~= "" and rest or nil, "ARCHIVED"
    end
    return filter, nil
end

--- Up to `max` notes, fetched a page at a time (Memos sends at most 1000
--- per page), with your tags and how many notes have each:
--- { memos = {…}, tags = { tag = count } } or nil, err.
function Memos:listAll(filter, max, order)
    max = max or 100
    -- (a search by meaning: the closest few, one page)
    if Memos.splitMeaning(filter) then max = math.min(max, Memos.MEANING_MAX) end
    local out, token = {}, nil
    repeat
        local page, err = self:list(filter, token, math.min(200, max - #out), order)
        if not page then return nil, err end
        for _i, m in ipairs(page.memos) do out[#out + 1] = m end
        token = page.next
    until not token or #out >= max
    local res = { memos = out }
    res.tags = self:tagCounts() -- nil if this Memos doesn't say
    res.tag_colors = self:tagColors() -- nil: no answer (kept as they were)
    res.spaces = self:spaces() -- nil: a Memos without spaces (before v0.31)
    res.journal = self:journalSettings() -- false: a Memos without journaling mode (stock Memos)
    res.ai = self:aiFeatures() -- nil: no answer (kept as they were)
    -- (run in a background process: the API address it found goes back with the notes)
    res.prefix = self.store.prefix
    return res
end

--- { tag = number of notes } for all your tags (Memos' user stats), or nil.
function Memos:tagCounts()
    local name = self.store.user_name
    if not name then
        local user = self:me()
        name = user and user.name
        if not name then return nil end
    end
    local _, data, err = self:request("GET", "/" .. name .. ":getStats")
    -- (tagCount up to Memos 0.x; tagCounts from 26.10)
    local counts = type(data) == "table" and (data.tagCounts or data.tagCount)
    if err or type(counts) ~= "table" then return nil end
    local t = {}
    for tag, n in pairs(counts) do t[tag] = tonumber(n) or 0 end
    return t
end

--- Your tags' colours, as Memos' Settings → Tags gives them (your TAGS
--- setting: a tag name or pattern, anchored, and its label's background):
--- { { pattern = "work", color = "#rrggbb" }, … } in Memos' order of names,
--- or nil when this Memos doesn't say.
function Memos:tagColors()
    if self:lacks("tag_colors") then return nil end
    local name = self.store.user_name
    if not name then
        local user = self:me()
        name = user and user.name
        if not name then return nil end
    end
    local code, data, err = self:request("GET", "/" .. name .. "/settings/TAGS", nil, nil, { here_only = true })
    if code == 404 or code == 405 or code == 501 then self:noteLacks("tag_colors", false); return nil end
    if err or type(data) ~= "table" then return nil end
    local tags = type(data.tagsSetting) == "table" and data.tagsSetting.tags
    local out = {}
    if type(tags) ~= "table" then return out end
    local names = {}
    for k in pairs(tags) do names[#names + 1] = k end
    table.sort(names)
    for _i, k in ipairs(names) do
        local c = type(tags[k]) == "table" and tags[k].backgroundColor
        if type(c) == "table" then
            local function ch(v) return math.max(0, math.min(255, math.floor((tonumber(v) or 0) * 255 + 0.5))) end
            out[#out + 1] = { pattern = k, color = string.format("#%02x%02x%02x", ch(c.red), ch(c.green), ch(c.blue)) }
        end
    end
    return out
end

--- Your spaces (Memos v0.31: the ones you're a member of), in Memos'
--- order: { { name = "spaces/…", title = "…" }, … }, or nil when this Memos
--- has none to offer (older: no /spaces) or didn't answer.
function Memos:spaces()
    if self:lacks("spaces") then return nil end
    local out, token = {}, nil
    repeat
        local code, data, err = self:request("GET", "/spaces", nil, { pageSize = 100, pageToken = token }, { here_only = true })
        if (code == 404 or code == 405) and not token then self:noteLacks("spaces", false) end
        if err or code ~= 200 or type(data) ~= "table" then return nil end
        if not token then self:noteLacks("spaces", true) end
        for _i, sp in ipairs(type(data.spaces) == "table" and data.spaces or {}) do
            if type(sp) == "table" and type(sp.name) == "string" then
                out[#out + 1] = { name = sp.name, title = (type(sp.title) == "string" and sp.title ~= "") and sp.title
                    or sp.name:match("^spaces/(.+)$") or sp.name }
            end
        end
        token = type(data.nextPageToken) == "string" and data.nextPageToken ~= "" and data.nextPageToken or nil
    until not token or #out >= 500
    return out
end

--- Your journal settings from a Memos with journaling mode
--- (github.com/9retirement6irk/memos: /api/journal/settings, beside the
--- API, not under it): which space entries go to, tag prefixes, activities,
--- goals. Only those (gzreader_journal.lua's Journal.settings); false when
--- this Memos hasn't got it (stock Memos answers with its web page, or "not
--- found"); nil when it didn't answer (what was known stays).
function Memos:journalSettings()
    if not (self.store.server and self.store.token) then return nil end
    if self:lacks("journal") then return false end
    local Api = require("gzreader_api")
    local code, data = Api.rawRequest("GET", self.store.server .. "/api/journal/settings", {
        headers = { ["Authorization"] = "Bearer " .. self.store.token },
        timeouts = { 10, 20 },
    })
    if code == 200 and type(data) == "table" then
        self:noteLacks("journal", true)
        return require("gzreader_journal").settings(data)
    end
    if code == 200 or code == 404 or code == 405 then
        self:noteLacks("journal", false)
        return false
    end
    return nil
end

--- A flashcard deck's wrong answers for a multiple-choice quiz, from a Memos
--- with the fork's flashcards (github.com/9retirement6irk/memos:
--- POST /api/flashcards/choices { memo }, beside the API, not under it). The
--- fork reads the cards from the note itself and has its own AI (Settings →
--- AI → Text generation) write three wrong answers for each.
--- → { { question, answer, wrong = { … } } }; or false, why ("lacks": this
--- Memos hasn't got it; "no_ai": it has, without text generation set up;
--- "busy": its 20 quizzes an hour used up; "not_found"); or nil, err.
Memos.CHOICES_WAIT = 150 -- seconds the fork's AI may take to write a deck's wrong answers

--- `questions`: only the deck's cards with these questions (a quiz on some of them; the
--- fork's PR #61; an older fork writes them for the whole deck).
function Memos:flashcardChoices(name, questions)
    if not (self.store.server and self.store.token) then return nil, "not_connected" end
    if self:lacks("flashcards") then return false, "lacks" end
    local Api = require("gzreader_api")
    local code, data, _, neterr = Api.rawRequest("POST", self.store.server .. "/api/flashcards/choices", {
        headers = { ["Authorization"] = "Bearer " .. self.store.token },
        body = (questions and #questions > 0) and { memo = name, questions = questions } or { memo = name },
        -- (nothing comes back until the fork's AI has written them all: 59 cards took more
        -- than 10 s on the owner's Memos, so the wait for the first byte is as long as the whole)
        timeouts = { Memos.CHOICES_WAIT, Memos.CHOICES_WAIT + 10 },
        direct = true,
        expected = { [404] = true, [405] = true, [412] = true, [429] = true },
    })
    if code == 200 and type(data) == "table" and type(data.cards) == "table" then
        self:noteLacks("flashcards", true)
        local out = {}
        for _i, c in ipairs(data.cards) do
            if type(c) == "table" and type(c.question) == "string" and type(c.answer) == "string" then
                local wrong = {}
                for _j, w in ipairs(type(c.wrong) == "table" and c.wrong or {}) do
                    if type(w) == "string" and w:match("%S") then wrong[#wrong + 1] = w end
                end
                out[#out + 1] = { question = c.question, answer = c.answer, wrong = wrong }
            end
        end
        return out
    end
    -- (stock Memos: its web page, or "not found" / "method not allowed" for a route it hasn't got;
    -- the fork's "memo not found" is a note it can't find or you can't read)
    if code == 404 and type(data) == "table" and data.message == "memo not found" then return false, "not_found" end
    if code == 200 or code == 404 or code == 405 then
        self:noteLacks("flashcards", false)
        return false, "lacks"
    end
    if code == 412 then return false, "no_ai" end
    if code == 429 then return false, "busy" end
    if code == 401 or code == 403 then return nil, "unauthorized" end
    if not code then return nil, tostring(neterr or ""):find("timeout", 1, true) and "timeout" or "unreachable" end
    return nil, "http_" .. tostring(code)
end

--- A private comment `content` on note `parent` ("memos/…"): a memo with that parent in
--- Memos 26.10+ and the fork (POST /api/memos { parent }), the comments address before
--- (POST /api/v1/memos/…/comments). → the comment, or nil, err.
function Memos:createComment(parent, content)
    local body = { content = content, visibility = "PRIVATE" }
    local tries = { { "/memos", { content = content, visibility = "PRIVATE", parent = parent } }, { "/" .. parent .. "/comments", body } }
    if self.store.prefix ~= "/api" then tries[1], tries[2] = tries[2], tries[1] end
    local err
    for _i, t in ipairs(tries) do
        local _, data, e = self:request("POST", t[1], t[2], nil, { here_only = true })
        if not e and type(data) == "table" and (data.name or data.memo) then return Memos.slim(data.memo or data) end
        err = e or "no_answer"
        -- (only "this Memos hasn't got that address or field" is worth the other way)
        if err ~= "http_404" and err ~= "http_400" and err ~= "http_405" and err ~= "http_501" then break end
    end
    return nil, err
end

--- The #flashcards note whose cards include every one of `questions` (a deck GZreader made
--- from a book, perhaps edited in Memos since): its name, or nil, "no_deck" / err.
--- The newest such note when there are several.
function Memos:findDeck(questions)
    local Deck = require("gzreader_flashdeck")
    local token, seen = nil, 0
    repeat
        local page, err = self:list('tag in ["flashcards"]', token, 100, "create_time desc")
        if not page then return nil, err end
        for _i, m in ipairs(page.memos) do
            local have = {}
            local function norm(q) return (tostring(q):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
            for _j, c in ipairs(Deck.split(m.content).cards) do have[norm(c.q)] = true end
            local all = #questions > 0
            for _j, q in ipairs(questions) do if not have[norm(q)] then all = false break end end
            if all and m.name then return m.name end
        end
        seen = seen + #page.memos
        token = page.next
    until not token or seen >= 1000
    return nil, "no_deck"
end

--- Your comments on note `parent`, newest first ({ content, created }), or nil, err.
function Memos:comments(parent)
    local tries = { { "/memos", { filter = "parent == \"" .. parent .. "\"", pageSize = 100 } }, { "/" .. parent .. "/comments", { pageSize = 100 } } }
    if self.store.prefix ~= "/api" then tries[1], tries[2] = tries[2], tries[1] end
    local err
    for _i, t in ipairs(tries) do
        local _, data, e = self:request("GET", t[1], nil, t[2], { here_only = true })
        if not e and type(data) == "table" then
            local list = data.memos or data.comments or {}
            local me = self.store.user_name
            local out = {}
            for _j, m in ipairs(list) do
                -- (only yours, and only real comments of this note: a Memos that ignored the filter lists every note)
                local mine = not me or not m.creator or m.creator == me
                local here = t[1] ~= "/memos" or m.parent == parent
                if type(m) == "table" and mine and here then out[#out + 1] = { content = m.content or "", created = m.createTime } end
            end
            table.sort(out, function(a, b) return tostring(a.created or "") > tostring(b.created or "") end)
            return out
        end
        err = e
        if err ~= "http_404" and err ~= "http_400" and err ~= "http_405" and err ~= "http_501" then break end
    end
    return nil, err
end

--- Only what the Notes tab uses (the cache stays small).
function Memos.slim(m)
    local atts = {}
    for _i, a in ipairs(type(m.attachments) == "table" and m.attachments or {}) do
        atts[#atts + 1] = { name = a.name, filename = a.filename, type = a.type, size = tonumber(a.size),
            link = a.externalLink ~= "" and a.externalLink or nil }
    end
    local loc = type(m.location) == "table" and m.location or nil
    return {
        name = m.name, content = m.content or "", pinned = m.pinned == true, visibility = m.visibility,
        tags = type(m.tags) == "table" and m.tags or {}, created = m.createTime, updated = m.updateTime,
        place = loc and (loc.placeholder ~= "" and loc.placeholder or nil) or nil, attachments = atts,
        space = (type(m.space) == "string" and m.space ~= "") and m.space or nil,
        archived = m.state == "ARCHIVED" or nil,
        -- (a comment on another note: newer Memos lists comments among the notes)
        parent = (type(m.parent) == "string" and m.parent ~= "") and m.parent or nil,
        creator = type(m.creator) == "string" and m.creator or nil,
    }
end

--- New note (private unless said otherwise), in `space` ("spaces/…") when
--- given, at `location` ({ placeholder, latitude, longitude }: a journal
--- entry's place) when given. Returns the note or nil, err.
function Memos:create(content, visibility, space, attachments, location)
    local body = { content = content, visibility = visibility or "PRIVATE" }
    if type(location) == "table" and type(location.latitude) == "number" and type(location.longitude) == "number" then
        body.location = { placeholder = tostring(location.placeholder or ""), latitude = location.latitude, longitude = location.longitude }
    end
    -- (only when there is one: Memos before v0.31 refuses a field it doesn't know)
    if space and space ~= "" then body.space = space end
    -- attachments sent already (photos put in the text): the note is made with them
    if type(attachments) == "table" and #attachments > 0 then
        local list = {}
        for i, n in ipairs(attachments) do list[i] = { name = n } end
        body.attachments = JSON.list(list)
    end
    local _, data, err = self:request("POST", "/memos", body)
    if err then return nil, err end
    return Memos.slim(data or {})
end

--- The update mask and body for a note's change: its text, who can see it
--- (when given), its space (when given: "spaces/…", or "" for none). A
--- move sends the visibility too: Memos refuses to move a note only its
--- space's members can read without it.
function Memos.updateBody(name, content, visibility, space)
    local body, mask = { name = name, content = content }, { "content" }
    if visibility then body.visibility = visibility; mask[#mask + 1] = "visibility" end
    if space then
        mask[#mask + 1] = "space"
        if space ~= "" then body.space = space end
    end
    return body, table.concat(mask, ",")
end

--- Change a note's text (and who can see it, and its space, when given).
--- Returns the note or nil, err.
function Memos:update(name, content, visibility, space)
    local body, mask = Memos.updateBody(name, content, visibility, space)
    local _, data, err = self:request("PATCH", "/" .. name, body, { updateMask = mask })
    if err then return nil, err end
    return Memos.slim(data or {})
end

function Memos:setPinned(name, pinned)
    local _, data, err = self:request("PATCH", "/" .. name, { name = name, pinned = pinned == true },
        { updateMask = "pinned" })
    if err then return nil, err end
    return Memos.slim(data or {})
end

--- Archive a note (`archived`), or bring it back (Memos' state ARCHIVED / NORMAL).
function Memos:setArchived(name, archived)
    local _, data, err = self:request("PATCH", "/" .. name, { name = name, state = archived and "ARCHIVED" or "NORMAL" },
        { updateMask = "state" })
    if err then return nil, err end
    return Memos.slim(data or {})
end

--- Delete a note for good (its attachments go with it in Memos). true, or nil, err;
--- a note that's gone already counts as deleted.
function Memos:deleteMemo(name)
    local _, _, err = self:request("DELETE", "/" .. name)
    if err and err ~= "http_404" then return nil, err end
    return true
end

--- An attachment's file: /file/attachments/<uid>/<filename> (outside /api).
function Memos:download(att, dest)
    if att.link then return nil, "external" end
    local uid = tostring(att.name or ""):match("attachments/(.+)$")
    if not uid then return nil, "no id" end
    local part = dest .. ".part"
    local fh = io.open(part, "wb")
    if not fh then return nil, "can't write" end
    local Api = require("gzreader_api")
    local url = require("socket.url")
    local code = Api.rawRequest("GET", self.store.server .. "/file/attachments/" .. uid .. "/" .. url.escape(att.filename or "file"), {
        headers = { ["Authorization"] = "Bearer " .. self.store.token },
        sink = ltn12.sink.file(fh), timeouts = { 10, 120 },
    })
    if code == 200 and (lfs.attributes(part, "size") or 0) > 0 then
        os.rename(part, dest)
        return true
    end
    os.remove(part)
    return nil, code and ("http_" .. code) or "unreachable"
end

--[[ How long an upload may wait: 60 s without a byte moving, 5 minutes in
all. It was 15 s: a drawing of a megabyte or two took longer than that to
reach Memos and be answered, the Kindle gave up, Memos kept the file, and
every retry added the same drawing to the note again (four copies on the
owner's Scribe, and everything queued after it waited behind it). ]]
Memos.UPLOAD_TIMEOUTS = { 60, 300 }

--- Upload the file at `path` as an attachment named `filename` (`mime`:
--- image/png by default), on note `memo_name` ("memos/…") when given: Memos
--- links it to that note. Returns the attachment ({ name, filename, type })
--- or nil, err ("missing_file" when the file is gone).
function Memos:uploadAttachment(path, filename, memo_name, mime)
    local f = path and io.open(path, "rb")
    if not f then return nil, "missing_file" end
    local data = f:read("*a")
    f:close()
    local body = { filename = filename, type = mime or "image/png",
        content = require("ffi/sha2").bin_to_base64(data), memo = memo_name }
    local _, att, err = self:request("POST", "/attachments", body, nil, { timeouts = Memos.UPLOAD_TIMEOUTS })
    if err then return nil, err end
    if type(att) ~= "table" or not att.name then return nil, "http_200" end
    return { name = att.name, filename = att.filename, type = att.type }
end

Memos.TRANSCRIBE_MAX = 25 * 1024 * 1024 -- (the fork's limit for a recording)

--- Asks Memos to transcribe the recording at `path` (the fork's AI service:
--- POST /api/ai:transcribe, the transcription provider its administrator set
--- up). Returns the text it heard ("" when none); or nil, err: "missing_file",
--- "too_big", "not_configured" (no provider set up), "no_such" (a Memos
--- without the service), "busy" (its limit for a user), "unauthorized",
--- "unreachable" or "http_<code>".
Memos.TRANSCRIBE_TIMEOUTS = { 60, 300 } -- (a long recording takes the service a while)

function Memos:transcribe(path, filename, mime)
    if not self:isConnected() then return nil, "not_connected" end
    local f = path and io.open(path, "rb")
    if not f then return nil, "missing_file" end
    local data = f:read("*a")
    f:close()
    if #data > Memos.TRANSCRIBE_MAX then return nil, "too_big" end
    local body = { audio = { content = require("gzreader_b64").encode(data), filename = filename or "voice-note.wav", contentType = mime or "audio/wav" } }
    data = nil -- luacheck: ignore
    -- (the AI service is at /api/ai:…, whichever address the notes' own API answers at: asked there directly)
    local code, answer = require("gzreader_api").rawRequest("POST", self.store.server .. "/api/ai:transcribe", {
        headers = { ["Authorization"] = "Bearer " .. self.store.token },
        body = body,
        timeouts = Memos.TRANSCRIBE_TIMEOUTS,
    })
    if not code then return nil, "unreachable" end
    if code == 200 then return type(answer) == "table" and type(answer.text) == "string" and answer.text or "" end
    local message = type(answer) == "table" and type(answer.message) == "string" and answer.message:lower() or ""
    if code == 401 or code == 403 then return nil, "unauthorized" end
    if code == 404 or code == 405 or code == 501 then return nil, "no_such" end
    if code == 429 then return nil, "busy" end
    if message:find("not configured", 1, true) then return nil, "not_configured" end
    if message:find("too large", 1, true) or code == 413 then return nil, "too_big" end
    return nil, "http_" .. code
end

Memos.UPLOAD_CHUNK = 1024 * 1024 -- bytes a call (Memos takes up to 2 MiB)

--- Replace attachment `att_name`'s file with the file at `path` (an edited
--- drawing), keeping its name and note: Memos' resumable upload with
--- `replace_attachment` (its version after 26.11.0, as its web app does it).
--- Memos without it (v0.31) or that won't let us replace it (someone else's
--- drawing): the new file is added to note `memo_name` instead, and with an
--- old Memos the old one is deleted. Returns the attachment, or nil, err.
function Memos:replaceAttachment(att_name, path, filename, memo_name, mime)
    local f = path and io.open(path, "rb")
    if not f then return nil, "missing_file" end
    local data = f:read("*a")
    f:close()
    local b64 = require("ffi/sha2").bin_to_base64
    local id, offset, att = nil, 0
    repeat
        local part = data:sub(offset + 1, offset + Memos.UPLOAD_CHUNK)
        local last = offset + #part >= #data
        local body = { write_offset = offset, data = b64(part), finish_write = last }
        if id then body.upload_id = id
        else
            body.spec = { attachment = { filename = filename, type = mime or "image/png" }, total_size = #data,
                replace_attachment = att_name }
        end
        local code, res, err = self:request("POST", "/attachments:upload", body, nil, { timeouts = Memos.UPLOAD_TIMEOUTS })
        if err then
            if id == nil and (code == 404 or code == 400 or code == 405 or code == 501) then
                -- (no replacing in this Memos: add the new one, then drop the old)
                local added, aerr = self:uploadAttachment(path, filename, memo_name, mime)
                if not added then return nil, aerr end
                self:deleteAttachment(att_name)
                return added
            elseif id == nil and code == 403 then
                -- (not ours to replace: the edit goes beside it, as in Memos' web app)
                return self:uploadAttachment(path, filename, memo_name, mime)
            end
            return nil, err
        end
        if type(res) ~= "table" then return nil, "http_200" end
        id = res.uploadId or res.upload_id or id
        offset = offset + #part
        att = res.attachment
    until last
    if type(att) ~= "table" or not att.name then return nil, "http_200" end
    return { name = att.name, filename = att.filename, type = att.type }
end

--- Delete attachment `att_name` ("attachments/…"). true, or nil, err.
function Memos:deleteAttachment(att_name)
    local _, _, err = self:request("DELETE", "/" .. att_name)
    if err and err ~= "http_404" then return nil, err end
    return true
end

-- The board uses temporary names until the upload is visible. Resolve
-- against this note only, by the original drawing filename. Never guess
-- between duplicates or send a device-local name to Memos.
function Memos:remoteDrawing(q)
    if not tostring(q.attachment):match("^attachments/local%-") then return q.attachment end
    local filename = q.original or (q.drawing and q.drawing.filename)
    if not q.name or not Memos.isDrawingFile(filename) then return nil, "pending_attachment" end
    local memo, err = self:get(q.name)
    if not memo then return nil, err end
    local found
    for _i, a in ipairs(memo.attachments or {}) do
        if a.filename == filename and a.name and not a.name:match("^attachments/local%-") then
            if found then return nil, "pending_attachment" end
            found = a.name
        end
    end
    if found then return found end
    return nil, "pending_attachment"
end

--- A queue item's drawings ({ path, filename } each): `q.drawings`, or the
--- one `q.drawing` (queues from before several drawings).
function Memos.queuedDrawings(q)
    if type(q.drawings) == "table" then return q.drawings end
    if type(q.drawing) == "table" then return { q.drawing } end
    return {}
end

--- Uploads `q`'s drawings onto note `name`, in order. Returns true, or nil,
--- err and how many went before it stopped. (A drawing whose file is gone
--- is skipped: nothing left to send.) A drawing the note has already (an
--- earlier try's upload that Memos kept though its answer never came) isn't
--- sent again, and extra copies of it are taken off the note. `fresh`: the
--- note was made just now, so it has nothing yet.
function Memos:uploadDrawings(q, name, fresh, uploaded)
    local list = Memos.queuedDrawings(q)
    -- what the note has already: an upload whose answer never came back is there
    local have = {}
    for _i, d in ipairs(list) do
        if not fresh and Memos.isDrawingFile(d.filename) then
            local memo, gerr = self:get(name)
            if not memo and (gerr == "unreachable" or gerr == "unauthorized") then return nil, gerr, 0 end
            have = memo and type(memo.attachments) == "table" and memo.attachments or {}
            break
        end
    end
    for i, d in ipairs(list) do
        local there = Memos.isDrawingFile(d.filename) and Memos.sameFile(have, d.filename, lfs.attributes(d.path or "", "size")) or {}
        local remote = there[1]
        if there[1] then
            -- (sent before: kept, and the copies the retries added taken off the note)
            require("gzreader_log").info("notes: a drawing was in Memos already,", #there - 1, "extra copies removed")
            for k = 2, #there do self:deleteAttachment(there[k].name) end
        else
            local att, err = self:uploadAttachment(d.path, d.filename, name, d.type) -- (a photo: its own type)
            if not att and err ~= "missing_file" then return nil, err, i - 1 end
            remote = att
        end
        if uploaded and remote and remote.name and d.filename then
            uploaded[q.id] = uploaded[q.id] or {}
            uploaded[q.id][d.filename] = { memo = name, attachment = remote.name }
        end
    end
    return true
end

--- Whether `filename` is one of GZreader's drawings (named by the second it
--- was made, so no two share a name).
function Memos.isDrawingFile(filename)
    return type(filename) == "string" and filename:match("%.canvas%.png$") ~= nil
end

--- Those of `atts` (a note's attachments) that are the file `filename` of
--- `size` bytes (any size when Memos or the file doesn't say), oldest
--- first: Memos lists the newest first.
function Memos.sameFile(atts, filename, size)
    local out = {}
    for i = #(atts or {}), 1, -1 do
        local a = atts[i]
        local asize = tonumber(a.size)
        if a.filename == filename and (not size or not asize or asize == size) then out[#out + 1] = a end
    end
    return out
end

--- Note `atts` (its attachments, as Memos lists them) in the order of
--- `filenames` (its drawings' pages): those first, in that order, then the
--- rest as they were. Names, or nil when they're in that order already.
function Memos.drawingOrder(atts, filenames)
    local used, out = {}, {}
    for _i, f in ipairs(filenames or {}) do
        for k, a in ipairs(atts or {}) do
            if not used[k] and a.filename == f then used[k] = true; out[#out + 1] = a.name; break end
        end
    end
    for k, a in ipairs(atts or {}) do if not used[k] then out[#out + 1] = a.name end end
    local same = #out == #(atts or {})
    for k, a in ipairs(atts or {}) do if out[k] ~= a.name then same = false end end
    if same then return nil end
    return out
end

--- One note, as Memos has it now.
function Memos:get(name)
    local _, memo, err = self:request("GET", "/" .. name)
    if err then return nil, err end
    if type(memo) ~= "table" or not memo.name then return nil, "http_200" end
    return memo
end

--- Puts note `name`'s drawings in the order of their pages (`filenames`):
--- Memos lists a note's attachments newest first, so pages uploaded one after
--- the other (or one replaced) come out of order. SetMemoAttachments sets the
--- order (Memos v0.31 and newer; an older Memos without it: left as it is).
function Memos:orderDrawings(name, filenames)
    if type(filenames) ~= "table" or #filenames < 1 then return true end
    local memo, err = self:get(name)
    if not memo then return nil, err end
    local order = Memos.drawingOrder(memo.attachments, filenames)
    if not order then return true end
    local list = {}
    for i, n in ipairs(order) do list[i] = { name = n } end
    local _, _, perr = self:request("PATCH", "/" .. name .. "/attachments", { name = name, attachments = list })
    if perr == "http_404" or perr == "http_405" or perr == "http_501" then return true end
    if perr then return nil, perr end
    return true
end

--- Puts the writing on note `name`'s PDF `pdf` (an attachment name) right
--- after it, in page order (`files`: the drawings' file names), as the Memos
--- fork keeps a PDF's writing (gzreader_pdfmarkup.order). An older Memos
--- without SetMemoAttachments: left as it is.
function Memos:placeWriting(name, pdf, files)
    if type(files) ~= "table" or #files < 1 then return true end
    local memo, err = self:get(name)
    if not memo then return nil, err end
    local order = require("gzreader_pdfmarkup").order(memo.attachments, pdf, files)
    if not order then return true end
    local list = {}
    for i, n in ipairs(order) do list[i] = { name = n } end
    local _, _, perr = self:request("PATCH", "/" .. name .. "/attachments", { name = name, attachments = list })
    if perr == "http_404" or perr == "http_405" or perr == "http_501" then return true end
    if perr then return nil, perr end
    return true
end

--- A new note with drawings: the note first, then the drawings uploaded
--- onto it. Returns the note, or nil, err and (the note made but not every
--- upload) the note's name and how many drawings went.
function Memos:createWithDrawing(q, uploaded)
    local memo, err = self:create(q.content or "", q.visibility, q.space, q.attachments, q.location)
    if not memo then return nil, err end
    local ok, aerr, sent = self:uploadDrawings(q, memo.name, true, uploaded)
    if not ok then return nil, aerr, memo.name, sent end
    return memo
end

-- Use the upload receipt even if the edit arrived while the worker was
-- running. A partial retry can renumber pages, so match by filename.
function Memos.resolveUpload(q, uploaded)
    local parent = tostring(q.attachment):match("^attachments/local%-(q%d+)")
    local file = q.original or (q.drawing and q.drawing.filename)
    local receipt = parent and uploaded and uploaded[parent] and uploaded[parent][file]
    if receipt and (not q.name or q.name == receipt.memo) then
        q.name, q.attachment = receipt.memo, receipt.attachment
    end
end

--- Run the queued changes (in the background process). Returns the queue
--- items that went through (their ids), the first error, `attached`:
--- { [queue id] = note name } for notes made whose drawings didn't all
--- upload yet (the queue then sends only those: op "attach"), `sent`:
--- { [queue id] = how many of its drawings went } for those cut short, and
--- `reorder`: { [queue id] = note name } for notes whose drawings went but
--- couldn't be put in order yet (the queue then does only that: op "order").
function Memos:flush(queue)
    local done, first_err, attached, sent_some, reorder = {}, nil, {}, {}, {}
    local uploaded = {}
    for _i, q in ipairs(queue or {}) do
        local ok, err, made, sent
        if q.op == "create" and #Memos.queuedDrawings(q) > 0 then
            ok, err, made, sent = self:createWithDrawing(q, uploaded)
            if made then attached[q.id] = made end
            if sent and sent > 0 then sent_some[q.id] = sent end
            -- the pages in order (not worth failing the note for: done later)
            if ok and q.order and not self:orderDrawings(ok.name, q.order) then reorder[q.id] = ok.name end
        elseif q.op == "attach" then
            ok, err, sent = self:uploadDrawings(q, q.name, false, uploaded)
            if sent and sent > 0 then sent_some[q.id] = sent end
            if ok and q.order and not self:orderDrawings(q.name, q.order) then reorder[q.id] = q.name end
        elseif q.op == "order" then -- a note's drawings in the order of their pages
            ok, err = self:orderDrawings(q.name, q.order)
        elseif q.op == "pdforder" then -- the writing on a PDF, right after it in page order
            ok, err = self:placeWriting(q.name, q.pdf, q.files)
        elseif q.op == "redraw" or q.op == "undraw" then
            local remote
            Memos.resolveUpload(q, uploaded)
            remote, err = self:remoteDrawing(q)
            if remote and q.op == "redraw" then
                ok, err = self:replaceAttachment(remote, q.drawing and q.drawing.path, q.drawing and q.drawing.filename, q.name)
                if err == "missing_file" then ok = true end
            elseif remote then
                ok, err = self:deleteAttachment(remote)
            end
        elseif q.op == "create" then ok, err = self:create(q.content, q.visibility, q.space, q.attachments, q.location)
        elseif q.op == "update" then ok, err = self:update(q.name, q.content, q.visibility, q.space)
        elseif q.op == "pin" then ok, err = self:setPinned(q.name, q.pinned)
        elseif q.op == "archive" then ok, err = self:setArchived(q.name, q.archived)
        elseif q.op == "delete" then ok, err = self:deleteMemo(q.name)
        elseif q.op == "comment" then
            -- (a book quiz's result: its deck's note found by the questions asked)
            local parent = q.parent
            if not parent and type(q.questions) == "table" then parent, err = self:findDeck(q.questions) end
            if parent then ok, err = self:createComment(parent, q.content)
            elseif err == "no_deck" then ok = true end -- (its deck isn't in Memos any more: nothing to save it on)
        end
        if ok then done[#done + 1] = q.id
        else
            first_err = err
            if err == "unreachable" or err == "unauthorized" then break end
            if err and err:match("^http_4") then done[#done + 1] = q.id end -- refused for good: drop it
        end
    end
    return { done = done, uploaded = uploaded, err = first_err, prefix = self.store.prefix, attached = attached, sent = sent_some, reorder = reorder }
end

---------------------------------------------------------------- the cache

--- (GZreader/notes/notes.json; before 1.35, in the app's settings: gzreader_places)
function Memos.cachePath()
    return require("gzreader_places").notes("notes.json", DataStorage:getSettingsDir() .. "/gzreader-notes.json")
end

function Memos.loadCache()
    local f = io.open(Memos.cachePath(), "rb")
    if not f then return nil end
    local ok, data = pcall(JSON.decode, f:read("*a"))
    f:close()
    return ok and type(data) == "table" and data or nil
end

function Memos.saveCache(data)
    local tmp = Memos.cachePath() .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return end
    f:write(JSON.encode(data))
    f:close()
    os.rename(tmp, Memos.cachePath())
end

function Memos.filesDir()
    local dir = require("gzreader_places").notes("files", DataStorage:getDataDir() .. "/cache/gzreader-notes")
    lfs.mkdir(DataStorage:getDataDir() .. "/cache")
    lfs.mkdir(dir)
    return dir
end

--- Where an attachment's file is kept on the Kindle.
function Memos.filePath(att)
    local uid = tostring(att.name or ""):match("attachments/(.+)$") or "x"
    local fname = tostring(att.filename or "file"):gsub("[/\\:%*%?\"<>|%c]", "_")
    return Memos.filesDir() .. "/" .. uid:gsub("[^%w%-_]", "_") .. "-" .. fname
end

return Memos
