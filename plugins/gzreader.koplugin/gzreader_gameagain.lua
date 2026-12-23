--[[--
Play again (the owner, 2026-12-20: "when a multiplayer game ended it will prompt you to start a
new game or a different game multiplayer with the same people").

When a game with people on the hub ends while its table is open, or a finished one is opened that
this device hasn't asked about yet, the table asks (`Again.ask`), on the game menu's sheet on a
touch screen (gzreader_gamemenu.lua), else as a list:

  Play again: the same game with the same people, set up as it was (Word Tiles' turn limit);
  another game with them: the games that take that many people (two: all six; three or four:
    Word Tiles, Hangman and Bingo; more: Bingo);
  Not now.

New game on a finished game asks it again. Either way the others are asked to the new game as with
New game with friends (gzreader_gamefriends.lua), and its table opens in place of this one.

The hub ties the new game to the one before (POST /api/v1/games `after`: gzhub/games.py's `next`).
After the end the finished game's table goes on listening for a while (Again.FOLLOW: a request the
hub holds, `follow`), so when another player asks first, their invite comes up at once
(`Again.offer`: Play, No thanks, or Not now, which leaves it with your invites). Two who press Play
again at once get one game: the second is told of the first's (`next_taken`) and joins it, or is
asked when it's another game.

Each game's screen calls `Again.ended(page, kind, over, data)` with the hub's news (`page`: its
table, with `plugin`, `room`, `closed`, `on_close` and `watcher`), and `Again.ask(page)` for New game
once `page.again` is set (the game's over: anything but a game closed on the hub, or one nobody
joined). Asked once a game on this device (`store.hub.again_seen`).

Only numbers go in the log (games' numbers), never names.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local function HG() return require("gzreader_hubgames") end
local function GS() return require("gzreader_gameboardscreen") end
local function Friends() return require("gzreader_gamefriends") end

local Again = {
    --- the games played with people, in the order they're offered
    KINDS = (function()
        local kinds = { "wordtiles", "mancala", "mosaic", "hangman", "battleship", "bingo", "wordguess" }
        -- (the tables the hub referees, after the others: gzreader_tablegames.lua)
        for _i, kind in ipairs(require("gzreader_tablegames").ORDER) do kinds[#kinds + 1] = kind end
        return kinds
    end)(),
    FOLLOW = 600, -- seconds a finished game's table listens for a game after it
    DELAY = 1.5,  -- seconds after the end before asking (the last move is seen first)
    SEEN = 40,    -- finished games remembered as asked about
}

local function has(list, x)
    for _i, v in ipairs(type(list) == "table" and list or {}) do if tonumber(v) == x then return true end end
    return false
end

local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 }) end

--- A line on what a game is, under its name on the sheet.
function Again.note(kind)
    if kind == "wordtiles" then return _("Make words") end
    if kind == "mancala" then return _("Sow the stones") end
    if kind == "mosaic" then return _("Build a wall") end
    if kind == "hangman" then return _("Guess the word") end
    if kind == "battleship" then return _("Sink the fleet") end
    if kind == "bingo" then return _("First to a line") end
    if kind == "wordguess" then return _("Guess each other's word") end
    return require("gzreader_tablegames").note(kind)
end

--- The others in a game: its players but `me`, in seat order (pure).
function Again.others(players, me)
    local out = {}
    for _i, p in ipairs(type(players) == "table" and players or {}) do
        p = tonumber(p)
        if p and p ~= me then out[#out + 1] = p end
    end
    return out
end

--- The other games you and `n` others can play: those that take that many (gzreader_gamefriends.lua's MAX), not `kind`.
function Again.choices(kind, n)
    local out = {}
    for _i, k in ipairs(Again.KINDS) do
        if k ~= kind and (Friends().MAX[k] or 0) >= n then out[#out + 1] = k end
    end
    return out
end

--- Who won: a person's id, 0 for a draw, nil when it isn't known (the room's glance, then the room, then the hub's result).
function Again.winner(Room, room, result)
    local w
    if Room and Room.glance then
        local ok, g = pcall(Room.glance, room)
        if ok and type(g) == "table" then w = tonumber(g.winner) end
    end
    if w == nil then w = tonumber(room.winner) end
    if w == nil and type(result) == "table" then w = tonumber(result.winner) end
    return w
end

--- What the sheet says first: "You won!", "Maya won", "A draw", or "The game is over".
function Again.title(winner, me)
    if winner == nil then return _("The game is over") end
    if winner == 0 then return _("A draw") end
    if winner == me then return _("You won!") end
    return T(_("%1 won"), HG().name(winner))
end

---------------------------------------------------------------- the finished games asked about

local function seenList(plugin)
    local st = plugin.store and plugin.store.hub
    if type(st) ~= "table" then return nil end
    st.again_seen = type(st.again_seen) == "table" and st.again_seen or {}
    return st.again_seen
end

function Again.seen(plugin, id)
    for _i, v in ipairs(seenList(plugin) or {}) do if v == id then return true end end
    return false
end

function Again.mark(plugin, id)
    local list = seenList(plugin)
    if not list then return end
    list[#list + 1] = id
    while #list > Again.SEEN do table.remove(list, 1) end
    if plugin.saveSoon then plugin:saveSoon() end
end

---------------------------------------------------------------- the end of a game

--- A game's screen has taken the hub's news: `over` as its room sees it; `data` the hub's answer.
function Again.ended(page, kind, over, data)
    local room = page.room
    if not room or page.closed then return end
    data = type(data) == "table" and data or {}
    local a = page.again
    if not a then
        if not over or #(type(room.players) == "table" and room.players or {}) < 2 then return end
        if type(data.result) == "table" and data.result.closed then return end -- (closed on the hub's Games page: nothing asked)
        a = { kind = kind }
        page.again = a
        if not Again.seen(page.plugin, room.id) then
            Again.mark(page.plugin, room.id)
            Log.info("play again: game", room.id, "is over")
            a.timer = function()
                a.timer = nil
                if not page.closed and not a.dialog and not a.offered then Again.ask(page) end
            end
            UIManager:scheduleIn(Again.DELAY, a.timer)
        end
    end
    if type(data.result) == "table" then a.result = data.result end
    -- (over at the hub too: listen for a game made after it)
    if not a.following and not a.followed and data.state == "over" then Again.follow(page) end
end

--- Listen for a game made after this one: a request the hub holds (`follow`), again and again, for Again.FOLLOW
--- seconds while the table's open. The table's own watcher stops: the game's over at the hub, nothing more comes.
function Again.follow(page)
    local a = page.again
    a.following, a.followed = true, true
    a.until_at = os.time() + Again.FOLLOW
    if page.watcher and not page.watcher.stopped then page.watcher:stop() end
    a.round = function()
        if page.closed or not a.following then return end
        if os.time() >= a.until_at then a.following = false; return end
        local w = HG().watch(page.plugin, page.room.id, page.room.seq or 0, function(news) Again.heard(page, news) end)
        w.follow = true
        page.watcher = w -- (stopped with the table)
    end
    a.round()
end

--- A follow's answer: a game after this one, or listen again (not to a hub from before, nor a game that's gone).
function Again.heard(page, data)
    local a = page.again
    if page.closed or not a or not a.following then return end
    if type(data.next) == "table" and tonumber(data.next.id) then
        a.following = false
        return Again.took(page, data.next)
    end
    if data.gone or data.follow ~= true then a.following = false; return end
    UIManager:scheduleIn(1, a.round)
end

--- A game made after this one: if you're asked to it, its invite comes up (once), in place of the sheet asking.
function Again.took(page, nx)
    local a, me = page.again, page.room.me
    local id = tonumber(nx.id)
    if tonumber(nx.by) == me or not has(nx.invited, me) or nx.state == "over" or a.offered == id then return end
    if not GS().HUB_GAMES[nx.kind] or nx.kind == "challenge" then return end
    a.offered = id
    Log.info("play again: game", page.room.id, "has a game after it:", id)
    return Again.offer(page, nx)
end

---------------------------------------------------------------- asking

local function close(a)
    local d = a.dialog
    a.dialog = nil
    if d then UIManager:close(d) end
end

--- `rows` (the game menu's: { { text, callback, group, label, note, id } }) on the game menu's sheet on a touch
--- screen, else as a list. Whatever is chosen puts it away first.
local function show(page, title, standing, rows, new_label)
    local a = page.again
    close(a)
    local dialog
    local function gone() if a.dialog == dialog then a.dialog = nil end end
    for _i, r in ipairs(rows) do
        local fn = r[1].callback
        r[1].callback = function()
            gone()
            UIManager:close(dialog)
            if fn then fn() end
        end
    end
    local okt, touch = pcall(function() return require("gzreader_touch").on() end)
    local okd, dpad = pcall(function()
        local device = require("device")
        return not touch and device:hasDPad() and device:hasKeys()
    end)
    if okt and (touch or (okd and dpad)) then
        local oks, sheet = pcall(function()
            return require("gzreader_gamemenu").new{ title = title, standing = standing, buttons = rows, dpad = not touch, new_label = new_label, on_cancel = gone }
        end)
        if oks and sheet then dialog = sheet
        else Log.warn("play again: the sheet failed, the list instead:", tostring(sheet)) end
    end
    if not dialog then
        dialog = require("ui/widget/buttondialog"):new{ title = standing and (title .. "\n" .. standing) or title, title_align = "center",
            buttons = rows, tap_close_callback = gone }
    end
    a.dialog = dialog
    UIManager:show(dialog)
    return dialog
end

--- Ask, once the game's over (page.again): Play again, another game with the same people, or Not now.
function Again.ask(page, category)
    local a, room = page.again, page.room
    if not a or not room or page.closed then return end
    local spec = GS().HUB_GAMES[a.kind]
    local Room = spec and require(spec.room)
    local others = Again.others(room.players, room.me)
    local with = HG().namesOf(others)
    local rows = {}
    local function row(text, fn, more)
        local b = { text = text, callback = fn }
        for k, v in pairs(more or {}) do b[k] = v end
        rows[#rows + 1] = { b }
    end
    row(T(_("Play again with %1"), with), function() Again.play(page, a.kind) end, { group = "main", label = _("Play again") })
    -- Keep the rematch independent of the category. Only offer alternatives the group can play.
    local board, by_tab, tabs = GS(), {}, {}
    for _, k in ipairs(Again.choices(a.kind, #others)) do
        local id = board.TAB_OF[k]
        by_tab[id] = by_tab[id] or {}
        table.insert(by_tab[id], k)
    end
    for _, tab in ipairs(board.TABS) do
        if by_tab[tab.id] then tabs[#tabs + 1] = tab end
    end
    local preferred = category or board.TAB_OF[a.kind]
    local active = by_tab[preferred] and preferred or tabs[1] and tabs[1].id
    if #tabs > 1 then
        for _, tab in ipairs(tabs) do
            local selected = tab.id == active
            row((selected and "✓ " or "") .. tab.title, function() Again.ask(page, tab.id) end,
                { group = "category", label = tab.title, checked = selected, refocus = category and selected })
        end
    end
    for _i, k in ipairs(by_tab[active] or {}) do
        row(T(_("%1 with %2"), board.gameName(k), with), function() Again.play(page, k) end,
            { group = "new", id = "game:" .. k, label = board.gameName(k), note = Again.note(k) })
    end
    row(_("Not now"), nil, { group = "extra" })
    local standing = T(_("%1 with %2"), GS().gameName(a.kind), with)
    local okg, glance = pcall(function() return Room and Room.glance and Room.glance(room) end)
    local scores = okg and type(glance) == "table" and Friends().scoresText({ glance = glance, players = room.players }, room.me)
    if scores then standing = standing .. " · " .. scores end
    local title = Again.title(Again.winner(Room, room, a.result), room.me)
    if a.kind == "wordcoop" then
        title = a.result and a.result.solved and _("Solved together!") or _("The game is over")
    end
    return show(page, title, standing, rows, T(_("OR ANOTHER GAME WITH %1"), with:upper()))
end

--- Someone asked first: their game after this one. Play joins it; No thanks says no; Not now leaves it with your invites.
function Again.offer(page, nx)
    local a, room = page.again, page.room
    if page.closed then return end
    local by, id = tonumber(nx.by), tonumber(nx.id)
    local title = nx.kind == a.kind and T(_("%1 wants to play again"), HG().name(by))
        or T(_("%1 asks you to play %2"), HG().name(by), GS().gameName(nx.kind))
    local everyone = {}
    for _i, p in ipairs(type(nx.players) == "table" and nx.players or {}) do everyone[#everyone + 1] = p end
    for _i, p in ipairs(type(nx.invited) == "table" and nx.invited or {}) do everyone[#everyone + 1] = p end
    local rows = {
        { { text = _("Play"), group = "main", label = _("Play"), callback = function()
            Friends().note(page.plugin, { invites_played = 1 })
            Again.open(page, nx.kind, id, true)
        end } },
        { { text = _("No thanks"), group = "extra", callback = function()
            HG().request(page.plugin, "POST", "/api/v1/games/" .. id .. "/decline", { no = true }, function(code)
                if code ~= 200 then return say(HG().whyText(nil)) end
                Log.info("play again: the game after game", room.id, "declined")
                say(T(_("You said no to %1's game."), HG().name(by)))
            end)
        end } },
        { { text = _("Not now"), group = "extra" } },
    }
    return show(page, title, T(_("%1 with %2"), GS().gameName(nx.kind), HG().namesOf(Again.others(everyone, room.me))), rows)
end

---------------------------------------------------------------- playing

--- Open game `id` of `kind` (joining it first when you're asked to it): its table in place of this one.
function Again.open(page, kind, id, join)
    local spec = GS().HUB_GAMES[kind]
    if not spec or not id then return end
    HG().open(page.plugin, require(spec.room), id, join, function(room)
        local on_close = page.on_close
        page.on_close = nil
        if not page.closed then UIManager:close(page, "full") end
        require(spec.screen).show(page.plugin, { room = room, on_close = on_close })
    end, function() end)
end

--- Start `kind` with the same people, after this game (set up as it was, when it's the same game): they're asked,
--- and its table opens. When one of them asked first, that game: joined when it's this game, else asked about.
function Again.play(page, kind)
    local a, room, plugin = page.again, page.room, page.plugin
    local spec = GS().HUB_GAMES[kind]
    if not spec or a.starting then return end
    local Room = require(spec.room)
    local F = Friends()
    local others = Again.others(room.players, room.me)
    local pace
    if F.PACE_KINDS[kind] then pace = kind == a.kind and room.pace or F.PACE_DEFAULT end
    a.starting = true
    local body = { kind = kind, invite = others, setup = Room.setup(#others + 1, pace), turn = Room.TURNS and room.me or nil, after = room.id }
    HG().request(plugin, "POST", "/api/v1/games", body, function(code, data)
        a.starting = nil
        if page.closed then return end
        data = type(data) == "table" and data or {}
        if code == 409 and data.error == "next_taken" and type(data.game) == "table" then
            local nx = data.game
            a.offered = tonumber(nx.id)
            if nx.kind == kind then
                Log.info("play again: game", room.id, "already has a game after it; joined")
                F.note(plugin, { invites_played = 1 })
                return Again.open(page, nx.kind, tonumber(nx.id), true)
            end
            return Again.offer(page, nx)
        end
        if code ~= 200 or type(data.game) ~= "table" then
            return say(code == 400 and _("That's more people than this game takes.") or HG().whyText(data.error))
        end
        Log.info("play again: game", room.id, "followed by game", tonumber(data.game.id))
        F.note(plugin, { invites_sent = 1 })
        Again.open(page, kind, tonumber(data.game.id), false)
    end)
end

return Again
