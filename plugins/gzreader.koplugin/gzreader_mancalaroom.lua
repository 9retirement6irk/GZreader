--[[--
Mancala with another person on the device hub: a game for two, taking turns
(gzreader_hubgames.lua; the rules are gzreader_mancala.lua's).

Whoever starts the game is seat 1 (pits 1-6 and store 7 of the board's
list) and plays first; whoever joins is seat 2 (pits 8-13, store 14). The
hub only lets the person whose turn it is move, and only on top of the
newest event, so two moves can't cross. A move is `{ kind = "move", body =
{ pit } }` with the board's pit number and `turn` = who's next; the move
that ends the game also carries `over = { winner, stores }` (winner: the
person's number on the hub, 0 for a draw).

Every device plays every move again from the start, in the hub's order,
with the same rules (Mancala.sow): the board is never sent, only the pits
sown. A move that isn't allowed by this device's rules stops the game here
with a note (another GZreader's rules: room.broken). Give up ends the game
with the other the winner.

Each device sees its own pits along the bottom: Room.view() turns the
board round for seat 2 (pit i and pit i + 7 change places), so the screen
draws a room just as it draws a game against the computer.

Kept: store.games.mancala_room = { id } (the game you're in, for coming
back to it).
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "mancala",
    RULES = 1,
    SEATS = 2,
    TURNS = true, -- (made with turn = whoever starts it)
}

local function Ma() return require("gzreader_mancala") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

function Room.setup()
    return { rules = Room.RULES, seats = Room.SEATS }
end

--- A room from the hub's game, for person `me`. Returns room, or nil and why.
function Room.new(game, me)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    local room = { id = tonumber(game.id), me = me, by = tonumber(game.by), players = {}, seq = 0, state = game.state }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    Room.reset(room)
    return room
end

--- Back to the first event (the screen replays the game from there).
function Room.reset(room)
    room.seq, room.g, room.winner, room.last, room.broken, room.resigned = 0, Ma().new(1), nil, nil, nil, nil
end

--- Your seat (1 or 2; nil if you're not playing).
function Room.mine(room)
    for i, p in ipairs(room.players) do if p == room.me and i <= 2 then return i end end
end

function Room.other(room)
    local s = Room.mine(room)
    return s and room.players[3 - s] or room.players[1]
end

--- The board's pit for one of the view's (and the other way round: the turn is its own inverse).
function Room.turned(room, pit)
    if Room.mine(room) ~= 2 then return pit end
    return (pit + 6) % 14 + 1
end

--- The game as this device draws it: your pits 1-6 and store 7, the other's 8-14;
--- turn 1 when it's yours; winner 1 you, 2 the other, 0 a draw.
function Room.view(room)
    local g = room.g
    local pits = {}
    for i = 1, 14 do pits[i] = g.pits[Room.turned(room, i)] end
    local mine = Room.mine(room) or 1
    local winner = g.winner
    if winner and winner ~= 0 then winner = winner == mine and 1 or 2 end
    if room.resigned then winner = room.resigned == room.me and 2 or 1 end
    return { pits = pits, turn = g.turn == mine and 1 or 2, over = g.over or room.resigned ~= nil or room.state == "over", winner = winner, moves = g.moves }
end

--- Is it your turn, with someone to play against?
function Room.myTurn(room)
    return #room.players >= 2 and not room.broken and not Room.view(room).over and room.g.turn == Room.mine(room)
end

local function stones(n)
    return n == 1 and _("1 stone") or T(_("%1 stones"), n)
end

--- A move in words, from where you sit.
function Room.moveText(room, what)
    local mine = what.player == Room.mine(room)
    local vp = Room.turned(room, what.pit)
    local number = vp >= 8 and 14 - vp or vp
    local who = HG().name(room.players[what.player])
    local line = mine and T(_("You sowed %1 from pit %2."), stones(what.count), number)
        or T(_("%1 sowed %2 from pit %3."), who, stones(what.count), number)
    if what.captured then line = line .. " " .. (mine and T(_("You captured %1."), what.captured) or T(_("%1 captured %2."), who, what.captured)) end
    if what.again and not what.swept then line = line .. " " .. (mine and _("You go again.") or T(_("%1 goes again."), who)) end
    if what.swept then
        local n, owner = what.swept.count, HG().name(room.players[what.swept.player])
        if what.swept.player ~= Room.mine(room) then
            line = line .. " " .. (n == 1 and T(_("The stone left on %1's side goes to their store."), owner)
                or T(_("The %1 stones left on %2's side go to their store."), n, owner))
        else
            line = line .. " " .. (n == 1 and _("The stone left on your side goes to your store.") or T(_("The %1 stones left on your side go to your store."), n))
        end
    end
    return line
end

--- How it ended, said.
function Room.overText(room)
    local v = Room.view(room)
    local other = HG().name(Room.other(room))
    if room.resigned then
        return room.resigned == room.me and T(_("You gave up. %1 wins."), other) or T(_("%1 gave up. You win!"), other)
    end
    local line = T(_("The game is over: you %1, %2 %3."), v.pits[7], other, v.pits[14]) .. " "
    if v.winner == 1 then return line .. _("You win!") end
    if v.winner == 2 then return line .. T(_("%1 wins."), other) end
    return line .. _("A draw.")
end

--- Take the hub's news: who joined, the moves (each played again here), a
--- give-up. Returns the lines to show (newest last).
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
            elseif e.kind == "move" and not room.broken and not room.resigned then
                local seat
                for i, p in ipairs(room.players) do if p == by and i <= 2 then seat = i end end
                local what
                if seat and seat == room.g.turn then what = Ma().sow(room.g, tonumber(body.pit)) end
                if what then
                    room.last = what
                    lines[#lines + 1] = Room.moveText(room, what)
                    if room.g.over then
                        room.winner = room.g.winner == 0 and 0 or room.players[room.g.winner]
                        lines[#lines + 1] = Room.overText(room)
                    end
                else
                    room.broken = true
                    lines[#lines + 1] = T(_("A move from %1 doesn't follow this GZreader's rules. Update GZreader on both devices and start again."), HG().name(by))
                end
            elseif e.kind == "closed" then
                room.state = "over"
                lines[#lines + 1] = _("This game was closed on the hub.")
            elseif e.kind == "resign" and not room.resigned and not room.g.over then
                room.resigned = by
                room.winner = by == room.players[1] and room.players[2] or room.players[1]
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

--- What the screen's labels and banner say: { banner, top, bottom }.
function Room.labels(room)
    local v = Room.view(room)
    local other = #room.players >= 2 and HG().name(Room.other(room)) or nil
    local banner = other and T(_("with %1"), other) or _("waiting for someone to join")
    local top = other and T(_("%1 · %2 in their store (left)"), other:upper(), v.pits[14]) or _("WAITING FOR SOMEONE TO JOIN")
    local bottom = T(_("YOU · %1 in your store (right)"), v.pits[7])
    if not v.over and not room.broken and other then
        if v.turn == 1 then bottom = bottom .. " · " .. _("your turn") else top = top .. " · " .. _("their turn") end
    end
    return { banner = banner, top = top, bottom = bottom }
end

--- Keep the game, for coming back to it (not once it's over).
function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    local over = room and (room.state == "over" or room.winner ~= nil or room.resigned ~= nil)
    games.mancala_room = room and not over and { id = room.id } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

function Room.kept(plugin) return HG().roomStore(plugin).mancala_room end

--- Your win, in the board's history (once a game).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    if games.mancala_won_room == room.id then return {} end
    games.mancala_won_room = room.id
    games.stats.mancala_hub_wins = (games.stats.mancala_hub_wins or 0) + 1
    local v = Room.view(room)
    local title = room.resigned and T(_("against %1, who gave up"), HG().name(Room.other(room)))
        or T(_("%1, against %2"), Ma().result(v.pits[7], v.pits[14]), HG().name(Room.other(room)))
    return Board().record(plugin, { kind = "mancala", set = { title = title } })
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
    if room.winner == room.me and not room.recorded then
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    Room.keep(plugin, room)
    return lines, Room.view(room).over and not was_over
end

--- Sow from the view's pit `vpit` (1-6): sent to the hub; done(note) once
--- it's answered ("" when it went; the move itself comes back as news).
function Room.sow(plugin, room, vpit, done)
    if room.sending then return done(nil) end
    if #room.players < 2 then return done(_("Wait for someone to join.")) end
    if room.broken then return done(_("This game can't go on here.")) end
    if Room.view(room).over then return done(_("The game is over.")) end
    if room.g.turn ~= Room.mine(room) then return done(T(_("It's %1's turn."), HG().name(Room.other(room)))) end
    if type(vpit) ~= "number" or vpit < 1 or vpit > 6 then return done(_("Your pits are the bottom row.")) end
    local pit = Room.turned(room, vpit)
    -- (played on a copy: whose turn is next, and the end, go with the move)
    local copy = { pits = {}, turn = room.g.turn, moves = room.g.moves }
    for i = 1, 14 do copy.pits[i] = room.g.pits[i] end
    local what = Ma().sow(copy, pit)
    if not what then return done(_("That pit is empty.")) end
    local body = { kind = "move", after = room.seq, body = { pit = pit }, turn = room.players[copy.turn] }
    if copy.over then
        body.over = { winner = copy.winner == 0 and 0 or room.players[copy.winner], stores = { copy.pits[7], copy.pits[14] } }
    end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", body, function(code, data)
        room.sending = false
        local why = type(data) == "table" and data.error
        if code == 200 then return done("") end
        if why == "stale" or why == "not_your_turn" then return done(_("The board changed. Have another look.")) end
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
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Mancala with someone on your hub"), on_open) end

return Room
