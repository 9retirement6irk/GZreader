--[[--
Five Letters with someone on the device hub, head to head (the owner,
2026-12-21: "Five Letters, head to head. Each of you picks a word for the
other, and whoever solves in fewer guesses wins"; gzreader_hubgames.lua; the
marking is gzreader_wordguess.lua's). Two play.

Each chooses a five-letter word for the other. No other Kindle ever has it:
the chooser's device hands it to the hub to keep as a text nobody may read
(an event of kind `word`, `keep = { w = { match = "CRANE" } }`:
gzhub/games.py's keeps), and a guess asks the hub to mark it: `{ kind =
"move", body = { g = "REACT" }, probe = { of = the other, key = "w", match =
"REACT" } }`. The hub writes the marks into the guess's body (`found`: five
of "g" in its place, "y" elsewhere, "." not in the word) for everyone alike,
and never takes a `found` a device wrote itself. So a guess is answered at
once, whether or not the other's Kindle is on, and when the game is over the
hub shows both words (`kept`).

There are no turns: each guesses in their own time, six tries (the game's
`setup.tries`). You see how the other's guesses at your word were marked.
Once both have finished, whoever took fewer guesses wins; the same number,
or neither getting it, is a draw. Every device plays every guess again from
the start, in the hub's order. A device that sees both finished tells the
hub (kind `end`, `over = { winner, tries }`).

A guess must be a word as on your own (gzreader_wordguess.lua's clean). A
word to hide must be one the other can guess: one of GZreader's own, or one
in Word Tiles' list when that's on this Kindle.

This needs a hub that marks guesses (`game.matches`); an older hub says so
(why "hub_older").

Kept: store.games.wordguess_room = { id }. Only numbers go in the log: never
a word or a guess.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "wordguess",
    RULES = 1,
    SEATS = 2,
    TURNS = false, -- (no turns: each guesses in their own time)
    RETRIES = 3,   -- a guess sent again when the other's came a moment before it (the hub's "stale")
}

local function G() return require("gzreader_wordguess") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

function Room.setup()
    return { rules = Room.RULES, seats = Room.SEATS, tries = G().TRIES }
end

--- A room from the hub's game, for person `me`. Returns room, or nil and why.
function Room.new(game, me)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    if game.keeps ~= true or game.matches ~= true then return nil, "hub_older" end
    local room = { id = tonumber(game.id), me = me, by = tonumber(game.by), players = {}, seq = 0, state = game.state,
        tries = G().tries(setup), my_keep = type(game.my_keep) == "table" and game.my_keep or nil,
        glanced = nil }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    Room.reset(room)
    Room.tell(room, game)
    room.glanced = Room.glanceKey(game.glance) -- (what the hub's lists show of it now)
    return room
end

--- Back to the first event (the screen replays the game from there).
function Room.reset(room)
    room.seq, room.chosen, room.rows, room.done, room.resigned, room.broken, room.closed = 0, {}, {}, {}, nil, nil, nil
end

--- What the hub says beside the events: its state, and once it's over the words.
function Room.tell(room, data)
    if data.state then room.state = data.state end
    if type(data.kept) == "table" then room.shown = data.kept end
    if type(data.result) == "table" then room.result = data.result end
end

local function has(list, x)
    for _i, v in ipairs(list) do if v == x then return true end end
    return false
end

--- The two who play, in the order they sat down; and the one who isn't `who`.
function Room.other(room, who)
    who = who or room.me
    for i = 1, math.min(2, #room.players) do if room.players[i] ~= who then return room.players[i] end end
    return nil
end

function Room.playing(room)
    return room.players[1] == room.me or room.players[2] == room.me
end

--- The guesses `who` took to get the word (nil: didn't, or not yet).
function Room.score(room, who)
    if room.done[who] ~= "won" then return nil end
    return #(room.rows[who] or {})
end

--- Once both have finished: who took fewer guesses (0: the same, or neither got it). nil before.
function Room.winner(room)
    local a, b = room.players[1], room.players[2]
    if not a or not b or not room.done[a] or not room.done[b] then return nil end
    local sa, sb = Room.score(room, a), Room.score(room, b)
    if sa and (not sb or sa < sb) then return a end
    if sb and (not sa or sb < sa) then return b end
    return 0
end

function Room.settled(room)
    return Room.winner(room) ~= nil or room.resigned ~= nil or room.closed == true
end

function Room.over(room)
    return Room.settled(room) or room.state == "over"
end

--- `who`'s hidden word, when this device may know it: your own, or anyone's once the game is over.
function Room.wordOf(room, who)
    local kept = room.state == "over" and type(room.shown) == "table" and room.shown[tostring(who)] or nil
    if not kept and who == room.me then kept = room.my_keep end
    local hidden = type(kept) == "table" and kept.w or nil
    local word = type(hidden) == "table" and hidden.match or nil
    if type(word) == "string" and word:match("^%u%u%u%u%u$") then return word end
    return nil
end

--- May you guess now? (both words chosen, you still have tries, the game going)
function Room.mayGuess(room)
    local other = Room.other(room)
    return Room.playing(room) and not room.broken and not Room.over(room) and has(room.chosen, room.me)
        and other ~= nil and has(room.chosen, other) and not room.done[room.me]
end

--- May you choose your word now?
function Room.mayChoose(room)
    return Room.playing(room) and not room.broken and not Room.over(room) and not has(room.chosen, room.me)
end

--- "2 in place, 1 elsewhere", "nothing", "that's it".
function Room.marksText(marks)
    local g, y = select(2, marks:gsub("g", "")), select(2, marks:gsub("y", ""))
    if g == 5 then return _("that's it") end
    if g == 0 and y == 0 then return _("nothing") end
    local parts = {}
    if g > 0 then parts[#parts + 1] = T(_("%1 in place"), g) end
    if y > 0 then parts[#parts + 1] = T(_("%1 elsewhere"), y) end
    return table.concat(parts, ", ")
end

--- "3 guesses", "1 guess", "didn't get it".
function Room.tally(n)
    if not n then return _("didn't get it") end
    return n == 1 and _("1 guess") or T(_("%1 guesses"), n)
end

--- Take the hub's news: who joined, the words chosen, the guesses (each with the hub's marks), a give-up.
--- Returns the lines to show (newest last).
function Room.apply(room, data)
    local lines = {}
    for _i, e in ipairs(type(data.events) == "table" and data.events or {}) do
        local seq, by, body = tonumber(e.seq) or 0, tonumber(e.by), type(e.body) == "table" and e.body or {}
        if seq > room.seq then
            room.seq = seq
            if e.kind == "join" then
                if by and not has(room.players, by) then room.players[#room.players + 1] = by end
                if by ~= room.me then lines[#lines + 1] = T(_("%1 joined."), HG().name(by)) end
            elseif e.kind == "word" and by and has(room.players, by) and not has(room.chosen, by) then
                room.chosen[#room.chosen + 1] = by
                if by ~= room.me then lines[#lines + 1] = T(_("%1 has chosen a word."), HG().name(by)) end
            elseif e.kind == "move" and by and has(room.players, by) and not room.broken and not Room.settled(room) and not room.done[by] then
                local word, marks = body.g, body.found
                if type(word) == "string" and word:match("^%u%u%u%u%u$") and type(marks) == "string" and marks:match("^[gy.][gy.][gy.][gy.][gy.]$") then
                    room.rows[by] = room.rows[by] or {}
                    local rows = room.rows[by]
                    rows[#rows + 1] = { word = word, marks = marks }
                    if marks == "ggggg" then room.done[by] = "won"
                    elseif #rows >= room.tries then room.done[by] = "lost" end
                    if by ~= room.me then lines[#lines + 1] = T(_("%1 guessed %2: %3."), HG().name(by), word, Room.marksText(marks)) end
                else
                    -- (not a guess the hub marked: this game can't be followed)
                    room.broken = true
                    lines[#lines + 1] = T(_("A guess from %1 doesn't follow this GZreader's rules. Update GZreader on both devices and start again."), HG().name(by))
                end
            elseif e.kind == "closed" then
                room.closed, room.state = true, "over"
                lines[#lines + 1] = _("This game was closed on the hub.")
            elseif e.kind == "resign" and not room.resigned and Room.winner(room) == nil then
                room.resigned = by
            end
        end
    end
    if tonumber(data.seq) then room.seq = math.max(room.seq, tonumber(data.seq)) end
    if type(data.players) == "table" then
        for _i, p in ipairs(data.players) do
            p = tonumber(p)
            if p and not has(room.players, p) then room.players[#room.players + 1] = p end
        end
    end
    Room.tell(room, data)
    return lines
end

--- How it ended, said.
function Room.overText(room)
    local other = Room.other(room)
    local them = other and HG().name(other) or nil
    local said
    if room.resigned then
        said = room.resigned == room.me and _("You gave up.") or T(_("%1 gave up."), HG().name(room.resigned))
    else
        local win = Room.winner(room)
        if win == nil and type(room.result) == "table" then win = tonumber(room.result.winner) end
        if room.closed then
            -- (closed from the hub's Games page, or from someone's Your games: nobody won it)
            said = _("This game was closed on the hub. Nobody wins.")
        elseif win == nil then
            said = _("This game is over.")
        else
            said = win == 0 and _("A draw.") or (win == room.me and _("You win!") or T(_("%1 wins."), HG().name(win)))
            if Room.playing(room) and other then
                said = said .. " " .. T(_("You: %1. %2: %3."), Room.tally(Room.score(room, room.me)), them, Room.tally(Room.score(room, other)))
            end
        end
    end
    local theirs = other and Room.playing(room) and Room.wordOf(room, other) or nil
    if theirs then said = said .. " " .. T(_("%1's word was %2."), them, theirs) end
    return said
end

--- What the screen says: { banner, status }.
function Room.labels(room)
    local other = Room.other(room)
    local them = other and HG().name(other) or nil
    local banner = them and T(_("with %1"), them) or _("waiting for someone to join")
    local mine = Room.wordOf(room, room.me)
    if mine and Room.playing(room) then banner = banner .. " · " .. T(_("your word: %1"), mine) end
    local status
    if Room.over(room) then status = Room.overText(room)
    elseif room.broken then status = _("This game can't go on here.")
    elseif not Room.playing(room) then status = _("You're watching this game.")
    elseif not has(room.chosen, room.me) then
        status = them and T(_("Choose a five-letter word for %1 to guess."), them) or _("Choose a five-letter word for whoever joins to guess.")
    elseif not other then status = _("Waiting for someone to join.")
    elseif not has(room.chosen, other) then status = T(_("%1 is choosing a word for you."), them)
    elseif room.done[room.me] == "won" then
        status = T(_("You got it in %1. %2 is still guessing your word."), Room.tally(#(room.rows[room.me] or {})), them)
    elseif room.done[room.me] == "lost" then
        status = T(_("No more guesses. You'll see the word when %1 has finished."), them)
    else
        local left = room.tries - #(room.rows[room.me] or {})
        status = T(_("Guess %1's word: %2 left."), them, left == 1 and _("1 guess") or T(_("%1 guesses"), left))
    end
    return { banner = banner, status = status }
end

--- What the board shows: { rows (your guesses, each { word, marks }), known (the best mark each letter has had),
--- tries, typing ("choose", "guess" or nil), over, them (the other's name), their_rows (their guesses at your word),
--- their_done }.
function Room.view(room)
    local other = Room.other(room)
    local rows = room.rows[room.me] or {}
    local rank, known = { ["."] = 1, y = 2, g = 3 }, {}
    for _i, row in ipairs(rows) do
        for i = 1, 5 do
            local l, m = row.word:sub(i, i), row.marks:sub(i, i)
            if not known[l] or rank[m] > rank[known[l]] then known[l] = m end
        end
    end
    return {
        rows = rows, known = known, tries = room.tries, over = Room.over(room),
        typing = Room.mayChoose(room) and "choose" or (Room.mayGuess(room) and "guess" or nil),
        them = other and HG().name(other) or nil,
        their_rows = other and Room.playing(room) and room.rows[other] or {},
        their_done = other and room.done[other] or nil,
    }
end

--- Who the game waits on (there are no turns): whoever has still to choose a word, and once both have, whoever
--- still has guesses to make. A list of people's numbers.
function Room.waitingOn(room)
    local out = {}
    if Room.over(room) or room.broken then return out end
    local a, b = room.players[1], room.players[2]
    local both = a and b and has(room.chosen, a) and has(room.chosen, b)
    for _i, p in ipairs({ a, b }) do
        if not has(room.chosen, p) or (both and not room.done[p]) then out[#out + 1] = p end
    end
    return out
end

--- What the hub's lists show of it (its glance): the guesses each has made, who it waits on (`wait`: the lists say
--- "your go" from it, a game without turns), the winner once it's over.
function Room.glance(room)
    local g = { tries = { #(room.rows[room.players[1] or 0] or {}), #(room.rows[room.players[2] or 0] or {}) },
        wait = require("gzreader_json").list(Room.waitingOn(room)) }
    if Room.over(room) then
        local win = Room.winner(room)
        if win == nil and room.resigned then win = Room.other(room, room.resigned) end
        g.winner = win or 0
    end
    return g
end

--- A glance as one text, to tell when it has changed.
function Room.glanceKey(g)
    if type(g) ~= "table" then return "" end
    local tries, wait = type(g.tries) == "table" and g.tries or {}, type(g.wait) == "table" and g.wait or {}
    local w = {}
    for _i, p in ipairs(wait) do w[#w + 1] = tostring(tonumber(p)) end
    return tostring(tonumber(tries[1]) or 0) .. "," .. tostring(tonumber(tries[2]) or 0) .. "|" .. table.concat(w, ",") .. "|" .. tostring(tonumber(g.winner))
end

--- Keep the game, for coming back to it (not once it's over).
function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    games.wordguess_room = room and not Room.over(room) and { id = room.id } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

function Room.kept(plugin) return HG().roomStore(plugin).wordguess_room end

--- Your win, in the board's history (once a game).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    if games.wordguess_won_room == room.id then return {} end
    games.wordguess_won_room = room.id
    games.stats.wordguess_hub_wins = (games.stats.wordguess_hub_wins or 0) + 1
    local other = Room.other(room)
    local word = other and Room.wordOf(room, other) or nil
    local n = Room.score(room, room.me)
    -- (the word within three tries counts as on your own: the In three trophy)
    if n and n <= 3 then games.stats.wordguess_quick = (games.stats.wordguess_quick or 0) + 1 end
    local title = word and n and T(_("%1, in %2, against %3"), word, n, HG().name(other))
        or T(_("against %1"), other and HG().name(other) or _("someone"))
    return Board().record(plugin, { kind = "wordguess", set = { title = title } })
end

---------------------------------------------------------------- playing

function Room.fetch(plugin, room, cb)
    HG().request(plugin, "GET", "/api/v1/games/" .. room.id .. "/events?after=" .. room.seq, nil, function(code, data)
        cb(code == 200 and data or nil)
    end)
end

--- What the hub is told at the end: who won, and the guesses each took (0: didn't get it).
function Room.result(room)
    return { winner = Room.winner(room), tries = { Room.score(room, room.players[1]) or 0, Room.score(room, room.players[2]) or 0 } }
end

--- Take the news: returns the lines to show and whether to flash (the end).
function Room.take(plugin, room, data)
    if data.gone then return { _("This game has closed.") }, false end
    local was_over = Room.over(room)
    local lines = Room.apply(room, data)
    -- (both finished: the hub is told the game is over, by whichever device sees it first)
    if Room.winner(room) ~= nil and room.state ~= "over" and not room.ending then
        room.ending = true
        local over = Room.result(room)
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
            { kind = "end", body = { winner = over.winner }, over = over }, function(code)
                if code == 200 then
                    room.state = "over"
                    -- (the words are shown now)
                    Room.fetch(plugin, room, function(more) if more then Room.apply(room, more) end end)
                else room.ending = nil end
            end)
    end
    if Room.winner(room) == room.me and room.state == "over" and not room.recorded then
        -- (once the hub has ended it: the other's word is shown then, for the history's line)
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    if Room.over(room) and not was_over and Room.playing(room) then lines[#lines + 1] = Room.overText(room) end
    -- (the hub's lists say who it waits on: told whenever that has changed, by a player's device that sees it)
    local key = Room.glanceKey(Room.glance(room))
    if key ~= room.glanced and Room.playing(room) and room.seq > 0 then
        room.glanced = key
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/glance", { glance = Room.glance(room) }, function() end)
    end
    Room.keep(plugin, room)
    return lines, Room.over(room) and not was_over
end

--- A word to hide, as it's kept: capitals, a word the other can guess. Returns it, or nil and why ("short": not
--- five letters A–Z; "word": not in the word list; "list": not one of GZreader's own, and Word Tiles' list isn't here).
function Room.cleanSecret(text)
    if type(text) ~= "string" then return nil, "short" end
    local w = text:upper():gsub("%s", "")
    if #w ~= G().LENGTH or w:find("[^A-Z]") then return nil, "short" end
    if select(2, G().words())[w] then return w end
    local ok, known = pcall(function()
        local WT = require("gzreader_wordtiles")
        local f = io.open(WT.wordsPath(), "rb")
        if not f then return nil end
        f:close()
        return WT.isWord(w:lower())
    end)
    if ok and known == true then return w end
    if ok and known == false then return nil, "word" end
    return nil, "list"
end

--- Why a word can't be played, said.
function Room.wordWhy(why)
    if why == "word" then return _("That isn't in the word list.") end
    if why == "list" then return _("Choose an everyday word: the full word list isn't on this Kindle (opening Word Tiles once fetches it).") end
    return _("Five letters make a word.")
end

--- Choose your word (once): the hub keeps it. done(note) ("" when it went).
function Room.setWord(plugin, room, text, done)
    if not Room.playing(room) then return done(_("You're watching this game.")) end
    if Room.over(room) then return done(_("The game is over.")) end
    if has(room.chosen, room.me) then return done(_("Your word is chosen already.")) end
    local word, why = Room.cleanSecret(text)
    if not word then return done(Room.wordWhy(why)) end
    if room.sending then return done(nil) end
    room.sending = true
    local keep = { w = { match = word } }
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events", { kind = "word", body = { len = #word }, keep = keep }, function(code, data)
        room.sending = false
        require("gzreader_log").info("five letters with people: a word chosen in game", room.id, "->", tostring(code))
        local why2 = type(data) == "table" and data.error
        if code == 200 then
            room.my_keep = keep
            return done("")
        end
        if why2 == "kept_already" then return done(_("Your word is chosen already.")) end
        if why2 == "over" then return done(_("The game is over.")) end
        if code == 400 then return done(_("Your hub needs updating to play Five Letters with people.")) end
        done(_("Couldn't reach your hub. Try again."))
    end)
end

--- Guess the other's word: sent to the hub, which marks it; done(note) once it's answered ("" when it went; the guess
--- itself, with its marks, comes back as news). A guess the other's got in before is sent again on top of theirs.
function Room.guess(plugin, room, text, done, tried)
    if room.sending and not tried then return done(nil) end
    if Room.over(room) then return done(_("The game is over.")) end
    if room.broken then return done(_("This game can't go on here.")) end
    local other = Room.other(room)
    if not Room.playing(room) then return done(_("You're watching this game.")) end
    if not has(room.chosen, room.me) then return done(_("Choose your own word first.")) end
    if not other then return done(_("Waiting for someone to join.")) end
    if not has(room.chosen, other) then return done(T(_("%1 is still choosing a word."), HG().name(other))) end
    if room.done[room.me] then return done(_("You have no more guesses.")) end
    local word, why = G().clean(text)
    if not word then return done(why == "word" and _("That isn't in the word list.") or _("Five letters make a guess.")) end
    for _i, row in ipairs(room.rows[room.me] or {}) do
        if row.word == word then return done(T(_("You've guessed %1 already."), word)) end
    end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "move", after = room.seq, body = { g = word }, probe = { of = other, key = "w", match = word } }, function(code, data)
            local err = type(data) == "table" and data.error
            if code == 409 and err == "stale" and (tried or 0) < Room.RETRIES then
                -- (the other's guess came first: on top of it, the same guess again)
                if tonumber(data.seq) then
                    return Room.fetch(plugin, room, function(more)
                        if more then Room.apply(room, more) end
                        Room.guess(plugin, room, word, done, (tried or 0) + 1)
                    end)
                end
            end
            room.sending = false
            require("gzreader_log").info("five letters with people: a guess in game", room.id, "->", tostring(code))
            if code == 200 then return done("") end
            if err == "stale" then return done(_("The other's guess came at the same moment. Try again.")) end
            if err == "no_keep" then return done(T(_("%1 is still choosing a word."), HG().name(other))) end
            if err == "over" then return done(_("The game is over.")) end
            done(_("Couldn't reach your hub. Try again."))
        end)
end

--- May you give up? (the two of you playing, the game going, and you still guessing: once you've finished there's
--- nothing to give up, you wait for the other)
function Room.mayResign(room)
    return Room.playing(room) and not Room.over(room) and Room.other(room) ~= nil and not room.done[room.me]
end

--- Give up: the other wins. done(note).
function Room.resign(plugin, room, done)
    if not Room.mayResign(room) then return done(nil) end
    local other = Room.other(room)
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "resign", body = { by = room.me }, over = { winner = other, resigned = room.me } }, function(code)
            done(code == 200 and "" or _("Couldn't reach your hub. Try again."))
        end)
end

---------------------------------------------------------------- choosing a game (gzreader_hubgames.lua)

function Room.open(plugin, id, join, on_open) return HG().open(plugin, Room, id, join, on_open) end
function Room.start(plugin, on_open) return HG().start(plugin, Room, on_open) end
function Room.choices(list, me) return HG().choices(list, me, Room.KIND) end
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Five Letters with someone on your hub"), on_open) end

return Room
