--[[--
Battleship with another person on the device hub: a game for two, a shot a
turn (gzreader_hubgames.lua; the rules are gzreader_battleship.lua's).

Neither Kindle ever has the other's fleet. Each player's device hands its
fleet to the hub to keep (an event of kind `fleet` with `keep = { ["34"] =
ship id, … }`: gzhub/games.py's keeps), and a shot asks the hub what's
there: `{ kind = "move", body = { at = square }, probe = { of = the other,
key = "34" }, turn = the other }`. The hub writes what it found into the
shot's body (`found`: the ship's number, or nothing: water) for both
players alike, and never takes a `found` a device wrote itself. So a shot
is answered at once, whether or not the other's Kindle is on, and a person
with two Kindles has the same fleet on both. When the game is over the hub
shows both fleets (`kept`), so the loser sees what was left.

Whoever starts the game is seat 1 and fires first, once both fleets are
placed. Every device plays every shot again from the start, in the hub's
order. The shot that sinks the last ship ends the game: a device that sees
it tells the hub (kind `end`, `over = { winner, shots }`). Give up ends it
with the other the winner.

This needs a hub that keeps (`game.keeps`); an older hub says so
(why "hub_older").

Kept: store.games.battleship_room = { id, fleet (yours, until the hub has it) }.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "battleship",
    RULES = 1,
    SEATS = 2,
    TURNS = true, -- (made with turn = whoever starts it)
}

local function B() return require("gzreader_battleship") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

function Room.setup()
    return { rules = Room.RULES, seats = Room.SEATS }
end

--- A room from the hub's game, for person `me` (`kept`: what this device kept of it). Returns room, or nil and why.
function Room.new(game, me, kept)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    if game.keeps ~= true then return nil, "hub_older" end
    local room = { id = tonumber(game.id), me = me, by = tonumber(game.by), players = {}, seq = 0, state = game.state, turn = tonumber(game.turn) }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    -- your fleet: the one the hub keeps for you; before that, the one this device kept, or a new one
    local placed = B().fromKeep(game.my_keep)
    room.placed = placed ~= nil
    room.fleet = placed or (type(kept) == "table" and B().valid(kept.fleet) and kept.fleet) or Room.newFleet(room)
    Room.reset(room)
    Room.tell(room, game)
    return room
end

function Room.newFleet(room)
    room.shuffles = (room.shuffles or 0) + 1
    return B().random(require("gzreader_puzzles").rng("battleship room:" .. tostring(room.id) .. ":" .. tostring(room.me) .. ":" .. os.time() .. ":" .. room.shuffles))
end

--- Back to the first event (the screen replays the game from there).
function Room.reset(room)
    room.seq, room.seas, room.ready, room.winner, room.last, room.broken, room.resigned = 0, { B().sea(), B().sea() }, {}, nil, nil, nil, nil
end

--- What the hub says beside the events: whose turn, who has a fleet there, and once it's over both fleets.
function Room.tell(room, data)
    if data.state then room.state = data.state end
    if data.state ~= "over" and data.turn ~= nil then room.turn = tonumber(data.turn) end
    for _i, p in ipairs(type(data.keepers) == "table" and data.keepers or {}) do
        room.ready[tonumber(p) or 0] = true
        if tonumber(p) == room.me then room.placed = true end
    end
    if type(data.kept) == "table" then
        local other = Room.other(room)
        room.revealed = other and B().fromKeep(data.kept[tostring(other)]) or room.revealed
    end
end

--- Your seat (1 or 2; nil if you're not playing).
function Room.mine(room)
    for i, p in ipairs(room.players) do if p == room.me and i <= 2 then return i end end
end

function Room.other(room)
    local s = Room.mine(room)
    return s and room.players[3 - s] or room.players[1]
end

local function seatOf(room, who)
    for i, p in ipairs(room.players) do if p == who and i <= 2 then return i end end
end

--- The game as this device draws it: { mine (your fleet), out (your shots), back (theirs at you),
--- placed, their_ready, my_turn, over, winner (1 you, 2 the other), revealed (their fleet, once over) }.
function Room.view(room)
    local seat = Room.mine(room) or 1
    local other = Room.other(room)
    local over = room.winner ~= nil or room.resigned ~= nil or room.state == "over"
    local winner
    if room.resigned then winner = room.resigned == room.me and 2 or 1
    elseif room.winner then winner = room.winner == room.me and 1 or 2 end
    local both = room.placed and other ~= nil and room.ready[other] == true
    return { mine = room.fleet, out = room.seas[seat], back = room.seas[3 - seat], placed = room.placed,
        their_ready = other ~= nil and room.ready[other] == true, over = over, winner = winner, revealed = over and room.revealed or nil,
        my_turn = both and not over and not room.broken and #room.players >= 2 and room.turn == room.me }
end

function Room.myTurn(room) return Room.view(room).my_turn end

--- A shot in words, from where you sit.
function Room.shotText(room, by, what)
    local mine = by == room.me
    local who = HG().name(by)
    local at = B().name(what.cell)
    local line
    if not what.hit then line = mine and T(_("%1: a miss."), at) or T(_("%1 fired at %2: a miss."), who, at)
    elseif what.sunk then
        line = mine and T(_("%1: a hit. You sank their %2!"), at, B().shipName(what.ship)) or T(_("%1 fired at %2 and sank your %3."), who, at, B().shipName(what.ship))
    else line = mine and T(_("%1: a hit!"), at) or T(_("%1 fired at %2: a hit."), who, at) end
    return line
end

--- How it ended, said.
function Room.overText(room)
    local v = Room.view(room)
    local other = HG().name(Room.other(room))
    if room.resigned then
        return room.resigned == room.me and T(_("You gave up. %1 wins."), other) or T(_("%1 gave up. You win!"), other)
    end
    if v.winner == 1 then return T(_("You sank %1's whole fleet in %2 shots. You win!"), other, v.out.count) end
    if v.winner == 2 then return T(_("%1 sank your whole fleet. %1 wins."), other) end
    return _("The game is over.")
end

--- Take the hub's news: who joined, the fleets placed, the shots (each played again here), a give-up.
--- Returns the lines to show (newest last).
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
                if by ~= room.me then lines[#lines + 1] = T(_("%1 joined."), HG().name(by)) end
            elseif e.kind == "fleet" then
                room.ready[by or 0] = true
                if by == room.me then room.placed = true
                else lines[#lines + 1] = T(_("%1's fleet is in place."), HG().name(by)) end
            elseif e.kind == "move" and not room.broken and not room.resigned and not room.winner then
                local seat = seatOf(room, by)
                local what = seat and B().mark(room.seas[seat], tonumber(body.at), body.found)
                if what then
                    room.last = { by = by, cell = what.cell }
                    lines[#lines + 1] = Room.shotText(room, by, what)
                    if what.won then
                        room.winner = by
                        lines[#lines + 1] = Room.overText(room)
                    end
                else
                    room.broken = true
                    lines[#lines + 1] = T(_("A shot from %1 doesn't follow this GZreader's rules. Update GZreader on both devices and start again."), HG().name(by))
                end
            elseif e.kind == "skip" then
                lines[#lines + 1] = T(_("%1's turn was skipped."), HG().name(tonumber(body.who)))
            elseif e.kind == "closed" then
                room.state = "over"
                lines[#lines + 1] = _("This game was closed on the hub.")
            elseif e.kind == "resign" and not room.resigned and not room.winner then
                room.resigned = by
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
    Room.tell(room, data)
    return lines
end

--- What the screen's banner and labels say: { banner, top (their sea), bottom (yours) }.
function Room.labels(room)
    local v = Room.view(room)
    local other = #room.players >= 2 and HG().name(Room.other(room)) or nil
    local banner = other and T(_("with %1"), other) or _("waiting for someone to join")
    local top
    if not other then top = _("WAITING FOR SOMEONE TO JOIN")
    elseif not v.their_ready then top = T(_("%1 IS PLACING THEIR FLEET"), other:upper())
    else top = T(_("%1'S SEA · %2 of 5 sunk"), other:upper(), v.out.down) end
    local bottom = T(_("YOUR FLEET · %1 of 5 sunk"), v.back.down)
    if v.my_turn then top = top .. " · " .. _("your turn: fire")
    elseif other and v.placed and v.their_ready and not v.over and not room.broken then bottom = bottom .. " · " .. T(_("%1's turn"), other) end
    return { banner = banner, top = top, bottom = bottom }
end

--- What the hub's lists show of it (its glance): each player's hits, and the winner once it's over.
function Room.glance(room)
    local scores = {}
    for i, p in ipairs(room.players) do if i <= 2 then scores[tostring(p)] = B().hitCount(room.seas[i]) end end
    local g = { scores = scores }
    local v = Room.view(room)
    if v.over then
        g.winner = room.winner or 0
        if room.resigned then g.winner = (room.players[1] == room.resigned and room.players[2] or room.players[1]) or 0 end
    end
    return g
end

--- Keep the game, for coming back to it (not once it's over); your fleet with it until the hub has it.
function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    local over = room and Room.view(room).over
    games.battleship_room = room and not over and { id = room.id, fleet = (not room.placed) and room.fleet or nil } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

function Room.kept(plugin) return HG().roomStore(plugin).battleship_room end

--- Your win, in the board's history (once a game).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    if games.battleship_won_room == room.id then return {} end
    games.battleship_won_room = room.id
    games.stats.battleship_hub_wins = (games.stats.battleship_hub_wins or 0) + 1
    local v = Room.view(room)
    local title = room.resigned and T(_("against %1, who gave up"), HG().name(Room.other(room)))
        or T(_("%1, against %2"), B().result(v.out.count), HG().name(Room.other(room)))
    return Board().record(plugin, { kind = "battleship", set = { title = title } })
end

---------------------------------------------------------------- playing

function Room.fetch(plugin, room, cb)
    HG().request(plugin, "GET", "/api/v1/games/" .. room.id .. "/events?after=" .. room.seq, nil, function(code, data)
        cb(code == 200 and data or nil)
    end)
end

--- Take the news: returns the lines to show and whether to flash (the end).
function Room.take(plugin, room, data)
    if data.gone then return { _("This game has closed.") }, false end
    local was_over = Room.view(room).over
    local lines = Room.apply(room, data)
    -- (the last ship sunk: the hub is told the game is over, by whichever device sees it first)
    if room.winner and room.state ~= "over" and not room.ending then
        room.ending = true
        local seat = seatOf(room, room.winner) or 1
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
            { kind = "end", body = { winner = room.winner }, over = { winner = room.winner, shots = room.seas[seat].count } }, function(code)
                if code == 200 then
                    room.state = "over"
                    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/glance", { glance = Room.glance(room) }, function() end)
                else room.ending = nil end
            end)
    end
    if room.winner == room.me and not room.recorded then
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    Room.keep(plugin, room)
    return lines, Room.view(room).over and not was_over
end

--- Your fleet somewhere else, before it's placed. Returns true when it moved.
function Room.shuffle(plugin, room)
    if room.placed then return false end
    room.fleet = Room.newFleet(room)
    Room.keep(plugin, room)
    return true
end

--- Place your fleet: the hub keeps it. done(note) ("" when it went).
function Room.place(plugin, room, done)
    if room.placed then return done("") end
    if room.sending then return done(nil) end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", { kind = "fleet", body = { ships = #room.fleet }, keep = B().keep(room.fleet) }, function(code, data)
        room.sending = false
        local why = type(data) == "table" and data.error
        if code == 200 or why == "kept_already" then
            room.placed = true
            Room.keep(plugin, room)
            return done("")
        end
        if why == "over" then return done(_("The game is over.")) end
        if code == 400 then return done(_("Your hub needs updating to play Battleship.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Fire at `cell` of the other's sea: sent to the hub; done(note) once it's answered
--- ("" when it went; the shot itself, with what it found, comes back as news).
function Room.fire(plugin, room, cell, done)
    if room.sending then return done(nil) end
    local v = Room.view(room)
    local other = Room.other(room)
    if #room.players < 2 then return done(_("Wait for someone to join.")) end
    if room.broken then return done(_("This game can't go on here.")) end
    if v.over then return done(_("The game is over.")) end
    if not v.placed then return done(_("Place your fleet first.")) end
    if not v.their_ready then return done(T(_("%1 is still placing their fleet."), HG().name(other))) end
    if room.turn ~= room.me then return done(T(_("It's %1's turn."), HG().name(other))) end
    if not B().name(cell) then return done(_("Fire at a square of their sea.")) end
    if B().shot(v.out, cell) then return done(T(_("You've fired at %1 already."), B().name(cell))) end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "move", after = room.seq, body = { at = cell }, probe = { of = other, key = tostring(cell) }, turn = other }, function(code, data)
            room.sending = false
            local why = type(data) == "table" and data.error
            if code == 200 then return done("") end
            if why == "stale" or why == "not_your_turn" then return done(_("The sea changed. Have another look.")) end
            if why == "no_keep" then return done(T(_("%1 is still placing their fleet."), HG().name(other))) end
            if why == "over" then return done(_("The game is over.")) end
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
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Battleship with someone on your hub"), on_open) end

return Room
