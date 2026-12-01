--[[--
Mosaic with another person on the device hub: a game for two, taking turns
(gzreader_hubgames.lua; the rules are gzreader_mosaic.lua's).

Both devices deal the same game from the hub's seed (`hub_seed`: the trays,
and every round's after them, come from it), so nobody's device decides the
tiles. Whoever starts the room is seat 1 and begins; whoever joins is seat
2. A move is `{ kind = "move", body = { from, kind, row } }` (a tray 1-5 or
0 the middle, a tile kind 1-5, a row 1-5 or 0 the floor) with `turn` = who
plays next (after a round's end: whoever took the "1" marker); the move
that ends the game also carries `over = { winner, scores }`.

Every device plays every move again from the start, in the hub's order,
with the same rules (Mosaic.take): only what was taken is sent. A move that
isn't allowed by this device's rules stops the game here with a note
(another GZreader's rules: room.broken). Give up ends it with the other the
winner; a game closed on the hub's page ends with nobody winning.

Each device sees its own wall along the bottom: Room.view() gives the game
with this device's player first, so the screen draws a room just as it
draws a game against the computer.

Kept: store.games.mosaic_room = { id } (the game you're in, for coming
back to it).
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "mosaic",
    RULES = 1,
    SEATS = 2,
    TURNS = true, -- (made with turn = whoever starts it)
}

local function Mo() return require("gzreader_mosaic") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

function Room.setup()
    return { rules = Room.RULES, seats = Room.SEATS }
end

local function signed(n) return n < 0 and ("−" .. -n) or ("+" .. n) end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

--- A room from the hub's game, for person `me`. Returns room, or nil and why.
function Room.new(game, me)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    if not tonumber(game.hub_seed) then return nil, "no_seed" end
    local room = { id = tonumber(game.id), me = me, by = tonumber(game.by), players = {}, seq = 0, state = game.state,
        seed = tonumber(game.hub_seed) }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    Room.reset(room)
    return room
end

--- Back to the first event (the screen plays the game again from there).
function Room.reset(room)
    room.seq, room.winner, room.last, room.broken, room.resigned, room.closed = 0, nil, nil, nil, nil, nil
    room.g = Mo().new("hub:" .. tostring(room.seed), 1)
end

--- Your seat (1 or 2; nil if you're not playing).
function Room.mine(room)
    for i, p in ipairs(room.players) do if p == room.me and i <= 2 then return i end end
end

function Room.other(room)
    local s = Room.mine(room)
    return s and room.players[3 - s] or room.players[1]
end

--- The game as this device draws it: your player first, turn 1 when it's yours, winner 1 you, 2 the other, 0 nobody.
function Room.view(room)
    local g = room.g
    local mine = Room.mine(room) or 1
    local v = {}
    for k, x in pairs(g) do v[k] = x end
    v.players = mine == 2 and { g.players[2], g.players[1] } or { g.players[1], g.players[2] }
    v.turn = g.turn == mine and 1 or 2
    if g.winner and g.winner ~= 0 then v.winner = g.winner == mine and 1 or 2 end
    if room.resigned then v.over, v.winner = true, room.resigned == room.me and 2 or 1 end
    if room.closed or room.state == "over" then v.over = true end
    if room.closed then v.winner = 0 end
    return v
end

function Room.myTurn(room)
    return #room.players >= 2 and not room.broken and not Room.view(room).over and room.g.turn == Room.mine(room)
end

--- A move in words, from where you sit.
function Room.moveText(room, move)
    local Screen = require("gzreader_mosaicscreen")
    local who = room.players[move.player] == room.me and _("You") or HG().name(room.players[move.player])
    local kinds = Screen.kindName(move.kind)
    local from = move.from == 0 and _("the middle") or T(_("tray %1"), move.from)
    local to = move.row == 0 and _("the floor") or T(_("row %1"), move.row)
    local line = T(_("%1 took %2 %3 from %4 for %5."), who, move.count, kinds, from, to)
    if move.floor > 0 and move.row ~= 0 then line = line .. " " .. T(_("%1 fell to the floor."), move.floor) end
    return line
end

function Room.overText(room)
    local v = Room.view(room)
    local mine, theirs = v.players[1].score, v.players[2].score
    if room.closed then return T(_("This game was closed on the hub: %1 to %2. Nobody wins."), mine, theirs) end
    if room.resigned then
        return room.resigned == room.me and _("You gave up.") or T(_("%1 gave up: you win!"), HG().name(Room.other(room)))
    end
    if v.winner == 1 then return T(_("The game is over: you win, %1 to %2!"), mine, theirs) end
    if v.winner == 2 then return T(_("The game is over: %1 wins, %2 to %3."), HG().name(Room.other(room)), theirs, mine) end
    return T(_("The game is over: a draw, %1 each."), mine)
end

--- Take the hub's news: who joined, the moves (each played again here), a give-up, a close. Returns the lines to show.
function Room.apply(room, data)
    local lines = {}
    for _i, e in ipairs(type(data.events) == "table" and data.events or {}) do
        local seq, by, body = tonumber(e.seq) or 0, tonumber(e.by), type(e.body) == "table" and e.body or {}
        if seq > room.seq then
            room.seq = seq
            if e.kind == "join" then
                local known = false
                for _j, p in ipairs(room.players) do if p == by then known = true end end
                if by and not known then room.players[#room.players + 1] = by end
                if by ~= room.me then
                    lines[#lines + 1] = room.g.turn == Room.mine(room) and T(_("%1 joined. Your turn."), HG().name(by)) or T(_("%1 joined."), HG().name(by))
                end
            elseif e.kind == "move" and not room.broken and not room.resigned and not room.closed then
                local seat
                for i, p in ipairs(room.players) do if p == by and i <= 2 then seat = i end end
                local move
                if seat and seat == room.g.turn then move = Mo().take(room.g, tonumber(body.from), tonumber(body.kind), tonumber(body.row)) end
                if move then
                    room.last = move
                    lines[#lines + 1] = Room.moveText(room, move)
                    if room.g.summary then
                        local s = room.g.summary
                        local mine = Room.mine(room) or 1
                        local me, them = s[mine], s[3 - mine]
                        if me and them then
                            lines[#lines + 1] = T(_("Round %1 scored: you %2, %3 %4."), s.round or "?",
                                signed((me.gained or 0) - (me.floor or 0)), HG().name(Room.other(room)), signed((them.gained or 0) - (them.floor or 0)))
                        end
                    end
                    if room.g.over then
                        room.winner = room.g.winner == 0 and 0 or room.players[room.g.winner]
                        lines[#lines + 1] = Room.overText(room)
                    end
                else
                    room.broken = true
                    lines[#lines + 1] = T(_("A move from %1 doesn't follow this GZreader's rules. Update GZreader on both devices and start again."), HG().name(by))
                end
            elseif e.kind == "resign" and not room.resigned and not room.g.over then
                room.resigned = by
                room.winner = by == room.players[1] and room.players[2] or room.players[1]
                lines[#lines + 1] = Room.overText(room)
            elseif e.kind == "closed" and not room.g.over then
                room.closed, room.state = true, "over"
                lines[#lines + 1] = Room.overText(room)
            end
        end
    end
    if tonumber(data.seq) then room.seq = math.max(room.seq, tonumber(data.seq)) end
    if type(data.players) == "table" then
        for _i, p in ipairs(data.players) do
            p = tonumber(p)
            local known = false
            for _j, q in ipairs(room.players) do if q == p then known = true end end
            if p and not known then room.players[#room.players + 1] = p end
        end
    end
    if data.state then room.state = data.state end
    return lines
end

--- What the hub's lists show of it (its glance): each player's score, and the winner once it's over.
function Room.glance(room)
    local scores = {}
    for i, p in ipairs(room.players) do if i <= 2 then scores[tostring(p)] = room.g.players[i].score end end
    local g = { scores = scores, round = room.g.round }
    if room.g.over then g.winner = room.winner or 0 end
    return g
end

--- Keep the game, for coming back to it (not once it's over).
function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    local over = room and Room.view(room).over
    games.mosaic_room = room and not over and { id = room.id } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

function Room.kept(plugin) return HG().roomStore(plugin).mosaic_room end

--- Your win, in the board's history (once a game).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    if games.mosaic_won_room == room.id then return {} end
    games.mosaic_won_room = room.id
    games.stats.mosaic_hub_wins = (games.stats.mosaic_hub_wins or 0) + 1
    local v = Room.view(room)
    local title = room.resigned and T(_("against %1, who gave up"), HG().name(Room.other(room)))
        or T(_("%1, against %2"), Mo().result(v.players[1].score, v.players[2].score), HG().name(Room.other(room)))
    return Board().record(plugin, { kind = "mosaic", set = { title = title } })
end

---------------------------------------------------------------- playing

function Room.fetch(plugin, room, cb)
    HG().request(plugin, "GET", "/api/v1/games/" .. room.id .. "/events?after=" .. room.seq, nil, function(code, data)
        cb(code == 200 and data or nil)
    end)
end

--- Take the news: returns the lines to show and whether to flash (a round scored, the end).
function Room.take(plugin, room, data)
    if data.gone then return { _("This game has closed.") }, false end
    local was_over, was_round = Room.view(room).over, room.g.round
    local lines = Room.apply(room, data)
    if room.winner == room.me and not room.recorded then
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    Room.keep(plugin, room)
    return lines, (Room.view(room).over and not was_over) or room.g.round ~= was_round
end

--- Take every `kind` from `from` for `row`: sent to the hub; done(note) once it's answered ("" when it went; the move
--- itself comes back as news).
function Room.lay(plugin, room, from, kind, row, done)
    if room.sending then return done(nil) end
    if #room.players < 2 then return done(_("Wait for someone to join.")) end
    if room.broken then return done(_("This game can't go on here.")) end
    if Room.view(room).over then return done(_("The game is over.")) end
    if room.g.turn ~= Room.mine(room) then return done(T(_("It's %1's turn."), HG().name(Room.other(room)))) end
    -- (played on a copy: whose turn is next, and the end, go with the move)
    local after = copy(room.g)
    local move, why = Mo().take(after, from, kind, row)
    if not move then return done(why == "doesn't fit" and _("Those tiles don't fit that row.") or _("Those tiles aren't there.")) end
    local body = { kind = "move", after = room.seq, body = { from = from, kind = kind, row = row }, turn = room.players[after.turn] }
    if after.over then
        body.over = { winner = after.winner == 0 and 0 or room.players[after.winner], scores = { after.players[1].score, after.players[2].score } }
    end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", body, function(code, data)
        room.sending = false
        local why2 = type(data) == "table" and data.error
        if code == 200 then
            -- (the hub's lists: the scores as they'll stand once this move is played)
            local g = { scores = {}, round = after.round }
            for i, p in ipairs(room.players) do if i <= 2 then g.scores[tostring(p)] = after.players[i].score end end
            if after.over then g.winner = body.over.winner end
            HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/glance", { glance = g }, function() end)
            return done("")
        end
        if why2 == "stale" or why2 == "not_your_turn" then return done(_("The table changed. Have another look.")) end
        if why2 == "over" then return done(_("The game is over.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Give up: the other wins. done(note).
function Room.resign(plugin, room, done)
    if Room.view(room).over then return done(nil) end
    local winner = Room.other(room)
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "resign", body = { by = room.me }, over = { winner = winner or 0, resigned = room.me } }, function(code)
            done(code == 200 and "" or _("Couldn't reach your hub. Try again."))
        end)
end

---------------------------------------------------------------- choosing a game (gzreader_hubgames.lua)

function Room.open(plugin, id, join, on_open) return HG().open(plugin, Room, id, join, on_open) end
function Room.start(plugin, on_open) return HG().start(plugin, Room, on_open) end
function Room.choices(list, me) return HG().choices(list, me, Room.KIND) end
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Mosaic with someone on your hub"), on_open) end

return Room
