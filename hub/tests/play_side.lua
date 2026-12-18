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
package.loaded["gzreader_hubgames"] = { name = function(id) return "P" .. tostring(id) end, namesOf = function() return "" end }
package.loaded["gzreader_log"] = setmetatable({}, { __index = function() return function() end end })

local data = dofile(file)
local Room = require("gzreader_" .. data.kind .. "room")
local room, why = Room.new(data.game, data.me)
if not room then print("refused=" .. tostring(why)); os.exit(0) end
local lines = Room.apply(room, { events = data.events, seq = data.game.seq, players = data.game.players, state = data.game.state })
local v = Room.view(room)
if data.kind == "mancala" then
    print("pits=" .. table.concat(v.pits, ","))
    print("turn=" .. tostring(v.turn))
    print("over=" .. tostring(v.over))
    print("winner=" .. tostring(v.winner))
    print("my_turn=" .. tostring(Room.myTurn(room)))
end
print("broken=" .. tostring(room.broken == true))
for _i, l in ipairs(lines) do print("line=" .. l) end
