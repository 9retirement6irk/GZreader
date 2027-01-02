-- The game board (gzreader_gameboard.lua): themed sets of puzzles kept apart
-- from the paper's (gzreader_puzzles.lua with Puzzles.forSet), the word
-- scramble, words read from a book, the AI's theme, the history and the
-- achievements, and the setup guide's page. No widgets: the screens are
-- driven in the emulator (tools/gzreader/emulator/game_board.lua).
--   luajit gameboard_test.lua <plugin dir> <tests lib>
local PLUGIN, LIB = arg[1], arg[2]
package.path = PLUGIN .. "/?.lua;" .. LIB .. "/?.lua;" .. package.path

local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end

---------------------------------------------------------------- stand-ins
local dkjson = require("dkjson")
local logged = {}
package.preload["gettext"] = function() return function(t) return t end end
package.preload["gzreader_log"] = function()
    local function line(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        logged[#logged + 1] = table.concat(parts, " ")
    end
    return { info = line, warn = line, err = line }
end
package.preload["gzreader_json"] = function() return { decode = function(s) return (dkjson.decode(s)) end, encode = dkjson.encode } end
package.preload["ffi/util"] = function()
    return { template = function(s, ...)
        local args = { ... }
        return (s:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
    end }
end
package.preload["ffi/blitbuffer"] = function() return { ColorRGB32 = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end } end
package.preload["device"] = function() return { screen = {} } end
package.preload["ui/font"] = function() return {} end
package.preload["ui/geometry"] = function() return {} end
package.preload["ui/uimanager"] = function() return {} end
local today = "2030-03-14"
local daily = { enabled = false }
package.preload["gzreader_daily"] = function()
    return {
        day = function() return today end,
        store = function(p) p.store.daily = p.store.daily or {}; return p.store.daily end,
        enabled = function(p) return p.store.daily and p.store.daily.enabled == true end,
        load = function() return nil end,
    }
end
local ai = { ready = false, asked = nil, answer = nil }
package.preload["gzreader_ai"] = function()
    return {
        ready = function() return ai.ready end,
        provider = function() return "claude" end,
        name = function() return "Claude" end,
        ask = function(_p, q, done)
            ai.asked = q
            ai.n = (ai.n or 0) + 1
            -- (a list: one answer each time it's asked)
            local a = ai.answer
            if type(a) == "table" then a = table.remove(a, 1) end
            done(a, a and nil or "no answer")
        end,
    }
end
package.preload["readhistory"] = function() return { hist = { { file = "/mnt/us/books/The_Wind_in_the_Willows.epub" } } } end

local saves, soon = 0, 0
local plugin = { store = { daily = daily } }
function plugin.save() saves = saves + 1 end
function plugin.saveSoon() soon = soon + 1 end

local Pz = require("gzreader_puzzles")
local B = require("gzreader_gameboard")
local W = require("gzreader_gamewords")

print("== the themes' words")
local bad, words_n = {}, 0
for _i, t in ipairs(W.THEMES) do
    local seen = {}
    for _j, pair in ipairs(t.words) do
        words_n = words_n + 1
        if not pair[1]:match("^%u+$") or #pair[1] < 3 or #pair[1] > 10 or type(pair[2]) ~= "string" or pair[2] == ""
            or pair[2]:upper():find(pair[1], 1, true) or seen[pair[1]] then bad[#bad + 1] = t.id .. ":" .. pair[1] end
        seen[pair[1]] = true
    end
    if #W.entries(t) < 28 then bad[#bad + 1] = t.id .. " has too few" end
end
check(#bad == 0, "every theme's words are A–Z, 3–10 letters, each once, with a clue that doesn't give it away (" .. words_n .. " words): " .. table.concat(bad, ", "))
local months_ok = true
for m = 1, 12 do if not (W.season(m) and W.season(m).season) then months_ok = false end end
check(months_ok and W.season(11).id == "harvest" and W.season(12).id == "holidays" and W.season(7).id == "summer", "every month has its season's theme (November: harvest, December: the winter holidays)")
check(#W.categories() >= 8 and not W.categories()[1].season, "eight categories or more, apart from the seasons")

print("== a themed set, apart from the paper's puzzles")
local now = os.time({ year = 2030, month = 3, day = 14, hour = 10 })
local set = B.categorySet("ocean", now)
check(set.fixed and set.title == "The ocean" and set.src.kind == "category" and #set.entries == 28 and set.kinds[3] == "scramble", "a category's set: its title, its twenty-eight words, a crossword, a word search, a scramble and a maze")
local set2 = B.categorySet("ocean", now + 60)
check(set2.day ~= set.day, "the same theme again: another seed (other puzzles)")
do
    -- (twenty-eight words, eight or so to a puzzle: New puzzles gives mostly other words)
    local function hidden(st) local t = {} for _i, w in ipairs(Pz.dayWords(Pz.forSet(plugin, st)).words) do t[w.word] = true end return t end
    local first, most_shared = hidden(set), 0
    for k = 1, 5 do
        local shared = 0
        for w in pairs(hidden(B.categorySet("ocean", now + k * 60))) do if first[w] then shared = shared + 1 end end
        if shared > most_shared then most_shared = shared end
    end
    check(most_shared < 8, "the theme again, five times: its word search never hides the same words (" .. most_shared .. " shared at most)")
end
local pz = Pz.forSet(plugin, set)
check(Pz.state(pz) == set and Pz.owner(pz) == plugin and #Pz.kindsOf(pz) == 4 and #Pz.kindsOf(plugin) == 4 and Pz.kindsOf(plugin)[1] == "sudoku",
    "a set's stand-in keeps its state in the set; the plugin's kinds are the paper's")
local ws, found = Pz.dayWords(pz)
local theirs = {}
for _i, e in ipairs(set.entries) do theirs[e.word] = true end
local all_theirs = #ws.words >= 6
for _i, w in ipairs(ws.words) do if not theirs[w.word] then all_theirs = false end end
check(all_theirs and ws.src == "set" and next(found) == nil, "its word search hides its own words, none of the list's (" .. #ws.words .. ")")
check(daily.puzzles == nil, "… and the paper's puzzles aren't touched")
local cw = Pz.dayCross(pz)
local cross_theirs = #cw.words >= 3
for _i, w in ipairs(cw.words) do if not theirs[w.word] then cross_theirs = false end end
check(cross_theirs and cw.src == "set", "its crossword: its own words and clues (" .. #cw.words .. " words)")
check(Pz.freshen(pz) == false, "a set's word puzzles aren't remade when the paper changes")
-- the paper's puzzles on the board are the paper's own
local paper_ws = Pz.dayWords(plugin)
check(daily.puzzles and daily.puzzles.day == today and paper_ws.src == "list", "the paper's puzzles from the board: the paper's own, kept where the paper keeps them")
Pz.wordFound(plugin, 1)
local n_done = select(2, Pz.finished(plugin))
check(n_done == 0 and select(2, Pz.dayWords(plugin))[1] == true, "a word found on the board's paper puzzles is found in the paper")
today = "2030-03-15"
check(Pz.state(pz).words ~= nil, "a new day: a set keeps its puzzles")
check(Pz.state(plugin).words == nil, "… the paper's start again")

print("== the word scramble")
check(Pz.jumble("OCEAN", "x") ~= "OCEAN" and Pz.jumble("OCEAN", "x") == Pz.jumble("OCEAN", "x"), "a word's letters jumbled, never as it is, the same each time for a seed")
local sc = Pz.dayScramble(pz)
check(#sc.words == 6 and sc.at == 1 and not Pz.scrambleDone(sc), "six words to unscramble, from the set's")
local jumbled = true
for _i, e in ipairs(sc.words) do
    if e.cur == e.w or #e.cur ~= #e.w then jumbled = false end
    local a, b = {}, {}
    for i = 1, #e.w do a[#a + 1] = e.w:sub(i, i); b[#b + 1] = e.cur:sub(i, i) end
    table.sort(a); table.sort(b)
    if table.concat(a) ~= table.concat(b) then jumbled = false end
end
check(jumbled, "each is its own letters in another order")
-- solve the first by swaps
local function solve(n)
    local e = sc.words[n]
    for i = 1, #e.w do
        if e.cur:sub(i, i) ~= e.w:sub(i, i) then
            local j = e.cur:find(e.w:sub(i, i), i + 1, true)
            local spelled = select(2, Pz.scrambleSwap(pz, i, j))
            if spelled then return true end
        end
    end
end
check(Pz.scrambleSwap(pz, 1, 1) == false, "a letter swapped with itself: nothing")
check(solve(1) and sc.words[1].cur == sc.words[1].w and sc.at == 2, "letters swapped until the word is spelled: on to the next word")
check(Pz.scrambleSwap(pz, 1, 2) and Pz.scrambleGo(pz, 1) and Pz.scrambleSwap(pz, 1, 2) == false, "a word put right stays right")
Pz.scrambleGo(pz, 2)
local hinted = Pz.scrambleHint(pz)
check(hinted and sc.words[2].cur:sub(1, 1) == sc.words[2].w:sub(1, 1) and set.helped.scramble == true, "a hint puts the word's first wrong letter right, and counts as help")
for n = 2, 6 do Pz.scrambleGo(pz, n); solve(n) end
check(Pz.scrambleDone(Pz.dayScramble(pz)) and select(1, Pz.finished(pz)).scramble == true, "every word spelled: the scramble is done")
Pz.scrambleClear(pz)
check(not Pz.scrambleDone(Pz.dayScramble(pz)) and Pz.dayScramble(pz).at == 1, "Start again: jumbled again, at the first word")
local few = B.makeSet({ kind = "ai" }, "Few", { { word = "OWLS", clue = "Birds" } }, now)
check(#Pz.dayScramble(Pz.forSet(plugin, few)).words == 6, "a set with too few words: the list's fill the scramble")

print("== words from a book")
local text = [[
Mole had been working very hard all the morning. Ratty watched the river from the bank.
"Hello, Mole," said Ratty, and the river glittered. Badger lived in the Wild Wood, far from the river, and Ratty visited Badger.
Mole and Ratty rowed along the river until dusk. Toad shouted from the bank about his motorcar.
Ratty laughed; Toad was always buying a new motorcar. Badger frowned at Toad and his motorcar.
The meadow was golden and the hedgerows full of blossom. Mole loved the meadow by the river bank.
Toad sang in the meadow. Badger and Mole walked the meadow at night, and the hedgerows rustled.
They had a picnic by the hedgerows. The picnic basket was heavy. Ratty packed the picnic himself.
Killed it, said nobody, and the dead leaves blew. They were killed by nothing at all.
]]
local bw = B.bookWords(text, 10)
local got = {}
for i, e in ipairs(bw) do got[e.word] = i end
check(got.RATTY and got.TOAD and got.BADGER and got.MOLE, "names that come up again and again are kept (" .. #bw .. " words)")
check(got.RATTY < (got.MEADOW or 99) and got.TOAD < (got.MEADOW or 99), "names first, then the book's other words")
check(got.MOTORCAR and got.PICNIC and got.HEDGEROWS and got.MEADOW, "longer words seen three times or more are kept too")
check(not got.RIVER or got.RIVER > 4, "a short everyday word isn't among the first")
check(not got.KILLED and not got.DEAD and not got.HELLO and not got.WORKING, "no grim words, none seen only once or twice")
local clue
for _i, e in ipairs(bw) do if e.word == "MOTORCAR" then clue = e.clue end end
check(clue and clue:find("_____", 1, true) and not clue:upper():find("MOTORCAR", 1, true), "a word's clue is a sentence of the book with it left out: " .. tostring(clue))

-- read as a book closes
local pages_text = text
local doc_asked
local doc = {
    file = "/mnt/us/books/willows.epub",
    page = 40,
    getCurrentPage = function(self) return self.page end,
    getPageCount = function() return 300 end,
    getPageXPointer = function(_s, p) return "p" .. p end,
    getTextFromXPointers = function(_s, a, b) doc_asked = { a, b }; return pages_text end,
}
local ui = { rolling = true, document = doc, doc_props = { display_title = "The Wind in the Willows", authors = "Kenneth Grahame" } }
plugin.store.games = nil
check(B.harvest(plugin, ui, now) == 0 and plugin.store.games == nil, "the game board off: nothing is read from the book")
B.setEnabled(plugin, true)
check(B.enabled(plugin), "the board on")
local n_words = B.harvest(plugin, ui, now)
local kept = plugin.store.games.books[1]
check(n_words >= 6 and kept.title == "The Wind in the Willows" and kept.authors == "Kenneth Grahame" and kept.page == 40,
    "a book closed: its words kept, with its title and where you were (" .. n_words .. ")")
check(doc_asked[1] == "p1" and doc_asked[2] == "p41", "only the pages read are looked at, from the start up to the page you're on")
doc.page = 500
local far = { rolling = true, document = doc, doc_props = ui.doc_props }
doc.page = 45
check(B.harvest(plugin, far, now) == 0, "read again only after fifteen more pages")
doc.page = 200
B.harvest(plugin, far, now)
check(doc_asked[1] == "p80" and #plugin.store.games.books == 1, "a long way in: the last 120 pages; the same book kept once")
check(B.harvest(plugin, { rolling = false, document = doc }, now) == 0, "a PDF: nothing read")
for i = 1, 7 do
    B.harvest(plugin, { rolling = true, document = setmetatable({ file = "/b" .. i .. ".epub" }, { __index = doc }), doc_props = { title = "Book " .. i } }, now + i)
end
check(#plugin.store.games.books == B.BOOKS_MAX and plugin.store.games.books[1].title == "Book 7", "the last six books are kept, the newest first")

local bset = B.bookSet(plugin, "/mnt/us/books/willows.epub", now)
check(bset == nil, "a book no longer kept: no set")
bset = B.bookSet(plugin, nil, now)
check(bset and bset.title == "From Book 7" and bset.src.kind == "book" and bset.entries[1].clue ~= nil, "the latest book's set: its words, the ones with clues first")
local mix = B.booksSet(plugin, now)
check(mix and mix.src.kind == "books" and #mix.src.ids == 6 and #mix.entries >= 4, "your books' set: some words of each")

print("== each game on a set of its own")
plugin.store.games.set = nil
plugin.store.games.play = nil
check(B.playing(plugin, "cross") == nil and B.progress(plugin, "cross") == "none" and B.againSet(plugin, "cross", now) == nil and not B.again(plugin, "cross", now),
    "no theme chosen: the game has no set, and nothing to play again")
check(B.start(plugin, "cross", B.categorySet("space", now)) and B.playing(plugin, "cross").title == "Space" and B.progress(plugin, "cross") == "chosen"
    and B.playing(plugin, "words") == nil, "a game started on a theme: it keeps it; the other games have none of it")
B.start(plugin, "words", B.categorySet("ocean", now))
check(B.playing(plugin, "cross").title == "Space" and B.playing(plugin, "words").title == "The ocean", "two games, two themes")
do
    local sp = B.playing(plugin, "cross")
    sp.began = { cross = now }
    local how, its = B.progress(plugin, "cross")
    check(how == "started" and its == sp and B.progress(plugin, "words") == "chosen", "a game begun: started (the others aren't)")
    local before = sp.day
    B.again(plugin, "cross", now + 5)
    local np = B.playing(plugin, "cross")
    check(np.title == "Space" and np.day ~= before and B.progress(plugin, "cross") == "chosen", "the same theme again: a new puzzle, not begun")
    check(not B.start(plugin, "cross", nil) and B.playing(plugin, "cross") == np, "no set to start on: the game keeps the one it has")
    local mz = B.mazeSet(now)
    check(mz.src.kind == "maze" and #mz.entries == 0 and B.start(plugin, "maze", mz) and Pz.dayMaze(Pz.forSet(plugin, mz), 8, 10) ~= nil, "the maze: a set of its own, no words")
end

print("== today's paper as a theme")
do
    local real_edition = Pz.edition
    Pz.edition = function() return nil end
    check(B.paperSet(now) == nil, "no paper fetched: no such theme")
    Pz.edition = function()
        return { day = "2030-03-14", sections = { { items = {
            { title = "Harbour bridge reopens after winter repairs", text = "The harbour bridge reopened on Monday. Engineers replaced the cables over the winter. Ferries carried commuters while the bridge was closed." },
            { title = "Library garden wins a national prize", text = "Volunteers planted the library garden two summers ago. The judges praised its orchard and its meadow." },
        } } } }
    end
    local ps = B.paperSet(now)
    local words = {}
    for _i, e in ipairs(ps and ps.entries or {}) do words[e.word] = e.clue or false end
    check(ps and ps.title == "Today's paper" and ps.src.kind == "paper" and ps.src.id == "2030-03-14" and words.HARBOUR ~= nil and words.LIBRARY ~= nil
        and type(words.BRIDGE) == "string" and not words.BRIDGE:upper():find("BRIDGE", 1, true),
        "today's paper: a set of its headlines' and stories' words, a sentence of the paper (the word left out) for a clue")
    B.start(plugin, "scramble", ps)
    local psc = Pz.dayScramble(Pz.forSet(plugin, ps))
    local from_paper = #psc.words > 0
    for _i, e in ipairs(psc.words) do if words[e.w] == nil then from_paper = false end end
    check(from_paper, "its scramble is made of the paper's words (" .. #psc.words .. ")")
    B.start(plugin, "cross", ps)
    Pz.edition = function() return { day = "2030-03-15", sections = { { items = {
        { title = "Mountain railway opens its summit station", text = "The mountain railway opened its summit station. Walkers queued for the first carriage." } } } } } end
    local nx = B.againSet(plugin, "cross", now + 86400)
    check(nx and nx.src.id == "2030-03-15", "Today's paper again, the next day: that day's paper")
    Pz.edition = real_edition
    B.start(plugin, "cross", B.categorySet("space", now))
end

print("== the dictionary's words, and a bit of everything")
do
    local lists_ok, why = true, ""
    for _i, level in ipairs(W.LEVELS) do
        local n, last = 0, ""
        for line in io.lines(W.dictionaryPath(level)) do
            n = n + 1
            local word, clue = line:match("^([A-Z]+)\t(.+)$")
            if not word or #word < 4 or #word > 9 or #clue > 72 or word <= last or clue:upper():find(word, 1, true) then
                lists_ok = false; why = level .. " line " .. n .. ": " .. line
                break
            end
            last = word
        end
        if n < 3000 then lists_ok = false; why = level .. " has " .. n end
    end
    check(lists_ok, "both lists: 3,000 words or more, A–Z of 4–9 letters, in order, each once, a clue that doesn't give it away " .. why)
    check(W.dictionaryPath("other") == nil and W.dictionary("other", 5, function() return 1 end) == nil, "only the two lists are read")
    local d = B.dictionarySet("easy", now)
    local seen, dup = {}, false
    for _i, e in ipairs(d.entries) do
        if seen[e.word] or not e.clue then dup = true end
        seen[e.word] = true
    end
    check(d.fixed and d.src.kind == "dictionary" and d.src.id == "easy" and #d.entries == B.DICTIONARY_WORDS and not dup and d.title:find("everyday", 1, true),
        "everyday words: " .. B.DICTIONARY_WORDS .. " of them, each once, each with its definition")
    local same = B.dictionarySet("easy", now)
    local other = B.dictionarySet("easy", now + 60)
    local same_words, shared = true, 0
    for i, e in ipairs(same.entries) do if e.word ~= d.entries[i].word then same_words = false end end
    for _i, e in ipairs(other.entries) do if seen[e.word] then shared = shared + 1 end end
    check(same_words and shared < 6, "the same moment gives the same words; a minute later, others (" .. shared .. " shared)")
    local h = B.dictionarySet("hard", now)
    local in_easy = 0
    for _i, e in ipairs(h.entries) do
        for line in io.lines(W.dictionaryPath("easy")) do if line:match("^([A-Z]+)") == e.word then in_easy = in_easy + 1 end end
    end
    check(h.src.id == "hard" and h.title:find("harder", 1, true) and in_easy == 0, "harder words come from the other list")
    local dpz = Pz.forSet(plugin, d)
    local dws = Pz.dayWords(dpz)
    local dcross = Pz.dayCross(dpz)
    local clued = dcross and #dcross.words >= 4
    for _i, w in ipairs(dcross and dcross.words or {}) do if not (seen[w.word] and w.clue and w.clue ~= "") then clued = false end end
    check(#dws.words >= 6 and clued, "its word search and its crossword are made of them (" .. #dws.words .. " hidden, " .. (dcross and #dcross.words or 0) .. " across and down, every clue a definition)")
    B.start(plugin, "cross", d)
    B.again(plugin, "cross", now + 300)
    local again = B.playing(plugin, "cross")
    shared = 0
    for _i, e in ipairs(again.entries) do if seen[e.word] then shared = shared + 1 end end
    check(again.src.kind == "dictionary" and again.src.id == "easy" and shared < 6, "New puzzles: other words from the same list (" .. shared .. " shared)")
    local dir = W.dir
    W.dir = "/nonexistent"
    local none, nwhy = B.dictionarySet("easy", now)
    W.dir = dir
    check(none == nil and nwhy ~= nil and B.start(plugin, "cross", none) == false, "the list missing: no set, and the game keeps the one it has")

    local m = B.mixSet(now)
    local from = {}
    for _i, t in ipairs(W.categories()) do
        for _j, pair in ipairs(t.words) do from[pair[1]] = t.id end
    end
    local cats, n_cats, strangers = {}, 0, 0
    for _i, e in ipairs(m.entries) do
        if not from[e.word] then strangers = strangers + 1 elseif not cats[from[e.word]] then cats[from[e.word]] = true; n_cats = n_cats + 1 end
    end
    check(m.src.kind == "mix" and strangers == 0 and n_cats == #W.categories() and #m.entries >= #W.categories() * 2,
        "a bit of everything: words from every category (" .. #m.entries .. " words, " .. n_cats .. " categories)")
    B.start(plugin, "cross", m)
    B.again(plugin, "cross", now + 400)
    check(B.playing(plugin, "cross").src.kind == "mix" and B.playing(plugin, "cross").day ~= m.day, "New puzzles: another mix")
    B.start(plugin, "cross", B.categorySet("space", now))
end

print("== the AI's theme")
local q = B.aiQuestion(B.aiBooks(plugin))
check(q.text:find("Book 7", 1, true) and q.text:find("The Wind in the Willows", 1, true) and q.what == "game board theme" and q.system:find("JSON", 1, true),
    "the question names your books (the kept ones, then the history's), and asks for JSON")
check(not q.text:find("mnt", 1, true) and not q.text:find("epub", 1, true), "… by their names, not their files")
local title, entries = B.parseAI('Here you go: {"theme": "Rivers and boats", "words": [{"word": "Canoe", "clue": "A light boat"}, {"word": "paddle", "clue": "Push the water with it"},'
    .. '{"word": "Ferry", "clue": "It carries you across"}, {"word": "WEIR", "clue": "A low dam"}, {"word": "BOATHOUSE", "clue": "Where the boats are kept"},'
    .. '{"word": "bank", "clue": "The bank of the river"}, {"word": "sail boat", "clue": "Blown along"}, {"word": "Ébène", "clue": "x"}, {"word": "OAR", "clue": "Row with it"}]}')
local by = {}
for _i, e in ipairs(entries or {}) do by[e.word] = e end
check(title == "Rivers and boats" and by.CANOE and by.PADDLE and by.SAILBOAT and by.OAR and not by["ÉBÈNE"], "the answer read: the theme, its words in capitals, A–Z only")
check(by.BANK and by.BANK.clue == nil, "a clue that gives its word away is dropped")
local t1, w1 = B.parseAI("Sorry, I can't.")
local t2, w2 = B.parseAI('{"theme": "x", "words": [{"word": "ONE", "clue": "1"}]}')
check(t1 == nil and w1 == "no theme in the answer" and t2 == nil and w2 == "only 1 usable words", "no JSON, or too few words: no theme, and why")
local braces = 'I picked {ocean} for you: {"theme": "Sea life", "words": ["Whale", "OTTER", {"word": "squid"}, "Coral", "Shark", "Kelp"]}'
local bt, be = B.parseAI(braces)
check(bt == "Sea life" and be and #be == 6 and be[1].word == "WHALE" and be[1].clue == nil, "a brace in words before the JSON, and words without clues: still a theme")
check(B.aiSaid("  I'd love to help!\nWhat kind of   theme?  ") == "I'd love to help! What kind of theme?" and B.aiSaid('{"theme": "x"') == nil and B.aiSaid("") == nil
    and #B.aiSaid(string.rep("word ", 100)) <= 243, "what the AI said instead: one short paragraph (never JSON)")
local rq = B.aiRetry({ text = "Q", what = "game board theme", max_tokens = 1200 }, "only 2 usable words")
check(rq.text:find("^Q") and rq.text:find("only 2 usable words", 1, true) and rq.text:find("JSON object only", 1, true) and rq.what == "game board theme" and rq.max_tokens == 1200,
    "asked once more: the same question, with what was wrong")
local asked_set, why
B.askAI(plugin, function(s, w) asked_set, why = s, w end, now)
check(asked_set == nil and why == "no AI key" and ai.asked == nil, "no AI set up: nothing asked")
why = nil
ai.ready = true
ai.answer = '{"theme": "Old England", "words": [{"word":"MANOR","clue":"A grand country house"},{"word":"SQUIRE","clue":"A country gentleman"},{"word":"HEDGE","clue":"A wall of bushes"},'
    .. '{"word":"COTTAGE","clue":"A small country house"},{"word":"VILLAGE","clue":"Smaller than a town"},{"word":"MEADOW","clue":"A field of grass"}]}'
B.askAI(plugin, function(s, w) asked_set, why = s, w end, now)
check(asked_set and why == nil and asked_set.title == "Old England" and asked_set.src.kind == "ai" and #asked_set.entries == 6, "asked: a set of the AI's theme")
-- Generate a theme: what was typed (the owner, 2026-11-30)
check(B.wish("  ocean\n animals\t ") == "ocean animals" and B.wish("   ") == nil and B.wish(nil) == nil and #B.wish(string.rep("x", 500)) == B.WISH_MAX,
    "Generate a theme: what's typed, tidied to one line, at most " .. B.WISH_MAX .. " characters; nothing typed: nil")
local wq = B.aiQuestion(B.aiBooks(plugin), "ocean animals")
check(wq.text:find('"ocean animals"', 1, true) and not wq.text:find("Wind in the Willows", 1, true) and not wq.text:find("Books I have been reading", 1, true)
    and wq.text:find("Reply only with JSON", 1, true) and wq.text:find("14 English words", 1, true),
    "Generate a theme: the question is about what was typed (not your books), and asks for the same JSON")
local real_books = B.aiBooks
B.aiBooks = function() return {} end
ai.asked = nil
B.askAI(plugin, function(s, w) asked_set, why = s, w end, now, "  1920s Paris ")
check(asked_set and asked_set.title == "Old England" and ai.asked and ai.asked.text:find('"1920s Paris"', 1, true), "Generate a theme: asked with no books at all")
asked_set, ai.asked = nil, nil
B.askAI(plugin, function(s, w) asked_set, why = s, w end, now, " ")
check(asked_set == nil and why == "no books" and ai.asked == nil, "nothing typed and no books: nothing asked")
local old_england = ai.answer
-- an answer that isn't a theme: asked once more, saying why (the owner, 2026-12-03: "Claude didn't return a theme")
ai.n, asked_set, why = 0, nil, nil
local good = '{"theme": "Sea life", "words": ["WHALE", "OTTER", "SQUID", "CORAL", "SHARK", "KELP"]}'
ai.answer = { "Could you tell me a bit more about what you'd like?", good }
B.askAI(plugin, function(s, w) asked_set, why = s, w end, now, "sea")
check(ai.n == 2 and asked_set and asked_set.title == "Sea life" and ai.asked.text:find("couldn't be used (no theme in the answer)", 1, true),
    "not a theme: asked once more, saying why, and the second answer used")
local said
ai.n, asked_set, why = 0, nil, nil
ai.answer = { "Could you tell me more?", "I still need more detail." }
B.askAI(plugin, function(s, w, sd) asked_set, why, said = s, w, sd end, now, "sea")
check(ai.n == 2 and asked_set == nil and why == "no theme in the answer" and said == "I still need more detail.", "twice not a theme: no theme, why, and what it said")
ai.n, ai.answer = 0, nil
B.askAI(plugin, function(s, w) asked_set, why = s, w end, now, "sea")
check(ai.n == 1 and asked_set == nil and why == "no answer", "no answer at all (no Wi-Fi, a refused key): not asked again")
ai.answer = old_england
B.aiBooks = real_books

print("== history and achievements")
plugin.store.games.history, plugin.store.games.stats, plugin.store.games.unlocked = {}, {}, {}
local t1 = os.time({ year = 2030, month = 3, day = 14, hour = 3 })
local new = B.record(plugin, { kind = "cross", set = bset, began = t1 - 100, helped = false }, t1)
local ids = {}
for _i, a in ipairs(new) do ids[a.id] = true end
check(ids.first and ids.cross and ids.book and ids.unaided and ids.quick and ids.night, "a crossword from your book, alone, in under three minutes, at 3 a.m.: those achievements")
local h = plugin.store.games.history[1]
check(h.k == "cross" and h.s == "From Book 7" and h.src == "book" and h.d == 100 and not h.h, "… and in the history: what, which set, how long")
local again = B.record(plugin, { kind = "cross", set = bset, began = t1 - 100, helped = true }, t1 + 10)
check(#again == 0, "an achievement comes once")
check(plugin.store.games.stats.unaided == 1, "help taken: not unaided")
-- the whole paper: a crossword, a word search and a scramble of the same day's paper
local function paperOf(day) return { title = "Today's paper", src = { kind = "paper", id = day } } end
B.record(plugin, { kind = "words", set = paperOf("2030-03-13") }, t1 + 30)
B.record(plugin, { kind = "cross", set = paperOf("2030-03-14") }, t1 + 60)
local not_yet = B.record(plugin, { kind = "scramble", set = paperOf("2030-03-14") }, t1 + 120)
local nid = {}
for _i, a in ipairs(not_yet) do nid[a.id] = true end
local full = B.record(plugin, { kind = "words", set = paperOf("2030-03-14") }, t1 + 600)
local fid = {}
for _i, a in ipairs(full) do fid[a.id] = true end
check(not nid.paper and fid.paper and plugin.store.games.stats.paper == 1 and plugin.store.games.history[1].src == "paper"
    and plugin.store.games.history[1].s == "Today's paper", "a crossword, a scramble and a word search of one day's paper: The whole paper (another day's doesn't count toward it)")
-- streaks
local days = { ["2030-03-12"] = 1, ["2030-03-13"] = 2, ["2030-03-14"] = 1 }
check(B.streak(days, "2030-03-14") == 3 and B.streak(days, "2030-03-15") == 3 and B.streak(days, "2030-03-16") == 0, "a streak: days running, to today or yesterday")
check(B.streak({ ["2030-02-28"] = 1, ["2030-03-01"] = 1 }, "2030-03-01") == 2, "… across the month's end")
for d = 15, 20 do B.record(plugin, { kind = "maze", set = set }, os.time({ year = 2030, month = 3, day = d, hour = 12 })) end
local unlocked = select(2, B.achievements(plugin))
check(plugin.store.games.unlocked.streak7 and plugin.store.games.unlocked.streak3 and not plugin.store.games.unlocked.streak30, "seven days running: three and seven days running, not thirty")
check(unlocked >= 10 and B.achievementsText(plugin):find("unlocked", 1, true) and B.achievementsText(plugin):find("Still to do", 1, true),
    "the achievements listed: those unlocked, then the rest (" .. unlocked .. " of " .. #B.ACHIEVEMENTS .. ")")
for i = 1, 210 do B.record(plugin, { kind = "words" }, t1 + i) end
check(#plugin.store.games.history == B.HISTORY_MAX and plugin.store.games.stats.total == 222 and plugin.store.games.unlocked.hundred, "the history keeps the last 200; the count goes on")
check(B.tookText(45) == "45 s" and B.tookText(300) == "5 min" and B.tookText(3900) == "1 h 5 min" and B.tookText(200000) == "2 days" and B.tookText(nil) == nil,
    "how long, in words")

-- a puzzle finished on the puzzles' page: noted once
plugin.store.games.history = {}
local s3 = B.categorySet("music", now)
local pz3 = Pz.forSet(plugin, s3)
Pz.began(pz3, "maze")
local first_new = B.solved(pz3, "maze", now + 5)
check(#plugin.store.games.history == 1 and plugin.store.games.history[1].s == "Music" and plugin.store.games.history[1].d ~= nil and type(first_new) == "table",
    "a set's puzzle finished on its page: in the history, with its theme")
B.solved(pz3, "maze", now + 9)
check(#plugin.store.games.history == 1, "… once, however often the page says it's done")
B.solved(plugin, "words", now + 20)
check(plugin.store.games.history[1].src == "paper" and Pz.state(plugin).recorded.words, "the paper's puzzle finished from the board or the paper: in the history as the paper's")
-- the sudoku is a board game of its own, not one of the paper's cards: one finished with no set (the paper's old one) isn't the board's
local kinds_text = table.concat(Pz.BOARD_KINDS, " ")
local has_sudoku_award = false
for _i, a in ipairs(B.ACHIEVEMENTS) do if a.id == "sudoku" or a.text:lower():find("sudoku", 1, true) then has_sudoku_award = true end end
local hist_before = #plugin.store.games.history
local none = B.solved(plugin, "sudoku", now + 30)
check(kinds_text == "words cross maze" and has_sudoku_award and #B.ACHIEVEMENTS == 56
    and #none == 0 and #plugin.store.games.history == hist_before and Pz.state(plugin).recorded.sudoku,
    "three paper puzzles (no sudoku among them), 56 achievements (two each for Meowdoku, the sudoku, bingo, mosaic, mancala, word tiles, hangman, battleship, five letters, groups of four, spelling hive, letter square, pattern tiles and triangles, three for mahjong; four with friends); a sudoku with no set of the board's isn't the board's")
-- Sudoku on the board: a set of its own each game (no theme), a new puzzle each time, finished into the history
do
    local GSs = require("gzreader_gameboardscreen")
    plugin.store.games.play = type(plugin.store.games.play) == "table" and plugin.store.games.play or {}
    plugin.store.games.play.sudoku = nil
    local set = B.sudokuSet(now + 40)
    local other = B.sudokuSet(now + 41)
    check(table.concat(B.GAMES, " ") == "cross words scramble maze sudoku meowdoku" and not B.WORD_GAMES.sudoku and set.src.kind == "sudoku" and set.title == "Sudoku" and #set.entries == 0
        and B.progress(plugin, "sudoku") == "none" and GSs.standing(plugin, "sudoku") == "none" and B.kindName("sudoku") == "Sudoku",
        "the sudoku is one of the board's puzzle games, with no theme to choose; none begun")
    B.start(plugin, "sudoku", set)
    local pz = Pz.forSet(plugin, set)
    local s1 = Pz.daySudoku(pz)
    local s2 = Pz.daySudoku(Pz.forSet(plugin, other))
    local givens = select(2, s1.given:gsub("[1-9]", ""))
    local cells = {}
    for i = 1, 81 do cells[i] = tonumber(s1.given:sub(i, i)) end
    local papers = type(plugin.store.daily) == "table" and type(plugin.store.daily.puzzles) == "table" and plugin.store.daily.puzzles.sudoku or nil
    check(#s1.given == 81 and #s1.answer == 81 and s1.given ~= s2.given and givens >= 24 and givens <= 40 and Pz.sudokuCount(cells, 2) == 1
        and B.progress(plugin, "sudoku") == "chosen" and papers == nil and set.sudoku == s1,
        "a game's sudoku is made from its own set (" .. givens .. " numbers printed, one answer), another game's is another; the paper keeps none")
    local empty
    for i = 1, 81 do if s1.given:sub(i, i) == "0" then empty = i; break end end
    Pz.began(pz, "sudoku")
    check(Pz.sudokuSet(pz, empty, tonumber(s1.answer:sub(empty, empty))) and not Pz.sudokuSet(pz, s1.given:find("[1-9]"), 5) and B.progress(plugin, "sudoku") == "started"
        and GSs.standing(plugin, "sudoku") == "started", "a number written (a printed one can't be): the card says Started")
    s1.fill = s1.answer
    local hist = #plugin.store.games.history
    local new = B.solved(pz, "sudoku", now + 50)
    local h = plugin.store.games.history[1]
    local won = {}
    for _i, a in ipairs(new) do won[a.id] = true end
    check(Pz.sudokuDone(s1) and #plugin.store.games.history == hist + 1 and h.k == "sudoku" and won.sudoku and not won.sudoku5 and B.progress(plugin, "sudoku") == "done"
        and #B.solved(pz, "sudoku", now + 51) == 0 and #plugin.store.games.history == hist + 1,
        "every square right: finished, in the history (once), the Nine by nine trophy")
    local src = io.open(PLUGIN .. "/gzreader_gameboardscreen.lua"):read("*a")
    check(src:find('elseif kind == "maze" or kind == "sudoku" then', 1, true) ~= nil and src:find("Board().sudokuSet()", 1, true) ~= nil,
        "New game on the Sudoku card starts a new sudoku straight away (no theme asked)")
end
do
    local me = { store = { games = {} }, save = function() end }
    local level = require("gzreader_gamelevel")
    local cats = B.meowdokuSet(now)
    B.start(me, "sudoku", B.sudokuSet(now))
    level.set(me, "meowdoku", "easy")
    B.start(me, "meowdoku", cats)
    local page = Pz.forSet(me, cats)
    local M = require("gzreader_meowdoku")
    local board = M.game(cats)
    local i, miss = board.answer:find("C"), board.answer:find("%.")
    check(cats.level=="easy" and board.n==6 and #board.regions==36 and level.of(me,"sudoku")=="normal",
        "Meowdoku has its own level and connected regions")
    M.move(board,"mark",i)
    check(board.fill:sub(i,i)=="x" and board.lives==3, "mark a square without losing a fish")
    M.move(board,"cat",miss)
    check(board.lives==2 and not M.move(board,"cat",miss), "a miss costs one fish, the cross stays")
    M.reset(board)
    M.move(board,"cat",i)
    check(board.score==25 and board.lives==3 and board.fill:sub(i+6,i+6)=="X"
        and board.fill:sub(i<6 and i+7 or i+5,i<6 and i+7 or i+5)=="X", "find a cat, block its column and corners")
    M.move(board,"hint")
    check(board.hints==1 and board.score==25, "a revealed cat gives no points")
    Pz.began(page,"meowdoku")
    for j=1,36 do if board.answer:sub(j,j)=="C" then M.move(board,"cat",j) end end
    B.solved(page,"meowdoku",now+300)
    check(B.progress(me,"meowdoku")=="done" and B.progress(me,"sudoku")=="chosen" and me.store.games.unlocked.meowdoku
        and me.store.games.history[1].k=="meowdoku", "Cat sitter and its own game in history, Sudoku untouched")
    local next_set = B.meowdokuSet(now+310)
    B.start(me, "meowdoku", next_set)
    check(M.game(next_set).stage==2 and M.game(next_set).score==125, "level and score carry over to the next board")
end
local GS = require("gzreader_gameboardscreen")
do
    local t = GS.noThemeText("Claude", "no theme in the answer", "What kind of theme would you like?", "sea")
    check(t:find("Claude didn't send a theme: no theme in the answer", 1, true) and t:find("It said: What kind of theme would you like?", 1, true) and t:find("Try again", 1, true),
        "no theme: why, what the AI said instead, and to try again")
    check(not GS.noThemeText("Claude", "no answer").find(GS.noThemeText("Claude", "no answer"), "It said", 1, true)
        and GS.noThemeText("Claude", "no books"):find("No books to find a theme in", 1, true), "nothing said: no \"It said\"; no books: says so")
end
do
    -- how each game stands, and what its card says
    plugin.store.games.play = nil
    plugin.store.games.bingo, plugin.store.games.mosaic, plugin.store.games.mancala, plugin.store.games.wordtiles = nil, nil, nil, nil
    plugin.store.games.mahjong, plugin.store.games.hangman, plugin.store.games.battleship = nil, nil, nil
    plugin.store.games.wordguess, plugin.store.games.groups = nil, nil
    plugin.store.games.hive, plugin.store.games.square = nil, nil
    plugin.store.games.pattern, plugin.store.games.triangles = nil, nil
    local stand = {}
    for _i, k in ipairs(GS.GAMES) do stand[#stand + 1] = GS.standing(plugin, k) end
    -- The hub referees the games listed in gzreader_tablegames.lua.
    check(table.concat(GS.GAMES, " ") == "cross words scramble maze sudoku meowdoku bingo mosaic mancala wordtiles mahjong hangman battleship wordguess groups hive square pattern triangles fivedice fourinarow categoryrush dotsandboxes checkers propertylane crazyeights gofish rummy sharedhive wordrace wordcoop sharedcross crossrace mahjongturns lastcard propertysets tripoly"
        and table.concat(stand, " ") == string.rep("none ", 36) .. "none"
        and GS.inPlay(plugin) == 0 and GS.COLUMNS == 3, "the board's 37 games; none begun")
    plugin.store.games.pattern, plugin.store.games.triangles = nil, nil
    -- the games are shown a kind at a time, under four tabs
    local t1, n1 = GS.inTab(1)
    local t2, n2 = GS.inTab(2)
    local t3, n3 = GS.inTab(3)
    check(#GS.TABS == 4 and GS.TABS[4].id == "cards" and GS.TABS[1].id == "words" and GS.TABS[2].id == "puzzles" and GS.TABS[3].id == "tables" and n1 == 1 and n2 == 2 and n3 == 3
        and table.concat(t1, " ") == "cross words scramble wordtiles hangman wordguess groups hive square"
        and table.concat(t2, " ") == "maze sudoku meowdoku mosaic mahjong pattern triangles" and table.concat(t3, " ") == "bingo mancala battleship fivedice fourinarow categoryrush dotsandboxes checkers propertylane"
        and table.concat(GS.inTab(4), " ") == "crazyeights gofish rummy lastcard propertysets tripoly",
        "four tabs: nine word games, seven puzzles, nine table games, six card games, each in the board's order")
    local every, twice = 0, false
    local seen_kind = {}
    for n = 1, #GS.TABS do
        for _i, k in ipairs(GS.inTab(n)) do
            every = every + 1
            if seen_kind[k] then twice = true end
            seen_kind[k] = true
        end
    end
    for puzzle, modes in pairs(GS.MODES) do
        for _, mode in ipairs(modes) do
            check(seen_kind[puzzle] and not seen_kind[mode] and GS.tabOf(puzzle) == GS.tabOf(mode), mode .. " shares its puzzle card")
            seen_kind[mode], every = true, every + 1
        end
    end
    local tabbed = true
    for _i, k in ipairs(GS.GAMES) do if not GS.TAB_OF[k] or not seen_kind[k] then tabbed = false end end
    check(every == #GS.GAMES and not twice and tabbed, "every game is under one tab, and only one")
    check(select(2, GS.inTab(9)) == 4 and select(2, GS.inTab(0)) == 1 and select(2, GS.inTab("x")) == 1 and GS.inTab(9)[1] == "crazyeights", "a tab that isn't there: the nearest one")
    check(GS.tabOf("cross") == 1 and GS.tabOf("square") == 1 and GS.tabOf("triangles") == 2 and GS.tabOf("battleship") == 3 and GS.tabOf("nope") == nil
        and GS.mostInTab() == 9, "the tab each game is under; the fullest tab has nine")
    local all_games = GS.GAMES
    GS.GAMES = { "cross", "newgame" }
    local unknown = GS.tabOf("newgame") == 1 and #GS.inTab(1) == 2 and #GS.inTab(2) == 0 and GS.mostInTab() == 2
    GS.GAMES = all_games
    check(unknown, "a game with no tab named goes under the first")
    check(#GS.going(plugin) == 0, "nothing going: Keep playing has nothing to show")
    -- the footer's tiles
    local two, three = GS.footParts(560, false, 8), GS.footParts(560, true, 8)
    check(two.friends == nil and two.trophies.x == 0 and two.week.x == two.trophies.w + 8 and two.week.x + two.week.w == 560 and two.trophies.w > two.week.w,
        "the footer without a hub: Trophies and This week fill the width")
    check(three.friends and three.week.x == three.trophies.w + 8 and three.friends.x == three.week.x + three.week.w + 8 and three.friends.x + three.friends.w == 560
        and three.trophies.w > three.week.w and three.friends.w >= 150, "the footer on a hub: Trophies, This week and Friends, none over another")
    check(GS.TABLES.hive[1] == "gzreader_hive" and GS.TABLES.hive[2] == "gzreader_hivescreen" and GS.TABLES.square[1] == "gzreader_lettersquare"
        and GS.TABLES.square[2] == "gzreader_lettersquarescreen" and GS.gameName("hive") == "Spelling Hive" and B.kindName("square") == "Letter Square"
        and GS.HUB_GAMES.hive == nil and GS.aloneText("square") == "New game", "Spelling Hive and Letter Square: table games of their own (on your own)")
    check(GS.TABLES.pattern[1] == "gzreader_patterntiles" and GS.TABLES.pattern[2] == "gzreader_patterntilesscreen" and GS.TABLES.triangles[1] == "gzreader_triangles"
        and GS.TABLES.triangles[2] == "gzreader_trianglesscreen" and GS.gameName("pattern") == "Pattern Tiles" and B.kindName("triangles") == "Triangles"
        and GS.HUB_GAMES.pattern == nil and GS.aloneText("triangles") == "New game", "Pattern Tiles and Triangles: table games of their own (on your own)")
    check(GS.TABLES.wordguess[2] == "gzreader_wordguessscreen" and GS.TABLES.groups[1] == "gzreader_groups" and GS.gameName("wordguess") == "Five Letters"
        and B.kindName("groups") == "Groups of Four" and GS.HUB_GAMES.groups == nil and GS.aloneText("groups") == "New game",
        "Five Letters and Groups of Four: table games of their own (Groups of Four on your own)")
    check(GS.HUB_GAMES.wordguess.room == "gzreader_wordguessroom" and GS.HUB_GAMES.wordguess.screen == "gzreader_wordguessscreen"
        and GS.aloneText("wordguess") == "New game on my own" and GS.aloneLabel("wordguess") == "On my own",
        "Five Letters: on your own, or with someone on the hub (head to head)")
    check(GS.TABLES.hangman[1] == "gzreader_hangman" and GS.TABLES.battleship[2] == "gzreader_battleshipscreen" and GS.gameName("hangman") == "Hangman"
        and B.kindName("battleship") == "Battleship" and GS.HUB_GAMES.hangman.room == "gzreader_hangmanroom" and GS.HUB_GAMES.battleship.room == "gzreader_battleshiproom"
        and GS.aloneText("battleship") == "New game vs computer" and GS.aloneText("hangman") == "New game on my own",
        "Hangman and Battleship: table games of their own, each with a room on the hub")
    check(GS.TABLES.mahjong[1] == "gzreader_mahjong" and GS.gameName("mahjong") == "Mahjong" and B.kindName("mahjong") == "Mahjong", "Mahjong: a table game of its own")
    local won = GS.wonNewestFirst({ { a = { id = "a" }, at = 10 }, { a = { id = "b" } }, { a = { id = "c" }, at = 30 }, { a = { id = "d" }, at = 20 } })
    check(#won == 3 and won[1].a.id == "c" and won[2].a.id == "d" and won[3].a.id == "a", "the trophies on its shelf: the ones won, the newest first")
    local bsrc = assert(io.open(PLUGIN .. "/gzreader_gameboardscreen.lua", "rb")):read("*a")
    check(bsrc:find('_("KEEP PLAYING")', 1, true) and bsrc:find('foot = "trophies"', 1, true) and bsrc:find('foot = "week"', 1, true) and bsrc:find('foot = "friends"', 1, true)
        and not bsrc:find("Trophy cabinet", 1, true) and not bsrc:find('_("Score card")', 1, true) and not bsrc:find("page %1 of %2", 1, true),
        "the board: Keep playing, tabs, and a footer of Trophies, This week and Friends (no pages, no separate cabinet and score card)")
    local sp = B.categorySet("space", now)
    B.start(plugin, "cross", sp)
    local how, theme = GS.standing(plugin, "cross")
    check(how == "chosen" and theme == "Space" and GS.cardNote(how, theme) == "Space", "a theme chosen: the card names it")
    sp.began = { cross = now }
    how, theme = GS.standing(plugin, "cross")
    check(how == "started" and GS.cardNote(how, theme) == "Space · started" and GS.inPlay(plugin) == 1 and #GS.going(plugin) == 1 and GS.going(plugin)[1] == "cross",
        "begun: Space · started; one game going, and it's the one Keep playing shows")
    local oc = B.categorySet("ocean", now)
    oc.began = { words = now }
    oc.words = { found = "1 2", of = 2 }
    B.start(plugin, "words", oc)
    how, theme = GS.standing(plugin, "words")
    check(how == "done" and GS.cardNote(how, theme) == "The ocean · done" and GS.inPlay(plugin) == 1, "finished: The ocean · done (it isn't going any more)")
    local mz = B.mazeSet(now)
    mz.began = { maze = now }
    B.start(plugin, "maze", mz)
    local mhow, mtheme = GS.standing(plugin, "maze")
    check(mhow == "started" and mtheme == nil and GS.cardNote(mhow, mtheme) == "Started", "the maze has no theme: Started")
    check(GS.cardMark("started") == "open" and GS.cardMark("done") == nil and GS.cardMark("chosen") == nil and GS.cardMark("none") == nil,
        "a card's mark: a game going has one; a finished game, and one not begun, have none")
    local mark = GS.playMark(20)
    local widest, top, bottom = 0, mark[1], mark[#mark]
    for _i, r in ipairs(mark) do if r.w > widest then widest = r.w end end
    check(#mark >= 15 and top.w < widest and bottom.w < widest and top.y == -bottom.y and mark[math.ceil(#mark / 2)].w == widest and mark[1].x == mark[#mark].x,
        "the play mark: a triangle pointing right (widest in the middle, the same above and below)")
    local gsrc = io.open(PLUGIN .. "/gzreader_gameboardscreen.lua"):read("*a")
    check(gsrc:find('self:glyph("\\u{2713}"', 1, true) == nil and gsrc:find("a ringed tick", 1, true) == nil and gsrc:find('Screen_.cardMark(c.how) == "open"', 1, true) ~= nil, "the board draws no tick on a finished game's card")
    -- the themes asked for
    local real_edition = Pz.edition
    Pz.edition = function() return nil end
    local rows = GS.themeChoices(plugin, "scramble")
    check(rows[1].enabled == false and rows[1].text:find("Today's paper", 1, true) == 1, "a word game never played: today's paper first (no paper fetched: it says so, and can't be chosen)")
    rows = GS.themeChoices(plugin, "cross")
    local texts = {}
    for _i, r in ipairs(rows) do texts[#texts + 1] = r.text end
    local all = table.concat(texts, "|")
    check(rows[1].text == "Again: Space" and rows[1].set().title == "Space" and rows[2].text:find("Today's paper", 1, true) == 1
        and all:find("A category…", 1, true) and all:find("The dictionary…", 1, true) and all:find("This season", 1, true),
        "a game played before: its theme again first, then today's paper, your books, the season, a category, the dictionary, the AI")
    check(all:find("Generate a theme with AI", 1, true) and not all:find("theme your books share", 1, true), "…the AI's row: Generate a theme with AI")
    -- its box: what was asked last time; Generate asks for it and starts the game on it
    local UIM = require("ui/uimanager")
    local shown, box, infos = {}, nil, {}
    UIM.show = function(_s, w) shown[#shown + 1] = w end
    UIM.close = function() end
    package.loaded["ui/widget/inputdialog"] = { new = function(_s, o)
        o.onShowKeyboard = function() end
        o.getInputText = function() return o.typed or o.input end
        box = o
        return o
    end }
    package.loaded["ui/widget/infomessage"] = { new = function(_s, o) infos[#infos + 1] = o.text; return o end }
    local kept_games = dkjson.decode(dkjson.encode(plugin.store.games))
    ai.ready = true
    B.store(plugin).ai_wish = "trains"
    GS.askWish(plugin, "cross", function() infos[#infos + 1] = "after" end)
    check(box and box.title == "Generate a theme" and box.input == "trains" and box.description:find("Leave it empty", 1, true),
        "Generate a theme: a box to type the theme in, with what was asked last time")
    box.typed = "  things in a kitchen "
    ai.asked = nil
    for _i, b in ipairs(box.buttons[1]) do if b.text == "Generate" then b.callback() end end
    check(ai.asked and ai.asked.text:find('"things in a kitchen"', 1, true) and B.store(plugin).ai_wish == "things in a kitchen"
        and B.playing(plugin, "cross").title == "Old England" and infos[1]:find("things in a kitchen", 1, true) and infos[#infos] == "after",
        "Generate: the AI asked for that theme; the crossword starts on it; it's kept for next time")
    plugin.store.games = kept_games
    UIM.show, UIM.close = nil, nil
    package.loaded["ui/widget/inputdialog"], package.loaded["ui/widget/infomessage"] = nil, nil
    Pz.edition = real_edition
    local lid = GS.lidLines(plugin)
    check(lid[1] == "2 games going" and lid[2]:find("finished", 1, true) and lid[3]:find("/56", 1, true), "the box's lid: games going, puzzles finished, achievements")
    -- a game's card pressed: one menu (Continue, Your online games, Theme…, New game with friends…, Open game, New game vs computer, Cancel)
    local UIM = package.loaded["ui/uimanager"]
    local saved = { show = UIM.show, close = UIM.close, bd = package.loaded["ui/widget/buttondialog"], hg = package.loaded["gzreader_hubgames"],
        room = package.loaded["gzreader_mancalaroom"], pzs = package.loaded["gzreader_puzzlescreen"] }
    local menu
    UIM.show, UIM.close = function() end, function() end
    package.loaded["ui/widget/buttondialog"] = { new = function(_s, o) menu = o; return o end }
    package.loaded["gzreader_puzzlescreen"] = { tabLabel = function(k) return ({ cross = "Crossword", maze = "Maze", words = "Word search" })[k] or k end }
    local joined, kept, chose = false, nil, nil
    package.loaded["gzreader_hubgames"] = { available = function() return joined end, guest = function() return nil end, setGuest = function() end }
    package.loaded["gzreader_mancalaroom"] = { kept = function() return kept end, choose = function(_p, on_room) chose = on_room end, open = function() end }
    local calls = {}
    local page = {
        continue = function(_s, k) calls[#calls + 1] = "continue " .. k end,
        newGame = function(_s, k, same) calls[#calls + 1] = "new " .. k .. (same and " same" or "") end,
        pickTheme = function(_s, k) calls[#calls + 1] = "theme " .. k end,
        rebuild = function() end,
    }
    local function rows() local t = {}; for _i, r in ipairs(menu.buttons) do t[#t + 1] = r[1].text end; return table.concat(t, " | ") end
    local function press(text) for _i, r in ipairs(menu.buttons) do if r[1].text == text then r[1].callback(); return true end end end
    GS.cardMenu(plugin, "cross", page)
    check(rows() == "Continue | Theme: Space… | Difficulty: Normal… | Co-op Crossword | Crossword Race | New game | Cancel" and menu.title == "Crossword · Space\nYou have a game going.",
        "a word game going: Continue, its theme (to choose another), how hard, a new game, Cancel (" .. rows() .. ")")
    press("Continue"); GS.cardMenu(plugin, "cross", page); press("Theme: Space…"); GS.cardMenu(plugin, "cross", page); press("New game")
    check(table.concat(calls, ", ") == "continue cross, theme cross, new cross same", "Continue goes on; Theme… asks for one; New game plays its theme again")
    GS.cardMenu(plugin, "words", page)
    check(rows() == "Theme: The ocean… | Difficulty: Normal… | Co-op Word Search | Word Search Race | New game | Cancel" and menu.title == "Word search · The ocean", "a word game finished: no Continue, its theme still offered")
    GS.cardMenu(plugin, "maze", page)
    check(rows() == "Continue | Difficulty: Normal… | Race the computer (1:30) | New game | Cancel", "the maze: no theme, a difficulty")
    GS.cardMenu(plugin, "lastcard", page)
    check(rows() == "Theme: Harbour… | Against the computer | Cancel" and menu.buttons[2][1].id == "computer",
        "Last Card has a preset and a dedicated computer tile")
    press("Theme: Harbour…")
    press("Garden")
    local body = { kind = "lastcard", setup = { seats = 2 } }
    require("gzreader_tablethemes").apply(plugin, body)
    check(menu.buttons[1][1].text == "Theme: Garden…" and body.setup.theme == "Garden" and body.setup.seats == 2,
        "a theme chosen in the menu follows a new room")
    GS.cardMenu(plugin, "propertysets", page)
    check(menu.buttons[1][1].text == "Theme: Harbour…", "table themes are kept separately")
    GS.cardMenu(plugin, "battleship", page)
    check(menu.buttons[1][1].id == "computer", "Battleship also gets the computer tile")
    GS.cardMenu(plugin, "mancala", page)
    check(rows() == "New game vs computer | Cancel" and menu.title == "Mancala", "Mancala not begun, not on a hub: New game vs computer, Cancel")
    GS.cardMenu(plugin, "bingo", page)
    check(rows() == "Against the computer | New game on my own | Cancel", "Bingo on your own: New game on my own")
    joined, kept = true, { id = 7 }
    plugin.store.games.mancala = nil
    local Ma = require("gzreader_mancala")
    local _st, g = Ma.state(plugin)
    Ma.play(plugin, Ma.moves(g)[1])
    GS.cardMenu(plugin, "mancala", page)
    check(rows() == "Continue | Your online games | Leaderboard | New game with friends… | Open game (anyone on your hub can join) | Hand this Kindle to a friend… | New game vs computer | Cancel",
        "Mancala going, on a hub: Continue, Your online games, New game with friends, an open game, a friend, New game vs computer, Cancel (" .. rows() .. ")")
    plugin.store.hub = { games = { your_turn = 2, invites = 1 } }
    GS.cardMenu(plugin, "mancala", page)
    check(rows():find("Your online games (3 waiting on you)", 1, true) ~= nil, "Your online games says how many wait on you (your turn and invites, from the last check-in)")
    plugin.store.hub = nil
    press("Open game (anyone on your hub can join)")
    check(type(chose) == "function", "an open game: the hub's rooms to choose from")
    GS.cardMenu(plugin, "cross", page)
    check(rows() == "Continue | Theme: Space… | Difficulty: Normal… | Co-op Crossword | Crossword Race | Challenge friends… | Your challenges | Leaderboard | New game | Cancel",
        "a puzzle on a hub: Challenge friends…, Your challenges, Leaderboard (" .. rows() .. ")")
    for puzzle, modes in pairs(GS.MODES) do
        for _, mode in ipairs(modes) do
            local opened
            function page:play(k) opened = k end
            GS.cardMenu(plugin, puzzle, page)
            press(GS.gameName(mode))
            check(opened == mode, puzzle .. " opens " .. mode)
        end
    end
    GS.cardMenu(plugin, "words", page)
    check(rows():find("Co-op Word Search | Word Search Race | Challenge friends…", 1, true) and not rows():find("computer"),
        "Word search offers team, race and challenge without the computer trial")
    GS.cardMenu(plugin, "sharedcross", page)
    check(rows():find("With the computer", 1, true) and not rows():find("Against the computer", 1, true), "Crossword co-op offers teammates")
    GS.cardMenu(plugin, "crossrace", page)
    check(rows():find("Against the computer", 1, true) and not rows():find("With the computer", 1, true), "Crossword Race offers opponents")
    GS.cardMenu(plugin, "wordcoop", page)
    check(rows():find("With the computer", 1, true) and not rows():find("Against the computer", 1, true)
        and rows():find("New game with friends", 1, true), "Co-op offers teammates on and off the hub")
    GS.cardMenu(plugin, "wordrace", page)
    check(rows():find("Against the computer", 1, true) and not rows():find("With the computer", 1, true),
        "Race keeps its computer opponent")
    local grouped = GS.notices({ invites = { {kind="wordcoop"} }, yours = { {kind="wordrace"} } })
    check(grouped.badges.words == "Invite + turn" and grouped.names == "Co-op Word Search",
        "co-op invites and race turns share one Word search badge")
    GS.cardMenu(plugin, "mahjong", page)
    check(rows():find("Challenge friends…", 1, true) ~= nil and rows():find("New game with friends", 1, true) == nil, "Mahjong keeps its separate challenge option")
    GS.cardMenu(plugin, "sudoku", page)
    check(rows():find("Challenge friends…", 1, true) ~= nil and rows():find("Your challenges", 1, true) ~= nil, "the Sudoku on a hub: Challenge friends… (" .. rows() .. ")")
    -- the board's own games on a hub: a challenge each; Five Letters also has the hub's word of the day
    GS.cardMenu(plugin, "wordguess", page)
    check(rows():find("Challenge friends…", 1, true) ~= nil and rows():find("Today's word (everyone on your hub)", 1, true) ~= nil,
        "Five Letters on a hub: Challenge friends…, Today's word (" .. rows() .. ")")
    do
        local all = true
        for _i, kind in ipairs({ "groups", "hive", "square", "pattern", "triangles" }) do
            GS.cardMenu(plugin, kind, page)
            if not rows():find("Challenge friends…", 1, true) or rows():find("Today's word", 1, true) then all = false end
        end
        check(all, "Groups of Four, Spelling Hive, Letter Square, Pattern Tiles, Triangles: a challenge each, no word of the day")
    end
    joined = false
    GS.cardMenu(plugin, "wordguess", page)
    check(rows():find("Challenge friends…", 1, true) == nil and rows():find("Today's word", 1, true) == nil, "not on a hub: neither")
    joined = true
    UIM.show, UIM.close = saved.show, saved.close
    package.loaded["ui/widget/buttondialog"], package.loaded["gzreader_hubgames"] = saved.bd, saved.hg
    package.loaded["gzreader_mancalaroom"], package.loaded["gzreader_puzzlescreen"] = saved.room, saved.pzs
end

print("== challenges and the leaderboard")
do
    local saved_hg = package.loaded["gzreader_hubgames"]
    local UIM = package.loaded["ui/uimanager"]
    local saved_show = UIM.show
    local shown = {}
    UIM.show = function(_s, w) shown[#shown + 1] = w end
    local saved_im, saved_tv = package.loaded["ui/widget/infomessage"], package.loaded["ui/widget/textviewer"]
    package.loaded["ui/widget/infomessage"] = { new = function(_s, o) return o end }
    package.loaded["ui/widget/textviewer"] = { new = function(_s, o) return o end }
    local names = { [1] = "Will", [2] = "Maya", [3] = "Sam" }
    local requests = {}
    local answer = {}
    local fake = {
        name = function(id) return names[tonumber(id)] or "Someone" end,
        namesOf = function(ids, except)
            local l = {}
            for _i, id in ipairs(ids or {}) do if id ~= except then l[#l + 1] = names[id] end end
            if #l <= 1 then return l[1] or "" end
            return table.concat(l, ", ", 1, #l - 1) .. " and " .. l[#l]
        end,
        whyText = function(why) return "why: " .. tostring(why) end,
        roomStore = function(p) return B.store(p) end,
        request = function(_p, method, path, body, cb)
            requests[#requests + 1] = { method = method, path = path, body = body }
            local a = answer[path] or { 200, {} }
            cb(a[1], a[2])
        end,
    }
    package.loaded["gzreader_hubgames"] = fake
    package.loaded["gzreader_challenge"] = nil
    local Ch = require("gzreader_challenge")
    local saved_games = plugin.store.games
    plugin.store.games = { enabled = true, play = {} }
    -- what makes the puzzle: a word game needs its theme; the same spec makes the same puzzle everywhere
    check(select(2, Ch.spec(plugin, "words", 100, 1)) == "no_theme", "a word game with no theme yet: choose one first")
    local set = B.makeSet({ kind = "category", id = "animals" }, "Animals", {
        { word = "OTTER", clue = "River swimmer" }, { word = "BADGER", clue = string.rep("long clue ", 30) }, { word = "HERON" }, { word = "STOAT" },
        { word = "VOLE" }, { word = "WEASEL" }, { word = "MOLE" }, { word = "HARE" }, { word = "TOAD" } }, 100)
    B.start(plugin, "words", set)
    local spec = Ch.spec(plugin, "words", 100, 1)
    check(spec.seed == "100:1" and spec.title == "Animals" and #spec.entries == 9 and #spec.entries[2].clue <= Ch.CLUE + 3 or #spec.entries[1].clue <= Ch.CLUE + 3,
        "a word game's challenge: its words and clues (clues cut short), a seed")
    local setup = Ch.setup("words", spec, 2)
    check(setup.game == "words" and setup.v == Ch.V and setup.seats == 3 and setup.title == "Animals", "the hub's setup: which game, its spec, how it's made, seats for everyone asked")
    local a1, a2 = Ch.make(9, setup), Ch.make(9, setup)
    local P = require("gzreader_puzzles")
    local ws1 = P.dayWords(P.forSet(plugin, a1.set))
    local ws2 = P.dayWords(P.forSet(plugin, a2.set))
    check(a1.set.challenge == 9 and a1.set.src.kind == "challenge" and type(ws1) == "table" and type(ws1.grid) == "string" and ws1.grid == ws2.grid,
        "the same spec, the same word search on every Kindle")
    for _, puzzle in ipairs(Ch.ORDER) do check(Ch.PACE[puzzle] > 0, puzzle .. " offers a computer time") end
    local practice = Ch.mine(plugin, {id=-4, setup=Ch.setup("maze", Ch.spec(plugin,"maze"),1)})
    check(practice and practice.set.challenge == -4 and not Ch.store(plugin)["-4"], "computer race is offline and separate")
    local mz = Ch.make(4, Ch.setup("maze", Ch.spec(plugin, "maze", 100, 2), 1))
    check(mz.set.maze_size.cols == Ch.MAZE.cols and mz.set.maze_size.rows == Ch.MAZE.rows, "a maze's challenge: the same size on every screen")
    local mjs = Ch.spec(plugin, "mahjong", 100, 3)
    local m1, m2 = Ch.make(5, Ch.setup("mahjong", mjs, 1)), Ch.make(5, Ch.setup("mahjong", mjs, 1))
    local same = #m1.mj.tiles == #m2.mj.tiles
    for i, t in ipairs(m1.mj.tiles) do if t.s ~= m2.mj.tiles[i].s or t.n ~= m2.mj.tiles[i].n then same = false end end
    check(same and #m1.mj.tiles > 0 and m1.mj.plan ~= nil, "Mahjong's challenge: the same deal from the same seed")
    -- a sudoku as a challenge (the owner, 2026-12-21)
    local su = Ch.setup("sudoku", Ch.spec(plugin, "sudoku", 100, 5), 1)
    local s1, s2 = Ch.make(6, su), Ch.make(6, su)
    local sd1, sd2 = P.daySudoku(P.forSet(plugin, s1.set)), P.daySudoku(P.forSet(plugin, s2.set))
    local printed = select(2, sd1.given:gsub("[1-9]", ""))
    check(Ch.GAMES.sudoku and su.v == 2 and su.title == "Sudoku" and s1.set.kinds[1] == "sudoku" and s1.set.challenge == 6 and sd1.given == sd2.given
        and sd1.answer == sd2.answer and s1.set.level == nil and printed >= 30 and printed <= 40,
        "a sudoku's challenge: the same one on every Kindle, Normal (" .. printed .. " printed)")
    local other_su = P.daySudoku(P.forSet(plugin, Ch.make(7, Ch.setup("sudoku", Ch.spec(plugin, "sudoku", 100, 6), 1)).set))
    check(other_su.given ~= sd1.given, "…and another seed, another sudoku")
    check(select(2, Ch.make(1, { game = "sudoku", spec = { seed = "x" }, v = 1 })) == "rules_older"
        and select(2, Ch.make(1, { game = "a-game-not-here", spec = {}, v = 2 })) == "rules_newer"
        and Ch.new({ id = 3, setup = { game = "sudoku", v = 2 } }, 1).id == 3
        and select(2, Ch.new({ id = 3, setup = { game = "sudoku", v = 3 } }, 1)) == "rules_newer"
        and Ch.setup("maze", Ch.spec(plugin, "maze", 100, 2), 1).v == 1,
        "the sudoku's challenge carries v 2 (a GZreader from before it says update); the others stay as they were; a puzzle only a newer GZreader has: update")
    do
        -- finished on the puzzles' page: the time, and Check as a help, to the hub
        local sgame = { id = 14, setup = su, players = { 1, 2 }, invited = {}, state = "playing" }
        local sk = Ch.mine(plugin, sgame)
        answer["/api/v1/games/14/events"] = { 200, { seq = 3, state = "playing" } }
        sk.set.began = { sudoku = os.time() - 300 }
        sk.set.helped = { sudoku = true }
        Ch.solved(plugin, sk.set, "sudoku")
        local sreq = requests[#requests]
        check(sk.kind == "sudoku" and sreq.path == "/api/v1/games/14/events" and sreq.body.kind == "result" and sreq.body.body.done
            and math.abs(sreq.body.body.d - 300) <= 1 and sreq.body.body.h == 1 and sk.sent, "a challenge's sudoku solved: the time to the hub, Check as a help")
    end
    check(select(2, Ch.make(1, { game = "words", spec = spec, v = Ch.V + 1 })) == "rules_newer" and select(2, Ch.make(1, { game = "bingo", spec = {} })) == "bad",
        "made by a newer GZreader: update; not a puzzle: no")
    -- finishing: the result kept, sent, and said
    local game = { id = 9, setup = setup, players = { 1, 2, 3 }, invited = {}, state = "playing" }
    local kept = Ch.mine(plugin, game)
    check(kept and kept.kind == "words" and Ch.mine(plugin, game) == kept, "kept on this Kindle, made once")
    answer["/api/v1/games/9/events"] = { 200, { seq = 5, state = "playing" } }
    kept.set.began = { words = os.time() - 125 }
    kept.set.helped = { words = true }
    Ch.solved(plugin, kept.set, "words")
    local req = requests[#requests]
    check(req.path == "/api/v1/games/9/events" and req.body.kind == "result" and req.body.body.done and math.abs(req.body.body.d - 125) <= 1 and req.body.body.h == 1 and kept.sent,
        "a challenge's puzzle finished: your time and help to the hub")
    check(shown[#shown].text:find("You'll see who won", 1, true) ~= nil, "…and it says so")
    -- the hub couldn't be reached: kept, and sent with the next fetch
    local game2 = { id = 10, setup = Ch.setup("maze", Ch.spec(plugin, "maze", 100, 4), 1), players = { 1, 2 }, invited = {}, state = "playing" }
    local k2 = Ch.mine(plugin, game2)
    answer["/api/v1/games/10/events"] = { nil, "unreachable" }
    Ch.finish(plugin, 10, 61, 0)
    check(k2.result and not k2.sent and shown[#shown].text:find("1:01", 1, true) ~= nil, "not reached: kept, your time said")
    answer["/api/v1/games/10/events"] = { 200, { seq = 2, state = "over" } }
    answer["/api/v1/games/10"] = { 200, { me = 1, game = { id = 10, setup = game2.setup, players = { 1, 2 }, invited = {}, state = "over",
        result = { winner = 2, ranking = { { who = 2, done = true, d = 50, h = 0, place = 1 }, { who = 1, done = true, d = 61, h = 0, place = 2 } } } } } }
    answer["/api/v1/games/10/events?after=0"] = { 200, { events = {} } }
    Ch.flush(plugin)
    check(k2.sent, "sent with the next look at your games")
    Ch.showResults(plugin, 10)
    check(shown[#shown].text:find("1.  Maya · 0:50", 1, true) and shown[#shown].text:find("2.  You · 1:01", 1, true) and shown[#shown].text:find("Maya won.", 1, true),
        "the results: the hub's ranking, who won (" .. tostring(shown[#shown].text) .. ")")
    -- results so far, from the events
    local rows, waiting = Ch.standings({ players = { 1, 2, 3 }, invited = { 4 } }, {
        { by = 2, kind = "result", body = { done = true, d = 90, h = 1 } }, { by = 1, kind = "result", body = { done = true, d = 100, h = 0 } },
        { by = 2, kind = "result", body = { done = true, d = 10 } } })
    check(#rows == 2 and rows[1].who == 1 and rows[2].who == 2 and rows[2].place == 2 and table.concat(waiting, ",") == "3,4",
        "results so far: 100 s beats 90 s with a help (120); one each; who's still to finish")
    check(Ch.rowText({ who = 2, done = true, d = 3725, h = 2, place = 1 }, 1) == "1.  Maya · 1:02:05 · 2 helps" and Ch.rowText({ who = 1, done = false, place = 3 }, 1) == "3.  You · didn't finish",
        "a standing in words")
    do
        -- a challenge closed (the hub's Games page, or Close game in Your challenges): over as it stood, nobody's
        local ev = { { by = 2, kind = "result", body = { done = true, d = 90, h = 0 } } }
        local shut_text = Ch.resultsText({ players = { 1, 2, 3 }, invited = {}, state = "over", result = { closed = true, by = 1 } }, ev, 1)
        local going_text = Ch.resultsText({ players = { 1, 2, 3 }, invited = {}, state = "playing" }, ev, 1)
        check(shut_text:find("1.  Maya · 1:30", 1, true) and shut_text:find("This challenge was closed on the hub. Nobody wins.", 1, true) and not shut_text:find("Still to finish", 1, true)
            and not shut_text:find("won", 1, true) and going_text:find("Still to finish: Will and Sam", 1, true) and not going_text:find("closed", 1, true),
            "a closed challenge's results: the times that were in, that it was closed, and nobody still to finish")
    end
    -- the board's own games as challenges (dealt from the seed), and today's word: each in a function of its own
    -- (the block is near its limit of locals)
    ;(function()
        local Slot = require("gzreader_gameslot")
        local function sameList(x, y)
            if #x ~= #y then return false end
            for i = 1, #x do if x[i] ~= y[i] then return false end end
            return true
        end
        -- the same seed, the same game on every Kindle; another seed, (nearly always) another
        local sp = Ch.spec(plugin, "wordguess", 100, 7)
        check(sp.seed == "100:7" and sp.entries == nil and sp.sig == nil, "Five Letters' challenge: a seed is all it carries")
        local wg1, wg2 = Ch.make(30, Ch.setup("wordguess", sp, 1)), Ch.make(31, Ch.setup("wordguess", sp, 1))
        check(wg1.kind == "wordguess" and #wg1.m.game.answer == 5 and wg1.m.game.answer == wg2.m.game.answer and #wg1.m.game.guesses == 0 and wg1.m.game.tries == nil,
            "Five Letters: the same word from the same seed, six guesses whatever Difficulty says")
        local differ = 0
        for i = 1, 12 do
            if Ch.make(1, Ch.setup("wordguess", { seed = "s" .. i }, 1)).m.game.answer ~= wg1.m.game.answer then differ = differ + 1 end
        end
        check(differ >= 10, "other seeds, other words (" .. differ .. " of 12)")
        local g1, g2 = Ch.make(1, Ch.setup("groups", { seed = "g" }, 1)).m.game, Ch.make(2, Ch.setup("groups", { seed = "g" }, 1)).m.game
        check(#g1.words == 16 and sameList(g1.words, g2.words) and g1.groups[1].title == g2.groups[1].title, "Groups of Four: the same sixteen words in the same places")
        local p1, p2 = Ch.make(1, Ch.setup("pattern", { seed = "p" }, 1)).m.game, Ch.make(2, Ch.setup("pattern", { seed = "p" }, 1)).m.game
        check(#p1.cells > 0 and sameList(p1.cells, p2.cells), "Pattern Tiles: the same tray")
        local tr1, tr2 = Ch.make(1, Ch.setup("triangles", { seed = "t" }, 1)).m.game, Ch.make(2, Ch.setup("triangles", { seed = "t" }, 1)).m.game
        check(tr1.pic == tr2.pic and require("gzreader_triangles").picture(tr1.pic) ~= nil and #tr1.drawn == 0, "Triangles: the same picture")
        -- Spelling Hive and Letter Square are made from the word list: not here, it says so; another list, it doesn't deal a different game
        local hive_deal, hive_sig = Ch.DEALT.hive.deal, Ch.DEALT.hive.sig
        Ch.DEALT.hive.deal = function() return nil end
        check(select(2, Ch.spec(plugin, "hive", 100, 1)) == "lists" and select(2, Ch.make(1, Ch.setup("hive", { seed = "h", sig = "x" }, 1))) == "lists",
            "Spelling Hive without its word list: no challenge made or played yet")
        Ch.DEALT.hive.deal = function(seed) return { letters = "eabcdfg", total = #seed, words = { "bead" }, found = {}, score = 0 } end
        local hs = Ch.spec(plugin, "hive", 100, 1)
        check(hs.sig == hive_sig({ letters = "eabcdfg", total = 5 }) and Ch.make(1, Ch.setup("hive", hs, 1)).m.game.letters == "eabcdfg"
            and select(2, Ch.make(1, Ch.setup("hive", { seed = hs.seed, sig = "other:1" }, 1))) == "lists_differ",
            "Spelling Hive: the challenge says what the asker's list dealt; a Kindle whose list deals another refuses")
        Ch.DEALT.hive.deal = hive_deal
        check(Ch.DEALT.square.sig({ sides = { "abc", "def", "ghi", "jkl" } }) == "abc:def:ghi:jkl", "Letter Square: its sides are what's compared")
        for _i, kind in ipairs(Ch.ORDER) do
            if not Ch.GAMES[kind] or Ch.gameName(kind) == kind then check(false, "a challenge game without a name: " .. kind) end
        end
        check(#Ch.ORDER == 13 and Ch.GAMES.meowdoku and Ch.PACE.meowdoku == 600, "thirteen puzzles can be a challenge")
        local cats = Ch.setup("meowdoku", Ch.spec(plugin, "meowdoku", 101, 7), 1)
        local kittens = Ch.make(26, cats)
        check(cats.v == 2 and cats.title == "Meowdoku" and kittens.set.kinds[1] == "meowdoku" and not kittens.set.level,
            "Meowdoku challenges need no theme and use Normal")

        -- playing one: the clock from the first move, the result when it's over (won: your time; lost: not finished)
        local ckept = Ch.mine(plugin, { id = 40, setup = Ch.setup("wordguess", sp, 1), players = { 1, 2 }, invited = {}, state = "playing" })
        answer["/api/v1/games/40/events"] = { 200, { seq = 3, state = "playing" } }
        check(ckept.m and Ch.moved(plugin, 40, ckept, "play", {}, 1000) == nil and ckept.m.began == 1000 and not ckept.result, "a first move: the clock starts, nothing sent")
        Ch.moved(plugin, 40, ckept, "play", {}, 1030)
        check(ckept.m.began == 1000, "…and stays where it started")
        ckept.m.game.over, ckept.m.game.won = true, true
        check(Ch.moved(plugin, 40, ckept, "play", {}, 1095) == true, "the word found: finished")
        local sent_req = requests[#requests]
        check(sent_req.path == "/api/v1/games/40/events" and sent_req.body.body.done == true and sent_req.body.body.d == 95 and sent_req.body.body.h == 0 and ckept.sent,
            "…your time to the hub, from your first move")
        local n_req = #requests
        Ch.moved(plugin, 40, ckept, nil, nil, 2000)
        check(#requests == n_req, "…once (closing the screen sends nothing more)")
        local lost = Ch.mine(plugin, { id = 41, setup = Ch.setup("groups", { seed = "g" }, 1), players = { 1, 2 }, invited = {}, state = "playing" })
        answer["/api/v1/games/41/events"] = { 200, { seq = 3, state = "playing" } }
        Ch.moved(plugin, 41, lost, "play", {}, 500)
        lost.m.game.over, lost.m.game.won = true, false
        Ch.moved(plugin, 41, lost, "play", {}, 560)
        check(requests[#requests].body.body.done == false and shown[#shown].text:find("not finished", 1, true) ~= nil, "out of mistakes: it counts as not finished, and says so")
        -- hints: Triangles counts its own; Pattern Tiles' are counted here
        local pat = Ch.mine(plugin, { id = 42, setup = Ch.setup("pattern", { seed = "p" }, 1), players = { 1, 2 }, invited = {}, state = "playing" })
        answer["/api/v1/games/42/events"] = { 200, { seq = 3, state = "playing" } }
        Ch.moved(plugin, 42, pat, "hint", 4, 100)
        Ch.moved(plugin, 42, pat, "hint", nil, 110)
        Ch.moved(plugin, 42, pat, "hint", 7, 120)
        pat.m.game.over = true
        Ch.moved(plugin, 42, pat, "play", {}, 200)
        check(requests[#requests].body.body.h == 2 and requests[#requests].body.body.d == 100 and requests[#requests].body.body.done == true, "Pattern Tiles: two hints shown, two helps")
        local tri = Ch.mine(plugin, { id = 43, setup = Ch.setup("triangles", { seed = "t" }, 1), players = { 1, 2 }, invited = {}, state = "playing" })
        answer["/api/v1/games/43/events"] = { 200, { seq = 3, state = "playing" } }
        tri.m.game.hints = 3
        Ch.moved(plugin, 43, tri, "hint", {}, 100)
        tri.m.game.over = true
        Ch.moved(plugin, 43, tri, "play", {}, 130)
        check(requests[#requests].body.body.h == 3, "Triangles: its own count of hints, not counted twice")

        -- a game lent to its rules (gzreader_gameslot.lua): state answers with it, deal deals nothing, a move tells; then given back
        local own = { played = 5, wins = 2, game = { id = "own" } }
        local rules = {
            state = function() return own, own.game end,
            deal = function() own.game = { id = "dealt" }; return own, own.game end,
            play = function(_p, x) return { did = x }, "why" end,
        }
        rules.hint = function(k) return k.id end
        local was = { state = rules.state, deal = rules.deal, play = rules.play, hint = rules.hint }
        local slot = { played = 1, wins = 0, game = { id = "lent" } }
        local moves, asked = {}, 0
        check(Slot.lend(rules, slot, function(k, out, name) moves[#moves + 1] = name .. ":" .. k.id .. ":" .. tostring(type(out) == "table" and out.did or out) end,
            function() asked = asked + 1 end) == true, "a game lent")
        local m, k = rules.state()
        local out, told = rules.play(nil, 9)
        check(m == slot and k.id == "lent" and select(2, rules.deal()).id == "lent" and asked == 1 and own.game.id == "own"
            and out.did == 9 and told == "why" and rules.hint(k) == "lent" and table.concat(moves, " ") == "play:lent:9 hint:lent:lent",
            "lent: the rules answer with it, New game deals nothing, each move is told (" .. table.concat(moves, " ") .. ")")
        check(Slot.lend(rules, { game = {} }) == false, "one at a time")
        Slot.release()
        check(rules.state == was.state and rules.deal == was.deal and rules.play == was.play and rules.hint == was.hint and select(2, rules.state()).id == "own" and Slot.active == nil,
            "given back: the rules are their own again, your own game as it was")
        Slot.release()
    end)()
    ;(function()
        local Daily = require("gzreader_dailyword")
        local WG = require("gzreader_wordguess")
        local Slot = require("gzreader_gameslot")
        plugin.store.games.wordguess = nil
        local own = select(2, WG.state(plugin))
        local own_answer = own.answer
        check(Daily.cleanWord("crane") == "CRANE" and Daily.cleanWord("CRANES") == nil and Daily.cleanWord("CR4NE") == nil and Daily.cleanWord(5) == nil
            and Daily.isDay("2026-12-16") and not Daily.isDay("16/12/2026") and not Daily.isDay(nil), "the hub's word and day, checked")
        check(Daily.kept(plugin) == nil, "nothing kept yet")
        local d, fresh = Daily.take(plugin, "2026-12-16", "CRANE")
        check(fresh and d.day == "2026-12-16" and d.game.answer == "CRANE" and #d.game.guesses == 0 and d.played == 1 and B.store(plugin).wordguess.daily == d
            and B.store(plugin).wordguess.game.answer == own_answer, "today's game kept beside your own, which stays")
        check(select(2, Daily.take(plugin, "2026-12-16", "CRANE")) == false and Daily.take(plugin, "2026-12-16", "CRANE") == d and Daily.kept(plugin) == d, "asked again the same day: the kept one")
        -- played through the rules, lent: six guesses, your own game untouched
        Slot.lend(WG, d, function() Daily.moved(plugin, d) end)
        local level = require("gzreader_gamelevel")
        local r1 = WG.play(plugin, "ABOUT")
        check(r1 and not r1.won and #d.game.guesses == 1 and #own.guesses == 0 and WG.tries(d.game) == 6 and level ~= nil and Daily.resultOf(d) == nil, "a guess goes to today's game, not yours")
        answer[Daily.PATH] = { 200, { day = "2026-12-16", me = 1, results = { { id = 2, name = "Maya", tries = 3, won = true }, { id = 1, name = "Will", tries = 2, won = true } } } }
        local n_req = #requests
        local r2 = WG.play(plugin, "CRANE")
        local sent_req = requests[#requests]
        check(r2.won and d.game.over and #requests == n_req + 1 and sent_req.method == "POST" and sent_req.path == Daily.PATH and sent_req.body.day == "2026-12-16" and sent_req.body.tries == 2 and sent_req.body.won == true
            and sent_req.body.word == nil and sent_req.body.guesses == nil and d.pending == nil,
            "the word found: the day, the guesses it took and that it was found go to the hub; never a guess")
        check(shown[#shown].text:find("You · 2 of 6", 1, true) and shown[#shown].text:find("Maya · 3 of 6", 1, true), "…and who has played so far is shown (" .. tostring(shown[#shown].text):gsub("\n", " / ") .. ")")
        WG.play(plugin, "ABOUT")
        check(#requests == n_req + 1, "…once")
        Slot.release()
        check(select(2, WG.state(plugin)) == own and #own.guesses == 0, "given back: your own game as you left it")
        check(Daily.scoreText({ won = false, tries = 6 }) == "not found" and Daily.resultsText({}, 1) == "Nobody has played today's word yet."
            and Daily.resultsText({ { id = 3, name = "Sam", tries = 6, won = false } }, 1) == "Sam · not found", "a result in words")
        -- the next day: a new game; a result that couldn't be sent goes with it
        local d2 = Daily.take(plugin, "2026-12-17", "BRAVE")
        check(d2 ~= d and d2.played == 2 and d2.wins == 1 and #d2.game.guesses == 0, "the next day: a new word, the count goes on")
        answer[Daily.PATH] = { nil, "unreachable" }
        d2.game.guesses = { "ABOUT", "ABOVE", "ACTOR", "ADULT", "AFTER", "AGAIN" }
        d2.game.over, d2.game.won = true, false
        Daily.moved(plugin, d2)
        check(d2.pending and d2.pending.day == "2026-12-17" and d2.pending.tries == 6 and d2.pending.won == false and shown[#shown].text:find("when the Kindle can reach it", 1, true),
            "not found, and the hub out of reach: the result waits, and it says so")
        d2.told = nil
        local d3 = Daily.take(plugin, "2026-12-18", "CLOUD")
        check(d3.pending == d2.pending and d3.played == 3, "the day after: the waiting result is carried over")
        answer[Daily.PATH] = { 200, { results = {} } }
        Daily.send(plugin, d3)
        check(d3.pending == nil and requests[#requests].body.day == "2026-12-17", "…and sent for its own day")
        -- opening it: the hub's word played on Five Letters' screen; out of reach, the Kindle's own today; else it says
        local opened = {}
        local slot_open = Slot.open
        Slot.open = function(_p, kind, slot, opts) opened[#opened + 1] = { kind = kind, slot = slot, opts = opts, page = {} }; return opened[#opened].page end
        answer[Daily.PATH] = { 200, { day = "2026-12-18", word = "cloud", tries = 6, me = 1, results = {} } }
        Daily.open(plugin)
        check(#opened == 1 and opened[1].kind == "wordguess" and opened[1].slot == d3 and type(opened[1].opts.deal_text) == "string" and opened[1].page.note:find("Today's word", 1, true),
            "Today's word: the hub's word on Five Letters' screen, and it says what it is")
        answer[Daily.PATH] = { nil, "unreachable" }
        local was_today = Daily.today
        Daily.today = function() return "2026-12-18" end
        Daily.open(plugin)
        check(#opened == 2 and opened[2].slot == d3, "the hub out of reach: today's game on the Kindle carries on")
        Daily.today = function() return "2026-12-19" end
        Daily.open(plugin)
        check(#opened == 2 and shown[#shown].text:find("can't be reached", 1, true), "…yesterday's doesn't: it says the hub can't be reached")
        Daily.today = was_today
        answer[Daily.PATH] = { 404, {} }
        Daily.open(plugin)
        check(#opened == 2 and shown[#shown].text:find("needs updating", 1, true), "an older hub: it says to update it")
        answer[Daily.PATH] = { 200, { day = "2026-12-19", word = "TOOLONG", results = {} } }
        Daily.open(plugin)
        check(#opened == 2, "a word that isn't five letters isn't played")
        Slot.open = slot_open
        package.loaded["gzreader_dailyword"] = nil
    end)()
    -- in Your games: yours till your time's in; its line
    package.loaded["gzreader_gamefriends"] = nil
    local GF = require("gzreader_gamefriends")
    local list = {
        { id = 20, kind = "challenge", by = 2, players = { 2 }, invited = { 1 }, updated = 1000, state = "playing", challenge = { game = "cross", title = "Space", results = {} } },
        { id = 21, kind = "challenge", by = 1, players = { 1, 2 }, invited = {}, updated = 1000, state = "playing", challenge = { game = "maze", title = "Maze", results = {} } },
        { id = 22, kind = "challenge", by = 1, players = { 1, 2 }, invited = {}, updated = 1000, state = "playing", challenge = { game = "words", title = "Animals", results = { 1 } } },
    }
    local so = GF.sort(list, 1)
    check(#so.invites == 1 and so.invites[1].id == 20 and #so.yours == 1 and so.yours[1].id == 21 and #so.theirs == 1 and so.theirs[1].id == 22,
        "challenges: asked to one (an invite), yours to play, one waiting on the others")
    check(GF.gameLine(so.yours[1], 1, 1000) == "Maze challenge: Maze with Maya · your go · just now"
        and GF.gameLine(so.theirs[1], 1, 1000) == "Word search challenge: Animals with Maya · 1 of 2 finished · just now", "a challenge's line: " .. GF.gameLine(so.theirs[1], 1, 1000))
    local GSc = require("gzreader_gameboardscreen")
    check(GSc.HUB_GAMES.challenge and GSc.HUB_GAMES.challenge.room == "gzreader_challenge" and Ch.new({ id = 3, setup = { v = Ch.V } }, 1).id == 3
        and select(2, Ch.new({ id = 3, setup = { v = Ch.V + 1 } }, 1)) == "rules_newer", "opened like a game with friends")
    -- the totals a check-in sends
    local Sync = require("gzreader_hubsync")
    plugin.store.games = { enabled = true, play = {}, unlocked = { first = 1, ten = 2 } }
    local now5 = os.time({ year = 2026, month = 12, day = 3, hour = 15 })  -- a Thursday
    B.record(plugin, { kind = "words", began = now5 - 86400 - 200 }, now5 - 86400 * 1)
    B.record(plugin, { kind = "words", began = now5 - 300 }, now5)
    B.record(plugin, { kind = "maze" }, now5 - 86400 * 10)
    local gs = Sync.gameStats(plugin, now5)
    check(Sync.weekOf(now5) == "2026-11-30" and gs.words.played == 2 and gs.words.wk == 2 and gs.words.mo == 2 and gs.words.best == 200 and gs.words.week == "2026-11-30"
        and gs.maze.wk == 0 and gs.maze.mo == 0 and gs.maze.played == 1, "each game: all told, this week's, this month's, the best time (" .. tostring(gs.words.best) .. ")")
    check(gs.all.played == 3 and gs.all.wk == 2 and gs.all.run == 2 and gs.all.trophies >= 2 and gs.all.hide == nil, "all games: the same, days running, trophies")
    B.store(plugin).leaderboard_off = true
    check(Sync.gameStats(plugin, now5).all.hide == 1, "Show me on the hub's leaderboard off: it says so, and the hub leaves you off")
    -- the leaderboard page's rows
    local LB = require("gzreader_leaderboard")
    local secs = LB.sections({ people = { { id = 1, name = "Will" }, { id = 2, name = "Maya" } }, total = { { id = 2, n = 6 }, { id = 1, n = 6 } },
        challenges = { { id = 1, n = 1 } }, running = {}, games = { words = { { id = 1, n = 3, best = 95 } } } }, nil, 1)
    check(#secs == 3 and secs[1].rows[1].name == "Maya" and secs[1].rows[2].place == 1 and secs[1].rows[2].me and #secs[3].rows == 0,
        "the leaderboard: finished (a tie shares the place), challenges won, days running; you marked")
    local one = LB.sections({ people = { { id = 1, name = "Will" } }, games = { words = { { id = 1, n = 3, best = 95 } } } }, "words", 1)
    check(#one == 1 and one[1].rows[1].extra == "best 1:35" and one[1].title == "Word search: finished", "one game's: its count and best time")
    plugin.store.games = saved_games
    UIM.show = saved_show
    package.loaded["ui/widget/infomessage"], package.loaded["ui/widget/textviewer"] = saved_im, saved_tv
    package.loaded["gzreader_hubgames"] = saved_hg
    package.loaded["gzreader_gamefriends"] = nil
    package.loaded["gzreader_challenge"] = nil
end

print("== discs, a row at a time")
do
    local GC = require("gzreader_gamecolour")
    local function canvas()
        local bb = { px = {}, calls = 0 }
        function bb.paintRect(self, x, y, w, h, c)
            self.calls = self.calls + 1
            for yy = y, y + h - 1 do for xx = x, x + w - 1 do self.px[xx .. "," .. yy] = c end end
        end
        return bb
    end
    local function count(bb) local n = 0; for _k in pairs(bb.px) do n = n + 1 end; return n end
    local r = 60
    local disc = canvas()
    GC.disc(disc, 100, 100, r, "ink")
    local n, inside, outside = count(disc), true, false
    for dy = -r, r do for dx = -r, r do
        local d2 = dx * dx + dy * dy
        local on = disc.px[(100 + dx) .. "," .. (100 + dy)] ~= nil
        if d2 <= (r - 1) * (r - 1) and not on then inside = false end
        if d2 > (r + 1) * (r + 1) and on then outside = true end
    end end
    check(inside and not outside and math.abs(n - math.pi * r * r) < 2 * math.pi * r and disc.calls == 2 * r + 1,
        "a disc: every pixel inside it, none outside, in one rectangle a row (" .. disc.calls .. " for a radius of " .. r .. ", not " .. n .. " pixels one by one)")
    local ring = canvas()
    GC.disc(ring, 100, 100, r, "ink", 4)
    check(ring.px["100,100"] == nil and ring.px["100,41"] ~= nil and ring.px["160,100"] ~= nil and ring.px["155,100"] == nil and ring.calls <= 2 * (2 * r + 1),
        "a ring four pixels wide: hollow, its edge drawn, a row in two pieces at most")
    local none = canvas()
    GC.disc(none, 10, 10, 0, "ink"); GC.disc(none, 10, 10, 5, nil)
    check(none.calls == 0, "no radius, or no colour: nothing drawn")
end

print("== bingo")
do
    local Bingo = require("gzreader_bingo")
    local card = Bingo.card("2026-11-28:1")
    local cols_ok, seen = true, {}
    for sq = 1, 25 do
        local n, col = card[sq], (sq - 1) % 5
        if sq == 13 then
            if n ~= 0 then cols_ok = false end
        else
            if n < col * 15 + 1 or n > col * 15 + 15 or seen[n] then cols_ok = false end
            seen[n] = true
        end
    end
    check(#card == 25 and cols_ok, "a card: five numbers of each column's fifteen (B 1-15 … O 61-75), none twice, the middle free")
    local same, other = Bingo.card("2026-11-28:1"), Bingo.card("2026-11-28:2")
    check(table.concat(same, ",") == table.concat(card, ",") and table.concat(other, ",") ~= table.concat(card, ","),
        "the same game is the same card (after a restart); another game, another card")
    local order, all = Bingo.order("2026-11-28:1"), {}
    for _i, n in ipairs(order) do all[n] = true end
    local every = #order == 75
    for n = 1, 75 do if not all[n] then every = false end end
    check(every and table.concat(order, ",") ~= table.concat(Bingo.order("2026-11-28:2"), ","), "the caller: all 75 balls, each once, in the game's own order")
    check(Bingo.name(7) == "B 7" and Bingo.name(61) == "O 61" and Bingo.name(45) == "N 45" and Bingo.name(0) == "", "a ball as it's called: B 7, N 45, O 61")
    check(#Bingo.LINES == 12 and Bingo.line("1111100000000000000000000") ~= nil and Bingo.line("1000001000001000001000001") ~= nil
        and Bingo.line("0000100010001000100010000") ~= nil and Bingo.line("0100001000010000100001000") ~= nil
        and Bingo.line("1111000000001000000000000") == nil, "bingo: a row, a column or a diagonal of five (twelve lines); four isn't")

    -- a game
    plugin.store.games.bingo = nil
    local save_n = 0
    local real_save, real_soon = plugin.save, plugin.saveSoon
    plugin.save = function() save_n = save_n + 1 end
    plugin.saveSoon = function() save_n = save_n + 1 end
    local b = Bingo.state(plugin, now)
    check(b.played == 1 and b.called == 0 and b.marks:sub(13, 13) == "1" and select(2, b.marks:gsub("1", "")) == 1 and b.won == nil,
        "a won_new game: nothing called, only the free square daubed")
    local first_sq = 1
    check(Bingo.daub(plugin, first_sq, now) == "not called" and b.marks:sub(first_sq, first_sq) == "0",
        "a square can't be daubed before its number is called")
    local n1 = Bingo.call(plugin, now)
    check(n1 == Bingo.order(b.seed)[1] and b.called == 1 and b.began == now and #Bingo.calledBalls(b) == 1, "Call: the caller's first ball")
    -- call until the middle row's four numbers are out (the row with the free square), daubing them
    local row = { 11, 12, 14, 15 }
    local need = {}
    for _i, sq in ipairs(row) do need[b.card[sq]] = sq end
    local left, guard, last_sq = 4, 0, nil
    local waited_ok = true
    while left > 0 and guard < 80 do
        guard = guard + 1
        local n = n1
        n1 = nil
        n = n or Bingo.call(plugin, now + guard)
        if need[n] then
            if left > 1 then
                local w = Bingo.waiting(b)
                local hit = false
                for _i, sq in ipairs(w) do if sq == need[n] then hit = true end end
                if not hit then waited_ok = false end
                check(Bingo.daub(plugin, need[n], now + guard) == "daubed" or false, "…a called square daubed (" .. Bingo.name(n) .. ")")
                check(Bingo.daub(plugin, need[n], now + guard) == "already", "…once")
            end
            left = left - 1
            if left == 0 then last_sq = need[n] end
        end
    end
    local calls = b.called
    local history_before = #plugin.store.games.history
    local what, won_new = Bingo.daub(plugin, last_sq, now + 200)
    check(waited_ok, "the squares called and not yet daubed are known (for a test; the page doesn't show them)")
    local won_ids = {}
    for _i, a in ipairs(type(won_new) == "table" and won_new or {}) do won_ids[a.id] = true end
    check(what == "bingo" and b.won == calls and b.best == calls and b.wins == 1 and won_ids.bingo == true,
        "five in a line: BINGO, in the calls it took (" .. calls .. "); the Bingo! achievement")
    local entry = plugin.store.games.history[1]
    check(#plugin.store.games.history == history_before + 1 and entry.k == "bingo" and entry.s == Bingo.calls(calls) and entry.d == nil
        and B.kindName("bingo") == "Bingo" and plugin.store.games.stats.counts.bingo == 1,
        "in the board's history: Bingo · " .. Bingo.calls(calls))
    check((won_ids.bingo_quick == true) == (calls <= Bingo.QUICK), "Quick caller only for a win within 30 calls")
    check(Bingo.call(plugin, now + 300) == nil and Bingo.daub(plugin, 1, now + 300) == "over", "won: no more calls or daubs in this game")
    local nb = Bingo.deal(plugin, now + 400)
    check(nb.played == 2 and nb.called == 0 and nb.won == nil and nb.best == calls and nb.wins == 1
        and table.concat(nb.card, ",") ~= table.concat(card, ",") and save_n > 0,
        "New game: another card, the best and the wins kept, saved")
    -- the hall's lines
    local BS = require("gzreader_bingoscreen")
    local l0 = BS.lines(nb)
    check(l0.count == "Call the first ball to begin." and l0.earlier == "", "the hall before the first ball")
    for _i = 1, 7 do Bingo.call(plugin, now + 500) end
    local l7 = BS.lines(nb, "x")
    local _, dots = l7.earlier:gsub(" · ", "")
    check(l7.count == "Ball 7 of 75" and dots == 4 and l7.note == "x", "after seven: Ball 7 of 75, the five before it")
    local L = BS.layout(1072, 1448, function(v) return v * 2 end)
    local L2 = BS.layout(600, 800, function(v) return v end)
    local function inside(Lx, w, hh)
        local bt = Lx.buttons
        return Lx.fits and Lx.grid.x >= 0 and Lx.grid.x + Lx.cell * 5 <= w and bt.call.y + bt.call.h <= hh and bt.new.x + bt.new.w <= w
            and Lx.grid.y >= Lx.ball.y + Lx.ball.d and bt.call.y >= Lx.grid.y + Lx.cell * 5 and bt.call.x + bt.call.w <= bt.new.x
    end
    check(inside(L, 1072, 1448) and inside(L2, 600, 800), "the hall's layout on a Paperwhite and a Kindle 3: ball, card and buttons, nothing over anything or off the screen")
    plugin.save, plugin.saveSoon = real_save, real_soon
end

print("== the trophy cabinet and the score card")
do
    -- (a store of its own: three puzzles this week, one last month, a run of days)
    local saved = plugin.store.games
    plugin.store.games = { enabled = true }
    local now2 = os.time({ year = 2030, month = 5, day = 15, hour = 12 }) -- (a Wednesday)
    local function at(day, hour) return os.time({ year = 2030, month = 5, day = day, hour = hour or 10 }) end
    B.record(plugin, { kind = "scramble", set = { title = "Animals", src = { kind = "category", id = "animals" } }, began = at(13) - 40 }, at(13))
    B.record(plugin, { kind = "cross", set = { title = "Space", src = { kind = "category", id = "space" } }, began = at(14) - 300 }, at(14))
    B.record(plugin, { kind = "cross", set = { title = "Space", src = { kind = "category", id = "space" } }, began = at(15) - 200 }, at(15))
    B.record(plugin, { kind = "words", set = { title = "Food", src = { kind = "category", id = "food" } }, began = at(2) - 90 }, at(2))
    -- groups and counts
    local all_grouped = true
    for _i, a in ipairs(B.ACHIEVEMENTS) do
        local found = false
        for _j, g in ipairs(B.GROUPS) do if g.id == a.group then found = true end end
        if not found then all_grouped = false end
    end
    check(all_grouped, "every achievement is on one of the cabinet's shelves")
    local st2 = B.store(plugin)
    local h, n = B.trophyProgress(B.ACHIEVEMENTS[2], st2.stats, "2030-05-15")
    check(B.ACHIEVEMENTS[2].id == "ten" and h == 4 and n == 10, "Ten down: 4 of 10")
    local eh, en = B.trophyProgress({ need = 4, have = "categories" }, st2.stats)
    check(eh == 3 and en == 4, "a count of kinds: 3 categories of 4")
    check(B.trophyProgress(B.ACHIEVEMENTS[1], st2.stats) == nil, "an achievement without a count: no progress")
    local nu = B.nextUp(plugin, "2030-05-15")
    check(nu and nu.a.id == "explorer" and nu.have == 3 and nu.need == 5, "next up: the one with the largest share reached (Explorer, 3 of 5)")
    local shelves = B.cabinet(plugin, "all", "2030-05-15")
    local total = 0
    for _i, sh in ipairs(shelves) do total = total + #sh.items end
    check(#shelves == #B.GROUPS and total == #B.ACHIEVEMENTS and shelves[1].id == "puzzles" and shelves[1].won >= 1, "the cabinet: every shelf, every trophy")
    local won = B.cabinet(plugin, "won", "2030-05-15")
    local ok_won = #won > 0
    for _i, sh in ipairs(won) do for _j, it in ipairs(sh.items) do if not it.at then ok_won = false end end end
    check(ok_won, "Won: only the ones won")
    local near = B.cabinet(plugin, "near", "2030-05-15")
    local ids = {}
    for _i, sh in ipairs(near) do for _j, it in ipairs(sh.items) do ids[#ids + 1] = it.a.id end end
    table.sort(ids)
    check(table.concat(ids, ",") == "explorer", "Nearly there: half way or more, not won yet (three days running is won) (" .. table.concat(ids, ",") .. ")")
    local todo = B.cabinet(plugin, "todo", "2030-05-15")
    local nt = 0
    for _i, sh in ipairs(todo) do nt = nt + #sh.items end
    local _l, won_n = B.achievements(plugin)
    check(nt == #B.ACHIEVEMENTS - won_n, "Still to do: the rest")
    check(B.bestRun({ ["2030-05-01"] = 1, ["2030-05-02"] = 1, ["2030-05-03"] = 2, ["2030-05-07"] = 1, ["2030-05-08"] = 1 }) == 3 and B.bestRun({}) == 0
        and B.bestRun({ ["2030-02-28"] = 1, ["2030-03-01"] = 1 }) == 2, "the best run of days (across a month's end too)")
    local wk = B.scoreCard(plugin, "week", now2)
    check(wk.finished == 3 and wk.run == 3 and wk.best == 3 and wk.fastest and wk.fastest.d == 40 and wk.fastest.k == "scramble"
        and wk.games[1].k == "cross" and wk.games[1].played == 2 and wk.games[1].best_d == 200 and #wk.lately == 4,
        "the score card, this week: 3 finished, 3 days running, the fastest, each game's count and best")
    local mo = B.scoreCard(plugin, "month", now2)
    local al = B.scoreCard(plugin, "all", now2)
    check(mo.finished == 4 and al.finished == 4, "… this month and all time: 4")
    local md, first, len = B.monthDays(plugin, now2)
    check(md[13] == 1 and md[15] == 1 and md[2] == 1 and md[1] == nil and first == 3 and len == 31, "the month's days played; May 2030 starts on a Wednesday, 31 days")
    plugin.store.games = saved
end
do
    package.loaded["ui/widget/textwidget"] = package.loaded["ui/widget/textwidget"] or {}
    local Tr = require("gzreader_trophyscreen")
    check(Tr.footText({ at = os.time({ year = 2030, month = 5, day = 3, hour = 12 }) }) == "3 May" and Tr.footText({ have = 4, need = 10 }) == "4 of 10"
        and Tr.footText({}) == "Not yet", "a tile's foot: the day won, how far, or Not yet")
    local function shelf(n) local it = {} for i = 1, n do it[i] = { i = i } end return { items = it } end
    local pages = Tr.pages({ shelf(7), shelf(6), shelf(2) }, 4, 4, 0.5)
    local desc = {}
    for _i, p in ipairs(pages) do
        local parts = {}
        for _j, part in ipairs(p) do parts[#parts + 1] = part.from .. "-" .. part.to end
        desc[#desc + 1] = table.concat(parts, " ")
    end
    check(table.concat(desc, " | ") == "1-7 1-4 | 5-6 1-2", "the cabinet's pages: shelves split where a page is full (" .. table.concat(desc, " | ") .. ")")
    check(#Tr.pages({}, 4, 3) == 1, "no trophies to show: one empty page")
    check(Tr.size(10, false) == 10 and Tr.size(10, true) == 13 and Tr.size(8, true) == 11 and Tr.size(16, true) == 21,
        "Achievements' text: a third bigger on a big screen (the Scribe)")
    local trsrc = io.open(PLUGIN .. "/gzreader_trophyscreen.lua"):read("*a")
    local fixed = 0
    for _n in trsrc:gmatch('getFace%("[%w%-%.]+", %d+') do fixed = fixed + 1 end
    check(fixed == 0 and not trsrc:find("hand(%d"), "…every size on it goes through Trophies.size")
end

-- Only the two list reads can be replayed after a transport interruption.
;(function()
    local api, socket = package.loaded.gzreader_api, package.loaded.socket
    local hg = require("gzreader_hubgames")
    local calls, waits, reason, status
    package.loaded.socket = { sleep = function(s) waits = waits + s end }
    package.loaded.gzreader_api = { rawRequest = function()
        calls = calls + 1
        if calls == 1 then return status, nil, nil, reason end
        return 200, { me = 1 }
    end }
    local function read(method, path, err, code)
        calls, waits, reason, status = 0, 0, err, code
        return hg.raw("https://example.com", "", method, "/api/v1/" .. path)
    end
    check(read("GET", "people", "temporary failure in name resolution") == 200 and calls == 2 and waits == 1,
        "people: retry a temporary DNS failure once")
    check(read("GET", "games", "timeout") == 200 and calls == 2 and waits == 1, "games: recover after a timeout")
    check(read("GET", "games", nil, 401) == 401 and calls == 1, "never retry an HTTP refusal")
    check(not read("POST", "games", "closed") and calls == 1, "never create a game twice")
    check(not read("GET", "games/invites", "timeout") and calls == 1, "invite checks have their own clock")
    package.loaded.gzreader_api.rawRequest = function() calls = calls + 1; return nil, nil, nil, "timeout" end
    check(not read("GET", "games", "timeout") and calls == 2, "a sustained outage stops after one retry")
    package.loaded.gzreader_api, package.loaded.socket = api, socket
end)()

-- Incoming invite IDs are shared by the check-in, the board and the light poll.
;(function()
    local ui = require("ui/uimanager")
    local old = {}
    local function stub(name, obj)
        old[name] = package.loaded[name] or false
        package.loaded[name] = obj
    end
    local saved = { ui.show, ui.scheduleIn, ui.unschedule, ui.getTopmostVisibleWidget }
    local shown, timers, top, opened, saved_count = {}, {}, nil, 0, 0
    function ui:show(w) shown[#shown + 1] = w end
    function ui:getTopmostVisibleWidget() return top end
    function ui:scheduleIn(s, fn) timers[fn] = s end
    function ui:unschedule(fn) timers[fn] = nil end
    local p = { store = { hub = {} }, saveSoon = function() saved_count = saved_count + 1 end }
    local touch, online, available, guest = true, true, true, nil
    local polls, pending, reply = 0, nil, {}
    stub("gzreader_downloadbanner", { on = function() return touch end, READY_FOR = 8 })
    stub("gzreader_printbanner", { new = function(_, b)
        function b:finish(text, ok, secs) self.text, self.ok, self.secs = text, ok, secs end
        return b
    end })
    stub("ui/widget/infomessage", { new = function(_, o) return o end })
    stub("gzreader_gamefriends", { show = function(who) if who == p then opened = opened + 1 end end })
    stub("gzreader_hub", { connected = function() return p.store.hub ~= nil end })
    stub("gzreader_net", { connected = function() return online end })
    stub("gzreader_ticks", { untilNext = function(s) return s end })
    stub("gzreader_hubgames", {
        guest = function() return guest end, available = function() return available end,
        raw = function(_, _, method, path)
            if method == "GET" and path == "/api/v1/games/invites" then polls = polls + 1 end
            return 200, reply
        end,
    })
    stub("gzreader_async", { background = function(fn, cb) pending = function() cb(fn()) end end })
    stub("gzreader_gameinvites", nil)
    local alerts = require("gzreader_gameinvites")
    alerts.take(p, { invites = 0, invite_ids = {}, your_turn = 2 })
    alerts.take(p, { invites = 2, invite_ids = { 9, 10 }, your_turn = 2 })
    check(#shown == 1 and shown[1].text == "2 new game invites" and shown[1].button == "Open" and shown[1].secs == 8,
        "check-in: one download-style Open bar for two new invites")
    shown[1].on_button()
    check(opened == 1, "Open goes to Friends")
    alerts.take(p, { invites = 2, invite_ids = { 10, 9 }, your_turn = 2 })
    alerts.take(p, { invites = 1, invite_ids = { 10 } })
    check(#shown == 1 and saved_count == 3, "unchanged or withdrawn invites stay quiet, reordered IDs need no save")
    alerts.take(p, { invites = 1, invite_ids = { 11 } })
    check(#shown == 2 and shown[2].text == "New game invite", "a new room at the same count is announced")
    local key = alerts.seen(p, {
        { id = 15, invited = { 2, 1 } }, { id = 11, invited = { 1 } },
        { id = 12, invited = { 2 } }, { id = 13, invited = { 1 }, state = "over" },
    }, 1, 1)
    alerts.take(p, { invites = 2, invite_ids = { 11, 15 }, your_turn = 1 })
    check(key == "11,15" and #shown == 2, "a check-in skips invites already seen in Friends")
    local full = {}
    for i = 1, 100 do full[i] = { id = 100 + i } end
    check(alerts.seen(p, full, 1, 1) == key, "a full page of recent games cannot re-arm alerts for older invites")
    guest = "Guest"
    alerts.take(p, { invites = 3, invite_ids = { 11, 15, 16 } })
    alerts.seen(p, {}, 1, 0)
    shown[2].on_button()
    check(#shown == 2 and opened == 1 and p.store.hub.games.invites == 2, "a guest neither sees nor replaces the owner's invites")
    guest = nil
    local board, redraws = { plugin = p, invite_key = key }, 0
    function board:refreshInvites() redraws = redraws + 1 end
    top = { _gz_page = board }
    stub("gzreader_gameboardscreen", { instance = board })
    alerts.start(p)
    local callbacks = {}
    package.loaded.gzreader_gamefriends.fetch = function(_, _, cb) callbacks[#callbacks + 1] = cb end
    local cards = require("gzreader_gamefriendsscreen")
    local before = #shown
    cards.show(p, "friends")
    cards.show(p, "games")
    callbacks[1](nil)
    check(#shown == before, "a superseded tap cannot display a hub error")
    guest = "Guest"
    callbacks[2](nil)
    check(#shown == before, "a previous player's request cannot display a hub error")
    guest = nil
    local first = alerts.tick
    alerts.start(p)
    check(not timers[first] and timers[alerts.tick] == 15, "one 15-second timer on the Games tab")
    online = false
    alerts.tick()
    online, available = true, false
    alerts.tick()
    check(not pending, "no invite requests offline or over USB")
    available = true
    reply = { invite_ids = { 11, 15 } }
    local books, audio = { active = {} }, {}
    stub("gzreader_download", books)
    stub("gzreader_audiobook", audio)
    top = nil
    alerts.tick()
    check(not pending and not alerts.last and not alerts.busy, "idle checks skip a book transfer without consuming the interval")
    books.active, audio.active_download = nil, {}
    alerts.tick()
    check(not pending and not alerts.retry_at, "idle audiobook transfer does not start a request or trigger backoff")
    top = { _gz_page = board }
    local bg = package.loaded.gzreader_async
    local background = bg.background
    bg.background = function(_, cb) cb(nil, "timeout") end
    alerts.tick()
    bg.background = background
    alerts.tick()
    check(not pending and alerts.retry_at > os.time(), "failed invite check pauses the 15-second polls")
    alerts.take(p, { invite_ids = { 11, 15 }, your_turn = 1 }, true)
    alerts.tick()
    check(pending and not alerts.retry_at, "fresh invite data restores the usual checks")
    local request = pending
    alerts.tick()
    check(request == pending, "a slow poll cannot overlap another")
    pending()
    check(polls == 1 and redraws == 0 and #shown == 2, "unchanged IDs leave the e-ink screen alone")
    reply = { invite_ids = { 11, 17 } }
    alerts.tick()
    pending()
    check(redraws == 1 and #shown == 3 and p.store.hub.games.your_turn == 1, "changed IDs refresh the open board and preserve turns")
    alerts.tick()
    board.closed = true
    alerts.take(p, { invites = 0, invite_ids = {} })
    pending()
    check(redraws == 1 and p.store.hub.games.invites == 0, "a late poll cannot undo a check-in or refresh a closed page")
    alerts.tick()
    check(timers[alerts.tick] == 120, "the clock slows down outside Games")
    audio.active_download, alerts.last, pending = nil, nil, nil
    alerts.tick()
    check(pending and alerts.busy, "idle checks resume on the next interval when downloads finish")
    reply = { invite_ids = {} }
    pending()
    touch = false
    alerts.take(p, { invites = 1 })
    alerts.take(p, { invites = 1 })
    check(#shown == 4 and shown[4].timeout == 8, "older count-only hub and a Kindle with keys: one timed message")
    p.store.hub = nil
    alerts.tick()
    check(not alerts.tick, "leaving the hub stops the timer")
    ui.show, ui.scheduleIn, ui.unschedule, ui.getTopmostVisibleWidget = unpack(saved)
    for name, obj in pairs(old) do package.loaded[name] = obj or nil end
end)()

print("== friends and games on the hub")
do
    local saved_hg = package.loaded["gzreader_hubgames"]
    local names = { [1] = "Will", [2] = "Maya", [3] = "Sam", [4] = "Zoë" }
    package.loaded["gzreader_hubgames"] = {
        name = function(id) return names[tonumber(id)] or "Someone" end,
        namesOf = function(ids, except)
            local l = {}
            for _i, id in ipairs(ids or {}) do if id ~= except then l[#l + 1] = names[id] end end
            if #l <= 1 then return l[1] or "" end
            return table.concat(l, ", ", 1, #l - 1) .. " and " .. l[#l]
        end,
    }
    package.loaded["gzreader_gamefriends"] = nil
    local GF = require("gzreader_gamefriends")
    local now3 = 1000000
    local games = {
        { id = 1, kind = "wordtiles", by = 2, players = { 2 }, invited = { 1 }, turn = 2, updated = now3 - 60, state = "playing" },
        { id = 2, kind = "wordtiles", by = 1, players = { 1, 2 }, invited = {}, turn = 1, updated = now3 - 7200, state = "playing" },
        { id = 3, kind = "wordtiles", by = 1, players = { 1, 2, 3 }, invited = {}, turn = 3, updated = now3 - 100, state = "playing" },
        { id = 4, kind = "mancala", by = 1, players = { 1 }, invited = { 3 }, turn = 1, updated = now3 - 30, state = "playing" },
        { id = 5, kind = "wordtiles", by = 3, players = { 1, 3 }, invited = {}, turn = nil, updated = now3 - 90000, state = "over" },
        { id = 6, kind = "cross", by = 1, players = { 1 }, invited = {}, turn = 1, updated = now3, state = "playing" },
        { id = 7, kind = "bingo", by = 3, players = { 3 }, invited = {}, turn = nil, updated = now3, state = "playing", open = true },
    }
    local s1 = GF.sort(games, 1)
    do
        local notices = GS.notices(s1)
        check(notices.invites == 1 and notices.waiting == 1 and notices.names == "Word Tiles"
            and notices.badges.wordtiles == "Invite + turn" and not notices.badges.mancala and not notices.badges.bingo,
            "board: both on one tile, no badge for outgoing or unjoined games")
        local waiting = GS.notices(GF.sort({
            games[1], games[1], games[3], games[5],
            { kind = "challenge", invited = { 1 }, challenge = { game = "wordguess" } },
            { kind = "challenge", players = { 1, 2 }, challenge = { game = "maze", results = {} } },
            { kind = "challenge", players = { 1, 2 }, challenge = { game = "cross", results = { 1 } } },
        }, 1))
        check(waiting.invites == 3 and waiting.badges.wordtiles == "Invite" and waiting.badges.wordguess == "Invite"
            and waiting.badges.maze == "Your turn" and not waiting.badges.cross and not waiting.badges.challenge
            and not waiting.names:find("Word Tiles.*Word Tiles"), "board: count each invite, name each game once, put challenges on puzzles")
        check(not next(GS.notices(GF.sort({ games[3], games[5] }, 1)).badges), "board: no badges after a turn or a finish")
    end
    local function ids(list) local t = {} for _i, g in ipairs(list) do t[#t + 1] = g.id end return table.concat(t, ",") end
    check(ids(s1.invites) == "1" and ids(s1.yours) == "2" and ids(s1.theirs) == "4,3" and ids(s1.sent) == "4" and ids(s1.done) == "5",
        "your games sorted: invites to you, your turn, theirs (and yours still waiting for someone to join), finished; not a puzzle, not an open room you're not in ("
        .. ids(s1.invites) .. "/" .. ids(s1.yours) .. "/" .. ids(s1.theirs) .. "/" .. ids(s1.sent) .. "/" .. ids(s1.done) .. ")")
    local s2 = GF.sort(games, 1, "mancala")
    check(ids(s2.theirs) == "4" and #s2.yours == 0 and #s2.invites == 0, "…one game's only")
    local rows = GF.people({ { id = 1, name = "Will" }, { id = 2, name = "Maya", together = 3 }, { id = 3, name = "Sam" }, { id = 4, name = "Zoë", guest_of = 1 } }, 1, s1)
    local order = {}
    for _i, r in ipairs(rows) do order[#order + 1] = r.name end
    check(table.concat(order, ",") == "Maya,Sam,Zoë" and rows[1].yours == 1 and rows[1].asked_you == 1 and rows[1].theirs == 1 and rows[2].theirs == 2 and rows[3].guest,
        "friends: not you; those waiting on you first, guests last (" .. table.concat(order, ",") .. ")")
    check(GF.personLine(rows[1]) == "1 invite to you · your turn in 1 game · 1 game waiting on them · 3 games played together" and GF.personLine(rows[3]) == "no games going",
        "a friend's line: " .. GF.personLine(rows[1]))
    check(GF.gameLine(s1.yours[1], 1, now3) == "Word Tiles with Maya · your turn · 2 h ago", "a game's line: " .. GF.gameLine(s1.yours[1], 1, now3))
    check(GF.gameLine(s1.sent[1], 1, now3) == "Mancala waiting for Sam to say yes · your turn · just now", "…one waiting for someone asked: " .. GF.gameLine(s1.sent[1], 1, now3))
    check(GF.gameLine(s1.theirs[2], 1, now3) == "Word Tiles with Maya and Sam · Sam's turn · 1 min ago", "…several people: " .. GF.gameLine(s1.theirs[2], 1, now3))
    check(GF.gameLine(s1.done[1], 1, now3) == "Word Tiles with Sam · finished · yesterday", "…finished: " .. GF.gameLine(s1.done[1], 1, now3))
    check(GF.ago(now3 - 10, now3) == "just now" and GF.ago(now3 - 600, now3) == "10 min ago" and GF.ago(now3 - 3 * 86400, now3) == "3 days ago", "how long ago")
    check(GF.counts({ store = {} }).waiting == 0 and GF.counts({ store = { hub = { games = { your_turn = 2, invites = 1 } } } }).invites == 1, "the board card's numbers, from the last check-in")
    check(GF.MAX.wordtiles == 3 and GF.MAX.mancala == 1 and GF.MAX.bingo == 11, "Word Tiles with up to 3 friends, Mancala 1, Bingo 11")
    -- glance, scores, the mini board, how it came out, wins against them, the turn limit
    local cells = string.rep("0", 112) .. "1" .. string.rep("0", 112)
    local gg = GF.sort({ { id = 8, kind = "wordtiles", by = 1, players = { 1, 2 }, invited = {}, turn = 2, updated = now3, state = "playing", pace = 3, late = true,
        glance = { scores = { ["1"] = 40, ["2"] = 52 }, board = cells } } }, 1).theirs[1]
    local mb = GF.board(gg)
    check(gg.pace == 3 and gg.late and GF.scoresText(gg, 1) == "You 40 · Maya 52" and mb and mb[113] and not mb[1] and #mb == 225,
        "a game's glance: the scores in seat order, the mini board's filled squares, its turn limit and that it's late")
    check(GF.board({ glance = { board = "11" } }) == nil and GF.scoresText({ players = { 1 } }, 1) == nil, "…none, or a board of the wrong size: nothing shown")
    check(GF.outcome({ result = { winner = 1 } }, 1) == "won" and GF.outcome({ result = {}, glance = { winner = 2 } }, 1) == "lost"
        and GF.outcome({ result = { winner = 0 } }, 1) == "draw" and GF.outcome({}, 1) == nil, "how a game came out: the result's winner, else the glance's")
    -- closing a game from Your games: the hub says which are yours to close (`may_close`); a closed game is nobody's
    do
        local shut = GF.sort({
            { id = 21, kind = "mancala", by = 1, players = { 1, 2 }, invited = {}, turn = 2, updated = now3, state = "playing", may_close = true },
            { id = 22, kind = "mancala", by = 2, players = { 1, 2 }, invited = {}, turn = 1, updated = now3, state = "playing" },
            { id = 23, kind = "mancala", by = 1, players = { 1, 2 }, invited = {}, updated = now3, state = "over", may_close = true, result = { closed = true, by = 1 }, glance = { winner = 2 } },
            { id = 24, kind = "bingo", by = 1, players = { 1 }, invited = { 3 }, updated = now3, state = "playing", may_close = true },
            { id = 25, kind = "challenge", by = 1, players = { 1, 2 }, invited = {}, updated = now3, state = "playing", may_close = "yes", challenge = { game = "maze", results = {} } },
        }, 1)
        local by_id = {}
        for _k, list in pairs(shut) do for _i, g in ipairs(list) do by_id[g.id] = g end end
        check(by_id[21].may_close == true and by_id[22].may_close == false and by_id[23].may_close == false and by_id[24].may_close == true and by_id[25].may_close == false,
            "yours to close: what the hub says is (true and nothing else), and never a game that's over")
        check(GF.outcome(by_id[23], 1) == "closed" and GF.outcome({ result = { closed = true, winner = 1 } }, 1) == "closed",
            "a closed game came out as closed: nobody won it, whatever its glance last said")
        check(GF.closeText(by_id[21], 1) == "Close Mancala with Maya?\n\nIt ends for everyone, and nobody wins. It can't be opened again."
            and GF.closeText(by_id[24], 1) == "Close Bingo with Sam?\n\nIt ends for everyone, and nobody wins. It can't be opened again."
            and GF.closeText({ kind = "bingo", players = { 1 }, invited = {} }, 1):find("^Close Bingo%?") ~= nil
            and GF.closeText(by_id[25], 1):find("^Close Maze challenge with Maya%?") ~= nil,
            "what Close asks: the game and who it's with (those asked, when nobody has joined), and what closing does")
    end
    -- Leave game (the owner, 2026-12-21: "it should say leave game, and show a message that they are forfeiting"):
    -- the hub says of each game you're in what leaving would be (`leave`); the words are this Kindle's
    do
        local lv = GF.sort({
            { id = 31, kind = "mancala", by = 2, players = { 1, 2 }, invited = {}, turn = 1, updated = now3, state = "playing", leave = { how = "forfeit", to = 2, said = "(the hub's own words)" } },
            { id = 32, kind = "wordtiles", by = 1, players = { 1, 2, 3 }, invited = {}, turn = 2, updated = now3, state = "playing", may_close = true, leave = { how = "out" } },
            { id = 33, kind = "bingo", by = 1, players = { 1, 2, 3 }, invited = {}, updated = now3, state = "playing", may_close = true, leave = { how = "room", heir = 2 } },
            { id = 34, kind = "hangman", by = 1, players = { 1, 2 }, invited = {}, updated = now3, state = "playing", may_close = true, leave = { how = "end" } },
            { id = 35, kind = "mancala", by = 1, players = { 1 }, invited = { 3 }, updated = now3, state = "playing", may_close = true, leave = { how = "close" } },
            { id = 36, kind = "mancala", by = 2, players = { 1, 2 }, invited = {}, updated = now3, state = "over", leave = { how = "forfeit", to = 2 }, result = { winner = 2 } },
            { id = 37, kind = "wordtiles", by = 2, players = { 1, 2, 3 }, invited = {}, turn = 2, updated = now3, state = "playing", leave = { how = "off" } },
            { id = 38, kind = "mancala", by = 2, players = { 1, 2 }, invited = {}, turn = 2, updated = now3, state = "playing", leave = "yes" },
            { id = 39, kind = "mancala", by = 2, players = { 1, 2 }, invited = {}, turn = 2, updated = now3, state = "playing", leave = { how = "sideways" } },
            { id = 40, kind = "bingo", by = 2, players = { 1 }, invited = {}, updated = now3, state = "playing", leave = { how = "close" } },
        }, 1)
        local g = {}
        for _k, list in pairs(lv) do for _i, x in ipairs(list) do g[x.id] = x end end
        check(g[31].leave.how == "forfeit" and g[31].leave.to == 2 and g[31].leave.said == nil and g[33].leave.heir == 2 and g[36].leave == nil and g[38].leave == nil,
            "what leaving would be, as the hub says it: how, who wins, who it passes to; never for a game that's over, or a word that isn't one")
        check(GF.leaveSaid(g[31]) == "You forfeit the game, and Maya wins." and GF.leaveSaid(g[32]) == "You forfeit the game. It goes on without you."
            and GF.leaveSaid(g[34]) == "You forfeit the game, and it ends for everyone: nobody wins."
            and GF.leaveSaid(g[33]) == "It hasn't begun, so there's nothing to forfeit: you just leave it. You made it, so it passes to Maya."
            and GF.leaveSaid(g[37]) == "You gave up in it already. It comes off your list of games." and GF.leaveSaid(g[35]) == "Nobody else is in it, so it closes."
            and GF.leaveSaid(g[39]) == "You forfeit the game." and GF.leaveSaid({ leave = { how = "forfeit" } }) == "You forfeit the game.",
            "what leaving does, said first: a forfeit and who wins; out of it; ended for everyone; nothing to forfeit, and who it passes to; off the list; closed")
        check(GF.leaveText(g[31], 1) == "Leave Mancala with Maya?\n\nYou forfeit the game, and Maya wins."
            and GF.leaveText(g[32], 1) == "Leave Word Tiles with Maya and Sam?\n\nYou forfeit the game. It goes on without you."
            and GF.leaveText(g[40], 1) == "Leave Bingo?\n\nNobody else is in it, so it closes.",
            "what Leave game asks: the game, who it's with, and that you forfeit: " .. GF.leaveText(g[31], 1))
        check(GF.leftText(g[31], "forfeit") == "You left the game. Maya wins." and GF.leftText(g[32], "out") == "You left the game."
            and GF.leftText(g[34], "end") == "You left the game. It's over for everyone." and GF.leftText(g[40], "close") == "You left the game, and it closed."
            and GF.leftText(g[33], nil) == "You left the game.", "…and what's said once it's left")
        check(GF.cardKey(g[31]) == "leave" and GF.cardKey(g[32]) == "leave" and GF.cardKey(g[33]) == "leave" and GF.cardKey(g[37]) == "leave"
            and GF.cardKey(g[35]) == "close" and GF.cardKey(g[40]) == "leave" and GF.cardKey(g[36]) == nil and GF.cardKey(g[38]) == nil
            and GF.cardKey({ state = "playing", may_close = true }) == "close",
            "a card's key: Leave game on a game you're in; Close game on one that's yours with nobody else in it, or with no leaving it (a challenge); none once it's over")
    end
    check(GF.recordText({ wins = 3, losses = 2 }) == "You 3 – 2" and GF.recordText({ wins = 0, losses = 0 }) == nil, "wins against a friend: " .. tostring(GF.recordText({ wins = 3, losses = 2 })))
    check(GF.paceText(1) == "a day" and GF.paceText(3) == "3 days" and GF.paceText(7) == "a week" and GF.paceText(nil) == "no limit" and GF.PACE_DEFAULT == 3
        and GF.PACE_KINDS.wordtiles and not GF.PACE_KINDS.mancala, "a turn within: a day, 3 days, a week, no limit; Word Tiles only")
    local mo = GF.most(s1, rows)
    check(mo.online_most == 2 and mo.together_most == 3, "for the friends' trophies: games going with others (2), the most with one friend (3)")
    -- the friends' trophies
    local saved_games = plugin.store.games
    plugin.store.games = { enabled = true }
    local won1 = B.note(plugin, { invites_sent = 1 })
    local won2 = B.note(plugin, nil, { online_most = 5, together_most = 4 })
    local won3 = B.note(plugin, nil, { together_most = 2 })
    local idsw = {}
    for _i, a in ipairs(won1) do idsw[#idsw + 1] = a.id end
    for _i, a in ipairs(won2) do idsw[#idsw + 1] = a.id end
    local st4 = B.store(plugin)
    local rh, rn = B.trophyProgress(B.ACHIEVEMENTS[#B.ACHIEVEMENTS - 1], st4.stats)
    check(table.concat(idsw, ",") == "invite,five_going" and #won3 == 0 and st4.stats.together_most == 4 and rh == 4 and rn == 10,
        "the friends' trophies: First invite, Five on the go; Rivals 4 of 10 (the most kept: " .. table.concat(idsw, ",") .. ")")
    local fshelf
    for _i, sh in ipairs(B.cabinet(plugin, "all")) do if sh.id == "friends" then fshelf = sh end end
    check(fshelf and fshelf.of == 4 and fshelf.won == 2 and fshelf.title == "With friends", "…on their own shelf, With friends")
    plugin.store.games = saved_games
    package.loaded["gzreader_hubgames"] = saved_hg
    package.loaded["gzreader_gamefriends"] = nil
end

print("== mosaic")
do
    local Mo = require("gzreader_mosaic")
    local places_ok = true
    for i = 1, 5 do
        local in_row, in_col = {}, {}
        for j = 1, 5 do
            in_row[Mo.kindAt(i, j)] = true
            in_col[Mo.kindAt(j, i)] = true
            if Mo.kindAt(i, Mo.column(j, i)) ~= j then places_ok = false end
        end
        for k = 1, 5 do if not (in_row[k] and in_col[k]) then places_ok = false end end
    end
    check(places_ok, "a wall: every kind once in every row and every column, each at its own place")

    local function tiles(g)
        local t = { 0, 0, 0, 0, 0 }
        for k = 1, 5 do t[k] = g.bag[k] + g.box[k] + g.middle[k] end
        for _i, tr in ipairs(g.trays) do for _j, k in ipairs(tr) do t[k] = t[k] + 1 end end
        for _i, pl in ipairs(g.players) do
            for r = 1, 5 do if pl.rows[r].count > 0 then t[pl.rows[r].kind] = t[pl.rows[r].kind] + pl.rows[r].count end end
            for _j, k in ipairs(pl.floor) do if k > 0 then t[k] = t[k] + 1 end end
            for r = 1, 5 do for c = 1, 5 do if Mo.walled(pl, r, c) then t[Mo.kindAt(r, c)] = t[Mo.kindAt(r, c)] + 1 end end end
        end
        return table.concat(t, " ")
    end
    local function trays(g)
        local t = {}
        for _i, tr in ipairs(g.trays) do t[#t + 1] = table.concat(tr) end
        return table.concat(t, " ")
    end
    local g = Mo.new("2026-11-28:1")
    local four = #g.trays == 5
    for _i, tr in ipairs(g.trays) do if #tr ~= 4 then four = false end end
    check(four and g.bag[1] + g.bag[2] + g.bag[3] + g.bag[4] + g.bag[5] == 80 and g.marker and g.turn == 1 and g.round == 1 and tiles(g) == "20 20 20 20 20",
        "a new game: five trays of four from a bag of a hundred (twenty of each kind), the marker in the middle, you to play")
    check(trays(Mo.new("2026-11-28:1")) == trays(g) and trays(Mo.new("2026-11-28:2")) ~= trays(g), "the same game deals the same trays (after a restart); another game, others")

    -- a tray taken: its kind to a row, the others to the middle
    local kind = g.trays[1][1]
    local n = Mo.count(g, 1, kind)
    local others = 4 - n
    local mv = Mo.take(g, 1, kind, 5)
    local in_middle = g.middle[1] + g.middle[2] + g.middle[3] + g.middle[4] + g.middle[5]
    check(mv and mv.count == n and mv.floor == 0 and #g.trays[1] == 0 and in_middle == others and g.players[1].rows[5].kind == kind
        and g.players[1].rows[5].count == n and g.turn == 2 and g.marker,
        "a tray taken: every tile of the kind to the row (" .. n .. "), the tray's others to the middle (" .. others .. "), the other's turn")
    check(select(2, Mo.take(g, 1, kind, 5)) == "none there" and select(2, Mo.take(g, 0, 6, 1)) == "none there", "nothing can be taken from an empty tray, or of a kind that isn't there")

    -- the rules of a row, on a board set by hand
    local hand = Mo.new("rules")
    local pl = hand.players[1]
    pl.rows[2] = { kind = 3, count = 1 }
    pl.rows[3] = { kind = 2, count = 3 }
    pl.wall = string.rep("0", 25)
    local at = (4 - 1) * 5 + Mo.column(1, 4)
    pl.wall = pl.wall:sub(1, at - 1) .. "1" .. pl.wall:sub(at + 1)
    check(Mo.fits(pl, 3, 2) and not Mo.fits(pl, 1, 2) and not Mo.fits(pl, 2, 3) and not Mo.fits(pl, 1, 4) and Mo.fits(pl, 2, 4) and Mo.fits(pl, 5, 0) and Mo.fits(pl, 4, 1),
        "a row takes its own kind while it has room: not another kind, not when it's full, not a kind its wall has in that row; the floor takes anything")
    hand.trays[1] = { 3, 3, 3, 5 }
    hand.turn = 1
    local over = Mo.take(hand, 1, 3, 2)
    check(over.count == 3 and over.floor == 2 and pl.rows[2].count == 2 and #pl.floor == 2 and hand.middle[5] >= 1, "three tiles for a row with room for one: two fall to the floor")
    hand.turn = 1
    hand.middle = { 0, 0, 0, 2, 0 }
    hand.marker = true
    local mid = Mo.take(hand, 0, 4, 0)
    check(mid.marker and not hand.marker and #pl.floor == 5 and pl.floor[3] == Mo.MARKER and Mo.floorCost(5) == 8 and Mo.floorCost(7) == 14 and Mo.floorCost(9) == 14,
        "the first to take from the middle takes the marker onto their floor; a floor costs 1, 1, 2, 2, 2, 3, 3")
    hand.turn = 1
    hand.trays[2] = { 5, 5, 5, 5 }
    local box_before = hand.box[5]
    Mo.take(hand, 2, 5, 0)
    check(#pl.floor == 7 and hand.box[5] == box_before + 2, "a floor holds seven: the rest go into the box")

    -- what a tile scores
    local w = { wall = string.rep("0", 25) }
    local function lay(r, c) local i = (r - 1) * 5 + c; w.wall = w.wall:sub(1, i - 1) .. "1" .. w.wall:sub(i + 1) end
    lay(3, 3)
    local alone = Mo.points(w, 3, 3)
    lay(3, 2); lay(3, 1)
    local across = Mo.points(w, 3, 3)
    lay(2, 3)
    local both = Mo.points(w, 3, 3)
    lay(5, 3)
    check(alone == 1 and across == 3 and both == 5 and Mo.points(w, 5, 3) == 1 and Mo.points(w, 2, 3) == 2,
        "a tile scores 1 alone, the line it joins across (3), across and down both (3 + 2)")

    -- a round's end
    local e = Mo.new("round")
    e.trays = { {}, {}, {}, {}, { 2 } }
    e.middle = { 0, 0, 0, 0, 0 }
    e.marker = false
    e.turn = 2
    local you, it = e.players[1], e.players[2]
    you.rows[1] = { kind = 1, count = 1 }
    you.rows[3] = { kind = 4, count = 3 }
    you.rows[4] = { kind = 2, count = 2 }
    you.floor = { Mo.MARKER, 5 }
    it.floor = { 3, 3, 3 }
    it.rows[1] = { kind = 2, count = 0 }
    local last = Mo.take(e, 5, 2, 1)
    check(last and e.round == 2 and e.summary and e.summary[1].gained == 2 and e.summary[1].floor == 2 and you.score == 0
        and Mo.walled(you, 1, Mo.column(1, 1)) and Mo.walled(you, 3, Mo.column(4, 3)) and you.rows[3].count == 0 and you.rows[4].count == 2 and #you.floor == 0,
        "the round ends with the last tile: full rows lay a tile and are emptied, a row not full stays, the floor is paid (a score never under 0)")
    check(e.summary[2].gained == 1 and e.summary[2].floor == 4 and it.score == 0 and e.turn == 1 and e.marker and #e.trays[1] == 4 and tiles(e) ~= nil,
        "… whoever took the marker begins the next round; the trays are filled again")

    -- the game's end
    local f = Mo.new("end")
    f.trays = { {}, {}, {}, {}, { 1 } }
    f.middle = { 0, 0, 0, 0, 0 }
    f.marker = false
    f.turn = 1
    local a = f.players[1]
    a.wall = "01111" .. "10000" .. "10000" .. "10000" .. "10000"
    a.score = 20
    f.players[2].score = 31
    local endm = Mo.take(f, 5, 1, 1)
    local rows, cols, kinds = Mo.complete(a)
    check(endm and f.over and rows == 1 and cols == 1 and kinds == 0 and f.summary.bonus[1] == 9 and a.score == 20 + 10 + 9 and f.winner == 1
        and #Mo.moves(f) == 0 and select(2, Mo.take(f, 1, 1, 1)) == "over",
        "a row across the wall filled: the game ends after that round; 2 for a row, 7 for a column, 10 for a kind; the higher score wins")

    -- whole games: the computer against itself, and against someone who plays anything
    local ended, all_kept, their_wins, rounds = 0, true, 0, 0
    for game = 1, 30 do
        local s = Mo.new("whole" .. game)
        local guard, r = 0, game
        while not s.over and guard < 1000 do
            guard = guard + 1
            local m
            if s.turn == 1 and game > 15 then
                local ms = Mo.moves(s)
                r = (r * 16807) % 2147483647
                m = ms[r % #ms + 1]
            else
                m = Mo.choose(s)
            end
            if not Mo.take(s, m.from, m.kind, m.row) then all_kept = false end
            if tiles(s) ~= "20 20 20 20 20" then all_kept = false end
        end
        if s.over then ended = ended + 1; rounds = rounds + s.round end
        if game > 15 and s.winner == 2 then their_wins = their_wins + 1 end
    end
    check(ended == 30 and all_kept, "thirty games played to the end: every move allowed, no tile lost or made (" .. string.format("%.1f", rounds / 30) .. " rounds a game)")
    check(their_wins >= 14, "the computer beats someone who plays anything (" .. their_wins .. " of 15)")

    -- the game kept, your move and the computer's, a win
    plugin.store.games.mosaic = nil
    local save_n = 0
    local real_save, real_soon = plugin.save, plugin.saveSoon
    plugin.save = function() save_n = save_n + 1 end
    plugin.saveSoon = function() save_n = save_n + 1 end
    local m, mg = Mo.state(plugin, now)
    local m2, mg2 = Mo.state(plugin, now + 5)
    check(m.played == 1 and mg.turn == 1 and mg.round == 1 and m2 == m and mg2 == mg and save_n > 0, "the board's game: kept, the same one when asked again; you begin the first")
    local k1 = mg.trays[2][1]
    local out = Mo.play(plugin, 2, k1, 3, now + 10)
    check(out and out.yours.player == 1 and #out.events >= 1 and out.events[1].move and out.events[1].move.player == 2 and mg.turn == 1,
        "your tiles laid: the computer plays at once, and it's your turn again")
    check(select(2, Mo.play(plugin, 2, k1, 3, now + 11)) == "none there", "… a tray already taken can't be taken again")
    -- to the last tile of a game you win
    mg.trays = { {}, {}, {}, {}, { 1 } }
    mg.middle = { 0, 0, 0, 0, 0 }
    mg.marker = false
    mg.players[1].wall = "01111" .. "10000" .. "10000" .. "10000" .. "10000"
    mg.players[1].rows = { { kind = 0, count = 0 }, { kind = 0, count = 0 }, { kind = 0, count = 0 }, { kind = 0, count = 0 }, { kind = 0, count = 0 } }
    mg.players[1].floor = {}
    mg.players[1].score = 62
    mg.players[2].score = 40
    local history_before = #plugin.store.games.history
    local win = Mo.play(plugin, 5, 1, 1, now + 20)
    local won_ids = {}
    for _i, a2 in ipairs(win and win.unlocked or {}) do won_ids[a2.id] = true end
    local mine, its = mg.players[1].score, mg.players[2].score
    local entry = plugin.store.games.history[1]
    check(win and mg.over and mg.winner == 1 and m.wins == 1 and m.best == mine and won_ids.mosaic and won_ids.mosaic_high and win.scored,
        "the game won (" .. mine .. " to " .. its .. "): counted, your best kept, Tile layer and Master tiler unlocked")
    check(#plugin.store.games.history == history_before + 1 and entry.k == "mosaic" and entry.s == Mo.result(mine, its) and B.kindName("mosaic") == "Mosaic",
        "in the board's history: Mosaic · " .. Mo.result(mine, its))
    check(select(2, Mo.play(plugin, 1, 1, 1, now + 30)) == "over", "over: no more moves in this game")
    local nm, ng, opening = Mo.deal(plugin, now + 40)
    check(nm.played == 2 and nm.wins == 1 and not ng.over and ng.turn == 1 and #opening >= 1 and opening[1].player == 2 and ng.players[1].score == 0,
        "New game: the loser of the last begins (the computer has played), the wins kept")
    -- a game lost isn't in the history
    ng.trays = { {}, {}, {}, {}, { 1 } }
    ng.middle = { 0, 0, 0, 0, 0 }
    ng.marker = false
    ng.players[2].wall = "11111" .. string.rep("0", 20)
    ng.players[2].score = 50
    ng.players[1].rows[1] = { kind = 0, count = 0 }
    history_before = #plugin.store.games.history
    local lost = Mo.play(plugin, 5, 1, 0, now + 50)
    check(lost and ng.over and ng.winner == 2 and nm.wins == 1 and lost.unlocked == nil and #plugin.store.games.history == history_before,
        "a game lost: not in the history, no win counted")
    plugin.store.games.mosaic.game = { players = {} }
    local fresh = select(2, Mo.state(plugin, now + 60))
    check(fresh.round == 1 and #fresh.trays == 5 and plugin.store.games.mosaic.wins == 1, "a kept game that can't be read: a new one, the wins kept")

    -- the table's words and layout
    local MS = require("gzreader_mosaicscreen")
    check(MS.kindName(1) == "black" and MS.kindName(5) == "striped"
        and MS.moveText({ from = 3, kind = 2, row = 4, count = 2, floor = 0 }) == "The computer took 2 ring tiles from tray 3 for its row 4."
        and MS.moveText({ from = 0, kind = 1, row = 2, count = 3, floor = 1, marker = true }) == "The computer took 3 black tiles from the middle (and the 1 marker) for its row 2. 1 fell to its floor."
        and MS.moveText({ from = 0, kind = 5, row = 0, count = 1, floor = 1 }) == "The computer took 1 striped tile from the middle, to its floor.",
        "the computer's move in words")
    check(MS.roundText({ round = 2, { gained = 7, floor = 2 }, { gained = 5, floor = 0 } }) == "Round 2: you +7, floor −2; the computer +5."
        and MS.overText(mg):find("You win!", 1, true) and MS.overText(ng):find("The computer wins.", 1, true)
        and #MS.describe(win, mg) == 2 and MS.rules():find("THE FLOOR", 1, true),
        "a round's scoring and the game's end in words; the rules")
    local function inside(L, sw, hh)
        local ok = L.fits and L.trays[1].x >= 0 and L.trays[5].x + L.trays[5].w <= sw
        ok = ok and L.middle.y >= L.trays[1].y + L.trays[1].h and L.theirs.label.y >= L.middle.y + L.middle.h
        ok = ok and L.theirs.x >= 0 and L.theirs.floor.x + L.small * 7 <= sw and L.mine.label.y >= L.theirs.y + L.small * 5
        ok = ok and L.mine.x >= 0 and L.mine.wall_x + L.cell * 5 <= sw and L.mine.floor.y >= L.mine.y + L.cell * 5
        ok = ok and L.notes.y >= L.mine.floor.y + L.tile and L.buttons.rules.y >= L.notes.y + L.notes.h and L.buttons.new.x + L.buttons.new.w <= sw
        return ok and L.buttons.rules.y + L.buttons.rules.h <= hh
    end
    check(inside(MS.layout(1072, 1448, function(v) return v * 2 end, false), 1072, 1448) and inside(MS.layout(600, 800, function(v) return v end, true), 600, 800)
        and inside(MS.layout(758, 1024, function(v) return math.floor(v * 1.3) end, false), 758, 1024),
        "the table's layout on a Paperwhite, a Kindle 3 and a Kindle Touch-sized screen: trays, the middle, both boards, the lines and the buttons, nothing over anything or off the screen")
    plugin.save, plugin.saveSoon = real_save, real_soon
end

print("== hangman")
do
    local H = require("gzreader_hangman")
    check(H.clean("  ice   cream ") == "ICE CREAM" and select(2, H.clean("né")) == "letters" and select(2, H.clean("it's")) == "letters"
        and select(2, H.clean("ab")) == "short" and select(2, H.clean("a b")) == "short" and select(2, H.clean(string.rep("A", 25))) == "long"
        and H.clean(string.rep("A", 24)) ~= nil, "a word: capitals, single spaces; only A to Z; 3 letters to 24 characters")
    local w = "ICE CREAM"
    local g = H.new(#w, H.gaps(w))
    check(g.show == "___ _____" and g.len == 9 and g.tried == "" and g.misses == 0 and H.left(g) == 8, "a new game: a dash a letter, the gap between the words left open")
    local r = H.apply(g, "E", H.places(w, "E"))
    check(r.hit and #r.places == 2 and g.show == "__E __E__" and g.misses == 0, "E: shown at both its places")
    r = H.apply(g, "Z", H.places(w, "Z"))
    check(not r.hit and g.misses == 1 and H.wrong(g) == "Z" and g.tried == "EZ", "Z: not in the word: one part of the figure")
    check(select(2, H.apply(g, "E", {})) == "again" and select(2, H.apply(g, "e", {})) == "letter" and select(2, H.apply(g, "EE", {})) == "letter", "a letter guessed already, or something that isn't one: not taken")
    check(H.apply(g, "Q", { 4, 99, 3 }).hit == false and g.show == "__E __E__", "places that are a gap, shown already or off the word aren't filled (and a guess with none of its own is a miss)")
    for l in ("ICRA"):gmatch(".") do r = H.apply(g, l, H.places(w, l)) end
    check(not g.over and g.show == "ICE CREA_", "…letter by letter")
    r = H.apply(g, "M", H.places(w, "M"))
    check(r.won and g.over and g.won and g.show == w and select(2, H.apply(g, "B", {})) == "over", "the last letter: won; no guess after that")
    local l = H.new(3, {})
    local last
    for ch in ("QWXYZV"):gmatch(".") do last = H.apply(l, ch, {}) end
    check(last.lost and l.over and l.won == false and l.misses == H.MISSES and H.MISSES == 6, "six wrong letters: lost")
    -- what the hub keeps, and back
    local kept = H.keep(w)
    check(#kept.E == 2 and kept.E[1] == 3 and kept.E[2] == 7 and kept[" "] == nil and H.fromKeep(kept, #w) == w
        and H.fromKeep({ A = { 1 }, B = { 1 } }, 3) == nil and H.fromKeep({ ab = { 1 } }, 3) == nil, "the word as the hub keeps it: each letter's places, and back to the word")
    -- the game kept: a word from the board's themes, its theme the hint; a win in the history
    plugin.store.games.hangman = nil
    local m, k = H.state(plugin)
    local theme_ok = false
    for _i, t in ipairs(require("gzreader_gamewords").THEMES) do
        if t.title == k.hint then for _j, pair in ipairs(t.words) do if pair[1] == k.word then theme_ok = true end end end
    end
    check(m.played == 1 and theme_ok and k.g.len == #k.word and not H.begun(k) and GS.standing(plugin, "hangman") == "none", "on your own: a word from one of the board's themes, the theme its hint")
    local hist = #plugin.store.games.history
    local seen, out = {}, nil
    for ch in k.word:gmatch(".") do if not seen[ch] then seen[ch] = true; out = H.play(plugin, ch) end end
    local h = plugin.store.games.history[1]
    check(out.won and m.wins == 1 and #plugin.store.games.history == hist + 1 and h.k == "hangman" and h.s == k.word .. ", no wrong letters"
        and plugin.store.games.stats.hangman_clean == 1 and plugin.store.games.unlocked.hangman and plugin.store.games.unlocked.hangman_clean
        and GS.standing(plugin, "hangman") == "done" and select(2, H.play(plugin, "A")) == "over",
        "every letter guessed, none wrong: won, in the history, the Off the hook and Not one wrong trophies")
    local _m2, k2 = H.deal(plugin, now + 99)
    H.play(plugin, k2.word:sub(1, 1))
    check(m.played == 2 and GS.standing(plugin, "hangman") == "started" and GS.inPlay(plugin) >= 1, "New game: another word; a letter guessed: the card says Started")
    -- the screen's rows for a long word, and what's kept is plain enough for JSON (strings, numbers)
    local HS = require("gzreader_hangmanscreen")
    local rows, longest = HS.rows("___ ____ _______ ___", 13)
    check(#rows == 2 and rows[1][1] == 1 and rows[1][2] == 8 and rows[2][1] == 10 and rows[2][2] == 20 and longest == 11, "a few words: broken between words when they don't fit a row")
    local plain = true
    for _key, v in pairs(k2.g) do if type(v) == "table" then plain = false end end
    check(plain and k2.g.n == nil, "the game kept is strings and numbers (it's also sent as JSON to your other devices)")
end

print("== battleship")
do
    local Bs = require("gzreader_battleship")
    local R = Pz.rng("battleship test")
    local all_valid = true
    for _i = 1, 60 do
        local f = Bs.random(R)
        local n = 0
        for _c in pairs(Bs.lookup(f)) do n = n + 1 end
        if not Bs.valid(f) or n ~= Bs.TOTAL or not Bs.valid(Bs.fromKeep(Bs.keep(f))) then all_valid = false end
    end
    check(all_valid and Bs.TOTAL == 17 and #Bs.SHIPS == 5, "a fleet placed by chance: five ships in straight lines, 17 squares, none over another; kept by the hub and back the same")
    check(Bs.name(1) == "A1" and Bs.name(34) == "D4" and Bs.name(100) == "J10" and Bs.name(0) == nil and Bs.name(101) == nil and Bs.name(3.5) == nil, "squares are named by column letter and row number")
    local fleet = { { id = 1, cells = { 1, 2, 3, 4, 5 } }, { id = 2, cells = { 11, 21, 31, 41 } }, { id = 3, cells = { 55, 56, 57 } }, { id = 4, cells = { 78, 88, 98 } }, { id = 5, cells = { 99, 100 } } }
    local wrap = { { id = 1, cells = { 8, 9, 10, 11, 12 } }, fleet[2], fleet[3], fleet[4], fleet[5] }
    local over = { fleet[1], { id = 2, cells = { 1, 11, 21, 31 } }, fleet[3], fleet[4], fleet[5] }
    check(Bs.valid(fleet) and not Bs.valid(wrap) and not Bs.valid(over) and not Bs.valid({ fleet[1], fleet[2] })
        and Bs.fromKeep({ ["1"] = 9 }) == nil and Bs.fromKeep({ x = 1 }) == nil,
        "not a fleet: a ship round the edge of the sea, one over another, a ship missing")
    local sea, at = Bs.sea(), Bs.lookup(fleet)
    local r = Bs.mark(sea, 50, at[50])
    check(r.hit == false and Bs.shot(sea, 50) == "miss" and sea.count == 1 and select(2, Bs.mark(sea, 50, nil)) == "again" and select(2, Bs.mark(sea, 0, nil)) == "off", "a shot at water: a miss; the same square twice, or off the sea: not taken")
    r = Bs.mark(sea, 99, at[99])
    check(r.hit and not r.sunk and Bs.shot(sea, 99) == "hit" and Bs.hits(sea, 5) == 1 and not Bs.isSunk(sea, 5), "a shot at the Destroyer: a hit")
    r = Bs.mark(sea, 100, at[100])
    check(r.hit and r.sunk and r.ship == 5 and not r.won and sea.down == 1 and Bs.isSunk(sea, 5) and Bs.shipName(5) == "Destroyer", "its other square: sunk, and named")
    local last
    for c, id in pairs(at) do if id ~= 5 then last = Bs.mark(sea, c, id) or last end end
    check(sea.down == 5 and Bs.hitCount(sea) == 17 and #sea.s == 100, "every ship sunk: 17 hits")
    local won = 0
    for c = 1, 100 do local s2 = Bs.sea(); for c2, id in pairs(at) do local w = Bs.mark(s2, c2, id); if w.won then won = won + 1 end end; if c > 1 then break end end
    check(won == 2 and last ~= nil, "the shot that sinks the last ship wins (once a game)")
    -- the computer: hunts on the chequer, then finishes what it hit
    local worst, total = 0, 0
    for game = 1, 30 do
        local Rg = Pz.rng("computer " .. game)
        local f, s2 = Bs.random(Rg), Bs.sea()
        local look = Bs.lookup(f)
        while s2.down < 5 do
            local c = Bs.choose(s2, Rg)
            assert(c and not Bs.shot(s2, c))
            Bs.mark(s2, c, look[c])
        end
        worst, total = math.max(worst, s2.count), total + s2.count
    end
    check(worst <= 100 and total / 30 < 70, "the computer sinks a fleet in " .. math.floor(total / 30) .. " shots on average over 30 games (never the same square twice; " .. worst .. " at most)")
    local hunt = Bs.sea()
    Bs.mark(hunt, 45, 3)
    local next_to = { [35] = true, [55] = true, [44] = true, [46] = true }
    local c1 = Bs.choose(hunt, R)
    Bs.mark(hunt, 46, 3)
    local c2 = Bs.choose(hunt, R)
    check(next_to[c1] and (c2 == 44 or c2 == 47), "after a hit it fires beside it; after two in a line, along the line (" .. Bs.name(c1) .. ", " .. Bs.name(c2) .. ")")
    -- the game kept: you fire, the computer fires back; Move my fleet until the first shot
    plugin.store.games.battleship = nil
    local m, g = Bs.state(plugin)
    check(m.played == 1 and Bs.valid(g.mine) and Bs.valid(g.theirs) and not Bs.begun(g) and GS.standing(plugin, "battleship") == "none", "on your own: both fleets placed by chance")
    local before = Bs.keep(g.mine)
    local moved = Bs.shuffle(plugin, now + 5)
    local same = true
    for key, id in pairs(Bs.keep(g.mine)) do if before[key] ~= id then same = false end end
    check(moved and not same and Bs.valid(g.mine), "Move my fleet: another arrangement")
    local theirs = Bs.lookup(g.theirs)
    local water
    for c = 1, 100 do if not theirs[c] then water = c; break end end
    local out = Bs.play(plugin, water, now + 6)
    check(out.yours.hit == false and out.theirs and g.out.count == 1 and g.back.count == 1 and Bs.begun(g) and not Bs.shuffle(plugin)
        and GS.standing(plugin, "battleship") == "started" and select(2, Bs.play(plugin, water)) == "again",
        "your shot, then the computer's; the fleet can't be moved after the first shot")
    local hist = #plugin.store.games.history
    for c, _id in pairs(theirs) do if not g.over then out = Bs.play(plugin, c, now + 7) end end
    local h = plugin.store.games.history[1]
    check(g.over and g.winner == Bs.YOU and out.yours.won and out.theirs == nil and m.wins == 1 and m.best == g.out.count and #plugin.store.games.history == hist + 1
        and h.k == "battleship" and h.s == "in " .. g.out.count .. " shots" and plugin.store.games.unlocked.battleship and GS.standing(plugin, "battleship") == "done"
        and select(2, Bs.play(plugin, 1)) == "over",
        "its whole fleet sunk: won (the computer doesn't fire back), in the history with the shots it took, the Admiral trophy")
    -- the computer wins: said, and not a win
    local _m3, g3 = Bs.deal(plugin, now + 50)
    local wins = m.wins
    local t3, safe = Bs.lookup(g3.theirs), {}
    for c = 1, 100 do if not t3[c] then safe[#safe + 1] = c end end
    local i = 0
    while not g3.over and i < #safe do i = i + 1; Bs.play(plugin, safe[i], now + 51) end
    local BS = require("gzreader_battleshipscreen")
    check(g3.over and g3.winner == Bs.COMPUTER and m.wins == wins and BS.overText(g3):find("The computer sank your whole fleet", 1, true)
        and BS.shotText({ cell = 34, hit = true, sunk = true, ship = 2 }, true) == "D4: a hit. You sank its Battleship!"
        and BS.shotText({ cell = 1, hit = false }, false) == "The computer fired at A1: a miss.",
        "the computer sinks yours first: it wins (in " .. g3.back.count .. " shots), and the board says so")
    -- the layout: a sea of ten squares that fits, your own small under it, on a small screen and a big one
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 } }) do
        local L = BS.layout(sz[1], sz[2], function(n) return math.floor(n * sz[1] / 600) end, false)
        local b = BS.buttons(L, sz[1], { "rules", "shuffle", "place", "new" })
        check(L.fits and L.sea.x >= L.axis and L.sea.x + L.sea.c * 10 <= sz[1] and L.own.y >= L.sea.y + L.sea.c * 10 and L.own.y + L.own.c * 10 <= L.buttons_y
            and L.notes.x > L.own.x + L.own.c * 10 and L.notes.x + L.notes.w <= sz[1] and b.new.x + b.new.w <= sz[1] and b.rules.x >= 0,
            sz[1] .. " × " .. sz[2] .. ": their sea, yours under it with the notes beside, four buttons across")
    end
    -- the ships are drawn as ships, seen from above (the owner, 2026-12-21: "can you make battleship show actual ships"):
    -- a hull full in the middle, pointed at the bow and round at the stern; a submarine round at both ends; a carrier's deck
    local hull = BS.hullAt
    check(hull("hull", -1, 100, 20) == 0 and hull("hull", 101, 100, 20) == 0 and hull("hull", 50, 100, 20) == 1 and hull("hull", 99.9, 100, 20) < 0.1
        and hull("hull", 0, 100, 20) >= 0.6 and hull("hull", 90, 100, 20) < hull("hull", 85, 100, 20) and hull("sub", 0, 100, 20) == 0 and hull("sub", 100, 100, 20) == 0
        and hull("sub", 50, 100, 20) == 1 and hull("deck", 100, 100, 20) > 0.5 and hull("deck", 0, 100, 20) >= 0.8 and hull("deck", 50, 100, 20) == 1,
        "a hull's shape: pointed at the bow, round at the stern; a submarine's round at both ends; a carrier's deck nearly square")
    local order, lies_down = BS.lie({ 34, 14, 24 })
    check(table.concat(order, " ") == "14 24 34" and lies_down == true and select(2, BS.lie({ 7, 5, 6 })) == false and #BS.SHIPS == 5,
        "which way a ship lies, from its squares in any order")
    -- what a sea shows: your own fleet whole; of theirs only what's sunk (where it lay is where the hits are), till the rest is shown
    local sea9 = Bs.sea()
    Bs.mark(sea9, 1, 5)
    Bs.mark(sea9, 2, 5)
    Bs.mark(sea9, 50, 3)
    Bs.mark(sea9, 77, nil)
    local theirs9 = BS.shipsToShow(sea9, nil)
    local fleet9 = { { id = 1, cells = { 21, 22, 23, 24, 25 } }, { id = 2, cells = { 60, 70, 80, 90 } }, { id = 3, cells = { 50, 49, 48 } },
        { id = 4, cells = { 91, 92, 93 } }, { id = 5, cells = { 1, 2 } } }
    local mine9 = BS.shipsToShow(sea9, fleet9)
    check(#theirs9 == 1 and theirs9[1].id == 5 and table.concat(theirs9[1].cells, " ") == "1 2" and theirs9[1].sunk == true
        and #mine9 == 5 and mine9[5].sunk == true and mine9[3].sunk == false and mine9[1].sunk == false,
        "of a hidden fleet only the sunk ships are shown, lying where their hits are; a fleet that's shown is shown whole")
    -- drawn on a canvas that remembers each dot: a ship stays inside its own squares, covers the middle of each, and
    -- leaves the corners of its bow clear (it's pointed); a sunk one is black
    local BBm9 = require("ffi/blitbuffer")
    local was9 = { BBm9.gray, BBm9.COLOR_BLACK, BBm9.COLOR_WHITE }
    BBm9.gray, BBm9.COLOR_BLACK, BBm9.COLOR_WHITE = function(v) return "grey " .. v end, "black", "white"
    package.loaded["gzreader_battleshipscreen"] = nil
    local BSp = require("gzreader_battleshipscreen")
    local function canvas9()
        local bb = { px = {} }
        function bb.paintRect(self, x, y, w, tall, colour)
            for yy = y, y + tall - 1 do for xx = x, x + w - 1 do self.px[xx .. "," .. yy] = colour end end
        end
        return bb
    end
    local X9, Y9, c9 = 100, 200, 40
    local drawn9 = {}
    for _i, case in ipairs({ { 1, { 23, 24, 25, 26, 27 } }, { 2, { 38, 8, 18, 28 } }, { 3, { 61, 62, 63 } }, { 4, { 91, 81, 71 } }, { 5, { 99, 100 } } }) do
        local id, cells = case[1], case[2]
        local sorted, down = BSp.lie(cells)
        local bb = canvas9()
        BSp.drawShip(bb, X9, Y9, c9, id, cells, false)
        local row_a, col_a = math.floor((sorted[1] - 1) / 10), (sorted[1] - 1) % 10
        local row_b, col_b = math.floor((sorted[#sorted] - 1) / 10), (sorted[#sorted] - 1) % 10
        local left, top, right, bottom = X9 + col_a * c9, Y9 + row_a * c9, X9 + (col_b + 1) * c9 - 1, Y9 + (row_b + 1) * c9 - 1
        local inside, any = true, false
        for key in pairs(bb.px) do
            local px, py = key:match("^(%-?%d+),(%-?%d+)$")
            px, py = tonumber(px), tonumber(py)
            any = true
            if px < left or px > right or py < top or py > bottom then inside = false end
        end
        local middles = true
        for _j, cell in ipairs(sorted) do
            local mx, my = X9 + ((cell - 1) % 10) * c9 + c9 / 2, Y9 + math.floor((cell - 1) / 10) * c9 + c9 / 2
            if not bb.px[mx .. "," .. my] then middles = false end
        end
        -- (the bow: right when it lies across, up when it lies down the sea; a submarine is round at its stern too)
        local bow1, bow2, stern1
        if down then bow1, bow2, stern1 = bb.px[(left + 2) .. "," .. (top + 2)], bb.px[(right - 2) .. "," .. (top + 2)], bb.px[(left + 2) .. "," .. (bottom - 2)]
        else bow1, bow2, stern1 = bb.px[(right - 2) .. "," .. (top + 2)], bb.px[(right - 2) .. "," .. (bottom - 2)], bb.px[(left + 2) .. "," .. (top + 2)] end
        if any and inside and middles and bow1 == nil and bow2 == nil and stern1 == nil then drawn9[#drawn9 + 1] = id end
    end
    check(table.concat(drawn9, " ") == "1 2 3 4 5", "each ship is drawn inside its own squares, over the middle of each, with its corners clear (drawn right: " .. table.concat(drawn9, " ") .. ")")
    local afloat9, sunk9, tiny9 = canvas9(), canvas9(), canvas9()
    BSp.drawShip(afloat9, 0, 0, c9, 2, { 1, 2, 3, 4 }, false)
    BSp.drawShip(sunk9, 0, 0, c9, 2, { 1, 2, 3, 4 }, true)
    BSp.drawShip(tiny9, 0, 0, 10, 2, { 1, 2, 3, 4 }, false)
    local greys9, blacks9, kinds9 = 0, 0, {}
    for _k, colour in pairs(afloat9.px) do if colour == "grey 0.36" then greys9 = greys9 + 1 end end
    for _k, colour in pairs(sunk9.px) do if colour == "black" then blacks9 = blacks9 + 1 end end
    for _k, colour in pairs(tiny9.px) do kinds9[colour] = true end
    local n_kinds9 = 0
    for _k in pairs(kinds9) do n_kinds9 = n_kinds9 + 1 end
    check(greys9 > c9 * c9 and blacks9 > greys9 and sunk9.px["20,20"] ~= nil and afloat9.px["20,20"] ~= nil and n_kinds9 == 2,
        "afloat a ship is grey inside a black edge, with its turrets; sunk it's black; on squares too small for turrets it's just the hull")
    BBm9.gray, BBm9.COLOR_BLACK, BBm9.COLOR_WHITE = was9[1], was9[2], was9[3]
    package.loaded["gzreader_battleshipscreen"] = BS
end

print("== five letters")
do
    local W5 = require("gzreader_wordguess")
    local list, set = W5.words()
    local ok5 = #list >= 300
    for _i, w in ipairs(list) do if #w ~= 5 or w:find("[^A-Z]") then ok5 = false end end
    check(ok5 and set.CRANE and W5.TRIES == 6, #list .. " hidden words, each five capital letters, none twice; six tries")
    check(W5.marks("CRANE", "CRANE") == "ggggg" and W5.marks("CRANE", "NACRE") == "yyyyg" and W5.marks("CRANE", "SOLID") == "....."
        and W5.marks("ALLOW", "LLAMA") == "ygy.." and W5.marks("SHEEP", "EERIE") == "yy..." and W5.marks("ABBEY", "BABES") == "yygg.",
        "a guess marked: in its place, elsewhere, not in the word; a letter the word has once is marked once (those in place first)")
    local real_path = require("gzreader_wordtiles").wordsPath
    require("gzreader_wordtiles").wordsPath = function() return "/nonexistent/words.txt" end
    check(W5.clean(" crane ") == "CRANE" and select(2, W5.clean("cran")) == "short" and select(2, W5.clean("cr4ne")) == "short" and W5.clean("zzzzz") == "ZZZZZ",
        "a guess: five letters, capitals; without Word Tiles' list on the device any five letters are taken")
    local wl = os.tmpname()
    local f = io.open(wl, "w"); f:write("aback\nquirk\nzesty\n"); f:close()
    require("gzreader_wordtiles").forgetWords()
    require("gzreader_wordtiles").wordsPath = function() return wl end
    check(W5.clean("quirk") == "QUIRK" and select(2, W5.clean("zzzzz")) == "word" and W5.clean("crane") == "CRANE",
        "with Word Tiles' list there: its words and the game's own are guesses, anything else isn't")
    require("gzreader_wordtiles").wordsPath = function() return "/nonexistent/words.txt" end
    require("gzreader_wordtiles").forgetWords()
    os.remove(wl)
    local put_back = function() require("gzreader_wordtiles").wordsPath = real_path; require("gzreader_wordtiles").forgetWords() end
    plugin.store.games.wordguess = nil
    local m, k = W5.state(plugin)
    check(m.played == 1 and set[k.answer] and #k.guesses == 0 and GS.standing(plugin, "wordguess") == "none", "a new game: one of the hidden words, no guesses")
    local wrong
    for _i, w in ipairs(list) do if w ~= k.answer then wrong = w; break end end
    local out = W5.play(plugin, wrong)
    check(out and #out.marks == 5 and not out.won and #k.guesses == 1 and GS.standing(plugin, "wordguess") == "started" and select(2, W5.play(plugin, "ab")) == "short"
        and W5.letters(k)[wrong:sub(1, 1)] ~= nil, "a guess that isn't it: marked, the game goes on; the keyboard knows its letters")
    local hist = #plugin.store.games.history
    out = W5.play(plugin, k.answer, now + 3)
    local h = plugin.store.games.history[1]
    check(out.won and k.over and m.wins == 1 and m.run == 1 and #plugin.store.games.history == hist + 1 and h.k == "wordguess" and h.s == k.answer .. ", in 2"
        and plugin.store.games.unlocked.wordguess and plugin.store.games.unlocked.wordguess_quick and select(2, W5.play(plugin, "CRANE")) == "over"
        and GS.standing(plugin, "wordguess") == "done", "the word in two tries: won, in the history, the Got it and In three trophies")
    local _m2, k2 = W5.deal(plugin, now + 9)
    local miss
    for _i, w in ipairs(list) do if w ~= k2.answer then miss = w; break end end
    local last
    for _i = 1, 6 do last = W5.play(plugin, miss) end
    check(last.lost and k2.over and not k2.won and m.run == 0 and m.wins == 1, "six guesses, none it: lost, and the wins in a row start again")
    local WS5 = require("gzreader_wordguessscreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 } }) do
        local L = WS5.layout(sz[1], sz[2], function(n) return math.floor(n * sz[1] / 600) end, false)
        local kd, ke, kq, kp = L.keys["<"], L.keys[">"], L.keys.Q, L.keys.P
        check(L.fits and L.grid.y >= L.banner_h and L.grid.y + L.grid.c * 6 <= L.note.y and L.note.y + L.note.h <= kq.y and kq.x >= 0 and kp.x + kp.w <= sz[1]
            and kd.w > kq.w and ke.x + ke.w <= sz[1] and ke.y + ke.h <= L.buttons.rules.y,
            sz[1] .. " × " .. sz[2] .. ": six rows of five, the note, the keyboard (Delete and Enter wider) and the buttons, none over another")
    end
    put_back()
    check(WS5.overText({ won = true, answer = "CRANE", guesses = { 1 } }) == "CRANE, first try! You win!" and WS5.overText({ won = false, answer = "CRANE", guesses = {} }) == "Six tries. The word was CRANE."
        and WS5.whyText("word") == "That isn't in the word list.", "what the board says at the end, and for a guess that isn't a word")
end

print("== five letters with two (gzreader_wordguessroom.lua)")
do
    local saved_hg, Json = package.loaded["gzreader_hubgames"], require("gzreader_json")
    local had_list = Json.list
    Json.list = Json.list or function(t) return t end
    local names = { [1] = "Will", [2] = "Maya", [3] = "Sam" }
    package.loaded["gzreader_hubgames"] = {
        name = function(id) return names[tonumber(id)] or "Someone" end,
        namesOf = function(who, except)
            local l = {}
            for _i, id in ipairs(who or {}) do if tonumber(id) ~= except then l[#l + 1] = names[tonumber(id)] end end
            return table.concat(l, " and ")
        end,
        guest = function() return nil end,
        roomStore = function(p) p.store.games = p.store.games or {}; return p.store.games end,
    }
    package.loaded["gzreader_wordguessroom"] = nil
    local R = require("gzreader_wordguessroom")
    local function game(more)
        local g = { id = 9, by = 1, players = { 1 }, setup = R.setup(), keeps = true, matches = true, state = "playing" }
        for k, v in pairs(more or {}) do g[k] = v end
        return g
    end
    local su = R.setup()
    check(su.rules == 1 and su.seats == 2 and su.tries == 6 and R.TURNS == false and R.KIND == "wordguess", "its setup: two seats, six tries, no turns")
    check(select(2, R.new(game({ matches = false }), 1)) == "hub_older" and select(2, R.new(game({ keeps = false }), 1)) == "hub_older"
        and select(2, R.new(game({ setup = { rules = 2 } }), 1)) == "rules_newer" and select(2, R.new(game({ setup = {} }), 1)) == "rules_older",
        "a hub that doesn't mark guesses, or a game of other rules: not opened, and why")
    -- Will's Kindle (1) and Maya's (2), told the same events
    local will, maya = R.new(game({ my_keep = { w = { match = "CRANE" } } }), 1), R.new(game({ players = { 1, 2 }, my_keep = { w = { match = "ROBOT" } } }), 2)
    local function tell(events, more)
        local out = {}
        for i, room in ipairs({ will, maya }) do
            local d = { events = events }
            for k, v in pairs(more or {}) do d[k] = v end
            out[i] = R.apply(room, d)
        end
        return out[1], out[2]
    end
    check(R.labels(will).status == "Choose a five-letter word for whoever joins to guess." and R.view(will).typing == "choose" and R.mayChoose(will) and not R.mayGuess(will)
        and R.wordOf(will, 1) == "CRANE" and R.wordOf(will, 2) == nil and #R.waitingOn(will) == 1,
        "a new game: you choose a word first (your own is yours to see, on your own Kindle)")
    local lw, lm = tell({ { seq = 1, kind = "word", by = 1, body = { len = 5 } }, { seq = 2, kind = "join", by = 2 } })
    check(lw[1] == "Maya joined." and lm[1] == "Will has chosen a word." and R.labels(will).status == "Maya is choosing a word for you."
        and R.labels(maya).status == "Choose a five-letter word for Will to guess." and R.view(will).typing == nil and R.view(maya).typing == "choose"
        and R.labels(will).banner == "with Maya · your word: CRANE" and table.concat(R.waitingOn(will), ",") == "2" and R.mayResign(will),
        "Will's word chosen, Maya joins: it waits on Maya's word (" .. R.labels(will).status .. ")")
    tell({ { seq = 3, kind = "word", by = 2, body = { len = 5 } } })
    check(R.mayGuess(will) and R.mayGuess(maya) and R.view(will).typing == "guess" and R.labels(will).status == "Guess Maya's word: 6 guesses left."
        and table.concat(R.waitingOn(will), ",") == "1,2" and R.glanceKey(R.glance(will)) == "0,0|1,2|nil",
        "both words chosen: each guesses in their own time; the game waits on both")
    -- a second word from the same person changes nothing
    tell({ { seq = 4, kind = "word", by = 2, body = { len = 5 } } })
    check(#will.chosen == 2, "a word chosen twice counts once")
    lw, lm = tell({ { seq = 5, kind = "move", by = 1, body = { g = "BOOTH", found = "ygyy." } } })
    check(#lw == 0 and lm[1] == "Will guessed BOOTH: 1 in place, 3 elsewhere." and will.rows[1][1].marks == "ygyy." and R.view(will).known.O == "g" and R.view(will).known.H == "."
        and R.view(maya).their_rows[1].word == "BOOTH" and #R.view(will).their_rows == 0 and R.labels(will).status == "Guess Maya's word: 5 guesses left.",
        "a guess, marked by the hub: on your own rows (the keyboard takes each letter's best mark), and small on the other's board (" .. tostring(lm[1]) .. ")")
    check(R.marksText("ggggg") == "that's it" and R.marksText(".....") == "nothing" and R.marksText("g....") == "1 in place" and R.marksText(".yy..") == "2 elsewhere"
        and R.tally(nil) == "didn't get it" and R.tally(1) == "1 guess" and R.tally(4) == "4 guesses", "how a guess's marks and a score are said")
    tell({ { seq = 6, kind = "move", by = 2, body = { g = "REACT", found = "yygy." } }, { seq = 7, kind = "move", by = 1, body = { g = "ROBOT", found = "ggggg" } } })
    check(will.done[1] == "won" and R.score(will, 1) == 2 and R.winner(will) == nil and not R.over(will) and not R.mayGuess(will) and R.view(will).typing == nil
        and R.labels(will).status == "You got it in 2 guesses. Maya is still guessing your word." and table.concat(R.waitingOn(will), ",") == "2"
        and R.glance(will).tries[1] == 2 and R.glance(will).tries[2] == 1 and R.glance(will).winner == nil and not R.mayResign(will) and R.mayResign(maya),
        "Will gets it in two: he waits while Maya goes on guessing (the game waits on her alone; she may give up, he has nothing to give up)")
    -- a guess of Will's after he's finished isn't counted
    tell({ { seq = 8, kind = "move", by = 1, body = { g = "CRANE", found = "....." } }, { seq = 9, kind = "move", by = 2, body = { g = "CRATE", found = "ggg.g" } } })
    check(#will.rows[1] == 2 and #maya.rows[1] == 2 and #will.rows[2] == 2, "a guess from someone who has finished isn't taken")
    tell({ { seq = 10, kind = "move", by = 2, body = { g = "CRANE", found = "ggggg" } } })
    check(R.winner(will) == 1 and R.winner(maya) == 1 and R.over(will) and R.settled(maya) and R.result(will).winner == 1 and R.result(will).tries[1] == 2 and R.result(will).tries[2] == 3,
        "Maya gets it in three: Will took fewer guesses and wins, on both Kindles")
    check(R.result(maya).tries[2] == 3 and R.overText(will) == "You win! You: 2 guesses. Maya: 3 guesses." and R.overText(maya) == "Will wins. You: 3 guesses. Will: 2 guesses."
        and R.glance(maya).winner == 1 and #R.waitingOn(maya) == 0 and R.wordOf(maya, 1) == nil,
        "…said on each (" .. R.overText(will) .. "); the other's word isn't on a Kindle until the hub shows it")
    tell({}, { state = "over", kept = { ["1"] = { w = { match = "CRANE" } }, ["2"] = { w = { match = "ROBOT" } } }, result = { winner = 1 } })
    check(R.wordOf(maya, 1) == "CRANE" and R.wordOf(will, 2) == "ROBOT" and R.overText(maya) == "Will wins. You: 3 guesses. Will: 2 guesses. Will's word was CRANE.",
        "the game over at the hub: both words shown")
    -- the same number of guesses, or neither: a draw; one alone: theirs
    local function played(a_rows, b_rows)
        local room = R.new(game({ players = { 1, 2 } }), 1)
        local ev = { { seq = 1, kind = "word", by = 1, body = {} }, { seq = 2, kind = "word", by = 2, body = {} } }
        for who, rows in ipairs({ a_rows, b_rows }) do
            for _i, marks in ipairs(rows) do ev[#ev + 1] = { seq = #ev + 1, kind = "move", by = who, body = { g = "CRANE", found = marks } } end
        end
        R.apply(room, { events = ev })
        return room
    end
    local miss6 = { ".....", ".....", ".....", ".....", ".....", "....." }
    local draw, neither, one = played({ ".....", "ggggg" }, { "y....", "ggggg" }), played(miss6, miss6), played(miss6, { ".....", ".....", ".....", ".....", ".....", "ggggg" })
    check(R.winner(draw) == 0 and R.overText(draw) == "A draw. You: 2 guesses. Maya: 2 guesses." and R.winner(neither) == 0 and neither.done[1] == "lost"
        and R.overText(neither) == "A draw. You: didn't get it. Maya: didn't get it." and R.winner(one) == 2 and R.score(one, 1) == nil and R.result(one).tries[1] == 0 and R.result(one).tries[2] == 6,
        "the same number of guesses, or neither getting it: a draw; six tries and not it: that one has lost to whoever got it")
    local stuck = played(miss6, { "....." })
    check(R.labels(stuck).status == "No more guesses. You'll see the word when Maya has finished." and not R.over(stuck) and table.concat(R.waitingOn(stuck), ",") == "2",
        "out of guesses while the other still plays: told to wait")
    -- giving up, a closed game, a guess the hub didn't mark, someone watching
    local gave = played({ "....." }, {})
    R.apply(gave, { events = { { seq = 9, kind = "resign", by = 2, body = { by = 2 } } } })
    check(R.over(gave) and gave.resigned == 2 and R.overText(gave) == "Maya gave up." and R.glance(gave).winner == 1 and not R.mayResign(gave), "Maya gives up: over, Will's game")
    local shut = played({}, {})
    R.apply(shut, { events = { { seq = 9, kind = "closed", by = 1 } } })
    check(R.over(shut) and R.overText(shut) == "This game was closed on the hub. Nobody wins." and R.glance(shut).winner == 0, "a game closed on the hub: over, nobody's, and it says so")
    local odd = played({}, {})
    local odd_said = R.apply(odd, { events = { { seq = 9, kind = "move", by = 2, body = { g = "CRANE" } } } })
    check(odd.broken == true and odd_said[1]:find("doesn't follow this GZreader's rules", 1, true) and not R.mayGuess(odd) and R.labels(odd).status == "This game can't go on here." and #R.waitingOn(odd) == 0,
        "a guess without the hub's marks: the game can't be followed, and says so")
    local seen = R.new(game({ players = { 1, 2 } }), 3)
    R.apply(seen, { events = { { seq = 1, kind = "word", by = 1, body = {} }, { seq = 2, kind = "word", by = 2, body = {} }, { seq = 3, kind = "move", by = 1, body = { g = "CRANE", found = "g...." } } } })
    check(not R.playing(seen) and R.labels(seen).status == "You're watching this game." and R.view(seen).typing == nil and #R.view(seen).their_rows == 0 and not R.mayResign(seen),
        "someone not in the game watches: nothing to type")
    -- the word to hide: one the other can guess
    local WT = require("gzreader_wordtiles")
    local real_path = WT.wordsPath
    WT.wordsPath = function() return "/nonexistent/words.txt" end
    WT.forgetWords()
    check(R.cleanSecret(" crane ") == "CRANE" and select(2, R.cleanSecret("cran")) == "short" and select(2, R.cleanSecret("cr4ne")) == "short" and select(2, R.cleanSecret("zzzzz")) == "list"
        and R.wordWhy("list"):find("everyday word", 1, true) and R.wordWhy("short") == "Five letters make a word.",
        "a word to hide: one of GZreader's own; without Word Tiles' list on the Kindle nothing else (the other couldn't guess it)")
    local wl = os.tmpname()
    local f = io.open(wl, "w"); f:write("aback\nquirk\nzesty\n"); f:close()
    WT.forgetWords()
    WT.wordsPath = function() return wl end
    check(R.cleanSecret("quirk") == "QUIRK" and select(2, R.cleanSecret("zzzzz")) == "word" and R.cleanSecret("crane") == "CRANE" and R.wordWhy("word") == "That isn't in the word list.",
        "with Word Tiles' list there: any word in it")
    WT.wordsPath = real_path
    WT.forgetWords()
    os.remove(wl)
    -- what's kept, and the lists
    local p5 = { store = { games = {} }, save = function() end }
    R.keep(p5, will)
    local kept_over = p5.store.games.wordguess_room
    R.keep(p5, stuck)
    check(kept_over == nil and p5.store.games.wordguess_room.id == 9 and next(p5.store.games.wordguess_room, "id") == nil, "kept: the game's number while it's going, nothing once it's over; never a word")
    package.loaded["gzreader_gamefriends"] = nil
    local GF = require("gzreader_gamefriends")
    local now5 = 500000
    local list5 = {
        { id = 1, kind = "wordguess", by = 2, players = { 2, 1 }, invited = {}, updated = now5 - 100, state = "playing", glance = { tries = { 1, 0 }, wait = { 1, 2 } } },
        { id = 2, kind = "wordguess", by = 1, players = { 1, 2 }, invited = {}, updated = now5 - 120, state = "playing", glance = { tries = { 3, 1 }, wait = { 2 } } },
        { id = 3, kind = "wordguess", by = 1, players = { 1 }, invited = { 2 }, updated = now5, state = "playing", glance = { tries = { 0, 0 }, wait = { 1 } } },
        { id = 4, kind = "wordguess", by = 1, players = { 1, 2 }, invited = {}, updated = now5 - 30, state = "playing" },
    }
    local s5 = GF.sort(list5, 1)
    local function nums(l) local t = {} for _i, g in ipairs(l) do t[#t + 1] = g.id end return table.concat(t, ",") end
    check(nums(s5.yours) == "1" and nums(s5.theirs) == "3,4,2" and GF.MAX.wordguess == 1 and GS.notices(s5).badges.wordguess == "Your turn",
        "your games: a game without turns that waits on you is yours to play (the card says Your turn); one waiting on the other, or on nobody yet, isn't (" .. nums(s5.yours) .. "/" .. nums(s5.theirs) .. ")")
    check(GF.gameLine(list5[1], 1, now5) == "Five Letters with Maya · your go · 1 min ago" and GF.gameLine(list5[2], 1, now5) == "Five Letters with Maya · waiting for Maya · 2 min ago"
        and GF.gameLine(list5[4], 1, now5) == "Five Letters with Maya · just now",
        "a line each: " .. GF.gameLine(list5[1], 1, now5) .. " / " .. GF.gameLine(list5[2], 1, now5))
    check(GF.waitsOn(s5.yours[1], 1) and not GF.waitsOn(s5.theirs[3], 1) and GF.waitingFor(s5.theirs[3], 1) == "Maya" and GF.waitingFor(s5.yours[1], 1) == "Maya"
        and not GF.waitsOn({ turn = 2, glance = { wait = { 1 } } }, 1) and GF.waitingFor({ turn = 2, glance = { wait = { 2 } } }, 1) == "" and not GF.waitsOn({}, 1),
        "who a game without turns waits on comes from its glance; a game with turns goes by its turn alone")
    check(GF.scoresText(s5.theirs[3], 1) == "You: 3 guesses · Maya: 1 guess" and GF.scoresText(s5.yours[1], 1) == "Maya: 1 guess · You: 0 guesses" and GF.scoresText(s5.theirs[2], 1) == nil,
        "a Five Letters card says the guesses each has made so far (" .. tostring(GF.scoresText(s5.theirs[3], 1)) .. ")")
    local Again = require("gzreader_gameagain")
    local in_kinds = false
    for _i, k in ipairs(Again.KINDS) do if k == "wordguess" then in_kinds = true end end
    check(in_kinds and Again.note("wordguess") == "Guess each other's word", "after a game with people: Five Letters is one of the games offered")
    -- the board with the other's rows beside it
    local WS5 = require("gzreader_wordguessscreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1072, 1448 }, { 1860, 2480 } }) do
        local px = function(n) return math.floor(n * sz[1] / 600) end
        local L, L0 = WS5.layout(sz[1], sz[2], px, false, 6, true), WS5.layout(sz[1], sz[2], px, false, 6)
        check(L.fits and L.them and L.them.x >= L.grid.x + L.grid.c * 5 and L.them.x + L.them.c * 5 <= sz[1] and L.them.c * 7 <= L.grid.c * 6 and L.grid.x == L0.grid.x and L0.them == nil,
            sz[1] .. " × " .. sz[2] .. ": the other's six small rows fit beside your own, which stay where they are on your own")
    end
    check(WS5.roomRules():find("fewer guesses wins", 1, true) and WS5.roomRules():find("Your hub keeps the words", 1, true), "its rules say how it's won and who keeps the words")
    -- the other's marks, small: grey as they are on a grey screen, green and gold on a colour one
    do
        local Colour, BBm = require("gzreader_colour"), require("ffi/blitbuffer")
        local was_on, had_gray = Colour.enabled, BBm.gray
        BBm.gray = BBm.gray or function(v) return "grey " .. v end
        local function drawn(colour)
            Colour.enabled = function() return colour end
            local out = {}
            local bb = {
                paintRect = function(_s, x, _y, w) out[#out + 1] = "fill@" .. x .. "/" .. w end,
                paintRectRGB32 = function(_s, x, _y, _w, _h, c) out[#out + 1] = "rgb@" .. x .. ":" .. c.r .. "," .. c.g .. "," .. c.b end,
                paintBorder = function(_s, x) out[#out + 1] = "edge@" .. x end,
            }
            WS5.drawMarks(bb, 100, 50, 10, 1, { { word = "CRANE", marks = "gy." } })
            return table.concat(out, " ")
        end
        local grey, colour = drawn(false), drawn(true)
        local GC5 = require("gzreader_gamecolour")
        local green, gold = GC5.ink(GC5.GREEN), GC5.ink(GC5.GOLD)
        check(grey == "fill@100/9 fill@110/9 edge@110 edge@120", "the other's marks on a grey screen: filled in its place, grey with an edge elsewhere, an outline when not in the word (" .. grey .. ")")
        check(green and gold and colour == "fill@100/9 rgb@100:" .. green.r .. "," .. green.g .. "," .. green.b .. " fill@110/9 rgb@110:" .. gold.r .. "," .. gold.g .. "," .. gold.b .. " edge@110 edge@120",
            "…on a colour screen: green and gold over them (" .. colour .. ")")
        Colour.enabled, BBm.gray = was_on, had_gray
    end
    package.loaded["gzreader_hubgames"] = saved_hg
    package.loaded["gzreader_gamefriends"] = nil
    package.loaded["gzreader_wordguessroom"] = nil
    Json.list = had_list
end

print("== groups of four")
do
    local Q = require("gzreader_groups")
    local all_ok = true
    for n = 1, 40 do
        local k = Q.make(Pz.rng("groups " .. n))
        local seen, count = {}, 0
        for _i, w in ipairs(k.words) do if seen[w] or #w > Q.MAX_LETTERS then all_ok = false end; seen[w] = true; count = count + 1 end
        if count ~= 16 or #k.groups ~= 4 then all_ok = false end
        local titles = {}
        for gi, g in ipairs(k.groups) do
            if titles[g.title] or #g.words ~= 4 then all_ok = false end
            titles[g.title] = true
            for _j, w in ipairs(g.words) do if Q.groupOf(k, w) ~= gi then all_ok = false end end
        end
    end
    check(all_ok, "forty games made: sixteen different words each, four from each of four different themes, every word in one group only")
    local k = Q.make(Pz.rng("a game"))
    local g1, g2 = k.groups[1].words, k.groups[2].words
    check(select(2, Q.submit(k, { g1[1], g1[2], g1[3] })) == "four" and select(2, Q.submit(k, { g1[1], g1[1], g1[2], g1[3] })) == "four"
        and select(2, Q.submit(k, { g1[1], g1[2], g1[3], "NOPE" })) == "four", "a guess is four different words in play")
    local out = Q.submit(k, { g1[1], g1[2], g1[3], g2[1] })
    check(out.wrong and out.close and k.mistakes == 1 and select(2, Q.submit(k, { g2[1], g1[3], g1[2], g1[1] })) == "again" and k.mistakes == 1,
        "three of a group and one that isn't: a mistake, and \"one away\"; the same four again doesn't cost another")
    out = Q.submit(k, { g1[1], g1[2], g2[1], g2[2] })
    check(out.wrong and not out.close and k.mistakes == 2, "two and two: a mistake, not one away")
    out = Q.submit(k, { g1[4], g1[2], g1[3], g1[1] })
    check(out.right == 1 and Q.isFound(k, 1) and #Q.left(k) == 12 and select(2, Q.submit(k, { g1[1], g2[1], g2[2], g2[3] })) == "four",
        "the four of a group, in any order: found and set aside; its words are out of play")
    Q.shuffle(k, Pz.rng("s"))
    local first_four = { k.words[1], k.words[2], k.words[3], k.words[4] }
    table.sort(first_four)
    local want = { g1[1], g1[2], g1[3], g1[4] }
    table.sort(want)
    check(table.concat(first_four, " ") == table.concat(want, " ") and #k.words == 16, "Shuffle moves the words in play about; a found group's stay first")
    for gi = 2, 4 do out = Q.submit(k, k.groups[gi].words) end
    check(out.won and k.over and k.won and k.mistakes == 2 and select(2, Q.submit(k, g1)) == "over", "all four found: won")
    local l = Q.make(Pz.rng("lost"))
    local a, b, c, d = l.groups[1].words, l.groups[2].words, l.groups[3].words, l.groups[4].words
    local res
    for _i, four in ipairs({ { a[1], b[1], c[1], d[1] }, { a[2], b[2], c[2], d[2] }, { a[3], b[3], c[3], d[3] }, { a[4], b[4], c[4], d[4] } }) do res = Q.submit(l, four) end
    check(res.lost and l.over and l.won == false and l.mistakes == Q.MISTAKES, "four mistakes: lost")
    -- the game kept
    plugin.store.games.groups = nil
    local m, kept = Q.state(plugin)
    check(m.played == 1 and #kept.words == 16 and not Q.begun(kept) and GS.standing(plugin, "groups") == "none", "a game kept: sixteen words, nothing found")
    local hist = #plugin.store.games.history
    local played
    for gi = 1, 4 do played = Q.play(plugin, kept.groups[gi].words, now + gi) end
    local h = plugin.store.games.history[1]
    check(played.won and m.wins == 1 and #plugin.store.games.history == hist + 1 and h.k == "groups" and h.s == "no mistakes" and plugin.store.games.stats.groups_clean == 1
        and plugin.store.games.unlocked.groups and plugin.store.games.unlocked.groups_clean and GS.standing(plugin, "groups") == "done",
        "won without a mistake: in the history, the Sorted and Sure of it trophies")
    local QS = require("gzreader_groupsscreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 } }) do
        for found = 0, 4 do
            local L = QS.layout(sz[1], sz[2], function(n) return math.floor(n * sz[1] / 600) end, false, found)
            local last_cell = L.cells[#L.cells]
            local bottom = last_cell and (last_cell.y + last_cell.h) or (L.bands[found].y + L.bands[found].h)
            if not (L.fits and #L.bands == found and #L.cells == (4 - found) * 4 and bottom <= L.note.y and L.note.y + L.note.h <= L.buttons.submit.y
                and L.buttons.new.x + L.buttons.new.w <= sz[1]) then all_ok = false end
        end
    end
    check(all_ok, "the layout on three screens, with none to four groups found: bands, then the words four to a row, the note and five buttons")
end

print("== mancala")
do
    local Ma = require("gzreader_mancala")
    local function total(g) local t = 0 for i = 1, 14 do t = t + g.pits[i] end return t end
    local g = Ma.new()
    check(#g.pits == 14 and g.pits[1] == 4 and g.pits[13] == 4 and g.pits[7] == 0 and g.pits[14] == 0 and total(g) == 48 and g.turn == 1 and #Ma.moves(g) == 6,
        "a new game: six pits a side with four stones each, two empty stores, you to play")
    local w = Ma.sow(g, 3)
    check(w.count == 4 and w.again and g.pits[3] == 0 and g.pits[4] == 5 and g.pits[6] == 5 and g.pits[7] == 1 and g.turn == 1,
        "pit 3 sown: one stone in each pit after it, the last in your store: you go again")
    w = Ma.sow(g, 6)
    check(not w.again and g.pits[7] == 2 and g.pits[8] == 5 and g.pits[11] == 5 and g.pits[12] == 4 and g.turn == 2, "pit 6 sown: into your store and on along the computer's row; its turn")
    check(select(2, Ma.sow(g, 2)) == "not yours" and select(2, Ma.sow(g, 14)) == "not yours", "only the pits of the player to play can be sown")
    -- round the board, past the other's store
    local r = { pits = { 0, 0, 0, 0, 0, 10, 0, 1, 1, 1, 1, 1, 1, 32 }, turn = 1 }
    Ma.sow(r, 6)
    check(r.pits[14] == 32 and r.pits[1] == 1 and r.pits[2] == 1 and r.pits[13] == 2 and r.pits[8] == 2 and r.pits[3] == 0 and r.pits[11] == 0 and r.pits[7] == 4 and total(r) == 48,
        "ten stones from pit 6: round the board, never into the computer's store (the last, in your empty pit 3, captures)")
    -- a capture
    local c = { pits = { 0, 0, 1, 0, 0, 3, 5, 2, 2, 6, 2, 2, 2, 23 }, turn = 1 }
    w = Ma.sow(c, 3)
    check(w.captured == 7 and c.pits[4] == 0 and c.pits[10] == 0 and c.pits[7] == 12 and c.turn == 2, "the last stone in an empty pit of yours, stones facing it: both to your store")
    local n = { pits = { 0, 0, 1, 0, 0, 3, 5, 2, 2, 0, 8, 2, 2, 23 }, turn = 1 }
    w = Ma.sow(n, 3)
    check(not w.captured and n.pits[4] == 1 and n.pits[7] == 5, "… nothing facing it: no capture")
    -- the end
    local e = { pits = { 0, 0, 0, 0, 0, 1, 20, 3, 0, 2, 0, 0, 0, 22 }, turn = 1, moves = 30 }
    w = Ma.sow(e, 6)
    check(e.over and w.swept and w.swept.player == 2 and w.swept.count == 5 and e.pits[7] == 21 and e.pits[14] == 27 and e.winner == 2 and total(e) == 48
        and #Ma.moves(e) == 0 and select(2, Ma.sow(e, 8)) == "over",
        "your side empty: the game is over, the stones left on the other side go to its store; more stones wins")
    -- the computer
    local t = { pits = { 4, 4, 4, 4, 4, 4, 0, 4, 4, 4, 4, 4, 4, 0 }, turn = 2 }
    local open_pit = Ma.choose(t)
    check(open_pit >= 8 and open_pit <= 13 and Ma.choose({ pits = { 4, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0, 0, 0, 24 }, turn = 2 }) == nil,
        "the computer, to open: one of its own pits (" .. open_pit .. "); nothing to sow: no move")
    local k = { pits = { 0, 0, 0, 0, 9, 0, 10, 0, 0, 0, 1, 0, 2, 26 }, turn = 2 }
    check(Ma.choose(k) == 11, "… it takes a capture when there is one")
    local ended, all_kept, its_wins = 0, true, 0
    for game = 1, 12 do
        local s = Ma.new(game % 2 + 1)
        local guard, rr = 0, game * 7919
        while not s.over and guard < 400 do
            guard = guard + 1
            local pit
            if s.turn == 1 then
                local ms = Ma.moves(s)
                rr = (rr * 16807) % 2147483647
                pit = ms[rr % #ms + 1]
            else
                pit = Ma.choose(s)
            end
            if not Ma.sow(s, pit) or total(s) ~= 48 then all_kept = false end
        end
        if s.over then ended = ended + 1 end
        if s.winner == 2 then its_wins = its_wins + 1 end
    end
    check(ended == 12 and all_kept and its_wins >= 11, "twelve games against someone who sows anything: all end, no stone lost or made, the computer wins (" .. its_wins .. " of 12)")

    -- the board's game
    plugin.store.games.mancala = nil
    local real_save, real_soon = plugin.save, plugin.saveSoon
    local save_n = 0
    plugin.save = function() save_n = save_n + 1 end
    plugin.saveSoon = function() save_n = save_n + 1 end
    local m, mg = Ma.state(plugin)
    check(m.played == 1 and mg.turn == 1 and not Ma.begun(mg) and select(2, Ma.state(plugin)) == mg and save_n > 0, "the board's game: kept, the same when asked again, not begun")
    local out = Ma.play(plugin, 1, now)
    check(out and out.yours.pit == 1 and #out.theirs >= 1 and out.theirs[1].player == 2 and mg.turn == 1 and Ma.begun(mg), "pit 1 sown: the computer answers at once; your turn again; the game is begun")
    check(select(2, Ma.play(plugin, 9, now)) == "not yours", "the computer's pits aren't yours to sow")
    -- to the last stone of a game you win
    mg.pits = { 0, 0, 0, 0, 0, 1, 30, 0, 0, 0, 0, 0, 2, 15 }
    mg.turn, mg.over = 1, nil
    local history_before = #plugin.store.games.history
    local win = Ma.play(plugin, 6, now + 20)
    local won_ids = {}
    for _i, a2 in ipairs(win and win.unlocked or {}) do won_ids[a2.id] = true end
    local entry = plugin.store.games.history[1]
    check(win and mg.over and mg.winner == 1 and mg.pits[7] == 31 and mg.pits[14] == 17 and m.wins == 1 and m.best == 31 and won_ids.mancala and won_ids.mancala_big,
        "the game won 31 to 17: counted, your best kept, Sower and Full store unlocked")
    check(#plugin.store.games.history == history_before + 1 and entry.k == "mancala" and entry.s == "31 to 17" and B.kindName("mancala") == "Mancala",
        "in the board's history: Mancala · 31 to 17")
    local nm, ng, opening = Ma.deal(plugin)
    check(nm.played == 2 and nm.wins == 1 and not ng.over and ng.turn == 1 and #opening >= 1 and not Ma.begun(ng), "New game: the loser of the last begins (the computer has sown); the wins kept")
    ng.pits = { 0, 0, 0, 0, 0, 1, 5, 0, 0, 0, 0, 0, 2, 40 }
    history_before = #plugin.store.games.history
    local lost = Ma.play(plugin, 6, now + 40)
    check(lost and ng.over and ng.winner == 2 and nm.wins == 1 and lost.unlocked == nil and #plugin.store.games.history == history_before, "a game lost: not in the history")
    plugin.store.games.mancala.game = { pits = { 1, 2, 3 }, turn = 1 }
    local fresh = select(2, Ma.state(plugin))
    check(#fresh.pits == 14 and total(fresh) == 48 and plugin.store.games.mancala.wins == 1, "a kept game that can't be read: a new one, the wins kept")

    -- words and layout
    local MS = require("gzreader_mancalascreen")
    check(MS.pitNumber(1) == 1 and MS.pitNumber(6) == 6 and MS.pitNumber(13) == 1 and MS.pitNumber(8) == 6, "pits are numbered 1 to 6 from the left, in both rows")
    check(MS.moveText({ player = 2, pit = 10, count = 4, again = true }) == "The computer sowed 4 stones from its pit 4. It goes again."
        and MS.moveText({ player = 2, pit = 13, count = 1, captured = 6 }) == "The computer sowed 1 stone from its pit 1. It captured 6."
        and MS.moveText({ player = 1, pit = 6, count = 1, swept = { player = 2, count = 5 } }) == "You sowed 1 stone from pit 6. The 5 stones left on its side go to its store."
        and MS.overText(mg) == "The game is over: you 31, the computer 17. You win!" and MS.rules():find("CAPTURE", 1, true),
        "a move, a capture, the game's end in words; the rules")
    local function inside(L, sw, hh)
        local ok = L.fits and L.board.x >= 0 and L.board.x + L.board.w <= sw and L.store[2].x >= L.board.x and L.store[1].x + L.store[1].w <= L.board.x + L.board.w
        ok = ok and L.pits[13].x >= L.store[2].x + L.store[2].w and L.pits[6].x + L.d <= L.store[1].x and L.pits[1].x == L.pits[13].x
        ok = ok and L.pits[1].y >= L.pits[13].y + L.d and L.pits[1].count_y + L.count_h <= L.board.y + L.board.h
        ok = ok and L.mine_label.y >= L.board.y + L.board.h and L.notes.y > L.mine_label.y and L.buttons.rules.y >= L.notes.y + L.notes.h
        return ok and L.buttons.rules.y + L.buttons.rules.h <= hh and L.buttons.new.x + L.buttons.new.w <= sw
    end
    check(inside(MS.layout(1072, 1448, function(v) return v * 2 end, false), 1072, 1448) and inside(MS.layout(600, 800, function(v) return v end, true), 600, 800)
        and inside(MS.layout(758, 1024, function(v) return math.floor(v * 1.3) end, false), 758, 1024),
        "the board's layout on a Paperwhite, a Kindle 3 and a Kindle Touch-sized screen: stores, pits, the lines and the buttons, nothing over anything or off the screen")
    plugin.save, plugin.saveSoon = real_save, real_soon
end

print("== colour")
do
    local GC = require("gzreader_gamecolour")
    local Colour = require("gzreader_colour")
    local MS = require("gzreader_mosaicscreen")
    local was = Colour.enabled
    Colour.enabled = function() return false end
    local drawn = {}
    local bb = {
        paintRect = function(_s, _x, _y, _w, _h, c) drawn[#drawn + 1] = { "grey", c } end,
        paintRectRGB32 = function(_s, _x, _y, _w, _h, c) drawn[#drawn + 1] = { "colour", c } end,
    }
    GC.rect(bb, 0, 0, 4, 4, GC.RED, "a grey")
    GC.rect(bb, 0, 0, 4, 4, GC.RED, nil)
    check(not GC.on() and GC.ink(GC.RED) == nil and #drawn == 1 and drawn[1][1] == "grey" and drawn[1][2] == "a grey" and MS.kindName(1) == "black" and MS.kindName(5) == "striped",
        "a grey screen: no colour is made, a call draws the grey it's given (or nothing), Mosaic's tiles are named by their pattern")
    Colour.enabled = function() return true end
    drawn = {}
    GC.rect(bb, 0, 0, 4, 4, GC.RED, "a grey")
    local red = GC.ink("#c92a2a")
    check(GC.on() and red ~= nil and red.r == 0xc9 and red.g == 0x2a and red.b == 0x2a and GC.ink("red") == nil and #drawn == 1 and drawn[1][1] == "colour",
        "a colour screen: #rrggbb is a colour, and a call draws it")
    local seen, distinct = {}, true
    for _i, hex in ipairs(GC.TILES) do
        if seen[hex] or not GC.ink(hex) then distinct = false end
        seen[hex] = true
    end
    check(#GC.TILES == 5 and distinct and #GC.BALLS == 5 and MS.kindName(1) == "green" and MS.kindName(2) == "purple" and MS.kindName(5) == "gold"
        and MS.moveText({ from = 3, kind = 3, row = 4, count = 2, floor = 0 }) == "The computer took 2 rose tiles from tray 3 for its row 4."
        and MS.rules():find("green, purple", 1, true),
        "… Mosaic's five tiles each have a colour, and are named by it (in what the computer took, and in the rules)")
    Colour.enabled = was
end

print("== the setup guide's page")
plugin.store.games.enabled = nil
plugin.store.games.setup_asked = nil
daily.enabled = nil
-- (Home as a widget board, gzreader_homeboard.lua, needs the screen's widgets: a stand-in that keeps what it's told)
local hb_was = package.loaded["gzreader_homeboard"]
local board_on, board_sets = false, {}
package.loaded["gzreader_homeboard"] = { enabled = function() return board_on end, set = function(on) board_on = on; board_sets[#board_sets + 1] = on end }
local choices = B.setupChoices(plugin)
check(#choices == 3 and choices[1].id == "gz_paper" and choices[2].id == "gz_games" and choices[3].id == "gz_board"
    and choices[1].checked and choices[2].checked and not choices[3].checked and not B.setupAsked(plugin),
    "three choices; the first time the guide asks, the daily paper and the game board are ticked (though off), the widget board as it is (off)")
B.applySetup(plugin, {})
check(daily.enabled ~= true and not B.enabled(plugin) and B.setupAsked(plugin) and #board_sets == 0, "both unticked the first time: both off, and it has asked")
local asked = B.setupChoices(plugin)
check(not asked[1].checked and not asked[2].checked, "the guide again, once it has asked: ticked as they are (both off)")
B.applySetup(plugin, { gz_paper = true, gz_games = true })
check(daily.enabled == true and B.enabled(plugin) and #board_sets == 0, "both ticked: both on; the widget board not said: left as it is")
check(B.setupChoices(plugin)[1].checked and B.setupChoices(plugin)[2].checked, "the guide again: ticked")
B.applySetup(plugin, { gz_paper = true, gz_games = true, gz_board = true })
check(board_on == true and #board_sets == 1 and B.setupChoices(plugin)[3].checked, "the widget board ticked: Home is the board, and the guide shows it ticked")
B.applySetup(plugin, { gz_paper = true, gz_games = true, gz_board = true })
check(#board_sets == 1, "…ticked again: nothing changed, Home isn't built again")
B.applySetup(plugin, { gz_paper = true, gz_games = true, gz_board = false })
check(board_on == false and #board_sets == 2, "…unticked: Home is the bookshelves again")
package.loaded["gzreader_homeboard"] = hb_was
local qsrc = io.open(PLUGIN .. "/../zenos.koplugin/common/quickstart/quickstart_pages.lua"):read("*a")
check(qsrc:find("sel.gz_board = sel.gz_board == true", 1, true) ~= nil and qsrc:find('title       = _("On Home")', 1, true) ~= nil,
    "the guide's page (On Home) says the widget board's tick either way")
B.applySetup(plugin, { gz_paper = true })
check(daily.enabled == true and not B.enabled(plugin), "the board unticked: off; the paper stays")
B.applySetup(plugin, {})
check(not daily.enabled and not B.enabled(plugin), "neither: both off")

print("== word tiles")
do
    local WT = require("gzreader_wordtiles")
    local bag = WT.fullBag()
    local blanks, points = 0, 0
    for _i, l in ipairs(bag) do if l == "?" then blanks = blanks + 1 end points = points + WT.value(l) end
    check(#bag == 100 and blanks == 2, "the bag: 100 tiles, two of them blank (" .. #bag .. ", " .. blanks .. ")")
    local n, symmetric = 0, true
    for i, kind in pairs(WT.BONUS) do
        n = n + 1
        local r, c = WT.rc(i)
        if WT.BONUS[WT.at(16 - r, c)] ~= kind or WT.BONUS[WT.at(r, 16 - c)] ~= kind or WT.BONUS[WT.at(c, r)] ~= kind then symmetric = false end
    end
    check(n == 48 and symmetric and WT.BONUS[WT.CENTRE] == nil, "48 bonus squares, the same from every side; the star in the middle has none")
    check(WT.isWord("cat") and WT.isWord("aa") and WT.isWord("zyzzyvas") and WT.isWord("quixotic") and not WT.isWord("zzz") and not WT.isWord("catx")
        and not WT.isWord("a") and not WT.isWord(""), "the word list: words found (the first and the last too), others not")
    local function at(r, c, l, blank) return { i = WT.at(r, c), l = l, blank = blank } end
    local E = WT.EMPTY
    local cat = WT.check(E, { at(8, 7, "C"), at(8, 8, "A"), at(8, 9, "T") })
    check(cat and cat.score == 6 and cat.words[1].word == "CAT", "the first word over the star: CAT, 4 + 1 + 1")
    check(select(2, WT.check(E, { at(1, 1, "A"), at(1, 2, "T") })) == "start", "the first word must cover the star")
    check(select(2, WT.check(E, { at(8, 8, "A") })) == "short", "…and be two letters or more")
    local board = WT.lay(E, { at(8, 7, "C"), at(8, 8, "A"), at(8, 9, "T") })
    local hook = WT.check(board, { at(8, 10, "S") })
    check(hook and hook.score == 7 and hook.words[1].word == "CATS", "an S on the end: CATS")
    local down = WT.check(board, { at(7, 8, "B"), at(9, 8, "D") })
    check(down and down.words[1].word == "BAD" and #down.words == 1, "a word down through a letter on the board: BAD")
    local bad, why, word = WT.check(board, { at(7, 8, "Q"), at(9, 8, "Q") })
    check(not bad and why == "word" and word == "QAQ", "a word not in the list: refused, and named")
    check(select(2, WT.check(board, { at(1, 1, "A"), at(1, 2, "T") })) == "alone", "tiles not joined to the board: refused")
    check(select(2, WT.check(board, { at(7, 8, "B"), at(10, 8, "D") })) == "gap", "a gap in the line: refused")
    check(select(2, WT.check(board, { at(7, 7, "B"), at(9, 9, "D") })) == "line", "not in one row or column: refused")
    check(select(2, WT.check(board, { at(8, 8, "B") })) == "taken", "a square with a tile: refused")
    -- bonuses: a 2W square under a new tile counts, a blank scores nothing
    check(WT.BONUS[WT.at(3, 3)] == "DW" and WT.BONUS[WT.at(1, 6)] == "TW" and WT.BONUS[WT.at(2, 5)] == "TL" and WT.BONUS[WT.at(4, 4)] == "DL", "the bonus squares where they're drawn")
    local abbot = WT.check(WT.lay(E, { at(8, 3, "S") }), { at(3, 3, "A"), at(4, 3, "B"), at(5, 3, "B"), at(6, 3, "O"), at(7, 3, "T") })
    check(abbot and abbot.words[1].word == "ABBOTS" and abbot.score == (1 + 4 + 4 + 1 + 1 + 1) * 2, "ABBOTS from a 2W square: the whole word twice (" .. tostring(abbot and abbot.score) .. ")")
    local blank = WT.check(E, { at(8, 7, "C"), at(8, 8, "A", true), at(8, 9, "T") })
    check(blank and blank.score == 5, "a blank laid as A scores nothing: C and T only")
    local seven = WT.check(E, { at(8, 5, "R"), at(8, 6, "E"), at(8, 7, "T"), at(8, 8, "A"), at(8, 9, "I"), at(8, 10, "N"), at(8, 11, "S") })
    check(seven and seven.all and seven.score == 7 + WT.ALL, "all seven tiles in one turn: " .. WT.ALL .. " more (RETAINS: " .. tostring(seven and seven.score) .. ")")
    -- racks and the end
    check(WT.without("CAT?S", { "A", "?" }) == "CTS" and WT.without("CAT", { "Z" }) == nil and table.concat(WT.spent({ at(1, 1, "E", true), at(1, 2, "X") })) == "?X",
        "a rack less the tiles laid (a blank laid is a ?)")
    local final, winner, lost = WT.final({ 100, 90 }, { "", "QZ" }, 1)
    check(final[1] == 120 and final[2] == 70 and winner == 1 and lost[2] == 20, "out first: the other's tiles off their score and onto yours")
    final, winner = WT.final({ 50, 52 }, { "AE", "QZ" }, nil)
    check(final[1] == 48 and final[2] == 32 and winner == 1, "stuck: each loses what they hold")
    check(select(2, WT.final({ 10, 10 }, { "", "" }, nil)) == 0, "the same scores: a draw")
    -- the computer
    local first = WT.best(E, "RETAINS", 5)
    local covers = false
    for _i, t in ipairs(first and first.tiles or {}) do if t.i == WT.CENTRE then covers = true end end
    check(first and covers and first.score >= 7 + WT.ALL and #first.tiles == 7, "the computer's first word: over the star, all seven if it can (" .. tostring(first and first.score) .. ")")
    local then_ = WT.best(board, "ZZQQXXJ", 2)
    check(then_ == nil or WT.check(board, then_.tiles) ~= nil, "with a rack that makes nothing it finds nothing (or something good)")
    -- a whole game, the computer against itself: tiles neither lost nor made
    math.randomseed(11)
    local g = WT.new(1)
    local turns = 0
    while not g.over and turns < 120 do
        turns = turns + 1
        local p = g.turn
        local mv = WT.best(g.board, g.racks[p], 1)
        local what
        if mv then what = WT.turn(g, p, "play", mv.tiles)
        elseif #g.bag >= WT.RACK then what = WT.turn(g, p, "swap", WT.toSwap(g.racks[p]))
        else what = WT.turn(g, p, "pass") end
        if not what then break end
    end
    local onboard = select(2, g.board:gsub("[^.]", ""))
    check(g.over and onboard + #g.left[1] + #g.left[2] + #g.bag == 100 and (g.winner == 0 or g.scores[g.winner] >= g.scores[3 - g.winner]),
        "a whole game, the computer against itself, to the end: every tile accounted for, the higher score wins (" .. turns .. " turns, " .. g.scores[1] .. " to " .. g.scores[2] .. ")")
    check(select(2, WT.turn(WT.new(1), 2, "pass")) == "not your turn", "only the player to play may play")
    local low = WT.new(1); low.bag = "ABCDEF"
    check(select(2, WT.turn(low, 1, "swap", { low.racks[1]:sub(1, 1) })) == "bag", "a swap needs seven tiles in the bag")
    -- whose turn it is, said on the banner; and the words through a square, to look up
    do
        local WS = require("gzreader_wordtilesscreen")
        local t1, m1 = WS.whoseTurn({ scores = { { name = "You", score = 3, turn = true, me = true }, { name = "Computer", score = 0 } } })
        local t2, m2 = WS.whoseTurn({ scores = { { name = "You", score = 3, me = true }, { name = "Maya", score = 9, turn = true } } })
        local t3, m3 = WS.whoseTurn({ over = true, scores = { { name = "You", score = 3, turn = true, me = true } } })
        local t4 = WS.whoseTurn({ scores = { { name = "You", score = 0, me = true } } })
        check(t1 == "YOUR TURN" and m1 == true and t2 == "MAYA'S TURN" and m2 == false and t3 == "GAME OVER" and m3 == false and t4 == nil,
            "the banner says whose turn it is: YOUR TURN, MAYA'S TURN, GAME OVER; nothing while waiting for players")
        local cells = {}
        for i = 1, 225 do cells[i] = "." end
        local function put(word, r, c, down) for k = 1, #word do cells[down and WT.at(r + k - 1, c) or WT.at(r, c + k - 1)] = word:sub(k, k) end end
        put("CAT", 8, 7)
        put("TEa", 8, 9, true) -- (its A a blank tile: small on the board)
        cells[WT.at(1, 1)] = "Q"
        local board = table.concat(cells)
        local function said(i) local o = {} for _k, w in ipairs(WS.wordsAt(board, i)) do o[#o + 1] = w.word .. (w.across and " across" or " down") end return table.concat(o, ", ") end
        check(said(WT.at(8, 7)) == "CAT across" and said(WT.at(8, 9)) == "CAT across, TEA down" and said(WT.at(10, 9)) == "TEA down"
            and said(WT.at(1, 1)) == "" and said(WT.at(5, 5)) == "" and #WS.wordsAt(board, 0) == 0 and #WS.wordsAt("short", 3) == 0,
            "the words through a square: one, or the two that cross there (a blank's letter read as any other); a tile on its own or an empty square: none")
        put("JINX", 15, 12)
        check((function() local o = WS.wordsAt(table.concat(cells), WT.at(15, 15)) return #o == 1 and o[1].word == "JINX" end)(), "…a word that ends at the board's edge doesn't run on into the next row")
        -- pressing a tile on the board looks its word up; where two cross, it asks which
        local looked, shown = {}, {}
        local UIM = package.loaded["ui/uimanager"]
        local real = { lookup = WS.lookup, show = UIM.show, close = UIM.close, bd = package.loaded["ui/widget/buttondialog"] }
        WS.lookup = function(word) looked[#looked + 1] = word; return word ~= "TEA" end
        package.loaded["ui/widget/buttondialog"] = { new = function(_s, o) return o end }
        UIM.show = function(_s, w) shown[#shown + 1] = w end
        UIM.close = function() end
        local page = { note = "x", view = function() return { board = board } end, redraw = function() return true end }
        local src = io.open(PLUGIN .. "/gzreader_wordtilesscreen.lua"):read("*a")
        -- typing tiles on a Kindle with a keyboard
        do
            local k1, b1 = WS.typeTile({ "A", "E", "?", "E" }, { [2] = true }, "E")
            local k2, b2 = WS.typeTile({ "A", "E", "?", "E" }, { [2] = true, [4] = true }, "E")
            local k3 = WS.typeTile({ "A", "E", "?" }, { [3] = true }, "Z")
            check(k1 == 4 and b1 == false and k2 == 3 and b2 == true and k3 == nil and WS.typeTile({}, {}, "A") == nil,
                "word tiles, typing: a letter is the first tile of it not yet laid; none left: a blank stands for it; neither: nothing")
            -- (the board: CAT across row 8 from column 7, TEa down column 9)
            local function spot(r, c, dir, l) local j, what = WS.typeSpot(board, WT.at(r, c), dir, l); return j and (table.concat({ WT.rc(j) }, ",") .. " " .. what) or "none" end
            check(WS.typeNext(WT.at(8, 6), "a") == WT.at(8, 7) and WS.typeNext(WT.at(8, 6), "d") == WT.at(9, 6) and WS.typeNext(WT.at(8, 15), "a") == nil
                and WS.typeNext(WT.at(15, 3), "d") == nil, "…typing goes on a square at a time, across or down; not past the edge")
            check(spot(8, 6, "a", "S") == "8,6 lay" and spot(8, 7, "a", "C") == "8,7 over" and spot(8, 7, "a", "S") == "8,10 lay" and spot(8, 7, "a", "T") == "8,9 over"
                and spot(8, 9, "d", "A") == "10,9 over" and spot(8, 9, "d", "S") == "11,9 lay" and spot(15, 15, "a", "S") == "15,15 lay",
                "…a letter goes on an empty square; on the board's own tiles it's typed over when it's theirs, and goes past them when it isn't")
            local full = ("."):rep(210) .. ("X"):rep(15)
            check(WS.typeSpot(full, WT.at(15, 10), "a", "S") == nil, "…no empty square left on the line: nowhere")
            check(WS.typeBack(board, { [WT.at(8, 6)] = 1 }, WT.at(8, 10), "a") == WT.at(8, 6) and WS.typeBack(board, { [WT.at(8, 4)] = 1 }, WT.at(8, 6), "a") == nil
                and WS.typeBack(board, { [WT.at(7, 9)] = 2 }, WT.at(11, 9), "d") == WT.at(7, 9) and WS.typeBack(board, {}, WT.at(8, 1), "a") == nil,
                "…Del finds the last tile typed back along the line, over the board's tiles, no further than an empty square")
            local envk = setmetatable({ Page = {}, Screen_ = WS, WT = function() return WT end, _ = function(x) return x end, T = require("ffi/util").template }, { __index = _G })
            for _i, name in ipairs({ "onWtKey", "onWtDel", "onWtMove", "usedTray" }) do
                local fn = assert(loadstring(assert(src:match("(    function Page:" .. name .. "%(.-\n    end\n)"), name), name))
                setfenv(fn, envk)
                fn()
            end
            local pg = setmetatable({ tray = { "D", "O", "G", "S", "?", "E", "O" }, placed = {}, blankAs = {}, note = "", focus = { zone = "rack", r = 9, c = 7, k = 1, b = 1 },
                view = function() return { board = board } end, redraw = function() return true end, buttonIds = function() return { "play" } end }, { __index = envk.Page })
            pg:onWtKey("D"); pg:onWtKey("O"); pg:onWtKey("G")
            check(pg.focus.zone == "board" and pg.placed[WT.at(9, 7)] == 1 and pg.placed[WT.at(9, 8)] == 2 and pg.placed[WT.at(9, 10)] == 3 and pg.focus.c == 11,
                "…D O G typed from the rack: laid across from where you are, going past the tile the board has in the way (" .. pg.focus.c .. ")")
            pg:onWtKey("O"); pg:onWtKey("O")
            local blank_note = pg.note
            pg:onWtKey("Z")
            check(pg.placed[WT.at(9, 11)] == 7 and pg.placed[WT.at(9, 12)] == 5 and pg.blankAs[5] == "O" and blank_note == "Your blank tile stands for O."
                and pg.note == "You have no Z on your rack." and pg.placed[WT.at(9, 13)] == nil and pg.focus.c == 13,
                "…a second O, then the blank standing for a third (said); a letter you hold no tile for, the blank gone: said, nothing laid")
            pg.focus.c = 12
            pg:onWtKey("E")
            check(pg.placed[WT.at(9, 12)] == 6 and pg.blankAs[5] == nil and pg.focus.c == 13, "…a letter typed on a tile of this turn's takes its place (the blank is back on the rack)")
            pg.focus.c = 12
            pg.tray[5] = "S" -- (no blank to stand for it)
            pg:onWtKey("Q")
            pg.tray[5] = "?"
            check(pg.placed[WT.at(9, 12)] == 6 and pg.note == "You have no Q on your rack.", "…unless you don't hold it: the tile stays")
            pg.focus.c = 13
            pg:onWtDel(); pg:onWtDel()
            check(pg.placed[WT.at(9, 12)] == nil and pg.placed[WT.at(9, 11)] == nil and pg.placed[WT.at(9, 10)] == 3 and pg.focus.c == 11,
                "…Del takes back the last typed, then the one before; you're left on its square")
            -- down a column, through the tiles on the board (TEa is down column 9 from row 8)
            pg.placed, pg.blankAs = {}, {}
            pg.focus = { zone = "board", r = 6, c = 9, k = 1, b = 1 }
            pg:onWtMove("s") -- (to row 7: typing now goes down)
            pg:onWtKey("S"); pg:onWtKey("T"); pg:onWtKey("E"); pg:onWtKey("A"); pg:onWtKey("D")
            check(pg.type_dir == "d" and pg.placed[WT.at(7, 9)] == 4 and pg.placed[WT.at(11, 9)] == 1 and pg.focus.r == 12 and next(pg.placed, next(pg.placed, next(pg.placed))) == nil,
                "…after moving down, typing goes down; STEAD spelled through TEA lays only the S and the D (row " .. pg.focus.r .. ")")
            -- swapping: a letter ticks that tile
            pg.swapping = {}
            pg:onWtKey("O"); pg:onWtKey("O")
            local two = pg.swapping[2] and pg.swapping[7]
            pg:onWtKey("O")
            check(two and pg.swapping[7] == nil and pg.swapping[2], "…while swapping, a letter ticks that tile (each of them in turn), then unticks one")
            check(src:find('self.key_events["WtKey" .. letter] = { { letter }, event = "WtKey", args = letter }', 1, true) ~= nil
                and src:find('self.key_events.WtDel = { { "Del" }, { "Backspace" } }', 1, true) ~= nil and src:find("self.keyboard = Device:hasKeyboard() and true or false", 1, true) ~= nil,
                "…the letters and Del are keys of the page on a Kindle with a keyboard")
        end
        local body = src:match("(    function Page:define%(i%).-\n    end\n)")
        local env = setmetatable({ Page = {}, Screen_ = WS, UIManager = UIM, _ = function(x) return x end, T = require("ffi/util").template }, { __index = _G })
        local chunk = assert(loadstring(body, "define"))
        setfenv(chunk, env)
        chunk()
        env.Page.define(page, WT.at(8, 7))
        check(looked[1] == "CAT" and #shown == 0 and page.note == "", "a tile of one word pressed: looked up straight away")
        env.Page.define(page, WT.at(8, 9))
        local d = shown[1]
        check(d and d.title == "Look up which word?" and d.buttons[1][1].text == "CAT (across)" and d.buttons[2][1].text == "TEA (down)" and d.buttons[3][1].text == "Cancel",
            "where two words cross: which one? CAT (across), TEA (down)")
        d.buttons[2][1].callback()
        check(looked[2] == "TEA" and page.note == "The dictionary can't be opened here.", "the one chosen is looked up; no dictionary to open: said")
        env.Page.define(page, WT.at(1, 1))
        check(#looked == 2 and #shown == 1, "a tile on its own: nothing to look up")
        check(src:find('if v.board:sub(i, i) ~= "." then return self:define(i) end', 1, true) ~= nil and WS.rules():find("look the word up", 1, true) ~= nil,
            "a square with a tile on it (a tap, or Press) goes to the lookup; the rules say so")
        WS.lookup, UIM.show, UIM.close, package.loaded["ui/widget/buttondialog"] = real.lookup, real.show, real.close, real.bd
        -- the lookup itself: the word in small letters, to the dictionary of whatever is open
        local asked
        local kept_fm = package.loaded["apps/filemanager/filemanager"]
        package.loaded["apps/reader/readerui"] = package.loaded["apps/reader/readerui"] or {}
        local kept_rui = package.loaded["apps/reader/readerui"].instance
        package.loaded["apps/reader/readerui"].instance = nil
        package.loaded["apps/filemanager/filemanager"] = { instance = { dictionary = { onLookupWord = function(_s, word, sane) asked = { word, sane } end } } }
        local ok1 = WS.lookup("JINX")
        package.loaded["apps/filemanager/filemanager"] = { instance = {} }
        local ok2 = WS.lookup("JINX")
        check(ok1 == true and asked and asked[1] == "jinx" and asked[2] == true and ok2 == false, "the lookup: the word in small letters to KOReader's dictionary; none there: false")
        package.loaded["apps/filemanager/filemanager"] = kept_fm
        package.loaded["apps/reader/readerui"].instance = kept_rui
    end
    -- kept on the board, a win in the history
    local m, kept = WT.state(plugin)
    check(m.played >= 1 and #kept.racks[1] == 7 and #kept.racks[2] == 7 and #kept.bag == 86 and not WT.begun(kept), "a game kept: two racks of seven, 86 in the bag")
    kept.turn = 1
    local out = WT.play(plugin, "pass")
    check(out and out.yours.kind == "pass" and kept.turn == 2 and WT.begun(kept), "your turn kept: pass, the computer's turn")
    local did = WT.answer(plugin, 1)
    check(#did == 1 and kept.turn == 1, "the computer answers: " .. tostring(did[1] and did[1].kind))
    kept.over, kept.winner, kept.scores = true, 1, { 320, 280 }
    local unlocked = WT.record(plugin)
    local entry = B.store(plugin).history[1]
    check(entry and entry.k == "wordtiles" and entry.s == "320 to 280" and B.store(plugin).stats.wordtiles_big == 1 and WT.record(plugin)[1] == nil,
        "a win: in the history as Word Tiles · 320 to 280, and counted once")
    local names = {}
    for _i, a in ipairs(unlocked or {}) do names[#names + 1] = a.id or a end
    check(table.concat(names, ","):find("wordtiles", 1, true) ~= nil, "…and the Wordsmith achievement (" .. table.concat(names, ",") .. ")")
    WT.deal(plugin)
    check(B.store(plugin).wordtiles.game.turn == 2 and not B.store(plugin).wordtiles.game.over, "you won the last: the computer begins the next")
    -- the table's layout fits
    local WS = require("gzreader_wordtilesscreen")
    local function inside(L, sw, hh)
        local ok = L.board.x >= 0 and L.board.x + L.board.w <= sw and L.note.y >= L.board.y + L.board.h and L.rack[1].y >= L.note.y + L.note.h
        ok = ok and L.rack[7].x + L.rack[7].w <= sw and L.buttons_y >= L.rack[1].y + L.rack[1].h and L.buttons_y + L.button_h <= hh and L.cell * 15 == L.board.w
        return ok and L.fits
    end
    check(inside(WS.layout(1072, 1448, function(v) return v * 2 end, false), 1072, 1448) and inside(WS.layout(600, 800, function(v) return v end, true), 600, 800)
        and inside(WS.layout(758, 1024, function(v) return math.floor(v * 1.3) end, false), 758, 1024),
        "the table's layout on a Paperwhite, a Kindle 3 and a Kindle Touch-sized screen: the board, the note, the rack and the buttons, none over another")
    check(WS.whyText("word", "QAQ") == "QAQ isn't in the word list." and WS.whyText("start"):find("star", 1, true), "why a turn can't be played, said")
end

print("== what it may not do")
local function src(name) local f = assert(io.open(PLUGIN .. "/" .. name)); local t = f:read("*a"); f:close(); return t end
local bsrc, wsrc = src("gzreader_gameboard.lua"), src("gzreader_gamewords.lua")
do
    local all = true
    for _i, page in ipairs({ { "gzreader_gameboardscreen.lua", "GbHome" }, { "gzreader_puzzlescreen.lua", "PzHome" }, { "gzreader_bingoscreen.lua", "BgHome" },
            { "gzreader_mosaicscreen.lua", "MoHome" }, { "gzreader_mancalascreen.lua", "MaHome" }, { "gzreader_wordtilesscreen.lua", "WtHome" } }) do
        local t = src(page[1])
        if not (t:find(page[2] .. ' = { { "Home" } }', 1, true) and (t:find("on" .. page[2] .. '() return require("gzreader_tabs").goHome(self)', 1, true)
                -- (the board in its tab: its tab view is what closes)
                or t:find("on" .. page[2] .. '() return require("gzreader_tabs").goHome(self.host or self)', 1, true))) then all = false end
    end
    check(all, "the board and each game answer the Home key: out of them all, to Home")
end
check(not bsrc:find("math.random", 1, true) and not wsrc:find("math.random", 1, true), "no Kindle's own random numbers: the same seed, the same puzzles")
check(not bsrc:find("socket", 1, true) and select(2, bsrc:gsub("AI%.ask%(", "")) == 1, "nothing sent anywhere but the one question to the AI, when asked for")
check(not bsrc:find("Log%.[a-z]+%([^)]*title") and not bsrc:find('info%([^)]*%.word'), "the log names no book and no word")

---------------------------------------------------------------- a flashcard deck as a theme
do
    check(B.deckWord("Ishmael") == "ISHMAEL", "an answer of one word: the word")
    local w, l = B.deckWord("root CA")
    check(w == "ROOTCA" and l == "4,2", "a short phrase: run together, its parts' lengths for the clue")
    check(B.deckWord("café") == "CAFE" and B.deckWord("Moby-Dick") == "MOBYDICK" and B.deckWord("Ahab.") == "AHAB", "accents plain, hyphens joined, a full stop dropped")
    check(B.deckWord("AES-256") == nil and B.deckWord("Private key of the root CA") == nil and B.deckWord("ox") == nil
        and B.deckWord("Extraordinarily") == nil and B.deckWord("2, 3") == nil, "not a word: digits, more than three parts, too short or too long")
    local e = B.deckEntries({ { q = "Which  whale?", a = "Moby Dick" }, { q = "Primes", a = "2, 3", answers = { "2", "3" } },
        { q = "Who tells it?", a = "Ishmael" }, { q = "Again", a = "ishmael" }, { q = "", a = "Ahab" } })
    check(#e == 2 and e[1].word == "MOBYDICK" and e[1].clue == "Which whale? (4,4)" and e[2].word == "ISHMAEL" and e[2].clue == "Who tells it?",
        "a deck's words: the answers, the questions their clues; several right answers, repeats and empty questions left out")
    local note = "#flashcards #wgu\n**Flashcards: Crypto** \u{00B7} Part 1\n\nQ: Cipher of Caesar's time\nA: shift\n\nQ: Not secret key\nA: public\n\n"
        .. "Q: Signs a certificate\nA: CA\n\nQ: Hash family\nA: SHA\n\nQ: Long answer\nA: Private key of the root CA"
    local opts = { notes = { { name = "memos/1", content = note, tags = { "flashcards", "wgu" } }, { name = "memos/2", content = "Just a note" },
        { name = "memos/3", content = "#flashcards\nQ: a\nA: bb", archived = true }, { name = "memos/4", content = "#flashcards result", parent = "memos/1" } },
        book_decks = { { title = "Moby-Dick", part = "Loomings", made = 5, cards = { { q = "Narrator", a = "Ishmael" }, { q = "Captain", a = "Ahab" } } } } }
    local decks = B.flashcardDecks(opts)
    check(#decks == 2 and decks[1].id == "memo:memos/1" and decks[1].title == "Crypto" and #decks[1].entries == 3
        and decks[2].id == "book:Moby-Dick|Loomings|5" and decks[2].title == "Moby-Dick \u{00B7} Loomings" and #decks[2].entries == 2,
        "your decks: Memos' #flashcards notes (not archived ones, not comments), then the books' decks, each with its usable words")
    check(B.flashcardSet("book:Moby-Dick|Loomings|5", now, opts) == nil, "fewer than " .. B.DECK_MIN .. " usable answers: no set")
    opts.notes[1].content = note .. "\n\nQ: Block cipher\nA: AES"
    local fs = B.flashcardSet("memo:memos/1", now, opts)
    check(fs and fs.title == "Flashcards: Crypto" and fs.src.kind == "flashcards" and fs.src.id == "memo:memos/1" and #fs.entries == 4,
        "a deck's set: its words, titled by the deck")
    local clues = {}
    for _i, x in ipairs(fs.entries) do clues[x.word] = x.clue end
    check(clues.SHIFT == "Cipher of Caesar's time" and clues.AES == "Block cipher", "…the questions are the clues")
    check(B.start(plugin, "cross", fs) and B.playing(plugin, "cross").title == "Flashcards: Crypto", "a crossword on the deck")
    -- a deck's set keeps to its own words: no words of the list's (with their clues) among yours
    local P = require("gzreader_puzzles")
    local deckw = {}
    for _i, x in ipairs(fs.entries) do deckw[x.word] = true end
    local cw = P.dayCross(P.forSet(plugin, B.playing(plugin, "cross")))
    local others = 0
    for _i, w in ipairs(cw and cw.words or {}) do if not deckw[w.word] then others = others + 1 end end
    check(fs.own and cw and #cw.words >= 2 and others == 0, "the crossword: only the deck's words (" .. tostring(cw and #cw.words) .. " placed)")
    local ws = P.dayWords(P.forSet(plugin, B.makeSet(fs.src, fs.title, fs.entries, now + 5)))
    others = 0
    for _i, w in ipairs(ws and ws.words or {}) do if not deckw[w.word] then others = others + 1 end end
    check(ws and #ws.words >= 2 and others == 0, "the word search: only the deck's words (" .. tostring(ws and #ws.words) .. ")")
    -- again: the deck read again (cards added since are in), or these words when it's gone
    local was = B.flashcardDecks
    B.flashcardDecks = function() return was(opts) end
    opts.notes[1].content = opts.notes[1].content .. "\n\nQ: Stream of bits\nA: bitstream"
    local ag = B.againSet(plugin, "cross", now + 60)
    check(ag and #ag.entries == 5, "the deck again: read again, with its new card")
    opts.notes = {}
    ag = B.againSet(plugin, "cross", now + 120)
    check(ag and #ag.entries == 4 and ag.title == "Flashcards: Crypto", "…a deck gone: the words it had")
    B.flashcardDecks = was
end

print("== mahjong")
do
    local Mj = require("gzreader_mahjong")
    -- a fixed sequence for "random", so the deal is the same each run
    local seed = 12345
    local function rand(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n + 1 end
    for _i, l in ipairs(Mj.LAYOUTS) do
        local places = Mj.places(l)
        local cols, rows = Mj.size(l)
        check(#places % 4 == 0 and cols == 8 and rows == 7, l.id .. ": " .. #places .. " tiles, 8 × 7 places")
    end
    -- free: nothing on top, a side open
    local tiles = { { x = 0, y = 0, z = 0, s = "dots", n = 1 }, { x = 1, y = 0, z = 0, s = "dots", n = 1 }, { x = 2, y = 0, z = 0, s = "dots", n = 2 },
        { x = 1, y = 0, z = 1, s = "dots", n = 2 } }
    check(Mj.free(tiles, 1) and not Mj.free(tiles, 2) and Mj.free(tiles, 3) and Mj.free(tiles, 4), "free: the ends of a row and the tile on top; not the one under it")
    check(Mj.take({ tiles = tiles, moves = {} }, 1, 2) == nil and select(2, Mj.take({ tiles = tiles, moves = {} }, 1, 2)) == "blocked", "a tile under another can't be taken")
    check(select(2, Mj.take({ tiles = tiles, moves = {} }, 1, 3)) == "different", "two that don't match can't")
    local g0 = { tiles = tiles, moves = {} }
    check(Mj.take(g0, 3, 4) == true and tiles[3].gone and tiles[4].gone and #g0.moves == 1, "a matching pair of free tiles comes off")
    check(Mj.free(tiles, 2) and Mj.take(g0, 1, 2) == true and g0.over, "…which frees the one under (its right side open now): the last pair, the table clear")
    check(Mj.match({ s = "flower", n = 1 }, { s = "flower", n = 3 }) and Mj.match({ s = "season", n = 2 }, { s = "season", n = 4 })
        and not Mj.match({ s = "flower", n = 1 }, { s = "season", n = 1 }) and not Mj.match({ s = "dots", n = 1 }, { s = "bamboo", n = 1 }),
        "any flower matches any flower, any season any season; a face only its own")
    -- every deal can be cleared: taking the pairs the hints give clears it
    local cleared, dealt = 0, 0
    for _k = 1, 6 do
        for _i, l in ipairs(Mj.LAYOUTS) do
            local g = Mj.new(l.id, rand)
            dealt = dealt + 1
            local by = {}
            for _j, t in ipairs(g.tiles) do
                local c = (t.s == "flower" or t.s == "season") and t.s or (t.s .. t.n)
                by[c] = (by[c] or 0) + 1
            end
            local even = true
            for _c, n in pairs(by) do if n % 2 == 1 then even = false end end
            local guard = 0
            while not g.over and guard < 200 do
                guard = guard + 1
                local a, b = Mj.hint(g.tiles, rand, g.plan)
                if a then Mj.take(g, a, b) elseif not Mj.shuffle(g, rand) then break end
            end
            if g.over and even then cleared = cleared + 1 end
        end
    end
    check(cleared == dealt, "every deal has the faces in pairs and is cleared by following the hints (" .. cleared .. " of " .. dealt .. ")")
    -- …even after going your own way: a shuffle makes a new plan
    local own = Mj.new("towers", rand)
    for _k = 1, 6 do
        local list = Mj.pairsNow(own.tiles)
        local p = list[#list]
        if p then Mj.take(own, p[1], p[2]) end
    end
    local guard2 = 0
    while not own.over and guard2 < 200 do
        guard2 = guard2 + 1
        local a, b = Mj.hint(own.tiles, rand, own.plan)
        if a then Mj.take(own, a, b) elseif not Mj.shuffle(own, rand) then break end
    end
    check(own.over or Mj.clearable(own.tiles, rand) == false, "your own moves first, then the hints: cleared, or truly stuck (only Undo helps)")
    -- shuffle: the same faces, and the tiles left can still all come off
    local g = Mj.new("pyramid", rand)
    for _k = 1, 10 do local a, b = Mj.hint(g.tiles, rand, g.plan); Mj.take(g, a, b) end
    local before = {}
    for _j, t in ipairs(g.tiles) do if not t.gone then before[#before + 1] = t.s .. (t.n or "") end end
    check(Mj.shuffle(g, rand) and g.shuffles == 1, "Shuffle mixes the tiles left")
    local after = {}
    for _j, t in ipairs(g.tiles) do if not t.gone then after[#after + 1] = t.s .. (t.n or "") end end
    table.sort(before); table.sort(after)
    check(table.concat(before, ",") == table.concat(after, ",") and Mj.left(g.tiles) == 76 and Mj.clearable(g.tiles, rand), "…the same faces, all still able to come off")
    check(Mj.undo(g) and Mj.left(g.tiles) == 78 and g.undos == 1 and Mj.undo({ tiles = {}, moves = {} }) == false, "Undo puts the last pair back")
    -- a stack with nothing beside it: can't all come off
    check(not Mj.clearable({ { x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 1 } }) and Mj.clearable({ { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 } }),
        "two tiles stacked can't both come off; side by side they can")
    -- the kept game, a board cleared: the history, the counts, the achievements
    plugin.store.games.mahjong = nil
    local m, kg = Mj.state(plugin)
    check(m.played == 1 and kg.layout == "pyramid" and #kg.tiles == 96 and not Mj.begun(kg), "the first game: the Pyramid, dealt")
    Mj.deal(plugin)
    check(B.store(plugin).mahjong.game.layout == "towers" and B.store(plugin).mahjong.played == 2, "New game: the other layout")
    m, kg = Mj.state(plugin)
    local unlocked = {}
    local guard = 0
    kg.began = now - 300 -- (begun five minutes before: its time goes in the history)
    while not kg.over and guard < 200 do
        guard = guard + 1
        local a, b = Mj.hint(kg.tiles, rand, kg.plan)
        if not a then Mj.shuffle(kg, rand)
        else
            local out = Mj.play(plugin, a, b, now)
            for _j, u in ipairs(out.unlocked or {}) do unlocked[#unlocked + 1] = u.id or (u.a and u.a.id) or tostring(u) end
        end
    end
    local st = B.store(plugin)
    check(kg.over and m.wins == 1 and st.history[1].k == "mahjong" and st.history[1].s == "Towers" and st.stats.counts.mahjong == 1 and m.layouts.towers,
        "cleared: in the history (Towers), counted")
    check(st.history[1].d == 300 and st.history[1].h == nil, "…with its time (5 min) and no help taken, so the score card has a best time")
    check(st.unlocked.mahjong ~= nil and st.unlocked.mahjong_clean ~= nil and (kg.shuffles or 0) == 0 and st.unlocked.mahjong_both == nil,
        "…Clear table and Steady hand won (the plan's pairs need no shuffle); not Both tables yet")
    check(Mj.play(plugin, 1, 2, now) == nil and m.wins == 1, "a cleared table: nothing more to take, counted once")
    local GSj = require("gzreader_gameboardscreen")
    check(GSj.standing(plugin, "mahjong") == "done", "its card: Done")
    -- the screen's sums
    local MS = require("gzreader_mahjongscreen")
    local L = MS.layout(600, 800, function(n) return n end, false, Mj.layout("pyramid"))
    local bw = L.tw * 8 + L.depth * 5
    check(L.tw >= 40 and L.th > L.tw and L.area.x >= 0 and L.area.x + bw <= 600 and L.area.y + L.area.h <= L.notes.y and L.notes.y + L.notes.h <= L.buttons.hint.y,
        "on a Kindle 3's screen: tiles " .. L.tw .. " × " .. L.th .. ", the heap, the notes and the buttons apart")
    local t = { x = 3, y = 3, z = 3 }
    local tx, ty = MS.tileAt(L, t)
    check(MS.tileUnder(L, { { x = 3, y = 3, z = 2 }, t }, tx + 2, ty + 2) == 2, "a tap on a heap: the tile on top")
    local free = { 1, 2, 3 }
    local ts = { { x = 2, y = 2, z = 0 }, { x = 5, y = 2, z = 0 }, { x = 2, y = 5, z = 0 } }
    check(MS.nearest(ts, free, 1, "e") == 2 and MS.nearest(ts, free, 1, "s") == 3 and MS.nearest(ts, free, 1, "w") == nil, "the 5-way: to the nearest free tile that way")
    check(#MS.DOTS == 9 and #MS.DOTS[7] == 7 and #MS.DOTS[9] == 9, "dots drawn 1 to 9")
end

print("== the games' text is big enough to read")
do
    -- (the owner, 2026-12-01: text on the game board and in the games was too small. Sizes
    -- are scaled to the screen's width, so 9 was 9 px tall on a Kindle 3.)
    for _i, name in ipairs({ "gameboard", "puzzle", "bingo", "mancala", "mosaic", "wordtiles", "mahjong" }) do
        local f = assert(io.open(PLUGIN .. "/gzreader_" .. name .. "screen.lua", "rb"))
        local src = f:read("*a")
        f:close()
        local least, n = 99, 0
        for size in src:gmatch('getFace%([^()\n]-, (%d+)%)') do
            n = n + 1
            least = math.min(least, tonumber(size))
        end
        check(n > 0 and least >= 11, "gzreader_" .. name .. "screen.lua: no text set smaller than 11 (the smallest is " .. least .. ")")
    end
    local f = assert(io.open(PLUGIN .. "/gzreader_gameboardscreen.lua", "rb"))
    local bsrc = f:read("*a")
    f:close()
    check(bsrc:find('note = _("Choose a theme") end', 1, true) ~= nil, "a word game's card not played yet: Choose a theme (short enough for a narrow card)")
end

print("== spelling hive")
do
    local Hv = require("gzreader_hive")
    local WTm = require("gzreader_wordtiles")
    local W = require("gzreader_gamewords")
    -- a small list of its own: every word of a, c, e, l, n, r, t and a few that aren't
    local wl = os.tmpname()
    local f = assert(io.open(wl, "wb"))
    f:write(table.concat({ "ace", "acre", "cant", "career", "caret", "cart", "cater", "central", "clean", "cleaner", "crate", "dog", "earl", "lace", "lance",
        "lean", "learn", "neat", "race", "rant", "react", "real", "rental", "tale", "teal", "tear", "trace", "trance", "zebra" }, "\n") .. "\n")
    f:close()
    local real_path = WTm.wordsPath
    WTm.wordsPath = function() return wl end
    WTm.forgetWords()
    local text = WTm.wordText()
    check(Hv.lettersOf("central") == "acelnrt" and Hv.lettersOf("banana") == "abn", "a word's different letters, in order")
    local all = Hv.scan(text, "acelnrt")
    local has = {}
    for _i, w in ipairs(all) do has[w] = true end
    check(#all == 26 and has.central and has.career and has.lean and not has.ace and not has.dog and not has.zebra,
        "every word of four letters or more made only of the hive's letters (three letters, or another letter: not one)")
    check(Hv.points("lean", "acelnrt") == 1 and Hv.points("learn", "acelnrt") == 5 and Hv.points("central", "acelnrt") == 14 and Hv.isPangram("central", "acelnrt")
        and not Hv.isPangram("cleaner", "acelnrt"), "four letters 1 point, longer a point a letter, all seven letters 7 more")
    local k = Hv.build("acelnrt", "e", all, Pz.rng("b"))
    local with_e, total = 0, 0
    for _i, w in ipairs(all) do if w:find("e", 1, true) then with_e = with_e + 1; total = total + Hv.points(w, "acelnrt") end end
    check(k.letters:sub(1, 1) == "e" and #k.letters == 7 and Hv.lettersOf(k.letters) == "acelnrt" and #k.words == with_e and k.total == total and k.score == 0
        and Hv.build("acelnrt", "z", all) == nil, "a hive: the middle letter first, every word with it, all their points; none without a word of all seven")
    check(select(2, Hv.check(k, "ace")) == "short" and select(2, Hv.check(k, "zebra")) == "letters" and select(2, Hv.check(k, "cart")) == "centre"
        and select(2, Hv.check(k, "leer")) == "word" and Hv.check(k, "lean") == true, "a word: four letters, the hive's letters, the middle one, in the list")
    local out = Hv.submit(k, "LEAN")
    check(out.points == 1 and not out.pangram and k.score == 1 and #k.found == 1 and select(2, Hv.submit(k, "lean")) == "found", "a word played scores once")
    out = Hv.submit(k, "central")
    check(out.points == 14 and out.pangram and k.score == 15 and out.up ~= nil, "the word with all seven letters: 14 points, and a new name reached")
    local name, at, next_at = Hv.rank(0, 100)
    local name2, at2, next2 = Hv.rank(70, 100)
    local name3, at3, next3 = Hv.rank(100, 100)
    check(name == "Beginner" and at == 1 and next_at == 4 and name2 == "Brilliant" and at2 == 8 and next2 == 100 and name3 == "Full hive" and at3 == 9 and next3 == nil
        and Hv.goal({ total = 100 }) == 70 and Hv.goal({ total = 33 }) == 24, "the share's names: Beginner from nothing, Brilliant at 70 in 100, Full hive at all of them")
    local before = k.letters
    Hv.shuffle(k, Pz.rng("s1"))
    check(k.letters:sub(1, 1) == "e" and Hv.lettersOf(k.letters) == "acelnrt" and #k.letters == 7 and before:sub(1, 1) == "e", "Shuffle moves the outer letters; the middle one stays")
    local reached, full
    for _i, w in ipairs(k.words) do
        local o = Hv.submit(k, w)
        if o and o.goal then reached = k.score end
        if o and o.full then full = true end
    end
    check(reached and reached >= Hv.goal(k) and k.over and full and k.full and k.score == k.total and #k.found == #k.words, "Brilliant ends the game for the board; every word: a full hive")
    -- made from seeds: a seed with an S or without seven letters is passed over
    local made = Hv.make(Pz.rng("m"), text, { "class", "cats", "learn", "central" })
    check(made and Hv.lettersOf(made.letters) == "acelnrt" and #made.words >= 1 and made.total > 0 and Hv.make(Pz.rng("m"), text, { "cats", "dog" }) == nil,
        "a hive is made from a word with seven different letters and no S; none when no seed has them")
    -- the real lists: every hive has a word with all seven letters, a fair number of words, no S
    WTm.wordsPath = function() return PLUGIN .. "/data/games/words_en.txt" end
    WTm.forgetWords()
    local dir = W.dir
    W.dir = PLUGIN .. "/data/games"
    local fine = true
    for n = 1, 12 do
        local g = Hv.fresh("real " .. n)
        local pang = false
        if not g then fine = false; break end
        for _i, w in ipairs(g.words) do
            if Hv.isPangram(w, g.letters) then pang = true end
            if #w < 4 or not w:find(g.letters:sub(1, 1), 1, true) or w:find("[^" .. g.letters .. "]") or not WTm.isWord(w) then fine = false end
        end
        if not pang or g.letters:find("s", 1, true) or #g.words < Hv.FEW or #g.words > 90 then fine = false end
    end
    check(fine, "twelve hives from the real lists: a word with all seven letters in each, every answer a word with the middle letter, no S, enough words")
    -- the game kept, and the board
    plugin.store.games.hive = nil
    check(GS.standing(plugin, "hive") == "none" and plugin.store.games.hive == nil, "the board's card makes no hive just to draw itself")
    local m, kept = Hv.state(plugin)
    check(m.played == 1 and kept and #kept.found == 0 and select(1, Hv.state(plugin)).played == 1 and GS.standing(plugin, "hive") == "none", "a hive is made once and kept")
    local pangram
    for _i, w in ipairs(kept.words) do if Hv.isPangram(w, kept.letters) then pangram = w; break end end
    local hist = #plugin.store.games.history
    plugin.store.games.unlocked.hive, plugin.store.games.unlocked.hive_pangram = nil, nil
    local o = Hv.play(plugin, pangram, now + 4000)
    check(o.pangram and plugin.store.games.stats.hive_pangrams >= 1 and plugin.store.games.unlocked.hive_pangram and GS.standing(plugin, "hive") == "started"
        and select(2, Hv.play(plugin, "zzzz")) == "letters", "a word with all seven letters: the All seven trophy; the game has begun")
    for _i, w in ipairs(kept.words) do
        if not kept.over then Hv.play(plugin, w, now + 4100) end
    end
    local h = plugin.store.games.history[1]
    check(kept.over and m.wins == 1 and #plugin.store.games.history == hist + 1 and h.k == "hive" and h.s == kept.score .. " points" and plugin.store.games.unlocked.hive
        and GS.standing(plugin, "hive") == "done", "Brilliant reached: in the history with its points, the Busy bee trophy, the card says finished")
    local more
    for _i, w in ipairs(kept.words) do
        local r = Hv.play(plugin, w, now + 4200)
        if r then more = true end
    end
    check(more and #plugin.store.games.history == hist + 1 and m.wins == 1, "words found after Brilliant count for the hive, not as another finish")
    local m2, k2 = Hv.deal(plugin, now + 5000)
    check(m2.played == 2 and k2 and #k2.found == 0 and not k2.over, "New game: another hive")
    check(dkjson.decode(dkjson.encode(plugin.store.games.hive)).game.letters == k2.letters, "the game kept goes through JSON as it is")
    -- no lists on the device: no game, and nothing breaks
    WTm.wordsPath = function() return "/nonexistent/words.txt" end
    WTm.forgetWords()
    plugin.store.games.hive = nil
    local m3, k3 = Hv.state(plugin)
    check(m3.played == 0 and k3 == nil and select(2, Hv.play(plugin, "lean")) == "lists" and GS.standing(plugin, "hive") == "none", "without the word lists: no hive yet")
    W.dir = dir
    WTm.wordsPath = real_path
    WTm.forgetWords()
    os.remove(wl)
    local HS = require("gzreader_hivescreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 }, { 800, 600 } }) do
        for _j, keys in ipairs({ false, true }) do
            local L = HS.layout(sz[1], sz[2], function(n) return math.floor(n * math.min(sz[1], sz[2]) / 600) end, keys)
            local ok = L.fits and L.bar.y >= L.banner_h and L.bar.y + L.bar.h <= L.word.y
            for _k, c in ipairs(L.cells) do
                if c.y < L.word.y + L.word.h or c.y + c.h > L.actions.del.y or c.x < 0 or c.x + c.w > sz[1] then ok = false end
            end
            ok = ok and L.actions.del.y + L.actions.del.h <= L.found.y and L.found.y + L.found.h <= L.buttons.rules.y and L.actions.enter.x + L.actions.enter.w <= sz[1]
                and L.buttons.new.x + L.buttons.new.w <= sz[1] and #L.cells == 7
            check(ok, sz[1] .. " × " .. sz[2] .. (keys and " with keys" or "") .. ": the bar, the word, seven cells, the keys, the words found and the buttons, none over another")
        end
    end
    check(HS.whyText("centre") == "It needs the middle letter." and HS.playedText({ points = 14, pangram = true }) == "All seven letters! +14"
        and HS.playedText({ points = 5, up = "Solid" }) == "+5 \u{00B7} Solid" and HS.playedText({ points = 5, goal = true }):find("Brilliant", 1, true),
        "what the board says for a word")
    local shown = HS.wordsText({ letters = "eaclnrt", words = { "central", "clean", "lean", "learn" }, found = { "lean", "central" }, score = 15, total = 25 })
    check(shown:find("2 of 4 words \u{00B7} 15 of 25 points", 1, true) and shown:find("\u{2605} CENTRAL  14", 1, true) and shown:find("LEAN  1", 1, true)
        and shown:find("C \u{00D7}1   L \u{00D7}1", 1, true) and not shown:find("LEARN", 1, true), "Words: yours with their points, and how many are left by first letter (not the words)")
    check(HS.standingText({ score = 0, total = 100 }) == "Beginner \u{00B7} 0 points \u{00B7} 4 to Good start" and HS.standingText({ score = 100, total = 100 }) == "Full hive \u{00B7} 100 points",
        "how far: the name, the points, and the points to the next name")
end

print("== letter square")
do
    local Sq = require("gzreader_lettersquare")
    local WTm = require("gzreader_wordtiles")
    local W = require("gzreader_gamewords")
    local real_path = WTm.wordsPath
    WTm.wordsPath = function() return PLUGIN .. "/data/games/words_en.txt" end
    WTm.forgetWords()
    local dir = W.dir
    W.dir = PLUGIN .. "/data/games"
    check(Sq.traceable("source") and not Sq.traceable("letter"), "a word with a letter twice in a row can't be traced")
    local sides = Sq.lay("source", "emulation", Pz.rng("lay"))
    local function sideOf(ss, ch) for i, sd in ipairs(ss) do if sd:find(ch, 1, true) then return i end end end
    local laid = sides and #sides == 4
    for _i, word in ipairs({ "source", "emulation" }) do
        for i = 2, #word do if laid and sideOf(sides, word:sub(i, i)) == sideOf(sides, word:sub(i - 1, i - 1)) then laid = false end end
    end
    check(laid and #table.concat(sides) == 12 and Sq.lay("cat", "tree") == nil, "two words' twelve letters on four sides of three, no two that follow each other on one side")
    local seeds = Sq.seeds()
    local fine = #seeds > 1000
    for n = 1, 25 do
        local g = Sq.make(Pz.rng("sq " .. n), seeds)
        if not g then fine = false; break end
        local a, b = g.answer[1], g.answer[2]
        if a:sub(-1) ~= b:sub(1, 1) or not (WTm.isWord(a) and WTm.isWord(b)) then fine = false end
        local trial = { sides = g.sides, words = {}, answer = g.answer }
        local o1 = Sq.submit(trial, a)
        local o2 = o1 and Sq.submit(trial, b)
        if not (o1 and o2 and o2.won and trial.over and #table.concat(g.sides) == 12) then fine = false end
    end
    check(fine, "twenty-five squares from the real lists: each made from two everyday words that chain, and playing those two solves it")
    local k = { sides = { "rol", "uin", "tmc", "ase" }, words = {}, answer = { "source", "emulation" } }
    check(Sq.sideOf(k, "o") == 1 and Sq.sideOf(k, "e") == 4 and Sq.sideOf(k, "z") == nil and Sq.mustStart(k) == nil, "which side a letter is on")
    check(select(2, Sq.check(k, "at")) == "short" and select(2, Sq.check(k, "zoo")) == "letters" and select(2, Sq.check(k, "role")) == "side"
        and select(2, Sq.check(k, "mcr")) == "side" and select(2, Sq.check(k, "tuto")) == "word" and Sq.check(k, "source") == true,
        "a word: three letters, the square's letters, never two in a row from one side, in the list")
    check(Sq.canAdd(k, "", "s") == true and select(2, Sq.canAdd(k, "s", "a")) == "side" and Sq.canAdd(k, "s", "o") == true and select(2, Sq.canAdd(k, "s", "q")) == "letters",
        "a letter can follow one from another side")
    local out = Sq.submit(k, "SOURCE")
    local used, n = Sq.used(k)
    check(out and out.left == 6 and not out.won and n == 6 and used.s and not used.m and Sq.mustStart(k) == "e" and select(2, Sq.used(k, "em")) == 7,
        "a word played: its letters are used; the next starts with its last letter")
    check(select(2, Sq.check(k, "main")) == "start" and select(2, Sq.canAdd(k, "", "m")) == "start" and Sq.canAdd(k, "", "e") == true and select(2, Sq.check(k, "source")) == "start",
        "the next word must start with the last one's last letter")
    check(Sq.undo(k) and #k.words == 0 and Sq.mustStart(k) == nil and not Sq.undo(k), "the last word taken back")
    Sq.submit(k, "source")
    out = Sq.submit(k, "emulation")
    check(out.won and out.left == 0 and k.over and k.won and select(2, Sq.check(k, "nail")) == "over" and not Sq.undo(k) and not Sq.giveUp(k), "every letter used: solved, and the game is over")
    local g = { sides = { "rol", "uin", "tmc", "ase" }, words = { "source" }, answer = { "source", "emulation" } }
    check(Sq.giveUp(g) and g.over and g.won == false and g.shown and Sq.result(1) == "in 1 word" and Sq.result(3) == "in 3 words", "Solution ends the game unsolved")
    -- the game kept, and the board
    plugin.store.games.square = nil
    check(GS.standing(plugin, "square") == "none" and plugin.store.games.square == nil, "the board's card makes no square just to draw itself")
    local m, kept = Sq.state(plugin)
    check(m.played == 1 and kept and #kept.words == 0 and select(1, Sq.state(plugin)).played == 1, "a square is made once and kept")
    local hist = #plugin.store.games.history
    plugin.store.games.unlocked.square, plugin.store.games.unlocked.square_two = nil, nil
    local o1 = Sq.play(plugin, kept.answer[1], now + 6000)
    check(o1 and not o1.won and GS.standing(plugin, "square") == "started" and select(2, Sq.play(plugin, "zzz")) == "letters", "a word played: the game has begun")
    local o2 = Sq.play(plugin, kept.answer[2], now + 6100)
    local h = plugin.store.games.history[1]
    check(o2.won and m.wins == 1 and #plugin.store.games.history == hist + 1 and h.k == "square" and h.s == "in 2 words" and plugin.store.games.unlocked.square
        and plugin.store.games.unlocked.square_two and GS.standing(plugin, "square") == "done", "solved in two words: in the history, the Squared away and Two is plenty trophies")
    local m2, k2 = Sq.deal(plugin, now + 7000)
    check(m2.played == 2 and k2 and #k2.words == 0 and not k2.over, "New game: another square")
    check(dkjson.decode(dkjson.encode(plugin.store.games.square)).game.sides[4] == k2.sides[4], "the game kept goes through JSON as it is")
    WTm.wordsPath = function() return "/nonexistent/words.txt" end
    WTm.forgetWords()
    plugin.store.games.square = nil
    local m3, k3 = Sq.state(plugin)
    check(m3.played == 0 and k3 == nil and select(2, Sq.play(plugin, "source")) == "lists" and GS.standing(plugin, "square") == "none", "without the word lists: no square yet")
    W.dir = dir
    WTm.wordsPath = real_path
    WTm.forgetWords()
    local QS = require("gzreader_lettersquarescreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 }, { 800, 600 } }) do
        for _j, keys in ipairs({ false, true }) do
            local L = QS.layout(sz[1], sz[2], function(v) return math.floor(v * math.min(sz[1], sz[2]) / 600) end, keys)
            local ok = L.fits and #L.spots == 12 and L.status.y >= L.banner_h and L.status.y + L.status.h <= L.word.y
            for _k, sp in ipairs(L.spots) do
                if sp.cy - L.chip < L.word.y + L.word.h or sp.cy + L.chip > L.actions.del.y or sp.cx - L.chip < 0 or sp.cx + L.chip > sz[1] then ok = false end
            end
            -- (no two chips over each other)
            for a = 1, 12 do
                for b = a + 1, 12 do
                    local dx, dy = L.spots[a].cx - L.spots[b].cx, L.spots[a].cy - L.spots[b].cy
                    if dx * dx + dy * dy < (L.chip * 2) * (L.chip * 2) then ok = false end
                end
            end
            ok = ok and L.actions.del.y + L.actions.del.h <= L.played.y and L.played.y + L.played.h <= L.buttons.rules.y and L.buttons.new.x + L.buttons.new.w <= sz[1]
            check(ok, sz[1] .. " × " .. sz[2] .. (keys and " with keys" or "") .. ": the word, the square with twelve chips apart, the keys, the words played and the buttons")
        end
    end
    check(QS.whyText("start", { sides = k.sides, words = { "source" } }) == "The word must start with E." and QS.whyText("side") == "Two letters in a row can't be from the same side."
        and QS.overText({ won = true, words = { "a", "b", "c" }, answer = {} }) == "Solved in 3 words!"
        and QS.overText({ won = false, words = {}, answer = { "source", "emulation" } }) == "One way: SOURCE, then EMULATION.", "what the board says")
    check(QS.standingText({ sides = k.sides, words = { "source" } }, "em") == "7 of 12 letters used \u{00B7} word 2"
        and QS.standingText({ sides = k.sides, words = { "source", "emulation" }, over = true }, "") == "12 of 12 letters used", "how far: the letters used and which word you're on")
    -- the 5-way's mark over things that aren't in rows
    local Fc = require("gzreader_gamefocus")
    local items = { { x = 100, y = 100, w = 20, h = 20 }, { x = 200, y = 100, w = 20, h = 20 }, { x = 100, y = 200, w = 20, h = 20 }, { x = 210, y = 220, w = 20, h = 20 } }
    check(Fc.move(items, 1, "e") == 2 and Fc.move(items, 1, "s") == 3 and Fc.move(items, 1, "w") == nil and Fc.move(items, 1, "n") == nil and Fc.move(items, 3, "e") == 4
        and Fc.move(items, 4, "n") == 2 and Fc.move(items, 9, "e") == 1 and Fc.at(items, 205, 105) == 2 and Fc.at(items, 5, 5) == nil,
        "the mark goes to the nearest thing that way; nothing that way: it stays")
end

print("== pattern tiles")
do
    local Pt = require("gzreader_patterntiles")
    local even = true
    for n = 1, 30 do
        local k = Pt.make(Pz.rng("pattern " .. n))
        if #k.cells ~= 30 or k.cols ~= 5 or k.rows ~= 6 then even = false end
        for layer = 1, 3 do
            local count = {}
            for _i, c in ipairs(k.cells) do
                local ch = c:sub(layer, layer)
                if ch < "a" or ch:byte() - 96 > Pt.KINDS[layer] then even = false end
                count[ch] = (count[ch] or 0) + 1
            end
            for _ch, v in pairs(count) do if v % 2 ~= 0 then even = false end end
        end
        if Pt.left(k) ~= 90 then even = false end
    end
    check(even, "thirty trays made: thirty tiles of three things each, every ground, frame and heart on an even number of tiles")
    check(#Pt.shared("abc", "abd") == 2 and #Pt.shared("abc", "bca") == 0 and #Pt.shared("a-c", "a-c") == 2 and #Pt.shared("---", "---") == 0 and Pt.bare("---") and not Pt.bare("--a"),
        "what two tiles share: the same thing in the same place; a thing that's gone is shared with nothing")
    local k = { cols = 2, rows = 2, cells = { "abc", "abd", "ccd", "ccc" }, at = 0, run = 0, best = 0, breaks = 0, moves = 0 }
    local out = Pt.choose(k, 1)
    check(out.chose and not out.matched and k.at == 1 and k.run == 0 and k.moves == 0 and select(2, Pt.choose(k, 1)) == "same" and select(2, Pt.choose(k, 9)) == "bare",
        "the first tile is only chosen; the same tile again, or no tile, is refused")
    out = Pt.choose(k, 2)
    check(out.matched == 2 and k.cells[1] == "--c" and k.cells[2] == "--d" and k.at == 2 and k.run == 1 and k.best == 1 and Pt.left(k) == 8,
        "a tile with the same ground and frame: both come off both tiles, the run is 1, you go on from the second")
    out = Pt.choose(k, 4)
    check(out.broke and k.run == 0 and k.best == 1 and k.breaks == 1 and k.at == 4 and k.cells[2] == "--d" and k.cells[4] == "ccc", "a tile that shares nothing: the run ends, nothing comes off, you go on from it")
    check(Pt.hint(k) == 1 or Pt.hint(k) == 3, "a hint: a tile that shares something with the one you're on")
    out = Pt.choose(k, 3)
    check(out.matched == 2 and k.cells[4] == "--c" and k.cells[3] == "--d" and k.run == 1, "the run starts again with the next match")
    out = Pt.choose(k, 2)
    check(out.matched == 1 and k.cells[2] == "---" and k.cells[3] == "---" and k.at == 2 and k.run == 2 and select(2, Pt.choose(k, 3)) == "bare" and Pt.hint(k) == nil,
        "a match that leaves both tiles bare; a bare tile can't be chosen")
    out = Pt.choose(k, 1)
    check(out.chose and out.free and not out.broke and k.run == 2 and k.at == 1 and k.breaks == 1, "from a bare tile any tile may come next, and the run goes on")
    out = Pt.choose(k, 4)
    check(out.won and k.over and k.run == 3 and k.best == 3 and Pt.left(k) == 0 and k.at == 0 and select(2, Pt.choose(k, 1)) == "over" and Pt.result(k) == "a run of 3"
        and Pt.result({ breaks = 0, best = 9 }) == "unbroken", "the last match clears the tray: finished, with the longest run")
    -- every tray can be cleared: match pairs of each thing in turn
    local clears = true
    for n = 1, 10 do
        local t = Pt.make(Pz.rng("clear " .. n))
        local guard = 0
        while not t.over and guard < 400 do
            guard = guard + 1
            local from = t.at > 0 and t.cells[t.at] or nil
            local nxt = (from and not Pt.bare(from)) and Pt.hint(t) or nil
            if not nxt then
                for i, c in ipairs(t.cells) do if not Pt.bare(c) and i ~= t.at then nxt = i; break end end
            end
            if not nxt then break end
            Pt.choose(t, nxt)
        end
        if not t.over or Pt.left(t) ~= 0 then clears = false end
    end
    check(clears, "ten trays played by taking any match there is: every one clears")
    -- the game kept, and the board
    plugin.store.games.pattern = nil
    local m, kept = Pt.state(plugin)
    check(m.played == 1 and #kept.cells == 30 and select(1, Pt.state(plugin)).played == 1 and GS.standing(plugin, "pattern") == "none", "a tray is dealt once and kept")
    kept.cols, kept.rows, kept.cells = 2, 1, { "abc", "abc" }
    Pt.play(plugin, 1, now + 8000)
    local hist = #plugin.store.games.history
    plugin.store.games.unlocked.pattern, plugin.store.games.unlocked.pattern_unbroken = nil, nil
    local won = Pt.play(plugin, 2, now + 8100)
    local h = plugin.store.games.history[1]
    check(won.won and won.matched == 3 and m.wins == 1 and #plugin.store.games.history == hist + 1 and h.k == "pattern" and h.s == "unbroken"
        and plugin.store.games.unlocked.pattern and plugin.store.games.unlocked.pattern_unbroken and GS.standing(plugin, "pattern") == "done",
        "a tray cleared in one run: in the history as unbroken, the Clean tray and Unbroken trophies")
    local m2, k2 = Pt.deal(plugin, now + 9000)
    Pt.play(plugin, 1); Pt.play(plugin, 2)
    check(m2.played == 2 and #k2.cells == 30 and GS.standing(plugin, "pattern") == "started", "New game: another tray; a move made, the card says started")
    check(dkjson.decode(dkjson.encode(plugin.store.games.pattern)).game.cells[30] == k2.cells[30], "the game kept goes through JSON as it is")
    local PS = require("gzreader_patterntilesscreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 }, { 800, 600 } }) do
        for _j, keys in ipairs({ false, true }) do
            local L = PS.layout(sz[1], sz[2], function(v) return math.floor(v * math.min(sz[1], sz[2]) / 600) end, keys, 5, 6)
            check(L.fits and L.status.y >= L.banner_h and L.status.y + L.status.h <= L.note.y and L.note.y + L.note.h <= L.grid.y and L.grid.x >= 0
                and L.grid.x + L.grid.c * 5 <= sz[1] and L.grid.y + L.grid.c * 6 <= L.buttons.rules.y and L.buttons.new.x + L.buttons.new.w <= sz[1],
                sz[1] .. " × " .. sz[2] .. (keys and " with keys" or "") .. ": the note, five tiles by six and the buttons, none over another (a tile " .. L.grid.c .. ")")
        end
    end
    check(#PS.GROUND == Pt.KINDS[1] and #PS.FRAME == Pt.KINDS[2] and #PS.HEART == Pt.KINDS[3], "a colour for every ground, frame and heart")
    check(PS.standingText({ run = 2, best = 5, cells = { "a--", "---" } }) == "Run 2 \u{00B7} best 5 \u{00B7} 1 left" and PS.choseText({ broke = true }, {}):find("starts again", 1, true)
        and PS.choseText({ matched = 2 }, { run = 4 }) == "2 things matched. Run 4." and PS.overText({ breaks = 0, best = 45 }) == "Cleared in one unbroken run of 45!"
        and PS.overText({ breaks = 2, best = 12 }) == "Cleared! Your longest run: 12.", "what the tray says")
end

print("== triangles")
do
    local Tr = require("gzreader_triangles")
    local sound, ids = true, {}
    for _i, p in ipairs(Tr.PICTURES) do
        local ok, why = Tr.sound(p)
        if not ok then sound = false; print("    " .. p.id .. ": " .. tostring(why)) end
        local Bd = Tr.build(p)
        if ids[p.id] or #Bd.tris < 4 or #Bd.lines < 8 or type(p.title) ~= "string" then sound = false end
        ids[p.id] = true
    end
    check(sound and #Tr.PICTURES == 9, "nine pictures, each sound: no dot on another line or inside a triangle, no lines crossing, every colour named")
    check(select(2, Tr.sound({ id = "bad1", tris = { { 0, 0, 4, 0, 2, 3, "red" }, { 0, 0, 2, 0, 1, -1, "red" } } })) ~= nil
        and Tr.sound({ id = "bad2", tris = { { 0, 0, 4, 4, 0, 4, "red" }, { 0, 4, 4, 0, 4, 4, "nope" } } }) == false
        and Tr.sound({ id = "bad3", tris = { { 0, 0, 6, 0, 0, 6, "red" }, { 1, 1, 9, 2, 2, 9, "red" } } }) == false, "a picture with a dot on a line, a colour with no name or lines that cross isn't sound")
    local boat = Tr.build(Tr.picture("boat"))
    check(#boat.dots == 6 and #boat.lines == 10 and #boat.tris == 5 and Tr.lineKey(5, 2) == "2-5" and boat.line["1-2"] == 1, "the sailboat: six dots, ten lines, five triangles")
    local k = { pic = "boat", drawn = {}, misses = 0, hints = 0 }
    local counts = Tr.counts(k)
    local total = 0
    for _i, c in ipairs(counts) do total = total + c end
    check(total == 20 and counts[3] == 5 and counts[1] == 3, "each dot's number: the lines that start there (twice the lines in all)")
    local out = Tr.join(k, 1, 2)
    check(out.drawn and out.filled == 0 and #k.drawn == 1 and Tr.counts(k)[1] == 2 and select(2, Tr.join(k, 2, 1)) == "there" and select(2, Tr.join(k, 2, 2)) == "same",
        "a line of the picture is drawn once; its dots count one less")
    -- dots 1 (the mast's top) and 4 (the hull's corner): no line
    local a, b
    for i = 1, #boat.dots do
        for j = i + 1, #boat.dots do if not boat.line[Tr.lineKey(i, j)] then a, b = a or i, b or j end end
    end
    out = Tr.join(k, a, b)
    check(out.miss and k.misses == 1 and #k.drawn == 1, "two dots no line joins: a miss, nothing drawn")
    Tr.join(k, 2, 3)
    out = Tr.join(k, 1, 3)
    local filled = Tr.filled(k)
    check(out.filled == 1 and filled[1] and not filled[2], "the third side of a triangle fills it")
    local ha, hb = Tr.undrawn(k, 3)
    check((ha == 3 or hb == 3) and not Tr.drawnSet(k)[Tr.lineKey(ha, hb)], "a line still to draw, from the dot asked about")
    for _i, l in ipairs(boat.lines) do Tr.join(k, l.a, l.b) end
    local all = 0
    for _i in pairs(Tr.filled(k)) do all = all + 1 end
    check(k.over and #k.drawn == 10 and all == 5 and select(2, Tr.join(k, 1, 2)) == "over" and Tr.undrawn(k) == nil, "every line drawn: finished, every triangle filled")
    -- the game kept, and the board
    plugin.store.games.triangles = nil
    local m, kept = Tr.state(plugin)
    check(m.played == 1 and Tr.picture(kept.pic) and #kept.drawn == 0 and select(1, Tr.state(plugin)).played == 1 and GS.standing(plugin, "triangles") == "none", "a picture is chosen once and kept")
    local Bd = Tr.build(Tr.picture(kept.pic))
    local hist = #plugin.store.games.history
    plugin.store.games.unlocked.triangles, plugin.store.games.unlocked.triangles_clean = nil, nil
    local last
    for _i, l in ipairs(Bd.lines) do last = Tr.play(plugin, l.a, l.b, now + 10000) end
    local h = plugin.store.games.history[1]
    check(last.won and m.wins == 1 and #plugin.store.games.history == hist + 1 and h.k == "triangles" and h.s == Tr.picture(kept.pic).title
        and plugin.store.games.unlocked.triangles and plugin.store.games.unlocked.triangles_clean and GS.standing(plugin, "triangles") == "done"
        and plugin.store.games.stats.triangles_seen[kept.pic], "a picture finished without a miss: in the history by its name, the Dot to dot and Sure hand trophies")
    local first_pic = kept.pic
    local seen = { [first_pic] = true }
    for _i = 2, #Tr.PICTURES do
        local _m2, k2 = Tr.deal(plugin)
        seen[k2.pic] = true
    end
    local count = 0
    for _id in pairs(seen) do count = count + 1 end
    local _m3, again = Tr.deal(plugin)
    check(count == #Tr.PICTURES and again.pic == first_pic, "New game goes through every picture in turn before one comes again")
    local clean_before = plugin.store.games.stats.triangles_clean
    local hint = Tr.hint(plugin, nil, now + 11000)
    local m4, k4 = Tr.state(plugin)
    check(hint.drawn and hint.a and hint.b and k4.hints == 1 and #k4.drawn == 1 and GS.standing(plugin, "triangles") == "started", "a hint draws a line for you")
    for _i, l in ipairs(Tr.build(Tr.picture(k4.pic)).lines) do Tr.play(plugin, l.a, l.b, now + 11100) end
    check(k4.over and m4.wins == 2 and plugin.store.games.stats.triangles_clean == clean_before, "finished with a hint: finished, but not a clean one")
    check(dkjson.decode(dkjson.encode(plugin.store.games.triangles)).game.pic == k4.pic, "the game kept goes through JSON as it is")
    local TS = require("gzreader_trianglesscreen")
    for _i, sz in ipairs({ { 600, 800 }, { 758, 1024 }, { 1860, 2480 }, { 800, 600 } }) do
        for _j, keys in ipairs({ false, true }) do
            local L = TS.layout(sz[1], sz[2], function(v) return math.floor(v * math.min(sz[1], sz[2]) / 600) end, keys)
            check(L.fits and L.status.y + L.status.h <= L.page.y - L.dot and L.page.x - L.dot >= 0 and L.page.x + L.page.s + L.dot <= sz[1]
                and L.page.y + L.page.s + L.dot <= L.note.y and L.note.y + L.note.h <= L.buttons.rules.y and L.unit * 12 == L.page.s and L.dot * 2 < L.unit * 1.5,
                sz[1] .. " × " .. sz[2] .. (keys and " with keys" or "") .. ": the page of dots, the note and the buttons, none over another (a step " .. L.unit .. ", a dot " .. L.dot .. ")")
        end
    end
    check(TS.standingText({ pic = "boat", drawn = { "1-2" }, misses = 2 }) == "1 of 10 lines \u{00B7} 2 misses" and TS.standingText({ pic = "boat", drawn = {}, misses = 0 }) == "0 of 10 lines"
        and TS.overText({ pic = "boat", misses = 0, hints = 0 }) == "Sailboat! Finished without a miss." and TS.overText({ pic = "boat", misses = 1 }) == "Sailboat! Finished.", "what the page says")
    -- a triangle is filled a row at a time, inside its three points
    local rows, inside = 0, true
    local fake = { paintRect = function(_bb, x, y, w, hh) rows = rows + 1; if x < 10 or x + w > 51 or y < 10 or y > 40 or hh ~= 1 or w < 1 then inside = false end end }
    local BBm = require("ffi/blitbuffer")
    local gray = BBm.gray
    BBm.gray = function(v) return v end
    TS.triangle(fake, 10, 40, 50, 40, 30, 10, nil, 0.5)
    BBm.gray = gray
    check(rows == 31 and inside, "a triangle drawn: a strip for each row of pixels, none outside it")
end

print("== a game's page asks for its own refresh when it opens")
do
    -- (opened from a menu, only where the menu was got refreshed: the rest of the page
    -- showed what was under it until something was tapped)
    for _i, name in ipairs({ "puzzle", "gameboard", "daily", "bingo", "mancala", "mosaic", "wordtiles", "mahjong", "hangman", "battleship", "wordguess", "groups", "hive", "lettersquare", "patterntiles", "triangles" }) do
        local f = assert(io.open(PLUGIN .. "/gzreader_" .. name .. "screen.lua", "rb"))
        local src = f:read("*a")
        f:close()
        check(src:find('UIManager:show(self, "full")', 1, true) ~= nil and src:find("UIManager:show(self)\n", 1, true) == nil,
            "gzreader_" .. name .. "screen.lua: shown with a refresh of the whole screen")
    end
end

print("== how hard a game is (gzreader_gamelevel.lua)")
do
    local Level = require("gzreader_gamelevel")
    local saved_play, saved_levels = plugin.store.games.play, plugin.store.games.levels
    plugin.store.games.play, plugin.store.games.levels = {}, nil
    check(Level.of(plugin, "words") == "normal" and Level.has("words") and Level.has("hangman") and not Level.has("bingo") and not Level.has("mahjong"),
        "nothing chosen: Normal; the puzzles and word games have levels, Bingo and Mahjong don't")
    check(Level.set(plugin, "words", "hard") and Level.of(plugin, "words") == "hard" and Level.of(plugin, "cross") == "normal"
        and not Level.set(plugin, "words", "silly") and not Level.set(plugin, "bingo", "hard") and Level.of(plugin, "words") == "hard",
        "a level is chosen game by game; what isn't a level changes nothing")
    check(Level.name("easy") == "Easy" and Level.name("hard") == "Hard" and Level.name(nil) == "Normal"
        and Level.note("words", "easy") == "6 words in 8 × 8 letters, across and down" and Level.note("hangman", "hard") == "4 wrong letters and it's over"
        and Level.note("cross", "easy") == "About 6 words, each one's first letter given", "each level says what it means for the game: " .. Level.note("words", "easy"))
    local lnow = os.time({ year = 2031, month = 5, day = 2, hour = 9 })
    local function fresh(kind, level, theme)
        Level.set(plugin, kind, level)
        local st = B.categorySet(theme or "ocean", lnow)
        B.start(plugin, kind, st)
        return st, Pz.forSet(plugin, st)
    end
    -- word search
    local function ways(search)
        local seen, n = {}, 0
        for _i, w in ipairs(search.words) do
            local key = w.dx .. "," .. w.dy
            if not seen[key] then seen[key] = true; n = n + 1 end
        end
        return seen, n
    end
    local se, pe = fresh("words", "easy")
    local wse = Pz.dayWords(pe)
    local seen_e = ways(wse)
    local only_two = true
    for key in pairs(seen_e) do if key ~= "1,0" and key ~= "0,1" then only_two = false end end
    check(se.level == "easy" and wse.size == 8 and #wse.words == 6 and only_two, "word search, Easy: 8 × 8, six words, across and down only (" .. wse.size .. ", " .. #wse.words .. ")")
    local sn, pn = fresh("words", "normal")
    local wsn = Pz.dayWords(pn)
    local plain = Pz.wordSearch(tostring(sn.day), nil, nil, (function() local t = {} for _i, e in ipairs(Pz.setEntries(sn, 8)) do t[#t + 1] = e.word end return t end)(), true)
    check(sn.level == nil and wsn.size == 10 and #wsn.words == 8 and wsn.grid == plain.grid, "…Normal: as it always was (10 × 10, eight words, the very same puzzle)")
    local sh, ph = fresh("words", "hard")
    local wsh = Pz.dayWords(ph)
    local back = false
    for _i, w in ipairs(wsh.words) do if w.dx < 0 or w.dy < 0 then back = true end end
    check(sh.level == "hard" and wsh.size == 12 and #wsh.words == 12 and back, "…Hard: 12 × 12, twelve words, backwards too (" .. wsh.size .. ", " .. #wsh.words .. ")")
    local all8 = {}
    for seed = 1, 12 do for key in pairs(ways(Pz.wordSearch("ways" .. seed, 12, 12, nil, nil, 8))) do all8[key] = true end end
    check(all8["-1,-1"] and all8["-1,1"] and not ways(Pz.wordSearch("ways", 10, 8))["-1,-1"], "…its words can run every way, the diagonals backwards too (never on Normal)")
    -- a game that's going keeps its level; one chosen and not begun takes the new one
    sh.began = { words = lnow }
    Level.set(plugin, "words", "easy")
    check(sh.level == "hard" and Pz.dayWords(ph).size == 12, "a game that's going isn't changed by choosing another level")
    local sc2 = B.categorySet("space", lnow)
    B.start(plugin, "words", sc2)
    local before = Pz.dayWords(Pz.forSet(plugin, sc2)).size
    Level.set(plugin, "words", "hard")
    check(before == 8 and sc2.level == "hard" and Pz.dayWords(Pz.forSet(plugin, sc2)).size == 12, "a theme chosen and not begun: its puzzle is made again at the new level")
    -- crossword
    local ce, pce = fresh("cross", "easy")
    local cwe, fille = Pz.dayCross(pce)
    local firsts = true
    for _i, w in ipairs(cwe.words) do if fille:sub((w.y - 1) * cwe.cols + w.x, (w.y - 1) * cwe.cols + w.x) ~= w.word:sub(1, 1) then firsts = false end end
    check(ce.level == "easy" and #cwe.words <= 6 and #cwe.words >= 3 and firsts and select(2, fille:gsub("%u", "")) <= #cwe.words, "crossword, Easy: about six words, each one's first letter printed (" .. #cwe.words .. ")")
    Pz.crossSet(pce, (cwe.words[1].y - 1) * cwe.cols + cwe.words[1].x + (cwe.words[1].d == "a" and 1 or cwe.cols), "Q")
    Pz.crossClear(pce)
    check(select(2, Pz.dayCross(pce)) == fille, "…Clear rubs out what you wrote and leaves the printed letters")
    local pcn = select(2, fresh("cross", "normal"))
    local cwn, filln = Pz.dayCross(pcn)
    local pch = select(2, fresh("cross", "hard"))
    local cwh = Pz.dayCross(pch)
    check(not filln:find("%u") and #cwh.words > #cwn.words and #cwn.words > #cwe.words, "…Normal: nothing printed; Hard: more words (" .. #cwe.words .. " < " .. #cwn.words .. " < " .. #cwh.words .. ")")
    -- scramble
    local pse = select(2, fresh("scramble", "easy"))
    local sce = Pz.dayScramble(pse)
    local easy_ok = #sce.words >= 2
    for _i, e in ipairs(sce.words) do if #e.w > 6 or e.cur:sub(1, 1) ~= e.w:sub(1, 1) or e.cur == e.w then easy_ok = false end end
    check(easy_ok and sce.first, "scramble, Easy: words of six letters at most, the first letter in its place, the rest mixed")
    Pz.scrambleClear(pse)
    local still = true
    for _i, e in ipairs(Pz.dayScramble(pse).words) do if e.cur:sub(1, 1) ~= e.w:sub(1, 1) then still = false end end
    check(still, "…and still in its place after Start again")
    local psh = select(2, fresh("scramble", "hard"))
    local sch = Pz.dayScramble(psh)
    local hard_ok = #sch.words >= 2
    for _i, e in ipairs(sch.words) do if #e.w < 6 then hard_ok = false end end
    check(hard_ok, "…Hard: words of six letters or more")
    check(Pz.jumble("PUZZLE", "s", true):sub(1, 1) == "P" and Pz.jumble("PUZZLE", "s", true) ~= "PUZZLE" and Pz.jumble("PUZZLE", "s") == Pz.jumble("PUZZLE", "s", nil)
        and Pz.jumble("ALLL", "s", true) ~= "ALLL", "a jumble with its first letter kept; a word whose other letters are all one is mixed whole")
    -- sudoku
    local function printed(st) return select(2, st.given:gsub("[1-9]", "")) end
    local sud = { easy = Pz.sudoku("level test", 44), normal = Pz.sudoku("level test"), hard = Pz.sudoku("level test", 26) }
    check(printed(sud.easy) >= 44 and printed(sud.easy) <= 46 and printed(sud.normal) < printed(sud.easy) and printed(sud.hard) < printed(sud.normal)
        and Pz.sudokuCount((function() local t = {} for d in sud.hard.given:gmatch("%d") do t[#t + 1] = tonumber(d) end return t end)(), 2) == 1,
        "sudoku: more numbers printed on Easy, fewer on Hard, still one answer (" .. printed(sud.easy) .. " / " .. printed(sud.normal) .. " / " .. printed(sud.hard) .. ")")
    local ssu = B.sudokuSet(lnow)
    Level.set(plugin, "sudoku", "easy")
    B.start(plugin, "sudoku", ssu)
    check(ssu.level == "easy" and printed(Pz.daySudoku(Pz.forSet(plugin, ssu))) >= 44, "…the board's sudoku takes its level")
    -- maze
    check(Level.spec("maze", "easy").cell > 1 and Level.spec("maze", "hard").cell < 1 and Level.spec("maze", nil).cell == 1 and Level.ofSet({ level = "hard" }) == "hard"
        and Level.ofSet({}) == "normal" and Level.ofSet(nil) == "normal", "maze: bigger squares on Easy (a smaller maze), smaller on Hard; a set with no level is Normal")
    -- hangman, five letters, groups of four
    local H = require("gzreader_hangman")
    Level.set(plugin, "hangman", "hard")
    local hk = select(2, H.deal(plugin, lnow))
    check(hk.level == "hard" and H.allowed(hk.g) == 4 and H.allowed({}) == 6 and H.allowed({ max = 99 }) == 6, "hangman, Hard: four wrong letters allowed (six as ever without a level)")
    local wrong = {}
    for l in ("QXZJVKWYBFGMPHCDLNRSTAEIOU"):gmatch(".") do if #wrong < 4 and not hk.word:find(l, 1, true) then wrong[#wrong + 1] = l end end
    local last
    for i, l in ipairs(wrong) do
        last = H.apply(hk.g, l, {})
        if i == 2 then check(H.stage(hk.g) == 3 and not hk.g.over, "…two wrong of four: half the figure drawn") end
    end
    check(last and last.lost and hk.g.over and H.stage(hk.g) == 6, "…the fourth wrong letter ends it, the figure whole")
    Level.set(plugin, "hangman", "easy")
    local hk2 = select(2, H.deal(plugin, lnow + 1))
    check(H.allowed(hk2.g) == 8 and H.stage({ misses = 1, max = 8 }) == 1 and H.stage({ misses = 8, max = 8 }) == 6 and H.stage({ misses = 0, max = 8 }) == 0, "…Easy: eight")
    Level.set(plugin, "hangman", "normal")
    check(hk2.level == nil and hk2.g.max == nil and H.allowed(hk2.g) == 6 and plugin.store.games.levels.hangman == nil, "a game dealt and not begun takes a new level too (Normal: nothing kept)")
    local W5 = require("gzreader_wordguess")
    Level.set(plugin, "wordguess", "hard")
    local wk = select(2, W5.deal(plugin, lnow))
    check(wk.tries == 4 and W5.tries(wk) == 4 and W5.tries({}) == 6 and W5.tries({ tries = 50 }) == 6, "five letters, Hard: four guesses (six as ever without a level)")
    local list = W5.words()
    local n_bad = 0
    for _i, w in ipairs(list) do
        if w ~= wk.answer and n_bad < 4 then
            n_bad = n_bad + 1
            local out = W5.play(plugin, w, lnow)
            if n_bad == 4 then check(out and out.lost and wk.over, "…the fourth wrong guess ends it") end
        end
    end
    local WS = require("gzreader_wordguessscreen")
    local function px(v) return v end
    local L6, L8 = WS.layout(600, 800, px, false), WS.layout(600, 800, px, false, 8)
    check(L6.grid.rows == 6 and L8.grid.rows == 8 and L8.grid.c <= L6.grid.c and L8.grid.y + L8.grid.c * 8 <= L8.note.y and L8.fits, "…its screen draws as many rows as the game gives, and eight still fit")
    Level.set(plugin, "wordguess", "normal")
    local Q = require("gzreader_groups")
    Level.set(plugin, "groups", "hard")
    local qk = select(2, Q.deal(plugin, lnow))
    check(qk.max == 2 and Q.allowed(qk) == 2 and Q.allowed({}) == 4, "groups of four, Hard: two mistakes allowed (four as ever without a level)")
    Level.set(plugin, "groups", "easy")
    check(qk.max == 6 and Q.allowed(qk) == 6, "…Easy: six (the game dealt and not begun takes it)")
    Level.set(plugin, "groups", "normal")
    -- a challenge is the same puzzle for everyone: never a level of its own
    Level.set(plugin, "cross", "hard")
    local chset = { fixed = true, day = "challenge:x", kinds = { "cross" }, title = "c", src = { kind = "challenge" }, entries = B.categorySet("ocean", lnow).entries, challenge = 7 }
    B.start(plugin, "cross", chset)
    check(chset.level == nil, "a challenge's puzzle is always Normal, whatever your level")
    -- the game's menu offers it
    local gsrc2 = io.open(PLUGIN .. "/gzreader_gameboardscreen.lua"):read("*a")
    check(gsrc2:find('T(_("Difficulty: %1…"), Level.name(Level.of(plugin, kind)))', 1, true) ~= nil and type(GS.askLevel) == "function", "a game's menu has Difficulty… when the game has levels")
    plugin.store.games.play, plugin.store.games.levels = saved_play, saved_levels
end

print(string.format("game board: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
