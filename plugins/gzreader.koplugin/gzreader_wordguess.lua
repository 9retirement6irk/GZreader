--[[--
Five Letters for the game board (gzreader_gameboard.lua): guess a hidden
five-letter word in six tries. Drawn by gzreader_wordguessscreen.lua.

After each guess every letter is marked: in the word and in its place
("g"), in the word but somewhere else ("y"), or not in the word ("."). A
letter that's in the word once is marked once: a second one in a guess is
"." (the ones in their place first, then from the left).

The hidden words are GZreader's own list of everyday words (WORDS, below).
A guess must be a word: one of those, or one in Word Tiles' word list when
that's on the device (gzreader_wordtiles.lua; it isn't downloaded for this
game). Without that list any five letters are taken.

Kept: store.games.wordguess = { played, wins, run (wins in a row), best_run,
game = { answer, guesses = { "CRANE", … }, over, won } }: strings and lists
(it's also sent as JSON to the person's other devices).
]]

local G = { TRIES = 6, LENGTH = 5 }

local function Board() return require("gzreader_gameboard") end
local function Pz() return require("gzreader_puzzles") end

G.WORDS = [[
ABOUT ABOVE ACTOR ADULT AFTER AGAIN AGREE AHEAD ALARM ALBUM ALIVE ALLOW ALONE ALONG AMONG ANGLE ANGRY APPLE APRON ARROW
ASIDE AWAKE AWARD BADGE BAKER BASIC BASIN BEACH BEARD BEGIN BELOW BENCH BERRY BIRTH BLACK BLADE BLANK BLAZE BLEND BLOCK
BLOOM BOARD BOAST BONUS BOOTH BRAIN BRAND BRAVE BREAD BREAK BRICK BRIDE BRIEF BRING BROAD BROOK BROOM BROWN BRUSH BUILD
BUNCH CABIN CABLE CANDY CARRY CATCH CAUSE CHAIN CHAIR CHALK CHARM CHART CHASE CHEAP CHECK CHEEK CHEER CHESS CHEST CHIEF
CHILD CHOIR CIVIC CLAIM CLASS CLEAN CLEAR CLERK CLIFF CLIMB CLOCK CLOSE CLOTH CLOUD COACH COAST COLOR COUCH COUNT COURT
COVER CRAFT CRANE CREAM CREEK CRISP CROSS CROWD CROWN CRUMB CURVE DAILY DAIRY DANCE DEPTH DIARY DOUBT DOUGH DOZEN DRAFT
DRAIN DRAMA DREAM DRESS DRINK DRIVE EAGER EAGLE EARLY EARTH EIGHT ELBOW EMPTY ENJOY ENTER EQUAL EVENT EVERY EXACT EXTRA
FAINT FAITH FANCY FEAST FENCE FERRY FIELD FIFTY FINAL FIRST FLAME FLASH FLOAT FLOOD FLOOR FLOUR FOCUS FORCE FORTY FRAME
FRESH FRONT FROST FRUIT FUNNY GIANT GLASS GLOBE GLOVE GRACE GRADE GRAIN GRAND GRAPE GRASS GREAT GREEN GREET GROUP GUARD
GUESS GUEST GUIDE HABIT HAPPY HEART HEAVY HEDGE HELLO HONEY HORSE HOTEL HOUSE HUMAN HUMOR IDEAL IMAGE INDEX INNER IVORY
JELLY JEWEL JOINT JUDGE JUICE KNIFE KNOCK LABEL LARGE LATER LAUGH LAYER LEARN LEAST LEAVE LEMON LEVEL LIGHT LIMIT LINEN
LOCAL LUCKY LUNCH MAGIC MAJOR MAPLE MARCH MATCH MAYBE MEDAL METAL MIGHT MINOR MODEL MONEY MONTH MORAL MOTOR MOUNT MOUSE
MOUTH MOVIE MUSIC NERVE NEVER NIGHT NOBLE NOISE NORTH NOVEL NURSE OCEAN OFFER OFTEN OLIVE ONION ORDER OTHER OUTER OWNER
PAINT PANEL PAPER PARTY PASTA PATCH PAUSE PEACE PEACH PEARL PEDAL PHONE PHOTO PIANO PIECE PILOT PLACE PLAIN PLANE PLANT
PLATE POINT POUND POWER PRESS PRICE PRIDE PRINT PRIZE PROOF PROUD QUEEN QUICK QUIET QUILT RADIO RAISE RANGE REACH READY
RIGHT RIVER ROAST ROBIN ROUND ROUTE ROYAL RULER SALAD SAUCE SCALE SCARF SCENE SCORE SENSE SERVE SEVEN SHADE SHAKE SHAPE
SHARE SHARP SHEEP SHEET SHELF SHELL SHINE SHIRT SHORE SHORT SIGHT SKILL SLEEP SLICE SLIDE SMALL SMART SMILE SMOKE SNACK
SOLID SOUND SOUTH SPACE SPARE SPEAK SPEED SPELL SPEND SPICE SPOON SPORT STAGE STAIR STAMP STAND START STATE STEAM STEEL
STICK STILL STONE STORE STORM STORY STOVE STRAW STUDY STYLE SUGAR SUNNY SWEET SWING TABLE TASTE TEACH THANK THEME THICK
THING THINK THIRD THREE THROW THUMB TIGER TIGHT TIRED TITLE TOAST TODAY TOOTH TOPIC TOTAL TOUCH TOWEL TOWER TRACK TRADE
TRAIL TRAIN TREAT TRICK TRUCK TRUST TRUTH TULIP TWICE UNCLE UNDER UNION UNTIL UPPER USUAL VALUE VIDEO VISIT VOICE WAGON
WASTE WATCH WATER WHEAT WHEEL WHERE WHITE WHOLE WOMAN WORLD WORRY WORTH WRITE WRONG YOUNG YOUTH ZEBRA
]]

local list, set
--- The guesses a game gives: its own (`k.tries`, from its level when it was dealt:
--- gzreader_gamelevel.lua) or the usual six.
function G.tries(k)
    local n = type(k) == "table" and tonumber(k.tries)
    if n and n >= 3 and n <= 10 and n % 1 == 0 then return n end
    return G.TRIES
end

--- The hidden words, as a list and as a set.
function G.words()
    if not list then
        list, set = {}, {}
        for w in G.WORDS:gmatch("%u+") do
            if #w == G.LENGTH and not set[w] then list[#list + 1] = w; set[w] = true end
        end
    end
    return list, set
end

--- A guess as it's played: capitals. Returns it, or nil and why ("short": not five letters A–Z; "word": not a word).
function G.clean(text)
    if type(text) ~= "string" then return nil, "short" end
    local w = text:upper():gsub("%s", "")
    if #w ~= G.LENGTH or w:find("[^A-Z]") then return nil, "short" end
    if select(2, G.words())[w] then return w end
    local ok, known = pcall(function()
        local WT = require("gzreader_wordtiles")
        -- (only when Word Tiles' list is here already: this game doesn't fetch it)
        local f = io.open(WT.wordsPath(), "rb")
        if not f then return nil end
        f:close()
        return WT.isWord(w:lower())
    end)
    if ok and known == false then return nil, "word" end
    return w
end

--- A guess marked against the answer: five of "g" (its place), "y" (elsewhere), "." (not in the word).
function G.marks(answer, guess)
    local out, left = {}, {}
    for i = 1, G.LENGTH do
        local a, g = answer:sub(i, i), guess:sub(i, i)
        if a == g then out[i] = "g" else out[i] = "."; left[a] = (left[a] or 0) + 1 end
    end
    for i = 1, G.LENGTH do
        local g = guess:sub(i, i)
        if out[i] == "." and (left[g] or 0) > 0 then out[i] = "y"; left[g] = left[g] - 1 end
    end
    return table.concat(out)
end

--- What's known of each letter from the guesses so far: { A = "g" | "y" | "." } (the best mark it's had).
function G.letters(k)
    local rank, out = { ["."] = 1, y = 2, g = 3 }, {}
    for _i, guess in ipairs(k.guesses) do
        local m = G.marks(k.answer, guess)
        for i = 1, G.LENGTH do
            local l, mark = guess:sub(i, i), m:sub(i, i)
            if not out[l] or rank[mark] > rank[out[l]] then out[l] = mark end
        end
    end
    return out
end

---------------------------------------------------------------- the game kept

local function valid(k)
    if type(k) ~= "table" or type(k.answer) ~= "string" or #k.answer ~= G.LENGTH or type(k.guesses) ~= "table" or #k.guesses > G.tries(k) then return false end
    for _i, g in ipairs(k.guesses) do if type(g) ~= "string" or #g ~= G.LENGTH then return false end end
    return true
end

--- The game being played (a new one when there's none): the kept table, its game.
function G.state(plugin)
    local games = Board().store(plugin)
    local m = games.wordguess
    if not (type(m) == "table" and valid(m.game)) then
        m = type(m) == "table" and m or {}
        m.played, m.wins = tonumber(m.played) or 0, tonumber(m.wins) or 0
        games.wordguess = m
        G.deal(plugin)
    end
    return games.wordguess, games.wordguess.game
end

--- A new game on a new word.
function G.deal(plugin, now)
    local games = Board().store(plugin)
    local m = type(games.wordguess) == "table" and games.wordguess or {}
    games.wordguess = m
    m.played = (tonumber(m.played) or 0) + 1
    local words = G.words()
    local R = Pz().rng("five letters:" .. tostring(now or os.time()) .. ":" .. m.played)
    m.game = { answer = words[R.pick(#words)], guesses = {} }
    -- (how hard: the guesses you get)
    local Level = require("gzreader_gamelevel")
    local level = Level.of(plugin, "wordguess")
    if level ~= Level.DEFAULT then m.game.level, m.game.tries = level, Level.spec("wordguess", level).tries end
    m.recorded = nil
    plugin:save()
    return m, m.game
end

function G.begun(k) return #k.guesses > 0 end

--- "CRANE, in 4" (the history's line for a game won).
function G.result(word, tries)
    local T = require("ffi/util").template
    return T(require("gettext")("%1, in %2"), word, tries)
end

--- Your guess. Returns { guess, marks, won, lost, unlocked }, or nil and why ("over", "short", "word").
function G.play(plugin, text, now)
    local m, k = G.state(plugin)
    if k.over then return nil, "over" end
    local guess, why = G.clean(text)
    if not guess then return nil, why end
    k.guesses[#k.guesses + 1] = guess
    local out = { guess = guess, marks = G.marks(k.answer, guess) }
    if guess == k.answer then k.over, k.won, out.won = true, true, true
    elseif #k.guesses >= G.tries(k) then k.over, k.won, out.lost = true, false, true end
    if k.over and not m.recorded then
        m.recorded = true
        if k.won then
            m.wins = (tonumber(m.wins) or 0) + 1
            m.run = (tonumber(m.run) or 0) + 1
            if m.run > (tonumber(m.best_run) or 0) then m.best_run = m.run end
            local stats = Board().store(plugin).stats
            if #k.guesses <= 3 then stats.wordguess_quick = (stats.wordguess_quick or 0) + 1 end
            out.unlocked = Board().record(plugin, { kind = "wordguess", set = { title = G.result(k.answer, #k.guesses) } }, now)
        else
            m.run = 0
        end
        plugin:save()
    elseif plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return out
end

return G
