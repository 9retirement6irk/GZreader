--[[--
The game board: a box of puzzles on Home's shelf, beside the daily paper
(off unless chosen: Settings → Home and tabs → Game board, or the
setup guide). Its screen is gzreader_gameboardscreen.lua; the puzzles
themselves are gzreader_puzzles.lua's, on gzreader_puzzlescreen.lua's page.

On it:
- the games: a crossword, a word search, a word scramble, a maze, bingo
  (gzreader_bingo.lua), mosaic (gzreader_mosaic.lua) and mancala
  (gzreader_mancala.lua), word tiles (gzreader_wordtiles.lua), mahjong
  (gzreader_mahjong.lua), hangman (gzreader_hangman.lua) and battleship
  (gzreader_battleship.lua);
- each word game is played on a theme asked for when you start it: today's
  paper, the book you're reading, several of your books, the season, a
  category (gzreader_gamewords.lua), the dictionary, or a theme the AI
  finds in your books. Each game keeps its own (Board.playing): the
  crossword can be on Animals while the word search is on today's paper;
- achievements, and the history of the puzzles finished.

Words from a book are read when you close it (Board.harvest): from the
pages you've read (the last HARVEST_PAGES of them), never further, so a
puzzle gives nothing away. Names that come up again and again (characters,
places) first, then the book's longer words; a clue is a sentence of the
book the word is in, left out. Kept for the last BOOKS_MAX books.

Kept in store.games = { enabled, play = { [kind] = a game's set
(gzreader_puzzles.lua's set table) }, books = { { key, title, authors, page, at, words = { { word,
clue } } } }, history = { { t, k (kind), s (set's title; nil: the paper), src,
d (seconds from first move), h (help taken) } }, stats = { total, counts,
days, paper, books, seasons, categories, ai, unaided, quick }, unlocked =
{ [id] = time } }.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Board = {
    HISTORY_MAX = 200,   -- puzzles kept in the history
    BOOKS_MAX = 6,       -- books whose words are kept
    BOOK_WORDS = 30,     -- words kept from a book
    HARVEST_PAGES = 120, -- pages read back from where you are
    HARVEST_EVERY = 15,  -- pages read before a book's words are read again
    TEXT_MAX = 300000,   -- bytes of a book's text looked at, at most
    QUICK = 180,         -- seconds: a quick finish
}

local function Pz() return require("gzreader_puzzles") end
local function Words() return require("gzreader_gamewords") end

-- (a change is kept soon, not at once)
local function keep(plugin)
    if type(plugin.saveSoon) == "function" then plugin:saveSoon() elseif type(plugin.save) == "function" then plugin:save() end
end

function Board.store(plugin)
    plugin.store.games = type(plugin.store.games) == "table" and plugin.store.games or {}
    local st = plugin.store.games
    st.books = type(st.books) == "table" and st.books or {}
    st.history = type(st.history) == "table" and st.history or {}
    st.stats = type(st.stats) == "table" and st.stats or {}
    st.unlocked = type(st.unlocked) == "table" and st.unlocked or {}
    return st
end

function Board.enabled(plugin)
    return type(plugin.store) == "table" and type(plugin.store.games) == "table" and plugin.store.games.enabled == true
end

function Board.setEnabled(plugin, on)
    local st = Board.store(plugin)
    st.enabled = on and true or nil
    plugin:save()
    require("gzreader_log").info("game board:", on and "on" or "off")
end

---------------------------------------------------------------- words from a book

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Longer words in every book (the puzzles' STOP has the shorter ones): not a book's own.
local COMMON = {}
for w in ([[
across almost another anyone anything around asked because before behind better beside between called cannot
change could didn't either enough every everyone everything father finally around himself herself inside itself
little looked looking minute moment mother myself nobody nothing others outside people perhaps rather really
reached replied second seemed should simply someone something somewhere started suddenly themselves though
thought through toward towards turned twenty usually waited walked wanted whatever whether without wondered
yourself already always answer answered believe course decided different during finished getting having knew
matter morning nearly number opened passed person places pulled really return right saying smiled sometimes
standing stopped straight talking things trying understand voice watched within working
]]):gmatch("%a+") do COMMON[w:upper()] = true end

--- The words of a book's text worth a puzzle: { { word, clue } }, `max` at
--- most. Names first (capitalised, three times or more, once at least in
--- the middle of a sentence, never in lower case), the ones seen most
--- first; then longer words (6 letters and up, not ending -ed, -ing or -ly,
--- not in every book) seen 3 times or more. Plain A–Z, 4 to 9 letters, no
--- everyday or grim words, one of a plural and its single. A word's clue
--- is the first sentence it's in that says enough without it (or none).
function Board.bookWords(text, max)
    max = max or Board.BOOK_WORDS
    if type(text) ~= "string" then return {} end
    local P = Pz()
    local STOP, GRIM = P.STOP, P.GRIM
    local caps, mid, lows, clue, order = {}, {}, {}, {}, {}
    for sentence in (text .. " "):gmatch("[^%.%?!\n]+[%.%?!\n]?") do
        local first = true
        for token in sentence:gmatch("[%a'\128-\255]+") do
            if #token >= 4 and #token <= 9 and not token:find("[^%a]") then
                local up = token:upper()
                if not STOP[up] and not GRIM[up] and not COMMON[up] then
                    local counted = false
                    if token:match("^%u%l+$") then
                        caps[up] = (caps[up] or 0) + 1
                        if not first then mid[up] = true end
                        counted = true
                    elseif token:match("^%l+$") then
                        lows[up] = (lows[up] or 0) + 1; counted = true
                    end
                    if counted then
                        if caps[up] == 1 and not lows[up] or lows[up] == 1 and not caps[up] then order[#order + 1] = up end
                        if clue[up] == nil and #sentence <= 400 then
                            clue[up] = P.clueFrom(up, trim(sentence)) or nil
                        end
                    end
                end
            end
            first = false
        end
    end
    local names, words = {}, {}
    for _i, w in ipairs(order) do
        local c, l = caps[w] or 0, lows[w] or 0
        if c >= 3 and l == 0 and mid[w] then names[#names + 1] = { word = w, n = c }
        elseif l >= 3 and #w >= 6 and not w:find("ED$") and not w:find("ING$") and not w:find("LY$") then
            words[#words + 1] = { word = w, n = l }
        end
    end
    local function most(a, b) if a.n ~= b.n then return a.n > b.n end return a.word < b.word end
    table.sort(names, most)
    table.sort(words, most)
    local out, has = {}, {}
    local function take(list, limit)
        for _i, e in ipairs(list) do
            if #out >= limit then return end
            local w = e.word
            local single = w:match("^(.+)S$")
            if not has[w] and not has[w .. "S"] and not (single and has[single]) then
                has[w] = true
                out[#out + 1] = { word = w, clue = clue[w] }
            end
        end
    end
    take(names, math.ceil(max * 0.6))
    take(words, max)
    take(names, max)
    return out
end

--- Read the words of the book open in `ui` (as it closes): from the pages
--- read, at most HARVEST_PAGES back; again only after HARVEST_EVERY more
--- pages. EPUBs and the like (not PDFs). Returns how many words it kept.
function Board.harvest(plugin, ui, now)
    if not Board.enabled(plugin) then return 0 end
    local ok, n = pcall(function()
        if not (ui and ui.rolling and ui.document) then return 0 end
        local doc = ui.document
        local key = doc.file
        if type(key) ~= "string" then return 0 end
        local st = Board.store(plugin)
        local page, total = doc:getCurrentPage(), doc:getPageCount()
        local at
        for i, b in ipairs(st.books) do if b.key == key then at = i end end
        local was = at and st.books[at]
        if was and tonumber(was.page) and math.abs(page - was.page) < Board.HARVEST_EVERY then return 0 end
        local t0 = os.clock()
        local from = math.max(1, page - Board.HARVEST_PAGES)
        local xp0 = doc:getPageXPointer(from)
        local xp1 = page < total and doc:getPageXPointer(page + 1) or doc:getPageXPointer(total)
        local text = doc:getTextFromXPointers(xp0, xp1)
        if type(text) ~= "string" then return 0 end
        if #text > Board.TEXT_MAX then text = text:sub(-Board.TEXT_MAX) end
        local words = Board.bookWords(text)
        -- (the words found before stay, after the new ones)
        local has = {}
        for _i, e in ipairs(words) do has[e.word] = true end
        for _i, e in ipairs(was and was.words or {}) do
            if #words >= Board.BOOK_WORDS then break end
            if type(e) == "table" and type(e.word) == "string" and not has[e.word] then has[e.word] = true; words[#words + 1] = e end
        end
        if #words < 4 then return 0 end
        local props = ui.doc_props or {}
        local entry = { key = key, title = props.display_title or props.title or key:match("([^/]+)$"),
            authors = type(props.authors) == "string" and props.authors:gsub("\n", ", ") or nil,
            page = page, at = now or os.time(), words = words }
        if at then table.remove(st.books, at) end
        table.insert(st.books, 1, entry)
        while #st.books > Board.BOOKS_MAX do table.remove(st.books) end
        keep(plugin)
        require("gzreader_log").info(string.format("game board: %d words from the book's pages %d–%d (%d KB) in %.1f s",
            #words, from, page, math.floor(#text / 1024), os.clock() - t0))
        return #words
    end)
    if not ok then require("gzreader_log").warn("game board: the book's words couldn't be read:", tostring(n)) return 0 end
    return n
end

--- The book of `key` among the kept ones.
function Board.book(plugin, key)
    for _i, b in ipairs(Board.store(plugin).books) do if b.key == key then return b end end
end

---------------------------------------------------------------- themed sets

--- A new set of puzzles: `src` = { kind = "book" | "books" | "season" |
--- "category" | "mix" | "dictionary" | "ai" | "flashcards", id (a theme's or book's, or the
--- dictionary's level) }, its title, its words.
--- The words are shuffled by the set's seed (so "New puzzles" gives others).
function Board.makeSet(src, title, entries, now)
    now = now or os.time()
    local seed = tostring(src.kind) .. ":" .. tostring(src.id or "") .. ":" .. tostring(now)
    local list = {}
    for _i, e in ipairs(entries or {}) do list[#list + 1] = { word = e.word, clue = e.clue } end
    Pz().rng("set:" .. seed).shuffle(list)
    -- (words with a clue first: the crossword wants them)
    local clued, bare = {}, {}
    for _i, e in ipairs(list) do if e.clue then clued[#clued + 1] = e else bare[#bare + 1] = e end end
    for _i, e in ipairs(bare) do clued[#clued + 1] = e end
    -- (`own`: a flashcard deck's set keeps to its own words, never padded with the list's)
    return { fixed = true, day = seed, kinds = Pz().SET_KINDS, title = title, src = { kind = src.kind, id = src.id, ids = src.ids }, made = now, entries = clued,
        own = src.kind == "flashcards" or nil }
end

function Board.seasonSet(now)
    now = now or os.time()
    local theme = Words().season(tonumber(os.date("%m", now)))
    return Board.makeSet({ kind = "season", id = theme.id }, theme.title, Words().entries(theme), now)
end

function Board.categorySet(id, now)
    local theme = Words().byId(id)
    if not theme then return nil end
    return Board.makeSet({ kind = theme.season and "season" or "category", id = theme.id }, theme.title, Words().entries(theme), now)
end

Board.DICTIONARY_WORDS = 24
Board.MIX_EACH = 3 -- (words from each category in "A bit of everything")

--- A set from the dictionary: `level` = "easy" (everyday words) or "hard",
--- words chosen anew each time, their definitions the clues. nil, why when
--- the word list can't be read.
function Board.dictionarySet(level, now)
    now = now or os.time()
    if level ~= "hard" then level = "easy" end
    local R = Pz().rng("dictionary:" .. level .. ":" .. tostring(now))
    local entries, why = Words().dictionary(level, Board.DICTIONARY_WORDS, R.pick)
    if not entries then
        require("gzreader_log").warn("game board: no dictionary set:", tostring(why))
        return nil, why
    end
    return Board.makeSet({ kind = "dictionary", id = level },
        level == "hard" and _("The dictionary: harder words") or _("The dictionary: everyday words"), entries, now)
end

--- A set with a few words from every category.
function Board.mixSet(now)
    now = now or os.time()
    local R = Pz().rng("mix:" .. tostring(now))
    local entries = {}
    for _i, theme in ipairs(Words().categories()) do
        local list = R.shuffle(Words().entries(theme))
        for k = 1, math.min(Board.MIX_EACH, #list) do entries[#entries + 1] = list[k] end
    end
    return Board.makeSet({ kind = "mix" }, _("A bit of everything"), entries, now)
end

--- A set from one kept book's words (nil: none kept, or too few).
function Board.bookSet(plugin, key, now)
    local b
    if key then b = Board.book(plugin, key) else b = Board.store(plugin).books[1] end
    if not (b and type(b.words) == "table" and #b.words >= 4) then return nil end
    return Board.makeSet({ kind = "book", id = b.key }, T(_("From %1"), b.title or "?"), b.words, now)
end

--- A set from all the kept books' words, a share of each (nil: fewer than two books).
function Board.booksSet(plugin, now)
    local books = Board.store(plugin).books
    if #books < 2 then return nil end
    local entries, has, keys = {}, {}, {}
    local each = math.max(4, math.floor(24 / #books))
    for _i, b in ipairs(books) do
        keys[#keys + 1] = b.key
        local n = 0
        for _j, e in ipairs(b.words or {}) do
            if n >= each then break end
            if type(e) == "table" and e.word and not has[e.word] then has[e.word] = true; entries[#entries + 1] = e; n = n + 1 end
        end
    end
    local set = Board.makeSet({ kind = "books" }, _("From your books"), entries, now)
    set.src.ids = keys
    return set
end

---------------------------------------------------------------- a flashcard deck as a theme
-- Your flashcards as a word game's words: each card's answer is a word to find (or
-- to fill in), its question the clue. Decks from books (gzreader_flashcards.lua's,
-- kept on the Kindle) and #flashcards notes from Memos (the Notes tab's cached notes;
-- read with gzreader_flashdeck.lua when it's there).

Board.DECK_MIN = 4 -- (fewer usable answers than this: the deck is offered greyed)
Board.DECK_MAX_LETTERS = 10

local function plainLetters(s)
    -- (accented Latin letters as their plain ones, so "café" can be CAFE)
    local map = { ["à"]="a",["á"]="a",["â"]="a",["ä"]="a",["ã"]="a",["å"]="a",["ç"]="c",["è"]="e",["é"]="e",["ê"]="e",["ë"]="e",
        ["ì"]="i",["í"]="i",["î"]="i",["ï"]="i",["ñ"]="n",["ò"]="o",["ó"]="o",["ô"]="o",["ö"]="o",["õ"]="o",["ù"]="u",["ú"]="u",
        ["û"]="u",["ü"]="u",["ý"]="y",["ÿ"]="y",["À"]="A",["Á"]="A",["Â"]="A",["Ä"]="A",["Ç"]="C",["È"]="E",["É"]="E",["Ê"]="E",
        ["Í"]="I",["Ñ"]="N",["Ó"]="O",["Ö"]="O",["Ú"]="U",["Ü"]="U" }
    return (s:gsub("[\195][\128-\191]", function(c) return map[c] or c end))
end

--- A card's answer as a word for the games: its letters, upper case (the parts of a
--- short phrase run together), and its parts' lengths ("4,2"); nil when it isn't one:
--- other characters than letters, spaces, hyphens and apostrophes, more than three
--- parts, or fewer than 3 or more than DECK_MAX_LETTERS letters. Pure.
function Board.deckWord(answer)
    local a = trim(plainLetters(tostring(answer or "")))
    a = a:gsub("^[%s%p]+", ""):gsub("[%.%!%?]+$", "")
    if a == "" or a:find("[^%a%s%-']") then return nil end
    local parts = {}
    for p in a:gmatch("[^%s%-]+") do parts[#parts + 1] = (p:gsub("'", "")) end
    if #parts == 0 or #parts > 3 then return nil end
    local word = table.concat(parts):upper()
    if not word:match("^[A-Z]+$") or #word < 3 or #word > Board.DECK_MAX_LETTERS then return nil end
    local lengths = {}
    for _i, p in ipairs(parts) do lengths[#lengths + 1] = tostring(#p) end
    return word, #parts > 1 and table.concat(lengths, ",") or nil
end

--- A deck's cards ({ q, a, answers }) as a game's words: { { word, clue } }, the clue the
--- card's question (with the parts' lengths of a phrase, as a crossword gives them).
--- Cards with several right answers, or whose answer isn't a word, are left out. Pure.
function Board.deckEntries(cards)
    local out, has = {}, {}
    for _i, c in ipairs(cards or {}) do
        if type(c) == "table" and not (c.answers and #c.answers > 1) then
            local word, lengths = Board.deckWord(c.a)
            local clue = trim((tostring(c.q or ""):gsub("%s+", " ")))
            if word and clue ~= "" and not has[word] then
                has[word] = true
                if #clue > 140 then clue = clue:sub(1, 137):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "\u{2026}" end
                out[#out + 1] = { word = word, clue = lengths and (clue .. " (" .. lengths .. ")") or clue }
            end
        end
    end
    return out
end

--- The cards of a #flashcards note's text: { { q, a, answers } }.
local function noteCards(content)
    local ok, D = pcall(require, "gzreader_flashdeck")
    if ok and D and D.split then return D.split(content).cards end
    local okc, C = pcall(require, "gzreader_flashcards")
    if okc and C and C.parse then return C.parse(content) end
    return {}
end

--- A note's deck name: its "**Flashcards: Name**" line, else its first words.
local function noteDeckName(content)
    for l in (tostring(content or "") .. "\n"):gmatch("([^\n]*)\n") do
        local name = l:match("^%s*%*%*Flashcards:%s*(.-)%*%*")
        if name and name:match("%S") then return trim(name) end
    end
    for l in (tostring(content or "") .. "\n"):gmatch("([^\n]*)\n") do
        local t = trim((l:gsub("#[%w_/%-]+", ""):gsub("[%*_#>]", "")))
        if t ~= "" and not t:match("^<") then return #t > 50 and (t:sub(1, 47) .. "\u{2026}") or t end
    end
    return _("Flashcards")
end

local function isDeckNote(m)
    if type(m) ~= "table" or type(m.content) ~= "string" or m.parent then return false end
    for _i, t in ipairs(type(m.tags) == "table" and m.tags or {}) do if tostring(t):lower() == "flashcards" then return true end end
    return (" " .. m.content):lower():find("[%s%(]#flashcards") ~= nil
end

--- Your flashcard decks: { { id, title, cards, from = "book" | "memos" } }, Memos'
--- notes first (newest first), then the books' decks. `o.notes`, `o.book_decks`: given
--- (tests); else the Notes tab's cache and the books' kept decks.
function Board.flashcardDecks(o)
    o = o or {}
    local out = {}
    local lock = package.loaded.gzreader_lock
    local notes = lock and lock.private() and {} or o.notes
    if not notes then
        local ok, cache = pcall(function() return require("gzreader_memos").loadCache() end)
        notes = ok and cache and cache.notes or {}
    end
    for _i, m in ipairs(notes) do
        if isDeckNote(m) and not m.archived then
            local id = m.name or m.local_id
            if id then out[#out + 1] = { id = "memo:" .. tostring(id), title = noteDeckName(m.content), cards = noteCards(m.content), from = "memos" } end
        end
    end
    local decks = o.book_decks
    if not decks then
        local ok, st = pcall(function() return require("gzreader_flashcards").state() end)
        decks = ok and st and st.decks or {}
    end
    for i, d in ipairs(decks) do
        if type(d) == "table" and type(d.cards) == "table" then
            local title = tostring(d.title or _("Flashcards")) .. ((d.part and d.part ~= "") and (" \u{00B7} " .. d.part) or "")
            out[#out + 1] = { id = "book:" .. tostring(d.title or "") .. "|" .. tostring(d.part or "") .. "|" .. tostring(d.made or i),
                title = title, cards = d.cards, from = "book" }
        end
    end
    for _i, d in ipairs(out) do d.entries = Board.deckEntries(d.cards) end
    return out
end

--- A set from flashcard deck `id` (Board.flashcardDecks's), read again now (so cards
--- added since are in): nil when it's gone or has fewer than DECK_MIN usable answers.
function Board.flashcardSet(id, now, o)
    for _i, d in ipairs(Board.flashcardDecks(o)) do
        if d.id == id then
            if #d.entries < Board.DECK_MIN then return nil end
            return Board.makeSet({ kind = "flashcards", id = id }, T(_("Flashcards: %1"), d.title), d.entries, now)
        end
    end
    return nil
end

---------------------------------------------------------------- each game's own set

--- The puzzle games on the board: each has a set of its own (its theme, its
--- puzzle, how far you are), kept in store.games.play[kind].
Board.GAMES = { "cross", "words", "scramble", "maze", "sudoku", "meowdoku" }
--- The ones made of words: these ask for a theme. The maze and the sudoku have none.
Board.WORD_GAMES = { cross = true, words = true, scramble = true }

--- Today's paper as a theme: the words of its headlines and stories, a
--- sentence of the paper (the word left out) for a clue. nil: no paper has
--- been fetched, or it has too few words.
function Board.paperSet(now)
    local P = Pz()
    local edition = P.edition()
    local day = P.source(edition)
    if day == "list" then return nil end
    local entries = {}
    for _i, e in ipairs(P.newsWords(edition, 4, 9)) do
        if #entries >= 30 then break end
        entries[#entries + 1] = { word = e.word, clue = P.clueFrom(e.word, e.from) }
    end
    if #entries < 4 then return nil end
    return Board.makeSet({ kind = "paper", id = day }, _("Today's paper"), entries, now)
end

--- A maze of its own (no words, no theme).
function Board.mazeSet(now)
    return Board.makeSet({ kind = "maze" }, _("Maze"), {}, now)
end

--- Meowdoku and Sudoku each have a separate set and difficulty.
function Board.meowdokuSet(now)
    local set = Board.makeSet({ kind = "meowdoku" }, _("Meowdoku"), {}, now)
    set.kinds = { "meowdoku" }
    return set
end

function Board.sudokuSet(now)
    return Board.makeSet({ kind = "sudoku" }, _("Sudoku"), {}, now)
end

--- The set a game is being played on (nil: none chosen yet).
function Board.playing(plugin, kind)
    local play = Board.store(plugin).play
    local set = type(play) == "table" and play[kind] or nil
    if type(set) == "table" and set.fixed and type(set.entries) == "table" then return set end
end

--- How far a game is: "none" (no theme chosen), "chosen" (not begun),
--- "started", or "done"; and its set.
function Board.progress(plugin, kind)
    local set = Board.playing(plugin, kind)
    if not set then return "none" end
    local ok, done = pcall(function() return Pz().finished(Pz().forSet(plugin, set)) end)
    if ok and type(done) == "table" and done[kind] then return "done", set end
    if type(set.began) == "table" and set.began[kind] then return "started", set end
    return "chosen", set
end

--- Start a game on a set (what it was on is gone).
function Board.start(plugin, kind, set)
    if not set then return false end
    local st = Board.store(plugin)
    st.play = type(st.play) == "table" and st.play or {}
    -- (how hard: the level chosen for this game, written in the set so a game that's going keeps it;
    -- a challenge is the same puzzle for everyone, always Normal: gzreader_gamelevel.lua)
    local Level = require("gzreader_gamelevel")
    if Level.has(kind) and not set.challenge and set.level == nil then
        local level = Level.of(plugin, kind)
        if level ~= Level.DEFAULT then set.level = level end
    end
    if kind == "meowdoku" then
        local old = st.play[kind]
        local m = old and old.meowdoku
        local won = require("gzreader_meowdoku").done(m)
        set.stage = (old and old.stage or 1) + (won and 1 or 0)
        set.bank = won and m.score or old and old.bank or 0
    end
    st.play[kind] = set
    plugin:save()
    require("gzreader_log").info("game board: a new game,", tostring(kind), tostring(set.src and set.src.kind), #(set.entries or {}), "words")
    return true
end

--- A game's theme again, its puzzle new (nil: it has none, or its words are gone).
function Board.againSet(plugin, kind, now)
    local set = Board.playing(plugin, kind)
    if not set then return nil end
    local src = set.src or {}
    if src.kind == "book" then return Board.bookSet(plugin, src.id, now) end
    if src.kind == "books" then return Board.booksSet(plugin, now) end
    if src.kind == "dictionary" then return Board.dictionarySet(src.id, now) end -- (other words, not these shuffled)
    if src.kind == "mix" then return Board.mixSet(now) end
    if src.kind == "paper" then return Board.paperSet(now) end -- (today's, not the day's it was made on)
    if src.kind == "flashcards" then return Board.flashcardSet(src.id, now) or Board.makeSet(src, set.title, set.entries, now) end
    return Board.makeSet(src, set.title, set.entries, now)
end

function Board.again(plugin, kind, now)
    return Board.start(plugin, kind, Board.againSet(plugin, kind, now))
end

---------------------------------------------------------------- a theme from the AI

Board.AI_SYSTEM = "You make word puzzles for an e-reader. Reply with JSON only: no Markdown, no other text."

--- The books named for the AI: { { title, authors } }, the kept ones first,
--- then the history's, ten at most.
function Board.aiBooks(plugin)
    local out, has = {}, {}
    local function add(title, authors)
        if type(title) ~= "string" or title == "" or has[title:lower()] or #out >= 10 then return end
        has[title:lower()] = true
        out[#out + 1] = { title = title, authors = authors }
    end
    for _i, b in ipairs(Board.store(plugin).books) do add(b.title, b.authors) end
    pcall(function()
        for _i, h in ipairs(require("readhistory").hist or {}) do
            local name = type(h.file) == "string" and h.file:match("([^/]+)$")
            if name then add((name:gsub("%.[%w]+$", ""):gsub("[_%.]+", " "))) end
        end
    end)
    return out
end

--- The longest wish sent (characters).
Board.WISH_MAX = 200

--- What was typed for the AI, tidied: one line, WISH_MAX characters at most; nil when nothing.
function Board.wish(text)
    if type(text) ~= "string" then return nil end
    text = trim(text:gsub("[%c]+", " "):gsub("%s+", " "))
    if text == "" then return nil end
    return text:sub(1, Board.WISH_MAX)
end

--- The question: { system, text, max_tokens, what }. Pure. `wish`: the
--- theme asked for (Generate a theme's box); without one, a theme `books`
--- share.
function Board.aiQuestion(books, wish)
    wish = Board.wish(wish)
    local text
    if wish then
        text = "Make a word puzzle theme from this request: \"" .. wish .. "\"\n\n"
            .. "If it asks for something unsuitable for a family word game, choose a gentle theme close to it instead. "
    else
        local lines = {}
        for _i, b in ipairs(books) do
            lines[#lines + 1] = "- " .. b.title .. (b.authors and b.authors ~= "" and (" by " .. b.authors) or "")
        end
        text = "Books I have been reading:\n" .. table.concat(lines, "\n") .. "\n\n"
            .. "Find one theme these books share (a subject, a setting, a time, a mood or a kind of story). "
    end
    text = text .. "Name it in two to four words. Give 14 English words that fit the theme: each a single word of 4 to 9 letters, "
        .. "A to Z only, no names of real people, and a short crossword clue for each (under 60 characters) that doesn't use the word. "
        .. "Reply only with JSON: {\"theme\": \"…\", \"words\": [{\"word\": \"…\", \"clue\": \"…\"}]}"
    return { system = Board.AI_SYSTEM, text = text, max_tokens = 1200, what = "game board theme", timeout = 60 }
end

--- The fewest words a theme from the AI can have.
Board.AI_MIN_WORDS = 6

--- The theme in an answer: its JSON object (the first {…} in it with a list
--- of words, so a brace in words before it doesn't hide it), or nil.
local function themeData(answer)
    local Json = require("gzreader_json")
    local pos = 1
    while true do
        local a = answer:find("{", pos, true)
        if not a then return nil end
        local json = answer:match("^%b{}", a)
        if json then
            local ok, data = pcall(Json.decode, json)
            if ok and type(data) == "table" and type(data.words) == "table" then return data end
        end
        pos = a + 1
    end
end

--- The AI's answer as a theme: title, entries; or nil, why ("no theme in the
--- answer", or "only N usable words").
function Board.parseAI(answer)
    if type(answer) ~= "string" then return nil, "no answer" end
    local data = themeData(answer)
    if not data then return nil, "no theme in the answer" end
    local entries, has = {}, {}
    for _i, e in ipairs(data.words) do
        -- (a word on its own, without a clue, is taken too)
        if type(e) == "string" then e = { word = e } end
        local w = type(e) == "table" and type(e.word) == "string" and e.word:upper():gsub("[%s%-']", "") or nil
        local c = type(e) == "table" and type(e.clue) == "string" and trim(e.clue) or nil
        if w and w:match("^%u+$") and #w >= 3 and #w <= 10 and not has[w] then
            -- (a clue that gives the word away is left out)
            if c and (c == "" or c:upper():find(w, 1, true)) then c = nil end
            has[w] = true
            entries[#entries + 1] = { word = w, clue = c and c:sub(1, 120) or nil }
        end
    end
    if #entries < Board.AI_MIN_WORDS then return nil, "only " .. #entries .. " usable words" end
    local title = type(data.theme) == "string" and trim(data.theme):sub(1, 60) or ""
    if title == "" then title = _("The AI's theme") end
    return title, entries
end

--- Ask the AI for a theme: `wish`'s (what was typed), or without one a theme
--- your books share; done(set) or done(nil, why).
function Board.askAI(plugin, done, now, wish)
    local AI = require("gzreader_ai")
    if not AI.ready(plugin) then return done(nil, "no AI key") end
    wish = Board.wish(wish)
    local books = wish and {} or Board.aiBooks(plugin)
    if not wish and #books == 0 then return done(nil, "no books") end
    local q = Board.aiQuestion(books, wish)
    local Log = require("gzreader_log")
    local tries = 0
    local function ask()
        AI.ask(plugin, q, function(answer, why)
            if not answer then return done(nil, why) end
            local title, entries = Board.parseAI(answer)
            if title then return done(Board.makeSet({ kind = "ai" }, title, entries, now)) end
            why = entries
            -- (what was wrong, never what was said: it can repeat the wish)
            Log.info("game board theme: not a theme (" .. tostring(why) .. ")" .. (tries == 0 and ", asking once more" or ""))
            if tries == 0 then
                -- once more, saying what was wrong with the answer
                tries = 1
                q = Board.aiRetry(q, why)
                return ask()
            end
            done(nil, why, Board.aiSaid(answer))
        end)
    end
    ask()
end

--- The question asked once more after an answer that wasn't a theme (`why`). Pure.
function Board.aiRetry(q, why)
    local again = {}
    for k, v in pairs(q) do again[k] = v end
    again.text = q.text .. "\n\nYour last answer couldn't be used (" .. tostring(why) .. "). "
        .. "Don't ask questions or explain: if the request is unclear, pick the likeliest meaning. "
        .. "Reply with the JSON object only, with at least " .. Board.AI_MIN_WORDS .. " words."
    return again
end

--- What the AI said instead of a theme, to show: one paragraph of plain words,
--- 240 characters at most; nil when it was (broken) JSON or nothing.
function Board.aiSaid(answer)
    if type(answer) ~= "string" then return nil end
    local text = trim(answer:gsub("%s+", " "))
    if text == "" or text:find("^[%[{]") then return nil end
    if #text > 240 then text = text:sub(1, 237):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…" end
    return text
end

---------------------------------------------------------------- history and achievements

local function dayOf(t) return os.date("%Y-%m-%d", t) end

--- Days on end with a puzzle finished, to `today` (or to the day before, when
--- none is finished yet today).
function Board.streak(days, today)
    days = days or {}
    local y, m, d = today:match("^(%d+)%-(%d+)%-(%d+)$")
    if not y then return 0 end
    local t = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
    if not days[today] then t = t - 86400 end
    local n = 0
    while days[dayOf(t)] do n = n + 1; t = t - 86400 end
    return n
end

local function count(t) local n = 0 for _k in pairs(t or {}) do n = n + 1 end return n end

Board.ACHIEVEMENTS = {
    { id = "first", group = "puzzles", title = _("First puzzle"), text = _("Finish a puzzle."), test = function(s) return (s.total or 0) >= 1 end },
    { id = "ten", group = "puzzles", need = 10, have = "total", title = _("Ten down"), text = _("Finish ten puzzles."), test = function(s) return (s.total or 0) >= 10 end },
    { id = "fifty", group = "puzzles", need = 50, have = "total", title = _("Fifty down"), text = _("Finish fifty puzzles."), test = function(s) return (s.total or 0) >= 50 end },
    { id = "hundred", group = "puzzles", need = 100, have = "total", title = _("A hundred down"), text = _("Finish a hundred puzzles."), test = function(s) return (s.total or 0) >= 100 end },
    { id = "words", group = "words", title = _("Word hunter"), text = _("Find every word in a word search."), test = function(s) return (s.counts.words or 0) >= 1 end },
    { id = "cross", group = "words", title = _("Crossworder"), text = _("Fill in a crossword."), test = function(s) return (s.counts.cross or 0) >= 1 end },
    { id = "meowdoku", group = "puzzles", title = _("Cat sitter"), text = _("Finish a Meowdoku."), test = function(s) return (s.counts.meowdoku or 0) >= 1 end },
    { id = "meowdoku9", group = "puzzles", title = _("Nine lives"), text = _("Finish nine Meowdokus."), test = function(s) return (s.counts.meowdoku or 0) >= 9 end },
    { id = "sudoku", group = "puzzles", title = _("Nine by nine"), text = _("Finish a sudoku."), test = function(s) return (s.counts.sudoku or 0) >= 1 end },
    { id = "sudoku5", group = "puzzles", title = _("By the numbers"), text = _("Finish five sudokus."), test = function(s) return (s.counts.sudoku or 0) >= 5 end },
    { id = "maze", group = "puzzles", title = _("Way out"), text = _("Find your way through a maze."), test = function(s) return (s.counts.maze or 0) >= 1 end },
    { id = "scramble", group = "words", title = _("Unscrambled"), text = _("Put every word of a scramble right."), test = function(s) return (s.counts.scramble or 0) >= 1 end },
    { id = "bingo", group = "boards", title = _("Bingo!"), text = _("Win a game of bingo."), test = function(s) return (s.counts.bingo or 0) >= 1 end },
    { id = "bingo_quick", group = "boards", title = _("Quick caller"), text = _("Win at bingo within 30 calls."), test = function(s) return (s.bingo_quick or 0) >= 1 end },
    { id = "mosaic", group = "boards", title = _("Tile layer"), text = _("Win a game of Mosaic."), test = function(s) return (s.counts.mosaic or 0) >= 1 end },
    { id = "mosaic_high", group = "boards", title = _("Master tiler"), text = _("Win at Mosaic with 70 points or more."), test = function(s) return (s.mosaic_high or 0) >= 1 end },
    { id = "mancala", group = "boards", title = _("Sower"), text = _("Win a game of Mancala."), test = function(s) return (s.counts.mancala or 0) >= 1 end },
    { id = "mancala_big", group = "boards", title = _("Full store"), text = _("Win at Mancala with 30 stones or more in your store."), test = function(s) return (s.mancala_big or 0) >= 1 end },
    { id = "battleship", group = "boards", title = _("Admiral"), text = _("Win a game of Battleship."), test = function(s) return (s.counts.battleship or 0) >= 1 end },
    { id = "battleship_clean", group = "boards", title = _("Not a scratch"), text = _("Win at Battleship against the computer without losing a ship."), test = function(s) return (s.battleship_clean or 0) >= 1 end },
    { id = "mahjong", group = "boards", title = _("Clear table"), text = _("Clear a Mahjong table."), test = function(s) return (s.counts.mahjong or 0) >= 1 end },
    { id = "mahjong_clean", group = "boards", title = _("Steady hand"), text = _("Clear a Mahjong table without a hint, a shuffle or an undo."), test = function(s) return (s.mahjong_clean or 0) >= 1 end },
    { id = "mahjong_both", group = "boards", need = 2, have = "mahjong_layouts", title = _("Both tables"), text = _("Clear the Pyramid and the Towers at Mahjong."), test = function(s) return (s.mahjong_layouts or 0) >= 2 end },
    { id = "wordtiles", group = "words", title = _("Wordsmith"), text = _("Win a game of Word Tiles."), test = function(s) return (s.counts.wordtiles or 0) >= 1 end },
    { id = "wordtiles_all", group = "words", title = _("All seven"), text = _("Lay all seven of your tiles in one turn of Word Tiles."), test = function(s) return (s.wordtiles_all or 0) >= 1 end },
    { id = "hangman", group = "words", title = _("Off the hook"), text = _("Win a game of Hangman."), test = function(s) return (s.counts.hangman or 0) >= 1 end },
    { id = "hangman_clean", group = "words", title = _("Not one wrong"), text = _("Win at Hangman on your own without a wrong letter."), test = function(s) return (s.hangman_clean or 0) >= 1 end },
    { id = "wordguess", group = "words", title = _("Got it"), text = _("Guess the word at Five Letters."), test = function(s) return (s.counts.wordguess or 0) >= 1 end },
    { id = "wordguess_quick", group = "words", title = _("In three"), text = _("Guess the word at Five Letters within three tries."), test = function(s) return (s.wordguess_quick or 0) >= 1 end },
    { id = "groups", group = "words", title = _("Sorted"), text = _("Find all four groups at Groups of Four."), test = function(s) return (s.counts.groups or 0) >= 1 end },
    { id = "groups_clean", group = "words", title = _("Sure of it"), text = _("Win at Groups of Four without a mistake."), test = function(s) return (s.groups_clean or 0) >= 1 end },
    { id = "hive", group = "words", title = _("Busy bee"), text = _("Reach Brilliant at Spelling Hive."), test = function(s) return (s.counts.hive or 0) >= 1 end },
    { id = "hive_pangram", group = "words", title = _("All seven"), text = _("Find a word with all seven letters at Spelling Hive."), test = function(s) return (s.hive_pangrams or 0) >= 1 end },
    { id = "square", group = "words", title = _("Squared away"), text = _("Solve a Letter Square."), test = function(s) return (s.counts.square or 0) >= 1 end },
    { id = "square_two", group = "words", title = _("Two is plenty"), text = _("Solve a Letter Square in two words."), test = function(s) return (s.square_two or 0) >= 1 end },
    { id = "pattern", group = "boards", title = _("Clean tray"), text = _("Clear a tray at Pattern Tiles."), test = function(s) return (s.counts.pattern or 0) >= 1 end },
    { id = "pattern_unbroken", group = "boards", title = _("Unbroken"), text = _("Clear a tray at Pattern Tiles in one run."), test = function(s) return (s.pattern_unbroken or 0) >= 1 end },
    { id = "triangles", group = "boards", title = _("Dot to dot"), text = _("Finish a picture at Triangles."), test = function(s) return (s.counts.triangles or 0) >= 1 end },
    { id = "triangles_clean", group = "boards", title = _("Sure hand"), text = _("Finish a picture at Triangles without a miss or a hint."), test = function(s) return (s.triangles_clean or 0) >= 1 end },
    { id = "paper", group = "puzzles", title = _("The whole paper"), text = _("Finish a crossword, a word search and a scramble of the same day's paper."), test = function(s) return (s.paper or 0) >= 1 end },
    { id = "unaided", group = "words", title = _("No help needed"), text = _("Fill in a crossword without Check."), test = function(s) return (s.unaided or 0) >= 1 end },
    { id = "quick", group = "puzzles", title = _("Quick thinker"), text = _("Finish a puzzle within three minutes of starting it."), test = function(s) return (s.quick or 0) >= 1 end },
    { id = "book", group = "reading", title = _("Bookworm"), text = _("Finish a puzzle made from one of your books."), test = function(s) return count(s.books) >= 1 end },
    { id = "library", group = "reading", need = 5, have = "books", title = _("Library card"), text = _("Finish puzzles from five different books."), test = function(s) return count(s.books) >= 5 end },
    { id = "seasons", group = "reading", need = 4, have = "seasons", title = _("All seasons"), text = _("Finish puzzles of four different seasons."), test = function(s) return count(s.seasons) >= 4 end },
    { id = "explorer", group = "reading", need = 5, have = "categories", title = _("Explorer"), text = _("Finish puzzles of five different categories."), test = function(s) return count(s.categories) >= 5 end },
    { id = "ai", group = "reading", title = _("Theme spotter"), text = _("Finish a puzzle of a theme the AI found in your books."), test = function(s) return (s.ai or 0) >= 1 end },
    { id = "streak3", group = "habits", need = 3, have = "streak", title = _("Three days running"), text = _("Finish a puzzle three days in a row."), test = function(s, today) return Board.streak(s.days, today) >= 3 end },
    { id = "streak7", group = "habits", need = 7, have = "streak", title = _("A week running"), text = _("Finish a puzzle seven days in a row."), test = function(s, today) return Board.streak(s.days, today) >= 7 end },
    { id = "streak30", group = "habits", need = 30, have = "streak", title = _("A month running"), text = _("Finish a puzzle thirty days in a row."), test = function(s, today) return Board.streak(s.days, today) >= 30 end },
    { id = "night", group = "habits", title = _("Night owl"), text = _("Finish a puzzle between midnight and 5 in the morning."), test = function(s) return (s.night or 0) >= 1 end },
    { id = "early", group = "habits", title = _("Early bird"), text = _("Finish a puzzle between 5 and 7 in the morning."), test = function(s) return (s.early or 0) >= 1 end },
    -- with friends on the device hub (gzreader_gamefriends.lua keeps these counts)
    { id = "invite", group = "friends", title = _("First invite"), text = _("Send a friend a game invite, or play one sent to you."),
        test = function(s) return (s.invites_sent or 0) + (s.invites_played or 0) >= 1 end },
    { id = "five_going", group = "friends", need = 5, have = "online_most", title = _("Five on the go"), text = _("Have five online games going at once."),
        test = function(s) return (s.online_most or 0) >= 5 end },
    { id = "rivals", group = "friends", need = 10, have = "together_most", title = _("Rivals"), text = _("Finish ten games with one friend."),
        test = function(s) return (s.together_most or 0) >= 10 end },
    { id = "full_table", group = "friends", title = _("Full table"), text = _("Win a game of Word Tiles with four players."),
        test = function(s) return (s.wordtiles_full_wins or 0) >= 1 end },
}

--- The trophy cabinet's shelves (gzreader_trophyscreen.lua), in order: each
--- achievement's `group`.
Board.GROUPS = {
    { id = "puzzles", title = _("Puzzles") },
    { id = "words", title = _("Word games") },
    { id = "boards", title = _("Board games") },
    { id = "reading", title = _("From your reading") },
    { id = "habits", title = _("When you play") },
    { id = "friends", title = _("With friends") },
}

--- How far an achievement with a count to reach (`need`) is: have, need; nil for the others.
function Board.trophyProgress(a, s, today)
    if not a.need then return nil end
    s = s or {}
    local have
    if a.have == "total" then have = s.total or 0
    elseif a.have == "streak" then have = Board.streak(s.days, today or dayOf(os.time()))
    elseif type(s[a.have]) == "number" then have = s[a.have]
    else have = count(s[a.have]) end
    return math.min(have, a.need), a.need
end

--- The cabinet's shelves: { { id, title, won, of, items = { { a, at, have, need } } } }.
--- `filter`: "all", "won", "near" (with a count, half way there or more) or "todo".
function Board.cabinet(plugin, filter, today)
    local st = Board.store(plugin)
    local s = st.stats
    today = today or dayOf(os.time())
    local out = {}
    for _i, g in ipairs(Board.GROUPS) do
        local shelf = { id = g.id, title = g.title, won = 0, of = 0, items = {} }
        for _j, a in ipairs(Board.ACHIEVEMENTS) do
            if a.group == g.id then
                local at = st.unlocked[a.id]
                local have, need = nil, nil
                if not at then have, need = Board.trophyProgress(a, s, today) end
                shelf.of = shelf.of + 1
                if at then shelf.won = shelf.won + 1 end
                local shown = filter == nil or filter == "all" or (filter == "won" and at ~= nil) or (filter == "todo" and at == nil)
                    or (filter == "near" and not at and have and need and have > 0 and have * 2 >= need)
                if shown then shelf.items[#shelf.items + 1] = { a = a, at = at, have = have, need = need } end
            end
        end
        if #shelf.items > 0 then out[#out + 1] = shelf end
    end
    return out
end

--- The achievement nearest to being won (the largest share of its count reached): { a, have, need }, or nil.
function Board.nextUp(plugin, today)
    local st = Board.store(plugin)
    local best, share
    for _i, a in ipairs(Board.ACHIEVEMENTS) do
        if not st.unlocked[a.id] then
            local have, need = Board.trophyProgress(a, st.stats, today)
            if have and (not share or have / need > share) then best, share = { a = a, have = have, need = need }, have / need end
        end
    end
    return best
end

--- The longest run of days on end in `days` ({ ["YYYY-MM-DD"] = n }).
function Board.bestRun(days)
    local list = {}
    for d in pairs(days or {}) do list[#list + 1] = d end
    table.sort(list)
    local best, run, prev = 0, 0, nil
    for _i, d in ipairs(list) do
        local y, m, dd = d:match("^(%d+)%-(%d+)%-(%d+)$")
        local t = y and os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })
        if t then
            run = (prev and math.abs(t - prev - 86400) < 7200) and run + 1 or 1
            prev = t
            if run > best then best = run end
        end
    end
    return best
end

--- The score card for `span` ("week": since Monday, "month": this month, "all"):
--- { finished, run, best, fastest = { d, k } or nil, games = { { k, played, best_d } }, lately }.
--- From the history (puzzles finished; board games' wins).
function Board.scoreCard(plugin, span, now)
    now = now or os.time()
    local st = Board.store(plugin)
    local s = st.stats
    local tm = os.date("*t", now)
    local from = 0
    if span == "week" then
        local wd = (tm.wday + 5) % 7 -- (Monday 0)
        from = os.time({ year = tm.year, month = tm.month, day = tm.day - wd, hour = 0 })
    elseif span == "month" then
        from = os.time({ year = tm.year, month = tm.month, day = 1, hour = 0 })
    end
    local out = { finished = 0, run = Board.streak(s.days, dayOf(now)), best = Board.bestRun(s.days), games = {}, lately = {} }
    local by = {}
    for _i, h in ipairs(st.history) do
        if (h.t or 0) >= from then
            out.finished = out.finished + 1
            local g = by[h.k]
            if not g then g = { k = h.k, played = 0 }; by[h.k] = g; out.games[#out.games + 1] = g end
            g.played = g.played + 1
            if h.d and h.d >= 0 and (not g.best_d or h.d < g.best_d) then g.best_d = h.d end
            if h.d and h.d >= 0 and (not out.fastest or h.d < out.fastest.d) then out.fastest = { d = h.d, k = h.k } end
        end
    end
    table.sort(out.games, function(a, b) if a.played ~= b.played then return a.played > b.played end return a.k < b.k end)
    for i = 1, math.min(#st.history, 6) do out.lately[i] = st.history[i] end
    return out
end

--- Which days of the month of `now` had something finished: { [day] = n }, and the month's first weekday (Monday 1) and length.
function Board.monthDays(plugin, now)
    now = now or os.time()
    local tm = os.date("*t", now)
    local days = Board.store(plugin).stats.days or {}
    local out = {}
    local len = os.date("*t", os.time({ year = tm.year, month = tm.month + 1, day = 0, hour = 12 })).day
    for d = 1, len do
        local n = days[string.format("%04d-%02d-%02d", tm.year, tm.month, d)]
        if n then out[d] = n end
    end
    local first = os.date("*t", os.time({ year = tm.year, month = tm.month, day = 1, hour = 12 })).wday
    return out, (first + 5) % 7 + 1, len
end

--- The achievements just won (their tests now true), marked won at `now`: a list.
function Board.unlock(plugin, now, today)
    now = now or os.time()
    local st = Board.store(plugin)
    local new = {}
    for _i, a in ipairs(Board.ACHIEVEMENTS) do
        if not st.unlocked[a.id] then
            local ok, yes = pcall(a.test, st.stats, today or dayOf(now))
            if ok and yes then st.unlocked[a.id] = now; new[#new + 1] = a end
        end
    end
    return new
end

--- Counts kept from outside a finished game (the friends' trophies: gzreader_gamefriends.lua):
--- `add` { field = n } adds, `most` { field = n } keeps the highest. Returns the achievements just won.
function Board.note(plugin, add, most)
    local st = Board.store(plugin)
    local s = st.stats
    for k, n in pairs(add or {}) do s[k] = (tonumber(s[k]) or 0) + n end
    for k, n in pairs(most or {}) do if n > (tonumber(s[k]) or 0) then s[k] = n end end
    local new = Board.unlock(plugin)
    if plugin.saveSoon then plugin:saveSoon() else plugin:save() end
    return new
end

--- A puzzle finished: into the history and the counts. `e` = { kind, set
--- (the themed set; nil: the paper's), began, helped, done_n (puzzles of
--- its set or paper now done), of }. Returns the achievements it unlocked
--- (a list of Board.ACHIEVEMENTS' entries).
function Board.record(plugin, e, now)
    now = now or os.time()
    local st = Board.store(plugin)
    local s = st.stats
    s.counts = type(s.counts) == "table" and s.counts or {}
    s.days = type(s.days) == "table" and s.days or {}
    for _i, k in ipairs({ "books", "seasons", "categories" }) do s[k] = type(s[k]) == "table" and s[k] or {} end
    local today = dayOf(now)
    s.total = (s.total or 0) + 1
    s.counts[e.kind] = (s.counts[e.kind] or 0) + 1
    s.days[today] = (s.days[today] or 0) + 1
    -- (only the last 400 days of them)
    if count(s.days) > 400 then
        local list = {}
        for d in pairs(s.days) do list[#list + 1] = d end
        table.sort(list)
        for i = 1, #list - 400 do s.days[list[i]] = nil end
    end
    local set = e.set
    local src = set and set.src or nil
    if src and src.kind == "paper" and Board.WORD_GAMES[e.kind] then
        -- (the whole paper: a crossword, a word search and a scramble of the same day's paper)
        local day = tostring(src.id)
        if type(s.paper_day) ~= "table" or s.paper_day.day ~= day then s.paper_day = { day = day } end
        s.paper_day[e.kind] = true
        if s.paper_day.cross and s.paper_day.words and s.paper_day.scramble and not s.paper_day.counted then
            s.paper_day.counted = true
            s.paper = (s.paper or 0) + 1
        end
    end
    if src and src.kind == "book" and src.id then s.books[src.id] = true end
    if src and src.kind == "books" then
        for _i, k in ipairs(type(src.ids) == "table" and src.ids or {}) do s.books[k] = true end
    end
    if src and src.kind == "season" and src.id then s.seasons[src.id] = true end
    if src and src.kind == "category" and src.id then s.categories[src.id] = true end
    if src and src.kind == "ai" then s.ai = (s.ai or 0) + 1 end
    if e.kind == "cross" and not e.helped then s.unaided = (s.unaided or 0) + 1 end
    local took = e.began and (now - e.began) or nil
    if took and took >= 0 and took <= Board.QUICK then s.quick = (s.quick or 0) + 1 end
    local hour = tonumber(os.date("%H", now))
    if hour < 5 then s.night = (s.night or 0) + 1 elseif hour < 7 then s.early = (s.early or 0) + 1 end
    table.insert(st.history, 1, { t = now, k = e.kind, s = set and set.title or nil, src = src and src.kind or "paper", d = took, h = e.helped or nil })
    while #st.history > Board.HISTORY_MAX do table.remove(st.history) end
    if set then set.began = set.began or e.began or now end
    local new = Board.unlock(plugin, now, today)
    plugin:save()
    require("gzreader_log").info("game board: finished", e.kind, set and ("(" .. tostring(src and src.kind) .. ")") or "(the paper)",
        #new > 0 and (#new .. " achievement(s)") or "")
    return new
end

--- A puzzle just finished on the puzzles' page (`pz`: the plugin, or a set's
--- stand-in): noted once. Returns the achievements it unlocked.
function Board.solved(pz, kind, now)
    local P = Pz()
    local first, info = P.markDone(pz, kind)
    if not first then return {} end
    local set = rawget(pz, "gz_set")
    local done, n = P.finished(pz)
    local of = #P.kindsOf(pz)
    if not set then
        -- the paper's own (no set): the board takes its word search, crossword and maze; the sudoku is a board game with a set of its own
        n, of = 0, #P.BOARD_KINDS
        local on_board = false
        for _i, k in ipairs(P.BOARD_KINDS) do
            if k == kind then on_board = true end
            if done[k] then n = n + 1 end
        end
        if not on_board then return {} end
    end
    return Board.record(P.owner(pz), { kind = kind, set = set, began = info.began, helped = info.helped,
        done_n = n, of = of }, now)
end

--- The achievements, with when each was unlocked: { { a, at } }, and how many are.
function Board.achievements(plugin)
    local st = Board.store(plugin)
    local out, n = {}, 0
    for _i, a in ipairs(Board.ACHIEVEMENTS) do
        local at = st.unlocked[a.id]
        if at then n = n + 1 end
        out[#out + 1] = { a = a, at = at }
    end
    return out, n
end

--- A puzzle's name, for the history.
function Board.kindName(kind)
    local table_game = require("gzreader_tablegames").title(kind)
    if table_game then return table_game end
    if kind == "scramble" then return _("Word scramble") end
    if kind == "bingo" then return _("Bingo") end
    if kind == "mosaic" then return _("Mosaic") end
    if kind == "mancala" then return _("Mancala") end
    if kind == "wordtiles" then return _("Word Tiles") end
    if kind == "mahjong" then return _("Mahjong") end
    if kind == "hangman" then return _("Hangman") end
    if kind == "battleship" then return _("Battleship") end
    if kind == "wordguess" then return _("Five Letters") end
    if kind == "groups" then return _("Groups of Four") end
    if kind == "hive" then return _("Spelling Hive") end
    if kind == "square" then return _("Letter Square") end
    if kind == "pattern" then return _("Pattern Tiles") end
    if kind == "triangles" then return _("Triangles") end
    return require("gzreader_puzzlescreen").tabLabel(kind)
end

--- How long, in words: "4 min", "1 h 5 min", "2 days".
function Board.tookText(secs)
    if not secs or secs < 0 then return nil end
    if secs < 60 then return T(_("%1 s"), secs) end
    if secs < 3600 then return T(_("%1 min"), math.floor(secs / 60)) end
    if secs < 86400 then return T(_("%1 h %2 min"), math.floor(secs / 3600), math.floor(secs % 3600 / 60)) end
    return T(_("%1 days"), math.floor(secs / 86400 + 0.5))
end

--- The achievements as text: unlocked ones with their dates, then the rest.
function Board.achievementsText(plugin)
    local list, n = Board.achievements(plugin)
    local got, left = {}, {}
    for _i, x in ipairs(list) do
        if x.at then got[#got + 1] = "\u{2713} " .. x.a.title .. " · " .. (os.date("%d %b %Y", x.at):gsub("^0", "")) .. "\n    " .. x.a.text
        else left[#left + 1] = "\u{25CB} " .. x.a.title .. "\n    " .. x.a.text end
    end
    local out = T(_("%1 of %2 unlocked"), n, #list)
    if #got > 0 then out = out .. "\n\n" .. table.concat(got, "\n") end
    if #left > 0 then out = out .. "\n\n" .. _("Still to do") .. "\n" .. table.concat(left, "\n") end
    return out
end

---------------------------------------------------------------- the setup guide

--- The setup guide's page about Home: its choices. The first time the guide asks, the daily
--- paper and the game board are ticked (the owner, 2026-12-15: on unless you untick them); once
--- it has asked, they're ticked as they are now. Home as a widget board (gzreader_homeboard.lua)
--- is ticked as it is.
function Board.setupChoices(plugin)
    local D = require("gzreader_daily")
    local first = not Board.setupAsked(plugin)
    local okb, HB = pcall(require, "gzreader_homeboard")
    return {
        { id = "gz_paper", text = _("The daily paper (news from feeds you choose, puzzles)"), checked = first or D.enabled(plugin) },
        { id = "gz_games", text = _("The game board (crosswords, word searches and more)"), checked = first or Board.enabled(plugin) },
        { id = "gz_board", text = _("Home as a widget board (your day as cards)"), checked = okb and HB.enabled() or false },
    }
end

--- Has the setup guide's page been answered on this device?
function Board.setupAsked(plugin)
    return type(plugin.store) == "table" and type(plugin.store.games) == "table" and plugin.store.games.setup_asked == true
end

--- … and what's ticked, done.
function Board.applySetup(plugin, sel)
    local D = require("gzreader_daily")
    local st = D.store(plugin)
    local paper = sel.gz_paper == true
    if paper ~= D.enabled(plugin) then
        st.enabled = paper or nil
        if paper then st.shelf = nil end
        require("gzreader_log").info("setup guide: daily paper", paper and "on" or "off")
    end
    if (sel.gz_games == true) ~= Board.enabled(plugin) then Board.setEnabled(plugin, sel.gz_games == true) end
    Board.store(plugin).setup_asked = true
    -- (Home as a widget board: only when the page offered it, and only when it changes)
    if sel.gz_board ~= nil then
        local okb, HB = pcall(require, "gzreader_homeboard")
        if okb and (sel.gz_board == true) ~= HB.enabled() then pcall(HB.set, sel.gz_board == true) end
    end
    plugin:save()
end

return Board
