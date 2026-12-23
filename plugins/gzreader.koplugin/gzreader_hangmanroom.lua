--[[--
Hangman with people on the device hub: one chooses the word, the others
guess it, a letter a turn (gzreader_hubgames.lua; the rules are
gzreader_hangman.lua's). Two to four play.

Whoever starts the game chooses the word. No other Kindle ever has it:
the chooser's device hands it to the hub to keep (an event of kind `word`,
`body = { len, gaps }`, `keep = { P = { 2, 3 }, … }`: each letter and where
it stands; gzhub/games.py's keeps), and a guess asks the hub about one
letter: `{ kind = "move", body = { l = "E" }, probe = { of = the chooser,
key = "E" }, turn = who guesses next }`. The hub writes what it found into
the guess's body (`found`: the places, or nothing) for everyone alike, and
never takes a `found` a device wrote itself. So a guess is answered at
once, whether or not the chooser's Kindle is on. When the game is over the
hub shows the word (`kept`).

The guessers take turns in the order they sat down (the hub's `turn`; the
first guess is the first guesser's: the chooser's device says so to the hub
with a move of its own, `{ start = true }`, once there's a word and a
guesser, so the lists of games show whose turn it is). They share one gallows: six wrong
letters between them and the chooser wins; whoever guesses the letter that
finishes the word wins. Every device plays every guess again from the
start, in the hub's order. A device that sees the game end tells the hub
(kind `end`, `over = { winner }`).

This needs a hub that keeps (`game.keeps`); an older hub says so
(why "hub_older").

Kept: store.games.hangman_room = { id }.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Room = {
    KIND = "hangman",
    RULES = 1,
    SEATS = 4,
    TURNS = false, -- (no turn until the first guess: whoever chose the word never has one)
}

local function H() return require("gzreader_hangman") end
local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end

--- `seats`: how many play (a game made for the people asked to it); SEATS when anyone may join.
function Room.setup(seats)
    seats = tonumber(seats)
    return { rules = Room.RULES, seats = seats and math.max(2, math.min(Room.SEATS, seats)) or Room.SEATS }
end

--- A room from the hub's game, for person `me`. Returns room, or nil and why.
function Room.new(game, me)
    local setup = type(game.setup) == "table" and game.setup or {}
    local rules = tonumber(setup.rules)
    if rules ~= Room.RULES then return nil, (rules or 0) > Room.RULES and "rules_newer" or "rules_older" end
    if game.keeps ~= true then return nil, "hub_older" end
    local room = { id = tonumber(game.id), me = me, by = tonumber(game.by), players = {}, seq = 0, state = game.state,
        turn = tonumber(game.turn), my_keep = type(game.my_keep) == "table" and game.my_keep or nil }
    for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
    Room.reset(room)
    Room.tell(room, game)
    return room
end

--- Back to the first event (the screen replays the game from there).
function Room.reset(room)
    room.seq, room.g, room.winner, room.last, room.broken, room.resigned, room.solved_by = 0, nil, nil, nil, nil, nil, nil
end

--- What the hub says beside the events: whose turn, and once it's over the word.
function Room.tell(room, data)
    if data.state then room.state = data.state end
    if data.state ~= "over" and data.turn ~= nil then room.turn = tonumber(data.turn) end
    if type(data.kept) == "table" and type(data.kept[tostring(room.by)]) == "table" then room.shown_keep = data.kept[tostring(room.by)] end
end

--- Did you choose the word?
function Room.chooser(room) return room.me == room.by end

--- The guessers, in the order they sat down.
function Room.guessers(room)
    local out = {}
    for _i, p in ipairs(room.players) do if p ~= room.by then out[#out + 1] = p end end
    return out
end

--- Who guesses now (nil: nobody to guess yet).
function Room.next(room)
    local list = Room.guessers(room)
    if #list == 0 then return nil end
    for _i, p in ipairs(list) do if p == room.turn then return p end end
    return list[1]
end

--- Who guesses after `who`.
function Room.after(room, who)
    local list = Room.guessers(room)
    for i, p in ipairs(list) do if p == who then return list[i % #list + 1] end end
    return list[1]
end

--- The word, when this device may know it: its chooser's, or anyone's once the game is over.
function Room.word(room)
    if not room.g then return nil end
    local kept = room.shown_keep or (Room.chooser(room) and room.my_keep) or nil
    return kept and H().fromKeep(kept, room.g.len) or nil
end

function Room.over(room)
    return room.winner ~= nil or room.resigned ~= nil or room.state == "over"
end

--- Is it yours to guess, with a word to guess at?
function Room.myTurn(room)
    return room.g ~= nil and not room.broken and not Room.over(room) and not Room.chooser(room) and Room.next(room) == room.me
end

--- A guess in words, from where you sit.
function Room.guessText(room, by, what)
    local mine = by == room.me
    local who = HG().name(by)
    if what.hit then
        local n = #what.places
        if mine then return n == 1 and T(_("%1: yes, one."), what.letter) or T(_("%1: yes, %2 of them."), what.letter, n) end
        return n == 1 and T(_("%1 guessed %2: yes, one."), who, what.letter) or T(_("%1 guessed %2: yes, %3 of them."), who, what.letter, n)
    end
    local left = H().MISSES - room.g.misses
    local tail = left == 1 and _("One wrong letter left.") or (left > 0 and T(_("%1 wrong letters left."), left) or "")
    return (mine and T(_("%1: not in the word."), what.letter) or T(_("%1 guessed %2: not in the word."), who, what.letter)) .. (tail ~= "" and " " .. tail or "")
end

--- How it ended, said.
function Room.overText(room)
    local word = Room.word(room)
    local said = word and (" " .. T(_("The word was %1."), word)) or ""
    local chooser = HG().name(room.by)
    if room.resigned then
        return (room.resigned == room.me and _("You gave up.") or T(_("%1 gave up."), HG().name(room.resigned))) .. said
    end
    if room.winner == room.by then
        return (Room.chooser(room) and _("Six wrong letters: nobody guessed your word. You win!") or T(_("Six wrong letters. %1 wins."), chooser)) .. said
    end
    if room.winner == room.me then return _("You finished the word. You win!") .. said end
    if room.winner then return T(_("%1 finished the word and wins."), HG().name(room.winner)) .. said end
    return _("The game is over.") .. said
end

--- Take the hub's news: who joined, the word chosen, the guesses (each played again here), a give-up.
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
            elseif e.kind == "word" and by == room.by and not room.g then
                local len = tonumber(body.len)
                if len and len >= H().MIN and len <= H().MAX and len % 1 == 0 then
                    room.g = H().new(len, type(body.gaps) == "table" and body.gaps or {})
                    if by ~= room.me then lines[#lines + 1] = T(_("%1 has chosen the word."), HG().name(by)) end
                else
                    room.broken = true
                end
            elseif e.kind == "move" and room.g and not room.broken and not Room.over(room) and by ~= room.by then
                local what = H().apply(room.g, body.l, body.found)
                if what then
                    room.last = { by = by, letter = what.letter }
                    lines[#lines + 1] = Room.guessText(room, by, what)
                    if what.won then room.winner, room.solved_by = by, by end
                    if what.lost then room.winner = room.by end
                    if room.winner then lines[#lines + 1] = Room.overText(room) end
                else
                    room.broken = true
                    lines[#lines + 1] = T(_("A guess from %1 doesn't follow this GZreader's rules. Update GZreader on both devices and start again."), HG().name(by))
                end
            elseif e.kind == "left" then
                -- (Leave game: one guesser of several left; the others guess on, and the hub says whose go it is)
                for j = #room.players, 1, -1 do if room.players[j] == by then table.remove(room.players, j) end end
                if by ~= room.me then lines[#lines + 1] = T(_("%1 left the game."), HG().name(by)) end
            elseif e.kind == "skip" then
                lines[#lines + 1] = T(_("%1's turn was skipped."), HG().name(tonumber(body.who)))
            elseif e.kind == "closed" then
                room.state = "over"
                lines[#lines + 1] = _("This game was closed on the hub.")
            elseif e.kind == "resign" and not room.resigned and not room.winner then
                room.resigned = by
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

--- What the screen says: { banner, status }.
function Room.labels(room)
    local others = HG().namesOf(room.players, room.me)
    local banner = others ~= "" and T(_("with %1"), others) or _("waiting for someone to join")
    local chooser = HG().name(room.by)
    local status
    if Room.over(room) then status = Room.overText(room)
    elseif room.broken then status = _("This game can't go on here.")
    elseif not room.g then
        status = Room.chooser(room) and _("Choose the word for the others to guess.") or T(_("%1 is choosing the word."), chooser)
    elseif #Room.guessers(room) == 0 then status = _("Waiting for someone to join and guess.")
    elseif Room.myTurn(room) then status = _("Your turn: guess a letter.")
    elseif Room.chooser(room) then status = T(_("Your word. %1 guesses."), HG().name(Room.next(room)))
    else status = T(_("%1's turn to guess."), HG().name(Room.next(room))) end
    return { banner = banner, status = status }
end

--- What the hub's lists show of it (its glance): the word as it shows, the wrong letters so far, the winner once it's over.
function Room.glance(room)
    local g = { show = room.g and room.g.show or nil, misses = room.g and room.g.misses or 0 }
    if Room.over(room) then g.winner = room.winner or 0 end
    return g
end

--- Keep the game, for coming back to it (not once it's over).
function Room.keep(plugin, room)
    local games = HG().roomStore(plugin) -- (a guest's: this device's own)
    games.hangman_room = room and not Room.over(room) and { id = room.id } or nil
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
end

function Room.kept(plugin) return HG().roomStore(plugin).hangman_room end

--- Your win, in the board's history (once a game).
function Room.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    if games.hangman_won_room == room.id then return {} end
    games.hangman_won_room = room.id
    games.stats.hangman_hub_wins = (games.stats.hangman_hub_wins or 0) + 1
    local word = Room.word(room)
    local title
    if Room.chooser(room) then
        title = word and T(_("%1, which %2 couldn't guess"), word, HG().namesOf(room.players, room.me)) or T(_("a word %1 couldn't guess"), HG().namesOf(room.players, room.me))
    else
        title = T(_("%1, chosen by %2"), word or room.g.show:gsub("_", "?"), HG().name(room.by))
    end
    return Board().record(plugin, { kind = "hangman", set = { title = title } })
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
    local was_over = Room.over(room)
    local lines = Room.apply(room, data)
    -- (the word finished, or the sixth wrong letter: the hub is told the game is over, by whichever device sees it first)
    if room.winner and room.state ~= "over" and not room.ending then
        room.ending = true
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
            { kind = "end", body = { winner = room.winner }, over = { winner = room.winner, misses = room.g and room.g.misses or 0 } }, function(code)
                if code == 200 then
                    room.state = "over"
                    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/glance", { glance = Room.glance(room) }, function() end)
                else room.ending = nil end
            end)
    end
    -- (the word chosen and someone there to guess, nothing guessed yet: the chooser's device gives the hub the
    -- first turn, so the lists of games say whose it is; without it the first guesser may guess all the same)
    local first = Room.guessers(room)[1]
    if Room.chooser(room) and room.g and first and room.turn == nil and room.g.tried == "" and not Room.over(room) and not room.broken and not room.starting then
        room.starting = true
        HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
            { kind = "move", after = room.seq, body = { start = true }, turn = first }, function(code)
                if code == 200 then room.turn = first else room.starting = nil end
            end)
    end
    if room.winner == room.me and room.state == "over" and not room.recorded then
        -- (once the hub has ended it: the word is shown then, for the history's line)
        room.recorded = true
        local ok, new = pcall(Room.record, plugin, room)
        if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
    end
    Room.keep(plugin, room)
    return lines, Room.over(room) and not was_over
end

--- Why a word can't be played, said.
function Room.wordWhy(why)
    if why == "letters" then return _("Only the letters A to Z, and spaces between words.") end
    if why == "long" then return T(_("At most %1 characters."), H().MAX) end
    return T(_("At least %1 letters."), H().MIN)
end

--- Choose the word (the game's maker, once): the hub keeps it. done(note) ("" when it went).
function Room.setWord(plugin, room, text, done)
    if not Room.chooser(room) then return done(_("Whoever started the game chooses the word.")) end
    if room.g then return done(_("The word is chosen already.")) end
    local word, why = H().clean(text)
    if not word then return done(Room.wordWhy(why)) end
    if room.sending then return done(nil) end
    room.sending = true
    local keep = H().keep(word)
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "word", body = { len = #word, gaps = require("gzreader_json").list(H().gaps(word)) }, keep = keep }, function(code, data)
            room.sending = false
            local why2 = type(data) == "table" and data.error
            if code == 200 then
                room.my_keep = keep
                return done("")
            end
            if why2 == "kept_already" then return done(_("The word is chosen already.")) end
            if why2 == "over" then return done(_("The game is over.")) end
            if code == 400 then return done(_("Your hub needs updating to play Hangman.")) end
            done(_("Couldn't reach your hub. Try again."))
        end)
end

--- Guess a letter: sent to the hub; done(note) once it's answered ("" when it went; the guess
--- itself, with where the letter stands, comes back as news).
function Room.guess(plugin, room, letter, done)
    if room.sending then return done(nil) end
    if Room.over(room) then return done(_("The game is over.")) end
    if room.broken then return done(_("This game can't go on here.")) end
    if Room.chooser(room) then return done(_("It's your word: the others guess.")) end
    if not room.g then return done(T(_("%1 is still choosing the word."), HG().name(room.by))) end
    if Room.next(room) ~= room.me then return done(T(_("It's %1's turn."), HG().name(Room.next(room)))) end
    if type(letter) ~= "string" or not letter:match("^[A-Z]$") then return done(_("Guess a letter, A to Z.")) end
    if H().wasTried(room.g, letter) then return done(T(_("%1 has been guessed already."), letter)) end
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "move", after = room.seq, body = { l = letter }, probe = { of = room.by, key = letter }, turn = Room.after(room, room.me) }, function(code, data)
            room.sending = false
            local why = type(data) == "table" and data.error
            if code == 200 then return done("") end
            if why == "stale" or why == "not_your_turn" then return done(_("Someone guessed just now. Have another look.")) end
            if why == "no_keep" then return done(T(_("%1 is still choosing the word."), HG().name(room.by))) end
            if why == "over" then return done(_("The game is over.")) end
            done(_("Couldn't reach your hub. Try again."))
        end)
end

--- May you give up? The chooser, or the only guesser (with others guessing, just leave: they play on).
function Room.mayResign(room)
    return not Room.over(room) and (Room.chooser(room) or #Room.guessers(room) <= 1)
end

--- Give up: the game ends (a lone guesser: whoever chose the word wins; the chooser: nobody does). done(note).
function Room.resign(plugin, room, done)
    if Room.over(room) then return done(nil) end
    local winner = Room.chooser(room) and 0 or room.by
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/events",
        { kind = "resign", body = { by = room.me }, over = { winner = winner, resigned = room.me } }, function(code)
            done(code == 200 and "" or _("Couldn't reach your hub. Try again."))
        end)
end

---------------------------------------------------------------- choosing a game (gzreader_hubgames.lua)

function Room.open(plugin, id, join, on_open) return HG().open(plugin, Room, id, join, on_open) end
function Room.start(plugin, on_open) return HG().start(plugin, Room, on_open) end
function Room.choices(list, me) return HG().choices(list, me, Room.KIND) end
function Room.choose(plugin, on_open) return HG().choose(plugin, Room, _("Hangman with people on your hub"), on_open) end

return Room
