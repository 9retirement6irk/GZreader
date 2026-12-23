--[[--
The table games the device hub referees (the hub's gzhub/tables.py): Five
Dice, Four in a Row, Category Rush, Dots and Boxes, Checkers, Property Lane,
and the games after them.

The games with people before these keep their rules here on the Kindle:
every device plays each move again from the game's list of events. These
don't. The hub has the rules and the table itself (the dice, the deck,
every hand); this Kindle asks for the table as its player sees it
(GET /api/v1/games/<id>/table: what to draw, and what the player may do
now) and says what the player did (POST the same, { act, rev, pick }).
The hub rolls and deals, so no Kindle decides the luck or sees another's
cards. One screen draws them all: gzreader_tablescreen.lua.

A game here is a line in Tables.GAMES: its name, how many play, and what
an open game is started for. Its rules, its words and its board come from
the hub, so a new game needs a new hub and a line here; a change to a
game's rules needs only the hub.

For gzreader_hubgames.lua and the game board each game has a room module
of the usual shape (KIND, setup, new, keep, kept, open, start, choose),
made here for its kind: Tables.room(kind), also `require`d by name as
"gzreader_table_<kind>".

Kept: store.games.<kind>_room = { id } (the game you're in, for coming
back to it).
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Tables = {
    VIEW = 10, -- how the hub lays a table out for drawing (a hub that sends a newer one: this GZreader says to update)
    --- the games, in the board's order
    ORDER = { "fivedice", "fourinarow", "categoryrush", "dotsandboxes", "checkers", "propertylane", "crazyeights", "gofish", "rummy", "sharedhive", "wordrace", "wordcoop", "sharedcross", "crossrace", "mahjongturns", "lastcard", "propertysets", "tripoly" },
    GAMES = {
        fivedice = { min = 2, max = 6, seats = { 2, 3, 4 } },
        fourinarow = { min = 2, max = 2, seats = { 2 } },
        categoryrush = { min = 2, max = 8, seats = { 2, 3, 4, 5, 6 } },
        dotsandboxes = { min = 2, max = 4, seats = { 2, 3, 4 } },
        checkers = { min = 2, max = 2, seats = { 2 } },
        propertysets = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        lastcard = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        mahjongturns = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        crossrace = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        sharedcross = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        wordcoop = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        wordrace = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        sharedhive = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        tripoly = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        rummy = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        gofish = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        crazyeights = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
        propertylane = { min = 2, max = 6, seats = { 2, 3, 4, 5, 6 } },
    },
}

local Log = require("gzreader_log")

local function HG() return require("gzreader_hubgames") end
local function Board() return require("gzreader_gameboard") end
local function kind_of(room) return "(" .. tostring(room.kind) .. ")" end

function Tables.is(kind) return Tables.GAMES[kind] ~= nil end

--- A game's name.
function Tables.title(kind)
    if kind == "fivedice" then return _("Five Dice") end
    if kind == "fourinarow" then return _("Four in a Row") end
    if kind == "categoryrush" then return _("Category Rush") end
    if kind == "dotsandboxes" then return _("Dots and Boxes") end
    if kind == "checkers" then return _("Checkers") end
    if kind == "crazyeights" then return _("Crazy Eights") end
    if kind == "gofish" then return _("Go Fish") end
    if kind == "rummy" then return _("Rummy") end
    if kind == "tripoly" then return _("Tripoly") end
    if kind == "sharedhive" then return _("Hive Together") end
    if kind == "wordcoop" then return _("Co-op Word Search") end
    if kind == "wordrace" then return _("Word Search Race") end
    if kind == "crossrace" then return _("Crossword Race") end
    if kind == "sharedcross" then return _("Co-op Crossword") end
    if kind == "mahjongturns" then return _("Mahjong Turns") end
    if kind == "lastcard" then return _("Last Card") end
    if kind == "propertysets" then return _("Property Sets") end
    if kind == "propertylane" then return _("Property Lane") end
    return nil
end

--- A line on what a game is (the menu's sheet, Play again).
function Tables.note(kind)
    if kind == "fivedice" then return _("Roll for the best boxes") end
    if kind == "fourinarow" then return _("Four in a line wins") end
    if kind == "categoryrush" then return _("A letter, a list and a clock") end
    if kind == "dotsandboxes" then return _("Take the most boxes") end
    if kind == "checkers" then return _("Jump to take, reach the far row for a king") end
    if kind == "crazyeights" then return _("Match suit or rank. Eights are wild.") end
    if kind == "gofish" then return _("Ask for cards and collect sets of four") end
    if kind == "rummy" then return _("Make sets and runs") end
    if kind == "tripoly" then return _("Bid, play poker and empty your hand") end
    if kind == "sharedhive" then return _("One hive, one shared word list") end
    if kind == "wordcoop" then return _("Find words together") end
    if kind == "wordrace" then return _("Find the most words") end
    if kind == "crossrace" then return _("One point per answer") end
    if kind == "sharedcross" then return _("Solve one crossword together") end
    if kind == "mahjongturns" then return _("Take one pair, then pass the turn") end
    if kind == "lastcard" then return _("Match the suit or number") end
    if kind == "propertysets" then return _("Build districts, bid and collect rent") end
    if kind == "propertylane" then return _("Buy places, charge rent, build houses") end
    return nil
end

--- What its menu says of a game on a Kindle that can't reach a hub.
function Tables.needsHub(kind)
    return T(_("%1 is played with people on your device hub. Join your hub in Settings, and turn Wi-Fi on."), Tables.title(kind) or "")
end

local rooms = {}

--- The room module of table game `kind` (nil for a kind that isn't one).
function Tables.room(kind)
    if rooms[kind] then return rooms[kind] end
    local spec = Tables.GAMES[kind]
    if not spec then return nil end
    -- (a game for one number of players only doesn't ask how many: "Start a game")
    local Room = { KIND = kind, RULES = 1, SEATS = spec.max, TURNS = false, SEAT_CHOICES = #spec.seats > 1 and spec.seats or nil, TABLE = true }

    --- (the rules and their number are the hub's: it's asked for the seats only)
    function Room.setup(seats)
        seats = tonumber(seats) or spec.seats[1]
        return { seats = math.max(2, math.min(spec.max, seats)) }
    end

    --- A room from the hub's game, for person `me`. Returns room, or nil and why.
    --- No rules are compared: they're the hub's, whatever their number, and this Kindle draws what the hub sends.
    --- A hub from before these games made the game without a table (it says nothing of `tables`): "hub_no_tables".
    function Room.new(game, me)
        local setup = type(game.setup) == "table" and game.setup or {}
        if game.tables ~= true or not tonumber(setup.table) then return nil, "hub_no_tables" end
        local room = { id = tonumber(game.id), kind = kind, me = me, by = tonumber(game.by), players = {}, seq = tonumber(game.seq) or 0,
            state = game.state, result = type(game.result) == "table" and game.result or nil }
        for _i, p in ipairs(type(game.players) == "table" and game.players or {}) do room.players[#room.players + 1] = tonumber(p) end
        return room
    end

    function Room.reset() end -- (nothing is played again here: the hub has the table)

    --- Keep the game, for coming back to it (not once it's over).
    function Room.keep(plugin, room)
        local games = HG().roomStore(plugin) -- (a guest's: this device's own)
        local over = room and (room.state == "over" or (type(room.view) == "table" and room.view.state == "over"))
        games[kind .. "_room"] = room and not over and { id = room.id } or nil
        if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    end

    function Room.kept(plugin) return HG().roomStore(plugin)[kind .. "_room"] end

    function Room.open(plugin, id, join, on_open) return HG().open(plugin, Room, id, join, on_open) end
    function Room.start(plugin, on_open, seats) return HG().start(plugin, Room, on_open, seats) end
    function Room.choices(list, me) return HG().choices(list, me, kind) end
    function Room.choose(plugin, on_open)
        return HG().choose(plugin, Room, T(_("%1 with people on your hub"), Tables.title(kind)), on_open)
    end

    rooms[kind] = Room
    return Room
end

--- Why the hub wouldn't do something at a table, said.
function Tables.whyText(why, said)
    if why == "stale" then return _("The table moved on. Have another look.") end
    if why == "not_your_turn" then return _("It isn't your turn.") end
    if why == "over" then return _("The game is over.") end
    if why == "not_started" then return _("The game hasn't started yet.") end
    if why == "too_few" then return _("It needs more players to start.") end
    if why == "not_maker" then return _("Whoever made the game starts it.") end
    if why == "out" then return _("You gave up this game.") end
    if why == "bad_move" then return _("That can't be done now.") end
    -- (the hub's own words for anything newer than this GZreader knows)
    if type(said) == "string" and said ~= "" then return said end
    return _("That didn't work.")
end

--- The table as its player sees it, from the hub: done(view) (nil: the hub couldn't be reached, or has no table).
function Tables.fetch(plugin, room, done)
    if room.practice then
        room.view = require("gzreader_practice").update(room.practice)
        return done(room.view, 200)
    end
    HG().request(plugin, "GET", "/api/v1/games/" .. room.id .. "/table", nil, function(code, data)
        local view = code == 200 and type(data) == "table" and type(data.table) == "table" and data.table or nil
        if view then
            -- (logged when the table changes its state, not at every roll: lobby, playing, over)
            if room.logged_state ~= view.state then
                room.logged_state = view.state
                Log.info("tables: game", room.id, kind_of(room), "is", tostring(view.state), "at", tostring(view.rev), "layout", tostring(view.v))
            end
            -- (when it came, by this Kindle's clock: a round's time left is counted from then)
            room.view, room.view_at = view, os.time()
        else
            Log.info("tables: game", room.id, kind_of(room), "table not fetched:", tostring(code), type(data) == "table" and tostring(data.error) or "")
        end
        done(view, code)
    end)
end

--- What the player did, to the hub: done(note) ("" when it went; the table it answers with is room.view).
function Tables.act(plugin, room, act, pick, done)
    if room.practice then
        room.view = require("gzreader_practice").update(room.practice, act, pick)
        return done("")
    end
    if room.sending then return done(nil) end
    local body = { act = act, rev = room.view and tonumber(room.view.rev) or nil, pick = pick }
    room.sending = true
    HG().request(plugin, "POST", "/api/v1/games/" .. room.id .. "/table", body, function(code, data)
        room.sending = false
        if code == 200 and type(data) == "table" and type(data.table) == "table" then
            room.view, room.view_at = data.table, os.time()
            -- (what was pressed, by its name: an answer written is "answer:<its row>", and never what it says)
            Log.info("tables: game", room.id, "did", tostring(act), "now at", tostring(room.view.rev))
            return done("")
        end
        -- (what was pressed and why not, by its name: nothing of the table itself)
        Log.info("tables: game", room.id, "couldn't", tostring(act), "at", tostring(body.rev), ":", tostring(code), type(data) == "table" and tostring(data.error) or "")
        if type(code) ~= "number" then return done(_("Couldn't reach your hub. Try again."), true) end
        done(Tables.whyText(type(data) == "table" and data.error or nil, type(data) == "table" and data.why or nil), true)
    end)
end

--- The game ended and this Kindle's person won: in the board's history, once a game. Returns the trophies it won.
function Tables.record(plugin, room)
    if HG().guest(plugin) then return {} end -- (a guest's win isn't the person's)
    local games = Board().store(plugin)
    local key = room.kind .. "_won_room"
    if games[key] == room.id then return {} end
    games[key] = room.id
    games.stats[room.kind .. "_hub_wins"] = (games.stats[room.kind .. "_hub_wins"] or 0) + 1
    -- (who it was against, by the names on the table)
    local others = {}
    for _i, s in ipairs(type(room.view) == "table" and type(room.view.seats) == "table" and room.view.seats or {}) do
        if type(s) == "table" and not s.me then others[#others + 1] = tostring(s.name or "?") end
    end
    local names = #others <= 1 and (others[1] or "") or T(_("%1 and %2"), table.concat(others, ", ", 1, #others - 1), others[#others])
    return Board().record(plugin, { kind = room.kind, set = { title = T(_("against %1"), names) } })
end

-- (each game's room by name, for the places that `require` a game's room module)
for kind in pairs(Tables.GAMES) do
    package.preload["gzreader_table_" .. kind] = function() return Tables.room(kind) end
end

return Tables
