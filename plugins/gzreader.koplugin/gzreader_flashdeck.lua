--[[--
A flashcard deck in the Notes tab: a Memos note tagged #flashcards opens as a
deck of cards, and quizzes you, as the owner's Memos fork shows one
(github.com/9retirement6irk/memos, web/src/components/Flashcards).

The note's cards are written the way GZreader writes them
(gzreader_flashcards.lua) or the fork's web app reads them: one folded
section per card, its title the question and what's inside the answer, or a
"Q: …" line with an "A: …" line under it. Decks imported into Memos work the
same. The rest of the note (its heading, a line about the book) shows above
the deck. The note's text is never changed.

- **The deck**: one card at a time, large. A tap on the card turns it over;
  ◀ ▶ (or a swipe, or the page keys) go to the card before or after; dots
  under it say where you are (past 12 cards: "Card 3 of 40"). The top bar is
  the opened note's (Edit, Pin, Archive, Delete, More); More → Show as a
  note opens the note itself, its cards as folded sections.
- **A card's note**: a callout in its answer (`> [!NOTE]`, TIP, IMPORTANT,
  WARNING, CAUTION), else what follows the answer's first paragraph, as the
  fork reads it (`Deck.splitAnswer`): why the answer is right. Drawn under the
  answer on the back of the card as a callout is in a note, and in the quiz
  only once you've answered.
- **Quiz me**: every card, in a random order. A card you miss comes round
  once more. The end shows how many you got right the first time, how long
  it took, last time's score and each card you missed (your answer, the
  right one, its note), with **Quiz the N I missed**, **Quiz again** and
  **Save to the deck**: the result as a private comment on the note, in the
  fork's own format (`Deck.resultMarkdown`; queued like any change, sent when
  Memos can be reached). Only a quiz on the whole deck is saved.
- **Your scores**: the deck reads your results back from its comments (kept
  on the Kindle too): the last quiz, how many and the best, a line of your
  recent scores, and **Quiz the cards I keep missing** (missed in two of
  your last five).
- The book's flashcards (gzreader_flashcards.lua) use the same screens: the
  cards just made (Save, Cancel), a book's cards, and the review quiz.
  - **Multiple choice** when the Memos fork's text generation is set up
    (Settings → AI there): the fork's AI writes three wrong answers for each
    card (POST /api/flashcards/choices, `Memos:flashcardChoices`), shown with
    the right one in a random order. Kept on the Kindle for that deck as it
    is, so the next quiz on it needs neither Wi-Fi nor the fork's AI again.
  - Otherwise (stock Memos, Wi-Fi off, no text generation, a card too long
    to choose from): **Show answer**, then **Again** or **Got it**.
  - What's sent: only the note's name; the fork reads its cards itself, and
    only from a note you can read. Nothing is saved to Memos.
  - Like the fork's, a deck's quiz doesn't move the cards in the review
    boxes of the book quiz (gzreader_flashcards.lua's Quiz me in a book).
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Deck = {
    TAG = "flashcards",
    MAX_DOTS = 12,       -- up to this many cards a dot each, past it "Card 3 of 40"
    WAIT = 90,           -- seconds the quiz waits for the fork's answer choices
    KEEP_CHOICES = 20,   -- decks whose answer choices are kept on the Kindle
    KEYS = { "Q", "W", "E", "R", "T", "Y" }, -- a multiple-choice answer's key
}

---------------------------------------------------------------- the deck as text (pure)

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local ENTITIES = { lt = "<", gt = ">", quot = '"', ["#39"] = "'", apos = "'", amp = "&" }
local function unescape(s) return (s:gsub("&(#?%w+);", function(e) return ENTITIES[e] end)) end

local function detailsOpen(l) return l:match("^%s*<details%s*>%s*$") ~= nil or l:match("^%s*<details%s[^>]*>%s*$") ~= nil end
local function detailsClose(l) return l:match("^%s*</details>%s*$") ~= nil end

local CALLOUT_KINDS = { note = true, tip = true, important = true, warning = true, caution = true }

--- A callout's first line (`> [!NOTE]`, a title after it allowed): its kind and title, or nil.
local function calloutStart(l)
    local kind, title = l:match("^%s*>%s*%[!(%a+)%][%+%-]?%s*(.-)%s*$")
    if kind and CALLOUT_KINDS[kind:lower()] then return kind:lower(), title end
    return nil
end

--- A card's answer and its note, as the fork splits them (flashcards.ts splitAnswer): a
--- callout in the answer (`> [!NOTE]`, TIP, IMPORTANT, WARNING, CAUTION) is the note and the
--- rest the answer; without one, the first paragraph is the answer and what follows it the
--- note. A callout or paragraph inside a section folded in the answer stays put.
--- → answer, note ("" for none), the note's kind (nil: plain paragraphs). Pure.
function Deck.splitAnswer(text)
    local lines = {}
    for l in (tostring(text or ""):gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    local function tidy(part) return trim((part:gsub("\n\n\n+", "\n\n"))) end
    local kept, notes, kind = {}, {}, nil
    local depth, i = 0, 1
    while i <= #lines do
        local k, title = nil, nil
        if depth == 0 then k, title = calloutStart(lines[i]) end
        if k then
            local body = {}
            if title ~= "" then body[#body + 1] = title end
            while lines[i + 1] and lines[i + 1]:match("^%s*>") do
                body[#body + 1] = lines[i + 1]:match("^%s*>%s?(.*)$")
                i = i + 1
            end
            local note = trim(table.concat(body, "\n"))
            if note ~= "" then notes[#notes + 1] = note end
            kind = kind or k
        else
            if detailsOpen(lines[i]) then depth = depth + 1
            elseif detailsClose(lines[i]) then depth = math.max(0, depth - 1) end
            kept[#kept + 1] = lines[i]
        end
        i = i + 1
    end
    if #notes > 0 then
        local answer = tidy(table.concat(kept, "\n"))
        if answer ~= "" then return answer, table.concat(notes, "\n\n"), kind end
        return table.concat(notes, "\n\n"), "", nil
    end
    -- no callout: the first paragraph, at the top level, is the answer
    depth = 0
    local started = false
    for j, l in ipairs(lines) do
        if detailsOpen(l) then depth = depth + 1
        elseif detailsClose(l) then depth = math.max(0, depth - 1)
        elseif depth == 0 and not l:match("%S") and started then
            return tidy(table.concat(lines, "\n", 1, j - 1)), tidy(table.concat(lines, "\n", j + 1, #lines)), nil
        end
        if l:match("%S") then started = true end
    end
    return tidy(tostring(text or "")), "", nil
end

--- A card { q, a, note, kind } from a question and the whole of its answer. Pure.
function Deck.card(q, whole)
    local a, note, kind = Deck.splitAnswer(whole)
    return { q = q, a = a, note = note ~= "" and note or nil, kind = kind }
end

--- The cards in a note's Markdown, and its text without them: { cards = { { q, a } }, rest }.
--- As the fork reads them (web/src/lib/flashcards.ts parseFlashcards): a folded section
--- whose next line is its <summary> (a section folded inside an answer is part of it), or
--- a "Q:" line with an "A:" line straight under it, the answer running on to a blank line
--- or the next "Q:". A section or pair with no question or no answer stays in the rest.
function Deck.split(content)
    local lines = {}
    for l in (tostring(content or ""):gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    if lines[#lines] == "" and not tostring(content or ""):match("\n$") then lines[#lines] = nil end
    local cards, kept = {}, {}
    local function keep(a, b) for k = a, b do if lines[k] then kept[#kept + 1] = lines[k] end end end
    local i = 1
    while i <= #lines do
        local line = lines[i]
        local summary = detailsOpen(line) and lines[i + 1] and lines[i + 1]:match("^%s*<summary>(.-)</summary>%s*$")
        if summary then
            local depth, stop = 1, #lines + 1
            for j = i + 2, #lines do
                if detailsOpen(lines[j]) then depth = depth + 1
                elseif detailsClose(lines[j]) then
                    depth = depth - 1
                    if depth == 0 then stop = j break end
                end
            end
            local q = trim(unescape(summary))
            local body = {}
            for k = i + 2, stop - 1 do body[#body + 1] = lines[k] end
            local a = trim(table.concat(body, "\n"))
            if q ~= "" and a ~= "" then cards[#cards + 1] = Deck.card(q, a) else keep(i, stop) end
            i = stop + 1
        else
            local q = line:match("^%s*Q:%s*(.*)$")
            local a1 = q and lines[i + 1] and lines[i + 1]:match("^%s*A:%s*(.*)$")
            if a1 then
                local parts = { a1 }
                local j = i + 2
                while j <= #lines and lines[j]:match("%S") and not lines[j]:match("^%s*Q:") do
                    parts[#parts + 1] = lines[j]
                    j = j + 1
                end
                local a = trim(table.concat(parts, "\n"))
                if trim(q) ~= "" and a ~= "" then cards[#cards + 1] = Deck.card(trim(q), a) else keep(i, j - 1) end
                i = j
            else
                kept[#kept + 1] = line
                i = i + 1
            end
        end
    end
    local rest = trim((table.concat(kept, "\n"):gsub("\n\n\n+", "\n\n")))
    return { cards = cards, rest = rest }
end

--- Is note `m` tagged #flashcards (its tags from Memos, or from its text)?
function Deck.tagged(m)
    if type(m) ~= "table" then return false end
    for _i, t in ipairs(type(m.tags) == "table" and m.tags or {}) do
        if tostring(t):lower() == Deck.TAG then return true end
    end
    -- (a note not sent yet, or edited here: the tag in its text)
    for t in ((" " .. tostring(m.content or "")):gmatch("[%s%(]#([%w_%-/]+)")) do
        if t:lower() == Deck.TAG then return true end
    end
    return false
end

--- Note `m` as a deck: { cards, rest }, or nil (not tagged #flashcards, or no cards in it).
function Deck.of(m)
    if not Deck.tagged(m) then return nil end
    local d = Deck.split(m.content)
    if #d.cards == 0 then return nil end
    return d
end

--- A line of Markdown as plain text (emphasis, code and link marks off). Pure.
function Deck.plain(s)
    s = tostring(s or "")
    s = s:gsub("!%[([^%]]*)%]%([^%)]*%)", "%1"):gsub("%[([^%]]+)%]%([^%)]*%)", "%1")
    s = s:gsub("%*%*(.-)%*%*", "%1"):gsub("__(.-)__", "%1"):gsub("~~(.-)~~", "%1"):gsub("`([^`]*)`", "%1")
    s = s:gsub("%f[%w%*]%*([^%*\n]+)%*", "%1")
    s = s:gsub("\n%s*[%-%*%+]%s+", "\n\u{2022} "):gsub("^%s*[%-%*%+]%s+", "\u{2022} ")
    s = s:gsub("&nbsp;", " ")
    return unescape(s)
end

--- The rest of the note (above the deck) as plain lines: no line of only #tags. Pure.
function Deck.restLines(rest)
    local out = {}
    for l in (tostring(rest or "") .. "\n"):gmatch("([^\n]*)\n") do
        local t = trim(l:gsub("^%s*#+%s+", ""))
        local tags_only = t ~= "" and not t:gsub("#[%w_%-/]+", ""):match("%S")
        if t ~= "" and not tags_only then out[#out + 1] = Deck.plain(t) end
    end
    return out
end

--- Where you are in the deck, under the card: dots ("●" here) up to MAX_DOTS, else words. Pure.
function Deck.position(i, n)
    if n <= Deck.MAX_DOTS then
        local d = {}
        for k = 1, n do d[k] = k == i and "\u{25CF}" or "\u{25CB}" end
        return table.concat(d, " "), true
    end
    return T(_("Card %1 of %2"), i, n), false
end

--- A deck's cards' signature, so answer choices kept for a deck aren't used once it's edited. Pure.
function Deck.signature(cards)
    local h = 5381
    for _i, c in ipairs(cards) do
        local s = c.q .. "\0" .. c.a .. "\1"
        for k = 1, #s do h = (h * 33 + s:byte(k)) % 4294967296 end
    end
    return string.format("%08x%d", h, #cards)
end

--- The cards with the fork's wrong answers (`made`: { question, answer, wrong }), by their
--- question and answer; a card the fork didn't write any for has none. Pure.
function Deck.withChoices(cards, made)
    local by = {}
    for _i, c in ipairs(type(made) == "table" and made or {}) do
        local k = trim(c.question) .. "\0" .. trim(c.answer)
        by[k] = by[k] or c.wrong
    end
    local out, any = {}, false
    for i, c in ipairs(cards) do
        local wrong = {}
        for _j, w in ipairs(by[c.q .. "\0" .. c.a] or {}) do
            if trim(w) ~= "" and trim(w) ~= c.a then wrong[#wrong + 1] = trim(w) end
        end
        if #wrong > 0 then any = true end
        out[i] = { q = c.q, a = c.a, note = c.note, kind = c.kind, wrong = wrong }
    end
    return out, any
end

---------------------------------------------------------------- the quiz (pure)

local Quiz = {}
Deck.Quiz = Quiz

--- The items in a random order (Fisher–Yates), the list left as it was. Pure, given `random`.
function Quiz.shuffled(items, random)
    random = random or math.random
    local out = {}
    for i, v in ipairs(items) do out[i] = v end
    for i = #out, 2, -1 do
        local j = math.floor(random() * i) + 1
        out[i], out[j] = out[j], out[i]
    end
    return out
end

--- A quiz on `cards` ({ q, a, wrong }): each card once in a random order, its answers
--- shuffled when it has wrong ones. Pure, given `random`.
function Quiz.new(cards, random)
    random = random or math.random
    local turns = {}
    for id, c in ipairs(cards) do
        local options = {}
        if c.wrong and #c.wrong > 0 then
            local all = { c.a }
            for _i, w in ipairs(c.wrong) do all[#all + 1] = w end
            options = Quiz.shuffled(all, random)
        end
        turns[#turns + 1] = { card = c, id = id, options = options }
    end
    return { queue = Quiz.shuffled(turns, random), at = 1, total = #cards, right = 0, asked = {},
        choices = false, picked = nil, revealed = false, missed = {}, started = os.time() }
end

function Quiz.turn(s) return s.queue[s.at] end
function Quiz.finished(s) return s.at > #s.queue end

--- Does any card in the quiz have answers to choose from?
function Quiz.multipleChoice(s)
    for _i, t in ipairs(s.queue) do if #t.options > 0 then return true end end
    return false
end

--- The card answered (knew it or not; `picked`: the answer chosen): counted when it was its
--- first time, and when missed then, asked once more at the end and kept for the results.
function Quiz.mark(s, knew, picked)
    local t = Quiz.turn(s)
    if not t or s.marked then return end
    s.marked = true
    local first = not s.asked[t.id]
    if first and knew then s.right = s.right + 1 end
    s.asked[t.id] = true
    if first and not knew then
        s.queue[#s.queue + 1] = t
        local c = t.card
        s.missed[#s.missed + 1] = { q = c.q, a = c.a, note = c.note, kind = c.kind, picked = picked, card = c }
    end
    if s.on_mark then s.on_mark(t.card, knew, first) end
end

--- Answer `i` of a multiple-choice card picked: true when it's the right one.
function Quiz.pick(s, i)
    local t = Quiz.turn(s)
    if not t or s.picked or not t.options[i] then return nil end
    s.picked = i
    local right = t.options[i] == t.card.a
    Quiz.mark(s, right, t.options[i])
    return right
end

function Quiz.reveal(s) s.revealed = true end

--- On to the next card (the end: how long it took, kept).
function Quiz.next(s, now)
    s.at, s.picked, s.revealed, s.marked = s.at + 1, nil, false, nil
    if Quiz.finished(s) and not s.seconds then s.seconds = math.max(1, (now or os.time()) - s.started) end
end

--- The cards whose questions are in `questions` (a list), in the deck's order. Pure.
function Quiz.only(cards, questions)
    local want, out = {}, {}
    for _i, q in ipairs(questions or {}) do want[q] = true end
    for _i, c in ipairs(cards) do if want[c.q] then out[#out + 1] = c end end
    return out
end

---------------------------------------------------------------- results kept as comments (pure)

local function escapeHtml(t) return (tostring(t):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function oneLine(t) return (tostring(t):gsub("%s+", " ")) end

--- "7:40": a quiz's length. Pure.
function Deck.formatTime(seconds)
    seconds = math.floor((tonumber(seconds) or 0) + 0.5)
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

--- A quiz's result as the Markdown of a comment on the deck, exactly as the fork writes it
--- (flashcards.ts quizResultMarkdown): "**Quiz · 46/59** (78%) · 7:40", then the questions
--- missed in a folded section, each with your answer struck and the right one. Pure.
function Deck.resultMarkdown(r)
    local percent = r.total > 0 and math.floor(r.right / r.total * 100 + 0.5) or 0
    local out = { string.format("**%s \u{00B7} %d/%d** (%d%%) \u{00B7} %s", escapeHtml(_("Quiz")), r.right, r.total, percent, Deck.formatTime(r.seconds)) }
    if #r.missed > 0 then
        out[#out + 1] = ""
        out[#out + 1] = "<details>"
        out[#out + 1] = "<summary>" .. escapeHtml(T(_("Missed %1"), #r.missed)) .. "</summary>"
        out[#out + 1] = ""
        for _i, c in ipairs(r.missed) do
            out[#out + 1] = "- " .. escapeHtml(oneLine(c.q))
            local answer = escapeHtml(oneLine(c.a))
            out[#out + 1] = "  " .. (c.picked and ("~~" .. escapeHtml(oneLine(c.picked)) .. "~~ \u{2192} " .. answer) or answer)
        end
        out[#out + 1] = ""
        out[#out + 1] = "</details>"
    end
    return table.concat(out, "\n")
end

--- A comment's quiz result ({ right, total, seconds, missed = { questions } }), or nil. Pure.
function Deck.parseResult(content)
    local lines = {}
    for l in (tostring(content or ""):gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    local right, total, m, sec = (lines[1] or ""):match("^%*%*[^%*\n]* \u{00B7} (%d+)/(%d+)%*%* %(%d+%%%) \u{00B7} (%d+):(%d%d)%s*$")
    if not right then return nil end
    local missed = {}
    for k = 2, #lines do
        local q = lines[k]:match("^%- (.+)$")
        if q then missed[#missed + 1] = trim(unescape(q)) end
    end
    return { right = tonumber(right), total = tonumber(total), seconds = tonumber(m) * 60 + tonumber(sec), missed = missed }
end

--- The questions missed in at least `times` of `results` (newest first; the last five are
--- given), to quiz on again. Pure.
function Deck.oftenMissed(results, times)
    local counts, order = {}, {}
    for _i, r in ipairs(results) do
        local seen = {}
        for _j, q in ipairs(r.missed or {}) do
            if not seen[q] then
                seen[q] = true
                if not counts[q] then order[#order + 1] = q end
                counts[q] = (counts[q] or 0) + 1
            end
        end
    end
    local out = {}
    for _i, q in ipairs(order) do if counts[q] >= (times or 2) then out[#out + 1] = q end end
    return out
end

--- The deck's history line: "Last quiz 46 of 59 · Nov 29" and "5 quizzes · best 92%". Pure.
function Deck.history(results)
    if #results == 0 then return nil end
    local last, best = results[1], 0
    for _i, r in ipairs(results) do if r.total > 0 then best = math.max(best, r.right / r.total) end end
    local when = last.at and os.date("%b %d", last.at):gsub(" 0", " ") or nil
    local first = when and T(_("Last quiz %1 of %2 \u{00B7} %3"), last.right, last.total, when) or T(_("Last quiz %1 of %2"), last.right, last.total)
    local pct = math.floor(best * 100 + 0.5)
    if #results == 1 then return first, T(_("1 quiz \u{00B7} best %1%"), pct) end
    return first, T(_("%1 quizzes \u{00B7} best %2%"), #results, pct)
end

--- Memos' time "2026-11-29T21:41:40Z" as os.time (UTC), or nil. Pure.
function Deck.isoTime(iso)
    local y, mo, d, h, mi, se = tostring(iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
    if not y then return nil end
    local t = os.time{ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = tonumber(se) }
    -- (os.time reads it as local time: back to UTC)
    local now = os.time()
    return t + os.difftime(now, os.time(os.date("!*t", now)))
end

---------------------------------------------------------------- answer choices kept on the Kindle

function Deck.choicesPath()
    return require("datastorage"):getSettingsDir() .. "/gzreader_flashcard_choices.lua"
end

local function choicesFile()
    if not Deck._choices then Deck._choices = require("luasettings"):open(Deck.choicesPath()) end
    return Deck._choices
end

--- The answer choices kept for note `name` with these cards (nil: none, or the deck changed since).
function Deck.keptChoices(name, cards)
    if not name then return nil end
    local all = choicesFile():readSetting("decks") or {}
    local k = all[name]
    if type(k) == "table" and k.sig == Deck.signature(cards) and type(k.cards) == "table" then return k.cards end
    return nil
end

--- Keep `made` (the fork's answer choices) for note `name` and these cards; the oldest
--- decks go past KEEP_CHOICES.
function Deck.keepChoices(name, cards, made, now)
    if not name then return end
    local f = choicesFile()
    local all = f:readSetting("decks") or {}
    all[name] = { sig = Deck.signature(cards), cards = made, at = now or os.time() }
    local names = {}
    for n in pairs(all) do names[#names + 1] = n end
    if #names > Deck.KEEP_CHOICES then
        table.sort(names, function(x, y) return (all[x].at or 0) > (all[y].at or 0) end)
        for k = Deck.KEEP_CHOICES + 1, #names do all[names[k]] = nil end
    end
    f:saveSetting("decks", all)
    f:flush()
end

--- Your saved results on note `name`, newest first ({ right, total, seconds, missed, at,
--- pending = the queued change's id while it waits to go to Memos }).
function Deck.keptResults(name)
    if not name then return {} end
    local all = choicesFile():readSetting("results") or {}
    return type(all[name]) == "table" and all[name] or {}
end

function Deck.keepResults(name, list)
    if not name then return end
    local f = choicesFile()
    local all = f:readSetting("results") or {}
    while #list > 30 do table.remove(list) end
    all[name] = list
    local names = {}
    for n in pairs(all) do names[#names + 1] = n end
    if #names > Deck.KEEP_CHOICES * 2 then
        table.sort(names, function(x, y) return ((all[x][1] or {}).at or 0) > ((all[y][1] or {}).at or 0) end)
        for k = Deck.KEEP_CHOICES * 2 + 1, #names do all[names[k]] = nil end
    end
    f:saveSetting("results", all)
    f:flush()
end

--- Your results from the deck's comments in Memos (`comments`: { content, created }, newest
--- first), with those saved here and not sent yet (`queued`: { [id] = true }) on top. Pure.
function Deck.mergeResults(comments, kept, queued)
    local out = {}
    for _i, r in ipairs(kept or {}) do
        if r.pending and queued and queued[r.pending] then out[#out + 1] = r end
    end
    for _i, c in ipairs(comments or {}) do
        local r = Deck.parseResult(c.content)
        if r then r.at = Deck.isoTime(c.created); out[#out + 1] = r end
    end
    return out
end

--- Fetch your results on note `m` from Memos in the background (when online and connected),
--- keep them, then done(list). Nothing when it can't: the kept ones stand.
function Deck.fetchResults(plugin, m, done)
    local store = plugin and plugin.store and plugin.store.memos
    if not (m and m.name and type(store) == "table") then return end
    local Memos = require("gzreader_memos")
    local client = Memos:new(store)
    local Net = require("gzreader_net")
    if not client:isConnected() or Net.usb or not Net.connected() then return end
    require("gzreader_async").run(client, function(c) return c:comments(m.name) end, function(list)
        if type(list) ~= "table" then return end
        local queued = {}
        for _i, q in ipairs(store.queue or {}) do if q.op == "comment" then queued[q.id] = true end end
        local merged = Deck.mergeResults(list, Deck.keptResults(m.name), queued)
        Deck.keepResults(m.name, merged)
        Log.info("flashcards: a deck's results from Memos,", #merged)
        if done then done(merged) end
    end, "notes: flashcard results")
end

--- Save quiz result `r` on note `m` as a private comment (queued, sent when Memos can be
--- reached) and keep it here at once. → true, or false (not a note in Memos).
function Deck.saveResult(plugin, m, r, now)
    if not (m and m.name) then return false end
    local Notes = require("gzreader_notes")
    local q = Notes.enqueue(plugin, { op = "comment", parent = m.name, content = Deck.resultMarkdown(r) })
    local missed = {}
    for _i, c in ipairs(r.missed) do missed[#missed + 1] = c.q end
    local list = Deck.keptResults(m.name)
    table.insert(list, 1, { right = r.right, total = r.total, seconds = r.seconds, missed = missed, at = now or os.time(),
        pending = q and q.id })
    Deck.keepResults(m.name, list)
    pcall(Notes.sendSoon, plugin)
    Log.info("flashcards: a quiz result saved to the deck,", r.right, "of", r.total)
    return true
end

--- Why there are no answer choices, for the quiz's note (nil: there are). Pure.
function Deck.whyPlain(why)
    if why == "no_ai" then return _("Your Memos has no text generation set up (Settings → AI there), so turn each card over instead.") end
    if why == "busy" then return _("Your Memos has written answer choices for 20 quizzes this hour, so turn each card over instead.") end
    if why == "failed" then return _("Memos couldn't write answer choices this time, so turn each card over instead.") end
    if why == "timeout" then return _("Memos took too long to write answer choices, so turn each card over instead.") end
    return nil
end

--- Get the fork's answer choices for note `m` (cards `cards`) and call done(cards with
--- wrong answers, why). Kept ones at once; none (done(plain cards)) for a note not sent
--- yet, a Memos without them, or with Wi-Fi switched off; else asked in the background.
function Deck.choices(plugin, m, cards, done)
    local plain = Deck.withChoices(cards, nil)
    local kept = Deck.keptChoices(m.name, cards)
    if kept then return done((Deck.withChoices(cards, kept)), nil, "kept") end
    local store = plugin and plugin.store and plugin.store.memos
    local Memos = require("gzreader_memos")
    local client = type(store) == "table" and Memos:new(store) or nil
    if not (m.name and client and client:isConnected()) or client:lacks("flashcards") then return done(plain, nil) end
    local Net = require("gzreader_net")
    if Net.usb or (not Net.connected() and Net.mode() == "off") then return done(plain, nil) end
    Net.run(function()
        require("gzreader_async").run(client, function(c) return c:flashcardChoices(m.name) end, function(made, why)
            if type(made) == "table" then
                local with, any = Deck.withChoices(cards, made)
                if any then Deck.keepChoices(m.name, cards, made) end
                Log.info("flashcards: answer choices from Memos for", #made, "cards")
                return done(with, not any and "failed" or nil)
            end
            Log.info("flashcards: no answer choices from Memos:", tostring(why))
            done(plain, made == false and why ~= "lacks" and why ~= "not_found" and why
                or (made == nil and (why == "timeout" and "timeout" or "failed") or nil))
        end, "notes: flashcard choices", { timeout = require("gzreader_memos").CHOICES_WAIT + 30 })
    end, { quiet = true, reason = "flashcard quiz" })
    return nil
end

---------------------------------------------------------------- the screens

local function widgets()
    if Deck._W then return Deck._W end
    local W = {
        Blitbuffer = require("ffi/blitbuffer"),
        Button = require("ui/widget/button"),
        CenterContainer = require("ui/widget/container/centercontainer"),
        Device = require("device"),
        Font = require("ui/font"),
        FrameContainer = require("ui/widget/container/framecontainer"),
        Geom = require("ui/geometry"),
        GestureRange = require("ui/gesturerange"),
        HorizontalGroup = require("ui/widget/horizontalgroup"),
        HorizontalSpan = require("ui/widget/horizontalspan"),
        InputContainer = require("ui/widget/container/inputcontainer"),
        ScrollableContainer = require("ui/widget/container/scrollablecontainer"),
        Size = require("ui/size"),
        TextBoxWidget = require("ui/widget/textboxwidget"),
        TextWidget = require("ui/widget/textwidget"),
        UIManager = require("ui/uimanager"),
        VerticalGroup = require("ui/widget/verticalgroup"),
        VerticalSpan = require("ui/widget/verticalspan"),
        WidgetContainer = require("ui/widget/container/widgetcontainer"),
        Touch = require("gzreader_touch"),
        GC = require("gzreader_gamecolour"),
    }
    W.Screen = W.Device.screen
    W.S = function(px) return W.Screen:scaleBySize(px) end
    Deck._W = W
    return W
end

-- The Memos fork's index card (its Aero theme's flashcards): white paper, a red line under
-- the top, faint blue rules down it, the cards under it a shade darker. Grey screens: the
-- same in greys. Its sizes (the fork's rem at 16 px, scaled).
Deck.CARD = { red_at = 52, rule = 30, red = "#e3a3a3", blue = "#e3ebf5", under = "#dde9f6",
    red_grey = 0x99, blue_grey = 0xDD, under_grey = 0xE8 }

--- Rows `ys` (relative to the card) ruled across `bb` from x0 to x1, only over the paper still
--- white (the words stay on top, as a card's ink would). `colour`: to paint with.
local function ruleOver(bb, x0, x1, top, ys, thick, colour)
    for _i, ry in ipairs(ys) do
        for t = 0, thick - 1 do
            local yy = top + ry + t
            for xx = x0, x1 do
                local c = bb:getPixel(xx, yy)
                if c and c:getColor8().a >= 0xFE then bb:setPixel(xx, yy, colour) end
            end
        end
    end
end
Deck._ruleOver = ruleOver

--- A card, as an index card (Deck.CARD): a box (`w` x `h`), the cards under it drawn as a
--- stack when `stack`, its contents centred (`top`: from the top).
local function cardWidget(W, w, h, inside, o)
    o = o or {}
    local Card = W.WidgetContainer:extend{}
    function Card:getSize() return W.Geom:new{ w = w, h = h } end
    function Card:paintTo(bb, x, y)
        self.dimen = W.Geom:new{ x = x, y = y, w = w, h = h }
        local K = Deck.CARD
        local off, r = W.S(7), W.S(10)
        local cw, ch = w - (o.stack and off or 0), h - (o.stack and off or 0)
        local colour = W.GC.on()
        if o.stack then
            -- (the card under it, lower and to the right, a shade darker)
            W.GC.rounded(bb, x + off, y + off, cw, ch, K.under, W.Blitbuffer.Color8(K.under_grey), r)
            W.GC.border(bb, x + off, y + off, cw, ch, W.Size.border.thin, nil, W.Blitbuffer.COLOR_DARK_GRAY, r)
        else
            -- (a soft shadow under a lone card)
            bb:paintRoundedRect(x + W.S(2), y + W.S(3), cw, ch, W.Blitbuffer.Color8(0xD0), r)
        end
        bb:paintRoundedRect(x, y, cw, ch, W.Blitbuffer.COLOR_WHITE, r)
        local z = self[1]:getSize()
        self[1]:paintTo(bb, x + math.floor((cw - z.w) / 2), y + (o.top and W.S(20) or math.floor((ch - z.h) / 2)))
        -- the rules over the paper: blue every K.rule under the red line, then the red line
        if not o.plain then
            local inset = math.max(W.S(4), math.floor(r / 2))
            local x0, x1 = x + inset, x + cw - inset - 1
            local red_at, step = W.S(K.red_at), W.S(K.rule)
            local ys = {}
            for ry = red_at + step, ch - W.S(8), step do ys[#ys + 1] = ry end
            local thin = math.max(1, W.S(1))
            ruleOver(bb, x0, x1, y, ys, thin, colour and W.GC.ink(K.blue) or W.Blitbuffer.Color8(K.blue_grey))
            ruleOver(bb, x0, x1, y, { red_at }, math.max(1, W.S(2)), colour and W.GC.ink(K.red) or W.Blitbuffer.Color8(K.red_grey))
        end
        W.GC.border(bb, x, y, cw, ch, o.border or W.Size.border.default, o.hex, W.Blitbuffer.COLOR_BLACK, r)
    end
    return Card:new{ inside }
end

--- A tappable widget: fn() on a tap.
local function tappable(W, widget, fn)
    if not W.Touch.on() then return widget end
    local box = W.InputContainer:new{ dimen = W.Geom:new{ w = widget:getSize().w, h = widget:getSize().h }, widget }
    box.ges_events = { TapIt = { W.GestureRange:new{ ges = "tap", range = function() return box.dimen end } } }
    function box:onTapIt() fn(); return true end
    return box
end

--- Text `width` wide, as tall as it needs up to `max_h` (cut there with "…").
local function fitText(W, o, max_h)
    local w = W.TextBoxWidget:new(o)
    if w:getSize().h <= max_h then return w end
    w:free()
    o.height, o.height_overflow_show_ellipsis = max_h, true
    return W.TextBoxWidget:new(o)
end

local function caption(W, text, width)
    return W.TextWidget:new{ text = text, face = W.Font:getFace("smallinfofont", 15), bold = true,
        fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = width }
end

local function hintLine(W, text, sw)
    return W.CenterContainer:new{ dimen = W.Geom:new{ w = sw, h = W.S(30) },
        W.TextWidget:new{ text = text, face = W.Font:getFace("cfont", 13), fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = sw - W.S(20) } }
end

local function button(W, text, fn, o)
    o = o or {}
    return W.Button:new{ text = text, width = o.width, radius = W.S(8), enabled = o.enabled ~= false,
        bordersize = o.primary and W.Size.border.thick or W.Size.border.button, text_font_bold = o.primary == true,
        callback = fn, show_parent = o.parent }
end

--- A row of buttons ({ text, fn, primary, enabled }) at most `width` wide, centred.
local function buttonRow(W, list, width, parent)
    local gap = W.S(14)
    local n = #list
    local each = math.floor((math.min(width, W.S(260) * n + gap * (n - 1)) - gap * (n - 1)) / n)
    local row = W.HorizontalGroup:new{ align = "center" }
    for i, b in ipairs(list) do
        if i > 1 then row[#row + 1] = W.HorizontalSpan:new{ width = gap } end
        row[#row + 1] = button(W, b.text, b.fn, { width = each, primary = b.primary, enabled = b.enabled, parent = parent })
    end
    return row
end

Deck.NOTE_NAMES = { note = _("Note"), tip = _("Tip"), important = _("Important"), warning = _("Warning"), caution = _("Caution") }

--- A card's note, drawn as the note's own callout is in an opened note: its kind in bold
--- over it, a bar at its left (both in the kind's colour on a colour screen, on a panel
--- tinted with it), as the fork draws it under the answer.
local function noteWidget(W, note, kind, width, max_h)
    kind = Deck.NOTE_NAMES[kind or ""] and kind or "note"
    local rgb = require("gzreader_inline").CALLOUT_RGB[kind]
    local hex = string.format("#%02x%02x%02x", rgb[1], rgb[2], rgb[3])
    local bg = W.Blitbuffer.Color8(0xEE)
    if W.GC.on() then
        -- (14% of the kind's colour on white, as the fork's panel)
        local function mix(c) return math.floor(255 - (255 - c) * 0.14 + 0.5) end
        bg = W.Blitbuffer.ColorRGB32(mix(rgb[1]), mix(rgb[2]), mix(rgb[3]), 0xFF)
    end
    local pad, bar = W.S(12), W.S(5)
    local inner_w = width - 2 * pad - bar
    local label = W.TextWidget:new{ text = Deck.NOTE_NAMES[kind], face = W.Font:getFace("NotoSans-Bold.ttf", 15),
        fgcolor = W.GC.ink(hex) or W.Blitbuffer.COLOR_BLACK }
    local words = fitText(W, { text = Deck.plain(note), face = W.Font:getFace("cfont", 17), width = inner_w, bgcolor = bg },
        math.max(W.S(40), (max_h or W.S(400)) - label:getSize().h - 2 * pad))
    local col = W.VerticalGroup:new{ align = "left", label, W.VerticalSpan:new{ width = W.S(4) }, words }
    local Panel = W.WidgetContainer:extend{}
    local h = col:getSize().h + 2 * pad
    function Panel:getSize() return W.Geom:new{ w = width, h = h } end
    function Panel:paintTo(bb, x, y)
        self.dimen = W.Geom:new{ x = x, y = y, w = width, h = h }
        if W.GC.on() and bb.paintRectRGB32 then bb:paintRectRGB32(x, y, width, h, bg) else bb:paintRect(x, y, width, h, bg) end
        W.GC.rect(bb, x, y, bar, h, hex, W.Blitbuffer.COLOR_DARK_GRAY)
        self[1]:paintTo(bb, x + bar + pad, y + pad)
    end
    return Panel:new{ col }
end
Deck._noteWidget = noteWidget

--- The points of a line through your recent `results` (newest first: the last eight, oldest at
--- the left), in a box `w` x `h`, as the fork's line of scores: { { x, y } } (y 0 at the top,
--- a full score near it). Pure.
function Deck.scorePoints(results, w, h, pad)
    pad = pad or 2
    local recent = {}
    for k = math.min(8, #results), 1, -1 do recent[#recent + 1] = results[k] end
    local out = {}
    local step = #recent > 1 and (w - 2 * pad) / (#recent - 1) or 0
    for i, r in ipairs(recent) do
        local share = (r.total or 0) > 0 and r.right / r.total or 0
        out[i] = { math.floor(pad + (i - 1) * step + 0.5), math.floor(pad + (1 - share) * (h - 2 * pad) + 0.5) }
    end
    return out
end

--- Your recent scores as a line (the fork's, in its primary colour on a colour screen), a dot
--- on the newest, a faint line at the bottom for 0%.
local function scoreLine(W, results, h)
    local w = W.S(120)
    local lw = math.max(2, W.S(2))
    local pts = Deck.scorePoints(results, w, h, lw + W.S(2))
    local Chart = W.WidgetContainer:extend{}
    function Chart:getSize() return W.Geom:new{ w = w, h = h } end
    function Chart:paintTo(bb, x, y)
        self.dimen = W.Geom:new{ x = x, y = y, w = w, h = h }
        bb:paintRect(x, y + h - 1, w, 1, W.Blitbuffer.COLOR_LIGHT_GRAY)
        local function dot(px, py) W.GC.rect(bb, x + px - math.floor(lw / 2), y + py - math.floor(lw / 2), lw, lw, "#1c7ed6", W.Blitbuffer.COLOR_BLACK) end
        for i = 2, #pts do
            -- (a segment, a square brush along it)
            local x0, y0, x1, y1 = pts[i - 1][1], pts[i - 1][2], pts[i][1], pts[i][2]
            local n = math.max(math.abs(x1 - x0), math.abs(y1 - y0), 1)
            for k = 0, n do dot(math.floor(x0 + (x1 - x0) * k / n + 0.5), math.floor(y0 + (y1 - y0) * k / n + 0.5)) end
        end
        local last = pts[#pts]
        if last then W.GC.circle(bb, x + last[1], y + last[2], lw + W.S(2), "#1c7ed6", W.Blitbuffer.COLOR_BLACK) end
    end
    return Chart:new{}
end

---------------------------------------------------------------- the deck screen

local DeckScreen

local function deckScreen()
    if DeckScreen then return DeckScreen end
    local W = widgets()
    -- memo: the Memos note (nil: a deck of the Kindle's own, from a book); title (no memo);
    -- actions: { { text, fn, primary } } in place of Quiz me (the cards just made: Save, Cancel)
    DeckScreen = W.InputContainer:extend{ covers_fullscreen = true, memo = nil, plugin = nil, index = 1, flipped = false }
    Deck._DeckScreen = DeckScreen

    function DeckScreen:init()
        self.dimen = W.Geom:new{ x = 0, y = 0, w = W.Screen:getWidth(), h = W.Screen:getHeight() }
        self.gz_deck = true -- (Notes.closeViews closes it with its note)
        local Back = W.Device.input and W.Device.input.group and W.Device.input.group.Back or "Back"
        self.key_events = {
            Close = { { Back } },
            Prev = { { "Left" }, { { "RPgBack", "LPgBack" } } },
            Next = { { "Right" }, { { "RPgFwd", "LPgFwd" } } },
            Flip = { { "Press" }, { "Up" }, { "Down" } },
            Quiz = { { "Q" } },
            Options = { { "M" }, { "Menu" } },
        }
        if self.memo then self.key_events.Edit = { { "Alt", "E" }, { "Alt", "3" } } end
        if W.Touch.on() then
            self.ges_events = { Swipe = { W.GestureRange:new{ ges = "swipe", range = function() return self.dimen end } } }
        end
        self.results = self.memo and Deck.keptResults(self.memo.name) or {}
        self:build()
        if self.memo then
            Deck.fetchResults(self.plugin, self.memo, function(list)
                if self.closed then return end
                self.results = list
                self:build()
                W.UIManager:setDirty(self, "ui")
            end)
        end
    end

    --- The cards you missed in two of your last five quizzes (still in the deck).
    function DeckScreen:trouble()
        local last = {}
        for k = 1, math.min(5, #self.results) do last[k] = self.results[k] end
        return Quiz.only(self.deck.cards, Deck.oftenMissed(last, 2))
    end

    --- What the buttons under the deck do: Quiz me (and the cards you keep missing), or the
    --- actions given.
    function DeckScreen:actionList()
        if self.actions then return self.actions end
        local list = { { text = _("Quiz me"), fn = function() self:onQuiz() end, primary = true } }
        local trouble = self:trouble()
        if #trouble > 0 then
            list[#list + 1] = { text = T(_("Quiz the cards I keep missing (%1)"), #trouble), fn = function() self:onQuiz(trouble) end }
        end
        return list
    end

    function DeckScreen:build()
        local sw, sh = self.dimen.w, self.dimen.h
        local NoteBar = require("gzreader_notebar")
        local cards = self.deck.cards
        self.index = math.max(1, math.min(self.index, #cards))
        local card = cards[self.index]
        local margin = W.S(24)
        local inner = sw - 2 * margin
        local top = W.VerticalGroup:new{ align = "center" }
        top[1] = self:topBar(sw)
        top[2] = W.VerticalSpan:new{ width = W.S(12) }
        -- the rest of the note: its first lines, small (the heading is the bar's name)
        local rest = Deck.restLines(self.deck.rest)
        if rest[1] and NoteBar.nameOf(rest[1]) == self.bar_title then table.remove(rest, 1) end
        if #rest > 0 then
            top[#top + 1] = fitText(W, { text = table.concat(rest, "\n"), face = W.Font:getFace("cfont", 16), width = inner,
                fgcolor = W.Blitbuffer.COLOR_DARK_GRAY }, W.S(64))
            top[#top + 1] = W.VerticalSpan:new{ width = W.S(8) }
        end
        -- under the card: ◀ ● ○ ○ ▶, your scores, the buttons (keys: a line saying which)
        local bottom = W.VerticalGroup:new{ align = "center" }
        local where = Deck.position(self.index, #cards)
        local function arrow(icon, fn)
            return W.Button:new{ icon = icon, icon_width = W.S(32), icon_height = W.S(32), bordersize = 0,
                enabled = #cards > 1, callback = fn, show_parent = self }
        end
        bottom[#bottom + 1] = W.HorizontalGroup:new{ align = "center",
            arrow("chevron.left", function() self:onPrev() end),
            W.HorizontalSpan:new{ width = W.S(24) },
            W.TextWidget:new{ text = where, face = W.Font:getFace("cfont", 18), max_width = inner - W.S(160) },
            W.HorizontalSpan:new{ width = W.S(24) },
            arrow("chevron.right", function() self:onNext() end),
        }
        local line1, line2 = Deck.history(self.results)
        if line1 then
            bottom[#bottom + 1] = W.VerticalSpan:new{ width = W.S(10) }
            local words = W.VerticalGroup:new{ align = "left",
                W.TextWidget:new{ text = line1, face = W.Font:getFace("NotoSans-Bold.ttf", 15), max_width = inner - W.S(140) },
                W.TextWidget:new{ text = line2, face = W.Font:getFace("cfont", 14), fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = inner - W.S(140) } }
            local row = W.HorizontalGroup:new{ align = "center" }
            if #self.results > 1 then
                row[#row + 1] = scoreLine(W, self.results, math.max(words:getSize().h, W.S(32)))
                row[#row + 1] = W.HorizontalSpan:new{ width = W.S(14) }
            end
            row[#row + 1] = words
            bottom[#bottom + 1] = W.FrameContainer:new{ padding = W.S(8), padding_left = W.S(12), padding_right = W.S(12),
                bordersize = W.Size.border.thin, radius = W.S(8), background = W.Blitbuffer.Color8(0xF4), row }
        end
        bottom[#bottom + 1] = W.VerticalSpan:new{ width = W.S(14) }
        if W.Touch.on() then
            bottom[#bottom + 1] = buttonRow(W, self:actionList(), inner, self)
        else
            local keys = W.Touch.keys()
            local q = self.actions and (keys and _("M save or cancel") or _("Menu: save or cancel"))
                or (keys and _("Q quiz me") or _("Menu: quiz me"))
            bottom[#bottom + 1] = hintLine(W, (keys and "\u{25C0} \u{25B6} " or "\u{25C0} \u{25B6} ") .. _("cards") .. "     "
                .. _("Press turn over") .. "     " .. q .. "     " .. (self.memo and keys and (_("Alt+E edit") .. "     " .. _("M more") .. "     ") or "")
                .. _("Back"), sw)
        end
        bottom[#bottom + 1] = W.VerticalSpan:new{ width = W.S(12) }
        -- the card: QUESTION or ANSWER over it, the words, its note under the answer
        local card_w = math.min(inner, W.S(640))
        local room = sh - top:getSize().h - bottom:getSize().h - W.S(16)
        local card_h = math.max(W.S(200), math.min(room, math.floor(card_w * 1.05)))
        local tw = card_w - W.S(64)
        local side = self.flipped and _("ANSWER") or _("QUESTION")
        local turn = W.Touch.on() and _("Tap to turn over") or _("Press: turn over")
        local text_h = card_h - W.S(130)
        local inside = W.VerticalGroup:new{ align = "center", caption(W, side, tw), W.VerticalSpan:new{ width = W.S(20) } }
        if self.flipped and card.note then
            local note = noteWidget(W, card.note, card.kind, tw, math.floor(text_h * 0.55))
            local ans = fitText(W, { text = Deck.plain(card.a), face = W.Font:getFace("NotoSans-Bold.ttf", #card.a > 120 and 20 or 24),
                width = tw, alignment = "center" }, text_h - note:getSize().h - W.S(16))
            local block = W.VerticalGroup:new{ align = "center", ans, W.VerticalSpan:new{ width = W.S(16) }, note }
            inside[#inside + 1] = W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = text_h }, block }
        else
            local face = self.flipped and W.Font:getFace("cfont", #card.a > 160 and 20 or 24)
                or W.Font:getFace("NotoSans-Bold.ttf", #card.q > 160 and 22 or 28)
            local words = fitText(W, { text = Deck.plain(self.flipped and card.a or card.q), face = face, width = tw,
                alignment = "center" }, text_h)
            inside[#inside + 1] = W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = text_h }, words }
        end
        inside[#inside + 1] = W.VerticalSpan:new{ width = W.S(16) }
        inside[#inside + 1] = W.TextWidget:new{ text = turn, face = W.Font:getFace("cfont", 14), fgcolor = W.Blitbuffer.COLOR_DARK_GRAY }
        self.card_widget = tappable(W, cardWidget(W, card_w + (#cards > 1 and W.S(7) or 0), card_h, inside,
            { stack = #cards > 1, top = true }), function() self:onFlip() end)
        local g = W.VerticalGroup:new{ align = "center" }
        for _i, w in ipairs(top) do g[#g + 1] = w end
        g[#g + 1] = self.card_widget
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(16) }
        for _i, w in ipairs(bottom) do g[#g + 1] = w end
        self[1] = W.FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0,
            background = W.Blitbuffer.COLOR_WHITE, g }
    end

    --- The opened note's top bar (gzreader_notes.lua NoteView:topBar), with how many cards:
    ---   ←  The deck's name                    📌  🗃  🗑  ⋮  [Edit]
    ---      when · its space · 12 cards
    --- A deck of the Kindle's own (from a book): ← its name, how many cards.
    function DeckScreen:topBar(sw)
        local NoteBar = require("gzreader_notebar")
        local m = self.memo
        local n = #self.deck.cards
        local count = n == 1 and _("1 card") or T(_("%1 cards"), n)
        local tap = function(w, fn) return tappable(W, w, fn) end
        if not m then
            self.bar_title = self.title or _("Flashcards")
            self.bar_hint = self.hint and (self.hint .. " \u{00B7} " .. count) or count
            if not W.Touch.on() then
                return NoteBar.build{ width = sw, title = self.bar_title, hint = self.bar_hint,
                    note = self.actions and (W.Touch.keys() and _("M more") or _("Menu: more")) or nil }
            end
            return (NoteBar.build{ width = sw, title = self.bar_title, hint = self.bar_hint,
                back = function() self:onClose() end, back_icon = self.actions and "close" or nil, tap = tap })
        end
        local Notes = require("gzreader_notes")
        local Sticky = require("gzreader_sticky")
        local hint = { Sticky.when(m.created) }
        local space = Notes.spaceTitle(self.plugin, m.space)
        if space then hint[#hint + 1] = T(_("in %1"), space) end
        if m.pinned then hint[#hint + 1] = _("pinned") end
        if m.pending then hint[#hint + 1] = _("not sent yet") end
        if m.archived then hint[#hint + 1] = _("archived") end
        hint[#hint + 1] = count
        self.bar_hint = table.concat(hint, " \u{00B7} ")
        local heading = Notes.headingAndRest(m.content or "")
        self.bar_title = heading and NoteBar.nameOf(heading) or NoteBar.nameOf(self.deck.rest) or _("Flashcards")
        if not W.Touch.on() then
            return NoteBar.build{ width = sw, title = self.bar_title, hint = self.bar_hint,
                note = W.Touch.keys() and _("M more") or _("Menu: more") }
        end
        local icons, action = {}, { "edit", _("Edit"), function() self:onEdit() end }
        if m.archived then
            action = { "restore", _("Restore"), function() self:onArchive(false) end }
        else
            icons[#icons + 1] = { "pin", m.pinned and "pinned" or "pin", function() self:onPin() end }
            icons[#icons + 1] = { "archive", "archive", function() self:onArchive(true) end }
        end
        icons[#icons + 1] = { "delete", "trash", function() self:onDelete() end }
        icons[#icons + 1] = { "options", "more", function() self:onOptions() end }
        return (NoteBar.build{ width = sw, title = self.bar_title, hint = self.bar_hint,
            back = function() self:onClose() end, icons = icons, action = action, tap = tap })
    end

    function DeckScreen:refresh(full)
        if not self.memo then
            self:build()
            return W.UIManager:setDirty(self, full and "full" or "ui")
        end
        -- (an edit: the note's cards again; no longer a deck, it opens as a note)
        local d = Deck.of(self.memo)
        if not d then
            self:onClose(true)
            return require("gzreader_notes").showNote(self.plugin, self.memo, { as_note = true })
        end
        self.deck = d
        self:build()
        W.UIManager:setDirty(self, full and "full" or "ui")
    end

    function DeckScreen:go(step)
        local n = #self.deck.cards
        if n < 2 then return true end
        self.index = (self.index - 1 + step) % n + 1
        self.flipped = false
        self:build()
        W.UIManager:setDirty(self, "partial")
        return true
    end
    function DeckScreen:onPrev() return self:go(-1) end
    function DeckScreen:onNext() return self:go(1) end

    function DeckScreen:onSwipe(_arg, ges)
        if ges.direction == "west" then return self:go(1) end
        if ges.direction == "east" then return self:go(-1) end
        return false
    end

    function DeckScreen:onFlip()
        self.flipped = not self.flipped
        self:build()
        W.UIManager:setDirty(self, "partial")
        return true
    end

    --- Quiz me (`only`: just these cards); a deck of the Kindle's own: its first action.
    function DeckScreen:onQuiz(only)
        if self.actions then
            if W.Touch.on() or not self.actions[1] then return true end
            return self:onOptions()
        end
        local view = self
        if self.memo then
            Deck.startQuiz(self.plugin, self.memo, self.deck.cards, { only = only, previous = self.results[1],
                on_saved = function() view.results = Deck.keptResults(view.memo.name); if not view.closed then view:refresh() end end })
        else
            Deck.quiz(only or self.deck.cards, { deck_name = self.bar_title, on_mark = self.on_mark, on_done = self.on_done, save_to = self.save_to })
        end
        return true
    end

    local NV = function() return require("gzreader_notes")._NoteView end
    function DeckScreen:onEdit() if self.memo then return NV().onEdit(self) end return true end
    function DeckScreen:onPin() return NV().onPin(self) end
    function DeckScreen:onArchive(archived) return NV().onArchive(self, archived) end
    function DeckScreen:onDelete() return NV().onDelete(self) end

    function DeckScreen:onOptions()
        local Notes = require("gzreader_notes")
        local dialog
        local function run(fn) return function() W.UIManager:close(dialog); fn() end end
        local m = self.memo
        local rows = {}
        for _i, a in ipairs(self:actionList()) do rows[#rows + 1] = { { text = a.text, align = "left", callback = run(a.fn) } } end
        if m then
            rows[#rows + 1] = { { text = _("Show as a note"), align = "left", callback = run(function()
                Notes.showNote(self.plugin, m, { as_note = true })
            end) } }
            if m.archived then
                rows[#rows + 1] = { { text = _("Restore from the archive"), align = "left", callback = run(function() self:onArchive(false) end) } }
            else
                rows[#rows + 1] = { { text = _("Edit"), align = "left", callback = run(function() self:onEdit() end) } }
                rows[#rows + 1] = { { text = m.pinned and _("Unpin") or _("Pin"), align = "left", callback = run(function() self:onPin() end) } }
                rows[#rows + 1] = { { text = _("Archive"), align = "left", callback = run(function() self:onArchive(true) end) } }
            end
            rows[#rows + 1] = { { text = _("Delete…"), align = "left", callback = run(function() self:onDelete() end) } }
            rows[#rows + 1] = { { text = _("Back to the board"), align = "left", callback = run(function() self:onClose() end) } }
        elseif not self.actions then
            rows[#rows + 1] = { { text = _("Back"), align = "left", callback = run(function() self:onClose() end) } }
        end
        dialog = Notes.keyedDialog(_("Flashcards"), rows)
        return true
    end

    function DeckScreen:onClose(quiet)
        self.closed = true
        W.UIManager:close(self, "full")
        if self.memo and quiet ~= true then require("gzreader_notes").reloadBoard(true) end
        if self.on_close then self.on_close() end
        return true
    end

    require("gzreader_rotation").follow(DeckScreen, function(v)
        v.dimen = W.Geom:new{ x = 0, y = 0, w = W.Screen:getWidth(), h = W.Screen:getHeight() }
        v:build()
    end)
    return DeckScreen
end

--- Open note `m` (a deck, `d` from Deck.of) as a deck of cards.
function Deck.show(plugin, m, d)
    local Screen = deckScreen()
    Log.info("notes: a flashcard deck opened,", #d.cards, "cards")
    local v = Screen:new{ plugin = plugin, memo = m, deck = d }
    widgets().UIManager:show(v, "full")
    return v
end

--- A deck of the Kindle's own ({ q, a, note, kind } cards): the same deck screen, its name
--- `o.title` (`o.hint` under it). o.actions: buttons in place of Quiz me ({ text, fn, primary });
--- o.on_mark / o.on_done: the quiz's (gzreader_flashcards.lua's review boxes); o.on_close.
function Deck.showCards(cards, o)
    o = o or {}
    local v = deckScreen():new{ deck = { cards = cards, rest = "" }, title = o.title, hint = o.hint, actions = o.actions,
        on_mark = o.on_mark, on_done = o.on_done, on_close = o.on_close, plugin = o.plugin, save_to = o.save_to }
    widgets().UIManager:show(v, "full")
    return v
end

---------------------------------------------------------------- the quiz screen

local QuizScreen

local function quizScreen()
    if QuizScreen then return QuizScreen end
    local W = widgets()
    -- cards: { q, a, note, kind, wrong }; deck_name; note (why no choices); ai_note;
    -- memo + plugin + whole: a quiz on a Memos deck's every card (its result can be saved);
    -- previous: your last saved result; on_mark(card, knew, first) / on_done(state): the
    -- book's review boxes; on_saved()
    QuizScreen = W.InputContainer:extend{ covers_fullscreen = true }
    Deck._QuizScreen = QuizScreen

    function QuizScreen:init()
        self.dimen = W.Geom:new{ x = 0, y = 0, w = W.Screen:getWidth(), h = W.Screen:getHeight() }
        local Back = W.Device.input and W.Device.input.group and W.Device.input.group.Back or "Back"
        self.key_events = {
            Close = { { Back } },
            PickKey = { { Deck.KEYS } },
            FocusUp = { { "Up" } },
            FocusDown = { { "Down" } },
            Press = { { "Press" }, { { "RPgFwd", "LPgFwd" } } },
            Again = { { "Left" } },
            GotIt = { { "Right" } },
            Save = { { "S" } },
            Missed = { { "M" } },
        }
        self:start(self.cards)
    end

    function QuizScreen:start(cards)
        self.asked = cards
        self.state = Quiz.new(cards)
        self.state.on_mark = self.on_mark
        self.focus, self.saved, self.reported = nil, false, false
        self:build()
    end

    function QuizScreen:bar(sw, title)
        local NoteBar = require("gzreader_notebar")
        return NoteBar.build{ width = sw, height = NoteBar.height(), title = title, hint = self.deck_name,
            back = W.Touch.on() and function() self:onClose() end or nil, back_icon = "close",
            note = not W.Touch.on() and _("Back: stop") or nil,
            tap = function(w, fn) return tappable(W, w, fn) end }
    end

    function QuizScreen:progress(inner, frac, hex)
        local Bar = W.WidgetContainer:extend{}
        local h = W.S(10)
        function Bar:getSize() return W.Geom:new{ w = inner, h = h } end
        function Bar:paintTo(bb, x, y)
            bb:paintRoundedRect(x, y, inner, h, W.Blitbuffer.COLOR_LIGHT_GRAY, math.floor(h / 2))
            local fw = math.floor(inner * frac)
            if fw > 0 then W.GC.rounded(bb, x, y, fw, h, hex or "#1c7ed6", W.Blitbuffer.COLOR_BLACK, math.floor(h / 2)) end
        end
        return Bar:new{}
    end

    function QuizScreen:build()
        local sw, sh = self.dimen.w, self.dimen.h
        local s = self.state
        local inner = math.min(sw - 2 * W.S(28), W.S(680))
        if Quiz.finished(s) then return self:buildEnd(sw, sh, inner) end
        local g = W.VerticalGroup:new{ align = "center" }
        local function add(w) g[#g + 1] = w end
        self.picks = {}
        add(self:bar(sw, T(_("Quiz \u{00B7} Card %1 of %2"), s.at, #s.queue)))
        add(W.VerticalSpan:new{ width = W.S(14) })
        add(self:progress(inner, #s.queue > 0 and math.min(1, (s.at - 1) / #s.queue) or 1))
        add(W.VerticalSpan:new{ width = W.S(18) })
        local t = Quiz.turn(s)
        local choose = #t.options > 0
        local answered = s.picked ~= nil or s.revealed
        if self.note and s.at == 1 then
            add(W.TextBoxWidget:new{ text = self.note, face = W.Font:getFace("cfont", 15), width = inner,
                fgcolor = W.Blitbuffer.COLOR_DARK_GRAY })
            add(W.VerticalSpan:new{ width = W.S(10) })
        end
        -- the card: its question, and its answer once turned over (no answers to choose from)
        local tw = inner - W.S(48)
        local q = fitText(W, { text = Deck.plain(t.card.q), face = W.Font:getFace("NotoSans-Bold.ttf", #t.card.q > 140 and 21 or 25),
            width = tw, alignment = "center" }, choose and W.S(150) or W.S(180))
        local inside = W.VerticalGroup:new{ align = "center", caption(W, _("QUESTION"), tw), W.VerticalSpan:new{ width = W.S(26) },
            W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = q:getSize().h }, q } }
        if not choose and s.revealed then
            local a = fitText(W, { text = Deck.plain(t.card.a), face = W.Font:getFace("cfont", #t.card.a > 160 and 19 or 22),
                width = tw, alignment = "center" }, W.S(220))
            inside[#inside + 1] = W.VerticalSpan:new{ width = W.S(18) }
            inside[#inside + 1] = caption(W, _("ANSWER"), tw)
            inside[#inside + 1] = W.VerticalSpan:new{ width = W.S(10) }
            inside[#inside + 1] = W.CenterContainer:new{ dimen = W.Geom:new{ w = tw, h = a:getSize().h }, a }
        end
        add(cardWidget(W, inner, inside:getSize().h + W.S(48), inside, { top = true }))
        add(W.VerticalSpan:new{ width = W.S(18) })
        if choose then self:buildChoices(g, t, inner) end
        -- the card's note, once answered (so it never gives the right choice away)
        if answered and t.card.note then
            g[#g + 1] = noteWidget(W, t.card.note, t.card.kind, inner, W.S(240))
            g[#g + 1] = W.VerticalSpan:new{ width = W.S(14) }
        end
        if choose then self:buildPicked(g, t, inner) else self:buildFlip(g, inner) end
        if not W.Touch.on() then
            local h = choose and (s.picked and _("Press: next card") or (W.Touch.keys()
                    and T(_("%1\u{2013}%2 or \u{25B2}\u{25BC} Press: choose"), Deck.KEYS[1], Deck.KEYS[#t.options]) or _("\u{25B2}\u{25BC} Press: choose")))
                or (s.revealed and _("\u{25C0} Again     \u{25B6} Got it") or _("Press: show answer"))
            g[#g + 1] = hintLine(W, h .. "     " .. _("Back: stop"), sw)
        end
        self[1] = W.FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0,
            background = W.Blitbuffer.COLOR_WHITE, g }
    end

    --- The answers to choose from, each a box with its key (keyboard Kindles); once one is
    --- picked, the right one marked (green on colour screens) and yours if it wasn't.
    function QuizScreen:buildChoices(g, t, inner)
        local s = self.state
        for i, option in ipairs(t.options) do
            local right = option == t.card.a
            local state = s.picked and (right and "right" or (s.picked == i and "wrong")) or nil
            local focused = not s.picked and self.focus == i
            local key = W.Touch.letter(Deck.KEYS[i])
            local text_w = inner - W.S(40) - (key and W.S(46) or 0)
            local row = W.HorizontalGroup:new{ align = "center" }
            if key then
                row[#row + 1] = W.CenterContainer:new{ dimen = W.Geom:new{ w = W.S(24), h = W.S(30) }, -- (answers line up)
                    W.TextWidget:new{ text = key, face = W.Font:getFace("NotoSans-Bold.ttf", 18) } }
                row[#row + 1] = W.HorizontalSpan:new{ width = W.S(22) }
            end
            local col = W.VerticalGroup:new{ align = "left",
                fitText(W, { text = Deck.plain(option), face = W.Font:getFace("cfont", 19), width = text_w }, W.S(84)) }
            if state then
                col[#col + 1] = W.TextWidget:new{ text = state == "right" and _("Right answer") or _("Your answer"),
                    face = W.Font:getFace("smallinfofont", 14), bold = true, fgcolor = W.Blitbuffer.COLOR_DARK_GRAY }
            end
            row[#row + 1] = col
            local box = W.FrameContainer:new{ padding = W.S(12), padding_left = W.S(16), bordersize = 0, row }
            local Opt = W.WidgetContainer:extend{}
            function Opt:getSize() local z = self[1]:getSize(); return W.Geom:new{ w = inner, h = z.h } end
            function Opt:paintTo(bb, x, y)
                local child = self[1]
                local h = child:getSize().h
                self.dimen = W.Geom:new{ x = x, y = y, w = inner, h = h }
                local r = W.S(8)
                bb:paintRoundedRect(x, y, inner, h, W.Blitbuffer.COLOR_WHITE, r)
                child:paintTo(bb, x, y)
                -- (the right one: a stripe down its left side; colour: green, and yours red if wrong)
                if state == "right" then W.GC.rect(bb, x + W.S(3), y + W.S(6), W.S(6), h - W.S(12), "#2b8a3e", W.Blitbuffer.COLOR_BLACK)
                elseif state == "wrong" then W.GC.rect(bb, x + W.S(3), y + W.S(6), W.S(6), h - W.S(12), "#c92a2a", nil) end
                local thick = (state or focused) and W.Size.border.thick or W.Size.border.thin
                local hex = state == "right" and "#2b8a3e" or state == "wrong" and "#c92a2a" or nil
                W.GC.border(bb, x, y, inner, h, thick, hex, W.Blitbuffer.COLOR_BLACK, r)
            end
            self.picks[i] = true
            g[#g + 1] = tappable(W, Opt:new{ box }, function() self:onPickIndex(i) end)
            g[#g + 1] = W.VerticalSpan:new{ width = W.S(10) }
        end
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(4) }
    end

    function QuizScreen:buildPicked(g, t, inner)
        local s = self.state
        if s.picked then
            local right = t.options[s.picked] == t.card.a
            local said = W.TextWidget:new{ text = right and _("Right!") or _("Not quite."), face = W.Font:getFace("NotoSans-Bold.ttf", 20),
                fgcolor = W.GC.ink(right and "#2b8a3e" or "#c92a2a") or W.Blitbuffer.COLOR_BLACK }
            if W.Touch.on() then
                g[#g + 1] = W.HorizontalGroup:new{ align = "center", said, W.HorizontalSpan:new{ width = W.S(40) },
                    button(W, _("Next card"), function() self:onPress() end, { width = W.S(200), primary = true, parent = self }) }
            else
                g[#g + 1] = said
            end
        elseif self.ai_note then
            g[#g + 1] = W.TextWidget:new{ text = _("The wrong answers were written by your Memos' AI."), face = W.Font:getFace("cfont", 13),
                fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = inner }
        end
    end

    function QuizScreen:buildFlip(g, inner)
        local s = self.state
        if not W.Touch.on() then return end
        if not s.revealed then
            g[#g + 1] = button(W, _("Show answer"), function() self:onPress() end, { width = math.min(inner, W.S(300)), primary = true, parent = self })
            return
        end
        g[#g + 1] = buttonRow(W, { { text = _("Again"), fn = function() self:onAgain() end },
            { text = _("Got it"), fn = function() self:onGotIt() end, primary = true } }, math.min(inner, W.S(520)), self)
    end

    --- May this quiz's result be saved on the deck? (A whole Memos deck; or a book's quiz whose
    --- cards' decks are in Memos: `save_to`, gzreader_flashcards.lua. Not after Quiz the ones I missed.)
    function QuizScreen:canSave()
        if self.asked ~= self.cards then return false end
        if self.save_to then return self.save_to.can(self.state) == true end
        return self.memo ~= nil and self.memo.name ~= nil and self.whole == true
    end

    --- The save button's words: "Save to the deck", or "Save to the 2 decks" (a book's quiz).
    function QuizScreen:saveLabel(done)
        if self.save_to and self.save_to.label then return self.save_to.label(self.state, done) end
        return done and _("Saved to the deck") or _("Save to the deck")
    end

    --- The end: how many right the first time, how long it took, last time's score, the cards
    --- missed (your answer, the right one, its note), and Quiz the ones I missed / Quiz again /
    --- Save to the deck.
    function QuizScreen:buildEnd(sw, sh, inner)
        local s = self.state
        if not self.reported then
            self.reported = true
            Log.info("flashcards: a quiz of", s.total, "cards,", s.right, "right first time")
            if self.on_done then pcall(self.on_done, s) end
        end
        local g = W.VerticalGroup:new{ align = "center" }
        g[1] = self:bar(sw, _("Quiz"))
        g[2] = W.VerticalSpan:new{ width = W.S(24) }
        local share = s.total > 0 and s.right / s.total or 0
        g[#g + 1] = W.TextBoxWidget:new{ text = T(_("You got %1 of %2 right the first time."), s.right, s.total),
            face = W.Font:getFace("NotoSans-Bold.ttf", 24), width = inner, alignment = "center" }
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(12) }
        g[#g + 1] = self:progress(inner, share, "#2b8a3e")
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(10) }
        local facts = { string.format("%d%%", math.floor(share * 100 + 0.5)), Deck.formatTime(s.seconds) }
        if self.previous and self.asked == self.cards then
            facts[#facts + 1] = T(_("Last time %1 of %2"), self.previous.right, self.previous.total)
        end
        g[#g + 1] = W.TextWidget:new{ text = table.concat(facts, "   \u{00B7}   "), face = W.Font:getFace("cfont", 17),
            fgcolor = W.Blitbuffer.COLOR_DARK_GRAY, max_width = inner }
        g[#g + 1] = W.VerticalSpan:new{ width = W.S(18) }
        -- what next
        local list = {}
        if #s.missed > 0 then
            list[#list + 1] = { text = T(_("Quiz the %1 I missed"), #s.missed), fn = function() self:onMissed() end, primary = true }
        end
        list[#list + 1] = { text = _("Quiz again"), fn = function() self:again() end, primary = #s.missed == 0 }
        if self:canSave() then
            list[#list + 1] = { text = self:saveLabel(self.saved), fn = function() self:onSave() end,
                enabled = not self.saved }
        end
        local foot
        if W.Touch.on() then
            foot = buttonRow(W, list, inner, self)
        else
            local keys = W.Touch.keys()
            local parts = { keys and _("Press: quiz again") or _("Press: quiz again") }
            if #s.missed > 0 and keys then parts[#parts + 1] = _("M: the ones I missed") end
            if self:canSave() and not self.saved and keys then parts[#parts + 1] = _("S: save to the deck") end
            if self.saved then parts[#parts + 1] = self:saveLabel(true) end
            parts[#parts + 1] = _("Back: the deck")
            foot = hintLine(W, table.concat(parts, "     "), sw)
        end
        -- the cards missed, scrolling when there are many
        local used = 0
        for _i, w in ipairs(g) do used = used + w:getSize().h end
        local room = sh - used - foot:getSize().h - W.S(30)
        if #s.missed > 0 and room > W.S(80) then
            local lst = W.VerticalGroup:new{ align = "left" }
            lst[1] = caption(W, T(_("MISSED %1"), #s.missed), inner)
            for _i, c in ipairs(s.missed) do
                lst[#lst + 1] = W.VerticalSpan:new{ width = W.S(10) }
                lst[#lst + 1] = W.FrameContainer:new{ width = inner, height = W.S(1), padding = 0, bordersize = 0, background = W.Blitbuffer.COLOR_LIGHT_GRAY, W.VerticalSpan:new{ width = 0 } }
                lst[#lst + 1] = W.VerticalSpan:new{ width = W.S(8) }
                lst[#lst + 1] = W.TextBoxWidget:new{ text = Deck.plain(c.q), face = W.Font:getFace("NotoSans-Bold.ttf", 17), width = inner - W.S(12) }
                if c.picked then
                    lst[#lst + 1] = W.TextBoxWidget:new{ text = T(_("Your answer: %1"), Deck.plain(c.picked)), face = W.Font:getFace("cfont", 16),
                        width = inner - W.S(12), fgcolor = W.GC.ink("#c92a2a") or W.Blitbuffer.COLOR_DARK_GRAY }
                end
                lst[#lst + 1] = W.TextBoxWidget:new{ text = (c.picked and _("Right: ") or "") .. Deck.plain(c.a), face = W.Font:getFace("cfont", 17),
                    width = inner - W.S(12), fgcolor = W.GC.ink("#2b8a3e") or W.Blitbuffer.COLOR_BLACK }
                if c.note then
                    lst[#lst + 1] = W.TextBoxWidget:new{ text = Deck.plain(c.note), face = W.Font:getFace("cfont", 15),
                        width = inner - W.S(12), fgcolor = W.Blitbuffer.COLOR_DARK_GRAY }
                end
            end
            local h = math.min(room, lst:getSize().h)
            self.scroller = W.ScrollableContainer:new{ dimen = W.Geom:new{ w = inner + W.S(12), h = h }, show_parent = self, lst }
            pcall(function() require("gzreader_livescroll").on(self.scroller) end)
            g[#g + 1] = self.scroller
            g[#g + 1] = W.VerticalSpan:new{ width = W.S(16) }
        else
            self.scroller = nil
        end
        g[#g + 1] = foot
        self[1] = W.FrameContainer:new{ width = sw, height = sh, padding = 0, bordersize = 0,
            background = W.Blitbuffer.COLOR_WHITE, g }
    end

    function QuizScreen:redraw(how)
        self:build()
        W.UIManager:setDirty(self, how or "partial")
    end

    function QuizScreen:again()
        self:start(self.asked)
        W.UIManager:setDirty(self, "full")
        return true
    end

    function QuizScreen:onMissed()
        local s = self.state
        if not Quiz.finished(s) or #s.missed == 0 then return true end
        local only = {}
        for _i, c in ipairs(s.missed) do only[#only + 1] = c.card end
        self:start(only)
        W.UIManager:setDirty(self, "full")
        return true
    end

    function QuizScreen:onSave()
        local s = self.state
        if not Quiz.finished(s) or self.saved or not self:canSave() then return true end
        local ok
        if self.save_to then ok = self.save_to.save(s)
        else ok = Deck.saveResult(self.plugin, self.memo, { right = s.right, total = s.total, seconds = s.seconds, missed = s.missed }) end
        if ok then
            self.saved = true
            if self.on_saved then pcall(self.on_saved) end
            self:redraw("ui")
        end
        return true
    end

    function QuizScreen:onPickIndex(i)
        local s = self.state
        if Quiz.finished(s) then return true end
        if s.picked then return self:onPress() end
        if Quiz.pick(s, i) == nil then return true end
        self:redraw()
        return true
    end

    function QuizScreen:onPickKey(_arg, key)
        for i, k in ipairs(Deck.KEYS) do if key and key.key == k then return self:onPickIndex(i) end end
        return true
    end

    function QuizScreen:moveFocus(dir)
        local s = self.state
        local t = Quiz.turn(s)
        if not t or #t.options == 0 or s.picked then
            if self.scroller and self.scroller._scrollBy then
                self.scroller:_scrollBy(0, dir * math.floor(self.scroller.dimen.h * 0.8))
                W.UIManager:setDirty(self, "ui")
            end
            return true
        end
        self.focus = math.max(1, math.min(#t.options, (self.focus or (dir > 0 and 0 or #t.options + 1)) + dir))
        self:redraw("fast")
        return true
    end
    function QuizScreen:onFocusUp() return self:moveFocus(-1) end
    function QuizScreen:onFocusDown() return self:moveFocus(1) end

    function QuizScreen:onPress()
        local s = self.state
        if Quiz.finished(s) then return self:again() end
        local t = Quiz.turn(s)
        if #t.options > 0 then
            if not s.picked then
                if self.focus then return self:onPickIndex(self.focus) end
                return true
            end
            Quiz.next(s)
            self.focus = nil
        elseif not s.revealed then
            Quiz.reveal(s)
        else
            return true -- (Again or Got it)
        end
        self:redraw()
        return true
    end

    function QuizScreen:mark(knew)
        local s = self.state
        local t = Quiz.turn(s)
        if not t or #t.options > 0 or not s.revealed then return true end
        Quiz.mark(s, knew)
        Quiz.next(s)
        self:redraw()
        return true
    end
    function QuizScreen:onAgain() return self:mark(false) end
    function QuizScreen:onGotIt() return self:mark(true) end

    function QuizScreen:onClose()
        if not Quiz.finished(self.state) and self.on_done then pcall(self.on_done, self.state) end -- (stopped: what was answered counts)
        W.UIManager:close(self, "full")
        return true
    end

    require("gzreader_rotation").follow(QuizScreen, function(v)
        v.dimen = W.Geom:new{ x = 0, y = 0, w = W.Screen:getWidth(), h = W.Screen:getHeight() }
        v:build()
    end)
    return QuizScreen
end

--- A quiz on `cards` ({ q, a, note, kind[, wrong] }), turned over by hand unless they have
--- wrong answers: the book's review quiz (gzreader_flashcards.lua). o: deck_name, on_mark,
--- on_done (as the quiz screen's); save_to: { can(state), save(state), label(state, done) }
--- for Save to the deck.
function Deck.quiz(cards, o)
    o = o or {}
    local list = {}
    for i, c in ipairs(cards) do
        list[i] = { q = c.q, a = c.a, note = c.note, kind = c.kind, wrong = c.wrong or {}, key = c.key, deck = c.deck }
    end
    local v = quizScreen():new{ cards = list, deck_name = o.deck_name, on_mark = o.on_mark, on_done = o.on_done, save_to = o.save_to }
    widgets().UIManager:show(v, "full")
    return v
end

--- Quiz on note `m`'s cards: with the fork's answer choices when it can write them
--- (a window waits for them, with Start without them), else turned over by hand.
--- o.only: just these cards (the ones you keep missing); o.previous: your last saved
--- result; o.on_saved: a result saved to the deck.
function Deck.startQuiz(plugin, m, cards, o)
    o = o or {}
    local W = widgets()
    local NoteBar = require("gzreader_notebar")
    local name = NoteBar.nameOf(Deck.split(m.content).rest) or _("Flashcards")
    local started, waiting = false, nil
    local function start(with, why)
        if started then return end
        started = true
        if waiting then W.UIManager:close(waiting); waiting = nil end
        local any = false
        for _i, c in ipairs(with) do if #c.wrong > 0 then any = true end end
        local asked = o.only and Quiz.only(with, (function()
            local qs = {}
            for _i, c in ipairs(o.only) do qs[#qs + 1] = c.q end
            return qs
        end)()) or with
        if #asked == 0 then asked = with end
        local v = quizScreen():new{ cards = asked, deck_name = name, note = Deck.whyPlain(why), ai_note = any,
            memo = m, plugin = plugin, whole = asked == with, previous = o.previous, on_saved = o.on_saved }
        W.UIManager:show(v, "full")
    end
    Deck.choices(plugin, m, cards, start) -- (a late answer is kept for next time all the same)
    if started then return end
    local ButtonDialog = require("ui/widget/buttondialog")
    waiting = ButtonDialog:new{
        title = _("Your Memos' AI is writing answers to choose from…"),
        title_align = "center",
        buttons = { { { text = _("Start without them"), callback = function() start(Deck.withChoices(cards, nil)) end } } },
        -- (a tap outside it, or Back: no quiz)
        tap_close_callback = function() waiting = nil; started = true end,
    }
    W.UIManager:show(waiting)
    W.UIManager:scheduleIn(Deck.WAIT, function() start(Deck.withChoices(cards, nil)) end)
end

return Deck
