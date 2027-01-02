-- Incoming game invites. Check-ins and the small /games/invites reply carry the
-- same IDs. A room can disappear and another arrive without the count changing.
-- Only a changed list needs the full games and people fetched again.
local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Invites = { ACTIVE = 15, IDLE = 120 }

local function HG() return require("gzreader_hubgames") end

local function notify(plugin, count)
    local text = count == 1 and _("New game invite") or T(_("%1 new game invites"), count)
    local hub = plugin.store.hub
    local downloads = require("gzreader_downloadbanner")
    if downloads.on() then
        local b = require("gzreader_printbanner"):new{
            name = "game invite banner", no_shift = true, button = _("Open"),
            on_button = function()
                if plugin.store.hub ~= hub or HG().guest(plugin) then return end
                local top = UIManager:getTopmostVisibleWidget()
                if top and top.name == "gz_friends" and not top.kind then
                    top:switch("friends")
                else
                    require("gzreader_gamefriends").show(plugin)
                end
            end,
        }
        UIManager:show(b)
        b:finish(text, true, downloads.READY_FOR)
    else
        UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = downloads.READY_FOR })
    end
    Log.info("hub: new game invites:", count)
end

-- A check-in is always the owner's, even on a Kindle handed to a guest.
-- Keep the last pending set on this Kindle only. Older hubs send just a count.
function Invites.take(plugin, games, quiet)
    local hub = plugin.store.hub
    if type(hub) ~= "table" or HG().guest(plugin) then return end
    Invites.retry_at = nil
    if games.invites ~= nil then Invites.unsupported = type(games.invite_ids) ~= "table" end
    local prev = type(hub.games) == "table" and hub.games or {}
    local ids = type(games.invite_ids) == "table" and games.invite_ids or nil
    local count = ids and #ids or tonumber(games.invites) or 0
    local added = count - (tonumber(prev.invites) or 0)
    if ids and type(prev.invite_ids) == "table" then
        local seen = {}
        for _i, id in ipairs(prev.invite_ids) do seen[id] = true end
        added = 0
        for _i, id in ipairs(ids) do if not seen[id] then added = added + 1 end end
    end
    local turns = tonumber(games.your_turn) or 0
    if added == 0 and count == prev.invites and turns == prev.your_turn and (ids ~= nil) == (prev.invite_ids ~= nil) then return end
    hub.games = { invites = count, invite_ids = ids, your_turn = turns }
    plugin:saveSoon()
    if not quiet and added > 0 then notify(plugin, added) end
end

-- Use the unfiltered reply, even if this Kindle only displays one kind or
-- doesn't know a newer game. /games stops at 100 rooms. In a full page,
-- let the next poll settle invites which may have fallen off the end.
function Invites.seen(plugin, games, me, turns)
    local ids, listed = {}, {}
    for _i, g in ipairs(games) do
        local id = type(g) == "table" and tonumber(g.id)
        if id then
            listed[id] = true
            if g.state ~= "over" and type(g.invited) == "table" then
                for _j, who in ipairs(g.invited) do
                    if tonumber(who) == me then ids[#ids + 1] = id; break end
                end
            end
        end
    end
    local hub = plugin.store.hub
    if #games >= 100 and hub and hub.games and not HG().guest(plugin) then
        for _i, id in ipairs(hub.games.invite_ids or {}) do
            if not listed[id] then ids[#ids + 1] = id end
        end
    end
    table.sort(ids)
    Invites.take(plugin, { invite_ids = ids, your_turn = turns }, true)
    return table.concat(ids, ",")
end

local function currentView()
    local top = UIManager:getTopmostVisibleWidget()
    local view = top and (top._gz_page or top)
    if view and not view.closed and view.refreshInvites then return view end
end

-- Use the low-priority worker without a Wi-Fi hold. Even a short hold every
-- 15 seconds would keep automatic Wi-Fi on indefinitely.
function Invites.poll(plugin, view)
    -- A long book transfer can starve the invite worker. Skip the idle
    -- poll before even checking Wi-Fi. Leave the timer and retry clock alone.
    if not view then
        local books = package.loaded.gzreader_download
        local audio = package.loaded.gzreader_audiobook
        if (books and books.active) or (audio and audio.active_download) then return end
    end
    local hub = plugin.store.hub
    if Invites.retry_at and os.time() < Invites.retry_at then return end
    if Invites.busy or Invites.unsupported or not HG().available(plugin) or not require("gzreader_net").connected() then return end
    local guest = HG().guest(plugin)
    if guest and not view then return end
    local previous = hub.games
    Invites.busy = true
    Invites.last = math.floor(os.time() / Invites.IDLE)
    require("gzreader_async").background(function()
        return HG().raw(hub.server, hub.token, "GET", "/api/v1/games/invites", nil, 5, guest)
    end, function(code, data)
        Invites.busy = nil
        if plugin.store.hub ~= hub or hub.games ~= previous or HG().guest(plugin) ~= guest then return end
        if data == "busy" then return end -- no request was made
        if code == 404 then Invites.unsupported = true; return end
        if code ~= 200 or type(data) ~= "table" or type(data.invite_ids) ~= "table" then
            -- A DNS timeout can consume almost the whole 15-second interval.
            -- Leave the worker free for the reader until the next idle interval.
            Invites.retry_at = os.time() + Invites.IDLE
            return
        end
        Invites.retry_at = nil
        local key = table.concat(data.invite_ids, ",")
        if view and currentView() == view and view.invite_key ~= key and require("gzreader_net").connected() then
            view:refreshInvites()
        end
        Invites.take(plugin, { invite_ids = data.invite_ids, your_turn = previous and previous.your_turn })
    end, "game invites", { timeout = 12 })
end

-- One clock for the whole run. A board behind a book or a game doesn't
-- fetch its rooms. A closed screen drops out on the next tick.
function Invites.start(plugin, joined)
    if not HG().available(plugin) then return end
    if joined then Invites.unsupported, Invites.last, Invites.retry_at = nil, nil, nil end
    if Invites.tick then UIManager:unschedule(Invites.tick) end
    local function schedule()
        local board = package.loaded["gzreader_gameboardscreen"]
        local cards = package.loaded["gzreader_gamefriendsscreen"]
        local page = board and board.instance
        local list = cards and cards.instance
        local active = (page and not page.closed) or (list and not list.closed)
        local secs = require("gzreader_ticks").untilNext(active and Invites.ACTIVE or Invites.IDLE)
        UIManager:scheduleIn(secs, Invites.tick)
    end
    Invites.tick = function()
        if not require("gzreader_hub").connected(plugin) then Invites.tick = nil; return end
        schedule()
        local view = currentView()
        if view or Invites.last ~= math.floor(os.time() / Invites.IDLE) then
            Invites.poll(view and view.plugin or plugin, view)
        end
    end
    schedule()
end

return Invites
