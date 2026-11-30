--[[--
Friends on the device hub, and games with them (the owner, 2026-11-30:
"could there be a friends section? I'd like the words with friends game
to be able to have multiple games going with one or multiple people, and
you could send game invites"; the mockup: the Design canvas "Game board:
trophies, scores and friends").

- Friends (`Friends.show`): the people on your hub (and guests, said so):
  first the invites to you (Play / Not now) and the ones you sent (Cancel
  invite); then each person with the games waiting on you with them, how
  many games you've finished together, and Invite to a game.
- Your games (`Friends.showGames`, for a game kind or all): every game you
  have on the hub, as Your turn, Their turn, Invites and Finished: each
  opens its table (the game's own screen); New game with friends.
- New game with friends (`Friends.newGame`): choose who (up to the game's
  seats less you: Word Tiles 3, Mancala 1, Bingo 7), then the hub makes
  the game with them asked (`invite`): it waits for them to say yes, and
  each sees the invite among their games and on the board.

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
    MAX = { wordtiles = 3, mancala = 1, bingo = 7 },
}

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
                turn = tonumber(g.turn), updated = tonumber(g.updated) or 0, state = g.state }
            if g.state == "over" then
                if mine then out.done[#out.done + 1] = item end
            elseif asked and not mine then
                out.invites[#out.invites + 1] = item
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

--- A game's line in Your games: "Word Tiles with Mara and Tobin · your turn · 2 h ago".
function Friends.gameLine(g, me, now)
    local Sc = Screen()
    local others = HG().namesOf(g.players, me)
    local name = Sc.gameName(g.kind)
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
                local st = plugin.store.hub
                if type(st) == "table" then st.games = { your_turn = #Friends.sort(data.games, me).yours, invites = #Friends.sort(data.games, me).invites } end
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
    Room.open(plugin, g.id, join, function(room)
        require(spec.screen).show(plugin, { room = room, on_close = on_close })
    end)
end

--- An invite to you: Play (join it) or Not now (say no).
function Friends.answer(plugin, g, after)
    local ButtonDialog = require("ui/widget/buttondialog")
    local d
    d = ButtonDialog:new{
        title = T(_("%1 invites you to %2"), HG().name(g.by), Screen().gameName(g.kind))
            .. (#g.players + #g.invited > 2 and ("\n" .. T(_("with %1"), HG().namesOf(g.players, g.by))) or ""),
        title_align = "center",
        buttons = {
            { { text = _("Play"), callback = function() UIManager:close(d); Friends.open(plugin, g, true, after) end } },
            { { text = _("Not now (say no)"), callback = function()
                UIManager:close(d)
                HG().request(plugin, "POST", "/api/v1/games/" .. g.id .. "/decline", {}, function(code)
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

--- Make game `kind` with `ids` asked to it: on_open(room) once it's made (your table, waiting for them).
function Friends.invite(plugin, kind, ids, on_open)
    local spec = Screen().HUB_GAMES[kind]
    local Room = require(spec.room)
    HG().people(plugin, function(_names, me)
        local body = { kind = kind, invite = ids, setup = Room.setup(#ids + 1), turn = Room.TURNS and me or nil }
        HG().request(plugin, "POST", "/api/v1/games", body, function(code, data)
            if code ~= 200 or type(data.game) ~= "table" then
                return say(code == 400 and _("That's more people than this game takes.") or HG().whyText(type(data) == "table" and data.error or nil))
            end
            Log.info("friends: a game made,", #ids, "asked")
            HG().open(plugin, Room, tonumber(data.game.id), false, on_open)
        end)
    end)
end

--- New game with friends: who (rows to tick; `chosen`: { [id] = true } to start with), then
--- the hub makes it with them asked. on_open(room).
function Friends.newGame(plugin, kind, chosen, on_open)
    local ButtonDialog = require("ui/widget/buttondialog")
    chosen = chosen or {}
    local max = Friends.MAX[kind] or 1
    HG().request(plugin, "GET", "/api/v1/people", nil, function(code, data)
        if code ~= 200 then return say(HG().whyText(nil)) end
        local me = tonumber(data.me)
        local list = {}
        for _i, p in ipairs(type(data.people) == "table" and data.people or {}) do
            if type(p) == "table" and tonumber(p.id) and tonumber(p.id) ~= me then list[#list + 1] = { id = tonumber(p.id), name = tostring(p.name or "?") } end
        end
        if #list == 0 then return say(_("Nobody else is on your hub yet. Add people on the hub's Users page, or hand this Kindle to a friend.")) end
        local d
        local function show()
            if d then UIManager:close(d) end
            local n = 0
            for _k, on in pairs(chosen) do if on then n = n + 1 end end
            local rows = {}
            for _i, p in ipairs(list) do
                local on = chosen[p.id] == true
                rows[#rows + 1] = { { text = (on and "\u{2611} " or "\u{2610} ") .. p.name, enabled = on or n < max, callback = function()
                    chosen[p.id] = not on or nil
                    show()
                end } }
            end
            local names = {}
            for _i, p in ipairs(list) do if chosen[p.id] then names[#names + 1] = p.id end end
            rows[#rows + 1] = {
                { text = _("Cancel"), callback = function() UIManager:close(d) end },
                { text = n > 0 and T(_("Invite %1"), HG().namesOf(names)) or _("Choose who to invite"), enabled = n > 0, callback = function()
                    UIManager:close(d)
                    Friends.invite(plugin, kind, names, on_open)
                end },
            }
            d = ButtonDialog:new{ title = T(_("New %1 game with friends\nUp to %2 · %3 chosen"), Screen().gameName(kind), max, n), title_align = "center", buttons = rows }
            UIManager:show(d)
            Friends.dialog = d
        end
        show()
    end)
end

--- A list on its own screen (KOReader's Menu): `rows` { text, mandatory, callback, bold, dim }.
local function listScreen(title, rows, on_close)
    local Menu = require("ui/widget/menu")
    local items = {}
    for _i, r in ipairs(rows) do
        items[#items + 1] = { text = r.text, mandatory = r.mandatory, bold = r.bold, dim = r.dim, callback = r.callback, keep_menu_open = true }
    end
    local menu
    menu = Menu:new{
        name = "gz_friends", title = title, item_table = items, covers_fullscreen = true, is_borderless = true, is_popout = false,
        items_max_lines = 2, items_per_page = 8,
        title_bar_fm_style = true,
        onMenuSelect = function(_m, item) if item.callback then item.callback() end return true end,
        close_callback = function() UIManager:close(menu); if on_close then on_close() end end,
    }
    UIManager:show(menu)
    return menu
end

--- Your games on the hub (of `kind`, or all): Your turn, Their turn, Invites, Finished; New game with friends.
function Friends.showGames(plugin, kind, on_close)
    local menu
    local function reload() if menu then UIManager:close(menu); menu = nil end; Friends.showGames(plugin, kind, on_close) end
    local function back() if menu then UIManager:close(menu); menu = nil end; reload() end
    Friends.fetch(plugin, kind, function(sorted, _rows, me)
        if not sorted then return say(HG().whyText(nil)) end
        local rows = {}
        local function section(title, list, fn)
            if #list == 0 then return end
            rows[#rows + 1] = { text = title, bold = true, dim = true }
            for _i, g in ipairs(list) do rows[#rows + 1] = { text = "   " .. Friends.gameLine(g, me), callback = function() fn(g) end } end
        end
        if kind then
            rows[#rows + 1] = { text = _("New game with friends…"), bold = true, callback = function()
                Friends.newGame(plugin, kind, nil, function(room)
                    local spec = Screen().HUB_GAMES[kind]
                    require(spec.screen).show(plugin, { room = room, on_close = back })
                end)
            end }
        end
        section(_("Invites to you"), sorted.invites, function(g) Friends.answer(plugin, g, back) end)
        section(T(_("Your turn (%1)"), #sorted.yours), sorted.yours, function(g) Friends.open(plugin, g, false, back) end)
        section(T(_("Their turn (%1)"), #sorted.theirs), sorted.theirs, function(g)
            if g.by == me and #g.invited > 0 then
                local ButtonDialog = require("ui/widget/buttondialog")
                local d
                d = ButtonDialog:new{ title = Friends.gameLine(g, me), title_align = "center", buttons = {
                    { { text = _("Open the game"), callback = function() UIManager:close(d); Friends.open(plugin, g, false, back) end } },
                    { { text = _("Cancel the invite"), callback = function() UIManager:close(d); Friends.cancelInvites(plugin, g, back) end } },
                    { { text = _("Cancel"), callback = function() UIManager:close(d) end } },
                } }
                return UIManager:show(d)
            end
            Friends.open(plugin, g, false, back)
        end)
        section(_("Finished lately"), sorted.done, function(g) Friends.open(plugin, g, false, back) end)
        if #sorted.invites + #sorted.yours + #sorted.theirs + #sorted.done == 0 then
            rows[#rows + 1] = { text = _("No games on your hub yet."), dim = true }
        end
        menu = listScreen(kind and T(_("%1: your games"), Screen().gameName(kind)) or _("Your games on the hub"), rows, on_close)
        Friends.menu = menu
    end)
end

--- Friends: invites first, then everyone on your hub.
function Friends.show(plugin, on_close)
    local menu
    local function back() if menu then UIManager:close(menu); menu = nil end; Friends.show(plugin, on_close) end
    Friends.fetch(plugin, nil, function(sorted, people, me)
        if not sorted then return say(HG().whyText(nil)) end
        local rows = {}
        if #sorted.invites + #sorted.sent > 0 then
            rows[#rows + 1] = { text = _("Invites"), bold = true, dim = true }
            for _i, g in ipairs(sorted.invites) do
                rows[#rows + 1] = { text = "   " .. T(_("%1 invites you to %2"), HG().name(g.by), Screen().gameName(g.kind)), mandatory = Friends.ago(g.updated),
                    callback = function() Friends.answer(plugin, g, back) end }
            end
            for _i, g in ipairs(sorted.sent) do
                rows[#rows + 1] = { text = "   " .. T(_("You invited %1 to %2"), HG().namesOf(g.invited), Screen().gameName(g.kind)), mandatory = _("Cancel invite"),
                    callback = function() Friends.cancelInvites(plugin, g, back) end }
            end
        end
        rows[#rows + 1] = { text = _("Friends"), bold = true, dim = true }
        for _i, p in ipairs(people) do
            rows[#rows + 1] = { text = "   " .. p.name .. (p.guest and (" · " .. _("a guest")) or "") .. "\n      " .. Friends.personLine(p),
                mandatory = _("Invite"), callback = function()
                    local ButtonDialog = require("ui/widget/buttondialog")
                    local d
                    local buttons = {}
                    for _k, kind in ipairs({ "wordtiles", "mancala", "bingo" }) do
                        buttons[#buttons + 1] = { { text = T(_("Invite to %1"), Screen().gameName(kind)), callback = function()
                            UIManager:close(d)
                            Friends.newGame(plugin, kind, { [p.id] = true }, function(room)
                                require(Screen().HUB_GAMES[kind].screen).show(plugin, { room = room, on_close = back })
                            end)
                        end } }
                    end
                    if p.yours + p.theirs > 0 then
                        buttons[#buttons + 1] = { { text = _("Your games on the hub"), callback = function() UIManager:close(d); Friends.showGames(plugin, nil, back) end } }
                    end
                    buttons[#buttons + 1] = { { text = _("Cancel"), callback = function() UIManager:close(d) end } }
                    d = ButtonDialog:new{ title = p.name .. "\n" .. Friends.personLine(p), title_align = "center", buttons = buttons }
                    UIManager:show(d)
                end }
        end
        if #people == 0 then rows[#rows + 1] = { text = "   " .. _("Nobody else is on your hub yet."), dim = true } end
        menu = listScreen(_("Friends"), rows, on_close)
        Friends.menu = menu
    end)
end

--- What the board's Friends card says: { waiting, invites } from the last check-in or fetch.
function Friends.counts(plugin)
    local st = type(plugin.store.hub) == "table" and plugin.store.hub.games or nil
    return { waiting = type(st) == "table" and tonumber(st.your_turn) or 0, invites = type(st) == "table" and tonumber(st.invites) or 0 }
end

return Friends
