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
- Someone without a Kindle (the owner, 2026-12-20: "if someone doesnt have a
  kindle you could create a qr code or link for them to join from the hub
  where they dont have to login"): a name, asked as a guest of yours
  (`Friends.asGuests`: the hub's /api/v1/games/<id>/guest), and a QR code of
  their link (`Friends.showLink`) to open the hub's guest page in a phone's
  browser. The link is shown, never kept or logged. Play again with them
  asks them again (gzreader_gameagain.lua): their page follows.

Several games of a kind at once: the hub has always kept every game a
person is in; the device kept one ("Continue your online game"). Now
every one is listed and opened from Your games.

Only numbers go in the log (how many games, invites), never names.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local function HG() return require("gzreader_hubgames") end
local function Screen() return require("gzreader_gameboardscreen") end

local Friends = {
    --- the friends a game may be started with (its seats less you)
    MAX = { wordtiles = 3, mancala = 1, mosaic = 1, bingo = 7, hangman = 3, battleship = 1 },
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
                challenge = type(g.challenge) == "table" and g.challenge or nil }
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
                if item.turn == me and not alone then out.yours[#out.yours + 1] = item else out.theirs[#out.theirs + 1] = item end
                if item.by == me and #item.invited > 0 then out.sent[#out.sent + 1] = item end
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
    elseif g.turn then state = T(_("%1's turn"), HG().name(g.turn)) end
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

--- Fetch the games and the people: cb(sorted, people_rows, me) (nil when the hub can't be reached).
function Friends.fetch(plugin, kind, cb)
    HG().people(plugin, function(_names, me)
        HG().request(plugin, "GET", "/api/v1/people", nil, function(pcode, pdata)
            HG().request(plugin, "GET", "/api/v1/games", nil, function(code, data)
                if code ~= 200 or not me then return cb(nil) end
                me = tonumber(data.me) or me
                local sorted = Friends.sort(data.games, me, kind)
                local rows = Friends.people(pcode == 200 and pdata.people or {}, me, Friends.sort(data.games, me))
                Log.info("friends:", #rows, "people,", #sorted.invites, "invite(s),", #sorted.yours, "game(s) your turn")
                -- (the board's Friends card says how many, till the next check-in)
                local all = Friends.sort(data.games, me)
                local st = plugin.store.hub
                if type(st) == "table" then st.games = { your_turn = #all.yours, invites = #all.invites } end
                local board = Screen().instance
                if board and board.plugin == plugin then board:setNotices(all) end
                Friends.note(plugin, nil, Friends.most(all, rows))
                -- (a challenge's time kept while the hub couldn't be reached: sent now)
                pcall(function() require("gzreader_challenge").flush(plugin) end)
                cb(sorted, rows, me)
            end)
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
function Friends.invite(plugin, kind, ids, on_open, pace, guests)
    guests = guests or {}
    local spec = Screen().HUB_GAMES[kind]
    local Room = require(spec.room)
    HG().people(plugin, function(_names, me)
        local body = { kind = kind, invite = #ids > 0 and ids or nil, setup = Room.setup(#ids + #guests + 1, Friends.PACE_KINDS[kind] and pace or nil),
            turn = Room.TURNS and me or nil }
        HG().request(plugin, "POST", "/api/v1/games", body, function(code, data)
            if code ~= 200 or type(data.game) ~= "table" then
                return say(code == 400 and _("That's more people than this game takes.") or HG().whyText(type(data) == "table" and data.error or nil))
            end
            local id = tonumber(data.game.id)
            Log.info("friends: a game made,", #ids, "asked,", #guests, "without a Kindle")
            Friends.note(plugin, { invites_sent = 1 })
            Friends.asGuests(plugin, id, guests, function(links)
                HG().open(plugin, Room, id, false, function(room)
                    on_open(room)
                    Friends.showLinks(plugin, kind, links)
                end)
            end)
        end)
    end)
end

---------------------------------------------------------------- someone without a Kindle

--- A guest's link, whole: the hub's outside address when it has one, else the one this Kindle reaches it at.
function Friends.linkOf(plugin, data)
    if type(data.url) == "string" and data.url:match("^https?://") then return data.url end
    local st = plugin.store.hub
    local server = type(st) == "table" and type(st.server) == "string" and st.server:gsub("/+$", "") or ""
    return server .. tostring(data.path or "")
end

--- Ask each of `names` (people without a Kindle) to game `id` as a guest of yours: done({ { name, link } }) (in the
--- same order, those the hub took; it says why for the others).
function Friends.asGuests(plugin, id, names, done)
    local links, i = {}, 0
    local function nextOne()
        i = i + 1
        if i > #names then return done(links) end
        HG().request(plugin, "POST", "/api/v1/games/" .. id .. "/guest", { name = names[i] }, function(code, data)
            if code == 200 and type(data) == "table" and type(data.path) == "string" then
                links[#links + 1] = { name = names[i], link = Friends.linkOf(plugin, data) }
            else
                say(code == 409 and type(data) == "table" and data.error == "full" and _("There's no seat left in that game.")
                    or HG().whyText(type(data) == "table" and data.error or nil))
            end
            nextOne()
        end)
    end
    nextOne()
end

--- A guest's link again (a new one: the old ones still work), for game `g`'s guest `who`: its QR code.
function Friends.guestLink(plugin, g, who)
    HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/guest", { who = who }, function(code, data)
        if code ~= 200 or type(data) ~= "table" or type(data.path) ~= "string" then return say(HG().whyText(type(data) == "table" and data.error or nil)) end
        Log.info("friends: a guest's link shown again")
        Friends.showLinks(plugin, g.kind, { { name = HG().name(who), link = Friends.linkOf(plugin, data) } })
    end)
end

--- Each guest's link as a QR code, one after another (a phone scans it; the address under it for one that can't).
function Friends.showLinks(plugin, kind, links, i)
    i = i or 1
    local l = links and links[i]
    if not l then return end
    local screen = require("gzreader_pairscreen"):new{
        title = T(_("%1 can play on a phone"), l.name),
        instructions = T(_("Scan this with a phone or tablet. %1 plays %2 in its browser, without an account; the link opens only their games on your hub."),
            l.name, Screen().gameName(kind)),
        url = l.link,
        address_note = _("Their phone must reach your hub: on this Wi-Fi, or anywhere if your hub is on the internet. No camera? Send them this address:"),
        button_text = _("Done"),
        footer = _("Press Back when they've scanned it."),
        on_cancel = function() Friends.showLinks(plugin, kind, links, i + 1) end,
    }
    UIManager:show(screen)
    return screen
end

--- New game with friends: who (rows to tick; `chosen`: { [id] = true } to start with; Someone without a Kindle…
--- adds a name, asked as a guest with a link), then the hub makes it with them asked. on_open(room).
function Friends.newGame(plugin, kind, chosen, on_open)
    local ButtonDialog = require("ui/widget/buttondialog")
    chosen = chosen or {}
    local guests = {}
    local max = Friends.MAX[kind] or 1
    local pace = Friends.PACE_KINDS[kind] and Friends.PACE_DEFAULT or nil
    -- (a Kindle handed to a guest asks no guests of its own)
    local may_ask_guests = not HG().guest(plugin)
    HG().request(plugin, "GET", "/api/v1/people", nil, function(code, data)
        if code ~= 200 then return say(HG().whyText(nil)) end
        local me = tonumber(data.me)
        local list = {}
        for _i, p in ipairs(type(data.people) == "table" and data.people or {}) do
            if type(p) == "table" and tonumber(p.id) and tonumber(p.id) ~= me then list[#list + 1] = { id = tonumber(p.id), name = tostring(p.name or "?") } end
        end
        if #list == 0 and not may_ask_guests then return say(_("Nobody else is on your hub yet. Add people on the hub's Users page, or hand this Kindle to a friend.")) end
        local d
        local function show()
            if d then UIManager:close(d) end
            local n = #guests
            for _k, on in pairs(chosen) do if on then n = n + 1 end end
            local rows = {}
            for _i, p in ipairs(list) do
                local on = chosen[p.id] == true
                rows[#rows + 1] = { { text = (on and "\u{2611} " or "\u{2610} ") .. p.name, enabled = on or n < max, callback = function()
                    chosen[p.id] = not on or nil
                    show()
                end } }
            end
            -- (people without a Kindle: ticked as they're added, a tap takes one off)
            for i, name in ipairs(guests) do
                rows[#rows + 1] = { { text = "\u{2611} " .. T(_("%1 · no Kindle"), name), callback = function()
                    table.remove(guests, i)
                    show()
                end } }
            end
            if may_ask_guests then
                rows[#rows + 1] = { { text = _("Someone without a Kindle…"), enabled = n < max, callback = function()
                    Friends.askGuestName(function(name)
                        if name then guests[#guests + 1] = name end
                        show()
                    end)
                end } }
            end
            local names, labels = {}, {}
            for _i, p in ipairs(list) do if chosen[p.id] then names[#names + 1] = p.id; labels[#labels + 1] = p.name end end
            for _i, name in ipairs(guests) do labels[#labels + 1] = name end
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
                    Friends.invite(plugin, kind, names, on_open, pace, guests)
                end },
            }
            d = ButtonDialog:new{ title = T(_("New %1 game with friends\nUp to %2 · %3 chosen"), Screen().gameName(kind), max, n), title_align = "center", buttons = rows }
            UIManager:show(d)
            Friends.dialog = d
        end
        show()
    end)
end

--- The name of someone without a Kindle (as the hub will call them, a guest of yours): done(name) or done(nil).
function Friends.askGuestName(done)
    local InputDialog = require("ui/widget/inputdialog")
    local input
    input = InputDialog:new{
        title = _("Someone without a Kindle"),
        description = _("They play in a phone's or computer's browser, with a link from a QR code: no account, and nothing of your hub but their games. Their name, as you'd like it shown:"),
        input = "",
        input_hint = _("Their name"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(input); done(nil) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local name = HG().cleanGuest(input:getInputText())
                if not name then return end
                UIManager:close(input)
                done(name)
            end },
        } },
    }
    UIManager:show(input)
    input:onShowKeyboard()
    return input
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
