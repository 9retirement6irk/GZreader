--[[--
Bingo with other people on the device hub: a room (gzreader_hubgames.lua).

The hub is the caller. A room is made with a deck of the 75 balls, which
the hub shuffles and keeps; anyone in the room presses Call the next ball
and the hub draws one and puts it on the room's list, so no device decides
the balls. Each player's card comes from the room's seed (the hub's, the
same for everyone) and the player's number on the hub, so every device can
work out every card.

You daub your own card, as on your own. A line of five sends a claim. Every
device checks every claim against that player's card and the balls called
before it, the same way, in the hub's order: the first good claim wins.
Whichever device sees it first ends the room with that winner (the hub
takes the first end and refuses the rest). A claim that isn't a line is
shown as such and the game goes on.

A room's rules have a number (RULES, in the room's setup): a device whose
GZreader has other rules says so instead of joining.

Kept: store.games.bingo_room = { id, marks } (the room you're in and your
daubs, for coming back to it).
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "bingo",
    RULES = 1,
    FRESH = "000000000000100000000000" .. "0", -- (the free square daubed)
}

local function Bingo() return require("gzreader_bingo") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

--- Player `user`'s card in a room with hub seed `seed`.
function Room.card(seed, user)
    return Bingo().card("hub:" .. tostring(seed) .. ":" .. tostring(user))
end

--- The setup a new room is made with.
function Room.setup()
    return { rules = Room.RULES, deck = { size = Bingo().BALLS }, draw = "any" }
end

--- A room from the hub's game (GET /api/v1/games/<id>), for person `me`.
--- Returns room, or nil and why ("rules_newer", "rules_older", "no_seed").
function Room.new(game, me, marks)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    if not tonumber(game.hub_seed) then return nil, "no_seed" end
    local room = {
        id = tonumber(game.id), me = me, seed = tonumber(game.hub_seed), by = tonumber(game.by),
        players = {}, calls = {}, seq = 0, state = game.state, claims = 0,
        marks = type(marks) == "string" and #marks == 25 and marks or Room.FRESH,
    }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    room.card = Room.card(room.seed, me)
    return room
end

local function has(list, x)
    for _i, v in ipairs(list) do if v == x then return true end end
    return false
end

--- Was ball `n` called among the first `upto` calls (all, without upto)?
function Room.isCalled(room, n, upto)
    if n == 0 then return true end
    for i = 1, math.min(upto or #room.calls, #room.calls) do if room.calls[i] == n then return true end end
    return false
end

--- Is line `i` (of Bingo.LINES) complete on `user`'s card with the balls called so far?
function Room.goodClaim(room, user, i)
    local line = Bingo().LINES[tonumber(i) or 0]
    if not line or not has(room.players, user) then return false end
    local card = Room.card(room.seed, user)
    for _j, sq in ipairs(line) do
        if not Room.isCalled(room, card[sq]) then return false end
    end
    return true
end

--- Take the hub's news (GET …/events): the balls, who joined, claims, the end.
--- Returns a list of what happened, for the screen's note: { text, important? }.
function Room.apply(room, data)
    local news = {}
    for _i, e in ipairs(type(data.events) == "table" and data.events or {}) do
        local seq, by, body = tonumber(e.seq) or 0, tonumber(e.by), type(e.body) == "table" and e.body or {}
        if seq > room.seq then
            room.seq = seq
            if e.kind == "draw" then
                for _j, n in ipairs(type(body.items) == "table" and body.items or {}) do
                    n = tonumber(n)
                    if n and n >= 1 and n <= Bingo().BALLS and not has(room.calls, n) then room.calls[#room.calls + 1] = n end
                end
            elseif e.kind == "join" then
                if by and not has(room.players, by) then room.players[#room.players + 1] = by end
                if by ~= room.me then news[#news + 1] = { text = T(_("%1 joined."), HG().name(by)) } end
            elseif e.kind == "claim" then
                room.claims = room.claims + 1
                if not room.winner then
                    if Room.goodClaim(room, by, body.line) then
                        room.winner, room.won_at = by, #room.calls
                        news[#news + 1] = { text = by == room.me and _("BINGO! You won.") or T(_("%1 called BINGO."), HG().name(by)), important = true }
                    else
                        news[#news + 1] = { text = by == room.me and _("That wasn't a line yet.") or T(_("%1 called BINGO, but it wasn't a line. Play on."), HG().name(by)) }
                    end
                end
            elseif e.kind == "end" then
                -- (the first end; a winner it names that this device didn't see as good is still the room's result)
                room.ended = true
            end
        end
    end
    if tonumber(data.seq) then room.seq = math.max(room.seq, tonumber(data.seq)) end
    if type(data.players) == "table" then
        for _i, p in ipairs(data.players) do p = tonumber(p); if p and not has(room.players, p) then room.players[#room.players + 1] = p end end
    end
    if data.state then room.state = data.state end
    if type(data.result) == "table" and data.result.winner and not room.winner then
        room.winner, room.won_at = tonumber(data.result.winner), tonumber(data.result.calls)
    end
    return news
end

--- The room has a winner but isn't over yet: this device should end it.
function Room.shouldEnd(room)
    return room.winner ~= nil and room.state ~= "over" and not room.ending
end

--- Daub square `sq` (1..25): "daubed", "bingo" (with the line's number), "already", "not called" or "over".
function Room.daub(room, sq)
    if room.winner or room.state == "over" then return "over" end
    if type(sq) ~= "number" or sq < 1 or sq > 25 then return "not called" end
    if room.marks:sub(sq, sq) == "1" then return "already" end
    if not Room.isCalled(room, room.card[sq]) then return "not called" end
    room.marks = room.marks:sub(1, sq - 1) .. "1" .. room.marks:sub(sq + 1)
    local line = Bingo().line(room.marks)
    if not line then return "daubed" end
    for i, l in ipairs(Bingo().LINES) do if l == line then return "bingo", i end end
    return "daubed"
end

--- What the hall says: { count, earlier, banner }.
function Room.lines(room)
    local B = Bingo()
    local earlier = {}
    for i = #room.calls - 1, math.max(1, #room.calls - 5), -1 do earlier[#earlier + 1] = B.name(room.calls[i]) end
    local count
    if room.winner then
        count = room.winner == room.me and T(_("BINGO! You won in %1."), B.calls(room.won_at or #room.calls))
            or T(_("%1 won, in %2."), HG().name(room.winner), B.calls(room.won_at or #room.calls))
    elseif room.state == "over" then
        count = _("This game is over.")
    elseif #room.calls == 0 then
        count = #room.players > 1 and _("Call the first ball when everyone's here.") or _("Waiting for others to join…")
    else
        count = T(_("Ball %1 of %2"), #room.calls, B.BALLS)
    end
    local others = HG().namesOf(room.players, room.me)
    return {
        count = count,
        earlier = #earlier > 0 and (_("Before it: ") .. table.concat(earlier, " · ")) or "",
        banner = others ~= "" and T(_("with %1"), others) or _("waiting for players"),
    }
end

--- Keep the room and your daubs, for coming back to it.
function Room.keep(plugin, room)
    local games = Board().store(plugin)
    games.bingo_room = room and room.state ~= "over" and not room.winner and { id = room.id, marks = room.marks } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

--- Your win, in the board's history (and its totals).
function Room.record(plugin, room)
    local games = Board().store(plugin)
    -- (once a room: opening it again replays its events)
    if games.bingo_won_room == room.id then return {} end
    games.bingo_won_room = room.id
    games.stats.bingo_hub_wins = (games.stats.bingo_hub_wins or 0) + 1
    local others = #room.players - 1
    local title = others == 1 and T(_("%1, against 1 other"), Bingo().calls(room.won_at or #room.calls))
        or T(_("%1, against %2 others"), Bingo().calls(room.won_at or #room.calls), others)
    return Board().record(plugin, { kind = "bingo", set = { title = title } })
end

---------------------------------------------------------------- playing (what the hall's buttons do)

--- Ask the hub for the room's news now: cb(data) (nil: not reached).
function Room.fetch(plugin, room, cb)
    HG().request(plugin, "GET", "/api/v1/games/" .. room.id .. "/events?after=" .. room.seq, nil, function(code, data)
        cb(code == 200 and data or nil)
    end)
end

--- Take the hub's news: apply it, count your win, end a won room.
--- Returns the note to show (or nil) and whether it's loud (a win: a flash).
function Room.take(plugin, room, data)
    if data.gone then return _("This room has closed."), false end
    local note, loud = nil, false
    for _i, n in ipairs(Room.apply(room, data)) do note = n.text; loud = loud or n.important end
    if room.winner == room.me and not room.recorded then
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    if Room.shouldEnd(room) then
        room.ending = true
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
            { kind = "end", body = { winner = room.winner }, over = { winner = room.winner, calls = room.won_at } }, function(code)
                -- (409: someone ended it first; anything else: tried again with the next news)
                if code ~= 200 and code ~= 409 then room.ending = false end
            end)
    end
    Room.keep(plugin, room)
    return note, loud
end

--- Call the next ball: the hub draws it. done(note) once asked ("" when it went).
function Room.callNext(plugin, room, done)
    if room.drawing or room.winner or room.state == "over" then return done(nil) end
    room.drawing = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/draw", { after = room.seq }, function(code, data)
        room.drawing = false
        local why = type(data) == "table" and data.error
        if code == 200 or why == "stale" then return done("") end -- (stale: someone else called it a moment before)
        if why == "empty" then return done(_("Every ball has been called.")) end
        if why == "over" then return done(_("This game is over.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Daub square `sq`; a line sends the claim (claimed() once the hub has it). Returns the note to show.
function Room.daubAndClaim(plugin, room, sq, claimed)
    local what, line = Room.daub(room, sq)
    local note = ""
    if what == "not called" then
        note = T(_("%1 hasn't been called."), Bingo().name(room.card[sq]))
    elseif what == "over" then
        note = room.winner and Room.lines(room).count or _("This game is over.")
    elseif what == "bingo" then
        note = _("BINGO! Telling the room…")
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", { kind = "claim", body = { line = line } }, function()
            if claimed then claimed() end
        end)
    end
    Room.keep(plugin, room)
    return note
end

---------------------------------------------------------------- choosing a room

--- Why a room can't be joined, said.
function Room.whyText(why)
    if why == "rules_newer" then return _("This room was made by a newer GZreader. Update GZreader to join it.") end
    if why == "rules_older" then return _("This room was made by an older GZreader. Ask its maker to update, or start a room of your own.") end
    if why == "full" then return _("This room is full.") end
    if why == "not_found" then return _("This room has closed.") end
    if why == "too_many" then return _("You have too many games going on the hub. Finish one first.") end
    return _("Couldn't reach your hub. Check the Wi‑Fi and try again.")
end

local function say(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 })
end

--- Open room `id` (joining it first if `join`): on_open(room) once it's ready.
function Room.open(plugin, id, join, on_open)
    local function load(me)
        HG().request(plugin, "GET", "/api/v1/games/" .. id, nil, function(code, data)
            if code ~= 200 or type(data.game) ~= "table" then return say(Room.whyText(code == 404 and "not_found" or nil)) end
            local kept = Board().store(plugin).bingo_room
            local room, why = Room.new(data.game, tonumber(data.me) or me, type(kept) == "table" and kept.id == id and kept.marks or nil)
            if not room then return say(Room.whyText(why)) end
            Room.keep(plugin, room)
            require("gzreader_log").info("game board: bingo room", id, join and "joined" or "opened")
            on_open(room)
        end)
    end
    HG().people(plugin, function(_names, me)
        if not join then return load(me) end
        HG().request(plugin, "POST", "/api/v1/games/" .. id .. "/join", { join = true }, function(code, data)
            if code ~= 200 then return say(Room.whyText(type(data) == "table" and data.error or nil)) end
            load(me)
        end)
    end)
end

--- Make a room of your own: on_open(room).
function Room.start(plugin, on_open)
    HG().request(plugin, "POST", "/api/v1/games", { kind = Room.KIND, open = true, setup = Room.setup() }, function(code, data)
        if code ~= 200 or type(data.game) ~= "table" then return say(Room.whyText(type(data) == "table" and data.error or nil)) end
        Room.open(plugin, tonumber(data.game.id), false, on_open)
    end)
end

--- The rooms to offer: { { id, text, join } }, newest first: yours going on, then open ones to join.
function Room.choices(list, me)
    local out = {}
    for _i, g in ipairs(type(list) == "table" and list or {}) do
        if type(g) == "table" and g.kind == Room.KIND and g.state ~= "over" then
            local players = type(g.players) == "table" and g.players or {}
            local mine = has(players, me)
            local maker = tonumber(g.by) == me and _("Your room") or T(_("%1's room"), HG().name(g.by))
            local who = #players == 1 and _("1 playing") or T(_("%1 playing"), #players)
            out[#out + 1] = { id = tonumber(g.id), join = not mine, mine = mine,
                text = (mine and maker or T(_("Join %1"), maker)) .. " · " .. who }
        end
    end
    table.sort(out, function(a, b) if a.mine ~= b.mine then return a.mine end return a.id > b.id end)
    return out
end

--- Bingo with people on the hub: the rooms going, and Start a room. on_open(room).
function Room.choose(plugin, on_open)
    HG().people(plugin, function(_names, me)
        HG().request(plugin, "GET", "/api/v1/games", nil, function(code, data)
            if code ~= 200 then return say(Room.whyText(nil)) end
            local ButtonDialog = require("ui/widget/buttondialog")
            local dialog
            local function row(text, fn)
                return { { text = text, callback = function() require("ui/uimanager"):close(dialog); fn() end } }
            end
            local buttons = { row(_("Start a room"), function() Room.start(plugin, on_open) end) }
            for _i, c in ipairs(Room.choices(data.games, tonumber(data.me) or me)) do
                buttons[#buttons + 1] = row(c.text, function() Room.open(plugin, c.id, c.join, on_open) end)
            end
            buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() require("ui/uimanager"):close(dialog) end } }
            dialog = ButtonDialog:new{ title = _("Bingo with people on your hub"), title_align = "center", buttons = buttons }
            require("ui/uimanager"):show(dialog)
        end)
    end)
end

return Room
