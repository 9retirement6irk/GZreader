--[[--
Friends on the device hub, and games with them (the owner, 2026-11-30:
"could there be a friends section? I'd like the words with friends game
to be able to have multiple games going with one or multiple people, and
you could send game invites"; the mockup: the Design canvas "Game board:
trophies, scores and friends").

Drawn as cards by gzreader_gamefriendsscreen.lua.

- Friends (`Friends.show`): the people on your hub (and guests, said so):
  first the invites to you (Play / Not now) and the ones you sent (Cancel
  invite); then each person with the games waiting on you with them, how
  many games you've finished together, and Invite to a game.
- Your games (`Friends.showGames`, for a game kind or all): every game you
  have on the hub, as Your turn, Their turn, Invites and Finished: each
  opens its table (the game's own screen); New game with friends.
- New game with friends (`Friends.newGame`): choose who (up to the game's
  seats less you: Word Tiles 3, Mancala 1, Mosaic 1, Bingo 7, Hangman 3, Battleship 1), then the hub makes
  the game with them asked (`invite`): it waits for them to say yes, and
  each sees the invite among their games and on the board.
- People without a Kindle (the owner, 2026-12-20: "if someone doesnt have a
  kindle you could create a qr code or link for them to join from the hub
  where they dont have to login"; then "could the invite link be short and
  the user(s) just type in a code to join the game"): New game with friends
  keeps seats for them, and the hub gives the game a code
  (`Friends.makeCode`: /api/v1/games/<id>/code). The code screen
  (`Friends.showCode`) shows the hub's short /join address, the six digits
  and a QR code of both: each types the code, then their own name, in any
  browser, and plays as a guest of yours. Show code (Your games) makes
  another while seats are free. Play again with them asks them again
  (gzreader_gameagain.lua): their page follows. A guest asked again from
  another phone: QR code on the invite (`Friends.guestLink`), a link of
  their own. Codes and links are shown, never kept or logged.

Several games of a kind at once: the hub has always kept every game a
person is in; the device kept one ("Continue your online game"). Now
every one is listed and opened from Your games.

Closing a game (the owner, 2026-12-21: "make it so you can close games
from the your games menu on the kindle and web ui"): a game you started,
or any game in your list when you manage the hub, has Close in Your games
(the hub says which: `may_close` on each game). It asks first
(`Friends.askClose`), then the hub ends the game for everyone with nobody
winning (`Friends.closeGame`: /api/v1/games/<id>/close), as Close the game
on the hub's Games page does. The others' Kindles say it was closed.

Only numbers go in the log (how many games, invites), never names.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local function HG() return require("gzreader_hubgames") end
local function Screen() return require("gzreader_gameboardscreen") end

local Friends = {
    --- the friends a game may be started with (its seats less you). Bingo: eleven, the hub's twelve to a room less
    --- you (the owner, 2026-12-21: "Raise the bingo limit to 11"; it was seven)
    MAX = setmetatable({ wordtiles = 3, mancala = 1, mosaic = 1, bingo = 11, hangman = 3, battleship = 1, wordguess = 1 }, {
        -- (a table the hub referees takes as many as its game does: gzreader_tablegames.lua)
        __index = function(_t, kind)
            local spec = require("gzreader_tablegames").GAMES[kind]
            return spec and spec.max - 1 or nil
        end }),
    --- a turn limit (days; the hub's setup.pace), for the games taken in turns that can skip one (Word Tiles)
    PACES = { 1, 3, 7, false },
    PACE_KINDS = { wordtiles = true },
    PACE_DEFAULT = 3,
}

--- "a day", "3 days", "a week", "no limit".
function Friends.paceText(days)
    if not days then return _("no limit") end
    if days == 1 then return _("a day") end
    if days == 7 then return _("a week") end
    return T(_("%1 days"), days)
end

local function has(list, x)
    for _i, v in ipairs(type(list) == "table" and list or {}) do if tonumber(v) == x then return true end end
    return false
end

--- "just now", "5 min ago", "2 h ago", "yesterday", "3 days ago".
function Friends.ago(t, now)
    now = now or os.time()
    local d = now - (tonumber(t) or now)
    if d < 90 then return _("just now") end
    if d < 3600 then return T(_("%1 min ago"), math.floor(d / 60)) end
    if d < 86400 then return T(_("%1 h ago"), math.floor(d / 3600)) end
    if d < 2 * 86400 then return _("yesterday") end
    return T(_("%1 days ago"), math.floor(d / 86400))
end

--- A game without turns says who it waits on in its glance (`wait`: people's numbers; Five Letters with two:
--- whoever has a word to choose or guesses left). Is `who` one of them? `g`: a game as Friends.sort keeps it.
function Friends.waitsOn(g, who)
    return g.turn == nil and type(g.glance) == "table" and type(g.glance.wait) == "table" and has(g.glance.wait, who)
end

--- …and the others it waits on, by name ("" when none, or when it has turns).
function Friends.waitingFor(g, me)
    if g.turn ~= nil or type(g.glance) ~= "table" or type(g.glance.wait) ~= "table" then return "" end
    return HG().namesOf(g.glance.wait, me)
end

--- The games from GET /api/v1/games sorted for `me` (only `kind`'s when given, and only
--- the games that can be played with people here): { invites (asked to, not joined),
--- sent (yours, someone still asked), yours (your turn), theirs (theirs, or waiting for
--- someone to join), done (over lately) }, newest first in each.
function Friends.sort(games, me, kind)
    local out = { invites = {}, sent = {}, yours = {}, theirs = {}, done = {} }
    for _i, g in ipairs(type(games) == "table" and games or {}) do
        if type(g) == "table" and Screen().HUB_GAMES[g.kind] and (not kind or g.kind == kind) then
            local mine = has(g.players, me)
            local asked = has(g.invited, me)
            local item = { id = tonumber(g.id), kind = g.kind, by = tonumber(g.by), players = g.players or {}, invited = g.invited or {},
                turn = tonumber(g.turn), updated = tonumber(g.updated) or 0, state = g.state,
                glance = type(g.glance) == "table" and g.glance or nil, pace = tonumber(g.pace), late = g.late == true,
                result = type(g.result) == "table" and g.result or nil,
                challenge = type(g.challenge) == "table" and g.challenge or nil,
                -- (`may_close`: the hub lets you close it from here: you started it, or you manage the hub)
                seats = tonumber(g.seats), code = g.code == true, may_close = g.may_close == true and g.state ~= "over",
                -- (`leave`: you can leave it, and what leaving would be, as the hub says: Friends.leaveText)
                leave = type(g.leave) == "table" and g.state ~= "over" and type(g.leave.how) == "string"
                    and { how = g.leave.how, to = tonumber(g.leave.to), heir = tonumber(g.leave.heir) } or nil }
            if g.state == "over" then
                if mine then out.done[#out.done + 1] = item end
            elseif asked and not mine then
                out.invites[#out.invites + 1] = item
            elseif mine and item.challenge then
                -- (a challenge: yours to play till your time's in, then it waits on the others)
                if has(item.challenge.results, me) then out.theirs[#out.theirs + 1] = item else out.yours[#out.yours + 1] = item end
                if item.by == me and #item.invited > 0 then out.sent[#out.sent + 1] = item end
            elseif mine then
                -- (yours to play once someone's there: nobody's joined yet, it waits on them)
                local alone = #item.players < 2
                -- (a game without turns says who it waits on in its glance, `wait`: Five Letters with two)
                if (item.turn == me or Friends.waitsOn(item, me)) and not alone then out.yours[#out.yours + 1] = item else out.theirs[#out.theirs + 1] = item end
                -- (sent: your invites, and your code for people without a Kindle while it works and a seat is free)
                if (item.by == me and #item.invited > 0) or item.code then out.sent[#out.sent + 1] = item end
            end
        end
    end
    for _k, list in pairs(out) do table.sort(list, function(a, b) return a.updated > b.updated end) end
    return out
end

--- Each other person on the hub, for `me`, with the games: { id, name, guest, together,
--- yours (games waiting on you with them), theirs, asked_you (their invites to you) },
--- those with games waiting on you first, then by name.
function Friends.people(people, me, sorted)
    local out = {}
    for _i, p in ipairs(type(people) == "table" and people or {}) do
        local id = type(p) == "table" and tonumber(p.id)
        if id and id ~= me then
            local row = { id = id, name = tostring(p.name or "?"), guest = p.guest_of ~= nil, together = tonumber(p.together) or 0,
                wins = tonumber(p.wins) or 0, losses = tonumber(p.losses) or 0,
                yours = 0, theirs = 0, asked_you = 0 }
            for _j, g in ipairs(sorted.yours) do if has(g.players, id) then row.yours = row.yours + 1 end end
            for _j, g in ipairs(sorted.theirs) do if has(g.players, id) or has(g.invited, id) then row.theirs = row.theirs + 1 end end
            for _j, g in ipairs(sorted.invites) do if g.by == id then row.asked_you = row.asked_you + 1 end end
            out[#out + 1] = row
        end
    end
    table.sort(out, function(a, b)
        local wa, wb = a.yours + a.asked_you, b.yours + b.asked_you
        if wa ~= wb then return wa > wb end
        if a.guest ~= b.guest then return not a.guest end
        return a.name:lower() < b.name:lower()
    end)
    return out
end

--- What a person's row says under their name.
function Friends.personLine(row)
    local parts = {}
    if row.asked_you > 0 then parts[#parts + 1] = row.asked_you == 1 and _("1 invite to you") or T(_("%1 invites to you"), row.asked_you) end
    if row.yours > 0 then parts[#parts + 1] = row.yours == 1 and _("your turn in 1 game") or T(_("your turn in %1 games"), row.yours) end
    if row.theirs > 0 then parts[#parts + 1] = row.theirs == 1 and _("1 game waiting on them") or T(_("%1 games waiting on them"), row.theirs) end
    if #parts == 0 then parts[1] = _("no games going") end
    if row.together > 0 then parts[#parts + 1] = row.together == 1 and _("1 game played together") or T(_("%1 games played together"), row.together) end
    return table.concat(parts, " · ")
end

--- Wins against them: "You 3 – 2", or nil before any game with a winner.
function Friends.recordText(row)
    if (row.wins or 0) + (row.losses or 0) == 0 then return nil end
    return T(_("You %1 – %2"), row.wins, row.losses)
end

--- A game's scores, from its glance: "You 212 · Mara 187" (players in seat order), or nil.
function Friends.scoresText(g, me)
    -- (Five Letters with two: the guesses each has made so far, in the order they sat down)
    local tries = g.kind == "wordguess" and g.glance and type(g.glance.tries) == "table" and g.glance.tries
    if tries then
        local said = {}
        for i = 1, math.min(2, #g.players) do
            local n = tonumber(tries[i])
            if n then said[#said + 1] = T(n == 1 and _("%1: 1 guess") or _("%1: %2 guesses"), g.players[i] == me and _("You") or HG().name(g.players[i]), n) end
        end
        return #said > 0 and table.concat(said, " · ") or nil
    end
    -- (a table the hub referees: the hub's own line of how it stands)
    if g.glance and type(g.glance.text) == "string" and g.glance.text ~= "" and require("gzreader_tablegames").is(g.kind) then return g.glance.text end
    local sc = g.glance and type(g.glance.scores) == "table" and g.glance.scores
    if not sc then return nil end
    local parts = {}
    for _i, p in ipairs(g.players) do
        local n = tonumber(sc[tostring(p)])
        if n then parts[#parts + 1] = (p == me and _("You") or HG().name(p)) .. " " .. n end
    end
    return #parts > 0 and table.concat(parts, " · ") or nil
end

--- A game's mini board: 225 booleans (the squares with a tile), from its glance, or nil.
function Friends.board(g)
    local b = g.glance and g.glance.board
    if type(b) ~= "string" or #b ~= 225 then return nil end
    local out = {}
    for i = 1, 225 do out[i] = b:sub(i, i) == "1" end
    return out
end

--- How a finished game came out for `me`: "won", "lost", "draw" or nil.
function Friends.outcome(g, me)
    -- (closed, from the hub's Games page or someone's Your games: nobody won, whatever its glance last said)
    if g.result and g.result.closed == true then return "closed" end
    if g.kind == "wordcoop" then return g.result and g.result.solved and "solved" or nil end
    local w = g.result and tonumber(g.result.winner)
    if w == nil and g.glance then w = tonumber(g.glance.winner) end
    if w == nil then return nil end
    if w == 0 then return "draw" end
    return w == me and "won" or "lost"
end

--- A game's line in Your games: "Word Tiles with Mara and Tobin · your turn · 2 h ago".
function Friends.gameLine(g, me, now)
    local Sc = Screen()
    local others = HG().namesOf(g.players, me)
    local name = Sc.gameName(g.kind)
    if g.challenge then
        -- "Crossword challenge: Animals with Mara · 1 of 2 finished · 2 h ago"
        local c = g.challenge
        local parts = { T(_("%1 challenge: %2"), Sc.gameName(c.game), tostring(c.title or "")) .. (others ~= "" and (" " .. T(_("with %1"), others)) or "") }
        local done = #(type(c.results) == "table" and c.results or {})
        if g.state == "over" then parts[#parts + 1] = _("finished")
        elseif has(c.results, me) then parts[#parts + 1] = T(_("%1 of %2 finished"), done, #g.players + #g.invited)
        else parts[#parts + 1] = _("your go") end
        parts[#parts + 1] = Friends.ago(g.updated, now)
        return table.concat(parts, " · ")
    end
    local who
    if g.state == "over" then who = others ~= "" and T(_("with %1"), others) or ""
    elseif #g.invited > 0 and g.by == me then
        local asked = HG().namesOf(g.invited)
        who = others ~= "" and T(_("with %1 · waiting for %2 to say yes"), others, asked) or T(_("waiting for %1 to say yes"), asked)
    elseif others == "" then who = _("waiting for someone to join")
    else who = T(_("with %1"), others) end
    local state
    if g.state == "over" then state = _("finished")
    elseif g.turn == me then state = _("your turn")
    elseif g.turn then state = T(_("%1's turn"), HG().name(g.turn))
    elseif #g.players > 1 then
        -- (a game without turns: who it waits on)
        local them = Friends.waitingFor(g, me)
        if Friends.waitsOn(g, me) then state = _("your go")
        elseif them ~= "" then state = T(_("waiting for %1"), them) end
    end
    local parts = { name .. (who ~= "" and (" " .. who) or "") }
    if state then parts[#parts + 1] = state end
    parts[#parts + 1] = Friends.ago(g.updated, now)
    return table.concat(parts, " · ")
end

--- Count toward the friends' trophies (not as a guest): Board.note, and say what's won.
function Friends.note(plugin, add, most)
    if HG().guest and HG().guest(plugin) then return end
    local ok, new = pcall(function() return require("gzreader_gameboard").note(plugin, add, most) end)
    if ok and type(new) == "table" and #new > 0 then pcall(function() require("gzreader_puzzlescreen").unlocked(new) end) end
end

--- The numbers the friends' trophies keep from a fetch: the games going with others, the most games with one friend.
function Friends.most(sorted, rows)
    local going, together = 0, 0
    for _i, list in ipairs({ sorted.yours, sorted.theirs }) do
        for _j, g in ipairs(list) do if #g.players >= 2 then going = going + 1 end end
    end
    for _i, p in ipairs(rows) do if p.together > together then together = p.together end end
    return { online_most = going, together_most = together }
end

local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 }) end

--- Fetch the games and the people: cb(sorted, people_rows, me, invite_key) (nil when the hub can't be reached).
function Friends.fetch(plugin, kind, cb)
    local hub, guest = plugin.store.hub, HG().guest(plugin)
    local function current() return plugin.store.hub == hub and HG().guest(plugin) == guest end
    HG().people(plugin, function(_names, me, people)
        if not me or not current() then return cb(nil) end
        HG().request(plugin, "GET", "/api/v1/games", nil, function(code, data)
            if code ~= 200 or not current() or type(data.games) ~= "table" then return cb(nil) end
            me = tonumber(data.me) or me
            local all = Friends.sort(data.games, me)
            local sorted = kind and Friends.sort(data.games, me, kind) or all
            local rows = Friends.people(people, me, all)
            Log.info("friends:", #rows, "people,", #sorted.invites, "invite(s),", #sorted.yours, "game(s) your turn")
            local key = require("gzreader_gameinvites").seen(plugin, data.games, me, #all.yours)
            local board = Screen().instance
            if board and board.plugin == plugin then board:setNotices(all, key) end
            Friends.note(plugin, nil, Friends.most(all, rows))
            -- (a challenge's time kept while the hub couldn't be reached: sent now)
            pcall(function() require("gzreader_challenge").flush(plugin) end)
            cb(sorted, rows, me, key)
        end)
    end)
end

--- Open game `g` (joining it first when you're asked to it): its table.
function Friends.open(plugin, g, join, on_close)
    local spec = Screen().HUB_GAMES[g.kind]
    if not spec then return end
    local Room = require(spec.room)
    HG().open(plugin, Room, g.id, join, function(room)
        require(spec.screen).show(plugin, { room = room, on_close = on_close })
    end, on_close)
end

--- An invite to you: Play (join it) or Not now (say no).
function Friends.answer(plugin, g, after)
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    d = ButtonDialog:new{
        title = (g.challenge and T(_("%1 challenges you: %2 (%3)\nThe same puzzle for each of you. Fastest wins."), HG().name(g.by),
                Screen().gameName(g.challenge.game), tostring(g.challenge.title or ""))
            or T(_("%1 invites you to %2"), HG().name(g.by), Screen().gameName(g.kind)))
            .. (#g.players + #g.invited > 2 and ("\n" .. T(_("with %1"), HG().namesOf(g.players, g.by))) or ""),
        title_align = "center",
        buttons = {
            { { text = _("Play"), callback = function()
                UIManager:close(d)
                Friends.note(plugin, { invites_played = 1 })
                Friends.open(plugin, g, true, after)
            end } },
            { { text = _("Not now (say no)"), callback = function()
                UIManager:close(d)
                HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/decline", { no = true }, function(code)
                    if code ~= 200 then return say(HG().whyText(nil)) end
                    Log.info("friends: an invite declined")
                    if after then after() end
                end)
            end } },
            { { text = _("Cancel"), callback = function() UIManager:close(d) end } },
        },
    }
    UIManager:show(d)
    return d
end

--- Close game `g` at the hub (a game you started, or any when you manage the hub): over for everyone, with nobody
--- winning. done(true) once it's closed (or was over already), done(false) when it couldn't be, having said why.
function Friends.closeGame(plugin, g, done)
    HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/close", { close = true }, function(code, data)
        local why = type(data) == "table" and data.error or nil
        Log.info("friends: closing game", g.id, "->", tostring(code), tostring(why or ""))
        if code == 200 then
            say(_("Closed. It's over for everyone."))
            return done(true)
        end
        if why == "over" then
            say(_("That game is over already."))
            return done(true)
        end
        if why == "not_closer" then say(_("Only whoever started a game, or a manager of your hub, can close it."))
        elseif code == 404 then say(_("That game isn't on your hub any more, or your hub needs updating to close games from here."))
        else say(HG().whyText(nil)) end
        done(false)
    end)
end

--- The words that ask before closing game `g` (pure).
function Friends.closeText(g, me)
    local others = HG().namesOf(g.players, me)
    if others == "" and #g.invited > 0 then others = HG().namesOf(g.invited) end
    local kind_name = g.challenge and T(_("%1 challenge"), Screen().gameName(g.challenge.game)) or Screen().gameName(g.kind)
    local what = others ~= "" and T(_("%1 with %2"), kind_name, others) or kind_name
    return T(_("Close %1?\n\nIt ends for everyone, and nobody wins. It can't be opened again."), what)
end

--- Ask, then close game `g`: after() once it's closed.
function Friends.askClose(plugin, g, me, after)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = Friends.closeText(g, me),
        ok_text = _("Close the game"),
        cancel_text = _("Cancel"),
        ok_callback = function()
            Friends.closeGame(plugin, g, function(closed) if closed and after then after() end end)
        end,
    })
    return true
end

--- Leave game (the owner, 2026-12-21: "any player should be able to close a game their in, it should say leave game,
--- and show a message that they are forfeiting"). The hub says of each game you're in whether you can leave it and what
--- leaving would be (`g.leave.how`), and does it by the game's own rules (POST …/leave):
---   forfeit: two are playing: it ends, and the other (`to`) wins;   out: more are playing: you're out, it goes on;
---   end: Hangman, your word: it ends for everyone and nobody wins;  room: it hasn't begun: you're just out of it;
---   off: you gave up in it already: it comes off your list;         close: nobody else is in it: it closes.
--- `heir`: you made it and it goes on, so it passes to them.

--- What leaving game `g` will do, in a line or two (pure): said before it's done.
function Friends.leaveSaid(g)
    local lv = g.leave or {}
    local said
    if lv.how == "forfeit" then said = lv.to and T(_("You forfeit the game, and %1 wins."), HG().name(lv.to)) or _("You forfeit the game.")
    elseif lv.how == "out" then said = _("You forfeit the game. It goes on without you.")
    elseif lv.how == "end" then said = _("You forfeit the game, and it ends for everyone: nobody wins.")
    elseif lv.how == "room" then said = _("It hasn't begun, so there's nothing to forfeit: you just leave it.")
    elseif lv.how == "off" then said = _("You gave up in it already. It comes off your list of games.")
    elseif lv.how == "close" then said = _("Nobody else is in it, so it closes.")
    else said = _("You forfeit the game.") end -- (a word this GZreader doesn't know, from a newer hub)
    if lv.heir then said = said .. " " .. T(_("You made it, so it passes to %1."), HG().name(lv.heir)) end
    return said
end

--- The words that ask before leaving game `g` (pure).
function Friends.leaveText(g, me)
    local others = HG().namesOf(g.players, me)
    local kind_name = Screen().gameName(g.kind)
    local what = others ~= "" and T(_("%1 with %2"), kind_name, others) or kind_name
    return T(_("Leave %1?\n\n%2"), what, Friends.leaveSaid(g))
end

--- What's said once it's left (pure): `how` as the hub did it.
function Friends.leftText(g, how)
    local lv = g.leave or {}
    if how == "forfeit" then return lv.to and T(_("You left the game. %1 wins."), HG().name(lv.to)) or _("You left the game.") end
    if how == "end" then return _("You left the game. It's over for everyone.") end
    if how == "close" then return _("You left the game, and it closed.") end
    return _("You left the game.")
end

--- Which key a game's card has (pure): "leave" (Leave game), "close" (Close game: yours to close, and nobody else
--- is in it, or there's no leaving it: a challenge) or nil. One that's yours to close has Close under Leave game.
function Friends.cardKey(g)
    if g.state == "over" then return nil end
    if g.leave and not (g.may_close and g.leave.how == "close") then return "leave" end
    return g.may_close and "close" or nil
end

--- This Kindle's own note of game `g` as the one to come back to (its room's `<kind>_room`): gone with the game.
function Friends.forget(plugin, g)
    local store = HG().roomStore(plugin)
    local key = tostring(g.kind) .. "_room"
    if type(store) ~= "table" or type(store[key]) ~= "table" or tonumber(store[key].id) ~= g.id then return false end
    store[key] = nil
    if plugin.saveSoon then plugin:saveSoon() elseif plugin.save then plugin:save() end
    return true
end

--- Leave game `g` at the hub. done(true) once it's left (or was over already), done(false) when it couldn't be,
--- having said why.
function Friends.leaveGame(plugin, g, done)
    HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/leave", { leave = true }, function(code, data)
        local why = type(data) == "table" and data.error or nil
        local how = type(data) == "table" and data.left or nil
        Log.info("friends: leaving game", g.id, "->", tostring(code), tostring(how or why or ""))
        if code == 200 then
            Friends.forget(plugin, g) -- (the game board no longer offers to go back to it)
            say(Friends.leftText(g, how))
            return done(true)
        end
        if why == "over" then
            say(_("That game is over already."))
            return done(true)
        end
        if code == 404 then say(_("That game isn't on your hub any more, or your hub needs updating to leave games from here."))
        elseif code == 409 then say(_("The game changed just now. Have another look at it."))
        else say(HG().whyText(nil)) end
        done(false)
    end)
end

--- Ask, then leave game `g`: after() once it's left.
function Friends.askLeave(plugin, g, me, after)
    local ConfirmBox = require("ui/widget/confirmbox")
    local box = ConfirmBox:new{
        text = Friends.leaveText(g, me),
        ok_text = _("Leave the game"),
        cancel_text = _("Cancel"),
        ok_callback = function()
            Friends.leaveGame(plugin, g, function(left) if left and after then after() end end)
        end,
    }
    UIManager:show(box)
    return box
end

--- Leave game on a card (where the screen is touched, a card has room for one key). A game that's also yours to
--- close (you started it, or you manage the hub) asks which, under what leaving does: leave it, or close it for
--- everyone; any other asks only before leaving. after() once it's left or closed.
function Friends.askLeaveOrClose(plugin, g, me, after)
    if not g.may_close then return Friends.askLeave(plugin, g, me, after) end
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    d = ButtonDialog:new{ title = Friends.leaveText(g, me), title_align = "center", buttons = {
        { { text = _("Leave the game"), callback = function()
            UIManager:close(d)
            Friends.leaveGame(plugin, g, function(left) if left and after then after() end end)
        end } },
        { { text = _("Close it for everyone…"), callback = function() UIManager:close(d); Friends.askClose(plugin, g, me, after) end } },
        { { text = _("Cancel"), callback = function() UIManager:close(d) end } },
    } }
    UIManager:show(d)
    return d
end

--- Take back the invites still waiting in game `g` (yours).
function Friends.cancelInvites(plugin, g, after)
    local left = #g.invited
    for _i, who in ipairs(g.invited) do
        HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/uninvite", { who = who }, function()
            left = left - 1
            if left == 0 then Log.info("friends: invites taken back"); if after then after() end end
        end)
    end
end

--- Make game `kind` with `ids` asked to it (`pace`: days a turn may take, Word Tiles), and `guests` (names: people
--- without a Kindle, each asked as a guest of yours with a link): on_open(room) once it's made (your table, waiting
--- for them), then each guest's QR code.
function Friends.invite(plugin, kind, ids, on_open, pace, extra)
    extra = extra or 0
    local spec = Screen().HUB_GAMES[kind]
    local Room = require(spec.room)
    HG().people(plugin, function(_names, me)
        local body = { kind = kind, invite = #ids > 0 and ids or nil, setup = Room.setup(#ids + extra + 1, Friends.PACE_KINDS[kind] and pace or nil),
            turn = Room.TURNS and me or nil }
        HG().request(plugin, "POST", "/api/v1/games", body, function(code, data)
            if code ~= 200 or type(data.game) ~= "table" then
                return say(code == 400 and _("That's more people than this game takes.") or HG().whyText(type(data) == "table" and data.error or nil))
            end
            local id = tonumber(data.game.id)
            Log.info("friends: a game made,", #ids, "asked,", extra, "seats for people without a Kindle")
            Friends.note(plugin, { invites_sent = 1 })
            HG().open(plugin, Room, id, false, function(room)
                on_open(room)
                if extra > 0 then Friends.makeCode(plugin, { id = id, kind = kind }) end
            end)
        end)
    end)
end

---------------------------------------------------------------- people without a Kindle

--- A link from the hub, whole: the hub's outside address when it has one, else the one this Kindle reaches it at.
function Friends.linkOf(plugin, data)
    if type(data.url) == "string" and data.url:match("^https?://") then return data.url end
    local st = plugin.store.hub
    local server = type(st) == "table" and type(st.server) == "string" and st.server:gsub("/+$", "") or ""
    return server .. tostring(data.path or "")
end

--- Where people without a Kindle type a code: the hub's /join page, as it's shown (no "https://").
function Friends.joinAddress(plugin, data)
    local whole = type(data.address) == "string" and data.address:match("^https?://") and data.address
        or Friends.linkOf(plugin, { path = "/join" })
    return (whole:gsub("^https://", ""))
end

--- A code for game `g` ({ id, kind }) that people without a Kindle type on the hub's /join page: its screen.
function Friends.makeCode(plugin, g)
    -- (a field in the body: an empty table would go as a JSON list, which the hub refuses)
    HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/code", { new = true }, function(code, data)
        if code ~= 200 or type(data) ~= "table" or type(data.code) ~= "string" then
            return say(code == 409 and type(data) == "table" and data.error == "full" and _("There's no seat left in that game.")
                or HG().whyText(type(data) == "table" and data.error or nil))
        end
        Log.info("friends: a code made,", tonumber(data.left) or 0, "seats free")
        Friends.showCode(plugin, g.kind, data)
    end)
end

--- The code screen: the short address, the code, and a QR code with both (a phone scans it; the code's typed in).
function Friends.showCode(plugin, kind, data)
    local left = tonumber(data.left) or 1
    local screen = require("gzreader_pairscreen"):new{
        title = T(_("%1 with people without a Kindle"), Screen().gameName(kind)),
        instructions = (left == 1 and _("1 seat is free.") or T(_("%1 seats are free."), left)) .. " "
            .. _("They scan this with a phone, or type the address and the code in any browser, then their name. No account needed. The code works for a day, and their phone must reach your hub."),
        url = Friends.linkOf(plugin, data),
        address = Friends.joinAddress(plugin, data),
        address_intro = _("Or in a browser, go to"),
        pin = data.code,
        pin_label = _("Code %1"),
        button_text = _("Done"),
        footer = _("Press Back when they've joined."),
    }
    UIManager:show(screen)
    return screen
end

--- A guest's link again (a new one: the old ones still work), for game `g`'s guest `who`: its QR code.
function Friends.guestLink(plugin, g, who)
    HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/guest", { who = who }, function(code, data)
        if code ~= 200 or type(data) ~= "table" or type(data.path) ~= "string" then return say(HG().whyText(type(data) == "table" and data.error or nil)) end
        Log.info("friends: a guest's link shown again")
        -- (their name as the hub says it: one who joined with a code may be newer than the names this Kindle has)
        local name = HG().names[tonumber(who) or -1] or (type(data.guest) == "table" and type(data.guest.name) == "string" and data.guest.name) or HG().name(who)
        Friends.showLink(plugin, g.kind, name, Friends.linkOf(plugin, data))
    end)
end

--- A guest's own link as a QR code (a phone scans it; the address under it for one that can't).
function Friends.showLink(plugin, kind, name, link)
    local screen = require("gzreader_pairscreen"):new{
        title = T(_("%1 can play on a phone"), name),
        instructions = not kind and _("Scan this private link to return to your games. Share it only with this guest. On the same browser you can also use Your games here on the join page.")
            or T(_("Scan this with a phone or tablet. %1 plays %2 in its browser, without an account; the link opens only their games on your hub."),
            name, Screen().gameName(kind)),
        url = link,
        address_note = _("Their phone must reach your hub: on this Wi-Fi, or anywhere if your hub is on the internet. No camera? Send them this address:"),
        button_text = _("Done"),
        footer = _("Press Back when they've scanned it."),
    }
    UIManager:show(screen)
    return screen
end

--- Guest controls belong to the host, independent of the selected game.
function Friends.manageGuest(plugin, person, removed)
    local dialog
    local function request(action)
        HG().request(plugin, "POST", "/api/v1/people/guest", { who = person.id, action = action }, function(code, data)
            local why = type(data) == "table" and data.error
            if why == "playing" then return say(_("Finish or close this guest's games before removing them.")) end
            if why == "no_games" then return say(_("Invite this guest to a game first.")) end
            if code ~= 200 or type(data) ~= "table" then return say(HG().whyText(why)) end
            if action == "link" and type(data.path) == "string" then
                return Friends.showLink(plugin, nil, person.name, Friends.linkOf(plugin, data))
            elseif action == "remove" and data.removed then
                HG().names[person.id] = nil
                removed()
            end
        end)
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = person.name,
        buttons = {
            { { text = _("New private QR code"), callback = function()
                UIManager:close(dialog)
                request("link")
            end } },
            { { text = _("Remove guest"), callback = function()
                UIManager:close(dialog)
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = T(_("Remove %1? This cancels their invites and revokes all their links."), person.name),
                    ok_text = _("Remove guest"), ok_callback = function() request("remove") end,
                })
            end } },
            { { text = _("Cancel"), callback = function() UIManager:close(dialog) end } },
        },
    }
    UIManager:show(dialog)
end

--- New game with friends: who (rows to tick; `chosen`: { [id] = true } to start with; People without a Kindle: a
--- tap for one more seat, for a code they type), then the hub makes it with them asked. on_open(room).
function Friends.newGame(plugin, kind, chosen, on_open)
    local ButtonDialog = require("ui/widget/buttondialog")
    chosen = chosen or {}
    local extra = 0
    local max = Friends.MAX[kind] or 1
    local pace = Friends.PACE_KINDS[kind] and Friends.PACE_DEFAULT or nil
    -- (a Kindle handed to a guest asks no guests of its own)
    local may_ask_guests = not HG().guest(plugin)
    HG().request(plugin, "GET", "/api/v1/people", nil, function(code, data)
        if code ~= 200 then return say(HG().whyText(nil)) end
        local me = tonumber(data.me)
        local list = {}
        for _i, p in ipairs(type(data.people) == "table" and data.people or {}) do
            if type(p) == "table" and tonumber(p.id) and tonumber(p.id) ~= me then
                list[#list + 1] = { id = tonumber(p.id), name = tostring(p.name or "?"),
                    own_guest = may_ask_guests and me and tonumber(p.guest_of) == me }
            end
        end
        if #list == 0 and not may_ask_guests then return say(_("Nobody else is on your hub yet. Add people on the hub's Users page, or hand this Kindle to a friend.")) end
        local d
        local function show()
            if d then UIManager:close(d) end
            local n = extra
            for _k, on in pairs(chosen) do if on then n = n + 1 end end
            local rows = {}
            for _i, p in ipairs(list) do
                local on = chosen[p.id] == true
                rows[#rows + 1] = { { text = (on and "\u{2611} " or "\u{2610} ") .. p.name, enabled = on or n < max, callback = function()
                    chosen[p.id] = not on or nil
                    show()
                end } }
                if p.own_guest then
                    rows[#rows][2] = { text = _("Manage guest"), callback = function()
                        Friends.manageGuest(plugin, p, function()
                            chosen[p.id] = nil
                            for i, item in ipairs(list) do if item == p then table.remove(list, i); break end end
                            if Friends.dialog == d then show() end
                        end)
                    end }
                end
            end
            if may_ask_guests then
                -- (seats for people without a Kindle, who join with a code: a tap for one more, and back to none)
                rows[#rows + 1] = { { text = extra == 0 and _("People without a Kindle: none") or T(_("People without a Kindle: %1"), extra),
                    enabled = extra > 0 or n < max, callback = function()
                        extra = n < max and extra + 1 or 0
                        show()
                    end } }
            end
            local names, labels = {}, {}
            for _i, p in ipairs(list) do if chosen[p.id] then names[#names + 1] = p.id; labels[#labels + 1] = p.name end end
            if extra == 1 then labels[#labels + 1] = _("someone without a Kindle")
            elseif extra > 1 then labels[#labels + 1] = T(_("%1 people without a Kindle"), extra) end
            local everyone = #labels <= 1 and (labels[1] or "") or T(_("%1 and %2"), table.concat(labels, ", ", 1, #labels - 1), labels[#labels])
            if Friends.PACE_KINDS[kind] then
                -- (a turn within: a day, 3 days, a week, or no limit; a tap for the next)
                rows[#rows + 1] = { { text = T(_("A turn within: %1"), Friends.paceText(pace)), callback = function()
                    local k = 1
                    for i, v in ipairs(Friends.PACES) do if v == (pace or false) then k = i end end
                    pace = Friends.PACES[k % #Friends.PACES + 1] or nil
                    show()
                end } }
            end
            rows[#rows + 1] = {
                { text = _("Cancel"), callback = function() UIManager:close(d) end },
                { text = n > 0 and T(_("Invite %1"), everyone) or _("Choose who to invite"), enabled = n > 0, callback = function()
                    UIManager:close(d)
                    Friends.invite(plugin, kind, names, on_open, pace, extra)
                end },
            }
            d = ButtonDialog:new{ title = T(_("New %1 game with friends\nUp to %2 · %3 chosen"), Screen().gameName(kind), max, n), title_align = "center", buttons = rows }
            UIManager:show(d)
            Friends.dialog = d
        end
        show()
    end)
end

--- Your games on the hub (of `kind`, or all), as cards: gzreader_gamefriendsscreen.lua.
function Friends.showGames(plugin, kind, on_close)
    return require("gzreader_gamefriendsscreen").show(plugin, "games", kind, on_close)
end

--- Friends (invites first, then everyone on your hub), as cards.
function Friends.show(plugin, on_close)
    return require("gzreader_gamefriendsscreen").show(plugin, "friends", nil, on_close)
end

--- What the board's Friends card says: { waiting, invites } from the last check-in or fetch.
function Friends.counts(plugin)
    local st = type(plugin.store.hub) == "table" and plugin.store.hub.games or nil
    return { waiting = type(st) == "table" and tonumber(st.your_turn) or 0, invites = type(st) == "table" and tonumber(st.invites) or 0 }
end

return Friends
