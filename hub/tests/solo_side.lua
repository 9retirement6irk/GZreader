-- The Kindle's side of the game board record the hub's Play tab changes, for test_play.py: GZreader's own
-- gzreader_hubsync.lua and gzreader_gameboard.lua, run with luajit.
--   luajit solo_side.lua <plugin dir> <tests lib dir> pack <file>   the file returns a game board (store.games): prints
--                                                                    what a check-in sends of it, as JSON
--   luajit solo_side.lua <plugin dir> <tests lib dir> take <file>   the file returns { doc = the hub's document, games =
--                                                                    the Kindle's board before }: prints what the board is after
local dir, lib, mode, file = arg[1], arg[2], arg[3], arg[4]
package.path = dir .. "/?.lua;" .. lib .. "/?.lua;" .. package.path
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
package.loaded["gzreader_log"] = setmetatable({}, { __index = function() return function() end end })
local dk = require("dkjson")
package.loaded["gzreader_json"] = { list = function(t) return setmetatable(t, { __jsontype = "array" }) end, encode = dk.encode, decode = dk.decode }
package.loaded["gzreader_update"] = { idlePlace = function() return true end }

local Sync = require("gzreader_hubsync")
local data = dofile(file)
if mode == "pack" then
    io.write(dk.encode({ v = 1, data = Sync.pack(data) }))
elseif mode == "take" then
    local plugin = { store = { games = data.games or {} }, save = function() end }
    local value = Sync.unpack(data.doc.data)
    assert(Sync.SECTIONS.games.apply(plugin, value), "not taken")
    local st = plugin.store.games
    local function say(k, v) print(k .. "=" .. tostring(v)) end
    say("total", st.stats.total)
    say("first", st.unlocked.first ~= nil)
    for i, h in ipairs(st.history) do say("history" .. i, tostring(h.k) .. "|" .. tostring(h.s) .. "|" .. tostring(h.src)) end
    for _i, kind in ipairs({ "wordguess", "groups", "hive", "square" }) do
        local m = st[kind]
        if type(m) == "table" then
            say(kind .. ".played", m.played)
            say(kind .. ".wins", m.wins)
            local k = m.game
            if type(k) == "table" then
                say(kind .. ".over", k.over == true)
                say(kind .. ".won", k.won == true)
                if kind == "wordguess" then say(kind .. ".guesses", table.concat(k.guesses, ",")) end
                if kind == "groups" then say(kind .. ".found", table.concat(k.found, ",")) end
                if kind == "hive" then say(kind .. ".found", table.concat(k.found, ",")); say(kind .. ".score", k.score) end
                if kind == "square" then say(kind .. ".words", table.concat(k.words, ",")) end
            end
        end
    end
    -- (what the Kindle's own rules say of the game it took)
    local ok, G = pcall(require, "gzreader_wordguess")
    if ok and type(st.wordguess) == "table" and type(st.wordguess.game) == "table" then
        local k = st.wordguess.game
        local g = k.guesses[#k.guesses]
        if g then say("wordguess.marks", G.marks(k.answer, g)) end
    end
    say("enabled", st.enabled)
end
