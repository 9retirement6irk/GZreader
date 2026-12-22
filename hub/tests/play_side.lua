-- The Kindle's side of a game played on the hub's Play page, for test_play.py: GZreader's own
-- gzreader_<game>room.lua (and its rules), run with luajit, plays the game's events again.
--   luajit play_side.lua <plugin dir> <file>   (the file: a Lua table, `return { kind, me, game, events }`)
-- prints what that Kindle would show, one "name=value" a line.
local dir, file = arg[1], arg[2]
package.path = dir .. "/?.lua;" .. package.path
-- (KOReader's parts the room code asks for, as plain stand-ins)
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
local data_names -- (people's names as the hub has them, when the test gives them: for a line compared word for word)
package.loaded["gzreader_hubgames"] = { name = function(id) return (data_names and data_names[tostring(id)]) or ("P" .. tostring(id)) end, namesOf = function() return "" end }
package.loaded["gzreader_json"] = { list = function(t) return t end }
-- (Mosaic says a tile's kind by the screen's name for it: the screen itself needs KOReader's drawing)
package.loaded["gzreader_mosaicscreen"] = { kindName = function(k) return ({ "green", "purple", "rose", "brown", "gold" })[k] or "?" end }
package.loaded["gzreader_log"] = setmetatable({}, { __index = function() return function() end end })

local data = dofile(file)
data_names = data.names
if data.words_path then require("gzreader_wordtiles").words_path = data.words_path end
local Room = require("gzreader_" .. data.kind .. "room")
-- (a room as its Kindle had it while the game went on: one opened only once it's over shows no moves)
local state = data.game.state
data.game.state = "playing"
data.game.keeps = true
data.game.matches = true
local room, why = Room.new(data.game, data.me, data.kind == "bingo" and "" or nil)
data.game.state = state
if not room then print("refused=" .. tostring(why)); os.exit(0) end
local lines = Room.apply(room, { events = data.events, seq = data.game.seq, players = data.game.players, state = data.game.state,
    turn = data.game.turn, kept = data.game.kept, keepers = data.game.keepers, hands = data.game.hands, result = data.game.result })
local v = Room.view and Room.view(room)
if data.kind == "mancala" then
    print("pits=" .. table.concat(v.pits, ","))
    print("turn=" .. tostring(v.turn))
    print("over=" .. tostring(v.over))
    print("winner=" .. tostring(v.winner))
    print("my_turn=" .. tostring(Room.myTurn(room)))
end
if data.kind == "hangman" then
    print("show=" .. (room.g and room.g.show or ""))
    print("tried=" .. (room.g and room.g.tried or ""))
    print("misses=" .. tostring(room.g and room.g.misses or 0))
    print("over=" .. tostring(Room.over(room)))
    print("winner=" .. tostring(room.winner))
    print("word=" .. tostring(Room.word(room)))
    print("my_turn=" .. tostring(Room.myTurn(room)))
    -- (who's in it, in the order they guess: someone who left isn't; and who guesses now)
    print("players=" .. table.concat(room.players, ","))
    print("next=" .. tostring(Room.next(room)))
end
if data.kind == "battleship" then
    print("out=" .. v.out.s)
    print("back=" .. v.back.s)
    print("over=" .. tostring(v.over))
    print("winner=" .. tostring(v.winner))
    print("my_turn=" .. tostring(v.my_turn))
end
if data.kind == "wordguess" then
    -- (Five Letters with two: your guesses with the hub's marks, the other's, who's finished, who won, who it waits on)
    local function rows(who)
        local out = {}
        for _i, row in ipairs(room.rows[who] or {}) do out[#out + 1] = row.word .. ":" .. row.marks end
        return table.concat(out, ",")
    end
    local other = Room.other(room)
    print("rows=" .. rows(data.me))
    print("their_rows=" .. (other and rows(other) or ""))
    print("done=" .. tostring(room.done[data.me]))
    print("typing=" .. tostring(v.typing))
    print("winner=" .. tostring(Room.winner(room)))
    print("over=" .. tostring(Room.over(room)))
    print("my_word=" .. tostring(Room.wordOf(room, data.me)))
    print("their_word=" .. tostring(other and Room.wordOf(room, other)))
    print("wait=" .. table.concat(Room.waitingOn(room), ","))
    print("may_resign=" .. tostring(Room.mayResign(room)))
    print("status=" .. Room.labels(room).status)
end
if data.kind == "bingo" then
    print("card=" .. table.concat(room.card, ","))
    print("calls=" .. #room.calls)
    print("winner=" .. tostring(room.winner))
    print("won_at=" .. tostring(room.won_at))
    local ready = {}
    for p in pairs(room.ready or {}) do ready[#ready + 1] = p end
    table.sort(ready)
    print("ready=" .. table.concat(ready, ","))
    -- (who's in the room, and whose it is: it passes on when whoever made it leaves)
    local inside = {}
    for _i, p in ipairs(room.players) do inside[#inside + 1] = p end
    table.sort(inside)
    print("players=" .. table.concat(inside, ","))
    print("by=" .. tostring(room.by))
    print("may_start=" .. tostring(Room.mayStart(room)))
    print("may_pace=" .. tostring(Room.mayPace(room)))
end
if data.kind == "wordtiles" then
    print("board=" .. room.board)
    print("rack=" .. room.rack)
    local sc = {}
    for _i, p in ipairs(room.players) do sc[#sc + 1] = tostring(room.scores[p] or 0) end
    print("scores=" .. table.concat(sc, ","))
    local fin = {}
    for _i, p in ipairs(room.players) do fin[#fin + 1] = tostring(room.final and room.final[p]) end
    print("final=" .. table.concat(fin, ","))
    print("winner=" .. tostring(room.winner))
    print("my_turn=" .. tostring(Room.myTurn(room)))
end
if data.kind == "mosaic" then
    print("scores=" .. v.players[1].score .. "," .. v.players[2].score)
    print("walls=" .. v.players[1].wall .. "," .. v.players[2].wall)
    print("round=" .. tostring(v.round))
    print("over=" .. tostring(v.over == true))
    print("winner=" .. tostring(v.winner))
    print("my_turn=" .. tostring(Room.myTurn(room)))
end
print("broken=" .. tostring(room.broken == true))
for _i, l in ipairs(lines) do print("line=" .. (type(l) == "table" and l.text or l)) end
