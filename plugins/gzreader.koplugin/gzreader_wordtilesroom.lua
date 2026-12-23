--[[--
Word Tiles with people on the device hub: a game for 2, 3 or 4, taking
turns (gzreader_hubgames.lua; the rules are gzreader_wordtiles.lua's).

The hub keeps the bag: the game is made with every tile as its deck, which
the hub shakes and keeps, and with hands (`setup.hands`), so the hub knows
what each player holds and nobody else does. Each player draws their first
seven privately (the others see only "drew 7"). A turn is a `move` on top
of the newest event, with `turn` = who's next, in seat order:

- play: `body = { type = "play", tiles = { { i, l, b } } }`, the tiles
  spent from the rack (`spend`, shown to everyone: a blank is "?"), and as
  many drawn again (`draw`), privately, in the same request;
- swap: `body = { type = "swap", n }`, the tiles spent secretly, put back
  in the bag (`back`) and as many drawn;
- pass: `body = { type = "pass" }`.

Give up is a `resign` event: that player is out, and with one left the
game is over. The turn that ends the game carries `over = { reason ("out",
"stuck" or "resign"), by }`; once it's over the hub shows every hand, and
every device counts the tiles left the same way (WT.final).

Every device plays every event again from the start, in the hub's order,
and checks it: a play's tiles must be the ones spent, make words in the
word list, and be laid by the player whose turn it is; a player never holds
more than seven. Anything else stops the game here with a note
(room.broken). The score is always worked out here, never taken from the
event.

A turn limit (`setup.pace`, days: the hub's): a turn that's taken longer
may be skipped by another player (a hub `skip` event: a pass by the late
one). After each of your turns, and once the game is counted, the device
tells the hub what the game looks like (its glance: scores, which squares
are filled, and at the end the final scores and the winner), for the lists
of games and the wins against each friend (gzreader_gamefriends.lua).

Kept: store.games.wordtiles_room = { id } (the game you're in).
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "wordtiles",
    RULES = 1,
    TURNS = true,
    SEAT_CHOICES = { 2, 3, 4 },
}

local function WT() return require("gzreader_wordtiles") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

function Room.setup(seats, pace)
    seats = tonumber(seats) or 2
    return { rules = Room.RULES, seats = seats, hands = true, draw = "any", deck = { items = WT().fullBag() }, pace = tonumber(pace) }
end

function Room.new(game, me)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    local room = { id = tonumber(game.id), me = me, by = tonumber(game.by), players = {}, seats = tonumber(setup.seats) or tonumber(game.seats) or 2,
        state = game.state, pace = tonumber(game.pace) }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    Room.reset(room)
    return room
end

--- Back to the first event (the screen plays the game again from there).
function Room.reset(room)
    room.seq, room.board, room.rack, room.left = 0, WT().EMPTY, "", 100
    room.scores, room.held, room.drew, room.resigned = {}, {}, {}, {}
    room.turn, room.scoreless, room.over, room.winner, room.final, room.lost = nil, 0, nil, nil, nil, nil
    room.last, room.broken, room.ended, room.drawing = nil, nil, nil, nil
end

local function index(list, x)
    for i, v in ipairs(list) do if v == x then return i end end
end

--- The players still playing, in seat order.
function Room.active(room)
    local out = {}
    for _i, p in ipairs(room.players) do if not room.resigned[p] then out[#out + 1] = p end end
    return out
end

--- Whose turn comes after player p's.
function Room.after(room, p)
    local act = Room.active(room)
    if #act == 0 then return nil end
    local at = index(room.players, p) or 0
    for k = 1, #room.players do
        local q = room.players[(at + k - 1) % #room.players + 1]
        if not room.resigned[q] then return q end
    end
end

function Room.full(room) return #room.players >= room.seats end

--- Is it your turn, with everyone here and your tiles drawn?
function Room.myTurn(room)
    return Room.full(room) and not room.broken and not room.over and room.state ~= "over" and room.turn == room.me and #room.rack > 0
end

local function name(room, p)
    if p == room.me then return _("You") end
    return HG().name(p)
end

--- "CAT and AT" (a turn's words).
local function wordList(words)
    local list = {}
    for _i, w in ipairs(words or {}) do list[#list + 1] = w.word end
    if #list <= 1 then return list[1] or "" end
    return T(_("%1 and %2"), table.concat(list, ", ", 1, #list - 1), list[#list])
end
Room.wordList = wordList

--- A turn in words.
function Room.turnText(room, p, what)
    local who = name(room, p)
    if what.kind == "play" then
        local line = p == room.me and T(_("You played %1 for %2."), wordList(what.words), what.score)
            or T(_("%1 played %2 for %3."), who, wordList(what.words), what.score)
        if what.all then line = line .. " " .. T(_("All seven tiles: %1 more!"), WT().ALL) end
        return line
    elseif what.kind == "swap" then
        return p == room.me and T(_("You swapped %1 tiles."), what.n) or T(_("%1 swapped %2 tiles."), who, what.n)
    end
    return p == room.me and _("You passed.") or T(_("%1 passed."), who)
end

local function broken(room, lines, p)
    room.broken = true
    lines[#lines + 1] = T(_("A turn from %1 doesn't follow this GZreader's rules. Update GZreader on every device and start again."), HG().name(p))
end

--- How it ended, said.
function Room.overText(room)
    if not room.final then
        if room.over then return _("The game is over. Counting the tiles left…") end
        return ""
    end
    local parts = {}
    for _i, p in ipairs(room.players) do parts[#parts + 1] = T(_("%1 %2"), name(room, p), room.final[p] or 0) end
    if room.ended == "closed" then return T(_("This game was closed on the hub: %1. Nobody wins."), table.concat(parts, ", ")) end
    local line = T(_("The game is over: %1."), table.concat(parts, ", ")) .. " "
    if room.ended == "resign" then
        if room.winner == room.me then return line .. _("The others gave up, so you win!") end
        if room.winner and room.winner ~= 0 then return line .. T(_("%1 wins: the others gave up."), HG().name(room.winner)) end
    end
    if room.winner == room.me then return line .. _("You win!") end
    if room.winner and room.winner ~= 0 then return line .. T(_("%1 wins."), HG().name(room.winner)) end
    return line .. _("A draw.")
end

--- The end counted, once every hand is known (the hub shows them when it's over).
local function count(room, hands)
    if room.final or not room.over then return end
    if room.ended == "closed" then
        -- (closed on the hub's page: the scores as they stood, nobody winning)
        room.final = {}
        for _i, p in ipairs(room.players) do room.final[p] = room.scores[p] or 0 end
        room.winner = 0
        return
    end
    if room.ended == "resign" then
        local act = Room.active(room)
        room.final = {}
        for _i, p in ipairs(room.players) do room.final[p] = room.scores[p] or 0 end
        room.winner = act[1] or 0
        return
    end
    if type(hands) ~= "table" then return end
    local scores, racks, out = {}, {}, nil
    for k, p in ipairs(room.players) do
        scores[k] = room.scores[p] or 0
        local h = hands[tostring(p)]
        racks[k] = type(h) == "table" and table.concat(h) or ""
        if room.ended_by == p and room.ended == "out" then out = k end
    end
    local final, winner, lost = WT().final(scores, racks, out)
    room.final, room.lost = {}, {}
    for k, p in ipairs(room.players) do room.final[p], room.lost[p] = final[k], lost[k] end
    room.winner = winner == 0 and 0 or room.players[winner]
end

--- Take the hub's news: who joined, the draws, the turns (each checked and
--- played again here), a give-up, the end. Returns the lines to show.
function Room.apply(room, data)
    local Wt = WT()
    local lines = {}
    local function resign(p)
        if room.resigned[p] then return end
        room.resigned[p] = true
        lines[#lines + 1] = p == room.me and _("You gave up.") or T(_("%1 gave up."), HG().name(p))
        if #Room.active(room) <= 1 then
            room.over, room.ended, room.ended_by = true, "resign", p
        elseif room.turn == p then
            room.turn = Room.after(room, p)
        end
    end
    for _i, e in ipairs(type(data.events) == "table" and data.events or {}) do
        local seq, p, body = tonumber(e.seq) or 0, tonumber(e.by), type(e.body) == "table" and e.body or {}
        if seq > room.seq then
            room.seq = seq
            if room.turn == nil then room.turn = room.players[1] end
            if e.kind == "join" then
                if p and not index(room.players, p) then room.players[#room.players + 1] = p end
                if p ~= room.me then
                    lines[#lines + 1] = Room.full(room) and room.turn == room.me and T(_("%1 joined. Everyone's here: your turn."), HG().name(p))
                        or T(_("%1 joined."), HG().name(p))
                end
            elseif room.broken then
                room.skipped = (room.skipped or 0) + 1 -- (stopped: nothing more is taken)
            elseif e.kind == "draw" and p then
                local items = type(e.mine) == "table" and type(e.mine.items) == "table" and e.mine.items or nil
                local n = items and #items or tonumber(body.count) or (type(body.items) == "table" and #body.items) or 0
                room.held[p] = (room.held[p] or 0) + n
                room.drew[p] = true
                room.left = tonumber(body.left) or room.left
                if room.held[p] > Wt.RACK then broken(room, lines, p)
                elseif p == room.me and items then room.rack = room.rack .. table.concat(items) end
            elseif e.kind == "move" and p and body.type == "resign" and not room.over then
                resign(p)
            elseif e.kind == "move" and p then
                if p ~= room.turn or room.over then
                    broken(room, lines, p)
                else
                    local kind = body.type
                    local what = { kind = kind, score = 0 }
                    if kind == "play" then
                        local tiles = {}
                        for _j, t in ipairs(type(body.tiles) == "table" and body.tiles or {}) do
                            if type(t) == "table" then tiles[#tiles + 1] = { i = tonumber(t.i), l = tostring(t.l or ""), blank = t.b == true } end
                        end
                        local got = #tiles > 0 and Wt.check(room.board, tiles) or nil
                        local spent = type(e.spent) == "table" and e.spent or {}
                        local want = Wt.spent(tiles)
                        table.sort(want); local sorted = {}
                        for _j, x in ipairs(spent) do sorted[#sorted + 1] = tostring(x) end
                        table.sort(sorted)
                        if not got or table.concat(want) ~= table.concat(sorted) or #tiles > (room.held[p] or 0) then
                            broken(room, lines, p)
                        else
                            room.board = Wt.lay(room.board, tiles)
                            room.scores[p] = (room.scores[p] or 0) + got.score
                            room.held[p] = room.held[p] - #tiles
                            if p == room.me then room.rack = Wt.without(room.rack, Wt.spent(tiles)) or "" end
                            room.scoreless = 0
                            what.words, what.score, what.all, what.tiles = got.words, got.score, got.all, tiles
                        end
                    elseif kind == "swap" then
                        local n = tonumber(body.n) or 0
                        if n < 1 or n > (room.held[p] or 0) or room.left < Wt.RACK then
                            broken(room, lines, p)
                        else
                            room.held[p] = room.held[p] - n
                            room.left = room.left + n
                            if p == room.me then
                                local mine = type(e.mine) == "table" and type(e.mine.spent) == "table" and e.mine.spent or {}
                                room.rack = Wt.without(room.rack, mine) or ""
                            end
                            room.scoreless = room.scoreless + 1
                            what.n = n
                        end
                    else
                        what.kind = "pass"
                        room.scoreless = room.scoreless + 1
                    end
                    if not room.broken then
                        room.last = { player = p, kind = what.kind, tiles = what.tiles }
                        lines[#lines + 1] = Room.turnText(room, p, what)
                        if what.kind == "play" and room.held[p] == 0 and room.left == 0 then
                            room.over, room.ended, room.ended_by = true, "out", p
                        elseif room.scoreless >= 2 * #Room.active(room) then
                            room.over, room.ended, room.ended_by = true, "stuck", p
                        else
                            room.turn = Room.after(room, p)
                        end
                    end
                end
            elseif e.kind == "closed" and not room.over then
                room.state, room.over, room.ended = "over", true, "closed"
            elseif e.kind == "settings" and body.pace ~= nil then
                room.pace = tonumber(body.pace)
            elseif e.kind == "resign" and p and not room.over then
                resign(p)
            elseif e.kind == "skip" and not room.over and tonumber(body.who) == room.turn then
                -- (a late turn skipped by someone else, at the hub: a pass by the late one)
                local late = room.turn
                lines[#lines + 1] = late == room.me and _("Your turn took too long: it was skipped.")
                    or T(_("%1's turn took too long: it was skipped."), HG().name(late))
                room.scoreless = room.scoreless + 1
                if room.scoreless >= 2 * #Room.active(room) then
                    room.over, room.ended, room.ended_by = true, "stuck", late
                else
                    room.turn = Room.after(room, late)
                end
            end
        end
    end
    if tonumber(data.seq) then room.seq = math.max(room.seq, tonumber(data.seq)) end
    if type(data.players) == "table" then
        for _i, p in ipairs(data.players) do
            p = tonumber(p)
            if p and not index(room.players, p) then room.players[#room.players + 1] = p end
        end
    end
    if data.state then room.state = data.state end
    if room.state == "over" and not room.over then room.over, room.ended = true, "resign" end
    if room.over and not room.final then
        count(room, data.hands)
        if room.final then lines[#lines + 1] = Room.overText(room) end
    end
    return lines
end

--- The scores line: { { name, score, turn } } in seat order.
function Room.scores(room)
    local out = {}
    for _i, p in ipairs(room.players) do
        out[#out + 1] = { name = p == room.me and _("You") or HG().name(p), score = room.final and room.final[p] or room.scores[p] or 0,
            turn = not room.over and room.turn == p and Room.full(room), out = room.resigned[p], me = p == room.me }
    end
    return out
end

--- What the banner says.
function Room.banner(room)
    if not Room.full(room) then
        local more = room.seats - #room.players
        return more == 1 and _("waiting for 1 more player") or T(_("waiting for %1 more players"), more)
    end
    return T(_("with %1"), HG().namesOf(room.players, room.me))
end

function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    games.wordtiles_room = room and not room.over and room.state ~= "over" and { id = room.id } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

function Room.kept(plugin) return HG().roomStore(plugin).wordtiles_room end

--- Your win, in the board's history (once a game).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    if games.wordtiles_won_room == room.id then return {} end
    games.wordtiles_won_room = room.id
    games.stats.wordtiles_hub_wins = (games.stats.wordtiles_hub_wins or 0) + 1
    -- (a full table: four players; Full table, a friend trophy)
    if #room.players >= 4 then games.stats.wordtiles_full_wins = (games.stats.wordtiles_full_wins or 0) + 1 end
    local others = HG().namesOf(room.players, room.me)
    local title = room.ended == "resign" and T(_("against %1, who gave up"), others)
        or T(_("%1, against %2"), room.final[room.me] or 0, others)
    return Board().record(plugin, { kind = "wordtiles", set = { title = title } })
end

---------------------------------------------------------------- playing

function Room.fetch(plugin, room, cb)
    HG().request(plugin, "GET", "/api/v1/games/" .. room.id .. "/events?after=" .. room.seq, nil, function(code, data)
        cb(code == 200 and data or nil)
    end)
end

--- Your first seven, once you're in (and haven't drawn).
function Room.drawFirst(plugin, room, done)
    if room.drawing or room.drew[room.me] or room.over or room.broken or not index(room.players, room.me) then return done and done(nil) end
    room.drawing = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/draw", { count = WT().RACK, private = true }, function(code)
        room.drawing = false
        if done then done(code == 200 and "" or _("Couldn't reach your hub. Try again.")) end
    end)
end

--- Take the news: returns the lines to show and whether to flash (the end).
function Room.take(plugin, room, data)
    if data.gone then return { _("This game has closed.") }, false end
    local was = room.final ~= nil
    local lines = Room.apply(room, data)
    if room.final and room.winner == room.me and not room.recorded then
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    -- (the end posted, but the hands not in this answer yet: ask for them)
    if room.over and not room.final and room.state == "over" and not room.asking then
        room.asking = true
        Room.fetch(plugin, room, function(more) room.asking = false; if more then count(room, more.hands) end end)
    end
    Room.keep(plugin, room)
    pcall(Room.tell, plugin, room)
    return lines, room.final ~= nil and not was
end

--- What the game looks like now, for the hub's lists (its glance): { scores = { ["id"] = n },
--- board = 225 characters, "1" where a tile is, turn, and once counted final, winner }.
function Room.glance(room)
    local scores, board = {}, {}
    for _i, p in ipairs(room.players) do scores[tostring(p)] = (room.final and room.final[p]) or room.scores[p] or 0 end
    for i = 1, #(room.board or "") do
        local ch = room.board:sub(i, i)
        board[#board + 1] = (ch == "." or ch == " " or ch == "") and "0" or "1"
    end
    local g = { scores = scores, board = table.concat(board) }
    if room.final then g.final = true; g.winner = room.winner end
    return g
end

--- After news: tell the hub the game's glance when this device just played, or the game's just been counted.
function Room.tell(plugin, room)
    if room.broken then return end
    local due = (room.final and not room.told_final) or (room.last and room.last.player == room.me and room.told ~= room.seq)
    if not due then return end
    room.told = room.seq
    if room.final then room.told_final = true end
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/glance", { glance = Room.glance(room) }, function() end)
end

--- Skip the late turn (the hub says whether it is late). done(note): "" when it went.
function Room.skip(plugin, room, done)
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/skip", { skip = true }, function(code, data)
        if code == 200 then return done("") end
        local why = type(data) == "table" and data.error
        if why == "not_late" then
            return done(room.pace and T(_("That turn isn't late yet: a turn may take %1 days here."), room.pace) or _("This game has no turn limit."))
        end
        done(HG().whyText(why))
    end)
end

--- Send a turn: kind "play" (tiles), "swap" (letters) or "pass". done(note):
--- "" when it went (the turn itself comes back as news), else why not.
function Room.send(plugin, room, kind, arg, done)
    local Wt = WT()
    if room.sending then return done(nil) end
    if not Room.full(room) then return done(_("Wait for everyone to join.")) end
    if room.broken then return done(_("This game can't go on here.")) end
    if room.over then return done(_("The game is over.")) end
    if room.turn ~= room.me then return done(T(_("It's %1's turn."), HG().name(room.turn))) end
    local req = { kind = "move", after = room.seq, turn = nil }
    local scoreless = room.scoreless
    local over
    if kind == "play" then
        local got, why, bad = Wt.check(room.board, arg)
        if not got then return done(nil, why, bad) end
        local spent = Wt.spent(arg)
        if not Wt.without(room.rack, spent) then return done(_("Those tiles aren't on your rack.")) end
        local tiles = {}
        for _i, t in ipairs(arg) do tiles[#tiles + 1] = { i = t.i, l = t.l:upper(), b = t.blank or nil } end
        req.body, req.spend = { type = "play", tiles = tiles }, spent
        req.draw = math.min(#spent, room.left)
        if req.draw == 0 then req.draw = nil end
        scoreless = 0
        if #room.rack == #spent and room.left == 0 then over = { reason = "out", by = room.me } end
    elseif kind == "swap" then
        if room.left < Wt.RACK then return done(T(_("You can swap only while the bag has %1 tiles or more."), Wt.RACK)) end
        if #arg == 0 or not Wt.without(room.rack, arg) then return done(_("Choose the tiles to swap.")) end
        req.body, req.spend, req.secret, req.back, req.draw = { type = "swap", n = #arg }, arg, true, true, #arg
        scoreless = scoreless + 1
    else
        req.body = { type = "pass" }
        scoreless = scoreless + 1
    end
    if not over and scoreless >= 2 * #Room.active(room) then over = { reason = "stuck", by = room.me } end
    if over then req.over, req.draw = over, nil else req.turn = Room.after(room, room.me) end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", req, function(code, data)
        room.sending = false
        local why = type(data) == "table" and data.error
        if code == 200 then return done("") end
        if why == "stale" or why == "not_your_turn" then return done(_("The board changed. Have another look.")) end
        if why == "over" then return done(_("The game is over.")) end
        if why == "not_in_hand" then return done(_("The hub doesn't have those tiles on your rack.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Can you give up: in a game that's on, and not out of it already?
function Room.mayResign(room)
    return not room.over and not room.resigned[room.me]
end

--- Give up: you're out (with one player left, the game is over). done(note).
function Room.resign(plugin, room, done)
    -- (not twice: out already, the two still playing looked like all that were left, and their game was ended)
    if not Room.mayResign(room) then return done(nil) end
    local req = { kind = "resign", body = { by = room.me } }
    if room.turn == room.me and #Room.active(room) > 2 then
        -- (on your turn: a move, so the turn goes on to the next player)
        req = { kind = "move", after = room.seq, body = { type = "resign" }, turn = Room.after(room, room.me) }
    elseif #Room.active(room) <= 2 then
        local act = Room.active(room)
        local other = act[1] == room.me and act[2] or act[1]
        req.over = { reason = "resign", by = room.me, winner = other or 0 }
    end
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", req, function(code)
        done(code == 200 and "" or _("Couldn't reach your hub. Try again."))
    end)
end

---------------------------------------------------------------- choosing a game (gzreader_hubgames.lua)

function Room.open(plugin, id, join, on_open) return HG().open(plugin, Room, id, join, on_open) end
function Room.start(plugin, on_open, seats) return HG().start(plugin, Room, on_open, seats) end
function Room.choices(list, me) return HG().choices(list, me, Room.KIND) end
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Word Tiles with people on your hub"), on_open) end

return Room
