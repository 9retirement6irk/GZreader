-- Flashcard decks in the Notes tab (gzreader_flashdeck.lua): a #flashcards note's
-- cards read as the Memos fork reads them (web/src/lib/flashcards.ts), the
-- quiz (random order, a missed card once more, right the first time), the
-- fork's answer choices (POST /api/flashcards/choices, Memos:flashcardChoices)
-- and when they're asked for, and where the Notes tab opens a deck. No
-- widgets: the screens are driven in the emulator (emulator/flashcard_deck.lua).
--   luajit flashdeck_test.lua <plugin dir> <tests lib>
local PLUGIN, LIB = arg[1], arg[2]
local function readAll(path)
    local f = assert(io.open(path, "rb"))
    local d = f:read("*a")
    f:close()
    return d
end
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

local queued = {}
package.preload["gzreader_notes"] = function()
    local seq = 0
    return { enqueue = function(_p, q) seq = seq + 1; q.id = "q" .. seq; queued[#queued + 1] = q; return q end, sendSoon = function() end }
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

---------------------------------------------------------------- card notes, results (the fork's PR #58)
print("== a card's note: a callout, else what follows the first paragraph (the fork's own cases)")
local function split(text) local ans, nt, k = Deck.splitAnswer(text); return { a = ans, n = nt, k = k } end
local r1 = split("51\n\n> [!NOTE]\n> AH = 51, ESP = 50.")
check(r1.a == "51" and r1.n == "AH = 51, ESP = 50." and r1.k == "note", "a NOTE callout is the note")
local r2 = split("First\n\nsecond\n\n> [!tip] Remember\n> both")
check(r2.a == "First\n\nsecond" and r2.n == "Remember\nboth" and r2.k == "tip", "any kind, in any case, its title the note's first line; the answer keeps its paragraphs")
local r3 = split("> [!NOTE]\n> only a note")
check(r3.a == "only a note" and r3.n == "" and r3.k == nil, "only a callout: that's the answer")
local r4 = split("Ishmael.\n\nThe narrator.\n\nAnd more.")
check(r4.a == "Ishmael." and r4.n == "The narrator.\n\nAnd more." and r4.k == nil, "no callout: what follows the first paragraph")
local folded = "<details>\n<summary>x</summary>\n\n> [!NOTE]\n> inside\n\n</details>"
local r5 = split(folded)
check(r5.a == folded and r5.n == "", "a callout inside a section folded in the answer stays put")
local fc = Deck.split("<details>\n<summary>AH?</summary>\n\n51\n\n> [!NOTE]\n> ESP = 50.\n\n</details>").cards
check(#fc == 1 and fc[1].a == "51" and fc[1].note == "ESP = 50." and fc[1].kind == "note", "a deck's card: its answer and its note")
local wc = Deck.withChoices(fc, { { question = "AH?", answer = "51", note = "ESP = 50.", wrong = { "50", "52", "49" } } })
check(#wc[1].wrong == 3 and wc[1].note == "ESP = 50." and wc[1].kind == "note", "the fork's choices still find their card (its answer without the note), the note kept")
print("== results saved as comments, as the fork writes and reads them")
local md = Deck.resultMarkdown({ right = 46, total = 59, seconds = 460, missed = { { q = "Which <AH> number?", a = "51", picked = "50" } } })
check(md:match("^[^\n]*") == "**Quiz \u{00B7} 46/59** (78%) \u{00B7} 7:40", "the first line: **Quiz · 46/59** (78%) · 7:40")
check(md:find("- Which &lt;AH&gt; number?\n  ~~50~~ \u{2192} 51", 1, true) and md:find("<details>\n<summary>Missed 1</summary>", 1, true),
    "the cards missed in a folded section: the question, your answer struck, the right one")
local back = Deck.parseResult(md)
check(back and back.right == 46 and back.total == 59 and back.seconds == 460 and #back.missed == 1 and back.missed[1] == "Which <AH> number?",
    "…read back: the score, how long, the questions missed")
check(Deck.parseResult("Great deck!") == nil, "an ordinary comment isn't a result")
check(Deck.parseResult(Deck.resultMarkdown({ right = 3, total = 3, seconds = 61, missed = {} })).seconds == 61, "a perfect quiz: no missed section")
local function res(ms) return { right = 0, total = 3, seconds = 1, missed = ms } end
local often = Deck.oftenMissed({ res({ "a", "b" }), res({ "a" }), res({ "c" }) }, 2)
check(#often == 1 and often[1] == "a", "the cards you keep missing: missed in two quizzes")
check(Deck.formatTime(59) == "0:59" and Deck.formatTime(600) == "10:00", "a quiz's length as m:ss")
local l1, l2 = Deck.history({ { right = 8, total = 10, at = os.time{ year = 2026, month = 11, day = 9, hour = 12 } }, { right = 9, total = 10 } })
check(l1 == "Last quiz 8 of 10 \u{00B7} Nov 9" and l2 == "2 quizzes \u{00B7} best 90%", "the deck's line: the last quiz, how many, the best")
check(Deck.isoTime("2026-11-29T21:41:40Z") == os.time{ year = 2026, month = 11, day = 29, hour = 21, min = 41, sec = 40 } + os.difftime(os.time(), os.time(os.date("!*t", os.time()))),
    "Memos' times read as UTC")
local merged = Deck.mergeResults({ { content = md, created = "2026-11-29T21:41:40Z" }, { content = "Nice deck", created = "x" } },
    { { right = 1, total = 3, pending = "q7" }, { right = 2, total = 3, pending = "q8" } }, { q7 = true })
check(#merged == 2 and merged[1].pending == "q7" and merged[2].right == 46 and merged[2].at,
    "from Memos: your results (not other comments), with one saved here still waiting on top (one already sent isn't twice)")

print("== the quiz's end: what was missed, how long")
local qz = Quiz.new(Deck.withChoices(fc, { { question = "AH?", answer = "51", wrong = { "50", "52", "49" } } }), rng())
local wrongi
for i, o in ipairs(Quiz.turn(qz).options) do if o ~= "51" then wrongi = i end end
Quiz.pick(qz, wrongi)
check(#qz.missed == 1 and qz.missed[1].picked ~= "51" and qz.missed[1].note == "ESP = 50.", "a card missed: kept with your answer and its note")
Quiz.next(qz, qz.started + 100)
local rightj
for i, o in ipairs(Quiz.turn(qz).options) do if o == "51" then rightj = i end end
Quiz.pick(qz, rightj)
Quiz.next(qz, qz.started + 130)
check(Quiz.finished(qz) and qz.seconds == 130 and qz.right == 0 and #qz.missed == 1, "the end: how long it took; got right the second time isn't missed twice")
local marks = {}
local qm = Quiz.new(Deck.withChoices(d2.cards, nil), rng())
qm.on_mark = function(_c, knew, is_first) marks[#marks + 1] = (knew and "y" or "n") .. (is_first and "1" or "2") end
Quiz.reveal(qm); Quiz.mark(qm, false); Quiz.next(qm)
check(marks[1] == "n1", "each card answered is told (the book's review boxes move with it)")
local sub = Quiz.only(d2.cards, { "to live", "nope" })
check(#sub == 1 and sub[1].q == "to live", "a quiz on just some cards")

print("== saving a result on the deck")
queued = {}
for k in pairs(files[Deck.choicesPath()].data.results or {}) do files[Deck.choicesPath()].data.results[k] = nil end
check(Deck.saveResult({ store = {} }, { name = "memos/deck1" }, { right = 2, total = 3, seconds = 70, missed = { { q = "to eat", a = "comer", picked = "beber" } } }, 5000),
    "Save to the deck")
check(#queued == 1 and queued[1].op == "comment" and queued[1].parent == "memos/deck1" and queued[1].content:find("**Quiz \u{00B7} 2/3** (67%) \u{00B7} 1:10", 1, true),
    "…queued as a comment on the note (sent when Memos can be reached)")
local kres = Deck.keptResults("memos/deck1")
check(#kres == 1 and kres[1].right == 2 and kres[1].pending == queued[1].id and kres[1].missed[1] == "to eat", "…and on the deck at once")
check(not Deck.saveResult({ store = {} }, { content = "x" }, { right = 1, total = 1, seconds = 1, missed = {} }), "a note not in Memos yet: not saved")

print("== comments in Memos")
store.prefix = "/api"
http.answer = { code = 200, data = { name = "memos/c1", content = "x", parent = "memos/deck1" } }
local made = client:createComment("memos/deck1", "**Quiz**")
local cc = http.calls[#http.calls]
check(made and cc.method == "POST" and cc.url == "https://notes.example.com/api/memos" and cc.opts.body.parent == "memos/deck1"
    and cc.opts.body.visibility == "PRIVATE", "newer Memos and the fork: a private memo with the deck as its parent")
store.prefix = "/api/v1"
client:createComment("memos/deck1", "**Quiz**")
check(http.calls[#http.calls].url == "https://notes.example.com/api/v1/memos/deck1/comments", "Memos before 26.10: its comments address")
store.prefix, store.user_name = "/api", "users/1"
http.answer = { code = 200, data = { memos = {
    { content = "old", createTime = "2026-11-01T00:00:00Z", creator = "users/1", parent = "memos/deck1" },
    { content = "new", createTime = "2026-11-20T00:00:00Z", creator = "users/1", parent = "memos/deck1" },
    { content = "theirs", createTime = "2026-11-21T00:00:00Z", creator = "users/2", parent = "memos/deck1" },
    { content = "a note", createTime = "2026-11-22T00:00:00Z", creator = "users/1" } } } }
local list = client:comments("memos/deck1")
check(http.calls[#http.calls].url:find("/api/memos?", 1, true) and http.calls[#http.calls].url:find("parent", 1, true), "the deck's comments: memos with it as their parent")
check(#list == 2 and list[1].content == "new" and list[2].content == "old", "only yours and only its comments, newest first")
http.answer = { code = 200, data = { memos = { { name = "memos/a", content = "note" }, { name = "memos/b", content = "**Quiz**", parent = "memos/a" } } } }
local page = client:list(nil)
check(#page.memos == 1 and page.memos[1].name == "memos/a", "the Notes board: comments (a saved result) aren't shown as notes")
store.user_name = nil

print("== the score line (the fork's line chart)")
local pts = Deck.scorePoints({ { right = 10, total = 10 }, { right = 5, total = 10 }, { right = 0, total = 10 } }, 104, 34, 2)
check(#pts == 3 and pts[1][1] == 2 and pts[3][1] == 102, "oldest at the left, newest at the right")
check(pts[1][2] == 32 and pts[2][2] == 17 and pts[3][2] == 2, "0% at the bottom, 100% at the top")
local many = {}
for k = 1, 12 do many[k] = { right = k, total = 12 } end
check(#Deck.scorePoints(many, 100, 30) == 8, "the last eight quizzes")
check(#Deck.scorePoints({ { right = 1, total = 2 } }, 100, 30) == 1, "one quiz: a single point")

print("== a book quiz's result: its deck found in Memos by its questions")
store.prefix = "/api"
local deck_note = table.concat({ "#flashcards", "**Flashcards: Moby-Dick**", "", "<details>", "<summary>Who tells   the story?</summary>", "",
    "Ishmael.", "", "</details>", "", "Q: What is a lay?", "A: A share." }, "\n")
http.answer = { code = 200, data = { memos = { { name = "memos/other", content = "#flashcards\nQ: x\nA: y", tags = { "flashcards" } },
    { name = "memos/moby", content = deck_note, tags = { "flashcards" } } } } }
local found = client:findDeck({ "Who tells the story?", "What is a lay?" })
check(found == "memos/moby" and http.calls[#http.calls].url:find("flashcards", 1, true), "the #flashcards note with every question asked (spacing aside)")
local nf, why_nf = client:findDeck({ "Who tells the story?", "A question since removed" })
check(nf == nil and why_nf == "no_deck", "a question not in any deck: none")
local posted = {}
local was_cc = client.createComment
client.createComment = function(_c, parent, content) posted[#posted + 1] = { parent = parent, content = content }; return { name = "memos/c" } end
local res_flush = client:flush({ { id = "q1", op = "comment", questions = { "What is a lay?" }, content = "**Quiz \u{00B7} 1/1** (100%) \u{00B7} 0:05" },
    { id = "q2", op = "comment", questions = { "gone" }, content = "x" } })
check(#posted == 1 and posted[1].parent == "memos/moby" and #res_flush.done == 2,
    "sent: the comment on the deck found; one whose deck is gone is dropped (nothing to save it on)")
client.createComment = was_cc

print("== the index card (the fork's): rules over the paper, never over the words")
local px = {}
local function C(v) return { v = v, getColor8 = function(c) return { a = c.v } end } end
local fakebb = { getPixel = function(_b, x, y) return C(px[y * 100 + x] or 0xFF) end, setPixel = function(_b, x, y, c) px[y * 100 + x] = c end }
px[10 * 100 + 5] = 0x00 -- (a letter's pixel on the line)
Deck._ruleOver(fakebb, 0, 9, 0, { 10 }, 1, 0xDD)
check(px[10 * 100 + 5] == 0x00 and px[10 * 100 + 4] == 0xDD and px[10 * 100 + 6] == 0xDD and px[11 * 100 + 4] == nil,
    "a rule across the white paper only: the ink stays, rows off the rule untouched")
check(Deck.CARD.red_at < Deck.CARD.red_at + Deck.CARD.rule and Deck.CARD.red == "#e3a3a3", "the fork's red line under the top, rules under it")

print("== the exam paper (option B)")
check(Deck.comment({ right = 8, total = 12 }, { right = 6, total = 12 }) == "Better than last time!"
    and Deck.comment({ right = 5, total = 12 }, { right = 6, total = 12 }) == "Keep at it!"
    and Deck.comment({ right = 6, total = 12 }, { right = 6, total = 12 }) == "Same as last time."
    and Deck.comment({ right = 6, total = 12 }, nil) == nil, "the teacher's word under the title: better, worse, the same, or none")
check(qz.missed[1].num == 1, "a card missed keeps its number on the paper (for the corrections)")
check(Deck.PAPER.row > 0 and Deck.PAPER.margin > 0, "the paper's ruled rows and red margin line")

print("== the pen on the exam paper: a loop round an answer, its bubble filled in")
do
    local zones = {
        { x = 100, y = 200, w = 600, h = 40, id = "a" },
        { x = 100, y = 240, w = 600, h = 80, id = "b" }, -- (an answer of two lines)
        { x = 500, y = 900, w = 120, h = 50, id = "next", button = true },
    }
    local function loop(cx, cy, rx, ry)
        local ring = {}
        for k = 0, 24 do ring[#ring + 1] = { cx + math.cos(k / 24 * 2 * math.pi) * rx, cy + math.sin(k / 24 * 2 * math.pi) * ry } end
        return ring
    end
    local function id(z) return z and z.id or nil end
    check(id(Deck.markedZone(loop(300, 220, 150, 30), zones, 40)) == "a", "a loop round an answer (a little over its row): that answer")
    check(id(Deck.markedZone({ { 130, 212 }, { 142, 226 }, { 131, 224 }, { 144, 214 } }, zones, 40)) == "a", "a scribble in its bubble: that answer")
    check(id(Deck.markedZone(loop(300, 280, 200, 55), zones, 40)) == "b", "a loop round an answer of two lines")
    check(Deck.markedZone(loop(300, 260, 200, 150), zones, 40) == nil, "a loop round several answers: none")
    check(Deck.markedZone(loop(560, 925, 40, 20), zones, 40) == nil, "a mark on a button isn't a tap on it")
    check(Deck.markedZone(loop(300, 600, 100, 30), zones, 40) == nil and Deck.markedZone({ { 300, 220 } }, zones, 40) == nil
        and Deck.markedZone(nil, zones, 40) == nil, "a mark on the bare paper, a single point, nothing: none")
    local sp = Deck.swipePoints({ x = 120, y = 220 }, "east", 60)
    check(sp[1][1] == 120 and sp[2][1] == 180 and sp[2][2] == 220 and id(Deck.markedZone(sp, zones, 40)) == "a",
        "a quick dash of the pen (told as a swipe): where it began and where it went")
    local nw = Deck.swipePoints({ x = 200, y = 300 }, "northwest", 100)
    check(math.abs(nw[2][1] - 129.29) < 0.1 and math.abs(nw[2][2] - 229.29) < 0.1 and Deck.swipePoints(nil, "east", 5) == nil, "a swipe on the slant; none without a place")
    local src = readAll(PLUGIN .. "/gzreader_flashdeck.lua")
    check(src:find('PanReleasePaper = { W.GestureRange:new{ ges = "pan_release"', 1, true) and src:find("if (tonumber(ges.distance) or 0) > Deck.MARK_SWIPE * (self.row_h or 0) then return false end", 1, true)
        and src:find("local z = Deck.markedZone(pts, self.zones, self.row_h)", 1, true),
        "the quiz's paper follows the pen; a long swipe isn't a mark")
end

print("== the red pen corrects the paper a stroke at a time")
do
    check(Deck.markPart("x", nil, true) == 1 and Deck.markPart("circle", nil, false) == 1, "not being corrected: every mark whole")
    check(Deck.markPart("x", 0.25, true) == 0.5 and Deck.markPart("circle", 0.25, true) == 0
        and Deck.markPart("x", 0.5, true) == 1 and Deck.markPart("circle", 0.5, true) == 0
        and Deck.markPart("x", 0.75, true) == 1 and Deck.markPart("circle", 0.75, true) == 0.5
        and Deck.markPart("circle", 1, true) == 1,
        "a wrong pick: its \u{2717} first (a stroke, then the other), then the loop round the right answer")
    check(math.abs(Deck.markPart("circle", 1 / 3, false) - 1 / 3) < 1e-9 and Deck.markPart("circle", 1, false) == 1
        and Deck.markPart("circle", 7, false) == 1 and Deck.markPart("circle", -1, false) == 0,
        "the right pick: only the loop, from the start")
    check(Deck.MARK_FRAMES.crossed == 4 and Deck.MARK_FRAMES.right == 3 and Deck.MARK_GAP > 0 and Deck.MARK_GAP <= 0.2, "a few pictures, close together")
    -- QuizScreen:correct, cut out of the source and run on stand-ins
    local src = readAll(PLUGIN .. "/gzreader_flashdeck.lua")
    local function cut(name)
        local from = src:find("    function QuizScreen:" .. name .. "(", 1, true)
        local to = src:find("\n    end\n", from, true)
        return src:sub(from, to + 8)
    end
    local QS = {}
    local later, dirty = {}, 0
    local env = setmetatable({ QuizScreen = QS, Deck = Deck,
        W = { UIManager = { scheduleIn = function(_s, _gap, fn) later[#later + 1] = fn end, setDirty = function() dirty = dirty + 1 end } } }, { __index = _G })
    assert(load(cut("stopCorrecting") .. cut("correct"), "correct", "t", env))()
    local function run() local fn = table.remove(later, 1); if fn then fn() end; return fn ~= nil end
    local v = setmetatable({ paper_items = { { text = "a", mark = "x" }, { text = "b", mark = "circle" }, { text = "c" } } }, { __index = QS })
    v:correct()
    local shown = { v.mark_t }
    check(v.mark_crossed == true and v.mark_t == 0.25 and #later == 1, "a wrong pick: the first of 4 pictures with the answer's own redraw, the next in a moment")
    while run() do shown[#shown + 1] = v.mark_t or "whole" end
    check(#shown == 4 and shown[2] == 0.5 and shown[3] == 0.75 and shown[4] == "whole" and dirty == 3 and v.mark_crossed == nil,
        "then a picture at a time, the last one the paper as it stays")
    local r = setmetatable({ paper_items = { { text = "b", mark = "circle" } } }, { __index = QS })
    r:correct()
    check(r.mark_crossed == false and math.abs(r.mark_t - 1 / 3) < 1e-9, "the right pick: 3 pictures of the loop")
    r:stopCorrecting() -- (Next tapped meanwhile)
    dirty = 0
    while run() do end
    check(r.mark_t == nil and dirty == 0, "something done meanwhile: the pen stops, the paper is whole, nothing more is drawn")
    local none = setmetatable({ paper_items = { { text = "c" } } }, { __index = QS })
    none:correct()
    check(none.mark_t == nil and #later == 0, "nothing to mark (a card turned over by hand): no pictures")
    check(src:find('if type(right) == "boolean" then self:correct() end', 1, true) and src:find("local part = it.mark and Deck.markPart(it.mark, screen.mark_t, screen.mark_crossed) or 1", 1, true)
        and src:find("for k = 0, math.floor(72 * part) do", 1, true),
        "an answer given starts it (a box ticked doesn't); the paper draws only so much of each mark")
end

print("== a deck's sticky note on the board")
local sd = Deck.split(made_here)
check(Deck.name(sd) == "Flashcards: Moby-Dick \u{00B7} Chapter 16", "the deck's name: its first line of words (no tags, no bold marks)")
local st = Deck.stickyText(sd, nil, 0)
check(st == "Flashcards: Moby-Dick \u{00B7} Chapter 16\n2 cards\n\u{2022} What is a lay?\n\u{2022} Who owns the \"Pequod\"?",
    "the sticky says the name, how many cards and the questions (not <details> and <summary>)")
check(not st:find("<", 1, true) and not st:find("#flashcards", 1, true) and not st:find("A sailor", 1, true), "…no Markdown, no tag line, no answers")
local st2 = Deck.stickyText(sd, { { right = 8, total = 12 } }, 1)
check(st2:find("2 cards \u{00B7} last quiz 8 of 12", 1, true) and not st2:find("What is a lay?", 1, true) and st2:find("Pequod", 1, true),
    "…your last quiz with it; the first question left out when it's drawn as a card")

---------------------------------------------------------------- multiple choice and editing (the fork's PR #60)
do
    -- the fork's task-list answers
    local r, w = Deck.readChoices("- [x] comer\n- [ ] beber\n- [ ] dormir")
    check(r and #r == 1 and r[1] == "comer" and #w == 2 and w[2] == "dormir", "a task list: one right answer, two wrong")
    check(Deck.readChoices("- [x] comer\n- [x] beber") == nil, "all ticked: not a question (an answer list)")
    check(Deck.readChoices("- [ ] a\n- [ ] b") == nil, "none ticked: not a question")
    check(Deck.readChoices("- [x] a") == nil, "one item: not a question")
    check(Deck.readChoices("comer\n- [ ] beber") == nil, "words besides the list: not a question")
    local deck = "#flashcards\n**Flashcards: Spanish** \u{00B7} Verbs\n\n<details>\n<summary>to eat</summary>\n\n- [x] comer\n- [ ] beber\n- [ ] dormir\n\n> [!TIP]\n> -er verb.\n\n</details>\n\n"
        .. "<details>\n<summary>Primes</summary>\n\n- [x] 2\n- [x] 3\n- [ ] 4\n\n</details>\n\n<details>\n<summary>to drink</summary>\n\nbeber\n\n</details>"
    local d = Deck.split(deck)
    local c1, c2, c3 = d.cards[1], d.cards[2], d.cards[3]
    check(#d.cards == 3, "three cards read")
    check(c1.a == "comer" and #c1.choices == 2 and c1.note == "-er verb." and c1.kind == "tip", "a question's answer, its choices and its note")
    check(c2.a == "2, 3" and c2.answers and #c2.answers == 2, "several right answers")
    check(c3.a == "beber" and c3.choices == nil, "a flashcard stays a flashcard")
    -- progress: a card made a question keeps its key (its question and right answer)
    local Cards = require("gzreader_flashcards")
    check(Cards.cardKey({ q = "to eat", a = "comer" }) == Cards.cardKey(c1), "a card made a question keeps its place in the boxes")
    check(Deck.allOwnChoices({ c1, c2 }) and not Deck.allOwnChoices(d.cards), "own choices: all, or not")
    -- the quiz: one answer
    local half = function() return 0.5 end
    local s = Quiz.new(Deck.withChoices({ c1 }, {}), half)
    local t = Quiz.turn(s)
    check(#t.options == 3 and not Quiz.several(t), "a question: its three answers to choose from")
    local right
    for i, o in ipairs(t.options) do if o == "comer" then right = i end end
    Quiz.pick(s, right)
    check(s.right == 1, "the right answer picked")
    -- several right answers: ticked, then checked
    s = Quiz.new(Deck.withChoices({ c2 }, {}), half)
    t = Quiz.turn(s)
    check(Quiz.several(t) and #Quiz.rights(t.card) == 2, "several right answers: tick them all")
    local idx = {}
    for i, o in ipairs(t.options) do idx[o] = i end
    Quiz.toggle(s, idx["2"])
    check(s.picked == nil, "a tick doesn't answer it")
    Quiz.toggle(s, idx["4"]); Quiz.toggle(s, idx["4"]); Quiz.toggle(s, idx["3"])
    Quiz.check(s)
    check(s.picked == -1 and #(s.missed or {}) == 0, "2 and 3 ticked, checked: right")
    s = Quiz.new(Deck.withChoices({ c2 }, {}), half)
    t = Quiz.turn(s)
    for i, o in ipairs(t.options) do idx[o] = i end
    Quiz.toggle(s, idx["2"])
    Quiz.check(s)
    check(#(s.missed or {}) == 1, "only one of the two: wrong")

    -- editing, as cards
    local ec = Deck.editable(deck, 1)
    check(ec.question == "to eat" and ec.options and #ec.options == 3 and ec.options[1].right and not ec.options[2].right
        and ec.note == "-er verb." and ec.kind == "tip", "a question read to edit")
    local e3 = Deck.editable(deck, 3)
    check(e3.answer == "beber" and e3.options == nil, "a flashcard read to edit")
    ec.options[2].text = "tomar"
    local md = Deck.cardMarkdown(ec)
    check(md:find("- %[x%] comer") and md:find("- %[ %] tomar") and md:find("> %[!TIP%]\n> %-er verb%."), "written back: a task list and a callout")
    local again = Deck.replaceCard(deck, 1, md)
    check(Deck.split(again).cards[1].choices[1] == "tomar" and #Deck.split(again).cards == 3 and again:find("Primes", 1, true), "one card replaced, the rest kept")
    local gone = Deck.replaceCard(deck, 2, nil)
    check(#Deck.split(gone).cards == 2 and not gone:find("Primes", 1, true) and Deck.split(gone).cards[2].q == "to drink", "a card deleted")
    local added = Deck.insertCard(deck, 1, Deck.cardMarkdown({ question = "to sleep", answer = "dormir", note = "" }))
    local ad = Deck.split(added).cards
    check(#ad == 4 and ad[2].q == "to sleep" and ad[3].q == "Primes", "a card put after the one shown")
    check(Deck.split(Deck.insertCard("#flashcards", nil, Deck.cardMarkdown({ question = "Q", answer = "A" }))).cards[1].a == "A", "a first card in an empty deck")
    check(Deck.cardMarkdown({ question = "a < b", answer = "yes" }):find("<summary>a &lt; b</summary>", 1, true), "the question escaped")
    local ok, why = Deck.cardReady(Deck.emptyCard(true))
    check(not ok and why, "an empty question can't be saved")
    local q = Deck.emptyCard(true); q.question = "Q"; q.options[1].text = "a"
    check(not Deck.cardReady(q), "no wrong answer yet: not ready")
    q.options[2].text = "b"
    check(Deck.cardReady(q) and not Deck.cardMarkdown(q):find("%- %[ %] \n"), "ready; empty choices left out")
    -- the heading
    local h = Deck.header(deck)
    check(h.title == "Spanish" and h.subtitle == "Verbs", "the deck's name and part")
    local nh = Deck.setHeader(deck, "Español", "")
    check(nh:find("**Flashcards: Español**\n", 1, true) and #Deck.split(nh).cards == 3, "the name changed")
    local fresh = Deck.setHeader("#flashcards\n\n<details>\n<summary>Q</summary>\n\nA\n\n</details>", "New", "Part")
    check(fresh:find("^#flashcards\n%*%*Flashcards: New%*%* \u{00B7} Part"), "a heading put after the tag")
    -- the "/" menu
    local m1 = Deck.menuMarkdown("flashcard", "Notes", { question = "Q", answer = "A" })
    check(m1:find("^#flashcards\n\n<details>"), "a flashcard in an untagged note brings the tag")
    check(not Deck.menuMarkdown("question", "#flashcards x", { question = "Q", answer = "A" }):find("#flashcards"), "already tagged: no second tag")
    local m3 = Deck.menuMarkdown("deck", "", { question = "Q", answer = "A" }, "Birds")
    check(m3:find("**Flashcards: Birds**", 1, true) and #Deck.split(m3).cards == 1, "a deck: its heading and first card")
    local Blocks = require("gzreader_blocks")
    check(Blocks.menuItem("flashcard") and Blocks.menuItem("question") and Blocks.menuItem("deck"), "the / menu has the flashcard items")
    check(Blocks.menuMarkdown("flashcard", m1) == m1 and Blocks.menuMarkdown("flashcard") == nil, "a card's Markdown put in as made")
end

---------------------------------------------------------------- the quiz's setup (the fork's PR #61)
do
    local cards = {}
    for i = 1, 30 do cards[i] = { q = "q" .. i, a = "a" .. i } end
    local results = { { right = 8, total = 10, missed = { "q2", "q5", "q2" } }, { right = 28, total = 30, missed = { "q5", "q9" } },
        { right = 29, total = 30, missed = { "q9" } } }
    check(table.concat(Deck.lastMissed(results), ",") == "q2,q5", "missed last time: the newest result's, once each")
    local pools = Deck.quizPools(cards, results)
    check(#pools.all == 30 and #pools.last == 2 and #pools.often == 2 and pools.often[1].q == "q5" and pools.often[2].q == "q9",
        "the setup's three: all 30, missed last time 2, missed more than once 2 (q5, q9)")
    check(#Deck.quizPools(cards, {}).last == 0, "no saved quiz: nothing missed yet")
    check(table.concat(Deck.quizCounts(30), ",") == "10,20,0" and table.concat(Deck.quizCounts(60), ",") == "10,20,50,0"
        and table.concat(Deck.quizCounts(5), ",") == "0", "how many: 10, 20, 50 below the pool's size, then all")
    local d = Deck.quizDefault(pools)
    check(d.source == "all" and d.count == 20, "first: all cards, 20 of a pool over 20")
    check(Deck.quizDefault(pools, { source = "last", count = 0 }).source == "last", "the last choice kept for the next quiz")
    check(Deck.quizDefault(Deck.quizPools(cards, {}), { source = "last", count = 0 }).source == "all", "…unless that pool is empty now")
    local n = 0
    local picked = Deck.pickCards(cards, 10, function() n = n + 1; return ((n * 7) % 13) / 13 end)
    local seen, ordered = {}, true
    for i, c in ipairs(picked) do
        seen[c.q] = true
        if i > 1 and tonumber(c.q:sub(2)) < tonumber(picked[i - 1].q:sub(2)) then ordered = false end
    end
    local distinct = 0
    for _k in pairs(seen) do distinct = distinct + 1 end
    check(#picked == 10 and distinct == 10 and ordered, "10 picked at random, each once, in the deck's order")
    check(#Deck.pickCards(cards, 0) == 30 and #Deck.pickCards(cards, 50) == 30, "all: every card")
    -- scores compared only between quizzes on the whole deck
    local _, l2 = Deck.history(results, 30)
    check(l2 == "2 quizzes \u{00B7} best 97%", "best and how many: the whole deck's quizzes (" .. tostring(l2) .. ")")
    local l1 = Deck.history(results, 30)
    check(l1:find("Last quiz 8 of 10", 1, true), "…but the last quiz is the last, some cards or all")
    check(#Deck.wholeResults(results, 30) == 2 and #Deck.wholeResults(results) == 3, "the whole deck's results")
    -- only the chosen cards are asked about
    local src = io.open(PLUGIN .. "/gzreader_memos.lua"):read("*a")
    check(src:find("questions = questions", 1, true), "the fork asked about the chosen cards only (questions)")
end

---------------------------------------------------------------- editing in line (gzreader_deckedit.lua)
do
    local DE = require("gzreader_deckedit")
    local note = "#flashcards #wgu\n**Flashcards: Crypto** \u{00B7} Part 1\n\nIntro words.\n\n"
        .. "<details>\n<summary>Which key signs?</summary>\n\nPrivate key of the root CA\n\n> [!NOTE]\n> The CA signs it.\n\n</details>\n\n"
        .. "<details>\n<summary>Primes</summary>\n\n- [x] 2\n- [ ] 4\n\n</details>\n\nQ: to drink\nA: beber\n\nLast words."
    local doc = DE.load(note)
    check(DE.count(doc) == 3 and doc.title == "Crypto" and doc.subtitle == "Part 1" and doc.tags == "#flashcards #wgu", "loaded: 3 cards, the name, part and tags")
    check(DE.write(doc) == note, "nothing changed: the note written back as it was, to the byte")
    -- a card's question changed: only that card written again
    DE.set(doc, doc.entries[2], "question", "Which are prime?")
    local out = DE.write(doc)
    check(out:find("<summary>Which are prime?</summary>", 1, true) and out:find("Private key of the root CA\n\n> [!NOTE]\n> The CA signs it.", 1, true)
        and out:find("Q: to drink\nA: beber", 1, true) and out:find("Intro words.", 1, true) and out:find("Last words.$"), "one card changed; the rest as they were")
    -- added after card 1 (a question), card 3 removed, card 1 made a question
    doc = DE.load(note)
    local p = DE.add(doc, 1, true)
    check(p == 2 and doc.entries[2].ec.options and #doc.entries[2].ec.options == 3, "+ Add question after card 1: an empty question")
    DE.set(doc, doc.entries[2], "question", "New?")
    DE.set(doc, doc.entries[2], "opt", "yes", 1)
    DE.set(doc, doc.entries[2], "opt", "no", 2)
    DE.remove(doc, 4)
    out = DE.write(doc)
    local cards = Deck.split(out).cards
    check(#cards == 3 and cards[2].q == "New?" and cards[2].a == "yes" and cards[2].choices[1] == "no" and cards[3].q == "Primes"
        and not out:find("to drink", 1, true) and out:find("Last words.", 1, true), "a question added after card 1, the last card removed")
    check(not out:find("\n\n\n", 1, true), "…no blank lines piling up")
    -- an empty new card is left out
    doc = DE.load(note)
    DE.add(doc, nil, false)
    check(DE.write(doc) == note and #DE.problems(doc) == 0, "an empty new card: left out, no complaint")
    DE.set(doc, doc.entries[4], "question", "Half done")
    check(#DE.problems(doc) == 1 and DE.problems(doc)[1].pos == 4, "a new card with no answer: Update says so")
    -- type, ticks, answers, note's kind
    doc = DE.load(note)
    local e = doc.entries[1]
    DE.setType(doc, e, true)
    check(e.ec.options[1].text == "Private key of the root CA" and e.ec.options[1].right and #e.ec.options == 2, "made a question: its answer the right one, a wrong one to write")
    check(DE.toggleRight(doc, e, 1) == false, "the last right answer stays right")
    DE.set(doc, e, "opt", "Public key", 2)
    DE.toggleRight(doc, e, 2)
    check(e.ec.options[2].right, "a second right answer ticked")
    local i = DE.addOption(doc, e)
    check(i == 3 and DE.removeOption(doc, e, 1) and #e.ec.options == 2 and e.ec.options[1].text == "Public key", "an answer added, one removed")
    check(not DE.removeOption(doc, e, 1), "…two stay")
    DE.setType(doc, e, false)
    check(e.ec.answer == "Public key" and e.ec.options == nil, "made a flashcard again: the right answers its answer")
    DE.nextKind(doc, e)
    check(e.ec.kind == "tip", "the note's kind: Note, then Tip")
    out = DE.write(doc)
    check(out:find("> [!TIP]\n> The CA signs it.", 1, true), "…written as a TIP callout")
    -- the heading and tags
    doc = DE.load(note)
    DE.set(doc, nil, "title", "Cryptography")
    DE.set(doc, nil, "subtitle", "")
    DE.set(doc, nil, "tags", "#flashcards #wgu #cryptography")
    out = DE.write(doc)
    check(out:find("^#flashcards #wgu #cryptography\n%*%*Flashcards: Cryptography%*%*\n"), "the name, part and tags changed")
    -- a deck with no cards yet
    doc = DE.load("#flashcards")
    DE.add(doc, 0, false)
    DE.set(doc, doc.entries[1], "question", "Q")
    DE.set(doc, doc.entries[1], "answer", "A")
    check(Deck.split(DE.write(doc)).cards[1].a == "A", "a first card in an empty deck")
    -- Enter's next field
    doc = DE.load(note)
    check(DE.nextField(doc, { pos = 1, key = "question" }).key == "answer" and DE.nextField(doc, { pos = 2, key = "question" }).key == "opt"
        and DE.nextField(doc, { pos = 2, key = "opt", i = 1 }).i == 2 and DE.nextField(doc, { pos = 2, key = "opt", i = 2 }) == nil
        and DE.nextField(doc, { pos = 0, key = "title" }).key == "subtitle", "Enter: on to the next field")
end

---------------------------------------------------------------- the Notes tab and the code
print("== where the Notes tab opens a deck, and what's logged")
local function read(p) local f = assert(io.open(PLUGIN .. "/" .. p)); local text = f:read("*a"); f:close(); return text end
local nsrc = read("gzreader_notes.lua")
local show = nsrc:match("function Notes%.showNote%(plugin, memo, opts%)(.-)\nend\n")
check(show and show:find('require("gzreader_flashdeck")', 1, true) and show:find("Deck.of(memo)", 1, true) and show:find("opts.as_note", 1, true),
    "Notes.showNote opens a #flashcards note as a deck, unless asked for the note (More → Show as a note)")
check(show and show:find("drawing_note", 1, true) < show:find("gzreader_flashdeck", 1, true), "a drawing note still opens on its drawing first")
check(nsrc:find("(v.scroller or v.gz_deck)", 1, true), "archiving or deleting the note closes its deck screen too")
check(nsrc:find("local text = Notes.previewText(m)", 1, true) and nsrc:find("local text = Notes.previewText(e.memo)", 1, true)
    and nsrc:find("elseif Notes.deckOf(m) then", 1, true) and nsrc:find("Deck.miniCard", 1, true),
    "the board says a deck's preview (compact, full, its text kept for searches), the compact note with a little card")
check(nsrc:find("Notes.deckSig(m) }, \"\\0\")", 1, true) and nsrc:find('.. "|" .. Notes.deckSig(m)', 1, true),
    "a deck's sticky is drawn again when your last quiz changes")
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
local fcsrc = msrc:match("function Memos:flashcardChoices%(name, questions%)(.-)\nend\n")
check(fcsrc and not fcsrc:find("Log%."), "Memos:flashcardChoices logs nothing")

os.execute("rm -rf '" .. settings_dir .. "'")
print(string.format("flashcard decks: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
