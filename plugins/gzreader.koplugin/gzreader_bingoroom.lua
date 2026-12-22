--[[--
Bingo with other people on the device hub: a room (gzreader_hubgames.lua).

The hub is the caller. A room is made with a deck of the 75 balls, which
the hub shuffles and keeps, and a pace (`every`, EVERY seconds): everyone in
the room presses Ready (`ready`: the owner, 2026-12-21, "the players will
all have a ready button instead of start calling, so once all players are
ready the calling will start"), and once all of them are, there are two or
more and nobody asked is still to answer, the hub draws the first ball,
then one by itself every `every` seconds, and puts each on the room's list,
so no device decides the balls and nobody can call faster than the rest.
Whoever made the room sets the pace ("the host of the game can set the call
time": `setEvery`, EVERY_CHOICES), before it starts and while it's on. (A
room made before Ready has Start calling: anyone presses it to begin. A
room made by an older GZreader still has no pace: Call the next ball.)
Each player's card comes from the room's seed (the hub's, the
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
    EVERY = 8, -- (seconds between the hub's balls)
    EVERY_CHOICES = { 5, 8, 10, 15, 20, 30, 45, 60 }, -- (for whoever made the room to choose; the hub's page has the same)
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
    -- (Ready only with the hub's own pace: it starts the calling)
    return { rules = Room.RULES, deck = { size = Bingo().BALLS }, draw = "any", every = Room.EVERY, ready = Room.EVERY and true or nil }
end

--- A room from the hub's game (GET /api/v1/games/<id>), for person `me`.
--- Returns room, or nil and why ("rules_newer", "rules_older", "no_seed").
function Room.new(game, me, marks)
    if type(marks) == "table" then marks = marks.marks end -- (the kept room)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    if not tonumber(game.hub_seed) then return nil, "no_seed" end
    local room = {
        id = tonumber(game.id), me = me, seed = tonumber(game.hub_seed), by = tonumber(game.by), every = tonumber(setup.every),
        players = {}, calls = {}, seq = 0, state = game.state, claims = 0,
        marks = type(marks) == "string" and #marks == 25 and marks or Room.FRESH,
        -- (Ready: who said so, till the first ball; and those asked who haven't answered)
        readying = setup.ready == true, ready = {}, invited = {},
    }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    for _i, p in ipairs(type(game.invited) == "table" and game.invited or {}) do room.invited[#room.invited + 1] = tonumber(p) end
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
            elseif e.kind == "ready" then
                if by and not room.ready[by] then
                    room.ready[by] = true
                    if by ~= room.me and #room.calls == 0 then news[#news + 1] = { text = T(_("%1 is ready."), HG().name(by)) } end
                end
            elseif e.kind == "left" then
                -- (Leave game: someone's out of the room, and it goes on without them. Ready stays said, as the hub
                -- counts it. `by`: the room was theirs, and passes to that player: its call time, Start anyway, closing it)
                for j = #room.players, 1, -1 do if room.players[j] == by then table.remove(room.players, j) end end
                if by ~= room.me then news[#news + 1] = { text = T(_("%1 left the room."), HG().name(by)) } end
                local heir = tonumber(body.by)
                if heir then
                    room.by = heir
                    news[#news + 1] = { text = heir == room.me and _("The room is yours now.") or T(_("The room is %1's now."), HG().name(heir)) }
                end
            elseif e.kind == "start" then
                -- (Start anyway: whoever made the room began the calling without waiting for everyone)
                if by ~= room.me then news[#news + 1] = { text = T(_("%1 started the calling."), HG().name(by)) } end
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
            elseif e.kind == "settings" and tonumber(body.every) then
                -- (changed on the hub's page: its own draws follow the new pace)
                room.every = tonumber(body.every)
                news[#news + 1] = { text = T(_("A ball every %1 seconds now."), room.every) }
            elseif e.kind == "closed" then
                room.state = "over"
                news[#news + 1] = { text = _("This game was closed on the hub."), important = true }
            end
        end
    end
    if tonumber(data.seq) then room.seq = math.max(room.seq, tonumber(data.seq)) end
    if type(data.players) == "table" then
        for _i, p in ipairs(data.players) do p = tonumber(p); if p and not has(room.players, p) then room.players[#room.players + 1] = p end end
    end
    if type(data.invited) == "table" then
        room.invited = {}
        for _i, p in ipairs(data.invited) do p = tonumber(p); if p then room.invited[#room.invited + 1] = p end end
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

--- Whoever made a room with Ready can start the calling without waiting for everyone (the owner, 2026-12-21: "Yes
--- start anyway for bingo"): once they're ready themselves, with two or more in the room, while someone in it hasn't
--- pressed Ready or someone asked hasn't answered. (With nobody to wait for, the hub starts it by itself.)
function Room.mayStart(room)
    if not (room.every and room.readying) or #room.calls > 0 or room.winner or room.state == "over" then return false end
    if room.by ~= room.me or not room.ready[room.me] or #room.players < 2 then return false end
    if #(room.invited or {}) > 0 then return true end
    for _i, p in ipairs(room.players) do if not room.ready[p] then return true end end
    return false
end

--- Those Start anyway wouldn't wait for, named: "Maya, Sam (asked)".
function Room.notYet(room)
    local yet = {}
    for _i, p in ipairs(room.players) do if not room.ready[p] and p ~= room.me then yet[#yet + 1] = HG().name(p) end end
    for _i, p in ipairs(room.invited or {}) do yet[#yet + 1] = T(_("%1 (asked)"), HG().name(p)) end
    return table.concat(yet, ", ")
end

--- Can this device press Call now (a room with a pace: only to begin; with Ready: Ready, once, and then for whoever
--- made the room Start anyway), and what does the button say?
function Room.callButton(room)
    local open = not room.winner and room.state ~= "over" and #room.calls < Bingo().BALLS and not room.drawing
    if not room.every then return open, _("Call the next ball") end
    if #room.calls == 0 and room.readying then
        if Room.mayStart(room) then return open, _("Start anyway") end
        if room.ready[room.me] then return false, _("You're ready") end
        return open, _("Ready")
    end
    if #room.calls == 0 then return open, _("Start calling") end
    return false, T(_("A ball every %1 seconds"), room.every)
end

--- Whoever made the room sets its pace: can this device, now? (a room with a pace, till it's over)
function Room.mayPace(room)
    return room.every ~= nil and room.by == room.me and not room.winner and room.state ~= "over"
end

--- Who's ready and who isn't yet (those asked too), till the first ball: "Ready: you, Maya · Not yet: Sam (asked)".
--- In a big room (more than four; a room takes twelve) the line would run off the hall: the ready are counted, and
--- of those it waits on the first three are named: "Ready: 7 of 12 · Not yet: you, Sam, Pat (asked) and 2 more".
function Room.readyLine(room)
    local ready, yet = {}, {}
    for _i, p in ipairs(room.players) do
        local who = p == room.me and _("you") or HG().name(p)
        -- (you first among those it waits on: that's the one this Kindle can do something about)
        if room.ready[p] then ready[#ready + 1] = who elseif p == room.me then table.insert(yet, 1, who) else yet[#yet + 1] = who end
    end
    for _i, p in ipairs(room.invited or {}) do yet[#yet + 1] = T(_("%1 (asked)"), HG().name(p)) end
    if #ready + #yet > 4 then
        local line = T(_("Ready: %1 of %2"), #ready, #ready + #yet)
        if #yet == 0 then return line end
        local named = table.concat(yet, ", ", 1, math.min(#yet, 3))
        if #yet > 3 then named = T(_("%1 and %2 more"), named, #yet - 3) end
        return line .. " · " .. T(_("Not yet: %1"), named)
    end
    local parts = {}
    if #ready > 0 then parts[#parts + 1] = T(_("Ready: %1"), table.concat(ready, ", ")) end
    if #yet > 0 then parts[#parts + 1] = T(_("Not yet: %1"), table.concat(yet, ", ")) end
    return table.concat(parts, " · ")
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
    elseif #room.calls == 0 and room.readying and room.every then
        count = #room.players < 2 and _("Waiting for others to join…") or room.ready[room.me] and _("You're ready")
            or _("Press Ready when you're set")
    elseif #room.calls == 0 then
        count = #room.players > 1 and (room.every and T(_("Start calling when everyone's here: then a ball every %1 seconds."), room.every)
            or _("Call the first ball when everyone's here.")) or _("Waiting for others to join…")
    else
        count = T(_("Ball %1 of %2"), #room.calls, B.BALLS)
    end
    local others = HG().namesOf(room.players, room.me)
    local lobby = #room.calls == 0 and room.readying and room.every and not room.winner and room.state ~= "over"
    return {
        count = count,
        earlier = lobby and Room.readyLine(room) or #earlier > 0 and (_("Before it: ") .. table.concat(earlier, " · ")) or "",
        banner = others ~= "" and T(_("with %1"), others) or _("waiting for players"),
        -- (under them, when there's no news: how it starts)
        hint = lobby and (Room.mayStart(room) and T(_("Once everyone's ready, or when you press Start anyway: a ball every %1 seconds."), room.every)
            or T(_("Once everyone's ready: a ball every %1 seconds."), room.every)) or nil,
    }
end

--- Keep the room and your daubs, for coming back to it.
function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    games.bingo_room = room and room.state ~= "over" and not room.winner and { id = room.id, marks = room.marks } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

--- Your win, in the board's history (and its totals).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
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

--- Call the next ball (in a room with a pace: the first, to begin): the hub draws it. done(note) once asked ("" when it went).
function Room.callNext(plugin, room, done)
    if room.drawing or room.winner or room.state == "over" then return done(nil) end
    room.drawing = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/draw", { after = room.seq }, function(code, data)
        room.drawing = false
        local why = type(data) == "table" and data.error
        -- (stale: someone else called it a moment before; auto: the hub calls by itself now)
        if code == 200 or why == "stale" or why == "auto" then return done("") end
        if why == "empty" then return done(_("Every ball has been called.")) end
        if why == "over" then return done(_("This game is over.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Say you're ready (a room with Ready): the hub calls the first ball once everyone is. done(note) once asked ("" when it went).
function Room.readyUp(plugin, room, done)
    if room.drawing or room.winner or room.state == "over" or room.ready[room.me] then return done(nil) end
    room.drawing = true
    -- (a field in the body: an empty table would go as a JSON list, which the hub refuses)
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", { kind = "ready", body = { ready = true } }, function(code, data)
        room.drawing = false
        require("gzreader_log").info("bingo: Ready in room", room.id, "->", code)
        if code == 200 then
            room.ready[room.me] = true
            return done("")
        end
        if type(data) == "table" and data.error == "over" then return done(_("This game is over.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Start anyway (Room.mayStart): the hub calls the first ball now. done(note) once asked ("" when it went).
function Room.startAnyway(plugin, room, done)
    if room.drawing or not Room.mayStart(room) then return done(nil) end
    room.drawing = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/start", { anyway = true }, function(code, data)
        room.drawing = false
        local why = type(data) == "table" and data.error
        require("gzreader_log").info("bingo: Start anyway in room", room.id, "->", code, why or "")
        -- (started: the last one pressed Ready a moment before, and the hub began it by itself)
        if code == 200 or why == "started" then return done("") end
        if why == "over" then return done(_("This game is over.")) end
        if why == "too_few" then return done(_("It needs two in the room to start.")) end
        -- (a hub from before Start anyway has no such door: 404 for a game that's there)
        if code == 404 or code == 405 then return done(_("Your hub needs updating for Start anyway. Until then the calling starts when everyone is ready.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Whoever made the room: a ball every `every` seconds from now (before it starts or while it's on). done(note).
function Room.setEvery(plugin, room, every, done)
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/settings", { every = every }, function(code, data)
        require("gzreader_log").info("bingo: call time", every, "s in room", room.id, "->", code)
        if code == 200 then
            room.every = every
            return done(T(_("A ball every %1 seconds now."), every))
        end
        local why = type(data) == "table" and data.error
        if why == "over" then return done(_("This game is over.")) end
        if why == "not_found" then return done(_("Only whoever made the game can change that.")) end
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

---------------------------------------------------------------- choosing a room (gzreader_hubgames.lua)

function Room.kept(plugin) return HG().roomStore(plugin).bingo_room end
function Room.whyText(why) return HG().whyText(why) end
function Room.open(plugin, id, join, on_open) return HG().open(plugin, Room, id, join, on_open) end
function Room.start(plugin, on_open) return HG().start(plugin, Room, on_open) end
function Room.choices(list, me) return HG().choices(list, me, Room.KIND) end
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Bingo with people on your hub"), on_open) end

return Room
