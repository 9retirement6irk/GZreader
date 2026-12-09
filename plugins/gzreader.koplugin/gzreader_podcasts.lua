--[[--
Podcasts from PinePods (gzreader_pinepods.lua): the Podcasts tab, and
playing an episode.

On Kindles that can play sound (gzreader_touch.lua player()). The tab lists
what PinePods has waiting (Continue listening, the queue, the latest
episodes) and your shows; an episode is downloaded to the Kindle and then
played by the music player (gzreader_music.lua), so Now playing, the quick
panel's tile, the sleep timer and the widget board all work with it. Only
one thing plays at a time.

Storage: <GZreader folder>/podcasts/<episode id>/ with the audio (01.mp3,
or 01.m4a.chunks/ for AAC), music.json (the music player's) and
episode.json (the episode as the tab lists it). An episode heard to its end
is deleted from the Kindle unless "Keep played episodes" is on.

Your place: kept on the Kindle every minute and when it pauses or stops
(plugin.store.podcasts.pos[<id>] = { s, length, at, sent, done }), and told
to PinePods when Wi-Fi is on already (pausing doesn't turn Wi-Fi on); what
couldn't be sent goes the next time the tab is refreshed. An episode starts
where the Kindle left it, or else where PinePods says you are.
]]

local InfoMessage = require("ui/widget/infomessage")
local JSON = require("gzreader_json")
local Log = require("gzreader_log")
local Menu = require("ui/widget/menu")
local UIManager = require("ui/uimanager")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = ffiutil.template

local function PP() return require("gzreader_pinepods") end
local function Music() return require("gzreader_music") end
local function Async() return require("gzreader_async") end
local function Net() return require("gzreader_net") end

local Pod = {
    TAB_ID = "ct_podcasts",
    STORE = ".podcasts",
    SAVE_EVERY = 60,   -- seconds between writing down the place while it plays
    PLACES = 200,      -- places kept (the oldest go)
    BACK = 15, AHEAD = 30, -- seconds the widget's keys skip
    ENDED = 60,        -- within this many seconds of the end: heard
}
Pod.__index = Pod

local here = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"
Pod.ICON = here .. "/icons/podcasts/episode.svg"

local function info(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

function Pod.client(plugin) return PP().client(plugin) end

--- Can this Kindle play them?
function Pod.available()
    local ok, can = pcall(function() return require("gzreader_touch").player() end)
    return ok and can and true or false
end

--- No Wi-Fi to reach PinePods with (a Kindle 2 or DX, or syncing through a computer).
function Pod.noWifi()
    if Net().usb then return true end
    local ok, Usb = pcall(require, "gzreader_usbsync")
    return ok and Usb.noWifi() or false
end

---------------------------------------------------------------- the tab bar

function Pod.tabShown() return require("gzreader_tabs").shown(Pod.TAB_ID) end

function Pod.setTabShown(on)
    return require("gzreader_tabs").setShown(Pod.TAB_ID, on, Pod.tabEntry(), info)
end

--- The tab's entry in ZenOS's tab list (config/defaults.lua has the same).
function Pod.tabEntry()
    return { id = Pod.TAB_ID, type = "action", action = { gzreader_podcasts = true }, label = "Podcasts", icon = "tab_podcasts" }
end

---------------------------------------------------------------- what's kept of the lists

function Pod.cacheDir() return require("datastorage"):getDataDir() .. "/cache/gzreader-podcasts" end

local function readJson(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local raw = f:read("*a")
    f:close()
    local ok, data = pcall(JSON.decode, raw)
    return ok and type(data) == "table" and data or nil
end

local function writeJson(path, t)
    local ok, raw = pcall(JSON.encode, t)
    if not ok then return false end
    local f = io.open(path .. ".tmp", "wb")
    if not f then return false end
    f:write(raw)
    f:close()
    return os.rename(path .. ".tmp", path) and true or false
end

--- The lists as last fetched: { at, shows, continue, latest, queue }, or nil.
function Pod.loadLists()
    local t = readJson(Pod.cacheDir() .. "/lists.json")
    if not t then return nil end
    for _i, k in ipairs({ "shows", "continue", "latest", "queue" }) do if type(t[k]) ~= "table" then t[k] = {} end end
    return t
end

function Pod.saveLists(lists)
    local dir = Pod.cacheDir()
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local copy = { at = lists.at }
    for _i, k in ipairs({ "shows", "continue", "latest", "queue" }) do copy[k] = JSON.list(lists[k] or {}) end
    return writeJson(dir .. "/lists.json", copy)
end

function Pod.clearCache()
    os.remove(Pod.cacheDir() .. "/lists.json")
end

---------------------------------------------------------------- episodes on the Kindle

function Pod.root(plugin) return require("gzreader_places").podcasts(plugin:libraryDir() .. "/" .. Pod.STORE) end

function Pod.dirFor(plugin, id) return Pod.root(plugin) .. "/" .. tostring(math.floor(tonumber(id) or 0)) end

--- The music player's collection for an episode that's on the Kindle, or nil.
function Pod.kept(plugin, id)
    local c = Music().load(Pod.dirFor(plugin, id))
    if c and c.tracks[1] and Music().trackReady(c, c.tracks[1]) then return c end
    return nil
end

--- Is it coming just now?
function Pod.coming(plugin, id) return Music().downloads[Pod.dirFor(plugin, id)] ~= nil end

--- The episodes on the Kindle, newest download first.
function Pod.downloaded(plugin)
    local root = Pod.root(plugin)
    local out = {}
    if lfs.attributes(root, "mode") ~= "directory" then return out end
    for name in lfs.dir(root) do
        if name:match("^%d+$") and Pod.kept(plugin, name) then
            local ep = readJson(root .. "/" .. name .. "/episode.json")
            if ep and tonumber(ep.id) then
                ep.got = lfs.attributes(root .. "/" .. name .. "/episode.json", "modification") or 0
                out[#out + 1] = ep
            end
        end
    end
    table.sort(out, function(a, b) return a.got > b.got end)
    return out
end

--- Delete an episode from the Kindle (only ever inside the podcasts folder).
function Pod.delete(plugin, id)
    local dir = Pod.dirFor(plugin, id)
    local cur = Music().current
    if cur and cur.collection_dir == dir then cur:stop() end
    Music().stop(dir)
    if not dir:match("/%d+$") or dir:sub(1, #Pod.root(plugin) + 1) ~= Pod.root(plugin) .. "/" then return false end
    if lfs.attributes(dir, "mode") ~= "directory" then return false end
    pcall(ffiutil.purgeDir, dir)
    Log.info("podcasts: an episode deleted from the Kindle")
    return true
end

---------------------------------------------------------------- your place

local function places(plugin)
    local st = plugin.store
    st.podcasts = type(st.podcasts) == "table" and st.podcasts or {}
    st.podcasts.pos = type(st.podcasts.pos) == "table" and st.podcasts.pos or {}
    return st.podcasts.pos
end

--- Where to start episode `ep` (seconds): where the Kindle left it, else
--- where PinePods says; from the start when it was heard to its end.
function Pod.place(plugin, ep)
    local kept = places(plugin)[tostring(ep.id)]
    if type(kept) == "table" then
        if kept.done then return 0 end
        return math.max(0, tonumber(kept.s) or 0)
    end
    if ep.done then return 0 end
    local heard = tonumber(ep.heard) or 0
    -- (PinePods has it at its end without calling it played: from the start)
    if ep.length and heard >= ep.length - Pod.ENDED then return 0 end
    return heard
end

--- Is the episode heard (here or at PinePods)?
function Pod.isDone(plugin, ep)
    local kept = places(plugin)[tostring(ep.id)]
    if type(kept) == "table" then return kept.done == true end
    return ep.done == true
end

--- Write a place down: `s` seconds into episode `id` of `length`; done: heard to its end.
function Pod.keepPlace(plugin, id, s, length, done)
    local pos = places(plugin)
    local key = tostring(id)
    local old = type(pos[key]) == "table" and pos[key] or {}
    pos[key] = { s = math.floor(math.max(0, tonumber(s) or 0)), length = tonumber(length) or old.length, at = os.time(), done = done or nil }
    -- (no more than Pod.PLACES kept: the oldest go, never one still to send)
    local keys = {}
    for k in pairs(pos) do keys[#keys + 1] = k end
    if #keys > Pod.PLACES then
        table.sort(keys, function(a, b) return (tonumber(pos[a].at) or 0) < (tonumber(pos[b].at) or 0) end)
        for i = 1, #keys - Pod.PLACES do if pos[keys[i]].sent then pos[keys[i]] = nil end end
    end
    return pos[key]
end

--- Tell PinePods the places it hasn't heard of. Only with Wi-Fi on already
--- unless `asked` (the tab's Refresh, which has turned it on).
function Pod.flush(plugin, asked)
    local client = Pod.client(plugin)
    if not client:isConnected() or Pod.noWifi() or Pod.flushing then return false end
    local todo = {}
    for key, p in pairs(places(plugin)) do
        if type(p) == "table" and not p.sent and tonumber(key) then
            todo[#todo + 1] = { id = tonumber(key), s = p.s, length = p.length, done = p.done == true, at = p.at }
        end
    end
    if #todo == 0 then return false end
    if not asked then
        local ok, on = pcall(function() return Net().connected() end)
        if not (ok and on) then return false end
    end
    Pod.flushing = true
    Async().run(nil, function()
        local sent = {}
        for _i, p in ipairs(todo) do
            local ok
            if p.done then ok = client:finished(p.id) else ok = client:heard(p.id, p.s, p.length) end
            if ok then sent[#sent + 1] = p.id end
        end
        return sent
    end, function(sent)
        Pod.flushing = nil
        local pos = places(plugin)
        local n = 0
        for _i, id in ipairs(type(sent) == "table" and sent or {}) do
            local p = pos[tostring(id)]
            -- (moved on meanwhile: that newer place still has to go)
            for _j, t in ipairs(todo) do
                if t.id == id and type(p) == "table" and p.at == t.at then p.sent = true; n = n + 1 end
            end
        end
        if n > 0 then pcall(plugin.save, plugin) end
        Log.info("podcasts: places told to PinePods:", n, "of", #todo)
    end, "podcast places")
    return true
end

---------------------------------------------------------------- playing

--- The episode the music player has, when it's a podcast: the player, the episode.
function Pod.current()
    local p = Music().current
    if p and p.c and p.c.kind == "podcast" and type(p.c.podcast) == "table" then return p, p.c.podcast end
    return nil
end

--- Was the episode heard to its end, `s` seconds in? (The player also "finishes" one that never arrived.)
function Pod.reachedEnd(ep, s)
    s = tonumber(s) or 0
    if ep.length then return s >= ep.length - Pod.ENDED end
    return s > Pod.ENDED
end

local function hooks(plugin, c, ep)
    c.podcast = ep
    local last_save = os.time()
    c.on_tick = function(_p, ms)
        local s = math.floor((tonumber(ms) or 0) / 1000)
        if s <= 0 then return end
        Pod.keepPlace(plugin, ep.id, s, ep.length)
        if os.time() - last_save >= Pod.SAVE_EVERY then
            last_save = os.time()
            pcall(plugin.save, plugin)
        end
    end
    c.on_finish = function()
        local kept = places(plugin)[tostring(ep.id)]
        if not Pod.reachedEnd(ep, kept and kept.s) then return end
        Pod.keepPlace(plugin, ep.id, ep.length or (kept and kept.s) or 0, ep.length, true)
        pcall(plugin.save, plugin)
        Log.info("podcasts: an episode heard to its end")
        -- (off the Kindle once the player has let go of it, unless kept)
        if not (type(plugin.store.pinepods) == "table" and plugin.store.pinepods.keep) then
            UIManager:nextTick(function()
                Pod.delete(plugin, ep.id)
                if Pod.instance and not Pod.instance.closed then Pod.instance:redraw(true) end
            end)
        end
    end
end

--- The music player told its listeners something changed (play, pause, stop, a skip).
function Pod.onPlayer(p)
    if not (p and p.c and p.c.kind == "podcast" and type(p.c.podcast) == "table" and p.plugin) then return end
    local plugin, ep = p.plugin, p.c.podcast
    local kept = places(plugin)[tostring(ep.id)]
    if (p.playing or p.paused) and not p.waiting and not (kept and kept.done) then
        local ok, ms = pcall(p.position, p)
        if ok and tonumber(ms) and ms > 0 then Pod.keepPlace(plugin, ep.id, ms / 1000, ep.length) end
    end
    if not p.playing then
        pcall(plugin.save, plugin)
        Pod.flush(plugin)
    end
    if Pod.instance and not Pod.instance.closed then Pod.instance:redraw(true) end
end

--- Start an episode that's on the Kindle (or on its way: it starts when it's here).
--- from_start: not where you were. The player, or nil.
function Pod.start(plugin, ep, from_start)
    local M = Music()
    local c = M.load(Pod.dirFor(plugin, ep.id))
    if not c then return nil end
    hooks(plugin, c, ep)
    M.listeners.podcasts = Pod.onPlayer
    local p = M.Player:new(plugin, c, 1, false)
    p["repeat"] = "off"
    local s = from_start and 0 or Pod.place(plugin, ep)
    p.pos = s * 1000
    if from_start then places(plugin)[tostring(ep.id)] = nil end
    if not p:play() then return nil end
    Log.info("podcasts: playing an episode", s > 0 and "from where it was left" or "from the start")
    -- (PinePods' history, when Wi-Fi is on already)
    local client = Pod.client(plugin)
    local ok, on = pcall(function() return Net().connected() end)
    if ok and on and client:isConnected() then
        Async().run(nil, function() return client:started(ep.id, s) end, function() end, "podcast started")
    end
    return p
end

--- Bring an episode to the Kindle. opts.on_done(ok, why). The download's state, or nil.
function Pod.fetch(plugin, ep, opts)
    opts = opts or {}
    local client = Pod.client(plugin)
    local dir = Pod.dirFor(plugin, ep.id)
    local key = tostring(ep.id)
    local c = { kind = "podcast", key = key, title = ep.title, artist = ep.show,
        tracks = { { key = key, title = ep.title, artist = ep.show, album = ep.show, duration = ep.length and ep.length * 1000 or nil } } }
    local st = Music().download(plugin, c, {
        dir = dir,
        fetch = function(_t, base) return client:fetchAudio(ep, base) end,
        ext = function() return (PP().extOf(ep.url)) end,
        on_done = function(ok, why)
            Log.info("podcasts: an episode's download", ok and "finished" or ("failed: " .. tostring(why)))
            if opts.on_done then opts.on_done(ok, why) end
            if Pod.instance and not Pod.instance.closed then Pod.instance:redraw(true) end
        end,
    })
    local copy = {}
    for k, v in pairs(ep) do if type(v) ~= "function" and type(v) ~= "table" then copy[k] = v end end
    writeJson(dir .. "/episode.json", copy)
    -- its picture, for Now playing (small, beside the download)
    local art = ep.art
    if art and art:match("^https?://") and lfs.attributes(dir .. "/cover.jpg", "mode") ~= "file" then
        Async().run(nil, function()
            local fh = io.open(dir .. "/cover.part", "wb")
            if not fh then return false end
            local code = require("gzreader_api").rawRequest("GET", art, { headers = { ["Accept"] = "*/*" }, sink = require("ltn12").sink.file(fh),
                timeouts = { 10, 40 }, log_url = (art:gsub("[?#].*$", "")) })
            if code == 200 and (lfs.attributes(dir .. "/cover.part", "size") or 0) > 0 then
                return os.rename(dir .. "/cover.part", dir .. "/cover.jpg") and true or false
            end
            os.remove(dir .. "/cover.part")
            return false
        end, function() end, "podcast cover")
    end
    return st
end

--- Play an episode: from the Kindle when it's here, otherwise downloaded
--- first (Wi-Fi turned on for it) and started when it has come.
function Pod.play(plugin, ep, from_start)
    if ep.video then return info(_("This episode is a video: GZreader plays audio only."), 4) end
    if Pod.kept(plugin, ep.id) or Pod.coming(plugin, ep.id) then return Pod.start(plugin, ep, from_start) end
    if Pod.noWifi() then return info(_("This episode isn't on the Kindle, and there's no Wi-Fi here to fetch it with."), 4) end
    if not PP():new(plugin.store.pinepods):audio(ep) then return info(PP().why("no_audio"), 4) end
    Net().run(function()
        Pod.fetch(plugin, ep, { on_done = function(ok, why)
            if not ok and why ~= "stopped" then info(PP().why(tostring(why))) end
        end })
        info(T(_("Downloading “%1”. It starts when it's here; you can read meanwhile."), ep.title), 4)
        Pod.start(plugin, ep, from_start)
    end, { reason = "PinePods" })
end

--- Download without playing.
function Pod.download(plugin, ep)
    if ep.video then return info(_("This episode is a video: GZreader plays audio only."), 4) end
    if Pod.kept(plugin, ep.id) or Pod.coming(plugin, ep.id) then return end
    Net().run(function()
        Pod.fetch(plugin, ep, { on_done = function(ok, why)
            if not ok and why ~= "stopped" then info(PP().why(tostring(why))) end
        end })
        if Pod.instance and not Pod.instance.closed then Pod.instance:redraw(true) end
    end, { reason = "PinePods" })
end

--- Mark as played: here, and at PinePods when it can be reached.
function Pod.markDone(plugin, ep)
    local p, cur = Pod.current()
    if p and cur.id == ep.id then p:stop() end
    Pod.keepPlace(plugin, ep.id, ep.length or 0, ep.length, true)
    pcall(plugin.save, plugin)
    Pod.flush(plugin)
end

---------------------------------------------------------------- the widget board's card

--- What the widget board's Podcasts card shows: { ep, playing, paused, s (seconds in), now (it's in the player) }, or nil
--- with nothing to offer: the episode in the player; else the one last listened to that isn't finished; else the first
--- of Continue listening, the queue, the latest.
function Pod.now(plugin)
    local p, ep = Pod.current()
    if p then
        local ok, ms = pcall(p.position, p)
        return { ep = ep, now = true, playing = p.playing == true, paused = p.paused == true, s = ok and tonumber(ms) and ms / 1000 or 0 }
    end
    local lists = Pod.loadLists() or { continue = {}, queue = {}, latest = {} }
    local by_id = {}
    for _i, k in ipairs({ "continue", "queue", "latest" }) do
        for _j, e in ipairs(lists[k]) do by_id[tostring(e.id)] = by_id[tostring(e.id)] or e end
    end
    for _i, e in ipairs(Pod.downloaded(plugin)) do by_id[tostring(e.id)] = by_id[tostring(e.id)] or e end
    local best, best_at
    for key, pl in pairs(places(plugin)) do
        if type(pl) == "table" and not pl.done and by_id[key] and (tonumber(pl.at) or 0) > (best_at or -1) then best, best_at = by_id[key], tonumber(pl.at) or 0 end
    end
    if not best then
        for _i, k in ipairs({ "continue", "queue", "latest" }) do
            for _j, e in ipairs(lists[k]) do
                if not best and not e.video and not Pod.isDone(plugin, e) then best = e end
            end
        end
    end
    if not best then return nil end
    return { ep = best, now = false, playing = false, paused = false, s = Pod.place(plugin, best) }
end

--- "23 min left", or the length when it hasn't been started; nil when neither is known.
function Pod.leftText(ep, s)
    if not ep.length then return nil end
    s = tonumber(s) or 0
    if s <= 0 then return PP().lengthText(ep.length) end
    local left = math.max(0, ep.length - s)
    if left < 60 then return _("under a minute left") end
    return T(_("%1 left"), PP().lengthText(left))
end

---------------------------------------------------------------- the lists

function Pod.new(plugin)
    return setmetatable({ plugin = plugin, view = { kind = "root" } }, Pod)
end

local function ago(at)
    if not at then return nil end
    local m = math.floor((os.time() - at) / 60)
    if m < 1 then return _("just now") end
    if m < 60 then return T(_("%1 min ago"), m) end
    if m < 24 * 60 then return os.date("%H:%M", at) end
    return os.date("%d %b", at)
end

--- What an episode's row says at its right: playing, coming, how much is left, or its length and date.
function Pod:episodeNote(ep)
    local plugin = self.plugin
    local p, cur = Pod.current()
    if p and cur.id == ep.id then return p.waiting and _("downloading…") or (p.playing and _("playing") or _("paused")) end
    if Pod.coming(plugin, ep.id) then return _("downloading…") end
    if Pod.isDone(plugin, ep) then return _("played") end
    local s = Pod.place(plugin, ep)
    if s > 0 and ep.length then return Pod.leftText(ep, s) end
    local parts = {}
    parts[#parts + 1] = PP().lengthText(ep.length)
    parts[#parts + 1] = PP().dateText(ep.date)
    return table.concat(parts, " · ")
end

function Pod:episodeRow(ep, with_show)
    local here_now = Pod.kept(self.plugin, ep.id) ~= nil
    return { text = (with_show and ep.show) and (ep.title .. " — " .. ep.show) or ep.title, mandatory = self:episodeNote(ep),
        gz_icon = here_now and "download" or Pod.ICON, gz_episode = ep.id, dim = ep.video or nil, keep_menu_open = true,
        callback = function() self:openEpisode(ep) end }
end

function Pod:updatedText()
    if self.fetching then return _("updating…") end
    if self.err and not self.lists then return _("couldn't update") end
    return self.lists and ago(self.lists.at) or ""
end

--- The rows of the view that's showing.
function Pod:items()
    local plugin = self.plugin
    local Rows = require("gzreader_rows")
    if not Pod.available() then
        return Rows.mark({ Rows.about(_("No sound on this Kindle"), _("Podcasts need a Kindle that can play sound: a speaker, a headphone jack, or Bluetooth audio.")) })
    end
    local connected = Pod.client(plugin):isConnected()
    local view = self.view
    local items = {}
    local function back() items[#items + 1] = { text = _("‹ Back"), gz_back = true, gz_no_arrow = true, keep_menu_open = true, callback = function() self:go({ kind = "root" }) end } end
    local function list(eps, with_show, empty)
        for _i, e in ipairs(eps) do items[#items + 1] = self:episodeRow(e, with_show) end
        if #eps == 0 then items[#items + 1] = { text = empty, select_enabled = false, dim = true } end
    end
    if view.kind == "downloaded" then
        back()
        list(Pod.downloaded(plugin), true, _("No episodes on the Kindle. Play or download one and it's kept here until it's played."))
        return Rows.mark(items)
    end
    if not connected then
        local down = Pod.downloaded(plugin)
        local rows = Pod.connectItems(plugin, function() self:reload() end)
        if #down > 0 then
            table.insert(rows, 1, { text = _("On this Kindle"), mandatory = tostring(#down), gz_icon = "download", keep_menu_open = true,
                callback = function() self:go({ kind = "downloaded" }) end })
        end
        return Rows.mark(rows)
    end
    local lists = self.lists
    if view.kind == "continue" or view.kind == "queue" or view.kind == "latest" then
        back()
        list(lists and lists[view.kind] or {}, true, view.kind == "queue" and _("The queue is empty. Episodes are queued in PinePods.")
            or (view.kind == "continue" and _("Nothing started and unfinished.") or _("No new episodes.")))
        return Rows.mark(items)
    end
    if view.kind == "show" then
        back()
        local got = view.episodes
        if not got then
            items[#items + 1] = { text = view.err and PP().why(view.err) or _("Loading…"), select_enabled = false, dim = true }
            return Rows.mark(items)
        end
        list(got.items, false, _("This show has no episodes."))
        if #got.items < (got.total or 0) then
            items[#items + 1] = { text = _("More episodes"), gz_icon = "download", gz_more = true, keep_menu_open = true,
                mandatory = view.more and _("loading…") or T(_("%1 of %2"), #got.items, got.total),
                callback = function() self:moreEpisodes() end }
        end
        return Rows.mark(items)
    end
    -- the first page
    items[#items + 1] = { text = _("Refresh"), gz_icon = Rows.FILE.sync, mandatory = self:updatedText(), gz_no_arrow = true, gz_podcasts = "refresh",
        keep_menu_open = true, callback = function() self:refresh(true) end }
    local p, cur = Pod.current()
    if p then
        items[#items + 1] = { text = T(_("Now playing: %1"), cur.title), mandatory = self:episodeNote(cur), gz_icon = Rows.FILE.music, gz_podcasts = "now",
            keep_menu_open = true, callback = function() require("gzreader_musictab").open(plugin) end }
    end
    if not lists then
        items[#items + 1] = { text = self.err and PP().why(self.err) or (Pod.noWifi() and _("No Wi-Fi here: only the episodes on this Kindle.") or _("Loading…")),
            select_enabled = false, dim = true }
    else
        local function section(kind, label)
            items[#items + 1] = { text = label, mandatory = tostring(#lists[kind]), gz_podcasts = kind, keep_menu_open = true,
                gz_icon = kind == "continue" and "history" or (kind == "queue" and "sort" or "label"),
                callback = function() self:go({ kind = kind }) end }
        end
        section("continue", _("Continue listening"))
        section("queue", _("Queue"))
        section("latest", _("Latest episodes"))
    end
    local down = Pod.downloaded(plugin)
    items[#items + 1] = { text = _("On this Kindle"), mandatory = tostring(#down), gz_icon = "download", gz_podcasts = "downloaded", keep_menu_open = true,
        callback = function() self:go({ kind = "downloaded" }) end }
    for _i, s in ipairs(lists and lists.shows or {}) do
        items[#items + 1] = { text = s.name, mandatory = (s.unheard and s.unheard > 0) and T(_("%1 new"), s.unheard) or (s.count and tostring(s.count) or nil),
            gz_icon = Pod.ICON, gz_show = s.id, dim = s.video or nil, keep_menu_open = true, callback = function() self:openShow(s) end }
    end
    if lists and #lists.shows == 0 then
        items[#items + 1] = { text = _("No shows yet. Subscribe to some in PinePods."), select_enabled = false, dim = true }
    end
    if self.err and lists then items[#items + 1] = { text = PP().why(self.err), select_enabled = false, dim = true } end
    return Rows.mark(items)
end

function Pod:title()
    local v = self.view
    if v.kind == "show" then return v.show.name end
    if v.kind == "continue" then return _("Continue listening") end
    if v.kind == "queue" then return _("Queue") end
    if v.kind == "latest" then return _("Latest episodes") end
    if v.kind == "downloaded" then return _("On this Kindle") end
    return _("Podcasts")
end

--- Draw the list again; keep_page: on the page it's on.
function Pod:redraw(keep_page)
    if self.closed or not self.menu then return end
    self.menu:switchItemTable(self:title(), self:items(), keep_page and -1 or nil)
end

function Pod:go(view)
    self.view = view
    self:redraw()
end

--- After connecting or disconnecting: from the start.
function Pod:reload()
    if self.closed or not self.menu then return end
    self.err, self.view = nil, { kind = "root" }
    local connected = Pod.client(self.plugin):isConnected()
    self.lists = connected and Pod.loadLists() or nil
    self:redraw()
    if connected and not Pod.noWifi() then self:refresh(true) end
end

--- Fetch the lists. asked: you asked (Wi-Fi may be turned on); otherwise only when it's on.
function Pod:refresh(asked)
    if self.fetching or self.closed then return end
    local plugin = self.plugin
    local client = Pod.client(plugin)
    if not client:isConnected() or Pod.noWifi() then return end
    Net().run(function()
        if self.fetching or self.closed then return end
        self.fetching = true
        if asked then self:redraw(true) end
        Pod.flush(plugin, true)
        Async().run(nil, function() return client:everything() end, function(lists, err)
            self.fetching = false
            if type(lists) == "table" then
                lists.at = os.time()
                self.lists, self.err = lists, nil
                Pod.saveLists(lists)
                Log.info("podcasts: lists fetched:", #(lists.shows or {}), "shows,", #(lists.continue or {}), "to continue,", #(lists.queue or {}), "queued,",
                    #(lists.latest or {}), "latest")
                pcall(function() require("gzreader_homeboard").again() end)
            else
                self.err = err
                Log.warn("podcasts: couldn't update:", tostring(err))
            end
            self:redraw(true)
        end, "podcasts")
    end, { reason = "PinePods", quiet = not asked })
end

function Pod:openShow(show)
    if show.video then return info(_("This show is video: GZreader plays audio only."), 4) end
    local view = { kind = "show", show = show }
    self:go(view)
    local client = Pod.client(self.plugin)
    Net().run(function()
        Async().run(nil, function() return client:showEpisodes(show, 0) end, function(got, err)
            if self.closed or self.view ~= view then return end
            view.episodes, view.err = type(got) == "table" and got or nil, err
            if err then Log.warn("podcasts: couldn't list a show's episodes:", tostring(err)) end
            self:redraw()
        end, "podcast episodes")
    end, { reason = "PinePods" })
end

function Pod:moreEpisodes()
    local view = self.view
    local got = view.episodes
    if view.kind ~= "show" or not got or view.more then return end
    local client = Pod.client(self.plugin)
    Net().run(function()
        view.more = true
        self:redraw(true)
        Async().run(nil, function() return client:showEpisodes(view.show, #got.items) end, function(more, err)
            view.more = nil
            if self.closed or self.view ~= view then return end
            if type(more) == "table" then
                local seen = {}
                for _i, e in ipairs(got.items) do seen[e.id] = true end
                for _i, e in ipairs(more.items) do if not seen[e.id] then got.items[#got.items + 1] = e end end
                got.total = more.total or got.total
                -- (nothing new came: no more to ask for)
                if #more.items == 0 then got.total = #got.items end
            else
                info(PP().why(err), 4)
            end
            self:redraw(true)
        end, "podcast episodes")
    end, { reason = "PinePods" })
end

--- An episode's box: what it is, and Play, Download, Mark as played, Delete.
function Pod:openEpisode(ep)
    local plugin = self.plugin
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    local function close() UIManager:close(d) end
    local function after() if not self.closed then self:redraw(true) end end
    local kept = Pod.kept(plugin, ep.id) ~= nil
    local coming = Pod.coming(plugin, ep.id)
    local s = Pod.place(plugin, ep)
    local p, cur = Pod.current()
    local is_cur = p and cur.id == ep.id
    local buttons = {}
    if ep.video then
        buttons[#buttons + 1] = { { text = _("A video: GZreader plays audio only"), enabled = false } }
    elseif is_cur then
        buttons[#buttons + 1] = { { text = p.playing and _("Pause") or _("Play"), callback = function() close(); p:toggle(); after() end } }
        buttons[#buttons + 1] = { { text = _("Now playing"), callback = function() close(); require("gzreader_musictab").open(plugin) end } }
    else
        buttons[#buttons + 1] = { { text = s > 0 and T(_("Play from %1"), require("gzreader_audiobook").fmt(s * 1000)) or _("Play"),
            callback = function() close(); Pod.play(plugin, ep); after() end } }
        if s > 0 then
            buttons[#buttons + 1] = { { text = _("Play from the start"), callback = function() close(); Pod.play(plugin, ep, true); after() end } }
        end
        if not kept and not coming then
            buttons[#buttons + 1] = { { text = _("Download"), callback = function() close(); Pod.download(plugin, ep); after() end } }
        end
    end
    if coming then
        buttons[#buttons + 1] = { { text = _("Stop downloading"), callback = function() close(); Music().stop(Pod.dirFor(plugin, ep.id)); after() end } }
    elseif kept then
        buttons[#buttons + 1] = { { text = _("Delete from this Kindle"), callback = function() close(); Pod.delete(plugin, ep.id); after() end } }
    end
    if not Pod.isDone(plugin, ep) then
        buttons[#buttons + 1] = { { text = _("Mark as played"), callback = function() close(); Pod.markDone(plugin, ep); after() end } }
    end
    buttons[#buttons + 1] = { { text = _("Close"), id = "close", callback = close } }
    local lines = { ep.title }
    local sub = {}
    sub[#sub + 1] = ep.show
    sub[#sub + 1] = PP().dateText(ep.date)
    sub[#sub + 1] = PP().lengthText(ep.length)
    if #sub > 0 then lines[#lines + 1] = table.concat(sub, " · ") end
    if ep.about and ep.about ~= "" then lines[#lines + 1] = "\n" .. ep.about end
    d = ButtonDialog:new{ title = table.concat(lines, "\n"), title_align = "left", buttons = buttons }
    UIManager:show(d)
    return d
end

---------------------------------------------------------------- the tab

--- The Podcasts tab (ZenOS's tab bar).
function Pod.show(plugin)
    pcall(function() require("gzreader_tabs").closeOthers(Pod.TAB_ID) end)
    local self = Pod.new(plugin)
    local connected = Pod.client(plugin):isConnected()
    self.lists = connected and Pod.loadLists() or nil
    Music().listeners.podcasts = Pod.onPlayer
    local over_name, nav_id = require("gzreader_tabs").frame(Pod.TAB_ID)
    self.menu = Menu:new{
        title = _("Podcasts"), item_table = self:items(), covers_fullscreen = true, is_borderless = true,
        is_popout = false, title_bar_fm_style = true,
        name = over_name, _gz_navbar_tab_id = nav_id,
        onMenuSelect = function(_m, item) if item.callback then item.callback() end return true end,
    }
    self.menu._gz_navbar_tab_id = Pod.TAB_ID
    self.menu.key_events = self.menu.key_events or {}
    self.menu.key_events.LeftButtonTap = nil
    pcall(require("gzreader_tabs").decorate, self.menu, _("Podcasts"))
    require("gzreader_rows").apply(self.menu)
    -- Alt + Q, W, E… switch the bottom tabs (as in the other tabs)
    local digits = { "1", "2", "3", "4", "5", "6", "7", "8", "9" }
    local row = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O" }
    self.menu.key_events.GzTabKey = { { digits }, { "Alt", digits }, { "Alt", row } }
    self.menu.onGzTabKey = function(menu, _args, key)
        UIManager:close(menu)
        UIManager:nextTick(function()
            local FileManager = require("apps/filemanager/filemanager")
            local fc = FileManager.instance and FileManager.instance.file_chooser
            if fc and fc.onKeyPress then fc:onKeyPress(key) end
        end)
        return true
    end
    local orig_close = self.menu.onCloseWidget
    self.menu.onCloseWidget = function(m, ...)
        self.closed = true
        if Pod.instance == self then Pod.instance = nil end
        if orig_close then return orig_close(m, ...) end
    end
    Pod.instance = self
    UIManager:show(self.menu)
    -- (nothing kept yet: fetched now, Wi-Fi turned on for it; otherwise only when Wi-Fi is on)
    if connected and Pod.available() and not Pod.noWifi() then self:refresh(self.lists == nil) end
    return self
end

---------------------------------------------------------------- connecting

--- How to connect (in the tab and in Settings). after() once connected.
function Pod.connectItems(plugin, after)
    local Rows = require("gzreader_rows")
    return Rows.mark({
        { text = _("Connect with QR code"), gz_icon = "send", callback = function() Pod.qrConnect(plugin, after) end },
        { text = _("Connect by typing"), gz_icon = "keyboard", callback = function() Pod.typeConnect(plugin, after) end },
        Rows.about(_("About PinePods"), _("The Podcasts tab plays the shows of your PinePods (pinepods.online), a podcast server you host yourself: what you were listening to, your queue, the latest episodes and each show's list. An episode is downloaded to the Kindle and played from there, and PinePods is told how far you got. It asks for PinePods' address and an API key (PinePods: Settings → API keys).")),
    })
end

function Pod.qrConnect(plugin, after)
    Net().run(function()
        require("gzreader_phone").open(plugin, { section = "podcasts", on_close = function(changes)
            if changes.podcasts and Pod.client(plugin):isConnected() and after then after() end
        end })
    end, { reason = "connecting to PinePods" })
end

--- Address and API key typed on the Kindle.
function Pod.typeConnect(plugin, after)
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local d
    d = MultiInputDialog:new{
        title = _("Connect to PinePods"),
        fields = {
            { description = _("PinePods address"), text = Pod.client(plugin).store.server or "", hint = "pinepods.example.com" },
            { description = _("API key"), text = "", hint = _("Settings → API keys in PinePods"), text_type = "password" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                Net().run(function()
                    local ok, err = PP().connect(plugin, f[1], f[2])
                    if ok then
                        info(_("Connected to PinePods."), 3)
                        if after then after() end
                    else
                        info(err)
                    end
                end, { reason = "connecting to PinePods" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

---------------------------------------------------------------- Settings

--- Settings → Accounts and services → Podcasts.
function Pod.settingsItems(plugin)
    local function closeTouchMenu(tm) if tm and tm.closeMenu then pcall(tm.closeMenu, tm) end end
    local function refreshTab()
        if Pod.instance and not Pod.instance.closed then Pod.instance:reload() end
    end
    local items = {}
    local client = Pod.client(plugin)
    local is_connected = client:isConnected()
    if is_connected then
        items[#items + 1] = {
            text_func = function() return T(_("Connected: %1"), (tostring(Pod.client(plugin).store.server or ""):gsub("^https?://", ""))) end,
            enabled = false, separator = true,
        }
    else
        for _i, it in ipairs(Pod.connectItems(plugin, refreshTab)) do
            local cb = it.callback
            it.callback = function(tm) closeTouchMenu(tm); cb() end
            items[#items + 1] = it
        end
        items[#items].separator = true
    end
    items[#items + 1] = {
        text = _("Podcasts tab"), icon_file = Pod.ICON,
        help_text = _("Its own tab in the tab bar, with your PinePods shows. It can also be turned on or moved in Settings → Home and tabs → Tab bar → Tabs."),
        checked_func = Pod.tabShown,
        callback = function() Pod.setTabShown(not Pod.tabShown()) end,
    }
    items[#items + 1] = {
        text = _("Keep played episodes"),
        help_text = _("Off: an episode heard to its end is deleted from the Kindle. On: it stays until you delete it (Podcasts → On this Kindle)."),
        checked_func = function() return Pod.client(plugin).store.keep == true end,
        callback = function()
            local st = Pod.client(plugin).store
            st.keep = not st.keep or nil
            plugin:save()
        end,
    }
    if is_connected then
        items[#items + 1] = {
            text = _("Disconnect"),
            keep_menu_open = true,
            callback = function(tm)
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = _("Disconnect from PinePods? Its address and API key are removed from the Kindle (the key still works until you delete it in PinePods: Settings → API keys). Episodes on the Kindle stay."),
                    ok_text = _("Disconnect"),
                    ok_callback = function()
                        PP().disconnect(plugin)
                        closeTouchMenu(tm)
                        refreshTab()
                    end,
                })
            end,
        }
    end
    return items
end

return Pod
