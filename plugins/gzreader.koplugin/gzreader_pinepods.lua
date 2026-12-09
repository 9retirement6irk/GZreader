--[[--
PinePods (pinepods.online): a podcast server you host yourself. This is
GZreader's client for it; gzreader_podcasts.lua is the Podcasts tab and
what plays.

Its API (read from PinePods' source, rust-api/src/handlers): JSON under
<server>/api/data, the API key (PinePods: Settings → API keys) sent as the
"Api-Key" header; every call names the user's id, which the key gives:

  GET  /api/pinepods_check                      is it PinePods? (no key)
  GET  /api/data/get_user                       { retrieved_id }
  GET  /api/data/return_pods/<user>             { pods = { … } }       your shows
  GET  /api/data/podcast_episodes?user_id&podcast_id&limit&offset
                                                { episodes, total }    a show's episodes
  GET  /api/data/home_overview?user_id          in progress, recent, the queue's start
  GET  /api/data/get_queued_episodes?user_id    { data = { … } }
  POST /api/data/record_podcast_history         { episode_id, episode_pos, user_id, is_youtube }
  POST /api/data/record_listen_duration         { episode_id, user_id, listen_duration, is_youtube, episode_duration }
  POST /api/data/mark_episode_completed         { episode_id, user_id, is_youtube }

Times are seconds. An episode's audio is at the address its feed gives
(episodeurl); only one PinePods keeps itself ("local://…") comes from
/api/data/stream/<episode>, which wants the key in its address (never logged).

The key is a secret (gzreader_secrets.lua) and is never logged.
]]

local ffiutil = require("ffi/util")
local _ = require("gettext")
local T = ffiutil.template

local PP = {
    PAGE = 30, -- episodes of a show asked for at a time
}
PP.__index = PP

--- `store` is plugin.store.pinepods: { server, key, user_id }.
function PP:new(store)
    return setmetatable({ store = store or {} }, self)
end

function PP:isConnected()
    return self.store.server ~= nil and self.store.key ~= nil and tonumber(self.store.user_id) ~= nil
end

function PP.client(plugin)
    plugin.store.pinepods = type(plugin.store.pinepods) == "table" and plugin.store.pinepods or {}
    return PP:new(plugin.store.pinepods)
end

local function str(x) return type(x) == "string" and x ~= "" and x or nil end

---------------------------------------------------------------- addresses

--- scheme://host[:port] of what was typed (https:// when no scheme was), or nil.
function PP.normalizeServer(s) return require("gzreader_mealie").normalizeServer(s) end

--- The addresses to try, in order (at home plain HTTP first when no scheme
--- was typed, as for Mealie), and whether no scheme was typed.
function PP.candidates(s) return require("gzreader_mealie").candidates(s) end

local function enc(v)
    return (tostring(v):gsub("[^%w%-_%.~]", function(ch) return string.format("%%%02X", ch:byte()) end))
end

---------------------------------------------------------------- requests

--- One request: data, or nil and why ("not_connected", "unreachable",
--- "unauthorized", "not_found", "http_<code>"). opts.public: without the key.
function PP:ask(method, path, body, opts)
    opts = opts or {}
    if not self.store.server or not (self.store.key or opts.public) then return nil, "not_connected" end
    local code, data = require("gzreader_api").rawRequest(method, self.store.server .. path, {
        headers = not opts.public and { ["Api-Key"] = self.store.key } or nil,
        body = body,
        timeouts = opts.timeouts or { 8, 25 },
        -- (what the log shows: the path without what was asked for)
        log_url = self.store.server .. path:gsub("%?.*$", ""),
    })
    if not code then return nil, "unreachable" end
    if code == 401 or code == 403 then return nil, "unauthorized" end
    if code == 404 then return nil, "not_found" end
    if code >= 400 then return nil, "http_" .. code end
    return data
end

--- Is it PinePods at the address? true, or nil and why ("not_pinepods").
function PP:isPinePods()
    local data, err = self:ask("GET", "/api/pinepods_check", nil, { public = true })
    if err == "unreachable" then return nil, err end
    if type(data) == "table" and data.pinepods_instance == true then return true end
    return nil, "not_pinepods"
end

--- The id of the user the key is for, or nil and why.
function PP:whoami()
    local data, err = self:ask("GET", "/api/data/get_user")
    if not data then return nil, err end
    local id = type(data) == "table" and tonumber(data.retrieved_id) or nil
    if not id then return nil, "bad_answer" end
    return id
end

---------------------------------------------------------------- what it answers, made plain

--- A date as PinePods gives it ("2026-05-01T08:30:00", sometimes with a space
--- or a zone): "1 May", with the year when it isn't this one. now: for tests.
function PP.dateText(s, now)
    local y, m, d = tostring(s or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if not y then return nil end
    local months = { _("Jan"), _("Feb"), _("Mar"), _("Apr"), _("May"), _("Jun"), _("Jul"), _("Aug"), _("Sep"), _("Oct"), _("Nov"), _("Dec") }
    local name = months[tonumber(m)]
    if not name then return nil end
    local text = tonumber(d) .. " " .. name
    if tonumber(y) ~= tonumber(os.date("%Y", now or os.time())) then text = text .. " " .. y end
    return text
end

--- Seconds as a length: "45 min", "1 h 05".
function PP.lengthText(s)
    s = tonumber(s)
    if not s or s <= 0 then return nil end
    local m = math.floor(s / 60 + 0.5)
    if m < 1 then return _("under a minute") end
    if m < 60 then return T(_("%1 min"), m) end
    return T(_("%1 h %2"), math.floor(m / 60), string.format("%02d", m % 60))
end

--- A description's text without its HTML, on one line, at most `limit` bytes (cut at a word).
function PP.plain(html, limit)
    local s = (type(html) == "string" and html or ""):gsub("<[^>]*>", " "):gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&lt;", "<"):gsub("&gt;", ">")
        :gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&#x27;", "'"):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    limit = limit or 400
    if #s <= limit then return s end
    local cut = s:sub(1, limit):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "")
    cut = cut:match("^(.*)%s+%S*$") or cut
    return cut .. "…"
end

--- An episode as GZreader keeps it, from any of PinePods' lists (a show's
--- episodes spell their fields with a capital: "Episodetitle"): { id, title,
--- show, show_id, date, about, art, url, length, heard (seconds), done,
--- queued, here (kept on the server), video }; nil without an id.
function PP.episode(o, show)
    if type(o) ~= "table" then return nil end
    local function f(k)
        local v = o[k]
        if v == nil then v = o[k:sub(1, 1):upper() .. k:sub(2)] end
        return v
    end
    local id = tonumber(f("episodeid"))
    if not id or id <= 0 then return nil end
    local length = tonumber(f("episodeduration"))
    local heard = tonumber(f("listenduration"))
    return {
        id = id,
        title = str(f("episodetitle")) or "?",
        show = str(f("podcastname")) or (show and show.name) or nil,
        show_id = tonumber(f("podcastid")) or (show and show.id) or nil,
        date = str(f("episodepubdate")),
        about = PP.plain(f("episodedescription")),
        art = str(f("episodeartwork")),
        url = str(f("episodeurl")),
        length = length and length > 0 and length or nil,
        heard = heard and heard > 0 and heard or nil,
        done = f("completed") == true,
        queued = f("queued") == true,
        here = f("downloaded") == true,
        video = f("is_video") == true or f("is_youtube") == true,
    }
end

local function episodes(list, show)
    local out = {}
    for _i, o in ipairs(type(list) == "table" and list or {}) do
        local e = PP.episode(o, show)
        if e then out[#out + 1] = e end
    end
    return out
end

--- A show: { id, name, by, art, count, unheard }.
function PP.show(o)
    if type(o) ~= "table" or not tonumber(o.podcastid) then return nil end
    return { id = tonumber(o.podcastid), name = str(o.podcastname) or "?", by = str(o.author), art = str(o.artworkurl),
        count = tonumber(o.episodecount), unheard = tonumber(o.unplayed_count), video = o.is_video == true }
end

---------------------------------------------------------------- the lists

function PP:uid() return tonumber(self.store.user_id) end

--- Your shows, by name.
function PP:shows()
    local data, err = self:ask("GET", "/api/data/return_pods/" .. self:uid())
    if not data then return nil, err end
    local out = {}
    for _i, o in ipairs(type(data) == "table" and type(data.pods) == "table" and data.pods or {}) do
        local s = PP.show(o)
        if s then out[#out + 1] = s end
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

--- A show's episodes, newest first: { items, total }, `offset` in.
function PP:showEpisodes(show, offset)
    local data, err = self:ask("GET", "/api/data/podcast_episodes?user_id=" .. self:uid() .. "&podcast_id=" .. tonumber(show.id)
        .. "&limit=" .. PP.PAGE .. "&offset=" .. (tonumber(offset) or 0) .. "&sort_by=date&sort_order=desc")
    if not data then return nil, err end
    local items = episodes(type(data) == "table" and data.episodes, show)
    return { items = items, total = type(data) == "table" and tonumber(data.total) or #items }
end

--- What's waiting: { continue, latest, queue }, each a list of episodes.
function PP:overview()
    local data, err = self:ask("GET", "/api/data/home_overview?user_id=" .. self:uid())
    if not data then return nil, err end
    if type(data) ~= "table" then return nil, "bad_answer" end
    local out = { continue = episodes(data.in_progress_episodes), latest = episodes(data.recent_episodes), queue = episodes(data.queue_preview) }
    -- (the whole queue, in its order, when it's longer than the overview's start of it)
    local q = self:ask("GET", "/api/data/get_queued_episodes?user_id=" .. self:uid())
    if type(q) == "table" and type(q.data) == "table" then
        local rows = {}
        for _i, o in ipairs(q.data) do rows[#rows + 1] = o end
        table.sort(rows, function(a, b) return (tonumber(a.queueposition) or 0) < (tonumber(b.queueposition) or 0) end)
        out.queue = episodes(rows)
    end
    return out
end

--- Everything the tab's first page shows, in one go: { shows, continue, latest, queue }.
function PP:everything()
    local shows, err = self:shows()
    if not shows then return nil, err end
    local over, oerr = self:overview()
    if not over then return nil, oerr end
    over.shows = shows
    return over
end

---------------------------------------------------------------- your place

--- Tell PinePods an episode was started at `seconds`.
function PP:started(id, seconds)
    local data, err = self:ask("POST", "/api/data/record_podcast_history",
        { episode_id = tonumber(id), episode_pos = math.floor(tonumber(seconds) or 0), user_id = self:uid(), is_youtube = false })
    return data ~= nil, err
end

--- Tell PinePods how far into an episode you are.
function PP:heard(id, seconds, length)
    local data, err = self:ask("POST", "/api/data/record_listen_duration",
        { episode_id = tonumber(id), user_id = self:uid(), listen_duration = math.floor(tonumber(seconds) or 0), is_youtube = false,
          episode_duration = tonumber(length) })
    return data ~= nil, err
end

--- Mark an episode as played.
function PP:finished(id)
    local data, err = self:ask("POST", "/api/data/mark_episode_completed", { episode_id = tonumber(id), user_id = self:uid(), is_youtube = false })
    return data ~= nil, err
end

---------------------------------------------------------------- an episode's audio

--- Where an episode's audio is fetched from, and what the log may show of it
--- (no query: a feed's address can carry a listener's token; PinePods' own
--- stream carries the key). nil for none.
function PP:audio(ep)
    local url = str(ep.url)
    if not url then return nil end
    if url:match("^local://") then
        local shown = self.store.server .. "/api/data/stream/" .. tonumber(ep.id)
        return shown .. "?api_key=" .. enc(self.store.key) .. "&user_id=" .. self:uid(), shown
    end
    if not url:match("^https?://") then return nil end
    return url, (url:gsub("[?#].*$", ""))
end

--- What a file is by how it starts: "mp3", "m4a" (AAC in MP4), "aac" (ADTS), or nil.
function PP.kindOf(head)
    head = tostring(head or "")
    if head:sub(1, 3) == "ID3" then return "mp3" end
    if head:sub(5, 8) == "ftyp" then return "m4a" end
    local a, b = head:byte(1, 2)
    if a == 0xFF and b and b >= 0xE0 then
        -- (the layer bits: 00 is ADTS AAC, the others MPEG audio)
        return (math.floor(b / 2) % 4 == 0) and "aac" or "mp3"
    end
    return nil
end

--- The extension an address ends in, when it's one of the Kindle's ("mp3" otherwise: most are), and whether the address said so.
function PP.extOf(url)
    local ext = tostring(url or ""):gsub("[?#].*$", ""):match("%.(%w+)$")
    ext = ext and ext:lower() or ""
    if ext == "m4a" or ext == "mp4" or ext == "m4b" then return "m4a", true end
    if ext == "aac" then return "aac", true end
    return "mp3", ext == "mp3"
end

--- Fetch an episode's audio to `base`.<ext> (in the download's own process):
--- the file's path and its kind, or nil and why.
function PP:fetchAudio(ep, base)
    local url, shown = self:audio(ep)
    if not url then return nil, "no_audio" end
    local lfs = require("libs/libkoreader-lfs")
    local part = base .. "." .. PP.extOf(url) .. ".part"
    local fh = io.open(part, "wb")
    if not fh then return nil, "can't write" end
    local code = require("gzreader_api").rawRequest("GET", url, {
        headers = { ["Accept"] = "*/*" }, sink = require("ltn12").sink.file(fh), timeouts = { 15, 1800 }, log_url = shown,
    })
    if code ~= 200 or (lfs.attributes(part, "size") or 0) == 0 then
        os.remove(part)
        return nil, code and ("http_" .. tostring(code)) or "unreachable"
    end
    local f = io.open(part, "rb")
    local kind = PP.kindOf(f and f:read(12))
    if f then f:close() end
    -- (an MP3 that starts with something else: taken at its address's word)
    if not kind then
        local ext, said = PP.extOf(url)
        kind = said and ext or nil
    end
    if not kind then
        os.remove(part)
        return nil, "not_playable"
    end
    local dest = base .. "." .. kind
    os.rename(part, dest)
    return dest, kind
end

---------------------------------------------------------------- what went wrong, in words

local WHY = {
    not_connected = _("Not connected to PinePods."),
    unreachable = _("PinePods couldn't be reached. Is Wi-Fi on, and the address right?"),
    unauthorized = _("PinePods didn't accept the API key. Make a new one in PinePods (Settings → API keys) and connect again."),
    not_found = _("PinePods doesn't have that (any more)."),
    not_pinepods = _("That address doesn't look like PinePods."),
    bad_answer = _("PinePods answered with something GZreader doesn't understand."),
    no_audio = _("This episode has no audio GZreader can fetch."),
    not_playable = _("This episode's audio isn't MP3 or AAC, which is what the Kindle plays."),
}
function PP.why(err)
    local busy = tostring(err):match("^http_(5%d%d)$")
    if busy then return T(_("PinePods couldn't answer just now (error %1). Try again in a moment."), busy) end
    return WHY[err] or T(_("PinePods: %1"), tostring(err))
end

---------------------------------------------------------------- connecting

--- Check the address and API key and keep them (plugin.store.pinepods):
--- true, or false and why (to show).
function PP.connect(plugin, server_input, key)
    key = tostring(key or ""):gsub("%s+", "")
    local list, bare = PP.candidates(server_input)
    if not list then return false, _("That address doesn't look right.") end
    if key == "" then return false, _("Paste an API key from PinePods (Settings → API keys).") end
    local Log = require("gzreader_log")
    local base, last
    for _i, b in ipairs(list) do
        local ok, err = PP:new({ server = b }):isPinePods()
        if ok then base = b break end
        last = err
        if err ~= "unreachable" then break end
    end
    if not base then
        Log.info("podcasts: connecting failed: no PinePods at the address")
        local Lan = require("gzreader_lan")
        if last == "unreachable" and bare and #list == 1 and not Lan.isPrivate(list[1]) then return false, Lan.noHttpsText() end
        return false, PP.why(last)
    end
    local id, err = PP:new({ server = base, key = key }):whoami()
    Log.info("podcasts: connecting to", base, id and "ok" or ("failed: " .. tostring(err)))
    if not id then return false, PP.why(err) end
    local old = type(plugin.store.pinepods) == "table" and plugin.store.pinepods or {}
    local same = old.server == base and tonumber(old.user_id) == id
    plugin.store.pinepods = { server = base, key = key, user_id = id, keep = old.keep }
    -- (another server or person: the places and lists kept were theirs)
    if not same then
        plugin.store.podcasts = nil
        pcall(function() require("gzreader_podcasts").clearCache() end)
    end
    plugin:save()
    return true
end

--- Forget the address and the key, and what was kept of the lists (episodes downloaded stay until deleted).
function PP.disconnect(plugin)
    plugin.store.pinepods = {}
    plugin.store.podcasts = nil
    plugin:save()
    pcall(function() require("gzreader_podcasts").clearCache() end)
    require("gzreader_log").info("podcasts: disconnected from PinePods")
end

return PP
