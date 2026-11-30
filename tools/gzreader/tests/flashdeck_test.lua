-- Flashcard decks in the Notes tab (gzreader_flashdeck.lua): a #flashcards note's
-- cards read as the Memos fork reads them (web/src/lib/flashcards.ts), the
-- quiz (random order, a missed card once more, right the first time), the
-- fork's answer choices (POST /api/flashcards/choices, Memos:flashcardChoices)
-- and when they're asked for, and where the Notes tab opens a deck. No
-- widgets: the screens are driven in the emulator (emulator/flashcard_deck.lua).
--   luajit flashdeck_test.lua <plugin dir> <tests lib>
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
package.preload["gzreader_json"] = function() return { decode = function(s) return (dkjson.decode(s)) end, encode = dkjson.encode, list = function(t) return t end } end
package.preload["ffi/util"] = function()
    return { template = function(s, ...)
        local args = { ... }
        return (s:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
    end }
end
local settings_dir = os.tmpname()
os.remove(settings_dir)
os.execute("mkdir -p '" .. settings_dir .. "'")
package.preload["datastorage"] = function() return { getSettingsDir = function() return settings_dir end } end
package.preload["libs/libkoreader-lfs"] = function() return { attributes = function() return nil end } end
package.preload["gzreader_places"] = function() return { notes = function(_n, fallback) return fallback end } end
local files = {}
package.preload["luasettings"] = function()
    return { open = function(_s, path)
        files[path] = files[path] or { data = {}, flushed = 0 }
        local f = files[path]
        return { readSetting = function(_x, k) return f.data[k] end, saveSetting = function(_x, k, v) f.data[k] = v end,
            flush = function() f.flushed = f.flushed + 1 end }
    end }
end
local http = { calls = {}, answer = nil }
package.preload["gzreader_api"] = function()
    return { rawRequest = function(method, url, opts)
        http.calls[#http.calls + 1] = { method = method, url = url, opts = opts }
        local a = http.answer or {}
        return a.code, a.data, nil, a.err
    end }
end
local net = { connected = true, mode = "auto", usb = false, ran = 0 }
package.preload["gzreader_net"] = function()
    local N = {}
    setmetatable(N, { __index = function(_t, k) if k == "usb" then return net.usb end end })
    function N.connected() return net.connected end
    function N.mode() return net.mode end
    function N.run(fn) net.ran = net.ran + 1; fn() end
    return N
end
local async = { runs = 0 }
package.preload["gzreader_async"] = function()
    return { run = function(api, fn, done, name, opts)
        async.runs = async.runs + 1
        async.name, async.opts = name, opts
        done(fn(api))
    end }
end

local Deck = require("gzreader_flashdeck")
local Memos = require("gzreader_memos")
local Quiz = Deck.Quiz

---------------------------------------------------------------- reading a deck
print("== a deck's cards, as the fork reads them")
local made_here = table.concat({
    "#flashcards",
    "**Flashcards: Moby-Dick** \u{00B7} Chapter 16",
    "",
    "<details>",
    "<summary>What is a lay?</summary>",
    "",
    "A sailor's share of the voyage's profit.",
    "",
    "</details>",
    "",
    "<details>",
    "<summary>Who owns the &quot;Pequod&quot;?</summary>",
    "",
    "Peleg and Bildad, Quakers of Nantucket.",
    "",
    "</details>",
}, "\n")
local d = Deck.split(made_here)
check(#d.cards == 2 and d.cards[1].q == "What is a lay?" and d.cards[1].a == "A sailor's share of the voyage's profit.",
    "GZreader's own decks: a folded section a card, its title the question")
check(d.cards[2].q == 'Who owns the "Pequod"?', "the question's HTML entities read as the characters")
check(d.rest == "#flashcards\n**Flashcards: Moby-Dick** \u{00B7} Chapter 16", "the rest of the note: its tag and heading, without the cards")

local imported = "# Spanish verbs\n#flashcards\n\nQ: to eat\nA: comer\n\nQ: to drink\nA: beber\n(regular -er)\nQ: to live\nA: vivir\n\nQ: no answer here\n\nSome closing words."
local d2 = Deck.split(imported)
check(#d2.cards == 3 and d2.cards[2].a == "beber\n(regular -er)" and d2.cards[3].q == "to live",
    "Q: / A: lines: an answer runs on to a blank line or the next Q:")
check(d2.rest:find("Q: no answer here", 1, true) and d2.rest:find("Some closing words", 1, true) and not d2.rest:find("comer"),
    "a question with no answer stays in the rest, as in the fork")

local nested = "#flashcards\n<details>\n<summary>Outer</summary>\nThe answer\n<details>\n<summary>More</summary>\ninside\n</details>\nstill the answer\n</details>\nafter"
local d3 = Deck.split(nested)
check(#d3.cards == 1 and d3.cards[1].a:find("still the answer", 1, true) and d3.cards[1].a:find("<summary>More", 1, true) and d3.rest:find("after$"),
    "a section folded inside an answer is part of that answer")
local empty_sec = Deck.split("#flashcards\n<details>\n<summary></summary>\nx\n</details>")
check(#empty_sec.cards == 0 and empty_sec.rest:find("<details>", 1, true), "a section with no title isn't a card (it stays in the note)")
check(#Deck.split("a\r\nQ: one\r\nA: two\r\n").cards == 1, "Windows line ends read too")

print("== which notes are decks")
check(Deck.of({ tags = { "flashcards" }, content = made_here }) ~= nil, "tagged #flashcards by Memos: a deck")
check(Deck.of({ tags = { "FlashCards" }, content = made_here }) ~= nil, "the tag in any case")
check(Deck.of({ content = made_here }) ~= nil, "a note not sent yet: the tag in its text")
check(Deck.of({ tags = { "books" }, content = "Q: a\nA: b" }) == nil, "cards without the tag: an ordinary note")
check(Deck.of({ tags = { "flashcards" }, content = "#flashcards\nnothing to quiz on yet" }) == nil, "tagged, with no cards: an ordinary note")
check(Deck.of({ content = "#flashcardsextra\nQ: a\nA: b" }) == nil, "another tag that starts the same isn't it")

print("== what the deck screen shows")
local lines = Deck.restLines(d.rest)
check(#lines == 1 and lines[1] == "Flashcards: Moby-Dick \u{00B7} Chapter 16", "the rest above the deck: no tags line, no bold marks")
check(Deck.restLines("# Heading\n#flashcards #spanish\n[a link](https://example.com) and `code`")[2] == "a link and code", "links and code shown as their words")
check(Deck.plain("**bold** and *it* &amp; ~~old~~") == "bold and it & old", "a card's Markdown drawn as plain words")
local dots, are_dots = Deck.position(2, 4)
check(are_dots and dots == "\u{25CB} \u{25CF} \u{25CB} \u{25CB}", "up to 12 cards: a dot each, the one shown filled")
local words, w2 = Deck.position(3, 40)
check(not w2 and words == "Card 3 of 40", "past 12: Card 3 of 40")

---------------------------------------------------------------- the quiz
print("== the quiz")
local seq = { 0.1, 0.9, 0.5, 0.3, 0.7, 0.2, 0.8, 0.4, 0.6 }
local function rng() local k = 0; return function() k = k % #seq + 1; return seq[k] end end
local cards = Deck.withChoices(d2.cards, nil)
local s = Quiz.new(cards, rng())
check(#s.queue == 3 and s.total == 3 and not Quiz.multipleChoice(s), "without answer choices: each card once, turned over by hand")
local seen = {}
for _i, t in ipairs(Quiz.new(cards, rng()).queue) do seen[t.id] = true end
check(seen[1] and seen[2] and seen[3], "every card is in the quiz")
-- miss the first, know the rest
local first = Quiz.turn(s).id
Quiz.reveal(s); Quiz.mark(s, false); Quiz.mark(s, false); Quiz.next(s)
check(#s.queue == 4 and s.queue[4].id == first, "a card missed comes round once more, at the end (marked once)")
Quiz.reveal(s); Quiz.mark(s, true); Quiz.next(s)
Quiz.reveal(s); Quiz.mark(s, true); Quiz.next(s)
check(not Quiz.finished(s) and Quiz.turn(s).id == first, "the missed card is asked again before the end")
Quiz.reveal(s); Quiz.mark(s, true); Quiz.next(s)
check(Quiz.finished(s) and s.right == 2 and s.total == 3, "the end: 2 of 3 right the first time (the one got second time doesn't count)")
local s2 = Quiz.new(cards, rng())
for _k = 1, 3 do Quiz.mark(s2, false); Quiz.next(s2) end
for _k = 1, 3 do Quiz.mark(s2, false); Quiz.next(s2) end
check(Quiz.finished(s2) and #s2.queue == 6 and s2.right == 0, "missed again the second time: not asked a third time")

print("== multiple choice")
local with, any = Deck.withChoices(d2.cards, {
    { question = "to eat", answer = "comer", wrong = { "beber", "vivir", "  " } },
    { question = "to live", answer = "vivir", wrong = { "vivir", "correr" } },
})
check(any and #with[1].wrong == 2 and #with[2].wrong == 0 and #with[3].wrong == 1 and with[3].wrong[1] == "correr",
    "the fork's wrong answers go with their card by question and answer (blank ones, or the right answer, dropped)")
local m = Quiz.new(with, rng())
check(Quiz.multipleChoice(m), "a quiz with answers to choose from")
local t, right_i = nil, nil
for k = 1, 3 do
    if #Quiz.turn(m).options == 3 then t = Quiz.turn(m) break end
    Quiz.reveal(m); Quiz.mark(m, true); Quiz.next(m)
end
for i, o in ipairs(t.options) do if o == "comer" then right_i = i end end
check(t and right_i and #t.options == 3, "the right answer with the two wrong ones, shuffled")
local wrong_i = right_i % 3 + 1
check(Quiz.pick(m, wrong_i) == false and m.picked == wrong_i, "a wrong answer picked: wrong")
check(Quiz.pick(m, right_i) == nil, "only one pick a card")
check(m.queue[#m.queue] == t, "a wrong pick: the card comes round again")

---------------------------------------------------------------- the fork's route
print("== Memos:flashcardChoices")
local store = { server = "https://notes.example.com", token = "tok" }
local client = Memos:new(store)
Memos.forgetLacks()
http.answer = { code = 200, data = { cards = { { question = "to eat", answer = "comer", wrong = { "beber", 3, "" } }, { question = 1 } } } }
local got = client:flashcardChoices("memos/abc")
local call = http.calls[#http.calls]
check(call.method == "POST" and call.url == "https://notes.example.com/api/flashcards/choices", "POST /api/flashcards/choices, beside the API")
check(call.opts.body.memo == "memos/abc" and call.opts.headers.Authorization == "Bearer tok", "only the note's name is sent, with the access token")
check(type(got) == "table" and #got == 1 and #got[1].wrong == 1 and got[1].wrong[1] == "beber", "the cards and their wrong answers (anything else dropped)")
http.answer = { code = 412, data = { message = "text generation is not configured" } }
local no, why = client:flashcardChoices("memos/abc")
check(no == false and why == "no_ai", "412: the fork without text generation")
http.answer = { code = 429, data = { message = "too many" } }
no, why = client:flashcardChoices("memos/abc")
check(no == false and why == "busy", "429: its quizzes for the hour used up")
http.answer = { code = 404, data = { message = "memo not found" } }
no, why = client:flashcardChoices("memos/abc")
check(no == false and why == "not_found" and not client:lacks("flashcards"), "the fork's memo not found: not a Memos without flashcards")
http.answer = { code = nil, err = "connection refused" }
no, why = client:flashcardChoices("memos/abc")
check(no == nil and why == "unreachable", "no answer: unreachable")
http.answer = { code = nil, err = "timeout" }
no, why = client:flashcardChoices("memos/abc")
check(no == nil and why == "timeout", "no answer in time: timeout (not \"unreachable\")")
local copts = http.calls[#http.calls].opts
check(copts.timeouts[1] >= 120 and copts.timeouts[2] > copts.timeouts[1] and copts.direct == true,
    "the fork sends nothing until its AI is done (59 cards took over 10 s): the wait for the first byte is as long as the whole, and not through the request helper")
check(Deck.whyPlain("timeout"):find("too long", 1, true), "…the quiz says Memos took too long")
http.answer = { code = 404, data = { message = "Not Found" } }
no, why = client:flashcardChoices("memos/abc")
check(no == false and why == "lacks" and client:lacks("flashcards"), "stock Memos (no such route): remembered as lacking it")
local n = #http.calls
no, why = client:flashcardChoices("memos/abc")
check(#http.calls == n and no == false and why == "lacks", "…so it isn't asked again for a while")
Memos.forgetLacks()
http.answer = { code = 200, data = "<!doctype html>" }
local no2, why2 = client:flashcardChoices("memos/abc")
check(no2 == false and why2 == "lacks", "a web page instead of an answer: lacking it too")
Memos.forgetLacks()

print("== when the quiz asks for answer choices")
local plugin = { store = { memos = store } }
local note = { name = "memos/deck1", tags = { "flashcards" }, content = imported }
local deck = Deck.of(note)
local result, result_why
local function got_cb(w, y) result, result_why = w, y end
http.answer = { code = 200, data = { cards = { { question = "to eat", answer = "comer", wrong = { "beber", "vivir", "ir" } } } } }
local before = #http.calls
Deck.choices(plugin, note, deck.cards, got_cb)
check(#http.calls == before + 1 and async.name == "notes: flashcard choices" and async.opts.timeout > Deck.WAIT,
    "asked in the background, with a longer wait than the quiz's window")
check(result and #result[1].wrong == 3 and result_why == nil, "the cards come back with their answer choices")
before = #http.calls
result = nil
Deck.choices(plugin, note, deck.cards, got_cb)
check(#http.calls == before and result and #result[1].wrong == 3, "the next quiz on the same deck: the kept choices, nothing asked")
local edited = { name = "memos/deck1", tags = { "flashcards" }, content = imported .. "\nQ: to run\nA: correr" }
http.answer = { code = 412, data = {} }
Deck.choices(plugin, edited, Deck.of(edited).cards, got_cb)
check(#http.calls == before + 1 and result_why == "no_ai" and #result[1].wrong == 0, "the deck edited: asked again (and turned over by hand without the fork's AI)")
check(Deck.whyPlain("no_ai"):find("Settings", 1, true) and Deck.whyPlain("lacks") == nil, "the quiz says why there are no choices only when it's worth knowing")
before = #http.calls
Deck.choices(plugin, { tags = { "flashcards" }, content = imported, pending = true }, deck.cards, got_cb)
check(#http.calls == before and #result[1].wrong == 0, "a note not in Memos yet: turned over by hand, nothing asked")
net.connected, net.mode = false, "off"
Deck.choices(plugin, { name = "memos/deck2", tags = { "flashcards" }, content = imported }, deck.cards, got_cb)
check(#http.calls == before and #result[1].wrong == 0, "Wi-Fi switched off: turned over by hand, Wi-Fi left off")
net.connected, net.mode, net.usb = true, "auto", true
Deck.choices(plugin, { name = "memos/deck2", tags = { "flashcards" }, content = imported }, deck.cards, got_cb)
check(#http.calls == before, "syncing through a computer: nothing asked")
net.usb = false
Deck.choices({ store = {} }, { name = "memos/deck2", tags = { "flashcards" }, content = imported }, deck.cards, got_cb)
check(#http.calls == before and #result == 3, "Memos not connected: turned over by hand")
for k = 1, Deck.KEEP_CHOICES + 3 do Deck.keepChoices("memos/x" .. k, deck.cards, {}, 1000 + k) end
local kept = 0
for _k in pairs(files[Deck.choicesPath()].data.decks) do kept = kept + 1 end
check(kept == Deck.KEEP_CHOICES and Deck.keptChoices("memos/x1", deck.cards) == nil and Deck.keptChoices("memos/x" .. (Deck.KEEP_CHOICES + 3), deck.cards),
    "answer choices kept for the last " .. Deck.KEEP_CHOICES .. " decks, the oldest dropped")

---------------------------------------------------------------- the Notes tab and the code
print("== where the Notes tab opens a deck, and what's logged")
local function read(p) local f = assert(io.open(PLUGIN .. "/" .. p)); local text = f:read("*a"); f:close(); return text end
local nsrc = read("gzreader_notes.lua")
local show = nsrc:match("function Notes%.showNote%(plugin, memo, opts%)(.-)\nend\n")
check(show and show:find('require("gzreader_flashdeck")', 1, true) and show:find("Deck.of(memo)", 1, true) and show:find("opts.as_note", 1, true),
    "Notes.showNote opens a #flashcards note as a deck, unless asked for the note (More → Show as a note)")
check(show and show:find("drawing_note", 1, true) < show:find("gzreader_flashdeck", 1, true), "a drawing note still opens on its drawing first")
check(nsrc:find("(v.scroller or v.gz_deck)", 1, true), "archiving or deleting the note closes its deck screen too")
local dsrc = read("gzreader_flashdeck.lua")
check(dsrc:find("Show as a note", 1, true) and dsrc:find("Quiz me", 1, true) and dsrc:find("Start without them", 1, true),
    "the deck's More has Quiz me and Show as a note; the waiting window lets the quiz start without the choices")
local leaks = {}
for line in dsrc:gmatch("Log%.[a-z]+%(([^\n]*)") do
    line = line:gsub('"[^"]*"', '""') -- (what it says, not what it names)
    if line:find("%.q%f[%W]") or line:find("%.a%f[%W]") or line:find("content") or line:find("question") or line:find("answer%f[%W]") then leaks[#leaks + 1] = line end
end
for _i, l in ipairs(logged) do
    if l:find("comer", 1, true) or l:find("to eat", 1, true) or l:find("tok", 1, true) then leaks[#leaks + 1] = l end
end
check(#leaks == 0, "the log has counts only: no cards, no token (" .. table.concat(leaks, " | ") .. ")")
local msrc = read("gzreader_memos.lua")
local fc = msrc:match("function Memos:flashcardChoices%(name%)(.-)\nend\n")
check(fc and not fc:find("Log%."), "Memos:flashcardChoices logs nothing")

os.execute("rm -rf '" .. settings_dir .. "'")
print(string.format("flashcard decks: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
