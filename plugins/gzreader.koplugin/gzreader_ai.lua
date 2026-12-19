--[[--
The AI connection: one key of your own for everything in GZreader that asks
an AI service something. Settings → Accounts and services → AI, and the
setup page's AI tab.

Used by:
- handwriting to text (gzreader_handwriting.lua): a picture of the writing;
- the daily paper's AI edition (gzreader_daily.lua): a story's headline and
  text, for its summary;
- whatever comes next: `AI.ask` (from the screen, in the background) or
  `AI.complete` (inside a background job).

Two kinds of service:
- **Claude** (Anthropic's Messages API): a key, and a model's name if not the
  usual one;
- **an online service (OpenAI-style)**: anything that speaks OpenAI's Chat
  Completions API (OpenAI itself, a model you run): its address, a key, a
  model's name.

Nothing is sent until a key is given and something that uses it is switched
on. Keys are kept with GZreader's other sign-ins, off the USB drive
(gzreader_secrets.lua), never written to the log and never sent back to the
setup page.

  store.ai = { provider = "claude" | "openai" }          -- which one, when both are set up
  store.handwriting.claude = { key, model }              -- (where the keys were before this
  store.handwriting.openai = { url, key, model }         --  was a connection of its own)
]]

local Log = require("gzreader_log")

local AI = {
    TIMEOUT = 60, -- (s) an answer at most
    BUSY_WAIT = 2, BUSY_TRIES = 20, -- (s, times) AI.ask waits its turn behind other background work (a drawing being saved)
    WIFI_WAIT = 100, -- (s) AI.ask without Wi-Fi by then says so (gzreader_net gives up at 90)
    CLAUDE_URL = "https://api.anthropic.com/v1/messages",
    CLAUDE_MODEL = "claude-haiku-5-5",
    CLAUDE_VERSION = "2023-06-01",
    OPENAI_URL = "https://api.openai.com/v1",
    -- (the hub as the household's AI gateway: hub/gzhub/aigateway.py; the key stays on the hub)
    HUB_PATH = "/api/v1/ai/ask",
}

---------------------------------------------------------------- settings

--- { provider = the one chosen (may be nil), claude = { key, model },
--- openai = { url, key, model } }: the tables kept, to change in place.
function AI.settings(plugin)
    local store = plugin and plugin.store
    if not store then return { claude = {}, openai = {} } end
    local hw = type(store.handwriting) == "table" and store.handwriting or {}
    store.handwriting = hw
    hw.claude = type(hw.claude) == "table" and hw.claude or {}
    hw.openai = type(hw.openai) == "table" and hw.openai or {}
    local ai = type(store.ai) == "table" and store.ai or {}
    store.ai = ai
    return { provider = ai.provider, claude = hw.claude, openai = hw.openai, hub = AI.hubCfg(plugin) }
end

--- The hub's AI, when this device is on a hub that has one (gzreader_hub.lua keeps what the check-in said):
--- { server, id, token, name, model } (the device's own hub token: requests are signed with it), or {}.
function AI.hubCfg(plugin)
    local h = plugin and plugin.store and type(plugin.store.hub) == "table" and plugin.store.hub or nil
    local g = h and type(h.ai) == "table" and h.ai or nil
    if not (g and g.on == true and h.server and h.token) then return {} end
    return { server = h.server, id = h.id, token = h.token, name = g.name, model = g.model }
end

--- Is a service set up? ("claude": a key; "openai": a key and a model.)
function AI.ready(plugin, provider)
    local s = AI.settings(plugin)
    if provider == "hub" then return s.hub.server ~= nil end
    if provider == "claude" then return (s.claude.key or "") ~= "" end
    if provider == "openai" then return (s.openai.key or "") ~= "" and (s.openai.model or "") ~= "" end
    return AI.provider(plugin) ~= nil
end

--- The service in use: the one chosen when it's set up, else the one that
--- is (the hub's first, then Claude); nil when none.
function AI.provider(plugin)
    local s = AI.settings(plugin)
    local function ok(p)
        if p == "hub" then return s.hub.server ~= nil end
        if p == "claude" then return (s.claude.key or "") ~= "" end
        return p == "openai" and (s.openai.key or "") ~= "" and (s.openai.model or "") ~= ""
    end
    if ok(s.provider) then return s.provider end
    if ok("hub") then return "hub" end
    if ok("claude") then return "claude" end
    if ok("openai") then return "openai" end
    return nil
end

function AI.setProvider(plugin, provider)
    if provider ~= "claude" and provider ~= "openai" and provider ~= "hub" then return false end
    AI.settings(plugin)
    plugin.store.ai.provider = provider
    return true
end

--- A service's name for a person.
function AI.name(provider)
    local _ = require("gettext")
    if provider == "claude" then return "Claude" end
    if provider == "openai" then return _("Online service") end
    if provider == "hub" then return _("Your hub's AI") end
    return _("not set up")
end

--- Take both keys off the Kindle.
function AI.clear(plugin)
    local s = AI.settings(plugin)
    s.claude.key, s.openai.key = nil, nil
    plugin.store.ai.provider = nil
end

--- Is `url` one a key may be sent to? HTTPS; plain HTTP only to this network
--- (a model on your own computer).
function AI.safeUrl(url)
    if type(url) ~= "string" then return false end
    if url:match("^https://[%w%.%-]+") then return true end
    local host = url:match("^http://([%w%.%-]+)")
    if not host then return false end
    return host == "localhost" or host:match("^127%.") ~= nil or host:match("^10%.") ~= nil
        or host:match("^192%.168%.") ~= nil or host:match("^172%.1[6-9]%.") ~= nil
        or host:match("^172%.2%d%.") ~= nil or host:match("^172%.3[01]%.") ~= nil
end

--- What a job needs to ask, copied (a background job has no plugin):
--- { provider, cfg = { key, model, url } }, or nil when nothing is set up.
function AI.snapshot(plugin)
    local provider = AI.provider(plugin)
    if not provider then return nil end
    local c = AI.settings(plugin)[provider]
    if provider == "hub" then return { provider = "hub", cfg = { server = c.server, id = c.id, token = c.token, model = c.model } } end
    return { provider = provider, cfg = { key = c.key, model = c.model, url = c.url } }
end

---------------------------------------------------------------- asking

--- A conversation's messages: `history` ({ role = "user" | "assistant", text }
--- each, oldest first: what was asked and answered before), then `last`.
function AI.withHistory(history, last)
    local out = {}
    for _i, h in ipairs(type(history) == "table" and history or {}) do
        if type(h) == "table" and type(h.text) == "string" and h.text ~= "" and (h.role == "user" or h.role == "assistant") then
            out[#out + 1] = { role = h.role, content = h.text }
        end
    end
    out[#out + 1] = last
    return out
end

--- The request for a question: url, headers, body (JSON).
--- `q` = { text = what to do, png = a picture's base64 (optional), pngs =
--- more pictures after it (optional: a list of base64),
--- system = standing instructions (optional), max_tokens, history = the
--- conversation before it (optional: AI.withHistory) }.
function AI.request(provider, cfg, q)
    local Json = require("gzreader_json")
    local max_tokens = q.max_tokens or 1024
    local pictures = {}
    if q.png then pictures[#pictures + 1] = q.png end
    for _i, p in ipairs(type(q.pngs) == "table" and q.pngs or {}) do pictures[#pictures + 1] = p end
    if provider == "hub" then
        -- (GZreader's own shape: the hub turns it into its service's request, with its key; `what` says what it was
        -- for, for the hub's AI page)
        local history = {}
        for _i, m in ipairs(type(q.history) == "table" and q.history or {}) do
            if type(m) == "table" and (m.role == "user" or m.role == "assistant") and type(m.text) == "string" then
                history[#history + 1] = { role = m.role, text = m.text }
            end
        end
        -- (headers._hub: the sign-in AI.post sends it with, as a signature; it isn't a header)
        return tostring(cfg.server) .. AI.HUB_PATH, { _hub = { server = cfg.server, id = cfg.id, token = cfg.token } }, Json.encode({ text = q.text, system = q.system, max_tokens = max_tokens,
            history = #history > 0 and history or nil, pngs = #pictures > 0 and pictures or nil, what = q.what })
    end
    if provider == "claude" then
        local content = {}
        for _i, p in ipairs(pictures) do
            content[#content + 1] = { type = "image", source = { type = "base64", media_type = "image/png", data = p } }
        end
        content[#content + 1] = { type = "text", text = q.text }
        local body = {
            model = (cfg.model or "") ~= "" and cfg.model or AI.CLAUDE_MODEL,
            max_tokens = max_tokens,
            messages = AI.withHistory(q.history, { role = "user", content = content }),
        }
        if q.system then body.system = q.system end
        return AI.CLAUDE_URL, {
            ["x-api-key"] = cfg.key,
            ["anthropic-version"] = AI.CLAUDE_VERSION,
            ["content-type"] = "application/json",
        }, Json.encode(body)
    end
    local base = ((cfg.url or "") ~= "" and cfg.url or AI.OPENAI_URL):gsub("/+$", "")
    local url = base:match("/chat/completions$") and base or (base .. "/chat/completions")
    local content = { { type = "text", text = q.text } }
    for _i, p in ipairs(pictures) do
        content[#content + 1] = { type = "image_url", image_url = { url = "data:image/png;base64," .. p } }
    end
    local messages = {}
    if q.system then messages[#messages + 1] = { role = "system", content = q.system } end
    for _i, m in ipairs(AI.withHistory(q.history, { role = "user", content = content })) do messages[#messages + 1] = m end
    return url, { ["Authorization"] = "Bearer " .. tostring(cfg.key), ["Content-Type"] = "application/json" },
        Json.encode({ model = cfg.model, max_tokens = max_tokens, messages = messages })
end

--- The text in a service's answer (`code`, `body`), or nil and a reason a person can read.
function AI.answerText(provider, code, body)
    local Json = require("gzreader_json")
    local ok, data = pcall(Json.decode, body or "")
    data = ok and type(data) == "table" and data or nil
    if provider == "hub" then
        if code == 200 then return AI.tidyText(data and data.text) end
        local e = data and data.error
        if code == 409 or e == "no_gateway" then return nil, "your hub's AI is off" end
        if code == 402 or e == "limit" then
            if data and data.whose == "household" then return nil, "the household's AI limit for this month is reached" end
            return nil, "your AI limit for this month is reached"
        end
        if code == 401 then return nil, "the hub doesn't know this device any more" end
        if data and type(data.why) == "string" then return nil, data.why:sub(1, 160) end
        return nil, "the hub answered " .. tostring(code)
    end
    if code ~= 200 then
        local msg = data and type(data.error) == "table" and data.error.message
        if code == 401 or code == 403 then return nil, "the key was refused (" .. tostring(code) .. ")" end
        if code == 404 then return nil, "no such model or address (404)" end
        if code == 429 then return nil, "too many requests for now (429)" end
        return nil, "the service answered " .. tostring(code) .. (msg and (": " .. tostring(msg):sub(1, 120)) or "")
    end
    if not data then return nil, "the answer wasn't readable" end
    local text
    if provider == "claude" then
        local parts = {}
        for _i, c in ipairs(type(data.content) == "table" and data.content or {}) do
            if type(c) == "table" and c.type == "text" and type(c.text) == "string" then parts[#parts + 1] = c.text end
        end
        text = table.concat(parts)
    else
        local ch = type(data.choices) == "table" and data.choices[1]
        local m = type(ch) == "table" and ch.message
        text = type(m) == "table" and m.content
        if type(text) == "table" then -- (content as parts)
            local parts = {}
            for _i, c in ipairs(text) do if type(c) == "table" and type(c.text) == "string" then parts[#parts + 1] = c.text end end
            text = table.concat(parts)
        end
    end
    return AI.tidyText(text)
end

--- An answer's text with what a model wraps it in taken off: the text, or nil and why.
function AI.tidyText(text)
    if type(text) ~= "string" then return nil, "the answer had no text" end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    -- (a model that wraps its answer anyway: quotes or a code fence off)
    text = text:gsub("^```%w*\n(.-)\n```$", "%1"):gsub('^"(.*)"$', "%1")
    -- (an answer of nothing isn't one: said so, as a reason)
    if text == "" then return nil, "the answer had no text" end
    return text
end

--- A request worth sending once more, changed: the new body, or nil. Pure.
--- - An OpenAI-style service whose model won't take `max_tokens` (the newer ones: a 400
---   naming `max_completion_tokens`): the same room asked for under that name.
--- - An answer with no text because the room ran out (a model that thinks first spends it
---   on thinking: finish_reason "length", Claude's stop_reason "max_tokens"): RETRY_ROOM
---   times the room, RETRY_MAX tokens at most.
AI.RETRY_ROOM = 4
AI.RETRY_MAX = 4096
function AI.retryBody(provider, code, rbody, body)
    if provider == "hub" then return nil end -- (the hub does this itself)
    local Json = require("gzreader_json")
    local okb, sent = pcall(Json.decode, body or "")
    local okr, got = pcall(Json.decode, rbody or "")
    if not okb or type(sent) ~= "table" then return nil end
    got = okr and type(got) == "table" and got or {}
    local function more(key)
        local room = tonumber(sent[key])
        if not room or room >= AI.RETRY_MAX then return nil end
        sent[key] = math.min(AI.RETRY_MAX, room * AI.RETRY_ROOM)
        return Json.encode(sent)
    end
    if provider == "claude" then
        if code ~= 200 or got.stop_reason ~= "max_tokens" then return nil end
        for _i, c in ipairs(type(got.content) == "table" and got.content or {}) do
            if type(c) == "table" and c.type == "text" and type(c.text) == "string" and c.text:match("%S") then return nil end
        end
        return more("max_tokens")
    end
    if code == 400 and sent.max_tokens and not sent.max_completion_tokens then
        local err = type(got.error) == "table" and got.error or {}
        if (tostring(err.message or "") .. " " .. tostring(err.param or "")):find("max_completion_tokens", 1, true) then
            sent.max_completion_tokens, sent.max_tokens = sent.max_tokens, nil
            return Json.encode(sent)
        end
        return nil
    end
    if code ~= 200 then return nil end
    local ch = type(got.choices) == "table" and got.choices[1]
    if type(ch) ~= "table" or ch.finish_reason ~= "length" then return nil end
    local text = type(ch.message) == "table" and ch.message.content
    if type(text) == "string" and text:match("%S") then return nil end
    if type(text) == "table" then
        for _i, c in ipairs(text) do if type(c) == "table" and type(c.text) == "string" and c.text:match("%S") then return nil end end
    end
    return more(sent.max_completion_tokens and "max_completion_tokens" or "max_tokens")
end

--- POST a request for the hub's AI (blocking: in a background process): code, body or nil, why. It goes as the hub's
--- own requests do (gzreader_hub.lua Hub.request): signed with this device's token (`hub`: { server, id, token },
--- which travels only as a signature), the hub's certificate checked, its answer taken only when signed back.
function AI.postHub(hub, body, timeout)
    local ok, q = pcall(require("gzreader_json").decode, body or "")
    if not ok or type(q) ~= "table" then return nil, "bad request" end
    local code, data, raw = require("gzreader_hub").request("POST", hub.server, AI.HUB_PATH, q, { id = hub.id, token = hub.token },
        (timeout or AI.TIMEOUT) + 30)
    if type(code) ~= "number" then return nil, data == "unreachable" and "the hub couldn't be reached" or ("the hub: " .. tostring(data)) end
    return code, raw or ""
end

--- POST `body` to `url` (blocking: call it in a background process): code, body or nil, why.
function AI.post(url, headers, body, timeout)
    -- (a request for the hub's AI, AI.request("hub"): it goes as the hub's own requests do)
    if type(headers) == "table" and headers._hub then return AI.postHub(headers._hub, body, timeout) end
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")
    local https = url:match("^https:") and require("ssl.https") or require("socket.http")
    headers["Content-Length"] = tostring(#body)
    for attempt = 1, 2 do
        -- A TLS record alert can arrive before or after sending a paid
        -- request. Only reconnect while the body is known to be unsent.
        local chunks, started = {}, false
        local source = ltn12.source.string(body)
        socketutil:set_timeout(20, timeout or AI.TIMEOUT)
        local ok, r, code = pcall(https.request, {
            url = url, method = "POST", headers = headers,
            source = function()
                started = true
                return source()
            end,
            sink = ltn12.sink.table(chunks),
        })
        socketutil:reset_timeout()
        if ok and r ~= nil then return tonumber(code), table.concat(chunks) end
        local reason = tostring(ok and code or r)
        if not url:match("^https:") or not reason:lower():find("bad record mac", 1, true) then
            return nil, reason
        end
        if started or attempt == 2 then
            return nil, started and "TLS bad record MAC after starting request" or "TLS bad record MAC before sending request"
        end
    end
end

--- Ask and wait (inside a background job): the answer's text, or nil and why.
--- `snap` = AI.snapshot(plugin); `post` stands in for AI.post in tests.
function AI.complete(snap, q, post)
    if not snap then return nil, "no AI key" end
    local url, headers, body = AI.request(snap.provider, snap.cfg, q)
    if not AI.safeUrl(url) then return nil, "the address must start with https://" end
    local code, rbody = (post or AI.post)(url, headers, body, q.timeout)
    -- (once more, changed, when that can help: AI.retryBody; a second change, at most)
    for _try = 1, 2 do
        local again = code and AI.retryBody(snap.provider, code, rbody, body)
        if not again then break end
        body = again
        code, rbody = (post or AI.post)(url, headers, body, q.timeout)
    end
    if not code then return nil, rbody == "timeout" and "it took too long" or ("no answer (" .. tostring(rbody) .. ")") end
    return AI.answerText(snap.provider, code, rbody)
end

--- Ask from the screen: in the background, Wi-Fi turned on as set;
--- on_done(text) or on_done(nil, why). `q.what` names the use in the log
--- (never what's asked, nor the key).
function AI.ask(plugin, q, on_done)
    local snap = AI.snapshot(plugin)
    if not snap then return on_done(nil, "no AI key") end
    local url, headers, body = AI.request(snap.provider, snap.cfg, q)
    if not AI.safeUrl(url) then return on_done(nil, "the address must start with https://") end
    local what = q.what or "ai"
    Log.info(string.format("%s: asking %s (%s), %d KB", what, snap.provider, url:match("^https?://([^/]+)") or "?", math.floor(#body / 1024)))
    local t0 = os.time()
    local UIManager = require("ui/uimanager")
    local Net = require("gzreader_net")
    -- (answered once, whatever happens: an answer, or why there's none)
    local started, finished = false, false
    local function finish(...)
        if finished then return end
        finished = true
        return on_done(...)
    end
    Net.run(function()
        if finished then return end -- (Wi-Fi came after it was given up on)
        started = true
        local tries, waits = 0, 0
        local function send()
            require("gzreader_async").background(function() return AI.post(url, headers, body, q.timeout) end, function(code, rbody)
                -- (something else was running in the background, such as a drawing being saved: it waits its turn)
                if not code and rbody == "busy" and waits < AI.BUSY_TRIES then
                    waits = waits + 1
                    if waits == 1 then Log.info(what .. ": something else is running in the background; waiting for it") end
                    return UIManager:scheduleIn(AI.BUSY_WAIT, function() if not finished then send() end end)
                end
                if not code then
                    Log.warn(what .. ": no answer:", tostring(rbody))
                    return finish(nil, rbody == "timeout" and "it took too long" or "no answer (" .. tostring(rbody) .. ")")
                end
                -- (once more, changed, when that can help: AI.retryBody; a second change, at most)
                local again = tries < 2 and AI.retryBody(snap.provider, code, rbody, body)
                if again then
                    tries = tries + 1
                    Log.info(what .. ": answered", code, "with no text; asked once more, changed (" .. tries .. ")")
                    body = again
                    return send()
                end
                local text, why = AI.answerText(snap.provider, code, rbody)
                Log.info(what .. ": answered", code, "in", os.time() - t0, "s", text and (#text .. " characters") or why)
                finish(text, why)
            end, what, { timeout = (q.timeout or AI.TIMEOUT) + 10 })
        end
        send()
    end, { reason = q.reason or what })
    -- (Wi-Fi that never comes: gzreader_net drops what was waiting without a word, and the one
    -- who asked waited for ever. Told here instead; at once on a Kindle that syncs through a computer)
    if not started and not finished then
        UIManager:scheduleIn(Net.usb and 0 or AI.WIFI_WAIT, function()
            if started or finished then return end
            Log.warn(what .. ": no Wi-Fi; given up on")
            finish(nil, "no Wi-Fi")
        end)
    end
end

---------------------------------------------------------------- Settings → Accounts and services → AI

--- What uses the key now, for a person: { "Handwriting to text", … }. A new
--- use adds its line here.
function AI.uses(plugin)
    local _ = require("gettext")
    local out = {}
    if AI.ready(plugin) then out[#out + 1] = _("Explain and Translate (the question mark and Translate when you select text in a book)") end
    if AI.ready(plugin) and G_reader_settings:readSetting("gzreader_ai_dictionary") ~= false then out[#out + 1] = _("Dictionary (when you select a word in a book)") end
    local okh, Hw = pcall(require, "gzreader_handwriting")
    if okh and Hw.engine(plugin) ~= "kindle" then out[#out + 1] = _("Handwriting to text") end
    local okd, D = pcall(require, "gzreader_daily")
    if okd and D.aiOn(plugin) then out[#out + 1] = _("The daily paper's AI edition") end
    return out
end

function AI.settingsItems(plugin)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local s = AI.settings(plugin)
    local function save() if plugin.save then plugin:save() end end
    local function note(text, timeout)
        UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout })
    end
    local function ask(title, value, hint, password, on_done)
        local InputDialog = require("ui/widget/inputdialog")
        local d
        d = InputDialog:new{ title = title, input = value or "", input_hint = hint, text_type = password and "password" or nil,
            buttons = { { { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
                { text = _("Save"), is_enter_default = true, callback = function()
                    local v = (d:getInputText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
                    UIManager:close(d)
                    on_done(v)
                end } } } }
        UIManager:show(d)
        d:onShowKeyboard()
    end
    local function keyLabel(k) return (k or "") ~= "" and _("set") or _("not set") end
    local function choose(p)
        AI.setProvider(plugin, p)
        save()
        Log.info("ai: service chosen:", p)
    end
    return {
        { text = _("Set up from your browser (QR code)"),
          help_text = _("The setup page's AI tab: choose the service and paste the key from your phone or computer instead of typing it here."),
          callback = function(tm)
              if tm and tm.closeMenu then tm:closeMenu() end
              require("gzreader_phone").open(plugin, { section = "ai" })
          end, separator = true },
        { text_func = function()
              local h = AI.settings(plugin).hub
              return h.name and T(_("Your hub's AI (%1)"), h.name == "Claude" and "Claude" or _("online service")) or _("Your hub's AI")
          end, radio = true,
          help_text = _("Your device hub's AI: one key on the hub for the whole household. This Kindle asks through the hub, the key stays there, and the hub's AI tab shows what each person and Kindle used and what it cost. A manager sets it up on the hub's AI tab."),
          enabled_func = function() return AI.ready(plugin, "hub") end,
          checked_func = function() return AI.provider(plugin) == "hub" end, callback = function() choose("hub") end },
        { text = "Claude", radio = true,
          help_text = _("Anthropic's Claude. Needs an API key from console.anthropic.com (paid by use: reading a few handwritten words costs a fraction of a cent)."),
          enabled_func = function() return AI.ready(plugin, "claude") end,
          checked_func = function() return AI.provider(plugin) == "claude" end, callback = function() choose("claude") end },
        { text = _("Online service (OpenAI-style)"), radio = true,
          help_text = _("Any service that speaks OpenAI's Chat Completions API: OpenAI itself, or a model you run yourself. Needs its address, a key and a model's name. For handwriting the model must read pictures."),
          enabled_func = function() return AI.ready(plugin, "openai") end,
          checked_func = function() return AI.provider(plugin) == "openai" end, callback = function() choose("openai") end,
          separator = true },
        { text_func = function() return T(_("Claude key: %1"), keyLabel(s.claude.key)) end, keep_menu_open = true,
          callback = function(tm)
              ask(_("Claude API key"), "", "sk-ant-…", true, function(v)
                  s.claude.key = v ~= "" and v or nil
                  if v ~= "" then AI.setProvider(plugin, "claude") end
                  save()
                  Log.info("ai: Claude key", v ~= "" and "set" or "removed")
                  if tm then tm:updateItems() end
              end)
          end },
        { text_func = function() return T(_("Claude model: %1"), (s.claude.model or "") ~= "" and s.claude.model or AI.CLAUDE_MODEL) end,
          keep_menu_open = true,
          callback = function(tm)
              ask(_("Claude model"), s.claude.model or AI.CLAUDE_MODEL, AI.CLAUDE_MODEL, false, function(v)
                  s.claude.model = v ~= "" and v or nil
                  save()
                  if tm then tm:updateItems() end
              end)
          end, separator = true },
        { text_func = function() return T(_("Service address: %1"), (s.openai.url or "") ~= "" and s.openai.url or AI.OPENAI_URL) end,
          keep_menu_open = true,
          callback = function(tm)
              ask(_("Service address"), s.openai.url or AI.OPENAI_URL, "https://…/v1", false, function(v)
                  if v ~= "" and not AI.safeUrl(v) then
                      return note(_("The address must start with https:// (http:// only for a computer on this network)."), 4)
                  end
                  s.openai.url = v ~= "" and v or nil
                  save()
                  if tm then tm:updateItems() end
              end)
          end },
        { text_func = function() return T(_("Service key: %1"), keyLabel(s.openai.key)) end, keep_menu_open = true,
          callback = function(tm)
              ask(_("Service key"), "", "sk-…", true, function(v)
                  s.openai.key = v ~= "" and v or nil
                  save()
                  Log.info("ai: service key", v ~= "" and "set" or "removed")
                  if tm then tm:updateItems() end
              end)
          end },
        { text_func = function() return T(_("Service model: %1"), (s.openai.model or "") ~= "" and s.openai.model or _("not set")) end,
          keep_menu_open = true,
          callback = function(tm)
              ask(_("Model"), s.openai.model or "", _("the model's name"), false, function(v)
                  s.openai.model = v ~= "" and v or nil
                  if v ~= "" and (s.openai.key or "") ~= "" and not AI.ready(plugin, "claude") then AI.setProvider(plugin, "openai") end
                  save()
                  if tm then tm:updateItems() end
              end)
          end, separator = true },
        { text = _("Try it"),
          help_text = _("Asks the service for one word, to check the key, the model and the address."),
          enabled_func = function() return AI.ready(plugin) end, keep_menu_open = true,
          callback = function()
              local name = AI.name(AI.provider(plugin))
              note(T(_("Asking %1…"), name), 2)
              AI.ask(plugin, { text = "Reply with the single word: ready", max_tokens = 16, what = "ai test", timeout = 30 }, function(text, why)
                  if text then note(T(_("%1 answered. The key works."), name))
                  else note(T(_("%1 didn't answer: %2."), name, tostring(why))) end
              end)
          end },
        { text_func = function()
              local uses = AI.uses(plugin)
              return #uses == 0 and _("Used for: nothing yet") or T(_("Used for: %1"), table.concat(uses, ", "))
          end,
          help_text = _("Handwriting to text: Settings → Accounts and services → Notes → Handwriting to text. The daily paper's AI edition: Settings → Home and tabs → Daily paper → AI edition."),
          keep_menu_open = true,
          callback = function()
              note(_("Switch each on where it lives:\n\n• Handwriting to text: Notes → Handwriting to text\n• The daily paper's AI edition: Daily paper → AI edition\n\nOnly what's needed is sent: the writing being read, as a picture, or a news story's headline and text for its summary."))
          end },
        { text = _("Dictionary with AI"), checkbox = true,
          help_text = _("When you select a word in a book, the menu's Dictionary asks your AI service what it means in that sentence. Sent: the word or phrase, the sentence it's in, and the book's title and author. The dictionaries on the Kindle are one tap away under the answer. Off: Dictionary is the Kindle's own, as before."),
          enabled_func = function() return AI.ready(plugin) end,
          checked_func = function() return AI.ready(plugin) and G_reader_settings:readSetting("gzreader_ai_dictionary") ~= false end,
          keep_menu_open = true,
          callback = function()
              local on = G_reader_settings:readSetting("gzreader_ai_dictionary") ~= false
              G_reader_settings:saveSetting("gzreader_ai_dictionary", not on)
              Log.info("ai: dictionary with AI", on and "off" or "on")
          end, separator = true },
        { text = _("Remove the keys"),
          enabled_func = function() return (s.claude.key or "") ~= "" or (s.openai.key or "") ~= "" end, keep_menu_open = true,
          callback = function(tm)
              UIManager:show(require("ui/widget/confirmbox"):new{
                  text = _("Remove the AI keys from this Kindle? Handwriting is then read on the Kindle, and the daily paper is the ordinary one."),
                  ok_text = _("Remove"),
                  ok_callback = function()
                      AI.clear(plugin)
                      save()
                      Log.info("ai: keys removed")
                      if tm then tm:updateItems() end
                  end })
          end },
    }
end

return AI
