--[[
How hard a game is: Easy, Normal or Hard, chosen per game in its menu on the
game board (gzreader_gameboardscreen.lua) and kept in store.games.levels.

Normal is each game as it always was. A game takes its level when it's
dealt (a set of puzzles: Board.start writes it in the set; Hangman, Five
Letters and Groups of Four: in the game), so a game that's going isn't
changed by choosing another level: the next one is.

Level.SPEC says what a level means for each game; the games read it through
Level.spec(kind, level). The daily paper's puzzles, games played with
others on the hub and challenges (the same puzzle for each player, whatever
their GZreader) are always Normal.
]]

local _ = require("gettext")

local Level = {
    LEVELS = { "easy", "normal", "hard" },
    DEFAULT = "normal",
}

--- What each level changes, per game. A game with no table here has no levels.
Level.SPEC = {
    -- word search: letters a side, words hidden, and which ways they run
    -- (2: across and down; 6: and diagonally, and across and down backwards; 8: every way)
    words = {
        easy = { size = 8, count = 6, dirs = 2 },
        normal = { size = 10, count = 8, dirs = 6 },
        hard = { size = 12, count = 12, dirs = 8 },
    },
    -- crossword: the square it's laid out in, words wanted, each word's first letter printed
    cross = {
        easy = { size = 11, count = 6, first = true },
        normal = { size = 11, count = 9 },
        hard = { size = 13, count = 13 },
    },
    -- scramble: the words' lengths, their first letter left in its place
    scramble = {
        easy = { min = 4, max = 6, first = true },
        normal = { min = 4, max = 9 },
        hard = { min = 6, max = 9, long = true },
    },
    -- maze: its squares' size, times this (bigger squares: fewer of them)
    maze = { easy = { cell = 1.5 }, normal = { cell = 1 }, hard = { cell = 0.72 } },
    -- sudoku: numbers printed (about; never fewer than it takes for one answer)
    sudoku = { easy = { given = 44 }, normal = { given = 34 }, hard = { given = 26 } },
    meowdoku = { easy = { size = 6, auto = true }, normal = { size = 10, auto = true }, hard = { size = 10, auto = false } },
    -- hangman: wrong letters before it's over
    hangman = { easy = { misses = 8 }, normal = { misses = 6 }, hard = { misses = 4 } },
    -- five letters: guesses
    wordguess = { easy = { tries = 8 }, normal = { tries = 6 }, hard = { tries = 4 } },
    -- groups of four: mistakes before it's over
    groups = { easy = { mistakes = 6 }, normal = { mistakes = 4 }, hard = { mistakes = 2 } },
}

--- Does this game have levels?
function Level.has(kind) return Level.SPEC[kind] ~= nil end

--- A level's name as it's kept, or nil when it isn't one.
function Level.valid(level)
    for _i, l in ipairs(Level.LEVELS) do if l == level then return l end end
end

--- What a level means for a game: its table of Level.SPEC (Normal's for a level that isn't one).
function Level.spec(kind, level)
    local s = Level.SPEC[kind]
    if not s then return {} end
    return s[Level.valid(level) or Level.DEFAULT]
end

local function kept(plugin)
    local games = require("gzreader_gameboard").store(plugin)
    games.levels = type(games.levels) == "table" and games.levels or {}
    return games.levels
end

--- The level chosen for a game's next new game.
function Level.of(plugin, kind)
    if not Level.has(kind) then return Level.DEFAULT end
    local ok, levels = pcall(kept, plugin)
    return ok and Level.valid(levels[kind]) or Level.DEFAULT
end

--- Choose a game's level. A set of puzzles chosen and not begun takes it at once
--- (its puzzle is made again); a game that's going keeps the level it was dealt with.
function Level.set(plugin, kind, level)
    level = Level.valid(level)
    if not level or not Level.has(kind) then return false end
    local levels = kept(plugin)
    levels[kind] = level ~= Level.DEFAULT and level or nil
    local Board = require("gzreader_gameboard")
    local set = Board.playing and Board.playing(plugin, kind)
    if set and not set.challenge and not (type(set.began) == "table" and set.began[kind]) and Level.fresh(set, kind) then
        set.level = level ~= Level.DEFAULT and level or nil
        set.words, set.cross, set.scramble, set.sudoku, set.meowdoku, set.maze = nil, nil, nil, nil, nil, nil
    end
    -- (Hangman, Five Letters, Groups of Four: a game dealt and not begun takes it too)
    local games = Board.store(plugin)
    local plain = level ~= Level.DEFAULT
    local spec = Level.spec(kind, level)
    local k = type(games[kind]) == "table" and games[kind].game
    if type(k) == "table" and not k.over then
        if kind == "hangman" and type(k.g) == "table" and #tostring(k.g.tried or "") == 0 then
            k.level, k.g.max = plain and level or nil, plain and spec.misses or nil
        elseif kind == "wordguess" and type(k.guesses) == "table" and #k.guesses == 0 then
            k.level, k.tries = plain and level or nil, plain and spec.tries or nil
        elseif kind == "groups" and type(k.found) == "table" and #k.found == 0 and (tonumber(k.mistakes) or 0) == 0 then
            k.level, k.max = plain and level or nil, plain and spec.mistakes or nil
        end
    end
    plugin:save()
    return true
end

--- Is a set's puzzle untouched (pure): nothing found, written or moved in it?
function Level.fresh(set, kind)
    if type(set) ~= "table" then return false end
    if type(set.began) == "table" and set.began[kind] then return false end
    if type(set.done) == "table" and set.done[kind] then return false end
    return true
end

function Level.name(level)
    level = Level.valid(level) or Level.DEFAULT
    if level == "easy" then return _("Easy") end
    if level == "hard" then return _("Hard") end
    return _("Normal")
end

--- One line on what a level is like in a game (the chooser's).
function Level.note(kind, level)
    local T = require("ffi/util").template
    local s = Level.spec(kind, level)
    level = Level.valid(level) or Level.DEFAULT
    if kind == "words" then
        local ways = s.dirs <= 2 and _("across and down") or s.dirs >= 8 and _("every way, backwards too") or _("diagonals too, some backwards")
        return T(_("%1 words in %2 × %2 letters, %3"), s.count, s.size, ways)
    elseif kind == "cross" then
        return s.first and T(_("About %1 words, each one's first letter given"), s.count) or T(_("About %1 words"), s.count)
    elseif kind == "scramble" then
        if s.first then return T(_("Words of %1 to %2 letters, the first letter in its place"), s.min, s.max) end
        return s.long and T(_("The longest words, %1 to %2 letters"), s.min, s.max) or T(_("Words of %1 to %2 letters"), s.min, s.max)
    elseif kind == "maze" then
        return level == "easy" and _("A small maze") or level == "hard" and _("A big maze") or _("A middling maze")
    elseif kind == "meowdoku" then
        return s.auto and T(_("%1 × %1 with automatic crosses"), s.size) or _("10 × 10, mark your own crosses")
    elseif kind == "sudoku" then
        return T(_("About %1 numbers printed"), s.given)
    elseif kind == "hangman" then
        return T(_("%1 wrong letters and it's over"), s.misses)
    elseif kind == "wordguess" then
        return T(_("%1 guesses"), s.tries)
    elseif kind == "groups" then
        return T(_("%1 mistakes and it's over"), s.mistakes)
    end
    return ""
end

--- The level a set of puzzles was dealt with (Normal: the paper's own, an older set).
function Level.ofSet(set)
    return type(set) == "table" and Level.valid(set.level) or Level.DEFAULT
end

return Level
