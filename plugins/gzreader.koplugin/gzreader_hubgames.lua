--[[--
Games with other people on the device hub (hub/gzhub/games.py; hub/README.md,
"The game server"). The rules of every game live here on the devices; the
hub keeps who plays, puts every move, claim and draw in one numbered list,
and owns the luck: a seed of its own for each game (`hub_seed`) and, for a
game with a deck, the shuffled deck it draws from (`draw`), which no
device sees ahead.

- `HG.request(plugin, method, path, body, cb)`: one request, in the
  background (gzreader_async.lua's queue), cb(code, data).
- `HG.watch(plugin, id, after, on_news)`: while a game screen is open, a
  request that the hub holds until something happens (or WAIT seconds),
  asked again and again, in a background process of its own so a game's
  waiting never holds up a book's sync. `on_news(data)` gets each answer
  ({ seq, turn, state, result, players, events }). `watcher:stop()`.
- `HG.people(plugin, cb)`: { [id] = name } for everyone on the hub.

Nothing of a game is logged but its number, kind and how many events came.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")

local HG = {
    WAIT = 20,         -- seconds the hub holds a watcher's request
    RETRY = 5,         -- after a failed one, the first wait before trying again (doubles to RETRY_MAX)
    RETRY_MAX = 60,
    names = {},        -- { [id] = name }, as last fetched
}

local function Hub() return require("gzreader_hub") end
local function Async() return require("gzreader_async") end

--- Joined to a hub, with Wi-Fi to reach it.
function HG.available(plugin)
    if not Hub().connected(plugin) then return false end
    return not require("gzreader_net").usb
end

--- (the request itself; in a background process, or inline in tests)
function HG.raw(server, token, method, path, body, timeout)
    local Api = require("gzreader_api")
    local code, data = Api.rawRequest(method, server .. path, { body = body, timeouts = { 10, timeout or 20 },
        headers = { ["Authorization"] = "Bearer " .. token },
        expected = { [400] = true, [401] = true, [404] = true, [409] = true } })
    if type(code) ~= "number" then return nil, "unreachable" end
    return code, type(data) == "table" and data or {}
end

--- One request to the hub in the background: cb(code, data) (code nil: unreachable).
function HG.request(plugin, method, path, body, cb)
    cb = cb or function() end
    local st = plugin.store.hub
    if not Hub().connected(plugin) then return cb(nil, "not_connected") end
    local server, token = st.server, st.token
    require("gzreader_net").run(function()
        Async().run({ hub = true }, function() return HG.raw(server, token, method, path, body) end, function(code, data)
            if code == 401 then Log.info("hub games: the hub doesn't know this device any more") end
            cb(code, data)
        end, "hub game")
    end, { reason = "a game on the hub" })
end

--- Everyone on the hub: cb(names, me) with names = { [id] = name }.
function HG.people(plugin, cb)
    HG.request(plugin, "GET", "/api/v1/people", nil, function(code, data)
        if code ~= 200 then return cb(HG.names, nil) end
        local names = {}
        for _i, p in ipairs(type(data.people) == "table" and data.people or {}) do
            if type(p) == "table" and tonumber(p.id) then names[tonumber(p.id)] = tostring(p.name or "?") end
        end
        HG.names = names
        cb(names, tonumber(data.me))
    end)
end

--- A name to show for person `id`.
function HG.name(id)
    local _ = require("gettext")
    return HG.names[tonumber(id) or -1] or _("Someone")
end

--- "Maya, Sam and Will" (`ids` without `except`).
function HG.namesOf(ids, except)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local list = {}
    for _i, id in ipairs(ids or {}) do if id ~= except then list[#list + 1] = HG.name(id) end end
    if #list == 0 then return "" end
    if #list == 1 then return list[1] end
    return T(_("%1 and %2"), table.concat(list, ", ", 1, #list - 1), list[#list])
end

---------------------------------------------------------------- watching a game

local Watcher = {}
Watcher.__index = Watcher

--- Ask once for what's new (the hub holding it up to `wait` seconds), then
--- on_news; then again, unless stopped. In tests (Async.sync) only when called.
function Watcher:tick(wait)
    if self.stopped or self.asking then return end
    local server, token, path = self.server, self.token, "/api/v1/games/" .. self.id .. "/events?after=" .. self.after
    wait = wait or HG.WAIT
    if wait > 0 then path = path .. "&wait=" .. wait end
    local function got(code, data)
        self.asking = false
        if self.stopped then return end
        if code == 200 and type(data) == "table" then
            self.failed = 0
            if tonumber(data.seq) then self.after = math.max(self.after, tonumber(data.seq)) end
            local events = type(data.events) == "table" and data.events or {}
            if #events > 0 then Log.info("hub games: game", self.id, "news:", #events, "event(s)") end
            local ok, err = pcall(self.on_news, data)
            if not ok then Log.warn("hub games: a game's news failed:", tostring(err)) end
            if data.state == "over" then return self:stop() end
            if not Async().sync then UIManager:nextTick(function() self:tick() end) end
            return
        end
        if code == 404 or code == 401 then
            Log.info("hub games: game", self.id, "is gone")
            pcall(self.on_news, { gone = true })
            return self:stop()
        end
        self.failed = (self.failed or 0) + 1
        local delay = math.min(HG.RETRY * 2 ^ (self.failed - 1), HG.RETRY_MAX)
        if not Async().sync then self.retry = UIManager:scheduleIn(delay, function() self.retry = nil; self:tick() end) end
    end
    self.asking = true
    if Async().sync then return got(HG.raw(server, token, "GET", path, nil, wait + 15)) end
    -- (a process of its own: the request queue would wait behind a held request for up to WAIT seconds)
    local ffiutil = require("ffi/util")
    local JSON = require("gzreader_json")
    local pid, fd = ffiutil.runInSubProcess(function(_pid, wfd)
        Async().lowerPriority(Async().NICE)
        local ok, code, data = pcall(HG.raw, server, token, "GET", path, nil, wait + 15)
        local text = JSON.encode({ code = ok and code or nil, data = ok and data or nil })
        ffiutil.writeToFD(wfd, text or "{}", true)
    end, true)
    if not pid then
        self.asking = false
        Log.warn("hub games: couldn't start a watcher")
        self.retry = UIManager:scheduleIn(HG.RETRY, function() self.retry = nil; self:tick() end)
        return
    end
    self.pid = pid
    local out = Async().reader(fd)
    local started = os.time()
    local function poll()
        out:drain()
        if not ffiutil.isSubProcessDone(pid) then
            if self.stopped or os.time() - started > wait + 40 then
                ffiutil.terminateSubProcess(pid)
                local function reap() if ffiutil.isSubProcessDone(pid) then out:finish() else UIManager:scheduleIn(1, reap) end end
                UIManager:scheduleIn(1, reap)
                self.pid = nil
                if not self.stopped then got(nil, "timeout") else self.asking = false end
                return
            end
            return UIManager:scheduleIn(0.5, poll)
        end
        self.pid = nil
        local res = JSON.decode(out:finish() or "") or {}
        got(res.code, res.data)
    end
    UIManager:scheduleIn(0.5, poll)
end

function Watcher:stop()
    if self.stopped then return end
    self.stopped = true
    if self.retry then UIManager:unschedule(self.retry); self.retry = nil end
    require("gzreader_net").release("hub game " .. self.id)
end

--- Watch game `id` from event `after` on: on_news(data) with each answer.
function HG.watch(plugin, id, after, on_news)
    local st = plugin.store.hub
    local w = setmetatable({ id = id, after = after or 0, on_news = on_news, server = st and st.server, token = st and st.token }, Watcher)
    if not Hub().connected(plugin) then w.stopped = true; return w end
    -- (Wi-Fi on Auto stays on while a game with people is open)
    require("gzreader_net").hold("hub game " .. id)
    if not Async().sync then
        require("gzreader_net").run(function() w:tick() end, { reason = "a game on the hub", quiet = true })
    end
    return w
end

return HG
