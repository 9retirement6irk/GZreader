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
- After the end, a watcher with `follow` set has the hub hold a finished
  game's request till a game is made after it (`next`: playing again,
  gzreader_gameagain.lua).
- Rooms (a game's room module: KIND, setup(), new(game, me, kept),
  kept(plugin), keep(plugin, room)): `HG.start`, `HG.open`, `HG.choices`,
  `HG.choose` (the rooms going and Start a room), `HG.whyText`.

- Guests: `HG.guest(plugin)` is the name of the friend this device was handed
  to (Hand this Kindle to a friend…), or nil. While it's set, every game
  request says so (X-GZ-Guest) and the hub lets the friend play as a player
  of their own, so two devices signed in as one person can play each other.
  A guest's game kept for later is this device's own (`HG.roomStore`), not
  the person's board that their devices share, and a guest's win isn't put
  in the person's history.

Nothing of a game is logged but its number, kind and how many events came
(not a guest's name).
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

--- The friend this device is handed to, playing as a guest; nil: its person plays.
function HG.guest(plugin)
    local st = type(plugin.store.hub) == "table" and plugin.store.hub or nil
    local name = st and st.guest
    return type(name) == "string" and name ~= "" and name or nil
end

--- A guest's name as kept: one line, at most GUEST_NAME characters' worth of bytes, never cut through a letter.
HG.GUEST_NAME = 30
function HG.cleanGuest(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("%c+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #name > HG.GUEST_NAME then
        name = name:sub(1, HG.GUEST_NAME)
        while #name > 0 and name:byte(#name) >= 0x80 and name:byte(#name) < 0xC0 do name = name:sub(1, -2) end
        if #name > 0 and name:byte(#name) >= 0xC0 then name = name:sub(1, -2) end
        name = name:gsub("%s+$", "")
    end
    return name ~= "" and name or nil
end

--- Hand this device to a friend called `name` (nil: back to its person). A new friend starts with no game kept.
function HG.setGuest(plugin, name)
    local st = plugin.store.hub
    if type(st) ~= "table" then return end
    name = HG.cleanGuest(name)
    if name ~= st.guest then st.guest_rooms = nil end
    st.guest = name
    local screen = package.loaded["gzreader_gameboardscreen"]
    local board = screen and screen.instance
    if board and board.plugin == plugin and not board.closed then
        board:setNotices({ invites = {}, yours = {} })
        board:checkNotices()
    end
    Log.info("hub games:", name and "a guest plays on this device" or "this device's person plays again")
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

--- Where a room's "kept for later" goes: the person's board (shared by their devices), or, for a guest, this device's.
function HG.roomStore(plugin)
    if HG.guest(plugin) then
        local st = plugin.store.hub
        st.guest_rooms = type(st.guest_rooms) == "table" and st.guest_rooms or {}
        return st.guest_rooms
    end
    return require("gzreader_gameboard").store(plugin)
end

--- (the request itself; in a background process, or inline in tests)
function HG.raw(server, token, method, path, body, timeout, guest)
    local Api = require("gzreader_api")
    local headers = { ["Authorization"] = "Bearer " .. token }
    if guest then headers["X-GZ-Guest"] = require("socket.url").escape(guest) end
    -- (`timeout`: a request the hub holds for news; nothing comes while it's held, so the wait between bytes is as long)
    local function send()
        return Api.rawRequest(method, server .. path, { body = body, timeouts = { timeout or 10, timeout or 20 },
            headers = headers, expected = { [400] = true, [401] = true, [404] = true, [409] = true } })
    end
    local code, data, _, err = send()
    -- The Kindle can have a route before DNS works. Wait in this worker only.
    -- Never replay a move, a room watch or an invite poll.
    if not code and method == "GET" and (path == "/api/v1/people" or path == "/api/v1/games")
        and (err == "timeout" or err == "closed" or err == "temporary failure in name resolution") then
        Log.info("hub games: retrying list after", err)
        require("socket").sleep(1)
        code, data = send()
    end
    if type(code) ~= "number" then return nil, "unreachable" end
    return code, type(data) == "table" and data or {}
end

-- Only remember terminal answers for this connection. A long poll may
-- finish while a move is waiting for Wi-Fi or before on_news posts an end.
local finished = setmetatable({}, { __mode = "k" })
local function markOver(st, id)
    finished[st] = finished[st] or {}
    finished[st][tostring(id)] = true
end

--- One request to the hub in the background: cb(code, data) (code nil: unreachable).
function HG.request(plugin, method, path, body, cb)
    cb = cb or function() end
    local st = plugin.store.hub
    if not Hub().connected(plugin) then return cb(nil, "not_connected") end
    if method == "POST" and path == "/api/v1/games" and body then require("gzreader_tablethemes").apply(plugin, body) end
    local server, token, guest = st.server, st.token, HG.guest(plugin)
    require("gzreader_net").run(function()
        local id, action = path:match("^/api/v1/games/(%d+)/(%a+)")
        if method == "POST" and (action == "events" or action == "draw") and finished[st] and finished[st][id] then
            return cb(409, { error = "over" })
        end
        Async().run({ hub = true }, function() return HG.raw(server, token, method, path, body, nil, guest) end, function(code, data)
            if id and type(data) == "table" and ((code == 409 and data.error == "over") or (code == 200 and data.state == "over")) then
                markOver(st, id)
            end
            if code == 401 then Log.info("hub games: the hub doesn't know this device any more") end
            cb(code, data)
        end, "hub game")
    end, { reason = "a game on the hub" })
end

--- Everyone on the hub: cb(names, me, people) with names = { [id] = name }.
function HG.people(plugin, cb)
    HG.request(plugin, "GET", "/api/v1/people", nil, function(code, data)
        if code ~= 200 then return cb(HG.names, nil) end
        local names = {}
        for _i, p in ipairs(type(data.people) == "table" and data.people or {}) do
            if type(p) == "table" and tonumber(p.id) then names[tonumber(p.id)] = tostring(p.name or "?") end
        end
        HG.names = names
        cb(names, tonumber(data.me), data.people)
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

---------------------------------------------------------------- rooms

--- Why a room can't be joined, said.
function HG.whyText(why)
    local _ = require("gettext")
    if why == "rules_newer" then return _("This game was started by a newer GZreader. Update GZreader to join it.") end
    if why == "rules_older" then return _("This game was started by an older GZreader. Ask who started it to update, or start one of your own.") end
    if why == "hub_older" then return _("Your hub needs updating to play this game: it's kept there what each player hides. Update the hub, then start again.") end
    if why == "hub_no_tables" then return _("Your hub needs updating to play this game: the hub keeps its rules and its table. Update the hub, then start again.") end
    if why == "full" then return _("This game is full.") end
    if why == "not_found" then return _("This game has closed.") end
    if why == "too_many" then return _("You have too many games going on the hub. Finish one first.") end
    if why == "kind_off" then return _("This game isn't played online on your hub: a manager turned it off on the hub's Games page.") end
    if why == "too_many_guests" then return _("Your hub already has the most guests of yours it keeps. A guest not played as for a month is forgotten; or use a name you've used before.") end
    return _("Couldn't reach your hub. Check the Wi‑Fi and try again.")
end

local function say(text)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 })
end

--- Open the room `id` of game module `Room` (joining it first if `join`): on_open(room) once it's ready.
function HG.open(plugin, Room, id, join, on_open, on_missing)
    local function missing()
        say(HG.whyText("not_found"))
        if on_missing then return on_missing() end
        if Room.choose then Room.choose(plugin, on_open) end
    end
    local function load(me)
        HG.request(plugin, "GET", "/api/v1/games/" .. id, nil, function(code, data)
            if code == 404 then return missing() end
            if code ~= 200 or type(data.game) ~= "table" then return say(HG.whyText(nil)) end
            if data.game.state == "over" then markOver(plugin.store.hub, id) end
            local kept = Room.kept(plugin)
            local room, why = Room.new(data.game, tonumber(data.me) or me, type(kept) == "table" and tonumber(kept.id) == id and kept or nil)
            if not room then return say(HG.whyText(why)) end
            Room.keep(plugin, room)
            Log.info("game board:", Room.KIND, "room", id, join and "joined" or "opened")
            on_open(room)
        end)
    end
    HG.people(plugin, function(_names, me)
        if not join then return load(me) end
        HG.request(plugin, "POST", "/api/v1/games/" .. id .. "/join", { join = true }, function(code, data)
            if code == 404 then return missing() end
            if code ~= 200 then return say(HG.whyText(type(data) == "table" and data.error or nil)) end
            load(me)
        end)
    end)
end

--- Start a room of game module `Room` (anyone may join; `seats`: how many play,
--- for a game that asks, Room.SEAT_CHOICES): on_open(room).
function HG.start(plugin, Room, on_open, seats)
    HG.people(plugin, function(_names, me)
        HG.request(plugin, "POST", "/api/v1/games", { kind = Room.KIND, open = true, setup = Room.setup(seats), turn = Room.TURNS and me or nil }, function(code, data)
            if code ~= 200 or type(data.game) ~= "table" then return say(HG.whyText(type(data) == "table" and data.error or nil)) end
            HG.open(plugin, Room, tonumber(data.game.id), false, on_open)
        end)
    end)
end

local function has(list, x)
    for _i, v in ipairs(list) do if v == x then return true end end
    return false
end

--- The rooms of `kind` to offer (from GET /api/v1/games): { { id, text, join, mine } },
--- yours going on first, then the open ones with a seat, newest first.
function HG.choices(list, me, kind)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local out = {}
    for _i, g in ipairs(type(list) == "table" and list or {}) do
        if type(g) == "table" and g.kind == kind and g.state ~= "over" then
            local players = type(g.players) == "table" and g.players or {}
            local mine = has(players, me)
            local full = #players >= (tonumber(g.seats) or 12)
            if mine or not full then
                local maker = tonumber(g.by) == me and _("Your game") or T(_("%1's game"), HG.name(g.by))
                local who
                if mine and full then who = T(_("with %1"), HG.namesOf(players, me))
                else who = #players == 1 and _("1 playing") or T(_("%1 playing"), #players) end
                out[#out + 1] = { id = tonumber(g.id), join = not mine, mine = mine,
                    text = (mine and maker or T(_("Join %1"), maker)) .. " · " .. who }
            end
        end
    end
    table.sort(out, function(a, b) if a.mine ~= b.mine then return a.mine end return a.id > b.id end)
    return out
end

--- A game with people on the hub: the rooms going, and Start a game. on_open(room).
function HG.choose(plugin, Room, title, on_open)
    local _ = require("gettext")
    HG.people(plugin, function(_names, me)
        HG.request(plugin, "GET", "/api/v1/games", nil, function(code, data)
            if code ~= 200 then return say(HG.whyText(nil)) end
            local ButtonDialog = require("ui/widget/buttondialog")
            local dialog
            local function row(text, fn)
                return { { text = text, callback = function() UIManager:close(dialog); fn() end } }
            end
            local buttons = {}
            if Room.SEAT_CHOICES then
                local T = require("ffi/util").template
                for _i, n in ipairs(Room.SEAT_CHOICES) do
                    buttons[#buttons + 1] = row(T(_("Start a game for %1"), n), function() HG.start(plugin, Room, on_open, n) end)
                end
            else
                buttons[1] = row(_("Start a game"), function() HG.start(plugin, Room, on_open) end)
            end
            for _i, c in ipairs(HG.choices(data.games, tonumber(data.me) or me, Room.KIND)) do
                buttons[#buttons + 1] = row(c.text, function() HG.open(plugin, Room, c.id, c.join, on_open) end)
            end
            buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } }
            dialog = ButtonDialog:new{ title = title, title_align = "center", buttons = buttons }
            UIManager:show(dialog)
        end)
    end)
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
    -- (`follow`: a finished game's table, held till a game after it is made: gzreader_gameagain.lua)
    if self.follow then path = path .. "&follow=1" end
    local function got(code, data)
        self.asking = false
        if self.stopped then return end
        if code == 200 and type(data) == "table" then
            self.failed = 0
            if tonumber(data.seq) then self.after = math.max(self.after, tonumber(data.seq)) end
            local events = type(data.events) == "table" and data.events or {}
            if #events > 0 then Log.info("hub games: game", self.id, "news:", #events, "event(s)") end
            if data.state == "over" then markOver(self.connection, self.id) end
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
    if Async().sync then return got(HG.raw(server, token, "GET", path, nil, wait + 15, self.guest)) end
    -- (a process of its own: the request queue would wait behind a held request for up to WAIT seconds)
    local ffiutil = require("ffi/util")
    local JSON = require("gzreader_json")
    local pid, fd = ffiutil.runInSubProcess(function(_pid, wfd)
        Async().lowerPriority(Async().NICE)
        local ok, code, data = pcall(HG.raw, server, token, "GET", path, nil, wait + 15, self.guest)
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
    local w = setmetatable({ connection = st, id = id, after = after or 0, on_news = on_news, server = st and st.server, token = st and st.token,
        guest = HG.guest(plugin) }, Watcher)
    if not Hub().connected(plugin) then w.stopped = true; return w end
    -- (Wi-Fi on Auto stays on while a game with people is open)
    require("gzreader_net").hold("hub game " .. id)
    if not Async().sync then
        require("gzreader_net").run(function() w:tick() end, { reason = "a game on the hub", quiet = true })
    end
    return w
end

return HG
